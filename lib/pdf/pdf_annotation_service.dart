import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../official_docs/official_doc_fonts.dart';
import 'web_pdf_rasterizer.dart';

/// Posição da rubrica moderna de Secretário em cada página do extrato bancário.
enum RubricaPlacement {
  auto('Automático (área mais limpa)'),
  topRight('Canto superior direito'),
  bottomRight('Canto inferior direito'),
  bottomCenter('Rodapé central'),
  topCenter('Topo central'),
  bottomLeft('Canto inferior esquerdo');

  final String label;
  const RubricaPlacement(this.label);
}

enum PdfOverlayKind { signature, text }

/// Representa uma anotação posicionada sobre uma página PDF em coordenadas normalizadas (0..1).
/// `posX` e `posY` representam o canto superior esquerdo relativo à largura/altura da página.
class PdfOverlayAnnotation {
  final String id;
  final int pageIndex;
  final PdfOverlayKind kind;
  final double posX;
  final double posY;
  final double widthScale;
  final double aspectRatio;
  final Uint8List? imageBytes;
  final String? text;
  final double fontSizePt;
  final int colorArgb;
  final bool bold;

  const PdfOverlayAnnotation({
    required this.id,
    required this.pageIndex,
    required this.kind,
    required this.posX,
    required this.posY,
    this.widthScale = 0.26,
    this.aspectRatio = 2.6,
    this.imageBytes,
    this.text,
    this.fontSizePt = 11,
    this.colorArgb = 0xFF0F2C59,
    this.bold = false,
  });

  PdfOverlayAnnotation copyWith({
    String? id,
    int? pageIndex,
    PdfOverlayKind? kind,
    double? posX,
    double? posY,
    double? widthScale,
    double? aspectRatio,
    Uint8List? imageBytes,
    String? text,
    double? fontSizePt,
    int? colorArgb,
    bool? bold,
  }) {
    return PdfOverlayAnnotation(
      id: id ?? this.id,
      pageIndex: pageIndex ?? this.pageIndex,
      kind: kind ?? this.kind,
      posX: posX ?? this.posX,
      posY: posY ?? this.posY,
      widthScale: widthScale ?? this.widthScale,
      aspectRatio: aspectRatio ?? this.aspectRatio,
      imageBytes: imageBytes ?? this.imageBytes,
      text: text ?? this.text,
      fontSizePt: fontSizePt ?? this.fontSizePt,
      colorArgb: colorArgb ?? this.colorArgb,
      bold: bold ?? this.bold,
    );
  }
}

/// Página rasterizada em memória para pré-visualização e carimbo cross-platform.
class RasterizedPdfPage {
  final int pageIndex;
  final Uint8List pngBytes;
  final int widthPx;
  final int heightPx;

  const RasterizedPdfPage({
    required this.pageIndex,
    required this.pngBytes,
    required this.widthPx,
    required this.heightPx,
  });

  double get aspectRatio => heightPx <= 0 ? (210 / 297) : widthPx / heightPx;
}

/// Serviço puro Dart/Flutter (Web/iOS/Windows/Linux/macOS safe) para visualizar,
/// assinar com rubrica/assinatura desenhada e anotar textos em PDFs ou imagens.
class PdfAnnotationService {
  PdfAnnotationService._();

  /// Converte cada página do PDF em PNG.
  /// - Na **Web/PWA**: usa `WebPdfRasterizer` (pdf.js self-hosted em `./pdfjs/`, ZERO `eval()` e 100% offline!).
  /// - Nas plataformas nativas (iOS/Windows/Android/Linux/macOS): usa `Printing.raster`.
  static Future<List<RasterizedPdfPage>> rasterizePdf(
    Uint8List pdfBytes, {
    double dpi = 150,
    int maxPages = 40,
  }) async {
    if (kIsWeb && WebPdfRasterizer.isSupported) {
      final webPages = await WebPdfRasterizer.rasterize(
        pdfBytes,
        dpi: dpi,
        maxPages: maxPages,
      );
      return [
        for (final wp in webPages)
          RasterizedPdfPage(
            pageIndex: wp.pageIndex,
            pngBytes: wp.pngBytes,
            widthPx: wp.widthPx,
            heightPx: wp.heightPx,
          ),
      ];
    }

    final pages = <RasterizedPdfPage>[];
    int idx = 0;
    await for (final raster in Printing.raster(pdfBytes, dpi: dpi)) {
      if (idx >= maxPages) break;
      final png = await raster.toPng();
      pages.add(
        RasterizedPdfPage(
          pageIndex: idx,
          pngBytes: png,
          widthPx: raster.width,
          heightPx: raster.height,
        ),
      );
      idx++;
    }
    return pages;
  }

  /// Reconstrói o PDF com as assinaturas/rubricas e textos posicionados com precisão.
  /// Usa páginas já rasterizadas (permitindo uso imediato após a prévia e testes unitários puros).
  static Future<Uint8List> buildSignedPdfFromPages({
    required List<RasterizedPdfPage> pages,
    required List<PdfOverlayAnnotation> annotations,
  }) async {
    if (pages.isEmpty) {
      throw ArgumentError('Nenhuma página disponível para gerar o PDF.');
    }

    final doc = pw.Document();
    final grouped = <int, List<PdfOverlayAnnotation>>{};
    for (final ann in annotations) {
      grouped.putIfAbsent(ann.pageIndex, () => []).add(ann);
    }

    for (final page in pages) {
      // Base A4 ajustada proporcionalmente à orientação/dimensão real da página rasterizada.
      const a4Short = 595.28; // 210mm in pt
      final ratio = page.aspectRatio.clamp(0.35, 3.0).toDouble();
      final double pageWidthPt;
      final double pageHeightPt;
      if (ratio >= 1.0) {
        pageHeightPt = a4Short;
        pageWidthPt = a4Short * ratio;
      } else {
        pageWidthPt = a4Short;
        pageHeightPt = a4Short / ratio;
      }

      final pageImage = pw.MemoryImage(page.pngBytes);
      final pageAnnotations = grouped[page.pageIndex] ?? const [];

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(pageWidthPt, pageHeightPt, marginAll: 0),
          build: (_) {
            return pw.Stack(
              children: [
                pw.Positioned.fill(
                  child: pw.Image(pageImage, fit: pw.BoxFit.fill),
                ),
                for (final ann in pageAnnotations)
                  _buildPdfOverlay(ann, pageWidthPt, pageHeightPt),
              ],
            );
          },
        ),
      );
    }

    return doc.save();
  }

  /// Atalho completo: rasteriza o PDF fonte em DPI nítido e aplica todas as anotações.
  static Future<Uint8List> signPdf({
    required Uint8List sourcePdfBytes,
    required List<PdfOverlayAnnotation> annotations,
    double dpi = 180,
  }) async {
    final pages = await rasterizePdf(sourcePdfBytes, dpi: dpi);
    return buildSignedPdfFromPages(pages: pages, annotations: annotations);
  }

  /// Constrói as anotações de texto posicionadas com precisão milimétrica sobre
  /// as linhas em branco da **página 2 (`pageIndex: 1`) do formulário `S-26` (Confronto — Conta Bancária)**.
  ///
  /// Coordenadas medidas diretamente da geometria A4 (`594.96 x 841.92 pt`) do PDF oficial do JW Hub.
  static List<PdfOverlayAnnotation> buildConfrontoAnnotationsOnS26Page2({
    required String filledDate,
    required String item1Formatted,
    required String item2Formatted,
    required String item3Formatted,
    required String item4Formatted,
    required List<({String reference, String amountFormatted})> item5Rows,
    required String item6Formatted,
    required String item7Formatted,
    required String item8Formatted,
    required String item9Formatted,
    int pageIndex = 1,
    int inkColorArgb = 0xFF0F2C59,
  }) {
    const double leftValueX = 0.335;
    const double refColX = 0.095;
    const double valColX = 0.308;
    const double rowLineOffset = 0.0130;
    const List<double> pendingRowLinesY = [
      0.4263,
      0.4554,
      0.4845,
      0.5136,
      0.5426,
      0.5717,
      0.6008,
    ];

    PdfOverlayAnnotation txt(
      String id,
      double x,
      double lineY,
      String value, {
      double fontSize = 8.2,
      bool bold = false,
    }) => PdfOverlayAnnotation(
      id: id,
      pageIndex: pageIndex,
      kind: PdfOverlayKind.text,
      posX: x,
      posY: (lineY - rowLineOffset).clamp(0.0, 0.96).toDouble(),
      text: value,
      fontSizePt: fontSize,
      colorArgb: inkColorArgb,
      bold: bold,
    );

    final out = <PdfOverlayAnnotation>[
      if (filledDate.trim().isNotEmpty)
        txt('s26_date', 0.252, 0.1559, filledDate.trim(), fontSize: 8.5),
      txt('s26_i1', leftValueX, 0.1973, item1Formatted, bold: true),
      txt('s26_i2', leftValueX, 0.2457, item2Formatted),
      txt('s26_i3', leftValueX, 0.2801, item3Formatted),
      txt('s26_i4', leftValueX, 0.3004, item4Formatted, bold: true),
      for (
        int i = 0;
        i < item5Rows.length && i < pendingRowLinesY.length;
        i++
      ) ...[
        txt(
          's26_i5_ref_$i',
          refColX,
          pendingRowLinesY[i],
          _truncate(item5Rows[i].reference, 26),
          fontSize: 7.4,
        ),
        txt(
          's26_i5_val_$i',
          valColX,
          pendingRowLinesY[i],
          item5Rows[i].amountFormatted,
          fontSize: 7.8,
        ),
      ],
      txt('s26_i6', leftValueX, 0.6686, item6Formatted, bold: true),
      txt('s26_i7', leftValueX, 0.7030, item7Formatted),
      txt('s26_i8', leftValueX, 0.7373, item8Formatted),
      txt('s26_i9', leftValueX, 0.7858, item9Formatted, bold: true),
    ];
    return out;
  }

  /// Estampa os dados do Confronto na página indicada (ou valida que o PDF tem >= 2 páginas)
  /// usando páginas já rasterizadas (útil tanto em testes unitários puros quanto após prévia).
  static Future<Uint8List> stampConfrontoOnS26Pages({
    required List<RasterizedPdfPage> pages,
    required List<PdfOverlayAnnotation> annotations,
    int? targetPageIndex,
  }) async {
    if (pages.length < 2) {
      throw StateError(
        'O PDF do S-26 selecionado possui apenas ${pages.length} página(s); a folha de Confronto fica na última página.',
      );
    }
    if (targetPageIndex != null &&
        (targetPageIndex < 0 || targetPageIndex >= pages.length)) {
      throw RangeError.range(
        targetPageIndex,
        0,
        pages.length - 1,
        'targetPageIndex',
      );
    }
    return buildSignedPdfFromPages(pages: pages, annotations: annotations);
  }

  /// Rasteriza o PDF do `S-26` e escreve todos os campos do Confronto na página alvo
  /// (por padrão, a **última página** — cobre tanto PDFs de 2 quanto de 3+ páginas!).
  static Future<Uint8List> stampConfrontoOnS26({
    required Uint8List sourcePdfBytes,
    required String filledDate,
    required String item1Formatted,
    required String item2Formatted,
    required String item3Formatted,
    required String item4Formatted,
    required List<({String reference, String amountFormatted})> item5Rows,
    required String item6Formatted,
    required String item7Formatted,
    required String item8Formatted,
    required String item9Formatted,
    int? targetPageIndex,
    List<RasterizedPdfPage>? preRasterizedPages,
    double dpi = 180,
  }) async {
    final pages =
        preRasterizedPages ?? await rasterizePdf(sourcePdfBytes, dpi: dpi);
    if (pages.length < 2) {
      throw StateError(
        'O PDF do S-26 selecionado possui apenas ${pages.length} página(s); a folha de Confronto fica na última página.',
      );
    }
    final resolvedPageIndex = (targetPageIndex ?? (pages.length - 1)).clamp(
      0,
      pages.length - 1,
    );
    final annotations = buildConfrontoAnnotationsOnS26Page2(
      filledDate: filledDate,
      item1Formatted: item1Formatted,
      item2Formatted: item2Formatted,
      item3Formatted: item3Formatted,
      item4Formatted: item4Formatted,
      item5Rows: item5Rows,
      item6Formatted: item6Formatted,
      item7Formatted: item7Formatted,
      item8Formatted: item8Formatted,
      item9Formatted: item9Formatted,
      pageIndex: resolvedPageIndex,
    );
    return stampConfrontoOnS26Pages(
      pages: pages,
      annotations: annotations,
      targetPageIndex: resolvedPageIndex,
    );
  }

  static String _truncate(String s, int maxLen) {
    final clean = s.trim();
    if (clean.length <= maxLen) return clean;
    return '${clean.substring(0, maxLen - 1)}...';
  }

  /// Retorna a caixa normalizada `(x, y, width, height)` de 0..1 para cada canto candidato.
  static ({double x, double y, double w, double h}) normalizedRectForPlacement(
    RubricaPlacement placement,
  ) => switch (placement) {
    RubricaPlacement.topRight => (x: 0.725, y: 0.022, w: 0.245, h: 0.068),
    RubricaPlacement.bottomRight => (x: 0.725, y: 0.905, w: 0.245, h: 0.068),
    RubricaPlacement.bottomCenter => (x: 0.378, y: 0.905, w: 0.245, h: 0.068),
    RubricaPlacement.topCenter => (x: 0.378, y: 0.018, w: 0.245, h: 0.068),
    RubricaPlacement.bottomLeft => (x: 0.030, y: 0.905, w: 0.245, h: 0.068),
    RubricaPlacement.auto => (x: 0.725, y: 0.022, w: 0.245, h: 0.068),
  };

  /// Analisa os pixels da página rasterizada (via `dart:ui`, sem dependência externa)
  /// e escolhe o canto de margem com **maior área limpa** (menor densidade de texto/linhas escuras)
  /// para posicionar a rubrica sem cobrir lançamentos.
  static Future<RubricaPlacement> chooseBestPlacementForPage(
    RasterizedPdfPage page,
  ) async {
    const candidates = [
      RubricaPlacement.topRight,
      RubricaPlacement.bottomRight,
      RubricaPlacement.bottomCenter,
      RubricaPlacement.topCenter,
      RubricaPlacement.bottomLeft,
    ];
    try {
      final codec = await ui.instantiateImageCodec(page.pngBytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data == null || image.width <= 0 || image.height <= 0) {
          return RubricaPlacement.topRight;
        }
        final w = image.width;
        final h = image.height;
        final bytes = data.buffer.asUint8List();
        RubricaPlacement best = RubricaPlacement.topRight;
        double bestPenalty = double.infinity;

        for (int idx = 0; idx < candidates.length; idx++) {
          final cand = candidates[idx];
          final r = normalizedRectForPlacement(cand);
          final x0 = (r.x * w).floor().clamp(0, w - 1);
          final y0 = (r.y * h).floor().clamp(0, h - 1);
          final x1 = ((r.x + r.w) * w).ceil().clamp(x0 + 1, w);
          final y1 = ((r.y + r.h) * h).ceil().clamp(y0 + 1, h);

          int samples = 0;
          int dark = 0;
          final stepX = ((x1 - x0) / 48).ceil().clamp(1, 8);
          final stepY = ((y1 - y0) / 24).ceil().clamp(1, 8);
          for (int y = y0; y < y1; y += stepY) {
            final rowOffset = y * w * 4;
            for (int x = x0; x < x1; x += stepX) {
              final o = rowOffset + x * 4;
              if (o + 3 >= bytes.length) continue;
              final alpha = bytes[o + 3];
              final lum = alpha < 30
                  ? 255.0
                  : (0.299 * bytes[o] +
                        0.587 * bytes[o + 1] +
                        0.114 * bytes[o + 2]);
              samples++;
              if (lum < 225) dark++;
            }
          }
          final density = samples > 0 ? dark / samples : 1.0;
          // Pequena preferência natural por topo direito e rodapé direito em empate técnico.
          final penalty = density + (idx * 0.008);
          if (penalty < bestPenalty) {
            bestPenalty = penalty;
            best = cand;
          }
        }
        return best;
      } finally {
        image.dispose();
        codec.dispose();
      }
    } catch (_) {
      return RubricaPlacement.topRight;
    }
  }

  /// Estampa um selo moderno de **Rubrica do Secretário** em **todas as páginas** do extrato bancário,
  /// usando a assinatura PNG salva (ou nome em cursiva) + barra fina + **`SECRETÁRIO`** + **`RUBRICADO • DATA`**.
  /// Retorna os bytes do PDF e a posição efetivamente aplicada em cada página.
  static Future<({Uint8List pdfBytes, List<RubricaPlacement> placements})>
  stampSecretaryRubricaWithReport({
    required List<RasterizedPdfPage> pages,
    Uint8List? signaturePngBytes,
    String signerName = '',
    String roleLabel = 'Secretário',
    String statusLabel = 'Rubricado',
    String dateBr = '',
    RubricaPlacement placement = RubricaPlacement.auto,
    int primaryColorArgb = 0xFF1E3A5F,
    int accentColorArgb = 0xFF2563EB,
  }) async {
    if (pages.isEmpty) {
      throw ArgumentError('Nenhuma página disponível para rubricar.');
    }
    final noto = await OfficialDocFonts.loadPdfBundle('noto_sans');
    final cursive = await OfficialDocFonts.loadPdfBundle('sacramento');

    final primary = PdfColor.fromInt(primaryColorArgb);
    final accent = PdfColor.fromInt(accentColorArgb);
    final hasPng = signaturePngBytes != null && signaturePngBytes.isNotEmpty;
    final sigImg = hasPng ? pw.MemoryImage(signaturePngBytes) : null;
    final displayRole = roleLabel.trim().isEmpty
        ? 'SECRETÁRIO'
        : roleLabel.trim().toUpperCase();
    final metaLine = [
      statusLabel.trim().isEmpty
          ? 'RUBRICADO'
          : statusLabel.trim().toUpperCase(),
      if (dateBr.trim().isNotEmpty) dateBr.trim(),
    ].join(' • ');

    final doc = pw.Document(
      theme: pw.ThemeData.withFont(
        base: noto.base,
        bold: noto.bold,
        italic: noto.italic,
        boldItalic: noto.boldItalic,
      ),
    );
    final appliedPlacements = <RubricaPlacement>[];

    for (final page in pages) {
      const a4Short = 595.28;
      final ratio = page.aspectRatio.clamp(0.35, 3.0).toDouble();
      final double pageWidthPt;
      final double pageHeightPt;
      if (ratio >= 1.0) {
        pageHeightPt = a4Short;
        pageWidthPt = a4Short * ratio;
      } else {
        pageWidthPt = a4Short;
        pageHeightPt = a4Short / ratio;
      }

      final chosen = placement == RubricaPlacement.auto
          ? await chooseBestPlacementForPage(page)
          : placement;
      appliedPlacements.add(chosen);
      final rect = normalizedRectForPlacement(chosen);

      final boxW = (rect.w * pageWidthPt).clamp(112.0, 165.0).toDouble();
      final boxH = (rect.h * pageHeightPt).clamp(44.0, 58.0).toDouble();
      final left = (rect.x * pageWidthPt)
          .clamp(6.0, pageWidthPt - boxW - 6.0)
          .toDouble();
      final top = (rect.y * pageHeightPt)
          .clamp(6.0, pageHeightPt - boxH - 6.0)
          .toDouble();

      final bgImage = pw.MemoryImage(page.pngBytes);

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(pageWidthPt, pageHeightPt, marginAll: 0),
          build: (_) => pw.Stack(
            children: [
              pw.Positioned.fill(child: pw.Image(bgImage, fit: pw.BoxFit.fill)),
              pw.Positioned(
                left: left,
                top: top,
                child: pw.Container(
                  width: boxW,
                  height: boxH,
                  decoration: pw.BoxDecoration(
                    color: const PdfColor(1, 1, 1, 0.92),
                    borderRadius: pw.BorderRadius.circular(5),
                    border: pw.Border.all(
                      color: PdfColor.fromInt(0xFFCBD5E1),
                      width: 0.7,
                    ),
                  ),
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                    children: [
                      pw.Container(
                        width: 2.8,
                        decoration: pw.BoxDecoration(
                          color: accent,
                          borderRadius: const pw.BorderRadius.only(
                            topLeft: pw.Radius.circular(4),
                            bottomLeft: pw.Radius.circular(4),
                          ),
                        ),
                      ),
                      pw.Expanded(
                        child: pw.Padding(
                          padding: const pw.EdgeInsets.fromLTRB(6, 3, 6, 3),
                          child: pw.Column(
                            mainAxisAlignment: pw.MainAxisAlignment.center,
                            crossAxisAlignment: pw.CrossAxisAlignment.center,
                            children: [
                              pw.Expanded(
                                child: pw.Center(
                                  child: sigImg != null
                                      ? pw.Image(sigImg, fit: pw.BoxFit.contain)
                                      : pw.FittedBox(
                                          fit: pw.BoxFit.scaleDown,
                                          child: pw.Text(
                                            signerName.trim().isEmpty
                                                ? 'Secretário'
                                                : signerName.trim(),
                                            style: pw.TextStyle(
                                              font: cursive.base,
                                              fontSize: 16,
                                              color: primary,
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                              pw.Container(height: 0.85, color: primary),
                              pw.SizedBox(height: 1.8),
                              pw.Text(
                                displayRole,
                                maxLines: 1,
                                style: pw.TextStyle(
                                  font: noto.bold,
                                  fontSize: 6.4,
                                  letterSpacing: 0.9,
                                  color: primary,
                                ),
                              ),
                              pw.Text(
                                metaLine,
                                maxLines: 1,
                                style: pw.TextStyle(
                                  font: noto.base,
                                  fontSize: 5.5,
                                  letterSpacing: 0.35,
                                  color: accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final saved = await doc.save();
    return (pdfBytes: saved, placements: appliedPlacements);
  }

  /// Atalho para gerar PDF de rubrica em todas as páginas retornando apenas os bytes.
  static Future<Uint8List> stampSecretaryRubricaOnAllPages({
    required List<RasterizedPdfPage> pages,
    Uint8List? signaturePngBytes,
    String signerName = '',
    String roleLabel = 'Secretário',
    String statusLabel = 'Rubricado',
    String dateBr = '',
    RubricaPlacement placement = RubricaPlacement.auto,
  }) async {
    final res = await stampSecretaryRubricaWithReport(
      pages: pages,
      signaturePngBytes: signaturePngBytes,
      signerName: signerName,
      roleLabel: roleLabel,
      statusLabel: statusLabel,
      dateBr: dateBr,
      placement: placement,
    );
    return res.pdfBytes;
  }

  /// Constrói um PDF de página única a partir de uma imagem (ex.: recibo fotografado)
  /// opcionalmente já com assinatura e anotações de texto.
  static Future<Uint8List> buildSignedPdfFromImage({
    required Uint8List imageBytes,
    required int widthPx,
    required int heightPx,
    List<PdfOverlayAnnotation> annotations = const [],
  }) async {
    final page = RasterizedPdfPage(
      pageIndex: 0,
      pngBytes: imageBytes,
      widthPx: widthPx <= 0 ? 1240 : widthPx,
      heightPx: heightPx <= 0 ? 1754 : heightPx,
    );
    return buildSignedPdfFromPages(pages: [page], annotations: annotations);
  }

  static pw.Widget _buildPdfOverlay(
    PdfOverlayAnnotation ann,
    double pageWidthPt,
    double pageHeightPt,
  ) {
    final left = (ann.posX.clamp(0.0, 0.96).toDouble()) * pageWidthPt;
    final top = (ann.posY.clamp(0.0, 0.96).toDouble()) * pageHeightPt;

    if (ann.kind == PdfOverlayKind.signature &&
        ann.imageBytes != null &&
        ann.imageBytes!.isNotEmpty) {
      final w = (ann.widthScale.clamp(0.04, 0.85).toDouble()) * pageWidthPt;
      final ar = ann.aspectRatio.clamp(0.5, 8.0).toDouble();
      final h = w / ar;
      return pw.Positioned(
        left: left,
        top: top,
        child: pw.SizedBox(
          width: w,
          height: h,
          child: pw.Image(
            pw.MemoryImage(ann.imageBytes!),
            fit: pw.BoxFit.contain,
          ),
        ),
      );
    }

    final textValue = _asciiSafeForHelvetica((ann.text ?? '').trim());
    if (textValue.isEmpty) return pw.SizedBox.shrink();

    final pdfColor = PdfColor.fromInt(ann.colorArgb);
    return pw.Positioned(
      left: left,
      top: top,
      child: pw.Text(
        textValue,
        style: pw.TextStyle(
          color: pdfColor,
          fontSize: ann.fontSizePt.clamp(6.0, 48.0).toDouble(),
          fontWeight: ann.bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        ),
      ),
    );
  }

  /// Gira uma imagem 90° no sentido horário (100% offline, via `dart:ui`).
  static Future<Uint8List> rotateImage90(Uint8List imageBytes) async {
    final codec = await ui.instantiateImageCodec(imageBytes);
    try {
      final frame = await codec.getNextFrame();
      final img = frame.image;
      try {
        final h = img.height.toDouble();
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.translate(h, 0);
        canvas.rotate(math.pi / 2);
        canvas.drawImage(img, ui.Offset.zero, ui.Paint());
        final pic = recorder.endRecording();
        final outImg = await pic.toImage(img.height, img.width);
        try {
          final byteData = await outImg.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (byteData == null) return imageBytes;
          return byteData.buffer.asUint8List();
        } finally {
          outImg.dispose();
        }
      } finally {
        img.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  /// Gira todas as páginas de um PDF em 90° no sentido horário (offline, Web/iOS/Windows safe).
  static Future<Uint8List> rotatePdf90(
    Uint8List pdfBytes, {
    double dpi = 150,
    int maxPages = 40,
  }) async {
    final pages = await rasterizePdf(pdfBytes, dpi: dpi, maxPages: maxPages);
    if (pages.isEmpty) return pdfBytes;
    final doc = pw.Document();
    for (final p in pages) {
      final rotatedPng = await rotateImage90(p.pngBytes);
      // Troca largura e altura mantendo proporção em pontos A4 (72 dpi).
      final wPt = (p.heightPx * 72.0 / dpi).clamp(180.0, 1400.0);
      final hPt = (p.widthPx * 72.0 / dpi).clamp(180.0, 1400.0);
      final fmt = PdfPageFormat(wPt, hPt);
      doc.addPage(
        pw.Page(
          pageFormat: fmt,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Image(
            pw.MemoryImage(rotatedPng),
            width: wPt,
            height: hPt,
            fit: pw.BoxFit.fill,
          ),
        ),
      );
    }
    return doc.save();
  }

  /// Detecta automaticamente uma **linha de assinatura em branco** na página
  /// (usado pelo botão "Posicionar automático" no editor `Assinar & Editar PDF`).
  /// Retorna `(posX, posY, widthScale)` normalizados (0..1) acima da linha mais limpa
  /// (preferindo a coluna direita em layouts com 2 assinaturas lado a lado).
  static Future<({double posX, double posY, double widthScale})>
  detectAutoSignaturePosition(
    RasterizedPdfPage page, {
    double aspectRatio = 2.6,
  }) async {
    try {
      final codec = await ui.instantiateImageCodec(
        page.pngBytes,
        targetWidth: 280,
      );
      try {
        final frame = await codec.getNextFrame();
        final img = frame.image;
        try {
          final raw = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
          if (raw == null) {
            return (posX: 0.56, posY: 0.72, widthScale: 0.24);
          }
          final w = img.width;
          final h = img.height;
          final bytes = raw.buffer.asUint8List();

          bool isDark(int x, int y) {
            final i = (y * w + x) * 4;
            final a = bytes[i + 3];
            if (a < 40) return false;
            final lum =
                0.299 * bytes[i] + 0.587 * bytes[i + 1] + 0.114 * bytes[i + 2];
            return lum < 175;
          }

          // Procura linhas horizontais de assinatura entre 25% e 90% da altura.
          final yStart = (h * 0.25).round();
          final yEnd = (h * 0.90).round();
          final candidates = <({int y, int x0, int x1, double aboveInk})>[];
          for (int y = yStart; y < yEnd; y++) {
            int runStart = -1;
            for (int x = 0; x <= w; x++) {
              final dark = x < w ? isDark(x, y) : false;
              if (dark && runStart == -1) {
                runStart = x;
              } else if (!dark && runStart != -1) {
                final len = x - runStart;
                if (len >= w * 0.16 && len <= w * 0.45) {
                  // Verifica se há espaço limpo logo acima da linha (linha SEM assinatura).
                  int inkAbove = 0;
                  int totalAbove = 0;
                  final ay0 = math.max(0, y - (h * 0.055).round());
                  final ay1 = math.max(0, y - 3);
                  for (int ay = ay0; ay < ay1; ay++) {
                    for (int ax = runStart + 2; ax < x - 2; ax++) {
                      totalAbove++;
                      if (isDark(ax, ay)) inkAbove++;
                    }
                  }
                  final aboveRatio = totalAbove > 0
                      ? inkAbove / totalAbove
                      : 1.0;
                  if (aboveRatio < 0.015) {
                    candidates.add((
                      y: y,
                      x0: runStart,
                      x1: x,
                      aboveInk: aboveRatio,
                    ));
                  }
                }
                runStart = -1;
              }
            }
          }

          if (candidates.isNotEmpty) {
            // Prefere a linha mais vazia e mais à direita (geralmente a 2ª coluna = Secretário).
            candidates.sort((a, b) {
              final dy = (a.y - b.y).abs();
              if (dy <= (h * 0.03).round()) {
                return b.x0.compareTo(a.x0);
              }
              return a.aboveInk.compareTo(b.aboveInk);
            });
            final best = candidates.first;
            final lineW = (best.x1 - best.x0) / w;
            final sigW = (lineW * 0.78).clamp(0.14, 0.30);
            final lineCenterX = (best.x0 + best.x1) / (2.0 * w);
            final sigH = (sigW / aspectRatio) * page.aspectRatio;
            final posX = (lineCenterX - sigW / 2.0).clamp(0.02, 0.96 - sigW);
            final posY = ((best.y / h) - sigH - 0.008).clamp(0.04, 0.92);
            return (posX: posX, posY: posY, widthScale: sigW);
          }
        } finally {
          img.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {}

    // Fallback inteligente: área mais limpa da página.
    final bestPlacement = await chooseBestPlacementForPage(page);
    final rect = normalizedRectForPlacement(bestPlacement);
    return (
      posX: rect.x.clamp(0.02, 0.74),
      posY: rect.y.clamp(0.04, 0.88),
      widthScale: 0.24,
    );
  }

  static String _asciiSafeForHelvetica(String raw) => raw
      .replaceAll('—', '-')
      .replaceAll('–', '-')
      .replaceAll('•', '*')
      .replaceAll('“', '"')
      .replaceAll('”', '"')
      .replaceAll('‘', "'")
      .replaceAll('’', "'")
      .replaceAll('→', '->')
      .replaceAll('✓', 'OK');
}
