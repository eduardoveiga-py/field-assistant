import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_logger.dart';
import '../../../core/date_utils.dart';
import '../../../hourglass/hourglass_map_pdf_service.dart';
import '../../../hourglass/hourglass_map_projection.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../reports/binary_file_saver.dart';
import '../../../territory/geocoding/offline_geocoding_service.dart';
import '../../../territory/geocoding_service.dart';
import '../../../territory/geolocation_helper.dart';
import '../../../territory/routing/external_navigation_launcher.dart';
import '../../../territory/tile_cache/tile_cache_service.dart';
import '../../providers.dart';
import 'hourglass_poster_export_dialog.dart';
import 'hourglass_slippy_map_widget.dart';

/// Provedor testável para geocodificação reversa (OSM Nominatim + cache local Drift 30d).
final hourglassReverseGeocodeProvider =
    Provider<Future<ReverseGeocodingResult?> Function(double lat, double lon)>((
      ref,
    ) {
      final db = ref.read(databaseProvider);
      return (lat, lon) =>
          OfflineGeocodingService.reverseGeocode(lat, lon, db: db);
    });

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
  static const List<String> _suggestedAddressTags = <String>[
    'Comércio',
    'Casa fechada',
    'Interessado',
    'Ticuna',
    'Espanhol',
    'Surdo',
    'Cachorro',
    'Portão trancado',
    'Apartamento',
  ];

  final TextEditingController _searchCtrl = TextEditingController();
  bool _onlyDnc = false;
  String? _addressTagFilter;
  bool _autoPreserveCodeOnStep = false;
  bool _busyPdf = false;
  MapLayerStyle _mapStyle = TileCacheService.instance.activeStyle;
  int? _distanceMeters;
  HourglassMapInteractionMode _mode = HourglassMapInteractionMode.browse;
  int _fitRevision = 0;
  String _workedCycleFilter = 'all'; // 'all', 'remaining', 'worked'
  bool _mobileMapExpanded = false;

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

  static bool _isEmptyOrGenericLine1(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return true;
    return RegExp(
      r'^(ponto|marcacao|marcação|sem rua|s/n)(\s*#?\d*)?$',
      caseSensitive: false,
    ).hasMatch(trimmed);
  }

  static bool _looksLikeMarkerCode(String value) {
    final trimmed = value.trim();
    if (_isEmptyOrGenericLine1(trimmed)) return false;
    if (trimmed.length > 14) return false;
    final hasStreetKeyword = RegExp(
      r'\b(rua|r\.|av\.?|avenida|travessa|tv\.?|beco|alameda|estrada|estr\.?|rodovia|rod\.?|praca|praça|largo|vila|comunidade)\b',
      caseSensitive: false,
    ).hasMatch(trimmed);
    if (hasStreetKeyword) return false;
    if (!trimmed.contains(' ')) return true;
    return RegExp(r'^[a-zA-Z]{0,5}\s*[-#]?\s*\d+[a-zA-Z]?$').hasMatch(trimmed);
  }

  static String _buildReverseStreetLabel(ReverseGeocodingResult result) {
    final sn = result.streetAndNumber.trim();
    if (sn.isNotEmpty) return sn;
    final full = (result.fullAddress ?? '').trim();
    if (full.isNotEmpty) {
      return full.split(',').first.trim();
    }
    return '';
  }

  static String _mergeCodeAndComplement(String code, String currentLine2) {
    final cleanCode = code.trim();
    final cleanL2 = currentLine2.trim();
    if (cleanCode.isEmpty) return cleanL2;
    if (cleanL2.isEmpty) return cleanCode;
    if (cleanL2.toLowerCase().contains(cleanCode.toLowerCase())) {
      return cleanL2;
    }
    return '$cleanCode · $cleanL2';
  }

  Future<void> _quickTransferSingleAddress(
    HourglassTerritory currentTerritory,
    HourglassTerritoryAddress address,
  ) async {
    final target = await _pickTargetTerritoryForTransfer(currentTerritory);
    if (target == null || !mounted) return;
    await ref
        .read(hourglassRepositoryProvider)
        .transferTerritoryAddress(
          addressId: address.id,
          targetTerritoryId: target.id,
        );
    _showSnack(
      'Endereço "${address.displayTitle}" transferido para ${target.number}.',
    );
  }

  Future<void> _showBatchTransferAddressesDialog(
    HourglassTerritory currentTerritory,
    List<HourglassTerritoryAddress> allAddresses,
  ) async {
    if (allAddresses.isEmpty) return;
    final ws =
        ref.read(hourglassWorkspaceStreamProvider).value ??
        const HourglassWorkspace();
    final others =
        ws.territories.where((t) => t.id != currentTerritory.id).toList()..sort(
          (a, b) => HourglassWorkspace.compareNaturalTerritoryNumber(
            a.number,
            b.number,
          ),
        );
    if (others.isEmpty) {
      _showSnack('Não há outro território disponível para transferência.');
      return;
    }

    final selectedIds = <int>{};
    var query = '';
    final chosenIds = await showDialog<List<int>>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) {
          final q = query.trim().toLowerCase();
          final matches = allAddresses.where((a) {
            if (q.isEmpty) return true;
            return a.displayTitle.toLowerCase().contains(q) ||
                a.name.toLowerCase().contains(q) ||
                a.notes.toLowerCase().contains(q) ||
                a.tags.any((t) => t.toLowerCase().contains(q));
          }).toList();
          return AlertDialog(
            title: Text('Transferir endereços de ${currentTerritory.number}'),
            content: SizedBox(
              width: 440,
              height: 400,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    onChanged: (v) => setDState(() => query = v),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search, size: 18),
                      hintText: 'Filtrar endereços...',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${selectedIds.length} selecionado(s)',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: () => setDState(() {
                              for (final a in matches) {
                                selectedIds.add(a.id);
                              }
                            }),
                            child: const Text('Todos'),
                          ),
                          TextButton(
                            onPressed: selectedIds.isEmpty
                                ? null
                                : () => setDState(selectedIds.clear),
                            child: const Text('Limpar'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (_, idx) {
                        final a = matches[idx];
                        final checked = selectedIds.contains(a.id);
                        return CheckboxListTile(
                          dense: true,
                          value: checked,
                          title: Text(
                            a.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: a.name.isNotEmpty || a.dnc
                              ? Text(
                                  [
                                    if (a.name.isNotEmpty) a.name,
                                    if (a.dnc) 'DNC',
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                )
                              : null,
                          onChanged: (v) => setDState(() {
                            if (v == true) {
                              selectedIds.add(a.id);
                            } else {
                              selectedIds.remove(a.id);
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
                onPressed: () => Navigator.pop(dCtx),
                child: const Text('Cancelar'),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.drive_file_move_outlined, size: 17),
                label: Text(
                  selectedIds.isEmpty
                      ? 'Escolher cartão...'
                      : 'Transferir (${selectedIds.length})...',
                ),
                onPressed: selectedIds.isEmpty
                    ? null
                    : () => Navigator.pop(dCtx, selectedIds.toList()),
              ),
            ],
          );
        },
      ),
    );

    if (chosenIds == null || chosenIds.isEmpty || !mounted) return;
    final target = await _pickTargetTerritoryForTransfer(currentTerritory);
    if (target == null || !mounted) return;

    final moved = await ref
        .read(hourglassRepositoryProvider)
        .transferManyTerritoryAddresses(
          addressIds: chosenIds,
          targetTerritoryId: target.id,
        );
    _showSnack('$moved endereço(s) transferido(s) para ${target.number}.');
  }

  Future<HourglassTerritory?> _pickTargetTerritoryForTransfer(
    HourglassTerritory currentTerritory,
  ) async {
    final ws =
        ref.read(hourglassWorkspaceStreamProvider).value ??
        const HourglassWorkspace();
    final others =
        ws.territories.where((t) => t.id != currentTerritory.id).toList()..sort(
          (a, b) => HourglassWorkspace.compareNaturalTerritoryNumber(
            a.number,
            b.number,
          ),
        );
    if (others.isEmpty) {
      _showSnack('Não há outro território disponível para transferência.');
      return null;
    }
    var query = '';
    return showDialog<HourglassTerritory>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) {
          final q = query.trim().toLowerCase();
          final matches = others.where((t) {
            if (q.isEmpty) return true;
            return t.number.toLowerCase().contains(q) ||
                t.locality.toLowerCase().contains(q) ||
                t.tags.any((tag) => tag.toLowerCase().contains(q));
          }).toList();
          return AlertDialog(
            title: const Text('Transferir endereço para outro cartão'),
            content: SizedBox(
              width: 380,
              height: 360,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    onChanged: (v) => setDState(() => query = v),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search, size: 18),
                      hintText: 'Buscar território destino...',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (_, idx) {
                        final t = matches[idx];
                        final subtitle = [
                          if (t.locality.isNotEmpty) t.locality,
                          if (t.tags.isNotEmpty) t.tags.join(' · '),
                        ].join(' — ');
                        return ListTile(
                          dense: true,
                          leading: CircleAvatar(
                            radius: 15,
                            child: Text(
                              t.number,
                              style: const TextStyle(fontSize: 10),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          title: Text(t.number),
                          subtitle: subtitle.isNotEmpty
                              ? Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                )
                              : null,
                          onTap: () => Navigator.pop(dCtx, t),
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
                child: const Text('Cancelar'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showAddOrEditAddressDialog(
    HourglassTerritory territory, {
    HourglassTerritoryAddress? existing,
    GeoPointLatLng? pickedCoord,
    List<HourglassTerritoryAddress> allAddresses = const [],
  }) async {
    final mutableAddresses = List<HourglassTerritoryAddress>.from(allAddresses);
    var currentIndex = existing == null
        ? -1
        : mutableAddresses.indexWhere((a) => a.id == existing.id);
    final isStepping = existing != null && mutableAddresses.isNotEmpty;
    if (isStepping && currentIndex < 0) {
      mutableAddresses.add(existing);
      currentIndex = mutableAddresses.length - 1;
    }

    final reverseGeocodeFn = ref.read(hourglassReverseGeocodeProvider);
    final knownTerritoryAddressTags = <String>{
      ..._suggestedAddressTags,
      for (final a in allAddresses) ...a.tags,
    }.toList()..sort();

    while (mounted) {
      final currentExisting = isStepping
          ? mutableAddresses[currentIndex]
          : existing;
      final initialLine1 = currentExisting?.line1 ?? '';
      final initialLine2 = currentExisting?.line2 ?? '';
      final initialCity = currentExisting?.city.isNotEmpty == true
          ? currentExisting!.city
          : territory.locality;

      final line1Ctrl = TextEditingController(text: initialLine1);
      final line2Ctrl = TextEditingController(text: initialLine2);
      final cityCtrl = TextEditingController(text: initialCity);
      final nameCtrl = TextEditingController(text: currentExisting?.name ?? '');
      final phoneCtrl = TextEditingController(
        text: currentExisting?.phone ?? '',
      );
      final langCtrl = TextEditingController(text: currentExisting?.lang ?? '');
      final notesCtrl = TextEditingController(
        text: currentExisting?.notes ?? '',
      );
      final customTagCtrl = TextEditingController();

      final fallback =
          pickedCoord ??
          (currentExisting?.latitude != null &&
                  currentExisting?.longitude != null
              ? GeoPointLatLng(
                  currentExisting!.latitude!,
                  currentExisting.longitude!,
                )
              : territory.centroidPoint(linkedAddresses: mutableAddresses));
      final latCtrl = TextEditingController(
        text: fallback?.latitude.toStringAsFixed(6) ?? '',
      );
      final lonCtrl = TextEditingController(
        text: fallback?.longitude.toStringAsFixed(6) ?? '',
      );
      var isDnc = currentExisting?.dnc ?? false;
      DateTime? addedDate = currentExisting == null
          ? DateTime.now()
          : currentExisting.addedAt;
      final selectedTags = <String>{...currentExisting?.tags ?? const []};

      var lookupStarted = false;
      var lookupLoading = false;
      ReverseGeocodingResult? geoResult;
      String? geoNotice;
      bool geoNoticeIsWarning = false;
      var appliedAutoFromGeo = false;
      HourglassTerritory? transferTarget;

      Future<void> runReverseLookup(
        StateSetter setDState,
        BuildContext dCtx, {
        bool allowAutoApply = true,
      }) async {
        final lat = double.tryParse(latCtrl.text.trim().replaceAll(',', '.'));
        final lon = double.tryParse(lonCtrl.text.trim().replaceAll(',', '.'));
        if (lat == null ||
            lon == null ||
            lat < -90 ||
            lat > 90 ||
            lon < -180 ||
            lon > 180) {
          if (!dCtx.mounted) return;
          setDState(() {
            lookupLoading = false;
            geoResult = null;
            geoNotice = 'Coordenadas ausentes ou inválidas para buscar rua.';
            geoNoticeIsWarning = true;
          });
          return;
        }
        setDState(() {
          lookupLoading = true;
          geoNotice = null;
          geoNoticeIsWarning = false;
        });
        try {
          final res = await reverseGeocodeFn(lat, lon);
          if (!dCtx.mounted) return;
          if (res == null) {
            setDState(() {
              lookupLoading = false;
              geoResult = null;
              geoNotice = 'Endereço automático indisponível (offline ou sem rua mapeada no OSM neste ponto).';
              geoNoticeIsWarning = true;
            });
            return;
          }
          final streetLabel = _buildReverseStreetLabel(res);
          final neighborhood = (res.neighborhood ?? '').trim();
          final city = (res.city ?? '').trim();
          var notice = 'OSM encontrado: ${res.formattedSummary}';
          if (allowAutoApply && streetLabel.isNotEmpty) {
            if (_isEmptyOrGenericLine1(line1Ctrl.text)) {
              line1Ctrl.text = streetLabel;
              if (line2Ctrl.text.trim().isEmpty && neighborhood.isNotEmpty) {
                line2Ctrl.text = neighborhood;
              }
              if (cityCtrl.text.trim().isEmpty && city.isNotEmpty) {
                cityCtrl.text = city;
              }
              appliedAutoFromGeo = true;
              notice = 'Rua preenchida automaticamente pela localização GPS.';
            } else if (_autoPreserveCodeOnStep &&
                _looksLikeMarkerCode(line1Ctrl.text)) {
              final prevCode = line1Ctrl.text.trim();
              line2Ctrl.text = _mergeCodeAndComplement(
                prevCode,
                line2Ctrl.text,
              );
              if (neighborhood.isNotEmpty &&
                  !line2Ctrl.text.toLowerCase().contains(
                    neighborhood.toLowerCase(),
                  )) {
                line2Ctrl.text = '${line2Ctrl.text} · $neighborhood';
              }
              line1Ctrl.text = streetLabel;
              if (cityCtrl.text.trim().isEmpty && city.isNotEmpty) {
                cityCtrl.text = city;
              }
              appliedAutoFromGeo = true;
              notice =
                  'Rua preenchida e código "$prevCode" preservado no complemento.';
            }
          }
          setDState(() {
            lookupLoading = false;
            geoResult = res;
            geoNotice = notice;
            geoNoticeIsWarning = false;
          });
        } catch (e, st) {
          AppLogger.warning('Falha ao consultar geocodificação reversa', e, st);
          if (!dCtx.mounted) return;
          setDState(() {
            lookupLoading = false;
            geoResult = null;
            geoNotice = 'Erro ao consultar endereço via GPS: $e';
            geoNoticeIsWarning = true;
          });
        }
      }

      try {
        final action = await showDialog<String>(
          context: context,
          builder: (dCtx) => StatefulBuilder(
            builder: (dCtx, setDState) {
              if (!lookupStarted) {
                lookupStarted = true;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (dCtx.mounted) {
                    runReverseLookup(setDState, dCtx);
                  }
                });
              }
              final allTagChoices = <String>{
                ...knownTerritoryAddressTags,
                ...selectedTags,
              }.toList()..sort();
              final streetCandidate = geoResult == null
                  ? ''
                  : _buildReverseStreetLabel(geoResult!);
              final neighCandidate = (geoResult?.neighborhood ?? '').trim();
              final cityCandidate = (geoResult?.city ?? '').trim();
              final currentL1 = line1Ctrl.text.trim();
              final isCode = _looksLikeMarkerCode(currentL1);
              final alreadyMatchesStreet =
                  streetCandidate.isNotEmpty &&
                  currentL1.toLowerCase().contains(
                    streetCandidate.toLowerCase(),
                  );

              return AlertDialog(
                titlePadding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            currentExisting == null
                                ? 'Novo Endereço — ${territory.number}'
                                : 'Editar Endereço — ${currentExisting.displayTitle}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (isStepping)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E3A8A)
                                  .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${currentIndex + 1} / ${mutableAddresses.length}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (isStepping) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            onPressed: currentIndex > 0
                                ? () => Navigator.pop(dCtx, 'prev')
                                : null,
                            icon: const Icon(Icons.chevron_left, size: 16),
                            label: const Text('Anterior'),
                          ),
                          OutlinedButton.icon(
                            onPressed:
                                currentIndex < mutableAddresses.length - 1
                                ? () => Navigator.pop(dCtx, 'next')
                                : null,
                            icon: const Icon(Icons.chevron_right, size: 16),
                            label: const Text('Próximo'),
                          ),
                          FilterChip(
                            avatar: const Icon(Icons.auto_fix_high, size: 14),
                            label: const Text('Auto-mover código ao avançar'),
                            selected: _autoPreserveCodeOnStep,
                            onSelected: (v) {
                              setState(() => _autoPreserveCodeOnStep = v);
                              setDState(() {});
                            },
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
                content: SizedBox(
                  width: 480,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (lookupLoading || geoNotice != null)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: geoNoticeIsWarning
                                  ? const Color(0xFFFEF3C7)
                                  : const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: geoNoticeIsWarning
                                    ? const Color(0xFFF59E0B)
                                    : const Color(0xFF93C5FD),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (lookupLoading)
                                  const Row(
                                    children: [
                                      SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      ),
                                      SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Consultando rua via GPS (OSM Nominatim · cache 30d)...',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Color(0xFF1E3A8A),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                if (!lookupLoading && geoNotice != null)
                                  Text(
                                    geoNotice!,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: geoNoticeIsWarning
                                          ? const Color(0xFF92400E)
                                          : const Color(0xFF1E3A8A),
                                    ),
                                  ),
                                if (!lookupLoading &&
                                    geoResult != null &&
                                    streetCandidate.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      if (isCode && !alreadyMatchesStreet)
                                        FilledButton.tonalIcon(
                                          icon: const Icon(
                                            Icons.swap_vert,
                                            size: 16,
                                          ),
                                          label: Text(
                                            'Usar Rua & Preservar "$currentL1"',
                                          ),
                                          onPressed: () => setDState(() {
                                            final prev = line1Ctrl.text.trim();
                                            line2Ctrl.text =
                                                _mergeCodeAndComplement(
                                                  prev,
                                                  line2Ctrl.text,
                                                );
                                            if (neighCandidate.isNotEmpty &&
                                                !line2Ctrl.text
                                                    .toLowerCase()
                                                    .contains(
                                                      neighCandidate
                                                          .toLowerCase(),
                                                    )) {
                                              line2Ctrl.text =
                                                  '${line2Ctrl.text} · $neighCandidate';
                                            }
                                            line1Ctrl.text = streetCandidate;
                                            if (cityCtrl.text.trim().isEmpty &&
                                                cityCandidate.isNotEmpty) {
                                              cityCtrl.text = cityCandidate;
                                            }
                                            appliedAutoFromGeo = true;
                                          }),
                                        ),
                                      if (!alreadyMatchesStreet)
                                        OutlinedButton.icon(
                                          icon: const Icon(
                                            Icons.edit_road,
                                            size: 15,
                                          ),
                                          label: const Text('Aplicar na Rua'),
                                          onPressed: () => setDState(() {
                                            line1Ctrl.text = streetCandidate;
                                            if (cityCtrl.text.trim().isEmpty &&
                                                cityCandidate.isNotEmpty) {
                                              cityCtrl.text = cityCandidate;
                                            }
                                            appliedAutoFromGeo = true;
                                          }),
                                        ),
                                      if (!alreadyMatchesStreet)
                                        OutlinedButton.icon(
                                          icon: const Icon(
                                            Icons.notes,
                                            size: 15,
                                          ),
                                          label: const Text(
                                            'Colocar no Compl.',
                                          ),
                                          onPressed: () => setDState(() {
                                            final extra =
                                                geoResult!.formattedSummary;
                                            line2Ctrl.text =
                                                line2Ctrl.text.trim().isEmpty
                                                ? extra
                                                : '${line2Ctrl.text.trim()} · $extra';
                                            appliedAutoFromGeo = true;
                                          }),
                                        ),
                                      if (appliedAutoFromGeo)
                                        TextButton(
                                          onPressed: () => setDState(() {
                                            line1Ctrl.text = initialLine1;
                                            line2Ctrl.text = initialLine2;
                                            cityCtrl.text = initialCity;
                                            appliedAutoFromGeo = false;
                                          }),
                                          child: const Text('Desfazer'),
                                        ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        TextField(
                          controller: line1Ctrl,
                          decoration: const InputDecoration(
                            labelText: 'Rua / Código da Casa (ex: Rua X, D015)',
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: line2Ctrl,
                          decoration: const InputDecoration(
                            labelText: 'Código, Número, Bairro ou Complemento',
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: cityCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Cidade / Comunidade',
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: langCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Idioma (ex: Ticuna)',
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
                                keyboardType:
                                    const TextInputType.numberWithOptions(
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
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      signed: true,
                                      decimal: true,
                                    ),
                                decoration: const InputDecoration(
                                  labelText: 'Longitude',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              tooltip: 'Capturar GPS atual',
                              icon: const Icon(Icons.my_location),
                              onPressed: () async {
                                final res =
                                    await GeolocationHelper.getCurrentLocationWithStatus();
                                final c = res.coordinates;
                                if (res.isSuccess && c != null) {
                                  if (!dCtx.mounted) return;
                                  setDState(() {
                                    latCtrl.text = c.latitude.toStringAsFixed(
                                      6,
                                    );
                                    lonCtrl.text = c.longitude.toStringAsFixed(
                                      6,
                                    );
                                  });
                                  await runReverseLookup(setDState, dCtx);
                                } else {
                                  _showSnack(res.userMessage, isError: true);
                                }
                              },
                            ),
                            IconButton(
                              tooltip: 'Puxar rua automaticamente pelas coordenadas (OSM)',
                              icon: const Icon(Icons.travel_explore),
                              onPressed: lookupLoading
                                  ? null
                                  : () => runReverseLookup(
                                      setDState,
                                      dCtx,
                                      allowAutoApply: true,
                                    ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Etiquetas do endereço',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            for (final tag in allTagChoices)
                              FilterChip(
                                label: Text(tag),
                                selected: selectedTags.any(
                                  (s) => s.toLowerCase() == tag.toLowerCase(),
                                ),
                                onSelected: (sel) => setDState(() {
                                  if (sel) {
                                    selectedTags.add(tag);
                                  } else {
                                    selectedTags.removeWhere(
                                      (s) =>
                                          s.toLowerCase() == tag.toLowerCase(),
                                    );
                                  }
                                }),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: customTagCtrl,
                                decoration: const InputDecoration(
                                  hintText: 'Nova etiqueta (ex: Portão azul)',
                                  isDense: true,
                                ),
                                onSubmitted: (val) {
                                  final clean = val.trim();
                                  if (clean.isEmpty) return;
                                  setDState(() {
                                    selectedTags.add(clean);
                                    customTagCtrl.clear();
                                  });
                                },
                              ),
                            ),
                            const SizedBox(width: 6),
                            IconButton.filledTonal(
                              tooltip: 'Adicionar etiqueta',
                              icon: const Icon(Icons.add, size: 18),
                              onPressed: () {
                                final clean = customTagCtrl.text.trim();
                                if (clean.isEmpty) return;
                                setDState(() {
                                  selectedTags.add(clean);
                                  customTagCtrl.clear();
                                });
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                addedDate != null
                                    ? 'Cadastro / Censo: ${addedDate!.day.toString().padLeft(2, '0')}/${addedDate!.month.toString().padLeft(2, '0')}/${addedDate!.year}'
                                    : 'Cadastro / Censo: Base prévia (sem data)',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            TextButton.icon(
                              icon: const Icon(Icons.event_outlined, size: 16),
                              label: Text(
                                addedDate != null
                                    ? 'Alterar mês'
                                    : 'Registrar mês',
                              ),
                              onPressed: () async {
                                final picked = await showDatePicker(
                                  context: dCtx,
                                  initialDate: addedDate ?? DateTime.now(),
                                  firstDate: DateTime(2015, 1, 1),
                                  lastDate: DateTime(2040, 12, 31),
                                );
                                if (picked != null) {
                                  setDState(() => addedDate = picked);
                                }
                              },
                            ),
                          ],
                        ),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Não Bater (DNC)'),
                          value: isDnc,
                          onChanged: (v) => setDState(() => isDnc = v),
                        ),
                        if (currentExisting != null)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              icon: const Icon(
                                Icons.drive_file_move_outlined,
                                size: 18,
                              ),
                              label: const Text('Mover p/ outro território...'),
                              onPressed: () async {
                                final chosen =
                                    await _pickTargetTerritoryForTransfer(
                                      territory,
                                    );
                                if (chosen != null && dCtx.mounted) {
                                  transferTarget = chosen;
                                  Navigator.pop(dCtx, 'transfer');
                                }
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  if (currentExisting != null)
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
                  if (isStepping && currentIndex < mutableAddresses.length - 1)
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.skip_next, size: 17),
                      label: const Text('Salvar e Próximo'),
                      onPressed: () => Navigator.pop(dCtx, 'save_next'),
                    ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dCtx, 'save'),
                    child: Text(
                      currentExisting == null ? 'Adicionar' : 'Salvar',
                    ),
                  ),
                ],
              );
            },
          ),
        );

        if (action == 'prev' && isStepping && currentIndex > 0) {
          currentIndex--;
          continue;
        }
        if (action == 'next' &&
            isStepping &&
            currentIndex < mutableAddresses.length - 1) {
          currentIndex++;
          continue;
        }
        if (action == 'transfer' &&
            currentExisting != null &&
            transferTarget != null) {
          await ref
              .read(hourglassRepositoryProvider)
              .transferTerritoryAddress(
                addressId: currentExisting.id,
                targetTerritoryId: transferTarget!.id,
              );
          _showSnack(
            'Endereço "${currentExisting.displayTitle}" transferido para ${transferTarget!.number}.',
          );
          break;
        }
        if (action == 'delete' && currentExisting != null) {
          await ref
              .read(hourglassRepositoryProvider)
              .deleteTerritoryAddress(currentExisting.id);
          break;
        }
        if (action != 'save' && action != 'save_next') {
          break;
        }
        if (line1Ctrl.text.trim().isEmpty &&
            nameCtrl.text.trim().isEmpty &&
            notesCtrl.text.trim().isEmpty) {
          break;
        }
        final parsedLat = double.tryParse(
          latCtrl.text.trim().replaceAll(',', '.'),
        );
        final parsedLon = double.tryParse(
          lonCtrl.text.trim().replaceAll(',', '.'),
        );
        final tagObjs = [
          for (final t in (selectedTags.toList()..sort()))
            HourglassTerritoryTag(name: t, category: 'addr'),
        ];

        final nextRaw = addedDate != null
            ? HourglassTerritoryAddress.stampAddedRaw(
                currentExisting?.raw ?? const {},
                addedDate!,
              )
            : (currentExisting?.raw ?? const <String, dynamic>{});
        final nextAddr = HourglassTerritoryAddress(
          id: currentExisting?.id ?? 0,
          territoryId: territory.id,
          sortOrder: currentExisting?.sortOrder ?? mutableAddresses.length + 1,
          line1: line1Ctrl.text.trim(),
          line2: line2Ctrl.text.trim(),
          city: cityCtrl.text.trim().isNotEmpty
              ? cityCtrl.text.trim()
              : (currentExisting?.city ?? territory.locality),
          state: geoResult?.state?.trim().isNotEmpty == true
              ? geoResult!.state!.trim()
              : (currentExisting?.state ?? ''),
          postalcode: currentExisting?.postalcode ?? '',
          notes: notesCtrl.text.trim(),
          name: nameCtrl.text.trim(),
          phone: phoneCtrl.text.trim(),
          lastWorked: currentExisting?.lastWorked,
          lastWorkedBy: currentExisting?.lastWorkedBy,
          dnc: isDnc,
          lang: langCtrl.text.trim(),
          status: currentExisting?.status ?? '',
          latitude: parsedLat,
          longitude: parsedLon,
          hideOnMap: currentExisting?.hideOnMap ?? false,
          tagObjects: tagObjs,
          raw: nextRaw,
        );
        await ref
            .read(hourglassRepositoryProvider)
            .upsertTerritoryAddress(nextAddr);
        if (!mounted) break;
        if (action == 'save_next' &&
            isStepping &&
            currentIndex < mutableAddresses.length - 1) {
          mutableAddresses[currentIndex] = nextAddr;
          currentIndex++;
          continue;
        }
        setState(() => _mode = HourglassMapInteractionMode.browse);
        break;
      } catch (e, st) {
        AppLogger.warning('Falha ao salvar endereço Hourglass', e, st);
        _showSnack('Erro ao salvar endereço: $e', isError: true);
        break;
      } finally {
        line1Ctrl.dispose();
        line2Ctrl.dispose();
        cityCtrl.dispose();
        nameCtrl.dispose();
        phoneCtrl.dispose();
        langCtrl.dispose();
        notesCtrl.dispose();
        customTagCtrl.dispose();
        latCtrl.dispose();
        lonCtrl.dispose();
      }
    }
  }

  Future<void> _showBatchReverseGeocodeDialog(
    HourglassTerritory territory,
    List<HourglassTerritoryAddress> allAddresses,
  ) async {
    final withCoords = allAddresses
        .where((a) => a.latitude != null && a.longitude != null)
        .toList();
    if (withCoords.isEmpty) {
      _showSnack(
        'Nenhum endereço com latitude/longitude neste território.',
        isError: true,
      );
      return;
    }
    var onlyMissingOrCode = true;
    var running = false;
    var cancelled = false;
    var completed = 0;
    var updatedCount = 0;
    var failedCount = 0;
    var currentLabel = '';
    final reverseFn = ref.read(hourglassReverseGeocodeProvider);

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) {
          final candidates = withCoords.where((a) {
            if (!onlyMissingOrCode) return true;
            return _isEmptyOrGenericLine1(a.line1) ||
                _looksLikeMarkerCode(a.line1);
          }).toList();

          Future<void> startBatch() async {
            if (candidates.isEmpty) {
              Navigator.pop(dCtx);
              _showSnack('Todos os endereços com GPS já possuem nome de rua.');
              return;
            }
            setDState(() {
              running = true;
              cancelled = false;
              completed = 0;
              updatedCount = 0;
              failedCount = 0;
            });
            final toSave = <HourglassTerritoryAddress>[];
            for (final addr in candidates) {
              if (cancelled || !dCtx.mounted) break;
              setDState(() => currentLabel = addr.displayTitle);
              try {
                final res = await reverseFn(addr.latitude!, addr.longitude!);
                if (res != null) {
                  final street = _buildReverseStreetLabel(res);
                  if (street.isNotEmpty) {
                    final prevL1 = addr.line1.trim();
                    final preserveCode = _looksLikeMarkerCode(prevL1);
                    final nextL2 = preserveCode
                        ? _mergeCodeAndComplement(prevL1, addr.line2)
                        : addr.line2;
                    final nextCity = addr.city.trim().isNotEmpty
                        ? addr.city
                        : (res.city?.trim() ?? territory.locality);
                    final nextState = addr.state.trim().isNotEmpty
                        ? addr.state
                        : (res.state?.trim() ?? '');
                    toSave.add(
                      addr.copyWith(
                        line1: street,
                        line2: nextL2,
                        city: nextCity,
                        state: nextState,
                      ),
                    );
                    updatedCount++;
                  }
                } else {
                  failedCount++;
                }
              } catch (e, st) {
                failedCount++;
                AppLogger.warning(
                  'Erro no lote de geocodificação reversa (${addr.displayTitle})',
                  e,
                  st,
                );
              }
              completed++;
              if (dCtx.mounted) {
                setDState(() {});
              }
            }
            if (toSave.isNotEmpty) {
              await ref
                  .read(hourglassRepositoryProvider)
                  .upsertManyTerritoryAddresses(toSave);
            }
            if (!dCtx.mounted) return;
            Navigator.pop(dCtx);
            _showSnack(
              cancelled
                  ? 'Interrompido: $updatedCount endereço(s) atualizados, $failedCount sem resposta OSM.'
                  : 'Concluído: $updatedCount endereço(s) com rua preenchida ($failedCount sem retorno OSM).',
              isError: updatedCount == 0 && failedCount > 0,
            );
          }

          return AlertDialog(
            title: Text('Puxar Ruas via GPS — ${territory.number}'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Consulta OpenStreetMap Nominatim (máx. 1 req/s online, com cache local offline de 30 dias). Códigos como D001 são preservados no Complemento.',
                    style: TextStyle(fontSize: 12.5),
                  ),
                  const SizedBox(height: 10),
                  if (!running) ...[
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Somente vazios ou códigos (ex: D001)'),
                      subtitle: Text(
                        '${candidates.length} de ${withCoords.length} pontos elegíveis',
                      ),
                      value: onlyMissingOrCode,
                      onChanged: (v) => setDState(() => onlyMissingOrCode = v),
                    ),
                  ] else ...[
                    LinearProgressIndicator(
                      value: candidates.isEmpty
                          ? null
                          : completed / candidates.length,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Processando $completed de ${candidates.length}: $currentLabel',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    Text(
                      'Atualizados: $updatedCount · Sem retorno: $failedCount',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  if (running) {
                    setDState(() => cancelled = true);
                  } else {
                    Navigator.pop(dCtx);
                  }
                },
                child: Text(running ? 'Parar e Salvar Parcial' : 'Cancelar'),
              ),
              if (!running)
                FilledButton.icon(
                  icon: const Icon(Icons.travel_explore, size: 17),
                  label: Text('Iniciar (${candidates.length})'),
                  onPressed: candidates.isEmpty ? null : startBatch,
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _confirmAndOrderByRoute(
    HourglassTerritory territory,
    List<HourglassTerritoryAddress> allAddresses,
  ) async {
    if (allAddresses.length < 2) {
      _showSnack('São necessários pelo menos 2 endereços para ordenar rota.');
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Ordenar endereços por proximidade'),
        content: Text(
          'Mantém o 1º endereço da lista como ponto de partida e organiza os demais de ${territory.number} escolhendo sempre o mais próximo do anterior.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.route_outlined, size: 17),
            label: const Text('Ordenar Agora'),
            onPressed: () => Navigator.pop(dCtx, true),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      final ordered = HourglassWorkspace.orderAddressesByNearestRoute(
        allAddresses,
        startFromFirst: true,
      );
      await ref
          .read(hourglassRepositoryProvider)
          .upsertManyTerritoryAddresses(ordered);
      _showSnack(
        '${ordered.length} endereços ordenados por proximidade geográfica!',
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao reordenar rota dos endereços', e, st);
      _showSnack('Erro ao ordenar rota: $e', isError: true);
    }
  }

  Future<void> _showAddOrEditAnnotationDialog(
    HourglassTerritory territory, {
    GeoPointLatLng? pickedCoord,
    HourglassMapAnnotation? existing,
  }) async {
    final annotations = territory.extractAnnotations();
    final labelCtrl = TextEditingController(text: existing?.label ?? '');
    var selectedCat =
        existing?.category ?? HourglassMapAnnotationCategory.meetingPoint;
    try {
      final action = await showDialog<String>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              existing == null
                  ? 'Novo Ponto de Referência / Marcação'
                  : 'Editar Ponto de Referência',
            ),
            content: SizedBox(
              width: 390,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: labelCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Rótulo (ex: Ponto de Saída, Escola, Porto)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Ícone e Cor no Mapa e PDF:',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final cat in HourglassMapAnnotationCategory.values)
                        ChoiceChip(
                          avatar: Icon(
                            switch (cat) {
                              HourglassMapAnnotationCategory.commerce =>
                                Icons.storefront_rounded,
                              HourglassMapAnnotationCategory.landmark =>
                                Icons.school_rounded,
                              HourglassMapAnnotationCategory.waterAccess =>
                                Icons.directions_boat_filled_rounded,
                              HourglassMapAnnotationCategory.caution =>
                                Icons.warning_amber_rounded,
                              HourglassMapAnnotationCategory.hall =>
                                Icons.account_balance_rounded,
                              HourglassMapAnnotationCategory.meetingPoint =>
                                Icons.flag_rounded,
                            },
                            size: 16,
                            color: selectedCat == cat
                                ? Colors.white
                                : Color(cat.argbColor),
                          ),
                          label: Text(
                            cat.label,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: selectedCat == cat ? Colors.white : null,
                            ),
                          ),
                          selected: selectedCat == cat,
                          selectedColor: Color(cat.argbColor),
                          onSelected: (_) => setDState(() => selectedCat = cat),
                        ),
                    ],
                  ),
                ],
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
                child: const Text('Salvar'),
              ),
            ],
          ),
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
            hgType: selectedCat.code,
            raw: existing.raw,
          );
          if (idx >= 0) {
            updated[idx] = replacement;
          } else {
            updated.add(replacement);
          }
        } else if (pickedCoord != null) {
          updated.add(
            HourglassMapAnnotation(
              label: lbl,
              point: pickedCoord,
              hgType: selectedCat.code,
            ),
          );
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
        targetDistanceMeters: _distanceMeters,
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

  Widget _buildHeaderActions(
    HourglassWorkspace ws,
    HourglassTerritory territory,
    GeoPointLatLng? centroid,
  ) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
          ),
          child: DropdownButton<int?>(
            value: _distanceMeters,
            dropdownColor: const Color(0xFF1E3A8A),
            iconEnabledColor: Colors.white,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
            isDense: true,
            underline: const SizedBox.shrink(),
            items: [
              const DropdownMenuItem<int?>(
                value: null,
                child: Text('Zoom PDF: Auto'),
              ),
              for (final m in HourglassMapProjection.scaleDistancePresets)
                DropdownMenuItem<int?>(value: m, child: Text('Zoom PDF: $m m')),
            ],
            onChanged: (v) => setState(() => _distanceMeters = v),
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
          onPressed: _busyPdf ? null : () => _exportTerritoryPdf(ws, territory),
        ),
        FilledButton.tonalIcon(
          key: const Key('btn_card_poster_pdf_50m'),
          style: FilledButton.styleFrom(
            backgroundColor: Colors.white.withValues(alpha: 0.22),
            foregroundColor: Colors.white,
          ),
          icon: const Icon(Icons.zoom_out_map_rounded, size: 16),
          label: const Text('Poster 50m'),
          onPressed: () => showPosterPdfExportDialog(
            context,
            ws: ws,
            initialTargets: [territory],
            initialScopeLabel: 'Cartão ${territory.number}',
            initialLayerStyle: _mapStyle,
          ),
        ),
        if (centroid != null)
          IconButton(
            tooltip: 'Abrir em Apps Externos (Organic Maps / Maps)',
            icon: const Icon(Icons.directions, color: Colors.white),
            onPressed: () => ExternalNavigationLauncher.showNavigationSheet(
              context,
              lat: centroid.latitude,
              lng: centroid.longitude,
              label: 'Território ${territory.number}',
            ),
          ),
      ],
    );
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

    final addresses =
        ws.territoryAddresses
            .where((a) => a.territoryId == territory.id)
            .toList()
          ..sort((a, b) {
            final cmp = a.sortOrder.compareTo(b.sortOrder);
            return cmp != 0 ? cmp : a.id.compareTo(b.id);
          });
    final polygons = _mode == HourglassMapInteractionMode.drawPolygon
        ? [
            for (var i = 0; i < _editingPolygons.length; i++)
              if (i != _activePolygonIndex) _editingPolygons[i],
          ]
        : territory.extractPolygons();
    final annotations = territory.extractAnnotations();

    final availableAddressTags = <String>{
      for (final a in addresses) ...a.tags,
    }.toList()..sort();
    final effectiveAddressTagFilter =
        (_addressTagFilter != null &&
            availableAddressTags.any(
              (t) => t.toLowerCase() == _addressTagFilter!.toLowerCase(),
            ))
        ? _addressTagFilter
        : null;

    final isCity = HourglassWorkspace.isCityTerritory(territory);
    final activeCheckout = ws.territoryRecords
        .where((r) => r.territoryId == territory.id && r.isActiveCheckout)
        .firstOrNull;
    final showWorkedChecklist = isCity && activeCheckout != null;
    final nonDncAddresses = addresses.where((a) => !a.dnc).toList();
    final workedCount = showWorkedChecklist
        ? nonDncAddresses
              .where((a) => a.isWorkedInCycle(activeCheckout.id))
              .length
        : 0;
    final remainingCount = nonDncAddresses.length - workedCount;

    final q = _searchCtrl.text.trim().toLowerCase();
    final filteredAddr = addresses.where((a) {
      if (_onlyDnc && !a.dnc) return false;
      if (showWorkedChecklist) {
        final worked = a.isWorkedInCycle(activeCheckout.id);
        if (_workedCycleFilter == 'remaining' && (a.dnc || worked)) {
          return false;
        }
        if (_workedCycleFilter == 'worked' && !worked) {
          return false;
        }
      }
      if (effectiveAddressTagFilter != null &&
          !a.hasTag(effectiveAddressTagFilter)) {
        return false;
      }
      if (q.isEmpty) return true;
      return a.displayTitle.toLowerCase().contains(q) ||
          a.notes.toLowerCase().contains(q) ||
          a.name.toLowerCase().contains(q) ||
          a.city.toLowerCase().contains(q) ||
          a.tags.any((t) => t.toLowerCase().contains(q));
    }).toList();

    final isWide = MediaQuery.of(context).size.width >= 820;
    final centroid = territory.centroidPoint(linkedAddresses: addresses);
    final tagsBadge = territory.tags.isNotEmpty
        ? territory.tags.join(' · ')
        : HourglassTerritoryTag.fromDynamic(territory.locality).displayName;

    return Dialog(
      insetPadding: const EdgeInsets.all(14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1140, maxHeight: 780),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: const Color(0xFF1B365D),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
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
                      if (isWide) ...[
                        _buildHeaderActions(ws, territory, centroid),
                        const SizedBox(width: 4),
                      ],
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  if (!isWide) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [_buildHeaderActions(ws, territory, centroid)],
                    ),
                  ],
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
                            ws,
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
                            availableAddressTags,
                            effectiveAddressTagFilter,
                            showWorkedChecklist: showWorkedChecklist,
                            activeCheckout: activeCheckout,
                            workedCount: workedCount,
                            remainingCount: remainingCount,
                            nonDncCount: nonDncAddresses.length,
                          ),
                        ),
                      ],
                    )
                  : Column(
                      children: [
                        Expanded(
                          flex: _mobileMapExpanded ? 9 : 4,
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: _buildMapPane(
                                  ws,
                                  territory,
                                  polygons,
                                  annotations,
                                  addresses,
                                ),
                              ),
                              Positioned(
                                right: 8,
                                bottom: 8,
                                child: FloatingActionButton.small(
                                  heroTag: null,
                                  tooltip: _mobileMapExpanded
                                      ? 'Mostrar lista de endereços'
                                      : 'Expandir mapa',
                                  onPressed: () => setState(
                                    () => _mobileMapExpanded =
                                        !_mobileMapExpanded,
                                  ),
                                  child: Icon(
                                    _mobileMapExpanded
                                        ? Icons.view_agenda_outlined
                                        : Icons.open_in_full_rounded,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        if (!_mobileMapExpanded)
                          Expanded(
                            flex: 5,
                            child: _buildAddressListPane(
                              context,
                              territory,
                              filteredAddr,
                              addresses,
                              availableAddressTags,
                              effectiveAddressTagFilter,
                              showWorkedChecklist: showWorkedChecklist,
                              activeCheckout: activeCheckout,
                              workedCount: workedCount,
                              remainingCount: remainingCount,
                              nonDncCount: nonDncAddresses.length,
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
    HourglassWorkspace ws,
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
      backdropPolygons: ws.effectiveBackdropPolygons,
      showBackdropLabels: ws.backdropSettings.showLabels,
      backdropFillOpacity: ws.backdropSettings.fillOpacity,
      mode: _mode,
      draftPolygonRing: _mode == HourglassMapInteractionMode.drawPolygon
          ? _activeRing
          : null,
      selectedVertexIndex: _selectedVertexIdx,
      initialLayerStyle: _mapStyle,
      selectedDistanceMeters: _distanceMeters,
      fitRevision: _fitRevision,
      onLayerStyleChanged: (next) => setState(() => _mapStyle = next),
      onDistanceMetersChanged: (d) => setState(() => _distanceMeters = d),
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
    List<String> availableTags,
    String? activeTagFilter, {
    bool showWorkedChecklist = false,
    HourglassTerritoryRecord? activeCheckout,
    int workedCount = 0,
    int remainingCount = 0,
    int nonDncCount = 0,
  }) {
    final gpsNeedsLookupCount = allAddresses
        .where(
          (a) =>
              a.latitude != null &&
              a.longitude != null &&
              (_isEmptyOrGenericLine1(a.line1) ||
                  _looksLikeMarkerCode(a.line1)),
        )
        .length;
    final progress = nonDncCount > 0 ? workedCount / nonDncCount : 0.0;
    return Column(
      children: [
        if (showWorkedChecklist && activeCheckout != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            decoration: BoxDecoration(
              color: const Color(0xFF0D9488).withValues(alpha: 0.10),
              border: Border(
                bottom: BorderSide(
                  color: const Color(0xFF0D9488).withValues(alpha: 0.25),
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.checklist_rounded,
                      size: 18,
                      color: Color(0xFF0D9488),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Cartão em campo: $workedCount de $nonDncCount trabalhados ($remainingCount faltam)',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Ações em lote',
                      icon: const Icon(Icons.more_horiz, size: 18),
                      onSelected: (v) async {
                        await ref
                            .read(hourglassRepositoryProvider)
                            .setAllAddressesWorkedInCycle(
                              territoryId: territory.id,
                              recordId: activeCheckout.id,
                              worked: v == 'all',
                              workedByPublisherId: activeCheckout.userId,
                            );
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'all',
                          child: Text('Marcar todos como trabalhados'),
                        ),
                        PopupMenuItem(
                          value: 'none',
                          child: Text('Limpar marcações do ciclo'),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: progress.clamp(0.0, 1.0),
                    minHeight: 7,
                    color: const Color(0xFF16A34A),
                    backgroundColor: const Color(0xFF0D9488)
                        .withValues(alpha: 0.18),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    ChoiceChip(
                      label: Text('Todos ($nonDncCount)'),
                      selected: _workedCycleFilter == 'all',
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) =>
                          setState(() => _workedCycleFilter = 'all'),
                    ),
                    ChoiceChip(
                      key: const Key('chip_city_filter_remaining'),
                      label: Text('Faltam ($remainingCount)'),
                      selected: _workedCycleFilter == 'remaining',
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) =>
                          setState(() => _workedCycleFilter = 'remaining'),
                    ),
                    ChoiceChip(
                      key: const Key('chip_city_filter_worked'),
                      label: Text('Trabalhados ($workedCount)'),
                      selected: _workedCycleFilter == 'worked',
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) =>
                          setState(() => _workedCycleFilter = 'worked'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Filtrar endereço, etiqueta ou nota...',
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
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              ActionChip(
                avatar: const Icon(Icons.travel_explore, size: 15),
                label: Text(
                  gpsNeedsLookupCount > 0
                      ? 'Puxar Ruas ($gpsNeedsLookupCount)'
                      : 'Puxar Ruas (GPS)',
                ),
                onPressed: () =>
                    _showBatchReverseGeocodeDialog(territory, allAddresses),
              ),
              const SizedBox(width: 6),
              ActionChip(
                avatar: const Icon(Icons.route_outlined, size: 15),
                label: const Text('Ordenar Rota'),
                onPressed: () =>
                    _confirmAndOrderByRoute(territory, allAddresses),
              ),
              if (allAddresses.isNotEmpty) ...[
                const SizedBox(width: 6),
                ActionChip(
                  key: const ValueKey('btn_batch_transfer_addresses'),
                  avatar: const Icon(Icons.drive_file_move_outlined, size: 15),
                  label: const Text('Transferir'),
                  onPressed: () => _showBatchTransferAddressesDialog(
                    territory,
                    allAddresses,
                  ),
                ),
              ],
              if (availableTags.isNotEmpty) ...[
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Todas etiquetas'),
                  selected: activeTagFilter == null,
                  onSelected: (_) => setState(() => _addressTagFilter = null),
                ),
                for (final t in availableTags) ...[
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text(t),
                    selected: activeTagFilter?.toLowerCase() == t.toLowerCase(),
                    onSelected: (sel) =>
                        setState(() => _addressTagFilter = sel ? t : null),
                  ),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: 4),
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
              : () {
                  final canReorder =
                      _searchCtrl.text.trim().isEmpty &&
                      !_onlyDnc &&
                      activeTagFilter == null &&
                      (!showWorkedChecklist || _workedCycleFilter == 'all');
                  Widget buildAddrTile(
                    HourglassTerritoryAddress a,
                    int i, {
                    Key? key,
                    bool showDragHandle = false,
                  }) {
                    final numIdx = allAddresses.indexWhere((x) => x.id == a.id);
                    final isWorked =
                        showWorkedChecklist &&
                        activeCheckout != null &&
                        a.isWorkedInCycle(activeCheckout.id);
                    final hasPendingStreet =
                        a.latitude != null &&
                        a.longitude != null &&
                        (_isEmptyOrGenericLine1(a.line1) ||
                            _looksLikeMarkerCode(a.line1));
                    final badge = CircleAvatar(
                      radius: 13,
                      backgroundColor: a.dnc
                          ? Colors.redAccent
                          : (isWorked
                                ? const Color(0xFF16A34A)
                                : const Color(0xFF2563EB)),
                      child: Text(
                        numIdx >= 0 ? '${numIdx + 1}' : '•',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    );
                    return Container(
                      key: key,
                      decoration: const BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: Color(0x2294A3B8),
                            width: 0.7,
                          ),
                        ),
                      ),
                      child: ListTile(
                        dense: true,
                        onTap: () => _showAddOrEditAddressDialog(
                          territory,
                          existing: a,
                          allAddresses: allAddresses,
                        ),
                        leading:
                            showWorkedChecklist &&
                                !a.dnc &&
                                activeCheckout != null
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: 28,
                                    height: 28,
                                    child: Checkbox(
                                      key: Key('chk_addr_worked_${a.id}'),
                                      value: isWorked,
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      activeColor: const Color(0xFF16A34A),
                                      onChanged: (val) {
                                        ref
                                            .read(hourglassRepositoryProvider)
                                            .toggleAddressWorkedInCycle(
                                              addressId: a.id,
                                              recordId: activeCheckout.id,
                                              worked: val ?? false,
                                              workedByPublisherId:
                                                  activeCheckout.userId,
                                            );
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  badge,
                                ],
                              )
                            : badge,
                        title: Text(
                          a.displayTitle,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            decoration: isWorked
                                ? TextDecoration.lineThrough
                                : null,
                            color: isWorked ? Colors.grey : null,
                          ),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (a.name.isNotEmpty ||
                                a.lang.isNotEmpty ||
                                a.notes.isNotEmpty ||
                                a.city.isNotEmpty ||
                                (a.lastWorked != null &&
                                    a.lastWorked!.isNotEmpty) ||
                                hasPendingStreet)
                              Text(
                                [
                                  if (a.name.isNotEmpty) a.name,
                                  if (a.lang.isNotEmpty) a.lang,
                                  if (a.notes.isNotEmpty) a.notes,
                                  if (a.city.isNotEmpty) a.city,
                                  if (a.lastWorked != null &&
                                      a.lastWorked!.isNotEmpty)
                                    'Últ. visita: ${AppDateUtils.formatIsoToBr(a.lastWorked)}',
                                  if (hasPendingStreet) 'GPS sem rua',
                                ].join(' · '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            if (a.tags.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Wrap(
                                spacing: 4,
                                runSpacing: 2,
                                children: [
                                  for (final t in a.tagObjects)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Color(t.resolvedColorInt)
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                        border: Border.all(
                                          color: Color(t.resolvedColorInt)
                                              .withValues(alpha: 0.45),
                                        ),
                                      ),
                                      child: Text(
                                        t.displayName,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600,
                                          color: Color(t.resolvedColorInt),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (a.latitude != null && a.longitude != null)
                              IconButton(
                                tooltip: 'Abrir coordenadas',
                                visualDensity: VisualDensity.compact,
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
                              tooltip: 'Transferir para outro cartão',
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(
                                Icons.drive_file_move_outlined,
                                size: 19,
                              ),
                              onPressed: () =>
                                  _quickTransferSingleAddress(territory, a),
                            ),
                            IconButton(
                              tooltip: a.dnc
                                  ? 'Desmarcar Não Bater (DNC)'
                                  : 'Marcar como Não Bater (DNC)',
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                a.dnc
                                    ? Icons.block
                                    : Icons.check_circle_outline,
                                color: a.dnc ? Colors.redAccent : Colors.grey,
                                size: 20,
                              ),
                              onPressed: () => ref
                                  .read(hourglassRepositoryProvider)
                                  .toggleAddressDnc(a.id, !a.dnc),
                            ),
                            if (showDragHandle)
                              ReorderableDragStartListener(
                                index: i,
                                child: const Padding(
                                  padding: EdgeInsets.only(left: 2),
                                  child: Icon(
                                    Icons.drag_handle_rounded,
                                    size: 20,
                                    color: Colors.grey,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  }

                  if (canReorder && filtered.length > 1) {
                    return ReorderableListView.builder(
                      buildDefaultDragHandles: false,
                      itemCount: filtered.length,
                      onReorderItem: (oldIndex, newIndex) async {
                        if (oldIndex == newIndex) return;
                        final reordered = List<HourglassTerritoryAddress>.from(
                          filtered,
                        );
                        final moved = reordered.removeAt(oldIndex);
                        reordered.insert(newIndex, moved);
                        final numbered = [
                          for (var k = 0; k < reordered.length; k++)
                            reordered[k].copyWith(sortOrder: k + 1),
                        ];
                        try {
                          await ref
                              .read(hourglassRepositoryProvider)
                              .upsertManyTerritoryAddresses(numbered);
                        } catch (e, st) {
                          AppLogger.warning(
                            'Falha ao reordenar endereços',
                            e,
                            st,
                          );
                          _showSnack('Erro ao salvar ordem: $e', isError: true);
                        }
                      },
                      itemBuilder: (ctx, i) => buildAddrTile(
                        filtered[i],
                        i,
                        key: ValueKey('addr_reorder_${filtered[i].id}'),
                        showDragHandle: true,
                      ),
                    );
                  }

                  return ListView.builder(
                    itemCount: filtered.length,
                    itemBuilder: (ctx, i) => buildAddrTile(filtered[i], i),
                  );
                }(),
        ),
      ],
    );
  }
}
