import 'dart:convert';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../hourglass/hourglass_s88_pdf_service.dart';
import '../../../reports/binary_file_saver.dart';
import '../../providers.dart';
import '../../widgets/settings/library_file_picker.dart';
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
  String _periodFilter =
      'sy_pair'; // 'sy_pair', 'sy_cur', 'sy_prev', '6m', '12m', 'all'
  String _channelTab = 's88'; // 's88', 'nativos', 'zoom', 'whatsapp'
  bool _busyPdf = false;

  Future<void> _exportOfficialS88Pdf(HourglassWorkspace ws) async {
    final defaults = HourglassWorkspace.defaultS88ServiceYearPair();
    final availYears = <int>{defaults.$1, defaults.$2};
    for (final a in ws.primaryAttendanceRows) {
      final sy = HourglassWorkspace.serviceYearForMonthKey(a.month);
      if (sy != null) availYears.add(sy);
    }
    final sortedYears = availYears.toList()..sort();
    var leftSy = defaults.$1;
    var rightSy = defaults.$2;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) => AlertDialog(
          title: const Text('Exportar S-88 Oficial (PDF)'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Selecione os dois Anos de Serviço (Setembro a Agosto) exibidos lado a lado. Padrão: anterior e atual.',
                style: TextStyle(fontSize: 12.5, color: Colors.grey),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: leftSy,
                      decoration: const InputDecoration(
                        labelText: 'Coluna Esquerda',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        for (final y in sortedYears)
                          DropdownMenuItem(
                            value: y,
                            child: Text('AS $y (${y - 1}/$y)'),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) setDState(() => leftSy = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: rightSy,
                      decoration: const InputDecoration(
                        labelText: 'Coluna Direita',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        for (final y in sortedYears)
                          DropdownMenuItem(
                            value: y,
                            child: Text('AS $y (${y - 1}/$y)'),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) setDState(() => rightSy = v);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
              label: const Text('Gerar S-88 PDF'),
              onPressed: () => Navigator.pop(dCtx, true),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busyPdf = true);
    try {
      final bytes = await HourglassS88PdfService.generateS88PdfBytes(
        ws,
        leftServiceYear: leftSy,
        rightServiceYear: rightSy,
      );
      final name = 's88_oficial_AS${leftSy}_$rightSy.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: name,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Formulário Oficial S-88',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Formulário S-88 "$name" gerado!')),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar PDF S-88', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao gerar S-88: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyPdf = false);
    }
  }

  String _fmtAvg(double? v) {
    if (v == null) return '—';
    return (v - v.roundToDouble()).abs() < 0.05
        ? v.round().toString()
        : v.toStringAsFixed(1);
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final nativeRosterCount = ws.publishers
        .where((p) => !p.isInactive && p.isNativeTicuna)
        .length;
    final defaults = HourglassWorkspace.defaultS88ServiceYearPair();
    final prevSy = defaults.$1;
    final curSy = defaults.$2;
    final sorted =
        ws.primaryAttendanceRows
            .where((a) => a.mwAvg > 0 || a.weAvg > 0 || a.channels.hasAnyData)
            .toList()
          ..sort((a, b) => a.month.compareTo(b.month));
    final List<HourglassAttendanceRow> visible;
    switch (_periodFilter) {
      case 'sy_pair':
        final matched = sorted.where((a) {
          final sy = HourglassWorkspace.serviceYearForMonthKey(a.month);
          return sy == prevSy || sy == curSy;
        }).toList();
        visible = matched.isNotEmpty ? matched : sorted;
      case 'sy_cur':
        visible = sorted
            .where(
              (a) =>
                  HourglassWorkspace.serviceYearForMonthKey(a.month) == curSy,
            )
            .toList();
      case 'sy_prev':
        visible = sorted
            .where(
              (a) =>
                  HourglassWorkspace.serviceYearForMonthKey(a.month) == prevSy,
            )
            .toList();
      case '6m':
        visible = sorted.length > 6
            ? sorted.sublist(sorted.length - 6)
            : sorted;
      case '12m':
        visible = sorted.length > 12
            ? sorted.sublist(sorted.length - 12)
            : sorted;
      default:
        visible = sorted;
    }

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
          peakMeeting = 'Quinta';
        }
      }
      for (final v in a.weWeeks) {
        if (v != null && v > maxPeak) {
          maxPeak = v;
          peakMonth = a.month;
          peakMeeting = 'Sábado';
        }
      }
      if (a.weAvg.round() > maxPeak) {
        maxPeak = a.weAvg.round();
        peakMonth = a.month;
        peakMeeting = 'Média Sábado';
      }
      if (a.mwAvg.round() > maxPeak) {
        maxPeak = a.mwAvg.round();
        peakMonth = a.month;
        peakMeeting = 'Média Quinta';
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
                    label: Text('AS $prevSy–$curSy'),
                    selected: _periodFilter == 'sy_pair',
                    onSelected: (_) =>
                        setState(() => _periodFilter = 'sy_pair'),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text('AS $curSy'),
                    selected: _periodFilter == 'sy_cur',
                    onSelected: (_) => setState(() => _periodFilter = 'sy_cur'),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text('AS $prevSy'),
                    selected: _periodFilter == 'sy_prev',
                    onSelected: (_) =>
                        setState(() => _periodFilter = 'sy_prev'),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('6m'),
                    selected: _periodFilter == '6m',
                    onSelected: (_) => setState(() => _periodFilter = '6m'),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('12m'),
                    selected: _periodFilter == '12m',
                    onSelected: (_) => setState(() => _periodFilter = '12m'),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('Tudo'),
                    selected: _periodFilter == 'all',
                    onSelected: (_) => setState(() => _periodFilter = 'all'),
                  ),
                ],
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.tonalIcon(
                  icon: _busyPdf
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.picture_as_pdf_outlined, size: 17),
                  label: const Text('Exportar S-88 (PDF)'),
                  onPressed: _busyPdf ? null : () => _exportOfficialS88Pdf(ws),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.upload_file_outlined, size: 17),
                  label: const Text('Importar Planilha CSV'),
                  onPressed: () async {
                    try {
                      final picked = await pickLibraryFile(
                        dialogTitle:
                            'Selecionar CSV da planilha de assistência',
                        allowedExtensions: const ['csv'],
                      );
                      if (picked == null) return;
                      final csvText = utf8.decode(
                        picked.bytes,
                        allowMalformed: true,
                      );
                      final count = await ref
                          .read(hourglassRepositoryProvider)
                          .importAttendanceSheetCsv(csvText);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              count > 0
                                  ? '$count registro(s) de reuniões mesclados na Assistência!'
                                  : 'Nenhum registro válido encontrado no CSV.',
                            ),
                          ),
                        );
                      }
                    } catch (e, st) {
                      AppLogger.warning(
                        'Falha ao importar CSV de assistência',
                        e,
                        st,
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Erro ao importar CSV: $e'),
                            backgroundColor: Colors.redAccent,
                          ),
                        );
                      }
                    }
                  },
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
                    'Quinta (Média)',
                    avgMwAll > 0 ? avgMwAll.toStringAsFixed(0) : '—',
                    latest != null
                        ? 'Último: ${latest.mwAvg.round()}'
                        : 'Sem dados',
                    AppTheme.primaryBlue,
                  ),
                  _statBox(
                    w,
                    'Sábado (Média)',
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
          if (visible.any((a) => a.channels.hasAnyData)) ...[
            const SizedBox(height: 10),
            () {
              double? avgD(Iterable<double?> vals) {
                final xs = vals.whereType<double>().toList();
                return xs.isEmpty
                    ? null
                    : xs.reduce((a, b) => a + b) / xs.length;
              }

              final natWe = avgD(
                visible.map((a) => a.resolvedWeekendNativesAvg),
              );
              final natPct = (natWe != null && nativeRosterCount > 0)
                  ? '${((natWe / nativeRosterCount) * 100).round()}% de $nativeRosterCount nat.'
                  : null;
              final zWeTot = avgD(visible.map((a) => a.resolvedWeZoomTotalAvg));
              final zWeNat = avgD(
                visible.map((a) => a.resolvedWeZoomNativosAvg),
              );
              final wWeTot = avgD(
                visible.map((a) => a.resolvedWeWhatsappTotalAvg),
              );
              final wWeNat = avgD(
                visible.map((a) => a.resolvedWeWhatsappNativosAvg),
              );
              final remWe = avgD(
                visible.map((a) => a.resolvedWeRemoteTotalAvg),
              );
              final remShare = (remWe != null && avgWeAll > 0)
                  ? '${((remWe / avgWeAll) * 100).round()}% do S-88'
                  : null;
              return Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text(
                        'Métricas Extras (Nativos & Canais Remotos):',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12.5,
                        ),
                      ),
                      if (natWe != null)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            'Nativos Sábado: ${_fmtAvg(natWe)}${natPct != null ? ' ($natPct)' : ''}',
                          ),
                        ),
                      if (zWeTot != null)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            'Zoom Sábado: ${_fmtAvg(zWeTot)} (${_fmtAvg(zWeNat)} nat.)',
                          ),
                        ),
                      if (wWeTot != null)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            'WhatsApp Sábado: ${_fmtAvg(wWeTot)} (${_fmtAvg(wWeNat)} nat.)',
                          ),
                        ),
                      if (remWe != null)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            'Remoto (Zoom+WA): ${_fmtAvg(remWe)}${remShare != null ? ' · $remShare' : ''}',
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }(),
          ],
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
                    final mwNat = a.resolvedMidweekNativesAvg;
                    final weNat = a.resolvedWeekendNativesAvg;
                    final mwHall = a.resolvedMwHallTotalAvg;
                    final weHall = a.resolvedWeHallTotalAvg;
                    final mwZ = a.resolvedMwZoomTotalAvg;
                    final weZ = a.resolvedWeZoomTotalAvg;
                    final mwW = a.resolvedMwWhatsappTotalAvg;
                    final weW = a.resolvedWeWhatsappTotalAvg;
                    final channelBadges = [
                      if (mwNat != null || weNat != null)
                        'Nativos ${_fmtAvg(mwNat)}/${_fmtAvg(weNat)}',
                      if (mwHall != null || weHall != null)
                        'Salão ${_fmtAvg(mwHall)}/${_fmtAvg(weHall)}',
                      if (mwZ != null || weZ != null)
                        'Zoom ${_fmtAvg(mwZ)}/${_fmtAvg(weZ)}',
                      if (mwW != null || weW != null)
                        'WhatsApp ${_fmtAvg(mwW)}/${_fmtAvg(weW)}',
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
        if (focusedMonth != null && focusedMonth.meetingLogs.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Reuniões Detalhadas & Observações (${focusedMonth.month})',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  for (final log in focusedMonth.meetingLogs)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        log['type'] == 'weekend'
                            ? Icons.weekend_outlined
                            : Icons.event_note_outlined,
                        size: 18,
                      ),
                      title: Text(
                        '${log['date']} (${log['type'] == 'weekend' ? 'Fim de Semana' : 'Meio de Semana'}) — Total: ${log['total']} · Nativos: ${log['nativos']}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        [
                          if (log['hallTotal'] != null)
                            'Salão: ${log['hallTotal']} (${log['hallNativos'] ?? 0} nat.)',
                          if (log['zoomTotal'] != null ||
                              log['zoomNativos'] != null)
                            'Zoom: ${log['zoomTotal'] ?? '—'}${log['zoomNativos'] != null ? ' (${log['zoomNativos']} nat.)' : ''}',
                          if (log['whatsappTotal'] != null ||
                              log['whatsappNativos'] != null)
                            'WhatsApp: ${log['whatsappTotal'] ?? '—'}${log['whatsappNativos'] != null ? ' (${log['whatsappNativos']} nat.)' : ''}',
                          if ((log['notes']?.toString().trim() ?? '')
                              .isNotEmpty)
                            'Obs.: ${log['notes']}',
                        ].join(' · '),
                      ),
                    ),
                ],
              ),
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

    double? avgVals(List<double?> vals) {
      final nonNull = vals.whereType<double>().toList();
      if (nonNull.isEmpty) return null;
      return nonNull.fold<double>(0.0, (s, v) => s + v) / nonNull.length;
    }

    final nativeRosterCount = ws.publishers
        .where((p) => !p.isInactive && p.isNativeTicuna)
        .length;
    final avgPrimary = _channelTab == 'nativos'
        ? avgVals([
            for (final a in visibleAttendance) a.resolvedWeekendNativesAvg,
          ])
        : _channelTab == 'zoom'
        ? avgVals([for (final a in visibleAttendance) a.resolvedWeZoomTotalAvg])
        : avgVals([
            for (final a in visibleAttendance) a.resolvedWeWhatsappTotalAvg,
          ]);
    final avgSecondary = _channelTab == 'nativos'
        ? avgVals([
            for (final a in visibleAttendance) a.resolvedMidweekNativesAvg,
          ])
        : _channelTab == 'zoom'
        ? avgVals([for (final a in visibleAttendance) a.resolvedMwZoomTotalAvg])
        : avgVals([
            for (final a in visibleAttendance) a.resolvedMwWhatsappTotalAvg,
          ]);
    final avgSubNativesWe = _channelTab == 'zoom'
        ? avgVals([
            for (final a in visibleAttendance) a.resolvedWeZoomNativosAvg,
          ])
        : _channelTab == 'whatsapp'
        ? avgVals([
            for (final a in visibleAttendance) a.resolvedWeWhatsappNativosAvg,
          ])
        : null;
    final avgSubNativesMw = _channelTab == 'zoom'
        ? avgVals([
            for (final a in visibleAttendance) a.resolvedMwZoomNativosAvg,
          ])
        : _channelTab == 'whatsapp'
        ? avgVals([
            for (final a in visibleAttendance) a.resolvedMwWhatsappNativosAvg,
          ])
        : null;
    final configuredCount = allMonths.where((m) {
      final c = rowByMonth[m]?.channels;
      if (c == null) return false;
      if (_channelTab == 'nativos') return c.hasNativosData;
      if (_channelTab == 'zoom') return c.hasZoomData;
      return c.hasWhatsappData;
    }).length;
    final natRegisteredPct =
        (_channelTab == 'nativos' &&
            avgPrimary != null &&
            nativeRosterCount > 0)
        ? '${((avgPrimary / nativeRosterCount) * 100).round()}% de $nativeRosterCount cadastrados'
        : null;
    final natMwPct =
        (_channelTab == 'nativos' &&
            avgSecondary != null &&
            nativeRosterCount > 0)
        ? '${((avgSecondary / nativeRosterCount) * 100).round()}% de $nativeRosterCount cadastrados'
        : null;

    return [
      LayoutBuilder(
        builder: (ctx, c) {
          final cols = c.maxWidth >= 820 ? 4 : (c.maxWidth >= 560 ? 3 : 2);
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
                    ? 'Zoom · Fim de Semana (Média)'
                    : 'WhatsApp · Fim de Semana (Média)',
                _fmtAvg(avgPrimary),
                _channelTab == 'nativos'
                    ? (natRegisteredPct ??
                          'Janela visível (${visibleAttendance.length}m)')
                    : 'Nativos Sábado: ${_fmtAvg(avgSubNativesWe)} (${visibleAttendance.length}m)',
                const Color(0xFF0D9488),
              ),
              _statBox(
                w,
                _channelTab == 'nativos'
                    ? 'Meio de Semana (Quinta) · Nativos (Média)'
                    : _channelTab == 'zoom'
                    ? 'Zoom · Quinta (Média)'
                    : 'WhatsApp · Quinta (Média)',
                _fmtAvg(avgSecondary),
                _channelTab == 'nativos'
                    ? (natMwPct ?? 'Enviado automaticamente ao Relatório SC')
                    : 'Nativos Quinta: ${_fmtAvg(avgSubNativesMw)} · vai ao Relatório SC',
                const Color(0xFFD97706),
              ),
              _statBox(
                w,
                'Meses Preenchidos',
                '$configuredCount / ${allMonths.length}',
                'Toque em um mês para lançar S1..S5',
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
                  final mwNatVal = row?.resolvedMidweekNativesAvg;
                  final weNatVal = row?.resolvedWeekendNativesAvg;
                  hasValue =
                      ch.hasNativosData || mwNatVal != null || weNatVal != null;
                  final mwN = _fmtAvg(mwNatVal);
                  final weN = _fmtAvg(weNatVal);
                  final pctNat = (weNatVal != null && nativeRosterCount > 0)
                      ? ' (${((weNatVal / nativeRosterCount) * 100).round()}% de $nativeRosterCount nat.)'
                      : ((weNatVal != null && s88We > 0)
                            ? ' (${((weNatVal / s88We) * 100).round()}% do S-88)'
                            : '');
                  summaryLine =
                      '$m — Nativos: Quinta $mwN · Sábado $weN$pctNat';
                  final wMw = ch.mwNativosWeeks.whereType<int>().toList();
                  final wWe = ch.weNativosWeeks.whereType<int>().toList();
                  final wkStr = (wMw.isNotEmpty || wWe.isNotEmpty)
                      ? 'Quinta [${wMw.join('·')}] | Sábado [${wWe.join('·')}] · '
                      : '';
                  detailLine = s88Mw > 0 || s88We > 0
                      ? '${wkStr}S-88 preservado: Quinta $s88Mw · Sábado $s88We${base > 0 ? ' (base $base)' : ''}'
                      : '${wkStr}Sem média S-88 · Toque para preencher S1..S5';
                } else {
                  final isZoom = _channelTab == 'zoom';
                  final label = isZoom ? 'Zoom' : 'WhatsApp';
                  hasValue = isZoom ? ch.hasZoomData : ch.hasWhatsappData;
                  final tMwAvg = isZoom
                      ? row?.resolvedMwZoomTotalAvg
                      : row?.resolvedMwWhatsappTotalAvg;
                  final tWeAvg = isZoom
                      ? row?.resolvedWeZoomTotalAvg
                      : row?.resolvedWeWhatsappTotalAvg;
                  final nMwAvg = isZoom
                      ? row?.resolvedMwZoomNativosAvg
                      : row?.resolvedMwWhatsappNativosAvg;
                  final nWeAvg = isZoom
                      ? row?.resolvedWeZoomNativosAvg
                      : row?.resolvedWeWhatsappNativosAvg;
                  final s88Share = (tWeAvg != null && s88We > 0)
                      ? ' (${((tWeAvg / s88We) * 100).round()}% S-88 Sábado)'
                      : '';
                  summaryLine =
                      '$m — $label Total: Quinta ${_fmtAvg(tMwAvg)} · Sábado ${_fmtAvg(tWeAvg)}$s88Share';
                  final wTotWe =
                      (isZoom ? ch.weZoomTotalWeeks : ch.weWhatsappTotalWeeks)
                          .whereType<int>()
                          .toList();
                  final wNatWe =
                      (isZoom
                              ? ch.weZoomNativosWeeks
                              : ch.weWhatsappNativosWeeks)
                          .whereType<int>()
                          .toList();
                  final wkLine = (wTotWe.isNotEmpty || wNatWe.isNotEmpty)
                      ? ' · Semanas Sábado Tot [${wTotWe.join('·')}] / Nat [${wNatWe.join('·')}]'
                      : '';
                  detailLine =
                      'Apenas Nativos no $label: Quinta ${_fmtAvg(nMwAvg)} · Sábado ${_fmtAvg(nWeAvg)}$wkLine';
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
