import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import 'hourglass_report_attendance_dialogs.dart';

/// Aba 2 — Assistência às Reuniões (Evolução Mensal, Semana 1..5 e Registro Semanal).
class HourglassAttendanceTab extends ConsumerStatefulWidget {
  final HourglassWorkspace workspace;

  const HourglassAttendanceTab({super.key, required this.workspace});

  @override
  ConsumerState<HourglassAttendanceTab> createState() =>
      _HourglassAttendanceTabState();
}

class _HourglassAttendanceTabState
    extends ConsumerState<HourglassAttendanceTab> {
  String? _selectedMonth;
  int _windowMonths = 12;
  String _channelTab = 's88'; // 's88', 'nativos', 'zoom', 'whatsapp'

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final sorted =
        ws.primaryAttendanceRows
            .where((a) => a.mwAvg > 0 || a.weAvg > 0 || a.channels.hasAnyData)
            .toList()
          ..sort((a, b) => a.month.compareTo(b.month));
    final visible = sorted.length > _windowMonths
        ? sorted.sublist(sorted.length - _windowMonths)
        : sorted;

    final latest = sorted.isNotEmpty ? sorted.last : null;
    final focusedMonth =
        (_selectedMonth != null && sorted.any((a) => a.month == _selectedMonth))
        ? sorted.firstWhere((a) => a.month == _selectedMonth)
        : latest;

    final s88Visible = visible
        .where((a) => a.mwAvg > 0 || a.weAvg > 0)
        .toList();
    final avgMwAll = s88Visible.isEmpty
        ? 0.0
        : s88Visible.fold<double>(0, (s, r) => s + r.mwAvg) / s88Visible.length;
    final avgWeAll = s88Visible.isEmpty
        ? 0.0
        : s88Visible.fold<double>(0, (s, r) => s + r.weAvg) / s88Visible.length;
    var maxPeak = 0;
    var peakMonth = '';
    var peakMeeting = '';
    for (final a in visible) {
      for (final v in a.mwWeeks) {
        if (v != null && v > maxPeak) {
          maxPeak = v;
          peakMonth = a.month;
          peakMeeting = 'Meio';
        }
      }
      for (final v in a.weWeeks) {
        if (v != null && v > maxPeak) {
          maxPeak = v;
          peakMonth = a.month;
          peakMeeting = 'Fim';
        }
      }
      if (a.weAvg.round() > maxPeak) {
        maxPeak = a.weAvg.round();
        peakMonth = a.month;
        peakMeeting = 'Média Fim';
      }
      if (a.mwAvg.round() > maxPeak) {
        maxPeak = a.mwAvg.round();
        peakMonth = a.month;
        peakMeeting = 'Média Meio';
      }
    }
    final effectiveTotals = ws.effectiveMonthlyTotals;
    final totalsByMonth = <String, HourglassMonthlyTotal>{
      for (final m in effectiveTotals) m.month: m,
    };
    final activeRosterList = ws.publishers.where((p) => !p.isInactive).toList();
    final rosterSpecCount = activeRosterList
        .where((p) => p.isSpecialPioneer)
        .length;
    final rosterTotalCount = activeRosterList.length;

    ({int totalBase, int congBase, int specBase}) resolveActiveBaseForMonth(
      String month,
    ) {
      final exact = totalsByMonth[month];
      HourglassMonthlyTotal? resolved =
          (exact != null && exact.grandRosterActiveCount > 0) ? exact : null;
      if (resolved == null) {
        for (final m in effectiveTotals) {
          if (m.month.compareTo(month) <= 0 && m.grandRosterActiveCount > 0) {
            resolved = m;
          }
        }
      }
      if (resolved == null) {
        for (final m in effectiveTotals) {
          if (m.grandRosterActiveCount > 0) {
            resolved = m;
            break;
          }
        }
      }
      if (resolved != null && resolved.grandRosterActiveCount > 0) {
        final specB = resolved.spec.active > 0
            ? resolved.spec.active
            : resolved.spec.count;
        final totalB = resolved.grandRosterActiveCount;
        final congB = math.max(0, totalB - specB);
        return (totalBase: totalB, congBase: congB, specBase: specB);
      }
      return (
        totalBase: rosterTotalCount,
        congBase: math.max(0, rosterTotalCount - rosterSpecCount),
        specBase: rosterSpecCount,
      );
    }

    final latestBaseInfo = latest != null
        ? resolveActiveBaseForMonth(latest.month)
        : (
            totalBase: rosterTotalCount,
            congBase: math.max(0, rosterTotalCount - rosterSpecCount),
            specBase: rosterSpecCount,
          );
    final latestPresencePct =
        (latestBaseInfo.totalBase > 0 && latest != null && latest.weAvg > 0)
        ? ((latest.weAvg / latestBaseInfo.totalBase) * 100).round()
        : null;
    final visibleRatios = <double>[
      for (final a in s88Visible)
        if (resolveActiveBaseForMonth(a.month).totalBase > 0 && a.weAvg > 0)
          (a.weAvg / resolveActiveBaseForMonth(a.month).totalBase) * 100,
    ];
    final avgPresencePct = visibleRatios.isNotEmpty
        ? (visibleRatios.fold<double>(0, (s, r) => s + r) /
                  visibleRatios.length)
              .round()
        : latestPresencePct;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('6m'),
                    selected: _windowMonths == 6,
                    onSelected: (_) => setState(() => _windowMonths = 6),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('12m'),
                    selected: _windowMonths == 12,
                    onSelected: (_) => setState(() => _windowMonths = 12),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('Tudo'),
                    selected: _windowMonths == 999,
                    onSelected: (_) => setState(() => _windowMonths = 999),
                  ),
                ],
              ),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.add_chart, size: 17),
              label: const Text('Lançar / Editar Assistência'),
              onPressed: () => showHourglassEditAttendanceDialog(
                context,
                ref,
                workspace: ws,
                initialChannelTab: _channelTab,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                value: 's88',
                icon: Icon(Icons.bar_chart, size: 16),
                label: Text('Resumo S-88'),
              ),
              ButtonSegment(
                value: 'nativos',
                icon: Icon(Icons.groups_2_outlined, size: 16),
                label: Text('Nativos (Ticunas)'),
              ),
              ButtonSegment(
                value: 'zoom',
                icon: Icon(Icons.videocam_outlined, size: 16),
                label: Text('Zoom'),
              ),
              ButtonSegment(
                value: 'whatsapp',
                icon: Icon(Icons.chat_outlined, size: 16),
                label: Text('WhatsApp'),
              ),
            ],
            selected: {_channelTab},
            onSelectionChanged: (s) => setState(() => _channelTab = s.first),
          ),
        ),
        const SizedBox(height: 12),
        if (_channelTab != 's88')
          ..._buildChannelBreakdownSection(
            context,
            ws,
            sorted,
            visible,
            resolveActiveBaseForMonth,
          )
        else ...[
          LayoutBuilder(
            builder: (ctx, c) {
              final cols = c.maxWidth >= 820 ? 4 : 2;
              final w = (c.maxWidth - (cols - 1) * 10) / cols;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _statBox(
                    w,
                    'Meio de Semana (Média)',
                    avgMwAll > 0 ? avgMwAll.toStringAsFixed(0) : '—',
                    latest != null
                        ? 'Último: ${latest.mwAvg.round()}'
                        : 'Sem dados',
                    AppTheme.primaryBlue,
                  ),
                  _statBox(
                    w,
                    'Fim de Semana (Média)',
                    avgWeAll > 0 ? avgWeAll.toStringAsFixed(0) : '—',
                    latest != null
                        ? 'Último: ${latest.weAvg.round()}'
                        : 'Sem dados',
                    const Color(0xFF0D9488),
                  ),
                  _statBox(
                    w,
                    'Pico Registrado',
                    maxPeak > 0 ? '$maxPeak presentes' : '—',
                    maxPeak > 0
                        ? 'Máx.: $peakMeeting ($peakMonth)'
                        : 'Sem registros no período',
                    const Color(0xFF7C3AED),
                  ),
                  _statBox(
                    w,
                    'Assistência % Base Ativa',
                    avgPresencePct != null ? '$avgPresencePct%' : '—',
                    latestPresencePct != null
                        ? (latestBaseInfo.specBase > 0
                              ? 'Últ. ${latest!.month}: $latestPresencePct% (base ${latestBaseInfo.congBase}+${latestBaseInfo.specBase} PE = ${latestBaseInfo.totalBase})'
                              : 'Últ. ${latest!.month}: $latestPresencePct% (base ${latestBaseInfo.totalBase} pub.)')
                        : 'Sem base ativa',
                    const Color(0xFFD97706),
                  ),
                ],
              );
            },
          ),
          if (visible.isNotEmpty) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Tendência Mensal — Meio de Semana vs Fim de Semana',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 220,
                      child: LineChart(
                        LineChartData(
                          minY: 0,
                          gridData: const FlGridData(show: true),
                          borderData: FlBorderData(show: false),
                          titlesData: FlTitlesData(
                            topTitles: const AxisTitles(
                              sideTitles: SideTitles(showTitles: false),
                            ),
                            rightTitles: const AxisTitles(
                              sideTitles: SideTitles(showTitles: false),
                            ),
                            bottomTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                interval: visible.length > 8
                                    ? (visible.length / 6).ceilToDouble()
                                    : 1,
                                getTitlesWidget: (v, _) {
                                  final idx = v.toInt();
                                  if (idx < 0 || idx >= visible.length) {
                                    return const SizedBox.shrink();
                                  }
                                  final m = visible[idx].month;
                                  return Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      m.length >= 7 ? m.substring(2) : m,
                                      style: const TextStyle(fontSize: 10),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                          lineBarsData: [
                            LineChartBarData(
                              isCurved: true,
                              color: AppTheme.primaryBlue,
                              barWidth: 3,
                              dotData: const FlDotData(show: true),
                              spots: [
                                for (var i = 0; i < visible.length; i++)
                                  FlSpot(i.toDouble(), visible[i].mwAvg),
                              ],
                            ),
                            LineChartBarData(
                              isCurved: true,
                              color: const Color(0xFF0D9488),
                              barWidth: 3,
                              dotData: const FlDotData(show: true),
                              spots: [
                                for (var i = 0; i < visible.length; i++)
                                  FlSpot(i.toDouble(), visible[i].weAvg),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (focusedMonth != null) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Detalhe Semana a Semana (1ª a 5ª Semana)',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        DropdownButton<String>(
                          value: focusedMonth.month,
                          underline: const SizedBox.shrink(),
                          items: [
                            for (final a in sorted.reversed)
                              DropdownMenuItem(
                                value: a.month,
                                child: Text(a.month),
                              ),
                          ],
                          onChanged: (v) => setState(() => _selectedMonth = v),
                        ),
                        IconButton(
                          tooltip: 'Editar semanas deste mês',
                          icon: const Icon(Icons.edit_outlined, size: 19),
                          onPressed: () => showHourglassEditAttendanceDialog(
                            context,
                            ref,
                            existingRow: focusedMonth,
                            workspace: ws,
                            initialChannelTab: 's88',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (focusedMonth.hasWeeklyBreakdown)
                      SizedBox(
                        height: 190,
                        child: BarChart(
                          BarChartData(
                            borderData: FlBorderData(show: false),
                            gridData: const FlGridData(show: true),
                            titlesData: FlTitlesData(
                              topTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false),
                              ),
                              rightTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false),
                              ),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  getTitlesWidget: (v, _) => Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      'Sem. ${v.toInt() + 1}',
                                      style: const TextStyle(fontSize: 10),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            barGroups: [
                              for (var w = 0; w < 5; w++)
                                BarChartGroupData(
                                  x: w,
                                  barRods: [
                                    BarChartRodData(
                                      toY: (focusedMonth.mwWeeks[w] ?? 0)
                                          .toDouble(),
                                      width: 11,
                                      color: AppTheme.primaryBlue,
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                    BarChartRodData(
                                      toY: (focusedMonth.weWeeks[w] ?? 0)
                                          .toDouble(),
                                      width: 11,
                                      color: const Color(0xFF0D9488),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      )
                    else
                      Text(
                        'Mês sem lançamento semanal individual (Médias: Meio ${focusedMonth.mwAvg.round()} · Fim ${focusedMonth.weAvg.round()}). Toque no lápis acima para preencher.',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                const ListTile(
                  title: Text(
                    'Histórico Mensal Completo',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    'Toque em um mês para editar as contagens semanais',
                  ),
                ),
                const Divider(height: 1),
                for (final a in sorted.reversed)
                  () {
                    final base = resolveActiveBaseForMonth(a.month).totalBase;
                    final wePct = base > 0
                        ? ((a.weAvg / base) * 100).round()
                        : null;
                    final mwPct = base > 0
                        ? ((a.mwAvg / base) * 100).round()
                        : null;
                    final ch = a.channels;
                    final channelBadges = [
                      if (ch.mwNativos != null || ch.weNativos != null)
                        'Nativos ${ch.mwNativos ?? 0}/${ch.weNativos ?? 0}',
                      if (ch.mwZoomTotal != null || ch.weZoomTotal != null)
                        'Zoom ${ch.mwZoomTotal ?? 0}/${ch.weZoomTotal ?? 0}',
                      if (ch.mwWhatsappTotal != null ||
                          ch.weWhatsappTotal != null)
                        'WhatsApp ${ch.mwWhatsappTotal ?? 0}/${ch.weWhatsappTotal ?? 0}',
                    ].join(' · ');
                    return ListTile(
                      dense: true,
                      onTap: () => showHourglassEditAttendanceDialog(
                        context,
                        ref,
                        existingRow: a,
                        workspace: ws,
                        initialChannelTab: 's88',
                      ),
                      leading: CircleAvatar(
                        radius: 16,
                        backgroundColor: const Color(0xFF1B365D),
                        child: Text(
                          a.month.length >= 7 ? a.month.substring(5) : a.month,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      title: Text(
                        '${a.month} — Meio: ${a.mwAvg.round()}${mwPct != null ? ' ($mwPct%)' : ''} · Fim: ${a.weAvg.round()}${wePct != null ? ' ($wePct%)' : ''}${base > 0 ? ' · base $base' : ''}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        [
                          if (a.hasWeeklyBreakdown)
                            'Meio [${a.mwWeeks.whereType<int>().join(' · ')}] | Fim [${a.weWeeks.whereType<int>().join(' · ')}]',
                          if (channelBadges.isNotEmpty) channelBadges,
                        ].join('\n'),
                      ),
                      trailing: const Icon(Icons.edit_outlined, size: 17),
                    );
                  }(),
              ],
            ),
          ),
        ],
      ],
    );
  }

  List<Widget> _buildChannelBreakdownSection(
    BuildContext context,
    HourglassWorkspace ws,
    List<HourglassAttendanceRow> sortedAttendance,
    List<HourglassAttendanceRow> visibleAttendance,
    ({int totalBase, int congBase, int specBase}) Function(String month)
    baseResolver,
  ) {
    final rowByMonth = <String, HourglassAttendanceRow>{
      for (final a in sortedAttendance) a.month: a,
    };
    final now = DateTime.now();
    final currentMonth = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final allMonths = <String>{
      currentMonth,
      ...rowByMonth.keys,
      ...ws.availableMonthKeys,
    }.toList()..sort((a, b) => b.compareTo(a));

    String title;
    String subtitle;
    if (_channelTab == 'nativos') {
      title = 'Assistência · Apenas Nativos (Ticunas)';
      subtitle = 'Registra apenas publicadores e presentes nativos (sem alterar os totais S-88).';
    } else if (_channelTab == 'zoom') {
      title = 'Assistência · Zoom (Total & Nativos)';
      subtitle = 'Acompanha o total conectado via Zoom e quantos destes são nativos (Ticunas).';
    } else {
      title = 'Assistência · WhatsApp (Total & Nativos)';
      subtitle = 'Acompanha o total atendido via WhatsApp e quantos destes são nativos (Ticunas).';
    }

    double? avgVals(List<int?> vals) {
      final nonNull = vals.whereType<int>().toList();
      if (nonNull.isEmpty) return null;
      return nonNull.fold<int>(0, (s, v) => s + v) / nonNull.length;
    }

    final visChannels = [for (final a in visibleAttendance) a.channels];
    final avgPrimary = _channelTab == 'nativos'
        ? avgVals([for (final c in visChannels) c.weNativos])
        : _channelTab == 'zoom'
        ? avgVals([for (final c in visChannels) c.weZoomTotal])
        : avgVals([for (final c in visChannels) c.weWhatsappTotal]);
    final avgSecondary = _channelTab == 'nativos'
        ? avgVals([for (final c in visChannels) c.mwNativos])
        : _channelTab == 'zoom'
        ? avgVals([for (final c in visChannels) c.weZoomNativos])
        : avgVals([for (final c in visChannels) c.weWhatsappNativos]);
    final configuredCount = allMonths.where((m) {
      final c = rowByMonth[m]?.channels;
      if (c == null) return false;
      if (_channelTab == 'nativos') {
        return c.mwNativos != null || c.weNativos != null;
      }
      if (_channelTab == 'zoom') {
        return c.mwZoomTotal != null ||
            c.weZoomTotal != null ||
            c.mwZoomNativos != null ||
            c.weZoomNativos != null;
      }
      return c.mwWhatsappTotal != null ||
          c.weWhatsappTotal != null ||
          c.mwWhatsappNativos != null ||
          c.weWhatsappNativos != null;
    }).length;

    return [
      LayoutBuilder(
        builder: (ctx, c) {
          final cols = c.maxWidth >= 700 ? 3 : 2;
          final w = (c.maxWidth - (cols - 1) * 10) / cols;
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _statBox(
                w,
                _channelTab == 'nativos'
                    ? 'Fim de Semana · Nativos (Média)'
                    : _channelTab == 'zoom'
                    ? 'Zoom · Total Fim de Semana (Média)'
                    : 'WhatsApp · Total Fim de Semana (Média)',
                avgPrimary != null ? avgPrimary.toStringAsFixed(0) : '—',
                'Janela visível (${visibleAttendance.length}m)',
                const Color(0xFF0D9488),
              ),
              _statBox(
                w,
                _channelTab == 'nativos'
                    ? 'Meio de Semana · Nativos (Média)'
                    : _channelTab == 'zoom'
                    ? 'Zoom · Nativos Fim de Semana (Média)'
                    : 'WhatsApp · Nativos Fim de Semana (Média)',
                avgSecondary != null ? avgSecondary.toStringAsFixed(0) : '—',
                'Enviado automaticamente ao Relatório SC',
                const Color(0xFFD97706),
              ),
              _statBox(
                w,
                'Meses Preenchidos',
                '$configuredCount / ${allMonths.length}',
                'Toque em qualquer mês abaixo (inclusive anteriores)',
                AppTheme.primaryBlue,
              ),
            ],
          );
        },
      ),
      const SizedBox(height: 12),
      Card(
        child: Column(
          children: [
            ListTile(
              title: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(subtitle),
              trailing: TextButton.icon(
                icon: const Icon(Icons.add, size: 17),
                label: const Text('Lançar mês'),
                onPressed: () => showHourglassEditAttendanceDialog(
                  context,
                  ref,
                  workspace: ws,
                  initialChannelTab: _channelTab,
                ),
              ),
            ),
            const Divider(height: 1),
            for (final m in allMonths)
              () {
                final row = rowByMonth[m];
                final ch = row?.channels ?? const HourglassAttendanceChannels();
                final s88Mw = row != null ? row.mwAvg.round() : 0;
                final s88We = row != null ? row.weAvg.round() : 0;
                final base = baseResolver(m).totalBase;

                String summaryLine;
                String detailLine;
                bool hasValue;
                if (_channelTab == 'nativos') {
                  hasValue = ch.mwNativos != null || ch.weNativos != null;
                  final mwN = ch.mwNativos?.toString() ?? '—';
                  final weN = ch.weNativos?.toString() ?? '—';
                  final pct = (ch.weNativos != null && s88We > 0)
                      ? ' (${((ch.weNativos! / s88We) * 100).round()}% do S-88)'
                      : '';
                  summaryLine = '$m — Nativos: Meio $mwN · Fim $weN$pct';
                  detailLine = s88Mw > 0 || s88We > 0
                      ? 'Total S-88 preservado: Meio $s88Mw · Fim $s88We${base > 0 ? ' (base $base)' : ''}'
                      : 'Sem média S-88 cadastrada · Toque para preencher';
                } else if (_channelTab == 'zoom') {
                  hasValue =
                      ch.mwZoomTotal != null ||
                      ch.weZoomTotal != null ||
                      ch.mwZoomNativos != null ||
                      ch.weZoomNativos != null;
                  final tM = ch.mwZoomTotal?.toString() ?? '—';
                  final tW = ch.weZoomTotal?.toString() ?? '—';
                  final nM = ch.mwZoomNativos?.toString() ?? '—';
                  final nW = ch.weZoomNativos?.toString() ?? '—';
                  summaryLine = '$m — Zoom Total: Meio $tM · Fim $tW';
                  detailLine =
                      'Apenas Nativos no Zoom: Meio $nM · Fim $nW${s88We > 0 ? ' · S-88 Fim: $s88We' : ''}';
                } else {
                  hasValue =
                      ch.mwWhatsappTotal != null ||
                      ch.weWhatsappTotal != null ||
                      ch.mwWhatsappNativos != null ||
                      ch.weWhatsappNativos != null;
                  final tM = ch.mwWhatsappTotal?.toString() ?? '—';
                  final tW = ch.weWhatsappTotal?.toString() ?? '—';
                  final nM = ch.mwWhatsappNativos?.toString() ?? '—';
                  final nW = ch.weWhatsappNativos?.toString() ?? '—';
                  summaryLine = '$m — WhatsApp Total: Meio $tM · Fim $tW';
                  detailLine =
                      'Apenas Nativos no WhatsApp: Meio $nM · Fim $nW${s88We > 0 ? ' · S-88 Fim: $s88We' : ''}';
                }

                return ListTile(
                  dense: true,
                  onTap: () => showHourglassEditAttendanceDialog(
                    context,
                    ref,
                    existingRow: row ?? HourglassAttendanceRow(month: m),
                    workspace: ws,
                    initialChannelTab: _channelTab,
                  ),
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor: hasValue
                        ? const Color(0xFF0F766E)
                        : Colors.grey.shade600,
                    child: Text(
                      m.length >= 7 ? m.substring(5) : m,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  title: Text(
                    summaryLine,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(detailLine),
                  trailing: const Icon(Icons.edit_outlined, size: 17),
                );
              }(),
          ],
        ),
      ),
    ];
  }

  Widget _statBox(
    double width,
    String label,
    String value,
    String sub,
    Color color,
  ) {
    return SizedBox(
      width: width,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Text(
                value,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
              Text(
                sub,
                style: const TextStyle(fontSize: 11),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
