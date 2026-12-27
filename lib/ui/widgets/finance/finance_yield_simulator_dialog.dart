import 'package:flutter/material.dart';

import '../../../finance/finance_currency_input_formatter.dart';
import '../../../finance/finance_models.dart';
import '../../../finance/finance_yield_simulator.dart';
import '../managed_text_controllers.dart';

/// Abre o simulador interativo de rendimento diário (foco padrão em
/// Cofrinho / Conta Mercado Pago a 120% do CDI com regra do teto de R$ 10.000,00).
Future<void> showFinanceYieldSimulatorDialog({
  required BuildContext context,
  int initialPrincipalCents = 100000,
  int initialMonthlyContributionCents = 0,
  double initialCdiMultiplierPercent =
      FinanceYieldSimulator.mercadoPagoCdiPercent,
  bool initialApplyMercadoPagoTierCap = true,
  String? sourceLabel,
}) async {
  await showDialog<void>(
    context: context,
    builder: (dCtx) {
      var cdiAnnualText = FinanceYieldSimulator.defaultAnnualCdiPercent
          .toStringAsFixed(2)
          .replaceAll('.', ',');
      var cdiMult = initialCdiMultiplierPercent;
      var applyMpCap = initialApplyMercadoPagoTierCap;
      var deductTaxes = true;
      var calendarDays = 365;

      return ManagedTextControllers(
        initialTexts: [
          BrazilCurrencyInputFormatter.formatCentsForInput(
            initialPrincipalCents,
          ),
          BrazilCurrencyInputFormatter.formatCentsForInput(
            initialMonthlyContributionCents,
          ),
          cdiAnnualText,
          cdiMult.toStringAsFixed(0),
        ],
        builder: (dCtx, ctrls) => StatefulBuilder(
          builder: (dCtx, setDState) {
            final principalCents = FinanceFormatters.parseCents(ctrls[0].text);
            final monthlyCents = FinanceFormatters.parseCents(ctrls[1].text);
            final parsedAnnual =
                double.tryParse(ctrls[2].text.trim().replaceAll(',', '.')) ??
                FinanceYieldSimulator.defaultAnnualCdiPercent;
            final parsedMult =
                double.tryParse(ctrls[3].text.trim().replaceAll(',', '.')) ??
                cdiMult;

            final sim = FinanceYieldSimulator.simulate(
              principalCents: principalCents,
              monthlyContributionCents: monthlyCents,
              annualCdiPercent: parsedAnnual,
              cdiMultiplierPercent: parsedMult,
              calendarDays: calendarDays,
              applyMercadoPagoTierCap: applyMpCap,
              deductTaxes: deductTaxes,
            );
            final milestones = FinanceYieldSimulator.buildMilestones(
              principalCents: principalCents,
              monthlyContributionCents: monthlyCents,
              annualCdiPercent: parsedAnnual,
              cdiMultiplierPercent: parsedMult,
              applyMercadoPagoTierCap: applyMpCap,
              deductTaxes: deductTaxes,
            );

            final cs = Theme.of(dCtx).colorScheme;
            final exceedsMpCap =
                applyMpCap &&
                principalCents > FinanceYieldSimulator.mercadoPagoTierCapCents;

            return AlertDialog(
              title: Row(
                children: [
                  Icon(Icons.trending_up_rounded, color: cs.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      sourceLabel == null || sourceLabel.trim().isEmpty
                          ? 'Simulador de Rendimento Diário (CDI)'
                          : 'Rendimento Diário · $sourceLabel',
                      style: const TextStyle(fontSize: 18),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 520,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        key: const Key('field_yield_principal'),
                        controller: ctrls[0],
                        keyboardType: TextInputType.number,
                        inputFormatters: const [BrazilCurrencyInputFormatter()],
                        onChanged: (_) => setDState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Valor inicial aplicado (R\$) *',
                          prefixText: 'R\$ ',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        key: const Key('field_yield_monthly'),
                        controller: ctrls[1],
                        keyboardType: TextInputType.number,
                        inputFormatters: const [BrazilCurrencyInputFormatter()],
                        onChanged: (_) => setDState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Aporte mensal opcional (R\$)',
                          prefixText: 'R\$ ',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const Key('field_yield_cdi_annual'),
                              controller: ctrls[2],
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              onChanged: (_) => setDState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'CDI anual (%)',
                                helperText: 'Base dez/2026: 13,65%',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              key: const Key('field_yield_cdi_multiplier'),
                              controller: ctrls[3],
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              onChanged: (v) {
                                final parsed = double.tryParse(
                                  v.trim().replaceAll(',', '.'),
                                );
                                if (parsed != null) {
                                  cdiMult = parsed;
                                }
                                setDState(() {});
                              },
                              decoration: const InputDecoration(
                                labelText: '% do CDI',
                                helperText: 'Mercado Pago: 120%',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final pct in const [100.0, 105.0, 115.0, 120.0])
                            ChoiceChip(
                              label: Text(
                                pct == 120.0
                                    ? '120% CDI (Mercado Pago)'
                                    : '${pct.toInt()}% CDI',
                                style: const TextStyle(fontSize: 12),
                              ),
                              selected: (parsedMult - pct).abs() < 0.05,
                              onSelected: (_) {
                                setDState(() {
                                  cdiMult = pct;
                                  ctrls[3].text = pct.toStringAsFixed(0);
                                  applyMpCap = pct >= 115.0;
                                });
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text(
                          'Aplicar teto Mercado Pago Meli+ (R\$ 10.000)',
                          style: TextStyle(fontSize: 13),
                        ),
                        subtitle: const Text(
                          '120% CDI até R\$ 10 mil; excedente rende 100% do CDI',
                          style: TextStyle(fontSize: 11),
                        ),
                        value: applyMpCap,
                        onChanged: (v) => setDState(() => applyMpCap = v),
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text(
                          'Descontar IOF (<30 dias) e IR regressivo (22,5%–15%)',
                          style: TextStyle(fontSize: 13),
                        ),
                        value: deductTaxes,
                        onChanged: (v) => setDState(() => deductTaxes = v),
                      ),
                      if (exceedsMpCap)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.amber.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Colors.amber.withValues(alpha: 0.45),
                            ),
                          ),
                          child: const Text(
                            'Valor acima de R\$ 10.000,00: os primeiros R\$ 10 mil '
                            'rendem à taxa promocional e o excedente rende 100% do CDI.',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      const SizedBox(height: 4),
                      const Text(
                        'Prazo da simulação:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final d in const [1, 7, 30, 90, 180, 365, 730])
                            ChoiceChip(
                              label: Text(
                                d == 1
                                    ? '1 dia'
                                    : d == 365
                                    ? '1 ano'
                                    : d == 730
                                    ? '2 anos'
                                    : '$d dias',
                                style: const TextStyle(fontSize: 12),
                              ),
                              selected: calendarDays == d,
                              onSelected: (_) =>
                                  setDState(() => calendarDays = d),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Container(
                        key: const Key('panel_yield_summary'),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: cs.primaryContainer.withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: cs.primary.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _YieldRow(
                              label: 'Rendimento por dia útil (bruto)',
                              value: FinanceFormatters.brl(
                                sim.dailyGrossYieldCents,
                              ),
                            ),
                            _YieldRow(
                              label: 'Rendimento 30d / mês (~21 dias úteis)',
                              value:
                                  '${FinanceFormatters.brl(sim.monthlyGrossYieldCents)} bruto · '
                                  '${FinanceFormatters.brl(sim.monthlyNetYieldCents)} líq.',
                            ),
                            const Divider(height: 14),
                            _YieldRow(
                              label: 'Total aplicado (${sim.calendarDays}d)',
                              value: FinanceFormatters.brl(
                                sim.totalInvestedCents,
                              ),
                            ),
                            _YieldRow(
                              label: 'Lucro bruto (${sim.businessDays} DU)',
                              value: FinanceFormatters.brl(
                                sim.grossProfitCents,
                              ),
                              valueColor: Colors.green.shade700,
                            ),
                            if (deductTaxes) ...[
                              _YieldRow(
                                label:
                                    'IOF (${sim.iofRatePercent.toStringAsFixed(0)}%)',
                                value:
                                    '- ${FinanceFormatters.brl(sim.iofCents)}',
                                valueColor: Colors.orange.shade800,
                              ),
                              _YieldRow(
                                label:
                                    'IR fonte (${sim.irRatePercent.toStringAsFixed(1)}%)',
                                value:
                                    '- ${FinanceFormatters.brl(sim.irCents)}',
                                valueColor: Colors.orange.shade800,
                              ),
                            ],
                            _YieldRow(
                              label: 'Lucro líquido estimado',
                              value: FinanceFormatters.brl(sim.netProfitCents),
                              bold: true,
                              valueColor: Colors.green.shade800,
                            ),
                            _YieldRow(
                              label: 'Saldo final líquido',
                              value: FinanceFormatters.brl(
                                sim.netFinalBalanceCents,
                              ),
                              bold: true,
                            ),
                            Text(
                              'Taxa efetiva anual bruta: '
                              '${sim.effectiveAnnualGrossPercent.toStringAsFixed(2).replaceAll('.', ',')}% a.a.',
                              style: TextStyle(
                                fontSize: 11,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Projeção em marcos (base 252 dias úteis/ano):',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final m in milestones)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 64,
                                child: Text(
                                  m.calendarDays == 1
                                      ? '1 dia'
                                      : m.calendarDays == 365
                                      ? '1 ano'
                                      : m.calendarDays == 730
                                      ? '2 anos'
                                      : '${m.calendarDays}d',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  '+${FinanceFormatters.brl(m.netProfitCents)} líq.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.green.shade800,
                                  ),
                                ),
                              ),
                              Text(
                                FinanceFormatters.brl(m.netFinalBalanceCents),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.pop(dCtx),
                  child: const Text('Fechar'),
                ),
              ],
            );
          },
        ),
      );
    },
  );
}

class _YieldRow extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;
  final Color? valueColor;

  const _YieldRow({
    required this.label,
    required this.value,
    this.bold = false,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}
