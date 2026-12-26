import 'package:flutter/material.dart';

import '../../knowledge/inline_image_config.dart';
import 'app_inline_image_view.dart';
import 'highlight_text_helper.dart';
import 'markdown_preview_text.dart';

/// Renderiza uma imagem alinhada (`left` / `right` / `center` / `block`) fazendo
/// o texto ao redor adaptar-se automaticamente à largura e altura da imagem,
/// continuando em largura total logo abaixo dela quando o texto é mais longo.
class WrappedImageTextBlock extends StatelessWidget {
  final String src;
  final String alt;
  final InlineImageConfig config;
  final String adjacentMarkdown;
  final TextStyle? style;
  final bool allowHighlights;
  final ValueChanged<String>? onLinkTap;
  final Future<void> Function(String updatedAdjacent)? onContentUpdated;

  const WrappedImageTextBlock({
    super.key,
    required this.src,
    required this.alt,
    required this.config,
    required this.adjacentMarkdown,
    this.style,
    this.allowHighlights = false,
    this.onLinkTap,
    this.onContentUpdated,
  });

  static int computeRawSplitIndex({
    required String rawMarkdown,
    required TextStyle baseStyle,
    required double narrowColumnWidth,
    required double floatHeight,
    required bool isDark,
  }) {
    if (rawMarkdown.trim().isEmpty) return 0;
    final mapped = HighlightTextHelper.buildMappedSpans(
      rawMarkdown,
      baseStyle,
      isDark: isDark,
    );
    if (mapped.plainDisplayText.isEmpty) return rawMarkdown.length;

    final painter = TextPainter(
      text: TextSpan(children: mapped.spans, style: baseStyle),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: narrowColumnWidth);

    final lines = painter.computeLineMetrics();
    if (lines.isEmpty) {
      painter.dispose();
      return rawMarkdown.length;
    }

    var cumulativeH = 0.0;
    var splitLineIdx = -1;
    for (var i = 0; i < lines.length; i++) {
      cumulativeH += lines[i].height;
      if (cumulativeH >= floatHeight) {
        splitLineIdx = i;
        break;
      }
    }

    if (splitLineIdx == -1 || splitLineIdx >= lines.length - 1) {
      painter.dispose();
      return rawMarkdown.length;
    }

    final line = lines[splitLineIdx];
    final pos = painter.getPositionForOffset(
      Offset(narrowColumnWidth, line.baseline),
    );
    painter.dispose();

    final displayIdx = pos.offset.clamp(0, mapped.displayToRawEnd.length);
    if (displayIdx >= mapped.displayToRawEnd.length) {
      return rawMarkdown.length;
    }
    var rawSplit = displayIdx > 0
        ? mapped.displayToRawEnd[displayIdx - 1]
        : mapped.displayToRawStart.first;

    // Avança/recua para limite seguro de palavra ou quebra sem fatiar tokens Markdown/HTML
    while (rawSplit < rawMarkdown.length &&
        rawSplit > 0 &&
        !RegExp(r'\s').hasMatch(rawMarkdown[rawSplit - 1]) &&
        !RegExp(r'\s').hasMatch(rawMarkdown[rawSplit])) {
      final prevSpace = rawMarkdown.lastIndexOf(RegExp(r'\s'), rawSplit);
      if (prevSpace > 0) {
        rawSplit = prevSpace + 1;
      }
      break;
    }
    return rawSplit.clamp(0, rawMarkdown.length);
  }

  Widget _buildMarkdownSegment(String markdownSlice) {
    return MarkdownPreviewText(
      text: markdownSlice,
      overflow: TextOverflow.clip,
      selectable: true,
      allowHighlights: allowHighlights,
      onContentUpdated: onContentUpdated == null
          ? null
          : (updatedSlice) async {
              final nextFull = adjacentMarkdown.replaceFirst(
                markdownSlice,
                updatedSlice,
              );
              await onContentUpdated?.call(nextFull);
            },
      onLinkTap: onLinkTap,
      style: style,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final defaultStyle = DefaultTextStyle.of(context).style;
    final effectiveStyle = style != null
        ? defaultStyle.merge(style)
        : defaultStyle;

    final imageCard = AppInlineImageView(
      src: src,
      alt: alt,
      config: config,
      maxHeight: 260,
    );

    // Sem texto adjacente ou em modo bloco/centralizado
    if (adjacentMarkdown.trim().isEmpty ||
        (config.wrapMode != InlineImageWrapMode.left &&
            config.wrapMode != InlineImageWrapMode.right)) {
      final imgWidget = config.wrapMode == InlineImageWrapMode.center
          ? Center(child: imageCard)
          : Align(alignment: Alignment.centerLeft, child: imageCard);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          imgWidget,
          if (adjacentMarkdown.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            _buildMarkdownSegment(adjacentMarkdown),
          ],
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 560.0;
        final desiredW = config.width ?? 210.0;
        final floatW = desiredW.clamp(100.0, totalW * 0.48);
        const gap = 14.0;
        final narrowW = (totalW - floatW - gap).clamp(110.0, totalW);

        final cropRatio = config.hasCrop
            ? ((config.cropRect!.height) / (config.cropRect!.width)).clamp(
                0.4,
                1.8,
              )
            : 0.72;
        final estImgH =
            (floatW * 0.72 * cropRatio).clamp(88.0, 260.0) +
            (alt.trim().isNotEmpty ? 28.0 : 0.0);

        final splitIdx = computeRawSplitIndex(
          rawMarkdown: adjacentMarkdown,
          baseStyle: effectiveStyle,
          narrowColumnWidth: narrowW,
          floatHeight: estImgH + 6,
          isDark: isDark,
        );

        final topSlice = adjacentMarkdown.substring(0, splitIdx).trimRight();
        final bottomSlice = adjacentMarkdown.substring(splitIdx).trimLeft();

        final floatBox = SizedBox(
          width: floatW,
          child: AppInlineImageView(
            src: src,
            alt: alt,
            config: config.copyWith(width: floatW),
            maxHeight: 260,
          ),
        );

        final besideText = Expanded(
          child: topSlice.trim().isEmpty
              ? const SizedBox.shrink()
              : _buildMarkdownSegment(topSlice),
        );

        final rowChildren = config.wrapMode == InlineImageWrapMode.right
            ? <Widget>[besideText, const SizedBox(width: gap), floatBox]
            : <Widget>[floatBox, const SizedBox(width: gap), besideText];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: rowChildren,
            ),
            if (bottomSlice.isNotEmpty) ...[
              const SizedBox(height: 6),
              _buildMarkdownSegment(bottomSlice),
            ],
          ],
        );
      },
    );
  }
}
