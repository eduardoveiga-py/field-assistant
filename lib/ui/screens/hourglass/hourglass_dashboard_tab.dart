import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import 'hourglass_geojson_map_dialog.dart';
import 'hourglass_publisher_dossier_dialog.dart';
import 'hourglass_report_attendance_dialogs.dart';

/// Aba 1 — Painel Executivo de Campo, Pioneiros, Comparativo Anual & Alertas Práticos.
class HourglassDashboardTab extends StatefulWidget {
  final HourglassWorkspace workspace;
  final ValueChanged<String?>? onJumpToTerritoriesRegion;
  final VoidCallback? onJumpToReports;
  final VoidCallback? onJumpToAttendance;
  final void Function(
    int monthsWindow,
    String? startMonthKey,
    String? endMonthKey, {
    DateTime? startDate,
    DateTime? endDate,
  })?
  onExportCircuitOverseerPdf;

  const HourglassDashboardTab({
    super.key,
    required this.workspace,
    this.onJumpToTerritoriesRegion,
    this.onJumpToReports,
    this.onJumpToAttendance,
    this.onExportCircuitOverseerPdf,
  });

  @override
  State<HourglassDashboardTab> createState() => _HourglassDashboardTabState();
}

class _HourglassDashboardTabState extends State<HourglassDashboardTab> {
  int _chartMonthsWindow = 12; // 6, 12, 999
  int? _selectedServiceYear;
  String _pioneerFilter = 'todos'; // 'todos', 'atraso', 'em_dia'
  bool _comparisonUseWindow = true;
  bool _chartsNormalized = true;
  int _scWindowMonths = 6;
  String? _scStartMonthKey;
  String? _scEndMonthKey;
  DateTime? _scStartDate;
  DateTime? _scEndDate;

  // Estado individual de recolhimento para evitar poluição visual
  bool _showKpis = true;
  bool _showComparison = true;
  bool _showScVisit = true;
  bool _showAlerts = true;
  bool _showCharts = false;
  bool _showRegions = false;
  bool _showPioneers = true;

  bool get _anySectionExpanded =>
      _showKpis ||
      _showComparison ||
      _showScVisit ||
      _showAlerts ||
      _showCharts ||
      _showRegions ||
      _showPioneers;

  void _toggleAllSections(bool expand) {
    setState(() {
      _showKpis = expand;
      _showComparison = expand;
      _showScVisit = expand;
      _showAlerts = expand;
      _showCharts = expand;
      _showRegions = expand;
      _showPioneers = expand;
    });
  }

  Widget _buildCollapsibleSection({
    required bool expanded,
    required VoidCallback onToggle,
    required IconData icon,
    required Color iconColor,
    required String title,
    String? collapsedSummary,
    Color? cardColor,
    Widget? headerAction,
    required Widget child,
  }) {
    return Card(
      color: cardColor,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Icon(icon, color: iconColor, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          if (!expanded &&
                              collapsedSummary != null &&
                              collapsedSummary.isNotEmpty)
                            Text(
                              collapsedSummary,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Colors.grey,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    ?headerAction,
                    Icon(
                      expanded ? Icons.expand_less : Icons.expand_more,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
            if (expanded) ...[const SizedBox(height: 10), child],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final health = ws.buildTerritoryHealthList();
    final activeCheckouts = health
        .where((h) => h.activeCheckout != null)
        .length;
    final regionSummaries = ws.buildRegionCoverageSummaries();

    final validAtt =
        ws.primaryAttendanceRows
            .where((a) => a.mwAvg > 0 || a.weAvg > 0)
            .toList()
          ..sort((a, b) => a.month.compareTo(b.month));
    final latestAtt = validAtt.isNotEmpty ? validAtt.last : null;

    final sortedTotals = ws.effectiveMonthlyTotals;
    final latestTotal = sortedTotals.isNotEmpty ? sortedTotals.last : null;
    final totalsByMonth = <String, HourglassMonthlyTotal>{
      for (final m in sortedTotals) m.month: m,
    };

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

    final syComparison = ws.buildServiceYearComparison(
      currentSy,
      alignCalendarMonths: true,
    );
    final windowComparison = ws.buildWindowComparison(monthsWindow: 6);
    final effectiveCmp = _comparisonUseWindow
        ? (windowComparison ?? syComparison)
        : (syComparison ?? windowComparison);
    final scSummary = ws.buildCircuitOverseerSummary(
      monthsWindow: _scWindowMonths,
      startMonthKey: _scStartMonthKey,
      endMonthKey: _scEndMonthKey,
      startDate: _scStartDate,
      endDate: _scEndDate,
    );
    final alerts = ws.buildFieldPastoralAlerts();

    final activePubs = ws.publishers.where((p) => !p.isInactive).toList();
    final activePubsCount = activePubs.length;
    final specPubsCount = activePubs.where((p) => p.isSpecialPioneer).length;
    final congPubsCount = activePubsCount - specPubsCount;
    final latestBaseActive =
        (latestTotal != null && latestTotal.grandRosterActiveCount > 0)
        ? latestTotal.grandRosterActiveCount
        : activePubsCount;
    final latestAttBase =
        (latestAtt != null &&
            (totalsByMonth[latestAtt.month]?.grandRosterActiveCount ?? 0) > 0)
        ? totalsByMonth[latestAtt.month]!.grandRosterActiveCount
        : latestBaseActive;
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

    final anyExpanded = _anySectionExpanded;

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
                  const Icon(Icons.domain_rounded, color: Colors.white),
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
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Base atual: $activePubsCount ativos · $pioneerCount pioneiros · ${scSummary.territoryStats.activeCards} territ.',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            ActionChip(
              avatar: Icon(
                anyExpanded ? Icons.unfold_less : Icons.unfold_more,
                size: 16,
              ),
              label: Text(anyExpanded ? 'Recolher tudo' : 'Mostrar tudo'),
              onPressed: () => _toggleAllSections(!anyExpanded),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _buildCollapsibleSection(
          expanded: _showKpis,
          onToggle: () => setState(() => _showKpis = !_showKpis),
          icon: Icons.speed_outlined,
          iconColor: AppTheme.primaryBlue,
          title: 'Resumo Rápido (Métricas Normalizadas)',
          collapsedSummary:
              '$latestBaseActive ativos · ${latestTotal != null ? '${latestTotal.studiesPerReporter.toStringAsFixed(2)} est/pub' : '—'} · S-13 6m: ${(scSummary.territoryStats.coverage6mRatio * 100).round()}%',
          child: LayoutBuilder(
            builder: (ctx, c) {
              final colCount = c.maxWidth >= 900 ? 4 : 2;
              final cardW = (c.maxWidth - (colCount - 1) * 10) / colCount;
              final attRatioPct = (latestAtt != null && latestAttBase > 0)
                  ? ((latestAtt.weAvg / latestAttBase) * 100).round()
                  : null;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _kpiCard(
                    width: cardW,
                    icon: Icons.people,
                    color: AppTheme.primaryBlue,
                    title: 'Base Ativa Atual',
                    value: '$activePubsCount ativos',
                    subtitle: specPubsCount > 0
                        ? '$congPubsCount cong. + $specPubsCount PE · $pioneerCount pion. · ${scSummary.inactivePublishersCount} inat.'
                        : '$pioneerCount pioneiros · ${scSummary.inactivePublishersCount} inat.',
                    onTap: widget.onJumpToReports,
                  ),
                  _kpiCard(
                    width: cardW,
                    icon: Icons.menu_book_outlined,
                    color: const Color(0xFF7C3AED),
                    title: 'Estudos / Publicador',
                    value: latestTotal != null
                        ? '${latestTotal.studiesPerReporter.toStringAsFixed(2)}/pub'
                        : '—',
                    subtitle: latestTotal != null
                        ? '${latestTotal.month}: ${latestTotal.totalStudies} est. (${(latestTotal.reportingParticipationRate * 100).round()}% relat.)'
                        : 'Sem totais lançados',
                    onTap: widget.onJumpToReports,
                  ),
                  _kpiCard(
                    width: cardW,
                    icon: Icons.groups,
                    color: const Color(0xFF0D9488),
                    title: 'Assistência % Base',
                    value: attRatioPct != null ? '$attRatioPct%' : '—',
                    subtitle: latestAtt != null
                        ? '${latestAtt.month}: ${latestAtt.mwAvg.round()} Quinta / ${latestAtt.weAvg.round()} Sábado'
                        : 'Sem registros',
                    onTap: widget.onJumpToAttendance,
                  ),
                  _kpiCard(
                    width: cardW,
                    icon: Icons.map,
                    color: scSummary.territoryStats.coverage6mRatio >= 0.75
                        ? Colors.green
                        : const Color(0xFFD97706),
                    title: 'Cobertura S-13 (6m)',
                    value:
                        '${(scSummary.territoryStats.coverage6mRatio * 100).round()}%',
                    subtitle:
                        '12m: ${(scSummary.territoryStats.coverage12mRatio * 100).round()}% · ${scSummary.territoryStats.neverWorkedCount} nunca trab. · $activeCheckouts em campo',
                    onTap: () => widget.onJumpToTerritoriesRegion?.call(null),
                  ),
                ],
              );
            },
          ),
        ),
        if (effectiveCmp != null) ...[
          const SizedBox(height: 10),
          _buildServiceYearComparisonCard(
            effectiveCmp,
            isDark,
            hasWindowAndSy: windowComparison != null && syComparison != null,
          ),
        ],
        const SizedBox(height: 10),
        _buildCircuitOverseerCard(scSummary, ws, isDark),
        if (alerts.isNotEmpty) ...[
          const SizedBox(height: 10),
          _buildAlertsCard(alerts, isDark),
        ],
        if (chartTotals.isNotEmpty) ...[
          const SizedBox(height: 10),
          _buildHoursAndStudiesCharts(chartTotals),
        ],
        if (regionSummaries.length > 1) ...[
          const SizedBox(height: 10),
          _buildRegionClosingOverviewCard(regionSummaries),
        ],
        if (allPioneerPacing.isNotEmpty) ...[
          const SizedBox(height: 10),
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
    bool isDark, {
    bool hasWindowAndSy = false,
  }) {
    String fmtPeriodLabel() {
      if (_comparisonUseWindow &&
          cmp.currentServiceYear == cmp.previousServiceYear) {
        if (cmp.currentPeriodSpanLabel.isNotEmpty &&
            cmp.previousPeriodSpanLabel.isNotEmpty) {
          return 'Atual (${cmp.currentPeriodSpanLabel}) vs Anterior (${cmp.previousPeriodSpanLabel})';
        }
        return 'Últimos ${cmp.comparedMonthsCount} meses vs ${cmp.comparedMonthsCount}m anteriores';
      }
      return 'Comparativo AS ${cmp.currentServiceYear} vs AS ${cmp.previousServiceYear}${cmp.isSameCalendarSpan ? ' (mesmos meses)' : ''}';
    }

    Widget deltaMetric(
      String label,
      double cur,
      double prev, {
      int decimals = 0,
      String suffix = '',
    }) {
      final curText = '${cur.toStringAsFixed(decimals)}$suffix';
      if (prev <= 0) {
        return SizedBox(
          width: 145,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(fontSize: 11.5, color: Colors.grey),
              ),
              Text(
                curText,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ],
          ),
        );
      }
      final diff = cur - prev;
      final pct = (diff / prev * 100).round();
      final pos = diff >= 0;
      final color = pos ? const Color(0xFF16A34A) : Colors.redAccent;
      return SizedBox(
        width: 155,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 11.5, color: Colors.grey),
            ),
            Text(
              curText,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            Text(
              '${pos ? '+' : ''}$pct% (ant. ${prev.toStringAsFixed(decimals)}$suffix)',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      );
    }

    final hcDelta = cmp.headcountDeltaPct;
    final hcPctStr = hcDelta != null
        ? '${hcDelta >= 0 ? '+' : ''}${(hcDelta * 100).round()}%'
        : '';

    return _buildCollapsibleSection(
      expanded: _showComparison,
      onToggle: () => setState(() => _showComparison = !_showComparison),
      icon: Icons.compare_arrows,
      iconColor: AppTheme.primaryBlue,
      title: 'Comparativo Realista por Publicador',
      collapsedSummary:
          'Est./pub: ${cmp.avgStudiesPerPubCurrent.toStringAsFixed(2)} · Part.: ${(cmp.participationRateCurrent * 100).round()}% · Base ${cmp.avgRosterActiveCurrent.round()} vs ${cmp.avgRosterActivePrevious.round()}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                fmtPeriodLabel(),
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
              if (hasWindowAndSy)
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: true, label: Text('6m')),
                    ButtonSegment(value: false, label: Text('Ano Serv.')),
                  ],
                  selected: {_comparisonUseWindow},
                  onSelectionChanged: (s) =>
                      setState(() => _comparisonUseWindow = s.first),
                ),
            ],
          ),
          if (cmp.hasSignificantHeadcountShift) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1E293B)
                    : const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: AppTheme.primaryBlue.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.info_outline,
                    size: 17,
                    color: AppTheme.primaryBlue,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Média mensal do rol ajustada de ${cmp.avgGrandActivePrevious.round()} para ${cmp.avgGrandActiveCurrent.round()} publicadores ($hcPctStr). '
                      'Todas as métricas abaixo são médias mensais por período e normalizam pelo tamanho da congregação.',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 12,
            children: [
              deltaMetric(
                'Estudos / Pub. (Média/mês)',
                cmp.avgStudiesPerPubCurrent,
                cmp.avgStudiesPerPubPrevious,
                decimals: 2,
              ),
              deltaMetric(
                'Horas / P. Reg. (Média/mês)',
                cmp.hoursPerRegPioneerCurrent,
                cmp.hoursPerRegPioneerPrevious,
                decimals: 1,
                suffix: 'h',
              ),
              deltaMetric(
                'Assist. Fim Sem. (% Base)',
                cmp.weAttendancePctOfPubsCurrent,
                cmp.weAttendancePctOfPubsPrevious,
                suffix: '%',
              ),
            ],
          ),
          const Divider(height: 18),
          Text(
            'Médias mensais brutas no período (Cong. S-1 sem h/est de PE · ${cmp.avgRosterActiveCurrent.round()} cong. + ${cmp.avgSpecialCountCurrent.round()} PE): '
            '${cmp.avgHoursCurrent.round()}h vs ${cmp.avgHoursPrevious.round()}h/mês · '
            '${cmp.avgStudiesCurrent.round()} vs ${cmp.avgStudiesPrevious.round()} est./mês · '
            'Assist. Sábado ${cmp.avgWeAttendanceCurrent.round()} vs ${cmp.avgWeAttendancePrevious.round()} pres./mês.',
            style: const TextStyle(fontSize: 11.5, color: Colors.grey),
          ),
        ],
      ),
    );
  }

  Widget _buildCircuitOverseerCard(
    HourglassCircuitOverseerSummary sc,
    HourglassWorkspace ws,
    bool isDark,
  ) {
    final ts = sc.territoryStats;
    final availMonths = ws.availableMonthKeys;
    final effStart =
        (_scStartMonthKey != null && availMonths.contains(_scStartMonthKey))
        ? _scStartMonthKey
        : (sc.startMonthKey != null && availMonths.contains(sc.startMonthKey)
              ? sc.startMonthKey
              : (availMonths.isNotEmpty ? availMonths.first : null));
    final effEnd =
        (_scEndMonthKey != null && availMonths.contains(_scEndMonthKey))
        ? _scEndMonthKey
        : (sc.endMonthKey != null && availMonths.contains(sc.endMonthKey)
              ? sc.endMonthKey
              : (availMonths.isNotEmpty ? availMonths.last : null));
    final unworkedPeriodPct = ts.activeCards > 0
        ? ((sc.unworkedTerritoriesInPeriodCount / ts.activeCards) * 100).round()
        : 0;
    return _buildCollapsibleSection(
      expanded: _showScVisit,
      onToggle: () => setState(() => _showScVisit = !_showScVisit),
      icon: Icons.summarize_outlined,
      iconColor: const Color(0xFF1B365D),
      title: 'Relatório Visita do Superintendente (SC)',
      collapsedSummary:
          '${sc.activePublishersCount} ativos (${sc.congregationActivePublishersCount} cong. + ${sc.specialPioneersCount} PE) · ${sc.periodLabel}',
      headerAction: widget.onExportCircuitOverseerPdf != null
          ? IconButton(
              tooltip: 'Gerar PDF Visita do SC (${sc.periodLabel})',
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 19),
              onPressed: () => widget.onExportCircuitOverseerPdf!(
                _scWindowMonths,
                _scStartMonthKey,
                _scEndMonthKey,
                startDate: _scStartDate,
                endDate: _scEndDate,
              ),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Período da Visita:',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              ChoiceChip(
                label: const Text('6 meses'),
                selected:
                    _scStartMonthKey == null &&
                    _scEndMonthKey == null &&
                    _scStartDate == null &&
                    _scEndDate == null &&
                    _scWindowMonths == 6,
                onSelected: (_) => setState(() {
                  _scWindowMonths = 6;
                  _scStartMonthKey = null;
                  _scEndMonthKey = null;
                  _scStartDate = null;
                  _scEndDate = null;
                }),
              ),
              ChoiceChip(
                label: const Text('12 meses'),
                selected:
                    _scStartMonthKey == null &&
                    _scEndMonthKey == null &&
                    _scStartDate == null &&
                    _scEndDate == null &&
                    _scWindowMonths == 12,
                onSelected: (_) => setState(() {
                  _scWindowMonths = 12;
                  _scStartMonthKey = null;
                  _scEndMonthKey = null;
                  _scStartDate = null;
                  _scEndDate = null;
                }),
              ),
              if (availMonths.isNotEmpty) ...[
                DropdownButton<String>(
                  value: effStart,
                  isDense: true,
                  hint: const Text('De'),
                  items: [
                    for (final m in availMonths)
                      DropdownMenuItem(
                        value: m,
                        child: Text(
                          'De: ${m.split('-').reversed.join('/')}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _scStartMonthKey = v;
                      _scStartDate = null;
                      if (_scEndMonthKey != null &&
                          v.compareTo(_scEndMonthKey!) > 0) {
                        _scEndMonthKey = v;
                      }
                    });
                  },
                ),
                DropdownButton<String>(
                  value: effEnd,
                  isDense: true,
                  hint: const Text('Até'),
                  items: [
                    for (final m in availMonths)
                      DropdownMenuItem(
                        value: m,
                        child: Text(
                          'Até: ${m.split('-').reversed.join('/')}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _scEndMonthKey = v;
                      _scEndDate = null;
                      if (_scStartMonthKey != null &&
                          v.compareTo(_scStartMonthKey!) < 0) {
                        _scStartMonthKey = v;
                      }
                    });
                  },
                ),
              ],
              OutlinedButton.icon(
                icon: const Icon(Icons.date_range_outlined, size: 16),
                label: Text(
                  (_scStartDate != null && _scEndDate != null)
                      ? 'Datas (${_scStartDate!.day.toString().padLeft(2, '0')}/${_scStartDate!.month.toString().padLeft(2, '0')}–${_scEndDate!.day.toString().padLeft(2, '0')}/${_scEndDate!.month.toString().padLeft(2, '0')})'
                      : 'Escolher Datas...',
                ),
                onPressed: () async {
                  final sel = await showHourglassScVisitPeriodDialog(
                    context,
                    workspace: ws,
                    initialMonthsWindow: _scWindowMonths,
                    initialStartMonthKey: _scStartMonthKey,
                    initialEndMonthKey: _scEndMonthKey,
                    initialStartDate: _scStartDate,
                    initialEndDate: _scEndDate,
                    confirmLabel: 'Aplicar Período',
                  );
                  if (sel == null) return;
                  setState(() {
                    _scWindowMonths = sel.monthsWindow;
                    _scStartMonthKey = sel.startMonthKey;
                    _scEndMonthKey = sel.endMonthKey;
                    _scStartDate = sel.startDate;
                    _scEndDate = sel.endDate;
                  });
                },
              ),
              if (widget.onExportCircuitOverseerPdf != null)
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                  label: const Text('PDF Visita SC'),
                  onPressed: () => widget.onExportCircuitOverseerPdf!(
                    _scWindowMonths,
                    _scStartMonthKey,
                    _scEndMonthKey,
                    startDate: _scStartDate,
                    endDate: _scEndDate,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text(
                  sc.specialPioneersCount > 0
                      ? 'Rol: ${sc.activePublishersCount} ativos (${sc.congregationActivePublishersCount} cong. + ${sc.specialPioneersCount} PE · ${sc.baptizedCount} bat. / ${sc.unbaptizedCount} não bat.) · ${sc.inactivePublishersCount} inat.'
                      : 'Rol: ${sc.activePublishersCount} ativos (${sc.baptizedCount} bat. / ${sc.unbaptizedCount} não bat.) · ${sc.inactivePublishersCount} inat.',
                ),
              ),
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text(
                  'Nativos (Ticunas): ${sc.nativeTotalCount} total (${sc.nativeBaptizedCount} bat. / ${sc.nativeUnbaptizedCount} não bat.)',
                ),
              ),
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text(
                  'Designados: ${sc.eldersCount} Anciãos · ${sc.msCount} SM · ${sc.regularPioneersCount} PR · ${sc.specialPioneersCount} PE',
                ),
              ),
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text(
                  'Dirigem estudos bíblicos (${sc.latestMonthKey ?? '-'}): ${(sc.pctPublishersWithStudyLatest * 100).round()}% dos relat.',
                ),
              ),
              if (sc.avgNativeWeekendAttendance != null)
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    'Nativos na Reunião Sábado: ${sc.avgNativeWeekendAttendance!.toStringAsFixed(1)}${sc.nativeWeekendPctOfRegistered != null ? ' (${sc.nativeWeekendPctOfRegistered!.round()}% nat.)' : ''}',
                  ),
                ),
              if (sc.avgRemoteWeekendTotal != null)
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    'Zoom+WA Sábado: ${sc.avgRemoteWeekendTotal!.toStringAsFixed(1)}${sc.remoteWeekendSharePctOfS88 != null ? ' (${sc.remoteWeekendSharePctOfS88!.round()}% S-88)' : ''}',
                  ),
                ),
              for (final entry in sc.publisherTagGroups.entries)
                Chip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.label_important_outline, size: 16),
                  label: Text(
                    '${entry.key}: ${entry.value.length} (${entry.value.map((p) => p.shortDisplayName).join(', ')})',
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'S-13 Territórios (Indicadores do Hourglass PDF + Cobertura no Período)',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text(
                  'No período (${sc.startMonthKey ?? '-'} a ${sc.endMonthKey ?? '-'}): ${sc.unworkedTerritoriesInPeriodCount} de ${ts.activeCards} cartões NÃO trabalhados ($unworkedPeriodPct%)',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  'Trabalhados: 3m=${ts.completed3mCount} · 6m=${ts.completed6mCount} (${(ts.coverage6mRatio * 100).round()}%) · 12m=${ts.completed12mCount} (${(ts.coverage12mRatio * 100).round()}%)',
                  style: const TextStyle(fontSize: 12),
                ),
                Text(
                  'Em campo agora: ${ts.assignedNowCount} (>3m: ${ts.inProgressOver3mCount} · >6m: ${ts.inProgressOver6mCount}) · Livres: ${ts.unassignedCount}',
                  style: const TextStyle(fontSize: 12),
                ),
                Text(
                  'Sem trabalho: >6m=${ts.unworkedOver6mCount} · >12m=${ts.unworkedOver12mCount} · >24m=${ts.unworkedOver24mCount} · Nunca=${ts.neverWorkedCount}',
                  style: const TextStyle(fontSize: 12),
                ),
                Text(
                  'Ciclo médio entre saídas: ${ts.avgCheckoutIntervalWeeks != null ? '${ts.avgCheckoutIntervalWeeks!.toStringAsFixed(1)} sem.' : '—'} · Participação S-13 (12m): ${(ts.publisherTerritoryParticipationRatio * 100).round()}% dos ativos',
                  style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                ),
                if (sc.cityAddressStats != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Endereços da Cidade (Censo & Busca): ${sc.cityAddressStats!.cityTotalAddresses} em ${sc.cityAddressStats!.cityCardsCount} cartões '
                    '(${sc.cityAddressStats!.cityActiveAddresses} ativos · ${sc.cityAddressStats!.cityDncAddresses} DNC · +${sc.cityAddressStats!.cityNewInPeriodCount} novos no período · +${sc.cityAddressStats!.cityNewCurrentMonthCount} neste mês)',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (sc.groupSummaries.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text(
              'Saúde por Grupo de Campo:',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            for (final g in sc.groupSummaries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Text(
                      '${g.group.name} (${g.overseerName})',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${g.activeMembers} atv · ${g.regularPioneersCount} PR${g.specialPioneersCount > 0 ? ' · ${g.specialPioneersCount} PE' : ''}${g.nativeMembersCount > 0 ? ' · ${g.nativeMembersCount} Nat.' : ''} · ${(g.latestReportingRate * 100).round()}% S-1 · ${g.latestStudiesPerMember.toStringAsFixed(1)} est/pub',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ],
                ),
              ),
          ],
          if (sc.missingLatestMonthPubs.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Relatórios pendentes (${sc.latestMonthKey ?? '-'}): ${sc.missingLatestMonthPubs.map((p) => p.shortDisplayName).join(', ')}',
              style: const TextStyle(fontSize: 12, color: Colors.redAccent),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAlertsCard(List<HourglassFieldAlert> alerts, bool isDark) {
    final urgentCount = alerts
        .where((a) => a.severity == HourglassFieldAlertSeverity.urgent)
        .length;
    return _buildCollapsibleSection(
      expanded: _showAlerts,
      onToggle: () => setState(() => _showAlerts = !_showAlerts),
      icon: Icons.notifications_active_outlined,
      iconColor: const Color(0xFFD97706),
      title: 'Acompanhamento Prático (${alerts.length})',
      collapsedSummary: urgentCount > 0
          ? '$urgentCount prioritário(s) · ${alerts.first.title}'
          : alerts.first.title,
      cardColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFBEB),
      child: Column(
        children: [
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
    );
  }

  Widget _buildHoursAndStudiesCharts(List<HourglassMonthlyTotal> chartTotals) {
    return _buildCollapsibleSection(
      expanded: _showCharts,
      onToggle: () => setState(() => _showCharts = !_showCharts),
      icon: Icons.bar_chart,
      iconColor: const Color(0xFF7C3AED),
      title: 'Gráficos de Campo e Estudos',
      collapsedSummary: _chartsNormalized
          ? 'Modo realista: Estudos/Pub. & Horas/PR (${chartTotals.length}m)'
          : 'Modo bruto: Totais mensais (${chartTotals.length}m)',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ChoiceChip(
                label: const Text('6m'),
                selected: _chartMonthsWindow == 6,
                onSelected: (_) => setState(() => _chartMonthsWindow = 6),
              ),
              ChoiceChip(
                label: const Text('12m'),
                selected: _chartMonthsWindow == 12,
                onSelected: (_) => setState(() => _chartMonthsWindow = 12),
              ),
              ChoiceChip(
                label: const Text('Tudo'),
                selected: _chartMonthsWindow == 999,
                onSelected: (_) => setState(() => _chartMonthsWindow = 999),
              ),
              const SizedBox(width: 8),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: true, label: Text('Por Publicador')),
                  ButtonSegment(value: false, label: Text('Totais Brutos')),
                ],
                selected: {_chartsNormalized},
                onSelectionChanged: (s) =>
                    setState(() => _chartsNormalized = s.first),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _chartsNormalized
                ? 'Média Mensal de Horas por Pioneiro Regular (Horas / Qtd. PR)'
                : 'Horas Mensais Empilhadas (Pioneiros Regulares + Auxiliares)',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 14,
            children: _chartsNormalized
                ? const [
                    _LegendDot(
                      color: Color(0xFF7C3AED),
                      label: 'Horas médias por PR',
                    ),
                  ]
                : const [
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
          const SizedBox(height: 10),
          SizedBox(
            height: 205,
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
                        _chartsNormalized
                            ? '${t.month}\nMédia PR: ${t.avgHoursPerRegPioneer.toStringAsFixed(1)}h (${t.reg.count} PR)\nEst./Pub.: ${t.studiesPerReporter.toStringAsFixed(2)}'
                            : '${t.month}\nReg: ${t.reg.hours.round()}h · Aux: ${t.aux.hours.round()}h\nTotal: ${t.totalHours.round()}h (${t.totalStudies} est.)',
                        const TextStyle(color: Colors.white, fontSize: 11),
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
                        if (_chartsNormalized)
                          BarChartRodData(
                            toY: chartTotals[i].avgHoursPerRegPioneer,
                            width: 16,
                            borderRadius: BorderRadius.circular(3),
                            color: const Color(0xFF7C3AED),
                          )
                        else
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
          const SizedBox(height: 16),
          Text(
            _chartsNormalized
                ? 'Estudos Bíblicos por Publicador Ativo (independe do tamanho do rol)'
                : 'Estudos Bíblicos por Mês (Totais Absolutos)',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 14,
            children: _chartsNormalized
                ? const [
                    _LegendDot(
                      color: Color(0xFF2563EB),
                      label: 'Estudos / Publicador',
                    ),
                  ]
                : const [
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
          const SizedBox(height: 10),
          SizedBox(
            height: 190,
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
                  if (_chartsNormalized)
                    LineChartBarData(
                      isCurved: true,
                      color: const Color(0xFF2563EB),
                      barWidth: 3,
                      dotData: const FlDotData(show: true),
                      spots: [
                        for (var i = 0; i < chartTotals.length; i++)
                          FlSpot(
                            i.toDouble(),
                            chartTotals[i].studiesPerReporter,
                          ),
                      ],
                    )
                  else ...[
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
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRegionClosingOverviewCard(
    List<HourglassRegionClosingSummary> summaries,
  ) {
    final overall = summaries.first;
    final regions = summaries.skip(1).toList();
    return _buildCollapsibleSection(
      expanded: _showRegions,
      onToggle: () => setState(() => _showRegions = !_showRegions),
      icon: Icons.pie_chart_outline,
      iconColor: const Color(0xFF0D9488),
      title: 'Fechamento de Territórios S-13 por Região (Toque para filtrar)',
      collapsedSummary:
          '${overall.workedInPeriodCount}/${overall.totalTerritories} concluídos em 180d · ${overall.neverWorkedCount} nunca trabalhados',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
                            style: const TextStyle(fontWeight: FontWeight.w600),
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
    );
  }

  Widget _buildPioneerPacingCard({
    required List<int> availSy,
    required int currentSy,
    required List<HourglassPioneerPacing> pioneerPacing,
  }) {
    return _buildCollapsibleSection(
      expanded: _showPioneers,
      onToggle: () => setState(() => _showPioneers = !_showPioneers),
      icon: Icons.speed,
      iconColor: const Color(0xFF0D9488),
      title: 'Termômetro Anual dos Pioneiros (Alvo 600h + Meta Mensal)',
      collapsedSummary: 'AS $currentSy · ${pioneerPacing.length} exibidos',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (availSy.isNotEmpty)
                DropdownButton<int>(
                  value: currentSy,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final sy in availSy)
                      DropdownMenuItem(value: sy, child: Text('AS $sy')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedServiceYear = v);
                  },
                ),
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
          if (pioneerPacing.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Nenhum pioneiro neste filtro.',
                style: TextStyle(fontSize: 12.5, color: Colors.grey),
              ),
            ),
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
                            '${p.publisher.shortDisplayName}${p.publisher.isSpecialPioneer ? ' (PE)' : ''}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${p.totalHours.toStringAsFixed(0)}/${p.annualQuota.toStringAsFixed(0)}h · Est. ${p.totalStudies}/${p.avgStudiesPerMonth.toStringAsFixed(1)} · meta ${p.requiredMonthlyHoursRemaining.toStringAsFixed(0)}h/m',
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
