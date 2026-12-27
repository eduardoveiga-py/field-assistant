import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

class PickedAccountFile {
  final String name;
  final Uint8List bytes;
  const PickedAccountFile({required this.name, required this.bytes});
}

/// Seletor Web nativo via `<input type="file">` + `FileReader.readAsArrayBuffer`.
/// Evita o cancelamento prematuro por evento `focus` no Safari/iPad PWA e garante
/// leitura íntegra dos bytes de PDFs, imagens e planilhas na primeira tentativa.
class ReliableFilePicker {
  ReliableFilePicker._();

  static const Set<String> _ignoredNames = {
    '.ds_store',
    'thumbs.db',
    'desktop.ini',
  };

  static bool _shouldKeepFileName(
    String name,
    List<String>? allowedExtensions,
  ) {
    final lower = name.toLowerCase();
    if (lower.startsWith('.') || _ignoredNames.contains(lower)) return false;
    if (allowedExtensions == null || allowedExtensions.isEmpty) return true;
    final dot = lower.lastIndexOf('.');
    if (dot == -1 || dot == lower.length - 1) return false;
    final ext = lower.substring(dot + 1);
    return allowedExtensions
        .map((e) => e.toLowerCase().replaceFirst(RegExp(r'^\.'), ''))
        .contains(ext);
  }

  static Future<List<PickedAccountFile>> pickFiles({
    bool allowMultiple = true,
    List<String>? allowedExtensions,
  }) => _pickWithInput(
    allowMultiple: allowMultiple,
    directoryMode: false,
    allowedExtensions: allowedExtensions,
  );

  /// Seleciona uma pasta inteira via `<input type="file" webkitdirectory multiple>`.
  /// Filtra arquivos ocultos/de sistema e ordena por nome.
  static Future<List<PickedAccountFile>> pickDirectory({
    List<String>? allowedExtensions,
  }) => _pickWithInput(
    allowMultiple: true,
    directoryMode: true,
    allowedExtensions: allowedExtensions,
  );

  static Future<List<PickedAccountFile>> _pickWithInput({
    required bool allowMultiple,
    required bool directoryMode,
    List<String>? allowedExtensions,
  }) async {
    final completer = Completer<List<PickedAccountFile>>();
    final input = web.HTMLInputElement()
      ..type = 'file'
      ..multiple = allowMultiple
      ..style.position = 'fixed'
      ..style.left = '-9999px'
      ..style.top = '0'
      ..style.opacity = '0';

    if (directoryMode) {
      input.setAttribute('webkitdirectory', '');
      input.setAttribute('directory', '');
    } else if (allowedExtensions != null && allowedExtensions.isNotEmpty) {
      input.accept = allowedExtensions
          .map((e) => e.startsWith('.') ? e : '.$e')
          .join(',');
    }

    bool settled = false;
    void cleanup() {
      input.remove();
    }

    late final JSFunction onChange;
    late final JSFunction onCancel;

    onChange = ((web.Event _) async {
      if (settled) return;
      settled = true;
      input.removeEventListener('change', onChange);
      input.removeEventListener('cancel', onCancel);

      final out = <PickedAccountFile>[];
      try {
        final files = input.files;
        if (files != null) {
          final entries = <web.File>[];
          for (int i = 0; i < files.length; i++) {
            final file = files.item(i);
            if (file == null) continue;
            if (!_shouldKeepFileName(file.name, allowedExtensions)) continue;
            entries.add(file);
          }
          entries.sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );
          for (final file in entries) {
            final bytes = await _readFileBytes(file);
            if (bytes != null && bytes.isNotEmpty) {
              out.add(PickedAccountFile(name: file.name, bytes: bytes));
            }
          }
        }
        if (!completer.isCompleted) completer.complete(out);
      } catch (e, st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      } finally {
        cleanup();
      }
    }).toJS;

    onCancel = ((web.Event _) {
      if (settled) return;
      settled = true;
      input.removeEventListener('change', onChange);
      input.removeEventListener('cancel', onCancel);
      cleanup();
      if (!completer.isCompleted) completer.complete(const []);
    }).toJS;

    input.addEventListener('change', onChange);
    input.addEventListener('cancel', onCancel);
    web.document.body?.appendChild(input);
    input.click();

    return completer.future;
  }

  static Future<Uint8List?> _readFileBytes(web.File file) async {
    try {
      final jsBuf = await file.arrayBuffer().toDart;
      return jsBuf.toDart.asUint8List();
    } catch (_) {
      final completer = Completer<Uint8List?>();
      final reader = web.FileReader();
      reader.onload = ((web.Event _) {
        final result = reader.result;
        if (result != null && result.isA<JSArrayBuffer>()) {
          completer.complete((result as JSArrayBuffer).toDart.asUint8List());
        } else {
          completer.complete(null);
        }
      }).toJS;
      reader.onerror = ((web.Event _) {
        completer.complete(null);
      }).toJS;
      reader.readAsArrayBuffer(file);
      return completer.future;
    }
  }
}
