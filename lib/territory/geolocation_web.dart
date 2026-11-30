import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../core/app_logger.dart';
import 'geolocation_types.dart';

Future<GeolocationResult> _requestBrowserPosition(
  web.Geolocation geolocation,
  web.PositionOptions options,
  Duration timeoutDuration,
) {
  final completer = Completer<GeolocationResult>();
  try {
    geolocation.getCurrentPosition(
      (web.GeolocationPosition pos) {
        if (!completer.isCompleted) {
          final lat = pos.coords.latitude.toDouble();
          final lng = pos.coords.longitude.toDouble();
          if (lat.isFinite && lng.isFinite) {
            completer.complete(
              GeolocationResult(
                status: GeolocationStatus.success,
                coordinates: (latitude: lat, longitude: lng),
              ),
            );
          } else {
            completer.complete(
              const GeolocationResult(
                status: GeolocationStatus.unavailableOrTimeout,
              ),
            );
          }
        }
      }.toJS,
      (web.GeolocationPositionError err) {
        AppLogger.warning(
          'Geolocalização Web retornou erro (code=${err.code}): ${err.message}',
        );
        if (!completer.isCompleted) {
          final status = switch (err.code) {
            1 => GeolocationStatus.permissionDenied,
            2 => GeolocationStatus.serviceDisabled,
            _ => GeolocationStatus.unavailableOrTimeout,
          };
          completer.complete(GeolocationResult(status: status));
        }
      }.toJS,
      options,
    );
  } catch (e, st) {
    AppLogger.warning('Falha ao invocar navigator.geolocation na Web', e, st);
    return Future.value(
      const GeolocationResult(status: GeolocationStatus.unsupportedPlatform),
    );
  }
  return completer.future.timeout(
    timeoutDuration,
    onTimeout: () =>
        const GeolocationResult(status: GeolocationStatus.unavailableOrTimeout),
  );
}

Future<GeolocationResult> getPlatformCoordinates() async {
  try {
    if (!web.window.isSecureContext) {
      AppLogger.warning(
        'Geolocalização Web bloqueada: contexto não seguro (use HTTPS ou localhost).',
      );
      return const GeolocationResult(status: GeolocationStatus.serviceDisabled);
    }

    final geolocation = web.window.navigator.geolocation;

    // Estágio 1: alta precisão (GPS/Wi-Fi) aceitando cache recente de até 60s.
    final highAccuracyResult = await _requestBrowserPosition(
      geolocation,
      web.PositionOptions(
        enableHighAccuracy: true,
        timeout: 6000,
        maximumAge: 60000,
      ),
      const Duration(seconds: 7),
    );
    if (highAccuracyResult.isSuccess ||
        highAccuracyResult.status == GeolocationStatus.permissionDenied) {
      return highAccuracyResult;
    }

    // Estágio 2: fallback de localização por rede/IP/cache estendido (5 min).
    return await _requestBrowserPosition(
      geolocation,
      web.PositionOptions(
        enableHighAccuracy: false,
        timeout: 8000,
        maximumAge: 300000,
      ),
      const Duration(seconds: 9),
    );
  } catch (e, st) {
    AppLogger.warning('Falha ao obter geolocalização na Web PWA', e, st);
    return const GeolocationResult(
      status: GeolocationStatus.unsupportedPlatform,
    );
  }
}

Future<GeoCoordinates?> getBrowserCoordinates() async {
  final res = await getPlatformCoordinates();
  return res.coordinates;
}

Future<bool> openPlatformLocationSettings() async => false;
