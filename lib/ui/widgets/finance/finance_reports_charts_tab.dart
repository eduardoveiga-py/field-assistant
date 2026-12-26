import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../core/app_theme.dart';
import '../../../finance/finance_models.dart';
import 'finance_visual_helpers.dart';

/// Aba executiva de **Balancete Contábil, Relatórios e Gráficos Interativos (`fl_chart`)**:
/// - Balancete completo (Sobra Anterior + Entradas - Fixos/Variáveis/Cartões = Sobra Final)
/// - Gráfico Donut interativo de Gastos por Categoria com metas/orçamentos
/// - Gráfico de Barras Entradas × Saídas (janela histórica & futura)
/// - Gráfico de Linha de Evolução de Saldo Transportado (Carryover ±12 meses)
class FinanceReportsChartsTab extends StatefulWidget {
  final FinanceLedger ledger;
  final FinanceMonthBalanceSheet selectedSheet;
  final List<FinanceMonthBalanceSheet> horizon;
  final bool maskValues;
  final VoidCallback onExportPdf;
  final ValueChanged<String> onFilterByCategory;

  const FinanceReportsChartsTab({
    super.key,
    required this.ledger,
    required this.selectedSheet,
    required this.horizon,
    required this.maskValues,
    required this.onExportPdf,
    required this.onFilterByCategory,
  });

  @override
  State<FinanceReportsChartsTab> createState() =>
      _FinanceReportsChartsTabState();
}

class _FinanceReportsChartsTabState extends State<FinanceReportsChartsTab> {
  int _touchedPieIndex = -1;
  bool _showFullWindow =
      false; // false = 7 meses ao redor do selecionado; true = 13 meses

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheet = widget.selectedSheet;
    final cats = sheet.categoryBreakdown;

    final chartWindow = _computeChartWindow();
    final restCents = cats.length > 8
        ? cats.skip(8).fold<int>(0, (s, c) => s + c.totalCents)
        : 0;
    final activeIsOthers = cats.length > 8 && _touchedPieIndex == 8;
    final activeCat =
        (!activeIsOthers &&
            _touchedPieIndex >= 0 &&
            _touchedPieIndex < cats.length)
        ? cats[_touchedPieIndex]
        : null;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 92),
      children: [
        // 1. BALANCETE CONTÁBIL MENSAL
        Card(
          elevation: 1.5,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.account_balance_wallet_outlined,
                      color: AppTheme.primaryBlue,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Balancete Contábil · ${sheet.label}',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'Demonstração completa do que sobrou antes, o que entra e o que sai no mês',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: isDark
                                  ? Colors.grey.shade400
                                  : Colors.grey.shade600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('btn_export_balancete_pdf'),
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
                      label: const Text('PDF'),
                      onPressed: widget.onExportPdf,
                    ),
                  ],
                ),
                const Divider(height: 20),
                _balanceteLine(
                  label: '(+) Sobra do Mês Anterior (Carryover)',
                  sublabel:
                      'Saldo transportado para iniciar ${sheet.shortLabel}',
                  amountCents: sheet.openingBalanceCents,
                  color: AppTheme.primaryBlue,
                  isBold: true,
                ),
                const SizedBox(height: 8),
                _balanceteLine(
                  label: '(+) Entradas Confirmadas & Previstas',
                  sublabel:
                      'Recebido: ${FinanceFormatters.brl(sheet.realizedIncomeCents, masked: widget.maskValues)} · Previsto: ${FinanceFormatters.brl(sheet.expectedIncomeCents, masked: widget.maskValues)}',
                  amountCents: sheet.totalIncomeCents,
                  color: const Color(0xFF0D9488),
                  prefix: '+ ',
                ),
                const SizedBox(height: 8),
                _balanceteLine(
                  label: '(-) Saídas Efetivadas (Pagas em Conta)',
                  sublabel: 'Despesas já pagas e debitadas no mês',
                  amountCents: sheet.realizedExpenseCents,
                  color: const Color(0xFFBE123C),
                  prefix: '- ',
                ),
                const SizedBox(height: 8),
                _balanceteLine(
                  label: '(-) Contas Pendentes & Assinaturas Previstas',
                  sublabel:
                      'Agendadas: ${FinanceFormatters.brl(sheet.pendingExpenseNonCardCents, masked: widget.maskValues)} · Recorrências: ${FinanceFormatters.brl(sheet.projectedRecurringExpenseCents, masked: widget.maskValues)}',
                  amountCents:
                      sheet.pendingExpenseNonCardCents +
                      sheet.projectedRecurringExpenseCents,
                  color: const Color(0xFFEA580C),
                  prefix: '- ',
                ),
                if (sheet.creditCardBillsCents > 0 ||
                    sheet.cardBills.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _balanceteLine(
                    label:
                        '(-) Faturas / Parcelas de Cartão (${sheet.cardBills.length})',
                    sublabel: 'Cartões com vencimento neste mês',
                    amountCents: sheet.creditCardBillsCents,
                    color: const Color(0xFF7C3AED),
                    prefix: '- ',
                  ),
                ],
                const SizedBox(height: 8),
                _balanceteLine(
                  label: '(=) Total de Saídas do Mês',
                  sublabel:
                      'Essenciais: ${FinanceFormatters.brl(sheet.fixedExpenseCents, masked: widget.maskValues)} · Variáveis: ${FinanceFormatters.brl(sheet.variableExpenseCents, masked: widget.maskValues)}',
                  amountCents: sheet.totalExpenseCents,
                  color: const Color(0xFFBE123C),
                  prefix: '- ',
                  isBold: true,
                ),
                const Divider(height: 22),
                _balanceteLine(
                  label:
                      '(=) Resultado do Mês (${sheet.netResultCents >= 0 ? 'Superávit' : 'Déficit'})',
                  sublabel:
                      'Taxa de poupança do mês: ${sheet.savingsRatePct.toStringAsFixed(1)}%',
                  amountCents: sheet.netResultCents,
                  color: sheet.netResultCents >= 0
                      ? const Color(0xFF0D9488)
                      : Colors.redAccent,
                  isBold: true,
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: sheet.closingBalanceCents >= 0
                        ? const Color(0xFF0D9488).withValues(alpha: 0.1)
                        : Colors.redAccent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: sheet.closingBalanceCents >= 0
                          ? const Color(0xFF0D9488).withValues(alpha: 0.35)
                          : Colors.redAccent,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          '(=) Saldo Final Estimado p/ Próximo Mês',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                      Text(
                        FinanceFormatters.brl(
                          sheet.closingBalanceCents,
                          masked: widget.maskValues,
                        ),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 17,
                          color: sheet.closingBalanceCents >= 0
                              ? const Color(0xFF0D9488)
                              : Colors.redAccent,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // 2. PIZZA INTERATIVA DE GASTOS POR CATEGORIA + ORÇAMENTOS
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Distribuição de Gastos & Metas · ${sheet.label}',
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Toque em uma fatia do gráfico ou na categoria para filtrar o extrato',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                  ),
                ),
                const SizedBox(height: 12),
                if (cats.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: Text('Sem despesas contabilizadas neste mês.'),
                    ),
                  )
                else ...[
                  SizedBox(
                    height: 220,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        PieChart(
                          PieChartData(
                            sectionsSpace: 2.5,
                            centerSpaceRadius: 56,
                            pieTouchData: PieTouchData(
                              touchCallback: (event, response) {
                                if (!event.isInterestedForInteractions ||
                                    response == null ||
                                    response.touchedSection == null) {
                                  return;
                                }
                                final idx = response
                                    .touchedSection!
                                    .touchedSectionIndex;
                                setState(() {
                                  _touchedPieIndex = (_touchedPieIndex == idx)
                                      ? -1
                                      : idx;
                                });
                              },
                            ),
                            sections: [
                              for (var i = 0; i < cats.length && i < 8; i++)
                                () {
                                  final c = cats[i];
                                  final isTouched = i == _touchedPieIndex;
                                  return PieChartSectionData(
                                    value: c.totalCents.toDouble(),
                                    color: c.meta.color,
                                    radius: isTouched ? 62 : 52,
                                    title: c.sharePct >= 6
                                        ? '${c.sharePct.round()}%'
                                        : '',
                                    titleStyle: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  );
                                }(),
                              if (cats.length > 8)
                                () {
                                  final restCents = cats
                                      .skip(8)
                                      .fold<int>(0, (s, c) => s + c.totalCents);
                                  final restPct = sheet.totalExpenseCents <= 0
                                      ? 0.0
                                      : (restCents / sheet.totalExpenseCents) *
                                            100.0;
                                  final isTouched = _touchedPieIndex == 8;
                                  return PieChartSectionData(
                                    value: restCents.toDouble(),
                                    color: Colors.blueGrey,
                                    radius: isTouched ? 62 : 52,
                                    title: restPct >= 6
                                        ? '${restPct.round()}%'
                                        : '',
                                    titleStyle: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  );
                                }(),
                            ],
                          ),
                        ),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              activeIsOthers
                                  ? 'Outras (${cats.length - 8})'
                                  : (activeCat != null
                                        ? activeCat.categoryName
                                              .split('/')
                                              .first
                                        : 'Total Saídas'),
                              style: TextStyle(
                                fontSize: 10.5,
                                color: isDark
                                    ? Colors.grey.shade300
                                    : Colors.grey.shade600,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              FinanceFormatters.brl(
                                activeIsOthers
                                    ? restCents
                                    : (activeCat != null
                                          ? activeCat.totalCents
                                          : sheet.totalExpenseCents),
                                masked: widget.maskValues,
                              ),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13.5,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final c in cats)
                    InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => widget.onFilterByCategory(c.categoryName),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 6,
                          horizontal: 4,
                        ),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                FinanceCategoryAvatar(
                                  category: c.meta,
                                  size: 36,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        c.categoryName,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13,
                                        ),
                                      ),
                                      Text(
                                        [
                                          '${c.sharePct.toStringAsFixed(1)}% do mês',
                                          if (c.pendingCents > 0)
                                            'Previsto: ${FinanceFormatters.brl(c.pendingCents, masked: widget.maskValues)}',
                                          if (c.hasBudget)
                                            'Teto: ${FinanceFormatters.brl(c.budgetCents, masked: widget.maskValues)}',
                                        ].join(' · '),
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: c.isOverBudget
                                              ? Colors.redAccent
                                              : (isDark
                                                    ? Colors.grey.shade400
                                                    : Colors.grey.shade600),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      FinanceFormatters.brl(
                                        c.totalCents,
                                        masked: widget.maskValues,
                                      ),
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: c.isOverBudget
                                            ? Colors.redAccent
                                            : null,
                                      ),
                                    ),
                                    if (c.isOverBudget)
                                      const Text(
                                        'Acima do orçamento',
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: Colors.redAccent,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: c.hasBudget
                                    ? c.budgetUsageRatio.clamp(0.0, 1.0)
                                    : (c.sharePct / 100.0).clamp(0.0, 1.0),
                                minHeight: 5,
                                color: c.isOverBudget
                                    ? Colors.redAccent
                                    : c.meta.color,
                                backgroundColor: c.meta.color.withValues(
                                  alpha: 0.14,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const Divider(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Total distribuído no mês',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        FinanceFormatters.brl(
                          cats.fold<int>(0, (s, c) => s + c.totalCents),
                          masked: widget.maskValues,
                        ),
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13.5,
                          color: Color(0xFFBE123C),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // 3. GRÁFICO DE BARRAS: ENTRADAS × SAÍDAS AO LONGO DOS MESES
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Comparativo Entradas × Saídas',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'Inclui receitas futuras, assinaturas e faturas de cartão',
                            style: TextStyle(fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('7m')),
                        ButtonSegment(value: true, label: Text('13m')),
                      ],
                      selected: {_showFullWindow},
                      onSelectionChanged: (v) =>
                          setState(() => _showFullWindow = v.first),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Row(
                  children: [
                    _LegendDot(color: Color(0xFF0D9488), label: 'Entradas'),
                    SizedBox(width: 14),
                    _LegendDot(color: Color(0xFFBE123C), label: 'Saídas'),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 205,
                  child: BarChart(
                    BarChartData(
                      gridData: const FlGridData(show: true),
                      borderData: FlBorderData(show: false),
                      barTouchData: BarTouchData(
                        enabled: true,
                        touchTooltipData: BarTouchTooltipData(
                          getTooltipItem: (group, groupIdx, rod, rodIdx) {
                            final item = chartWindow[group.x.toInt()];
                            final label = rodIdx == 0 ? 'Entradas' : 'Saídas';
                            final cents = rodIdx == 0
                                ? item.totalIncomeCents
                                : item.totalExpenseCents;
                            return BarTooltipItem(
                              '${item.shortLabel}\n$label: ${FinanceFormatters.brl(cents, masked: widget.maskValues)}',
                              const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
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
                            reservedSize: 24,
                            getTitlesWidget: (val, meta) {
                              final idx = val.toInt();
                              if (idx < 0 || idx >= chartWindow.length) {
                                return const SizedBox.shrink();
                              }
                              final item = chartWindow[idx];
                              final isSel =
                                  item.year == sheet.year &&
                                  item.month == sheet.month;
                              return SideTitleWidget(
                                meta: meta,
                                space: 4,
                                child: Text(
                                  item.shortLabel,
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: isSel
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                    color: isSel ? AppTheme.primaryBlue : null,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      barGroups: [
                        for (var i = 0; i < chartWindow.length; i++)
                          BarChartGroupData(
                            x: i,
                            barsSpace: 3,
                            barRods: [
                              BarChartRodData(
                                toY: chartWindow[i].totalIncomeCents / 100.0,
                                width: _showFullWindow ? 7 : 11,
                                color: const Color(0xFF0D9488),
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(3),
                                ),
                              ),
                              BarChartRodData(
                                toY: chartWindow[i].totalExpenseCents / 100.0,
                                width: _showFullWindow ? 7 : 11,
                                color: const Color(0xFFBE123C),
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(3),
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
          ),
        ),
        const SizedBox(height: 14),

        // 4. EVOLUÇÃO DA SOBRA ACUMULADA (±12 MESES)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Curva de Sobra Acumulada (±1 Ano)',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text(
                  'Evolução do patrimônio líquido mensal considerando sobra anterior',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 185,
                  child: LineChart(
                    LineChartData(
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
                            interval: 4,
                            reservedSize: 22,
                            getTitlesWidget: (v, meta) {
                              final idx = v.toInt();
                              if (idx < 0 || idx >= widget.horizon.length) {
                                return const SizedBox.shrink();
                              }
                              return SideTitleWidget(
                                meta: meta,
                                space: 4,
                                child: Text(
                                  widget.horizon[idx].shortLabel,
                                  style: const TextStyle(fontSize: 9.5),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      lineBarsData: [
                        LineChartBarData(
                          isCurved: true,
                          barWidth: 3,
                          color: AppTheme.primaryBlue,
                          dotData: const FlDotData(show: false),
                          belowBarData: BarAreaData(
                            show: true,
                            color: AppTheme.primaryBlue.withValues(alpha: 0.14),
                          ),
                          spots: [
                            for (var i = 0; i < widget.horizon.length; i++)
                              FlSpot(
                                i.toDouble(),
                                widget.horizon[i].closingBalanceCents / 100.0,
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
      ],
    );
  }

  List<FinanceMonthBalanceSheet> _computeChartWindow() {
    final targetCount = _showFullWindow ? 13 : 7;
    if (widget.horizon.length <= targetCount) return widget.horizon;
    final selIdx = widget.horizon.indexWhere(
      (s) =>
          s.year == widget.selectedSheet.year &&
          s.month == widget.selectedSheet.month,
    );
    final center = selIdx >= 0 ? selIdx : widget.horizon.length ~/ 2;
    var start = center - (targetCount ~/ 2);
    if (start < 0) start = 0;
    var end = start + targetCount;
    if (end > widget.horizon.length) {
      end = widget.horizon.length;
      start = (end - targetCount).clamp(0, widget.horizon.length);
    }
    return widget.horizon.sublist(start, end);
  }

  Widget _balanceteLine({
    required String label,
    required String sublabel,
    required int amountCents,
    required Color color,
    String prefix = '',
    bool isBold = false,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
                ),
              ),
              Text(
                sublabel,
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '$prefix${FinanceFormatters.brl(amountCents, masked: widget.maskValues)}',
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
            color: color,
          ),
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
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(label, style: const TextStyle(fontSize: 11.5)),
      ],
    );
  }
}
