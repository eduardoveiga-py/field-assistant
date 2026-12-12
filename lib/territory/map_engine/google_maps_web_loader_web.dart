import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

Completer<bool>? _inFlightLoad;

/// Verifica se `window.google.maps.Map` já está carregado e pronto para `GoogleMap`.
bool isGoogleMapsWebScriptReady() {
  try {
    final google = web.window.getProperty<JSAny?>('google'.toJS);
    if (google == null || !google.isA<JSObject>()) return false;
    final maps = (google as JSObject).getProperty<JSAny?>('maps'.toJS);
    if (maps == null || !maps.isA<JSObject>()) return false;
    final mapCtor = (maps as JSObject).getProperty<JSAny?>('Map'.toJS);
    return mapCtor != null && !mapCtor.isUndefinedOrNull;
  } catch (_) {
    return false;
  }
}

/// Carrega sob demanda a Google Maps JavaScript API sem bloquear a inicialização
/// offline do PWA e com proteção de timeout/falha de rede.
Future<bool> ensureGoogleMapsWebLoaded(
  String apiKey, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final trimmed = apiKey.trim();
  if (trimmed.isEmpty) return false;
  if (isGoogleMapsWebScriptReady()) return true;

  if (_inFlightLoad != null) {
    return _inFlightLoad!.future;
  }

  final completer = Completer<bool>();
  _inFlightLoad = completer;

  void finish(bool ok) {
    if (!completer.isCompleted) {
      completer.complete(ok);
    }
    _inFlightLoad = null;
  }

  try {
    const scriptElementId = 'fa-google-maps-js-sdk';
    final existing = web.document.getElementById(scriptElementId);
    if (existing != null) {
      existing.remove();
    }

    final script =
        web.document.createElement('script') as web.HTMLScriptElement;
    script.id = scriptElementId;
    script.type = 'text/javascript';
    script.async = true;
    script.defer = true;
    script.src =
        'https://maps.googleapis.com/maps/api/js?key=${Uri.encodeQueryComponent(trimmed)}';

    final timer = Timer(timeout, () {
      finish(isGoogleMapsWebScriptReady());
    });

    script.onLoad.first.then((_) {
      timer.cancel();
      finish(isGoogleMapsWebScriptReady());
    });
    script.onError.first.then((_) {
      timer.cancel();
      finish(false);
    });

    final parent = web.document.head ?? web.document.documentElement;
    if (parent == null) {
      timer.cancel();
      finish(false);
    } else {
      parent.appendChild(script);
    }
  } catch (_) {
    finish(false);
  }

  return completer.future;
}

/// Desativa/reativa `pointer-events` sobre containers nativos do Google Maps Web
/// (`HtmlElementView` / `.gm-style`) enquanto modais Flutter estiverem abertos.
void setGoogleMapsWebPointerEventsEnabled(bool enabled) {
  try {
    final pointerValue = enabled ? 'auto' : 'none';
    final selectors = ['flt-platform-view', '.gm-style'];
    for (final selector in selectors) {
      final nodes = web.document.querySelectorAll(selector);
      for (int i = 0; i < nodes.length; i++) {
        final node = nodes.item(i);
        if (node != null && node.isA<web.HTMLElement>()) {
          (node as web.HTMLElement).style.pointerEvents = pointerValue;
        }
      }
    }
  } catch (_) {}
}
