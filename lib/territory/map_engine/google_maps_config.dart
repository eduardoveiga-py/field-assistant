import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// Configuração segura em tempo de compilação para uso integrado do Google Maps
/// e resolução de capacidade de mapas nativos por plataforma.
class GoogleMapsConfig {
  const GoogleMapsConfig._();

  /// Chave injetada exclusivamente via `--dart-define=GOOGLE_MAPS_API_KEY=...`
  /// nos pipelines de build (nunca persistida em código-fonte).
  static const String apiKey = String.fromEnvironment(
    'GOOGLE_MAPS_API_KEY',
    defaultValue: '',
  );

  /// Retorna `true` se uma chave de API válida estiver configurada para o build atual.
  static bool isApiKeyConfiguredFor({String? overrideKey}) {
    final trimmed = (overrideKey ?? apiKey).trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.contains('YOUR_') || trimmed.contains('REPLACE_')) {
      return false;
    }
    return true;
  }

  /// Indica se a plataforma suporta `apple_maps_flutter` (`MapKit` nativo).
  static bool isAppleMapsSupported({
    bool? isWebOverride,
    TargetPlatform? targetPlatformOverride,
  }) {
    final onWeb = isWebOverride ?? kIsWeb;
    if (onWeb) return false;
    final platform = targetPlatformOverride ?? defaultTargetPlatform;
    return platform == TargetPlatform.iOS;
  }

  /// Indica se a plataforma possui implementação suportada por `google_maps_flutter`.
  static bool isGoogleMapsSupportedOnPlatform({
    bool? isWebOverride,
    TargetPlatform? targetPlatformOverride,
  }) {
    final onWeb = isWebOverride ?? kIsWeb;
    if (onWeb) return true;
    final platform = targetPlatformOverride ?? defaultTargetPlatform;
    return platform == TargetPlatform.android || platform == TargetPlatform.iOS;
  }

  /// Indica se o Google Maps integrado pode ser instanciado sem falha nativa
  /// (especialmente no iOS onde `GMSServices.provideAPIKey` com chave vazia aborta o processo).
  static bool canUseIntegratedGoogleMaps({
    bool? isWebOverride,
    TargetPlatform? targetPlatformOverride,
    String? overrideKey,
  }) {
    return isGoogleMapsSupportedOnPlatform(
          isWebOverride: isWebOverride,
          targetPlatformOverride: targetPlatformOverride,
        ) &&
        isApiKeyConfiguredFor(overrideKey: overrideKey);
  }
}
