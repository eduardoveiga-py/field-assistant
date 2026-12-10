import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../official_docs/official_doc_fonts.dart';
import 'finance_models.dart';

/// Gerador offline de PDF para o módulo Finanças:
/// 1. Relatório Financeiro Completo (Saldos, Divisão por Conta, Cartões, Cofrinhos, Previsão e Extrato)
/// 2. Recibo / Comprovante Oficial individual pronto para compartilhamento.
class FinancePdfService {
  FinancePdfService._();

  static Future<Uint8List> generateMonthlyReportPdf({
    required FinanceLedger ledger,
    required List<FinanceTransaction> filteredTransactions,
    required String periodLabel,
    required DateTime referenceDate,
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final caladea = await OfficialDocFonts.loadPdfBundle('caladea');

    final navy = PdfColor.fromInt(0xFF0F172A);
    final cobalt = PdfColor.fromInt(0xFF1D4ED8);
    final teal = PdfColor.fromInt(0xFF0F766E);
    final rose = PdfColor.fromInt(0xFFBE123C);
    final border = PdfColor.fromInt(0xFFE2E8F0);
    final slate = PdfColor.fromInt(0xFF475569);

    final forecast = ledger.buildCashflowForecast(referenceDate, days: 30);
    final incomeTotal = filteredTransactions
        .where((t) => t.type == FinanceTransactionType.income)
        .fold<int>(0, (s, t) => s + t.amountCents);
    final expenseTotal = filteredTransactions
        .where((t) => t.type == FinanceTransactionType.expense)
        .fold<int>(0, (s, t) => s + t.amountCents);

    final pdf = pw.Document(
      title: 'Relatório Financeiro — $periodLabel',
      author: 'Field Assistant · Finanças',
      theme: pw.ThemeData.withFont(
        base: sans.base,
        bold: sans.bold,
        italic: sans.italic,
        boldItalic: sans.boldItalic,
        fontFallback: [sans.base, sans.bold, caladea.base, caladea.bold],
      ),
    );

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(32, 30, 32, 30),
        footer: (ctx) => pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Relatório Financeiro Pessoal · $periodLabel',
              style: pw.TextStyle(font: sans.base, fontSize: 7.5, color: slate),
            ),
            pw.Text(
              'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
              style: pw.TextStyle(font: sans.bold, fontSize: 7.5, color: slate),
            ),
          ],
        ),
        build: (ctx) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              color: navy,
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'RELATÓRIO FINANCEIRO EXECUTIVO',
                      style: pw.TextStyle(
                        font: sans.bold,
                        fontSize: 8.5,
                        color: PdfColor.fromInt(0xFF93C5FD),
                        letterSpacing: 1.0,
                      ),
                    ),
                    pw.SizedBox(height: 3),
                    pw.Text(
                      periodLabel,
                      style: pw.TextStyle(
                        font: sans.bold,
                        fontSize: 17,
                        color: PdfColors.white,
                      ),
                    ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'Saldo Consolidado',
                      style: pw.TextStyle(
                        font: sans.base,
                        fontSize: 8,
                        color: PdfColor.fromInt(0xFFCBD5E1),
                      ),
                    ),
                    pw.Text(
                      FinanceFormatters.brl(
                        ledger.totalConsolidatedBalanceCents,
                      ),
                      style: pw.TextStyle(
                        font: sans.bold,
                        fontSize: 15,
                        color: PdfColors.white,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),

          // KPIs principais
          pw.Row(
            children: [
              _kpiBox(
                sans,
                'Saldo Livre Estimado',
                FinanceFormatters.brl(
                  ledger.freeAvailableCashCents(referenceDate),
                ),
                cobalt,
                border,
              ),
              pw.SizedBox(width: 8),
              _kpiBox(
                sans,
                'Total em Cofrinhos',
                FinanceFormatters.brl(ledger.totalPiggyBanksCents),
                teal,
                border,
              ),
              pw.SizedBox(width: 8),
              _kpiBox(
                sans,
                'Entradas (Filtro)',
                FinanceFormatters.brl(incomeTotal),
                teal,
                border,
              ),
              pw.SizedBox(width: 8),
              _kpiBox(
                sans,
                'Saídas (Filtro)',
                FinanceFormatters.brl(expenseTotal),
                rose,
                border,
              ),
            ],
          ),
          pw.SizedBox(height: 12),

          // Divisão por Conta
          if (ledger.accounts.isNotEmpty) ...[
            pw.Text(
              'CONTAS BANCÁRIAS & DIVISÃO DE VALORES',
              style: pw.TextStyle(font: sans.bold, fontSize: 10, color: navy),
            ),
            pw.SizedBox(height: 5),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _hdrCell(sans, 'Conta / Instituição'),
                    _hdrCell(sans, 'Saldo Total'),
                    _hdrCell(sans, 'Cofrinhos'),
                    _hdrCell(sans, 'A Pagar (Mês)'),
                    _hdrCell(sans, 'Saldo Livre'),
                  ],
                ),
                for (final acc in ledger.accounts)
                  () {
                    final alloc = ledger.accountAllocation(acc, referenceDate);
                    return pw.TableRow(
                      children: [
                        _cell(
                          sans,
                          acc.institution.isNotEmpty
                              ? '${acc.name} (${acc.institution})'
                              : acc.name,
                          bold: true,
                        ),
                        _cell(sans, FinanceFormatters.brl(acc.balanceCents)),
                        _cell(
                          sans,
                          FinanceFormatters.brl(alloc.piggyReservedCents),
                        ),
                        _cell(
                          sans,
                          FinanceFormatters.brl(alloc.pendingOutflowsCents),
                        ),
                        _cell(
                          sans,
                          FinanceFormatters.brl(alloc.freeCashCents),
                          bold: true,
                          color: alloc.freeCashCents < 0 ? rose : teal,
                        ),
                      ],
                    );
                  }(),
              ],
            ),
            pw.SizedBox(height: 12),
          ],

          // Cartões de crédito
          if (ledger.creditCards.isNotEmpty) ...[
            pw.Text(
              'CARTÕES DE CRÉDITO & FATURAS',
              style: pw.TextStyle(font: sans.bold, fontSize: 10, color: navy),
            ),
            pw.SizedBox(height: 5),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _hdrCell(sans, 'Cartão'),
                    _hdrCell(sans, 'Limite'),
                    _hdrCell(sans, 'Fatura Atual'),
                    _hdrCell(sans, 'Parcelas Futuras'),
                    _hdrCell(sans, 'Disponível'),
                  ],
                ),
                for (final card in ledger.creditCards)
                  () {
                    final st = ledger.cardStatement(card, referenceDate);
                    return pw.TableRow(
                      children: [
                        _cell(
                          sans,
                          '${card.name}${card.last4Digits.isNotEmpty ? ' ••${card.last4Digits}' : ''}',
                          bold: true,
                        ),
                        _cell(sans, FinanceFormatters.brl(card.limitCents)),
                        _cell(
                          sans,
                          FinanceFormatters.brl(st.currentCycleCents),
                          color: rose,
                        ),
                        _cell(
                          sans,
                          FinanceFormatters.brl(st.futureCyclesCents),
                        ),
                        _cell(
                          sans,
                          FinanceFormatters.brl(st.availableLimitCents),
                          bold: true,
                          color: st.availableLimitCents < 0 ? rose : teal,
                        ),
                      ],
                    );
                  }(),
              ],
            ),
            pw.SizedBox(height: 12),
          ],

          // Previsão de Caixa 30 dias
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              color: forecast.firstNegativeDate != null
                  ? PdfColor.fromInt(0xFFFFF1F2)
                  : PdfColor.fromInt(0xFFF0FDFA),
              borderRadius: pw.BorderRadius.circular(6),
              border: pw.Border.all(
                color: forecast.firstNegativeDate != null ? rose : teal,
                width: 0.6,
              ),
            ),
            child: pw.Text(
              'Previsão 30 dias: saldo projetado ao fim do período de ${FinanceFormatters.brl(forecast.endingProjectedCents)} (menor ponto: ${FinanceFormatters.brl(forecast.minProjectedCents)}).',
              style: pw.TextStyle(
                font: sans.bold,
                fontSize: 8.8,
                color: forecast.firstNegativeDate != null ? rose : teal,
              ),
            ),
          ),
          pw.SizedBox(height: 12),

          // Extrato de Lançamentos
          pw.Text(
            'EXTRATO DE LANÇAMENTOS (${filteredTransactions.length})',
            style: pw.TextStyle(font: sans.bold, fontSize: 10, color: navy),
          ),
          pw.SizedBox(height: 5),
          pw.Table(
            border: pw.TableBorder.all(color: border, width: 0.5),
            columnWidths: const {
              0: pw.FlexColumnWidth(1.0),
              1: pw.FlexColumnWidth(2.6),
              2: pw.FlexColumnWidth(1.4),
              3: pw.FlexColumnWidth(1.0),
              4: pw.FlexColumnWidth(1.2),
            },
            children: [
              pw.TableRow(
                decoration: pw.BoxDecoration(color: navy),
                children: [
                  _hdrCell(sans, 'Data'),
                  _hdrCell(sans, 'Descrição / Contraparte'),
                  _hdrCell(sans, 'Categoria'),
                  _hdrCell(sans, 'Status'),
                  _hdrCell(sans, 'Valor'),
                ],
              ),
              for (final t in filteredTransactions.take(120))
                pw.TableRow(
                  children: [
                    _cell(sans, FinanceFormatters.formatShortDate(t.dateIso)),
                    _cell(
                      sans,
                      t.counterparty.trim().isNotEmpty
                          ? '${t.displayDescription} · ${t.counterparty}'
                          : t.displayDescription,
                    ),
                    _cell(sans, t.category),
                    _cell(
                      sans,
                      t.status == FinanceTransactionStatus.paid
                          ? 'Pago'
                          : 'Pendente',
                    ),
                    _cell(
                      sans,
                      '${t.type == FinanceTransactionType.expense ? '-' : '+'} ${FinanceFormatters.brl(t.amountCents)}',
                      bold: true,
                      color: t.type == FinanceTransactionType.income
                          ? teal
                          : (t.type == FinanceTransactionType.expense
                                ? rose
                                : cobalt),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );

    return pdf.save();
  }

  /// Gera Comprovante / Recibo Oficial em PDF para qualquer entrada ou saída.
  static Future<Uint8List> generateReceiptPdf({
    required FinanceTransaction transaction,
    String issuerName = 'Field Assistant · Comprovante Financeiro',
    String accountName = '',
    String cityLabel = '',
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final caladea = await OfficialDocFonts.loadPdfBundle('caladea');

    final navy = PdfColor.fromInt(0xFF0F172A);
    final cobalt = PdfColor.fromInt(0xFF1D4ED8);
    final border = PdfColor.fromInt(0xFFCBD5E1);
    final slate = PdfColor.fromInt(0xFF475569);

    final isIncome = transaction.type == FinanceTransactionType.income;
    final receiptCode =
        'REC-${transaction.id.substring(0, transaction.id.length >= 6 ? 6 : transaction.id.length).toUpperCase()}';

    final pdf = pw.Document(
      title: 'Recibo $receiptCode — ${transaction.displayDescription}',
      author: issuerName,
      theme: pw.ThemeData.withFont(
        base: caladea.base,
        bold: caladea.bold,
        italic: caladea.italic,
        boldItalic: caladea.boldItalic,
        fontFallback: [sans.base, sans.bold, caladea.base, caladea.bold],
      ),
    );

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(42),
        build: (ctx) => pw.Container(
          padding: const pw.EdgeInsets.all(24),
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: navy, width: 1.5),
            borderRadius: pw.BorderRadius.circular(10),
          ),
          child: pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        isIncome
                            ? 'RECIBO DE RECEBIMENTO'
                            : 'COMPROVANTE DE PAGAMENTO',
                        style: pw.TextStyle(
                          font: sans.bold,
                          fontSize: 15,
                          color: navy,
                        ),
                      ),
                      pw.Text(
                        'Documento nº $receiptCode · Emitido em ${FinanceFormatters.formatShortDate(transaction.dateIso)}',
                        style: pw.TextStyle(
                          font: sans.base,
                          fontSize: 9,
                          color: slate,
                        ),
                      ),
                    ],
                  ),
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: pw.BoxDecoration(
                      color: PdfColor.fromInt(0xFFEFF6FF),
                      border: pw.Border.all(color: cobalt, width: 1),
                      borderRadius: pw.BorderRadius.circular(6),
                    ),
                    child: pw.Text(
                      FinanceFormatters.brl(transaction.amountCents),
                      style: pw.TextStyle(
                        font: sans.bold,
                        fontSize: 16,
                        color: cobalt,
                      ),
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 14),
              pw.Divider(color: border, thickness: 0.8),
              pw.SizedBox(height: 14),
              pw.RichText(
                text: pw.TextSpan(
                  style: pw.TextStyle(
                    font: caladea.base,
                    fontSize: 12,
                    color: navy,
                    lineSpacing: 3,
                  ),
                  children: [
                    pw.TextSpan(
                      text: isIncome
                          ? 'Declaramos ter recebido de '
                          : 'Declaramos ter efetuado o pagamento a ',
                    ),
                    pw.TextSpan(
                      text: transaction.counterparty.trim().isNotEmpty
                          ? transaction.counterparty.trim()
                          : 'Parte Interessada',
                      style: pw.TextStyle(font: caladea.bold),
                    ),
                    const pw.TextSpan(text: ' a importância de '),
                    pw.TextSpan(
                      text: FinanceFormatters.brl(transaction.amountCents),
                      style: pw.TextStyle(font: caladea.bold),
                    ),
                    const pw.TextSpan(text: ', referente a '),
                    pw.TextSpan(
                      text: transaction.displayDescription,
                      style: pw.TextStyle(font: caladea.bold),
                    ),
                    const pw.TextSpan(text: '.'),
                  ],
                ),
              ),
              pw.SizedBox(height: 14),
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  color: PdfColor.fromInt(0xFFF8FAFC),
                  borderRadius: pw.BorderRadius.circular(6),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'Categoria: ${transaction.category}',
                      style: pw.TextStyle(font: sans.base, fontSize: 9.5),
                    ),
                    if (accountName.isNotEmpty)
                      pw.Text(
                        'Conta / Meio: $accountName',
                        style: pw.TextStyle(font: sans.base, fontSize: 9.5),
                      ),
                    pw.Text(
                      'Situação: ${transaction.status.label}',
                      style: pw.TextStyle(font: sans.base, fontSize: 9.5),
                    ),
                    if (transaction.notes.trim().isNotEmpty)
                      pw.Text(
                        'Observações: ${transaction.notes.trim()}',
                        style: pw.TextStyle(font: sans.base, fontSize: 9.5),
                      ),
                  ],
                ),
              ),
              pw.SizedBox(height: 28),
              if (cityLabel.isNotEmpty)
                pw.Text(
                  '$cityLabel, ${FinanceFormatters.formatShortDate(transaction.dateIso)}',
                  style: pw.TextStyle(font: caladea.base, fontSize: 10.5),
                ),
              pw.SizedBox(height: 24),
              pw.Container(
                width: 240,
                decoration: pw.BoxDecoration(
                  border: pw.Border(
                    top: pw.BorderSide(color: navy, width: 0.8),
                  ),
                ),
                padding: const pw.EdgeInsets.only(top: 4),
                child: pw.Text(
                  issuerName,
                  style: pw.TextStyle(font: sans.bold, fontSize: 9.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return pdf.save();
  }

  static pw.Widget _kpiBox(
    OfficialPdfFontBundle sans,
    String title,
    String value,
    PdfColor color,
    PdfColor border,
  ) {
    return pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.all(8),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: border, width: 0.7),
          borderRadius: pw.BorderRadius.circular(6),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              title,
              style: pw.TextStyle(
                font: sans.base,
                fontSize: 7.5,
                color: PdfColor.fromInt(0xFF475569),
              ),
            ),
            pw.SizedBox(height: 3),
            pw.Text(
              value,
              style: pw.TextStyle(
                font: sans.bold,
                fontSize: 10.5,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static pw.Widget _hdrCell(OfficialPdfFontBundle sans, String text) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
        child: pw.Text(
          text,
          style: pw.TextStyle(
            font: sans.bold,
            fontSize: 8,
            color: PdfColors.white,
          ),
        ),
      );

  static pw.Widget _cell(
    OfficialPdfFontBundle sans,
    String text, {
    bool bold = false,
    PdfColor? color,
  }) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.5),
    child: pw.Text(
      text,
      style: pw.TextStyle(
        font: bold ? sans.bold : sans.base,
        fontSize: 8,
        color: color ?? PdfColor.fromInt(0xFF0F172A),
      ),
    ),
  );
}
