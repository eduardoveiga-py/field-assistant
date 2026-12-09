import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../official_docs/official_doc_fonts.dart';
import '../models/translation_models.dart';

/// Gerador offline-first de PDF para traduções interlineares (Português + idioma alvo
/// logo abaixo, fiel ao layout de referência) ou script limpo somente traduzido.
class TranslationPdfService {
  TranslationPdfService._();

  static Future<Uint8List> generatePdfBytes(
    TranslationDocument doc, {
    bool targetOnly = false,
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final serif = await OfficialDocFonts.loadPdfBundle('caladea');

    final pdf = pw.Document(
      title: doc.title,
      author: doc.metadata['speakerValue']?.trim().isNotEmpty == true
          ? doc.metadata['speakerValue']!.trim()
          : 'Field Assistant',
      theme: pw.ThemeData.withFont(
        base: sans.base,
        bold: sans.bold,
        italic: sans.italic,
        boldItalic: sans.boldItalic,
        fontFallback: [sans.base, sans.bold, serif.base, serif.bold],
      ),
    );

    final metaLines = <String>[];
    void addMeta(String labelKey, String valueKey) {
      final label = doc.metadata[labelKey]?.trim() ?? '';
      final val = doc.metadata[valueKey]?.trim() ?? '';
      if (label.isNotEmpty && val.isNotEmpty) {
        metaLines.add('$label: $val');
      }
    }

    addMeta('songLabel', 'songValue');
    addMeta('themeLabel', 'themeValue');
    addMeta('speakerLabel', 'speakerValue');
    addMeta('congLabel', 'congValue');

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 34, 36, 34),
        footer: (ctx) => pw.Container(
          padding: const pw.EdgeInsets.only(top: 6),
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              top: pw.BorderSide(
                color: PdfColor.fromInt(0xFFE2E8F0),
                width: 0.5,
              ),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                doc.title,
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColor.fromInt(0xFF64748B),
                ),
              ),
              pw.Text(
                'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                  color: const PdfColor.fromInt(0xFF334155),
                ),
              ),
            ],
          ),
        ),
        build: (ctx) => [
          pw.Text(
            doc.title,
            style: pw.TextStyle(
              fontSize: 18,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.black,
            ),
          ),
          if (metaLines.isNotEmpty) ...[
            pw.SizedBox(height: 6),
            for (final line in metaLines)
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 1.5),
                child: pw.Text(
                  line,
                  style: const pw.TextStyle(
                    fontSize: 10.5,
                    color: PdfColor.fromInt(0xFF1E293B),
                  ),
                ),
              ),
          ],
          pw.SizedBox(height: 12),
          for (final seg in doc.segments)
            ..._buildSegmentWidgets(seg, targetOnly: targetOnly),
        ],
      ),
    );

    return pdf.save();
  }

  static List<pw.Widget> _buildSegmentWidgets(
    TranslationSegment seg, {
    required bool targetOnly,
  }) {
    final src = seg.sourceText.trim();
    final tr = seg.translatedText.trim();

    if (seg.kind == TranslationSegmentKind.heading) {
      final headingText = targetOnly && tr.isNotEmpty ? tr : src;
      return [
        pw.SizedBox(height: 6),
        pw.Text(
          headingText,
          style: pw.TextStyle(
            fontSize: 13.5,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.black,
          ),
        ),
        if (!targetOnly && tr.isNotEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 2, bottom: 4),
            child: pw.Text(
              tr,
              style: pw.TextStyle(
                fontSize: 12,
                fontWeight: pw.FontWeight.bold,
                color: const PdfColor.fromInt(0xFF0F766E),
              ),
            ),
          ),
        pw.SizedBox(height: 6),
      ];
    }

    if (seg.kind == TranslationSegmentKind.timing) {
      return [
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 8),
          child: pw.Text(
            targetOnly && tr.isNotEmpty ? tr : src,
            style: pw.TextStyle(
              fontSize: 10.5,
              fontWeight: pw.FontWeight.bold,
              color: const PdfColor.fromInt(0xFF0F172A),
            ),
          ),
        ),
      ];
    }

    if (targetOnly) {
      if (tr.isEmpty) return const [];
      return [
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 9),
          child: pw.Text(
            tr,
            style: pw.TextStyle(
              fontSize: 11,
              fontWeight: seg.isBold
                  ? pw.FontWeight.bold
                  : pw.FontWeight.normal,
              lineSpacing: 2.2,
              color: PdfColors.black,
            ),
          ),
        ),
      ];
    }

    return [
      if (src.isNotEmpty)
        pw.Padding(
          padding: pw.EdgeInsets.only(bottom: tr.isNotEmpty ? 4 : 9),
          child: pw.Text(
            src,
            style: pw.TextStyle(
              fontSize: 10.8,
              fontWeight: seg.isBold
                  ? pw.FontWeight.bold
                  : pw.FontWeight.normal,
              lineSpacing: 2.0,
              color: PdfColors.black,
            ),
          ),
        ),
      if (tr.isNotEmpty)
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 10),
          child: pw.Text(
            tr,
            style: pw.TextStyle(
              fontSize: 10.8,
              fontWeight: seg.isBold
                  ? pw.FontWeight.bold
                  : pw.FontWeight.normal,
              lineSpacing: 2.0,
              color: const PdfColor.fromInt(0xFF0F172A),
            ),
          ),
        ),
    ];
  }
}
