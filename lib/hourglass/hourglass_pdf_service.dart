import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../official_docs/official_doc_fonts.dart';
import 'hourglass_models.dart';

/// Gera relatório executivo PDF S-13 (Registro de Territórios + Resumo Estatístico do Hourglass).
class HourglassPdfService {
  HourglassPdfService._();

  static Future<Uint8List> generateExecutivePdfBytes(
    HourglassWorkspace ws,
  ) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final caladea = await OfficialDocFonts.loadPdfBundle('caladea');
    final health = ws.buildTerritoryHealthList();
    final sortedTotals = List<HourglassMonthlyTotal>.from(ws.monthlyTotals)
      ..sort((a, b) => b.month.compareTo(a.month));
    final recentTotals = sortedTotals.take(6).toList();
    final sortedAtt = List<HourglassAttendanceRow>.from(ws.attendance)
      ..removeWhere((a) => a.mwAvg <= 0 && a.weAvg <= 0)
      ..sort((a, b) => b.month.compareTo(a.month));
    final regionSummaries = ws.buildRegionCoverageSummaries();
    final recentAtt = sortedAtt.take(8).toList();

    final congLabel = ws.congregation.name.trim().isNotEmpty
        ? '${ws.congregation.name} (${ws.congregation.number})'
        : 'Congregação · Hourglass Hub';

    final pdf = pw.Document(
      title: 'Relatório S-13 e Estatísticas — $congLabel',
      author: congLabel,
      theme: pw.ThemeData.withFont(
        base: sans.base,
        bold: sans.bold,
        italic: sans.italic,
        boldItalic: sans.boldItalic,
        fontFallback: [sans.base, sans.bold, caladea.base, caladea.bold],
      ),
    );

    final navy = PdfColor.fromInt(0xFF1B365D);
    final slate = PdfColor.fromInt(0xFF475569);
    final border = PdfColor.fromInt(0xFFCBD5E1);
    final lightBg = PdfColor.fromInt(0xFFF8FAFC);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(28, 28, 28, 30),
        footer: (ctx) => pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Hourglass Hub · S-13 & Estatísticas Congregacionais',
              style: pw.TextStyle(fontSize: 8, color: slate),
            ),
            pw.Text(
              'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
              style: pw.TextStyle(fontSize: 8, color: slate),
            ),
          ],
        ),
        build: (ctx) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              color: navy,
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'PAINEL EXECUTIVO & REGISTRO S-13',
                      style: pw.TextStyle(
                        fontSize: 9,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColor.fromInt(0xFF93C5FD),
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      congLabel,
                      style: pw.TextStyle(
                        fontSize: 16,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.white,
                      ),
                    ),
                  ],
                ),
                pw.Text(
                  '${ws.publishers.length} pub. · ${ws.territories.length} territ.',
                  style: pw.TextStyle(
                    fontSize: 10,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.white,
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          if (recentTotals.isNotEmpty) ...[
            pw.Text(
              'TOTAIS MENSAIS RECENTES DE CAMPO',
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 6),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell('Mês', bold: true, color: PdfColors.white),
                    _cell('Publicadores', bold: true, color: PdfColors.white),
                    _cell('P. Auxiliares', bold: true, color: PdfColors.white),
                    _cell('P. Regulares', bold: true, color: PdfColors.white),
                    _cell('Total Horas', bold: true, color: PdfColors.white),
                    _cell('Estudos Bíbl.', bold: true, color: PdfColors.white),
                  ],
                ),
                for (var i = 0; i < recentTotals.length; i++)
                  pw.TableRow(
                    decoration: pw.BoxDecoration(
                      color: i.isOdd ? lightBg : PdfColors.white,
                    ),
                    children: [
                      _cell(recentTotals[i].month, bold: true),
                      _cell(
                        '${recentTotals[i].pub.count} (${recentTotals[i].pub.studies} est.)',
                      ),
                      _cell(
                        '${recentTotals[i].aux.count} (${recentTotals[i].aux.hours.round()}h)',
                      ),
                      _cell(
                        '${recentTotals[i].reg.count} (${recentTotals[i].reg.hours.round()}h)',
                      ),
                      _cell(
                        '${recentTotals[i].totalHours.round()}h',
                        bold: true,
                      ),
                      _cell('${recentTotals[i].totalStudies}', bold: true),
                    ],
                  ),
              ],
            ),
            pw.SizedBox(height: 14),
          ],
          if (recentAtt.isNotEmpty) ...[
            pw.Text(
              'ASSISTÊNCIA ÀS REUNIÕES (MÉDIA MENSAL)',
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 6),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell('Mês', bold: true, color: PdfColors.white),
                    _cell(
                      'Média Meio de Semana',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell(
                      'Média Fim de Semana',
                      bold: true,
                      color: PdfColors.white,
                    ),
                  ],
                ),
                for (var i = 0; i < recentAtt.length; i++)
                  pw.TableRow(
                    decoration: pw.BoxDecoration(
                      color: i.isOdd ? lightBg : PdfColors.white,
                    ),
                    children: [
                      _cell(recentAtt[i].month, bold: true),
                      _cell(
                        '${recentAtt[i].mwAvg.toStringAsFixed(0)} (${recentAtt[i].mwCount} reuniões)',
                      ),
                      _cell(
                        '${recentAtt[i].weAvg.toStringAsFixed(0)} (${recentAtt[i].weCount} reuniões)',
                      ),
                    ],
                  ),
              ],
            ),
            pw.SizedBox(height: 14),
          ],
          if (regionSummaries.length > 1) ...[
            pw.Text(
              'COBERTURA & FECHAMENTO S-13 POR REGIÃO',
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 6),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell('Região', bold: true, color: PdfColors.white),
                    _cell('Mapas', bold: true, color: PdfColors.white),
                    _cell(
                      'Fechados (180d)',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell('Cobertura %', bold: true, color: PdfColors.white),
                    _cell(
                      'Em Campo / Nunca',
                      bold: true,
                      color: PdfColors.white,
                    ),
                  ],
                ),
                for (var i = 0; i < regionSummaries.length; i++)
                  pw.TableRow(
                    decoration: pw.BoxDecoration(
                      color: i.isOdd ? lightBg : PdfColors.white,
                    ),
                    children: [
                      _cell(regionSummaries[i].tagName, bold: true),
                      _cell('${regionSummaries[i].totalTerritories}'),
                      _cell('${regionSummaries[i].workedInPeriodCount}'),
                      _cell(
                        '${(regionSummaries[i].closingProgressRatio * 100).round()}%',
                        bold: true,
                      ),
                      _cell(
                        '${regionSummaries[i].assignedNowCount} em campo · ${regionSummaries[i].neverWorkedCount} novos',
                      ),
                    ],
                  ),
              ],
            ),
            pw.SizedBox(height: 14),
          ],
          pw.Text(
            'CARTÃO DE REGISTRO DE TERRITÓRIOS (S-13)',
            style: pw.TextStyle(
              fontSize: 10,
              fontWeight: pw.FontWeight.bold,
              color: navy,
            ),
          ),
          pw.SizedBox(height: 6),
          pw.Table(
            border: pw.TableBorder.all(color: border, width: 0.6),
            columnWidths: const {
              0: pw.FlexColumnWidth(1.1),
              1: pw.FlexColumnWidth(1.5),
              2: pw.FlexColumnWidth(1.8),
              3: pw.FlexColumnWidth(1.6),
              4: pw.FlexColumnWidth(1.0),
            },
            children: [
              pw.TableRow(
                decoration: pw.BoxDecoration(color: navy),
                children: [
                  _cell('Nº Terr.', bold: true, color: PdfColors.white),
                  _cell('Localidade', bold: true, color: PdfColors.white),
                  _cell('Situação S-13', bold: true, color: PdfColors.white),
                  _cell(
                    'Dirigente / Último',
                    bold: true,
                    color: PdfColors.white,
                  ),
                  _cell('End. / DNC', bold: true, color: PdfColors.white),
                ],
              ),
              for (var i = 0; i < health.length; i++)
                pw.TableRow(
                  decoration: pw.BoxDecoration(
                    color: i.isOdd ? lightBg : PdfColors.white,
                  ),
                  children: [
                    _cell(health[i].territory.number, bold: true),
                    _cell(health[i].territory.locality),
                    _cell(
                      health[i].activeCheckout != null
                          ? 'Com ${health[i].currentHolderName ?? '-'} (${health[i].activeCheckout!.start})'
                          : (health[i].daysSinceLastWorked != null
                                ? '${health[i].healthStatus.label} (${health[i].daysSinceLastWorked}d)'
                                : health[i].healthStatus.label),
                    ),
                    _cell(
                      health[i].lastRecord != null
                          ? ws.resolvePersonName(health[i].lastRecord!.userId)
                          : '-',
                    ),
                    _cell(
                      '${health[i].addressCount} (${health[i].dncCount} DNC)',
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

  static pw.Widget _cell(String text, {bool bold = false, PdfColor? color}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          fontSize: 8.5,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: color ?? PdfColors.black,
        ),
      ),
    );
  }
}
