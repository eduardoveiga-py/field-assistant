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

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final sorted =
        ws.attendance.where((a) => a.mwAvg > 0 || a.weAvg > 0).toList()
          ..sort((a, b) => a.month.compareTo(b.month));
    final visible = sorted.length > _windowMonths
        ? sorted.sublist(sorted.length - _windowMonths)
        : sorted;

    final latest = sorted.isNotEmpty ? sorted.last : null;
    final focusedMonth =
        (_selectedMonth != null && sorted.any((a) => a.month == _selectedMonth))
        ? sorted.firstWhere((a) => a.month == _selectedMonth)
        : latest;

    final avgMwAll = visible.isEmpty
        ? 0.0
        : visible.fold<double>(0, (s, r) => s + r.mwAvg) / visible.length;
    final avgWeAll = visible.isEmpty
        ? 0.0
        : visible.fold<double>(0, (s, r) => s + r.weAvg) / visible.length;
    var maxPeak = 0;
    for (final a in sorted) {
      for (final v in [...a.mwWeeks, ...a.weWeeks]) {
        if (v != null && v > maxPeak) maxPeak = v;
      }
      maxPeak = math.max(maxPeak, a.weAvg.round());
    }
    final effectiveTotals = ws.effectiveMonthlyTotals;
    final totalsByMonth = <String, HourglassMonthlyTotal>{
      for (final m in effectiveTotals) m.month: m,
    };
    int resolveActiveBaseForMonth(String month) {
      final exact = totalsByMonth[month];
      if (exact != null && exact.rosterActiveCount > 0) {
        return exact.rosterActiveCount;
      }
      HourglassMonthlyTotal? fallbackMonth;
      for (final m in effectiveTotals) {
        if (m.month.compareTo(month) <= 0 && m.rosterActiveCount > 0) {
          fallbackMonth = m;
        }
      }
      if (fallbackMonth != null) return fallbackMonth.rosterActiveCount;
      for (final m in effectiveTotals) {
        if (m.rosterActiveCount > 0) return m.rosterActiveCount;
      }
      return ws.publishers.where((p) => !p.isInactive).length;
    }

    final latestBasePubs = latest != null
        ? resolveActiveBaseForMonth(latest.month)
        : ws.publishers.where((p) => !p.isInactive).length;
    final latestPresencePct = (latestBasePubs > 0 && latest != null)
        ? ((latest.weAvg / latestBasePubs) * 100).round()
        : null;
    final visibleRatios = <double>[
      for (final a in visible)
        if (resolveActiveBaseForMonth(a.month) > 0)
          (a.weAvg / resolveActiveBaseForMonth(a.month)) * 100,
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
              onPressed: () => showHourglassEditAttendanceDialog(context, ref),
            ),
          ],
        ),
        const SizedBox(height: 12),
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
                  'Máxima em uma reunião',
                  const Color(0xFF7C3AED),
                ),
                _statBox(
                  w,
                  'Assistência % Base Ativa',
                  avgPresencePct != null ? '$avgPresencePct%' : '—',
                  latestPresencePct != null
                      ? 'Últ. ${latest!.month}: $latestPresencePct% (base $latestBasePubs pub.)'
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
                  final base = resolveActiveBaseForMonth(a.month);
                  final wePct = base > 0
                      ? ((a.weAvg / base) * 100).round()
                      : null;
                  final mwPct = base > 0
                      ? ((a.mwAvg / base) * 100).round()
                      : null;
                  return ListTile(
                    dense: true,
                    onTap: () => showHourglassEditAttendanceDialog(
                      context,
                      ref,
                      existingRow: a,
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
                    subtitle: a.hasWeeklyBreakdown
                        ? Text(
                            'Meio [${a.mwWeeks.whereType<int>().join(' · ')}]  |  Fim [${a.weWeeks.whereType<int>().join(' · ')}]',
                          )
                        : null,
                    trailing: const Icon(Icons.edit_outlined, size: 17),
                  );
                }(),
            ],
          ),
        ),
      ],
    );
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
