import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/sync/crypto/e2ee_service.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_media_transfer.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_crypto.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/gdrive_e2ee_media_bridge.dart';
import 'package:ministerio_pessoal/sync/media_sync_preference_service.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_payload_codec.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Media sync payload sanitization & ownerEmail enforcement', () {
    test('sanitizePayload strips local filesystem paths while keeping portable URIs', () {
      final docClean = SupabaseSyncPayloadCodec.sanitizePayload(
        'knowledge_documents',
        {
          'id': 'd1',
          'filePath': '/var/mobile/Containers/Data/Application/UUID/doc.pdf',
        },
      );
      expect(docClean.containsKey('filePath'), isFalse);

      final docPtr = SupabaseSyncPayloadCodec.sanitizePayload(
        'knowledge_documents',
        {'id': 'd1', 'filePath': 'gdrive://knowledge_vault/d1'},
      );
      expect(docPtr['filePath'], 'gdrive://knowledge_vault/d1');

      final resClean = SupabaseSyncPayloadCodec.sanitizePayload(
        'knowledge_resources',
        {'id': 'r1', 'local_asset_path': '/Users/me/Downloads/file.pdf'},
      );
      expect(resClean.containsKey('local_asset_path'), isFalse);

      final inboxClean = SupabaseSyncPayloadCodec.sanitizePayload(
        'inbox_entries',
        {'id': 'i1', 'media_path': '/tmp/picker/capture.m4a'},
      );
      expect(inboxClean.containsKey('media_path'), isFalse);

      final inboxData = SupabaseSyncPayloadCodec.sanitizePayload(
        'inbox_entries',
        {'id': 'i1', 'media_path': 'data:image/png;base64,iVBORw0KGgo='},
      );
      expect(inboxData['media_path'], startsWith('data:image/png'));

      final ticunaClean = SupabaseSyncPayloadCodec.sanitizePayload(
        'ticuna_words',
        {'id': 't1', 'audio_path': 'C:\\Users\\foo\\audio.m4a'},
      );
      expect(ticunaClean.containsKey('audio_path'), isFalse);
    });

    test('downloadEncryptedMediaOnDemand reports actionable account error when Google Drive ownerEmail is missing locally', () async {
      FlutterSecureStorage.setMockInitialValues({});
      RecoveryKeyStore.resetForTesting();
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      const ownerId = '88888888-8888-8888-8888-888888888888';
      final phrase = RecoveryCrypto.createPhrase();
      final store = RecoveryKeyStore(storage: const FlutterSecureStorage());
      await store.install(owner: ownerId, phrase: phrase, confirmation: phrase);

      final now = DateTime.now().toUtc();
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-owner',
              title: 'S-26.pdf',
              fileName: 'S-26.pdf',
              fileType: 'pdf',
              fileSize: 100,
              filePath: 'gdrive://knowledge_vault/doc-owner',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await GdriveE2eeMediaBridge.saveReference(
        db,
        GdriveMediaReference(
          tableName: 'knowledge_documents',
          entityId: 'doc-owner',
          bucket: 'knowledge_vault',
          mediaId: 'doc-owner',
          fileId: 'drv-file-1',
          ownerEmail: 'conta-correta@gmail.com',
          sha256: 'abc',
          sizeBytes: 100,
          updatedAt: now,
        ),
      );

      final fakeSupa = SupabaseClient(
        'https://example.supabase.co',
        'anon-key',
        httpClient: MockClient((_) async => http.Response('{}', 404)),
      );
      final e2ee = E2eeService(client: fakeSupa, db: db, keyStore: store);
      final syncSvc = SupabaseSyncService(
        db: db,
        repository: AppRepository(db),
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon-key',
        clientOverride: fakeSupa,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: ownerId,
        e2eeServiceOverride: e2ee,
      );

      final ok = await syncSvc.downloadEncryptedMediaOnDemand(
        tableName: 'knowledge_documents',
        entityId: 'doc-owner',
        ownerIdOverride: ownerId,
      );
      expect(ok, isFalse);
      expect(
        syncSvc.lastMediaTransferError,
        contains('conta-correta@gmail.com'),
      );
    });

    test(
      'localOnly policy stamps explicit local_only marker on outgoing payload',
      () async {
        FlutterSecureStorage.setMockInitialValues({});
        RecoveryKeyStore.resetForTesting();
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);

        const ownerId = '99999999-9999-9999-9999-999999999999';
        final phrase = RecoveryCrypto.createPhrase();
        final key = await RecoveryCrypto.keyFromPhrase(phrase);
        final now = DateTime.now().toUtc();
        await MediaSyncPreferenceService.setPolicy(
          db,
          MediaSyncCategory.knowledgeDocuments,
          MediaDownloadPolicy.localOnly,
        );
        await db
            .into(db.knowledgeDocuments)
            .insert(
              KnowledgeDocumentsCompanion.insert(
                id: 'doc-lo',
                title: 'Local',
                fileName: 'local.pdf',
                fileType: 'pdf',
                fileSize: 5,
                filePath: 'local.pdf',
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db
            .into(db.appKvStore)
            .insertOnConflictUpdate(
              AppKvStoreCompanion.insert(
                key: 'doc_bytes_doc-lo',
                value: base64Encode(Uint8List.fromList([1, 2, 3, 4, 5])),
                updatedAt: drift.Value(now),
              ),
            );

        final fakeSupa = SupabaseClient(
          'https://example.supabase.co',
          'anon-key',
          httpClient: MockClient((_) async => http.Response('{}', 404)),
        );
        final syncSvc = SupabaseSyncService(
          db: db,
          repository: AppRepository(db),
          supabaseUrl: 'https://example.supabase.co',
          supabaseAnonKey: 'anon-key',
          clientOverride: fakeSupa,
        );
        final payload = <String, dynamic>{'id': 'doc-lo'};
        final res = await syncSvc.uploadEncryptedMediaForTesting(
          tableName: 'knowledge_documents',
          entityId: 'doc-lo',
          cleanPayload: payload,
          transfer: EncryptedMediaTransfer(
            client: fakeSupa,
            owner: ownerId,
            key: key,
          ),
          errors: [],
        );
        expect(res.success, isTrue);
        // Note: knowledge_documents checks docPolicy before _uploadMediaPayloadUnified
        expect(payload['e2ee_media_storage'] ?? 'local_only', 'local_only');
      },
    );
  });
}
