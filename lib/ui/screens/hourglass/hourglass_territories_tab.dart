import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../core/date_utils.dart';
import '../../../hourglass/hourglass_map_pdf_service.dart';
import '../../../hourglass/hourglass_map_projection.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../hourglass/hourglass_official_s13_pdf_service.dart';
import '../../../reports/binary_file_saver.dart';
import '../../../territory/geocoding_service.dart';
import '../../../territory/geolocation_helper.dart';
import '../../../territory/tile_cache/tile_cache_service.dart';
import '../../../ticuna/ticuna_unicode_helper.dart';
import '../../../ticuna/widgets/ticuna_diacritics_bar.dart';
import '../../providers.dart';
import '../../widgets/collapsible_filter_header.dart';
import 'hourglass_backdrop_manager_dialog.dart';
import 'hourglass_city_addresses_view.dart';
import 'hourglass_geojson_map_dialog.dart';
import 'hourglass_overview_fullscreen_screen.dart';
import 'hourglass_poster_export_dialog.dart';
import 'hourglass_s13_management_dialogs.dart';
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
  final Set<String> _excludedTags = <String>{};
  String? _addressTagFilter;
  String? _selectedRecordTag;
  bool _recordTagPendingOnly = false;
  HourglassS13SortField _sortBy = HourglassS13SortField.priorityNextToWork;

  static const List<String> _presetRecordTags = [
    'Campanha',
    'Celebração',
    'Congresso',
    'Visita do Viajante',
  ];
  bool _sortAscending = true;
  bool _closingCardExpanded = true;
  HourglassTerritoryHealthStatus? _statusFilter;
  bool _onlyMissingPolygon = false;
  bool _onlyWithAddresses = false;
  String _subView = 'cards'; // 'cards', 's13', 'map'
  String _mapColorMode = 'distinct'; // 'distinct', 'health', 'region'
  int? _closingServiceYear; // null = janela móvel 180d
  int? _s13ServiceYear; // null = ano de serviço corrente (quando !_s13AllYears)
  bool _s13AllYears = false;
  int? _selectedMapTerritoryId;
  bool _busyPdf = false;
  MapLayerStyle _overviewMapStyle = TileCacheService.instance.activeStyle;
  int? _mapDistanceMeters;
  int _overviewFitRevision = 0;

  @override
  void initState() {
    super.initState();
    _selectedTag = widget.initialTagFilter;
    Future<void>.microtask(() async {
      try {
        await ref
            .read(hourglassRepositoryProvider)
            .ensureTicunaCityCensusHistoryIfNeeded();
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao reconciliar histórico mensal do censo Cidade',
          e,
          st,
        );
      }
    });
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
    if (t.tagObjects.isNotEmpty) {
      return Color(t.tagObjects.first.resolvedColorInt);
    }
    return Color(HourglassTerritoryTag(name: t.locality).resolvedColorInt);
  }

  Widget _buildRecordTagPill(HourglassTerritoryTag tag) {
    final c = Color(tag.resolvedColorInt);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: c.withValues(alpha: 0.65), width: 0.7),
      ),
      child: Text(
        tag.displayName,
        style: TextStyle(fontSize: 9.8, fontWeight: FontWeight.w700, color: c),
      ),
    );
  }

  int? _resolveS13ServiceYear(HourglassWorkspace ws) {
    if (_s13AllYears) return null;
    final avail = ws.territoryServiceYearsAvailable;
    if (avail.isEmpty) return null;
    final candidate =
        _s13ServiceYear ?? HourglassWorkspace.serviceYearOfDate(DateTime.now());
    return avail.contains(candidate) ? candidate : avail.first;
  }

  Future<void> _exportOfficialS13Pdf(HourglassWorkspace ws) async {
    setState(() => _busyPdf = true);
    try {
      final sy = _resolveS13ServiceYear(ws);
      final bytes =
          await HourglassOfficialS13PdfService.generateOfficialS13Bytes(
            ws,
            tagFilter: _selectedTag,
            excludedTags: _excludedTags,
            serviceYear: sy,
          );
      final syPart = sy != null ? '_AS$sy' : '_todos_anos';
      final suffix = _selectedTag != null && _selectedTag!.isNotEmpty
          ? '_${_selectedTag!.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}'
          : '';
      final fileName = 'S-13-T_oficial$syPart$suffix.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Formulário Oficial S-13-T 01/22',
      );
      _showSnack('S-13-T Oficial "$fileName" gerado com sucesso!');
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar S-13-T Oficial PDF', e, st);
      _showSnack('Erro ao gerar S-13-T Oficial PDF: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyPdf = false);
    }
  }

  Future<void> _exportS13Pdf(HourglassWorkspace ws) async {
    setState(() => _busyPdf = true);
    try {
      final sy = _resolveS13ServiceYear(ws);
      final bytes = await HourglassMapPdfService.generateS13SheetPdfBytes(
        ws,
        tagFilter: _selectedTag,
        excludedTags: _excludedTags,
        addressTagFilter: _addressTagFilter,
        recordTagFilter: _selectedRecordTag,
        recordTagPendingOnly: _selectedRecordTag != null
            ? _recordTagPendingOnly
            : null,
        statusFilter: _statusFilter,
        searchQuery: _searchCtrl.text.trim(),
        sortBy: _sortBy,
        ascending: _sortAscending,
        serviceYear: sy,
      );
      final syPart = sy != null ? '_AS$sy' : '_todos_anos';
      final suffix = _selectedTag != null && _selectedTag!.isNotEmpty
          ? '_${_selectedTag!.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}'
          : '';
      final fileName = 'folha_s13$syPart$suffix.pdf';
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
        targetDistanceMeters: _mapDistanceMeters,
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
    DateTime? endDate;
    final selectedTags = <String>{};
    final customTagCtrl = TextEditingController();
    final tagOptions = <String>{
      ..._presetRecordTags,
      ...ws.availableTerritoryRecordTags,
    }.toList();

    var extraCustomTag = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => _DialogControllersScope(
        disposables: [customTagCtrl],
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              'Designar Território ${health.territory.number} (S-13)',
            ),
            content: SizedBox(
              width: 400,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                            child: Text(
                              p.fullName,
                              overflow: TextOverflow.ellipsis,
                            ),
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
                      subtitle: Text(AppDateUtils.formatDate(startDate)),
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
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.event_available_outlined),
                      title: const Text('Data de finalização (opcional)'),
                      subtitle: Text(
                        endDate != null
                            ? AppDateUtils.formatDate(endDate)
                            : 'Em campo (deixar em aberto)',
                      ),
                      trailing: endDate != null
                          ? IconButton(
                              tooltip: 'Limpar data de finalização',
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () => setDState(() => endDate = null),
                            )
                          : null,
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: dCtx,
                          initialDate: endDate ?? startDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2035),
                        );
                        if (picked != null) setDState(() => endDate = picked);
                      },
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Etiquetas da designação (opcional · ex.: Campanha):',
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
                        for (final tg in tagOptions)
                          FilterChip(
                            label: Text(tg),
                            selected: selectedTags.any(
                              (s) => s.toLowerCase() == tg.toLowerCase(),
                            ),
                            onSelected: (on) {
                              setDState(() {
                                selectedTags.removeWhere(
                                  (s) => s.toLowerCase() == tg.toLowerCase(),
                                );
                                if (on) selectedTags.add(tg);
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: customTagCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Outra etiqueta (opcional)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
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
                onPressed: () {
                  extraCustomTag = customTagCtrl.text.trim();
                  Navigator.pop(dCtx, true);
                },
                child: const Text('Confirmar Saída S-13'),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok == true) {
      if (extraCustomTag.isNotEmpty &&
          !selectedTags.any(
            (s) => s.toLowerCase() == extraCustomTag.toLowerCase(),
          )) {
        selectedTags.add(extraCustomTag);
      }
      await ref
          .read(hourglassRepositoryProvider)
          .checkoutTerritory(
            territoryId: health.territory.id,
            userId: selectedUserId,
            startDate: startDate,
            endDate: endDate,
            tags: selectedTags.toList(),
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
    final selectedTags = List<String>.from(rec.tags);
    final customTagCtrl = TextEditingController();
    final tagOptions = <String>{
      ..._presetRecordTags,
      ...ws.availableTerritoryRecordTags,
      ...rec.tags,
    }.toList();

    String fmtIso(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    var extraCustomTag = '';
    final action = await showDialog<String>(
      context: context,
      builder: (dCtx) => _DialogControllersScope(
        disposables: [customTagCtrl],
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text('Editar Registro S-13 — ${territory.number}'),
            content: SizedBox(
              width: 400,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DropdownButtonFormField<int>(
                      initialValue: pubs.any((p) => p.id == userId)
                          ? userId
                          : 0,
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
                            child: Text(
                              p.fullName,
                              overflow: TextOverflow.ellipsis,
                            ),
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
                      title: const Text(
                        'Território ainda em campo (em aberto)',
                      ),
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
                    const SizedBox(height: 8),
                    const Text(
                      'Etiquetas da designação (ex.: Campanha):',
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
                        for (final tg in tagOptions)
                          FilterChip(
                            label: Text(tg),
                            selected: selectedTags.any(
                              (s) => s.toLowerCase() == tg.toLowerCase(),
                            ),
                            onSelected: (on) {
                              setDState(() {
                                selectedTags.removeWhere(
                                  (s) => s.toLowerCase() == tg.toLowerCase(),
                                );
                                if (on) selectedTags.add(tg);
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: customTagCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nova etiqueta (opcional)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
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
                onPressed: () {
                  extraCustomTag = customTagCtrl.text.trim();
                  Navigator.pop(dCtx, 'save');
                },
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      ),
    );
    if (action == 'delete') {
      if (!mounted) return;
      final confirmDel = await showDialog<bool>(
        context: context,
        builder: (cCtx) => AlertDialog(
          title: const Text('Excluir registro S-13?'),
          content: Text(
            'Remover a saída de ${ws.resolvePersonName(rec.userId)} (${AppDateUtils.formatIsoToBr(rec.start)}) do cartão ${territory.number}?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(cCtx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.pop(cCtx, true),
              child: const Text('Confirmar Exclusão'),
            ),
          ],
        ),
      );
      if (confirmDel == true) {
        await ref
            .read(hourglassRepositoryProvider)
            .deleteTerritoryRecord(rec.id);
      }
    } else if (action == 'save') {
      if (extraCustomTag.isNotEmpty &&
          !selectedTags.any(
            (s) => s.toLowerCase() == extraCustomTag.toLowerCase(),
          )) {
        selectedTags.add(extraCustomTag);
      }
      final next = rec.copyWith(
        userId: userId,
        start: fmtIso(startDate),
        end: isOpen ? null : fmtIso(endDate ?? startDate),
        clearEnd: isOpen,
        tags: selectedTags,
      );
      await ref.read(hourglassRepositoryProvider).upsertTerritoryRecord(next);
    }
  }

  Future<void> _showS13HistorySheet(
    HourglassWorkspace ws,
    HourglassTerritoryHealth health,
  ) async {
    final recs =
        ws.territoryRecords
            .where((r) => r.territoryId == health.territory.id)
            .toList()
          ..sort((a, b) {
            final sa = a.startDate ?? DateTime(1900);
            final sb = b.startDate ?? DateTime(1900);
            final cmp = sb.compareTo(sa);
            return cmp != 0 ? cmp : b.id.compareTo(a.id);
          });

    await showDialog<void>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.assignment_outlined, color: AppTheme.primaryBlue),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Histórico S-13 · ${health.territory.number}',
                overflow: TextOverflow.ellipsis,
              ),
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
                Text(
                  'Toque no lápis para alterar dirigente, datas, status ou etiquetas, ou use os atalhos abaixo para copiar, colar ou apagar este cartão.',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.copy_rounded, size: 15),
                      label: const Text('Copiar'),
                      onPressed: () => showS13CopySheet(
                        dCtx,
                        ws: ws,
                        singleTerritory: health.territory,
                      ),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(
                        Icons.content_paste_go_rounded,
                        size: 15,
                      ),
                      label: const Text('Colar'),
                      onPressed: () async {
                        Navigator.pop(dCtx);
                        await showS13PasteDialog(
                          context,
                          ref,
                          ws: ws,
                          singleTerritory: health.territory,
                        );
                      },
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(
                        Icons.delete_sweep_outlined,
                        size: 15,
                        color: Colors.redAccent,
                      ),
                      label: const Text(
                        'Apagar tudo',
                        style: TextStyle(color: Colors.redAccent),
                      ),
                      onPressed: () async {
                        Navigator.pop(dCtx);
                        await showS13ClearConfirmDialog(
                          context,
                          ref,
                          ws: ws,
                          singleTerritory: health.territory,
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (recs.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Nenhum registro S-13 lançado neste cartão ainda.',
                    ),
                  )
                else
                  for (final r in recs)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        dense: true,
                        title: Text(
                          ws.resolvePersonName(r.userId),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${AppDateUtils.formatIsoToBr(r.start)} → ${r.isActiveCheckout ? 'Em campo (aberto)' : AppDateUtils.formatIsoToBr(r.end)}',
                              style: TextStyle(
                                fontSize: 12,
                                color: r.isActiveCheckout
                                    ? AppTheme.primaryBlue
                                    : null,
                              ),
                            ),
                            if (r.tagObjects.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 4,
                                runSpacing: 3,
                                children: [
                                  for (final t in r.tagObjects)
                                    _buildRecordTagPill(t),
                                ],
                              ),
                            ],
                          ],
                        ),
                        trailing: IconButton(
                          tooltip: 'Editar ou excluir este S-13',
                          icon: const Icon(Icons.edit_outlined, size: 20),
                          onPressed: () async {
                            Navigator.pop(dCtx);
                            await _showEditS13RecordDialog(
                              ws,
                              health.territory,
                              r,
                            );
                          },
                        ),
                        onTap: () async {
                          Navigator.pop(dCtx);
                          await _showEditS13RecordDialog(
                            ws,
                            health.territory,
                            r,
                          );
                        },
                      ),
                    ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Fechar'),
          ),
          if (!health.territory.disabled)
            FilledButton.tonalIcon(
              icon: const Icon(Icons.add, size: 17),
              label: const Text('Nova Saída S-13'),
              onPressed: () async {
                Navigator.pop(dCtx);
                await _showCheckoutDialog(ws, health);
              },
            ),
        ],
      ),
    );
  }

  Future<void> _showSmartNewAddressDialog(HourglassWorkspace ws) async {
    final activeTerritories = ws.territories.where((t) => !t.disabled).toList()
      ..sort(
        (a, b) => HourglassWorkspace.compareNaturalTerritoryNumber(
          a.number,
          b.number,
        ),
      );
    if (activeTerritories.isEmpty) {
      _showSnack(
        'Cadastre ou importe territórios antes de adicionar endereços.',
        isError: true,
      );
      return;
    }

    final line1Ctrl = TextEditingController();
    final line2Ctrl = TextEditingController();
    final cityCtrl = TextEditingController(text: 'Santo Antônio do Içá');
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final langCtrl = TextEditingController(text: 'Ticuna');
    final notesCtrl = TextEditingController();
    final latCtrl = TextEditingController();
    final lonCtrl = TextEditingController();

    var isDnc = false;
    var locating = false;
    var geocoding = false;
    var matches = <HourglassTerritoryMatch>[];
    int? manualTerritoryId = activeTerritories.first.id;
    String statusHint =
        'Informe a localização (GPS ou endereço) para o app sugerir o melhor cartão.';

    void recomputeMatches() {
      final lat = double.tryParse(latCtrl.text.trim().replaceAll(',', '.'));
      final lon = double.tryParse(lonCtrl.text.trim().replaceAll(',', '.'));
      if (lat != null && lon != null && lat.abs() <= 90 && lon.abs() <= 180) {
        matches = ws.recommendTerritoriesForLocation(
          latitude: lat,
          longitude: lon,
          limit: 5,
        );
        if (matches.isNotEmpty) {
          manualTerritoryId = matches.first.territory.id;
          statusHint =
              'Melhor cartão encontrado: ${matches.first.territory.number} (${matches.first.reasonLabel}).';
        } else {
          statusHint = 'Nenhum polígono/coordenada próximo encontrado — escolha um cartão manualmente.';
        }
      } else {
        matches = const [];
      }
    }

    var draftLine1 = '';
    var draftLine2 = '';
    var draftCity = 'Santo Antônio do Içá';
    var draftName = '';
    var draftPhone = '';
    var draftLang = 'Ticuna';
    var draftNotes = '';
    var draftLat = '';
    var draftLon = '';

    void captureDraft() {
      draftLine1 = line1Ctrl.text.trim();
      draftLine2 = line2Ctrl.text.trim();
      draftCity = cityCtrl.text.trim();
      draftName = nameCtrl.text.trim();
      draftPhone = phoneCtrl.text.trim();
      draftLang = langCtrl.text.trim();
      draftNotes = notesCtrl.text.trim();
      draftLat = latCtrl.text.trim();
      draftLon = lonCtrl.text.trim();
    }

    final saveMode = await showDialog<String>(
      context: context,
      builder: (dCtx) => _DialogControllersScope(
        disposables: [
          line1Ctrl,
          line2Ctrl,
          cityCtrl,
          nameCtrl,
          phoneCtrl,
          langCtrl,
          notesCtrl,
          latCtrl,
          lonCtrl,
        ],
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) {
            final bestMatch = matches.isNotEmpty ? matches.first : null;
            final chosenTerritory =
                activeTerritories
                    .where((t) => t.id == manualTerritoryId)
                    .firstOrNull ??
                activeTerritories.first;
            final usesSuggested =
                bestMatch != null &&
                bestMatch.territory.id == chosenTerritory.id;

            return AlertDialog(
              title: const Row(
                children: [
                  Icon(Icons.add_location_alt, color: Color(0xFF0D9488)),
                  SizedBox(width: 8),
                  Expanded(child: Text('Cadastrar Novo Endereço + Sugestão')),
                ],
              ),
              content: SizedBox(
                width: 470,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: line1Ctrl,
                        decoration: const InputDecoration(
                          labelText: 'Rua / Endereço *',
                          hintText: 'Ex.: Rua Principal, 145',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: line2Ctrl,
                              decoration: const InputDecoration(
                                labelText: 'Complemento / Ref.',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: cityCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Cidade / Bairro',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            icon: locating
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.my_location, size: 16),
                            label: const Text('Usar Meu GPS'),
                            onPressed: locating
                                ? null
                                : () async {
                                    setDState(() => locating = true);
                                    final res =
                                        await GeolocationHelper.getCurrentLocationWithStatus();
                                    if (!dCtx.mounted) return;
                                    setDState(() {
                                      locating = false;
                                      if (res.isSuccess) {
                                        latCtrl.text = res.coordinates!.latitude
                                            .toStringAsFixed(6);
                                        lonCtrl.text = res
                                            .coordinates!
                                            .longitude
                                            .toStringAsFixed(6);
                                        recomputeMatches();
                                      } else {
                                        statusHint = res.userMessage;
                                      }
                                    });
                                    if (res.isSuccess &&
                                        line1Ctrl.text.trim().isEmpty) {
                                      final db = ref.read(databaseProvider);
                                      final rev =
                                          await GeocodingService.reverseGeocode(
                                            res.coordinates!.latitude,
                                            res.coordinates!.longitude,
                                            db: db,
                                          );
                                      if (dCtx.mounted && rev != null) {
                                        setDState(() {
                                          if (line1Ctrl.text.trim().isEmpty &&
                                              rev.streetAndNumber
                                                  .trim()
                                                  .isNotEmpty) {
                                            line1Ctrl.text = rev.streetAndNumber
                                                .trim();
                                          }
                                          if (rev.city != null &&
                                              rev.city!.trim().isNotEmpty) {
                                            cityCtrl.text = rev.city!.trim();
                                          }
                                        });
                                      }
                                    }
                                  },
                          ),
                          OutlinedButton.icon(
                            icon: geocoding
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.search_outlined, size: 16),
                            label: const Text('Localizar Rua'),
                            onPressed: geocoding
                                ? null
                                : () async {
                                    final query = [
                                      line1Ctrl.text.trim(),
                                      cityCtrl.text.trim(),
                                      'AM, Brasil',
                                    ].where((s) => s.isNotEmpty).join(', ');
                                    if (query.trim().isEmpty) return;
                                    setDState(() => geocoding = true);
                                    final db = ref.read(databaseProvider);
                                    final geo =
                                        await GeocodingService.geocodeAddress(
                                          query,
                                          db: db,
                                        );
                                    if (!dCtx.mounted) return;
                                    setDState(() {
                                      geocoding = false;
                                      if (geo != null) {
                                        latCtrl.text = geo.latitude
                                            .toStringAsFixed(6);
                                        lonCtrl.text = geo.longitude
                                            .toStringAsFixed(6);
                                        recomputeMatches();
                                      } else {
                                        statusHint = 'Endereço não localizado no mapa — use GPS ou informe Lat/Lon manualmente.';
                                      }
                                    });
                                  },
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: latCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    signed: true,
                                    decimal: true,
                                  ),
                              onChanged: (_) => setDState(recomputeMatches),
                              decoration: const InputDecoration(
                                labelText: 'Latitude',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: lonCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    signed: true,
                                    decimal: true,
                                  ),
                              onChanged: (_) => setDState(recomputeMatches),
                              decoration: const InputDecoration(
                                labelText: 'Longitude',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: bestMatch != null
                              ? const Color(0xFF0D9488).withValues(alpha: 0.12)
                              : Colors.grey.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: bestMatch != null
                                ? const Color(0xFF0D9488).withValues(alpha: 0.6)
                                : Theme.of(dCtx).dividerColor,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              bestMatch != null
                                  ? 'Sugestão automática: ${bestMatch.territory.number}${bestMatch.territory.locality.isNotEmpty ? ' · ${bestMatch.territory.locality}' : ''}'
                                  : 'Sugestão de Cartão por Localização',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12.5,
                                color: bestMatch != null
                                    ? const Color(0xFF0F766E)
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              statusHint,
                              style: const TextStyle(fontSize: 11.8),
                            ),
                            if (matches.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  for (final m in matches)
                                    ChoiceChip(
                                      label: Text(
                                        '${m.territory.number} · ${m.isInsidePolygon ? 'Dentro' : '${m.distanceMeters.round()}m'}',
                                        style: const TextStyle(fontSize: 11.5),
                                      ),
                                      selected:
                                          manualTerritoryId == m.territory.id,
                                      onSelected: (_) => setDState(
                                        () =>
                                            manualTerritoryId = m.territory.id,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<int>(
                        initialValue: chosenTerritory.id,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Ou selecione outro cartão manualmente',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final t in activeTerritories)
                            DropdownMenuItem(
                              value: t.id,
                              child: Text(
                                '${t.number}${t.locality.isNotEmpty ? ' — ${t.locality}' : ''}${t.tags.isNotEmpty ? ' (${t.tags.first})' : ''}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) setDState(() => manualTerritoryId = v);
                        },
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: nameCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Morador / Contato',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: langCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Idioma',
                                isDense: true,
                                border: OutlineInputBorder(),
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
                              controller: phoneCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Telefone',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SwitchListTile.adaptive(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: const Text(
                                'Não bater',
                                style: TextStyle(fontSize: 12.5),
                              ),
                              value: isDnc,
                              onChanged: (v) => setDState(() => isDnc = v),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: notesCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Observações',
                          isDense: true,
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
                if (bestMatch != null && !usesSuggested)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.auto_awesome, size: 16),
                    label: Text(
                      'Inserir na sugestão (${bestMatch.territory.number})',
                    ),
                    onPressed: () {
                      captureDraft();
                      Navigator.pop(dCtx, 'suggested');
                    },
                  ),
                FilledButton.icon(
                  icon: Icon(
                    usesSuggested ? Icons.auto_awesome : Icons.add_home_work,
                    size: 16,
                  ),
                  label: Text(
                    usesSuggested
                        ? 'Inserir na sugestão (${bestMatch.territory.number})'
                        : 'Inserir em ${chosenTerritory.number}',
                  ),
                  onPressed: () {
                    captureDraft();
                    Navigator.pop(dCtx, 'chosen');
                  },
                ),
              ],
            );
          },
        ),
      ),
    );

    if (saveMode == null) return;
    if (draftLine1.isEmpty && draftName.isEmpty && draftNotes.isEmpty) {
      _showSnack(
        'Informe pelo menos a rua ou descrição do endereço.',
        isError: true,
      );
      return;
    }

    final targetTid = (saveMode == 'suggested' && matches.isNotEmpty)
        ? matches.first.territory.id
        : (manualTerritoryId ?? activeTerritories.first.id);
    final targetT = activeTerritories.firstWhere((t) => t.id == targetTid);
    final maxSort = ws.territoryAddresses
        .where((a) => a.territoryId == targetTid)
        .fold<int>(0, (prev, e) => e.sortOrder > prev ? e.sortOrder : prev);

    final lat = double.tryParse(draftLat.replaceAll(',', '.'));
    final lon = double.tryParse(draftLon.replaceAll(',', '.'));

    final nextAddr = HourglassTerritoryAddress(
      id: 0,
      territoryId: targetTid,
      sortOrder: maxSort + 1,
      line1: draftLine1,
      line2: draftLine2,
      city: draftCity,
      name: draftName,
      phone: draftPhone,
      lang: draftLang,
      notes: draftNotes,
      dnc: isDnc,
      latitude: lat,
      longitude: lon,
      raw: HourglassTerritoryAddress.stampAddedRaw(const {}, DateTime.now()),
    );
    await ref
        .read(hourglassRepositoryProvider)
        .upsertTerritoryAddress(nextAddr);
    _showSnack(
      'Endereço inserido no cartão ${targetT.number} e agendado para sincronização!',
    );
  }

  Future<void> _showExcludeTagsPicker(
    List<HourglassTerritoryTag> tagObjects,
  ) async {
    final draft = Set<String>.from(_excludedTags);
    final applied = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) => AlertDialog(
          title: const Text('Ocultar cartões com etiquetas'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Útil para esconder regiões (ex.: Comunidades) ao filtrar cartões nunca trabalhados.',
                    style: TextStyle(fontSize: 12.5),
                  ),
                  const SizedBox(height: 8),
                  for (final tag in tagObjects)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      secondary: CircleAvatar(
                        radius: 8,
                        backgroundColor: Color(tag.resolvedColorInt),
                      ),
                      title: Text(tag.displayName),
                      value: draft.any(
                        (e) => e.toLowerCase() == tag.displayName.toLowerCase(),
                      ),
                      onChanged: (checked) => setDState(() {
                        draft.removeWhere(
                          (e) =>
                              e.toLowerCase() == tag.displayName.toLowerCase(),
                        );
                        if (checked == true) {
                          draft.add(tag.displayName);
                        }
                      }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                setDState(draft.clear);
              },
              child: const Text('Limpar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Aplicar'),
            ),
          ],
        ),
      ),
    );
    if (applied == true && mounted) {
      setState(() {
        _excludedTags
          ..clear()
          ..addAll(draft);
      });
    }
  }

  Future<void> _showTagManagerDialog(HourglassWorkspace ws) async {
    Future<void> createNewTagDialog() async {
      final nameCtrl = TextEditingController();
      var colorKey = 'info';
      final chosenIds = <int>{};
      final sortedTerritories = List<HourglassTerritory>.from(ws.territories)
        ..sort(
          (a, b) => HourglassWorkspace.compareNaturalTerritoryNumber(
            a.number,
            b.number,
          ),
        );
      var terrQuery = '';
      try {
        final ok = await showDialog<bool>(
          context: context,
          builder: (dCtx) => StatefulBuilder(
            builder: (dCtx, setDState) {
              final matches = sortedTerritories.where((t) {
                final q = terrQuery.trim().toLowerCase();
                if (q.isEmpty) return true;
                return t.number.toLowerCase().contains(q) ||
                    t.locality.toLowerCase().contains(q);
              }).toList();
              return AlertDialog(
                title: const Text('Nova Etiqueta de Cartão'),
                content: SizedBox(
                  width: 420,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: nameCtrl,
                          autofocus: true,
                          decoration: const InputDecoration(
                            labelText: 'Nome da etiqueta (ex: Comunidades, Zona Norte)',
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Cor da etiqueta:',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final entry
                                in HourglassTerritoryTag
                                    .semanticColorPalette
                                    .entries)
                              InkWell(
                                borderRadius: BorderRadius.circular(999),
                                onTap: () =>
                                    setDState(() => colorKey = entry.key),
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: Color(entry.value),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: colorKey == entry.key
                                          ? Colors.black
                                          : Colors.white,
                                      width: colorKey == entry.key ? 3 : 1,
                                    ),
                                  ),
                                  child: colorKey == entry.key
                                      ? const Icon(
                                          Icons.check,
                                          color: Colors.white,
                                          size: 16,
                                        )
                                      : null,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          onChanged: (v) => setDState(() => terrQuery = v),
                          decoration: const InputDecoration(
                            hintText: 'Vincular cartões agora (opcional)...',
                            prefixIcon: Icon(Icons.search, size: 17),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 6),
                        SizedBox(
                          height: 180,
                          child: ListView.builder(
                            itemCount: matches.length,
                            itemBuilder: (_, idx) {
                              final t = matches[idx];
                              return CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  '${t.number} — ${t.locality.isEmpty ? 'Sem setor' : t.locality}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                value: chosenIds.contains(t.id),
                                onChanged: (sel) => setDState(() {
                                  if (sel == true) {
                                    chosenIds.add(t.id);
                                  } else {
                                    chosenIds.remove(t.id);
                                  }
                                }),
                              );
                            },
                          ),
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
                    onPressed: () => Navigator.pop(dCtx, true),
                    child: const Text('Criar Etiqueta'),
                  ),
                ],
              );
            },
          ),
        );
        if (ok == true && nameCtrl.text.trim().isNotEmpty) {
          await ref
              .read(hourglassRepositoryProvider)
              .createAndAssignTerritoryTag(
                name: nameCtrl.text.trim(),
                color: colorKey,
                territoryIds: chosenIds.toList(),
              );
          _showSnack('Etiqueta "${nameCtrl.text.trim()}" criada!');
        }
      } finally {
        nameCtrl.dispose();
      }
    }

    Future<void> editExistingTagDialog(HourglassTerritoryTag tag) async {
      final nameCtrl = TextEditingController(text: tag.displayName);
      var colorKey =
          HourglassTerritoryTag.semanticColorPalette.containsKey(
            tag.color.toLowerCase(),
          )
          ? tag.color.toLowerCase()
          : 'info';
      try {
        final ok = await showDialog<bool>(
          context: context,
          builder: (dCtx) => StatefulBuilder(
            builder: (dCtx, setDState) => AlertDialog(
              title: Text('Editar Etiqueta — ${tag.displayName}'),
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nome da etiqueta',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final entry
                            in HourglassTerritoryTag
                                .semanticColorPalette
                                .entries)
                          InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => setDState(() => colorKey = entry.key),
                            child: Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: Color(entry.value),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: colorKey == entry.key
                                      ? Colors.black
                                      : Colors.white,
                                  width: colorKey == entry.key ? 3 : 1,
                                ),
                              ),
                              child: colorKey == entry.key
                                  ? const Icon(
                                      Icons.check,
                                      color: Colors.white,
                                      size: 16,
                                    )
                                  : null,
                            ),
                          ),
                      ],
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
        final nextName = nameCtrl.text.trim();
        if (ok == true && nextName.isNotEmpty) {
          await ref
              .read(hourglassRepositoryProvider)
              .renameOrRecolorTerritoryTag(
                oldName: tag.displayName,
                newName: nextName,
                newColor: colorKey,
              );
          if (_selectedTag?.toLowerCase() == tag.displayName.toLowerCase()) {
            setState(() => _selectedTag = nextName);
          }
          _showSnack('Etiqueta "$nextName" atualizada!');
        }
      } finally {
        nameCtrl.dispose();
      }
    }

    Future<void> batchAssignTagDialog(HourglassTerritoryTag tag) async {
      final latestWs = ref.read(hourglassWorkspaceStreamProvider).value ?? ws;
      final sorted = List<HourglassTerritory>.from(latestWs.territories)
        ..sort(
          (a, b) => HourglassWorkspace.compareNaturalTerritoryNumber(
            a.number,
            b.number,
          ),
        );
      final initialAssigned = {
        for (final t in sorted)
          if (t.hasTag(tag.displayName)) t.id,
      };
      final currentAssigned = Set<int>.from(initialAssigned);
      var query = '';
      final saved = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) {
            final q = query.trim().toLowerCase();
            final matches = sorted.where((t) {
              if (q.isEmpty) return true;
              return t.number.toLowerCase().contains(q) ||
                  t.locality.toLowerCase().contains(q);
            }).toList();
            return AlertDialog(
              title: Text('Cartões com "${tag.displayName}"'),
              content: SizedBox(
                width: 420,
                height: 380,
                child: Column(
                  children: [
                    TextField(
                      onChanged: (v) => setDState(() => query = v),
                      decoration: const InputDecoration(
                        hintText: 'Filtrar cartões...',
                        prefixIcon: Icon(Icons.search, size: 17),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: ListView.builder(
                        itemCount: matches.length,
                        itemBuilder: (_, idx) {
                          final t = matches[idx];
                          return CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '${t.number} — ${t.locality.isEmpty ? 'Sem setor' : t.locality}',
                            ),
                            value: currentAssigned.contains(t.id),
                            onChanged: (sel) => setDState(() {
                              if (sel == true) {
                                currentAssigned.add(t.id);
                              } else {
                                currentAssigned.remove(t.id);
                              }
                            }),
                          );
                        },
                      ),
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
                  child: const Text('Aplicar Lote'),
                ),
              ],
            );
          },
        ),
      );
      if (saved != true) return;
      final repo = ref.read(hourglassRepositoryProvider);
      var changed = 0;
      for (final t in sorted) {
        final was = initialAssigned.contains(t.id);
        final nowHas = currentAssigned.contains(t.id);
        if (was == nowHas) continue;
        final nextObjs = List<HourglassTerritoryTag>.from(t.tagObjects);
        if (nowHas) {
          nextObjs.add(tag);
        } else {
          nextObjs.removeWhere(
            (e) => e.displayName.toLowerCase() == tag.displayName.toLowerCase(),
          );
        }
        await repo.updateTerritoryTags(territoryId: t.id, tagObjects: nextObjs);
        changed++;
      }
      _showSnack('$changed cartão(ões) atualizados para "${tag.displayName}".');
    }

    await showDialog<void>(
      context: context,
      builder: (dCtx) => Consumer(
        builder: (dCtx, modalRef, _) {
          final liveWs =
              modalRef.watch(hourglassWorkspaceStreamProvider).value ?? ws;
          final tagObjs = liveWs.availableTerritoryTagObjects;
          return AlertDialog(
            title: Row(
              children: [
                const Expanded(
                  child: Text('Gerenciador de Etiquetas (Territórios)'),
                ),
                FilledButton.icon(
                  onPressed: createNewTagDialog,
                  icon: const Icon(Icons.add, size: 17),
                  label: const Text('Nova'),
                ),
              ],
            ),
            content: SizedBox(
              width: 480,
              height: 360,
              child: tagObjs.isEmpty
                  ? const Center(
                      child: Text(
                        'Nenhuma etiqueta cadastrada ainda. Clique em "Nova" para criar.',
                      ),
                    )
                  : ListView.separated(
                      itemCount: tagObjs.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, idx) {
                        final tag = tagObjs[idx];
                        final count = liveWs.territories
                            .where((t) => t.hasTag(tag.displayName))
                            .length;
                        return ListTile(
                          dense: true,
                          leading: CircleAvatar(
                            radius: 12,
                            backgroundColor: Color(tag.resolvedColorInt),
                          ),
                          title: Text(
                            tag.displayName,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text('$count território(s)'),
                          trailing: Wrap(
                            spacing: 2,
                            children: [
                              IconButton(
                                tooltip: 'Atribuir cartões em lote',
                                icon: const Icon(
                                  Icons.checklist_rtl_outlined,
                                  size: 19,
                                ),
                                onPressed: () => batchAssignTagDialog(tag),
                              ),
                              IconButton(
                                tooltip: 'Renomear ou mudar cor',
                                icon: const Icon(Icons.edit_outlined, size: 19),
                                onPressed: () => editExistingTagDialog(tag),
                              ),
                              IconButton(
                                tooltip: 'Excluir etiqueta',
                                icon: const Icon(
                                  Icons.delete_outline,
                                  color: Colors.redAccent,
                                  size: 19,
                                ),
                                onPressed: () async {
                                  final ok = await showDialog<bool>(
                                    context: dCtx,
                                    builder: (cCtx) => AlertDialog(
                                      title: Text(
                                        'Remover "${tag.displayName}"?',
                                      ),
                                      content: Text(
                                        'Esta etiqueta será removida de $count território(s), sem excluir os cartões nem o histórico S-13.',
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(cCtx, false),
                                          child: const Text('Cancelar'),
                                        ),
                                        FilledButton(
                                          style: FilledButton.styleFrom(
                                            backgroundColor: Colors.redAccent,
                                          ),
                                          onPressed: () =>
                                              Navigator.pop(cCtx, true),
                                          child: const Text('Remover'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (ok == true) {
                                    await ref
                                        .read(hourglassRepositoryProvider)
                                        .deleteTerritoryTag(tag.displayName);
                                    if (mounted) {
                                      setState(() {
                                        if (_selectedTag?.toLowerCase() ==
                                            tag.displayName.toLowerCase()) {
                                          _selectedTag = null;
                                        }
                                        _excludedTags.removeWhere(
                                          (e) =>
                                              e.toLowerCase() ==
                                              tag.displayName.toLowerCase(),
                                        );
                                      });
                                    }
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
                onPressed: () => Navigator.pop(dCtx),
                child: const Text('Fechar'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showAddEditTerritoryDialog(
    HourglassWorkspace ws, {
    HourglassTerritory? existing,
  }) async {
    final numberCtrl = TextEditingController(text: existing?.number ?? '');
    final localityCtrl = TextEditingController(text: existing?.locality ?? '');
    final meetingPtCtrl = TextEditingController(
      text: existing?.meetingPointPt ?? '',
    );
    final meetingTicCtrl = TextEditingController(
      text: existing?.meetingPointTicuna ?? '',
    );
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
                      controller: meetingPtCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Local da saída de campo (Português)',
                        hintText: 'Ex.: Salão do Reino, Casa do Eduardo...',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: meetingTicCtrl,
                      style: TicunaUnicodeHelper.textStyle(),
                      inputFormatters: const [TicunaInputFormatter()],
                      decoration: const InputDecoration(
                        labelText: 'Local da saída de campo (Ticuna)',
                        hintText: 'Ex.: Ngutaque\'epataü̃wa, Eduardopatawa...',
                      ),
                    ),
                    const SizedBox(height: 6),
                    TicunaDiacriticsBar(
                      controller: meetingTicCtrl,
                      compact: true,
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
            meetingPointPt: meetingPtCtrl.text.trim(),
            meetingPointTicuna: TicunaUnicodeHelper.normalize(
              meetingTicCtrl.text.trim(),
            ),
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
      meetingPtCtrl.dispose();
      meetingTicCtrl.dispose();
      notesCtrl.dispose();
      customTagCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final allHealth = HourglassWorkspace.sortTerritoryHealthList(
      ws.buildTerritoryHealthList(),
      sortBy: _sortBy,
      ascending: _sortAscending,
    );
    final tagObjects = ws.availableTerritoryTagObjects;
    final recordTagObjects = ws.availableTerritoryRecordTagObjects;
    final cityCensus = ws.buildCityAddressCensusStats();
    final addressTagOptions = ws.availableAddressTags;
    final addrsByTid = <int, List<HourglassTerritoryAddress>>{};
    for (final a in ws.territoryAddresses) {
      addrsByTid.putIfAbsent(a.territoryId, () => []).add(a);
    }
    final recsByTid = <int, List<HourglassTerritoryRecord>>{};
    for (final r in ws.territoryRecords) {
      recsByTid.putIfAbsent(r.territoryId, () => []).add(r);
    }

    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = allHealth.where((h) {
      if (_selectedTag != null && !h.territory.hasTag(_selectedTag!)) {
        return false;
      }
      if (_excludedTags.any((ex) => h.territory.hasTag(ex))) {
        return false;
      }
      if (_statusFilter != null && h.healthStatus != _statusFilter) {
        return false;
      }
      if (_onlyMissingPolygon && h.territory.extractPolygons().isNotEmpty) {
        return false;
      }
      if (_onlyWithAddresses && h.addressCount == 0) return false;
      final addrs = addrsByTid[h.territory.id] ?? const [];
      if (_addressTagFilter != null &&
          !addrs.any((a) => a.hasTag(_addressTagFilter!))) {
        return false;
      }
      final recs = recsByTid[h.territory.id] ?? const [];
      if (_selectedRecordTag != null) {
        final hasRecTag = recs.any((r) => r.hasTag(_selectedRecordTag!));
        if (_recordTagPendingOnly && (hasRecTag || h.territory.disabled)) {
          return false;
        }
        if (!_recordTagPendingOnly && !hasRecTag) {
          return false;
        }
      }
      if (q.isEmpty) return true;
      return h.territory.number.toLowerCase().contains(q) ||
          h.territory.locality.toLowerCase().contains(q) ||
          h.territory.notes.toLowerCase().contains(q) ||
          h.territory.tags.any((tg) => tg.toLowerCase().contains(q)) ||
          (h.currentHolderName?.toLowerCase().contains(q) ?? false) ||
          (h.lastHolderName?.toLowerCase().contains(q) ?? false) ||
          recs.any((r) => r.tags.any((rt) => rt.toLowerCase().contains(q))) ||
          addrs.any(
            (a) =>
                a.displayTitle.toLowerCase().contains(q) ||
                a.notes.toLowerCase().contains(q) ||
                a.name.toLowerCase().contains(q) ||
                a.city.toLowerCase().contains(q) ||
                a.tags.any((tg) => tg.toLowerCase().contains(q)),
          );
    }).toList();

    final suggestions = HourglassWorkspace.sortTerritoryHealthList(
      filtered
          .where(
            (h) =>
                h.healthStatus != HourglassTerritoryHealthStatus.disabled &&
                h.healthStatus != HourglassTerritoryHealthStatus.assigned,
          )
          .toList(),
      sortBy: HourglassS13SortField.priorityNextToWork,
      ascending: true,
    );

    return CollapsibleFilterHeader(
      hasActiveFilters:
          _searchCtrl.text.isNotEmpty ||
          _selectedTag != null ||
          _statusFilter != null ||
          _onlyMissingPolygon ||
          _onlyWithAddresses ||
          _addressTagFilter != null,
      header: Column(
        mainAxisSize: MainAxisSize.min,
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
                      hintText: 'Buscar código, bairro, região, endereço, etiqueta ou dirigente...',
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
                FilledButton.tonalIcon(
                  onPressed: () => _showSmartNewAddressDialog(ws),
                  icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                  label: const Text('End.'),
                ),
                const SizedBox(width: 6),
                FilledButton.icon(
                  onPressed: () => _showAddEditTerritoryDialog(ws),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Novo'),
                ),
              ],
            ),
          ),
          // Filtros por Tags/Regiões + Gerenciador de Etiquetas + Exclusão ("Sem: ...")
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
                for (final tagObj in tagObjects) ...[
                  ChoiceChip(
                    avatar: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: Color(tagObj.resolvedColorInt),
                        shape: BoxShape.circle,
                      ),
                    ),
                    label: Text(
                      '${tagObj.displayName} (${allHealth.where((h) => h.territory.hasTag(tagObj.displayName)).length})',
                    ),
                    selected:
                        _selectedTag?.toLowerCase() ==
                        tagObj.displayName.toLowerCase(),
                    onSelected: (_) => setState(() {
                      _selectedTag =
                          _selectedTag?.toLowerCase() ==
                              tagObj.displayName.toLowerCase()
                          ? null
                          : tagObj.displayName;
                    }),
                  ),
                  const SizedBox(width: 6),
                ],
                if (tagObjects.isNotEmpty) ...[
                  ActionChip(
                    avatar: Icon(
                      Icons.filter_alt_off_outlined,
                      size: 15,
                      color: _excludedTags.isNotEmpty
                          ? Colors.deepOrange
                          : null,
                    ),
                    label: Text(
                      _excludedTags.isEmpty
                          ? 'Ocultar etiquetas'
                          : 'Ocultando (${_excludedTags.length})',
                    ),
                    onPressed: () => _showExcludeTagsPicker(tagObjects),
                  ),
                  const SizedBox(width: 6),
                ],
                for (final ex in _excludedTags) ...[
                  InputChip(
                    label: Text('Sem: $ex'),
                    onDeleted: () => setState(() => _excludedTags.remove(ex)),
                  ),
                  const SizedBox(width: 6),
                ],
                ActionChip(
                  avatar: const Icon(Icons.label_outline, size: 15),
                  label: const Text('Etiquetas'),
                  onPressed: () => _showTagManagerDialog(ws),
                ),
                const SizedBox(width: 6),
                ActionChip(
                  avatar: const Icon(Icons.location_city_outlined, size: 15),
                  label: Text(
                    'Censo Cidade: ${cityCensus.cityTotalAddresses} (+${cityCensus.cityNewCurrentMonthCount}/mês)',
                  ),
                  onPressed: () =>
                      _showCityCensusProgressDialog(ws, cityCensus),
                ),
              ],
            ),
          ),
          // Filtros por Status S-13, Geometria & Etiquetas de Endereço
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
                      !_onlyWithAddresses &&
                      _addressTagFilter == null,
                  onSelected: (_) => setState(() {
                    _statusFilter = null;
                    _onlyMissingPolygon = false;
                    _onlyWithAddresses = false;
                    _addressTagFilter = null;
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
                for (final addrTag in addressTagOptions) ...[
                  const SizedBox(width: 6),
                  ChoiceChip(
                    avatar: const Icon(Icons.home_outlined, size: 14),
                    label: Text('End: $addrTag'),
                    selected:
                        _addressTagFilter?.toLowerCase() ==
                        addrTag.toLowerCase(),
                    onSelected: (sel) => setState(
                      () => _addressTagFilter = sel ? addrTag : null,
                    ),
                  ),
                ],
                for (final recTag in recordTagObjects) ...[
                  const SizedBox(width: 6),
                  ChoiceChip(
                    avatar: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: Color(recTag.resolvedColorInt),
                        shape: BoxShape.circle,
                      ),
                    ),
                    label: Text('S-13: ${recTag.displayName}'),
                    selected:
                        _selectedRecordTag?.toLowerCase() ==
                        recTag.displayName.toLowerCase(),
                    onSelected: (sel) => setState(() {
                      _selectedRecordTag = sel ? recTag.displayName : null;
                      if (!sel) _recordTagPendingOnly = false;
                    }),
                  ),
                ],
                if (_selectedRecordTag != null) ...[
                  const SizedBox(width: 6),
                  FilterChip(
                    avatar: Icon(
                      _recordTagPendingOnly
                          ? Icons.pending_actions
                          : Icons.check_circle_outline,
                      size: 15,
                    ),
                    label: Text(
                      _recordTagPendingOnly
                          ? 'Faltam ($_selectedRecordTag)'
                          : 'Feitos ($_selectedRecordTag)',
                    ),
                    selected: _recordTagPendingOnly,
                    onSelected: (v) =>
                        setState(() => _recordTagPendingOnly = v),
                  ),
                ],
              ],
            ),
          ),
          // Barra de Ordenação S-13 (Prioridade, Código, Localidade, Data, Dirigente...) + Sub-visões + PDFs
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
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    segments: const [
                      ButtonSegment(value: 'cards', label: Text('Cartões')),
                      ButtonSegment(
                        value: 'addresses',
                        label: Text('Endereços'),
                      ),
                      ButtonSegment(
                        value: 's13',
                        label: Text('Folha S-13 & Fechamento'),
                      ),
                      ButtonSegment(value: 'map', label: Text('Mapa Geral')),
                    ],
                    selected: {_subView},
                    onSelectionChanged: (s) =>
                        setState(() => _subView = s.first),
                  ),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Theme.of(context).dividerColor,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: DropdownButton<HourglassS13SortField>(
                        value: _sortBy,
                        isDense: true,
                        underline: const SizedBox.shrink(),
                        items: [
                          for (final f in HourglassS13SortField.values)
                            DropdownMenuItem(
                              value: f,
                              child: Text(
                                'Ordem: ${f.label}',
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setState(() => _sortBy = v);
                          }
                        },
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Theme.of(context).dividerColor,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: DropdownButton<int?>(
                        value: _resolveS13ServiceYear(ws),
                        isDense: true,
                        underline: const SizedBox.shrink(),
                        items: [
                          for (final sy in ws.territoryServiceYearsAvailable)
                            DropdownMenuItem<int?>(
                              value: sy,
                              child: Text(
                                'S-13: AS $sy',
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ),
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text(
                              'S-13: Todos',
                              style: TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ],
                        onChanged: (v) => setState(() {
                          if (v == null) {
                            _s13AllYears = true;
                          } else {
                            _s13AllYears = false;
                            _s13ServiceYear = v;
                          }
                        }),
                      ),
                    ),
                    ActionChip(
                      avatar: Icon(
                        _sortAscending
                            ? Icons.arrow_upward
                            : Icons.arrow_downward,
                        size: 15,
                      ),
                      label: Text(_sortAscending ? 'ASC' : 'DESC'),
                      onPressed: () =>
                          setState(() => _sortAscending = !_sortAscending),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.assignment_outlined, size: 16),
                      label: const Text('PDF S-13'),
                      onPressed: _busyPdf ? null : () => _exportS13Pdf(ws),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('btn_export_s13_official'),
                      icon: const Icon(Icons.description_outlined, size: 16),
                      label: const Text('S-13 Oficial'),
                      onPressed: _busyPdf
                          ? null
                          : () => _exportOfficialS13Pdf(ws),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Theme.of(context).dividerColor,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: DropdownButton<int?>(
                        value: _mapDistanceMeters,
                        isDense: true,
                        underline: const SizedBox.shrink(),
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text(
                              'Zoom PDF: Auto',
                              style: TextStyle(fontSize: 12.5),
                            ),
                          ),
                          for (final m
                              in HourglassMapProjection.scaleDistancePresets)
                            DropdownMenuItem<int?>(
                              value: m,
                              child: Text(
                                'Zoom PDF: $m m',
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ),
                        ],
                        onChanged: (v) =>
                            setState(() => _mapDistanceMeters = v),
                      ),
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
        ],
      ),
      child: switch (_subView) {
        'addresses' => HourglassCityAddressesView(workspace: ws),
        's13' => _buildS13AndClosingView(ws, filtered),
        'map' => _buildUnifiedOverviewMap(ws, filtered, addrsByTid),
        _ => _buildCardsView(ws, filtered, suggestions),
      },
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
                                          for (final tagObj
                                              in h.territory.tagObjects)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 1.5,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: Color(
                                                  tagObj.resolvedColorInt,
                                                ).withValues(alpha: 0.14),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                tagObj.displayName,
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: Color(
                                                    tagObj.resolvedColorInt,
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      if (HourglassWorkspace.isCityTerritory(
                                            h.territory,
                                          ) &&
                                          h.activeCheckout != null) ...[
                                        () {
                                          final tAddrs = ws.territoryAddresses
                                              .where(
                                                (a) =>
                                                    a.territoryId ==
                                                    h.territory.id,
                                              )
                                              .toList();
                                          final nonDnc = tAddrs
                                              .where((a) => !a.dnc)
                                              .toList();
                                          if (nonDnc.isEmpty) {
                                            return const SizedBox.shrink();
                                          }
                                          final worked = nonDnc
                                              .where(
                                                (a) => a.isWorkedInCycle(
                                                  h.activeCheckout!.id,
                                                ),
                                              )
                                              .length;
                                          final left = nonDnc.length - worked;
                                          return Padding(
                                            padding: const EdgeInsets.only(
                                              top: 3,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const Icon(
                                                  Icons.checklist_rounded,
                                                  size: 14,
                                                  color: Color(0xFF0D9488),
                                                ),
                                                const SizedBox(width: 4),
                                                Flexible(
                                                  child: Text(
                                                    '$worked/${nonDnc.length} end. trabalhados ($left faltam)',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: Color(0xFF0D9488),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          );
                                        }(),
                                      ],
                                      Text(
                                        h.activeCheckout != null
                                            ? 'Em campo com ${h.currentHolderName ?? '-'} desde ${AppDateUtils.formatIsoToBr(h.activeCheckout!.start)}'
                                            : (h.daysSinceLastWorked != null
                                                  ? '${h.healthStatus.label} · Últ. fim ${h.lastRecord?.end ?? ''} (${h.daysSinceLastWorked}d)${h.lastHolderName != null ? ' · ${h.lastHolderName}' : ''}'
                                                  : h.healthStatus.label),
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: statusColor,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      if ((h.activeCheckout?.tagObjects ??
                                              h.lastRecord?.tagObjects ??
                                              const [])
                                          .isNotEmpty) ...[
                                        const SizedBox(height: 3),
                                        Wrap(
                                          spacing: 4,
                                          runSpacing: 3,
                                          children: [
                                            for (final recTag
                                                in (h
                                                        .activeCheckout
                                                        ?.tagObjects ??
                                                    h.lastRecord!.tagObjects))
                                              _buildRecordTagPill(recTag),
                                          ],
                                        ),
                                      ],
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
                            if (h.territory.meetingPointPt.trim().isNotEmpty ||
                                h.territory.meetingPointTicuna
                                    .trim()
                                    .isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  const Icon(
                                    Icons.place_outlined,
                                    size: 15,
                                    color: Color(0xFF0F766E),
                                  ),
                                  Text(
                                    [
                                      if (h.territory.meetingPointTicuna
                                          .trim()
                                          .isNotEmpty)
                                        h.territory.meetingPointTicuna.trim(),
                                      if (h.territory.meetingPointPt
                                          .trim()
                                          .isNotEmpty)
                                        '(${h.territory.meetingPointPt.trim()})',
                                    ].join(' '),
                                    style: TicunaUnicodeHelper.textStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: const Color(0xFF0F766E),
                                    ),
                                  ),
                                ],
                              ),
                            ],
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
                                ActionChip(
                                  avatar: const Icon(
                                    Icons.edit_note_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    '${h.totalCheckoutsCount} S-13 · Editar',
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _showS13HistorySheet(ws, h),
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
                                  onPressed: () async {
                                    await HourglassGeoJsonMapDialog.show(
                                      context,
                                      h.territory.id,
                                    );
                                    if (mounted) {
                                      setState(() => _overviewFitRevision++);
                                    }
                                  },
                                ),
                                PopupMenuButton<String>(
                                  tooltip: 'Entradas/Saídas e ações do cartão',
                                  icon: const Icon(
                                    Icons.more_horiz_rounded,
                                    size: 20,
                                  ),
                                  onSelected: (act) async {
                                    if (act == 'copy') {
                                      await showS13CopySheet(
                                        context,
                                        ws: ws,
                                        singleTerritory: h.territory,
                                      );
                                    } else if (act == 'paste') {
                                      await showS13PasteDialog(
                                        context,
                                        ref,
                                        ws: ws,
                                        singleTerritory: h.territory,
                                      );
                                    } else if (act == 'clear') {
                                      await showS13ClearConfirmDialog(
                                        context,
                                        ref,
                                        ws: ws,
                                        singleTerritory: h.territory,
                                      );
                                    } else if (act == 'poster_pdf') {
                                      await showPosterPdfExportDialog(
                                        context,
                                        ws: ws,
                                        initialTargets: [h.territory],
                                        initialScopeLabel:
                                            'Cartão ${h.territory.number}',
                                        initialLayerStyle: _overviewMapStyle,
                                      );
                                    } else if (act == 'clone') {
                                      await showCloneTerritoryDialog(
                                        context,
                                        ref,
                                        source: h.territory,
                                      );
                                    }
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                      value: 'copy',
                                      child: Text(
                                        'Copiar entradas/saídas deste cartão',
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'paste',
                                      child: Text(
                                        'Colar marcações neste cartão',
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'clone',
                                      child: Text('Clonar território'),
                                    ),
                                    PopupMenuItem(
                                      value: 'poster_pdf',
                                      child: Text(
                                        'Exportar Poster PDF 50m (Alta Def.)',
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'clear',
                                      child: Text(
                                        'Apagar histórico S-13 deste cartão',
                                        style: TextStyle(
                                          color: Colors.redAccent,
                                        ),
                                      ),
                                    ),
                                  ],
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
    final territorySyList = ws.territoryServiceYearsAvailable;
    final availSy = (<int>{
      ...ws.serviceYearsAvailable,
      ...territorySyList,
    }.toList()..sort((a, b) => b.compareTo(a)));
    final activeS13Sy = _resolveS13ServiceYear(ws);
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
      excludedTags: _excludedTags,
      addressTagFilter: _addressTagFilter,
      recordTagFilter: _selectedRecordTag,
      recordTagPendingOnly: _selectedRecordTag != null
          ? _recordTagPendingOnly
          : null,
      statusFilter: _statusFilter,
      searchQuery: _searchCtrl.text.trim(),
      sortBy: _sortBy,
      ascending: _sortAscending,
      serviceYear: activeS13Sy,
    );
    final recordTagSummaries = ws.buildRecordTagCoverageSummaries(
      serviceYear: activeS13Sy,
    );
    final maxCycleCols = sheetRows.fold<int>(
      4,
      (m, r) => math.max(m, r.chronologicalRecords.length),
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
                InkWell(
                  onTap: () => setState(
                    () => _closingCardExpanded = !_closingCardExpanded,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Fechamento de Territórios por Região',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                            if (summaries.isNotEmpty)
                              Text(
                                '${summaries.first.workedInPeriodCount}/${summaries.first.totalTerritories} fechados na janela · ${summaries.first.neverWorkedCount} nunca trabalhados',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Flexible(
                        flex: 0,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 165),
                          child: DropdownButton<int?>(
                            value: effectiveClosingSy,
                            isExpanded: true,
                            underline: const SizedBox.shrink(),
                            items: [
                              const DropdownMenuItem<int?>(
                                value: null,
                                child: Text(
                                  'Últimos 180 dias',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              for (final sy in availSy)
                                DropdownMenuItem<int?>(
                                  value: sy,
                                  child: Text(
                                    'Ano Serv. $sy',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) =>
                                setState(() => _closingServiceYear = v),
                          ),
                        ),
                      ),
                      Icon(
                        _closingCardExpanded
                            ? Icons.expand_less
                            : Icons.expand_more,
                      ),
                    ],
                  ),
                ),
                if (_closingCardExpanded) ...[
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
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (recordTagSummaries.isNotEmpty) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Campanhas & Etiquetas de Designação S-13',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Identifique rapidamente o que já foi feito e os territórios que ainda precisam trabalhar em cada campanha ou visita.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  for (final summary in recordTagSummaries)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: _buildRecordTagPill(summary.tag),
                      title: Text(
                        '${summary.workedTerritoriesCount}/${summary.totalActiveTerritories} feitos (${(summary.progressRatio * 100).round()}%) · Faltam ${summary.pendingCount}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: summary.pendingTerritories.isEmpty
                          ? const Text(
                              'Todos os territórios ativos concluídos!',
                            )
                          : Text(
                              'Pendentes: ${summary.pendingTerritories.take(10).map((h) => h.territory.number).join(', ')}${summary.pendingCount > 10 ? ' (+${summary.pendingCount - 10})' : ''}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                      trailing: Wrap(
                        spacing: 4,
                        children: [
                          TextButton(
                            onPressed: () => setState(() {
                              _selectedRecordTag = summary.tagName;
                              _recordTagPendingOnly = false;
                            }),
                            child: const Text('Feitos'),
                          ),
                          if (summary.pendingCount > 0)
                            TextButton(
                              onPressed: () => setState(() {
                                _selectedRecordTag = summary.tagName;
                                _recordTagPendingOnly = true;
                              }),
                              child: const Text('Faltam'),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (_, box) => Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        activeS13Sy != null
                            ? 'Folha S-13 · Ano de Serviço $activeS13Sy (01/set/${activeS13Sy - 1} a 31/ago/$activeS13Sy)'
                            : 'Folha S-13 · Histórico Completo (Todos os Anos)',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      SizedBox(
                        width: math.min(270, box.maxWidth),
                        child: DropdownButton<int?>(
                          value: activeS13Sy,
                          isDense: true,
                          isExpanded: true,
                          underline: const SizedBox.shrink(),
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(fontSize: 13),
                          items: [
                            for (final sy in territorySyList)
                              DropdownMenuItem<int?>(
                                value: sy,
                                child: Text(
                                  'Ano Serv. $sy (Set/${sy - 1}–Ago/$sy)',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            const DropdownMenuItem<int?>(
                              value: null,
                              child: Text(
                                'Todos os Anos',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                          onChanged: (v) => setState(() {
                            if (v == null) {
                              _s13AllYears = true;
                            } else {
                              _s13AllYears = false;
                              _s13ServiceYear = v;
                            }
                          }),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Toque em qualquer saída/devolução para editar ou excluir. Todos os ciclos trabalhados no ano são listados.',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      key: const Key('btn_s13_copy_all'),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copiar S-13'),
                      onPressed: () => showS13CopySheet(
                        context,
                        ws: ws,
                        filteredTerritoryIds: {
                          for (final r in sheetRows) r.health.territory.id,
                        },
                        serviceYear: activeS13Sy,
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('btn_s13_paste'),
                      icon: const Icon(
                        Icons.content_paste_go_rounded,
                        size: 16,
                      ),
                      label: const Text('Colar Marcações'),
                      onPressed: () => showS13PasteDialog(context, ref, ws: ws),
                    ),
                    OutlinedButton.icon(
                      key: const Key('btn_s13_clear_all'),
                      icon: const Icon(
                        Icons.delete_sweep_outlined,
                        size: 16,
                        color: Colors.redAccent,
                      ),
                      label: const Text(
                        'Apagar Tudo',
                        style: TextStyle(color: Colors.redAccent),
                      ),
                      onPressed: () =>
                          showS13ClearConfirmDialog(context, ref, ws: ws),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('btn_s13_management_center'),
                      icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                      label: const Text('Gestão Avançada'),
                      onPressed: () => showTerritoryManagementCenterSheet(
                        context,
                        ref,
                        ws: ws,
                        onJumpToTerritory: (tid) =>
                            HourglassGeoJsonMapDialog.show(context, tid),
                      ),
                    ),
                  ],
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
                      dataRowMinHeight: 50,
                      dataRowMaxHeight: double.infinity,
                      columns: [
                        const DataColumn(label: Text('Terr.')),
                        const DataColumn(label: Text('Local / Região')),
                        const DataColumn(label: Text('Últ. Concl.')),
                        for (var c = 0; c < maxCycleCols; c++)
                          DataColumn(
                            label: Text(
                              c == maxCycleCols - 1
                                  ? 'Ciclo ${c + 1} (Recente)'
                                  : 'Ciclo ${c + 1}',
                            ),
                          ),
                        const DataColumn(label: Text('Ação S-13')),
                      ],
                      rows: [
                        for (final row in sheetRows)
                          () {
                            final recs = row.chronologicalRecords;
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
                                        : (activeS13Sy != null ? '—' : 'Nunca'),
                                  ),
                                ),
                                for (var slot = 0; slot < maxCycleCols; slot++)
                                  slot < recs.length
                                      ? DataCell(
                                          InkWell(
                                            onTap: () =>
                                                _showEditS13RecordDialog(
                                                  ws,
                                                  row.health.territory,
                                                  recs[slot],
                                                ),
                                            child: Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Flexible(
                                                      child: Text(
                                                        ws.resolvePersonName(
                                                          recs[slot].userId,
                                                        ),
                                                        style: const TextStyle(
                                                          fontSize: 11.5,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 4),
                                                    const Icon(
                                                      Icons.edit_outlined,
                                                      size: 12,
                                                      color: Colors.grey,
                                                    ),
                                                  ],
                                                ),
                                                Text(
                                                  '${AppDateUtils.formatIsoToBr(recs[slot].start)} → ${recs[slot].isActiveCheckout ? 'EM CAMPO' : AppDateUtils.formatIsoToBr(recs[slot].end)}',
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    color:
                                                        recs[slot]
                                                            .isActiveCheckout
                                                        ? AppTheme.primaryBlue
                                                        : null,
                                                  ),
                                                ),
                                                if (recs[slot]
                                                    .tagObjects
                                                    .isNotEmpty) ...[
                                                  const SizedBox(height: 2),
                                                  Wrap(
                                                    spacing: 3,
                                                    runSpacing: 2,
                                                    children: [
                                                      for (final recTag
                                                          in recs[slot]
                                                              .tagObjects)
                                                        _buildRecordTagPill(
                                                          recTag,
                                                        ),
                                                    ],
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        )
                                      : const DataCell(Text('—')),
                                DataCell(
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (row.health.activeCheckout != null)
                                        TextButton(
                                          onPressed: () =>
                                              _showReturnDialog(row.health),
                                          child: const Text('Devolver'),
                                        )
                                      else
                                        TextButton(
                                          onPressed: () => _showCheckoutDialog(
                                            ws,
                                            row.health,
                                          ),
                                          child: const Text('+ Saída'),
                                        ),
                                      IconButton(
                                        tooltip:
                                            'Editar / Excluir registros S-13',
                                        icon: const Icon(
                                          Icons.edit_note_outlined,
                                          size: 19,
                                        ),
                                        onPressed: () => _showS13HistorySheet(
                                          ws,
                                          row.health,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Clonar território',
                                        icon: const Icon(
                                          Icons.copy_all_rounded,
                                          size: 18,
                                        ),
                                        onPressed: () =>
                                            showCloneTerritoryDialog(
                                              context,
                                              ref,
                                              source: row.health.territory,
                                            ),
                                      ),
                                    ],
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
    for (var i = 0; i < filteredHealth.length; i++) {
      final h = filteredHealth[i];
      final t = h.territory;
      final polys = t.extractPolygons();
      final anns = t.extractAnnotations();
      final addrs = addrsByTid[t.id] ?? const [];
      final hasAnyGeo =
          polys.isNotEmpty ||
          anns.isNotEmpty ||
          addrs.any((a) => a.hasValidCoordinates);
      if (!hasAnyGeo) continue;
      final baseColor = switch (_mapColorMode) {
        'health' => _statusColor(h.healthStatus),
        'region' => _regionColor(t),
        _ => Color(t.resolvedPolygonColorInt(fallbackIndex: i)),
      };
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
            layers: layers,
            backdropPolygons: ws.effectiveBackdropPolygons,
            showBackdropLabels: ws.backdropSettings.showLabels,
            backdropFillOpacity: ws.backdropSettings.fillOpacity,
            initialLayerStyle: _overviewMapStyle,
            selectedDistanceMeters: _mapDistanceMeters,
            fitRevision: _overviewFitRevision,
            onLayerStyleChanged: (s) => setState(() => _overviewMapStyle = s),
            onDistanceMetersChanged: (d) =>
                setState(() => _mapDistanceMeters = d),
            onTerritoryTap: (t) =>
                setState(() => _selectedMapTerritoryId = t.id),
            onAddressTap: (addr) =>
                setState(() => _selectedMapTerritoryId = addr.territoryId),
            onAnnotationTap: (ann) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Referência: ${ann.label}'),
                  duration: const Duration(seconds: 2),
                ),
              );
            },
          ),
        Positioned(
          top: 10,
          right: 10,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton.tonalIcon(
                key: const Key('btn_overview_bairros'),
                icon: const Icon(Icons.layers_outlined, size: 16),
                label: Text(
                  ws.backdropPolygons.isEmpty
                      ? 'Bairros'
                      : 'Bairros (${ws.effectiveBackdropPolygons.length})',
                ),
                onPressed: () => showBackdropManagerDialog(context),
              ),
              const SizedBox(width: 6),
              FilledButton.tonalIcon(
                key: const Key('btn_overview_poster_pdf'),
                icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                label: const Text('Poster 50m'),
                onPressed: () => showPosterPdfExportDialog(
                  context,
                  ws: ws,
                  initialTargets: [for (final h in filteredHealth) h.territory],
                  initialScopeLabel: _selectedTag != null
                      ? '$_selectedTag (${filteredHealth.length})'
                      : 'Filtro atual (${filteredHealth.length})',
                  initialLayerStyle: _overviewMapStyle,
                ),
              ),
              const SizedBox(width: 6),
              FilledButton.icon(
                key: const Key('btn_open_overview_fullscreen'),
                icon: const Icon(Icons.open_in_full_rounded, size: 16),
                label: const Text('Tela Cheia & Criar'),
                onPressed: () async {
                  await HourglassOverviewFullscreenScreen.open(
                    context,
                    initialTagFilter: _selectedTag,
                    initialLayerStyle: _overviewMapStyle,
                    onExportMapsPdf: (terrs) =>
                        _exportMapsBookletPdf(ws, terrs),
                  );
                  if (mounted) {
                    setState(() => _overviewFitRevision++);
                  }
                },
              ),
            ],
          ),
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
                  ButtonSegment(value: 'distinct', label: Text('Cores')),
                  ButtonSegment(value: 'health', label: Text('S-13')),
                  ButtonSegment(value: 'region', label: Text('Região')),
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
                              ? 'Com ${selectedHealth.currentHolderName ?? '-'} desde ${AppDateUtils.formatIsoToBr(selectedHealth.activeCheckout!.start)}'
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
                          onPressed: () async {
                            await HourglassGeoJsonMapDialog.show(
                              context,
                              selectedHealth.territory.id,
                            );
                            if (mounted) {
                              setState(() => _overviewFitRevision++);
                            }
                          },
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

  Future<void> _showCityCensusProgressDialog(
    HourglassWorkspace ws,
    HourglassCityCensusStats stats,
  ) {
    return showDialog<void>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Censo & Busca — Endereços da Cidade'),
        content: SizedBox(
          width: 490,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Total na Cidade: ${stats.cityTotalAddresses} endereços em ${stats.cityCardsCount} cartões (${stats.cityActiveAddresses} ativos · ${stats.cityDncAddresses} DNC · ${stats.cityGeoAddresses} geolocalizados).',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  'Mês atual (${stats.currentMonthKey}): +${stats.cityNewCurrentMonthCount} novo(s) na Cidade · Base prévia sem data: ${stats.cityBaselineUnDatedCount}.',
                  style: const TextStyle(fontSize: 12.5, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Contabilidade Mensal de Novos Endereços (Cidade):',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 6),
                if (stats.monthlyRows.isEmpty)
                  const Text(
                    'Nenhum novo endereço registrado com data ainda. Ao cadastrar um novo endereço dentro de qualquer cartão da Cidade, o mês é contabilizado automaticamente aqui e no Relatório SC.',
                    style: TextStyle(fontSize: 12.5, color: Colors.grey),
                  )
                else
                  for (final r in stats.monthlyRows.take(12))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${r.month} — Novos na Cidade: +${r.cityNewCount}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      trailing: Text(
                        'Acumulado: ${r.cityCumulativeTotal}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF0D9488),
                        ),
                      ),
                    ),
                if (stats.topCityCards.isNotEmpty) ...[
                  const Divider(height: 20),
                  const Text(
                    'Cartões da Cidade (toque para abrir e cadastrar):',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final c in stats.topCityCards.take(18))
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            '${c.territory.number}: ${c.totalAddresses}${c.newInPeriodCount > 0 ? ' (+${c.newInPeriodCount})' : ''}',
                          ),
                          onPressed: () {
                            Navigator.pop(dCtx);
                            HourglassGeoJsonMapDialog.show(
                              context,
                              c.territory.id,
                            );
                          },
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }
}

class _DialogControllersScope extends StatefulWidget {
  final List<ChangeNotifier> disposables;
  final WidgetBuilder builder;

  const _DialogControllersScope({
    required this.disposables,
    required this.builder,
  });

  @override
  State<_DialogControllersScope> createState() =>
      _DialogControllersScopeState();
}

class _DialogControllersScopeState extends State<_DialogControllersScope> {
  @override
  void dispose() {
    for (final d in widget.disposables) {
      d.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
