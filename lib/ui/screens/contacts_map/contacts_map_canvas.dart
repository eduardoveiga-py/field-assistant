part of '../contacts_map_screen.dart';

extension _ContactsMapCanvas on _ContactsMapScreenState {
  // Visualizador geográfico com mapa real OpenStreetMap (tiles raster com cache offline) e zoom interativo
  Widget _buildInteractiveVisualMap(
    List<PersonEntry> contacts,
    List<TerritoryLandmark> landmarks,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final visits = ref.watch(visitsStreamProvider).value ?? [];
    final allAppointments = ref.watch(appointmentsStreamProvider).value ?? [];
    final allSectors = ref.watch(sectorsStreamProvider).value ?? [];

    final Map<String, DateTime> lastVisitMap = {};
    for (final v in visits) {
      if (v.deletedAt != null) continue;
      final existing = lastVisitMap[v.personId];
      if (existing == null || v.dateTimeField.isAfter(existing)) {
        lastVisitMap[v.personId] = v.dateTimeField;
      }
    }

    final Map<String, DateTime> nextApptMap = {};
    final nowTime = DateTime.now();
    for (final a in allAppointments) {
      if (a.deletedAt != null ||
          a.status == 'cancelado' ||
          a.personId == null) {
        continue;
      }
      if (a.startTime.isAfter(nowTime)) {
        final existing = nextApptMap[a.personId!];
        if (existing == null || a.startTime.isBefore(existing)) {
          nextApptMap[a.personId!] = a.startTime;
        }
      }
    }

    final geoContacts = contacts
        .where(
          (c) =>
              c.latitude != null &&
              c.longitude != null &&
              (c.latitude != 0.0 || c.longitude != 0.0) &&
              c.latitude!.abs() <= 90 &&
              c.longitude!.abs() <= 180,
        )
        .toList();
    final geoLandmarks = _showLandmarks
        ? landmarks
              .where(
                (l) =>
                    l.latitude != null &&
                    l.longitude != null &&
                    (l.latitude != 0.0 || l.longitude != 0.0) &&
                    l.latitude!.abs() <= 90 &&
                    l.longitude!.abs() <= 180,
              )
              .toList()
        : <TerritoryLandmark>[];

    PersonEntry? highlightPerson;
    if (_highlightPersonId != null) {
      for (final c in contacts) {
        if (c.id == _highlightPersonId) {
          highlightPerson = c;
          break;
        }
      }
    }

    final hasHighlightCoords =
        highlightPerson != null &&
        highlightPerson.latitude != null &&
        highlightPerson.longitude != null &&
        (highlightPerson.latitude != 0.0 || highlightPerson.longitude != 0.0) &&
        highlightPerson.latitude!.abs() <= 90 &&
        highlightPerson.longitude!.abs() <= 180;

    double centerLat = GeolocationHelper.defaultLat;
    double centerLng = GeolocationHelper.defaultLng;
    if (hasHighlightCoords) {
      // Centraliza no endereço específico da pessoa destacada (sem mutar estado durante build - A6)
      centerLat = highlightPerson.latitude!;
      centerLng = highlightPerson.longitude!;
    }

    final effectiveCenterLat = _activeCenterLat ?? centerLat;
    final effectiveCenterLng = _activeCenterLng ?? centerLng;

    final centerTileX = _lon2tileX(effectiveCenterLng, _zoom);
    final centerTileY = _lat2tileY(effectiveCenterLat, _zoom);

    // Ordena para que o pino destacado seja renderizado por último (no topo de pinos próximos)
    final orderedContacts = List<PersonEntry>.from(geoContacts);
    if (_highlightPersonId != null) {
      orderedContacts.sort((a, b) {
        if (a.id == _highlightPersonId) return 1;
        if (b.id == _highlightPersonId) return -1;
        return 0;
      });
    }

    final Map<String, TerritoryPinLayer> pinLayers = {
      for (final p in orderedContacts)
        p.id: TerritoryCoverageEngine.classifyPin(
          p,
          hasActiveStudy: p.status.toLowerCase() == 'estudo',
          lastVisitDate: lastVisitMap[p.id],
          nextAppointmentDate: nextApptMap[p.id],
        ),
    };
    final isFullscreen = ref.watch(isMapFullscreenProvider);
    final activeLayerStyle = TileCacheService.instance.activeStyle;

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) {
          return const SizedBox.shrink();
        }

        final metrics = _computeMapMetrics(
          constraints.maxWidth,
          constraints.maxHeight,
        );
        final viewportW = metrics.viewportW;
        final viewportH = metrics.viewportH;
        final viewerW = metrics.viewerW;
        final viewerH = metrics.viewerH;
        final gridHalfSize = metrics.gridHalfSize;

        final minTileX = centerTileX - gridHalfSize;
        final maxTileX = centerTileX + gridHalfSize;
        final minTileY = centerTileY - gridHalfSize;
        final maxTileY = centerTileY + gridHalfSize;

        final originPx = minTileX * _ContactsMapScreenState._tileSize;
        final originPy = minTileY * _ContactsMapScreenState._tileSize;

        final canvasWidth =
            (gridHalfSize * 2 + 1) * _ContactsMapScreenState._tileSize;
        final canvasHeight =
            (gridHalfSize * 2 + 1) * _ContactsMapScreenState._tileSize;

        final centerPx = _lon2pixelX(effectiveCenterLng, _zoom) - originPx;
        final centerPy = _lat2pixelY(effectiveCenterLat, _zoom) - originPy;

        Matrix4? frameMatrixOverride;
        if (!_hasAppliedInitialMatrix) {
          _lastConstraintsSize = constraints.biggest;
          _lastGridHalfSize = gridHalfSize;
          if (hasHighlightCoords) _hasCenteredHighlightPerson = true;
          final dx = (viewerW / 2.0) - centerPx;
          final dy = (viewerH / 2.0) - centerPy;
          _pendingInitialDx = dx;
          _pendingInitialDy = dy;
          frameMatrixOverride = Matrix4.translationValues(dx, dy, 0.0);
          if (!_hasScheduledInitialCenter) {
            _hasScheduledInitialCenter = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _hasScheduledInitialCenter = false;
              if (!mounted || _hasAppliedInitialMatrix) return;
              _hasAppliedInitialMatrix = true;
              _transformationController.value = Matrix4.translationValues(
                _pendingInitialDx,
                _pendingInitialDy,
                0.0,
              );
            });
          }
        } else if (hasHighlightCoords && !_hasCenteredHighlightPerson) {
          _hasCenteredHighlightPerson = true;
          _lastConstraintsSize = constraints.biggest;
          _lastGridHalfSize = gridHalfSize;
          _cancelPendingResizeSync();
          final dx = (viewerW / 2.0) - centerPx;
          final dy = (viewerH / 2.0) - centerPy;
          frameMatrixOverride = Matrix4.translationValues(dx, dy, 0.0);
          final scheduledGen = _matrixSyncGeneration;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && scheduledGen == _matrixSyncGeneration) {
              _centerOnCoords(
                centerLat,
                centerLng,
                viewportW,
                viewportH,
                viewerW: viewerW,
                viewerH: viewerH,
                gridHalfSize: gridHalfSize,
              );
            }
          });
        } else if (_lastConstraintsSize != null &&
            _lastConstraintsSize != constraints.biggest) {
          final oldSize = _lastConstraintsSize!;
          final oldMetrics = _computeMapMetrics(oldSize.width, oldSize.height);
          final oldGridHalf = _lastGridHalfSize ?? oldMetrics.gridHalfSize;
          final deltaViewerW = (viewerW - oldMetrics.viewerW) / 2.0;
          final deltaViewerH = (viewerH - oldMetrics.viewerH) / 2.0;
          final deltaOriginPx =
              (oldGridHalf - gridHalfSize) * _ContactsMapScreenState._tileSize;
          final deltaOriginPy =
              (oldGridHalf - gridHalfSize) * _ContactsMapScreenState._tileSize;
          _lastConstraintsSize = constraints.biggest;
          _lastGridHalfSize = gridHalfSize;

          _pendingResizeDeltaViewerW += deltaViewerW;
          _pendingResizeDeltaViewerH += deltaViewerH;
          _pendingResizeDeltaOriginPx += deltaOriginPx;
          _pendingResizeDeltaOriginPy += deltaOriginPy;

          if (!_hasPendingResizeSync) {
            _hasPendingResizeSync = true;
            final scheduledGen = ++_matrixSyncGeneration;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted ||
                  !_hasPendingResizeSync ||
                  scheduledGen != _matrixSyncGeneration) {
                return;
              }
              final next = _applyPendingResizeTo(
                _transformationController.value,
              );
              _cancelPendingResizeSync();
              _transformationController.value = next;
            });
          }
          frameMatrixOverride = _applyPendingResizeTo(
            _transformationController.value,
          );
        } else if (_hasPendingResizeSync) {
          frameMatrixOverride = _applyPendingResizeTo(
            _transformationController.value,
          );
        }

        final overlayModel = TerritoryMapOverlayModel.fromMapState(
          orderedContacts: orderedContacts,
          pinLayers: pinLayers,
          landmarks: geoLandmarks,
          sectors: allSectors,
          showLandmarks: _showLandmarks,
          highlightPersonId: _highlightPersonId,
          selectedPersonId: _selectedPinPerson?.id,
          selectedLandmarkId: _selectedPinLandmark?.id,
          userGpsLocation: _userGpsLocation,
        );

        return Stack(
          children: [
            if (_activeNativeProvider != NativeMapProviderKind.none)
              Positioned.fill(
                child: NativePlatformTerritoryMap(
                  provider: _activeNativeProvider,
                  overlayModel: overlayModel,
                  initialLat: effectiveCenterLat,
                  initialLng: effectiveCenterLng,
                  initialZoom: _zoom.toDouble(),
                  initialBearing: _rotationNotifier.value * (180.0 / math.pi),
                  isDarkMode: isDark,
                  controller: _nativeMapController,
                  onCameraChanged: (vp) {
                    _activeCenterLat = vp.latitude;
                    _activeCenterLng = vp.longitude;
                    _zoom = vp.zoom.round().clamp(6, 19);
                    _rotationNotifier.value =
                        vp.bearingDegrees * (math.pi / 180.0);
                  },
                  onContactTapped: (contactId) {
                    for (final p in orderedContacts) {
                      if (p.id == contactId) {
                        _updateState(() {
                          _selectedPinPerson = p;
                          _selectedPinLandmark = null;
                        });
                        break;
                      }
                    }
                  },
                  onLandmarkTapped: (landmarkId) {
                    for (final lm in geoLandmarks) {
                      if (lm.id == landmarkId) {
                        _updateState(() {
                          _selectedPinLandmark = lm;
                          _selectedPinPerson = null;
                        });
                        break;
                      }
                    }
                  },
                  onEmptyMapTapped: () {
                    if (_selectedPinPerson != null ||
                        _selectedPinLandmark != null) {
                      _updateState(() {
                        _selectedPinPerson = null;
                        _selectedPinLandmark = null;
                      });
                    }
                  },
                  onMapLongPress: (pos) {
                    _showAddLandmarkModal(
                      context,
                      initialLat: pos.latitude,
                      initialLng: pos.longitude,
                    );
                  },
                  onFallbackToOffline: () {
                    _updateState(() {
                      _enginePreference = MapEnginePreference.auto;
                      _configureMapEngine(disposePrevious: true);
                    });
                    unawaited(
                      _persistEnginePreference(MapEnginePreference.auto),
                    );
                  },
                  onOpenExternalMap: () =>
                      _openStandardGoogleMaps(contacts, landmarks),
                ),
              )
            else if (_mapEngineAdapter is MaplibreNativeAdapter &&
                MapLibreVectorMapView.isSupportedOnCurrentPlatform &&
                _activeVectorPackageId != null)
              Positioned.fill(
                child: MapLibreVectorMapView(
                  adapter: _mapEngineAdapter as MaplibreNativeAdapter,
                  initialLat: effectiveCenterLat,
                  initialLng: effectiveCenterLng,
                  initialZoom: _zoom.toDouble(),
                  initialBearing: _rotationNotifier.value * (180.0 / math.pi),
                  isDarkMode: isDark,
                  packageId: _activeVectorPackageId,
                  packageFormat: _activeVectorPackageFormat,
                  contacts: [
                    for (final p in orderedContacts)
                      if (p.latitude != null && p.longitude != null)
                        {
                          'id': p.id,
                          'name': p.name,
                          'latitude': p.latitude,
                          'longitude': p.longitude,
                          'status': p.status,
                          'notes': p.generalNotes ?? '',
                        },
                  ],
                  landmarks: _showLandmarks
                      ? [
                          for (final lm in geoLandmarks)
                            {
                              'id': lm.id,
                              'title': lm.name,
                              'latitude': lm.latitude,
                              'longitude': lm.longitude,
                              'category': lm.category,
                            },
                        ]
                      : const [],
                  sectors: MapEngineSelector.buildSectorOverlayMaps(
                    sectors: allSectors,
                    contacts: orderedContacts,
                  ),
                  onCameraChanged: (vp) {
                    _activeCenterLat = vp.latitude;
                    _activeCenterLng = vp.longitude;
                    _rotationNotifier.value =
                        vp.bearingDegrees * (math.pi / 180.0);
                  },
                  onContactTapped: (contactId) {
                    for (final p in orderedContacts) {
                      if (p.id == contactId) {
                        _updateState(() {
                          _selectedPinPerson = p;
                          _selectedPinLandmark = null;
                        });
                        break;
                      }
                    }
                  },
                  onLandmarkTapped: (landmarkId) {
                    for (final lm in geoLandmarks) {
                      if (lm.id == landmarkId) {
                        _updateState(() {
                          _selectedPinLandmark = lm;
                          _selectedPinPerson = null;
                        });
                        break;
                      }
                    }
                  },
                ),
              )
            else
              RepaintBoundary(
                child: ClipRect(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onDoubleTap: () {
                      if (_zoom < 19) {
                        _changeZoom(
                          _zoom + 1,
                          constraints,
                          originPx,
                          originPy,
                          viewerW: viewerW,
                          viewerH: viewerH,
                          gridHalfSize: gridHalfSize,
                        );
                      }
                    },
                    onLongPressStart: (details) {
                      final m = _applyPendingResizeTo(
                        _transformationController.value,
                      );
                      final currentScale = m.getMaxScaleOnAxis();
                      final effectiveScale = currentScale > 0.01
                          ? currentScale
                          : 1.0;
                      final dx = m.storage[12];
                      final dy = m.storage[13];
                      final offset =
                          details.localPosition -
                          Offset(viewportW / 2, viewportH / 2);
                      final rotation = _rotationNotifier.value;
                      final c = math.cos(rotation);
                      final sn = math.sin(rotation);
                      final localX =
                          offset.dx * c + offset.dy * sn + viewerW / 2;
                      final localY =
                          -offset.dx * sn + offset.dy * c + viewerH / 2;
                      final touchCanvasX = (localX - dx) / effectiveScale;
                      final touchCanvasY = (localY - dy) / effectiveScale;
                      final touchWorldPx = originPx + touchCanvasX;
                      final touchWorldPy = originPy + touchCanvasY;
                      final touchLng = _pixelX2lon(touchWorldPx, _zoom);
                      final touchLat = _pixelY2lat(touchWorldPy, _zoom);
                      _showAddLandmarkModal(
                        context,
                        initialLat: touchLat,
                        initialLng: touchLng,
                      );
                    },
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: (event) {
                        _touchPointers[event.pointer] = event.position;
                        if (event.kind == PointerDeviceKind.mouse &&
                            (event.buttons & kSecondaryMouseButton != 0 ||
                                HardwareKeyboard.instance.isShiftPressed)) {
                          _isMouseRotating = true;
                          _mouseRotateStartAngle = math.atan2(
                            event.localPosition.dy - viewportH / 2,
                            event.localPosition.dx - viewportW / 2,
                          );
                          _rotationAtMouseStart = _rotationNotifier.value;
                        } else if (_touchPointers.length >= 2) {
                          final pts = _touchPointers.values.take(2).toList();
                          _twoFingerStartAngle = math.atan2(
                            pts[1].dy - pts[0].dy,
                            pts[1].dx - pts[0].dx,
                          );
                          _rotationAtTouchStart = _rotationNotifier.value;
                        }
                      },
                      onPointerMove: (event) {
                        if (_touchPointers.containsKey(event.pointer)) {
                          _touchPointers[event.pointer] = event.position;
                        }
                        if (_isMouseRotating) {
                          final currentAngle = math.atan2(
                            event.localPosition.dy - viewportH / 2,
                            event.localPosition.dx - viewportW / 2,
                          );
                          var diff = currentAngle - _mouseRotateStartAngle;
                          while (diff > math.pi) {
                            diff -= 2 * math.pi;
                          }
                          while (diff < -math.pi) {
                            diff += 2 * math.pi;
                          }
                          _rotationAnimController.stop();
                          _rotationNotifier.value =
                              _rotationAtMouseStart + diff;
                        } else if (_touchPointers.length >= 2) {
                          final pts = _touchPointers.values.take(2).toList();
                          final currentAngle = math.atan2(
                            pts[1].dy - pts[0].dy,
                            pts[1].dx - pts[0].dx,
                          );
                          var diff = currentAngle - _twoFingerStartAngle;
                          while (diff > math.pi) {
                            diff -= 2 * math.pi;
                          }
                          while (diff < -math.pi) {
                            diff += 2 * math.pi;
                          }
                          if (diff.abs() > 0.08) {
                            _rotationAnimController.stop();
                            _rotationNotifier.value =
                                _rotationAtTouchStart + diff;
                          }
                        }
                      },
                      onPointerUp: (event) {
                        _touchPointers.remove(event.pointer);
                        _isMouseRotating = false;
                        _rotationAtTouchStart = _rotationNotifier.value;
                        if (_touchPointers.length >= 2) {
                          final pts = _touchPointers.values.take(2).toList();
                          _twoFingerStartAngle = math.atan2(
                            pts[1].dy - pts[0].dy,
                            pts[1].dx - pts[0].dx,
                          );
                        }
                      },
                      onPointerCancel: (event) {
                        _touchPointers.remove(event.pointer);
                        _isMouseRotating = false;
                        _rotationAtTouchStart = _rotationNotifier.value;
                        if (_touchPointers.length >= 2) {
                          final pts = _touchPointers.values.take(2).toList();
                          _twoFingerStartAngle = math.atan2(
                            pts[1].dy - pts[0].dy,
                            pts[1].dx - pts[0].dx,
                          );
                        }
                      },
                      child: SizedBox(
                        width: viewportW,
                        height: viewportH,
                        child: Center(
                          child: OverflowBox(
                            minWidth: viewerW,
                            maxWidth: viewerW,
                            minHeight: viewerH,
                            maxHeight: viewerH,
                            child: ValueListenableBuilder<double>(
                              valueListenable: _rotationNotifier,
                              builder: (context, rotation, child) {
                                return Transform.rotate(
                                  angle: rotation,
                                  child: child,
                                );
                              },
                              child: InteractiveViewer(
                                transformationController:
                                    _transformationController,
                                constrained: false, // Permite que o mapa ocupe 100% da área sem distorção ou cortes pretos
                                boundaryMargin: EdgeInsets.zero, // O canvas dinâmico já excede a diagonal em todos os zooms, evitando áreas vazias
                                panEnabled: true,
                                scaleEnabled: true, // Habilita zoom fluido por gesto de pinça na tela
                                trackpadScrollCausesScale: false, // Sinais de scroll/trackpad são tratados com ancoragem exata pelo Listener interno
                                minScale: 0.6,
                                maxScale: 2.0,
                                // Quase sem inércia: a origem é realinhada ao fim do gesto.
                                interactionEndFrictionCoefficient: 1e-100,
                                onInteractionEnd: (details) {
                                  if (_touchPointers.length >= 2) return;
                                  _hasAppliedInitialMatrix = true;
                                  final m = _applyPendingResizeTo(
                                    _transformationController.value,
                                  );
                                  final currentScale = m.getMaxScaleOnAxis();
                                  final effectiveScale = currentScale > 0.01
                                      ? currentScale
                                      : 1.0;
                                  final dx = m.storage[12];
                                  final dy = m.storage[13];
                                  final canvasCenterX =
                                      ((viewerW / 2.0) - dx) / effectiveScale;
                                  final canvasCenterY =
                                      ((viewerH / 2.0) - dy) / effectiveScale;
                                  final worldPx = originPx + canvasCenterX;
                                  final worldPy = originPy + canvasCenterY;
                                  final focalLng = _pixelX2lon(
                                    worldPx,
                                    _zoom,
                                  ).clamp(-179.999999, 179.999999);
                                  final focalLat = _pixelY2lat(
                                    worldPy,
                                    _zoom,
                                  ).clamp(-85.0511, 85.0511);

                                  if (currentScale >= 1.35 && _zoom < 19) {
                                    _lastZoomChangeTime = clock.now();
                                    _changeZoom(
                                      _zoom + 1,
                                      constraints,
                                      originPx,
                                      originPy,
                                      viewerW: viewerW,
                                      viewerH: viewerH,
                                      gridHalfSize: gridHalfSize,
                                    );
                                    return;
                                  } else if (currentScale <= 0.75 &&
                                      _zoom > 6) {
                                    _lastZoomChangeTime = clock.now();
                                    _changeZoom(
                                      _zoom - 1,
                                      constraints,
                                      originPx,
                                      originPy,
                                      viewerW: viewerW,
                                      viewerH: viewerH,
                                      gridHalfSize: gridHalfSize,
                                    );
                                    return;
                                  }
                                  final newCenterTileX = _lon2tileX(
                                    focalLng,
                                    _zoom,
                                  );
                                  final newCenterTileY = _lat2tileY(
                                    focalLat,
                                    _zoom,
                                  );
                                  if (newCenterTileX == centerTileX &&
                                      newCenterTileY == centerTileY) {
                                    _activeCenterLng = focalLng;
                                    _activeCenterLat = focalLat;
                                    return;
                                  }
                                  final newMinTileX =
                                      newCenterTileX - gridHalfSize;
                                  final newMinTileY =
                                      newCenterTileY - gridHalfSize;
                                  final newOriginX =
                                      newMinTileX *
                                      _ContactsMapScreenState._tileSize;
                                  final newOriginY =
                                      newMinTileY *
                                      _ContactsMapScreenState._tileSize;
                                  final nextDx =
                                      dx +
                                      (newOriginX - originPx) * effectiveScale;
                                  final nextDy =
                                      dy +
                                      (newOriginY - originPy) * effectiveScale;
                                  _cancelPendingResizeSync();
                                  _updateState(() {
                                    _activeCenterLng = focalLng;
                                    _activeCenterLat = focalLat;
                                  });
                                  _setMatrixWithRebuildPending(
                                    Matrix4.identity()
                                      ..translateByDouble(nextDx, nextDy, 0, 1)
                                      ..scaleByDouble(
                                        effectiveScale,
                                        effectiveScale,
                                        1,
                                        1,
                                      ),
                                  );
                                },
                                child: Listener(
                                  behavior: HitTestBehavior.translucent,
                                  onPointerSignal: (pointerSignal) {
                                    if (pointerSignal is! PointerScrollEvent &&
                                        pointerSignal is! PointerScaleEvent) {
                                      return;
                                    }
                                    // Registra o sinal no resolver filho do InteractiveViewer para
                                    // impedir pan diagonal indesejado ou dupla transformação na Web PWA.
                                    GestureBinding
                                        .instance
                                        .pointerSignalResolver
                                        .register(pointerSignal, (resolved) {
                                          if (!mounted) return;
                                          if (resolved is PointerScrollEvent) {
                                            final deltaY =
                                                resolved.scrollDelta.dy;
                                            if (deltaY.abs() <= 2) return;
                                            final now = clock.now();
                                            if (_lastZoomChangeTime != null &&
                                                now
                                                        .difference(
                                                          _lastZoomChangeTime!,
                                                        )
                                                        .inMilliseconds <
                                                    110) {
                                              return;
                                            }
                                            final nextZoom = deltaY < 0
                                                ? (_zoom + 1).clamp(6, 19)
                                                : (_zoom - 1).clamp(6, 19);
                                            _lastZoomChangeTime = now;
                                            _handleAnchoredZoomSignal(
                                              scaleFactor: 1.0,
                                              forceDiscreteZoom: nextZoom,
                                              anchorCanvasPos:
                                                  resolved.localPosition,
                                              constraints: constraints,
                                              originPx: originPx,
                                              originPy: originPy,
                                              viewerW: viewerW,
                                              viewerH: viewerH,
                                              gridHalfSize: gridHalfSize,
                                            );
                                          } else if (resolved
                                              is PointerScaleEvent) {
                                            final factor = resolved.scale.clamp(
                                              0.65,
                                              1.5,
                                            );
                                            _lastZoomChangeTime = clock.now();
                                            _handleAnchoredZoomSignal(
                                              scaleFactor: factor,
                                              anchorCanvasPos:
                                                  resolved.localPosition,
                                              constraints: constraints,
                                              originPx: originPx,
                                              originPy: originPy,
                                              viewerW: viewerW,
                                              viewerH: viewerH,
                                              gridHalfSize: gridHalfSize,
                                            );
                                          }
                                        });
                                  },
                                  child: Container(
                                    width: canvasWidth,
                                    height: canvasHeight,
                                    color: isDark
                                        ? const Color(0xFF0F172A)
                                        : const Color(0xFFF1F5F9),
                                    child: Stack(
                                      children: [
                                        // Camada de Tiles dinâmica isolada (sem rebuild da tela inteira durante arraste/zoom/rotação)
                                        Positioned.fill(
                                          child: _DynamicTileLayer(
                                            transformationController:
                                                _transformationController,
                                            rotationListenable:
                                                _rotationNotifier,
                                            zoom: _zoom,
                                            minTileX: minTileX,
                                            maxTileX: maxTileX,
                                            minTileY: minTileY,
                                            maxTileY: maxTileY,
                                            originPx: originPx,
                                            originPy: originPy,
                                            viewportW: viewportW,
                                            viewportH: viewportH,
                                            viewerW: viewerW,
                                            viewerH: viewerH,
                                            tileSize: _ContactsMapScreenState
                                                ._tileSize,
                                            isDark: isDark,
                                            layerStyle: activeLayerStyle,
                                            initialMatrixOverride:
                                                frameMatrixOverride,
                                            shouldIgnoreTransformUpdates: () =>
                                                _suppressTileBoundsListener,
                                          ),
                                        ),

                                        // Renderização dos Marcos / Pontos de Referência geolocalizados
                                        if (_showLandmarks)
                                          for (
                                            int i = 0;
                                            i < geoLandmarks.length;
                                            i++
                                          )
                                            _buildLandmarkPin(
                                              geoLandmarks[i],
                                              i,
                                              geoLandmarks.length,
                                              originPx: originPx,
                                              originPy: originPy,
                                              canvasWidth: canvasWidth,
                                              canvasHeight: canvasHeight,
                                            ),

                                        // Ponto Azul Pulsante de Localização GPS Nativa (Regra 12)
                                        if (_userGpsLocation != null) ...[
                                          () {
                                            final userX =
                                                _lon2pixelX(
                                                  _userGpsLocation!.longitude,
                                                  _zoom,
                                                ) -
                                                originPx;
                                            final userY =
                                                _lat2pixelY(
                                                  _userGpsLocation!.latitude,
                                                  _zoom,
                                                ) -
                                                originPy;
                                            return Positioned(
                                              left: userX - 22,
                                              top: userY - 22,
                                              child: IgnorePointer(
                                                child: Stack(
                                                  alignment: Alignment.center,
                                                  children: [
                                                    Container(
                                                      width: 44,
                                                      height: 44,
                                                      decoration: BoxDecoration(
                                                        shape: BoxShape.circle,
                                                        color: Colors.blue
                                                            .withValues(
                                                              alpha: 0.22,
                                                            ),
                                                        border: Border.all(
                                                          color: Colors
                                                              .blueAccent
                                                              .withValues(
                                                                alpha: 0.5,
                                                              ),
                                                          width: 1.5,
                                                        ),
                                                      ),
                                                    ),
                                                    Container(
                                                      width: 14,
                                                      height: 14,
                                                      decoration: BoxDecoration(
                                                        shape: BoxShape.circle,
                                                        color: const Color(
                                                          0xFF2563EB,
                                                        ),
                                                        border: Border.all(
                                                          color: Colors.white,
                                                          width: 2.5,
                                                        ),
                                                        boxShadow: const [
                                                          BoxShadow(
                                                            color:
                                                                Colors.black38,
                                                            blurRadius: 4,
                                                            offset: Offset(
                                                              0,
                                                              1,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            );
                                          }(),
                                        ],

                                        // Camada de Sobreposição Translúcida de Zonas Esquecidas (>90 dias sem visita)
                                        for (final p in orderedContacts) ...[
                                          () {
                                            final layer = pinLayers[p.id];
                                            if (layer !=
                                                TerritoryPinLayer
                                                    .forgottenZone) {
                                              return const SizedBox.shrink();
                                            }

                                            final hasGeo =
                                                p.latitude != null &&
                                                p.longitude != null &&
                                                (p.latitude != 0.0 ||
                                                    p.longitude != 0.0) &&
                                                p.latitude!.abs() <= 90 &&
                                                p.longitude!.abs() <= 180;
                                            if (!hasGeo) {
                                              return const SizedBox.shrink();
                                            }

                                            final x =
                                                _lon2pixelX(
                                                  p.longitude!,
                                                  _zoom,
                                                ) -
                                                originPx;
                                            final y =
                                                _lat2pixelY(
                                                  p.latitude!,
                                                  _zoom,
                                                ) -
                                                originPy;
                                            const double haloRadius = 42.0;

                                            return Positioned(
                                              left: x - haloRadius,
                                              top: y - haloRadius,
                                              child: IgnorePointer(
                                                child: Container(
                                                  width: haloRadius * 2,
                                                  height: haloRadius * 2,
                                                  decoration: BoxDecoration(
                                                    shape: BoxShape.circle,
                                                    color: const Color(
                                                      0xFFDC2626,
                                                    ).withValues(alpha: 0.18),
                                                    border: Border.all(
                                                      color: const Color(
                                                        0xFFDC2626,
                                                      ).withValues(alpha: 0.45),
                                                      width: 1.5,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            );
                                          }(),
                                        ],

                                        // Renderização de cada pino de contato com coordenadas válidas (destacado por último)
                                        for (
                                          int i = 0;
                                          i < orderedContacts.length;
                                          i++
                                        )
                                          _buildMapPin(
                                            orderedContacts[i],
                                            i,
                                            orderedContacts.length,
                                            originPx: originPx,
                                            originPy: originPy,
                                            canvasWidth: canvasWidth,
                                            canvasHeight: canvasHeight,
                                            pinLayer:
                                                pinLayers[orderedContacts[i]
                                                    .id] ??
                                                TerritoryPinLayer.interested,
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            ..._buildMapTopStatusBanners(
              isDark: isDark,
              highlightPerson: highlightPerson,
              centerLat: centerLat,
              centerLng: centerLng,
              pinOverlayCount:
                  overlayModel.contactPins.length +
                  overlayModel.landmarkPins.length,
            ),
            ..._buildFloatingControlsAndScale(
              isDark: isDark,
              isFullscreen: isFullscreen,
              constraints: constraints,
              originPx: originPx,
              originPy: originPy,
              viewerW: viewerW,
              viewerH: viewerH,
              gridHalfSize: gridHalfSize,
              viewportW: viewportW,
              viewportH: viewportH,
              effectiveCenterLat: effectiveCenterLat,
              contacts: contacts,
              geoContacts: geoContacts,
            ),
            ..._buildSelectedPinSheets(isDark),
          ],
        );
      },
    );
  }
}
