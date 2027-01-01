import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_map_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_map_projection.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';

bool _rectsOverlap(
  ({double l, double t, double r, double b}) a,
  ({double l, double t, double r, double b}) b, {
  double gap = 0.0,
}) {
  return a.l - gap < b.r &&
      a.r + gap > b.l &&
      a.t - gap < b.b &&
      a.b + gap > b.t;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Conjunto representativo inspirado no território SFC-02 (somente endereços, sem polígono).
  final sfc02Addresses = <HourglassTerritoryAddress>[
    HourglassTerritoryAddress(
      id: 1,
      territoryId: 2,
      sortOrder: 1,
      line1: 'Rua José Alves Garcia, 10',
      latitude: -3.10140,
      longitude: -67.95190,
    ),
    HourglassTerritoryAddress(
      id: 2,
      territoryId: 2,
      sortOrder: 2,
      line1: 'Rua José Alves Garcia, 24',
      latitude: -3.10148,
      longitude: -67.95140,
    ),
    HourglassTerritoryAddress(
      id: 3,
      territoryId: 2,
      sortOrder: 3,
      line1: 'Rua Sifrone, 12',
      latitude: -3.10142,
      longitude: -67.95085,
    ),
    HourglassTerritoryAddress(
      id: 4,
      territoryId: 2,
      sortOrder: 4,
      line1: 'Rua Sifrone, 30',
      latitude: -3.10145,
      longitude: -67.95025,
    ),
    HourglassTerritoryAddress(
      id: 5,
      territoryId: 2,
      sortOrder: 5,
      line1: 'Rua Nossa Senhora da Aparecida, 5',
      latitude: -3.10215,
      longitude: -67.95095,
    ),
    HourglassTerritoryAddress(
      id: 6,
      territoryId: 2,
      sortOrder: 6,
      line1: 'Rua São Pedro, 18',
      latitude: -3.10144,
      longitude: -67.94955,
    ),
    HourglassTerritoryAddress(
      id: 7,
      territoryId: 2,
      sortOrder: 7,
      line1: 'Rua São Pedro, 42',
      latitude: -3.10220,
      longitude: -67.94950,
    ),
    HourglassTerritoryAddress(
      id: 8,
      territoryId: 2,
      sortOrder: 8,
      line1: 'Rua Duque de Caxias, 77',
      latitude: -3.10295,
      longitude: -67.94965,
      dnc: true,
    ),
    HourglassTerritoryAddress(
      id: 9,
      territoryId: 2,
      sortOrder: 9,
      line1: 'Rua Duque de Caxias, 89',
      latitude: -3.10300,
      longitude: -67.94940,
    ),
  ];

  group('HourglassMapPdfService layout & anti-collision', () {
    test('computeEffectivePdfZoom widens point-only territories and honors manual preset', () {
      const mapW = 539.0;
      const mapH = 332.0;
      final bounds = HourglassGeoBounds(
        minLat: sfc02Addresses
            .map((a) => a.latitude!)
            .reduce((a, b) => a < b ? a : b),
        maxLat: sfc02Addresses
            .map((a) => a.latitude!)
            .reduce((a, b) => a > b ? a : b),
        minLon: sfc02Addresses
            .map((a) => a.longitude!)
            .reduce((a, b) => a < b ? a : b),
        maxLon: sfc02Addresses
            .map((a) => a.longitude!)
            .reduce((a, b) => a > b ? a : b),
      );

      final pointOnlyZoom = HourglassMapPdfService.computeEffectivePdfZoom(
        bounds: bounds,
        viewportWidth: mapW,
        viewportHeight: mapH,
        hasPolygons: false,
      );
      expect(pointOnlyZoom, lessThanOrEqualTo(16.9));

      final polyZoom = HourglassMapPdfService.computeEffectivePdfZoom(
        bounds: bounds,
        viewportWidth: mapW,
        viewportHeight: mapH,
        hasPolygons: true,
      );
      expect(pointOnlyZoom, lessThan(polyZoom));

      final manualZoom = HourglassMapPdfService.computeEffectivePdfZoom(
        bounds: bounds,
        viewportWidth: mapW,
        viewportHeight: mapH,
        hasPolygons: false,
        targetDistanceMeters: 50,
      );
      expect(manualZoom, greaterThan(17.5));
    });

    test('pins stay >= 18pt inside canvas and street labels avoid pins, blockedRects, borders, and each other', () {
      const mapW = 539.0;
      const mapH = 332.0;
      final bounds = HourglassGeoBounds(
        minLat: sfc02Addresses
            .map((a) => a.latitude!)
            .reduce((a, b) => a < b ? a : b),
        maxLat: sfc02Addresses
            .map((a) => a.latitude!)
            .reduce((a, b) => a > b ? a : b),
        minLon: sfc02Addresses
            .map((a) => a.longitude!)
            .reduce((a, b) => a < b ? a : b),
        maxLon: sfc02Addresses
            .map((a) => a.longitude!)
            .reduce((a, b) => a > b ? a : b),
      );
      final effectiveZoom = HourglassMapPdfService.computeEffectivePdfZoom(
        bounds: bounds,
        viewportWidth: mapW,
        viewportHeight: mapH,
        hasPolygons: false,
      );
      final centerX = HourglassMapProjection.lon2pixelX(
        bounds.center.longitude,
        effectiveZoom,
      );
      final centerY = HourglassMapProjection.lat2pixelY(
        bounds.center.latitude,
        effectiveZoom,
      );
      ({double x, double y}) project(double lat, double lon) => (
        x:
            mapW / 2.0 +
            (HourglassMapProjection.lon2pixelX(lon, effectiveZoom) - centerX),
        y:
            mapH / 2.0 +
            (HourglassMapProjection.lat2pixelY(lat, effectiveZoom) - centerY),
      );

      final placedPins = HourglassMapProjection.layoutAddressPins(
        allSortedAddresses: sfc02Addresses,
        project: project,
        minSpacing: 16.0,
        maxX: mapW,
        maxY: mapH,
        edgeMargin: 18.0,
      );

      expect(placedPins.length, sfc02Addresses.length);
      for (final p in placedPins) {
        expect(p.pinX, greaterThanOrEqualTo(18.0));
        expect(p.pinX, lessThanOrEqualTo(mapW - 18.0));
        expect(p.pinY, greaterThanOrEqualTo(18.0));
        expect(p.pinY, lessThanOrEqualTo(mapH - 18.0));
      }

      final blockedRects = <({double l, double t, double r, double b})>[
        (l: 220, t: 120, r: 280, b: 140),
        (l: 340, t: 60, r: 410, b: 82),
      ];

      for (final blocks in [
        const <({double l, double t, double r, double b})>[],
        blockedRects,
      ]) {
        final labels = HourglassMapPdfService.computeStreetLabelOverlays(
          placedPins,
          mapW: mapW,
          mapH: mapH,
          blockedRects: blocks,
        );
        expect(labels, isNotEmpty);

        final rects = <({double l, double t, double r, double b})>[];
        for (final sl in labels) {
          final box = HourglassMapPdfService.estimateStreetLabelBox(sl.label);
          final rect = (
            l: sl.left,
            t: sl.top,
            r: sl.left + box.width,
            b: sl.top + box.height,
          );
          expect(rect.l, greaterThanOrEqualTo(6.0));
          expect(rect.t, greaterThanOrEqualTo(6.0));
          expect(rect.r, lessThanOrEqualTo(mapW - 6.0));
          expect(rect.b, lessThanOrEqualTo(mapH - 6.0));

          for (final p in placedPins) {
            expect(
              _rectsOverlap(rect, (
                l: p.pinX - 13.5,
                t: p.pinY - 13.5,
                r: p.pinX + 13.5,
                b: p.pinY + 13.5,
              )),
              isFalse,
              reason: 'Label "${sl.label}" overlapped pin ${p.displayNumber}',
            );
          }

          for (final br in blocks) {
            expect(
              _rectsOverlap(rect, br, gap: 2.0),
              isFalse,
              reason: 'Label "${sl.label}" overlapped blockedRect $br',
            );
          }

          for (final prev in rects) {
            expect(
              _rectsOverlap(rect, prev, gap: 4.0),
              isFalse,
              reason: 'Label "${sl.label}" overlapped another street label',
            );
          }
          rects.add(rect);
        }
      }
    });

    test('street labels allow upper canvas zone (no legacy minimap clamp) and truncate >32 chars', () {
      final pins = [
        (
          address: HourglassTerritoryAddress(
            id: 1,
            territoryId: 1,
            sortOrder: 1,
            line1: 'Avenida Presidente Tancredo de Almeida Neves Filho, 100',
            latitude: -3.1,
            longitude: -67.95,
          ),
          displayNumber: 1,
          x: 220.0,
          y: 36.0,
          pinX: 220.0,
          pinY: 36.0,
          isDisplaced: false,
        ),
      ];

      final labels = HourglassMapPdfService.computeStreetLabelOverlays(
        pins,
        mapW: 539.0,
        mapH: 332.0,
      );
      expect(labels, hasLength(1));
      expect(labels.single.label.length, lessThanOrEqualTo(32));
      expect(labels.single.label.endsWith('…'), isTrue);
      expect(labels.single.top, lessThan(54.0));
    });

    test('generates valid PDF bytes for point-only SFC-02 territory', () async {
      final terr = HourglassTerritory(
        id: 2,
        number: 'SFC-02',
        locality: 'Santo Antônio do Içá',
      );
      final ws = HourglassWorkspace(
        congregation: const HourglassCongregation(name: 'Teste', number: 1),
        territories: [terr],
        territoryAddresses: sfc02Addresses,
      );

      final bytes = await HourglassMapPdfService.generateTerritoryMapPdfBytes(
        ws,
        [terr],
        includeTiles: false,
      );
      expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
    });

    test('generates valid PDF bytes for polygon territory with annotations and regional minimap', () async {
      final terr1 = HourglassTerritory(
        id: 1,
        number: 'C-01',
        locality: 'Centro',
        boundariesJson: HourglassTerritory.encodeMultiPolygonJson([
          const [
            GeoPointLatLng(-3.104, -67.953),
            GeoPointLatLng(-3.104, -67.949),
            GeoPointLatLng(-3.101, -67.949),
            GeoPointLatLng(-3.101, -67.953),
          ],
        ]),
        annotationsJson: HourglassTerritory.encodeAnnotationsJson(const [
          HourglassMapAnnotation(
            label: 'Escola Municipal',
            point: GeoPointLatLng(-3.1025, -67.951),
            hgType: 1,
          ),
          HourglassMapAnnotation(
            label: 'Portão Fechado',
            point: GeoPointLatLng(-3.1026, -67.9508),
            hgType: 2,
          ),
        ]),
      );
      final terr2 = HourglassTerritory(
        id: 2,
        number: 'C-02',
        locality: 'Centro',
        boundariesJson: HourglassTerritory.encodeMultiPolygonJson([
          const [
            GeoPointLatLng(-3.108, -67.953),
            GeoPointLatLng(-3.108, -67.949),
            GeoPointLatLng(-3.105, -67.949),
            GeoPointLatLng(-3.105, -67.953),
          ],
        ]),
      );
      final ws = HourglassWorkspace(
        congregation: const HourglassCongregation(name: 'Teste', number: 1),
        territories: [terr1, terr2],
        territoryAddresses: [
          HourglassTerritoryAddress(
            id: 10,
            territoryId: 1,
            sortOrder: 1,
            line1: 'Rua Central, 15',
            latitude: -3.1024,
            longitude: -67.9511,
          ),
        ],
      );

      final bytes = await HourglassMapPdfService.generateTerritoryMapPdfBytes(
        ws,
        [terr1],
        includeTiles: false,
      );
      expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
    });
  });
}
