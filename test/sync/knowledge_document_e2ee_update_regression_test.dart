import 'dart:convert';
import 'dart:io';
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
import 'package:ministerio_pessoal/sync/crypto/encrypted_record.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record_sync.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_vault_transport.dart';
import 'package:ministerio_pessoal/sync/gdrive_e2ee_media_bridge.dart';
import 'package:ministerio_pessoal/sync/media_sync_preference_service.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';
import 'package:path/path.dart' as p;
import 'package:supabase_flutter/supabase_flutter.dart';

class _InMemoryRecordTransport implements PaginatedEncryptedRecordTransport {
  int _nextSeq = 1;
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
    final currentRev = cur?.revision ?? 0;
    if (currentRev != expectedRevision) {
      return EncryptedWriteResult(success: false, revision: currentRev);
    }
    final nextRev = expectedRevision + 1;
    final seq = _nextSeq++;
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
  }) async {
    final res = rows.values.where((r) => r.serverSeq > sinceSeq).toList()
      ..sort((a, b) => a.serverSeq.compareTo(b.serverSeq));
    return res.take(limit).toList();
  }
}

class _InMemoryVaultTransport implements RecoveryVaultTransport {
  final Map<String, Map<String, dynamic>> vaults = {};
  final String owner;

  _InMemoryVaultTransport(this.owner);

  @override
  Future<Map<String, dynamic>?> fetch() async => vaults[owner];

  @override
  Future<bool> createIfAbsent(Map<String, dynamic> proposed) async {
    if (vaults.containsKey(owner)) return false;
    vaults[owner] = Map<String, dynamic>.from(proposed);
    return true;
  }
}

class _RecordingDriveServer {
  int uploadCount = 0;
  final Map<String, Uint8List> blobs = {};

  http.Client createClient() {
    return MockClient((req) async {
      if ((req.method == 'POST' || req.method == 'PATCH') &&
          req.url.path.contains('/upload/drive/v3/files')) {
        uploadCount++;
        final id = 'drv_file_$uploadCount';
        blobs[id] = Uint8List.fromList(req.bodyBytes);
        return http.Response(
          jsonEncode({
            'id': id,
            'name': '$id.enc',
            'size': '${req.bodyBytes.length}',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('Unhandled: ${req.method} ${req.url}', 400);
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ownerId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

  late AppDatabase db;
  late AppRepository repo;
  late SupabaseClient fakeSupa;
  late _InMemoryRecordTransport recordTransport;
  late _RecordingDriveServer driveServer;
  late E2eeService e2ee;
  late SupabaseSyncService syncService;
  late Directory tmpDir;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    RecoveryKeyStore.resetForTesting();
    tmpDir = await Directory.systemTemp.createTemp('fa_kd_e2ee_reg_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = AppRepository(db);
    fakeSupa = SupabaseClient(
      'https://example.supabase.co',
      'anon-key',
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({'error': 'unexpected storage call'}),
          500,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    recordTransport = _InMemoryRecordTransport();
    driveServer = _RecordingDriveServer();
    e2ee = E2eeService(
      client: fakeSupa,
      db: db,
      vaultTransportOverride: _InMemoryVaultTransport(ownerId),
      recordTransportOverride: recordTransport,
    );
    await e2ee.setupNewVault(ownerId);
    final driveBridge = GdriveE2eeMediaBridge(
      driveFactory: (_) => GoogleDriveAppDataService(
        tokenProvider: ({bool interactive = false}) async => 'tok-test',
        httpClient: driveServer.createClient(),
      ),
    );
    syncService = SupabaseSyncService(
      db: db,
      repository: repo,
      supabaseUrl: 'https://example.supabase.co',
      supabaseAnonKey: 'anon-key',
      clientOverride: fakeSupa,
      allowEncryptedSyncForTesting: true,
      authenticatedOwnerOverrideForTesting: ownerId,
      e2eeServiceOverride: e2ee,
      gdriveMediaBridgeOverride: driveBridge,
      documentsDirectoryProvider: () async => tmpDir.path,
    );
  });

  tearDown(() async {
    removeCachedWebDocumentBytes('doc_ram_cache');
    await db.close();
    if (await tmpDir.exists()) {
      await tmpDir.delete(recursive: true);
    }
  });

  Future<void> insertDoc({
    required String id,
    required String filePath,
    String fileName = 'S-26_teste.pdf',
    String title = 'S-26 Teste',
  }) async {
    final now = DateTime.now().toUtc();
    await db
        .into(db.knowledgeDocuments)
        .insert(
          KnowledgeDocumentsCompanion.insert(
            id: id,
            title: title,
            fileName: fileName,
            fileType: 'pdf',
            fileSize: 123,
            filePath: filePath,
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  Future<void> enqueueUpdate(String id, {String title = 'Renomeado'}) async {
    final row = await (db.select(
      db.knowledgeDocuments,
    )..where((t) => t.id.equals(id))).getSingle();
    final map = row.toJson()..['title'] = title;
    await db
        .into(db.syncQueue)
        .insert(
          SyncQueueCompanion.insert(
            id: 'op_$id',
            entityType: 'knowledge_documents',
            entityId: id,
            operation: 'UPDATE',
            payload: jsonEncode(map),
            createdAt: DateTime.now().toUtc(),
            status: const Value('pending'),
          ),
        );
  }

  test('UPDATE de metadados preserva referência gdrive:// completa sem binário local', () async {
    const docId = 'doc_gdrive_meta_only';
    await insertDoc(id: docId, filePath: 'doc_bytes://$docId', title: 'Antigo');
    await GdriveE2eeMediaBridge.saveReference(
      db,
      GdriveMediaReference(
        tableName: 'knowledge_documents',
        entityId: docId,
        bucket: 'knowledge_vault',
        mediaId: docId,
        fileId: 'drv_existing_42',
        ownerEmail: 'conta@gmail.com',
        sha256: 'abc123',
        sizeBytes: 4096,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    await enqueueUpdate(docId, title: 'S-26 Padronizado');

    final res = await syncService.sync();
    expect(res.failureCount, 0);
    expect(res.successCount, 1);
    expect(driveServer.uploadCount, 0);

    final key = (await e2ee.getKey(ownerId))!;
    final remote = recordTransport.rows.values.single;
    final opened = await EncryptedRecord.open(
      key: key,
      owner: ownerId,
      routeId: remote.route,
      revision: remote.revision,
      envelope: remote.envelope,
    );
    final data = opened['data'] as Map<String, dynamic>;
    expect(data['filePath'], 'gdrive://knowledge_vault/$docId');
    expect(data['e2ee_media_storage'], 'gdrive_appdata');
    expect(data['e2ee_drive_file_id'], 'drv_existing_42');
    expect(data['e2ee_drive_owner_email'], 'conta@gmail.com');
    expect(data['e2ee_media_sha256'], 'abc123');
    expect(data['e2ee_media_bytes'], 4096);
    expect(data['e2ee_media_bucket'], 'knowledge_vault');
    expect(data['e2ee_media_id'], docId);
  });

  test('UPDATE de metadados preserva ponteiro e2ee:// e active_media_version sem binário local', () async {
    const docId = 'doc_e2ee_meta_only';
    await insertDoc(id: docId, filePath: 'e2ee://knowledge_vault/$docId');
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'active_media_version_knowledge_documents_$docId',
            value: 'v_999',
            updatedAt: Value(DateTime.now().toUtc()),
          ),
        );
    await enqueueUpdate(docId, title: 'Novo Título E2EE');

    final res = await syncService.sync();
    expect(res.failureCount, 0);
    expect(res.successCount, 1);

    final key = (await e2ee.getKey(ownerId))!;
    final remote = recordTransport.rows.values.single;
    final opened = await EncryptedRecord.open(
      key: key,
      owner: ownerId,
      routeId: remote.route,
      revision: remote.revision,
      envelope: remote.envelope,
    );
    final data = opened['data'] as Map<String, dynamic>;
    expect(data['filePath'], 'e2ee://knowledge_vault/$docId');
    expect(data['e2ee_media_bucket'], 'knowledge_vault');
    expect(data['e2ee_media_id'], docId);
    expect(data['e2ee_media_version'], 'v_999');
  });

  test(
    'localOnly permite UPDATE de metadados mesmo sem binário local',
    () async {
      const docId = 'doc_local_only';
      await MediaSyncPreferenceService.setPolicy(
        db,
        MediaSyncCategory.knowledgeDocuments,
        MediaDownloadPolicy.localOnly,
      );
      await insertDoc(id: docId, filePath: 'doc_bytes://$docId');
      await enqueueUpdate(docId, title: 'Apenas Local');

      final res = await syncService.sync();
      expect(res.failureCount, 0);
      expect(res.successCount, 1);
      expect(driveServer.uploadCount, 0);
    },
  );

  test('fallbacks encontram bytes em RAM de sessão, cong_acc_doc_ (mesmo com doc_bytes_ corrompido) e nome no IO', () async {
    final key = (await e2ee.getKey(ownerId))!;
    final transfer = EncryptedMediaTransfer(
      client: fakeSupa,
      owner: ownerId,
      key: key,
    );
    final errs = <String>[];

    // 1) Cache RAM de sessão (arquivos > 4 MiB na Web)
    const ramId = 'doc_ram_cache';
    await insertDoc(id: ramId, filePath: 'doc_bytes://$ramId');
    cacheWebLargeDocumentBytes(
      ramId,
      Uint8List.fromList(utf8.encode('%PDF-1.7 ram')),
      pin: true,
    );
    final ramRes = await syncService.uploadEncryptedMediaForTesting(
      tableName: 'knowledge_documents',
      entityId: ramId,
      cleanPayload: {'id': ramId},
      transfer: transfer,
      errors: errs,
    );
    expect(ramRes.success, isTrue);

    // 2) Chave legada cong_acc_doc_ mesmo quando doc_bytes_ está corrompido
    const legacyId = 'doc_legacy_kv';
    await insertDoc(id: legacyId, filePath: 'doc_bytes://$legacyId');
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'doc_bytes_$legacyId',
            value: '!!!not-valid-base64!!!',
            updatedAt: Value(DateTime.now().toUtc()),
          ),
        );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'cong_acc_doc_$legacyId',
            value: base64Encode(utf8.encode('%PDF-1.7 legacy')),
            updatedAt: Value(DateTime.now().toUtc()),
          ),
        );
    final legRes = await syncService.uploadEncryptedMediaForTesting(
      tableName: 'knowledge_documents',
      entityId: legacyId,
      cleanPayload: {'id': legacyId},
      transfer: transfer,
      errors: errs,
    );
    expect(legRes.success, isTrue);

    // 3) Fallback IO por fileName em documents/<fileName>
    const ioId = 'doc_io_fallback';
    const ioName = 'relatorio_s26_recuperado.pdf';
    final docsDir = Directory(p.join(tmpDir.path, 'documents'));
    await docsDir.create(recursive: true);
    await File(p.join(docsDir.path, ioName))
        .writeAsBytes(utf8.encode('%PDF-1.7 io'), flush: true);
    await insertDoc(
      id: ioId,
      fileName: ioName,
      filePath: '/caminho/antigo/inexistente/$ioName',
    );
    final ioRes = await syncService.uploadEncryptedMediaForTesting(
      tableName: 'knowledge_documents',
      entityId: ioId,
      cleanPayload: {'id': ioId},
      transfer: transfer,
      errors: errs,
    );
    expect(ioRes.success, isTrue);
    expect(errs, isEmpty);
    expect(driveServer.uploadCount, 3);
  });

  test('falha fechada (zero fallback plaintext) e grava causa exata em sync_queue.lastError quando binário e referência estão ausentes', () async {
    const missingId = 'doc_missing_both';
    await insertDoc(
      id: missingId,
      fileName: 'perdido.pdf',
      filePath: 'doc_bytes://$missingId',
    );
    await enqueueUpdate(missingId, title: 'Sem Binário');

    const danglingDriveId = 'doc_dangling_gdrive';
    await insertDoc(
      id: danglingDriveId,
      fileName: 'sem_file_id.pdf',
      filePath: 'gdrive://knowledge_vault/$danglingDriveId',
    );
    await enqueueUpdate(danglingDriveId, title: 'Drive Sem FileId');

    final res = await syncService.sync();
    expect(res.failureCount, 2);
    expect(res.successCount, 0);
    expect(recordTransport.rows, isEmpty);

    final opMissing = await (db.select(
      db.syncQueue,
    )..where((t) => t.entityId.equals(missingId))).getSingle();
    expect(opMissing.lastError, contains('Binário do documento ausente'));
    expect(opMissing.lastError, contains('perdido.pdf'));
    expect(opMissing.lastError, contains('zero fallback plaintext'));

    final opDangling = await (db.select(
      db.syncQueue,
    )..where((t) => t.entityId.equals(danglingDriveId))).getSingle();
    expect(opDangling.lastError, contains('Binário do documento ausente'));
    expect(opDangling.lastError, contains('sem_file_id.pdf'));
    expect(opDangling.lastError, contains('zero fallback plaintext'));
  });
}
