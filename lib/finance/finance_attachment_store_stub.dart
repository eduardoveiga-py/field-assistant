import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

class FinanceAttachmentStore {
  FinanceAttachmentStore._();

  static Future<String?> saveBytes({
    required String attachmentId,
    required String fileName,
    required Uint8List bytes,
  }) async => null;

  static Future<Uint8List?> readBytes({
    String? localPath,
    String? inlineBase64,
  }) async => null;

  static Future<Uint8List?> readPickedFileBytes(PlatformFile file) async {
    final b = await file.readAsBytes();
    return b.isEmpty ? null : b;
  }

  static Future<void> deleteLocal(String? localPath) async {}
}
