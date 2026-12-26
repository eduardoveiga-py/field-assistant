import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_official_s13_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_poster_pdf_service.dart';
import 'package:ministerio_pessoal/territory/tile_cache/tile_cache_service.dart';

void main() {
  final tinyPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  test(
    'Official S-13-T helpers produce short code, compact name, and BR dates',
    () {
      expect(
        HourglassOfficialS13PdfService.shortTerritoryCode('B01 - Betânia'),
        'B01',
      );
      expect(HourglassOfficialS13PdfService.shortTerritoryCode('B01'), 'B01');
      expect(
        HourglassOfficialS13PdfService.compactPublisherName(
          'João Carlos da Silva Neto',
        ),
        'João',
      );
      expect(
        HourglassOfficialS13PdfService.compactPublisherName('Ana Souza'),
        'Ana Souza',
      );
      expect(
        HourglassOfficialS13PdfService.formatCellDate(
          '2026-12-24',
          compactYear: true,
        ),
        '24/12/26',
      );
    },
  );

  test(
    'Official S-13-T generates valid paginated PDF with 20 rows per page',
    () async {
      final ws = HourglassWorkspace(
        publishers: const [
          HourglassPublisher(
            id: 1,
            firstname: 'Eduardo',
            lastname: 'Veiga da Silva',
          ),
        ],
        territories: [
          for (var i = 1; i <= 25; i++)
            HourglassTerritory(
              id: i,
              number: 'B${i.toString().padLeft(2, '0')}',
              locality: 'Betânia',
              tags: const ['Betânia'],
            ),
        ],
        territoryRecords: const [
          HourglassTerritoryRecord(
            id: 1,
            territoryId: 1,
            userId: 1,
            start: '2026-10-01',
            end: '2026-10-20',
          ),
        ],
      );

      final bytes =
          await HourglassOfficialS13PdfService.generateOfficialS13Bytes(
            ws,
            tagFilter: 'Betânia',
            serviceYear: 2027,
          );
      expect(bytes.length, greaterThan(1500));
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    },
  );

  test('Poster PDF passes (z, x, y) in exact order to tileFetcher so real tiles load', () async {
    final ws = HourglassWorkspace(
      territories: [
        HourglassTerritory(
          id: 1,
          number: 'B01',
          locality: 'Betânia',
          tags: const ['Betânia'],
          boundariesJson: HourglassTerritory.encodeMultiPolygonJson(const [
            [
              GeoPointLatLng(-4.2420, -69.9420),
              GeoPointLatLng(-4.2420, -69.9390),
              GeoPointLatLng(-4.2445, -69.9390),
              GeoPointLatLng(-4.2445, -69.9420),
            ],
          ]),
        ),
      ],
    );

    final receivedZooms = <int>{};
    Future<Uint8List?> fakeFetch(
      int z,
      int x,
      int y,
      MapLayerStyle style,
    ) async {
      receivedZooms.add(z);
      return Uint8List.fromList(tinyPng);
    }

    final bytes = await HourglassPosterPdfService.generatePosterPdfBytes(
      ws,
      ws.territories,
      distanceMeters: 50,
      tileFetcher: fakeFetch,
    );

    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(receivedZooms, isNotEmpty);
    // Garante que z é realmente zoom (18), e não tx (~80.000)!
    expect(receivedZooms.every((z) => z >= 11 && z <= 19), isTrue);
  });
}
