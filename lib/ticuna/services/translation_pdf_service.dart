import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../official_docs/official_doc_fonts.dart';
import '../../official_docs/official_doc_models.dart';
import '../../official_docs/official_markup_parser.dart';
import '../models/translation_models.dart';
import 'ticuna_pdf_text_renderer.dart';

/// Gerador 100% offline de PDF para traduções (Esboços, Anúncios e Lembretes,
/// Cartas e Artigos), com renderização precisa dos diacríticos Ticuna,
/// estilos de Cartas & Atas e imagens/formatação inline do editor rich.
class TranslationPdfService {
  TranslationPdfService._();

  static PdfColor _hex(String hex, PdfColor fallback) {
    final cleaned = hex.trim().replaceFirst('#', '');
    if (cleaned.length != 6) return fallback;
    final v = int.tryParse(cleaned, radix: 16);
    if (v == null) return fallback;
    return PdfColor.fromInt(0xFF000000 | v);
  }

  static Future<Uint8List> generatePdfBytes(
    TranslationDocument doc, {
    bool targetOnly = false,
    OfficialHeaderProfile? headerProfile,
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('noto_sans');
    final caladea = await OfficialDocFonts.loadPdfBundle('caladea');
    final bodyFonts = await OfficialDocFonts.loadPdfBundle(doc.pdfBodyFontId);

    final styleId = doc.pdfLayoutStyleId.trim();
    final useOfficialLetterLayout =
        styleId.isNotEmpty && styleId != 'clean' && styleId != 'default';
    final letterStyle = useOfficialLetterLayout
        ? OfficialDocLayoutStyle.fromId(styleId)
        : null;

    final primary = _hex(
      headerProfile?.primaryColorHex ?? '#1D4ED8',
      PdfColor.fromInt(0xFF1D4ED8),
    );
    final accent = _hex(
      headerProfile?.accentColorHex ?? '#0F766E',
      PdfColor.fromInt(0xFF0F766E),
    );

    final pdf = pw.Document(
      title: doc.title,
      author: doc.metadata['speakerValue']?.trim().isNotEmpty == true
          ? doc.metadata['speakerValue']!.trim()
          : (headerProfile?.topSubtitle ?? 'Field Assistant'),
      theme: pw.ThemeData.withFont(
        base: bodyFonts.base,
        bold: bodyFonts.bold,
        italic: bodyFonts.italic,
        boldItalic: bodyFonts.boldItalic,
        fontFallback: [sans.base, sans.bold, caladea.base, caladea.bold],
      ),
    );

    final isAnnouncements = doc.documentType == 'anuncios';
    final announcementMode = doc.metadata['announcementMode']?.trim() ?? '';
    final margin = useOfficialLetterLayout
        ? const pw.EdgeInsets.fromLTRB(44, 38, 44, 38)
        : (isAnnouncements
              ? const pw.EdgeInsets.fromLTRB(48, 42, 48, 40)
              : const pw.EdgeInsets.fromLTRB(38, 36, 38, 36));

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: margin,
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
              TicunaPdfTextRenderer.text(
                doc.title,
                style: pw.TextStyle(
                  font: sans.base,
                  fontSize: 8,
                  color: const PdfColor.fromInt(0xFF64748B),
                ),
              ),
              pw.Text(
                'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
                style: pw.TextStyle(
                  font: sans.bold,
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                  color: const PdfColor.fromInt(0xFF334155),
                ),
              ),
            ],
          ),
        ),
        build: (ctx) {
          final widgets = <pw.Widget>[];

          // 1. Cabeçalho opcional estilo Cartas & Atas
          if (useOfficialLetterLayout) {
            widgets.add(
              _buildOfficialLetterHeader(
                doc: doc,
                style: letterStyle!,
                header: headerProfile,
                sans: sans,
                body: bodyFonts,
                primary: primary,
                accent: accent,
              ),
            );
            widgets.add(pw.SizedBox(height: 12));
          }

          // 2. Cabeçalho específico do modelo (Anúncios vs Discurso/Carta)
          if (isAnnouncements) {
            widgets.addAll(
              _buildAnnouncementsHeader(
                doc: doc,
                mode: announcementMode,
                sans: sans,
                serif: caladea,
              ),
            );
          } else {
            widgets.addAll(
              _buildStandardTitleAndMeta(
                doc: doc,
                fonts: bodyFonts,
                sans: sans,
                useOfficialStyle: useOfficialLetterLayout,
                primary: primary,
              ),
            );
          }

          widgets.add(pw.SizedBox(height: 10));

          // 3. Segmentos com formatação rich, diacríticos Ticuna perfeitos e imagens
          for (final seg in doc.segments) {
            widgets.addAll(
              _buildSegmentWidgets(
                seg,
                fonts:
                    isAnnouncements && announcementMode == 'official_numbered'
                    ? caladea
                    : bodyFonts,
                sans: sans,
                targetOnly: targetOnly,
                isAnnouncements: isAnnouncements,
                announcementMode: announcementMode,
                justifyBody:
                    (isAnnouncements &&
                        announcementMode == 'official_numbered') ||
                    (letterStyle?.defaultJustify ?? false),
              ),
            );
          }

          return widgets;
        },
      ),
    );

    return pdf.save();
  }

  static pw.Widget _buildOfficialLetterHeader({
    required TranslationDocument doc,
    required OfficialDocLayoutStyle style,
    required OfficialHeaderProfile? header,
    required OfficialPdfFontBundle sans,
    required OfficialPdfFontBundle body,
    required PdfColor primary,
    required PdfColor accent,
  }) {
    final topTitle = header?.mainTitle.trim().isNotEmpty == true
        ? header!.mainTitle
        : doc.metadata['congValue']?.trim().isNotEmpty == true
        ? doc.metadata['congValue']!
        : 'Congregação';
    final topSub = header?.topSubtitle.trim() ?? '';
    final addr = [
      if (header?.addressLine1.trim().isNotEmpty == true)
        header!.addressLine1.trim(),
      if (header?.addressLine2.trim().isNotEmpty == true)
        header!.addressLine2.trim(),
    ].join(' · ');

    return pw.Container(
      padding: const pw.EdgeInsets.only(bottom: 8),
      decoration: pw.BoxDecoration(
        border: pw.Border(
          bottom: pw.BorderSide(color: primary, width: 1.5),
          left: style == OfficialDocLayoutStyle.editorialModern
              ? pw.BorderSide(color: accent, width: 3.5)
              : pw.BorderSide.none,
        ),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          pw.Expanded(
            child: pw.Padding(
              padding: style == OfficialDocLayoutStyle.editorialModern
                  ? const pw.EdgeInsets.only(left: 10)
                  : pw.EdgeInsets.zero,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  TicunaPdfTextRenderer.text(
                    topTitle.toUpperCase(),
                    style: pw.TextStyle(
                      font: sans.bold,
                      fontSize: 11.5,
                      fontWeight: pw.FontWeight.bold,
                      color: primary,
                    ),
                  ),
                  if (topSub.isNotEmpty)
                    TicunaPdfTextRenderer.text(
                      topSub,
                      style: pw.TextStyle(
                        font: sans.base,
                        fontSize: 8.8,
                        color: const PdfColor.fromInt(0xFF475569),
                      ),
                    ),
                  if (addr.isNotEmpty)
                    TicunaPdfTextRenderer.text(
                      addr,
                      style: pw.TextStyle(
                        font: sans.base,
                        fontSize: 8.0,
                        color: const PdfColor.fromInt(0xFF64748B),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (header?.label.trim().isNotEmpty == true)
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 3,
              ),
              decoration: pw.BoxDecoration(
                color: primary,
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Text(
                header!.label,
                style: pw.TextStyle(
                  font: sans.bold,
                  fontSize: 8.5,
                  color: PdfColors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }

  static List<pw.Widget> _buildAnnouncementsHeader({
    required TranslationDocument doc,
    required String mode,
    required OfficialPdfFontBundle sans,
    required OfficialPdfFontBundle serif,
  }) {
    final monthSubtitle = doc.metadata['themeValue']?.trim() ?? '';
    final sectionBanner = doc.metadata['sectionValue']?.trim() ?? '';
    final langLine = doc.metadata['congValue']?.trim() ?? '';

    if (mode == 'official_numbered') {
      return [
        pw.Center(
          child: pw.Column(
            children: [
              TicunaPdfTextRenderer.text(
                doc.title,
                style: pw.TextStyle(
                  font: sans.bold,
                  fontSize: 16.5,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.black,
                ),
              ),
              if (monthSubtitle.isNotEmpty) ...[
                pw.SizedBox(height: 2),
                TicunaPdfTextRenderer.text(
                  monthSubtitle,
                  style: pw.TextStyle(
                    font: sans.base,
                    fontSize: 10.5,
                    color: const PdfColor.fromInt(0xFF1E293B),
                  ),
                ),
              ],
            ],
          ),
        ),
        pw.SizedBox(height: 14),
        if (sectionBanner.isNotEmpty) ...[
          TicunaPdfTextRenderer.text(
            sectionBanner,
            style: pw.TextStyle(
              font: sans.bold,
              fontSize: 10.5,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.black,
            ),
          ),
          pw.SizedBox(height: 4),
        ],
      ];
    }

    // Estilo da imagem 1: Anúncios/Unagüũ bilíngue com Natücumü: Ticuna
    return [
      TicunaPdfTextRenderer.text(
        doc.title,
        style: pw.TextStyle(
          font: sans.bold,
          fontSize: 18,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.black,
        ),
      ),
      if (langLine.isNotEmpty) ...[
        pw.SizedBox(height: 3),
        TicunaPdfTextRenderer.text(
          '${doc.metadata['congLabel'] ?? 'Natücumü'}: $langLine',
          style: pw.TextStyle(
            font: sans.base,
            fontSize: 10.2,
            color: const PdfColor.fromInt(0xFF475569),
          ),
        ),
      ],
    ];
  }

  static List<pw.Widget> _buildStandardTitleAndMeta({
    required TranslationDocument doc,
    required OfficialPdfFontBundle fonts,
    required OfficialPdfFontBundle sans,
    required bool useOfficialStyle,
    required PdfColor primary,
  }) {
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

    return [
      TicunaPdfTextRenderer.text(
        doc.title,
        style: pw.TextStyle(
          font: sans.bold,
          fontSize: 17.5,
          fontWeight: pw.FontWeight.bold,
          color: useOfficialStyle ? primary : PdfColors.black,
        ),
      ),
      if (metaLines.isNotEmpty) ...[
        pw.SizedBox(height: 6),
        pw.Container(
          padding: useOfficialStyle
              ? const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 7)
              : pw.EdgeInsets.zero,
          decoration: useOfficialStyle
              ? pw.BoxDecoration(
                  color: const PdfColor.fromInt(0xFFF8FAFC),
                  borderRadius: pw.BorderRadius.circular(5),
                  border: pw.Border.all(
                    color: const PdfColor.fromInt(0xFFE2E8F0),
                    width: 0.6,
                  ),
                )
              : null,
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              for (final line in metaLines)
                pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 1.5),
                  child: TicunaPdfTextRenderer.text(
                    line,
                    style: pw.TextStyle(
                      font: sans.base,
                      fontSize: 10.2,
                      color: const PdfColor.fromInt(0xFF1E293B),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ];
  }

  static List<({String text, bool bold, bool italic, bool underline})>
  _runsFromMarkup(String text, {bool forceBold = false}) {
    final cleaned = text
        .replaceAllMapped(
          RegExp(r'\[([^\]]+)\]\((?:app://ref/|https?://)[^)\s]+\)'),
          (m) => m.group(1) ?? '',
        )
        .replaceAllMapped(RegExp(r'\[\[([^\]]+)\]\]'), (m) => m.group(1) ?? '')
        .replaceAll(RegExp(r'</?mark(?:\s+[^>]*)?>', caseSensitive: false), '')
        .replaceAll(RegExp(r'</?p(?:\s+[^>]*)?>', caseSensitive: false), '')
        .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '');
    final parsed = OfficialMarkupParser.parseInlineRuns(
      cleaned,
      bold: forceBold,
    );
    return [
      for (final r in parsed)
        (
          text: r.text,
          bold: r.bold || forceBold,
          italic: r.italic,
          underline: r.underline,
        ),
    ];
  }

  static List<pw.Widget> _buildSegmentWidgets(
    TranslationSegment seg, {
    required OfficialPdfFontBundle fonts,
    required OfficialPdfFontBundle sans,
    required bool targetOnly,
    required bool isAnnouncements,
    required String announcementMode,
    required bool justifyBody,
  }) {
    final src = seg.sourceText.trim();
    final tr = seg.translatedText.trim();

    pw.Widget? imageWidget;
    if (seg.hasImage) {
      try {
        final bytes = base64Decode(seg.imageBase64!);
        imageWidget = pw.Padding(
          padding: const pw.EdgeInsets.only(top: 4, bottom: 8),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.ConstrainedBox(
                constraints: const pw.BoxConstraints(
                  maxWidth: 380,
                  maxHeight: 220,
                ),
                child: pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.contain),
              ),
              if (seg.imageCaption?.trim().isNotEmpty == true) ...[
                pw.SizedBox(height: 2),
                TicunaPdfTextRenderer.text(
                  seg.imageCaption!.trim(),
                  style: pw.TextStyle(
                    font: sans.italic,
                    fontSize: 8.5,
                    color: const PdfColor.fromInt(0xFF64748B),
                  ),
                ),
              ],
            ],
          ),
        );
      } catch (_) {}
    }

    if (seg.kind == TranslationSegmentKind.heading) {
      final headingText = targetOnly && tr.isNotEmpty ? tr : src;
      return [
        pw.SizedBox(height: 6),
        TicunaPdfTextRenderer.richRuns(
          _runsFromMarkup(headingText, forceBold: true),
          fonts: sans,
          fontSize: 13.0,
          color: PdfColors.black,
        ),
        if (!targetOnly && tr.isNotEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 2, bottom: 4),
            child: TicunaPdfTextRenderer.richRuns(
              _runsFromMarkup(tr, forceBold: true),
              fonts: sans,
              fontSize: 11.8,
              color: const PdfColor.fromInt(0xFF0F766E),
            ),
          ),
        ?imageWidget,
        pw.SizedBox(height: 5),
      ];
    }

    if (seg.kind == TranslationSegmentKind.timing) {
      return [
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 7),
          child: TicunaPdfTextRenderer.text(
            targetOnly && tr.isNotEmpty ? tr : src,
            style: pw.TextStyle(
              font: sans.bold,
              fontSize: 10.5,
              fontWeight: pw.FontWeight.bold,
              color: const PdfColor.fromInt(0xFF0F172A),
            ),
          ),
        ),
        ?imageWidget,
      ];
    }

    final prefix = (isAnnouncements && announcementMode != 'official_numbered')
        ? '- '
        : '';

    if (targetOnly) {
      if (tr.isEmpty && imageWidget == null) return const [];
      return [
        if (tr.isNotEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 9),
            child: TicunaPdfTextRenderer.richRuns(
              _runsFromMarkup('$prefix$tr', forceBold: seg.isBold),
              fonts: fonts,
              fontSize: 10.6,
              color: PdfColors.black,
              textAlign: justifyBody ? pw.TextAlign.justify : pw.TextAlign.left,
              lineSpacing: 2.1,
            ),
          ),
        ?imageWidget,
      ];
    }

    return [
      if (src.isNotEmpty)
        pw.Padding(
          padding: pw.EdgeInsets.only(bottom: tr.isNotEmpty ? 4 : 9),
          child: TicunaPdfTextRenderer.richRuns(
            _runsFromMarkup('$prefix$src', forceBold: seg.isBold),
            fonts: fonts,
            fontSize: 10.6,
            color: PdfColors.black,
            textAlign: justifyBody ? pw.TextAlign.justify : pw.TextAlign.left,
            lineSpacing: 1.9,
          ),
        ),
      if (tr.isNotEmpty)
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 10),
          child: TicunaPdfTextRenderer.richRuns(
            _runsFromMarkup('$prefix$tr', forceBold: seg.isBold),
            fonts: fonts,
            fontSize: 10.6,
            color: const PdfColor.fromInt(0xFF0F172A),
            textAlign: justifyBody ? pw.TextAlign.justify : pw.TextAlign.left,
            lineSpacing: 1.9,
          ),
        ),
      ?imageWidget,
    ];
  }
}
