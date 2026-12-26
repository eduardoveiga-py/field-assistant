import 'dart:typed_data';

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
    return const [];
  }

  static Future<List<PickedAccountFile>> pickDirectory({
    List<String>? allowedExtensions,
  }) async {
    return const [];
  }
}
