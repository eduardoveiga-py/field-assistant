import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'congregation_accounts_models.dart';

/// Resultado da extração estruturada de texto e valores monetários de um PDF
/// (`S-26`, `S-30`, `TO-62`, Extrato de Betel, Carta ATV ou Extrato Bancário).
class ExtractedAccountPdfData {
  final String rawText;
  final String detectedForm; // 'S-26', 'S-30', 'TO-62', 'Betel', 'Carta ATV', 'Extrato', 'S-25b', 'Outro'
  final String? detectedMonthKey; // Ex.: '2026-11'
  final String? extractionHint;
  final List<int> allAmountsCents;
  final int parsedTransactionsCount;
  final int? donativosObraMundialCents; // O (caixas de donativos)
  final int? resolucaoMensalCents; // Resolução mensal p/ obra mundial
  final int? donativosCongregacaoCents; // C
  final int? donativosEletronicosCents; // CE
  final int? depositosEspecieCents; // D (caixas depositadas)
  final int? fundosBetelCents; // F
  final int? jurosRendimentosCents; // J
  final int? despesasGeraisCents; // G / despesas operacionais
  final int? assembleiaEventosCents;
  final int? grandesDespesasPrevistasCents; // GP
  final int? transferenciaBetelTo62Cents; // Para Betel / TO-62
  final String? to62ConfirmationRef; // Ex.: #3341522
  final String? to62DateBr; // Data do envio TO-62 (DD/MM/AAAA)
  final int?
  maxCashDonationCents; // Maior donativo individual em espécie (Ap. C § 5)
  final int?
  diferencaDonativosS26Cents; // Resumo -> Entradas -> Total (ideal 0,00)
  final int? saldoFinalCents;

  const ExtractedAccountPdfData({
    required this.rawText,
    required this.detectedForm,
    this.detectedMonthKey,
    this.extractionHint,
    required this.allAmountsCents,
    this.parsedTransactionsCount = 0,
    this.donativosObraMundialCents,
    this.resolucaoMensalCents,
    this.donativosCongregacaoCents,
    this.donativosEletronicosCents,
    this.depositosEspecieCents,
    this.fundosBetelCents,
    this.jurosRendimentosCents,
    this.despesasGeraisCents,
    this.assembleiaEventosCents,
    this.grandesDespesasPrevistasCents,
    this.transferenciaBetelTo62Cents,
    this.to62ConfirmationRef,
    this.to62DateBr,
    this.maxCashDonationCents,
    this.diferencaDonativosS26Cents,
    this.saldoFinalCents,
  });

  bool get hasSuggestedValues =>
      donativosObraMundialCents != null ||
      resolucaoMensalCents != null ||
      donativosCongregacaoCents != null ||
      donativosEletronicosCents != null ||
      depositosEspecieCents != null ||
      fundosBetelCents != null ||
      jurosRendimentosCents != null ||
      despesasGeraisCents != null ||
      assembleiaEventosCents != null ||
      grandesDespesasPrevistasCents != null ||
      transferenciaBetelTo62Cents != null ||
      to62DateBr != null ||
      maxCashDonationCents != null ||
      diferencaDonativosS26Cents != null ||
      saldoFinalCents != null;

  /// Mescla apenas os campos detectados sobre o lançamento mensal existente.
  CongregationMonthlyLedger mergeInto(CongregationMonthlyLedger base) {
    final isS26 = detectedForm == 'S-26';
    final isS30 = detectedForm == 'S-30';
    final isExtrato = detectedForm == 'Extrato';
    final mergedMaxCash = maxCashDonationCents != null
        ? math.max(base.maiorDonativoEspecieCents, maxCashDonationCents!)
        : null;
    final onTimeFromTo62 = to62DateBr != null
        ? CongregationAccountsState.isTo62DateOnTime(base.monthKey, to62DateBr!)
        : null;
    return base.copyWith(
      donativosObraMundialCents: donativosObraMundialCents,
      resolucaoMensalCents: resolucaoMensalCents,
      donativosCongregacaoCents: donativosCongregacaoCents,
      donativosEletronicosCents: donativosEletronicosCents,
      depositosEspecieCents: depositosEspecieCents,
      fundosBetelCents: fundosBetelCents,
      jurosRendimentosCents: jurosRendimentosCents,
      despesasGeraisCents: despesasGeraisCents,
      assembleiaEventosCents: assembleiaEventosCents,
      grandesDespesasPrevistasCents: grandesDespesasPrevistasCents,
      transferenciaBetelTo62Cents: transferenciaBetelTo62Cents,
      to62ConfirmationRef: to62ConfirmationRef,
      to62SubmittedDate: to62DateBr,
      to62EnviadoNoPrazo: onTimeFromTo62 == true ? true : null,
      maiorDonativoEspecieCents: mergedMaxCash,
      diferencaDonativosS26Cents: diferencaDonativosS26Cents,
      saldoExtratoBancarioCents: isExtrato ? saldoFinalCents : null,
      saldoS26Cents: isS26 ? saldoFinalCents : null,
      saldoS30Cents: isS30 ? saldoFinalCents : null,
    );
  }

  /// Mapeia o formulário detectado para a chave oficial do slot S-27b.
  String get targetSlotKey {
    switch (detectedForm) {
      case 'S-26':
        return 's26';
      case 'S-30':
        return 's30';
      case 'TO-62':
        return 'to62';
      case 'S-25b':
        return 's25b';
      case 'Carta ATV':
      case 'Betel':
        return 'correspondencia_betel';
      case 'Extrato':
        return 'extratos_bancarios';
      default:
        return 'despesas';
    }
  }
}

class _PdfTextSpan {
  final double x;
  final double y;
  final String text;
  const _PdfTextSpan(this.x, this.y, this.text);
}

class _PdfObj {
  final String dict;
  final Uint8List? rawStream;
  final bool isFlate;
  const _PdfObj(this.dict, this.rawStream, this.isFlate);
}

/// Extrator puro Dart (100% offline, Web/iOS/iPad/Windows/Linux/macOS safe) com:
/// - Descompressão `FlateDecode` (`package:archive`);
/// - Decodificador completo de **`ToUnicode` CMap** (`beginbfchar` e `beginbfrange`,
///   suportando PDFs `Skia/PDF` salvos pelo Chrome/Edge no JW Hub!);
/// - Reconstrução de linhas por coordenadas `(x, y)` para tabelas `S-26`/`S-30`;
/// - Leitura de `Extrato de Betel`, `Carta de Agradecimento ATV` e extratos bancários.
class PdfTextExtractor {
  PdfTextExtractor._();

  static final RegExp _brlRegex = RegExp(
    r'(?:R\$\s*)?(-?\d{1,3}(?:\.\d{3})*,\d{2}|-?\d+,\d{2})',
  );

  static const Map<String, int> _ptMonths = {
    'janeiro': 1,
    'fevereiro': 2,
    'março': 3,
    'marco': 3,
    'abril': 4,
    'maio': 5,
    'junho': 6,
    'julho': 7,
    'agosto': 8,
    'setembro': 9,
    'outubro': 10,
    'novembro': 11,
    'dezembro': 12,
  };

  /// Extrai o texto legível **por página** (1 entrada por página do PDF, em ordem).
  /// Suporta `/Pages -> /Kids -> /Page -> /Contents` (único ou array) e `ToUnicode` CMap.
  static List<String> extractTextByPage(Uint8List pdfBytes) {
    final objs = _parseObjects(pdfBytes);
    final fontCMaps = _resolveFontCMaps(objs);
    final decoder = const ZLibDecoder();

    List<String> extractFromStreamObj(_PdfObj? obj) {
      if (obj == null || obj.rawStream == null || obj.rawStream!.length < 8) {
        return const [];
      }
      if (obj.dict.contains('/Subtype /Image') ||
          obj.dict.contains('/Subtype/Image')) {
        return const [];
      }
      Uint8List bytes = obj.rawStream!;
      if (obj.isFlate) {
        try {
          bytes = Uint8List.fromList(decoder.decodeBytes(bytes));
        } catch (_) {
          return const [];
        }
      }
      if (bytes.isEmpty) return const [];
      final content = latin1.decode(bytes, allowInvalid: true);
      if (content.contains('beginbfchar') || content.contains('beginbfrange')) {
        return const [];
      }
      if (!content.contains('Tj') && !content.contains('TJ')) return const [];
      return _extractLinesFromContentStream(content, fontCMaps);
    }

    // Descobre nós `/Type /Page` percorrendo `/Pages` -> `/Kids` em ordem.
    final pageObjNums = <int>[];
    final refRe = RegExp(r'(\d+)\s+0\s+R');
    final visited = <int>{};

    void collectPages(int objNum) {
      if (!visited.add(objNum)) return;
      final obj = objs[objNum];
      if (obj == null || obj.rawStream != null) return;
      final isPagesNode = RegExp(r'/Type\s*/Pages\b').hasMatch(obj.dict);
      final isPageNode =
          !isPagesNode && RegExp(r'/Type\s*/Page\b').hasMatch(obj.dict);
      if (isPagesNode) {
        final kidsMatch = RegExp(
          r'/Kids\s*\[([^\]]+)\]',
          dotAll: true,
        ).firstMatch(obj.dict);
        if (kidsMatch != null) {
          for (final km in refRe.allMatches(kidsMatch.group(1)!)) {
            final child = int.tryParse(km.group(1)!);
            if (child != null) collectPages(child);
          }
        }
      } else if (isPageNode) {
        pageObjNums.add(objNum);
      }
    }

    // Encontra nó raiz `/Catalog` -> `/Pages` ou primeiro `/Type /Pages` sem `/Parent`.
    int? rootPagesNum;
    for (final entry in objs.entries) {
      if (RegExp(r'/Type\s*/Catalog\b').hasMatch(entry.value.dict)) {
        final pm = RegExp(r'/Pages\s+(\d+)\s+0\s+R')
            .firstMatch(entry.value.dict);
        if (pm != null) {
          rootPagesNum = int.tryParse(pm.group(1)!);
          break;
        }
      }
    }
    if (rootPagesNum == null) {
      for (final entry in objs.entries) {
        if (RegExp(r'/Type\s*/Pages\b').hasMatch(entry.value.dict) &&
            !entry.value.dict.contains('/Parent')) {
          rootPagesNum = entry.key;
          break;
        }
      }
    }
    if (rootPagesNum != null) collectPages(rootPagesNum);

    if (pageObjNums.isNotEmpty) {
      final pages = <String>[];
      for (final pNum in pageObjNums) {
        final pObj = objs[pNum];
        if (pObj == null) {
          pages.add('');
          continue;
        }
        final lines = <String>[];
        final arrMatch = RegExp(
          r'/Contents\s*\[([^\]]+)\]',
          dotAll: true,
        ).firstMatch(pObj.dict);
        if (arrMatch != null) {
          for (final cm in refRe.allMatches(arrMatch.group(1)!)) {
            final cNum = int.tryParse(cm.group(1)!);
            if (cNum != null) lines.addAll(extractFromStreamObj(objs[cNum]));
          }
        } else {
          final singleMatch = RegExp(r'/Contents\s+(\d+)\s+0\s+R')
              .firstMatch(pObj.dict);
          if (singleMatch != null) {
            final cNum = int.tryParse(singleMatch.group(1)!);
            if (cNum != null) lines.addAll(extractFromStreamObj(objs[cNum]));
          }
        }
        pages.add(lines.join('\n').trim());
      }
      return pages;
    }

    // Fallback: 1 entrada por stream de texto em ordem
    final fallback = <String>[];
    final sortedKeys = objs.keys.toList()..sort();
    for (final k in sortedKeys) {
      final lines = extractFromStreamObj(objs[k]);
      if (lines.isNotEmpty) fallback.add(lines.join('\n').trim());
    }
    return fallback;
  }

  /// Normaliza acentos e caixa para matching resiliente de títulos em PDFs.
  static String _normalizePt(String raw) => raw
      .toLowerCase()
      .replaceAll(RegExp(r'[áàâãä]'), 'a')
      .replaceAll(RegExp(r'[éèêë]'), 'e')
      .replaceAll(RegExp(r'[íìîï]'), 'i')
      .replaceAll(RegExp(r'[óòôõö]'), 'o')
      .replaceAll(RegExp(r'[úùûü]'), 'u')
      .replaceAll('ç', 'c');

  /// Identifica qual página do PDF `S-26` é a folha de **Confronto — Conta Bancária**.
  /// Quando o texto não permite confirmar com segurança, retorna **por padrão a última página**.
  static ({int pageIndex, bool detectedByText, int score, String reason})
  detectConfrontoPageIndex(List<String> pageTexts) {
    if (pageTexts.isEmpty) {
      return (
        pageIndex: 0,
        detectedByText: false,
        score: 0,
        reason: 'PDF sem páginas legíveis.',
      );
    }

    int bestIdx = pageTexts.length - 1;
    int bestScore = 0;

    for (int i = 0; i < pageTexts.length; i++) {
      final norm = _normalizePt(pageTexts[i]);
      if (norm.trim().isEmpty) continue;
      int score = 0;
      if (norm.contains('confronto') && norm.contains('conta banc')) {
        score += 10;
      }
      if (norm.contains('confronto')) score += 5;
      if (norm.contains('saldo final que aparece no extrato')) score += 6;
      if (norm.contains('depositos que nao aparecem')) score += 5;
      if (norm.contains('taxas bancarias nao registradas')) score += 5;
      if (norm.contains('ainda nao processad')) score += 5;
      if (norm.contains('saldo apos confronto')) score += 6;
      if (norm.contains('nao registradas na folha de contas')) score += 4;
      if (norm.contains('saldo disponivel no final do mes') &&
          !norm.contains('confronto')) {
        score -= 2;
      }
      if (score > bestScore ||
          (score == bestScore && score > 0 && i > bestIdx)) {
        bestScore = score;
        bestIdx = i;
      }
    }

    if (bestScore >= 5) {
      return (
        pageIndex: bestIdx,
        detectedByText: true,
        score: bestScore,
        reason:
            'Página ${bestIdx + 1} identificada automaticamente pelos campos de "CONFRONTO — CONTA BANCÁRIA".',
      );
    }

    final lastIdx = pageTexts.length - 1;
    return (
      pageIndex: lastIdx,
      detectedByText: false,
      score: bestScore,
      reason:
          'Padrão selecionado: última página (${lastIdx + 1} de ${pageTexts.length}) — confirme visualmente antes de gravar.',
    );
  }

  /// Extrai o texto legível (com linhas reconstruídas via `ToUnicode` CMap e `(x, y)`).
  static String extractText(Uint8List pdfBytes) {
    final objs = _parseObjects(pdfBytes);
    final fontCMaps = _resolveFontCMaps(objs);
    final decoder = const ZLibDecoder();
    final allLines = <String>[];

    for (final obj in objs.values) {
      if (obj.rawStream == null || obj.rawStream!.length < 8) continue;
      // Ignora streams de CMap e imagens
      if (obj.dict.contains('/Subtype /Image') ||
          obj.dict.contains('/Subtype/Image')) {
        continue;
      }
      Uint8List bytes = obj.rawStream!;
      if (obj.isFlate) {
        try {
          bytes = Uint8List.fromList(decoder.decodeBytes(bytes));
        } catch (_) {
          continue;
        }
      }
      if (bytes.isEmpty) continue;
      final content = latin1.decode(bytes, allowInvalid: true);
      if (content.contains('beginbfchar') || content.contains('beginbfrange')) {
        continue;
      }
      if (!content.contains('Tj') && !content.contains('TJ')) continue;
      final lines = _extractLinesFromContentStream(content, fontCMaps);
      allLines.addAll(lines);
    }

    // Fallback se não houver estrutura de objetos padrão (ex.: snippets sintéticos em teste)
    if (allLines.isEmpty) {
      final rawLatin = latin1.decode(pdfBytes, allowInvalid: true);
      final buf = StringBuffer();
      _extractSimpleLiterals(rawLatin, buf);
      if (buf.isNotEmpty) return buf.toString().trim();
    }

    return allLines.join('\n').trim();
  }

  /// Extrai e classifica valores financeiros S-27b de um PDF (JW Hub `S-26`, `S-30`,
  /// `TO-62`, Extrato de Betel, Carta de Agradecimento ATV e Extratos Bancários).
  static ExtractedAccountPdfData parseAccountPdf(
    Uint8List pdfBytes, {
    String fileName = '',
    String? preExtractedText,
  }) {
    final rawLatin = latin1.decode(pdfBytes, allowInvalid: true);
    final metaTitle = _extractMetadataTitle(pdfBytes);
    final isMsPrintToPdf = rawLatin.contains('Microsoft: Print To PDF');
    final isEncrypted = rawLatin.contains('/Encrypt');
    final text =
        (preExtractedText != null && preExtractedText.trim().isNotEmpty)
        ? preExtractedText.trim()
        : extractText(pdfBytes);
    final combined = '$fileName\n$metaTitle\n$text';
    final form = _detectFormType(combined);
    final monthKey = _detectMonthKey(text) ?? _detectMonthKey(fileName);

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
          'PDF gerado via "Microsoft Print to PDF" (texto convertido em curvas vetoriais). '
          'No navegador, use Imprimir -> "Salvar como PDF" (Skia/Chrome) para leitura automática!';
    }

    if (form == 'S-26') {
      return _parseS26(text, monthKey, allAmounts, hint);
    }
    if (form == 'S-30') {
      return _parseS30(text, monthKey, allAmounts, hint);
    }
    if (form == 'TO-62') {
      return _parseTo62(text, monthKey, allAmounts, hint);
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
      detectedMonthKey: monthKey,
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
        'para betel',
        'valor transferido',
      ]),
      saldoFinalCents: _findAmountNear(text, const [
        'saldo dispon[ií]vel',
        'saldo final',
        'saldo atual',
        'ending balance',
        'saldo em conta',
      ]),
    );
  }

  /// Parser dedicado ao formato oficial da **Folha de Contas (S-26)** do JW Hub.
  static ExtractedAccountPdfData _parseS26(
    String text,
    String? monthKey,
    List<int> allAmounts,
    String? hint,
  ) {
    final lines = text.split('\n');
    int sumO = 0;
    int sumC = 0;
    int sumCE = 0;
    int sumD = 0;
    int sumG = 0;
    int sumJ = 0;
    int sumGP = 0;
    int sumF = 0;
    int to62 = 0;
    int maxCash = 0;
    int txCount = 0;
    bool hasO = false,
        hasC = false,
        hasCE = false,
        hasD = false,
        hasG = false,
        hasJ = false,
        hasGP = false,
        hasF = false,
        hasTo62 = false;

    int? saldoFinal;
    int? diferencaDonativos;
    int? resolucaoMensal;
    String? to62Ref;

    // Agrupa os streams do mesmo bloco de página por coordenada Y aproximada;
    // quando descrição e valor estão em linhas consecutivas (ex.: Extrato de Betel / ATV),
    // `_findAmountNear` e `_sumAmountsNear` olham também a próxima linha!
    final txRow = RegExp(
      r'^\s*(\d{1,2})\s+(.+?)\s+(CE|GP|O|C|D|G|J|F)\s+([\d.,]+(?:\s+[\d.,]+)?)\s*$',
    );
    final betelTransferRow = RegExp(
      r'^\s*\d{1,2}\s+.*para\s+betel.*?(\d{1,3}(?:\.\d{3})*,\d{2})\s*$',
      caseSensitive: false,
    );
    final confRefRe = RegExp(r'#(\d{4,12})');

    bool insideResumoEntradas = false;
    bool seenResumoConta = false;
    for (int i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      final lower = line.toLowerCase();
      final upper = line.toUpperCase();

      if (upper == 'ENTRADAS' || upper.startsWith('ENTRADAS ')) {
        insideResumoEntradas = !seenResumoConta;
      } else if (upper == 'CONTA' || upper.startsWith('CONTA ')) {
        if (i > 0 && insideResumoEntradas) {
          insideResumoEntradas = false;
          seenResumoConta = true;
        }
      }

      // Transferência Para Betel (TO-62)
      if (lower.contains('para betel')) {
        final bm = betelTransferRow.firstMatch(line);
        final val = bm != null
            ? _parseBrlToCents(bm.group(1))
            : _lastAmountOnLine(line);
        if (val != null) {
          to62 += val;
          hasTo62 = true;
          txCount++;
          final rm = confRefRe.firstMatch(line);
          if (rm != null) to62Ref = '#${rm.group(1)}';
          continue;
        }
      }

      // Movimentações por símbolo oficial S-26 (§ 33.3)
      final tm = txRow.firstMatch(line);
      if (tm != null) {
        final descLower = tm.group(2)!.toLowerCase();
        final sym = tm.group(3)!;
        final valMatches = _brlRegex.allMatches(tm.group(4)!).toList();
        if (valMatches.isNotEmpty) {
          final firstVal = _parseBrlToCents(valMatches.first.group(1));
          if (firstVal != null) {
            txCount++;
            switch (sym) {
              case 'O':
                sumO += firstVal;
                if (firstVal > maxCash) maxCash = firstVal;
                hasO = true;
              case 'C':
                sumC += firstVal;
                if (firstVal > maxCash) maxCash = firstVal;
                hasC = true;
              case 'CE':
                sumCE += firstVal;
                hasCE = true;
              case 'D':
                sumD += firstVal;
                if (firstVal > maxCash) maxCash = firstVal;
                hasD = true;
              case 'J':
                sumJ += firstVal;
                hasJ = true;
              case 'F':
                sumF += firstVal;
                hasF = true;
              case 'GP':
                sumGP += firstVal;
                hasGP = true;
              case 'G':
                // Ignora linhas de resolução mensal se já contabilizadas no Para Betel
                if (!descLower.contains('resolu')) {
                  sumG += firstVal;
                  hasG = true;
                }
            }
            continue;
          }
        }
      }

      // Linha de Resolução mensal (resumo inferior do S-26, ex.: "Resolução mensal (180,00) G")
      if (lower.contains('resolu') && lower.contains('(')) {
        final inside = _brlRegex.firstMatch(line);
        if (inside != null) {
          final v = _parseBrlToCents(inside.group(1));
          if (v != null) {
            resolucaoMensal = v;
          }
        }
      }

      // Quadro RESUMO: Saldo disponível no final do mês
      if (lower.contains('saldo dispon') ||
          lower.contains('deve ser igual a r\$')) {
        final v =
            _lastAmountOnLine(line) ??
            (i + 1 < lines.length ? _lastAmountOnLine(lines[i + 1]) : null) ??
            (i + 2 < lines.length ? _lastAmountOnLine(lines[i + 2]) : null);
        if (v != null) saldoFinal = v;
      }

      // Quadro RESUMO: ENTRADAS -> Total (deve ser 0,00 per § 37)
      // Ignora o "Total 1.212,96" da categoria CONTA!
      if (lower.startsWith('total ') &&
          insideResumoEntradas &&
          !seenResumoConta &&
          diferencaDonativos == null &&
          i > 0 &&
          lines
              .sublist((i - 4).clamp(0, i), i)
              .any(
                (prev) =>
                    prev.toUpperCase().contains('SAÍDA') ||
                    prev.toUpperCase().contains('SAIDA'),
              )) {
        final v = _lastAmountOnLine(line);
        if (v != null && v != saldoFinal) diferencaDonativos = v;
      }
    }

    // Fallback por rótulos simples (ex.: testes unitários ou PDFs resumidos)
    if (!hasO) {
      final f = _findAmountNear(text, const ['obra mundial']);
      if (f != null) {
        sumO = f;
        hasO = true;
      }
    }
    if (!hasG) {
      final f = _findAmountNear(text, const [
        'despesas gerais',
        'total de despesas',
      ]);
      if (f != null) {
        sumG = f;
        hasG = true;
      }
    }
    saldoFinal ??= _findAmountNear(text, const [
      'saldo final',
      'saldo atual',
      'saldo em conta',
    ]);

    return ExtractedAccountPdfData(
      rawText: text,
      detectedForm: 'S-26',
      detectedMonthKey: monthKey,
      extractionHint: hint,
      allAmountsCents: allAmounts,
      parsedTransactionsCount: txCount,
      donativosObraMundialCents: hasO ? sumO : null,
      resolucaoMensalCents: resolucaoMensal,
      donativosCongregacaoCents: hasC ? sumC : null,
      donativosEletronicosCents: hasCE ? sumCE : null,
      depositosEspecieCents: hasD ? sumD : null,
      fundosBetelCents: hasF ? sumF : null,
      jurosRendimentosCents: hasJ ? sumJ : null,
      despesasGeraisCents: hasG ? sumG : null,
      grandesDespesasPrevistasCents: hasGP ? sumGP : null,
      transferenciaBetelTo62Cents: hasTo62 ? to62 : null,
      to62ConfirmationRef: to62Ref,
      maxCashDonationCents: maxCash > 0 ? maxCash : null,
      diferencaDonativosS26Cents: diferencaDonativos,
      saldoFinalCents: saldoFinal,
    );
  }

  /// Parser dedicado ao **Registro de Transferência de Fundos (TO-62)**.
  /// Extrai data de envio (`DD/MM/AAAA`), confirmação `#` e valor transferido.
  static ExtractedAccountPdfData _parseTo62(
    String text,
    String? monthKey,
    List<int> allAmounts,
    String? hint,
  ) {
    final dateRe = RegExp(r'\b(\d{2}/\d{2}/20\d{2})\b');
    final confRe = RegExp(
      r'(?:#|confirma[cç][aã]o\s*(?:n[º°o.]*)?\s*[:\-]?\s*)(\d{4,16})',
      caseSensitive: false,
    );
    final dateMatch = dateRe.firstMatch(text);
    final confMatch = confRe.firstMatch(text);
    final amount =
        _findAmountNear(text, const [
          'valor transferido',
          'total transferido',
          'total da transfer',
          'total',
          'obra mundial',
        ]) ??
        (allAmounts.isNotEmpty
            ? allAmounts.reduce((a, b) => a > b ? a : b)
            : null);

    String? detectedMonth = monthKey;
    if (detectedMonth == null && dateMatch != null) {
      final p = dateMatch.group(1)!.split('/');
      final day = int.tryParse(p[0]) ?? 15;
      final m = int.tryParse(p[1]) ?? 1;
      final y = int.tryParse(p[2]) ?? DateTime.now().year;
      // TO-62 enviado até o dia 15 geralmente refere-se ao mês anterior (§ 26)!
      final refDate = day <= 15 ? DateTime(y, m - 1, 1) : DateTime(y, m, 1);
      detectedMonth =
          '${refDate.year}-${refDate.month.toString().padLeft(2, '0')}';
    }

    return ExtractedAccountPdfData(
      rawText: text,
      detectedForm: 'TO-62',
      detectedMonthKey: detectedMonth,
      extractionHint: hint,
      allAmountsCents: allAmounts,
      transferenciaBetelTo62Cents: amount,
      to62ConfirmationRef: confMatch != null ? '#${confMatch.group(1)}' : null,
      to62DateBr: dateMatch?.group(1),
    );
  }

  /// Parser dedicado ao **Relatório Mensal de Contas (S-30)** do JW Hub (labels exatos!).
  static ExtractedAccountPdfData _parseS30(
    String text,
    String? monthKey,
    List<int> allAmounts,
    String? hint,
  ) {
    final saldoFinal = _findAmountNear(text, const [
      'fundos da congrega.*dispon',
      'saldo dispon.*final do m',
      'saldo.*final',
    ]);
    return ExtractedAccountPdfData(
      rawText: text,
      detectedForm: 'S-30',
      detectedMonthKey: monthKey,
      extractionHint: hint,
      allAmountsCents: allAmounts,
      donativosObraMundialCents: _findAmountNear(text, const [
        'donativos.*obra mundial.*caixa',
        'donativos para a obra mundial',
        'obra mundial.*caixa',
      ]),
      resolucaoMensalCents: _findAmountNear(text, const [
        'resolu.*donativo mensal',
        'resolu.*mensal',
      ]),
      donativosCongregacaoCents: _findAmountNear(text, const [
        'donativos para a congrega.*caixas',
      ]),
      donativosEletronicosCents: _findAmountNear(text, const [
        'donativos para a congrega.*eletr',
        'donativos eletr',
      ]),
      fundosBetelCents: _findAmountNear(text, const ['fundos de betel']),
      jurosRendimentosCents: _findAmountNear(text, const [
        'juros banc',
        'rendiment',
      ]),
      despesasGeraisCents: _findAmountNear(text, const [
        'total das despesas da congrega',
        'total das despesas',
      ]),
      grandesDespesasPrevistasCents: _findAmountNear(text, const [
        'total de grandes despesas futuras',
        'grandes despesas',
      ]),
      saldoFinalCents: saldoFinal,
    );
  }

  static String? _detectMonthKey(String text) {
    final lower = text.toLowerCase();
    for (final entry in _ptMonths.entries) {
      final m = RegExp('${entry.key}\\s+(?:de\\s+)?(20\\d{2})')
          .firstMatch(lower);
      if (m != null) {
        final year = m.group(1)!;
        final month = entry.value.toString().padLeft(2, '0');
        return '$year-$month';
      }
    }
    final iso = RegExp(r'(20\d{2})-(0[1-9]|1[0-2])').firstMatch(text);
    if (iso != null) return '${iso.group(1)}-${iso.group(2)}';
    return null;
  }

  static int? _lastAmountOnLine(String line) {
    final matches = _brlRegex.allMatches(line).toList();
    if (matches.isEmpty) return null;
    return _parseBrlToCents(matches.last.group(1));
  }

  /// **ORDEM CRÍTICA**: checa `S-30` ANTES de `S-26`, porque o cabeçalho de instruções
  /// do formulário oficial `S-30` cita `(S-26)`!
  static String _detectFormType(String text) {
    final upper = text.toUpperCase();
    if (upper.contains('S-30') ||
        upper.contains('RELATÓRIO MENSAL') ||
        upper.contains('RELATORIO MENSAL')) {
      return 'S-30';
    }
    if (upper.contains('S-26') || upper.contains('FOLHA DE CONTAS')) {
      return 'S-26';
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
    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      final lower = line.toLowerCase();
      if (patterns.any((p) => RegExp(p).hasMatch(lower))) {
        final v =
            _lastAmountOnLine(line) ??
            (i + 1 < lines.length ? _lastAmountOnLine(lines[i + 1]) : null);
        if (v != null) {
          total += v;
          found = true;
        }
      }
    }
    return found ? total : null;
  }

  static int? _findAmountNear(String text, List<String> patterns) {
    final lines = text.split('\n');
    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      final lower = line.toLowerCase();
      for (final p in patterns) {
        if (RegExp(p).hasMatch(lower)) {
          final v =
              _lastAmountOnLine(line) ??
              (i + 1 < lines.length ? _lastAmountOnLine(lines[i + 1]) : null);
          if (v != null) return v;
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

  // ---- Parser de objetos PDF & ToUnicode CMap ----

  static Map<int, _PdfObj> _parseObjects(Uint8List data) {
    final objs = <int, _PdfObj>{};
    final latin = latin1.decode(data, allowInvalid: true);
    final headerRe = RegExp(r'(\d+)\s+(\d+)\s+obj\b');

    for (final m in headerRe.allMatches(latin)) {
      final num = int.tryParse(m.group(1)!);
      if (num == null) continue;
      final bodyStart = m.end;
      final endObjIdx = latin.indexOf('endobj', bodyStart);
      if (endObjIdx == -1 || endObjIdx <= bodyStart) continue;

      final streamMarkerIdx = latin.indexOf('stream', bodyStart);
      if (streamMarkerIdx != -1 && streamMarkerIdx < endObjIdx) {
        final dict = latin.substring(bodyStart, streamMarkerIdx);
        int ds = streamMarkerIdx + 6;
        if (ds < data.length && data[ds] == 0x0D) ds++;
        if (ds < data.length && data[ds] == 0x0A) ds++;
        final endStreamIdx = latin.indexOf('endstream', ds);
        if (endStreamIdx != -1 && endStreamIdx <= endObjIdx) {
          int de = endStreamIdx;
          while (de > ds && (data[de - 1] == 0x0A || data[de - 1] == 0x0D)) {
            de--;
          }
          final rawStream = de > ds ? data.sublist(ds, de) : null;
          objs[num] = _PdfObj(dict, rawStream, dict.contains('/FlateDecode'));
          continue;
        }
      }
      objs[num] = _PdfObj(latin.substring(bodyStart, endObjIdx), null, false);
    }
    return objs;
  }

  static Map<String, Map<int, String>> _resolveFontCMaps(
    Map<int, _PdfObj> objs,
  ) {
    final fontCMaps = <String, Map<int, String>>{};
    final decoder = const ZLibDecoder();
    final fontRefRe = RegExp(r'/(F\d+)\s+(\d+)\s+0\s+R');
    final toUniRe = RegExp(r'/ToUnicode\s+(\d+)\s+0\s+R');

    for (final obj in objs.values) {
      if (obj.rawStream != null) continue;
      for (final fm in fontRefRe.allMatches(obj.dict)) {
        final fontKey = fm.group(1)!;
        if (fontCMaps.containsKey(fontKey)) continue;
        final fontObjNum = int.tryParse(fm.group(2)!);
        final fontObj = fontObjNum != null ? objs[fontObjNum] : null;
        if (fontObj == null) continue;
        final tuMatch = toUniRe.firstMatch(fontObj.dict);
        final tuObjNum = tuMatch != null
            ? int.tryParse(tuMatch.group(1)!)
            : null;
        final tuObj = tuObjNum != null ? objs[tuObjNum] : null;
        if (tuObj == null || tuObj.rawStream == null) continue;
        try {
          final inflated = tuObj.isFlate
              ? decoder.decodeBytes(tuObj.rawStream!)
              : tuObj.rawStream!;
          final cmapText = latin1.decode(inflated, allowInvalid: true);
          final parsed = _parseCMap(cmapText);
          if (parsed.isNotEmpty) fontCMaps[fontKey] = parsed;
        } catch (_) {}
      }
    }
    return fontCMaps;
  }

  static Map<int, String> _parseCMap(String cmapText) {
    final map = <int, String>{};

    // beginbfchar ... endbfchar
    final bfCharBlock = RegExp(
      r'beginbfchar\s*(.*?)\s*endbfchar',
      dotAll: true,
    );
    final bfCharPair = RegExp(r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>');
    for (final block in bfCharBlock.allMatches(cmapText)) {
      for (final p in bfCharPair.allMatches(block.group(1)!)) {
        final src = int.tryParse(p.group(1)!, radix: 16);
        if (src != null) map[src] = _hexUtf16ToString(p.group(2)!);
      }
    }

    // beginbfrange ... endbfrange
    final bfRangeBlock = RegExp(
      r'beginbfrange\s*(.*?)\s*endbfrange',
      dotAll: true,
    );
    final bfRangeSimple = RegExp(
      r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>',
    );
    final bfRangeArray = RegExp(
      r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*\[([^\]]+)\]',
    );
    final hexItem = RegExp(r'<([0-9A-Fa-f]+)>');

    for (final block in bfRangeBlock.allMatches(cmapText)) {
      final body = block.group(1)!;
      for (final r in bfRangeSimple.allMatches(body)) {
        final start = int.tryParse(r.group(1)!, radix: 16);
        final end = int.tryParse(r.group(2)!, radix: 16);
        final base = int.tryParse(r.group(3)!, radix: 16);
        if (start == null || end == null || base == null || end < start) {
          continue;
        }
        final count = end - start;
        if (count > 512) continue;
        for (int i = 0; i <= count; i++) {
          map[start + i] = String.fromCharCode(base + i);
        }
      }
      for (final r in bfRangeArray.allMatches(body)) {
        final start = int.tryParse(r.group(1)!, radix: 16);
        if (start == null) continue;
        int offset = 0;
        for (final h in hexItem.allMatches(r.group(3)!)) {
          map[start + offset] = _hexUtf16ToString(h.group(1)!);
          offset++;
        }
      }
    }
    return map;
  }

  static String _hexUtf16ToString(String hex) {
    final clean = hex.length.isOdd ? '0$hex' : hex;
    final buf = StringBuffer();
    for (int i = 0; i + 3 < clean.length; i += 4) {
      final unit = int.tryParse(clean.substring(i, i + 4), radix: 16);
      if (unit != null) buf.writeCharCode(unit);
    }
    if (buf.isEmpty && clean.length == 2) {
      final unit = int.tryParse(clean, radix: 16);
      if (unit != null) buf.writeCharCode(unit);
    }
    return buf.toString();
  }

  static String _decodeHexWithCMap(String hex, Map<int, String>? cmap) {
    final clean = hex.length.isOdd ? '${hex}0' : hex;
    final buf = StringBuffer();
    if (cmap != null && cmap.isNotEmpty) {
      for (int i = 0; i + 3 < clean.length; i += 4) {
        final code = int.tryParse(clean.substring(i, i + 4), radix: 16);
        if (code != null) {
          buf.write(cmap[code] ?? ' ');
        }
      }
      return buf.toString();
    }
    // Fallback direto UTF-16BE / Latin1
    for (int i = 0; i + 1 < clean.length; i += 2) {
      final byte = int.tryParse(clean.substring(i, i + 2), radix: 16);
      if (byte != null && byte >= 32 && byte <= 255) {
        buf.writeCharCode(byte);
      }
    }
    return buf.toString();
  }

  static List<String> _extractLinesFromContentStream(
    String content,
    Map<String, Map<int, String>> fontCMaps,
  ) {
    final spans = <_PdfTextSpan>[];
    String activeFont = '';
    double tx = 0;
    double ty = 0;
    double lineX = 0;
    double lineY = 0;

    final tokenRe = RegExp(
      r'/(F\d+)\s+[\d.\-]+\s+Tf|'
      r'([\d.\-]+)\s+[\d.\-]+\s+[\d.\-]+\s+([\d.\-]+)\s+([\d.\-]+)\s+([\d.\-]+)\s+Tm|'
      r'([\d.\-]+)\s+([\d.\-]+)\s+(?:Td|TD)|'
      r'<([0-9A-Fa-f]+)>\s*Tj|'
      r'\(([^()\\]*(?:\\.[^()\\]*)*)\)\s*Tj|'
      r'\[((?:[^\[\]]|\\\[|\\\])*)\]\s*TJ',
      dotAll: true,
    );

    final innerHexOrLit = RegExp(
      r'<([0-9A-Fa-f]+)>|\(([^()\\]*(?:\\.[^()\\]*)*)\)',
    );

    for (final m in tokenRe.allMatches(content)) {
      if (m.group(1) != null) {
        activeFont = m.group(1)!;
      } else if (m.group(2) != null) {
        tx = double.tryParse(m.group(4)!) ?? tx;
        ty = double.tryParse(m.group(5)!) ?? ty;
        lineX = tx;
        lineY = ty;
      } else if (m.group(6) != null) {
        final dx = double.tryParse(m.group(6)!) ?? 0;
        final dy = double.tryParse(m.group(7)!) ?? 0;
        lineX += dx;
        lineY += dy;
        tx = lineX;
        ty = lineY;
      } else if (m.group(8) != null) {
        final decoded = _decodeHexWithCMap(m.group(8)!, fontCMaps[activeFont]);
        if (decoded.isNotEmpty) {
          spans.add(_PdfTextSpan(tx, ty, decoded));
          tx += decoded.length * 4.2;
        }
      } else if (m.group(9) != null) {
        final decoded = _unescapePdfString(m.group(9)!);
        if (decoded.isNotEmpty) {
          spans.add(_PdfTextSpan(tx, ty, decoded));
          tx += decoded.length * 4.2;
        }
      } else if (m.group(10) != null) {
        final cmap = fontCMaps[activeFont];
        final buf = StringBuffer();
        for (final inner in innerHexOrLit.allMatches(m.group(10)!)) {
          if (inner.group(1) != null) {
            buf.write(_decodeHexWithCMap(inner.group(1)!, cmap));
          } else if (inner.group(2) != null) {
            buf.write(_unescapePdfString(inner.group(2)!));
          }
        }
        final decoded = buf.toString();
        if (decoded.isNotEmpty) {
          spans.add(_PdfTextSpan(tx, ty, decoded));
          tx += decoded.length * 4.2;
        }
      }
    }

    if (spans.isEmpty) return const [];

    // Agrupa spans próximos no eixo Y (tolerância de 4 pt) na mesma linha
    final grouped = <List<_PdfTextSpan>>[];
    for (final span in spans) {
      List<_PdfTextSpan>? target;
      for (final row in grouped) {
        if ((row.first.y - span.y).abs() <= 4.0) {
          target = row;
          break;
        }
      }
      if (target != null) {
        target.add(span);
      } else {
        grouped.add([span]);
      }
    }

    // Ordena linhas por Y (topo -> base; Skia usa transform invertida onde Y cresce p/ baixo!)
    final isTopDown =
        grouped.length >= 2 && grouped.first.first.y < grouped.last.first.y;
    grouped.sort(
      (a, b) => isTopDown
          ? a.first.y.compareTo(b.first.y)
          : b.first.y.compareTo(a.first.y),
    );

    final lines = <String>[];
    for (final row in grouped) {
      row.sort((a, b) => a.x.compareTo(b.x));
      final buf = StringBuffer();
      double? prevX;
      for (final s in row) {
        if (prevX != null &&
            (s.x - prevX) > 12 &&
            !buf.toString().endsWith(' ') &&
            !s.text.startsWith(' ')) {
          buf.write(' ');
        }
        buf.write(s.text);
        prevX = s.x + s.text.length * 4.2;
      }
      final cleaned = buf
          .toString()
          .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
          .trim();
      if (cleaned.isNotEmpty) lines.add(cleaned);
    }
    return lines;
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
    if (slice.length >= 2 && slice[0] == 0xFE && slice[1] == 0xFF) {
      final buf = StringBuffer();
      for (int i = 2; i + 1 < slice.length; i += 2) {
        buf.writeCharCode((slice[i] << 8) | slice[i + 1]);
      }
      return buf.toString();
    }
    return latin1.decode(slice, allowInvalid: true);
  }

  static void _extractSimpleLiterals(String streamText, StringBuffer out) {
    final literalRegex = RegExp(r'\(([^()\\]*(?:\\.[^()\\]*)*)\)\s*Tj');
    for (final m in literalRegex.allMatches(streamText)) {
      final decoded = _unescapePdfString(m.group(1) ?? '');
      if (decoded.trim().isNotEmpty) out.writeln(decoded);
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
