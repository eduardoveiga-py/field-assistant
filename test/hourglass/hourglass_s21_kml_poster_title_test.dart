import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_official_s21_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_poster_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_territory_kml_exporter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HourglassWorkspace buildSampleWorkspace() {
    return HourglassWorkspace(
      congregation: const HourglassCongregation(
        id: 1,
        name: 'Congregação Teste',
        number: 154484,
      ),
      fsGroups: const [
        HourglassFsGroup(id: 1, name: 'Grupo 1 — Centro', memberIds: [1, 2]),
      ],
      publishers: const [
        HourglassPublisher(
          id: 1,
          firstname: 'Carlos',
          lastname: 'Silva',
          sex: 'M',
          birth: '1985-04-12',
          baptism: '2005-08-20',
          appt: 'elder',
          familyId: 100,
          groupId: 1,
        ),
        HourglassPublisher(
          id: 2,
          firstname: 'Ana',
          lastname: 'Silva',
          sex: 'F',
          birth: '1988-06-15',
          baptism: '2007-03-10',
          status: 'Regular Pioneer',
          familyId: 100,
          groupId: 1,
        ),
      ],
      reports: const [
        HourglassReport(
          id: 1,
          userId: 1,
          month: 11,
          year: 2026,
          studies: 2,
          remarks: 'Viajou na semana 2',
        ),
        HourglassReport(
          id: 2,
          userId: 2,
          month: 11,
          year: 2026,
          minutes: 3000,
          creditHours: 5.0,
          studies: 4,
          pioneer: 'regular',
          remarks: 'Apoio construção',
        ),
      ],
      monthlyTotals: const [
        HourglassMonthlyTotal(
          month: '2026-11',
          pub: HourglassMonthlyTierStat(count: 6, studies: 3),
          aux: HourglassMonthlyTierStat(
            count: 1,
            hours: 25,
            minutes: 1500,
            studies: 2,
          ),
          reg: HourglassMonthlyTierStat(
            count: 11,
            hours: 453,
            minutes: 27180,
            studies: 49,
          ),
          spec: HourglassMonthlyTierStat(
            count: 2,
            hours: 245,
            minutes: 14700,
            studies: 46,
          ),
        ),
      ],
      territories: [
        HourglassTerritory(
          id: 10,
          number: 'C01',
          locality: 'Cidade',
          boundariesJson: HourglassTerritory.encodeMultiPolygonJson([
            [
              const GeoPointLatLng(-3.105, -67.950),
              const GeoPointLatLng(-3.105, -67.946),
              const GeoPointLatLng(-3.101, -67.946),
              const GeoPointLatLng(-3.101, -67.950),
            ],
          ]),
        ),
      ],
      territoryAddresses: [
        HourglassTerritoryAddress(
          id: 50,
          territoryId: 10,
          line1: 'Rua Central, 10',
          name: 'João',
          latitude: -3.103,
          longitude: -67.948,
        ),
      ],
    );
  }

  test('Official S-21-T modality PDF generates valid PDF with 4 separate modality cards', () async {
    final ws = buildSampleWorkspace();
    final cards = HourglassOfficialS21PdfService.buildCardsData(
      ws,
      serviceYear: 2027,
    );
    expect(cards.length, 4);
    expect(
      cards[0].rows.firstWhere((r) => r.monthKey == '2026-11').brothersCount,
      6,
    );
    expect(
      cards[1].rows.firstWhere((r) => r.monthKey == '2026-11').brothersCount,
      1,
    );
    expect(
      cards[2].rows.firstWhere((r) => r.monthKey == '2026-11').brothersCount,
      11,
    );
    expect(
      cards[3].rows.firstWhere((r) => r.monthKey == '2026-11').brothersCount,
      2,
    );

    final bytes =
        await HourglassOfficialS21PdfService.generateOfficialS21PdfBytes(
          ws,
          serviceYear: 2027,
        );
    expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
  });

  test('Official S-21-T individual PDF supports family grouping, credit hours and remarks', () async {
    final ws = buildSampleWorkspace();
    final families = HourglassOfficialS21PdfService.buildFamilyGroups(ws);
    expect(families[100]?.members.length, 2);
    expect(families[100]?.label, contains('Família Silva'));

    final bytes =
        await HourglassOfficialS21PdfService.generateIndividualS21PdfBytes(
          ws,
          publishers: families[100]!.members,
          serviceYear: 2027,
        );
    expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
  });

  test('KML exporter emits territory polygon, address pin and auto Google Maps URL', () {
    final ws = buildSampleWorkspace();
    final kml = HourglassTerritoryKmlExporter.buildKml(
      territory: ws.territories.first,
      addresses: ws.territoryAddresses,
    );
    expect(kml, contains('<kml xmlns="http://www.opengis.net/kml/2.2">'));
    expect(kml, contains('<Polygon>'));
    expect(kml, contains('Rua Central'));

    final autoUrl = HourglassTerritoryKmlExporter.buildAutoGoogleMapsUrl(
      territory: ws.territories.first,
      addresses: ws.territoryAddresses,
    );
    expect(
      autoUrl,
      startsWith('https://www.google.com/maps/search/?api=1&query='),
    );
  });

  test('Poster PDF renders custom draggable big title cleanly', () async {
    final ws = buildSampleWorkspace();
    final bytes = await HourglassPosterPdfService.generatePosterPdfBytes(
      ws,
      ws.territories,
      includeTiles: false,
      customTitle: const PosterCustomTitleConfig(
        text: 'BETÂNIA — SETOR SUL',
        fontId: 'lato',
        fontSizePt: 48,
        bold: true,
        posX: 0.5,
        posY: 0.12,
      ),
    );
    expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
  });
}
