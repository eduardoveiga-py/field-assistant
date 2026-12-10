import 'package:flutter/material.dart';

import '../../../core/app_theme.dart';
import '../../../finance/finance_models.dart';

/// Barra interativa de navegação temporal (±12 meses = 25 meses) mostrando
/// rapidamente saldo projetado/status de cada mês e botão direto para o mês atual.
class FinanceMonthNavigator extends StatelessWidget {
  final List<FinanceMonthBalanceSheet> horizon;
  final int selectedYear;
  final int selectedMonth;
  final bool maskValues;
  final ValueChanged<(int year, int month)> onSelectMonth;
  final VoidCallback onJumpToCurrentMonth;

  const FinanceMonthNavigator({
    super.key,
    required this.horizon,
    required this.selectedYear,
    required this.selectedMonth,
    required this.maskValues,
    required this.onSelectMonth,
    required this.onJumpToCurrentMonth,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selectedIdx = horizon.indexWhere(
      (s) => s.year == selectedYear && s.month == selectedMonth,
    );
    final currentIdx = horizon.indexWhere((s) => s.isCurrentMonth);
    final activeSheet = selectedIdx >= 0
        ? horizon[selectedIdx]
        : horizon.firstOrNull;
    final canPrev = selectedIdx > 0;
    final canNext = selectedIdx >= 0 && selectedIdx < horizon.length - 1;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        border: Border(
          bottom: BorderSide(
            color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
          ),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton(
                key: const Key('btn_finance_prev_month'),
                tooltip: 'Mês anterior',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.chevron_left_rounded),
                onPressed: canPrev
                    ? () {
                        final prev = horizon[selectedIdx - 1];
                        onSelectMonth((prev.year, prev.month));
                      }
                    : null,
              ),
              Expanded(
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          activeSheet?.label ??
                              FinanceFormatters.monthYearLabel(
                                selectedYear,
                                selectedMonth,
                              ),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (activeSheet != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: activeSheet.isCurrentMonth
                                  ? AppTheme.primaryBlue.withValues(alpha: 0.14)
                                  : (activeSheet.isFutureMonth
                                        ? Colors.amber.withValues(alpha: 0.16)
                                        : Colors.grey.withValues(alpha: 0.15)),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              activeSheet.isCurrentMonth
                                  ? 'Mês Atual'
                                  : (activeSheet.isFutureMonth
                                        ? 'Planejamento'
                                        : 'Histórico'),
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: activeSheet.isCurrentMonth
                                    ? AppTheme.primaryBlue
                                    : (activeSheet.isFutureMonth
                                          ? Colors.amber.shade800
                                          : Colors.grey.shade600),
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (activeSheet != null)
                      Text(
                        'Veio do ant.: ${FinanceFormatters.brl(activeSheet.openingBalanceCents, masked: maskValues)}  •  Sobra final: ${FinanceFormatters.brl(activeSheet.closingBalanceCents, masked: maskValues)}',
                        style: TextStyle(
                          fontSize: 11,
                          color: activeSheet.closingBalanceCents < 0
                              ? Colors.redAccent
                              : (isDark
                                    ? Colors.grey.shade300
                                    : Colors.grey.shade700),
                          fontWeight: FontWeight.w500,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              if (currentIdx >= 0 && selectedIdx != currentIdx)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: ActionChip(
                    label: const Text('Hoje', style: TextStyle(fontSize: 11)),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onPressed: onJumpToCurrentMonth,
                  ),
                ),
              IconButton(
                key: const Key('btn_finance_next_month'),
                tooltip: 'Próximo mês',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.chevron_right_rounded),
                onPressed: canNext
                    ? () {
                        final next = horizon[selectedIdx + 1];
                        onSelectMonth((next.year, next.month));
                      }
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 32,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: horizon.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (ctx, idx) {
                final item = horizon[idx];
                final isSelected =
                    item.year == selectedYear && item.month == selectedMonth;
                final hasActivity =
                    item.totalIncomeCents > 0 || item.totalExpenseCents > 0;
                final statusDotColor = item.endsNegative
                    ? Colors.redAccent
                    : (item.netResultCents > 0
                          ? const Color(0xFF10B981)
                          : (hasActivity ? Colors.blueAccent : null));

                return ChoiceChip(
                  selected: isSelected,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (statusDotColor != null) ...[
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: isSelected ? Colors.white : statusDotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                      ],
                      Text(
                        item.shortLabel,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: item.isCurrentMonth || isSelected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                  onSelected: (_) => onSelectMonth((item.year, item.month)),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
