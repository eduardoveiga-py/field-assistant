import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

class FinanceAttachmentStore {
  FinanceAttachmentStore._();

  static final Map<String, Uint8List> _memoryCache = {};

  static Future<String?> saveBytes({
    required String attachmentId,
    required String fileName,
    required Uint8List bytes,
  }) async {
    _memoryCache[attachmentId] = bytes;
    return 'web-cache://$attachmentId';
  }

  static Future<Uint8List?> readBytes({
    String? localPath,
    String? inlineBase64,
  }) async {
    if (localPath != null && localPath.startsWith('web-cache://')) {
      final id = localPath.substring('web-cache://'.length);
      final cached = _memoryCache[id];
      if (cached != null) return cached;
    }
    if (inlineBase64 != null && inlineBase64.isNotEmpty) {
      try {
        return base64Decode(inlineBase64);
      } catch (_) {}
    }
    return null;
  }

  static Future<Uint8List?> readPickedFileBytes(PlatformFile file) async {
    final b = await file.readAsBytes();
    return b.isEmpty ? null : b;
  }

  static Future<void> deleteLocal(String? localPath) async {
    if (localPath != null && localPath.startsWith('web-cache://')) {
      _memoryCache.remove(localPath.substring('web-cache://'.length));
    }
  }
}
