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

/// Modal compartilhado para lançar ou editar a assistência semanal S-88 e detalhamentos
/// (Nativos/Ticunas, Zoom e WhatsApp), inclusive em meses anteriores.
Future<bool> showHourglassEditAttendanceDialog(
  BuildContext context,
  WidgetRef ref, {
  HourglassAttendanceRow? existingRow,
  HourglassWorkspace? workspace,
  String initialChannelTab = 's88',
}) async {
  final now = DateTime.now();
  final currentMonthKey = '${now.year}-${now.month.toString().padLeft(2, '0')}';
  final rowsByMonth = <String, HourglassAttendanceRow>{
    if (workspace != null)
      for (final a in workspace.primaryAttendanceRows)
        if (a.month.isNotEmpty) a.month: a,
    if (existingRow != null && existingRow.month.isNotEmpty)
      existingRow.month: existingRow,
  };
  final selectableMonths = <String>{
    currentMonthKey,
    if (workspace != null) ...workspace.availableMonthKeys,
    ...rowsByMonth.keys,
  }.toList()..sort((a, b) => b.compareTo(a));

  final defaultMonth = existingRow?.month ?? currentMonthKey;
  final initialResolved = rowsByMonth[defaultMonth] ?? existingRow;
  final initialChannels =
      initialResolved?.channels ?? const HourglassAttendanceChannels();

  final monthCtrl = TextEditingController(text: defaultMonth);
  final mwCtrls = [
    for (var i = 0; i < 5; i++)
      TextEditingController(
        text: initialResolved != null && initialResolved.mwWeeks[i] != null
            ? initialResolved.mwWeeks[i].toString()
            : '',
      ),
  ];
  final weCtrls = [
    for (var i = 0; i < 5; i++)
      TextEditingController(
        text: initialResolved != null && initialResolved.weWeeks[i] != null
            ? initialResolved.weWeeks[i].toString()
            : '',
      ),
  ];
  final mwNatCtrl = TextEditingController(
    text: initialChannels.mwNativos?.toString() ?? '',
  );
  final weNatCtrl = TextEditingController(
    text: initialChannels.weNativos?.toString() ?? '',
  );
  final mwZoomTotalCtrl = TextEditingController(
    text: initialChannels.mwZoomTotal?.toString() ?? '',
  );
  final weZoomTotalCtrl = TextEditingController(
    text: initialChannels.weZoomTotal?.toString() ?? '',
  );
  final mwZoomNatCtrl = TextEditingController(
    text: initialChannels.mwZoomNativos?.toString() ?? '',
  );
  final weZoomNatCtrl = TextEditingController(
    text: initialChannels.weZoomNativos?.toString() ?? '',
  );
  final mwWaTotalCtrl = TextEditingController(
    text: initialChannels.mwWhatsappTotal?.toString() ?? '',
  );
  final weWaTotalCtrl = TextEditingController(
    text: initialChannels.weWhatsappTotal?.toString() ?? '',
  );
  final mwWaNatCtrl = TextEditingController(
    text: initialChannels.mwWhatsappNativos?.toString() ?? '',
  );
  final weWaNatCtrl = TextEditingController(
    text: initialChannels.weWhatsappNativos?.toString() ?? '',
  );

  var activeTab =
      const {'s88', 'nativos', 'zoom', 'whatsapp'}.contains(initialChannelTab)
      ? initialChannelTab
      : 's88';
  var weeklyEdited = false;

  void loadMonthIntoControllers(String monthKey) {
    final row = rowsByMonth[monthKey];
    final ch = row?.channels ?? const HourglassAttendanceChannels();
    for (var i = 0; i < 5; i++) {
      mwCtrls[i].text = (row != null && row.mwWeeks[i] != null)
          ? row.mwWeeks[i].toString()
          : '';
      weCtrls[i].text = (row != null && row.weWeeks[i] != null)
          ? row.weWeeks[i].toString()
          : '';
    }
    mwNatCtrl.text = ch.mwNativos?.toString() ?? '';
    weNatCtrl.text = ch.weNativos?.toString() ?? '';
    mwZoomTotalCtrl.text = ch.mwZoomTotal?.toString() ?? '';
    weZoomTotalCtrl.text = ch.weZoomTotal?.toString() ?? '';
    mwZoomNatCtrl.text = ch.mwZoomNativos?.toString() ?? '';
    weZoomNatCtrl.text = ch.weZoomNativos?.toString() ?? '';
    mwWaTotalCtrl.text = ch.mwWhatsappTotal?.toString() ?? '';
    weWaTotalCtrl.text = ch.weWhatsappTotal?.toString() ?? '';
    mwWaNatCtrl.text = ch.mwWhatsappNativos?.toString() ?? '';
    weWaNatCtrl.text = ch.weWhatsappNativos?.toString() ?? '';
    weeklyEdited = false;
  }

  Widget twoNumRow(
    String leftLabel,
    TextEditingController leftCtrl,
    String rightLabel,
    TextEditingController rightCtrl,
  ) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: leftCtrl,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: leftLabel,
              isDense: true,
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: rightCtrl,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: rightLabel,
              isDense: true,
              border: const OutlineInputBorder(),
            ),
          ),
        ),
      ],
    );
  }

  try {
    final saved = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) {
          final currentText = monthCtrl.text.trim();
          final dropdownMonth = selectableMonths.contains(currentText)
              ? currentText
              : null;
          final existingForCur = rowsByMonth[currentText];

          return AlertDialog(
            title: Text(
              existingRow == null
                  ? 'Registrar / Detalhar Assistência Mensal'
                  : 'Editar Assistência · ${existingRow.month}',
            ),
            content: SizedBox(
              width: 470,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (existingRow == null && selectableMonths.isNotEmpty)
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
                                for (final m in selectableMonths)
                                  DropdownMenuItem(value: m, child: Text(m)),
                              ],
                              onChanged: (v) {
                                if (v == null) return;
                                setDState(() {
                                  monthCtrl.text = v;
                                  loadMonthIntoControllers(v);
                                });
                              },
                            ),
                          ),
                        if (existingRow == null && selectableMonths.isNotEmpty)
                          const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: monthCtrl,
                            readOnly: existingRow != null,
                            decoration: const InputDecoration(
                              labelText: 'Mês (AAAA-MM)',
                              hintText: 'Ex: 2026-08',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (v) {
                              final t = v.trim();
                              if (rowsByMonth.containsKey(t)) {
                                setDState(() => loadMonthIntoControllers(t));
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
                          ButtonSegment(
                            value: 's88',
                            label: Text('Total S-88'),
                          ),
                          ButtonSegment(
                            value: 'nativos',
                            label: Text('Nativos'),
                          ),
                          ButtonSegment(value: 'zoom', label: Text('Zoom')),
                          ButtonSegment(
                            value: 'whatsapp',
                            label: Text('WhatsApp'),
                          ),
                        ],
                        selected: {activeTab},
                        onSelectionChanged: (s) =>
                            setDState(() => activeTab = s.first),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (activeTab == 's88') ...[
                      if (existingForCur != null &&
                          !existingForCur.hasWeeklyBreakdown &&
                          (existingForCur.mwAvg > 0 ||
                              existingForCur.weAvg > 0))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            'Totais S-88 salvos neste mês: Meio ${existingForCur.mwAvg.round()} · Fim ${existingForCur.weAvg.round()}. Preencha as semanas abaixo apenas se desejar recalcular.',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.grey,
                            ),
                          ),
                        ),
                      const Text(
                        'Reunião de Meio de Semana (1ª a 5ª semana)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          for (var i = 0; i < 5; i++) ...[
                            Expanded(
                              child: TextField(
                                controller: mwCtrls[i],
                                keyboardType: TextInputType.number,
                                textAlign: TextAlign.center,
                                onChanged: (_) => weeklyEdited = true,
                                decoration: InputDecoration(
                                  labelText: 'S${i + 1}',
                                  isDense: true,
                                  border: const OutlineInputBorder(),
                                ),
                              ),
                            ),
                            if (i < 4) const SizedBox(width: 6),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Reunião de Fim de Semana (1ª a 5ª semana)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          for (var i = 0; i < 5; i++) ...[
                            Expanded(
                              child: TextField(
                                controller: weCtrls[i],
                                keyboardType: TextInputType.number,
                                textAlign: TextAlign.center,
                                onChanged: (_) => weeklyEdited = true,
                                decoration: InputDecoration(
                                  labelText: 'S${i + 1}',
                                  isDense: true,
                                  border: const OutlineInputBorder(),
                                ),
                              ),
                            ),
                            if (i < 4) const SizedBox(width: 6),
                          ],
                        ],
                      ),
                    ] else if (activeTab == 'nativos') ...[
                      const Text(
                        'Apenas Nativos (Ticunas) presentes — enviado ao relatório SC (sem alterar o S-88)',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      const SizedBox(height: 8),
                      twoNumRow(
                        'Meio de Semana (Nativos)',
                        mwNatCtrl,
                        'Fim de Semana (Nativos)',
                        weNatCtrl,
                      ),
                    ] else if (activeTab == 'zoom') ...[
                      const Text(
                        'Assistência via Zoom (Total e Apenas Nativos) — enviado ao relatório SC',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      const SizedBox(height: 8),
                      twoNumRow(
                        'Zoom Total (Meio)',
                        mwZoomTotalCtrl,
                        'Zoom Total (Fim)',
                        weZoomTotalCtrl,
                      ),
                      const SizedBox(height: 10),
                      twoNumRow(
                        'Zoom Nativos (Meio)',
                        mwZoomNatCtrl,
                        'Zoom Nativos (Fim)',
                        weZoomNatCtrl,
                      ),
                    ] else ...[
                      const Text(
                        'Assistência via WhatsApp (Total e Apenas Nativos) — enviado ao relatório SC',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      const SizedBox(height: 8),
                      twoNumRow(
                        'WhatsApp Total (Meio)',
                        mwWaTotalCtrl,
                        'WhatsApp Total (Fim)',
                        weWaTotalCtrl,
                      ),
                      const SizedBox(height: 10),
                      twoNumRow(
                        'WhatsApp Nativos (Meio)',
                        mwWaNatCtrl,
                        'WhatsApp Nativos (Fim)',
                        weWaNatCtrl,
                      ),
                    ],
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
                child: const Text('Salvar Assistência'),
              ),
            ],
          );
        },
      ),
    );
    if (saved != true) return false;
    final monthStr = monthCtrl.text.trim();
    if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(monthStr)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Formato de mês inválido. Use AAAA-MM (ex: 2026-12).',
            ),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
      return false;
    }

    int? parseNonNeg(TextEditingController c) {
      final v = int.tryParse(c.text.trim());
      if (v == null || v < 0) return null;
      return v;
    }

    final nextChannels = HourglassAttendanceChannels(
      mwNativos: parseNonNeg(mwNatCtrl),
      weNativos: parseNonNeg(weNatCtrl),
      mwZoomTotal: parseNonNeg(mwZoomTotalCtrl),
      weZoomTotal: parseNonNeg(weZoomTotalCtrl),
      mwZoomNativos: parseNonNeg(mwZoomNatCtrl),
      weZoomNativos: parseNonNeg(weZoomNatCtrl),
      mwWhatsappTotal: parseNonNeg(mwWaTotalCtrl),
      weWhatsappTotal: parseNonNeg(weWaTotalCtrl),
      mwWhatsappNativos: parseNonNeg(mwWaNatCtrl),
      weWhatsappNativos: parseNonNeg(weWaNatCtrl),
    );

    final baseRow =
        rowsByMonth[monthStr] ??
        (existingRow?.month == monthStr ? existingRow : null);
    final nextRow = (!weeklyEdited && baseRow != null)
        ? baseRow.copyWithChannels(nextChannels)
        : HourglassAttendanceRow.fromWeeklyCounts(
            month: monthStr,
            attendanceGroupId: baseRow?.attendanceGroupId ?? 0,
            midweekWeeks: [
              for (final c in mwCtrls) int.tryParse(c.text.trim()),
            ],
            weekendWeeks: [
              for (final c in weCtrls) int.tryParse(c.text.trim()),
            ],
            channels: nextChannels,
            raw: baseRow?.raw ?? const {},
          );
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
  } finally {
    monthCtrl.dispose();
    mwNatCtrl.dispose();
    weNatCtrl.dispose();
    mwZoomTotalCtrl.dispose();
    weZoomTotalCtrl.dispose();
    mwZoomNatCtrl.dispose();
    weZoomNatCtrl.dispose();
    mwWaTotalCtrl.dispose();
    weWaTotalCtrl.dispose();
    mwWaNatCtrl.dispose();
    weWaNatCtrl.dispose();
    for (final c in mwCtrls) {
      c.dispose();
    }
    for (final c in weCtrls) {
      c.dispose();
    }
  }
}
