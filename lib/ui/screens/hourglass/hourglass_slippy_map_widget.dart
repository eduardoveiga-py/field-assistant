import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_map_pdf_service.dart';
import '../../../hourglass/hourglass_map_projection.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../territory/geolocation_helper.dart';
import '../../../territory/tile_cache/tile_cache_service.dart';

enum HourglassMapInteractionMode {
  browse,
  drawPolygon,
  addAddress,
  addAnnotation,
}

class HourglassSlippyTerritoryLayer {
  final HourglassTerritory territory;
  final List<List<GeoPointLatLng>> polygons;
  final List<HourglassMapAnnotation> annotations;
  final List<HourglassTerritoryAddress> addresses;
  final Color fillColor;
  final Color strokeColor;
  final bool isSelected;

  const HourglassSlippyTerritoryLayer({
    required this.territory,
    required this.polygons,
    this.annotations = const [],
    this.addresses = const [],
    this.fillColor = const Color(0x380EA5E9),
    this.strokeColor = const Color(0xFF0284C7),
    this.isSelected = false,
  });
}

/// Visualizador e editor geográfico real com azulejos OSM / Satélite / Relevo / Offline (.mbtiles),
/// desenho interativo de polígonos GeoJSON, marcações e pinos de endereço.
class HourglassSlippyMapWidget extends StatefulWidget {
  final List<HourglassSlippyTerritoryLayer> layers;
  final List<HourglassBackdropPolygon> backdropPolygons;
  final bool showBackdropLabels;
  final double backdropFillOpacity;
  final HourglassMapInteractionMode mode;
  final List<GeoPointLatLng>? draftPolygonRing;
  final int? selectedVertexIndex;
  final int? editingTerritoryId;
  final int? editingPolygonIndex;
  final MapLayerStyle initialLayerStyle;
  final ValueChanged<MapLayerStyle>? onLayerStyleChanged;
  final int? selectedDistanceMeters;
  final ValueChanged<int?>? onDistanceMetersChanged;
  final ValueChanged<GeoPointLatLng>? onMapTapGeo;
  final void Function(int index, GeoPointLatLng nextPoint)? onDraftVertexMoved;
  final ValueChanged<int>? onDraftVertexTap;
  final void Function(int insertAfterIndex, GeoPointLatLng point)?
  onDraftMidpointTap;
  final ValueChanged<int>? onDraftVertexLongPress;
  final ValueChanged<HourglassTerritory>? onTerritoryTap;
  final ValueChanged<HourglassTerritoryAddress>? onAddressTap;
  final ValueChanged<HourglassMapAnnotation>? onAnnotationTap;
  final int fitRevision;

  const HourglassSlippyMapWidget({
    super.key,
    required this.layers,
    this.backdropPolygons = const [],
    this.showBackdropLabels = true,
    this.backdropFillOpacity = 0.16,
    this.mode = HourglassMapInteractionMode.browse,
    this.draftPolygonRing,
    this.selectedVertexIndex,
    this.editingTerritoryId,
    this.editingPolygonIndex,
    this.initialLayerStyle = MapLayerStyle.standard,
    this.onLayerStyleChanged,
    this.selectedDistanceMeters,
    this.onDistanceMetersChanged,
    this.onMapTapGeo,
    this.onDraftVertexMoved,
    this.onDraftVertexTap,
    this.onDraftMidpointTap,
    this.onDraftVertexLongPress,
    this.onTerritoryTap,
    this.onAddressTap,
    this.onAnnotationTap,
    this.fitRevision = 0,
  });

  @override
  State<HourglassSlippyMapWidget> createState() =>
      _HourglassSlippyMapWidgetState();
}

class _HourglassSlippyMapWidgetState extends State<HourglassSlippyMapWidget> {
  late MapLayerStyle _style;
  bool _preferStreetDetail = true;
  int? _distanceMeters;
  double _centerLat = GeolocationHelper.defaultLat;
  double _centerLng = GeolocationHelper.defaultLng;
  double _zoom = 16.5;
  double _lastGestureScale = 1.0;
  double _lastTrackpadScale = 1.0;
  bool _hasFittedInitial = false;
  Size _lastViewportSize = const Size(520, 360);
  int? _draggingVertexIndex;
  GeoPointLatLng? _draggingVertexGeo;

  @override
  void initState() {
    super.initState();
    _style = widget.initialLayerStyle;
    _distanceMeters = widget.selectedDistanceMeters;
    _computeInitialCenterFromLayers();
  }

  @override
  void didUpdateWidget(covariant HourglassSlippyMapWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedDistanceMeters != widget.selectedDistanceMeters) {
      _distanceMeters = widget.selectedDistanceMeters;
      if (_distanceMeters != null) {
        _zoom = HourglassMapProjection.zoomForScaleDistance(
          latitude: _centerLat,
          distanceMeters: _distanceMeters!,
        );
      } else {
        _fitToBounds(_lastViewportSize);
      }
    }
    if (oldWidget.fitRevision != widget.fitRevision) {
      _fitToBounds(_lastViewportSize);
      return;
    }
    final nextBounds = _combinedBounds();
    final centerInvalid =
        !_centerLat.isFinite ||
        !_centerLng.isFinite ||
        !_zoom.isFinite ||
        (_centerLat.abs() < 0.001 && _centerLng.abs() < 0.001);
    if (nextBounds != null && centerInvalid) {
      _centerLat = nextBounds.center.latitude;
      _centerLng = nextBounds.center.longitude;
      _zoom = _bestZoomFor(nextBounds, _lastViewportSize);
    } else if (oldWidget.layers.isEmpty && widget.layers.isNotEmpty) {
      if (nextBounds != null) {
        _centerLat = nextBounds.center.latitude;
        _centerLng = nextBounds.center.longitude;
        _zoom = _bestZoomFor(nextBounds, _lastViewportSize);
      }
    }
  }

  void _applyFocalZoom({
    required double zoomDelta,
    required Offset focalLocal,
    required Size viewport,
  }) {
    if (zoomDelta == 0 || !zoomDelta.isFinite) return;
    final nextZoom = (_zoom + zoomDelta).clamp(3.0, 20.0);
    if ((nextZoom - _zoom).abs() < 0.0005) return;

    final oldCenterPx = HourglassMapProjection.lon2pixelX(_centerLng, _zoom);
    final oldCenterPy = HourglassMapProjection.lat2pixelY(_centerLat, _zoom);
    final focalPxOld = oldCenterPx + (focalLocal.dx - viewport.width / 2);
    final focalPyOld = oldCenterPy + (focalLocal.dy - viewport.height / 2);
    final focalLon = HourglassMapProjection.pixelX2lon(focalPxOld, _zoom);
    final focalLat = HourglassMapProjection.pixelY2lat(focalPyOld, _zoom);

    final focalPxNew = HourglassMapProjection.lon2pixelX(focalLon, nextZoom);
    final focalPyNew = HourglassMapProjection.lat2pixelY(focalLat, nextZoom);
    final newCenterPx = focalPxNew - (focalLocal.dx - viewport.width / 2);
    final newCenterPy = focalPyNew - (focalLocal.dy - viewport.height / 2);

    setState(() {
      _zoom = nextZoom;
      _centerLng = HourglassMapProjection.pixelX2lon(newCenterPx, nextZoom);
      _centerLat = HourglassMapProjection.pixelY2lat(newCenterPy, nextZoom);
    });
  }

  HourglassGeoBounds? _combinedBounds() {
    final pts = <GeoPointLatLng>[];
    for (final l in widget.layers) {
      for (final ring in l.polygons) {
        pts.addAll(ring);
      }
      for (final ann in l.annotations) {
        pts.add(ann.point);
      }
      for (final a in l.addresses) {
        if (!a.hideOnMap &&
            a.latitude != null &&
            a.longitude != null &&
            (a.latitude != 0 || a.longitude != 0)) {
          pts.add(GeoPointLatLng(a.latitude!, a.longitude!));
        }
      }
    }
    if (widget.draftPolygonRing != null) {
      pts.addAll(widget.draftPolygonRing!);
    }
    if (pts.isEmpty) return null;
    var minLat = pts.first.latitude;
    var maxLat = pts.first.latitude;
    var minLon = pts.first.longitude;
    var maxLon = pts.first.longitude;
    for (final p in pts) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLon) minLon = p.longitude;
      if (p.longitude > maxLon) maxLon = p.longitude;
    }
    return HourglassGeoBounds(
      minLat: minLat,
      maxLat: maxLat,
      minLon: minLon,
      maxLon: maxLon,
    );
  }

  void _computeInitialCenterFromLayers() {
    final bounds = _combinedBounds();
    if (bounds != null) {
      _centerLat = bounds.center.latitude;
      _centerLng = bounds.center.longitude;
      _zoom = _bestZoomFor(bounds, _lastViewportSize);
    }
  }

  double _bestZoomFor(HourglassGeoBounds bounds, Size viewport) {
    if (_distanceMeters != null) {
      return HourglassMapProjection.zoomForScaleDistance(
        latitude: bounds.center.latitude,
        distanceMeters: _distanceMeters!,
      );
    }
    return HourglassMapProjection.chooseContinuousFitZoom(
      bounds: bounds,
      viewportWidth: viewport.width,
      viewportHeight: viewport.height,
      minZoom: 9.5,
      maxZoom: 18.2,
      singlePointZoom: 17.5,
      paddingFactor: 0.85,
    );
  }

  void _fitToBounds(Size viewport) {
    final bounds = _combinedBounds();
    if (bounds == null) {
      setState(() {
        _centerLat = GeolocationHelper.defaultLat;
        _centerLng = GeolocationHelper.defaultLng;
        _zoom = 15.0;
      });
      return;
    }
    setState(() {
      _centerLat = bounds.center.latitude;
      _centerLng = bounds.center.longitude;
      _zoom = _bestZoomFor(bounds, viewport);
    });
  }

  void _selectDistancePreset(int? meters) {
    setState(() {
      _distanceMeters = meters;
      if (meters != null) {
        _zoom = HourglassMapProjection.zoomForScaleDistance(
          latitude: _centerLat,
          distanceMeters: meters,
        );
      } else {
        final b = _combinedBounds();
        if (b != null) {
          _centerLat = b.center.latitude;
          _centerLng = b.center.longitude;
          _zoom = _bestZoomFor(b, _lastViewportSize);
        }
      }
    });
    widget.onDistanceMetersChanged?.call(meters);
  }

  void _changeZoom(double delta) {
    setState(() {
      _distanceMeters = null;
      _zoom = (_zoom + delta).clamp(8.0, 19.0);
    });
    widget.onDistanceMetersChanged?.call(null);
  }

  static bool _pointInRing(GeoPointLatLng pt, List<GeoPointLatLng> ring) {
    if (ring.length < 3) return false;
    var inside = false;
    for (int i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final xi = ring[i].longitude;
      final yi = ring[i].latitude;
      final xj = ring[j].longitude;
      final yj = ring[j].latitude;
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

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final vw = constraints.maxWidth > 20 ? constraints.maxWidth : 400.0;
        final vh = constraints.maxHeight > 20 ? constraints.maxHeight : 300.0;
        final curSize = Size(vw, vh);
        _lastViewportSize = curSize;
        if (!_hasFittedInitial) {
          _hasFittedInitial = true;
          final b = _combinedBounds();
          if (b != null) {
            _centerLat = b.center.latitude;
            _centerLng = b.center.longitude;
            _zoom = _bestZoomFor(b, curSize);
          }
        }

        final cPx = HourglassMapProjection.lon2pixelX(_centerLng, _zoom);
        final cPy = HourglassMapProjection.lat2pixelY(_centerLat, _zoom);
        final originPx = cPx - vw / 2.0;
        final originPy = cPy - vh / 2.0;

        final tileZoom = HourglassMapProjection.chooseDetailTileZoom(
          effectiveZoom: _zoom,
          originPx: originPx,
          originPy: originPy,
          viewportWidth: vw,
          viewportHeight: vh,
          preferStreetDetail: _preferStreetDetail,
          minTileZoom: 8,
          maxTileZoom: 18,
          maxTileCount: 56,
        );
        final tileScale = math.pow(2.0, _zoom - tileZoom).toDouble();
        final tileDrawSize = HourglassMapProjection.tileSize * tileScale;

        final maxTileIdx = (1 << tileZoom) - 1;
        final minTx = (originPx / tileDrawSize).floor().clamp(0, maxTileIdx);
        final maxTx = ((originPx + vw) / tileDrawSize).floor().clamp(
          0,
          maxTileIdx,
        );
        final minTy = (originPy / tileDrawSize).floor().clamp(0, maxTileIdx);
        final maxTy = ((originPy + vh) / tileDrawSize).floor().clamp(
          0,
          maxTileIdx,
        );

        Offset toScreen(GeoPointLatLng pt) {
          final wx = HourglassMapProjection.lon2pixelX(pt.longitude, _zoom);
          final wy = HourglassMapProjection.lat2pixelY(pt.latitude, _zoom);
          return Offset(wx - originPx, wy - originPy);
        }

        GeoPointLatLng toGeo(Offset localPos) {
          final wx = originPx + localPos.dx;
          final wy = originPy + localPos.dy;
          return GeoPointLatLng(
            HourglassMapProjection.pixelY2lat(wy, _zoom),
            HourglassMapProjection.pixelX2lon(wx, _zoom),
          );
        }

        final scaleBar = HourglassMapProjection.chooseScaleBar(
          latitude: _centerLat,
          zoom: _zoom,
        );

        final singleLayerPins = widget.layers.length == 1
            ? HourglassMapProjection.layoutAddressPins(
                allSortedAddresses: widget.layers.first.addresses,
                project: (lat, lon) {
                  final o = toScreen(GeoPointLatLng(lat, lon));
                  return (x: o.dx, y: o.dy);
                },
                minSpacing: 19.0,
                maxX: vw,
                maxY: vh,
                edgeMargin: 12.0,
              )
            : const <
                ({
                  HourglassTerritoryAddress address,
                  int displayNumber,
                  double x,
                  double y,
                  double pinX,
                  double pinY,
                  bool isDisplaced,
                })
              >[];

        final draftPts = widget.draftPolygonRing ?? const <GeoPointLatLng>[];

        return ClipRect(
          child: Listener(
            onPointerPanZoomStart: (_) => _lastTrackpadScale = 1.0,
            onPointerPanZoomUpdate: (event) {
              if (!mounted) return;
              if (event.scale != 1.0 && _lastTrackpadScale > 0) {
                final ratio = event.scale / _lastTrackpadScale;
                _lastTrackpadScale = event.scale;
                if (ratio > 0 && ratio.isFinite) {
                  final deltaZ = math.log(ratio) / math.ln2;
                  _applyFocalZoom(
                    zoomDelta: deltaZ.clamp(-0.6, 0.6),
                    focalLocal: event.localPosition,
                    viewport: Size(vw, vh),
                  );
                }
              }
              if (event.panDelta != Offset.zero) {
                final nextCenterPx =
                    HourglassMapProjection.lon2pixelX(_centerLng, _zoom) -
                    event.panDelta.dx;
                final nextCenterPy =
                    HourglassMapProjection.lat2pixelY(_centerLat, _zoom) -
                    event.panDelta.dy;
                setState(() {
                  _centerLng = HourglassMapProjection.pixelX2lon(
                    nextCenterPx,
                    _zoom,
                  );
                  _centerLat = HourglassMapProjection.pixelY2lat(
                    nextCenterPy,
                    _zoom,
                  );
                });
              }
            },
            onPointerSignal: (signal) {
              if (signal is PointerScrollEvent) {
                GestureBinding.instance.pointerSignalResolver.register(signal, (
                  resolved,
                ) {
                  if (!mounted || resolved is! PointerScrollEvent) return;
                  final dy = resolved.scrollDelta.dy;
                  if (dy.abs() > 0.5) {
                    _applyFocalZoom(
                      zoomDelta: (-dy / 220.0).clamp(-0.65, 0.65),
                      focalLocal: resolved.localPosition,
                      viewport: Size(vw, vh),
                    );
                  }
                });
              } else if (signal is PointerScaleEvent) {
                GestureBinding.instance.pointerSignalResolver.register(signal, (
                  resolved,
                ) {
                  if (!mounted || resolved is! PointerScaleEvent) return;
                  if (resolved.scale > 0 && resolved.scale.isFinite) {
                    final deltaZ = math.log(resolved.scale) / math.ln2;
                    _applyFocalZoom(
                      zoomDelta: deltaZ.clamp(-0.65, 0.65),
                      focalLocal: resolved.localPosition,
                      viewport: Size(vw, vh),
                    );
                  }
                });
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: (_) => _lastGestureScale = 1.0,
              onScaleUpdate: (details) {
                final panDelta = details.focalPointDelta;
                if (details.pointerCount >= 2 &&
                    details.scale > 0 &&
                    _lastGestureScale > 0) {
                  final ratio = details.scale / _lastGestureScale;
                  _lastGestureScale = details.scale;
                  final zoomDelta = (math.log(ratio) / math.ln2).clamp(
                    -0.6,
                    0.6,
                  );
                  final box = context.findRenderObject() as RenderBox?;
                  final localFocal = box != null
                      ? box.globalToLocal(details.focalPoint)
                      : Offset(vw / 2, vh / 2);
                  if (panDelta != Offset.zero) {
                    final nextCenterPx =
                        HourglassMapProjection.lon2pixelX(_centerLng, _zoom) -
                        panDelta.dx;
                    final nextCenterPy =
                        HourglassMapProjection.lat2pixelY(_centerLat, _zoom) -
                        panDelta.dy;
                    _centerLng = HourglassMapProjection.pixelX2lon(
                      nextCenterPx,
                      _zoom,
                    );
                    _centerLat = HourglassMapProjection.pixelY2lat(
                      nextCenterPy,
                      _zoom,
                    );
                  }
                  if (zoomDelta.abs() > 0.0005) {
                    _applyFocalZoom(
                      zoomDelta: zoomDelta,
                      focalLocal: localFocal,
                      viewport: Size(vw, vh),
                    );
                  } else if (panDelta != Offset.zero) {
                    setState(() {});
                  }
                  return;
                }
                if (panDelta == Offset.zero) return;
                final nextCenterPx =
                    HourglassMapProjection.lon2pixelX(_centerLng, _zoom) -
                    panDelta.dx;
                final nextCenterPy =
                    HourglassMapProjection.lat2pixelY(_centerLat, _zoom) -
                    panDelta.dy;
                setState(() {
                  _centerLng = HourglassMapProjection.pixelX2lon(
                    nextCenterPx,
                    _zoom,
                  );
                  _centerLat = HourglassMapProjection.pixelY2lat(
                    nextCenterPy,
                    _zoom,
                  );
                });
              },
              onTapUp: (details) {
                final geo = toGeo(details.localPosition);
                if (widget.mode != HourglassMapInteractionMode.browse) {
                  widget.onMapTapGeo?.call(geo);
                  return;
                }
                for (final l in widget.layers.reversed) {
                  for (final ring in l.polygons) {
                    if (_pointInRing(geo, ring)) {
                      widget.onTerritoryTap?.call(l.territory);
                      return;
                    }
                  }
                }
                widget.onMapTapGeo?.call(geo);
              },
              child: Container(
                width: vw,
                height: vh,
                color: isDark
                    ? const Color(0xFF0F172A)
                    : const Color(0xFFE2E8F0),
                child: Stack(
                  children: [
                    // 1. Azulejos reais do mapa isolados em RepaintBoundary para não repintar
                    //    durante arraste de vértices / edição de polígonos (60 FPS no iPad/Web).
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: Stack(
                          children: [
                            for (var tx = minTx; tx <= maxTx; tx++)
                              for (var ty = minTy; ty <= maxTy; ty++)
                                Positioned(
                                  key: ValueKey('hg_pos_${tileZoom}_${tx}_$ty'),
                                  left: tx * tileDrawSize - originPx,
                                  top: ty * tileDrawSize - originPy,
                                  child: CachedTileWidget(
                                    key: ValueKey(
                                      'hg_tile_${_style.id}_${_preferStreetDetail ? 1 : 0}_${tileZoom}_${tx}_$ty',
                                    ),
                                    z: tileZoom,
                                    x: tx,
                                    y: ty,
                                    size: tileDrawSize,
                                    isDark: isDark,
                                    layerStyle: _style,
                                    preferOnlineStreetDetail:
                                        _preferStreetDetail,
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ),

                    // 2. Polígonos vetoriais GeoJSON & rascunho em edição & hastes de pinos
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: IgnorePointer(
                          child: CustomPaint(
                            key: ValueKey(
                              'hg_poly_${widget.layers.length}_${widget.layers.fold<int>(0, (s, l) => s + l.polygons.fold<int>(0, (ps, r) => ps + r.length))}_${widget.backdropPolygons.length}_${widget.backdropFillOpacity.toStringAsFixed(2)}_${draftPts.length}_${widget.editingTerritoryId ?? -1}_${widget.editingPolygonIndex ?? -1}',
                            ),
                            painter: _SlippyPolygonPainter(
                              layers: widget.layers,
                              backdropPolygons: widget.backdropPolygons,
                              backdropFillOpacity: widget.backdropFillOpacity,
                              draftRing:
                                  (_draggingVertexIndex != null &&
                                      _draggingVertexGeo != null &&
                                      _draggingVertexIndex! < draftPts.length)
                                  ? [
                                      for (
                                        var di = 0;
                                        di < draftPts.length;
                                        di++
                                      )
                                        di == _draggingVertexIndex
                                            ? _draggingVertexGeo!
                                            : draftPts[di],
                                    ]
                                  : draftPts,
                              editingTerritoryId: widget.editingTerritoryId,
                              editingPolygonIndex: widget.editingPolygonIndex,
                              project: toScreen,
                              displacedPins: [
                                for (final p in singleLayerPins)
                                  if (p.isDisplaced)
                                    (
                                      exact: Offset(p.x, p.y),
                                      pin: Offset(p.pinX, p.pinY),
                                    ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                    // 2B. Nomes sutis dos bairros (camada de fundo, abaixo dos cartões)
                    if (widget.showBackdropLabels &&
                        widget.backdropPolygons.isNotEmpty)
                      for (final bg in widget.backdropPolygons)
                        () {
                          final c = bg.centroid;
                          if (c == null) return const SizedBox.shrink();
                          final sp = toScreen(c);
                          if (sp.dx < -60 ||
                              sp.dy < -30 ||
                              sp.dx > vw + 60 ||
                              sp.dy > vh + 30) {
                            return const SizedBox.shrink();
                          }
                          final col = Color(bg.colorValue);
                          return Positioned(
                            left: sp.dx - 55,
                            top: sp.dy - 9,
                            child: IgnorePointer(
                              child: SizedBox(
                                width: 110,
                                child: Text(
                                  bg.name.toUpperCase(),
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    letterSpacing: 0.7,
                                    fontWeight: FontWeight.w800,
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.78)
                                        : col.withValues(alpha: 0.92),
                                    shadows: [
                                      Shadow(
                                        color: isDark
                                            ? Colors.black.withValues(
                                                alpha: 0.85,
                                              )
                                            : Colors.white.withValues(
                                                alpha: 0.95,
                                              ),
                                        blurRadius: 3,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        }(),

                    // 3. Rótulos no centro de cada território no Mapa Geral (ou polígono multi)
                    if (widget.layers.length > 1)
                      for (final l in widget.layers)
                        () {
                          final center = l.territory.centroidPoint(
                            linkedAddresses: l.addresses,
                          );
                          if (center == null) return const SizedBox.shrink();
                          final sp = toScreen(center);
                          if (sp.dx < -40 ||
                              sp.dy < -40 ||
                              sp.dx > vw + 40 ||
                              sp.dy > vh + 40) {
                            return const SizedBox.shrink();
                          }
                          return Positioned(
                            left: sp.dx - 24,
                            top: sp.dy - 11,
                            child: GestureDetector(
                              onTap: () =>
                                  widget.onTerritoryTap?.call(l.territory),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: l.isSelected
                                      ? AppTheme.primaryBlue
                                      : Colors.black.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: l.strokeColor,
                                    width: l.isSelected ? 1.8 : 1.0,
                                  ),
                                ),
                                child: Text(
                                  l.territory.number,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }(),

                    // 4. Anotações GeoJSON / Pontos de Referência com ícones e cores por categoria
                    for (final l in widget.layers)
                      for (final ann in l.annotations)
                        () {
                          final sp = toScreen(ann.point);
                          if (sp.dx < -30 ||
                              sp.dy < -30 ||
                              sp.dx > vw + 30 ||
                              sp.dy > vh + 30) {
                            return const SizedBox.shrink();
                          }
                          final cat = ann.category;
                          final catColor = Color(cat.argbColor);
                          final catIcon = switch (cat) {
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
                          };
                          return Positioned(
                            left: sp.dx - 16,
                            top: sp.dy - 12,
                            child: GestureDetector(
                              onTap: () => widget.onAnnotationTap?.call(ann),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: catColor,
                                  borderRadius: BorderRadius.circular(7),
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 1.5,
                                  ),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Colors.black38,
                                      blurRadius: 3,
                                    ),
                                  ],
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      catIcon,
                                      size: 12,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      ann.label.isNotEmpty
                                          ? ann.label
                                          : cat.label,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }(),

                    // 5. Pinos numerados de endereço / Não Bater (DNC)
                    if (widget.layers.length == 1)
                      for (final pin in singleLayerPins)
                        Positioned(
                          left: pin.pinX - 11,
                          top: pin.pinY - 11,
                          child: Tooltip(
                            message:
                                '#${pin.displayNumber} ${pin.address.displayTitle}${pin.address.dnc ? ' (NÃO BATER)' : ''}',
                            child: GestureDetector(
                              onTap: () =>
                                  widget.onAddressTap?.call(pin.address),
                              child: Container(
                                width: 22,
                                height: 22,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: pin.address.dnc
                                      ? const Color(0xFFDC2626)
                                      : const Color(0xFF16A34A),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 1.8,
                                  ),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Colors.black38,
                                      blurRadius: 3,
                                    ),
                                  ],
                                ),
                                child: Text(
                                  '${pin.displayNumber}',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: pin.displayNumber >= 100
                                        ? 7.5
                                        : 9,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                    else
                      for (final l in widget.layers)
                        for (var i = 0; i < l.addresses.length; i++)
                          () {
                            final addr = l.addresses[i];
                            if (addr.hideOnMap || !addr.hasValidCoordinates) {
                              return const SizedBox.shrink();
                            }
                            final sp = toScreen(
                              GeoPointLatLng(addr.latitude!, addr.longitude!),
                            );
                            if (sp.dx < -20 ||
                                sp.dy < -20 ||
                                sp.dx > vw + 20 ||
                                sp.dy > vh + 20) {
                              return const SizedBox.shrink();
                            }
                            return Positioned(
                              left: sp.dx - 11,
                              top: sp.dy - 11,
                              child: Tooltip(
                                message:
                                    '${addr.displayTitle}${addr.dnc ? ' (NÃO BATER)' : ''}',
                                child: GestureDetector(
                                  onTap: () => widget.onAddressTap?.call(addr),
                                  child: Container(
                                    width: 22,
                                    height: 22,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: addr.dnc
                                          ? const Color(0xFFDC2626)
                                          : const Color(0xFF16A34A),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 1.8,
                                      ),
                                      boxShadow: const [
                                        BoxShadow(
                                          color: Colors.black38,
                                          blurRadius: 3,
                                        ),
                                      ],
                                    ),
                                    child: Text(
                                      l.addresses.length <= 35
                                          ? '${i + 1}'
                                          : '',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }(),

                    // 6. Pontos médios (+) apenas em segmentos >= 34px e fora do arraste ativo
                    //    (evita centenas de widgets pesados em polígonos grandes como Bairros.kmz!)
                    if (widget.mode ==
                            HourglassMapInteractionMode.drawPolygon &&
                        _draggingVertexIndex == null &&
                        draftPts.length >= 2 &&
                        widget.onDraftMidpointTap != null)
                      for (
                        var i = 0;
                        i <
                            (draftPts.length >= 3
                                ? draftPts.length
                                : draftPts.length - 1);
                        i++
                      )
                        () {
                          final a = draftPts[i];
                          final b = draftPts[(i + 1) % draftPts.length];
                          final spA = toScreen(a);
                          final spB = toScreen(b);
                          if ((spA - spB).distance < 34.0) {
                            return const SizedBox.shrink();
                          }
                          final mid = GeoPointLatLng(
                            (a.latitude + b.latitude) / 2.0,
                            (a.longitude + b.longitude) / 2.0,
                          );
                          final sp = Offset(
                            (spA.dx + spB.dx) / 2.0,
                            (spA.dy + spB.dy) / 2.0,
                          );
                          if (sp.dx < -20 ||
                              sp.dy < -20 ||
                              sp.dx > vw + 20 ||
                              sp.dy > vh + 20) {
                            return const SizedBox.shrink();
                          }
                          return Positioned(
                            left: sp.dx - 10,
                            top: sp.dy - 10,
                            child: GestureDetector(
                              onTap: () =>
                                  widget.onDraftMidpointTap?.call(i, mid),
                              child: Container(
                                width: 20,
                                height: 20,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.92),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: const Color(0xFFD97706),
                                    width: 1.5,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.add,
                                  size: 13,
                                  color: Color(0xFFD97706),
                                ),
                              ),
                            ),
                          );
                        }(),
                    if (widget.mode == HourglassMapInteractionMode.drawPolygon)
                      for (var i = 0; i < draftPts.length; i++)
                        () {
                          final isDraggingThis = _draggingVertexIndex == i;
                          final activePt =
                              (isDraggingThis && _draggingVertexGeo != null)
                              ? _draggingVertexGeo!
                              : draftPts[i];
                          final sp = toScreen(activePt);
                          if (sp.dx < -24 ||
                              sp.dy < -24 ||
                              sp.dx > vw + 24 ||
                              sp.dy > vh + 24) {
                            return const SizedBox.shrink();
                          }
                          final selected = widget.selectedVertexIndex == i;
                          return Positioned(
                            left: sp.dx - 14,
                            top: sp.dy - 14,
                            child: GestureDetector(
                              onTap: () => widget.onDraftVertexTap?.call(i),
                              onLongPress: () =>
                                  widget.onDraftVertexLongPress?.call(i),
                              onPanStart: (_) {
                                setState(() {
                                  _draggingVertexIndex = i;
                                  _draggingVertexGeo = draftPts[i];
                                });
                              },
                              onPanUpdate: (details) {
                                final curPt = _draggingVertexGeo ?? draftPts[i];
                                final curScreen = toScreen(curPt);
                                final movedGeo = toGeo(
                                  curScreen + details.delta,
                                );
                                setState(() => _draggingVertexGeo = movedGeo);
                              },
                              onPanEnd: (_) {
                                final finalGeo = _draggingVertexGeo;
                                setState(() {
                                  _draggingVertexIndex = null;
                                  _draggingVertexGeo = null;
                                });
                                if (finalGeo != null) {
                                  widget.onDraftVertexMoved?.call(i, finalGeo);
                                }
                              },
                              onPanCancel: () {
                                setState(() {
                                  _draggingVertexIndex = null;
                                  _draggingVertexGeo = null;
                                });
                              },
                              child: Container(
                                width: isDraggingThis ? 32 : 24,
                                height: isDraggingThis ? 32 : 24,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: selected || isDraggingThis
                                      ? const Color(0xFFDC2626)
                                      : const Color(0xFF0284C7),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 2.2,
                                  ),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Colors.black45,
                                      blurRadius: 4,
                                    ),
                                  ],
                                ),
                                child: Text(
                                  '${i + 1}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }(),

                    // 7. Controles superiores: Camada (OSM/Satélite/Topo/Noturno) + Zoom + Centralizar
                    Positioned(
                      top: 10,
                      right: 10,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Material(
                            elevation: 3,
                            borderRadius: BorderRadius.circular(10),
                            color: isDark
                                ? const Color(0xFF1E293B)
                                      .withValues(alpha: 0.94)
                                : Colors.white.withValues(alpha: 0.95),
                            child: PopupMenuButton<MapLayerStyle>(
                              tooltip: 'Trocar camada do mapa',
                              initialValue: _style,
                              onSelected: (next) {
                                setState(() => _style = next);
                                widget.onLayerStyleChanged?.call(next);
                              },
                              itemBuilder: (_) => [
                                for (final st in MapLayerStyle.values)
                                  PopupMenuItem(
                                    value: st,
                                    child: Row(
                                      children: [
                                        Icon(st.icon, size: 18),
                                        const SizedBox(width: 8),
                                        Expanded(child: Text(st.label)),
                                        if (_style == st)
                                          const Icon(Icons.check, size: 16),
                                      ],
                                    ),
                                  ),
                              ],
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 7,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(_style.icon, size: 17),
                                    const SizedBox(width: 6),
                                    Text(
                                      _style.label.split(' ').first,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Material(
                            elevation: 3,
                            borderRadius: BorderRadius.circular(10),
                            color: isDark
                                ? const Color(0xFF1E293B)
                                      .withValues(alpha: 0.94)
                                : Colors.white.withValues(alpha: 0.95),
                            child: PopupMenuButton<int>(
                              tooltip: 'Escolher distância da escala do mapa',
                              initialValue: _distanceMeters ?? -1,
                              onSelected: (v) =>
                                  _selectDistancePreset(v < 0 ? null : v),
                              itemBuilder: (_) => [
                                PopupMenuItem<int>(
                                  value: -1,
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.center_focus_strong,
                                        size: 17,
                                      ),
                                      const SizedBox(width: 8),
                                      const Expanded(
                                        child: Text('Auto (Enquadrar)'),
                                      ),
                                      if (_distanceMeters == null)
                                        const Icon(Icons.check, size: 16),
                                    ],
                                  ),
                                ),
                                for (final m
                                    in HourglassMapProjection
                                        .scaleDistancePresets)
                                  PopupMenuItem<int>(
                                    value: m,
                                    child: Row(
                                      children: [
                                        const Icon(Icons.straighten, size: 17),
                                        const SizedBox(width: 8),
                                        Expanded(child: Text('$m m')),
                                        if (_distanceMeters == m)
                                          const Icon(Icons.check, size: 16),
                                      ],
                                    ),
                                  ),
                              ],
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.straighten, size: 16),
                                    const SizedBox(width: 6),
                                    Text(
                                      _distanceMeters == null
                                          ? 'Dist: Auto'
                                          : 'Dist: ${_distanceMeters}m',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Material(
                            elevation: 3,
                            borderRadius: BorderRadius.circular(10),
                            color: isDark
                                ? const Color(0xFF1E293B)
                                      .withValues(alpha: 0.94)
                                : Colors.white.withValues(alpha: 0.95),
                            child: Column(
                              children: [
                                IconButton(
                                  tooltip: 'Aumentar zoom',
                                  visualDensity: VisualDensity.compact,
                                  icon: const Icon(Icons.add, size: 18),
                                  onPressed: () => _changeZoom(0.5),
                                ),
                                const Divider(
                                  height: 1,
                                  indent: 6,
                                  endIndent: 6,
                                ),
                                IconButton(
                                  tooltip: 'Diminuir zoom',
                                  visualDensity: VisualDensity.compact,
                                  icon: const Icon(Icons.remove, size: 18),
                                  onPressed: () => _changeZoom(-0.5),
                                ),
                                const Divider(
                                  height: 1,
                                  indent: 6,
                                  endIndent: 6,
                                ),
                                IconButton(
                                  tooltip: _preferStreetDetail
                                      ? 'Detalhes e nomes de ruas (Z17+) ativos'
                                      : 'Usar base offline .mbtiles prioritária',
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    Icons.signpost_outlined,
                                    size: 18,
                                    color: _preferStreetDetail
                                        ? AppTheme.primaryBlue
                                        : null,
                                  ),
                                  onPressed: () => setState(
                                    () => _preferStreetDetail =
                                        !_preferStreetDetail,
                                  ),
                                ),
                                const Divider(
                                  height: 1,
                                  indent: 6,
                                  endIndent: 6,
                                ),
                                IconButton(
                                  tooltip: 'Enquadrar território (Auto)',
                                  visualDensity: VisualDensity.compact,
                                  icon: const Icon(
                                    Icons.center_focus_strong,
                                    size: 18,
                                  ),
                                  onPressed: () => _selectDistancePreset(null),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    // 8. Barra de instrução contextual quando em modo edição
                    if (widget.mode != HourglassMapInteractionMode.browse)
                      Positioned(
                        top: 10,
                        left: 10,
                        child: Container(
                          constraints: BoxConstraints(maxWidth: vw - 140),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E3A8A)
                                .withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            switch (widget.mode) {
                              HourglassMapInteractionMode.drawPolygon => 'Toque no mapa para adicionar vértices · arraste um número para ajustar',
                              HourglassMapInteractionMode.addAddress => 'Toque no mapa onde deseja cadastrar o novo endereço / DNC',
                              HourglassMapInteractionMode.addAnnotation => 'Toque no mapa para posicionar uma etiqueta/marcação',
                              HourglassMapInteractionMode.browse => '',
                            },
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),

                    // 9. Barra métrica de escala + Atribuição legal
                    Positioned(
                      left: 10,
                      bottom: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.68),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              scaleBar.label,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Container(
                              width: scaleBar.pixelWidth,
                              height: 3,
                              decoration: const BoxDecoration(
                                border: Border(
                                  left: BorderSide(
                                    color: Colors.white,
                                    width: 1.8,
                                  ),
                                  right: BorderSide(
                                    color: Colors.white,
                                    width: 1.8,
                                  ),
                                  bottom: BorderSide(
                                    color: Colors.white,
                                    width: 1.8,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.68),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          HourglassMapPdfService.attributionForStyle(_style),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9.5,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SlippyPolygonPainter extends CustomPainter {
  final List<HourglassSlippyTerritoryLayer> layers;
  final List<HourglassBackdropPolygon> backdropPolygons;
  final double backdropFillOpacity;
  final List<GeoPointLatLng> draftRing;
  final int? editingTerritoryId;
  final int? editingPolygonIndex;
  final Offset Function(GeoPointLatLng pt) project;
  final List<({Offset exact, Offset pin})> displacedPins;

  _SlippyPolygonPainter({
    required this.layers,
    this.backdropPolygons = const [],
    this.backdropFillOpacity = 0.16,
    required this.draftRing,
    this.editingTerritoryId,
    this.editingPolygonIndex,
    required this.project,
    this.displacedPins = const [],
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 0. Camada de fundo (bairros/zonas) desenhada primeiro, atrás de TODOS os cartões.
    for (final bg in backdropPolygons) {
      if (!bg.visible || bg.rings.isEmpty) continue;
      final base = Color(bg.colorValue);
      final bgFill = Paint()
        ..color = base.withValues(alpha: backdropFillOpacity.clamp(0.05, 0.55))
        ..style = PaintingStyle.fill;
      final bgStroke = Paint()
        ..color = base.withValues(
          alpha: (backdropFillOpacity + 0.38).clamp(0.28, 0.80),
        )
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      for (final ring in bg.rings) {
        if (ring.length < 3) continue;
        final path = Path();
        var lastPt = project(ring.first);
        path.moveTo(lastPt.dx, lastPt.dy);
        for (var i = 1; i < ring.length; i++) {
          final p = project(ring[i]);
          if ((p - lastPt).distanceSquared < 0.36) continue;
          path.lineTo(p.dx, p.dy);
          lastPt = p;
        }
        path.close();
        canvas.drawPath(path, bgFill);
        canvas.drawPath(path, bgStroke);
      }
    }

    for (final l in layers) {
      final fillPaint = Paint()
        ..color = l.fillColor
        ..style = PaintingStyle.fill;
      final strokePaint = Paint()
        ..color = l.strokeColor
        ..strokeWidth = l.isSelected ? 3.2 : 2.2
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      for (var ri = 0; ri < l.polygons.length; ri++) {
        // Quando editando um polígono específico no Mapa Geral, oculta a cópia estática dele
        // mantendo TODOS os demais territórios visíveis ao redor como referência.
        if (editingTerritoryId == l.territory.id &&
            editingPolygonIndex == ri &&
            draftRing.isNotEmpty) {
          continue;
        }
        final ring = l.polygons[ri];
        if (ring.length < 3) continue;
        final path = Path();
        final first = project(ring.first);
        path.moveTo(first.dx, first.dy);
        for (var i = 1; i < ring.length; i++) {
          final p = project(ring[i]);
          path.lineTo(p.dx, p.dy);
        }
        path.close();
        canvas.drawPath(path, fillPaint);
        canvas.drawPath(path, strokePaint);
      }
    }

    if (displacedPins.isNotEmpty) {
      final tetherPaint = Paint()
        ..color = const Color(0xFF0F172A)
        ..strokeWidth = 1.4
        ..style = PaintingStyle.stroke;
      final dotPaint = Paint()
        ..color = const Color(0xFF0F172A)
        ..style = PaintingStyle.fill;
      for (final d in displacedPins) {
        canvas.drawLine(d.exact, d.pin, tetherPaint);
        canvas.drawCircle(d.exact, 2.8, dotPaint);
      }
    }

    if (draftRing.isNotEmpty) {
      final draftFill = Paint()
        ..color = const Color(0x4DF59E0B)
        ..style = PaintingStyle.fill;
      final draftStroke = Paint()
        ..color = const Color(0xFFD97706)
        ..strokeWidth = 2.6
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      final path = Path();
      final p0 = project(draftRing.first);
      path.moveTo(p0.dx, p0.dy);
      for (var i = 1; i < draftRing.length; i++) {
        final pi = project(draftRing[i]);
        path.lineTo(pi.dx, pi.dy);
      }
      if (draftRing.length >= 3) {
        path.close();
        canvas.drawPath(path, draftFill);
      }
      canvas.drawPath(path, draftStroke);
    }
  }

  @override
  bool shouldRepaint(covariant _SlippyPolygonPainter old) => true;
}
