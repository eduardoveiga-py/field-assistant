import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../official_docs/official_doc_fonts.dart';
import '../ticuna_unicode_helper.dart';

/// Renderizador PDF determinístico para língua Ticuna sem depender de shaping
/// OpenType GPOS (`package:pdf` não posiciona combining marks nativos sobre `ü` ou `ã`).
///
/// Converte vogais NFD para pré-compostos NFC e desenha clusters empilhados
/// sem equivalente pré-composto (`ü̃`, `Ü̃`, `ü̃́`, `Ü̃́`, `ã́`, `Ã́`) usando marca
/// vetorial nítida perfeitamente centralizada acima da letra-base.
class TicunaPdfTextRenderer {
  TicunaPdfTextRenderer._();

  static final RegExp _stackedRx = RegExp(
    'ü\u0303\u0301|Ü\u0303\u0301|ü\u0303|Ü\u0303|ã\u0301|Ã\u0301',
  );

  static bool hasStackedCluster(String text) => _stackedRx.hasMatch(text);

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
    var cursor = 0;

    for (final match in _stackedRx.allMatches(normalizedText)) {
      if (match.start > cursor) {
        spans.add(
          pw.TextSpan(
            text: normalizedText.substring(cursor, match.start),
            style: style,
          ),
        );
      }
      final cluster = match.group(0)!;
      spans.add(_buildStackedSpan(cluster, style));
      cursor = match.end;
    }

    if (cursor < normalizedText.length) {
      spans.add(
        pw.TextSpan(text: normalizedText.substring(cursor), style: style),
      );
    }
    return spans;
  }

  static pw.WidgetSpan _buildStackedSpan(String cluster, pw.TextStyle style) {
    final fontSize = style.fontSize ?? 11.0;
    final color = style.color ?? PdfColors.black;
    final isBold = style.fontWeight == pw.FontWeight.bold;
    final baseChar = cluster.substring(0, 1); // ü, Ü, ã ou Ã
    final isUpper = baseChar == 'Ü' || baseChar == 'Ã';
    final hasTildeAbove = cluster.startsWith('ü') || cluster.startsWith('Ü');
    final hasAcuteAbove = cluster.endsWith('\u0301');

    final boxWidth = fontSize * (isUpper ? 0.68 : 0.56);
    final boxHeight = fontSize * 1.24;
    final baseline = -(fontSize * 0.14);

    return pw.WidgetSpan(
      baseline: baseline,
      child: pw.SizedBox(
        width: boxWidth,
        height: boxHeight,
        child: pw.Stack(
          alignment: pw.Alignment.bottomCenter,
          children: [
            pw.Positioned(bottom: 0, child: pw.Text(baseChar, style: style)),
            pw.Positioned(
              top: isUpper ? 0.2 : fontSize * 0.08,
              left: 0,
              right: 0,
              child: pw.CustomPaint(
                size: PdfPoint(boxWidth, fontSize * 0.36),
                painter: (canvas, size) {
                  canvas
                    ..setStrokeColor(color)
                    ..setLineWidth(
                      isBold ? (fontSize * 0.085) : (fontSize * 0.068),
                    )
                    ..setLineCap(PdfLineCap.round);

                  final cx = size.x / 2;
                  if (hasTildeAbove) {
                    // Desenha til suave acima dos pontos de trema
                    final y = hasAcuteAbove ? size.y * 0.42 : size.y * 0.55;
                    final w = size.x * 0.46;
                    canvas
                      ..moveTo(cx - w / 2, y - fontSize * 0.03)
                      ..curveTo(
                        cx - w * 0.18,
                        y + fontSize * 0.08,
                        cx + w * 0.18,
                        y - fontSize * 0.08,
                        cx + w / 2,
                        y + fontSize * 0.03,
                      )
                      ..strokePath();
                  }
                  if (hasAcuteAbove) {
                    // Desenha acento agudo no topo, acima do til
                    final baseY = hasTildeAbove ? size.y * 0.66 : size.y * 0.54;
                    final h = fontSize * 0.15;
                    final dx = fontSize * 0.075;
                    canvas
                      ..moveTo(cx - dx * 0.4, baseY)
                      ..lineTo(cx + dx, baseY + h)
                      ..strokePath();
                  }
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
