import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/picture_bank/picture_entry_model.dart';
import 'package:ministerio_pessoal/sync/gdrive_e2ee_media_bridge.dart';
import 'package:ministerio_pessoal/sync/media_integrity_scanner.dart';
import 'package:ministerio_pessoal/sync/media_sync_preference_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MediaIntegrityScanner', () {
    late AppDatabase db;
    late Directory tempDir;

    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      tempDir = await Directory.systemTemp.createTemp('fa_integrity_test_');
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('classifies all attachment surfaces and auto-repairs collision, data URI, and sandbox UUID fallback idempotently', () async {
      final now = DateTime.now().toUtc();
      final docsDir = Directory('${tempDir.path}/documents');
      await docsDir.create(recursive: true);

      // 1) Shared colliding file on disk between two knowledge_documents
      final sharedBytes = Uint8List.fromList(utf8.encode('%PDF-1.7 shared'));
      final sharedFile = File('${docsDir.path}/relatorio.pdf');
      await sharedFile.writeAsBytes(sharedBytes);
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-a',
              title: 'Relatório A',
              fileName: 'relatorio.pdf',
              fileType: 'pdf',
              fileSize: sharedBytes.length,
              filePath: sharedFile.path,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-b',
              title: 'Relatório B',
              fileName: 'relatorio.pdf',
              fileType: 'pdf',
              fileSize: sharedBytes.length,
              filePath: sharedFile.path,
              createdAt: now,
              updatedAt: now,
            ),
          );

      // 2) Data URI not yet persisted as file
      final pngBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-datauri',
              title: 'Gravura DataURI',
              fileName: 'gravura.png',
              fileType: 'png',
              fileSize: pngBytes.length,
              filePath: 'data:image/png;base64,${base64Encode(pngBytes)}',
              createdAt: now,
              updatedAt: now,
            ),
          );

      // 3) Stale LiveContainer UUID path with file actually present in documents/<id>_<name>
      final recoveredFile = File('${docsDir.path}/doc-uuid_S-26.pdf');
      await recoveredFile.writeAsBytes(utf8.encode('%PDF-1.7 s26'));
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-uuid',
              title: 'S-26',
              fileName: 'S-26.pdf',
              fileType: 'pdf',
              fileSize: 12,
              filePath: '/private/var/mobile/OLD-UUID/Documents/documents/doc-uuid_S-26.pdf',
              createdAt: now,
              updatedAt: now,
            ),
          );

      // 4) Unrecoverable pending_drive_upload (no local bytes)
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-unrec',
              title: 'S-30 perdido',
              fileName: 'S-30.pdf',
              fileType: 'pdf',
              fileSize: 999,
              filePath: 'doc_bytes://doc-unrec',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await GdriveE2eeMediaBridge.markPendingDriveUpload(
        db,
        tableName: 'knowledge_documents',
        entityId: 'doc-unrec',
        bucket: 'knowledge_vault',
        mediaId: 'doc-unrec',
      );

      // 5) Remote pointer without local file and no Google account connected
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'doc-remote',
              title: 'Remoto',
              fileName: 'remoto.pdf',
              fileType: 'pdf',
              fileSize: 100,
              filePath: 'gdrive://knowledge_vault/doc-remote',
              createdAt: now,
              updatedAt: now,
            ),
          );

      // 6) Secondary surfaces: inbox, task, note, research, experience, resource, picture_bank
      await db
          .into(db.inboxEntries)
          .insert(
            InboxEntriesCompanion.insert(
              id: 'inb-1',
              content: 'Captura com path morto',
              mediaPath: const drift.Value('/nonexistent/picker/file.pdf'),
              capturedAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 'tsk-1',
              title: 'Tarefa anexo',
              attachments: const drift.Value(
                '[{"path":"/nonexistent/task.pdf"}]',
              ),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.knowledgeResources)
          .insert(
            KnowledgeResourcesCompanion.insert(
              id: 'res-1',
              title: 'Recurso',
              url: const drift.Value('https://example.com'),
              resourceType: 'pdf',
              localAssetPath: const drift.Value('/nonexistent/asset.pdf'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await PictureBankManager.saveAll(db, [
        PictureEntry(
          id: 'pic-1',
          caption: 'Gravura órfã',
          tags: const [],
          imageData: '/nonexistent/pic.jpg',
          createdAt: now,
          updatedAt: now,
        ),
      ]);

      final scanner = MediaIntegrityScanner(
        db: db,
        documentsDirectoryProvider: () async => tempDir.path,
      );
      final report1 = await scanner.scanAndRepair(autoRepair: true);
      expect(report1.repairedCount, 3); // collision + dataUri + uuid fallback
      expect(
        report1.countOf(MediaIntegrityState.irrecuperavelNesteAparelho),
        1,
      );
      expect(report1.countOf(MediaIntegrityState.ponteiroSemBinario), 1);
      expect(report1.deferredCount, 1); // missing Google account
      expect(report1.hasUnresolvedIssues, isTrue);
      expect(report1.headlineSummary, isNotEmpty);

      // Collision repaired in place with doc ID prefix (no duplicate record created!)
      final allDocs = await db.select(db.knowledgeDocuments).get();
      expect(allDocs.length, 6);
      final docB = allDocs.firstWhere((d) => d.id == 'doc-b');
      expect(docB.filePath, contains('doc-b_relatorio.pdf'));
      final docData = allDocs.firstWhere((d) => d.id == 'doc-datauri');
      expect(File(docData.filePath).existsSync(), isTrue);
      final docUuid = allDocs.firstWhere((d) => d.id == 'doc-uuid');
      expect(docUuid.filePath, recoveredFile.path);

      // Report persisted and readable
      final loaded = await MediaIntegrityScanner.loadLastReport(db);
      expect(loaded, isNotNull);
      expect(loaded!.repairedCount, 3);

      // Second run is strictly idempotent (zero additional repairs)
      final report2 = await scanner.scanAndRepair(autoRepair: true);
      expect(report2.repairedCount, 0);
    });

    test(
      'respects explicit localOnly policy without flagging errors',
      () async {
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
                id: 'doc-local-only',
                title: 'Local',
                fileName: 'local.pdf',
                fileType: 'pdf',
                fileSize: 10,
                filePath: '/does/not/sync.pdf',
                createdAt: now,
                updatedAt: now,
              ),
            );
        final report = await MediaIntegrityScanner(
          db: db,
          documentsDirectoryProvider: () async => tempDir.path,
        ).scanAndRepair(autoRepair: true);
        expect(report.countOf(MediaIntegrityState.localOnlyExplicito), 1);
        expect(report.hasUnresolvedIssues, isFalse);
      },
    );

    test('audits voice notes, photos, ticuna audio, notes, research, experiences, and inbox data URIs', () async {
      final now = DateTime.now().toUtc();
      final validAudio = File('${tempDir.path}/ok.m4a')
        ..writeAsBytesSync([1, 2, 3]);
      final validPhoto = File('${tempDir.path}/ok.png')
        ..writeAsBytesSync([137, 80, 78, 71]);

      await db
          .into(db.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p-1',
              name: 'Contato',
              firstContactAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.voiceNotes)
          .insert(
            VoiceNotesCompanion.insert(
              id: 'vn-ok',
              personId: 'p-1',
              audioFilePath: drift.Value(validAudio.path),
              transcription: 'Nota ok',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.voiceNotes)
          .insert(
            VoiceNotesCompanion.insert(
              id: 'vn-rem',
              personId: 'p-1',
              audioFilePath: const drift.Value('gdrive://voice_notes/vn-rem'),
              transcription: '',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.personPhotos)
          .insert(
            PersonPhotosCompanion.insert(
              id: 'ph-ok',
              personId: 'p-1',
              photoType: 'face',
              filePath: drift.Value(validPhoto.path),
              createdAt: now,
              updatedAt: drift.Value(now),
            ),
          );
      await db
          .into(db.personPhotos)
          .insert(
            PersonPhotosCompanion.insert(
              id: 'ph-miss',
              personId: 'p-1',
              photoType: 'house',
              filePath: const drift.Value('/nonexistent/photo.jpg'),
              createdAt: now,
              updatedAt: drift.Value(now),
            ),
          );
      await db
          .into(db.ticunaWords)
          .insert(
            TicunaWordsCompanion.insert(
              id: 'tw-miss',
              word: 'tuku',
              translation: 'casa',
              audioPath: const drift.Value('/nonexistent/tuku.m4a'),
              createdAt: now.toIso8601String(),
              updatedAt: now.toIso8601String(),
            ),
          );
      await db
          .into(db.inboxEntries)
          .insert(
            InboxEntriesCompanion.insert(
              id: 'inb-data',
              content: 'Foto inline',
              mediaPath: drift.Value(
                'data:image/png;base64,${base64Encode([1, 2, 3])}',
              ),
              capturedAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.knowledgeNotes)
          .insert(
            KnowledgeNotesCompanion.insert(
              id: 'kn-1',
              title: 'Nota',
              content: 'Texto',
              attachments: const drift.Value(
                '[{"path":"/nonexistent/note.pdf"}]',
              ),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.researchArticles)
          .insert(
            ResearchArticlesCompanion.insert(
              id: 'ra-1',
              title: 'Pesquisa',
              summary: 'S',
              content: 'C',
              attachments: const drift.Value(
                '[{"path":"/nonexistent/art.pdf"}]',
              ),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.ministryExperiences)
          .insert(
            MinistryExperiencesCompanion.insert(
              id: 'me-1',
              title: 'Exp',
              content: 'Texto',
              mediaUrls: const drift.Value('["/nonexistent/exp.jpg"]'),
              dateTimeField: now,
              createdAt: now,
              updatedAt: now,
            ),
          );

      final report = await MediaIntegrityScanner(
        db: db,
        documentsDirectoryProvider: () async => tempDir.path,
      ).scanAndRepair(autoRepair: true);
      final totalChecked = report.countsByState.values.fold<int>(
        0,
        (a, b) => a + b,
      );
      expect(totalChecked, greaterThanOrEqualTo(9));
      expect(report.countOf(MediaIntegrityState.somenteLocal), 1);
      expect(report.countOf(MediaIntegrityState.ponteiroSemBinario), 1);
      expect(
        report.countOf(MediaIntegrityState.pathOrfao),
        greaterThanOrEqualTo(5),
      );
      expect(report.countOf(MediaIntegrityState.okLocal), 2);
      expect(report.headlineSummary, isNotEmpty);

      // Also exercise localOnly branches for voice, photos, and ticuna
      await MediaSyncPreferenceService.setPolicy(
        db,
        MediaSyncCategory.voiceNotes,
        MediaDownloadPolicy.localOnly,
      );
      await MediaSyncPreferenceService.setPolicy(
        db,
        MediaSyncCategory.personPhotos,
        MediaDownloadPolicy.localOnly,
      );
      await MediaSyncPreferenceService.setPolicy(
        db,
        MediaSyncCategory.ticunaAudio,
        MediaDownloadPolicy.localOnly,
      );
      final loReport = await MediaIntegrityScanner(
        db: db,
        documentsDirectoryProvider: () async => tempDir.path,
      ).scanAndRepair(autoRepair: false);
      expect(
        loReport.countOf(MediaIntegrityState.localOnlyExplicito),
        greaterThanOrEqualTo(5),
      );
    });
  });
}
