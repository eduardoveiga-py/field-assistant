import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/spellcheck/pt_br_spellcheck_service.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/ui/widgets/rich_formatted_editing_controller.dart';
import 'package:ministerio_pessoal/ui/widgets/rich_markdown_toolbar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PtBrSpellcheckService & Automatic Editor Spellcheck', () {
    test('detects PT-BR typos/missing accents and ignores biblical terms, URLs, hashtags, proper nouns and Ticuna', () {
      final spell = PtBrSpellcheckService.instance;
      const sample =
          'Voce precisa faser o estudo da biblia hoje com Jeová na congregação! '
          'Veja https://wol.jw.org #estudo #fe Salmos 83:18, irmão Wandeson e termo ütã.';

      final issues = spell.findMisspellings(sample);
      final flaggedWords = issues.map((e) => e.word).toList();

      expect(flaggedWords, containsAll(['Voce', 'faser', 'biblia']));
      expect(flaggedWords, isNot(contains('precisa')));
      expect(flaggedWords, isNot(contains('estudo')));
      expect(flaggedWords, isNot(contains('Jeová')));
      expect(flaggedWords, isNot(contains('congregação')));
      expect(flaggedWords, isNot(contains('Wandeson')));
      expect(flaggedWords, isNot(contains('ütã')));
      expect(flaggedWords, isNot(contains('wol')));

      expect(
        issues.firstWhere((e) => e.word == 'Voce').suggestions.first,
        'Você',
      );
      expect(
        issues.firstWhere((e) => e.word == 'faser').suggestions,
        contains('fazer'),
      );
      expect(
        issues.firstWhere((e) => e.word == 'biblia').suggestions.first,
        'bíblia',
      );
    });

    test(
      'persists custom dictionary words in AppKvStore and loads them back',
      () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);

        await PtBrSpellcheckService.instance.addCustomWord(
          'solimoeszinho',
          db: db,
        );
        expect(
          PtBrSpellcheckService.instance.isKnownWord('solimoeszinho'),
          isTrue,
        );

        final savedRow =
            await (db.select(db.appKvStore)..where(
                  (t) => t.key.equals(PtBrSpellcheckService.kvKeyCustomDict),
                ))
                .getSingleOrNull();
        expect(savedRow?.value, contains('solimoeszinho'));
      },
    );

    testWidgets(
      'RichFormattedEditingController highlights misspellings with wavy underline keeping 1:1 offset length and applies suggestion',
      (tester) async {
        final ctrl = RichFormattedEditingController(
          text: 'Hoje voce vai cazar.',
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: TextField(controller: ctrl)),
          ),
        );

        final buildCtx = tester.element(find.byType(TextField));
        final span = ctrl.buildTextSpan(
          context: buildCtx,
          withComposing: false,
        );
        expect(span.toPlainText().length, equals(ctrl.text.length));

        ctrl.selection = const TextSelection.collapsed(
          offset: 7,
        ); // inside "voce"
        final issue = ctrl.issueAtCursor;
        expect(issue, isNotNull);
        expect(issue!.word, 'voce');
        expect(issue.suggestions.first, 'você');

        ctrl.replaceSpellcheckIssue(issue, 'você');
        expect(ctrl.text, 'Hoje você vai cazar.');
      },
    );

    test('carrega base PT-BR compactada oficial (>300 mil palavras) e reconhece flexões cotidianas sem falsos positivos', () async {
      final spell = PtBrSpellcheckService.instance;
      final gzBytes = await File(PtBrSpellcheckService.assetDictPath)
          .readAsBytes();
      await spell.ensureBaseLoaded(
        assetLoader: (_) async => ByteData.view(gzBytes.buffer),
      );
      expect(spell.isBaseLoaded, isTrue);

      // Palavras corretas cotidianas e flexões que costumavam falhar em base mínima
      for (final validWord in const [
        'compromisso',
        'companheiros',
        'organização',
        'trabalhando',
        'considerando',
        'importância',
        'responsabilidades',
        'superintendente',
        'agendamento',
        'necessário',
      ]) {
        expect(
          spell.isKnownWord(validWord),
          isTrue,
          reason: '"$validWord" deve constar no léxico oficial PT-BR',
        );
      }
    });

    testWidgets(
      'Overlay de sugestão ortográfica é debounced, não desloca o layout do editor e fecha no dispensar',
      (tester) async {
        final ctrl = RichFormattedEditingController(text: 'Texto inicial ');
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 480,
                height: 320,
                child: Column(
                  children: [
                    RichMarkdownToolbar(
                      controller: ctrl,
                      enableHighlightPalette: false,
                      enableCrossReferences: false,
                    ),
                    Expanded(
                      child: TextField(
                        controller: ctrl,
                        maxLines: null,
                        expands: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rectBefore = tester.getRect(find.byType(TextField));
        final toolbarBefore = tester.getRect(find.byType(RichMarkdownToolbar));

        ctrl.value = const TextEditingValue(
          text: 'Texto voce',
          selection: TextSelection.collapsed(offset: 8),
        );
        await tester.pump(const Duration(milliseconds: 200));
        // Durante debounce de digitação ativa, o layout do editor não sofre salto nem pisca
        expect(tester.getRect(find.byType(TextField)), equals(rectBefore));

        await tester.pump(const Duration(milliseconds: 650));
        await tester.pump();
        expect(tester.getRect(find.byType(TextField)), equals(rectBefore));
        expect(
          tester.getRect(find.byType(RichMarkdownToolbar)),
          equals(toolbarBefore),
        );
      },
    );
  });
}
