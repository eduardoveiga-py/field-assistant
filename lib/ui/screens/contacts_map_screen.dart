import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:drift/drift.dart' as drift show Value;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_logger.dart';
import '../../core/app_theme.dart';
import '../../database/app_database.dart';
import '../../reports/report_export_service.dart';
import '../../territory/geocoding_service.dart';
import '../../territory/geolocation_helper.dart';
import '../../territory/landmark_manager.dart';
import '../../territory/mbtiles/mbtiles_service.dart';
import '../../territory/sector_manager.dart';
import '../../territory/tile_cache/tile_cache_service.dart';
import '../providers.dart';
import '../widgets/managed_text_controllers.dart';
import '../widgets/map_location_picker_dialog.dart';
import '../../contacts/person_hand_off_helper.dart';
import '../../territory/territory_coverage_engine.dart';
import '../../territory/territory_data_port_service.dart';
import '../../reports/web_downloader.dart';
import '../widgets/screen_hero_accent_band.dart';
import 'person_detail_screen.dart';
import 'download_maps_screen.dart';
import '../widgets/map/dynamic_tile_layer.dart';
import '../widgets/map/map_layer_and_engine_sheet.dart';
import '../widgets/map/maplibre_vector_map_view.dart';
import '../widgets/map/native_platform_territory_map.dart';
import '../../territory/map_engine_adapter.dart';
import '../../territory/map_engine/google_maps_web_loader.dart';
import '../../territory/map_engine/map_engine_selector.dart';
import '../../territory/map_engine/maplibre_native_adapter.dart';
import '../../territory/map_engine/territory_map_overlay_model.dart';
import '../../territory/geocoding/offline_geocoding_service.dart';
import '../../territory/routing/offline_routing_engine.dart';
import '../../territory/routing/external_navigation_launcher.dart';
import 'contacts_map/offline_search_modal.dart';
import '../widgets/person_deletion_dialog.dart';
import '../../inbox/email_html_sanitizer.dart';
import '../widgets/markdown_preview_text.dart';
import '../widgets/rich_formatted_editing_controller.dart';
import '../widgets/rich_markdown_toolbar.dart';
import '../widgets/searchable_select.dart';

part 'contacts_map/territory_modals.dart';
part 'contacts_map/contacts_map_canvas.dart';
part 'contacts_map/contacts_map_list_view.dart';
part 'contacts_map/contacts_map_camera.dart';
part 'contacts_map/contacts_map_navigation_and_gps.dart';
part 'contacts_map/contacts_map_overlays.dart';
part 'contacts_map/contacts_map_pins.dart';

class ContactsMapScreen extends ConsumerStatefulWidget {
  final String? highlightPersonId;
  final Future<ReverseGeocodingResult?> Function(String)? geocodeAddress;
  final MapEngineAdapter? mapEngineAdapter;
  final MapEnginePreference initialEnginePreference;
  final OfflineRoutingEngine? verifiedRegionalRoutingEngine;

  const ContactsMapScreen({
    super.key,
    this.highlightPersonId,
    this.geocodeAddress,
    this.mapEngineAdapter,
    this.initialEnginePreference = MapEnginePreference.auto,
    this.verifiedRegionalRoutingEngine,
  });

  @override
  ConsumerState<ContactsMapScreen> createState() => _ContactsMapScreenState();
}

class _ContactsMapScreenState extends ConsumerState<ContactsMapScreen>
    with SingleTickerProviderStateMixin {
  void _updateState(VoidCallback fn) => setState(fn);
  final TransformationController _transformationController =
      TransformationController();
  bool _hasAppliedInitialMatrix = false;
  bool _hasScheduledInitialCenter = false;
  double _pendingInitialDx = 0.0;
  double _pendingInitialDy = 0.0;
  int _matrixSyncGeneration = 0;
  bool _hasPendingResizeSync = false;
  double _pendingResizeDeltaViewerW = 0.0;
  double _pendingResizeDeltaViewerH = 0.0;
  double _pendingResizeDeltaOriginPx = 0.0;
  double _pendingResizeDeltaOriginPy = 0.0;
  bool _suppressTileBoundsListener = false;
  String? _highlightPersonId;
  String _selectedStatusFilter =
      'Todos'; // 'Todos', 'Estudos', 'Revisitas', 'Interessados'
  String _selectedDayFilter = 'Todos'; // 'Todos', 'Segunda', 'Terça', 'Quarta', 'Quinta', 'Sexta', 'Sábado', 'Domingo'
  String _selectedNeighborhood = 'Todos';
  String _viewMode = 'Mapa Interativo'; // 'Mapa Interativo', 'Lista / Bairros'
  bool _showLandmarks = true;
  PersonEntry? _selectedPinPerson;
  TerritoryLandmark? _selectedPinLandmark;

  final Set<String> _geocodedPersonIds = {};
  bool _hasCenteredHighlightPerson = false;
  bool _geocodeInFlight = false;
  ProviderSubscription<AsyncValue<List<PersonEntry>>>? _peopleSubscription;
  int _zoom = 15;
  double? _activeCenterLng;
  double? _activeCenterLat;
  static const double _tileSize = 256.0;
  DateTime? _lastZoomChangeTime;
  // Rotação manual do mapa via ValueNotifier para evitar rebuild da tela a 60/120fps.
  final ValueNotifier<double> _rotationNotifier = ValueNotifier<double>(0.0);
  late final AnimationController _rotationAnimController;
  Animation<double>? _rotationAnimation;
  final Map<int, Offset> _touchPointers = {};
  double _twoFingerStartAngle = 0.0;
  double _rotationAtTouchStart = 0.0;
  bool _isMouseRotating = false;
  double _mouseRotateStartAngle = 0.0;
  double _rotationAtMouseStart = 0.0;
  ({double latitude, double longitude})? _userGpsLocation; // Localização GPS
  bool _isLocatingUser = false;
  String? _gpsStartupBanner;
  Size? _lastConstraintsSize;
  int? _lastGridHalfSize;
  late MapEngineAdapter _mapEngineAdapter;
  bool _ownsMapEngineAdapter = false;
  late MapEnginePreference _enginePreference;
  NativeMapProviderKind _activeNativeProvider = NativeMapProviderKind.none;
  String? _nativeFallbackReason;
  final NativePlatformMapController _nativeMapController =
      NativePlatformMapController();
  String? _activeVectorPackageId;
  OfflineMapFormat _activeVectorPackageFormat = OfflineMapFormat.pmtiles;
  OfflineRoutingEngine? _verifiedRegionalRoutingEngine;

  bool get _hasVerifiedRegionalRoutingGraph =>
      _verifiedRegionalRoutingEngine != null &&
      _verifiedRegionalRoutingEngine!.nodes.isNotEmpty;

  String get _activeDisplayEngineName => switch (_activeNativeProvider) {
    NativeMapProviderKind.appleMaps => 'Apple Maps (iOS Nativo)',
    NativeMapProviderKind.googleMaps => 'Google Maps Integrado',
    NativeMapProviderKind.none => _mapEngineAdapter.engineName,
  };

  void _configureMapEngine({required bool disposePrevious}) {
    final selection = MapEngineSelector.resolve(
      overrideAdapter: widget.mapEngineAdapter,
      preference: _enginePreference,
    );
    if (disposePrevious && _ownsMapEngineAdapter) {
      _mapEngineAdapter.dispose();
    }
    _mapEngineAdapter = selection.adapter;
    _ownsMapEngineAdapter = selection.ownsAdapter;
    _activeVectorPackageId = selection.activePackageId;
    _activeVectorPackageFormat = selection.activePackageFormat;
    _activeNativeProvider = selection.nativeProvider;
    _nativeFallbackReason = selection.nativeFallbackReason;

    _mapEngineAdapter.initialize().then((_) {
      if (mounted) {
        final targetLat = _activeCenterLat ?? GeolocationHelper.defaultLat;
        final targetLng = _activeCenterLng ?? GeolocationHelper.defaultLng;
        final targetBearing = _rotationNotifier.value * (180.0 / math.pi);
        _mapEngineAdapter.moveCamera(
          MapViewportState(
            latitude: targetLat,
            longitude: targetLng,
            zoom: _zoom.toDouble(),
            bearingDegrees: targetBearing,
          ),
        );
        if (_activeNativeProvider != NativeMapProviderKind.none) {
          unawaited(
            _nativeMapController.moveCamera(
              targetLat,
              targetLng,
              zoom: _zoom.toDouble(),
              bearing: targetBearing,
            ),
          );
        }
      }
    });
  }

  Future<void> _loadSavedEnginePreference() async {
    try {
      final db = ref.read(databaseProvider);
      final saved = await MapEngineSelector.loadSavedPreference(db);
      if (!mounted || saved == _enginePreference) return;
      _updateState(() {
        _enginePreference = saved;
        _configureMapEngine(disposePrevious: true);
      });
    } catch (e, st) {
      AppLogger.debug(
        'Não foi possível restaurar preferência salva de mapa: $e',
        st,
      );
    }
  }

  Future<void> _persistEnginePreference(MapEnginePreference pref) async {
    try {
      await MapEngineSelector.savePreference(ref.read(databaseProvider), pref);
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao persistir motor de mapa escolhido (${pref.name})',
        e,
        st,
      );
    }
  }

  void _handleTilesRevisionChanged() {
    if (!mounted) return;
    final currentPkg = MBTilesService.instance.primaryVectorPackage;
    final pkgChanged =
        currentPkg?.id != _activeVectorPackageId ||
        (currentPkg?.format ?? OfflineMapFormat.pmtiles) !=
            _activeVectorPackageFormat;
    final needsVectorSwitch =
        widget.mapEngineAdapter == null &&
        _enginePreference == MapEnginePreference.auto &&
        MapLibreVectorMapView.isSupportedOnCurrentPlatform &&
        ((currentPkg != null && _mapEngineAdapter is! MaplibreNativeAdapter) ||
            (currentPkg == null && _mapEngineAdapter is MaplibreNativeAdapter));
    if (pkgChanged || needsVectorSwitch) {
      setState(() {
        _configureMapEngine(disposePrevious: true);
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _verifiedRegionalRoutingEngine = widget.verifiedRegionalRoutingEngine;
    _enginePreference = widget.initialEnginePreference;
    _configureMapEngine(disposePrevious: false);
    if (widget.mapEngineAdapter == null &&
        widget.initialEnginePreference == MapEnginePreference.auto) {
      unawaited(_loadSavedEnginePreference());
    }
    MBTilesService.instance.tilesRevision.addListener(
      _handleTilesRevisionChanged,
    );
    _rotationAnimController =
        AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: 350),
          )
          ..addListener(() {
            if (_rotationAnimation != null) {
              _rotationNotifier.value = _rotationAnimation!.value;
            }
          })
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed) {
              _rotationNotifier.value = 0.0;
            }
          });
    _highlightPersonId = widget.highlightPersonId;
    if (widget.highlightPersonId == null) {
      _initGpsCameraPosition();
    }
    MBTilesService.instance
        .init()
        .then((_) => _handleTilesRevisionChanged())
        .catchError((Object e, StackTrace st) {
          AppLogger.warning(
            'Falha ao inicializar pacotes offline .mbtiles no mapa',
            e,
            st,
          );
        });
    _peopleSubscription = ref.listenManual<AsyncValue<List<PersonEntry>>>(
      peopleStreamProvider,
      (_, next) {
        next.whenData(_syncHighlightSideEffects);
      },
      fireImmediately: true,
    );
  }

  @override
  void didUpdateWidget(covariant ContactsMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.verifiedRegionalRoutingEngine !=
        widget.verifiedRegionalRoutingEngine) {
      _verifiedRegionalRoutingEngine = widget.verifiedRegionalRoutingEngine;
    }
    if (oldWidget.highlightPersonId != widget.highlightPersonId) {
      _highlightPersonId = widget.highlightPersonId;
      _hasCenteredHighlightPerson = false;
      if (widget.highlightPersonId == null) {
        _initGpsCameraPosition();
      } else {
        final current = ref.read(peopleStreamProvider).value;
        if (current != null) {
          _syncHighlightSideEffects(current);
        }
      }
    }
  }

  void _syncHighlightSideEffects(List<PersonEntry> contacts) {
    final targetId = _highlightPersonId;
    if (targetId == null || !mounted) return;
    PersonEntry? highlightPerson;
    for (final c in contacts) {
      if (c.id == targetId) {
        highlightPerson = c;
        break;
      }
    }
    if (highlightPerson == null) return;

    final hasCoords =
        highlightPerson.latitude != null &&
        highlightPerson.longitude != null &&
        (highlightPerson.latitude != 0.0 || highlightPerson.longitude != 0.0) &&
        highlightPerson.latitude!.abs() <= 90 &&
        highlightPerson.longitude!.abs() <= 180;

    if (hasCoords && _selectedPinPerson == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _selectedPinPerson != null) return;
        setState(() {
          _selectedPinPerson = highlightPerson;
        });
      });
      return;
    }

    if (!hasCoords &&
        !_geocodeInFlight &&
        highlightPerson.address != null &&
        highlightPerson.address!.trim().isNotEmpty &&
        !_geocodedPersonIds.contains(highlightPerson.id)) {
      _geocodedPersonIds.add(highlightPerson.id);
      _geocodeInFlight = true;
      final personToGeocode = highlightPerson;
      Future.delayed(const Duration(milliseconds: 250), () async {
        try {
          if (!mounted) return;
          final res = widget.geocodeAddress != null
              ? await widget.geocodeAddress!(personToGeocode.address!)
              : await GeocodingService.geocodeAddress(
                  personToGeocode.address!,
                  db: ref.read(databaseProvider),
                );
          if (res == null || !mounted) return;
          final review = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Localização aproximada'),
              content: const Text(
                'A busca por endereço pode apontar para o lugar errado. Revise e selecione o ponto no mapa antes de salvar.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Agora não'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Revisar no mapa'),
                ),
              ],
            ),
          );
          if (review != true || !mounted) return;
          final selected = await showDialog<ReverseGeocodingResult>(
            context: context,
            builder: (_) => MapLocationPickerDialog(
              initialLat: res.latitude,
              initialLng: res.longitude,
              initialAddress: personToGeocode.address,
            ),
          );
          if (selected != null && mounted) {
            await ref
                .read(repositoryProvider)
                .applyGeocodedCoordinates(
                  personId: personToGeocode.id,
                  expectedAddress: personToGeocode.address!,
                  latitude: selected.latitude,
                  longitude: selected.longitude,
                );
          }
        } catch (e, st) {
          AppLogger.warning(
            'Não foi possível salvar a localização obtida pelo endereço.',
            e,
            st,
          );
        } finally {
          _geocodeInFlight = false;
        }
      });
    }
  }

  @override
  void dispose() {
    MBTilesService.instance.tilesRevision.removeListener(
      _handleTilesRevisionChanged,
    );
    _peopleSubscription?.close();
    _transformationController.dispose();
    _rotationAnimController.dispose();
    _rotationNotifier.dispose();
    if (_ownsMapEngineAdapter) {
      _mapEngineAdapter.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final peopleAsync = ref.watch(peopleStreamProvider);
    final landmarks = ref.watch(landmarksStreamProvider).value ?? [];
    final studies = ref.watch(studiesStreamProvider).value ?? [];
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isFullscreen = ref.watch(isMapFullscreenProvider);

    return Scaffold(
      appBar: isFullscreen
          ? null
          : AppBar(
              title: Semantics(
                header: true,
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text('Mapa dos Contatos e Território'),
                ),
              ),
              bottom: ScreenHeroAccentBand.territory(),
              actions: [
                Semantics(
                  button: true,
                  label: 'Baixar e gerenciar mapas offline',
                  child: IconButton(
                    icon: const Icon(Icons.download_for_offline),
                    tooltip: 'Baixar Mapas Offline',
                    onPressed: () => DownloadMapsScreen.show(context),
                  ),
                ),
                Semantics(
                  button: true,
                  label: 'Buscar contatos, marcos e setores offline',
                  child: IconButton(
                    icon: const Icon(Icons.search),
                    tooltip: 'Buscar no Território (Offline)',
                    onPressed: () => _showOfflineSearchModal(context),
                  ),
                ),
                Semantics(
                  button: true,
                  selected: _viewMode == 'Mapa Interativo',
                  label: 'Alternar para modo Mapa Interativo',
                  child: IconButton(
                    icon: const Icon(Icons.map_outlined),
                    tooltip: 'Ver Mapa Interativo',
                    onPressed: () {
                      setState(() {
                        _viewMode = 'Mapa Interativo';
                      });
                    },
                  ),
                ),
                Semantics(
                  button: true,
                  selected: _viewMode == 'Lista / Bairros',
                  label: 'Alternar para modo Lista por Bairros',
                  child: IconButton(
                    icon: const Icon(Icons.view_agenda_outlined),
                    tooltip: 'Ver em Lista / Bairros',
                    onPressed: () {
                      setState(() {
                        _viewMode = 'Lista / Bairros';
                      });
                    },
                  ),
                ),
                SearchablePopupMenuButton<String>(
                  tooltip: 'Mais Opções do Mapa',
                  menuTitle: 'Mais Opções do Mapa',
                  onSelected: (val) {
                    final people = peopleAsync.value ?? [];
                    if (val == 'pdf') {
                      final sectors =
                          ref.read(sectorsStreamProvider).value ?? [];
                      ReportExportService.exportContactsMapPdf(
                        context: context,
                        people: people,
                        landmarks: landmarks,
                        sectors: sectors,
                      );
                    } else if (val == 'offline') {
                      DownloadMapsScreen.show(context);
                    } else if (val == 'google_maps') {
                      _openStandardGoogleMaps(people, landmarks);
                    } else if (val == 'landmark') {
                      _showAddLandmarkModal(context);
                    } else if (val == 'coverage') {
                      _showCoverageAnalysisModal(context, people);
                    } else if (val == 'duplicates') {
                      _showDuplicateAnalysisModal(context, people);
                    } else if (val == 'import') {
                      _showImportTerritoryDialog(context);
                    } else if (val == 'kml') {
                      _exportKml(context, people);
                    } else if (val == 'geojson') {
                      _exportGeoJson(context, people);
                    } else if (val == 'csv') {
                      _exportCsv(context, people);
                    }
                  },
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(
                      value: 'coverage',
                      child: Row(
                        children: [
                          Icon(
                            Icons.analytics_outlined,
                            size: 18,
                            color: AppTheme.primaryBlue,
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Índice de Cobertura (IC) & Zonas',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'duplicates',
                      child: Row(
                        children: [
                          Icon(
                            Icons.compare_arrows,
                            size: 18,
                            color: Color(0xFFD97706),
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Detectar Duplicidades (<25m)',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'import',
                      child: Row(
                        children: [
                          Icon(
                            Icons.file_upload_outlined,
                            size: 18,
                            color: Color(0xFF0D9488),
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Importar Território (KML/GeoJSON/CSV)',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'kml',
                      child: Row(
                        children: [
                          Icon(
                            Icons.share_location,
                            size: 18,
                            color: Color(0xFF16A34A),
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Exportar KML (Google Earth)',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'geojson',
                      child: Row(
                        children: [
                          Icon(
                            Icons.data_object,
                            size: 18,
                            color: Color(0xFF7C3AED),
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Exportar GeoJSON Padrão',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'csv',
                      child: Row(
                        children: [
                          Icon(
                            Icons.table_chart_outlined,
                            size: 18,
                            color: Color(0xFF0284C7),
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Exportar Planilha (CSV)',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'pdf',
                      child: Row(
                        children: [
                          Icon(Icons.picture_as_pdf, size: 18),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Exportar Mapa Geral (PDF)',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'offline',
                      child: Row(
                        children: [
                          Icon(Icons.download_for_offline_outlined, size: 18),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Baixar Mapa Offline',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'google_maps',
                      child: Row(
                        children: [
                          Icon(Icons.public, size: 18),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Abrir no Google Maps',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'landmark',
                      child: Row(
                        children: [
                          Icon(Icons.add_location_alt_outlined, size: 18),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '+ Ponto de Referência',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton:
          (_selectedPinPerson == null && _selectedPinLandmark == null)
          ? FloatingActionButton.extended(
              heroTag: 'fab_add_landmark',
              backgroundColor: AppTheme.accentTeal,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_location),
              label: const Text('+ Ponto de Referência'),
              onPressed: () => _showAddLandmarkModal(context),
            )
          : null,
      body: peopleAsync.when(
        data: (people) {
          final neighborhoods = <String>{'Todos'};
          for (final p in people) {
            if (p.address != null && p.address!.isNotEmpty) {
              neighborhoods.add(_extractNeighborhood(p.address));
            }
          }

          final filtered = people.where((p) {
            // Se for o contato em destaque vindo do perfil individual, nunca exclui por filtros
            if (_highlightPersonId != null && p.id == _highlightPersonId) {
              return true;
            }

            final hasLoc =
                (p.address != null && p.address!.trim().isNotEmpty) ||
                (p.latitude != null && p.longitude != null);
            if (!hasLoc) return false;

            if (_selectedStatusFilter == 'Todos') {
              if (p.status == 'revisita_encerrada' || p.status == 'encerrado') {
                return false;
              }
            } else if (_selectedStatusFilter == 'Estudos' &&
                p.status != 'estudo') {
              return false;
            } else if (_selectedStatusFilter == 'Revisitas' &&
                p.status != 'revisita') {
              return false;
            } else if (_selectedStatusFilter == 'Interessados' &&
                p.status != 'interessado') {
              return false;
            } else if (_selectedStatusFilter == 'Estrangeiros') {
              final tags = p.tags.toLowerCase();
              final notes = (p.generalNotes ?? '').toLowerCase();
              final isForeign =
                  tags.contains('estrangeiro') ||
                  notes.contains('idioma') ||
                  notes.contains('língua') ||
                  notes.contains('estrangeir') ||
                  notes.contains('inglês') ||
                  notes.contains('espanhol') ||
                  notes.contains('francês') ||
                  notes.contains('chinês') ||
                  notes.contains('coreano') ||
                  notes.contains('crioulo') ||
                  notes.contains('árabe');
              if (!isForeign) return false;
            } else if (_selectedStatusFilter == 'Encerrados' &&
                !(p.status == 'revisita_encerrada' ||
                    p.status == 'encerrado' ||
                    p.status == 'concluido')) {
              return false;
            }

            if (_selectedNeighborhood != 'Todos') {
              final b = _extractNeighborhood(p.address);
              if (b != _selectedNeighborhood) return false;
            }

            if (_selectedDayFilter != 'Todos') {
              final sched = (p.preferredSchedule ?? '').toLowerCase();
              final dayNorm = _selectedDayFilter.toLowerCase();
              if (!sched.contains(dayNorm.substring(0, 3))) return false;
            }

            return true;
          }).toList();

          return Column(
            children: [
              // Barra de filtros superior
              Container(
                color: isDark ? const Color(0xFF0F172A) : Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Column(
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final status in [
                            'Todos',
                            'Estudos',
                            'Revisitas',
                            'Interessados',
                            'Estrangeiros',
                            'Encerrados',
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(status),
                                selected: _selectedStatusFilter == status,
                                onSelected: (sel) {
                                  if (sel) {
                                    setState(
                                      () => _selectedStatusFilter = status,
                                    );
                                  }
                                },
                                selectedColor: AppTheme.primaryBlue.withValues(
                                  alpha: 0.15,
                                ),
                              ),
                            ),
                          const VerticalDivider(width: 12),
                          SearchableDropdownButton<String>(
                            value: _selectedDayFilter,
                            underline: const SizedBox.shrink(),
                            menuTitle: 'Dia da Visita',
                            hint: const Text('Dia da Visita'),
                            items:
                                [
                                  'Todos',
                                  'Segunda',
                                  'Terça',
                                  'Quarta',
                                  'Quinta',
                                  'Sexta',
                                  'Sábado',
                                  'Domingo',
                                ].map((d) {
                                  return DropdownMenuItem(
                                    value: d,
                                    child: Text(
                                      d == 'Todos' ? 'Qualquer Dia' : d,
                                      style: const TextStyle(fontSize: 13),
                                    ),
                                  );
                                }).toList(),
                            onChanged: (val) {
                              if (val != null) {
                                setState(() => _selectedDayFilter = val);
                              }
                            },
                          ),
                          const SizedBox(width: 8),
                          if (neighborhoods.length > 2)
                            SearchableDropdownButton<String>(
                              value:
                                  neighborhoods.contains(_selectedNeighborhood)
                                  ? _selectedNeighborhood
                                  : 'Todos',
                              menuTitle: 'Filtrar por Bairro',
                              underline: const SizedBox.shrink(),
                              items: neighborhoods.map((b) {
                                return DropdownMenuItem(
                                  value: b,
                                  child: Text(
                                    b == 'Todos' ? 'Todos os Bairros' : b,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                );
                              }).toList(),
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() => _selectedNeighborhood = val);
                                }
                              },
                            ),
                          const SizedBox(width: 8),
                          FilterChip(
                            avatar: Icon(
                              Icons.place,
                              size: 16,
                              color: _showLandmarks
                                  ? Colors.white
                                  : AppTheme.accentTeal,
                            ),
                            label: Text('Pontos Ref. (${landmarks.length})'),
                            selected: _showLandmarks,
                            onSelected: (val) =>
                                setState(() => _showLandmarks = val),
                            selectedColor: AppTheme.accentTeal,
                            labelStyle: TextStyle(
                              color: _showLandmarks ? Colors.white : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '${filtered.length} contatos • ${landmarks.length} marcos de referência',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: isDark
                                  ? const Color(0xFFCBD5E1)
                                  : AppTheme.textMuted,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                OutlinedButton.icon(
                                  key: const ValueKey(
                                    'btn_contacts_map_engine_picker',
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    minimumSize: const Size(36, 36),
                                  ),
                                  icon: Icon(
                                    _activeNativeProvider !=
                                            NativeMapProviderKind.none
                                        ? Icons.map
                                        : Icons.layers_outlined,
                                    size: 16,
                                  ),
                                  label: Text(switch (_activeNativeProvider) {
                                    NativeMapProviderKind.appleMaps =>
                                      'Apple Maps',
                                    NativeMapProviderKind.googleMaps =>
                                      'Google Maps',
                                    NativeMapProviderKind.none =>
                                      'Motor do Mapa',
                                  }, style: const TextStyle(fontSize: 12)),
                                  onPressed: () =>
                                      _showMapLayerStylesModal(context),
                                ),
                                const SizedBox(width: 6),
                                if (filtered.isNotEmpty)
                                  ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppTheme.accentTeal,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      minimumSize: const Size(36, 36),
                                    ),
                                    icon: const Icon(
                                      Icons.directions,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Traçar Rota',
                                      style: TextStyle(fontSize: 12),
                                    ),
                                    onPressed: () =>
                                        _openMultiContactRoute(filtered),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),

              // Corpo da Tela: Mapa Interativo Visual OU Lista por Bairros
              Expanded(
                child: _viewMode == 'Mapa Interativo'
                    ? _buildInteractiveVisualMap(filtered, landmarks)
                    : filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.location_off_outlined,
                                size: 56,
                                color: Colors.grey.shade400,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Nenhum contato com endereço cadastrado coincide com os filtros selecionados.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: isDark
                                      ? const Color(0xFFCBD5E1)
                                      : AppTheme.textMuted,
                                  fontSize: 15,
                                ),
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.filter_alt_off),
                                label: const Text('Limpar Filtros'),
                                onPressed: () {
                                  setState(() {
                                    _selectedStatusFilter = 'Todos';
                                    _selectedDayFilter = 'Todos';
                                    _selectedNeighborhood = 'Todos';
                                  });
                                },
                              ),
                            ],
                          ),
                        ),
                      )
                    : _buildGroupedNeighborhoodList(filtered, studies),
              ),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) =>
            Center(child: Text('Erro ao carregar contatos: $err')),
      ),
    );
  }
}

typedef _DynamicTileLayer = DynamicTileLayer;
