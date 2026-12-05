import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'field_schedule_models.dart';
import 'field_schedule_presets.dart';
import 'official_doc_fonts.dart';

/// Agrupamento por semana dentro do mês (Semanas 1 a 5).
class _WeekSection {
  final int weekIndex; // 1..5
  final String headerLabel;
  final List<FieldScheduleEntry> entries;

  const _WeekSection({
    required this.weekIndex,
    required this.headerLabel,
    required this.entries,
  });
}

/// Gerador 100% offline (Web PWA + Windows + iOS + Android) para os
/// 6 estilos visuais da Programação Mensal de Campo com suporte pleno aos
/// diacríticos Ticuna (fontes embutidas PT Sans / Lato / Crimson Text / Caladea).
class FieldSchedulePdfGenerator {
  FieldSchedulePdfGenerator._();

  static PdfColor _hex(String hex, PdfColor fallback) {
    final clean = hex.trim().replaceFirst('#', '');
    if (clean.length != 6) return fallback;
    final v = int.tryParse(clean, radix: 16);
    if (v == null) return fallback;
    return PdfColor.fromInt(0xFF000000 | v);
  }

  static PdfColor _tint(PdfColor c, double factor) {
    final r = c.red + (1.0 - c.red) * factor;
    final g = c.green + (1.0 - c.green) * factor;
    final b = c.blue + (1.0 - c.blue) * factor;
    return PdfColor(r.clamp(0.0, 1.0), g.clamp(0.0, 1.0), b.clamp(0.0, 1.0));
  }

  static List<_WeekSection> _groupByWeek(FieldScheduleDocument doc) {
    final sorted = List<FieldScheduleEntry>.from(doc.entries)
      ..sort((a, b) {
        final cmp = a.dateIso.compareTo(b.dateIso);
        return cmp != 0 ? cmp : a.time.compareTo(b.time);
      });

    final buckets = <int, List<FieldScheduleEntry>>{};
    for (final entry in sorted) {
      final dt = entry.parsedDate;
      final weekIdx = dt == null ? 1 : (((dt.day - 1) ~/ 7) + 1).clamp(1, 5);
      buckets.putIfAbsent(weekIdx, () => []).add(entry);
    }

    final keys = buckets.keys.toList()..sort();
    return [
      for (final wk in keys)
        _WeekSection(
          weekIndex: wk,
          headerLabel: (wk - 1) < doc.weekHeaders.length
              ? doc.weekHeaders[wk - 1]
              : 'Semana $wk',
          entries: buckets[wk]!,
        ),
    ];
  }

  static Future<Uint8List> generatePdfBytes(
    FieldScheduleDocument doc, {
    FieldSchedulePdfStyle? overrideStyle,
  }) async {
    final style = overrideStyle ?? FieldSchedulePdfStyle.fromId(doc.styleId);
    final sansBundle = await OfficialDocFonts.loadPdfBundle('lato');
    final caladeaBundle = await OfficialDocFonts.loadPdfBundle('caladea');
    final bodyBundle = switch (style) {
      FieldSchedulePdfStyle.minimalistTypographic =>
        await OfficialDocFonts.loadPdfBundle('crimson_text'),
      _ => sansBundle,
    };

    final pdf = pw.Document(
      title: doc.title,
      author: doc.congregationSubtitle.isNotEmpty
          ? doc.congregationSubtitle
          : 'Congregação Local',
      theme: pw.ThemeData.withFont(
        base: bodyBundle.base,
        bold: bodyBundle.bold,
        italic: bodyBundle.italic,
        boldItalic: bodyBundle.boldItalic,
        fontFallback: [
          sansBundle.base,
          sansBundle.bold,
          caladeaBundle.base,
          caladeaBundle.bold,
        ],
      ),
    );

    final sections = _groupByWeek(doc);
    final margin = switch (style) {
      FieldSchedulePdfStyle.executiveCompactGrid =>
        const pw.EdgeInsets.fromLTRB(20, 18, 20, 20),
      FieldSchedulePdfStyle.highContrastOutdoor => const pw.EdgeInsets.fromLTRB(
        24,
        24,
        24,
        24,
      ),
      _ => const pw.EdgeInsets.fromLTRB(26, 24, 26, 26),
    };

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: margin,
        footer: (ctx) => _buildFooter(doc, style, ctx, sansBundle),
        build: (ctx) {
          switch (style) {
            case FieldSchedulePdfStyle.ticunaOfficial:
              return _buildTicunaOfficial(doc, sections, sansBundle);
            case FieldSchedulePdfStyle.modernEditorial:
              return _buildModernEditorial(
                doc,
                sections,
                sansBundle,
                bodyBundle,
              );
            case FieldSchedulePdfStyle.executiveCompactGrid:
              return _buildCompactBulletin(doc, sections, sansBundle);
            case FieldSchedulePdfStyle.weekendSplitCards:
              return _buildWeeklyCards(doc, sections, sansBundle);
            case FieldSchedulePdfStyle.highContrastOutdoor:
              return _buildHighContrastOutdoor(doc, sections, sansBundle);
            case FieldSchedulePdfStyle.minimalistTypographic:
              return _buildMinimalistSerif(
                doc,
                sections,
                sansBundle,
                bodyBundle,
              );
          }
        },
      ),
    );

    return pdf.save();
  }

  static Future<List<Uint8List>> renderPngPages(
    Uint8List pdfBytes, {
    double dpi = 150,
  }) async {
    final pages = <Uint8List>[];
    await for (final page in Printing.raster(pdfBytes, dpi: dpi)) {
      pages.add(await page.toPng());
    }
    return pages;
  }

  // ===========================================================================
  // ESTILO 1 — PADRÃO ORIGINAL (FIEL AO PDF TICUNA/PT ENVIADO)
  // ===========================================================================

  static List<pw.Widget> _buildTicunaOfficial(
    FieldScheduleDocument doc,
    List<_WeekSection> sections,
    OfficialPdfFontBundle font,
  ) {
    final navy = PdfColor.fromInt(0xFF1B365D);
    final slate = PdfColor.fromInt(0xFF475569);
    final borderColor = PdfColor.fromInt(0xFFCBD5E1);
    final altBg = PdfColor.fromInt(0xFFF8FAFC);

    final widgets = <pw.Widget>[
      pw.Center(
        child: pw.Column(
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 3,
              ),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromInt(0xFFE2E8F0),
                borderRadius: pw.BorderRadius.circular(10),
              ),
              child: pw.Text(
                doc.eyebrow,
                style: pw.TextStyle(
                  fontSize: 7.5,
                  fontWeight: pw.FontWeight.bold,
                  color: navy,
                  letterSpacing: 0.4,
                ),
              ),
            ),
            pw.SizedBox(height: 5),
            pw.Text(
              doc.mainHeading,
              style: pw.TextStyle(
                fontSize: 19,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            if (doc.congregationSubtitle.trim().isNotEmpty) ...[
              pw.SizedBox(height: 2),
              pw.Text(
                doc.congregationSubtitle,
                style: pw.TextStyle(fontSize: 10, color: slate),
              ),
            ],
            pw.SizedBox(height: 8),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 6,
              ),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromInt(0xFFF8FAFC),
                borderRadius: pw.BorderRadius.circular(6),
                border: pw.Border.all(color: borderColor, width: 0.7),
              ),
              child: pw.Wrap(
                spacing: 14,
                runSpacing: 4,
                alignment: pw.WrapAlignment.center,
                children: [
                  for (final reg in doc.regions) _legendChip(reg, font),
                ],
              ),
            ),
          ],
        ),
      ),
      pw.SizedBox(height: 10),
    ];

    for (final sec in sections) {
      widgets.add(
        pw.Container(
          width: double.infinity,
          margin: const pw.EdgeInsets.only(top: 6, bottom: 2),
          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: pw.BoxDecoration(
            color: PdfColor.fromInt(0xFFEFF6FF),
            border: pw.Border(
              left: pw.BorderSide(color: navy, width: 3),
              top: pw.BorderSide(color: borderColor, width: 0.5),
              right: pw.BorderSide(color: borderColor, width: 0.5),
              bottom: pw.BorderSide(color: borderColor, width: 0.5),
            ),
          ),
          child: pw.Text(
            sec.headerLabel,
            style: pw.TextStyle(
              fontSize: 9,
              fontWeight: pw.FontWeight.bold,
              color: navy,
            ),
          ),
        ),
      );
      widgets.add(
        _buildTabularBlock(
          doc: doc,
          entries: sec.entries,
          font: font,
          headerBg: navy,
          borderColor: borderColor,
          altRowBg: altBg,
          fontSize: 8,
          cellVPad: 4,
        ),
      );
    }

    if (doc.footerNote.trim().isNotEmpty) {
      widgets.add(pw.SizedBox(height: 10));
      widgets.add(
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.all(8),
          decoration: pw.BoxDecoration(
            color: PdfColor.fromInt(0xFFF1F5F9),
            borderRadius: pw.BorderRadius.circular(5),
          ),
          child: pw.Text(
            doc.footerNote,
            style: pw.TextStyle(fontSize: 8.5, color: slate),
          ),
        ),
      );
    }

    return widgets;
  }

  static pw.Widget _legendChip(
    FieldRegionStyle reg,
    OfficialPdfFontBundle font, {
    bool dotOnly = false,
  }) {
    final c = _hex(reg.colorHex, PdfColor.fromInt(0xFF2563EB));
    return pw.Row(
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        pw.Container(
          width: dotOnly ? 6 : 4,
          height: dotOnly ? 6 : 11,
          decoration: pw.BoxDecoration(
            color: c,
            borderRadius: dotOnly ? pw.BorderRadius.circular(3) : null,
          ),
        ),
        pw.SizedBox(width: 5),
        pw.Text(
          reg.name,
          style: pw.TextStyle(
            font: font.bold,
            fontSize: 8.5,
            fontWeight: pw.FontWeight.bold,
            color: PdfColor.fromInt(0xFF0F172A),
          ),
        ),
      ],
    );
  }

  static pw.Widget _buildTabularBlock({
    required FieldScheduleDocument doc,
    required List<FieldScheduleEntry> entries,
    required OfficialPdfFontBundle font,
    required PdfColor headerBg,
    required PdfColor borderColor,
    required PdfColor altRowBg,
    required double fontSize,
    required double cellVPad,
    bool showTicunaLines = true,
    double thickBorder = 0.6,
  }) {
    final rows = <pw.TableRow>[
      pw.TableRow(
        repeat: true,
        decoration: pw.BoxDecoration(color: headerBg),
        children: [
          _hdrCell(doc.colDayLabel, font, fontSize - 0.5),
          _hdrCell(doc.colTimeLabel, font, fontSize - 0.5),
          _hdrCell(doc.colActivityLabel, font, fontSize - 0.5),
          _hdrCell(doc.colLocationLabel, font, fontSize - 0.5),
          _hdrCell(doc.colConductorLabel, font, fontSize - 0.5),
          _hdrCell(doc.colTerritoryLabel, font, fontSize - 0.5),
        ],
      ),
    ];

    String? previousDate;
    var dayGroupIndex = 0;
    for (final entry in entries) {
      final isFirstOfDay = previousDate != entry.dateIso;
      if (isFirstOfDay && previousDate != null) dayGroupIndex++;
      previousDate = entry.dateIso;

      final reg = FieldSchedulePresets.resolveRegion(
        doc.regions,
        entry.regionId,
      );
      final regColor = _hex(
        entry.regionColorHex.isNotEmpty ? entry.regionColorHex : reg.colorHex,
        PdfColor.fromInt(0xFF2563EB),
      );
      final rowBg = entry.isHolidayOrSpecial
          ? PdfColor.fromInt(0xFFFEF3C7)
          : (dayGroupIndex.isOdd ? altRowBg : PdfColors.white);

      rows.add(
        pw.TableRow(
          decoration: pw.BoxDecoration(color: rowBg),
          children: [
            pw.Padding(
              padding: pw.EdgeInsets.symmetric(
                horizontal: 5,
                vertical: cellVPad,
              ),
              child: isFirstOfDay
                  ? pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          entry.dayLabel,
                          style: pw.TextStyle(
                            font: font.bold,
                            fontSize: fontSize,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColor.fromInt(0xFF0F172A),
                          ),
                        ),
                        if (entry.subLabel.trim().isNotEmpty) ...[
                          pw.SizedBox(height: 1.5),
                          pw.Text(
                            entry.subLabel,
                            style: pw.TextStyle(
                              font: font.bold,
                              fontSize: fontSize - 1.3,
                              color: PdfColor.fromInt(0xFFB45309),
                            ),
                          ),
                        ],
                      ],
                    )
                  : pw.SizedBox.shrink(),
            ),
            pw.Container(
              decoration: pw.BoxDecoration(
                border: pw.Border(
                  left: pw.BorderSide(color: regColor, width: 3.2),
                ),
              ),
              padding: pw.EdgeInsets.symmetric(
                horizontal: 5,
                vertical: cellVPad,
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    entry.time,
                    style: pw.TextStyle(
                      font: font.bold,
                      fontSize: fontSize,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColor.fromInt(0xFF0F172A),
                    ),
                  ),
                  pw.Text(
                    entry.regionName.isNotEmpty ? entry.regionName : reg.name,
                    style: pw.TextStyle(
                      font: font.italic,
                      fontSize: fontSize - 1.5,
                      color: regColor,
                    ),
                  ),
                ],
              ),
            ),
            pw.Padding(
              padding: pw.EdgeInsets.symmetric(
                horizontal: 5,
                vertical: cellVPad,
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    entry.activityPt,
                    style: pw.TextStyle(
                      font: font.bold,
                      fontSize: fontSize,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColor.fromInt(0xFF0F172A),
                    ),
                  ),
                  if (showTicunaLines && entry.activityTicuna.trim().isNotEmpty)
                    pw.Text(
                      entry.activityTicuna,
                      style: pw.TextStyle(
                        font: font.italic,
                        fontSize: fontSize - 1.2,
                        color: PdfColor.fromInt(0xFF475569),
                      ),
                    ),
                  if (entry.highlightBadge.trim().isNotEmpty) ...[
                    pw.SizedBox(height: 2),
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 1.5,
                      ),
                      decoration: pw.BoxDecoration(
                        color: _tint(regColor, 0.85),
                        borderRadius: pw.BorderRadius.circular(3),
                      ),
                      child: pw.Text(
                        entry.highlightBadge,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: fontSize - 1.5,
                          color: regColor,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            pw.Padding(
              padding: pw.EdgeInsets.symmetric(
                horizontal: 5,
                vertical: cellVPad,
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    entry.locationPt,
                    style: pw.TextStyle(
                      font: font.base,
                      fontSize: fontSize,
                      color: PdfColor.fromInt(0xFF0F172A),
                    ),
                  ),
                  if (showTicunaLines && entry.locationTicuna.trim().isNotEmpty)
                    pw.Text(
                      entry.locationTicuna,
                      style: pw.TextStyle(
                        font: font.italic,
                        fontSize: fontSize - 1.2,
                        color: PdfColor.fromInt(0xFF64748B),
                      ),
                    ),
                ],
              ),
            ),
            pw.Padding(
              padding: pw.EdgeInsets.symmetric(
                horizontal: 5,
                vertical: cellVPad,
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    entry.conductor,
                    style: pw.TextStyle(
                      font: font.bold,
                      fontSize: fontSize,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColor.fromInt(0xFF0F172A),
                    ),
                  ),
                  if (entry.note.trim().isNotEmpty)
                    pw.Text(
                      entry.note,
                      style: pw.TextStyle(
                        font: font.italic,
                        fontSize: fontSize - 1.4,
                        color: PdfColor.fromInt(0xFF64748B),
                      ),
                    ),
                ],
              ),
            ),
            pw.Padding(
              padding: pw.EdgeInsets.symmetric(
                horizontal: 5,
                vertical: cellVPad,
              ),
              child: entry.territory.trim().isNotEmpty
                  ? pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: pw.BoxDecoration(
                        color: PdfColor.fromInt(0xFFF1F5F9),
                        borderRadius: pw.BorderRadius.circular(3),
                        border: pw.Border.all(color: borderColor, width: 0.4),
                      ),
                      child: pw.Text(
                        entry.territory,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: fontSize - 0.4,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColor.fromInt(0xFF1E293B),
                        ),
                      ),
                    )
                  : pw.Text(
                      '—',
                      style: pw.TextStyle(
                        fontSize: fontSize,
                        color: PdfColor.fromInt(0xFF94A3B8),
                      ),
                    ),
            ),
          ],
        ),
      );
    }

    return pw.Table(
      border: pw.TableBorder.all(color: borderColor, width: thickBorder),
      columnWidths: const {
        0: pw.FlexColumnWidth(1.3),
        1: pw.FlexColumnWidth(0.95),
        2: pw.FlexColumnWidth(1.85),
        3: pw.FlexColumnWidth(1.7),
        4: pw.FlexColumnWidth(1.1),
        5: pw.FlexColumnWidth(1.25),
      },
      children: rows,
    );
  }

  static pw.Widget _hdrCell(
    String text,
    OfficialPdfFontBundle font,
    double size,
  ) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          font: font.bold,
          fontSize: size,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.white,
        ),
      ),
    );
  }

  // ===========================================================================
  // ESTILO 2 — EDITORIAL MODERNO COLORIDO
  // ===========================================================================

  static List<pw.Widget> _buildModernEditorial(
    FieldScheduleDocument doc,
    List<_WeekSection> sections,
    OfficialPdfFontBundle sansFont,
    OfficialPdfFontBundle bodyFont,
  ) {
    final cobalt = PdfColor.fromInt(0xFF1D4ED8);
    final teal = PdfColor.fromInt(0xFF0D9488);
    final borderColor = PdfColor.fromInt(0xFFDBEAFE);

    final widgets = <pw.Widget>[
      pw.Container(
        padding: const pw.EdgeInsets.all(12),
        decoration: pw.BoxDecoration(
          gradient: pw.LinearGradient(colors: [cobalt, teal]),
          borderRadius: pw.BorderRadius.circular(8),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              doc.eyebrow,
              style: pw.TextStyle(
                font: sansFont.bold,
                fontSize: 8,
                color: PdfColor.fromInt(0xFFE0F2FE),
              ),
            ),
            pw.SizedBox(height: 3),
            pw.Text(
              doc.mainHeading,
              style: pw.TextStyle(
                font: sansFont.bold,
                fontSize: 18,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
            ),
            if (doc.congregationSubtitle.isNotEmpty)
              pw.Text(
                doc.congregationSubtitle,
                style: pw.TextStyle(
                  fontSize: 9.5,
                  color: PdfColor.fromInt(0xFFF0FDF4),
                ),
              ),
            pw.SizedBox(height: 8),
            pw.Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                for (final r in doc.regions)
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: pw.BoxDecoration(
                      color: PdfColors.white,
                      borderRadius: pw.BorderRadius.circular(10),
                    ),
                    child: _legendChip(r, sansFont, dotOnly: true),
                  ),
              ],
            ),
          ],
        ),
      ),
      pw.SizedBox(height: 8),
    ];

    for (final sec in sections) {
      widgets.add(
        pw.Container(
          width: double.infinity,
          margin: const pw.EdgeInsets.only(top: 8, bottom: 3),
          padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: pw.BoxDecoration(
            color: PdfColor.fromInt(0xFFF0FDFA),
            borderRadius: pw.BorderRadius.circular(5),
            border: pw.Border.all(
              color: PdfColor.fromInt(0xFF99F6E4),
              width: 0.7,
            ),
          ),
          child: pw.Text(
            sec.headerLabel,
            style: pw.TextStyle(
              font: sansFont.bold,
              fontSize: 9.5,
              color: PdfColor.fromInt(0xFF0F766E),
            ),
          ),
        ),
      );
      widgets.add(
        _buildTabularBlock(
          doc: doc,
          entries: sec.entries,
          font: bodyFont,
          headerBg: cobalt,
          borderColor: borderColor,
          altRowBg: PdfColor.fromInt(0xFFF8FAFC),
          fontSize: 8.2,
          cellVPad: 4.5,
        ),
      );
    }

    return widgets;
  }

  // ===========================================================================
  // ESTILO 3 — QUADRO COMPACTO (MURAL DE ANÚNCIOS)
  // ===========================================================================

  static List<pw.Widget> _buildCompactBulletin(
    FieldScheduleDocument doc,
    List<_WeekSection> sections,
    OfficialPdfFontBundle font,
  ) {
    final charcoal = PdfColor.fromInt(0xFF1E293B);
    final borderColor = PdfColor.fromInt(0xFFCBD5E1);

    final widgets = <pw.Widget>[
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                doc.mainHeading,
                style: pw.TextStyle(
                  font: font.bold,
                  fontSize: 15,
                  color: charcoal,
                ),
              ),
              pw.Text(
                doc.congregationSubtitle,
                style: pw.TextStyle(
                  fontSize: 8.5,
                  color: PdfColor.fromInt(0xFF475569),
                ),
              ),
            ],
          ),
          pw.Wrap(
            spacing: 8,
            children: [for (final r in doc.regions) _legendChip(r, font)],
          ),
        ],
      ),
      pw.SizedBox(height: 6),
    ];

    for (final sec in sections) {
      widgets.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 5, bottom: 2),
          child: pw.Text(
            sec.headerLabel.toUpperCase(),
            style: pw.TextStyle(
              font: font.bold,
              fontSize: 7.5,
              color: charcoal,
              letterSpacing: 0.5,
            ),
          ),
        ),
      );
      widgets.add(
        _buildTabularBlock(
          doc: doc,
          entries: sec.entries,
          font: font,
          headerBg: charcoal,
          borderColor: borderColor,
          altRowBg: PdfColor.fromInt(0xFFF1F5F9),
          fontSize: 7.0,
          cellVPad: 2.2,
          showTicunaLines: false,
          thickBorder: 0.45,
        ),
      );
    }

    return widgets;
  }

  // ===========================================================================
  // ESTILO 4 — BLOCOS SEMANAIS & BADGES DE DESTAQUE
  // ===========================================================================

  static List<pw.Widget> _buildWeeklyCards(
    FieldScheduleDocument doc,
    List<_WeekSection> sections,
    OfficialPdfFontBundle font,
  ) {
    final indigo = PdfColor.fromInt(0xFF312E81);
    final widgets = <pw.Widget>[
      pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(
          border: pw.Border(bottom: pw.BorderSide(color: indigo, width: 2)),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  doc.mainHeading,
                  style: pw.TextStyle(
                    font: font.bold,
                    fontSize: 16,
                    color: indigo,
                  ),
                ),
                pw.Text(
                  doc.congregationSubtitle,
                  style: pw.TextStyle(
                    fontSize: 9,
                    color: PdfColor.fromInt(0xFF475569),
                  ),
                ),
              ],
            ),
            pw.Wrap(
              spacing: 8,
              children: [
                for (final r in doc.regions)
                  _legendChip(r, font, dotOnly: true),
              ],
            ),
          ],
        ),
      ),
      pw.SizedBox(height: 8),
    ];

    for (final sec in sections) {
      widgets.add(
        pw.Container(
          width: double.infinity,
          margin: const pw.EdgeInsets.only(top: 6, bottom: 4),
          padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: pw.BoxDecoration(
            color: indigo,
            borderRadius: pw.BorderRadius.circular(4),
          ),
          child: pw.Text(
            sec.headerLabel,
            style: pw.TextStyle(
              font: font.bold,
              fontSize: 9.5,
              color: PdfColors.white,
            ),
          ),
        ),
      );

      // Agrupa por dia dentro da semana
      final byDay = <String, List<FieldScheduleEntry>>{};
      for (final e in sec.entries) {
        byDay.putIfAbsent(e.dateIso, () => []).add(e);
      }

      for (final dayEntries in byDay.values) {
        final first = dayEntries.first;
        widgets.add(
          pw.Container(
            margin: const pw.EdgeInsets.only(bottom: 6),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(
                color: PdfColor.fromInt(0xFFE2E8F0),
                width: 0.7,
              ),
              borderRadius: pw.BorderRadius.circular(5),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3.5,
                  ),
                  color: first.isHolidayOrSpecial
                      ? PdfColor.fromInt(0xFFFEF3C7)
                      : PdfColor.fromInt(0xFFF8FAFC),
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        first.dayLabel,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 8.8,
                          color: indigo,
                        ),
                      ),
                      if (first.subLabel.trim().isNotEmpty)
                        pw.Text(
                          first.subLabel,
                          style: pw.TextStyle(
                            font: font.bold,
                            fontSize: 8,
                            color: PdfColor.fromInt(0xFFB45309),
                          ),
                        ),
                    ],
                  ),
                ),
                for (final e in dayEntries) ...[
                  pw.Divider(
                    height: 0.5,
                    color: PdfColor.fromInt(0xFFE2E8F0),
                    thickness: 0.5,
                  ),
                  _buildCardLineRow(doc, e, font),
                ],
              ],
            ),
          ),
        );
      }
    }

    return widgets;
  }

  static pw.Widget _buildCardLineRow(
    FieldScheduleDocument doc,
    FieldScheduleEntry e,
    OfficialPdfFontBundle font,
  ) {
    final reg = FieldSchedulePresets.resolveRegion(doc.regions, e.regionId);
    final c = _hex(
      e.regionColorHex.isNotEmpty ? e.regionColorHex : reg.colorHex,
      PdfColor.fromInt(0xFF2563EB),
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Container(
            width: 66,
            padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: pw.BoxDecoration(
              color: _tint(c, 0.88),
              borderRadius: pw.BorderRadius.circular(4),
              border: pw.Border.all(color: c, width: 0.5),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Text(
                  e.time,
                  style: pw.TextStyle(
                    font: font.bold,
                    fontSize: 8,
                    color: PdfColor.fromInt(0xFF0F172A),
                  ),
                ),
                pw.Text(
                  e.regionName,
                  style: pw.TextStyle(font: font.bold, fontSize: 6.8, color: c),
                ),
              ],
            ),
          ),
          pw.SizedBox(width: 8),
          pw.Expanded(
            flex: 3,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  e.activityPt,
                  style: pw.TextStyle(
                    font: font.bold,
                    fontSize: 8.2,
                    color: PdfColor.fromInt(0xFF0F172A),
                  ),
                ),
                pw.Text(
                  e.locationTicuna.trim().isNotEmpty
                      ? '${e.locationPt} (${e.locationTicuna})'
                      : e.locationPt,
                  style: pw.TextStyle(
                    fontSize: 7.5,
                    color: PdfColor.fromInt(0xFF475569),
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            flex: 2,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text(
                  'Dir.: ${e.conductor}',
                  style: pw.TextStyle(
                    font: font.bold,
                    fontSize: 8,
                    color: PdfColor.fromInt(0xFF0F172A),
                  ),
                ),
                if (e.territory.trim().isNotEmpty)
                  pw.Text(
                    'Terr.: ${e.territory}',
                    style: pw.TextStyle(
                      font: font.bold,
                      fontSize: 7.5,
                      color: PdfColor.fromInt(0xFF1E3A8A),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // ESTILO 5 — ALTO CONTRASTE PARA USO EXTERNO SOB O SOL
  // ===========================================================================

  static List<pw.Widget> _buildHighContrastOutdoor(
    FieldScheduleDocument doc,
    List<_WeekSection> sections,
    OfficialPdfFontBundle font,
  ) {
    final black = PdfColors.black;
    final widgets = <pw.Widget>[
      pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(
          color: black,
          borderRadius: pw.BorderRadius.circular(4),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  doc.mainHeading,
                  style: pw.TextStyle(
                    font: font.bold,
                    fontSize: 16,
                    color: PdfColors.white,
                  ),
                ),
                pw.Text(
                  doc.congregationSubtitle,
                  style: pw.TextStyle(
                    font: font.bold,
                    fontSize: 9,
                    color: PdfColor.fromInt(0xFFFDE68A),
                  ),
                ),
              ],
            ),
            pw.Text(
              'MODO CAMPO · ALTO CONTRASTE',
              style: pw.TextStyle(
                font: font.bold,
                fontSize: 8,
                color: PdfColors.white,
              ),
            ),
          ],
        ),
      ),
      pw.SizedBox(height: 6),
    ];

    for (final sec in sections) {
      widgets.add(
        pw.Container(
          width: double.infinity,
          margin: const pw.EdgeInsets.only(top: 8, bottom: 2),
          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: pw.BoxDecoration(
            color: PdfColor.fromInt(0xFFE2E8F0),
            border: pw.Border.all(color: black, width: 1.1),
          ),
          child: pw.Text(
            sec.headerLabel.toUpperCase(),
            style: pw.TextStyle(font: font.bold, fontSize: 9, color: black),
          ),
        ),
      );
      widgets.add(
        _buildTabularBlock(
          doc: doc,
          entries: sec.entries,
          font: font,
          headerBg: black,
          borderColor: black,
          altRowBg: PdfColor.fromInt(0xFFF8FAFC),
          fontSize: 8.6,
          cellVPad: 5,
          thickBorder: 1.0,
        ),
      );
    }

    return widgets;
  }

  // ===========================================================================
  // ESTILO 6 — CLÁSSICO TIPOGRÁFICO SERIFADO
  // ===========================================================================

  static List<pw.Widget> _buildMinimalistSerif(
    FieldScheduleDocument doc,
    List<_WeekSection> sections,
    OfficialPdfFontBundle sansFont,
    OfficialPdfFontBundle serifFont,
  ) {
    final ink = PdfColor.fromInt(0xFF0F172A);
    final hairline = PdfColor.fromInt(0xFFCBD5E1);

    final widgets = <pw.Widget>[
      pw.Center(
        child: pw.Column(
          children: [
            pw.Text(
              doc.eyebrow,
              style: pw.TextStyle(
                font: sansFont.bold,
                fontSize: 7.8,
                letterSpacing: 1.1,
                color: PdfColor.fromInt(0xFF64748B),
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              doc.mainHeading,
              style: pw.TextStyle(
                font: serifFont.bold,
                fontSize: 20,
                color: ink,
              ),
            ),
            pw.Text(
              doc.congregationSubtitle,
              style: pw.TextStyle(
                font: serifFont.italic,
                fontSize: 10.5,
                color: PdfColor.fromInt(0xFF334155),
              ),
            ),
            pw.SizedBox(height: 6),
            pw.Divider(color: ink, thickness: 1.0),
            pw.Wrap(
              spacing: 16,
              children: [
                for (final r in doc.regions)
                  _legendChip(r, sansFont, dotOnly: true),
              ],
            ),
            pw.Divider(color: hairline, thickness: 0.6),
          ],
        ),
      ),
      pw.SizedBox(height: 6),
    ];

    for (final sec in sections) {
      widgets.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 8, bottom: 3),
          child: pw.Text(
            sec.headerLabel,
            style: pw.TextStyle(
              font: serifFont.boldItalic,
              fontSize: 10,
              color: ink,
            ),
          ),
        ),
      );
      widgets.add(
        _buildTabularBlock(
          doc: doc,
          entries: sec.entries,
          font: serifFont,
          headerBg: PdfColor.fromInt(0xFF334155),
          borderColor: hairline,
          altRowBg: PdfColor.fromInt(0xFFFAFAFA),
          fontSize: 8.3,
          cellVPad: 4.2,
          thickBorder: 0.45,
        ),
      );
    }

    return widgets;
  }

  static pw.Widget _buildFooter(
    FieldScheduleDocument doc,
    FieldSchedulePdfStyle style,
    pw.Context ctx,
    OfficialPdfFontBundle sans,
  ) {
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          '${doc.mainHeading} · ${style.name}',
          style: pw.TextStyle(
            font: sans.base,
            fontSize: 7.5,
            color: PdfColor.fromInt(0xFF64748B),
          ),
        ),
        pw.Text(
          'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
          style: pw.TextStyle(
            font: sans.bold,
            fontSize: 7.5,
            color: PdfColor.fromInt(0xFF475569),
          ),
        ),
      ],
    );
  }
}
