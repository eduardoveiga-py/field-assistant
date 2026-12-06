import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_map_pdf_service.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../reports/binary_file_saver.dart';
import '../../../territory/tile_cache/tile_cache_service.dart';
import '../../providers.dart';
import 'hourglass_geojson_map_dialog.dart';
import 'hourglass_slippy_map_widget.dart';

/// Aba 4 — Territórios, Filtros do Hourglass (Cidade/Lago Grande/Betânia/Comunidades),
/// Folha S-13 & Acompanhamento de Fechamento e Mapa Geral Interativo.
class HourglassTerritoriesTab extends ConsumerStatefulWidget {
  final HourglassWorkspace workspace;
  final String? initialTagFilter;

  const HourglassTerritoriesTab({
    super.key,
    required this.workspace,
    this.initialTagFilter,
  });

  @override
  ConsumerState<HourglassTerritoriesTab> createState() =>
      _HourglassTerritoriesTabState();
}

class _HourglassTerritoriesTabState
    extends ConsumerState<HourglassTerritoriesTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  String? _selectedTag; // null = Todas regiões
  HourglassTerritoryHealthStatus? _statusFilter;
  bool _onlyMissingPolygon = false;
  bool _onlyWithAddresses = false;
  String _subView = 'cards'; // 'cards', 's13', 'map'
  String _mapColorMode = 'health'; // 'health', 'region'
  int? _closingServiceYear; // null = janela móvel 180d
  int? _selectedMapTerritoryId;
  bool _busyPdf = false;
  MapLayerStyle _overviewMapStyle = TileCacheService.instance.activeStyle;

  @override
  void initState() {
    super.initState();
    _selectedTag = widget.initialTagFilter;
  }

  @override
  void didUpdateWidget(covariant HourglassTerritoriesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTagFilter != widget.initialTagFilter &&
        widget.initialTagFilter != _selectedTag) {
      _selectedTag = widget.initialTagFilter;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.redAccent : null,
      ),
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

  Color _regionColor(HourglassTerritory t) {
    final primary = t.tags.isNotEmpty
        ? t.tags.first.toLowerCase()
        : t.locality.toLowerCase();
    if (primary.contains('cidade')) return const Color(0xFFDC2626);
    if (primary.contains('betânia') || primary.contains('betania')) {
      return const Color(0xFFD97706);
    }
    if (primary.contains('lago')) return const Color(0xFF0284C7);
    if (primary.contains('comun')) return const Color(0xFF7C3AED);
    return const Color(0xFF0D9488);
  }

  Future<void> _exportS13Pdf(HourglassWorkspace ws) async {
    setState(() => _busyPdf = true);
    try {
      final bytes = await HourglassMapPdfService.generateS13SheetPdfBytes(
        ws,
        tagFilter: _selectedTag,
        statusFilter: _statusFilter,
        searchQuery: _searchCtrl.text.trim(),
      );
      final suffix = _selectedTag != null && _selectedTag!.isNotEmpty
          ? '_${_selectedTag!.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}'
          : '';
      final fileName = 'folha_s13_fechamento$suffix.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Folha S-13 Oficial',
      );
      _showSnack('Folha S-13 "$fileName" gerada com sucesso!');
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar Folha S-13 PDF', e, st);
      _showSnack('Erro ao gerar Folha S-13 PDF: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyPdf = false);
    }
  }

  Future<void> _exportMapsBookletPdf(
    HourglassWorkspace ws,
    List<HourglassTerritory> targets,
  ) async {
    if (targets.isEmpty) {
      _showSnack('Nenhum território filtrado para gerar mapas.', isError: true);
      return;
    }
    var listToRender = targets;
    if (targets.length > 20) {
      final choice = await showDialog<String>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: Text('Gerar Caderno de ${targets.length} Mapas?'),
          content: Text(
            'O filtro atual tem ${targets.length} territórios. Você pode gerar todos ou apenas os primeiros 15 para maior rapidez.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx, 'cancel'),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dCtx, 'top15'),
              child: const Text('Primeiros 15'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dCtx, 'all'),
              child: Text('Gerar todos (${targets.length})'),
            ),
          ],
        ),
      );
      if (choice == 'cancel' || choice == null) return;
      if (choice == 'top15') {
        listToRender = targets.take(15).toList();
      }
    }

    setState(() => _busyPdf = true);
    try {
      final bytes = await HourglassMapPdfService.generateTerritoryMapPdfBytes(
        ws,
        listToRender,
        tileStyle: _overviewMapStyle,
      );
      final suffix = _selectedTag != null && _selectedTag!.isNotEmpty
          ? _selectedTag!.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')
          : 'filtrados';
      final fileName = listToRender.length == 1
          ? 'mapa_${listToRender.first.number}.pdf'
          : 'caderno_mapas_$suffix.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Mapas GeoJSON em PDF',
      );
      _showSnack('PDF "$fileName" gerado com ${listToRender.length} mapa(s)!');
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar caderno de mapas PDF', e, st);
      _showSnack('Erro ao gerar PDF dos mapas: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyPdf = false);
    }
  }

  Future<void> _showCheckoutDialog(
    HourglassWorkspace ws,
    HourglassTerritoryHealth health,
  ) async {
    final activePubs = ws.publishers.where((p) => !p.isInactive).toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    if (activePubs.isEmpty) {
      _showSnack(
        'Importe ou cadastre publicadores para designar territórios.',
        isError: true,
      );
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

  Future<void> _showEditS13RecordDialog(
    HourglassWorkspace ws,
    HourglassTerritory territory,
    HourglassTerritoryRecord rec,
  ) async {
    final pubs = ws.publishers.toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    var userId = rec.userId;
    var startDate = rec.startDate ?? DateTime.now();
    var endDate = rec.endDate;
    var isOpen = rec.isActiveCheckout;

    String fmtIso(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final action = await showDialog<String>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) => AlertDialog(
          title: Text('Registro S-13 — ${territory.number}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                initialValue: pubs.any((p) => p.id == userId) ? userId : 0,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Dirigente / Congregação',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: 0,
                    child: Text('Congregação / Geral'),
                  ),
                  for (final p in pubs)
                    DropdownMenuItem(
                      value: p.id,
                      child: Text(p.fullName, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) setDState(() => userId = v);
                },
              ),
              const SizedBox(height: 10),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Data de retirada'),
                subtitle: Text(fmtIso(startDate)),
                trailing: const Icon(Icons.calendar_today, size: 18),
                onTap: () async {
                  final p = await showDatePicker(
                    context: dCtx,
                    initialDate: startDate,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2035),
                  );
                  if (p != null) setDState(() => startDate = p);
                },
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Território ainda em campo (em aberto)'),
                value: isOpen,
                onChanged: (v) => setDState(() {
                  isOpen = v;
                  if (!v && endDate == null) endDate = DateTime.now();
                }),
              ),
              if (!isOpen)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Data de conclusão'),
                  subtitle: Text(fmtIso(endDate ?? startDate)),
                  trailing: const Icon(Icons.event_available, size: 18),
                  onTap: () async {
                    final p = await showDatePicker(
                      context: dCtx,
                      initialDate: endDate ?? startDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2035),
                    );
                    if (p != null) setDState(() => endDate = p);
                  },
                ),
            ],
          ),
          actions: [
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
              onPressed: () => Navigator.pop(dCtx, 'delete'),
              child: const Text('Excluir'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dCtx, 'cancel'),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dCtx, 'save'),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    if (action == 'delete') {
      await ref.read(hourglassRepositoryProvider).deleteTerritoryRecord(rec.id);
    } else if (action == 'save') {
      final next = HourglassTerritoryRecord(
        id: rec.id,
        territoryId: rec.territoryId,
        userId: userId,
        start: fmtIso(startDate),
        end: isOpen ? null : fmtIso(endDate ?? startDate),
        tags: rec.tags,
        raw: rec.raw,
      );
      await ref.read(hourglassRepositoryProvider).upsertTerritoryRecord(next);
    }
  }

  Future<void> _showAddEditTerritoryDialog(
    HourglassWorkspace ws, {
    HourglassTerritory? existing,
  }) async {
    final numberCtrl = TextEditingController(text: existing?.number ?? '');
    final localityCtrl = TextEditingController(text: existing?.locality ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    final customTagCtrl = TextEditingController();
    final availableTags = <String>{
      'Cidade',
      'Betânia',
      'Lago Grande',
      'Comunidades',
      ...ws.availableTerritoryTags,
    }.toList();
    final selectedTags = <String>{
      if (existing != null) ...existing.tags,
      if (existing == null && _selectedTag != null) _selectedTag!,
    };
    var business = existing?.business ?? false;
    var disabled = existing?.disabled ?? false;

    try {
      final action = await showDialog<String>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              existing == null
                  ? 'Novo Território Hourglass'
                  : 'Editar ${existing.number}',
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                        labelText: 'Localidade / Bairro / Comunidade',
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Filtro / Região Hourglass:',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final tg in availableTags)
                          FilterChip(
                            label: Text(tg),
                            selected: selectedTags.any(
                              (s) => s.toLowerCase() == tg.toLowerCase(),
                            ),
                            onSelected: (on) {
                              setDState(() {
                                if (on) {
                                  selectedTags.add(tg);
                                } else {
                                  selectedTags.removeWhere(
                                    (s) => s.toLowerCase() == tg.toLowerCase(),
                                  );
                                }
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: customTagCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nova tag / região (opcional)',
                        isDense: true,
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
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx, 'cancel'),
                child: const Text('Cancelar'),
              ),
              if (existing == null)
                TextButton(
                  onPressed: () => Navigator.pop(dCtx, 'save_and_map'),
                  child: const Text('Salvar e Desenhar Mapa'),
                ),
              FilledButton(
                onPressed: () => Navigator.pop(dCtx, 'save'),
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      );
      if (action != 'save' && action != 'save_and_map') return;
      if (numberCtrl.text.trim().isEmpty) return;
      if (customTagCtrl.text.trim().isNotEmpty) {
        selectedTags.add(customTagCtrl.text.trim());
      }
      final saved = (existing ?? HourglassTerritory(id: 0, number: ''))
          .copyWith(
            number: numberCtrl.text.trim(),
            locality: localityCtrl.text.trim(),
            notes: notesCtrl.text.trim(),
            business: business,
            disabled: disabled,
            tags: selectedTags.toList(),
          );
      final persisted = await ref
          .read(hourglassRepositoryProvider)
          .upsertTerritory(saved);
      if (action == 'save_and_map' && mounted) {
        await HourglassGeoJsonMapDialog.show(context, persisted.id);
      }
    } finally {
      numberCtrl.dispose();
      localityCtrl.dispose();
      notesCtrl.dispose();
      customTagCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final allHealth = ws.buildTerritoryHealthList();
    final tagOptions = ws.availableTerritoryTags;
    final addrsByTid = <int, List<HourglassTerritoryAddress>>{};
    for (final a in ws.territoryAddresses) {
      addrsByTid.putIfAbsent(a.territoryId, () => []).add(a);
    }

    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = allHealth.where((h) {
      if (_selectedTag != null && !h.territory.hasTag(_selectedTag!)) {
        return false;
      }
      if (_statusFilter != null && h.healthStatus != _statusFilter) {
        return false;
      }
      if (_onlyMissingPolygon && h.territory.extractPolygons().isNotEmpty) {
        return false;
      }
      if (_onlyWithAddresses && h.addressCount == 0) return false;
      if (q.isEmpty) return true;
      final addrs = addrsByTid[h.territory.id] ?? const [];
      return h.territory.number.toLowerCase().contains(q) ||
          h.territory.locality.toLowerCase().contains(q) ||
          h.territory.notes.toLowerCase().contains(q) ||
          h.territory.tags.any((tg) => tg.toLowerCase().contains(q)) ||
          (h.currentHolderName?.toLowerCase().contains(q) ?? false) ||
          addrs.any(
            (a) =>
                a.displayTitle.toLowerCase().contains(q) ||
                a.notes.toLowerCase().contains(q) ||
                a.name.toLowerCase().contains(q),
          );
    }).toList();

    final suggestions =
        filtered
            .where(
              (h) =>
                  h.healthStatus != HourglassTerritoryHealthStatus.disabled &&
                  h.healthStatus != HourglassTerritoryHealthStatus.assigned,
            )
            .toList()
          ..sort((a, b) {
            if (a.daysSinceLastWorked == null &&
                b.daysSinceLastWorked == null) {
              return a.territory.number.compareTo(b.territory.number);
            }
            if (a.daysSinceLastWorked == null) return -1;
            if (b.daysSinceLastWorked == null) return 1;
            return b.daysSinceLastWorked!.compareTo(a.daysSinceLastWorked!);
          });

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
                    hintText: 'Buscar código, bairro, região, endereço ou dirigente...',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 17),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {});
                            },
                          )
                        : null,
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: () => _showAddEditTerritoryDialog(ws),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Novo'),
              ),
            ],
          ),
        ),
        // Filtros por Tags/Regiões do Hourglass (Cidade, Lago Grande, Betânia, Comunidades...)
        if (tagOptions.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
            child: Row(
              children: [
                ChoiceChip(
                  avatar: const Icon(Icons.public, size: 15),
                  label: Text('Todas Regiões (${allHealth.length})'),
                  selected: _selectedTag == null,
                  onSelected: (_) => setState(() => _selectedTag = null),
                ),
                const SizedBox(width: 6),
                for (final tag in tagOptions) ...[
                  ChoiceChip(
                    label: Text(
                      '$tag (${allHealth.where((h) => h.territory.hasTag(tag)).length})',
                    ),
                    selected: _selectedTag?.toLowerCase() == tag.toLowerCase(),
                    onSelected: (_) => setState(() {
                      _selectedTag =
                          _selectedTag?.toLowerCase() == tag.toLowerCase()
                          ? null
                          : tag;
                    }),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        // Filtros por Status S-13 & Geometria
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
          child: Row(
            children: [
              ChoiceChip(
                label: Text('Situação: Todas (${filtered.length})'),
                selected:
                    _statusFilter == null &&
                    !_onlyMissingPolygon &&
                    !_onlyWithAddresses,
                onSelected: (_) => setState(() {
                  _statusFilter = null;
                  _onlyMissingPolygon = false;
                  _onlyWithAddresses = false;
                }),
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
                  label: Text(st.label.split('(').first.trim()),
                  selected: _statusFilter == st,
                  onSelected: (_) => setState(
                    () => _statusFilter = _statusFilter == st ? null : st,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              FilterChip(
                label: const Text('Sem polígono'),
                selected: _onlyMissingPolygon,
                onSelected: (v) => setState(() => _onlyMissingPolygon = v),
              ),
              const SizedBox(width: 6),
              FilterChip(
                label: const Text('Com endereços'),
                selected: _onlyWithAddresses,
                onSelected: (v) => setState(() => _onlyWithAddresses = v),
              ),
            ],
          ),
        ),
        // Barra de modo (Cartões | Folha S-13 | Mapa Geral) + Botões PDF
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'cards', label: Text('Cartões')),
                    ButtonSegment(
                      value: 's13',
                      label: Text('Folha S-13 & Fechamento'),
                    ),
                    ButtonSegment(value: 'map', label: Text('Mapa Geral')),
                  ],
                  selected: {_subView},
                  onSelectionChanged: (s) => setState(() => _subView = s.first),
                ),
              ),
              Wrap(
                spacing: 6,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.assignment_outlined, size: 16),
                    label: const Text('PDF S-13'),
                    onPressed: _busyPdf ? null : () => _exportS13Pdf(ws),
                  ),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                    label: const Text('PDF Mapas'),
                    onPressed: _busyPdf
                        ? null
                        : () => _exportMapsBookletPdf(
                            ws,
                            filtered.map((h) => h.territory).toList(),
                          ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: switch (_subView) {
            's13' => _buildS13AndClosingView(ws, filtered),
            'map' => _buildUnifiedOverviewMap(ws, filtered, addrsByTid),
            _ => _buildCardsView(ws, filtered, suggestions),
          },
        ),
      ],
    );
  }

  Widget _buildCardsView(
    HourglassWorkspace ws,
    List<HourglassTerritoryHealth> filtered,
    List<HourglassTerritoryHealth> suggestions,
  ) {
    return Column(
      children: [
        if (suggestions.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 2),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF0D9488).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              'Rodízio S-13 prioritário${_selectedTag != null ? ' ($_selectedTag)' : ''}: ${suggestions.take(6).map((s) => s.territory.number).join(' · ')}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF0F766E),
              ),
            ),
          ),
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text('Nenhum território encontrado.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: filtered.length,
                  itemBuilder: (ctx, idx) {
                    final h = filtered[idx];
                    final statusColor = _statusColor(h.healthStatus);
                    final hasPoly = h.territory.extractPolygons().isNotEmpty;
                    final hasAnns = h.territory.extractAnnotations().isNotEmpty;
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
                                      Wrap(
                                        spacing: 6,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            h.territory.locality.isNotEmpty
                                                ? h.territory.locality
                                                : 'Sem setor definido',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          for (final tg in h.territory.tags)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 1.5,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: _regionColor(h.territory)
                                                    .withValues(alpha: 0.12),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                tg,
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: _regionColor(
                                                    h.territory,
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      Text(
                                        h.activeCheckout != null
                                            ? 'Em campo com ${h.currentHolderName ?? '-'} desde ${h.activeCheckout!.start}'
                                            : (h.daysSinceLastWorked != null
                                                  ? '${h.healthStatus.label} · Último fim em ${h.lastRecord?.end ?? ''} (${h.daysSinceLastWorked}d)'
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
                                  tooltip: 'Editar dados e região',
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 19,
                                  ),
                                  onPressed: () => _showAddEditTerritoryDialog(
                                    ws,
                                    existing: h.territory,
                                  ),
                                ),
                              ],
                            ),
                            if (h.territory.notes.trim().isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Obs.: ${h.territory.notes.trim()}',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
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
                                  avatar: Icon(
                                    hasPoly
                                        ? Icons.polyline_rounded
                                        : Icons.add_location_alt_outlined,
                                    size: 15,
                                  ),
                                  label: Text(
                                    hasPoly
                                        ? '${h.territory.extractPolygons().length} políg.${hasAnns ? ' + pontos' : ''}'
                                        : 'Sem polígono',
                                  ),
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
                                    Icons.map_outlined,
                                    size: 16,
                                  ),
                                  label: const Text('Mapa Real & GeoJSON'),
                                  onPressed: () =>
                                      HourglassGeoJsonMapDialog.show(
                                        context,
                                        h.territory.id,
                                      ),
                                ),
                                OutlinedButton.icon(
                                  icon: const Icon(
                                    Icons.picture_as_pdf_outlined,
                                    size: 16,
                                  ),
                                  label: const Text('PDF'),
                                  onPressed: _busyPdf
                                      ? null
                                      : () => _exportMapsBookletPdf(ws, [
                                          h.territory,
                                        ]),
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

  Widget _buildS13AndClosingView(
    HourglassWorkspace ws,
    List<HourglassTerritoryHealth> filteredHealth,
  ) {
    final availSy = ws.serviceYearsAvailable;
    final effectiveClosingSy =
        (_closingServiceYear != null && availSy.contains(_closingServiceYear))
        ? _closingServiceYear
        : null;
    final summaries = ws.buildRegionCoverageSummaries(
      cycleDaysWindow: 180,
      serviceYear: effectiveClosingSy,
    );
    final regionCards = summaries.skip(1).toList();
    final sheetRows = ws.buildS13SheetRows(
      tagFilter: _selectedTag,
      statusFilter: _statusFilter,
      searchQuery: _searchCtrl.text.trim(),
    );

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'Fechamento de Territórios por Região',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    DropdownButton<int?>(
                      value: effectiveClosingSy,
                      underline: const SizedBox.shrink(),
                      items: [
                        const DropdownMenuItem<int?>(
                          value: null,
                          child: Text('Últimos 180 dias'),
                        ),
                        for (final sy in availSy)
                          DropdownMenuItem<int?>(
                            value: sy,
                            child: Text('Ano Serv. $sy'),
                          ),
                      ],
                      onChanged: (v) => setState(() => _closingServiceYear = v),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (regionCards.isNotEmpty) ...[
                  SizedBox(
                    height: 160,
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
                                final i = v.toInt();
                                if (i < 0 || i >= regionCards.length) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    regionCards[i].tagName,
                                    style: const TextStyle(fontSize: 10),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        barGroups: [
                          for (var i = 0; i < regionCards.length; i++)
                            BarChartGroupData(
                              x: i,
                              barRods: [
                                BarChartRodData(
                                  toY: regionCards[i].totalTerritories
                                      .toDouble(),
                                  width: 22,
                                  borderRadius: BorderRadius.circular(4),
                                  rodStackItems: [
                                    BarChartRodStackItem(
                                      0,
                                      regionCards[i].workedInPeriodCount
                                          .toDouble(),
                                      const Color(0xFF16A34A),
                                    ),
                                    BarChartRodStackItem(
                                      regionCards[i].workedInPeriodCount
                                          .toDouble(),
                                      regionCards[i].totalTerritories
                                          .toDouble(),
                                      const Color(0xFFD97706),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final r in regionCards)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      onTap: () => setState(() => _selectedTag = r.tagName),
                      title: Text(
                        '${r.tagName}: ${r.workedInPeriodCount}/${r.totalTerritories} fechados (${(r.closingProgressRatio * 100).round()}%)',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        'Faltam ${r.pendingCount} · ${r.assignedNowCount} em campo · ${r.neverWorkedCount} nunca trab.${r.avgCycleDays != null ? ' · Média ${r.avgCycleDays!.round()}d/giro' : ''}',
                      ),
                      trailing: r.pendingInCycle.isNotEmpty
                          ? TextButton(
                              onPressed: _busyPdf
                                  ? null
                                  : () => _exportMapsBookletPdf(
                                      ws,
                                      r.pendingInCycle
                                          .take(10)
                                          .map((h) => h.territory)
                                          .toList(),
                                    ),
                              child: const Text('PDF Pendentes'),
                            )
                          : const Icon(
                              Icons.check_circle,
                              color: Color(0xFF16A34A),
                            ),
                    ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Folha S-13 Digital (Toque em qualquer saída/devolução para editar ou excluir)',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                if (sheetRows.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Nenhum território para o filtro atual.'),
                  )
                else
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      columnSpacing: 16,
                      headingRowHeight: 38,
                      dataRowMinHeight: 46,
                      dataRowMaxHeight: 56,
                      columns: const [
                        DataColumn(label: Text('Terr.')),
                        DataColumn(label: Text('Local / Região')),
                        DataColumn(label: Text('Últ. Concl.')),
                        DataColumn(label: Text('Ciclo 1')),
                        DataColumn(label: Text('Ciclo 2')),
                        DataColumn(label: Text('Ciclo 3')),
                        DataColumn(label: Text('Ciclo 4 (Recente)')),
                        DataColumn(label: Text('Ação S-13')),
                      ],
                      rows: [
                        for (final row in sheetRows)
                          () {
                            final recs = row.chronologicalRecords;
                            final tail = recs.length > 4
                                ? recs.sublist(recs.length - 4)
                                : recs;
                            return DataRow(
                              cells: [
                                DataCell(
                                  Text(
                                    row.health.territory.number,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: _statusColor(
                                        row.health.healthStatus,
                                      ),
                                    ),
                                  ),
                                  onTap: () => HourglassGeoJsonMapDialog.show(
                                    context,
                                    row.health.territory.id,
                                  ),
                                ),
                                DataCell(
                                  Text(
                                    row.health.territory.locality.isNotEmpty
                                        ? '${row.health.territory.locality} (${row.primaryRegionTag})'
                                        : row.primaryRegionTag,
                                  ),
                                ),
                                DataCell(
                                  Text(
                                    row.lastCompletedDateStr.isNotEmpty
                                        ? row.lastCompletedDateStr
                                        : 'Nunca',
                                  ),
                                ),
                                for (var slot = 0; slot < 4; slot++)
                                  slot < tail.length
                                      ? DataCell(
                                          InkWell(
                                            onTap: () =>
                                                _showEditS13RecordDialog(
                                                  ws,
                                                  row.health.territory,
                                                  tail[slot],
                                                ),
                                            child: Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  ws.resolvePersonName(
                                                    tail[slot].userId,
                                                  ),
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                Text(
                                                  '${tail[slot].start} → ${tail[slot].isActiveCheckout ? 'EM CAMPO' : (tail[slot].end ?? '')}',
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    color:
                                                        tail[slot]
                                                            .isActiveCheckout
                                                        ? AppTheme.primaryBlue
                                                        : null,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        )
                                      : const DataCell(Text('—')),
                                DataCell(
                                  row.health.activeCheckout != null
                                      ? TextButton(
                                          onPressed: () =>
                                              _showReturnDialog(row.health),
                                          child: const Text('Devolver'),
                                        )
                                      : TextButton(
                                          onPressed: () => _showCheckoutDialog(
                                            ws,
                                            row.health,
                                          ),
                                          child: const Text('+ Saída'),
                                        ),
                                ),
                              ],
                            );
                          }(),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildUnifiedOverviewMap(
    HourglassWorkspace ws,
    List<HourglassTerritoryHealth> filteredHealth,
    Map<int, List<HourglassTerritoryAddress>> addrsByTid,
  ) {
    final layers = <HourglassSlippyTerritoryLayer>[];
    for (final h in filteredHealth) {
      final t = h.territory;
      final polys = t.extractPolygons();
      final anns = t.extractAnnotations();
      final addrs = addrsByTid[t.id] ?? const [];
      final hasAnyGeo =
          polys.isNotEmpty ||
          anns.isNotEmpty ||
          addrs.any((a) => a.latitude != null && a.longitude != null);
      if (!hasAnyGeo) continue;
      final baseColor = _mapColorMode == 'region'
          ? _regionColor(t)
          : _statusColor(h.healthStatus);
      layers.add(
        HourglassSlippyTerritoryLayer(
          territory: t,
          polygons: polys,
          annotations: anns,
          addresses: addrs,
          strokeColor: baseColor,
          fillColor: baseColor.withValues(alpha: 0.24),
          isSelected: _selectedMapTerritoryId == t.id,
        ),
      );
    }

    final selectedHealth = _selectedMapTerritoryId != null
        ? filteredHealth
              .where((h) => h.territory.id == _selectedMapTerritoryId)
              .firstOrNull
        : null;

    return Stack(
      children: [
        if (layers.isEmpty)
          const Center(
            child: Text(
              'Nenhum território filtrado possui coordenadas GeoJSON ou endereços geolocalizados ainda.',
            ),
          )
        else
          HourglassSlippyMapWidget(
            key: ValueKey('overview_${_selectedTag ?? 'all'}_${layers.length}'),
            layers: layers,
            initialLayerStyle: _overviewMapStyle,
            onLayerStyleChanged: (s) => setState(() => _overviewMapStyle = s),
            onTerritoryTap: (t) =>
                setState(() => _selectedMapTerritoryId = t.id),
            onAddressTap: (addr) =>
                setState(() => _selectedMapTerritoryId = addr.territoryId),
          ),
        Positioned(
          top: 10,
          left: 10,
          child: Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'health', label: Text('Cor S-13')),
                  ButtonSegment(value: 'region', label: Text('Cor Região')),
                ],
                selected: {_mapColorMode},
                onSelectionChanged: (s) =>
                    setState(() => _mapColorMode = s.first),
              ),
            ),
          ),
        ),
        if (selectedHealth != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: 38,
            child: Card(
              elevation: 5,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${selectedHealth.territory.number} · ${selectedHealth.territory.locality}',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          selectedHealth.activeCheckout != null
                              ? 'Com ${selectedHealth.currentHolderName ?? '-'} desde ${selectedHealth.activeCheckout!.start}'
                              : selectedHealth.healthStatus.label,
                          style: TextStyle(
                            fontSize: 12,
                            color: _statusColor(selectedHealth.healthStatus),
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 6,
                      children: [
                        FilledButton.icon(
                          icon: const Icon(Icons.edit_location_alt, size: 16),
                          label: const Text('Abrir & Editar Mapa'),
                          onPressed: () => HourglassGeoJsonMapDialog.show(
                            context,
                            selectedHealth.territory.id,
                          ),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(
                            Icons.picture_as_pdf_outlined,
                            size: 16,
                          ),
                          label: const Text('PDF'),
                          onPressed: _busyPdf
                              ? null
                              : () => _exportMapsBookletPdf(ws, [
                                  selectedHealth.territory,
                                ]),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () =>
                              setState(() => _selectedMapTerritoryId = null),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
