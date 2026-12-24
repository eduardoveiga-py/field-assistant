import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

/// Resumo calculado ao vivo para uma reunião (Quinta ou Sábado) a partir das semanas S1..S5 por local.
class HourglassUnifiedMeetingSummary {
  final List<int?> s88WeeklyTotals;
  final List<int?> s88WeeklyNativos;
  final int sumTotal;
  final int? sumNativos;
  final int launchedCount;
  final double avgTotal;
  final double? avgNativos;
  final int hallSum;
  final int zoomSum;
  final int waSum;
  final int? hallNatSum;
  final int? zoomNatSum;
  final int? waNatSum;
  final int hallCount;
  final int zoomCount;
  final int waCount;

  const HourglassUnifiedMeetingSummary({
    required this.s88WeeklyTotals,
    required this.s88WeeklyNativos,
    required this.sumTotal,
    required this.sumNativos,
    required this.launchedCount,
    required this.avgTotal,
    required this.avgNativos,
    required this.hallSum,
    required this.zoomSum,
    required this.waSum,
    required this.hallNatSum,
    required this.zoomNatSum,
    required this.waNatSum,
    required this.hallCount,
    required this.zoomCount,
    required this.waCount,
  });
}

/// Lógica pura e testável da tela unificada de Assistência (`Salão + Zoom + WhatsApp -> Total S-88`).
class HourglassUnifiedAttendanceMath {
  HourglassUnifiedAttendanceMath._();

  static List<int?> _pad5(List<int?> src) => [
    for (var i = 0; i < 5; i++) (i < src.length) ? src[i] : null,
  ];

  /// Soma os três locais em uma semana. Retorna `null` apenas quando todos os 3 são `null`.
  static int? weekSum(int? hall, int? zoom, int? wa) {
    if (hall == null && zoom == null && wa == null) return null;
    return (hall ?? 0) + (zoom ?? 0) + (wa ?? 0);
  }

  /// Verifica se em alguma semana/local Nativos supera o Total do mesmo local.
  static String? findNativesExceedingTotalError({
    required String meetingLabel,
    required List<int?> hallTot,
    required List<int?> hallNat,
    required List<int?> zoomTot,
    required List<int?> zoomNat,
    required List<int?> waTot,
    required List<int?> waNat,
  }) {
    final checks = [
      ('Salão', hallTot, hallNat),
      ('Zoom', zoomTot, zoomNat),
      ('WhatsApp', waTot, waNat),
    ];
    for (var w = 0; w < 5; w++) {
      for (final (locName, totList, natList) in checks) {
        final tot = w < totList.length ? totList[w] : null;
        final nat = w < natList.length ? natList[w] : null;
        if (nat != null && nat > 0 && (tot == null || nat > tot)) {
          return '$meetingLabel · S${w + 1} ($locName): Nativos ($nat) não pode superar Total (${tot ?? 0}).';
        }
      }
    }
    return null;
  }

  /// Calcula soma, nº de reuniões lançadas e médias (`soma ÷ reuniões lançadas`) por reunião e local.
  static HourglassUnifiedMeetingSummary summarize({
    required List<int?> hallTot,
    required List<int?> hallNat,
    required List<int?> zoomTot,
    required List<int?> zoomNat,
    required List<int?> waTot,
    required List<int?> waNat,
  }) {
    final hT = _pad5(hallTot);
    final hN = _pad5(hallNat);
    final zT = _pad5(zoomTot);
    final zN = _pad5(zoomNat);
    final wT = _pad5(waTot);
    final wN = _pad5(waNat);

    final s88Totals = <int?>[];
    final s88Nativos = <int?>[];
    var sumTot = 0;
    var sumNat = 0;
    var launched = 0;
    var natWeeks = 0;
    var hSum = 0;
    var zSum = 0;
    var waSum = 0;
    var hNatSum = 0;
    var zNatSum = 0;
    var waNatSum = 0;
    var hNatHas = false;
    var zNatHas = false;
    var wNatHas = false;
    var hCnt = 0;
    var zCnt = 0;
    var wCnt = 0;

    for (var i = 0; i < 5; i++) {
      final rawT = weekSum(hT[i], zT[i], wT[i]);
      final t = (rawT != null && rawT > 0) ? rawT : null;
      final rawN = weekSum(hN[i], zN[i], wN[i]);
      final n = t != null ? rawN : null;
      s88Totals.add(t);
      s88Nativos.add(n);
      if (t != null) {
        sumTot += t;
        launched++;
        if (n != null) {
          sumNat += n;
          natWeeks++;
        }
        if (hT[i] != null) {
          hSum += hT[i]!;
          hCnt++;
        }
        if (zT[i] != null) {
          zSum += zT[i]!;
          zCnt++;
        }
        if (wT[i] != null) {
          waSum += wT[i]!;
          wCnt++;
        }
        if (hN[i] != null) {
          hNatSum += hN[i]!;
          hNatHas = true;
        }
        if (zN[i] != null) {
          zNatSum += zN[i]!;
          zNatHas = true;
        }
        if (wN[i] != null) {
          waNatSum += wN[i]!;
          wNatHas = true;
        }
      }
    }

    return HourglassUnifiedMeetingSummary(
      s88WeeklyTotals: s88Totals,
      s88WeeklyNativos: s88Nativos,
      sumTotal: sumTot,
      sumNativos: natWeeks > 0 ? sumNat : null,
      launchedCount: launched,
      avgTotal: launched > 0 ? sumTot / launched : 0.0,
      avgNativos: natWeeks > 0 ? sumNat / natWeeks : null,
      hallSum: hSum,
      zoomSum: zSum,
      waSum: waSum,
      hallNatSum: hNatHas ? hNatSum : null,
      zoomNatSum: zNatHas ? zNatSum : null,
      waNatSum: wNatHas ? waNatSum : null,
      hallCount: hCnt,
      zoomCount: zCnt,
      waCount: wCnt,
    );
  }

  /// Retrocompatibilidade: se o mês salvo possui `S-88` (`s88Weeks`) sem detalhamento de `Salão`,
  /// preenche `Salão = S88 - Zoom - WhatsApp` (e análogo para Nativos) para não perder histórico.
  static ({List<int?> hallTot, List<int?> hallNat, bool prefilled})
  prefillSalaoFromLegacyS88({
    required List<int?> s88Weeks,
    required List<int?> legacyNativosWeeks,
    required List<int?> hallTotWeeks,
    required List<int?> hallNatWeeks,
    required List<int?> zoomTotWeeks,
    required List<int?> zoomNatWeeks,
    required List<int?> waTotWeeks,
    required List<int?> waNatWeeks,
  }) {
    final hT = _pad5(hallTotWeeks);
    final hN = _pad5(hallNatWeeks);
    final zT = _pad5(zoomTotWeeks);
    final zN = _pad5(zoomNatWeeks);
    final wT = _pad5(waTotWeeks);
    final wN = _pad5(waNatWeeks);
    final s88 = _pad5(s88Weeks);
    final lNat = _pad5(legacyNativosWeeks);

    var prefilled = false;
    final outTot = <int?>[];
    final outNat = <int?>[];

    for (var i = 0; i < 5; i++) {
      final s88Val = s88[i];
      final hasActiveS88 = s88Val != null && s88Val > 0;
      final sumLocTot = (hT[i] ?? 0) + (zT[i] ?? 0) + (wT[i] ?? 0);
      final isInactiveZeroWeek = !hasActiveS88 && sumLocTot <= 0;

      if (isInactiveZeroWeek) {
        outTot.add(null);
        outNat.add(null);
        continue;
      }

      if (hT[i] != null) {
        outTot.add(hT[i]);
      } else if (hasActiveS88) {
        final remainder = math.max(0, s88Val - (zT[i] ?? 0) - (wT[i] ?? 0));
        outTot.add(remainder);
        prefilled = true;
      } else {
        outTot.add(null);
      }

      if (hN[i] != null) {
        outNat.add(hN[i]);
      } else if (lNat[i] != null) {
        final remNat = math.max(0, lNat[i]! - (zN[i] ?? 0) - (wN[i] ?? 0));
        outNat.add(remNat);
        prefilled = true;
      } else {
        outNat.add(null);
      }
    }
    return (hallTot: outTot, hallNat: outNat, prefilled: prefilled);
  }

  /// Constrói o [HourglassAttendanceRow] oficial completo derivando os totais S-88
  /// e médias a partir das contagens semanais por local (`Salão + Zoom + WhatsApp`).
  static HourglassAttendanceRow buildRowFromLocations({
    required String month,
    int attendanceGroupId = 0,
    required List<int?> mwHallTot,
    required List<int?> mwHallNat,
    required List<int?> mwZoomTot,
    required List<int?> mwZoomNat,
    required List<int?> mwWaTot,
    required List<int?> mwWaNat,
    required List<int?> weHallTot,
    required List<int?> weHallNat,
    required List<int?> weZoomTot,
    required List<int?> weZoomNat,
    required List<int?> weWaTot,
    required List<int?> weWaNat,
    Map<String, dynamic> baseRaw = const {},
  }) {
    final mwSummary = summarize(
      hallTot: mwHallTot,
      hallNat: mwHallNat,
      zoomTot: mwZoomTot,
      zoomNat: mwZoomNat,
      waTot: mwWaTot,
      waNat: mwWaNat,
    );
    final weSummary = summarize(
      hallTot: weHallTot,
      hallNat: weHallNat,
      zoomTot: weZoomTot,
      zoomNat: weZoomNat,
      waTot: weWaTot,
      waNat: weWaNat,
    );

    final nextChannels = HourglassAttendanceChannels.fromWeekly(
      mwNativosWeeks: mwSummary.s88WeeklyNativos,
      weNativosWeeks: weSummary.s88WeeklyNativos,
      mwHallTotalWeeks: mwHallTot,
      weHallTotalWeeks: weHallTot,
      mwHallNativosWeeks: mwHallNat,
      weHallNativosWeeks: weHallNat,
      mwZoomTotalWeeks: mwZoomTot,
      weZoomTotalWeeks: weZoomTot,
      mwZoomNativosWeeks: mwZoomNat,
      weZoomNativosWeeks: weZoomNat,
      mwWhatsappTotalWeeks: mwWaTot,
      weWhatsappTotalWeeks: weWaTot,
      mwWhatsappNativosWeeks: mwWaNat,
      weWhatsappNativosWeeks: weWaNat,
    );

    return HourglassAttendanceRow.fromWeeklyCounts(
      month: month,
      attendanceGroupId: attendanceGroupId,
      midweekWeeks: mwSummary.s88WeeklyTotals
          .map((v) => (v != null && v > 0) ? v : null)
          .toList(),
      weekendWeeks: weSummary.s88WeeklyTotals
          .map((v) => (v != null && v > 0) ? v : null)
          .toList(),
      channels: nextChannels,
      raw: baseRaw,
    );
  }

  static String fmtDecimal(double v) {
    if ((v - v.roundToDouble()).abs() < 0.05) {
      return v.round().toString();
    }
    return v.toStringAsFixed(1).replaceAll('.', ',');
  }
}

/// Modal unificado para lançar ou editar a assistência semanal (S1..S5) de Quinta e Sábado
/// por local (`Salão`, `Zoom`, `WhatsApp` — Total e Nativos), calculando automaticamente
/// o `Total S-88`, as somas totais e as médias divididas pelas reuniões já lançadas.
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

  // Quinta (Meio de Semana)
  final _hallMwTot = _WeeklyChannelCtrls();
  final _hallMwNat = _WeeklyChannelCtrls();
  final _zoomMwTot = _WeeklyChannelCtrls();
  final _zoomMwNat = _WeeklyChannelCtrls();
  final _waMwTot = _WeeklyChannelCtrls();
  final _waMwNat = _WeeklyChannelCtrls();

  // Sábado (Fim de Semana)
  final _hallWeTot = _WeeklyChannelCtrls();
  final _hallWeNat = _WeeklyChannelCtrls();
  final _zoomWeTot = _WeeklyChannelCtrls();
  final _zoomWeNat = _WeeklyChannelCtrls();
  final _waWeTot = _WeeklyChannelCtrls();
  final _waWeNat = _WeeklyChannelCtrls();

  String? _monthError;
  String? _validationError;
  bool _prefilledFromLegacy = false;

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
    _loadMonth(defaultMonth);
  }

  void _loadMonth(String monthKey) {
    final ex = widget.existingRow;
    final row = _rowsByMonth[monthKey] ?? (ex?.month == monthKey ? ex : null);
    final ch = row?.channels ?? const HourglassAttendanceChannels();

    final mwPrefill = HourglassUnifiedAttendanceMath.prefillSalaoFromLegacyS88(
      s88Weeks: row?.mwWeeks ?? const [],
      legacyNativosWeeks: ch.mwNativosWeeks,
      hallTotWeeks: ch.mwHallTotalWeeks,
      hallNatWeeks: ch.mwHallNativosWeeks,
      zoomTotWeeks: ch.mwZoomTotalWeeks,
      zoomNatWeeks: ch.mwZoomNativosWeeks,
      waTotWeeks: ch.mwWhatsappTotalWeeks,
      waNatWeeks: ch.mwWhatsappNativosWeeks,
    );
    final wePrefill = HourglassUnifiedAttendanceMath.prefillSalaoFromLegacyS88(
      s88Weeks: row?.weWeeks ?? const [],
      legacyNativosWeeks: ch.weNativosWeeks,
      hallTotWeeks: ch.weHallTotalWeeks,
      hallNatWeeks: ch.weHallNativosWeeks,
      zoomTotWeeks: ch.weZoomTotalWeeks,
      zoomNatWeeks: ch.weZoomNativosWeeks,
      waTotWeeks: ch.weWhatsappTotalWeeks,
      waNatWeeks: ch.weWhatsappNativosWeeks,
    );

    List<int?> sanitizeChanForWeeks(
      List<int?> s88Weeks,
      List<int?> hTot,
      List<int?> zTot,
      List<int?> wTot,
      List<int?> rawList,
    ) => [
      for (var i = 0; i < 5; i++)
        () {
          final sVal = i < s88Weeks.length ? s88Weeks[i] : null;
          final tot =
              (i < hTot.length ? (hTot[i] ?? 0) : 0) +
              (i < zTot.length ? (zTot[i] ?? 0) : 0) +
              (i < wTot.length ? (wTot[i] ?? 0) : 0);
          if ((sVal == null || sVal <= 0) && tot <= 0) return null;
          return i < rawList.length ? rawList[i] : null;
        }(),
    ];

    final mwWeeks = row?.mwWeeks ?? const <int?>[];
    final weWeeks = row?.weWeeks ?? const <int?>[];

    _hallMwTot.load(mwPrefill.hallTot, null);
    _hallMwNat.load(mwPrefill.hallNat, null);
    _zoomMwTot.load(
      sanitizeChanForWeeks(
        mwWeeks,
        mwPrefill.hallTot,
        ch.mwZoomTotalWeeks,
        ch.mwWhatsappTotalWeeks,
        ch.mwZoomTotalWeeks,
      ),
      ch.mwZoomTotal,
    );
    _zoomMwNat.load(
      sanitizeChanForWeeks(
        mwWeeks,
        mwPrefill.hallTot,
        ch.mwZoomTotalWeeks,
        ch.mwWhatsappTotalWeeks,
        ch.mwZoomNativosWeeks,
      ),
      ch.mwZoomNativos,
    );
    _waMwTot.load(
      sanitizeChanForWeeks(
        mwWeeks,
        mwPrefill.hallTot,
        ch.mwZoomTotalWeeks,
        ch.mwWhatsappTotalWeeks,
        ch.mwWhatsappTotalWeeks,
      ),
      ch.mwWhatsappTotal,
    );
    _waMwNat.load(
      sanitizeChanForWeeks(
        mwWeeks,
        mwPrefill.hallTot,
        ch.mwZoomTotalWeeks,
        ch.mwWhatsappTotalWeeks,
        ch.mwWhatsappNativosWeeks,
      ),
      ch.mwWhatsappNativos,
    );

    _hallWeTot.load(wePrefill.hallTot, null);
    _hallWeNat.load(wePrefill.hallNat, null);
    _zoomWeTot.load(
      sanitizeChanForWeeks(
        weWeeks,
        wePrefill.hallTot,
        ch.weZoomTotalWeeks,
        ch.weWhatsappTotalWeeks,
        ch.weZoomTotalWeeks,
      ),
      ch.weZoomTotal,
    );
    _zoomWeNat.load(
      sanitizeChanForWeeks(
        weWeeks,
        wePrefill.hallTot,
        ch.weZoomTotalWeeks,
        ch.weWhatsappTotalWeeks,
        ch.weZoomNativosWeeks,
      ),
      ch.weZoomNativos,
    );
    _waWeTot.load(
      sanitizeChanForWeeks(
        weWeeks,
        wePrefill.hallTot,
        ch.weZoomTotalWeeks,
        ch.weWhatsappTotalWeeks,
        ch.weWhatsappTotalWeeks,
      ),
      ch.weWhatsappTotal,
    );
    _waWeNat.load(
      sanitizeChanForWeeks(
        weWeeks,
        wePrefill.hallTot,
        ch.weZoomTotalWeeks,
        ch.weWhatsappTotalWeeks,
        ch.weWhatsappNativosWeeks,
      ),
      ch.weWhatsappNativos,
    );

    _prefilledFromLegacy = mwPrefill.prefilled || wePrefill.prefilled;
    _monthError = null;
    _validationError = null;
  }

  @override
  void dispose() {
    _monthCtrl.dispose();
    _hallMwTot.dispose();
    _hallMwNat.dispose();
    _zoomMwTot.dispose();
    _zoomMwNat.dispose();
    _waMwTot.dispose();
    _waMwNat.dispose();
    _hallWeTot.dispose();
    _hallWeNat.dispose();
    _zoomWeTot.dispose();
    _zoomWeNat.dispose();
    _waWeTot.dispose();
    _waWeNat.dispose();
    super.dispose();
  }

  String? _computeValidationError() {
    return HourglassUnifiedAttendanceMath.findNativesExceedingTotalError(
          meetingLabel: 'Quinta',
          hallTot: _hallMwTot.parsedNonNeg(),
          hallNat: _hallMwNat.parsedNonNeg(),
          zoomTot: _zoomMwTot.parsedNonNeg(),
          zoomNat: _zoomMwNat.parsedNonNeg(),
          waTot: _waMwTot.parsedNonNeg(),
          waNat: _waMwNat.parsedNonNeg(),
        ) ??
        HourglassUnifiedAttendanceMath.findNativesExceedingTotalError(
          meetingLabel: 'Sábado',
          hallTot: _hallWeTot.parsedNonNeg(),
          hallNat: _hallWeNat.parsedNonNeg(),
          zoomTot: _zoomWeTot.parsedNonNeg(),
          zoomNat: _zoomWeNat.parsedNonNeg(),
          waTot: _waWeTot.parsedNonNeg(),
          waNat: _waWeNat.parsedNonNeg(),
        );
  }

  void _onFieldChanged(_WeeklyChannelCtrls ctrls) {
    setState(() {
      ctrls.edited = true;
      _validationError = _computeValidationError();
    });
  }

  void _submit() {
    final monthStr = _monthCtrl.text.trim();
    if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(monthStr)) {
      setState(() => _monthError = 'Use AAAA-MM (ex: 2026-12)');
      return;
    }
    final valErr = _computeValidationError();
    if (valErr != null) {
      setState(() => _validationError = valErr);
      return;
    }

    final ex = widget.existingRow;
    final baseRow =
        _rowsByMonth[monthStr] ?? (ex?.month == monthStr ? ex : null);

    final nextRow = HourglassUnifiedAttendanceMath.buildRowFromLocations(
      month: monthStr,
      attendanceGroupId: baseRow?.attendanceGroupId ?? 0,
      mwHallTot: _hallMwTot.parsedNonNeg(),
      mwHallNat: _hallMwNat.parsedNonNeg(),
      mwZoomTot: _zoomMwTot.parsedNonNeg(),
      mwZoomNat: _zoomMwNat.parsedNonNeg(),
      mwWaTot: _waMwTot.parsedNonNeg(),
      mwWaNat: _waMwNat.parsedNonNeg(),
      weHallTot: _hallWeTot.parsedNonNeg(),
      weHallNat: _hallWeNat.parsedNonNeg(),
      weZoomTot: _zoomWeTot.parsedNonNeg(),
      weZoomNat: _zoomWeNat.parsedNonNeg(),
      weWaTot: _waWeTot.parsedNonNeg(),
      weWaNat: _waWeNat.parsedNonNeg(),
      baseRaw: baseRow?.raw ?? const {},
    );
    Navigator.pop(context, nextRow);
  }

  Widget _buildNumInput({
    required _WeeklyChannelCtrls ctrls,
    required int weekIndex,
    required String semanticLabel,
    required bool isError,
    required bool isDark,
    Color? fillTint,
  }) {
    return Semantics(
      label: semanticLabel,
      textField: true,
      child: SizedBox(
        width: 46,
        height: 36,
        child: TextField(
          controller: ctrls.ctrls[weekIndex],
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textAlign: TextAlign.center,
          textInputAction: TextInputAction.next,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: isError
                ? Colors.redAccent
                : (isDark ? Colors.white : Colors.black87),
          ),
          onChanged: (_) => _onFieldChanged(ctrls),
          decoration: InputDecoration(
            hintText: '—',
            hintStyle: TextStyle(
              fontSize: 11.5,
              color: Colors.grey.withValues(alpha: 0.55),
            ),
            filled: true,
            fillColor: isError
                ? Colors.redAccent.withValues(alpha: 0.14)
                : (fillTint ??
                      (isDark
                          ? const Color(0xFF1F242D)
                          : const Color(0xFFF8FAFC))),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 8,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(
                color: isError
                    ? Colors.redAccent
                    : Colors.grey.withValues(alpha: 0.35),
              ),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(
                color: isError
                    ? Colors.redAccent
                    : Colors.grey.withValues(alpha: 0.35),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Calcula as datas (dd/MM) de todas as quintas ou sábados do mês `YYYY-MM`.
  List<String> _meetingDatesForMonth(int weekday) {
    final raw = _monthCtrl.text.trim();
    final parts = raw.split('-');
    if (parts.length != 2) return const [];
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    if (year == null || month == null || month < 1 || month > 12) {
      return const [];
    }
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final out = <String>[];
    for (var d = 1; d <= daysInMonth; d++) {
      if (DateTime(year, month, d).weekday == weekday) {
        out.add(
          '${d.toString().padLeft(2, '0')}/${month.toString().padLeft(2, '0')}',
        );
      }
    }
    return out;
  }

  Widget _buildMeetingCard({
    required String meetingTitle,
    required String shortDayLabel,
    required Color accentColor,
    required _WeeklyChannelCtrls hallTot,
    required _WeeklyChannelCtrls hallNat,
    required _WeeklyChannelCtrls zoomTot,
    required _WeeklyChannelCtrls zoomNat,
    required _WeeklyChannelCtrls waTot,
    required _WeeklyChannelCtrls waNat,
    required bool isDark,
  }) {
    final hT = hallTot.parsedNonNeg();
    final hN = hallNat.parsedNonNeg();
    final zT = zoomTot.parsedNonNeg();
    final zN = zoomNat.parsedNonNeg();
    final wT = waTot.parsedNonNeg();
    final wN = waNat.parsedNonNeg();

    final summary = HourglassUnifiedAttendanceMath.summarize(
      hallTot: hT,
      hallNat: hN,
      zoomTot: zT,
      zoomNat: zN,
      waTot: wT,
      waNat: wN,
    );

    final natStrSum = summary.sumNativos != null
        ? ' / N: ${summary.sumNativos}'
        : '';
    final natStrAvg = summary.avgNativos != null
        ? ' / N: ${HourglassUnifiedAttendanceMath.fmtDecimal(summary.avgNativos!)}'
        : '';

    String locStat(int sum, int? natSum, int count) {
      if (count == 0) return '—';
      final avg = HourglassUnifiedAttendanceMath.fmtDecimal(sum / count);
      final natPart = natSum != null
          ? ' (${HourglassUnifiedAttendanceMath.fmtDecimal(natSum / count)} nat.)'
          : '';
      return 'Soma $sum · Méd. $avg$natPart';
    }

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: accentColor.withValues(alpha: 0.35),
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Cabeçalho do card + Pílulas ao vivo de Soma Total, Reuniões e Média
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: isDark ? 0.22 : 0.08),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(9),
              ),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: accentColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        meetingTitle,
                        softWrap: true,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13.5,
                          color: isDark ? Colors.white : accentColor,
                        ),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _summaryPill(
                      label: 'Reuniões',
                      value: '${summary.launchedCount}',
                      color: const Color(0xFF475569),
                      isDark: isDark,
                    ),
                    _summaryPill(
                      label: 'Soma S-88',
                      value: 'T: ${summary.sumTotal}$natStrSum',
                      color: accentColor,
                      isDark: isDark,
                    ),
                    _summaryPill(
                      label: 'Média (${summary.launchedCount}r)',
                      value:
                          'T: ${HourglassUnifiedAttendanceMath.fmtDecimal(summary.avgTotal)}$natStrAvg',
                      color: const Color(0xFF0F766E),
                      isDark: isDark,
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Linha de cabeçalho dos grupos de locais
                  Row(
                    children: [
                      const SizedBox(
                        width: 44,
                        child: Text(
                          'Sem.',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                      ),
                      _locHeader('Salão', const Color(0xFFB45309)),
                      const SizedBox(width: 8),
                      _locHeader('Zoom', const Color(0xFF2563EB)),
                      const SizedBox(width: 8),
                      _locHeader('WhatsApp', const Color(0xFF16A34A)),
                      const SizedBox(width: 8),
                      Container(
                        width: 96,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: accentColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Column(
                          children: [
                            Text(
                              'Total S-88',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                                color: accentColor,
                              ),
                            ),
                            const Text(
                              'Tot / Nat (Auto)',
                              style: TextStyle(
                                fontSize: 9.5,
                                color: Colors.grey,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  // Semanas S1..S5 com data exata (quinta ou sábado)
                  for (var w = 0; w < 5; w++)
                    () {
                      final isWeekend = shortDayLabel.toLowerCase().contains(
                        'sáb',
                      );
                      final dates = _meetingDatesForMonth(
                        isWeekend ? DateTime.saturday : DateTime.thursday,
                      );
                      final dateLabel = w < dates.length ? dates[w] : '—';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 44,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'S${w + 1}',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12.5,
                                      color: summary.s88WeeklyTotals[w] != null
                                          ? accentColor
                                          : Colors.grey,
                                    ),
                                  ),
                                  Text(
                                    dateLabel,
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: isDark
                                          ? const Color(0xFF94A3B8)
                                          : const Color(0xFF64748B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // Salão Tot & Nat
                            _buildNumInput(
                              ctrls: hallTot,
                              weekIndex: w,
                              semanticLabel:
                                  '$shortDayLabel S${w + 1} Salão Total',
                              isError: false,
                              isDark: isDark,
                              fillTint: const Color(0xFFB45309)
                                  .withValues(alpha: isDark ? 0.12 : 0.05),
                            ),
                            const SizedBox(width: 4),
                            _buildNumInput(
                              ctrls: hallNat,
                              weekIndex: w,
                              semanticLabel:
                                  '$shortDayLabel S${w + 1} Salão Nativos',
                              isError:
                                  hN[w] != null &&
                                  hN[w]! > 0 &&
                                  (hT[w] == null || hN[w]! > hT[w]!),
                              isDark: isDark,
                              fillTint: const Color(0xFFB45309)
                                  .withValues(alpha: isDark ? 0.12 : 0.05),
                            ),
                            const SizedBox(width: 8),
                            // Zoom Tot & Nat
                            _buildNumInput(
                              ctrls: zoomTot,
                              weekIndex: w,
                              semanticLabel:
                                  '$shortDayLabel S${w + 1} Zoom Total',
                              isError: false,
                              isDark: isDark,
                              fillTint: const Color(0xFF2563EB)
                                  .withValues(alpha: isDark ? 0.12 : 0.05),
                            ),
                            const SizedBox(width: 4),
                            _buildNumInput(
                              ctrls: zoomNat,
                              weekIndex: w,
                              semanticLabel:
                                  '$shortDayLabel S${w + 1} Zoom Nativos',
                              isError:
                                  zN[w] != null &&
                                  zN[w]! > 0 &&
                                  (zT[w] == null || zN[w]! > zT[w]!),
                              isDark: isDark,
                              fillTint: const Color(0xFF2563EB)
                                  .withValues(alpha: isDark ? 0.12 : 0.05),
                            ),
                            const SizedBox(width: 8),
                            // WhatsApp Tot & Nat
                            _buildNumInput(
                              ctrls: waTot,
                              weekIndex: w,
                              semanticLabel:
                                  '$shortDayLabel S${w + 1} WhatsApp Total',
                              isError: false,
                              isDark: isDark,
                              fillTint: const Color(0xFF16A34A)
                                  .withValues(alpha: isDark ? 0.12 : 0.05),
                            ),
                            const SizedBox(width: 4),
                            _buildNumInput(
                              ctrls: waNat,
                              weekIndex: w,
                              semanticLabel:
                                  '$shortDayLabel S${w + 1} WhatsApp Nativos',
                              isError:
                                  wN[w] != null &&
                                  wN[w]! > 0 &&
                                  (wT[w] == null || wN[w]! > wT[w]!),
                              isDark: isDark,
                              fillTint: const Color(0xFF16A34A)
                                  .withValues(alpha: isDark ? 0.12 : 0.05),
                            ),
                            const SizedBox(width: 8),
                            // Total S-88 auto-calculado
                            Container(
                              width: 96,
                              height: 36,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: summary.s88WeeklyTotals[w] != null
                                    ? accentColor.withValues(
                                        alpha: isDark ? 0.25 : 0.12,
                                      )
                                    : (isDark
                                          ? const Color(0xFF1E222A)
                                          : const Color(0xFFF1F5F9)),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: summary.s88WeeklyTotals[w] != null
                                      ? accentColor.withValues(alpha: 0.45)
                                      : Colors.grey.withValues(alpha: 0.25),
                                ),
                              ),
                              child: Text(
                                summary.s88WeeklyTotals[w] != null
                                    ? '${summary.s88WeeklyTotals[w]}${summary.s88WeeklyNativos[w] != null ? ' / ${summary.s88WeeklyNativos[w]}n' : ''}'
                                    : '—',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.bold,
                                  color: summary.s88WeeklyTotals[w] != null
                                      ? (isDark ? Colors.white : accentColor)
                                      : Colors.grey,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }(),
                  const SizedBox(height: 4),
                  // Resumo por local (Soma Total e Média por local)
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(
                        'Salão: ${locStat(summary.hallSum, summary.hallNatSum, summary.hallCount)}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFFB45309),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        'Zoom: ${locStat(summary.zoomSum, summary.zoomNatSum, summary.zoomCount)}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF2563EB),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        'WhatsApp: ${locStat(summary.waSum, summary.waNatSum, summary.waCount)}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF16A34A),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _locHeader(String name, Color color) {
    return Container(
      width: 96,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        children: [
          Text(
            name,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              Text('Tot.', style: TextStyle(fontSize: 9.5, color: Colors.grey)),
              Text('Nat.', style: TextStyle(fontSize: 9.5, color: Colors.grey)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _summaryPill({
    required String label,
    required String value,
    required Color color,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.24 : 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text.rich(
        TextSpan(
          style: TextStyle(
            fontSize: 11.5,
            color: isDark ? Colors.white : Colors.black87,
          ),
          children: [
            TextSpan(
              text: '$label: ',
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            TextSpan(
              text: value,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final currentText = _monthCtrl.text.trim();
    final dropdownMonth = _selectableMonths.contains(currentText)
        ? currentText
        : null;

    return AlertDialog(
      title: Text(
        widget.existingRow == null
            ? 'Editar Assistência (Salão · Zoom · WhatsApp)'
            : 'Editar Assistência · ${widget.existingRow!.month}',
      ),
      content: SizedBox(
        width: 580,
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
                        hintText: 'Ex: 2026-12',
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
              const SizedBox(height: 8),
              const Text(
                'Informe Total e Nativos em cada local (Salão, Zoom e WhatsApp). O Total S-88, a soma total e a média pelas reuniões lançadas são calculados automaticamente.',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              if (_prefilledFromLegacy) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D9488).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'Salão pré-preenchido a partir do S-88 já salvo (S-88 menos Zoom e WhatsApp) para preservar seus totais.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF0F766E),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
              if (_validationError != null) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: Colors.redAccent.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    _validationError!,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Colors.redAccent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              _buildMeetingCard(
                meetingTitle: 'Quinta (Reunião do meio de semana)',
                shortDayLabel: 'Quinta',
                accentColor: const Color(0xFF1E40AF),
                hallTot: _hallMwTot,
                hallNat: _hallMwNat,
                zoomTot: _zoomMwTot,
                zoomNat: _zoomMwNat,
                waTot: _waMwTot,
                waNat: _waMwNat,
                isDark: isDark,
              ),
              const SizedBox(height: 10),
              _buildMeetingCard(
                meetingTitle: 'Sábado (Reunião do fim de semana)',
                shortDayLabel: 'Sábado',
                accentColor: const Color(0xFF0D9488),
                hallTot: _hallWeTot,
                hallNat: _hallWeNat,
                zoomTot: _zoomWeTot,
                zoomNat: _zoomWeNat,
                waTot: _waWeTot,
                waNat: _waWeNat,
                isDark: isDark,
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
        FilledButton.icon(
          icon: const Icon(Icons.save_outlined, size: 18),
          onPressed: _validationError != null ? null : _submit,
          label: const Text('Salvar Assistência'),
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
