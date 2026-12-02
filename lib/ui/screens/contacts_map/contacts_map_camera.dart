part of '../contacts_map_screen.dart';

extension _ContactsMapCamera on _ContactsMapScreenState {
  int _lon2tileX(double lon, int z) =>
      ((lon + 180.0) / 360.0 * (1 << z)).floor();

  int _lat2tileY(double lat, int z) {
    final latRad = lat.clamp(-85.0511, 85.0511) * math.pi / 180.0;
    return ((1.0 -
                math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) /
            2.0 *
            (1 << z))
        .floor();
  }

  double _lon2pixelX(double lon, int z) =>
      (lon + 180.0) / 360.0 * (_ContactsMapScreenState._tileSize * (1 << z));

  double _lat2pixelY(double lat, int z) {
    final latRad = lat.clamp(-85.0511, 85.0511) * math.pi / 180.0;
    final sinLat = math.sin(latRad).clamp(-0.9999, 0.9999);
    return (0.5 - math.log((1.0 + sinLat) / (1.0 - sinLat)) / (4.0 * math.pi)) *
        (_ContactsMapScreenState._tileSize * (1 << z));
  }

  double _pixelX2lon(double px, int z) =>
      (px / (_ContactsMapScreenState._tileSize * (1 << z))) * 360.0 - 180.0;

  double _pixelY2lat(double py, int z) {
    final n =
        math.pi -
        (2.0 * math.pi * py) / (_ContactsMapScreenState._tileSize * (1 << z));
    return 180.0 / math.pi * math.atan(0.5 * (math.exp(n) - math.exp(-n)));
  }

  ({
    double viewportW,
    double viewportH,
    double viewerW,
    double viewerH,
    int gridHalfSize,
  })
  _computeMapMetrics(double rawWidth, double rawHeight) {
    final viewportW = rawWidth > 0 ? rawWidth : 400.0;
    final viewportH = rawHeight > 0 ? rawHeight : 600.0;
    final rotExtent = math
        .sqrt(viewportW * viewportW + viewportH * viewportH)
        .ceilToDouble();
    final minTilesFromCenter =
        (rotExtent / (2.0 * 0.6 * _ContactsMapScreenState._tileSize)).ceil();
    // Folga ampla no canvas lógico (zero tiles adicionais montados, pois
    // _DynamicTileLayer só monta os tiles visíveis + anel de borda) para garantir
    // que mesmo sob rotação máxima e telas largas não ocorram cortes pretos diagonais.
    final gridHalfSize = math.max(16, minTilesFromCenter + 12);
    return (
      viewportW: viewportW,
      viewportH: viewportH,
      viewerW: rotExtent,
      viewerH: rotExtent,
      gridHalfSize: gridHalfSize,
    );
  }

  Matrix4 _applyPendingResizeTo(Matrix4 base) {
    if (!_hasPendingResizeSync) return base;
    final s = base.getMaxScaleOnAxis();
    final effScale = s > 0.01 ? s : 1.0;
    final nextDx =
        base.storage[12] +
        _pendingResizeDeltaViewerW +
        _pendingResizeDeltaOriginPx * effScale;
    final nextDy =
        base.storage[13] +
        _pendingResizeDeltaViewerH +
        _pendingResizeDeltaOriginPy * effScale;
    return Matrix4.identity()
      ..translateByDouble(nextDx, nextDy, 0, 1)
      ..scaleByDouble(effScale, effScale, 1, 1);
  }

  void _cancelPendingResizeSync() {
    _matrixSyncGeneration++;
    _hasPendingResizeSync = false;
    _pendingResizeDeltaViewerW = 0.0;
    _pendingResizeDeltaViewerH = 0.0;
    _pendingResizeDeltaOriginPx = 0.0;
    _pendingResizeDeltaOriginPy = 0.0;
  }

  void _setMatrixWithRebuildPending(Matrix4 next) {
    _suppressTileBoundsListener = true;
    try {
      _transformationController.value = next;
    } finally {
      _suppressTileBoundsListener = false;
    }
  }

  void _changeZoom(
    int newZoom,
    BoxConstraints constraints,
    double originPx,
    double originPy, {
    double? viewerW,
    double? viewerH,
    int? gridHalfSize,
  }) {
    final targetZoom = newZoom.clamp(6, 19);
    if (targetZoom == _zoom) return;

    if (_activeNativeProvider != NativeMapProviderKind.none) {
      final delta = (targetZoom - _zoom).toDouble();
      _updateState(() {
        _zoom = targetZoom;
      });
      unawaited(_nativeMapController.zoomBy(delta));
      return;
    }

    final currentMatrix = _applyPendingResizeTo(
      _transformationController.value,
    );
    final currentScale = currentMatrix.getMaxScaleOnAxis();
    final effectiveScale = currentScale > 0.01 ? currentScale : 1.0;
    final dx = currentMatrix.storage[12];
    final dy = currentMatrix.storage[13];

    final metrics = _computeMapMetrics(
      constraints.maxWidth,
      constraints.maxHeight,
    );
    final vW = viewerW ?? metrics.viewerW;
    final vH = viewerH ?? metrics.viewerH;
    final gHalf = gridHalfSize ?? metrics.gridHalfSize;

    // Ponto geográfico central atualmente visualizado (compensando a escala do InteractiveViewer)
    final canvasCenterX = ((vW / 2.0) - dx) / effectiveScale;
    final canvasCenterY = ((vH / 2.0) - dy) / effectiveScale;
    final worldPx = originPx + canvasCenterX;
    final worldPy = originPy + canvasCenterY;
    final focalLng = _pixelX2lon(worldPx, _zoom).clamp(-179.999999, 179.999999);
    final focalLat = _pixelY2lat(worldPy, _zoom).clamp(-85.0511, 85.0511);

    // Reprojeção para novo nível de resolução 'z' centrando exatamente no ponto focal
    final newCenterTileX = _lon2tileX(focalLng, targetZoom);
    final newCenterTileY = _lat2tileY(focalLat, targetZoom);
    final newMinTileX = newCenterTileX - gHalf;
    final newMinTileY = newCenterTileY - gHalf;
    final newOriginPx = newMinTileX * _ContactsMapScreenState._tileSize;
    final newOriginPy = newMinTileY * _ContactsMapScreenState._tileSize;

    final newWorldPx = _lon2pixelX(focalLng, targetZoom);
    final newWorldPy = _lat2pixelY(focalLat, targetZoom);

    final newCanvasX = newWorldPx - newOriginPx;
    final newCanvasY = newWorldPy - newOriginPy;

    final newDx = (vW / 2.0) - newCanvasX;
    final newDy = (vH / 2.0) - newCanvasY;

    _hasAppliedInitialMatrix = true;
    _cancelPendingResizeSync();
    _updateState(() {
      _activeCenterLng = focalLng;
      _activeCenterLat = focalLat;
      _zoom = targetZoom;
    });

    _setMatrixWithRebuildPending(Matrix4.translationValues(newDx, newDy, 0.0));
  }

  /// Aplica zoom por roda do mouse / pinça de trackpad ancorado exatamente na
  /// coordenada do canvas sob o cursor (`anchorCanvasPos`), evitando desvio lateral
  /// e perda de foco ao alternar níveis inteiros de tiles.
  void _handleAnchoredZoomSignal({
    required double scaleFactor,
    required Offset anchorCanvasPos,
    required BoxConstraints constraints,
    required double originPx,
    required double originPy,
    required double viewerW,
    required double viewerH,
    required int gridHalfSize,
    int? forceDiscreteZoom,
  }) {
    if (forceDiscreteZoom == null &&
        (!scaleFactor.isFinite || (scaleFactor - 1.0).abs() < 1e-4)) {
      return;
    }
    final currentMatrix = _applyPendingResizeTo(
      _transformationController.value,
    );
    final rawScale = currentMatrix.getMaxScaleOnAxis();
    final curScale = rawScale > 0.01 ? rawScale : 1.0;
    final curDx = currentMatrix.storage[12];
    final curDy = currentMatrix.storage[13];

    // Posição fixa no espaço do InteractiveViewer onde o cursor está apoiado.
    final anchorViewerX = anchorCanvasPos.dx * curScale + curDx;
    final anchorViewerY = anchorCanvasPos.dy * curScale + curDy;
    final proposedScale = curScale * scaleFactor;

    int targetZoom = _zoom;
    double targetScale = proposedScale;
    if (forceDiscreteZoom != null) {
      targetZoom = forceDiscreteZoom.clamp(6, 19);
      if (targetZoom == _zoom && (curScale - 1.0).abs() < 1e-3) return;
      targetScale = 1.0;
    } else if (proposedScale >= 1.32 && _zoom < 19) {
      targetZoom = _zoom + 1;
      targetScale = (proposedScale / 2.0).clamp(0.70, 1.31);
    } else if (proposedScale <= 0.75 && _zoom > 6) {
      targetZoom = _zoom - 1;
      targetScale = (proposedScale * 2.0).clamp(0.76, 1.31);
    } else {
      targetScale = proposedScale.clamp(0.65, 1.95);
    }

    final anchorWorldPx = originPx + anchorCanvasPos.dx;
    final anchorWorldPy = originPy + anchorCanvasPos.dy;
    final anchorLng = _pixelX2lon(
      anchorWorldPx,
      _zoom,
    ).clamp(-179.999999, 179.999999);
    final anchorLat = _pixelY2lat(
      anchorWorldPy,
      _zoom,
    ).clamp(-85.0511, 85.0511);

    if (targetZoom == _zoom) {
      final newDx = anchorViewerX - anchorCanvasPos.dx * targetScale;
      final newDy = anchorViewerY - anchorCanvasPos.dy * targetScale;
      final newCenterCanvasX = ((viewerW / 2.0) - newDx) / targetScale;
      final newCenterCanvasY = ((viewerH / 2.0) - newDy) / targetScale;
      final newCenterLng = _pixelX2lon(
        originPx + newCenterCanvasX,
        _zoom,
      ).clamp(-179.999999, 179.999999);
      final newCenterLat = _pixelY2lat(
        originPy + newCenterCanvasY,
        _zoom,
      ).clamp(-85.0511, 85.0511);
      _hasAppliedInitialMatrix = true;
      _cancelPendingResizeSync();
      _updateState(() {
        _activeCenterLng = newCenterLng;
        _activeCenterLat = newCenterLat;
      });
      _setMatrixWithRebuildPending(
        Matrix4.identity()
          ..translateByDouble(newDx, newDy, 0, 1)
          ..scaleByDouble(targetScale, targetScale, 1, 1),
      );
      return;
    }

    final newAnchorWorldPx = _lon2pixelX(anchorLng, targetZoom);
    final newAnchorWorldPy = _lat2pixelY(anchorLat, targetZoom);
    final projectedCenterWorldPx =
        newAnchorWorldPx + ((viewerW / 2.0) - anchorViewerX) / targetScale;
    final projectedCenterWorldPy =
        newAnchorWorldPy + ((viewerH / 2.0) - anchorViewerY) / targetScale;
    final centerLng = _pixelX2lon(
      projectedCenterWorldPx,
      targetZoom,
    ).clamp(-179.999999, 179.999999);
    final centerLat = _pixelY2lat(
      projectedCenterWorldPy,
      targetZoom,
    ).clamp(-85.0511, 85.0511);

    final newCenterTileX = _lon2tileX(centerLng, targetZoom);
    final newCenterTileY = _lat2tileY(centerLat, targetZoom);
    final newOriginPx =
        (newCenterTileX - gridHalfSize) * _ContactsMapScreenState._tileSize;
    final newOriginPy =
        (newCenterTileY - gridHalfSize) * _ContactsMapScreenState._tileSize;

    final newAnchorCanvasX = newAnchorWorldPx - newOriginPx;
    final newAnchorCanvasY = newAnchorWorldPy - newOriginPy;
    final newDx = anchorViewerX - newAnchorCanvasX * targetScale;
    final newDy = anchorViewerY - newAnchorCanvasY * targetScale;

    _hasAppliedInitialMatrix = true;
    _cancelPendingResizeSync();
    _updateState(() {
      _activeCenterLng = centerLng;
      _activeCenterLat = centerLat;
      _zoom = targetZoom;
    });
    _setMatrixWithRebuildPending(
      Matrix4.identity()
        ..translateByDouble(newDx, newDy, 0, 1)
        ..scaleByDouble(targetScale, targetScale, 1, 1),
    );
  }

  void _animateResetRotationToNorth() {
    final current = _rotationNotifier.value;
    if (_activeNativeProvider != NativeMapProviderKind.none) {
      unawaited(
        _nativeMapController.moveCamera(
          _activeCenterLat ?? GeolocationHelper.defaultLat,
          _activeCenterLng ?? GeolocationHelper.defaultLng,
          zoom: _zoom.toDouble(),
          bearing: 0.0,
        ),
      );
    }
    if (current.abs() < 1e-4) {
      if (current != 0.0) {
        _rotationNotifier.value = 0.0;
      }
      return;
    }
    _rotationAnimController.stop();

    // Normaliza a rotação inicial no intervalo (-pi, pi]
    var start = current % (2 * math.pi);
    if (start > math.pi) start -= 2 * math.pi;
    if (start < -math.pi) start += 2 * math.pi;

    _rotationNotifier.value = start;
    _rotationAnimation = Tween<double>(begin: start, end: 0.0).animate(
      CurvedAnimation(
        parent: _rotationAnimController,
        curve: Curves.easeOutCubic,
      ),
    );

    _rotationAnimController.forward(from: 0.0);
  }

  void _rotateBy(double deltaRadians) {
    _rotationAnimController.stop();
    final nextRad = (_rotationNotifier.value + deltaRadians) % (2 * math.pi);
    _rotationNotifier.value = nextRad;
    if (_activeNativeProvider != NativeMapProviderKind.none) {
      unawaited(
        _nativeMapController.moveCamera(
          _activeCenterLat ?? GeolocationHelper.defaultLat,
          _activeCenterLng ?? GeolocationHelper.defaultLng,
          zoom: _zoom.toDouble(),
          bearing: nextRad * (180.0 / math.pi),
        ),
      );
    }
  }

  double _calculateDistanceKm(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const p = 0.017453292519943295; // pi / 180
    final a =
        0.5 -
        math.cos((lat2 - lat1) * p) / 2 +
        math.cos(lat1 * p) *
            math.cos(lat2 * p) *
            (1 - math.cos((lon2 - lon1) * p)) /
            2;
    return 12742 * math.asin(math.sqrt(a));
  }

  void _centerOnCoords(
    double lat,
    double lng,
    double viewportWidth,
    double viewportHeight, {
    double? viewerW,
    double? viewerH,
    int? gridHalfSize,
  }) {
    final metrics = _computeMapMetrics(viewportWidth, viewportHeight);
    final vW = viewerW ?? metrics.viewerW;
    final vH = viewerH ?? metrics.viewerH;
    final gHalf = gridHalfSize ?? metrics.gridHalfSize;

    final newCenterTileX = _lon2tileX(lng, _zoom);
    final newCenterTileY = _lat2tileY(lat, _zoom);
    final newOriginPx =
        (newCenterTileX - gHalf) * _ContactsMapScreenState._tileSize;
    final newOriginPy =
        (newCenterTileY - gHalf) * _ContactsMapScreenState._tileSize;
    final targetPx = _lon2pixelX(lng, _zoom) - newOriginPx;
    final targetPy = _lat2pixelY(lat, _zoom) - newOriginPy;

    _hasAppliedInitialMatrix = true;
    _cancelPendingResizeSync();
    _updateState(() {
      _activeCenterLat = lat;
      _activeCenterLng = lng;
    });
    if (_activeNativeProvider != NativeMapProviderKind.none) {
      unawaited(
        _nativeMapController.moveCamera(
          lat,
          lng,
          zoom: _zoom.toDouble(),
          bearing: _rotationNotifier.value * (180.0 / math.pi),
        ),
      );
    }
    if (vW > 0 && vH > 0) {
      final dx = (vW / 2.0) - targetPx;
      final dy = (vH / 2.0) - targetPy;
      _setMatrixWithRebuildPending(Matrix4.translationValues(dx, dy, 0.0));
    }
  }
}
