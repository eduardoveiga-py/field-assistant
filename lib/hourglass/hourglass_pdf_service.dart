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
    final sortedTotals = ws.effectiveMonthlyTotals.reversed.toList();
    final recentTotals = sortedTotals.take(6).toList();
    final sortedAtt = List<HourglassAttendanceRow>.from(ws.attendance)
      ..removeWhere((a) => a.mwAvg <= 0 && a.weAvg <= 0)
      ..sort((a, b) => b.month.compareTo(a.month));
    final regionSummaries = ws.buildRegionCoverageSummaries();
    final recentAtt = sortedAtt.take(8).toList();
    final windowCmp = ws.buildWindowComparison(monthsWindow: 6);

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
          if (windowCmp != null) ...[
            pw.Container(
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromInt(0xFFEFF6FF),
                border: pw.Border.all(color: border, width: 0.7),
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Text(
                'Indicadores normalizados por publicador (${windowCmp.comparedMonthsCount}m vs ${windowCmp.comparedMonthsCount}m ant., base ${windowCmp.avgRosterActiveCurrent.round()} vs ${windowCmp.avgRosterActivePrevious.round()} pub.): '
                'Estudos/pub ${windowCmp.avgStudiesPerPubPrevious.toStringAsFixed(2)} -> ${windowCmp.avgStudiesPerPubCurrent.toStringAsFixed(2)} | '
                'Horas/PR ${windowCmp.hoursPerRegPioneerPrevious.toStringAsFixed(1)}h -> ${windowCmp.hoursPerRegPioneerCurrent.toStringAsFixed(1)}h | '
                'Assist. Fim Sem. ${windowCmp.weAttendancePctOfPubsPrevious.round()}% -> ${windowCmp.weAttendancePctOfPubsCurrent.round()}% da base.',
                style: pw.TextStyle(fontSize: 8.5, color: navy),
              ),
            ),
            pw.SizedBox(height: 10),
          ],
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

  /// Gera relatório completo para entrega na Visita do Superintendente de Circuito (SC):
  /// rol congregacional, comparativo normalizado por publicador, S-1, S-88,
  /// ritmo de pioneiros 600h, saúde dos grupos de campo, S-13 multi-janela e alertas pastorais.
  static Future<Uint8List> generateCircuitOverseerVisitPdfBytes(
    HourglassWorkspace ws, {
    int monthsWindow = 6,
    DateTime? referenceNow,
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final caladea = await OfficialDocFonts.loadPdfBundle('caladea');
    final sc = ws.buildCircuitOverseerSummary(
      monthsWindow: monthsWindow,
      now: referenceNow,
    );

    final congLabel = ws.congregation.name.trim().isNotEmpty
        ? '${ws.congregation.name} (${ws.congregation.number})'
        : 'Congregação · Hourglass Hub';
    final genDate =
        '${sc.generatedAt.year}-${sc.generatedAt.month.toString().padLeft(2, '0')}-${sc.generatedAt.day.toString().padLeft(2, '0')}';

    final pdf = pw.Document(
      title: 'Relatório Visita do Superintendente de Circuito — $congLabel',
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
    final teal = PdfColor.fromInt(0xFF0F766E);
    final amber = PdfColor.fromInt(0xFFB45309);
    final crimson = PdfColor.fromInt(0xFFB91C1C);
    final slate = PdfColor.fromInt(0xFF475569);
    final border = PdfColor.fromInt(0xFFCBD5E1);
    final lightBg = PdfColor.fromInt(0xFFF8FAFC);

    String pctStr(double ratio) => '${(ratio * 100).round()}%';

    String deltaPctStr(double cur, double prev) {
      if (prev <= 0) return '—';
      final pct = (((cur - prev) / prev) * 100).round();
      return '${pct >= 0 ? '+' : ''}$pct%';
    }

    final cmp = sc.windowComparison ?? sc.serviceYearComparison;
    final attByMonth = {
      for (final m in ws.effectiveMonthlyTotals) m.month: m.rosterActiveCount,
    };

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(26, 26, 26, 28),
        footer: (ctx) => pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Visita do Superintendente de Circuito · ${sc.periodLabel} · Gerado em $genDate',
              style: pw.TextStyle(fontSize: 7.8, color: slate),
            ),
            pw.Text(
              'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
              style: pw.TextStyle(fontSize: 7.8, color: slate),
            ),
          ],
        ),
        build: (ctx) => [
          // Cabeçalho Executivo SC
          pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              color: navy,
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'RELATÓRIO PARA VISITA DO SUPERINTENDENTE DE CIRCUITO',
                        style: pw.TextStyle(
                          fontSize: 8.5,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColor.fromInt(0xFF93C5FD),
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        congLabel,
                        style: pw.TextStyle(
                          fontSize: 15,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.white,
                        ),
                      ),
                      if (ws.congregation.meetingScheduleSummary.isNotEmpty)
                        pw.Text(
                          ws.congregation.meetingScheduleSummary,
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            color: PdfColor.fromInt(0xFFDBEAFE),
                          ),
                        ),
                    ],
                  ),
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      sc.periodLabel.toUpperCase(),
                      style: pw.TextStyle(
                        fontSize: 9.5,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.white,
                      ),
                    ),
                    pw.Text(
                      'Base atual: ${sc.activePublishersCount} ativos · ${sc.inactivePublishersCount} inat.',
                      style: pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColor.fromInt(0xFFDBEAFE),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),

          // Bloco 1: Rol e Designações
          pw.Text(
            '1. COMPOSIÇÃO DO ROL E DESIGNAÇÕES',
            style: pw.TextStyle(
              fontSize: 9.5,
              fontWeight: pw.FontWeight.bold,
              color: navy,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Table(
            border: pw.TableBorder.all(color: border, width: 0.6),
            children: [
              pw.TableRow(
                decoration: pw.BoxDecoration(color: lightBg),
                children: [
                  _cell(
                    'Ativos: ${sc.activePublishersCount} (${sc.baptizedCount} bat. / ${sc.unbaptizedCount} não bat.)',
                    bold: true,
                  ),
                  _cell(
                    'Anciãos: ${sc.eldersCount} · Servos Min.: ${sc.msCount}',
                  ),
                  _cell(
                    'PR: ${sc.regularPioneersCount} · PE: ${sc.specialPioneersCount} · PA Cont.: ${sc.continuousAuxCount}',
                  ),
                  _cell(
                    'Estudam bíblia (${sc.latestMonthKey ?? '-'}): ${pctStr(sc.pctPublishersWithStudyLatest)}',
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 10),

          // Bloco 2: Comparativo Normalizado por Publicador (evita distorção por redução do rol)
          if (cmp != null) ...[
            pw.Text(
              '2. COMPARATIVO REALISTA POR PUBLICADOR (${monthsWindow}m vs ${monthsWindow}m ANTERIORES)',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 4),
            if (cmp.hasSignificantHeadcountShift)
              pw.Container(
                width: double.infinity,
                margin: const pw.EdgeInsets.only(bottom: 5),
                padding: const pw.EdgeInsets.all(7),
                decoration: pw.BoxDecoration(
                  color: PdfColor.fromInt(0xFFFEF3C7),
                  border: pw.Border.all(color: amber, width: 0.6),
                  borderRadius: pw.BorderRadius.circular(4),
                ),
                child: pw.Text(
                  'Nota Demográfica Importante: O efetivo ativo variou de ${cmp.avgRosterActivePrevious.round()} para ${cmp.avgRosterActiveCurrent.round()} publicadores (${deltaPctStr(cmp.avgRosterActiveCurrent, cmp.avgRosterActivePrevious)}). '
                  'Por isso, os indicadores abaixo medem o esforço proporcional por publicador além dos totais brutos.',
                  style: pw.TextStyle(fontSize: 8.2, color: amber),
                ),
              ),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell('Indicador', bold: true, color: PdfColors.white),
                    _cell(
                      'Período Anterior',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell('Período Atual', bold: true, color: PdfColors.white),
                    _cell('Variação', bold: true, color: PdfColors.white),
                  ],
                ),
                pw.TableRow(
                  children: [
                    _cell('Publicadores na Base (média)', bold: true),
                    _cell('${cmp.avgRosterActivePrevious.round()}'),
                    _cell('${cmp.avgRosterActiveCurrent.round()}'),
                    _cell(
                      deltaPctStr(
                        cmp.avgRosterActiveCurrent,
                        cmp.avgRosterActivePrevious,
                      ),
                    ),
                  ],
                ),
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: lightBg),
                  children: [
                    _cell('Estudos Bíblicos por Publicador', bold: true),
                    _cell(cmp.avgStudiesPerPubPrevious.toStringAsFixed(2)),
                    _cell(
                      cmp.avgStudiesPerPubCurrent.toStringAsFixed(2),
                      bold: true,
                    ),
                    _cell(
                      deltaPctStr(
                        cmp.avgStudiesPerPubCurrent,
                        cmp.avgStudiesPerPubPrevious,
                      ),
                      bold: true,
                      color:
                          cmp.avgStudiesPerPubCurrent >=
                              cmp.avgStudiesPerPubPrevious
                          ? teal
                          : crimson,
                    ),
                  ],
                ),
                pw.TableRow(
                  children: [
                    _cell('Participação S-1 (Relatantes / Base)', bold: true),
                    _cell(pctStr(cmp.participationRatePrevious)),
                    _cell(pctStr(cmp.participationRateCurrent), bold: true),
                    _cell(
                      deltaPctStr(
                        cmp.participationRateCurrent,
                        cmp.participationRatePrevious,
                      ),
                    ),
                  ],
                ),
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: lightBg),
                  children: [
                    _cell('Média Horas / Pioneiro Regular', bold: true),
                    _cell(
                      '${cmp.hoursPerRegPioneerPrevious.toStringAsFixed(1)}h',
                    ),
                    _cell(
                      '${cmp.hoursPerRegPioneerCurrent.toStringAsFixed(1)}h',
                      bold: true,
                    ),
                    _cell(
                      deltaPctStr(
                        cmp.hoursPerRegPioneerCurrent,
                        cmp.hoursPerRegPioneerPrevious,
                      ),
                    ),
                  ],
                ),
                pw.TableRow(
                  children: [
                    _cell('Assistência Fim Sem. (% da Base Ativa)', bold: true),
                    _cell('${cmp.weAttendancePctOfPubsPrevious.round()}%'),
                    _cell(
                      '${cmp.weAttendancePctOfPubsCurrent.round()}%',
                      bold: true,
                    ),
                    _cell(
                      deltaPctStr(
                        cmp.weAttendancePctOfPubsCurrent,
                        cmp.weAttendancePctOfPubsPrevious,
                      ),
                    ),
                  ],
                ),
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: lightBg),
                  children: [
                    _cell('Pontualidade S-1 (No Prazo)', bold: true),
                    _cell(pctStr(cmp.onTimeRatePrevious)),
                    _cell(pctStr(cmp.onTimeRateCurrent)),
                    _cell(
                      'Atrasos/mês: ${cmp.lateReportsAvgCurrent.toStringAsFixed(1)}',
                    ),
                  ],
                ),
                pw.TableRow(
                  children: [
                    _cell('Totais Brutos (Horas / Estudos / Assist. FS)'),
                    _cell(
                      '${cmp.avgHoursPrevious.round()}h · ${cmp.avgStudiesPrevious.round()} est. · ${cmp.avgWeAttendancePrevious.round()} pres.',
                    ),
                    _cell(
                      '${cmp.avgHoursCurrent.round()}h · ${cmp.avgStudiesCurrent.round()} est. · ${cmp.avgWeAttendanceCurrent.round()} pres.',
                    ),
                    _cell('Contexto absoluto'),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 10),
          ],

          // Bloco 3: S-1 Totais Mensais
          if (sc.recentTotals.isNotEmpty) ...[
            pw.Text(
              '3. HISTÓRICO S-1 DOS ÚLTIMOS MESES',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell('Mês', bold: true, color: PdfColors.white),
                    _cell('Relat./Base', bold: true, color: PdfColors.white),
                    _cell('Pub. (Est.)', bold: true, color: PdfColors.white),
                    _cell('P.Aux (h)', bold: true, color: PdfColors.white),
                    _cell(
                      'P.Reg (h / méd)',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell('Horas', bold: true, color: PdfColors.white),
                    _cell('Est. (Est/Pub)', bold: true, color: PdfColors.white),
                    _cell('Atrasos', bold: true, color: PdfColors.white),
                  ],
                ),
                for (var i = 0; i < sc.recentTotals.length; i++)
                  () {
                    final m = sc.recentTotals[i];
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i.isOdd ? lightBg : PdfColors.white,
                      ),
                      children: [
                        _cell(m.month, bold: true),
                        _cell(
                          '${m.totalReportedCount}/${m.rosterActiveCount > 0 ? m.rosterActiveCount : sc.activePublishersCount}',
                        ),
                        _cell('${m.pub.count} (${m.pub.studies})'),
                        _cell('${m.aux.count} (${m.aux.hours.round()}h)'),
                        _cell(
                          '${m.reg.count} (${m.reg.hours.round()}h / ${m.avgHoursPerRegPioneer.toStringAsFixed(0)}h)',
                        ),
                        _cell('${m.totalHours.round()}h', bold: true),
                        _cell(
                          '${m.totalStudies} (${m.studiesPerReporter.toStringAsFixed(2)})',
                          bold: true,
                        ),
                        _cell('${m.totalLateReports}'),
                      ],
                    );
                  }(),
              ],
            ),
            pw.SizedBox(height: 10),
          ],

          // Bloco 4: Assistência S-88
          if (sc.recentAttendance.isNotEmpty) ...[
            pw.Text(
              '4. ASSISTÊNCIA ÀS REUNIÕES (S-88 NORMALIZADA)',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell('Mês', bold: true, color: PdfColors.white),
                    _cell('Base Ativa', bold: true, color: PdfColors.white),
                    _cell('Meio de Semana', bold: true, color: PdfColors.white),
                    _cell('Meio % Base', bold: true, color: PdfColors.white),
                    _cell('Fim de Semana', bold: true, color: PdfColors.white),
                    _cell('Fim % Base', bold: true, color: PdfColors.white),
                  ],
                ),
                for (var i = 0; i < sc.recentAttendance.length; i++)
                  () {
                    final a = sc.recentAttendance[i];
                    final base =
                        attByMonth[a.month] ?? sc.activePublishersCount;
                    final mwPct = base > 0
                        ? ((a.mwAvg / base) * 100).round()
                        : 0;
                    final wePct = base > 0
                        ? ((a.weAvg / base) * 100).round()
                        : 0;
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i.isOdd ? lightBg : PdfColors.white,
                      ),
                      children: [
                        _cell(a.month, bold: true),
                        _cell(base > 0 ? '$base pub.' : '—'),
                        _cell('${a.mwAvg.round()} (${a.mwCount} reun.)'),
                        _cell(base > 0 ? '$mwPct%' : '—'),
                        _cell(
                          '${a.weAvg.round()} (${a.weCount} reun.)',
                          bold: true,
                        ),
                        _cell(base > 0 ? '$wePct%' : '—', bold: true),
                      ],
                    );
                  }(),
              ],
            ),
            pw.SizedBox(height: 10),
          ],

          // Bloco 5: Pioneiros (Ritmo Meta Anual 600h)
          if (sc.pioneerPacing.isNotEmpty) ...[
            pw.Text(
              '5. ACOMPANHAMENTO DE PIONEIROS (META 600h / ANO DE SERVIÇO)',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell('Pioneiro', bold: true, color: PdfColors.white),
                    _cell('Meses', bold: true, color: PdfColors.white),
                    _cell('Horas + Créd.', bold: true, color: PdfColors.white),
                    _cell('Ritmo Esperado', bold: true, color: PdfColors.white),
                    _cell('Saldo Ritmo', bold: true, color: PdfColors.white),
                    _cell(
                      'Falta/mês (600h)',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell('Estudos', bold: true, color: PdfColors.white),
                  ],
                ),
                for (var i = 0; i < sc.pioneerPacing.length; i++)
                  () {
                    final p = sc.pioneerPacing[i];
                    final behind = p.varianceFromPace < -5;
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i.isOdd ? lightBg : PdfColors.white,
                      ),
                      children: [
                        _cell(p.publisher.fullName, bold: true),
                        _cell('${p.monthsReported}'),
                        _cell('${p.totalHours.toStringAsFixed(0)}h'),
                        _cell('${p.expectedPaceHours.toStringAsFixed(0)}h'),
                        _cell(
                          '${p.varianceFromPace >= 0 ? '+' : ''}${p.varianceFromPace.toStringAsFixed(0)}h',
                          bold: true,
                          color: behind ? crimson : teal,
                        ),
                        _cell(
                          p.remainingMonthsInSy > 0
                              ? '${p.requiredMonthlyHoursRemaining.toStringAsFixed(0)}h/mês'
                              : '${p.remainingAnnualHours.toStringAsFixed(0)}h',
                        ),
                        _cell('${p.totalStudies}'),
                      ],
                    );
                  }(),
              ],
            ),
            pw.SizedBox(height: 10),
          ],

          // Bloco 6: Saúde dos Grupos de Serviço de Campo
          if (sc.groupSummaries.isNotEmpty) ...[
            pw.Text(
              '6. SAÚDE DOS GRUPOS DE SERVIÇO DE CAMPO',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell('Grupo', bold: true, color: PdfColors.white),
                    _cell(
                      'Dirigente / Ajud.',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell(
                      'Ativos (PR / Inat.)',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell(
                      'Relat. Últ. Mês',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell('Est. / Pub.', bold: true, color: PdfColors.white),
                  ],
                ),
                for (var i = 0; i < sc.groupSummaries.length; i++)
                  () {
                    final g = sc.groupSummaries[i];
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i.isOdd ? lightBg : PdfColors.white,
                      ),
                      children: [
                        _cell(g.group.name, bold: true),
                        _cell('${g.overseerName} / ${g.assistantName}'),
                        _cell(
                          '${g.activeMembers} (${g.regularPioneersCount} PR / ${g.inactiveMembers} inat.)',
                        ),
                        _cell(
                          '${g.latestReportedCount}/${g.activeMembers} (${pctStr(g.latestReportingRate)})',
                        ),
                        _cell(
                          '${g.latestStudiesTotal} (${g.latestStudiesPerMember.toStringAsFixed(2)}/membro)',
                        ),
                      ],
                    );
                  }(),
              ],
            ),
            pw.SizedBox(height: 10),
          ],

          // Bloco 7: Análise Multi-Janela de Territórios S-13
          pw.Text(
            '7. ESTATÍSTICAS DE TERRITÓRIOS S-13 (COBERTURA MULTI-JANELA)',
            style: pw.TextStyle(
              fontSize: 9.5,
              fontWeight: pw.FontWeight.bold,
              color: navy,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
              color: lightBg,
              border: pw.Border.all(color: border, width: 0.6),
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'Cartões: ${sc.territoryStats.activeCards} ativos (${sc.territoryStats.disabledCards} desab.) · '
                  'Em campo: ${sc.territoryStats.assignedNowCount} (>3m: ${sc.territoryStats.inProgressOver3mCount} · >6m: ${sc.territoryStats.inProgressOver6mCount}) · '
                  'Livres: ${sc.territoryStats.unassignedCount}',
                  style: pw.TextStyle(
                    fontSize: 8.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  'Trabalhados: 3m=${sc.territoryStats.completed3mCount} · 6m=${sc.territoryStats.completed6mCount} (${pctStr(sc.territoryStats.coverage6mRatio)}) · 12m=${sc.territoryStats.completed12mCount} (${pctStr(sc.territoryStats.coverage12mRatio)}) | '
                  'Sem trabalho: >6m=${sc.territoryStats.unworkedOver6mCount} · >12m=${sc.territoryStats.unworkedOver12mCount} · >24m=${sc.territoryStats.unworkedOver24mCount} · Nunca=${sc.territoryStats.neverWorkedCount}',
                  style: const pw.TextStyle(fontSize: 8.2),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  'Ciclo médio entre saídas: ${sc.territoryStats.avgCheckoutIntervalWeeks != null ? '${sc.territoryStats.avgCheckoutIntervalWeeks!.toStringAsFixed(1)} semanas' : '—'} · '
                  'Permanência média: ${sc.territoryStats.avgCheckoutDurationDays != null ? '${sc.territoryStats.avgCheckoutDurationDays!.toStringAsFixed(0)} dias' : '—'} · '
                  'Participação S-13 (12m): ${pctStr(sc.territoryStats.publisherTerritoryParticipationRatio)} dos ativos · '
                  'Base georreferenciada: ${sc.territoryStats.totalAddressesCount} endereços (${sc.territoryStats.totalDncCount} DNC)',
                  style: pw.TextStyle(fontSize: 8, color: slate),
                ),
              ],
            ),
          ),
          if (sc.territoryStats.byRegion.isNotEmpty) ...[
            pw.SizedBox(height: 5),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell(
                      'Região / Etiqueta',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell('Ativos', bold: true, color: PdfColors.white),
                    _cell('3m', bold: true, color: PdfColors.white),
                    _cell('6m', bold: true, color: PdfColors.white),
                    _cell('12m', bold: true, color: PdfColors.white),
                    _cell('Em campo (>6m)', bold: true, color: PdfColors.white),
                    _cell(
                      'Sem trab. (>6m / >12m)',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell('Nunca trab.', bold: true, color: PdfColors.white),
                  ],
                ),
                for (var i = 0; i < sc.territoryStats.byRegion.length; i++)
                  () {
                    final r = sc.territoryStats.byRegion[i];
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i.isOdd ? lightBg : PdfColors.white,
                      ),
                      children: [
                        _cell(r.tagName, bold: true),
                        _cell('${r.totalActiveCards}'),
                        _cell('${r.completed3m}'),
                        _cell('${r.completed6m}'),
                        _cell('${r.completed12m}'),
                        _cell('${r.inProgressNow} (${r.inProgressOver6m})'),
                        _cell('${r.unworkedOver6m} / ${r.unworkedOver12m}'),
                        _cell('${r.neverWorked}'),
                      ],
                    );
                  }(),
              ],
            ),
          ],

          // Bloco 8: Pastoreio & Pendências Imediatas
          if (sc.missingLatestMonthPubs.isNotEmpty ||
              sc.inactivePublishersList.isNotEmpty ||
              sc.alerts.isNotEmpty) ...[
            pw.SizedBox(height: 10),
            pw.Text(
              '8. PASTOREIO E PONTOS DE ATENÇÃO',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 4),
            if (sc.missingLatestMonthPubs.isNotEmpty)
              pw.Text(
                '• Relatórios S-21 pendentes (${sc.latestMonthKey ?? 'últ. mês'}): ${sc.missingLatestMonthPubs.map((p) => p.fullName).join(', ')}',
                style: pw.TextStyle(fontSize: 8.2, color: crimson),
              ),
            if (sc.inactivePublishersList.isNotEmpty)
              pw.Text(
                '• Publicadores inativos (${sc.inactivePublishersList.length}): ${sc.inactivePublishersList.map((p) => p.fullName).join(', ')}',
                style: const pw.TextStyle(fontSize: 8.2),
              ),
            for (final a in sc.alerts.take(8))
              pw.Text(
                '• [${a.category}] ${a.title} — ${a.detail}',
                style: const pw.TextStyle(fontSize: 8),
              ),
          ],
        ],
      ),
    );

    return pdf.save();
  }
}
