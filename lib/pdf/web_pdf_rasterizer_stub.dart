import 'dart:typed_data';

class WebRasterPage {
  final int pageIndex;
  final Uint8List pngBytes;
  final int widthPx;
  final int heightPx;

  const WebRasterPage({
    required this.pageIndex,
    required this.pngBytes,
    required this.widthPx,
    required this.heightPx,
  });
}

class WebPdfRasterizer {
  WebPdfRasterizer._();

  static bool get isSupported => false;

  static Future<List<WebRasterPage>> rasterize(
    Uint8List pdfBytes, {
    double dpi = 150,
    int maxPages = 40,
  }) async {
    return const [];
  }

  static Future<String> extractText(
    Uint8List pdfBytes, {
    int maxPages = 20,
  }) async {
    return '';
  }

  static Future<List<String>> extractTextByPage(
    Uint8List pdfBytes, {
    int maxPages = 20,
  }) async {
    return const [];
  }
}
