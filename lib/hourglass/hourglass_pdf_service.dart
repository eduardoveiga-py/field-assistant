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
    final pubTagGroups = ws.buildPublisherTagGroups();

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
          if (pubTagGroups.isNotEmpty) ...[
            pw.Text(
              'EQUIPES & TAGS EXTRAS DOS PUBLICADORES',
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
                0: pw.FlexColumnWidth(1.2),
                1: pw.FixedColumnWidth(52),
                2: pw.FlexColumnWidth(3.2),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell(
                      'Etiqueta / Equipe',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell('Qtd.', bold: true, color: PdfColors.white),
                    _cell('Publicadores', bold: true, color: PdfColors.white),
                  ],
                ),
                for (var i = 0; i < pubTagGroups.length; i++)
                  () {
                    final entry = pubTagGroups.entries.elementAt(i);
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i.isOdd ? lightBg : PdfColors.white,
                      ),
                      children: [
                        _cell(entry.key, bold: true),
                        _cell('${entry.value.length}', bold: true),
                        _cell(entry.value.map((p) => p.fullName).join(', ')),
                      ],
                    );
                  }(),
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
    DateTime? startDate,
    DateTime? endDate,
    DateTime? referenceNow,
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final caladea = await OfficialDocFonts.loadPdfBundle('caladea');
    final sc = ws.buildCircuitOverseerSummary(
      monthsWindow: monthsWindow,
      startMonthKey: startMonthKey,
      endMonthKey: endMonthKey,
      startDate: startDate,
      endDate: endDate,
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

    String fmtAttNum(double? v) {
      if (v == null) return '—';
      return (v - v.roundToDouble()).abs() < 0.05
          ? v.round().toString()
          : v.toStringAsFixed(1);
    }

    String fmtNativeCell(double? avg, int nativeBase) {
      if (avg == null) return '—';
      if (nativeBase > 0) {
        return '${fmtAttNum(avg)} (${((avg / nativeBase) * 100).round()}%)';
      }
      return fmtAttNum(avg);
    }

    String fmtRemotePair(double? tot, double? nat) {
      if (tot == null && nat == null) return '—';
      return '${fmtAttNum(tot)} / ${fmtAttNum(nat)}';
    }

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
            pw.SizedBox(height: 2),
            pw.Text(
              'Obs.: As colunas Anterior e Atual exibem as MÉDIAS MENSAIS de cada período. No S-1 enviado a Betel, os Pioneiros Especiais (PE) entram na Base Ativa de publicadores, mas suas horas e estudos ficam contabilizados em separado.',
              style: pw.TextStyle(fontSize: 7.7, color: slate),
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
                  'Nota Demográfica Importante: A média mensal da base total S-1 passou de ${cmp.avgGrandActivePrevious.round()} para ${cmp.avgGrandActiveCurrent.round()} publicadores ativos (${deltaPctStr(cmp.avgGrandActiveCurrent, cmp.avgGrandActivePrevious)}). '
                  'Por isso, os indicadores abaixo comparam as médias proporcionais por publicador entre os períodos.',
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
                      'Indicador (Média mensal no período)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.8,
                      padding: tblPad,
                    ),
                    _cell(
                      cmp.previousPeriodSpanLabel.isNotEmpty
                          ? 'Média Ant. (${cmp.previousPeriodSpanLabel})'
                          : 'Período Anterior',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.7,
                      padding: tblPad,
                    ),
                    _cell(
                      cmp.currentPeriodSpanLabel.isNotEmpty
                          ? 'Média Atual (${cmp.currentPeriodSpanLabel})'
                          : 'Período Atual',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.7,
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
                      'Base Ativa (Média mensal · S-1 Total c/ PE)',
                      bold: true,
                      fontSize: 7.9,
                      padding: tblPad,
                    ),
                    _cell(
                      '${cmp.avgGrandActivePrevious.round()} pub. (${cmp.avgRosterActivePrevious.round()} cong. + ${cmp.avgSpecialCountPrevious.round()} PE)',
                      fontSize: 7.8,
                      padding: tblPad,
                    ),
                    _cell(
                      '${cmp.avgGrandActiveCurrent.round()} pub. (${cmp.avgRosterActiveCurrent.round()} cong. + ${cmp.avgSpecialCountCurrent.round()} PE)',
                      fontSize: 7.8,
                      padding: tblPad,
                    ),
                    _cell(
                      deltaPctStr(
                        cmp.avgGrandActiveCurrent,
                        cmp.avgGrandActivePrevious,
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
                      'Estudos Bíblicos por Publicador (Média Cong.)',
                      bold: true,
                      fontSize: 7.9,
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
                      'Média Horas / Pioneiro Regular (excl. PE)',
                      bold: true,
                      fontSize: 7.9,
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
                    decoration: pw.BoxDecoration(color: lightBg),
                    children: [
                      _cell(
                        'Pioneiros Especiais (Média mensal separada)',
                        bold: true,
                        fontSize: 7.9,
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
                      'Assistência Fim Sem. (% Base Total — Média)',
                      bold: true,
                      fontSize: 7.9,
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
                      'Média Mensal Bruta Cong. (Horas · Est. · Assist. FS)',
                      fontSize: 7.8,
                      padding: tblPad,
                    ),
                    _cell(
                      '${cmp.avgHoursPrevious.round()}h/m · ${cmp.avgStudiesPrevious.round()} est/m · ${cmp.avgWeAttendancePrevious.round()} pres/m',
                      fontSize: 7.6,
                      padding: tblPad,
                    ),
                    _cell(
                      '${cmp.avgHoursCurrent.round()}h/m · ${cmp.avgStudiesCurrent.round()} est/m · ${cmp.avgWeAttendanceCurrent.round()} pres/m',
                      fontSize: 7.6,
                      padding: tblPad,
                    ),
                    _cell('Média/mês (sem PE)', fontSize: 7.5, padding: tblPad),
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
                      'Publicadores (Qtd · Est.)',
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
                          '${m.pub.count} pub. · ${m.pub.studies} est',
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
                      '${(sc.recentTotals.fold<int>(0, (s, m) => s + m.pub.count) / s1Count).toStringAsFixed(1)} pub · ${(sc.recentTotals.fold<int>(0, (s, m) => s + m.pub.studies) / s1Count).toStringAsFixed(1)} est/m',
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
                      'Total Pub. S-1 (Cong + PE)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.5,
                      padding: tblPad,
                    ),
                    _cell(
                      'Congregação S-1 (Sem h/est PE)',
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
                    final s1TotalBase = m.grandRosterActiveCount > 0
                        ? m.grandRosterActiveCount
                        : sc.activePublishersCount;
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
                          m.spec.count > 0
                              ? '${m.grandTotalReportedCount}/$s1TotalBase (${m.congregationReportedCount}+${m.spec.count} PE)'
                              : '${m.grandTotalReportedCount}/$s1TotalBase',
                          fontSize: 7.3,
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
                          '${m.grandTotalHours.round()}h · ${m.grandTotalStudies} est (${m.grandTotalReportedCount}/$s1TotalBase)',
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
                      '${(sc.recentTotals.fold<int>(0, (s, m) => s + m.grandTotalReportedCount) / s1Count).toStringAsFixed(1)} pub/m',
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

          // Bloco 4: Assistência S-88 + Nativos (% cadastrados) + Canais Zoom e WhatsApp
          if (sc.recentAttendance.isNotEmpty) ...[
            pw.Text(
              '4. ASSISTÊNCIA ÀS REUNIÕES (S-88 TOTAL · APENAS NATIVOS · ZOOM E WHATSAPP)',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 2),
            pw.Text(
              'Obs.: Total (% sobre Base Ativa mensal) · Apenas Nativos (% sobre ${sc.nativeTotalCount} nativos Ticunas cadastrados). '
              'Retenção MS÷FS: ${sc.midweekToWeekendRetentionPct != null ? '${sc.midweekToWeekendRetentionPct!.round()}%' : '—'} · '
              'Visitantes/Estudantes est. FS (acima da base): ${sc.estimatedNonPublisherWeekendVisitors != null ? '${sc.estimatedNonPublisherWeekendVisitors! >= 0 ? '+' : ''}${sc.estimatedNonPublisherWeekendVisitors!.round()}' : '—'}.',
              style: pw.TextStyle(fontSize: 7.5, color: slate),
            ),
            pw.SizedBox(height: 4),
            () {
              final mwBases = [
                for (final a in sc.recentAttendance)
                  if ((attByMonth[a.month] ?? sc.activePublishersCount) > 0 &&
                      a.mwAvg > 0)
                    (a.mwAvg /
                            (attByMonth[a.month] ?? sc.activePublishersCount)) *
                        100.0,
              ];
              final weBases = [
                for (final a in sc.recentAttendance)
                  if ((attByMonth[a.month] ?? sc.activePublishersCount) > 0 &&
                      a.weAvg > 0)
                    (a.weAvg /
                            (attByMonth[a.month] ?? sc.activePublishersCount)) *
                        100.0,
              ];
              final avgMwBasePct = mwBases.isNotEmpty
                  ? (mwBases.reduce((a, b) => a + b) / mwBases.length).round()
                  : null;
              final avgWeBasePct = weBases.isNotEmpty
                  ? (weBases.reduce((a, b) => a + b) / weBases.length).round()
                  : null;
              var periodPeak = 0;
              var periodPeakLabel = '—';
              for (final a in sc.recentAttendance) {
                for (final v in a.mwWeeks) {
                  if (v != null && v > periodPeak) {
                    periodPeak = v;
                    periodPeakLabel = '$v (${a.month})';
                  }
                }
                for (final v in a.weWeeks) {
                  if (v != null && v > periodPeak) {
                    periodPeak = v;
                    periodPeakLabel = '$v (${a.month})';
                  }
                }
                final fallbackPeak = math.max(a.mwAvg.round(), a.weAvg.round());
                if (fallbackPeak > periodPeak) {
                  periodPeak = fallbackPeak;
                  periodPeakLabel = '$fallbackPeak (${a.month})';
                }
              }
              return pw.Table(
                border: pw.TableBorder.all(color: border, width: 0.6),
                columnWidths: const {
                  0: pw.FixedColumnWidth(43),
                  1: pw.FlexColumnWidth(0.70),
                  2: pw.FlexColumnWidth(1.0),
                  3: pw.FlexColumnWidth(1.0),
                  4: pw.FlexColumnWidth(0.95),
                  5: pw.FlexColumnWidth(0.95),
                  6: pw.FlexColumnWidth(0.75),
                },
                children: [
                  pw.TableRow(
                    decoration: pw.BoxDecoration(color: navy),
                    children: [
                      _cell(
                        'Mês',
                        bold: true,
                        color: PdfColors.white,
                        fontSize: 7.4,
                        padding: tblPad,
                      ),
                      _cell(
                        'Base (Tot/Nat)',
                        bold: true,
                        color: PdfColors.white,
                        fontSize: 7.3,
                        padding: tblPad,
                      ),
                      _cell(
                        'Total MS (% Base)',
                        bold: true,
                        color: PdfColors.white,
                        fontSize: 7.3,
                        padding: tblPad,
                      ),
                      _cell(
                        'Total FS (% Base)',
                        bold: true,
                        color: PdfColors.white,
                        fontSize: 7.3,
                        padding: tblPad,
                      ),
                      _cell(
                        'Nativos MS (% Nat.)',
                        bold: true,
                        color: PdfColors.white,
                        fontSize: 7.3,
                        padding: tblPad,
                      ),
                      _cell(
                        'Nativos FS (% Nat.)',
                        bold: true,
                        color: PdfColors.white,
                        fontSize: 7.3,
                        padding: tblPad,
                      ),
                      _cell(
                        'Pico',
                        bold: true,
                        color: PdfColors.white,
                        fontSize: 7.3,
                        padding: tblPad,
                      ),
                    ],
                  ),
                  for (var i = 0; i < sc.recentAttendance.length; i++)
                    () {
                      final a = sc.recentAttendance[i];
                      final ch = a.channels;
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
                          monthPeakWhere = 'MS';
                        }
                      }
                      for (final v in a.weWeeks) {
                        if (v != null && v > monthPeak) {
                          monthPeak = v;
                          monthPeakWhere = 'FS';
                        }
                      }
                      if (monthPeak == 0) {
                        monthPeak = math.max(a.weAvg.round(), a.mwAvg.round());
                        monthPeakWhere = a.weAvg >= a.mwAvg ? 'FS' : 'MS';
                      }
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
                            base > 0 ? '$base / ${sc.nativeTotalCount}' : '—',
                            fontSize: 7.3,
                            padding: tblPad,
                          ),
                          _cell(
                            '${a.mwAvg.round()} (${a.mwCount}r)${base > 0 ? ' · $mwPct%' : ''}',
                            fontSize: 7.3,
                            padding: tblPad,
                          ),
                          _cell(
                            '${a.weAvg.round()} (${a.weCount}r)${base > 0 ? ' · $wePct%' : ''}',
                            bold: true,
                            fontSize: 7.3,
                            padding: tblPad,
                          ),
                          _cell(
                            fmtNativeCell(ch.mwNativosAvg, sc.nativeTotalCount),
                            fontSize: 7.3,
                            padding: tblPad,
                          ),
                          _cell(
                            fmtNativeCell(ch.weNativosAvg, sc.nativeTotalCount),
                            bold: ch.weNativosAvg != null,
                            fontSize: 7.3,
                            padding: tblPad,
                          ),
                          _cell(
                            monthPeak > 0
                                ? '$monthPeak ($monthPeakWhere)'
                                : '—',
                            fontSize: 7.3,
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
                      _cell(
                        'MÉDIA',
                        bold: true,
                        fontSize: 7.3,
                        padding: tblPad,
                      ),
                      _cell(
                        '${sc.activePublishersCount} / ${sc.nativeTotalCount}',
                        bold: true,
                        fontSize: 7.2,
                        padding: tblPad,
                      ),
                      _cell(
                        '${fmtAttNum(sc.avgMidweekAttendance)}${avgMwBasePct != null ? ' · $avgMwBasePct%' : ''}',
                        bold: true,
                        fontSize: 7.2,
                        padding: tblPad,
                      ),
                      _cell(
                        '${fmtAttNum(sc.avgWeekendAttendance)}${avgWeBasePct != null ? ' · $avgWeBasePct%' : ''}',
                        bold: true,
                        fontSize: 7.2,
                        padding: tblPad,
                      ),
                      _cell(
                        fmtNativeCell(
                          sc.avgNativeMidweekAttendance,
                          sc.nativeTotalCount,
                        ),
                        bold: true,
                        fontSize: 7.2,
                        padding: tblPad,
                      ),
                      _cell(
                        fmtNativeCell(
                          sc.avgNativeWeekendAttendance,
                          sc.nativeTotalCount,
                        ),
                        bold: true,
                        fontSize: 7.2,
                        padding: tblPad,
                      ),
                      _cell(
                        periodPeakLabel,
                        bold: true,
                        fontSize: 7.1,
                        padding: tblPad,
                      ),
                    ],
                  ),
                ],
              );
            }(),
            pw.SizedBox(height: 6),
            pw.Text(
              '4B. Canais Remotos Extras — Zoom & WhatsApp (Médias Mensais: Total / Apenas Nativos)',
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
                0: pw.FixedColumnWidth(43),
                1: pw.FlexColumnWidth(1.0),
                2: pw.FlexColumnWidth(1.0),
                3: pw.FlexColumnWidth(1.0),
                4: pw.FlexColumnWidth(1.0),
                5: pw.FlexColumnWidth(1.15),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: slate),
                  children: [
                    _cell(
                      'Mês',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.3,
                      padding: tblPad,
                    ),
                    _cell(
                      'Zoom MS (Tot/Nat)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.3,
                      padding: tblPad,
                    ),
                    _cell(
                      'Zoom FS (Tot/Nat)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.3,
                      padding: tblPad,
                    ),
                    _cell(
                      'WhatsApp MS (Tot/Nat)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.3,
                      padding: tblPad,
                    ),
                    _cell(
                      'WhatsApp FS (Tot/Nat)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.3,
                      padding: tblPad,
                    ),
                    _cell(
                      'Remoto FS (% S-88)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.3,
                      padding: tblPad,
                    ),
                  ],
                ),
                for (var i = 0; i < sc.recentAttendance.length; i++)
                  () {
                    final a = sc.recentAttendance[i];
                    final ch = a.channels;
                    final remTot = ch.weRemoteTotalAvg;
                    final remNat = ch.weRemoteNativosAvg;
                    final remShare = (remTot != null && a.weAvg > 0)
                        ? '${((remTot / a.weAvg) * 100).round()}%'
                        : null;
                    final remCell = remTot != null
                        ? '${fmtAttNum(remTot)} (${fmtAttNum(remNat)} Nat.)${remShare != null ? ' · $remShare' : ''}'
                        : '—';
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i.isOdd ? lightBg : PdfColors.white,
                      ),
                      children: [
                        _cell(
                          a.month,
                          bold: true,
                          fontSize: 7.3,
                          padding: tblPad,
                        ),
                        _cell(
                          fmtRemotePair(ch.mwZoomTotalAvg, ch.mwZoomNativosAvg),
                          fontSize: 7.3,
                          padding: tblPad,
                        ),
                        _cell(
                          fmtRemotePair(ch.weZoomTotalAvg, ch.weZoomNativosAvg),
                          fontSize: 7.3,
                          padding: tblPad,
                        ),
                        _cell(
                          fmtRemotePair(
                            ch.mwWhatsappTotalAvg,
                            ch.mwWhatsappNativosAvg,
                          ),
                          fontSize: 7.3,
                          padding: tblPad,
                        ),
                        _cell(
                          fmtRemotePair(
                            ch.weWhatsappTotalAvg,
                            ch.weWhatsappNativosAvg,
                          ),
                          fontSize: 7.3,
                          padding: tblPad,
                        ),
                        _cell(remCell, fontSize: 7.2, padding: tblPad),
                      ],
                    );
                  }(),
                pw.TableRow(
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromInt(0xFFE2E8F0),
                  ),
                  children: [
                    _cell('MÉDIA', bold: true, fontSize: 7.2, padding: tblPad),
                    _cell(
                      fmtRemotePair(
                        sc.avgZoomMidweekTotal,
                        sc.avgZoomMidweekNativos,
                      ),
                      bold: true,
                      fontSize: 7.2,
                      padding: tblPad,
                    ),
                    _cell(
                      fmtRemotePair(
                        sc.avgZoomWeekendTotal,
                        sc.avgZoomWeekendNativos,
                      ),
                      bold: true,
                      fontSize: 7.2,
                      padding: tblPad,
                    ),
                    _cell(
                      fmtRemotePair(
                        sc.avgWhatsappMidweekTotal,
                        sc.avgWhatsappMidweekNativos,
                      ),
                      bold: true,
                      fontSize: 7.2,
                      padding: tblPad,
                    ),
                    _cell(
                      fmtRemotePair(
                        sc.avgWhatsappWeekendTotal,
                        sc.avgWhatsappWeekendNativos,
                      ),
                      bold: true,
                      fontSize: 7.2,
                      padding: tblPad,
                    ),
                    _cell(
                      sc.avgRemoteWeekendTotal != null
                          ? '${fmtAttNum(sc.avgRemoteWeekendTotal)} (${fmtAttNum(sc.avgRemoteWeekendNativos)} Nat.)${sc.remoteWeekendSharePctOfS88 != null ? ' · ${sc.remoteWeekendSharePctOfS88!.round()}%' : ''}'
                          : '—',
                      bold: true,
                      fontSize: 7.1,
                      padding: tblPad,
                    ),
                  ],
                ),
              ],
            ),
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
            pw.SizedBox(height: 2),
            pw.Text(
              'Obs.: "Horas + Créd." soma abono de horas apenas para avaliar o alvo anual e alertas (>60h/mês); créditos NÃO entram nos totais gerais S-1. '
              '"Est. (Tot./Méd.)" mostra total de estudos / média mensal no Ano de Serviço (ex.: 73/24.3).',
              style: pw.TextStyle(fontSize: 7.4, color: slate),
            ),
            pw.SizedBox(height: 4),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              columnWidths: const {
                0: pw.FlexColumnWidth(1.65),
                1: pw.FixedColumnWidth(36),
                2: pw.FlexColumnWidth(1.15),
                3: pw.FlexColumnWidth(0.78),
                4: pw.FlexColumnWidth(0.75),
                5: pw.FlexColumnWidth(0.88),
                6: pw.FlexColumnWidth(0.98),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell(
                      'Pioneiro',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.5,
                      padding: tblPad,
                    ),
                    _cell(
                      'Meses',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.4,
                      padding: tblPad,
                    ),
                    _cell(
                      'Horas + Créd.',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.4,
                      padding: tblPad,
                    ),
                    _cell(
                      'Ritmo Esp.',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.4,
                      padding: tblPad,
                    ),
                    _cell(
                      'Saldo',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.4,
                      padding: tblPad,
                    ),
                    _cell(
                      'Falta/mês',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.4,
                      padding: tblPad,
                    ),
                    _cell(
                      'Est. (Tot./Méd.)',
                      bold: true,
                      color: PdfColors.white,
                      fontSize: 7.4,
                      padding: tblPad,
                    ),
                  ],
                ),
                for (var i = 0; i < sc.pioneerPacing.length; i++)
                  () {
                    final p = sc.pioneerPacing[i];
                    final behind = p.varianceFromPace < -5;
                    final hrsLabel = p.creditHours > 0
                        ? '${p.loggedHours.toStringAsFixed(0)}+${p.creditHours.toStringAsFixed(0)}cr/${p.annualQuota.toStringAsFixed(0)}h'
                        : '${p.totalHours.toStringAsFixed(0)}/${p.annualQuota.toStringAsFixed(0)}h';
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i.isOdd ? lightBg : PdfColors.white,
                      ),
                      children: [
                        _cell(
                          '${p.publisher.fullName}${p.publisher.isSpecialPioneer ? ' (PE)' : ''}',
                          bold: true,
                          fontSize: 7.5,
                          padding: tblPad,
                        ),
                        _cell(
                          '${p.monthsReported}',
                          fontSize: 7.5,
                          padding: tblPad,
                        ),
                        _cell(hrsLabel, fontSize: 7.4, padding: tblPad),
                        _cell(
                          '${p.expectedPaceHours.toStringAsFixed(0)}h',
                          fontSize: 7.5,
                          padding: tblPad,
                        ),
                        _cell(
                          '${p.varianceFromPace >= 0 ? '+' : ''}${p.varianceFromPace.toStringAsFixed(0)}h',
                          bold: true,
                          color: behind ? crimson : teal,
                          fontSize: 7.5,
                          padding: tblPad,
                        ),
                        _cell(
                          p.remainingMonthsInSy > 0
                              ? '${p.requiredMonthlyHoursRemaining.toStringAsFixed(0)}h/mês'
                              : '${p.remainingAnnualHours.toStringAsFixed(0)}h',
                          fontSize: 7.4,
                          padding: tblPad,
                        ),
                        _cell(
                          '${p.totalStudies}/${p.avgStudiesPerMonth.toStringAsFixed(1)}',
                          bold: true,
                          fontSize: 7.5,
                          padding: tblPad,
                        ),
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
                        _cell(
                          '${g.overseerName} / ${g.assistantName == '—' ? 'Sem ajudante' : g.assistantName}',
                        ),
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
          if (sc.publisherTagGroups.isNotEmpty) ...[
            pw.Text(
              '6B. EQUIPES & TAGS EXTRAS DOS PUBLICADORES',
              style: pw.TextStyle(
                fontSize: 9.0,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Table(
              border: pw.TableBorder.all(color: border, width: 0.6),
              columnWidths: const {
                0: pw.FlexColumnWidth(1.2),
                1: pw.FixedColumnWidth(46),
                2: pw.FlexColumnWidth(3.4),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: navy),
                  children: [
                    _cell(
                      'Etiqueta / Equipe',
                      bold: true,
                      color: PdfColors.white,
                    ),
                    _cell('Qtd.', bold: true, color: PdfColors.white),
                    _cell('Integrantes', bold: true, color: PdfColors.white),
                  ],
                ),
                for (var i = 0; i < sc.publisherTagGroups.length; i++)
                  () {
                    final entry = sc.publisherTagGroups.entries.elementAt(i);
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i.isOdd ? lightBg : PdfColors.white,
                      ),
                      children: [
                        _cell(entry.key, bold: true),
                        _cell('${entry.value.length}', bold: true),
                        _cell(
                          entry.value
                              .map((p) {
                                final group = ws.groupOfPublisher(p);
                                return group != null
                                    ? '${p.fullName} (${group.name})'
                                    : p.fullName;
                              })
                              .join(', '),
                        ),
                      ],
                    );
                  }(),
              ],
            ),
            pw.SizedBox(height: 10),
          ],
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

          if (sc.cityAddressStats != null) ...[
            pw.SizedBox(height: 10),
            pw.Text(
              '7B. ENDEREÇOS DA CIDADE — CENSO, BUSCA E CONTABILIDADE MENSAL',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
            pw.SizedBox(height: 3),
            () {
              final cs = sc.cityAddressStats!;
              final rows = cs.monthlyRows.take(12).toList();
              final cardHighlights = cs.topCityCards
                  .where((c) => c.newInPeriodCount > 0)
                  .take(6)
                  .map((c) => '${c.territory.number} (+${c.newInPeriodCount})')
                  .join(', ');
              return pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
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
                          'Cidade: ${cs.cityTotalAddresses} endereços em ${cs.cityCardsCount} cartões (${cs.cityActiveAddresses} ativos · ${cs.cityDncAddresses} DNC · ${cs.cityGeoAddresses} com GPS)',
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                            color: navy,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'Novos cadastrados nos cartões da Cidade — no período: +${cs.cityNewInPeriodCount} · mês atual (${cs.currentMonthKey}): +${cs.cityNewCurrentMonthCount} · base prévia: ${cs.cityBaselineUnDatedCount}.',
                          style: pw.TextStyle(
                            fontSize: 8.1,
                            fontWeight: pw.FontWeight.bold,
                            color: teal,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'Outras regiões/Comunidades: ${cs.otherRegionsTotalAddresses} endereços (+${cs.otherRegionsNewInPeriodCount} no período) · Total Congregação: ${cs.congregationTotalAddresses}.',
                          style: pw.TextStyle(fontSize: 7.8, color: slate),
                        ),
                        if (cardHighlights.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          pw.Text(
                            'Cartões da Cidade com novos achados no período: $cardHighlights',
                            style: const pw.TextStyle(fontSize: 7.8),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (rows.isNotEmpty) ...[
                    pw.SizedBox(height: 5),
                    pw.Table(
                      border: pw.TableBorder.all(color: border, width: 0.6),
                      columnWidths: const {
                        0: pw.FixedColumnWidth(50),
                        1: pw.FlexColumnWidth(1.0),
                        2: pw.FlexColumnWidth(1.0),
                        3: pw.FlexColumnWidth(1.0),
                        4: pw.FlexColumnWidth(1.0),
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
                              'Novos Cidade',
                              bold: true,
                              color: PdfColors.white,
                              fontSize: 7.4,
                              padding: tblPad,
                            ),
                            _cell(
                              'Novos Outras Reg.',
                              bold: true,
                              color: PdfColors.white,
                              fontSize: 7.4,
                              padding: tblPad,
                            ),
                            _cell(
                              'Total Novos Mês',
                              bold: true,
                              color: PdfColors.white,
                              fontSize: 7.4,
                              padding: tblPad,
                            ),
                            _cell(
                              'Acumulado Cidade',
                              bold: true,
                              color: PdfColors.white,
                              fontSize: 7.4,
                              padding: tblPad,
                            ),
                          ],
                        ),
                        for (var i = 0; i < rows.length; i++)
                          pw.TableRow(
                            decoration: pw.BoxDecoration(
                              color: i.isOdd ? lightBg : PdfColors.white,
                            ),
                            children: [
                              _cell(
                                rows[i].month,
                                bold: true,
                                fontSize: 7.4,
                                padding: tblPad,
                              ),
                              _cell(
                                '+${rows[i].cityNewCount}',
                                bold: rows[i].cityNewCount > 0,
                                color: rows[i].cityNewCount > 0 ? teal : slate,
                                fontSize: 7.4,
                                padding: tblPad,
                              ),
                              _cell(
                                '+${rows[i].otherNewCount}',
                                fontSize: 7.4,
                                padding: tblPad,
                              ),
                              _cell(
                                '+${rows[i].totalNewCount}',
                                bold: rows[i].totalNewCount > 0,
                                fontSize: 7.4,
                                padding: tblPad,
                              ),
                              _cell(
                                '${rows[i].cityCumulativeTotal}',
                                bold: true,
                                fontSize: 7.4,
                                padding: tblPad,
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ],
              );
            }(),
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
