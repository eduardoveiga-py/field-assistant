import 'package:flutter/material.dart';

import '../ui/widgets/highlight_text_helper.dart';
import '../ui/widgets/rich_formatted_editing_controller.dart';
import 'inline_image_config.dart';

/// Resultado da interpretação inteligente de texto Markdown colado (ex.: ChatGPT).
class SmartPasteResult {
  final String visibleText;
  final List<RichStyleSpan> spans;
  final Map<int, RichBlockStyle> lineStyles;
  final Map<int, int> lineIndents;
  final Map<int, TextAlign> lineAligns;
  final List<RichInlineImage> images;
  final bool didTransform;

  const SmartPasteResult({
    required this.visibleText,
    required this.spans,
    required this.lineStyles,
    required this.lineIndents,
    required this.lineAligns,
    required this.images,
    required this.didTransform,
  });
}

/// Interpretador instantâneo de formatação Markdown (estilo ChatGPT) ao colar no editor.
///
/// Converte sintaxe estrutural e inline em formatação visual limpa, mas preserva
/// caracteres literais que NÃO são formatação (`#1`, `10--20`, `--flag`, `2 * 3`,
/// URLs ou `snake_case`, datas `03.12.2026`).
class SmartPasteMarkdownParser {
  SmartPasteMarkdownParser._();

  static final RegExp _headingLineRegex = RegExp(
    r'^(\s{0,3})(#{1,6})\s+(\S.*)$',
  );
  static final RegExp _quoteLineRegex = RegExp(r'^\s*>\s+(\S.*)$');
  static final RegExp _checkTodoLineRegex = RegExp(
    r'^(\s*)-\s+\[\s*\]\s+(\S.*)$',
  );
  static final RegExp _checkDoneLineRegex = RegExp(
    r'^(\s*)-\s+\[[xX]\]\s+(\S.*)$',
  );
  static final RegExp _bulletLineRegex = RegExp(
    r'^(\s*)(?:[-*+]|--)\s+(\S.*)$',
  );
  static final RegExp _orderedLineRegex = RegExp(
    r'^(\s*)(\d+)[\.\)]\s+(\S.*)$',
  );
  static final RegExp _dividerLineRegex = RegExp(
    r'^\s*(?:-{3,}|\*{3,}|_{3,}|--)\s*$',
  );
  static final RegExp _tableDividerRegex = RegExp(
    r'^\s*\|?\s*:?-{2,}:?(?:\s*\|\s*:?-{2,}:?)*\s*\|?\s*$',
  );

  // Tokens inline estritos para diferenciar texto comum de formatação real.
  static final RegExp _strictInlineRegex = RegExp(
    r'(\*\*\*[^\*\s](?:[^\*]*?[^\*\s])?\*\*\*)'
    r'|(\*\*[^\*\s](?:[^\*]*?[^\*\s])?\*\*)'
    r'|((?<![\w*])\*[^\*\s\n](?:[^\*\n]*?[^\*\s\n])?\*(?![\w*]))'
    r'|((?<![\w/])___[^_\s](?:[^_]*?[^_\s])?___(?!\w))'
    r'|((?<![\w/])__[^_\s](?:[^_]*?[^_\s])?__(?!\w))'
    r'|((?<![\w/:.-])_[^_\s\n](?:[^_\n]*?[^_\s\n])?_(?![\w/]))'
    r'|(`[^`\n]+?`)'
    r'|(~~[^~\s](?:[^~\n]*?[^~\s])?~~)'
    r'|(\[[^\]\n]+\]\((?:https?://|app://|mailto:)[^)\s]+\))',
  );

  static bool looksLikeFormattedPaste(String raw) {
    if (raw.trim().isEmpty || raw.length < 3) return false;
    final norm = raw.replaceAll('\r\n', '\n');
    final lines = norm.split('\n');
    for (final line in lines) {
      if (_headingLineRegex.hasMatch(line) ||
          _quoteLineRegex.hasMatch(line) ||
          _checkTodoLineRegex.hasMatch(line) ||
          _checkDoneLineRegex.hasMatch(line) ||
          _bulletLineRegex.hasMatch(line) ||
          _orderedLineRegex.hasMatch(line) ||
          _dividerLineRegex.hasMatch(line)) {
        return true;
      }
    }
    if (_strictInlineRegex.hasMatch(norm)) return true;
    if (InlineImageConfig.imageRegex.hasMatch(norm)) return true;
    return false;
  }

  static SmartPasteResult parse(
    String rawPasted, {
    int baseOffset = 0,
    int baseLineIdx = 0,
  }) {
    if (rawPasted.isEmpty) {
      return const SmartPasteResult(
        visibleText: '',
        spans: [],
        lineStyles: {},
        lineIndents: {},
        lineAligns: {},
        images: [],
        didTransform: false,
      );
    }

    final norm = rawPasted.replaceAll('\r\n', '\n');
    final rawLines = norm.split('\n');
    final outBuf = StringBuffer();
    final spans = <RichStyleSpan>[];
    final lineStyles = <int, RichBlockStyle>{};
    final lineIndents = <int, int>{};
    final images = <RichInlineImage>[];
    var transformed = false;

    for (var i = 0; i < rawLines.length; i++) {
      var line = rawLines[i];
      if (i > 0) outBuf.write('\n');
      final lineStart = baseOffset + outBuf.length;
      final absLineIdx = baseLineIdx + i;

      // Extrai imagem eventual na linha preservando âncora de parágrafo
      line = line.replaceAllMapped(InlineImageConfig.imageRegex, (m) {
        final target = m.group(1) != null
            ? InlineImageConfig.parseMarkdownTarget(m.group(2) ?? '')
            : (
                src: (m.group(4) ?? '').trim(),
                config: const InlineImageConfig(),
              );
        final rawAlt = m.group(1) ?? m.group(3) ?? '';
        final alt = HighlightTextHelper.stripHighlightTags(rawAlt)
            .replaceFirst(RegExp(r'^🖼️\s*'), '')
            .trim();
        if (target.src.isNotEmpty) {
          images.add(
            RichInlineImage(
              alt: alt.isEmpty ? 'Imagem' : alt,
              src: target.src,
              config: target.config,
              anchorLine: absLineIdx,
            ),
          );
          transformed = true;
        }
        return '';
      });

      // Preserva linhas de tabela GFM para renderização estruturada no leitor
      final trimmed = line.trim();
      final isGfmTableRow = trimmed.startsWith('|') && trimmed.contains('|');
      final isGfmDivider =
          _tableDividerRegex.hasMatch(trimmed) && trimmed.contains('|');
      if (isGfmTableRow || isGfmDivider) {
        outBuf.write(line);
        continue;
      }

      if (_dividerLineRegex.hasMatch(line)) {
        outBuf.write('──────────');
        transformed = true;
        continue;
      }

      final headM = _headingLineRegex.firstMatch(line);
      if (headM != null) {
        final hashes = headM.group(2)!;
        lineStyles[absLineIdx] = hashes.length <= 1
            ? RichBlockStyle.h1
            : (hashes.length == 2 ? RichBlockStyle.h2 : RichBlockStyle.h3);
        line = headM.group(3)!;
        transformed = true;
      } else if (_quoteLineRegex.firstMatch(line) case final qm?) {
        lineStyles[absLineIdx] = RichBlockStyle.quote;
        line = qm.group(1)!;
        transformed = true;
      } else if (_checkTodoLineRegex.firstMatch(line) case final ctm?) {
        final spaces = ctm.group(1)!.length;
        if (spaces >= 2) lineIndents[absLineIdx] = (spaces ~/ 2).clamp(1, 4);
        line = '☐ ${ctm.group(2)!}';
        transformed = true;
      } else if (_checkDoneLineRegex.firstMatch(line) case final cdm?) {
        final spaces = cdm.group(1)!.length;
        if (spaces >= 2) lineIndents[absLineIdx] = (spaces ~/ 2).clamp(1, 4);
        line = '☑ ${cdm.group(2)!}';
        transformed = true;
      } else if (_bulletLineRegex.firstMatch(line) case final bm?) {
        final spaces = bm.group(1)!.length;
        if (spaces >= 2) lineIndents[absLineIdx] = (spaces ~/ 2).clamp(1, 4);
        line = '• ${bm.group(2)!}';
        transformed = true;
      } else if (_orderedLineRegex.firstMatch(line) case final om?) {
        final spaces = om.group(1)!.length;
        if (spaces >= 2) lineIndents[absLineIdx] = (spaces ~/ 2).clamp(1, 4);
        final numStr = om.group(2)!;
        final normalized = '$numStr. ${om.group(3)!}';
        if (normalized != line.trimLeft() || spaces >= 2) {
          transformed = true;
        }
        line = normalized;
      }

      final hadInline = _strictInlineRegex.hasMatch(line);
      if (hadInline) transformed = true;
      _parseStrictInline(
        line,
        baseOffset: lineStart,
        outBuf: outBuf,
        outSpans: spans,
        inherited: const RichStyleSpan(start: 0, end: 0),
        globalStartOffset: baseOffset,
      );
    }

    return SmartPasteResult(
      visibleText: outBuf.toString(),
      spans: spans,
      lineStyles: lineStyles,
      lineIndents: lineIndents,
      lineAligns: const {},
      images: images,
      didTransform: transformed,
    );
  }

  static void _parseStrictInline(
    String input, {
    required int baseOffset,
    required StringBuffer outBuf,
    required List<RichStyleSpan> outSpans,
    required RichStyleSpan inherited,
    required int globalStartOffset,
  }) {
    var lastEnd = 0;
    for (final m in _strictInlineRegex.allMatches(input)) {
      if (m.start > lastEnd) {
        final plainChunk = input.substring(lastEnd, m.start);
        final absStart = globalStartOffset + outBuf.length;
        outBuf.write(plainChunk);
        if (!inherited.isEmptyStyle) {
          outSpans.add(
            inherited.copyWith(
              start: absStart,
              end: globalStartOffset + outBuf.length,
            ),
          );
        }
      }

      final token = m.group(0)!;
      if (m.group(1) != null) {
        final inner = token.substring(3, token.length - 3);
        _parseStrictInline(
          inner,
          baseOffset: baseOffset,
          outBuf: outBuf,
          outSpans: outSpans,
          inherited: inherited.copyWith(bold: true, italic: true),
          globalStartOffset: globalStartOffset,
        );
      } else if (m.group(2) != null) {
        final inner = token.substring(2, token.length - 2);
        _parseStrictInline(
          inner,
          baseOffset: baseOffset,
          outBuf: outBuf,
          outSpans: outSpans,
          inherited: inherited.copyWith(bold: true),
          globalStartOffset: globalStartOffset,
        );
      } else if (m.group(3) != null) {
        final inner = token.substring(1, token.length - 1);
        _parseStrictInline(
          inner,
          baseOffset: baseOffset,
          outBuf: outBuf,
          outSpans: outSpans,
          inherited: inherited.copyWith(italic: true),
          globalStartOffset: globalStartOffset,
        );
      } else if (m.group(4) != null) {
        final inner = token.substring(3, token.length - 3);
        _parseStrictInline(
          inner,
          baseOffset: baseOffset,
          outBuf: outBuf,
          outSpans: outSpans,
          inherited: inherited.copyWith(bold: true, italic: true),
          globalStartOffset: globalStartOffset,
        );
      } else if (m.group(5) != null) {
        final inner = token.substring(2, token.length - 2);
        _parseStrictInline(
          inner,
          baseOffset: baseOffset,
          outBuf: outBuf,
          outSpans: outSpans,
          inherited: inherited.copyWith(underline: true),
          globalStartOffset: globalStartOffset,
        );
      } else if (m.group(6) != null) {
        final inner = token.substring(1, token.length - 1);
        _parseStrictInline(
          inner,
          baseOffset: baseOffset,
          outBuf: outBuf,
          outSpans: outSpans,
          inherited: inherited.copyWith(italic: true),
          globalStartOffset: globalStartOffset,
        );
      } else if (m.group(7) != null) {
        final inner = token.substring(1, token.length - 1);
        final absStart = globalStartOffset + outBuf.length;
        outBuf.write(inner);
        outSpans.add(
          inherited.copyWith(
            start: absStart,
            end: globalStartOffset + outBuf.length,
            code: true,
          ),
        );
      } else if (m.group(8) != null) {
        final inner = token.substring(2, token.length - 2);
        _parseStrictInline(
          inner,
          baseOffset: baseOffset,
          outBuf: outBuf,
          outSpans: outSpans,
          inherited: inherited.copyWith(strikethrough: true),
          globalStartOffset: globalStartOffset,
        );
      } else if (m.group(9) != null) {
        final linkM = RegExp(r'^\[([^\]]+)\]\(([^)\s]+)\)$').firstMatch(token);
        if (linkM != null) {
          _parseStrictInline(
            linkM.group(1)!,
            baseOffset: baseOffset,
            outBuf: outBuf,
            outSpans: outSpans,
            inherited: inherited.copyWith(linkUrl: linkM.group(2)!),
            globalStartOffset: globalStartOffset,
          );
        }
      }

      lastEnd = m.end;
    }

    if (lastEnd < input.length) {
      final tail = input.substring(lastEnd);
      final absStart = globalStartOffset + outBuf.length;
      outBuf.write(tail);
      if (!inherited.isEmptyStyle) {
        outSpans.add(
          inherited.copyWith(
            start: absStart,
            end: globalStartOffset + outBuf.length,
          ),
        );
      }
    }
  }
}
