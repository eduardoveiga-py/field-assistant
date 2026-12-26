import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'web_pdf_rasterizer.dart';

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
      final w = (ann.widthScale.clamp(0.06, 0.85).toDouble()) * pageWidthPt;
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
