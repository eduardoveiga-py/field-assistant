import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/app_logger.dart';
import '../core/date_utils.dart';
import '../official_docs/official_doc_fonts.dart';
import '../territory/tile_cache/tile_cache_service.dart';
import 'hourglass_map_pdf_service.dart';
import 'hourglass_map_projection.dart';
import 'hourglass_models.dart';

enum PosterColorMode { distinct, health, region }

/// Configuração do título grande opcional e móvel exibido sobre o Mapa Poster PDF.
class PosterCustomTitleConfig {
  final String text;
  final String fontId;
  final double fontSizePt;
  final bool bold;
  final bool italic;
  final int colorInt;
  final bool withBackgroundBox;

  /// Posição normalizada dentro da área do mapa (`0.0..1.0`).
  final double posX;
  final double posY;

  const PosterCustomTitleConfig({
    this.text = '',
    this.fontId = 'lato',
    this.fontSizePt = 56,
    this.bold = true,
    this.italic = false,
    this.colorInt = 0xFF0F172A,
    this.withBackgroundBox = true,
    this.posX = 0.5,
    this.posY = 0.08,
  });

  bool get isVisible => text.trim().isNotEmpty;

  PosterCustomTitleConfig copyWith({
    String? text,
    String? fontId,
    double? fontSizePt,
    bool? bold,
    bool? italic,
    int? colorInt,
    bool? withBackgroundBox,
    double? posX,
    double? posY,
  }) => PosterCustomTitleConfig(
    text: text ?? this.text,
    fontId: fontId ?? this.fontId,
    fontSizePt: (fontSizePt ?? this.fontSizePt).clamp(18, 220),
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    colorInt: colorInt ?? this.colorInt,
    withBackgroundBox: withBackgroundBox ?? this.withBackgroundBox,
    posX: (posX ?? this.posX).clamp(0.05, 0.95),
    posY: (posY ?? this.posY).clamp(0.04, 0.96),
  );
}

/// Estimativa física e de resolução antes de baixar os azulejos do Mapa Poster em PDF.
class PosterMapEstimate {
  final HourglassGeoBounds? bounds;
  final double effectiveZoom;
  final int tileZoom;
  final int distanceMeters;
  final double mapWidthPt;
  final double mapHeightPt;
  final double pageWidthPt;
  final double pageHeightPt;
  final int minTx;
  final int maxTx;
  final int minTy;
  final int maxTy;
  final int tileCount;
  final int territoryCount;
  final int polygonCount;
  final int addressCount;
  final int dncCount;
  final bool pageScaledToPdfLimit;

  const PosterMapEstimate({
    required this.bounds,
    required this.effectiveZoom,
    required this.tileZoom,
    required this.distanceMeters,
    required this.mapWidthPt,
    required this.mapHeightPt,
    required this.pageWidthPt,
    required this.pageHeightPt,
    required this.minTx,
    required this.maxTx,
    required this.minTy,
    required this.maxTy,
    required this.tileCount,
    required this.territoryCount,
    required this.polygonCount,
    required this.addressCount,
    required this.dncCount,
    required this.pageScaledToPdfLimit,
  });

  bool get hasGeometry => bounds != null;

  /// Dimensões físicas aproximadas em centímetros (72 pt = 2,54 cm).
  double get widthCm => (pageWidthPt / 72.0) * 2.54;
  double get heightCm => (pageHeightPt / 72.0) * 2.54;

  /// True quando a área é grande demais para baixar rapidamente em rede móvel.
  bool get isLargeTileGrid => tileCount > 250;
  bool get exceedsHardTileCap =>
      tileCount > HourglassPosterPdfService.hardMaxTiles;
}

/// Gerador de **Mapa Poster em PDF de Alta Definição** (escala travada em 50m por padrão):
/// - Mantém o zoom de detalhe urbano (nomes de ruas, quadras e pontos de referência);
/// - Dimensiona a página PDF dinamicamente para caber 100% do território / localidade / base sem cortar nada;
/// - Desenha polígonos, rótulos, referências e pinos de endereço/DNC em **vetor puro** sobre os tiles raster,
///   permitindo dar zoom máximo no leitor de PDF sem perder nitidez em nenhum detalhe.
class HourglassPosterPdfService {
  HourglassPosterPdfService._();

  static const double pageMarginPt = 28.0;
  static const double headerHeightPt = 58.0;
  static const double footerHeightPt = 44.0;

  /// Limite seguro da especificação PDF 1.4/1.7 (200 polegadas = 14.400 pt).
  /// Mantemos margem de segurança em 14.000 pt para compatibilidade total com iPad/Preview/Adobe/Chrome.
  static const double maxPdfPagePt = 14000.0;

  /// Teto padrão de tiles para proteger memória/tempo em áreas rurais gigantes.
  static const int hardMaxTiles = 1600;

  static const double _minMapWidthPt = 540.0;
  static const double _minMapHeightPt = 360.0;

  /// Calcula bounding box combinada (polígonos + anotações + endereços válidos não-(0,0)).
  static HourglassGeoBounds? computeCombinedBounds(
    HourglassWorkspace ws,
    List<HourglassTerritory> territories, {
    bool includeAddresses = true,
    bool includeAnnotations = true,
  }) {
    final terrIds = {for (final t in territories) t.id};
    var minLat = double.infinity;
    var maxLat = -double.infinity;
    var minLon = double.infinity;
    var maxLon = -double.infinity;
    var found = false;

    void includePt(double lat, double lon) {
      if (!lat.isFinite || !lon.isFinite) return;
      if (lat == 0 && lon == 0) return;
      if (lat.abs() > 85.0 || lon.abs() > 180.0) return;
      found = true;
      if (lat < minLat) minLat = lat;
      if (lat > maxLat) maxLat = lat;
      if (lon < minLon) minLon = lon;
      if (lon > maxLon) maxLon = lon;
    }

    for (final t in territories) {
      for (final ring in t.extractPolygons()) {
        for (final p in ring) {
          includePt(p.latitude, p.longitude);
        }
      }
      if (includeAnnotations) {
        for (final ann in t.extractAnnotations()) {
          includePt(ann.point.latitude, ann.point.longitude);
        }
      }
    }

    if (includeAddresses) {
      for (final a in ws.territoryAddresses) {
        if (!terrIds.contains(a.territoryId)) continue;
        if (a.hideOnMap || !a.hasValidCoordinates) continue;
        includePt(a.latitude!, a.longitude!);
      }
    }

    if (!found) return null;
    // Margem mínima de ~70m para que rótulos/pinos nas extremidades nunca fiquem colados na borda.
    const minPadDeg = 0.00065;
    final latSpan = maxLat - minLat;
    final lonSpan = maxLon - minLon;
    final padLat = math.max(minPadDeg, latSpan * 0.06);
    final padLon = math.max(minPadDeg, lonSpan * 0.06);
    return HourglassGeoBounds(
      minLat: (minLat - padLat).clamp(-85.0, 85.0),
      maxLat: (maxLat + padLat).clamp(-85.0, 85.0),
      minLon: (minLon - padLon).clamp(-180.0, 180.0),
      maxLon: (maxLon + padLon).clamp(-180.0, 180.0),
    );
  }

  /// Calcula estimativa instantânea de tamanho do PDF (cm × cm), zoom e nº de azulejos.
  static PosterMapEstimate estimatePoster(
    HourglassWorkspace ws,
    List<HourglassTerritory> territories, {
    int distanceMeters = 50,
    bool preferStreetDetail = true,
    bool includeAddresses = true,
    bool includeAnnotations = true,
  }) {
    final terrIds = {for (final t in territories) t.id};
    final polygonCount = territories.fold<int>(
      0,
      (s, t) => s + t.extractPolygons().length,
    );
    final addrs = ws.territoryAddresses
        .where((a) => terrIds.contains(a.territoryId))
        .toList();
    final dncCount = addrs.where((a) => a.dnc).length;

    final bounds = computeCombinedBounds(
      ws,
      territories,
      includeAddresses: includeAddresses,
      includeAnnotations: includeAnnotations,
    );
    if (bounds == null) {
      return PosterMapEstimate(
        bounds: null,
        effectiveZoom: 17.5,
        tileZoom: 18,
        distanceMeters: distanceMeters,
        mapWidthPt: _minMapWidthPt,
        mapHeightPt: _minMapHeightPt,
        pageWidthPt: _minMapWidthPt + pageMarginPt * 2,
        pageHeightPt:
            _minMapHeightPt +
            headerHeightPt +
            footerHeightPt +
            pageMarginPt * 2,
        minTx: 0,
        maxTx: 0,
        minTy: 0,
        maxTy: 0,
        tileCount: 0,
        territoryCount: territories.length,
        polygonCount: polygonCount,
        addressCount: addrs.length,
        dncCount: dncCount,
        pageScaledToPdfLimit: false,
      );
    }

    final effectiveZoom = HourglassMapProjection.zoomForScaleDistance(
      latitude: bounds.center.latitude,
      distanceMeters: distanceMeters,
      minZoom: 10.5,
      maxZoom: 18.5,
    );

    final rawMinPx = HourglassMapProjection.lon2pixelX(
      bounds.minLon,
      effectiveZoom,
    );
    final rawMaxPx = HourglassMapProjection.lon2pixelX(
      bounds.maxLon,
      effectiveZoom,
    );
    final rawMinPy = HourglassMapProjection.lat2pixelY(
      bounds.maxLat,
      effectiveZoom,
    );
    final rawMaxPy = HourglassMapProjection.lat2pixelY(
      bounds.minLat,
      effectiveZoom,
    );

    var mapW = math.max(_minMapWidthPt, (rawMaxPx - rawMinPx).abs());
    var mapH = math.max(_minMapHeightPt, (rawMaxPy - rawMinPy).abs());

    // Garante que a página caiba dentro do limite da especificação PDF (14.000 pt).
    var pageW = mapW + pageMarginPt * 2;
    var pageH = mapH + headerHeightPt + footerHeightPt + pageMarginPt * 2;
    var scaledToLimit = false;
    if (pageW > maxPdfPagePt || pageH > maxPdfPagePt) {
      scaledToLimit = true;
      final sx = (maxPdfPagePt - pageMarginPt * 2) / mapW;
      final sy =
          (maxPdfPagePt - headerHeightPt - footerHeightPt - pageMarginPt * 2) /
          mapH;
      final factor = math.min(sx, sy);
      mapW *= factor;
      mapH *= factor;
      pageW = mapW + pageMarginPt * 2;
      pageH = mapH + headerHeightPt + footerHeightPt + pageMarginPt * 2;
    }

    // Tile zoom urbano (Z18/Z17) para máxima leitura de nomes de ruas.
    var tileZoom = effectiveZoom.round().clamp(11, 18);
    if (preferStreetDetail && distanceMeters <= 100) {
      tileZoom = math
          .max(tileZoom, distanceMeters <= 50 ? 18 : 17)
          .clamp(11, 18);
    }

    final minTx = HourglassMapProjection.lon2tileX(bounds.minLon, tileZoom);
    final maxTx = HourglassMapProjection.lon2tileX(bounds.maxLon, tileZoom);
    final minTy = HourglassMapProjection.lat2tileY(bounds.maxLat, tileZoom);
    final maxTy = HourglassMapProjection.lat2tileY(bounds.minLat, tileZoom);
    final tileCount = (maxTx - minTx + 1) * (maxTy - minTy + 1);

    return PosterMapEstimate(
      bounds: bounds,
      effectiveZoom: effectiveZoom,
      tileZoom: tileZoom,
      distanceMeters: distanceMeters,
      mapWidthPt: mapW,
      mapHeightPt: mapH,
      pageWidthPt: pageW,
      pageHeightPt: pageH,
      minTx: minTx,
      maxTx: maxTx,
      minTy: minTy,
      maxTy: maxTy,
      tileCount: tileCount,
      territoryCount: territories.length,
      polygonCount: polygonCount,
      addressCount: addrs.length,
      dncCount: dncCount,
      pageScaledToPdfLimit: scaledToLimit,
    );
  }

  /// Gera PDF em página única dinâmica com zoom travado em [distanceMeters] (50m padrão),
  /// sem cortar nenhuma área ou endereço e com gráficos vetoriais de máxima nitidez.
  static Future<Uint8List> generatePosterPdfBytes(
    HourglassWorkspace ws,
    List<HourglassTerritory> territories, {
    String? documentTitle,
    int distanceMeters = 50,
    MapLayerStyle tileStyle = MapLayerStyle.standard,
    PosterColorMode colorMode = PosterColorMode.distinct,
    bool includeTiles = true,
    bool preferStreetDetail = true,
    bool includeTerritoryLabels = true,
    bool includeAddresses = true,
    bool includeAnnotations = true,
    bool allowLargeTileGrid = false,
    PosterCustomTitleConfig? customTitle,
    HourglassTileFetcher? tileFetcher,
    void Function(int done, int total, String stage)? onProgress,
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final caladea = await OfficialDocFonts.loadPdfBundle('caladea');
    final titleFontBundle = (customTitle != null && customTitle.isVisible)
        ? await OfficialDocFonts.loadPdfBundle(customTitle.fontId)
        : null;
    final estimate = estimatePoster(
      ws,
      territories,
      distanceMeters: distanceMeters,
      preferStreetDetail: preferStreetDetail,
      includeAddresses: includeAddresses,
      includeAnnotations: includeAnnotations,
    );

    final congLabel = ws.congregation.name.trim().isNotEmpty
        ? '${ws.congregation.name} (${ws.congregation.number})'
        : 'Congregação · Hourglass Hub';
    final title =
        documentTitle ??
        (territories.length == 1
            ? 'Mapa Poster ${distanceMeters}m — Cartão ${territories.first.number}'
            : 'Mapa Poster ${distanceMeters}m — ${territories.length} cartões');

    final pdf = pw.Document(
      title: title,
      author: congLabel,
      theme: pw.ThemeData.withFont(
        base: sans.base,
        bold: sans.bold,
        italic: sans.italic,
        boldItalic: sans.boldItalic,
        fontFallback: [sans.base, sans.bold, caladea.base, caladea.bold],
      ),
    );

    final bounds = estimate.bounds;
    if (bounds == null) {
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (_) => pw.Center(
            child: pw.Text(
              'Nenhum território selecionado possui polígonos, referências ou coordenadas GPS válidas.',
              style: pw.TextStyle(fontSize: 13),
            ),
          ),
        ),
      );
      return pdf.save();
    }

    // Se a grade de tiles ultrapassar o limite seguro e o usuário não forçou explicitamente,
    // ajusta automaticamente apenas o tileZoom para caber em hardMaxTiles sem falhar por OOM.
    var activeTileZoom = estimate.tileZoom;
    var minTx = estimate.minTx;
    var maxTx = estimate.maxTx;
    var minTy = estimate.minTy;
    var maxTy = estimate.maxTy;
    if (!allowLargeTileGrid) {
      while ((maxTx - minTx + 1) * (maxTy - minTy + 1) > hardMaxTiles &&
          activeTileZoom > 11) {
        activeTileZoom--;
        minTx = HourglassMapProjection.lon2tileX(bounds.minLon, activeTileZoom);
        maxTx = HourglassMapProjection.lon2tileX(bounds.maxLon, activeTileZoom);
        minTy = HourglassMapProjection.lat2tileY(bounds.maxLat, activeTileZoom);
        maxTy = HourglassMapProjection.lat2tileY(bounds.minLat, activeTileZoom);
      }
    }

    final totalTiles = (maxTx - minTx + 1) * (maxTy - minTy + 1);
    final loadedTiles = <({int tx, int ty, pw.MemoryImage img})>[];

    if (includeTiles && totalTiles > 0) {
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

      final coords = <(int, int)>[
        for (var ty = minTy; ty <= maxTy; ty++)
          for (var tx = minTx; tx <= maxTx; tx++) (tx, ty),
      ];

      var completed = 0;
      onProgress?.call(0, totalTiles, 'Baixando azulejos em alta definição...');
      const batchSize = 8;
      for (var i = 0; i < coords.length; i += batchSize) {
        final chunk = coords.skip(i).take(batchSize).toList();
        await Future.wait(
          chunk.map((c) async {
            final tx = c.$1;
            final ty = c.$2;
            try {
              // Assinatura obrigatória: fetcher(z, x, y, style)
              var bytes = await fetcher(activeTileZoom, tx, ty, tileStyle);
              if (!HourglassMapPdfService.isValidRasterImage(bytes) &&
                  activeTileZoom > 16) {
                bytes = await fetcher(
                  activeTileZoom - 1,
                  tx >> 1,
                  ty >> 1,
                  tileStyle,
                );
              }
              if (HourglassMapPdfService.isValidRasterImage(bytes)) {
                loadedTiles.add((tx: tx, ty: ty, img: pw.MemoryImage(bytes!)));
              }
            } catch (e, st) {
              AppLogger.debug(
                'Tile poster indisponível z=$activeTileZoom x=$tx y=$ty: $e',
                st,
              );
            } finally {
              completed++;
              onProgress?.call(
                completed,
                totalTiles,
                'Baixando azulejos ($completed/$totalTiles)...',
              );
            }
          }),
        );
      }
    }

    onProgress?.call(totalTiles, totalTiles, 'Montando PDF vetorial...');

    final mapW = estimate.mapWidthPt;
    final mapH = estimate.mapHeightPt;
    final rawMinPx = HourglassMapProjection.lon2pixelX(
      bounds.minLon,
      activeTileZoom,
    );
    final rawMaxPx = HourglassMapProjection.lon2pixelX(
      bounds.maxLon,
      activeTileZoom,
    );
    final rawMinPy = HourglassMapProjection.lat2pixelY(
      bounds.maxLat,
      activeTileZoom,
    );
    final rawMaxPy = HourglassMapProjection.lat2pixelY(
      bounds.minLat,
      activeTileZoom,
    );
    final spanPx = math.max(1.0, rawMaxPx - rawMinPx);
    final spanPy = math.max(1.0, rawMaxPy - rawMinPy);
    // Preserva proporção exata (sem distorcer ruas/quadras!).
    final scale = math.min(mapW / spanPx, mapH / spanPy);
    final drawW = spanPx * scale;
    final drawH = spanPy * scale;
    final offsetX = (mapW - drawW) / 2.0;
    final offsetY = (mapH - drawH) / 2.0;

    ({double x, double y}) project(double lat, double lon) {
      final wx = HourglassMapProjection.lon2pixelX(lon, activeTileZoom);
      final wy = HourglassMapProjection.lat2pixelY(lat, activeTileZoom);
      return (
        x: offsetX + (wx - rawMinPx) * scale,
        y: offsetY + (wy - rawMinPy) * scale,
      );
    }

    final tileDrawSize = HourglassMapProjection.tileSize * scale;
    final healthById = {
      for (final h in ws.buildTerritoryHealthList()) h.territory.id: h,
    };
    final addrsByTid = <int, List<HourglassTerritoryAddress>>{};
    for (final a in ws.territoryAddresses) {
      addrsByTid.putIfAbsent(a.territoryId, () => []).add(a);
    }

    PdfColor resolveColor(HourglassTerritory t, int index) {
      if (colorMode == PosterColorMode.health) {
        final st = healthById[t.id]?.healthStatus;
        final argb = switch (st) {
          HourglassTerritoryHealthStatus.assigned => 0xFF2563EB,
          HourglassTerritoryHealthStatus.overdueOver180d => 0xFFDC2626,
          HourglassTerritoryHealthStatus.due90To180d => 0xFFEA580C,
          HourglassTerritoryHealthStatus.recentUnder90d => 0xFF16A34A,
          HourglassTerritoryHealthStatus.neverWorked => 0xFF64748B,
          _ => 0xFF94A3B8,
        };
        return PdfColor.fromInt(argb);
      }
      if (colorMode == PosterColorMode.region) {
        final argb = t.tagObjects.isNotEmpty
            ? t.tagObjects.first.resolvedColorInt
            : HourglassTerritoryTag(name: t.locality).resolvedColorInt;
        return PdfColor.fromInt(argb);
      }
      return PdfColor.fromInt(t.resolvedPolygonColorInt(fallbackIndex: index));
    }

    final scaleBar = HourglassMapProjection.chooseScaleBar(
      latitude: bounds.center.latitude,
      zoom: activeTileZoom,
      scale: scale,
    );

    final navy = PdfColor.fromInt(0xFF0F172A);
    final slate = PdfColor.fromInt(0xFF475569);
    final todayBr = AppDateUtils.formatDate(DateTime.now());
    final dimsText =
        '${estimate.widthCm.toStringAsFixed(0)} × ${estimate.heightCm.toStringAsFixed(0)} cm';

    // Escala proporcional de marcadores/rótulos para leitura confortável em qualquer poster
    final pinRadius = territories.length == 1 ? 8.5 : 6.0;
    final strokeW = territories.length == 1 ? 2.6 : 2.0;

    final pageFormat = PdfPageFormat(
      estimate.pageWidthPt,
      estimate.pageHeightPt,
      marginAll: pageMarginPt,
    );

    pdf.addPage(
      pw.Page(
        pageFormat: pageFormat,
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            // Cabeçalho
            pw.Container(
              height: headerHeightPt - 8,
              margin: const pw.EdgeInsets.only(bottom: 8),
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 8,
              ),
              decoration: pw.BoxDecoration(
                color: navy,
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      mainAxisAlignment: pw.MainAxisAlignment.center,
                      children: [
                        pw.Text(
                          title,
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 16,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.Text(
                          '$congLabel · Escala alvo ${distanceMeters}m (Z$activeTileZoom) · $todayBr',
                          style: const pw.TextStyle(
                            color: PdfColors.grey300,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    children: [
                      pw.Text(
                        '${estimate.territoryCount} cartão(ões) · ${estimate.addressCount} end. (${estimate.dncCount} DNC)',
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 10.5,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        'Folha: $dimsText · ${loadedTiles.length}/$totalTiles azulejos${estimate.pageScaledToPdfLimit ? ' (ajustado ao limite PDF)' : ''}',
                        style: const pw.TextStyle(
                          color: PdfColors.grey300,
                          fontSize: 9.5,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Área principal do mapa (100% sem cortes!)
            pw.Container(
              width: mapW,
              height: mapH,
              decoration: pw.BoxDecoration(
                color: PdfColor.fromInt(0xFFE2E8F0),
                border: pw.Border.all(color: navy, width: 1.4),
              ),
              child: pw.ClipRect(
                child: pw.Stack(
                  children: [
                    // 1. Azulejos raster em alta definição (nomes de ruas e detalhes)
                    for (final tile in loadedTiles)
                      pw.Positioned(
                        left:
                            offsetX +
                            (tile.tx * HourglassMapProjection.tileSize -
                                    rawMinPx) *
                                scale,
                        top:
                            offsetY +
                            (tile.ty * HourglassMapProjection.tileSize -
                                    rawMinPy) *
                                scale,
                        child: pw.Image(
                          tile.img,
                          width: tileDrawSize + 0.6,
                          height: tileDrawSize + 0.6,
                          fit: pw.BoxFit.fill,
                        ),
                      ),

                    // 2. Polígonos vetoriais nítidos e TRANSLÚCIDOS (ruas, rios e detalhes 100% visíveis!)
                    pw.Positioned.fill(
                      child: pw.CustomPaint(
                        size: PdfPoint(mapW, mapH),
                        painter: (canvas, size) {
                          // 2A. Camada de fundo (bairros/zonas) desenhada primeiro, atrás de todos os cartões
                          final bgOpacity = ws.backdropSettings.fillOpacity
                              .clamp(0.05, 0.50);
                          for (final bg in ws.effectiveBackdropPolygons) {
                            final bgColor = PdfColor.fromInt(bg.colorValue);
                            for (final ring in bg.rings) {
                              if (ring.length < 3) continue;
                              final first = project(
                                ring.first.latitude,
                                ring.first.longitude,
                              );
                              canvas.saveContext();
                              canvas.setGraphicState(
                                PdfGraphicState(fillOpacity: bgOpacity),
                              );
                              canvas.moveTo(first.x, mapH - first.y);
                              for (var p = 1; p < ring.length; p++) {
                                final pt = project(
                                  ring[p].latitude,
                                  ring[p].longitude,
                                );
                                canvas.lineTo(pt.x, mapH - pt.y);
                              }
                              canvas.closePath();
                              canvas.setFillColor(bgColor);
                              canvas.fillPath();
                              canvas.restoreContext();

                              canvas.saveContext();
                              canvas.setGraphicState(
                                const PdfGraphicState(strokeOpacity: 0.65),
                              );
                              canvas.moveTo(first.x, mapH - first.y);
                              for (var p = 1; p < ring.length; p++) {
                                final pt = project(
                                  ring[p].latitude,
                                  ring[p].longitude,
                                );
                                canvas.lineTo(pt.x, mapH - pt.y);
                              }
                              canvas.closePath();
                              canvas.setStrokeColor(bgColor);
                              canvas.setLineWidth(1.2);
                              canvas.strokePath();
                              canvas.restoreContext();
                            }
                          }

                          for (var i = 0; i < territories.length; i++) {
                            final t = territories[i];
                            final color = resolveColor(t, i);
                            for (final ring in t.extractPolygons()) {
                              if (ring.length < 3) continue;
                              final first = project(
                                ring.first.latitude,
                                ring.first.longitude,
                              );
                              // Preenchimento translúcido real via PdfGraphicState (compatível com PDF 1.4+)
                              canvas.saveContext();
                              canvas.setGraphicState(
                                const PdfGraphicState(fillOpacity: 0.24),
                              );
                              canvas.moveTo(first.x, mapH - first.y);
                              for (var p = 1; p < ring.length; p++) {
                                final pt = project(
                                  ring[p].latitude,
                                  ring[p].longitude,
                                );
                                canvas.lineTo(pt.x, mapH - pt.y);
                              }
                              canvas.closePath();
                              canvas.setFillColor(color);
                              canvas.fillPath();
                              canvas.restoreContext();

                              // Borda opaca nítida
                              canvas.saveContext();
                              canvas.setGraphicState(
                                const PdfGraphicState(strokeOpacity: 0.92),
                              );
                              canvas.moveTo(first.x, mapH - first.y);
                              for (var p = 1; p < ring.length; p++) {
                                final pt = project(
                                  ring[p].latitude,
                                  ring[p].longitude,
                                );
                                canvas.lineTo(pt.x, mapH - pt.y);
                              }
                              canvas.closePath();
                              canvas.setStrokeColor(color);
                              canvas.setLineWidth(strokeW);
                              canvas.strokePath();
                              canvas.restoreContext();
                            }
                          }
                        },
                      ),
                    ),

                    // 2B. Rótulos sutis dos bairros (camada de fundo)
                    if (ws.backdropSettings.showLabels &&
                        ws.effectiveBackdropPolygons.isNotEmpty)
                      for (final bg in ws.effectiveBackdropPolygons)
                        () {
                          final c = bg.centroid;
                          if (c == null) return pw.SizedBox();
                          final p = project(c.latitude, c.longitude);
                          if (p.x < 10 ||
                              p.y < 10 ||
                              p.x > mapW - 10 ||
                              p.y > mapH - 10) {
                            return pw.SizedBox();
                          }
                          final bgColor = PdfColor.fromInt(bg.colorValue);
                          return pw.Positioned(
                            left: (p.x - 52).clamp(2.0, mapW - 106),
                            top: (p.y - 7).clamp(2.0, mapH - 16),
                            child: pw.SizedBox(
                              width: 104,
                              child: pw.Center(
                                child: pw.Container(
                                  padding: const pw.EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 1.2,
                                  ),
                                  decoration: pw.BoxDecoration(
                                    color: PdfColor.fromInt(0xCCFFFFFF),
                                    borderRadius: pw.BorderRadius.circular(4),
                                  ),
                                  child: pw.Text(
                                    bg.name.toUpperCase(),
                                    textAlign: pw.TextAlign.center,
                                    maxLines: 1,
                                    style: pw.TextStyle(
                                      fontSize: mapW > 1800 ? 8.0 : 6.5,
                                      fontWeight: pw.FontWeight.bold,
                                      color: bgColor,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }(),

                    // 3. Rótulos vetoriais de cada cartão no centroide
                    if (includeTerritoryLabels)
                      for (var i = 0; i < territories.length; i++)
                        () {
                          final t = territories[i];
                          final addrs = addrsByTid[t.id] ?? const [];
                          final c = t.centroidPoint(linkedAddresses: addrs);
                          if (c == null) return pw.SizedBox();
                          final p = project(c.latitude, c.longitude);
                          final color = resolveColor(t, i);
                          final badgeFont = territories.length == 1
                              ? 13.0
                              : (mapW > 1800 ? 11.5 : 9.5);
                          return pw.Positioned(
                            left: (p.x - 24).clamp(2.0, mapW - 56),
                            top: (p.y - 11).clamp(2.0, mapH - 26),
                            child: pw.Container(
                              padding: const pw.EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: pw.BoxDecoration(
                                color: PdfColor.fromInt(0xFF0F172A),
                                borderRadius: pw.BorderRadius.circular(10),
                                border: pw.Border.all(color: color, width: 1.5),
                              ),
                              child: pw.Text(
                                t.number,
                                style: pw.TextStyle(
                                  color: PdfColors.white,
                                  fontSize: badgeFont,
                                  fontWeight: pw.FontWeight.bold,
                                ),
                              ),
                            ),
                          );
                        }(),

                    // 4. Pontos de referência / anotações
                    if (includeAnnotations)
                      for (final t in territories)
                        for (final ann in t.extractAnnotations())
                          () {
                            final p = project(
                              ann.point.latitude,
                              ann.point.longitude,
                            );
                            final catColor = PdfColor.fromInt(
                              ann.category.argbColor,
                            );
                            return pw.Positioned(
                              left: (p.x - 14).clamp(2.0, mapW - 40),
                              top: (p.y - 8).clamp(2.0, mapH - 18),
                              child: pw.Container(
                                padding: const pw.EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 1.5,
                                ),
                                decoration: pw.BoxDecoration(
                                  color: catColor,
                                  borderRadius: pw.BorderRadius.circular(3),
                                  border: pw.Border.all(
                                    color: PdfColors.white,
                                    width: 1,
                                  ),
                                ),
                                child: pw.Text(
                                  ann.label.isNotEmpty
                                      ? ann.label
                                      : ann.category.label,
                                  style: pw.TextStyle(
                                    color: PdfColors.white,
                                    fontSize: 7.0,
                                    fontWeight: pw.FontWeight.bold,
                                  ),
                                ),
                              ),
                            );
                          }(),

                    // 5. Pinos de endereço / DNC (vetoriais com borda branca para máxima leitura)
                    if (includeAddresses)
                      for (final t in territories)
                        () {
                          final sorted = List<HourglassTerritoryAddress>.from(
                            addrsByTid[t.id] ?? const [],
                          )..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
                          return pw.Stack(
                            children: [
                              for (var idx = 0; idx < sorted.length; idx++)
                                if (!sorted[idx].hideOnMap &&
                                    sorted[idx].hasValidCoordinates)
                                  () {
                                    final a = sorted[idx];
                                    final p = project(
                                      a.latitude!,
                                      a.longitude!,
                                    );
                                    final bg = a.dnc
                                        ? PdfColor.fromInt(0xFFDC2626)
                                        : PdfColor.fromInt(0xFF16A34A);
                                    return pw.Positioned(
                                      left: (p.x - pinRadius).clamp(
                                        1.0,
                                        mapW - pinRadius * 2 - 1,
                                      ),
                                      top: (p.y - pinRadius).clamp(
                                        1.0,
                                        mapH - pinRadius * 2 - 1,
                                      ),
                                      child: pw.Container(
                                        width: pinRadius * 2,
                                        height: pinRadius * 2,
                                        alignment: pw.Alignment.center,
                                        decoration: pw.BoxDecoration(
                                          color: bg,
                                          shape: pw.BoxShape.circle,
                                          border: pw.Border.all(
                                            color: PdfColors.white,
                                            width: 1.2,
                                          ),
                                        ),
                                        child: pw.Text(
                                          '${idx + 1}',
                                          style: pw.TextStyle(
                                            color: PdfColors.white,
                                            fontSize: territories.length == 1
                                                ? 7.0
                                                : 5.5,
                                            fontWeight: pw.FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    );
                                  }(),
                            ],
                          );
                        }(),
                    // 6. Título grande customizável e móvel sobre o poster
                    if (customTitle != null &&
                        customTitle.isVisible &&
                        titleFontBundle != null)
                      () {
                        final font = titleFontBundle.pick(
                          isBold: customTitle.bold,
                          isItalic: customTitle.italic,
                        );
                        final fs = customTitle.fontSizePt.clamp(18.0, 220.0);
                        final estW =
                            (customTitle.text.trim().length * fs * 0.56 + 36)
                                .clamp(120.0, mapW * 0.92);
                        final estH = fs * 1.45 + 16;
                        final left = (customTitle.posX * mapW - estW / 2)
                            .clamp(8.0, math.max(8.0, mapW - estW - 8))
                            .toDouble();
                        final top = (customTitle.posY * mapH - estH / 2)
                            .clamp(8.0, math.max(8.0, mapH - estH - 8))
                            .toDouble();
                        return pw.Positioned(
                          left: left,
                          top: top,
                          child: pw.Container(
                            width: estW,
                            padding: const pw.EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: customTitle.withBackgroundBox
                                ? pw.BoxDecoration(
                                    color: PdfColor.fromInt(0xE8FFFFFF),
                                    borderRadius: pw.BorderRadius.circular(10),
                                    border: pw.Border.all(
                                      color: PdfColor.fromInt(
                                        customTitle.colorInt,
                                      ),
                                      width: 2.0,
                                    ),
                                  )
                                : null,
                            child: pw.Text(
                              customTitle.text.trim(),
                              textAlign: pw.TextAlign.center,
                              style: pw.TextStyle(
                                font: font,
                                fontSize: fs,
                                fontWeight: customTitle.bold
                                    ? pw.FontWeight.bold
                                    : pw.FontWeight.normal,
                                fontStyle: customTitle.italic
                                    ? pw.FontStyle.italic
                                    : pw.FontStyle.normal,
                                color: PdfColor.fromInt(customTitle.colorInt),
                              ),
                            ),
                          ),
                        );
                      }(),
                  ],
                ),
              ),
            ),

            // Rodapé com régua métrica exata, legenda e atribuição
            pw.Container(
              height: footerHeightPt - 6,
              margin: const pw.EdgeInsets.only(top: 6),
              padding: const pw.EdgeInsets.symmetric(horizontal: 10),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromInt(0xFFF8FAFC),
                border: pw.Border.all(color: PdfColor.fromInt(0xFFCBD5E1)),
                borderRadius: pw.BorderRadius.circular(5),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Row(
                    children: [
                      pw.Column(
                        mainAxisAlignment: pw.MainAxisAlignment.center,
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            scaleBar.label,
                            style: pw.TextStyle(
                              fontSize: 8.5,
                              fontWeight: pw.FontWeight.bold,
                              color: navy,
                            ),
                          ),
                          pw.Container(
                            width: scaleBar.pixelWidth,
                            height: 4,
                            decoration: pw.BoxDecoration(
                              border: pw.Border(
                                left: pw.BorderSide(color: navy, width: 1.5),
                                right: pw.BorderSide(color: navy, width: 1.5),
                                bottom: pw.BorderSide(color: navy, width: 1.5),
                              ),
                            ),
                          ),
                        ],
                      ),
                      pw.SizedBox(width: 16),
                      pw.Container(
                        width: 10,
                        height: 10,
                        decoration: pw.BoxDecoration(
                          color: PdfColor.fromInt(0xFF16A34A),
                          shape: pw.BoxShape.circle,
                        ),
                      ),
                      pw.SizedBox(width: 4),
                      pw.Text(
                        'Endereço',
                        style: pw.TextStyle(fontSize: 8.5, color: slate),
                      ),
                      pw.SizedBox(width: 10),
                      pw.Container(
                        width: 10,
                        height: 10,
                        decoration: pw.BoxDecoration(
                          color: PdfColor.fromInt(0xFFDC2626),
                          shape: pw.BoxShape.circle,
                        ),
                      ),
                      pw.SizedBox(width: 4),
                      pw.Text(
                        'Não Bater (DNC)',
                        style: pw.TextStyle(fontSize: 8.5, color: slate),
                      ),
                    ],
                  ),
                  pw.Text(
                    '${HourglassMapPdfService.attributionForStyle(tileStyle)} · Field Assistant Poster PDF',
                    style: pw.TextStyle(fontSize: 8.5, color: slate),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return pdf.save();
  }
}
