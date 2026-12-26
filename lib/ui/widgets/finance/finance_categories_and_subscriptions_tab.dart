import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../../core/app_theme.dart';
import '../../../finance/finance_attachment_store.dart';
import '../../../finance/finance_category_catalog.dart';
import '../../../finance/finance_currency_input_formatter.dart';
import '../../../finance/finance_models.dart';
import '../../../finance/finance_repository.dart';
import '../../../finance/finance_yield_simulator.dart';
import '../managed_text_controllers.dart';
import 'finance_card_management_dialogs.dart';
import 'finance_visual_helpers.dart';
import 'finance_yield_simulator_dialog.dart';

/// Aba unificada de **Assinaturas & Contas Fixas**, **Categorias Visuais & Orçamentos**
/// (com ícones, cores e imagens customizadas) e **Cofrinhos / Metas**.
class FinanceCategoriesAndSubscriptionsTab extends StatelessWidget {
  final FinanceLedger ledger;
  final FinanceMonthBalanceSheet selectedSheet;
  final FinanceRepository repo;
  final bool maskValues;
  final VoidCallback onAddRecurringTx;
  final ValueChanged<FinanceTransaction> onEditTransaction;
  final VoidCallback onAddPiggy;
  final ValueChanged<FinancePiggyBank> onEditPiggy;
  final void Function(FinancePiggyBank piggy, bool deposit) onMovePiggy;
  final ValueChanged<String> onOpenCategoryExtract;
  final VoidCallback? onOpenYieldSimulator;
  final ValueChanged<FinancePiggyBank>? onSimulatePiggyYield;

  const FinanceCategoriesAndSubscriptionsTab({
    super.key,
    required this.ledger,
    required this.selectedSheet,
    required this.repo,
    required this.maskValues,
    required this.onAddRecurringTx,
    required this.onEditTransaction,
    required this.onAddPiggy,
    required this.onEditPiggy,
    required this.onMovePiggy,
    required this.onOpenCategoryExtract,
    this.onOpenYieldSimulator,
    this.onSimulatePiggyYield,
  });

  @override
  Widget build(BuildContext context) {
    final groupedRecurring = <String, List<FinanceTransaction>>{};
    for (final t in ledger.transactions) {
      if (t.recurrence == FinanceRecurrence.none) continue;
      final gKey = (t.recurrenceGroupId?.isNotEmpty ?? false)
          ? t.recurrenceGroupId!
          : t.id;
      (groupedRecurring[gKey] ??= <FinanceTransaction>[]).add(t);
    }
    final now = DateTime.now();
    final todayIso =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final recurringTxs = <FinanceTransaction>[];
    final recurringGroupCounts = <String, int>{};
    for (final entry in groupedRecurring.entries) {
      entry.value.sort((a, b) => a.dateIso.compareTo(b.dateIso));
      final upcomingOrCurrent = entry.value
          .where((item) => item.dateIso.compareTo(todayIso) >= 0)
          .firstOrNull;
      recurringTxs.add(upcomingOrCurrent ?? entry.value.last);
      recurringGroupCounts[entry.key] = entry.value.length;
    }
    recurringTxs.sort((a, b) => a.description.compareTo(b.description));

    var monthlyRecurringExpenseCents = 0;
    for (final t in recurringTxs) {
      if (t.type != FinanceTransactionType.expense) continue;
      if (t.recurrence == FinanceRecurrence.monthly) {
        monthlyRecurringExpenseCents += t.amountCents;
      } else if (t.recurrence == FinanceRecurrence.weekly) {
        monthlyRecurringExpenseCents += t.amountCents * 4;
      } else if (t.recurrence == FinanceRecurrence.yearly) {
        monthlyRecurringExpenseCents += t.amountCents ~/ 12;
      }
    }

    final categories = ledger.effectiveCategories;
    final spentByCatName = {
      for (final b in selectedSheet.categoryBreakdown)
        b.categoryName.toLowerCase(): b,
    };

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 92),
      children: [
        // 1. ASSINATURAS & CONTAS FIXAS RECORRENTES
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Assinaturas & Contas Fixas',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'Aluguel, Luz, Internet, Mercado e assinaturas replicadas nos meses futuros',
                    style: TextStyle(fontSize: 11.5),
                  ),
                ],
              ),
            ),
            FilledButton.tonalIcon(
              key: const Key('btn_finance_add_recurring'),
              icon: const Icon(Icons.repeat_rounded, size: 17),
              label: const Text('Nova Fixa'),
              onPressed: onAddRecurringTx,
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (recurringTxs.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Cadastre lançamentos com recorrência Mensal/Semanal/Anual para automatizar Aluguel, Internet, Energia, Salário e Assinaturas em todos os meses futuros!',
                style: TextStyle(fontSize: 12.5),
              ),
            ),
          )
        else ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF7C3AED).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: const Color(0xFF7C3AED).withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${recurringTxs.length} recorrência(s) ativa(s)',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12.5,
                        ),
                      ),
                      Text(
                        '${recurringTxs.where((e) => e.autoExecuteOnDueDate).length} em débito/crédito automático ao vencer',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'Custo fixo: ${FinanceFormatters.brl(monthlyRecurringExpenseCents, masked: maskValues)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                        color: Color(0xFF7C3AED),
                      ),
                    ),
                    TextButton.icon(
                      key: const Key('btn_run_auto_settlement_now'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                      ),
                      onPressed: () async {
                        final rep = await repo.processDueAutomaticTransactions(
                          DateTime.now(),
                        );
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              rep.totalChanges > 0
                                  ? '${rep.totalChanges} lançamento(s) automático(s) efetivado(s) no saldo!'
                                  : 'Nenhum lançamento automático vencido pendente até hoje.',
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.bolt_rounded, size: 15),
                      label: const Text(
                        'Executar vencidos',
                        style: TextStyle(fontSize: 11.5),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          for (final t in recurringTxs)
            () {
              final catMeta = ledger.resolveCategoryMeta(t.category);
              final brand = FinanceCategoryCatalog.detectBrand(
                '${t.counterparty} ${t.description}',
              );
              final isInc = t.type == FinanceTransactionType.income;
              final gKey = (t.recurrenceGroupId?.isNotEmpty ?? false)
                  ? t.recurrenceGroupId!
                  : t.id;
              final seriesCount = recurringGroupCounts[gKey] ?? 1;
              return Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  leading: brand != null
                      ? FinanceBrandAvatar(brand: brand, size: 38)
                      : FinanceCategoryAvatar(category: catMeta, size: 38),
                  title: Text(
                    t.description,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${t.recurrence.label}${seriesCount > 1 ? ' ($seriesCount lanç.)' : ''} · ${catMeta.name}${t.counterparty.isNotEmpty ? ' · ${t.counterparty}' : ''}${t.autoExecuteOnDueDate ? ' · ⚡ Automático' : ''}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${isInc ? '+' : '-'} ${FinanceFormatters.brl(t.amountCents, masked: maskValues)}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: isInc
                              ? const Color(0xFF0D9488)
                              : const Color(0xFFBE123C),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Tooltip(
                        message: 'Debitar / creditar na conta automaticamente no vencimento',
                        child: Transform.scale(
                          scale: 0.74,
                          child: Switch.adaptive(
                            value: t.autoExecuteOnDueDate,
                            onChanged: (val) async {
                              await repo.updateSeriesTransactions(
                                anchorOld: t,
                                editedTemplate: t.copyWith(
                                  autoExecuteOnDueDate: val,
                                ),
                                scope: FinanceSeriesScope.thisAndFuture,
                              );
                              if (val) {
                                await repo.processDueAutomaticTransactions(
                                  DateTime.now(),
                                );
                              }
                            },
                          ),
                        ),
                      ),
                      IconButton(
                        constraints: const BoxConstraints(
                          minWidth: 30,
                          minHeight: 30,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () => onEditTransaction(t),
                      ),
                      IconButton(
                        constraints: const BoxConstraints(
                          minWidth: 30,
                          minHeight: 30,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(
                          Icons.delete_outline,
                          size: 18,
                          color: Colors.redAccent,
                        ),
                        tooltip: 'Excluir série recorrente',
                        onPressed: () async {
                          final scope = await showFinanceSeriesScopeDialog(
                            context,
                            title: 'Excluir recorrência',
                            subtitle:
                                'Escolha quais meses de "${t.description}" deseja excluir:',
                            sample: t,
                            isDelete: true,
                          );
                          if (scope != null) {
                            await repo.deleteSeriesTransactions(
                              anchorTx: t,
                              scope: scope,
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ),
              );
            }(),
        ],
        const SizedBox(height: 18),

        // 2. CATEGORIAS, ÍCONES, IMAGENS & ORÇAMENTOS
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Categorias, Ícones, Imagens & Tetos',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'Gastos em ${selectedSheet.label} comparados aos orçamentos definidos',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ],
              ),
            ),
            FilledButton.tonalIcon(
              key: const Key('btn_finance_add_category'),
              icon: const Icon(Icons.add_circle_outline, size: 17),
              label: const Text('Nova Categoria'),
              onPressed: () => _openCategoryEditorDialog(context),
            ),
          ],
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (ctx, constraints) {
            final crossCount = constraints.maxWidth >= 720
                ? 3
                : (constraints.maxWidth >= 460 ? 2 : 1);
            final cardWidth =
                (constraints.maxWidth - ((crossCount - 1) * 10)) / crossCount;

            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final cat in categories)
                  () {
                    final usage = spentByCatName[cat.name.toLowerCase()];
                    final spentCents = usage?.totalCents ?? 0;
                    return SizedBox(
                      width: cardWidth,
                      child: Card(
                        margin: EdgeInsets.zero,
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => onOpenCategoryExtract(cat.name),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FinanceCoverHeader(
                                preset: cat.coverPreset,
                                icon: cat.iconData,
                                imageBase64: cat.imageBase64,
                                borderRadius: BorderRadius.zero,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    FinanceCategoryAvatar(
                                      category: cat,
                                      size: 36,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            cat.name,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          Text(
                                            cat.isEssential
                                                ? 'Essencial / Fixo'
                                                : (cat.kind == 'income'
                                                      ? 'Entrada'
                                                      : 'Variável'),
                                            style: const TextStyle(
                                              color: Colors.white70,
                                              fontSize: 10.5,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Editar ícone, foto e teto',
                                      icon: const Icon(
                                        Icons.tune_rounded,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                      onPressed: () =>
                                          _openCategoryEditorDialog(
                                            context,
                                            existing: cat,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          'No mês: ${FinanceFormatters.brl(spentCents, masked: maskValues)}',
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 12,
                                            color: (usage?.isOverBudget == true)
                                                ? Colors.redAccent
                                                : null,
                                          ),
                                        ),
                                        if (cat.monthlyBudgetCents > 0)
                                          Text(
                                            'Teto ${FinanceFormatters.brl(cat.monthlyBudgetCents, masked: maskValues)}',
                                            style: const TextStyle(
                                              fontSize: 11,
                                            ),
                                          ),
                                      ],
                                    ),
                                    if (cat.monthlyBudgetCents > 0) ...[
                                      const SizedBox(height: 5),
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(4),
                                        child: LinearProgressIndicator(
                                          value:
                                              (spentCents /
                                                      cat.monthlyBudgetCents)
                                                  .clamp(0.0, 1.0),
                                          minHeight: 5,
                                          color: (usage?.isOverBudget == true)
                                              ? Colors.redAccent
                                              : cat.color,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }(),
              ],
            );
          },
        ),
        const SizedBox(height: 20),

        // 3. COFRINHOS & METAS FINANCEIRAS
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Cofrinhos & Metas Financeiras',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  key: const Key('btn_finance_tab_yield_simulator'),
                  icon: const Icon(Icons.trending_up_rounded, size: 17),
                  label: const Text('Simular 120% CDI'),
                  onPressed:
                      onOpenYieldSimulator ??
                      () => showFinanceYieldSimulatorDialog(context: context),
                ),
                FilledButton.tonalIcon(
                  key: const Key('btn_finance_add_piggy'),
                  icon: const Icon(Icons.savings_outlined, size: 17),
                  label: const Text('Novo Cofrinho'),
                  onPressed: onAddPiggy,
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (ledger.piggyBanks.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Crie cofrinhos com capas visuais para separar sua reserva de emergência, viagens ou metas específicas.',
              ),
            ),
          )
        else
          for (final p in ledger.piggyBanks)
            () {
              final preset = FinanceCategoryCatalog.coverForId(p.coverPresetId);
              final iconData = FinanceCategoryCatalog.iconForKey(
                p.iconKey ?? 'savings',
              );
              final monthsLeft =
                  (p.targetCents > p.currentCents && p.monthlyGoalCents > 0)
                  ? ((p.targetCents - p.currentCents) / p.monthlyGoalCents)
                        .ceil()
                  : null;
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FinanceCoverHeader(
                      preset: preset,
                      icon: iconData,
                      imageBase64: p.imageBase64,
                      borderRadius: BorderRadius.zero,
                      child: Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.2,
                            ),
                            child: Icon(iconData, color: Colors.white),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  p.name,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15.5,
                                  ),
                                ),
                                if (monthsLeft != null)
                                  Text(
                                    'Faltam ~$monthsLeft mês(es) no ritmo de ${FinanceFormatters.brl(p.monthlyGoalCents, masked: maskValues)}/mês',
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 11,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Text(
                            '${(p.progress * 100).round()}%',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: Colors.white,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.edit_outlined,
                              color: Colors.white,
                              size: 18,
                            ),
                            onPressed: () => onEditPiggy(p),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LinearProgressIndicator(
                            value: p.progress,
                            minHeight: 8,
                            borderRadius: BorderRadius.circular(5),
                            color: preset.endColor,
                          ),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Guardado: ${FinanceFormatters.brl(p.currentCents, masked: maskValues)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (p.targetCents > 0)
                                Text(
                                  'Meta: ${FinanceFormatters.brl(p.targetCents, masked: maskValues)}',
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if ((p.cdiPercent ?? 0) > 0 && p.currentCents > 0)
                            () {
                              final simDay = FinanceYieldSimulator.simulate(
                                principalCents: p.currentCents,
                                cdiMultiplierPercent: p.cdiPercent!,
                                calendarDays: 30,
                                applyMercadoPagoTierCap:
                                    p.useMercadoPagoTierCap,
                              );
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(
                                  'Rendimento ${p.cdiPercent!.toStringAsFixed(0)}% CDI: '
                                  '+${FinanceFormatters.brl(simDay.dailyGrossYieldCents, masked: maskValues)}/dia útil · '
                                  '+${FinanceFormatters.brl(simDay.monthlyNetYieldCents, masked: maskValues)}/mês líq.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.green.shade800,
                                  ),
                                ),
                              );
                            }(),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              FilledButton.tonalIcon(
                                icon: const Icon(Icons.add, size: 16),
                                label: const Text('Aportar'),
                                onPressed: () => onMovePiggy(p, true),
                              ),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.remove, size: 16),
                                label: const Text('Resgatar'),
                                onPressed: p.currentCents <= 0
                                    ? null
                                    : () => onMovePiggy(p, false),
                              ),
                              OutlinedButton.icon(
                                icon: const Icon(
                                  Icons.trending_up_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  (p.cdiPercent ?? 0) > 0
                                      ? 'Simular ${p.cdiPercent!.toStringAsFixed(0)}% CDI'
                                      : 'Simular CDI',
                                ),
                                onPressed: onSimulatePiggyYield != null
                                    ? () => onSimulatePiggyYield!(p)
                                    : () => showFinanceYieldSimulatorDialog(
                                        context: context,
                                        initialPrincipalCents:
                                            p.currentCents > 0
                                            ? p.currentCents
                                            : (p.monthlyGoalCents > 0
                                                  ? p.monthlyGoalCents
                                                  : 100000),
                                        initialMonthlyContributionCents:
                                            p.monthlyGoalCents,
                                        initialCdiMultiplierPercent:
                                            p.cdiPercent ??
                                            FinanceYieldSimulator
                                                .mercadoPagoCdiPercent,
                                        initialApplyMercadoPagoTierCap:
                                            p.useMercadoPagoTierCap,
                                        sourceLabel: p.name,
                                      ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }(),
      ],
    );
  }

  Future<void> _openCategoryEditorDialog(
    BuildContext context, {
    FinanceCategoryMeta? existing,
  }) async {
    var iconKey = existing?.iconKey ?? 'shopping_cart';
    var coverPresetId = existing?.coverPresetId ?? 'emerald_growth';
    var colorHex = existing?.colorHex ?? '#16A34A';
    var kind = existing?.kind ?? 'expense';
    var isEssential = existing?.isEssential ?? false;
    var imageBase64 = existing?.imageBase64;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: [
          existing?.name ?? '',
          (existing != null && existing.monthlyBudgetCents > 0)
              ? BrazilCurrencyInputFormatter.formatCentsForInput(
                  existing.monthlyBudgetCents,
                )
              : '',
        ],
        builder: (dCtx, ctrls) => StatefulBuilder(
          builder: (dCtx, setDState) {
            final previewCat = FinanceCategoryMeta(
              id: existing?.id ?? 'preview',
              name: ctrls[0].text.trim().isEmpty
                  ? 'Nova Categoria'
                  : ctrls[0].text.trim(),
              iconKey: iconKey,
              colorHex: colorHex,
              coverPresetId: coverPresetId,
              imageBase64: imageBase64,
            );
            return AlertDialog(
              title: Text(
                existing == null
                    ? 'Nova Categoria Financeira'
                    : 'Personalizar "${existing.name}"',
              ),
              content: SizedBox(
                width: 520,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          FinanceCategoryAvatar(category: previewCat, size: 52),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: ctrls[0],
                              onChanged: (_) => setDState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Nome da Categoria *',
                                border: OutlineInputBorder(),
                                isDense: true,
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
                              controller: ctrls[1],
                              keyboardType: TextInputType.number,
                              inputFormatters: const [
                                BrazilCurrencyInputFormatter(),
                              ],
                              decoration: const InputDecoration(
                                labelText: 'Orçamento / Teto Mensal (R\$)',
                                prefixText: 'R\$ ',
                                hintText: 'Ex: 1.200,00 (0 = sem limite)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: kind,
                              decoration: const InputDecoration(
                                labelText: 'Natureza',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'expense',
                                  child: Text('Despesa'),
                                ),
                                DropdownMenuItem(
                                  value: 'income',
                                  child: Text('Receita'),
                                ),
                                DropdownMenuItem(
                                  value: 'both',
                                  child: Text('Ambos'),
                                ),
                              ],
                              onChanged: (v) {
                                if (v != null) setDState(() => kind = v);
                              },
                            ),
                          ),
                        ],
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Despesa Essencial / Fixa no Balancete',
                        ),
                        value: isEssential,
                        onChanged: (v) => setDState(() => isEssential = v),
                      ),
                      const Text(
                        'Escolha o Ícone:',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final opt in FinanceCategoryCatalog.iconOptions)
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => setDState(() => iconKey = opt.key),
                              child: Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: iconKey == opt.key
                                      ? AppTheme.primaryBlue
                                      : Colors.grey.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Tooltip(
                                  message: opt.label,
                                  child: Icon(
                                    opt.icon,
                                    size: 19,
                                    color: iconKey == opt.key
                                        ? Colors.white
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Cor & Tema da Capa:',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final p in FinanceCategoryCatalog.coverPresets)
                            ChoiceChip(
                              selected: coverPresetId == p.id,
                              label: Text(
                                p.label,
                                style: const TextStyle(fontSize: 11),
                              ),
                              avatar: CircleAvatar(
                                backgroundColor: p.endColor,
                                radius: 8,
                              ),
                              onSelected: (_) => setDState(() {
                                coverPresetId = p.id;
                                colorHex = p.endHex;
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            icon: const Icon(Icons.image_outlined, size: 17),
                            label: Text(
                              imageBase64 != null
                                  ? 'Trocar Foto/Ícone'
                                  : 'Anexar Imagem Personalizada',
                            ),
                            onPressed: () async {
                              final files = await FilePicker.pickFiles(
                                type: FileType.image,
                              );
                              final f = files.firstOrNull;
                              if (f == null) return;
                              final bytes =
                                  await FinanceAttachmentStore.readPickedFileBytes(
                                    f,
                                  );
                              if (bytes == null || bytes.isEmpty) return;
                              if (bytes.length > 250 * 1024) {
                                if (dCtx.mounted) {
                                  ScaffoldMessenger.of(dCtx).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Escolha uma imagem de até 250 KB para sincronização leve.',
                                      ),
                                    ),
                                  );
                                }
                                return;
                              }
                              setDState(
                                () => imageBase64 = base64Encode(bytes),
                              );
                            },
                          ),
                          if (imageBase64 != null) ...[
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: () =>
                                  setDState(() => imageBase64 = null),
                              child: const Text('Remover foto'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                if (existing != null && !existing.isBuiltIn)
                  TextButton(
                    onPressed: () async {
                      await repo.deleteCategoryConfig(existing.id);
                      if (dCtx.mounted) Navigator.pop(dCtx, true);
                    },
                    child: const Text(
                      'Excluir',
                      style: TextStyle(color: Colors.redAccent),
                    ),
                  ),
                TextButton(
                  onPressed: () => Navigator.pop(dCtx, false),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: () async {
                    final cleanName = ctrls[0].text.trim();
                    if (cleanName.isEmpty) return;
                    final budgetCents = FinanceFormatters.parseCents(
                      ctrls[1].text,
                    );
                    final nextCat = FinanceCategoryMeta(
                      id: existing?.id ?? 'cat_${const Uuid().v4()}',
                      name: cleanName,
                      iconKey: iconKey,
                      colorHex: colorHex,
                      coverPresetId: coverPresetId,
                      monthlyBudgetCents: budgetCents,
                      kind: kind,
                      isEssential: isEssential,
                      imageBase64: imageBase64,
                      isBuiltIn: existing?.isBuiltIn ?? false,
                    );
                    await repo.upsertCategoryConfig(nextCat);
                    if (dCtx.mounted) Navigator.pop(dCtx, true);
                  },
                  child: const Text('Salvar Categoria'),
                ),
              ],
            );
          },
        ),
      ),
    );
    if (saved == true && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Categoria salva!')));
    }
  }
}
