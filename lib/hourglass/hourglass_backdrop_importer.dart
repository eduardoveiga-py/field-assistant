import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'hourglass_models.dart';

/// Resultado da importação de polígonos de fundo (bairros, zonas, referências).
class BackdropImportResult {
  final List<HourglassBackdropPolygon> polygons;
  final String sourceFormat;

  const BackdropImportResult({
    required this.polygons,
    required this.sourceFormat,
  });
}

/// Importador multiplataforma (Web/iOS/Windows/Linux/macOS, sem `dart:io`) de
/// camadas de fundo (ex.: **Bairros.kmz**, `.kml`, `.geojson`) para exibição
/// atrás de todos os cartões de território no Mapa Geral, cartões individuais e PDFs.
class HourglassBackdropImporter {
  HourglassBackdropImporter._();

  /// Detecta o formato pela extensão do arquivo (ou assinatura PK/ZIP / XML / JSON)
  /// e extrai todos os polígonos com nome e cor original.
  static BackdropImportResult importBytes({
    required Uint8List bytes,
    required String fileName,
  }) {
    final lower = fileName.trim().toLowerCase();
    final isZip =
        bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        (bytes[2] == 0x03 || bytes[2] == 0x05 || bytes[2] == 0x07);

    if (lower.endsWith('.kmz') || isZip) {
      return _importKmz(bytes);
    }

    final text = utf8.decode(bytes, allowMalformed: true).trim();
    if (text.isEmpty) {
      throw const FormatException('O arquivo selecionado está vazio.');
    }

    if (lower.endsWith('.geojson') ||
        lower.endsWith('.json') ||
        text.startsWith('{') ||
        text.startsWith('[')) {
      return _importGeoJson(text);
    }
    if (lower.endsWith('.kml') ||
        text.contains('<kml') ||
        text.contains('<Placemark')) {
      return _importKml(text, sourceFormat: 'KML');
    }
    throw FormatException(
      'Formato não suportado ($fileName). Use .kmz, .kml ou .geojson.',
    );
  }

  static BackdropImportResult _importKmz(Uint8List bytes) {
    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (e) {
      throw FormatException('Arquivo KMZ inválido ou corrompido: $e');
    }

    final kmlEntries =
        archive.files
            .where((f) => f.isFile && f.name.toLowerCase().endsWith('.kml'))
            .toList()
          ..sort((a, b) {
            // Prioriza doc.kml (padrão Google Earth / Google My Maps)
            final aDoc = a.name.toLowerCase().endsWith('doc.kml');
            final bDoc = b.name.toLowerCase().endsWith('doc.kml');
            if (aDoc != bDoc) return aDoc ? -1 : 1;
            return a.name.compareTo(b.name);
          });

    if (kmlEntries.isEmpty) {
      throw const FormatException(
        'Nenhum arquivo .kml foi encontrado dentro do KMZ.',
      );
    }

    final all = <HourglassBackdropPolygon>[];
    for (final entry in kmlEntries) {
      final kmlText = utf8.decode(entry.content, allowMalformed: true);
      final parsed = _importKml(kmlText, sourceFormat: 'KMZ');
      all.addAll(parsed.polygons);
    }

    if (all.isEmpty) {
      throw const FormatException(
        'Nenhum polígono foi encontrado dentro do arquivo KMZ.',
      );
    }
    return BackdropImportResult(polygons: all, sourceFormat: 'KMZ');
  }

  static BackdropImportResult _importKml(
    String kml, {
    required String sourceFormat,
  }) {
    // 1. Mapeia cores de <Style id="..."> (KML usa ordem AABBGGRR)
    final styleColorMap = <String, String>{};
    final styleRe = RegExp(
      r'''<Style\b[^>]*id=["']([^"']+)["'][^>]*>([\s\S]*?)<\/Style>''',
      caseSensitive: false,
    );
    final polyStyleRe = RegExp(
      r'<PolyStyle\b[^>]*>([\s\S]*?)<\/PolyStyle>',
      caseSensitive: false,
    );
    final lineStyleRe = RegExp(
      r'<LineStyle\b[^>]*>([\s\S]*?)<\/LineStyle>',
      caseSensitive: false,
    );
    final colorRe = RegExp(
      r'<color\b[^>]*>\s*([0-9a-fA-F]{6,8})\s*<\/color>',
      caseSensitive: false,
    );

    for (final m in styleRe.allMatches(kml)) {
      final id = m.group(1)!.trim();
      final body = m.group(2)!;
      // Prefere cor de preenchimento (PolyStyle), depois linha (LineStyle)
      final polyMatch = polyStyleRe.firstMatch(body);
      final lineMatch = lineStyleRe.firstMatch(body);
      final colorMatch =
          (polyMatch != null
              ? colorRe.firstMatch(polyMatch.group(1)!)
              : null) ??
          (lineMatch != null
              ? colorRe.firstMatch(lineMatch.group(1)!)
              : null) ??
          colorRe.firstMatch(body);
      if (colorMatch != null) {
        final hex = kmlColorToRgbHex(colorMatch.group(1)!);
        if (hex != null) {
          styleColorMap[id] = hex;
        }
      }
    }

    // 2. Resolve <StyleMap id="..."> -> styleUrl "normal"
    final styleMapRe = RegExp(
      r'''<StyleMap\b[^>]*id=["']([^"']+)["'][^>]*>([\s\S]*?)<\/StyleMap>''',
      caseSensitive: false,
    );
    final pairRe = RegExp(
      r'<Pair\b[^>]*>([\s\S]*?)<\/Pair>',
      caseSensitive: false,
    );
    final keyRe = RegExp(
      r'<key\b[^>]*>\s*([^<]+?)\s*<\/key>',
      caseSensitive: false,
    );
    final styleUrlRe = RegExp(
      r'<styleUrl\b[^>]*>\s*#?([^<\s]+)\s*<\/styleUrl>',
      caseSensitive: false,
    );

    for (final m in styleMapRe.allMatches(kml)) {
      final mapId = m.group(1)!.trim();
      final body = m.group(2)!;
      String? normalTarget;
      String? firstTarget;
      for (final pm in pairRe.allMatches(body)) {
        final pBody = pm.group(1)!;
        final k = keyRe.firstMatch(pBody)?.group(1)?.trim().toLowerCase();
        final u = styleUrlRe.firstMatch(pBody)?.group(1)?.trim();
        if (u == null) continue;
        firstTarget ??= u;
        if (k == 'normal') {
          normalTarget = u;
          break;
        }
      }
      final target = normalTarget ?? firstTarget;
      if (target != null && styleColorMap.containsKey(target)) {
        styleColorMap[mapId] = styleColorMap[target]!;
      }
    }

    // 3. Extrai todos os <Placemark> com <Polygon>
    final placemarkRe = RegExp(
      r'<Placemark\b[^>]*>([\s\S]*?)<\/Placemark>',
      caseSensitive: false,
    );
    final nameRe = RegExp(
      r'<name\b[^>]*>([\s\S]*?)<\/name>',
      caseSensitive: false,
    );
    final polygonRe = RegExp(
      r'<Polygon\b[^>]*>([\s\S]*?)<\/Polygon>',
      caseSensitive: false,
    );
    final outerRe = RegExp(
      r'<outerBoundaryIs\b[^>]*>([\s\S]*?)<\/outerBoundaryIs>',
      caseSensitive: false,
    );
    final coordsRe = RegExp(
      r'<coordinates\b[^>]*>([\s\S]*?)<\/coordinates>',
      caseSensitive: false,
    );

    final out = <HourglassBackdropPolygon>[];
    final baseTs = DateTime.now().microsecondsSinceEpoch;
    var index = 0;

    for (final pm in placemarkRe.allMatches(kml)) {
      final body = pm.group(1)!;
      final polyMatches = polygonRe.allMatches(body).toList();
      if (polyMatches.isEmpty) continue;

      final rings = <List<GeoPointLatLng>>[];
      for (final poly in polyMatches) {
        final polyBody = poly.group(1)!;
        final outer = outerRe.firstMatch(polyBody)?.group(1) ?? polyBody;
        final coordsMatch = coordsRe.firstMatch(outer);
        if (coordsMatch == null) continue;
        final ring = _parseKmlCoordinateRing(coordsMatch.group(1)!);
        if (ring.length >= 3) {
          rings.add(ring);
        }
      }
      if (rings.isEmpty) continue;

      final rawName = _stripCdataAndUnescape(nameRe.firstMatch(body)?.group(1));
      final name = rawName.isEmpty ? 'Bairro ${index + 1}' : rawName;

      String? colorHex;
      final styleRef = styleUrlRe.firstMatch(body)?.group(1)?.trim();
      if (styleRef != null && styleColorMap.containsKey(styleRef)) {
        colorHex = styleColorMap[styleRef];
      }
      if (colorHex == null) {
        final inlinePoly = polyStyleRe.firstMatch(body)?.group(1);
        final inlineColor = inlinePoly != null
            ? colorRe.firstMatch(inlinePoly)?.group(1)
            : null;
        if (inlineColor != null) {
          colorHex = kmlColorToRgbHex(inlineColor);
        }
      }
      colorHex ??= HourglassTerritory.defaultDistinctColorHex(index);

      out.add(
        HourglassBackdropPolygon(
          id: 'bg_${baseTs}_$index',
          name: name,
          colorHex: colorHex,
          rings: rings,
          visible: true,
        ),
      );
      index++;
    }

    if (out.isEmpty) {
      throw FormatException(
        'Nenhum polígono encontrado no arquivo $sourceFormat. Verifique se o arquivo contém áreas/bairros desenhados.',
      );
    }
    return BackdropImportResult(polygons: out, sourceFormat: sourceFormat);
  }

  static BackdropImportResult _importGeoJson(String rawText) {
    dynamic decoded;
    try {
      decoded = jsonDecode(rawText);
    } catch (e) {
      throw FormatException('GeoJSON inválido: $e');
    }

    final features = <Map<String, dynamic>>[];
    if (decoded is Map) {
      final type = decoded['type']?.toString();
      if (type == 'FeatureCollection' && decoded['features'] is List) {
        for (final f in decoded['features'] as List) {
          if (f is Map) features.add(Map<String, dynamic>.from(f));
        }
      } else if (type == 'Feature') {
        features.add(Map<String, dynamic>.from(decoded));
      } else if (type == 'Polygon' || type == 'MultiPolygon') {
        features.add({
          'type': 'Feature',
          'geometry': decoded,
          'properties': {},
        });
      }
    }

    final out = <HourglassBackdropPolygon>[];
    final baseTs = DateTime.now().microsecondsSinceEpoch;
    var index = 0;

    for (final feat in features) {
      final geom = feat['geometry'];
      if (geom is! Map) continue;
      final gType = geom['type']?.toString();
      final coords = geom['coordinates'];
      if (coords is! List) continue;

      final rings = <List<GeoPointLatLng>>[];
      if (gType == 'Polygon' && coords.isNotEmpty && coords.first is List) {
        final ring = _parseGeoJsonRing(coords.first as List);
        if (ring.length >= 3) rings.add(ring);
      } else if (gType == 'MultiPolygon') {
        for (final poly in coords) {
          if (poly is List && poly.isNotEmpty && poly.first is List) {
            final ring = _parseGeoJsonRing(poly.first as List);
            if (ring.length >= 3) rings.add(ring);
          }
        }
      }
      if (rings.isEmpty) continue;

      final props = feat['properties'] is Map
          ? Map<String, dynamic>.from(feat['properties'] as Map)
          : const <String, dynamic>{};
      final rawName =
          (props['name'] ??
                  props['Name'] ??
                  props['bairro'] ??
                  props['BAIRRO'] ??
                  props['title'] ??
                  '')
              .toString()
              .trim();
      final name = rawName.isEmpty ? 'Bairro ${index + 1}' : rawName;

      final rawColor =
          (props['fill'] ?? props['color'] ?? props['stroke'] ?? '')
              .toString()
              .trim();
      final colorHex = RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(rawColor)
          ? (rawColor.startsWith('#')
                ? rawColor.toUpperCase()
                : '#${rawColor.toUpperCase()}')
          : HourglassTerritory.defaultDistinctColorHex(index);

      out.add(
        HourglassBackdropPolygon(
          id: 'bg_${baseTs}_$index',
          name: name,
          colorHex: colorHex,
          rings: rings,
          visible: true,
        ),
      );
      index++;
    }

    if (out.isEmpty) {
      throw const FormatException(
        'Nenhum polígono encontrado no GeoJSON (aceita Polygon, MultiPolygon e FeatureCollection).',
      );
    }
    return BackdropImportResult(polygons: out, sourceFormat: 'GeoJSON');
  }

  /// Converte cor KML (`AABBGGRR` ou `BBGGRR`) para hex CSS (`#RRGGBB`).
  static String? kmlColorToRgbHex(String raw) {
    final clean = raw.trim().replaceFirst('#', '');
    if (clean.length == 8) {
      final bb = clean.substring(2, 4);
      final gg = clean.substring(4, 6);
      final rr = clean.substring(6, 8);
      return '#$rr$gg$bb'.toUpperCase();
    }
    if (clean.length == 6) {
      final bb = clean.substring(0, 2);
      final gg = clean.substring(2, 4);
      final rr = clean.substring(4, 6);
      return '#$rr$gg$bb'.toUpperCase();
    }
    return null;
  }

  static List<GeoPointLatLng> _parseKmlCoordinateRing(String rawCoords) {
    final pts = <GeoPointLatLng>[];
    final tokens = rawCoords.trim().split(RegExp(r'\s+'));
    for (final token in tokens) {
      if (token.isEmpty) continue;
      final parts = token.split(',');
      if (parts.length < 2) continue;
      final lon = double.tryParse(parts[0].trim());
      final lat = double.tryParse(parts[1].trim());
      if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) {
        continue;
      }
      pts.add(GeoPointLatLng(lat, lon));
    }
    // Remove último ponto duplicado caso seja idêntico ao primeiro
    if (pts.length > 3 &&
        (pts.first.latitude - pts.last.latitude).abs() < 1e-9 &&
        (pts.first.longitude - pts.last.longitude).abs() < 1e-9) {
      pts.removeLast();
    }
    return pts;
  }

  static List<GeoPointLatLng> _parseGeoJsonRing(List rawRing) {
    final pts = <GeoPointLatLng>[];
    for (final item in rawRing) {
      if (item is List &&
          item.length >= 2 &&
          item[0] is num &&
          item[1] is num) {
        final lon = (item[0] as num).toDouble();
        final lat = (item[1] as num).toDouble();
        if (lat.isFinite && lon.isFinite) {
          pts.add(GeoPointLatLng(lat, lon));
        }
      }
    }
    if (pts.length > 3 &&
        (pts.first.latitude - pts.last.latitude).abs() < 1e-9 &&
        (pts.first.longitude - pts.last.longitude).abs() < 1e-9) {
      pts.removeLast();
    }
    return pts;
  }

  static String _stripCdataAndUnescape(String? raw) {
    if (raw == null) return '';
    var s = raw.trim();
    final cdata = RegExp(r'^<!\[CDATA\[([\s\S]*?)\]\]>$').firstMatch(s);
    if (cdata != null) s = cdata.group(1)!.trim();
    return s
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .trim();
  }
}
