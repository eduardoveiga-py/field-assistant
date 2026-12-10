import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../ticuna/services/ticuna_pdf_text_renderer.dart';
import 'field_schedule_models.dart';
import 'field_schedule_presets.dart';
import 'official_doc_fonts.dart';

/// Agrupamento por semana calendário dentro do mês (Semanas 1 a 6).
class _WeekSection {
  final int weekIndex;
  final String headerLabel;
  final List<FieldScheduleEntry> entries;

  const _WeekSection({
    required this.weekIndex,
    required this.headerLabel,
    required this.entries,
  });
}

/// Gerador 100% offline (Web PWA + Windows + iOS + Android) para os
/// 6 estilos visuais da Programação Mensal de Campo com fidelidade total
/// ao modelo oficial `TORÜ PURACÜ`, suporte completo aos diacríticos Ticuna,
/// coloração de feriados/tags customizadas e ilustrações ministeriais.
class FieldSchedulePdfGenerator {
  FieldSchedulePdfGenerator._();

  static const String _studyArtAsset =
      'assets/official_docs/field_schedule_study.jpg';
  static const String _tplArtAsset =
      'assets/official_docs/field_schedule_tpl.jpg';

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
      final weekIdx = dt == null
          ? 1
          : FieldSchedulePresets.weekIndexInMonth(dt);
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

  static Future<pw.MemoryImage?> _tryLoadAssetImage(String path) async {
    try {
      final bd = await rootBundle.load(path);
      return pw.MemoryImage(bd.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }

  /// Retorna `(linhaPrincipal, linhaSecundariaEntreParenteses)` respeitando `doc.showTicunaFirst`.
  static (String primary, String secondary) _orderedActivityLines(
    FieldScheduleDocument doc,
    FieldScheduleEntry entry,
  ) {
    final pt = entry.activityPt.trim();
    final tic = entry.activityTicuna.trim();
    if (doc.showTicunaFirst && tic.isNotEmpty) {
      final sec = pt.isNotEmpty ? '($pt)' : '';
      return (tic, sec);
    }
    final sec = tic.isNotEmpty ? '($tic)' : '';
    return (pt, sec);
  }

  /// Retorna `(localPrincipal, localSecundarioEntreParenteses)` respeitando `doc.showTicunaFirst`.
  static (String primary, String secondary) _orderedLocationLines(
    FieldScheduleDocument doc,
    FieldScheduleEntry entry,
  ) {
    final pt = entry.locationPt.trim();
    final tic = entry.locationTicuna.trim();
    if (doc.showTicunaFirst && tic.isNotEmpty) {
      final sec = (pt.isNotEmpty && pt.toLowerCase() != tic.toLowerCase())
          ? '($pt)'
          : '';
      return (tic, sec);
    }
    final sec = (tic.isNotEmpty && pt.toLowerCase() != tic.toLowerCase())
        ? '($tic)'
        : '';
    return (pt, sec);
  }

  static (String weekdayUpper, String dayNum) _splitDayParts(
    FieldScheduleEntry entry,
  ) {
    final dt = entry.parsedDate;
    if (dt != null) {
      return (
        FieldSchedulePresets.ptWeekdaysUpper[dt.weekday - 1],
        '${dt.day}',
      );
    }
    final parts = entry.dayLabel.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      final dd = parts.first.split('/').first.replaceFirst(RegExp(r'^0'), '');
      return (parts.sublist(1).join(' ').toUpperCase(), dd);
    }
    return (entry.dayLabel.toUpperCase(), '');
  }

  static PdfColor _rowBackground(FieldScheduleEntry entry, int rowIndex) {
    if (entry.bgColorHex.trim().isNotEmpty) {
      return _hex(entry.bgColorHex, PdfColor.fromInt(0xFFFEF3C7));
    }
    if (entry.isHolidayOrSpecial) {
      return PdfColor.fromInt(0xFFFEF3C7);
    }
    return rowIndex.isOdd ? PdfColor.fromInt(0xFFF8FAFC) : PdfColors.white;
  }

  static PdfColor _tagForeground(FieldScheduleEntry entry, PdfColor fallback) {
    if (entry.tagColorHex.trim().isNotEmpty) {
      return _hex(entry.tagColorHex, fallback);
    }
    return fallback;
  }

  static Future<Uint8List> generatePdfBytes(
    FieldScheduleDocument doc, {
    FieldSchedulePdfStyle? overrideStyle,
  }) async {
    final style = overrideStyle ?? FieldSchedulePdfStyle.fromId(doc.styleId);
    final sansBundle = await OfficialDocFonts.loadPdfBundle('lato');
    final caladeaBundle = await OfficialDocFonts.loadPdfBundle('caladea');
    final bodyBundle = switch (style) {
      FieldSchedulePdfStyle.minimalistTypographic => caladeaBundle,
      _ => sansBundle,
    };

    final studyImg = doc.includeBottomIllustrations
        ? await _tryLoadAssetImage(_studyArtAsset)
        : null;
    final tplImg = doc.includeBottomIllustrations
        ? await _tryLoadAssetImage(_tplArtAsset)
        : null;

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
        const pw.EdgeInsets.fromLTRB(22, 22, 22, 22),
      FieldSchedulePdfStyle.highContrastOutdoor => const pw.EdgeInsets.fromLTRB(
        24,
        24,
        24,
        24,
      ),
      _ => const pw.EdgeInsets.fromLTRB(28, 26, 28, 26),
    };

    final originalNavy = PdfColor.fromInt(0xFF17327A);
    final originalBorder = PdfColor.fromInt(0xFFE2E8F0);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: margin,
        header: style == FieldSchedulePdfStyle.ticunaOfficial
            ? (ctx) => ctx.pageNumber > 1
                  ? _buildOriginalTableHeader(
                      doc,
                      sansBundle,
                      originalNavy,
                      originalBorder,
                    )
                  : pw.SizedBox.shrink()
            : null,
        footer: (ctx) => _buildFooter(doc, style, ctx, sansBundle),
        build: (ctx) {
          final widgets = switch (style) {
            FieldSchedulePdfStyle.ticunaOfficial => _buildTicunaOfficial(
              doc,
              sections,
              sansBundle,
              originalNavy,
              originalBorder,
            ),
            FieldSchedulePdfStyle.modernEditorial => _buildModernEditorial(
              doc,
              sections,
              sansBundle,
            ),
            FieldSchedulePdfStyle.executiveCompactGrid => _buildBulletinGrid(
              doc,
              sections,
              sansBundle,
            ),
            FieldSchedulePdfStyle.weekendSplitCards => _buildDailyCards(
              doc,
              sections,
              sansBundle,
            ),
            FieldSchedulePdfStyle.highContrastOutdoor =>
              _buildHighContrastOutdoor(doc, sections, sansBundle),
            FieldSchedulePdfStyle.minimalistTypographic =>
              _buildMinimalistSerif(doc, sections, sansBundle, caladeaBundle),
          };

          if (doc.footerNote.trim().isNotEmpty) {
            widgets.add(pw.SizedBox(height: 10));
            widgets.add(
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.all(8),
                decoration: pw.BoxDecoration(
                  color: PdfColor.fromInt(0xFFF8FAFC),
                  borderRadius: pw.BorderRadius.circular(5),
                  border: pw.Border.all(
                    color: PdfColor.fromInt(0xFFE2E8F0),
                    width: 0.6,
                  ),
                ),
                child: TicunaPdfTextRenderer.text(
                  doc.footerNote,
                  style: pw.TextStyle(
                    font: sansBundle.base,
                    fontSize: 8.5,
                    color: PdfColor.fromInt(0xFF475569),
                  ),
                ),
              ),
            );
          }

          if (doc.includeBottomIllustrations) {
            widgets.add(pw.SizedBox(height: 14));
            widgets.add(
              _buildBottomIllustrations(studyImg, tplImg, sansBundle),
            );
          }

          return widgets;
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
  // ESTILO 1 — PADRÃO ORIGINAL IDÊNTICO AO PDF `TORÜ PURACÜ`
  // ===========================================================================

  static pw.Widget _buildOriginalTableHeader(
    FieldScheduleDocument doc,
    OfficialPdfFontBundle font,
    PdfColor navy,
    PdfColor borderColor,
  ) {
    pw.Widget stackedHdr(String top, String bottom) {
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            TicunaPdfTextRenderer.text(
              top,
              style: pw.TextStyle(
                font: font.bold,
                fontSize: 8.2,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
            ),
            pw.SizedBox(height: 1),
            pw.Text(
              bottom,
              style: pw.TextStyle(
                font: font.base,
                fontSize: 6.5,
                color: PdfColor.fromInt(0xFFDCE6FB),
              ),
            ),
          ],
        ),
      );
    }

    return pw.Table(
      border: pw.TableBorder(
        top: pw.BorderSide(color: navy, width: 0.6),
        bottom: pw.BorderSide(color: navy, width: 0.6),
        left: pw.BorderSide(color: navy, width: 0.6),
        right: pw.BorderSide(color: navy, width: 0.6),
      ),
      columnWidths: const {
        0: pw.FlexColumnWidth(0.90),
        1: pw.FlexColumnWidth(0.76),
        2: pw.FlexColumnWidth(2.70),
        3: pw.FlexColumnWidth(1.52),
        4: pw.FlexColumnWidth(1.12),
        5: pw.FlexColumnWidth(1.00),
      },
      children: [
        pw.TableRow(
          decoration: pw.BoxDecoration(color: navy),
          children: [
            stackedHdr('NGUNEÜ̃', 'DIA'),
            stackedHdr('ORA', 'HORÁRIO'),
            stackedHdr('PURACÜ', 'ATIVIDADE'),
            stackedHdr('NGETÁ', 'LOCAL (SAÍDA)'),
            stackedHdr('NAMAÃ CUÁ\'CÜ', 'DIRIGENTE'),
            stackedHdr('MAPAPANE', 'TERRITÓRIO'),
          ],
        ),
      ],
    );
  }

  static List<pw.Widget> _buildTicunaOfficial(
    FieldScheduleDocument doc,
    List<_WeekSection> sections,
    OfficialPdfFontBundle font,
    PdfColor navy,
    PdfColor borderColor,
  ) {
    final cobaltBar = PdfColor.fromInt(0xFF1D4ED8);
    final slate = PdfColor.fromInt(0xFF475569);
    final weekBg = PdfColor.fromInt(0xFFDCE6FB);

    final widgets = <pw.Widget>[
      // Cabeçalho fiel ao original: tarja vertical azul à esquerda
      pw.Container(
        decoration: pw.BoxDecoration(
          border: pw.Border(left: pw.BorderSide(color: cobaltBar, width: 3.2)),
        ),
        padding: const pw.EdgeInsets.only(left: 10, top: 2, bottom: 2),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            TicunaPdfTextRenderer.text(
              doc.eyebrow,
              style: pw.TextStyle(
                font: font.bold,
                fontSize: 7.8,
                fontWeight: pw.FontWeight.bold,
                color: cobaltBar,
                letterSpacing: 0.5,
              ),
            ),
            pw.SizedBox(height: 3),
            TicunaPdfTextRenderer.text(
              doc.mainHeading,
              style: pw.TextStyle(
                font: font.bold,
                fontSize: 17.5,
                fontWeight: pw.FontWeight.bold,
                color: PdfColor.fromInt(0xFF0F172A),
              ),
            ),
            if (doc.congregationSubtitle.trim().isNotEmpty) ...[
              pw.SizedBox(height: 2),
              TicunaPdfTextRenderer.text(
                doc.congregationSubtitle,
                style: pw.TextStyle(
                  font: font.base,
                  fontSize: 9.2,
                  color: slate,
                ),
              ),
            ],
          ],
        ),
      ),
      pw.SizedBox(height: 10),

      // Faixa de legenda horizontal com barras verticais por região
      pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        decoration: pw.BoxDecoration(
          border: pw.Border(
            top: pw.BorderSide(color: borderColor, width: 0.8),
            bottom: pw.BorderSide(color: borderColor, width: 0.8),
          ),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [for (final reg in doc.regions) _legendChip(reg, font)],
        ),
      ),
      pw.SizedBox(height: 10),

      // Cabeçalho azul-marinho da tabela (página 1)
      _buildOriginalTableHeader(doc, font, navy, borderColor),
    ];

    for (final sec in sections) {
      if (doc.showWeekDividers) {
        widgets.add(
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 4.5,
            ),
            decoration: pw.BoxDecoration(
              color: weekBg,
              border: pw.Border(
                left: pw.BorderSide(color: borderColor, width: 0.6),
                right: pw.BorderSide(color: borderColor, width: 0.6),
                bottom: pw.BorderSide(color: borderColor, width: 0.6),
              ),
            ),
            child: pw.Center(
              child: TicunaPdfTextRenderer.text(
                sec.headerLabel,
                style: pw.TextStyle(
                  font: font.bold,
                  fontSize: 8.6,
                  fontWeight: pw.FontWeight.bold,
                  color: navy,
                ),
              ),
            ),
          ),
        );
      }

      final rows = <pw.TableRow>[];
      for (var i = 0; i < sec.entries.length; i++) {
        final entry = sec.entries[i];
        final reg = FieldSchedulePresets.resolveRegion(
          doc.regions,
          entry.regionId,
        );
        final regColor = _hex(
          entry.regionColorHex.isNotEmpty ? entry.regionColorHex : reg.colorHex,
          PdfColor.fromInt(0xFF2563EB),
        );
        final rowBg = _rowBackground(entry, i);
        final (wdUpper, dayNum) = _splitDayParts(entry);
        final (actPrimary, actSecondary) = _orderedActivityLines(doc, entry);
        final (locPrimary, locSecondary) = _orderedLocationLines(doc, entry);
        final tagColor = _tagForeground(
          entry,
          entry.isHolidayOrSpecial ? PdfColor.fromInt(0xFFB45309) : regColor,
        );

        rows.add(
          pw.TableRow(
            decoration: pw.BoxDecoration(color: rowBg),
            children: [
              // Coluna 1: NGUNEÜ̃ DIA (TERÇA \n 8)
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 5,
                  vertical: 5,
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Text(
                      wdUpper,
                      style: pw.TextStyle(
                        font: font.base,
                        fontSize: 6.8,
                        color: slate,
                      ),
                    ),
                    if (dayNum.isNotEmpty)
                      pw.Text(
                        dayNum,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 9.2,
                          fontWeight: pw.FontWeight.bold,
                          color: entry.isHolidayOrSpecial
                              ? tagColor
                              : PdfColor.fromInt(0xFF0F172A),
                        ),
                      ),
                    if (entry.subLabel.trim().isNotEmpty) ...[
                      pw.SizedBox(height: 1.5),
                      TicunaPdfTextRenderer.text(
                        entry.subLabel,
                        textAlign: pw.TextAlign.center,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 6.0,
                          color: tagColor,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              // Coluna 2: ORA HORÁRIO
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 5,
                ),
                child: pw.Text(
                  entry.time,
                  style: pw.TextStyle(
                    font: font.bold,
                    fontSize: 8.5,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColor.fromInt(0xFF0F172A),
                  ),
                ),
              ),
              // Coluna 3: PURACÜ ATIVIDADE (tarja lateral colorida + Região: + Ticuna + (PT))
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 5,
                ),
                child: pw.Container(
                  decoration: pw.BoxDecoration(
                    border: pw.Border(
                      left: pw.BorderSide(color: regColor, width: 2.6),
                    ),
                  ),
                  padding: const pw.EdgeInsets.only(left: 5),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      TicunaPdfTextRenderer.richRuns(
                        [
                          (
                            text:
                                '${entry.regionName.isNotEmpty ? entry.regionName : reg.name}: ',
                            bold: true,
                            italic: false,
                            underline: false,
                          ),
                          (
                            text: actPrimary,
                            bold: false,
                            italic: false,
                            underline: false,
                          ),
                        ],
                        fonts: font,
                        fontSize: 8.1,
                        color: PdfColor.fromInt(0xFF0F172A),
                        lineSpacing: 1.4,
                      ),
                      if (actSecondary.isNotEmpty) ...[
                        pw.SizedBox(height: 1.5),
                        TicunaPdfTextRenderer.text(
                          entry.highlightBadge.trim().isNotEmpty &&
                                  !entry.highlightBadge.toLowerCase().contains(
                                    'feriado',
                                  )
                              ? '$actSecondary  ${entry.highlightBadge.trim()}'
                              : actSecondary,
                          style: pw.TextStyle(
                            font: font.base,
                            fontSize: 7.4,
                            color: slate,
                          ),
                        ),
                      ],
                      if (entry.highlightBadge.trim().isNotEmpty &&
                          (entry.highlightBadge.toLowerCase().contains(
                                'feriado',
                              ) ||
                              entry.tagColorHex.trim().isNotEmpty ||
                              actSecondary.isEmpty)) ...[
                        pw.SizedBox(height: 2),
                        pw.Container(
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1.2,
                          ),
                          decoration: pw.BoxDecoration(
                            color: _tint(tagColor, 0.84),
                            borderRadius: pw.BorderRadius.circular(3),
                          ),
                          child: TicunaPdfTextRenderer.text(
                            entry.highlightBadge,
                            style: pw.TextStyle(
                              font: font.bold,
                              fontSize: 6.4,
                              color: tagColor,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              // Coluna 4: NGETÁ LOCAL (SAÍDA)
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 5,
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    TicunaPdfTextRenderer.text(
                      locPrimary,
                      style: pw.TextStyle(
                        font: font.bold,
                        fontSize: 8.0,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColor.fromInt(0xFF0F172A),
                      ),
                    ),
                    if (locSecondary.isNotEmpty) ...[
                      pw.SizedBox(height: 1),
                      TicunaPdfTextRenderer.text(
                        locSecondary,
                        style: pw.TextStyle(
                          font: font.base,
                          fontSize: 7.3,
                          color: slate,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              // Coluna 5: NAMAÃ CUÁ'CÜ DIRIGENTE
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 5,
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    TicunaPdfTextRenderer.text(
                      entry.conductor,
                      style: pw.TextStyle(
                        font: font.bold,
                        fontSize: 8.1,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColor.fromInt(0xFF0F172A),
                      ),
                    ),
                    if (entry.note.trim().isNotEmpty)
                      TicunaPdfTextRenderer.text(
                        entry.note,
                        style: pw.TextStyle(
                          font: font.italic,
                          fontSize: 6.9,
                          color: slate,
                        ),
                      ),
                  ],
                ),
              ),
              // Coluna 6: MAPAPANE TERRITÓRIO
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 5,
                ),
                child: entry.territory.trim().isNotEmpty
                    ? TicunaPdfTextRenderer.text(
                        entry.territory.trim(),
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 7.8,
                          fontWeight: pw.FontWeight.bold,
                          color: navy,
                        ),
                      )
                    : pw.SizedBox.shrink(),
              ),
            ],
          ),
        );
      }

      widgets.add(
        pw.Table(
          border: pw.TableBorder(
            left: pw.BorderSide(color: borderColor, width: 0.6),
            right: pw.BorderSide(color: borderColor, width: 0.6),
            bottom: pw.BorderSide(color: borderColor, width: 0.6),
            horizontalInside: pw.BorderSide(color: borderColor, width: 0.5),
          ),
          columnWidths: const {
            0: pw.FlexColumnWidth(0.90),
            1: pw.FlexColumnWidth(0.76),
            2: pw.FlexColumnWidth(2.70),
            3: pw.FlexColumnWidth(1.52),
            4: pw.FlexColumnWidth(1.12),
            5: pw.FlexColumnWidth(1.00),
          },
          children: rows,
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
          width: dotOnly ? 6.5 : 2.5,
          height: dotOnly ? 6.5 : 10.5,
          decoration: pw.BoxDecoration(
            color: c,
            borderRadius: dotOnly ? pw.BorderRadius.circular(3.5) : null,
          ),
        ),
        pw.SizedBox(width: 5),
        pw.Text(
          reg.name,
          style: pw.TextStyle(
            font: font.bold,
            fontSize: 8.2,
            fontWeight: pw.FontWeight.bold,
            color: c,
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // ESTILO 2 — EDITORIAL MODERNO (MINIMALISTA & ESCANEÁVEL)
  // ===========================================================================

  static List<pw.Widget> _buildModernEditorial(
    FieldScheduleDocument doc,
    List<_WeekSection> sections,
    OfficialPdfFontBundle font,
  ) {
    final primary = PdfColor.fromInt(0xFF0F172A);
    final accent = PdfColor.fromInt(0xFF0284C7);
    final hairline = PdfColor.fromInt(0xFFE2E8F0);
    final slate = PdfColor.fromInt(0xFF475569);

    final widgets = <pw.Widget>[
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                TicunaPdfTextRenderer.text(
                  doc.eyebrow,
                  style: pw.TextStyle(
                    font: font.bold,
                    fontSize: 7.4,
                    color: accent,
                    letterSpacing: 0.8,
                  ),
                ),
                pw.SizedBox(height: 3),
                TicunaPdfTextRenderer.text(
                  doc.mainHeading,
                  style: pw.TextStyle(
                    font: font.bold,
                    fontSize: 19,
                    color: primary,
                  ),
                ),
                if (doc.congregationSubtitle.trim().isNotEmpty)
                  TicunaPdfTextRenderer.text(
                    doc.congregationSubtitle,
                    style: pw.TextStyle(
                      font: font.base,
                      fontSize: 9.2,
                      color: slate,
                    ),
                  ),
              ],
            ),
          ),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromInt(0xFFF1F5F9),
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                for (final r in doc.regions)
                  _legendChip(r, font, dotOnly: true),
              ],
            ),
          ),
        ],
      ),
      pw.SizedBox(height: 6),
      pw.Divider(color: accent, thickness: 1.6),
      pw.SizedBox(height: 4),
    ];

    for (final sec in sections) {
      widgets.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 10, bottom: 5),
          child: pw.Row(
            children: [
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3,
                ),
                decoration: pw.BoxDecoration(
                  color: primary,
                  borderRadius: pw.BorderRadius.circular(12),
                ),
                child: TicunaPdfTextRenderer.text(
                  sec.headerLabel,
                  style: pw.TextStyle(
                    font: font.bold,
                    fontSize: 8.2,
                    color: PdfColors.white,
                  ),
                ),
              ),
              pw.SizedBox(width: 8),
              pw.Expanded(child: pw.Divider(color: hairline, thickness: 0.7)),
            ],
          ),
        ),
      );

      final rows = <pw.Widget>[];
      for (var i = 0; i < sec.entries.length; i++) {
        final e = sec.entries[i];
        final reg = FieldSchedulePresets.resolveRegion(doc.regions, e.regionId);
        final regColor = _hex(
          e.regionColorHex.isNotEmpty ? e.regionColorHex : reg.colorHex,
          accent,
        );
        final (wdUpper, dayNum) = _splitDayParts(e);
        final (actP, actS) = _orderedActivityLines(doc, e);
        final (locP, locS) = _orderedLocationLines(doc, e);
        final tagColor = _tagForeground(e, PdfColor.fromInt(0xFFB45309));

        rows.add(
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: pw.BoxDecoration(
              color: e.isHolidayOrSpecial
                  ? _rowBackground(e, i)
                  : (i.isOdd ? PdfColor.fromInt(0xFFFAFAFC) : PdfColors.white),
              border: pw.Border(
                bottom: pw.BorderSide(color: hairline, width: 0.5),
              ),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.SizedBox(
                  width: 58,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        '$wdUpper $dayNum',
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 8.0,
                          color: e.isHolidayOrSpecial ? tagColor : primary,
                        ),
                      ),
                      pw.Text(
                        e.time,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 8.8,
                          color: accent,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.Container(
                  width: 3,
                  height: 24,
                  margin: const pw.EdgeInsets.only(right: 8, top: 1),
                  decoration: pw.BoxDecoration(
                    color: regColor,
                    borderRadius: pw.BorderRadius.circular(1.5),
                  ),
                ),
                pw.Expanded(
                  flex: 3,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      TicunaPdfTextRenderer.richRuns(
                        [
                          (
                            text: '${reg.name} · ',
                            bold: true,
                            italic: false,
                            underline: false,
                          ),
                          (
                            text: actP,
                            bold: true,
                            italic: false,
                            underline: false,
                          ),
                        ],
                        fonts: font,
                        fontSize: 8.2,
                        color: primary,
                      ),
                      if (actS.isNotEmpty)
                        TicunaPdfTextRenderer.text(
                          actS,
                          style: pw.TextStyle(
                            font: font.base,
                            fontSize: 7.4,
                            color: slate,
                          ),
                        ),
                      if (e.highlightBadge.trim().isNotEmpty ||
                          e.subLabel.trim().isNotEmpty)
                        pw.Padding(
                          padding: const pw.EdgeInsets.only(top: 2),
                          child: TicunaPdfTextRenderer.text(
                            e.highlightBadge.trim().isNotEmpty
                                ? e.highlightBadge
                                : e.subLabel,
                            style: pw.TextStyle(
                              font: font.bold,
                              fontSize: 6.8,
                              color: tagColor,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                pw.SizedBox(width: 8),
                pw.Expanded(
                  flex: 2,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      TicunaPdfTextRenderer.text(
                        locP,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 8.0,
                          color: primary,
                        ),
                      ),
                      if (locS.isNotEmpty)
                        TicunaPdfTextRenderer.text(
                          locS,
                          style: pw.TextStyle(
                            font: font.base,
                            fontSize: 7.2,
                            color: slate,
                          ),
                        ),
                    ],
                  ),
                ),
                pw.SizedBox(width: 8),
                pw.SizedBox(
                  width: 98,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      TicunaPdfTextRenderer.text(
                        e.conductor,
                        textAlign: pw.TextAlign.right,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 8.0,
                          color: primary,
                        ),
                      ),
                      if (e.territory.trim().isNotEmpty)
                        pw.Container(
                          margin: const pw.EdgeInsets.only(top: 2),
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: pw.BoxDecoration(
                            color: _tint(regColor, 0.88),
                            borderRadius: pw.BorderRadius.circular(4),
                          ),
                          child: TicunaPdfTextRenderer.text(
                            e.territory,
                            style: pw.TextStyle(
                              font: font.bold,
                              fontSize: 7.1,
                              color: regColor,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      }

      widgets.add(
        pw.Container(
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: hairline, width: 0.7),
            borderRadius: pw.BorderRadius.circular(6),
          ),
          child: pw.Column(children: rows),
        ),
      );
    }

    return widgets;
  }

  // ===========================================================================
  // ESTILO 3 — PAINEL DE MURAL COMPACTO & NÍTIDO
  // ===========================================================================

  static List<pw.Widget> _buildBulletinGrid(
    FieldScheduleDocument doc,
    List<_WeekSection> sections,
    OfficialPdfFontBundle font,
  ) {
    final teal = PdfColor.fromInt(0xFF0F766E);
    final slate = PdfColor.fromInt(0xFF475569);
    final border = PdfColor.fromInt(0xFFCBD5E1);

    final widgets = <pw.Widget>[
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: pw.BoxDecoration(
          color: PdfColor.fromInt(0xFFF0FDFA),
          borderRadius: pw.BorderRadius.circular(6),
          border: pw.Border.all(color: teal, width: 0.9),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  TicunaPdfTextRenderer.text(
                    doc.mainHeading,
                    style: pw.TextStyle(
                      font: font.bold,
                      fontSize: 15,
                      color: teal,
                    ),
                  ),
                  if (doc.congregationSubtitle.trim().isNotEmpty)
                    TicunaPdfTextRenderer.text(
                      doc.congregationSubtitle,
                      style: pw.TextStyle(
                        font: font.base,
                        fontSize: 8.5,
                        color: slate,
                      ),
                    ),
                ],
              ),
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
      pw.SizedBox(height: 6),
    ];

    for (final sec in sections) {
      widgets.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 6, bottom: 2),
          child: pw.Text(
            sec.headerLabel.toUpperCase(),
            style: pw.TextStyle(
              font: font.bold,
              fontSize: 7.8,
              color: teal,
              letterSpacing: 0.5,
            ),
          ),
        ),
      );
      widgets.add(
        pw.Table(
          border: pw.TableBorder.all(color: border, width: 0.5),
          columnWidths: const {
            0: pw.FlexColumnWidth(0.85),
            1: pw.FlexColumnWidth(0.68),
            2: pw.FlexColumnWidth(2.65),
            3: pw.FlexColumnWidth(1.50),
            4: pw.FlexColumnWidth(1.05),
            5: pw.FlexColumnWidth(0.95),
          },
          children: [
            pw.TableRow(
              decoration: pw.BoxDecoration(color: teal),
              children: [
                _compactHdr('DIA', font),
                _compactHdr('HORA', font),
                _compactHdr('ATIVIDADE', font),
                _compactHdr('SAÍDA', font),
                _compactHdr('DIRIGENTE', font),
                _compactHdr('TERR.', font),
              ],
            ),
            for (var i = 0; i < sec.entries.length; i++)
              () {
                final e = sec.entries[i];
                final reg = FieldSchedulePresets.resolveRegion(
                  doc.regions,
                  e.regionId,
                );
                final regC = _hex(
                  e.regionColorHex.isNotEmpty ? e.regionColorHex : reg.colorHex,
                  teal,
                );
                final (wd, dn) = _splitDayParts(e);
                final (actP, actS) = _orderedActivityLines(doc, e);
                final (locP, locS) = _orderedLocationLines(doc, e);
                final tagC = _tagForeground(e, PdfColor.fromInt(0xFFB45309));

                return pw.TableRow(
                  decoration: pw.BoxDecoration(color: _rowBackground(e, i)),
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(3.5),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            '$wd $dn',
                            style: pw.TextStyle(
                              font: font.bold,
                              fontSize: 7.0,
                              color: e.isHolidayOrSpecial
                                  ? tagC
                                  : PdfColor.fromInt(0xFF0F172A),
                            ),
                          ),
                          if (e.highlightBadge.trim().isNotEmpty)
                            TicunaPdfTextRenderer.text(
                              e.highlightBadge,
                              style: pw.TextStyle(
                                font: font.bold,
                                fontSize: 6.0,
                                color: tagC,
                              ),
                            ),
                        ],
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(3.5),
                      child: pw.Text(
                        e.time,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 7.2,
                          color: regC,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(3.5),
                      child: TicunaPdfTextRenderer.text(
                        actS.isNotEmpty
                            ? '${reg.name}: $actP $actS'
                            : '${reg.name}: $actP',
                        style: pw.TextStyle(
                          font: font.base,
                          fontSize: 7.1,
                          color: PdfColor.fromInt(0xFF0F172A),
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(3.5),
                      child: TicunaPdfTextRenderer.text(
                        locS.isNotEmpty ? '$locP $locS' : locP,
                        style: pw.TextStyle(
                          font: font.base,
                          fontSize: 7.0,
                          color: slate,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(3.5),
                      child: TicunaPdfTextRenderer.text(
                        e.conductor,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 7.1,
                          color: PdfColor.fromInt(0xFF0F172A),
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(3.5),
                      child: TicunaPdfTextRenderer.text(
                        e.territory,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 7.1,
                          color: teal,
                        ),
                      ),
                    ),
                  ],
                );
              }(),
          ],
        ),
      );
    }

    return widgets;
  }

  static pw.Widget _compactHdr(String t, OfficialPdfFontBundle font) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3.5),
        child: pw.Text(
          t,
          style: pw.TextStyle(
            font: font.bold,
            fontSize: 6.8,
            color: PdfColors.white,
          ),
        ),
      );

  // ===========================================================================
  // ESTILO 4 — CARTÕES DIÁRIOS ELEGANTES (CELULAR & WHATSAPP)
  // ===========================================================================

  static List<pw.Widget> _buildDailyCards(
    FieldScheduleDocument doc,
    List<_WeekSection> sections,
    OfficialPdfFontBundle font,
  ) {
    final indigo = PdfColor.fromInt(0xFF3730A3);
    final hairline = PdfColor.fromInt(0xFFE2E8F0);
    final slate = PdfColor.fromInt(0xFF475569);

    final widgets = <pw.Widget>[
      pw.Container(
        padding: const pw.EdgeInsets.all(11),
        decoration: pw.BoxDecoration(
          gradient: pw.LinearGradient(
            colors: [indigo, PdfColor.fromInt(0xFF1E40AF)],
          ),
          borderRadius: pw.BorderRadius.circular(8),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  TicunaPdfTextRenderer.text(
                    doc.mainHeading,
                    style: pw.TextStyle(
                      font: font.bold,
                      fontSize: 16.5,
                      color: PdfColors.white,
                    ),
                  ),
                  if (doc.congregationSubtitle.trim().isNotEmpty)
                    TicunaPdfTextRenderer.text(
                      doc.congregationSubtitle,
                      style: pw.TextStyle(
                        font: font.base,
                        fontSize: 8.8,
                        color: PdfColor.fromInt(0xFFE0E7FF),
                      ),
                    ),
                ],
              ),
            ),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 5,
              ),
              decoration: pw.BoxDecoration(
                color: PdfColors.white,
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Wrap(
                spacing: 8,
                children: [
                  for (final r in doc.regions)
                    _legendChip(r, font, dotOnly: true),
                ],
              ),
            ),
          ],
        ),
      ),
      pw.SizedBox(height: 8),
    ];

    for (final sec in sections) {
      widgets.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 6, bottom: 4),
          child: TicunaPdfTextRenderer.text(
            sec.headerLabel,
            style: pw.TextStyle(font: font.bold, fontSize: 9.2, color: indigo),
          ),
        ),
      );

      final byDay = <String, List<FieldScheduleEntry>>{};
      for (final e in sec.entries) {
        byDay.putIfAbsent(e.dateIso, () => []).add(e);
      }

      for (final dayEntries in byDay.values) {
        final first = dayEntries.first;
        final (wdUpper, dayNum) = _splitDayParts(first);
        final tagColor = _tagForeground(first, PdfColor.fromInt(0xFFB45309));
        final dayBg = first.isHolidayOrSpecial
            ? _rowBackground(first, 0)
            : PdfColor.fromInt(0xFFF8FAFC);

        widgets.add(
          pw.Container(
            margin: const pw.EdgeInsets.only(bottom: 6),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: hairline, width: 0.7),
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                // Badge lateral do dia
                pw.Container(
                  width: 68,
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 7,
                  ),
                  decoration: pw.BoxDecoration(
                    color: dayBg,
                    borderRadius: const pw.BorderRadius.only(
                      topLeft: pw.Radius.circular(5),
                      bottomLeft: pw.Radius.circular(5),
                    ),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      pw.Text(
                        wdUpper,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 6.8,
                          color: slate,
                        ),
                      ),
                      pw.Text(
                        dayNum,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 13.5,
                          color: first.isHolidayOrSpecial ? tagColor : indigo,
                        ),
                      ),
                      if (first.highlightBadge.trim().isNotEmpty ||
                          first.subLabel.trim().isNotEmpty)
                        TicunaPdfTextRenderer.text(
                          first.highlightBadge.trim().isNotEmpty
                              ? first.highlightBadge
                              : first.subLabel,
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(
                            font: font.bold,
                            fontSize: 6.1,
                            color: tagColor,
                          ),
                        ),
                    ],
                  ),
                ),
                pw.Expanded(
                  child: pw.Column(
                    children: [
                      for (var i = 0; i < dayEntries.length; i++)
                        () {
                          final e = dayEntries[i];
                          final reg = FieldSchedulePresets.resolveRegion(
                            doc.regions,
                            e.regionId,
                          );
                          final regC = _hex(
                            e.regionColorHex.isNotEmpty
                                ? e.regionColorHex
                                : reg.colorHex,
                            indigo,
                          );
                          final (actP, actS) = _orderedActivityLines(doc, e);
                          final (locP, locS) = _orderedLocationLines(doc, e);

                          return pw.Container(
                            padding: const pw.EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: pw.BoxDecoration(
                              border: i == 0
                                  ? null
                                  : pw.Border(
                                      top: pw.BorderSide(
                                        color: hairline,
                                        width: 0.45,
                                      ),
                                    ),
                            ),
                            child: pw.Row(
                              crossAxisAlignment: pw.CrossAxisAlignment.start,
                              children: [
                                pw.Container(
                                  width: 44,
                                  padding: const pw.EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 2,
                                  ),
                                  decoration: pw.BoxDecoration(
                                    color: _tint(regC, 0.88),
                                    borderRadius: pw.BorderRadius.circular(4),
                                  ),
                                  child: pw.Center(
                                    child: pw.Text(
                                      e.time,
                                      style: pw.TextStyle(
                                        font: font.bold,
                                        fontSize: 7.8,
                                        color: regC,
                                      ),
                                    ),
                                  ),
                                ),
                                pw.SizedBox(width: 7),
                                pw.Expanded(
                                  flex: 3,
                                  child: pw.Column(
                                    crossAxisAlignment:
                                        pw.CrossAxisAlignment.start,
                                    children: [
                                      TicunaPdfTextRenderer.text(
                                        '${reg.name}: $actP',
                                        style: pw.TextStyle(
                                          font: font.bold,
                                          fontSize: 7.9,
                                          color: PdfColor.fromInt(0xFF0F172A),
                                        ),
                                      ),
                                      if (actS.isNotEmpty)
                                        TicunaPdfTextRenderer.text(
                                          actS,
                                          style: pw.TextStyle(
                                            font: font.base,
                                            fontSize: 7.1,
                                            color: slate,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                pw.SizedBox(width: 6),
                                pw.Expanded(
                                  flex: 2,
                                  child: pw.Column(
                                    crossAxisAlignment:
                                        pw.CrossAxisAlignment.end,
                                    children: [
                                      TicunaPdfTextRenderer.text(
                                        locP,
                                        textAlign: pw.TextAlign.right,
                                        style: pw.TextStyle(
                                          font: font.bold,
                                          fontSize: 7.5,
                                          color: PdfColor.fromInt(0xFF1E293B),
                                        ),
                                      ),
                                      TicunaPdfTextRenderer.text(
                                        [
                                          if (locS.isNotEmpty) locS,
                                          e.conductor,
                                          if (e.territory.trim().isNotEmpty)
                                            e.territory,
                                        ].join(' · '),
                                        textAlign: pw.TextAlign.right,
                                        style: pw.TextStyle(
                                          font: font.base,
                                          fontSize: 7.0,
                                          color: slate,
                                        ),
                                      ),
                                    ],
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
          ),
        );
      }
    }

    return widgets;
  }

  // ===========================================================================
  // ESTILO 5 — ALTO CONTRASTE PARA CAMPO & LUZ DO SOL
  // ===========================================================================

  static List<pw.Widget> _buildHighContrastOutdoor(
    FieldScheduleDocument doc,
    List<_WeekSection> sections,
    OfficialPdfFontBundle font,
  ) {
    final black = PdfColor.fromInt(0xFF090D16);
    final widgets = <pw.Widget>[
      pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.all(11),
        decoration: pw.BoxDecoration(
          color: black,
          borderRadius: pw.BorderRadius.circular(4),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            TicunaPdfTextRenderer.text(
              doc.mainHeading,
              style: pw.TextStyle(
                font: font.bold,
                fontSize: 16.5,
                color: PdfColors.white,
              ),
            ),
            if (doc.congregationSubtitle.trim().isNotEmpty)
              TicunaPdfTextRenderer.text(
                doc.congregationSubtitle,
                style: pw.TextStyle(
                  font: font.bold,
                  fontSize: 9.0,
                  color: PdfColor.fromInt(0xFFFDE047),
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
          margin: const pw.EdgeInsets.only(top: 7, bottom: 2),
          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: pw.BoxDecoration(
            color: PdfColor.fromInt(0xFFE2E8F0),
            border: pw.Border.all(color: black, width: 1.0),
          ),
          child: TicunaPdfTextRenderer.text(
            sec.headerLabel.toUpperCase(),
            style: pw.TextStyle(font: font.bold, fontSize: 8.8, color: black),
          ),
        ),
      );
      widgets.add(
        pw.Table(
          border: pw.TableBorder.all(color: black, width: 0.9),
          columnWidths: const {
            0: pw.FlexColumnWidth(0.95),
            1: pw.FlexColumnWidth(0.74),
            2: pw.FlexColumnWidth(2.65),
            3: pw.FlexColumnWidth(1.50),
            4: pw.FlexColumnWidth(1.08),
            5: pw.FlexColumnWidth(0.98),
          },
          children: [
            for (var i = 0; i < sec.entries.length; i++)
              () {
                final e = sec.entries[i];
                final reg = FieldSchedulePresets.resolveRegion(
                  doc.regions,
                  e.regionId,
                );
                final regC = _hex(
                  e.regionColorHex.isNotEmpty ? e.regionColorHex : reg.colorHex,
                  black,
                );
                final (wd, dn) = _splitDayParts(e);
                final (actP, actS) = _orderedActivityLines(doc, e);
                final (locP, locS) = _orderedLocationLines(doc, e);

                return pw.TableRow(
                  decoration: pw.BoxDecoration(color: _rowBackground(e, i)),
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(4.5),
                      child: pw.Text(
                        '$wd $dn',
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 8.2,
                          color: black,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(4.5),
                      child: pw.Text(
                        e.time,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 8.4,
                          color: regC,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(4.5),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          TicunaPdfTextRenderer.text(
                            '${reg.name}: $actP',
                            style: pw.TextStyle(
                              font: font.bold,
                              fontSize: 8.2,
                              color: black,
                            ),
                          ),
                          if (actS.isNotEmpty)
                            TicunaPdfTextRenderer.text(
                              actS,
                              style: pw.TextStyle(
                                font: font.base,
                                fontSize: 7.4,
                                color: black,
                              ),
                            ),
                        ],
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(4.5),
                      child: TicunaPdfTextRenderer.text(
                        locS.isNotEmpty ? '$locP\n$locS' : locP,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 8.0,
                          color: black,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(4.5),
                      child: TicunaPdfTextRenderer.text(
                        e.conductor,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 8.2,
                          color: black,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(4.5),
                      child: TicunaPdfTextRenderer.text(
                        e.territory,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: 8.2,
                          color: black,
                        ),
                      ),
                    ),
                  ],
                );
              }(),
          ],
        ),
      );
    }

    return widgets;
  }

  // ===========================================================================
  // ESTILO 6 — CLÁSSICO EDITORIAL SERIFADO
  // ===========================================================================

  static List<pw.Widget> _buildMinimalistSerif(
    FieldScheduleDocument doc,
    List<_WeekSection> sections,
    OfficialPdfFontBundle sansFont,
    OfficialPdfFontBundle serifFont,
  ) {
    final ink = PdfColor.fromInt(0xFF0F172A);
    final hairline = PdfColor.fromInt(0xFFCBD5E1);
    final slate = PdfColor.fromInt(0xFF475569);

    final widgets = <pw.Widget>[
      pw.Center(
        child: pw.Column(
          children: [
            TicunaPdfTextRenderer.text(
              doc.eyebrow,
              style: pw.TextStyle(
                font: sansFont.bold,
                fontSize: 7.5,
                letterSpacing: 1.0,
                color: slate,
              ),
            ),
            pw.SizedBox(height: 4),
            TicunaPdfTextRenderer.text(
              doc.mainHeading,
              style: pw.TextStyle(
                font: serifFont.bold,
                fontSize: 19,
                color: ink,
              ),
            ),
            if (doc.congregationSubtitle.trim().isNotEmpty)
              TicunaPdfTextRenderer.text(
                doc.congregationSubtitle,
                style: pw.TextStyle(
                  font: serifFont.italic,
                  fontSize: 10.2,
                  color: slate,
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
          child: TicunaPdfTextRenderer.text(
            sec.headerLabel,
            style: pw.TextStyle(
              font: serifFont.boldItalic,
              fontSize: 10.2,
              color: ink,
            ),
          ),
        ),
      );
      widgets.add(
        pw.Table(
          border: pw.TableBorder(
            top: pw.BorderSide(color: ink, width: 0.8),
            bottom: pw.BorderSide(color: ink, width: 0.8),
            horizontalInside: pw.BorderSide(color: hairline, width: 0.45),
          ),
          columnWidths: const {
            0: pw.FlexColumnWidth(0.90),
            1: pw.FlexColumnWidth(0.72),
            2: pw.FlexColumnWidth(2.65),
            3: pw.FlexColumnWidth(1.52),
            4: pw.FlexColumnWidth(1.12),
            5: pw.FlexColumnWidth(1.00),
          },
          children: [
            for (var i = 0; i < sec.entries.length; i++)
              () {
                final e = sec.entries[i];
                final reg = FieldSchedulePresets.resolveRegion(
                  doc.regions,
                  e.regionId,
                );
                final regC = _hex(
                  e.regionColorHex.isNotEmpty ? e.regionColorHex : reg.colorHex,
                  ink,
                );
                final (wd, dn) = _splitDayParts(e);
                final (actP, actS) = _orderedActivityLines(doc, e);
                final (locP, locS) = _orderedLocationLines(doc, e);

                return pw.TableRow(
                  decoration: pw.BoxDecoration(color: _rowBackground(e, i)),
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4.5,
                      ),
                      child: pw.Text(
                        '$wd $dn',
                        style: pw.TextStyle(
                          font: serifFont.bold,
                          fontSize: 7.8,
                          color: ink,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4.5,
                      ),
                      child: pw.Text(
                        e.time,
                        style: pw.TextStyle(
                          font: sansFont.bold,
                          fontSize: 7.8,
                          color: regC,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4.5,
                      ),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          TicunaPdfTextRenderer.text(
                            '${reg.name}: $actP',
                            style: pw.TextStyle(
                              font: serifFont.bold,
                              fontSize: 8.1,
                              color: ink,
                            ),
                          ),
                          if (actS.isNotEmpty)
                            TicunaPdfTextRenderer.text(
                              actS,
                              style: pw.TextStyle(
                                font: serifFont.italic,
                                fontSize: 7.4,
                                color: slate,
                              ),
                            ),
                        ],
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4.5,
                      ),
                      child: TicunaPdfTextRenderer.text(
                        locS.isNotEmpty ? '$locP\n$locS' : locP,
                        style: pw.TextStyle(
                          font: serifFont.base,
                          fontSize: 7.8,
                          color: ink,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4.5,
                      ),
                      child: TicunaPdfTextRenderer.text(
                        e.conductor,
                        style: pw.TextStyle(
                          font: serifFont.bold,
                          fontSize: 8.0,
                          color: ink,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4.5,
                      ),
                      child: TicunaPdfTextRenderer.text(
                        e.territory,
                        style: pw.TextStyle(
                          font: sansFont.bold,
                          fontSize: 7.8,
                          color: ink,
                        ),
                      ),
                    ),
                  ],
                );
              }(),
          ],
        ),
      );
    }

    return widgets;
  }

  static pw.Widget _buildBottomIllustrations(
    pw.MemoryImage? studyImg,
    pw.MemoryImage? tplImg,
    OfficialPdfFontBundle font,
  ) {
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly,
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        if (studyImg != null)
          pw.SizedBox(
            width: 190,
            height: 112,
            child: pw.Image(studyImg, fit: pw.BoxFit.contain),
          )
        else
          _fallbackVectorIllustration(isCart: false, font: font),
        if (tplImg != null)
          pw.SizedBox(
            width: 190,
            height: 112,
            child: pw.Image(tplImg, fit: pw.BoxFit.contain),
          )
        else
          _fallbackVectorIllustration(isCart: true, font: font),
      ],
    );
  }

  static pw.Widget _fallbackVectorIllustration({
    required bool isCart,
    required OfficialPdfFontBundle font,
  }) {
    final light = PdfColor.fromInt(0xFFF1F5F9);
    return pw.Container(
      width: 175,
      height: 82,
      padding: const pw.EdgeInsets.all(8),
      decoration: pw.BoxDecoration(
        color: light,
        borderRadius: pw.BorderRadius.circular(8),
        border: pw.Border.all(color: PdfColor.fromInt(0xFFCBD5E1), width: 0.6),
      ),
      child: pw.SvgImage(
        svg: isCart
            ? '<svg viewBox="0 0 120 70" xmlns="http://www.w3.org/2000/svg">'
                  '<rect x="52" y="10" width="26" height="44" rx="2" fill="#1E3A8A"/>'
                  '<rect x="56" y="15" width="18" height="10" fill="#38BDF8"/>'
                  '<rect x="56" y="29" width="8" height="11" fill="#FDE047"/>'
                  '<rect x="66" y="29" width="8" height="11" fill="#A7F3D0"/>'
                  '<circle cx="57" cy="58" r="4" fill="#0F172A"/>'
                  '<circle cx="73" cy="58" r="4" fill="#0F172A"/>'
                  '<circle cx="34" cy="20" r="6" fill="#0D9488"/>'
                  '<path d="M25 56 L28 30 L40 30 L43 56 Z" fill="#0D9488"/>'
                  '</svg>'
            : '<svg viewBox="0 0 120 70" xmlns="http://www.w3.org/2000/svg">'
                  '<rect x="14" y="48" width="92" height="6" rx="2" fill="#94A3B8"/>'
                  '<circle cx="40" cy="20" r="6" fill="#1E3A8A"/>'
                  '<path d="M29 48 L33 29 L47 29 L51 48 Z" fill="#1E3A8A"/>'
                  '<circle cx="80" cy="20" r="6" fill="#0D9488"/>'
                  '<path d="M69 48 L73 29 L87 29 L91 48 Z" fill="#0D9488"/>'
                  '<path d="M51 39 L60 42 L69 39 L69 47 L60 50 L51 47 Z" fill="#FDE68A" stroke="#1E3A8A" stroke-width="1"/>'
                  '</svg>',
      ),
    );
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
        TicunaPdfTextRenderer.text(
          '${doc.mainHeading} · ${doc.congregationSubtitle}',
          style: pw.TextStyle(
            font: sans.base,
            fontSize: 7.5,
            color: PdfColor.fromInt(0xFF64748B),
          ),
        ),
        pw.Text(
          'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
          style: pw.TextStyle(
            font: sans.base,
            fontSize: 7.5,
            color: PdfColor.fromInt(0xFF475569),
          ),
        ),
      ],
    );
  }
}
