import 'dart:math' as math;

import 'hourglass_models.dart';

/// Projeção cartográfica Web Mercator compartilhada entre o mapa interativo na UI
/// e o gerador vetorial de PDF de mapas GeoJSON (garante alinhamento exato entre tiles e polígonos).
class HourglassMapProjection {
  HourglassMapProjection._();

  static const double tileSize = 256.0;
  static const double maxLatitude = 85.05112878;

  static int lon2tileX(double lon, int z) {
    final maxIdx = (1 << z) - 1;
    final raw = ((lon + 180.0) / 360.0 * (1 << z)).floor();
    return raw.clamp(0, maxIdx);
  }

  static int lat2tileY(double lat, int z) {
    final maxIdx = (1 << z) - 1;
    final latRad = lat.clamp(-maxLatitude, maxLatitude) * math.pi / 180.0;
    final raw =
        ((1.0 - math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) /
                2.0 *
                (1 << z))
            .floor();
    return raw.clamp(0, maxIdx);
  }

  static double lon2pixelX(double lon, int z) =>
      (lon + 180.0) / 360.0 * (tileSize * (1 << z));

  static double lat2pixelY(double lat, int z) {
    final latRad = lat.clamp(-maxLatitude, maxLatitude) * math.pi / 180.0;
    final sinLat = math.sin(latRad).clamp(-0.999999, 0.999999);
    return (0.5 - math.log((1.0 + sinLat) / (1.0 - sinLat)) / (4.0 * math.pi)) *
        (tileSize * (1 << z));
  }

  static double pixelX2lon(double px, int z) =>
      ((px / (tileSize * (1 << z))) * 360.0 - 180.0).clamp(-180.0, 180.0);

  static double pixelY2lat(double py, int z) {
    final n = math.pi - (2.0 * math.pi * py) / (tileSize * (1 << z));
    final deg = 180.0 / math.pi * math.atan(0.5 * (math.exp(n) - math.exp(-n)));
    return deg.clamp(-maxLatitude, maxLatitude);
  }

  /// Seleciona o maior zoom inteiro em `[minZoom, maxZoom]` que enquadra toda a
  /// bounding box com margem de respiro na viewport em pixels/pt informada.
  static int chooseFitZoom({
    required HourglassGeoBounds bounds,
    required double viewportWidth,
    required double viewportHeight,
    int minZoom = 11,
    int maxZoom = 17,
    double paddingFactor = 0.78,
  }) {
    final effW = math.max(120.0, viewportWidth) * paddingFactor;
    final effH = math.max(100.0, viewportHeight) * paddingFactor;
    for (var z = maxZoom; z >= minZoom; z--) {
      final minPx = lon2pixelX(bounds.minLon, z);
      final maxPx = lon2pixelX(bounds.maxLon, z);
      final minPy = lat2pixelY(bounds.maxLat, z);
      final maxPy = lat2pixelY(bounds.minLat, z);
      final spanX = (maxPx - minPx).abs();
      final spanY = (maxPy - minPy).abs();
      if (spanX <= effW && spanY <= effH) {
        return z;
      }
    }
    return minZoom;
  }

  /// Metros por pixel/ponto Mercator na latitude e zoom dados (para barra de escala).
  static double metersPerPixel(
    double latitude,
    int zoom, {
    double scale = 1.0,
  }) {
    final latRad = latitude.clamp(-85.0, 85.0) * math.pi / 180.0;
    final effScale = scale > 0.01 ? scale : 1.0;
    return (156543.03392 * math.cos(latRad) / math.pow(2, zoom)) / effScale;
  }

  /// Escolhe comprimento agradável (10 m .. 50 km) para a régua de escala visual.
  static ({int meters, double pixelWidth, String label}) chooseScaleBar({
    required double latitude,
    required int zoom,
    double scale = 1.0,
    double minWidth = 36.0,
    double maxWidth = 115.0,
  }) {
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
    final mpp = metersPerPixel(latitude, zoom, scale: scale);
    var selected = 200;
    for (final t in thresholds) {
      final px = t / mpp;
      if (px >= minWidth && px <= maxWidth) {
        selected = t;
        break;
      }
    }
    final width = (selected / mpp).clamp(minWidth, maxWidth + 15);
    final label = selected >= 1000 ? '${selected ~/ 1000} km' : '$selected m';
    return (meters: selected, pixelWidth: width, label: label);
  }
}
