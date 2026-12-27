import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_theme.dart';
import '../../../core/date_utils.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../hourglass/hourglass_territory_kml_exporter.dart';
import '../../../reports/binary_file_saver.dart';
import '../../../territory/tile_cache/tile_cache_service.dart';
import '../../providers.dart';
import 'hourglass_geojson_map_dialog.dart';
import 'hourglass_backdrop_manager_dialog.dart';
import 'hourglass_poster_export_dialog.dart';
import 'hourglass_s13_management_dialogs.dart';
import 'hourglass_slippy_map_widget.dart';

/// Mapa Geral em Tela Cheia com edição COMPLETA diretamente sobre todos os territórios:
/// - Cores distintas automáticas por padrão para cada polígono (editável individualmente ou em lote);
/// - Clique em um polígono → botões de Ajustar Limites (vértices arrastáveis, inserir `+` e excluir vértice),
///   alterar cor, renomear/editar dados completos, clonar, S-13, endereços, referências e excluir;
/// - Zoom por pinça suave contínuo e cobertura em tempo real.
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
  String _colorMode = 'distinct'; // 'distinct' | 'health' | 'region'
  int? _selectedTerritoryId;
  int _fitRevision = 0;

  HourglassMapInteractionMode _mode = HourglassMapInteractionMode.browse;
  List<GeoPointLatLng> _draftPolygon = [];
  int? _drawingTerritoryId;
  int? _editingPolygonIndex; // null = novo polígono; >=0 = ajustando existente
  String? _editingBackdropId; // '__new__' ou id do bairro de fundo em edição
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

  Color _territoryColor(HourglassTerritoryHealth h, int index) {
    return switch (_colorMode) {
      'health' => _statusColor(h.healthStatus),
      'region' => _regionColor(h.territory),
      _ => Color(h.territory.resolvedPolygonColorInt(fallbackIndex: index)),
    };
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

  List<GeoPointLatLng> _openRing(List<GeoPointLatLng> closedRing) {
    final pts = List<GeoPointLatLng>.from(closedRing);
    if (pts.length >= 2) {
      final first = pts.first;
      final last = pts.last;
      if ((first.latitude - last.latitude).abs() < 1e-9 &&
          (first.longitude - last.longitude).abs() < 1e-9) {
        pts.removeLast();
      }
    }
    return pts;
  }

  void _startEditingTerritoryPolygon(HourglassTerritory t) {
    final polys = t.extractPolygons();
    if (polys.isEmpty) {
      setState(() {
        _selectedTerritoryId = t.id;
        _drawingTerritoryId = t.id;
        _editingPolygonIndex = null;
        _draftPolygon = [];
        _selectedDraftVertex = null;
        _mode = HourglassMapInteractionMode.drawPolygon;
      });
      _showSnack(
        '${t.number} ainda não tem polígono. Toque no mapa para marcar os vértices!',
      );
      return;
    }
    if (polys.length == 1) {
      setState(() {
        _selectedTerritoryId = t.id;
        _drawingTerritoryId = t.id;
        _editingPolygonIndex = 0;
        _draftPolygon = _openRing(polys.first);
        _selectedDraftVertex = null;
        _mode = HourglassMapInteractionMode.drawPolygon;
      });
      _showSnack(
        'Arraste os números para ajustar limites · toque "+" para inserir vértice · segure para excluir.',
      );
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                'Polígonos de ${t.number}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const Divider(height: 1),
            for (var i = 0; i < polys.length; i++)
              ListTile(
                leading: const Icon(Icons.polyline_rounded),
                title: Text('Ajustar Polígono #${i + 1}'),
                subtitle: Text('${_openRing(polys[i]).length} vértices'),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() {
                    _selectedTerritoryId = t.id;
                    _drawingTerritoryId = t.id;
                    _editingPolygonIndex = i;
                    _draftPolygon = _openRing(polys[i]);
                    _selectedDraftVertex = null;
                    _mode = HourglassMapInteractionMode.drawPolygon;
                  });
                },
              ),
            ListTile(
              leading: const Icon(Icons.add_circle_outline),
              title: const Text('Desenhar mais um polígono'),
              onTap: () {
                Navigator.pop(ctx);
                setState(() {
                  _selectedTerritoryId = t.id;
                  _drawingTerritoryId = t.id;
                  _editingPolygonIndex = null;
                  _draftPolygon = [];
                  _selectedDraftVertex = null;
                  _mode = HourglassMapInteractionMode.drawPolygon;
                });
              },
            ),
          ],
        ),
      ),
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
      await _openQuickAddressDialog(ws, geo: geo, initialTerritoryId: targetId);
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
      await _openQuickAnnotationDialog(target, geo);
      if (mounted) {
        setState(() => _mode = HourglassMapInteractionMode.browse);
      }
    }
  }

  Future<void> _openQuickNewTerritoryDialog(HourglassWorkspace ws) async {
    final nextNum = ws.territories.length + 1;
    final numberCtrl = TextEditingController(
      text: 'T-${nextNum.toString().padLeft(2, '0')}',
    );
    final localityCtrl = TextEditingController(
      text: widget.initialTagFilter ?? 'Cidade',
    );
    var colorHex = HourglassTerritory.defaultDistinctColorHex(nextNum - 1);
    var isBusiness = false;
    var drawAfter = true;

    final created = await showDialog<HourglassTerritory>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Novo Cartão no Mapa'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: numberCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nome / Número (ex: T-12)',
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
                const SizedBox(height: 10),
                const Text(
                  'Cor do polígono:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final hex in HourglassTerritory.distinctColorPalette)
                      () {
                        final c = Color(
                          int.parse('FF${hex.replaceAll('#', '')}', radix: 16),
                        );
                        final selected = colorHex == hex;
                        return GestureDetector(
                          onTap: () => setD(() => colorHex = hex),
                          child: Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              color: c,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: selected ? Colors.white : Colors.black26,
                                width: selected ? 2.5 : 1,
                              ),
                            ),
                          ),
                        );
                      }(),
                  ],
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
                    raw: {'fa_polygon_color': colorHex},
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
          _editingPolygonIndex = null;
          _draftPolygon = [];
          _mode = HourglassMapInteractionMode.drawPolygon;
        }
      });
      _showSnack(
        drawAfter
            ? 'Cartão ${created.number} criado! Toque no mapa para marcar os vértices.'
            : 'Cartão ${created.number} criado!',
      );
    }
  }

  Future<void> _openQuickAddressDialog(
    HourglassWorkspace ws, {
    GeoPointLatLng? geo,
    int? initialTerritoryId,
    HourglassTerritoryAddress? existing,
  }) async {
    if (ws.territories.isEmpty) {
      _showSnack('Crie um cartão de território primeiro.');
      return;
    }
    var selectedTid =
        existing?.territoryId ?? initialTerritoryId ?? ws.territories.first.id;
    final line1Ctrl = TextEditingController(text: existing?.line1 ?? '');
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    var dnc = existing?.dnc ?? false;
    final lat = existing?.latitude ?? geo?.latitude ?? 0;
    final lng = existing?.longitude ?? geo?.longitude ?? 0;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(
            existing == null ? 'Novo Endereço no Mapa' : 'Editar Endereço',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'GPS: ${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}',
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
            if (existing != null)
              TextButton(
                onPressed: () async {
                  await ref
                      .read(hourglassRepositoryProvider)
                      .deleteTerritoryAddress(existing.id);
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
                child: const Text(
                  'Excluir',
                  style: TextStyle(color: Colors.redAccent),
                ),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () async {
                final repo = ref.read(hourglassRepositoryProvider);
                final updated =
                    (existing ??
                            HourglassTerritoryAddress(
                              id: 0,
                              territoryId: selectedTid,
                              line1: '',
                            ))
                        .copyWith(
                          territoryId: selectedTid,
                          line1: line1Ctrl.text.trim().isNotEmpty
                              ? line1Ctrl.text.trim()
                              : 'Ponto (${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)})',
                          name: nameCtrl.text.trim(),
                          notes: notesCtrl.text.trim(),
                          dnc: dnc,
                          latitude: lat,
                          longitude: lng,
                        );
                await repo.upsertTerritoryAddress(updated);
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Salvar'),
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
      _showSnack(
        existing == null ? 'Endereço cadastrado!' : 'Endereço atualizado!',
      );
    }
  }

  Future<void> _openQuickAnnotationDialog(
    HourglassTerritory territory,
    GeoPointLatLng geo, {
    HourglassMapAnnotation? existing,
  }) async {
    final textCtrl = TextEditingController(text: existing?.label ?? '');
    var category =
        existing?.category ?? HourglassMapAnnotationCategory.landmark;
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(
            existing == null
                ? 'Nova Referência (${territory.number})'
                : 'Editar Referência (${territory.number})',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: textCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Ex: Escola, Mercado, Ponto de encontro',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<HourglassMapAnnotationCategory>(
                initialValue: category,
                decoration: const InputDecoration(
                  labelText: 'Categoria',
                  isDense: true,
                ),
                items: [
                  for (final c in HourglassMapAnnotationCategory.values)
                    DropdownMenuItem(value: c, child: Text(c.label)),
                ],
                onChanged: (v) {
                  if (v != null) setD(() => category = v);
                },
              ),
            ],
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () => Navigator.pop(ctx, '__delete__'),
                child: const Text(
                  'Excluir',
                  style: TextStyle(color: Colors.redAccent),
                ),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'save'),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    final label = textCtrl.text.trim();
    textCtrl.dispose();
    if (saved == null) return;

    final existingAnns = territory.extractAnnotations();
    final nextAnns = <HourglassMapAnnotation>[];
    if (saved == '__delete__' && existing != null) {
      for (final a in existingAnns) {
        if (a.label == existing.label &&
            (a.point.latitude - existing.point.latitude).abs() < 1e-7 &&
            (a.point.longitude - existing.point.longitude).abs() < 1e-7) {
          continue;
        }
        nextAnns.add(a);
      }
    } else if (saved == 'save' && label.isNotEmpty) {
      if (existing != null) {
        for (final a in existingAnns) {
          if (a.label == existing.label &&
              (a.point.latitude - existing.point.latitude).abs() < 1e-7 &&
              (a.point.longitude - existing.point.longitude).abs() < 1e-7) {
            nextAnns.add(
              HourglassMapAnnotation(
                label: label,
                point: a.point,
                hgType: category.code,
              ),
            );
          } else {
            nextAnns.add(a);
          }
        }
      } else {
        nextAnns.addAll([
          ...existingAnns,
          HourglassMapAnnotation(
            label: label,
            point: geo,
            hgType: category.code,
          ),
        ]);
      }
    } else {
      return;
    }

    await ref
        .read(hourglassRepositoryProvider)
        .updateTerritoryGeoData(
          territoryId: territory.id,
          annotations: nextAnns,
        );
    _showSnack(
      saved == '__delete__'
          ? 'Referência removida!'
          : 'Referência salva em ${territory.number}!',
    );
  }

  Future<void> _saveDraftPolygon(HourglassWorkspace ws) async {
    if (_editingBackdropId != null) {
      await _saveDraftBackdrop(ws);
      return;
    }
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
    final existingPolys = List<List<GeoPointLatLng>>.from(t.extractPolygons());
    if (_editingPolygonIndex != null &&
        _editingPolygonIndex! >= 0 &&
        _editingPolygonIndex! < existingPolys.length) {
      existingPolys[_editingPolygonIndex!] = closed;
    } else {
      existingPolys.add(closed);
    }
    await ref
        .read(hourglassRepositoryProvider)
        .updateTerritoryGeoData(territoryId: t.id, polygons: existingPolys);
    if (mounted) {
      setState(() {
        _mode = HourglassMapInteractionMode.browse;
        _draftPolygon = [];
        _drawingTerritoryId = null;
        _editingPolygonIndex = null;
        _selectedDraftVertex = null;
      });
      _showSnack('Limites do território ${t.number} atualizados!');
    }
  }

  Future<void> _saveDraftBackdrop(HourglassWorkspace ws) async {
    final editId = _editingBackdropId;
    if (editId == null || _draftPolygon.length < 3) {
      _showSnack('Marque pelo menos 3 pontos para formar o bairro.');
      return;
    }
    final closed = List<GeoPointLatLng>.from(_draftPolygon);
    if (closed.first.latitude != closed.last.latitude ||
        closed.first.longitude != closed.last.longitude) {
      closed.add(closed.first);
    }
    final repo = ref.read(hourglassRepositoryProvider);
    if (editId == '__new__') {
      final nameCtrl = TextEditingController(
        text: 'Bairro ${ws.backdropPolygons.length + 1}',
      );
      final pickedName = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Nome do Novo Bairro'),
          content: TextField(
            controller: nameCtrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Nome do bairro / área',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, nameCtrl.text.trim()),
              child: const Text('Salvar bairro'),
            ),
          ],
        ),
      );
      nameCtrl.dispose();
      if (pickedName == null || pickedName.isEmpty) return;
      final newBg = HourglassBackdropPolygon(
        id: 'bg_${DateTime.now().microsecondsSinceEpoch}',
        name: pickedName,
        colorHex: HourglassTerritory.defaultDistinctColorHex(
          ws.backdropPolygons.length,
        ),
        rings: [closed],
        visible: true,
      );
      await repo.saveBackdropPolygons([
        ...ws.backdropPolygons,
        newBg,
      ], settings: ws.backdropSettings.copyWith(enabled: true));
      if (mounted) {
        setState(() {
          _mode = HourglassMapInteractionMode.browse;
          _draftPolygon = [];
          _editingBackdropId = null;
          _selectedDraftVertex = null;
        });
        _showSnack('Bairro "$pickedName" criado!');
      }
      return;
    }

    final nextList = [
      for (final bg in ws.backdropPolygons)
        if (bg.id == editId) bg.copyWith(rings: [closed]) else bg,
    ];
    await repo.saveBackdropPolygons(nextList);
    if (mounted) {
      setState(() {
        _mode = HourglassMapInteractionMode.browse;
        _draftPolygon = [];
        _editingBackdropId = null;
        _selectedDraftVertex = null;
      });
      _showSnack('Limites do bairro atualizados!');
    }
  }

  Future<void> _deleteActivePolygon(HourglassWorkspace ws) async {
    final tid = _drawingTerritoryId;
    final idx = _editingPolygonIndex;
    if (tid == null || idx == null) return;
    final t = ws.territories.where((x) => x.id == tid).firstOrNull;
    if (t == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Excluir este polígono de ${t.number}?'),
        content: const Text('Os endereços e histórico S-13 serão preservados.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Excluir polígono'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final polys = List<List<GeoPointLatLng>>.from(t.extractPolygons());
    if (idx >= 0 && idx < polys.length) {
      polys.removeAt(idx);
      await ref
          .read(hourglassRepositoryProvider)
          .updateTerritoryGeoData(territoryId: t.id, polygons: polys);
    }
    if (mounted) {
      setState(() {
        _mode = HourglassMapInteractionMode.browse;
        _draftPolygon = [];
        _drawingTerritoryId = null;
        _editingPolygonIndex = null;
        _selectedDraftVertex = null;
        _fitRevision++;
      });
      _showSnack('Polígono removido de ${t.number}.');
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
                'Desenhar / editar polígono de qual cartão?',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const Divider(height: 1),
            for (final t in ws.territories)
              ListTile(
                leading: CircleAvatar(
                  radius: 10,
                  backgroundColor: Color(t.resolvedPolygonColorInt()),
                ),
                title: Text('${t.number} — ${t.locality}'),
                subtitle: Text(
                  t.extractPolygons().isEmpty
                      ? 'Sem polígono'
                      : '${t.extractPolygons().length} polígono(s)',
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _startEditingTerritoryPolygon(t);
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
          initialChildSize: 0.6,
          maxChildSize: 0.9,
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
                    backgroundColor: Color(
                      h.territory.resolvedPolygonColorInt(),
                    ),
                  ),
                  title: Text(
                    '${h.territory.number} — ${h.territory.locality}',
                  ),
                  subtitle: Text(
                    h.activeCheckout != null
                        ? 'Em campo com ${h.currentHolderName ?? "-"} desde ${AppDateUtils.formatIsoToBr(h.activeCheckout!.start)}'
                        : h.healthStatus.label,
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.polyline_rounded, size: 18),
                    tooltip: 'Ajustar polígono no mapa',
                    onPressed: () {
                      Navigator.pop(ctx);
                      _startEditingTerritoryPolygon(h.territory);
                    },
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
                'Criar / Gerenciar no Mapa Geral',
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
              title: const Text('Desenhar / Ajustar Polígono'),
              onTap: () {
                Navigator.pop(ctx);
                _showPolygonTargetPicker(ws);
              },
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome_rounded),
              title: const Text('Central Avançada (Auditoria & Lote)'),
              onTap: () {
                Navigator.pop(ctx);
                showTerritoryManagementCenterSheet(
                  context,
                  ref,
                  ws: ws,
                  onJumpToTerritory: (tid) =>
                      setState(() => _selectedTerritoryId = tid),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showQuickCheckoutOrReturn(
    HourglassWorkspace ws,
    HourglassTerritoryHealth health,
  ) async {
    final active = health.activeCheckout;
    final repo = ref.read(hourglassRepositoryProvider);
    if (active != null) {
      var returnDate = DateTime.now();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setD) => AlertDialog(
            title: Text('Finalizar / Devolver ${health.territory.number}?'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Retirado em ${AppDateUtils.formatIsoToBr(active.start)} por ${health.currentHolderName ?? "-"}.',
                ),
                const SizedBox(height: 10),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event_available_outlined),
                  title: const Text('Data de finalização'),
                  subtitle: Text(AppDateUtils.formatDate(returnDate)),
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: returnDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2035),
                    );
                    if (picked != null) setD(() => returnDate = picked);
                  },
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
                child: const Text('Confirmar devolução'),
              ),
            ],
          ),
        ),
      );
      if (ok == true) {
        await repo.returnTerritory(recordId: active.id, endDate: returnDate);
        _showSnack('Território ${health.territory.number} devolvido!');
      }
      return;
    }
    final pubs = ws.publishers.where((p) => !p.isInactive).toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    if (pubs.isEmpty) {
      _showSnack('Cadastre um publicador primeiro.');
      return;
    }
    var pubId = pubs.first.id;
    var startDate = DateTime.now();
    DateTime? endDate;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('Designar ${health.territory.number} (S-13)'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int>(
                  initialValue: pubId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Publicador'),
                  items: [
                    for (final p in pubs)
                      DropdownMenuItem(value: p.id, child: Text(p.fullName)),
                  ],
                  onChanged: (v) {
                    if (v != null) setD(() => pubId = v);
                  },
                ),
                const SizedBox(height: 8),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.date_range),
                  title: const Text('Data de retirada'),
                  subtitle: Text(AppDateUtils.formatDate(startDate)),
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: startDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2035),
                    );
                    if (picked != null) setD(() => startDate = picked);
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
                          onPressed: () => setD(() => endDate = null),
                        )
                      : null,
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: endDate ?? startDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2035),
                    );
                    if (picked != null) setD(() => endDate = picked);
                  },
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
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirmar S-13'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await repo.checkoutTerritory(
        territoryId: health.territory.id,
        userId: pubId,
        startDate: startDate,
        endDate: endDate,
      );
      _showSnack('Território ${health.territory.number} salvo no S-13!');
    }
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
    for (var i = 0; i < filtered.length; i++) {
      final h = filtered[i];
      final t = h.territory;
      final polys = t.extractPolygons();
      final anns = t.extractAnnotations();
      final addrs = addrsByTid[t.id] ?? const [];
      if (polys.isEmpty &&
          anns.isEmpty &&
          !addrs.any((a) => a.hasValidCoordinates)) {
        continue;
      }
      final baseColor = _territoryColor(h, i);
      layers.add(
        HourglassSlippyTerritoryLayer(
          territory: t,
          polygons: polys,
          annotations: anns,
          addresses: addrs,
          strokeColor: baseColor,
          fillColor: baseColor.withValues(alpha: 0.26),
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
              backdropPolygons: ws.effectiveBackdropPolygons,
              showBackdropLabels: ws.backdropSettings.showLabels,
              backdropFillOpacity: ws.backdropSettings.fillOpacity,
              initialLayerStyle: _layerStyle,
              mode: _mode,
              draftPolygonRing: _mode == HourglassMapInteractionMode.drawPolygon
                  ? _draftPolygon
                  : null,
              selectedVertexIndex: _selectedDraftVertex,
              editingTerritoryId:
                  _mode == HourglassMapInteractionMode.drawPolygon
                  ? _drawingTerritoryId
                  : null,
              editingPolygonIndex:
                  _mode == HourglassMapInteractionMode.drawPolygon
                  ? _editingPolygonIndex
                  : null,
              fitRevision: _fitRevision,
              onLayerStyleChanged: (s) => setState(() => _layerStyle = s),
              onTerritoryTap: (t) {
                if (_mode == HourglassMapInteractionMode.browse) {
                  setState(() => _selectedTerritoryId = t.id);
                }
              },
              onAddressTap: (addr) {
                if (_mode == HourglassMapInteractionMode.browse) {
                  _openQuickAddressDialog(ws, existing: addr);
                }
              },
              onAnnotationTap: (ann) {
                if (_mode != HourglassMapInteractionMode.browse) return;
                HourglassTerritory? owner;
                for (final t in ws.territories) {
                  if (t.extractAnnotations().any(
                    (a) =>
                        a.label == ann.label &&
                        (a.point.latitude - ann.point.latitude).abs() < 1e-7 &&
                        (a.point.longitude - ann.point.longitude).abs() < 1e-7,
                  )) {
                    owner = t;
                    break;
                  }
                }
                if (owner != null) {
                  _openQuickAnnotationDialog(owner, ann.point, existing: ann);
                } else {
                  _showSnack('Referência: ${ann.label}');
                }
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
              onDraftMidpointTap: (insertAfter, pt) {
                setState(() {
                  final copy = List<GeoPointLatLng>.from(_draftPolygon);
                  final pos = (insertAfter + 1).clamp(0, copy.length);
                  copy.insert(pos, pt);
                  _draftPolygon = copy;
                  _selectedDraftVertex = pos;
                });
              },
              onDraftVertexLongPress: (idx) {
                if (_draftPolygon.length <= 3) {
                  _showSnack('O polígono precisa ter pelo menos 3 vértices.');
                  return;
                }
                setState(() {
                  final copy = List<GeoPointLatLng>.from(_draftPolygon);
                  if (idx >= 0 && idx < copy.length) copy.removeAt(idx);
                  _draftPolygon = copy;
                  _selectedDraftVertex = null;
                });
              },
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
                            ButtonSegment(
                              value: 'distinct',
                              label: Text('Cores'),
                            ),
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
                    FilledButton.tonalIcon(
                      key: const Key('btn_fullscreen_bairros'),
                      icon: const Icon(Icons.layers_outlined, size: 17),
                      label: Text(
                        ws.backdropPolygons.isEmpty
                            ? 'Bairros'
                            : 'Bairros (${ws.effectiveBackdropPolygons.length})',
                      ),
                      onPressed: () => showBackdropManagerDialog(
                        context,
                        onCreateNewOnMap: () => setState(() {
                          _selectedTerritoryId = null;
                          _drawingTerritoryId = null;
                          _editingPolygonIndex = null;
                          _editingBackdropId = '__new__';
                          _draftPolygon = [];
                          _selectedDraftVertex = null;
                          _mode = HourglassMapInteractionMode.drawPolygon;
                        }),
                        onEditBoundaryOnMap: (bg) {
                          if (bg.rings.isEmpty) return;
                          setState(() {
                            _selectedTerritoryId = null;
                            _drawingTerritoryId = null;
                            _editingPolygonIndex = null;
                            _editingBackdropId = bg.id;
                            _draftPolygon = _openRing(bg.rings.first);
                            _selectedDraftVertex = null;
                            _mode = HourglassMapInteractionMode.drawPolygon;
                          });
                        },
                      ),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('btn_fullscreen_poster_pdf'),
                      icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                      label: const Text('Poster 50m'),
                      onPressed: () => showPosterPdfExportDialog(
                        context,
                        ws: ws,
                        initialTargets: [for (final h in filtered) h.territory],
                        initialScopeLabel: widget.initialTagFilter != null
                            ? '${widget.initialTagFilter} (${filtered.length})'
                            : 'Visíveis no mapa (${filtered.length})',
                        initialLayerStyle: _layerStyle,
                      ),
                    ),
                    IconButton.filledTonal(
                      tooltip: 'Gerar cores distintas para todos',
                      icon: const Icon(Icons.palette_outlined),
                      onPressed: () async {
                        final n = await ref
                            .read(hourglassRepositoryProvider)
                            .assignDistinctColorsToAllTerritories();
                        setState(() => _colorMode = 'distinct');
                        _showSnack(
                          'Cores distintas aplicadas a $n territórios!',
                        );
                      },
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
          // Active drawing / polygon editing banner
          if (_mode != HourglassMapInteractionMode.browse)
            Positioned(
              left: 12,
              right: 12,
              bottom: 24,
              child: SafeArea(
                child: Card(
                  color: const Color(0xFF0F172A),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Text(
                          switch (_mode) {
                            HourglassMapInteractionMode.drawPolygon =>
                              _editingBackdropId == '__new__'
                                  ? 'Novo bairro (${_draftPolygon.length} pts) · toque no mapa'
                                  : _editingBackdropId != null
                                  ? 'Ajustando limites do bairro (${_draftPolygon.length} vértices)'
                                  : _editingPolygonIndex != null
                                  ? 'Ajustando limites (${_draftPolygon.length} vértices) · arraste ou toque "+"'
                                  : 'Novo polígono (${_draftPolygon.length} pts)',
                            HourglassMapInteractionMode.addAddress =>
                              'Toque no mapa para cadastrar novo endereço',
                            HourglassMapInteractionMode.addAnnotation =>
                              'Toque no mapa para adicionar referência',
                            _ => '',
                          },
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 12.5,
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_mode ==
                                    HourglassMapInteractionMode.drawPolygon &&
                                _selectedDraftVertex != null &&
                                _draftPolygon.length > 3)
                              IconButton(
                                tooltip: 'Remover vértice selecionado',
                                icon: const Icon(
                                  Icons.delete_forever_rounded,
                                  color: Colors.redAccent,
                                ),
                                onPressed: () => setState(() {
                                  final copy = List<GeoPointLatLng>.from(
                                    _draftPolygon,
                                  );
                                  copy.removeAt(_selectedDraftVertex!);
                                  _draftPolygon = copy;
                                  _selectedDraftVertex = null;
                                }),
                              ),
                            if (_mode ==
                                    HourglassMapInteractionMode.drawPolygon &&
                                _editingPolygonIndex != null)
                              IconButton(
                                tooltip: 'Excluir polígono inteiro',
                                icon: const Icon(
                                  Icons.layers_clear_rounded,
                                  color: Colors.amberAccent,
                                ),
                                onPressed: () => _deleteActivePolygon(ws),
                              ),
                            if (_mode ==
                                    HourglassMapInteractionMode.drawPolygon &&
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
                                  _selectedDraftVertex = null;
                                }),
                              ),
                            if (_mode ==
                                    HourglassMapInteractionMode.drawPolygon &&
                                _draftPolygon.length >= 3)
                              FilledButton(
                                onPressed: () => _saveDraftPolygon(ws),
                                child: const Text('Salvar Limites'),
                              ),
                            IconButton(
                              tooltip: 'Cancelar modo',
                              icon: const Icon(
                                Icons.close,
                                color: Colors.white70,
                              ),
                              onPressed: () => setState(() {
                                _mode = HourglassMapInteractionMode.browse;
                                _draftPolygon = [];
                                _drawingTerritoryId = null;
                                _editingPolygonIndex = null;
                                _editingBackdropId = null;
                                _selectedDraftVertex = null;
                              }),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          // Selected territory full-editing panel directly on Mapa Geral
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
                            Container(
                              width: 14,
                              height: 14,
                              margin: const EdgeInsets.only(right: 8),
                              decoration: BoxDecoration(
                                color: Color(
                                  selectedHealth.territory
                                      .resolvedPolygonColorInt(),
                                ),
                                shape: BoxShape.circle,
                              ),
                            ),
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
                              ? 'Em campo com ${selectedHealth.currentHolderName ?? "-"} desde ${AppDateUtils.formatIsoToBr(active.start)}'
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
                              key: const Key('btn_overview_adjust_polygon'),
                              icon: const Icon(
                                Icons.polyline_rounded,
                                size: 16,
                              ),
                              label: Text(
                                selectedHealth.territory
                                        .extractPolygons()
                                        .isEmpty
                                    ? 'Desenhar Polígono'
                                    : 'Ajustar Limites',
                              ),
                              onPressed: () => _startEditingTerritoryPolygon(
                                selectedHealth.territory,
                              ),
                            ),
                            OutlinedButton.icon(
                              key: const Key('btn_overview_change_color'),
                              icon: const Icon(
                                Icons.palette_outlined,
                                size: 16,
                              ),
                              label: const Text('Cor'),
                              onPressed: () => showTerritoryColorPickerDialog(
                                context,
                                ref,
                                territory: selectedHealth.territory,
                              ),
                            ),
                            OutlinedButton.icon(
                              key: const Key('btn_overview_edit_details'),
                              icon: const Icon(Icons.edit_outlined, size: 16),
                              label: const Text('Nome / Dados'),
                              onPressed: () => showTerritoryDetailsEditorDialog(
                                context,
                                ref,
                                territory: selectedHealth.territory,
                              ),
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(
                                Icons.assignment_turned_in_outlined,
                                size: 16,
                              ),
                              label: Text(
                                selectedHealth.activeCheckout != null
                                    ? 'Devolver S-13'
                                    : 'Designar S-13',
                              ),
                              onPressed: () => _showQuickCheckoutOrReturn(
                                ws,
                                selectedHealth,
                              ),
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(
                                Icons.copy_all_rounded,
                                size: 16,
                              ),
                              label: const Text('Clonar'),
                              onPressed: () async {
                                final cloned = await showCloneTerritoryDialog(
                                  context,
                                  ref,
                                  source: selectedHealth.territory,
                                );
                                if (cloned != null && mounted) {
                                  setState(
                                    () => _selectedTerritoryId = cloned.id,
                                  );
                                }
                              },
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(
                                Icons.list_alt_rounded,
                                size: 16,
                              ),
                              label: const Text('Endereços'),
                              onPressed: () async {
                                await HourglassGeoJsonMapDialog.show(
                                  context,
                                  selectedHealth.territory.id,
                                );
                                if (mounted) {
                                  setState(() => _fitRevision++);
                                }
                              },
                            ),
                            PopupMenuButton<String>(
                              icon: const Icon(Icons.more_horiz_rounded),
                              tooltip: 'Mais ações',
                              onSelected: (act) async {
                                final t = selectedHealth.territory;
                                if (act == 'add_poly') {
                                  setState(() {
                                    _drawingTerritoryId = t.id;
                                    _editingPolygonIndex = null;
                                    _draftPolygon = [];
                                    _mode =
                                        HourglassMapInteractionMode.drawPolygon;
                                  });
                                } else if (act == 'add_addr') {
                                  setState(() {
                                    _mode =
                                        HourglassMapInteractionMode.addAddress;
                                  });
                                } else if (act == 'add_ann') {
                                  setState(() {
                                    _mode = HourglassMapInteractionMode
                                        .addAnnotation;
                                  });
                                } else if (act == 'export_kml') {
                                  final addrs = ws.territoryAddresses
                                      .where((a) => a.territoryId == t.id)
                                      .toList();
                                  final bytes =
                                      HourglassTerritoryKmlExporter.buildKmlBytes(
                                        territory: t,
                                        addresses: addrs,
                                      );
                                  final safe = t.number.trim().replaceAll(
                                    RegExp(r'[^A-Za-z0-9_-]'),
                                    '_',
                                  );
                                  await BinaryFileSaver.saveBytes(
                                    fileName: 'territorio_$safe.kml',
                                    bytes: bytes,
                                    mimeType:
                                        'application/vnd.google-earth.kml+xml',
                                    dialogTitle:
                                        'Exportar KML para Google My Maps',
                                  );
                                  _showSnack(
                                    'KML "territorio_$safe.kml" exportado!',
                                  );
                                } else if (act == 'poster_pdf') {
                                  await showPosterPdfExportDialog(
                                    context,
                                    ws: ws,
                                    initialTargets: [t],
                                    initialScopeLabel: 'Cartão ${t.number}',
                                    initialLayerStyle: _layerStyle,
                                  );
                                } else if (act == 'pdf' &&
                                    widget.onExportMapsPdf != null) {
                                  await widget.onExportMapsPdf!([t]);
                                } else if (act == 'copy_s13') {
                                  await showS13CopySheet(
                                    context,
                                    ws: ws,
                                    singleTerritory: t,
                                  );
                                } else if (act == 'paste_s13') {
                                  await showS13PasteDialog(
                                    context,
                                    ref,
                                    ws: ws,
                                    singleTerritory: t,
                                  );
                                } else if (act == 'clear_s13') {
                                  await showS13ClearConfirmDialog(
                                    context,
                                    ref,
                                    ws: ws,
                                    singleTerritory: t,
                                  );
                                } else if (act == 'delete') {
                                  final ok = await showDialog<bool>(
                                    context: context,
                                    builder: (ctx) => AlertDialog(
                                      title: Text('Excluir ${t.number}?'),
                                      content: const Text(
                                        'Remove o cartão, endereços e histórico S-13 vinculados.',
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, false),
                                          child: const Text('Cancelar'),
                                        ),
                                        FilledButton(
                                          style: FilledButton.styleFrom(
                                            backgroundColor: Colors.redAccent,
                                          ),
                                          onPressed: () =>
                                              Navigator.pop(ctx, true),
                                          child: const Text('Excluir'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (ok == true) {
                                    await ref
                                        .read(hourglassRepositoryProvider)
                                        .deleteTerritory(t.id);
                                    if (mounted) {
                                      setState(
                                        () => _selectedTerritoryId = null,
                                      );
                                      _showSnack(
                                        'Território ${t.number} excluído.',
                                      );
                                    }
                                  }
                                }
                              },
                              itemBuilder: (_) => [
                                const PopupMenuItem(
                                  value: 'add_poly',
                                  child: Text('Adicionar outro polígono'),
                                ),
                                const PopupMenuItem(
                                  value: 'add_addr',
                                  child: Text('Adicionar endereço neste mapa'),
                                ),
                                const PopupMenuItem(
                                  value: 'add_ann',
                                  child: Text(
                                    'Adicionar referência neste mapa',
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'copy_s13',
                                  child: Text(
                                    'Copiar entradas/saídas deste cartão',
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'paste_s13',
                                  child: Text('Colar marcações neste cartão'),
                                ),
                                const PopupMenuItem(
                                  value: 'clear_s13',
                                  child: Text(
                                    'Apagar histórico S-13 deste cartão',
                                  ),
                                ),
                                if (widget.onExportMapsPdf != null)
                                  const PopupMenuItem(
                                    value: 'pdf',
                                    child: Text('Exportar PDF do cartão'),
                                  ),
                                const PopupMenuItem(
                                  value: 'export_kml',
                                  child: Text('Exportar KML (Google My Maps)'),
                                ),
                                const PopupMenuItem(
                                  value: 'poster_pdf',
                                  child: Text(
                                    'Exportar Poster PDF 50m (Alta Def.)',
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'delete',
                                  child: Text(
                                    'Excluir território',
                                    style: TextStyle(color: Colors.redAccent),
                                  ),
                                ),
                              ],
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
