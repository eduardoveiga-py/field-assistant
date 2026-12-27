import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/app_theme.dart';
import '../../../finance/finance_attachment_store.dart';
import '../../../finance/finance_category_catalog.dart';
import '../../../finance/finance_models.dart';
import '../../../finance/finance_repository.dart';
import '../../../finance/finance_statement_importer.dart';
import 'finance_visual_helpers.dart';

/// Modal interativo de importação de extratos (Mercado Pago CSV/XLSX/PDF, OFX, bancos BR ou texto colado),
/// com pré-visualização, deduplicação automática, categorização editável e conciliação de saldo.
Future<int?> showFinanceStatementImportDialog({
  required BuildContext context,
  required FinanceRepository repo,
  required FinanceLedger ledger,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _FinanceStatementImportDialog(repo: repo, ledger: ledger),
  );
}

class _FinanceStatementImportDialog extends StatefulWidget {
  final FinanceRepository repo;
  final FinanceLedger ledger;

  const _FinanceStatementImportDialog({
    required this.repo,
    required this.ledger,
  });

  @override
  State<_FinanceStatementImportDialog> createState() =>
      _FinanceStatementImportDialogState();
}

class _FinanceStatementImportDialogState
    extends State<_FinanceStatementImportDialog> {
  late FinanceLedger _ledger;
  final TextEditingController _pasteCtrl = TextEditingController();
  bool _showPasteBox = false;
  bool _busy = false;
  StatementImportSummary? _summary;
  List<StatementImportRow> _rows = const [];
  String? _selectedAccountId;
  String _balanceReconcileMode = 'keep'; // 'keep' | 'set_ending' | 'net_delta'
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _ledger = widget.ledger;
    final mpAcc = _ledger.accounts.where((a) {
      final low = '${a.name} ${a.institution}'.toLowerCase();
      return low.contains('mercado pago') || low.contains('mercadopago');
    }).firstOrNull;
    _selectedAccountId = mpAcc?.id ?? _ledger.accounts.firstOrNull?.id;
  }

  @override
  void dispose() {
    _pasteCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickStatementFile() async {
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['csv', 'xlsx', 'ofx', 'qfx', 'pdf', 'txt'],
      );
      if (picked.isEmpty) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final file = picked.first;
      final bytes = await FinanceAttachmentStore.readPickedFileBytes(file);
      if (bytes == null || bytes.isEmpty) {
        setState(() {
          _busy = false;
          _errorMsg =
              'Não foi possível ler os bytes do arquivo "${file.name}".';
        });
        return;
      }
      final parsed = FinanceStatementImporter.parseBytes(
        bytes: bytes,
        fileName: file.name,
        existingLedger: _ledger,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _summary = parsed;
        _rows = parsed.rows;
        if (parsed.detectedEndingBalanceCents != null) {
          _balanceReconcileMode = 'set_ending';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMsg = 'Erro ao processar arquivo: $e';
      });
    }
  }

  void _parsePastedText() {
    final parsed = FinanceStatementImporter.parseText(
      rawText: _pasteCtrl.text,
      fileName: 'extrato_mercado_pago_colado.txt',
      existingLedger: _ledger,
    );
    setState(() {
      _summary = parsed;
      _rows = parsed.rows;
      if (parsed.detectedEndingBalanceCents != null) {
        _balanceReconcileMode = 'set_ending';
      }
    });
  }

  Future<void> _confirmImport() async {
    if (_busy || _selectedAccountId == null || _selectedAccountId!.isEmpty) {
      return;
    }
    setState(() => _busy = true);
    try {
      final endingBal = _balanceReconcileMode == 'set_ending'
          ? _summary?.detectedEndingBalanceCents
          : null;
      final applyDelta = _balanceReconcileMode == 'net_delta';
      final selectedCount = _rows
          .where((r) => r.selected && !r.isDuplicate)
          .length;

      await widget.repo.importStatementRows(
        rows: _rows,
        accountId: _selectedAccountId!,
        importSource: _summary?.detectedFormat ?? 'statement',
        reconcileEndingBalanceCents: endingBal,
        applyNetDeltaToAccount: applyDelta,
      );
      if (mounted) Navigator.pop(context, selectedCount);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMsg = 'Falha ao salvar importação: $e';
      });
    }
  }

  Future<void> _quickCreateMercadoPagoAccount() async {
    const newAcc = FinanceAccount(
      id: 'acc_mercado_pago_auto',
      name: 'Mercado Pago',
      institution: 'Mercado Pago',
      type: FinanceAccountType.checking,
      colorHex: '#009EE3',
      brandId: 'mercado_pago',
    );
    final updated = await widget.repo.upsertAccount(newAcc);
    if (!mounted) return;
    setState(() {
      _ledger = updated;
      _selectedAccountId = newAcc.id;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Conta "Mercado Pago" criada e selecionada!'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mpBrand = FinanceCategoryCatalog.knownBrands.first;
    final cats = _ledger.effectiveCategories;
    final catNames = cats.map((c) => c.name).toList();
    final selectedToImport = _rows
        .where((r) => r.selected && !r.isDuplicate)
        .toList();

    return AlertDialog(
      title: Row(
        children: [
          FinanceBrandAvatar(brand: mpBrand, size: 34),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Importar Extrato (Mercado Pago & Bancos)',
              style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 680,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (MediaQuery.sizeOf(context).height * 0.66).clamp(
              220.0,
              540.0,
            ),
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              const Text(
                'Suporta relatórios do Mercado Pago (.csv, .xlsx, .pdf texto ou copiado/colado) e extratos OFX/QFX/CSV bancários com deduplicação e auto-categorização.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    key: const Key('btn_pick_statement_file'),
                    onPressed: _busy ? null : _pickStatementFile,
                    icon: const Icon(Icons.upload_file_outlined, size: 18),
                    label: const Text(
                      'Escolher Arquivo (.csv / .xlsx / .ofx / .pdf)',
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const Key('btn_toggle_paste_statement'),
                    onPressed: () =>
                        setState(() => _showPasteBox = !_showPasteBox),
                    icon: const Icon(Icons.paste_rounded, size: 17),
                    label: Text(
                      _showPasteBox
                          ? 'Ocultar texto'
                          : 'Colar texto do extrato',
                    ),
                  ),
                  if (_ledger.accounts.isEmpty ||
                      !_ledger.accounts.any(
                        (a) => a.name.toLowerCase().contains('mercado pago'),
                      ))
                    TextButton.icon(
                      onPressed: _quickCreateMercadoPagoAccount,
                      icon: const Icon(Icons.add_circle_outline, size: 17),
                      label: const Text('+ Criar Conta Mercado Pago'),
                    ),
                ],
              ),
              if (_showPasteBox) ...[
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('field_paste_statement_text'),
                        controller: _pasteCtrl,
                        maxLines: 3,
                        style: const TextStyle(fontSize: 11.5),
                        decoration: const InputDecoration(
                          labelText: 'Cole aqui linhas CSV, OFX ou texto do extrato Mercado Pago',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      key: const Key('btn_analyze_pasted_statement'),
                      onPressed: _parsePastedText,
                      child: const Text('Analisar'),
                    ),
                  ],
                ),
              ],
              if (_errorMsg != null) ...[
                const SizedBox(height: 8),
                Text(
                  _errorMsg!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ],
              if (_summary != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryBlue.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppTheme.primaryBlue.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              _summary!.sourceLabel,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                          if (_summary!.detectedStartDateIso != null)
                            Text(
                              '${FinanceFormatters.formatShortDate(_summary!.detectedStartDateIso!)} → ${FinanceFormatters.formatShortDate(_summary!.detectedEndDateIso ?? _summary!.detectedStartDateIso!)}',
                              style: const TextStyle(fontSize: 11),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Novas selecionadas: ${selectedToImport.length}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Duplicadas ignoradas: ${_summary!.duplicateCount}',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          Text(
                            'Entradas: ${FinanceFormatters.brl(_summary!.totalInflowCents)}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF0D9488),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Saídas: ${FinanceFormatters.brl(_summary!.totalOutflowCents)}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFFBE123C),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (_summary!.detectedEndingBalanceCents != null)
                            Text(
                              'Saldo no extrato: ${FinanceFormatters.brl(_summary!.detectedEndingBalanceCents!)}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppTheme.primaryBlue,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                        ],
                      ),
                      if (_summary!.recurringSuggestions.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Padrões recorrentes detectados: ${_summary!.recurringSuggestions.map((e) => '${e.description} (${e.occurrences}x)').join(', ')}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ],
                      for (final w in _summary!.warnings) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Obs.: $w',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.amber.shade900,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String?>(
                        initialValue: _selectedAccountId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Conta de Destino',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          for (final acc in _ledger.accounts)
                            DropdownMenuItem(
                              value: acc.id,
                              child: Text(
                                '${acc.name}${acc.institution.isNotEmpty ? ' (${acc.institution})' : ''}',
                              ),
                            ),
                        ],
                        onChanged: (v) =>
                            setState(() => _selectedAccountId = v),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _balanceReconcileMode,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Atualização de Saldo',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: 'keep',
                            child: Text('Manter saldo atual da conta'),
                          ),
                          if (_summary!.detectedEndingBalanceCents != null)
                            DropdownMenuItem(
                              value: 'set_ending',
                              child: Text(
                                'Conciliar para ${FinanceFormatters.brl(_summary!.detectedEndingBalanceCents!)}',
                              ),
                            ),
                          const DropdownMenuItem(
                            value: 'net_delta',
                            child: Text('Somar variação líquida das linhas'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setState(() => _balanceReconcileMode = v);
                          }
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
              const Divider(height: 1),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(
                    child: Text(
                      'Selecione um extrato ou cole o texto acima para analisar as movimentações.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5),
                    ),
                  ),
                )
              else
                for (var idx = 0; idx < _rows.length; idx++) ...[
                  Builder(
                    builder: (ctx) {
                      final r = _rows[idx];
                      final catMeta =
                          FinanceCategoryCatalog.resolveCategoryMeta(
                            r.suggestedCategory,
                            cats,
                          );
                      final effectiveValue = catNames.contains(catMeta.name)
                          ? catMeta.name
                          : (catNames.isNotEmpty
                                ? catNames.first
                                : r.suggestedCategory);
                      final isInc = r.type == FinanceTransactionType.income;
                      final amtColor = r.type == FinanceTransactionType.transfer
                          ? AppTheme.primaryBlue
                          : (isInc
                                ? const Color(0xFF0D9488)
                                : const Color(0xFFBE123C));

                      return Opacity(
                        opacity: r.isDuplicate ? 0.55 : 1.0,
                        child: ListTile(
                          dense: true,
                          leading: Checkbox(
                            value: r.selected && !r.isDuplicate,
                            onChanged: r.isDuplicate
                                ? null
                                : (v) {
                                    setState(() {
                                      final copy =
                                          List<StatementImportRow>.from(_rows);
                                      copy[idx] = r.copyWith(
                                        selected: v ?? true,
                                      );
                                      _rows = copy;
                                    });
                                  },
                          ),
                          title: Row(
                            children: [
                              FinanceCategoryAvatar(
                                category: catMeta,
                                size: 28,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  r.description,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12.5,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text(
                                '${isInc ? '+' : (r.type == FinanceTransactionType.expense ? '-' : '')} ${FinanceFormatters.brl(r.amountCents)}',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: amtColor,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                          subtitle: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${FinanceFormatters.formatShortDate(r.dateIso)}${r.paymentMethod.isNotEmpty ? ' · ${r.paymentMethod.toUpperCase()}' : ''}${r.isDuplicate ? ' · Já importado' : ''}',
                                  style: const TextStyle(fontSize: 11),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              DropdownButton<String>(
                                value: effectiveValue,
                                isDense: true,
                                underline: const SizedBox.shrink(),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.color,
                                ),
                                items: [
                                  for (final cName in catNames)
                                    DropdownMenuItem(
                                      value: cName,
                                      child: Text(cName),
                                    ),
                                ],
                                onChanged: r.isDuplicate
                                    ? null
                                    : (nextCat) {
                                        if (nextCat == null) return;
                                        setState(() {
                                          final copy =
                                              List<StatementImportRow>.from(
                                                _rows,
                                              );
                                          copy[idx] = r.copyWith(
                                            suggestedCategory: nextCat,
                                          );
                                          _rows = copy;
                                        });
                                      },
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  if (idx < _rows.length - 1) const Divider(height: 1),
                ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          key: const Key('btn_confirm_statement_import'),
          onPressed:
              (_busy || _selectedAccountId == null || selectedToImport.isEmpty)
              ? null
              : _confirmImport,
          icon: const Icon(Icons.check_circle_outline, size: 18),
          label: Text('Importar ${selectedToImport.length} lançamento(s)'),
        ),
      ],
    );
  }
}
