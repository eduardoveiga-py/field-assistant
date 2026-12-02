import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/google/google_drive_appdata_service.dart';
import 'package:ministerio_pessoal/sync/crypto/e2ee_service.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_media_transfer.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record_sync.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_vault_transport.dart';
import 'package:ministerio_pessoal/sync/gdrive_e2ee_media_bridge.dart';
import 'package:ministerio_pessoal/sync/supabase_media_migration_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MemRecordTransport implements PaginatedEncryptedRecordTransport {
  int _seq = 1;
  final Map<String, EncryptedRemoteRecord> rows = {};

  @override
  Future<EncryptedRemoteRecord?> fetch(String route) async => rows[route];

  @override
  Future<EncryptedWriteResult> compareAndSwap({
    required String route,
    required int expectedRevision,
    required Map<String, dynamic> envelope,
  }) async {
    final cur = rows[route];
    final rev = cur?.revision ?? 0;
    if (rev != expectedRevision) {
      return EncryptedWriteResult(success: false, revision: rev);
    }
    final nextRev = expectedRevision + 1;
    final seq = _seq++;
    rows[route] = EncryptedRemoteRecord(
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
  }) async => const [];
}

class _MemVaultTransport implements RecoveryVaultTransport {
  final Map<String, Map<String, dynamic>> vaults = {};
  final String owner;

  _MemVaultTransport(this.owner);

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
  const ownerId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    RecoveryKeyStore.resetForTesting();
  });

  test('migra mídia legada do Supabase Storage -> Google Drive com verificação SHA-256 e aborta deleção se Drive falhar', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = AppRepository(db);

    final storageObjects = <String, Uint8List>{};
    final deleteRequests = <String>[];

    Uint8List extractMultipartOrRawBody(http.Request request) {
      final raw = request.bodyBytes;
      final contentType = request.headers['content-type'] ?? '';
      if (!contentType.contains('multipart/')) {
        return Uint8List.fromList(raw);
      }
      final boundaryMatch = RegExp(r'boundary=([^\s;]+)')
          .firstMatch(contentType);
      if (boundaryMatch == null) return Uint8List.fromList(raw);
      final boundary = '--${boundaryMatch.group(1)!.replaceAll('"', '')}';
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
        var body = part.substring(sep + sepLen);
        if (body.endsWith('\r\n')) {
          body = body.substring(0, body.length - 2);
        } else if (body.endsWith('\n')) {
          body = body.substring(0, body.length - 1);
        }
        if (headers.contains('content-transfer-encoding: base64')) {
          return Uint8List.fromList(base64Decode(body.trim()));
        }
        return Uint8List.fromList(latin1.encode(body));
      }
      return Uint8List.fromList(raw);
    }

    final fakeSupa = SupabaseClient(
      'https://example.supabase.co',
      'anon-key',
      httpClient: MockClient((req) async {
        final urlStr = req.url.toString();
        if (req.method == 'POST' && urlStr.contains('/storage/v1/object/')) {
          final key = req.url.path.split('/storage/v1/object/').last;
          storageObjects[key] = extractMultipartOrRawBody(req);
          return http.Response(jsonEncode({'Key': key}), 200);
        }
        if (req.method == 'GET' && urlStr.contains('/storage/v1/object/')) {
          final key = req.url.path.split('/storage/v1/object/').last;
          final bytes = storageObjects[key];
          if (bytes == null) return http.Response('Missing', 404);
          return http.Response.bytes(bytes, 200);
        }
        if (req.method == 'DELETE' && urlStr.contains('/storage/v1/object/')) {
          final bodyText = utf8.decode(req.bodyBytes);
          deleteRequests.add(bodyText);
          return http.Response(jsonEncode([]), 200);
        }
        return http.Response('Unhandled $urlStr', 400);
      }),
    );

    final recTransport = _MemRecordTransport();
    final vaultTransport = _MemVaultTransport(ownerId);
    final e2ee = E2eeService(
      client: fakeSupa,
      db: db,
      vaultTransportOverride: vaultTransport,
      recordTransportOverride: recTransport,
    );
    await e2ee.setupNewVault(ownerId);
    final key = (await e2ee.getKey(ownerId))!;

    const docId = 'legacy_doc_1';
    final now = DateTime.now().toUtc();
    await db
        .into(db.knowledgeDocuments)
        .insert(
          KnowledgeDocumentsCompanion.insert(
            id: docId,
            title: 'Relatório Legado',
            fileName: 'relatorio_legado.pdf',
            fileType: 'pdf',
            fileSize: 32,
            filePath: 'e2ee://knowledge_vault/$docId',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'e2ee_media_version_v1_knowledge_documents_$docId',
            value: '1700000001',
            updatedAt: Value(now),
          ),
        );

    final transfer = EncryptedMediaTransfer(
      client: fakeSupa,
      owner: ownerId,
      key: key,
    );
    final legacyPlaintext = Uint8List.fromList(
      utf8.encode('conteudo pdf legado secreto 123'),
    );
    await transfer.uploadEncrypted(
      bucket: 'knowledge_vault',
      mediaId: docId,
      plaintextBytes: legacyPlaintext,
      versionId: '1700000001',
    );
    expect(storageObjects, isNotEmpty);

    const service = SupabaseMediaMigrationService();
    final candidates = await service.inspectMigratableSupabaseMedia(db);
    expect(candidates.length, 1);
    expect(candidates.first.entityId, docId);

    // 1) Simula falha no upload para o Google Drive -> NÃO pode apagar nada do Supabase
    final failingBridge = GdriveE2eeMediaBridge(
      driveFactory: (_) => GoogleDriveAppDataService(
        tokenProvider: ({bool interactive = false}) async => null,
      ),
    );
    final failReport = await service.migrateLegacyMediaToDrive(
      db: db,
      repository: repo,
      e2eeService: e2ee,
      ownerId: ownerId,
      legacyTransfer: transfer,
      loadLocalMap: (t, id) async => {'id': id, 'title': 'Relatório Legado'},
      gdriveBridge: failingBridge,
    );
    expect(failReport.migratedCount, 0);
    expect(failReport.supabaseDeletedCount, 0);
    expect(failReport.hasErrors, isTrue);
    expect(deleteRequests, isEmpty);

    // 2) Agora Drive online -> sobe cifrado, verifica roundtrip SHA-256, publica CAS e só então remove Supabase
    final driveBlobs = <String, Uint8List>{};
    final workingBridge = GdriveE2eeMediaBridge(
      driveFactory: (_) => GoogleDriveAppDataService(
        tokenProvider: ({bool interactive = false}) async => 'tok-ok',
        httpClient: MockClient((req) async {
          if (req.method == 'POST') {
            final bytes = extractMultipartOrRawBody(req);
            driveBlobs['drv_migrated_1'] = bytes;
            return http.Response(
              jsonEncode({'id': 'drv_migrated_1', 'size': '${bytes.length}'}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.method == 'GET') {
            return http.Response.bytes(
              driveBlobs['drv_migrated_1']!,
              200,
              headers: {'content-type': 'application/octet-stream'},
            );
          }
          return http.Response('', 400);
        }),
      ),
    );

    final okReport = await service.migrateLegacyMediaToDrive(
      db: db,
      repository: repo,
      e2eeService: e2ee,
      ownerId: ownerId,
      legacyTransfer: transfer,
      loadLocalMap: (t, id) async => {
        'id': id,
        'title': 'Relatório Legado',
        'fileName': 'relatorio_legado.pdf',
        'fileType': 'pdf',
        'fileSize': legacyPlaintext.length,
        'filePath': 'e2ee://knowledge_vault/$docId',
      },
      gdriveBridge: workingBridge,
    );
    expect(okReport.migratedCount, 1);
    expect(okReport.supabaseDeletedCount, 1);
    expect(okReport.hasErrors, isFalse);
    expect(deleteRequests, isNotEmpty);

    final driveRef = await GdriveE2eeMediaBridge.loadReference(
      db,
      'knowledge_documents',
      docId,
    );
    expect(driveRef?.fileId, 'drv_migrated_1');

    expect(await service.inspectMigratableSupabaseMedia(db), isEmpty);
  });
}
