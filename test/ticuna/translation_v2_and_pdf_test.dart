import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/knowledge/note_cover_config.dart';
import 'package:ministerio_pessoal/ticuna/models/translation_models.dart';
import 'package:ministerio_pessoal/ticuna/services/ticuna_pdf_text_renderer.dart';
import 'package:ministerio_pessoal/ticuna/services/translation_assistant_service.dart';
import 'package:ministerio_pessoal/ticuna/services/translation_pdf_service.dart';
import 'package:ministerio_pessoal/ticuna/services/translation_repository.dart';
import 'package:ministerio_pessoal/ticuna/ticuna_unicode_helper.dart';
import 'package:ministerio_pessoal/ticuna/widgets/translation_workbench_tab.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/widgets/knowledge/note_cover_picker_dialog.dart';
import 'package:ministerio_pessoal/ui/widgets/knowledge/second_brain_rich_editor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('Traduções v2 — Ticuna PDF, Anúncios & Teclado Topo', () {
    test('toPdfPrecomposed normaliza NFD e detecta clusters empilhados', () {
      const nfd =
          'Wenaaru\u0308 duu\u0303u\u0308gu\u0308u\u0303 i\u0303 e\u0303 u\u0303';
      final pre = TicunaUnicodeHelper.toPdfPrecomposed(nfd);
      expect(pre.contains('ĩ'), isTrue);
      expect(pre.contains('ẽ'), isTrue);
      expect(pre.contains('ũ'), isTrue);
      expect(TicunaPdfTextRenderer.hasStackedCluster('duü\u0303'), isTrue);
      expect(TicunaPdfTextRenderer.hasStackedCluster('simples'), isFalse);
    });

    test('segmentAnnouncementsSource e extractAllReferences processam Anúncios e Lembretes + Cartas PDF', () async {
      const rawAnnouncements = '''
Anúncios e lembretes
Dezembro de 2026
PARA AS CONGREGAÇÕES
1. **Orientações para considerar *A Palavra de Deus É a Verdade*:** Disponível no documento (S-478) junto com S-38 no jw.org e Salmos 119:105.
2. **Renovação de Betel:** Petição A-19 disponível para voluntários.
''';
      final res = TranslationAssistantService.segmentAnnouncementsSource(
        rawAnnouncements,
      );
      expect(res.detectedTitle, 'Anúncios e lembretes');
      expect(res.detectedMetadata['themeValue'], 'Dezembro de 2026');
      expect(res.detectedMetadata['announcementMode'], 'official_numbered');
      expect(res.segments.length, 2);

      final doc = TranslationDocument(
        id: 'doc-anuncios-1',
        title: res.detectedTitle,
        documentType: 'anuncios',
        targetLanguageId: 'tca',
        metadata: res.detectedMetadata,
        segments: [
          res.segments[0].copyWith(
            translatedText:
                'Taeneẽ yaõgüũtücumüarü na ngupetüü̃ tá duü̃ü̃güü̃ i iyadaugü.',
            imageBase64: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
          ),
          res.segments[1],
        ],
        pdfLayoutStyleId: 'classic_refined',
        pdfBodyFontId: 'caladea',
        createdAt: DateTime.now().toUtc(),
        updatedAt: DateTime.now().toUtc(),
      );

      final refs = TranslationAssistantService.extractAllReferences(doc);
      expect(refs, contains('S-478'));
      expect(refs, contains('S-38'));
      expect(refs, contains('A-19'));
      expect(refs, contains('jw.org'));

      final Uint8List pdfBytes = await TranslationPdfService.generatePdfBytes(
        doc,
      );
      expect(pdfBytes.length, greaterThan(1500));
      expect(utf8.decode(pdfBytes.take(5).toList()), '%PDF-');
    });

    testWidgets(
      'Teclado Ticuna inicia minimizado, abre em linha única no topo, preserva cursor e persiste modo Paralelo/Interlinear',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = TranslationRepository(db);
        final ticunaLang = AppLanguageEntry(
          id: 'tca',
          name: 'Ticuna (Magüta)',
          code: 'tca',
          symbol: '🏹',
          diacritics:
              '["ĩ","ü̃","ü̃́","ũ","ã́","ẽ","Ĩ","Ü̃","Ü̃́","Ũ","Ã́","Ẽ"]',
          isDefault: true,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          revision: 1,
        );

        final doc = TranslationDocument(
          id: 'doc-wb-test',
          title: 'Anúncios/Unagüũ',
          documentType: 'anuncios',
          targetLanguageId: 'tca',
          viewMode: 'interlinear',
          segments: [
            TranslationSegment.create(
              sourceText: 'Visita do superintendente',
              translatedText: 'Taene ',
            ),
          ],
          createdAt: DateTime.now().toUtc(),
          updatedAt: DateTime.now().toUtc(),
        );
        await repo.saveDocument(doc);

        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: Scaffold(
                body: TranslationWorkbenchTab(
                  activeLang: ticunaLang,
                  activeDiacritics: TicunaUnicodeHelper.canonicalVowels,
                  words: const [],
                  phrases: const [],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Abre o documento salvo
        await tester.tap(find.text('Anúncios/Unagüũ'));
        await tester.pumpAndSettle();

        // Teclado deve iniciar minimizado
        expect(find.byKey(const Key('top_ticuna_keyboard_bar')), findsNothing);

        // Expande teclado no topo
        await tester.ensureVisible(find.text('Teclado Ticuna'));
        await tester.tap(find.text('Teclado Ticuna'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('top_ticuna_keyboard_bar')),
          findsOneWidget,
        );

        // Posiciona cursor no meio de "Taene " (offset 2) e insere 'ĩ'
        final fieldFinder = find.byType(TextField).last;
        final editable = tester.widget<TextField>(fieldFinder);
        editable.controller!.selection = const TextSelection.collapsed(
          offset: 2,
        );
        await tester.pump();

        final keyFinder = find.descendant(
          of: find.byKey(const Key('top_ticuna_keyboard_bar')),
          matching: find.text('ĩ'),
        );
        await tester.ensureVisible(keyFinder);
        await tester.tap(keyFinder);
        await tester.pumpAndSettle();

        expect(editable.controller!.text, 'Taĩene ');
        expect(editable.controller!.selection.baseOffset, 3);

        // Alterna para Paralelo e valida persistência no banco e presença do SecondBrainRichEditor em ambos modos
        expect(find.byType(SecondBrainRichEditor), findsOneWidget);
        expect(
          find.byKey(const Key('btn_translation_insert_ref_top')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('btn_translation_cover')), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const Key('btn_toggle_view_mode')),
        );
        await tester.tap(find.byKey(const Key('btn_toggle_view_mode')));
        await tester.pumpAndSettle();
        expect(find.byType(SecondBrainRichEditor), findsOneWidget);

        final reloaded = await repo.loadDocument('doc-wb-test');
        expect(reloaded?.viewMode, 'parallel');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    test('Repository & PDF: coverJson, extração de links app://ref e [[wikilinks]], exportação limpa e NotoSans PDF', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = TranslationRepository(db);
      final coverJson = jsonEncode(
        NoteCoverConfig.mergeCoverIntoPropertiesMap(
          const {},
          const NoteCoverConfig(presetId: 'aurora_indigo', iconId: 'mic'),
        ),
      );

      final doc = TranslationDocument(
        id: 'doc-kb-parity',
        title: 'Esboço com Capa e Referências',
        documentType: 'esboco',
        targetLanguageId: 'tca',
        coverJson: coverJson,
        segments: [
          TranslationSegment.create(
            sourceText:
                'Veja [João 3:16](app://ref/bible/43/3/16) e [[Estudo da Fé]].',
            translatedText:
                'Nüũ [João 3:16](app://ref/bible/43/3/16) duü̃ü̃güü̃.',
          ),
        ],
        createdAt: DateTime.now().toUtc(),
        updatedAt: DateTime.now().toUtc(),
      );
      final saved = await repo.saveDocument(doc);
      expect(saved.coverJson, coverJson);
      expect(saved.references, containsAll(['João 3:16', 'Estudo da Fé']));

      final summaries = await repo.loadDocumentSummaries();
      final summary = summaries.firstWhere((e) => e.id == 'doc-kb-parity');
      expect(summary.coverJson, coverJson);

      final pulpitText = TranslationAssistantService.exportInterlinearText(
        saved,
      );
      expect(pulpitText, isNot(contains('app://ref/')));
      expect(pulpitText, contains('João 3:16'));

      final pdfBytes = await TranslationPdfService.generatePdfBytes(saved);
      expect(utf8.decode(pdfBytes.take(5).toList()), '%PDF-');
    });

    testWidgets(
      'UI Traducoes exibe capa NoteCoverHeaderBackground no card da lista e no editor com chips de referencia',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = TranslationRepository(db);
        final coverJson = jsonEncode(
          NoteCoverConfig.mergeCoverIntoPropertiesMap(
            const {},
            const NoteCoverConfig(presetId: 'aurora_indigo', iconId: 'mic'),
          ),
        );
        final doc = TranslationDocument(
          id: 'doc-kb-parity-ui',
          title: 'Esboço com Capa e Referências',
          documentType: 'esboco',
          targetLanguageId: 'tca',
          coverJson: coverJson,
          segments: [
            TranslationSegment.create(
              sourceText: 'Veja [João 3:16](app://ref/bible/43/3/16) e [[Estudo da Fé]].',
              translatedText:
                  'Nüũ [João 3:16](app://ref/bible/43/3/16) duü̃ü̃güü̃.',
            ),
          ],
          createdAt: DateTime.now().toUtc(),
          updatedAt: DateTime.now().toUtc(),
        );
        await repo.saveDocument(doc);

        final ticunaLang = AppLanguageEntry(
          id: 'tca',
          name: 'Ticuna (Magüta)',
          code: 'tca',
          symbol: '🏹',
          diacritics: '["ĩ","ü̃","ẽ"]',
          isDefault: true,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          revision: 1,
        );

        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: Scaffold(
                body: TranslationWorkbenchTab(
                  activeLang: ticunaLang,
                  activeDiacritics: TicunaUnicodeHelper.canonicalVowels,
                  words: const [],
                  phrases: const [],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(NoteCoverHeaderBackground), findsOneWidget);
        expect(find.text('Esboço com Capa e Referências'), findsOneWidget);

        await tester.tap(find.text('Esboço com Capa e Referências'));
        await tester.pumpAndSettle();
        expect(find.byType(NoteCoverHeaderBackground), findsOneWidget);
        expect(find.text('João 3:16'), findsWidgets);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
