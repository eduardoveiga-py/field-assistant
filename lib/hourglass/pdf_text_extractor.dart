import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'congregation_accounts_models.dart';
import 'statement_reconciliation_engine.dart';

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
  final int? saldoFinalCents; // Saldo disponível final total
  final int? saldoContaS26Cents; // Dez/2026+: Resumo -> CONTA -> Total
  final int?
  saldoOutraContaS26Cents; // Dez/2026+: Resumo -> OUTRA CONTA -> Total
  final int? remessaViaBetelCents; // Dez/2026+: coberto por Betel / CE
  final int? remessaViaBancoCents; // Dez/2026+: complemento da conta bancária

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
    this.saldoContaS26Cents,
    this.saldoOutraContaS26Cents,
    this.remessaViaBetelCents,
    this.remessaViaBancoCents,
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
      remessaViaBetelCents != null ||
      remessaViaBancoCents != null ||
      to62DateBr != null ||
      maxCashDonationCents != null ||
      diferencaDonativosS26Cents != null ||
      saldoFinalCents != null ||
      saldoContaS26Cents != null ||
      saldoOutraContaS26Cents != null;

  /// Mescla apenas os campos detectados sobre o lançamento mensal existente.
  /// Extratos bancários / de Betel nunca sobrescrevem campos O/C/CE/J/D/G/GP do HUB.
  CongregationMonthlyLedger mergeInto(CongregationMonthlyLedger base) {
    final isS26 = detectedForm == 'S-26';
    final isS30 = detectedForm == 'S-30';
    final isTo62 = detectedForm == 'TO-62';
    final isExtrato = detectedForm == 'Extrato';
    final isBetel = detectedForm == 'Betel';
    final isHubDoc = isS26 || isS30 || isTo62;
    final mergedMaxCash = isHubDoc && maxCashDonationCents != null
        ? math.max(base.maiorDonativoEspecieCents, maxCashDonationCents!)
        : null;
    final onTimeFromTo62 = isHubDoc && to62DateBr != null
        ? CongregationAccountsState.isTo62DateOnTime(base.monthKey, to62DateBr!)
        : null;
    return base.copyWith(
      donativosObraMundialCents: isHubDoc ? donativosObraMundialCents : null,
      resolucaoMensalCents: isHubDoc ? resolucaoMensalCents : null,
      donativosCongregacaoCents: isHubDoc ? donativosCongregacaoCents : null,
      donativosEletronicosCents: isHubDoc ? donativosEletronicosCents : null,
      depositosEspecieCents: isHubDoc ? depositosEspecieCents : null,
      fundosBetelCents: isHubDoc ? fundosBetelCents : null,
      jurosRendimentosCents: isHubDoc ? jurosRendimentosCents : null,
      despesasGeraisCents: isHubDoc ? despesasGeraisCents : null,
      assembleiaEventosCents: isHubDoc ? assembleiaEventosCents : null,
      grandesDespesasPrevistasCents: isHubDoc
          ? grandesDespesasPrevistasCents
          : null,
      transferenciaBetelTo62Cents: isHubDoc
          ? transferenciaBetelTo62Cents
          : null,
      remessaViaBetelCents: isHubDoc ? remessaViaBetelCents : null,
      remessaViaBancoCents: isHubDoc ? remessaViaBancoCents : null,
      to62ConfirmationRef: isHubDoc ? to62ConfirmationRef : null,
      to62SubmittedDate: isHubDoc ? to62DateBr : null,
      to62EnviadoNoPrazo: onTimeFromTo62 == true ? true : null,
      maiorDonativoEspecieCents: mergedMaxCash,
      diferencaDonativosS26Cents: isS26 ? diferencaDonativosS26Cents : null,
      saldoExtratoBancarioCents: isExtrato ? saldoFinalCents : null,
      saldoExtratoBetelCents: isBetel ? saldoFinalCents : null,
      saldoS26Cents: isS26 ? saldoFinalCents : null,
      saldoContaS26Cents: isS26 ? saldoContaS26Cents : null,
      saldoOutraContaS26Cents: isS26 ? saldoOutraContaS26Cents : null,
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

/// Linha horizontal em branco detectada vetorialmente em uma página PDF (coordenadas `0..1`, topo-esquerdo).
class PdfNormalizedLine {
  final double x0;
  final double x1;
  final double y;
  final String source; // 'rect' | 'stroke' | 'underscore'

  const PdfNormalizedLine({
    required this.x0,
    required this.x1,
    required this.y,
    this.source = 'rect',
  });

  double get width => x1 - x0;
  double get centerX => (x0 + x1) / 2;
}

/// Coordenada exata normalizada (`0..1`) de um campo escalar (data ou item numerado) no Confronto.
class PdfConfrontoFieldSlot {
  final int pageIndex;
  final double x0;
  final double x1;
  final double lineY;
  final double fontSizeHint;

  const PdfConfrontoFieldSlot({
    required this.pageIndex,
    required this.x0,
    required this.x1,
    required this.lineY,
    this.fontSizeHint = 8.0,
  });

  double get width => x1 - x0;
}

/// Linha da tabela do Item 5 (Descrição/Referência + Valor).
class PdfConfrontoRowSlot {
  final int pageIndex;
  final double refX0;
  final double refX1;
  final double valX0;
  final double valX1;
  final double lineY;

  const PdfConfrontoRowSlot({
    required this.pageIndex,
    required this.refX0,
    required this.refX1,
    required this.valX0,
    required this.valX1,
    required this.lineY,
  });
}

/// Mapa geométrico completo de um quadro de Confronto (`CONTA BANCÁRIA` ou `OUTRA CONTA`).
class PdfConfrontoSectionLayout {
  final PdfConfrontoFieldSlot? dateSlot;
  final Map<int, PdfConfrontoFieldSlot> itemSlots;
  final List<PdfConfrontoRowSlot> item5Rows;
  final int? expectedReconciledCents;

  const PdfConfrontoSectionLayout({
    this.dateSlot,
    this.itemSlots = const {},
    this.item5Rows = const [],
    this.expectedReconciledCents,
  });

  bool get hasAnySlot =>
      dateSlot != null || itemSlots.isNotEmpty || item5Rows.isNotEmpty;

  Set<int> get pageIndices => {
    if (dateSlot != null) dateSlot!.pageIndex,
    for (final s in itemSlots.values) s.pageIndex,
    for (final r in item5Rows) r.pageIndex,
  };
}

/// Resultado da detecção dinâmica do layout de Confronto em um PDF `S-26`
/// (suporta layout legado de coluna única, layout Dez/2026+ de duas colunas,
/// deslocamento vertical variável e quebras entre páginas).
class PdfConfrontoLayout {
  final bool hasOtherAccount;
  final bool detectedByStructure;
  final int pageCount;
  final PdfConfrontoSectionLayout mainAccount;
  final PdfConfrontoSectionLayout? otherAccount;
  final int? resumoContaTotalCents;
  final int? resumoOutraContaTotalCents;
  final int? resumoSaldoDisponivelCents;
  final String summary;

  const PdfConfrontoLayout({
    required this.hasOtherAccount,
    required this.detectedByStructure,
    required this.pageCount,
    required this.mainAccount,
    this.otherAccount,
    this.resumoContaTotalCents,
    this.resumoOutraContaTotalCents,
    this.resumoSaldoDisponivelCents,
    required this.summary,
  });

  List<int> get affectedPageIndices {
    final set = <int>{
      ...mainAccount.pageIndices,
      if (otherAccount != null) ...otherAccount!.pageIndices,
    };
    final out = set.toList()..sort();
    return out;
  }

  /// Página inicial sugerida (0-indexed) para visualização padrão.
  int get primaryPageIndex {
    final pages = affectedPageIndices;
    if (pages.isNotEmpty) return pages.first;
    return pageCount > 0 ? pageCount - 1 : 0;
  }
}

class _PdfMatrix {
  final double a, b, c, d, e, f;
  const _PdfMatrix(this.a, this.b, this.c, this.d, this.e, this.f);
  static const _PdfMatrix identity = _PdfMatrix(1, 0, 0, 1, 0, 0);

  /// Multiplica `this * other` (convenção PDF: linha-vetor `[x y 1] * M`).
  _PdfMatrix mul(_PdfMatrix o) => _PdfMatrix(
    a * o.a + b * o.c,
    a * o.b + b * o.d,
    c * o.a + d * o.c,
    c * o.b + d * o.d,
    e * o.a + f * o.c + o.e,
    e * o.b + f * o.d + o.f,
  );

  ({double x, double y}) apply(double x, double y) =>
      (x: a * x + c * y + e, y: b * x + d * y + f);
}

class _PdfTextSpan {
  final double x;
  final double y;
  final String text;
  final double fontSize;
  const _PdfTextSpan(this.x, this.y, this.text, {this.fontSize = 8.0});
}

class _PdfFontInfo {
  final Map<int, String>? toUnicode;
  final bool isMacRoman;
  const _PdfFontInfo({this.toUnicode, this.isMacRoman = false});
}

class _PdfObj {
  final String dict;
  final Uint8List? rawStream;
  final bool isFlate;
  const _PdfObj(this.dict, this.rawStream, this.isFlate);
}

class _ParsedPdfPage {
  final int pageIndex;
  final double pageWidth;
  final double pageHeight;
  final List<_PdfTextSpan> spans; // normalizado 0..1 top-down
  final List<PdfNormalizedLine> lines; // normalizado 0..1 top-down
  final List<String> textLines;

  const _ParsedPdfPage({
    required this.pageIndex,
    required this.pageWidth,
    required this.pageHeight,
    required this.spans,
    required this.lines,
    required this.textLines,
  });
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
  /// Suporta `/Pages -> /Kids -> /Page -> /Contents` (único ou array), matrizes `q/Q/cm`,
  /// `ToUnicode` CMap (Chrome/Skia) e `MacRomanEncoding` (Safari/Quartz).
  static List<String> extractTextByPage(Uint8List pdfBytes) {
    final parsedPages = _parsePages(pdfBytes);
    if (parsedPages.isNotEmpty) {
      return parsedPages.map((p) => p.textLines.join('\n').trim()).toList();
    }
    return const [];
  }

  /// Normaliza acentos, ligaturas (`ﬁ`/`ﬂ`) e caixa para matching resiliente de títulos em PDFs.
  static String _normalizePt(String raw) => raw
      .replaceAll('\uFB01', 'fi')
      .replaceAll('\uFB02', 'fl')
      .toLowerCase()
      .replaceAll(RegExp(r'[áàâãä]'), 'a')
      .replaceAll(RegExp(r'[éèêë]'), 'e')
      .replaceAll(RegExp(r'[íìîï]'), 'i')
      .replaceAll(RegExp(r'[óòôõö]'), 'o')
      .replaceAll(RegExp(r'[úùûü]'), 'u')
      .replaceAll('ç', 'c');

  /// Identifica qual página do PDF `S-26` é a folha principal (inicial) de **Confronto — Conta Bancária**.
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
      if (norm.contains('depositos que nao aparecem') ||
          norm.contains('mas que nao aparecem no')) {
        score += 5;
      }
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

  /// Detecta **dinamicamente** as coordenadas exatas (`0..1`, origem topo-esquerdo) de
  /// todos os campos dos quadros **CONFRONTO — CONTA BANCÁRIA (1–9)** e
  /// **CONFRONTO DE OUTRA CONTA — FUNDOS MANTIDOS EM BETEL (1–8)** em qualquer PDF `S-26`:
  /// - Suporta layout **legado** (coluna única, até Nov/2026) e **novo** (duas colunas, Dez/2026+);
  /// - Suporta **qualquer quantidade de lançamentos / deslocamento vertical**;
  /// - Suporta **quebra entre páginas** (ex.: itens 1–6 na pág. 2 e 7–9 na pág. 3);
  /// - Suporta linhas desenhadas como `re f`, traço `m l S` ou underscores `______`.
  static PdfConfrontoLayout detectConfrontoLayout(Uint8List pdfBytes) {
    final pages = _parsePages(pdfBytes);
    if (pages.isEmpty) {
      return const PdfConfrontoLayout(
        hasOtherAccount: false,
        detectedByStructure: false,
        pageCount: 0,
        mainAccount: PdfConfrontoSectionLayout(),
        summary: 'PDF sem páginas legíveis — usando coordenadas padrão.',
      );
    }

    // 1. Detecta se o PDF usa o novo layout de 2 colunas ("OUTRA CONTA" / "FUNDOS MANTIDOS EM BETEL").
    bool hasOtherAccount = false;
    double splitX = 0.50;
    for (final page in pages) {
      final rightSpans = page.spans.where((s) => s.x >= 0.45).toList();
      final rightNorm = _normalizePt(rightSpans.map((s) => s.text).join(' '));
      if (rightNorm.contains('confronto de outra conta') ||
          (rightNorm.contains('outra conta') &&
              rightNorm.contains('fundos mantidos em betel'))) {
        hasOtherAccount = true;
        // Encontra a borda mais à esquerda do cabeçalho direito para posicionar a divisória no vão.
        final rightHeader = rightSpans.where((s) {
          final n = _normalizePt(s.text);
          return n.contains('confronto de outra') || n.contains('outra conta');
        }).toList();
        if (rightHeader.isNotEmpty) {
          final minX = rightHeader.map((s) => s.x).reduce(math.min);
          splitX = (minX - 0.08).clamp(0.46, 0.52).toDouble();
        }
        break;
      }
    }

    // 2. Percorre páginas em ordem com máquina de estados persistente entre quebras de página.
    bool inMain = false;
    bool mainClosed = false;
    bool inOther = false;
    bool otherClosed = false;

    PdfConfrontoFieldSlot? mainDate;
    final mainItems = <int, PdfConfrontoFieldSlot>{};
    final mainItem5Rows = <PdfConfrontoRowSlot>[];
    int? mainExpectedCents;

    PdfConfrontoFieldSlot? otherDate;
    final otherItems = <int, PdfConfrontoFieldSlot>{};
    final otherItem5Rows = <PdfConfrontoRowSlot>[];
    int? otherExpectedCents;

    bool mainInItem5 = false;
    bool otherInItem5 = false;

    int? resumoContaCents;
    int? resumoOutraContaCents;
    int? resumoSaldoTotalCents;
    String activeResumoCat = '';

    void processSectionOnPage({
      required int pageIndex,
      required List<_PdfTextSpan> colSpans,
      required List<PdfNormalizedLine> colLines,
      required bool isOther,
    }) {
      final wasInItem5AtStart = isOther ? otherInItem5 : mainInItem5;
      // Agrupa spans por linha visual (Y próximo).
      final rows = _groupSpansIntoRows(colSpans, yTol: 0.006);

      // Encontra âncoras de data e itens numerados dentro desta coluna.
      final itemAnchors = <({int num, double y})>[];
      double? dateLabelY;
      double? dateLabelX;
      double? item5HeaderEndY;

      for (final row in rows) {
        final rawText = _joinRowSpans(row);
        final norm = _normalizePt(rawText).trim();
        if (norm.isEmpty) continue;
        final rowY = row.first.y;
        final rowMinX = row.map((s) => s.x).reduce(math.min);

        // Nota de conferência ("O valor no item 9 deve ser igual a R$ 1.096,20...")
        final checkMatch = RegExp(
          r'valor no item\s*!?\s*(\d)\s+deve ser igual a\s*r\$\s*!?\s*([\d.,]+)',
        ).firstMatch(norm);
        if (checkMatch != null) {
          final itemNum = int.tryParse(checkMatch.group(1)!);
          final cents = _parseBrlToCents(checkMatch.group(2));
          if (cents != null) {
            if (isOther && itemNum == 8) {
              otherExpectedCents = cents;
            } else if (!isOther && itemNum == 9) {
              mainExpectedCents = cents;
            } else if (!isOther && itemNum == 8 && !hasOtherAccount) {
              mainExpectedCents = cents;
            }
          }
          continue;
        }

        // Início do quadro RESUMO encerra a seção esquerda.
        if (!isOther && (norm == 'resumo' || norm.startsWith('resumo '))) {
          mainClosed = true;
          inMain = false;
          mainInItem5 = false;
          activeResumoCat = '';
          break;
        }

        if (isOther) {
          if (norm.contains('confronto de outra conta') ||
              (norm.contains('fundos mantidos em betel') && !otherClosed)) {
            inOther = true;
            continue;
          }
          if (!inOther || otherClosed) continue;
        } else {
          if (norm == 'confronto' ||
              norm.startsWith('confronto ') ||
              norm.contains('conta bancaria')) {
            if (!mainClosed && !norm.contains('outra conta')) {
              inMain = true;
              continue;
            }
          }
          if (!inMain || mainClosed) continue;
        }

        // Data do preenchimento
        if (norm.contains('data do preenchimento')) {
          dateLabelY = rowY;
          dateLabelX = rowMinX;
          continue;
        }

        // Itens numerados: "1. ...", "2. ...", ..., "9. ..."
        final numMatch = RegExp(r'^([1-9])\.\s*').firstMatch(norm);
        if (numMatch != null) {
          final num = int.parse(numMatch.group(1)!);
          final maxItem = isOther ? 8 : 9;
          if (num >= 1 && num <= maxItem) {
            // Garante que é realmente a coluna do número (evita casar texto solto).
            if (rowMinX < (isOther ? 0.62 : 0.25)) {
              itemAnchors.add((num: num, y: rowY));
              if (num == 5) {
                if (isOther) {
                  otherInItem5 = true;
                } else {
                  mainInItem5 = true;
                }
              } else if (num == 6) {
                if (isOther) {
                  otherInItem5 = false;
                } else {
                  mainInItem5 = false;
                }
              }
            }
          }
          continue;
        }

        // Cabeçalho da mini-tabela do item 5 (cheque / descrição / valor)
        if ((isOther ? otherInItem5 : mainInItem5) &&
            (norm.contains('valor') ||
                norm.contains('cheque') ||
                norm.contains('descricao'))) {
          item5HeaderEndY = math.max(item5HeaderEndY ?? rowY, rowY);
        }
      }

      // Se estamos na página do quadro RESUMO (fora do Confronto), captura os totais oficiais.
      if (!isOther && !inMain) {
        var seenResumoHeading = false;
        for (final row in rows) {
          final rawText = _joinRowSpans(row);
          final norm = _normalizePt(rawText).trim();
          if (norm.isEmpty) continue;
          if (norm == 'resumo' || norm.startsWith('resumo ')) {
            seenResumoHeading = true;
            activeResumoCat = '';
            continue;
          }
          if (!seenResumoHeading) continue;
          if (norm == 'entradas') {
            activeResumoCat = 'entradas';
          } else if (norm == 'conta') {
            activeResumoCat = 'conta';
          } else if (norm == 'outra conta') {
            activeResumoCat = 'outra';
          } else if (norm.startsWith('saldo dispon')) {
            final v = _lastAmountOnLine(rawText);
            if (v != null) resumoSaldoTotalCents = v;
            activeResumoCat = '';
          } else if (norm.startsWith('total ')) {
            final v = _lastAmountOnLine(rawText);
            if (v != null) {
              if (activeResumoCat == 'conta') resumoContaCents = v;
              if (activeResumoCat == 'outra') resumoOutraContaCents = v;
            }
          }
        }
      }

      // Associa linha da Data do preenchimento.
      if (dateLabelY != null) {
        PdfNormalizedLine? bestDateLine;
        double bestDist = double.infinity;
        for (final l in colLines) {
          if (l.x0 < (dateLabelX ?? 0) + 0.08) continue;
          if (l.width < 0.08) continue;
          final d = (l.y - dateLabelY).abs();
          if (d <= 0.018 && d < bestDist) {
            bestDist = d;
            bestDateLine = l;
          }
        }
        if (bestDateLine != null) {
          final slot = PdfConfrontoFieldSlot(
            pageIndex: pageIndex,
            x0: bestDateLine.x0,
            x1: bestDateLine.x1,
            lineY: bestDateLine.y,
            fontSizeHint: 8.2,
          );
          if (isOther) {
            otherDate ??= slot;
          } else {
            mainDate ??= slot;
          }
        }
      }

      // Ordena âncoras e mapeia cada item escalar (1..4, 6..9 / 6..8) para sua linha exata.
      itemAnchors.sort((a, b) => a.y.compareTo(b.y));
      final valueColMinX = isOther ? 0.68 : 0.24;

      // Limite inferior da seção nesta página (para itens antes de RESUMO/rodapé).
      double sectionBottomLimit = 0.91;
      for (final row in rows) {
        final norm = _normalizePt(_joinRowSpans(row)).trim();
        if (norm == 'resumo' || norm.startsWith('resumo ')) {
          sectionBottomLimit = math.min(
            sectionBottomLimit,
            row.first.y - 0.005,
          );
          break;
        }
      }

      for (int i = 0; i < itemAnchors.length; i++) {
        final cur = itemAnchors[i];
        if (cur.num == 5) continue;
        final nextY = (i + 1 < itemAnchors.length)
            ? itemAnchors[i + 1].y - 0.002
            : sectionBottomLimit;

        final candidates = colLines.where((l) {
          if (l.y < cur.y - 0.004 || l.y > nextY) return false;
          if (l.x0 < valueColMinX) return false;
          if (l.width < 0.055 || l.width > 0.25) return false;
          return true;
        }).toList()..sort((a, b) => a.y.compareTo(b.y));

        if (candidates.isNotEmpty) {
          final chosen = candidates.last;
          final slot = PdfConfrontoFieldSlot(
            pageIndex: pageIndex,
            x0: chosen.x0,
            x1: chosen.x1,
            lineY: chosen.y,
            fontSizeHint: 8.0,
          );
          if (isOther) {
            otherItems[cur.num] = slot;
          } else {
            mainItems[cur.num] = slot;
          }
        }

        if (isOther && cur.num == 8) {
          otherClosed = true;
          inOther = false;
        } else if (!isOther && cur.num == 9) {
          mainClosed = true;
          inMain = false;
        }
      }

      // Captura linhas da tabela do item 5 (pares de linhas horizontais lado a lado).
      final item5Anchor = itemAnchors.where((a) => a.num == 5).firstOrNull;
      final item6Anchor = itemAnchors.where((a) => a.num == 6).firstOrNull;
      final shouldScanItem5 =
          item5Anchor != null || (wasInItem5AtStart && item6Anchor != null);
      if (shouldScanItem5) {
        final topY = item5HeaderEndY != null
            ? item5HeaderEndY + 0.006
            : (item5Anchor != null ? item5Anchor.y + 0.025 : 0.04);
        final botY = item6Anchor != null
            ? item6Anchor.y - 0.004
            : sectionBottomLimit;

        final rowCandidates =
            colLines
                .where(
                  (l) =>
                      l.y >= topY &&
                      l.y <= botY &&
                      l.width >= 0.06 &&
                      l.width <= 0.26 &&
                      l.source != 'underscore',
                )
                .toList()
              ..sort((a, b) => a.y.compareTo(b.y));

        // Agrupa pares com mesmo Y (tolerância 0.006).
        final lineGroups = <List<PdfNormalizedLine>>[];
        for (final l in rowCandidates) {
          List<PdfNormalizedLine>? hit;
          for (final g in lineGroups) {
            if ((g.first.y - l.y).abs() <= 0.006) {
              hit = g;
              break;
            }
          }
          if (hit != null) {
            hit.add(l);
          } else {
            lineGroups.add([l]);
          }
        }
        for (final g in lineGroups) {
          if (g.length < 2) continue;
          g.sort((a, b) => a.x0.compareTo(b.x0));
          final refLine = g.first;
          final valLine = g.last;
          if (valLine.x0 <= refLine.x1 - 0.01) continue;
          final rowSlot = PdfConfrontoRowSlot(
            pageIndex: pageIndex,
            refX0: refLine.x0,
            refX1: refLine.x1,
            valX0: valLine.x0,
            valX1: valLine.x1,
            lineY: (refLine.y + valLine.y) / 2,
          );
          if (isOther) {
            otherItem5Rows.add(rowSlot);
          } else {
            mainItem5Rows.add(rowSlot);
          }
        }
      }
    }

    for (final page in pages) {
      if (hasOtherAccount) {
        final leftSpans = page.spans.where((s) => s.x < splitX).toList();
        final rightSpans = page.spans.where((s) => s.x >= splitX).toList();
        final leftLines = page.lines.where((l) => l.centerX < splitX).toList();
        final rightLines = page.lines
            .where((l) => l.centerX >= splitX)
            .toList();

        processSectionOnPage(
          pageIndex: page.pageIndex,
          colSpans: leftSpans,
          colLines: leftLines,
          isOther: false,
        );
        processSectionOnPage(
          pageIndex: page.pageIndex,
          colSpans: rightSpans,
          colLines: rightLines,
          isOther: true,
        );
      } else {
        processSectionOnPage(
          pageIndex: page.pageIndex,
          colSpans: page.spans,
          colLines: page.lines,
          isOther: false,
        );
      }
    }

    final mainSec = PdfConfrontoSectionLayout(
      dateSlot: mainDate,
      itemSlots: mainItems,
      item5Rows: mainItem5Rows,
      expectedReconciledCents: mainExpectedCents ?? resumoContaCents,
    );
    final otherSec = hasOtherAccount
        ? PdfConfrontoSectionLayout(
            dateSlot: otherDate,
            itemSlots: otherItems,
            item5Rows: otherItem5Rows,
            expectedReconciledCents:
                otherExpectedCents ?? resumoOutraContaCents,
          )
        : null;

    final detectedMainCount = mainItems.length;
    final detectedOtherCount = otherItems.length;
    final detectedByStructure =
        detectedMainCount >= 5 && (!hasOtherAccount || detectedOtherCount >= 5);

    final pagesUsed = <int>{
      ...mainSec.pageIndices,
      if (otherSec != null) ...otherSec.pageIndices,
    }.toList()..sort();

    final summary = detectedByStructure
        ? (hasOtherAccount
              ? 'Layout Dez/2026+ detectado automaticamente nas páginas ${pagesUsed.map((i) => i + 1).join(' e ')} '
                    '(Conta Bancária: $detectedMainCount/8 campos + ${mainItem5Rows.length} linhas; '
                    'Outra Conta/Betel: $detectedOtherCount/7 campos + ${otherItem5Rows.length} linhas).'
              : 'Layout legado (coluna única) detectado automaticamente na(s) página(s) ${pagesUsed.map((i) => i + 1).join(' e ')} '
                    '($detectedMainCount/8 campos + ${mainItem5Rows.length} linhas).')
        : 'Não foi possível mapear todas as linhas vetoriais do PDF — usando coordenadas padrão na página selecionada.';

    return PdfConfrontoLayout(
      hasOtherAccount: hasOtherAccount,
      detectedByStructure: detectedByStructure,
      pageCount: pages.length,
      mainAccount: mainSec,
      otherAccount: otherSec,
      resumoContaTotalCents: resumoContaCents ?? mainExpectedCents,
      resumoOutraContaTotalCents: resumoOutraContaCents ?? otherExpectedCents,
      resumoSaldoDisponivelCents: resumoSaldoTotalCents,
      summary: summary,
    );
  }

  /// Extrai o texto de cada página separadamente (útil para proveniência `p. X` e detecção de corte).
  static List<String> extractPagesText(Uint8List pdfBytes) {
    final parsedPages = _parsePages(pdfBytes);
    if (parsedPages.isNotEmpty) {
      return parsedPages.map((p) => p.textLines.join('\n').trim()).toList();
    }
    final fallback = extractText(pdfBytes);
    return fallback.isEmpty ? const [] : <String>[fallback];
  }

  /// Extrai o texto legível (com linhas reconstruídas via `q/Q/cm`, `ToUnicode` CMap e `MacRomanEncoding`).
  static String extractText(Uint8List pdfBytes) {
    final parsedPages = _parsePages(pdfBytes);
    if (parsedPages.isNotEmpty) {
      final joined = parsedPages
          .map((p) => p.textLines.join('\n').trim())
          .where((s) => s.isNotEmpty)
          .join('\n')
          .trim();
      if (joined.isNotEmpty) return joined;
    }

    // Fallback se não houver estrutura de objetos padrão (ex.: snippets sintéticos em teste)
    final rawLatin = latin1.decode(pdfBytes, allowInvalid: true);
    final buf = StringBuffer();
    _extractSimpleLiterals(rawLatin, buf);
    return buf.toString().trim();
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

    if (form == 'Extrato' || form == 'Betel') {
      final parsedStmt = StatementReconciliationEngine.parseStatement(
        text: text,
        fileName: fileName,
        isBetel: form == 'Betel',
        targetMonthKey: monthKey,
      );
      final stmtMonth = parsedStmt.detectedMonthKeys.length == 1
          ? parsedStmt.detectedMonthKeys.first
          : (monthKey ??
                (parsedStmt.detectedMonthKeys.isNotEmpty
                    ? parsedStmt.detectedMonthKeys.last
                    : null));
      final ambigHint = parsedStmt.hasAmbiguousBalance
          ? 'Saldo final ambíguo — confirme o candidato correto no diálogo de Confronto (evite "saldo atual" de cabeçalho).'
          : null;
      final hintParts = <String>[
        if (hint != null && hint.isNotEmpty) hint,
        ?ambigHint,
      ];
      return ExtractedAccountPdfData(
        rawText: text,
        detectedForm: form,
        detectedMonthKey: stmtMonth,
        extractionHint: hintParts.isEmpty ? null : hintParts.join(' '),
        allAmountsCents: allAmounts,
        parsedTransactionsCount: parsedStmt.transactions.length,
        saldoFinalCents: parsedStmt.effectiveClosingBalanceCents,
      );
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
        'saldo final',
        'saldo de fechamento',
        'saldo dispon[ií]vel',
        'ending balance',
        'saldo atual',
        'saldo em conta',
      ]),
    );
  }

  /// Parser dedicado ao formato oficial da **Folha de Contas (S-26)** do JW Hub
  /// (compatível com o layout legado até Nov/2026 e o novo layout Dez/2026+ com Outra Conta/Betel).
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
    int? saldoConta;
    int? saldoOutraConta;
    int? remessaViaBetel;
    int? remessaViaBanco;
    int? diferencaDonativos;
    int? resolucaoMensal;
    String? to62Ref;

    final txRow = RegExp(
      r'^\s*(\d{1,2})\s+(.+?)\s+(CE|GP|O|C|D|G|J|F)\s+([\d.,]+(?:\s+[\d.,]+)*)\s*$',
    );
    final betelTransferRow = RegExp(
      r'^\s*\d{1,2}\s+.*para\s+betel.*?(\d{1,3}(?:\.\d{3})*,\d{2})',
      caseSensitive: false,
    );
    final confRefRe = RegExp(r'#(\d{4,12})');

    // Estado do quadro RESUMO (distingue ENTRADAS, CONTA e OUTRA CONTA).
    String resumoSection = '';
    bool seenResumoHeader = false;
    bool seenResumoConta = false;

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      final norm = _normalizePt(line);
      final upper = line.toUpperCase();

      if (norm == 'resumo' || norm.startsWith('resumo ')) {
        seenResumoHeader = true;
        resumoSection = '';
        continue;
      }

      if (upper == 'ENTRADAS' || upper.startsWith('ENTRADAS ')) {
        resumoSection = seenResumoHeader || !seenResumoConta ? 'entradas' : '';
      } else if (upper == 'OUTRA CONTA' || upper.startsWith('OUTRA CONTA ')) {
        resumoSection = 'outra';
      } else if (upper == 'CONTA' || upper.startsWith('CONTA ')) {
        if (i > 0 && (seenResumoHeader || resumoSection == 'entradas')) {
          resumoSection = 'conta';
          seenResumoConta = true;
        }
      }

      // Dez/2026+: decomposição da remessa ("De donativos eletrônicos" / "Da conta principal")
      if (norm.contains('de donativos eletronicos')) {
        final v = _lastAmountOnLine(line);
        if (v != null) remessaViaBetel = v;
        continue;
      }
      if (norm.contains('da conta principal da congregacao')) {
        final v = _lastAmountOnLine(line);
        if (v != null) remessaViaBanco = v;
        continue;
      }
      if (norm.contains('applied to remittance')) {
        final v = _lastAmountOnLine(line);
        if (v != null) remessaViaBetel ??= v;
        continue;
      }

      // Transferência Para Betel (TO-62)
      if (norm.contains('para betel')) {
        final bm = betelTransferRow.firstMatch(line);
        final allMatches = _brlRegex.allMatches(line).toList();
        final val = allMatches.isNotEmpty
            ? _parseBrlToCents(allMatches.last.group(1))
            : (bm != null ? _parseBrlToCents(bm.group(1)) : null);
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
        final descNorm = _normalizePt(tm.group(2)!);
        final sym = tm.group(3)!;
        final valMatches = _brlRegex.allMatches(tm.group(4)!).toList();
        if (valMatches.isNotEmpty) {
          final firstVal = _parseBrlToCents(valMatches.first.group(1));
          if (firstVal != null) {
            txCount++;
            // Dez/2026+: depósito em Fundos mantidos em Betel ("Deposit to Account ... D 135,00 135,00")
            if (sym == 'D' &&
                (descNorm.contains('deposit to account') ||
                    descNorm.contains('fundos mantidos em betel'))) {
              sumF += firstVal;
              hasF = true;
              continue;
            }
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
                if (!descNorm.contains('resolu')) {
                  sumG += firstVal;
                  hasG = true;
                }
            }
            continue;
          }
        }
      }

      // Linha de Resolução mensal (ex.: "Resolução mensal (180,00) G")
      if (norm.contains('resolu') && norm.contains('(')) {
        final inside = _brlRegex.firstMatch(line);
        if (inside != null) {
          final v = _parseBrlToCents(inside.group(1));
          if (v != null) {
            resolucaoMensal = v;
          }
        }
      }

      // Notas de validação do Confronto (ex.: "(O valor no item 9 deve ser igual a R$ 1.096,20...)")
      final checkMatch = RegExp(
        r'valor no item\s*(\d)\s+deve ser igual a\s*r\$\s*([\d.,]+)',
      ).firstMatch(norm);
      if (checkMatch != null) {
        final itemNum = int.tryParse(checkMatch.group(1)!);
        final v = _parseBrlToCents(checkMatch.group(2));
        if (v != null) {
          if (itemNum == 9) saldoConta ??= v;
          final hasOtherMarker =
              _normalizePt(text).contains('confronto de outra conta') ||
              _normalizePt(text).contains('outra conta');
          if (itemNum == 8 && hasOtherMarker) saldoOutraConta ??= v;
        }
        continue;
      }

      // Quadro RESUMO: Saldo disponível no final do mês
      if (norm.contains('saldo dispon')) {
        final v =
            _lastAmountOnLine(line) ??
            (i + 1 < lines.length ? _lastAmountOnLine(lines[i + 1]) : null) ??
            (i + 2 < lines.length ? _lastAmountOnLine(lines[i + 2]) : null);
        if (v != null) saldoFinal = v;
        resumoSection = '';
        continue;
      }

      // Quadro RESUMO: Totais por categoria
      if (norm.startsWith('total ')) {
        final v = _lastAmountOnLine(line);
        if (v != null) {
          if (resumoSection == 'entradas' &&
              diferencaDonativos == null &&
              i > 0 &&
              lines
                  .sublist((i - 4).clamp(0, i), i)
                  .any(
                    (prev) =>
                        prev.toUpperCase().contains('SAÍDA') ||
                        prev.toUpperCase().contains('SAIDA'),
                  )) {
            if (v != saldoFinal) diferencaDonativos = v;
          } else if (resumoSection == 'conta') {
            saldoConta = v;
          } else if (resumoSection == 'outra') {
            saldoOutraConta = v;
          }
        }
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
      remessaViaBetelCents: remessaViaBetel,
      remessaViaBancoCents: remessaViaBanco,
      to62ConfirmationRef: to62Ref,
      maxCashDonationCents: maxCash > 0 ? maxCash : null,
      diferencaDonativosS26Cents: diferencaDonativos,
      saldoFinalCents: saldoFinal,
      saldoContaS26Cents: saldoConta,
      saldoOutraContaS26Cents: saldoOutraConta,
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
    final abbr = RegExp(
      r'\b(jan|fev|mar|abr|mai|jun|jul|ago|set|out|nov|dez)[a-zç.]*[\s/\-de]+(20\d{2})\b',
    ).firstMatch(lower);
    if (abbr != null) {
      const map = {
        'jan': '01',
        'fev': '02',
        'mar': '03',
        'abr': '04',
        'mai': '05',
        'jun': '06',
        'jul': '07',
        'ago': '08',
        'set': '09',
        'out': '10',
        'nov': '11',
        'dez': '12',
      };
      final mm = map[abbr.group(1)!];
      if (mm != null) return '${abbr.group(2)}-$mm';
    }
    final iso = RegExp(r'(20\d{2})-(0[1-9]|1[0-2])').firstMatch(text);
    if (iso != null) return '${iso.group(1)}-${iso.group(2)}';
    final mmYyyy = RegExp(r'(?<!\d/)\b(0[1-9]|1[0-2])/(20\d{2})\b')
        .firstMatch(text);
    if (mmYyyy != null) return '${mmYyyy.group(2)}-${mmYyyy.group(1)}';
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

  /// Tabela oficial MacRoman (0x80..0xFF) para decodificar PDFs gerados por macOS/iOS Safari (Quartz).
  static const String _macRomanHigh =
      '\u00c4\u00c5\u00c7\u00c9\u00d1\u00d6\u00dc\u00e1\u00e0\u00e2\u00e4\u00e3'
      '\u00e5\u00e7\u00e9\u00e8\u00ea\u00eb\u00ed\u00ec\u00ee\u00ef\u00f1\u00f3'
      '\u00f2\u00f4\u00f6\u00f5\u00fa\u00f9\u00fb\u00fc\u2020\u00b0\u00a2\u00a3'
      '\u00a7\u2022\u00b6\u00df\u00ae\u00a9\u2122\u00b4\u00a8\u2260\u00c6\u00d8'
      '\u221e\u00b1\u2264\u2265\u00a5\u00b5\u2202\u2211\u220f\u03c0\u222b\u00aa'
      '\u00ba\u03a9\u00e6\u00f8\u00bf\u00a1\u00ac\u221a\u0192\u2248\u2206\u00ab'
      '\u00bb\u2026\u00a0\u00c0\u00c3\u00d5\u0152\u0153\u2013\u2014\u201c\u201d'
      '\u2018\u2019\u00f7\u25ca\u00ff\u0178\u2044\u20ac\u2039\u203a\ufb01\ufb02'
      '\u2021\u00b7\u201a\u201e\u2030\u00c2\u00ca\u00c1\u00cb\u00c8\u00cd\u00ce'
      '\u00cf\u00cc\u00d3\u00d4\uf8ff\u00d2\u00da\u00db\u00d9\u0131\u02c6\u02dc'
      '\u00af\u02d8\u02d9\u02da\u00b8\u02dd\u02db\u02c7';

  static String _decodeMacRoman(String latin1Str) {
    final buf = StringBuffer();
    for (int i = 0; i < latin1Str.length; i++) {
      final code = latin1Str.codeUnitAt(i);
      if (code >= 0x80 && code <= 0xFF) {
        final ch = _macRomanHigh[code - 0x80];
        if (ch == '\uFB01') {
          buf.write('fi');
        } else if (ch == '\uFB02') {
          buf.write('fl');
        } else {
          buf.write(ch);
        }
      } else {
        buf.writeCharCode(code);
      }
    }
    return buf.toString();
  }

  static List<_ParsedPdfPage> _parsePages(Uint8List pdfBytes) {
    final objs = _parseObjects(pdfBytes);
    if (objs.isEmpty) return const [];
    final fonts = _resolveFonts(objs);
    final decoder = const ZLibDecoder();
    final refRe = RegExp(r'(\d+)\s+0\s+R');
    final mediaBoxRe = RegExp(
      r'/MediaBox\s*\[\s*([-+]?\d*\.?\d+)\s+([-+]?\d*\.?\d+)\s+([-+]?\d*\.?\d+)\s+([-+]?\d*\.?\d+)\s*\]',
    );

    ({double w, double h})? parseBox(String dict) {
      final m = mediaBoxRe.firstMatch(dict);
      if (m == null) return null;
      final x0 = double.tryParse(m.group(1)!) ?? 0;
      final y0 = double.tryParse(m.group(2)!) ?? 0;
      final x1 = double.tryParse(m.group(3)!) ?? 595.28;
      final y1 = double.tryParse(m.group(4)!) ?? 841.89;
      final w = (x1 - x0).abs();
      final h = (y1 - y0).abs();
      if (w < 100 || h < 100) return null;
      return (w: w, h: h);
    }

    final pageEntries = <({int objNum, double w, double h})>[];
    final visited = <int>{};

    void collectPages(int objNum, double inheritedW, double inheritedH) {
      if (!visited.add(objNum)) return;
      final obj = objs[objNum];
      if (obj == null || obj.rawStream != null) return;
      final box = parseBox(obj.dict);
      final w = box?.w ?? inheritedW;
      final h = box?.h ?? inheritedH;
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
            if (child != null) collectPages(child, w, h);
          }
        }
      } else if (isPageNode) {
        pageEntries.add((objNum: objNum, w: w, h: h));
      }
    }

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
    if (rootPagesNum != null) collectPages(rootPagesNum, 595.28, 841.89);

    String decodeStream(_PdfObj? obj) {
      if (obj == null || obj.rawStream == null || obj.rawStream!.length < 4) {
        return '';
      }
      if (obj.dict.contains('/Subtype /Image') ||
          obj.dict.contains('/Subtype/Image')) {
        return '';
      }
      Uint8List bytes = obj.rawStream!;
      if (obj.isFlate) {
        try {
          bytes = Uint8List.fromList(decoder.decodeBytes(bytes));
        } catch (_) {
          return '';
        }
      }
      if (bytes.isEmpty) return '';
      final content = latin1.decode(bytes, allowInvalid: true);
      if (content.contains('beginbfchar') || content.contains('beginbfrange')) {
        return '';
      }
      return content;
    }

    // Resolve o mapa de fontes local de um /Resources de página (evita colisão entre /F1 de páginas distintas).
    Map<String, _PdfFontInfo> fontsForPage(String pageDict) {
      final merged = Map<String, _PdfFontInfo>.from(fonts);
      final resRef = RegExp(r'/Resources\s+(\d+)\s+0\s+R').firstMatch(pageDict);
      final resDict = resRef != null
          ? (objs[int.tryParse(resRef.group(1)!) ?? -1]?.dict ?? '')
          : pageDict;
      final fontBlock = RegExp(
        r'/Font\s*<<([^>]+)>>',
        dotAll: true,
      ).firstMatch(resDict);
      if (fontBlock != null) {
        final pairRe = RegExp(r'/([A-Za-z0-9_+\-]+)\s+(\d+)\s+0\s+R');
        for (final fm in pairRe.allMatches(fontBlock.group(1)!)) {
          final fName = fm.group(1)!;
          final fObjNum = int.tryParse(fm.group(2)!);
          if (fObjNum != null) {
            final info = _readFontInfo(objs, fObjNum, decoder);
            if (info != null) merged[fName] = info;
          }
        }
      }
      return merged;
    }

    if (pageEntries.isNotEmpty) {
      final results = <_ParsedPdfPage>[];
      for (int i = 0; i < pageEntries.length; i++) {
        final pe = pageEntries[i];
        final pObj = objs[pe.objNum];
        if (pObj == null) {
          results.add(
            _ParsedPdfPage(
              pageIndex: i,
              pageWidth: pe.w,
              pageHeight: pe.h,
              spans: const [],
              lines: const [],
              textLines: const [],
            ),
          );
          continue;
        }
        final buf = StringBuffer();
        final arrMatch = RegExp(
          r'/Contents\s*\[([^\]]+)\]',
          dotAll: true,
        ).firstMatch(pObj.dict);
        if (arrMatch != null) {
          for (final cm in refRe.allMatches(arrMatch.group(1)!)) {
            final cNum = int.tryParse(cm.group(1)!);
            if (cNum != null) buf.writeln(decodeStream(objs[cNum]));
          }
        } else {
          final singleMatch = RegExp(r'/Contents\s+(\d+)\s+0\s+R')
              .firstMatch(pObj.dict);
          if (singleMatch != null) {
            final cNum = int.tryParse(singleMatch.group(1)!);
            if (cNum != null) buf.writeln(decodeStream(objs[cNum]));
          }
        }
        final streamContent = buf.toString();
        final parsed = _parsePageStream(
          content: streamContent,
          fonts: fontsForPage(pObj.dict),
          pageWidth: pe.w,
          pageHeight: pe.h,
        );
        results.add(
          _ParsedPdfPage(
            pageIndex: i,
            pageWidth: pe.w,
            pageHeight: pe.h,
            spans: parsed.spans,
            lines: parsed.lines,
            textLines: parsed.textLines,
          ),
        );
      }
      return results;
    }

    // Fallback para PDFs simplificados sem árvore /Pages -> /Kids.
    final fallback = <_ParsedPdfPage>[];
    final sortedKeys = objs.keys.toList()..sort();
    int idx = 0;
    for (final k in sortedKeys) {
      final streamContent = decodeStream(objs[k]);
      if (!streamContent.contains('Tj') && !streamContent.contains('TJ')) {
        continue;
      }
      final parsed = _parsePageStream(
        content: streamContent,
        fonts: fonts,
        pageWidth: 595.28,
        pageHeight: 841.89,
      );
      if (parsed.textLines.isNotEmpty || parsed.lines.isNotEmpty) {
        fallback.add(
          _ParsedPdfPage(
            pageIndex: idx++,
            pageWidth: 595.28,
            pageHeight: 841.89,
            spans: parsed.spans,
            lines: parsed.lines,
            textLines: parsed.textLines,
          ),
        );
      }
    }
    return fallback;
  }

  static _PdfFontInfo? _readFontInfo(
    Map<int, _PdfObj> objs,
    int fontObjNum,
    ZLibDecoder decoder,
  ) {
    final fontObj = objs[fontObjNum];
    if (fontObj == null) return null;
    final isMacRoman = fontObj.dict.contains('/MacRomanEncoding');
    Map<int, String>? cmap;
    final tuMatch = RegExp(r'/ToUnicode\s+(\d+)\s+0\s+R')
        .firstMatch(fontObj.dict);
    if (tuMatch != null) {
      final tuObjNum = int.tryParse(tuMatch.group(1)!);
      final tuObj = tuObjNum != null ? objs[tuObjNum] : null;
      if (tuObj != null && tuObj.rawStream != null) {
        try {
          final inflated = tuObj.isFlate
              ? decoder.decodeBytes(tuObj.rawStream!)
              : tuObj.rawStream!;
          final cmapText = latin1.decode(inflated, allowInvalid: true);
          final parsed = _parseCMap(cmapText);
          if (parsed.isNotEmpty) cmap = parsed;
        } catch (_) {}
      }
    }
    return _PdfFontInfo(toUnicode: cmap, isMacRoman: isMacRoman);
  }

  static Map<String, _PdfFontInfo> _resolveFonts(Map<int, _PdfObj> objs) {
    final fontMap = <String, _PdfFontInfo>{};
    final decoder = const ZLibDecoder();
    final fontRefRe = RegExp(r'/([A-Za-z][A-Za-z0-9_]*\d+)\s+(\d+)\s+0\s+R');

    for (final obj in objs.values) {
      if (obj.rawStream != null) continue;
      if (!obj.dict.contains('/Font')) continue;
      for (final fm in fontRefRe.allMatches(obj.dict)) {
        final fontKey = fm.group(1)!;
        if (fontMap.containsKey(fontKey)) continue;
        final fontObjNum = int.tryParse(fm.group(2)!);
        if (fontObjNum == null) continue;
        final info = _readFontInfo(objs, fontObjNum, decoder);
        if (info != null && (info.toUnicode != null || info.isMacRoman)) {
          fontMap[fontKey] = info;
        }
      }
    }
    return fontMap;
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
    for (int i = 0; i + 1 < clean.length; i += 2) {
      final byte = int.tryParse(clean.substring(i, i + 2), radix: 16);
      if (byte != null && byte >= 32 && byte <= 255) {
        buf.writeCharCode(byte);
      }
    }
    return buf.toString();
  }

  static String _decodeLiteralBytes(String raw, _PdfFontInfo? font) {
    final unescaped = _unescapePdfString(raw);
    if (font != null && font.isMacRoman) {
      return _decodeMacRoman(unescaped);
    }
    return unescaped.replaceAll('\uFB01', 'fi').replaceAll('\uFB02', 'fl');
  }

  /// Scanner caractere-a-caractere de content streams PDF:
  /// - Suporta `[` e `]` literais dentro de `(...)` (bug comum em textos `[Subtraia...] TJ`);
  /// - Suporta escapes octais `\ddd`, `\(`, `\)`, `\\`;
  /// - Rastreia pilha `q`/`Q`/`cm`, matrizes `Tm`/`Td`/`TD`/`T*`/`TL`;
  /// - Extrai spans de texto normalizados `(0..1, topo-esquerdo)` e linhas horizontais
  ///   (`re f`, traço `m l S` e runs de underscores `____`).
  static ({
    List<_PdfTextSpan> spans,
    List<PdfNormalizedLine> lines,
    List<String> textLines,
  })
  _parsePageStream({
    required String content,
    required Map<String, _PdfFontInfo> fonts,
    required double pageWidth,
    required double pageHeight,
  }) {
    final spans = <_PdfTextSpan>[];
    final lines = <PdfNormalizedLine>[];

    _PdfMatrix ctm = _PdfMatrix.identity;
    final ctmStack = <_PdfMatrix>[];
    _PdfMatrix tm = _PdfMatrix.identity;
    _PdfMatrix tlm = _PdfMatrix.identity;
    double leading = 0;
    String activeFont = '';
    double activeFontSize = 8.0;

    // Pilha de operandos para o operador corrente (números, strings, arrays, nomes).
    final ops = <Object>[];
    // Rastreia subcaminho simples para linhas traçadas (`m ... l S`).
    double? pathX;
    double? pathY;
    final pendingPathSegs = <({double x0, double y0, double x1, double y1})>[];

    int i = 0;
    final len = content.length;

    bool isWs(int c) =>
        c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0x0C || c == 0;
    bool isDelim(int c) =>
        c == 0x28 || // (
        c == 0x29 || // )
        c == 0x3C || // <
        c == 0x3E || // >
        c == 0x5B || // [
        c == 0x5D || // ]
        c == 0x2F || // /
        c == 0x25; // %

    String readLiteralString() {
      i++; // skip '('
      final sb = StringBuffer();
      int depth = 1;
      while (i < len && depth > 0) {
        final ch = content.codeUnitAt(i);
        if (ch == 0x5C && i + 1 < len) {
          sb.writeCharCode(ch);
          sb.writeCharCode(content.codeUnitAt(i + 1));
          i += 2;
          continue;
        }
        if (ch == 0x28) {
          depth++;
          sb.writeCharCode(ch);
        } else if (ch == 0x29) {
          depth--;
          if (depth > 0) sb.writeCharCode(ch);
        } else {
          sb.writeCharCode(ch);
        }
        i++;
      }
      return sb.toString();
    }

    String readHexString() {
      i++; // skip '<'
      final sb = StringBuffer();
      while (i < len && content.codeUnitAt(i) != 0x3E) {
        final ch = content.codeUnitAt(i);
        if (!isWs(ch)) sb.writeCharCode(ch);
        i++;
      }
      if (i < len) i++; // skip '>'
      return sb.toString();
    }

    List<Object> readArray() {
      i++; // skip '['
      final arr = <Object>[];
      while (i < len) {
        while (i < len && isWs(content.codeUnitAt(i))) {
          i++;
        }
        if (i >= len) break;
        final ch = content.codeUnitAt(i);
        if (ch == 0x5D) {
          i++;
          break;
        } else if (ch == 0x28) {
          arr.add(('lit', readLiteralString()));
        } else if (ch == 0x3C) {
          arr.add(('hex', readHexString()));
        } else {
          final start = i;
          while (i < len &&
              !isWs(content.codeUnitAt(i)) &&
              !isDelim(content.codeUnitAt(i))) {
            i++;
          }
          if (i == start) {
            i++;
          } else {
            final numVal = double.tryParse(content.substring(start, i));
            if (numVal != null) arr.add(numVal);
          }
        }
      }
      return arr;
    }

    double? numAt(int idx) {
      if (idx < 0 || idx >= ops.length) return null;
      final v = ops[idx];
      return v is double ? v : null;
    }

    void emitSpan(String text, double estAdvancePts) {
      if (text.isEmpty) return;
      final full = tm.mul(ctm);
      final nx = full.e / pageWidth;
      final ny = 1.0 - (full.f / pageHeight);
      if (nx < -0.05 || nx > 1.05 || ny < -0.02 || ny > 1.05) return;

      // Calcula tamanho real aproximado em pontos da página.
      final scaleY = math.sqrt(full.c * full.c + full.d * full.d);
      final realFontSize = (activeFontSize * (scaleY > 0 ? scaleY : 1.0))
          .clamp(4.0, 48.0)
          .toDouble();

      // Detecta linha em branco feita por underscores literais ("________"), como no Safari/Quartz.
      final trimmed = text.trim();
      if (trimmed.length >= 6 && RegExp(r'^_+$').hasMatch(trimmed)) {
        final wPts = estAdvancePts > 0
            ? estAdvancePts
            : trimmed.length * realFontSize * 0.48;
        final wNorm = (wPts / pageWidth).clamp(0.05, 0.45).toDouble();
        lines.add(
          PdfNormalizedLine(
            x0: nx,
            x1: (nx + wNorm).clamp(nx + 0.05, 0.98).toDouble(),
            y: ny,
            source: 'underscore',
          ),
        );
        return;
      }

      if (trimmed.isNotEmpty) {
        spans.add(_PdfTextSpan(nx, ny, text, fontSize: realFontSize));
      }
    }

    void addHorizSegment(
      double x0,
      double y0,
      double x1,
      double y1,
      String src,
    ) {
      final p0 = ctm.apply(x0, y0);
      final p1 = ctm.apply(x1, y1);
      final dy = (p1.y - p0.y).abs();
      final dx = (p1.x - p0.x).abs();
      if (dy <= 1.8 && dx >= 28) {
        final nx0 = math.min(p0.x, p1.x) / pageWidth;
        final nx1 = math.max(p0.x, p1.x) / pageWidth;
        final ny = 1.0 - ((p0.y + p1.y) / 2) / pageHeight;
        final nw = nx1 - nx0;
        if (nw >= 0.05 && nw <= 0.40 && ny >= 0.02 && ny <= 0.95) {
          lines.add(PdfNormalizedLine(x0: nx0, x1: nx1, y: ny, source: src));
        }
      }
    }

    while (i < len) {
      final ch = content.codeUnitAt(i);
      if (isWs(ch)) {
        i++;
        continue;
      }
      if (ch == 0x25) {
        // comentário %...
        while (i < len &&
            content.codeUnitAt(i) != 0x0A &&
            content.codeUnitAt(i) != 0x0D) {
          i++;
        }
        continue;
      }
      if (ch == 0x28) {
        ops.add(('lit', readLiteralString()));
        continue;
      }
      if (ch == 0x3C) {
        if (i + 1 < len && content.codeUnitAt(i + 1) == 0x3C) {
          // dict << ... >> (ignora inline dicts)
          i += 2;
          continue;
        }
        ops.add(('hex', readHexString()));
        continue;
      }
      if (ch == 0x3E) {
        i++;
        continue;
      }
      if (ch == 0x5B) {
        ops.add(readArray());
        continue;
      }
      if (ch == 0x2F) {
        i++;
        final start = i;
        while (i < len &&
            !isWs(content.codeUnitAt(i)) &&
            !isDelim(content.codeUnitAt(i))) {
          i++;
        }
        ops.add(('name', content.substring(start, i)));
        continue;
      }

      // Número ou operador
      final start = i;
      while (i < len &&
          !isWs(content.codeUnitAt(i)) &&
          !isDelim(content.codeUnitAt(i))) {
        i++;
      }
      final tok = content.substring(start, i);
      final asNum = double.tryParse(tok);
      if (asNum != null) {
        ops.add(asNum);
        continue;
      }

      // Executa operador
      switch (tok) {
        case 'q':
          ctmStack.add(ctm);
        case 'Q':
          if (ctmStack.isNotEmpty) ctm = ctmStack.removeLast();
        case 'cm':
          if (ops.length >= 6) {
            final n = ops.length;
            final a = numAt(n - 6),
                b = numAt(n - 5),
                c = numAt(n - 4),
                d = numAt(n - 3),
                e = numAt(n - 2),
                f = numAt(n - 1);
            if (a != null &&
                b != null &&
                c != null &&
                d != null &&
                e != null &&
                f != null) {
              ctm = _PdfMatrix(a, b, c, d, e, f).mul(ctm);
            }
          }
        case 'BT':
          tm = _PdfMatrix.identity;
          tlm = _PdfMatrix.identity;
        case 'Tf':
          if (ops.length >= 2) {
            final fName = ops[ops.length - 2];
            final fSize = numAt(ops.length - 1);
            if (fName is (String, String) && fName.$1 == 'name') {
              activeFont = fName.$2;
            }
            if (fSize != null && fSize.abs() > 0) {
              activeFontSize = fSize.abs();
            }
          }
        case 'TL':
          final tl = numAt(ops.length - 1);
          if (tl != null) leading = tl;
        case 'Tm':
          if (ops.length >= 6) {
            final n = ops.length;
            final a = numAt(n - 6),
                b = numAt(n - 5),
                c = numAt(n - 4),
                d = numAt(n - 3),
                e = numAt(n - 2),
                f = numAt(n - 1);
            if (a != null &&
                b != null &&
                c != null &&
                d != null &&
                e != null &&
                f != null) {
              tm = _PdfMatrix(a, b, c, d, e, f);
              tlm = tm;
            }
          }
        case 'Td':
        case 'TD':
          if (ops.length >= 2) {
            final dx = numAt(ops.length - 2) ?? 0;
            final dy = numAt(ops.length - 1) ?? 0;
            if (tok == 'TD') leading = -dy;
            tlm = _PdfMatrix(1, 0, 0, 1, dx, dy).mul(tlm);
            tm = tlm;
          }
        case 'T*':
          tlm = _PdfMatrix(1, 0, 0, 1, 0, -leading).mul(tlm);
          tm = tlm;
        case 'Tj':
          if (ops.isNotEmpty) {
            final item = ops.last;
            final font = fonts[activeFont];
            String text = '';
            if (item is (String, String)) {
              text = item.$1 == 'hex'
                  ? _decodeHexWithCMap(item.$2, font?.toUnicode)
                  : _decodeLiteralBytes(item.$2, font);
            }
            final full = tm.mul(ctm);
            final scaleX = math.sqrt(full.a * full.a + full.b * full.b);
            final estW =
                text.length * activeFontSize * 0.48 * (scaleX > 0 ? scaleX : 1);
            emitSpan(text, estW);
            tm = _PdfMatrix(
              1,
              0,
              0,
              1,
              text.length * activeFontSize * 0.45,
              0,
            ).mul(tm);
          }
        case 'TJ':
          if (ops.isNotEmpty && ops.last is List) {
            final arr = ops.last as List;
            final font = fonts[activeFont];
            final sb = StringBuffer();
            double glyphUnits = 0;
            for (final el in arr) {
              if (el is (String, String)) {
                final piece = el.$1 == 'hex'
                    ? _decodeHexWithCMap(el.$2, font?.toUnicode)
                    : _decodeLiteralBytes(el.$2, font);
                sb.write(piece);
                glyphUnits += piece.length * 480;
              } else if (el is double) {
                if (el < -180 &&
                    sb.isNotEmpty &&
                    !sb.toString().endsWith(' ')) {
                  sb.write(' ');
                }
                glyphUnits -= el;
              }
            }
            final full = tm.mul(ctm);
            final scaleX = math.sqrt(full.a * full.a + full.b * full.b);
            final estW =
                (glyphUnits / 1000.0) *
                activeFontSize *
                (scaleX > 0 ? scaleX : 1);
            final decoded = sb.toString();
            emitSpan(decoded, estW);
            tm = _PdfMatrix(
              1,
              0,
              0,
              1,
              (glyphUnits / 1000.0) * activeFontSize,
              0,
            ).mul(tm);
          }
        case 're':
          if (ops.length >= 4) {
            final n = ops.length;
            final x = numAt(n - 4),
                y = numAt(n - 3),
                w = numAt(n - 2),
                h = numAt(n - 1);
            if (x != null && y != null && w != null && h != null) {
              final p0 = ctm.apply(x, y);
              final p1 = ctm.apply(x + w, y + h);
              final rx0 = math.min(p0.x, p1.x);
              final rx1 = math.max(p0.x, p1.x);
              final ry0 = math.min(p0.y, p1.y);
              final ry1 = math.max(p0.y, p1.y);
              final rh = ry1 - ry0;
              final rw = rx1 - rx0;
              if (rh > 0 && rh <= 2.6 && rw >= 28) {
                final nx0 = rx0 / pageWidth;
                final nx1 = rx1 / pageWidth;
                final ny = 1.0 - ((ry0 + ry1) / 2) / pageHeight;
                final nw = nx1 - nx0;
                if (nw >= 0.05 && nw <= 0.40 && ny >= 0.02 && ny <= 0.95) {
                  lines.add(
                    PdfNormalizedLine(x0: nx0, x1: nx1, y: ny, source: 'rect'),
                  );
                }
              }
            }
          }
        case 'm':
          if (ops.length >= 2) {
            pathX = numAt(ops.length - 2);
            pathY = numAt(ops.length - 1);
          }
        case 'l':
          if (ops.length >= 2 && pathX != null && pathY != null) {
            final nx = numAt(ops.length - 2);
            final ny = numAt(ops.length - 1);
            if (nx != null && ny != null) {
              pendingPathSegs.add((x0: pathX, y0: pathY, x1: nx, y1: ny));
              pathX = nx;
              pathY = ny;
            }
          }
        case 'S':
        case 's':
        case 'B':
        case 'B*':
        case 'b':
        case 'b*':
          for (final seg in pendingPathSegs) {
            addHorizSegment(seg.x0, seg.y0, seg.x1, seg.y1, 'stroke');
          }
          pendingPathSegs.clear();
          pathX = null;
          pathY = null;
        case 'n':
        case 'f':
        case 'f*':
        case 'F':
          pendingPathSegs.clear();
          pathX = null;
          pathY = null;
      }
      ops.clear();
    }

    // Constrói linhas de texto reconstruídas por coordenada Y normalizada (topo -> base).
    final rows = _groupSpansIntoRows(spans, yTol: 0.005);
    final textLines = <String>[];
    for (final row in rows) {
      final line = _joinRowSpans(row)
          .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
          .trim();
      if (line.isNotEmpty) textLines.add(line);
    }
    return (spans: spans, lines: lines, textLines: textLines);
  }

  static List<List<_PdfTextSpan>> _groupSpansIntoRows(
    List<_PdfTextSpan> spans, {
    double yTol = 0.005,
  }) {
    final grouped = <List<_PdfTextSpan>>[];
    for (final span in spans) {
      List<_PdfTextSpan>? target;
      for (final row in grouped) {
        if ((row.first.y - span.y).abs() <= yTol) {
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
    grouped.sort((a, b) => a.first.y.compareTo(b.first.y));
    for (final row in grouped) {
      row.sort((a, b) => a.x.compareTo(b.x));
    }
    return grouped;
  }

  static String _joinRowSpans(List<_PdfTextSpan> row) {
    final buf = StringBuffer();
    double? prevEndX;
    for (final s in row) {
      if (prevEndX != null &&
          (s.x - prevEndX) > 0.012 &&
          !buf.toString().endsWith(' ') &&
          !s.text.startsWith(' ')) {
        buf.write(' ');
      }
      buf.write(s.text);
      // Estimativa de avanço normalizado para largura de página A4 (595 pt).
      final estNormW = (s.text.length * s.fontSize * 0.44) / 595.28;
      prevEndX = s.x + estNormW;
    }
    return buf.toString();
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
    final buf = StringBuffer();
    int i = 0;
    while (i < s.length) {
      if (s.codeUnitAt(i) == 0x5C && i + 1 < s.length) {
        final next = s[i + 1];
        switch (next) {
          case 'n':
            buf.write('\n');
            i += 2;
          case 'r':
            buf.write(' ');
            i += 2;
          case 't':
            buf.write(' ');
            i += 2;
          case '(':
          case ')':
          case '\\':
            buf.write(next);
            i += 2;
          default:
            // Escape octal \ddd
            if (next.codeUnitAt(0) >= 0x30 && next.codeUnitAt(0) <= 0x37) {
              int oct = 0;
              int count = 0;
              int j = i + 1;
              while (j < s.length && count < 3) {
                final c = s.codeUnitAt(j);
                if (c >= 0x30 && c <= 0x37) {
                  oct = (oct << 3) + (c - 0x30);
                  count++;
                  j++;
                } else {
                  break;
                }
              }
              buf.writeCharCode(oct & 0xFF);
              i = j;
            } else {
              buf.write(next);
              i += 2;
            }
        }
      } else {
        buf.writeCharCode(s.codeUnitAt(i));
        i++;
      }
    }
    return buf.toString();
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
