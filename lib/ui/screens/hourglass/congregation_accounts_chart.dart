import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../hourglass/congregation_accounts_models.dart';

/// Gráfico comparativo de 12 meses para Contas da Congregação (S-27b):
/// - Barras verdes: Recebimentos (`O + C + CE + J`)
/// - Barras coral/âmbar: Despesas regulares (`D + G`, sem `GP` § 10)
/// - Linha azul: Saldo Extrato mensal vs linha tracejada do **Saldo Limite (§ 8)**
class CongregationAccounts12mChart extends StatelessWidget {
  final CongregationAccountsState state;

  const CongregationAccounts12mChart({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final months = state.last12Months.reversed.toList();
    final saldoLimite = state.effectiveSaldoLimiteCents / 100.0;

    double maxVal = saldoLimite > 0 ? saldoLimite : 500;
    bool hasAny = false;
    for (final mk in months) {
      final l = state.monthlyLedgers[mk];
      if (l == null || !l.hasAnyValue) continue;
      hasAny = true;
      maxVal = math.max(maxVal, l.totalRecebimentosCents / 100.0);
      maxVal = math.max(maxVal, l.despesasRegularesCents / 100.0);
      maxVal = math.max(maxVal, l.saldoExtratoBancarioCents / 100.0);
    }
    final topY = (maxVal * 1.18).ceilToDouble();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.bar_chart_rounded, size: 20),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Comparativo 12 Meses — Recebimentos × Despesas × Saldo Limite',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                    ),
                  ),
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
                height: 190,
                child: BarChart(
                  BarChartData(
                    maxY: topY,
                    gridData: const FlGridData(show: true),
                    borderData: FlBorderData(show: false),
                    extraLinesData: ExtraLinesData(
                      horizontalLines: [
                        if (saldoLimite > 0)
                          HorizontalLine(
                            y: saldoLimite,
                            color: const Color(0xFFEAB308),
                            strokeWidth: 2,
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
                          getTitlesWidget: (v, _) => Text(
                            v >= 1000
                                ? '${(v / 1000).toStringAsFixed(1)}k'
                                : v.toStringAsFixed(0),
                            style: const TextStyle(fontSize: 10),
                          ),
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          getTitlesWidget: (idx, _) {
                            final i = idx.toInt();
                            if (i < 0 || i >= months.length) {
                              return const SizedBox.shrink();
                            }
                            final lbl = CongregationAccountsState.monthLabel(
                              months[i],
                            ).split('/').first;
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
              const SizedBox(height: 10),
              SizedBox(
                height: 110,
                child: LineChart(
                  LineChartData(
                    minY: 0,
                    maxY: topY,
                    gridData: const FlGridData(show: true),
                    borderData: FlBorderData(show: false),
                    extraLinesData: ExtraLinesData(
                      horizontalLines: [
                        if (saldoLimite > 0)
                          HorizontalLine(
                            y: saldoLimite,
                            color: const Color(0xFFEAB308),
                            strokeWidth: 1.5,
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
                          getTitlesWidget: (v, _) => Text(
                            v >= 1000
                                ? '${(v / 1000).toStringAsFixed(1)}k'
                                : v.toStringAsFixed(0),
                            style: const TextStyle(fontSize: 10),
                          ),
                        ),
                      ),
                      bottomTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                    ),
                    lineBarsData: [
                      LineChartBarData(
                        isCurved: true,
                        color: const Color(0xFF2563EB),
                        barWidth: 2.5,
                        dotData: const FlDotData(show: true),
                        spots: [
                          for (int i = 0; i < months.length; i++)
                            FlSpot(
                              i.toDouble(),
                              (state
                                          .monthlyLedgers[months[i]]
                                          ?.saldoExtratoBancarioCents ??
                                      0) /
                                  100.0,
                            ),
                        ],
                      ),
                    ],
                  ),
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
