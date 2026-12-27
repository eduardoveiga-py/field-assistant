import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import '../knowledge/pdf_text_extractor.dart';
import 'finance_models.dart';

/// Linha normalizada extraída de um extrato bancário ou carteira digital (Mercado Pago, OFX, CSV, XLSX, PDF).
class StatementImportRow {
  final String tempId;
  final String dateIso;
  final int amountCents; // magnitude positiva
  final FinanceTransactionType type;
  final String description;
  final String rawDescription;
  final String counterparty;
  final String suggestedCategory;
  final String
  paymentMethod; // 'pix' | 'card' | 'boleto' | 'yield' | 'transfer' | 'qr' | ''
  final String? externalId;
  final int? partialBalanceCents;
  final bool isDuplicate;
  final bool isInternalTransferOrYield;
  final bool selected;
  final String notes;
  final List<String> tags;

  const StatementImportRow({
    required this.tempId,
    required this.dateIso,
    required this.amountCents,
    required this.type,
    required this.description,
    required this.rawDescription,
    required this.counterparty,
    required this.suggestedCategory,
    required this.paymentMethod,
    this.externalId,
    this.partialBalanceCents,
    this.isDuplicate = false,
    this.isInternalTransferOrYield = false,
    this.selected = true,
    this.notes = '',
    this.tags = const [],
  });

  StatementImportRow copyWith({
    String? suggestedCategory,
    FinanceTransactionType? type,
    String? description,
    String? counterparty,
    bool? selected,
    bool? isDuplicate,
  }) => StatementImportRow(
    tempId: tempId,
    dateIso: dateIso,
    amountCents: amountCents,
    type: type ?? this.type,
    description: description ?? this.description,
    rawDescription: rawDescription,
    counterparty: counterparty ?? this.counterparty,
    suggestedCategory: suggestedCategory ?? this.suggestedCategory,
    paymentMethod: paymentMethod,
    externalId: externalId,
    partialBalanceCents: partialBalanceCents,
    isDuplicate: isDuplicate ?? this.isDuplicate,
    isInternalTransferOrYield: isInternalTransferOrYield,
    selected: selected ?? this.selected,
    notes: notes,
    tags: tags,
  );
}

class RecurringPatternSuggestion {
  final String description;
  final String category;
  final int avgAmountCents;
  final int occurrences;
  final FinanceTransactionType type;

  const RecurringPatternSuggestion({
    required this.description,
    required this.category,
    required this.avgAmountCents,
    required this.occurrences,
    required this.type,
  });
}

class StatementImportSummary {
  final String detectedFormat;
  final String sourceLabel;
  final List<StatementImportRow> rows;
  final List<String> warnings;
  final String? detectedStartDateIso;
  final String? detectedEndDateIso;
  final int? detectedEndingBalanceCents;
  final int totalInflowCents;
  final int totalOutflowCents;
  final int duplicateCount;
  final List<RecurringPatternSuggestion> recurringSuggestions;

  const StatementImportSummary({
    required this.detectedFormat,
    required this.sourceLabel,
    required this.rows,
    this.warnings = const [],
    this.detectedStartDateIso,
    this.detectedEndDateIso,
    this.detectedEndingBalanceCents,
    this.totalInflowCents = 0,
    this.totalOutflowCents = 0,
    this.duplicateCount = 0,
    this.recurringSuggestions = const [],
  });

  int get selectedCount => rows.where((r) => r.selected).length;
}

/// Motor offline-first (Web + Mobile + Desktop, zero `dart:io`) para importação
/// inteligente de extratos do **Mercado Pago** (CSV, XLSX, PDF texto e texto colado)
/// e bancos brasileiros (OFX/QFX, CSV/TSV).
class FinanceStatementImporter {
  FinanceStatementImporter._();

  static StatementImportSummary parseBytes({
    required Uint8List bytes,
    required String fileName,
    FinanceLedger? existingLedger,
  }) {
    if (bytes.isEmpty) {
      return const StatementImportSummary(
        detectedFormat: 'empty',
        sourceLabel: 'Arquivo vazio',
        rows: [],
        warnings: ['O arquivo selecionado está vazio.'],
      );
    }

    final lowerName = fileName.toLowerCase();

    // 1. XLSX (ZIP magic PK 0x50 0x4B)
    if (_looksLikeZip(bytes) || lowerName.endsWith('.xlsx')) {
      return _parseXlsxBytes(
        bytes: bytes,
        fileName: fileName,
        existingLedger: existingLedger,
      );
    }

    // 2. PDF (%PDF-)
    if (_looksLikePdf(bytes) || lowerName.endsWith('.pdf')) {
      return _parsePdfBytes(
        bytes: bytes,
        fileName: fileName,
        existingLedger: existingLedger,
      );
    }

    // 3. OFX / CSV / TXT
    final text = _decodeTextRobust(bytes);
    return parseText(
      rawText: text,
      fileName: fileName,
      existingLedger: existingLedger,
    );
  }

  static StatementImportSummary parseText({
    required String rawText,
    String fileName = 'extrato.txt',
    FinanceLedger? existingLedger,
  }) {
    final clean = rawText.replaceFirst('\uFEFF', '').trim();
    if (clean.isEmpty) {
      return const StatementImportSummary(
        detectedFormat: 'empty',
        sourceLabel: 'Texto vazio',
        rows: [],
        warnings: ['Nenhum conteúdo de extrato foi fornecido.'],
      );
    }

    // OFX / QFX
    if (clean.contains('<OFX') ||
        clean.contains('OFXHEADER:') ||
        clean.contains('<STMTTRN>')) {
      return _parseOfxText(rawText: clean, existingLedger: existingLedger);
    }

    // Tabela delimitada (CSV/TSV Mercado Pago ou bancário)
    final delimiter = _detectDelimiter(clean);
    if (delimiter != null) {
      final rows = _parseDelimitedCsv(clean, delimiter);
      if (rows.length >= 2) {
        final mapped = _mapTabularRows(
          rows: rows,
          sourceFileName: fileName,
          formatTag:
              clean.toUpperCase().contains('RELEASE_DATE') ||
                  clean.toLowerCase().contains('mercado pago') ||
                  fileName.toLowerCase().contains('mercado')
              ? 'mercado_pago_csv'
              : 'csv_generic',
          existingLedger: existingLedger,
        );
        if (mapped.rows.isNotEmpty || mapped.warnings.isNotEmpty) {
          return mapped;
        }
      }
    }

    // Texto livre (ex.: copiado de extrato PDF/App Mercado Pago)
    return _parseFreeformMercadoPagoText(
      rawText: clean,
      formatId: 'pasted_text',
      sourceLabel: 'Texto de Extrato (Mercado Pago / Banco)',
      existingLedger: existingLedger,
    );
  }

  // ===========================================================================
  // PARSER XLSX (Planilha Excel Mercado Pago via archive + xml em memória)
  // ===========================================================================

  static StatementImportSummary _parseXlsxBytes({
    required Uint8List bytes,
    required String fileName,
    FinanceLedger? existingLedger,
  }) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final sharedStrings = <String>[];
      final ssFile = archive.files
          .where((f) => f.name.toLowerCase() == 'xl/sharedstrings.xml')
          .firstOrNull;
      if (ssFile != null && ssFile.isFile) {
        final ssXml = XmlDocument.parse(
          utf8.decode(ssFile.content, allowMalformed: true),
        );
        for (final si in ssXml.findAllElements('si')) {
          final buf = StringBuffer();
          for (final t in si.findAllElements('t')) {
            buf.write(t.innerText);
          }
          sharedStrings.add(buf.toString());
        }
      }

      final sheetFiles =
          archive.files
              .where(
                (f) => !f.isFile
                    ? false
                    : RegExp(
                        r'^xl/worksheets/sheet\d+\.xml$',
                        caseSensitive: false,
                      ).hasMatch(f.name),
              )
              .toList()
            ..sort((a, b) => a.name.compareTo(b.name));

      if (sheetFiles.isEmpty) {
        return const StatementImportSummary(
          detectedFormat: 'mercado_pago_xlsx',
          sourceLabel: 'Planilha XLSX inválida',
          rows: [],
          warnings: [
            'Não foi encontrada nenhuma planilha dentro do arquivo XLSX.',
          ],
        );
      }

      List<List<String>> bestTable = const [];
      for (final sf in sheetFiles) {
        if (!sf.isFile) continue;
        final sheetXml = XmlDocument.parse(
          utf8.decode(sf.content, allowMalformed: true),
        );
        final table = <List<String>>[];
        for (final rowEl in sheetXml.findAllElements('row')) {
          final rowMap = <int, String>{};
          var maxCol = -1;
          for (final cEl in rowEl.findElements('c')) {
            final ref = cEl.getAttribute('r') ?? '';
            final colIdx = _excelColIndexFromRef(ref);
            final effectiveIdx = colIdx >= 0 ? colIdx : (maxCol + 1);
            if (effectiveIdx > maxCol) maxCol = effectiveIdx;

            final cellType = cEl.getAttribute('t') ?? '';
            var val = '';
            if (cellType == 'inlineStr') {
              val = cEl.findAllElements('t').map((e) => e.innerText).join();
            } else {
              final vText = cEl.findElements('v').firstOrNull?.innerText ?? '';
              if (cellType == 's') {
                final idx = int.tryParse(vText);
                if (idx != null && idx >= 0 && idx < sharedStrings.length) {
                  val = sharedStrings[idx];
                }
              } else {
                val = vText;
              }
            }
            rowMap[effectiveIdx] = val.trim();
          }
          if (maxCol >= 0) {
            final rowList = List.generate(maxCol + 1, (i) => rowMap[i] ?? '');
            if (rowList.any((cell) => cell.isNotEmpty)) {
              table.add(rowList);
            }
          }
        }
        if (table.length > bestTable.length) {
          bestTable = table;
        }
      }

      if (bestTable.isEmpty) {
        return const StatementImportSummary(
          detectedFormat: 'mercado_pago_xlsx',
          sourceLabel: 'Planilha XLSX vazia',
          rows: [],
          warnings: ['A planilha XLSX não possui linhas legíveis.'],
        );
      }

      return _mapTabularRows(
        rows: bestTable,
        sourceFileName: fileName,
        formatTag: 'mercado_pago_xlsx',
        existingLedger: existingLedger,
      );
    } catch (e) {
      return StatementImportSummary(
        detectedFormat: 'mercado_pago_xlsx',
        sourceLabel: 'Erro ao ler XLSX',
        rows: const [],
        warnings: [
          'Não foi possível ler o arquivo XLSX ($e). Exporte em CSV ou OFX para máxima compatibilidade.',
        ],
      );
    }
  }

  static int _excelColIndexFromRef(String ref) {
    final letters = RegExp(r'^([A-Za-z]+)').firstMatch(ref)?.group(1);
    if (letters == null || letters.isEmpty) return -1;
    var index = 0;
    for (final code in letters.toUpperCase().codeUnits) {
      index = index * 26 + (code - 64);
    }
    return index - 1;
  }

  // ===========================================================================
  // PARSER PDF (Extrato PDF Mercado Pago via camada textual)
  // ===========================================================================

  static StatementImportSummary _parsePdfBytes({
    required Uint8List bytes,
    required String fileName,
    FinanceLedger? existingLedger,
  }) {
    final extracted = PdfTextExtractor.extractText(bytes);
    if (extracted.trim().isEmpty) {
      return const StatementImportSummary(
        detectedFormat: 'mercado_pago_pdf',
        sourceLabel: 'Extrato PDF sem camada textual',
        rows: [],
        warnings: [
          'Este PDF parece ser composto apenas por imagens ou fontes codificadas sem texto selecionável. No app/site do Mercado Pago, toque em "Gerar extrato da conta > Planilha (CSV / XLSX)" ou copie e cole as linhas no campo de texto abaixo.',
        ],
      );
    }
    return _parseFreeformMercadoPagoText(
      rawText: extracted,
      formatId: 'mercado_pago_pdf',
      sourceLabel: 'Extrato PDF · ${fileName.split('/').last}',
      existingLedger: existingLedger,
    );
  }

  // ===========================================================================
  // PARSER OFX / QFX (Tolerante a SGML 1.x sem fechamento e XML 2.x)
  // ===========================================================================

  static StatementImportSummary _parseOfxText({
    required String rawText,
    FinanceLedger? existingLedger,
  }) {
    final warnings = <String>[];
    final rows = <StatementImportRow>[];

    final bankId = _extractOfxTag(rawText, 'BANKID');
    final acctId = _extractOfxTag(rawText, 'ACCTID');
    final balAmt = _extractOfxTag(rawText, 'BALAMT');
    final endingBalCents = balAmt.isNotEmpty
        ? _parseSignedAmountCents(balAmt)
        : null;

    final txBlocks = RegExp(
      r'<STMTTRN>([\s\S]*?)(?:</STMTTRN>|(?=<STMTTRN>|</BANKTRANLIST>))',
      caseSensitive: false,
    ).allMatches(rawText);

    for (final m in txBlocks) {
      final block = m.group(1) ?? '';
      final trnType = _extractOfxTag(block, 'TRNTYPE').toUpperCase();
      final dtPosted = _extractOfxTag(block, 'DTPOSTED');
      final trnAmt = _extractOfxTag(block, 'TRNAMT');
      final fitId = _extractOfxTag(block, 'FITID');
      final name = _extractOfxTag(block, 'NAME');
      final memo = _extractOfxTag(block, 'MEMO');

      final dateIso = _parseDateIso(dtPosted);
      final signedCents = _parseSignedAmountCents(trnAmt);
      if (dateIso == null || signedCents == null || signedCents == 0) continue;

      final combinedDesc = [
        if (name.isNotEmpty) name,
        if (memo.isNotEmpty && memo != name) memo,
      ].join(' - ');

      final isExpense =
          signedCents < 0 || trnType == 'DEBIT' || trnType == 'PAYMENT';
      final type = _inferTxType(
        combinedDesc,
        isExpense: isExpense,
        explicitType: trnType,
      );

      final enriched = _enrichRow(
        dateIso: dateIso,
        amountCents: signedCents.abs(),
        type: type,
        rawDesc: combinedDesc.isEmpty ? 'Movimentação OFX' : combinedDesc,
        externalId: fitId.isEmpty ? null : fitId,
        partialBalanceCents: null,
        importSource: 'ofx',
        existingLedger: existingLedger,
      );
      rows.add(enriched);
    }

    final src = [
      'Extrato OFX',
      if (bankId.isNotEmpty) 'Banco $bankId',
      if (acctId.isNotEmpty) 'Conta $acctId',
    ].join(' · ');

    return _finalizeSummary(
      formatId: 'ofx',
      sourceLabel: src,
      rows: rows,
      warnings: warnings,
      explicitEndingBalanceCents: endingBalCents,
    );
  }

  static String _extractOfxTag(String block, String tagName) {
    final re = RegExp('<$tagName>\\s*([^<\\r\\n]+)', caseSensitive: false);
    return re.firstMatch(block)?.group(1)?.trim() ?? '';
  }

  // ===========================================================================
  // MAPPER TABULAR (Mercado Pago CSV/XLSX PT & EN + Nubank/Inter/Genérico)
  // ===========================================================================

  static StatementImportSummary _mapTabularRows({
    required List<List<String>> rows,
    required String sourceFileName,
    required String formatTag,
    FinanceLedger? existingLedger,
  }) {
    final warnings = <String>[];
    var headerRowIdx = 0;
    var bestScore = -1;

    // Mercado Pago frequentemente coloca 2 a 6 linhas de resumo/cabeçalho da conta antes dos nomes das colunas.
    for (var i = 0; i < rows.length && i < 15; i++) {
      final joined = rows[i].map(_fold).join(' | ');
      var score = 0;
      if (joined.contains('release_date') ||
          joined.contains('data') ||
          joined.contains('date')) {
        score += 3;
      }
      if (joined.contains('amount') ||
          joined.contains('valor') ||
          joined.contains('net_amount')) {
        score += 3;
      }
      if (joined.contains('transaction_type') ||
          joined.contains('descricao') ||
          joined.contains('description') ||
          joined.contains('historico') ||
          joined.contains('tipo de operacao')) {
        score += 2;
      }
      if (joined.contains('reference_id') ||
          joined.contains('partial_balance') ||
          joined.contains('saldo')) {
        score += 2;
      }
      if (score > bestScore) {
        bestScore = score;
        headerRowIdx = i;
      }
    }

    final header = rows[headerRowIdx].map((h) => _fold(h.trim())).toList();
    int findCol(List<String> exactOrContains) {
      for (final target in exactOrContains) {
        final exact = header.indexWhere((h) => h == target);
        if (exact >= 0) return exact;
      }
      for (final target in exactOrContains) {
        final partial = header.indexWhere((h) => h.contains(target));
        if (partial >= 0) return partial;
      }
      return -1;
    }

    final dateCol = findCol([
      'release_date',
      'data de liberacao',
      'data lancamento',
      'data da operacao',
      'data',
      'date',
    ]);
    final amountCol = findCol([
      'transaction_net_amount',
      'valor liquido',
      'transaction_amount',
      'valor da operacao',
      'valor',
      'amount',
    ]);
    final grossAmountCol = findCol(['transaction_amount', 'valor bruto']);
    final typeCol = findCol([
      'transaction_type',
      'tipo de operacao',
      'tipo',
      'operacao',
      'type',
    ]);
    final descCol = findCol([
      'description',
      'descricao',
      'historico',
      'detalhe',
      'detail',
      'titulo',
      'memo',
    ]);
    final cpCol = findCol([
      'destino',
      'origem',
      'contraparte',
      'pagador',
      'recebedor',
      'counterparty',
      'nome',
    ]);
    final refCol = findCol([
      'reference_id',
      'numero da operacao',
      'id da operacao',
      'source_id',
      'external_reference',
      'identificador',
      'codigo de referencia',
      'fitid',
    ]);
    final balCol = findCol([
      'partial_balance',
      'saldo parcial',
      'saldo',
      'balance',
    ]);
    final methodCol = findCol(['payment_method', 'meio de pagamento', 'canal']);

    if (dateCol < 0 || amountCol < 0) {
      warnings.add(
        'Não identificamos automaticamente as colunas de Data e Valor no cabeçalho. Tentando extração heurística linha a linha.',
      );
      final rebuilt = rows.map((r) => r.join(' ')).join('\n');
      return _parseFreeformMercadoPagoText(
        rawText: rebuilt,
        formatId: formatTag,
        sourceLabel: 'Extrato $sourceFileName',
        existingLedger: existingLedger,
      );
    }

    final parsedRows = <StatementImportRow>[];
    var isMercadoPago =
        formatTag.contains('mercado_pago') ||
        header.any(
          (h) =>
              h.contains('release_date') ||
              h.contains('partial_balance') ||
              h.contains('transaction_net_amount') ||
              h.contains('numero da operacao') ||
              h.contains('mercado pago'),
        );

    String getCell(List<String> row, int idx) =>
        (idx >= 0 && idx < row.length) ? row[idx].trim() : '';

    for (var i = headerRowIdx + 1; i < rows.length; i++) {
      final row = rows[i];
      if (row.every((c) => c.trim().isEmpty)) continue;

      final rawDate = getCell(row, dateCol);
      final dateIso = _parseDateIso(rawDate);
      if (dateIso == null) continue;

      var signedCents = _parseSignedAmountCents(getCell(row, amountCol));
      if ((signedCents == null || signedCents == 0) && grossAmountCol >= 0) {
        signedCents = _parseSignedAmountCents(getCell(row, grossAmountCol));
      }
      if (signedCents == null || signedCents == 0) continue;

      final opType = getCell(row, typeCol);
      final desc = getCell(row, descCol);
      final cpCell = getCell(row, cpCol);
      final methodCell = getCell(row, methodCol);
      final refId = getCell(row, refCol);
      final balCents = _parseSignedAmountCents(getCell(row, balCol));

      final combinedRaw = [
        if (opType.isNotEmpty) opType,
        if (desc.isNotEmpty && _fold(desc) != _fold(opType)) desc,
        if (cpCell.isNotEmpty && !_fold(desc).contains(_fold(cpCell))) cpCell,
      ].join(' · ');

      if (_fold(combinedRaw).contains('mercado pago') ||
          refCol >= 0 && getCell(row, refCol).length >= 9) {
        isMercadoPago = true;
      }

      final txType = _inferTxType(
        combinedRaw,
        isExpense: signedCents < 0,
        explicitType: opType,
      );

      parsedRows.add(
        _enrichRow(
          dateIso: dateIso,
          amountCents: signedCents.abs(),
          type: txType,
          rawDesc: combinedRaw.isEmpty ? 'Movimentação Bancária' : combinedRaw,
          explicitCounterparty: cpCell,
          explicitPaymentMethod: methodCell,
          externalId: refId.isEmpty ? null : refId,
          partialBalanceCents: balCents,
          importSource: isMercadoPago ? 'mercado_pago_csv' : formatTag,
          isMercadoPagoTag: isMercadoPago,
          existingLedger: existingLedger,
        ),
      );
    }

    final finalFmt = isMercadoPago
        ? (formatTag.endsWith('xlsx')
              ? 'mercado_pago_xlsx'
              : 'mercado_pago_csv')
        : formatTag;
    final srcLabel = isMercadoPago
        ? 'Mercado Pago · ${sourceFileName.split('/').last}'
        : 'Extrato Bancário · ${sourceFileName.split('/').last}';

    return _finalizeSummary(
      formatId: finalFmt,
      sourceLabel: srcLabel,
      rows: parsedRows,
      warnings: warnings,
    );
  }

  // ===========================================================================
  // PARSER DE TEXTO LIVRE / PDF TABULAR DO MERCADO PAGO
  // ===========================================================================

  static StatementImportSummary _parseFreeformMercadoPagoText({
    required String rawText,
    required String formatId,
    required String sourceLabel,
    FinanceLedger? existingLedger,
  }) {
    final normalizedText = rawText
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final lines = normalizedText
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final parsedRows = <StatementImportRow>[];
    final warnings = <String>[];
    final isMp =
        _fold(normalizedText).contains('mercado pago') ||
        _fold(normalizedText).contains('id da operacao') ||
        formatId == 'mercado_pago_pdf';

    // Reconstrói blocos iniciados por data dd/MM/yyyy (ou dd-MM-yyyy) caso o PDF tenha quebrado colunas em 2–3 linhas
    final dateStartRe = RegExp(r'^(\d{2}[/-]\d{2}[/-]\d{2,4})\b');
    final groupedBlocks = <String>[];
    final buf = StringBuffer();
    for (final line in lines) {
      if (dateStartRe.hasMatch(line)) {
        if (buf.isNotEmpty) groupedBlocks.add(buf.toString().trim());
        buf
          ..clear()
          ..write(line);
      } else if (buf.isNotEmpty) {
        buf.write(' $line');
      }
    }
    if (buf.isNotEmpty) groupedBlocks.add(buf.toString().trim());

    final amountRe = RegExp(
      r'([+-]?\s*(?:R\$\s*)?[+-]?\s*(?:\(\s*)?\d{1,3}(?:\.\d{3})*,\d{2}(?:\s*\))?|[+-]\s*\d+\.\d{2})',
    );
    final opIdRe = RegExp(r'\b(\d{9,14})\b');

    for (final block in groupedBlocks) {
      final dateMatch = dateStartRe.firstMatch(block);
      if (dateMatch == null) continue;
      final dateIso = _parseDateIso(dateMatch.group(1)!);
      if (dateIso == null) continue;

      final afterDate = block.substring(dateMatch.end).trim();
      final amounts = amountRe.allMatches(afterDate).toList();
      if (amounts.isEmpty) continue;

      // Extrato Mercado Pago PDF traz `[Valor] [Saldo]` no fim da linha (primeiro = Valor da operação, último = Saldo parcial)
      final txAmountMatch = amounts.first;
      final signedCents = _parseSignedAmountCents(txAmountMatch.group(0)!);
      if (signedCents == null || signedCents == 0) continue;

      int? balCents;
      if (amounts.length >= 2) {
        balCents = _parseSignedAmountCents(amounts.last.group(0)!);
      }

      var descPart = afterDate.substring(0, txAmountMatch.start).trim();
      String? opId;
      final idMatch = opIdRe.firstMatch(afterDate);
      if (idMatch != null) {
        opId = idMatch.group(1);
        descPart = descPart.replaceAll(opId!, '').trim();
      }
      descPart = descPart.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
      if (descPart.isEmpty) descPart = 'Movimentação Mercado Pago';

      final txType = _inferTxType(descPart, isExpense: signedCents < 0);

      parsedRows.add(
        _enrichRow(
          dateIso: dateIso,
          amountCents: signedCents.abs(),
          type: txType,
          rawDesc: descPart,
          externalId: opId,
          partialBalanceCents: balCents,
          importSource: formatId,
          isMercadoPagoTag: isMp,
          existingLedger: existingLedger,
        ),
      );
    }

    if (parsedRows.isEmpty) {
      warnings.add(
        'Nenhuma transação reconhecida no texto/PDF. Certifique-se de que cada linha tenha Data (dd/mm/aaaa), Descrição e Valor (ex.: -45,90), ou exporte em CSV/XLSX no Mercado Pago.',
      );
    }

    return _finalizeSummary(
      formatId: isMp ? formatId : 'pasted_text',
      sourceLabel: isMp ? 'Mercado Pago · $sourceLabel' : sourceLabel,
      rows: parsedRows,
      warnings: warnings,
    );
  }

  // ===========================================================================
  // ENRIQUECIMENTO SEMÂNTICO, CATEGORIZAÇÃO & DEDUPLICAÇÃO
  // ===========================================================================

  static StatementImportRow _enrichRow({
    required String dateIso,
    required int amountCents,
    required FinanceTransactionType type,
    required String rawDesc,
    String explicitCounterparty = '',
    String explicitPaymentMethod = '',
    String? externalId,
    int? partialBalanceCents,
    required String importSource,
    bool isMercadoPagoTag = false,
    FinanceLedger? existingLedger,
  }) {
    final cleanedRaw = rawDesc.replaceAll(RegExp(r'\s+'), ' ').trim();
    final low = _fold(cleanedRaw);

    // Canal / Meio de pagamento
    final method = _detectPaymentMethod(low, explicitPaymentMethod);

    // Contraparte extraída de padrões reais do Mercado Pago & bancos
    final counterparty = explicitCounterparty.trim().isNotEmpty
        ? _prettyTitle(explicitCounterparty.trim())
        : _extractCounterparty(cleanedRaw);

    // Transferência interna / Aplicação Cofrinho / Reserva
    final isInternalYieldOrReserve =
        low.contains('reserva') &&
            (low.contains('aplicac') ||
                low.contains('resgate') ||
                low.contains('guardad')) ||
        low.contains('cofrinho') ||
        low.contains('dinheiro guardado') ||
        low.contains('entre suas contas');

    // Categoria sugerida pelas regras inteligentes BR
    final suggestedCat = _categorizeText(low, type: type);

    // Tags automáticas úteis
    final tags = <String>[
      if (isMercadoPagoTag || importSource.contains('mercado_pago'))
        'mercado-pago',
      if (method.isNotEmpty) method,
    ];

    // Descrição concisa e amigável
    final cleanDesc = _humanizeDescription(
      cleanedRaw,
      counterparty: counterparty,
      method: method,
    );

    // Assinatura determinística para deduplicação idempotente
    final fallbackHash = sha1
        .convert(utf8.encode('$dateIso|${type.id}|$amountCents|$low'))
        .toString()
        .substring(0, 12);
    final effectiveExtId = externalId?.trim().isNotEmpty == true
        ? externalId!.trim()
        : 'imp-$fallbackHash';

    var duplicate = false;
    if (existingLedger != null) {
      for (final t in existingLedger.transactions) {
        if (externalId != null &&
            externalId.trim().isNotEmpty &&
            t.externalId == externalId.trim()) {
          duplicate = true;
          break;
        }
        if (t.externalId == effectiveExtId) {
          duplicate = true;
          break;
        }
        final tLow = _fold(t.description);
        if (t.dateIso == dateIso &&
            t.amountCents == amountCents &&
            t.type == type &&
            (tLow == _fold(cleanDesc) ||
                tLow == low ||
                (counterparty.isNotEmpty &&
                    _fold(t.counterparty) == _fold(counterparty)))) {
          duplicate = true;
          break;
        }
      }
    }

    return StatementImportRow(
      tempId: effectiveExtId,
      dateIso: dateIso,
      amountCents: amountCents,
      type: isInternalYieldOrReserve ? FinanceTransactionType.transfer : type,
      description: cleanDesc,
      rawDescription: cleanedRaw,
      counterparty: counterparty,
      suggestedCategory: suggestedCat,
      paymentMethod: method,
      externalId: effectiveExtId,
      partialBalanceCents: partialBalanceCents,
      isDuplicate: duplicate,
      isInternalTransferOrYield: isInternalYieldOrReserve,
      selected: !duplicate,
      notes: externalId != null && externalId.isNotEmpty
          ? 'ID Operação: $externalId'
          : '',
      tags: tags,
    );
  }

  static String _detectPaymentMethod(String low, String explicit) {
    final combo = '$low ${_fold(explicit)}';
    if (combo.contains('pix')) return 'pix';
    if (combo.contains('qr')) return 'qr';
    if (combo.contains('boleto') || combo.contains('pagamento de conta')) {
      return 'boleto';
    }
    if (combo.contains('rendiment') ||
        combo.contains('cdb') ||
        combo.contains('reserva') ||
        combo.contains('cofrinho')) {
      return 'yield';
    }
    if (combo.contains('credito') ||
        combo.contains('debito') ||
        combo.contains('cartao')) {
      return 'card';
    }
    if (combo.contains('ted') ||
        combo.contains('doc') ||
        combo.contains('transfer')) {
      return 'transfer';
    }
    return '';
  }

  static String _extractCounterparty(String raw) {
    final patterns = [
      RegExp(
        r'(?:pix enviad[oa]|pix recebid[oa]|transferencia pix(?: enviada| recebida)?|transferencia(?: enviada| recebida)?)(?:\s+(?:para|de|a))?\s*[:\-]?\s*(.+)$',
        caseSensitive: false,
      ),
      RegExp(
        r'(?:pagamento(?: com codigo qr| de servico| aprovado)?|compra(?: no debito| no cartao)?)(?:\s+(?:em|na|no|para))?\s*[:\-]?\s*(.+)$',
        caseSensitive: false,
      ),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(_foldKeepCase(raw));
      if (m != null) {
        final ext = m.group(1)?.trim() ?? '';
        if (ext.isNotEmpty && ext.length <= 55) {
          return _prettyTitle(ext.replaceFirst(RegExp(r'^[\-·•:]+\s*'), ''));
        }
      }
    }
    return '';
  }

  static String _humanizeDescription(
    String raw, {
    required String counterparty,
    required String method,
  }) {
    if (counterparty.isNotEmpty) {
      if (method == 'pix') {
        if (_fold(raw).contains('receb')) return 'Pix recebido · $counterparty';
        if (_fold(raw).contains('enviad') || _fold(raw).contains('pag')) {
          return 'Pix enviado · $counterparty';
        }
        return 'Pix · $counterparty';
      }
      if (method == 'qr') return 'Pagamento QR · $counterparty';
      return '$counterparty (${raw.length > 36 ? raw.substring(0, 36) : raw})';
    }
    return raw.length > 72 ? '${raw.substring(0, 69)}...' : raw;
  }

  static String _categorizeText(
    String low, {
    required FinanceTransactionType type,
  }) {
    if (type == FinanceTransactionType.income) {
      if (low.contains('rendiment') ||
          low.contains('juros') ||
          low.contains('cdb') ||
          low.contains('dividend')) {
        return 'Reserva / Cofrinho';
      }
      if (low.contains('salar') ||
          low.contains('provent') ||
          low.contains('folha') ||
          low.contains('remuner')) {
        return 'Salário / Renda';
      }
      return 'Serviços / Extras';
    }

    if (low.contains('supermerc') ||
        low.contains('mercado') ||
        low.contains('atacad') ||
        low.contains('assai') ||
        low.contains('carrefour') ||
        low.contains('mateus') ||
        low.contains('hortifruti') ||
        low.contains('padaria') ||
        low.contains('acougue')) {
      return 'Mercado / Supermercado';
    }
    if (low.contains('aluguel') ||
        low.contains('imobil') ||
        low.contains('condominio') ||
        low.contains('iptu')) {
      return 'Aluguel / Moradia';
    }
    if (low.contains('energia') ||
        low.contains('enel') ||
        low.contains('equatorial') ||
        low.contains('energisa') ||
        low.contains('cemig') ||
        low.contains('copel') ||
        low.contains('light') ||
        low.contains('amazonas energia') ||
        low.contains('conta de luz')) {
      return 'Energia / Luz';
    }
    if (low.contains('agua') ||
        low.contains('saneament') ||
        low.contains('sabesp') ||
        low.contains('cosama') ||
        low.contains('caesa') ||
        low.contains('aguas')) {
      return 'Água & Saneamento';
    }
    if (low.contains('internet') ||
        low.contains('fibra') ||
        low.contains('starlink') ||
        low.contains('claro') ||
        low.contains('vivo') ||
        low.contains('tim ') ||
        low.contains('oi ') ||
        low.contains('recarga')) {
      return 'Internet & Telefonia';
    }
    if (low.contains('netflix') ||
        low.contains('spotify') ||
        low.contains('youtube') ||
        low.contains('prime') ||
        low.contains('disney') ||
        low.contains('apple') ||
        low.contains('icloud') ||
        low.contains('google one') ||
        low.contains('chatgpt') ||
        low.contains('canva') ||
        low.contains('assinatura') ||
        low.contains('hbo') ||
        low.contains('globoplay')) {
      return 'Assinaturas & Streaming';
    }
    if (low.contains('ifood') ||
        low.contains('restaurante') ||
        low.contains('lanchonete') ||
        low.contains('pizzaria') ||
        low.contains('cafe') ||
        low.contains('sorvete')) {
      return 'Alimentação / Restaurantes';
    }
    if (low.contains('uber') ||
        low.contains('99app') ||
        low.contains('posto') ||
        low.contains('combustivel') ||
        low.contains('gasolina') ||
        low.contains('etanol') ||
        low.contains('estacionamento') ||
        low.contains('pedagio') ||
        low.contains('passagem')) {
      return 'Transporte / Combustível';
    }
    if (low.contains('farmac') ||
        low.contains('drogaria') ||
        low.contains('droga') ||
        low.contains('hospital') ||
        low.contains('clinica') ||
        low.contains('exame') ||
        low.contains('unimed') ||
        low.contains('odonto')) {
      return 'Saúde / Farmácia';
    }
    if (low.contains('doac') ||
        low.contains('congregac') ||
        low.contains('contribuic') ||
        low.contains('donativo')) {
      return 'Doações / Congregação';
    }
    if (low.contains('fatura') || low.contains('cartao')) {
      return 'Cartão de Crédito';
    }
    if (low.contains('cofrinho') || low.contains('reserva')) {
      return 'Reserva / Cofrinho';
    }
    if (low.contains('iof') ||
        low.contains('tarifa') ||
        low.contains('imposto') ||
        low.contains('darf') ||
        low.contains('das ')) {
      return 'Taxas & Impostos';
    }
    if (low.contains('livro') ||
        low.contains('curso') ||
        low.contains('escola') ||
        low.contains('faculdade')) {
      return 'Educação / Livros';
    }
    if (low.contains('cinema') ||
        low.contains('amazon') ||
        low.contains('shopee') ||
        low.contains('mercado livre') ||
        low.contains('shopping')) {
      return 'Lazer & Compras';
    }
    return 'Outros';
  }

  static FinanceTransactionType _inferTxType(
    String raw, {
    required bool isExpense,
    String explicitType = '',
  }) {
    final low = _fold('$raw $explicitType');
    if (low.contains('reserva') &&
        (low.contains('aplicac') || low.contains('resgate'))) {
      return FinanceTransactionType.transfer;
    }
    if (low.contains('estorno') ||
        low.contains('recebid') ||
        low.contains('rendiment') ||
        low.contains('credito em conta') ||
        low.contains('deposito')) {
      if (!isExpense) return FinanceTransactionType.income;
    }
    return isExpense
        ? FinanceTransactionType.expense
        : FinanceTransactionType.income;
  }

  static StatementImportSummary _finalizeSummary({
    required String formatId,
    required String sourceLabel,
    required List<StatementImportRow> rows,
    required List<String> warnings,
    int? explicitEndingBalanceCents,
  }) {
    final ordered = List<StatementImportRow>.from(rows)
      ..sort((a, b) => a.dateIso.compareTo(b.dateIso));

    var totalIn = 0;
    var totalOut = 0;
    var dupCount = 0;
    int? lastBalance = explicitEndingBalanceCents;

    for (final r in ordered) {
      if (r.partialBalanceCents != null) lastBalance = r.partialBalanceCents;
      if (r.isDuplicate) dupCount++;
      if (r.type == FinanceTransactionType.income) {
        totalIn += r.amountCents;
      } else if (r.type == FinanceTransactionType.expense) {
        totalOut += r.amountCents;
      }
    }

    // Sugere recorrências se o mesmo estabelecimento/descrição aparecer >= 2 vezes em datas distintas
    final recGroups = <String, List<StatementImportRow>>{};
    for (final r in ordered) {
      if (r.type == FinanceTransactionType.transfer) continue;
      final key = _fold(
        r.counterparty.isNotEmpty ? r.counterparty : r.description,
      );
      if (key.length < 4) continue;
      recGroups.putIfAbsent(key, () => []).add(r);
    }
    final recSuggestions = <RecurringPatternSuggestion>[];
    for (final entry in recGroups.entries) {
      final list = entry.value;
      final distinctDays = list.map((e) => e.dateIso).toSet();
      if (list.length >= 2 && distinctDays.length >= 2) {
        final avg =
            list.fold<int>(0, (s, e) => s + e.amountCents) ~/ list.length;
        final sample = list.first;
        recSuggestions.add(
          RecurringPatternSuggestion(
            description: sample.counterparty.isNotEmpty
                ? sample.counterparty
                : sample.description,
            category: sample.suggestedCategory,
            avgAmountCents: avg,
            occurrences: list.length,
            type: sample.type,
          ),
        );
      }
    }
    recSuggestions.sort((a, b) => b.occurrences.compareTo(a.occurrences));

    return StatementImportSummary(
      detectedFormat: formatId,
      sourceLabel: sourceLabel,
      rows: ordered.reversed.toList(), // mais recente primeiro na visualização
      warnings: warnings,
      detectedStartDateIso: ordered.isNotEmpty ? ordered.first.dateIso : null,
      detectedEndDateIso: ordered.isNotEmpty ? ordered.last.dateIso : null,
      detectedEndingBalanceCents: lastBalance,
      totalInflowCents: totalIn,
      totalOutflowCents: totalOut,
      duplicateCount: dupCount,
      recurringSuggestions: recSuggestions.take(6).toList(),
    );
  }

  // ===========================================================================
  // UTILITÁRIOS DE DECODIFICAÇÃO, CSV, DATAS & VALORES
  // ===========================================================================

  static bool _looksLikeZip(Uint8List b) =>
      b.length >= 4 && b[0] == 0x50 && b[1] == 0x4B;

  static bool _looksLikePdf(Uint8List b) {
    final head = latin1.decode(b.take(12).toList(), allowInvalid: true);
    return head.contains('%PDF-');
  }

  static String _decodeTextRobust(Uint8List bytes) {
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return latin1.decode(bytes, allowInvalid: true);
    }
  }

  static String? _detectDelimiter(String text) {
    final sampleLines = text.split(RegExp(r'\r?\n')).take(12).toList();
    var semi = 0;
    var comma = 0;
    var tab = 0;
    for (final line in sampleLines) {
      if (line.trim().isEmpty) continue;
      semi += ';'.allMatches(line).length;
      comma += ','.allMatches(line).length;
      tab += '\t'.allMatches(line).length;
    }
    if (semi >= 2 && semi >= comma) return ';';
    if (tab >= 2 && tab >= comma) return '\t';
    if (comma >= 2) return ',';
    return null;
  }

  static List<List<String>> _parseDelimitedCsv(String input, String sep) {
    final rows = <List<String>>[];
    var row = <String>[];
    final field = StringBuffer();
    var inQuotes = false;
    final sepCode = sep.codeUnitAt(0);

    for (var i = 0; i < input.length; i++) {
      final c = input.codeUnitAt(i);
      if (inQuotes) {
        if (c == 0x22 /* " */ ) {
          if (i + 1 < input.length && input.codeUnitAt(i + 1) == 0x22) {
            field.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          field.writeCharCode(c);
        }
      } else {
        if (c == 0x22 /* " */ ) {
          inQuotes = true;
        } else if (c == sepCode) {
          row.add(field.toString().trim());
          field.clear();
        } else if (c == 0x0A /* \n */ || c == 0x0D /* \r */ ) {
          if (c == 0x0D &&
              i + 1 < input.length &&
              input.codeUnitAt(i + 1) == 0x0A) {
            i++;
          }
          row.add(field.toString().trim());
          field.clear();
          if (row.any((cell) => cell.isNotEmpty)) {
            rows.add(row);
          }
          row = <String>[];
        } else {
          field.writeCharCode(c);
        }
      }
    }
    row.add(field.toString().trim());
    if (row.any((cell) => cell.isNotEmpty)) {
      rows.add(row);
    }
    return rows;
  }

  static String? _parseDateIso(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;

    // 1. Serial numérico do Excel (ex: 46023)
    if (RegExp(r'^\d{5}(?:\.\d+)?$').hasMatch(s)) {
      final serial = double.tryParse(s);
      if (serial != null && serial > 30000 && serial < 70000) {
        final dt = DateTime(1899, 12, 30).add(Duration(days: serial.floor()));
        return _fmtIso(dt);
      }
    }

    // 2. Formato OFX YYYYMMDD...
    final ofxMatch = RegExp(r'^(\d{4})(\d{2})(\d{2})').firstMatch(s);
    if (ofxMatch != null) {
      final y = int.tryParse(ofxMatch.group(1)!);
      final m = int.tryParse(ofxMatch.group(2)!);
      final d = int.tryParse(ofxMatch.group(3)!);
      if (y != null &&
          m != null &&
          d != null &&
          m >= 1 &&
          m <= 12 &&
          d >= 1 &&
          d <= 31) {
        return _fmtIso(DateTime(y, m, d));
      }
    }

    // 3. ISO YYYY-MM-DD...
    final isoMatch = RegExp(r'^(\d{4})[/-](\d{1,2})[/-](\d{1,2})')
        .firstMatch(s);
    if (isoMatch != null) {
      final y = int.parse(isoMatch.group(1)!);
      final m = int.parse(isoMatch.group(2)!);
      final d = int.parse(isoMatch.group(3)!);
      if (m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        return _fmtIso(DateTime(y, m, d));
      }
    }

    // 4. BR DD/MM/YYYY ou DD-MM-YYYY ou DD/MM/YY
    final brMatch = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{2,4})')
        .firstMatch(s);
    if (brMatch != null) {
      final d = int.parse(brMatch.group(1)!);
      final m = int.parse(brMatch.group(2)!);
      var y = int.parse(brMatch.group(3)!);
      if (y < 100) y += 2000;
      if (m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        return _fmtIso(DateTime(y, m, d));
      }
    }

    return null;
  }

  static int? _parseSignedAmountCents(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    var negative = false;
    if (s.contains('-') || (s.startsWith('(') && s.endsWith(')'))) {
      negative = true;
    }
    s = s
        .replaceAll('R\$', '')
        .replaceAll('(', '')
        .replaceAll(')', '')
        .replaceAll('+', '')
        .replaceAll('-', '')
        .replaceAll(' ', '')
        .trim();
    if (s.isEmpty) return null;

    // Detecta separador decimal (BR vírgula vs EN ponto)
    final hasComma = s.contains(',');
    final hasDot = s.contains('.');
    if (hasComma && hasDot) {
      if (s.lastIndexOf(',') > s.lastIndexOf('.')) {
        // 1.250,45 -> 1250.45
        s = s.replaceAll('.', '').replaceAll(',', '.');
      } else {
        // 1,250.45 -> 1250.45
        s = s.replaceAll(',', '');
      }
    } else if (hasComma) {
      s = s.replaceAll(',', '.');
    }

    final val = double.tryParse(s);
    if (val == null || val.isNaN || val.isInfinite) return null;
    final cents = (val * 100).round();
    return negative ? -cents : cents;
  }

  static String _fmtIso(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  static String _fold(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[áàâãä]'), 'a')
      .replaceAll(RegExp(r'[éèêë]'), 'e')
      .replaceAll(RegExp(r'[íìîï]'), 'i')
      .replaceAll(RegExp(r'[óòôõö]'), 'o')
      .replaceAll(RegExp(r'[úùûü]'), 'u')
      .replaceAll('ç', 'c');

  static String _foldKeepCase(String s) => s
      .replaceAll(RegExp(r'[áàâãä]'), 'a')
      .replaceAll(RegExp(r'[ÁÀÂÃÄ]'), 'A')
      .replaceAll(RegExp(r'[éèêë]'), 'e')
      .replaceAll(RegExp(r'[ÉÈÊË]'), 'E')
      .replaceAll(RegExp(r'[íìîï]'), 'i')
      .replaceAll(RegExp(r'[ÍÌÎÏ]'), 'I')
      .replaceAll(RegExp(r'[óòôõö]'), 'o')
      .replaceAll(RegExp(r'[ÓÒÔÕÖ]'), 'O')
      .replaceAll(RegExp(r'[úùûü]'), 'u')
      .replaceAll(RegExp(r'[ÚÙÛÜ]'), 'U')
      .replaceAll('ç', 'c')
      .replaceAll('Ç', 'C');

  static String _prettyTitle(String raw) {
    final words = raw.trim().split(RegExp(r'\s+'));
    return words
        .map((w) {
          if (w.isEmpty) return '';
          if (w.length <= 2) return w.toLowerCase();
          return '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}';
        })
        .join(' ')
        .trim();
  }
}
