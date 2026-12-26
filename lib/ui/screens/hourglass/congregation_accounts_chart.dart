import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../hourglass/congregation_accounts_models.dart';

/// Gráfico comparativo de 12 meses para Contas da Congregação (S-27b):
/// - Barras verdes: Recebimentos (`O + C + CE + J`)
/// - Barras coral/âmbar: Despesas regulares (`D + G`, sem `GP` § 10)
/// - Linha azul: Saldo Extrato mensal
/// - Linha ciano/turquesa: Saldo Contábil (`S-26` / `S-30`) nos meses sem extrato
/// - Linha tracejada amarela: **Saldo Limite (§ 8)**
class CongregationAccounts12mChart extends StatelessWidget {
  final CongregationAccountsState state;

  const CongregationAccounts12mChart({super.key, required this.state});

  static ({double maxY, double interval}) computeNiceAxis(
    double rawMax, {
    int targetSteps = 4,
  }) {
    final safeMax = rawMax <= 0 ? 500.0 : rawMax * 1.15;
    final roughStep = safeMax / targetSteps;
    final magnitude = math
        .pow(10, (math.log(roughStep) / math.ln10).floor())
        .toDouble();
    final residual = roughStep / magnitude;
    final double niceFactor;
    if (residual <= 1.0) {
      niceFactor = 1.0;
    } else if (residual <= 2.0) {
      niceFactor = 2.0;
    } else if (residual <= 2.5) {
      niceFactor = 2.5;
    } else if (residual <= 5.0) {
      niceFactor = 5.0;
    } else {
      niceFactor = 10.0;
    }
    final interval = niceFactor * magnitude;
    final maxY = (safeMax / interval).ceil() * interval;
    return (maxY: maxY, interval: interval);
  }

  static String _formatAxisLabel(double v) {
    if (v >= 1000) {
      final k = v / 1000.0;
      return k == k.roundToDouble()
          ? '${k.toStringAsFixed(0)}k'
          : '${k.toStringAsFixed(1)}k';
    }
    return v.toStringAsFixed(0);
  }

  @override
  Widget build(BuildContext context) {
    final months = state.effective12Months.reversed.toList();
    final band = state.autoSaldoLimiteBand;
    final saldoLimite = state.effectiveSaldoLimiteCents / 100.0;
    final yearsSpan = months.map((m) => m.split('-').first).toSet().length;
    final periodCaption = months.isNotEmpty
        ? '${CongregationAccountsState.monthLabel(months.first)} – ${CongregationAccountsState.monthLabel(months.last)}'
        : '';

    double maxBarOrLimit = saldoLimite > 0 ? saldoLimite : 500;
    double maxLineOrLimit = saldoLimite > 0 ? saldoLimite : 500;
    bool hasAny = false;
    final extratoSpots = <FlSpot>[];
    final bookSpots = <FlSpot>[];

    for (int i = 0; i < months.length; i++) {
      final l = state.monthlyLedgers[months[i]];
      if (l == null || !l.hasAnyValue) continue;
      hasAny = true;
      maxBarOrLimit = math.max(maxBarOrLimit, l.totalRecebimentosCents / 100.0);
      maxBarOrLimit = math.max(maxBarOrLimit, l.despesasRegularesCents / 100.0);

      if (l.saldoExtratoBancarioCents != 0) {
        final v = l.saldoExtratoBancarioCents / 100.0;
        extratoSpots.add(FlSpot(i.toDouble(), v));
        maxLineOrLimit = math.max(maxLineOrLimit, v);
      }
      final bookCents = l.saldoS26Cents != 0
          ? l.saldoS26Cents
          : l.saldoS30Cents;
      if (bookCents != 0) {
        final v = bookCents / 100.0;
        bookSpots.add(FlSpot(i.toDouble(), v));
        maxLineOrLimit = math.max(maxLineOrLimit, v);
      }
    }

    final barAxis = computeNiceAxis(maxBarOrLimit, targetSteps: 4);
    final lineAxis = computeNiceAxis(maxLineOrLimit, targetSteps: 3);
    final min2x = band.min2xCents / 100.0;
    final max3x = band.max3xCents / 100.0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.bar_chart_rounded, size: 20),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    'Comparativo 12 Meses — Recebimentos × Despesas × Saldo Limite',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                    ),
                  ),
                ),
                if (periodCaption.isNotEmpty)
                  Text(
                    periodCaption,
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            const Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                _LegendDot(color: Color(0xFF16A34A), label: 'Recebimentos'),
                _LegendDot(
                  color: Color(0xFFEA580C),
                  label: 'Despesas (sem GP)',
                ),
                _LegendDot(color: Color(0xFF2563EB), label: 'Saldo Extrato'),
                _LegendDot(color: Color(0xFF14B8A6), label: 'Saldo S-26/S-30'),
                _LegendDot(
                  color: Color(0xFFEAB308),
                  label: 'Saldo Limite (§ 8)',
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!hasAny)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: Text(
                    'Informe ou extraia os valores de ao menos 1 mês para visualizar o gráfico comparativo.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            else ...[
              SizedBox(
                height: 196,
                child: BarChart(
                  BarChartData(
                    maxY: barAxis.maxY,
                    gridData: FlGridData(
                      show: true,
                      horizontalInterval: barAxis.interval,
                    ),
                    borderData: FlBorderData(show: false),
                    barTouchData: BarTouchData(
                      touchTooltipData: BarTouchTooltipData(
                        getTooltipItem: (group, _, rod, rodIdx) {
                          final mk = months[group.x.toInt()];
                          final lbl = CongregationAccountsState.monthLabel(mk);
                          final kind = rodIdx == 0
                              ? 'Recebimentos'
                              : 'Despesas';
                          final cents = (rod.toY * 100).round();
                          return BarTooltipItem(
                            '$lbl\n$kind: ${CongregationAccountsState.formatBrl(cents)}',
                            const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          );
                        },
                      ),
                    ),
                    extraLinesData: ExtraLinesData(
                      horizontalLines: [
                        if (saldoLimite > 0)
                          HorizontalLine(
                            y: saldoLimite,
                            color: const Color(0xFFEAB308),
                            strokeWidth: 2,
                            dashArray: [6, 4],
                            label: HorizontalLineLabel(
                              show: true,
                              alignment: Alignment.topRight,
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFEAB308),
                              ),
                              labelResolver: (_) =>
                                  'Limite ${CongregationAccountsState.formatBrl(state.effectiveSaldoLimiteCents)}',
                            ),
                          ),
                      ],
                    ),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 48,
                          interval: barAxis.interval,
                          getTitlesWidget: (v, _) => Text(
                            _formatAxisLabel(v),
                            style: const TextStyle(fontSize: 10),
                          ),
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 22,
                          getTitlesWidget: (idx, _) {
                            final i = idx.toInt();
                            if (i < 0 || i >= months.length) {
                              return const SizedBox.shrink();
                            }
                            final parts = CongregationAccountsState.monthLabel(
                              months[i],
                            ).split('/');
                            final lbl = yearsSpan > 1 && parts.length == 2
                                ? '${parts[0]}/${parts[1].substring(parts[1].length - 2)}'
                                : parts.first;
                            return Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                lbl,
                                style: const TextStyle(fontSize: 9.5),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    barGroups: [
                      for (int i = 0; i < months.length; i++)
                        _buildGroup(i, state.monthlyLedgers[months[i]]),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 128,
                child: LineChart(
                  LineChartData(
                    minX: 0,
                    maxX: (months.length - 1).toDouble(),
                    minY: 0,
                    maxY: lineAxis.maxY,
                    gridData: FlGridData(
                      show: true,
                      horizontalInterval: lineAxis.interval,
                    ),
                    borderData: FlBorderData(show: false),
                    rangeAnnotations: RangeAnnotations(
                      horizontalRangeAnnotations: [
                        if (min2x > 0 && max3x > min2x)
                          HorizontalRangeAnnotation(
                            y1: min2x,
                            y2: math.min(max3x, lineAxis.maxY),
                            color: const Color(0xFFEAB308)
                                .withValues(alpha: 0.12),
                          ),
                      ],
                    ),
                    lineTouchData: LineTouchData(
                      touchTooltipData: LineTouchTooltipData(
                        getTooltipItems: (spots) => [
                          for (final s in spots)
                            LineTooltipItem(
                              '${CongregationAccountsState.monthLabel(months[s.x.toInt()])}\n'
                              '${s.bar.color == const Color(0xFF2563EB) ? 'Extrato' : 'S-26/S-30'}: '
                              '${CongregationAccountsState.formatBrl((s.y * 100).round())}',
                              const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),
                    extraLinesData: ExtraLinesData(
                      horizontalLines: [
                        if (saldoLimite > 0)
                          HorizontalLine(
                            y: saldoLimite,
                            color: const Color(0xFFEAB308),
                            strokeWidth: 1.8,
                            dashArray: [6, 4],
                          ),
                      ],
                    ),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 48,
                          interval: lineAxis.interval,
                          getTitlesWidget: (v, _) => Text(
                            _formatAxisLabel(v),
                            style: const TextStyle(fontSize: 10),
                          ),
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 20,
                          interval: 1,
                          getTitlesWidget: (idx, _) {
                            final i = idx.toInt();
                            if (i < 0 || i >= months.length) {
                              return const SizedBox.shrink();
                            }
                            final lbl = CongregationAccountsState.monthLabel(
                              months[i],
                            ).split('/').first;
                            return Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(
                                lbl,
                                style: const TextStyle(fontSize: 9.5),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    lineBarsData: [
                      if (bookSpots.isNotEmpty)
                        LineChartBarData(
                          isCurved: false,
                          color: const Color(0xFF14B8A6),
                          barWidth: 2.2,
                          dotData: const FlDotData(show: true),
                          spots: bookSpots,
                        ),
                      if (extratoSpots.isNotEmpty)
                        LineChartBarData(
                          isCurved: false,
                          color: const Color(0xFF2563EB),
                          barWidth: 2.5,
                          dotData: const FlDotData(show: true),
                          spots: extratoSpots,
                        ),
                    ],
                  ),
                ),
              ),
              if (extratoSpots.isEmpty && bookSpots.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Exibindo saldo contábil (S-26/S-30) enquanto os extratos bancários não são informados.',
                    style: TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  BarChartGroupData _buildGroup(int idx, CongregationMonthlyLedger? l) {
    final rec = (l?.totalRecebimentosCents ?? 0) / 100.0;
    final exp = (l?.despesasRegularesCents ?? 0) / 100.0;
    return BarChartGroupData(
      x: idx,
      barsSpace: 2,
      barRods: [
        BarChartRodData(
          toY: rec,
          color: const Color(0xFF16A34A),
          width: 6,
          borderRadius: BorderRadius.circular(2),
        ),
        BarChartRodData(
          toY: exp,
          color: const Color(0xFFEA580C),
          width: 6,
          borderRadius: BorderRadius.circular(2),
        ),
      ],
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
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 11)),
      ],
    );
  }
}
