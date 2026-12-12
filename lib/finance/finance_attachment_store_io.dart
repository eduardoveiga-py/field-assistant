import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class FinanceAttachmentStore {
  FinanceAttachmentStore._();

  static Future<Directory> _ensureDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'finance_receipts'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<String?> saveBytes({
    required String attachmentId,
    required String fileName,
    required Uint8List bytes,
  }) async {
    final dir = await _ensureDir();
    final ext = p.extension(fileName).replaceAll(RegExp(r'[^a-zA-Z0-9.]'), '');
    final safeName = '$attachmentId$ext';
    final file = File(p.join(dir.path, safeName));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  static Future<Uint8List?> readBytes({
    String? localPath,
    String? inlineBase64,
  }) async {
    if (localPath != null && localPath.trim().isNotEmpty) {
      final f = File(localPath);
      if (await f.exists()) {
        return await f.readAsBytes();
      }
    }
    if (inlineBase64 != null && inlineBase64.isNotEmpty) {
      try {
        return base64Decode(inlineBase64);
      } catch (_) {}
    }
    return null;
  }

  static Future<Uint8List?> readPickedFileBytes(PlatformFile file) async {
    try {
      final b = await file.readAsBytes();
      if (b.isNotEmpty) return b;
    } catch (_) {}
    return readBytes(localPath: file.path);
  }

  static Future<void> deleteLocal(String? localPath) async {
    if (localPath == null || localPath.trim().isEmpty) return;
    final f = File(localPath);
    if (await f.exists()) {
      await f.delete();
    }
  }
}
