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
import '../../finance/finance_category_catalog.dart';
import '../../finance/finance_currency_input_formatter.dart';
import '../../finance/finance_models.dart';
import '../../finance/finance_pdf_service.dart';
import '../../finance/finance_repository.dart';
import '../../finance/finance_yield_simulator.dart';
import '../../reports/binary_file_saver.dart';
import '../../sync/supabase_sync_service.dart';
import '../../sync/sync_engine.dart';
import '../providers.dart';
import '../widgets/collapsible_filter_header.dart';
import '../widgets/finance/finance_card_management_dialogs.dart';
import '../widgets/finance/finance_categories_and_subscriptions_tab.dart';
import '../widgets/finance/finance_month_navigator.dart';
import '../widgets/finance/finance_reports_charts_tab.dart';
import '../widgets/finance/finance_statement_import_dialog.dart';
import '../widgets/finance/finance_visual_helpers.dart';
import '../widgets/finance/finance_yield_simulator_dialog.dart';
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
  bool _syncBusy = false;
  bool _autoSettledThisSession = false;
  bool _maskValues = false;
  bool _showAllSummaryItems = false;
  int _forecastDays = 30;
  String _txTypeFilter =
      'all'; // 'all', 'income', 'expense', 'transfer', 'pending'
  String? _txCategoryFilter;
  bool _allPeriodsFilter = false;
  late int _selectedYear;
  late int _selectedMonth;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabCtrl = TabController(length: 5, vsync: this);
    final now = DateTime.now();
    _selectedYear = now.year;
    _selectedMonth = now.month;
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
      unawaited(_runAutoSettlementIfNeeded());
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
        if (ok) unawaited(_runAutoSettlementIfNeeded());
      }
    } catch (e, st) {
      AppLogger.warning('Falha na autenticação do módulo Finanças', e, st);
      if (mounted) {
        setState(() => _authBusy = false);
      }
    }
  }

  Future<void> _runAutoSettlementIfNeeded({bool force = false}) async {
    if (_autoSettledThisSession && !force) return;
    _autoSettledThisSession = true;
    try {
      final report = await _repo.processDueAutomaticTransactions(
        DateTime.now(),
      );
      if (report.totalChanges > 0 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${report.totalChanges} lançamento(s) automático(s) efetivado(s) na conta ao vencer!',
            ),
          ),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha na efetivação automática financeira', e, st);
    }
  }

  Future<void> _triggerManualSync() async {
    if (_syncBusy || !mounted) return;
    if (!SupabaseSyncService.isInitialized) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Dados salvos localmente offline. Conecte uma conta na nuvem para sincronizar entre aparelhos.',
          ),
        ),
      );
      return;
    }
    setState(() => _syncBusy = true);
    try {
      final syncService = ref.read(supabaseSyncServiceProvider);
      await syncService.ensureFreshSession();
      final unblock = await syncService.unblockAndResyncPendingQueue();
      final result = unblock.syncResult;
      if (!mounted) return;
      if (result.success) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result.message.isNotEmpty
                  ? result.message
                  : (result.successCount > 0
                        ? 'Sincronização concluída (${result.successCount} registro(s) atualizado(s)).'
                        : 'Finanças já estão sincronizadas com a nuvem.'),
            ),
          ),
        );
      } else {
        final err = result.errors.isNotEmpty
            ? result.errors.first
            : 'Falha ao sincronizar com a nuvem.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sincronização com avisos: $err'),
            backgroundColor: Colors.orange.shade800,
          ),
        );
      }
    } catch (e, st) {
      AppLogger.error('Erro na sincronização manual em Finanças', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao sincronizar Finanças: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _syncBusy = false);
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
    final now = DateTime.now();
    final horizon = ledger.buildTwelveMonthHorizon(
      now,
      monthsBack: 12,
      monthsForward: 12,
    );
    final selectedSheet = horizon.firstWhere(
      (s) => s.year == _selectedYear && s.month == _selectedMonth,
      orElse: () => ledger.buildMonthBalanceSheet(
        _selectedYear,
        _selectedMonth,
        anchorNow: now,
      ),
    );

    final syncQueue = ref.watch(syncQueueCountsProvider).value;
    final syncStatus = SupabaseSyncService.isInitialized
        ? ref.watch(syncStatusStreamProvider).value
        : null;
    final pendingSyncCount = syncQueue?.pending ?? 0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Finanças'),
        actions: [
          IconButton(
            key: const Key('btn_appbar_sync_finance'),
            tooltip: pendingSyncCount > 0
                ? 'Sincronizar Finanças ($pendingSyncCount pendente(s))'
                : 'Sincronizar Finanças agora',
            icon: (_syncBusy || syncStatus == SyncStatus.syncing)
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Badge(
                    isLabelVisible: pendingSyncCount > 0,
                    label: Text('$pendingSyncCount'),
                    child: Icon(
                      syncStatus == SyncStatus.error ||
                              syncStatus == SyncStatus.conflict
                          ? Icons.sync_problem_rounded
                          : Icons.sync_rounded,
                    ),
                  ),
            onPressed: _syncBusy ? null : _triggerManualSync,
          ),
          IconButton(
            key: const Key('btn_appbar_yield_simulator'),
            tooltip: 'Simulador de Rendimento Diário (120% CDI Mercado Pago)',
            icon: const Icon(Icons.trending_up_rounded),
            onPressed: () => showFinanceYieldSimulatorDialog(context: context),
          ),
          IconButton(
            key: const Key('btn_appbar_import_statement'),
            tooltip: 'Importar Extrato (Mercado Pago / CSV / OFX / PDF)',
            icon: const Icon(Icons.upload_file_outlined),
            onPressed: () => _openStatementImportFlow(ledger),
          ),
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
            tooltip: 'Exportar Relatório & Balancete PDF',
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: () => _exportMonthlyReport(
              ledger,
              sheet: selectedSheet,
              horizon: horizon,
            ),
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
            Tab(
              icon: Icon(Icons.pie_chart_outline_rounded),
              text: 'Balancete & Gráficos',
            ),
            Tab(icon: Icon(Icons.receipt_long_outlined), text: 'Lançamentos'),
            Tab(
              icon: Icon(Icons.account_balance_outlined),
              text: 'Contas, PIX & Cartões',
            ),
            Tab(
              icon: Icon(Icons.category_outlined),
              text: 'Categorias & Assinaturas',
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('fab_finance_new_tx'),
        onPressed: () => _openTransactionDialog(ledger),
        icon: const Icon(Icons.add),
        label: const Text('Lançamento'),
      ),
      body: Column(
        children: [
          FinanceMonthNavigator(
            horizon: horizon,
            selectedYear: _selectedYear,
            selectedMonth: _selectedMonth,
            maskValues: _maskValues,
            onSelectMonth: (ym) => setState(() {
              _selectedYear = ym.$1;
              _selectedMonth = ym.$2;
              _allPeriodsFilter = false;
            }),
            onJumpToCurrentMonth: () => setState(() {
              _selectedYear = now.year;
              _selectedMonth = now.month;
              _allPeriodsFilter = false;
            }),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabCtrl,
              children: [
                _buildDashboardTab(ledger, selectedSheet, horizon, isDark),
                FinanceReportsChartsTab(
                  ledger: ledger,
                  selectedSheet: selectedSheet,
                  horizon: horizon,
                  maskValues: _maskValues,
                  onExportPdf: () => _exportMonthlyReport(
                    ledger,
                    sheet: selectedSheet,
                    horizon: horizon,
                  ),
                  onFilterByCategory: (catName) {
                    setState(() {
                      _txCategoryFilter = catName;
                      _allPeriodsFilter = false;
                      _tabCtrl.animateTo(2);
                    });
                  },
                ),
                _buildTransactionsTab(ledger, selectedSheet, isDark),
                _buildAccountsAndCardsTab(ledger, selectedSheet, isDark),
                FinanceCategoriesAndSubscriptionsTab(
                  ledger: ledger,
                  selectedSheet: selectedSheet,
                  repo: _repo,
                  maskValues: _maskValues,
                  onAddRecurringTx: () => _openTransactionDialog(
                    ledger,
                    defaultRecurrence: FinanceRecurrence.monthly,
                  ),
                  onEditTransaction: (tx) =>
                      _openTransactionDialog(ledger, existing: tx),
                  onAddPiggy: () => _openPiggyDialog(ledger),
                  onEditPiggy: (p) => _openPiggyDialog(ledger, existing: p),
                  onMovePiggy: (p, dep) => _movePiggyDialog(ledger, p, dep),
                  onOpenCategoryExtract: (catName) {
                    setState(() {
                      _txCategoryFilter = catName;
                      _allPeriodsFilter = false;
                      _tabCtrl.animateTo(2);
                    });
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openStatementImportFlow(FinanceLedger ledger) async {
    final imported = await showFinanceStatementImportDialog(
      context: context,
      repo: _repo,
      ledger: ledger,
    );
    if (imported != null && imported > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$imported lançamento(s) importado(s) com sucesso!'),
        ),
      );
    }
  }

  // ===========================================================================
  // ABA 1: RESUMO DO MÊS SELECIONADO, SOBRA ANTERIOR & PREVISÃO DE CAIXA
  // ===========================================================================

  Widget _buildDashboardTab(
    FinanceLedger ledger,
    FinanceMonthBalanceSheet sheet,
    List<FinanceMonthBalanceSheet> horizon,
    bool isDark,
  ) {
    final now = DateTime.now();
    final consolidated = ledger.totalConsolidatedBalanceCents;
    final freeCash = ledger.freeAvailableCashCents(now);
    final totalPiggy = ledger.totalPiggyBanksCents;
    final forecast = ledger.buildCashflowForecast(now, days: _forecastDays);

    final pendingInSelectedMonth =
        sheet.monthTransactions
            .where(
              (t) =>
                  t.status == FinanceTransactionStatus.pending &&
                  (t.creditCardId == null || t.isCreditCardPayment),
            )
            .toList()
          ..sort((a, b) => a.dateIso.compareTo(b.dateIso));
    final sortedCats = sheet.categoryBreakdown;

    return ListView(
      key: const Key('finance_summary_listview'),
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
                    'Sobra Mês Anterior',
                    FinanceFormatters.brl(
                      sheet.openingBalanceCents,
                      masked: _maskValues,
                    ),
                    const Color(0xFF93C5FD),
                  ),
                  _heroChip(
                    'Sobra p/ Próx. Mês',
                    FinanceFormatters.brl(
                      sheet.closingBalanceCents,
                      masked: _maskValues,
                    ),
                    sheet.closingBalanceCents < 0
                        ? Colors.redAccent
                        : const Color(0xFF5EEAD4),
                  ),
                  _heroChip(
                    'Livre Hoje',
                    FinanceFormatters.brl(freeCash, masked: _maskValues),
                    freeCash < 0 ? Colors.redAccent : Colors.white,
                  ),
                  if (ledger.walletAccounts.isNotEmpty)
                    _heroChip(
                      'Dinheiro em Mãos',
                      FinanceFormatters.brl(
                        ledger.cashOnHandBalanceCents,
                        masked: _maskValues,
                      ),
                      const Color(0xFF86EFAC),
                    ),
                  _heroChip(
                    'Cofrinhos',
                    FinanceFormatters.brl(totalPiggy, masked: _maskValues),
                    const Color(0xFFFDE68A),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // KPIs Entradas vs Saídas (Confirmado + Previsto do Mês Selecionado)
        Row(
          children: [
            Expanded(
              child: _miniKpiCard(
                label: 'Entradas (${sheet.shortLabel})',
                value: FinanceFormatters.brl(
                  sheet.totalIncomeCents,
                  masked: _maskValues,
                ),
                sublabel: sheet.expectedIncomeCents > 0
                    ? 'Inclui ${FinanceFormatters.brl(sheet.expectedIncomeCents, masked: _maskValues)} prev.'
                    : null,
                color: const Color(0xFF0D9488),
                icon: Icons.south_west_rounded,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _miniKpiCard(
                label: 'Saídas (${sheet.shortLabel})',
                value: FinanceFormatters.brl(
                  sheet.totalExpenseCents,
                  masked: _maskValues,
                ),
                sublabel: sheet.creditCardBillsCents > 0
                    ? 'Cartões: ${FinanceFormatters.brl(sheet.creditCardBillsCents, masked: _maskValues)}'
                    : null,
                color: const Color(0xFFBE123C),
                icon: Icons.north_east_rounded,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // Banner Resultado Líquido + Importação Rápida Mercado Pago
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(
                  sheet.netResultCents >= 0
                      ? Icons.trending_up_rounded
                      : Icons.trending_down_rounded,
                  color: sheet.netResultCents >= 0
                      ? const Color(0xFF0D9488)
                      : Colors.redAccent,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Resultado ${sheet.label}: ${FinanceFormatters.brl(sheet.netResultCents, masked: _maskValues)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        'Poupança no mês: ${sheet.savingsRatePct.toStringAsFixed(1)}% · ${sheet.projectedEntries.length} assinatura(s)/fixa(s) previstas',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ],
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _openStatementImportFlow(ledger),
                  icon: const Icon(Icons.upload_file_outlined, size: 16),
                  label: const Text('Importar MP'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        _buildMonthlyCreditCardsCard(ledger, sheet, isDark),
        const SizedBox(height: 12),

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

        // Pendentes & Projeções no Mês Selecionado
        if (pendingInSelectedMonth.isNotEmpty ||
            sheet.projectedEntries.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'Vencimentos & Previsões · ${sheet.label}',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      if (pendingInSelectedMonth.length +
                              sheet.projectedEntries.length >
                          8)
                        TextButton(
                          onPressed: () => setState(
                            () => _showAllSummaryItems = !_showAllSummaryItems,
                          ),
                          child: Text(
                            _showAllSummaryItems
                                ? 'Mostrar menos'
                                : 'Ver todos (${pendingInSelectedMonth.length + sheet.projectedEntries.length})',
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final t
                      in (_showAllSummaryItems
                          ? pendingInSelectedMonth
                          : pendingInSelectedMonth.take(8)))
                    () {
                      final catMeta = ledger.resolveCategoryMeta(t.category);
                      final billCard =
                          t.isCreditCardPayment && t.creditCardId != null
                          ? ledger.creditCards
                                .where((c) => c.id == t.creditCardId)
                                .firstOrNull
                          : null;
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: FinanceCategoryAvatar(
                          category: catMeta,
                          size: 34,
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                t.displayDescription,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (t.autoExecuteOnDueDate)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0D9488)
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  '⚡ Auto',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF0F766E),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        subtitle: Text(
                          t.isCreditCardPayment
                              ? '${FinanceFormatters.formatShortDate(t.dateIso)} · Fatura Consolidada${t.autoExecuteOnDueDate ? ' · Débito automático' : ' · Pagamento manual'}'
                              : '${FinanceFormatters.formatShortDate(t.dateIso)} · ${catMeta.name}${t.autoExecuteOnDueDate ? ' · Efetiva auto no venc.' : ''}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${t.type == FinanceTransactionType.income ? '+' : '-'} ${FinanceFormatters.brl(t.amountCents, masked: _maskValues)}',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: t.type == FinanceTransactionType.income
                                    ? const Color(0xFF0D9488)
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 4),
                            if (t.isCreditCardPayment && billCard != null)
                              TextButton(
                                onPressed: () => showFinanceCardPaymentDialog(
                                  context,
                                  ledger: ledger,
                                  card: billCard,
                                  repo: _repo,
                                  invoiceYear: t.invoiceYear ?? sheet.year,
                                  invoiceMonth: t.invoiceMonth ?? sheet.month,
                                  maskValues: _maskValues,
                                ),
                                child: const Text('Pagar / Parte'),
                              )
                            else
                              TextButton(
                                onPressed: () =>
                                    _toggleStatusWithSeriesPrompt(t),
                                child: Text(
                                  t.autoExecuteOnDueDate
                                      ? 'Efetivar já'
                                      : (t.type == FinanceTransactionType.income
                                            ? 'Receber'
                                            : 'Pagar'),
                                ),
                              ),
                          ],
                        ),
                      );
                    }(),
                  for (final proj
                      in (_showAllSummaryItems
                          ? sheet.projectedEntries
                          : sheet.projectedEntries.take(8)))
                    () {
                      final catMeta = ledger.resolveCategoryMeta(
                        proj.sourceTx.category,
                      );
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: FinanceCategoryAvatar(
                          category: catMeta,
                          size: 34,
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                proj.sourceTx.description,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    (proj.sourceTx.autoExecuteOnDueDate
                                            ? const Color(0xFF0D9488)
                                            : Colors.amber)
                                        .withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                proj.sourceTx.autoExecuteOnDueDate
                                    ? '⚡ Recorrência Auto'
                                    : 'Recorrente Prev.',
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        subtitle: Text(
                          '${FinanceFormatters.formatShortDate(proj.effectiveDateIso)} · ${catMeta.name}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              FinanceFormatters.brl(
                                proj.sourceTx.amountCents,
                                masked: _maskValues,
                              ),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Editar série recorrente',
                              icon: const Icon(Icons.edit_outlined, size: 17),
                              onPressed: () => _openTransactionDialog(
                                ledger,
                                existing: proj.sourceTx,
                              ),
                            ),
                            TextButton(
                              onPressed: () =>
                                  _repo.materializeProjectedTransaction(proj),
                              child: const Text('Efetivar'),
                            ),
                          ],
                        ),
                      );
                    }(),
                  if (sheet.monthTransactions.any(
                    (t) => t.status == FinanceTransactionStatus.paid,
                  ))
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () {
                            setState(() => _allPeriodsFilter = false);
                            _tabCtrl.animateTo(2);
                          },
                          icon: const Icon(Icons.list_alt_rounded, size: 16),
                          label: Text(
                            '+ ${sheet.monthTransactions.where((t) => t.status == FinanceTransactionStatus.paid).length} efetivado(s) em ${sheet.shortLabel} · Ver em Lançamentos',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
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
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Gastos por Categoria · ${sheet.shortLabel}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                      TextButton(
                        onPressed: () => _tabCtrl.animateTo(1),
                        child: const Text('Ver Gráficos'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final entry in sortedCats.take(6)) ...[
                    Row(
                      children: [
                        FinanceCategoryAvatar(category: entry.meta, size: 28),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            entry.categoryName,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          FinanceFormatters.brl(
                            entry.totalCents,
                            masked: _maskValues,
                          ),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                            color: entry.isOverBudget ? Colors.redAccent : null,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                      value: entry.hasBudget
                          ? entry.budgetUsageRatio.clamp(0.0, 1.0)
                          : (sheet.totalExpenseCents <= 0
                                ? 0
                                : (entry.totalCents / sheet.totalExpenseCents)
                                      .clamp(0.0, 1.0)),
                      color: entry.isOverBudget
                          ? Colors.redAccent
                          : entry.meta.color,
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

  Widget _buildMonthlyCreditCardsCard(
    FinanceLedger ledger,
    FinanceMonthBalanceSheet sheet,
    bool isDark,
  ) {
    final totalInvoices = sheet.totalCardInvoicesCents;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.credit_card_rounded,
                      color: Color(0xFF7C3AED),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Faturas de Cartão · ${sheet.shortLabel}',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                          Text(
                            ledger.creditCards.isEmpty
                                ? 'Cadastre um cartão para acompanhar o valor da fatura no fim do mês'
                                : 'Total previsto das faturas no mês: ${FinanceFormatters.brl(totalInvoices, masked: _maskValues)}',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: isDark
                                  ? Colors.white70
                                  : Colors.blueGrey.shade700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                FilledButton.tonalIcon(
                  key: const Key('btn_summary_add_card_expense'),
                  icon: const Icon(Icons.add_shopping_cart_outlined, size: 16),
                  label: const Text('+ Gasto no Cartão'),
                  onPressed: () =>
                      _openTransactionDialog(ledger, initialUseCard: true),
                ),
              ],
            ),
            if (ledger.creditCards.isEmpty) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.add_card_outlined, size: 17),
                label: const Text('Cadastrar Primeiro Cartão'),
                onPressed: () => _openCardDialog(ledger),
              ),
            ] else ...[
              const SizedBox(height: 10),
              for (final card in ledger.creditCards)
                () {
                  final bill = sheet.cardBills
                      .where((b) => b.card.id == card.id)
                      .firstOrNull;
                  final now = DateTime.now();
                  final st = ledger.cardStatement(card, now);
                  final utilColor = st.utilizationPercent >= 70
                      ? Colors.redAccent
                      : (st.utilizationPercent >= 30
                            ? Colors.amber.shade800
                            : const Color(0xFF0D9488));
                  final brand = FinanceCategoryCatalog.detectBrand(
                    '${card.issuer} ${card.name}',
                  );
                  final billTotal = bill?.totalCents ?? 0;
                  final billOpen = bill?.pendingCents ?? 0;
                  final maxD = DateTime(sheet.year, sheet.month + 1, 0).day;
                  final dueDay = card.dueDay.clamp(1, maxD);
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.04)
                          : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFF7C3AED).withValues(alpha: 0.22),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            FinanceBrandAvatar(
                              brand: brand,
                              fallbackColor: FinanceCoverPreset.parseHexColor(
                                card.colorHex,
                                const Color(0xFF7C3AED),
                              ),
                              fallbackIcon: Icons.credit_card,
                              size: 30,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${card.name}${card.last4Digits.isNotEmpty ? ' ••${card.last4Digits}' : ''}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                  Text(
                                    'Fecha dia ${card.closingDay} · Vence ${dueDay.toString().padLeft(2, '0')}/${sheet.month.toString().padLeft(2, '0')} · ${bill?.items.length ?? 0} compra(s)${card.autoPayFromLinkedAccount ? ' · ⚡ Auto' : ''}',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  FinanceFormatters.brl(
                                    billTotal,
                                    masked: _maskValues,
                                  ),
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: billTotal > 0
                                        ? const Color(0xFF7C3AED)
                                        : null,
                                  ),
                                ),
                                if (billOpen > 0 && billOpen != billTotal)
                                  Text(
                                    'Em aberto: ${FinanceFormatters.brl(billOpen, masked: _maskValues)}',
                                    style: const TextStyle(fontSize: 10),
                                  )
                                else if (billTotal > 0 && billOpen == 0)
                                  const Text(
                                    'Fatura paga',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: Color(0xFF0D9488),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                              ],
                            ),
                            IconButton(
                              key: Key('btn_summary_quick_card_tx_${card.id}'),
                              tooltip: 'Lançar despesa em ${card.name}',
                              icon: const Icon(
                                Icons.add_circle_outline,
                                size: 20,
                                color: Color(0xFF7C3AED),
                              ),
                              onPressed: () => _openTransactionDialog(
                                ledger,
                                initialUseCard: true,
                                initialCreditCardId: card.id,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: (st.utilizationPercent / 100).clamp(0.0, 1.0),
                          minHeight: 5,
                          color: utilColor,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        const SizedBox(height: 4),
                        SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            spacing: 8,
                            runSpacing: 2,
                            children: [
                              Text(
                                'Usado: ${FinanceFormatters.brl(st.totalOpenCents, masked: _maskValues)}',
                                style: const TextStyle(fontSize: 10.5),
                              ),
                              Text(
                                'Disponível: ${FinanceFormatters.brl(st.availableLimitCents, masked: _maskValues)} / ${FinanceFormatters.brl(card.limitCents, masked: _maskValues)}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: utilColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (st.futureCyclesCents > 0 ||
                            billTotal != st.totalOpenCents) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Limite ocupado: ciclo atual ${FinanceFormatters.brl(st.currentCycleCents, masked: _maskValues)}'
                            '${st.futureCyclesCents > 0 ? ' · parcelas/próximas faturas ${FinanceFormatters.brl(st.futureCyclesCents, masked: _maskValues)}' : ''}',
                            style: TextStyle(
                              fontSize: 10,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.65)
                                  : const Color(0xFF475569),
                            ),
                          ),
                        ],
                        if (bill != null && bill.items.isNotEmpty) ...[
                          const Divider(height: 12),
                          _buildCardBillItemsPreview(
                            ledger,
                            bill,
                            maxItems: 3,
                            onSeeAll: () =>
                                _openCardStatementViewer(ledger, card),
                          ),
                        ] else ...[
                          () {
                            final activeDue =
                                FinanceLedger.cardDueDateForPurchase(card, now);
                            final activeBill = ledger
                                .buildMonthBalanceSheet(
                                  activeDue.year,
                                  activeDue.month,
                                  anchorNow: now,
                                )
                                .cardBills
                                .where((b) => b.card.id == card.id)
                                .firstOrNull;
                            if (activeBill == null ||
                                activeBill.items.isEmpty) {
                              return const SizedBox.shrink();
                            }
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Divider(height: 12),
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Text(
                                    'Compras do ciclo aberto atual (Fatura ${FinanceFormatters.monthYearShort(activeDue.year, activeDue.month)}):',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: isDark
                                          ? Colors.white70
                                          : const Color(0xFF475569),
                                    ),
                                  ),
                                ),
                                _buildCardBillItemsPreview(
                                  ledger,
                                  activeBill,
                                  maxItems: 3,
                                  onSeeAll: () =>
                                      _openCardStatementViewer(ledger, card),
                                ),
                              ],
                            );
                          }(),
                        ],
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            OutlinedButton.icon(
                              key: Key('btn_summary_view_card_${card.id}'),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              icon: const Icon(
                                Icons.receipt_long_outlined,
                                size: 15,
                              ),
                              label: const Text(
                                'Ver Lançamentos',
                                style: TextStyle(fontSize: 11.5),
                              ),
                              onPressed: () =>
                                  _openCardStatementViewer(ledger, card),
                            ),
                            if (ledger.accounts.isNotEmpty)
                              OutlinedButton.icon(
                                key: Key('btn_summary_pay_card_${card.id}'),
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                icon: const Icon(
                                  Icons.payments_outlined,
                                  size: 15,
                                ),
                                label: const Text(
                                  'Pagar / Abater',
                                  style: TextStyle(fontSize: 11.5),
                                ),
                                onPressed: () => showFinanceCardPaymentDialog(
                                  context,
                                  ledger: ledger,
                                  card: card,
                                  repo: _repo,
                                  invoiceYear: sheet.year,
                                  invoiceMonth: sheet.month,
                                  maskValues: _maskValues,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                }(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCardBillItemsPreview(
    FinanceLedger ledger,
    FinanceCardMonthBill bill, {
    int maxItems = 5,
    VoidCallback? onSeeAll,
  }) {
    final items = List<FinanceTransaction>.from(bill.items)
      ..sort((a, b) => b.dateIso.compareTo(a.dateIso));
    final visible = items.take(maxItems).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final item in visible)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Icon(
                  ledger.resolveCategoryMeta(item.category).iconData,
                  size: 14,
                  color: ledger.resolveCategoryMeta(item.category).color,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${FinanceFormatters.formatShortDate(item.dateIso)} · ${item.displayDescription}',
                    style: const TextStyle(fontSize: 11.5),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  FinanceFormatters.brl(item.amountCents, masked: _maskValues),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    decoration: item.status == FinanceTransactionStatus.paid
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
              ],
            ),
          ),
        if (items.length > maxItems && onSeeAll != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              onPressed: onSeeAll,
              child: Text('Ver todas as ${items.length} compras no cartão'),
            ),
          ),
      ],
    );
  }

  Widget _miniKpiCard({
    required String label,
    required String value,
    String? sublabel,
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
                  if (sublabel != null)
                    Text(
                      sublabel,
                      style: const TextStyle(fontSize: 10),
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
  // ABA 3: LANÇAMENTOS, BUSCA, IMPORTAÇÃO MERCADO PAGO & COMPROVANTES
  // ===========================================================================

  List<FinanceTransaction> _filterTransactions(FinanceLedger ledger) {
    final q = _txSearchCtrl.text.trim().toLowerCase();
    return ledger.transactions.where((t) {
      if (!_allPeriodsFilter) {
        final dt = t.parsedDate;
        if (dt == null ||
            dt.year != _selectedYear ||
            dt.month != _selectedMonth) {
          return false;
        }
      }
      if (_txCategoryFilter != null &&
          ledger.resolveCategoryMeta(t.category).name != _txCategoryFilter) {
        return false;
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
      if (_txTypeFilter == 'card' && t.creditCardId == null) {
        return false;
      }
      if (q.isNotEmpty) {
        final hay = [
          t.displayDescription,
          t.category,
          t.counterparty,
          t.notes,
          t.paymentMethod,
          if (t.externalId != null) t.externalId!,
          ...t.tags,
        ].join(' ').toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList()..sort((a, b) => b.dateIso.compareTo(a.dateIso));
  }

  Widget _buildTransactionsTab(
    FinanceLedger ledger,
    FinanceMonthBalanceSheet sheet,
    bool isDark,
  ) {
    final list = _filterTransactions(ledger);
    final accountById = {for (final a in ledger.accounts) a.id: a};
    final cardById = {for (final c in ledger.creditCards) c.id: c};
    final defaultAcc = ledger.defaultBankAccount;
    final allSortedDesc = List<FinanceTransaction>.from(ledger.transactions)
      ..sort((a, b) => b.dateIso.compareTo(a.dateIso));
    final defaultBalances = ledger.computeDefaultAccountBalancesInOrder(
      allSortedDesc,
    );
    final runningBalances = ledger.computeAccountRunningBalances();

    return CollapsibleFilterHeader(
      hasActiveFilters:
          _txSearchCtrl.text.isNotEmpty ||
          _txTypeFilter != 'all' ||
          _txCategoryFilter != null ||
          _allPeriodsFilter,
      header: Column(
        mainAxisSize: MainAxisSize.min,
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
                          hintText: 'Buscar lançamento, Mercado Pago, pessoa ou tag...',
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
                        _allPeriodsFilter
                            ? 'Todo Período'
                            : FinanceFormatters.monthYearShort(
                                _selectedYear,
                                _selectedMonth,
                              ),
                      ),
                      onPressed: () {
                        setState(() => _allPeriodsFilter = !_allPeriodsFilter);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final f in const [
                              ('all', 'Todos'),
                              ('income', 'Entradas'),
                              ('expense', 'Saídas'),
                              ('card', 'No Cartão'),
                              ('transfer', 'Transferências'),
                              ('pending', 'Futuros / A Pagar'),
                            ]) ...[
                              FilterChip(
                                label: Text(
                                  f.$2,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                selected: _txTypeFilter == f.$1,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) =>
                                    setState(() => _txTypeFilter = f.$1),
                              ),
                              const SizedBox(width: 6),
                            ],
                            if (_txCategoryFilter != null)
                              InputChip(
                                label: Text(
                                  _txCategoryFilter!,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                onDeleted: () =>
                                    setState(() => _txCategoryFilter = null),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      key: const Key('btn_tx_tab_add_card_expense'),
                      icon: const Icon(Icons.credit_card_outlined, size: 16),
                      label: const Text('+ Cartão'),
                      onPressed: () =>
                          _openTransactionDialog(ledger, initialUseCard: true),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.tonalIcon(
                      key: const Key('btn_open_statement_import'),
                      icon: const Icon(Icons.upload_file_outlined, size: 16),
                      label: const Text('Extrato MP'),
                      onPressed: () => _openStatementImportFlow(ledger),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_txCategoryFilter != null &&
              !_allPeriodsFilter &&
              list.any((t) {
                if (t.creditCardId == null || t.isCreditCardPayment) {
                  return false;
                }
                final c = cardById[t.creditCardId!];
                final dt = t.parsedDate;
                if (c == null || dt == null) return false;
                final due = FinanceLedger.cardDueDateForPurchase(c, dt);
                return due.year != _selectedYear || due.month != _selectedMonth;
              }))
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              color: const Color(0xFF7C3AED).withValues(alpha: 0.08),
              child: const Text(
                'Obs.: compras no cartão exibidas aqui pela data da compra entram no balancete do mês de vencimento da fatura.',
                style: TextStyle(fontSize: 12),
              ),
            ),
        ],
      ),
      child: (list.isEmpty && sheet.projectedEntries.isEmpty)
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Nenhum lançamento encontrado para este filtro.'),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () => _openStatementImportFlow(ledger),
                    icon: const Icon(Icons.upload_file_outlined, size: 18),
                    label: const Text('Importar Extrato Mercado Pago / OFX'),
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
              children: [
                for (final t in list)
                  () {
                    final isInc = t.type == FinanceTransactionType.income;
                    final isExp = t.type == FinanceTransactionType.expense;
                    final color = isInc
                        ? const Color(0xFF0D9488)
                        : (isExp
                              ? const Color(0xFFBE123C)
                              : AppTheme.primaryBlue);
                    final originCard = t.creditCardId != null
                        ? cardById[t.creditCardId!]
                        : null;
                    final linkedPayAcc =
                        t.isCreditCardPayment && t.accountId != null
                        ? accountById[t.accountId!]
                        : null;
                    final originName = t.creditCardId != null
                        ? (originCard?.name ?? 'Cartão')
                        : (t.accountId != null
                              ? (accountById[t.accountId!]?.name ?? 'Conta')
                              : '');
                    final cardInvoiceDue = t.isCreditCardPayment
                        ? (t.invoiceYear != null && t.invoiceMonth != null
                              ? DateTime(t.invoiceYear!, t.invoiceMonth!, 1)
                              : t.parsedDate)
                        : ((originCard != null && t.parsedDate != null)
                              ? FinanceLedger.cardDueDateForPurchase(
                                  originCard,
                                  t.parsedDate!,
                                )
                              : null);
                    final catMeta = ledger.resolveCategoryMeta(t.category);
                    final brand = FinanceCategoryCatalog.detectBrand(
                      '${t.counterparty} ${t.description}',
                    );

                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: brand != null
                            ? FinanceBrandAvatar(brand: brand, size: 40)
                            : FinanceCategoryAvatar(
                                category: catMeta,
                                size: 40,
                              ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                t.displayDescription,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${isExp ? '-' : (isInc ? '+' : '')} ${FinanceFormatters.brl(t.amountCents, masked: _maskValues)}',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: color,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            if (defaultAcc != null &&
                                defaultBalances.containsKey(t.id)) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerHighest
                                      .withValues(alpha: 0.7),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  'Saldo ${defaultAcc.name}: ${FinanceFormatters.brl(defaultBalances[t.id]!, masked: _maskValues)}',
                                  style: TextStyle(
                                    fontSize: 10.2,
                                    fontWeight: FontWeight.w600,
                                    color: defaultBalances[t.id]! < 0
                                        ? Colors.redAccent
                                        : Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ] else if (runningBalances.containsKey(t.id)) ...[
                              const SizedBox(width: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerHighest
                                      .withValues(alpha: 0.7),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  'Saldo ${FinanceFormatters.brl(runningBalances[t.id]!, masked: _maskValues)}',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: runningBalances[t.id]! < 0
                                        ? Colors.redAccent
                                        : Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              [
                                FinanceFormatters.formatShortDate(t.dateIso),
                                catMeta.name,
                                if (t.paymentMethod.isNotEmpty)
                                  t.paymentMethod.toUpperCase(),
                                if (originName.isNotEmpty) originName,
                                if (linkedPayAcc != null)
                                  'Conta: ${linkedPayAcc.name}',
                                if (cardInvoiceDue != null)
                                  'Fatura ${FinanceFormatters.monthYearShort(cardInvoiceDue.year, cardInvoiceDue.month)}',
                                if (t.status ==
                                    FinanceTransactionStatus.pending)
                                  (t.creditCardId != null &&
                                          !t.isCreditCardPayment)
                                      ? 'Na fatura (em aberto)'
                                      : 'Pendente',
                                if (t.autoExecuteOnDueDate)
                                  t.isCreditCardPayment
                                      ? 'Saída Automática'
                                      : 'Automático',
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
                            } else if (act == 'toggle_paid') {
                              if ((t.creditCardId != null &&
                                      originCard != null) &&
                                  (t.isCreditCardPayment ||
                                      t.status ==
                                          FinanceTransactionStatus.pending)) {
                                await showFinanceCardPaymentDialog(
                                  context,
                                  ledger: ledger,
                                  card: originCard,
                                  repo: _repo,
                                  invoiceYear:
                                      t.invoiceYear ??
                                      cardInvoiceDue?.year ??
                                      sheet.year,
                                  invoiceMonth:
                                      t.invoiceMonth ??
                                      cardInvoiceDue?.month ??
                                      sheet.month,
                                  maskValues: _maskValues,
                                );
                              } else {
                                await _toggleStatusWithSeriesPrompt(t);
                              }
                            } else if (act == 'edit') {
                              await _openTransactionDialog(ledger, existing: t);
                            } else if (act == 'delete') {
                              await _deleteWithSeriesPrompt(t);
                            }
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'toggle_paid',
                              child: Text(
                                (t.creditCardId != null &&
                                        originCard != null &&
                                        (t.isCreditCardPayment ||
                                            t.status ==
                                                FinanceTransactionStatus
                                                    .pending))
                                    ? 'Pagar / Abater Fatura (${cardInvoiceDue != null ? FinanceFormatters.monthYearShort(cardInvoiceDue.year, cardInvoiceDue.month) : sheet.shortLabel})...'
                                    : (t.status ==
                                              FinanceTransactionStatus.pending
                                          ? 'Marcar como Efetivado / Pago'
                                          : 'Reabrir como Pendente'),
                              ),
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
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(
                                t.isPartOfSeries
                                    ? 'Excluir (este ou toda a série)...'
                                    : 'Excluir',
                                style: const TextStyle(color: Colors.redAccent),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }(),
                if (!_allPeriodsFilter &&
                    _txCategoryFilter == null &&
                    sheet.projectedEntries.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Projeções Recorrentes para ${sheet.label}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (final proj in sheet.projectedEntries)
                    Card(
                      color: Colors.amber.withValues(alpha: 0.08),
                      margin: const EdgeInsets.only(bottom: 6),
                      child: ListTile(
                        dense: true,
                        leading: FinanceCategoryAvatar(
                          category: ledger.resolveCategoryMeta(
                            proj.sourceTx.category,
                          ),
                          size: 36,
                        ),
                        title: Text(
                          '${proj.sourceTx.description} (Previsto)',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${FinanceFormatters.formatShortDate(proj.effectiveDateIso)} · ${proj.sourceTx.category}${proj.sourceTx.autoExecuteOnDueDate ? ' · ⚡ Automático' : ''}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              FinanceFormatters.brl(
                                proj.sourceTx.amountCents,
                                masked: _maskValues,
                              ),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Editar série recorrente',
                              icon: const Icon(Icons.edit_outlined, size: 17),
                              onPressed: () => _openTransactionDialog(
                                ledger,
                                existing: proj.sourceTx,
                              ),
                            ),
                            const SizedBox(width: 4),
                            TextButton(
                              onPressed: () =>
                                  _repo.materializeProjectedTransaction(proj),
                              child: const Text('Efetivar'),
                            ),
                            PopupMenuButton<String>(
                              onSelected: (act) async {
                                if (act == 'delete_proj') {
                                  final scope = await showFinanceSeriesScopeDialog(
                                    context,
                                    title: 'Excluir projeção recorrente',
                                    subtitle:
                                        'Escolha o escopo para "${proj.sourceTx.description}":',
                                    sample: proj.sourceTx,
                                    isDelete: true,
                                  );
                                  if (scope != null) {
                                    await _repo.deleteOrSkipProjectedEntry(
                                      entry: proj,
                                      scope: scope,
                                    );
                                  }
                                }
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'delete_proj',
                                  child: Text(
                                    'Excluir / Parar recorrência...',
                                    style: TextStyle(color: Colors.redAccent),
                                  ),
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
    );
  }

  // ===========================================================================
  // ABA 4: CONTAS BANCÁRIAS, CHAVES PIX, DIVISÃO DE VALORES & CARTÕES
  // ===========================================================================

  Widget _buildAccountsAndCardsTab(
    FinanceLedger ledger,
    FinanceMonthBalanceSheet sheet,
    bool isDark,
  ) {
    final refDate = DateTime(_selectedYear, _selectedMonth, 1);
    final now = DateTime.now();
    return ListView(
      key: const Key('finance_accounts_cards_listview'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 92),
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            const Text(
              'Contas Bancárias & PIX',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.upload_file_outlined, size: 17),
                  label: const Text('Importar MP'),
                  onPressed: () => _openStatementImportFlow(ledger),
                ),
                if (ledger.walletAccounts.isEmpty)
                  OutlinedButton.icon(
                    key: const Key('btn_finance_add_cash_wallet'),
                    icon: const Icon(Icons.payments_outlined, size: 17),
                    label: const Text('Dinheiro em Mãos'),
                    onPressed: () => _openAccountDialog(
                      initialType: FinanceAccountType.wallet,
                      initialName: 'Dinheiro em mãos',
                    ),
                  ),
                if (ledger.accounts.any(
                  (a) => a.type != FinanceAccountType.wallet,
                ))
                  FilledButton.tonalIcon(
                    key: const Key('btn_finance_withdraw_to_cash'),
                    icon: const Icon(Icons.move_down_rounded, size: 17),
                    label: const Text('Sacar p/ Mãos'),
                    onPressed: () => _openWithdrawToCashFlow(ledger),
                  ),
                FilledButton.tonalIcon(
                  key: const Key('btn_finance_add_account'),
                  icon: const Icon(Icons.add, size: 17),
                  label: const Text('Nova Conta'),
                  onPressed: () => _openAccountDialog(),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (ledger.accounts.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Cadastre suas contas (Mercado Pago, Nubank, Itaú...) e suas chaves PIX (sem senhas!) para conciliar extratos e acompanhar saldos.',
              ),
            ),
          )
        else
          for (final acc in ledger.accounts)
            () {
              final alloc = ledger.accountAllocation(acc, refDate);
              final brand = acc.detectedBrand;
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          FinanceBrandAvatar(
                            brand: acc.type == FinanceAccountType.wallet
                                ? null
                                : brand,
                            fallbackIcon: acc.type == FinanceAccountType.wallet
                                ? Icons.payments_outlined
                                : Icons.account_balance_rounded,
                            fallbackColor: acc.type == FinanceAccountType.wallet
                                ? const Color(0xFF15803D)
                                : FinanceCoverPreset.parseHexColor(
                                    acc.colorHex,
                                    AppTheme.primaryBlue,
                                  ),
                            imageBase64: acc.imageBase64,
                            size: 40,
                          ),
                          const SizedBox(width: 10),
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
                            tooltip: 'Simular rendimento diário (CDI)',
                            icon: const Icon(
                              Icons.trending_up_rounded,
                              size: 19,
                            ),
                            onPressed: () => showFinanceYieldSimulatorDialog(
                              context: context,
                              initialPrincipalCents: acc.balanceCents > 0
                                  ? acc.balanceCents
                                  : 100000,
                              initialCdiMultiplierPercent:
                                  acc.cdiPercent ??
                                  FinanceYieldSimulator.mercadoPagoCdiPercent,
                              initialApplyMercadoPagoTierCap:
                                  acc.useMercadoPagoTierCap ||
                                  (acc.cdiPercent ?? 0) >= 115,
                              sourceLabel: acc.name,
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
                          if ((acc.cdiPercent ?? 0) > 0 && acc.balanceCents > 0)
                            () {
                              final sim = FinanceYieldSimulator.simulate(
                                principalCents: acc.balanceCents,
                                cdiMultiplierPercent: acc.cdiPercent!,
                                calendarDays: 30,
                                applyMercadoPagoTierCap:
                                    acc.useMercadoPagoTierCap,
                              );
                              return Text(
                                'CDI ${acc.cdiPercent!.toStringAsFixed(0)}%: +${FinanceFormatters.brl(sim.dailyGrossYieldCents, masked: _maskValues)}/DU (+${FinanceFormatters.brl(sim.monthlyNetYieldCents, masked: _maskValues)}/mês líq.)',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.green.shade800,
                                ),
                              );
                            }(),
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
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            const Text(
              'Cartões de Crédito & Faturas',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.icon(
                  key: const Key('btn_cards_tab_add_expense'),
                  icon: const Icon(Icons.add_shopping_cart_outlined, size: 17),
                  label: const Text('Despesa no Cartão'),
                  onPressed: () =>
                      _openTransactionDialog(ledger, initialUseCard: true),
                ),
                FilledButton.tonalIcon(
                  key: const Key('btn_finance_add_card'),
                  icon: const Icon(Icons.add_card_outlined, size: 17),
                  label: const Text('Novo Cartão'),
                  onPressed: () => _openCardDialog(ledger),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (ledger.creditCards.isNotEmpty) ...[
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF7C3AED).withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: const Color(0xFF7C3AED).withValues(alpha: 0.30),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.receipt_long_rounded,
                  color: Color(0xFF7C3AED),
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Consolidado das Faturas — ${sheet.label}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        'Em aberto: ${FinanceFormatters.brl(sheet.creditCardBillsCents, masked: _maskValues)} · Total do mês: ${FinanceFormatters.brl(sheet.totalCardInvoicesCents, masked: _maskValues)}',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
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
              final selectedBill = sheet.cardBills
                  .where((b) => b.card.id == card.id)
                  .firstOrNull;
              final utilColor = st.utilizationPercent >= 70
                  ? Colors.redAccent
                  : (st.utilizationPercent >= 30
                        ? Colors.amber.shade800
                        : const Color(0xFF0D9488));
              final cardBrand = FinanceCategoryCatalog.detectBrand(
                '${card.issuer} ${card.name}',
              );
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          FinanceBrandAvatar(
                            brand: cardBrand,
                            fallbackColor: FinanceCoverPreset.parseHexColor(
                              card.colorHex,
                              const Color(0xFF7C3AED),
                            ),
                            fallbackIcon: Icons.credit_card,
                            size: 36,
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
                            'Fecha ${card.closingDay} · Vence ${card.dueDay}',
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
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 12,
                          runSpacing: 4,
                          children: [
                            Text(
                              'Fatura ${sheet.shortLabel}: ${FinanceFormatters.brl(selectedBill?.totalCents ?? 0, masked: _maskValues)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              'Disponível: ${FinanceFormatters.brl(st.availableLimitCents, masked: _maskValues)} / ${FinanceFormatters.brl(card.limitCents, masked: _maskValues)}',
                              style: TextStyle(
                                color: utilColor,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        'Limite utilizado total: ${FinanceFormatters.brl(st.totalOpenCents, masked: _maskValues)} · ${card.autoPayFromLinkedAccount ? 'Débito automático no vencimento' : 'Pagamento manual no vencimento'}',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      if (st.currentCycleCents !=
                              (selectedBill?.totalCents ?? 0) ||
                          st.futureCyclesCents > 0)
                        Text(
                          'Ciclo atual em aberto: ${FinanceFormatters.brl(st.currentCycleCents, masked: _maskValues)} · Parcelas futuras: ${FinanceFormatters.brl(st.futureCyclesCents, masked: _maskValues)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      if (selectedBill != null &&
                          selectedBill.items.isNotEmpty) ...[
                        const Divider(height: 14),
                        _buildCardBillItemsPreview(
                          ledger,
                          selectedBill,
                          maxItems: 6,
                          onSeeAll: () =>
                              _openCardStatementViewer(ledger, card),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            key: Key('btn_view_card_txs_${card.id}'),
                            icon: const Icon(
                              Icons.receipt_long_outlined,
                              size: 17,
                            ),
                            label: const Text('Ver Lançamentos'),
                            onPressed: () =>
                                _openCardStatementViewer(ledger, card),
                          ),
                          FilledButton.tonalIcon(
                            key: Key('btn_launch_on_card_${card.id}'),
                            icon: const Icon(Icons.add_card_outlined, size: 17),
                            label: const Text('Lançar Despesa neste Cartão'),
                            onPressed: () => _openTransactionDialog(
                              ledger,
                              initialUseCard: true,
                              initialCreditCardId: card.id,
                            ),
                          ),
                          if (ledger.accounts.isNotEmpty)
                            OutlinedButton.icon(
                              key: Key('btn_pay_card_partial_${card.id}'),
                              icon: const Icon(
                                Icons.payments_outlined,
                                size: 17,
                              ),
                              label: Text(
                                (selectedBill?.pendingCents ?? 0) > 0
                                    ? 'Pagar / Abater (${FinanceFormatters.brl(selectedBill!.pendingCents, masked: _maskValues)})'
                                    : (st.totalOpenCents > 0
                                          ? 'Abater Limite'
                                          : 'Adiantar Fatura'),
                              ),
                              onPressed: () => _payCreditCardFlow(ledger, card),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }(),
      ],
    );
  }

  // ===========================================================================
  // DIÁLOGOS & EXPORTAÇÕES PDF/ANEXOS
  // ===========================================================================

  Future<void> _openAccountDialog({
    FinanceAccount? existing,
    FinanceAccountType? initialType,
    String? initialName,
  }) async {
    var type = existing?.type ?? initialType ?? FinanceAccountType.checking;
    var includeInTotal = existing?.includeInTotal ?? true;
    var useMercadoPagoTierCap = existing?.useMercadoPagoTierCap ?? true;
    final pixKeys = List<FinancePixKey>.from(existing?.pixKeys ?? const []);

    final saved = await showDialog<FinanceAccount>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: [
          existing?.name ?? initialName ?? '',
          existing?.institution ?? '',
          existing?.holderName ?? '',
          existing?.agency ?? '',
          existing?.accountNumber ?? '',
          existing != null
              ? BrazilCurrencyInputFormatter.formatCentsForInput(
                  existing.balanceCents,
                )
              : '0,00',
          existing?.cdiPercent != null
              ? existing!.cdiPercent!.toStringAsFixed(0)
              : '',
        ],
        builder: (dCtx, ctrls) {
          final nameCtrl = ctrls[0];
          final instCtrl = ctrls[1];
          final holderCtrl = ctrls[2];
          final agCtrl = ctrls[3];
          final numCtrl = ctrls[4];
          final balCtrl = ctrls[5];
          final cdiCtrl = ctrls[6];
          String? accError;
          return StatefulBuilder(
            builder: (dCtx, setDState) {
              final isWallet = type == FinanceAccountType.wallet;
              return AlertDialog(
                title: Text(
                  existing == null
                      ? (isWallet ? 'Dinheiro em Mãos' : 'Nova Conta Bancária')
                      : (isWallet ? 'Editar Dinheiro em Mãos' : 'Editar Conta'),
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
                          decoration: InputDecoration(
                            labelText: isWallet
                                ? 'Nome (ex: Dinheiro em mãos, Carteira)'
                                : 'Nome da Conta (ex: Nubank, Mercado Pago)',
                            border: const OutlineInputBorder(),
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
                        if (isWallet)
                          TextField(
                            controller: balCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              signed: true,
                            ),
                            inputFormatters: const [
                              BrazilCurrencyInputFormatter(
                                allowNegative: false,
                              ),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Valor em Mãos Agora (R\$)',
                              prefixText: 'R\$ ',
                              prefixIcon: Icon(Icons.payments_outlined),
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          )
                        else ...[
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
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        signed: true,
                                      ),
                                  inputFormatters: const [
                                    BrazilCurrencyInputFormatter(
                                      allowNegative: true,
                                    ),
                                  ],
                                  decoration: const InputDecoration(
                                    labelText: 'Saldo Atual (R\$)',
                                    prefixText: 'R\$ ',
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
                                  controller: cdiCtrl,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  onChanged: (_) => setDState(() {}),
                                  decoration: const InputDecoration(
                                    labelText: 'Rendimento % CDI (opcional)',
                                    hintText: 'Ex: 120 (Mercado Pago)',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              ActionChip(
                                label: const Text('MP 120% CDI'),
                                onPressed: () {
                                  setDState(() {
                                    cdiCtrl.text = '120';
                                    useMercadoPagoTierCap = true;
                                  });
                                },
                              ),
                            ],
                          ),
                        ],
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: const Text(
                            'Incluir no saldo consolidado',
                            style: TextStyle(fontSize: 12.5),
                          ),
                          value: includeInTotal,
                          onChanged: (v) => setDState(() => includeInTotal = v),
                        ),
                        if (!isWallet) ...[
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
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                ),
                                onPressed: () =>
                                    setDState(() => pixKeys.removeAt(i)),
                              ),
                            ),
                        ],
                        if (accError != null)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                accError!,
                                style: const TextStyle(
                                  color: Colors.redAccent,
                                  fontSize: 12,
                                ),
                              ),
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
                      if (nameCtrl.text.trim().isEmpty) {
                        setDState(() => accError = 'Informe o nome da conta.');
                        return;
                      }
                      final parsedCdi = double.tryParse(
                        cdiCtrl.text.trim().replaceAll(',', '.'),
                      );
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
                              includeInTotal: includeInTotal,
                              cdiPercent: parsedCdi,
                              clearCdiPercent: parsedCdi == null,
                              useMercadoPagoTierCap: useMercadoPagoTierCap,
                              pixKeys: pixKeys,
                            ),
                      );
                    },
                    child: const Text('Salvar'),
                  ),
                ],
              );
            },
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

  Future<FinanceCreditCard?> _openCardDialog(
    FinanceLedger ledger, {
    FinanceCreditCard? existing,
  }) async {
    String? linkedAccountId =
        (existing?.linkedAccountId != null &&
            ledger.accounts.any((a) => a.id == existing!.linkedAccountId))
        ? existing!.linkedAccountId
        : (ledger.accounts.isNotEmpty ? ledger.accounts.first.id : null);
    // Padrão: faturas de cartão descontam automaticamente da conta na data de vencimento
    // (usuário pode alterar quando precisar).
    var autoPayFromLinkedAccount =
        existing?.autoPayFromLinkedAccount ?? (linkedAccountId != null);
    final saved = await showDialog<FinanceCreditCard>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: [
          existing?.name ?? '',
          existing?.issuer ?? '',
          existing?.last4Digits ?? '',
          existing != null
              ? BrazilCurrencyInputFormatter.formatCentsForInput(
                  existing.limitCents,
                )
              : '1.000,00',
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
                      key: const Key('field_card_name'),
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
                      inputFormatters: const [BrazilCurrencyInputFormatter()],
                      decoration: const InputDecoration(
                        labelText: 'Limite Total (R\$)',
                        prefixText: 'R\$ ',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('field_card_closing_day'),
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
                            key: const Key('field_card_due_day'),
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
                        initialValue:
                            ledger.accounts.any((a) => a.id == linkedAccountId)
                            ? linkedAccountId
                            : null,
                        decoration: const InputDecoration(
                          labelText: 'Conta de Débito Padrão',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          for (final a in ledger.accounts)
                            DropdownMenuItem(value: a.id, child: Text(a.name)),
                        ],
                        onChanged: (v) => setDState(() {
                          final wasNull = linkedAccountId == null;
                          linkedAccountId = v;
                          if (wasNull && v != null && existing == null) {
                            autoPayFromLinkedAccount = true;
                          }
                        }),
                      ),
                      if (linkedAccountId != null)
                        SwitchListTile.adaptive(
                          key: const Key('switch_card_auto_pay'),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: const Text(
                            'Pagar fatura automaticamente no vencimento',
                            style: TextStyle(fontSize: 13),
                          ),
                          subtitle: const Text(
                            'Ao vencer a fatura, debita automaticamente o ciclo fechado da conta padrão',
                            style: TextStyle(fontSize: 11),
                          ),
                          value: autoPayFromLinkedAccount,
                          onChanged: (v) =>
                              setDState(() => autoPayFromLinkedAccount = v),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              if (existing != null)
                TextButton(
                  key: const Key('btn_delete_finance_card'),
                  onPressed: () async {
                    final confirm = await showDialog<bool>(
                      context: dCtx,
                      builder: (cCtx) => AlertDialog(
                        title: const Text('Excluir Cartão'),
                        content: Text(
                          'Remover "${existing.name}" da lista de cartões? Os lançamentos históricos permanecerão salvos.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(cCtx, false),
                            child: const Text('Cancelar'),
                          ),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.redAccent,
                            ),
                            onPressed: () => Navigator.pop(cCtx, true),
                            child: const Text('Excluir'),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true && dCtx.mounted) {
                      await _repo.deleteCreditCard(existing.id);
                      if (dCtx.mounted) Navigator.pop(dCtx);
                    }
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
                key: const Key('btn_save_finance_card'),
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
                          autoPayFromLinkedAccount: autoPayFromLinkedAccount,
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
    return saved;
  }

  Future<void> _payCreditCardFlow(
    FinanceLedger ledger,
    FinanceCreditCard card,
  ) async {
    await showFinanceCardPaymentDialog(
      context,
      ledger: ledger,
      card: card,
      repo: _repo,
      invoiceYear: _selectedYear,
      invoiceMonth: _selectedMonth,
      maskValues: _maskValues,
    );
  }

  Future<void> _openCardStatementViewer(
    FinanceLedger ledger,
    FinanceCreditCard card,
  ) async {
    await showFinanceCardStatementDialog(
      context,
      initialLedger: ledger,
      card: card,
      repo: _repo,
      selectedYear: _selectedYear,
      selectedMonth: _selectedMonth,
      maskValues: _maskValues,
      onAddCharge: () => _openTransactionDialog(
        ledger,
        initialUseCard: true,
        initialCreditCardId: card.id,
      ),
      onEditTx: (curLedger, tx) =>
          _openTransactionDialog(curLedger, existing: tx),
      onDeleteTx: _deleteWithSeriesPrompt,
    );
  }

  Future<void> _deleteWithSeriesPrompt(FinanceTransaction tx) async {
    if (tx.isPartOfSeries) {
      final scope = await showFinanceSeriesScopeDialog(
        context,
        title: 'Excluir lançamento da série',
        subtitle:
            'Escolha quais lançamentos de "${tx.description}" deseja remover:',
        sample: tx,
        isDelete: true,
      );
      if (scope != null) {
        await _repo.deleteSeriesTransactions(anchorTx: tx, scope: scope);
      }
      return;
    }
    await _repo.deleteTransaction(tx.id);
  }

  Future<void> _toggleStatusWithSeriesPrompt(FinanceTransaction tx) async {
    if (tx.isPartOfSeries) {
      final targetLabel = tx.status == FinanceTransactionStatus.paid
          ? 'Reabrir como Pendente'
          : 'Efetivar / Pagar';
      final scope = await showFinanceSeriesScopeDialog(
        context,
        title: targetLabel,
        subtitle:
            'Aplicar alteração de situação em "${tx.description}" apenas neste mês ou na série (${tx.recurrence.label})?',
        sample: tx,
      );
      if (scope != null) {
        await _repo.toggleTransactionPaidStatus(tx, scope: scope);
      }
      return;
    }
    await _repo.toggleTransactionPaidStatus(tx);
  }

  Future<void> _openPiggyDialog(
    FinanceLedger ledger, {
    FinancePiggyBank? existing,
  }) async {
    String? accountId =
        (existing?.accountId != null &&
            ledger.accounts.any((a) => a.id == existing!.accountId))
        ? existing!.accountId
        : null;
    var useMercadoPagoTierCap = existing?.useMercadoPagoTierCap ?? true;
    final saved = await showDialog<FinancePiggyBank>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: [
          existing?.name ?? '',
          existing != null
              ? BrazilCurrencyInputFormatter.formatCentsForInput(
                  existing.currentCents,
                )
              : '0,00',
          existing != null
              ? BrazilCurrencyInputFormatter.formatCentsForInput(
                  existing.targetCents,
                )
              : '5.000,00',
          existing?.cdiPercent != null
              ? existing!.cdiPercent!.toStringAsFixed(0)
              : (existing == null ? '120' : ''),
        ],
        builder: (dCtx, ctrls) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              existing == null ? 'Novo Cofrinho / Meta' : 'Editar Cofrinho',
            ),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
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
                            inputFormatters: const [
                              BrazilCurrencyInputFormatter(),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Saldo Inicial (R\$)',
                              prefixText: 'R\$ ',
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
                            inputFormatters: const [
                              BrazilCurrencyInputFormatter(),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Meta (R\$)',
                              prefixText: 'R\$ ',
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
                            controller: ctrls[3],
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Rendimento % CDI (opcional)',
                              hintText: 'Ex: 120 (Cofrinho Mercado Pago)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ActionChip(
                          label: const Text('120% MP'),
                          onPressed: () => setDState(() {
                            ctrls[3].text = '120';
                            useMercadoPagoTierCap = true;
                          }),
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
            ),
            actions: [
              if (existing != null)
                TextButton(
                  key: const Key('btn_delete_finance_piggy'),
                  onPressed: () async {
                    final confirm = await showDialog<bool>(
                      context: dCtx,
                      builder: (cCtx) => AlertDialog(
                        title: const Text('Excluir Cofrinho / Meta'),
                        content: Text(
                          'Remover "${existing.name}"? O histórico anterior permanece intacto.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(cCtx, false),
                            child: const Text('Cancelar'),
                          ),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.redAccent,
                            ),
                            onPressed: () => Navigator.pop(cCtx, true),
                            child: const Text('Excluir'),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true && dCtx.mounted) {
                      await _repo.deletePiggyBank(existing.id);
                      if (dCtx.mounted) Navigator.pop(dCtx);
                    }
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
                  if (ctrls[0].text.trim().isEmpty) return;
                  final parsedCdi = double.tryParse(
                    ctrls[3].text.trim().replaceAll(',', '.'),
                  );
                  Navigator.pop(
                    dCtx,
                    (existing ?? FinancePiggyBank(id: _uuid.v4(), name: ''))
                        .copyWith(
                          name: ctrls[0].text.trim(),
                          accountId: accountId,
                          clearAccountId: accountId == null,
                          currentCents: FinanceFormatters.parseCents(
                            ctrls[1].text,
                          ),
                          targetCents: FinanceFormatters.parseCents(
                            ctrls[2].text,
                          ),
                          cdiPercent: parsedCdi,
                          clearCdiPercent: parsedCdi == null,
                          useMercadoPagoTierCap: useMercadoPagoTierCap,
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
      builder: (dCtx) {
        String? errMsg;
        return ManagedTextControllers(
          initialTexts: const [''],
          builder: (dCtx, ctrls) => StatefulBuilder(
            builder: (dCtx, setDState) => AlertDialog(
              title: Text(
                deposit
                    ? 'Aportar em ${piggy.name}'
                    : 'Resgatar de ${piggy.name}',
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: ctrls[0],
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    inputFormatters: const [BrazilCurrencyInputFormatter()],
                    decoration: InputDecoration(
                      labelText: 'Valor (R\$)',
                      prefixText: 'R\$ ',
                      errorText: errMsg,
                      border: const OutlineInputBorder(),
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
                    final val = FinanceFormatters.parseCents(ctrls[0].text);
                    if (val <= 0) {
                      setDState(
                        () => errMsg = 'Informe um valor maior que R\$ 0,00.',
                      );
                      return;
                    }
                    Navigator.pop(dCtx, deposit ? val : -val);
                  },
                  child: const Text('Confirmar'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (cents != null && cents != 0) {
      await _repo.movePiggyBankAmount(
        piggyId: piggy.id,
        deltaCents: cents,
        accountId: piggy.accountId ?? ledger.accounts.firstOrNull?.id,
      );
    }
  }

  Future<void> _openWithdrawToCashFlow(
    FinanceLedger ledger, {
    String? sourceAccountId,
  }) async {
    final bankAccounts = ledger.accounts
        .where((a) => a.type != FinanceAccountType.wallet)
        .toList();
    if (bankAccounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cadastre uma conta bancária antes de fazer um saque.'),
        ),
      );
      return;
    }

    var currentLedger = ledger;
    var wallet = currentLedger.walletAccounts.firstOrNull;
    if (wallet == null) {
      wallet = FinanceAccount(
        id: _uuid.v4(),
        name: 'Dinheiro em mãos',
        type: FinanceAccountType.wallet,
        balanceCents: 0,
        includeInTotal: true,
        colorHex: '#15803D',
      );
      await _repo.upsertAccount(wallet);
      currentLedger = currentLedger.copyWith(
        accounts: [...currentLedger.accounts, wallet],
      );
    }

    if (!mounted) return;
    final fromId =
        (sourceAccountId != null &&
            bankAccounts.any((a) => a.id == sourceAccountId))
        ? sourceAccountId
        : bankAccounts.first.id;
    await _openTransactionDialog(
      currentLedger,
      initialType: FinanceTransactionType.transfer,
      initialAccountId: fromId,
      initialDestinationAccountId: wallet.id,
      initialDescription: 'Saque para dinheiro em mãos',
    );
  }

  Future<void> _openTransactionDialog(
    FinanceLedger ledger, {
    FinanceTransaction? existing,
    FinanceRecurrence? defaultRecurrence,
    bool initialUseCard = false,
    String? initialCreditCardId,
    FinanceTransactionType? initialType,
    String? initialAccountId,
    String? initialDestinationAccountId,
    String? initialDescription,
  }) async {
    final now = DateTime.now();
    final viewingFutureMonth =
        _selectedYear > now.year ||
        (_selectedYear == now.year && _selectedMonth > now.month);
    final maxDaySel = DateTime(_selectedYear, _selectedMonth + 1, 0).day;
    final defaultDateForSelectedMonth = DateTime(
      _selectedYear,
      _selectedMonth,
      now.day.clamp(1, maxDaySel),
    );

    var cardsList = List<FinanceCreditCard>.from(ledger.creditCards);
    var txType =
        existing?.type ?? initialType ?? FinanceTransactionType.expense;
    var creditCardId =
        existing?.creditCardId ??
        initialCreditCardId ??
        (initialUseCard ? cardsList.firstOrNull?.id : null);
    if (creditCardId != null && !cardsList.any((c) => c.id == creditCardId)) {
      creditCardId = cardsList.firstOrNull?.id;
    }
    var useCard =
        (existing?.creditCardId != null || initialUseCard) &&
        txType == FinanceTransactionType.expense;
    var status =
        existing?.status ??
        ((viewingFutureMonth || useCard)
            ? FinanceTransactionStatus.pending
            : FinanceTransactionStatus.paid);
    var recurrence =
        existing?.recurrence ?? defaultRecurrence ?? FinanceRecurrence.none;
    final catNames = ledger.allCategories;
    var category = existing != null
        ? ledger.resolveCategoryMeta(existing.category).name
        : (catNames.isNotEmpty ? catNames.first : 'Outros');
    var accountId =
        existing?.accountId ??
        initialAccountId ??
        ledger.accounts.firstOrNull?.id;
    if (accountId != null && !ledger.accounts.any((a) => a.id == accountId)) {
      accountId = ledger.accounts.firstOrNull?.id;
    }
    var destAccountId =
        existing?.destinationAccountId ?? initialDestinationAccountId;
    if (destAccountId != null &&
        !ledger.accounts.any((a) => a.id == destAccountId)) {
      destAccountId = null;
    }
    var installments = 1;
    var amountIsPerInstallment = false;
    var isContinuousRecurrence = true;
    var autoExecute =
        existing?.autoExecuteOnDueDate ??
        (recurrence != FinanceRecurrence.none);
    final pickedDate = existing?.parsedDate ?? defaultDateForSelectedMonth;
    var selectedDate = pickedDate;
    String? cardError;
    String? formError;
    final receipts = List<FinanceReceiptRef>.from(
      existing?.receipts ?? const [],
    );

    final saved = await showDialog<bool>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: [
          existing?.description ?? initialDescription ?? '',
          existing != null
              ? BrazilCurrencyInputFormatter.formatCentsForInput(
                  existing.amountCents,
                )
              : '',
          existing?.counterparty ?? '',
          existing?.tags.join(', ') ?? '',
          existing?.notes ?? '',
          '1',
          '12',
        ],
        builder: (dCtx, ctrls) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              existing != null
                  ? 'Editar Lançamento'
                  : (useCard
                        ? 'Nova Despesa no Cartão de Crédito'
                        : 'Novo Lançamento'),
            ),
            content: SizedBox(
              width: 520,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: (MediaQuery.sizeOf(dCtx).height * 0.72).clamp(
                    240.0,
                    620.0,
                  ),
                ),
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
                        onSelectionChanged: (s) => setDState(() {
                          txType = s.first;
                          if (txType != FinanceTransactionType.expense) {
                            useCard = false;
                            creditCardId = null;
                            cardError = null;
                          }
                        }),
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
                              inputFormatters: const [
                                BrazilCurrencyInputFormatter(),
                              ],
                              onChanged: (_) {
                                if (formError != null) {
                                  setDState(() => formError = null);
                                }
                              },
                              decoration: const InputDecoration(
                                labelText: 'Valor R\$ *',
                                prefixText: 'R\$ ',
                                hintText: '0,00',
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
                                for (final cat in ledger.effectiveCategories)
                                  DropdownMenuItem(
                                    value: cat.name,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          cat.iconData,
                                          size: 16,
                                          color: cat.color,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            cat.name,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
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
                      if (txType == FinanceTransactionType.expense) ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Forma de Pagamento',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Theme.of(dCtx).textTheme.bodySmall?.color,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<bool>(
                            key: const Key('seg_tx_payment_mode'),
                            segments: const [
                              ButtonSegment(
                                value: false,
                                icon: Icon(
                                  Icons.account_balance_wallet_outlined,
                                  size: 16,
                                ),
                                label: Text('Conta / PIX'),
                              ),
                              ButtonSegment(
                                value: true,
                                icon: Icon(Icons.credit_card_rounded, size: 16),
                                label: Text('Cartão de Crédito'),
                              ),
                            ],
                            selected: {useCard},
                            onSelectionChanged: (s) {
                              final v = s.first;
                              setDState(() {
                                useCard = v;
                                cardError = null;
                                if (v) {
                                  creditCardId ??= cardsList.firstOrNull?.id;
                                  status = FinanceTransactionStatus.pending;
                                } else {
                                  creditCardId = null;
                                }
                              });
                            },
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (useCard && cardsList.isEmpty) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF7C3AED)
                                .withValues(alpha: 0.09),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: const Color(0xFF7C3AED)
                                  .withValues(alpha: 0.35),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Nenhum cartão cadastrado ainda. Cadastre o fechamento e o vencimento para calcular a fatura automaticamente:',
                                style: TextStyle(fontSize: 12),
                              ),
                              const SizedBox(height: 8),
                              FilledButton.tonalIcon(
                                key: const Key('btn_inline_add_card_in_tx'),
                                icon: const Icon(
                                  Icons.add_card_outlined,
                                  size: 17,
                                ),
                                label: const Text('Cadastrar Cartão Agora'),
                                onPressed: () async {
                                  final created = await _openCardDialog(ledger);
                                  if (created != null && dCtx.mounted) {
                                    setDState(() {
                                      cardsList = [...cardsList, created];
                                      creditCardId = created.id;
                                      cardError = null;
                                    });
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                      ] else if (useCard && cardsList.isNotEmpty) ...[
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: DropdownButtonFormField<String?>(
                                key: const Key('dropdown_tx_credit_card'),
                                isExpanded: true,
                                initialValue:
                                    cardsList.any((c) => c.id == creditCardId)
                                    ? creditCardId
                                    : cardsList.first.id,
                                decoration: const InputDecoration(
                                  labelText: 'Cartão',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: [
                                  for (final c in cardsList)
                                    DropdownMenuItem(
                                      value: c.id,
                                      child: Text(c.name),
                                    ),
                                ],
                                onChanged: (v) => setDState(() {
                                  creditCardId = v;
                                  cardError = null;
                                }),
                              ),
                            ),
                            if (existing == null) ...[
                              const SizedBox(width: 8),
                              Expanded(
                                child: DropdownButtonFormField<int>(
                                  key: const Key('dropdown_tx_installments'),
                                  isExpanded: true,
                                  initialValue: installments,
                                  decoration: const InputDecoration(
                                    labelText: 'Parcelas',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  items: [
                                    for (final p in const [
                                      1,
                                      2,
                                      3,
                                      4,
                                      5,
                                      6,
                                      7,
                                      8,
                                      9,
                                      10,
                                      11,
                                      12,
                                      15,
                                      18,
                                      24,
                                      36,
                                      48,
                                    ])
                                      DropdownMenuItem(
                                        value: p,
                                        child: Text(
                                          p == 1 ? 'À vista (1x)' : '${p}x',
                                        ),
                                      ),
                                    const DropdownMenuItem(
                                      value: -1,
                                      child: Text('Outro nº...'),
                                    ),
                                  ],
                                  onChanged: (v) {
                                    if (v != null) {
                                      setDState(() {
                                        installments = v;
                                        if (v == -1 && ctrls[5].text == '1') {
                                          ctrls[5].text = '10';
                                        }
                                        if (v != 1) {
                                          recurrence = FinanceRecurrence.none;
                                        }
                                      });
                                    }
                                  },
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (existing == null && installments != 1) ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              if (installments == -1) ...[
                                SizedBox(
                                  width: 115,
                                  child: TextField(
                                    key: const Key(
                                      'field_tx_custom_installments',
                                    ),
                                    controller: ctrls[5],
                                    keyboardType: TextInputType.number,
                                    onChanged: (_) => setDState(() {}),
                                    decoration: const InputDecoration(
                                      labelText: 'Qtd. (x)',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: SegmentedButton<bool>(
                                  key: const Key('seg_tx_installment_mode'),
                                  segments: const [
                                    ButtonSegment(
                                      value: false,
                                      label: Text(
                                        'Valor Total',
                                        style: TextStyle(fontSize: 11.5),
                                      ),
                                    ),
                                    ButtonSegment(
                                      value: true,
                                      label: Text(
                                        'Valor da Parcela',
                                        style: TextStyle(fontSize: 11.5),
                                      ),
                                    ),
                                  ],
                                  selected: {amountIsPerInstallment},
                                  onSelectionChanged: (s) => setDState(
                                    () => amountIsPerInstallment = s.first,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 6),
                        Builder(
                          builder: (_) {
                            final selCard =
                                cardsList
                                    .where((c) => c.id == creditCardId)
                                    .firstOrNull ??
                                cardsList.first;
                            final dueDt = FinanceLedger.cardDueDateForPurchase(
                              selCard,
                              selectedDate,
                            );
                            final dueIso =
                                '${dueDt.year}-${dueDt.month.toString().padLeft(2, '0')}-${dueDt.day.toString().padLeft(2, '0')}';
                            final effInst = installments == -1
                                ? (int.tryParse(ctrls[5].text.trim()) ?? 1)
                                      .clamp(1, 99)
                                : installments;
                            return Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF7C3AED)
                                    .withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: const Color(0xFF7C3AED)
                                      .withValues(alpha: 0.25),
                                ),
                              ),
                              child: ValueListenableBuilder<TextEditingValue>(
                                valueListenable: ctrls[1],
                                builder: (_, amtVal, _) {
                                  final rawCents = FinanceFormatters.parseCents(
                                    amtVal.text,
                                  );
                                  final occupiedCents = amountIsPerInstallment
                                      ? (rawCents * effInst)
                                      : rawCents;
                                  final perParcel = amountIsPerInstallment
                                      ? rawCents
                                      : (effInst > 0
                                            ? rawCents ~/ effInst
                                            : rawCents);
                                  final parcelHint =
                                      effInst > 1 && occupiedCents > 0
                                      ? ' · Ocupa ${FinanceFormatters.brl(occupiedCents)} do limite (${effInst}x de ${FinanceFormatters.brl(perParcel)})'
                                      : '';
                                  return Text(
                                    'Entra na fatura de ${FinanceFormatters.monthYearLabel(dueDt.year, dueDt.month)} (vence ${FinanceFormatters.formatShortDate(dueIso)} · fecha dia ${selCard.closingDay})$parcelHint',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF6D28D9),
                                    ),
                                  );
                                },
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                      ] else if (ledger.accounts.isNotEmpty) ...[
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String?>(
                                isExpanded: true,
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
                                onChanged: (v) =>
                                    setDState(() => accountId = v),
                              ),
                            ),
                            if (txType == FinanceTransactionType.transfer) ...[
                              const SizedBox(width: 8),
                              Expanded(
                                child: DropdownButtonFormField<String?>(
                                  isExpanded: true,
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
                                if (p != null) {
                                  setDState(() => selectedDate = p);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child:
                                DropdownButtonFormField<
                                  FinanceTransactionStatus
                                >(
                                  key: ValueKey(
                                    'tx_status_${useCard}_${status.id}',
                                  ),
                                  isExpanded: true,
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
                                        child: Text(
                                          useCard
                                              ? (s ==
                                                        FinanceTransactionStatus
                                                            .pending
                                                    ? 'Na fatura (ocupa limite)'
                                                    : (s ==
                                                              FinanceTransactionStatus
                                                                  .paid
                                                          ? 'Fatura já paga (não ocupa)'
                                                          : s.label))
                                              : s.label,
                                          overflow: TextOverflow.ellipsis,
                                        ),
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
                              isExpanded: true,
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
                                if (v != null) {
                                  setDState(() {
                                    final wasNone =
                                        recurrence == FinanceRecurrence.none;
                                    recurrence = v;
                                    if (wasNone &&
                                        v != FinanceRecurrence.none) {
                                      // Por padrão recorrências já entram no automático
                                      autoExecute = true;
                                    }
                                  });
                                }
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
                      if (recurrence != FinanceRecurrence.none &&
                          (existing == null ||
                              existing.recurrence ==
                                  FinanceRecurrence.none)) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: DropdownButtonFormField<bool>(
                                key: const Key('dropdown_tx_recurrence_mode'),
                                isExpanded: true,
                                initialValue: isContinuousRecurrence,
                                decoration: const InputDecoration(
                                  labelText: 'Duração da recorrência',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: true,
                                    child: Text('Contínuo (todos os meses)'),
                                  ),
                                  DropdownMenuItem(
                                    value: false,
                                    child: Text(
                                      'Definir quantidade de meses/vezes',
                                    ),
                                  ),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    setDState(() => isContinuousRecurrence = v);
                                  }
                                },
                              ),
                            ),
                            if (!isContinuousRecurrence) ...[
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 110,
                                child: TextField(
                                  key: const Key('field_tx_recurrence_count'),
                                  controller: ctrls[6],
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Repetições',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                      const SizedBox(height: 8),
                      if ((!useCard && accountId != null) ||
                          (useCard && recurrence != FinanceRecurrence.none))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Material(
                            color: const Color(0xFF0D9488)
                                .withValues(alpha: 0.08),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                              side: BorderSide(
                                color: const Color(0xFF0D9488)
                                    .withValues(alpha: 0.25),
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              child: SwitchListTile.adaptive(
                                key: const Key('switch_tx_auto_execute'),
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: Text(
                                  useCard
                                      ? 'Repetir automaticamente na fatura (${recurrence.label.toLowerCase()})'
                                      : (txType == FinanceTransactionType.income
                                            ? 'Entrar na conta automaticamente na data'
                                            : (txType ==
                                                      FinanceTransactionType
                                                          .transfer
                                                  ? 'Transferir automaticamente na data'
                                                  : 'Debitar da conta automaticamente no vencimento')),
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  recurrence != FinanceRecurrence.none
                                      ? 'Ao vencer a data ou nas próximas recorrências (${recurrence.label}), atualiza o saldo sem precisar confirmar manualmente.'
                                      : 'Quando chegar o vencimento, efetiva e atualiza o saldo da conta automaticamente.',
                                  style: const TextStyle(fontSize: 11),
                                ),
                                value: autoExecute,
                                onChanged: (v) =>
                                    setDState(() => autoExecute = v),
                              ),
                            ),
                          ),
                        ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Recibos / Anexos (${receipts.length})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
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
                      if (cardError != null || formError != null) ...[
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            formError ?? cardError!,
                            style: const TextStyle(
                              color: Colors.redAccent,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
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
                key: const Key('btn_save_finance_tx'),
                onPressed: () async {
                  final cents = FinanceFormatters.parseCents(ctrls[1].text);
                  if (ctrls[0].text.trim().isEmpty) {
                    setDState(
                      () => formError =
                          'Informe uma descrição para o lançamento.',
                    );
                    return;
                  }
                  if (cents <= 0) {
                    setDState(
                      () => formError =
                          'Informe um valor válido maior que R\$ 0,00.',
                    );
                    return;
                  }
                  if (useCard && (creditCardId == null || cardsList.isEmpty)) {
                    setDState(
                      () => cardError = 'Selecione ou cadastre um cartão de crédito para lançar.',
                    );
                    return;
                  }
                  if (useCard && creditCardId != null) {
                    final targetCard = cardsList
                        .where((c) => c.id == creditCardId)
                        .firstOrNull;
                    if (targetCard != null && targetCard.limitCents > 0) {
                      final st = ledger.cardStatement(
                        targetCard,
                        DateTime.now(),
                      );
                      final effInst = installments == -1
                          ? (int.tryParse(ctrls[5].text.trim()) ?? 1).clamp(
                              1,
                              99,
                            )
                          : installments;
                      final totalChargeCents =
                          (existing == null &&
                              effInst > 1 &&
                              amountIsPerInstallment)
                          ? cents * effInst
                          : cents;
                      final creditBack =
                          (existing != null &&
                              existing.creditCardId == targetCard.id &&
                              existing.status ==
                                  FinanceTransactionStatus.pending)
                          ? existing.amountCents
                          : 0;
                      final effectiveAvailable =
                          st.availableLimitCents + creditBack;
                      if (totalChargeCents > effectiveAvailable) {
                        setDState(() {
                          cardError =
                              'Compra (${FinanceFormatters.brl(totalChargeCents)}) excede o limite disponível de ${targetCard.name} (${FinanceFormatters.brl(effectiveAvailable)}). Abata a fatura ou reduza o valor.';
                        });
                        return;
                      }
                    }
                  }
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
                    paymentMethod: useCard
                        ? 'credit_card'
                        : (existing?.paymentMethod ?? 'manual'),
                    externalId: existing?.externalId,
                    recurrenceGroupId: existing?.recurrenceGroupId,
                    installmentIndex: existing?.installmentIndex,
                    installmentTotal: existing?.installmentTotal,
                    installmentGroupId: existing?.installmentGroupId,
                    autoExecuteOnDueDate: autoExecute,
                    isCreditCardPayment: existing?.isCreditCardPayment ?? false,
                    invoiceYear: existing?.invoiceYear,
                    invoiceMonth: existing?.invoiceMonth,
                    recurrenceEndIso: existing?.recurrenceEndIso,
                    skippedYearMonths: existing?.skippedYearMonths ?? const [],
                    recurrenceAnchorDay:
                        existing?.recurrenceAnchorDay ?? selectedDate.day,
                    isScheduledCardBill: existing?.isScheduledCardBill ?? false,
                    appliedToBalance:
                        existing?.appliedToBalance ??
                        (existing?.status == FinanceTransactionStatus.paid),
                    receipts: receipts,
                  );
                  final effectiveInstallments = installments == -1
                      ? (int.tryParse(ctrls[5].text.trim()) ?? 1).clamp(1, 99)
                      : installments;
                  if (existing == null &&
                      useCard &&
                      effectiveInstallments > 1) {
                    await _repo.recordInstallments(
                      baseTx: tx,
                      totalInstallments: effectiveInstallments,
                      amountIsPerInstallment: amountIsPerInstallment,
                    );
                  } else if (existing == null &&
                      recurrence != FinanceRecurrence.none) {
                    final repeatCount = isContinuousRecurrence
                        ? FinanceRepository.defaultContinuousCountFor(
                            recurrence,
                          )
                        : (int.tryParse(ctrls[6].text.trim()) ?? 12).clamp(
                            1,
                            60,
                          );
                    await _repo.recordRecurringSeries(
                      baseTx: tx,
                      occurrences: repeatCount,
                      continuous: isContinuousRecurrence,
                    );
                  } else if (existing != null &&
                      existing.recurrence == FinanceRecurrence.none &&
                      !existing.isPartOfSeries &&
                      recurrence != FinanceRecurrence.none) {
                    final repeatCount = isContinuousRecurrence
                        ? FinanceRepository.defaultContinuousCountFor(
                            recurrence,
                          )
                        : (int.tryParse(ctrls[6].text.trim()) ?? 12).clamp(
                            1,
                            60,
                          );
                    await _repo.convertToRecurringSeries(
                      anchorOld: existing,
                      editedTemplate: tx,
                      occurrences: repeatCount,
                      continuous: isContinuousRecurrence,
                    );
                  } else if (existing != null && existing.isPartOfSeries) {
                    final scope = await showFinanceSeriesScopeDialog(
                      dCtx,
                      title: 'Aplicar alterações da recorrência/parcela',
                      subtitle: 'Deseja aplicar esta edição apenas neste mês, para frente (futuros), para trás (passados) ou em toda a série?',
                      sample: existing,
                    );
                    if (scope == null) return;
                    await _repo.updateSeriesTransactions(
                      anchorOld: existing,
                      editedTemplate: tx,
                      scope: scope,
                      updateDateForSingleOnly: false,
                    );
                  } else {
                    await _repo.recordTransaction(tx);
                  }
                  if (autoExecute ||
                      useCard ||
                      existing?.isScheduledCardBill == true) {
                    await _repo.processDueAutomaticTransactions(DateTime.now());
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
    final bytes = await _repo.loadReceiptBytes(rec);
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

  Future<void> _exportMonthlyReport(
    FinanceLedger ledger, {
    FinanceMonthBalanceSheet? sheet,
    List<FinanceMonthBalanceSheet>? horizon,
  }) async {
    final periodLabel = _allPeriodsFilter
        ? 'Histórico Completo'
        : FinanceFormatters.monthYearLabel(_selectedYear, _selectedMonth);
    final filtered = _filterTransactions(ledger);
    final refDate = DateTime(_selectedYear, _selectedMonth, 1);
    final bytes = await FinancePdfService.generateMonthlyReportPdf(
      ledger: ledger,
      filteredTransactions: filtered,
      periodLabel: periodLabel,
      referenceDate: refDate,
      monthSheet: sheet,
      horizon: horizon,
    );
    await BinaryFileSaver.saveBytes(
      fileName:
          'balancete_${_selectedYear}_${_selectedMonth.toString().padLeft(2, '0')}.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      dialogTitle: 'Salvar Balancete & Relatório Financeiro PDF',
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
