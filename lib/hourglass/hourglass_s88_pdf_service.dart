import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../official_docs/official_doc_fonts.dart';
import 'hourglass_models.dart';

/// Dados mensais consolidados de um mês no formulário oficial S-88.
class HourglassS88MonthEntry {
  final String monthKey;
  final String monthName;
  final int meetingsCount;
  final int totalAttendance;
  final int? totalNativos;
  final double weeklyAvgTotal;
  final double? weeklyAvgNativos;

  const HourglassS88MonthEntry({
    required this.monthKey,
    required this.monthName,
    required this.meetingsCount,
    required this.totalAttendance,
    this.totalNativos,
    required this.weeklyAvgTotal,
    this.weeklyAvgNativos,
  });

  bool get hasData =>
      meetingsCount > 0 || totalAttendance > 0 || weeklyAvgTotal > 0;
}

/// Tabela completa de 12 meses (`Setembro` a `Agosto`) de um Ano de Serviço no S-88.
class HourglassS88YearTableData {
  final int serviceYear;
  final List<HourglassS88MonthEntry> months;
  final double? monthlyAvgTotal;
  final double? monthlyAvgNativos;
  final int reportedMonthsCount;

  const HourglassS88YearTableData({
    required this.serviceYear,
    required this.months,
    this.monthlyAvgTotal,
    this.monthlyAvgNativos,
    this.reportedMonthsCount = 0,
  });

  String get shortSpanLabel => '${serviceYear - 1}/$serviceYear';
}

/// Gerador oficial do formulário **S-88-T 12/18**
/// (`REGISTRO DA ASSISTÊNCIA ÀS REUNIÕES CONGREGACIONAIS`)
/// com dois anos de serviço lado a lado (Setembro a Agosto), exibição combinada
/// `T: <total> / N: <nativos>` nas colunas de Assistência Total e Média,
/// e filtro padrão para Ano de Serviço anterior + Ano de Serviço atual.
class HourglassS88PdfService {
  HourglassS88PdfService._();

  static const List<String> serviceYearMonthNamesPt = [
    'Setembro',
    'Outubro',
    'Novembro',
    'Dezembro',
    'Janeiro',
    'Fevereiro',
    'Março',
    'Abril',
    'Maio',
    'Junho',
    'Julho',
    'Agosto',
  ];

  /// Retorna `T: <total> / N: <nativos>` (ou `T: <total>` quando não há registro de Nativos).
  static String formatTotalAndNatives(int total, int? nativos) {
    if (nativos == null) return 'T: $total';
    return 'T: $total / N: $nativos';
  }

  /// Formata médias combinadas com barra: `Ex: T: 35 / N: 17` (com 1 decimal quando fracionário).
  static String formatAvgTotalAndNatives(double totalAvg, double? nativosAvg) {
    final tStr = _fmtNum(totalAvg);
    if (nativosAvg == null) return 'T: $tStr';
    return 'T: $tStr / N: ${_fmtNum(nativosAvg)}';
  }

  static String _fmtNum(double v) {
    if ((v - v.roundToDouble()).abs() < 0.05) {
      return v.round().toString();
    }
    return v.toStringAsFixed(1).replaceAll('.', ',');
  }

  /// Calcula as somas semanais e totais de Nativos a partir do breakdown por canal
  /// (`Salão + Zoom + WhatsApp`) ou do campo `mwNativosWeeks` / `mwNativosAvg`.
  static ({int? totalNativos, double? avgNativos}) _resolveNativos(
    HourglassAttendanceRow row, {
    required bool isWeekend,
    required int meetingsCount,
  }) {
    final ch = row.channels;
    final s88Weeks = isWeekend ? row.weWeeks : row.mwWeeks;
    final sideHasWeeks = s88Weeks.any((e) => e != null && e > 0);
    final directWeeks = isWeekend ? ch.weNativosWeeks : ch.mwNativosWeeks;
    final hallWeeks = isWeekend ? ch.weHallNativosWeeks : ch.mwHallNativosWeeks;
    final zoomWeeks = isWeekend ? ch.weZoomNativosWeeks : ch.mwZoomNativosWeeks;
    final waWeeks = isWeekend
        ? ch.weWhatsappNativosWeeks
        : ch.mwWhatsappNativosWeeks;

    var weekSum = 0;
    var weekCount = 0;
    for (var i = 0; i < 5; i++) {
      if (sideHasWeeks &&
          (i >= s88Weeks.length || s88Weeks[i] == null || s88Weeks[i]! <= 0)) {
        continue;
      }
      final h = hallWeeks[i];
      final z = zoomWeeks[i];
      final w = waWeeks[i];
      if (h != null || z != null || w != null) {
        final combined = (h ?? 0) + (z ?? 0) + (w ?? 0);
        weekSum += combined;
        weekCount++;
      } else if (directWeeks[i] != null) {
        weekSum += directWeeks[i]!;
        weekCount++;
      }
    }
    if (weekCount > 0) {
      final denom = (meetingsCount > 0 && weekCount > meetingsCount)
          ? meetingsCount
          : weekCount;
      return (totalNativos: weekSum, avgNativos: weekSum / denom);
    }

    final scalarNat = isWeekend ? ch.weNativosAvg : ch.mwNativosAvg;
    if (scalarNat != null) {
      final estTot = meetingsCount > 0
          ? (scalarNat * meetingsCount).round()
          : scalarNat.round();
      return (totalNativos: estTot, avgNativos: scalarNat);
    }

    // Fallback se houver escalares por canal sem lista semanal
    final hSc = isWeekend ? ch.weHallNativos : ch.mwHallNativos;
    final zSc = isWeekend ? ch.weZoomNativos : ch.mwZoomNativos;
    final wSc = isWeekend ? ch.weWhatsappNativos : ch.mwWhatsappNativos;
    if (hSc != null || zSc != null || wSc != null) {
      final sumAvg = ((hSc ?? 0) + (zSc ?? 0) + (wSc ?? 0)).toDouble();
      final estTot = meetingsCount > 0
          ? (sumAvg * meetingsCount).round()
          : sumAvg.round();
      return (totalNativos: estTot, avgNativos: sumAvg);
    }
    return (totalNativos: null, avgNativos: null);
  }

  /// Monta os 12 meses (`Setembro`..`Agosto`) de um [serviceYear] para Quinta ou Sábado.
  static HourglassS88YearTableData buildYearTable(
    HourglassWorkspace ws, {
    required int serviceYear,
    required bool isWeekend,
  }) {
    final rowByMonth = <String, HourglassAttendanceRow>{
      for (final r in ws.primaryAttendanceRows) r.month: r,
    };
    final monthKeys = HourglassWorkspace.monthKeysForServiceYear(serviceYear);
    final entries = <HourglassS88MonthEntry>[];

    double weeklyAvgSum = 0;
    int reportedMonths = 0;
    double nativosAvgSum = 0;
    int nativosMonths = 0;

    for (var i = 0; i < 12; i++) {
      final mk = monthKeys[i];
      final mName = serviceYearMonthNamesPt[i];
      final row = rowByMonth[mk];
      if (row == null) {
        entries.add(
          HourglassS88MonthEntry(
            monthKey: mk,
            monthName: mName,
            meetingsCount: 0,
            totalAttendance: 0,
            totalNativos: null,
            weeklyAvgTotal: 0,
            weeklyAvgNativos: null,
          ),
        );
        continue;
      }

      final weeks = isWeekend ? row.weWeeks : row.mwWeeks;
      final nonNullWeeks = weeks.whereType<int>().toList();
      final rawCount = isWeekend ? row.weCount : row.mwCount;
      final effCount = rawCount > 0 ? rawCount : nonNullWeeks.length;

      final rawTotal = isWeekend ? row.weTotal : row.mwTotal;
      final weekSum = nonNullWeeks.fold<int>(0, (s, v) => s + v);
      final rawAvg = isWeekend ? row.weAvg : row.mwAvg;

      final effTotal = rawTotal > 0
          ? rawTotal
          : (weekSum > 0
                ? weekSum
                : (rawAvg > 0 && effCount > 0
                      ? (rawAvg * effCount).round()
                      : 0));
      final effAvg = rawAvg > 0
          ? rawAvg
          : (effCount > 0 && effTotal > 0 ? effTotal / effCount : 0.0);

      final hasMeetingData = effCount > 0 || effTotal > 0 || effAvg > 0;
      if (!hasMeetingData) {
        entries.add(
          HourglassS88MonthEntry(
            monthKey: mk,
            monthName: mName,
            meetingsCount: 0,
            totalAttendance: 0,
            totalNativos: null,
            weeklyAvgTotal: 0,
            weeklyAvgNativos: null,
          ),
        );
        continue;
      }

      final effMeetingsForDiv = effCount > 0 ? effCount : 1;
      final nat = _resolveNativos(
        row,
        isWeekend: isWeekend,
        meetingsCount: effMeetingsForDiv,
      );

      weeklyAvgSum += effAvg;
      reportedMonths++;
      if (nat.avgNativos != null) {
        nativosAvgSum += nat.avgNativos!;
        nativosMonths++;
      }

      entries.add(
        HourglassS88MonthEntry(
          monthKey: mk,
          monthName: mName,
          meetingsCount: effCount,
          totalAttendance: effTotal,
          totalNativos: nat.totalNativos,
          weeklyAvgTotal: effAvg,
          weeklyAvgNativos: nat.avgNativos,
        ),
      );
    }

    return HourglassS88YearTableData(
      serviceYear: serviceYear,
      months: entries,
      reportedMonthsCount: reportedMonths,
      monthlyAvgTotal: reportedMonths > 0
          ? weeklyAvgSum / reportedMonths
          : null,
      monthlyAvgNativos: nativosMonths > 0
          ? nativosAvgSum / nativosMonths
          : null,
    );
  }

  /// Gera o PDF oficial **S-88-T 12/18** com Ano de Serviço anterior à esquerda
  /// e Ano de Serviço atual à direita (padrão automático baseado na data de referência).
  static Future<Uint8List> generateS88PdfBytes(
    HourglassWorkspace ws, {
    int? leftServiceYear,
    int? rightServiceYear,
    DateTime? referenceNow,
  }) async {
    final fonts = await OfficialDocFonts.loadPdfBundle('pt_serif');
    final sans = await OfficialDocFonts.loadPdfBundle('lato');

    final defaults = HourglassWorkspace.defaultS88ServiceYearPair(
      now: referenceNow,
    );
    final syLeft = leftServiceYear ?? defaults.$1;
    final syRight = rightServiceYear ?? defaults.$2;

    final mwLeft = buildYearTable(ws, serviceYear: syLeft, isWeekend: false);
    final mwRight = buildYearTable(ws, serviceYear: syRight, isWeekend: false);
    final weLeft = buildYearTable(ws, serviceYear: syLeft, isWeekend: true);
    final weRight = buildYearTable(ws, serviceYear: syRight, isWeekend: true);

    final rawName = ws.congregation.name.trim();
    final congDisplayName = rawName.isNotEmpty ? rawName : 'Ticuna';
    final congSuffix = ws.congregation.number > 0
        ? ' (${ws.congregation.number})'
        : '';

    final doc = pw.Document(
      title: 'S-88 Registro da Assistência às Reuniões — $congDisplayName',
      author: '$congDisplayName$congSuffix',
      theme: pw.ThemeData.withFont(
        base: fonts.base,
        bold: fonts.bold,
        italic: fonts.italic,
        boldItalic: fonts.boldItalic,
        fontFallback: [fonts.base, sans.base],
      ),
    );

    const black = PdfColors.black;
    const borderSide = pw.BorderSide(color: black, width: 0.75);
    final subtleHeaderBg = PdfColor.fromInt(0xFFF3F4F6);
    final subtleZebra = PdfColor.fromInt(0xFFFAFAFA);
    final summaryBg = PdfColor.fromInt(0xFFF1F5F9);

    pw.Widget cell(
      String text, {
      bool bold = false,
      double fontSize = 8.4,
      pw.Alignment alignment = pw.Alignment.centerLeft,
      pw.TextAlign textAlign = pw.TextAlign.left,
      pw.EdgeInsets padding = const pw.EdgeInsets.symmetric(
        horizontal: 4,
        vertical: 3.1,
      ),
      PdfColor? color,
    }) {
      return pw.Container(
        alignment: alignment,
        padding: padding,
        child: pw.Text(
          text,
          textAlign: textAlign,
          style: pw.TextStyle(
            font: bold ? fonts.bold : fonts.base,
            fontSize: fontSize,
            color: color ?? black,
          ),
        ),
      );
    }

    pw.Widget buildYearHalf(HourglassS88YearTableData data) {
      // Larguras exatas somando 267 pt por metade (2 x 267 = 534 pt <= 539 pt A4 útil)
      const colWidths = <int, pw.TableColumnWidth>{
        0: pw.FixedColumnWidth(54),
        1: pw.FixedColumnWidth(49),
        2: pw.FixedColumnWidth(82),
        3: pw.FixedColumnWidth(82),
      };

      final avgRowLabel = 'Assistência média por mês';
      final avgRowValue = data.monthlyAvgTotal != null
          ? formatAvgTotalAndNatives(
              data.monthlyAvgTotal!,
              data.monthlyAvgNativos,
            )
          : '';

      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Table(
            border: const pw.TableBorder(
              top: borderSide,
              left: borderSide,
              right: borderSide,
              bottom: borderSide,
              horizontalInside: pw.BorderSide(color: black, width: 0.55),
              verticalInside: pw.BorderSide(color: black, width: 0.55),
            ),
            columnWidths: colWidths,
            defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
            children: [
              pw.TableRow(
                decoration: pw.BoxDecoration(color: subtleHeaderBg),
                children: [
                  cell(
                    'Ano de serviço\n${data.serviceYear} (${data.shortSpanLabel})',
                    bold: true,
                    fontSize: 7.5,
                    alignment: pw.Alignment.centerLeft,
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 3.5,
                      vertical: 3.2,
                    ),
                  ),
                  cell(
                    'Quantidade\nde reuniões',
                    bold: true,
                    fontSize: 7.4,
                    alignment: pw.Alignment.center,
                    textAlign: pw.TextAlign.center,
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 2.5,
                      vertical: 3.2,
                    ),
                  ),
                  cell(
                    'Assistência\ntotal (T / N)',
                    bold: true,
                    fontSize: 7.4,
                    alignment: pw.Alignment.center,
                    textAlign: pw.TextAlign.center,
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 2.5,
                      vertical: 3.2,
                    ),
                  ),
                  cell(
                    'Assistência\nmédia por\nsemana',
                    bold: true,
                    fontSize: 7.4,
                    alignment: pw.Alignment.center,
                    textAlign: pw.TextAlign.center,
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 2.5,
                      vertical: 3.2,
                    ),
                  ),
                ],
              ),
              for (var i = 0; i < data.months.length; i++)
                () {
                  final m = data.months[i];
                  return pw.TableRow(
                    decoration: pw.BoxDecoration(
                      color: i.isOdd ? subtleZebra : PdfColors.white,
                    ),
                    children: [
                      cell(m.monthName, fontSize: 8.3),
                      cell(
                        m.hasData && m.meetingsCount > 0
                            ? '${m.meetingsCount}'
                            : '',
                        fontSize: 8.2,
                        alignment: pw.Alignment.center,
                        textAlign: pw.TextAlign.center,
                      ),
                      cell(
                        m.hasData
                            ? formatTotalAndNatives(
                                m.totalAttendance,
                                m.totalNativos,
                              )
                            : '',
                        fontSize: 7.3,
                        alignment: pw.Alignment.center,
                        textAlign: pw.TextAlign.center,
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 2.5,
                          vertical: 3.1,
                        ),
                      ),
                      cell(
                        m.hasData
                            ? formatAvgTotalAndNatives(
                                m.weeklyAvgTotal,
                                m.weeklyAvgNativos,
                              )
                            : '',
                        bold: m.hasData,
                        fontSize: 7.3,
                        alignment: pw.Alignment.center,
                        textAlign: pw.TextAlign.center,
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 2.5,
                          vertical: 3.1,
                        ),
                      ),
                    ],
                  );
                }(),
            ],
          ),
          // Linha de rodapé mesclada ("Assistência média por mês")
          pw.Container(
            decoration: pw.BoxDecoration(
              color: summaryBg,
              border: const pw.Border(
                left: borderSide,
                right: borderSide,
                bottom: borderSide,
              ),
            ),
            child: pw.Row(
              children: [
                pw.Container(
                  width: 54 + 49 + 82,
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4.5,
                  ),
                  alignment: pw.Alignment.centerRight,
                  decoration: const pw.BoxDecoration(
                    border: pw.Border(
                      right: pw.BorderSide(color: black, width: 0.55),
                    ),
                  ),
                  child: pw.Text(
                    avgRowLabel,
                    style: pw.TextStyle(
                      font: fonts.bold,
                      fontSize: 8.2,
                      color: black,
                    ),
                  ),
                ),
                pw.Container(
                  width: 82,
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 2.5,
                    vertical: 4.5,
                  ),
                  alignment: pw.Alignment.center,
                  child: pw.Text(
                    avgRowValue,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      font: fonts.bold,
                      fontSize: 7.3,
                      color: black,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    pw.Widget buildMeetingSection({
      required String title,
      required String dayLabel,
      required HourglassS88YearTableData left,
      required HourglassS88YearTableData right,
    }) {
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                title,
                style: pw.TextStyle(
                  font: fonts.bold,
                  fontSize: 11.2,
                  color: black,
                ),
              ),
              pw.Text(
                '$dayLabel  ·  Anos de serviço ${left.serviceYear} | ${right.serviceYear}',
                style: pw.TextStyle(
                  font: sans.base,
                  fontSize: 8.0,
                  color: PdfColor.fromInt(0xFF475569),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 4),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.SizedBox(width: 267, child: buildYearHalf(left)),
              pw.SizedBox(width: 267, child: buildYearHalf(right)),
            ],
          ),
        ],
      );
    }

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(28, 22, 28, 20),
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Center(
              child: pw.Text(
                'REGISTRO DA ASSISTÊNCIA ÀS REUNIÕES CONGREGACIONAIS',
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  font: fonts.bold,
                  fontSize: 13.0,
                  color: black,
                ),
              ),
            ),
            pw.SizedBox(height: 5),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'Congregação: $congDisplayName$congSuffix',
                  style: pw.TextStyle(
                    font: fonts.bold,
                    fontSize: 9.4,
                    color: black,
                  ),
                ),
                pw.Text(
                  'Período: Setembro a Agosto (AS $syLeft e AS $syRight)',
                  style: pw.TextStyle(
                    font: sans.base,
                    fontSize: 8.2,
                    color: PdfColor.fromInt(0xFF334155),
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 11),
            buildMeetingSection(
              title: 'Reunião do meio de semana',
              dayLabel: 'Quinta',
              left: mwLeft,
              right: mwRight,
            ),
            pw.SizedBox(height: 16),
            buildMeetingSection(
              title: 'Reunião do fim de semana',
              dayLabel: 'Sábado',
              left: weLeft,
              right: weRight,
            ),
            pw.Spacer(),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'S-88-T  12/18',
                  style: pw.TextStyle(
                    font: fonts.base,
                    fontSize: 7.4,
                    color: black,
                  ),
                ),
                pw.Text(
                  'Legenda: T = Assistência Total (S-88)   |   N = Apenas Nativos (Ticunas)',
                  style: pw.TextStyle(
                    font: sans.base,
                    fontSize: 7.4,
                    color: PdfColor.fromInt(0xFF475569),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    return doc.save();
  }
}
