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
    if (targetPub != null &&
        (targetPub.isRegularPioneer || targetPub.isSpecialPioneer)) {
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
                                setDState(() => selectedUserId = v);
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

/// Modal compartilhado para lançar ou editar a assistência semanal (Meio e Fim de Semana).
Future<bool> showHourglassEditAttendanceDialog(
  BuildContext context,
  WidgetRef ref, {
  HourglassAttendanceRow? existingRow,
}) async {
  final now = DateTime.now();
  final defaultMonth =
      existingRow?.month ??
      '${now.year}-${now.month.toString().padLeft(2, '0')}';
  final monthCtrl = TextEditingController(text: defaultMonth);
  final mwCtrls = [
    for (var i = 0; i < 5; i++)
      TextEditingController(
        text: existingRow != null && existingRow.mwWeeks[i] != null
            ? existingRow.mwWeeks[i].toString()
            : '',
      ),
  ];
  final weCtrls = [
    for (var i = 0; i < 5; i++)
      TextEditingController(
        text: existingRow != null && existingRow.weWeeks[i] != null
            ? existingRow.weWeeks[i].toString()
            : '',
      ),
  ];

  try {
    final saved = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text(
          existingRow == null
              ? 'Registrar Assistência Mensal'
              : 'Editar Assistência · ${existingRow.month}',
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: monthCtrl,
                  readOnly: existingRow != null,
                  decoration: const InputDecoration(
                    labelText: 'Mês (AAAA-MM)',
                    hintText: 'Ex: 2026-12',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Reunião de Meio de Semana (1ª a 5ª semana)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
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
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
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

    final nextRow = HourglassAttendanceRow.fromWeeklyCounts(
      month: monthStr,
      attendanceGroupId: existingRow?.attendanceGroupId ?? 0,
      midweekWeeks: [for (final c in mwCtrls) int.tryParse(c.text.trim())],
      weekendWeeks: [for (final c in weCtrls) int.tryParse(c.text.trim())],
      raw: existingRow?.raw ?? const {},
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
    for (final c in mwCtrls) {
      c.dispose();
    }
    for (final c in weCtrls) {
      c.dispose();
    }
  }
}
