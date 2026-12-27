import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/knowledge/smart_paste_markdown_parser.dart';
import 'package:ministerio_pessoal/ui/widgets/rich_formatted_editing_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SmartPasteMarkdownParser & RichFormattedEditingController', () {
    test('converts ChatGPT Markdown formatting instantaneously upon paste', () {
      final ctrl = RichFormattedEditingController();
      const chatGptOutput = '''
## Estudo de Romanos 8
-- Ponto principal com **destaque forte** e *ênfase*
- Subponto 1
1. Primeiro passo
---
Veja mais em [JW.org](https://www.jw.org)''';

      ctrl.value = const TextEditingValue(
        text: chatGptOutput,
        selection: TextSelection.collapsed(offset: chatGptOutput.length),
      );

      expect(ctrl.text, isNot(contains('##')));
      expect(ctrl.text, isNot(contains('**')));
      expect(ctrl.text, contains('Estudo de Romanos 8'));
      expect(
        ctrl.text,
        contains('• Ponto principal com destaque forte e ênfase'),
      );
      expect(ctrl.text, contains('• Subponto 1'));
      expect(ctrl.text, contains('1. Primeiro passo'));
      expect(ctrl.text, contains('──────────'));
      expect(ctrl.text, contains('Veja mais em JW.org'));

      expect(ctrl.lineStyles[0], RichBlockStyle.h2);
      expect(
        ctrl.spans.any(
          (s) =>
              s.bold && ctrl.text.substring(s.start, s.end) == 'destaque forte',
        ),
        isTrue,
      );
      expect(
        ctrl.spans.any(
          (s) => s.italic && ctrl.text.substring(s.start, s.end) == 'ênfase',
        ),
        isTrue,
      );
      expect(ctrl.spans.any((s) => s.linkUrl == 'https://www.jw.org'), isTrue);
      expect(ctrl.canRevertLastSmartPaste, isTrue);

      // Optional revert to plain pasted characters works cleanly
      ctrl.revertLastSmartPasteToPlain();
      expect(ctrl.text, equals(chatGptOutput));
    });

    test('distinguishes literal characters (#1, 10--20, --flag, 2 * 3, snake_case, dates) from Markdown formatting', () {
      const literalText =
          'Item #1 da reunião #geral em 03.12.2026: intervalo 10--20, '
          'comando git --force, cálculo 2 * 3 = 6 e URL https://site.org/a_b_c.';

      expect(
        SmartPasteMarkdownParser.looksLikeFormattedPaste(literalText),
        isFalse,
      );

      final ctrl = RichFormattedEditingController();
      ctrl.value = const TextEditingValue(
        text: literalText,
        selection: TextSelection.collapsed(offset: literalText.length),
      );
      expect(ctrl.text, equals(literalText));
      expect(ctrl.spans, isEmpty);
      expect(ctrl.lineStyles, isEmpty);
    });
  });
}
