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

  static void setPointerEventsEnabled(bool enabled) =>
      impl.setGoogleMapsWebPointerEventsEnabled(enabled);

  /// Executa [action] (ex.: `showDialog`) com escudo de ponteiro sobre Google Maps Web.
  static Future<T?> runWithPointerShield<T>(
    Future<T?> Function() action,
  ) async {
    setPointerEventsEnabled(false);
    try {
      return await action();
    } finally {
      setPointerEventsEnabled(true);
    }
  }
}
