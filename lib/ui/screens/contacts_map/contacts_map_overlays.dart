part of '../contacts_map_screen.dart';

extension _ContactsMapOverlays on _ContactsMapScreenState {
  Widget _buildMetricScaleBar(
    double effectiveScale,
    double latitude,
    int zoom,
  ) {
    final latRad = latitude.clamp(-85.0, 85.0) * math.pi / 180.0;
    final scale = effectiveScale > 0.01 ? effectiveScale : 1.0;
    final metersPerPixel =
        (156543.03392 * math.cos(latRad) / math.pow(2, zoom)) / scale;

    const thresholds = [
      10,
      20,
      50,
      100,
      200,
      500,
      1000,
      2000,
      5000,
      10000,
      20000,
      50000,
    ];
    int selectedMeters = 200;
    for (final t in thresholds) {
      final px = t / metersPerPixel;
      if (px >= 40 && px <= 130) {
        selectedMeters = t;
        break;
      }
    }
    final barWidth = (selectedMeters / metersPerPixel).clamp(40.0, 140.0);
    final label = selectedMeters >= 1000
        ? '${selectedMeters ~/ 1000} km'
        : '$selectedMeters m';

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 9,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 2),
          Container(
            width: barWidth,
            height: 3,
            decoration: const BoxDecoration(
              border: Border(
                left: BorderSide(color: Colors.white, width: 2),
                right: BorderSide(color: Colors.white, width: 2),
                bottom: BorderSide(color: Colors.white, width: 2),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildMapTopStatusBanners({
    required bool isDark,
    required PersonEntry? highlightPerson,
    required double centerLat,
    required double centerLng,
    int pinOverlayCount = 0,
  }) {
    final showGpsBanner =
        _highlightPersonId == null &&
        _gpsStartupBanner != null &&
        _userGpsLocation == null;
    final showHighlightBanner =
        _highlightPersonId != null && highlightPerson != null;
    final showActiveNativePill =
        _activeNativeProvider != NativeMapProviderKind.none;
    final showFallbackNotice =
        _enginePreference.isNativeDeviceMode &&
        _nativeFallbackReason != null &&
        !showActiveNativePill;

    if (!showGpsBanner &&
        !showHighlightBanner &&
        !showActiveNativePill &&
        !showFallbackNotice) {
      return const [];
    }

    return [
      Positioned(
        top: 12,
        left: 12,
        right: 76,
        child: Align(
          alignment: Alignment.topLeft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showGpsBanner)
                Material(
                  key: const Key('banner_map_gps_activation'),
                  elevation: 3,
                  borderRadius: BorderRadius.circular(12),
                  color: isDark
                      ? const Color(0xFF1E293B).withValues(alpha: 0.94)
                      : Colors.white.withValues(alpha: 0.95),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.gps_not_fixed,
                          size: 16,
                          color: Colors.orange.shade700,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            _gpsStartupBanner!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 6),
                        TextButton(
                          key: const Key('btn_activate_map_gps_banner'),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            minimumSize: const Size(0, 28),
                          ),
                          onPressed: _isLocatingUser
                              ? null
                              : () => _locateUserWithFeedback(context),
                          child: Text(
                            _isLocatingUser ? 'Buscando...' : 'Ativar GPS',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () =>
                              _updateState(() => _gpsStartupBanner = null),
                          child: const Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(Icons.close, size: 15),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (showActiveNativePill) ...[
                if (showGpsBanner) const SizedBox(height: 6),
                Material(
                  key: const ValueKey('banner_active_native_map'),
                  elevation: 3,
                  borderRadius: BorderRadius.circular(20),
                  color: isDark
                      ? const Color(0xFF1E293B).withValues(alpha: 0.94)
                      : Colors.white.withValues(alpha: 0.95),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.public,
                          size: 15,
                          color: AppTheme.primaryBlue,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '${_activeNativeProvider == NativeMapProviderKind.appleMaps ? "Apple Maps" : "Google Maps"} • $pinOverlayCount marcações',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        InkWell(
                          key: const ValueKey('btn_banner_switch_offline_map'),
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            _updateState(() {
                              _enginePreference = MapEnginePreference.auto;
                              _configureMapEngine(disposePrevious: true);
                            });
                            unawaited(
                              _persistEnginePreference(
                                MapEnginePreference.auto,
                              ),
                            );
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.accentTeal.withValues(
                                alpha: 0.14,
                              ),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Text(
                              'Offline',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.accentTeal,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (showFallbackNotice) ...[
                if (showGpsBanner) const SizedBox(height: 6),
                Material(
                  key: const ValueKey('banner_native_map_fallback_notice'),
                  elevation: 3,
                  borderRadius: BorderRadius.circular(12),
                  color: Colors.amber.shade50,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.info_outline,
                          size: 16,
                          color: Colors.amber.shade900,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            _nativeFallbackReason!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.amber.shade900,
                            ),
                          ),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            _updateState(() {
                              _enginePreference = MapEnginePreference.auto;
                              _configureMapEngine(disposePrevious: true);
                            });
                            unawaited(
                              _persistEnginePreference(
                                MapEnginePreference.auto,
                              ),
                            );
                          },
                          child: const Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(Icons.close, size: 15),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (showHighlightBanner) ...[
                if (showGpsBanner || showActiveNativePill || showFallbackNotice)
                  const SizedBox(height: 6),
                Material(
                  elevation: 4,
                  borderRadius: BorderRadius.circular(20),
                  color: isDark ? const Color(0xFF1E293B) : Colors.white,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () {
                      _updateState(() {
                        _activeCenterLat ??= centerLat;
                        _activeCenterLng ??= centerLng;
                        _highlightPersonId = null;
                      });
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: const Color(0xFFF59E0B),
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.star,
                            color: Color(0xFFD97706),
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Destacado: ${highlightPerson.name.split(' ').first}',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(
                            Icons.close,
                            size: 14,
                            color: AppTheme.textMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ];
  }

  List<Widget> _buildFloatingControlsAndScale({
    required bool isDark,
    required bool isFullscreen,
    required BoxConstraints constraints,
    required double originPx,
    required double originPy,
    required double viewerW,
    required double viewerH,
    required int gridHalfSize,
    required double viewportW,
    required double viewportH,
    required double effectiveCenterLat,
    required List<PersonEntry> contacts,
    required List<PersonEntry> geoContacts,
  }) {
    return [
      Positioned(
        top: 12,
        right: 12,
        bottom: 90,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Rotação manual com bússola e retorno suave ao norte
              GestureDetector(
                onHorizontalDragUpdate: (details) {
                  _rotationAnimController.stop();
                  _rotationNotifier.value +=
                      (details.primaryDelta ?? 0.0) * 0.02;
                },
                child: ValueListenableBuilder<double>(
                  valueListenable: _rotationNotifier,
                  builder: (context, rotation, _) {
                    return Semantics(
                      button: true,
                      label:
                          'Bússola: alinhar mapa ao norte (rotação atual ${(rotation * 180 / math.pi).round()} graus)',
                      child: FloatingActionButton.small(
                        heroTag: 'map_compass',
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.red.shade700,
                        tooltip:
                            'Rotação do mapa (${(rotation * 180 / math.pi).round()}°). Toque para voltar suavemente ao norte ou arraste para girar.',
                        onPressed: _animateResetRotationToNorth,
                        child: Transform.rotate(
                          angle: rotation,
                          child: const Icon(
                            Icons.navigation_rounded,
                            size: 20,
                            color: Colors.red,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 6),
              // Botões de ajuste manual de rumo
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: FloatingActionButton.small(
                      heroTag: 'map_rotate_left',
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black87,
                      elevation: 2,
                      tooltip: 'Girar 45° à esquerda',
                      onPressed: () => _rotateBy(-math.pi / 4),
                      child: const Icon(Icons.rotate_left, size: 16),
                    ),
                  ),
                  const SizedBox(width: 4),
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: FloatingActionButton.small(
                      heroTag: 'map_rotate_right',
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black87,
                      elevation: 2,
                      tooltip: 'Girar 45° à direita',
                      onPressed: () => _rotateBy(math.pi / 4),
                      child: const Icon(Icons.rotate_right, size: 16),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),

              // Botão Camadas do Mapa (Estilos Organic Maps e Motor MapLibre)
              Semantics(
                button: true,
                label: 'Abrir opções de camadas e motor do mapa',
                hint: 'Abre opções de estilo de mapa e alternância de motor',
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  child: FloatingActionButton.small(
                    heroTag: 'map_layer_styles',
                    backgroundColor: Colors.white,
                    foregroundColor: AppTheme.accentTeal,
                    tooltip: 'Camadas e Estilos de Mapa',
                    onPressed: () => _showMapLayerStylesModal(context),
                    child: const Icon(Icons.layers_rounded, size: 20),
                  ),
                ),
              ),
              const SizedBox(height: 6),

              // Botão Tela Cheia (Fullscreen toggle para iPads/tablets e mobile)
              Semantics(
                button: true,
                label: isFullscreen
                    ? 'Sair do modo tela cheia do mapa'
                    : 'Ativar modo tela cheia do mapa',
                hint: isFullscreen
                    ? 'Retorna a exibição normal com app bar'
                    : 'Expande o mapa por toda a tela',
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  child: FloatingActionButton.small(
                    heroTag: 'map_fullscreen',
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black87,
                    tooltip: isFullscreen
                        ? 'Sair da Tela Cheia'
                        : 'Modo Tela Cheia',
                    onPressed: () {
                      ref.read(isMapFullscreenProvider.notifier).toggle();
                    },
                    child: Icon(
                      isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),

              // Botão Minha Localização GPS
              Semantics(
                button: true,
                label: 'Centralizar mapa na minha localização GPS',
                hint: 'Move a visualização para as coordenadas do dispositivo',
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  child: FloatingActionButton.small(
                    heroTag: 'map_gps_locate',
                    backgroundColor: _isLocatingUser
                        ? AppTheme.accentTeal
                        : Colors.white,
                    foregroundColor: _isLocatingUser
                        ? Colors.white
                        : Colors.blue.shade700,
                    tooltip: 'Minha Localização GPS',
                    onPressed: () => _locateUserWithFeedback(context),
                    child: _isLocatingUser
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.my_location, size: 18),
                  ),
                ),
              ),
              const SizedBox(height: 6),

              Semantics(
                button: true,
                label: 'Aproximar zoom do mapa',
                hint: 'Aumenta a aproximação do mapa',
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  child: FloatingActionButton.small(
                    heroTag: 'map_zoom_in',
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black87,
                    tooltip: 'Aproximar Zoom',
                    onPressed: () {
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
                    child: const Icon(Icons.add),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Semantics(
                liveRegion: true,
                label: 'Nível de zoom atual: $_zoom',
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    'Z: $_zoom',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Semantics(
                button: true,
                label: 'Afastar zoom do mapa',
                hint: 'Diminui a aproximação do mapa',
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  child: FloatingActionButton.small(
                    heroTag: 'map_zoom_out',
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black87,
                    tooltip: 'Afastar Zoom',
                    onPressed: () {
                      if (_zoom > 6) {
                        _changeZoom(
                          _zoom - 1,
                          constraints,
                          originPx,
                          originPy,
                          viewerW: viewerW,
                          viewerH: viewerH,
                          gridHalfSize: gridHalfSize,
                        );
                      }
                    },
                    child: const Icon(Icons.remove),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Semantics(
                button: true,
                label: 'Recentralizar mapa nos contatos',
                hint: 'Centraliza em Santo Antônio do Içá',
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  child: FloatingActionButton.small(
                    heroTag: 'map_recenter',
                    backgroundColor: AppTheme.primaryBlue,
                    foregroundColor: Colors.white,
                    tooltip: 'Ir para Santo Antônio do Içá (mapa offline: camada Padrão, zoom 8 a 16)',
                    onPressed: () => _centerOnCoords(
                      GeolocationHelper.defaultLat,
                      GeolocationHelper.defaultLng,
                      viewportW,
                      viewportH,
                      viewerW: viewerW,
                      viewerH: viewerH,
                      gridHalfSize: gridHalfSize,
                    ),
                    child: const Icon(Icons.filter_center_focus, size: 18),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),

      // Barra de Escala Métrica Dinâmica e Selo de Atribuição OSM
      Positioned(
        bottom: 8,
        left: 8,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_zoom > 16 &&
                TileCacheService.instance.activeStyle == MapLayerStyle.standard)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                color: Colors.white.withValues(alpha: 0.9),
                child: const Text(
                  'Pacote SAI: detalhe nativo até Z16',
                  style: TextStyle(fontSize: 10, color: Colors.black87),
                ),
              ),
            ValueListenableBuilder<Matrix4>(
              valueListenable: _transformationController,
              builder: (context, matrix, _) {
                return _buildMetricScaleBar(
                  matrix.getMaxScaleOnAxis(),
                  effectiveCenterLat,
                  _zoom,
                );
              },
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    switch (_activeNativeProvider) {
                      NativeMapProviderKind.appleMaps =>
                        'Apple Maps • Marcações locais',
                      NativeMapProviderKind.googleMaps =>
                        'Google Maps • Marcações locais',
                      NativeMapProviderKind.none =>
                        '© OpenStreetMap contributors',
                    },
                    style: const TextStyle(fontSize: 10, color: Colors.black87),
                  ),
                ),
                if (contacts.length > geoContacts.length) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade100.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: Colors.amber.shade600,
                        width: 0.8,
                      ),
                    ),
                    child: Text(
                      '${contacts.length - geoContacts.length} contatos sem GPS',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Colors.amber.shade900,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    ];
  }
}
