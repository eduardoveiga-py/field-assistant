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

  static double lon2pixelX(double lon, num z) =>
      (lon + 180.0) / 360.0 * (tileSize * math.pow(2.0, z));

  static double lat2pixelY(double lat, num z) {
    final latRad = lat.clamp(-maxLatitude, maxLatitude) * math.pi / 180.0;
    final sinLat = math.sin(latRad).clamp(-0.999999, 0.999999);
    return (0.5 - math.log((1.0 + sinLat) / (1.0 - sinLat)) / (4.0 * math.pi)) *
        (tileSize * math.pow(2.0, z));
  }

  static double pixelX2lon(double px, num z) =>
      ((px / (tileSize * math.pow(2.0, z))) * 360.0 - 180.0).clamp(
        -180.0,
        180.0,
      );

  static double pixelY2lat(double py, num z) {
    final n = math.pi - (2.0 * math.pi * py) / (tileSize * math.pow(2.0, z));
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
    int maxZoom = 18,
    double paddingFactor = 0.84,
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

  /// Calcula o zoom contínuo (fracionário) ideal para enquadrar o território ocupando
  /// ~86% da viewport sem desperdiçar bordas nem cortar marcadores/polígonos.
  static double chooseContinuousFitZoom({
    required HourglassGeoBounds bounds,
    required double viewportWidth,
    required double viewportHeight,
    double minZoom = 10.5,
    double maxZoom = 18.0,
    double singlePointZoom = 17.5,
    double paddingFactor = 0.86,
  }) {
    final effW = math.max(120.0, viewportWidth) * paddingFactor;
    final effH = math.max(100.0, viewportHeight) * paddingFactor;

    final dx0 = (lon2pixelX(bounds.maxLon, 0) - lon2pixelX(bounds.minLon, 0))
        .abs();
    final dy0 = (lat2pixelY(bounds.minLat, 0) - lat2pixelY(bounds.maxLat, 0))
        .abs();

    if (dx0 < 1e-7 && dy0 < 1e-7) {
      return singlePointZoom.clamp(minZoom, maxZoom);
    }

    final zx = dx0 > 1e-9 ? math.log(effW / dx0) / math.ln2 : maxZoom;
    final zy = dy0 > 1e-9 ? math.log(effH / dy0) / math.ln2 : maxZoom;
    return math.min(zx, zy).clamp(minZoom, maxZoom).toDouble();
  }

  /// Seleciona o nível de tile inteiro ideal para garantir detalhes e nomes de ruas
  /// (`Z18`/`Z19` em escala urbana) respeitando um teto máximo de tiles por quadro.
  static int chooseDetailTileZoom({
    required double effectiveZoom,
    required double originPx,
    required double originPy,
    required double viewportWidth,
    required double viewportHeight,
    bool preferStreetDetail = true,
    int minTileZoom = 11,
    int maxTileZoom = 19,
    int maxTileCount = 84,
  }) {
    var desired = effectiveZoom.ceil();
    if (preferStreetDetail && effectiveZoom >= 14.8) {
      if (effectiveZoom >= 17.2) {
        desired = math.max(desired, 19);
      } else if (effectiveZoom >= 15.5) {
        desired = math.max(desired, 18);
      } else {
        desired = math.max(desired, 17);
      }
    }
    desired = desired.clamp(minTileZoom, maxTileZoom);

    for (var z = desired; z >= minTileZoom; z--) {
      final scale = math.pow(2.0, effectiveZoom - z).toDouble();
      final drawTileSize = tileSize * scale;
      if (drawTileSize <= 12) continue;
      final maxIdx = (1 << z) - 1;
      final minTx = (originPx / drawTileSize).floor().clamp(0, maxIdx);
      final maxTx = ((originPx + viewportWidth) / drawTileSize).floor().clamp(
        0,
        maxIdx,
      );
      final minTy = (originPy / drawTileSize).floor().clamp(0, maxIdx);
      final maxTy = ((originPy + viewportHeight) / drawTileSize).floor().clamp(
        0,
        maxIdx,
      );
      final count = (maxTx - minTx + 1) * (maxTy - minTy + 1);
      if (count <= maxTileCount || z == minTileZoom) {
        return z;
      }
    }
    return minTileZoom;
  }

  /// Presets de distância da régua de escala suportados na UI e na exportação PDF.
  static const List<int> scaleDistancePresets = <int>[
    50,
    100,
    150,
    200,
    400,
    800,
  ];

  /// Calcula o zoom contínuo necessário para que a barra de escala (~[barWidthPx] px)
  /// represente aproximadamente [distanceMeters] na [latitude] informada.
  static double zoomForScaleDistance({
    required double latitude,
    required int distanceMeters,
    double barWidthPx = 75.0,
    double minZoom = 9.5,
    double maxZoom = 18.5,
  }) {
    final clampedDist = distanceMeters.clamp(25, 10000);
    final targetMpp = clampedDist / math.max(24.0, barWidthPx);
    final latRad = latitude.clamp(-85.0, 85.0) * math.pi / 180.0;
    final ratio = (156543.03392 * math.cos(latRad)) / targetMpp;
    final rawZ = math.log(math.max(1.0, ratio)) / math.ln2;
    return rawZ.clamp(minZoom, maxZoom).toDouble();
  }

  /// Metros por pixel/ponto Mercator na latitude e zoom dados (para barra de escala).
  static double metersPerPixel(
    double latitude,
    num zoom, {
    double scale = 1.0,
  }) {
    final latRad = latitude.clamp(-85.0, 85.0) * math.pi / 180.0;
    final effScale = scale > 0.01 ? scale : 1.0;
    return (156543.03392 * math.cos(latRad) / math.pow(2.0, zoom)) / effScale;
  }

  /// Escolhe comprimento agradável (10 m .. 50 km) para a régua de escala visual.
  static ({int meters, double pixelWidth, String label}) chooseScaleBar({
    required double latitude,
    required num zoom,
    double scale = 1.0,
    double minWidth = 36.0,
    double maxWidth = 115.0,
  }) {
    const thresholds = [
      10,
      20,
      50,
      100,
      150,
      200,
      400,
      500,
      800,
      1000,
      2000,
      5000,
      10000,
      20000,
      50000,
    ];
    final mpp = metersPerPixel(latitude, zoom, scale: scale);
    final targetCenterPx = (minWidth + maxWidth) / 2.0;
    var selected = 200;
    var bestDelta = double.infinity;
    for (final t in thresholds) {
      final px = t / mpp;
      if (px >= minWidth && px <= maxWidth) {
        final delta = (px - targetCenterPx).abs();
        if (delta < bestDelta) {
          bestDelta = delta;
          selected = t;
        }
      }
    }
    final width = (selected / mpp).clamp(minWidth, maxWidth + 15);
    final label = selected >= 1000 ? '${selected ~/ 1000} km' : '$selected m';
    return (meters: selected, pixelWidth: width, label: label);
  }

  /// Separa visualmente pinos que estejam sobrepostos na mesma coordenada (ou < [minSpacing]),
  /// preservando o ponto geográfico real para desenho de haste guia.
  static List<
    ({
      HourglassTerritoryAddress address,
      int displayNumber,
      double x,
      double y,
      double pinX,
      double pinY,
      bool isDisplaced,
    })
  >
  layoutAddressPins({
    required List<HourglassTerritoryAddress> allSortedAddresses,
    required ({double x, double y}) Function(double lat, double lon) project,
    double minSpacing = 14.0,
    double maxX = 10000.0,
    double maxY = 10000.0,
    double edgeMargin = 8.0,
  }) {
    final placed =
        <
          ({
            HourglassTerritoryAddress address,
            int displayNumber,
            double x,
            double y,
            double pinX,
            double pinY,
            bool isDisplaced,
          })
        >[];

    for (var i = 0; i < allSortedAddresses.length; i++) {
      final a = allSortedAddresses[i];
      if (a.hideOnMap ||
          a.latitude == null ||
          a.longitude == null ||
          (a.latitude == 0 && a.longitude == 0) ||
          a.latitude!.abs() > 90 ||
          a.longitude!.abs() > 180) {
        continue;
      }
      final raw = project(a.latitude!, a.longitude!);
      final baseX = raw.x
          .clamp(edgeMargin, math.max(edgeMargin, maxX - edgeMargin))
          .toDouble();
      final baseY = raw.y
          .clamp(edgeMargin, math.max(edgeMargin, maxY - edgeMargin))
          .toDouble();

      var candidateX = baseX;
      var candidateY = baseY;
      var displaced = false;

      bool overlaps(double cx, double cy) {
        for (final p in placed) {
          final dx = p.pinX - cx;
          final dy = p.pinY - cy;
          if ((dx * dx + dy * dy) < minSpacing * minSpacing) return true;
        }
        return false;
      }

      if (overlaps(candidateX, candidateY)) {
        // Espiral determinística curta ao redor do ponto real
        for (var step = 1; step <= 18; step++) {
          final ring = ((step - 1) ~/ 6) + 1;
          final angle = step * 1.04719755 + (ring * 0.45);
          final radius = minSpacing * (0.95 + 0.55 * (ring - 1));
          final tx = (baseX + radius * math.cos(angle))
              .clamp(edgeMargin, math.max(edgeMargin, maxX - edgeMargin))
              .toDouble();
          final ty = (baseY + radius * math.sin(angle))
              .clamp(edgeMargin, math.max(edgeMargin, maxY - edgeMargin))
              .toDouble();
          if (!overlaps(tx, ty)) {
            candidateX = tx;
            candidateY = ty;
            displaced = true;
            break;
          }
        }
      }

      placed.add((
        address: a,
        displayNumber: i + 1,
        x: baseX,
        y: baseY,
        pinX: candidateX,
        pinY: candidateY,
        isDisplaced: displaced,
      ));
    }
    return placed;
  }
}
