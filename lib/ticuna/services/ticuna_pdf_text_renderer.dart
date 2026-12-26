import 'dart:math' as math;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../official_docs/official_doc_fonts.dart';
import '../ticuna_unicode_helper.dart';

/// Renderizador PDF determinístico para língua Ticuna sem depender de shaping
/// OpenType GPOS (`package:pdf` não posiciona combining marks nativos sobre `ü` ou `ã`).
///
/// Converte vogais NFD para pré-compostos NFC e desenha exclusivamente clusters
/// empilhados sem ponto de código pré-composto (`ü̃`, `Ü̃`, `ü̃́`, `Ü̃́`, `ã́`, `Ã́`) com métricas
/// reais extraídas diretamente do [TtfParser] da fonte ativa (`NotoSans`, `Lato`,
/// `Caladea`, etc.) garantindo baseline 100% alinhada (`0pt` de salto vertical) e
/// diacríticos nítidos centralizados acima da letra-base sem colisão.
class TicunaPdfTextRenderer {
  TicunaPdfTextRenderer._();

  static final RegExp _stackedRx = RegExp(
    'ü\u0303\u0301|Ü\u0303\u0301|ü\u0303|Ü\u0303|ã\u0301|Ã\u0301',
  );

  static final Expando<TtfParser> _parserCache = Expando<TtfParser>(
    'TicunaTtfParserCache',
  );

  static bool hasStackedCluster(String text) => _stackedRx.hasMatch(text);

  static TtfParser? _parserFor(pw.Font? font) {
    if (font is! pw.TtfFont) return null;
    final cached = _parserCache[font];
    if (cached != null) return cached;
    try {
      final parsed = TtfParser(font.data);
      _parserCache[font] = parsed;
      return parsed;
    } catch (_) {
      return null;
    }
  }

  static pw.Widget text(
    String rawText, {
    required pw.TextStyle style,
    pw.TextAlign textAlign = pw.TextAlign.left,
    int? maxLines,
    pw.TextOverflow overflow = pw.TextOverflow.visible,
  }) {
    final normalized = TicunaUnicodeHelper.toPdfPrecomposed(rawText);
    if (!hasStackedCluster(normalized)) {
      return pw.Text(
        normalized,
        style: style,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
      );
    }

    return pw.RichText(
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
      text: pw.TextSpan(
        style: style,
        children: buildInlineSpans(normalized, style: style),
      ),
    );
  }

  static pw.Widget richRuns(
    List<({String text, bool bold, bool italic, bool underline})> runs, {
    required OfficialPdfFontBundle fonts,
    required double fontSize,
    required PdfColor color,
    pw.TextAlign textAlign = pw.TextAlign.left,
    double lineSpacing = 2.0,
  }) {
    final spans = <pw.InlineSpan>[];
    for (final r in runs) {
      final runStyle = pw.TextStyle(
        font: fonts.pick(isBold: r.bold, isItalic: r.italic),
        fontSize: fontSize,
        fontWeight: r.bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        fontStyle: r.italic ? pw.FontStyle.italic : pw.FontStyle.normal,
        decoration: r.underline
            ? pw.TextDecoration.underline
            : pw.TextDecoration.none,
        color: color,
        lineSpacing: lineSpacing,
      );
      final normalized = TicunaUnicodeHelper.toPdfPrecomposed(r.text);
      spans.addAll(buildInlineSpans(normalized, style: runStyle));
    }

    return pw.RichText(
      textAlign: textAlign,
      text: pw.TextSpan(
        style: pw.TextStyle(
          font: fonts.base,
          fontSize: fontSize,
          color: color,
          lineSpacing: lineSpacing,
        ),
        children: spans,
      ),
    );
  }

  static List<pw.InlineSpan> buildInlineSpans(
    String normalizedText, {
    required pw.TextStyle style,
  }) {
    if (normalizedText.isEmpty) return const [];
    final spans = <pw.InlineSpan>[];

    // Divide em tokens de palavra vs espaços para impedir quebra de linha no meio
    // de palavras Ticuna que contêm clusters empilhados (ex: "duü̃ü̃güü̃", "nüü̃").
    final tokenRx = RegExp(r'\S+|\s+');
    for (final m in tokenRx.allMatches(normalizedText)) {
      final token = m.group(0)!;
      if (!hasStackedCluster(token)) {
        spans.add(pw.TextSpan(text: token, style: style));
        continue;
      }

      // Token inteiro = único cluster isolado
      final singleMatch = _stackedRx.firstMatch(token);
      if (singleMatch != null &&
          singleMatch.start == 0 &&
          singleMatch.end == token.length) {
        spans.add(_buildStackedSpan(token, style));
        continue;
      }

      // Palavra composta: agrupa em único WidgetSpan atômico com baseline idêntico
      spans.add(_buildAtomicClusterWordSpan(token, style));
    }
    return spans;
  }

  static ({double ascentEm, double descentEm, double totalHeadroom})
  _fontBoxMetrics(pw.Font? font, double fontSize, String word) {
    final parser = _parserFor(font);
    var ascentEm = 1.069;
    var descentEm = -0.293;
    if (parser != null && parser.unitsPerEm > 0) {
      final upem = parser.unitsPerEm.toDouble();
      ascentEm = parser.ascent / upem;
      descentEm = parser.descent / upem;
    }
    final hasAcute = word.contains('\u0301');
    final headroom = fontSize * (hasAcute ? 0.24 : 0.14);
    return (ascentEm: ascentEm, descentEm: descentEm, totalHeadroom: headroom);
  }

  static pw.WidgetSpan _buildAtomicClusterWordSpan(
    String word,
    pw.TextStyle style,
  ) {
    final fontSize = style.fontSize ?? 11.0;
    final fm = _fontBoxMetrics(style.font, fontSize, word);
    final boxHeight =
        (fm.ascentEm - fm.descentEm) * fontSize + fm.totalHeadroom;
    final spanBaseline = fm.descentEm * fontSize;
    final cleanPlainStyle = style.copyWith(
      lineSpacing: 0.0,
      decoration: pw.TextDecoration.none,
    );

    final children = <pw.Widget>[];
    var cursor = 0;
    for (final m in _stackedRx.allMatches(word)) {
      if (m.start > cursor) {
        children.add(
          pw.Container(
            height: boxHeight,
            alignment: pw.Alignment.bottomLeft,
            child: pw.Text(
              word.substring(cursor, m.start),
              style: cleanPlainStyle,
            ),
          ),
        );
      }
      children.add(
        _buildStackedCharWidget(m.group(0)!, style, forcedBoxHeight: boxHeight),
      );
      cursor = m.end;
    }
    if (cursor < word.length) {
      children.add(
        pw.Container(
          height: boxHeight,
          alignment: pw.Alignment.bottomLeft,
          child: pw.Text(word.substring(cursor), style: cleanPlainStyle),
        ),
      );
    }

    return pw.WidgetSpan(
      baseline: spanBaseline,
      child: pw.Row(
        mainAxisSize: pw.MainAxisSize.min,
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: children,
      ),
    );
  }

  static pw.WidgetSpan _buildStackedSpan(String cluster, pw.TextStyle style) {
    final fontSize = style.fontSize ?? 11.0;
    final fm = _fontBoxMetrics(style.font, fontSize, cluster);
    final boxHeight =
        (fm.ascentEm - fm.descentEm) * fontSize + fm.totalHeadroom;
    return pw.WidgetSpan(
      baseline: fm.descentEm * fontSize,
      child: _buildStackedCharWidget(
        cluster,
        style,
        forcedBoxHeight: boxHeight,
      ),
    );
  }

  static pw.Widget _buildStackedCharWidget(
    String cluster,
    pw.TextStyle style, {
    double? forcedBoxHeight,
  }) {
    final fontSize = style.fontSize ?? 11.0;
    final color = style.color ?? PdfColors.black;
    final isBold = style.fontWeight == pw.FontWeight.bold;
    final baseChar = cluster.substring(0, 1); // ü, Ü, ã ou Ã
    final isUpper = baseChar == 'Ü' || baseChar == 'Ã';
    final hasTildeAbove = cluster.startsWith('ü') || cluster.startsWith('Ü');
    final hasAcuteAbove = cluster.endsWith('\u0301');

    // Extrai métricas reais do glifo na fonte TTF ativa para alinhamento sub-pixel da baseline
    final parser = _parserFor(style.font);
    double advEm = isUpper ? 0.728 : 0.614;
    double ascentEm = 1.069;
    double descentEm = -0.293; // negativo em TTF
    double glyphTopEm = isUpper ? 0.92 : 0.74;
    double glyphLeftEm = advEm * 0.14;
    double glyphRightEm = advEm * 0.86;

    if (parser != null && parser.unitsPerEm > 0) {
      final upem = parser.unitsPerEm.toDouble();
      ascentEm = parser.ascent / upem;
      descentEm = parser.descent / upem;
      final gid = parser.charToGlyphIndexMap[baseChar.codeUnitAt(0)];
      final gm = gid != null ? parser.glyphInfoMap[gid] : null;
      if (gm != null) {
        advEm = gm.advanceWidth > 0 ? gm.advanceWidth : advEm;
        // Em TtfParser do package:pdf, gm.bottom armazena yMax/upem (topo real do glifo acima da baseline)
        if (gm.bottom > 0.35 && gm.bottom < 1.35) {
          glyphTopEm = gm.bottom;
        }
        if (gm.right > gm.left) {
          glyphLeftEm = gm.left;
          glyphRightEm = gm.right;
        }
      }
    }

    final boxWidth = advEm * fontSize + (style.letterSpacing ?? 0.0);
    final baseLineBoxHeight = (ascentEm - descentEm) * fontSize;
    final headroom =
        fontSize *
        (hasAcuteAbove && hasTildeAbove ? 0.24 : (hasTildeAbove ? 0.14 : 0.14));
    final boxHeight = forcedBoxHeight ?? (baseLineBoxHeight + headroom);
    final baseOnlyStyle = style.copyWith(
      lineSpacing: 0.0,
      letterSpacing: 0.0,
      decoration: pw.TextDecoration.none,
    );

    final centerX = ((glyphLeftEm + glyphRightEm) * 0.5) * fontSize;
    final glyphTopFromBottom = (-descentEm + glyphTopEm) * fontSize;
    final strokeW = fontSize * (isBold ? 0.072 : 0.056);

    return pw.SizedBox(
      width: boxWidth,
      height: boxHeight,
      child: pw.Stack(
        overflow: pw.Overflow.visible,
        children: [
          pw.Positioned(
            left: 0,
            bottom: 0,
            child: pw.Text(baseChar, style: baseOnlyStyle),
          ),
          pw.Positioned(
            left: 0,
            top: 0,
            right: 0,
            bottom: 0,
            child: pw.CustomPaint(
              size: PdfPoint(boxWidth, boxHeight),
              painter: (canvas, size) {
                canvas
                  ..setStrokeColor(color)
                  ..setLineWidth(strokeW)
                  ..setLineCap(PdfLineCap.round)
                  ..setLineJoin(PdfLineJoin.round);

                var currentTop = glyphTopFromBottom;
                if (hasTildeAbove) {
                  // Em PDF canvas, Y=0 fica embaixo; desenhamos o til suavemente acima da trema
                  final tildeMidY =
                      currentTop + fontSize * (isUpper ? 0.115 : 0.105);
                  final w = math.max(
                    fontSize * 0.34,
                    (glyphRightEm - glyphLeftEm) * fontSize * 0.62,
                  );
                  final amp = fontSize * 0.048;
                  canvas
                    ..moveTo(centerX - w / 2, tildeMidY - amp * 0.35)
                    ..curveTo(
                      centerX - w * 0.22,
                      tildeMidY + amp * 1.15,
                      centerX + w * 0.22,
                      tildeMidY - amp * 1.15,
                      centerX + w / 2,
                      tildeMidY + amp * 0.35,
                    )
                    ..strokePath();
                  currentTop = tildeMidY + amp + fontSize * 0.025;
                }
                if (hasAcuteAbove) {
                  final baseY = currentTop + fontSize * 0.045;
                  final h = fontSize * 0.145;
                  final dx = fontSize * 0.095;
                  canvas
                    ..moveTo(centerX - dx * 0.35, baseY)
                    ..lineTo(centerX + dx * 0.75, baseY + h)
                    ..strokePath();
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}
