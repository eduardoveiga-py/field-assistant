import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_logger.dart';
import '../../core/app_theme.dart';
import '../../hourglass/hourglass_models.dart';
import '../../hourglass/hourglass_pdf_service.dart';
import '../../hourglass/hourglass_port_service.dart';
import '../../reports/binary_file_saver.dart';
import '../providers.dart';
import '../widgets/adaptive_app_bar_title.dart';
import 'hourglass/hourglass_geojson_map_dialog.dart';
import 'hourglass/hourglass_publisher_dossier_dialog.dart';

/// Hub Gerencial Offline-First + E2EE do Hourglass:
/// Estatísticas congregacionais (`fl_chart`), Territórios S-13 + Mapa GeoJSON,
/// Grupos/Privilégios/Pioneiros e Ponte manual JSON bidirecional.
class HourglassHubScreen extends ConsumerStatefulWidget {
  const HourglassHubScreen({super.key});

  @override
  ConsumerState<HourglassHubScreen> createState() => _HourglassHubScreenState();
}

class _HourglassHubScreenState extends ConsumerState<HourglassHubScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _searchCtrl = TextEditingController();

  HourglassTerritoryHealthStatus? _terFilter;
  String _peopleMode = 'grupos'; // 'grupos', 'lista', 'privilegios', 'inativos'
  String? _selectedPrivilegeFilter;
  int _chartMonthsWindow = 12; // 6, 12, 999
  int? _selectedServiceYear;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchCtrl.dispose();
    super.dispose();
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
          title: const Text('Colar JSON Exportado do Hourglass'),
          content: SizedBox(
            width: 520,
            child: TextField(
              controller: ctrl,
              maxLines: 12,
              decoration: const InputDecoration(
                hintText: '{"congregation": ..., "publishers": [...], ...}',
                border: OutlineInputBorder(),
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
    final HourglassWorkspace incoming;
    try {
      incoming = HourglassPortService.parseBackupJson(rawJson);
    } on FormatException catch (e) {
      _showError(e.message);
      return;
    }

    final repo = ref.read(hourglassRepositoryProvider);
    final current = await repo.loadWorkspace();
    final diff = HourglassPortService.computeDiff(current, incoming);
    if (!mounted) return;

    var replaceMode = current.isEmpty;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.sync_alt_rounded, color: AppTheme.primaryBlue),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Prévia Hourglass — ${diff.congregationTitle}'),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Dados reconhecidos neste backup:',
                  style: Theme.of(dCtx).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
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
                if (!current.isEmpty) ...[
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
              label: const Text('Importar e Sincronizar'),
              onPressed: () => Navigator.pop(dCtx, true),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;

    setState(() => _busy = true);
    try {
      await repo.importBackupJson(rawJson, replace: replaceMode);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Hourglass importado com sucesso (${incoming.publishers.length} publicadores, ${incoming.territories.length} territórios)!',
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
          'hourglass_s13_estatisticas_${now.year}${now.month.toString().padLeft(2, '0')}.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: name,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Relatório S-13 & Estatísticas Hourglass',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF "$name" gerado com sucesso!')),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar PDF S-13 do Hourglass', e, st);
      _showError('Falha ao gerar PDF S-13: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showCheckoutDialog(
    HourglassWorkspace ws,
    HourglassTerritoryHealth health,
  ) async {
    final activePubs = ws.publishers.where((p) => !p.isInactive).toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    if (activePubs.isEmpty) {
      _showError('Importe ou cadastre publicadores para designar territórios.');
      return;
    }

    var selectedUserId = activePubs.first.id;
    var startDate = DateTime.now();

    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) => AlertDialog(
          title: Text('Designar Território ${health.territory.number} (S-13)'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                initialValue: selectedUserId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Publicador / Dirigente responsável',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final p in activePubs)
                    DropdownMenuItem(
                      value: p.id,
                      child: Text(p.fullName, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) setDState(() => selectedUserId = v);
                },
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.date_range),
                title: const Text('Data de retirada'),
                subtitle: Text(
                  '${startDate.day.toString().padLeft(2, '0')}/${startDate.month.toString().padLeft(2, '0')}/${startDate.year}',
                ),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: dCtx,
                    initialDate: startDate,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2035),
                  );
                  if (picked != null) setDState(() => startDate = picked);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Confirmar Saída S-13'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await ref
          .read(hourglassRepositoryProvider)
          .checkoutTerritory(
            territoryId: health.territory.id,
            userId: selectedUserId,
            startDate: startDate,
          );
    }
  }

  Future<void> _showReturnDialog(HourglassTerritoryHealth health) async {
    final active = health.activeCheckout;
    if (active == null) return;
    var endDate = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) => AlertDialog(
          title: Text('Devolver Território ${health.territory.number}'),
          content: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_available, color: Colors.green),
            title: const Text('Data de conclusão (S-13)'),
            subtitle: Text(
              '${endDate.day.toString().padLeft(2, '0')}/${endDate.month.toString().padLeft(2, '0')}/${endDate.year}',
            ),
            onTap: () async {
              final picked = await showDatePicker(
                context: dCtx,
                initialDate: endDate,
                firstDate: DateTime(2020),
                lastDate: DateTime(2035),
              );
              if (picked != null) setDState(() => endDate = picked);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Concluir Devolução'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await ref
          .read(hourglassRepositoryProvider)
          .returnTerritory(recordId: active.id, endDate: endDate);
    }
  }

  Future<void> _showAddEditTerritoryDialog({
    HourglassTerritory? existing,
  }) async {
    final numberCtrl = TextEditingController(text: existing?.number ?? '');
    final localityCtrl = TextEditingController(text: existing?.locality ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    var business = existing?.business ?? false;
    var disabled = existing?.disabled ?? false;

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              existing == null
                  ? 'Novo Território Hourglass'
                  : 'Editar ${existing.number}',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: numberCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Código / Número (ex: B04, SAE-01)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: localityCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Localidade / Setor',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Notas / Ponto de Referência',
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Território Comercial'),
                    value: business,
                    onChanged: (v) => setDState(() => business = v),
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Desabilitado / Suspenso'),
                    value: disabled,
                    onChanged: (v) => setDState(() => disabled = v),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dCtx, true),
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      );
      if (ok != true || numberCtrl.text.trim().isEmpty) return;
      final saved = (existing ?? const HourglassTerritory(id: 0, number: ''))
          .copyWith(
            number: numberCtrl.text.trim(),
            locality: localityCtrl.text.trim(),
            notes: notesCtrl.text.trim(),
            business: business,
            disabled: disabled,
          );
      await ref.read(hourglassRepositoryProvider).upsertTerritory(saved);
    } finally {
      numberCtrl.dispose();
      localityCtrl.dispose();
      notesCtrl.dispose();
    }
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: Colors.redAccent),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final wsAsync = ref.watch(hourglassWorkspaceStreamProvider);
    final ws = wsAsync.value ?? const HourglassWorkspace();
    final congLabel = ws.congregation.name.trim().isNotEmpty
        ? '${ws.congregation.name} (${ws.congregation.number})'
        : 'Hourglass · Gestão Congregacional';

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
              tooltip: 'Exportar JSON Compatível Hourglass',
              icon: const Icon(Icons.file_download_outlined),
              onPressed: _busy ? null : () => _exportJson(ws),
            ),
            IconButton(
              tooltip: 'Gerar PDF S-13 & Estatísticas',
              icon: const Icon(Icons.picture_as_pdf_outlined),
              onPressed: _busy ? null : () => _exportExecutivePdf(ws),
            ),
          ],
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: const [
            Tab(icon: Icon(Icons.insights), text: 'Painel & Estatísticas'),
            Tab(icon: Icon(Icons.map_outlined), text: 'Territórios & S-13'),
            Tab(
              icon: Icon(Icons.groups_outlined),
              text: 'Publicadores & Privilégios',
            ),
            Tab(icon: Icon(Icons.swap_horiz), text: 'Ponte Hourglass'),
          ],
        ),
      ),
      body: ws.isEmpty
          ? _buildWelcomeEmptyState(isDark)
          : TabBarView(
              controller: _tabController,
              children: [
                _buildDashboardTab(ws, isDark),
                _buildTerritoriesTab(ws, isDark),
                _buildPeopleTab(ws, isDark),
                _buildPortTab(ws, isDark),
              ],
            ),
    );
  }

  Widget _buildWelcomeEmptyState(bool isDark) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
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
                    'Hub Integrado do Hourglass',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Importe manualmente o arquivo JSON exportado do Hourglass para visualizar gráficos de assistência e horas, acompanhar o ritmo dos pioneiros, gerenciar territórios S-13 e divisas GeoJSON offline, e abastecer automaticamente dirigentes e territórios na Programação Mensal de Campo.',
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

  // ===========================================================================
  // ABA 1 — PAINEL & ESTATÍSTICAS
  // ===========================================================================

  Widget _buildDashboardTab(HourglassWorkspace ws, bool isDark) {
    final health = ws.buildTerritoryHealthList();
    final activeCheckouts = health
        .where((h) => h.activeCheckout != null)
        .length;
    final overdueCount = health
        .where(
          (h) =>
              h.healthStatus ==
                  HourglassTerritoryHealthStatus.overdueOver180d ||
              h.healthStatus == HourglassTerritoryHealthStatus.neverWorked,
        )
        .length;

    final validAtt =
        ws.attendance.where((a) => a.mwAvg > 0 || a.weAvg > 0).toList()
          ..sort((a, b) => a.month.compareTo(b.month));
    final latestAtt = validAtt.isNotEmpty ? validAtt.last : null;

    final sortedTotals = List<HourglassMonthlyTotal>.from(ws.monthlyTotals)
      ..sort((a, b) => a.month.compareTo(b.month));
    final latestTotal = sortedTotals.isNotEmpty ? sortedTotals.last : null;

    final availSy = ws.serviceYearsAvailable;
    final currentSy =
        _selectedServiceYear ??
        (availSy.isNotEmpty
            ? availSy.first
            : (DateTime.now().month >= 9
                  ? DateTime.now().year + 1
                  : DateTime.now().year));
    final pioneerPacing = ws.buildPioneerPacing(currentSy);

    final activePubsCount = ws.publishers.where((p) => !p.isInactive).length;
    final pioneerCount = ws.publishers
        .where(
          (p) =>
              (p.isRegularPioneer ||
                  p.isSpecialPioneer ||
                  p.isContinuousAuxPioneer) &&
              !p.isInactive,
        )
        .length;

    final chartAtt = validAtt.length > _chartMonthsWindow
        ? validAtt.sublist(validAtt.length - _chartMonthsWindow)
        : validAtt;
    final chartTotals = sortedTotals.length > _chartMonthsWindow
        ? sortedTotals.sublist(sortedTotals.length - _chartMonthsWindow)
        : sortedTotals;

    // Último mês de relatórios individuais para alerta S-21
    int? latestRepY;
    int? latestRepM;
    for (final r in ws.reports) {
      if (latestRepY == null ||
          (r.year * 100 + r.month) > (latestRepY * 100 + latestRepM!)) {
        latestRepY = r.year;
        latestRepM = r.month;
      }
    }
    final missingLatest = (latestRepY != null && latestRepM != null)
        ? ws.missingReportsForMonth(latestRepY, latestRepM)
        : const <HourglassPublisher>[];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (ws.congregation.meetingScheduleSummary.isNotEmpty)
          Card(
            color: const Color(0xFF1B365D),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  const Icon(Icons.church_outlined, color: Colors.white),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ws.congregation.name.isNotEmpty
                              ? '${ws.congregation.name} · Nº ${ws.congregation.number}'
                              : 'Congregação Hourglass',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          ws.congregation.meetingScheduleSummary,
                          style: const TextStyle(
                            color: Color(0xFFBFDBFE),
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (ctx, c) {
            final colCount = c.maxWidth >= 900 ? 4 : 2;
            final cardW = (c.maxWidth - (colCount - 1) * 10) / colCount;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _kpiCard(
                  width: cardW,
                  icon: Icons.people,
                  color: AppTheme.primaryBlue,
                  title: 'Publicadores',
                  value: '$activePubsCount ativos',
                  subtitle:
                      '$pioneerCount pioneiros · ${ws.notPublishers.length} outros',
                ),
                _kpiCard(
                  width: cardW,
                  icon: Icons.groups,
                  color: const Color(0xFF0D9488),
                  title: 'Assistência Recente',
                  value: latestAtt != null
                      ? '${latestAtt.mwAvg.round()} / ${latestAtt.weAvg.round()}'
                      : '—',
                  subtitle: latestAtt != null
                      ? '${latestAtt.month} (Meio / Fim Sem.)'
                      : 'Sem registros',
                ),
                _kpiCard(
                  width: cardW,
                  icon: Icons.schedule,
                  color: const Color(0xFF7C3AED),
                  title: 'Total do Mês',
                  value: latestTotal != null
                      ? '${latestTotal.totalHours.round()}h'
                      : '—',
                  subtitle: latestTotal != null
                      ? '${latestTotal.month} · ${latestTotal.totalStudies} estudos'
                      : 'Sem totais',
                ),
                _kpiCard(
                  width: cardW,
                  icon: Icons.map,
                  color: overdueCount > 0
                      ? const Color(0xFFD97706)
                      : Colors.green,
                  title: 'Territórios S-13',
                  value: '${ws.territories.length} mapas',
                  subtitle:
                      '$activeCheckouts em campo · $overdueCount atras./novos',
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            const Text(
              'Janela dos Gráficos:',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: const Text('6 meses'),
              selected: _chartMonthsWindow == 6,
              onSelected: (_) => setState(() => _chartMonthsWindow = 6),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              label: const Text('12 meses'),
              selected: _chartMonthsWindow == 12,
              onSelected: (_) => setState(() => _chartMonthsWindow = 12),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              label: const Text('Tudo'),
              selected: _chartMonthsWindow == 999,
              onSelected: (_) => setState(() => _chartMonthsWindow = 999),
            ),
          ],
        ),
        if (chartAtt.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.show_chart, color: AppTheme.primaryBlue),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Assistência Média às Reuniões (Meio de Semana vs Fim de Semana)',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Wrap(
                    spacing: 16,
                    children: [
                      _ChartLegendDot(
                        color: AppTheme.primaryBlue,
                        label: 'Meio de Semana',
                      ),
                      _ChartLegendDot(
                        color: Color(0xFF0D9488),
                        label: 'Fim de Semana',
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 220,
                    child: LineChart(
                      LineChartData(
                        gridData: const FlGridData(show: true),
                        borderData: FlBorderData(show: false),
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              interval: chartAtt.length > 8
                                  ? (chartAtt.length / 6).ceilToDouble()
                                  : 1,
                              getTitlesWidget: (v, _) {
                                final idx = v.toInt();
                                if (idx < 0 || idx >= chartAtt.length) {
                                  return const SizedBox.shrink();
                                }
                                final m = chartAtt[idx].month;
                                return Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    m.length >= 7 ? m.substring(2) : m,
                                    style: const TextStyle(fontSize: 10),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        lineBarsData: [
                          LineChartBarData(
                            isCurved: true,
                            color: AppTheme.primaryBlue,
                            barWidth: 3,
                            dotData: const FlDotData(show: true),
                            spots: [
                              for (var i = 0; i < chartAtt.length; i++)
                                FlSpot(i.toDouble(), chartAtt[i].mwAvg),
                            ],
                          ),
                          LineChartBarData(
                            isCurved: true,
                            color: const Color(0xFF0D9488),
                            barWidth: 3,
                            dotData: const FlDotData(show: true),
                            spots: [
                              for (var i = 0; i < chartAtt.length; i++)
                                FlSpot(i.toDouble(), chartAtt[i].weAvg),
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
        ],
        if (chartTotals.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.bar_chart, color: Color(0xFF7C3AED)),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Horas Mensais (Pioneiros Regulares + Auxiliares) & Estudos',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 210,
                    child: BarChart(
                      BarChartData(
                        borderData: FlBorderData(show: false),
                        gridData: const FlGridData(show: true),
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              getTitlesWidget: (v, _) {
                                final idx = v.toInt();
                                if (idx < 0 || idx >= chartTotals.length) {
                                  return const SizedBox.shrink();
                                }
                                final m = chartTotals[idx].month;
                                return Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    m.length >= 7 ? m.substring(2) : m,
                                    style: const TextStyle(fontSize: 10),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        barGroups: [
                          for (var i = 0; i < chartTotals.length; i++)
                            BarChartGroupData(
                              x: i,
                              barRods: [
                                BarChartRodData(
                                  toY: chartTotals[i].reg.hours,
                                  width: 10,
                                  color: const Color(0xFF7C3AED),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                                BarChartRodData(
                                  toY:
                                      chartTotals[i].totalStudies.toDouble() *
                                      5,
                                  width: 6,
                                  color: const Color(0xFFD97706),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Wrap(
                    spacing: 16,
                    children: [
                      _ChartLegendDot(
                        color: Color(0xFF7C3AED),
                        label: 'Horas Pion. Reg.',
                      ),
                      _ChartLegendDot(
                        color: Color(0xFFD97706),
                        label: 'Estudos Bíblicos (escala x5)',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
        if (pioneerPacing.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.speed, color: Color(0xFF0D9488)),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Termômetro Anual dos Pioneiros (Alvo 600h)',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      if (availSy.isNotEmpty)
                        DropdownButton<int>(
                          value: currentSy,
                          underline: const SizedBox.shrink(),
                          items: [
                            for (final sy in availSy)
                              DropdownMenuItem(
                                value: sy,
                                child: Text('Ano Serv. $sy'),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _selectedServiceYear = v);
                            }
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final p in pioneerPacing) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  p.publisher.shortDisplayName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Text(
                                '${p.totalHours.toStringAsFixed(0)}h / ${p.annualQuota.toStringAsFixed(0)}h (${p.monthsReported}m · ${p.totalStudies} est.)',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          LinearProgressIndicator(
                            value: p.progressRatio.clamp(0.0, 1.0),
                            minHeight: 7,
                            borderRadius: BorderRadius.circular(4),
                            color: p.varianceFromPace >= -5
                                ? const Color(0xFF0D9488)
                                : const Color(0xFFD97706),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        if (missingLatest.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            color: Colors.amber.withValues(alpha: isDark ? 0.14 : 0.12),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Lembrete de Relatórios S-21 (${latestRepM.toString().padLeft(2, '0')}/$latestRepY) — ${missingLatest.length} sem lançamento no arquivo',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final p in missingLatest)
                        Chip(
                          label: Text(p.shortDisplayName),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _kpiCard({
    required double width,
    required IconData icon,
    required Color color,
    required String title,
    required String value,
    required String subtitle,
  }) {
    return SizedBox(
      width: width,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, color: color, size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                value,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 11),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // ABA 2 — TERRITÓRIOS & CARTÃO S-13 + MAPA GEOJSON
  // ===========================================================================

  Widget _buildTerritoriesTab(HourglassWorkspace ws, bool isDark) {
    final allHealth = ws.buildTerritoryHealthList();
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = allHealth.where((h) {
      if (_terFilter != null && h.healthStatus != _terFilter) return false;
      if (q.isEmpty) return true;
      return h.territory.number.toLowerCase().contains(q) ||
          h.territory.locality.toLowerCase().contains(q) ||
          (h.currentHolderName?.toLowerCase().contains(q) ?? false);
    }).toList();

    final suggestions = ws.suggestedTerritoriesForSchedule(limit: 5);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Buscar território, localidade ou dirigente...',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: () => _showAddEditTerritoryDialog(),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Novo'),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              ChoiceChip(
                label: Text('Todos (${allHealth.length})'),
                selected: _terFilter == null,
                onSelected: (_) => setState(() => _terFilter = null),
              ),
              const SizedBox(width: 6),
              for (final st in [
                HourglassTerritoryHealthStatus.assigned,
                HourglassTerritoryHealthStatus.overdueOver180d,
                HourglassTerritoryHealthStatus.neverWorked,
                HourglassTerritoryHealthStatus.due90To180d,
                HourglassTerritoryHealthStatus.recentUnder90d,
              ]) ...[
                ChoiceChip(
                  label: Text(
                    '${st.label.split('(').first.trim()} (${allHealth.where((h) => h.healthStatus == st).length})',
                  ),
                  selected: _terFilter == st,
                  onSelected: (_) => setState(() => _terFilter = st),
                ),
                const SizedBox(width: 6),
              ],
            ],
          ),
        ),
        if (suggestions.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF0D9488).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              'Rodízio S-13 sugerido (mais tempo sem trabalhar): ${suggestions.map((s) => s.territory.number).join(' · ')}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF0F766E),
              ),
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text('Nenhum território encontrado.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: filtered.length,
                  itemBuilder: (ctx, idx) {
                    final h = filtered[idx];
                    final statusColor = _statusColor(h.healthStatus);
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: statusColor.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: statusColor),
                                  ),
                                  child: Text(
                                    h.territory.number,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: statusColor,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        h.territory.locality.isNotEmpty
                                            ? h.territory.locality
                                            : 'Sem setor definido',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      Text(
                                        h.activeCheckout != null
                                            ? 'Em campo com ${h.currentHolderName ?? '-'} desde ${h.activeCheckout!.start}'
                                            : (h.daysSinceLastWorked != null
                                                  ? '${h.healthStatus.label} · Último fim em ${h.lastRecord?.end ?? ''} (${h.daysSinceLastWorked} dias)'
                                                  : h.healthStatus.label),
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: statusColor,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Editar dados do território',
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 19,
                                  ),
                                  onPressed: () => _showAddEditTerritoryDialog(
                                    existing: h.territory,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Chip(
                                  avatar: const Icon(Icons.history, size: 15),
                                  label: Text('${h.totalCheckoutsCount} S-13'),
                                  visualDensity: VisualDensity.compact,
                                ),
                                Chip(
                                  avatar: const Icon(
                                    Icons.home_outlined,
                                    size: 15,
                                  ),
                                  label: Text(
                                    '${h.addressCount} end. (${h.dncCount} DNC)',
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                                OutlinedButton.icon(
                                  icon: const Icon(
                                    Icons.polyline_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('Mapa GeoJSON & End.'),
                                  onPressed: () =>
                                      HourglassGeoJsonMapDialog.show(
                                        context,
                                        h.territory.id,
                                      ),
                                ),
                                if (h.activeCheckout != null)
                                  FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: const Color(0xFF0D9488),
                                    ),
                                    icon: const Icon(
                                      Icons.assignment_return_outlined,
                                      size: 16,
                                    ),
                                    label: const Text('Devolver S-13'),
                                    onPressed: () => _showReturnDialog(h),
                                  )
                                else if (!h.territory.disabled)
                                  FilledButton.tonalIcon(
                                    icon: const Icon(
                                      Icons.assignment_ind_outlined,
                                      size: 16,
                                    ),
                                    label: const Text('Designar S-13'),
                                    onPressed: () => _showCheckoutDialog(ws, h),
                                  ),
                              ],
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

  Color _statusColor(HourglassTerritoryHealthStatus s) {
    return switch (s) {
      HourglassTerritoryHealthStatus.assigned => AppTheme.primaryBlue,
      HourglassTerritoryHealthStatus.overdueOver180d => Colors.redAccent,
      HourglassTerritoryHealthStatus.neverWorked => const Color(0xFFD97706),
      HourglassTerritoryHealthStatus.due90To180d => const Color(0xFFEA580C),
      HourglassTerritoryHealthStatus.recentUnder90d => const Color(0xFF16A34A),
      HourglassTerritoryHealthStatus.disabled => Colors.grey,
    };
  }

  // ===========================================================================
  // ABA 3 — PUBLICADORES, GRUPOS DE CAMPO & PRIVILÉGIOS
  // ===========================================================================

  Widget _buildPeopleTab(HourglassWorkspace ws, bool isDark) {
    final conductorNames = ws.fieldConductorNames;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'grupos', label: Text('Grupos')),
                    ButtonSegment(value: 'lista', label: Text('Publicadores')),
                    ButtonSegment(
                      value: 'privilegios',
                      label: Text('Privilégios'),
                    ),
                    ButtonSegment(
                      value: 'inativos',
                      label: Text('Não Pub. / Outros'),
                    ),
                  ],
                  selected: {_peopleMode},
                  onSelectionChanged: (s) =>
                      setState(() => _peopleMode = s.first),
                ),
              ],
            ),
          ),
        ),
        if (conductorNames.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.primaryBlue.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              'Dirigentes de Campo habilitados (alimentam Cartas & Atas): ${conductorNames.join(', ')}',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: switch (_peopleMode) {
            'grupos' => _buildGroupsList(ws),
            'privilegios' => _buildPrivilegesMatrix(ws),
            'inativos' => _buildNotPublishersList(ws),
            _ => _buildAllPublishersList(ws),
          },
        ),
      ],
    );
  }

  Widget _buildGroupsList(HourglassWorkspace ws) {
    if (ws.fsGroups.isEmpty) {
      return _buildAllPublishersList(ws);
    }
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: ws.fsGroups.length,
      itemBuilder: (ctx, i) {
        final g = ws.fsGroups[i];
        final members = ws.publishers.where((p) => p.groupId == g.id).toList()
          ..sort((a, b) => a.fullName.compareTo(b.fullName));
        final overseer = g.overseerId != null
            ? ws.resolvePersonName(g.overseerId!)
            : '—';
        final assistant = g.assistantId != null
            ? ws.resolvePersonName(g.assistantId!)
            : '—';

        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: ExpansionTile(
            initiallyExpanded: true,
            leading: const CircleAvatar(child: Icon(Icons.groups)),
            title: Text(
              g.name.isNotEmpty ? g.name : 'Grupo ${g.id}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              'Dirigente: $overseer · Ajudante: $assistant (${members.length} membros)',
            ),
            children: [
              for (final m in members)
                ListTile(
                  dense: true,
                  title: Text(m.fullName),
                  subtitle: Text(
                    [
                      m.statusPt,
                      if (m.apptPt.isNotEmpty) m.apptPt,
                      if (m.displayPhone.isNotEmpty) m.displayPhone,
                    ].join(' · '),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () =>
                      HourglassPublisherDossierDialog.show(context, ws, m),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAllPublishersList(HourglassWorkspace ws) {
    final sorted = List<HourglassPublisher>.from(ws.publishers)
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    return ListView.separated(
      itemCount: sorted.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (ctx, i) {
        final p = sorted[i];
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: p.isElder
                ? const Color(0xFF1B365D)
                : (p.isMs ? const Color(0xFF0D9488) : Colors.blueGrey),
            child: Text(
              p.firstname.isNotEmpty ? p.firstname[0].toUpperCase() : '#',
              style: const TextStyle(color: Colors.white),
            ),
          ),
          title: Text(p.fullName),
          subtitle: Text(
            [
              p.statusPt,
              if (p.apptPt.isNotEmpty) p.apptPt,
              if (p.displayPhone.isNotEmpty) p.displayPhone,
            ].join(' · '),
          ),
          trailing: const Icon(Icons.bar_chart, size: 19),
          onTap: () => HourglassPublisherDossierDialog.show(context, ws, p),
        );
      },
    );
  }

  Widget _buildPrivilegesMatrix(HourglassWorkspace ws) {
    final nonEmptyKeys =
        ws.privileges.entries.where((e) => e.value.isNotEmpty).toList()
          ..sort((a, b) => a.key.compareTo(b.key));
    if (nonEmptyKeys.isEmpty) {
      return const Center(
        child: Text('Nenhum privilégio encontrado neste arquivo Hourglass.'),
      );
    }

    final selectedKey =
        _selectedPrivilegeFilter != null &&
            ws.privileges.containsKey(_selectedPrivilegeFilter)
        ? _selectedPrivilegeFilter!
        : nonEmptyKeys.first.key;
    final ids = ws.privileges[selectedKey] ?? const <int>[];

    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              for (final e in nonEmptyKeys) ...[
                ChoiceChip(
                  label: Text('${e.key} (${e.value.length})'),
                  selected: selectedKey == e.key,
                  onSelected: (_) =>
                      setState(() => _selectedPrivilegeFilter = e.key),
                ),
                const SizedBox(width: 6),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            itemCount: ids.length,
            itemBuilder: (ctx, i) {
              final id = ids[i];
              final pub = ws.publishersById[id];
              return ListTile(
                leading: const Icon(Icons.verified_outlined),
                title: Text(pub?.fullName ?? ws.resolvePersonName(id)),
                subtitle: Text(pub?.statusPt ?? 'ID $id'),
                onTap: pub != null
                    ? () =>
                          HourglassPublisherDossierDialog.show(context, ws, pub)
                    : null,
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildNotPublishersList(HourglassWorkspace ws) {
    if (ws.notPublishers.isEmpty) {
      return const Center(child: Text('Nenhum registro complementar.'));
    }
    return ListView.separated(
      itemCount: ws.notPublishers.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (ctx, i) {
        final np = ws.notPublishers[i];
        return ListTile(
          leading: const Icon(Icons.person_outline),
          title: Text(np.fullName),
          subtitle: Text(
            [
              if (np.status.isNotEmpty) np.status,
              if (np.reason.isNotEmpty) 'Motivo: ${np.reason}',
              if (np.comments.isNotEmpty) np.comments,
            ].join(' · '),
          ),
        );
      },
    );
  }

  // ===========================================================================
  // ABA 4 — PONTE BIDIRECIONAL IMPORTAR / EXPORTAR HOURGLASS
  // ===========================================================================

  Widget _buildPortTab(HourglassWorkspace ws, bool isDark) {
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
                  'Alimentar este App a partir do Hourglass',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Exporte um arquivo JSON no Hourglass e importe abaixo para atualizar assistência, relatórios S-21, grupos, dirigentes, privilégios e territórios S-13 sem alterar suas anotações e revisitas pessoais.',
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
                  'Exportar para Alimentar o Hourglass / Relatórios',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Gera um arquivo JSON lossless preservando todos os campos originais mais as designações S-13, devoluções, novos territórios e alterações DNC realizadas neste app.',
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.download),
                      label: const Text('Exportar JSON Hourglass'),
                      onPressed: _busy ? null : () => _exportJson(ws),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('Exportar PDF S-13 & Estatísticas'),
                      onPressed: _busy ? null : () => _exportExecutivePdf(ws),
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

class _ChartLegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const _ChartLegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    );
  }
}
