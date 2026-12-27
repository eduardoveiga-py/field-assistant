import 'dart:async';
import 'dart:ui' as ui;

import 'package:apple_maps_flutter/apple_maps_flutter.dart' as apple;
import 'package:flutter/foundation.dart'
    show TargetPlatform, Uint8List, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../territory/map_engine/google_maps_config.dart';
import '../../../territory/map_engine/google_maps_web_loader.dart';
import '../../../territory/map_engine/map_engine_selector.dart';
import '../../../territory/map_engine/territory_map_overlay_model.dart';
import '../../../territory/map_engine_adapter.dart';

/// Controlador imperativo leve que permite aos botões flutuantes de zoom,
/// bússola/norte, GPS e busca moverem a câmera do Apple Maps / Google Maps.
class NativePlatformMapController {
  Future<void> Function(
    double latitude,
    double longitude, {
    double? zoom,
    double? bearing,
  })?
  _moveHandler;
  Future<void> Function(double delta)? _zoomDeltaHandler;

  void attach({
    required Future<void> Function(
      double latitude,
      double longitude, {
      double? zoom,
      double? bearing,
    })
    moveHandler,
    required Future<void> Function(double delta) zoomDeltaHandler,
  }) {
    _moveHandler = moveHandler;
    _zoomDeltaHandler = zoomDeltaHandler;
  }

  void detach() {
    _moveHandler = null;
    _zoomDeltaHandler = null;
  }

  bool get isAttached => _moveHandler != null;

  Future<void> moveCamera(
    double latitude,
    double longitude, {
    double? zoom,
    double? bearing,
  }) async {
    final handler = _moveHandler;
    if (handler == null) return;
    try {
      await handler(latitude, longitude, zoom: zoom, bearing: bearing);
    } catch (e, st) {
      AppLogger.debug(
        'Ignorando moveCamera em controlador nativo descartado: $e',
        st,
      );
    }
  }

  Future<void> zoomBy(double delta) async {
    final handler = _zoomDeltaHandler;
    if (handler == null) return;
    try {
      await handler(delta);
    } catch (e, st) {
      AppLogger.debug(
        'Ignorando zoomBy em controlador nativo descartado: $e',
        st,
      );
    }
  }
}

class _NativePinBitmapCache {
  static final Map<String, Uint8List> _pngCache = {};
  static final Set<String> _pendingKeys = {};

  static String cacheKey({
    required Color color,
    required bool isSelected,
    required bool isHighlighted,
    required bool isLandmark,
  }) => '${color.toARGB32()}|$isSelected|$isHighlighted|$isLandmark';

  static Uint8List? getCachedPng({
    required Color color,
    required bool isSelected,
    required bool isHighlighted,
    required bool isLandmark,
  }) =>
      _pngCache[cacheKey(
        color: color,
        isSelected: isSelected,
        isHighlighted: isHighlighted,
        isLandmark: isLandmark,
      )];

  static Future<bool> warmUp(TerritoryMapOverlayModel model) async {
    var addedAny = false;
    Future<void> ensureKey({
      required Color color,
      required bool isSelected,
      required bool isHighlighted,
      required bool isLandmark,
    }) async {
      final key = cacheKey(
        color: color,
        isSelected: isSelected,
        isHighlighted: isHighlighted,
        isLandmark: isLandmark,
      );
      if (_pngCache.containsKey(key) || _pendingKeys.contains(key)) return;
      _pendingKeys.add(key);
      try {
        final bytes = await _renderBadgePng(
          color: color,
          isSelected: isSelected,
          isHighlighted: isHighlighted,
          isLandmark: isLandmark,
        );
        if (bytes != null && bytes.isNotEmpty) {
          _pngCache[key] = bytes;
          addedAny = true;
        }
      } catch (_) {
        // Fallback gracioso para defaultMarkerWithHue em ambientes headless.
      } finally {
        _pendingKeys.remove(key);
      }
    }

    for (final pin in model.contactPins) {
      await ensureKey(
        color: pin.color,
        isSelected: pin.isSelected,
        isHighlighted: pin.isHighlighted,
        isLandmark: false,
      );
    }
    for (final lm in model.landmarkPins) {
      await ensureKey(
        color: lm.color,
        isSelected: lm.isSelected,
        isHighlighted: false,
        isLandmark: true,
      );
    }
    return addedAny;
  }

  static Future<Uint8List?> _renderBadgePng({
    required Color color,
    required bool isSelected,
    required bool isHighlighted,
    required bool isLandmark,
  }) async {
    const double size = 56;
    const Offset center = Offset(size / 2, size / 2);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, size, size));

    if (isHighlighted) {
      final glowPaint = Paint()
        ..color = color.withValues(alpha: 0.25)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(center, 27, glowPaint);
    }

    final radius = isSelected || isHighlighted ? 20.0 : 17.0;
    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 4.0
      ..style = PaintingStyle.stroke;

    if (isLandmark) {
      final rect = Rect.fromCenter(
        center: center,
        width: radius * 1.9,
        height: radius * 1.9,
      );
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(10));
      canvas.drawRRect(rrect, fillPaint);
      canvas.drawRRect(rrect, borderPaint);
    } else {
      canvas.drawCircle(center, radius, fillPaint);
      canvas.drawCircle(center, radius, borderPaint);
    }

    final innerPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, isSelected ? 6.0 : 4.5, innerPaint);

    final picture = recorder.endRecording();
    final image = await picture.toImage(size.toInt(), size.toInt());
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }
}

/// Wrapper multiplataforma para Apple Maps (`apple_maps_flutter`) e Google Maps
/// integrado (`google_maps_flutter`), preservando integralmente marcações locais,
/// zonas esquecidas (>90 dias), marcos de referência, setores e ações do usuário.
class NativePlatformTerritoryMap extends StatefulWidget {
  final NativeMapProviderKind provider;
  final TerritoryMapOverlayModel overlayModel;
  final double initialLat;
  final double initialLng;
  final double initialZoom;
  final double initialBearing;
  final bool isDarkMode;
  final NativePlatformMapController? controller;
  final ValueChanged<String> onContactTapped;
  final ValueChanged<String> onLandmarkTapped;
  final VoidCallback? onEmptyMapTapped;
  final ValueChanged<({double latitude, double longitude})>? onMapLongPress;
  final ValueChanged<MapViewportState>? onCameraChanged;
  final VoidCallback? onFallbackToOffline;
  final VoidCallback? onOpenExternalMap;
  final bool? isWebOverride;
  final TargetPlatform? platformOverride;
  final bool? googleApiKeyConfiguredOverride;
  final Future<bool> Function(String apiKey)? webScriptLoaderOverride;

  const NativePlatformTerritoryMap({
    super.key,
    required this.provider,
    required this.overlayModel,
    required this.initialLat,
    required this.initialLng,
    required this.initialZoom,
    this.initialBearing = 0.0,
    this.isDarkMode = false,
    this.controller,
    required this.onContactTapped,
    required this.onLandmarkTapped,
    this.onEmptyMapTapped,
    this.onMapLongPress,
    this.onCameraChanged,
    this.onFallbackToOffline,
    this.onOpenExternalMap,
    this.isWebOverride,
    this.platformOverride,
    this.googleApiKeyConfiguredOverride,
    this.webScriptLoaderOverride,
  });

  @override
  State<NativePlatformTerritoryMap> createState() =>
      _NativePlatformTerritoryMapState();
}

class _NativePlatformTerritoryMapState
    extends State<NativePlatformTerritoryMap> {
  apple.AppleMapController? _appleController;
  gmaps.GoogleMapController? _googleController;
  bool _webLoaderPending = false;
  bool _webScriptLoaded = false;
  String? _webLoadError;
  double _lastZoom = 14.0;

  bool get _isWeb => widget.isWebOverride ?? kIsWeb;
  TargetPlatform get _platform =>
      widget.platformOverride ?? defaultTargetPlatform;

  @override
  void initState() {
    super.initState();
    _lastZoom = widget.initialZoom.clamp(4.0, 20.0);
    _bindController();
    _preparePlatformAndIcons();
  }

  @override
  void didUpdateWidget(covariant NativePlatformTerritoryMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.detach();
      _bindController();
    }
    if (oldWidget.provider != widget.provider) {
      _appleController = null;
      _googleController?.dispose();
      _googleController = null;
      _webLoadError = null;
      _preparePlatformAndIcons();
    } else if (oldWidget.overlayModel != widget.overlayModel) {
      _warmPinCache();
    }
  }

  @override
  void dispose() {
    widget.controller?.detach();
    _googleController?.dispose();
    _googleController = null;
    _appleController = null;
    super.dispose();
  }

  void _bindController() {
    widget.controller?.attach(
      moveHandler: (lat, lng, {zoom, bearing}) async {
        final targetZoom = (zoom ?? _lastZoom).clamp(4.0, 20.0);
        final targetBearing = bearing ?? 0.0;
        _lastZoom = targetZoom;

        if (_appleController != null) {
          await _appleController!.animateCamera(
            apple.CameraUpdate.newCameraPosition(
              apple.CameraPosition(
                target: apple.LatLng(lat, lng),
                zoom: targetZoom,
                heading: targetBearing,
              ),
            ),
          );
        } else if (_googleController != null) {
          await _googleController!.animateCamera(
            gmaps.CameraUpdate.newCameraPosition(
              gmaps.CameraPosition(
                target: gmaps.LatLng(lat, lng),
                zoom: targetZoom,
                bearing: targetBearing,
              ),
            ),
          );
        }
      },
      zoomDeltaHandler: (delta) async {
        _lastZoom = (_lastZoom + delta).clamp(4.0, 20.0);
        if (_appleController != null) {
          await _appleController!.animateCamera(
            apple.CameraUpdate.zoomBy(delta),
          );
        } else if (_googleController != null) {
          await _googleController!.animateCamera(
            gmaps.CameraUpdate.zoomBy(delta),
          );
        }
      },
    );
  }

  void _preparePlatformAndIcons() {
    _warmPinCache();
    if (widget.provider == NativeMapProviderKind.googleMaps && _isWeb) {
      _ensureWebScriptLoaded();
    }
  }

  void _warmPinCache() {
    _NativePinBitmapCache.warmUp(widget.overlayModel).then((added) {
      if (added && mounted) {
        setState(() {});
      }
    });
  }

  Future<void> _ensureWebScriptLoaded() async {
    final keyOk =
        widget.googleApiKeyConfiguredOverride ??
        GoogleMapsConfig.isApiKeyConfiguredFor();
    if (!keyOk) return;

    final loader =
        widget.webScriptLoaderOverride ?? GoogleMapsWebLoader.ensureLoaded;
    if (widget.webScriptLoaderOverride == null &&
        GoogleMapsWebLoader.isReady()) {
      setState(() {
        _webScriptLoaded = true;
        _webLoaderPending = false;
        _webLoadError = null;
      });
      return;
    }

    setState(() {
      _webLoaderPending = true;
      _webLoadError = null;
    });
    final ok = await loader(GoogleMapsConfig.apiKey);
    if (!mounted) return;
    setState(() {
      _webLoaderPending = false;
      _webScriptLoaded = ok;
      if (!ok) {
        _webLoadError = 'Não foi possível carregar o Google Maps online (dispositivo offline ou bloqueio de rede).';
      }
    });
  }

  apple.BitmapDescriptor _appleDescriptorFor({
    required Color color,
    required double hue,
    required bool isSelected,
    required bool isHighlighted,
    required bool isLandmark,
  }) {
    final cached = _NativePinBitmapCache.getCachedPng(
      color: color,
      isSelected: isSelected,
      isHighlighted: isHighlighted,
      isLandmark: isLandmark,
    );
    if (cached != null) {
      return apple.BitmapDescriptor.fromBytes(cached);
    }
    return isLandmark
        ? apple.BitmapDescriptor.defaultAnnotationWithHue(hue)
        : apple.BitmapDescriptor.markerAnnotationWithHue(hue);
  }

  gmaps.BitmapDescriptor _googleDescriptorFor({
    required Color color,
    required double hue,
    required bool isSelected,
    required bool isHighlighted,
    required bool isLandmark,
  }) {
    final cached = _NativePinBitmapCache.getCachedPng(
      color: color,
      isSelected: isSelected,
      isHighlighted: isHighlighted,
      isLandmark: isLandmark,
    );
    if (cached != null) {
      return gmaps.BitmapDescriptor.bytes(
        cached,
        width: isSelected || isHighlighted ? 32 : 28,
        height: isSelected || isHighlighted ? 32 : 28,
      );
    }
    return gmaps.BitmapDescriptor.defaultMarkerWithHue(hue);
  }

  Set<apple.Annotation> _buildAppleAnnotations() {
    final out = <apple.Annotation>{};
    for (var i = 0; i < widget.overlayModel.contactPins.length; i++) {
      final pin = widget.overlayModel.contactPins[i];
      out.add(
        apple.Annotation(
          annotationId: apple.AnnotationId('person_${pin.id}'),
          position: apple.LatLng(pin.latitude, pin.longitude),
          icon: _appleDescriptorFor(
            color: pin.color,
            hue: pin.hueDegrees,
            isSelected: pin.isSelected,
            isHighlighted: pin.isHighlighted,
            isLandmark: false,
          ),
          zIndex: pin.isHighlighted
              ? 30
              : (pin.isSelected ? 20 : (pin.isForgottenZone ? 10 : 1)),
          infoWindow: apple.InfoWindow(
            title: pin.title,
            snippet: pin.subtitle,
            onTap: () => widget.onContactTapped(pin.id),
          ),
          onTap: () => widget.onContactTapped(pin.id),
        ),
      );
    }
    for (final lm in widget.overlayModel.landmarkPins) {
      out.add(
        apple.Annotation(
          annotationId: apple.AnnotationId('landmark_${lm.id}'),
          position: apple.LatLng(lm.latitude, lm.longitude),
          icon: _appleDescriptorFor(
            color: lm.color,
            hue: lm.hueDegrees,
            isSelected: lm.isSelected,
            isHighlighted: false,
            isLandmark: true,
          ),
          zIndex: lm.isSelected ? 25 : 5,
          infoWindow: apple.InfoWindow(
            title: lm.name,
            snippet: lm.categoryLabel,
            onTap: () => widget.onLandmarkTapped(lm.id),
          ),
          onTap: () => widget.onLandmarkTapped(lm.id),
        ),
      );
    }
    return out;
  }

  Set<apple.Circle> _buildAppleCircles() {
    return {
      for (final halo in widget.overlayModel.forgottenHalos)
        apple.Circle(
          circleId: apple.CircleId(halo.id),
          center: apple.LatLng(halo.latitude, halo.longitude),
          radius: halo.radiusMeters,
          fillColor: halo.fillColor,
          strokeColor: halo.strokeColor,
          strokeWidth: halo.strokeWidth,
        ),
    };
  }

  Set<apple.Polygon> _buildApplePolygons() {
    return {
      for (final sec in widget.overlayModel.sectorPolygons)
        apple.Polygon(
          polygonId: apple.PolygonId('sector_${sec.id}'),
          points: [
            for (final pt in sec.ring) apple.LatLng(pt.latitude, pt.longitude),
          ],
          fillColor: sec.fillColor,
          strokeColor: sec.strokeColor,
          strokeWidth: 2,
          zIndex: 1,
        ),
    };
  }

  Set<apple.Polyline> _buildApplePolylines() {
    return {
      for (final line in widget.overlayModel.routePolylines)
        apple.Polyline(
          polylineId: apple.PolylineId(line.id),
          points: [
            for (final pt in line.points)
              apple.LatLng(pt.latitude, pt.longitude),
          ],
          color: line.color,
          width: line.width,
          zIndex: 8,
        ),
    };
  }

  Set<gmaps.Marker> _buildGoogleMarkers() {
    final out = <gmaps.Marker>{};
    for (final pin in widget.overlayModel.contactPins) {
      out.add(
        gmaps.Marker(
          markerId: gmaps.MarkerId('person_${pin.id}'),
          position: gmaps.LatLng(pin.latitude, pin.longitude),
          anchor: const Offset(0.5, 0.5),
          icon: _googleDescriptorFor(
            color: pin.color,
            hue: pin.hueDegrees,
            isSelected: pin.isSelected,
            isHighlighted: pin.isHighlighted,
            isLandmark: false,
          ),
          zIndexInt: pin.isHighlighted
              ? 30
              : (pin.isSelected ? 20 : (pin.isForgottenZone ? 10 : 1)),
          infoWindow: gmaps.InfoWindow(
            title: pin.title,
            snippet: pin.subtitle,
            onTap: () => widget.onContactTapped(pin.id),
          ),
          onTap: () => widget.onContactTapped(pin.id),
        ),
      );
    }
    for (final lm in widget.overlayModel.landmarkPins) {
      out.add(
        gmaps.Marker(
          markerId: gmaps.MarkerId('landmark_${lm.id}'),
          position: gmaps.LatLng(lm.latitude, lm.longitude),
          anchor: const Offset(0.5, 0.5),
          icon: _googleDescriptorFor(
            color: lm.color,
            hue: lm.hueDegrees,
            isSelected: lm.isSelected,
            isHighlighted: false,
            isLandmark: true,
          ),
          zIndexInt: lm.isSelected ? 25 : 5,
          infoWindow: gmaps.InfoWindow(
            title: lm.name,
            snippet: lm.categoryLabel,
            onTap: () => widget.onLandmarkTapped(lm.id),
          ),
          onTap: () => widget.onLandmarkTapped(lm.id),
        ),
      );
    }
    return out;
  }

  Set<gmaps.Circle> _buildGoogleCircles() {
    return {
      for (final halo in widget.overlayModel.forgottenHalos)
        gmaps.Circle(
          circleId: gmaps.CircleId(halo.id),
          center: gmaps.LatLng(halo.latitude, halo.longitude),
          radius: halo.radiusMeters,
          fillColor: halo.fillColor,
          strokeColor: halo.strokeColor,
          strokeWidth: halo.strokeWidth,
        ),
    };
  }

  Set<gmaps.Polygon> _buildGooglePolygons() {
    return {
      for (final sec in widget.overlayModel.sectorPolygons)
        gmaps.Polygon(
          polygonId: gmaps.PolygonId('sector_${sec.id}'),
          points: [
            for (final pt in sec.ring) gmaps.LatLng(pt.latitude, pt.longitude),
          ],
          fillColor: sec.fillColor,
          strokeColor: sec.strokeColor,
          strokeWidth: 2,
          zIndex: 1,
        ),
    };
  }

  Set<gmaps.Polyline> _buildGooglePolylines() {
    return {
      for (final line in widget.overlayModel.routePolylines)
        gmaps.Polyline(
          polylineId: gmaps.PolylineId(line.id),
          points: [
            for (final pt in line.points)
              gmaps.LatLng(pt.latitude, pt.longitude),
          ],
          color: line.color,
          width: line.width,
          zIndex: 8,
        ),
    };
  }

  Widget _buildUnavailableCard({
    required String title,
    required String message,
    bool showRetryWeb = false,
  }) {
    final overlayCount =
        widget.overlayModel.contactPins.length +
        widget.overlayModel.landmarkPins.length;
    return Container(
      key: const ValueKey('native_map_unavailable_panel'),
      color: widget.isDarkMode
          ? const Color(0xFF0F172A)
          : const Color(0xFFF1F5F9),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Card(
          elevation: 2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.map_outlined,
                      color: AppTheme.primaryBlue,
                      size: 26,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(message, style: const TextStyle(fontSize: 13.5)),
                const SizedBox(height: 8),
                Text(
                  '$overlayCount marcações locais e ${widget.overlayModel.sectorPolygons.length} setores permanecem íntegros no aparelho.',
                  style: TextStyle(
                    fontSize: 12,
                    color: widget.isDarkMode
                        ? Colors.white70
                        : AppTheme.textMuted,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (widget.onFallbackToOffline != null)
                      FilledButton.icon(
                        key: const ValueKey('btn_native_map_fallback_offline'),
                        onPressed: widget.onFallbackToOffline,
                        icon: const Icon(Icons.offline_pin_outlined, size: 18),
                        label: const Text('Usar Mapa Offline com Marcações'),
                      ),
                    if (showRetryWeb)
                      OutlinedButton.icon(
                        onPressed: _ensureWebScriptLoaded,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('Tentar Novamente'),
                      ),
                    if (widget.onOpenExternalMap != null)
                      OutlinedButton.icon(
                        onPressed: widget.onOpenExternalMap,
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: const Text('Abrir App Externo'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.provider == NativeMapProviderKind.appleMaps) {
      if (!GoogleMapsConfig.isAppleMapsSupported(
        isWebOverride: _isWeb,
        targetPlatformOverride: _platform,
      )) {
        return _buildUnavailableCard(
          title: 'Apple Maps disponível no iOS / iPadOS',
          message: 'O motor Apple Maps (MapKit) executa apenas em iPhone e iPad. Você pode voltar com 1 toque para o mapa offline mantendo todas as marcações.',
        );
      }

      return apple.AppleMap(
        key: ValueKey('apple_map_native_${widget.isDarkMode}'),
        initialCameraPosition: apple.CameraPosition(
          target: apple.LatLng(widget.initialLat, widget.initialLng),
          zoom: widget.initialZoom.clamp(4.0, 20.0),
          heading: widget.initialBearing,
        ),
        mapType: apple.MapType.standard,
        compassEnabled: true,
        myLocationEnabled: widget.overlayModel.userGpsLocation != null,
        myLocationButtonEnabled: false,
        annotations: _buildAppleAnnotations(),
        circles: _buildAppleCircles(),
        polygons: _buildApplePolygons(),
        polylines: _buildApplePolylines(),
        onMapCreated: (ctrl) {
          _appleController = ctrl;
        },
        onTap: (_) => widget.onEmptyMapTapped?.call(),
        onLongPress: (pos) => widget.onMapLongPress?.call((
          latitude: pos.latitude,
          longitude: pos.longitude,
        )),
        onCameraMove: (pos) {
          _lastZoom = pos.zoom;
          widget.onCameraChanged?.call(
            MapViewportState(
              latitude: pos.target.latitude,
              longitude: pos.target.longitude,
              zoom: pos.zoom,
              bearingDegrees: pos.heading,
              tiltDegrees: pos.pitch,
            ),
          );
        },
      );
    }

    if (widget.provider == NativeMapProviderKind.googleMaps) {
      if (!GoogleMapsConfig.isGoogleMapsSupportedOnPlatform(
        isWebOverride: _isWeb,
        targetPlatformOverride: _platform,
      )) {
        return _buildUnavailableCard(
          title: 'Google Maps integrado indisponível neste Desktop',
          message: 'A visualização nativa do Google Maps suporta iOS, Android e Web PWA. Neste computador, o motor offline local exibe todas as marcações e rotas.',
        );
      }

      final keyOk =
          widget.googleApiKeyConfiguredOverride ??
          GoogleMapsConfig.isApiKeyConfiguredFor();
      if (!keyOk) {
        return _buildUnavailableCard(
          title: 'Google Maps aguarda configuração da chave',
          message: 'Este build local foi compilado sem GOOGLE_MAPS_API_KEY. Use as compilações oficiais do CI/TestFlight ou volte para o mapa offline.',
        );
      }

      if (_isWeb && _webLoaderPending) {
        return Container(
          color: widget.isDarkMode
              ? const Color(0xFF0F172A)
              : const Color(0xFFF8FAFC),
          alignment: Alignment.center,
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 12),
              Text('Carregando Google Maps com marcações do território...'),
            ],
          ),
        );
      }

      if (_isWeb && (!_webScriptLoaded || _webLoadError != null)) {
        return _buildUnavailableCard(
          title: 'Google Maps indisponível offline',
          message: _webLoadError ?? 'Conecte-se à internet para carregar os mapas do Google no navegador ou use o modo offline com seus pacotes salvos.',
          showRetryWeb: true,
        );
      }

      return gmaps.GoogleMap(
        key: ValueKey('google_map_native_${widget.isDarkMode}'),
        initialCameraPosition: gmaps.CameraPosition(
          target: gmaps.LatLng(widget.initialLat, widget.initialLng),
          zoom: widget.initialZoom.clamp(4.0, 20.0),
          bearing: widget.initialBearing,
        ),
        mapType: gmaps.MapType.normal,
        compassEnabled: true,
        myLocationEnabled: widget.overlayModel.userGpsLocation != null,
        myLocationButtonEnabled: false,
        zoomControlsEnabled: false,
        mapToolbarEnabled: false,
        colorScheme: widget.isDarkMode
            ? gmaps.MapColorScheme.dark
            : gmaps.MapColorScheme.light,
        markers: _buildGoogleMarkers(),
        circles: _buildGoogleCircles(),
        polygons: _buildGooglePolygons(),
        polylines: _buildGooglePolylines(),
        onMapCreated: (ctrl) {
          _googleController = ctrl;
        },
        onTap: (_) => widget.onEmptyMapTapped?.call(),
        onLongPress: (pos) => widget.onMapLongPress?.call((
          latitude: pos.latitude,
          longitude: pos.longitude,
        )),
        onCameraMove: (pos) {
          _lastZoom = pos.zoom;
          widget.onCameraChanged?.call(
            MapViewportState(
              latitude: pos.target.latitude,
              longitude: pos.target.longitude,
              zoom: pos.zoom,
              bearingDegrees: pos.bearing,
              tiltDegrees: pos.tilt,
            ),
          );
        },
      );
    }

    return const SizedBox.shrink();
  }
}
