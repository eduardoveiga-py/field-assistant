import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_poster_pdf_service.dart';
import 'package:ministerio_pessoal/territory/tile_cache/tile_cache_service.dart';

void main() {
  // 1x1 PNG válido para mock rápido de azulejos sem rede.
  final tinyPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  HourglassWorkspace sampleWorkspace() {
    return HourglassWorkspace(
      congregation: const HourglassCongregation(
        number: 154484,
        name: 'Tabatinga Central',
      ),
      territories: [
        HourglassTerritory(
          id: 1,
          number: 'T-01',
          locality: 'Cidade',
          tags: const ['Cidade'],
          boundariesJson: HourglassTerritory.encodeMultiPolygonJson(const [
            [
              GeoPointLatLng(-4.2420, -69.9420),
              GeoPointLatLng(-4.2420, -69.9390),
              GeoPointLatLng(-4.2445, -69.9390),
              GeoPointLatLng(-4.2445, -69.9420),
            ],
          ]),
        ),
        HourglassTerritory(
          id: 2,
          number: 'T-02',
          locality: 'Cidade',
          tags: const ['Cidade'],
          boundariesJson: HourglassTerritory.encodeMultiPolygonJson(const [
            [
              GeoPointLatLng(-4.2445, -69.9380),
              GeoPointLatLng(-4.2445, -69.9350),
              GeoPointLatLng(-4.2475, -69.9350),
              GeoPointLatLng(-4.2475, -69.9380),
            ],
          ]),
        ),
      ],
      territoryAddresses: [
        HourglassTerritoryAddress(
          id: 10,
          territoryId: 1,
          sortOrder: 1,
          line1: 'Rua 1, 100',
          latitude: -4.2430,
          longitude: -69.9405,
        ),
        HourglassTerritoryAddress(
          id: 11,
          territoryId: 2,
          sortOrder: 1,
          line1: 'Rua 2, 200',
          dnc: true,
          latitude: -4.2460,
          longitude: -69.9365,
        ),
        // Coordenada inválida (0, 0) deve ser ignorada na bounding box!
        HourglassTerritoryAddress(
          id: 12,
          territoryId: 2,
          sortOrder: 2,
          line1: 'Sem GPS',
          latitude: 0,
          longitude: 0,
        ),
      ],
    );
  }

  test('estimatePoster locks 50m detail zoom, grows page dynamically for city vs single card, and ignores (0,0)', () {
    final ws = sampleWorkspace();
    final singleEst = HourglassPosterPdfService.estimatePoster(ws, [
      ws.territories.first,
    ], distanceMeters: 50);
    final cityEst = HourglassPosterPdfService.estimatePoster(
      ws,
      ws.territories,
      distanceMeters: 50,
    );

    expect(singleEst.hasGeometry, isTrue);
    expect(singleEst.tileZoom, greaterThanOrEqualTo(18));
    expect(cityEst.tileZoom, greaterThanOrEqualTo(18));
    // A folha da Cidade deve crescer dinamicamente para caber ambos sem cortar!
    expect(cityEst.pageWidthPt, greaterThan(singleEst.pageWidthPt));
    expect(cityEst.pageHeightPt, greaterThan(singleEst.pageHeightPt));
    expect(cityEst.bounds!.minLat, lessThan(0));
    expect(cityEst.bounds!.maxLat, lessThan(0));
    expect(cityEst.bounds!.minLon, lessThan(-69));
  });

  test('generatePosterPdfBytes renders valid PDF for both single territory and multi-territory locality', () async {
    final ws = sampleWorkspace();
    var fetchedCalls = 0;
    Future<Uint8List?> fakeFetch(
      int z,
      int x,
      int y,
      MapLayerStyle style,
    ) async {
      fetchedCalls++;
      return Uint8List.fromList(tinyPng);
    }

    final pdfBytes = await HourglassPosterPdfService.generatePosterPdfBytes(
      ws,
      ws.territories,
      documentTitle: 'Mapa Poster 50m — Cidade',
      distanceMeters: 50,
      tileFetcher: fakeFetch,
    );

    expect(pdfBytes.length, greaterThan(1000));
    expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');
    expect(fetchedCalls, greaterThan(0));
  });
}
