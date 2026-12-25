import 'dart:typed_data';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../hourglass/hourglass_official_s21_pdf_service.dart';
import '../../../reports/binary_file_saver.dart';
import '../../providers.dart';
import '../../widgets/collapsible_filter_header.dart';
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
  String? _selectedPubTagFilter;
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
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    key: const Key('btn_export_s21_modalities'),
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
                    label: const Text('PDF S-21 Oficial'),
                    onPressed: () => _openOfficialS21ModalitiesDialog(ws),
                  ),
                  FilledButton.icon(
                    icon: const Icon(Icons.note_add_outlined, size: 17),
                    label: const Text('Lançar S-21'),
                    onPressed: () => showHourglassEditReportDialog(
                      context,
                      ref,
                      workspace: ws,
                    ),
                  ),
                ],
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

  Future<void> _openOfficialS21ModalitiesDialog(HourglassWorkspace ws) async {
    final years = HourglassOfficialS21PdfService.availableServiceYears(ws);
    final families = HourglassOfficialS21PdfService.buildFamilyGroups(ws);
    final allActivePubs = ws.publishers.where((p) => !p.isInactive).toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));

    var exportMode = 'individual'; // 'modalities' | 'individual'
    var selectedYear = years.first;
    int? selectedGroupId; // null = toda a congregação
    final selectedKinds = Set<S21ModalityKind>.from(S21ModalityKind.values);

    // Filtros de exportação individual
    var indScope =
        'all'; // 'all' | 'group' | 'modality' | 'family' | 'selected'
    var indModality = 'reg'; // 'pub' | 'aux' | 'reg' | 'spec' | 'elder' | 'ms'
    int? indFamilyId = families.keys.firstOrNull;
    final pickedPubIds = <int>{};
    var pubSearch = '';

    List<HourglassPublisher> resolveTargets() {
      switch (indScope) {
        case 'group':
          if (selectedGroupId == null) return allActivePubs;
          final grp = ws.resolvedFsGroups
              .where((g) => g.id == selectedGroupId)
              .firstOrNull;
          if (grp == null) return const [];
          return allActivePubs
              .where(
                (p) =>
                    grp.memberIds.contains(p.id) ||
                    (!p.isExplicitlyUngrouped && p.groupId == grp.id),
              )
              .toList();
        case 'modality':
          return allActivePubs.where((p) {
            return switch (indModality) {
              'spec' => p.isSpecialPioneer,
              'reg' => p.isRegularPioneer,
              'aux' => p.isContinuousAuxPioneer,
              'elder' => p.isElder,
              'ms' => p.isMs,
              _ =>
                !p.isSpecialPioneer &&
                    !p.isRegularPioneer &&
                    !p.isContinuousAuxPioneer,
            };
          }).toList();
        case 'family':
          return indFamilyId != null
              ? (families[indFamilyId]?.members ?? const [])
              : const [];
        case 'selected':
          return allActivePubs
              .where((p) => pickedPubIds.contains(p.id))
              .toList();
        default:
          return allActivePubs;
      }
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final targets = resolveTargets();
          final filteredPubs = allActivePubs
              .where(
                (p) =>
                    pubSearch.trim().isEmpty ||
                    p.fullName.toLowerCase().contains(pubSearch.toLowerCase()),
              )
              .toList();

          return AlertDialog(
            title: const Text('Exportar Cartões S-21-T Oficiais (11/23)'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(
                          value: 'modalities',
                          label: Text('Por Modalidade'),
                        ),
                        ButtonSegment(
                          value: 'individual',
                          label: Text('Publicadores / Família'),
                        ),
                      ],
                      selected: {exportMode},
                      onSelectionChanged: (s) =>
                          setD(() => exportMode = s.first),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      initialValue: selectedYear,
                      decoration: const InputDecoration(
                        labelText: 'Ano de serviço',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        for (final y in years)
                          DropdownMenuItem(
                            value: y,
                            child: Text(
                              'Ano de serviço $y (Set/${y - 1}–Ago/$y)',
                            ),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) setD(() => selectedYear = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    if (exportMode == 'modalities') ...[
                      const Text(
                        'Gera 1 cartão S-21 por modalidade com a quantidade de irmãos nas observações.',
                        style: TextStyle(fontSize: 11.5, color: Colors.grey),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<int?>(
                        initialValue: selectedGroupId,
                        decoration: const InputDecoration(
                          labelText: 'Congregação / Grupo',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text('Toda a Congregação (S-1)'),
                          ),
                          for (final g in ws.resolvedFsGroups)
                            DropdownMenuItem<int?>(
                              value: g.id,
                              child: Text(g.name),
                            ),
                        ],
                        onChanged: (v) => setD(() => selectedGroupId = v),
                      ),
                      const SizedBox(height: 8),
                      for (final kind in S21ModalityKind.values)
                        CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(kind.title),
                          value: selectedKinds.contains(kind),
                          onChanged: (v) => setD(() {
                            if (v == true) {
                              selectedKinds.add(kind);
                            } else if (selectedKinds.length > 1) {
                              selectedKinds.remove(kind);
                            }
                          }),
                        ),
                    ] else ...[
                      DropdownButtonFormField<String>(
                        initialValue: indScope,
                        decoration: const InputDecoration(
                          labelText: 'Quem exportar (1 cartão por página)',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'all',
                            child: Text(
                              'Todos os publicadores ativos (${allActivePubs.length})',
                            ),
                          ),
                          const DropdownMenuItem(
                            value: 'group',
                            child: Text('Um grupo de campo'),
                          ),
                          const DropdownMenuItem(
                            value: 'modality',
                            child: Text(
                              'Uma modalidade (Regulares, Aux., Esp., etc.)',
                            ),
                          ),
                          if (families.isNotEmpty)
                            DropdownMenuItem(
                              value: 'family',
                              child: Text(
                                'Uma família específica (${families.length})',
                              ),
                            ),
                          const DropdownMenuItem(
                            value: 'selected',
                            child: Text('Selecionar 1 ou mais pessoas'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) setD(() => indScope = v);
                        },
                      ),
                      const SizedBox(height: 8),
                      if (indScope == 'group')
                        DropdownButtonFormField<int?>(
                          initialValue: selectedGroupId,
                          decoration: const InputDecoration(
                            labelText: 'Grupo',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            const DropdownMenuItem<int?>(
                              value: null,
                              child: Text('Todos os grupos'),
                            ),
                            for (final g in ws.resolvedFsGroups)
                              DropdownMenuItem<int?>(
                                value: g.id,
                                child: Text(g.name),
                              ),
                          ],
                          onChanged: (v) => setD(() => selectedGroupId = v),
                        ),
                      if (indScope == 'modality')
                        DropdownButtonFormField<String>(
                          initialValue: indModality,
                          decoration: const InputDecoration(
                            labelText: 'Modalidade / Designação',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'reg',
                              child: Text('Pioneiros regulares'),
                            ),
                            DropdownMenuItem(
                              value: 'aux',
                              child: Text('Pioneiros auxiliares'),
                            ),
                            DropdownMenuItem(
                              value: 'spec',
                              child: Text('Pioneiros especiais'),
                            ),
                            DropdownMenuItem(
                              value: 'pub',
                              child: Text('Publicadores'),
                            ),
                            DropdownMenuItem(
                              value: 'elder',
                              child: Text('Anciãos'),
                            ),
                            DropdownMenuItem(
                              value: 'ms',
                              child: Text('Servos ministeriais'),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null) setD(() => indModality = v);
                          },
                        ),
                      if (indScope == 'family' && families.isNotEmpty)
                        DropdownButtonFormField<int>(
                          initialValue: indFamilyId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Família',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (final e in families.entries)
                              DropdownMenuItem(
                                value: e.key,
                                child: Text(
                                  e.value.label,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) => setD(() => indFamilyId = v),
                        ),
                      if (indScope == 'selected') ...[
                        TextField(
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search, size: 17),
                            hintText: 'Filtrar nome...',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (v) => setD(() => pubSearch = v),
                        ),
                        const SizedBox(height: 6),
                        SizedBox(
                          height: 190,
                          child: ListView.builder(
                            itemCount: filteredPubs.length,
                            itemBuilder: (_, i) {
                              final p = filteredPubs[i];
                              final sel = pickedPubIds.contains(p.id);
                              return CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(p.fullName),
                                subtitle: Text(
                                  p.statusPt,
                                  style: const TextStyle(fontSize: 10.5),
                                ),
                                value: sel,
                                onChanged: (v) => setD(() {
                                  if (v == true) {
                                    pickedPubIds.add(p.id);
                                  } else {
                                    pickedPubIds.remove(p.id);
                                  }
                                }),
                              );
                            },
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Text(
                        '${targets.length} cartão(ões) S-21 serão gerados (com observações e crédito de horas preservados).',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                label: const Text('Gerar PDF'),
                onPressed: (exportMode == 'modalities' || targets.isNotEmpty)
                    ? () => Navigator.pop(ctx, true)
                    : null,
              ),
            ],
          );
        },
      ),
    );
    if (ok != true || !mounted) return;
    try {
      Uint8List bytes;
      String fileName;
      if (exportMode == 'modalities') {
        bytes =
            await HourglassOfficialS21PdfService.generateOfficialS21PdfBytes(
              ws,
              serviceYear: selectedYear,
              groupId: selectedGroupId,
              modalities: S21ModalityKind.values
                  .where(selectedKinds.contains)
                  .toList(),
            );
        fileName =
            'S-21_T_Modalidades_AS$selectedYear${selectedGroupId != null ? '_Grupo$selectedGroupId' : ''}.pdf';
      } else {
        final targets = resolveTargets();
        bytes =
            await HourglassOfficialS21PdfService.generateIndividualS21PdfBytes(
              ws,
              publishers: targets,
              serviceYear: selectedYear,
            );
        fileName = targets.length == 1
            ? 'S-21_T_${targets.first.shortDisplayName.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}_AS$selectedYear.pdf'
            : 'S-21_T_${indScope}_${targets.length}_AS$selectedYear.pdf';
      }
      await BinaryFileSaver.saveBytes(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Cartões S-21 Oficiais',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF "$fileName" gerado com sucesso!')),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar S-21 oficial', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao gerar S-21 PDF: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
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

    final pubById = ws.publishersById;
    final filteredReports = monthReports.where((r) {
      if (_s21Filter == 'pioneiros' && (r.pioneer ?? '').isEmpty) return false;
      if (_s21Filter == 'sem_estudo' && (r.studies ?? 0) > 0) return false;
      if (q.isEmpty) return true;
      final nameMatch = ws
          .resolvePersonName(r.userId)
          .toLowerCase()
          .contains(q);
      if (nameMatch) return true;
      final pub = pubById[r.userId];
      return pub != null &&
          pub.extraTags.any((t) => t.toLowerCase().contains(q));
    }).toList();

    return CollapsibleFilterHeader(
      hasActiveFilters: _searchCtrl.text.isNotEmpty || _s21Filter != 'todos',
      header: Column(
        mainAxisSize: MainAxisSize.min,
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
        ],
      ),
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
                        title: pub.extraTags.isEmpty
                            ? Text(pub.fullName)
                            : Wrap(
                                spacing: 6,
                                runSpacing: 3,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(pub.fullName),
                                  for (final tag in pub.extraTags)
                                    _buildExtraTagBadge(tag),
                                ],
                              ),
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
                  title: (pub == null || pub.extraTags.isEmpty)
                      ? Text(
                          ws.resolvePersonName(r.userId),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        )
                      : Wrap(
                          spacing: 6,
                          runSpacing: 3,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              ws.resolvePersonName(r.userId),
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            for (final tag in pub.extraTags)
                              _buildExtraTagBadge(tag),
                          ],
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
    );
  }

  Widget _buildExtraTagBadge(String tag) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: const Color(0xFF1D4ED8).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: const Color(0xFF1D4ED8).withValues(alpha: 0.35),
        ),
      ),
      child: Text(
        tag,
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: Color(0xFF1D4ED8),
        ),
      ),
    );
  }

  Widget _buildFieldGroupsView(HourglassWorkspace ws) {
    final tagFilter = _selectedPubTagFilter;
    bool matchesTagFilter(HourglassPublisher p) {
      if (tagFilter == null || tagFilter.isEmpty) return true;
      return p.extraTags.any((t) => t.toLowerCase() == tagFilter.toLowerCase());
    }

    final sortedAll = List<HourglassPublisher>.from(
      ws.publishers.where(matchesTagFilter),
    )..sort((a, b) => a.fullName.compareTo(b.fullName));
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
    final tagGroups = ws.buildPublisherTagGroups();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      icon: const Icon(Icons.group_add_outlined, size: 18),
                      label: const Text('Novo Grupo'),
                      onPressed: () => _showEditGroupDialog(ws, null),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.tag, size: 18),
                      label: const Text('Equipes / Tags Extras'),
                      onPressed: () => _showBatchTagAssignDialog(ws),
                    ),
                  ],
                ),
                if (tagGroups.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: const Text('Todos'),
                          selected: tagFilter == null,
                          onSelected: (_) =>
                              setState(() => _selectedPubTagFilter = null),
                        ),
                        for (final entry in tagGroups.entries) ...[
                          const SizedBox(width: 6),
                          ChoiceChip(
                            avatar: const Icon(Icons.label_outline, size: 15),
                            label: Text('${entry.key} (${entry.value.length})'),
                            selected:
                                tagFilter?.toLowerCase() ==
                                entry.key.toLowerCase(),
                            onSelected: (sel) => setState(
                              () => _selectedPubTagFilter = sel
                                  ? entry.key
                                  : null,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (tagGroups.isNotEmpty && tagFilter != null) ...[
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: ExpansionTile(
              initiallyExpanded: true,
              leading: const CircleAvatar(
                backgroundColor: Color(0xFF0F766E),
                child: Icon(Icons.engineering_outlined, color: Colors.white),
              ),
              title: Text(
                '$tagFilter (${sortedAll.length})',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: const Text(
                'Publicadores marcados com esta etiqueta especial',
              ),
              children: [
                for (final p in sortedAll)
                  _publisherTile(ws, p, showGroupInSubtitle: true),
              ],
            ),
          ),
        ],
        if (resolvedGroups.isNotEmpty)
          for (final g in resolvedGroups)
            () {
              final allMembers = ws.membersOfGroup(g);
              final members = allMembers.where(matchesTagFilter).toList();
              if (tagFilter != null && members.isEmpty) {
                return const SizedBox.shrink();
              }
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
                      PopupMenuButton<String>(
                        tooltip: 'Gerenciar grupo e membros',
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.more_horiz, size: 20),
                        onSelected: (action) {
                          switch (action) {
                            case 'members':
                              _showManageGroupMembersDialog(ws, g);
                            case 'edit':
                              _showEditGroupDialog(ws, g);
                            case 'delete':
                              _confirmDeleteGroup(ws, g);
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'members',
                            child: ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(Icons.checklist_outlined, size: 18),
                              title: Text('Gerenciar membros'),
                            ),
                          ),
                          PopupMenuItem(
                            value: 'edit',
                            child: ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(Icons.edit_outlined, size: 18),
                              title: Text('Editar grupo / dirigente'),
                            ),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: Colors.redAccent,
                              ),
                              title: Text(
                                'Excluir grupo',
                                style: TextStyle(color: Colors.redAccent),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  subtitle: Text(
                    [
                      'Dirigente: $overseer · Ajudante: $assistant (${allMembers.length} membros)',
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
              initiallyExpanded: true,
              leading: const CircleAvatar(
                child: Icon(Icons.group_off_outlined),
              ),
              title: Text(
                'Sem Grupo Definido (${ungrouped.length})',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: const Text(
                'Use o menu à direita ou toque no publicador para mover entre grupos ou manter Sem grupo',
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
                'Mudaram-se / Não Publicadores (${ws.notPublishers.length})',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: const Text(
                'Histórico S-21, S-1 anteriores e S-13 preservados · Toque para abrir ou reativar',
              ),
              children: [
                for (final np in ws.notPublishers)
                  ListTile(
                    dense: true,
                    title: Text(np.fullName),
                    subtitle: Text(() {
                      final uid = np.userId ?? np.id;
                      final repCnt = ws.reports
                          .where((r) => r.userId == uid)
                          .length;
                      final recCnt = ws.territoryRecords
                          .where((r) => r.userId == uid)
                          .length;
                      final reasonPt = switch (np.reason.toLowerCase()) {
                        'moved' => 'Mudou-se',
                        'died' => 'Falecido',
                        'other' => 'Outro',
                        _ => np.reason,
                      };
                      return [
                        if (np.status.isNotEmpty) np.status,
                        if (reasonPt.isNotEmpty) reasonPt,
                        if (repCnt > 0) '$repCnt S-21',
                        if (recCnt > 0) '$recCnt S-13',
                      ].join(' · ');
                    }()),
                    trailing: const Icon(Icons.chevron_right, size: 18),
                    onTap: () {
                      final uid = np.userId ?? np.id;
                      final snap = np.raw['fa_publisher_snapshot'];
                      final pseudo = snap is Map
                          ? HourglassPublisher.fromJson(
                              Map<String, dynamic>.from(snap),
                            )
                          : HourglassPublisher(
                              id: uid,
                              firstname: np.firstname,
                              lastname: np.lastname,
                              status: np.status,
                              cellphone: np.phone,
                              comments: np.comments,
                              raw: np.raw,
                            );
                      HourglassPublisherDossierDialog.show(
                        context,
                        ws,
                        pseudo,
                        isMovedOut: true,
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _publisherTile(
    HourglassWorkspace ws,
    HourglassPublisher p, {
    bool showGroupInSubtitle = false,
  }) {
    final pReports = ws.reports.where((r) => r.userId == p.id).toList()
      ..sort(
        (a, b) => (b.year * 100 + b.month).compareTo(a.year * 100 + a.month),
      );
    final latest = pReports.isNotEmpty ? pReports.first : null;
    final currentGroup = ws.groupOfPublisher(p);
    final resolvedGroups = ws.resolvedFsGroups;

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
          for (final tag in p.extraTags) _buildExtraTagBadge(tag),
        ],
      ),
      subtitle: Text(
        [
          p.statusPt,
          if (showGroupInSubtitle)
            (currentGroup != null ? currentGroup.name : 'Sem grupo'),
          if (!p.isBaptized) 'Não batizado',
          if (latest != null)
            'Último (${latest.yearMonthKey}): ${latest.hours.toStringAsFixed(0)}h · ${latest.studies ?? 0} est.',
        ].join(' · '),
      ),
      trailing: PopupMenuButton<String>(
        tooltip: 'Mover grupo ou abrir dossiê',
        icon: const Icon(Icons.more_vert, size: 19),
        onSelected: (choice) async {
          if (choice == 'dossier') {
            if (!mounted) return;
            await HourglassPublisherDossierDialog.show(context, ws, p);
            return;
          }
          try {
            final int? targetGid = choice == 'none'
                ? null
                : int.tryParse(choice.replaceFirst('g:', ''));
            await ref
                .read(hourglassRepositoryProvider)
                .setPublisherGroup(publisherId: p.id, groupId: targetGid);
          } catch (e, st) {
            AppLogger.warning('Falha ao mover publicador de grupo', e, st);
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Erro ao mover publicador: $e'),
                  backgroundColor: Colors.redAccent,
                ),
              );
            }
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(
            value: 'dossier',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.badge_outlined, size: 18),
              title: Text('Abrir Dossiê & Tags Extras'),
            ),
          ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'none',
            child: Row(
              children: [
                Icon(
                  currentGroup == null
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 16,
                ),
                const SizedBox(width: 8),
                const Text('Sem grupo'),
              ],
            ),
          ),
          for (final g in resolvedGroups)
            PopupMenuItem(
              value: 'g:${g.id}',
              child: Row(
                children: [
                  Icon(
                    currentGroup?.id == g.id
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Mover para ${g.name.isNotEmpty ? g.name : 'Grupo ${g.id}'}',
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showEditGroupDialog(
    HourglassWorkspace ws,
    HourglassFsGroup? group,
  ) async {
    final isCreate = group == null;
    final nameCtrl = TextEditingController(
      text: group == null
          ? 'Grupo ${ws.resolvedFsGroups.length + 1}'
          : (group.name.isNotEmpty ? group.name : 'Grupo ${group.id}'),
    );
    final sortedPubs = List<HourglassPublisher>.from(ws.publishers)
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    final pubIds = {for (final p in sortedPubs) p.id};
    int? overseerId =
        (group?.overseerId != null && pubIds.contains(group!.overseerId))
        ? group.overseerId
        : null;
    int? assistantId =
        (group?.assistantId != null && pubIds.contains(group!.assistantId))
        ? group.assistantId
        : null;

    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              isCreate
                  ? 'Criar Novo Grupo de Campo'
                  : 'Editar ${group.name.isNotEmpty ? group.name : 'Grupo ${group.id}'}',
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
                child: Text(isCreate ? 'Criar Grupo' : 'Salvar Grupo'),
              ),
            ],
          ),
        ),
      );
      if (saved != true) return;
      final nextName = nameCtrl.text.trim().isNotEmpty
          ? nameCtrl.text.trim()
          : (group?.name ?? 'Novo Grupo');
      final nextGroup = isCreate
          ? HourglassFsGroup(
              id: 0,
              name: nextName,
              overseerId: overseerId,
              assistantId: assistantId,
              raw: const {'fa_group_override': true},
            )
          : group.copyWith(
              name: nextName,
              overseerId: overseerId,
              clearOverseerId: overseerId == null,
              assistantId: assistantId,
              clearAssistantId: assistantId == null,
            );
      await ref.read(hourglassRepositoryProvider).upsertFsGroup(nextGroup);
    } catch (e, st) {
      AppLogger.warning('Falha ao salvar grupo Hourglass', e, st);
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

  Future<void> _confirmDeleteGroup(
    HourglassWorkspace ws,
    HourglassFsGroup group,
  ) async {
    final gName = group.name.isNotEmpty ? group.name : 'Grupo ${group.id}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text('Excluir $gName?'),
        content: const Text(
          'Os integrantes deste grupo ficarão marcados explicitamente como "Sem grupo" para que você possa redistribuí-los livremente.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Excluir Grupo'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(hourglassRepositoryProvider).deleteFsGroup(group.id);
    } catch (e, st) {
      AppLogger.warning('Falha ao excluir grupo Hourglass', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao excluir grupo: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _showManageGroupMembersDialog(
    HourglassWorkspace ws,
    HourglassFsGroup group,
  ) async {
    final currentMembers = ws.membersOfGroup(group).map((p) => p.id).toSet();
    final selected = Set<int>.from(currentMembers);
    final sortedPubs = List<HourglassPublisher>.from(ws.publishers)
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    var filter = '';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) {
          final visible = filter.isEmpty
              ? sortedPubs
              : sortedPubs
                    .where((p) => p.fullName.toLowerCase().contains(filter))
                    .toList();
          return AlertDialog(
            title: Text(
              'Membros de ${group.name.isNotEmpty ? group.name : 'Grupo ${group.id}'}',
            ),
            content: SizedBox(
              width: 440,
              height: 440,
              child: Column(
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      hintText: 'Buscar publicador...',
                      prefixIcon: Icon(Icons.search, size: 18),
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) =>
                        setDState(() => filter = v.trim().toLowerCase()),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Desmarcar um membro atual move o publicador para "Sem grupo".',
                    style: Theme.of(dCtx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (_, idx) {
                        final p = visible[idx];
                        final curG = ws.groupOfPublisher(p);
                        final checked = selected.contains(p.id);
                        return CheckboxListTile(
                          dense: true,
                          value: checked,
                          title: Text(p.fullName),
                          subtitle: Text(
                            curG != null
                                ? 'Atual: ${curG.name}'
                                : 'Atual: Sem grupo',
                          ),
                          onChanged: (v) => setDState(() {
                            if (v == true) {
                              selected.add(p.id);
                            } else {
                              selected.remove(p.id);
                            }
                          }),
                        );
                      },
                    ),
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
                child: Text('Aplicar (${selected.length})'),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed != true) return;
    try {
      await ref
          .read(hourglassRepositoryProvider)
          .setGroupMembers(groupId: group.id, memberIds: selected);
    } catch (e, st) {
      AppLogger.warning('Falha ao atualizar membros do grupo', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao atualizar membros: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _showBatchTagAssignDialog(HourglassWorkspace ws) async {
    final tagCtrl = TextEditingController(
      text: ws.availablePublisherTags.isNotEmpty
          ? ws.availablePublisherTags.first
          : 'Grupo de Construção',
    );
    final selectedPubIds = <int>{};
    void syncCheckedForTag(String tagName) {
      selectedPubIds.clear();
      final lower = tagName.trim().toLowerCase();
      if (lower.isEmpty) return;
      for (final p in ws.publishers) {
        if (p.extraTags.any((t) => t.toLowerCase() == lower)) {
          selectedPubIds.add(p.id);
        }
      }
    }

    syncCheckedForTag(tagCtrl.text);
    final sortedPubs = List<HourglassPublisher>.from(ws.publishers)
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    var filter = '';

    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) {
            final visible = filter.isEmpty
                ? sortedPubs
                : sortedPubs
                      .where((p) => p.fullName.toLowerCase().contains(filter))
                      .toList();
            return AlertDialog(
              title: const Text('Gerenciar Tags Extras em Lote'),
              content: SizedBox(
                width: 440,
                height: 460,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: tagCtrl,
                      decoration: const InputDecoration(
                        labelText:
                            'Etiqueta / Equipe (ex.: Grupo de Construção)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (v) => setDState(() => syncCheckedForTag(v)),
                    ),
                    if (ws.availablePublisherTags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final existing in ws.availablePublisherTags)
                            ActionChip(
                              label: Text(
                                existing,
                                style: const TextStyle(fontSize: 11),
                              ),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => setDState(() {
                                tagCtrl.text = existing;
                                syncCheckedForTag(existing);
                              }),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    TextField(
                      decoration: const InputDecoration(
                        hintText: 'Filtrar publicador...',
                        prefixIcon: Icon(Icons.search, size: 18),
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) =>
                          setDState(() => filter = v.trim().toLowerCase()),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: ListView.builder(
                        itemCount: visible.length,
                        itemBuilder: (_, idx) {
                          final p = visible[idx];
                          final checked = selectedPubIds.contains(p.id);
                          return CheckboxListTile(
                            dense: true,
                            value: checked,
                            title: Text(p.fullName),
                            subtitle: p.extraTags.isNotEmpty
                                ? Text(p.extraTags.join(', '))
                                : null,
                            onChanged: (v) => setDState(() {
                              if (v == true) {
                                selectedPubIds.add(p.id);
                              } else {
                                selectedPubIds.remove(p.id);
                              }
                            }),
                          );
                        },
                      ),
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
                  child: const Text('Salvar Etiqueta'),
                ),
              ],
            );
          },
        ),
      );
      if (confirmed != true) return;
      final tagClean = tagCtrl.text.trim();
      if (tagClean.isEmpty) return;
      final repo = ref.read(hourglassRepositoryProvider);
      final latestWs = await repo.loadWorkspace();
      final lower = tagClean.toLowerCase();
      final changedPubs = <HourglassPublisher>[];
      for (final p in latestWs.publishers) {
        final has = p.extraTags.any((t) => t.toLowerCase() == lower);
        final shouldHave = selectedPubIds.contains(p.id);
        if (shouldHave && !has) {
          changedPubs.add(p.copyWith(extraTags: [...p.extraTags, tagClean]));
        } else if (!shouldHave && has) {
          changedPubs.add(
            p.copyWith(
              extraTags: p.extraTags
                  .where((t) => t.toLowerCase() != lower)
                  .toList(),
            ),
          );
        }
      }
      if (changedPubs.isNotEmpty) {
        await repo.upsertPublishers(changedPubs);
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao atualizar tags extras em lote', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao salvar tags: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      tagCtrl.dispose();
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
