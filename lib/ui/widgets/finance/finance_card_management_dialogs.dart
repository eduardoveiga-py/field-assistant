import 'package:flutter/material.dart';

import '../../../core/app_theme.dart';
import '../../../finance/finance_card_rates.dart';
import '../../../finance/finance_category_catalog.dart';
import '../../../finance/finance_currency_input_formatter.dart';
import '../../../finance/finance_models.dart';
import '../../../finance/finance_repository.dart';
import '../managed_text_controllers.dart';
import 'finance_visual_helpers.dart';

/// Diálogo reutilizável para escolher o escopo ao editar, alterar status ou
/// excluir um lançamento que pertence a uma série recorrente ou parcelada.
Future<FinanceSeriesScope?> showFinanceSeriesScopeDialog(
  BuildContext context, {
  required String title,
  required String subtitle,
  required FinanceTransaction sample,
  bool isDelete = false,
  bool includeOnlyThis = true,
  bool includePast = true,
}) {
  return showDialog<FinanceSeriesScope>(
    context: context,
    builder: (dCtx) {
      final isInstallment = sample.isInstallment;
      final onlyLabel = isInstallment
          ? 'Apenas esta parcela (${sample.installmentIndex ?? '?'}/${sample.installmentTotal ?? '?'})'
          : 'Apenas este mês (${FinanceFormatters.formatShortDate(sample.dateIso)})';
      final fwdLabel = isInstallment
          ? 'Esta e as próximas parcelas (para frente)'
          : 'Este e os próximos meses (para frente)';
      final backLabel = isInstallment
          ? 'Esta e as parcelas anteriores (para trás)'
          : 'Este e os meses anteriores (para trás)';
      final allLabel = isInstallment
          ? 'Todo o parcelamento (todas as parcelas)'
          : 'Toda a série recorrente (todos os meses)';

      return AlertDialog(
        title: Row(
          children: [
            Icon(
              isDelete ? Icons.delete_sweep_outlined : Icons.repeat_rounded,
              color: isDelete ? Colors.redAccent : AppTheme.primaryBlue,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(title, style: const TextStyle(fontSize: 16.5)),
            ),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(subtitle, style: const TextStyle(fontSize: 12.5)),
                const SizedBox(height: 12),
                if (includeOnlyThis)
                  _scopeTile(
                    context: dCtx,
                    key: const Key('btn_scope_only_this'),
                    icon: Icons.today_outlined,
                    color: AppTheme.primaryBlue,
                    title: onlyLabel,
                    description:
                        'Não altera nem apaga nenhum outro mês ou parcela.',
                    value: FinanceSeriesScope.onlyThis,
                  ),
                _scopeTile(
                  context: dCtx,
                  key: const Key('btn_scope_this_and_future'),
                  icon: Icons.fast_forward_rounded,
                  color: const Color(0xFF0D9488),
                  title: fwdLabel,
                  description: 'Mantém meses/parcelas passados intactos e aplica daqui para frente.',
                  value: FinanceSeriesScope.thisAndFuture,
                ),
                if (includePast)
                  _scopeTile(
                    context: dCtx,
                    key: const Key('btn_scope_this_and_past'),
                    icon: Icons.fast_rewind_rounded,
                    color: const Color(0xFFD97706),
                    title: backLabel,
                    description: 'Aplica deste registro para trás sem mexer nos lançamentos futuros.',
                    value: FinanceSeriesScope.thisAndPast,
                  ),
                _scopeTile(
                  context: dCtx,
                  key: const Key('btn_scope_all_series'),
                  icon: Icons.all_inclusive_rounded,
                  color: isDelete ? Colors.redAccent : const Color(0xFF7C3AED),
                  title: allLabel,
                  description: 'Percorre todos os meses da série (passado, atual e futuro).',
                  value: FinanceSeriesScope.allInSeries,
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
        ],
      );
    },
  );
}

Widget _scopeTile({
  required BuildContext context,
  required Key key,
  required IconData icon,
  required Color color,
  required String title,
  required String description,
  required FinanceSeriesScope value,
}) {
  return Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: ListTile(
      key: key,
      leading: CircleAvatar(
        radius: 18,
        backgroundColor: color.withValues(alpha: 0.14),
        child: Icon(icon, size: 18, color: color),
      ),
      title: Text(
        title,
        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(description, style: const TextStyle(fontSize: 11.5)),
      onTap: () => Navigator.pop(context, value),
    ),
  );
}

/// Diálogo de pagamento **Total** ou **Parcial** de fatura do cartão para abater
/// o saldo da fatura e liberar limite imediatamente na conta selecionada.
Future<bool> showFinanceCardPaymentDialog(
  BuildContext context, {
  required FinanceLedger ledger,
  required FinanceCreditCard card,
  required FinanceRepository repo,
  required int invoiceYear,
  required int invoiceMonth,
  required bool maskValues,
}) async {
  if (ledger.accounts.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Cadastre uma conta bancária antes de pagar ou abater a fatura.',
        ),
      ),
    );
    return false;
  }

  final now = DateTime.now();
  final summary = ledger.cardStatement(card, now);
  final selectedBill = ledger
      .buildMonthBalanceSheet(invoiceYear, invoiceMonth, anchorNow: now)
      .cardBills
      .where((b) => b.card.id == card.id)
      .firstOrNull;
  // Se o mês selecionado está vazio (ex.: Dez/26 já fechado) mas há fatura ativa em
  // aberto (ex.: Jan/27), direciona automaticamente para o ciclo ativo aberto para
  // evitar que o abatimento caia num mês vazio!
  final activeCycleDue = FinanceLedger.cardDueDateForPurchase(card, now);
  final activeBill = ledger
      .buildMonthBalanceSheet(
        activeCycleDue.year,
        activeCycleDue.month,
        anchorNow: now,
      )
      .cardBills
      .where((b) => b.card.id == card.id)
      .firstOrNull;
  final useActiveInstead =
      (selectedBill?.pendingCents ?? 0) <= 0 &&
      (activeBill?.pendingCents ?? 0) > 0;
  var targetYear = useActiveInstead ? activeCycleDue.year : invoiceYear;
  var targetMonth = useActiveInstead ? activeCycleDue.month : invoiceMonth;
  final bill = useActiveInstead ? activeBill : selectedBill;

  final openCycleCents = bill?.pendingCents ?? summary.currentCycleCents;
  final suggestedCents = openCycleCents > 0
      ? openCycleCents
      : (summary.currentCycleCents > 0 ? summary.currentCycleCents : 0);

  var accId =
      (card.linkedAccountId != null &&
          ledger.accounts.any((a) => a.id == card.linkedAccountId))
      ? card.linkedAccountId!
      : ledger.accounts.first.id;
  var isPartialMode = openCycleCents <= 0;
  var partialStrategy = CardPartialPaymentStrategy.advanceOnly;
  var installments = 3;
  var includeLateFees = false;
  var daysLate = 1;
  final monthLabel = FinanceFormatters.monthYearShort(targetYear, targetMonth);

  final ok = await showDialog<bool>(
    context: context,
    builder: (dCtx) => ManagedTextControllers(
      initialTexts: [
        BrazilCurrencyInputFormatter.formatCentsForInput(suggestedCents),
        MercadoPagoCardRates.defaultRevolvingMonthlyPct
            .toStringAsFixed(2)
            .replaceAll('.', ','),
      ],
      builder: (dCtx, ctrls) => StatefulBuilder(
        builder: (dCtx, setDState) {
          final typedCents = FinanceFormatters.parseCents(ctrls[0].text);
          final payCents = isPartialMode ? typedCents : openCycleCents;
          final effectivePay = payCents < 0 ? 0 : payCents;
          final newAvailable = summary.availableLimitCents + effectivePay;
          final remainingBill = (openCycleCents - effectivePay).clamp(
            0,
            1 << 62,
          );
          final ratePct =
              double.tryParse(ctrls[1].text.trim().replaceAll(',', '.')) ??
              (partialStrategy == CardPartialPaymentStrategy.installmentPlan
                  ? MercadoPagoCardRates.defaultInstallmentMonthlyPct
                  : MercadoPagoCardRates.defaultRevolvingMonthlyPct);

          CardFinancingSimulation? financingSim;
          if (isPartialMode && remainingBill > 0) {
            if (partialStrategy == CardPartialPaymentStrategy.revolving) {
              financingSim = MercadoPagoCardRates.simulateRevolving(
                principalCents: remainingBill,
                monthlyRatePct: ratePct,
                includeLateFees: includeLateFees,
                daysLate: daysLate,
              );
            } else if (partialStrategy ==
                CardPartialPaymentStrategy.installmentPlan) {
              financingSim = MercadoPagoCardRates.simulateInstallmentPlan(
                principalCents: remainingBill,
                installments: installments,
                monthlyRatePct: ratePct,
              );
            }
          }

          return AlertDialog(
            title: Text('Pagar / Abater Fatura · ${card.name}'),
            content: SizedBox(
              width: 460,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: (MediaQuery.sizeOf(dCtx).height * 0.72).clamp(
                    240.0,
                    560.0,
                  ),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF7C3AED)
                              .withValues(alpha: 0.09),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: const Color(0xFF7C3AED)
                                .withValues(alpha: 0.30),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Fatura $monthLabel em aberto: ${FinanceFormatters.brl(openCycleCents, masked: maskValues)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13.5,
                              ),
                            ),
                            Text(
                              'Limite disponível atual: ${FinanceFormatters.brl(summary.availableLimitCents, masked: maskValues)} · Ocupado total: ${FinanceFormatters.brl(summary.totalOpenCents, masked: maskValues)}',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      SegmentedButton<bool>(
                        key: const Key('seg_card_payment_mode'),
                        segments: const [
                          ButtonSegment(
                            value: false,
                            label: Text('Pagar Total'),
                          ),
                          ButtonSegment(
                            value: true,
                            label: Text('Pagar Parte (Liberar Limite)'),
                          ),
                        ],
                        selected: {isPartialMode},
                        onSelectionChanged: (s) {
                          setDState(() {
                            isPartialMode = s.first;
                            if (!isPartialMode && openCycleCents > 0) {
                              ctrls[0].text =
                                  BrazilCurrencyInputFormatter.formatCentsForInput(
                                    openCycleCents,
                                  );
                            }
                          });
                        },
                      ),
                      const SizedBox(height: 10),
                      if (isPartialMode) ...[
                        TextField(
                          key: const Key('field_card_partial_pay_amount'),
                          controller: ctrls[0],
                          keyboardType: TextInputType.number,
                          inputFormatters: const [
                            BrazilCurrencyInputFormatter(),
                          ],
                          onChanged: (_) => setDState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Valor a pagar / adiantar (R\$) *',
                            prefixText: 'R\$ ',
                            hintText: 'Ex.: 400,00',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (remainingBill > 0) ...[
                          const Text(
                            'Saldo restante na fatura (taxas ref. Mercado Pago):',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          DropdownButtonFormField<CardPartialPaymentStrategy>(
                            key: const Key('dropdown_card_partial_strategy'),
                            isExpanded: true,
                            initialValue: partialStrategy,
                            decoration: const InputDecoration(
                              labelText: 'Modalidade do saldo restante',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: CardPartialPaymentStrategy.revolving,
                                child: Text(
                                  'Rotativo Mercado Pago (~18,01%/mês + IOF)',
                                ),
                              ),
                              DropdownMenuItem(
                                value:
                                    CardPartialPaymentStrategy.installmentPlan,
                                child: Text(
                                  'Parcelar Saldo Mercado Pago (~15,45%/mês + IOF)',
                                ),
                              ),
                              DropdownMenuItem(
                                value: CardPartialPaymentStrategy.advanceOnly,
                                child: Text('Apenas abater sem gerar encargos'),
                              ),
                            ],
                            onChanged: (v) {
                              if (v == null) return;
                              setDState(() {
                                partialStrategy = v;
                                if (v == CardPartialPaymentStrategy.revolving) {
                                  ctrls[1].text = MercadoPagoCardRates
                                      .defaultRevolvingMonthlyPct
                                      .toStringAsFixed(2)
                                      .replaceAll('.', ',');
                                } else if (v ==
                                    CardPartialPaymentStrategy
                                        .installmentPlan) {
                                  ctrls[1].text = MercadoPagoCardRates
                                      .defaultInstallmentMonthlyPct
                                      .toStringAsFixed(2)
                                      .replaceAll('.', ',');
                                }
                              });
                            },
                          ),
                          if (partialStrategy !=
                              CardPartialPaymentStrategy.advanceOnly) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    key: const Key('field_card_partial_rate'),
                                    controller: ctrls[1],
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    onChanged: (_) => setDState(() {}),
                                    decoration: const InputDecoration(
                                      labelText: 'Juros ao mês (%)',
                                      helperText:
                                          'Editável · ref. Bacen Mercado Pago',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  ),
                                ),
                                if (partialStrategy ==
                                    CardPartialPaymentStrategy
                                        .installmentPlan) ...[
                                  const SizedBox(width: 8),
                                  SizedBox(
                                    width: 112,
                                    child: DropdownButtonFormField<int>(
                                      key: const Key(
                                        'dropdown_card_partial_installments',
                                      ),
                                      isExpanded: true,
                                      initialValue: installments,
                                      decoration: const InputDecoration(
                                        labelText: 'Parcelas',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                      items: [
                                        for (var n = 2; n <= 12; n++)
                                          DropdownMenuItem(
                                            value: n,
                                            child: Text('${n}x'),
                                          ),
                                      ],
                                      onChanged: (v) {
                                        if (v != null) {
                                          setDState(() => installments = v);
                                        }
                                      },
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            if (partialStrategy ==
                                CardPartialPaymentStrategy.revolving)
                              CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                value: includeLateFees,
                                onChanged: (v) => setDState(
                                  () => includeLateFees = v ?? false,
                                ),
                                title: const Text(
                                  'Incluir multa de atraso (2%) + mora (1%/mês)',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            if (financingSim != null)
                              Container(
                                width: double.infinity,
                                margin: const EdgeInsets.only(top: 6),
                                padding: const EdgeInsets.all(9),
                                decoration: BoxDecoration(
                                  color: Colors.amber.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: Colors.amber.withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Text(
                                  partialStrategy ==
                                          CardPartialPaymentStrategy
                                              .installmentPlan
                                      ? 'Financiado: ${FinanceFormatters.brl(financingSim.principalCents, masked: maskValues)} -> ${financingSim.installments}x de ${FinanceFormatters.brl(financingSim.installmentAmountCents, masked: maskValues)}\nJuros + IOF: ${FinanceFormatters.brl(financingSim.totalChargesCents, masked: maskValues)} · Total: ${FinanceFormatters.brl(financingSim.totalFinancedWithChargesCents, masked: maskValues)}'
                                      : 'Rotativo na próxima fatura: Principal ${FinanceFormatters.brl(financingSim.principalCents, masked: maskValues)} + Juros ${FinanceFormatters.brl(financingSim.interestCents, masked: maskValues)} + IOF ${FinanceFormatters.brl(financingSim.iofCents, masked: maskValues)}${financingSim.lateFeesCents > 0 ? " + Multa/Mora ${FinanceFormatters.brl(financingSim.lateFeesCents, masked: maskValues)}" : ""}\nTotal lançado no próximo ciclo: ${FinanceFormatters.brl(financingSim.totalFinancedWithChargesCents, masked: maskValues)}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                          ],
                          const SizedBox(height: 10),
                        ],
                      ],
                      DropdownButtonFormField<String>(
                        key: const Key('dropdown_card_pay_account'),
                        isExpanded: true,
                        initialValue: ledger.accounts.any((a) => a.id == accId)
                            ? accId
                            : ledger.accounts.first.id,
                        decoration: const InputDecoration(
                          labelText: 'Debitar da Conta',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          for (final a in ledger.accounts)
                            DropdownMenuItem(
                              value: a.id,
                              child: Text(
                                '${a.name} (${FinanceFormatters.brl(a.balanceCents, masked: maskValues)})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) setDState(() => accId = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0D9488)
                              .withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Após confirmar:\n• Sai da conta: ${FinanceFormatters.brl(effectivePay, masked: maskValues)}\n• Restará na fatura $monthLabel: ${FinanceFormatters.brl(remainingBill, masked: maskValues)}\n• Novo limite disponível estimado: ${FinanceFormatters.brl(newAvailable, masked: maskValues)}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF0F766E),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                key: const Key('btn_confirm_card_partial_pay'),
                onPressed: effectivePay <= 0
                    ? null
                    : () async {
                        final plan = (isPartialMode && remainingBill > 0)
                            ? FinanceCardPartialFinancingPlan(
                                strategy: partialStrategy,
                                monthlyRatePct: ratePct,
                                installments: installments,
                                includeLateFees: includeLateFees,
                                daysLate: daysLate,
                              )
                            : null;
                        await repo.payCreditCardAmount(
                          cardId: card.id,
                          paymentAccountId: accId,
                          referenceDate: now,
                          invoiceYear: targetYear,
                          invoiceMonth: targetMonth,
                          partialAmountCents: effectivePay,
                          financingPlan: plan,
                        );
                        if (dCtx.mounted) Navigator.pop(dCtx, true);
                      },
                child: Text(
                  isPartialMode
                      ? 'Pagar ${FinanceFormatters.brl(effectivePay, masked: maskValues)}'
                      : 'Quitar Fatura',
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
  return ok == true;
}

/// Visualizador completo dos **Lançamentos do Cartão**, parcelas futuras,
/// consumo de limite e pagamento total ou parcial para liberar limite.
Future<void> showFinanceCardStatementDialog(
  BuildContext context, {
  required FinanceLedger initialLedger,
  required FinanceCreditCard card,
  required FinanceRepository repo,
  required int selectedYear,
  required int selectedMonth,
  required bool maskValues,
  required Future<void> Function() onAddCharge,
  required Future<void> Function(FinanceLedger ledger, FinanceTransaction tx)
  onEditTx,
  required Future<void> Function(FinanceTransaction tx) onDeleteTx,
}) async {
  final nowInit = DateTime.now();
  final activeCycleDueInit = FinanceLedger.cardDueDateForPurchase(
    card,
    nowInit,
  );
  final selectedBillInit = initialLedger
      .buildMonthBalanceSheet(selectedYear, selectedMonth, anchorNow: nowInit)
      .cardBills
      .where((b) => b.card.id == card.id)
      .firstOrNull;
  final activeBillInit = initialLedger
      .buildMonthBalanceSheet(
        activeCycleDueInit.year,
        activeCycleDueInit.month,
        anchorNow: nowInit,
      )
      .cardBills
      .where((b) => b.card.id == card.id)
      .firstOrNull;
  // Se o mês visualizado está vazio (ex.: Dez/26 fechado) mas há compras no ciclo aberto
  // atual (ex.: Jan/27), já abre automaticamente a fatura ativa em aberto!
  var effYear = selectedYear;
  var effMonth = selectedMonth;
  if ((selectedBillInit?.items.isEmpty ?? true) &&
      (activeBillInit?.items.isNotEmpty ?? false)) {
    effYear = activeCycleDueInit.year;
    effMonth = activeCycleDueInit.month;
  }
  var viewFilter = 'month'; // 'month', 'purchaseMonth', 'all', 'open', 'paid'
  var showFutureRecurring = false;
  var showLimitBreakdown = false;

  await showDialog<void>(
    context: context,
    builder: (dCtx) => StatefulBuilder(
      builder: (dCtx, setDState) => StreamBuilder<FinanceLedger>(
        stream: repo.watchLedger(),
        initialData: initialLedger,
        builder: (dCtx, snap) {
          final ledger = snap.data ?? initialLedger;
          final currentCard =
              ledger.creditCards.where((c) => c.id == card.id).firstOrNull ??
              card;
          final now = DateTime.now();
          final st = ledger.cardStatement(currentCard, now);
          final activeDue = FinanceLedger.cardDueDateForPurchase(
            currentCard,
            now,
          );
          final isBeforeClosing = now.day <= currentCard.closingDay;
          final nextMonthDue = DateTime(activeDue.year, activeDue.month + 1, 1);
          final closedInvoiceMonth = DateTime(
            activeDue.year,
            activeDue.month - 1,
            1,
          );
          final cycleExplainer = isBeforeClosing
              ? 'Hoje (${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}): compras até dia ${currentCard.closingDay} entram em ${FinanceFormatters.monthYearShort(activeDue.year, activeDue.month)} (vence ${currentCard.dueDay.toString().padLeft(2, '0')}/${activeDue.month.toString().padLeft(2, '0')}). Após dia ${currentCard.closingDay}, vão para ${FinanceFormatters.monthYearShort(nextMonthDue.year, nextMonthDue.month)}.'
              : 'Hoje (${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}): a fatura ${FinanceFormatters.monthYearShort(closedInvoiceMonth.year, closedInvoiceMonth.month)} já fechou (dia ${currentCard.closingDay}). Compras agora entram em ${FinanceFormatters.monthYearShort(activeDue.year, activeDue.month)} (vence ${currentCard.dueDay.toString().padLeft(2, '0')}/${activeDue.month.toString().padLeft(2, '0')}).';
          final sheet = ledger.buildMonthBalanceSheet(
            effYear,
            effMonth,
            anchorNow: now,
          );
          final monthBill = sheet.cardBills
              .where((b) => b.card.id == currentCard.id)
              .firstOrNull;

          final horizonDate = DateTime(now.year, now.month + 12, 28);
          bool isFarFutureRecurring(FinanceTransaction t) {
            if (t.recurrence == FinanceRecurrence.none || t.isInstallment) {
              return false;
            }
            final dt = t.parsedDate;
            if (dt == null) return false;
            final due = FinanceLedger.cardDueDateForPurchase(currentCard, dt);
            return due.isAfter(horizonDate);
          }

          final allCardTxsRaw =
              ledger.transactions
                  .where(
                    (t) =>
                        t.creditCardId == currentCard.id &&
                        !t.isCreditCardPayment,
                  )
                  .toList()
                ..sort((a, b) => b.dateIso.compareTo(a.dateIso));

          final hiddenFutureRecurringCount = allCardTxsRaw
              .where(isFarFutureRecurring)
              .length;
          final allCardTxs = showFutureRecurring
              ? allCardTxsRaw
              : allCardTxsRaw.where((t) => !isFarFutureRecurring(t)).toList();

          // Apenas pagamentos/abatimentos REAIS já efetivados (exclui faturas
          // agendadas automáticas `cc_bill_` pendentes e, na visão mensal, filtra
          // estritamente pelo mês da fatura selecionada).
          final partialPayments = ledger.transactions.where((t) {
            if (t.creditCardId != currentCard.id || !t.isCreditCardPayment) {
              return false;
            }
            if (t.status != FinanceTransactionStatus.paid) return false;
            if (t.isScheduledCardBill || t.id.startsWith('cc_bill_')) {
              return false;
            }
            if (viewFilter == 'month') {
              final dt = t.parsedDate;
              final iy = t.invoiceYear ?? dt?.year;
              final im = t.invoiceMonth ?? dt?.month;
              return iy == effYear && im == effMonth;
            }
            return true;
          }).toList()..sort((a, b) => b.dateIso.compareTo(a.dateIso));

          final selectedMonthShort = FinanceFormatters.monthYearShort(
            selectedYear,
            selectedMonth,
          );
          final purchaseMonthItems = allCardTxsRaw.where((t) {
            final dt = t.parsedDate;
            return dt != null &&
                dt.year == selectedYear &&
                dt.month == selectedMonth;
          }).toList()..sort((a, b) => b.dateIso.compareTo(a.dateIso));

          final filtered = viewFilter == 'month'
              ? (List<FinanceTransaction>.from(monthBill?.items ?? const [])
                  ..sort((a, b) => b.dateIso.compareTo(a.dateIso)))
              : viewFilter == 'purchaseMonth'
              ? purchaseMonthItems
              : viewFilter == 'open'
              ? allCardTxs
                    .where((t) => t.status == FinanceTransactionStatus.pending)
                    .toList()
              : viewFilter == 'paid'
              ? allCardTxs
                    .where((t) => t.status == FinanceTransactionStatus.paid)
                    .toList()
              : allCardTxs;

          final utilColor = st.utilizationPercent >= 70
              ? Colors.redAccent
              : (st.utilizationPercent >= 30
                    ? Colors.amber.shade800
                    : const Color(0xFF0D9488));

          return AlertDialog(
            title: Row(
              children: [
                FinanceBrandAvatar(
                  brand: FinanceCategoryCatalog.detectBrand(
                    '${currentCard.issuer} ${currentCard.name}',
                  ),
                  fallbackColor: FinanceCoverPreset.parseHexColor(
                    currentCard.colorHex,
                    const Color(0xFF7C3AED),
                  ),
                  fallbackIcon: Icons.credit_card,
                  size: 32,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${currentCard.name}${currentCard.last4Digits.isNotEmpty ? ' ••${currentCard.last4Digits}' : ''}',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        'Fecha dia ${currentCard.closingDay} · Vence dia ${currentCard.dueDay} · Fatura ${sheet.shortLabel}',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 640,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: (MediaQuery.sizeOf(dCtx).height * 0.68).clamp(
                    240.0,
                    560.0,
                  ),
                ),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    // Barra de limite e resumo
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF7C3AED).withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: const Color(0xFF7C3AED)
                              .withValues(alpha: 0.25),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 16,
                            runSpacing: 6,
                            children: [
                              Text(
                                'Limite Total: ${FinanceFormatters.brl(currentCard.limitCents, masked: maskValues)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                'Ocupado (compras + parcelas): ${FinanceFormatters.brl(st.totalOpenCents, masked: maskValues)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                'Disponível: ${FinanceFormatters.brl(st.availableLimitCents, masked: maskValues)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: utilColor,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          LinearProgressIndicator(
                            value: (st.utilizationPercent / 100).clamp(
                              0.0,
                              1.0,
                            ),
                            minHeight: 7,
                            color: utilColor,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Fatura ${sheet.shortLabel}: Total ${FinanceFormatters.brl(monthBill?.totalCents ?? 0, masked: maskValues)} · Já pago/abatido: ${FinanceFormatters.brl(monthBill?.paidCents ?? 0, masked: maskValues)} · Em aberto: ${FinanceFormatters.brl(monthBill?.pendingCents ?? 0, masked: maskValues)}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (st.futureCyclesCents > 0) ...[
                            const SizedBox(height: 3),
                            Text(
                              'Composição do limite ocupado: ciclo atual ${FinanceFormatters.brl(st.currentCycleCents, masked: maskValues)} · parcelas/próximas faturas ${FinanceFormatters.brl(st.futureCyclesCents, masked: maskValues)}',
                              style: const TextStyle(fontSize: 11),
                            ),
                          ],
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                              ),
                              icon: Icon(
                                showLimitBreakdown
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                                size: 16,
                              ),
                              label: Text(
                                showLimitBreakdown
                                    ? 'Ocultar detalhes do limite'
                                    : 'Ver o que está ocupando o limite',
                                style: const TextStyle(fontSize: 11),
                              ),
                              onPressed: () => setDState(
                                () => showLimitBreakdown = !showLimitBreakdown,
                              ),
                            ),
                          ),
                          if (showLimitBreakdown) ...[
                            () {
                              final currentCycleDue =
                                  FinanceLedger.cardDueDateForPurchase(
                                    currentCard,
                                    now,
                                  );
                              final futureItems =
                                  ledger.transactions.where((t) {
                                    if (t.creditCardId != currentCard.id ||
                                        t.isCreditCardPayment ||
                                        t.type !=
                                            FinanceTransactionType.expense ||
                                        t.status !=
                                            FinanceTransactionStatus.pending) {
                                      return false;
                                    }
                                    final dt = t.parsedDate;
                                    if (dt == null) return false;
                                    final due =
                                        FinanceLedger.cardDueDateForPurchase(
                                          currentCard,
                                          dt,
                                        );
                                    if (t.recurrence !=
                                            FinanceRecurrence.none &&
                                        !t.isInstallment &&
                                        due.isAfter(currentCycleDue)) {
                                      return false;
                                    }
                                    return due.isAfter(st.nextDueDate);
                                  }).toList()..sort(
                                    (a, b) => a.dateIso.compareTo(b.dateIso),
                                  );
                              if (futureItems.isEmpty) {
                                return const Padding(
                                  padding: EdgeInsets.only(bottom: 4),
                                  child: Text(
                                    'Nenhuma parcela futura ocupando limite.',
                                    style: TextStyle(fontSize: 10.5),
                                  ),
                                );
                              }
                              return Container(
                                width: double.infinity,
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Parcelas / próximas faturas (${futureItems.length} item(ns)):',
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    for (final fi in futureItems.take(12))
                                      Text(
                                        '• ${FinanceFormatters.formatShortDate(fi.dateIso)} · ${fi.displayDescription} — ${FinanceFormatters.brl(fi.amountCents, masked: maskValues)}',
                                        style: const TextStyle(fontSize: 10.2),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    if (futureItems.length > 12)
                                      Text(
                                        '… e mais ${futureItems.length - 12} item(ns) em "Em Aberto / Parcelas".',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontStyle: FontStyle.italic,
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            }(),
                          ],
                          const SizedBox(height: 4),
                          Text(
                            cycleExplainer,
                            style: TextStyle(
                              fontSize: 10.8,
                              color: Theme.of(dCtx)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final f in [
                            ('month', 'Fatura ${sheet.shortLabel}'),
                            (
                              'purchaseMonth',
                              'Compras $selectedMonthShort (${purchaseMonthItems.length})',
                            ),
                            ('all', 'Todas (${allCardTxs.length})'),
                            ('open', 'Em Aberto / Parcelas'),
                            ('paid', 'Pagas'),
                          ]) ...[
                            FilterChip(
                              label: Text(
                                f.$2,
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              selected: viewFilter == f.$1,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) =>
                                  setDState(() => viewFilter = f.$1),
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (viewFilter != 'month' &&
                              hiddenFutureRecurringCount > 0)
                            FilterChip(
                              label: Text(
                                showFutureRecurring
                                    ? 'Ocultar futuras (+12m)'
                                    : 'Ver futuras (+$hiddenFutureRecurringCount)',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              selected: showFutureRecurring,
                              visualDensity: VisualDensity.compact,
                              onSelected: (v) =>
                                  setDState(() => showFutureRecurring = v),
                            ),
                        ],
                      ),
                    ),
                    const Divider(height: 12),
                    if (filtered.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: Center(
                          child: Text(
                            'Nenhuma despesa registrada no cartão para este filtro.',
                            style: TextStyle(fontSize: 12.5),
                          ),
                        ),
                      )
                    else
                      for (final t in filtered)
                        () {
                          final catMeta = ledger.resolveCategoryMeta(
                            t.category,
                          );
                          final dueDt = t.parsedDate == null
                              ? null
                              : FinanceLedger.cardDueDateForPurchase(
                                  currentCard,
                                  t.parsedDate!,
                                );
                          final isPaid =
                              t.status == FinanceTransactionStatus.paid;
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                            ),
                            leading: FinanceCategoryAvatar(
                              category: catMeta,
                              size: 32,
                            ),
                            title: Text(
                              t.displayDescription,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                                decoration: isPaid
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                            subtitle: Text(
                              [
                                FinanceFormatters.formatShortDate(t.dateIso),
                                catMeta.name,
                                if (dueDt != null)
                                  'Fatura ${FinanceFormatters.monthYearShort(dueDt.year, dueDt.month)}',
                                isPaid ? 'Paga (limite liberado)' : 'Em aberto',
                              ].join(' · '),
                              style: const TextStyle(fontSize: 11),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  FinanceFormatters.brl(
                                    t.amountCents,
                                    masked: maskValues,
                                  ),
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: isPaid
                                        ? const Color(0xFF0D9488)
                                        : const Color(0xFFBE123C),
                                  ),
                                ),
                                PopupMenuButton<String>(
                                  onSelected: (act) async {
                                    if (act == 'toggle_paid') {
                                      await repo.toggleTransactionPaidStatus(t);
                                    } else if (act == 'edit') {
                                      await onEditTx(ledger, t);
                                    } else if (act == 'delete') {
                                      await onDeleteTx(t);
                                    }
                                  },
                                  itemBuilder: (_) => [
                                    PopupMenuItem(
                                      value: 'toggle_paid',
                                      child: Text(
                                        isPaid
                                            ? 'Reabrir parcela (ocupar limite)'
                                            : 'Marcar parcela paga (liberar limite)',
                                      ),
                                    ),
                                    const PopupMenuItem(
                                      value: 'edit',
                                      child: Text('Editar'),
                                    ),
                                    const PopupMenuItem(
                                      value: 'delete',
                                      child: Text(
                                        'Excluir',
                                        style: TextStyle(
                                          color: Colors.redAccent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        }(),
                    if (partialPayments.isNotEmpty) ...[
                      const Divider(height: 16),
                      const Text(
                        'Pagamentos / Abatimentos no Cartão',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12.5,
                        ),
                      ),
                      for (final pay in partialPayments.take(5))
                        ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          leading: const Icon(
                            Icons.check_circle_outline,
                            size: 18,
                            color: Color(0xFF0D9488),
                          ),
                          title: Text(
                            pay.description,
                            style: const TextStyle(fontSize: 12),
                          ),
                          subtitle: Text(
                            FinanceFormatters.formatShortDate(pay.dateIso),
                            style: const TextStyle(fontSize: 10.5),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '+ ${FinanceFormatters.brl(pay.amountCents, masked: maskValues)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF0D9488),
                                  fontSize: 12,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 16,
                                ),
                                tooltip: 'Estornar pagamento',
                                onPressed: () => repo.deleteTransaction(pay.id),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx),
                child: const Text('Fechar'),
              ),
              OutlinedButton.icon(
                key: const Key('btn_card_statement_pay_partial'),
                icon: const Icon(Icons.payments_outlined, size: 17),
                label: const Text('Pagar / Abater Fatura'),
                onPressed: () => showFinanceCardPaymentDialog(
                  dCtx,
                  ledger: ledger,
                  card: currentCard,
                  repo: repo,
                  invoiceYear: effYear,
                  invoiceMonth: effMonth,
                  maskValues: maskValues,
                ),
              ),
              FilledButton.icon(
                key: const Key('btn_card_statement_add_charge'),
                icon: const Icon(Icons.add_shopping_cart_outlined, size: 17),
                label: const Text('+ Nova Compra'),
                onPressed: () => onAddCharge(),
              ),
            ],
          );
        },
      ),
    ),
  );
}
