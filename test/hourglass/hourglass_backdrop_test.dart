import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_backdrop_importer.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_map_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_port_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_poster_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_repository.dart';

Uint8List _buildSampleKmz() {
  const kml = '''<?xml version="1.0" encoding="UTF-8"?>
<kml xmlns="http://www.opengis.net/kml/2.2">
  <Document>
    <Style id="poly-0288D1-normal">
      <LineStyle><color>ffd18802</color><width>2</width></LineStyle>
      <PolyStyle><color>4dd18802</color></PolyStyle>
    </Style>
    <StyleMap id="poly-0288D1">
      <Pair><key>normal</key><styleUrl>#poly-0288D1-normal</styleUrl></Pair>
    </StyleMap>
    <Placemark>
      <name>Centro</name>
      <styleUrl>#poly-0288D1</styleUrl>
      <Polygon>
        <outerBoundaryIs>
          <LinearRing>
            <coordinates>
              -67.950,-3.105,0 -67.945,-3.105,0 -67.945,-3.100,0 -67.950,-3.100,0 -67.950,-3.105,0
            </coordinates>
          </LinearRing>
        </outerBoundaryIs>
      </Polygon>
    </Placemark>
    <Placemark>
      <name>São Francisco</name>
      <Polygon>
        <outerBoundaryIs>
          <LinearRing>
            <coordinates>
              -67.955,-3.105,0 -67.950,-3.105,0 -67.950,-3.100,0 -67.955,-3.100,0 -67.955,-3.105,0
            </coordinates>
          </LinearRing>
        </outerBoundaryIs>
      </Polygon>
    </Placemark>
  </Document>
</kml>''';
  final archive = Archive()
    ..addFile(
      ArchiveFile('doc.kml', utf8.encode(kml).length, utf8.encode(kml)),
    );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('kmlColorToRgbHex converts KML AABBGGRR to CSS #RRGGBB', () {
    expect(HourglassBackdropImporter.kmlColorToRgbHex('4dd18802'), '#0288D1');
    expect(HourglassBackdropImporter.kmlColorToRgbHex('ff00d6ff'), '#FFD600');
    expect(HourglassBackdropImporter.kmlColorToRgbHex('4d5b18c2'), '#C2185B');
  });

  test(
    'importBytes extracts polygons and resolved StyleMap colors from KMZ',
    () {
      final res = HourglassBackdropImporter.importBytes(
        bytes: _buildSampleKmz(),
        fileName: 'Bairros.kmz',
      );
      expect(res.sourceFormat, 'KMZ');
      expect(res.polygons.length, 2);
      expect(res.polygons[0].name, 'Centro');
      expect(res.polygons[0].colorHex, '#0288D1');
      expect(res.polygons[0].rings.first.length, 4);
      expect(res.polygons[1].name, 'São Francisco');
      expect(res.polygons[1].rings.first.length, 4);
    },
  );

  test('importBytes parses GeoJSON FeatureCollection polygons', () {
    final geo = jsonEncode({
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'properties': {'name': 'Campina', 'fill': '#9C27B0'},
          'geometry': {
            'type': 'Polygon',
            'coordinates': [
              [
                [-67.95, -3.10],
                [-67.94, -3.10],
                [-67.94, -3.09],
                [-67.95, -3.09],
                [-67.95, -3.10],
              ],
            ],
          },
        },
      ],
    });
    final res = HourglassBackdropImporter.importBytes(
      bytes: Uint8List.fromList(utf8.encode(geo)),
      fileName: 'bairros.geojson',
    );
    expect(res.sourceFormat, 'GeoJSON');
    expect(res.polygons.single.name, 'Campina');
    expect(res.polygons.single.colorHex, '#9C27B0');
  });

  test('repository persists backdrops without modifying territories or S-13, and merge preserves them', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = HourglassRepository(db: db);

    final imported = HourglassBackdropImporter.importBytes(
      bytes: _buildSampleKmz(),
      fileName: 'Bairros.kmz',
    );
    await repo.saveBackdropPolygons(
      imported.polygons,
      settings: const HourglassBackdropSettings(
        enabled: true,
        showLabels: true,
        fillOpacity: 0.22,
      ),
    );

    final ws = await repo.loadWorkspace();
    expect(ws.territories, isEmpty);
    expect(ws.territoryRecords, isEmpty);
    expect(ws.backdropPolygons.length, 2);
    expect(ws.effectiveBackdropPolygons.length, 2);
    expect(ws.backdropSettings.fillOpacity, closeTo(0.22, 0.001));

    // Re-importação do Hourglass sem bairros NÃO apaga a camada de fundo
    final merged = HourglassPortService.mergeWorkspaces(
      ws,
      const HourglassWorkspace(),
    );
    expect(merged.backdropPolygons.length, 2);
    expect(merged.backdropSettings.fillOpacity, closeTo(0.22, 0.001));

    await repo.clearBackdropPolygons();
    final cleared = await repo.loadWorkspace();
    expect(cleared.backdropPolygons, isEmpty);
  });

  test(
    'Poster PDF and card PDF generate valid PDF bytes with backdrop polygons',
    () async {
      final imported = HourglassBackdropImporter.importBytes(
        bytes: _buildSampleKmz(),
        fileName: 'Bairros.kmz',
      );
      final terr = HourglassTerritory(
        id: 1,
        number: 'C01',
        locality: 'Cidade',
        boundariesJson: HourglassTerritory.encodeMultiPolygonJson([
          [
            const GeoPointLatLng(-3.103, -67.949),
            const GeoPointLatLng(-3.103, -67.947),
            const GeoPointLatLng(-3.101, -67.947),
            const GeoPointLatLng(-3.101, -67.949),
          ],
        ]),
      );
      final ws = HourglassWorkspace(
        congregation: const HourglassCongregation(name: 'Teste', number: 1),
        territories: [terr],
        backdropPolygons: imported.polygons,
      );

      final posterBytes =
          await HourglassPosterPdfService.generatePosterPdfBytes(ws, [
            terr,
          ], includeTiles: false);
      expect(latin1.decode(posterBytes.sublist(0, 5)), '%PDF-');

      final cardBytes =
          await HourglassMapPdfService.generateTerritoryMapPdfBytes(ws, [
            terr,
          ], includeTiles: false);
      expect(latin1.decode(cardBytes.sublist(0, 5)), '%PDF-');
    },
  );
}
