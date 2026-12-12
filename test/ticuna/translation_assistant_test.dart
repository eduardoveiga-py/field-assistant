import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:ministerio_pessoal/core/app_theme.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/sync/synced_kv_bridge.dart';
import 'package:ministerio_pessoal/ticuna/models/ticuna_models.dart';
import 'package:ministerio_pessoal/ticuna/models/translation_models.dart';
import 'package:ministerio_pessoal/ticuna/services/translation_assistant_service.dart';
import 'package:ministerio_pessoal/ticuna/services/translation_pdf_service.dart';
import 'package:ministerio_pessoal/ticuna/services/translation_repository.dart';
import 'package:ministerio_pessoal/ticuna/ticuna_providers.dart';
import 'package:ministerio_pessoal/ticuna/ticuna_repository.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/ticuna_screen.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('TranslationAssistantService — Motor Estilo MEPS', () {
    test('Segmenta esboço de discurso com título, metadados, seções, tempo e negrito', () {
      const sample = '''
N.º 8 — Viva para fazer a vontade de Deus
Wiyae: 52 - Yeuwana Inanaã i Tórü Maũ
Natchiga: 8 - Namaũ na Tupanaarü ngútchaũ naü tá
Ore iucü: Eduardo Veiga
Natücumü: Ticuna, Santo Antônio do Iça

1. O ESPÍRITO DE INDEPENDÊNCIA DOMINA ESTE MUNDO
Tempo: 2 minutos
Todos nós gostamos de ter liberdade.
E isso não é errado. Jeová nos criou com a capacidade de fazer escolhas.
**Será que uma pessoa que faz tudo o que quer é realmente livre?**
Leia Salmo 37:29 para ver a promessa.
''';

      final res = TranslationAssistantService.segmentSourceText(sample);
      expect(res.detectedTitle, 'N.º 8 — Viva para fazer a vontade de Deus');
      expect(
        res.detectedMetadata['songValue'],
        '52 - Yeuwana Inanaã i Tórü Maũ',
      );
      expect(
        res.detectedMetadata['themeValue'],
        '8 - Namaũ na Tupanaarü ngútchaũ naü tá',
      );
      expect(res.detectedMetadata['speakerValue'], 'Eduardo Veiga');
      expect(res.detectedMetadata['congValue'], 'Ticuna, Santo Antônio do Iça');

      expect(res.segments.length, 6);
      expect(res.segments[0].kind, TranslationSegmentKind.heading);
      expect(res.segments[1].kind, TranslationSegmentKind.timing);
      expect(res.segments[2].kind, TranslationSegmentKind.paragraph);
      expect(res.segments[4].kind, TranslationSegmentKind.boldPrompt);
      expect(res.segments[4].isBold, isTrue);
      expect(
        res.segments[4].sourceText,
        'Será que uma pessoa que faz tudo o que quer é realmente livre?',
      );
      expect(res.segments[5].kind, TranslationSegmentKind.scripture);

      final citations = TranslationAssistantService.extractBibleCitations(
        res.segments[5].sourceText,
      );
      expect(citations.length, 1);
      expect(citations.first.bookNumber, 19);
      expect(citations.first.chapter, 37);
      expect(citations.first.verseSpec, '29');
    });

    test('Encontra termos do Dicionário e sugestões fuzzy da Memória de Tradução (TM)', () {
      final now = DateTime.now();
      final words = [
        TicunaWord(
          id: 'w1',
          word: 'Tupana',
          translation: 'Deus / Jeová',
          createdAt: now,
          updatedAt: now,
        ),
        TicunaWord(
          id: 'w2',
          word: 'Duü̃',
          translation: 'Pessoa',
          createdAt: now,
          updatedAt: now,
        ),
      ];
      final phrases = [
        TicunaPhrase(
          id: 'p1',
          phrase: 'Tupana ü̃́ meã ngi\'ũ com duü̃.',
          translation: 'Deus quer o bem de todas as pessoas.',
          createdAt: now,
          updatedAt: now,
        ),
      ];
      final tm = [
        TranslationMemoryEntry(
          id: 'tm1',
          sourceText: 'Todos nós gostamos de ter liberdade.',
          targetText:
              'Guũ i yiemagü tüũ namegü nüũ iuneta ta\'acü tá tatchibüetchaũ.',
          targetLanguageId: 'tca',
          updatedAt: now,
        ),
      ];

      final hits = TranslationAssistantService.findGlossaryHits(
        sourceSegment: 'Jeová ama cada pessoa sincera.',
        words: words,
        phrases: phrases,
        targetLanguageId: 'tca',
      );
      expect(hits.any((h) => h.targetTerm == 'Tupana'), isTrue);
      expect(hits.any((h) => h.targetTerm == 'Duü̃'), isTrue);

      final suggestions = TranslationAssistantService.findTmSuggestions(
        sourceSegment: 'Todos nós gostamos de ter muita liberdade.',
        tmEntries: tm,
        phrases: phrases,
        targetLanguageId: 'tca',
      );
      expect(suggestions, isNotEmpty);
      expect(suggestions.first.percent, greaterThanOrEqualTo(60));
    });

    test(
      'QA detecta diacríticos Ticuna não normalizados e inconsistências',
      () {
        final doc = TranslationDocument(
          id: 'd1',
          title: 'Teste QA',
          targetLanguageId: 'tca',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          segments: [
            TranslationSegment.create(
              sourceText: 'Todos nós gostamos de liberdade.',
              translatedText: 'Duu~ meã',
            ),
            TranslationSegment.create(
              sourceText: 'Todos nós gostamos de liberdade.',
              translatedText: 'Duü̃ ngẽma',
            ),
          ],
        );

        final issues = TranslationAssistantService.analyzeDocumentQa(doc);
        expect(issues.any((i) => i.code == 'unnormalized_diacritics'), isTrue);
        expect(issues.any((i) => i.code == 'inconsistent_tm'), isTrue);
      },
    );

    test(
      'Exporta texto interlinear, somente tradução, tabela Markdown e PDF',
      () async {
        final doc = TranslationDocument(
          id: 'd2',
          title: 'N.º 8 — Viva para fazer a vontade de Deus',
          targetLanguageId: 'tca',
          metadata: const {
            'songLabel': 'Wiyae',
            'songValue': '52 - Yeuwana Inanaã i Tórü Maũ',
            'speakerLabel': 'Ore iucü',
            'speakerValue': 'Eduardo Veiga',
          },
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          segments: [
            TranslationSegment.create(
              kind: TranslationSegmentKind.heading,
              sourceText: '1. O ESPÍRITO DE INDEPENDÊNCIA',
              isBold: true,
            ),
            TranslationSegment.create(
              sourceText: 'Todos nós gostamos de ter liberdade.',
              translatedText: 'Guũ i yiemagü tüũ namegü.',
            ),
          ],
        );

        final interlinear = TranslationAssistantService.exportInterlinearText(
          doc,
          markdown: true,
        );
        expect(interlinear, contains('Wiyae: 52 - Yeuwana Inanaã i Tórü Maũ'));
        expect(interlinear, contains('Todos nós gostamos de ter liberdade.'));
        expect(interlinear, contains('Guũ i yiemagü tüũ namegü.'));

        final targetOnly = TranslationAssistantService.exportTargetOnlyText(
          doc,
        );
        expect(targetOnly, contains('Guũ i yiemagü tüũ namegü.'));
        expect(
          targetOnly.contains('Todos nós gostamos de ter liberdade.'),
          isFalse,
        );

        final pdfInterlinear = await TranslationPdfService.generatePdfBytes(
          doc,
        );
        expect(pdfInterlinear.length, greaterThan(500));
        expect(utf8.decode(pdfInterlinear.take(5).toList()), '%PDF-');

        final pdfTarget = await TranslationPdfService.generatePdfBytes(
          doc,
          targetOnly: true,
        );
        expect(pdfTarget.length, greaterThan(500));
        expect(utf8.decode(pdfTarget.take(5).toList()), '%PDF-');
      },
    );
  });

  group('TranslationRepository & E2EE KV Sync', () {
    test('Persiste documento, atualiza Memória de Tradução e mescla via SyncedKvBridge', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = TranslationRepository(db);

      final doc = TranslationDocument(
        id: 'tr-doc-1',
        title: 'Discurso 8',
        targetLanguageId: 'tca',
        createdAt: DateTime.now().toUtc(),
        updatedAt: DateTime.now().toUtc(),
        segments: [
          TranslationSegment.create(
            sourceText: 'Jeová nos criou.',
            translatedText: 'Yeuwa tüũ naũũ.',
          ),
        ],
      );

      await repo.saveDocument(doc);
      final summaries = await repo.loadDocumentSummaries();
      expect(summaries.length, 1);
      expect(summaries.first.translatedSegments, 1);

      final loaded = await repo.loadDocument('tr-doc-1');
      expect(loaded?.title, 'Discurso 8');
      expect(loaded?.segments.single.translatedText, 'Yeuwa tüũ naũũ.');

      final tm = await repo.loadTranslationMemory();
      expect(tm.length, 1);
      expect(tm.first.targetText, 'Yeuwa tüũ naũũ.');

      expect(SyncedKvBridge.isSyncableKey('translation_docs_index_v1'), isTrue);
      expect(SyncedKvBridge.isSyncableKey('translation_tm_v1'), isTrue);
      expect(SyncedKvBridge.isSyncableKey('translation_doc_tr-doc-1'), isTrue);

      await repo.deleteDocument('tr-doc-1');
      final afterDelete = await repo.loadDocumentSummaries();
      expect(afterDelete, isEmpty);
    });
  });

  group('Widget Test Mobile (390x844): TicunaScreen Aba Traduções', () {
    testWidgets(
      'Abre aba Traduções, cria documento segmentado e usa teclado Ticuna sem overflow',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final ticunaRepo = TicunaRepository(db);
        final now = DateTime.now();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              ticunaRepositoryProvider.overrideWithValue(ticunaRepo),
              ticunaWordsStreamProvider.overrideWithValue(
                AsyncValue.data([
                  TicunaWord(
                    id: 'w1',
                    word: 'Tupana',
                    translation: 'Deus',
                    createdAt: now,
                    updatedAt: now,
                  ),
                ]),
              ),
              ticunaPhrasesStreamProvider.overrideWithValue(
                const AsyncValue.data([]),
              ),
              ticunaTagsStreamProvider.overrideWithValue(
                const AsyncValue.data([]),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              localizationsDelegates: const [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: const [Locale('pt', 'BR')],
              home: const TicunaScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Navega para a aba Traduções
        final tabFinder = find.textContaining('Traduções');
        await tester.ensureVisible(tabFinder);
        await tester.tap(tabFinder);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('btn_new_translation_doc')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // Cria nova tradução
        await tester.tap(find.byKey(const Key('btn_new_translation_doc')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('field_translation_source_paste')),
          'N.º 8 — Viva para Deus\n\nDeus ama as pessoas.',
        );
        await tester.tap(
          find.byKey(const Key('btn_confirm_create_translation')),
        );
        await tester.pumpAndSettle();

        // Verifica segmento criado e teclado Ticuna visível sem overflow
        expect(find.text('Deus ama as pessoas.'), findsOneWidget);
        expect(find.text('Deus → Tupana'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Toca no chip de glossário para inserir Tupana
        await tester.tap(find.text('Deus → Tupana'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Tupana'), findsWidgets);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 20));
      },
    );
  });
}
