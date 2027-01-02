import 'dart:convert';
import 'dart:io';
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
import 'package:ministerio_pessoal/sync/crypto/encrypted_media_transfer.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record_sync.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_crypto.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_vault_transport.dart';
import 'package:ministerio_pessoal/sync/gdrive_e2ee_media_bridge.dart';
import 'package:ministerio_pessoal/sync/media_sync_preference_service.dart';
import 'package:ministerio_pessoal/sync/supabase_keepalive_service.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';
import 'package:path/path.dart' as p;
import 'package:supabase_flutter/supabase_flutter.dart';

class _InMemoryDriveServer {
  int _seq = 1;
  int patchHits = 0;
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
        patchHits++;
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
    final dirB = await Directory.systemTemp.createTemp('fa_gdrive_b_');
    addTearDown(() async {
      if (await dirB.exists()) await dirB.delete(recursive: true);
    });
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
      documentsDirectoryProvider: () async => dirB.path,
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
      final savedFile = File(docB.filePath);
      expect(await savedFile.exists(), isTrue);
      expect(
        crypto.sha256.convert(await savedFile.readAsBytes()).toString(),
        expectedSha,
      );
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

    final dirC = await Directory.systemTemp.createTemp('fa_gdrive_c_');
    addTearDown(() async {
      if (await dirC.exists()) await dirC.delete(recursive: true);
    });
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
      documentsDirectoryProvider: () async => dirC.path,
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

  test('preferências de mídia, pendências Drive offline, PATCH de atualização e rejeição de hash SHA-256', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    // MediaSyncPreferenceService: labels, toggle Drive/Supabase, fallback em valor inválido e getAllPolicies
    expect(
      MediaSyncPreferenceService.categoryLabel(MediaSyncCategory.voiceNotes),
      'Notas de Voz',
    );
    expect(
      MediaSyncPreferenceService.categoryLabel(MediaSyncCategory.ticunaAudio),
      'Áudios Ticuna',
    );
    expect(
      MediaSyncPreferenceService.categoryLabel(
        MediaSyncCategory.knowledgeDocuments,
      ),
      'Documentos / PDFs (Base)',
    );
    expect(
      MediaSyncPreferenceService.categoryLabel(MediaSyncCategory.personPhotos),
      'Fotos de Contatos',
    );

    expect(await MediaSyncPreferenceService.isGoogleDrivePreferred(db), isTrue);
    await MediaSyncPreferenceService.setGoogleDrivePreferred(db, false);
    expect(
      await MediaSyncPreferenceService.isGoogleDrivePreferred(db),
      isFalse,
    );
    await MediaSyncPreferenceService.setGoogleDrivePreferred(db, true);
    expect(await MediaSyncPreferenceService.isGoogleDrivePreferred(db), isTrue);

    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'media_sync_policy_v1_${MediaSyncCategory.personPhotos.name}',
            value: 'invalid_enum_value',
            updatedAt: Value(DateTime.now().toUtc()),
          ),
        );
    expect(
      await MediaSyncPreferenceService.getPolicy(
        db,
        MediaSyncCategory.personPhotos,
      ),
      MediaDownloadPolicy.autoAlways,
    );
    await MediaSyncPreferenceService.setPolicy(
      db,
      MediaSyncCategory.ticunaAudio,
      MediaDownloadPolicy.localOnly,
    );
    final allPolicies = await MediaSyncPreferenceService.getAllPolicies(db);
    expect(allPolicies.length, MediaSyncCategory.values.length);
    expect(
      allPolicies[MediaSyncCategory.ticunaAudio],
      MediaDownloadPolicy.localOnly,
    );

    // markPendingDriveUpload + listPendingDriveUploads + clearPendingDriveUpload
    await GdriveE2eeMediaBridge.markPendingDriveUpload(
      db,
      tableName: 'voice_notes',
      entityId: 'vn_pend_1',
      bucket: 'voice_notes',
      mediaId: 'vn_pend_1',
    );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'pending_drive_upload_v1|malformed_no_pipe',
            value: '{}',
            updatedAt: Value(DateTime.now().toUtc()),
          ),
        );
    final pendingList = await GdriveE2eeMediaBridge.listPendingDriveUploads(db);
    expect(pendingList.length, 1);
    expect(pendingList.first.tableName, 'voice_notes');
    expect(pendingList.first.entityId, 'vn_pend_1');
    await GdriveE2eeMediaBridge.clearPendingDriveUpload(
      db,
      'voice_notes',
      'vn_pend_1',
    );
    expect(await GdriveE2eeMediaBridge.listPendingDriveUploads(db), isEmpty);

    // sealMediaBytes / openMediaBytes vazio + detecção de SHA-256 adulterado (box re-selada não é suficiente se header diverge? Sim!)
    final phrase = RecoveryCrypto.createPhrase();
    final key = await RecoveryCrypto.keyFromPhrase(phrase);
    final sealedEmpty = await GdriveE2eeMediaBridge.sealMediaBytes(
      key: key,
      owner: ownerId,
      bucket: 'voice_notes',
      mediaId: 'empty_1',
      plaintextBytes: Uint8List(0),
    );
    final openedEmpty = await GdriveE2eeMediaBridge.openMediaBytes(
      key: key,
      owner: ownerId,
      bucket: 'voice_notes',
      mediaId: 'empty_1',
      sealedBytes: sealedEmpty,
    );
    expect(openedEmpty, isEmpty);

    final sealedData = await GdriveE2eeMediaBridge.sealMediaBytes(
      key: key,
      owner: ownerId,
      bucket: 'voice_notes',
      mediaId: 'sha_1',
      plaintextBytes: Uint8List.fromList(utf8.encode('audio original')),
    );
    final tamperedJson =
        jsonDecode(utf8.decode(sealedData)) as Map<String, dynamic>;
    tamperedJson['plaintextSha256'] = 'deadbeef' * 8;
    await expectLater(
      GdriveE2eeMediaBridge.openMediaBytes(
        key: key,
        owner: ownerId,
        bucket: 'voice_notes',
        mediaId: 'sha_1',
        sealedBytes: Uint8List.fromList(utf8.encode(jsonEncode(tamperedJson))),
      ),
      throwsA(isA<StateError>()),
    );

    // uploadEncryptedMedia PATCH quando referência já existe no appKvStore
    final driveServer = _InMemoryDriveServer();
    final bridge = GdriveE2eeMediaBridge(
      driveFactory: (_) => GoogleDriveAppDataService(
        tokenProvider: ({bool interactive = false}) async => 'tok-patch',
        httpClient: driveServer.createMockClient(),
      ),
    );
    final ref1 = await bridge.uploadEncryptedMedia(
      db: db,
      key: key,
      owner: ownerId,
      tableName: 'voice_notes',
      entityId: 'vn_patch',
      bucket: 'voice_notes',
      mediaId: 'vn_patch',
      plaintextBytes: Uint8List.fromList([1, 2, 3, 4]),
      ownerEmailHint: 'pioneiro@gmail.com',
    );
    expect(driveServer.patchHits, 0);
    final ref2 = await bridge.uploadEncryptedMedia(
      db: db,
      key: key,
      owner: ownerId,
      tableName: 'voice_notes',
      entityId: 'vn_patch',
      bucket: 'voice_notes',
      mediaId: 'vn_patch',
      plaintextBytes: Uint8List.fromList([5, 6, 7, 8, 9]),
      ownerEmailHint: 'pioneiro@gmail.com',
    );
    expect(driveServer.patchHits, 1);
    expect(ref2.fileId, ref1.fileId);
  });

  test('falha do Drive adiamento seguro em pending_drive_upload, flushPendingDriveUploads multi-mídia e offload inbox >700 KiB', () async {
    final tmpDir = Directory.systemTemp.createTempSync('fa_drive_sync_test_');
    addTearDown(() => tmpDir.deleteSync(recursive: true));

    final driveServer = _InMemoryDriveServer();
    final recordTransport = _InMemoryRecordTransport();
    final vaultTransport = _SpyVaultTransport(ownerId);
    final fakeSupa = SupabaseClient(
      'https://example.supabase.co',
      'anon-key',
      httpClient: MockClient(
        (req) async => http.Response('{"error":"no storage fallback"}', 500),
      ),
    );

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final dbPeer = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(() async {
      await db.close();
      await dbPeer.close();
    });
    final repo = AppRepository(db);
    final repoPeer = AppRepository(dbPeer);
    final e2ee = E2eeService(
      client: fakeSupa,
      db: db,
      vaultTransportOverride: vaultTransport,
      recordTransportOverride: recordTransport,
    );
    final phrase = await e2ee.setupNewVault(ownerId);
    final key = (await e2ee.getKey(ownerId))!;

    await EmailAccountsManager.saveAccount(
      db,
      EmailAccount(
        id: 'gm_1',
        name: 'Gmail',
        email: 'padrao@gmail.com',
        providerType: EmailProviderType.google,
        incomingHost: 'gmail.googleapis.com',
        incomingPort: 443,
        incomingProtocol: 'gmail_api',
        outgoingHost: 'gmail.googleapis.com',
        outgoingPort: 443,
        outgoingSecurity: 'ssl',
        outgoingProtocol: 'gmail_api',
        username: 'padrao@gmail.com',
        createdAt: DateTime.utc(2026, 2, 1),
      ),
    );

    final now = DateTime.now().toUtc();
    const personId = 'person_media_1';
    await db
        .into(db.people)
        .insert(
          PeopleCompanion.insert(
            id: personId,
            name: 'Morador Teste',
            firstContactAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );

    final vnFile = File(p.join(tmpDir.path, 'vn_offline.m4a'))
      ..writeAsBytesSync(Uint8List.fromList(List.filled(64, 42)));
    final ticunaFile = File(p.join(tmpDir.path, 'ticuna_offline.m4a'))
      ..writeAsBytesSync(Uint8List.fromList(List.filled(48, 77)));

    await db
        .into(db.voiceNotes)
        .insert(
          VoiceNotesCompanion.insert(
            id: 'vn_pend_1',
            personId: personId,
            audioFilePath: Value(vnFile.path),
            transcription: 'Observação offline',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.ticunaWords)
        .insert(
          TicunaWordsCompanion.insert(
            id: 'tw_pend_1',
            word: 'Ngechiga',
            translation: 'Paz',
            audioPath: Value(ticunaFile.path),
            createdAt: now.toIso8601String(),
            updatedAt: now.toIso8601String(),
          ),
        );
    final photoPayload = base64Encode(
      Uint8List.fromList([0xFF, 0xD8, 1, 2, 3]),
    );
    await db
        .into(db.personPhotos)
        .insert(
          PersonPhotosCompanion.insert(
            id: 'ph_pend_1',
            personId: personId,
            photoType: 'frente',
            imageData: Value('data:image/jpeg;base64,$photoPayload'),
            createdAt: now,
          ),
        );
    await db
        .into(db.knowledgeDocuments)
        .insert(
          KnowledgeDocumentsCompanion.insert(
            id: 'doc_pend_1',
            title: 'Esboço Offline',
            fileName: 'esboco.pdf',
            fileType: 'pdf',
            fileSize: 16,
            filePath: 'esboco.pdf',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'doc_bytes_doc_pend_1',
            value: base64Encode(utf8.encode('PDF bytes offline')),
            updatedAt: Value(now),
          ),
        );
    for (final op in [
      ('voice_notes', 'vn_pend_1'),
      ('ticuna_words', 'tw_pend_1'),
      ('person_photos', 'ph_pend_1'),
      ('knowledge_documents', 'doc_pend_1'),
    ]) {
      await repo.recordSyncOperation(
        entityType: op.$1,
        entityId: op.$2,
        operation: 'INSERT',
        payload: {'id': op.$2},
      );
    }

    // 1) Drive indisponível durante push -> marca pending_drive_upload sem tocar Supabase Storage
    final downBridge = GdriveE2eeMediaBridge(
      driveFactory: (_) => GoogleDriveAppDataService(
        tokenProvider: ({bool interactive = false}) async => null,
      ),
    );
    final syncDown = SupabaseSyncService(
      db: db,
      repository: repo,
      supabaseUrl: 'https://example.supabase.co',
      supabaseAnonKey: 'anon-key',
      clientOverride: fakeSupa,
      allowEncryptedSyncForTesting: true,
      authenticatedOwnerOverrideForTesting: ownerId,
      e2eeServiceOverride: e2ee,
      gdriveMediaBridgeOverride: downBridge,
    );
    final pushPendingRes = await syncDown.sync();
    expect(pushPendingRes.failureCount, 4);
    expect(pushPendingRes.errors, isNotEmpty);
    final pendingAfterDown =
        await GdriveE2eeMediaBridge.listPendingDriveUploads(db);
    expect(pendingAfterDown.length, 4);

    // Entidade órfã marcada manualmente como pendente para validar limpeza no flush seguinte
    await GdriveE2eeMediaBridge.markPendingDriveUpload(
      db,
      tableName: 'voice_notes',
      entityId: 'vn_deleted_orphan',
      bucket: 'voice_notes',
      mediaId: 'vn_deleted_orphan',
    );

    // Verifica tratamentos de erro em _uploadEncryptedMediaIfApplicable (registros ou binários ausentes)
    final missingErrors = <String>[];
    final transfer = EncryptedMediaTransfer(
      client: fakeSupa,
      owner: ownerId,
      key: key,
    );
    for (final missingTable in [
      'voice_notes',
      'knowledge_documents',
      'person_photos',
    ]) {
      final miss = await syncDown.uploadEncryptedMediaForTesting(
        tableName: missingTable,
        entityId: 'nao_existe',
        cleanPayload: {'id': 'nao_existe'},
        transfer: transfer,
        errors: missingErrors,
      );
      expect(miss.success, isFalse);
    }
    final missTicuna = await syncDown.uploadEncryptedMediaForTesting(
      tableName: 'ticuna_words',
      entityId: 'tw_missing_file',
      cleanPayload: {'audio_path': p.join(tmpDir.path, 'absent.m4a')},
      transfer: transfer,
      errors: missingErrors,
    );
    expect(missTicuna.success, isFalse);
    expect(missingErrors.length, 4);

    // 2) Drive online -> flushPendingDriveUploads envia todos os 4 itens e remove órfão
    final upBridge = GdriveE2eeMediaBridge(
      driveFactory: (_) => GoogleDriveAppDataService(
        tokenProvider: ({bool interactive = false}) async => 'tok-ok',
        httpClient: driveServer.createMockClient(),
      ),
    );
    final syncUp = SupabaseSyncService(
      db: db,
      repository: repo,
      supabaseUrl: 'https://example.supabase.co',
      supabaseAnonKey: 'anon-key',
      clientOverride: fakeSupa,
      allowEncryptedSyncForTesting: true,
      authenticatedOwnerOverrideForTesting: ownerId,
      e2eeServiceOverride: e2ee,
      gdriveMediaBridgeOverride: upBridge,
    );
    final flushed = await syncUp.flushPendingDriveUploads();
    expect(flushed, 4);
    expect(await GdriveE2eeMediaBridge.listPendingDriveUploads(db), isEmpty);
    expect(driveServer.blobs.length, 4);

    // Envia ponteiros atualizados ao recordTransport e baixa ph_pend_1 / vn_pend_1 no aparelho peer
    final flushPush = await syncUp.sync();
    expect(flushPush.failureCount, 0);

    // Offload >700 KiB de inbox_entries (metadata como Map + bodyHtml >16KiB + attachments rawBytes + content >16KiB)
    const inboxId = 'inbox_big_1';
    final hugeHtml = '<p>${'Conteudo extenso HTML ' * 1000}</p>';
    final hugeText = 'Texto longo ' * 2000;
    final bigRawB64 = base64Encode(
      Uint8List.fromList(List.filled(760 * 1024, 9)),
    );
    final inboxMetaObj = <String, dynamic>{
      'email': {
        'rawEmlBase64': bigRawB64,
        'bodyHtml': hugeHtml,
        'bodyText': hugeText,
        'attachments': [
          {'fileName': 'anexo.bin', 'rawBytes': 'AAAA', 'base64': 'BBBB'},
        ],
      },
    };
    await db
        .into(db.inboxEntries)
        .insert(
          InboxEntriesCompanion.insert(
            id: inboxId,
            content: 'X' * 20000,
            metadata: Value(jsonEncode(inboxMetaObj)),
            attachments: const Value('[]'),
            capturedAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );
    final inboxPayload = <String, dynamic>{
      'id': inboxId,
      'content': 'X' * 20000,
      'metadata': inboxMetaObj,
      'attachments': '[]',
    };
    final inboxErrs = <String>[];
    final inboxUploadRes = await syncUp.uploadEncryptedMediaForTesting(
      tableName: 'inbox_entries',
      entityId: inboxId,
      cleanPayload: inboxPayload,
      transfer: transfer,
      errors: inboxErrs,
    );
    expect(inboxUploadRes.success, isTrue);
    expect(inboxErrs, isEmpty);
    expect(inboxPayload['e2ee_media_storage'], 'gdrive_appdata');
    expect((inboxPayload['content'] as String).length, 16384);
    final strippedMeta =
        jsonDecode(inboxPayload['metadata'] as String) as Map<String, dynamic>;
    expect(strippedMeta['bodyHydratedFromVaultPending'], isTrue);
    final rehydratedOk = await syncUp.downloadEncryptedMediaForTesting(
      tableName: 'inbox_entries',
      entityId: inboxId,
      transfer: transfer,
    );
    expect(rehydratedOk, isTrue);

    // Download on-demand sem ponteiro Drive e sem cliente Supabase -> false fail-safe + pendente
    final missingDownloadOk = await syncUp.downloadEncryptedMediaOnDemand(
      tableName: 'voice_notes',
      entityId: 'nao_tem_ref',
    );
    expect(missingDownloadOk, isFalse);

    // Aparelho peer baixa mídia do Drive automaticamente durante sync()
    final e2eePeer = E2eeService(
      client: fakeSupa,
      db: dbPeer,
      vaultTransportOverride: vaultTransport,
      recordTransportOverride: recordTransport,
    );
    await e2eePeer.restoreVault(ownerId, phrase);
    final syncPeer = SupabaseSyncService(
      db: dbPeer,
      repository: repoPeer,
      supabaseUrl: 'https://example.supabase.co',
      supabaseAnonKey: 'anon-key',
      clientOverride: fakeSupa,
      allowEncryptedSyncForTesting: true,
      authenticatedOwnerOverrideForTesting: ownerId,
      e2eeServiceOverride: e2eePeer,
      gdriveMediaBridgeOverride: upBridge,
      documentsDirectoryProvider: () async => tmpDir.path,
    );
    final peerRes = await syncPeer.sync();
    expect(peerRes.failureCount, 0);
    final downloadedPhoto = await (dbPeer.select(
      dbPeer.personPhotos,
    )..where((t) => t.id.equals('ph_pend_1'))).getSingleOrNull();
    expect(downloadedPhoto, isNotNull);

    // Keep-alive: estado sem URL Supabase e pingNow com erro de rede/fallback falhando
    final keepalive = SupabaseKeepaliveService(
      rpcCallerOverride: () async => {'ok': false},
    );
    final emptyStatus = await keepalive.getStatus(db);
    expect(
      emptyStatus.dashboardUri.toString(),
      'https://supabase.com/dashboard',
    );
    final falseOkRes = await keepalive.pingNow(db);
    expect(falseOkRes.success, isFalse);

    final keepaliveFallbackFail = SupabaseKeepaliveService(
      rpcCallerOverride: () async =>
          throw Exception('PGRST202: keepalive_ping missing'),
      fallbackQueryOverride: () async => throw Exception('HTTP 540 paused'),
    );
    final fbFailRes = await keepaliveFallbackFail.pingNow(db);
    expect(fbFailRes.success, isFalse);
    expect(fbFailRes.isLikelyPaused, isTrue);

    final keepaliveOffline = SupabaseKeepaliveService();
    final offlinePing = await keepaliveOffline.pingNow(db);
    expect(offlinePing.success, isFalse);

    final keepaliveNetErr = SupabaseKeepaliveService(
      rpcCallerOverride: () async => throw Exception('socket hangup'),
    );
    final netErrRes = await keepaliveNetErr.pingNow(db);
    expect(netErrRes.success, isFalse);
  });
}
