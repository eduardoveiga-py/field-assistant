import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../official_docs/official_doc_fonts.dart';
import 'hourglass_models.dart';
import 'hourglass_publication_covers.dart';
import 'hourglass_publications.dart';

/// Gerador oficial de PDFs do módulo Publicações:
/// - Folha S-28 (`MOVIMENTO MENSAL DE PUBLICAÇÕES`) fiel ao layout do JW Hub,
///   com seleção retroativa de mês, médias de 6 meses correntes, miniatura
///   opcional das capas e omissão do aviso de relatórios faltando;
/// - Relatório de Inventário (`Revisão e envio`) fiel ao layout por categorias.
class HourglassS28PdfService {
  HourglassS28PdfService._();

  static const PdfColor _jwHubOrange = PdfColor.fromInt(0xFFE36600);
  static const PdfColor _bannerBg = PdfColor.fromInt(0xFFECECEC);
  static const PdfColor _inkDark = PdfColor.fromInt(0xFF222222);
  static const PdfColor _inkMuted = PdfColor.fromInt(0xFF333333);
  static const PdfColor _tableOuter = PdfColor.fromInt(0xFFD6D8DC);
  static const PdfColor _tableInner = PdfColor.fromInt(0xFFE5E7EB);
  static const PdfColor _hubBlue = PdfColor.fromInt(0xFF326799);
  static const PdfColor _invCardBg = PdfColor.fromInt(0xFFF8F9FB);
  static const PdfColor _invRowAlt = PdfColor.fromInt(0xFFF1F3F6);

  static bool isValidRasterImage(Uint8List? bytes) {
    if (bytes == null || bytes.length < 24) return false;
    // PNG: 89 50 4E 47 0D 0A 1A 0A + IEND
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      for (var i = bytes.length - 8; i >= 8 && i >= bytes.length - 64; i--) {
        if (bytes[i] == 0x49 &&
            bytes[i + 1] == 0x45 &&
            bytes[i + 2] == 0x4E &&
            bytes[i + 3] == 0x44) {
          return true;
        }
      }
      return false;
    }
    // JPEG: FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return bytes.length >= 32;
    }
    return false;
  }

  static String _formatCongregationHeader(HourglassWorkspace ws) {
    final name = ws.congregation.name.trim().isNotEmpty
        ? ws.congregation.name.trim()
        : 'Congregação Local';
    final num = ws.congregation.number;
    if (num > 0 && !name.contains('($num)')) {
      return '$name ($num)';
    }
    return name;
  }

  static String _formatTimestamp(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final y = dt.year.toString();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$d/$m/$y, $hh:$mm';
  }

  static String _detectLanguageLabel(
    HourglassWorkspace ws,
    HourglassPublicationsState state,
    String? override,
  ) {
    if (override != null && override.trim().isNotEmpty) {
      return override.trim();
    }
    final name = ws.congregation.name.toLowerCase();
    if (name.contains('ticuna')) return 'Ticuna';
    for (final item in state.items) {
      if (!item.isOutros && item.language.trim().isNotEmpty) {
        return item.language.trim();
      }
    }
    return 'Português';
  }

  static pw.Widget _buildJwHubBanner({
    required OfficialPdfFontBundle fonts,
    Uint8List? logoBytes,
  }) {
    final hasLogoImage = isValidRasterImage(logoBytes);
    return pw.Container(
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          bottom: pw.BorderSide(color: _tableOuter, width: 0.7),
        ),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Container(
            width: 40,
            height: 40,
            color: _jwHubOrange,
            alignment: pw.Alignment.center,
            child: hasLogoImage
                ? pw.Image(
                    pw.MemoryImage(logoBytes!),
                    width: 40,
                    height: 40,
                    fit: pw.BoxFit.cover,
                  )
                : pw.Column(
                    mainAxisSize: pw.MainAxisSize.min,
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      pw.Text(
                        'JW',
                        style: pw.TextStyle(
                          font: fonts.base,
                          fontSize: 13.5,
                          color: PdfColors.white,
                          letterSpacing: 0.35,
                          height: 0.95,
                        ),
                      ),
                      pw.SizedBox(height: 1.5),
                      pw.Text(
                        'HUB',
                        style: pw.TextStyle(
                          font: fonts.base,
                          fontSize: 9.4,
                          color: PdfColors.white,
                          letterSpacing: 0.55,
                          height: 0.95,
                        ),
                      ),
                    ],
                  ),
          ),
          pw.Expanded(
            child: pw.Container(
              height: 40,
              color: _bannerBg,
              padding: const pw.EdgeInsets.symmetric(horizontal: 14),
              alignment: pw.Alignment.centerLeft,
              child: pw.Text(
                'Publicações da congregação',
                style: pw.TextStyle(
                  font: fonts.base,
                  fontSize: 11.8,
                  color: _inkDark,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Gera o PDF oficial S-28 (`MOVIMENTO MENSAL DE PUBLICAÇÕES`) com layout,
  /// cabeçalho, rodapé, fontes, banner JW HUB e médias móveis de 6 meses.
  static Future<Uint8List> generateS28PdfBytes(
    HourglassWorkspace ws, {
    required String monthKey,
    bool includeThumbnails = true,
    String? languageLabel,
    DateTime? issuedAt,
  }) async {
    final fonts = await OfficialDocFonts.loadPdfBundle('lato');
    final pubState = ws.publications;
    final customLogo = pubState.thumbnailBytesFor(
      HourglassPublicationCovers.jwHubLogoKey,
    );
    final logoBytes = isValidRasterImage(customLogo)
        ? customLogo
        : await HourglassPublicationCovers.loadDefaultJwHubLogoBytes();
    final storedDefaultBook = pubState.thumbnailBytesFor(
      HourglassPublicationCovers.defaultBookIconKey,
    );
    final defaultBookBytes = isValidRasterImage(storedDefaultBook)
        ? storedDefaultBook
        : await HourglassPublicationCovers.loadDefaultBookIconBytes();
    final s28 = pubState.buildS28Summary(monthKey);
    final now = issuedAt ?? DateTime.now();
    final lang = _detectLanguageLabel(ws, pubState, languageLabel);
    final monthPt = HourglassPublicationsState.formatMonthPt(monthKey);
    final congHeader = _formatCongregationHeader(ws);

    final doc = pw.Document(
      theme: pw.ThemeData.withFont(
        base: fonts.base,
        bold: fonts.bold,
        italic: fonts.italic,
        boldItalic: fonts.boldItalic,
      ),
    );

    final tableRows = <pw.TableRow>[
      pw.TableRow(
        repeat: true,
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(color: _tableOuter, width: 0.7),
          ),
        ),
        children: [
          pw.Padding(
            padding: const pw.EdgeInsets.fromLTRB(8, 7, 8, 7),
            child: pw.Text(
              'Item',
              style: pw.TextStyle(
                font: fonts.bold,
                fontSize: 9.2,
                color: _inkDark,
              ),
            ),
          ),
          pw.Padding(
            padding: const pw.EdgeInsets.fromLTRB(8, 7, 8, 7),
            child: pw.Text(
              'Estoque atual',
              style: pw.TextStyle(
                font: fonts.bold,
                fontSize: 9.2,
                color: _inkDark,
              ),
            ),
          ),
          pw.Padding(
            padding: const pw.EdgeInsets.fromLTRB(8, 7, 8, 7),
            child: pw.Text(
              'Movimento mensal médio',
              style: pw.TextStyle(
                font: fonts.bold,
                fontSize: 9.2,
                color: _inkDark,
              ),
            ),
          ),
        ],
      ),
    ];

    for (final group in s28.groupedRows) {
      // Linha de cabeçalho da categoria
      tableRows.add(
        pw.TableRow(
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.fromLTRB(8, 7, 8, 7),
              child: pw.Text(
                group.category.name,
                style: pw.TextStyle(
                  font: fonts.bold,
                  fontSize: 9.2,
                  color: _inkDark,
                ),
              ),
            ),
            pw.SizedBox(),
            pw.SizedBox(),
          ],
        ),
      );

      final hasAnyThumb =
          includeThumbnails &&
          (isValidRasterImage(defaultBookBytes) ||
              group.rows.any(
                (r) =>
                    isValidRasterImage(pubState.thumbnailBytesFor(r.item.id)),
              ));

      for (final row in group.rows) {
        final rawThumb = includeThumbnails
            ? pubState.thumbnailBytesFor(row.item.id)
            : null;
        final thumbBytes = includeThumbnails
            ? (isValidRasterImage(rawThumb) ? rawThumb : defaultBookBytes)
            : null;
        final hasThumb = isValidRasterImage(thumbBytes);

        tableRows.add(
          pw.TableRow(
            children: [
              pw.Padding(
                padding: const pw.EdgeInsets.fromLTRB(8, 5.5, 8, 5.5),
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    if (hasThumb) ...[
                      pw.Container(
                        width: 18,
                        height: 18,
                        decoration: pw.BoxDecoration(
                          borderRadius: pw.BorderRadius.circular(2),
                          border: pw.Border.all(color: _tableOuter, width: 0.4),
                        ),
                        child: pw.ClipRRect(
                          horizontalRadius: 2,
                          verticalRadius: 2,
                          child: pw.Image(
                            pw.MemoryImage(thumbBytes!),
                            fit: pw.BoxFit.cover,
                          ),
                        ),
                      ),
                      pw.SizedBox(width: 7),
                    ] else if (hasAnyThumb) ...[
                      pw.SizedBox(width: 25),
                    ],
                    pw.Expanded(
                      child: pw.Text(
                        row.item.s28DisplayLabel,
                        style: pw.TextStyle(
                          font: fonts.base,
                          fontSize: 9.0,
                          color: _inkDark,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.fromLTRB(8, 5.5, 8, 5.5),
                child: pw.Text(
                  '${row.closingStock}',
                  style: pw.TextStyle(
                    font: fonts.base,
                    fontSize: 9.0,
                    color: _inkDark,
                  ),
                ),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.fromLTRB(8, 5.5, 8, 5.5),
                child: pw.Text(
                  row.monthsActiveIn6m > 0 ? row.formattedAvg6m : '',
                  style: pw.TextStyle(
                    font: fonts.base,
                    fontSize: 9.0,
                    color: _inkDark,
                  ),
                ),
              ),
            ],
          ),
        );
      }
    }

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(28, 22, 28, 28),
        header: (ctx) => pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 8),
          child: pw.Row(
            children: [
              pw.Text(
                _formatTimestamp(now),
                style: pw.TextStyle(
                  font: fonts.base,
                  fontSize: 7.2,
                  color: _inkDark,
                ),
              ),
              pw.Expanded(
                child: pw.Center(
                  child: pw.Text(
                    'Movimento mensal :: Publicações da congregação :: JW Hub',
                    style: pw.TextStyle(
                      font: fonts.base,
                      fontSize: 7.2,
                      color: _inkDark,
                    ),
                  ),
                ),
              ),
              pw.SizedBox(width: 48),
            ],
          ),
        ),
        footer: (ctx) => pw.Padding(
          padding: const pw.EdgeInsets.only(top: 10),
          child: pw.Row(
            children: [
              pw.Expanded(
                child: pw.Text(
                  'https://hub.jw.org/congregation-literature/pt/inventory-movements/$monthKey',
                  style: pw.TextStyle(
                    font: fonts.base,
                    fontSize: 6.8,
                    color: _inkMuted,
                  ),
                ),
              ),
              pw.Text(
                '${ctx.pageNumber}/${ctx.pagesCount}',
                style: pw.TextStyle(
                  font: fonts.base,
                  fontSize: 7.2,
                  color: _inkDark,
                ),
              ),
            ],
          ),
        ),
        build: (ctx) => [
          _buildJwHubBanner(fonts: fonts, logoBytes: logoBytes),
          pw.SizedBox(height: 14),
          pw.Center(
            child: pw.Text(
              'MOVIMENTO MENSAL DE PUBLICAÇÕES',
              style: pw.TextStyle(
                font: fonts.bold,
                fontSize: 12.2,
                color: _inkDark,
              ),
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      congHeader,
                      style: pw.TextStyle(
                        font: fonts.bold,
                        fontSize: 9.2,
                        color: _inkDark,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      'Relatórios recentes enviados: ${s28.recentSubmittedCount} de 6',
                      style: pw.TextStyle(
                        font: fonts.base,
                        fontSize: 9.2,
                        color: _inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              pw.Text(
                '$monthPt | $lang',
                style: pw.TextStyle(
                  font: fonts.bold,
                  fontSize: 9.2,
                  color: _inkDark,
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 12),
          pw.Table(
            defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
            border: const pw.TableBorder(
              top: pw.BorderSide(color: _tableOuter, width: 0.7),
              bottom: pw.BorderSide(color: _tableOuter, width: 0.7),
              left: pw.BorderSide(color: _tableOuter, width: 0.7),
              right: pw.BorderSide(color: _tableOuter, width: 0.7),
              horizontalInside: pw.BorderSide(color: _tableInner, width: 0.5),
              verticalInside: pw.BorderSide.none,
            ),
            columnWidths: const {
              0: pw.FlexColumnWidth(4.8),
              1: pw.FlexColumnWidth(1.6),
              2: pw.FlexColumnWidth(2.4),
            },
            children: tableRows,
          ),
        ],
      ),
    );

    return doc.save();
  }

  /// Gera o PDF de Revisão do Relatório de Inventário no formato visual do JW Hub.
  static Future<Uint8List> generateInventoryReviewPdfBytes(
    HourglassWorkspace ws, {
    required String monthKey,
    bool includeThumbnails = true,
    String? languageLabel,
    DateTime? issuedAt,
  }) async {
    final fonts = await OfficialDocFonts.loadPdfBundle('lato');
    final pubState = ws.publications;
    final customLogo = pubState.thumbnailBytesFor(
      HourglassPublicationCovers.jwHubLogoKey,
    );
    final logoBytes = isValidRasterImage(customLogo)
        ? customLogo
        : await HourglassPublicationCovers.loadDefaultJwHubLogoBytes();
    final storedDefaultBook = pubState.thumbnailBytesFor(
      HourglassPublicationCovers.defaultBookIconKey,
    );
    final defaultBookBytes = isValidRasterImage(storedDefaultBook)
        ? storedDefaultBook
        : await HourglassPublicationCovers.loadDefaultBookIconBytes();
    final grouped = pubState.buildInventoryGrouped(monthKey);
    final monthReport = pubState.monthReportFor(monthKey);
    final now = issuedAt ?? DateTime.now();
    final lang = _detectLanguageLabel(ws, pubState, languageLabel);
    final monthPtUpper =
        '${HourglassPublicationsState.formatMonthPt(monthKey).toUpperCase()} | ${lang.toUpperCase()}';

    final doc = pw.Document(
      theme: pw.ThemeData.withFont(
        base: fonts.base,
        bold: fonts.bold,
        italic: fonts.italic,
        boldItalic: fonts.boldItalic,
      ),
    );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(28, 22, 28, 28),
        header: (ctx) => pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 8),
          child: pw.Row(
            children: [
              pw.Text(
                _formatTimestamp(now),
                style: pw.TextStyle(
                  font: fonts.base,
                  fontSize: 7.2,
                  color: _inkDark,
                ),
              ),
              pw.Expanded(
                child: pw.Center(
                  child: pw.Text(
                    'Relatórios de inventário :: Publicações da congregação :: JW Hub',
                    style: pw.TextStyle(
                      font: fonts.base,
                      fontSize: 7.2,
                      color: _inkDark,
                    ),
                  ),
                ),
              ),
              pw.SizedBox(width: 48),
            ],
          ),
        ),
        footer: (ctx) => pw.Padding(
          padding: const pw.EdgeInsets.only(top: 10),
          child: pw.Row(
            children: [
              pw.Expanded(
                child: pw.Text(
                  'https://hub.jw.org/congregation-literature/pt/inventory-reports/$monthKey',
                  style: pw.TextStyle(
                    font: fonts.base,
                    fontSize: 6.8,
                    color: _inkMuted,
                  ),
                ),
              ),
              pw.Text(
                '${ctx.pageNumber}/${ctx.pagesCount}',
                style: pw.TextStyle(
                  font: fonts.base,
                  fontSize: 7.2,
                  color: _inkDark,
                ),
              ),
            ],
          ),
        ),
        build: (ctx) => [
          _buildJwHubBanner(fonts: fonts, logoBytes: logoBytes),
          pw.SizedBox(height: 12),
          pw.Text(
            monthPtUpper,
            style: pw.TextStyle(
              font: fonts.base,
              fontSize: 9.2,
              color: _inkMuted,
            ),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            'Revisão e envio',
            style: pw.TextStyle(
              font: fonts.base,
              fontSize: 16,
              color: _inkDark,
            ),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'Verifique se as quantidades a seguir estão corretas e, se estiverem, envie-as.',
            style: pw.TextStyle(
              font: fonts.base,
              fontSize: 9.0,
              color: _inkDark,
            ),
          ),
          if (monthReport != null &&
              (monthReport.studyWatchtowerRequested > 0 ||
                  monthReport.workbookRequested > 0)) ...[
            pw.SizedBox(height: 8),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 6,
              ),
              decoration: pw.BoxDecoration(
                color: _invCardBg,
                borderRadius: pw.BorderRadius.circular(4),
                border: pw.Border.all(color: _tableOuter, width: 0.6),
              ),
              child: pw.Text(
                'Pedidos mensais informados — A Sentinela (estudo): ${monthReport.studyWatchtowerRequested} un.  |  Apostila Vida e Ministério: ${monthReport.workbookRequested} un.',
                style: pw.TextStyle(
                  font: fonts.bold,
                  fontSize: 8.6,
                  color: _inkDark,
                ),
              ),
            ),
          ],
          pw.SizedBox(height: 12),
          for (final g in grouped)
            pw.Container(
              margin: const pw.EdgeInsets.only(bottom: 10),
              decoration: pw.BoxDecoration(
                color: _invCardBg,
                borderRadius: pw.BorderRadius.circular(4),
                border: pw.Border.all(color: _tableOuter, width: 0.6),
              ),
              padding: const pw.EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    g.category.name,
                    style: pw.TextStyle(
                      font: fonts.bold,
                      fontSize: 10,
                      color: _hubBlue,
                    ),
                  ),
                  pw.SizedBox(height: 6),
                  for (var i = 0; i < g.rows.length; i++)
                    () {
                      final hasAnyThumb =
                          includeThumbnails &&
                          (isValidRasterImage(defaultBookBytes) ||
                              g.rows.any(
                                (x) => isValidRasterImage(
                                  pubState.thumbnailBytesFor(x.item.id),
                                ),
                              ));
                      final r = g.rows[i];
                      final rawThumb = includeThumbnails
                          ? pubState.thumbnailBytesFor(r.item.id)
                          : null;
                      final thumbBytes = includeThumbnails
                          ? (isValidRasterImage(rawThumb)
                                ? rawThumb
                                : defaultBookBytes)
                          : null;
                      final hasThumb = isValidRasterImage(thumbBytes);
                      return pw.Container(
                        color: i.isEven ? _invRowAlt : PdfColors.white,
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 5,
                        ),
                        child: pw.Row(
                          children: [
                            if (hasThumb) ...[
                              pw.Container(
                                width: 16,
                                height: 16,
                                decoration: pw.BoxDecoration(
                                  borderRadius: pw.BorderRadius.circular(2),
                                  border: pw.Border.all(
                                    color: _tableOuter,
                                    width: 0.4,
                                  ),
                                ),
                                child: pw.ClipRRect(
                                  horizontalRadius: 2,
                                  verticalRadius: 2,
                                  child: pw.Image(
                                    pw.MemoryImage(thumbBytes!),
                                    fit: pw.BoxFit.cover,
                                  ),
                                ),
                              ),
                              pw.SizedBox(width: 6),
                            ] else if (hasAnyThumb) ...[
                              pw.SizedBox(width: 22),
                            ],
                            pw.Expanded(
                              child: pw.Text(
                                r.item.s28DisplayLabel,
                                style: pw.TextStyle(
                                  font: fonts.base,
                                  fontSize: 9.0,
                                  color: _inkDark,
                                ),
                              ),
                            ),
                            pw.Text(
                              '${r.closingStock}',
                              style: pw.TextStyle(
                                font: fonts.base,
                                fontSize: 9.0,
                                color: _inkDark,
                              ),
                            ),
                          ],
                        ),
                      );
                    }(),
                ],
              ),
            ),
        ],
      ),
    );

    return doc.save();
  }
}
