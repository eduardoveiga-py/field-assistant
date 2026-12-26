import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/knowledge/inline_image_config.dart';
import 'package:ministerio_pessoal/reports/knowledge_and_email_pdf_service.dart';
import 'package:ministerio_pessoal/ui/widgets/app_inline_image_view.dart';
import 'package:ministerio_pessoal/ui/widgets/emoji_picker_sheet.dart';
import 'package:ministerio_pessoal/ui/widgets/knowledge/rich_block_markdown_view.dart';
import 'package:ministerio_pessoal/ui/widgets/rich_formatted_editing_controller.dart';
import 'package:ministerio_pessoal/ui/widgets/wrapped_image_text_block.dart';

const String _tinyPngDataUri =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Rich Formatting Pro, Emojis, Wrapped Images & PDF Export', () {
    test('InlineImageConfig round-trips resize, wrap and crop without altering plain images', () {
      const plain = InlineImageConfig();
      expect(
        plain.toMarkdownTarget('app://ref/picture/p1'),
        'app://ref/picture/p1',
      );

      const custom = InlineImageConfig(
        width: 240,
        wrapMode: InlineImageWrapMode.left,
        cropRect: Rect.fromLTRB(0.1, 0.2, 0.9, 0.8),
      );
      final target = custom.toMarkdownTarget(_tinyPngDataUri);
      expect(
        target,
        contains('"imgcfg:w=240;wrap=left;crop=0.100,0.200,0.900,0.800"'),
      );

      final parsed = InlineImageConfig.parseMarkdownTarget(target);
      expect(parsed.src, _tinyPngDataUri);
      expect(parsed.config.width, 240);
      expect(parsed.config.wrapMode, InlineImageWrapMode.left);
      expect(parsed.config.cropRect!.left, closeTo(0.1, 0.01));
      expect(parsed.config.cropRect!.bottom, closeTo(0.8, 0.01));
    });

    test('RichFormattedEditingController round-trips fontFamily, indent margins, alignment, numbered list and anchored image positions', () {
      final ctrl = RichFormattedEditingController(
        text: 'Título estilizado\nPrimeiro item\nSegundo item',
      );

      // Select first line for PTSerif font, center alignment & indent 1
      ctrl.selection = const TextSelection(baseOffset: 0, extentOffset: 17);
      ctrl.applyFontFamily('PTSerif');
      ctrl.setLineAlignment(TextAlign.center);
      ctrl.adjustIndent(1);

      // Select lines 2..3 for numbered list
      ctrl.selection = TextSelection(
        baseOffset: 18,
        extentOffset: ctrl.text.length,
      );
      ctrl.toggleNumberedList();
      expect(ctrl.text, contains('1. Primeiro item'));
      expect(ctrl.text, contains('2. Segundo item'));

      // Insert formatted image anchored at line 1 and move down to line 2
      ctrl.addInlineImage(
        alt: 'Foto Mapa',
        src: _tinyPngDataUri,
        config: const InlineImageConfig(
          width: 200,
          wrapMode: InlineImageWrapMode.right,
        ),
        anchorLine: 1,
      );
      ctrl.moveInlineImage(0, 1);
      expect(ctrl.inlineImages.single.anchorLine, 2);

      final markup = ctrl.toMarkup();
      expect(markup, contains('text-align:center'));
      expect(markup, contains('margin-left:24px'));
      expect(markup, contains('font-family:PTSerif'));
      expect(markup, contains('"imgcfg:w=200;wrap=right"'));

      final reloaded = RichFormattedEditingController.fromMarkup(markup);
      expect(reloaded.lineAligns[0], TextAlign.center);
      expect(reloaded.lineIndents[0], 1);
      expect(
        reloaded.inlineImages.single.config.wrapMode,
        InlineImageWrapMode.right,
      );
      expect(reloaded.inlineImages.single.config.width, 200);
    });

    testWidgets(
      'WrappedImageTextBlock adapts multi-line text beside left/right floated images without overflow',
      (tester) async {
        final longParagraph = List.generate(
          25,
          (i) =>
              'Este texto bíblico se adapta lateralmente ao redor da imagem na linha $i.',
        ).join(' ');

        final md =
            '![Gravura]($_tinyPngDataUri "imgcfg:w=180;wrap=left;crop=0.1,0.1,0.9,0.9")\n$longParagraph';

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: 520,
                  child: RichBlockMarkdownView(text: md, isDark: false),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(WrappedImageTextBlock), findsOneWidget);
        expect(find.byType(AppInlineImageView), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'EmojiFieldButton opens searchable PT-BR emoji catalog and inserts emoji at cursor in title',
      (tester) async {
        final titleCtrl = TextEditingController(text: 'Estudo Semanal');
        addTearDown(titleCtrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TextField(
                controller: titleCtrl,
                decoration: InputDecoration(
                  labelText: 'Título',
                  suffixIcon: EmojiFieldButton(controller: titleCtrl),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('btn_title_emoji_picker')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('input_emoji_search')),
          'biblia',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('emoji_item_📖')));
        await tester.pumpAndSettle();

        expect(titleCtrl.text, contains('📖'));
      },
    );

    test('KnowledgeAndEmailPdfService generates valid PDF for rich note with fonts, align and wrapped image', () async {
      const md =
          '<p style="text-align:center;margin-left:24px"><span style="font-family:PTSerif">Título Elegante</span></p>\n\n'
          '![Mapa]($_tinyPngDataUri "imgcfg:w=180;wrap=left")\n'
          'Parágrafo informativo de exemplo para exportação completa em PDF offline.';

      final bytes = await KnowledgeAndEmailPdfService.buildSingleItemPdfBytes(
        title: 'Nota Completa',
        content: md,
        itemType: 'Nota',
        category: 'study',
      );
      expect(bytes, isA<Uint8List>());
      expect(bytes.length, greaterThan(500));
      expect(utf8.decode(bytes.sublist(0, 4)), '%PDF');
    });
  });
}
