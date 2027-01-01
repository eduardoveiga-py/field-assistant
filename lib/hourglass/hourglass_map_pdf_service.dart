import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/app_logger.dart';
import '../core/date_utils.dart';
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

  /// Calcula o zoom contínuo ideal para o PDF do cartão de território:
  /// - Respeita `targetDistanceMeters` quando escolhido manualmente pelo usuário.
  /// - Em territórios **somente com endereços** (sem polígono), aplica margem ampla
  ///   (`paddingFactor: 0.62`) e teto `maxZoom: 16.9` para exibir ruas vizinhas,
  ///   cruzamentos e vias de acesso sem colar pinos nas bordas.
  /// - Em territórios **com polígono**, mantém folga confortável (`paddingFactor: 0.74`,
  ///   `maxZoom: 17.5`) para destacar divisas e acessos.
  static double computeEffectivePdfZoom({
    required HourglassGeoBounds bounds,
    required double viewportWidth,
    required double viewportHeight,
    required bool hasPolygons,
    int? targetDistanceMeters,
  }) {
    if (targetDistanceMeters != null) {
      return HourglassMapProjection.zoomForScaleDistance(
        latitude: bounds.center.latitude,
        distanceMeters: targetDistanceMeters,
        minZoom: 10.5,
        maxZoom: 18.5,
      );
    }
    return HourglassMapProjection.chooseContinuousFitZoom(
      bounds: bounds,
      viewportWidth: viewportWidth,
      viewportHeight: viewportHeight,
      minZoom: 11.5,
      maxZoom: hasPolygons ? 17.5 : 16.9,
      singlePointZoom: hasPolygons ? 16.8 : 16.5,
      paddingFactor: hasPolygons ? 0.74 : 0.62,
    );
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
    const mapH = 332.0;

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
        final effectiveZoom = computeEffectivePdfZoom(
          bounds: bounds,
          viewportWidth: mapW,
          viewportHeight: mapH,
          hasPolygons: polygons.isNotEmpty,
          targetDistanceMeters: targetDistanceMeters,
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
          maxTileZoom: 19,
          maxTileCount: 96,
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

          if (tileCoords.length <= 96) {
            // Baixa em pequenos lotes de 4 para não saturar a fila HTTP/cache (evita timeout de 12s e mantém máxima nitidez Z18/Z19).
            final results = List<Uint8List?>.filled(tileCoords.length, null);
            const batchSize = 4;
            for (var start = 0; start < tileCoords.length; start += batchSize) {
              final end = math.min(start + batchSize, tileCoords.length);
              final batch = await Future.wait([
                for (var idx = start; idx < end; idx++)
                  fetcher(
                    tileZoom,
                    tileCoords[idx].$1,
                    tileCoords[idx].$2,
                    tileStyle,
                  ).catchError((Object e, StackTrace st) {
                    AppLogger.debug(
                      'Tile $tileZoom/${tileCoords[idx].$1}/${tileCoords[idx].$2} ausente ao gerar PDF: $e',
                      st,
                    );
                    return null;
                  }),
              ]);
              for (var b = 0; b < batch.length; b++) {
                results[start + b] = batch[b];
              }
            }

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

            // Fallback limpo: recorta tile ancestral (Z18/Z17/Z16 .mbtiles) se Z19/Z18 não existir na região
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
                for (var lvl = 1; lvl <= 3 && tileZoom - lvl >= 1; lvl++) {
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
                                  ? 'Últ. fim: ${AppDateUtils.formatIsoToBr(health!.lastRecord?.end)}'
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
                backdropPolygons: ws.effectiveBackdropPolygons,
                backdropFillOpacity: ws.backdropSettings.fillOpacity,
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
            pw.SizedBox(height: 6),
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
                  if (regionBounds != null) ...[
                    pw.Column(
                      mainAxisSize: pw.MainAxisSize.min,
                      children: [
                        pw.Container(
                          width: 66,
                          height: 40,
                          padding: const pw.EdgeInsets.all(2.5),
                          decoration: pw.BoxDecoration(
                            color: PdfColors.white,
                            border: pw.Border.all(
                              color: PdfColor.fromInt(0xFF94A3B8),
                              width: 0.65,
                            ),
                            borderRadius: pw.BorderRadius.circular(3.5),
                          ),
                          child: pw.CustomPaint(
                            size: const PdfPoint(61, 35),
                            painter: (canvas, size) {
                              final rb = regionBounds!;
                              final spanLon = math.max(
                                1e-5,
                                rb.maxLon - rb.minLon,
                              );
                              final spanLat = math.max(
                                1e-5,
                                rb.maxLat - rb.minLat,
                              );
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
                                final isCur = peer.id == territory.id;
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
                                      isCur ? 3.0 : 1.5,
                                      isCur ? 3.0 : 1.5,
                                    );
                                    canvas.fillPath();
                                  }
                                }
                              }
                            },
                          ),
                        ),
                        pw.SizedBox(height: 1.5),
                        pw.Text(
                          'Localização',
                          style: pw.TextStyle(fontSize: 6.0, color: slate),
                        ),
                      ],
                    ),
                    pw.SizedBox(width: 10),
                  ],
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          [
                            if (territory.meetingPointTicuna
                                    .trim()
                                    .isNotEmpty ||
                                territory.meetingPointPt.trim().isNotEmpty)
                              'Saída: ${[if (territory.meetingPointTicuna.trim().isNotEmpty) territory.meetingPointTicuna.trim(), if (territory.meetingPointPt.trim().isNotEmpty) '(${territory.meetingPointPt.trim()})'].join(' ')}',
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
            if (annotations.isNotEmpty) ...[
              pw.SizedBox(height: 6),
              pw.Wrap(
                spacing: 5,
                runSpacing: 4,
                crossAxisAlignment: pw.WrapCrossAlignment.center,
                children: [
                  pw.Text(
                    'Pontos de Referência:',
                    style: pw.TextStyle(
                      fontSize: 7.8,
                      fontWeight: pw.FontWeight.bold,
                      color: navy,
                    ),
                  ),
                  for (final ann in annotations)
                    () {
                      final cat = ann.category;
                      final col = PdfColor.fromInt(cat.argbColor);
                      return pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: pw.BoxDecoration(
                          color: lightBg,
                          border: pw.Border.all(color: col, width: 0.7),
                          borderRadius: pw.BorderRadius.circular(10),
                        ),
                        child: pw.Row(
                          mainAxisSize: pw.MainAxisSize.min,
                          children: [
                            pw.Container(
                              width: 6,
                              height: 6,
                              decoration: pw.BoxDecoration(
                                color: col,
                                shape: pw.BoxShape.circle,
                              ),
                            ),
                            pw.SizedBox(width: 4),
                            pw.Text(
                              '${ann.label.isNotEmpty ? ann.label : cat.label} (${cat.label})',
                              style: pw.TextStyle(
                                fontSize: 7.2,
                                fontWeight: pw.FontWeight.bold,
                                color: col,
                              ),
                            ),
                          ],
                        ),
                      );
                    }(),
                ],
              ),
            ],
            if (addrs.isNotEmpty) ...[
              pw.SizedBox(height: 8),
              pw.Text(
                'RELAÇÃO DE ENDEREÇOS & NÃO BATER (DNC) — NUMERADOS NO MAPA (${addrs.length})',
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
                  1: pw.FlexColumnWidth(2.15),
                  2: pw.FlexColumnWidth(1.55),
                  3: pw.FlexColumnWidth(1.85),
                  4: pw.FlexColumnWidth(0.95),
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
                        'Tags / Etiquetas',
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
                        _buildTagBadgesCell(addrs[i].tagObjects, slate),
                        _cell(
                          [
                            if (addrs[i].lang.trim().isNotEmpty)
                              'Idioma: ${addrs[i].lang.trim()}',
                            if (addrs[i].notes.trim().isNotEmpty)
                              addrs[i].notes.trim(),
                          ].join(' · '),
                        ),
                        _cell(
                          addrs[i].dnc
                              ? 'NÃO BATER'
                              : ((addrs[i].latitude == null ||
                                        addrs[i].longitude == null ||
                                        (addrs[i].latitude == 0 &&
                                            addrs[i].longitude == 0))
                                    ? 'Sem GPS'
                                    : (AppDateUtils.formatIsoToBr(
                                            addrs[i].lastWorked,
                                          ).isNotEmpty
                                          ? AppDateUtils.formatIsoToBr(
                                              addrs[i].lastWorked,
                                            )
                                          : 'Ativo')),
                          bold: addrs[i].dnc,
                          color: addrs[i].dnc
                              ? PdfColor.fromInt(0xFFB91C1C)
                              : (addrs[i].latitude == null ||
                                    addrs[i].longitude == null)
                              ? slate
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
                          : AppDateUtils.formatIsoToBr(r.end);
                      return '${ws.resolvePersonName(r.userId)} (${AppDateUtils.formatIsoToBr(r.start)} → $endTxt)';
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
    List<HourglassBackdropPolygon> backdropPolygons = const [],
    double backdropFillOpacity = 0.16,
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
      minSpacing: 16.0,
      maxX: mapW,
      maxY: mapH,
      edgeMargin: 18.0,
    );

    // Posiciona rótulos de Pontos de Referência em 4 lados candidatos evitando pinos e bordas.
    bool rectsOverlap(
      ({double l, double t, double r, double b}) a,
      ({double l, double t, double r, double b}) b, {
      double gap = 2.0,
    }) {
      return a.l - gap < b.r &&
          a.r + gap > b.l &&
          a.t - gap < b.b &&
          a.b + gap > b.t;
    }

    bool hitsAnyPin(({double l, double t, double r, double b}) rect) {
      const pinClear = 10.5;
      for (final p in placedPins) {
        final pRect = (
          l: p.pinX - pinClear,
          t: p.pinY - pinClear,
          r: p.pinX + pinClear,
          b: p.pinY + pinClear,
        );
        if (rectsOverlap(rect, pRect, gap: 1.5)) return true;
      }
      return false;
    }

    final placedAnnBadges =
        <
          ({
            HourglassMapAnnotation ann,
            double left,
            double top,
            double width,
            double height,
          })
        >[];
    final blockedRects = <({double l, double t, double r, double b})>[];

    for (final ann in annotations) {
      final pos = projectScreen(ann.point.latitude, ann.point.longitude);
      final gx = pos.x.clamp(10.0, mapW - 10.0);
      final gy = pos.y.clamp(10.0, mapH - 10.0);
      blockedRects.add((l: gx - 9, t: gy - 9, r: gx + 9, b: gy + 9));

      final text = ann.label.isNotEmpty ? ann.label : ann.category.label;
      final bw = math.min(120.0, math.max(30.0, text.length * 4.0 + 10.0));
      const bh = 12.5;
      final candidates = <(double, double)>[
        (gx + 9.0, gy - bh / 2.0), // direita
        (gx - 9.0 - bw, gy - bh / 2.0), // esquerda
        (gx - bw / 2.0, gy - 9.5 - bh), // acima
        (gx - bw / 2.0, gy + 9.5), // abaixo
      ];
      double chosenL = (gx + 9.0).clamp(4.0, math.max(4.0, mapW - bw - 4.0));
      double chosenT = (gy - bh / 2.0).clamp(
        4.0,
        math.max(4.0, mapH - bh - 4.0),
      );
      bool foundClean = false;
      for (final (cl, ct) in candidates) {
        final rect = (l: cl, t: ct, r: cl + bw, b: ct + bh);
        if (rect.l < 4.0 ||
            rect.t < 4.0 ||
            rect.r > mapW - 4.0 ||
            rect.b > mapH - 4.0) {
          continue;
        }
        if (hitsAnyPin(rect)) continue;
        if (blockedRects.any((o) => rectsOverlap(rect, o, gap: 2.0))) continue;
        chosenL = cl;
        chosenT = ct;
        foundClean = true;
        break;
      }
      if (foundClean ||
          !hitsAnyPin((
            l: chosenL,
            t: chosenT,
            r: chosenL + bw,
            b: chosenT + bh,
          ))) {
        placedAnnBadges.add((
          ann: ann,
          left: chosenL,
          top: chosenT,
          width: bw,
          height: bh,
        ));
        blockedRects.add((
          l: chosenL,
          t: chosenT,
          r: chosenL + bw,
          b: chosenT + bh,
        ));
      }
    }

    final streetLabels = computeStreetLabelOverlays(
      placedPins,
      mapW: mapW,
      mapH: mapH,
      blockedRects: blockedRects,
    );

    final chromeBorder = PdfColor.fromInt(0xFFCBD5E1);
    final chromeBg = PdfColor.fromInt(0xFFF8FAFC);
    final textDark = PdfColor.fromInt(0xFF0F172A);
    final textMuted = PdfColor.fromInt(0xFF334155);

    pw.Widget legendDot(int argb, String label) => pw.Row(
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        pw.Container(
          width: 6.2,
          height: 6.2,
          decoration: pw.BoxDecoration(
            color: PdfColor.fromInt(argb),
            shape: pw.BoxShape.circle,
          ),
        ),
        pw.SizedBox(width: 3),
        pw.Text(
          label,
          style: pw.TextStyle(
            fontSize: 6.6,
            fontWeight: pw.FontWeight.bold,
            color: textMuted,
          ),
        ),
      ],
    );

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        // Faixa superior EXTERNA ao mapa: Escala (esq.) + Norte/Zoom (dir.)
        pw.Container(
          width: mapW,
          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
          decoration: pw.BoxDecoration(
            color: chromeBg,
            border: pw.Border(
              top: pw.BorderSide(color: chromeBorder, width: 0.8),
              left: pw.BorderSide(color: chromeBorder, width: 0.8),
              right: pw.BorderSide(color: chromeBorder, width: 0.8),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Row(
                mainAxisSize: pw.MainAxisSize.min,
                children: [
                  pw.Text(
                    'Escala: ${scaleInfo.label}',
                    style: pw.TextStyle(
                      fontSize: 6.8,
                      fontWeight: pw.FontWeight.bold,
                      color: textDark,
                    ),
                  ),
                  pw.SizedBox(width: 6),
                  pw.Container(
                    width: scaleInfo.pixelWidth,
                    height: 3.5,
                    decoration: const pw.BoxDecoration(
                      border: pw.Border(
                        left: pw.BorderSide(width: 1.4),
                        right: pw.BorderSide(width: 1.4),
                        bottom: pw.BorderSide(width: 1.4),
                      ),
                    ),
                  ),
                ],
              ),
              pw.Text(
                'N ↑ · Z${effectiveZoom.toStringAsFixed(1)} (T$tileZoom)',
                style: pw.TextStyle(
                  fontSize: 7.0,
                  fontWeight: pw.FontWeight.bold,
                  color: textDark,
                ),
              ),
            ],
          ),
        ),

        // Área útil do mapa 100% LIVRE de minimapa, legenda, escala ou selo de zoom!
        pw.Container(
          width: mapW,
          height: mapH,
          decoration: pw.BoxDecoration(
            color: PdfColor.fromInt(0xFFEFF4F9),
            border: pw.Border.all(
              color: PdfColor.fromInt(0xFF94A3B8),
              width: 1.0,
            ),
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
                                    width:
                                        tileDrawSize * (1 << tile.parentLevels),
                                    height:
                                        tileDrawSize * (1 << tile.parentLevels),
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

                      // Camada de fundo (bairros/zonas) abaixo da divisa do cartão
                      for (final bg in backdropPolygons) {
                        final bgColor = PdfColor.fromInt(bg.colorValue);
                        final bgOpacity = backdropFillOpacity.clamp(0.05, 0.50);
                        for (final ring in bg.rings) {
                          if (ring.length < 3) continue;
                          canvas.saveContext();
                          canvas.setGraphicState(
                            PdfGraphicState(fillOpacity: bgOpacity),
                          );
                          canvas.setFillColor(bgColor);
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

                          canvas.saveContext();
                          canvas.setGraphicState(
                            const PdfGraphicState(strokeOpacity: 0.65),
                          );
                          canvas.setStrokeColor(bgColor);
                          canvas.setLineWidth(1.2);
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
                          canvas.restoreContext();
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

                  // Camada 2B: Ícones vetoriais coloridos por categoria para Pontos de Referência
                  if (annotations.isNotEmpty)
                    pw.CustomPaint(
                      size: PdfPoint(mapW, mapH),
                      painter: (canvas, size) {
                        for (final ann in annotations) {
                          final pos = projectScreen(
                            ann.point.latitude,
                            ann.point.longitude,
                          );
                          final cx = pos.x.clamp(10.0, mapW - 10.0);
                          final cy = size.y - pos.y.clamp(10.0, mapH - 10.0);
                          _paintPdfAnnotationGlyph(
                            canvas,
                            cx,
                            cy,
                            ann.category,
                          );
                        }
                      },
                    ),

                  // Camada 2C: Rótulos vetoriais de logradouros sem colisão com pinos/referências/bordas
                  for (final sl in streetLabels)
                    pw.Positioned(
                      left: sl.left,
                      top: sl.top,
                      child: pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1.2,
                        ),
                        decoration: pw.BoxDecoration(
                          color: PdfColor.fromInt(0xECFFFFFF),
                          border: pw.Border.all(
                            color: PdfColor.fromInt(0xFF94A3B8),
                            width: 0.45,
                          ),
                          borderRadius: pw.BorderRadius.circular(3),
                        ),
                        child: pw.Text(
                          sl.label,
                          style: pw.TextStyle(
                            fontSize: 6.1,
                            fontWeight: pw.FontWeight.bold,
                            color: textDark,
                          ),
                        ),
                      ),
                    ),

                  // Camada 3: Etiquetas de Pontos de Referência (posicionamento sem colisão)
                  for (final b in placedAnnBadges)
                    pw.Positioned(
                      left: b.left,
                      top: b.top,
                      child: pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 4.5,
                          vertical: 1.5,
                        ),
                        decoration: pw.BoxDecoration(
                          color: PdfColor.fromInt(b.ann.category.argbColor),
                          border: pw.Border.all(
                            color: PdfColors.white,
                            width: 0.9,
                          ),
                          borderRadius: pw.BorderRadius.circular(4),
                        ),
                        child: pw.Text(
                          b.ann.label.isNotEmpty
                              ? b.ann.label
                              : b.ann.category.label,
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 7.0,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ),
                    ),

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
                          border: pw.Border.all(
                            color: PdfColors.white,
                            width: 1.2,
                          ),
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
                ],
              ),
            ),
          ),
        ),

        // Faixa inferior EXTERNA ao mapa: Legenda (esq.) + Atribuição (dir.)
        pw.Container(
          width: mapW,
          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
          decoration: pw.BoxDecoration(
            color: chromeBg,
            border: pw.Border(
              left: pw.BorderSide(color: chromeBorder, width: 0.8),
              right: pw.BorderSide(color: chromeBorder, width: 0.8),
              bottom: pw.BorderSide(color: chromeBorder, width: 0.8),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Wrap(
                spacing: 8,
                crossAxisAlignment: pw.WrapCrossAlignment.center,
                children: [
                  legendDot(0xFF0284C7, 'Divisa'),
                  legendDot(0xFF16A34A, 'Endereço'),
                  legendDot(0xFFDC2626, 'DNC'),
                  legendDot(0xFFD97706, 'Referência'),
                ],
              ),
              pw.Text(
                anyTileLoaded ? attributionForStyle(tileStyle) : 'Vetorial',
                style: pw.TextStyle(fontSize: 6.4, color: textMuted),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Gera a Folha Clássica S-13-T em A4 Paisagem no estilo executivo do Relatório SC,
  /// com faixa de KPIs, fechamento por região, resumo de campanhas/etiquetas e
  /// todos os ciclos trabalhados no Ano de Serviço selecionado (com tags por designação).
  static Future<Uint8List> generateS13SheetPdfBytes(
    HourglassWorkspace ws, {
    String? tagFilter,
    Set<String> excludedTags = const {},
    String? addressTagFilter,
    String? recordTagFilter,
    bool? recordTagPendingOnly,
    HourglassTerritoryHealthStatus? statusFilter,
    String searchQuery = '',
    HourglassS13SortField sortBy = HourglassS13SortField.priorityNextToWork,
    bool ascending = true,
    int? serviceYear,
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
      recordTagFilter: recordTagFilter,
      recordTagPendingOnly: recordTagPendingOnly,
      statusFilter: statusFilter,
      searchQuery: searchQuery,
      sortBy: sortBy,
      ascending: ascending,
      serviceYear: serviceYear,
    );
    final regionSummaries = ws.buildRegionCoverageSummaries(now: now);
    final scopedHealth = [for (final r in rows) r.health];
    final recordTagSummaries = ws.buildRecordTagCoverageSummaries(
      now: now,
      serviceYear: serviceYear,
      scopeHealth: recordTagFilter != null && recordTagFilter.trim().isNotEmpty
          ? null
          : (scopedHealth.isNotEmpty ? scopedHealth : null),
    );

    final syLabel = serviceYear != null
        ? 'Ano de Serviço $serviceYear (Set/${serviceYear - 1}–Ago/$serviceYear)'
        : 'Todos os Anos de Serviço';
    final congLabel = ws.congregation.name.trim().isNotEmpty
        ? '${ws.congregation.name} (${ws.congregation.number})'
        : 'Congregação · Hourglass Hub';
    final filterDesc = [
      syLabel,
      if (tagFilter != null && tagFilter.trim().isNotEmpty)
        'Região: $tagFilter'
      else
        'Todas as Regiões',
      if (excludedTags.isNotEmpty) 'Exceto: ${excludedTags.join(', ')}',
      if (addressTagFilter != null && addressTagFilter.trim().isNotEmpty)
        'End. tag: $addressTagFilter',
      if (recordTagFilter != null && recordTagFilter.trim().isNotEmpty)
        recordTagPendingOnly == true
            ? 'Pendentes: $recordTagFilter'
            : 'Campanha/Etiqueta: $recordTagFilter',
      if (statusFilter != null) statusFilter.label,
      'Ordem: ${sortBy.label} (${ascending ? 'Crescente' : 'Decrescente'})',
      if (searchQuery.trim().isNotEmpty) 'Busca: "${searchQuery.trim()}"',
    ].join(' · ');

    final maxRecsFound = rows.fold<int>(
      4,
      (prev, r) => math.max(prev, r.chronologicalRecords.length),
    );
    final cycleColsPerRow = maxRecsFound <= 6 ? maxRecsFound : 5;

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

    final navy = PdfColor.fromInt(0xFF0F2744);
    final teal = PdfColor.fromInt(0xFF0D9488);
    final indigo = PdfColor.fromInt(0xFF2563EB);
    final amber = PdfColor.fromInt(0xFFB45309);
    final crimson = PdfColor.fromInt(0xFFB91C1C);
    final slate = PdfColor.fromInt(0xFF475569);
    final border = PdfColor.fromInt(0xFFCBD5E1);
    final lightBg = PdfColor.fromInt(0xFFF8FAFC);

    final activeCardsCount = rows
        .where((r) => !r.health.territory.disabled)
        .length;
    final assignedNowCount = rows
        .where((r) => r.health.activeCheckout != null)
        .length;
    final neverWorkedCount = rows
        .where(
          (r) =>
              r.health.healthStatus ==
              HourglassTerritoryHealthStatus.neverWorked,
        )
        .length;
    final overdue180Count = rows
        .where(
          (r) =>
              r.health.healthStatus ==
              HourglassTerritoryHealthStatus.overdueOver180d,
        )
        .length;
    final workedInSelectionCount = rows
        .where((r) => r.chronologicalRecords.isNotEmpty)
        .length;
    final coveragePct = activeCardsCount > 0
        ? ((workedInSelectionCount / activeCardsCount) * 100).round()
        : 0;
    final totalCycles = rows.fold<int>(
      0,
      (sum, r) => sum + r.chronologicalRecords.length,
    );
    final taggedCycles = rows.fold<int>(
      0,
      (sum, r) =>
          sum +
          r.chronologicalRecords
              .where((rec) => rec.tagObjects.isNotEmpty)
              .length,
    );
    final overallSummary = regionSummaries.isNotEmpty
        ? regionSummaries.first
        : null;
    final issuedStr =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';

    pw.Widget buildCycleCell(HourglassTerritoryRecord? rec, {int? cycleIndex}) {
      if (rec == null) {
        return _cell('—', fontSize: 7.4, color: slate);
      }
      final holder = ws.resolvePersonName(rec.userId);
      final endTxt = rec.isActiveCheckout
          ? 'EM CAMPO'
          : AppDateUtils.formatIsoToBr(rec.end);
      final prefix = cycleIndex != null ? '[C$cycleIndex] ' : '';
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3.5),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          mainAxisSize: pw.MainAxisSize.min,
          children: [
            pw.Text(
              '$prefix$holder',
              style: pw.TextStyle(
                fontSize: 7.3,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 1),
            pw.Text(
              '${AppDateUtils.formatIsoToBr(rec.start)} → $endTxt',
              style: pw.TextStyle(
                fontSize: 6.9,
                fontWeight: rec.isActiveCheckout
                    ? pw.FontWeight.bold
                    : pw.FontWeight.normal,
                color: rec.isActiveCheckout ? indigo : slate,
              ),
            ),
            if (rec.tagObjects.isNotEmpty) ...[
              pw.SizedBox(height: 2.5),
              pw.Wrap(
                spacing: 2.5,
                runSpacing: 2,
                children: [
                  for (final t in rec.tagObjects)
                    if (t.displayName.trim().isNotEmpty)
                      () {
                        final c = _tagThemeColors(t);
                        return pw.Container(
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1.2,
                          ),
                          decoration: pw.BoxDecoration(
                            color: c.bg,
                            border: pw.Border.all(color: c.border, width: 0.5),
                            borderRadius: pw.BorderRadius.circular(6),
                          ),
                          child: pw.Text(
                            t.displayName.trim(),
                            style: pw.TextStyle(
                              fontSize: 6.2,
                              fontWeight: pw.FontWeight.bold,
                              color: c.text,
                            ),
                          ),
                        );
                      }(),
                ],
              ),
            ],
          ],
        ),
      );
    }

    var sectionIndex = 1;

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.fromLTRB(24, 22, 24, 26),
        footer: (ctx) => pw.Container(
          padding: const pw.EdgeInsets.only(top: 5),
          decoration: pw.BoxDecoration(
            border: pw.Border(top: pw.BorderSide(color: border, width: 0.5)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Expanded(
                child: pw.Text(
                  'Folha S-13 Oficial · $congLabel · $filterDesc · Emitido em $issuedStr',
                  style: pw.TextStyle(fontSize: 7.4, color: slate),
                ),
              ),
              pw.Text(
                'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
                style: pw.TextStyle(
                  fontSize: 7.5,
                  fontWeight: pw.FontWeight.bold,
                  color: navy,
                ),
              ),
            ],
          ),
        ),
        build: (ctx) => [
          // Cabeçalho Executivo S-13 no padrão visual do Relatório SC
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 11,
            ),
            decoration: pw.BoxDecoration(
              color: navy,
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: pw.BoxDecoration(
                          color: PdfColor.fromInt(0xFF1E3A8A),
                          borderRadius: pw.BorderRadius.circular(4),
                        ),
                        child: pw.Text(
                          'REGISTRO DE DESIGNAÇÃO DE TERRITÓRIO (FOLHA S-13)',
                          style: pw.TextStyle(
                            fontSize: 7.6,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColor.fromInt(0xFF93C5FD),
                          ),
                        ),
                      ),
                      pw.SizedBox(height: 5),
                      pw.Text(
                        congLabel,
                        style: pw.TextStyle(
                          fontSize: 15,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.white,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        filterDesc,
                        style: pw.TextStyle(
                          fontSize: 7.8,
                          color: PdfColor.fromInt(0xFFDBEAFE),
                        ),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(width: 10),
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromInt(0xFF172554),
                    borderRadius: pw.BorderRadius.circular(6),
                    border: pw.Border.all(
                      color: PdfColor.fromInt(0xFF3B82F6),
                      width: 0.6,
                    ),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        syLabel.toUpperCase(),
                        style: pw.TextStyle(
                          fontSize: 8.3,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.white,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        '${rows.length} cartões · $totalCycles ciclos · $issuedStr',
                        style: pw.TextStyle(
                          fontSize: 7.7,
                          color: PdfColor.fromInt(0xFFDBEAFE),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 8),
          // Faixa de KPI Cards (padrão SC)
          pw.Row(
            children: [
              pw.Expanded(
                child: _s13KpiCard(
                  title: 'CARTÕES S-13 LISTADOS',
                  value: '${rows.length} cartões',
                  subtitle:
                      '$assignedNowCount em campo · $neverWorkedCount nunca trab.',
                  accent: navy,
                  border: border,
                ),
              ),
              pw.SizedBox(width: 7),
              pw.Expanded(
                child: _s13KpiCard(
                  title: 'COBERTURA NO RECORTE',
                  value: '$coveragePct%',
                  subtitle:
                      '$workedInSelectionCount de $activeCardsCount ativos trabalhados',
                  accent: teal,
                  border: border,
                ),
              ),
              pw.SizedBox(width: 7),
              pw.Expanded(
                child: _s13KpiCard(
                  title: 'DESIGNAÇÕES & ETIQUETAS',
                  value: '$totalCycles ciclos',
                  subtitle: taggedCycles > 0
                      ? '$taggedCycles com etiqueta (${recordTagSummaries.map((s) => s.tagName).take(2).join(', ')})'
                      : 'Sem etiquetas de campanha',
                  accent: indigo,
                  border: border,
                ),
              ),
              pw.SizedBox(width: 7),
              pw.Expanded(
                child: _s13KpiCard(
                  title: 'ALERTA & GIRO MÉDIO',
                  value: '$overdue180Count >180d',
                  subtitle: overallSummary?.avgCycleDays != null
                      ? 'Giro médio ${overallSummary!.avgCycleDays!.round()} dias'
                      : 'Sem média de giro',
                  accent: overdue180Count > 0 ? crimson : amber,
                  border: border,
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 10),
          if (regionSummaries.isNotEmpty) ...[
            _s13SectionHeader(
              badge: '${sectionIndex++}',
              title:
                  'ACOMPANHAMENTO DE FECHAMENTO POR REGIÃO (ÚLTIMOS 180 DIAS)',
              accent: indigo,
              border: border,
            ),
            pw.SizedBox(height: 4),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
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
                  () {
                    final rs = regionSummaries[i];
                    final isCityRow =
                        rs.tagName.trim().toLowerCase() == 'cidade';
                    final regionLabel = isCityRow
                        ? '${rs.tagName} ("${rs.totalAddressesCount}" end.)'
                        : rs.tagName;
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i == 0
                            ? PdfColor.fromInt(0xFFEFF6FF)
                            : (i.isOdd ? lightBg : PdfColors.white),
                      ),
                      children: [
                        _cell(regionLabel, bold: true),
                        _cell('${rs.totalTerritories}'),
                        _cell('${rs.workedInPeriodCount}'),
                        _cell(
                          '${(rs.closingProgressRatio * 100).round()}%',
                          bold: true,
                          color: rs.closingProgressRatio >= 0.8 ? teal : navy,
                        ),
                        _cell('${rs.assignedNowCount}'),
                        _cell('${rs.neverWorkedCount}'),
                        _cell(
                          '${rs.overdueOver180dCount}',
                          color: rs.overdueOver180dCount > 0 ? crimson : null,
                        ),
                        _cell(
                          rs.avgCycleDays != null
                              ? '${rs.avgCycleDays!.round()} dias'
                              : '—',
                        ),
                      ],
                    );
                  }(),
              ],
            ),
            pw.SizedBox(height: 10),
          ],
          if (recordTagSummaries.isNotEmpty) ...[
            _s13SectionHeader(
              badge: '${sectionIndex++}',
              title: 'CAMPANHAS & ETIQUETAS DE DESIGNAÇÃO S-13 (FEITOS VS PENDENTES)',
              subtitle: 'Resumo automático das etiquetas aplicadas nas saídas/devoluções S-13 para controle de campanhas e visitas.',
              accent: amber,
              border: border,
            ),
            pw.SizedBox(height: 4),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              columnWidths: const {
                0: pw.FlexColumnWidth(1.2),
                1: pw.FixedColumnWidth(58),
                2: pw.FixedColumnWidth(58),
                3: pw.FixedColumnWidth(62),
                4: pw.FlexColumnWidth(2.6),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell(
                      'Etiqueta / Campanha',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell('Feitos', bold: true, color: PdfColors.white),
                    _cell('Em Campo', bold: true, color: PdfColors.white),
                    _cell('Faltam', bold: true, color: PdfColors.white),
                    _cell(
                      'Territórios que ainda precisam trabalhar',
                      bold: true,
                      color: PdfColors.white,
                    ),
                  ],
                ),
                for (var i = 0; i < recordTagSummaries.length; i++)
                  () {
                    final summary = recordTagSummaries[i];
                    final pendingNums = summary.pendingTerritories
                        .map((h) => h.territory.number)
                        .toList();
                    final pendingPreview = pendingNums.isEmpty
                        ? 'Todos os territórios ativos concluídos!'
                        : (pendingNums.length <= 18
                              ? pendingNums.join(', ')
                              : '${pendingNums.take(18).join(', ')} (+${pendingNums.length - 18} outros)');
                    final c = _tagThemeColors(summary.tag);
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i.isOdd ? lightBg : PdfColors.white,
                      ),
                      children: [
                        pw.Padding(
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 4,
                          ),
                          child: pw.Container(
                            padding: const pw.EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: pw.BoxDecoration(
                              color: c.bg,
                              border: pw.Border.all(
                                color: c.border,
                                width: 0.55,
                              ),
                              borderRadius: pw.BorderRadius.circular(6),
                            ),
                            child: pw.Text(
                              summary.tagName,
                              style: pw.TextStyle(
                                fontSize: 7.4,
                                fontWeight: pw.FontWeight.bold,
                                color: c.text,
                              ),
                            ),
                          ),
                        ),
                        _cell(
                          '${summary.workedTerritoriesCount}/${summary.totalActiveTerritories} (${(summary.progressRatio * 100).round()}%)',
                          bold: true,
                          color: teal,
                        ),
                        _cell('${summary.activeNowCount}'),
                        _cell(
                          '${summary.pendingCount}',
                          bold: true,
                          color: summary.pendingCount > 0 ? amber : teal,
                        ),
                        _cell(
                          pendingPreview,
                          fontSize: 7.4,
                          color: summary.pendingCount == 0 ? teal : slate,
                        ),
                      ],
                    );
                  }(),
              ],
            ),
            pw.SizedBox(height: 10),
          ],
          _s13SectionHeader(
            badge: 'S-13',
            title: 'CARTÃO DE REGISTRO DE DESIGNAÇÃO DE TERRITÓRIO ($syLabel)',
            accent: navy,
            border: border,
          ),
          pw.SizedBox(height: 4),
          pw.Table(
            border: pw.TableBorder.all(color: border, width: 0.6),
            columnWidths: <int, pw.TableColumnWidth>{
              0: const pw.FixedColumnWidth(46),
              1: const pw.FlexColumnWidth(1.15),
              2: const pw.FixedColumnWidth(62),
              for (var c = 0; c < cycleColsPerRow; c++)
                3 + c: const pw.FlexColumnWidth(1.35),
              3 + cycleColsPerRow: const pw.FlexColumnWidth(1.05),
            },
            children: [
              pw.TableRow(
                repeat: true,
                decoration: pw.BoxDecoration(color: navy),
                children: [
                  _cell('Terr. Nº', bold: true, color: PdfColors.white),
                  _cell('Localidade / Tag', bold: true, color: PdfColors.white),
                  _cell('Últ. Concl.', bold: true, color: PdfColors.white),
                  for (var c = 0; c < cycleColsPerRow; c++)
                    _cell(
                      c == cycleColsPerRow - 1 && maxRecsFound <= 6
                          ? 'Ciclo ${c + 1} (Mais Rec.)'
                          : 'Ciclo ${c + 1}',
                      bold: true,
                      color: PdfColors.white,
                    ),
                  _cell('Situação', bold: true, color: PdfColors.white),
                ],
              ),
              for (var i = 0; i < rows.length; i++)
                ...() {
                  final row = rows[i];
                  final recs = row.chronologicalRecords;
                  final stColor = switch (row.health.healthStatus) {
                    HourglassTerritoryHealthStatus.assigned => indigo,
                    HourglassTerritoryHealthStatus.overdueOver180d => crimson,
                    HourglassTerritoryHealthStatus.neverWorked => amber,
                    HourglassTerritoryHealthStatus.recentUnder90d => teal,
                    _ => slate,
                  };
                  final rowCount = math.max(
                    1,
                    (recs.length / cycleColsPerRow).ceil(),
                  );
                  final bgColor = i.isOdd ? lightBg : PdfColors.white;
                  final generated = <pw.TableRow>[];
                  for (var chunk = 0; chunk < rowCount; chunk++) {
                    final offset = chunk * cycleColsPerRow;
                    final cells = List<HourglassTerritoryRecord?>.generate(
                      cycleColsPerRow,
                      (slot) => (offset + slot) < recs.length
                          ? recs[offset + slot]
                          : null,
                    );
                    final isFirst = chunk == 0;
                    generated.add(
                      pw.TableRow(
                        decoration: pw.BoxDecoration(
                          color: isFirst
                              ? bgColor
                              : PdfColor.fromInt(0xFFF1F5F9),
                        ),
                        children: [
                          _cell(
                            isFirst
                                ? row.health.territory.number
                                : '${row.health.territory.number} (cont.)',
                            bold: isFirst,
                            color: isFirst ? navy : slate,
                            fontSize: isFirst ? 8.0 : 7.0,
                          ),
                          _cell(
                            isFirst
                                ? (row.health.territory.locality.isNotEmpty
                                      ? '${row.health.territory.locality}\n(${row.primaryRegionTag})'
                                      : row.primaryRegionTag)
                                : 'Ciclos ${offset + 1}–${math.min(recs.length, offset + cycleColsPerRow)}',
                            color: isFirst ? null : slate,
                            fontSize: isFirst ? 8.0 : 7.0,
                          ),
                          _cell(
                            isFirst
                                ? (row.lastCompletedDateStr.isNotEmpty
                                      ? row.lastCompletedDateStr
                                      : (serviceYear != null ? '—' : 'Nunca'))
                                : '',
                          ),
                          for (var slot = 0; slot < cells.length; slot++)
                            buildCycleCell(
                              cells[slot],
                              cycleIndex: chunk > 0
                                  ? (offset + slot + 1)
                                  : null,
                            ),
                          _cell(
                            isFirst
                                ? (row.health.activeCheckout != null
                                      ? 'Em campo (${math.max(0, now.difference(row.health.activeCheckout!.startDate ?? now).inDays)}d)'
                                      : row.health.healthStatus.label
                                            .split('(')
                                            .first
                                            .trim())
                                : '',
                            bold: isFirst,
                            color: stColor,
                            fontSize: 7.4,
                          ),
                        ],
                      ),
                    );
                  }
                  return generated;
                }(),
            ],
          ),
        ],
      ),
    );

    return pdf.save();
  }

  static pw.Widget _s13SectionHeader({
    required String badge,
    required String title,
    String? subtitle,
    required PdfColor accent,
    required PdfColor border,
  }) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Container(
          padding: const pw.EdgeInsets.only(bottom: 3.5),
          decoration: pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: border, width: 0.7)),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 2,
                ),
                decoration: pw.BoxDecoration(
                  color: accent,
                  borderRadius: pw.BorderRadius.circular(3.5),
                ),
                child: pw.Text(
                  badge,
                  style: pw.TextStyle(
                    fontSize: 7.3,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.white,
                  ),
                ),
              ),
              pw.SizedBox(width: 6),
              pw.Expanded(
                child: pw.Text(
                  title,
                  style: pw.TextStyle(
                    fontSize: 9.2,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColor.fromInt(0xFF0F2744),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (subtitle != null && subtitle.trim().isNotEmpty) ...[
          pw.SizedBox(height: 2.5),
          pw.Text(
            subtitle,
            style: pw.TextStyle(
              fontSize: 7.4,
              color: PdfColor.fromInt(0xFF475569),
            ),
          ),
        ],
      ],
    );
  }

  static pw.Widget _s13KpiCard({
    required String title,
    required String value,
    required String subtitle,
    required PdfColor accent,
    required PdfColor border,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: pw.BoxDecoration(
        color: PdfColors.white,
        borderRadius: pw.BorderRadius.circular(6),
        border: pw.Border.all(color: border, width: 0.6),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Container(
            height: 2.2,
            width: 28,
            decoration: pw.BoxDecoration(
              color: accent,
              borderRadius: pw.BorderRadius.circular(2),
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            title,
            style: pw.TextStyle(
              fontSize: 6.7,
              fontWeight: pw.FontWeight.bold,
              color: PdfColor.fromInt(0xFF64748B),
            ),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: 11.8,
              fontWeight: pw.FontWeight.bold,
              color: PdfColor.fromInt(0xFF0F2744),
            ),
          ),
          pw.SizedBox(height: 1.5),
          pw.Text(
            subtitle,
            style: pw.TextStyle(
              fontSize: 6.9,
              color: PdfColor.fromInt(0xFF475569),
            ),
          ),
        ],
      ),
    );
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

  static ({PdfColor bg, PdfColor border, PdfColor text}) _tagThemeColors(
    HourglassTerritoryTag tag,
  ) {
    final nameLower = tag.displayName.toLowerCase();
    final colLower = tag.color.toLowerCase().trim();
    if (nameLower.contains('campanha') || nameLower.contains('especial')) {
      return (
        bg: PdfColor.fromInt(0xFFFEF3C7),
        border: PdfColor.fromInt(0xFFD97706),
        text: PdfColor.fromInt(0xFF92400E),
      );
    }
    if (nameLower.contains('celebra') || nameLower.contains('memorial')) {
      return (
        bg: PdfColor.fromInt(0xFFEDE9FE),
        border: PdfColor.fromInt(0xFF8B5CF6),
        text: PdfColor.fromInt(0xFF5B21B6),
      );
    }
    if (nameLower.contains('congresso') || nameLower.contains('assembleia')) {
      return (
        bg: PdfColor.fromInt(0xFFDBEAFE),
        border: PdfColor.fromInt(0xFF3B82F6),
        text: PdfColor.fromInt(0xFF1E40AF),
      );
    }
    if (nameLower.contains('viajante') ||
        nameLower.contains('superintendente') ||
        nameLower.contains('visita')) {
      return (
        bg: PdfColor.fromInt(0xFFCCFBF1),
        border: PdfColor.fromInt(0xFF14B8A6),
        text: PdfColor.fromInt(0xFF115E59),
      );
    }
    if (nameLower.contains('ticuna') || nameLower.contains('nativ')) {
      return (
        bg: PdfColor.fromInt(0xFFFEF3C7),
        border: PdfColor.fromInt(0xFFF59E0B),
        text: PdfColor.fromInt(0xFF92400E),
      );
    }
    if (nameLower.contains('comérc') ||
        nameLower.contains('comerc') ||
        nameLower.contains('loja')) {
      return (
        bg: PdfColor.fromInt(0xFFDBEAFE),
        border: PdfColor.fromInt(0xFF3B82F6),
        text: PdfColor.fromInt(0xFF1E40AF),
      );
    }
    if (nameLower.contains('interess') ||
        nameLower.contains('estudo') ||
        nameLower.contains('revisita') ||
        colLower == 'success') {
      return (
        bg: PdfColor.fromInt(0xFFDCFCE7),
        border: PdfColor.fromInt(0xFF22C55E),
        text: PdfColor.fromInt(0xFF166534),
      );
    }
    if (nameLower.contains('espanhol') || nameLower.contains('estrangeir')) {
      return (
        bg: PdfColor.fromInt(0xFFEDE9FE),
        border: PdfColor.fromInt(0xFF8B5CF6),
        text: PdfColor.fromInt(0xFF5B21B6),
      );
    }
    if (nameLower.contains('surdo') || nameLower.contains('libras')) {
      return (
        bg: PdfColor.fromInt(0xFFE0E7FF),
        border: PdfColor.fromInt(0xFF6366F1),
        text: PdfColor.fromInt(0xFF3730A3),
      );
    }
    if (nameLower.contains('cachorro') ||
        nameLower.contains('portão') ||
        nameLower.contains('portao') ||
        nameLower.contains('cuidado') ||
        nameLower.contains('dnc') ||
        colLower == 'danger') {
      return (
        bg: PdfColor.fromInt(0xFFFEE2E2),
        border: PdfColor.fromInt(0xFFEF4444),
        text: PdfColor.fromInt(0xFF991B1B),
      );
    }
    if (nameLower.contains('fechada') ||
        nameLower.contains('ausente') ||
        colLower == 'secondary' ||
        colLower == 'light') {
      return (
        bg: PdfColor.fromInt(0xFFF1F5F9),
        border: PdfColor.fromInt(0xFF64748B),
        text: PdfColor.fromInt(0xFF334155),
      );
    }
    if (nameLower.contains('apart') ||
        nameLower.contains('rio') ||
        nameLower.contains('fluvial') ||
        colLower == 'info') {
      return (
        bg: PdfColor.fromInt(0xFFCCFBF1),
        border: PdfColor.fromInt(0xFF14B8A6),
        text: PdfColor.fromInt(0xFF115E59),
      );
    }
    if (colLower == 'warning') {
      return (
        bg: PdfColor.fromInt(0xFFFFEDD5),
        border: PdfColor.fromInt(0xFFF97316),
        text: PdfColor.fromInt(0xFF9A3412),
      );
    }
    const palette = [
      (0xFFE0F2FE, 0xFF0284C7, 0xFF075985),
      (0xFFFCE7F3, 0xFFEC4899, 0xFF9D174D),
      (0xFFFEF9C3, 0xFFEAB308, 0xFF854D0E),
      (0xFFECFCCB, 0xFF84CC16, 0xFF3F6212),
      (0xFFF3E8FF, 0xFFA855F7, 0xFF6B21A8),
      (0xFFFFE4E6, 0xFFF43F5E, 0xFF9F1239),
    ];
    final p = palette[nameLower.hashCode.abs() % palette.length];
    return (
      bg: PdfColor.fromInt(p.$1),
      border: PdfColor.fromInt(p.$2),
      text: PdfColor.fromInt(p.$3),
    );
  }

  static pw.Widget _buildTagBadgesCell(
    List<HourglassTerritoryTag> tags,
    PdfColor slate,
  ) {
    if (tags.isEmpty) {
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        child: pw.Text('—', style: pw.TextStyle(fontSize: 7.5, color: slate)),
      );
    }
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3.5),
      child: pw.Wrap(
        spacing: 3,
        runSpacing: 2.5,
        children: [
          for (final t in tags)
            if (t.displayName.trim().isNotEmpty)
              () {
                final c = _tagThemeColors(t);
                return pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 4.5,
                    vertical: 1.5,
                  ),
                  decoration: pw.BoxDecoration(
                    color: c.bg,
                    border: pw.Border.all(color: c.border, width: 0.55),
                    borderRadius: pw.BorderRadius.circular(8),
                  ),
                  child: pw.Text(
                    t.displayName.trim(),
                    style: pw.TextStyle(
                      fontSize: 6.9,
                      fontWeight: pw.FontWeight.bold,
                      color: c.text,
                    ),
                  ),
                );
              }(),
        ],
      ),
    );
  }

  /// Estima a largura/altura da pílula de rótulo de logradouro (usada pelo
  /// algoritmo anti-colisão e verificada em testes de regressão).
  static ({double width, double height}) estimateStreetLabelBox(String label) {
    return (width: math.max(38.0, label.length * 3.8 + 10.0), height: 11.5);
  }

  /// Posiciona rótulos vetoriais de logradouros evitando bordas do mapa, pinos,
  /// caixas bloqueadas (ex.: marcadores/etiquetas de referência) e outros rótulos.
  static List<({String label, double left, double top})>
  computeStreetLabelOverlays(
    List<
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
    pins, {
    required double mapW,
    required double mapH,
    List<({double l, double t, double r, double b})> blockedRects = const [],
  }) {
    final buckets =
        <String, ({String display, List<({double x, double y})> pts})>{};
    for (final p in pins) {
      final rawTitle = p.address.displayTitle.trim();
      if (rawTitle.isEmpty) continue;
      // Ignora códigos numéricos puros como "D001"
      if (RegExp(r'^[A-Za-z]?\d{1,5}$').hasMatch(rawTitle)) continue;
      var street = rawTitle.split(',').first.trim();
      street = street
          .replaceFirst(RegExp(r'\s+n?[°º]?\s*\d+[A-Za-z]?$'), '')
          .trim();
      if (street.length < 4) continue;
      if (street.length > 32) {
        street = '${street.substring(0, 31).trimRight()}…';
      }
      final key = street.toLowerCase();
      buckets.putIfAbsent(key, () => (display: street, pts: []));
      buckets[key]!.pts.add((x: p.pinX, y: p.pinY));
    }

    const edgeMargin = 6.0;
    const pinHalfBox = 13.5;
    const blockedGap = 2.0;
    const labelGap = 4.0;

    bool overlaps(
      ({double l, double t, double r, double b}) a,
      ({double l, double t, double r, double b}) b,
      double gap,
    ) {
      return a.l - gap < b.r &&
          a.r + gap > b.l &&
          a.t - gap < b.b &&
          a.b + gap > b.t;
    }

    final placed = <({String label, double left, double top})>[];
    final placedRects = <({double l, double t, double r, double b})>[];
    final sortedEntries = buckets.values.toList()
      ..sort((a, b) => b.pts.length.compareTo(a.pts.length));

    for (final b in sortedEntries) {
      if (placed.length >= 8) break;
      final avgX = b.pts.fold<double>(0, (s, p) => s + p.x) / b.pts.length;
      final avgY = b.pts.fold<double>(0, (s, p) => s + p.y) / b.pts.length;
      final box = estimateStreetLabelBox(b.display);
      final estW = box.width;
      final estH = box.height;

      // Testa centróide primeiro e, se congestionado, cada pino do logradouro.
      final anchors = <({double x, double y})>[(x: avgX, y: avgY), ...b.pts];

      ({double l, double t, double r, double b})? chosen;
      for (final a in anchors) {
        final candidates = <(double, double)>[
          (a.x - estW / 2.0, a.y - 11.0 - estH), // acima
          (a.x - estW / 2.0, a.y + 11.0), // abaixo
          (a.x + 12.0, a.y - estH / 2.0), // direita
          (a.x - 12.0 - estW, a.y - estH / 2.0), // esquerda
          (a.x + 6.0, a.y - 14.0 - estH), // diagonal superior direita
          (a.x - estW - 6.0, a.y - 14.0 - estH), // diagonal superior esquerda
          (a.x + 6.0, a.y + 14.0), // diagonal inferior direita
          (a.x - estW - 6.0, a.y + 14.0), // diagonal inferior esquerda
          (a.x - estW / 2.0, a.y - 25.0 - estH), // mais acima
          (a.x - estW / 2.0, a.y + 25.0), // mais abaixo
        ];
        for (final (cl, ct) in candidates) {
          final rect = (l: cl, t: ct, r: cl + estW, b: ct + estH);
          if (rect.l < edgeMargin ||
              rect.t < edgeMargin ||
              rect.r > mapW - edgeMargin ||
              rect.b > mapH - edgeMargin) {
            continue;
          }
          final hitsPin = pins.any(
            (p) => overlaps(rect, (
              l: p.pinX - pinHalfBox,
              t: p.pinY - pinHalfBox,
              r: p.pinX + pinHalfBox,
              b: p.pinY + pinHalfBox,
            ), 0.0),
          );
          if (hitsPin) continue;
          if (blockedRects.any((o) => overlaps(rect, o, blockedGap))) continue;
          if (placedRects.any((o) => overlaps(rect, o, labelGap))) continue;
          chosen = rect;
          break;
        }
        if (chosen != null) break;
      }

      if (chosen != null) {
        placed.add((label: b.display, left: chosen.l, top: chosen.t));
        placedRects.add(chosen);
      }
    }
    return placed;
  }

  static void _paintPdfAnnotationGlyph(
    PdfGraphics canvas,
    double cx,
    double cy,
    HourglassMapAnnotationCategory cat,
  ) {
    final fill = PdfColor.fromInt(cat.argbColor);
    const white = PdfColors.white;
    switch (cat) {
      case HourglassMapAnnotationCategory.caution:
        // Triângulo de alerta vermelho com ponto de exclamação branco
        canvas.setFillColor(fill);
        canvas.setStrokeColor(white);
        canvas.setLineWidth(1.0);
        canvas.moveTo(cx, cy + 7.5);
        canvas.lineTo(cx - 7.0, cy - 5.5);
        canvas.lineTo(cx + 7.0, cy - 5.5);
        canvas.closePath();
        canvas.fillAndStrokePath();
        canvas.setStrokeColor(white);
        canvas.setLineWidth(1.3);
        canvas.drawLine(cx, cy + 3.0, cx, cy - 1.5);
        canvas.strokePath();
        canvas.setFillColor(white);
        canvas.drawEllipse(cx, cy - 3.3, 0.9, 0.9);
        canvas.fillPath();
      case HourglassMapAnnotationCategory.waterAccess:
        // Triângulo náutico teal
        canvas.setFillColor(fill);
        canvas.setStrokeColor(white);
        canvas.setLineWidth(1.0);
        canvas.moveTo(cx, cy + 7.5);
        canvas.lineTo(cx - 6.5, cy - 5.0);
        canvas.lineTo(cx + 6.5, cy - 5.0);
        canvas.closePath();
        canvas.fillAndStrokePath();
        canvas.setStrokeColor(white);
        canvas.setLineWidth(1.1);
        canvas.drawLine(cx - 3.0, cy - 1.8, cx + 3.0, cy - 1.8);
        canvas.strokePath();
      case HourglassMapAnnotationCategory.commerce:
        // Quadrado âmbar com linha de toldo
        canvas.setFillColor(fill);
        canvas.setStrokeColor(white);
        canvas.setLineWidth(1.0);
        canvas.drawRect(cx - 5.5, cy - 5.5, 11.0, 11.0);
        canvas.fillAndStrokePath();
        canvas.setStrokeColor(white);
        canvas.setLineWidth(1.2);
        canvas.drawLine(cx - 3.5, cy + 2.0, cx + 3.5, cy + 2.0);
        canvas.strokePath();
      case HourglassMapAnnotationCategory.landmark:
        // Estrela / losango cruz roxo (Escola / Igreja / Marco)
        canvas.setFillColor(fill);
        canvas.setStrokeColor(white);
        canvas.setLineWidth(1.0);
        canvas.drawEllipse(cx, cy, 6.5, 6.5);
        canvas.fillAndStrokePath();
        canvas.setStrokeColor(white);
        canvas.setLineWidth(1.3);
        canvas.drawLine(cx - 3.2, cy, cx + 3.2, cy);
        canvas.strokePath();
        canvas.drawLine(cx, cy - 3.2, cx, cy + 3.2);
        canvas.strokePath();
      case HourglassMapAnnotationCategory.hall:
        // Círculo duplo verde (Salão / Base)
        canvas.setFillColor(fill);
        canvas.setStrokeColor(white);
        canvas.setLineWidth(1.1);
        canvas.drawEllipse(cx, cy, 6.8, 6.8);
        canvas.fillAndStrokePath();
        canvas.setFillColor(white);
        canvas.drawEllipse(cx, cy, 2.5, 2.5);
        canvas.fillPath();
      case HourglassMapAnnotationCategory.meetingPoint:
        // Diamante azul (Ponto de Saída)
        canvas.setFillColor(fill);
        canvas.setStrokeColor(white);
        canvas.setLineWidth(1.0);
        canvas.moveTo(cx, cy + 7.2);
        canvas.lineTo(cx + 6.8, cy);
        canvas.lineTo(cx, cy - 7.2);
        canvas.lineTo(cx - 6.8, cy);
        canvas.closePath();
        canvas.fillAndStrokePath();
        canvas.setFillColor(white);
        canvas.drawEllipse(cx, cy, 2.0, 2.0);
        canvas.fillPath();
    }
  }
}
