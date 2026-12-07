import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../providers.dart';
import 'hourglass_publisher_dossier_dialog.dart';
import 'hourglass_report_attendance_dialogs.dart';

/// Aba 3 — Relatórios de Campo (S-1 / S-21) & Grupos de Campo (sem matriz de privilégios).
class HourglassReportsTab extends ConsumerStatefulWidget {
  final HourglassWorkspace workspace;

  const HourglassReportsTab({super.key, required this.workspace});

  @override
  ConsumerState<HourglassReportsTab> createState() =>
      _HourglassReportsTabState();
}

class _HourglassReportsTabState extends ConsumerState<HourglassReportsTab> {
  String _viewMode = 's1'; // 's1', 's21', 'grupos'
  String? _selectedMonthKey;
  String _s21Filter =
      'todos'; // 'todos', 'pioneiros', 'sem_estudo', 'pendentes'
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<String> _availableReportMonths(HourglassWorkspace ws) {
    final keys = <String>{
      for (final r in ws.reports) r.yearMonthKey,
      for (final m in ws.monthlyTotals)
        if (m.totalReportedCount > 0 || m.totalHours > 0) m.month,
    };
    final list = keys.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 's1', label: Text('Totais S-1')),
                    ButtonSegment(value: 's21', label: Text('S-21')),
                    ButtonSegment(value: 'grupos', label: Text('Grupos')),
                  ],
                  selected: {_viewMode},
                  onSelectionChanged: (s) =>
                      setState(() => _viewMode = s.first),
                ),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.note_add_outlined, size: 17),
                label: const Text('Lançar S-21'),
                onPressed: () =>
                    showHourglassEditReportDialog(context, ref, workspace: ws),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: switch (_viewMode) {
            's21' => _buildS21MonthLedger(ws),
            'grupos' => _buildFieldGroupsView(ws),
            _ => _buildMonthlyS1TotalsView(ws),
          },
        ),
      ],
    );
  }

  Widget _buildMonthlyS1TotalsView(HourglassWorkspace ws) {
    final nonZero =
        ws.effectiveMonthlyTotals
            .where((m) => m.totalReportedCount > 0 || m.totalHours > 0)
            .toList()
          ..sort((a, b) => a.month.compareTo(b.month));
    if (nonZero.isEmpty) {
      return Center(
        child: Text(
          ws.reports.isEmpty
              ? 'Nenhum total mensal de campo importado ainda.'
              : 'Use a aba "Cartões S-21" para consultar os ${ws.reports.length} relatórios individuais.',
        ),
      );
    }

    final chartSlice = nonZero.length > 12
        ? nonZero.sublist(nonZero.length - 12)
        : nonZero;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Participação Mensal por Modalidade (S-1)',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Wrap(
                  spacing: 14,
                  children: [
                    _PillLegend(
                      color: Color(0xFF0F766E),
                      label: 'P. Especiais (Sep.)',
                    ),
                    _PillLegend(
                      color: Color(0xFF7C3AED),
                      label: 'P. Regulares',
                    ),
                    _PillLegend(
                      color: Color(0xFF0D9488),
                      label: 'P. Auxiliares',
                    ),
                    _PillLegend(
                      color: Color(0xFF2563EB),
                      label: 'Publicadores',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 200,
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
                            getTitlesWidget: (v, _) {
                              final idx = v.toInt();
                              if (idx < 0 || idx >= chartSlice.length) {
                                return const SizedBox.shrink();
                              }
                              final m = chartSlice[idx].month;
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
                        for (var i = 0; i < chartSlice.length; i++)
                          BarChartGroupData(
                            x: i,
                            barRods: [
                              BarChartRodData(
                                toY: chartSlice[i].totalReportedCount
                                    .toDouble(),
                                width: 16,
                                borderRadius: BorderRadius.circular(3),
                                rodStackItems: [
                                  BarChartRodStackItem(
                                    0,
                                    chartSlice[i].spec.count.toDouble(),
                                    const Color(0xFF0F766E),
                                  ),
                                  BarChartRodStackItem(
                                    chartSlice[i].spec.count.toDouble(),
                                    (chartSlice[i].spec.count +
                                            chartSlice[i].reg.count)
                                        .toDouble(),
                                    const Color(0xFF7C3AED),
                                  ),
                                  BarChartRodStackItem(
                                    (chartSlice[i].spec.count +
                                            chartSlice[i].reg.count)
                                        .toDouble(),
                                    (chartSlice[i].spec.count +
                                            chartSlice[i].reg.count +
                                            chartSlice[i].aux.count)
                                        .toDouble(),
                                    const Color(0xFF0D9488),
                                  ),
                                  BarChartRodStackItem(
                                    (chartSlice[i].spec.count +
                                            chartSlice[i].reg.count +
                                            chartSlice[i].aux.count)
                                        .toDouble(),
                                    chartSlice[i].grandTotalReportedCount
                                        .toDouble(),
                                    const Color(0xFF2563EB),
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
        for (final m in nonZero.reversed)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              onTap: () {
                setState(() {
                  _selectedMonthKey = m.month;
                  _viewMode = 's21';
                });
              },
              leading: CircleAvatar(
                backgroundColor: const Color(0xFF1B365D),
                child: Text(
                  m.month.length >= 7 ? m.month.substring(5) : m.month,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              title: Text(
                m.spec.count > 0 || m.specialHours > 0
                    ? '${m.month} — Total Geral: ${m.grandTotalHours.round()}h · ${m.grandTotalStudies} est. (Cong: ${m.congregationHours.round()}h/${m.congregationStudies} est. + PE: ${m.specialHours.round()}h/${m.specialStudies} est.)'
                    : '${m.month} — ${m.congregationHours.round()}h · ${m.congregationStudies} est. (${m.studiesPerReporter.toStringAsFixed(2)}/pub · ${m.congregationReportedCount}${m.rosterActiveCount > 0 ? '/${m.rosterActiveCount}' : ''} relat.)',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                'Pub: ${m.pub.count} (${m.pub.studies} est.) · Aux: ${m.aux.count} (${m.aux.hours.round()}h) · Reg: ${m.reg.count} (${m.reg.hours.round()}h · ${m.avgHoursPerRegPioneer.toStringAsFixed(1)}h/PR)${m.spec.count > 0 ? ' · PE: ${m.spec.count} (${m.spec.hours.round()}h · ${m.avgHoursPerSpecialPioneer.toStringAsFixed(1)}h/PE)' : ''}${m.totalLateReports > 0 ? ' · ${m.totalLateReports} atraso(s)' : ''}',
              ),
              trailing: const Icon(Icons.chevron_right),
            ),
          ),
      ],
    );
  }

  Widget _buildS21MonthLedger(HourglassWorkspace ws) {
    final months = _availableReportMonths(ws);
    if (months.isEmpty) {
      return const Center(child: Text('Nenhum relatório S-21 lançado ainda.'));
    }
    final activeMonth =
        (_selectedMonthKey != null && months.contains(_selectedMonthKey))
        ? _selectedMonthKey!
        : months.first;
    final parts = activeMonth.split('-');
    final y = int.tryParse(parts[0]) ?? DateTime.now().year;
    final m = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 1;

    final monthReports =
        ws.reports.where((r) => r.yearMonthKey == activeMonth).toList()..sort(
          (a, b) => ws
              .resolvePersonName(a.userId)
              .compareTo(ws.resolvePersonName(b.userId)),
        );
    final missingPubs = ws.missingReportsForMonth(y, m);
    final q = _searchCtrl.text.trim().toLowerCase();

    final filteredReports = monthReports.where((r) {
      if (_s21Filter == 'pioneiros' && (r.pioneer ?? '').isEmpty) return false;
      if (_s21Filter == 'sem_estudo' && (r.studies ?? 0) > 0) return false;
      if (q.isEmpty) return true;
      return ws.resolvePersonName(r.userId).toLowerCase().contains(q);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              DropdownButton<String>(
                value: activeMonth,
                items: [
                  for (final mk in months)
                    DropdownMenuItem(value: mk, child: Text(mk)),
                ],
                onChanged: (v) => setState(() => _selectedMonthKey = v),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Filtrar publicador...',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              ChoiceChip(
                label: Text('Enviados (${monthReports.length})'),
                selected: _s21Filter == 'todos',
                onSelected: (_) => setState(() => _s21Filter = 'todos'),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                label: const Text('Pioneiros'),
                selected: _s21Filter == 'pioneiros',
                onSelected: (_) => setState(() => _s21Filter = 'pioneiros'),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                label: const Text('Sem estudo'),
                selected: _s21Filter == 'sem_estudo',
                onSelected: (_) => setState(() => _s21Filter = 'sem_estudo'),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                label: Text('Pendentes (${missingPubs.length})'),
                selected: _s21Filter == 'pendentes',
                onSelected: (_) => setState(() => _s21Filter = 'pendentes'),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _s21Filter == 'pendentes'
              ? (missingPubs.isEmpty
                    ? const Center(
                        child: Text(
                          'Todos os publicadores ativos já possuem relatório neste mês!',
                        ),
                      )
                    : ListView.separated(
                        itemCount: missingPubs.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (ctx, i) {
                          final pub = missingPubs[i];
                          return ListTile(
                            leading: const CircleAvatar(
                              backgroundColor: Color(0xFFD97706),
                              child: Icon(
                                Icons.schedule,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                            title: Text(pub.fullName),
                            subtitle: Text(
                              '${pub.statusPt} · Sem S-21 em $activeMonth',
                            ),
                            trailing: TextButton(
                              onPressed: () => showHourglassEditReportDialog(
                                context,
                                ref,
                                workspace: ws,
                                preselectedPublisher: pub,
                                initialYear: y,
                                initialMonth: m,
                              ),
                              child: const Text('Lançar'),
                            ),
                          );
                        },
                      ))
              : ListView.separated(
                  itemCount: filteredReports.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    final r = filteredReports[i];
                    final pub = ws.publishersById[r.userId];
                    return ListTile(
                      onTap: pub != null
                          ? () => HourglassPublisherDossierDialog.show(
                              context,
                              ws,
                              pub,
                            )
                          : null,
                      leading: CircleAvatar(
                        backgroundColor: (r.pioneer ?? '').isNotEmpty
                            ? const Color(0xFF7C3AED)
                            : AppTheme.primaryBlue,
                        child: Text(
                          r.hours.round().toString(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      title: Text(
                        ws.resolvePersonName(r.userId),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        [
                          r.pioneer ?? 'Publicador',
                          '${r.hours.toStringAsFixed(1)}h',
                          if ((r.creditHours ?? 0) > 0)
                            '+${r.creditHours!.toStringAsFixed(0)}h abono',
                          '${r.studies ?? 0} estudo(s)',
                          if (r.remarks != null && r.remarks!.isNotEmpty)
                            r.remarks!,
                        ].join(' · '),
                      ),
                      trailing: IconButton(
                        tooltip: 'Editar relatório S-21',
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () => showHourglassEditReportDialog(
                          context,
                          ref,
                          workspace: ws,
                          preselectedPublisher: pub,
                          existingReport: r,
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildFieldGroupsView(HourglassWorkspace ws) {
    final sortedAll = List<HourglassPublisher>.from(ws.publishers)
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    final resolvedGroups = ws.resolvedFsGroups;
    final groupSummaries = <int, HourglassGroupHealthSummary>{
      for (final s in ws.buildGroupHealthSummaries()) s.group.id: s,
    };
    final groupedIds = <int>{};
    for (final g in resolvedGroups) {
      for (final m in ws.membersOfGroup(g)) {
        groupedIds.add(m.id);
      }
    }
    final ungrouped = sortedAll
        .where((p) => !groupedIds.contains(p.id))
        .toList();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        if (resolvedGroups.isNotEmpty)
          for (final g in resolvedGroups)
            () {
              final members = ws.membersOfGroup(g);
              final summary = groupSummaries[g.id];
              final overseer = g.overseerId != null
                  ? ws.resolvePersonName(g.overseerId!)
                  : '—';
              final assistant = g.assistantId != null
                  ? ws.resolvePersonName(g.assistantId!)
                  : 'Sem ajudante';
              final ratePct = summary != null
                  ? (summary.latestReportingRate * 100).round()
                  : null;
              return Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: ExpansionTile(
                  initiallyExpanded: true,
                  leading: const CircleAvatar(child: Icon(Icons.groups)),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          g.name.isNotEmpty ? g.name : 'Grupo ${g.id}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Editar dirigente / ajudante / grupo',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () => _showEditGroupDialog(ws, g),
                      ),
                    ],
                  ),
                  subtitle: Text(
                    [
                      'Dirigente: $overseer · Ajudante: $assistant (${members.length} membros)',
                      if (summary != null)
                        [
                          'Ativos: ${summary.activeMembers}',
                          'PR: ${summary.regularPioneersCount}',
                          if (summary.specialPioneersCount > 0)
                            'PE: ${summary.specialPioneersCount}',
                          if (summary.nativeMembersCount > 0)
                            'Nativos: ${summary.nativeMembersCount}',
                          if (ratePct != null) 'Relat.: $ratePct%',
                          if (ratePct != null)
                            '${summary.latestStudiesPerMember.toStringAsFixed(1)} est./pub',
                        ].join(' · '),
                    ].join('\n'),
                  ),
                  children: [for (final m in members) _publisherTile(ws, m)],
                ),
              );
            }(),
        if (ungrouped.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: ExpansionTile(
              initiallyExpanded: resolvedGroups.isEmpty,
              leading: const CircleAvatar(
                child: Icon(Icons.group_off_outlined),
              ),
              title: Text(
                'Sem Grupo Definido (${ungrouped.length})',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: const Text(
                'Toque no publicador para vincular ao Grupo 1 ou outro grupo',
              ),
              children: [for (final m in ungrouped) _publisherTile(ws, m)],
            ),
          ),
        Card(
          child: ExpansionTile(
            initiallyExpanded: resolvedGroups.isEmpty,
            leading: const CircleAvatar(child: Icon(Icons.people_outline)),
            title: Text(
              'Publicadores Ativos (${sortedAll.length})',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: const Text(
              'Toque para ver cartão S-21, classificação PE/Nativo e territórios S-13',
            ),
            children: [for (final p in sortedAll) _publisherTile(ws, p)],
          ),
        ),
        if (ws.notPublishers.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: ExpansionTile(
              leading: const CircleAvatar(child: Icon(Icons.person_outline)),
              title: Text(
                'Não Publicadores / Outros (${ws.notPublishers.length})',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              children: [
                for (final np in ws.notPublishers)
                  ListTile(
                    dense: true,
                    title: Text(np.fullName),
                    subtitle: Text(
                      [
                        if (np.status.isNotEmpty) np.status,
                        if (np.reason.isNotEmpty) 'Motivo: ${np.reason}',
                      ].join(' · '),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _publisherTile(HourglassWorkspace ws, HourglassPublisher p) {
    final pReports = ws.reports.where((r) => r.userId == p.id).toList()
      ..sort(
        (a, b) => (b.year * 100 + b.month).compareTo(a.year * 100 + a.month),
      );
    final latest = pReports.isNotEmpty ? pReports.first : null;
    return ListTile(
      dense: true,
      onTap: () => HourglassPublisherDossierDialog.show(context, ws, p),
      leading: CircleAvatar(
        radius: 16,
        backgroundColor: p.isSpecialPioneer
            ? const Color(0xFF0F766E)
            : p.isRegularPioneer
            ? const Color(0xFF7C3AED)
            : AppTheme.primaryBlue,
        child: Text(
          p.firstname.isNotEmpty ? p.firstname[0].toUpperCase() : '#',
          style: const TextStyle(color: Colors.white, fontSize: 12),
        ),
      ),
      title: Wrap(
        spacing: 6,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(p.fullName),
          if (p.isSpecialPioneer)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: const Color(0xFF0F766E).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: const Color(0xFF0F766E).withValues(alpha: 0.45),
                ),
              ),
              child: const Text(
                'PE',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF0F766E),
                ),
              ),
            ),
          if (p.isNativeTicuna)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: const Color(0xFFD97706).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: const Color(0xFFD97706).withValues(alpha: 0.45),
                ),
              ),
              child: const Text(
                'Nativo (Ticuna)',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFB45309),
                ),
              ),
            ),
        ],
      ),
      subtitle: Text(
        [
          p.statusPt,
          if (!p.isBaptized) 'Não batizado',
          if (latest != null)
            'Último (${latest.yearMonthKey}): ${latest.hours.toStringAsFixed(0)}h · ${latest.studies ?? 0} est.',
        ].join(' · '),
      ),
      trailing: const Icon(Icons.chevron_right),
    );
  }

  Future<void> _showEditGroupDialog(
    HourglassWorkspace ws,
    HourglassFsGroup group,
  ) async {
    final nameCtrl = TextEditingController(
      text: group.name.isNotEmpty ? group.name : 'Grupo ${group.id}',
    );
    final sortedPubs = List<HourglassPublisher>.from(ws.publishers)
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    final pubIds = {for (final p in sortedPubs) p.id};
    int? overseerId =
        (group.overseerId != null && pubIds.contains(group.overseerId))
        ? group.overseerId
        : null;
    int? assistantId =
        (group.assistantId != null && pubIds.contains(group.assistantId))
        ? group.assistantId
        : null;

    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              'Editar ${group.name.isNotEmpty ? group.name : 'Grupo ${group.id}'}',
            ),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nome do Grupo',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    initialValue: overseerId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Superintendente / Dirigente do Grupo',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('Sem dirigente definido'),
                      ),
                      for (final p in sortedPubs)
                        DropdownMenuItem<int?>(
                          value: p.id,
                          child: Text(p.fullName),
                        ),
                    ],
                    onChanged: (v) => setDState(() => overseerId = v),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    initialValue: assistantId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Ajudante do Grupo',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('Sem ajudante'),
                      ),
                      for (final p in sortedPubs)
                        DropdownMenuItem<int?>(
                          value: p.id,
                          child: Text(p.fullName),
                        ),
                    ],
                    onChanged: (v) => setDState(() => assistantId = v),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dCtx, true),
                child: const Text('Salvar Grupo'),
              ),
            ],
          ),
        ),
      );
      if (saved != true) return;
      final nextName = nameCtrl.text.trim().isNotEmpty
          ? nameCtrl.text.trim()
          : group.name;
      await ref
          .read(hourglassRepositoryProvider)
          .upsertFsGroup(
            group.copyWith(
              name: nextName,
              overseerId: overseerId,
              clearOverseerId: overseerId == null,
              assistantId: assistantId,
              clearAssistantId: assistantId == null,
            ),
          );
    } catch (e, st) {
      AppLogger.warning('Falha ao atualizar grupo Hourglass', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao salvar grupo: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      nameCtrl.dispose();
    }
  }
}

class _PillLegend extends StatelessWidget {
  final Color color;
  final String label;

  const _PillLegend({required this.color, required this.label});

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
