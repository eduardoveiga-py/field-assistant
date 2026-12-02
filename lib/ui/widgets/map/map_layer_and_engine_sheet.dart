import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

import '../../../core/app_theme.dart';
import '../../../territory/map_engine/google_maps_config.dart';
import '../../../territory/map_engine/map_engine_selector.dart';
import '../../../territory/tile_cache/tile_cache_service.dart';
import 'maplibre_vector_map_view.dart';

/// Bottom sheet desacoplado para seleção de provedor do mapa (Padrão do
/// Dispositivo, Apple Maps, Google Maps integrado, MapLibre Vetorial e Raster
/// clássico offline) e estilos visuais de camada.
Future<void> showMapLayerAndEngineSheet({
  required BuildContext context,
  required MapEnginePreference currentPreference,
  required String activeEngineName,
  required String? activeVectorPackageId,
  required bool isEngineOverridden,
  String? nativeFallbackReason,
  required ValueChanged<MapEnginePreference> onPreferenceChanged,
  required ValueChanged<MapLayerStyle> onLayerStyleChanged,
  TargetPlatform? targetPlatformOverride,
  bool? isWebOverride,
  bool? googleKeyConfiguredOverride,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final supportsMapLibre = MapLibreVectorMapView.isSupportedOnCurrentPlatform;
  final onWeb = isWebOverride ?? kIsWeb;
  final platform = targetPlatformOverride ?? defaultTargetPlatform;
  final appleOk = GoogleMapsConfig.isAppleMapsSupported(
    isWebOverride: onWeb,
    targetPlatformOverride: platform,
  );
  final googlePlatformOk = GoogleMapsConfig.isGoogleMapsSupportedOnPlatform(
    isWebOverride: onWeb,
    targetPlatformOverride: platform,
  );
  final googleKeyOk =
      googleKeyConfiguredOverride ?? GoogleMapsConfig.isApiKeyConfiguredFor();

  String availabilityHint(MapEnginePreference pref) {
    switch (pref) {
      case MapEnginePreference.deviceDefault:
        if (appleOk) return 'Usa Apple Maps com suas marcações e setores';
        if (googlePlatformOk && googleKeyOk) {
          return 'Usa Google Maps com suas marcações e setores';
        }
        return 'No desktop atual usa o motor offline com suas marcações';
      case MapEnginePreference.appleMaps:
        return appleOk
            ? 'Nativo iOS/iPadOS com pinos, zonas e setores'
            : 'Disponível no iPhone/iPad (no Android/Desktop mantém offline)';
      case MapEnginePreference.googleMaps:
        if (!googlePlatformOk) {
          return 'Disponível em Android, iOS e Web PWA';
        }
        if (!googleKeyOk) {
          return 'Requer GOOGLE_MAPS_API_KEY na build de distribuição';
        }
        return 'Google Maps dentro do app preservando marcações locais';
      case MapEnginePreference.auto:
        return 'Prioriza pacotes offline locais (.pmtiles / .mbtiles)';
      case MapEnginePreference.vectorMapLibre:
        return supportsMapLibre
            ? 'Renderização vetorial offline 60fps'
            : 'Offline compatível com fallback raster';
      case MapEnginePreference.rasterFallback:
        return 'Camadas OSM offline com cache no aparelho';
    }
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      final currentStyle = TileCacheService.instance.activeStyle;
      return SafeArea(
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: const Text(
                        'Camadas e Motor do Mapa',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  Semantics(
                    button: true,
                    label: 'Fechar opções de camadas do mapa',
                    child: IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('map_engine_status_card'),
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.primaryBlue.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppTheme.primaryBlue.withValues(alpha: 0.2),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.layers_rounded,
                          size: 18,
                          color: AppTheme.primaryBlue,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Motor ativo: $activeEngineName',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      nativeFallbackReason ??
                          (activeVectorPackageId != null
                              ? 'Pacote vetorial offline detectado: $activeVectorPackageId'
                              : (supportsMapLibre
                                    ? 'Todas as marcações (pinos, zonas >90d, marcos e setores) permanecem ativas em qualquer mapa.'
                                    : 'Plataforma desktop utiliza fallback Raster seguro com todas as marcações locais.')),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                    ),
                    if (!isEngineOverridden) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Mapa do Dispositivo / Online (marcações mantidas)',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final pref in const [
                            MapEnginePreference.deviceDefault,
                            MapEnginePreference.appleMaps,
                            MapEnginePreference.googleMaps,
                          ])
                            Semantics(
                              button: true,
                              selected: currentPreference == pref,
                              label: 'Modo de motor do mapa: ${pref.label}',
                              child: Tooltip(
                                message: availabilityHint(pref),
                                child: ChoiceChip(
                                  key: ValueKey('engine_chip_${pref.name}'),
                                  label: Text(
                                    pref.label,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  selected: currentPreference == pref,
                                  onSelected: (_) {
                                    Navigator.pop(ctx);
                                    onPreferenceChanged(pref);
                                  },
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Mapas Offline-First (sem internet)',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final pref in const [
                            MapEnginePreference.auto,
                            MapEnginePreference.vectorMapLibre,
                            MapEnginePreference.rasterFallback,
                          ])
                            Semantics(
                              button: true,
                              selected: currentPreference == pref,
                              label: 'Modo de motor do mapa: ${pref.label}',
                              child: Tooltip(
                                message: availabilityHint(pref),
                                child: ChoiceChip(
                                  key: ValueKey('engine_chip_${pref.name}'),
                                  label: Text(
                                    pref.label,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  selected: currentPreference == pref,
                                  onSelected: (_) {
                                    Navigator.pop(ctx);
                                    onPreferenceChanged(pref);
                                  },
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        availabilityHint(currentPreference),
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark ? Colors.white60 : AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Semantics(
                header: true,
                child: const Text(
                  'Estilo Visual (Modo Raster / Cache)',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: 6),
              for (final style in MapLayerStyle.values)
                Semantics(
                  button: true,
                  selected: currentStyle == style,
                  label: 'Estilo de mapa ${style.label}: ${style.description}',
                  child: ListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: currentStyle == style
                            ? AppTheme.accentTeal.withValues(alpha: 0.15)
                            : (isDark
                                  ? Colors.white10
                                  : Colors.black.withValues(alpha: 0.05)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        style.icon,
                        color: currentStyle == style
                            ? AppTheme.accentTeal
                            : null,
                      ),
                    ),
                    title: Text(
                      style.label,
                      style: TextStyle(
                        fontWeight: currentStyle == style
                            ? FontWeight.bold
                            : FontWeight.w600,
                        color: currentStyle == style
                            ? AppTheme.accentTeal
                            : null,
                      ),
                    ),
                    subtitle: Text(
                      style.description,
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: currentStyle == style
                        ? const Icon(
                            Icons.check_circle,
                            color: AppTheme.accentTeal,
                          )
                        : null,
                    onTap: () {
                      Navigator.pop(ctx);
                      onLayerStyleChanged(style);
                    },
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
