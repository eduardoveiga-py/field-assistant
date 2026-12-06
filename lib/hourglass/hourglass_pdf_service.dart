import 'dart:math' as math;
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
    final sortedAtt =
        List<HourglassAttendanceRow>.from(ws.primaryAttendanceRows)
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

  static pw.Widget _cell(
    String text, {
    bool bold = false,
    PdfColor? color,
    double fontSize = 8.5,
    pw.EdgeInsets padding = const pw.EdgeInsets.symmetric(
      horizontal: 6,
      vertical: 5,
    ),
    pw.TextAlign textAlign = pw.TextAlign.left,
  }) {
    return pw.Padding(
      padding: padding,
      child: pw.Text(
        text,
        textAlign: textAlign,
        style: pw.TextStyle(
          fontSize: fontSize,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: color ?? PdfColors.black,
        ),
      ),
    );
  }

  /// Gera relatório completo para entrega na Visita do Superintendente de Circuito (SC):
  /// rol congregacional, nativos (Ticunas), comparativo normalizado, S-1 Congregação + PE + Total Geral,
  /// S-88 + Nativos/Zoom/WhatsApp, ritmo de pioneiros, saúde dos grupos, S-13 no período e pastoreio.
  static Future<Uint8List> generateCircuitOverseerVisitPdfBytes(
    HourglassWorkspace ws, {
    int monthsWindow = 6,
    String? startMonthKey,
    String? endMonthKey,
    DateTime? referenceNow,
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final caladea = await OfficialDocFonts.loadPdfBundle('caladea');
    final sc = ws.buildCircuitOverseerSummary(
      monthsWindow: monthsWindow,
      startMonthKey: startMonthKey,
      endMonthKey: endMonthKey,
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
      for (final m in ws.effectiveMonthlyTotals)
        m.month: m.grandRosterActiveCount,
    };
    const tblPad = pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3.5);
    final unworkedPeriodPct = sc.territoryStats.activeCards > 0
        ? ((sc.unworkedTerritoriesInPeriodCount /
                      sc.territoryStats.activeCards) *
                  100)
              .round()
        : 0;
    final anyAttChannels = sc.recentAttendance.any(
      (a) => a.channels.hasAnyData,
    );

    final s1Count = sc.recentTotals.length;
    String fmtAvgMod(double sumHours, int sumCount, int sumStudies) {
      if (sumCount <= 0) return '—';
      final avgH = sumHours / sumCount;
      final avgHMonth = sumHours / math.max(1, s1Count);
      final avgStMonth = sumStudies / math.max(1, s1Count);
      return '${avgHMonth.toStringAsFixed(0)}h/m (${avgH.toStringAsFixed(1)}h/p) · ${avgStMonth.toStringAsFixed(1)} est';
    }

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
                      sc.specialPioneersCount > 0
                          ? 'Base atual: ${sc.activePublishersCount} ativos (${sc.congregationActivePublishersCount} cong. + ${sc.specialPioneersCount} PE) · ${sc.inactivePublishersCount} inat.'
                          : 'Base atual: ${sc.activePublishersCount} ativos · ${sc.inactivePublishersCount} inat.',
                      style: pw.TextStyle(
                        fontSize: 8.2,
                        color: PdfColor.fromInt(0xFFDBEAFE),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),

          // Bloco 1: Rol e Designações + Nativos (Ticunas)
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
            columnWidths: const {
              0: pw.FlexColumnWidth(1.3),
              1: pw.FlexColumnWidth(1.1),
              2: pw.FlexColumnWidth(1.2),
            },
            children: [
              pw.TableRow(
                decoration: pw.BoxDecoration(color: lightBg),
                children: [
                  _cell(
                    sc.specialPioneersCount > 0
                        ? 'Ativos Total: ${sc.activePublishersCount} (${sc.congregationActivePublishersCount} cong. + ${sc.specialPioneersCount} PE)'
                        : 'Ativos: ${sc.activePublishersCount} congregação',
                    bold: true,
                    fontSize: 8,
                    padding: tblPad,
                  ),
                  _cell(
                    'Batizados: ${sc.baptizedCount} · Não batizados: ${sc.unbaptizedCount} · Inativos: ${sc.inactivePublishersCount}',
                    fontSize: 8,
                    padding: tblPad,
                  ),
                  _cell(
                    'Nativos (Ticunas): ${sc.nativeTotalCount} total (${sc.nativeBaptizedCount} bat. / ${sc.nativeUnbaptizedCount} não bat.)',
                    bold: true,
                    fontSize: 8,
                    padding: tblPad,
                  ),
                ],
              ),
              pw.TableRow(
                children: [
                  _cell(
                    'Anciãos: ${sc.eldersCount} · Servos Ministeriais: ${sc.msCount}',
                    fontSize: 8,
                    padding: tblPad,
                  ),
                  _cell(
                    'PR: ${sc.regularPioneersCount} · PE (Sep.): ${sc.specialPioneersCount} · PA Cont.: ${sc.continuousAuxCount}',
                    fontSize: 8,
                    padding: tblPad,
                  ),
                  _cell(
                    'Dirigem estudos bíblicos (${sc.latestMonthKey ?? '-'}): ${pctStr(sc.pctPublishersWithStudyLatest)}',
                    fontSize: 8,
                    padding: tblPad,
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 10),

          // Bloco 2: Comparativo Normalizado por Publicador (com intervalo exato e Cong. vs PE)
          if (cmp != null) ...[
            pw.Text(
              '2. COMPARATIVO REALISTA POR PUBLICADOR (${cmp.currentPeriodSpanLabel.isNotEmpty ? '${cmp.previousPeriodSpanLabel} vs ${cmp.currentPeriodSpanLabel}' : '${monthsWindow}m vs ${monthsWindow}m ANTERIORES'})',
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
                  'Nota Demográfica Importante: A base da congregação passou de ${cmp.avgRosterActivePrevious.round()} para ${cmp.avgRosterActiveCurrent.round()} pub. (${deltaPctStr(cmp.avgRosterActiveCurrent, cmp.avgRosterActivePrevious)}; total c/ PE: ${cmp.avgGrandActivePrevious.round()} -> ${cmp.avgGrandActiveCurrent.round()}). '
                  'Por isso, os indicadores abaixo medem a média por publicador além dos totais brutos.',
                  style: pw.TextStyle(fontSize: 8.1, color: amber),
                ),
              ),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              columnWidths: const {
                0: pw.FlexColumnWidth(1.55),
                1: pw.FlexColumnWidth(1.05),
                2: pw.FlexColumnWidth(1.05),
                3: pw.FlexColumnWidth(0.75),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell(
                      'Indicador',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      cmp.previousPeriodSpanLabel.isNotEmpty
                          ? 'Anterior (${cmp.previousPeriodSpanLabel})'
                          : 'Período Anterior',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.8,
                      padding: tblPad,
                    ),
                    _cell(
                      cmp.currentPeriodSpanLabel.isNotEmpty
                          ? 'Atual (${cmp.currentPeriodSpanLabel})'
                          : 'Período Atual',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.8,
                      padding: tblPad,
                    ),
                    _cell(
                      'Variação',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 8,
                      padding: tblPad,
                    ),
                  ],
                ),
                pw.TableRow(
                  children: [
                    _cell(
                      'Base Ativa (Cong. / Total c/ PE)',
                      bold: true,
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      '${cmp.avgRosterActivePrevious.round()} cong. (${cmp.avgGrandActivePrevious.round()} c/ PE)',
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      '${cmp.avgRosterActiveCurrent.round()} cong. (${cmp.avgGrandActiveCurrent.round()} c/ PE)',
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      deltaPctStr(
                        cmp.avgRosterActiveCurrent,
                        cmp.avgRosterActivePrevious,
                      ),
                      fontSize: 8,
                      padding: tblPad,
                    ),
                  ],
                ),
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: lightBg),
                  children: [
                    _cell(
                      'Estudos Bíblicos por Publicador (Cong.)',
                      bold: true,
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      cmp.avgStudiesPerPubPrevious.toStringAsFixed(2),
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      cmp.avgStudiesPerPubCurrent.toStringAsFixed(2),
                      bold: true,
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      deltaPctStr(
                        cmp.avgStudiesPerPubCurrent,
                        cmp.avgStudiesPerPubPrevious,
                      ),
                      bold: true,
                      fontSize: 8,
                      padding: tblPad,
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
                    _cell(
                      'Participação S-1 (Relatantes / Base Cong.)',
                      bold: true,
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      pctStr(cmp.participationRatePrevious),
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      pctStr(cmp.participationRateCurrent),
                      bold: true,
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      deltaPctStr(
                        cmp.participationRateCurrent,
                        cmp.participationRatePrevious,
                      ),
                      fontSize: 8,
                      padding: tblPad,
                    ),
                  ],
                ),
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: lightBg),
                  children: [
                    _cell(
                      'Média Horas / Pioneiro Regular (excl. PE)',
                      bold: true,
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      '${cmp.hoursPerRegPioneerPrevious.toStringAsFixed(1)}h',
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      '${cmp.hoursPerRegPioneerCurrent.toStringAsFixed(1)}h',
                      bold: true,
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      deltaPctStr(
                        cmp.hoursPerRegPioneerCurrent,
                        cmp.hoursPerRegPioneerPrevious,
                      ),
                      fontSize: 8,
                      padding: tblPad,
                    ),
                  ],
                ),
                if (cmp.avgSpecialCountCurrent > 0 ||
                    cmp.avgSpecialCountPrevious > 0)
                  pw.TableRow(
                    children: [
                      _cell(
                        'Pioneiros Especiais (Separado S-1)',
                        bold: true,
                        fontSize: 8,
                        padding: tblPad,
                      ),
                      _cell(
                        '${cmp.avgSpecialCountPrevious.toStringAsFixed(0)} PE (${cmp.avgSpecialHoursPrevious.round()}h · ${cmp.avgSpecialStudiesPrevious.toStringAsFixed(1)} est)',
                        fontSize: 7.8,
                        padding: tblPad,
                      ),
                      _cell(
                        '${cmp.avgSpecialCountCurrent.toStringAsFixed(0)} PE (${cmp.avgSpecialHoursCurrent.round()}h · ${cmp.avgSpecialStudiesCurrent.toStringAsFixed(1)} est)',
                        bold: true,
                        fontSize: 7.8,
                        padding: tblPad,
                      ),
                      _cell(
                        deltaPctStr(
                          cmp.avgSpecialHoursCurrent,
                          cmp.avgSpecialHoursPrevious,
                        ),
                        fontSize: 8,
                        padding: tblPad,
                      ),
                    ],
                  ),
                pw.TableRow(
                  children: [
                    _cell(
                      'Assistência Fim Sem. (% Base Total c/ PE)',
                      bold: true,
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      '${cmp.weAttendancePctOfPubsPrevious.round()}%',
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      '${cmp.weAttendancePctOfPubsCurrent.round()}%',
                      bold: true,
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      deltaPctStr(
                        cmp.weAttendancePctOfPubsCurrent,
                        cmp.weAttendancePctOfPubsPrevious,
                      ),
                      fontSize: 8,
                      padding: tblPad,
                    ),
                  ],
                ),
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: lightBg),
                  children: [
                    _cell(
                      'Pontualidade S-1 (No Prazo)',
                      bold: true,
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      pctStr(cmp.onTimeRatePrevious),
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      pctStr(cmp.onTimeRateCurrent),
                      fontSize: 8,
                      padding: tblPad,
                    ),
                    _cell(
                      'Atrasos/mês: ${cmp.lateReportsAvgCurrent.toStringAsFixed(1)}',
                      fontSize: 7.8,
                      padding: tblPad,
                    ),
                  ],
                ),
                pw.TableRow(
                  children: [
                    _cell(
                      'Totais Brutos Cong. (Horas / Est. / Assist. FS)',
                      fontSize: 7.8,
                      padding: tblPad,
                    ),
                    _cell(
                      '${cmp.avgHoursPrevious.round()}h · ${cmp.avgStudiesPrevious.round()} est. · ${cmp.avgWeAttendancePrevious.round()} pres.',
                      fontSize: 7.8,
                      padding: tblPad,
                    ),
                    _cell(
                      '${cmp.avgHoursCurrent.round()}h · ${cmp.avgStudiesCurrent.round()} est. · ${cmp.avgWeAttendanceCurrent.round()} pres.',
                      fontSize: 7.8,
                      padding: tblPad,
                    ),
                    _cell('Cong. (sem PE)', fontSize: 7.6, padding: tblPad),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 10),
          ],

          // Bloco 3: S-1 Totais Mensais por Modalidade + Consolidação (Congregação vs P. Especiais vs Total Geral)
          if (sc.recentTotals.isNotEmpty) ...[
            pw.Text(
              '3. HISTÓRICO S-1 NO PERÍODO — MODALIDADES, CONGREGAÇÃO & PIONEIROS ESPECIAIS',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 3),
            pw.Text(
              '3A. Atividade Mensal por Modalidade (Quantidade · Horas · Média h/pessoa · Estudos)',
              style: pw.TextStyle(
                fontSize: 8.2,
                fontWeight: pw.FontWeight.bold,
                color: slate,
              ),
            ),
            pw.SizedBox(height: 3),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              columnWidths: const {
                0: pw.FixedColumnWidth(48),
                1: pw.FlexColumnWidth(1.05),
                2: pw.FlexColumnWidth(1.0),
                3: pw.FlexColumnWidth(1.05),
                4: pw.FlexColumnWidth(1.05),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell(
                      'Mês',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.6,
                      padding: tblPad,
                    ),
                    _cell(
                      'Publicadores (h · méd · est)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.5,
                      padding: tblPad,
                    ),
                    _cell(
                      'P. Auxiliares (h · méd · est)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.5,
                      padding: tblPad,
                    ),
                    _cell(
                      'P. Regulares (h · méd · est)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.5,
                      padding: tblPad,
                    ),
                    _cell(
                      'P. Especiais Sep. (h · méd · est)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.5,
                      padding: tblPad,
                    ),
                  ],
                ),
                for (var i = 0; i < sc.recentTotals.length; i++)
                  () {
                    final m = sc.recentTotals[i];
                    final pubAvg = m.pub.count > 0
                        ? (m.pub.hours / m.pub.count).toStringAsFixed(1)
                        : '0.0';
                    final auxAvg = m.aux.count > 0
                        ? m.avgHoursPerAuxPioneer.toStringAsFixed(1)
                        : '0.0';
                    final regAvg = m.reg.count > 0
                        ? m.avgHoursPerRegPioneer.toStringAsFixed(1)
                        : '0.0';
                    final spAvg = m.spec.count > 0
                        ? m.avgHoursPerSpecialPioneer.toStringAsFixed(1)
                        : '0.0';
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i.isOdd ? lightBg : PdfColors.white,
                      ),
                      children: [
                        _cell(
                          m.month,
                          bold: true,
                          fontSize: 7.5,
                          padding: tblPad,
                        ),
                        _cell(
                          '${m.pub.count} · ${m.pub.hours.round()}h (${pubAvg}h) · ${m.pub.studies} est',
                          fontSize: 7.4,
                          padding: tblPad,
                        ),
                        _cell(
                          m.aux.count > 0
                              ? '${m.aux.count} · ${m.aux.hours.round()}h (${auxAvg}h) · ${m.aux.studies} est'
                              : '0',
                          fontSize: 7.4,
                          padding: tblPad,
                        ),
                        _cell(
                          m.reg.count > 0
                              ? '${m.reg.count} · ${m.reg.hours.round()}h (${regAvg}h) · ${m.reg.studies} est'
                              : '0',
                          fontSize: 7.4,
                          padding: tblPad,
                        ),
                        _cell(
                          m.spec.count > 0
                              ? '${m.spec.count} · ${m.spec.hours.round()}h (${spAvg}h) · ${m.spec.studies} est'
                              : '0',
                          fontSize: 7.4,
                          padding: tblPad,
                          bold: m.spec.count > 0,
                          color: m.spec.count > 0 ? teal : slate,
                        ),
                      ],
                    );
                  }(),
                pw.TableRow(
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromInt(0xFFE2E8F0),
                  ),
                  children: [
                    _cell('MÉDIA', bold: true, fontSize: 7.5, padding: tblPad),
                    _cell(
                      fmtAvgMod(
                        sc.recentTotals.fold<double>(
                          0,
                          (s, m) => s + m.pub.hours,
                        ),
                        sc.recentTotals.fold<int>(0, (s, m) => s + m.pub.count),
                        sc.recentTotals.fold<int>(
                          0,
                          (s, m) => s + m.pub.studies,
                        ),
                      ),
                      bold: true,
                      fontSize: 7.2,
                      padding: tblPad,
                    ),
                    _cell(
                      fmtAvgMod(
                        sc.recentTotals.fold<double>(
                          0,
                          (s, m) => s + m.aux.hours,
                        ),
                        sc.recentTotals.fold<int>(0, (s, m) => s + m.aux.count),
                        sc.recentTotals.fold<int>(
                          0,
                          (s, m) => s + m.aux.studies,
                        ),
                      ),
                      bold: true,
                      fontSize: 7.2,
                      padding: tblPad,
                    ),
                    _cell(
                      fmtAvgMod(
                        sc.recentTotals.fold<double>(
                          0,
                          (s, m) => s + m.reg.hours,
                        ),
                        sc.recentTotals.fold<int>(0, (s, m) => s + m.reg.count),
                        sc.recentTotals.fold<int>(
                          0,
                          (s, m) => s + m.reg.studies,
                        ),
                      ),
                      bold: true,
                      fontSize: 7.2,
                      padding: tblPad,
                    ),
                    _cell(
                      fmtAvgMod(
                        sc.recentTotals.fold<double>(
                          0,
                          (s, m) => s + m.spec.hours,
                        ),
                        sc.recentTotals.fold<int>(
                          0,
                          (s, m) => s + m.spec.count,
                        ),
                        sc.recentTotals.fold<int>(
                          0,
                          (s, m) => s + m.spec.studies,
                        ),
                      ),
                      bold: true,
                      fontSize: 7.2,
                      padding: tblPad,
                    ),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 5),
            pw.Text(
              '3B. Consolidação Mensal — Congregação (Relatório S-1) vs Pioneiros Especiais (Separado) & Total Geral',
              style: pw.TextStyle(
                fontSize: 8.2,
                fontWeight: pw.FontWeight.bold,
                color: slate,
              ),
            ),
            pw.SizedBox(height: 3),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              columnWidths: const {
                0: pw.FixedColumnWidth(48),
                1: pw.FlexColumnWidth(0.9),
                2: pw.FlexColumnWidth(1.2),
                3: pw.FlexColumnWidth(0.95),
                4: pw.FlexColumnWidth(1.2),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell(
                      'Mês',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.6,
                      padding: tblPad,
                    ),
                    _cell(
                      'Cong. (Relat./Base)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.5,
                      padding: tblPad,
                    ),
                    _cell(
                      'Congregação S-1 (Horas · Est)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.5,
                      padding: tblPad,
                    ),
                    _cell(
                      'P. Especiais (Horas · Est)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.5,
                      padding: tblPad,
                    ),
                    _cell(
                      'Total Geral (Cong + PE)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.5,
                      padding: tblPad,
                    ),
                  ],
                ),
                for (var i = 0; i < sc.recentTotals.length; i++)
                  () {
                    final m = sc.recentTotals[i];
                    final congBase = m.rosterActiveCount > 0
                        ? m.rosterActiveCount
                        : sc.congregationActivePublishersCount;
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i.isOdd ? lightBg : PdfColors.white,
                      ),
                      children: [
                        _cell(
                          m.month,
                          bold: true,
                          fontSize: 7.5,
                          padding: tblPad,
                        ),
                        _cell(
                          '${m.congregationReportedCount}/$congBase${m.totalLateReports > 0 ? ' (${m.totalLateReports} atr.)' : ''}',
                          fontSize: 7.4,
                          padding: tblPad,
                        ),
                        _cell(
                          '${m.congregationHours.round()}h · ${m.congregationStudies} est (${m.studiesPerReporter.toStringAsFixed(2)}/pub)',
                          bold: true,
                          fontSize: 7.4,
                          padding: tblPad,
                        ),
                        _cell(
                          m.spec.count > 0 || m.specialHours > 0
                              ? '${m.spec.count} PE · ${m.specialHours.round()}h · ${m.specialStudies} est'
                              : '0',
                          fontSize: 7.4,
                          padding: tblPad,
                          color: m.specialHours > 0 ? teal : slate,
                        ),
                        _cell(
                          '${m.grandTotalHours.round()}h · ${m.grandTotalStudies} est (${m.grandTotalReportedCount}/${m.grandRosterActiveCount} rel.)',
                          bold: true,
                          fontSize: 7.4,
                          padding: tblPad,
                        ),
                      ],
                    );
                  }(),
                pw.TableRow(
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromInt(0xFFE2E8F0),
                  ),
                  children: [
                    _cell('MÉDIA', bold: true, fontSize: 7.5, padding: tblPad),
                    _cell(
                      '${(sc.recentTotals.fold<int>(0, (s, m) => s + m.congregationReportedCount) / s1Count).toStringAsFixed(1)} rel/m',
                      bold: true,
                      fontSize: 7.4,
                      padding: tblPad,
                    ),
                    _cell(
                      '${(sc.recentTotals.fold<double>(0, (s, m) => s + m.congregationHours) / s1Count).round()}h · ${(sc.recentTotals.fold<int>(0, (s, m) => s + m.congregationStudies) / s1Count).toStringAsFixed(1)} est/m',
                      bold: true,
                      fontSize: 7.4,
                      padding: tblPad,
                    ),
                    _cell(
                      '${(sc.recentTotals.fold<double>(0, (s, m) => s + m.specialHours) / s1Count).round()}h · ${(sc.recentTotals.fold<int>(0, (s, m) => s + m.specialStudies) / s1Count).toStringAsFixed(1)} est/m',
                      bold: true,
                      fontSize: 7.4,
                      padding: tblPad,
                      color: teal,
                    ),
                    _cell(
                      '${(sc.recentTotals.fold<double>(0, (s, m) => s + m.grandTotalHours) / s1Count).round()}h · ${(sc.recentTotals.fold<int>(0, (s, m) => s + m.grandTotalStudies) / s1Count).toStringAsFixed(1)} est/m',
                      bold: true,
                      fontSize: 7.4,
                      padding: tblPad,
                    ),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 10),
          ],

          // Bloco 4: Assistência S-88 + Nativos, Zoom e WhatsApp
          if (sc.recentAttendance.isNotEmpty) ...[
            pw.Text(
              '4. ASSISTÊNCIA ÀS REUNIÕES (S-88 E DETALHAMENTO NATIVOS / ZOOM / WHATSAPP)',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              columnWidths: const {
                0: pw.FixedColumnWidth(48),
                1: pw.FlexColumnWidth(0.65),
                2: pw.FlexColumnWidth(1.0),
                3: pw.FlexColumnWidth(1.0),
                4: pw.FlexColumnWidth(0.95),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell(
                      'Mês',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.6,
                      padding: tblPad,
                    ),
                    _cell(
                      'Base Ativa',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.6,
                      padding: tblPad,
                    ),
                    _cell(
                      'Meio de Semana (% Base)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.6,
                      padding: tblPad,
                    ),
                    _cell(
                      'Fim de Semana (% Base)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.6,
                      padding: tblPad,
                    ),
                    _cell(
                      'Pico no Mês (Reunião)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.6,
                      padding: tblPad,
                    ),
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
                    var monthPeak = 0;
                    var monthPeakWhere = '';
                    for (final v in a.mwWeeks) {
                      if (v != null && v > monthPeak) {
                        monthPeak = v;
                        monthPeakWhere = 'Meio';
                      }
                    }
                    for (final v in a.weWeeks) {
                      if (v != null && v > monthPeak) {
                        monthPeak = v;
                        monthPeakWhere = 'Fim';
                      }
                    }
                    if (monthPeak == 0) {
                      monthPeak = math.max(a.weAvg.round(), a.mwAvg.round());
                      monthPeakWhere = a.weAvg >= a.mwAvg
                          ? 'Média FS'
                          : 'Média MS';
                    }
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i.isOdd ? lightBg : PdfColors.white,
                      ),
                      children: [
                        _cell(
                          a.month,
                          bold: true,
                          fontSize: 7.6,
                          padding: tblPad,
                        ),
                        _cell(
                          base > 0 ? '$base pub.' : '—',
                          fontSize: 7.6,
                          padding: tblPad,
                        ),
                        _cell(
                          '${a.mwAvg.round()} (${a.mwCount}r)${base > 0 ? ' · $mwPct%' : ''}',
                          fontSize: 7.6,
                          padding: tblPad,
                        ),
                        _cell(
                          '${a.weAvg.round()} (${a.weCount}r)${base > 0 ? ' · $wePct%' : ''}',
                          bold: true,
                          fontSize: 7.6,
                          padding: tblPad,
                        ),
                        _cell(
                          monthPeak > 0 ? '$monthPeak ($monthPeakWhere)' : '—',
                          fontSize: 7.6,
                          padding: tblPad,
                        ),
                      ],
                    );
                  }(),
              ],
            ),
            if (anyAttChannels) ...[
              pw.SizedBox(height: 5),
              pw.Table(
                border: pw.TableBorder.all(color: border, width: 0.6),
                columnWidths: const {
                  0: pw.FixedColumnWidth(48),
                  1: pw.FlexColumnWidth(1.0),
                  2: pw.FlexColumnWidth(1.2),
                  3: pw.FlexColumnWidth(1.2),
                },
                children: [
                  pw.TableRow(
                    decoration: pw.BoxDecoration(color: slate),
                    children: [
                      _cell(
                        'Mês',
                        bold: true,
                        color: PdfColors.white,
                        fontSize: 7.4,
                        padding: tblPad,
                      ),
                      _cell(
                        'Apenas Nativos (Meio / Fim)',
                        bold: true,
                        color: PdfColors.white,
                        fontSize: 7.4,
                        padding: tblPad,
                      ),
                      _cell(
                        'Zoom: Total / Nativos (Meio · Fim)',
                        bold: true,
                        color: PdfColors.white,
                        fontSize: 7.4,
                        padding: tblPad,
                      ),
                      _cell(
                        'WhatsApp: Total / Nativos (Meio · Fim)',
                        bold: true,
                        color: PdfColors.white,
                        fontSize: 7.4,
                        padding: tblPad,
                      ),
                    ],
                  ),
                  for (var i = 0; i < sc.recentAttendance.length; i++)
                    if (sc.recentAttendance[i].channels.hasAnyData)
                      () {
                        final a = sc.recentAttendance[i];
                        final ch = a.channels;
                        return pw.TableRow(
                          decoration: pw.BoxDecoration(
                            color: i.isOdd ? lightBg : PdfColors.white,
                          ),
                          children: [
                            _cell(
                              a.month,
                              bold: true,
                              fontSize: 7.4,
                              padding: tblPad,
                            ),
                            _cell(
                              'Meio ${ch.mwNativos ?? '-'} / Fim ${ch.weNativos ?? '-'}',
                              fontSize: 7.4,
                              padding: tblPad,
                            ),
                            _cell(
                              'M: ${ch.mwZoomTotal ?? '-'}/${ch.mwZoomNativos ?? '-'} · F: ${ch.weZoomTotal ?? '-'}/${ch.weZoomNativos ?? '-'}',
                              fontSize: 7.4,
                              padding: tblPad,
                            ),
                            _cell(
                              'M: ${ch.mwWhatsappTotal ?? '-'}/${ch.mwWhatsappNativos ?? '-'} · F: ${ch.weWhatsappTotal ?? '-'}/${ch.weWhatsappNativos ?? '-'}',
                              fontSize: 7.4,
                              padding: tblPad,
                            ),
                          ],
                        );
                      }(),
                ],
              ),
            ],
            pw.SizedBox(height: 10),
          ],

          // Bloco 5: Pioneiros (Regulares 600h + Especiais)
          if (sc.pioneerPacing.isNotEmpty) ...[
            pw.Text(
              '5. ACOMPANHAMENTO DE PIONEIROS (REGULARES 600h · ESPECIAIS)',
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
                      'Falta/mês (Meta)',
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
                        _cell(
                          '${p.publisher.fullName}${p.publisher.isSpecialPioneer ? ' (PE)' : ''}',
                          bold: true,
                        ),
                        _cell('${p.monthsReported}'),
                        _cell(
                          '${p.totalHours.toStringAsFixed(0)}/${p.annualQuota.toStringAsFixed(0)}h',
                        ),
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
                      'Ativos (PR / PE / Nat. / Inat.)',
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
                          '${g.activeMembers} (${g.regularPioneersCount} PR${g.specialPioneersCount > 0 ? ' · ${g.specialPioneersCount} PE' : ''}${g.nativeMembersCount > 0 ? ' · ${g.nativeMembersCount} Nat.' : ''} · ${g.inactiveMembers} inat.)',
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
            '7. ESTATÍSTICAS DE TERRITÓRIOS S-13 (COBERTURA NO PERÍODO E MULTI-JANELA)',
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
                  'Cartões sem trabalho no período (${sc.startMonthKey ?? '-'} a ${sc.endMonthKey ?? '-'}): '
                  '${sc.unworkedTerritoriesInPeriodCount} de ${sc.territoryStats.activeCards} cartões ativos ($unworkedPeriodPct%)',
                  style: pw.TextStyle(
                    fontSize: 8.6,
                    fontWeight: pw.FontWeight.bold,
                    color: sc.unworkedTerritoriesInPeriodCount > 0
                        ? amber
                        : teal,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  'Cartões: ${sc.territoryStats.activeCards} ativos (${sc.territoryStats.disabledCards} desab.) · '
                  'Em campo: ${sc.territoryStats.assignedNowCount} (>3m: ${sc.territoryStats.inProgressOver3mCount} · >6m: ${sc.territoryStats.inProgressOver6mCount}) · '
                  'Livres: ${sc.territoryStats.unassignedCount}',
                  style: pw.TextStyle(
                    fontSize: 8.4,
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

          // Bloco 8: Pastoreio & Pendências Imediatas (Apenas PR > 60h/mês + Territórios não trabalhados no período)
          if (sc.missingLatestMonthPubs.isNotEmpty ||
              sc.inactivePublishersList.isNotEmpty ||
              sc.unworkedTerritoriesInPeriodCount > 0 ||
              sc.alerts.isNotEmpty) ...[
            pw.SizedBox(height: 10),
            pw.Text(
              '8. PASTOREIO, PIONEIROS (>60h/mês) E TERRITÓRIOS SEM TRABALHO NO PERÍODO',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              '• Territórios sem trabalho no período (${sc.startMonthKey ?? '-'} a ${sc.endMonthKey ?? '-'}): '
              '${sc.unworkedTerritoriesInPeriodCount} de ${sc.territoryStats.activeCards} cartões ($unworkedPeriodPct%).',
              style: pw.TextStyle(
                fontSize: 8.2,
                fontWeight: pw.FontWeight.bold,
                color: sc.unworkedTerritoriesInPeriodCount > 0 ? amber : teal,
              ),
            ),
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
