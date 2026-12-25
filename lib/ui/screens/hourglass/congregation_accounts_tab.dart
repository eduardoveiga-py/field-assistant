import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:uuid/uuid.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../finance/finance_attachment_store.dart';
import '../../../hourglass/congregation_accounts_models.dart';
import '../../../hourglass/congregation_accounts_repository.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../reports/binary_file_saver.dart';
import '../../providers.dart';
import '../../widgets/pdf_signature_dialog.dart';
import '../../widgets/universal_attachment_viewer.dart';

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
///
/// Focada em organizar pastas oficiais, importar documentos/PDFs, conferir completude
/// ("nada falta"), assinar/rubricar PDFs, acompanhar prazos/auditorias e exportar
/// pacote `.zip` pronto para verificação ou Superintendente de Circuito.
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

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? Colors.redAccent : null,
      ),
    );
  }

  CongregationAccountsRepository get _repo =>
      ref.read(congregationAccountsRepoProvider);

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
      final picked = await FilePicker.pickFiles();
      if (picked.isEmpty) return;
      setState(() => _busy = true);
      int added = 0;
      for (final file in picked) {
        final bytes = await FinanceAttachmentStore.readPickedFileBytes(file);
        if (bytes == null || bytes.isEmpty) {
          _snack(
            'Não foi possível ler os bytes de "${file.name}".',
            error: true,
          );
          continue;
        }
        if (kIsWeb &&
            bytes.length > CongregationAccountsRepository.webWarningSizeBytes) {
          _snack(
            'Aviso: "${file.name}" tem ${(bytes.length / (1024 * 1024)).toStringAsFixed(1)} MB (pode pesar no navegador).',
          );
        }
        await _repo.addDocument(
          scope: scope,
          periodKey: periodKey,
          slotKey: slot.key,
          fileName: file.name,
          mimeType: _mimeFromName(file.name),
          bytes: bytes,
        );
        added++;
      }
      if (added > 0) {
        _snack('$added documento(s) salvo(s) em "${slot.title}".');
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao importar documento de contas', e, st);
      _snack('Erro ao importar arquivo: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openAndViewDoc(CongregationAccountDoc doc) async {
    final bytes = await _repo.loadDocumentBytes(doc.id);
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      _snack(
        'Arquivo binário de "${doc.fileName}" não encontrado neste dispositivo.',
        error: true,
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
  }

  Future<void> _signDoc(CongregationAccountDoc doc) async {
    final bytes = await _repo.loadDocumentBytes(doc.id);
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      _snack('Arquivo não encontrado neste dispositivo.', error: true);
      return;
    }
    if (!doc.isPdf && !doc.isImage) {
      _snack(
        'Apenas PDFs e imagens (PNG/JPG) podem ser assinados diretamente.',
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
    _snack('Documento assinado e atualizado na pasta!');
  }

  Future<void> _signStandalonePdf() async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg'],
      );
      if (picked.isEmpty) return;
      final file = picked.first;
      final bytes = await FinanceAttachmentStore.readPickedFileBytes(file);
      if (bytes == null || bytes.isEmpty || !mounted) return;
      final lower = file.name.toLowerCase();
      final isImg = !lower.endsWith('.pdf');
      final signedBytes = await showPdfSignatureDialog(
        context,
        db: ref.read(databaseProvider),
        sourceBytes: bytes,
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
    int year = now.year;
    int month = now.month;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Adicionar mês ao Arquivo Corrente'),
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
                    8,
                    (i) => DropdownMenuItem(
                      value: now.year - 5 + i,
                      child: Text('${now.year - 5 + i}'),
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
              child: const Text('Adicionar'),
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
    final selectedMonths = Set<String>.from(state.currentMonths);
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
          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.folder_zip_outlined, color: AppTheme.primaryBlue),
                SizedBox(width: 8),
                Expanded(child: Text('Exportar ZIP (Verificação / Viajante)')),
              ],
            ),
            content: SizedBox(
              width: 500,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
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
                          'Atenção: há $missingCount item(ns) obrigatório(s) faltando na seleção atual. Eles serão listados claramente em 00_RELATORIO_COMPLETUDE.txt dentro do ZIP.',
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
                          'Tudo completo! Nenhum documento obrigatório faltando na seleção.',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    const Text(
                      'Meses do Arquivo Corrente:',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final mk in state.currentMonths)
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
                      title: const Text('Incluir Arquivo de 7 Anos (§ 52)'),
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
      );
      final stamp = DateTime.now();
      final fname =
          'contas_congregacao_${stamp.year}-${stamp.month.toString().padLeft(2, '0')}-${stamp.day.toString().padLeft(2, '0')}.zip';
      await BinaryFileSaver.saveBytes(
        fileName: fname,
        bytes: result.zipBytes,
        mimeType: 'application/zip',
      );
      final extra = result.missingMandatoryItems.isEmpty
          ? 'Completo!'
          : '${result.missingMandatoryItems.length} pendente(s) listado(s) no relatório.';
      _snack('ZIP gerado com ${result.includedFiles} arquivo(s). $extra');
    } catch (e, st) {
      AppLogger.warning('Falha ao exportar ZIP das contas', e, st);
      _snack('Erro ao gerar ZIP: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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

  Future<void> _generateResolutionPdfAndSign(
    CongregationAccountsState state,
  ) async {
    final now = DateTime.now();
    final serviceYear = now.month >= 9 ? now.year + 1 : now.year;
    final congName = state.congregationName.trim().isNotEmpty
        ? state.congregationName.trim()
        : widget.workspace.congregation.name.trim();
    final text = CongregationAccountsState.buildMonthlyResolutionText(
      congregationName: congName,
      monthlyAmountCents: state.monthlyWorldWorkResolutionCents,
      serviceYear: serviceYear,
    );
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(42),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              'RESOLUCAO DE DONATIVO MENSAL - OBRA MUNDIAL',
              style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              'Modelo oficial - Instrucoes para as Contas da Congregacao (S-27b-T Ba, Apendice F sec. 1)',
              style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
            ),
            pw.Divider(),
            pw.SizedBox(height: 22),
            pw.Text(
              text,
              style: const pw.TextStyle(fontSize: 12, lineSpacing: 5),
            ),
            pw.SizedBox(height: 48),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  children: [
                    pw.Container(width: 210, height: 1, color: PdfColors.black),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      'Coordenador do Corpo de Anciãos',
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                  ],
                ),
                pw.Column(
                  children: [
                    pw.Container(width: 210, height: 1, color: PdfColors.black),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      'Secretário',
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
    final bytes = await doc.save();
    if (!mounted) return;
    final signed = await showPdfSignatureDialog(
      context,
      db: ref.read(databaseProvider),
      sourceBytes: bytes,
      fileName: 'resolucao_obra_mundial_AS$serviceYear.pdf',
    );
    if (signed == null) return;
    await _repo.addDocument(
      scope: AccountFolderScope.permanent,
      periodKey: 'permanent',
      slotKey: 'resolucao_mensal',
      fileName: 'resolucao_obra_mundial_AS${serviceYear}_assinada.pdf',
      mimeType: 'application/pdf',
      bytes: signed,
      signed: true,
    );
    _snack('Resolução assinada salva em Aprovações Permanentes!');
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
    final effectiveMonth =
        (_selectedMonth != null && state.currentMonths.contains(_selectedMonth))
        ? _selectedMonth!
        : (state.currentMonths.isNotEmpty
              ? state.currentMonths.first
              : CongregationAccountsState.defaultCurrentMonths().first);

    return Column(
      children: [
        // Cabeçalho compacto com ações principais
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
              const SizedBox(width: 8),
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
              FilledButton.icon(
                icon: const Icon(Icons.folder_zip_outlined, size: 18),
                label: const Text('Exportar ZIP'),
                onPressed: _busy ? null : () => _exportZipDialog(state),
              ),
            ],
          ),
        ),
        // Navegação interna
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
                icon: Icon(Icons.verified_user_outlined, size: 16),
                label: Text('Permanentes'),
              ),
              ButtonSegment(
                value: 2,
                icon: Icon(Icons.archive_outlined, size: 16),
                label: Text('Arquivo (7 anos)'),
              ),
              ButtonSegment(
                value: 3,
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
            0 => _buildCurrentMonthSection(state, effectiveMonth),
            1 => _buildPermanentSection(state),
            2 => _buildArchive7ySection(state),
            _ => _buildToolsAndAuditSection(state),
          },
        ),
      ],
    );
  }

  Widget _buildCurrentMonthSection(
    CongregationAccountsState state,
    String monthKey,
  ) {
    final comp = state.evaluateMonthCompleteness(monthKey);
    final isQEnd = CongregationAccountsState.isQuarterEndMonth(monthKey);
    final quarter = CongregationAccountsState.quarterForMonth(monthKey);
    final docs = state.docsForMonth(monthKey);

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        // Seletor de meses (último trimestre + mês atual)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final mk in state.currentMonths) ...[
                Builder(
                  builder: (_) {
                    final mc = state.evaluateMonthCompleteness(mk);
                    return ChoiceChip(
                      label: Text(
                        '${mc.label} (${mc.filledRequired}/${mc.totalRequired})',
                      ),
                      selected: mk == monthKey,
                      onSelected: (_) => setState(() => _selectedMonth = mk),
                    );
                  },
                ),
                const SizedBox(width: 6),
              ],
              ActionChip(
                avatar: const Icon(Icons.add, size: 16),
                label: const Text('Mês'),
                onPressed: () => _addMonthDialog(state),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Banner de completude
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      comp.isComplete
                          ? Icons.check_circle
                          : Icons.pending_actions_outlined,
                      color: comp.isComplete ? Colors.green : Colors.amber,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        comp.isComplete
                            ? '${comp.label} — Completo! Nada falta (${comp.filledRequired}/${comp.totalRequired})'
                            : '${comp.label} — ${comp.filledRequired}/${comp.totalRequired} obrigatórios (${comp.missingRequiredSlots.length} pendente(s))',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.archive_outlined, size: 16),
                      label: const Text('Arquivar 7 anos'),
                      onPressed: () async {
                        final moved = await _repo.archiveMonthTo7Years(
                          monthKey,
                        );
                        _snack(
                          '$moved documento(s) de ${comp.label} arquivado(s) em ${CongregationAccountsState.serviceYearForMonth(monthKey)}.',
                        );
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
                  'Trimestre de auditoria: ${quarter.label}'
                  '${isQEnd ? ' · Mês de fechamento trimestral (S-25b obrigatório!)' : ''}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        for (final spec in CongregationAccountsState.monthlySlots)
          if (!spec.onlyLastMonthOfQuarter || isQEnd)
            _buildSlotCard(
              scope: AccountFolderScope.currentMonth,
              periodKey: monthKey,
              spec: spec,
              docs: docs.where((d) => d.slotKey == spec.key).toList(),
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
          ),
      ],
    );
  }

  Widget _buildArchive7ySection(CongregationAccountsState state) {
    final years = state.archivedServiceYears;
    final archived = state.docsForArchive();
    if (years.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Nenhum mês arquivado ainda.\nAo concluir a auditoria de um mês no Arquivo Corrente, clique em "Arquivar 7 anos" para preservá-lo por Ano de Serviço (§ 52 / Ap. F § 2).',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        for (final year in years) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              year.replaceAll('_', ' '),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
          ),
          ..._buildArchivedYearGroups(
            archived.where((d) => d.periodKey.startsWith(year)).toList(),
          ),
        ],
      ],
    );
  }

  List<Widget> _buildArchivedYearGroups(List<CongregationAccountDoc> docs) {
    final byPeriod = <String, List<CongregationAccountDoc>>{};
    for (final d in docs) {
      byPeriod.putIfAbsent(d.periodKey, () => []).add(d);
    }
    final keys = byPeriod.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final pk in keys)
        Card(
          child: ExpansionTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(
              CongregationAccountsState.monthLabel(pk.split('/').last),
            ),
            subtitle: Text(
              '${byPeriod[pk]!.length} documento(s) · Retenção 7 anos (§ 52)',
            ),
            trailing: TextButton(
              onPressed: () async {
                final n = await _repo.restoreMonthFromArchive(pk);
                _snack('$n documento(s) restaurado(s) ao Arquivo Corrente.');
              },
              child: const Text('Restaurar'),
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
  }) {
    final hasAny = docs.isNotEmpty;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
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

  Widget _buildDocTile(CongregationAccountDoc doc) {
    final kb = (doc.sizeBytes / 1024).toStringAsFixed(0);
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
        '$kb KB${doc.notes.isNotEmpty ? ' · ${doc.notes}' : ''}',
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
          if (doc.isPdf || doc.isImage)
            IconButton(
              tooltip: 'Assinar / Rubricar PDF',
              icon: const Icon(Icons.draw_outlined, size: 18),
              onPressed: () => _signDoc(doc),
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
            onPressed: () => _repo.deleteDocument(doc.id),
          ),
        ],
      ),
    );
  }

  Widget _buildToolsAndAuditSection(CongregationAccountsState state) {
    final band = CongregationAccountsState.computeSaldoLimiteBand(
      expenses12mCents: state.expenses12mCents,
      expectedAdjustmentsCents: state.expectedAdjustmentsCents,
    );
    final now = DateTime.now();
    final serviceYear = now.month >= 9 ? now.year + 1 : now.year;
    final currentQuarter = CongregationAccountsState.quarterForMonth(
      '${now.year}-${now.month.toString().padLeft(2, '0')}',
    );
    final resText = CongregationAccountsState.buildMonthlyResolutionText(
      congregationName: state.congregationName.isNotEmpty
          ? state.congregationName
          : widget.workspace.congregation.name,
      monthlyAmountCents: state.monthlyWorldWorkResolutionCents,
      serviceYear: serviceYear,
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        // 1. Governança & Calculadora Saldo Limite (§ 8)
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
                      label: const Text('Configurar'),
                      onPressed: () => _editGovernanceDialog(state),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Média mensal [C] = ${CongregationAccountsState.formatBrl(band.monthlyAverageCents)}  •  '
                  'Faixa oficial (2× a 3×): ${CongregationAccountsState.formatBrl(band.min2xCents)} a ${CongregationAccountsState.formatBrl(band.max3xCents)}',
                ),
                Text(
                  'Saldo limite aprovado: ${CongregationAccountsState.formatBrl(state.approvedSaldoLimiteCents)}  •  '
                  'Grandes despesas previstas (§ 10): ${CongregationAccountsState.formatBrl(state.expectedLargeExpensesCents)}',
                  style: const TextStyle(fontSize: 12.5, color: Colors.grey),
                ),
                const SizedBox(height: 4),
                Text(
                  'Secretário: ${state.secretaryName.isEmpty ? '—' : state.secretaryName}  ·  '
                  'Servo de Contas: ${state.accountsServantName.isEmpty ? '—' : state.accountsServantName}',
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

        // 2. Resolução Anual Oficial (Apêndice F § 1)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Resolução Anual — Obra Mundial (Apêndice F § 1)',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                SelectableText(resText, style: const TextStyle(fontSize: 12.5)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('Copiar Resolução'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: resText));
                        _snack('Resolução oficial copiada!');
                      },
                    ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.draw_outlined, size: 16),
                      label: const Text('Gerar PDF p/ Assinar'),
                      onPressed: () => _generateResolutionPdfAndSign(state),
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

        // 3. Controle de Auditoria Trimestral (S-25b / §§ 53–55)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Auditorias Trimestrais (S-25b / §§ 53–55)',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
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

        // 4. Lembretes & Prazos Mensais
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

        // 5. Dados Oficiais ATV & ATCJ (Apêndice D)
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

        // 6. Símbolos S-26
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
    int parseCents(String raw) {
      final cleaned = raw
          .replaceAll('R\$', '')
          .replaceAll('.', '')
          .replaceAll(',', '.')
          .trim();
      final v = double.tryParse(cleaned) ?? 0;
      return (v * 100).round();
    }

    String fmtInput(int cents) =>
        (cents / 100).toStringAsFixed(2).replaceAll('.', ',');

    final congCtrl = TextEditingController(
      text: state.congregationName.isNotEmpty
          ? state.congregationName
          : widget.workspace.congregation.name,
    );
    final secCtrl = TextEditingController(text: state.secretaryName);
    final srvCtrl = TextEditingController(text: state.accountsServantName);
    final payersCtrl = TextEditingController(
      text: state.approvedPayers.join(', '),
    );
    final expCtrl = TextEditingController(
      text: fmtInput(state.expenses12mCents),
    );
    final adjCtrl = TextEditingController(
      text: fmtInput(state.expectedAdjustmentsCents),
    );
    final limCtrl = TextEditingController(
      text: fmtInput(state.approvedSaldoLimiteCents),
    );
    final bigCtrl = TextEditingController(
      text: fmtInput(state.expectedLargeExpensesCents),
    );
    final resCtrl = TextEditingController(
      text: fmtInput(state.monthlyWorldWorkResolutionCents),
    );
    final bankCtrl = TextEditingController(
      text: fmtInput(state.bankBalanceLastReconciledCents),
    );
    final s26Ctrl = TextEditingController(
      text: fmtInput(state.s26BalanceLastReconciledCents),
    );
    final s30Ctrl = TextEditingController(
      text: fmtInput(state.s30BalanceLastReconciledCents),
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
                TextField(
                  controller: congCtrl,
                  decoration: const InputDecoration(labelText: 'Congregação'),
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
                TextField(
                  controller: expCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '[A] Despesas regulares últimos 12m (R\$)',
                  ),
                ),
                TextField(
                  controller: adjCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '[B] Ajustes previstos p/ próximo ano (R\$)',
                  ),
                ),
                TextField(
                  controller: limCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Saldo Limite aprovado (R\$)',
                  ),
                ),
                TextField(
                  controller: bigCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Grandes despesas previstas (§ 10) (R\$)',
                  ),
                ),
                TextField(
                  controller: resCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Donativo mensal resolvido — Obra Mundial (R\$)',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: bankCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Último saldo Extrato Bancário (R\$)',
                  ),
                ),
                TextField(
                  controller: s26Ctrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Último saldo Folha S-26 (R\$)',
                  ),
                ),
                TextField(
                  controller: s30Ctrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Último saldo Relatório S-30 (R\$)',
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
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _repo.saveState(
      state.copyWith(
        congregationName: congCtrl.text.trim(),
        secretaryName: secCtrl.text.trim(),
        accountsServantName: srvCtrl.text.trim(),
        approvedPayers: payersCtrl.text
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList(),
        expenses12mCents: parseCents(expCtrl.text),
        expectedAdjustmentsCents: parseCents(adjCtrl.text),
        approvedSaldoLimiteCents: parseCents(limCtrl.text),
        expectedLargeExpensesCents: parseCents(bigCtrl.text),
        monthlyWorldWorkResolutionCents: parseCents(resCtrl.text),
        bankBalanceLastReconciledCents: parseCents(bankCtrl.text),
        s26BalanceLastReconciledCents: parseCents(s26Ctrl.text),
        s30BalanceLastReconciledCents: parseCents(s30Ctrl.text),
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
