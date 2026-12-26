import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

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

@anonymous
@JS()
extension type _PdfJsGetDocOptions._(JSObject _) implements JSObject {
  external factory _PdfJsGetDocOptions({JSUint8Array data});
}

@anonymous
@JS()
extension type _PdfJsViewportOptions._(JSObject _) implements JSObject {
  external factory _PdfJsViewportOptions({double scale});
}

@anonymous
@JS()
extension type _PdfJsRenderOptions._(JSObject _) implements JSObject {
  external factory _PdfJsRenderOptions({
    web.CanvasRenderingContext2D canvasContext,
    JSObject viewport,
  });
}

@anonymous
@JS()
extension type _PdfJsLoadingTask._(JSObject _) implements JSObject {
  external JSPromise<JSObject> get promise;
  external JSPromise<JSAny?> destroy();
}

@anonymous
@JS()
extension type _PdfJsViewport._(JSObject _) implements JSObject {
  external num get width;
  external num get height;
}

@anonymous
@JS()
extension type _PdfJsPage._(JSObject _) implements JSObject {
  external _PdfJsViewport getViewport(_PdfJsViewportOptions options);
  external _PdfJsLoadingTask render(_PdfJsRenderOptions options);
}

@anonymous
@JS()
extension type _PdfJsDoc._(JSObject _) implements JSObject {
  external int get numPages;
  external JSPromise<_PdfJsPage> getPage(int pageNumber);
  external JSPromise<JSAny?> destroy();
}

@anonymous
@JS()
extension type _PdfJsLib._(JSObject _) implements JSObject {
  external _PdfJsLoadingTask getDocument(_PdfJsGetDocOptions options);
}

/// Rasterizador PDF Web 100% livre de `eval()` / `'unsafe-eval'`.
/// Consome diretamente `window.pdfjsLib` self-hosted em `./pdfjs/` via `dart:js_interop`.
class WebPdfRasterizer {
  WebPdfRasterizer._();

  static bool get isSupported => true;

  static Future<_PdfJsLib> _waitForPdfJsLib() async {
    for (int i = 0; i < 60; i++) {
      final obj = web.window.getProperty<JSAny?>('pdfjsLib'.toJS);
      if (obj != null && obj.isA<JSObject>()) {
        return obj as _PdfJsLib;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw StateError(
      'Biblioteca local pdf.js (./pdfjs/) não carregou. Recarregue a página.',
    );
  }

  static Future<List<WebRasterPage>> rasterize(
    Uint8List pdfBytes, {
    double dpi = 150,
    int maxPages = 40,
  }) async {
    final lib = await _waitForPdfJsLib();
    final copy = Uint8List.fromList(pdfBytes);
    final task = lib.getDocument(_PdfJsGetDocOptions(data: copy.toJS));
    final docObj = await task.promise.toDart;
    final doc = docObj as _PdfJsDoc;
    final pages = <WebRasterPage>[];
    final scale = (dpi / 72.0).clamp(1.0, 3.0).toDouble();

    try {
      final total = doc.numPages < maxPages ? doc.numPages : maxPages;
      for (int p = 1; p <= total; p++) {
        final page = await doc.getPage(p).toDart;
        final viewport = page.getViewport(_PdfJsViewportOptions(scale: scale));
        final w = viewport.width.ceil().clamp(1, 4096);
        final h = viewport.height.ceil().clamp(1, 4096);

        final canvas = web.HTMLCanvasElement()
          ..width = w
          ..height = h;
        final ctx = canvas.context2D;
        final renderTask = page.render(
          _PdfJsRenderOptions(
            canvasContext: ctx,
            viewport: viewport as JSObject,
          ),
        );
        await renderTask.promise.toDart;

        final dataUrl = canvas.toDataURL('image/png');
        final comma = dataUrl.indexOf(',');
        if (comma != -1) {
          final b64 = dataUrl.substring(comma + 1);
          pages.add(
            WebRasterPage(
              pageIndex: p - 1,
              pngBytes: base64Decode(b64),
              widthPx: w,
              heightPx: h,
            ),
          );
        }
      }
      return pages;
    } finally {
      try {
        await doc.destroy().toDart;
      } catch (_) {}
    }
  }
}
