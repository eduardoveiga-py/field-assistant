import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/app_logger.dart';
import '../official_docs/official_doc_fonts.dart';
import '../territory/tile_cache/tile_cache_service.dart';
import 'hourglass_map_projection.dart';
import 'hourglass_models.dart';

typedef HourglassTileFetcher = Future<Uint8List?> Function(
  int z,
  int x,
  int y,
  MapLayerStyle style,
);

/// Serviço gerador de PDFs cartográficos (Mapa GeoJSON + Endereços/DNC) e
/// Folha S-13 Clássica de Registro e Fechamento de Territórios.
class HourglassMapPdfService {
  HourglassMapPdfService._();

  static bool isValidRasterImage(Uint8List? bytes) {
    if (bytes == null || bytes.length < 8) return false;
    // PNG magic bytes: 89 50 4E 47 0D 0A 1A 0A
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return true;
    }
    // JPEG magic bytes: FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return true;
    }
    return false;
  }

  static String attributionForStyle(MapLayerStyle style) {
    return switch (style) {
      MapLayerStyle.standard => '© OpenStreetMap contributors',
      MapLayerStyle.satellite => 'Tiles © Esri World Imagery',
      MapLayerStyle.topo => '© OpenTopoMap (CC-BY-SA)',
      MapLayerStyle.dark => '© CARTO / OpenStreetMap contributors',
    };
  }

  /// Gera PDF completo com o mapa visual (tiles + polígonos GeoJSON + anotações + pinos numerados)
  /// e a tabela de endereços / DNC de um território ou de um caderno filtrado de territórios.
  static Future<Uint8List> generateTerritoryMapPdfBytes(
    HourglassWorkspace ws,
    List<HourglassTerritory> territories, {
    MapLayerStyle tileStyle = MapLayerStyle.standard,
    bool includeTiles = true,
    bool preferStreetDetail = true,
    int? targetDistanceMeters,
    String? documentTitle,
    HourglassTileFetcher? tileFetcher,
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final caladea = await OfficialDocFonts.loadPdfBundle('caladea');
    final healthById = {
      for (final h in ws.buildTerritoryHealthList()) h.territory.id: h,
    };

    final congLabel = ws.congregation.name.trim().isNotEmpty
        ? '${ws.congregation.name} (${ws.congregation.number})'
        : 'Congregação · Hourglass Hub';
    final effectiveTitle =
        documentTitle ??
        (territories.length == 1
            ? 'Mapa do Território ${territories.first.number} — $congLabel'
            : 'Caderno de Mapas (${territories.length}) — $congLabel');

    final pdf = pw.Document(
      title: effectiveTitle,
      author: congLabel,
      theme: pw.ThemeData.withFont(
        base: sans.base,
        bold: sans.bold,
        italic: sans.italic,
        boldItalic: sans.boldItalic,
        fontFallback: [sans.base, sans.bold, caladea.base, caladea.bold],
      ),
    );

    final navy = PdfColor.fromInt(0xFF1B365D);
    final slate = PdfColor.fromInt(0xFF475569);
    final border = PdfColor.fromInt(0xFFCBD5E1);
    final lightBg = PdfColor.fromInt(0xFFF8FAFC);

    if (territories.isEmpty) {
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (_) => pw.Center(
            child: pw.Text(
              'Nenhum território selecionado para gerar mapa em PDF.',
              style: pw.TextStyle(fontSize: 13, color: slate),
            ),
          ),
        ),
      );
      return pdf.save();
    }

    final fetcher =
        tileFetcher ??
        ((z, x, y, style) => TileCacheService.instance.getTileBytes(
          z,
          x,
          y,
          style,
          false,
          preferStreetDetail,
        ));

    const mapW = 539.0;
    const mapH = 344.0;

    // Pré-computa polígonos regionais para minimapa de localização contextual
    final allAddressesByTid = <int, List<HourglassTerritoryAddress>>{};
    for (final a in ws.territoryAddresses) {
      allAddressesByTid.putIfAbsent(a.territoryId, () => []).add(a);
    }

    for (final territory in territories) {
      final addrs =
          ws.territoryAddresses
              .where((a) => a.territoryId == territory.id)
              .toList()
            ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      final polygons = territory.extractPolygons();
      final annotations = territory.extractAnnotations();
      final bounds = territory.computeBoundingBox(linkedAddresses: addrs);
      final health = healthById[territory.id];
      final centroid = territory.centroidPoint(linkedAddresses: addrs);

      final loadedTiles =
          <
            ({
              int tx,
              int ty,
              pw.MemoryImage img,
              int parentLevels,
              int offsetX,
              int offsetY,
            })
          >[];
      double? chosenEffectiveZoom;
      int? chosenTileZoom;
      double tileDrawSize = HourglassMapProjection.tileSize;
      double originPx = 0;
      double originPy = 0;
      var anyTileLoaded = false;

      if (bounds != null) {
        final effectiveZoom = targetDistanceMeters != null
            ? HourglassMapProjection.zoomForScaleDistance(
                latitude: bounds.center.latitude,
                distanceMeters: targetDistanceMeters,
                minZoom: 10.5,
                maxZoom: 18.5,
              )
            : HourglassMapProjection.chooseContinuousFitZoom(
                bounds: bounds,
                viewportWidth: mapW,
                viewportHeight: mapH,
                minZoom: 11.5,
                maxZoom: 18.0,
                singlePointZoom: 17.5,
                paddingFactor: 0.86,
              );
        chosenEffectiveZoom = effectiveZoom;
        final center = bounds.center;
        final cPx = HourglassMapProjection.lon2pixelX(
          center.longitude,
          effectiveZoom,
        );
        final cPy = HourglassMapProjection.lat2pixelY(
          center.latitude,
          effectiveZoom,
        );
        originPx = cPx - mapW / 2.0;
        originPy = cPy - mapH / 2.0;

        final tileZoom = HourglassMapProjection.chooseDetailTileZoom(
          effectiveZoom: effectiveZoom,
          originPx: originPx,
          originPy: originPy,
          viewportWidth: mapW,
          viewportHeight: mapH,
          preferStreetDetail: preferStreetDetail,
          minTileZoom: 11,
          maxTileZoom: 18,
          maxTileCount: 56,
        );
        chosenTileZoom = tileZoom;
        tileDrawSize =
            HourglassMapProjection.tileSize *
            math.pow(2.0, effectiveZoom - tileZoom).toDouble();

        if (includeTiles) {
          final maxTileIdx = (1 << tileZoom) - 1;
          final minTx = (originPx / tileDrawSize).floor().clamp(0, maxTileIdx);
          final maxTx = ((originPx + mapW) / tileDrawSize).floor().clamp(
            0,
            maxTileIdx,
          );
          final minTy = (originPy / tileDrawSize).floor().clamp(0, maxTileIdx);
          final maxTy = ((originPy + mapH) / tileDrawSize).floor().clamp(
            0,
            maxTileIdx,
          );

          final tileCoords = <(int, int)>[];
          for (var tx = minTx; tx <= maxTx; tx++) {
            for (var ty = minTy; ty <= maxTy; ty++) {
              tileCoords.add((tx, ty));
            }
          }

          if (tileCoords.length <= 56) {
            final results = await Future.wait([
              for (final (tx, ty) in tileCoords)
                fetcher(tileZoom, tx, ty, tileStyle).catchError((
                  Object e,
                  StackTrace st,
                ) {
                  AppLogger.debug(
                    'Tile $tileZoom/$tx/$ty ausente ao gerar PDF: $e',
                    st,
                  );
                  return null;
                }),
            ]);

            final missing = <(int, int)>[];
            for (var i = 0; i < tileCoords.length; i++) {
              final bytes = results[i];
              if (isValidRasterImage(bytes)) {
                loadedTiles.add((
                  tx: tileCoords[i].$1,
                  ty: tileCoords[i].$2,
                  img: pw.MemoryImage(bytes!),
                  parentLevels: 0,
                  offsetX: 0,
                  offsetY: 0,
                ));
                anyTileLoaded = true;
              } else {
                missing.add(tileCoords[i]);
              }
            }

            // Fallback offline limpo: recorta tile ancestral (Z16/Z15 .mbtiles) se Z17/Z18 não estiver em cache
            if (missing.isNotEmpty) {
              final parentFutures = <String, Future<pw.MemoryImage?>>{};
              Future<pw.MemoryImage?> fetchParent(int pz, int px, int py) {
                final k = '$pz/$px/$py';
                return parentFutures.putIfAbsent(k, () async {
                  try {
                    final b = await fetcher(pz, px, py, tileStyle);
                    if (isValidRasterImage(b)) return pw.MemoryImage(b!);
                  } catch (_) {}
                  return null;
                });
              }

              for (final (tx, ty) in missing) {
                for (var lvl = 1; lvl <= 2 && tileZoom - lvl >= 1; lvl++) {
                  final pz = tileZoom - lvl;
                  final px = tx >> lvl;
                  final py = ty >> lvl;
                  final pImg = await fetchParent(pz, px, py);
                  if (pImg != null) {
                    final factor = 1 << lvl;
                    loadedTiles.add((
                      tx: tx,
                      ty: ty,
                      img: pImg,
                      parentLevels: lvl,
                      offsetX: tx % factor,
                      offsetY: ty % factor,
                    ));
                    anyTileLoaded = true;
                    break;
                  }
                }
              }
            }
          }
        }
      }

      final tagsLabel = territory.tags.isNotEmpty
          ? territory.tags.join(' · ')
          : 'Geral';
      final recs =
          ws.territoryRecords
              .where((r) => r.territoryId == territory.id)
              .toList()
            ..sort((a, b) => b.start.compareTo(a.start));

      // Peers da mesma tag (ou todos se não houver tag) para minimapa localizador
      final primaryTag = territory.tags.isNotEmpty
          ? territory.tags.first
          : null;
      final regionPeers = ws.territories.where((peer) {
        if (peer.disabled) return false;
        if (primaryTag != null && !peer.hasTag(primaryTag)) return false;
        return peer.computeBoundingBox(
              linkedAddresses: allAddressesByTid[peer.id] ?? const [],
            ) !=
            null;
      }).toList();

      final externalNavUrl = territory.url.trim().isNotEmpty
          ? territory.url.trim()
          : (centroid != null
                ? 'https://www.google.com/maps/search/?api=1&query=${centroid.latitude.toStringAsFixed(6)},${centroid.longitude.toStringAsFixed(6)}'
                : '');

      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.fromLTRB(28, 22, 28, 24),
          footer: (ctx) => pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                '$congLabel · Cartão de Território ${territory.number}',
                style: pw.TextStyle(fontSize: 7.5, color: slate),
              ),
              pw.Text(
                'Pág. ${ctx.pageNumber}/${ctx.pagesCount}',
                style: pw.TextStyle(fontSize: 7.5, color: slate),
              ),
            ],
          ),
          build: (ctx) => [
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 9,
              ),
              decoration: pw.BoxDecoration(
                color: navy,
                borderRadius: pw.BorderRadius.circular(5),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'MAPA DE TERRITÓRIO · $tagsLabel'.toUpperCase(),
                          style: pw.TextStyle(
                            fontSize: 8,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColor.fromInt(0xFF93C5FD),
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          '${territory.number} — ${territory.locality.isNotEmpty ? territory.locality : tagsLabel}',
                          style: pw.TextStyle(
                            fontSize: 15,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        health?.activeCheckout != null
                            ? 'Em campo: ${health!.currentHolderName ?? '-'}'
                            : (health?.lastWorkedDate != null
                                  ? 'Últ. fim: ${health!.lastRecord?.end ?? ''}'
                                  : 'Disponível / Novo'),
                        style: pw.TextStyle(
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.white,
                        ),
                      ),
                      pw.Text(
                        '${polygons.length} políg. · ${addrs.length} end. · ${addrs.where((a) => a.dnc).length} DNC',
                        style: pw.TextStyle(
                          fontSize: 8,
                          color: PdfColor.fromInt(0xFFDBEAFE),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 10),
            if (bounds != null &&
                chosenEffectiveZoom != null &&
                chosenTileZoom != null)
              _buildPdfMapCanvas(
                mapW: mapW,
                mapH: mapH,
                effectiveZoom: chosenEffectiveZoom,
                tileZoom: chosenTileZoom,
                tileDrawSize: tileDrawSize,
                originPx: originPx,
                originPy: originPy,
                bounds: bounds,
                loadedTiles: loadedTiles,
                anyTileLoaded: anyTileLoaded,
                tileStyle: tileStyle,
                polygons: polygons,
                annotations: annotations,
                allSortedAddresses: addrs,
                currentTerritory: territory,
                regionPeers: regionPeers,
                allAddressesByTid: allAddressesByTid,
              )
            else
              pw.Container(
                width: mapW,
                height: 110,
                decoration: pw.BoxDecoration(
                  color: lightBg,
                  border: pw.Border.all(color: border),
                  borderRadius: pw.BorderRadius.circular(5),
                ),
                alignment: pw.Alignment.center,
                child: pw.Text(
                  'Este território ainda não possui divisas GeoJSON nem endereços geolocalizados.',
                  style: pw.TextStyle(fontSize: 10, color: slate),
                ),
              ),
            pw.SizedBox(height: 8),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 6,
              ),
              decoration: pw.BoxDecoration(
                color: lightBg,
                border: pw.Border.all(color: border, width: 0.6),
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          [
                            if (territory.notes.trim().isNotEmpty)
                              'Notas: ${territory.notes.trim()}',
                            if (territory.business) 'Território Comercial',
                            if (centroid != null)
                              'Centro GPS: ${centroid.latitude.toStringAsFixed(5)}, ${centroid.longitude.toStringAsFixed(5)}',
                          ].join('  ·  '),
                          style: pw.TextStyle(fontSize: 8.5, color: slate),
                        ),
                        if (externalNavUrl.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          pw.UrlLink(
                            destination: externalNavUrl,
                            child: pw.Text(
                              'Abrir localização no Google Maps / GPS',
                              style: pw.TextStyle(
                                fontSize: 8.5,
                                fontWeight: pw.FontWeight.bold,
                                color: PdfColor.fromInt(0xFF1D4ED8),
                                decoration: pw.TextDecoration.underline,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (externalNavUrl.isNotEmpty) ...[
                    pw.SizedBox(width: 10),
                    pw.Column(
                      mainAxisSize: pw.MainAxisSize.min,
                      children: [
                        pw.BarcodeWidget(
                          barcode: pw.Barcode.qrCode(),
                          data: externalNavUrl,
                          width: 38,
                          height: 38,
                          color: navy,
                        ),
                        pw.SizedBox(height: 1.5),
                        pw.Text(
                          'QR Rota GPS',
                          style: pw.TextStyle(fontSize: 6.2, color: slate),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (addrs.isNotEmpty) ...[
              pw.SizedBox(height: 10),
              pw.Text(
                'RELAÇÃO DE ENDEREÇOS & NÃO BATER (DNC) — NUMERADOS NO MAPA',
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: navy,
                ),
              ),
              pw.SizedBox(height: 4),
              pw.Table(
                border: pw.TableBorder.all(color: border, width: 0.5),
                columnWidths: const {
                  0: pw.FixedColumnWidth(24),
                  1: pw.FlexColumnWidth(2.2),
                  2: pw.FlexColumnWidth(1.4),
                  3: pw.FlexColumnWidth(2.1),
                  4: pw.FlexColumnWidth(1.0),
                },
                children: [
                  pw.TableRow(
                    decoration: pw.BoxDecoration(color: navy),
                    children: [
                      _cell('#', bold: true, color: PdfColors.white),
                      _cell(
                        'Endereço / Código',
                        bold: true,
                        color: PdfColors.white,
                      ),
                      _cell(
                        'Morador / Fone',
                        bold: true,
                        color: PdfColors.white,
                      ),
                      _cell('Observações', bold: true, color: PdfColors.white),
                      _cell('Situação', bold: true, color: PdfColors.white),
                    ],
                  ),
                  for (var i = 0; i < addrs.length; i++)
                    pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: addrs[i].dnc
                            ? PdfColor.fromInt(0xFFFEF2F2)
                            : (i.isOdd ? lightBg : PdfColors.white),
                      ),
                      children: [
                        _cell('${i + 1}', bold: true),
                        _cell(addrs[i].displayTitle, bold: true),
                        _cell(
                          [
                            if (addrs[i].name.trim().isNotEmpty)
                              addrs[i].name.trim(),
                            if (addrs[i].phone.trim().isNotEmpty)
                              addrs[i].phone.trim(),
                          ].join(' · '),
                        ),
                        _cell(
                          [
                            if (addrs[i].lang.trim().isNotEmpty)
                              'Idioma: ${addrs[i].lang.trim()}',
                            if (addrs[i].tags.isNotEmpty)
                              '[${addrs[i].tags.join(', ')}]',
                            if (addrs[i].notes.trim().isNotEmpty)
                              addrs[i].notes.trim(),
                          ].join(' · '),
                        ),
                        _cell(
                          addrs[i].dnc
                              ? 'NÃO BATER'
                              : (addrs[i].lastWorked?.split('T').first ??
                                    'Ativo'),
                          bold: addrs[i].dnc,
                          color: addrs[i].dnc
                              ? PdfColor.fromInt(0xFFB91C1C)
                              : PdfColor.fromInt(0xFF15803D),
                        ),
                      ],
                    ),
                ],
              ),
            ],
            if (recs.isNotEmpty) ...[
              pw.SizedBox(height: 10),
              pw.Text(
                'ÚLTIMAS DESIGNAÇÕES S-13',
                style: pw.TextStyle(
                  fontSize: 8.5,
                  fontWeight: pw.FontWeight.bold,
                  color: navy,
                ),
              ),
              pw.SizedBox(height: 3),
              pw.Text(
                recs
                    .take(4)
                    .map((r) {
                      final endTxt = r.isActiveCheckout
                          ? 'EM CAMPO'
                          : (r.end ?? '');
                      return '${ws.resolvePersonName(r.userId)} (${r.start} → $endTxt)';
                    })
                    .join('   |   '),
                style: pw.TextStyle(fontSize: 8, color: slate),
              ),
            ],
          ],
        ),
      );
    }

    return pdf.save();
  }

  static pw.Widget _buildPdfMapCanvas({
    required double mapW,
    required double mapH,
    required double effectiveZoom,
    required int tileZoom,
    required double tileDrawSize,
    required double originPx,
    required double originPy,
    required HourglassGeoBounds bounds,
    required List<
      ({
        int tx,
        int ty,
        pw.MemoryImage img,
        int parentLevels,
        int offsetX,
        int offsetY,
      })
    >
    loadedTiles,
    required bool anyTileLoaded,
    required MapLayerStyle tileStyle,
    required List<List<GeoPointLatLng>> polygons,
    required List<HourglassMapAnnotation> annotations,
    required List<HourglassTerritoryAddress> allSortedAddresses,
    required HourglassTerritory currentTerritory,
    required List<HourglassTerritory> regionPeers,
    required Map<int, List<HourglassTerritoryAddress>> allAddressesByTid,
  }) {
    final scaleInfo = HourglassMapProjection.chooseScaleBar(
      latitude: bounds.center.latitude,
      zoom: effectiveZoom,
      minWidth: 38,
      maxWidth: 110,
    );

    ({double x, double y}) projectScreen(double lat, double lon) {
      final wx = HourglassMapProjection.lon2pixelX(lon, effectiveZoom);
      final wy = HourglassMapProjection.lat2pixelY(lat, effectiveZoom);
      return (x: wx - originPx, y: wy - originPy);
    }

    final placedPins = HourglassMapProjection.layoutAddressPins(
      allSortedAddresses: allSortedAddresses,
      project: projectScreen,
      minSpacing: 15.0,
      maxX: mapW,
      maxY: mapH,
      edgeMargin: 9.0,
    );

    // Prepara minimapa contextual regional quando houver >= 2 territórios na região
    HourglassGeoBounds? regionBounds;
    if (regionPeers.length >= 2) {
      double? minLat, maxLat, minLon, maxLon;
      for (final p in regionPeers) {
        final b = p.computeBoundingBox(
          linkedAddresses: allAddressesByTid[p.id] ?? const [],
        );
        if (b == null) continue;
        minLat = minLat == null ? b.minLat : math.min(minLat, b.minLat);
        maxLat = maxLat == null ? b.maxLat : math.max(maxLat, b.maxLat);
        minLon = minLon == null ? b.minLon : math.min(minLon, b.minLon);
        maxLon = maxLon == null ? b.maxLon : math.max(maxLon, b.maxLon);
      }
      if (minLat != null &&
          maxLat != null &&
          minLon != null &&
          maxLon != null &&
          (maxLat - minLat > 1e-4 || maxLon - minLon > 1e-4)) {
        regionBounds = HourglassGeoBounds(
          minLat: minLat,
          maxLat: maxLat,
          minLon: minLon,
          maxLon: maxLon,
        );
      }
    }

    return pw.Container(
      width: mapW,
      height: mapH,
      decoration: pw.BoxDecoration(
        color: PdfColor.fromInt(0xFFEFF4F9),
        border: pw.Border.all(color: PdfColor.fromInt(0xFF94A3B8), width: 1.0),
        borderRadius: pw.BorderRadius.circular(4),
      ),
      child: pw.ClipRect(
        child: pw.SizedBox(
          width: mapW,
          height: mapH,
          child: pw.Stack(
            children: [
              // Camada 1: Mosaico de alta resolução (Z17/Z18 escalado ou recorte de ancestral offline)
              for (final tile in loadedTiles)
                if (tile.parentLevels == 0)
                  pw.Positioned(
                    left: tile.tx * tileDrawSize - originPx,
                    top: tile.ty * tileDrawSize - originPy,
                    child: pw.Image(
                      tile.img,
                      width: tileDrawSize,
                      height: tileDrawSize,
                      fit: pw.BoxFit.fill,
                    ),
                  )
                else
                  pw.Positioned(
                    left: tile.tx * tileDrawSize - originPx,
                    top: tile.ty * tileDrawSize - originPy,
                    child: pw.SizedBox(
                      width: tileDrawSize,
                      height: tileDrawSize,
                      child: pw.ClipRect(
                        child: pw.Stack(
                          children: [
                            pw.Positioned(
                              left: -tile.offsetX * tileDrawSize,
                              top: -tile.offsetY * tileDrawSize,
                              child: pw.Image(
                                tile.img,
                                width: tileDrawSize * (1 << tile.parentLevels),
                                height: tileDrawSize * (1 << tile.parentLevels),
                                fit: pw.BoxFit.fill,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

              // Camada 2: Grade de fallback + Polígonos vetoriais GeoJSON + hastes de pinos agrupados
              pw.CustomPaint(
                size: PdfPoint(mapW, mapH),
                painter: (canvas, size) {
                  if (!anyTileLoaded) {
                    canvas.setStrokeColor(PdfColor.fromInt(0xFFDCE4EE));
                    canvas.setLineWidth(0.5);
                    for (var x = 45.0; x < size.x; x += 45.0) {
                      canvas.drawLine(x, 0, x, size.y);
                      canvas.strokePath();
                    }
                    for (var y = 45.0; y < size.y; y += 45.0) {
                      canvas.drawLine(0, y, size.x, y);
                      canvas.strokePath();
                    }
                  }

                  for (final ring in polygons) {
                    if (ring.length < 3) continue;
                    canvas.saveContext();
                    canvas.setGraphicState(
                      const PdfGraphicState(opacity: 0.22),
                    );
                    canvas.setFillColor(PdfColor.fromInt(0xFF0284C7));
                    final first = projectScreen(
                      ring.first.latitude,
                      ring.first.longitude,
                    );
                    canvas.moveTo(first.x, size.y - first.y);
                    for (var i = 1; i < ring.length; i++) {
                      final p = projectScreen(
                        ring[i].latitude,
                        ring[i].longitude,
                      );
                      canvas.lineTo(p.x, size.y - p.y);
                    }
                    canvas.closePath();
                    canvas.fillPath();
                    canvas.restoreContext();

                    // Contorno nítido + vértices
                    canvas.setStrokeColor(PdfColor.fromInt(0xFF0369A1));
                    canvas.setLineWidth(2.2);
                    canvas.moveTo(first.x, size.y - first.y);
                    for (var i = 1; i < ring.length; i++) {
                      final p = projectScreen(
                        ring[i].latitude,
                        ring[i].longitude,
                      );
                      canvas.lineTo(p.x, size.y - p.y);
                    }
                    canvas.closePath();
                    canvas.strokePath();

                    for (final pt in ring) {
                      final sp = projectScreen(pt.latitude, pt.longitude);
                      final cy = size.y - sp.y;
                      canvas.setFillColor(PdfColors.white);
                      canvas.drawEllipse(sp.x, cy, 2.3, 2.3);
                      canvas.fillPath();
                      canvas.setStrokeColor(PdfColor.fromInt(0xFF0369A1));
                      canvas.setLineWidth(1.0);
                      canvas.drawEllipse(sp.x, cy, 2.3, 2.3);
                      canvas.strokePath();
                    }
                  }

                  // Hastes guias para pinos sobrepostos (preserva ponto GPS exato)
                  for (final pin in placedPins) {
                    if (!pin.isDisplaced) continue;
                    final gx = pin.x;
                    final gy = size.y - pin.y;
                    final px = pin.pinX;
                    final py = size.y - pin.pinY;
                    canvas.setStrokeColor(PdfColor.fromInt(0xFF0F172A));
                    canvas.setLineWidth(1.0);
                    canvas.drawLine(gx, gy, px, py);
                    canvas.strokePath();
                    canvas.setFillColor(PdfColor.fromInt(0xFF0F172A));
                    canvas.drawEllipse(gx, gy, 2.0, 2.0);
                    canvas.fillPath();
                  }
                },
              ),

              // Camada 3: Anotações GeoJSON (01, 02...)
              for (final ann in annotations)
                () {
                  final pos = projectScreen(
                    ann.point.latitude,
                    ann.point.longitude,
                  );
                  final left = (pos.x - 10).clamp(4.0, mapW - 30.0);
                  final top = (pos.y - 8).clamp(4.0, mapH - 20.0);
                  return pw.Positioned(
                    left: left,
                    top: top,
                    child: pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 1.5,
                      ),
                      decoration: pw.BoxDecoration(
                        color: PdfColor.fromInt(0xFF1E3A8A),
                        border: pw.Border.all(color: PdfColors.white, width: 1),
                        borderRadius: pw.BorderRadius.circular(4),
                      ),
                      child: pw.Text(
                        ann.label.isNotEmpty ? ann.label : '•',
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 7.5,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                  );
                }(),

              // Camada 4: Pinos numerados de endereço / DNC (numeração idêntica à tabela)
              for (final pin in placedPins)
                pw.Positioned(
                  left: (pin.pinX - 7.5).clamp(2.0, mapW - 17.0),
                  top: (pin.pinY - 7.5).clamp(2.0, mapH - 17.0),
                  child: pw.Container(
                    width: 15,
                    height: 15,
                    alignment: pw.Alignment.center,
                    decoration: pw.BoxDecoration(
                      color: pin.address.dnc
                          ? PdfColor.fromInt(0xFFDC2626)
                          : PdfColor.fromInt(0xFF16A34A),
                      shape: pw.BoxShape.circle,
                      border: pw.Border.all(color: PdfColors.white, width: 1.2),
                    ),
                    child: pw.Text(
                      '${pin.displayNumber}',
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: pin.displayNumber >= 10 ? 6.0 : 6.8,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                ),

              // Minimapa localizador regional (canto superior esquerdo)
              if (regionBounds != null)
                pw.Positioned(
                  left: 8,
                  top: 8,
                  child: pw.Container(
                    width: 66,
                    height: 46,
                    padding: const pw.EdgeInsets.all(3),
                    decoration: pw.BoxDecoration(
                      color: PdfColors.white,
                      border: pw.Border.all(
                        color: PdfColor.fromInt(0xFF94A3B8),
                        width: 0.7,
                      ),
                      borderRadius: pw.BorderRadius.circular(4),
                    ),
                    child: pw.CustomPaint(
                      size: const PdfPoint(60, 40),
                      painter: (canvas, size) {
                        final rb = regionBounds!;
                        final spanLon = math.max(1e-5, rb.maxLon - rb.minLon);
                        final spanLat = math.max(1e-5, rb.maxLat - rb.minLat);
                        PdfPoint toMini(double lat, double lon) {
                          final nx = ((lon - rb.minLon) / spanLon).clamp(
                            0.0,
                            1.0,
                          );
                          final ny = ((lat - rb.minLat) / spanLat).clamp(
                            0.0,
                            1.0,
                          );
                          return PdfPoint(
                            3.0 + nx * (size.x - 6.0),
                            3.0 + ny * (size.y - 6.0),
                          );
                        }

                        for (final peer in regionPeers) {
                          final isCur = peer.id == currentTerritory.id;
                          final pPolys = peer.extractPolygons();
                          if (pPolys.isNotEmpty) {
                            for (final ring in pPolys) {
                              if (ring.length < 3) continue;
                              canvas.setFillColor(
                                isCur
                                    ? PdfColor.fromInt(0xFFDC2626)
                                    : PdfColor.fromInt(0xFFCBD5E1),
                              );
                              final f = toMini(
                                ring.first.latitude,
                                ring.first.longitude,
                              );
                              canvas.moveTo(f.x, f.y);
                              for (var k = 1; k < ring.length; k++) {
                                final pt = toMini(
                                  ring[k].latitude,
                                  ring[k].longitude,
                                );
                                canvas.lineTo(pt.x, pt.y);
                              }
                              canvas.closePath();
                              canvas.fillPath();
                            }
                          } else {
                            final c = peer.centroidPoint(
                              linkedAddresses:
                                  allAddressesByTid[peer.id] ?? const [],
                            );
                            if (c != null) {
                              final mp = toMini(c.latitude, c.longitude);
                              canvas.setFillColor(
                                isCur
                                    ? PdfColor.fromInt(0xFFDC2626)
                                    : PdfColor.fromInt(0xFF94A3B8),
                              );
                              canvas.drawEllipse(
                                mp.x,
                                mp.y,
                                isCur ? 3.2 : 1.6,
                                isCur ? 3.2 : 1.6,
                              );
                              canvas.fillPath();
                            }
                          }
                        }
                      },
                    ),
                  ),
                ),

              // Norte + zoom
              pw.Positioned(
                right: 8,
                top: 8,
                child: pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: pw.BoxDecoration(
                    color: PdfColors.white,
                    border: pw.Border.all(
                      color: PdfColor.fromInt(0xFF94A3B8),
                      width: 0.6,
                    ),
                    borderRadius: pw.BorderRadius.circular(4),
                  ),
                  child: pw.Text(
                    'N ↑ · Z${effectiveZoom.toStringAsFixed(1)} (T$tileZoom)',
                    style: pw.TextStyle(
                      fontSize: 7.2,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColor.fromInt(0xFF0F172A),
                    ),
                  ),
                ),
              ),

              // Barra de escala (inferior esquerda)
              pw.Positioned(
                left: 8,
                bottom: 8,
                child: pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: pw.BoxDecoration(
                    color: PdfColors.white,
                    border: pw.Border.all(
                      color: PdfColor.fromInt(0xFF94A3B8),
                      width: 0.6,
                    ),
                    borderRadius: pw.BorderRadius.circular(3),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        scaleInfo.label,
                        style: pw.TextStyle(
                          fontSize: 7,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColor.fromInt(0xFF0F172A),
                        ),
                      ),
                      pw.SizedBox(height: 1.5),
                      pw.Container(
                        width: scaleInfo.pixelWidth,
                        height: 3,
                        decoration: const pw.BoxDecoration(
                          border: pw.Border(
                            left: pw.BorderSide(width: 1.5),
                            right: pw.BorderSide(width: 1.5),
                            bottom: pw.BorderSide(width: 1.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Legenda & Atribuição (inferior direita)
              pw.Positioned(
                right: 8,
                bottom: 8,
                child: pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: pw.BoxDecoration(
                    color: PdfColors.white,
                    border: pw.Border.all(
                      color: PdfColor.fromInt(0xFF94A3B8),
                      width: 0.6,
                    ),
                    borderRadius: pw.BorderRadius.circular(3),
                  ),
                  child: pw.Text(
                    anyTileLoaded
                        ? 'Azul: Divisa · Verde: Endereço · Vermelho: DNC · ${attributionForStyle(tileStyle)}'
                        : 'Azul: Divisa · Verde: Endereço · Vermelho: DNC · Base offline Vetorial',
                    style: pw.TextStyle(
                      fontSize: 6.8,
                      color: PdfColor.fromInt(0xFF334155),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Gera a Folha Clássica S-13-T em A4 Paisagem com painel de fechamento por região.
  static Future<Uint8List> generateS13SheetPdfBytes(
    HourglassWorkspace ws, {
    String? tagFilter,
    Set<String> excludedTags = const {},
    String? addressTagFilter,
    HourglassTerritoryHealthStatus? statusFilter,
    String searchQuery = '',
    HourglassS13SortField sortBy = HourglassS13SortField.priorityNextToWork,
    bool ascending = true,
    DateTime? referenceNow,
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final caladea = await OfficialDocFonts.loadPdfBundle('caladea');
    final now = referenceNow ?? DateTime.now();

    final rows = ws.buildS13SheetRows(
      now: now,
      tagFilter: tagFilter,
      excludedTags: excludedTags,
      addressTagFilter: addressTagFilter,
      statusFilter: statusFilter,
      searchQuery: searchQuery,
      sortBy: sortBy,
      ascending: ascending,
    );
    final regionSummaries = ws.buildRegionCoverageSummaries(now: now);

    final congLabel = ws.congregation.name.trim().isNotEmpty
        ? '${ws.congregation.name} (${ws.congregation.number})'
        : 'Congregação · Hourglass Hub';
    final filterDesc = [
      if (tagFilter != null && tagFilter.trim().isNotEmpty)
        'Filtro: $tagFilter'
      else
        'Todas as Regiões',
      if (excludedTags.isNotEmpty) 'Exceto: ${excludedTags.join(', ')}',
      if (addressTagFilter != null && addressTagFilter.trim().isNotEmpty)
        'End. tag: $addressTagFilter',
      if (statusFilter != null) statusFilter.label,
      'Ordem: ${sortBy.label} (${ascending ? 'Crescente' : 'Decrescente'})',
      if (searchQuery.trim().isNotEmpty) 'Busca: "${searchQuery.trim()}"',
    ].join(' · ');

    final pdf = pw.Document(
      title: 'Folha S-13 de Designação de Territórios — $congLabel',
      author: congLabel,
      theme: pw.ThemeData.withFont(
        base: sans.base,
        bold: sans.bold,
        italic: sans.italic,
        boldItalic: sans.boldItalic,
        fontFallback: [sans.base, sans.bold, caladea.base, caladea.bold],
      ),
    );

    final navy = PdfColor.fromInt(0xFF1B365D);
    final slate = PdfColor.fromInt(0xFF475569);
    final border = PdfColor.fromInt(0xFFCBD5E1);
    final lightBg = PdfColor.fromInt(0xFFF8FAFC);

    String fmtRec(HourglassTerritoryRecord? rec) {
      if (rec == null) return '—';
      final holder = ws.resolvePersonName(rec.userId);
      final endTxt = rec.isActiveCheckout ? 'EM CAMPO' : (rec.end ?? '');
      return '$holder\n${rec.start} → $endTxt';
    }

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.fromLTRB(24, 22, 24, 24),
        footer: (ctx) => pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Folha S-13 Digital · $congLabel · $filterDesc',
              style: pw.TextStyle(fontSize: 7.5, color: slate),
            ),
            pw.Text(
              'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
              style: pw.TextStyle(fontSize: 7.5, color: slate),
            ),
          ],
        ),
        build: (ctx) => [
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 10,
            ),
            decoration: pw.BoxDecoration(
              color: navy,
              borderRadius: pw.BorderRadius.circular(5),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'REGISTRO DE DESIGNAÇÃO DE TERRITÓRIO (FOLHA S-13)',
                      style: pw.TextStyle(
                        fontSize: 9,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColor.fromInt(0xFF93C5FD),
                      ),
                    ),
                    pw.Text(
                      congLabel,
                      style: pw.TextStyle(
                        fontSize: 15,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.white,
                      ),
                    ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      filterDesc,
                      style: pw.TextStyle(
                        fontSize: 9.5,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.white,
                      ),
                    ),
                    pw.Text(
                      '${rows.length} território(s) listados · Emitido em ${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}',
                      style: pw.TextStyle(
                        fontSize: 8,
                        color: PdfColor.fromInt(0xFFDBEAFE),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
          if (regionSummaries.isNotEmpty) ...[
            pw.Text(
              'ACOMPANHAMENTO DE FECHAMENTO POR REGIÃO (ÚLTIMOS 180 DIAS)',
              style: pw.TextStyle(
                fontSize: 8.5,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.5),
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell(
                      'Região / Filtro',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell('Total Mapas', bold: true, color: PdfColors.white),
                    _cell(
                      'Fechados (Ciclo)',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell('Cobertura %', bold: true, color: PdfColors.white),
                    _cell('Em Campo Agora', bold: true, color: PdfColors.white),
                    _cell(
                      'Nunca Trabalhados',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell('Parados >180d', bold: true, color: PdfColors.white),
                    _cell('Média Giro', bold: true, color: PdfColors.white),
                  ],
                ),
                for (var i = 0; i < regionSummaries.length; i++)
                  pw.TableRow(
                    decoration: pw.BoxDecoration(
                      color: i == 0
                          ? PdfColor.fromInt(0xFFE0F2FE)
                          : (i.isOdd ? lightBg : PdfColors.white),
                    ),
                    children: [
                      _cell(regionSummaries[i].tagName, bold: true),
                      _cell('${regionSummaries[i].totalTerritories}'),
                      _cell('${regionSummaries[i].workedInPeriodCount}'),
                      _cell(
                        '${(regionSummaries[i].closingProgressRatio * 100).round()}%',
                        bold: true,
                      ),
                      _cell('${regionSummaries[i].assignedNowCount}'),
                      _cell('${regionSummaries[i].neverWorkedCount}'),
                      _cell('${regionSummaries[i].overdueOver180dCount}'),
                      _cell(
                        regionSummaries[i].avgCycleDays != null
                            ? '${regionSummaries[i].avgCycleDays!.round()} dias'
                            : '—',
                      ),
                    ],
                  ),
              ],
            ),
            pw.SizedBox(height: 12),
          ],
          pw.Table(
            border: pw.TableBorder.all(color: border, width: 0.5),
            columnWidths: const {
              0: pw.FixedColumnWidth(48),
              1: pw.FlexColumnWidth(1.2),
              2: pw.FixedColumnWidth(66),
              3: pw.FlexColumnWidth(1.4),
              4: pw.FlexColumnWidth(1.4),
              5: pw.FlexColumnWidth(1.4),
              6: pw.FlexColumnWidth(1.4),
              7: pw.FlexColumnWidth(1.1),
            },
            children: [
              pw.TableRow(
                decoration: pw.BoxDecoration(color: navy),
                children: [
                  _cell('Terr. Nº', bold: true, color: PdfColors.white),
                  _cell('Localidade / Tag', bold: true, color: PdfColors.white),
                  _cell('Últ. Concl.', bold: true, color: PdfColors.white),
                  _cell('Ciclo 1', bold: true, color: PdfColors.white),
                  _cell('Ciclo 2', bold: true, color: PdfColors.white),
                  _cell('Ciclo 3', bold: true, color: PdfColors.white),
                  _cell(
                    'Ciclo 4 (Mais Rec.)',
                    bold: true,
                    color: PdfColors.white,
                  ),
                  _cell('Situação', bold: true, color: PdfColors.white),
                ],
              ),
              for (var i = 0; i < rows.length; i++)
                () {
                  final row = rows[i];
                  final recs = row.chronologicalRecords;
                  final tail = recs.length > 4
                      ? recs.sublist(recs.length - 4)
                      : recs;
                  final cells = List<HourglassTerritoryRecord?>.generate(
                    4,
                    (slot) => slot < tail.length ? tail[slot] : null,
                  );
                  final stColor = switch (row.health.healthStatus) {
                    HourglassTerritoryHealthStatus.assigned => PdfColor.fromInt(
                      0xFF1D4ED8,
                    ),
                    HourglassTerritoryHealthStatus.overdueOver180d =>
                      PdfColor.fromInt(0xFFB91C1C),
                    HourglassTerritoryHealthStatus.neverWorked =>
                      PdfColor.fromInt(0xFFB45309),
                    HourglassTerritoryHealthStatus.recentUnder90d =>
                      PdfColor.fromInt(0xFF15803D),
                    _ => slate,
                  };
                  return pw.TableRow(
                    decoration: pw.BoxDecoration(
                      color: i.isOdd ? lightBg : PdfColors.white,
                    ),
                    children: [
                      _cell(row.health.territory.number, bold: true),
                      _cell(
                        row.health.territory.locality.isNotEmpty
                            ? '${row.health.territory.locality}\n(${row.primaryRegionTag})'
                            : row.primaryRegionTag,
                      ),
                      _cell(
                        row.lastCompletedDateStr.isNotEmpty
                            ? row.lastCompletedDateStr
                            : 'Nunca',
                      ),
                      for (final c in cells) _cell(fmtRec(c), fontSize: 7.4),
                      _cell(
                        row.health.activeCheckout != null
                            ? 'Em campo (${math.max(0, now.difference(row.health.activeCheckout!.startDate ?? now).inDays)}d)'
                            : row.health.healthStatus.label
                                  .split('(')
                                  .first
                                  .trim(),
                        bold: true,
                        color: stColor,
                        fontSize: 7.5,
                      ),
                    ],
                  );
                }(),
            ],
          ),
        ],
      ),
    );

    return pdf.save();
  }

  static pw.Widget _cell(
    String text, {
    bool bold = false,
    PdfColor? color,
    double fontSize = 8.0,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          fontSize: fontSize,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: color ?? PdfColors.black,
        ),
      ),
    );
  }
}
