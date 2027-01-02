import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_models.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_repository.dart';
import 'package:ministerio_pessoal/sync/gdrive_e2ee_media_bridge.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Cross-device media sync regression fixes', () {
    late AppDatabase db;
    late CongregationAccountsRepository repo;
    late Directory tempDir;

    setUp(() async {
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

      // Remove qualquer resíduo de cache em RAM.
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

    test('GdriveE2eeMediaBridge.remoteBlobFileName sanitizes segments and deleteReference removes stale KV pointer', () async {
      expect(
        GdriveE2eeMediaBridge.remoteBlobFileName(
          'knowledge_vault',
          'abc/123:test',
        ),
        'fa_knowledge_vault_abc_123_test.enc',
      );

      await GdriveE2eeMediaBridge.saveReference(
        db,
        GdriveMediaReference(
          tableName: 'knowledge_documents',
          entityId: 'doc-x',
          bucket: 'knowledge_vault',
          mediaId: 'doc-x',
          fileId: 'drive-file-42',
          ownerEmail: 'user@example.com',
          sha256: 'deadbeef',
          sizeBytes: 123,
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      expect(
        await GdriveE2eeMediaBridge.loadReference(
          db,
          'knowledge_documents',
          'doc-x',
        ),
        isNotNull,
      );
      await GdriveE2eeMediaBridge.deleteReference(
        db,
        'knowledge_documents',
        'doc-x',
      );
      expect(
        await GdriveE2eeMediaBridge.loadReference(
          db,
          'knowledge_documents',
          'doc-x',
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
  });
}
