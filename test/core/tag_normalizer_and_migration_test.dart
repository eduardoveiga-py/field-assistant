import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/demo_data.dart';
import 'package:ministerio_pessoal/core/tag_normalization_service.dart';
import 'package:ministerio_pessoal/core/tag_normalizer.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/inbox/email_contacts_manager.dart';
import 'package:ministerio_pessoal/knowledge/knowledge_manager.dart';
import 'package:ministerio_pessoal/official_docs/official_doc_manager.dart';
import 'package:ministerio_pessoal/picture_bank/picture_entry_model.dart';
import 'package:ministerio_pessoal/ticuna/ticuna_repository.dart';

void main() {
  group('TagNormalizer & Codebase Tag Audit Tests', () {
    test(
      'normalizes uppercase, diacritics, spaces, separators and deduplicates',
      () {
        expect(TagNormalizer.normalize('Congregação'), 'congregacao');
        expect(TagNormalizer.normalize('Ações & Orações'), 'acoes-e-oracoes');
        expect(
          TagNormalizer.normalize('  Revisita   Urgente  '),
          'revisita-urgente',
        );
        expect(TagNormalizer.normalize('#Estudo Bíblico'), 'estudo-biblico');
        expect(TagNormalizer.normalize('research:ABC-123'), 'research:abc-123');
        expect(
          TagNormalizer.normalizeList([
            'Família',
            'familia',
            '  Bíblia ',
            'Pregação Ativa',
          ]),
          equals(['familia', 'biblia', 'pregacao-ativa']),
        );
        expect(
          TagNormalizer.parseAndNormalize('#Jovem, Ações Sociais; família'),
          equals(['jovem', 'acoes-sociais', 'familia']),
        );
      },
    );

    test('inspectAllStoredTags identifies legacy non-standard tags and normalizeAllStoredTags fixes all tables idempotently', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() async => db.close());

      final now = DateTime.now().toUtc();
      await db
          .into(db.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p1',
              name: 'Teste',
              firstContactAt: now,
              tags: const Value('["Família", "Estudo Bíblico", "familia"]'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.knowledgeNotes)
          .insert(
            KnowledgeNotesCompanion.insert(
              id: 'n1',
              title: 'Nota Legacy',
              content: 'Conteúdo',
              tags: const Value('["Pregação Pública", "research:art-1"]'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.researchTags)
          .insert(
            ResearchTagsCompanion.insert(
              id: 'rt1',
              name: 'Arqueologia Bíblica',
              createdAt: now,
              updatedAt: Value(now),
            ),
          );
      await db
          .into(db.researchTags)
          .insert(
            ResearchTagsCompanion.insert(
              id: 'rt2',
              name: 'arqueologia-biblica',
              createdAt: now,
              updatedAt: Value(now),
            ),
          );
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'email_contacts_registry',
              value: jsonEncode([
                {
                  'email': 'irmao@jw.org',
                  'name': 'Irmão',
                  'source': 'manual',
                  'updatedAt': now.toIso8601String(),
                  'tags': ['Congregação', 'Anciãos'],
                },
              ]),
            ),
          );

      final beforeAudit = await TagNormalizationService.inspectAllStoredTags(
        db,
      );
      expect(beforeAudit.isFullyStandardized, isFalse);
      expect(beforeAudit.nonStandardCount, greaterThanOrEqualTo(4));

      final updated = await TagNormalizationService.normalizeAllStoredTags(
        db,
        force: true,
      );
      expect(updated, greaterThan(0));

      final afterAudit = await TagNormalizationService.inspectAllStoredTags(db);
      expect(
        afterAudit.isFullyStandardized,
        isTrue,
        reason:
            'Todas as tags deveriam estar padronizadas: ${afterAudit.nonStandardFindings.map((f) => '${f.sourceTable}:${f.originalTag}').join(', ')}',
      );

      final noteRow = await (db.select(
        db.knowledgeNotes,
      )..where((t) => t.id.equals('n1'))).getSingle();
      expect(
        jsonDecode(noteRow.tags),
        equals(['pregacao-publica', 'research:art-1']),
      );

      final rTags = await db.select(db.researchTags).get();
      expect(rTags.length, 1);
      expect(rTags.first.name, 'arqueologia-biblica');

      final suggestions =
          await TagNormalizationService.collectAllRegisteredTags(db);
      expect(suggestions, contains('familia'));
      expect(suggestions, contains('estudo-biblico'));
      expect(suggestions, contains('pregacao-publica'));
      expect(suggestions, contains('congregacao'));
      expect(suggestions.any((s) => s.startsWith('research:')), isFalse);
    });

    test('all app seeds (DemoDataGenerator, TicunaRepository, OfficialDocManager) contain only canonical normalized tags', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() async => db.close());

      final repo = AppRepository(db);
      await DemoDataGenerator.populateDemoData(repo);
      final ticunaRepo = TicunaRepository(db);
      await ticunaRepo.getAllTags();
      final officialMgr = OfficialDocManager(db: db);
      await officialMgr.loadBundle();
      final km = KnowledgeManager(db: db);
      await km.createNote(
        title: 'Nota Teste',
        content: 'Conteúdo',
        tags: ['Revisita Especial', 'Estudo Bíblico'],
      );

      await EmailContactsManager.saveContact(
        db,
        email: 'seed@jw.org',
        name: 'Seed',
        tags: ['Família', 'Campo Sul'],
      );
      final pic = PictureEntry(
        id: 'pic1',
        caption: 'Teste',
        tags: ['Ilha Tucumã'],
        imageData: 'https://example.com/a.png',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await PictureBankManager.savePicture(db, pic);
      final savedPics = await PictureBankManager.loadPictures(db);
      expect(
        savedPics.firstWhere((p) => p.id == 'pic1').tags,
        equals(['ilha-tucuma']),
      );

      final audit = await TagNormalizationService.inspectAllStoredTags(db);
      expect(
        audit.isFullyStandardized,
        isTrue,
        reason:
            'Tags não padronizadas detectadas em seeds do app: ${audit.nonStandardFindings.map((f) => '${f.sourceTable}:${f.originalTag}->${f.normalizedTag}').join(', ')}',
      );
    });
  });
}
