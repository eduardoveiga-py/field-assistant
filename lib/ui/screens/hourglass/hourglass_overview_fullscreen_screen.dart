import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../territory/tile_cache/tile_cache_service.dart';
import '../../providers.dart';
import 'hourglass_geojson_map_dialog.dart';
import 'hourglass_slippy_map_widget.dart';

/// Mapa Geral em Tela Cheia com zoom por pinça suave contínuo, criação direta
/// de endereços, cartões, referências e polígonos, e inspeção de cobertura.
class HourglassOverviewFullscreenScreen extends ConsumerStatefulWidget {
  final String? initialTagFilter;
  final MapLayerStyle initialLayerStyle;
  final Future<void> Function(List<HourglassTerritory> territories)?
  onExportMapsPdf;

  const HourglassOverviewFullscreenScreen({
    super.key,
    this.initialTagFilter,
    this.initialLayerStyle = MapLayerStyle.standard,
    this.onExportMapsPdf,
  });

  static Future<void> open(
    BuildContext context, {
    String? initialTagFilter,
    MapLayerStyle initialLayerStyle = MapLayerStyle.standard,
    Future<void> Function(List<HourglassTerritory> territories)?
    onExportMapsPdf,
  }) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => HourglassOverviewFullscreenScreen(
          initialTagFilter: initialTagFilter,
          initialLayerStyle: initialLayerStyle,
          onExportMapsPdf: onExportMapsPdf,
        ),
      ),
    );
  }

  @override
  ConsumerState<HourglassOverviewFullscreenScreen> createState() =>
      _HourglassOverviewFullscreenScreenState();
}

class _HourglassOverviewFullscreenScreenState
    extends ConsumerState<HourglassOverviewFullscreenScreen> {
  late MapLayerStyle _layerStyle;
  String _colorMode = 'health'; // 'health' | 'region'
  int? _selectedTerritoryId;
  int _fitRevision = 0;

  HourglassMapInteractionMode _mode = HourglassMapInteractionMode.browse;
  List<GeoPointLatLng> _draftPolygon = [];
  int? _drawingTerritoryId;
  int? _selectedDraftVertex;

  @override
  void initState() {
    super.initState();
    _layerStyle = widget.initialLayerStyle;
  }

  Color _statusColor(HourglassTerritoryHealthStatus status) => switch (status) {
    HourglassTerritoryHealthStatus.assigned => AppTheme.primaryBlue,
    HourglassTerritoryHealthStatus.overdueOver180d => AppTheme.alertRed,
    HourglassTerritoryHealthStatus.due90To180d => AppTheme.alertAmber,
    HourglassTerritoryHealthStatus.recentUnder90d => AppTheme.successGreen,
    HourglassTerritoryHealthStatus.neverWorked => const Color(0xFF64748B),
    HourglassTerritoryHealthStatus.disabled => const Color(0xFF94A3B8),
  };

  Color _regionColor(HourglassTerritory t) {
    final lower = t.tags.isNotEmpty
        ? t.tags.first.toLowerCase()
        : t.locality.toLowerCase();
    if (lower.contains('cidade')) return const Color(0xFF2563EB);
    if (lower.contains('betânia') || lower.contains('betania')) {
      return const Color(0xFF0D9488);
    }
    if (lower.contains('lago')) return const Color(0xFFD97706);
    if (lower.contains('comunidade')) return const Color(0xFF7C3AED);
    return const Color(0xFF475569);
  }

  HourglassTerritory? _findTerritoryContainingPoint(
    HourglassWorkspace ws,
    GeoPointLatLng pt,
  ) {
    for (final t in ws.territories) {
      for (final ring in t.extractPolygons()) {
        if (_pointInRing(pt, ring)) return t;
      }
    }
    return null;
  }

  bool _pointInRing(GeoPointLatLng pt, List<GeoPointLatLng> ring) {
    if (ring.length < 3) return false;
    var inside = false;
    for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final xi = ring[i].longitude, yi = ring[i].latitude;
      final xj = ring[j].longitude, yj = ring[j].latitude;
      final intersect =
          ((yi > pt.latitude) != (yj > pt.latitude)) &&
          (pt.longitude <
              (xj - xi) *
                      (pt.latitude - yi) /
                      ((yj - yi) == 0 ? 1e-12 : (yj - yi)) +
                  xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _handleMapTap(HourglassWorkspace ws, GeoPointLatLng geo) async {
    if (_mode == HourglassMapInteractionMode.drawPolygon) {
      setState(() => _draftPolygon = [..._draftPolygon, geo]);
      return;
    }
    if (_mode == HourglassMapInteractionMode.addAddress) {
      final detected = _findTerritoryContainingPoint(ws, geo);
      final targetId = detected?.id ?? _selectedTerritoryId;
      await _openQuickNewAddressDialog(
        ws,
        geo: geo,
        initialTerritoryId: targetId,
      );
      if (mounted) {
        setState(() => _mode = HourglassMapInteractionMode.browse);
      }
      return;
    }
    if (_mode == HourglassMapInteractionMode.addAnnotation) {
      final detected = _findTerritoryContainingPoint(ws, geo);
      final target =
          detected ??
          ws.territories.where((t) => t.id == _selectedTerritoryId).firstOrNull;
      if (target == null) {
        _showSnack(
          'Toque dentro de um cartão ou selecione um cartão primeiro.',
        );
        return;
      }
      await _openQuickNewAnnotationDialog(target, geo);
      if (mounted) {
        setState(() => _mode = HourglassMapInteractionMode.browse);
      }
    }
  }

  Future<void> _openQuickNewTerritoryDialog(HourglassWorkspace ws) async {
    final numberCtrl = TextEditingController(
      text: 'T-${(ws.territories.length + 1).toString().padLeft(2, '0')}',
    );
    final localityCtrl = TextEditingController(
      text: widget.initialTagFilter ?? 'Cidade',
    );
    var isBusiness = false;
    var drawAfter = true;

    final created = await showDialog<HourglassTerritory>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Novo Cartão no Mapa'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: numberCtrl,
                decoration: const InputDecoration(
                  labelText: 'Número do cartão (ex: T-12)',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: localityCtrl,
                decoration: const InputDecoration(
                  labelText: 'Localidade / Região (ex: Cidade, Betânia)',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Território Comercial'),
                value: isBusiness,
                onChanged: (v) => setD(() => isBusiness = v),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Desenhar polígono agora'),
                value: drawAfter,
                onChanged: (v) => setD(() => drawAfter = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () async {
                final numStr = numberCtrl.text.trim();
                if (numStr.isEmpty) return;
                final loc = localityCtrl.text.trim();
                final repo = ref.read(hourglassRepositoryProvider);
                final saved = await repo.upsertTerritory(
                  HourglassTerritory(
                    id: 0,
                    number: numStr,
                    locality: loc,
                    business: isBusiness,
                    tagObjects: [
                      if (loc.isNotEmpty)
                        HourglassTerritoryTag(
                          id: 0,
                          name: loc,
                          category: 'terr',
                        ),
                    ],
                  ),
                );
                if (ctx.mounted) Navigator.pop(ctx, saved);
              },
              child: const Text('Criar Cartão'),
            ),
          ],
        ),
      ),
    );
    numberCtrl.dispose();
    localityCtrl.dispose();

    if (created != null && mounted) {
      setState(() {
        _selectedTerritoryId = created.id;
        if (drawAfter) {
          _drawingTerritoryId = created.id;
          _draftPolygon = [];
          _mode = HourglassMapInteractionMode.drawPolygon;
        }
      });
      _showSnack(
        drawAfter
            ? 'Cartão ${created.number} criado! Toque no mapa para marcar os vértices do polígono.'
            : 'Cartão ${created.number} criado!',
      );
    }
  }

  Future<void> _openQuickNewAddressDialog(
    HourglassWorkspace ws, {
    required GeoPointLatLng geo,
    int? initialTerritoryId,
  }) async {
    if (ws.territories.isEmpty) {
      _showSnack('Crie um cartão de território primeiro.');
      return;
    }
    var selectedTid = initialTerritoryId ?? ws.territories.first.id;
    final line1Ctrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    var dnc = false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Novo Endereço no Mapa'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'GPS: ${geo.latitude.toStringAsFixed(6)}, ${geo.longitude.toStringAsFixed(6)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary(ctx),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  initialValue: selectedTid,
                  decoration: const InputDecoration(
                    labelText: 'Cartão de Território',
                    isDense: true,
                  ),
                  items: [
                    for (final t in ws.territories)
                      DropdownMenuItem(
                        value: t.id,
                        child: Text('${t.number} — ${t.locality}'),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) setD(() => selectedTid = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: line1Ctrl,
                  decoration: const InputDecoration(
                    labelText: 'Endereço / Rua / Número',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Morador / Referência (opcional)',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: notesCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Observações (opcional)',
                    isDense: true,
                  ),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Não Bater (DNC)'),
                  value: dnc,
                  onChanged: (v) => setD(() => dnc = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () async {
                final repo = ref.read(hourglassRepositoryProvider);
                await repo.upsertTerritoryAddress(
                  HourglassTerritoryAddress(
                    id: 0,
                    territoryId: selectedTid,
                    line1: line1Ctrl.text.trim().isNotEmpty
                        ? line1Ctrl.text.trim()
                        : 'Ponto (${geo.latitude.toStringAsFixed(4)}, ${geo.longitude.toStringAsFixed(4)})',
                    name: nameCtrl.text.trim(),
                    notes: notesCtrl.text.trim(),
                    dnc: dnc,
                    latitude: geo.latitude,
                    longitude: geo.longitude,
                  ),
                );
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Salvar Endereço'),
            ),
          ],
        ),
      ),
    );
    line1Ctrl.dispose();
    nameCtrl.dispose();
    notesCtrl.dispose();

    if (saved == true) {
      setState(() => _selectedTerritoryId = selectedTid);
      _showSnack('Endereço cadastrado no mapa!');
    }
  }

  Future<void> _openQuickNewAnnotationDialog(
    HourglassTerritory territory,
    GeoPointLatLng geo,
  ) async {
    final textCtrl = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Nova Referência (${territory.number})'),
        content: TextField(
          controller: textCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Ex: Escola, Mercado, Ponto de encontro',
            isDense: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () async {
              final label = textCtrl.text.trim();
              if (label.isEmpty) return;
              final existingAnns = territory.extractAnnotations();
              final nextAnns = [
                ...existingAnns,
                HourglassMapAnnotation(label: label, point: geo),
              ];
              await ref
                  .read(hourglassRepositoryProvider)
                  .updateTerritoryGeoData(
                    territoryId: territory.id,
                    annotations: nextAnns,
                  );
              if (ctx.mounted) Navigator.pop(ctx, true);
            },
            child: const Text('Salvar Referência'),
          ),
        ],
      ),
    );
    textCtrl.dispose();
    if (saved == true) _showSnack('Referência salva em ${territory.number}!');
  }

  Future<void> _saveDraftPolygon(HourglassWorkspace ws) async {
    final tid = _drawingTerritoryId;
    if (tid == null || _draftPolygon.length < 3) {
      _showSnack('Marque pelo menos 3 pontos para formar o polígono.');
      return;
    }
    final t = ws.territories.where((x) => x.id == tid).firstOrNull;
    if (t == null) return;
    final closed = List<GeoPointLatLng>.from(_draftPolygon);
    if (closed.first.latitude != closed.last.latitude ||
        closed.first.longitude != closed.last.longitude) {
      closed.add(closed.first);
    }
    final existingPolys = t.extractPolygons();
    final allRings = [...existingPolys, closed];
    await ref
        .read(hourglassRepositoryProvider)
        .updateTerritoryGeoData(territoryId: t.id, polygons: allRings);
    if (mounted) {
      setState(() {
        _mode = HourglassMapInteractionMode.browse;
        _draftPolygon = [];
        _drawingTerritoryId = null;
        _selectedDraftVertex = null;
      });
      _showSnack('Polígono salvo no cartão ${t.number}!');
    }
  }

  void _showPolygonTargetPicker(HourglassWorkspace ws) {
    if (ws.territories.isEmpty) {
      _showSnack('Crie um cartão primeiro.');
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text(
                'Desenhar polígono em qual cartão?',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const Divider(height: 1),
            for (final t in ws.territories)
              ListTile(
                leading: const Icon(Icons.polyline_rounded),
                title: Text('${t.number} — ${t.locality}'),
                subtitle: Text(
                  t.extractPolygons().isEmpty
                      ? 'Sem polígono'
                      : '${t.extractPolygons().length} polígono(s)',
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() {
                    _selectedTerritoryId = t.id;
                    _drawingTerritoryId = t.id;
                    _draftPolygon = [];
                    _mode = HourglassMapInteractionMode.drawPolygon;
                  });
                },
              ),
          ],
        ),
      ),
    );
  }

  void _showCoverageSheet(
    HourglassWorkspace ws,
    List<HourglassTerritoryHealth> healthList,
  ) {
    final assigned = healthList
        .where((h) => h.healthStatus == HourglassTerritoryHealthStatus.assigned)
        .length;
    final overdue = healthList
        .where(
          (h) =>
              h.healthStatus == HourglassTerritoryHealthStatus.overdueOver180d,
        )
        .length;
    final ok = healthList
        .where(
          (h) =>
              h.healthStatus == HourglassTerritoryHealthStatus.recentUnder90d,
        )
        .length;
    final never = healthList
        .where(
          (h) => h.healthStatus == HourglassTerritoryHealthStatus.neverWorked,
        )
        .length;
    final totalAddrs = ws.territoryAddresses.length;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.55,
          maxChildSize: 0.85,
          builder: (ctx, sc) => ListView(
            controller: sc,
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'Cobertura Geral dos Territórios',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _covChip(
                    'Total',
                    '${healthList.length}',
                    AppTheme.primaryBlue,
                  ),
                  _covChip('Em Campo', '$assigned', Colors.blue),
                  _covChip('Em Dia', '$ok', AppTheme.successGreen),
                  _covChip('Atrasados', '$overdue', AppTheme.alertRed),
                  _covChip('Nunca Trab.', '$never', Colors.blueGrey),
                  _covChip('Endereços', '$totalAddrs', AppTheme.accentTeal),
                ],
              ),
              const Divider(height: 24),
              for (final h in healthList)
                ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    radius: 10,
                    backgroundColor: _statusColor(h.healthStatus),
                  ),
                  title: Text(
                    '${h.territory.number} — ${h.territory.locality}',
                  ),
                  subtitle: Text(
                    h.activeCheckout != null
                        ? 'Em campo com ${h.currentHolderName ?? "-"} desde ${h.activeCheckout!.start}'
                        : h.healthStatus.label,
                  ),
                  trailing: Text(
                    '${ws.territoryAddresses.where((a) => a.territoryId == h.territory.id).length} end.',
                    style: const TextStyle(fontSize: 12),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => _selectedTerritoryId = h.territory.id);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _covChip(String label, String val, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: color.withValues(alpha: 0.4)),
    ),
    child: Text(
      '$label: $val',
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: color,
      ),
    ),
  );

  void _openCreateMenu(HourglassWorkspace ws) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                'Criar no Mapa Geral',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.add_location_alt_rounded),
              title: const Text('Novo Endereço (tocar no mapa)'),
              onTap: () {
                Navigator.pop(ctx);
                setState(() => _mode = HourglassMapInteractionMode.addAddress);
                _showSnack(
                  'Toque no ponto exato do mapa para cadastrar o endereço.',
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.add_card_rounded),
              title: const Text('Novo Cartão de Território'),
              onTap: () {
                Navigator.pop(ctx);
                _openQuickNewTerritoryDialog(ws);
              },
            ),
            ListTile(
              leading: const Icon(Icons.bookmark_add_outlined),
              title: const Text('Nova Referência / Ponto (tocar no mapa)'),
              onTap: () {
                Navigator.pop(ctx);
                setState(
                  () => _mode = HourglassMapInteractionMode.addAnnotation,
                );
                _showSnack('Toque no mapa para adicionar a referência.');
              },
            ),
            ListTile(
              leading: const Icon(Icons.polyline_rounded),
              title: const Text('Desenhar Novo Polígono'),
              onTap: () {
                Navigator.pop(ctx);
                _showPolygonTargetPicker(ws);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ws =
        ref.watch(hourglassWorkspaceStreamProvider).value ??
        const HourglassWorkspace();
    final healthList = ws.buildTerritoryHealthList();
    final filtered = widget.initialTagFilter == null
        ? healthList
        : healthList
              .where((h) => h.territory.hasTag(widget.initialTagFilter!))
              .toList();
    final addrsByTid = <int, List<HourglassTerritoryAddress>>{};
    for (final a in ws.territoryAddresses) {
      addrsByTid.putIfAbsent(a.territoryId, () => []).add(a);
    }

    final layers = <HourglassSlippyTerritoryLayer>[];
    for (final h in filtered) {
      final t = h.territory;
      final polys = t.extractPolygons();
      final anns = t.extractAnnotations();
      final addrs = addrsByTid[t.id] ?? const [];
      if (polys.isEmpty &&
          anns.isEmpty &&
          !addrs.any((a) => a.hasValidCoordinates)) {
        continue;
      }
      final baseColor = _colorMode == 'region'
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
          isSelected: _selectedTerritoryId == t.id,
        ),
      );
    }

    final selectedHealth = _selectedTerritoryId != null
        ? healthList
              .where((h) => h.territory.id == _selectedTerritoryId)
              .firstOrNull
        : null;

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: HourglassSlippyMapWidget(
              layers: layers,
              initialLayerStyle: _layerStyle,
              mode: _mode,
              draftPolygonRing: _mode == HourglassMapInteractionMode.drawPolygon
                  ? _draftPolygon
                  : null,
              selectedVertexIndex: _selectedDraftVertex,
              fitRevision: _fitRevision,
              onLayerStyleChanged: (s) => setState(() => _layerStyle = s),
              onTerritoryTap: (t) {
                if (_mode == HourglassMapInteractionMode.browse) {
                  setState(() => _selectedTerritoryId = t.id);
                }
              },
              onAddressTap: (addr) {
                if (_mode == HourglassMapInteractionMode.browse) {
                  setState(() => _selectedTerritoryId = addr.territoryId);
                }
              },
              onAnnotationTap: (ann) {
                _showSnack('Referência: ${ann.label}');
              },
              onMapTapGeo: (geo) => _handleMapTap(ws, geo),
              onDraftVertexMoved: (idx, next) {
                setState(() {
                  final copy = List<GeoPointLatLng>.from(_draftPolygon);
                  if (idx >= 0 && idx < copy.length) copy[idx] = next;
                  _draftPolygon = copy;
                });
              },
              onDraftVertexTap: (idx) =>
                  setState(() => _selectedDraftVertex = idx),
            ),
          ),
          // Top floating bar
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Material(
                      elevation: 3,
                      borderRadius: BorderRadius.circular(24),
                      child: IconButton(
                        tooltip: 'Fechar tela cheia',
                        icon: const Icon(Icons.arrow_back_rounded),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ),
                    Material(
                      elevation: 3,
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(value: 'health', label: Text('S-13')),
                            ButtonSegment(
                              value: 'region',
                              label: Text('Região'),
                            ),
                          ],
                          selected: {_colorMode},
                          onSelectionChanged: (s) =>
                              setState(() => _colorMode = s.first),
                        ),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('btn_fullscreen_map_coverage'),
                      icon: const Icon(Icons.insights_rounded, size: 17),
                      label: const Text('Cobertura'),
                      onPressed: () => _showCoverageSheet(ws, filtered),
                    ),
                    IconButton.filledTonal(
                      tooltip: 'Enquadrar todos os territórios',
                      icon: const Icon(Icons.fit_screen_rounded),
                      onPressed: () => setState(() => _fitRevision++),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Active drawing / add mode banner
          if (_mode != HourglassMapInteractionMode.browse)
            Positioned(
              left: 12,
              right: 12,
              bottom: 92,
              child: Card(
                color: const Color(0xFF0F172A),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          switch (_mode) {
                            HourglassMapInteractionMode.drawPolygon =>
                              'Desenhando polígono (${_draftPolygon.length} pts)',
                            HourglassMapInteractionMode.addAddress =>
                              'Toque no mapa para cadastrar novo endereço',
                            HourglassMapInteractionMode.addAnnotation =>
                              'Toque no mapa para adicionar referência',
                            _ => '',
                          },
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (_mode == HourglassMapInteractionMode.drawPolygon &&
                          _draftPolygon.isNotEmpty)
                        IconButton(
                          tooltip: 'Desfazer último ponto',
                          icon: const Icon(
                            Icons.undo_rounded,
                            color: Colors.white,
                          ),
                          onPressed: () => setState(() {
                            _draftPolygon = _draftPolygon.sublist(
                              0,
                              _draftPolygon.length - 1,
                            );
                          }),
                        ),
                      if (_mode == HourglassMapInteractionMode.drawPolygon &&
                          _draftPolygon.length >= 3)
                        FilledButton(
                          onPressed: () => _saveDraftPolygon(ws),
                          child: const Text('Salvar'),
                        ),
                      IconButton(
                        tooltip: 'Cancelar modo',
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => setState(() {
                          _mode = HourglassMapInteractionMode.browse;
                          _draftPolygon = [];
                          _drawingTerritoryId = null;
                        }),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // Selected territory coverage & action card
          if (selectedHealth != null &&
              _mode == HourglassMapInteractionMode.browse)
            Positioned(
              left: 12,
              right: 84,
              bottom: 20,
              child: SafeArea(
                child: Card(
                  elevation: 6,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${selectedHealth.territory.number} · ${selectedHealth.territory.locality}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () =>
                                  setState(() => _selectedTerritoryId = null),
                            ),
                          ],
                        ),
                        () {
                          final t = selectedHealth.territory;
                          final addrs = addrsByTid[t.id] ?? const [];
                          final nonDnc = addrs.where((a) => !a.dnc).toList();
                          final active = selectedHealth.activeCheckout;
                          final worked = active != null
                              ? nonDnc
                                    .where((a) => a.isWorkedInCycle(active.id))
                                    .length
                              : 0;
                          final statusText = active != null
                              ? 'Em campo com ${selectedHealth.currentHolderName ?? "-"} desde ${active.start}'
                              : selectedHealth.healthStatus.label;
                          final extra =
                              HourglassWorkspace.isCityTerritory(t) &&
                                  active != null
                              ? ' · $worked/${nonDnc.length} trabalhados'
                              : ' · ${addrs.length} end.';
                          return Text(
                            '$statusText$extra',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: _statusColor(selectedHealth.healthStatus),
                            ),
                          );
                        }(),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            FilledButton.icon(
                              icon: const Icon(
                                Icons.edit_location_alt,
                                size: 16,
                              ),
                              label: const Text('Entrar / Editar'),
                              onPressed: () => HourglassGeoJsonMapDialog.show(
                                context,
                                selectedHealth.territory.id,
                              ),
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.polyline, size: 16),
                              label: const Text('Polígono'),
                              onPressed: () => setState(() {
                                _drawingTerritoryId =
                                    selectedHealth.territory.id;
                                _draftPolygon = [];
                                _mode = HourglassMapInteractionMode.drawPolygon;
                              }),
                            ),
                            if (widget.onExportMapsPdf != null)
                              OutlinedButton.icon(
                                icon: const Icon(
                                  Icons.picture_as_pdf_outlined,
                                  size: 16,
                                ),
                                label: const Text('PDF'),
                                onPressed: () => widget.onExportMapsPdf!([
                                  selectedHealth.territory,
                                ]),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: _mode == HourglassMapInteractionMode.browse
          ? FloatingActionButton.extended(
              key: const Key('btn_fullscreen_map_create'),
              onPressed: () => _openCreateMenu(ws),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Criar'),
            )
          : null,
    );
  }
}
