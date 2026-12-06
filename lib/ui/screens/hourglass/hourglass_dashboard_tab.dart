import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import 'hourglass_geojson_map_dialog.dart';
import 'hourglass_publisher_dossier_dialog.dart';

/// Aba 1 — Painel Executivo de Campo, Pioneiros, Comparativo Anual & Alertas Práticos.
class HourglassDashboardTab extends StatefulWidget {
  final HourglassWorkspace workspace;
  final ValueChanged<String?>? onJumpToTerritoriesRegion;
  final VoidCallback? onJumpToReports;
  final VoidCallback? onJumpToAttendance;

  const HourglassDashboardTab({
    super.key,
    required this.workspace,
    this.onJumpToTerritoriesRegion,
    this.onJumpToReports,
    this.onJumpToAttendance,
  });

  @override
  State<HourglassDashboardTab> createState() => _HourglassDashboardTabState();
}

class _HourglassDashboardTabState extends State<HourglassDashboardTab> {
  int _chartMonthsWindow = 12; // 6, 12, 999
  int? _selectedServiceYear;
  String _pioneerFilter = 'todos'; // 'todos', 'atraso', 'em_dia'

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final health = ws.buildTerritoryHealthList();
    final activeCheckouts = health
        .where((h) => h.activeCheckout != null)
        .length;
    final regionSummaries = ws.buildRegionCoverageSummaries();
    final overallRegion = regionSummaries.first;

    final validAtt =
        ws.attendance.where((a) => a.mwAvg > 0 || a.weAvg > 0).toList()
          ..sort((a, b) => a.month.compareTo(b.month));
    final latestAtt = validAtt.isNotEmpty ? validAtt.last : null;

    final sortedTotals =
        ws.monthlyTotals
            .where((m) => m.totalReportedCount > 0 || m.totalHours > 0)
            .toList()
          ..sort((a, b) => a.month.compareTo(b.month));
    final latestTotal = sortedTotals.isNotEmpty ? sortedTotals.last : null;

    final availSy = ws.serviceYearsAvailable;
    final currentSy =
        _selectedServiceYear ??
        (availSy.isNotEmpty
            ? availSy.first
            : (DateTime.now().month >= 9
                  ? DateTime.now().year + 1
                  : DateTime.now().year));
    final allPioneerPacing = ws.buildPioneerPacing(currentSy);
    final pioneerPacing = allPioneerPacing.where((p) {
      if (_pioneerFilter == 'atraso') return p.varianceFromPace < -5;
      if (_pioneerFilter == 'em_dia') return p.varianceFromPace >= -5;
      return true;
    }).toList();

    final syComparison = ws.buildServiceYearComparison(currentSy);
    final alerts = ws.buildFieldPastoralAlerts();

    final activePubsCount = ws.publishers.where((p) => !p.isInactive).length;
    final pioneerCount = ws.publishers
        .where(
          (p) =>
              (p.isRegularPioneer ||
                  p.isSpecialPioneer ||
                  p.isContinuousAuxPioneer) &&
              !p.isInactive,
        )
        .length;

    final chartTotals = sortedTotals.length > _chartMonthsWindow
        ? sortedTotals.sublist(sortedTotals.length - _chartMonthsWindow)
        : sortedTotals;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (ws.congregation.meetingScheduleSummary.isNotEmpty)
          Card(
            color: const Color(0xFF1B365D),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  const Icon(Icons.church_outlined, color: Colors.white),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ws.congregation.name.isNotEmpty
                              ? '${ws.congregation.name} · Nº ${ws.congregation.number}'
                              : 'Congregação Hourglass',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          ws.congregation.meetingScheduleSummary,
                          style: const TextStyle(
                            color: Color(0xFFBFDBFE),
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (ctx, c) {
            final colCount = c.maxWidth >= 900 ? 4 : 2;
            final cardW = (c.maxWidth - (colCount - 1) * 10) / colCount;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _kpiCard(
                  width: cardW,
                  icon: Icons.people,
                  color: AppTheme.primaryBlue,
                  title: 'Publicadores',
                  value: latestTotal != null
                      ? '${math.max(activePubsCount, latestTotal.pub.active)} ativos'
                      : '$activePubsCount ativos',
                  subtitle:
                      '$pioneerCount pioneiros · ${ws.notPublishers.length} outros',
                  onTap: widget.onJumpToReports,
                ),
                _kpiCard(
                  width: cardW,
                  icon: Icons.schedule,
                  color: const Color(0xFF7C3AED),
                  title: 'Campo no Mês',
                  value: latestTotal != null
                      ? '${latestTotal.totalHours.round()}h'
                      : '—',
                  subtitle: latestTotal != null
                      ? '${latestTotal.month} · ${latestTotal.totalStudies} estudos'
                      : 'Sem totais lançados',
                  onTap: widget.onJumpToReports,
                ),
                _kpiCard(
                  width: cardW,
                  icon: Icons.groups,
                  color: const Color(0xFF0D9488),
                  title: 'Assistência Recente',
                  value: latestAtt != null
                      ? '${latestAtt.mwAvg.round()} / ${latestAtt.weAvg.round()}'
                      : '—',
                  subtitle: latestAtt != null
                      ? '${latestAtt.month} (Meio / Fim Sem.)'
                      : 'Sem registros',
                  onTap: widget.onJumpToAttendance,
                ),
                _kpiCard(
                  width: cardW,
                  icon: Icons.map,
                  color: overallRegion.closingProgressRatio >= 0.75
                      ? Colors.green
                      : const Color(0xFFD97706),
                  title: 'Cobertura S-13 (180d)',
                  value:
                      '${(overallRegion.closingProgressRatio * 100).round()}%',
                  subtitle:
                      '${overallRegion.workedInPeriodCount}/${overallRegion.totalTerritories} fechados · $activeCheckouts em campo',
                  onTap: () => widget.onJumpToTerritoriesRegion?.call(null),
                ),
              ],
            );
          },
        ),
        if (syComparison != null) ...[
          const SizedBox(height: 12),
          _buildServiceYearComparisonCard(syComparison, isDark),
        ],
        if (alerts.isNotEmpty) ...[
          const SizedBox(height: 12),
          _buildAlertsCard(alerts, isDark),
        ],
        const SizedBox(height: 14),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              const Text(
                'Janela dos Gráficos:',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('6 meses'),
                selected: _chartMonthsWindow == 6,
                onSelected: (_) => setState(() => _chartMonthsWindow = 6),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                label: const Text('12 meses'),
                selected: _chartMonthsWindow == 12,
                onSelected: (_) => setState(() => _chartMonthsWindow = 12),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                label: const Text('Tudo'),
                selected: _chartMonthsWindow == 999,
                onSelected: (_) => setState(() => _chartMonthsWindow = 999),
              ),
            ],
          ),
        ),
        if (chartTotals.isNotEmpty) ...[
          const SizedBox(height: 12),
          _buildHoursAndStudiesCharts(chartTotals),
        ],
        if (regionSummaries.length > 1) ...[
          const SizedBox(height: 12),
          _buildRegionClosingOverviewCard(regionSummaries),
        ],
        if (allPioneerPacing.isNotEmpty) ...[
          const SizedBox(height: 12),
          _buildPioneerPacingCard(
            availSy: availSy,
            currentSy: currentSy,
            pioneerPacing: pioneerPacing,
          ),
        ],
      ],
    );
  }

  Widget _buildServiceYearComparisonCard(
    HourglassServiceYearComparison cmp,
    bool isDark,
  ) {
    Widget deltaBadge(double cur, double prev, String suffix) {
      if (prev <= 0) {
        return Text(
          '${cur.toStringAsFixed(0)}$suffix',
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        );
      }
      final diff = cur - prev;
      final pct = (diff / prev * 100).round();
      final pos = diff >= 0;
      final color = pos ? const Color(0xFF16A34A) : Colors.redAccent;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${cur.toStringAsFixed(0)}$suffix',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          Text(
            '${pos ? '+' : ''}$pct% vs AS ${cmp.previousServiceYear}',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.compare_arrows, color: AppTheme.primaryBlue),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Comparativo Ano de Serviço ${cmp.currentServiceYear} vs ${cmp.previousServiceYear} (Médias Mensais)',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 18,
              runSpacing: 10,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Horas/mês',
                      style: TextStyle(fontSize: 11.5, color: Colors.grey),
                    ),
                    deltaBadge(cmp.avgHoursCurrent, cmp.avgHoursPrevious, 'h'),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Estudos/mês',
                      style: TextStyle(fontSize: 11.5, color: Colors.grey),
                    ),
                    deltaBadge(
                      cmp.avgStudiesCurrent,
                      cmp.avgStudiesPrevious,
                      '',
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Relatantes/mês',
                      style: TextStyle(fontSize: 11.5, color: Colors.grey),
                    ),
                    deltaBadge(
                      cmp.avgActivePubsCurrent,
                      cmp.avgActivePubsPrevious,
                      '',
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Assist. Meio Sem.',
                      style: TextStyle(fontSize: 11.5, color: Colors.grey),
                    ),
                    deltaBadge(
                      cmp.avgMwAttendanceCurrent,
                      cmp.avgMwAttendancePrevious,
                      '',
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Assist. Fim Sem.',
                      style: TextStyle(fontSize: 11.5, color: Colors.grey),
                    ),
                    deltaBadge(
                      cmp.avgWeAttendanceCurrent,
                      cmp.avgWeAttendancePrevious,
                      '',
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAlertsCard(List<HourglassFieldAlert> alerts, bool isDark) {
    return Card(
      color: isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFBEB),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(
                  Icons.notifications_active_outlined,
                  color: Color(0xFFD97706),
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Acompanhamento Prático de Campo & Territórios',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            for (final a in alerts.take(6))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  a.severity == HourglassFieldAlertSeverity.urgent
                      ? Icons.priority_high_rounded
                      : Icons.info_outline,
                  color: a.severity == HourglassFieldAlertSeverity.urgent
                      ? Colors.redAccent
                      : const Color(0xFFD97706),
                  size: 19,
                ),
                title: Text(
                  '${a.category} · ${a.title}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                subtitle: Text(a.detail, style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right, size: 18),
                onTap: () {
                  if (a.territoryId != null) {
                    HourglassGeoJsonMapDialog.show(context, a.territoryId!);
                  } else if (a.publisherId != null) {
                    final pub = widget.workspace.publishersById[a.publisherId!];
                    if (pub != null) {
                      HourglassPublisherDossierDialog.show(
                        context,
                        widget.workspace,
                        pub,
                      );
                    }
                  } else if (a.category == 'S-13') {
                    widget.onJumpToTerritoriesRegion?.call(null);
                  } else if (a.category == 'S-21') {
                    widget.onJumpToReports?.call();
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHoursAndStudiesCharts(List<HourglassMonthlyTotal> chartTotals) {
    return Column(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.bar_chart, color: Color(0xFF7C3AED)),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Horas Mensais Empilhadas (Pioneiros Regulares + Auxiliares)',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Wrap(
                  spacing: 14,
                  children: [
                    _LegendDot(
                      color: Color(0xFF7C3AED),
                      label: 'Pioneiros Regulares',
                    ),
                    _LegendDot(
                      color: Color(0xFF0D9488),
                      label: 'Pioneiros Auxiliares',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 210,
                  child: BarChart(
                    BarChartData(
                      borderData: FlBorderData(show: false),
                      gridData: const FlGridData(show: true),
                      barTouchData: BarTouchData(
                        enabled: true,
                        touchTooltipData: BarTouchTooltipData(
                          getTooltipItem: (group, groupIdx, rod, rodIdx) {
                            final t = chartTotals[group.x];
                            return BarTooltipItem(
                              '${t.month}\nReg: ${t.reg.hours.round()}h · Aux: ${t.aux.hours.round()}h\nTotal: ${t.totalHours.round()}h (${t.totalStudies} est.)',
                              const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                              ),
                            );
                          },
                        ),
                      ),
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
                            getTitlesWidget: (v, _) {
                              final idx = v.toInt();
                              if (idx < 0 || idx >= chartTotals.length) {
                                return const SizedBox.shrink();
                              }
                              final m = chartTotals[idx].month;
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
                      barGroups: [
                        for (var i = 0; i < chartTotals.length; i++)
                          BarChartGroupData(
                            x: i,
                            barRods: [
                              BarChartRodData(
                                toY:
                                    chartTotals[i].reg.hours +
                                    chartTotals[i].aux.hours,
                                width: 16,
                                borderRadius: BorderRadius.circular(3),
                                rodStackItems: [
                                  BarChartRodStackItem(
                                    0,
                                    chartTotals[i].reg.hours,
                                    const Color(0xFF7C3AED),
                                  ),
                                  BarChartRodStackItem(
                                    chartTotals[i].reg.hours,
                                    chartTotals[i].reg.hours +
                                        chartTotals[i].aux.hours,
                                    const Color(0xFF0D9488),
                                  ),
                                ],
                              ),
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
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.menu_book_outlined, color: Color(0xFFD97706)),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Estudos Bíblicos por Mês (Escala Real: Publicadores vs Pioneiros)',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Wrap(
                  spacing: 14,
                  children: [
                    _LegendDot(
                      color: Color(0xFF2563EB),
                      label: 'Total Estudos',
                    ),
                    _LegendDot(
                      color: Color(0xFFD97706),
                      label: 'Estudos de Publicadores',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 195,
                  child: LineChart(
                    LineChartData(
                      minY: 0,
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
                            interval: chartTotals.length > 8
                                ? (chartTotals.length / 6).ceilToDouble()
                                : 1,
                            getTitlesWidget: (v, _) {
                              final idx = v.toInt();
                              if (idx < 0 || idx >= chartTotals.length) {
                                return const SizedBox.shrink();
                              }
                              final m = chartTotals[idx].month;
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
                          color: const Color(0xFF2563EB),
                          barWidth: 3,
                          dotData: const FlDotData(show: true),
                          spots: [
                            for (var i = 0; i < chartTotals.length; i++)
                              FlSpot(
                                i.toDouble(),
                                chartTotals[i].totalStudies.toDouble(),
                              ),
                          ],
                        ),
                        LineChartBarData(
                          isCurved: true,
                          color: const Color(0xFFD97706),
                          barWidth: 2.5,
                          dotData: const FlDotData(show: true),
                          spots: [
                            for (var i = 0; i < chartTotals.length; i++)
                              FlSpot(
                                i.toDouble(),
                                chartTotals[i].pub.studies.toDouble(),
                              ),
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
    );
  }

  Widget _buildRegionClosingOverviewCard(
    List<HourglassRegionClosingSummary> summaries,
  ) {
    final regions = summaries.skip(1).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.pie_chart_outline, color: Color(0xFF0D9488)),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Fechamento de Territórios S-13 por Região (Toque para filtrar)',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (final r in regions)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => widget.onJumpToTerritoriesRegion?.call(r.tagName),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${r.tagName} (${r.workedInPeriodCount}/${r.totalTerritories} concluídos)',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            '${(r.closingProgressRatio * 100).round()}% · ${r.neverWorkedCount} nunca trab.',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                        value: r.closingProgressRatio,
                        minHeight: 7,
                        borderRadius: BorderRadius.circular(4),
                        color: r.closingProgressRatio >= 0.75
                            ? const Color(0xFF16A34A)
                            : (r.closingProgressRatio >= 0.4
                                  ? const Color(0xFFD97706)
                                  : Colors.redAccent),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPioneerPacingCard({
    required List<int> availSy,
    required int currentSy,
    required List<HourglassPioneerPacing> pioneerPacing,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.speed, color: Color(0xFF0D9488)),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Termômetro Anual dos Pioneiros (Alvo 600h + Meta Mensal)',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                if (availSy.isNotEmpty)
                  DropdownButton<int>(
                    value: currentSy,
                    underline: const SizedBox.shrink(),
                    items: [
                      for (final sy in availSy)
                        DropdownMenuItem(value: sy, child: Text('AS $sy')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _selectedServiceYear = v);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              children: [
                ChoiceChip(
                  label: const Text('Todos'),
                  selected: _pioneerFilter == 'todos',
                  onSelected: (_) => setState(() => _pioneerFilter = 'todos'),
                ),
                ChoiceChip(
                  label: const Text('Abaixo do ritmo'),
                  selected: _pioneerFilter == 'atraso',
                  onSelected: (_) => setState(() => _pioneerFilter = 'atraso'),
                ),
                ChoiceChip(
                  label: const Text('Em dia'),
                  selected: _pioneerFilter == 'em_dia',
                  onSelected: (_) => setState(() => _pioneerFilter = 'em_dia'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final p in pioneerPacing)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => HourglassPublisherDossierDialog.show(
                  context,
                  widget.workspace,
                  p.publisher,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              p.publisher.shortDisplayName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${p.totalHours.toStringAsFixed(0)}/${p.annualQuota.toStringAsFixed(0)}h · meta ${p.requiredMonthlyHoursRemaining.toStringAsFixed(0)}h/m',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                        value: p.progressRatio.clamp(0.0, 1.0),
                        minHeight: 7,
                        borderRadius: BorderRadius.circular(4),
                        color: p.varianceFromPace >= -5
                            ? const Color(0xFF0D9488)
                            : const Color(0xFFD97706),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _kpiCard({
    required double width,
    required IconData icon,
    required Color color,
    required String title,
    required String value,
    required String subtitle,
    VoidCallback? onTap,
  }) {
    return SizedBox(
      width: width,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, color: color, size: 18),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: color,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 11),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    );
  }
}
