import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../finance/finance_attachment_store.dart';

class PickedAccountFile {
  final String name;
  final Uint8List bytes;
  const PickedAccountFile({required this.name, required this.bytes});
}

class ReliableFilePicker {
  ReliableFilePicker._();

  static Future<List<PickedAccountFile>> pickFiles({
    bool allowMultiple = true,
    List<String>? allowedExtensions,
  }) async {
    final hasExts = allowedExtensions != null && allowedExtensions.isNotEmpty;
    final picked = await FilePicker.pickFiles(
      type: hasExts ? FileType.custom : FileType.any,
      allowedExtensions: hasExts ? allowedExtensions : null,
    );
    final out = <PickedAccountFile>[];
    for (final f in picked) {
      final bytes = await FinanceAttachmentStore.readPickedFileBytes(f);
      if (bytes != null && bytes.isNotEmpty) {
        out.add(PickedAccountFile(name: f.name, bytes: bytes));
      }
    }
    return out;
  }
}
