import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'congregation_accounts_models.dart';

/// Resultado da extração heurística de texto e valores monetários de um PDF
/// (`S-26`, `S-30`, `TO-62` ou Extrato Bancário).
class ExtractedAccountPdfData {
  final String rawText;
  final String detectedForm; // 'S-26', 'S-30', 'TO-62', 'Betel', 'Carta ATV', 'Extrato', 'S-25b', 'Outro'
  final String? extractionHint;
  final List<int> allAmountsCents;
  final int? donativosObraMundialCents;
  final int? donativosCongregacaoCents;
  final int? donativosEletronicosCents;
  final int? fundosBetelCents;
  final int? jurosRendimentosCents;
  final int? despesasGeraisCents;
  final int? assembleiaEventosCents;
  final int? grandesDespesasPrevistasCents;
  final int? transferenciaBetelTo62Cents;
  final int? saldoFinalCents;

  const ExtractedAccountPdfData({
    required this.rawText,
    required this.detectedForm,
    this.extractionHint,
    required this.allAmountsCents,
    this.donativosObraMundialCents,
    this.donativosCongregacaoCents,
    this.donativosEletronicosCents,
    this.fundosBetelCents,
    this.jurosRendimentosCents,
    this.despesasGeraisCents,
    this.assembleiaEventosCents,
    this.grandesDespesasPrevistasCents,
    this.transferenciaBetelTo62Cents,
    this.saldoFinalCents,
  });

  bool get hasSuggestedValues =>
      donativosObraMundialCents != null ||
      donativosCongregacaoCents != null ||
      donativosEletronicosCents != null ||
      fundosBetelCents != null ||
      jurosRendimentosCents != null ||
      despesasGeraisCents != null ||
      assembleiaEventosCents != null ||
      grandesDespesasPrevistasCents != null ||
      transferenciaBetelTo62Cents != null ||
      saldoFinalCents != null;

  /// Mescla apenas os campos detectados sobre o lançamento mensal existente.
  CongregationMonthlyLedger mergeInto(CongregationMonthlyLedger base) {
    final isS26 = detectedForm == 'S-26';
    final isS30 = detectedForm == 'S-30';
    final isExtrato = detectedForm == 'Extrato';
    return base.copyWith(
      donativosObraMundialCents: donativosObraMundialCents,
      donativosCongregacaoCents: donativosCongregacaoCents,
      donativosEletronicosCents: donativosEletronicosCents,
      fundosBetelCents: fundosBetelCents,
      jurosRendimentosCents: jurosRendimentosCents,
      despesasGeraisCents: despesasGeraisCents,
      assembleiaEventosCents: assembleiaEventosCents,
      grandesDespesasPrevistasCents: grandesDespesasPrevistasCents,
      transferenciaBetelTo62Cents: transferenciaBetelTo62Cents,
      saldoExtratoBancarioCents: isExtrato ? saldoFinalCents : null,
      saldoS26Cents: isS26 ? saldoFinalCents : null,
      saldoS30Cents: isS30 ? saldoFinalCents : null,
    );
  }
}

/// Extrator puro Dart (100% offline, Web/iOS/Windows/Desktop safe) de texto e valores
/// em BRL de PDFs gerados pelo JW Hub ou bancos (descomprime streams `FlateDecode`).
class PdfTextExtractor {
  PdfTextExtractor._();

  static final RegExp _brlRegex = RegExp(
    r'(?:R\$\s*)?(-?\d{1,3}(?:\.\d{3})*,\d{2}|-?\d+,\d{2})',
  );

  /// Extrai o texto legível (streams comprimidos ou não) de bytes PDF.
  static String extractText(Uint8List pdfBytes) {
    final out = StringBuffer();
    final rawLatin = latin1.decode(pdfBytes, allowInvalid: true);

    // 1. Extrai literais diretos caso existam streams sem compressão
    _extractPdfTextOperators(rawLatin, out);

    // 2. Descomprime streams FlateDecode via ZLibDecoder (package:archive)
    final markerStart = ascii.encode('stream');
    final markerEnd = ascii.encode('endstream');
    int pos = 0;
    final decoder = const ZLibDecoder();

    while (pos < pdfBytes.length) {
      final sIdx = _indexOf(pdfBytes, markerStart, pos);
      if (sIdx == -1) break;
      int dataStart = sIdx + markerStart.length;
      if (dataStart < pdfBytes.length && pdfBytes[dataStart] == 0x0D) {
        dataStart++;
      }
      if (dataStart < pdfBytes.length && pdfBytes[dataStart] == 0x0A) {
        dataStart++;
      }
      final eIdx = _indexOf(pdfBytes, markerEnd, dataStart);
      if (eIdx == -1) break;
      int dataEnd = eIdx;
      while (dataEnd > dataStart &&
          (pdfBytes[dataEnd - 1] == 0x0A || pdfBytes[dataEnd - 1] == 0x0D)) {
        dataEnd--;
      }
      pos = eIdx + markerEnd.length;

      if (dataEnd - dataStart < 8 || dataEnd - dataStart > 8 * 1024 * 1024) {
        continue;
      }
      try {
        final slice = pdfBytes.sublist(dataStart, dataEnd);
        final inflated = decoder.decodeBytes(slice);
        if (inflated.isNotEmpty) {
          final text = latin1.decode(inflated, allowInvalid: true);
          _extractPdfTextOperators(text, out);
        }
      } catch (_) {
        // Nem todo stream é FlateDecode (ex.: imagens JPEG); ignora com segurança.
      }
    }

    return out.toString().replaceAll(RegExp(r'[ \t]{2,}'), ' ').trim();
  }

  /// Extrai e classifica valores financeiros S-27b de um PDF (incluindo Extrato de Betel,
  /// Carta de Agradecimento ATV, Extratos Bancários, S-26, S-30 e TO-62).
  static ExtractedAccountPdfData parseAccountPdf(
    Uint8List pdfBytes, {
    String fileName = '',
  }) {
    final rawLatin = latin1.decode(pdfBytes, allowInvalid: true);
    final metaTitle = _extractMetadataTitle(pdfBytes);
    final isMsPrintToPdf = rawLatin.contains('Microsoft: Print To PDF');
    final isEncrypted = rawLatin.contains('/Encrypt');
    final text = extractText(pdfBytes);
    final combined = '$fileName\n$metaTitle\n$text';
    final form = _detectFormType(combined);

    final allAmounts = <int>[];
    for (final m in _brlRegex.allMatches(text)) {
      final cents = _parseBrlToCents(m.group(1));
      if (cents != null) allAmounts.add(cents);
    }

    String? hint;
    if (text.trim().isEmpty && isEncrypted) {
      hint = 'PDF protegido/criptografado (comum em extratos de banco como Mercado Pago). Informe os valores manualmente.';
    } else if (text.trim().isEmpty && isMsPrintToPdf) {
      hint =
          'PDF gerado via "Microsoft Print to PDF" (texto convertido em desenho vetorial sem camada de texto). '
          'Baixe diretamente em PDF pelo JW Hub para leitura automática.';
    }

    final obraMundialSum = _sumAmountsNear(text, const [
      'obra mundial',
      'worldwide work',
    ]);
    final electronicSum = _sumAmountsNear(text, const [
      'donate.jw.org',
      'donativos eletr',
      'electronic donat',
    ]);
    final betelFunds = _findAmountNear(text, const [
      'retirada da conta em betel',
      'fundos mantidos em betel',
    ]);
    final interestSum = _sumAmountsNear(text, const ['rendimentos', 'juros']);

    return ExtractedAccountPdfData(
      rawText: text,
      detectedForm: form,
      extractionHint: hint,
      allAmountsCents: allAmounts,
      donativosObraMundialCents: obraMundialSum,
      donativosCongregacaoCents: _findAmountNear(text, const [
        'donativos.*congrega.*local',
        'despesas da congrega',
      ]),
      donativosEletronicosCents: electronicSum,
      fundosBetelCents: betelFunds,
      jurosRendimentosCents: interestSum,
      despesasGeraisCents: _findAmountNear(text, const [
        'despesas gerais',
        'total de despesas',
        'despesas locais',
      ]),
      assembleiaEventosCents: _findAmountNear(text, const [
        'assembleia',
        'congresso',
      ]),
      grandesDespesasPrevistasCents: _findAmountNear(text, const [
        'grandes despesas',
      ]),
      transferenciaBetelTo62Cents: _findAmountNear(text, const [
        'to-62',
        'transfer.*betel',
        'valor transferido',
      ]),
      saldoFinalCents: _findAmountNear(text, const [
        'saldo final',
        'saldo atual',
        'ending balance',
        'saldo em conta',
      ]),
    );
  }

  static String _detectFormType(String text) {
    final upper = text.toUpperCase();
    if (upper.contains('S-26') || upper.contains('FOLHA DE CONTAS')) {
      return 'S-26';
    }
    if (upper.contains('S-30') ||
        upper.contains('RELATÓRIO MENSAL') ||
        upper.contains('RELATORIO MENSAL')) {
      return 'S-30';
    }
    if (upper.contains('TO-62') || upper.contains('REGISTRO DE TRANSFER')) {
      return 'TO-62';
    }
    if (upper.contains('S-25B') || upper.contains('AUDITORIA')) {
      return 'S-25b';
    }
    if (upper.contains('CARTA DE AGRADECIMENTO')) {
      return 'Carta ATV';
    }
    if (upper.contains('FUNDOS MANTIDOS EM BETEL') ||
        upper.contains('CONTA DA CONGREGAÇÃO EM BETEL') ||
        upper.contains('CONTA DA CONGREGACAO EM BETEL')) {
      return 'Betel';
    }
    if (upper.contains('EXTRATO')) return 'Extrato';
    return 'Outro';
  }

  static int? _sumAmountsNear(String text, List<String> patterns) {
    final lines = text.split('\n');
    int total = 0;
    bool found = false;
    for (final line in lines) {
      final lower = line.toLowerCase();
      if (patterns.any((p) => RegExp(p).hasMatch(lower))) {
        final matches = _brlRegex.allMatches(line).toList();
        if (matches.isNotEmpty) {
          final cents = _parseBrlToCents(matches.last.group(1));
          if (cents != null) {
            total += cents;
            found = true;
          }
        }
      }
    }
    return found ? total : null;
  }

  static String _extractMetadataTitle(Uint8List pdfBytes) {
    final marker = ascii.encode('/Title (');
    final idx = _indexOf(pdfBytes, marker, 0);
    if (idx == -1) return '';
    final start = idx + marker.length;
    int end = start;
    while (end < pdfBytes.length &&
        pdfBytes[end] != 0x29 &&
        end - start < 240) {
      if (pdfBytes[end] == 0x5C && end + 1 < pdfBytes.length) end++;
      end++;
    }
    if (end <= start) return '';
    final slice = pdfBytes.sublist(start, end);
    // Detecta BOM UTF-16BE (FE FF), usado pelo Microsoft Print to PDF
    if (slice.length >= 2 && slice[0] == 0xFE && slice[1] == 0xFF) {
      final buf = StringBuffer();
      for (int i = 2; i + 1 < slice.length; i += 2) {
        buf.writeCharCode((slice[i] << 8) | slice[i + 1]);
      }
      return buf.toString();
    }
    return latin1.decode(slice, allowInvalid: true);
  }

  static int? _findAmountNear(String text, List<String> patterns) {
    final lines = text.split('\n');
    for (final line in lines) {
      final lower = line.toLowerCase();
      for (final p in patterns) {
        if (RegExp(p).hasMatch(lower)) {
          final m = _brlRegex.firstMatch(line);
          if (m != null) return _parseBrlToCents(m.group(1));
        }
      }
    }
    return null;
  }

  static int? _parseBrlToCents(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final clean = raw.replaceAll('.', '').replaceAll(',', '.').trim();
    final val = double.tryParse(clean);
    if (val == null) return null;
    return (val * 100).round();
  }

  static void _extractPdfTextOperators(String streamText, StringBuffer out) {
    final literalRegex = RegExp(r'\(([^()\\]*(?:\\.[^()\\]*)*)\)\s*Tj');
    final arrayRegex = RegExp(r'\[((?:[^\[\]]|\\\[|\\\])*)\]\s*TJ');
    final innerLit = RegExp(r'\(([^()\\]*(?:\\.[^()\\]*)*)\)');

    if (streamText.contains('Tj')) {
      for (final m in literalRegex.allMatches(streamText)) {
        final decoded = _unescapePdfString(m.group(1) ?? '');
        if (decoded.trim().isNotEmpty) {
          out.writeln(decoded);
        }
      }
    }
    if (streamText.contains('TJ')) {
      for (final m in arrayRegex.allMatches(streamText)) {
        final buf = StringBuffer();
        for (final inner in innerLit.allMatches(m.group(1) ?? '')) {
          buf.write(_unescapePdfString(inner.group(1) ?? ''));
        }
        final s = buf.toString();
        if (s.trim().isNotEmpty) {
          out.writeln(s);
        }
      }
    }
  }

  static String _unescapePdfString(String s) {
    return s
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\r', ' ')
        .replaceAll(r'\t', ' ')
        .replaceAll(r'\(', '(')
        .replaceAll(r'\)', ')')
        .replaceAll(r'\\', '\\');
  }

  static int _indexOf(Uint8List haystack, List<int> needle, int start) {
    final limit = haystack.length - needle.length;
    for (int i = start; i <= limit; i++) {
      bool match = true;
      for (int j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          match = false;
          break;
        }
      }
      if (match) return i;
    }
    return -1;
  }
}
