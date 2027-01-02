import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../hourglass/pdf_text_extractor.dart';
import '../hourglass/statement_reconciliation_engine.dart';
import '../official_docs/official_doc_fonts.dart';
import 'pdf_annotation_service.dart';

/// Lado da página suavizado em relação ao traço vermelho de corte mensal.
enum StatementDimSide {
  /// Marca o **início do mês**: traço vermelho + suaviza lançamentos **acima** da linha.
  above('Início do mês (suavizar acima)'),

  /// Marca o **fim do mês**: traço vermelho + suaviza lançamentos **abaixo** da linha.
  below('Fim do mês (suavizar abaixo)');

  final String label;
  const StatementDimSide(this.label);
}

/// Linha horizontal vermelha posicionada sobre uma página de extrato bancário
/// para delimitar exatamente onde começa ou termina o mês vigente.
class StatementCutoffLine {
  final String id;
  final int pageIndex;

  /// Posição vertical normalizada (`0.0` = topo, `1.0` = rodapé).
  final double yNorm;
  final StatementDimSide dimSide;
  final String label;

  /// Data de referência na linha de corte (`DD/MM/AAAA`), quando identificada ou informada.
  final String? cutoffDateBr;

  /// Saldo exato no ponto de corte (centavos), alimentando o item 1 do mês que fecha
  /// e servindo de partida para o mês seguinte.
  final int? balanceAtCutoffCents;

  /// Origem do saldo no corte: `'tx_above'`, `'tx_below'` ou `'manual'`.
  final String? balanceSource;

  /// Mês complementar vinculado quando o mesmo extrato cobre dois meses (`YYYY-MM`).
  final String? linkedMonthKey;

  /// SHA-256 do PDF original textual preservado (nunca destruído pelo corte visual).
  final String? originalSha256;

  const StatementCutoffLine({
    required this.id,
    required this.pageIndex,
    required this.yNorm,
    required this.dimSide,
    this.label = '',
    this.cutoffDateBr,
    this.balanceAtCutoffCents,
    this.balanceSource,
    this.linkedMonthKey,
    this.originalSha256,
  });

  StatementCutoffLine copyWith({
    String? id,
    int? pageIndex,
    double? yNorm,
    StatementDimSide? dimSide,
    String? label,
    String? cutoffDateBr,
    int? balanceAtCutoffCents,
    String? balanceSource,
    String? linkedMonthKey,
    String? originalSha256,
  }) {
    return StatementCutoffLine(
      id: id ?? this.id,
      pageIndex: pageIndex ?? this.pageIndex,
      yNorm: (yNorm ?? this.yNorm).clamp(0.02, 0.98).toDouble(),
      dimSide: dimSide ?? this.dimSide,
      label: label ?? this.label,
      cutoffDateBr: cutoffDateBr ?? this.cutoffDateBr,
      balanceAtCutoffCents: balanceAtCutoffCents ?? this.balanceAtCutoffCents,
      balanceSource: balanceSource ?? this.balanceSource,
      linkedMonthKey: linkedMonthKey ?? this.linkedMonthKey,
      originalSha256: originalSha256 ?? this.originalSha256,
    );
  }

  /// Constrói a linha complementar no mês adjacente usando o mesmo ponto/data/saldo.
  StatementCutoffLine buildComplementaryForMonth(String adjacentMonthKey) {
    return StatementCutoffLine(
      id: '${id}_comp_$adjacentMonthKey',
      pageIndex: pageIndex,
      yNorm: yNorm,
      dimSide: dimSide == StatementDimSide.below
          ? StatementDimSide.above
          : StatementDimSide.below,
      label: dimSide == StatementDimSide.below
          ? 'Início $adjacentMonthKey'
          : 'Fim $adjacentMonthKey',
      cutoffDateBr: cutoffDateBr,
      balanceAtCutoffCents: balanceAtCutoffCents,
      balanceSource: balanceSource,
      linkedMonthKey: adjacentMonthKey,
      originalSha256: originalSha256,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'pageIndex': pageIndex,
    'yNorm': yNorm,
    'dimSide': dimSide.name,
    'label': label,
    if (cutoffDateBr != null && cutoffDateBr!.isNotEmpty)
      'cutoffDateBr': cutoffDateBr,
    if (balanceAtCutoffCents != null)
      'balanceAtCutoffCents': balanceAtCutoffCents,
    if (balanceSource != null && balanceSource!.isNotEmpty)
      'balanceSource': balanceSource,
    if (linkedMonthKey != null && linkedMonthKey!.isNotEmpty)
      'linkedMonthKey': linkedMonthKey,
    if (originalSha256 != null && originalSha256!.isNotEmpty)
      'originalSha256': originalSha256,
  };

  static StatementCutoffLine? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim() ?? '';
    if (id.isEmpty) return null;
    final pageIndex = (raw['pageIndex'] as num?)?.toInt() ?? 0;
    final yNorm = ((raw['yNorm'] as num?)?.toDouble() ?? 0.5)
        .clamp(0.02, 0.98)
        .toDouble();
    final sideStr = raw['dimSide']?.toString().trim() ?? 'below';
    final side = sideStr == StatementDimSide.above.name
        ? StatementDimSide.above
        : StatementDimSide.below;
    return StatementCutoffLine(
      id: id,
      pageIndex: pageIndex < 0 ? 0 : pageIndex,
      yNorm: yNorm,
      dimSide: side,
      label: raw['label']?.toString() ?? '',
      cutoffDateBr: raw['cutoffDateBr']?.toString(),
      balanceAtCutoffCents: (raw['balanceAtCutoffCents'] as num?)?.toInt(),
      balanceSource: raw['balanceSource']?.toString(),
      linkedMonthKey: raw['linkedMonthKey']?.toString(),
      originalSha256: raw['originalSha256']?.toString(),
    );
  }

  static List<StatementCutoffLine> listFromMeta(Map<String, dynamic>? meta) {
    final rawList = meta?['statementCutoffs'];
    if (rawList is! List) return const [];
    return [
      for (final item in rawList)
        if (fromJson(item) != null) fromJson(item)!,
    ];
  }
}

/// Faixa vertical normalizada (`0..1`) a suavizar em uma página específica.
class DimBand {
  final double topNorm;
  final double bottomNorm;
  const DimBand({required this.topNorm, required this.bottomNorm});
}

/// Serviço puro Dart/Flutter (Web/iOS/Android/Desktop safe) para demarcar com
/// traço vermelho o início/fim de um mês em extratos bancários e suavizar os
/// lançamentos fora do mês vigente **sem ocultar ou apagar qualquer informação**.
class StatementCutoffService {
  StatementCutoffService._();

  static const double defaultDimOpacity = 0.62;
  static const double minDimOpacity = 0.35;
  static const double maxDimOpacity = 0.78;
  static const int lineColorArgb = 0xFFDC2626; // Vermelho nítido

  /// Calcula quais faixas verticais de [pageIndex] devem ser suavizadas com base
  /// nas linhas definidas em todas as páginas.
  static List<DimBand> computeDimBandsForPage({
    required int pageIndex,
    required List<StatementCutoffLine> allLines,
    required bool dimOutsidePages,
  }) {
    if (allLines.isEmpty) return const [];
    final bands = <DimBand>[];

    final aboveLines = allLines
        .where((l) => l.dimSide == StatementDimSide.above)
        .toList();
    final belowLines = allLines
        .where((l) => l.dimSide == StatementDimSide.below)
        .toList();

    // Página anterior à primeira linha de início do mês -> suaviza página inteira.
    if (dimOutsidePages && aboveLines.isNotEmpty) {
      final minStartPage = aboveLines
          .map((l) => l.pageIndex)
          .reduce((a, b) => a < b ? a : b);
      if (pageIndex < minStartPage) {
        bands.add(const DimBand(topNorm: 0.0, bottomNorm: 1.0));
        return bands;
      }
    }

    // Página posterior à última linha de fim do mês -> suaviza página inteira.
    if (dimOutsidePages && belowLines.isNotEmpty) {
      final maxEndPage = belowLines
          .map((l) => l.pageIndex)
          .reduce((a, b) => a > b ? a : b);
      if (pageIndex > maxEndPage) {
        bands.add(const DimBand(topNorm: 0.0, bottomNorm: 1.0));
        return bands;
      }
    }

    for (final line in allLines) {
      if (line.pageIndex != pageIndex) continue;
      final y = line.yNorm.clamp(0.02, 0.98).toDouble();
      if (line.dimSide == StatementDimSide.above) {
        bands.add(DimBand(topNorm: 0.0, bottomNorm: y));
      } else {
        bands.add(DimBand(topNorm: y, bottomNorm: 1.0));
      }
    }

    return _mergeBands(bands);
  }

  /// Une faixas sobrepostas para evitar dupla aplicação de opacidade (preservando
  /// 100% da legibilidade dos lançamentos fora do mês).
  static List<DimBand> _mergeBands(List<DimBand> raw) {
    if (raw.length <= 1) return raw;
    final sorted = List<DimBand>.from(raw)
      ..sort((a, b) => a.topNorm.compareTo(b.topNorm));
    final merged = <DimBand>[sorted.first];
    for (var i = 1; i < sorted.length; i++) {
      final curr = sorted[i];
      final last = merged.last;
      if (curr.topNorm <= last.bottomNorm + 0.002) {
        merged[merged.length - 1] = DimBand(
          topNorm: last.topNorm,
          bottomNorm: curr.bottomNorm > last.bottomNorm
              ? curr.bottomNorm
              : last.bottomNorm,
        );
      } else {
        merged.add(curr);
      }
    }
    return merged;
  }

  /// Detecta menções típicas do fechamento de mês (PIX para Associação Torre de
  /// Vigia / ATV / Betel) no texto do extrato para orientar o operador.
  static List<int> detectTorreDeVigiaPages({
    required Uint8List pdfBytes,
    String? preExtractedText,
  }) {
    final text =
        (preExtractedText != null && preExtractedText.trim().isNotEmpty)
        ? preExtractedText
        : PdfTextExtractor.extractPagesText(pdfBytes).join('\f');
    return detectTorreDeVigiaPagesFromText(text);
  }

  /// Sugere linhas de corte com data e saldo diretamente a partir das transações
  /// parseadas do extrato (quando abrange dois ou mais meses).
  static List<StatementCutoffLine> suggestCutoffsForMonth({
    required ParsedStatement statement,
    required String targetMonthKey,
  }) {
    if (statement.transactions.isEmpty) return const [];
    final sorted = List<StatementTransaction>.from(statement.transactions)
      ..sort((a, b) => a.date.compareTo(b.date));
    final suggestions = <StatementCutoffLine>[];
    final prevMonthTxs = sorted
        .where((t) => t.monthKey.compareTo(targetMonthKey) < 0)
        .toList();
    final targetTxs = sorted
        .where((t) => t.monthKey == targetMonthKey)
        .toList();
    final nextMonthTxs = sorted
        .where((t) => t.monthKey.compareTo(targetMonthKey) > 0)
        .toList();

    if (prevMonthTxs.isNotEmpty && targetTxs.isNotEmpty) {
      final firstTarget = targetTxs.first;
      final lastPrev = prevMonthTxs.last;
      suggestions.add(
        StatementCutoffLine(
          id: 'sug_start_$targetMonthKey',
          pageIndex: firstTarget.pageIndex,
          yNorm: 0.35,
          dimSide: StatementDimSide.above,
          label: 'Início $targetMonthKey',
          cutoffDateBr: lastPrev.dateBr,
          balanceAtCutoffCents: lastPrev.runningBalanceCents,
          balanceSource: lastPrev.runningBalanceCents != null
              ? 'tx_above'
              : null,
          linkedMonthKey: lastPrev.monthKey,
          originalSha256: statement.sha256,
        ),
      );
    }

    if (targetTxs.isNotEmpty && nextMonthTxs.isNotEmpty) {
      final lastTarget = targetTxs.last;
      final firstNext = nextMonthTxs.first;
      suggestions.add(
        StatementCutoffLine(
          id: 'sug_end_$targetMonthKey',
          pageIndex: lastTarget.pageIndex,
          yNorm: 0.65,
          dimSide: StatementDimSide.below,
          label: 'Fim $targetMonthKey',
          cutoffDateBr: lastTarget.dateBr,
          balanceAtCutoffCents: lastTarget.runningBalanceCents,
          balanceSource: lastTarget.runningBalanceCents != null
              ? 'tx_above'
              : null,
          linkedMonthKey: firstNext.monthKey,
          originalSha256: statement.sha256,
        ),
      );
    }

    return suggestions;
  }

  /// Versão pura para testes unitários: retorna índices de página (0-based) ou
  /// `[-1]` caso o texto não contenha delimitadores de página, se houver menção.
  static List<int> detectTorreDeVigiaPagesFromText(String rawText) {
    final pattern = RegExp(
      r'(torre\s+de\s+vigia|associacao\s+torre|associa[cç][aã]o\s+torre|biblias\s+e\s+tratados|b[ií]blias\s+e\s+tratados|atv\b|betel)',
      caseSensitive: false,
    );
    if (!pattern.hasMatch(rawText)) return const [];
    final pages = rawText.split(RegExp(r'\f'));
    if (pages.length <= 1) return const [0];
    final hits = <int>[];
    for (var i = 0; i < pages.length; i++) {
      if (pattern.hasMatch(pages[i])) {
        hits.add(i);
      }
    }
    return hits;
  }

  /// Gera novo PDF com as faixas suavizadas (véu branco translúcido mantendo todo
  /// o texto legível) e traços horizontais vermelhos nítidos com etiqueta opcional.
  static Future<Uint8List> applyStatementCutoffsToPdf({
    required List<RasterizedPdfPage> pages,
    required List<StatementCutoffLine> lines,
    double dimOpacity = defaultDimOpacity,
    bool dimOutsidePages = true,
  }) async {
    final clampedOpacity = dimOpacity
        .clamp(minDimOpacity, maxDimOpacity)
        .toDouble();
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final doc = pw.Document(
      theme: pw.ThemeData.withFont(base: sans.base, bold: sans.bold),
    );
    final red = PdfColor.fromInt(lineColorArgb);
    final washColor = PdfColor(1.0, 1.0, 1.0, clampedOpacity);

    for (final page in pages) {
      final pageW = PdfPageFormat.a4.width;
      final pageH = pageW / page.aspectRatio;
      final format = PdfPageFormat(pageW, pageH, marginAll: 0);
      final bgImage = pw.MemoryImage(page.pngBytes);

      final dimBands = computeDimBandsForPage(
        pageIndex: page.pageIndex,
        allLines: lines,
        dimOutsidePages: dimOutsidePages,
      );
      final pageLines = lines
          .where((l) => l.pageIndex == page.pageIndex)
          .toList();

      doc.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.SizedBox(
            width: pageW,
            height: pageH,
            child: pw.Stack(
              children: [
                // Página base intacta — nenhuma informação é removida!
                pw.Positioned.fill(
                  child: pw.Image(bgImage, fit: pw.BoxFit.fill),
                ),
                // Suavização translúcida nas faixas fora do mês vigente
                for (final band in dimBands)
                  pw.Positioned(
                    left: 0,
                    top: band.topNorm * pageH,
                    child: pw.Container(
                      width: pageW,
                      height: (band.bottomNorm - band.topNorm) * pageH,
                      color: washColor,
                    ),
                  ),
                // Traço vermelho horizontal + etiqueta discreta
                for (final line in pageLines) ...[
                  pw.Positioned(
                    left: 14,
                    top: (line.yNorm * pageH) - 1.0,
                    child: pw.Container(
                      width: pageW - 28,
                      height: 2.0,
                      color: red,
                    ),
                  ),
                  if (line.label.trim().isNotEmpty)
                    pw.Positioned(
                      right: 16,
                      top: line.dimSide == StatementDimSide.above
                          ? (line.yNorm * pageH) + 2.5
                          : (line.yNorm * pageH) - 13.0,
                      child: pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1.5,
                        ),
                        decoration: pw.BoxDecoration(
                          color: red,
                          borderRadius: pw.BorderRadius.circular(2.5),
                        ),
                        child: pw.Text(
                          line.label.trim().toUpperCase(),
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 6.5,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return doc.save();
  }
}
