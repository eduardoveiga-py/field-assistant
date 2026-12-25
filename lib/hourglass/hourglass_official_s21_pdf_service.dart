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
/// ("REGISTRO DE PUBLICADOR DE CONGREGAÇÃO"), gerando 1 cartão S-21 separado por
/// modalidade (**Publicadores**, **Pioneiros auxiliares**, **Pioneiros regulares**
/// e **Pioneiros especiais**), com:
/// - Informações da congregação e identificação do grupo no topo;
/// - Escolha do Ano de serviço (Setembro a Agosto);
/// - Quantidade de irmãos em cada mês e média no período;
/// - Layout idêntico ao PDF oficial `S-21_T.pdf` (cabeçalho, checkboxes, grade e rodapé `S-21-T  11/23`).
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
  /// Se [groupId] for informado, agrega diretamente a partir dos relatórios S-21 dos
  /// membros daquele grupo; caso contrário, usa `ws.effectiveMonthlyTotals` (S-1 oficial).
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

  /// Gera PDF A4 idêntico ao formulário oficial `S-21-T 11/23`, com 1 cartão por página.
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

    final pdf = pw.Document(
      title: 'S-21-T — Modalidades (AS $serviceYear)',
      author: ws.congregation.name,
      theme: pw.ThemeData.withFont(
        base: sans.base,
        bold: sans.bold,
        italic: sans.italic,
        boldItalic: sans.boldItalic,
        fontFallback: [sans.base, sans.bold],
      ),
    );

    for (final card in cards) {
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.fromLTRB(26, 28, 26, 26),
          build: (_) => _buildSingleS21Page(card),
        ),
      );
    }

    return pdf.save();
  }

  /// Gera PDF A4 **idêntico ao formulário oficial `S-21-T 11/23`** com 1 cartão
  /// individual por página para a lista de [publishers] no [serviceYear] escolhido.
  /// Preserva todas as informações do publicador (nascimento, batismo, sexo, designações)
  /// e de cada relatório mensal (participação, estudos, pioneiro auxiliar, horas,
  /// **crédito de horas** e **observações**).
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

    final pdf = pw.Document(
      title: 'S-21-T — Cartões Individuais (AS $serviceYear)',
      author: ws.congregation.name,
      theme: pw.ThemeData.withFont(
        base: sans.base,
        bold: sans.bold,
        italic: sans.italic,
        boldItalic: sans.boldItalic,
        fontFallback: [sans.base, sans.bold],
      ),
    );

    for (final pub in publishers) {
      final grp = ws.groupOfPublisher(pub);
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.fromLTRB(26, 28, 26, 26),
          build: (_) => _buildIndividualS21Page(
            pub: pub,
            serviceYear: serviceYear,
            congregationLabel: congLabel,
            groupLabel: grp?.name ?? 'Sem grupo',
            monthKeys: monthKeys,
            reportsByPubMonth: reportsByPubMonth,
          ),
        ),
      );
    }

    return pdf.save();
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

  static pw.Widget _checkBox(bool checked, {double size = 9.0}) {
    return pw.Container(
      width: size,
      height: size,
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.black, width: 0.75),
      ),
      alignment: pw.Alignment.center,
      child: checked
          ? pw.Text(
              'X',
              style: pw.TextStyle(
                fontSize: size * 0.76,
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

  static pw.Widget _buildSingleS21Page(S21ModalityCardData card) {
    final isReg = card.kind == S21ModalityKind.regularPioneers;
    final isSpec = card.kind == S21ModalityKind.specialPioneers;
    final isAux = card.kind == S21ModalityKind.auxiliaryPioneers;
    final showHoursCol = isAux || isReg || isSpec;

    const borderSide = pw.BorderSide(color: PdfColors.black, width: 0.8);
    const cellPad = pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.5);

    pw.Widget headerCell(
      String text, {
      double? fontSize,
      pw.TextAlign align = pw.TextAlign.center,
    }) => pw.Container(
      alignment: pw.Alignment.center,
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: pw.Text(
        text,
        textAlign: align,
        style: pw.TextStyle(
          fontSize: fontSize ?? 9.2,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.black,
        ),
      ),
    );

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        // Título oficial S-21-T
        pw.Center(
          child: pw.Text(
            'REGISTRO DE PUBLICADOR DE CONGREGAÇÃO',
            style: pw.TextStyle(
              fontSize: 13.5,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.black,
            ),
          ),
        ),
        pw.SizedBox(height: 3),
        pw.Center(
          child: pw.Text(
            'Congregação: ${card.congregationLabel} · Grupo: ${card.groupLabel}',
            style: pw.TextStyle(fontSize: 8.6, color: PdfColors.grey800),
          ),
        ),
        pw.SizedBox(height: 11),

        // Linha Nome: (modalidade limpa; quantidade vai nas observações!)
        pw.Row(
          children: [
            pw.Text(
              'Nome: ',
              style: pw.TextStyle(
                fontSize: 9.8,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Text(card.kind.title, style: const pw.TextStyle(fontSize: 9.8)),
          ],
        ),
        pw.SizedBox(height: 4),

        // Linhas Data de nascimento / batismo + checkboxes Masculino/Feminino e Outras ovelhas/Ungido
        pw.Row(
          children: [
            pw.Expanded(
              flex: 6,
              child: pw.RichText(
                text: pw.TextSpan(
                  style: const pw.TextStyle(
                    fontSize: 9.5,
                    color: PdfColors.black,
                  ),
                  children: [
                    pw.TextSpan(
                      text: 'Data de nascimento: ',
                      style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                    ),
                    pw.TextSpan(text: 'Consolidado — ${card.groupLabel}'),
                  ],
                ),
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(false),
                  pw.SizedBox(width: 4),
                  pw.Text(
                    'Masculino',
                    style: const pw.TextStyle(fontSize: 9.2),
                  ),
                ],
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(false),
                  pw.SizedBox(width: 4),
                  pw.Text('Feminino', style: const pw.TextStyle(fontSize: 9.2)),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 4),
        pw.Row(
          children: [
            pw.Expanded(
              flex: 6,
              child: pw.RichText(
                text: pw.TextSpan(
                  style: const pw.TextStyle(
                    fontSize: 9.5,
                    color: PdfColors.black,
                  ),
                  children: [
                    pw.TextSpan(
                      text: 'Data de batismo: ',
                      style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                    ),
                    pw.TextSpan(text: 'Ano de serviço ${card.serviceYear}'),
                  ],
                ),
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(false),
                  pw.SizedBox(width: 4),
                  pw.Text(
                    'Outras ovelhas',
                    style: const pw.TextStyle(fontSize: 9.2),
                  ),
                ],
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(false),
                  pw.SizedBox(width: 4),
                  pw.Text('Ungido', style: const pw.TextStyle(fontSize: 9.2)),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 6),

        // Linha de designações (oficial S-21-T 11/23)
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            for (final item in [
              ('Ancião', false),
              ('Servo ministerial', false),
              ('Pioneiro regular', isReg),
              ('Pioneiro especial', isSpec),
              ('Missionário em\ncampo', false),
            ])
              pw.Expanded(
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.only(top: 1),
                      child: _checkBox(item.$2),
                    ),
                    pw.SizedBox(width: 4),
                    pw.Expanded(
                      child: pw.Text(
                        item.$1,
                        style: const pw.TextStyle(fontSize: 8.8),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        pw.SizedBox(height: 8),

        // Grade oficial S-21-T (6 colunas)
        pw.Table(
          border: const pw.TableBorder(
            top: borderSide,
            bottom: borderSide,
            left: borderSide,
            right: borderSide,
            horizontalInside: borderSide,
            verticalInside: borderSide,
          ),
          columnWidths: const {
            0: pw.FlexColumnWidth(1.55), // Ano de serviço
            1: pw.FlexColumnWidth(1.30), // Participou no ministério
            2: pw.FlexColumnWidth(1.05), // Estudos bíblicos
            3: pw.FlexColumnWidth(1.05), // Pioneiro auxiliar
            4: pw.FlexColumnWidth(1.30), // Horas
            5: pw.FlexColumnWidth(3.00), // Observações
          },
          children: [
            // Cabeçalho
            pw.TableRow(
              children: [
                headerCell('Ano de serviço\n${card.serviceYear}'),
                headerCell('Participou\nno\nministério', fontSize: 8.8),
                headerCell('Estudos\nbíblicos', fontSize: 8.8),
                headerCell('Pioneiro\nauxiliar', fontSize: 8.8),
                pw.Container(
                  alignment: pw.Alignment.center,
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 3,
                    vertical: 4,
                  ),
                  child: pw.Column(
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    children: [
                      pw.Text(
                        'Horas',
                        style: pw.TextStyle(
                          fontSize: 9.0,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        '(Se for pioneiro\nou missionário\nem campo)',
                        textAlign: pw.TextAlign.center,
                        style: const pw.TextStyle(fontSize: 6.9),
                      ),
                    ],
                  ),
                ),
                headerCell('Observações', fontSize: 9.2),
              ],
            ),

            // 12 meses (Setembro .. Agosto)
            for (final r in card.rows)
              pw.TableRow(
                children: [
                  pw.Padding(
                    padding: cellPad,
                    child: pw.Text(
                      r.monthLabel,
                      style: const pw.TextStyle(fontSize: 9.2),
                    ),
                  ),
                  pw.Container(
                    alignment: pw.Alignment.center,
                    padding: cellPad,
                    child: _checkBox(r.brothersCount > 0, size: 8.8),
                  ),
                  pw.Container(
                    alignment: pw.Alignment.center,
                    padding: cellPad,
                    child: pw.Text(
                      r.hasActivity ? '${r.studiesCount}' : '',
                      style: const pw.TextStyle(fontSize: 9.2),
                    ),
                  ),
                  pw.Container(
                    alignment: pw.Alignment.center,
                    padding: cellPad,
                    child: _checkBox(isAux && r.brothersCount > 0, size: 8.8),
                  ),
                  pw.Container(
                    alignment: pw.Alignment.center,
                    padding: cellPad,
                    child: pw.Text(
                      showHoursCol && r.effectiveHours > 0
                          ? _fmtHours(r.hours, r.minutes)
                          : '',
                      style: const pw.TextStyle(fontSize: 9.2),
                    ),
                  ),
                  pw.Padding(
                    padding: cellPad,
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
                      style: const pw.TextStyle(fontSize: 8.2),
                    ),
                  ),
                ],
              ),
          ],
        ),

        // Linha "Total" oficial alinhada sob as colunas Horas e Observações
        pw.Row(
          children: [
            pw.Expanded(
              flex: 495,
              child: pw.Container(
                alignment: pw.Alignment.centerRight,
                padding: const pw.EdgeInsets.only(right: 6, top: 4, bottom: 4),
                child: pw.Text(
                  'Total',
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
            ),
            pw.Expanded(
              flex: 130,
              child: pw.Container(
                alignment: pw.Alignment.center,
                padding: const pw.EdgeInsets.symmetric(vertical: 4.5),
                decoration: const pw.BoxDecoration(
                  border: pw.Border(
                    left: borderSide,
                    right: borderSide,
                    bottom: borderSide,
                  ),
                ),
                child: pw.Text(
                  showHoursCol && card.totalMinutes > 0
                      ? _fmtHours(card.totalHours, card.totalMinutes)
                      : '',
                  style: pw.TextStyle(
                    fontSize: 9.2,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
            ),
            pw.Expanded(
              flex: 300,
              child: pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 5,
                  vertical: 4.5,
                ),
                decoration: const pw.BoxDecoration(
                  border: pw.Border(right: borderSide, bottom: borderSide),
                ),
                child: pw.Text(
                  'Méd ${card.avgBrothers.toStringAsFixed(1)} irmãos · ${card.totalStudies} est${showHoursCol ? ' · ${card.avgHoursPerPersonMonth.toStringAsFixed(1)}h/p' : ''}',
                  style: pw.TextStyle(
                    fontSize: 8.1,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        ),

        pw.Spacer(),

        // Rodapé oficial S-21-T 11/23
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'S-21-T  11/23',
              style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.black),
            ),
            pw.Text(
              '${card.congregationLabel} · ${card.groupLabel}',
              style: const pw.TextStyle(
                fontSize: 7.5,
                color: PdfColors.grey700,
              ),
            ),
          ],
        ),
      ],
    );
  }

  static pw.Widget _buildIndividualS21Page({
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

    const borderSide = pw.BorderSide(color: PdfColors.black, width: 0.8);
    const cellPad = pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.5);

    pw.Widget headerCell(String text, {double? fontSize}) => pw.Container(
      alignment: pw.Alignment.center,
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: pw.Text(
        text,
        textAlign: pw.TextAlign.center,
        style: pw.TextStyle(
          fontSize: fontSize ?? 9.2,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.black,
        ),
      ),
    );

    var totalMinutes = 0;
    var totalCreditMinutes = 0;
    var totalStudies = 0;

    final dataRows = <pw.TableRow>[];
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

      totalMinutes += minutes;
      totalCreditMinutes += creditMin;
      totalStudies += studies;

      final obsParts = <String>[
        if (rawCredit > 0) 'Crédito: ${_fmtHours(rawCredit, creditMin)}h',
        if (r?.remarks != null && r!.remarks!.trim().isNotEmpty)
          r.remarks!.trim(),
      ];

      dataRows.add(
        pw.TableRow(
          children: [
            pw.Padding(
              padding: cellPad,
              child: pw.Text(
                _monthNamesPt[i],
                style: const pw.TextStyle(fontSize: 9.2),
              ),
            ),
            pw.Container(
              alignment: pw.Alignment.center,
              padding: cellPad,
              child: _checkBox(participated, size: 8.8),
            ),
            pw.Container(
              alignment: pw.Alignment.center,
              padding: cellPad,
              child: pw.Text(
                studies > 0 ? '$studies' : '',
                style: const pw.TextStyle(fontSize: 9.2),
              ),
            ),
            pw.Container(
              alignment: pw.Alignment.center,
              padding: cellPad,
              child: _checkBox(isAuxMonth && r != null, size: 8.8),
            ),
            pw.Container(
              alignment: pw.Alignment.center,
              padding: cellPad,
              child: pw.Text(
                isPioneerMonth && minutes > 0 ? _fmtHours(0, minutes) : '',
                style: const pw.TextStyle(fontSize: 9.2),
              ),
            ),
            pw.Padding(
              padding: cellPad,
              child: pw.Text(
                obsParts.join(' · '),
                style: const pw.TextStyle(fontSize: 8.0),
              ),
            ),
          ],
        ),
      );
    }

    final showTotalHours = totalMinutes > 0 || totalCreditMinutes > 0;
    final totalHoursText = totalMinutes > 0 ? _fmtHours(0, totalMinutes) : '';

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Center(
          child: pw.Text(
            'REGISTRO DE PUBLICADOR DE CONGREGAÇÃO',
            style: pw.TextStyle(
              fontSize: 13.5,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.black,
            ),
          ),
        ),
        pw.SizedBox(height: 3),
        pw.Center(
          child: pw.Text(
            'Congregação: $congregationLabel · Grupo: $groupLabel',
            style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey800),
          ),
        ),
        pw.SizedBox(height: 11),
        pw.Row(
          children: [
            pw.Text(
              'Nome: ',
              style: pw.TextStyle(
                fontSize: 9.8,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Text(pub.fullName, style: const pw.TextStyle(fontSize: 9.8)),
          ],
        ),
        pw.SizedBox(height: 4),
        pw.Row(
          children: [
            pw.Expanded(
              flex: 6,
              child: pw.RichText(
                text: pw.TextSpan(
                  style: const pw.TextStyle(
                    fontSize: 9.5,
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
                  _checkBox(isMale),
                  pw.SizedBox(width: 4),
                  pw.Text(
                    'Masculino',
                    style: const pw.TextStyle(fontSize: 9.2),
                  ),
                ],
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(isFemale),
                  pw.SizedBox(width: 4),
                  pw.Text('Feminino', style: const pw.TextStyle(fontSize: 9.2)),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 4),
        pw.Row(
          children: [
            pw.Expanded(
              flex: 6,
              child: pw.RichText(
                text: pw.TextSpan(
                  style: const pw.TextStyle(
                    fontSize: 9.5,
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
                  _checkBox(!isAnointed),
                  pw.SizedBox(width: 4),
                  pw.Text(
                    'Outras ovelhas',
                    style: const pw.TextStyle(fontSize: 9.2),
                  ),
                ],
              ),
            ),
            pw.Expanded(
              flex: 2,
              child: pw.Row(
                children: [
                  _checkBox(isAnointed),
                  pw.SizedBox(width: 4),
                  pw.Text('Ungido', style: const pw.TextStyle(fontSize: 9.2)),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 6),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            for (final item in [
              ('Ancião', pub.isElder),
              ('Servo ministerial', pub.isMs),
              ('Pioneiro regular', pub.isRegularPioneer),
              ('Pioneiro especial', pub.isSpecialPioneer),
              ('Missionário em\ncampo', isMissionary),
            ])
              pw.Expanded(
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.only(top: 1),
                      child: _checkBox(item.$2),
                    ),
                    pw.SizedBox(width: 4),
                    pw.Expanded(
                      child: pw.Text(
                        item.$1,
                        style: const pw.TextStyle(fontSize: 8.8),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        pw.SizedBox(height: 8),
        pw.Table(
          border: const pw.TableBorder(
            top: borderSide,
            bottom: borderSide,
            left: borderSide,
            right: borderSide,
            horizontalInside: borderSide,
            verticalInside: borderSide,
          ),
          columnWidths: const {
            0: pw.FlexColumnWidth(1.55),
            1: pw.FlexColumnWidth(1.30),
            2: pw.FlexColumnWidth(1.05),
            3: pw.FlexColumnWidth(1.05),
            4: pw.FlexColumnWidth(1.30),
            5: pw.FlexColumnWidth(3.00),
          },
          children: [
            pw.TableRow(
              children: [
                headerCell('Ano de serviço\n$serviceYear'),
                headerCell('Participou\nno\nministério', fontSize: 8.8),
                headerCell('Estudos\nbíblicos', fontSize: 8.8),
                headerCell('Pioneiro\nauxiliar', fontSize: 8.8),
                pw.Container(
                  alignment: pw.Alignment.center,
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 3,
                    vertical: 4,
                  ),
                  child: pw.Column(
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    children: [
                      pw.Text(
                        'Horas',
                        style: pw.TextStyle(
                          fontSize: 9.0,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        '(Se for pioneiro\nou missionário\nem campo)',
                        textAlign: pw.TextAlign.center,
                        style: const pw.TextStyle(fontSize: 6.9),
                      ),
                    ],
                  ),
                ),
                headerCell('Observações', fontSize: 9.2),
              ],
            ),
            ...dataRows,
          ],
        ),
        pw.Row(
          children: [
            pw.Expanded(
              flex: 495,
              child: pw.Container(
                alignment: pw.Alignment.centerRight,
                padding: const pw.EdgeInsets.only(right: 6, top: 4, bottom: 4),
                child: pw.Text(
                  'Total',
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
            ),
            pw.Expanded(
              flex: 130,
              child: pw.Container(
                alignment: pw.Alignment.center,
                padding: const pw.EdgeInsets.symmetric(vertical: 4.5),
                decoration: const pw.BoxDecoration(
                  border: pw.Border(
                    left: borderSide,
                    right: borderSide,
                    bottom: borderSide,
                  ),
                ),
                child: pw.Text(
                  showTotalHours ? totalHoursText : '',
                  style: pw.TextStyle(
                    fontSize: 9.2,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
            ),
            pw.Expanded(
              flex: 300,
              child: pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 5,
                  vertical: 4.5,
                ),
                decoration: const pw.BoxDecoration(
                  border: pw.Border(right: borderSide, bottom: borderSide),
                ),
                child: pw.Text(
                  [
                    if (totalStudies > 0) '$totalStudies est.',
                    if (totalCreditMinutes > 0)
                      'Crédito: ${_fmtHours(0, totalCreditMinutes)}h',
                  ].join(' · '),
                  style: pw.TextStyle(
                    fontSize: 8.1,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        ),
        pw.Spacer(),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'S-21-T  11/23',
              style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.black),
            ),
            pw.Text(
              '$congregationLabel · $groupLabel',
              style: const pw.TextStyle(
                fontSize: 7.5,
                color: PdfColors.grey700,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
