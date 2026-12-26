import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../ticuna/services/ticuna_pdf_text_renderer.dart';
import '../ticuna/ticuna_unicode_helper.dart';
import 'field_schedule_models.dart';
import 'field_schedule_presets.dart';
import 'field_schedule_template_models.dart';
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
    FieldSchedulePdfTemplate? overrideTemplate,
  }) async {
    final activeTemplate =
        overrideTemplate ?? _resolveBuiltInTemplate(overrideStyle, doc.styleId);
    final style = overrideStyle ?? FieldSchedulePdfStyle.fromId(doc.styleId);
    final requestedFontId = activeTemplate?.typography.fontId ?? 'noto_sans';
    final sansBundle = await OfficialDocFonts.loadPdfBundle(requestedFontId);
    final caladeaBundle = await OfficialDocFonts.loadPdfBundle('caladea');
    final bodyBundle = switch (style) {
      FieldSchedulePdfStyle.minimalistTypographic when activeTemplate == null =>
        caladeaBundle,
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

    if (activeTemplate != null) {
      final payload = FieldScheduleRenderPayload.fromDocument(doc);
      _addConfigurableMultiPageDocument(
        pdf,
        doc: doc,
        payload: payload,
        tpl: activeTemplate,
        font: sansBundle,
        studyImg: studyImg,
        tplImg: tplImg,
      );
      return pdf.save();
    }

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

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: margin,
        footer: (ctx) => _buildFooter(doc, style, ctx, sansBundle),
        build: (ctx) {
          final widgets = switch (style) {
            FieldSchedulePdfStyle.ticunaOfficialA4 ||
            FieldSchedulePdfStyle.ticunaOfficial => const <pw.Widget>[],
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

  static FieldSchedulePdfTemplate? _resolveBuiltInTemplate(
    FieldSchedulePdfStyle? overrideStyle,
    String styleId,
  ) {
    final targetId = overrideStyle?.id ?? styleId;
    if (targetId == FieldSchedulePdfStyle.ticunaOfficialA4.id) {
      return FieldSchedulePdfTemplate.officialA4Default();
    }
    if (targetId == FieldSchedulePdfStyle.ticunaOfficial.id) {
      return FieldSchedulePdfTemplate.wideCardMultiPage();
    }
    return null;
  }

  // ===========================================================================
  // MOTOR DECLARATIVO MULTI-PÁGINA (MODELO 1 OFICIAL A4 + MODELO 2 LARGO + CUSTOM)
  // ===========================================================================

  static ({PdfColor accent, PdfColor tagBg, PdfColor tagText})
  _paletteFromLegend(
    FieldScheduleLegendItem? legend,
    FieldScheduleTemplateColors c,
  ) {
    if (legend != null) {
      return (
        accent: _hex(legend.colorHex, PdfColor.fromInt(0xFF1D4ED8)),
        tagBg: _hex(legend.tagBgHex, PdfColor.fromInt(0xFFDBEAFE)),
        tagText: _hex(legend.tagTextHex, PdfColor.fromInt(0xFF1E40AF)),
      );
    }
    return (
      accent: PdfColor.fromInt(0xFF1D4ED8),
      tagBg: PdfColor.fromInt(0xFFDBEAFE),
      tagText: PdfColor.fromInt(0xFF1E40AF),
    );
  }

  static void _addConfigurableMultiPageDocument(
    pw.Document pdf, {
    required FieldScheduleDocument doc,
    required FieldScheduleRenderPayload payload,
    required FieldSchedulePdfTemplate tpl,
    required OfficialPdfFontBundle font,
    pw.MemoryImage? studyImg,
    pw.MemoryImage? tplImg,
  }) {
    final c = tpl.colors;
    final t = tpl.typography;
    final pageFmt = switch (tpl.pageFormat) {
      'wide_270_multipage' => const PdfPageFormat(
        270.0 * PdfPageFormat.mm,
        381.8 * PdfPageFormat.mm,
      ),
      'a4_landscape' => PdfPageFormat.a4.landscape,
      _ => PdfPageFormat.a4,
    };

    final pageBg = _hex(c.pageBgHex, PdfColor.fromInt(0xFFEEF2F8));
    final sheetBg = _hex(c.sheetBgHex, PdfColors.white);
    final tableBorder = _hex(c.tableBorderHex, PdfColor.fromInt(0xFFCBD6E6));
    final legendMap = <String, FieldScheduleLegendItem>{
      for (final l in payload.meta.legend) l.key: l,
    };

    final pageTheme = pw.PageTheme(
      pageFormat: pageFmt,
      margin: pw.EdgeInsets.fromLTRB(
        tpl.marginLeftMm * PdfPageFormat.mm,
        tpl.marginTopMm * PdfPageFormat.mm,
        tpl.marginRightMm * PdfPageFormat.mm,
        tpl.marginBottomMm * PdfPageFormat.mm,
      ),
      buildBackground: (ctx) =>
          pw.FullPage(ignoreMargins: true, child: pw.Container(color: pageBg)),
    );

    final printableWidth =
        pageFmt.width -
        (tpl.marginLeftMm + tpl.marginRightMm) * PdfPageFormat.mm;
    final isWideCard = tpl.pageFormat == 'wide_270_multipage';

    pdf.addPage(
      pw.MultiPage(
        pageTheme: pageTheme,
        maxPages: 30,
        header: (ctx) {
          if (ctx.pageNumber <= 1) return pw.SizedBox();
          return _buildTemplateTableHeader(tpl, font, topBorder: true);
        },
        footer: (ctx) {
          if (ctx.pagesCount <= 1) return pw.SizedBox();
          return pw.Padding(
            padding: const pw.EdgeInsets.only(top: 4),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.end,
              children: [
                pw.Text(
                  'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
                  style: pw.TextStyle(
                    font: font.weight500,
                    fontSize: 7.2,
                    color: PdfColor.fromInt(0xFF64748B),
                  ),
                ),
              ],
            ),
          );
        },
        build: (ctx) {
          final widgets = <pw.Widget>[];

          // 1. Cabeçalho principal (.header com gradiente + borda dourada)
          widgets.add(
            _buildTemplateHeaderBlock(
              payload: payload,
              tpl: tpl,
              font: font,
              isWideCard: isWideCard,
            ),
          );

          // 2. Barra de Meta (Semana opcional na Opção 2 + Legenda colorida)
          if (tpl.showMetaWeekBanner ||
              (tpl.showLegendBar && payload.meta.legend.isNotEmpty)) {
            widgets.add(
              pw.Container(
                padding: pw.EdgeInsets.symmetric(
                  horizontal: isWideCard ? 20 : 14,
                  vertical: isWideCard ? 10 : 7,
                ),
                decoration: pw.BoxDecoration(
                  color: _hex(c.footerBgHex, PdfColor.fromInt(0xFFF8FAFD)),
                  border: pw.Border(
                    left: pw.BorderSide(color: tableBorder, width: 1),
                    right: pw.BorderSide(color: tableBorder, width: 1),
                    bottom: pw.BorderSide(color: tableBorder, width: 1),
                  ),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    if (tpl.showMetaWeekBanner && payload.weeks.isNotEmpty) ...[
                      _buildWeekBannerPill(
                        payload.weeks.length == 1
                            ? payload.weeks.first.label
                            : 'Programação Completa · Semanas ${payload.weeks.first.weekIndex} a ${payload.weeks.last.weekIndex}',
                        payload.weeks.length == 1
                            ? payload.weeks.first.sublabel
                            : payload.meta.periodBadge,
                        font,
                        tpl: tpl,
                      ),
                      if (tpl.showLegendBar && payload.meta.legend.isNotEmpty)
                        pw.SizedBox(height: 8),
                    ],
                    if (tpl.showLegendBar && payload.meta.legend.isNotEmpty)
                      pw.Wrap(
                        alignment: pw.WrapAlignment.center,
                        spacing: isWideCard ? 10 : 7,
                        runSpacing: 4,
                        children: [
                          for (final leg in payload.meta.legend)
                            pw.Container(
                              padding: pw.EdgeInsets.symmetric(
                                horizontal: isWideCard ? 11 : 9,
                                vertical: isWideCard ? 3.5 : 2.5,
                              ),
                              decoration: pw.BoxDecoration(
                                color: PdfColors.white,
                                borderRadius: pw.BorderRadius.circular(7),
                                border: pw.Border.all(
                                  color: PdfColor.fromInt(0xFFDCE4F0),
                                  width: 1,
                                ),
                              ),
                              child: pw.Row(
                                mainAxisSize: pw.MainAxisSize.min,
                                children: [
                                  pw.Container(
                                    width: isWideCard ? 8.5 : 7.5,
                                    height: isWideCard ? 8.5 : 7.5,
                                    decoration: pw.BoxDecoration(
                                      color: _hex(
                                        leg.colorHex,
                                        PdfColor.fromInt(0xFF1D4ED8),
                                      ),
                                      shape: pw.BoxShape.circle,
                                    ),
                                  ),
                                  pw.SizedBox(width: 5.5),
                                  pw.Text(
                                    leg.label,
                                    style: pw.TextStyle(
                                      font: font.weight600,
                                      fontSize: t.legendPt,
                                      color: PdfColor.fromInt(0xFF334155),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            );
          }

          // 3. Cabeçalho da Tabela (Página 1; páginas 2+ repetem via MultiPage.header)
          widgets.add(_buildTemplateTableHeader(tpl, font, topBorder: false));

          // 4. Semanas & Dias (faixa .week-bar nunca órfã do 1º dia; linhas nunca partem ao meio)
          final weeks = payload.weeks;
          for (var wIdx = 0; wIdx < weeks.length; wIdx++) {
            final wk = weeks[wIdx];
            final isLastWeek = wIdx == weeks.length - 1;
            final showWeekBar =
                doc.showWeekDividers &&
                (weeks.length > 1 || tpl.showMetaWeekBanner == false);

            final weekBar = showWeekBar
                ? _buildTemplateWeekBar(wk, tpl, font)
                : null;

            if (wk.days.isEmpty) {
              if (weekBar != null) widgets.add(weekBar);
              continue;
            }

            // Cada dia com muitos horários é dividido em subgrupos <= 7 para jamais exceder 1 página
            for (var dIdx = 0; dIdx < wk.days.length; dIdx++) {
              final day = wk.days[dIdx];
              final isLastDayOfWeek = dIdx == wk.days.length - 1;
              final isLastOverallDay = isLastWeek && isLastDayOfWeek;
              final chunks = _chunkRows(day.rows, maxPerChunk: 5);

              for (var cIdx = 0; cIdx < chunks.length; cIdx++) {
                final chunkDay = FieldScheduleRenderDay(
                  dateIso: day.dateIso,
                  dayLabel: day.dayLabel,
                  dayNumber: cIdx == 0
                      ? day.dayNumber
                      : '${day.dayNumber} (cont.)',
                  isHoliday: day.isHoliday,
                  isScVisit: day.isScVisit,
                  specialBadge: cIdx == 0 ? day.specialBadge : '',
                  customBgHex: day.customBgHex,
                  customTagHex: day.customTagHex,
                  rows: chunks[cIdx],
                );
                final dayBlock = _buildTemplateDayBlock(
                  day: chunkDay,
                  daySeqIndex: dIdx,
                  isLastOverallDay:
                      isLastOverallDay && cIdx == chunks.length - 1,
                  tpl: tpl,
                  font: font,
                  legendMap: legendMap,
                );

                // Mantém .week-bar colado ao primeiro bloco do dia (pw.Inseparable impede MultiPage de deixar órfão)
                if (dIdx == 0 && cIdx == 0 && weekBar != null) {
                  widgets.add(
                    pw.Inseparable(
                      child: pw.Column(
                        mainAxisSize: pw.MainAxisSize.min,
                        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                        children: [weekBar, dayBlock],
                      ),
                    ),
                  );
                } else {
                  widgets.add(dayBlock);
                }
              }
            }
          }

          // Nota opcional adicional (footerNote)
          if (payload.footerNote.isNotEmpty) {
            widgets.add(
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: pw.BoxDecoration(
                  color: _hex(c.footerBgHex, PdfColor.fromInt(0xFFF8FAFC)),
                  border: pw.Border(
                    left: pw.BorderSide(color: tableBorder, width: 1),
                    right: pw.BorderSide(color: tableBorder, width: 1),
                    bottom: pw.BorderSide(color: tableBorder, width: 1),
                  ),
                ),
                child: TicunaPdfTextRenderer.text(
                  payload.footerNote,
                  style: pw.TextStyle(
                    font: font.base,
                    fontSize: 8.2,
                    color: _hex(c.footerTextHex, PdfColor.fromInt(0xFF475569)),
                  ),
                ),
              ),
            );
          }

          // 5. Bloco de Encerramento Unificado (.final-closing: break-inside: avoid)
          final hasIllust =
              tpl.showFooterIllustrations && doc.includeBottomIllustrations;
          final hasFooter = tpl.showFooterBar;
          if (hasIllust || hasFooter) {
            final artWidth =
                (printableWidth * (tpl.illustrationWidthPct / 100.0)).clamp(
                  220.0,
                  isWideCard ? 480.0 : 340.0,
                );
            widgets.add(
              pw.Inseparable(
                child: pw.Container(
                  decoration: pw.BoxDecoration(
                    color: sheetBg,
                    border: pw.Border(
                      left: pw.BorderSide(color: tableBorder, width: 1),
                      right: pw.BorderSide(color: tableBorder, width: 1),
                      bottom: pw.BorderSide(color: tableBorder, width: 1),
                    ),
                  ),
                  child: pw.Column(
                    mainAxisSize: pw.MainAxisSize.min,
                    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                    children: [
                      if (hasIllust)
                        pw.Padding(
                          padding: pw.EdgeInsets.symmetric(
                            horizontal: isWideCard ? 22 : 16,
                            vertical: isWideCard ? 12 : 7,
                          ),
                          child: pw.Center(
                            child: pw.SizedBox(
                              width: artWidth,
                              child: _buildBottomIllustrations(
                                studyImg,
                                tplImg,
                                font,
                                compact: !isWideCard,
                              ),
                            ),
                          ),
                        ),
                      if (hasFooter)
                        pw.Container(
                          padding: pw.EdgeInsets.symmetric(
                            horizontal: isWideCard ? 20 : 14,
                            vertical: isWideCard ? 9 : 7,
                          ),
                          decoration: pw.BoxDecoration(
                            color: _hex(
                              c.footerBgHex,
                              PdfColor.fromInt(0xFFF8FAFD),
                            ),
                            border: pw.Border(
                              top: pw.BorderSide(color: tableBorder, width: 1),
                            ),
                          ),
                          child: pw.Row(
                            mainAxisAlignment:
                                pw.MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: pw.CrossAxisAlignment.center,
                            children: [
                              pw.Flexible(
                                flex: 3,
                                child: TicunaPdfTextRenderer.text(
                                  payload.meta.footer.left,
                                  style: pw.TextStyle(
                                    font: font.weight500,
                                    fontSize: t.footerPt,
                                    color: _hex(
                                      c.footerTextHex,
                                      PdfColor.fromInt(0xFF475569),
                                    ),
                                  ),
                                ),
                              ),
                              pw.SizedBox(width: 8),
                              pw.Flexible(
                                flex: 4,
                                child: TicunaPdfTextRenderer.text(
                                  payload.meta.footer.center,
                                  textAlign: pw.TextAlign.center,
                                  style: pw.TextStyle(
                                    font: font.weight600,
                                    fontSize: t.footerPt,
                                    color: _hex(
                                      c.footerCenterTextHex,
                                      PdfColor.fromInt(0xFF1E293B),
                                    ),
                                  ),
                                ),
                              ),
                              pw.SizedBox(width: 8),
                              pw.Flexible(
                                flex: 3,
                                child: TicunaPdfTextRenderer.text(
                                  payload.meta.footer.right,
                                  textAlign: pw.TextAlign.right,
                                  style: pw.TextStyle(
                                    font: font.weight500,
                                    fontSize: t.footerPt,
                                    color: _hex(
                                      c.footerTextHex,
                                      PdfColor.fromInt(0xFF475569),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          }

          return widgets;
        },
      ),
    );
  }

  static List<List<FieldScheduleRenderRow>> _chunkRows(
    List<FieldScheduleRenderRow> rows, {
    int maxPerChunk = 7,
  }) {
    if (rows.isEmpty) return const [];
    if (rows.length <= maxPerChunk) return [rows];
    final out = <List<FieldScheduleRenderRow>>[];
    for (var i = 0; i < rows.length; i += maxPerChunk) {
      final end = (i + maxPerChunk) > rows.length
          ? rows.length
          : i + maxPerChunk;
      out.add(rows.sublist(i, end));
    }
    return out;
  }

  static pw.Widget _buildTemplateHeaderBlock({
    required FieldScheduleRenderPayload payload,
    required FieldSchedulePdfTemplate tpl,
    required OfficialPdfFontBundle font,
    required bool isWideCard,
  }) {
    final c = tpl.colors;
    final t = tpl.typography;
    final r = tpl.headerRadiusPt.clamp(0.0, 18.0);
    final pad = isWideCard
        ? const pw.EdgeInsets.fromLTRB(24, 18, 24, 15)
        : const pw.EdgeInsets.fromLTRB(18, 14, 18, 12);

    final innerHeader = pw.Column(
      mainAxisSize: pw.MainAxisSize.min,
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Container(
          padding: pad,
          decoration: pw.BoxDecoration(
            gradient: pw.LinearGradient(
              begin: pw.Alignment.topLeft,
              end: pw.Alignment.bottomRight,
              colors: [
                _hex(c.headerStartHex, PdfColor.fromInt(0xFF0F2342)),
                _hex(c.headerMidHex, PdfColor.fromInt(0xFF1B3B6F)),
                _hex(c.headerEndHex, PdfColor.fromInt(0xFF244C8A)),
              ],
              stops: const [0.0, 0.6, 1.0],
            ),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Expanded(
                    child: TicunaPdfTextRenderer.text(
                      payload.meta.eyebrow.toUpperCase(),
                      style: pw.TextStyle(
                        font: font.weight600,
                        fontSize: t.eyebrowPt,
                        color: _hex(c.eyebrowHex, PdfColor.fromInt(0xFFE8C988)),
                      ),
                    ),
                  ),
                  pw.SizedBox(width: 10),
                  pw.Container(
                    padding: pw.EdgeInsets.symmetric(
                      horizontal: isWideCard ? 13 : 10.5,
                      vertical: isWideCard ? 4 : 3,
                    ),
                    decoration: pw.BoxDecoration(
                      color: _hex(
                        c.dateChipBgHex,
                        PdfColor.fromInt(0xFF32548B),
                      ),
                      borderRadius: pw.BorderRadius.circular(7),
                      border: pw.Border.all(
                        color: _hex(
                          c.dateChipBorderHex,
                          PdfColor.fromInt(0xFF5D7EB3),
                        ),
                        width: 1,
                      ),
                    ),
                    child: pw.Text(
                      payload.meta.periodBadge,
                      style: pw.TextStyle(
                        font: font.weight600,
                        fontSize: t.dateChipPt,
                        color: PdfColors.white,
                      ),
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: isWideCard ? 7 : 5),
              TicunaPdfTextRenderer.text(
                payload.meta.title,
                style: pw.TextStyle(
                  font: font.bold,
                  fontSize: t.titlePt,
                  letterSpacing: 0.5,
                  color: _hex(c.titleHex, PdfColors.white),
                ),
              ),
              if (payload.meta.subtitle.trim().isNotEmpty) ...[
                pw.SizedBox(height: 3),
                TicunaPdfTextRenderer.text(
                  payload.meta.subtitle,
                  style: pw.TextStyle(
                    font: font.base,
                    fontSize: t.subtitlePt,
                    letterSpacing: 0.2,
                    color: _hex(c.subtitleHex, PdfColor.fromInt(0xFFD6E3F8)),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (tpl.headerBorderBottomPt > 0)
          pw.Container(
            height: tpl.headerBorderBottomPt,
            color: _hex(c.headerBorderHex, PdfColor.fromInt(0xFFD4A14A)),
          ),
      ],
    );

    if (r <= 0) return innerHeader;
    return pw.ClipRRect(
      horizontalRadius: r,
      verticalRadius: r,
      child: innerHeader,
    );
  }

  static pw.Widget _buildWeekBannerPill(
    String weekTitle,
    String rangeLabel,
    OfficialPdfFontBundle font, {
    FieldSchedulePdfTemplate? tpl,
  }) {
    final c = tpl?.colors ?? const FieldScheduleTemplateColors();
    final t = tpl?.typography ?? const FieldScheduleTemplateTypography();
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 18, vertical: 4.5),
      decoration: pw.BoxDecoration(
        color: _hex(c.weekBarBgHex, PdfColor.fromInt(0xFFEAF0FA)),
        borderRadius: pw.BorderRadius.circular(7.5),
        border: pw.Border.all(
          color: _hex(c.weekBarBorderHex, PdfColor.fromInt(0xFFC8D7EE)),
          width: 1,
        ),
      ),
      child: pw.Row(
        mainAxisSize: pw.MainAxisSize.min,
        children: [
          TicunaPdfTextRenderer.text(
            weekTitle,
            style: pw.TextStyle(
              font: font.bold,
              fontSize: t.weekBarPt,
              color: _hex(c.weekBarTextHex, PdfColor.fromInt(0xFF163360)),
            ),
          ),
          if (rangeLabel.isNotEmpty) ...[
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(horizontal: 7),
              child: pw.Text(
                '•',
                style: pw.TextStyle(
                  font: font.bold,
                  fontSize: t.weekBarPt + 0.5,
                  color: _hex(c.weekBarDotHex, PdfColor.fromInt(0xFFC79238)),
                ),
              ),
            ),
            pw.Text(
              rangeLabel,
              style: pw.TextStyle(
                font: font.weight500,
                fontSize: (t.weekBarPt - 0.3).clamp(7.0, 20.0),
                color: _hex(c.weekBarSubTextHex, PdfColor.fromInt(0xFF3E567A)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static pw.Widget _buildTemplateWeekBar(
    FieldScheduleRenderWeek wk,
    FieldSchedulePdfTemplate tpl,
    OfficialPdfFontBundle font,
  ) {
    final c = tpl.colors;
    final t = tpl.typography;
    final borderColor = _hex(c.tableBorderHex, PdfColor.fromInt(0xFFCBD6E6));
    final weekBorder = _hex(c.weekBarBorderHex, PdfColor.fromInt(0xFFC4D4EC));
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 5.5),
      decoration: pw.BoxDecoration(
        color: _hex(c.weekBarBgHex, PdfColor.fromInt(0xFFEAF0FA)),
        border: pw.Border(
          left: pw.BorderSide(color: borderColor, width: 1),
          right: pw.BorderSide(color: borderColor, width: 1),
          top: pw.BorderSide(color: weekBorder, width: 1.4),
          bottom: pw.BorderSide(color: weekBorder, width: 1.4),
        ),
      ),
      child: pw.Center(
        child: pw.Row(
          mainAxisSize: pw.MainAxisSize.min,
          children: [
            TicunaPdfTextRenderer.text(
              wk.label,
              style: pw.TextStyle(
                font: font.bold,
                fontSize: t.weekBarPt,
                color: _hex(c.weekBarTextHex, PdfColor.fromInt(0xFF163360)),
              ),
            ),
            if (wk.sublabel.isNotEmpty) ...[
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 6),
                child: pw.Text(
                  '•',
                  style: pw.TextStyle(
                    font: font.bold,
                    fontSize: t.weekBarPt + 0.5,
                    color: _hex(c.weekBarDotHex, PdfColor.fromInt(0xFFC79238)),
                  ),
                ),
              ),
              pw.Text(
                wk.sublabel,
                style: pw.TextStyle(
                  font: font.weight500,
                  fontSize: t.weekBarPt,
                  color: _hex(
                    c.weekBarSubTextHex,
                    PdfColor.fromInt(0xFF3E567A),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static pw.Widget _buildTemplateTableHeader(
    FieldSchedulePdfTemplate tpl,
    OfficialPdfFontBundle font, {
    bool topBorder = false,
  }) {
    final c = tpl.colors;
    final t = tpl.typography;
    final cols = tpl.columnWidthsPct;
    final borderColor = _hex(c.tableBorderHex, PdfColor.fromInt(0xFFCBD6E6));
    final headerBg = _hex(c.tableHeaderBgHex, PdfColor.fromInt(0xFF162E52));

    pw.Widget hdrCell(
      String ticuna,
      String pt, {
      bool alignLeft = false,
      double leftPad = 4,
      bool drawRightBorder = true,
    }) {
      return pw.Container(
        padding: pw.EdgeInsets.fromLTRB(alignLeft ? leftPad : 4, 7, 4, 6.5),
        decoration: pw.BoxDecoration(
          border: drawRightBorder
              ? pw.Border(
                  right: pw.BorderSide(
                    color: PdfColor.fromInt(0xFF2D4870),
                    width: 0.7,
                  ),
                )
              : null,
        ),
        child: pw.Column(
          crossAxisAlignment: alignLeft
              ? pw.CrossAxisAlignment.start
              : pw.CrossAxisAlignment.center,
          children: [
            pw.FittedBox(
              fit: pw.BoxFit.scaleDown,
              child: TicunaPdfTextRenderer.text(
                ticuna,
                style: pw.TextStyle(
                  font: font.bold,
                  fontSize: t.thTicPt,
                  color: _hex(
                    c.tableHeaderTicHex,
                    PdfColor.fromInt(0xFFF4D595),
                  ),
                ),
              ),
            ),
            pw.SizedBox(height: 1.5),
            pw.FittedBox(
              fit: pw.BoxFit.scaleDown,
              child: pw.Text(
                pt,
                style: pw.TextStyle(
                  font: font.weight600,
                  fontSize: t.thPtPt,
                  letterSpacing: 0.4,
                  color: _hex(c.tableHeaderPtHex, PdfColor.fromInt(0xFFD7E3F5)),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return pw.Container(
      decoration: pw.BoxDecoration(
        color: headerBg,
        border: pw.Border(
          top: topBorder
              ? pw.BorderSide(color: borderColor, width: 1)
              : pw.BorderSide.none,
          left: pw.BorderSide(color: borderColor, width: 1),
          right: pw.BorderSide(color: borderColor, width: 1),
        ),
      ),
      child: pw.Table(
        columnWidths: {
          0: pw.FlexColumnWidth(cols[0]),
          1: pw.FlexColumnWidth(cols[1]),
          2: pw.FlexColumnWidth(cols[2]),
          3: pw.FlexColumnWidth(cols[3]),
          4: pw.FlexColumnWidth(cols[4]),
          5: pw.FlexColumnWidth(cols[5]),
        },
        children: [
          pw.TableRow(
            children: [
              hdrCell(tpl.colDayTic, tpl.colDayPt),
              hdrCell(tpl.colTimeTic, tpl.colTimePt),
              hdrCell(
                tpl.colActivityTic,
                tpl.colActivityPt,
                alignLeft: true,
                leftPad: 9,
              ),
              hdrCell(
                tpl.colPlaceTic,
                tpl.colPlacePt,
                alignLeft: true,
                leftPad: 7,
              ),
              hdrCell(tpl.colLeaderTic, tpl.colLeaderPt),
              hdrCell(
                tpl.colTerritoryTic,
                tpl.colTerritoryPt,
                drawRightBorder: false,
              ),
            ],
          ),
        ],
      ),
    );
  }

  static pw.Widget _buildTemplateDayBlock({
    required FieldScheduleRenderDay day,
    required int daySeqIndex,
    required bool isLastOverallDay,
    required FieldSchedulePdfTemplate tpl,
    required OfficialPdfFontBundle font,
    required Map<String, FieldScheduleLegendItem> legendMap,
  }) {
    final c = tpl.colors;
    final t = tpl.typography;
    final cols = tpl.columnWidthsPct;
    final tableBorder = _hex(c.tableBorderHex, PdfColor.fromInt(0xFFCBD6E6));
    final dayBottomDivider = _hex(
      c.dayBottomDividerHex,
      PdfColor.fromInt(0xFFC2D0E3),
    );

    // Par (0, 2, 4) -> #FFFFFF / #F1F5FB; Ímpar (1, 3, 5) -> #F8FAFD / #E9F0FA
    final isOddSeq = daySeqIndex.isOdd;
    final PdfColor dayCellBg;
    final PdfColor rowBg;
    if (day.isHoliday) {
      dayCellBg = PdfColor.fromInt(0xFFFEF3C7);
      rowBg = PdfColor.fromInt(0xFFFFFBEB);
    } else if (day.isScVisit) {
      dayCellBg = PdfColor.fromInt(0xFFDBEAFE);
      rowBg = PdfColor.fromInt(0xFFF0F7FF);
    } else if (day.customBgHex.isNotEmpty) {
      final parsed = _hex(
        day.customBgHex,
        _hex(c.dayColEvenBgHex, PdfColor.fromInt(0xFFF1F5FB)),
      );
      dayCellBg = parsed;
      rowBg = _tint(parsed, 0.55);
    } else if (isOddSeq) {
      dayCellBg = _hex(c.dayColOddBgHex, PdfColor.fromInt(0xFFE9F0FA));
      rowBg = _hex(c.dayOddBgHex, PdfColor.fromInt(0xFFF8FAFD));
    } else {
      dayCellBg = _hex(c.dayColEvenBgHex, PdfColor.fromInt(0xFFF1F5FB));
      rowBg = _hex(c.dayEvenBgHex, PdfColors.white);
    }

    final dayNumBg = day.isHoliday
        ? PdfColor.fromInt(0xFFB45309)
        : (day.isScVisit
              ? PdfColor.fromInt(0xFF1D4ED8)
              : (day.customTagHex.isNotEmpty
                    ? _hex(day.customTagHex, PdfColor.fromInt(0xFF1B3B6F))
                    : _hex(c.dayNumBgHex, PdfColor.fromInt(0xFF1B3B6F))));

    final rightWeight = cols[1] + cols[2] + cols[3] + cols[4] + cols[5];

    return pw.Container(
      decoration: pw.BoxDecoration(
        border: pw.Border(
          left: pw.BorderSide(color: tableBorder, width: 1),
          right: pw.BorderSide(color: tableBorder, width: 1),
          bottom: pw.BorderSide(
            color: isLastOverallDay ? tableBorder : dayBottomDivider,
            width: isLastOverallDay ? 1.0 : 1.5,
          ),
        ),
      ),
      child: pw.Table(
        defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
        border: pw.TableBorder(
          verticalInside: pw.BorderSide(color: tableBorder, width: 1.4),
        ),
        columnWidths: {
          0: pw.FlexColumnWidth(cols[0]),
          1: pw.FlexColumnWidth(rightWeight),
        },
        children: [
          pw.TableRow(
            children: [
              // Célula agrupada do Dia (col-day)
              pw.Container(
                color: dayCellBg,
                padding: pw.EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: tpl.cellPadVPt + 1.5,
                ),
                child: pw.Column(
                  mainAxisAlignment: pw.MainAxisAlignment.center,
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.FittedBox(
                      fit: pw.BoxFit.scaleDown,
                      child: pw.Text(
                        day.dayLabel,
                        textAlign: pw.TextAlign.center,
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: t.dayNamePt,
                          letterSpacing: 0.35,
                          color: _hex(
                            c.dayNameTextHex,
                            PdfColor.fromInt(0xFF1E3A5F),
                          ),
                        ),
                      ),
                    ),
                    if (day.dayNumber.isNotEmpty) ...[
                      pw.SizedBox(height: 3.5),
                      pw.Container(
                        constraints: const pw.BoxConstraints(minWidth: 28),
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2.5,
                        ),
                        decoration: pw.BoxDecoration(
                          color: dayNumBg,
                          borderRadius: pw.BorderRadius.circular(6),
                        ),
                        child: pw.Text(
                          day.dayNumber,
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(
                            font: font.bold,
                            fontSize: t.dayNumPt,
                            color: PdfColors.white,
                          ),
                        ),
                      ),
                    ],
                    if (day.specialBadge.isNotEmpty) ...[
                      pw.SizedBox(height: 3.5),
                      pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1.8,
                        ),
                        decoration: pw.BoxDecoration(
                          color: PdfColors.white,
                          borderRadius: pw.BorderRadius.circular(4),
                          border: pw.Border.all(
                            color: _tint(dayNumBg, 0.55),
                            width: 0.6,
                          ),
                        ),
                        child: TicunaPdfTextRenderer.text(
                          day.specialBadge,
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(
                            font: font.weight600,
                            fontSize: 6.0,
                            color: dayNumBg,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              // Sub-tabela das saídas do dia (Colunas 2..6)
              pw.Table(
                defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
                border: pw.TableBorder(
                  horizontalInside: pw.BorderSide(
                    color: _hex(
                      c.dayInnerDividerHex,
                      PdfColor.fromInt(0xFFE6ECF4),
                    ),
                    width: 1.0,
                  ),
                ),
                columnWidths: {
                  0: pw.FlexColumnWidth(cols[1]),
                  1: pw.FlexColumnWidth(cols[2]),
                  2: pw.FlexColumnWidth(cols[3]),
                  3: pw.FlexColumnWidth(cols[4]),
                  4: pw.FlexColumnWidth(cols[5]),
                },
                children: [
                  for (final row in day.rows)
                    _buildTemplateOutingRow(
                      row: row,
                      rowBg: rowBg,
                      tpl: tpl,
                      font: font,
                      legendMap: legendMap,
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  static pw.TableRow _buildTemplateOutingRow({
    required FieldScheduleRenderRow row,
    required PdfColor rowBg,
    required FieldSchedulePdfTemplate tpl,
    required OfficialPdfFontBundle font,
    required Map<String, FieldScheduleLegendItem> legendMap,
  }) {
    final c = tpl.colors;
    final t = tpl.typography;
    final colors = _paletteFromLegend(legendMap[row.locationKey], c);
    final customTagAccent = row.tagColorHex.isNotEmpty
        ? _hex(row.tagColorHex, colors.accent)
        : colors.accent;
    final conductorLines = row.leader.contains(' e ')
        ? row.leader.replaceFirst(' e ', ' e\n')
        : row.leader;

    return pw.TableRow(
      decoration: pw.BoxDecoration(color: rowBg),
      children: [
        // Col 2: Horário (.time-pill)
        pw.Container(
          padding: pw.EdgeInsets.symmetric(
            horizontal: 3,
            vertical: tpl.cellPadVPt,
          ),
          alignment: pw.Alignment.center,
          child: pw.FittedBox(
            fit: pw.BoxFit.scaleDown,
            child: pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 6,
                vertical: 3,
              ),
              decoration: pw.BoxDecoration(
                color: _hex(c.timeBgHex, PdfColor.fromInt(0xFFEEF3FA)),
                borderRadius: pw.BorderRadius.circular(5.5),
                border: pw.Border.all(
                  color: _hex(c.timeBorderHex, PdfColor.fromInt(0xFFD5E0F0)),
                  width: 0.9,
                ),
              ),
              child: pw.Text(
                row.time,
                style: pw.TextStyle(
                  font: font.bold,
                  fontSize: t.timePt,
                  color: _hex(c.timeTextHex, PdfColor.fromInt(0xFF0F2342)),
                ),
              ),
            ),
          ),
        ),

        // Col 3: Atividade (.loc-tag + texto principal + tradução)
        pw.Padding(
          padding: pw.EdgeInsets.symmetric(
            horizontal: tpl.cellPadHPt,
            vertical: tpl.cellPadVPt,
          ),
          child: pw.Container(
            decoration: pw.BoxDecoration(
              border: pw.Border(
                left: pw.BorderSide(color: colors.accent, width: 3.0),
              ),
            ),
            padding: const pw.EdgeInsets.only(left: 7.5),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.RichText(
                  text: pw.TextSpan(
                    style: pw.TextStyle(
                      font: font.weight600,
                      fontSize: t.actMainPt,
                      color: _hex(
                        c.activityMainHex,
                        PdfColor.fromInt(0xFF0F172A),
                      ),
                      lineSpacing: 1.4,
                    ),
                    children: [
                      pw.WidgetSpan(
                        baseline: -2.5,
                        child: pw.Container(
                          margin: const pw.EdgeInsets.only(right: 5),
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 5.5,
                            vertical: 1.4,
                          ),
                          decoration: pw.BoxDecoration(
                            color: colors.tagBg,
                            borderRadius: pw.BorderRadius.circular(3.5),
                          ),
                          child: pw.Text(
                            row.locationLabel,
                            style: pw.TextStyle(
                              font: font.bold,
                              fontSize: t.locTagPt,
                              letterSpacing: 0.35,
                              color: colors.tagText,
                            ),
                          ),
                        ),
                      ),
                      if (row.customBadge.isNotEmpty)
                        pw.WidgetSpan(
                          baseline: -2.5,
                          child: pw.Container(
                            margin: const pw.EdgeInsets.only(right: 5),
                            padding: const pw.EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1.4,
                            ),
                            decoration: pw.BoxDecoration(
                              color: _tint(customTagAccent, 0.86),
                              borderRadius: pw.BorderRadius.circular(3.5),
                            ),
                            child: TicunaPdfTextRenderer.text(
                              row.customBadge,
                              style: pw.TextStyle(
                                font: font.bold,
                                fontSize: (t.locTagPt - 0.2).clamp(5.5, 14.0),
                                color: customTagAccent,
                              ),
                            ),
                          ),
                        ),
                      ...TicunaPdfTextRenderer.buildInlineSpans(
                        TicunaUnicodeHelper.toPdfPrecomposed(row.primaryText),
                        style: pw.TextStyle(
                          font: font.weight600,
                          fontSize: t.actMainPt,
                          color: _hex(
                            c.activityMainHex,
                            PdfColor.fromInt(0xFF0F172A),
                          ),
                          lineSpacing: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                if (row.secondaryText.isNotEmpty) ...[
                  pw.SizedBox(height: 1.5),
                  TicunaPdfTextRenderer.text(
                    row.secondaryText,
                    style: pw.TextStyle(
                      font: font.weight500,
                      fontSize: t.actSubPt,
                      color: _hex(
                        c.activitySubHex,
                        PdfColor.fromInt(0xFF52627A),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        // Col 4: Local (Saída)
        pw.Padding(
          padding: pw.EdgeInsets.symmetric(
            horizontal: tpl.cellPadHPt,
            vertical: tpl.cellPadVPt,
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              TicunaPdfTextRenderer.text(
                row.placeMain,
                style: pw.TextStyle(
                  font: font.weight600,
                  fontSize: t.placeMainPt,
                  color: _hex(c.placeMainHex, PdfColor.fromInt(0xFF1E293B)),
                ),
              ),
              if (row.placeSub.isNotEmpty) ...[
                pw.SizedBox(height: 1.2),
                TicunaPdfTextRenderer.text(
                  row.placeSub,
                  style: pw.TextStyle(
                    font: font.base,
                    fontSize: t.placeSubPt,
                    color: _hex(c.placeSubHex, PdfColor.fromInt(0xFF5C6C82)),
                  ),
                ),
              ],
            ],
          ),
        ),

        // Col 5: Dirigente
        pw.Container(
          padding: pw.EdgeInsets.symmetric(
            horizontal: 4,
            vertical: tpl.cellPadVPt,
          ),
          alignment: pw.Alignment.center,
          child: pw.FittedBox(
            fit: pw.BoxFit.scaleDown,
            child: TicunaPdfTextRenderer.text(
              conductorLines,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                font: font.weight600,
                fontSize: t.leaderPt,
                color: _hex(c.leaderTextHex, PdfColor.fromInt(0xFF1E293B)),
                lineSpacing: 1.35,
              ),
            ),
          ),
        ),

        // Col 6: Território (* | TPL | códigos empilhados)
        pw.Container(
          padding: pw.EdgeInsets.symmetric(
            horizontal: 4,
            vertical: tpl.cellPadVPt,
          ),
          alignment: pw.Alignment.center,
          child: row.isTpl
              ? pw.FittedBox(
                  fit: pw.BoxFit.scaleDown,
                  child: pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2.5,
                    ),
                    decoration: pw.BoxDecoration(
                      color: _hex(c.tplBgHex, PdfColor.fromInt(0xFFFEF3C7)),
                      borderRadius: pw.BorderRadius.circular(5),
                      border: pw.Border.all(
                        color: _hex(
                          c.tplBorderHex,
                          PdfColor.fromInt(0xFFF6D58E),
                        ),
                        width: 0.9,
                      ),
                    ),
                    child: pw.Text(
                      'TPL',
                      style: pw.TextStyle(
                        font: font.bold,
                        fontSize: t.tplPt,
                        letterSpacing: 0.35,
                        color: _hex(c.tplTextHex, PdfColor.fromInt(0xFF92400E)),
                      ),
                    ),
                  ),
                )
              : (row.territories.isEmpty
                    ? pw.Text(
                        '*',
                        style: pw.TextStyle(
                          font: font.bold,
                          fontSize: t.wildcardPt,
                          color: PdfColor.fromInt(0xFF94A3B8),
                        ),
                      )
                    : pw.Column(
                        mainAxisSize: pw.MainAxisSize.min,
                        crossAxisAlignment: pw.CrossAxisAlignment.center,
                        children: [
                          for (
                            var ti = 0;
                            ti < row.territories.length;
                            ti++
                          ) ...[
                            if (ti > 0) pw.SizedBox(height: 2.2),
                            pw.FittedBox(
                              fit: pw.BoxFit.scaleDown,
                              child: pw.Container(
                                padding: const pw.EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: pw.BoxDecoration(
                                  color: _hex(
                                    c.terrBgHex,
                                    PdfColor.fromInt(0xFFEDF2FA),
                                  ),
                                  borderRadius: pw.BorderRadius.circular(4),
                                  border: pw.Border.all(
                                    color: _hex(
                                      c.terrBorderHex,
                                      PdfColor.fromInt(0xFFCFDCEE),
                                    ),
                                    width: 0.9,
                                  ),
                                ),
                                child: TicunaPdfTextRenderer.text(
                                  row.territories[ti],
                                  style: pw.TextStyle(
                                    font: font.bold,
                                    fontSize: t.terrCodePt,
                                    color: _hex(
                                      c.terrTextHex,
                                      PdfColor.fromInt(0xFF1E3A5F),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      )),
        ),
      ],
    );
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
    OfficialPdfFontBundle font, {
    bool compact = false,
  }) {
    final imgW = compact ? 135.0 : 190.0;
    final imgH = compact ? 82.0 : 112.0;
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly,
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        if (studyImg != null)
          pw.SizedBox(
            width: imgW,
            height: imgH,
            child: pw.Image(studyImg, fit: pw.BoxFit.contain),
          )
        else
          _fallbackVectorIllustration(isCart: false, font: font),
        if (tplImg != null)
          pw.SizedBox(
            width: imgW,
            height: imgH,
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
