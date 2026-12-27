import 'dart:typed_data';

import 'package:eas_client/eas_client.dart' as eas;

import 'exchange_service.dart';

/// Leitor experimental apenas de rede. Não grava arquivos nem aciona o servidor
/// automaticamente. O consumidor deve gravar em arquivo temporário e só
/// publicar após concluir o stream; se falhar, descartar o temporário.
class ExchangeAttachmentReader {
  ExchangeAttachmentReader._();

  static const int chunkSize = 256 * 1024;
  // O protocolo da biblioteca aceita índices até 999999999 (inclusive).
  static const int maximumFileSize = 1000000000;

  static Stream<Uint8List> read({
    required String reference,
    required Future<eas.ItemOperationsResult> Function(
      String reference,
      int start,
      int end,
    )
    fetch,
    Future<eas.ItemOperationsResult> Function(String reference)? fetchFull,
    int maxBytes = maximumFileSize,
  }) async* {
    if (reference.isEmpty || maxBytes < 0 || maxBytes > maximumFileSize) {
      throw ArgumentError('Referência ou limite de anexo inválido.');
    }
    int? total;
    var offset = 0;
    var accumulated = 0;
    var triedFullFallback = false;
    while (true) {
      // Consulte mesmo quando maxBytes == 0 para reconhecer um arquivo vazio.
      final end = (offset + chunkSize - 1).clamp(0, maximumFileSize - 1);
      var response = await fetch(reference, offset, end);
      if (response.fileReference != null &&
          response.fileReference != reference) {
        throw const ExchangeException(
          'Exchange retornou outro anexo; arquivo não salvo.',
        );
      }
      // Alguns servidores EAS/Exchange rejeitam Options/Range com status 8 (InvalidRange)
      // ou status 2 (ProtocolError), mas entregam o anexo inteiro quando Range é omitido.
      if (offset == 0 &&
          !triedFullFallback &&
          fetchFull != null &&
          (response.status == 8 || response.status == 2)) {
        triedFullFallback = true;
        response = await fetchFull(reference);
        if (response.fileReference != null &&
            response.fileReference != reference) {
          throw const ExchangeException(
            'Exchange retornou outro anexo; arquivo não salvo.',
          );
        }
      }
      // Status 10 significa arquivo vazio; somente no primeiro pedido.
      if (response.status == 10 &&
          offset == 0 &&
          (response.total == null || response.total == 0) &&
          (response.data == null || response.data!.isEmpty)) {
        return;
      }
      // Fim de arquivo quando o servidor não informou Total nos chunks anteriores.
      if (total == null &&
          offset > 0 &&
          offset % chunkSize == 0 &&
          (response.status == 8 || response.status == 10)) {
        return;
      }
      if (response.status != 1) {
        throw ExchangeException(
          'Exchange recusou o download do anexo (status ${response.status}).',
        );
      }
      final bytes = response.data;
      if (bytes == null) {
        throw const ExchangeException(
          'Exchange retornou anexo sem conteúdo (data vazio).',
        );
      }
      final size = response.total;
      final range = response.byteRange;

      // Caso A: servidor devolveu anexo completo sem Range/Total (comum em EAS/Z-Push/Grommunio).
      if (range == null && size == null) {
        if (offset != 0) {
          throw const ExchangeException(
            'Exchange retornou anexo incompleto ou sem intervalo verificável.',
          );
        }
        if (bytes.length > maxBytes || bytes.length > maximumFileSize) {
          throw const ExchangeException(
            'Anexo do Exchange excede o tamanho máximo permitido.',
          );
        }
        if (bytes.isNotEmpty) yield bytes;
        return;
      }

      // Caso B: servidor informou Total sem Range no primeiro bloco.
      if (range == null && size != null) {
        if (offset != 0 ||
            size < 0 ||
            size > maxBytes ||
            size > maximumFileSize ||
            bytes.length != size) {
          throw const ExchangeException(
            'Exchange retornou intervalo ou tamanho inconsistente; arquivo não salvo.',
          );
        }
        if (bytes.isNotEmpty) yield bytes;
        return;
      }

      // Caso C: servidor informou Range sem Total (leitura sequencial até Range.end < end).
      if (range != null && size == null) {
        if (range.start != offset ||
            range.end < range.start ||
            range.end > end ||
            bytes.length != range.end - range.start + 1 ||
            accumulated + bytes.length > maxBytes ||
            accumulated + bytes.length > maximumFileSize) {
          throw const ExchangeException(
            'Exchange retornou intervalo ou tamanho inconsistente; arquivo não salvo.',
          );
        }
        accumulated += bytes.length;
        offset = range.end + 1;
        yield bytes;
        if (range.end < end) return;
        continue;
      }

      // Caso D: Range + Total presentes (validação estrita completa).
      final resolvedSize = size!;
      final resolvedRange = range!;
      if (resolvedSize <= 0 ||
          resolvedSize > maxBytes ||
          resolvedSize > maximumFileSize ||
          (total != null && resolvedSize != total) ||
          resolvedRange.start != offset ||
          resolvedRange.end < resolvedRange.start ||
          resolvedRange.end > end ||
          resolvedRange.end >= resolvedSize ||
          bytes.length != resolvedRange.end - resolvedRange.start + 1) {
        throw const ExchangeException(
          'Exchange retornou intervalo ou tamanho inconsistente; arquivo não salvo.',
        );
      }
      total = resolvedSize;
      accumulated += bytes.length;
      offset = resolvedRange.end + 1;
      yield bytes;
      if (offset == resolvedSize) return;
    }
  }
}
