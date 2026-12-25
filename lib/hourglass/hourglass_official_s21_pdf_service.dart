import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/date_utils.dart';
import '../official_docs/official_doc_fonts.dart';
import 'hourglass_models.dart';

enum S21ModalityKind {
  publishers('Publicadores'),
  auxiliaryPioneers('Pioneiros auxiliares'),
  regularPioneers('Pioneiros regulares'),
  specialPioneers('Pioneiros especiais');

  final String title;
  const S21ModalityKind(this.title);
}

class S21ModalityMonthRow {
  final String monthKey;
  final String monthLabel;
  final int brothersCount;
  final int studiesCount;
  final double hours;
  final int minutes;

  const S21ModalityMonthRow({
    required this.monthKey,
    required this.monthLabel,
    this.brothersCount = 0,
    this.studiesCount = 0,
    this.hours = 0,
    this.minutes = 0,
  });

  double get effectiveHours => minutes > 0 ? minutes / 60.0 : hours;
  double get avgHoursPerBrother =>
      brothersCount > 0 ? effectiveHours / brothersCount : 0;
  bool get hasActivity =>
      brothersCount > 0 || studiesCount > 0 || effectiveHours > 0;
}

class S21ModalityCardData {
  final S21ModalityKind kind;
  final int serviceYear;
  final String congregationLabel;
  final String groupLabel;
  final List<S21ModalityMonthRow> rows;

  const S21ModalityCardData({
    required this.kind,
    required this.serviceYear,
    required this.congregationLabel,
    required this.groupLabel,
    required this.rows,
  });

  List<S21ModalityMonthRow> get activeRows =>
      rows.where((r) => r.hasActivity).toList();

  double get avgBrothers => activeRows.isEmpty
      ? 0
      : activeRows.fold<int>(0, (s, r) => s + r.brothersCount) /
            activeRows.length;

  int get totalStudies => rows.fold<int>(0, (s, r) => s + r.studiesCount);
  double get avgStudiesPerMonth =>
      activeRows.isEmpty ? 0 : totalStudies / activeRows.length;
  double get totalHours => rows.fold<double>(0, (s, r) => s + r.effectiveHours);
  int get totalMinutes => rows.fold<int>(
    0,
    (s, r) => s + (r.minutes > 0 ? r.minutes : (r.hours * 60).round()),
  );
  double get avgHoursPerPersonMonth {
    final totalBroMonths = activeRows.fold<int>(
      0,
      (s, r) => s + r.brothersCount,
    );
    return totalBroMonths > 0 ? totalHours / totalBroMonths : 0;
  }
}

/// Gerador fiel ao formulário oficial **`S-21-T 11/23`**
/// ("REGISTRO DE PUBLICADOR DE CONGREGAÇÃO"), com **2 cartões por página A4**
/// (proporção preservada, grade e bordas alinhadas pixel-a-pixel).
class HourglassOfficialS21PdfService {
  HourglassOfficialS21PdfService._();

  static const List<String> _monthNamesPt = [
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

  /// Retorna os Anos de Serviço disponíveis nos totais mensais e relatórios S-21.
  static List<int> availableServiceYears(HourglassWorkspace ws) {
    final years = <int>{HourglassWorkspace.serviceYearOfDate(DateTime.now())};
    for (final m in ws.effectiveMonthlyTotals) {
      final sy = HourglassWorkspace.serviceYearForMonthKey(m.month);
      if (sy != null) years.add(sy);
    }
    for (final r in ws.reports) {
      final sy = HourglassWorkspace.serviceYearForMonthKey(r.yearMonthKey);
      if (sy != null) years.add(sy);
    }
    final list = years.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  /// Monta os dados consolidados dos cartões S-21 por modalidade para [serviceYear].
  static List<S21ModalityCardData> buildCardsData(
    HourglassWorkspace ws, {
    required int serviceYear,
    int? groupId,
    List<S21ModalityKind>? modalities,
  }) {
    final kinds = modalities ?? S21ModalityKind.values;
    final monthKeys = HourglassWorkspace.monthKeysForServiceYear(serviceYear);
    final congLabel = ws.congregation.name.trim().isNotEmpty
        ? '${ws.congregation.name}${ws.congregation.number > 0 ? ' (${ws.congregation.number})' : ''}'
        : 'Congregação';

    HourglassFsGroup? selectedGroup;
    Set<int>? groupMemberIds;
    if (groupId != null) {
      selectedGroup = ws.resolvedFsGroups
          .where((g) => g.id == groupId)
          .firstOrNull;
      if (selectedGroup != null) {
        groupMemberIds = {
          ...selectedGroup.memberIds,
          for (final p in ws.publishers)
            if (!p.isExplicitlyUngrouped && p.groupId == groupId) p.id,
        };
      }
    }
    final groupLabel = selectedGroup != null
        ? selectedGroup.name
        : 'Toda a Congregação';

    final monthlyByKey = {
      for (final m in ws.effectiveMonthlyTotals) m.month: m,
    };
    final pubById = ws.publishersById;

    S21ModalityMonthRow rowForFromTotals(
      S21ModalityKind kind,
      String mk,
      String label,
    ) {
      final t = monthlyByKey[mk];
      if (t == null) {
        return S21ModalityMonthRow(monthKey: mk, monthLabel: label);
      }
      final stat = switch (kind) {
        S21ModalityKind.publishers => t.pub,
        S21ModalityKind.auxiliaryPioneers => t.aux,
        S21ModalityKind.regularPioneers => t.reg,
        S21ModalityKind.specialPioneers => t.spec,
      };
      return S21ModalityMonthRow(
        monthKey: mk,
        monthLabel: label,
        brothersCount: stat.count,
        studiesCount: stat.studies,
        hours: stat.hours,
        minutes: stat.minutes,
      );
    }

    S21ModalityMonthRow rowForFromGroupReports(
      S21ModalityKind kind,
      String mk,
      String label,
    ) {
      final memberIds = groupMemberIds ?? const <int>{};
      var count = 0;
      var studies = 0;
      var minutes = 0;
      for (final r in ws.reports) {
        if (r.yearMonthKey != mk || !memberIds.contains(r.userId)) continue;
        final p = pubById[r.userId];
        final pLower = (r.pioneer ?? '').toLowerCase();
        final isSpec =
            pLower.contains('special') ||
            pLower.contains('especial') ||
            (p?.isSpecialPioneer ?? false);
        final isReg =
            !isSpec &&
            (pLower.contains('regular') ||
                (pLower.isEmpty && (p?.isRegularPioneer ?? false)));
        final isAux =
            !isSpec &&
            !isReg &&
            (pLower.contains('aux') ||
                pLower.contains('auxiliary') ||
                (pLower.isEmpty && (p?.isContinuousAuxPioneer ?? false)));
        final match = switch (kind) {
          S21ModalityKind.specialPioneers => isSpec,
          S21ModalityKind.regularPioneers => isReg,
          S21ModalityKind.auxiliaryPioneers => isAux,
          S21ModalityKind.publishers => !isSpec && !isReg && !isAux,
        };
        if (!match) continue;
        count++;
        studies += r.studies ?? 0;
        minutes += r.minutes;
      }
      return S21ModalityMonthRow(
        monthKey: mk,
        monthLabel: label,
        brothersCount: count,
        studiesCount: studies,
        minutes: minutes,
        hours: minutes / 60.0,
      );
    }

    return [
      for (final kind in kinds)
        S21ModalityCardData(
          kind: kind,
          serviceYear: serviceYear,
          congregationLabel: congLabel,
          groupLabel: groupLabel,
          rows: [
            for (var i = 0; i < monthKeys.length; i++)
              groupMemberIds != null
                  ? rowForFromGroupReports(kind, monthKeys[i], _monthNamesPt[i])
                  : rowForFromTotals(kind, monthKeys[i], _monthNamesPt[i]),
          ],
        ),
    ];
  }

  /// Agrupa publicadores por `familyId` para o seletor de família.
  static Map<int, ({String label, List<HourglassPublisher> members})>
  buildFamilyGroups(HourglassWorkspace ws) {
    final byFamily = <int, List<HourglassPublisher>>{};
    for (final p in ws.publishers) {
      final fid = p.familyId;
      if (fid == null || fid <= 0) continue;
      byFamily.putIfAbsent(fid, () => []).add(p);
    }
    final out = <int, ({String label, List<HourglassPublisher> members})>{};
    final keys = byFamily.keys.toList()..sort();
    for (final fid in keys) {
      final members = byFamily[fid]!
        ..sort((a, b) => a.fullName.compareTo(b.fullName));
      final surname = members
          .map((m) => m.lastname.trim())
          .firstWhere(
            (s) => s.isNotEmpty,
            orElse: () => members.first.firstname,
          );
      final label =
          'Família $surname (${members.map((m) => m.firstname.trim()).where((s) => s.isNotEmpty).join(', ')})';
      out[fid] = (label: label, members: members);
    }
    return out;
  }

  /// Gera PDF A4 fiel ao **`S-21-T 11/23`** com **2 cartões por página** (modalidades).
  static Future<Uint8List> generateOfficialS21PdfBytes(
    HourglassWorkspace ws, {
    required int serviceYear,
    int? groupId,
    List<S21ModalityKind>? modalities,
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final cards = buildCardsData(
      ws,
      serviceYear: serviceYear,
      groupId: groupId,
      modalities: modalities,
    );

    final widgets = [for (final c in cards) _buildSingleS21ModalityCard(c)];
    return _buildTwoUpA4Pdf(
      title: 'S-21-T — Modalidades (AS $serviceYear)',
      author: ws.congregation.name,
      fontBundle: sans,
      cards: widgets,
    );
  }

  /// Gera PDF A4 fiel ao **`S-21-T 11/23`** com **2 cartões por página** (individuais/família).
  static Future<Uint8List> generateIndividualS21PdfBytes(
    HourglassWorkspace ws, {
    required List<HourglassPublisher> publishers,
    required int serviceYear,
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final congLabel = ws.congregation.name.trim().isNotEmpty
        ? '${ws.congregation.name}${ws.congregation.number > 0 ? ' (${ws.congregation.number})' : ''}'
        : 'Congregação';
    final monthKeys = HourglassWorkspace.monthKeysForServiceYear(serviceYear);
    final reportsByPubMonth = <(int, String), HourglassReport>{};
    for (final r in ws.reports) {
      reportsByPubMonth[(r.userId, r.yearMonthKey)] = r;
    }

    final widgets = [
      for (final pub in publishers)
        _buildIndividualS21Card(
          pub: pub,
          serviceYear: serviceYear,
          congregationLabel: congLabel,
          groupLabel: ws.groupOfPublisher(pub)?.name ?? 'Sem grupo',
          monthKeys: monthKeys,
          reportsByPubMonth: reportsByPubMonth,
        ),
    ];
    return _buildTwoUpA4Pdf(
      title: 'S-21-T — Cartões Individuais (AS $serviceYear)',
      author: ws.congregation.name,
      fontBundle: sans,
      cards: widgets,
    );
  }

  static Future<Uint8List> _buildTwoUpA4Pdf({
    required String title,
    required String author,
    required OfficialPdfFontBundle fontBundle,
    required List<pw.Widget> cards,
  }) async {
    final pdf = pw.Document(
      title: title,
      author: author,
      theme: pw.ThemeData.withFont(
        base: fontBundle.base,
        bold: fontBundle.bold,
        italic: fontBundle.italic,
        boldItalic: fontBundle.boldItalic,
        fontFallback: [fontBundle.base, fontBundle.bold],
      ),
    );

    for (var i = 0; i < cards.length; i += 2) {
      final first = cards[i];
      final second = i + 1 < cards.length ? cards[i + 1] : null;
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.fromLTRB(24, 18, 24, 16),
          build: (_) => pw.Column(
            children: [
              pw.Expanded(child: first),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 6),
                child: pw.Divider(
                  color: PdfColors.grey400,
                  thickness: 0.6,
                  borderStyle: pw.BorderStyle.dashed,
                ),
              ),
              pw.Expanded(child: second ?? pw.SizedBox()),
            ],
          ),
        ),
      );
    }

    return pdf.save();
  }

  static pw.Widget _checkBox(bool checked, {double size = 7.4}) {
    return pw.Container(
      width: size,
      height: size,
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.black, width: 0.65),
      ),
      alignment: pw.Alignment.center,
      child: checked
          ? pw.Text(
              'X',
              style: pw.TextStyle(
                fontSize: size * 0.72,
                fontWeight: pw.FontWeight.bold,
              ),
            )
          : pw.SizedBox(),
    );
  }

  static String _fmtHours(double hours, int minutes) {
    final totalMin = minutes > 0 ? minutes : (hours * 60).round();
    if (totalMin <= 0) return '';
    final h = totalMin ~/ 60;
    final m = totalMin % 60;
    return m == 0 ? '$h' : '$h:${m.toString().padLeft(2, '0')}';
  }

  static pw.Widget _buildS21TableShell({
    required int serviceYear,
    required List<pw.TableRow> monthRows,
    required String totalHoursText,
    required String totalObsText,
  }) {
    const b = pw.BorderSide(color: PdfColors.black, width: 0.65);
    const pad = pw.EdgeInsets.symmetric(horizontal: 4, vertical: 2.8);
    pw.Widget hc(String text, {double fontSize = 7.4}) => pw.Container(
      alignment: pw.Alignment.center,
      padding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 3.5),
      child: pw.Text(
        text,
        textAlign: pw.TextAlign.center,
        style: pw.TextStyle(
          fontSize: fontSize,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.black,
        ),
      ),
    );

    const colWidths = <int, pw.TableColumnWidth>{
      0: pw.FlexColumnWidth(1.55),
      1: pw.FlexColumnWidth(1.25),
      2: pw.FlexColumnWidth(1.05),
      3: pw.FlexColumnWidth(1.05),
      4: pw.FlexColumnWidth(1.25),
      5: pw.FlexColumnWidth(3.10),
    };

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Table(
          border: const pw.TableBorder(
            top: b,
            bottom: b,
            left: b,
            right: b,
            horizontalInside: b,
            verticalInside: b,
          ),
          columnWidths: colWidths,
          children: [
            pw.TableRow(
              children: [
                hc('Ano de serviço\n$serviceYear'),
                hc('Participou\nno ministério', fontSize: 7.0),
                hc('Estudos\nbíblicos', fontSize: 7.0),
                hc('Pioneiro\nauxiliar', fontSize: 7.0),
                pw.Container(
                  alignment: pw.Alignment.center,
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 2.5,
                  ),
                  child: pw.Column(
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    children: [
                      pw.Text(
                        'Horas',
                        style: pw.TextStyle(
                          fontSize: 7.4,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        '(Se for pioneiro ou\nmissionário em campo)',
                        textAlign: pw.TextAlign.center,
                        style: const pw.TextStyle(fontSize: 5.5),
                      ),
                    ],
                  ),
                ),
                hc('Observações', fontSize: 7.5),
              ],
            ),
            ...monthRows,
          ],
        ),
        // Linha Total usando EXATAMENTE as mesmas larguras (Table -> alinhamento pixel-a-pixel!)
        pw.Table(
          columnWidths: colWidths,
          border: const pw.TableBorder(
            left: pw.BorderSide.none,
            right: pw.BorderSide.none,
            top: pw.BorderSide.none,
            bottom: pw.BorderSide.none,
            verticalInside: pw.BorderSide.none,
          ),
          children: [
            pw.TableRow(
              children: [
                pw.SizedBox(),
                pw.SizedBox(),
                pw.SizedBox(),
                pw.Container(
                  alignment: pw.Alignment.centerRight,
                  padding: const pw.EdgeInsets.only(right: 4, top: 3),
                  child: pw.Text(
                    'Total',
                    style: pw.TextStyle(
                      fontSize: 7.8,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
                pw.Container(
                  alignment: pw.Alignment.center,
                  padding: pad,
                  decoration: const pw.BoxDecoration(
                    border: pw.Border(left: b, right: b, bottom: b),
                  ),
                  child: pw.Text(
                    totalHoursText,
                    style: pw.TextStyle(
                      fontSize: 7.6,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
                pw.Container(
                  padding: pad,
                  decoration: const pw.BoxDecoration(
                    border: pw.Border(right: b, bottom: b),
                  ),
                  child: pw.Text(
                    totalObsText,
                    style: pw.TextStyle(
                      fontSize: 7.0,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  static pw.Widget _buildSingleS21ModalityCard(S21ModalityCardData card) {
    final isReg = card.kind == S21ModalityKind.regularPioneers;
    final isSpec = card.kind == S21ModalityKind.specialPioneers;
    final isAux = card.kind == S21ModalityKind.auxiliaryPioneers;
    final showHoursCol = isAux || isReg || isSpec;
    const pad = pw.EdgeInsets.symmetric(horizontal: 4, vertical: 2.8);

    final monthRows = [
      for (final r in card.rows)
        pw.TableRow(
          children: [
            pw.Padding(
              padding: pad,
              child: pw.Text(
                r.monthLabel,
                style: const pw.TextStyle(fontSize: 7.5),
              ),
            ),
            pw.Container(
              alignment: pw.Alignment.center,
              padding: pad,
              child: _checkBox(r.brothersCount > 0),
            ),
            pw.Container(
              alignment: pw.Alignment.center,
              padding: pad,
              child: pw.Text(
                r.hasActivity ? '${r.studiesCount}' : '',
                style: const pw.TextStyle(fontSize: 7.5),
              ),
            ),
            pw.Container(
              alignment: pw.Alignment.center,
              padding: pad,
              child: _checkBox(isAux && r.brothersCount > 0),
            ),
            pw.Container(
              alignment: pw.Alignment.center,
              padding: pad,
              child: pw.Text(
                showHoursCol && r.effectiveHours > 0
                    ? _fmtHours(r.hours, r.minutes)
                    : '',
                style: const pw.TextStyle(fontSize: 7.5),
              ),
            ),
            pw.Padding(
              padding: pad,
              child: pw.Text(
                r.hasActivity
                    ? [
                        switch (card.kind) {
                          S21ModalityKind.publishers =>
                            '${r.brothersCount} ${r.brothersCount == 1 ? 'publicador' : 'publicadores'}',
                          S21ModalityKind.auxiliaryPioneers =>
                            '${r.brothersCount} ${r.brothersCount == 1 ? 'pioneiro aux.' : 'pioneiros aux.'}',
                          S21ModalityKind.regularPioneers =>
                            '${r.brothersCount} ${r.brothersCount == 1 ? 'pioneiro reg.' : 'pioneiros reg.'}',
                          S21ModalityKind.specialPioneers =>
                            '${r.brothersCount} ${r.brothersCount == 1 ? 'pioneiro esp.' : 'pioneiros esp.'}',
                        },
                        if (showHoursCol && r.brothersCount > 0)
                          'méd ${r.avgHoursPerBrother.toStringAsFixed(1)}h/p',
                      ].join(' · ')
                    : '',
                style: const pw.TextStyle(fontSize: 6.9),
              ),
            ),
          ],
        ),
    ];

    final totalHoursText = showHoursCol && card.totalMinutes > 0
        ? _fmtHours(card.totalHours, card.totalMinutes)
        : '';
    final totalObsText =
        'Méd ${card.avgBrothers.toStringAsFixed(1)} irmãos · ${card.totalStudies} est. (méd ${card.avgStudiesPerMonth.toStringAsFixed(1)}/mês)${showHoursCol ? ' · ${card.avgHoursPerPersonMonth.toStringAsFixed(1)}h/p' : ''}';

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Center(
          child: pw.Text(
            'REGISTRO DE PUBLICADOR DE CONGREGAÇÃO',
            style: pw.TextStyle(
              fontSize: 10.6,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.black,
            ),
          ),
        ),
        pw.SizedBox(height: 1.5),
        pw.Center(
          child: pw.Text(
            'Congregação: ${card.congregationLabel} · Grupo: ${card.groupLabel}',
            style: const pw.TextStyle(fontSize: 7.0, color: PdfColors.grey800),
          ),
        ),
        pw.SizedBox(height: 5),
        pw.Row(
          children: [
            pw.Text(
              'Nome: ',
              style: pw.TextStyle(
                fontSize: 8.0,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Text(card.kind.title, style: const pw.TextStyle(fontSize: 8.0)),
          ],
        ),
        pw.SizedBox(height: 2.5),
        pw.Row(
          children: [
            pw.Expanded(
              flex: 6,
              child: pw.Text(
                'Data de nascimento:',
                style: pw.TextStyle(
                  fontSize: 7.6,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(false, size: 7.2),
                  pw.SizedBox(width: 3),
                  pw.Text(
                    'Masculino',
                    style: const pw.TextStyle(fontSize: 7.4),
                  ),
                ],
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(false, size: 7.2),
                  pw.SizedBox(width: 3),
                  pw.Text('Feminino', style: const pw.TextStyle(fontSize: 7.4)),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 2.5),
        pw.Row(
          children: [
            pw.Expanded(
              flex: 6,
              child: pw.Text(
                'Data de batismo:',
                style: pw.TextStyle(
                  fontSize: 7.6,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(false, size: 7.2),
                  pw.SizedBox(width: 3),
                  pw.Text(
                    'Outras ovelhas',
                    style: const pw.TextStyle(fontSize: 7.4),
                  ),
                ],
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(false, size: 7.2),
                  pw.SizedBox(width: 3),
                  pw.Text('Ungido', style: const pw.TextStyle(fontSize: 7.4)),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 3.5),
        pw.Row(
          children: [
            for (final item in [
              ('Ancião', false),
              ('Servo ministerial', false),
              ('Pioneiro regular', isReg),
              ('Pioneiro especial', isSpec),
              ('Missionário em campo', false),
            ])
              pw.Expanded(
                child: pw.Row(
                  children: [
                    _checkBox(item.$2, size: 7.0),
                    pw.SizedBox(width: 2.5),
                    pw.Expanded(
                      child: pw.Text(
                        item.$1,
                        maxLines: 1,
                        style: const pw.TextStyle(fontSize: 6.5),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        pw.SizedBox(height: 4),
        _buildS21TableShell(
          serviceYear: card.serviceYear,
          monthRows: monthRows,
          totalHoursText: totalHoursText,
          totalObsText: totalObsText,
        ),
        pw.Spacer(),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'S-21-T  11/23',
              style: const pw.TextStyle(fontSize: 6.8, color: PdfColors.black),
            ),
            pw.Text(
              '${card.congregationLabel} · ${card.groupLabel}',
              style: const pw.TextStyle(
                fontSize: 6.3,
                color: PdfColors.grey700,
              ),
            ),
          ],
        ),
      ],
    );
  }

  static pw.Widget _buildIndividualS21Card({
    required HourglassPublisher pub,
    required int serviceYear,
    required String congregationLabel,
    required String groupLabel,
    required List<String> monthKeys,
    required Map<(int, String), HourglassReport> reportsByPubMonth,
  }) {
    final sexLower = pub.sex.trim().toLowerCase();
    final isMale =
        sexLower == 'm' ||
        sexLower.startsWith('male') ||
        sexLower.startsWith('masc');
    final isFemale = sexLower == 'f' || sexLower.startsWith('fem');
    final hopeRaw = pub.raw['hope']?.toString().toLowerCase() ?? '';
    final isAnointed = hopeRaw.contains('anoint') || hopeRaw.contains('ungid');
    final birthBr = AppDateUtils.formatIsoToBr(pub.birth);
    final baptBr = AppDateUtils.formatIsoToBr(pub.baptism);
    final isMissionary =
        pub.status.toLowerCase().contains('mission') ||
        pub.tags.any((t) => t.toLowerCase().contains('mission'));
    const pad = pw.EdgeInsets.symmetric(horizontal: 4, vertical: 2.8);

    var totalMinutes = 0;
    var totalCreditMinutes = 0;
    var totalStudies = 0;
    var reportedMonths = 0;

    final monthRows = <pw.TableRow>[];
    for (var i = 0; i < monthKeys.length; i++) {
      final mk = monthKeys[i];
      final r = reportsByPubMonth[(pub.id, mk)];
      final pLower = (r?.pioneer ?? '').toLowerCase();
      final isAuxMonth =
          pLower.contains('aux') ||
          pLower.contains('auxiliary') ||
          (pLower.isEmpty && pub.isContinuousAuxPioneer);
      final isPioneerMonth =
          isAuxMonth ||
          pub.isRegularPioneer ||
          pub.isSpecialPioneer ||
          isMissionary ||
          pLower.contains('regular') ||
          pLower.contains('special') ||
          pLower.contains('especial');

      final rawCredit = r?.creditHours ?? 0;
      final creditMin = (rawCredit * 60).round();
      final studies = r?.studies ?? 0;
      final minutes = r?.minutes ?? 0;
      final participated =
          r != null &&
          (r.raw['participated'] == true ||
              minutes > 0 ||
              rawCredit > 0 ||
              studies > 0 ||
              r.reportedAt != null ||
              (r.remarks?.trim().isNotEmpty ?? false));
      if (participated) reportedMonths++;

      totalMinutes += minutes;
      totalCreditMinutes += creditMin;
      totalStudies += studies;

      final obsParts = <String>[
        if (rawCredit > 0) 'Crédito: ${_fmtHours(rawCredit, creditMin)}h',
        if (r?.remarks != null && r!.remarks!.trim().isNotEmpty)
          r.remarks!.trim(),
      ];

      monthRows.add(
        pw.TableRow(
          children: [
            pw.Padding(
              padding: pad,
              child: pw.Text(
                _monthNamesPt[i],
                style: const pw.TextStyle(fontSize: 7.5),
              ),
            ),
            pw.Container(
              alignment: pw.Alignment.center,
              padding: pad,
              child: _checkBox(participated),
            ),
            pw.Container(
              alignment: pw.Alignment.center,
              padding: pad,
              child: pw.Text(
                studies > 0 ? '$studies' : '',
                style: const pw.TextStyle(fontSize: 7.5),
              ),
            ),
            pw.Container(
              alignment: pw.Alignment.center,
              padding: pad,
              child: _checkBox(isAuxMonth && r != null),
            ),
            pw.Container(
              alignment: pw.Alignment.center,
              padding: pad,
              child: pw.Text(
                isPioneerMonth && minutes > 0 ? _fmtHours(0, minutes) : '',
                style: const pw.TextStyle(fontSize: 7.5),
              ),
            ),
            pw.Padding(
              padding: pad,
              child: pw.Text(
                obsParts.join(' · '),
                maxLines: 1,
                style: const pw.TextStyle(fontSize: 6.7),
              ),
            ),
          ],
        ),
      );
    }

    final totalHoursText = totalMinutes > 0 ? _fmtHours(0, totalMinutes) : '';
    final avgEst = reportedMonths > 0 ? totalStudies / reportedMonths : 0.0;
    final totalObsText = [
      if (totalStudies > 0)
        '$totalStudies est. (méd ${avgEst.toStringAsFixed(1)}/mês)',
      if (totalCreditMinutes > 0)
        'Crédito: ${_fmtHours(0, totalCreditMinutes)}h',
    ].join(' · ');

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Center(
          child: pw.Text(
            'REGISTRO DE PUBLICADOR DE CONGREGAÇÃO',
            style: pw.TextStyle(
              fontSize: 10.6,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.black,
            ),
          ),
        ),
        pw.SizedBox(height: 1.5),
        pw.Center(
          child: pw.Text(
            'Congregação: $congregationLabel · Grupo: $groupLabel',
            style: const pw.TextStyle(fontSize: 7.0, color: PdfColors.grey800),
          ),
        ),
        pw.SizedBox(height: 5),
        pw.Row(
          children: [
            pw.Text(
              'Nome: ',
              style: pw.TextStyle(
                fontSize: 8.0,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Text(pub.fullName, style: const pw.TextStyle(fontSize: 8.0)),
          ],
        ),
        pw.SizedBox(height: 2.5),
        pw.Row(
          children: [
            pw.Expanded(
              flex: 6,
              child: pw.RichText(
                text: pw.TextSpan(
                  style: const pw.TextStyle(
                    fontSize: 7.6,
                    color: PdfColors.black,
                  ),
                  children: [
                    pw.TextSpan(
                      text: 'Data de nascimento: ',
                      style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                    ),
                    pw.TextSpan(text: birthBr),
                  ],
                ),
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(isMale, size: 7.2),
                  pw.SizedBox(width: 3),
                  pw.Text(
                    'Masculino',
                    style: const pw.TextStyle(fontSize: 7.4),
                  ),
                ],
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(isFemale, size: 7.2),
                  pw.SizedBox(width: 3),
                  pw.Text('Feminino', style: const pw.TextStyle(fontSize: 7.4)),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 2.5),
        pw.Row(
          children: [
            pw.Expanded(
              flex: 6,
              child: pw.RichText(
                text: pw.TextSpan(
                  style: const pw.TextStyle(
                    fontSize: 7.6,
                    color: PdfColors.black,
                  ),
                  children: [
                    pw.TextSpan(
                      text: 'Data de batismo: ',
                      style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                    ),
                    pw.TextSpan(text: baptBr),
                  ],
                ),
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(!isAnointed, size: 7.2),
                  pw.SizedBox(width: 3),
                  pw.Text(
                    'Outras ovelhas',
                    style: const pw.TextStyle(fontSize: 7.4),
                  ),
                ],
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(isAnointed, size: 7.2),
                  pw.SizedBox(width: 3),
                  pw.Text('Ungido', style: const pw.TextStyle(fontSize: 7.4)),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 3.5),
        pw.Row(
          children: [
            for (final item in [
              ('Ancião', pub.isElder),
              ('Servo ministerial', pub.isMs),
              ('Pioneiro regular', pub.isRegularPioneer),
              ('Pioneiro especial', pub.isSpecialPioneer),
              ('Missionário em campo', isMissionary),
            ])
              pw.Expanded(
                child: pw.Row(
                  children: [
                    _checkBox(item.$2, size: 7.0),
                    pw.SizedBox(width: 2.5),
                    pw.Expanded(
                      child: pw.Text(
                        item.$1,
                        maxLines: 1,
                        style: const pw.TextStyle(fontSize: 6.5),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        pw.SizedBox(height: 4),
        _buildS21TableShell(
          serviceYear: serviceYear,
          monthRows: monthRows,
          totalHoursText: totalHoursText,
          totalObsText: totalObsText,
        ),
        pw.Spacer(),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'S-21-T  11/23',
              style: const pw.TextStyle(fontSize: 6.8, color: PdfColors.black),
            ),
            pw.Text(
              '$congregationLabel · $groupLabel',
              style: const pw.TextStyle(
                fontSize: 6.3,
                color: PdfColors.grey700,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
