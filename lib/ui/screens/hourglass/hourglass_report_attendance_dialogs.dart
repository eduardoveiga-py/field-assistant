import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_logger.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../providers.dart';

/// Modal compartilhado para lançar ou editar um relatório mensal S-21 do Hourglass.
Future<bool> showHourglassEditReportDialog(
  BuildContext context,
  WidgetRef ref, {
  required HourglassWorkspace workspace,
  HourglassPublisher? preselectedPublisher,
  HourglassReport? existingReport,
  int? initialYear,
  int? initialMonth,
}) async {
  final pubs = workspace.publishers.where((p) => !p.isInactive).toList()
    ..sort((a, b) => a.fullName.compareTo(b.fullName));
  if (pubs.isEmpty && existingReport == null && preselectedPublisher == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Cadastre ou importe publicadores primeiro.'),
      ),
    );
    return false;
  }

  final now = DateTime.now();
  var selectedUserId =
      existingReport?.userId ?? preselectedPublisher?.id ?? pubs.first.id;
  var year = existingReport?.year ?? initialYear ?? now.year;
  var month = existingReport?.month ?? initialMonth ?? now.month;

  final initialHours = existingReport != null
      ? (existingReport.minutes / 60.0)
      : 0.0;
  final hoursCtrl = TextEditingController(
    text: existingReport == null
        ? ''
        : (initialHours == initialHours.roundToDouble()
              ? initialHours.round().toString()
              : initialHours.toStringAsFixed(1)),
  );
  final creditCtrl = TextEditingController(
    text: existingReport?.creditHours?.toString() ?? '',
  );
  final studiesCtrl = TextEditingController(
    text: existingReport?.studies?.toString() ?? '',
  );
  final remarksCtrl = TextEditingController(
    text: existingReport?.remarks ?? '',
  );
  String? pioneerMode = existingReport?.pioneer;
  if (pioneerMode == null && existingReport == null) {
    final targetPub = workspace.publishersById[selectedUserId];
    if (targetPub != null && targetPub.isSpecialPioneer) {
      pioneerMode = 'Special';
    } else if (targetPub != null && targetPub.isRegularPioneer) {
      pioneerMode = 'Regular';
    } else if (targetPub != null && targetPub.isContinuousAuxPioneer) {
      pioneerMode = 'Auxiliary';
    }
  }

  try {
    final saved = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) => AlertDialog(
          title: Text(
            existingReport == null
                ? 'Lançar Relatório de Campo (S-21)'
                : 'Editar Relatório (${month.toString().padLeft(2, '0')}/$year)',
          ),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (pubs.isNotEmpty)
                    DropdownButtonFormField<int>(
                      initialValue: pubs.any((p) => p.id == selectedUserId)
                          ? selectedUserId
                          : pubs.first.id,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Publicador',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        for (final p in pubs)
                          DropdownMenuItem(
                            value: p.id,
                            child: Text(
                              p.fullName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: existingReport != null
                          ? null
                          : (v) {
                              if (v != null) {
                                setDState(() {
                                  selectedUserId = v;
                                  final nextPub = workspace.publishersById[v];
                                  if (nextPub != null &&
                                      nextPub.isSpecialPioneer) {
                                    pioneerMode = 'Special';
                                  } else if (nextPub != null &&
                                      nextPub.isRegularPioneer) {
                                    pioneerMode = 'Regular';
                                  } else if (nextPub != null &&
                                      nextPub.isContinuousAuxPioneer) {
                                    pioneerMode = 'Auxiliary';
                                  } else {
                                    pioneerMode = null;
                                  }
                                });
                              }
                            },
                    ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: month,
                          decoration: const InputDecoration(
                            labelText: 'Mês',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (var m = 1; m <= 12; m++)
                              DropdownMenuItem(
                                value: m,
                                child: Text(m.toString().padLeft(2, '0')),
                              ),
                          ],
                          onChanged: existingReport != null
                              ? null
                              : (v) {
                                  if (v != null) setDState(() => month = v);
                                },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: year,
                          decoration: const InputDecoration(
                            labelText: 'Ano',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (var y = now.year - 3; y <= now.year + 1; y++)
                              DropdownMenuItem(value: y, child: Text('$y')),
                          ],
                          onChanged: existingReport != null
                              ? null
                              : (v) {
                                  if (v != null) setDState(() => year = v);
                                },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: hoursCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Horas',
                            hintText: 'Ex: 50 ou 12.5',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: studiesCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Estudos Bíblicos',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: creditCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Crédito / Abono (h)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String?>(
                          initialValue: pioneerMode,
                          decoration: const InputDecoration(
                            labelText: 'Modalidade',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: null,
                              child: Text('Publicador'),
                            ),
                            DropdownMenuItem(
                              value: 'Auxiliary',
                              child: Text('P. Auxiliar'),
                            ),
                            DropdownMenuItem(
                              value: 'Regular',
                              child: Text('P. Regular'),
                            ),
                            DropdownMenuItem(
                              value: 'Special',
                              child: Text('P. Especial'),
                            ),
                          ],
                          onChanged: (v) => setDState(() => pioneerMode = v),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: remarksCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Observações (opcional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Salvar S-21'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return false;
    final parsedHours =
        double.tryParse(hoursCtrl.text.trim().replaceAll(',', '.')) ?? 0.0;
    final parsedMinutes = (parsedHours * 60).round().clamp(0, 99999);
    final parsedCredit = double.tryParse(
      creditCtrl.text.trim().replaceAll(',', '.'),
    );
    final parsedStudies = int.tryParse(studiesCtrl.text.trim());
    final nextReport =
        (existingReport ??
                HourglassReport(
                  id: 0,
                  userId: selectedUserId,
                  month: month,
                  year: year,
                ))
            .copyWith(
              userId: selectedUserId,
              month: month,
              year: year,
              minutes: parsedMinutes,
              creditHours: parsedCredit,
              clearCreditHours: parsedCredit == null || parsedCredit <= 0,
              studies: parsedStudies,
              clearStudies: parsedStudies == null,
              pioneer: pioneerMode,
              clearPioneer: pioneerMode == null,
              remarks: remarksCtrl.text.trim().isEmpty
                  ? null
                  : remarksCtrl.text.trim(),
            );
    await ref.read(hourglassRepositoryProvider).upsertReport(nextReport);
    return true;
  } catch (e, st) {
    AppLogger.warning('Falha ao salvar relatório S-21 Hourglass', e, st);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erro ao salvar relatório: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
    return false;
  } finally {
    hoursCtrl.dispose();
    creditCtrl.dispose();
    studiesCtrl.dispose();
    remarksCtrl.dispose();
  }
}

class _WeeklyChannelCtrls {
  final List<TextEditingController> ctrls = [
    for (var i = 0; i < 5; i++) TextEditingController(),
  ];
  bool edited = false;
  int? legacyScalar;

  void load(List<int?> weeks, int? scalarFallback) {
    for (var i = 0; i < 5; i++) {
      final v = (i < weeks.length) ? weeks[i] : null;
      ctrls[i].text = v != null ? v.toString() : '';
    }
    legacyScalar = scalarFallback;
    edited = false;
  }

  List<int?> parsedNonNeg() => [
    for (final c in ctrls)
      () {
        final v = int.tryParse(c.text.trim());
        return (v != null && v >= 0) ? v : null;
      }(),
  ];

  List<int?> parsedPos() => [
    for (final c in ctrls)
      () {
        final v = int.tryParse(c.text.trim());
        return (v != null && v > 0) ? v : null;
      }(),
  ];

  int? effectiveFallback() => edited ? null : legacyScalar;

  String liveAvgText({bool allowZero = true}) {
    final vals = (allowZero ? parsedNonNeg() : parsedPos())
        .whereType<int>()
        .toList();
    if (vals.isNotEmpty) {
      final avg = vals.fold<int>(0, (s, v) => s + v) / vals.length;
      final fmt = (avg - avg.roundToDouble()).abs() < 0.05
          ? avg.round().toString()
          : avg.toStringAsFixed(1);
      return 'Média: $fmt (${vals.length}r)';
    }
    if (!edited && legacyScalar != null) {
      return 'Salvo: $legacyScalar';
    }
    return 'Sem reg.';
  }

  void dispose() {
    for (final c in ctrls) {
      c.dispose();
    }
  }
}

/// Modal compartilhado para lançar ou editar a assistência semanal (S1..S5) do S-88
/// e dos canais Nativos (Ticunas), Zoom e WhatsApp — mantendo os totais S-88 intactos.
Future<bool> showHourglassEditAttendanceDialog(
  BuildContext context,
  WidgetRef ref, {
  HourglassAttendanceRow? existingRow,
  HourglassWorkspace? workspace,
  String initialChannelTab = 's88',
}) async {
  try {
    final nextRow = await showDialog<HourglassAttendanceRow>(
      context: context,
      builder: (_) => _HourglassAttendanceEditDialog(
        existingRow: existingRow,
        workspace: workspace,
        initialChannelTab: initialChannelTab,
      ),
    );
    if (nextRow == null) return false;
    await ref.read(hourglassRepositoryProvider).upsertAttendanceMonth(nextRow);
    return true;
  } catch (e, st) {
    AppLogger.warning('Falha ao salvar assistência semanal Hourglass', e, st);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erro ao salvar assistência: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
    return false;
  }
}

class _HourglassAttendanceEditDialog extends StatefulWidget {
  final HourglassAttendanceRow? existingRow;
  final HourglassWorkspace? workspace;
  final String initialChannelTab;

  const _HourglassAttendanceEditDialog({
    this.existingRow,
    this.workspace,
    this.initialChannelTab = 's88',
  });

  @override
  State<_HourglassAttendanceEditDialog> createState() =>
      _HourglassAttendanceEditDialogState();
}

class _HourglassAttendanceEditDialogState
    extends State<_HourglassAttendanceEditDialog> {
  late final Map<String, HourglassAttendanceRow> _rowsByMonth;
  late final List<String> _selectableMonths;
  late final TextEditingController _monthCtrl;
  final _s88Mw = _WeeklyChannelCtrls();
  final _s88We = _WeeklyChannelCtrls();
  final _natMw = _WeeklyChannelCtrls();
  final _natWe = _WeeklyChannelCtrls();
  final _hallMwTot = _WeeklyChannelCtrls();
  final _hallMwNat = _WeeklyChannelCtrls();
  final _hallWeTot = _WeeklyChannelCtrls();
  final _hallWeNat = _WeeklyChannelCtrls();
  final _zoomMwTot = _WeeklyChannelCtrls();
  final _zoomMwNat = _WeeklyChannelCtrls();
  final _zoomWeTot = _WeeklyChannelCtrls();
  final _zoomWeNat = _WeeklyChannelCtrls();
  final _waMwTot = _WeeklyChannelCtrls();
  final _waMwNat = _WeeklyChannelCtrls();
  final _waWeTot = _WeeklyChannelCtrls();
  final _waWeNat = _WeeklyChannelCtrls();
  late String _activeTab;
  String? _monthError;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final currentMonthKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final ws = widget.workspace;
    final ex = widget.existingRow;
    _rowsByMonth = <String, HourglassAttendanceRow>{
      if (ws != null)
        for (final a in ws.primaryAttendanceRows)
          if (a.month.isNotEmpty) a.month: a,
      if (ex != null && ex.month.isNotEmpty) ex.month: ex,
    };
    _selectableMonths = <String>{
      currentMonthKey,
      if (ws != null) ...ws.availableMonthKeys,
      ..._rowsByMonth.keys,
    }.toList()..sort((a, b) => b.compareTo(a));

    final defaultMonth = ex?.month ?? currentMonthKey;
    _monthCtrl = TextEditingController(text: defaultMonth);
    _activeTab =
        const {
          's88',
          'nativos',
          'salao',
          'zoom',
          'whatsapp',
        }.contains(widget.initialChannelTab)
        ? widget.initialChannelTab
        : 's88';
    _loadMonth(defaultMonth);
  }

  void _loadMonth(String monthKey) {
    final ex = widget.existingRow;
    final row = _rowsByMonth[monthKey] ?? (ex?.month == monthKey ? ex : null);
    final ch = row?.channels ?? const HourglassAttendanceChannels();
    _s88Mw.load(
      row?.mwWeeks ?? const [null, null, null, null, null],
      row != null && row.mwAvg > 0 ? row.mwAvg.round() : null,
    );
    _s88We.load(
      row?.weWeeks ?? const [null, null, null, null, null],
      row != null && row.weAvg > 0 ? row.weAvg.round() : null,
    );
    _natMw.load(ch.mwNativosWeeks, ch.mwNativos);
    _natWe.load(ch.weNativosWeeks, ch.weNativos);
    _hallMwTot.load(ch.mwHallTotalWeeks, ch.mwHallTotal);
    _hallMwNat.load(ch.mwHallNativosWeeks, ch.mwHallNativos);
    _hallWeTot.load(ch.weHallTotalWeeks, ch.weHallTotal);
    _hallWeNat.load(ch.weHallNativosWeeks, ch.weHallNativos);
    _zoomMwTot.load(ch.mwZoomTotalWeeks, ch.mwZoomTotal);
    _zoomMwNat.load(ch.mwZoomNativosWeeks, ch.mwZoomNativos);
    _zoomWeTot.load(ch.weZoomTotalWeeks, ch.weZoomTotal);
    _zoomWeNat.load(ch.weZoomNativosWeeks, ch.weZoomNativos);
    _waMwTot.load(ch.mwWhatsappTotalWeeks, ch.mwWhatsappTotal);
    _waMwNat.load(ch.mwWhatsappNativosWeeks, ch.mwWhatsappNativos);
    _waWeTot.load(ch.weWhatsappTotalWeeks, ch.weWhatsappTotal);
    _waWeNat.load(ch.weWhatsappNativosWeeks, ch.weWhatsappNativos);
    _monthError = null;
  }

  @override
  void dispose() {
    _monthCtrl.dispose();
    _s88Mw.dispose();
    _s88We.dispose();
    _natMw.dispose();
    _natWe.dispose();
    _hallMwTot.dispose();
    _hallMwNat.dispose();
    _hallWeTot.dispose();
    _hallWeNat.dispose();
    _zoomMwTot.dispose();
    _zoomMwNat.dispose();
    _zoomWeTot.dispose();
    _zoomWeNat.dispose();
    _waMwTot.dispose();
    _waMwNat.dispose();
    _waWeTot.dispose();
    _waWeNat.dispose();
    super.dispose();
  }

  Widget _buildWeeklyRow({
    required String title,
    required _WeeklyChannelCtrls ctrls,
    bool allowZero = true,
    Color? badgeColor,
  }) {
    final effectiveColor = badgeColor ?? Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12.5,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: effectiveColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                ctrls.liveAvgText(allowZero: allowZero),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: effectiveColor,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var i = 0; i < 5; i++) ...[
              Expanded(
                child: TextField(
                  controller: ctrls.ctrls[i],
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13),
                  onChanged: (_) => setState(() => ctrls.edited = true),
                  decoration: InputDecoration(
                    labelText: 'S${i + 1}',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 8,
                    ),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              if (i < 4) const SizedBox(width: 5),
            ],
          ],
        ),
      ],
    );
  }

  List<Widget> _buildRemoteSection({
    required String channelLabel,
    required Color primaryColor,
    required _WeeklyChannelCtrls mwTot,
    required _WeeklyChannelCtrls mwNat,
    required _WeeklyChannelCtrls weTot,
    required _WeeklyChannelCtrls weNat,
    String attendanceVerb = 'conectado',
  }) {
    return [
      Text(
        'Registre a cada reunião (S1..S5) o Total $attendanceVerb no $channelLabel e Apenas Nativos no $channelLabel (campo vazio = não lançado; 0 = zero presentes).',
        style: const TextStyle(fontSize: 12, color: Colors.grey),
      ),
      const SizedBox(height: 10),
      _buildWeeklyRow(
        title: 'Meio de Semana · Total no $channelLabel (S1..S5)',
        ctrls: mwTot,
        badgeColor: primaryColor,
      ),
      const SizedBox(height: 8),
      _buildWeeklyRow(
        title: 'Meio de Semana · Apenas Nativos no $channelLabel',
        ctrls: mwNat,
        badgeColor: const Color(0xFF0D9488),
      ),
      const Divider(height: 20),
      _buildWeeklyRow(
        title: 'Fim de Semana · Total no $channelLabel (S1..S5)',
        ctrls: weTot,
        badgeColor: primaryColor,
      ),
      const SizedBox(height: 8),
      _buildWeeklyRow(
        title: 'Fim de Semana · Apenas Nativos no $channelLabel',
        ctrls: weNat,
        badgeColor: const Color(0xFF0D9488),
      ),
    ];
  }

  void _submit() {
    final monthStr = _monthCtrl.text.trim();
    if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(monthStr)) {
      setState(() => _monthError = 'Use AAAA-MM (ex: 2026-12)');
      return;
    }

    final nextChannels = HourglassAttendanceChannels.fromWeekly(
      mwNativosWeeks: _natMw.parsedNonNeg(),
      weNativosWeeks: _natWe.parsedNonNeg(),
      mwHallTotalWeeks: _hallMwTot.parsedNonNeg(),
      weHallTotalWeeks: _hallWeTot.parsedNonNeg(),
      mwHallNativosWeeks: _hallMwNat.parsedNonNeg(),
      weHallNativosWeeks: _hallWeNat.parsedNonNeg(),
      mwZoomTotalWeeks: _zoomMwTot.parsedNonNeg(),
      weZoomTotalWeeks: _zoomWeTot.parsedNonNeg(),
      mwZoomNativosWeeks: _zoomMwNat.parsedNonNeg(),
      weZoomNativosWeeks: _zoomWeNat.parsedNonNeg(),
      mwWhatsappTotalWeeks: _waMwTot.parsedNonNeg(),
      weWhatsappTotalWeeks: _waWeTot.parsedNonNeg(),
      mwWhatsappNativosWeeks: _waMwNat.parsedNonNeg(),
      weWhatsappNativosWeeks: _waWeNat.parsedNonNeg(),
      mwNativosFallback: _natMw.effectiveFallback(),
      weNativosFallback: _natWe.effectiveFallback(),
      mwHallTotalFallback: _hallMwTot.effectiveFallback(),
      weHallTotalFallback: _hallWeTot.effectiveFallback(),
      mwHallNativosFallback: _hallMwNat.effectiveFallback(),
      weHallNativosFallback: _hallWeNat.effectiveFallback(),
      mwZoomTotalFallback: _zoomMwTot.effectiveFallback(),
      weZoomTotalFallback: _zoomWeTot.effectiveFallback(),
      mwZoomNativosFallback: _zoomMwNat.effectiveFallback(),
      weZoomNativosFallback: _zoomWeNat.effectiveFallback(),
      mwWhatsappTotalFallback: _waMwTot.effectiveFallback(),
      weWhatsappTotalFallback: _waWeTot.effectiveFallback(),
      mwWhatsappNativosFallback: _waMwNat.effectiveFallback(),
      weWhatsappNativosFallback: _waWeNat.effectiveFallback(),
    );

    final s88Edited = _s88Mw.edited || _s88We.edited;
    final ex = widget.existingRow;
    final baseRow =
        _rowsByMonth[monthStr] ?? (ex?.month == monthStr ? ex : null);
    final nextRow = (!s88Edited && baseRow != null)
        ? baseRow.copyWithChannels(nextChannels)
        : HourglassAttendanceRow.fromWeeklyCounts(
            month: monthStr,
            attendanceGroupId: baseRow?.attendanceGroupId ?? 0,
            midweekWeeks: _s88Mw.parsedPos(),
            weekendWeeks: _s88We.parsedPos(),
            channels: nextChannels,
            raw: baseRow?.raw ?? const {},
          );
    Navigator.pop(context, nextRow);
  }

  @override
  Widget build(BuildContext context) {
    final currentText = _monthCtrl.text.trim();
    final dropdownMonth = _selectableMonths.contains(currentText)
        ? currentText
        : null;
    final existingForCur = _rowsByMonth[currentText];

    return AlertDialog(
      title: Text(
        widget.existingRow == null
            ? 'Registrar / Detalhar Assistência Mensal'
            : 'Editar Assistência · ${widget.existingRow!.month}',
      ),
      content: SizedBox(
        width: 510,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (widget.existingRow == null &&
                      _selectableMonths.isNotEmpty)
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: dropdownMonth,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Mês (Atuais e Anteriores)',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final m in _selectableMonths)
                            DropdownMenuItem(value: m, child: Text(m)),
                        ],
                        onChanged: (v) {
                          if (v == null) return;
                          setState(() {
                            _monthCtrl.text = v;
                            _loadMonth(v);
                          });
                        },
                      ),
                    ),
                  if (widget.existingRow == null &&
                      _selectableMonths.isNotEmpty)
                    const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _monthCtrl,
                      readOnly: widget.existingRow != null,
                      decoration: InputDecoration(
                        labelText: 'Mês (AAAA-MM)',
                        hintText: 'Ex: 2026-08',
                        errorText: _monthError,
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (v) {
                        final t = v.trim();
                        if (_rowsByMonth.containsKey(t)) {
                          setState(() => _loadMonth(t));
                        } else if (_monthError != null) {
                          setState(() => _monthError = null);
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 's88', label: Text('Total S-88')),
                    ButtonSegment(value: 'nativos', label: Text('Nativos')),
                    ButtonSegment(value: 'salao', label: Text('Salão')),
                    ButtonSegment(value: 'zoom', label: Text('Zoom')),
                    ButtonSegment(value: 'whatsapp', label: Text('WhatsApp')),
                  ],
                  selected: {_activeTab},
                  onSelectionChanged: (s) =>
                      setState(() => _activeTab = s.first),
                ),
              ),
              const SizedBox(height: 12),
              if (_activeTab == 's88') ...[
                if (existingForCur != null &&
                    !existingForCur.hasWeeklyBreakdown &&
                    (existingForCur.mwAvg > 0 || existingForCur.weAvg > 0))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Totais S-88 salvos neste mês: Meio ${existingForCur.mwAvg.round()} · Fim ${existingForCur.weAvg.round()}. Preencha S1..S5 apenas se desejar recalcular.',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ),
                _buildWeeklyRow(
                  title: 'Reunião de Meio de Semana (S1..S5)',
                  ctrls: _s88Mw,
                  allowZero: false,
                ),
                const SizedBox(height: 12),
                _buildWeeklyRow(
                  title: 'Reunião de Fim de Semana (S1..S5)',
                  ctrls: _s88We,
                  allowZero: false,
                  badgeColor: const Color(0xFF0D9488),
                ),
              ] else if (_activeTab == 'nativos') ...[
                const Text(
                  'Registre por semana (S1..S5) apenas os Nativos (Ticunas) presentes — compõe as médias/% do relatório SC sem alterar os totais S-88.',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 10),
                _buildWeeklyRow(
                  title: 'Nativos · Meio de Semana (S1..S5)',
                  ctrls: _natMw,
                  badgeColor: const Color(0xFF0F766E),
                ),
                const SizedBox(height: 12),
                _buildWeeklyRow(
                  title: 'Nativos · Fim de Semana (S1..S5)',
                  ctrls: _natWe,
                  badgeColor: const Color(0xFF0F766E),
                ),
              ] else if (_activeTab == 'salao')
                ..._buildRemoteSection(
                  channelLabel: 'Salão',
                  primaryColor: const Color(0xFFB45309),
                  mwTot: _hallMwTot,
                  mwNat: _hallMwNat,
                  weTot: _hallWeTot,
                  weNat: _hallWeNat,
                  attendanceVerb: 'presente',
                )
              else if (_activeTab == 'zoom')
                ..._buildRemoteSection(
                  channelLabel: 'Zoom',
                  primaryColor: const Color(0xFF2563EB),
                  mwTot: _zoomMwTot,
                  mwNat: _zoomMwNat,
                  weTot: _zoomWeTot,
                  weNat: _zoomWeNat,
                )
              else
                ..._buildRemoteSection(
                  channelLabel: 'WhatsApp',
                  primaryColor: const Color(0xFF16A34A),
                  mwTot: _waMwTot,
                  mwNat: _waMwNat,
                  weTot: _waWeTot,
                  weNat: _waWeNat,
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Salvar Assistência'),
        ),
      ],
    );
  }
}

/// Seleção de período (meses ou datas exatas) para o Relatório Visita do Superintendente (SC).
class HourglassScVisitSelection {
  final int monthsWindow;
  final String? startMonthKey;
  final String? endMonthKey;
  final DateTime? startDate;
  final DateTime? endDate;

  const HourglassScVisitSelection({
    required this.monthsWindow,
    this.startMonthKey,
    this.endMonthKey,
    this.startDate,
    this.endDate,
  });
}

/// Modal compartilhado para escolher entre datas/meses ao gerar ou filtrar o Relatório da Visita SC.
Future<HourglassScVisitSelection?> showHourglassScVisitPeriodDialog(
  BuildContext context, {
  required HourglassWorkspace workspace,
  int initialMonthsWindow = 6,
  String? initialStartMonthKey,
  String? initialEndMonthKey,
  DateTime? initialStartDate,
  DateTime? initialEndDate,
  String confirmLabel = 'Aplicar e Gerar PDF',
}) {
  final availMonths = workspace.availableMonthKeys;
  var monthsWindow = initialMonthsWindow;
  String? startMonth =
      (initialStartMonthKey != null &&
          availMonths.contains(initialStartMonthKey))
      ? initialStartMonthKey
      : (availMonths.isNotEmpty
            ? availMonths[(availMonths.length - initialMonthsWindow).clamp(
                0,
                availMonths.length - 1,
              )]
            : null);
  String? endMonth =
      (initialEndMonthKey != null && availMonths.contains(initialEndMonthKey))
      ? initialEndMonthKey
      : (availMonths.isNotEmpty ? availMonths.last : null);
  DateTime? startDate = initialStartDate;
  DateTime? endDate = initialEndDate;
  var usingCustom =
      initialStartMonthKey != null ||
      initialEndMonthKey != null ||
      initialStartDate != null ||
      initialEndDate != null;

  String fmtYm(String ym) {
    final parts = ym.split('-');
    return parts.length == 2 ? '${parts[1]}/${parts[0]}' : ym;
  }

  String fmtDmy(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  String ymFromDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}';

  return showDialog<HourglassScVisitSelection>(
    context: context,
    builder: (dCtx) => StatefulBuilder(
      builder: (dCtx, setDState) {
        final preview = workspace.buildCircuitOverseerSummary(
          monthsWindow: monthsWindow,
          startMonthKey: usingCustom ? startMonth : null,
          endMonthKey: usingCustom ? endMonth : null,
          startDate: usingCustom ? startDate : null,
          endDate: usingCustom ? endDate : null,
        );

        Future<void> pickCalDate({required bool isStart}) async {
          final fallbackBase = DateTime.now();
          final current = isStart
              ? (startDate ??
                    (startMonth != null
                        ? DateTime.tryParse('$startMonth-01')
                        : null) ??
                    DateTime(fallbackBase.year, fallbackBase.month - 5, 1))
              : (endDate ??
                    (endMonth != null
                        ? DateTime.tryParse('$endMonth-28')
                        : null) ??
                    fallbackBase);
          final picked = await showDatePicker(
            context: dCtx,
            initialDate: current,
            firstDate: DateTime(2015, 1, 1),
            lastDate: DateTime(2040, 12, 31),
          );
          if (picked == null) return;
          setDState(() {
            usingCustom = true;
            final ym = ymFromDate(picked);
            if (isStart) {
              startDate = picked;
              startMonth = availMonths.contains(ym) ? ym : startMonth ?? ym;
              if (endDate != null && startDate!.isAfter(endDate!)) {
                endDate = startDate;
                endMonth = startMonth;
              }
            } else {
              endDate = picked;
              endMonth = availMonths.contains(ym) ? ym : endMonth ?? ym;
              if (startDate != null && endDate!.isBefore(startDate!)) {
                startDate = endDate;
                startMonth = endMonth;
              }
            }
          });
        }

        return AlertDialog(
          title: const Text('Período do Relatório · Visita SC'),
          content: SizedBox(
            width: 470,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Escolha um atalho ou selecione manualmente o mês/data inicial e final (S-1, S-88 e S-13):',
                    style: TextStyle(fontSize: 12.5, color: Colors.grey),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('Últimos 6 meses'),
                        selected: !usingCustom && monthsWindow == 6,
                        onSelected: (_) => setDState(() {
                          usingCustom = false;
                          monthsWindow = 6;
                          startDate = null;
                          endDate = null;
                        }),
                      ),
                      ChoiceChip(
                        label: const Text('Últimos 12 meses'),
                        selected: !usingCustom && monthsWindow == 12,
                        onSelected: (_) => setDState(() {
                          usingCustom = false;
                          monthsWindow = 12;
                          startDate = null;
                          endDate = null;
                        }),
                      ),
                      if (availMonths.isNotEmpty)
                        ActionChip(
                          avatar: const Icon(Icons.calendar_today, size: 15),
                          label: const Text('Ano de Serviço Atual'),
                          onPressed: () {
                            final now = DateTime.now();
                            final syStartYear = now.month >= 9
                                ? now.year
                                : now.year - 1;
                            final syStart = '$syStartYear-09';
                            setDState(() {
                              usingCustom = true;
                              startMonth = availMonths.firstWhere(
                                (m) => m.compareTo(syStart) >= 0,
                                orElse: () => availMonths.first,
                              );
                              endMonth = availMonths.last;
                              startDate = DateTime(syStartYear, 9, 1);
                              endDate = DateTime(now.year, now.month, now.day);
                            });
                          },
                        ),
                    ],
                  ),
                  if (availMonths.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Text(
                      'Por Mês (S-1 / Assistência / S-13):',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: startMonth,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Mês Inicial (De)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            items: [
                              for (final m in availMonths)
                                DropdownMenuItem(
                                  value: m,
                                  child: Text(fmtYm(m)),
                                ),
                            ],
                            onChanged: (v) {
                              if (v == null) return;
                              setDState(() {
                                usingCustom = true;
                                startMonth = v;
                                final p = v.split('-');
                                if (p.length == 2) {
                                  startDate = DateTime(
                                    int.parse(p[0]),
                                    int.parse(p[1]),
                                    1,
                                  );
                                }
                                if (endMonth != null &&
                                    v.compareTo(endMonth!) > 0) {
                                  endMonth = v;
                                }
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: endMonth,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Mês Final (Até)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            items: [
                              for (final m in availMonths)
                                DropdownMenuItem(
                                  value: m,
                                  child: Text(fmtYm(m)),
                                ),
                            ],
                            onChanged: (v) {
                              if (v == null) return;
                              setDState(() {
                                usingCustom = true;
                                endMonth = v;
                                final p = v.split('-');
                                if (p.length == 2) {
                                  endDate = DateTime(
                                    int.parse(p[0]),
                                    int.parse(p[1]) + 1,
                                    0,
                                  );
                                }
                                if (startMonth != null &&
                                    v.compareTo(startMonth!) < 0) {
                                  startMonth = v;
                                }
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  const Text(
                    'Datas Exatas no Calendário (opcional — refina também S-13):',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 12.5,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.event_outlined, size: 17),
                          label: Text(
                            startDate != null
                                ? 'Início: ${fmtDmy(startDate!)}'
                                : 'Data Inicial',
                          ),
                          onPressed: () => pickCalDate(isStart: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(
                            Icons.event_available_outlined,
                            size: 17,
                          ),
                          label: Text(
                            endDate != null
                                ? 'Fim: ${fmtDmy(endDate!)}'
                                : 'Data Final',
                          ),
                          onPressed: () => pickCalDate(isStart: false),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(dCtx).colorScheme.primaryContainer
                          .withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Resumo: ${preview.periodLabel} · ${preview.recentTotals.length} mês(es) S-1 · ${preview.recentAttendance.length} mês(es) S-88 · ${preview.unworkedTerritoriesInPeriodCount}/${preview.territoryStats.activeCards} cartões S-13 sem trabalho.',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
              label: Text(confirmLabel),
              onPressed: () => Navigator.pop(
                dCtx,
                HourglassScVisitSelection(
                  monthsWindow: monthsWindow,
                  startMonthKey: usingCustom ? startMonth : null,
                  endMonthKey: usingCustom ? endMonth : null,
                  startDate: usingCustom ? startDate : null,
                  endDate: usingCustom ? endDate : null,
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
