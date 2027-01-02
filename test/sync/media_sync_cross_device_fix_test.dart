import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/google/google_drive_appdata_service.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_models.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_repository.dart';
import 'package:ministerio_pessoal/sync/crypto/e2ee_service.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_media_transfer.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_crypto.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/gdrive_e2ee_media_bridge.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MockDriveAppData {
  int seq = 1;
  int createHits = 0;
  int patchHits = 0;
  int listHits = 0;
  final Map<String, Uint8List> blobs = {};
  final Map<String, Map<String, dynamic>> meta = {};
  final Set<String> deletedIds = {};

  http.Client client() => MockClient((req) async {
    if (req.method == 'POST' &&
        req.url.path.contains('/upload/drive/v3/files')) {
      createHits++;
      final id = 'drv_${seq++}';
      final payload = _extractMedia(req);
      final jsonMeta = _extractJsonMeta(req);
      blobs[id] = payload;
      meta[id] = {
        'id': id,
        'name': jsonMeta['name'] ?? '$id.enc',
        'size': '${payload.length}',
        'modifiedTime': DateTime.now()
            .toUtc()
            .add(Duration(seconds: seq))
            .toIso8601String(),
        'appProperties': jsonMeta['appProperties'] ?? <String, dynamic>{},
      };
      return http.Response(
        jsonEncode(meta[id]),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    if (req.method == 'PATCH' &&
        req.url.path.contains('/upload/drive/v3/files/')) {
      patchHits++;
      final fileId = req.url.pathSegments.last;
      if (deletedIds.contains(fileId) || !blobs.containsKey(fileId)) {
        return http.Response(
          jsonEncode({
            'error': {'code': 404, 'message': 'File not found: $fileId'},
          }),
          404,
          headers: {'content-type': 'application/json'},
        );
      }
      final payload = _extractMedia(req);
      blobs[fileId] = payload;
      meta[fileId] = {
        ...?meta[fileId],
        'size': '${payload.length}',
        'modifiedTime': DateTime.now().toUtc().toIso8601String(),
      };
      return http.Response(
        jsonEncode(meta[fileId]),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    if (req.method == 'GET' && req.url.path.endsWith('/drive/v3/files')) {
      listHits++;
      final q = req.url.queryParameters['q'] ?? '';
      final nameMatch = RegExp(r"name = '([^']+)'").firstMatch(q);
      final wanted = nameMatch?.group(1);
      final files = meta.values
          .where((m) => !deletedIds.contains(m['id']))
          .where((m) => wanted == null || m['name'] == wanted)
          .toList();
      return http.Response(
        jsonEncode({'files': files}),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    if (req.method == 'GET' && req.url.path.contains('/drive/v3/files/')) {
      final fileId = req.url.pathSegments.last;
      if (deletedIds.contains(fileId) || !blobs.containsKey(fileId)) {
        return http.Response(
          jsonEncode({
            'error': {'code': 404, 'message': 'Not found'},
          }),
          404,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response.bytes(
        blobs[fileId]!,
        200,
        headers: {'content-type': 'application/octet-stream'},
      );
    }

    return http.Response('Unhandled ${req.method} ${req.url}', 400);
  });

  Uint8List _extractMedia(http.Request req) {
    final ct = req.headers['content-type'] ?? '';
    final bMatch = RegExp(r'boundary=([^\s;]+)').firstMatch(ct);
    if (bMatch == null) return Uint8List.fromList(req.bodyBytes);
    final boundary = '--${bMatch.group(1)!.replaceAll('"', '')}';
    final text = latin1.decode(req.bodyBytes);
    final parts = text.split(boundary);
    for (var i = parts.length - 1; i >= 0; i--) {
      final part = parts[i];
      if (part.trim().isEmpty || part.trim() == '--') continue;
      final sepIdx = part.indexOf('\r\n\r\n');
      final sep = sepIdx != -1 ? sepIdx : part.indexOf('\n\n');
      final sepLen = sepIdx != -1 ? 4 : 2;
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
    return Uint8List.fromList(req.bodyBytes);
  }

  Map<String, dynamic> _extractJsonMeta(http.Request req) {
    final ct = req.headers['content-type'] ?? '';
    final bMatch = RegExp(r'boundary=([^\s;]+)').firstMatch(ct);
    if (bMatch == null) return const {};
    final boundary = '--${bMatch.group(1)!.replaceAll('"', '')}';
    final text = latin1.decode(req.bodyBytes);
    for (final part in text.split(boundary)) {
      if (!part.toLowerCase().contains('application/json')) continue;
      final sepIdx = part.indexOf('\r\n\r\n');
      final sep = sepIdx != -1 ? sepIdx : part.indexOf('\n\n');
      final sepLen = sepIdx != -1 ? 4 : 2;
      if (sep == -1) continue;
      final body = part.substring(sep + sepLen).trim();
      try {
        final decoded = jsonDecode(utf8.decode(latin1.encode(body)));
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return const {};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Cross-device media sync regression fixes', () {
    late AppDatabase db;
    late CongregationAccountsRepository repo;
    late Directory tempDir;

    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repo = CongregationAccountsRepository(db: db);
      tempDir = await Directory.systemTemp.createTemp('fa_media_sync_test_');
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('loadDocumentBytes reads file saved on disk via knowledge_documents.filePath (iPad/iPhone/Desktop post-download state)', () async {
      final diskBytes = Uint8List.fromList(utf8.encode('%PDF-1.7 remote-v1'));
      final diskFile = File('${tempDir.path}/doc-1_S-26.pdf');
      await diskFile.writeAsBytes(diskBytes);

      removeCachedWebDocumentBytes('doc-1');

      final now = DateTime.now().toUtc();
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-1',
              title: 'S-26 (Confronto).pdf',
              fileName: 'S-26 (Confronto).pdf',
              fileType: 'pdf',
              fileSize: diskBytes.length,
              filePath: diskFile.path,
              category: const drift.Value('hourglass_cong_account'),
              createdAt: now,
              updatedAt: now,
            ),
          );

      final loaded = await repo.loadDocumentBytes('doc-1');
      expect(loaded, isNotNull);
      expect(utf8.decode(loaded!), '%PDF-1.7 remote-v1');
    });

    test('replaceDocumentBytes resets filePath to doc_bytes://<id>, clears pending download, and overrides stale disk file', () async {
      final staleBytes = Uint8List.fromList(utf8.encode('%PDF-1.7 old-disk'));
      final freshBytes = Uint8List.fromList(
        utf8.encode('%PDF-1.7 new-stamped'),
      );

      final doc = await repo.addDocument(
        scope: AccountFolderScope.currentMonth,
        periodKey: '2026-12',
        slotKey: 'folha_s26',
        fileName: 'S-26.pdf',
        mimeType: 'application/pdf',
        bytes: staleBytes,
        autoRename: false,
      );

      final diskFile = File('${tempDir.path}/${doc.id}_S-26.pdf');
      await diskFile.writeAsBytes(staleBytes);
      await (db.update(
        db.knowledgeDocuments,
      )..where((t) => t.id.equals(doc.id))).write(
        KnowledgeDocumentsCompanion(filePath: drift.Value(diskFile.path)),
      );
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'pending_doc_download_${doc.id}',
              value: DateTime.now().toUtc().toIso8601String(),
              updatedAt: drift.Value(DateTime.now().toUtc()),
            ),
          );

      await repo.replaceDocumentBytes(
        docId: doc.id,
        newBytes: freshBytes,
        newFileName: 'S-26 (Confronto).pdf',
      );

      final updatedRow = await (db.select(
        db.knowledgeDocuments,
      )..where((t) => t.id.equals(doc.id))).getSingle();
      expect(updatedRow.filePath, 'doc_bytes://${doc.id}');

      final pendingRow =
          await (db.select(db.appKvStore)
                ..where((t) => t.key.equals('pending_doc_download_${doc.id}')))
              .getSingleOrNull();
      expect(pendingRow, isNull);

      removeCachedWebDocumentBytes(doc.id);
      final reloaded = await repo.loadDocumentBytes(doc.id);
      expect(utf8.decode(reloaded!), '%PDF-1.7 new-stamped');
    });

    test('GdriveE2eeMediaBridge accepts legacy camelCase keys, sanitizes blob names, and deletes stale refs', () async {
      expect(
        GdriveE2eeMediaBridge.remoteBlobFileName(
          'knowledge_vault',
          'abc/123:test',
        ),
        'fa_knowledge_vault_abc_123_test.enc',
      );

      await GdriveE2eeMediaBridge.saveReferenceFromRemotePayload(
        db,
        tableName: 'knowledge_documents',
        entityId: 'doc-legacy-camel',
        remoteRecord: {
          'e2eeMediaStorage': 'gdrive_appdata',
          'e2eeDriveFileId': 'drive-camel-99',
          'e2eeMediaBucket': 'knowledge_vault',
          'e2eeMediaId': 'doc-legacy-camel',
          'e2eeDriveOwnerEmail': 'user@example.com',
          'e2eeMediaSha256': 'abc123',
          'e2eeMediaBytes': 456,
        },
      );
      final loaded = await GdriveE2eeMediaBridge.loadReference(
        db,
        'knowledge_documents',
        'doc-legacy-camel',
      );
      expect(loaded, isNotNull);
      expect(loaded!.fileId, 'drive-camel-99');
      expect(loaded.sizeBytes, 456);

      await GdriveE2eeMediaBridge.deleteReference(
        db,
        'knowledge_documents',
        'doc-legacy-camel',
      );
      expect(
        await GdriveE2eeMediaBridge.loadReference(
          db,
          'knowledge_documents',
          'doc-legacy-camel',
        ),
        isNull,
      );
    });

    test('loadDocumentBytes keeps local bytes as fallback when pending_doc_download cannot be fetched offline', () async {
      final localBytes = Uint8List.fromList(utf8.encode('%PDF-1.7 local-ok'));
      final doc = await repo.addDocument(
        scope: AccountFolderScope.currentMonth,
        periodKey: '2026-12',
        slotKey: 'folha_s26',
        fileName: 'S-26.pdf',
        mimeType: 'application/pdf',
        bytes: localBytes,
        autoRename: false,
      );
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'pending_doc_download_${doc.id}',
              value: DateTime.now().toUtc().toIso8601String(),
              updatedAt: drift.Value(DateTime.now().toUtc()),
            ),
          );

      final loaded = await repo.loadDocumentBytes(
        doc.id,
        fetchRemoteIfMissing: true,
      );
      expect(loaded, isNotNull);
      expect(utf8.decode(loaded!), '%PDF-1.7 local-ok');
    });

    test('findLatestMediaReference + downloadEncryptedMediaOnDemand self-heals missing KV pointer and recovers from Drive 404', () async {
      RecoveryKeyStore.resetForTesting();
      const ownerId = '11111111-1111-1111-1111-111111111111';
      final phrase = RecoveryCrypto.createPhrase();
      final key = await RecoveryCrypto.keyFromPhrase(phrase);
      final store = RecoveryKeyStore(storage: const FlutterSecureStorage());
      await store.install(owner: ownerId, phrase: phrase, confirmation: phrase);

      final driveServer = _MockDriveAppData();
      final bridge = GdriveE2eeMediaBridge(
        driveFactory: (_) => GoogleDriveAppDataService(
          tokenProvider: ({bool interactive = false}) async => 'tok-test',
          httpClient: driveServer.client(),
        ),
      );

      // Device A uploads a file to Google Drive appDataFolder
      final plaintext = Uint8List.fromList(
        utf8.encode('%PDF-1.7 self-healed-from-drive'),
      );
      final firstRef = await bridge.uploadEncryptedMedia(
        db: db,
        key: key,
        owner: ownerId,
        tableName: 'knowledge_documents',
        entityId: 'doc-heal',
        bucket: 'knowledge_vault',
        mediaId: 'doc-heal',
        plaintextBytes: plaintext,
        ownerEmailHint: 'owner@example.com',
      );
      expect(firstRef.fileId, isNotEmpty);

      // Simulate deleted Drive file -> uploadEncryptedBlob recovers from 404 by creating a new blob
      driveServer.deletedIds.add(firstRef.fileId);
      final secondRef = await bridge.uploadEncryptedMedia(
        db: db,
        key: key,
        owner: ownerId,
        tableName: 'knowledge_documents',
        entityId: 'doc-heal',
        bucket: 'knowledge_vault',
        mediaId: 'doc-heal',
        plaintextBytes: plaintext,
        ownerEmailHint: 'owner@example.com',
      );
      expect(secondRef.fileId, isNot(firstRef.fileId));
      expect(driveServer.createHits, 2);

      // Device B knows the doc metadata but lost its local KV reference (and only has stale fileId)
      final now = DateTime.now().toUtc();
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-heal',
              title: 'S-26 (Confronto).pdf',
              fileName: 'S-26 (Confronto).pdf',
              fileType: 'pdf',
              fileSize: plaintext.length,
              filePath: 'gdrive://knowledge_vault/doc-heal',
              category: const drift.Value('hourglass_cong_account'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      removeCachedWebDocumentBytes('doc-heal');

      // Put back the STALE deleted fileId so download hits 404 and triggers self-healing rediscovery
      await GdriveE2eeMediaBridge.saveReference(
        db,
        GdriveMediaReference(
          tableName: 'knowledge_documents',
          entityId: 'doc-heal',
          bucket: 'knowledge_vault',
          mediaId: 'doc-heal',
          fileId: firstRef.fileId,
          ownerEmail: 'owner@example.com',
          sha256: '',
          sizeBytes: plaintext.length,
          updatedAt: now,
        ),
      );

      final fakeSupa = SupabaseClient(
        'https://example.supabase.co',
        'anon-key',
        httpClient: MockClient((_) async => http.Response('{}', 404)),
      );
      final e2ee = E2eeService(client: fakeSupa, db: db, keyStore: store);
      final syncService = SupabaseSyncService(
        db: db,
        repository: AppRepository(db),
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon-key',
        clientOverride: fakeSupa,
        documentsDirectoryProvider: () async => tempDir.path,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: ownerId,
        e2eeServiceOverride: e2ee,
        gdriveMediaBridgeOverride: bridge,
      );

      final ok = await syncService.downloadEncryptedMediaOnDemand(
        tableName: 'knowledge_documents',
        entityId: 'doc-heal',
        ownerIdOverride: ownerId,
      );
      expect(ok, isTrue);
      expect(driveServer.listHits, greaterThanOrEqualTo(1));

      final recoveredBytes = await repo.loadDocumentBytes('doc-heal');
      expect(recoveredBytes, isNotNull);
      expect(utf8.decode(recoveredBytes!), '%PDF-1.7 self-healed-from-drive');

      // Verify diagnostic messages when ownerId or E2EE key is missing
      final syncNoOwner = SupabaseSyncService(
        db: db,
        repository: AppRepository(db),
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon-key',
        clientOverride: fakeSupa,
        e2eeServiceOverride: e2ee,
      );
      final noOwnerOk = await syncNoOwner.downloadEncryptedMediaOnDemand(
        tableName: 'knowledge_documents',
        entityId: 'doc-missing',
      );
      expect(noOwnerOk, isFalse);
      expect(syncNoOwner.lastMediaTransferError, isNotEmpty);

      final noKeyOk = await syncService.downloadEncryptedMediaOnDemand(
        tableName: 'knowledge_documents',
        entityId: 'doc-missing',
        ownerIdOverride: '22222222-2222-2222-2222-222222222222',
      );
      expect(noKeyOk, isFalse);
      expect(syncService.lastMediaTransferError, isNotEmpty);

      // Valid owner + key, missing local doc metadata -> hits remote refresh + sets clear diagnostic
      final missingMetaOk = await syncService.downloadEncryptedMediaOnDemand(
        tableName: 'knowledge_documents',
        entityId: 'doc-missing-meta',
        ownerIdOverride: ownerId,
      );
      expect(missingMetaOk, isFalse);
      expect(syncService.lastMediaTransferError, contains('doc-missing-meta'));

      // Multiple Drive blobs with the same remoteName -> picks newest modifiedTime
      final dupName = GdriveE2eeMediaBridge.remoteBlobFileName(
        'knowledge_vault',
        'doc-dup',
      );
      driveServer.blobs['drv_old'] = Uint8List.fromList([1, 2, 3]);
      driveServer.meta['drv_old'] = {
        'id': 'drv_old',
        'name': dupName,
        'size': '3',
        'modifiedTime': '2026-01-01T00:00:00.000Z',
        'appProperties': {'fa_bucket': 'knowledge_vault', 'fa_id': 'doc-dup'},
      };
      driveServer.blobs['drv_new'] = Uint8List.fromList([4, 5, 6]);
      driveServer.meta['drv_new'] = {
        'id': 'drv_new',
        'name': dupName,
        'size': '3',
        'modifiedTime': '2026-12-31T00:00:00.000Z',
        'appProperties': {'fa_bucket': 'knowledge_vault', 'fa_id': 'doc-dup'},
      };
      final pickedNewest = await bridge.findLatestMediaReference(
        db: db,
        tableName: 'knowledge_documents',
        entityId: 'doc-dup',
        bucket: 'knowledge_vault',
        mediaId: 'doc-dup',
        ownerEmailHint: 'owner@example.com',
      );
      expect(pickedNewest, isNotNull);
      expect(pickedNewest!.fileId, 'drv_new');

      // Verify ticuna gdrive:// pointer shortcut skips local disk lookup
      final errors = <String>[];
      final transfer = EncryptedMediaTransfer(
        client: fakeSupa,
        owner: ownerId,
        key: key,
      );
      final ticunaRes = await syncService.uploadEncryptedMediaForTesting(
        tableName: 'ticuna_words',
        entityId: 'tw-1',
        cleanPayload: {
          'id': 'tw-1',
          'audioPath': 'gdrive://ticuna_audio/ticuna_words_tw-1',
          'e2ee_media_storage': 'gdrive_appdata',
          'e2ee_drive_file_id': secondRef.fileId,
        },
        transfer: transfer,
        errors: errors,
      );
      expect(ticunaRes.success, isTrue);
      expect(errors, isEmpty);

      // Verify redundant Drive re-upload is skipped when payload matches existingRef and is not newer
      final bytesSha = crypto.sha256.convert(plaintext).toString();
      expect(bytesSha, isNotEmpty);
      final patchBefore = driveServer.patchHits;
      final skipRes = await syncService.uploadEncryptedMediaForTesting(
        tableName: 'knowledge_documents',
        entityId: 'doc-heal',
        cleanPayload: {
          'id': 'doc-heal',
          'filePath': 'gdrive://knowledge_vault/doc-heal',
          'e2ee_media_storage': 'gdrive_appdata',
          'e2ee_drive_file_id': secondRef.fileId,
          'updatedAt': secondRef.updatedAt
              .subtract(const Duration(seconds: 5))
              .toIso8601String(),
        },
        transfer: transfer,
        errors: errors,
      );
      expect(skipRes.success, isTrue);
      expect(driveServer.patchHits, patchBefore);
    });

    test('preserves real Google Drive diagnostic when Supabase Storage fallback returns 404 NoSuchKey', () async {
      RecoveryKeyStore.resetForTesting();
      const ownerId = '33333333-3333-3333-3333-333333333333';
      final phrase = RecoveryCrypto.createPhrase();
      final store = RecoveryKeyStore(storage: const FlutterSecureStorage());
      await store.install(owner: ownerId, phrase: phrase, confirmation: phrase);

      final now = DateTime.now().toUtc();
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-no-such-key',
              title: 'S-24 01.jpeg',
              fileName: 'S-24 01.jpeg',
              fileType: 'jpeg',
              fileSize: 126000,
              filePath: 'doc_bytes://doc-no-such-key',
              category: const drift.Value('hourglass_cong_account'),
              createdAt: now,
              updatedAt: now,
            ),
          );

      final storage404Client = SupabaseClient(
        'https://example.supabase.co',
        'anon-key',
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'statusCode': '404',
              'error': 'not_found',
              'message': 'Object not found',
              'code': 'NoSuchKey',
            }),
            400,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      final e2ee = E2eeService(
        client: storage404Client,
        db: db,
        keyStore: store,
      );

      // Case 1: Drive auth missing (throws StateError) + Storage returns NoSuchKey
      final unauthDriveBridge = GdriveE2eeMediaBridge(
        driveFactory: (_) => GoogleDriveAppDataService(
          tokenProvider: ({bool interactive = false}) async => null,
        ),
      );
      final syncDriveFail = SupabaseSyncService(
        db: db,
        repository: AppRepository(db),
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon-key',
        clientOverride: storage404Client,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: ownerId,
        e2eeServiceOverride: e2ee,
        gdriveMediaBridgeOverride: unauthDriveBridge,
      );
      final okDriveFail = await syncDriveFail.downloadEncryptedMediaOnDemand(
        tableName: 'knowledge_documents',
        entityId: 'doc-no-such-key',
        ownerIdOverride: ownerId,
      );
      expect(okDriveFail, isFalse);
      expect(syncDriveFail.lastMediaTransferError, contains('Google Drive'));
      expect(
        syncDriveFail.lastMediaTransferError,
        isNot(contains('NoSuchKey')),
      );

      // Case 2: No primary Google account configured locally + Storage returns NoSuchKey
      final syncNoGoogle = SupabaseSyncService(
        db: db,
        repository: AppRepository(db),
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon-key',
        clientOverride: storage404Client,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: ownerId,
        e2eeServiceOverride: e2ee,
      );
      final okNoGoogle = await syncNoGoogle.downloadEncryptedMediaOnDemand(
        tableName: 'knowledge_documents',
        entityId: 'doc-no-such-key',
        ownerIdOverride: ownerId,
      );
      expect(okNoGoogle, isFalse);
      expect(syncNoGoogle.lastMediaTransferError, contains('Configurações'));
      expect(syncNoGoogle.lastMediaTransferError, isNot(contains('NoSuchKey')));
    });

    test('metadata-only UPDATE without local bytes self-heals via Drive, allows soft-delete, and explains missing Google account', () async {
      RecoveryKeyStore.resetForTesting();
      const ownerId = '44444444-4444-4444-4444-444444444444';
      final phrase = RecoveryCrypto.createPhrase();
      final key = await RecoveryCrypto.keyFromPhrase(phrase);
      final store = RecoveryKeyStore(storage: const FlutterSecureStorage());
      await store.install(owner: ownerId, phrase: phrase, confirmation: phrase);
      final fakeSupa = SupabaseClient(
        'https://example.supabase.co',
        'anon-key',
        httpClient: MockClient((_) async => http.Response('{}', 404)),
      );
      final e2ee = E2eeService(client: fakeSupa, db: db, keyStore: store);
      final transfer = EncryptedMediaTransfer(
        client: fakeSupa,
        owner: ownerId,
        key: key,
      );
      final now = DateTime.now().toUtc();

      // 1) Missing local bytes + no Google account -> clear actionable error
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-meta-no-google',
              title: 'S-30.pdf',
              fileName: 'S-30.pdf',
              fileType: 'pdf',
              fileSize: 1000,
              filePath: 'doc_bytes://doc-meta-no-google',
              category: const drift.Value('hourglass_cong_account'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      final syncNoGoogle = SupabaseSyncService(
        db: db,
        repository: AppRepository(db),
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon-key',
        clientOverride: fakeSupa,
        e2eeServiceOverride: e2ee,
      );
      final noGoogleErrors = <String>[];
      final noGoogleRes = await syncNoGoogle.uploadEncryptedMediaForTesting(
        tableName: 'knowledge_documents',
        entityId: 'doc-meta-no-google',
        cleanPayload: {'id': 'doc-meta-no-google', 'fileName': 'S-30.pdf'},
        transfer: transfer,
        errors: noGoogleErrors,
      );
      expect(noGoogleRes.success, isFalse);
      expect(noGoogleErrors.single, contains('Conta Google Padrão'));

      // 2) Soft-deleted document without local bytes -> syncs cleanly
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-meta-deleted',
              title: 'S-30 antigo.pdf',
              fileName: 'S-30 antigo.pdf',
              fileType: 'pdf',
              fileSize: 1000,
              filePath: 'doc_bytes://doc-meta-deleted',
              category: const drift.Value('hourglass_cong_account'),
              createdAt: now,
              updatedAt: now,
              deletedAt: drift.Value(now),
            ),
          );
      final delErrors = <String>[];
      final delRes = await syncNoGoogle.uploadEncryptedMediaForTesting(
        tableName: 'knowledge_documents',
        entityId: 'doc-meta-deleted',
        cleanPayload: {'id': 'doc-meta-deleted'},
        transfer: transfer,
        errors: delErrors,
      );
      expect(delRes.success, isTrue);
      expect(delErrors, isEmpty);

      // 3) Metadata-only UPDATE discovers existing Drive blob & populates e2ee_* fields
      final driveServer = _MockDriveAppData();
      final bridge = GdriveE2eeMediaBridge(
        driveFactory: (_) => GoogleDriveAppDataService(
          tokenProvider: ({bool interactive = false}) async => 'tok-ok',
          httpClient: driveServer.client(),
        ),
      );
      final targetName = GdriveE2eeMediaBridge.remoteBlobFileName(
        'knowledge_vault',
        'doc-meta-no-google',
      );
      driveServer.blobs['drv_meta_1'] = Uint8List.fromList([1, 2, 3]);
      driveServer.meta['drv_meta_1'] = {
        'id': 'drv_meta_1',
        'name': targetName,
        'size': '3',
        'modifiedTime': now.toIso8601String(),
        'appProperties': {
          'fa_bucket': 'knowledge_vault',
          'fa_id': 'doc-meta-no-google',
          'fa_sha256': 'sha-ok',
        },
      };
      final syncWithDrive = SupabaseSyncService(
        db: db,
        repository: AppRepository(db),
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon-key',
        clientOverride: fakeSupa,
        e2eeServiceOverride: e2ee,
        gdriveMediaBridgeOverride: bridge,
      );
      final payload = <String, dynamic>{
        'id': 'doc-meta-no-google',
        'fileName': 'S-30.pdf',
      };
      final healErrors = <String>[];
      final healRes = await syncWithDrive.uploadEncryptedMediaForTesting(
        tableName: 'knowledge_documents',
        entityId: 'doc-meta-no-google',
        cleanPayload: payload,
        transfer: transfer,
        errors: healErrors,
      );
      expect(healRes.success, isTrue);
      expect(healErrors, isEmpty);
      expect(payload['e2ee_drive_file_id'], 'drv_meta_1');
      expect(
        payload['filePath'],
        'gdrive://knowledge_vault/doc-meta-no-google',
      );
    });

    test('findLatestMediaReference falls back to appProperties when blob name differs', () async {
      final driveServer = _MockDriveAppData();
      final now = DateTime.now().toUtc();
      driveServer.blobs['drv_legacy_name'] = Uint8List.fromList([9, 8, 7]);
      driveServer.meta['drv_legacy_name'] = {
        'id': 'drv_legacy_name',
        'name': 'legacy_custom_blob_name.enc',
        'size': '3',
        'modifiedTime': now.toIso8601String(),
        'appProperties': {
          'fa_table': 'knowledge_documents',
          'fa_bucket': 'knowledge_vault',
          'fa_id': 'doc-legacy-prop',
          'fa_sha256': 'sha-legacy',
        },
      };

      final bridge = GdriveE2eeMediaBridge(
        driveFactory: (_) => GoogleDriveAppDataService(
          tokenProvider: ({bool interactive = false}) async => 'tok-ok',
          httpClient: driveServer.client(),
        ),
      );
      final found = await bridge.findLatestMediaReference(
        db: db,
        tableName: 'knowledge_documents',
        entityId: 'doc-legacy-prop',
        bucket: 'knowledge_vault',
        mediaId: 'doc-legacy-prop',
        ownerEmailHint: 'user@example.com',
      );
      expect(found, isNotNull);
      expect(found!.fileId, 'drv_legacy_name');
      expect(found.sha256, 'sha-legacy');
      expect(driveServer.listHits, 2);
    });

    test('downloadEncryptedMediaOnDemand blames local device (not other device) when pending_drive_upload exists locally', () async {
      RecoveryKeyStore.resetForTesting();
      const ownerId = '55555555-5555-5555-5555-555555555555';
      final phrase = RecoveryCrypto.createPhrase();
      final store = RecoveryKeyStore(storage: const FlutterSecureStorage());
      await store.install(owner: ownerId, phrase: phrase, confirmation: phrase);

      final now = DateTime.now().toUtc();
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-local-pending',
              title: 'S-26 (Confronto).pdf',
              fileName: 'S-26 (Confronto).pdf',
              fileType: 'pdf',
              fileSize: 51200,
              filePath: 'doc_bytes://doc-local-pending',
              category: const drift.Value('hourglass_cong_account'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await GdriveE2eeMediaBridge.markPendingDriveUpload(
        db,
        tableName: 'knowledge_documents',
        entityId: 'doc-local-pending',
        bucket: 'knowledge_vault',
        mediaId: 'doc-local-pending',
      );
      expect(
        await GdriveE2eeMediaBridge.isPendingDriveUpload(
          db,
          'knowledge_documents',
          'doc-local-pending',
        ),
        isTrue,
      );

      final fakeSupa = SupabaseClient(
        'https://example.supabase.co',
        'anon-key',
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({'code': 'NoSuchKey', 'statusCode': '404'}),
            400,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      final e2ee = E2eeService(client: fakeSupa, db: db, keyStore: store);
      final driveServer = _MockDriveAppData();
      final bridge = GdriveE2eeMediaBridge(
        driveFactory: (_) => GoogleDriveAppDataService(
          tokenProvider: ({bool interactive = false}) async => 'tok-ok',
          httpClient: driveServer.client(),
        ),
      );
      final syncSvc = SupabaseSyncService(
        db: db,
        repository: AppRepository(db),
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon-key',
        clientOverride: fakeSupa,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: ownerId,
        e2eeServiceOverride: e2ee,
        gdriveMediaBridgeOverride: bridge,
      );

      final ok = await syncSvc.downloadEncryptedMediaOnDemand(
        tableName: 'knowledge_documents',
        entityId: 'doc-local-pending',
        ownerIdOverride: ownerId,
      );
      expect(ok, isFalse);
      expect(
        syncSvc.lastMediaTransferError,
        contains('neste próprio aparelho'),
      );
      expect(syncSvc.lastMediaTransferError, isNot(contains('outro aparelho')));
    });

    test('flushPendingDriveUploads self-heals pointer when local bytes missing but blob exists on Drive, and reports missing local bytes otherwise', () async {
      RecoveryKeyStore.resetForTesting();
      const ownerId = '66666666-6666-6666-6666-666666666666';
      final phrase = RecoveryCrypto.createPhrase();
      final store = RecoveryKeyStore(storage: const FlutterSecureStorage());
      await store.install(owner: ownerId, phrase: phrase, confirmation: phrase);

      final now = DateTime.now().toUtc();
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-flush-heal',
              title: 'S-26.pdf',
              fileName: 'S-26.pdf',
              fileType: 'pdf',
              fileSize: 100,
              filePath: 'doc_bytes://doc-flush-heal',
              category: const drift.Value('hourglass_cong_account'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await GdriveE2eeMediaBridge.markPendingDriveUpload(
        db,
        tableName: 'knowledge_documents',
        entityId: 'doc-flush-heal',
        bucket: 'knowledge_vault',
        mediaId: 'doc-flush-heal',
      );
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-flush-missing',
              title: 'S-30.pdf',
              fileName: 'S-30.pdf',
              fileType: 'pdf',
              fileSize: 100,
              filePath: 'doc_bytes://doc-flush-missing',
              category: const drift.Value('hourglass_cong_account'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await GdriveE2eeMediaBridge.markPendingDriveUpload(
        db,
        tableName: 'knowledge_documents',
        entityId: 'doc-flush-missing',
        bucket: 'knowledge_vault',
        mediaId: 'doc-flush-missing',
      );

      final driveServer = _MockDriveAppData();
      driveServer.blobs['drv_heal_99'] = Uint8List.fromList([1, 2, 3]);
      driveServer.meta['drv_heal_99'] = {
        'id': 'drv_heal_99',
        'name': GdriveE2eeMediaBridge.remoteBlobFileName(
          'knowledge_vault',
          'doc-flush-heal',
        ),
        'size': '3',
        'modifiedTime': now.toIso8601String(),
        'appProperties': {
          'fa_table': 'knowledge_documents',
          'fa_bucket': 'knowledge_vault',
          'fa_id': 'doc-flush-heal',
          'fa_sha256': 'sha-heal-99',
        },
      };

      final fakeSupa = SupabaseClient(
        'https://example.supabase.co',
        'anon-key',
        httpClient: MockClient((_) async => http.Response('{}', 404)),
      );
      final e2ee = E2eeService(client: fakeSupa, db: db, keyStore: store);
      final bridge = GdriveE2eeMediaBridge(
        driveFactory: (_) => GoogleDriveAppDataService(
          tokenProvider: ({bool interactive = false}) async => 'tok-ok',
          httpClient: driveServer.client(),
        ),
      );
      final syncSvc = SupabaseSyncService(
        db: db,
        repository: AppRepository(db),
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon-key',
        clientOverride: fakeSupa,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: ownerId,
        e2eeServiceOverride: e2ee,
        gdriveMediaBridgeOverride: bridge,
      );

      final flushed = await syncSvc.flushPendingDriveUploads(interactive: true);
      expect(flushed, 1);
      expect(
        await GdriveE2eeMediaBridge.isPendingDriveUpload(
          db,
          'knowledge_documents',
          'doc-flush-heal',
        ),
        isFalse,
      );
      expect(
        await GdriveE2eeMediaBridge.isPendingDriveUpload(
          db,
          'knowledge_documents',
          'doc-flush-missing',
        ),
        isTrue,
      );
      expect(syncSvc.lastMediaTransferError, contains('sem cópia local'));
    });

    test('loadDocumentBytes recovers PDF after iOS/LiveContainer sandbox UUID rotation', () async {
      final expected = Uint8List.fromList(
        utf8.encode('%PDF-1.7 livecontainer'),
      );
      final docsDir = Directory('${tempDir.path}/documents');
      await docsDir.create(recursive: true);
      final realFile = File('${docsDir.path}/doc-uuid_S-26 (Confronto).pdf');
      await realFile.writeAsBytes(expected);

      removeCachedWebDocumentBytes('doc-uuid');

      final now = DateTime.now().toUtc();
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-uuid',
              title: 'S-26 (Confronto).pdf',
              fileName: 'S-26 (Confronto).pdf',
              fileType: 'pdf',
              fileSize: expected.length,
              filePath: '/private/var/mobile/Containers/Data/Application/OLD-UUID/Documents/documents/doc-uuid_S-26 (Confronto).pdf',
              category: const drift.Value('hourglass_cong_account'),
              createdAt: now,
              updatedAt: now,
            ),
          );

      final repoWithDir = CongregationAccountsRepository(
        db: db,
        documentsDirectoryProvider: () async => tempDir.path,
      );
      final loaded = await repoWithDir.loadDocumentBytes('doc-uuid');
      expect(loaded, isNotNull);
      expect(utf8.decode(loaded!), '%PDF-1.7 livecontainer');

      final updatedRow = await (db.select(
        db.knowledgeDocuments,
      )..where((t) => t.id.equals('doc-uuid'))).getSingle();
      expect(updatedRow.filePath, realFile.path);
    });

    test('flushPendingDriveUploads reports missing Supabase/E2EE/Google prerequisites clearly', () async {
      await GdriveE2eeMediaBridge.markPendingDriveUpload(
        db,
        tableName: 'knowledge_documents',
        entityId: 'doc-prereq',
        bucket: 'knowledge_vault',
        mediaId: 'doc-prereq',
      );
      final fakeSupa = SupabaseClient(
        'https://example.supabase.co',
        'anon-key',
        httpClient: MockClient((_) async => http.Response('{}', 404)),
      );
      final noOwner = SupabaseSyncService(
        db: db,
        repository: AppRepository(db),
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon-key',
        clientOverride: fakeSupa,
      );
      expect(await noOwner.flushPendingDriveUploads(), 0);
      expect(noOwner.lastMediaTransferError, contains('Supabase'));

      RecoveryKeyStore.resetForTesting();
      const ownerId = '77777777-7777-7777-7777-777777777777';
      final store = RecoveryKeyStore(storage: const FlutterSecureStorage());
      final e2ee = E2eeService(client: fakeSupa, db: db, keyStore: store);
      final noKey = SupabaseSyncService(
        db: db,
        repository: AppRepository(db),
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon-key',
        clientOverride: fakeSupa,
        authenticatedOwnerOverrideForTesting: ownerId,
        e2eeServiceOverride: e2ee,
      );
      expect(await noKey.flushPendingDriveUploads(ownerIdOverride: ownerId), 0);
      expect(noKey.lastMediaTransferError, contains('Chave E2EE'));

      final phrase = RecoveryCrypto.createPhrase();
      await store.install(owner: ownerId, phrase: phrase, confirmation: phrase);
      expect(await noKey.flushPendingDriveUploads(ownerIdOverride: ownerId), 0);
      expect(noKey.lastMediaTransferError, contains('Conta Google Padrão'));
    });
  });
}
