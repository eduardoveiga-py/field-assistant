import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/app_logger.dart';
import '../../core/app_theme.dart';
import '../../finance/finance_attachment_store.dart';
import '../../finance/finance_models.dart';
import '../../finance/finance_pdf_service.dart';
import '../../finance/finance_repository.dart';
import '../../reports/binary_file_saver.dart';
import '../providers.dart';
import '../widgets/managed_text_controllers.dart';

/// Módulo Finanças — Offline-First + E2EE Sync + Proteção Biométrica/PIN obrigatória.
class FinanceScreen extends ConsumerStatefulWidget {
  const FinanceScreen({super.key});

  @override
  ConsumerState<FinanceScreen> createState() => _FinanceScreenState();
}

class _FinanceScreenState extends ConsumerState<FinanceScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final Uuid _uuid = const Uuid();
  late final TabController _tabCtrl;
  final TextEditingController _txSearchCtrl = TextEditingController();

  bool _unlocked = false;
  bool _authBusy = false;
  bool _maskValues = false;
  int _forecastDays = 30;
  String _txTypeFilter =
      'all'; // 'all', 'income', 'expense', 'transfer', 'pending'
  int? _filterYear;
  int? _filterMonth;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabCtrl = TabController(length: 4, vsync: this);
    final now = DateTime.now();
    _filterYear = now.year;
    _filterMonth = now.month;
    WidgetsBinding.instance.addPostFrameCallback((_) => _attemptUnlock());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (mounted && _unlocked) {
        ref.read(biometricAuthServiceProvider).lockSession();
        setState(() => _unlocked = false);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabCtrl.dispose();
    _txSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _attemptUnlock() async {
    if (_authBusy || !mounted) return;
    final auth = ref.read(biometricAuthServiceProvider);
    if (auth.isSessionUnlocked) {
      setState(() => _unlocked = true);
      return;
    }
    setState(() => _authBusy = true);
    try {
      final ok = await auth.authenticate(
        context: context,
        localizedReason:
            'Autentique-se (Biometria ou PIN) para acessar o módulo Finanças.',
      );
      if (mounted) {
        setState(() {
          _unlocked = ok;
          _authBusy = false;
        });
      }
    } catch (e, st) {
      AppLogger.warning('Falha na autenticação do módulo Finanças', e, st);
      if (mounted) {
        setState(() => _authBusy = false);
      }
    }
  }

  void _lockNow() {
    ref.read(biometricAuthServiceProvider).lockSession();
    setState(() => _unlocked = false);
  }

  FinanceRepository get _repo => ref.read(financeRepositoryProvider);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (!_unlocked) {
      return Scaffold(
        appBar: AppBar(title: const Text('Finanças · Acesso Protegido')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              margin: const EdgeInsets.all(20),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryBlue.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.lock_outline_rounded,
                        size: 40,
                        color: AppTheme.primaryBlue,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Área Financeira Protegida',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Por segurança, o acesso a contas, chaves PIX, cartões, metas e comprovantes exige Biometria, Face ID ou PIN.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark
                            ? Colors.grey.shade300
                            : Colors.grey.shade700,
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      key: const Key('btn_unlock_finance'),
                      onPressed: _authBusy ? null : _attemptUnlock,
                      icon: const Icon(Icons.fingerprint_rounded),
                      label: Text(
                        _authBusy ? 'Verificando...' : 'Desbloquear Finanças',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final ledger =
        ref.watch(financeLedgerStreamProvider).value ?? FinanceLedger.empty();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Finanças'),
        actions: [
          IconButton(
            tooltip: _maskValues ? 'Mostrar valores' : 'Ocultar valores',
            icon: Icon(
              _maskValues
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
            ),
            onPressed: () => setState(() => _maskValues = !_maskValues),
          ),
          IconButton(
            tooltip: 'Exportar Relatório PDF',
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: () => _exportMonthlyReport(ledger),
          ),
          IconButton(
            key: const Key('btn_lock_finance'),
            tooltip: 'Bloquear Cofre',
            icon: const Icon(Icons.lock_outline_rounded),
            onPressed: _lockNow,
          ),
        ],
        bottom: TabBar(
          controller: _tabCtrl,
          isScrollable: true,
          tabs: const [
            Tab(
              icon: Icon(Icons.analytics_outlined),
              text: 'Resumo & Previsão',
            ),
            Tab(icon: Icon(Icons.receipt_long_outlined), text: 'Lançamentos'),
            Tab(
              icon: Icon(Icons.account_balance_outlined),
              text: 'Contas, PIX & Cartões',
            ),
            Tab(icon: Icon(Icons.savings_outlined), text: 'Cofrinhos & Metas'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('fab_finance_new_tx'),
        onPressed: () => _openTransactionDialog(ledger),
        icon: const Icon(Icons.add),
        label: const Text('Lançamento'),
      ),
      body: TabBarView(
        controller: _tabCtrl,
        children: [
          _buildDashboardTab(ledger, isDark),
          _buildTransactionsTab(ledger, isDark),
          _buildAccountsAndCardsTab(ledger, isDark),
          _buildPiggyBanksTab(ledger, isDark),
        ],
      ),
    );
  }

  // ===========================================================================
  // ABA 1: RESUMO & PREVISÃO DE FLUXO DE CAIXA
  // ===========================================================================

  Widget _buildDashboardTab(FinanceLedger ledger, bool isDark) {
    final now = DateTime.now();
    final consolidated = ledger.totalConsolidatedBalanceCents;
    final freeCash = ledger.freeAvailableCashCents(now);
    final totalPiggy = ledger.totalPiggyBanksCents;
    final monthIncome = ledger.monthIncomePaid(now.year, now.month);
    final monthExpense = ledger.monthExpensePaid(now.year, now.month);
    final pendingTotal = ledger.pendingExpensesForMonth(now.year, now.month);

    final forecast = ledger.buildCashflowForecast(now, days: _forecastDays);

    final upcoming = ledger.transactions.where((t) {
      return t.status == FinanceTransactionStatus.pending &&
          t.type == FinanceTransactionType.expense;
    }).toList()..sort((a, b) => a.dateIso.compareTo(b.dateIso));

    // Agrupamento de gastos pagos no mês por categoria
    final catTotals = <String, int>{};
    for (final t in ledger.transactions) {
      if (t.type != FinanceTransactionType.expense ||
          t.status != FinanceTransactionStatus.paid) {
        continue;
      }
      final dt = t.parsedDate;
      if (dt == null || dt.year != now.year || dt.month != now.month) continue;
      catTotals[t.category] = (catTotals[t.category] ?? 0) + t.amountCents;
    }
    final sortedCats = catTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 92),
      children: [
        // Cartão principal Saldo Consolidado + Saldo Livre
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF0F172A), Color(0xFF1E3A8A)],
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Saldo Consolidado em Contas',
                    style: TextStyle(color: Colors.white70, fontSize: 12.5),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${ledger.accounts.length} conta(s)',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                FinanceFormatters.brl(consolidated, masked: _maskValues),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  _heroChip(
                    'Livre p/ gastar',
                    FinanceFormatters.brl(freeCash, masked: _maskValues),
                    freeCash < 0 ? Colors.redAccent : const Color(0xFF5EEAD4),
                  ),
                  _heroChip(
                    'Cofrinhos',
                    FinanceFormatters.brl(totalPiggy, masked: _maskValues),
                    const Color(0xFF93C5FD),
                  ),
                  _heroChip(
                    'A pagar (mês)',
                    FinanceFormatters.brl(pendingTotal, masked: _maskValues),
                    const Color(0xFFFDE68A),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // KPIs Entradas vs Saídas
        Row(
          children: [
            Expanded(
              child: _miniKpiCard(
                label: 'Entradas no Mês',
                value: FinanceFormatters.brl(monthIncome, masked: _maskValues),
                color: const Color(0xFF0D9488),
                icon: Icons.south_west_rounded,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _miniKpiCard(
                label: 'Saídas no Mês',
                value: FinanceFormatters.brl(monthExpense, masked: _maskValues),
                color: const Color(0xFFBE123C),
                icon: Icons.north_east_rounded,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Previsão de Fluxo de Caixa (30 / 60 / 90 dias)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.show_chart_rounded,
                      color: AppTheme.primaryBlue,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Previsão de Gastos & Fluxo de Caixa',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: 30, label: Text('30d')),
                        ButtonSegment(value: 60, label: Text('60d')),
                        ButtonSegment(value: 90, label: Text('90d')),
                      ],
                      selected: {_forecastDays},
                      onSelectionChanged: (s) =>
                          setState(() => _forecastDays = s.first),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (forecast.firstNegativeDate != null)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.redAccent),
                    ),
                    child: Text(
                      'Alerta: saldo projetado entra no negativo em ${forecast.firstNegativeDate!.day.toString().padLeft(2, '0')}/${forecast.firstNegativeDate!.month.toString().padLeft(2, '0')} (mínimo ${FinanceFormatters.brl(forecast.minProjectedCents, masked: _maskValues)}).',
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                      ),
                    ),
                  )
                else
                  Text(
                    'Saldo livre projetado em $_forecastDays dias: ${FinanceFormatters.brl(forecast.endingProjectedCents, masked: _maskValues)}',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: isDark
                          ? Colors.tealAccent.shade200
                          : const Color(0xFF0F766E),
                    ),
                  ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 165,
                  child: LineChart(
                    LineChartData(
                      gridData: const FlGridData(show: true),
                      titlesData: const FlTitlesData(
                        topTitles: AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        rightTitles: AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                      ),
                      borderData: FlBorderData(show: false),
                      lineBarsData: [
                        LineChartBarData(
                          isCurved: true,
                          color: forecast.firstNegativeDate != null
                              ? Colors.redAccent
                              : const Color(0xFF0D9488),
                          barWidth: 3,
                          dotData: const FlDotData(show: false),
                          belowBarData: BarAreaData(
                            show: true,
                            color:
                                (forecast.firstNegativeDate != null
                                        ? Colors.redAccent
                                        : const Color(0xFF0D9488))
                                    .withValues(alpha: 0.14),
                          ),
                          spots: [
                            for (var i = 0; i < forecast.points.length; i++)
                              FlSpot(
                                i.toDouble(),
                                forecast.points[i].projectedBalanceCents /
                                    100.0,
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

        // Contas Futuras / Pendentes
        if (upcoming.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Próximos Vencimentos & Futuros',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  const SizedBox(height: 8),
                  for (final t in upcoming.take(6))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        t.isOverdue(now)
                            ? Icons.warning_amber_rounded
                            : Icons.schedule_rounded,
                        color: t.isOverdue(now)
                            ? Colors.redAccent
                            : Colors.amber.shade700,
                      ),
                      title: Text(
                        t.displayDescription,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${FinanceFormatters.formatShortDate(t.dateIso)} · ${t.category}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            FinanceFormatters.brl(
                              t.amountCents,
                              masked: _maskValues,
                            ),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(width: 6),
                          TextButton(
                            onPressed: () => _repo.markTransactionPaid(t.id),
                            child: const Text('Pagar'),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),

        if (sortedCats.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Gastos por Categoria (Mês)',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  const SizedBox(height: 8),
                  for (final entry in sortedCats.take(6)) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(entry.key, style: const TextStyle(fontSize: 12.5)),
                        Text(
                          FinanceFormatters.brl(
                            entry.value,
                            masked: _maskValues,
                          ),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                      value: monthExpense <= 0
                          ? 0
                          : (entry.value / monthExpense).clamp(0.0, 1.0),
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _heroChip(String label, String val, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: Colors.white70, fontSize: 10.5),
        ),
        Text(
          val,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.bold,
            fontSize: 13,
          ),
        ),
      ],
    ),
  );

  Widget _miniKpiCard({
    required String label,
    required String value,
    required Color color,
    required IconData icon,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: color.withValues(alpha: 0.14),
              child: Icon(icon, size: 17, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontSize: 11.5)),
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: color,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // ABA 2: LANÇAMENTOS, BUSCA, TAGS & COMPROVANTES
  // ===========================================================================

  List<FinanceTransaction> _filterTransactions(FinanceLedger ledger) {
    final q = _txSearchCtrl.text.trim().toLowerCase();
    return ledger.transactions.where((t) {
      if (_filterYear != null && _filterMonth != null) {
        final dt = t.parsedDate;
        if (dt == null || dt.year != _filterYear || dt.month != _filterMonth) {
          return false;
        }
      }
      if (_txTypeFilter == 'income' &&
          t.type != FinanceTransactionType.income) {
        return false;
      }
      if (_txTypeFilter == 'expense' &&
          t.type != FinanceTransactionType.expense) {
        return false;
      }
      if (_txTypeFilter == 'transfer' &&
          t.type != FinanceTransactionType.transfer) {
        return false;
      }
      if (_txTypeFilter == 'pending' &&
          t.status != FinanceTransactionStatus.pending) {
        return false;
      }
      if (q.isNotEmpty) {
        final hay = [
          t.displayDescription,
          t.category,
          t.counterparty,
          t.notes,
          ...t.tags,
        ].join(' ').toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList()..sort((a, b) => b.dateIso.compareTo(a.dateIso));
  }

  Widget _buildTransactionsTab(FinanceLedger ledger, bool isDark) {
    final list = _filterTransactions(ledger);
    final accountById = {for (final a in ledger.accounts) a.id: a};
    final cardById = {for (final c in ledger.creditCards) c.id: c};

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('field_finance_search'),
                      controller: _txSearchCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        hintText:
                            'Buscar lançamento, pessoa, tag ou categoria...',
                        prefixIcon: Icon(Icons.search, size: 18),
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ActionChip(
                    avatar: const Icon(Icons.calendar_month, size: 16),
                    label: Text(
                      _filterMonth != null
                          ? '${_filterMonth.toString().padLeft(2, '0')}/$_filterYear'
                          : 'Todo Período',
                    ),
                    onPressed: () {
                      setState(() {
                        if (_filterMonth != null) {
                          _filterYear = null;
                          _filterMonth = null;
                        } else {
                          final now = DateTime.now();
                          _filterYear = now.year;
                          _filterMonth = now.month;
                        }
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final f in const [
                      ('all', 'Todos'),
                      ('income', 'Entradas'),
                      ('expense', 'Saídas'),
                      ('transfer', 'Transferências'),
                      ('pending', 'Futuros / A Pagar'),
                    ]) ...[
                      FilterChip(
                        label: Text(
                          f.$2,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        selected: _txTypeFilter == f.$1,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() => _txTypeFilter = f.$1),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: list.isEmpty
              ? const Center(
                  child: Text('Nenhum lançamento encontrado para este filtro.'),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
                  itemCount: list.length,
                  itemBuilder: (_, idx) {
                    final t = list[idx];
                    final isInc = t.type == FinanceTransactionType.income;
                    final isExp = t.type == FinanceTransactionType.expense;
                    final color = isInc
                        ? const Color(0xFF0D9488)
                        : (isExp
                              ? const Color(0xFFBE123C)
                              : AppTheme.primaryBlue);
                    final originName = t.creditCardId != null
                        ? (cardById[t.creditCardId!]?.name ?? 'Cartão')
                        : (t.accountId != null
                              ? (accountById[t.accountId!]?.name ?? 'Conta')
                              : '');

                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: color.withValues(alpha: 0.14),
                          child: Icon(
                            isInc
                                ? Icons.arrow_downward_rounded
                                : (isExp
                                      ? Icons.arrow_upward_rounded
                                      : Icons.swap_horiz_rounded),
                            color: color,
                            size: 19,
                          ),
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                t.displayDescription,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            Text(
                              '${isExp ? '-' : (isInc ? '+' : '')} ${FinanceFormatters.brl(t.amountCents, masked: _maskValues)}',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: color,
                              ),
                            ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              [
                                FinanceFormatters.formatShortDate(t.dateIso),
                                t.category,
                                if (originName.isNotEmpty) originName,
                                if (t.status ==
                                    FinanceTransactionStatus.pending)
                                  'Pendente',
                              ].join(' · '),
                            ),
                            if (t.tags.isNotEmpty || t.receipts.isNotEmpty)
                              Wrap(
                                spacing: 4,
                                runSpacing: 2,
                                children: [
                                  for (final tg in t.tags)
                                    Chip(
                                      label: Text(
                                        '#$tg',
                                        style: const TextStyle(fontSize: 10),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                  for (final rec in t.receipts)
                                    ActionChip(
                                      avatar: Icon(
                                        rec.isPdf
                                            ? Icons.picture_as_pdf
                                            : Icons.image_outlined,
                                        size: 13,
                                      ),
                                      label: Text(
                                        rec.fileName,
                                        style: const TextStyle(fontSize: 10),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () => _openReceiptViewer(rec),
                                    ),
                                ],
                              ),
                          ],
                        ),
                        trailing: PopupMenuButton<String>(
                          onSelected: (act) async {
                            if (act == 'receipt_pdf') {
                              await _exportSingleReceiptPdf(
                                t,
                                accountName: originName,
                              );
                            } else if (act == 'attach') {
                              await _attachFileToTransaction(t);
                            } else if (act == 'mark_paid') {
                              await _repo.markTransactionPaid(t.id);
                            } else if (act == 'edit') {
                              await _openTransactionDialog(ledger, existing: t);
                            } else if (act == 'delete') {
                              await _repo.deleteTransaction(t.id);
                            }
                          },
                          itemBuilder: (_) => [
                            if (t.status == FinanceTransactionStatus.pending)
                              const PopupMenuItem(
                                value: 'mark_paid',
                                child: Text('Marcar como Pago / Recebido'),
                              ),
                            const PopupMenuItem(
                              value: 'receipt_pdf',
                              child: Text('Gerar Recibo / Comprovante PDF'),
                            ),
                            const PopupMenuItem(
                              value: 'attach',
                              child: Text('Anexar Recibo (Imagem / PDF)'),
                            ),
                            const PopupMenuItem(
                              value: 'edit',
                              child: Text('Editar'),
                            ),
                            const PopupMenuItem(
                              value: 'delete',
                              child: Text(
                                'Excluir',
                                style: TextStyle(color: Colors.redAccent),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ===========================================================================
  // ABA 3: CONTAS BANCÁRIAS, CHAVES PIX, DIVISÃO DE VALORES & CARTÕES
  // ===========================================================================

  Widget _buildAccountsAndCardsTab(FinanceLedger ledger, bool isDark) {
    final now = DateTime.now();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 92),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Contas Bancárias & PIX',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            FilledButton.tonalIcon(
              key: const Key('btn_finance_add_account'),
              icon: const Icon(Icons.add, size: 17),
              label: const Text('Nova Conta'),
              onPressed: () => _openAccountDialog(),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (ledger.accounts.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Cadastre suas contas bancárias ou carteira e suas chaves PIX (sem senhas!) para ver a divisão automática de valores.',
              ),
            ),
          )
        else
          for (final acc in ledger.accounts)
            () {
              final alloc = ledger.accountAllocation(acc, now);
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  acc.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15.5,
                                  ),
                                ),
                                Text(
                                  [
                                    if (acc.institution.isNotEmpty)
                                      acc.institution,
                                    acc.type.label,
                                    if (acc.agency.isNotEmpty ||
                                        acc.accountNumber.isNotEmpty)
                                      'Ag: ${acc.agency} · Cc: ${acc.accountNumber}',
                                  ].join(' · '),
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            FinanceFormatters.brl(
                              acc.balanceCents,
                              masked: _maskValues,
                            ),
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 19),
                            onPressed: () => _openAccountDialog(existing: acc),
                          ),
                        ],
                      ),
                      const Divider(),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Livre: ${FinanceFormatters.brl(alloc.freeCashCents, masked: _maskValues)}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF0D9488),
                            ),
                          ),
                          Text(
                            'Cofrinhos: ${FinanceFormatters.brl(alloc.piggyReservedCents, masked: _maskValues)}',
                            style: const TextStyle(fontSize: 12),
                          ),
                          Text(
                            'Comprometido (mês): ${FinanceFormatters.brl(alloc.pendingOutflowsCents, masked: _maskValues)}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                      if (acc.pixKeys.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final pix in acc.pixKeys)
                              ActionChip(
                                avatar: const Icon(Icons.pix, size: 15),
                                label: Text(
                                  '${pix.type.label}: ${pix.value}',
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                                onPressed: () {
                                  Clipboard.setData(
                                    ClipboardData(text: pix.value),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Chave PIX "${pix.value}" copiada!',
                                      ),
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }(),

        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Cartões de Crédito',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            FilledButton.tonalIcon(
              key: const Key('btn_finance_add_card'),
              icon: const Icon(Icons.add_card_outlined, size: 17),
              label: const Text('Novo Cartão'),
              onPressed: () => _openCardDialog(ledger),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (ledger.creditCards.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Cadastre seus cartões (somente limite, fechamento e vencimento) para acompanhar faturas atuais, parcelas futuras e consumo do limite.',
              ),
            ),
          )
        else
          for (final card in ledger.creditCards)
            () {
              final st = ledger.cardStatement(card, now);
              final utilColor = st.utilizationPercent >= 70
                  ? Colors.redAccent
                  : (st.utilizationPercent >= 30
                        ? Colors.amber.shade800
                        : const Color(0xFF0D9488));
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.credit_card,
                            color: Color(0xFF7C3AED),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${card.name}${card.last4Digits.isNotEmpty ? ' ••${card.last4Digits}' : ''}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                          ),
                          Text(
                            'Vence dia ${card.dueDay} (${st.daysUntilDue}d)',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            onPressed: () =>
                                _openCardDialog(ledger, existing: card),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      LinearProgressIndicator(
                        value: (st.utilizationPercent / 100).clamp(0.0, 1.0),
                        minHeight: 7,
                        color: utilColor,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Fatura Atual: ${FinanceFormatters.brl(st.currentCycleCents, masked: _maskValues)}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            'Disponível: ${FinanceFormatters.brl(st.availableLimitCents, masked: _maskValues)}',
                            style: TextStyle(color: utilColor),
                          ),
                        ],
                      ),
                      if (st.futureCyclesCents > 0)
                        Text(
                          'Parcelas futuras: ${FinanceFormatters.brl(st.futureCyclesCents, masked: _maskValues)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      if (st.currentCycleCents > 0 &&
                          ledger.accounts.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        FilledButton.tonalIcon(
                          icon: const Icon(
                            Icons.check_circle_outline,
                            size: 17,
                          ),
                          label: const Text('Pagar Fatura Atual'),
                          onPressed: () => _payCreditCardFlow(ledger, card),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }(),
      ],
    );
  }

  // ===========================================================================
  // ABA 4: COFRINHOS, METAS & EXPORTAÇÃO
  // ===========================================================================

  Widget _buildPiggyBanksTab(FinanceLedger ledger, bool isDark) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 92),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Cofrinhos & Metas Financeiras',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            FilledButton.tonalIcon(
              key: const Key('btn_finance_add_piggy'),
              icon: const Icon(Icons.savings_outlined, size: 17),
              label: const Text('Novo Cofrinho'),
              onPressed: () => _openPiggyDialog(ledger),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (ledger.piggyBanks.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Crie cofrinhos para separar sua reserva de emergência, viagens de assembleia ou metas específicas.',
              ),
            ),
          )
        else
          for (final p in ledger.piggyBanks)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.savings, color: Color(0xFF0D9488)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            p.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15.5,
                            ),
                          ),
                        ),
                        Text(
                          '${(p.progress * 100).round()}%',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF0D9488),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: () =>
                              _openPiggyDialog(ledger, existing: p),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: p.progress,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(5),
                      color: const Color(0xFF0D9488),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Guardado: ${FinanceFormatters.brl(p.currentCents, masked: _maskValues)}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        if (p.targetCents > 0)
                          Text(
                            'Meta: ${FinanceFormatters.brl(p.targetCents, masked: _maskValues)}',
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Aportar'),
                          onPressed: () => _movePiggyDialog(ledger, p, true),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.remove, size: 16),
                          label: const Text('Resgatar'),
                          onPressed: p.currentCents <= 0
                              ? null
                              : () => _movePiggyDialog(ledger, p, false),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }

  // ===========================================================================
  // DIÁLOGOS & EXPORTAÇÕES PDF/ANEXOS
  // ===========================================================================

  Future<void> _openAccountDialog({FinanceAccount? existing}) async {
    var type = existing?.type ?? FinanceAccountType.checking;
    final pixKeys = List<FinancePixKey>.from(existing?.pixKeys ?? const []);

    final saved = await showDialog<FinanceAccount>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: [
          existing?.name ?? '',
          existing?.institution ?? '',
          existing?.holderName ?? '',
          existing?.agency ?? '',
          existing?.accountNumber ?? '',
          existing != null
              ? (existing.balanceCents / 100)
                    .toStringAsFixed(2)
                    .replaceAll('.', ',')
              : '0,00',
        ],
        builder: (dCtx, ctrls) {
          final nameCtrl = ctrls[0];
          final instCtrl = ctrls[1];
          final holderCtrl = ctrls[2];
          final agCtrl = ctrls[3];
          final numCtrl = ctrls[4];
          final balCtrl = ctrls[5];
          return StatefulBuilder(
            builder: (dCtx, setDState) => AlertDialog(
              title: Text(
                existing == null ? 'Nova Conta Bancária' : 'Editar Conta',
              ),
              content: SizedBox(
                width: 480,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        key: const Key('field_account_name'),
                        controller: nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nome da Conta (ex: Nubank, Carteira)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<FinanceAccountType>(
                        initialValue: type,
                        decoration: const InputDecoration(
                          labelText: 'Tipo',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          for (final t in FinanceAccountType.values)
                            DropdownMenuItem(value: t, child: Text(t.label)),
                        ],
                        onChanged: (v) {
                          if (v != null) setDState(() => type = v);
                        },
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: instCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Banco / Instituição',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: balCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Saldo Atual (R\$)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: agCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Agência (opcional)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: numCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Conta (opcional)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: holderCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Titular (somente dados públicos/bancários — nunca senhas)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Chaves PIX',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          TextButton.icon(
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Adicionar PIX'),
                            onPressed: () async {
                              final added = await _promptPixKeyDialog(dCtx);
                              if (added != null) {
                                setDState(() => pixKeys.add(added));
                              }
                            },
                          ),
                        ],
                      ),
                      for (var i = 0; i < pixKeys.length; i++)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${pixKeys[i].type.label}: ${pixKeys[i].value}',
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: () =>
                                setDState(() => pixKeys.removeAt(i)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                if (existing != null)
                  TextButton(
                    onPressed: () async {
                      Navigator.pop(dCtx);
                      await _repo.deleteAccount(existing.id);
                    },
                    child: const Text(
                      'Excluir',
                      style: TextStyle(color: Colors.redAccent),
                    ),
                  ),
                TextButton(
                  onPressed: () => Navigator.pop(dCtx),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: () {
                    if (nameCtrl.text.trim().isEmpty) return;
                    Navigator.pop(
                      dCtx,
                      (existing ?? FinanceAccount(id: _uuid.v4(), name: ''))
                          .copyWith(
                            name: nameCtrl.text.trim(),
                            institution: instCtrl.text.trim(),
                            type: type,
                            holderName: holderCtrl.text.trim(),
                            agency: agCtrl.text.trim(),
                            accountNumber: numCtrl.text.trim(),
                            balanceCents: FinanceFormatters.parseCents(
                              balCtrl.text,
                            ),
                            pixKeys: pixKeys,
                          ),
                    );
                  },
                  child: const Text('Salvar'),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (saved != null) {
      await _repo.upsertAccount(saved);
    }
  }

  Future<FinancePixKey?> _promptPixKeyDialog(BuildContext ctx) async {
    var pixType = FinancePixKeyType.cpfCnpj;
    return showDialog<FinancePixKey>(
      context: ctx,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: const [''],
        builder: (dCtx, ctrls) {
          final valCtrl = ctrls[0];
          return StatefulBuilder(
            builder: (dCtx, setDState) => AlertDialog(
              title: const Text('Nova Chave PIX'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<FinancePixKeyType>(
                    initialValue: pixType,
                    decoration: const InputDecoration(
                      labelText: 'Tipo de Chave',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final t in FinancePixKeyType.values)
                        DropdownMenuItem(value: t, child: Text(t.label)),
                    ],
                    onChanged: (v) {
                      if (v != null) setDState(() => pixType = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: valCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Chave PIX',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dCtx),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: () {
                    if (valCtrl.text.trim().isEmpty) return;
                    Navigator.pop(
                      dCtx,
                      FinancePixKey(
                        id: _uuid.v4(),
                        type: pixType,
                        value: valCtrl.text.trim(),
                      ),
                    );
                  },
                  child: const Text('Adicionar'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _openCardDialog(
    FinanceLedger ledger, {
    FinanceCreditCard? existing,
  }) async {
    var linkedAccountId =
        existing?.linkedAccountId ??
        (ledger.accounts.isNotEmpty ? ledger.accounts.first.id : null);
    final saved = await showDialog<FinanceCreditCard>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: [
          existing?.name ?? '',
          existing?.issuer ?? '',
          existing?.last4Digits ?? '',
          existing != null
              ? (existing.limitCents / 100)
                    .toStringAsFixed(2)
                    .replaceAll('.', ',')
              : '1000,00',
          '${existing?.closingDay ?? 5}',
          '${existing?.dueDay ?? 12}',
        ],
        builder: (dCtx, ctrls) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(existing == null ? 'Novo Cartão' : 'Editar Cartão'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: ctrls[0],
                      decoration: const InputDecoration(
                        labelText: 'Nome do Cartão',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: ctrls[1],
                            decoration: const InputDecoration(
                              labelText: 'Bandeira / Emissor',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 110,
                          child: TextField(
                            controller: ctrls[2],
                            decoration: const InputDecoration(
                              labelText: '4 dígitos',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: ctrls[3],
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Limite Total (R\$)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: ctrls[4],
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Dia Fechamento',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: ctrls[5],
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Dia Vencimento',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (ledger.accounts.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String?>(
                        initialValue: linkedAccountId,
                        decoration: const InputDecoration(
                          labelText: 'Conta de Débito Padrão',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          for (final a in ledger.accounts)
                            DropdownMenuItem(value: a.id, child: Text(a.name)),
                        ],
                        onChanged: (v) => setDState(() => linkedAccountId = v),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () {
                  if (ctrls[0].text.trim().isEmpty) return;
                  Navigator.pop(
                    dCtx,
                    (existing ?? FinanceCreditCard(id: _uuid.v4(), name: ''))
                        .copyWith(
                          name: ctrls[0].text.trim(),
                          issuer: ctrls[1].text.trim(),
                          last4Digits: ctrls[2].text.trim(),
                          limitCents: FinanceFormatters.parseCents(
                            ctrls[3].text,
                          ),
                          closingDay: (int.tryParse(ctrls[4].text.trim()) ?? 5)
                              .clamp(1, 31),
                          dueDay: (int.tryParse(ctrls[5].text.trim()) ?? 12)
                              .clamp(1, 31),
                          linkedAccountId: linkedAccountId,
                        ),
                  );
                },
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved != null) await _repo.upsertCreditCard(saved);
  }

  Future<void> _payCreditCardFlow(
    FinanceLedger ledger,
    FinanceCreditCard card,
  ) async {
    var accId = card.linkedAccountId ?? ledger.accounts.first.id;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) => AlertDialog(
          title: Text('Pagar Fatura — ${card.name}'),
          content: DropdownButtonFormField<String>(
            initialValue: accId,
            decoration: const InputDecoration(
              labelText: 'Debitar da Conta',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final a in ledger.accounts)
                DropdownMenuItem(value: a.id, child: Text(a.name)),
            ],
            onChanged: (v) {
              if (v != null) setDState(() => accId = v);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Confirmar Pagamento'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await _repo.payCreditCardCycle(
        cardId: card.id,
        paymentAccountId: accId,
        referenceDate: DateTime.now(),
      );
    }
  }

  Future<void> _openPiggyDialog(
    FinanceLedger ledger, {
    FinancePiggyBank? existing,
  }) async {
    var accountId = existing?.accountId;
    final saved = await showDialog<FinancePiggyBank>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: [
          existing?.name ?? '',
          existing != null
              ? (existing.currentCents / 100)
                    .toStringAsFixed(2)
                    .replaceAll('.', ',')
              : '0,00',
          existing != null
              ? (existing.targetCents / 100)
                    .toStringAsFixed(2)
                    .replaceAll('.', ',')
              : '5000,00',
        ],
        builder: (dCtx, ctrls) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              existing == null ? 'Novo Cofrinho / Meta' : 'Editar Cofrinho',
            ),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: ctrls[0],
                    decoration: const InputDecoration(
                      labelText: 'Objetivo (ex: Reserva, Viagem)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: ctrls[1],
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Saldo Inicial (R\$)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: ctrls[2],
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Meta (R\$)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (ledger.accounts.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String?>(
                      initialValue: accountId,
                      decoration: const InputDecoration(
                        labelText:
                            'Conta onde o dinheiro fica (divisão de valores)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Sem vínculo (reserva independente)'),
                        ),
                        for (final a in ledger.accounts)
                          DropdownMenuItem<String?>(
                            value: a.id,
                            child: Text(a.name),
                          ),
                      ],
                      onChanged: (v) => setDState(() => accountId = v),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () {
                  if (ctrls[0].text.trim().isEmpty) return;
                  Navigator.pop(
                    dCtx,
                    (existing ?? FinancePiggyBank(id: _uuid.v4(), name: ''))
                        .copyWith(
                          name: ctrls[0].text.trim(),
                          accountId: accountId,
                          currentCents: FinanceFormatters.parseCents(
                            ctrls[1].text,
                          ),
                          targetCents: FinanceFormatters.parseCents(
                            ctrls[2].text,
                          ),
                        ),
                  );
                },
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved != null) await _repo.upsertPiggyBank(saved);
  }

  Future<void> _movePiggyDialog(
    FinanceLedger ledger,
    FinancePiggyBank piggy,
    bool deposit,
  ) async {
    final cents = await showDialog<int>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: const [''],
        builder: (dCtx, ctrls) => AlertDialog(
          title: Text(
            deposit ? 'Aportar em ${piggy.name}' : 'Resgatar de ${piggy.name}',
          ),
          content: TextField(
            controller: ctrls[0],
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Valor (R\$)',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                final val = FinanceFormatters.parseCents(ctrls[0].text);
                if (val > 0) Navigator.pop(dCtx, deposit ? val : -val);
              },
              child: const Text('Confirmar'),
            ),
          ],
        ),
      ),
    );
    if (cents != null && cents != 0) {
      await _repo.movePiggyBankAmount(
        piggyId: piggy.id,
        deltaCents: cents,
        accountId: piggy.accountId ?? ledger.accounts.firstOrNull?.id,
      );
    }
  }

  Future<void> _openTransactionDialog(
    FinanceLedger ledger, {
    FinanceTransaction? existing,
  }) async {
    var txType = existing?.type ?? FinanceTransactionType.expense;
    var status = existing?.status ?? FinanceTransactionStatus.paid;
    var recurrence = existing?.recurrence ?? FinanceRecurrence.none;
    var category = existing?.category ?? FinanceLedger.defaultCategories.first;
    var accountId = existing?.accountId ?? ledger.accounts.firstOrNull?.id;
    var destAccountId = existing?.destinationAccountId;
    var creditCardId = existing?.creditCardId;
    var useCard = creditCardId != null;
    var installments = 1;
    final pickedDate = existing?.parsedDate ?? DateTime.now();
    var selectedDate = pickedDate;
    final receipts = List<FinanceReceiptRef>.from(
      existing?.receipts ?? const [],
    );

    final saved = await showDialog<bool>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: [
          existing?.description ?? '',
          existing != null
              ? (existing.amountCents / 100)
                    .toStringAsFixed(2)
                    .replaceAll('.', ',')
              : '',
          existing?.counterparty ?? '',
          existing?.tags.join(', ') ?? '',
          existing?.notes ?? '',
        ],
        builder: (dCtx, ctrls) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              existing == null ? 'Novo Lançamento' : 'Editar Lançamento',
            ),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SegmentedButton<FinanceTransactionType>(
                      segments: const [
                        ButtonSegment(
                          value: FinanceTransactionType.income,
                          label: Text('Entrada'),
                        ),
                        ButtonSegment(
                          value: FinanceTransactionType.expense,
                          label: Text('Saída'),
                        ),
                        ButtonSegment(
                          value: FinanceTransactionType.transfer,
                          label: Text('Transferência'),
                        ),
                      ],
                      selected: {txType},
                      onSelectionChanged: (s) =>
                          setDState(() => txType = s.first),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            key: const Key('field_tx_desc'),
                            controller: ctrls[0],
                            decoration: const InputDecoration(
                              labelText: 'Descrição *',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            key: const Key('field_tx_amount'),
                            controller: ctrls[1],
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Valor R\$ *',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue:
                                ledger.allCategories.contains(category)
                                ? category
                                : 'Outros',
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Categoria',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: [
                              for (final c in ledger.allCategories)
                                DropdownMenuItem(value: c, child: Text(c)),
                            ],
                            onChanged: (v) {
                              if (v != null) setDState(() => category = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: ctrls[2],
                            decoration: const InputDecoration(
                              labelText: 'Pagador / Recebedor',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (txType == FinanceTransactionType.expense &&
                        ledger.creditCards.isNotEmpty)
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Lançar no Cartão de Crédito'),
                        value: useCard,
                        onChanged: (v) {
                          setDState(() {
                            useCard = v;
                            if (v) {
                              creditCardId ??= ledger.creditCards.first.id;
                              status = FinanceTransactionStatus.pending;
                            } else {
                              creditCardId = null;
                            }
                          });
                        },
                      ),
                    if (useCard && ledger.creditCards.isNotEmpty) ...[
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: DropdownButtonFormField<String?>(
                              initialValue: creditCardId,
                              decoration: const InputDecoration(
                                labelText: 'Cartão',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: [
                                for (final c in ledger.creditCards)
                                  DropdownMenuItem(
                                    value: c.id,
                                    child: Text(c.name),
                                  ),
                              ],
                              onChanged: (v) =>
                                  setDState(() => creditCardId = v),
                            ),
                          ),
                          if (existing == null) ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: DropdownButtonFormField<int>(
                                initialValue: installments,
                                decoration: const InputDecoration(
                                  labelText: 'Parcelas',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: [
                                  for (var p = 1; p <= 12; p++)
                                    DropdownMenuItem(
                                      value: p,
                                      child: Text('${p}x'),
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
                      const SizedBox(height: 8),
                    ] else if (ledger.accounts.isNotEmpty) ...[
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String?>(
                              initialValue: accountId,
                              decoration: InputDecoration(
                                labelText:
                                    txType == FinanceTransactionType.transfer
                                    ? 'Conta Origem'
                                    : 'Conta',
                                border: const OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: [
                                for (final a in ledger.accounts)
                                  DropdownMenuItem(
                                    value: a.id,
                                    child: Text(a.name),
                                  ),
                              ],
                              onChanged: (v) => setDState(() => accountId = v),
                            ),
                          ),
                          if (txType == FinanceTransactionType.transfer) ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: DropdownButtonFormField<String?>(
                                initialValue: destAccountId,
                                decoration: const InputDecoration(
                                  labelText: 'Conta Destino',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: [
                                  for (final a in ledger.accounts)
                                    DropdownMenuItem(
                                      value: a.id,
                                      child: Text(a.name),
                                    ),
                                ],
                                onChanged: (v) =>
                                    setDState(() => destAccountId = v),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.date_range, size: 17),
                            label: Text(
                              FinanceFormatters.formatShortDate(
                                '${selectedDate.year}-${selectedDate.month.toString().padLeft(2, '0')}-${selectedDate.day.toString().padLeft(2, '0')}',
                              ),
                            ),
                            onPressed: () async {
                              final p = await showDatePicker(
                                context: dCtx,
                                initialDate: selectedDate,
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2040),
                              );
                              if (p != null) setDState(() => selectedDate = p);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child:
                              DropdownButtonFormField<FinanceTransactionStatus>(
                                initialValue: status,
                                decoration: const InputDecoration(
                                  labelText: 'Situação',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: [
                                  for (final s
                                      in FinanceTransactionStatus.values)
                                    DropdownMenuItem(
                                      value: s,
                                      child: Text(s.label),
                                    ),
                                ],
                                onChanged: (v) {
                                  if (v != null) setDState(() => status = v);
                                },
                              ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<FinanceRecurrence>(
                            initialValue: recurrence,
                            decoration: const InputDecoration(
                              labelText: 'Recorrência',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: [
                              for (final r in FinanceRecurrence.values)
                                DropdownMenuItem(
                                  value: r,
                                  child: Text(r.label),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) setDState(() => recurrence = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: ctrls[3],
                            decoration: const InputDecoration(
                              labelText: 'Tags (vírgula)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Recibos / Anexos (${receipts.length})'),
                        TextButton.icon(
                          icon: const Icon(Icons.upload_file, size: 17),
                          label: const Text('Anexar Imagem / PDF'),
                          onPressed: () async {
                            final r = await _pickReceiptFile();
                            if (r != null) setDState(() => receipts.add(r));
                          },
                        ),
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
                key: const Key('btn_save_finance_tx'),
                onPressed: () async {
                  final cents = FinanceFormatters.parseCents(ctrls[1].text);
                  if (ctrls[0].text.trim().isEmpty || cents <= 0) return;
                  final iso =
                      '${selectedDate.year}-${selectedDate.month.toString().padLeft(2, '0')}-${selectedDate.day.toString().padLeft(2, '0')}';
                  final tags = ctrls[3].text
                      .split(',')
                      .map((e) => e.trim())
                      .where((e) => e.isNotEmpty)
                      .toList();
                  final tx = FinanceTransaction(
                    id: existing?.id ?? _uuid.v4(),
                    type: txType,
                    amountCents: cents,
                    description: ctrls[0].text.trim(),
                    category: category,
                    counterparty: ctrls[2].text.trim(),
                    accountId: useCard ? null : accountId,
                    destinationAccountId: destAccountId,
                    creditCardId: useCard ? creditCardId : null,
                    dateIso: iso,
                    status: status,
                    recurrence: recurrence,
                    tags: tags,
                    notes: ctrls[4].text.trim(),
                    receipts: receipts,
                  );
                  if (existing == null && useCard && installments > 1) {
                    await _repo.recordInstallments(
                      baseTx: tx,
                      totalInstallments: installments,
                    );
                  } else {
                    await _repo.recordTransaction(tx);
                  }
                  if (dCtx.mounted) Navigator.pop(dCtx, true);
                },
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lançamento salvo com segurança!')),
      );
    }
  }

  Future<FinanceReceiptRef?> _pickReceiptFile() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg', 'webp'],
    );
    final file = files.firstOrNull;
    if (file == null) return null;
    final bytes = await FinanceAttachmentStore.readPickedFileBytes(file);
    if (bytes == null || bytes.isEmpty) return null;
    final ext = (file.extension ?? '').toLowerCase();
    final mime = ext == 'pdf' ? 'application/pdf' : 'image/$ext';
    return _repo.createReceiptAttachment(
      fileName: file.name,
      mimeType: mime,
      bytes: bytes,
    );
  }

  Future<void> _attachFileToTransaction(FinanceTransaction tx) async {
    final rec = await _pickReceiptFile();
    if (rec == null) return;
    await _repo.recordTransaction(tx.copyWith(receipts: [...tx.receipts, rec]));
  }

  Future<void> _openReceiptViewer(FinanceReceiptRef rec) async {
    final bytes = await FinanceAttachmentStore.readBytes(
      localPath: rec.localPath,
      inlineBase64: rec.inlineBase64,
    );
    if (!mounted) return;
    if (bytes == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Arquivo do comprovante indisponível neste dispositivo.',
          ),
        ),
      );
      return;
    }
    if (rec.isPdf) {
      await BinaryFileSaver.saveBytes(
        fileName: rec.fileName,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar / Abrir Comprovante PDF',
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text(rec.fileName),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: Image.memory(bytes, fit: BoxFit.contain),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await BinaryFileSaver.saveBytes(
                fileName: rec.fileName,
                bytes: bytes,
                mimeType: rec.mimeType,
                dialogTitle: 'Exportar Comprovante',
              );
            },
            child: const Text('Baixar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportMonthlyReport(FinanceLedger ledger) async {
    final periodLabel = _filterMonth != null
        ? '${_filterMonth.toString().padLeft(2, '0')}/$_filterYear'
        : 'Histórico Completo';
    final filtered = _filterTransactions(ledger);
    final bytes = await FinancePdfService.generateMonthlyReportPdf(
      ledger: ledger,
      filteredTransactions: filtered,
      periodLabel: periodLabel,
      referenceDate: DateTime.now(),
    );
    await BinaryFileSaver.saveBytes(
      fileName: 'relatorio_financeiro_${periodLabel.replaceAll('/', '_')}.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      dialogTitle: 'Salvar Relatório Financeiro PDF',
    );
  }

  Future<void> _exportSingleReceiptPdf(
    FinanceTransaction tx, {
    required String accountName,
  }) async {
    final bytes = await FinancePdfService.generateReceiptPdf(
      transaction: tx,
      accountName: accountName,
    );
    await BinaryFileSaver.saveBytes(
      fileName: 'recibo_${tx.dateIso}.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      dialogTitle: 'Salvar Comprovante / Recibo PDF',
    );
  }
}
