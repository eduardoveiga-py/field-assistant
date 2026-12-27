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
extension type _PdfJsTextContent._(JSObject _) implements JSObject {
  external JSArray<JSObject> get items;
}

@anonymous
@JS()
extension type _PdfJsPage._(JSObject _) implements JSObject {
  external _PdfJsViewport getViewport(_PdfJsViewportOptions options);
  external _PdfJsLoadingTask render(_PdfJsRenderOptions options);
  external JSPromise<_PdfJsTextContent> getTextContent();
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

  /// Extrai texto com linhas reconstruídas por coordenada `(x, y)` via `pdf.js getTextContent()`.
  /// Suporta 100% dos PDFs do navegador (`Skia/PDF` com `ToUnicode` CMap) sem `eval()`!
  static Future<String> extractText(
    Uint8List pdfBytes, {
    int maxPages = 20,
  }) async {
    final pages = await extractTextByPage(pdfBytes, maxPages: maxPages);
    return pages.where((p) => p.isNotEmpty).join('\n').trim();
  }

  /// Extrai texto separado **por página** (`List<String>` na ordem real das páginas).
  static Future<List<String>> extractTextByPage(
    Uint8List pdfBytes, {
    int maxPages = 20,
  }) async {
    final lib = await _waitForPdfJsLib();
    final copy = Uint8List.fromList(pdfBytes);
    final task = lib.getDocument(_PdfJsGetDocOptions(data: copy.toJS));
    final docObj = await task.promise.toDart;
    final doc = docObj as _PdfJsDoc;
    final pageTexts = <String>[];

    try {
      final total = doc.numPages < maxPages ? doc.numPages : maxPages;
      for (int p = 1; p <= total; p++) {
        final page = await doc.getPage(p).toDart;
        final tc = await page.getTextContent().toDart;
        final items = tc.items.toDart;

        final spans = <({double x, double y, String str})>[];
        for (final item in items) {
          final strProp = item.getProperty<JSAny?>('str'.toJS);
          final str = (strProp != null && strProp.isA<JSString>())
              ? (strProp as JSString).toDart
              : '';
          if (str.trim().isEmpty) continue;
          final tfProp = item.getProperty<JSAny?>('transform'.toJS);
          double x = 0, y = 0;
          if (tfProp != null && tfProp.isA<JSArray<JSNumber>>()) {
            final arr = (tfProp as JSArray<JSNumber>).toDart;
            if (arr.length >= 6) {
              x = arr[4].toDartDouble;
              y = arr[5].toDartDouble;
            }
          }
          spans.add((x: x, y: y, str: str));
        }

        final rows = <List<({double x, double y, String str})>>[];
        for (final s in spans) {
          List<({double x, double y, String str})>? hit;
          for (final r in rows) {
            if ((r.first.y - s.y).abs() <= 4.0) {
              hit = r;
              break;
            }
          }
          if (hit != null) {
            hit.add(s);
          } else {
            rows.add([s]);
          }
        }
        rows.sort((a, b) => b.first.y.compareTo(a.first.y));
        final lines = <String>[];
        for (final r in rows) {
          r.sort((a, b) => a.x.compareTo(b.x));
          final line = r
              .map((e) => e.str)
              .join(' ')
              .replaceAll(RegExp(r'\s{2,}'), ' ')
              .trim();
          if (line.isNotEmpty) lines.add(line);
        }
        pageTexts.add(lines.join('\n').trim());
      }
      return pageTexts;
    } finally {
      try {
        await doc.destroy().toDart;
      } catch (_) {}
    }
  }
}
