import 'google_maps_web_loader_stub.dart'
    if (dart.library.js_interop) 'google_maps_web_loader_web.dart'
    as impl;

/// Garante o carregamento dinâmico do SDK Web do Google Maps apenas sob demanda.
class GoogleMapsWebLoader {
  const GoogleMapsWebLoader._();

  static bool isReady() => impl.isGoogleMapsWebScriptReady();

  static Future<bool> ensureLoaded(
    String apiKey, {
    Duration timeout = const Duration(seconds: 8),
  }) => impl.ensureGoogleMapsWebLoaded(apiKey, timeout: timeout);
}
