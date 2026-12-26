import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_logger.dart';
import '../../core/app_theme.dart';
import '../../hourglass/hourglass_export_service.dart';
import '../../hourglass/hourglass_map_pdf_service.dart';
import '../../hourglass/hourglass_models.dart';
import '../../hourglass/hourglass_pdf_service.dart';
import '../../hourglass/hourglass_port_service.dart';
import '../../hourglass/hourglass_s28_pdf_service.dart';
import '../../hourglass/hourglass_s88_pdf_service.dart';
import '../../reports/binary_file_saver.dart';
import '../providers.dart';
import '../widgets/adaptive_app_bar_title.dart';
import 'hourglass/congregation_accounts_tab.dart';
import 'hourglass/hourglass_attendance_tab.dart';
import 'hourglass/hourglass_dashboard_tab.dart';
import 'hourglass/hourglass_export_dialog.dart';
import 'hourglass/hourglass_publications_tab.dart';
import 'hourglass/hourglass_publishers_tab.dart';
import 'hourglass/hourglass_report_attendance_dialogs.dart';
import 'hourglass/hourglass_reports_tab.dart';
import 'hourglass/hourglass_sc_visit_tab.dart';
import 'hourglass/hourglass_territories_tab.dart';

/// Hub Gerencial Offline-First + E2EE do Hourglass focado em Campo,
/// Assistência às Reuniões, Relatórios S-1/S-21, Folha S-13 & Mapas GeoJSON.
class HourglassHubScreen extends ConsumerStatefulWidget {
  const HourglassHubScreen({super.key});

  @override
  ConsumerState<HourglassHubScreen> createState() => _HourglassHubScreenState();
}

class _HourglassHubScreenState extends ConsumerState<HourglassHubScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  String? _jumpRegionFilter;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 9, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: Colors.redAccent),
    );
  }

  Future<void> _importFromFile() async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (picked.isEmpty) return;
      final bytes = await picked.first.readAsBytes();
      if (bytes.isEmpty) {
        _showError('Não foi possível ler os bytes do arquivo selecionado.');
        return;
      }
      final rawJson = utf8.decode(bytes);
      await _previewAndCommitImport(rawJson);
    } catch (e, st) {
      AppLogger.warning('Falha ao importar arquivo JSON do Hourglass', e, st);
      _showError('Falha ao ler arquivo Hourglass: $e');
    }
  }

  Future<void> _importFromPaste() async {
    final ctrl = TextEditingController();
    try {
      final pasted = await showDialog<String>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: const Text('Colar JSON · Hourglass ou Ajuste / Regra'),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Aceita backup completo do Hourglass, slices parciais (attendance, reports, S-13) ou JSON de ajustes pontuais / regras. Modelos rápidos:',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final entry
                          in HourglassPortService.quickJsonTemplates.entries)
                        ActionChip(
                          label: Text(
                            entry.key,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          onPressed: () {
                            ctrl.text = entry.value;
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: ctrl,
                    maxLines: 12,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                    decoration: const InputDecoration(
                      hintText: '{"congregation": ..., "publishers": [...]} ou {"rules": {...}}',
                      border: OutlineInputBorder(),
                    ),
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
            FilledButton(
              onPressed: () => Navigator.pop(dCtx, ctrl.text),
              child: const Text('Analisar JSON'),
            ),
          ],
        ),
      );
      if (pasted != null && pasted.trim().isNotEmpty) {
        await _previewAndCommitImport(pasted);
      }
    } finally {
      ctrl.dispose();
    }
  }

  Future<void> _previewAndCommitImport(String rawJson) async {
    final repo = ref.read(hourglassRepositoryProvider);
    final current = await repo.loadWorkspace();
    final HourglassWorkspace incoming;
    final HourglassImportDiff diff;
    try {
      incoming = HourglassPortService.parseBackupJson(rawJson);
      diff = HourglassPortService.computeDiffFromJson(current, rawJson);
    } on FormatException catch (e) {
      _showError(e.message);
      return;
    }
    if (!mounted) return;

    var replaceMode = !diff.isPatchOnly && current.isEmpty;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.sync_alt_rounded, color: AppTheme.primaryBlue),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  diff.isPatchOnly
                      ? 'Prévia de Ajuste / Regra JSON'
                      : 'Prévia Hourglass — ${diff.congregationTitle}',
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  diff.isPatchOnly
                      ? 'Ajustes pontuais reconhecidos:'
                      : 'Dados reconhecidos neste arquivo:',
                  style: Theme.of(dCtx).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                if (diff.patchOpsCount > 0 || diff.hasRulesPatch)
                  _diffLine(
                    Icons.tune_rounded,
                    'Ajustes & Regras',
                    '${diff.patchOpsCount} alteração(ões)${diff.hasRulesPatch ? ' · inclui regras do app/SC' : ''}',
                  ),
                if (!diff.isPatchOnly) ...[
                  _diffLine(
                    Icons.people_outline,
                    'Publicadores',
                    '${incoming.publishers.length} total (+${diff.publishersAdded} novos, ${diff.publishersUpdated} atualizados)',
                  ),
                  _diffLine(
                    Icons.map_outlined,
                    'Territórios',
                    '${incoming.territories.length} total (+${diff.territoriesAdded} novos)',
                  ),
                  _diffLine(
                    Icons.assignment_turned_in_outlined,
                    'Registros S-13',
                    '${incoming.territoryRecords.length} total (+${diff.territoryRecordsAdded} novos)',
                  ),
                  _diffLine(
                    Icons.home_outlined,
                    'Endereços / DNC',
                    '${incoming.territoryAddresses.length} total (+${diff.territoryAddressesAdded} novos)',
                  ),
                  _diffLine(
                    Icons.assessment_outlined,
                    'Relatórios & Assistência',
                    '${incoming.reports.length} relatórios · ${incoming.attendance.length} meses',
                  ),
                ],
                if (!current.isEmpty && !diff.isPatchOnly) ...[
                  const Divider(height: 20),
                  ListTile(
                    dense: true,
                    leading: Icon(
                      !replaceMode
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      color: AppTheme.primaryBlue,
                    ),
                    title: const Text('Mesclar Inteligente (Recomendado)'),
                    subtitle: const Text(
                      'Mantém ajustes locais e adiciona/atualiza por ID.',
                    ),
                    onTap: () => setDState(() => replaceMode = false),
                  ),
                  ListTile(
                    dense: true,
                    leading: Icon(
                      replaceMode
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      color: AppTheme.primaryBlue,
                    ),
                    title: const Text('Substituir Base Hourglass'),
                    subtitle: const Text(
                      'Substitui apenas a aba Hourglass por este arquivo (demais módulos permanecem intactos).',
                    ),
                    onTap: () => setDState(() => replaceMode = true),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.download_done),
              label: const Text('Aplicar e Sincronizar'),
              onPressed: () => Navigator.pop(dCtx, true),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;

    setState(() => _busy = true);
    try {
      final applied = await repo.importBackupJson(
        rawJson,
        replace: replaceMode,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              diff.isPatchOnly
                  ? 'Ajustes/Regras JSON aplicados (${diff.patchOpsCount} item(ns)) e enviados para sincronização!'
                  : 'Hourglass importado (${applied.publishers.length} publicadores, ${applied.territories.length} territórios)!',
            ),
          ),
        );
      }
    } catch (e, st) {
      AppLogger.error('Erro ao salvar dados Hourglass', e, st);
      _showError('Erro ao salvar dados Hourglass: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _diffLine(IconData icon, String title, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(icon, size: 17, color: AppTheme.primaryBlue),
          const SizedBox(width: 8),
          Text('$title: ', style: const TextStyle(fontWeight: FontWeight.w600)),
          Expanded(child: Text(value, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
  }

  Future<void> _openHourglassExportDialog(HourglassWorkspace ws) async {
    final repo = ref.read(hourglassRepositoryProvider);
    final baseline = await repo.readHourglassSyncBaseline();
    if (!mounted) return;
    await HourglassExportDialog.show(
      context,
      workspace: ws,
      baseline: baseline,
      onDownloadCleanJson: () => _exportCleanHourglassJson(ws),
      onDownloadFullFaBackup: () => _exportJson(ws),
      onDownloadChecklistTxt: (text) async {
        final now = DateTime.now();
        final name =
            'atualizar_hourglass_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}.txt';
        await BinaryFileSaver.saveBytes(
          fileName: name,
          bytes: utf8.encode(text),
          mimeType: 'text/plain; charset=utf-8',
          dialogTitle: 'Salvar resumo para atualizar o Hourglass',
        );
      },
      onMarkSynced: () async {
        await repo.saveHourglassSyncBaseline(ws);
        await repo.markExportedNow();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Marco de sincronização com o Hourglass atualizado!',
              ),
            ),
          );
        }
      },
    );
  }

  Future<void> _exportCleanHourglassJson(HourglassWorkspace ws) async {
    setState(() => _busy = true);
    try {
      final jsonStr = HourglassExportService.exportCleanHourglassJson(ws);
      final bytes = utf8.encode(jsonStr);
      final now = DateTime.now();
      final slug = ws.congregation.name
          .trim()
          .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
          .toLowerCase();
      final name =
          '${slug.isEmpty ? 'congregacao' : slug}_para_hourglass_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}.json';
      await BinaryFileSaver.saveBytes(
        fileName: name,
        bytes: bytes,
        mimeType: 'application/json',
        dialogTitle: 'Exportar JSON Limpo para o Hourglass',
      );
      await ref.read(hourglassRepositoryProvider).markExportedNow();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'JSON limpo "$name" exportado (assistência apenas totais, sem Nativos/Zoom/WhatsApp).',
            ),
          ),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao exportar JSON limpo do Hourglass', e, st);
      _showError('Falha ao exportar JSON para o Hourglass: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportJson(HourglassWorkspace ws) async {
    setState(() => _busy = true);
    try {
      final jsonStr = HourglassPortService.exportToJson(ws);
      final bytes = utf8.encode(jsonStr);
      final now = DateTime.now();
      final slug = ws.congregation.name
          .trim()
          .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
          .toLowerCase();
      final name =
          '${slug.isEmpty ? 'congregacao' : slug}_hourglass_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}.json';
      await BinaryFileSaver.saveBytes(
        fileName: name,
        bytes: bytes,
        mimeType: 'application/json',
        dialogTitle: 'Exportar Backup JSON do Hourglass',
      );
      await ref.read(hourglassRepositoryProvider).markExportedNow();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('JSON "$name" exportado com sucesso!')),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao exportar JSON do Hourglass', e, st);
      _showError('Falha ao exportar JSON: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportExecutivePdf(HourglassWorkspace ws) async {
    setState(() => _busy = true);
    try {
      final bytes = await HourglassPdfService.generateExecutivePdfBytes(ws);
      final now = DateTime.now();
      final name =
          'hourglass_campo_estatisticas_${now.year}${now.month.toString().padLeft(2, '0')}.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: name,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Relatório de Campo & Estatísticas',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF "$name" gerado com sucesso!')),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar PDF executivo Hourglass', e, st);
      _showError('Falha ao gerar PDF: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportCircuitOverseerPdf(
    HourglassWorkspace ws, {
    int monthsWindow = 6,
    String? startMonthKey,
    String? endMonthKey,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    setState(() => _busy = true);
    try {
      final bytes =
          await HourglassPdfService.generateCircuitOverseerVisitPdfBytes(
            ws,
            monthsWindow: monthsWindow,
            startMonthKey: startMonthKey,
            endMonthKey: endMonthKey,
            startDate: startDate,
            endDate: endDate,
          );
      final now = DateTime.now();
      String fmtTag(DateTime d) =>
          '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
      final spanTag = (startDate != null && endDate != null)
          ? '${fmtTag(startDate)}_a_${fmtTag(endDate)}'
          : ((startMonthKey != null && endMonthKey != null)
                ? '${startMonthKey}_a_$endMonthKey'
                : '${monthsWindow}m_${now.year}${now.month.toString().padLeft(2, '0')}');
      final name = 'visita_superintendente_$spanTag.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: name,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Relatório Visita do Superintendente (SC)',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF Visita do SC "$name" gerado!')),
        );
      }
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao gerar PDF Visita do Superintendente (SC)',
        e,
        st,
      );
      _showError('Falha ao gerar PDF do SC: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAndExportCircuitOverseerPdf(HourglassWorkspace ws) async {
    final sel = await showHourglassScVisitPeriodDialog(
      context,
      workspace: ws,
      initialMonthsWindow: 6,
      confirmLabel: 'Gerar PDF Visita SC',
    );
    if (sel == null || !mounted) return;
    await _exportCircuitOverseerPdf(
      ws,
      monthsWindow: sel.monthsWindow,
      startMonthKey: sel.startMonthKey,
      endMonthKey: sel.endMonthKey,
      startDate: sel.startDate,
      endDate: sel.endDate,
    );
  }

  Future<void> _exportFullS13Pdf(HourglassWorkspace ws) async {
    setState(() => _busy = true);
    try {
      final now = DateTime.now();
      final sy = HourglassWorkspace.serviceYearOfDate(now);
      final bytes = await HourglassMapPdfService.generateS13SheetPdfBytes(
        ws,
        serviceYear: sy,
        referenceNow: now,
      );
      final name =
          'folha_s13_AS${sy}_${now.year}${now.month.toString().padLeft(2, '0')}.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: name,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Folha S-13 Completa',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Folha S-13 "$name" gerada com sucesso!')),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar PDF da Folha S-13', e, st);
      _showError('Falha ao gerar PDF S-13: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportLatestS28Pdf(HourglassWorkspace ws) async {
    final mk = ws.publications.latestMonthKey;
    if (mk == null) {
      _showError('Nenhum mês de publicações lançado ainda.');
      return;
    }
    setState(() => _busy = true);
    try {
      final bytes = await HourglassS28PdfService.generateS28PdfBytes(
        ws,
        monthKey: mk,
      );
      final name = 'relatorio_s28_${mk.replaceAll('-', '_')}.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: name,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Relatório S-28',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Relatório S-28 "$name" gerado com sucesso!')),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar PDF S-28', e, st);
      _showError('Falha ao gerar PDF S-28: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportS88Pdf(HourglassWorkspace ws) async {
    setState(() => _busy = true);
    try {
      final pair = HourglassWorkspace.defaultS88ServiceYearPair();
      final bytes = await HourglassS88PdfService.generateS88PdfBytes(
        ws,
        leftServiceYear: pair.$1,
        rightServiceYear: pair.$2,
      );
      final name = 's88_assistencia_AS${pair.$1}_${pair.$2}.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: name,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Formulário Oficial S-88',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'S-88 oficial "$name" gerado (AS ${pair.$1} e AS ${pair.$2})!',
            ),
          ),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar PDF S-88', e, st);
      _showError('Falha ao gerar PDF S-88: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final wsAsync = ref.watch(hourglassWorkspaceStreamProvider);
    final ws = wsAsync.value ?? const HourglassWorkspace();
    final congLabel = ws.congregation.name.trim().isNotEmpty
        ? '${ws.congregation.name} (${ws.congregation.number})'
        : 'Pastas de Serviço · Gestão Congregacional';

    return Scaffold(
      appBar: AppBar(
        title: AdaptiveAppBarTitle(congLabel),
        actions: [
          if (_busy)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          IconButton(
            tooltip: 'Importar JSON do Hourglass',
            icon: const Icon(Icons.file_upload_outlined),
            onPressed: _busy ? null : _importFromFile,
          ),
          if (!ws.isEmpty) ...[
            IconButton(
              key: const Key('btn_open_hg_export_dialog'),
              tooltip: 'Exportar para o Hourglass (Totais + Resumo)',
              icon: const Icon(Icons.sync_alt_rounded),
              onPressed: _busy ? null : () => _openHourglassExportDialog(ws),
            ),
            PopupMenuButton<String>(
              tooltip: 'Gerar Relatórios em PDF e Backup',
              icon: const Icon(Icons.picture_as_pdf_outlined),
              enabled: !_busy,
              onSelected: (value) {
                switch (value) {
                  case 'backup_fa_json':
                    _exportJson(ws);
                  case 'sc_custom':
                    _pickAndExportCircuitOverseerPdf(ws);
                  case 'sc_6':
                    _exportCircuitOverseerPdf(ws, monthsWindow: 6);
                  case 'sc_12':
                    _exportCircuitOverseerPdf(ws, monthsWindow: 12);
                  case 'exec':
                    _exportExecutivePdf(ws);
                  case 's13':
                    _exportFullS13Pdf(ws);
                  case 's28':
                    _exportLatestS28Pdf(ws);
                  case 's88':
                    _exportS88Pdf(ws);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'backup_fa_json',
                  child: Text('Backup Completo FA (JSON)'),
                ),
                PopupMenuDivider(),
                PopupMenuItem(
                  value: 'sc_custom',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.date_range_outlined),
                    title: Text('PDF Visita SC (Escolher Datas...)'),
                  ),
                ),
                PopupMenuItem(
                  value: 'sc_6',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.summarize_outlined),
                    title: Text('PDF Visita do Superintendente (6m)'),
                  ),
                ),
                PopupMenuItem(
                  value: 'sc_12',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.summarize_outlined),
                    title: Text('PDF Visita do Superintendente (12m)'),
                  ),
                ),
                PopupMenuItem(
                  value: 'exec',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.picture_as_pdf_outlined),
                    title: Text('PDF Campo & Estatísticas'),
                  ),
                ),
                PopupMenuItem(
                  value: 's13',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.assignment_outlined),
                    title: Text('PDF Folha S-13 Completa'),
                  ),
                ),
                PopupMenuItem(
                  value: 's88',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.fact_check_outlined),
                    title: Text('PDF S-88 Oficial (Reuniões)'),
                  ),
                ),
                PopupMenuItem(
                  value: 's28',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.menu_book_outlined),
                    title: Text('PDF S-28 (Publicações)'),
                  ),
                ),
              ],
            ),
          ],
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: const [
            Tab(icon: Icon(Icons.insights), text: 'Painel & Campo'),
            Tab(icon: Icon(Icons.groups_outlined), text: 'Assistência'),
            Tab(icon: Icon(Icons.assignment_outlined), text: 'Relatórios'),
            Tab(icon: Icon(Icons.badge_outlined), text: 'Publicadores'),
            Tab(icon: Icon(Icons.event_note_outlined), text: 'Visita SC'),
            Tab(icon: Icon(Icons.map_outlined), text: 'Territórios & S-13'),
            Tab(icon: Icon(Icons.menu_book_outlined), text: 'Publicações'),
            Tab(
              icon: Icon(Icons.account_balance_outlined),
              text: 'Contas (S-27b)',
            ),
            Tab(icon: Icon(Icons.swap_horiz), text: 'Ponte JSON'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          ws.isEmpty
              ? _buildWelcomeEmptyState(isDark)
              : HourglassDashboardTab(
                  workspace: ws,
                  onJumpToAttendance: () => _tabController.animateTo(1),
                  onJumpToReports: () => _tabController.animateTo(2),
                  onJumpToTerritoriesRegion: (region) {
                    setState(() => _jumpRegionFilter = region);
                    _tabController.animateTo(5);
                  },
                  onExportCircuitOverseerPdf:
                      (m, startKey, endKey, {startDate, endDate}) =>
                          _exportCircuitOverseerPdf(
                            ws,
                            monthsWindow: m,
                            startMonthKey: startKey,
                            endMonthKey: endKey,
                            startDate: startDate,
                            endDate: endDate,
                          ),
                ),
          ws.isEmpty
              ? _buildWelcomeEmptyState(isDark)
              : HourglassAttendanceTab(workspace: ws),
          ws.isEmpty
              ? _buildWelcomeEmptyState(isDark)
              : HourglassReportsTab(workspace: ws),
          ws.isEmpty
              ? _buildWelcomeEmptyState(isDark)
              : HourglassPublishersTab(workspace: ws),
          ws.isEmpty
              ? _buildWelcomeEmptyState(isDark)
              : HourglassScVisitTab(workspace: ws),
          ws.isEmpty
              ? _buildWelcomeEmptyState(isDark)
              : HourglassTerritoriesTab(
                  workspace: ws,
                  initialTagFilter: _jumpRegionFilter,
                ),
          ws.isEmpty
              ? _buildWelcomeEmptyState(isDark)
              : HourglassPublicationsTab(workspace: ws),
          CongregationAccountsTab(workspace: ws),
          ws.isEmpty ? _buildWelcomeEmptyState(isDark) : _buildPortTab(ws),
        ],
      ),
    );
  }

  Widget _buildWelcomeEmptyState(bool isDark) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Card(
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
                      Icons.hourglass_bottom_rounded,
                      size: 46,
                      color: AppTheme.primaryBlue,
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Pastas de Serviço · Hub Integrado',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Importe manualmente o backup JSON do Hourglass para acompanhar relatórios de campo, assistência semanal às reuniões, ritmo dos pioneiros, folha S-13 e fechamento por região (Cidade, Betânia, Lago Grande, Comunidades), além de editar polígonos/endereços sobre mapas reais e gerar PDFs completos.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: isDark
                          ? const Color(0xFFCBD5E1)
                          : AppTheme.textMuted,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        key: const Key('btn_hourglass_import_file'),
                        icon: const Icon(Icons.upload_file),
                        label: const Text('Selecionar Arquivo JSON'),
                        onPressed: _importFromFile,
                      ),
                      OutlinedButton.icon(
                        key: const Key('btn_hourglass_paste_json'),
                        icon: const Icon(Icons.paste),
                        label: const Text('Colar JSON'),
                        onPressed: _importFromPaste,
                      ),
                      FilledButton.tonalIcon(
                        key: const Key('btn_open_congregation_accounts'),
                        icon: const Icon(Icons.account_balance_outlined),
                        label: const Text('Abrir Contas (S-27b)'),
                        onPressed: () => _tabController.animateTo(7),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPortTab(HourglassWorkspace ws) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Alimentar este App, aplicar Ajustes Pontuais ou Regras JSON',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Exporte um arquivo JSON no Hourglass ou cole um pacote parcial/patch JSON abaixo (`rules`, `attendancePatches`, `publisherPatches`, `publicationInventoryPatch`, `territoryAddressPatches`) sem alterar outros módulos.',
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      icon: const Icon(Icons.upload_file),
                      label: const Text('Importar Arquivo .JSON'),
                      onPressed: _busy ? null : _importFromFile,
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.paste),
                      label: const Text('Colar JSON Manualmente'),
                      onPressed: _busy ? null : _importFromPaste,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Exportar para o Hourglass & Relatórios Oficiais em PDF',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Gera JSON 100% compatível preservando todos os campos originais mais as designações S-13, devoluções, novos polígonos/endereços GeoJSON, lançamentos de assistência e relatórios S-21 realizados aqui.',
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      key: const Key('btn_bridge_export_to_hg'),
                      icon: const Icon(Icons.sync_alt_rounded),
                      label: const Text('Exportar p/ Hourglass (Resumo)'),
                      onPressed: _busy
                          ? null
                          : () => _openHourglassExportDialog(ws),
                    ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.download),
                      label: const Text('Backup Completo FA (JSON)'),
                      onPressed: _busy ? null : () => _exportJson(ws),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.assignment_outlined),
                      label: const Text('PDF Folha S-13 Completa'),
                      onPressed: _busy ? null : () => _exportFullS13Pdf(ws),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('PDF Campo & Estatísticas'),
                      onPressed: _busy ? null : () => _exportExecutivePdf(ws),
                    ),
                    FilledButton.icon(
                      icon: const Icon(Icons.date_range_outlined),
                      label: const Text('PDF Visita SC (Escolher Datas...)'),
                      onPressed: _busy
                          ? null
                          : () => _pickAndExportCircuitOverseerPdf(ws),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
            title: const Text('Limpar Base Hourglass Importada'),
            subtitle: const Text(
              'Remove apenas os dados importados nesta aba (não apaga contatos, notas ou agenda).',
            ),
            trailing: TextButton(
              onPressed: _busy
                  ? null
                  : () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (dCtx) => AlertDialog(
                          title: const Text('Limpar Base Hourglass?'),
                          content: const Text(
                            'Todos os relatórios, territórios S-13 e dados importados nesta aba serão removidos deste dispositivo e da sincronização E2EE.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(dCtx, false),
                              child: const Text('Cancelar'),
                            ),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.redAccent,
                              ),
                              onPressed: () => Navigator.pop(dCtx, true),
                              child: const Text('Limpar Base'),
                            ),
                          ],
                        ),
                      );
                      if (ok == true) {
                        await ref
                            .read(hourglassRepositoryProvider)
                            .clearWorkspace();
                      }
                    },
              child: const Text('Limpar'),
            ),
          ),
        ),
      ],
    );
  }
}
