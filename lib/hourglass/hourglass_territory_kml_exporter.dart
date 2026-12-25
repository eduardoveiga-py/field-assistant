import 'dart:convert';
import 'dart:typed_data';

import 'hourglass_models.dart';

/// Gera arquivo KML 2.2 compatível com **Google My Maps**, **Google Earth** e
/// **Organic Maps** contendo os polígonos, referências e endereços/DNC do cartão.
///
/// Como o Google My Maps não oferece API pública de escrita para atualizar mapas
/// existentes automaticamente a partir do app, o usuário pode:
/// 1) Deixar o campo de link vazio para o app/PDF gerar um link GPS dinâmico; ou
/// 2) Exportar este KML em 1 toque e importar/substituir a camada no Google My Maps.
class HourglassTerritoryKmlExporter {
  HourglassTerritoryKmlExporter._();

  static String buildKml({
    required HourglassTerritory territory,
    required List<HourglassTerritoryAddress> addresses,
  }) {
    final buf = StringBuffer();
    final colorHex = territory.resolvedPolygonColorHex().replaceFirst('#', '');
    final kmlLineColor = _rgbToKmlAbgr(colorHex, alphaHex: 'FF');
    final kmlFillColor = _rgbToKmlAbgr(colorHex, alphaHex: '44');

    buf.writeln('<?xml version="1.0" encoding="UTF-8"?>');
    buf.writeln('<kml xmlns="http://www.opengis.net/kml/2.2">');
    buf.writeln('  <Document>');
    buf.writeln(
      '    <name>${_xmlEscape('Território ${territory.number}${territory.locality.trim().isNotEmpty ? ' — ${territory.locality.trim()}' : ''}')}</name>',
    );
    buf.writeln(
      '    <description>${_xmlEscape('Exportado automaticamente do Field Assistant')}</description>',
    );

    buf.writeln('    <Style id="territory_poly">');
    buf.writeln(
      '      <LineStyle><color>$kmlLineColor</color><width>3</width></LineStyle>',
    );
    buf.writeln('      <PolyStyle><color>$kmlFillColor</color></PolyStyle>');
    buf.writeln('    </Style>');
    buf.writeln('    <Style id="pin_addr">');
    buf.writeln(
      '      <IconStyle><color>FF4AA316</color><scale>1.0</scale></IconStyle>',
    );
    buf.writeln('    </Style>');
    buf.writeln('    <Style id="pin_dnc">');
    buf.writeln(
      '      <IconStyle><color>FF2626DC</color><scale>1.0</scale></IconStyle>',
    );
    buf.writeln('    </Style>');
    buf.writeln('    <Style id="pin_ref">');
    buf.writeln(
      '      <IconStyle><color>FFD84E1D</color><scale>1.0</scale></IconStyle>',
    );
    buf.writeln('    </Style>');

    // Polígonos
    final polys = territory.extractPolygons();
    for (var i = 0; i < polys.length; i++) {
      final ring = polys[i];
      if (ring.length < 3) continue;
      buf.writeln('    <Placemark>');
      buf.writeln(
        '      <name>${_xmlEscape(polys.length == 1 ? territory.number : '${territory.number} (Área ${i + 1})')}</name>',
      );
      if (territory.notes.trim().isNotEmpty) {
        buf.writeln(
          '      <description>${_xmlEscape(territory.notes.trim())}</description>',
        );
      }
      buf.writeln('      <styleUrl>#territory_poly</styleUrl>');
      buf.writeln('      <Polygon>');
      buf.writeln('        <outerBoundaryIs><LinearRing><coordinates>');
      final coordTokens = [
        for (final p in ring) '${p.longitude},${p.latitude},0',
        '${ring.first.longitude},${ring.first.latitude},0',
      ];
      buf.writeln('          ${coordTokens.join(' ')}');
      buf.writeln('        </coordinates></LinearRing></outerBoundaryIs>');
      buf.writeln('      </Polygon>');
      buf.writeln('    </Placemark>');
    }

    // Referências
    for (final ann in territory.extractAnnotations()) {
      buf.writeln('    <Placemark>');
      buf.writeln(
        '      <name>${_xmlEscape(ann.label.isNotEmpty ? ann.label : ann.category.label)}</name>',
      );
      buf.writeln('      <styleUrl>#pin_ref</styleUrl>');
      buf.writeln(
        '      <Point><coordinates>${ann.point.longitude},${ann.point.latitude},0</coordinates></Point>',
      );
      buf.writeln('    </Placemark>');
    }

    // Endereços & DNC
    final sorted = List<HourglassTerritoryAddress>.from(addresses)
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    for (var i = 0; i < sorted.length; i++) {
      final a = sorted[i];
      if (a.hideOnMap || !a.hasValidCoordinates) continue;
      buf.writeln('    <Placemark>');
      buf.writeln(
        '      <name>${_xmlEscape('${i + 1}. ${a.displayTitle}${a.dnc ? ' (DNC)' : ''}')}</name>',
      );
      final desc = [
        if (a.name.trim().isNotEmpty) 'Morador: ${a.name.trim()}',
        if (a.notes.trim().isNotEmpty) a.notes.trim(),
        if (a.dnc) 'NÃO VISITAR (DNC)',
      ].join('\n');
      if (desc.isNotEmpty) {
        buf.writeln('      <description>${_xmlEscape(desc)}</description>');
      }
      buf.writeln(
        '      <styleUrl>${a.dnc ? '#pin_dnc' : '#pin_addr'}</styleUrl>',
      );
      buf.writeln(
        '      <Point><coordinates>${a.longitude},${a.latitude},0</coordinates></Point>',
      );
      buf.writeln('    </Placemark>');
    }

    buf.writeln('  </Document>');
    buf.writeln('</kml>');
    return buf.toString();
  }

  static Uint8List buildKmlBytes({
    required HourglassTerritory territory,
    required List<HourglassTerritoryAddress> addresses,
  }) => Uint8List.fromList(
    utf8.encode(buildKml(territory: territory, addresses: addresses)),
  );

  /// Gera URL dinâmica do Google Maps centralizada no território (sem depender do My Maps).
  static String buildAutoGoogleMapsUrl({
    required HourglassTerritory territory,
    required List<HourglassTerritoryAddress> addresses,
  }) {
    final c = territory.centroidPoint(linkedAddresses: addresses);
    if (c == null) return '';
    return 'https://www.google.com/maps/search/?api=1&query=${c.latitude.toStringAsFixed(6)},${c.longitude.toStringAsFixed(6)}';
  }

  static String _rgbToKmlAbgr(String rrggbb, {String alphaHex = 'FF'}) {
    final clean = rrggbb.trim().replaceFirst('#', '').toUpperCase();
    if (clean.length != 6) return '${alphaHex}C78402';
    final rr = clean.substring(0, 2);
    final gg = clean.substring(2, 4);
    final bb = clean.substring(4, 6);
    return '$alphaHex$bb$gg$rr';
  }

  static String _xmlEscape(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}
