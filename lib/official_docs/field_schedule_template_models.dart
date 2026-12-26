import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../ticuna/ticuna_unicode_helper.dart';
import 'field_schedule_models.dart';
import 'field_schedule_presets.dart';

/// Item de legenda de localidade separado do layout visual.
class FieldScheduleLegendItem {
  final String key;
  final String label;
  final String colorHex;
  final String tagBgHex;
  final String tagTextHex;

  const FieldScheduleLegendItem({
    required this.key,
    required this.label,
    required this.colorHex,
    this.tagBgHex = '#DBEAFE',
    this.tagTextHex = '#1E40AF',
  });

  factory FieldScheduleLegendItem.fromJson(Map<String, dynamic> json) =>
      FieldScheduleLegendItem(
        key: json['key']?.toString() ?? 'cidade',
        label: json['label']?.toString() ?? 'Cidade',
        colorHex:
            json['color']?.toString() ??
            json['colorHex']?.toString() ??
            '#1D4ED8',
        tagBgHex: json['tagBgHex']?.toString() ?? '#DBEAFE',
        tagTextHex: json['tagTextHex']?.toString() ?? '#1E40AF',
      );

  Map<String, dynamic> toJson() => {
    'key': key,
    'label': label,
    'color': colorHex,
    'tagBgHex': tagBgHex,
    'tagTextHex': tagTextHex,
  };
}

/// Rodapé em 3 colunas da programação de campo.
class FieldScheduleRenderFooter {
  final String left;
  final String center;
  final String right;

  const FieldScheduleRenderFooter({
    required this.left,
    required this.center,
    required this.right,
  });

  factory FieldScheduleRenderFooter.fromJson(Map<String, dynamic> json) =>
      FieldScheduleRenderFooter(
        left: json['left']?.toString() ?? '',
        center: json['center']?.toString() ?? '',
        right: json['right']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
    'left': left,
    'center': center,
    'right': right,
  };
}

/// Metadados de cabeçalho, legenda e rodapé desacoplados do motor de renderização.
class FieldScheduleRenderMeta {
  final String eyebrow;
  final String periodBadge;
  final String title;
  final String subtitle;
  final List<FieldScheduleLegendItem> legend;
  final FieldScheduleRenderFooter footer;

  const FieldScheduleRenderMeta({
    required this.eyebrow,
    required this.periodBadge,
    required this.title,
    required this.subtitle,
    required this.legend,
    required this.footer,
  });

  factory FieldScheduleRenderMeta.fromJson(Map<String, dynamic> json) =>
      FieldScheduleRenderMeta(
        eyebrow: json['eyebrow']?.toString() ?? '',
        periodBadge: json['period_badge']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        subtitle: json['subtitle']?.toString() ?? '',
        legend: ((json['legend'] as List?) ?? const [])
            .whereType<Map>()
            .map(
              (e) => FieldScheduleLegendItem.fromJson(
                Map<String, dynamic>.from(e),
              ),
            )
            .toList(),
        footer: FieldScheduleRenderFooter.fromJson(
          json['footer'] is Map
              ? Map<String, dynamic>.from(json['footer'] as Map)
              : const {},
        ),
      );

  Map<String, dynamic> toJson() => {
    'eyebrow': eyebrow,
    'period_badge': periodBadge,
    'title': title,
    'subtitle': subtitle,
    'legend': legend.map((l) => l.toJson()).toList(),
    'footer': footer.toJson(),
  };
}

/// Linha de saída de campo normalizada para renderização tabular agnóstica.
class FieldScheduleRenderRow {
  final String time;
  final String locationKey;
  final String locationLabel;
  final String primaryText;
  final String secondaryText;
  final String placeMain;
  final String placeSub;
  final String leader;
  final List<String> territories;
  final bool isTpl;
  final String customBadge;
  final String tagColorHex;

  const FieldScheduleRenderRow({
    required this.time,
    required this.locationKey,
    required this.locationLabel,
    required this.primaryText,
    required this.secondaryText,
    required this.placeMain,
    required this.placeSub,
    required this.leader,
    required this.territories,
    this.isTpl = false,
    this.customBadge = '',
    this.tagColorHex = '',
  });

  factory FieldScheduleRenderRow.fromJson(Map<String, dynamic> json) =>
      FieldScheduleRenderRow(
        time: json['time']?.toString() ?? '',
        locationKey: json['location_key']?.toString() ?? 'cidade',
        locationLabel: json['location_label']?.toString() ?? 'CIDADE',
        primaryText: json['primary_text']?.toString() ?? '',
        secondaryText: json['secondary_text']?.toString() ?? '',
        placeMain: json['place_main']?.toString() ?? '',
        placeSub: json['place_sub']?.toString() ?? '',
        leader: json['leader']?.toString() ?? '',
        territories: ((json['territories'] as List?) ?? const [])
            .map((e) => e.toString())
            .where((e) => e.trim().isNotEmpty)
            .toList(),
        isTpl: json['is_tpl'] == true,
        customBadge: json['custom_badge']?.toString() ?? '',
        tagColorHex: json['tag_color_hex']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
    'time': time,
    'location_key': locationKey,
    'location_label': locationLabel,
    'primary_text': primaryText,
    'secondary_text': secondaryText,
    'place_main': placeMain,
    'place_sub': placeSub,
    'leader': leader,
    'territories': territories,
    'is_tpl': isTpl,
    if (customBadge.isNotEmpty) 'custom_badge': customBadge,
    if (tagColorHex.isNotEmpty) 'tag_color_hex': tagColorHex,
  };
}

/// Agrupamento diário (`rowspan` visual) para uma tabela contínua.
class FieldScheduleRenderDay {
  final String dateIso;
  final String dayLabel; // ex: "TERÇA"
  final String dayNumber; // ex: "08"
  final bool isHoliday;
  final bool isScVisit;
  final String specialBadge;
  final String customBgHex;
  final String customTagHex;
  final List<FieldScheduleRenderRow> rows;

  const FieldScheduleRenderDay({
    required this.dateIso,
    required this.dayLabel,
    required this.dayNumber,
    this.isHoliday = false,
    this.isScVisit = false,
    this.specialBadge = '',
    this.customBgHex = '',
    this.customTagHex = '',
    required this.rows,
  });

  factory FieldScheduleRenderDay.fromJson(Map<String, dynamic> json) =>
      FieldScheduleRenderDay(
        dateIso: json['date_iso']?.toString() ?? '',
        dayLabel: json['day_label']?.toString() ?? '',
        dayNumber: json['day_number']?.toString() ?? '',
        isHoliday: json['is_holiday'] == true,
        isScVisit: json['is_sc_visit'] == true,
        specialBadge: json['special_badge']?.toString() ?? '',
        customBgHex: json['custom_bg_hex']?.toString() ?? '',
        customTagHex: json['custom_tag_hex']?.toString() ?? '',
        rows: ((json['rows'] as List?) ?? const [])
            .whereType<Map>()
            .map(
              (e) =>
                  FieldScheduleRenderRow.fromJson(Map<String, dynamic>.from(e)),
            )
            .toList(),
      );

  Map<String, dynamic> toJson() => {
    'date_iso': dateIso,
    'day_label': dayLabel,
    'day_number': dayNumber,
    'is_holiday': isHoliday,
    'is_sc_visit': isScVisit,
    if (specialBadge.isNotEmpty) 'special_badge': specialBadge,
    if (customBgHex.isNotEmpty) 'custom_bg_hex': customBgHex,
    if (customTagHex.isNotEmpty) 'custom_tag_hex': customTagHex,
    'rows': rows.map((r) => r.toJson()).toList(),
  };
}

/// Semana completa contendo rótulo, sub-rótulo e dias ordenados.
class FieldScheduleRenderWeek {
  final int weekIndex;
  final String label;
  final String sublabel;
  final List<FieldScheduleRenderDay> days;

  const FieldScheduleRenderWeek({
    required this.weekIndex,
    required this.label,
    this.sublabel = '',
    required this.days,
  });

  factory FieldScheduleRenderWeek.fromJson(Map<String, dynamic> json) =>
      FieldScheduleRenderWeek(
        weekIndex: (json['week_index'] as num?)?.toInt() ?? 1,
        label: json['label']?.toString() ?? '',
        sublabel: json['sublabel']?.toString() ?? '',
        days: ((json['days'] as List?) ?? const [])
            .whereType<Map>()
            .map(
              (e) =>
                  FieldScheduleRenderDay.fromJson(Map<String, dynamic>.from(e)),
            )
            .toList(),
      );

  Map<String, dynamic> toJson() => {
    'week_index': weekIndex,
    'label': label,
    if (sublabel.isNotEmpty) 'sublabel': sublabel,
    'days': days.map((d) => d.toJson()).toList(),
  };
}

/// Estrutura de dados desacoplada recebida pelos renderizadores PDF / HTML.
class FieldScheduleRenderPayload {
  final FieldScheduleRenderMeta meta;
  final String? illustrationBase64;
  final bool includeIllustration;
  final String footerNote;
  final List<FieldScheduleRenderWeek> weeks;

  const FieldScheduleRenderPayload({
    required this.meta,
    this.illustrationBase64,
    this.includeIllustration = true,
    this.footerNote = '',
    required this.weeks,
  });

  factory FieldScheduleRenderPayload.fromJson(Map<String, dynamic> json) =>
      FieldScheduleRenderPayload(
        meta: FieldScheduleRenderMeta.fromJson(
          json['meta'] is Map
              ? Map<String, dynamic>.from(json['meta'] as Map)
              : const {},
        ),
        illustrationBase64: json['illustration']?.toString(),
        includeIllustration: json['include_illustration'] != false,
        footerNote: json['footer_note']?.toString() ?? '',
        weeks: ((json['weeks'] as List?) ?? const [])
            .whereType<Map>()
            .map(
              (e) => FieldScheduleRenderWeek.fromJson(
                Map<String, dynamic>.from(e),
              ),
            )
            .toList(),
      );

  Map<String, dynamic> toJson() => {
    'meta': meta.toJson(),
    if (illustrationBase64 != null) 'illustration': illustrationBase64,
    'include_illustration': includeIllustration,
    if (footerNote.isNotEmpty) 'footer_note': footerNote,
    'weeks': weeks.map((w) => w.toJson()).toList(),
  };

  /// Converte qualquer [FieldScheduleDocument] na estrutura limpa `meta / weeks / days / rows`.
  factory FieldScheduleRenderPayload.fromDocument(FieldScheduleDocument doc) {
    final sorted = List<FieldScheduleEntry>.from(doc.entries)
      ..sort((a, b) {
        final cmp = a.dateIso.compareTo(b.dateIso);
        return cmp != 0 ? cmp : a.time.compareTo(b.time);
      });

    final buckets = <int, List<FieldScheduleEntry>>{};
    for (final e in sorted) {
      final dt = e.parsedDate;
      final wk = dt == null ? 1 : FieldSchedulePresets.weekIndexInMonth(dt);
      buckets.putIfAbsent(wk, () => []).add(e);
    }

    final weekKeys = buckets.keys.toList()..sort();
    final weeks = <FieldScheduleRenderWeek>[];
    for (final wk in weekKeys) {
      final weekEntries = buckets[wk]!;
      final dayMap = <String, List<FieldScheduleEntry>>{};
      for (final e in weekEntries) {
        dayMap.putIfAbsent(e.dateIso, () => []).add(e);
      }
      final dayKeys = dayMap.keys.toList()..sort();
      final days = <FieldScheduleRenderDay>[];

      for (final dateIso in dayKeys) {
        final dEntries = dayMap[dateIso]!
          ..sort((a, b) => a.time.compareTo(b.time));
        final first = dEntries.first;
        final (wdUpper, rawDayNum) = _splitDayParts(first);
        final dayNumPadded = rawDayNum.isEmpty ? '' : rawDayNum.padLeft(2, '0');

        final specialEntries = dEntries
            .where((e) => e.isHolidayOrSpecial || e.subLabel.trim().isNotEmpty)
            .toList();
        final hasHoliday = specialEntries.any(
          (e) =>
              e.highlightBadge.toLowerCase().contains('feriado') ||
              e.subLabel.toLowerCase().contains('feriado'),
        );
        final hasScVisit =
            !hasHoliday &&
            specialEntries.any(
              (e) =>
                  e.highlightBadge.toLowerCase().contains('sc') ||
                  e.subLabel.toLowerCase().contains('superintendente'),
            );
        final customDayBg = dEntries
            .map((e) => e.bgColorHex.trim())
            .firstWhere((h) => h.isNotEmpty, orElse: () => '');
        final customTagFg = dEntries
            .map((e) => e.tagColorHex.trim())
            .firstWhere((h) => h.isNotEmpty, orElse: () => '');
        final dayBadge = specialEntries.isNotEmpty
            ? (specialEntries.first.subLabel.trim().isNotEmpty
                  ? specialEntries.first.subLabel.trim()
                  : specialEntries.first.highlightBadge.trim())
            : '';

        final rows = <FieldScheduleRenderRow>[];
        for (final entry in dEntries) {
          final reg = FieldSchedulePresets.resolveRegion(
            doc.regions,
            entry.regionId,
          );
          final (actPrimary, actSecondary) = _orderedActivityLines(doc, entry);
          final (locPrimary, locSecondary) = _orderedLocationLines(doc, entry);

          final badgeText = entry.highlightBadge.trim();
          final isAllTogether = badgeText.toLowerCase().contains(
            'todos juntos',
          );
          final secondaryWithBadge =
              isAllTogether && !actSecondary.contains('Todos')
              ? '$actSecondary · Todos Juntos'
              : actSecondary;
          final showCustomBadge =
              badgeText.isNotEmpty &&
              !isAllTogether &&
              !badgeText.toLowerCase().contains('feriado') &&
              !badgeText.toLowerCase().contains('visita');

          final rawTerr = entry.territory.trim();
          final isTpl = rawTerr.toUpperCase() == 'TPL';
          final terrParts = (!isTpl && rawTerr.isNotEmpty)
              ? rawTerr
                    .split(RegExp(r'\s*/\s*'))
                    .map((s) => s.trim())
                    .where((s) => s.isNotEmpty)
                    .toList()
              : const <String>[];

          rows.add(
            FieldScheduleRenderRow(
              time: entry.time,
              locationKey: entry.regionId,
              locationLabel:
                  (entry.regionName.isNotEmpty ? entry.regionName : reg.name)
                      .toUpperCase(),
              primaryText: actPrimary,
              secondaryText: secondaryWithBadge,
              placeMain: locPrimary,
              placeSub: locSecondary,
              leader: entry.conductor.trim(),
              territories: terrParts,
              isTpl: isTpl,
              customBadge: showCustomBadge ? badgeText : '',
              tagColorHex: entry.tagColorHex.trim(),
            ),
          );
        }

        days.add(
          FieldScheduleRenderDay(
            dateIso: dateIso,
            dayLabel: wdUpper,
            dayNumber: dayNumPadded,
            isHoliday: hasHoliday,
            isScVisit: hasScVisit,
            specialBadge: dayBadge,
            customBgHex: customDayBg,
            customTagHex: customTagFg,
            rows: rows,
          ),
        );
      }

      weeks.add(
        FieldScheduleRenderWeek(
          weekIndex: wk,
          label: (wk - 1) < doc.weekHeaders.length
              ? doc.weekHeaders[wk - 1]
              : 'Semana $wk',
          sublabel: _formatWeekDateRange(weekEntries),
          days: days,
        ),
      );
    }

    final regionsToShow = doc.regions.isNotEmpty
        ? doc.regions
        : FieldSchedulePresets.defaultRegions;
    final periodChip = _formatHeaderDateChip(doc);
    final footerTitle = weeks.length == 1
        ? weeks.first.label
        : 'Programação Completa · Semanas ${weeks.isEmpty ? '1' : '${weeks.first.weekIndex} a ${weeks.last.weekIndex}'}';
    final footerCenter = weeks.length == 1 && weeks.first.sublabel.isNotEmpty
        ? '$footerTitle · ${weeks.first.sublabel}'
        : '$footerTitle · $periodChip';

    return FieldScheduleRenderPayload(
      meta: FieldScheduleRenderMeta(
        eyebrow: doc.eyebrow.trim().isNotEmpty
            ? doc.eyebrow.trim()
            : FieldSchedulePresets.defaultEyebrow,
        periodBadge: periodChip,
        title: doc.mainHeading,
        subtitle: doc.congregationSubtitle,
        legend: [for (final r in regionsToShow) _legendItemForRegion(r)],
        footer: FieldScheduleRenderFooter(
          left: doc.mainHeading,
          center: footerCenter,
          right: doc.congregationSubtitle,
        ),
      ),
      includeIllustration: doc.includeBottomIllustrations,
      footerNote: doc.footerNote.trim(),
      weeks: weeks,
    );
  }

  static FieldScheduleLegendItem _legendItemForRegion(FieldRegionStyle reg) {
    final low = reg.id.toLowerCase();
    if (low.contains('bet')) {
      return FieldScheduleLegendItem(
        key: reg.id,
        label: reg.name,
        colorHex: '#15803D',
        tagBgHex: '#DCFCE7',
        tagTextHex: '#166534',
      );
    }
    if (low.contains('lago')) {
      return FieldScheduleLegendItem(
        key: reg.id,
        label: reg.name,
        colorHex: '#C2590A',
        tagBgHex: '#FFEDD5',
        tagTextHex: '#9A3412',
      );
    }
    if (low.contains('zoom')) {
      return FieldScheduleLegendItem(
        key: reg.id,
        label: reg.name,
        colorHex: '#6D28D9',
        tagBgHex: '#EDE9FE',
        tagTextHex: '#5B21B6',
      );
    }
    if (low.contains('cid')) {
      return FieldScheduleLegendItem(
        key: reg.id,
        label: reg.name,
        colorHex: '#1D4ED8',
        tagBgHex: '#DBEAFE',
        tagTextHex: '#1E40AF',
      );
    }
    return FieldScheduleLegendItem(
      key: reg.id,
      label: reg.name,
      colorHex: reg.colorHex,
      tagBgHex: '#DBEAFE',
      tagTextHex: reg.colorHex,
    );
  }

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

  static String _formatHeaderDateChip(FieldScheduleDocument doc) {
    const ptMonths = [
      'Janeiro',
      'Fevereiro',
      'Março',
      'Abril',
      'Maio',
      'Junho',
      'Julho',
      'Agosto',
      'Setembro',
      'Outubro',
      'Novembro',
      'Dezembro',
    ];
    final mName = ptMonths[(doc.month - 1).clamp(0, 11)];
    final dates =
        doc.entries.map((e) => e.parsedDate).whereType<DateTime>().toList()
          ..sort();
    if (dates.isEmpty) {
      return '$mName · ${doc.year}';
    }
    final first = dates.first;
    final last = dates.last;
    final d1 = first.day.toString().padLeft(2, '0');
    final d2 = last.day.toString().padLeft(2, '0');
    if (d1 == d2) return '$d1 de $mName · ${doc.year}';
    return '$d1 a $d2 de $mName · ${doc.year}';
  }

  static String _formatWeekDateRange(List<FieldScheduleEntry> entries) {
    const capDays = [
      'Segunda',
      'Terça',
      'Quarta',
      'Quinta',
      'Sexta',
      'Sábado',
      'Domingo',
    ];
    final dates =
        entries.map((e) => e.parsedDate).whereType<DateTime>().toList()..sort();
    if (dates.isEmpty) return '';
    final f = dates.first;
    final l = dates.last;
    final fStr = '${capDays[f.weekday - 1]} ${f.day}';
    if (f.year == l.year && f.month == l.month && f.day == l.day) return fStr;
    return '$fStr a ${capDays[l.weekday - 1]} ${l.day}';
  }
}

/// Cores personalizáveis de um modelo de PDF da Programação de Campo.
class FieldScheduleTemplateColors {
  final String pageBgHex;
  final String sheetBgHex;
  final String headerStartHex;
  final String headerMidHex;
  final String headerEndHex;
  final String headerBorderHex;
  final String eyebrowHex;
  final String titleHex;
  final String subtitleHex;
  final String dateChipBgHex;
  final String dateChipBorderHex;
  final String tableHeaderBgHex;
  final String tableHeaderTicHex;
  final String tableHeaderPtHex;
  final String tableBorderHex;
  final String weekBarBgHex;
  final String weekBarBorderHex;
  final String weekBarTextHex;
  final String weekBarSubTextHex;
  final String weekBarDotHex;
  final String dayEvenBgHex;
  final String dayOddBgHex;
  final String dayColEvenBgHex;
  final String dayColOddBgHex;
  final String dayInnerDividerHex;
  final String dayBottomDividerHex;
  final String dayNameTextHex;
  final String dayNumBgHex;
  final String timeBgHex;
  final String timeBorderHex;
  final String timeTextHex;
  final String activityMainHex;
  final String activitySubHex;
  final String placeMainHex;
  final String placeSubHex;
  final String leaderTextHex;
  final String tplBgHex;
  final String tplTextHex;
  final String tplBorderHex;
  final String terrBgHex;
  final String terrTextHex;
  final String terrBorderHex;
  final String footerBgHex;
  final String footerBorderHex;
  final String footerTextHex;
  final String footerCenterTextHex;

  const FieldScheduleTemplateColors({
    this.pageBgHex = '#EEF2F8',
    this.sheetBgHex = '#FFFFFF',
    this.headerStartHex = '#0F2342',
    this.headerMidHex = '#1B3B6F',
    this.headerEndHex = '#244C8A',
    this.headerBorderHex = '#D4A14A',
    this.eyebrowHex = '#E8C988',
    this.titleHex = '#FFFFFF',
    this.subtitleHex = '#D6E3F8',
    this.dateChipBgHex = '#32548B',
    this.dateChipBorderHex = '#5D7EB3',
    this.tableHeaderBgHex = '#162E52',
    this.tableHeaderTicHex = '#F4D595',
    this.tableHeaderPtHex = '#D7E3F5',
    this.tableBorderHex = '#CBD6E6',
    this.weekBarBgHex = '#EAF0FA',
    this.weekBarBorderHex = '#C4D4EC',
    this.weekBarTextHex = '#163360',
    this.weekBarSubTextHex = '#3E567A',
    this.weekBarDotHex = '#C79238',
    this.dayEvenBgHex = '#FFFFFF',
    this.dayOddBgHex = '#F8FAFD',
    this.dayColEvenBgHex = '#F1F5FB',
    this.dayColOddBgHex = '#E9F0FA',
    this.dayInnerDividerHex = '#E6ECF4',
    this.dayBottomDividerHex = '#C2D0E3',
    this.dayNameTextHex = '#1E3A5F',
    this.dayNumBgHex = '#1B3B6F',
    this.timeBgHex = '#EEF3FA',
    this.timeBorderHex = '#D5E0F0',
    this.timeTextHex = '#0F2342',
    this.activityMainHex = '#0F172A',
    this.activitySubHex = '#52627A',
    this.placeMainHex = '#1E293B',
    this.placeSubHex = '#5C6C82',
    this.leaderTextHex = '#1E293B',
    this.tplBgHex = '#FEF3C7',
    this.tplTextHex = '#92400E',
    this.tplBorderHex = '#F6D58E',
    this.terrBgHex = '#EDF2FA',
    this.terrTextHex = '#1E3A5F',
    this.terrBorderHex = '#CFDCEE',
    this.footerBgHex = '#F8FAFD',
    this.footerBorderHex = '#CBD6E6',
    this.footerTextHex = '#475569',
    this.footerCenterTextHex = '#1E293B',
  });

  factory FieldScheduleTemplateColors.fromJson(Map<String, dynamic> json) {
    const d = FieldScheduleTemplateColors();
    String pick(String key, String fallback) {
      final raw = json[key]?.toString().trim();
      return (raw != null && raw.isNotEmpty) ? raw : fallback;
    }

    return FieldScheduleTemplateColors(
      pageBgHex: pick('pageBgHex', d.pageBgHex),
      sheetBgHex: pick('sheetBgHex', d.sheetBgHex),
      headerStartHex: pick('headerStartHex', d.headerStartHex),
      headerMidHex: pick('headerMidHex', d.headerMidHex),
      headerEndHex: pick('headerEndHex', d.headerEndHex),
      headerBorderHex: pick('headerBorderHex', d.headerBorderHex),
      eyebrowHex: pick('eyebrowHex', d.eyebrowHex),
      titleHex: pick('titleHex', d.titleHex),
      subtitleHex: pick('subtitleHex', d.subtitleHex),
      dateChipBgHex: pick('dateChipBgHex', d.dateChipBgHex),
      dateChipBorderHex: pick('dateChipBorderHex', d.dateChipBorderHex),
      tableHeaderBgHex: pick('tableHeaderBgHex', d.tableHeaderBgHex),
      tableHeaderTicHex: pick('tableHeaderTicHex', d.tableHeaderTicHex),
      tableHeaderPtHex: pick('tableHeaderPtHex', d.tableHeaderPtHex),
      tableBorderHex: pick('tableBorderHex', d.tableBorderHex),
      weekBarBgHex: pick('weekBarBgHex', d.weekBarBgHex),
      weekBarBorderHex: pick('weekBarBorderHex', d.weekBarBorderHex),
      weekBarTextHex: pick('weekBarTextHex', d.weekBarTextHex),
      weekBarSubTextHex: pick('weekBarSubTextHex', d.weekBarSubTextHex),
      weekBarDotHex: pick('weekBarDotHex', d.weekBarDotHex),
      dayEvenBgHex: pick('dayEvenBgHex', d.dayEvenBgHex),
      dayOddBgHex: pick('dayOddBgHex', d.dayOddBgHex),
      dayColEvenBgHex: pick('dayColEvenBgHex', d.dayColEvenBgHex),
      dayColOddBgHex: pick('dayColOddBgHex', d.dayColOddBgHex),
      dayInnerDividerHex: pick('dayInnerDividerHex', d.dayInnerDividerHex),
      dayBottomDividerHex: pick('dayBottomDividerHex', d.dayBottomDividerHex),
      dayNameTextHex: pick('dayNameTextHex', d.dayNameTextHex),
      dayNumBgHex: pick('dayNumBgHex', d.dayNumBgHex),
      timeBgHex: pick('timeBgHex', d.timeBgHex),
      timeBorderHex: pick('timeBorderHex', d.timeBorderHex),
      timeTextHex: pick('timeTextHex', d.timeTextHex),
      activityMainHex: pick('activityMainHex', d.activityMainHex),
      activitySubHex: pick('activitySubHex', d.activitySubHex),
      placeMainHex: pick('placeMainHex', d.placeMainHex),
      placeSubHex: pick('placeSubHex', d.placeSubHex),
      leaderTextHex: pick('leaderTextHex', d.leaderTextHex),
      tplBgHex: pick('tplBgHex', d.tplBgHex),
      tplTextHex: pick('tplTextHex', d.tplTextHex),
      tplBorderHex: pick('tplBorderHex', d.tplBorderHex),
      terrBgHex: pick('terrBgHex', d.terrBgHex),
      terrTextHex: pick('terrTextHex', d.terrTextHex),
      terrBorderHex: pick('terrBorderHex', d.terrBorderHex),
      footerBgHex: pick('footerBgHex', d.footerBgHex),
      footerBorderHex: pick('footerBorderHex', d.footerBorderHex),
      footerTextHex: pick('footerTextHex', d.footerTextHex),
      footerCenterTextHex: pick('footerCenterTextHex', d.footerCenterTextHex),
    );
  }

  Map<String, dynamic> toJson() => {
    'pageBgHex': pageBgHex,
    'sheetBgHex': sheetBgHex,
    'headerStartHex': headerStartHex,
    'headerMidHex': headerMidHex,
    'headerEndHex': headerEndHex,
    'headerBorderHex': headerBorderHex,
    'eyebrowHex': eyebrowHex,
    'titleHex': titleHex,
    'subtitleHex': subtitleHex,
    'dateChipBgHex': dateChipBgHex,
    'dateChipBorderHex': dateChipBorderHex,
    'tableHeaderBgHex': tableHeaderBgHex,
    'tableHeaderTicHex': tableHeaderTicHex,
    'tableHeaderPtHex': tableHeaderPtHex,
    'tableBorderHex': tableBorderHex,
    'weekBarBgHex': weekBarBgHex,
    'weekBarBorderHex': weekBarBorderHex,
    'weekBarTextHex': weekBarTextHex,
    'weekBarSubTextHex': weekBarSubTextHex,
    'weekBarDotHex': weekBarDotHex,
    'dayEvenBgHex': dayEvenBgHex,
    'dayOddBgHex': dayOddBgHex,
    'dayColEvenBgHex': dayColEvenBgHex,
    'dayColOddBgHex': dayColOddBgHex,
    'dayInnerDividerHex': dayInnerDividerHex,
    'dayBottomDividerHex': dayBottomDividerHex,
    'dayNameTextHex': dayNameTextHex,
    'dayNumBgHex': dayNumBgHex,
    'timeBgHex': timeBgHex,
    'timeBorderHex': timeBorderHex,
    'timeTextHex': timeTextHex,
    'activityMainHex': activityMainHex,
    'activitySubHex': activitySubHex,
    'placeMainHex': placeMainHex,
    'placeSubHex': placeSubHex,
    'leaderTextHex': leaderTextHex,
    'tplBgHex': tplBgHex,
    'tplTextHex': tplTextHex,
    'tplBorderHex': tplBorderHex,
    'terrBgHex': terrBgHex,
    'terrTextHex': terrTextHex,
    'terrBorderHex': terrBorderHex,
    'footerBgHex': footerBgHex,
    'footerBorderHex': footerBorderHex,
    'footerTextHex': footerTextHex,
    'footerCenterTextHex': footerCenterTextHex,
  };

  FieldScheduleTemplateColors copyWith({
    String? headerStartHex,
    String? headerMidHex,
    String? headerEndHex,
    String? headerBorderHex,
    String? tableHeaderBgHex,
    String? dayNumBgHex,
    String? weekBarBgHex,
    String? pageBgHex,
  }) => FieldScheduleTemplateColors(
    pageBgHex: pageBgHex ?? this.pageBgHex,
    sheetBgHex: sheetBgHex,
    headerStartHex: headerStartHex ?? this.headerStartHex,
    headerMidHex: headerMidHex ?? this.headerMidHex,
    headerEndHex: headerEndHex ?? this.headerEndHex,
    headerBorderHex: headerBorderHex ?? this.headerBorderHex,
    eyebrowHex: eyebrowHex,
    titleHex: titleHex,
    subtitleHex: subtitleHex,
    dateChipBgHex: dateChipBgHex,
    dateChipBorderHex: dateChipBorderHex,
    tableHeaderBgHex: tableHeaderBgHex ?? this.tableHeaderBgHex,
    tableHeaderTicHex: tableHeaderTicHex,
    tableHeaderPtHex: tableHeaderPtHex,
    tableBorderHex: tableBorderHex,
    weekBarBgHex: weekBarBgHex ?? this.weekBarBgHex,
    weekBarBorderHex: weekBarBorderHex,
    weekBarTextHex: weekBarTextHex,
    weekBarSubTextHex: weekBarSubTextHex,
    weekBarDotHex: weekBarDotHex,
    dayEvenBgHex: dayEvenBgHex,
    dayOddBgHex: dayOddBgHex,
    dayColEvenBgHex: dayColEvenBgHex,
    dayColOddBgHex: dayColOddBgHex,
    dayInnerDividerHex: dayInnerDividerHex,
    dayBottomDividerHex: dayBottomDividerHex,
    dayNameTextHex: dayNameTextHex,
    dayNumBgHex: dayNumBgHex ?? this.dayNumBgHex,
    timeBgHex: timeBgHex,
    timeBorderHex: timeBorderHex,
    timeTextHex: timeTextHex,
    activityMainHex: activityMainHex,
    activitySubHex: activitySubHex,
    placeMainHex: placeMainHex,
    placeSubHex: placeSubHex,
    leaderTextHex: leaderTextHex,
    tplBgHex: tplBgHex,
    tplTextHex: tplTextHex,
    tplBorderHex: tplBorderHex,
    terrBgHex: terrBgHex,
    terrTextHex: terrTextHex,
    terrBorderHex: terrBorderHex,
    footerBgHex: footerBgHex,
    footerBorderHex: footerBorderHex,
    footerTextHex: footerTextHex,
    footerCenterTextHex: footerCenterTextHex,
  );
}

/// Escala tipográfica do modelo declarativo (em pontos tipográficos `pt`).
class FieldScheduleTemplateTypography {
  final String fontId;
  final double eyebrowPt;
  final double dateChipPt;
  final double titlePt;
  final double subtitlePt;
  final double legendPt;
  final double weekBarPt;
  final double thTicPt;
  final double thPtPt;
  final double dayNamePt;
  final double dayNumPt;
  final double timePt;
  final double locTagPt;
  final double actMainPt;
  final double actSubPt;
  final double placeMainPt;
  final double placeSubPt;
  final double leaderPt;
  final double tplPt;
  final double terrCodePt;
  final double wildcardPt;
  final double footerPt;

  const FieldScheduleTemplateTypography({
    this.fontId = 'noto_sans',
    this.eyebrowPt = 8.2,
    this.dateChipPt = 8.2,
    this.titlePt = 18.0,
    this.subtitlePt = 9.8,
    this.legendPt = 8.0,
    this.weekBarPt = 9.5,
    this.thTicPt = 7.8,
    this.thPtPt = 6.7,
    this.dayNamePt = 7.6,
    this.dayNumPt = 10.5,
    this.timePt = 8.6,
    this.locTagPt = 6.8,
    this.actMainPt = 8.3,
    this.actSubPt = 7.6,
    this.placeMainPt = 8.2,
    this.placeSubPt = 7.3,
    this.leaderPt = 8.3,
    this.tplPt = 7.5,
    this.terrCodePt = 7.4,
    this.wildcardPt = 10.0,
    this.footerPt = 7.6,
  });

  factory FieldScheduleTemplateTypography.fromJson(Map<String, dynamic> json) {
    const d = FieldScheduleTemplateTypography();
    double numOr(String k, double fb) =>
        ((json[k] as num?)?.toDouble() ?? fb).clamp(5.0, 36.0);
    return FieldScheduleTemplateTypography(
      fontId: json['fontId']?.toString() ?? d.fontId,
      eyebrowPt: numOr('eyebrowPt', d.eyebrowPt),
      dateChipPt: numOr('dateChipPt', d.dateChipPt),
      titlePt: numOr('titlePt', d.titlePt),
      subtitlePt: numOr('subtitlePt', d.subtitlePt),
      legendPt: numOr('legendPt', d.legendPt),
      weekBarPt: numOr('weekBarPt', d.weekBarPt),
      thTicPt: numOr('thTicPt', d.thTicPt),
      thPtPt: numOr('thPtPt', d.thPtPt),
      dayNamePt: numOr('dayNamePt', d.dayNamePt),
      dayNumPt: numOr('dayNumPt', d.dayNumPt),
      timePt: numOr('timePt', d.timePt),
      locTagPt: numOr('locTagPt', d.locTagPt),
      actMainPt: numOr('actMainPt', d.actMainPt),
      actSubPt: numOr('actSubPt', d.actSubPt),
      placeMainPt: numOr('placeMainPt', d.placeMainPt),
      placeSubPt: numOr('placeSubPt', d.placeSubPt),
      leaderPt: numOr('leaderPt', d.leaderPt),
      tplPt: numOr('tplPt', d.tplPt),
      terrCodePt: numOr('terrCodePt', d.terrCodePt),
      wildcardPt: numOr('wildcardPt', d.wildcardPt),
      footerPt: numOr('footerPt', d.footerPt),
    );
  }

  Map<String, dynamic> toJson() => {
    'fontId': fontId,
    'eyebrowPt': eyebrowPt,
    'dateChipPt': dateChipPt,
    'titlePt': titlePt,
    'subtitlePt': subtitlePt,
    'legendPt': legendPt,
    'weekBarPt': weekBarPt,
    'thTicPt': thTicPt,
    'thPtPt': thPtPt,
    'dayNamePt': dayNamePt,
    'dayNumPt': dayNumPt,
    'timePt': timePt,
    'locTagPt': locTagPt,
    'actMainPt': actMainPt,
    'actSubPt': actSubPt,
    'placeMainPt': placeMainPt,
    'placeSubPt': placeSubPt,
    'leaderPt': leaderPt,
    'tplPt': tplPt,
    'terrCodePt': terrCodePt,
    'wildcardPt': wildcardPt,
    'footerPt': footerPt,
  };

  FieldScheduleTemplateTypography copyWith({
    String? fontId,
    double? titlePt,
    double? subtitlePt,
    double? weekBarPt,
    double? dayNumPt,
    double? timePt,
    double? actMainPt,
    double? actSubPt,
    double? placeMainPt,
    double? leaderPt,
  }) => FieldScheduleTemplateTypography(
    fontId: fontId ?? this.fontId,
    eyebrowPt: eyebrowPt,
    dateChipPt: dateChipPt,
    titlePt: titlePt ?? this.titlePt,
    subtitlePt: subtitlePt ?? this.subtitlePt,
    legendPt: legendPt,
    weekBarPt: weekBarPt ?? this.weekBarPt,
    thTicPt: thTicPt,
    thPtPt: thPtPt,
    dayNamePt: dayNamePt,
    dayNumPt: dayNumPt ?? this.dayNumPt,
    timePt: timePt ?? this.timePt,
    locTagPt: locTagPt,
    actMainPt: actMainPt ?? this.actMainPt,
    actSubPt: actSubPt ?? this.actSubPt,
    placeMainPt: placeMainPt ?? this.placeMainPt,
    placeSubPt: placeSubPt,
    leaderPt: leaderPt ?? this.leaderPt,
    tplPt: tplPt,
    terrCodePt: terrCodePt,
    wildcardPt: wildcardPt,
    footerPt: footerPt,
  );
}

/// Modelo declarativo completo para Importação, Exportação e Edição Visual de layouts PDF
/// da Programação Mensal de Campo sem alterar código Dart.
class FieldSchedulePdfTemplate {
  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final String id;
  final String name;
  final String description;
  final bool isBuiltIn;
  final String
  pageFormat; // 'a4_portrait' | 'a4_landscape' | 'wide_270_multipage'
  final double marginTopMm;
  final double marginRightMm;
  final double marginBottomMm;
  final double marginLeftMm;
  final List<double>
  columnWidthsPct; // 6 colunas: Dia, Hora, Ativ, Local, Dir, Terr
  final FieldScheduleTemplateColors colors;
  final FieldScheduleTemplateTypography typography;
  final double headerBorderBottomPt;
  final double headerRadiusPt;
  final double cellPadVPt;
  final double cellPadHPt;
  final bool showMetaWeekBanner;
  final bool showLegendBar;
  final bool showFooterIllustrations;
  final bool showFooterBar;
  final int illustrationWidthPct;
  final String colDayTic;
  final String colDayPt;
  final String colTimeTic;
  final String colTimePt;
  final String colActivityTic;
  final String colActivityPt;
  final String colPlaceTic;
  final String colPlacePt;
  final String colLeaderTic;
  final String colLeaderPt;
  final String colTerritoryTic;
  final String colTerritoryPt;

  const FieldSchedulePdfTemplate({
    this.schemaVersion = currentSchemaVersion,
    required this.id,
    required this.name,
    this.description = '',
    this.isBuiltIn = false,
    this.pageFormat = 'a4_portrait',
    this.marginTopMm = 11.0,
    this.marginRightMm = 10.0,
    this.marginBottomMm = 13.0,
    this.marginLeftMm = 10.0,
    this.columnWidthsPct = const [11.0, 8.5, 41.0, 17.5, 12.0, 10.0],
    this.colors = const FieldScheduleTemplateColors(),
    this.typography = const FieldScheduleTemplateTypography(),
    this.headerBorderBottomPt = 3.5,
    this.headerRadiusPt = 10.0,
    this.cellPadVPt = 5.5,
    this.cellPadHPt = 7.0,
    this.showMetaWeekBanner = false,
    this.showLegendBar = true,
    this.showFooterIllustrations = true,
    this.showFooterBar = true,
    this.illustrationWidthPct = 60,
    this.colDayTic = 'NGUNEÜ̃',
    this.colDayPt = 'DIA',
    this.colTimeTic = 'ORA',
    this.colTimePt = 'HORÁRIO',
    this.colActivityTic = 'PURACÜ',
    this.colActivityPt = 'ATIVIDADE',
    this.colPlaceTic = 'NGETÁ',
    this.colPlacePt = 'LOCAL (SAÍDA)',
    this.colLeaderTic = 'NAMAÃ CUÁ\'CÜ',
    this.colLeaderPt = 'DIRIGENTE',
    this.colTerritoryTic = 'MAPAPANE',
    this.colTerritoryPt = 'TERRITÓRIO',
  });

  /// Opção 1 Padrão: Modelo Oficial A4 Retrato Multi-Página (100% fiel à especificação).
  factory FieldSchedulePdfTemplate.officialA4Default() =>
      const FieldSchedulePdfTemplate(
        id: 'ticuna_official_a4',
        name: '1 · Oficial A4 Multi-Página (Padrão Ticuna / PT)',
        description: 'Padrão oficial em A4 Retrato com repetição de cabeçalho, divisão sem órfãos, legenda colorida, Noto Sans e ilustração final protegida.',
        isBuiltIn: true,
        pageFormat: 'a4_portrait',
        marginTopMm: 11.0,
        marginRightMm: 10.0,
        marginBottomMm: 13.0,
        marginLeftMm: 10.0,
        columnWidthsPct: [11.0, 8.5, 41.0, 17.5, 12.0, 10.0],
        colors: FieldScheduleTemplateColors(),
        typography: FieldScheduleTemplateTypography(),
        headerBorderBottomPt: 3.5,
        headerRadiusPt: 10.0,
        cellPadVPt: 5.5,
        cellPadHPt: 7.0,
        showMetaWeekBanner: false,
        illustrationWidthPct: 60,
      );

  /// Opção 2: Modelo Cartão Largo (270mm) atualizado para paginação Multi-Página com quebras limpas.
  factory FieldSchedulePdfTemplate.wideCardMultiPage() =>
      const FieldSchedulePdfTemplate(
        id: 'ticuna_official',
        name: '2 · Cartão Largo Multi-Página (Ticuna / PT)',
        description: 'Formato cartão largo 270mm com pílula de semana no topo e quebra automática em múltiplas páginas preservando semanas e dias inteiros.',
        isBuiltIn: true,
        pageFormat: 'wide_270_multipage',
        marginTopMm: 10.0,
        marginRightMm: 10.0,
        marginBottomMm: 12.0,
        marginLeftMm: 10.0,
        columnWidthsPct: [11.8, 8.5, 40.2, 17.5, 12.0, 10.0],
        colors: FieldScheduleTemplateColors(
          tableBorderHex: '#D5DFEC',
          weekBarBgHex: '#F3F7FD',
          weekBarBorderHex: '#C8D7EE',
          dayBottomDividerHex: '#C8D5E6',
          footerTextHex: '#64748B',
          footerCenterTextHex: '#334155',
        ),
        typography: FieldScheduleTemplateTypography(
          eyebrowPt: 9.2,
          dateChipPt: 9.2,
          titlePt: 21.5,
          subtitlePt: 11.2,
          legendPt: 8.8,
          weekBarPt: 10.8,
          thTicPt: 8.6,
          thPtPt: 7.3,
          dayNamePt: 8.4,
          dayNumPt: 11.8,
          timePt: 9.6,
          locTagPt: 7.4,
          actMainPt: 9.2,
          actSubPt: 8.4,
          placeMainPt: 9.0,
          placeSubPt: 8.0,
          leaderPt: 9.1,
          tplPt: 8.3,
          terrCodePt: 8.2,
          wildcardPt: 11.0,
          footerPt: 8.1,
        ),
        headerBorderBottomPt: 4.0,
        headerRadiusPt: 14.0,
        cellPadVPt: 7.5,
        cellPadHPt: 8.0,
        showMetaWeekBanner: true,
        illustrationWidthPct: 62,
      );

  factory FieldSchedulePdfTemplate.fromBuiltInStyle(
    FieldSchedulePdfStyle style,
  ) {
    return switch (style) {
      FieldSchedulePdfStyle.ticunaOfficialA4 =>
        FieldSchedulePdfTemplate.officialA4Default(),
      FieldSchedulePdfStyle.ticunaOfficial =>
        FieldSchedulePdfTemplate.wideCardMultiPage(),
      _ => FieldSchedulePdfTemplate.officialA4Default().copyWith(
        id: style.id,
        name: style.name,
        description: style.description,
        isBuiltIn: true,
      ),
    };
  }

  factory FieldSchedulePdfTemplate.fromJson(Map<String, dynamic> json) {
    final fb = json['pageFormat']?.toString() == 'wide_270_multipage'
        ? FieldSchedulePdfTemplate.wideCardMultiPage()
        : FieldSchedulePdfTemplate.officialA4Default();

    final rawCols = ((json['columnWidthsPct'] as List?) ?? const [])
        .whereType<num>()
        .map((e) => e.toDouble().clamp(4.0, 70.0))
        .toList();
    final cols = rawCols.length == 6 ? rawCols : fb.columnWidthsPct;

    double dbl(String key, double def, double min, double max) =>
        ((json[key] as num?)?.toDouble() ?? def).clamp(min, max);

    return FieldSchedulePdfTemplate(
      schemaVersion:
          (json['schemaVersion'] as num?)?.toInt() ?? currentSchemaVersion,
      id: (json['id']?.toString().trim().isNotEmpty == true)
          ? json['id'].toString().trim()
          : 'custom_${const Uuid().v4()}',
      name: (json['name']?.toString().trim().isNotEmpty == true)
          ? json['name'].toString().trim()
          : 'Modelo Personalizado',
      description: json['description']?.toString() ?? '',
      isBuiltIn: json['isBuiltIn'] == true,
      pageFormat: json['pageFormat']?.toString() ?? fb.pageFormat,
      marginTopMm: dbl('marginTopMm', fb.marginTopMm, 4, 30),
      marginRightMm: dbl('marginRightMm', fb.marginRightMm, 4, 30),
      marginBottomMm: dbl('marginBottomMm', fb.marginBottomMm, 4, 30),
      marginLeftMm: dbl('marginLeftMm', fb.marginLeftMm, 4, 30),
      columnWidthsPct: cols,
      colors: json['colors'] is Map
          ? FieldScheduleTemplateColors.fromJson(
              Map<String, dynamic>.from(json['colors'] as Map),
            )
          : fb.colors,
      typography: json['typography'] is Map
          ? FieldScheduleTemplateTypography.fromJson(
              Map<String, dynamic>.from(json['typography'] as Map),
            )
          : fb.typography,
      headerBorderBottomPt: dbl(
        'headerBorderBottomPt',
        fb.headerBorderBottomPt,
        0,
        10,
      ),
      headerRadiusPt: dbl('headerRadiusPt', fb.headerRadiusPt, 0, 24),
      cellPadVPt: dbl('cellPadVPt', fb.cellPadVPt, 2, 16),
      cellPadHPt: dbl('cellPadHPt', fb.cellPadHPt, 2, 16),
      showMetaWeekBanner: json['showMetaWeekBanner'] is bool
          ? json['showMetaWeekBanner'] as bool
          : fb.showMetaWeekBanner,
      showLegendBar: json['showLegendBar'] != false,
      showFooterIllustrations: json['showFooterIllustrations'] != false,
      showFooterBar: json['showFooterBar'] != false,
      illustrationWidthPct:
          ((json['illustrationWidthPct'] as num?)?.toInt() ??
                  fb.illustrationWidthPct)
              .clamp(25, 100),
      colDayTic: json['colDayTic']?.toString() ?? fb.colDayTic,
      colDayPt: json['colDayPt']?.toString() ?? fb.colDayPt,
      colTimeTic: json['colTimeTic']?.toString() ?? fb.colTimeTic,
      colTimePt: json['colTimePt']?.toString() ?? fb.colTimePt,
      colActivityTic: json['colActivityTic']?.toString() ?? fb.colActivityTic,
      colActivityPt: json['colActivityPt']?.toString() ?? fb.colActivityPt,
      colPlaceTic: json['colPlaceTic']?.toString() ?? fb.colPlaceTic,
      colPlacePt: json['colPlacePt']?.toString() ?? fb.colPlacePt,
      colLeaderTic: json['colLeaderTic']?.toString() ?? fb.colLeaderTic,
      colLeaderPt: json['colLeaderPt']?.toString() ?? fb.colLeaderPt,
      colTerritoryTic:
          json['colTerritoryTic']?.toString() ?? fb.colTerritoryTic,
      colTerritoryPt: json['colTerritoryPt']?.toString() ?? fb.colTerritoryPt,
    );
  }

  /// Faz parsing seguro a partir de JSON externo colado ou importado de arquivo.
  static FieldSchedulePdfTemplate parseJson(String rawJson) {
    final clean = rawJson.trim();
    if (clean.isEmpty) {
      throw const FormatException('O conteúdo do modelo está vazio.');
    }
    final decoded = jsonDecode(clean);
    if (decoded is! Map) {
      throw const FormatException(
        'O JSON do modelo deve ser um objeto { ... } válido.',
      );
    }
    final map = Map<String, dynamic>.from(decoded);
    if (!map.containsKey('name') &&
        !map.containsKey('colors') &&
        !map.containsKey('typography')) {
      throw const FormatException(
        'JSON não reconhecido como modelo de Programação de Campo.',
      );
    }
    return FieldSchedulePdfTemplate.fromJson(map).copyWith(isBuiltIn: false);
  }

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'id': id,
    'name': name,
    'description': description,
    'isBuiltIn': isBuiltIn,
    'pageFormat': pageFormat,
    'marginTopMm': marginTopMm,
    'marginRightMm': marginRightMm,
    'marginBottomMm': marginBottomMm,
    'marginLeftMm': marginLeftMm,
    'columnWidthsPct': columnWidthsPct,
    'colors': colors.toJson(),
    'typography': typography.toJson(),
    'headerBorderBottomPt': headerBorderBottomPt,
    'headerRadiusPt': headerRadiusPt,
    'cellPadVPt': cellPadVPt,
    'cellPadHPt': cellPadHPt,
    'showMetaWeekBanner': showMetaWeekBanner,
    'showLegendBar': showLegendBar,
    'showFooterIllustrations': showFooterIllustrations,
    'showFooterBar': showFooterBar,
    'illustrationWidthPct': illustrationWidthPct,
    'colDayTic': colDayTic,
    'colDayPt': colDayPt,
    'colTimeTic': colTimeTic,
    'colTimePt': colTimePt,
    'colActivityTic': colActivityTic,
    'colActivityPt': colActivityPt,
    'colPlaceTic': colPlaceTic,
    'colPlacePt': colPlacePt,
    'colLeaderTic': colLeaderTic,
    'colLeaderPt': colLeaderPt,
    'colTerritoryTic': colTerritoryTic,
    'colTerritoryPt': colTerritoryPt,
  };

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  FieldSchedulePdfTemplate copyWith({
    String? id,
    String? name,
    String? description,
    bool? isBuiltIn,
    String? pageFormat,
    double? marginTopMm,
    double? marginRightMm,
    double? marginBottomMm,
    double? marginLeftMm,
    List<double>? columnWidthsPct,
    FieldScheduleTemplateColors? colors,
    FieldScheduleTemplateTypography? typography,
    double? headerBorderBottomPt,
    double? headerRadiusPt,
    double? cellPadVPt,
    double? cellPadHPt,
    bool? showMetaWeekBanner,
    bool? showLegendBar,
    bool? showFooterIllustrations,
    bool? showFooterBar,
    int? illustrationWidthPct,
  }) => FieldSchedulePdfTemplate(
    schemaVersion: schemaVersion,
    id: id ?? this.id,
    name: name ?? this.name,
    description: description ?? this.description,
    isBuiltIn: isBuiltIn ?? this.isBuiltIn,
    pageFormat: pageFormat ?? this.pageFormat,
    marginTopMm: marginTopMm ?? this.marginTopMm,
    marginRightMm: marginRightMm ?? this.marginRightMm,
    marginBottomMm: marginBottomMm ?? this.marginBottomMm,
    marginLeftMm: marginLeftMm ?? this.marginLeftMm,
    columnWidthsPct: columnWidthsPct ?? this.columnWidthsPct,
    colors: colors ?? this.colors,
    typography: typography ?? this.typography,
    headerBorderBottomPt: headerBorderBottomPt ?? this.headerBorderBottomPt,
    headerRadiusPt: headerRadiusPt ?? this.headerRadiusPt,
    cellPadVPt: cellPadVPt ?? this.cellPadVPt,
    cellPadHPt: cellPadHPt ?? this.cellPadHPt,
    showMetaWeekBanner: showMetaWeekBanner ?? this.showMetaWeekBanner,
    showLegendBar: showLegendBar ?? this.showLegendBar,
    showFooterIllustrations:
        showFooterIllustrations ?? this.showFooterIllustrations,
    showFooterBar: showFooterBar ?? this.showFooterBar,
    illustrationWidthPct: illustrationWidthPct ?? this.illustrationWidthPct,
    colDayTic: colDayTic,
    colDayPt: colDayPt,
    colTimeTic: colTimeTic,
    colTimePt: colTimePt,
    colActivityTic: colActivityTic,
    colActivityPt: colActivityPt,
    colPlaceTic: colPlaceTic,
    colPlacePt: colPlacePt,
    colLeaderTic: colLeaderTic,
    colLeaderPt: colLeaderPt,
    colTerritoryTic: colTerritoryTic,
    colTerritoryPt: colTerritoryPt,
  );
}

/// Exportador fiel HTML5/CSS (`@page` + WeasyPrint-ready) desacoplado do motor PDF Dart.
class FieldScheduleHtmlExporter {
  FieldScheduleHtmlExporter._();

  static String _esc(String raw) => raw
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static String exportHtml(
    FieldScheduleRenderPayload payload,
    FieldSchedulePdfTemplate tpl,
  ) {
    final c = tpl.colors;
    final t = tpl.typography;
    final pageCssSize = switch (tpl.pageFormat) {
      'wide_270_multipage' => '270mm 381.8mm',
      'a4_landscape' => 'A4 landscape',
      _ => 'A4 portrait',
    };
    final legendMap = <String, FieldScheduleLegendItem>{
      for (final item in payload.meta.legend) item.key: item,
    };

    final buf = StringBuffer();
    buf.writeln('<!DOCTYPE html>');
    buf.writeln('<html lang="pt-BR">');
    buf.writeln('<head>');
    buf.writeln('<meta charset="utf-8" />');
    buf.writeln('<title>${_esc(payload.meta.title)}</title>');
    buf.writeln('<style>');
    buf.writeln(
      '@page { size: $pageCssSize; margin: ${tpl.marginTopMm}mm ${tpl.marginRightMm}mm ${tpl.marginBottomMm}mm ${tpl.marginLeftMm}mm; background: ${c.pageBgHex}; }',
    );
    buf.writeln('* { box-sizing: border-box; margin: 0; padding: 0; }');
    buf.writeln(
      'body { font-family: "Noto Sans", "DejaVu Sans", sans-serif; background: ${c.pageBgHex}; -webkit-font-smoothing: antialiased; }',
    );
    buf.writeln(
      '.header { background: linear-gradient(135deg, ${c.headerStartHex} 0%, ${c.headerMidHex} 60%, ${c.headerEndHex} 100%); border-bottom: ${tpl.headerBorderBottomPt}px solid ${c.headerBorderHex}; border-radius: ${tpl.headerRadiusPt}px ${tpl.headerRadiusPt}px 0 0; padding: 16px 20px 14px 20px; color: ${c.titleHex}; }',
    );
    buf.writeln(
      '.header-top { display: flex; justify-content: space-between; align-items: center; gap: 12px; }',
    );
    buf.writeln(
      '.eyebrow { font-size: ${t.eyebrowPt}pt; font-weight: 600; letter-spacing: 1.3px; text-transform: uppercase; color: ${c.eyebrowHex}; }',
    );
    buf.writeln(
      '.period-badge { font-size: ${t.dateChipPt}pt; font-weight: 600; padding: 3.5px 12px; border-radius: 999px; white-space: nowrap; background: rgba(255,255,255,0.14); border: 1px solid rgba(255,255,255,0.28); color: #FFFFFF; }',
    );
    buf.writeln(
      '.main-title { font-size: ${t.titlePt}pt; font-weight: 700; letter-spacing: 0.5px; line-height: 1.25; color: ${c.titleHex}; margin-top: 6px; }',
    );
    buf.writeln(
      '.sub-title { font-size: ${t.subtitlePt}pt; font-weight: 400; letter-spacing: 0.2px; color: ${c.subtitleHex}; margin-top: 3px; }',
    );
    buf.writeln(
      '.legend-bar { background: ${c.footerBgHex}; border: 1px solid ${c.tableBorderHex}; border-top: none; padding: 8px 16px; display: flex; flex-wrap: wrap; justify-content: center; gap: 8px; }',
    );
    buf.writeln(
      '.legend-item { font-size: ${t.legendPt}pt; font-weight: 600; color: #334155; padding: 2.5px 10px; border-radius: 999px; background: #FFFFFF; border: 1px solid #DCE4F0; white-space: nowrap; display: inline-flex; align-items: center; gap: 6px; }',
    );
    buf.writeln(
      '.legend-dot { width: 8px; height: 8px; border-radius: 50%; display: inline-block; }',
    );
    buf.writeln(
      'table.sched { width: 100%; border-collapse: collapse; table-layout: fixed; border: 1px solid ${c.tableBorderHex}; background: ${c.sheetBgHex}; }',
    );
    buf.writeln('thead { display: table-header-group; }');
    buf.writeln('tr { break-inside: avoid; page-break-inside: avoid; }');
    buf.writeln(
      'thead th { background: ${c.tableHeaderBgHex}; padding: 8px 6px; border-right: 1px solid rgba(255,255,255,0.12); text-align: center; }',
    );
    buf.writeln('thead th:last-child { border-right: none; }');
    buf.writeln(
      '.th-tic { font-size: ${t.thTicPt}pt; font-weight: 700; letter-spacing: 0.3px; color: ${c.tableHeaderTicHex}; line-height: 1.25; white-space: nowrap; }',
    );
    buf.writeln(
      '.th-pt { font-size: ${t.thPtPt}pt; font-weight: 600; letter-spacing: 0.45px; color: ${c.tableHeaderPtHex}; margin-top: 1.5px; white-space: nowrap; }',
    );
    buf.writeln(
      'tr.week-divider { break-after: avoid; page-break-after: avoid; }',
    );
    buf.writeln(
      '.week-bar { font-size: ${t.weekBarPt}pt; font-weight: 700; text-align: center; padding: 6px 14px; background: ${c.weekBarBgHex}; color: ${c.weekBarTextHex}; border-top: 1.5px solid ${c.weekBarBorderHex}; border-bottom: 1.5px solid ${c.weekBarBorderHex}; }',
    );
    buf.writeln('.week-dot { color: ${c.weekBarDotHex}; margin: 0 7px; }');
    buf.writeln(
      '.week-sub { font-weight: 500; color: ${c.weekBarSubTextHex}; }',
    );
    buf.writeln(
      'tbody td { padding: ${tpl.cellPadVPt}px ${tpl.cellPadHPt}px; border-bottom: 1px solid ${c.dayInnerDividerHex}; vertical-align: middle; }',
    );
    buf.writeln(
      'tr.day-last td { border-bottom: 1.5px solid ${c.dayBottomDividerHex}; }',
    );
    buf.writeln(
      'td.col-day { text-align: center; border-right: 1.5px solid ${c.tableBorderHex}; }',
    );
    buf.writeln(
      '.day-name { font-size: ${t.dayNamePt}pt; font-weight: 700; letter-spacing: 0.4px; color: ${c.dayNameTextHex}; white-space: nowrap; }',
    );
    buf.writeln(
      '.day-num { display: inline-block; margin-top: 3px; font-size: ${t.dayNumPt}pt; font-weight: 700; line-height: 1.2; min-width: 28px; padding: 2.5px 7px; border-radius: 6px; background: ${c.dayNumBgHex}; color: #FFFFFF; }',
    );
    buf.writeln(
      '.time-pill { font-size: ${t.timePt}pt; font-weight: 700; color: ${c.timeTextHex}; background: ${c.timeBgHex}; border: 1px solid ${c.timeBorderHex}; padding: 3px 6px; border-radius: 6px; white-space: nowrap; font-variant-numeric: tabular-nums; display: inline-block; }',
    );
    buf.writeln('.act-block { padding-left: 8px; }');
    buf.writeln(
      '.loc-tag { font-size: ${t.locTagPt}pt; font-weight: 700; text-transform: uppercase; letter-spacing: 0.35px; padding: 1px 5.5px; border-radius: 3.5px; margin-right: 5px; white-space: nowrap; display: inline-block; }',
    );
    buf.writeln(
      '.act-ticuna { font-size: ${t.actMainPt}pt; font-weight: 600; color: ${c.activityMainHex}; line-height: 1.35; }',
    );
    buf.writeln(
      '.act-pt { font-size: ${t.actSubPt}pt; font-weight: 500; color: ${c.activitySubHex}; margin-top: 1px; line-height: 1.3; }',
    );
    buf.writeln(
      '.place-main { font-size: ${t.placeMainPt}pt; font-weight: 600; color: ${c.placeMainHex}; line-height: 1.3; }',
    );
    buf.writeln(
      '.place-sub { font-size: ${t.placeSubPt}pt; font-weight: 400; color: ${c.placeSubHex}; margin-top: 1px; line-height: 1.25; }',
    );
    buf.writeln(
      '.leader-name { font-size: ${t.leaderPt}pt; font-weight: 600; color: ${c.leaderTextHex}; line-height: 1.28; white-space: nowrap; text-align: center; }',
    );
    buf.writeln(
      '.terr-pill { font-size: ${t.tplPt}pt; font-weight: 700; padding: 2.5px 8px; border-radius: 5px; background: ${c.tplBgHex}; color: ${c.tplTextHex}; border: 1px solid ${c.tplBorderHex}; white-space: nowrap; display: inline-block; }',
    );
    buf.writeln(
      '.terr-code { font-size: ${t.terrCodePt}pt; font-weight: 700; color: ${c.terrTextHex}; background: ${c.terrBgHex}; border: 1px solid ${c.terrBorderHex}; padding: 1.5px 6px; margin: 1px 0; border-radius: 4px; white-space: nowrap; display: block; }',
    );
    buf.writeln(
      '.final-closing { break-inside: avoid; page-break-inside: avoid; background: ${c.sheetBgHex}; border: 1px solid ${c.tableBorderHex}; border-top: none; border-radius: 0 0 ${tpl.headerRadiusPt}px ${tpl.headerRadiusPt}px; overflow: hidden; }',
    );
    buf.writeln(
      '.footer-bar { font-size: ${t.footerPt}pt; font-weight: 500; color: ${c.footerTextHex}; background: ${c.footerBgHex}; border-top: 1px solid ${c.tableBorderHex}; padding: 8px 16px; display: flex; justify-content: space-between; align-items: center; gap: 12px; }',
    );
    buf.writeln(
      '.footer-center { font-weight: 600; color: ${c.footerCenterTextHex}; text-align: center; }',
    );
    buf.writeln('</style>');
    buf.writeln('</head>');
    buf.writeln('<body>');
    buf.writeln('<div class="header">');
    buf.writeln('<div class="header-top">');
    buf.writeln(
      '<div class="eyebrow">${_esc(TicunaUnicodeHelper.toPdfPrecomposed(payload.meta.eyebrow))}</div>',
    );
    buf.writeln(
      '<div class="period-badge">${_esc(payload.meta.periodBadge)}</div>',
    );
    buf.writeln('</div>');
    buf.writeln(
      '<div class="main-title">${_esc(TicunaUnicodeHelper.toPdfPrecomposed(payload.meta.title))}</div>',
    );
    buf.writeln(
      '<div class="sub-title">${_esc(TicunaUnicodeHelper.toPdfPrecomposed(payload.meta.subtitle))}</div>',
    );
    buf.writeln('</div>');

    if (tpl.showLegendBar && payload.meta.legend.isNotEmpty) {
      buf.writeln('<div class="legend-bar">');
      for (final leg in payload.meta.legend) {
        buf.writeln(
          '<span class="legend-item"><span class="legend-dot" style="background:${_esc(leg.colorHex)}"></span>${_esc(leg.label)}</span>',
        );
      }
      buf.writeln('</div>');
    }

    buf.writeln('<table class="sched">');
    buf.writeln('<colgroup>');
    for (final w in tpl.columnWidthsPct) {
      buf.writeln('<col style="width: ${w.toStringAsFixed(2)}%;" />');
    }
    buf.writeln('</colgroup>');
    buf.writeln('<thead><tr>');
    buf.writeln(
      '<th><div class="th-tic">${_esc(tpl.colDayTic)}</div><div class="th-pt">${_esc(tpl.colDayPt)}</div></th>',
    );
    buf.writeln(
      '<th><div class="th-tic">${_esc(tpl.colTimeTic)}</div><div class="th-pt">${_esc(tpl.colTimePt)}</div></th>',
    );
    buf.writeln(
      '<th style="text-align:left;padding-left:10px;"><div class="th-tic">${_esc(tpl.colActivityTic)}</div><div class="th-pt">${_esc(tpl.colActivityPt)}</div></th>',
    );
    buf.writeln(
      '<th style="text-align:left;padding-left:8px;"><div class="th-tic">${_esc(tpl.colPlaceTic)}</div><div class="th-pt">${_esc(tpl.colPlacePt)}</div></th>',
    );
    buf.writeln(
      '<th><div class="th-tic">${_esc(tpl.colLeaderTic)}</div><div class="th-pt">${_esc(tpl.colLeaderPt)}</div></th>',
    );
    buf.writeln(
      '<th><div class="th-tic">${_esc(tpl.colTerritoryTic)}</div><div class="th-pt">${_esc(tpl.colTerritoryPt)}</div></th>',
    );
    buf.writeln('</tr></thead>');
    buf.writeln('<tbody>');

    for (final wk in payload.weeks) {
      buf.writeln('<tr class="week-divider"><td colspan="6" class="week-bar">');
      buf.write(_esc(TicunaUnicodeHelper.toPdfPrecomposed(wk.label)));
      if (wk.sublabel.isNotEmpty) {
        buf.write('<span class="week-dot">•</span>');
        buf.write('<span class="week-sub">${_esc(wk.sublabel)}</span>');
      }
      buf.writeln('</td></tr>');

      for (var dIdx = 0; dIdx < wk.days.length; dIdx++) {
        final day = wk.days[dIdx];
        final isOddSeq = dIdx.isOdd;
        final dayBg = day.isHoliday
            ? '#FEF3C7'
            : (day.isScVisit
                  ? '#DBEAFE'
                  : (isOddSeq ? c.dayColOddBgHex : c.dayColEvenBgHex));
        final rowBg = day.isHoliday
            ? '#FFFBEB'
            : (day.isScVisit
                  ? '#F0F7FF'
                  : (isOddSeq ? c.dayOddBgHex : c.dayEvenBgHex));

        for (var rIdx = 0; rIdx < day.rows.length; rIdx++) {
          final row = day.rows[rIdx];
          final isLastRow = rIdx == day.rows.length - 1;
          final reg =
              legendMap[row.locationKey] ??
              const FieldScheduleLegendItem(
                key: 'cidade',
                label: 'Cidade',
                colorHex: '#1D4ED8',
              );
          buf.writeln(
            '<tr class="${isLastRow ? 'day-last' : ''}" style="background:$rowBg">',
          );
          if (rIdx == 0) {
            buf.writeln(
              '<td class="col-day" rowspan="${day.rows.length}" style="background:$dayBg;">',
            );
            buf.writeln('<div class="day-name">${_esc(day.dayLabel)}</div>');
            if (day.dayNumber.isNotEmpty) {
              buf.writeln('<div class="day-num">${_esc(day.dayNumber)}</div>');
            }
            if (day.specialBadge.isNotEmpty) {
              buf.writeln(
                '<div style="font-size:6.5pt;margin-top:3px;font-weight:600;color:#B45309;">${_esc(day.specialBadge)}</div>',
              );
            }
            buf.writeln('</td>');
          }
          buf.writeln(
            '<td style="text-align:center;"><span class="time-pill">${_esc(row.time)}</span></td>',
          );
          buf.writeln(
            '<td><div class="act-block" style="border-left:3px solid ${_esc(reg.colorHex)};">',
          );
          buf.writeln(
            '<div class="act-ticuna"><span class="loc-tag" style="background:${_esc(reg.tagBgHex)};color:${_esc(reg.tagTextHex)};">${_esc(row.locationLabel)}</span>${_esc(TicunaUnicodeHelper.toPdfPrecomposed(row.primaryText))}</div>',
          );
          if (row.secondaryText.isNotEmpty) {
            buf.writeln(
              '<div class="act-pt">${_esc(TicunaUnicodeHelper.toPdfPrecomposed(row.secondaryText))}</div>',
            );
          }
          buf.writeln('</div></td>');
          buf.writeln('<td>');
          buf.writeln(
            '<div class="place-main">${_esc(TicunaUnicodeHelper.toPdfPrecomposed(row.placeMain))}</div>',
          );
          if (row.placeSub.isNotEmpty) {
            buf.writeln(
              '<div class="place-sub">${_esc(TicunaUnicodeHelper.toPdfPrecomposed(row.placeSub))}</div>',
            );
          }
          buf.writeln('</td>');
          buf.writeln(
            '<td><div class="leader-name">${_esc(row.leader.replaceAll(' e ', ' e<br/>'))}</div></td>',
          );
          buf.writeln('<td style="text-align:center;">');
          if (row.isTpl) {
            buf.writeln('<span class="terr-pill">TPL</span>');
          } else if (row.territories.isEmpty) {
            buf.writeln(
              '<span style="font-size:${t.wildcardPt}pt;font-weight:700;color:#94A3B8;">*</span>',
            );
          } else {
            for (final terr in row.territories) {
              buf.writeln('<span class="terr-code">${_esc(terr)}</span>');
            }
          }
          buf.writeln('</td>');
          buf.writeln('</tr>');
        }
      }
    }

    buf.writeln('</tbody></table>');
    buf.writeln('<div class="final-closing">');
    if (tpl.showFooterBar) {
      buf.writeln('<div class="footer-bar">');
      buf.writeln('<span>${_esc(payload.meta.footer.left)}</span>');
      buf.writeln(
        '<span class="footer-center">${_esc(payload.meta.footer.center)}</span>',
      );
      buf.writeln('<span>${_esc(payload.meta.footer.right)}</span>');
      buf.writeln('</div>');
    }
    buf.writeln('</div>');
    buf.writeln('</body></html>');
    return buf.toString();
  }
}
