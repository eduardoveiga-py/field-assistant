/// Loader condicional para Google Maps JavaScript API no alvo Web.
///
/// Em plataformas nativas (Android/iOS/Desktop), retorna imediatamente sem
/// dependências de browser.
Future<bool> ensureGoogleMapsWebLoaded(
  String apiKey, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  return true;
}

/// Verifica se o namespace JS do Google Maps está pronto para uso no browser.
bool isGoogleMapsWebScriptReady() => true;

/// Controla `pointer-events` dos containers Web do Google Maps para evitar que
/// `HtmlElementView` intercepte cliques em diálogos/formulários sobrepostos.
void setGoogleMapsWebPointerEventsEnabled(bool enabled) {}
