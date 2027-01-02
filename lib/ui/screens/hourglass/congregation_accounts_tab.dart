import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../finance/finance_currency_input_formatter.dart';
import '../../../finance/finance_models.dart';
import '../../../hourglass/congregation_accounts_models.dart';
import '../../../hourglass/congregation_accounts_reminders.dart';
import '../../../hourglass/congregation_accounts_repository.dart';
import '../../../hourglass/congregation_official_templates.dart';
import '../../../hourglass/congregation_zip_share_service.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../hourglass/pdf_text_extractor.dart';
import '../../../hourglass/reliable_file_picker.dart';
import '../../../hourglass/s24_receipt_service.dart';
import '../../../hourglass/s27b_domain_validators.dart';
import '../../../hourglass/statement_reconciliation_engine.dart';
import '../../../notifications/local_reminder_service.dart';
import '../../../official_docs/official_doc_models.dart';
import '../../../pdf/pdf_annotation_service.dart';
import '../../../pdf/saved_signatures_store.dart';
import '../../../pdf/statement_cutoff_service.dart';
import '../../../pdf/web_pdf_rasterizer.dart';
import '../../../reports/binary_file_saver.dart';
import '../../../sync/gdrive_e2ee_media_bridge.dart';
import '../../../sync/media_integrity_scanner.dart';
import '../../../sync/supabase_sync_service.dart';
import '../../providers.dart';
import '../../widgets/pdf_signature_dialog.dart';
import '../../widgets/statement_cutoff_dialog.dart';
import '../../widgets/universal_attachment_viewer.dart';
import 'congregation_accounts_chart.dart';
import 'congregation_templates_editor_dialog.dart';

/// Provider Riverpod do repositório de Contas da Congregação (S-27b-T Ba 2/26).
final congregationAccountsRepoProvider =
    Provider<CongregationAccountsRepository>((ref) {
      final db = ref.watch(databaseProvider);
      return CongregationAccountsRepository(db: db);
    });

final congregationAccountsStateProvider =
    StreamProvider<CongregationAccountsState>((ref) {
      return ref.watch(congregationAccountsRepoProvider).watchState();
    });

/// Aba **Contas da Congregação (S-27b-T Ba 2/26)** dentro de **Pastas de Serviço**.
class CongregationAccountsTab extends ConsumerStatefulWidget {
  final HourglassWorkspace workspace;

  const CongregationAccountsTab({super.key, required this.workspace});

  @override
  ConsumerState<CongregationAccountsTab> createState() =>
      _CongregationAccountsTabState();
}

class _CongregationAccountsTabState
    extends ConsumerState<CongregationAccountsTab> {
  final Uuid _uuid = const Uuid();
  int _section = 0; // 0=Corrente, 1=Permanentes, 2=Arquivo 7a, 3=Ferramentas
  String? _selectedMonth;
  bool _busy = false;

  void _snack(String msg, {bool error = false, SnackBarAction? action}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? Colors.redAccent : null,
        duration: Duration(seconds: action != null ? 6 : 4),
        persist: false,
        showCloseIcon: true,
        action: action,
      ),
    );
  }

  Widget _moneyField(
    TextEditingController ctrl,
    String label, {
    String? helperText,
    bool allowNegative = false,
    ValueChanged<String>? onChanged,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: TextField(
      controller: ctrl,
      keyboardType: TextInputType.numberWithOptions(
        decimal: true,
        signed: allowNegative,
      ),
      inputFormatters: [
        BrazilCurrencyInputFormatter(allowNegative: allowNegative),
      ],
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: label,
        helperText: helperText,
        prefixText: 'R\$ ',
        isDense: true,
      ),
    ),
  );

  String _formatCentsInput(int cents) =>
      BrazilCurrencyInputFormatter.formatCentsForInput(cents);

  int _parseCentsInput(String raw) => FinanceFormatters.parseCents(raw);

  CongregationAccountsRepository get _repo =>
      ref.read(congregationAccountsRepoProvider);

  SupabaseSyncService get _syncService => ref.read(supabaseSyncServiceProvider);

  void _triggerSyncAfterDocMutation() {
    try {
      final sync = _syncService;
      unawaited(() async {
        try {
          await sync.sync();
          if (!mounted) return;
          final pending = await GdriveE2eeMediaBridge.listPendingDriveUploads(
            _repo.db,
          );
          if (!mounted) return;
          if (pending.isNotEmpty) {
            final reason = sync.lastMediaTransferError?.trim();
            _snack(
              reason != null && reason.isNotEmpty
                  ? '${pending.length} anexo(s) pendente(s) no Google Drive: $reason'
                  : '${pending.length} anexo(s) salvo(s) apenas neste aparelho (aguardando autorização/envio ao Google Drive em Configurações → Google).',
              error: true,
            );
          }
        } catch (e, st) {
          AppLogger.warning(
            'Sincronização pós-anexo de contas falhou (ficará na fila para retentativa)',
            e,
            st,
          );
        }
      }());
    } catch (e, st) {
      AppLogger.debug('Sync indisponível no contexto atual: $e', st);
    }
  }

  String _mimeFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.xlsx')) {
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    }
    if (lower.endsWith('.csv')) return 'text/csv';
    if (lower.endsWith('.txt')) return 'text/plain';
    return 'application/octet-stream';
  }

  Future<void> _importToSlot({
    required AccountFolderScope scope,
    required String periodKey,
    required AccountSlotSpec slot,
  }) async {
    try {
      final picked = await ReliableFilePicker.pickFiles(allowMultiple: true);
      if (picked.isEmpty) return;
      await _attachPickedFiles(
        scope: scope,
        periodKey: periodKey,
        slot: slot,
        picked: picked,
        sourceLabel: 'arquivo(s)',
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao importar documento de contas', e, st);
      _snack('Erro ao anexar arquivo: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFolderToSlot({
    required AccountFolderScope scope,
    required String periodKey,
    required AccountSlotSpec slot,
  }) async {
    try {
      final picked = await ReliableFilePicker.pickDirectory();
      if (picked.isEmpty) {
        _snack('Nenhum arquivo encontrado na pasta selecionada.');
        return;
      }
      await _attachPickedFiles(
        scope: scope,
        periodKey: periodKey,
        slot: slot,
        picked: picked,
        sourceLabel: 'arquivo(s) da pasta',
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao importar pasta de contas', e, st);
      _snack('Erro ao anexar pasta: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _attachPickedFiles({
    required AccountFolderScope scope,
    required String periodKey,
    required AccountSlotSpec slot,
    required List<PickedAccountFile> picked,
    required String sourceLabel,
  }) async {
    setState(() => _busy = true);
    int added = 0;
    for (final file in picked) {
      if (file.bytes.isEmpty) {
        _snack('Não foi possível ler os bytes de "${file.name}".', error: true);
        continue;
      }
      if (kIsWeb &&
          file.bytes.length >
              CongregationAccountsRepository.webWarningSizeBytes) {
        _snack(
          'Aviso: "${file.name}" tem ${(file.bytes.length / (1024 * 1024)).toStringAsFixed(1)} MB — salvo em sessão e enfileirado para sync E2EE.',
        );
      }
      await _repo.addDocument(
        scope: scope,
        periodKey: periodKey,
        slotKey: slot.key,
        fileName: file.name,
        mimeType: _mimeFromName(file.name),
        bytes: file.bytes,
        autoRename: true,
      );
      added++;

      // Leitura automática imediata ao importar PDF (mantendo também o botão manual "Ler valores do PDF")!
      if (file.name.toLowerCase().endsWith('.pdf') &&
          scope == AccountFolderScope.currentMonth &&
          periodKey.length == 7) {
        await _autoExtractAndMerge(
          bytes: file.bytes,
          fileName: file.name,
          fallbackMonthKey: periodKey,
        );
      }
    }
    if (added > 0) {
      _triggerSyncAfterDocMutation();
      _snack(
        '$added $sourceLabel salvo(s), lido(s) automaticamente e enviado(s) para sincronização E2EE.',
      );
    }
  }

  /// Extrai valores de um PDF e mescla diretamente no mês correspondente (retorna o resumo).
  Future<ExtractedAccountPdfData?> _autoExtractAndMerge({
    required Uint8List bytes,
    required String fileName,
    required String fallbackMonthKey,
  }) async {
    try {
      String? preText;
      if (kIsWeb && WebPdfRasterizer.isSupported) {
        try {
          final t = await WebPdfRasterizer.extractText(bytes)
              .timeout(const Duration(seconds: 10), onTimeout: () => '');
          if (t.trim().isNotEmpty) preText = t;
        } catch (e, st) {
          AppLogger.debug(
            'Fallback p/ extrator Dart puro em "$fileName": $e',
            st,
          );
        }
      }
      final parsed = PdfTextExtractor.parseAccountPdf(
        bytes,
        fileName: fileName,
        preExtractedText: preText,
      );
      if (parsed.hasSuggestedValues) {
        final detected = parsed.detectedMonthKey;
        final isStatement =
            parsed.detectedForm == 'Extrato' || parsed.detectedForm == 'Betel';
        final mk =
            (isStatement && detected != null && detected != fallbackMonthKey)
            ? fallbackMonthKey
            : (detected ?? fallbackMonthKey);
        if (detected != null && detected != fallbackMonthKey && isStatement) {
          _snack(
            'Atenção: "$fileName" indica período $detected, divergente da pasta $fallbackMonthKey. Verifique o corte do mês antes de confirmar o Confronto.',
          );
        }
        final state = await _repo.loadState();
        final current =
            state.monthlyLedgers[mk] ?? CongregationMonthlyLedger(monthKey: mk);
        await _repo.saveMonthlyLedger(parsed.mergeInto(current));
      }
      return parsed;
    } catch (e, st) {
      AppLogger.warning('Falha na leitura automática de "$fileName"', e, st);
      return null;
    }
  }

  /// Importação em lote: seleciona vários PDFs (`S-26`, `S-30`, `TO-62`, `Carta de Agradecimento`,
  /// `Extrato`, `S-25b`) de uma só vez, identifica mês + tipo automaticamente, salva nos meses
  /// certos com nomes simples e extrai os valores para o cálculo automático de Saldo Limite!
  Future<void> _batchImportPdfs() async {
    try {
      final picked = await ReliableFilePicker.pickFiles(
        allowMultiple: true,
        allowedExtensions: const ['pdf'],
      );
      if (picked.isEmpty) return;
      setState(() => _busy = true);
      final summary = <String>[];
      final fallbackMonth =
          _selectedMonth ??
          CongregationAccountsState.defaultCurrentMonths().first;

      for (final file in picked) {
        if (file.bytes.isEmpty) continue;
        final parsed = await _autoExtractAndMerge(
          bytes: file.bytes,
          fileName: file.name,
          fallbackMonthKey: fallbackMonth,
        );
        final mk = parsed?.detectedMonthKey ?? fallbackMonth;
        final slotKey = parsed?.targetSlotKey ?? 'despesas';
        final form = parsed?.detectedForm ?? 'PDF';

        final saved = await _repo.addDocument(
          scope: AccountFolderScope.currentMonth,
          periodKey: mk,
          slotKey: slotKey,
          fileName: file.name,
          mimeType: 'application/pdf',
          bytes: file.bytes,
          autoRename: true,
        );
        // Garante que o mês importado fique na lista de meses conhecidos
        final curState = await _repo.loadState();
        if (!curState.currentMonths.contains(mk)) {
          final merged = <String>{mk, ...curState.currentMonths}.toList()
            ..sort((a, b) => b.compareTo(a));
          await _repo.saveState(curState.copyWith(currentMonths: merged));
        }
        final saldoStr = parsed?.saldoFinalCents != null
            ? ' · Saldo ${CongregationAccountsState.formatBrl(parsed!.saldoFinalCents!)}'
            : '';
        summary.add(
          '${CongregationAccountsState.monthLabel(mk)} · $form -> ${saved.fileName}$saldoStr',
        );
      }

      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Importação em Lote (${summary.length} PDFs)'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Arquivos organizados nos seus devidos meses, lidos automaticamente e enfileirados para sincronização E2EE:',
                    style: TextStyle(fontSize: 12.5, color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  for (final line in summary)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '• $line',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Concluir'),
            ),
          ],
        ),
      );
    } catch (e, st) {
      AppLogger.warning('Falha na importação em lote de PDFs', e, st);
      _snack('Erro na importação em lote: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Assistente interativo do **CONFRONTO** da `S-26`:
  /// - Até **Nov/2026**: layout clássico de coluna única (`Conta Bancária`, itens 1–9).
  /// - A partir de **Dez/2026**: layout de duas colunas (`Conta Bancária` 1–9 + `Outra Conta — Fundos Mantidos em Betel` 1–8).
  Future<void> _openReconciliationDialog(
    CongregationAccountsState state,
    String monthKey,
  ) async {
    final ledger =
        state.monthlyLedgers[monthKey] ??
        CongregationMonthlyLedger(monthKey: monthKey);
    final isNewRule =
        CongregationBankReconciliation.usesHubBalanceRemittanceRule(monthKey);
    final defaultEndDate = CongregationBankReconciliation.lastDayOfMonthBr(
      monthKey,
    );

    final existingRec = ledger.reconciliation;
    final existingOther = existingRec?.otherAccount;
    // Sugestão inteligente do item 5: até Nov/2026, se houver remessa TO-62 e Extrato > S-26,
    // pré-preenche automaticamente a remessa pendente para Betel!
    final initialPending = existingRec != null
        ? List<PendingReconciliationItem>.from(
            existingRec.item5PendingTransfers,
          )
        : <PendingReconciliationItem>[
            if (!isNewRule &&
                ledger.transferenciaBetelTo62Cents > 0 &&
                ledger.saldoExtratoBancarioCents >
                    ledger.effectiveSaldoContaS26Cents)
              PendingReconciliationItem(
                reference: ledger.to62ConfirmationRef.isNotEmpty
                    ? 'Betel ${ledger.to62ConfirmationRef}'
                    : 'Remessa Betel (TO-62)',
                amountCents: ledger.transferenciaBetelTo62Cents,
              ),
          ];

    final initialOtherWithdrawals = existingOther != null
        ? List<PendingReconciliationItem>.from(
            existingOther.item5UnrecordedWithdrawals,
          )
        : <PendingReconciliationItem>[];

    final dateCtrl = TextEditingController(
      text: (existingRec?.filledDate.isNotEmpty ?? false)
          ? existingRec!.filledDate
          : defaultEndDate,
    );
    final item1Ctrl = TextEditingController(
      text: _formatCentsInput(
        existingRec?.item1BankEndingBalanceCents ??
            ledger.saldoExtratoBancarioCents,
      ),
    );
    final item2Ctrl = TextEditingController(
      text: _formatCentsInput(
        existingRec?.item2DepositsNotInStatementCents ?? 0,
      ),
    );
    final item3Ctrl = TextEditingController(
      text: _formatCentsInput(existingRec?.item3UnrecordedBankFeesCents ?? 0),
    );
    final item7Ctrl = TextEditingController(
      text: _formatCentsInput(existingRec?.item7UnrecordedInterestCents ?? 0),
    );
    final item8Ctrl = TextEditingController(
      text: _formatCentsInput(
        existingRec?.item8UnrecordedElectronicDonationsCents ?? 0,
      ),
    );
    final refCtrl = TextEditingController();
    final valCtrl = TextEditingController();

    // Controles para "CONFRONTO DE OUTRA CONTA — FUNDOS MANTIDOS EM BETEL" (Dez/2026+)
    final otherDateCtrl = TextEditingController(
      text: (existingOther?.filledDate.isNotEmpty ?? false)
          ? existingOther!.filledDate
          : dateCtrl.text,
    );
    final other1Ctrl = TextEditingController(
      text: _formatCentsInput(
        existingOther?.item1EndingBalanceCents ?? ledger.saldoExtratoBetelCents,
      ),
    );
    final other2Ctrl = TextEditingController(
      text: _formatCentsInput(
        existingOther?.item2DepositsNotInStatementCents ?? 0,
      ),
    );
    final other3Ctrl = TextEditingController(
      text: _formatCentsInput(existingOther?.item3UnrecordedFeesCents ?? 0),
    );
    final other7Ctrl = TextEditingController(
      text: _formatCentsInput(existingOther?.item7UnrecordedInterestCents ?? 0),
    );
    final otherRefCtrl = TextEditingController();
    final otherValCtrl = TextEditingController();

    int activeTab = 0; // 0 = Conta Bancária, 1 = Betel / Outra Conta

    Future<void> pickDate(
      BuildContext ctx,
      TextEditingController ctrl,
      VoidCallback onPicked,
    ) async {
      final parts = ctrl.text.trim().split('/');
      DateTime init = DateTime.now();
      if (parts.length == 3) {
        final d = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final y = int.tryParse(parts[2]);
        if (d != null && m != null && y != null) {
          init = DateTime(y, m, d);
        }
      }
      final picked = await showDatePicker(
        context: ctx,
        initialDate: init,
        firstDate: DateTime(2020),
        lastDate: DateTime(2035),
      );
      if (picked != null) {
        ctrl.text =
            '${picked.day.toString().padLeft(2, '0')}/${picked.month.toString().padLeft(2, '0')}/${picked.year}';
        onPicked();
      }
    }

    final resultAction = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final otherRec = isNewRule
              ? CongregationOtherAccountReconciliation(
                  filledDate: otherDateCtrl.text.trim(),
                  item1EndingBalanceCents: _parseCentsInput(other1Ctrl.text),
                  item2DepositsNotInStatementCents: _parseCentsInput(
                    other2Ctrl.text,
                  ),
                  item3UnrecordedFeesCents: _parseCentsInput(other3Ctrl.text),
                  item5UnrecordedWithdrawals: initialOtherWithdrawals,
                  item7UnrecordedInterestCents: _parseCentsInput(
                    other7Ctrl.text,
                  ),
                )
              : null;

          final rec = CongregationBankReconciliation(
            filledDate: dateCtrl.text.trim(),
            item1BankEndingBalanceCents: _parseCentsInput(item1Ctrl.text),
            item2DepositsNotInStatementCents: _parseCentsInput(item2Ctrl.text),
            item3UnrecordedBankFeesCents: _parseCentsInput(item3Ctrl.text),
            item5PendingTransfers: initialPending,
            item7UnrecordedInterestCents: _parseCentsInput(item7Ctrl.text),
            item8UnrecordedElectronicDonationsCents: _parseCentsInput(
              item8Ctrl.text,
            ),
            otherAccount: otherRec,
          );
          final targetConta = ledger.effectiveSaldoContaS26Cents;
          final diffConta = rec.item9ReconciledBalanceCents - targetConta;
          final matchedConta = diffConta == 0;

          final targetOutra = ledger.saldoOutraContaS26Cents;
          final diffOutra = otherRec != null
              ? otherRec.item8ReconciledBalanceCents - targetOutra
              : 0;
          final matchedOutra =
              otherRec != null &&
              (targetOutra > 0
                  ? diffOutra == 0
                  : otherRec.item8ReconciledBalanceCents == 0);

          Widget buildPendingList({
            required List<PendingReconciliationItem> items,
            required TextEditingController descCtrl,
            required TextEditingController amountCtrl,
            required String hint,
            required String defaultLabel,
          }) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (int i = 0; i < items.length; i++)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(items[i].reference),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          CongregationAccountsState.formatBrl(
                            items[i].amountCents,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 17,
                            color: Colors.redAccent,
                          ),
                          onPressed: () => setD(() => items.removeAt(i)),
                        ),
                      ],
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: descCtrl,
                        decoration: InputDecoration(
                          hintText: hint,
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: amountCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: const [BrazilCurrencyInputFormatter()],
                        decoration: const InputDecoration(
                          hintText: '0,00',
                          prefixText: 'R\$ ',
                          isDense: true,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Adicionar item',
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: () {
                        final c = _parseCentsInput(amountCtrl.text);
                        if (c <= 0) return;
                        setD(() {
                          items.add(
                            PendingReconciliationItem(
                              reference: descCtrl.text.trim().isEmpty
                                  ? defaultLabel
                                  : descCtrl.text.trim(),
                              amountCents: c,
                            ),
                          );
                          descCtrl.clear();
                          amountCtrl.clear();
                        });
                      },
                    ),
                  ],
                ),
              ],
            );
          }

          return AlertDialog(
            title: Text(
              isNewRule
                  ? 'Confronto S-26 — ${CongregationAccountsState.monthLabel(monthKey)}'
                  : 'Confronto — Conta Bancária (${CongregationAccountsState.monthLabel(monthKey)})',
            ),
            content: SizedBox(
              width: 580,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryBlue.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        isNewRule
                            ? 'Regra Dez/2026+: se o saldo mantido em Betel / donate.jw.org for suficiente, a remessa sai dele (R\$ 0,00 do banco). Caso contrário, usa-se o saldo em Betel e completa-se com a conta bancária. Preencha ambos os quadros abaixo.'
                            : 'Regra até Nov/2026: se a remessa para Betel (TO-62) foi lançada no S-26 mas ainda não aparece no extrato bancário, ela entra no item 5 abaixo.',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    if (isNewRule) ...[
                      SegmentedButton<int>(
                        showSelectedIcon: false,
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                        ),
                        segments: [
                          ButtonSegment(
                            value: 0,
                            icon: Icon(
                              matchedConta
                                  ? Icons.check_circle_outline
                                  : Icons.account_balance_outlined,
                              size: 16,
                              color: matchedConta ? Colors.green : null,
                            ),
                            label: const Text('Conta Bancária (1–9)'),
                          ),
                          ButtonSegment(
                            value: 1,
                            icon: Icon(
                              matchedOutra
                                  ? Icons.check_circle_outline
                                  : Icons.savings_outlined,
                              size: 16,
                              color: matchedOutra ? Colors.green : null,
                            ),
                            label: const Text('Betel / Outra (1–8)'),
                          ),
                        ],
                        selected: {activeTab},
                        onSelectionChanged: (sel) =>
                            setD(() => activeTab = sel.first),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (!isNewRule || activeTab == 0) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: dateCtrl,
                              decoration: InputDecoration(
                                labelText: 'Data do preenchimento (DD/MM/AAAA)',
                                helperText:
                                    'Padrão: último dia de ${CongregationAccountsState.monthLabel(monthKey)} ($defaultEndDate)',
                                isDense: true,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Escolher data no calendário',
                            icon: const Icon(
                              Icons.calendar_today_outlined,
                              size: 19,
                            ),
                            onPressed: () =>
                                pickDate(ctx, dateCtrl, () => setD(() {})),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      _moneyField(
                        item1Ctrl,
                        '1. Saldo final que aparece no extrato bancário',
                        onChanged: (_) => setD(() {}),
                      ),
                      _moneyField(
                        item2Ctrl,
                        '2. Depósitos no S-26 que não aparecem no extrato (+)',
                        onChanged: (_) => setD(() {}),
                      ),
                      _moneyField(
                        item3Ctrl,
                        '3. Taxas bancárias não registradas no S-26 (+)',
                        onChanged: (_) => setD(() {}),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '4. Total dos itens 1 a 3: ${CongregationAccountsState.formatBrl(rec.item4Total1To3Cents)}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const Divider(),
                      const Text(
                        '5. Transferências eletrônicas/cheques ainda não processados (-):',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      buildPendingList(
                        items: initialPending,
                        descCtrl: refCtrl,
                        amountCtrl: valCtrl,
                        hint: 'N.º confirmação / descrição',
                        defaultLabel: 'Transferência pendente',
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '6. Total não processado (soma item 5): -${CongregationAccountsState.formatBrl(rec.item6TotalPendingCents)}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      _moneyField(
                        item7Ctrl,
                        '7. Juros bancários não registrados no S-26 (-)',
                        onChanged: (_) => setD(() {}),
                      ),
                      _moneyField(
                        item8Ctrl,
                        '8. Donativos eletrônicos não registrados no S-26 (-)',
                        onChanged: (_) => setD(() {}),
                      ),
                      const Divider(),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: (matchedConta ? Colors.green : Colors.amber)
                              .withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: matchedConta ? Colors.green : Colors.amber,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '9. Saldo após confronto: ${CongregationAccountsState.formatBrl(rec.item9ReconciledBalanceCents)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                            Text(
                              targetConta > 0
                                  ? (matchedConta
                                        ? 'BATEU 100% com o Total da categoria CONTA no S-26 (${CongregationAccountsState.formatBrl(targetConta)})!'
                                        : 'Diferença vs S-26 CONTA (${CongregationAccountsState.formatBrl(targetConta)}): ${CongregationAccountsState.formatBrl(diffConta)}')
                                  : 'Importe ou informe o saldo do S-26 para validar automaticamente.',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ] else if (otherRec != null) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: otherDateCtrl,
                              decoration: InputDecoration(
                                labelText: 'Data do preenchimento — Betel (DD/MM/AAAA)',
                                helperText:
                                    'Padrão: último dia de ${CongregationAccountsState.monthLabel(monthKey)} ($defaultEndDate)',
                                isDense: true,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Escolher data no calendário',
                            icon: const Icon(
                              Icons.calendar_today_outlined,
                              size: 19,
                            ),
                            onPressed: () =>
                                pickDate(ctx, otherDateCtrl, () => setD(() {})),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      _moneyField(
                        other1Ctrl,
                        '1. Saldo final no extrato de Betel',
                        onChanged: (_) => setD(() {}),
                      ),
                      _moneyField(
                        other2Ctrl,
                        '2. Depósitos no S-26 que não aparecem no extrato (+)',
                        onChanged: (_) => setD(() {}),
                      ),
                      _moneyField(
                        other3Ctrl,
                        '3. Taxas não registradas no S-26 (+)',
                        onChanged: (_) => setD(() {}),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '4. Total dos itens 1 a 3: ${CongregationAccountsState.formatBrl(otherRec.item4Total1To3Cents)}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const Divider(),
                      const Text(
                        '5. Saques não registrados no extrato (-):',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      buildPendingList(
                        items: initialOtherWithdrawals,
                        descCtrl: otherRefCtrl,
                        amountCtrl: otherValCtrl,
                        hint: 'Descrição do saque',
                        defaultLabel: 'Saque pendente',
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '6. Total dos saques (soma item 5): -${CongregationAccountsState.formatBrl(otherRec.item6TotalWithdrawalsCents)}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      _moneyField(
                        other7Ctrl,
                        '7. Juros não registrados no S-26 (-)',
                        onChanged: (_) => setD(() {}),
                      ),
                      const Divider(),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: (matchedOutra ? Colors.green : Colors.amber)
                              .withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: matchedOutra ? Colors.green : Colors.amber,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '8. Saldo após confronto (Betel): ${CongregationAccountsState.formatBrl(otherRec.item8ReconciledBalanceCents)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                            Text(
                              targetOutra > 0
                                  ? (matchedOutra
                                        ? 'BATEU 100% com o Total da categoria OUTRA CONTA no S-26 (${CongregationAccountsState.formatBrl(targetOutra)})!'
                                        : 'Diferença vs S-26 OUTRA CONTA (${CongregationAccountsState.formatBrl(targetOutra)}): ${CongregationAccountsState.formatBrl(diffOutra)}')
                                  : 'Se não houver saldo em Betel neste mês, mantenha R\$ 0,00.',
                              style: const TextStyle(fontSize: 12),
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
                onPressed: () => Navigator.pop(ctx, 'cancel'),
                child: const Text('Cancelar'),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.edit_document, size: 17),
                label: const Text('Salvar e escrever no S-26'),
                onPressed: () => Navigator.pop(ctx, 'save_and_stamp'),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.check_circle_outline, size: 17),
                label: const Text('Confirmar Confronto'),
                onPressed: () => Navigator.pop(ctx, 'save'),
              ),
            ],
          );
        },
      ),
    );
    if (resultAction == null || resultAction == 'cancel') return;
    final otherItem1 = _parseCentsInput(other1Ctrl.text);
    final otherItem2 = _parseCentsInput(other2Ctrl.text);
    final otherItem3 = _parseCentsInput(other3Ctrl.text);
    final otherItem7 = _parseCentsInput(other7Ctrl.text);
    final otherDraft = isNewRule
        ? CongregationOtherAccountReconciliation(
            filledDate: otherDateCtrl.text.trim(),
            item1EndingBalanceCents: otherItem1,
            item2DepositsNotInStatementCents: otherItem2,
            item3UnrecordedFeesCents: otherItem3,
            item5UnrecordedWithdrawals: initialOtherWithdrawals,
            item7UnrecordedInterestCents: otherItem7,
            confirmed: false,
          )
        : existingOther;
    final otherMatched =
        !isNewRule ||
        (otherDraft != null &&
            otherDraft.item8ReconciledBalanceCents ==
                ledger.saldoOutraContaS26Cents);
    final finalOther = isNewRule
        ? otherDraft?.copyWith(confirmed: otherMatched)
        : existingOther;
    final bankDraft = CongregationBankReconciliation(
      filledDate: dateCtrl.text.trim(),
      item1BankEndingBalanceCents: _parseCentsInput(item1Ctrl.text),
      item2DepositsNotInStatementCents: _parseCentsInput(item2Ctrl.text),
      item3UnrecordedBankFeesCents: _parseCentsInput(item3Ctrl.text),
      item5PendingTransfers: initialPending,
      item7UnrecordedInterestCents: _parseCentsInput(item7Ctrl.text),
      item8UnrecordedElectronicDonationsCents: _parseCentsInput(item8Ctrl.text),
      confirmed: false,
      otherAccount: finalOther,
    );
    final bankMatched =
        bankDraft.item9ReconciledBalanceCents ==
        ledger.effectiveSaldoContaS26Cents;
    final finalRec = bankDraft.copyWith(confirmed: bankMatched);
    await _repo.saveMonthlyLedger(
      ledger.copyWith(
        reconciliation: finalRec,
        saldoExtratoBancarioCents: finalRec.item1BankEndingBalanceCents,
        saldoExtratoBetelCents: finalOther?.item1EndingBalanceCents,
      ),
    );
    if (resultAction == 'save_and_stamp') {
      await _stampReconciliationIntoS26(state, monthKey, finalRec);
      return;
    }
    _snack(
      bankMatched && otherMatched
          ? 'Confronto confirmado para ${CongregationAccountsState.monthLabel(monthKey)}!'
          : 'Rascunho do Confronto salvo com pendência de diferença (não confirmado ainda).',
    );
  }

  List<({String reference, String amountFormatted})> _packPendingRows(
    List<PendingReconciliationItem> pending,
    int maxRows,
  ) {
    final cap = maxRows > 0 ? maxRows : 7;
    final rows = <({String reference, String amountFormatted})>[];
    if (pending.length <= cap) {
      for (final p in pending) {
        rows.add((
          reference: p.reference,
          amountFormatted: CongregationAccountsState.formatBrl(p.amountCents),
        ));
      }
      return rows;
    }
    for (int i = 0; i < cap - 1; i++) {
      rows.add((
        reference: pending[i].reference,
        amountFormatted: CongregationAccountsState.formatBrl(
          pending[i].amountCents,
        ),
      ));
    }
    int restSum = 0;
    for (int i = cap - 1; i < pending.length; i++) {
      restSum += pending[i].amountCents;
    }
    rows.add((
      reference: 'Outros (${pending.length - (cap - 1)} itens)',
      amountFormatted: CongregationAccountsState.formatBrl(restSum),
    ));
    return rows;
  }

  /// Escreve todos os valores do Confronto diretamente nas linhas em branco detectadas
  /// dinamicamente no `S-26.pdf` (suporta layout legado até Nov/2026, layout novo
  /// Dez/2026+ com Outra Conta/Betel, deslocamento vertical e quebras entre páginas!).
  Future<void> _stampReconciliationIntoS26(
    CongregationAccountsState state,
    String monthKey,
    CongregationBankReconciliation rec,
  ) async {
    final s26Docs = state
        .docsForMonth(monthKey)
        .where((d) => d.slotKey == 's26' && d.isPdf)
        .toList();
    if (s26Docs.isEmpty) {
      _snack(
        'Confronto salvo! Anexe primeiro o PDF do S-26 em ${CongregationAccountsState.monthLabel(monthKey)} para escrever no documento.',
        error: true,
      );
      return;
    }
    s26Docs.sort((a, b) => b.uploadedAt.compareTo(a.uploadedAt));
    final targetDoc = s26Docs.first;

    setState(() => _busy = true);
    try {
      final currentBytes = await _repo.loadDocumentBytes(
        targetDoc.id,
        fetchRemoteIfMissing: true,
        syncService: _syncService,
      );
      if (currentBytes == null || currentBytes.isEmpty) {
        final detail = _repo.lastLoadError?.trim();
        _snack(
          detail != null && detail.isNotEmpty
              ? 'Não foi possível carregar "${targetDoc.fileName}": $detail'
              : 'Não foi possível carregar "${targetDoc.fileName}". Sincronize e tente novamente.',
          error: true,
          action: SnackBarAction(
            label: 'Reanexar',
            onPressed: () => _reattachDocBytes(targetDoc),
          ),
        );
        return;
      }
      // Preserva a cópia limpa original do S-26 antes do primeiro carimbo;
      // nas edições seguintes sempre re-estampa em cima do original (sem tinta sobre tinta!).
      await _repo.preserveOriginalBytesIfMissing(targetDoc.id, currentBytes);
      final srcBytes =
          await _repo.loadOriginalBytes(targetDoc.id) ?? currentBytes;

      final pages = await PdfAnnotationService.rasterizePdf(srcBytes, dpi: 180);
      if (pages.length < 2) {
        _snack(
          'O PDF "${targetDoc.fileName}" possui apenas ${pages.length} página(s); a folha de Confronto fica a partir da página 2.',
          error: true,
        );
        return;
      }

      // 1. Detecção dinâmica vetorial (posições exatas, layout antigo/novo e quebras de página).
      final layout = PdfTextExtractor.detectConfrontoLayout(srcBytes);
      // Trava obrigatória (§§ 38–39): valida contra o Resumo CONTA / OUTRA CONTA do PDF alvo.
      if (layout.resumoContaTotalCents != null ||
          layout.resumoOutraContaTotalCents != null) {
        final lock = S27bDomainValidators.validateConfrontoBeforeStamp(
          monthKey: monthKey,
          reconciliation: rec,
          targetResumoContaCents: layout.resumoContaTotalCents,
          targetResumoOutraContaCents: layout.resumoOutraContaTotalCents,
        );
        if (!lock.canStamp) {
          if (mounted) {
            setState(() => _busy = false);
            await showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Carimbo bloqueado (§§ 38–39)'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'O Confronto não fecha com o Resumo do PDF S-26 alvo:',
                    ),
                    const SizedBox(height: 8),
                    for (final reason in lock.blockingReasons)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text('• $reason'),
                      ),
                  ],
                ),
                actions: [
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Revisar Confronto'),
                  ),
                ],
              ),
            );
          }
          return;
        }
      }
      int fallbackPageIndex = layout.primaryPageIndex.clamp(
        0,
        pages.length - 1,
      );
      final affectedPages = layout.affectedPageIndices
          .where((idx) => idx >= 0 && idx < pages.length)
          .toList();

      final maxMainRows = layout.mainAccount.item5Rows.isNotEmpty
          ? layout.mainAccount.item5Rows.length
          : 7;
      final mainRows = _packPendingRows(rec.item5PendingTransfers, maxMainRows);

      final otherRec = rec.otherAccount;
      final maxOtherRows = (layout.otherAccount?.item5Rows.isNotEmpty ?? false)
          ? layout.otherAccount!.item5Rows.length
          : 7;
      final otherRows = otherRec != null
          ? _packPendingRows(otherRec.item5UnrecordedWithdrawals, maxOtherRows)
          : const <({String reference, String amountFormatted})>[];

      if (layout.detectedByStructure) {
        // Quando há 3+ páginas ou quebra entre páginas, mostra confirmação visual com miniaturas.
        if (mounted && (pages.length > 2 || affectedPages.length > 1)) {
          setState(() => _busy = false);
          int previewIdx = affectedPages.isNotEmpty
              ? affectedPages.first
              : fallbackPageIndex;
          final pageLabel = affectedPages.length > 1
              ? 'páginas ${affectedPages.map((i) => i + 1).join(' e ')}'
              : 'página ${previewIdx + 1}';
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (ctx) => StatefulBuilder(
              builder: (ctx, setD) {
                final preview = pages[previewIdx];
                return AlertDialog(
                  title: const Text('Confirmar posições detectadas'),
                  content: SizedBox(
                    width: 480,
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            layout.summary,
                            style: const TextStyle(fontSize: 12.5),
                          ),
                          if (layout.hasOtherAccount && otherRec == null) ...[
                            const SizedBox(height: 6),
                            const Text(
                              '⚠ Os campos de Outra Conta (Betel) ainda não foram preenchidos — apenas a Conta Bancária será gravada.',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.amber,
                              ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          if (affectedPages.length > 1)
                            Wrap(
                              spacing: 6,
                              children: [
                                for (final pIdx in affectedPages)
                                  ChoiceChip(
                                    label: Text('Página ${pIdx + 1}'),
                                    selected: previewIdx == pIdx,
                                    onSelected: (_) =>
                                        setD(() => previewIdx = pIdx),
                                  ),
                              ],
                            ),
                          const SizedBox(height: 8),
                          Container(
                            height: 280,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.grey.shade400),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Image.memory(
                              preview.pngBytes,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancelar'),
                    ),
                    FilledButton.icon(
                      icon: const Icon(Icons.edit_document, size: 17),
                      label: Text('Gravar nas $pageLabel'),
                      onPressed: () => Navigator.pop(ctx, true),
                    ),
                  ],
                );
              },
            ),
          );
          if (confirmed != true) return;
          if (mounted) setState(() => _busy = true);
        }
      } else {
        // Fallback para PDFs sem vetor de texto/linhas (ex.: escaneado / Microsoft Print to PDF).
        List<String> pageTexts = const [];
        if (kIsWeb && WebPdfRasterizer.isSupported) {
          try {
            pageTexts = await WebPdfRasterizer.extractTextByPage(
              srcBytes,
            ).timeout(const Duration(seconds: 12), onTimeout: () => const []);
          } catch (e, st) {
            AppLogger.debug(
              'Fallback p/ extração de texto por página em Dart puro (${targetDoc.fileName}): $e',
              st,
            );
          }
        }
        if (pageTexts.isEmpty || pageTexts.every((t) => t.trim().isEmpty)) {
          pageTexts = PdfTextExtractor.extractTextByPage(srcBytes);
        }
        final detection = PdfTextExtractor.detectConfrontoPageIndex(
          pageTexts.length == pages.length
              ? pageTexts
              : List<String>.generate(
                  pages.length,
                  (i) => i < pageTexts.length ? pageTexts[i] : '',
                ),
        );
        fallbackPageIndex = detection.pageIndex.clamp(0, pages.length - 1);

        if (mounted) {
          setState(() => _busy = false);
          final confirmedPage = await showDialog<int>(
            context: context,
            builder: (ctx) => StatefulBuilder(
              builder: (ctx, setD) {
                final preview = pages[fallbackPageIndex];
                return AlertDialog(
                  title: const Text('Confirmar página do Confronto'),
                  content: SizedBox(
                    width: 460,
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${layout.summary}\n${detection.reason}',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                          const SizedBox(height: 10),
                          DropdownButtonFormField<int>(
                            initialValue: fallbackPageIndex,
                            decoration: InputDecoration(
                              labelText:
                                  'Página de destino (${pages.length} páginas no S-26)',
                              isDense: true,
                            ),
                            items: [
                              for (int i = 0; i < pages.length; i++)
                                DropdownMenuItem(
                                  value: i,
                                  child: Text(
                                    'Página ${i + 1}${i == pages.length - 1 ? ' (última)' : ''}${i == detection.pageIndex && detection.detectedByText ? ' — detectada' : ''}',
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) setD(() => fallbackPageIndex = v);
                            },
                          ),
                          const SizedBox(height: 10),
                          Container(
                            height: 280,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.grey.shade400),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Image.memory(
                              preview.pngBytes,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancelar'),
                    ),
                    FilledButton.icon(
                      icon: const Icon(Icons.edit_document, size: 17),
                      label: Text('Gravar na página ${fallbackPageIndex + 1}'),
                      onPressed: () => Navigator.pop(ctx, fallbackPageIndex),
                    ),
                  ],
                );
              },
            ),
          );
          if (confirmedPage == null) return;
          fallbackPageIndex = confirmedPage;
          if (mounted) setState(() => _busy = true);
        }
      }

      final stampedBytes =
          await PdfAnnotationService.stampConfrontoOnS26WithLayout(
            pages: pages,
            layout: layout,
            fallbackPageIndex: fallbackPageIndex,
            filledDate: rec.filledDate,
            item1Formatted: CongregationAccountsState.formatBrl(
              rec.item1BankEndingBalanceCents,
            ),
            item2Formatted: CongregationAccountsState.formatBrl(
              rec.item2DepositsNotInStatementCents,
            ),
            item3Formatted: CongregationAccountsState.formatBrl(
              rec.item3UnrecordedBankFeesCents,
            ),
            item4Formatted: CongregationAccountsState.formatBrl(
              rec.item4Total1To3Cents,
            ),
            item5Rows: mainRows,
            item6Formatted: CongregationAccountsState.formatBrl(
              rec.item6TotalPendingCents,
            ),
            item7Formatted: CongregationAccountsState.formatBrl(
              rec.item7UnrecordedInterestCents,
            ),
            item8Formatted: CongregationAccountsState.formatBrl(
              rec.item8UnrecordedElectronicDonationsCents,
            ),
            item9Formatted: CongregationAccountsState.formatBrl(
              rec.item9ReconciledBalanceCents,
            ),
            otherFilledDate: otherRec?.filledDate,
            otherItem1Formatted: otherRec != null
                ? CongregationAccountsState.formatBrl(
                    otherRec.item1EndingBalanceCents,
                  )
                : null,
            otherItem2Formatted: otherRec != null
                ? CongregationAccountsState.formatBrl(
                    otherRec.item2DepositsNotInStatementCents,
                  )
                : null,
            otherItem3Formatted: otherRec != null
                ? CongregationAccountsState.formatBrl(
                    otherRec.item3UnrecordedFeesCents,
                  )
                : null,
            otherItem4Formatted: otherRec != null
                ? CongregationAccountsState.formatBrl(
                    otherRec.item4Total1To3Cents,
                  )
                : null,
            otherItem5Rows: otherRows,
            otherItem6Formatted: otherRec != null
                ? CongregationAccountsState.formatBrl(
                    otherRec.item6TotalWithdrawalsCents,
                  )
                : null,
            otherItem7Formatted: otherRec != null
                ? CongregationAccountsState.formatBrl(
                    otherRec.item7UnrecordedInterestCents,
                  )
                : null,
            otherItem8Formatted: otherRec != null
                ? CongregationAccountsState.formatBrl(
                    otherRec.item8ReconciledBalanceCents,
                  )
                : null,
          );

      final outName = targetDoc.fileName.toLowerCase().contains('confronto')
          ? targetDoc.fileName
          : targetDoc.fileName.replaceFirst(
              RegExp(r'\.pdf$', caseSensitive: false),
              ' (Confronto).pdf',
            );

      await _repo.replaceDocumentBytes(
        docId: targetDoc.id,
        newBytes: stampedBytes,
        newFileName: outName,
      );
      _triggerSyncAfterDocMutation();

      if (!mounted) return;
      final whereLabel = layout.detectedByStructure && affectedPages.length > 1
          ? 'nas páginas ${affectedPages.map((i) => i + 1).join(' e ')}'
          : 'na página ${(layout.detectedByStructure ? (affectedPages.isNotEmpty ? affectedPages.first : fallbackPageIndex) : fallbackPageIndex) + 1}';
      _snack(
        'Confronto gravado $whereLabel de "$outName" e enviado para sincronização E2EE.',
        action: SnackBarAction(
          label: 'Visualizar',
          onPressed: () {
            showUniversalAttachmentViewer(
              context,
              filePath: outName,
              title: outName,
              fileType: 'pdf',
              bytes: stampedBytes,
            );
          },
        ),
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao escrever Confronto no S-26', e, st);
      _snack('Erro ao gravar no S-26: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openAndViewDoc(CongregationAccountDoc doc) async {
    setState(() => _busy = true);
    try {
      final bytes = await _repo.loadDocumentBytes(
        doc.id,
        fetchRemoteIfMissing: true,
        syncService: _syncService,
      );
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        final detail = _repo.lastLoadError?.trim();
        _snack(
          detail != null && detail.isNotEmpty
              ? 'Não foi possível abrir "${doc.fileName}": $detail'
              : 'Arquivo "${doc.fileName}" ainda não está disponível localmente nem na nuvem E2EE.',
          error: true,
          action: SnackBarAction(
            label: 'Reanexar',
            onPressed: () => _reattachDocBytes(doc),
          ),
        );
        return;
      }
      await showUniversalAttachmentViewer(
        context,
        filePath: doc.fileName,
        title: doc.fileName,
        fileType: doc.fileName.split('.').last,
        bytes: bytes,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reattachDocBytes(CongregationAccountDoc doc) async {
    try {
      final picked = await ReliableFilePicker.pickFiles(allowMultiple: false);
      if (picked.isEmpty) return;
      final file = picked.first;
      final bytes = file.bytes;
      if (bytes.isEmpty) {
        _snack('O arquivo selecionado está vazio.', error: true);
        return;
      }
      setState(() => _busy = true);
      await _repo.replaceDocumentBytes(
        docId: doc.id,
        newBytes: bytes,
        newFileName: doc.fileName,
      );
      _triggerSyncAfterDocMutation();
      if (!mounted) return;
      _snack(
        'Arquivo "${doc.fileName}" reanexado e enviado para sincronização!',
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao reanexar "${doc.fileName}"', e, st);
      _snack('Erro ao reanexar arquivo: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _downloadDoc(CongregationAccountDoc doc) async {
    setState(() => _busy = true);
    try {
      final bytes = await _repo.loadDocumentBytes(
        doc.id,
        fetchRemoteIfMissing: true,
        syncService: _syncService,
      );
      if (bytes == null || bytes.isEmpty) {
        final detail = _repo.lastLoadError?.trim();
        _snack(
          detail != null && detail.isNotEmpty
              ? 'Indisponível para download ("${doc.fileName}"): $detail'
              : 'Arquivo "${doc.fileName}" indisponível para download.',
          error: true,
        );
        return;
      }
      await BinaryFileSaver.saveBytes(
        fileName: doc.fileName,
        bytes: bytes,
        mimeType: doc.mimeType,
      );
      _snack('Download iniciado: ${doc.fileName}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _extractPdfIntoMonth(CongregationAccountDoc doc) async {
    setState(() => _busy = true);
    Uint8List? bytes;
    try {
      bytes = await _repo.loadDocumentBytes(
        doc.id,
        fetchRemoteIfMissing: true,
        syncService: _syncService,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      final detail = _repo.lastLoadError?.trim();
      _snack(
        detail != null && detail.isNotEmpty
            ? 'Arquivo indisponível para leitura: $detail'
            : 'Arquivo indisponível para leitura.',
        error: true,
      );
      return;
    }
    String? preText;
    if (kIsWeb && WebPdfRasterizer.isSupported) {
      try {
        final t = await WebPdfRasterizer.extractText(bytes)
            .timeout(const Duration(seconds: 12), onTimeout: () => '');
        if (t.trim().isNotEmpty) preText = t;
      } catch (e, st) {
        AppLogger.debug(
          'Fallback p/ extrator Dart puro (${doc.fileName}): $e',
          st,
        );
      }
    }
    final extracted = PdfTextExtractor.parseAccountPdf(
      bytes,
      fileName: doc.fileName,
      preExtractedText: preText,
    );
    final monthKey =
        extracted.detectedMonthKey ??
        (doc.normalizedMonthKey.length == 7
            ? doc.normalizedMonthKey
            : CongregationAccountsState.defaultCurrentMonths().first);
    final state = await _repo.loadState();
    final current =
        state.monthlyLedgers[monthKey] ??
        CongregationMonthlyLedger(monthKey: monthKey);
    if (!mounted) return;

    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Leitura automática — ${doc.fileName}'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Formulário detectado: ${extracted.detectedForm}'
                  '${extracted.detectedMonthKey != null ? ' (${CongregationAccountsState.monthLabel(extracted.detectedMonthKey!)})' : ''} · '
                  '${extracted.parsedTransactionsCount > 0 ? '${extracted.parsedTransactionsCount} lançamento(s) · ' : ''}'
                  'Valores: ${extracted.allAmountsCents.length}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                if (extracted.extractionHint != null) ...[
                  Text(
                    extracted.extractionHint!,
                    style: const TextStyle(fontSize: 12.5, color: Colors.amber),
                  ),
                ] else if (!extracted.hasSuggestedValues)
                  const Text(
                    'Nenhum valor rotulado foi reconhecido automaticamente (pode ser um PDF digitalizado como imagem). Use "Informar valores" manualmente se necessário.',
                    style: TextStyle(fontSize: 12.5, color: Colors.grey),
                  )
                else ...[
                  if (extracted.donativosObraMundialCents != null)
                    Text(
                      'Obra Mundial — Caixas [O]: ${CongregationAccountsState.formatBrl(extracted.donativosObraMundialCents!)}',
                    ),
                  if (extracted.resolucaoMensalCents != null)
                    Text(
                      'Resolução Mensal Obra Mundial: ${CongregationAccountsState.formatBrl(extracted.resolucaoMensalCents!)}',
                    ),
                  if (extracted.donativosCongregacaoCents != null)
                    Text(
                      'Congregação [C]: ${CongregationAccountsState.formatBrl(extracted.donativosCongregacaoCents!)}',
                    ),
                  if (extracted.donativosEletronicosCents != null)
                    Text(
                      'Eletrônicos [CE]: ${CongregationAccountsState.formatBrl(extracted.donativosEletronicosCents!)}',
                    ),
                  if (extracted.depositosEspecieCents != null)
                    Text(
                      'Depósitos em espécie [D]: ${CongregationAccountsState.formatBrl(extracted.depositosEspecieCents!)}',
                    ),
                  if (extracted.fundosBetelCents != null)
                    Text(
                      'Fundos em Betel [F]: ${CongregationAccountsState.formatBrl(extracted.fundosBetelCents!)}',
                    ),
                  if (extracted.jurosRendimentosCents != null)
                    Text(
                      'Rendimentos/Juros [J]: ${CongregationAccountsState.formatBrl(extracted.jurosRendimentosCents!)}',
                    ),
                  if (extracted.despesasGeraisCents != null)
                    Text(
                      'Despesas Gerais [G/D]: ${CongregationAccountsState.formatBrl(extracted.despesasGeraisCents!)}',
                    ),
                  if (extracted.diferencaDonativosS26Cents != null)
                    Text(
                      'Total Seção Donativos S-26: ${CongregationAccountsState.formatBrl(extracted.diferencaDonativosS26Cents!)}',
                    ),
                  if (extracted.assembleiaEventosCents != null)
                    Text(
                      'Assembleias [G]: ${CongregationAccountsState.formatBrl(extracted.assembleiaEventosCents!)}',
                    ),
                  if (extracted.grandesDespesasPrevistasCents != null)
                    Text(
                      'Grandes Despesas [GP]: ${CongregationAccountsState.formatBrl(extracted.grandesDespesasPrevistasCents!)}',
                    ),
                  if (extracted.transferenciaBetelTo62Cents != null)
                    Text(
                      'TO-62: ${CongregationAccountsState.formatBrl(extracted.transferenciaBetelTo62Cents!)}'
                      '${extracted.to62ConfirmationRef != null ? ' (${extracted.to62ConfirmationRef})' : ''}',
                    ),
                  if (extracted.remessaViaBetelCents != null)
                    Text(
                      'Remessa via Betel / Eletrônicos: ${CongregationAccountsState.formatBrl(extracted.remessaViaBetelCents!)}',
                    ),
                  if (extracted.remessaViaBancoCents != null)
                    Text(
                      'Remessa — complemento Conta Bancária: ${CongregationAccountsState.formatBrl(extracted.remessaViaBancoCents!)}',
                    ),
                  if (extracted.to62DateBr != null)
                    Text(
                      'Data TO-62: ${extracted.to62DateBr}'
                      ' (${CongregationAccountsState.isTo62DateOnTime(monthKey, extracted.to62DateBr!) ? 'no prazo até dia 6 ✓' : 'após dia 6 ⚠'})',
                    ),
                  if (extracted.maxCashDonationCents != null &&
                      extracted.maxCashDonationCents! >
                          CongregationAccountsState
                              .cashDonationAlertThresholdCents)
                    Text(
                      '⚠ Donativo individual > R\$ 30.000,00: ${CongregationAccountsState.formatBrl(extracted.maxCashDonationCents!)} (Ap. C § 5)',
                      style: const TextStyle(color: Colors.amber),
                    ),
                  if (extracted.saldoContaS26Cents != null)
                    Text(
                      'S-26 — CONTA (Total): ${CongregationAccountsState.formatBrl(extracted.saldoContaS26Cents!)}',
                    ),
                  if (extracted.saldoOutraContaS26Cents != null)
                    Text(
                      'S-26 — OUTRA CONTA / Betel (Total): ${CongregationAccountsState.formatBrl(extracted.saldoOutraContaS26Cents!)}',
                    ),
                  if (extracted.saldoFinalCents != null)
                    Text(
                      'Saldo Final Disponível: ${CongregationAccountsState.formatBrl(extracted.saldoFinalCents!)}',
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Fechar'),
          ),
          if (extracted.hasSuggestedValues)
            FilledButton.icon(
              icon: const Icon(Icons.auto_fix_high, size: 17),
              label: Text(
                'Aplicar em ${CongregationAccountsState.monthLabel(monthKey)}',
              ),
              onPressed: () => Navigator.pop(ctx, true),
            ),
        ],
      ),
    );
    if (apply == true) {
      await _repo.saveMonthlyLedger(extracted.mergeInto(current));
      _snack(
        'Valores extraídos aplicados em ${CongregationAccountsState.monthLabel(monthKey)}!',
      );
    }
  }

  Future<void> _signDoc(CongregationAccountDoc doc) async {
    setState(() => _busy = true);
    Uint8List? bytes;
    try {
      bytes = await _repo.loadDocumentBytes(
        doc.id,
        fetchRemoteIfMissing: true,
        syncService: _syncService,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      final detail = _repo.lastLoadError?.trim();
      _snack(
        detail != null && detail.isNotEmpty
            ? 'Arquivo indisponível: $detail'
            : 'Arquivo não encontrado neste dispositivo nem no E2EE.',
        error: true,
        action: SnackBarAction(
          label: 'Reanexar',
          onPressed: () => _reattachDocBytes(doc),
        ),
      );
      return;
    }
    if (!doc.isPdf && !doc.isImage) {
      _snack(
        'Apenas PDFs e imagens (PNG/JPG/WebP) podem ser assinados diretamente.',
        error: true,
      );
      return;
    }
    final signedBytes = await showPdfSignatureDialog(
      context,
      db: ref.read(databaseProvider),
      sourceBytes: bytes,
      fileName: doc.fileName,
      isImage: doc.isImage,
    );
    if (signedBytes == null) return;
    final newName = doc.isPdf
        ? doc.fileName
        : '${doc.fileName.replaceAll(RegExp(r'\.[^.]+$'), '')}_assinado.pdf';
    await _repo.replaceDocumentBytes(
      docId: doc.id,
      newBytes: signedBytes,
      newFileName: newName,
      signed: true,
    );
    _snack('Documento assinado, atualizado na pasta e enfileirado para sync!');
  }

  Future<void> _signStandalonePdf() async {
    try {
      final picked = await ReliableFilePicker.pickFiles(
        allowMultiple: false,
        allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg', 'webp'],
      );
      if (picked.isEmpty || !mounted) return;
      final file = picked.first;
      final lower = file.name.toLowerCase();
      final isImg = !lower.endsWith('.pdf');
      final signedBytes = await showPdfSignatureDialog(
        context,
        db: ref.read(databaseProvider),
        sourceBytes: file.bytes,
        fileName: file.name,
        isImage: isImg,
      );
      if (signedBytes == null) return;
      final base = file.name.replaceAll(RegExp(r'\.[^.]+$'), '');
      await BinaryFileSaver.saveBytes(
        fileName: '${base}_assinado.pdf',
        bytes: signedBytes,
        mimeType: 'application/pdf',
      );
      _snack('PDF assinado exportado!');
    } catch (e, st) {
      AppLogger.warning('Falha ao assinar PDF avulso', e, st);
      _snack('Erro ao abrir PDF: $e', error: true);
    }
  }

  Future<void> _editDocNote(CongregationAccountDoc doc) async {
    final ctrl = TextEditingController(text: doc.notes);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Observação — ${doc.fileName}'),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'Ex.: Conferido com extrato, recibo #12, etc.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (res == null) return;
    await _repo.updateDocumentMeta(docId: doc.id, notes: res);
  }

  Future<void> _addMonthDialog(CongregationAccountsState state) async {
    final now = DateTime.now();
    int year = now.year - 1;
    int month = now.month;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Abrir mês anterior'),
          content: Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  initialValue: month,
                  decoration: const InputDecoration(labelText: 'Mês'),
                  items: List.generate(
                    12,
                    (i) => DropdownMenuItem(
                      value: i + 1,
                      child: Text((i + 1).toString().padLeft(2, '0')),
                    ),
                  ),
                  onChanged: (v) => setD(() => month = v ?? month),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButtonFormField<int>(
                  initialValue: year,
                  decoration: const InputDecoration(labelText: 'Ano'),
                  items: List.generate(
                    10,
                    (i) => DropdownMenuItem(
                      value: now.year - 7 + i,
                      child: Text('${now.year - 7 + i}'),
                    ),
                  ),
                  onChanged: (v) => setD(() => year = v ?? year),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                ctx,
                '$year-${month.toString().padLeft(2, '0')}',
              ),
              child: const Text('Abrir'),
            ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    final updated = <String>{picked, ...state.currentMonths}.toList()
      ..sort((a, b) => b.compareTo(a));
    await _repo.saveState(state.copyWith(currentMonths: updated));
    setState(() => _selectedMonth = picked);
  }

  Future<void> _exportZipDialog(CongregationAccountsState state) async {
    final allMonths = <String>{
      ...state.last12Months,
      ...state.olderMonths,
    }.toList()..sort((a, b) => b.compareTo(a));
    final initial = _selectedMonth != null
        ? {_selectedMonth!}
        : state.last12Months.take(3).toSet();
    final selectedMonths = Set<String>.from(initial);
    bool includePermanent = true;
    bool includeArchive = false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final missingCount = _countMissingForSelection(
            state,
            selectedMonths.toList(),
            includePermanent,
          );
          final docsInSel = state.documents
              .where(
                (d) =>
                    (includePermanent &&
                        d.scope == AccountFolderScope.permanent) ||
                    (d.scope != AccountFolderScope.permanent &&
                        selectedMonths.contains(d.normalizedMonthKey)),
              )
              .length;
          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.folder_zip_outlined, color: AppTheme.primaryBlue),
                SizedBox(width: 8),
                Expanded(child: Text('Exportar ZIP (Verificação / Viajante)')),
              ],
            ),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$docsInSel arquivo(s) encontrado(s) na seleção (arquivos renomeados dentro das pastas S-27b).',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (missingCount > 0)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber),
                        ),
                        child: Text(
                          'Atenção: $missingCount item(ns) obrigatório(s) faltando na seleção. Eles serão listados em 00_RELATORIO_COMPLETUDE.txt dentro do ZIP.',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      )
                    else
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.green.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.green),
                        ),
                        child: const Text(
                          'Tudo completo! Nenhum documento obrigatório faltando.',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final mk in allMonths)
                          FilterChip(
                            label: Text(
                              CongregationAccountsState.monthLabel(mk),
                            ),
                            selected: selectedMonths.contains(mk),
                            onSelected: (sel) => setD(() {
                              if (sel) {
                                selectedMonths.add(mk);
                              } else {
                                selectedMonths.remove(mk);
                              }
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: includePermanent,
                      onChanged: (v) =>
                          setD(() => includePermanent = v ?? true),
                      title: const Text(
                        'Incluir Aprovações Permanentes (§ 51)',
                      ),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: includeArchive,
                      onChanged: (v) => setD(() => includeArchive = v ?? false),
                      title: const Text(
                        'Incluir pasta 03_Arquivo_7_Anos (todos arquivados)',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar'),
              ),
              TextButton.icon(
                icon: const Icon(Icons.link_rounded, size: 18),
                label: const Text('Links ativos'),
                onPressed: () {
                  Navigator.pop(ctx, false);
                  unawaited(_showSharedZipLinksDialog());
                },
              ),
              OutlinedButton.icon(
                key: const ValueKey('btn_share_zip_readonly'),
                icon: const Icon(Icons.share_outlined, size: 18),
                label: const Text('Criar link (somente leitura)'),
                onPressed: selectedMonths.isEmpty && !includePermanent
                    ? null
                    : () {
                        Navigator.pop(ctx, false);
                        unawaited(
                          _createReadOnlyZipShareLink(
                            monthsFilter: selectedMonths.toList(),
                            includePermanent: includePermanent,
                            includeArchive7Years: includeArchive,
                          ),
                        );
                      },
              ),
              FilledButton.icon(
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Gerar ZIP'),
                onPressed: selectedMonths.isEmpty && !includePermanent
                    ? null
                    : () => Navigator.pop(ctx, true),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      final result = await _repo.exportAuditZipBytes(
        monthsFilter: selectedMonths.toList(),
        includePermanent: includePermanent,
        includeArchive7Years: includeArchive,
        fetchMissingFromCloud: true,
      );
      final stamp = DateTime.now();
      final fname =
          'contas_congregacao_${stamp.year}-${stamp.month.toString().padLeft(2, '0')}-${stamp.day.toString().padLeft(2, '0')}.zip';
      await BinaryFileSaver.saveBytes(
        fileName: fname,
        bytes: result.zipBytes,
        mimeType: 'application/zip',
      );
      if (result.missingBinaryFiles.isNotEmpty) {
        _snack(
          'ZIP com ${result.includedFiles} arquivo(s). Atenção: ${result.missingBinaryFiles.length} arquivo(s) ainda sem binário local/nuvem E2EE.',
          error: result.includedFiles == 0,
        );
      } else {
        _snack(
          'ZIP gerado com ${result.includedFiles} arquivo(s) organizados em pastas S-27b!',
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao exportar ZIP das contas', e, st);
      _snack('Erro ao gerar ZIP: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createReadOnlyZipShareLink({
    required List<String> monthsFilter,
    required bool includePermanent,
    required bool includeArchive7Years,
  }) async {
    var selectedExpiry = const Duration(days: 7);
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Criar link somente leitura'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Atenção: qualquer pessoa com este link poderá baixar APENAS este arquivo ZIP (sem editar, apagar ou acessar outras pastas) enquanto o link estiver ativo.\n\n'
                'O destinatário não precisa de login nem da frase E2EE de 24 palavras. Por isso, este arquivo específico fica armazenado sem E2EE até expirar ou ser revogado.',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<Duration>(
                initialValue: selectedExpiry,
                decoration: const InputDecoration(
                  labelText: 'Validade do link',
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(
                    value: Duration(hours: 24),
                    child: Text('24 horas'),
                  ),
                  DropdownMenuItem(
                    value: Duration(days: 7),
                    child: Text('7 dias (recomendado)'),
                  ),
                  DropdownMenuItem(
                    value: Duration(days: 30),
                    child: Text('30 dias'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setD(() => selectedExpiry = v);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.link_rounded, size: 18),
              label: const Text('Gerar link'),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );
    if (proceed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      var result = await _repo.exportAuditZipBytes(
        monthsFilter: monthsFilter,
        includePermanent: includePermanent,
        includeArchive7Years: includeArchive7Years,
        fetchMissingFromCloud: true,
      );
      if (result.missingBinaryFiles.isNotEmpty && mounted) {
        setState(() => _busy = false);
        final choice = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('ZIP incompleto detectado'),
            content: SingleChildScrollView(
              child: Text(
                '${result.missingBinaryFiles.length} arquivo(s) ainda não têm binário disponível:\n\n'
                '• ${result.missingBinaryFiles.take(10).join('\n• ')}'
                '${result.missingBinaryFiles.length > 10 ? '\n…' : ''}',
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'cancel'),
                child: const Text('Cancelar'),
              ),
              OutlinedButton(
                onPressed: () => Navigator.pop(ctx, 'repair'),
                child: const Text('Reparar / Sincronizar antes'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, 'continue'),
                child: const Text('Criar link mesmo assim'),
              ),
            ],
          ),
        );
        if (choice == 'repair') {
          if (!mounted) return;
          setState(() => _busy = true);
          await MediaIntegrityScanner(
            db: _repo.db,
            syncService: _syncService,
          ).scanAndRepair(autoRepair: true, interactiveDrive: true);
          result = await _repo.exportAuditZipBytes(
            monthsFilter: monthsFilter,
            includePermanent: includePermanent,
            includeArchive7Years: includeArchive7Years,
            fetchMissingFromCloud: true,
          );
        } else if (choice != 'continue') {
          return;
        }
        if (mounted) setState(() => _busy = true);
      }

      final stamp = DateTime.now();
      final fname =
          'contas_congregacao_${stamp.year}-${stamp.month.toString().padLeft(2, '0')}-${stamp.day.toString().padLeft(2, '0')}.zip';
      final shareService = CongregationZipShareService(db: _repo.db);
      final record = await shareService.createReadOnlyShareLink(
        zipBytes: result.zipBytes,
        fileName: fname,
        label:
            'Contas (${monthsFilter.isEmpty ? 'permanentes' : monthsFilter.join(', ')})',
        expiresIn: selectedExpiry,
        missingFiles: result.missingBinaryFiles,
      );
      await Clipboard.setData(ClipboardData(text: record.signedUrl));
      if (!mounted) return;
      _snack(
        'Link somente leitura criado e copiado! Válido até ${record.expiresAt.toLocal().toString().substring(0, 16)}.',
        action: SnackBarAction(
          label: 'Gerenciar',
          onPressed: () => unawaited(_showSharedZipLinksDialog()),
        ),
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao criar link somente leitura do ZIP', e, st);
      _snack('Não foi possível criar o link: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showSharedZipLinksDialog() async {
    final shareService = CongregationZipShareService(db: _repo.db);
    var links = await shareService.listLinks();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Links de ZIP ativos (somente leitura)'),
          content: SizedBox(
            width: 480,
            child: links.isEmpty
                ? const Text('Nenhum link compartilhado ativo.')
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: links.length,
                    separatorBuilder: (_, _) => const Divider(height: 12),
                    itemBuilder: (_, idx) {
                      final item = links[idx];
                      final exp = item.expiresAt.toLocal().toString().substring(
                        0,
                        16,
                      );
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          item.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${(item.sizeBytes / 1024).toStringAsFixed(0)} KB · '
                          '${item.isExpired ? 'Expirado' : 'Expira em $exp'}',
                        ),
                        trailing: Wrap(
                          spacing: 4,
                          children: [
                            IconButton(
                              tooltip: 'Copiar link',
                              icon: const Icon(Icons.copy_rounded, size: 18),
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: item.signedUrl),
                                );
                                _snack('Link copiado!');
                              },
                            ),
                            IconButton(
                              tooltip: 'Revogar link',
                              icon: const Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: Colors.redAccent,
                              ),
                              onPressed: () async {
                                try {
                                  await shareService.revokeLink(item.id);
                                  final updated = await shareService
                                      .listLinks();
                                  setD(() => links = updated);
                                  _snack('Link revogado com sucesso!');
                                } catch (e) {
                                  _snack(
                                    'Falha ao revogar link: $e',
                                    error: true,
                                  );
                                }
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Fechar'),
            ),
          ],
        ),
      ),
    );
  }

  int _countMissingForSelection(
    CongregationAccountsState state,
    List<String> months,
    bool includePermanent,
  ) {
    int count = 0;
    if (includePermanent) {
      count += state
          .evaluatePermanentCompleteness()
          .missingRequiredSlots
          .length;
    }
    for (final m in months) {
      count += state.evaluateMonthCompleteness(m).missingRequiredSlots.length;
    }
    return count;
  }

  String? _defaultTemplateIdForSlot(String slotKey) => switch (slotKey) {
    'resolucao_mensal' => 'builtin_resolucaoObraMundial',
    'lista_aprovados_pagamento' => 'builtin_listaAprovadosPagamento',
    'saldo_limite' => 'builtin_aprovacaoSaldoLimite',
    'acordos_eletronicos' => 'builtin_acordoEletronico',
    'aprovacao_depositos' => 'builtin_aprovacaoFrequenciaDepositos',
    'limite_coordenador_cfsr' => 'builtin_limiteCoordenador',
    'cartas_agradecimento' => 'builtin_cartaAgradecimentoDoador',
    's25b' => 'builtin_termoAuditoriaS25b',
    'despesas' => 'builtin_resolucaoUnicaDespesa',
    _ => null,
  };

  Future<void> _openTemplatesDialog(
    CongregationAccountsState state,
    String targetMonthKey, {
    String? initialTemplateId,
    int initialTabIndex = 0,
    CongregationAccountDoc? existingDocToReplace,
  }) async {
    final savedSigs = await SavedSignaturesStore.loadAll(
      ref.read(databaseProvider),
    );
    if (!mounted) return;

    final meta = existingDocToReplace?.sourceMeta;
    final effTplId =
        initialTemplateId ??
        meta?['templateId']?.toString() ??
        (existingDocToReplace != null
            ? _defaultTemplateIdForSlot(existingDocToReplace.slotKey)
            : null);
    final effLhId = meta?['letterheadProfileId']?.toString();

    final result = await showCongregationTemplatesStudioDialog(
      context,
      state: state,
      congregation: widget.workspace.congregation,
      savedSignatures: savedSigs,
      initialTemplateId: effTplId,
      initialLetterheadProfileId: effLhId,
      initialTabIndex: initialTabIndex,
      initialDateBr: meta?['dateBr']?.toString(),
      initialDonorName: meta?['donorName']?.toString(),
      initialDonorAmountCents: (meta?['donorAmountCents'] as num?)?.toInt(),
      initialAuditorName: meta?['auditorName']?.toString(),
      initialCustomNotes: meta?['customNotes']?.toString(),
      isUpdatingExistingDoc: existingDocToReplace != null,
      updatingFileName: existingDocToReplace?.fileName,
    );
    if (result == null) return;

    final updatedState = state.copyWith(
      letterheadConfigJson: result.letterhead.toJson(),
      letterheadProfilesJson: result.letterheadProfiles
          .map((p) => p.toJson())
          .toList(),
      customTemplatesJson: result.customTemplates
          .map((t) => t.toJson())
          .toList(),
      templateOverridesJson: result.templateOverrides,
    );
    await _repo.saveState(updatedState);

    final tpl = result.generateTemplate;
    if (tpl == null) {
      _snack(
        'Modelos, timbres, logotipos e assinaturas salvos (sincronizados via E2EE)!',
      );
      return;
    }

    // Proteção contra sobrescrever acidentalmente um arquivo com outro modelo diferente!
    if (existingDocToReplace != null &&
        existingDocToReplace.slotKey != 'outros_permanentes' &&
        tpl.targetSlotKey != existingDocToReplace.slotKey) {
      if (!mounted) return;
      final confirmOverwrite = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Modelo diferente do arquivo!'),
          content: Text(
            'Você abriu "${existingDocToReplace.fileName}", mas selecionou o modelo '
            '"${tpl.title}".\n\nDeseja realmente substituir este arquivo por outro documento '
            'ou prefere cancelar para escolher o modelo certo?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Substituir mesmo assim'),
            ),
          ],
        ),
      );
      if (confirmOverwrite != true) return;
    }

    setState(() => _busy = true);
    try {
      final pdfBytes = await CongregationOfficialTemplates.generateFromSpec(
        template: tpl,
        letterhead: result.letterhead,
        accountsState: updatedState,
        congregation: widget.workspace.congregation,
        targetMonthKey: targetMonthKey,
        donorName: result.donorName,
        donorAmountCents: result.donorAmountCents,
        auditorName: result.auditorName,
        customNotes: result.customNotes,
        customDateBr: result.customDateBr,
      );

      final isPerm = existingDocToReplace != null
          ? existingDocToReplace.scope == AccountFolderScope.permanent
          : tpl.targetScope == AccountFolderScope.permanent;
      final effScope = isPerm
          ? AccountFolderScope.permanent
          : AccountFolderScope.currentMonth;
      final periodKey = isPerm ? 'permanent' : targetMonthKey;

      Uint8List finalBytes = pdfBytes;
      bool signed = (tpl.signersOverride ?? result.letterhead.signers).any(
        (s) =>
            s.signaturePngBase64Override != null &&
            s.signaturePngBase64Override != 'BLANK' &&
            s.signaturePngBase64Override!.trim().isNotEmpty,
      );

      if (result.openSignatureEditorAfter && mounted) {
        final allTemplates = CongregationOfficialTemplates.resolveAllTemplates(
          updatedState,
        );
        if (!mounted) return;
        final edited = await showPdfSignatureDialog(
          context,
          db: ref.read(databaseProvider),
          sourceBytes: pdfBytes,
          fileName:
              existingDocToReplace?.fileName ?? '${tpl.targetSlotKey}.pdf',
          templateOptions: [
            for (final t in allTemplates) (id: t.id, label: t.title),
          ],
          initialTemplateId: tpl.id,
          layoutOptions: [
            for (final l in OfficialDocLayoutStyle.values)
              (id: l.id, label: l.name),
          ],
          initialLayoutId: result.letterhead.layoutStyleId,
          initialDateBr: result.customDateBr,
          initialIncludeSignatureVisuals: true,
          onRegeneratePdf:
              ({templateId, layoutId, dateBr, includeSignatureVisuals}) async {
                final chosenTpl =
                    allTemplates.where((t) => t.id == templateId).firstOrNull ??
                    tpl;
                final chosenLh = result.letterhead.copyWith(
                  layoutStyleId: layoutId ?? result.letterhead.layoutStyleId,
                );
                return CongregationOfficialTemplates.generateFromSpec(
                  template: chosenTpl,
                  letterhead: chosenLh,
                  accountsState: updatedState,
                  congregation: widget.workspace.congregation,
                  targetMonthKey: targetMonthKey,
                  donorName: result.donorName,
                  donorAmountCents: result.donorAmountCents,
                  auditorName: result.auditorName,
                  customNotes: result.customNotes,
                  customDateBr: dateBr ?? result.customDateBr,
                  includeSignatureVisuals: includeSignatureVisuals ?? true,
                );
              },
        );
        if (edited == null) {
          if (!mounted) return;
          final saveUnsigned = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Salvar PDF sem alterações?'),
              content: const Text(
                'Você fechou o editor de assinatura. Deseja salvar o PDF gerado na pasta mesmo assim para não perdê-lo?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Descartar'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Salvar na pasta'),
                ),
              ],
            ),
          );
          if (saveUnsigned != true) return;
        } else {
          finalBytes = edited;
          signed = true;
        }
      }

      final sourceMeta = <String, dynamic>{
        'kind': 'template',
        'templateId': tpl.id,
        'letterheadProfileId': result.letterhead.id,
        'dateBr': result.customDateBr,
        'donorName': result.donorName,
        'donorAmountCents': result.donorAmountCents,
        'auditorName': result.auditorName,
        'customNotes': result.customNotes,
        'monthKey': targetMonthKey,
      };

      if (existingDocToReplace != null) {
        await _repo.replaceDocumentBytes(
          docId: existingDocToReplace.id,
          newBytes: finalBytes,
          newFileName: existingDocToReplace.fileName,
          signed: signed,
          sourceMeta: sourceMeta,
        );
        _snack(
          '"${existingDocToReplace.fileName}" atualizado com o novo modelo/timbre!',
        );
      } else {
        await _repo.addDocument(
          scope: effScope,
          periodKey: periodKey,
          slotKey: tpl.targetSlotKey,
          fileName: '${tpl.targetSlotKey}.pdf',
          mimeType: 'application/pdf',
          bytes: finalBytes,
          signed: signed,
          autoRename: true,
          sourceMeta: sourceMeta,
        );
        _snack(
          'Documento "${tpl.title}" gerado e salvo na pasta ${isPerm ? "Permanentes" : CongregationAccountsState.monthLabel(targetMonthKey)}!',
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar documento oficial', e, st);
      _snack('Erro ao gerar documento: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _renameDoc(CongregationAccountDoc doc) async {
    final ctrl = TextEditingController(text: doc.fileName);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Renomear arquivo'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Novo nome (com extensão, ex.: .pdf)',
            isDense: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Renomear'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (newName == null || newName.isEmpty || newName == doc.fileName) return;
    await _repo.updateDocumentMeta(docId: doc.id, fileName: newName);
    _snack('Arquivo renomeado para "$newName"!');
  }

  Future<void> _rotateDoc90(CongregationAccountDoc doc) async {
    setState(() => _busy = true);
    try {
      final raw = await _repo.loadDocumentBytes(
        doc.id,
        fetchRemoteIfMissing: true,
        syncService: _syncService,
      );
      if (raw == null || raw.isEmpty) {
        final detail = _repo.lastLoadError?.trim();
        _snack(
          detail != null && detail.isNotEmpty
              ? 'Arquivo indisponível: $detail'
              : 'Bytes do arquivo não disponíveis localmente.',
          error: true,
          action: SnackBarAction(
            label: 'Reanexar',
            onPressed: () => _reattachDocBytes(doc),
          ),
        );
        return;
      }
      final rotated = doc.isPdf
          ? await PdfAnnotationService.rotatePdf90(raw)
          : await PdfAnnotationService.rotateImage90(raw);
      await _repo.replaceDocumentBytes(
        docId: doc.id,
        newBytes: rotated,
        newFileName: doc.fileName,
      );
      _snack('"${doc.fileName}" girado 90° no sentido horário (sync E2EE)!');
    } catch (e, st) {
      AppLogger.warning('Falha ao girar arquivo 90°', e, st);
      _snack('Erro ao girar arquivo: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openS24ReceiptsDialog(
    CongregationAccountsState state,
    String defaultMonthKey,
  ) async {
    var currentState = state;
    await showDialog<void>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final receipts = currentState.s24ReceiptsJson
              .map((m) => S24ReceiptData.fromJson(m))
              .where((r) => r.id.isNotEmpty)
              .toList();
          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.receipt_long_outlined, color: AppTheme.primaryBlue),
                SizedBox(width: 8),
                Expanded(child: Text('Recibos S-24 (S-24-T 05/21)')),
              ],
            ),
            content: SizedBox(
              width: 560,
              height: 380,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.add, size: 17),
                      label: const Text('Novo Recibo S-24'),
                      onPressed: () async {
                        final saved = await _editSingleS24ReceiptDialog(
                          currentState,
                          null,
                          defaultMonthKey,
                        );
                        if (saved != null) {
                          currentState = saved;
                          setDlg(() {});
                        }
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: receipts.isEmpty
                        ? const Center(
                            child: Text(
                              'Nenhum recibo S-24 criado ainda.\nClique em "Novo Recibo S-24" para gerar idêntico ao formulário oficial.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.grey),
                            ),
                          )
                        : ListView.builder(
                            itemCount: receipts.length,
                            itemBuilder: (_, i) {
                              final r = receipts[i];
                              return Card(
                                margin: const EdgeInsets.only(bottom: 6),
                                child: ListTile(
                                  dense: true,
                                  leading: const Icon(
                                    Icons.picture_as_pdf_outlined,
                                    color: Colors.redAccent,
                                  ),
                                  title: Text(
                                    '${r.type.label} · ${CongregationAccountsState.formatBrl(r.totalCents)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${r.dateBr} · ${CongregationAccountsState.monthLabel(r.monthKey)}',
                                  ),
                                  trailing: Wrap(
                                    spacing: 2,
                                    children: [
                                      IconButton(
                                        tooltip: 'Editar e atualizar PDF',
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          size: 18,
                                        ),
                                        onPressed: () async {
                                          final saved =
                                              await _editSingleS24ReceiptDialog(
                                                currentState,
                                                r,
                                                defaultMonthKey,
                                              );
                                          if (saved != null) {
                                            currentState = saved;
                                            setDlg(() {});
                                          }
                                        },
                                      ),
                                      IconButton(
                                        tooltip: 'Excluir recibo',
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          size: 18,
                                          color: Colors.redAccent,
                                        ),
                                        onPressed: () async {
                                          final lockMsg =
                                              S27bDomainValidators.checkS24DeletionLock(
                                                monthKey: r.monthKey,
                                                state: currentState,
                                              );
                                          if (lockMsg != null) {
                                            _snack(lockMsg, error: true);
                                            return;
                                          }
                                          final ok = await showDialog<bool>(
                                            context: ctx,
                                            builder: (c) => AlertDialog(
                                              title: const Text(
                                                'Excluir recibo S-24?',
                                              ),
                                              content: Text(
                                                'Confirme a exclusão do recibo ${r.type.label} (${r.dateBr}). Esta ação remove o PDF vinculado.',
                                              ),
                                              actions: [
                                                TextButton(
                                                  onPressed: () =>
                                                      Navigator.pop(c, false),
                                                  child: const Text('Cancelar'),
                                                ),
                                                FilledButton(
                                                  onPressed: () =>
                                                      Navigator.pop(c, true),
                                                  child: const Text('Excluir'),
                                                ),
                                              ],
                                            ),
                                          );
                                          if (ok != true) return;
                                          if (r.linkedDocId != null &&
                                              r.linkedDocId!.isNotEmpty) {
                                            await _repo.deleteDocument(
                                              r.linkedDocId!,
                                            );
                                          }
                                          final fresh = await _repo.loadState();
                                          final nextList = fresh.s24ReceiptsJson
                                              .where(
                                                (m) =>
                                                    m['id']?.toString() != r.id,
                                              )
                                              .toList();
                                          final updated = fresh.copyWith(
                                            s24ReceiptsJson: nextList,
                                          );
                                          await _repo.saveState(updated);
                                          currentState = updated;
                                          setDlg(() {});
                                          _snack('Recibo S-24 excluído.');
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx),
                child: const Text('Fechar'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<CongregationAccountsState?> _editSingleS24ReceiptDialog(
    CongregationAccountsState state,
    S24ReceiptData? existing,
    String defaultMonthKey,
  ) async {
    final now = DateTime.now();
    final currentMonthKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final initMonth = existing?.monthKey.isNotEmpty == true
        ? existing!.monthKey
        : currentMonthKey;
    final monthOptions = <String>{
      currentMonthKey,
      defaultMonthKey,
      ...state.currentMonths,
      initMonth,
    }.toList()..sort((a, b) => b.compareTo(a));

    var type = existing?.type ?? S24ReceiptType.donativo;
    var monthKey = initMonth;
    final dateCtrl = TextEditingController(
      text: existing?.dateBr.isNotEmpty == true
          ? existing!.dateBr
          : '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}',
    );
    final wwCtrl = TextEditingController(
      text: _formatCentsInput(existing?.worldWorkCents ?? 0),
    );
    final localCtrl = TextEditingController(
      text: _formatCentsInput(existing?.localCongregationCents ?? 0),
    );
    final eDescCtrls = List.generate(
      3,
      (i) => TextEditingController(
        text: (existing != null && i < existing.extraLines.length)
            ? existing.extraLines[i].description
            : '',
      ),
    );
    final eValCtrls = List.generate(
      3,
      (i) => TextEditingController(
        text: _formatCentsInput(
          (existing != null && i < existing.extraLines.length)
              ? existing.extraLines[i].amountCents
              : 0,
        ),
      ),
    );
    final filledCtrl = TextEditingController(
      text: existing?.filledBy.isNotEmpty == true
          ? existing!.filledBy
          : state.autoAccountsServantName,
    );
    final checkedCtrl = TextEditingController(
      text: existing?.checkedBy.isNotEmpty == true
          ? existing!.checkedBy
          : state.autoSecretaryName,
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (_, setDlg) {
          final totalCents =
              _parseCentsInput(wwCtrl.text) +
              _parseCentsInput(localCtrl.text) +
              eValCtrls.fold<int>(0, (s, c) => s + _parseCentsInput(c.text));
          return AlertDialog(
            title: Text(
              existing == null ? 'Novo Recibo S-24' : 'Editar Recibo S-24',
            ),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: monthKey,
                            decoration: const InputDecoration(
                              labelText: 'Salvar no mês',
                              isDense: true,
                            ),
                            items: [
                              for (final m in monthOptions)
                                DropdownMenuItem(
                                  value: m,
                                  child: Text(
                                    CongregationAccountsState.monthLabel(m),
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) setDlg(() => monthKey = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: dateCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Data (DD/MM/AAAA)',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Escolha o tipo:',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final t in S24ReceiptType.appSelectableTypes)
                          ChoiceChip(
                            label: Text(t.label),
                            selected: type == t,
                            onSelected: (_) => setDlg(() => type = t),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Ap. E §1: Depósito no cofre e Adiantamento permanecem impressos no formulário, mas não são usados no fluxo do app.',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _moneyField(
                      wwCtrl,
                      'Donativos — Obra mundial',
                      onChanged: (_) => setDlg(() {}),
                    ),
                    _moneyField(
                      localCtrl,
                      'Donativos — Despesas da congregação local',
                      onChanged: (_) => setDlg(() {}),
                    ),
                    for (int i = 0; i < 3; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextField(
                                controller: eDescCtrls[i],
                                decoration: InputDecoration(
                                  labelText: 'Linha adicional ${i + 1}',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: TextField(
                                controller: eValCtrls[i],
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                inputFormatters: const [
                                  BrazilCurrencyInputFormatter(),
                                ],
                                onChanged: (_) => setDlg(() {}),
                                decoration: const InputDecoration(
                                  labelText: 'Valor',
                                  prefixText: 'R\$ ',
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        'TOTAL: ${CongregationAccountsState.formatBrl(totalCents)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: filledCtrl,
                            decoration: const InputDecoration(
                              labelText: '(Preenchido por)',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: checkedCtrl,
                            decoration: const InputDecoration(
                              labelText: '(Conferido por)',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
                label: const Text('Gerar e Salvar S-24'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed != true) return null;
    final receiptId = existing?.id ?? 's24_${_uuid.v4().substring(0, 8)}';
    final draft = S24ReceiptData(
      id: receiptId,
      monthKey: monthKey,
      dateBr: dateCtrl.text.trim(),
      type: type,
      worldWorkCents: _parseCentsInput(wwCtrl.text),
      localCongregationCents: _parseCentsInput(localCtrl.text),
      extraLines: [
        for (int i = 0; i < 3; i++)
          (
            description: eDescCtrls[i].text.trim(),
            amountCents: _parseCentsInput(eValCtrls[i].text),
          ),
      ],
      filledBy: filledCtrl.text.trim(),
      checkedBy: checkedCtrl.text.trim(),
      linkedDocId: existing?.linkedDocId,
    );

    try {
      final pdfBytes = await S24ReceiptPdfService.generatePdfBytes(draft);
      String docId;
      final existingLinkedId = existing?.linkedDocId;
      if (existingLinkedId != null &&
          state.documents.any((d) => d.id == existingLinkedId)) {
        docId = existingLinkedId;
        await _repo.replaceDocumentBytes(
          docId: docId,
          newBytes: pdfBytes,
          sourceMeta: {'kind': 's24', 'receiptId': receiptId},
        );
      } else {
        final savedDoc = await _repo.addDocument(
          scope: AccountFolderScope.currentMonth,
          periodKey: monthKey,
          slotKey: type.targetSlotKey,
          fileName: 'S-24_${monthKey}_${type.name}.pdf',
          mimeType: 'application/pdf',
          bytes: pdfBytes,
          notes: 'Recibo S-24 (${type.label} · ${draft.dateBr})',
          autoRename: true,
          sourceMeta: {'kind': 's24', 'receiptId': receiptId},
        );
        docId = savedDoc.id;
      }
      final savedReceipt = draft.copyWith(linkedDocId: docId);
      final fresh = await _repo.loadState();
      final nextList = [
        savedReceipt.toJson(),
        ...fresh.s24ReceiptsJson.where((m) => m['id']?.toString() != receiptId),
      ];
      final updated = fresh.copyWith(s24ReceiptsJson: nextList);
      await _repo.saveState(updated);
      _snack(
        'Recibo S-24 (${CongregationAccountsState.formatBrl(draft.totalCents)}) salvo em ${CongregationAccountsState.monthLabel(monthKey)}!',
      );
      return updated;
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar recibo S-24', e, st);
      _snack('Erro ao gerar recibo S-24: $e', error: true);
      return null;
    }
  }

  Future<void> _editMonthlyLedgerDialog(
    CongregationAccountsState state,
    String monthKey,
  ) async {
    final existing =
        state.monthlyLedgers[monthKey] ??
        CongregationMonthlyLedger(monthKey: monthKey);

    final oCtrl = TextEditingController(
      text: _formatCentsInput(existing.donativosObraMundialCents),
    );
    final resCtrl = TextEditingController(
      text: _formatCentsInput(existing.resolucaoMensalCents),
    );
    final cCtrl = TextEditingController(
      text: _formatCentsInput(existing.donativosCongregacaoCents),
    );
    final ceCtrl = TextEditingController(
      text: _formatCentsInput(existing.donativosEletronicosCents),
    );
    final fCtrl = TextEditingController(
      text: _formatCentsInput(existing.fundosBetelCents),
    );
    final jCtrl = TextEditingController(
      text: _formatCentsInput(existing.jurosRendimentosCents),
    );
    final dCtrl = TextEditingController(
      text: _formatCentsInput(existing.despesasGeraisCents),
    );
    final gCtrl = TextEditingController(
      text: _formatCentsInput(existing.assembleiaEventosCents),
    );
    final gpCtrl = TextEditingController(
      text: _formatCentsInput(existing.grandesDespesasPrevistasCents),
    );
    final to62Ctrl = TextEditingController(
      text: _formatCentsInput(existing.transferenciaBetelTo62Cents),
    );
    final depCtrl = TextEditingController(
      text: _formatCentsInput(existing.depositosEspecieCents),
    );
    final bigDonCtrl = TextEditingController(
      text: _formatCentsInput(existing.maiorDonativoEspecieCents),
    );
    final isNewRule =
        CongregationBankReconciliation.usesHubBalanceRemittanceRule(monthKey);
    final remBetelCtrl = TextEditingController(
      text: _formatCentsInput(existing.remessaViaBetelCents),
    );
    final remBancoCtrl = TextEditingController(
      text: _formatCentsInput(existing.remessaViaBancoCents),
    );
    final extCtrl = TextEditingController(
      text: _formatCentsInput(existing.saldoExtratoBancarioCents),
    );
    final extBetelCtrl = TextEditingController(
      text: _formatCentsInput(existing.saldoExtratoBetelCents),
    );
    final s26Ctrl = TextEditingController(
      text: _formatCentsInput(existing.saldoS26Cents),
    );
    final s26ContaCtrl = TextEditingController(
      text: _formatCentsInput(existing.saldoContaS26Cents),
    );
    final s26OutraCtrl = TextEditingController(
      text: _formatCentsInput(existing.saldoOutraContaS26Cents),
    );
    final s30Ctrl = TextEditingController(
      text: _formatCentsInput(existing.saldoS30Cents),
    );
    final diffCtrl = TextEditingController(
      text: _formatCentsInput(existing.diferencaDonativosS26Cents),
    );
    final notesCtrl = TextEditingController(text: existing.notas);
    bool to62Sent = existing.to62EnviadoNoPrazo;
    bool secInitialed = existing.extratoRubricadoSecretario;
    bool s24Zero = existing.s24ZeroConfirmed;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(
            'Dados S-27b — ${CongregationAccountsState.monthLabel(monthKey)}',
          ),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Estes valores alimentam automaticamente a Calculadora de Saldo Limite (§ 8), o Anúncio Mensal (§ 45) e os alertas de conciliação.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  _moneyField(
                    oCtrl,
                    '[O] Donativos Obra Mundial — Caixas de Donativos',
                    helperText: 'Valores recolhidos das caixas para a obra mundial (símbolo O no S-26).',
                  ),
                  _moneyField(
                    resCtrl,
                    '[Res.] Resolução mensal — Obra Mundial',
                    helperText: 'Valor mensal aprovado em resolução (S-30), separado das caixas.',
                  ),
                  _moneyField(cCtrl, '[C] Donativos Congregação — Caixas'),
                  _moneyField(ceCtrl, '[CE] Donativos Eletrônicos'),
                  _moneyField(fCtrl, '[F] Fundos em Betel / ATCJ'),
                  _moneyField(jCtrl, '[J] Juros / Rendimentos'),
                  const Divider(),
                  _moneyField(
                    dCtrl,
                    '[D] Despesas Gerais (entra no Saldo Limite)',
                  ),
                  _moneyField(
                    gCtrl,
                    '[G] Assembleias/Eventos (entra no Saldo Limite)',
                  ),
                  _moneyField(
                    gpCtrl,
                    '[GP] Grandes Despesas Previstas (§ 10, separado)',
                  ),
                  const Divider(),
                  _moneyField(to62Ctrl, 'Transferência Betel TO-62'),
                  if (isNewRule ||
                      existing.remessaViaBetelCents != 0 ||
                      existing.remessaViaBancoCents != 0) ...[
                    _moneyField(
                      remBetelCtrl,
                      'Remessa coberta via Betel / Eletrônicos (Dez/2026+)',
                    ),
                    _moneyField(
                      remBancoCtrl,
                      'Complemento da remessa via Conta Bancária (Dez/2026+)',
                    ),
                  ],
                  _moneyField(depCtrl, 'Total depositado em espécie'),
                  _moneyField(
                    bigDonCtrl,
                    'Maior donativo individual em espécie',
                  ),
                  const Divider(),
                  _moneyField(extCtrl, 'Saldo Final Extrato Bancário'),
                  if (isNewRule || existing.saldoExtratoBetelCents != 0)
                    _moneyField(
                      extBetelCtrl,
                      'Saldo Final Extrato Betel (Outra Conta)',
                    ),
                  if (isNewRule ||
                      existing.saldoContaS26Cents != 0 ||
                      existing.saldoOutraContaS26Cents != 0) ...[
                    _moneyField(s26ContaCtrl, 'S-26 — CONTA (Total do Resumo)'),
                    _moneyField(
                      s26OutraCtrl,
                      'S-26 — OUTRA CONTA / Betel (Total do Resumo)',
                    ),
                  ],
                  _moneyField(
                    s26Ctrl,
                    isNewRule
                        ? 'Saldo Disponível Final S-26 (Conta + Outra Conta)'
                        : 'Saldo Final Folha S-26',
                  ),
                  _moneyField(s30Ctrl, 'Saldo Final Relatório S-30'),
                  _moneyField(
                    diffCtrl,
                    'Total Seção Donativos S-26 (ideal: 0,00)',
                    allowNegative: true,
                  ),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: to62Sent,
                    onChanged: (v) => setD(() => to62Sent = v ?? false),
                    title: const Text('TO-62 enviado até o dia 6 (§ 26)'),
                  ),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: secInitialed,
                    onChanged: (v) => setD(() => secInitialed = v ?? false),
                    title: const Text(
                      'Extrato rubricado pelo Secretário (§ 5)',
                    ),
                  ),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: s24Zero,
                    onChanged: (v) => setD(() => s24Zero = v ?? false),
                    title: const Text(
                      'S-24 zerado confirmado (semana sem donativos — § 12)',
                    ),
                  ),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Notas'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Salvar mês'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await _repo.saveMonthlyLedger(
      existing.copyWith(
        monthKey: monthKey,
        donativosObraMundialCents: _parseCentsInput(oCtrl.text),
        resolucaoMensalCents: _parseCentsInput(resCtrl.text),
        donativosCongregacaoCents: _parseCentsInput(cCtrl.text),
        donativosEletronicosCents: _parseCentsInput(ceCtrl.text),
        fundosBetelCents: _parseCentsInput(fCtrl.text),
        jurosRendimentosCents: _parseCentsInput(jCtrl.text),
        despesasGeraisCents: _parseCentsInput(dCtrl.text),
        assembleiaEventosCents: _parseCentsInput(gCtrl.text),
        grandesDespesasPrevistasCents: _parseCentsInput(gpCtrl.text),
        transferenciaBetelTo62Cents: _parseCentsInput(to62Ctrl.text),
        remessaViaBetelCents: _parseCentsInput(remBetelCtrl.text),
        remessaViaBancoCents: _parseCentsInput(remBancoCtrl.text),
        depositosEspecieCents: _parseCentsInput(depCtrl.text),
        maiorDonativoEspecieCents: _parseCentsInput(bigDonCtrl.text),
        saldoExtratoBancarioCents: _parseCentsInput(extCtrl.text),
        saldoExtratoBetelCents: _parseCentsInput(extBetelCtrl.text),
        saldoS26Cents: _parseCentsInput(s26Ctrl.text),
        saldoContaS26Cents: _parseCentsInput(s26ContaCtrl.text),
        saldoOutraContaS26Cents: _parseCentsInput(s26OutraCtrl.text),
        saldoS30Cents: _parseCentsInput(s30Ctrl.text),
        diferencaDonativosS26Cents: _parseCentsInput(diffCtrl.text),
        to62EnviadoNoPrazo: to62Sent,
        extratoRubricadoSecretario: secInitialed,
        s24ZeroConfirmed: s24Zero,
        notas: notesCtrl.text.trim(),
      ),
    );
    _snack('Dados do mês salvos! Saldo Limite recalculado automaticamente.');
  }

  @override
  Widget build(BuildContext context) {
    final stateAsync = ref.watch(congregationAccountsStateProvider);
    final state =
        stateAsync.value ??
        CongregationAccountsState(
          currentMonths: CongregationAccountsState.defaultCurrentMonths(),
          reminders: CongregationAccountsState.defaultReminders(),
        );
    final activeMonths =
        CongregationAccountsState.officialCurrentArchiveMonths();
    final otherMonths = state.otherMonths;
    final allSelectable = {...activeMonths, ...otherMonths};
    final effectiveMonth =
        (_selectedMonth != null && allSelectable.contains(_selectedMonth))
        ? _selectedMonth!
        : activeMonths.first;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Icon(
                Icons.account_balance_outlined,
                color: AppTheme.primaryBlue,
              ),
              const Text(
                'Contas da Congregação (S-27b)',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              if (_busy)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              const SizedBox(width: 4),
              FilledButton.tonalIcon(
                icon: const Icon(Icons.description_outlined, size: 17),
                label: const Text('Modelos'),
                onPressed: _busy
                    ? null
                    : () => _openTemplatesDialog(state, effectiveMonth),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.palette_outlined, size: 17),
                label: const Text('Timbres'),
                onPressed: _busy
                    ? null
                    : () => _openTemplatesDialog(
                        state,
                        effectiveMonth,
                        initialTabIndex: 1,
                      ),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.receipt_long_outlined, size: 17),
                label: const Text('Recibo S-24'),
                onPressed: _busy
                    ? null
                    : () => _openS24ReceiptsDialog(state, effectiveMonth),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.draw_outlined, size: 17),
                label: const Text('Assinaturas'),
                onPressed: () => showSavedSignaturesManagerDialog(
                  context,
                  db: ref.read(databaseProvider),
                ),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.edit_document, size: 17),
                label: const Text('Assinar PDF'),
                onPressed: _busy ? null : _signStandalonePdf,
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.playlist_add_check_rounded, size: 17),
                label: const Text('Importar Lote'),
                onPressed: _busy ? null : _batchImportPdfs,
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.drive_file_rename_outline, size: 17),
                label: const Text('Padronizar nomes'),
                onPressed: _busy
                    ? null
                    : () async {
                        final n = await _repo.standardizeAllFileNames();
                        _snack('$n arquivo(s) renomeado(s) no padrão S-27b.');
                      },
              ),
              FilledButton.icon(
                icon: const Icon(Icons.folder_zip_outlined, size: 18),
                label: const Text('Exportar ZIP'),
                onPressed: _busy ? null : () => _exportZipDialog(state),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: SegmentedButton<int>(
            segments: const [
              ButtonSegment(
                value: 0,
                icon: Icon(Icons.folder_open_outlined, size: 16),
                label: Text('Arquivo Corrente'),
              ),
              ButtonSegment(
                value: 1,
                icon: Icon(Icons.calendar_month_outlined, size: 16),
                label: Text('Demais Meses'),
              ),
              ButtonSegment(
                value: 2,
                icon: Icon(Icons.verified_user_outlined, size: 16),
                label: Text('Permanentes'),
              ),
              ButtonSegment(
                value: 3,
                icon: Icon(Icons.archive_outlined, size: 16),
                label: Text('Arquivo 7a'),
              ),
              ButtonSegment(
                value: 4,
                icon: Icon(Icons.calculate_outlined, size: 16),
                label: Text('Auditorias & Ferramentas'),
              ),
            ],
            selected: {_section},
            onSelectionChanged: (s) => setState(() => _section = s.first),
          ),
        ),
        const Divider(height: 10),
        Expanded(
          child: switch (_section) {
            0 => _buildCurrentMonthSection(
              state,
              activeMonths.contains(effectiveMonth)
                  ? effectiveMonth
                  : activeMonths.first,
              monthsList: activeMonths,
              isOfficialCurrentArchive: true,
            ),
            1 => _buildOtherMonthsSection(state, otherMonths, effectiveMonth),
            2 => _buildPermanentSection(state),
            3 => _buildArchive7ySection(state),
            _ => _buildToolsAndAuditSection(state),
          },
        ),
      ],
    );
  }

  Widget _buildOtherMonthsSection(
    CongregationAccountsState state,
    List<String> otherMonths,
    String selectedMonth,
  ) {
    if (otherMonths.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  const Text(
                    'Nenhum outro mês fora do Arquivo Corrente ainda.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Abrir mês antigo'),
                    onPressed: () => _addMonthDialog(state),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    final activeOther = otherMonths.contains(selectedMonth)
        ? selectedMonth
        : otherMonths.first;
    return _buildCurrentMonthSection(
      state,
      activeOther,
      monthsList: otherMonths,
      isOfficialCurrentArchive: false,
    );
  }

  Widget _buildCurrentMonthSection(
    CongregationAccountsState state,
    String monthKey, {
    required List<String> monthsList,
    required bool isOfficialCurrentArchive,
  }) {
    final comp = state.evaluateMonthCompleteness(monthKey);
    final isQEnd = CongregationAccountsState.isQuarterEndMonth(monthKey);
    final isArchived = state.isMonthArchived(monthKey);
    final quarter = CongregationAccountsState.quarterForMonth(monthKey);
    final docs = state.docsForMonth(monthKey);
    final ledger = state.monthlyLedgers[monthKey];
    final hasSignedStatement = docs.any(
      (d) => d.slotKey == 'extratos_bancarios' && d.signed,
    );
    final alerts =
        ledger?.alerts(
          approvedSaldoLimiteCents: state.effectiveSaldoLimiteCents,
          hasSignedBankStatement: hasSignedStatement,
        ) ??
        const [];

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              Icon(
                isOfficialCurrentArchive
                    ? Icons.rule_folder_outlined
                    : Icons.history_outlined,
                size: 16,
                color: Colors.grey,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  isOfficialCurrentArchive
                      ? 'Arquivo Corrente (S-27b): último trimestre encerrado (3 meses) + meses em andamento.'
                      : 'Demais Meses: histórico fora do Arquivo Corrente (o gráfico 12m e o Saldo Limite usam todos os 12 meses).',
                  style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                ),
              ),
              if (!isOfficialCurrentArchive)
                TextButton.icon(
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('Abrir mês'),
                  onPressed: () => _addMonthDialog(state),
                ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final mk in monthsList) ...[
                Builder(
                  builder: (_) {
                    final mc = state.evaluateMonthCompleteness(mk);
                    final arch = state.isMonthArchived(mk);
                    final q3 = CongregationAccountsState.isQuarterEndMonth(mk);
                    final unsignedStmt = state.hasUnsignedBankStatementForMonth(
                      mk,
                    );
                    return ChoiceChip(
                      avatar: unsignedStmt
                          ? const Tooltip(
                              message: 'Extrato Bancário sem rubrica do Secretário (§ 5)',
                              child: Icon(
                                Icons.draw_outlined,
                                size: 14,
                                color: Colors.amber,
                              ),
                            )
                          : null,
                      label: Text(
                        '${mc.label} (${mc.filledRequired}/${mc.totalRequired})'
                        '${q3 ? ' ★' : ''}'
                        '${arch ? ' · Arq' : ''}',
                      ),
                      selected: mk == monthKey,
                      onSelected: (_) => setState(() => _selectedMonth = mk),
                    );
                  },
                ),
                const SizedBox(width: 6),
              ],
              if (isOfficialCurrentArchive)
                ActionChip(
                  avatar: const Icon(Icons.calendar_month_outlined, size: 16),
                  label: const Text('Demais Meses'),
                  onPressed: () => setState(() => _section = 1),
                )
              else
                ActionChip(
                  avatar: const Icon(Icons.archive_outlined, size: 16),
                  label: const Text('Arquivo 7a'),
                  onPressed: () => setState(() => _section = 3),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Banner de completude do mês
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(
                      comp.isComplete
                          ? Icons.check_circle
                          : Icons.pending_actions_outlined,
                      color: comp.isComplete ? Colors.green : Colors.amber,
                    ),
                    Text(
                      comp.isComplete
                          ? '${comp.label} — Completo! Nada falta (${comp.filledRequired}/${comp.totalRequired})'
                          : '${comp.label} — ${comp.filledRequired}/${comp.totalRequired} obrigatórios (${comp.missingRequiredSlots.length} pendente(s))',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (isArchived)
                      const Chip(
                        avatar: Icon(Icons.archive, size: 14),
                        label: Text(
                          'Arquivado (7 anos)',
                          style: TextStyle(fontSize: 11),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    if (isQEnd)
                      const Chip(
                        avatar: Icon(Icons.fact_check, size: 14),
                        label: Text(
                          '3º mês — Verificação S-25b',
                          style: TextStyle(fontSize: 11),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    TextButton.icon(
                      icon: const Icon(Icons.fact_check_outlined, size: 16),
                      label: const Text('Pronto p/ Auditoria'),
                      onPressed: () =>
                          _openAuditReadinessDialog(state, quarter),
                    ),
                    if (!isArchived)
                      TextButton.icon(
                        icon: const Icon(Icons.archive_outlined, size: 16),
                        label: const Text('Arquivar (mantém visível)'),
                        onPressed: () async {
                          final n = await _repo.archiveMonthTo7Years(monthKey);
                          _snack(
                            'Mês ${comp.label} marcado como Arquivado ($n doc(s)) — continua visível aqui e no Arquivo de 7 anos!',
                          );
                        },
                      )
                    else
                      TextButton.icon(
                        icon: const Icon(Icons.unarchive_outlined, size: 16),
                        label: const Text('Desarquivar'),
                        onPressed: () async {
                          await _repo.restoreMonthFromArchive(monthKey);
                          _snack('${comp.label} desarquivado.');
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: comp.ratio,
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(4),
                  color: comp.isComplete ? Colors.green : AppTheme.primaryBlue,
                ),
                const SizedBox(height: 6),
                Text(
                  'Trimestre: ${quarter.label}'
                  '${isQEnd ? ' · Mês de encerramento trimestral — anexe a Verificação das Contas (S-25b) abaixo!' : ''}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Resumo financeiro estruturado do mês (alimenta Saldo Limite automático!)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.analytics_outlined,
                      size: 19,
                      color: AppTheme.primaryBlue,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Dados Financeiros — ${comp.label} (S-27b)',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (ledger != null && ledger.hasAnyValue)
                      IconButton(
                        tooltip: 'Copiar Anúncio Mensal (§ 45)',
                        icon: const Icon(Icons.campaign_outlined, size: 18),
                        onPressed: () {
                          final msg =
                              CongregationAccountsState.buildMonthlyAnnouncementText(
                                monthKey: monthKey,
                                totalReceiptsCents:
                                    ledger.totalRecebimentosCents,
                                totalExpensesCents: ledger.totalDespesasCents,
                                worldWorkCents:
                                    ledger.donativosObraMundialCents,
                                endingBalanceCents:
                                    ledger.saldoExtratoBancarioCents,
                              );
                          Clipboard.setData(ClipboardData(text: msg));
                          _snack('Anúncio Mensal (§ 45) copiado!');
                        },
                      ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.balance_outlined, size: 16),
                      label: Text(
                        ledger?.reconciliation != null
                            ? 'Editar Confronto'
                            : 'Confronto',
                      ),
                      onPressed: () =>
                          _openReconciliationDialog(state, monthKey),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: Text(
                        ledger == null || !ledger.hasAnyValue
                            ? 'Informar valores'
                            : 'Editar',
                      ),
                      onPressed: () =>
                          _editMonthlyLedgerDialog(state, monthKey),
                    ),
                  ],
                ),
                if (ledger != null && ledger.hasAnyValue) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(
                        'Obra Mundial (caixas): ${CongregationAccountsState.formatBrl(ledger.donativosObraMundialCents)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (ledger.resolucaoMensalCents > 0)
                        Text(
                          'Resolução: ${CongregationAccountsState.formatBrl(ledger.resolucaoMensalCents)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      Text(
                        'Receb.: ${CongregationAccountsState.formatBrl(ledger.totalRecebimentosCents)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      Text(
                        'Desp. reg.: ${CongregationAccountsState.formatBrl(ledger.despesasRegularesCents)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      Text(
                        'TO-62: ${CongregationAccountsState.formatBrl(ledger.transferenciaBetelTo62Cents)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      if (ledger.remessaViaBetelCents > 0)
                        Text(
                          'Via Betel: ${CongregationAccountsState.formatBrl(ledger.remessaViaBetelCents)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      if (ledger.remessaViaBancoCents > 0)
                        Text(
                          'Via Banco: ${CongregationAccountsState.formatBrl(ledger.remessaViaBancoCents)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      Text(
                        'Extrato: ${CongregationAccountsState.formatBrl(ledger.saldoExtratoBancarioCents)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (ledger.saldoExtratoBetelCents > 0)
                        Text(
                          'Betel: ${CongregationAccountsState.formatBrl(ledger.saldoExtratoBetelCents)}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      if (ledger.saldoContaS26Cents > 0)
                        Text(
                          'S-26 Conta: ${CongregationAccountsState.formatBrl(ledger.saldoContaS26Cents)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      if (ledger.saldoOutraContaS26Cents > 0)
                        Text(
                          'S-26 Outra: ${CongregationAccountsState.formatBrl(ledger.saldoOutraContaS26Cents)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      if (ledger.saldoContaS26Cents == 0 &&
                          ledger.saldoS26Cents > 0 &&
                          ledger.saldoS26Cents !=
                              ledger.saldoExtratoBancarioCents)
                        Text(
                          'S-26: ${CongregationAccountsState.formatBrl(ledger.saldoS26Cents)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      if (ledger.saldoS30Cents > 0 &&
                          ledger.saldoS30Cents != ledger.saldoS26Cents)
                        Text(
                          'S-30: ${CongregationAccountsState.formatBrl(ledger.saldoS30Cents)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                    ],
                  ),
                  for (final a in alerts)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '⚠ $a',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.amber,
                        ),
                      ),
                    ),
                ] else
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      'Opcional: registre os totais do PDF (O, C, CE, D, G, GP, TO-62, Extrato, S-26, S-30) para cálculo automático do Saldo Limite e alertas.',
                      style: TextStyle(fontSize: 11.5, color: Colors.grey),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Alerta pós-auditoria de destruição das cópias S-24 (§ 55)
        if (state.isS24DestructionPendingForQuarter(quarter))
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amber.withValues(alpha: 0.6)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  color: Colors.amber,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Auditoria de ${quarter.label} concluída/S-25b anexado — lembre-se de destruir com segurança as cópias S-24 e confirmar no registro de auditoria (§ 55).',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),

        // Slots oficiais (destaca S-25b no 3º mês do trimestre!)
        for (final spec in CongregationAccountsState.monthlySlots)
          if (!spec.onlyLastMonthOfQuarter || isQEnd)
            _buildSlotCard(
              scope: AccountFolderScope.currentMonth,
              periodKey: monthKey,
              spec: spec,
              docs: docs.where((d) => d.slotKey == spec.key).toList(),
              highlight: spec.onlyLastMonthOfQuarter && isQEnd,
              state: state,
            ),
      ],
    );
  }

  Widget _buildPermanentSection(CongregationAccountsState state) {
    final comp = state.evaluatePermanentCompleteness();
    final docs = state.docsForPermanent();
    final warnings = state.governanceWarnings;

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Pasta de Aprovações Permanentes (§ 51) — ${comp.filledRequired}/${comp.totalRequired} obrigatórios',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: comp.ratio,
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(4),
                  color: comp.isComplete ? Colors.green : AppTheme.primaryBlue,
                ),
                for (final w in warnings) ...[
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        size: 16,
                        color: Colors.amber,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(w, style: const TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        for (final spec in CongregationAccountsState.permanentSlots)
          _buildSlotCard(
            scope: AccountFolderScope.permanent,
            periodKey: 'permanent',
            spec: spec,
            docs: docs.where((d) => d.slotKey == spec.key).toList(),
            state: state,
          ),
      ],
    );
  }

  Widget _buildArchive7ySection(CongregationAccountsState state) {
    final older = state.olderMonths;
    final years = state.archivedServiceYears;
    final archived = state.docsForArchive();

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Meses mais antigos que 12 meses e Arquivo Legal (7 anos — § 52 / Ap. F § 2)',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Abrir mês antigo'),
                  onPressed: () => _addMonthDialog(state),
                ),
              ],
            ),
          ),
        ),
        if (older.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text(
            'Meses anteriores aos últimos 12 meses:',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final mk in older)
                ActionChip(
                  avatar: const Icon(Icons.folder_outlined, size: 16),
                  label: Text(
                    '${CongregationAccountsState.monthLabel(mk)} (${state.docsForMonth(mk).length} arq.)',
                  ),
                  onPressed: () {
                    setState(() {
                      _selectedMonth = mk;
                      _section = 1;
                    });
                  },
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        if (years.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Nenhum mês marcado como arquivado ainda.\nMeses arquivados continuam visíveis no Arquivo Corrente e aparecem aqui organizados por Ano de Serviço.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey),
            ),
          )
        else
          for (final year in years) ...[
            Builder(
              builder: (_) {
                final age = CongregationAccountsState.serviceYearAgeYears(year);
                final past7 = CongregationAccountsState.isServiceYearPast7Years(
                  year,
                );
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        year.replaceAll('_', ' '),
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          past7
                              ? Icons.history_toggle_off
                              : Icons.shield_outlined,
                          size: 14,
                          color: past7 ? Colors.amber : Colors.green,
                        ),
                        label: Text(
                          past7
                              ? '$age anos — elegível p/ revisão manual (§ 52)'
                              : 'Retenção: ${7 - age} ano(s) restante(s) (§ 52)',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            ..._buildArchivedYearGroups(
              archived
                  .where(
                    (d) =>
                        CongregationAccountsState.serviceYearForMonth(
                          d.normalizedMonthKey,
                        ).replaceAll(' ', '_') ==
                        year,
                  )
                  .toList(),
            ),
          ],
      ],
    );
  }

  List<Widget> _buildArchivedYearGroups(List<CongregationAccountDoc> docs) {
    final byPeriod = <String, List<CongregationAccountDoc>>{};
    for (final d in docs) {
      byPeriod.putIfAbsent(d.normalizedMonthKey, () => []).add(d);
    }
    final keys = byPeriod.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final pk in keys)
        Card(
          child: ExpansionTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(CongregationAccountsState.monthLabel(pk)),
            subtitle: Text(
              '${byPeriod[pk]!.length} documento(s) · Retenção 7 anos (§ 52)',
            ),
            trailing: TextButton(
              onPressed: () async {
                await _repo.restoreMonthFromArchive(pk);
                _snack(
                  '${CongregationAccountsState.monthLabel(pk)} desarquivado.',
                );
              },
              child: const Text('Desarquivar'),
            ),
            children: [for (final doc in byPeriod[pk]!) _buildDocTile(doc)],
          ),
        ),
    ];
  }

  Widget _buildSlotCard({
    required AccountFolderScope scope,
    required String periodKey,
    required AccountSlotSpec spec,
    required List<CongregationAccountDoc> docs,
    bool highlight = false,
    CongregationAccountsState? state,
  }) {
    final hasAny = docs.isNotEmpty;
    final showBetelSubBadges =
        state != null &&
        spec.key == 'correspondencia_betel' &&
        scope == AccountFolderScope.currentMonth &&
        periodKey.length == 7;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: highlight
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: AppTheme.primaryBlue, width: 1.4),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  hasAny
                      ? Icons.check_circle_rounded
                      : (spec.required
                            ? Icons.radio_button_unchecked
                            : Icons.info_outline),
                  size: 20,
                  color: hasAny
                      ? Colors.green
                      : (spec.required ? Colors.amber : Colors.grey),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${spec.title}  ·  ${spec.sectionRef}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        spec.description,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.grey,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!spec.required)
                  const Padding(
                    padding: EdgeInsets.only(right: 6),
                    child: Chip(
                      label: Text('Opcional', style: TextStyle(fontSize: 10)),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (scope == AccountFolderScope.permanent && state != null)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.add_circle_outline, size: 16),
                        label: const Text('Criar PDF'),
                        onPressed: _busy
                            ? null
                            : () => _openTemplatesDialog(
                                state,
                                state.last12Months.first,
                                initialTemplateId: _defaultTemplateIdForSlot(
                                  spec.key,
                                ),
                              ),
                      ),
                    if (!spec.storeInMonthRoot)
                      OutlinedButton.icon(
                        icon: const Icon(
                          Icons.drive_folder_upload_outlined,
                          size: 17,
                        ),
                        label: const Text('Pasta'),
                        onPressed: _busy
                            ? null
                            : () => _importFolderToSlot(
                                scope: scope,
                                periodKey: periodKey,
                                slot: spec,
                              ),
                      ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.upload_file_outlined, size: 17),
                      label: const Text('Anexar'),
                      onPressed: _busy
                          ? null
                          : () => _importToSlot(
                              scope: scope,
                              periodKey: periodKey,
                              slot: spec,
                            ),
                    ),
                  ],
                ),
              ],
            ),
            if (showBetelSubBadges) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  _miniStatusChip(
                    label: 'Extrato de Betel',
                    ok: state.hasBetelStatementForMonth(periodKey),
                  ),
                  _miniStatusChip(
                    label: 'Carta ATV',
                    ok: state.hasThankYouLetterForMonth(periodKey),
                  ),
                ],
              ),
            ],
            if (docs.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Divider(height: 1),
              for (final doc in docs) _buildDocTile(doc),
            ],
          ],
        ),
      ),
    );
  }

  Widget _miniStatusChip({required String label, required bool ok}) => Chip(
    visualDensity: VisualDensity.compact,
    avatar: Icon(
      ok ? Icons.check_circle : Icons.radio_button_unchecked,
      size: 14,
      color: ok ? Colors.green : Colors.amber,
    ),
    label: Text(label, style: const TextStyle(fontSize: 11)),
  );

  /// Diálogo com **prévia visual por página** para aplicar a rubrica moderna de Secretário
  /// em TODAS as páginas de um Extrato Bancário (auto-posicionamento na área mais limpa).
  Future<void> _rubricateBankStatementAllPages(
    CongregationAccountDoc doc,
  ) async {
    final savedSigs = await SavedSignaturesStore.loadAll(
      ref.read(databaseProvider),
    );
    final state = await _repo.loadState();
    if (!mounted) return;

    setState(() => _busy = true);
    List<RasterizedPdfPage> pages;
    Uint8List cleanBytes;
    try {
      final currentBytes = await _repo.loadDocumentBytes(
        doc.id,
        fetchRemoteIfMissing: true,
        syncService: _syncService,
      );
      if (currentBytes == null || currentBytes.isEmpty) {
        final detail = _repo.lastLoadError?.trim();
        _snack(
          detail != null && detail.isNotEmpty
              ? 'Arquivo "${doc.fileName}" indisponível: $detail'
              : 'Arquivo "${doc.fileName}" indisponível localmente nem no E2EE.',
          error: true,
          action: SnackBarAction(
            label: 'Reanexar',
            onPressed: () => _reattachDocBytes(doc),
          ),
        );
        return;
      }
      await _repo.preserveOriginalBytesIfMissing(doc.id, currentBytes);
      cleanBytes = await _repo.loadOriginalBytes(doc.id) ?? currentBytes;
      pages = await PdfAnnotationService.rasterizePdf(cleanBytes, dpi: 150);
    } catch (e, st) {
      AppLogger.warning('Falha ao preparar extrato p/ rubrica', e, st);
      _snack('Erro ao abrir extrato: $e', error: true);
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted || pages.isEmpty) return;

    final autoSpots = <RubricaPlacement>[];
    for (final p in pages) {
      autoSpots.add(await PdfAnnotationService.chooseBestPlacementForPage(p));
    }
    if (!mounted) return;

    SavedSignature? selectedSig =
        savedSigs.where((s) => s.isInitials).firstOrNull ??
        (savedSigs.isNotEmpty ? savedSigs.first : null);
    RubricaPlacement placementMode = RubricaPlacement.auto;
    final dateCtrl = TextEditingController(
      text: doc.normalizedMonthKey.length == 7
          ? CongregationBankReconciliation.lastDayOfMonthBr(
              doc.normalizedMonthKey,
            )
          : CongregationBankReconciliation.lastDayOfMonthBr(
              CongregationAccountsState.defaultCurrentMonths().first,
            ),
    );
    final roleCtrl = TextEditingController(text: 'Secretário');
    final statusCtrl = TextEditingController(text: 'Rubricado');
    int previewIdx = 0;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final effPlacement = placementMode == RubricaPlacement.auto
              ? autoSpots[previewIdx]
              : placementMode;
          final rect = PdfAnnotationService.normalizedRectForPlacement(
            effPlacement,
          );
          final previewPage = pages[previewIdx];
          final signerLabel = state.autoSecretaryName.isNotEmpty
              ? state.autoSecretaryName
              : 'Secretário';

          return AlertDialog(
            title: Text('Rubricar Extrato (${pages.length} pág.)'),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (savedSigs.isNotEmpty)
                      DropdownButtonFormField<SavedSignature?>(
                        initialValue: selectedSig,
                        decoration: const InputDecoration(
                          labelText: 'Assinatura / Rubrica salva',
                          isDense: true,
                        ),
                        items: [
                          for (final s in savedSigs)
                            DropdownMenuItem(
                              value: s,
                              child: Text(
                                '${s.name}${s.isInitials ? ' (rubrica)' : ''}',
                              ),
                            ),
                          const DropdownMenuItem(
                            value: null,
                            child: Text('Usar nome em fonte cursiva'),
                          ),
                        ],
                        onChanged: (v) => setD(() => selectedSig = v),
                      )
                    else
                      Text(
                        'Nenhuma assinatura desenhada salva — será usado "$signerLabel" em cursiva (cadastre sua rubrica em "Assinaturas").',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.grey,
                        ),
                      ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: roleCtrl,
                            onChanged: (_) => setD(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Cargo na barra',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: statusCtrl,
                            onChanged: (_) => setD(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Selo / Status',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: dateCtrl,
                            onChanged: (_) => setD(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Data',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<RubricaPlacement>(
                      initialValue: placementMode,
                      decoration: const InputDecoration(
                        labelText: 'Posição em cada página',
                        isDense: true,
                      ),
                      items: [
                        for (final p in RubricaPlacement.values)
                          DropdownMenuItem(value: p, child: Text(p.label)),
                      ],
                      onChanged: (v) {
                        if (v != null) setD(() => placementMode = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Prévia página ${previewIdx + 1}/${pages.length} · ${effPlacement.label}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (pages.length > 1)
                          Row(
                            children: [
                              IconButton(
                                icon: const Icon(Icons.chevron_left, size: 18),
                                onPressed: previewIdx > 0
                                    ? () => setD(() => previewIdx--)
                                    : null,
                              ),
                              IconButton(
                                icon: const Icon(Icons.chevron_right, size: 18),
                                onPressed: previewIdx < pages.length - 1
                                    ? () => setD(() => previewIdx++)
                                    : null,
                              ),
                            ],
                          ),
                      ],
                    ),
                    Center(
                      child: AspectRatio(
                        aspectRatio: previewPage.aspectRatio
                            .clamp(0.5, 2.0)
                            .toDouble(),
                        child: Container(
                          constraints: const BoxConstraints(maxHeight: 280),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            border: Border.all(color: Colors.grey.shade400),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: LayoutBuilder(
                            builder: (_, box) {
                              final sigBytes = selectedSig?.decodeBytes();
                              return Stack(
                                children: [
                                  Positioned.fill(
                                    child: Image.memory(
                                      previewPage.pngBytes,
                                      fit: BoxFit.fill,
                                    ),
                                  ),
                                  Positioned(
                                    left: rect.x * box.maxWidth,
                                    top: rect.y * box.maxHeight,
                                    width: rect.w * box.maxWidth,
                                    height: rect.h * box.maxHeight,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(
                                          alpha: 0.94,
                                        ),
                                        borderRadius: BorderRadius.circular(3),
                                        border: Border.all(
                                          color: const Color(0xFF2563EB),
                                          width: 1.2,
                                        ),
                                      ),
                                      padding: const EdgeInsets.all(2),
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          if (sigBytes != null &&
                                              sigBytes.isNotEmpty)
                                            Expanded(
                                              child: Image.memory(
                                                sigBytes,
                                                fit: BoxFit.contain,
                                              ),
                                            )
                                          else
                                            Expanded(
                                              child: FittedBox(
                                                child: Text(
                                                  signerLabel,
                                                  style: const TextStyle(
                                                    color: Color(0xFF1E3A5F),
                                                    fontStyle: FontStyle.italic,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          Container(
                                            height: 0.8,
                                            color: const Color(0xFF1E3A5F),
                                          ),
                                          FittedBox(
                                            child: Text(
                                              '${roleCtrl.text.toUpperCase()} • ${statusCtrl.text.toUpperCase()}',
                                              style: const TextStyle(
                                                fontSize: 6.5,
                                                fontWeight: FontWeight.bold,
                                                color: Color(0xFF1E3A5F),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.verified_outlined, size: 17),
                label: Text('Rubricar ${pages.length} pág.'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      final result = await PdfAnnotationService.stampSecretaryRubricaWithReport(
        pages: pages,
        signaturePngBytes: selectedSig?.decodeBytes(),
        signerName: state.autoSecretaryName,
        roleLabel: roleCtrl.text.trim(),
        statusLabel: statusCtrl.text.trim(),
        dateBr: dateCtrl.text.trim(),
        placement: placementMode,
      );
      var finalPdfBytes = result.pdfBytes;
      final existingCutoffs = StatementCutoffLine.listFromMeta(doc.sourceMeta);
      if (existingCutoffs.isNotEmpty) {
        final rubPages = await PdfAnnotationService.rasterizePdf(
          finalPdfBytes,
          dpi: 150,
        );
        if (rubPages.isNotEmpty) {
          finalPdfBytes =
              await StatementCutoffService.applyStatementCutoffsToPdf(
                pages: rubPages,
                lines: existingCutoffs,
                dimOpacity:
                    (doc.sourceMeta?['statementDimOpacity'] as num?)
                        ?.toDouble() ??
                    StatementCutoffService.defaultDimOpacity,
                dimOutsidePages:
                    doc.sourceMeta?['statementDimOutsidePages'] != false,
              );
        }
      }
      await _repo.replaceDocumentBytes(
        docId: doc.id,
        newBytes: finalPdfBytes,
        newFileName: doc.fileName,
        signed: true,
      );
      _triggerSyncAfterDocMutation();
      _snack(
        'Extrato rubricado em todas as ${pages.length} página(s) (marcado como rubricado pelo Secretário e enviado p/ sync E2EE).',
        action: SnackBarAction(
          label: 'Visualizar',
          onPressed: () => showUniversalAttachmentViewer(
            context,
            filePath: doc.fileName,
            title: doc.fileName,
            fileType: 'pdf',
            bytes: result.pdfBytes,
          ),
        ),
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao rubricar extrato bancário', e, st);
      _snack('Erro ao rubricar extrato: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editStatementCutoff(CongregationAccountDoc doc) async {
    setState(() => _busy = true);
    Uint8List? baseBytes;
    bool hasOriginal = false;
    List<RasterizedPdfPage> pages = const [];
    List<int> suggestedPages = const [];
    try {
      final orig = await _repo.loadOriginalBytes(doc.id);
      if (orig != null && orig.isNotEmpty) {
        baseBytes = orig;
        hasOriginal = true;
      } else {
        baseBytes = await _repo.loadDocumentBytes(
          doc.id,
          fetchRemoteIfMissing: true,
          syncService: _syncService,
        );
      }
      if (baseBytes == null || baseBytes.isEmpty) {
        final detail = _repo.lastLoadError?.trim();
        _snack(
          detail != null && detail.isNotEmpty
              ? 'Extrato indisponível: $detail'
              : 'Extrato "${doc.fileName}" indisponível.',
          error: true,
        );
        return;
      }
      pages = await PdfAnnotationService.rasterizePdf(baseBytes);
      if (pages.isEmpty) {
        _snack(
          'Não foi possível renderizar as páginas do extrato.',
          error: true,
        );
        return;
      }
      try {
        String? preText;
        if (kIsWeb && WebPdfRasterizer.isSupported) {
          final t = await WebPdfRasterizer.extractText(baseBytes)
              .timeout(const Duration(seconds: 10), onTimeout: () => '');
          if (t.trim().isNotEmpty) preText = t;
        }
        suggestedPages = StatementCutoffService.detectTorreDeVigiaPages(
          pdfBytes: baseBytes,
          preExtractedText: preText,
        );
      } catch (e, st) {
        AppLogger.debug(
          'Sugestão automática Torre de Vigia indisponível: $e',
          st,
        );
      }
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao abrir editor de corte mensal do extrato',
        e,
        st,
      );
      _snack('Erro ao abrir extrato: $e', error: true);
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;

    final monthLabel = doc.normalizedMonthKey.length == 7
        ? CongregationAccountsState.monthLabel(doc.normalizedMonthKey)
        : doc.periodKey;
    final existingLines = StatementCutoffLine.listFromMeta(doc.sourceMeta);
    final initialOpacity =
        (doc.sourceMeta?['statementDimOpacity'] as num?)?.toDouble() ??
        StatementCutoffService.defaultDimOpacity;
    final initialDimOutside =
        doc.sourceMeta?['statementDimOutsidePages'] as bool? ?? true;

    final result = await showStatementCutoffDialog(
      context,
      documentTitle: doc.fileName,
      monthLabel: monthLabel,
      pages: pages,
      initialLines: existingLines,
      initialDimOpacity: initialOpacity,
      initialDimOutsidePages: initialDimOutside,
      suggestedClosingPages: suggestedPages,
      hasOriginalBackup: hasOriginal,
    );
    if (result == null || !mounted) return;

    setState(() => _busy = true);
    try {
      if (result.restoreOriginal) {
        final ok = await _repo.restoreOriginalDocumentBytes(doc.id);
        if (ok) {
          final cleanMeta =
              Map<String, dynamic>.from(doc.sourceMeta ?? const {})
                ..remove('statementCutoffs')
                ..remove('statementDimOpacity')
                ..remove('statementDimOutsidePages');
          final restoredBytes = await _repo.loadDocumentBytes(doc.id);
          if (restoredBytes != null && restoredBytes.isNotEmpty) {
            await _repo.replaceDocumentBytes(
              docId: doc.id,
              newBytes: restoredBytes,
              newFileName: doc.fileName,
              sourceMeta: cleanMeta,
            );
          }
          _triggerSyncAfterDocMutation();
          _snack('Extrato restaurado para a versão original limpa!');
        } else {
          _snack('Cópia original não encontrada.', error: true);
        }
        return;
      }

      await _repo.preserveOriginalBytesIfMissing(doc.id, baseBytes);
      final origSha = StatementReconciliationEngine.computeSha256(baseBytes);
      final enrichedLines = [
        for (final l in result.lines) l.copyWith(originalSha256: origSha),
      ];
      final stampedBytes =
          await StatementCutoffService.applyStatementCutoffsToPdf(
            pages: pages,
            lines: enrichedLines,
            dimOpacity: result.dimOpacity,
            dimOutsidePages: result.dimOutsidePages,
          );
      final updatedMeta = Map<String, dynamic>.from(doc.sourceMeta ?? const {})
        ..['statementCutoffs'] = [for (final l in enrichedLines) l.toJson()]
        ..['statementDimOpacity'] = result.dimOpacity
        ..['statementDimOutsidePages'] = result.dimOutsidePages
        ..['originalSha256'] = origSha;
      await _repo.replaceDocumentBytes(
        docId: doc.id,
        newBytes: stampedBytes,
        newFileName: doc.fileName,
        sourceMeta: updatedMeta,
      );
      _triggerSyncAfterDocMutation();
      _snack(
        'Traço vermelho aplicado em "${doc.fileName}" (${result.lines.length} corte(s)) e enviado p/ sync E2EE.',
        action: SnackBarAction(
          label: 'Visualizar',
          onPressed: () => showUniversalAttachmentViewer(
            context,
            filePath: doc.fileName,
            title: doc.fileName,
            fileType: 'pdf',
            bytes: stampedBytes,
          ),
        ),
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao aplicar corte mensal no extrato', e, st);
      _snack('Erro ao aplicar traço vermelho: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openAuditReadinessDialog(
    CongregationAccountsState state,
    ({String key, String label, List<String> months}) quarter,
  ) async {
    final checks = state.evaluateQuarterAuditReadiness(quarter);
    final allOk = checks.every((c) => c.ok);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(
              allOk ? Icons.verified : Icons.fact_check_outlined,
              color: allOk ? Colors.green : AppTheme.primaryBlue,
            ),
            const SizedBox(width: 8),
            Expanded(child: Text('Pronto para Auditoria — ${quarter.label}')),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in checks)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      item.ok
                          ? Icons.check_circle
                          : Icons.warning_amber_rounded,
                      color: item.ok ? Colors.green : Colors.amber,
                      size: 20,
                    ),
                    title: Text(
                      item.label,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      item.detail,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  Widget _buildDocTile(CongregationAccountDoc doc) {
    final kb = (doc.sizeBytes / 1024).toStringAsFixed(0);
    final origNote =
        doc.originalFileName.isNotEmpty && doc.originalFileName != doc.fileName
        ? ' · orig.: ${doc.originalFileName}'
        : '';
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Icon(
        doc.isPdf
            ? Icons.picture_as_pdf_outlined
            : (doc.isImage
                  ? Icons.image_outlined
                  : Icons.insert_drive_file_outlined),
        color: doc.isPdf ? Colors.redAccent : AppTheme.primaryBlue,
      ),
      title: Row(
        children: [
          Flexible(child: Text(doc.fileName, overflow: TextOverflow.ellipsis)),
          if (doc.signed) ...[
            const SizedBox(width: 6),
            const Icon(Icons.verified, size: 15, color: Colors.green),
          ],
        ],
      ),
      subtitle: Text(
        '$kb KB$origNote${doc.notes.isNotEmpty ? ' · ${doc.notes}' : ''}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Wrap(
        spacing: 2,
        children: [
          IconButton(
            tooltip: 'Visualizar',
            icon: const Icon(Icons.visibility_outlined, size: 18),
            onPressed: () => _openAndViewDoc(doc),
          ),
          IconButton(
            tooltip: 'Baixar',
            icon: const Icon(Icons.download_outlined, size: 18),
            onPressed: () => _downloadDoc(doc),
          ),
          if (doc.slotKey == 's26' &&
              doc.isPdf &&
              doc.fileName.toLowerCase().contains('confronto'))
            IconButton(
              tooltip: 'Restaurar S-26 original (sem Confronto)',
              icon: const Icon(Icons.restore_page_outlined, size: 18),
              onPressed: () async {
                final ok = await _repo.restoreOriginalDocumentBytes(doc.id);
                if (ok) {
                  _snack('S-26 restaurado para a versão original limpa!');
                } else {
                  _snack(
                    'Cópia original não encontrada (este PDF já foi importado com Confronto).',
                    error: true,
                  );
                }
              },
            ),
          if (doc.isPdf)
            IconButton(
              tooltip: 'Ler valores do PDF',
              icon: const Icon(Icons.auto_fix_high_outlined, size: 18),
              onPressed: () => _extractPdfIntoMonth(doc),
            ),
          if (doc.slotKey == 'extratos_bancarios' && doc.isPdf)
            IconButton(
              tooltip: 'Demarcar corte do mês (traço vermelho)',
              icon: const Icon(
                Icons.horizontal_rule_rounded,
                size: 19,
                color: Color(StatementCutoffService.lineColorArgb),
              ),
              onPressed: _busy ? null : () => _editStatementCutoff(doc),
            ),
          if (doc.slotKey == 'extratos_bancarios' && doc.isPdf)
            IconButton(
              tooltip: 'Rubricar todas as páginas (Secretário)',
              icon: const Icon(
                Icons.verified_outlined,
                size: 18,
                color: AppTheme.primaryBlue,
              ),
              onPressed: () => _rubricateBankStatementAllPages(doc),
            ),
          if (doc.slotKey == 'extratos_bancarios' && doc.isPdf && doc.signed)
            IconButton(
              tooltip: 'Restaurar extrato original (sem rubrica)',
              icon: const Icon(Icons.restore_page_outlined, size: 18),
              onPressed: () async {
                final ok = await _repo.restoreOriginalDocumentBytes(doc.id);
                if (ok) {
                  _snack('Extrato restaurado para a versão original limpa!');
                } else {
                  _snack(
                    'Cópia original não encontrada (este PDF já foi importado rubricado).',
                    error: true,
                  );
                }
              },
            ),
          if (doc.isPdf || doc.isImage)
            IconButton(
              tooltip: 'Girar 90° (horário)',
              icon: const Icon(Icons.rotate_right_rounded, size: 18),
              onPressed: _busy ? null : () => _rotateDoc90(doc),
            ),
          if (doc.isPdf || doc.isImage)
            IconButton(
              tooltip: 'Assinar / Rubricar PDF',
              icon: const Icon(Icons.draw_outlined, size: 18),
              onPressed: () => _signDoc(doc),
            ),
          if (doc.sourceMeta?['kind'] == 'template' ||
              (doc.scope == AccountFolderScope.permanent && doc.isPdf))
            IconButton(
              tooltip: 'Atualizar / Trocar Modelo ou Timbre',
              icon: const Icon(Icons.tune_outlined, size: 18),
              onPressed: _busy
                  ? null
                  : () async {
                      final st = await _repo.loadState();
                      if (!mounted) return;
                      await _openTemplatesDialog(
                        st,
                        doc.normalizedMonthKey.length == 7
                            ? doc.normalizedMonthKey
                            : st.last12Months.first,
                        existingDocToReplace: doc,
                      );
                    },
            ),
          IconButton(
            tooltip: 'Reanexar / substituir arquivo',
            icon: const Icon(Icons.upload_file_outlined, size: 18),
            onPressed: _busy ? null : () => _reattachDocBytes(doc),
          ),
          IconButton(
            tooltip: 'Renomear arquivo',
            icon: const Icon(Icons.drive_file_rename_outline, size: 18),
            onPressed: _busy ? null : () => _renameDoc(doc),
          ),
          IconButton(
            tooltip: 'Observação',
            icon: const Icon(Icons.note_alt_outlined, size: 18),
            onPressed: () => _editDocNote(doc),
          ),
          IconButton(
            tooltip: 'Remover',
            icon: const Icon(
              Icons.delete_outline,
              size: 18,
              color: Colors.redAccent,
            ),
            onPressed: () async {
              if (doc.slotKey == 's24_donativos') {
                final st = await _repo.loadState();
                final lockMsg = S27bDomainValidators.checkS24DeletionLock(
                  monthKey: doc.normalizedMonthKey,
                  state: st,
                );
                if (lockMsg != null) {
                  _snack(lockMsg, error: true);
                  return;
                }
              }
              if (!mounted) return;
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Remover documento?'),
                  content: Text(
                    'Confirme a remoção de "${doc.fileName}". Para documentos errados de meses não auditados, prefira reanexar corrigindo o registro.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancelar'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Remover'),
                    ),
                  ],
                ),
              );
              if (ok == true) {
                await _repo.deleteDocument(doc.id);
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildToolsAndAuditSection(CongregationAccountsState state) {
    final band = state.autoSaldoLimiteBand;
    final effLimit = state.effectiveSaldoLimiteCents;
    final effCongName = state.congregationName.isNotEmpty
        ? state.congregationName
        : widget.workspace.congregation.name;
    final effCongNumber = state.congregationNumber.isNotEmpty
        ? state.congregationNumber
        : (widget.workspace.congregation.number != 0
              ? widget.workspace.congregation.number.toString()
              : '');
    final effSecretary = state.autoSecretaryName;
    final effAccountsServant = state.autoAccountsServantName;
    final effResolution = state.autoMonthlyResolutionCents;
    final effLargeExpenses = state.autoLargeExpensesCents;
    final now = DateTime.now();
    final currentQuarter = CongregationAccountsState.quarterForMonth(
      '${now.year}-${now.month.toString().padLeft(2, '0')}',
    );
    final resText = CongregationAccountsState.buildMonthlyResolutionText(
      congregationName: effCongName,
      monthlyAmountCents: effResolution,
      serviceYear: now.month >= 9 ? now.year + 1 : now.year,
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        CongregationAccounts12mChart(state: state),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.calculate_outlined,
                      color: AppTheme.primaryBlue,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Calculadora de Saldo Limite (§ 8) & Governança',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Configurar / Ajustar'),
                      onPressed: () => _editGovernanceDialog(state),
                    ),
                  ],
                ),
                if (effCongName.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Congregação: $effCongName'
                    '${effCongNumber.isNotEmpty && !effCongName.contains(effCongNumber) ? ' ($effCongNumber)' : ''}'
                    '${state.congregationName.isEmpty ? ' (auto)' : ''}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  band.computedFromLedgers
                      ? 'Cálculo AUTOMÁTICO com ${band.monthsCountUsed} mês(es) lançados (sem GP) — soma: ${CongregationAccountsState.formatBrl(band.expenses12mCents)}.'
                      : 'Cálculo manual (importe PDFs S-26/S-30 ou informe os valores mensais para automatizar).',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 4),
                Text(
                  'Média mensal [C] = ${CongregationAccountsState.formatBrl(band.monthlyAverageCents)}  •  '
                  'Faixa oficial (2× a 3×): ${CongregationAccountsState.formatBrl(band.min2xCents)} a ${CongregationAccountsState.formatBrl(band.max3xCents)}',
                ),
                if (band.suggestedSaldoLimiteCents > 0) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF16A34A).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: const Color(0xFF16A34A).withValues(alpha: 0.45),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Sugestão recomendada (${band.suggestedMultiplier.toStringAsFixed(2).replaceAll('.', ',')}×): '
                              '${CongregationAccountsState.formatBrl(band.suggestedSaldoLimiteCents)}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (state.manualSaldoLimiteOverrideCents !=
                                band.suggestedSaldoLimiteCents)
                              FilledButton.tonalIcon(
                                icon: const Icon(Icons.check, size: 15),
                                label: const Text('Usar sugestão'),
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: () async {
                                  await _repo.saveState(
                                    state.copyWith(
                                      manualSaldoLimiteOverrideCents:
                                          band.suggestedSaldoLimiteCents,
                                      approvedSaldoLimiteCents:
                                          band.suggestedSaldoLimiteCents,
                                    ),
                                  );
                                  _snack(
                                    'Saldo limite definido para ${CongregationAccountsState.formatBrl(band.suggestedSaldoLimiteCents)}!',
                                  );
                                },
                              ),
                          ],
                        ),
                        if (band.suggestionReason.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            band.suggestionReason,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ],
                        Builder(
                          builder: (_) {
                            final latest = state.latestLedgerWithValues;
                            final curBal =
                                latest?.saldoExtratoBancarioCents != 0 &&
                                    latest?.saldoExtratoBancarioCents != null
                                ? latest!.saldoExtratoBancarioCents
                                : (latest?.saldoS26Cents ??
                                      latest?.saldoS30Cents ??
                                      0);
                            final status = band.balanceStatusLabel(curBal);
                            if (status.isEmpty) return const SizedBox.shrink();
                            return Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(
                                'Saldo atual (${CongregationAccountsState.formatBrl(curBal)}): $status',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
                if (band.computedFromLedgers &&
                    band.monthsCountUsed > 0 &&
                    band.monthsCountUsed < 12) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryBlue.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Projeção anualizada (${band.monthsCountUsed}/12 meses disponíveis): '
                      '${CongregationAccountsState.formatBrl(band.projectedAnnualized12mCents)}/ano  •  '
                      'Média proj.: ${CongregationAccountsState.formatBrl(band.projectedMonthlyAverageCents)}  •  '
                      'Faixa proj. (2×–3×): ${CongregationAccountsState.formatBrl(band.projectedMin2xCents)} a ${CongregationAccountsState.formatBrl(band.projectedMax3xCents)}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  'Saldo limite efetivo: ${CongregationAccountsState.formatBrl(effLimit)}'
                  '${state.manualSaldoLimiteOverrideCents != null ? ' (ajuste manual ativo)' : ''}  •  '
                  'Grandes despesas previstas (§ 10): ${CongregationAccountsState.formatBrl(effLargeExpenses)}'
                  '${state.isLargeExpensesAutoInferred ? ' (auto)' : ''}',
                  style: const TextStyle(fontSize: 12.5, color: Colors.grey),
                ),
                Text(
                  'Resolução Obra Mundial: ${CongregationAccountsState.formatBrl(effResolution)}'
                  '${state.isMonthlyResolutionAutoInferred ? ' (auto do último mês)' : ''}',
                  style: const TextStyle(fontSize: 12.5, color: Colors.grey),
                ),
                const SizedBox(height: 4),
                Text(
                  'Coordenador: ${state.coordinatorName.isEmpty ? '—' : state.coordinatorName}  ·  '
                  'Secretário: ${effSecretary.isEmpty ? '—' : '$effSecretary${state.secretaryName.isEmpty ? ' (auto)' : ''}'}  ·  '
                  'Servo de Contas: ${effAccountsServant.isEmpty ? '—' : '$effAccountsServant${state.accountsServantName.isEmpty ? ' (auto)' : ''}'}',
                  style: const TextStyle(fontSize: 12),
                ),
                Text(
                  'Aprovados p/ pagamento (2–5): ${state.approvedPayers.isEmpty ? '—' : state.approvedPayers.join(', ')}',
                  style: const TextStyle(fontSize: 12),
                ),
                for (final w in state.governanceWarnings)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '⚠ $w',
                      style: const TextStyle(fontSize: 12, color: Colors.amber),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Estúdio de Modelos Oficiais com Timbre & Assinaturas (Cartas & Atas)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Estúdio de Modelos Oficiais, Timbre & Assinaturas (${CongregationOfficialTemplates.resolveAllTemplates(state).length} modelos)',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                SelectableText(resText, style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.style_outlined, size: 16),
                      label: const Text('Editar / Criar Modelos & Timbre'),
                      onPressed: () =>
                          _openTemplatesDialog(state, state.last12Months.first),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('Copiar Resolução'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: resText));
                        _snack('Resolução oficial copiada!');
                      },
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.campaign_outlined, size: 16),
                      label: const Text('Copiar Anúncio Auditoria (§ 54)'),
                      onPressed: () {
                        final msg =
                            CongregationAccountsState.buildAuditAnnouncementText(
                              periodLabel: currentQuarter.label,
                            );
                        Clipboard.setData(ClipboardData(text: msg));
                        _snack('Anúncio de auditoria copiado!');
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Controle de Auditoria Trimestral (S-25b / §§ 53–55)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'Auditorias Trimestrais (S-25b / §§ 53–55)',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.fact_check_outlined, size: 16),
                      label: const Text('Pronto p/ Auditoria'),
                      onPressed: () =>
                          _openAuditReadinessDialog(state, currentQuarter),
                    ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.add_task_outlined, size: 16),
                      label: const Text('Registrar Auditoria'),
                      onPressed: () => _editAuditDialog(state, currentQuarter),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (state.audits.isEmpty)
                  const Text(
                    'Nenhuma auditoria registrada ainda. Use o botão acima para validar a segregação de funções (§ 53) e lembrar de destruir cópias S-24 pós-auditoria (§ 55).',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  )
                else
                  for (final a in state.audits)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${a.label} · Auditor: ${a.auditorName.isEmpty ? '—' : a.auditorName} '
                            '· ${a.s24CopiesDestroyed ? 'Cópias S-24 destruídas ✓' : 'S-24 pendente (§ 55)'}',
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                          for (final w in a.segregationWarnings)
                            Text(
                              '⚠ $w',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Colors.amber,
                              ),
                            ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Lembretes & Prazos Mensais
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Checklist & Lembretes Mensais',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Alerta especial: donativo em espécie acima de R\$ 30.000,00 deve ser comunicado imediatamente a Betel (Ap. C § 5).',
                  style: TextStyle(fontSize: 11.5, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FilledButton.tonalIcon(
                      icon: const Icon(
                        Icons.notifications_active_outlined,
                        size: 16,
                      ),
                      label: const Text('Agendar lembretes no app'),
                      onPressed: () async {
                        final count =
                            await CongregationAccountsReminders.scheduleUpcomingLocalReminders(
                              LocalReminderService(
                                db: ref.read(databaseProvider),
                              ),
                            );
                        _snack(
                          '$count lembrete(s) oficial(is) agendado(s) (TO-62 dia 6, depósito dia 25 e S-25b).',
                        );
                      },
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.event_outlined, size: 16),
                      label: const Text('Exportar calendário (.ics)'),
                      onPressed: () async {
                        final ics =
                            CongregationAccountsReminders.buildIcsCalendar(
                              congregationName:
                                  state.congregationName.isNotEmpty
                                  ? state.congregationName
                                  : widget.workspace.congregation.name,
                            );
                        await BinaryFileSaver.saveBytes(
                          fileName: 'contas_congregacao_lembretes.ics',
                          bytes: Uint8List.fromList(utf8.encode(ics)),
                          mimeType: 'text/calendar',
                        );
                        _snack('Arquivo .ics exportado para sua Agenda!');
                      },
                    ),
                  ],
                ),
                for (final r in state.reminders)
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: r.done,
                    onChanged: (v) async {
                      final updated = state.reminders
                          .map((x) => x.id == r.id ? x.copyWith(done: v) : x)
                          .toList();
                      await _repo.saveState(state.copyWith(reminders: updated));
                    },
                    title: Text(r.title, style: const TextStyle(fontSize: 13)),
                    subtitle: Text(
                      '${r.dueLabel} · ${r.sectionRef}',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Dados Oficiais ATV & ATCJ
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Dados Bancários Oficiais — ATV & ATCJ (Apêndice D)',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                for (final info
                    in CongregationAccountsState.officialBankDetails)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${info.entity} — ${info.bank}'),
                    subtitle: Text(
                      '${info.purpose} · CNPJ ${info.cnpj} · Ag ${info.branch} · CC ${info.account}',
                    ),
                    trailing: IconButton(
                      tooltip: 'Copiar dados',
                      icon: const Icon(Icons.copy, size: 17),
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(text: info.toCopyText()),
                        );
                        _snack('Dados de ${info.bank} copiados!');
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Símbolos S-26
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Símbolos Oficiais da Folha S-26 (§ 33.3)',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final sym in CongregationAccountsState.s26Symbols)
                      Chip(
                        label: Text(
                          '${sym.code}: ${sym.meaning}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        visualDensity: VisualDensity.compact,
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

  Future<void> _editGovernanceDialog(CongregationAccountsState state) async {
    final band = state.autoSaldoLimiteBand;

    final congCtrl = TextEditingController(
      text: state.congregationName.isNotEmpty
          ? state.congregationName
          : widget.workspace.congregation.name,
    );
    final numCtrl = TextEditingController(
      text: state.congregationNumber.isNotEmpty
          ? state.congregationNumber
          : (widget.workspace.congregation.number != 0
                ? widget.workspace.congregation.number.toString()
                : ''),
    );
    final coordCtrl = TextEditingController(text: state.coordinatorName);
    final secCtrl = TextEditingController(text: state.autoSecretaryName);
    final srvCtrl = TextEditingController(text: state.autoAccountsServantName);
    final payersCtrl = TextEditingController(
      text: state.approvedPayers.join(', '),
    );
    final expCtrl = TextEditingController(
      text: _formatCentsInput(state.autoExpenses12mCents),
    );
    final adjCtrl = TextEditingController(
      text: _formatCentsInput(state.expectedAdjustmentsCents),
    );
    final overrideCtrl = TextEditingController(
      text: state.manualSaldoLimiteOverrideCents != null
          ? _formatCentsInput(state.manualSaldoLimiteOverrideCents!)
          : '',
    );
    final bigCtrl = TextEditingController(
      text: _formatCentsInput(state.autoLargeExpensesCents),
    );
    final resCtrl = TextEditingController(
      text: _formatCentsInput(state.autoMonthlyResolutionCents),
    );
    final coordLimCtrl = TextEditingController(
      text: _formatCentsInput(state.coordinatorLimitCents),
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Configurar Governança & Saldo Limite'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Campos pré-preenchidos automaticamente com todos os dados já disponíveis no app (Congregação, S-26/S-30 importados e Auditorias). Revise e clique em Salvar.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ),
                if (band.suggestedSaldoLimiteCents > 0)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF16A34A).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Sugestão (${band.suggestedMultiplier.toStringAsFixed(2).replaceAll('.', ',')}×): '
                          '${CongregationAccountsState.formatBrl(band.suggestedSaldoLimiteCents)} '
                          '(faixa ${CongregationAccountsState.formatBrl(band.min2xCents)} – ${CongregationAccountsState.formatBrl(band.max3xCents)})',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.auto_fix_high, size: 15),
                          label: const Text('Aplicar sugestão'),
                          onPressed: () {
                            overrideCtrl.text = _formatCentsInput(
                              band.suggestedSaldoLimiteCents,
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                TextField(
                  controller: congCtrl,
                  decoration: const InputDecoration(labelText: 'Congregação'),
                ),
                TextField(
                  controller: numCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Número da Congregação',
                  ),
                ),
                TextField(
                  controller: coordCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Coordenador do Corpo de Anciãos',
                  ),
                ),
                TextField(
                  controller: secCtrl,
                  decoration: const InputDecoration(labelText: 'Secretário'),
                ),
                TextField(
                  controller: srvCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Servo de Contas',
                  ),
                ),
                TextField(
                  controller: payersCtrl,
                  decoration: const InputDecoration(
                    labelText:
                        'Aprovados p/ pagamento (2–5, separados por vírgula)',
                  ),
                ),
                const SizedBox(height: 8),
                _moneyField(
                  expCtrl,
                  '[A] Despesas 12m (usado só se não houver meses lançados)',
                ),
                _moneyField(
                  adjCtrl,
                  '[B] Ajustes previstos p/ próximo ano',
                  allowNegative: true,
                ),
                _moneyField(
                  overrideCtrl,
                  'Ajuste manual final do Saldo Limite',
                  helperText:
                      'Deixe vazio para usar o cálculo automático (2×).',
                ),
                _moneyField(bigCtrl, 'Grandes despesas previstas (§ 10)'),
                _moneyField(
                  resCtrl,
                  'Donativo mensal resolvido — Obra Mundial',
                ),
                _moneyField(coordLimCtrl, 'Limite do Coordenador (§ 20.3)'),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final overrideRaw = overrideCtrl.text.trim();
    final parsedOverride = overrideRaw.isEmpty
        ? null
        : _parseCentsInput(overrideRaw);
    await _repo.saveState(
      state.copyWith(
        congregationName: congCtrl.text.trim(),
        congregationNumber: numCtrl.text.trim(),
        coordinatorName: coordCtrl.text.trim(),
        secretaryName: secCtrl.text.trim(),
        accountsServantName: srvCtrl.text.trim(),
        approvedPayers: payersCtrl.text
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList(),
        expenses12mCents: _parseCentsInput(expCtrl.text),
        expectedAdjustmentsCents: _parseCentsInput(adjCtrl.text),
        manualSaldoLimiteOverrideCents: parsedOverride,
        clearManualSaldoLimiteOverride: parsedOverride == null,
        expectedLargeExpensesCents: _parseCentsInput(bigCtrl.text),
        monthlyWorldWorkResolutionCents: _parseCentsInput(resCtrl.text),
        coordinatorLimitCents: _parseCentsInput(coordLimCtrl.text),
      ),
    );
    _snack('Configurações de governança salvas!');
  }

  Future<void> _editAuditDialog(
    CongregationAccountsState state,
    ({String key, String label, List<String> months}) quarter,
  ) async {
    final existingPrev = state.audits.isNotEmpty
        ? state.audits.first.auditorName
        : '';
    final audCtrl = TextEditingController();
    bool destroyed = false;
    bool announced = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('Auditoria Trimestral — ${quarter.label}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: audCtrl,
                decoration: const InputDecoration(
                  labelText: 'Irmão auditor (§ 53)',
                ),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: announced,
                onChanged: (v) => setD(() => announced = v ?? false),
                title: const Text('Anúncio feito à congregação (§ 54)'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: destroyed,
                onChanged: (v) => setD(() => destroyed = v ?? false),
                title: const Text(
                  'Cópias S-24 destruídas pós-auditoria (§ 55)',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final audit = CongregationQuarterAudit(
      quarterKey: '${quarter.key}_${_uuid.v4().substring(0, 4)}',
      label: quarter.label,
      auditorName: audCtrl.text.trim(),
      previousAuditorName: existingPrev,
      secretaryName: state.secretaryName,
      accountsServantName: state.accountsServantName,
      completedAt: DateTime.now().toUtc(),
      announcedToCongregation: announced,
      s24CopiesDestroyed: destroyed,
    );
    await _repo.saveState(state.copyWith(audits: [audit, ...state.audits]));
    _snack('Auditoria registrada!');
  }
}
