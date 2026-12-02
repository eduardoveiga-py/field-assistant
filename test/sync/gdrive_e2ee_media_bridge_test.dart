import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/google/google_drive_appdata_service.dart';
import 'package:ministerio_pessoal/inbox/email_account_model.dart';
import 'package:ministerio_pessoal/sync/crypto/e2ee_service.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record_sync.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_crypto.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_vault_transport.dart';
import 'package:ministerio_pessoal/sync/gdrive_e2ee_media_bridge.dart';
import 'package:ministerio_pessoal/sync/media_sync_preference_service.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _InMemoryDriveServer {
  int _seq = 1;
  final Map<String, Uint8List> blobs = {};
  final Map<String, String> names = {};

  Uint8List _extractMultipartMediaBytes(http.Request req) {
    final raw = req.bodyBytes;
    final ct = req.headers['content-type'] ?? '';
    final bMatch = RegExp(r'boundary=([^\s;]+)').firstMatch(ct);
    if (bMatch == null) return Uint8List.fromList(raw);
    final boundary = '--${bMatch.group(1)!.replaceAll('"', '')}';
    final text = latin1.decode(raw);
    final parts = text.split(boundary);
    for (var i = parts.length - 1; i >= 0; i--) {
      final part = parts[i];
      if (part.trim().isEmpty || part.trim() == '--') continue;
      var sep = part.indexOf('\r\n\r\n');
      var sepLen = 4;
      if (sep == -1) {
        sep = part.indexOf('\n\n');
        sepLen = 2;
      }
      if (sep == -1) continue;
      final headers = part.substring(0, sep).toLowerCase();
      if (headers.contains('application/json')) continue;
      var payload = part.substring(sep + sepLen);
      if (payload.endsWith('\r\n')) {
        payload = payload.substring(0, payload.length - 2);
      } else if (payload.endsWith('\n')) {
        payload = payload.substring(0, payload.length - 1);
      }
      if (headers.contains('content-transfer-encoding: base64')) {
        return Uint8List.fromList(base64Decode(payload.trim()));
      }
      return Uint8List.fromList(latin1.encode(payload));
    }
    return Uint8List.fromList(raw);
  }

  http.Client createMockClient() {
    return MockClient((req) async {
      if (req.method == 'POST' &&
          req.url.path.contains('/upload/drive/v3/files')) {
        final payloadBytes = _extractMultipartMediaBytes(req);
        final id = 'drv_item_${_seq++}';
        blobs[id] = payloadBytes;
        names[id] = 'doc_$id.enc';
        return http.Response(
          jsonEncode({
            'id': id,
            'name': names[id],
            'size': '${payloadBytes.length}',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (req.method == 'PATCH' &&
          req.url.path.contains('/upload/drive/v3/files/')) {
        final fileId = req.url.pathSegments.last;
        final payloadBytes = _extractMultipartMediaBytes(req);
        blobs[fileId] = payloadBytes;
        return http.Response(
          jsonEncode({
            'id': fileId,
            'name': names[fileId] ?? '$fileId.enc',
            'size': '${payloadBytes.length}',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (req.method == 'GET' && req.url.path.contains('/drive/v3/files/')) {
        final fileId = req.url.pathSegments.last;
        final bytes = blobs[fileId];
        if (bytes == null) {
          return http.Response('Not found', 404);
        }
        return http.Response.bytes(
          bytes,
          200,
          headers: {'content-type': 'application/octet-stream'},
        );
      }

      return http.Response('Unhandled: ${req.method} ${req.url}', 400);
    });
  }
}

class _InMemoryRecordTransport implements PaginatedEncryptedRecordTransport {
  int _nextSeq = 1;
  final Map<String, EncryptedRemoteRecord> _rows = {};

  @override
  Future<EncryptedRemoteRecord?> fetch(String route) async => _rows[route];

  @override
  Future<EncryptedWriteResult> compareAndSwap({
    required String route,
    required int expectedRevision,
    required Map<String, dynamic> envelope,
  }) async {
    final cur = _rows[route];
    final currentRev = cur?.revision ?? 0;
    if (currentRev != expectedRevision) {
      return EncryptedWriteResult(success: false, revision: currentRev);
    }
    final nextRev = expectedRevision + 1;
    final seq = _nextSeq++;
    _rows[route] = EncryptedRemoteRecord(
      route: route,
      revision: nextRev,
      serverSeq: seq,
      envelope: Map<String, dynamic>.from(envelope),
    );
    return EncryptedWriteResult(
      success: true,
      revision: nextRev,
      serverSeq: seq,
    );
  }

  @override
  Future<List<EncryptedRemoteRecord>> pullSince({
    required int sinceSeq,
    int limit = 100,
  }) async {
    final res = _rows.values.where((r) => r.serverSeq > sinceSeq).toList()
      ..sort((a, b) => a.serverSeq.compareTo(b.serverSeq));
    return res.take(limit).toList();
  }
}

class _SpyVaultTransport implements RecoveryVaultTransport {
  final Map<String, Map<String, dynamic>> vaults = {};
  final String owner;

  _SpyVaultTransport(this.owner);

  @override
  Future<Map<String, dynamic>?> fetch() async => vaults[owner];

  @override
  Future<bool> createIfAbsent(Map<String, dynamic> proposed) async {
    if (vaults.containsKey(owner)) return false;
    vaults[owner] = Map<String, dynamic>.from(proposed);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ownerId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    RecoveryKeyStore.resetForTesting();
  });

  test('sealMediaBytes e openMediaBytes aplicam AES-256-GCM + GZip condicional e detectam adulteração', () async {
    final phrase = RecoveryCrypto.createPhrase();
    final key = await RecoveryCrypto.keyFromPhrase(phrase);
    final repetitive = Uint8List.fromList(
      utf8.encode(List.filled(400, 'territorio campo pdf').join(' ')),
    );

    final sealed = await GdriveE2eeMediaBridge.sealMediaBytes(
      key: key,
      owner: ownerId,
      bucket: 'knowledge_vault',
      mediaId: 'doc-1',
      plaintextBytes: repetitive,
    );

    final decodedJson = jsonDecode(utf8.decode(sealed)) as Map<String, dynamic>;
    expect(decodedJson['v'], 1);
    expect(utf8.decode(sealed), isNot(contains('territorio campo pdf')));

    final opened = await GdriveE2eeMediaBridge.openMediaBytes(
      key: key,
      owner: ownerId,
      bucket: 'knowledge_vault',
      mediaId: 'doc-1',
      sealedBytes: sealed,
    );
    expect(opened, repetitive);

    await expectLater(
      GdriveE2eeMediaBridge.openMediaBytes(
        key: key,
        owner: ownerId,
        bucket: 'knowledge_vault',
        mediaId: 'doc-999',
        sealedBytes: sealed,
      ),
      throwsA(anything),
    );
  });

  test('fluxo E2EE envia documento para Google Drive appDataFolder com zero bytes no Supabase Storage e suporta download automático ou sob demanda', () async {
    final driveServer = _InMemoryDriveServer();
    final recordTransport = _InMemoryRecordTransport();
    final vaultTransport = _SpyVaultTransport(ownerId);
    final storageHttpCalls = <String>[];

    final fakeSupabaseClient = SupabaseClient(
      'https://example.supabase.co',
      'anon-key',
      httpClient: MockClient((req) async {
        storageHttpCalls.add('${req.method} ${req.url}');
        return http.Response('{"error":"should not touch storage"}', 500);
      }),
    );

    final dbA = AppDatabase.forTesting(NativeDatabase.memory());
    final dbB = AppDatabase.forTesting(NativeDatabase.memory());
    final dbC = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(() async {
      await dbA.close();
      await dbB.close();
      await dbC.close();
    });

    final repoA = AppRepository(dbA);
    final repoB = AppRepository(dbB);
    final repoC = AppRepository(dbC);

    final e2eeA = E2eeService(
      client: fakeSupabaseClient,
      db: dbA,
      vaultTransportOverride: vaultTransport,
      recordTransportOverride: recordTransport,
    );
    final phraseA = await e2eeA.setupNewVault(ownerId);

    // Conecta Gmail padrão no aparelho A e cria documento localmente
    await EmailAccountsManager.saveAccount(
      dbA,
      EmailAccount(
        id: 'gm_primary',
        name: 'Gmail',
        email: 'pioneiro@gmail.com',
        providerType: EmailProviderType.google,
        incomingHost: 'gmail.googleapis.com',
        incomingPort: 443,
        incomingProtocol: 'gmail_api',
        outgoingHost: 'gmail.googleapis.com',
        outgoingPort: 443,
        outgoingSecurity: 'ssl',
        outgoingProtocol: 'gmail_api',
        username: 'pioneiro@gmail.com',
        createdAt: DateTime.utc(2026, 1, 1),
      ),
    );

    final rawPdfBytes = Uint8List.fromList(
      utf8.encode('%PDF-1.4\nMapa Setor 7 Teste E2EE Drive\n%%EOF'),
    );
    final expectedSha = crypto.sha256.convert(rawPdfBytes).toString();
    const docId = 'doc_drive_001';
    final now = DateTime.now().toUtc();

    await dbA
        .into(dbA.knowledgeDocuments)
        .insert(
          KnowledgeDocumentsCompanion.insert(
            id: docId,
            title: 'Mapa Setor 7',
            fileName: 'mapa_setor_7.pdf',
            fileType: 'pdf',
            fileSize: rawPdfBytes.length,
            filePath: 'mapa_setor_7.pdf',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await dbA
        .into(dbA.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'doc_bytes_$docId',
            value: base64Encode(rawPdfBytes),
            updatedAt: Value(now),
          ),
        );
    await repoA.recordSyncOperation(
      entityType: 'knowledge_documents',
      entityId: docId,
      operation: 'INSERT',
      payload: {'id': docId},
    );

    final bridge = GdriveE2eeMediaBridge(
      driveFactory: (_) => GoogleDriveAppDataService(
        tokenProvider: ({bool interactive = false}) async => 'tok-drive-test',
        httpClient: driveServer.createMockClient(),
      ),
    );

    final syncA = SupabaseSyncService(
      db: dbA,
      repository: repoA,
      supabaseUrl: 'https://example.supabase.co',
      supabaseAnonKey: 'anon-key',
      clientOverride: fakeSupabaseClient,
      allowEncryptedSyncForTesting: true,
      authenticatedOwnerOverrideForTesting: ownerId,
      e2eeServiceOverride: e2eeA,
      gdriveMediaBridgeOverride: bridge,
    );

    final pushRes = await syncA.sync();
    expect(pushRes.failureCount, 0);
    expect(storageHttpCalls, isEmpty);
    expect(driveServer.blobs.length, 1);

    final remoteRecs = await recordTransport.pullSince(sinceSeq: 0, limit: 10);
    expect(remoteRecs.length, 2); // email_accounts + knowledge_documents
    final keyA = (await e2eeA.getKey(ownerId))!;
    final openedList = [
      for (final r in remoteRecs)
        await EncryptedRecord.open(
          key: keyA,
          owner: ownerId,
          routeId: r.route,
          revision: r.revision,
          envelope: r.envelope,
        ),
    ];
    final openedRemote = openedList.firstWhere(
      (m) => m['entityType'] == 'knowledge_documents',
    );
    final dataMap = Map<String, dynamic>.from(openedRemote['data'] as Map);
    expect(dataMap['e2ee_media_storage'], 'gdrive_appdata');
    expect(dataMap['filePath'], 'gdrive://knowledge_vault/$docId');
    expect(dataMap['e2ee_drive_owner_email'], 'pioneiro@gmail.com');

    // Aparelho B (automático): sincroniza e verifica bytes intactos baixados do Drive
    final e2eeB = E2eeService(
      client: fakeSupabaseClient,
      db: dbB,
      vaultTransportOverride: vaultTransport,
      recordTransportOverride: recordTransport,
    );
    await e2eeB.restoreVault(ownerId, phraseA);
    final syncB = SupabaseSyncService(
      db: dbB,
      repository: repoB,
      supabaseUrl: 'https://example.supabase.co',
      supabaseAnonKey: 'anon-key',
      clientOverride: fakeSupabaseClient,
      allowEncryptedSyncForTesting: true,
      authenticatedOwnerOverrideForTesting: ownerId,
      e2eeServiceOverride: e2eeB,
      gdriveMediaBridgeOverride: bridge,
    );
    final pullB = await syncB.sync();
    expect(pullB.failureCount, 0);
    expect(storageHttpCalls, isEmpty);

    final downloadedKvB = await (dbB.select(
      dbB.appKvStore,
    )..where((t) => t.key.equals('doc_bytes_$docId'))).getSingleOrNull();
    final docB = await (dbB.select(
      dbB.knowledgeDocuments,
    )..where((t) => t.id.equals(docId))).getSingleOrNull();
    expect(docB, isNotNull);
    if (downloadedKvB != null) {
      expect(
        crypto.sha256.convert(base64Decode(downloadedKvB.value)).toString(),
        expectedSha,
      );
    } else {
      expect(docB!.filePath, isNotEmpty);
      expect(docB.filePath, isNot(startsWith('gdrive://')));
    }

    // Aparelho C (Modo Sob Demanda): pull grava ponteiro sem baixar blob até pedir
    await MediaSyncPreferenceService.setPolicy(
      dbC,
      MediaSyncCategory.knowledgeDocuments,
      MediaDownloadPolicy.onDemandOnly,
    );
    final e2eeC = E2eeService(
      client: fakeSupabaseClient,
      db: dbC,
      vaultTransportOverride: vaultTransport,
      recordTransportOverride: recordTransport,
    );
    await e2eeC.restoreVault(ownerId, phraseA);
    final driveBlobsBeforePullC = driveServer.blobs.length;
    var driveGetsDuringAutoPull = 0;
    final spyPullBridge = GdriveE2eeMediaBridge(
      driveFactory: (_) => GoogleDriveAppDataService(
        tokenProvider: ({bool interactive = false}) async {
          driveGetsDuringAutoPull++;
          return 'tok-drive-test';
        },
        httpClient: driveServer.createMockClient(),
      ),
    );

    final syncC = SupabaseSyncService(
      db: dbC,
      repository: repoC,
      supabaseUrl: 'https://example.supabase.co',
      supabaseAnonKey: 'anon-key',
      clientOverride: fakeSupabaseClient,
      allowEncryptedSyncForTesting: true,
      authenticatedOwnerOverrideForTesting: ownerId,
      e2eeServiceOverride: e2eeC,
      gdriveMediaBridgeOverride: spyPullBridge,
    );
    await syncC.sync();
    expect(driveServer.blobs.length, driveBlobsBeforePullC);
    expect(driveGetsDuringAutoPull, 0);

    final refOnC = await GdriveE2eeMediaBridge.loadReference(
      dbC,
      'knowledge_documents',
      docId,
    );
    expect(refOnC, isNotNull);
    final docOnCBefore = await (dbC.select(
      dbC.knowledgeDocuments,
    )..where((t) => t.id.equals(docId))).getSingle();
    expect(docOnCBefore.filePath, 'gdrive://knowledge_vault/$docId');

    final onDemandOk = await syncC.downloadEncryptedMediaOnDemand(
      tableName: 'knowledge_documents',
      entityId: docId,
    );
    expect(onDemandOk, isTrue);
    expect(driveGetsDuringAutoPull, greaterThanOrEqualTo(1));
  });
}
