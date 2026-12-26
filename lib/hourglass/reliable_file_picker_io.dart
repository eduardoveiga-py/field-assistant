import 'dart:io';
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

  /// Seleciona uma pasta inteira e lê todos os arquivos válidos dentro dela
  /// (incluindo subpastas), em ordem alfabética.
  static Future<List<PickedAccountFile>> pickDirectory({
    List<String>? allowedExtensions,
  }) async {
    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Selecionar pasta com comprovantes/arquivos',
    );
    if (uri == null) return const [];
    if (uri.scheme != 'file' && uri.scheme.isNotEmpty) {
      throw UnsupportedError(
        'Leitura direta de pasta não suportada para URIs "${uri.scheme}". Use o botão "Anexar" para selecionar múltiplos arquivos.',
      );
    }
    final dirPath = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
    if (dirPath.trim().isEmpty) return const [];
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      throw FileSystemException('Pasta selecionada não encontrada.', dirPath);
    }

    final files = <File>[];
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isNotEmpty
          ? entity.uri.pathSegments.last
          : entity.path.split(Platform.pathSeparator).last;
      if (!_shouldKeepFileName(name, allowedExtensions)) continue;
      files.add(entity);
    }
    files.sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));

    final out = <PickedAccountFile>[];
    for (final file in files) {
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) continue;
      final name = file.uri.pathSegments.isNotEmpty
          ? file.uri.pathSegments.last
          : file.path.split(Platform.pathSeparator).last;
      out.add(PickedAccountFile(name: name, bytes: bytes));
    }
    return out;
  }
}
