import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../official_docs/official_doc_fonts.dart';
import 'hourglass_models.dart';
import 'hourglass_sc_visit_models.dart';

/// Gerador offline-first dos 3 modelos visuais em PDF para a Programação
/// da Visita do Superintendente de Circuito (Terça-feira a Domingo), com
/// cabeçalho completo da congregação e suporte pleno a diacríticos Ticuna/PT.
class HourglassScVisitPdfService {
  HourglassScVisitPdfService._();

  static String _resolveCongTitle(HourglassWorkspace ws) {
    final name = ws.congregation.name.trim();
    final num = ws.congregation.number;
    if (name.isEmpty) return 'Congregação Local';
    return num > 0 ? '$name ($num)' : name;
  }

  static String _resolveCongDetails(HourglassWorkspace ws) {
    final addr = ws.congregation.address
        .replaceAll('\r\n', ', ')
        .replaceAll('\n', ', ')
        .replaceAll(RegExp(r'\s*,\s*,+'), ',')
        .trim();
    final phone = ws.congregation.phone.trim();
    final sched = ws.congregation.meetingScheduleSummary;
    return [
      if (addr.isNotEmpty) addr,
      if (phone.isNotEmpty) 'Tel.: $phone',
      if (sched.isNotEmpty) sched,
    ].join(' · ');
  }

  static String _resolveCompanions(
    HourglassWorkspace ws,
    HourglassScShepherdingVisit v,
  ) {
    final names = <String>[];
    for (final pid in v.companionPublisherIds) {
      final p = ws.publishersById[pid];
      if (p != null) {
        final role = p.apptPt.isNotEmpty ? ' (${p.apptPt})' : '';
        names.add('${p.shortDisplayName}$role');
      }
    }
    if (v.companionNamesFallback.trim().isNotEmpty) {
      names.add(v.companionNamesFallback.trim());
    }
    return names.isEmpty ? 'A definir' : names.join(' · ');
  }

  static Future<Uint8List> generatePdfBytes(
    HourglassWorkspace ws,
    HourglassScVisitSchedule visit, {
    HourglassScVisitPdfStyle? overrideStyle,
    bool? includeShepherding,
  }) async {
    final style =
        overrideStyle ?? HourglassScVisitPdfStyle.fromId(visit.pdfStyleId);
    final showShepherding = includeShepherding ?? visit.includeShepherdingInPdf;
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final serif = await OfficialDocFonts.loadPdfBundle('caladea');
    final congTitle = _resolveCongTitle(ws);
    final congDetails = _resolveCongDetails(ws);

    final pdf = pw.Document(
      title: '${visit.title} — $congTitle',
      author: congTitle,
      theme: pw.ThemeData.withFont(
        base: sans.base,
        bold: sans.bold,
        italic: sans.italic,
        boldItalic: sans.boldItalic,
        fontFallback: [sans.base, sans.bold, serif.base, serif.bold],
      ),
    );

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: switch (style) {
          HourglassScVisitPdfStyle.compactBulletin =>
            const pw.EdgeInsets.fromLTRB(20, 18, 20, 22),
          _ => const pw.EdgeInsets.fromLTRB(24, 22, 24, 24),
        },
        footer: (ctx) => pw.Container(
          padding: const pw.EdgeInsets.only(top: 6),
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              top: pw.BorderSide(
                color: PdfColor.fromInt(0xFFCBD5E1),
                width: 0.5,
              ),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                '$congTitle · ${visit.periodSpanLabel}',
                style: pw.TextStyle(
                  fontSize: 7.5,
                  color: const PdfColor.fromInt(0xFF64748B),
                ),
              ),
              pw.Text(
                'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
                style: pw.TextStyle(
                  fontSize: 7.5,
                  fontWeight: pw.FontWeight.bold,
                  color: const PdfColor.fromInt(0xFF0F2744),
                ),
              ),
            ],
          ),
        ),
        build: (ctx) => switch (style) {
          HourglassScVisitPdfStyle.executiveNavy => _buildExecutiveNavy(
            ws,
            visit,
            congTitle,
            congDetails,
            showShepherding: showShepherding,
          ),
          HourglassScVisitPdfStyle.modernEditorial => _buildModernEditorial(
            ws,
            visit,
            congTitle,
            congDetails,
            showShepherding: showShepherding,
          ),
          HourglassScVisitPdfStyle.compactBulletin => _buildCompactBulletin(
            ws,
            visit,
            congTitle,
            congDetails,
            showShepherding: showShepherding,
          ),
        },
      ),
    );

    return pdf.save();
  }

  // ===========================================================================
  // MODELO 1 — EXECUTIVO INSTITUCIONAL (AZUL MARINHO & DOURADO)
  // ===========================================================================

  static List<pw.Widget> _buildExecutiveNavy(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
    String congTitle,
    String congDetails, {
    bool showShepherding = true,
  }) {
    const navy = PdfColor.fromInt(0xFF0F2744);
    const gold = PdfColor.fromInt(0xFFB45309);
    const teal = PdfColor.fromInt(0xFF0F766E);
    const indigo = PdfColor.fromInt(0xFF1D4ED8);
    const border = PdfColor.fromInt(0xFFCBD5E1);
    const lightBg = PdfColor.fromInt(0xFFF8FAFC);

    final scCouple = [
      if (v.circuitOverseerName.trim().isNotEmpty) v.circuitOverseerName.trim(),
      if (v.circuitOverseerWifeName.trim().isNotEmpty)
        v.circuitOverseerWifeName.trim(),
    ].join(' & ');
    final accCouple = [
      if (v.accompanyingBrotherName.trim().isNotEmpty)
        v.accompanyingBrotherName.trim(),
      if (v.accompanyingSisterName.trim().isNotEmpty)
        v.accompanyingSisterName.trim(),
    ].join(' & ');

    return [
      pw.Container(
        padding: const pw.EdgeInsets.fromLTRB(16, 13, 16, 13),
        decoration: pw.BoxDecoration(
          color: navy,
          borderRadius: pw.BorderRadius.circular(8),
          border: pw.Border.all(color: gold, width: 1.2),
        ),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'PROGRAMAÇÃO DA VISITA DO SUPERINTENDENTE DE CIRCUITO',
                    style: pw.TextStyle(
                      fontSize: 8.2,
                      fontWeight: pw.FontWeight.bold,
                      color: const PdfColor.fromInt(0xFFFCD34D),
                      letterSpacing: 0.5,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    congTitle,
                    style: pw.TextStyle(
                      fontSize: 15,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.white,
                    ),
                  ),
                  if (congDetails.isNotEmpty) ...[
                    pw.SizedBox(height: 2),
                    pw.Text(
                      congDetails,
                      style: pw.TextStyle(
                        fontSize: 7.8,
                        color: const PdfColor.fromInt(0xFFDBEAFE),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            pw.SizedBox(width: 10),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 6,
              ),
              decoration: pw.BoxDecoration(
                color: const PdfColor.fromInt(0xFF172554),
                borderRadius: pw.BorderRadius.circular(6),
                border: pw.Border.all(color: gold, width: 0.8),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    v.periodSpanLabel,
                    style: pw.TextStyle(
                      fontSize: 8.4,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.white,
                    ),
                  ),
                  if (scCouple.isNotEmpty)
                    pw.Text(
                      'SC: $scCouple',
                      style: pw.TextStyle(
                        fontSize: 8.0,
                        color: const PdfColor.fromInt(0xFFBFDBFE),
                      ),
                    ),
                  if (v.isAccompaniedVisit)
                    pw.Text(
                      accCouple.isNotEmpty
                          ? 'Visita Acompanhada: $accCouple'
                          : 'Visita Acompanhada (Arranjos Dobrados)',
                      style: pw.TextStyle(
                        fontSize: 7.6,
                        fontWeight: pw.FontWeight.bold,
                        color: const PdfColor.fromInt(0xFFFDE68A),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      pw.SizedBox(height: 10),
      // Hospedagem + Discursos (Terça & Fim de Semana)
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            child: _infoCard(
              title: v.isAccompaniedVisit
                  ? 'HOSPEDAGEM DO CASAL SC (${v.scBrotherDisplay.toUpperCase()})'
                  : 'HOSPEDAGEM DO CASAL',
              accent: gold,
              border: border,
              lines: [
                if (v.lodgingHost.trim().isNotEmpty)
                  'Anfitrião / Local: ${v.lodgingHost.trim()}',
                if (v.lodgingAddress.trim().isNotEmpty)
                  'Endereço: ${v.lodgingAddress.trim()}',
                if (v.lodgingPhone.trim().isNotEmpty)
                  'Telefone: ${v.lodgingPhone.trim()}',
                if (v.lodgingNotes.trim().isNotEmpty)
                  'Obs.: ${v.lodgingNotes.trim()}',
                if (v.lodgingHost.trim().isEmpty &&
                    v.lodgingAddress.trim().isEmpty)
                  'Local de hospedagem a definir',
                if (v.isAccompaniedVisit) ...[
                  '',
                  '2ª HOSPEDAGEM (${v.accBrotherDisplay.toUpperCase()}):',
                  if (v.accompanyingLodgingHost.trim().isNotEmpty)
                    'Anfitrião / Local: ${v.accompanyingLodgingHost.trim()}',
                  if (v.accompanyingLodgingAddress.trim().isNotEmpty)
                    'Endereço: ${v.accompanyingLodgingAddress.trim()}',
                  if (v.accompanyingLodgingPhone.trim().isNotEmpty)
                    'Telefone: ${v.accompanyingLodgingPhone.trim()}',
                  if (v.accompanyingLodgingNotes.trim().isNotEmpty)
                    'Obs.: ${v.accompanyingLodgingNotes.trim()}',
                  if (v.accompanyingLodgingHost.trim().isEmpty &&
                      v.accompanyingLodgingAddress.trim().isEmpty)
                    '2ª hospedagem a definir',
                ],
              ],
            ),
          ),
          pw.SizedBox(width: 8),
          pw.Expanded(
            child: _infoCard(
              title: 'DISCURSOS DA SEMANA (TERÇA & FIM DE SEMANA)',
              accent: indigo,
              border: border,
              lines: [
                'Terça (${ScVisitDays.formatDayWithDate(v.tuesdayStartIso, DateTime.tuesday)}) · ${v.tuesdayMeetingTime}:',
                '  Discurso de Serviço: ${v.tuesdayServiceTalkTheme.trim().isEmpty ? 'A definir' : v.tuesdayServiceTalkTheme.trim()}',
                '${v.weekendDayLabel} · ${v.weekendMeetingTime}:',
                '  Discurso Público: ${v.weekendPublicTalkTheme.trim().isEmpty ? 'A definir' : v.weekendPublicTalkTheme.trim()}',
                '  Discurso Final: ${v.weekendClosingTalkTheme.trim().isEmpty ? 'A definir' : v.weekendClosingTalkTheme.trim()}',
              ],
            ),
          ),
        ],
      ),
      pw.SizedBox(height: 10),
      // 2 Reuniões Especiais
      _sectionHeader(
        '1 · REUNIÕES ESPECIAIS (PIONEIROS · SERVOS E ANCIÃOS)',
        navy,
      ),
      pw.SizedBox(height: 4),
      pw.Table(
        border: pw.TableBorder.all(color: border, width: 0.6),
        columnWidths: const {
          0: pw.FlexColumnWidth(1.4),
          1: pw.FlexColumnWidth(1.1),
          2: pw.FlexColumnWidth(1.1),
          3: pw.FlexColumnWidth(2.2),
        },
        children: [
          pw.TableRow(
            decoration: const pw.BoxDecoration(color: navy),
            children: [
              _tCell('Reunião', bold: true, color: PdfColors.white),
              _tCell('Dia & Horário', bold: true, color: PdfColors.white),
              _tCell('Local', bold: true, color: PdfColors.white),
              _tCell('Tema Considerado', bold: true, color: PdfColors.white),
            ],
          ),
          for (var i = 0; i < v.specialMeetings.length; i++)
            pw.TableRow(
              decoration: pw.BoxDecoration(
                color: i.isOdd ? lightBg : PdfColors.white,
              ),
              children: [
                _tCell(v.specialMeetings[i].title, bold: true),
                _tCell(
                  '${ScVisitDays.formatDayWithDate(v.tuesdayStartIso, v.specialMeetings[i].weekday)} ${v.specialMeetings[i].time}',
                ),
                _tCell(v.specialMeetings[i].location),
                _tCell(
                  v.specialMeetings[i].theme.trim().isEmpty
                      ? 'Tema a confirmar'
                      : v.specialMeetings[i].theme.trim(),
                ),
              ],
            ),
        ],
      ),
      pw.SizedBox(height: 10),
      // Campo & TPL (Quarta a Domingo)
      _sectionHeader('2 · SAÍDAS DE CAMPO & TPL (QUARTA A DOMINGO)', teal),
      pw.SizedBox(height: 4),
      _buildFieldTable(v, teal, border, lightBg),
      pw.SizedBox(height: 10),
      // Estudos Bíblicos & Revisitas
      _sectionHeader(
        v.isAccompaniedVisit
            ? '3 · ARRANJOS DE ESTUDOS BÍBLICOS & REVISITAS (CASAL + ACOMPANHANTE)'
            : '3 · ARRANJOS DE ESTUDOS BÍBLICOS & REVISITAS',
        indigo,
      ),
      pw.SizedBox(height: 4),
      _buildStudiesTable(v, indigo, border, lightBg),
      pw.SizedBox(height: 10),
      // Pastoreios (opcional) & Almoços (Segunda a Domingo)
      if (showShepherding) ...[
        _sectionHeader('4 · VISITAS DE PASTOREIO', gold),
        pw.SizedBox(height: 4),
        _buildShepherdingTable(ws, v, gold, border, lightBg),
        pw.SizedBox(height: 10),
      ],
      _sectionHeader(
        '${showShepherding ? 5 : 4} · ALMOÇOS DA SEMANA (SEGUNDA A DOMINGO${v.isAccompaniedVisit ? ' · LOCAL ÚNICO PARA OS DOIS CASAIS' : ''})',
        navy,
      ),
      pw.SizedBox(height: 4),
      _buildLunchesTable(v, navy, border, lightBg),
      if (v.generalNotes.trim().isNotEmpty) ...[
        pw.SizedBox(height: 8),
        _infoCard(
          title: 'OBSERVAÇÕES GERAIS',
          accent: navy,
          border: border,
          lines: [v.generalNotes.trim()],
        ),
      ],
    ];
  }

  // ===========================================================================
  // MODELO 2 — EDITORIAL MODERNO (CARDS CRONOLÓGICOS TERÇA–DOMINGO)
  // ===========================================================================

  static List<pw.Widget> _buildModernEditorial(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
    String congTitle,
    String congDetails, {
    bool showShepherding = true,
  }) {
    const teal = PdfColor.fromInt(0xFF0D9488);
    const navy = PdfColor.fromInt(0xFF0F2744);
    const indigo = PdfColor.fromInt(0xFF2563EB);
    const amber = PdfColor.fromInt(0xFFD97706);
    const purple = PdfColor.fromInt(0xFF7C3AED);
    const border = PdfColor.fromInt(0xFFCBD5E1);

    final widgets = <pw.Widget>[
      pw.Container(
        padding: const pw.EdgeInsets.all(14),
        decoration: pw.BoxDecoration(
          gradient: const pw.LinearGradient(
            colors: [
              PdfColor.fromInt(0xFF0F766E),
              PdfColor.fromInt(0xFF0F2744),
            ],
          ),
          borderRadius: pw.BorderRadius.circular(10),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'AGENDA DA VISITA DO SUPERINTENDENTE',
                  style: pw.TextStyle(
                    fontSize: 8.2,
                    fontWeight: pw.FontWeight.bold,
                    color: const PdfColor.fromInt(0xFF99F6E4),
                    letterSpacing: 0.5,
                  ),
                ),
                pw.Text(
                  v.periodSpanLabel,
                  style: pw.TextStyle(
                    fontSize: 8.4,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.white,
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              congTitle,
              style: pw.TextStyle(
                fontSize: 15,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
            ),
            if (congDetails.isNotEmpty)
              pw.Text(
                congDetails,
                style: pw.TextStyle(
                  fontSize: 7.8,
                  color: const PdfColor.fromInt(0xFFE2E8F0),
                ),
              ),
            pw.SizedBox(height: 6),
            pw.Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                if (v.circuitOverseerName.trim().isNotEmpty)
                  _pillBadge(
                    'Viajante: ${v.circuitOverseerName}${v.circuitOverseerWifeName.trim().isNotEmpty ? ' & ${v.circuitOverseerWifeName}' : ''}',
                    const PdfColor.fromInt(0xFF134E4A),
                  ),
                if (v.isAccompaniedVisit)
                  _pillBadge(
                    'Visita Acompanhada: ${[v.accompanyingBrotherName, v.accompanyingSisterName].where((s) => s.trim().isNotEmpty).join(' & ')}',
                    const PdfColor.fromInt(0xFF78350F),
                  ),
                if (v.lodgingHost.trim().isNotEmpty)
                  _pillBadge(
                    'Hospedagem 1: ${v.lodgingHost}${v.lodgingAddress.trim().isNotEmpty ? ' (${v.lodgingAddress})' : ''}',
                    const PdfColor.fromInt(0xFF1E3A8A),
                  ),
                if (v.isAccompaniedVisit &&
                    v.accompanyingLodgingHost.trim().isNotEmpty)
                  _pillBadge(
                    'Hospedagem 2: ${v.accompanyingLodgingHost}${v.accompanyingLodgingAddress.trim().isNotEmpty ? ' (${v.accompanyingLodgingAddress})' : ''}',
                    const PdfColor.fromInt(0xFF92400E),
                  ),
              ],
            ),
          ],
        ),
      ),
      pw.SizedBox(height: 10),
    ];

    for (final wd in ScVisitDays.timelineWeekdays) {
      final dayHeader = ScVisitDays.formatDayWithDate(v.tuesdayStartIso, wd);
      final dayItems = <pw.Widget>[];

      if (wd == DateTime.tuesday) {
        dayItems.add(
          _timelineItem(
            time: v.tuesdayMeetingTime,
            badge: 'REUNIÃO DE TERÇA',
            badgeColor: navy,
            title: 'Reunião Vida e Ministério · Discurso de Serviço',
            subtitle: v.tuesdayServiceTalkTheme.trim().isNotEmpty
                ? 'Tema: ${v.tuesdayServiceTalkTheme.trim()}'
                : 'Tema do discurso de serviço a confirmar',
          ),
        );
      }

      final dayFields = v.fieldItems.where((f) => f.weekday == wd).toList()
        ..sort((a, b) => a.time.compareTo(b.time));
      for (final f in dayFields) {
        final frontTag = f.frontLabel.trim().isNotEmpty
            ? ' [${f.frontLabel.trim()}]'
            : '';
        dayItems.add(
          _timelineItem(
            time: f.time,
            badge: f.modality.toUpperCase(),
            badgeColor: teal,
            title:
                'Saída$frontTag: ${f.location.isNotEmpty ? f.location : 'Salão do Reino'}${f.territory.isNotEmpty ? ' · Território ${f.territory}' : ''}',
            subtitle: [
              if (f.conductor.isNotEmpty) 'Dirigente: ${f.conductor}',
              if (f.notes.isNotEmpty) f.notes,
            ].join(' · '),
          ),
        );
      }

      final dayStudies =
          v.studyArrangements.where((s) => s.weekday == wd).toList()
            ..sort((a, b) => a.time.compareTo(b.time));
      for (final s in dayStudies) {
        dayItems.add(
          _timelineItem(
            time: s.time,
            badge: s.modality.toUpperCase(),
            badgeColor: indigo,
            title:
                '${s.frontRole}: ${s.studentOrHouseholder.isNotEmpty ? s.studentOrHouseholder : 'Estudante/Morador'}',
            subtitle: [
              s.publicationLabel,
              if (s.lessonTitle.isNotEmpty) s.lessonTitle,
              if (s.lessonPoint.isNotEmpty) s.lessonPoint,
              if (s.instructorOrCompanion.isNotEmpty)
                'Com: ${s.instructorOrCompanion}',
              if (s.addressOrLocation.isNotEmpty) s.addressOrLocation,
            ].join(' · '),
          ),
        );
      }

      final dayLunches = v.lunches.where((l) => l.weekday == wd).toList();
      for (final l in dayLunches) {
        if (l.hostFamily.trim().isEmpty && l.location.trim().isEmpty) continue;
        dayItems.add(
          _timelineItem(
            time: l.time,
            badge: 'ALMOÇO',
            badgeColor: amber,
            title: l.hostFamily.trim().isNotEmpty
                ? 'Família / Anfitrião: ${l.hostFamily.trim()}'
                : 'Almoço do dia',
            subtitle: [
              if (l.location.trim().isNotEmpty) l.location.trim(),
              if (l.notes.trim().isNotEmpty) l.notes.trim(),
            ].join(' · '),
          ),
        );
      }

      final daySpecials =
          v.specialMeetings.where((m) => m.weekday == wd).toList()
            ..sort((a, b) => a.time.compareTo(b.time));
      for (final m in daySpecials) {
        dayItems.add(
          _timelineItem(
            time: m.time,
            badge: 'REUNIÃO ESPECIAL',
            badgeColor: purple,
            title: '${m.title} (${m.location})',
            subtitle: m.theme.trim().isNotEmpty
                ? 'Tema: ${m.theme.trim()}'
                : 'Tema a confirmar',
          ),
        );
      }

      if (showShepherding) {
        final dayShepherding =
            v.shepherdingVisits.where((sh) => sh.weekday == wd).toList()
              ..sort((a, b) => a.time.compareTo(b.time));
        for (final sh in dayShepherding) {
          dayItems.add(
            _timelineItem(
              time: sh.time,
              badge: 'PASTOREIO',
              badgeColor: const PdfColor.fromInt(0xFFB45309),
              title:
                  '${v.resolveShepherdingTeamDisplay(sh.teamLabel)}: ${sh.recipientName.trim().isNotEmpty ? sh.recipientName.trim() : 'Família / Publicador'}',
              subtitle:
                  'Acompanha: ${_resolveCompanions(ws, sh)}${sh.location.trim().isNotEmpty ? ' · ${sh.location.trim()}' : ''}',
            ),
          );
        }
      }

      final isWeekendTalkDay =
          (wd == DateTime.saturday &&
              v.weekendDayLabel.toLowerCase().contains('sáb')) ||
          (wd == DateTime.sunday &&
              v.weekendDayLabel.toLowerCase().contains('dom'));
      if (isWeekendTalkDay) {
        dayItems.add(
          _timelineItem(
            time: v.weekendMeetingTime,
            badge: 'REUNIÃO PÚBLICA',
            badgeColor: navy,
            title:
                'Discurso Público: ${v.weekendPublicTalkTheme.trim().isNotEmpty ? v.weekendPublicTalkTheme.trim() : 'A definir'}',
            subtitle:
                'Discurso Final do SC: ${v.weekendClosingTalkTheme.trim().isNotEmpty ? v.weekendClosingTalkTheme.trim() : 'A definir'}',
          ),
        );
      }

      if (dayItems.isEmpty) continue;
      widgets.add(
        pw.Container(
          margin: const pw.EdgeInsets.only(bottom: 8),
          decoration: pw.BoxDecoration(
            borderRadius: pw.BorderRadius.circular(6),
            border: pw.Border.all(color: border, width: 0.7),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: const pw.BoxDecoration(
                  color: PdfColor.fromInt(0xFFF1F5F9),
                  borderRadius: pw.BorderRadius.vertical(
                    top: pw.Radius.circular(5),
                  ),
                ),
                child: pw.Text(
                  dayHeader.toUpperCase(),
                  style: pw.TextStyle(
                    fontSize: 8.6,
                    fontWeight: pw.FontWeight.bold,
                    color: navy,
                  ),
                ),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.fromLTRB(10, 6, 10, 6),
                child: pw.Column(children: dayItems),
              ),
            ],
          ),
        ),
      );
    }

    return widgets;
  }

  // ===========================================================================
  // MODELO 3 — QUADRO MURAL COMPACTO (ALTA DENSIDADE PARA QUADRO DE ANÚNCIOS)
  // ===========================================================================

  static List<pw.Widget> _buildCompactBulletin(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
    String congTitle,
    String congDetails, {
    bool showShepherding = true,
  }) {
    const ink = PdfColor.fromInt(0xFF111827);
    const slate = PdfColor.fromInt(0xFF334155);
    const border = PdfColor.fromInt(0xFF94A3B8);
    const lightBg = PdfColor.fromInt(0xFFF8FAFC);

    return [
      pw.Container(
        padding: const pw.EdgeInsets.all(9),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: ink, width: 1.2),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'QUADRO DE ANÚNCIOS · VISITA DO SUPERINTENDENTE DE CIRCUITO',
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    fontWeight: pw.FontWeight.bold,
                    color: ink,
                  ),
                ),
                pw.Text(
                  v.periodSpanLabel,
                  style: pw.TextStyle(
                    fontSize: 8.5,
                    fontWeight: pw.FontWeight.bold,
                    color: slate,
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 2),
            pw.Text(
              '$congTitle${congDetails.isNotEmpty ? ' · $congDetails' : ''}',
              style: pw.TextStyle(fontSize: 7.8, color: slate),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              [
                if (v.circuitOverseerName.trim().isNotEmpty)
                  'Viajante: ${v.circuitOverseerName}${v.circuitOverseerWifeName.trim().isNotEmpty ? ' & ${v.circuitOverseerWifeName}' : ''}',
                if (v.isAccompaniedVisit)
                  'Acompanhante: ${[v.accompanyingBrotherName, v.accompanyingSisterName].where((s) => s.trim().isNotEmpty).join(' & ')}',
                if (v.lodgingHost.trim().isNotEmpty)
                  'Hospedagem 1: ${v.lodgingHost}${v.lodgingAddress.trim().isNotEmpty ? ' (${v.lodgingAddress})' : ''}',
                if (v.isAccompaniedVisit &&
                    v.accompanyingLodgingHost.trim().isNotEmpty)
                  'Hospedagem 2: ${v.accompanyingLodgingHost}${v.accompanyingLodgingAddress.trim().isNotEmpty ? ' (${v.accompanyingLodgingAddress})' : ''}',
              ].join('  |  '),
              style: pw.TextStyle(
                fontSize: 7.6,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
      pw.SizedBox(height: 6),
      pw.Table(
        border: pw.TableBorder.all(color: border, width: 0.6),
        columnWidths: const {
          0: pw.FlexColumnWidth(1),
          1: pw.FlexColumnWidth(1),
        },
        children: [
          pw.TableRow(
            decoration: const pw.BoxDecoration(color: lightBg),
            children: [
              _tCell(
                'TERÇA (${v.tuesdayMeetingTime}) · Discurso de Serviço:\n${v.tuesdayServiceTalkTheme.trim().isEmpty ? 'A definir' : v.tuesdayServiceTalkTheme.trim()}',
                fontSize: 7.5,
              ),
              _tCell(
                '${v.weekendDayLabel.toUpperCase()} (${v.weekendMeetingTime}) · Discursos:\nPúblico: ${v.weekendPublicTalkTheme.trim().isEmpty ? 'A definir' : v.weekendPublicTalkTheme.trim()} | Final: ${v.weekendClosingTalkTheme.trim().isEmpty ? 'A definir' : v.weekendClosingTalkTheme.trim()}',
                fontSize: 7.5,
              ),
            ],
          ),
        ],
      ),
      pw.SizedBox(height: 6),
      _compactBandTitle(
        'REUNIÕES ESPECIAIS (PIONEIROS · SERVOS E ANCIÃOS)',
        ink,
      ),
      pw.Table(
        border: pw.TableBorder.all(color: border, width: 0.5),
        children: [
          for (final m in v.specialMeetings)
            pw.TableRow(
              children: [
                _tCell(m.title, bold: true, fontSize: 7.3),
                _tCell(
                  '${ScVisitDays.formatDayWithDate(v.tuesdayStartIso, m.weekday)} ${m.time}',
                  fontSize: 7.3,
                ),
                _tCell(m.location, fontSize: 7.3),
                _tCell(
                  m.theme.trim().isEmpty ? '—' : m.theme.trim(),
                  fontSize: 7.3,
                ),
              ],
            ),
        ],
      ),
      pw.SizedBox(height: 6),
      _compactBandTitle('SAÍDAS DE CAMPO & TPL (QUARTA A DOMINGO)', ink),
      _buildFieldTable(v, slate, border, lightBg, fontSize: 7.2),
      pw.SizedBox(height: 6),
      _compactBandTitle('ESTUDOS BÍBLICOS & REVISITAS', ink),
      _buildStudiesTable(v, slate, border, lightBg, fontSize: 7.2),
      pw.SizedBox(height: 6),
      if (showShepherding) ...[
        _compactBandTitle('PASTOREIOS & ALMOÇOS (SEGUNDA A DOMINGO)', ink),
        _buildShepherdingTable(ws, v, slate, border, lightBg, fontSize: 7.2),
        pw.SizedBox(height: 4),
      ] else
        _compactBandTitle(
          'ALMOÇOS DA SEMANA (SEGUNDA A DOMINGO${v.isAccompaniedVisit ? ' · MESMO LOCAL' : ''})',
          ink,
        ),
      _buildLunchesTable(v, slate, border, lightBg, fontSize: 7.2),
    ];
  }

  static pw.Widget _buildFieldTable(
    HourglassScVisitSchedule v,
    PdfColor headerColor,
    PdfColor border,
    PdfColor altBg, {
    double fontSize = 7.6,
  }) {
    final sorted = List<HourglassScFieldItem>.from(v.fieldItems)
      ..sort((a, b) {
        final c = a.weekday.compareTo(b.weekday);
        return c != 0 ? c : a.time.compareTo(b.time);
      });
    return pw.Table(
      border: pw.TableBorder.all(color: border, width: 0.5),
      columnWidths: const {
        0: pw.FlexColumnWidth(1.15),
        1: pw.FlexColumnWidth(0.55),
        2: pw.FlexColumnWidth(1.05),
        3: pw.FlexColumnWidth(1.3),
        4: pw.FlexColumnWidth(1.0),
        5: pw.FlexColumnWidth(0.95),
      },
      children: [
        pw.TableRow(
          decoration: pw.BoxDecoration(color: headerColor),
          children: [
            _tCell(
              'Dia',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Hora',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Modalidade',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Local de Saída',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Dirigente',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Território',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
          ],
        ),
        for (var i = 0; i < sorted.length; i++)
          pw.TableRow(
            decoration: pw.BoxDecoration(
              color: i.isOdd ? altBg : PdfColors.white,
            ),
            children: [
              _tCell(
                ScVisitDays.formatDayWithDate(
                  v.tuesdayStartIso,
                  sorted[i].weekday,
                ),
                bold: true,
                fontSize: fontSize,
              ),
              _tCell(sorted[i].time, fontSize: fontSize),
              _tCell(
                sorted[i].frontLabel.trim().isNotEmpty
                    ? '${sorted[i].modality}\n(${sorted[i].frontLabel.trim()})'
                    : sorted[i].modality,
                fontSize: fontSize,
              ),
              _tCell(sorted[i].location, fontSize: fontSize),
              _tCell(sorted[i].conductor, fontSize: fontSize),
              _tCell(sorted[i].territory, fontSize: fontSize),
            ],
          ),
      ],
    );
  }

  static pw.Widget _buildStudiesTable(
    HourglassScVisitSchedule v,
    PdfColor headerColor,
    PdfColor border,
    PdfColor altBg, {
    double fontSize = 7.5,
  }) {
    final sorted = List<HourglassScStudyArrangement>.from(v.studyArrangements)
      ..sort((a, b) {
        final c = a.weekday.compareTo(b.weekday);
        return c != 0 ? c : a.time.compareTo(b.time);
      });
    return pw.Table(
      border: pw.TableBorder.all(color: border, width: 0.5),
      columnWidths: const {
        0: pw.FlexColumnWidth(1.0),
        1: pw.FlexColumnWidth(0.95),
        2: pw.FlexColumnWidth(0.85),
        3: pw.FlexColumnWidth(1.2),
        4: pw.FlexColumnWidth(1.6),
        5: pw.FlexColumnWidth(1.0),
      },
      children: [
        pw.TableRow(
          decoration: pw.BoxDecoration(color: headerColor),
          children: [
            _tCell(
              'Dia / Hora',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Frente',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Modalidade',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Estudante / Morador',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Publicação & Lição',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Acompanha / Local',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
          ],
        ),
        for (var i = 0; i < sorted.length; i++)
          pw.TableRow(
            decoration: pw.BoxDecoration(
              color: i.isOdd ? altBg : PdfColors.white,
            ),
            children: [
              _tCell(
                '${ScVisitDays.formatDayWithDate(v.tuesdayStartIso, sorted[i].weekday)}\n${sorted[i].time}',
                bold: true,
                fontSize: fontSize,
              ),
              _tCell(sorted[i].frontRole, fontSize: fontSize),
              _tCell(sorted[i].modality, fontSize: fontSize),
              _tCell(sorted[i].studentOrHouseholder, fontSize: fontSize),
              _tCell(
                [
                  sorted[i].publicationLabel,
                  if (sorted[i].lessonTitle.isNotEmpty) sorted[i].lessonTitle,
                  if (sorted[i].lessonPoint.isNotEmpty) sorted[i].lessonPoint,
                ].join('\n'),
                fontSize: fontSize,
              ),
              _tCell(
                [
                  if (sorted[i].instructorOrCompanion.isNotEmpty)
                    sorted[i].instructorOrCompanion,
                  if (sorted[i].addressOrLocation.isNotEmpty)
                    sorted[i].addressOrLocation,
                ].join('\n'),
                fontSize: fontSize,
              ),
            ],
          ),
      ],
    );
  }

  static pw.Widget _buildShepherdingTable(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
    PdfColor headerColor,
    PdfColor border,
    PdfColor altBg, {
    double fontSize = 7.5,
  }) {
    final sorted = List<HourglassScShepherdingVisit>.from(v.shepherdingVisits)
      ..sort((a, b) {
        final c = a.weekday.compareTo(b.weekday);
        return c != 0 ? c : a.time.compareTo(b.time);
      });
    return pw.Table(
      border: pw.TableBorder.all(color: border, width: 0.5),
      columnWidths: const {
        0: pw.FlexColumnWidth(1.05),
        1: pw.FlexColumnWidth(1.05),
        2: pw.FlexColumnWidth(1.4),
        3: pw.FlexColumnWidth(1.4),
        4: pw.FlexColumnWidth(1.1),
      },
      children: [
        pw.TableRow(
          decoration: pw.BoxDecoration(color: headerColor),
          children: [
            _tCell(
              'Dia / Hora',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Irmão / Visitante',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Publicadores / Família',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Quem Acompanha (Anc./SM)',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Local / Obs.',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
          ],
        ),
        for (var i = 0; i < sorted.length; i++)
          pw.TableRow(
            decoration: pw.BoxDecoration(
              color: i.isOdd ? altBg : PdfColors.white,
            ),
            children: [
              _tCell(
                '${ScVisitDays.formatDayWithDate(v.tuesdayStartIso, sorted[i].weekday)} ${sorted[i].time}',
                bold: true,
                fontSize: fontSize,
              ),
              _tCell(
                v.resolveShepherdingTeamDisplay(sorted[i].teamLabel),
                fontSize: fontSize,
              ),
              _tCell(sorted[i].recipientName, fontSize: fontSize),
              _tCell(_resolveCompanions(ws, sorted[i]), fontSize: fontSize),
              _tCell(
                [
                  if (sorted[i].location.isNotEmpty) sorted[i].location,
                  if (sorted[i].notes.isNotEmpty) sorted[i].notes,
                ].join(' · '),
                fontSize: fontSize,
              ),
            ],
          ),
      ],
    );
  }

  static pw.Widget _buildLunchesTable(
    HourglassScVisitSchedule v,
    PdfColor headerColor,
    PdfColor border,
    PdfColor altBg, {
    double fontSize = 7.5,
  }) {
    final sorted = List<HourglassScLunchSlot>.from(v.lunches)
      ..sort((a, b) => a.weekday.compareTo(b.weekday));
    return pw.Table(
      border: pw.TableBorder.all(color: border, width: 0.5),
      columnWidths: const {
        0: pw.FlexColumnWidth(1.1),
        1: pw.FlexColumnWidth(0.55),
        2: pw.FlexColumnWidth(1.5),
        3: pw.FlexColumnWidth(1.6),
        4: pw.FlexColumnWidth(1.2),
      },
      children: [
        pw.TableRow(
          decoration: pw.BoxDecoration(color: headerColor),
          children: [
            _tCell(
              'Dia',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Hora',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Anfitrião / Família',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Local',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
            _tCell(
              'Observações',
              bold: true,
              color: PdfColors.white,
              fontSize: fontSize,
            ),
          ],
        ),
        for (var i = 0; i < sorted.length; i++)
          pw.TableRow(
            decoration: pw.BoxDecoration(
              color: i.isOdd ? altBg : PdfColors.white,
            ),
            children: [
              _tCell(
                ScVisitDays.formatDayWithDate(
                  v.tuesdayStartIso,
                  sorted[i].weekday,
                ),
                bold: true,
                fontSize: fontSize,
              ),
              _tCell(sorted[i].time, fontSize: fontSize),
              _tCell(
                sorted[i].hostFamily.trim().isEmpty
                    ? 'A definir'
                    : sorted[i].hostFamily.trim(),
                fontSize: fontSize,
              ),
              _tCell(sorted[i].location, fontSize: fontSize),
              _tCell(sorted[i].notes, fontSize: fontSize),
            ],
          ),
      ],
    );
  }

  static pw.Widget _sectionHeader(String title, PdfColor accent) {
    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: pw.BoxDecoration(
        color: const PdfColor.fromInt(0xFFF1F5F9),
        border: pw.Border(left: pw.BorderSide(color: accent, width: 3)),
      ),
      child: pw.Text(
        title,
        style: pw.TextStyle(
          fontSize: 8.4,
          fontWeight: pw.FontWeight.bold,
          color: accent,
        ),
      ),
    );
  }

  static pw.Widget _compactBandTitle(String title, PdfColor color) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 2),
      child: pw.Text(
        title,
        style: pw.TextStyle(
          fontSize: 7.6,
          fontWeight: pw.FontWeight.bold,
          color: color,
        ),
      ),
    );
  }

  static pw.Widget _infoCard({
    required String title,
    required PdfColor accent,
    required PdfColor border,
    required List<String> lines,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.all(8),
      decoration: pw.BoxDecoration(
        color: const PdfColor.fromInt(0xFFF8FAFC),
        borderRadius: pw.BorderRadius.circular(5),
        border: pw.Border.all(color: border, width: 0.6),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            title,
            style: pw.TextStyle(
              fontSize: 7.8,
              fontWeight: pw.FontWeight.bold,
              color: accent,
            ),
          ),
          pw.SizedBox(height: 4),
          for (final line in lines)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 1.5),
              child: pw.Text(line, style: const pw.TextStyle(fontSize: 7.7)),
            ),
        ],
      ),
    );
  }

  static pw.Widget _pillBadge(String text, PdfColor bg) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: pw.BoxDecoration(
        color: bg,
        borderRadius: pw.BorderRadius.circular(10),
      ),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          fontSize: 7.5,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.white,
        ),
      ),
    );
  }

  static pw.Widget _timelineItem({
    required String time,
    required String badge,
    required PdfColor badgeColor,
    required String title,
    String subtitle = '',
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 5),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 36,
            child: pw.Text(
              time.isEmpty ? '—' : time,
              style: pw.TextStyle(
                fontSize: 7.8,
                fontWeight: pw.FontWeight.bold,
                color: const PdfColor.fromInt(0xFF0F2744),
              ),
            ),
          ),
          pw.Container(
            width: 82,
            margin: const pw.EdgeInsets.only(right: 6),
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 1.5,
            ),
            decoration: pw.BoxDecoration(
              color: badgeColor,
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Text(
              badge,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                fontSize: 6.4,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
            ),
          ),
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  title,
                  style: pw.TextStyle(
                    fontSize: 8.0,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                if (subtitle.trim().isNotEmpty)
                  pw.Text(
                    subtitle,
                    style: pw.TextStyle(
                      fontSize: 7.4,
                      color: const PdfColor.fromInt(0xFF475569),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _tCell(
    String text, {
    bool bold = false,
    PdfColor color = PdfColors.black,
    double fontSize = 7.6,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          fontSize: fontSize,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: color,
        ),
      ),
    );
  }
}
