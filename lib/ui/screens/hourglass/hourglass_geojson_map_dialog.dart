import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_logger.dart';
import '../../../hourglass/hourglass_map_pdf_service.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../reports/binary_file_saver.dart';
import '../../../territory/geolocation_helper.dart';
import '../../../territory/routing/external_navigation_launcher.dart';
import '../../../territory/tile_cache/tile_cache_service.dart';
import '../../providers.dart';
import 'hourglass_slippy_map_widget.dart';

/// Modal interativo offline-first com mapa real (OSM / Satélite / Relevo / MBTiles),
/// desenho/ajuste de polígonos GeoJSON, cadastro/edição de endereços e marcações,
/// navegação externa e geração de PDF cartográfico completo do território.
class HourglassGeoJsonMapDialog extends ConsumerStatefulWidget {
  final int territoryId;

  const HourglassGeoJsonMapDialog({super.key, required this.territoryId});

  static Future<void> show(BuildContext context, int territoryId) {
    return showDialog<void>(
      context: context,
      builder: (_) => HourglassGeoJsonMapDialog(territoryId: territoryId),
    );
  }

  @override
  ConsumerState<HourglassGeoJsonMapDialog> createState() =>
      _HourglassGeoJsonMapDialogState();
}

class _HourglassGeoJsonMapDialogState
    extends ConsumerState<HourglassGeoJsonMapDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _onlyDnc = false;
  bool _busyPdf = false;
  MapLayerStyle _mapStyle = TileCacheService.instance.activeStyle;
  HourglassMapInteractionMode _mode = HourglassMapInteractionMode.browse;
  int _fitRevision = 0;

  // Estado do editor de polígonos GeoJSON
  List<List<GeoPointLatLng>> _editingPolygons = [];
  int _activePolygonIndex = 0;
  int? _selectedVertexIdx;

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

  void _enterPolygonEdit(HourglassTerritory territory) {
    final polys = territory.extractPolygons();
    setState(() {
      _mode = HourglassMapInteractionMode.drawPolygon;
      _editingPolygons = [
        for (final ring in polys) List<GeoPointLatLng>.from(ring),
      ];
      if (_editingPolygons.isEmpty) {
        _editingPolygons.add(<GeoPointLatLng>[]);
      }
      _activePolygonIndex = 0;
      _selectedVertexIdx = null;
    });
  }

  List<GeoPointLatLng> get _activeRing =>
      (_activePolygonIndex >= 0 &&
          _activePolygonIndex < _editingPolygons.length)
      ? _editingPolygons[_activePolygonIndex]
      : const <GeoPointLatLng>[];

  Future<void> _savePolygons(HourglassTerritory territory) async {
    try {
      final validRings = _editingPolygons.where((r) => r.length >= 3).toList();
      await ref
          .read(hourglassRepositoryProvider)
          .updateTerritoryGeoData(
            territoryId: territory.id,
            polygons: validRings,
          );
      if (!mounted) return;
      setState(() {
        _mode = HourglassMapInteractionMode.browse;
        _selectedVertexIdx = null;
        _fitRevision++;
      });
      _showSnack(
        validRings.isEmpty
            ? 'Polígonos removidos deste território.'
            : 'Divisa GeoJSON salva (${validRings.length} polígono(s))!',
      );
    } catch (e, st) {
      AppLogger.warning('Erro ao salvar polígono GeoJSON do território', e, st);
      _showSnack('Falha ao salvar divisa: $e', isError: true);
    }
  }

  Future<void> _openRawGeoJsonEditor(HourglassTerritory territory) async {
    final currentJson = HourglassTerritory.encodeMultiPolygonJson(
      _editingPolygons,
    );
    final ctrl = TextEditingController(text: currentJson);
    try {
      final result = await showDialog<String>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: Text('GeoJSON da Divisa — ${territory.number}'),
          content: SizedBox(
            width: 500,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Aceita GeoJSON Polygon, MultiPolygon ou FeatureCollection.',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: ctrl,
                  maxLines: 9,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                  decoration: const InputDecoration(
                    hintText: '{"type": "MultiPolygon", "coordinates": [...]}',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton.icon(
              icon: const Icon(Icons.copy, size: 16),
              label: const Text('Copiar'),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: ctrl.text));
                _showSnack('GeoJSON copiado para a área de transferência.');
              },
            ),
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dCtx, ctrl.text),
              child: const Text('Aplicar'),
            ),
          ],
        ),
      );
      if (result == null) return;
      final trimmed = result.trim();
      if (trimmed.isEmpty) {
        setState(() {
          _editingPolygons = [<GeoPointLatLng>[]];
          _activePolygonIndex = 0;
          _selectedVertexIdx = null;
        });
        return;
      }
      // Valida usando parser GeoJSON do modelo
      final probe = territory.copyWith(boundariesJson: trimmed);
      final parsed = probe.extractPolygons();
      if (parsed.isEmpty) {
        _showSnack(
          'Não foi possível identificar nenhum polígono válido nesse GeoJSON.',
          isError: true,
        );
        return;
      }
      setState(() {
        _editingPolygons = parsed
            .map((r) => List<GeoPointLatLng>.from(r))
            .toList();
        _activePolygonIndex = 0;
        _selectedVertexIdx = null;
      });
    } catch (e, st) {
      AppLogger.warning('Falha ao interpretar GeoJSON colado', e, st);
      _showSnack('GeoJSON inválido: $e', isError: true);
    } finally {
      ctrl.dispose();
    }
  }

  Future<void> _showAddOrEditAddressDialog(
    HourglassTerritory territory, {
    HourglassTerritoryAddress? existing,
    GeoPointLatLng? pickedCoord,
    List<HourglassTerritoryAddress> allAddresses = const [],
  }) async {
    final line1Ctrl = TextEditingController(text: existing?.line1 ?? '');
    final line2Ctrl = TextEditingController(text: existing?.line2 ?? '');
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final phoneCtrl = TextEditingController(text: existing?.phone ?? '');
    final langCtrl = TextEditingController(text: existing?.lang ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');

    final fallback =
        pickedCoord ??
        (existing?.latitude != null && existing?.longitude != null
            ? GeoPointLatLng(existing!.latitude!, existing.longitude!)
            : territory.centroidPoint(linkedAddresses: allAddresses));
    final latCtrl = TextEditingController(
      text: fallback?.latitude.toStringAsFixed(6) ?? '',
    );
    final lonCtrl = TextEditingController(
      text: fallback?.longitude.toStringAsFixed(6) ?? '',
    );
    var isDnc = existing?.dnc ?? false;

    try {
      final action = await showDialog<String>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              existing == null
                  ? 'Novo Endereço — ${territory.number}'
                  : 'Editar Endereço — ${existing.displayTitle}',
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: line1Ctrl,
                      decoration: const InputDecoration(
                        labelText: 'Rua / Código da Casa (ex: D015)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: line2Ctrl,
                      decoration: const InputDecoration(
                        labelText: 'Número / Complemento / Quadra',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: nameCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Morador (opcional)',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: phoneCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Telefone',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: langCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Idioma (opcional, ex: Ticuna, Espanhol)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: notesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText:
                            'Observações (referência, horário, motivo DNC)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: latCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              signed: true,
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Latitude',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: lonCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              signed: true,
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Longitude',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        IconButton(
                          tooltip: 'Capturar GPS atual',
                          icon: const Icon(Icons.my_location),
                          onPressed: () async {
                            final res =
                                await GeolocationHelper.getCurrentLocationWithStatus();
                            final c = res.coordinates;
                            if (res.isSuccess && c != null) {
                              setDState(() {
                                latCtrl.text = c.latitude.toStringAsFixed(6);
                                lonCtrl.text = c.longitude.toStringAsFixed(6);
                              });
                            } else {
                              _showSnack(res.userMessage, isError: true);
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Não Bater (DNC)'),
                      value: isDnc,
                      onChanged: (v) => setDState(() => isDnc = v),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              if (existing != null)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.redAccent,
                  ),
                  onPressed: () => Navigator.pop(dCtx, 'delete'),
                  child: const Text('Excluir'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(dCtx, 'cancel'),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dCtx, 'save'),
                child: Text(existing == null ? 'Adicionar' : 'Salvar'),
              ),
            ],
          ),
        ),
      );
      if (action == 'delete' && existing != null) {
        await ref
            .read(hourglassRepositoryProvider)
            .deleteTerritoryAddress(existing.id);
        return;
      }
      if (action != 'save') return;
      if (line1Ctrl.text.trim().isEmpty &&
          nameCtrl.text.trim().isEmpty &&
          notesCtrl.text.trim().isEmpty) {
        return;
      }
      final parsedLat = double.tryParse(
        latCtrl.text.trim().replaceAll(',', '.'),
      );
      final parsedLon = double.tryParse(
        lonCtrl.text.trim().replaceAll(',', '.'),
      );

      final nextAddr = HourglassTerritoryAddress(
        id: existing?.id ?? 0,
        territoryId: territory.id,
        sortOrder: existing?.sortOrder ?? allAddresses.length + 1,
        line1: line1Ctrl.text.trim(),
        line2: line2Ctrl.text.trim(),
        city: existing?.city.isNotEmpty == true
            ? existing!.city
            : territory.locality,
        state: existing?.state ?? '',
        postalcode: existing?.postalcode ?? '',
        notes: notesCtrl.text.trim(),
        name: nameCtrl.text.trim(),
        phone: phoneCtrl.text.trim(),
        lastWorked: existing?.lastWorked,
        lastWorkedBy: existing?.lastWorkedBy,
        dnc: isDnc,
        lang: langCtrl.text.trim(),
        status: existing?.status ?? '',
        latitude: parsedLat,
        longitude: parsedLon,
        hideOnMap: existing?.hideOnMap ?? false,
        tags: existing?.tags ?? const [],
        raw: existing?.raw ?? const {},
      );
      await ref
          .read(hourglassRepositoryProvider)
          .upsertTerritoryAddress(nextAddr);
      if (!mounted) return;
      setState(() => _mode = HourglassMapInteractionMode.browse);
    } catch (e, st) {
      AppLogger.warning('Falha ao salvar endereço Hourglass', e, st);
      _showSnack('Erro ao salvar endereço: $e', isError: true);
    } finally {
      line1Ctrl.dispose();
      line2Ctrl.dispose();
      nameCtrl.dispose();
      phoneCtrl.dispose();
      langCtrl.dispose();
      notesCtrl.dispose();
      latCtrl.dispose();
      lonCtrl.dispose();
    }
  }

  Future<void> _showAddOrEditAnnotationDialog(
    HourglassTerritory territory, {
    GeoPointLatLng? pickedCoord,
    HourglassMapAnnotation? existing,
  }) async {
    final annotations = territory.extractAnnotations();
    final labelCtrl = TextEditingController(text: existing?.label ?? '');
    try {
      final action = await showDialog<String>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: Text(
            existing == null ? 'Nova Marcação no Mapa' : 'Editar Marcação',
          ),
          content: TextField(
            controller: labelCtrl,
            decoration: const InputDecoration(
              labelText: 'Rótulo (ex: 01, Ponto de Saída, Escola)',
            ),
          ),
          actions: [
            if (existing != null)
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
      );

      final updated = List<HourglassMapAnnotation>.from(annotations);
      if (action == 'delete' && existing != null) {
        updated.removeWhere(
          (a) =>
              a.label == existing.label &&
              (a.point.latitude - existing.point.latitude).abs() < 1e-7 &&
              (a.point.longitude - existing.point.longitude).abs() < 1e-7,
        );
      } else if (action == 'save') {
        final lbl = labelCtrl.text.trim();
        if (lbl.isEmpty) return;
        if (existing != null) {
          final idx = updated.indexWhere(
            (a) =>
                a.label == existing.label &&
                (a.point.latitude - existing.point.latitude).abs() < 1e-7,
          );
          final replacement = HourglassMapAnnotation(
            label: lbl,
            point: existing.point,
            hgType: existing.hgType,
            raw: existing.raw,
          );
          if (idx >= 0) {
            updated[idx] = replacement;
          } else {
            updated.add(replacement);
          }
        } else if (pickedCoord != null) {
          updated.add(HourglassMapAnnotation(label: lbl, point: pickedCoord));
        }
      } else {
        return;
      }

      await ref
          .read(hourglassRepositoryProvider)
          .updateTerritoryGeoData(
            territoryId: territory.id,
            annotations: updated,
          );
      if (!mounted) return;
      setState(() => _mode = HourglassMapInteractionMode.browse);
    } catch (e, st) {
      AppLogger.warning('Falha ao atualizar marcação no mapa GeoJSON', e, st);
      _showSnack('Erro ao salvar marcação: $e', isError: true);
    } finally {
      labelCtrl.dispose();
    }
  }

  Future<void> _exportTerritoryPdf(
    HourglassWorkspace ws,
    HourglassTerritory territory,
  ) async {
    setState(() => _busyPdf = true);
    try {
      final bytes = await HourglassMapPdfService.generateTerritoryMapPdfBytes(
        ws,
        [territory],
        tileStyle: _mapStyle,
      );
      final safeNum = territory.number.replaceAll(
        RegExp(r'[^A-Za-z0-9_-]'),
        '_',
      );
      final fileName = 'mapa_territorio_$safeNum.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Mapa PDF — ${territory.number}',
      );
      _showSnack('PDF "$fileName" gerado com sucesso!');
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar PDF do mapa GeoJSON', e, st);
      _showSnack('Erro ao gerar PDF do mapa: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyPdf = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws =
        ref.watch(hourglassWorkspaceStreamProvider).value ??
        const HourglassWorkspace();
    final territory = ws.territories
        .where((t) => t.id == widget.territoryId)
        .firstOrNull;
    if (territory == null) {
      return AlertDialog(
        title: const Text('Território não encontrado'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      );
    }

    final addresses = ws.territoryAddresses
        .where((a) => a.territoryId == territory.id)
        .toList();
    final polygons = _mode == HourglassMapInteractionMode.drawPolygon
        ? [
            for (var i = 0; i < _editingPolygons.length; i++)
              if (i != _activePolygonIndex) _editingPolygons[i],
          ]
        : territory.extractPolygons();
    final annotations = territory.extractAnnotations();

    final q = _searchCtrl.text.trim().toLowerCase();
    final filteredAddr = addresses.where((a) {
      if (_onlyDnc && !a.dnc) return false;
      if (q.isEmpty) return true;
      return a.displayTitle.toLowerCase().contains(q) ||
          a.notes.toLowerCase().contains(q) ||
          a.name.toLowerCase().contains(q);
    }).toList();

    final isWide = MediaQuery.of(context).size.width >= 820;
    final centroid = territory.centroidPoint(linkedAddresses: addresses);
    final tagsBadge = territory.tags.isNotEmpty
        ? territory.tags.join(' · ')
        : territory.locality;

    return Dialog(
      insetPadding: const EdgeInsets.all(14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1140, maxHeight: 780),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: const Color(0xFF1B365D),
              child: Row(
                children: [
                  const Icon(Icons.map_rounded, color: Colors.white),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${territory.number} · $tagsBadge',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 15.5,
                          ),
                        ),
                        Text(
                          '${territory.extractPolygons().length} polígono(s) · ${annotations.length} marcação(ões) · ${addresses.length} endereço(s) (${addresses.where((a) => a.dnc).length} DNC)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFBFDBFE),
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.16),
                      foregroundColor: Colors.white,
                    ),
                    icon: _busyPdf
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.picture_as_pdf_outlined, size: 16),
                    label: const Text('PDF Mapa'),
                    onPressed: _busyPdf
                        ? null
                        : () => _exportTerritoryPdf(ws, territory),
                  ),
                  if (centroid != null) ...[
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Abrir em Apps Externos (Organic Maps / Maps)',
                      icon: const Icon(Icons.directions, color: Colors.white),
                      onPressed: () =>
                          ExternalNavigationLauncher.showNavigationSheet(
                            context,
                            lat: centroid.latitude,
                            lng: centroid.longitude,
                            label: 'Território ${territory.number}',
                          ),
                    ),
                  ],
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            _buildEditorToolbar(territory, addresses),
            const Divider(height: 1),
            Expanded(
              child: isWide
                  ? Row(
                      children: [
                        Expanded(
                          flex: 6,
                          child: _buildMapPane(
                            territory,
                            polygons,
                            annotations,
                            addresses,
                          ),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(
                          flex: 4,
                          child: _buildAddressListPane(
                            context,
                            territory,
                            filteredAddr,
                            addresses,
                          ),
                        ),
                      ],
                    )
                  : Column(
                      children: [
                        SizedBox(
                          height: 290,
                          child: _buildMapPane(
                            territory,
                            polygons,
                            annotations,
                            addresses,
                          ),
                        ),
                        const Divider(height: 1),
                        Expanded(
                          child: _buildAddressListPane(
                            context,
                            territory,
                            filteredAddr,
                            addresses,
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditorToolbar(
    HourglassTerritory territory,
    List<HourglassTerritoryAddress> allAddresses,
  ) {
    final isDraw = _mode == HourglassMapInteractionMode.drawPolygon;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            ChoiceChip(
              avatar: const Icon(Icons.pan_tool_outlined, size: 15),
              label: const Text('Navegar'),
              selected: _mode == HourglassMapInteractionMode.browse,
              onSelected: (_) => setState(() {
                _mode = HourglassMapInteractionMode.browse;
                _selectedVertexIdx = null;
              }),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              avatar: const Icon(Icons.polyline_rounded, size: 15),
              label: const Text('Editar Polígono'),
              selected: isDraw,
              onSelected: (_) => _enterPolygonEdit(territory),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              avatar: const Icon(Icons.add_location_alt_outlined, size: 15),
              label: const Text('+ Endereço no Mapa'),
              selected: _mode == HourglassMapInteractionMode.addAddress,
              onSelected: (_) => setState(() {
                _mode = HourglassMapInteractionMode.addAddress;
              }),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              avatar: const Icon(Icons.bookmark_add_outlined, size: 15),
              label: const Text('+ Marcação'),
              selected: _mode == HourglassMapInteractionMode.addAnnotation,
              onSelected: (_) => setState(() {
                _mode = HourglassMapInteractionMode.addAnnotation;
              }),
            ),
            if (isDraw) ...[
              const SizedBox(width: 12),
              if (_editingPolygons.length > 1)
                DropdownButton<int>(
                  value: _activePolygonIndex,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (var i = 0; i < _editingPolygons.length; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text('Políg. ${i + 1}'),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _activePolygonIndex = v;
                        _selectedVertexIdx = null;
                      });
                    }
                  },
                ),
              TextButton.icon(
                icon: const Icon(Icons.add_box_outlined, size: 16),
                label: const Text('+ Área'),
                onPressed: () => setState(() {
                  _editingPolygons.add(<GeoPointLatLng>[]);
                  _activePolygonIndex = _editingPolygons.length - 1;
                  _selectedVertexIdx = null;
                }),
              ),
              TextButton.icon(
                icon: const Icon(Icons.undo, size: 16),
                label: const Text('Desfazer'),
                onPressed: _activeRing.isEmpty
                    ? null
                    : () => setState(() {
                        _editingPolygons[_activePolygonIndex].removeLast();
                        _selectedVertexIdx = null;
                      }),
              ),
              if (_selectedVertexIdx != null &&
                  _selectedVertexIdx! < _activeRing.length)
                TextButton.icon(
                  icon: const Icon(Icons.backspace_outlined, size: 16),
                  label: Text('Remover #${_selectedVertexIdx! + 1}'),
                  onPressed: () => setState(() {
                    _editingPolygons[_activePolygonIndex].removeAt(
                      _selectedVertexIdx!,
                    );
                    _selectedVertexIdx = null;
                  }),
                ),
              TextButton.icon(
                icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                label: const Text('Limpar'),
                onPressed: () => setState(() {
                  if (_editingPolygons.length > 1) {
                    _editingPolygons.removeAt(_activePolygonIndex);
                    _activePolygonIndex = 0;
                  } else {
                    _editingPolygons[0].clear();
                  }
                  _selectedVertexIdx = null;
                }),
              ),
              TextButton.icon(
                icon: const Icon(Icons.code, size: 16),
                label: const Text('GeoJSON'),
                onPressed: () => _openRawGeoJsonEditor(territory),
              ),
              const SizedBox(width: 4),
              FilledButton.icon(
                icon: const Icon(Icons.check, size: 16),
                label: const Text('Salvar Divisa'),
                onPressed: () => _savePolygons(territory),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMapPane(
    HourglassTerritory territory,
    List<List<GeoPointLatLng>> polygons,
    List<HourglassMapAnnotation> annotations,
    List<HourglassTerritoryAddress> allAddresses,
  ) {
    return HourglassSlippyMapWidget(
      layers: [
        HourglassSlippyTerritoryLayer(
          territory: territory,
          polygons: polygons,
          annotations: annotations,
          addresses: allAddresses,
          isSelected: true,
        ),
      ],
      mode: _mode,
      draftPolygonRing: _mode == HourglassMapInteractionMode.drawPolygon
          ? _activeRing
          : null,
      selectedVertexIndex: _selectedVertexIdx,
      initialLayerStyle: _mapStyle,
      fitRevision: _fitRevision,
      onLayerStyleChanged: (next) => setState(() => _mapStyle = next),
      onMapTapGeo: (pt) {
        if (_mode == HourglassMapInteractionMode.drawPolygon) {
          setState(() {
            _editingPolygons[_activePolygonIndex].add(pt);
            _selectedVertexIdx = _activeRing.length - 1;
          });
        } else if (_mode == HourglassMapInteractionMode.addAddress) {
          _showAddOrEditAddressDialog(
            territory,
            pickedCoord: pt,
            allAddresses: allAddresses,
          );
        } else if (_mode == HourglassMapInteractionMode.addAnnotation) {
          _showAddOrEditAnnotationDialog(territory, pickedCoord: pt);
        }
      },
      onDraftVertexTap: (idx) => setState(() => _selectedVertexIdx = idx),
      onDraftVertexMoved: (idx, nextPos) {
        if (_mode != HourglassMapInteractionMode.drawPolygon) return;
        setState(() {
          if (idx >= 0 && idx < _activeRing.length) {
            _editingPolygons[_activePolygonIndex][idx] = nextPos;
            _selectedVertexIdx = idx;
          }
        });
      },
      onAddressTap: (addr) => _showAddOrEditAddressDialog(
        territory,
        existing: addr,
        allAddresses: allAddresses,
      ),
      onAnnotationTap: (ann) =>
          _showAddOrEditAnnotationDialog(territory, existing: ann),
    );
  }

  Widget _buildAddressListPane(
    BuildContext context,
    HourglassTerritory territory,
    List<HourglassTerritoryAddress> filtered,
    List<HourglassTerritoryAddress> allAddresses,
  ) {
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
                    hintText: 'Filtrar endereço ou nota...',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: const Text('DNC'),
                selected: _onlyDnc,
                onSelected: (v) => setState(() => _onlyDnc = v),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                tooltip: 'Cadastrar novo endereço manualmente',
                onPressed: () => _showAddOrEditAddressDialog(
                  territory,
                  allAddresses: allAddresses,
                ),
                icon: const Icon(Icons.add_location_alt, size: 18),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: filtered.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'Nenhum endereço listado. Use "+ Endereço no Mapa" para tocar e marcar ou clique no ícone acima.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    final a = filtered[i];
                    final numIdx = allAddresses.indexWhere((x) => x.id == a.id);
                    return ListTile(
                      dense: true,
                      onTap: () => _showAddOrEditAddressDialog(
                        territory,
                        existing: a,
                        allAddresses: allAddresses,
                      ),
                      leading: CircleAvatar(
                        radius: 14,
                        backgroundColor: a.dnc
                            ? Colors.redAccent
                            : const Color(0xFF16A34A),
                        child: Text(
                          numIdx >= 0 ? '${numIdx + 1}' : '•',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      title: Text(
                        a.displayTitle,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        [
                          if (a.name.isNotEmpty) a.name,
                          if (a.lang.isNotEmpty) a.lang,
                          if (a.notes.isNotEmpty) a.notes,
                          if (a.lastWorked != null && a.lastWorked!.isNotEmpty)
                            'Últ. visita: ${a.lastWorked!.split('T').first}',
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Wrap(
                        spacing: 2,
                        children: [
                          if (a.latitude != null && a.longitude != null)
                            IconButton(
                              tooltip: 'Abrir coordenadas',
                              icon: const Icon(
                                Icons.navigation_outlined,
                                size: 18,
                              ),
                              onPressed: () =>
                                  ExternalNavigationLauncher.showNavigationSheet(
                                    context,
                                    lat: a.latitude!,
                                    lng: a.longitude!,
                                    label: a.displayTitle,
                                  ),
                            ),
                          IconButton(
                            tooltip: a.dnc
                                ? 'Desmarcar Não Bater (DNC)'
                                : 'Marcar como Não Bater (DNC)',
                            icon: Icon(
                              a.dnc ? Icons.block : Icons.check_circle_outline,
                              color: a.dnc ? Colors.redAccent : Colors.grey,
                              size: 20,
                            ),
                            onPressed: () => ref
                                .read(hourglassRepositoryProvider)
                                .toggleAddressDnc(a.id, !a.dnc),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
