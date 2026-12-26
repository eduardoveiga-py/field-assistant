import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/date_utils.dart';
import '../official_docs/official_doc_fonts.dart';
import 'hourglass_models.dart';

/// Gerador de Relatório Completo em PDF dos Publicadores:
/// - Agrupado por Grupo de Campo (com Superintendente & Ajudante) + Sem Grupo;
/// - Nome completo, endereço completo, telefones (celular/casa/outro), e-mail,
///   nascimento/batismo (DD/MM/AAAA), contatos de emergência, etiquetas e observações;
/// - Resumo numérico no topo (Total, Ativos, Anciãos, Servos, Pioneiros, Inativos/Mudados).
class HourglassPublishersPdfService {
  HourglassPublishersPdfService._();

  static Future<Uint8List> generatePublishersDirectoryPdf(
    HourglassWorkspace ws, {
    bool includeInactive = true,
    bool includeMovedOut = true,
    bool includeEmergencyContacts = true,
    bool includeDates = true,
    bool includeNotesAndTags = true,
    int? onlyGroupId,
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final pdf = pw.Document(
      title: 'Relatório Completo de Publicadores — ${ws.congregation.name}',
      author: ws.congregation.name,
      theme: pw.ThemeData.withFont(
        base: sans.base,
        bold: sans.bold,
        italic: sans.italic,
        boldItalic: sans.boldItalic,
        fontFallback: [sans.base, sans.bold],
      ),
    );

    final navy = PdfColor.fromInt(0xFF0F172A);
    final accent = PdfColor.fromInt(0xFF1D4ED8);
    final slate = PdfColor.fromInt(0xFF475569);
    final lightBg = PdfColor.fromInt(0xFFF8FAFC);
    final border = PdfColor.fromInt(0xFFCBD5E1);

    final todayBr = AppDateUtils.formatDate(DateTime.now());
    final activePubs = ws.publishers.where((p) => !p.isInactive).toList();
    final elders = activePubs.where((p) => p.isElder).length;
    final ms = activePubs.where((p) => p.isMs).length;
    final pioneers = activePubs
        .where(
          (p) =>
              p.isSpecialPioneer ||
              p.isRegularPioneer ||
              p.isContinuousAuxPioneer,
        )
        .length;

    final groups =
        ws.resolvedFsGroups
            .where((g) => onlyGroupId == null || g.id == onlyGroupId)
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));

    String resolveName(int? id) {
      if (id == null || id <= 0) return '—';
      final found = ws.publishers.where((p) => p.id == id).firstOrNull;
      return found?.fullName ?? '—';
    }

    String phoneSummary(HourglassPublisher p) {
      final parts = <String>[
        if (p.cellphone.trim().isNotEmpty) 'Cel: ${p.cellphone.trim()}',
        if (p.homephone.trim().isNotEmpty) 'Casa: ${p.homephone.trim()}',
        if (p.otherphone.trim().isNotEmpty) 'Outro: ${p.otherphone.trim()}',
      ];
      return parts.isEmpty ? '—' : parts.join(' · ');
    }

    String roleLabel(HourglassPublisher p) {
      final roles = <String>[
        if (p.isElder) 'Ancião',
        if (p.isMs) 'Servo Min.',
        if (p.isSpecialPioneer) 'Pion. Especial',
        if (p.isRegularPioneer) 'Pion. Regular',
        if (p.isContinuousAuxPioneer) 'Pion. Aux. Cont.',
      ];
      return roles.isEmpty ? 'Publicador' : roles.join(', ');
    }

    pw.Widget publisherCard(HourglassPublisher p) {
      final addr = ws.formatPublisherAddress(p);
      final phones = phoneSummary(p);
      final birthBr = AppDateUtils.formatIsoToBr(p.birth);
      final baptBr = AppDateUtils.formatIsoToBr(p.baptism);

      return pw.Container(
        margin: const pw.EdgeInsets.only(bottom: 5),
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: pw.BoxDecoration(
          color: p.isInactive ? PdfColor.fromInt(0xFFF1F5F9) : PdfColors.white,
          border: pw.Border.all(color: border, width: 0.7),
          borderRadius: pw.BorderRadius.circular(4),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Expanded(
                  child: pw.Text(
                    p.fullName,
                    style: pw.TextStyle(
                      fontSize: 9.5,
                      fontWeight: pw.FontWeight.bold,
                      color: navy,
                    ),
                  ),
                ),
                pw.Text(
                  p.isInactive ? 'Inativo' : roleLabel(p),
                  style: pw.TextStyle(
                    fontSize: 8.0,
                    fontWeight: pw.FontWeight.bold,
                    color: p.isInactive ? PdfColors.red700 : accent,
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 2),
            pw.Text(
              'Tel: $phones${p.email.trim().isNotEmpty ? ' · E-mail: ${p.email.trim()}' : ''}',
              style: pw.TextStyle(fontSize: 8.0, color: slate),
            ),
            if (addr.trim().isNotEmpty)
              pw.Text(
                'Endereço: $addr',
                style: pw.TextStyle(fontSize: 8.0, color: navy),
              ),
            if (includeDates && (birthBr.isNotEmpty || baptBr.isNotEmpty))
              pw.Text(
                [
                  if (birthBr.isNotEmpty) 'Nascimento: $birthBr',
                  if (baptBr.isNotEmpty) 'Batismo: $baptBr',
                ].join(' · '),
                style: pw.TextStyle(fontSize: 7.8, color: slate),
              ),
            if (includeEmergencyContacts && p.emergencyContacts.isNotEmpty)
              pw.Padding(
                padding: const pw.EdgeInsets.only(top: 1.5),
                child: pw.Text(
                  'Emergência: ${p.emergencyContacts.map((e) {
                    final name = (e['name'] ?? '').toString().trim();
                    final rel = (e['relation'] ?? e['relationship'] ?? '').toString().trim();
                    final tel = (e['phone'] ?? e['cellphone'] ?? e['homephone'] ?? '').toString().trim();
                    return [if (name.isNotEmpty) name, if (rel.isNotEmpty) '($rel)', if (tel.isNotEmpty) tel].join(' ');
                  }).where((s) => s.trim().isNotEmpty).join(' | ')}',
                  style: pw.TextStyle(
                    fontSize: 7.7,
                    color: PdfColor.fromInt(0xFFB91C1C),
                  ),
                ),
              ),
            if (includeNotesAndTags &&
                (p.extraTags.isNotEmpty || p.comments.trim().isNotEmpty))
              pw.Text(
                [
                  if (p.extraTags.isNotEmpty) 'Tags: ${p.extraTags.join(', ')}',
                  if (p.comments.trim().isNotEmpty)
                    'Obs.: ${p.comments.trim()}',
                ].join(' · '),
                style: pw.TextStyle(
                  fontSize: 7.5,
                  color: slate,
                  fontStyle: pw.FontStyle.italic,
                ),
              ),
          ],
        ),
      );
    }

    final groupedIds = <int>{};
    final widgets = <pw.Widget>[];

    // Cabeçalho institucional
    widgets.add(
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
                  'RELATÓRIO COMPLETO DE PUBLICADORES',
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 13.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Text(
                  '${ws.congregation.name}${ws.congregation.number > 0 ? ' (${ws.congregation.number})' : ''} · Emitido em $todayBr',
                  style: const pw.TextStyle(
                    color: PdfColors.grey300,
                    fontSize: 9.0,
                  ),
                ),
              ],
            ),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text(
                  'Ativos: ${activePubs.length} · Total: ${ws.publishers.length}',
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 9.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Text(
                  'Anciãos: $elders · Servos: $ms · Pioneiros: $pioneers',
                  style: const pw.TextStyle(
                    color: PdfColors.grey300,
                    fontSize: 8.5,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    widgets.add(pw.SizedBox(height: 10));

    // Seções por Grupo de Campo
    for (final g in groups) {
      final members = ws.publishers.where((p) {
        if (!includeInactive && p.isInactive) return false;
        return g.memberIds.contains(p.id) ||
            (!p.isExplicitlyUngrouped && p.groupId == g.id);
      }).toList()..sort((a, b) => a.fullName.compareTo(b.fullName));
      for (final m in members) {
        groupedIds.add(m.id);
      }

      widgets.add(
        pw.Container(
          margin: const pw.EdgeInsets.only(top: 6, bottom: 5),
          padding: const pw.EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: pw.BoxDecoration(
            color: lightBg,
            border: pw.Border(
              left: pw.BorderSide(color: accent, width: 3.5),
              top: pw.BorderSide(color: border, width: 0.6),
              right: pw.BorderSide(color: border, width: 0.6),
              bottom: pw.BorderSide(color: border, width: 0.6),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                '${g.name} (${members.length})',
                style: pw.TextStyle(
                  fontSize: 10.5,
                  fontWeight: pw.FontWeight.bold,
                  color: navy,
                ),
              ),
              pw.Text(
                'Sup.: ${resolveName(g.overseerId)} · Ajud.: ${resolveName(g.assistantId)}',
                style: pw.TextStyle(fontSize: 8.0, color: slate),
              ),
            ],
          ),
        ),
      );
      if (members.isEmpty) {
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(left: 8, bottom: 6),
            child: pw.Text(
              'Nenhum publicador neste grupo.',
              style: pw.TextStyle(
                fontSize: 8.0,
                color: slate,
                fontStyle: pw.FontStyle.italic,
              ),
            ),
          ),
        );
      } else {
        for (final m in members) {
          widgets.add(publisherCard(m));
        }
      }
    }

    // Sem grupo
    if (onlyGroupId == null) {
      final ungrouped = ws.publishers.where((p) {
        if (!includeInactive && p.isInactive) return false;
        return !groupedIds.contains(p.id);
      }).toList()..sort((a, b) => a.fullName.compareTo(b.fullName));
      if (ungrouped.isNotEmpty) {
        widgets.add(
          pw.Container(
            margin: const pw.EdgeInsets.only(top: 8, bottom: 5),
            padding: const pw.EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: pw.BoxDecoration(
              color: lightBg,
              border: pw.Border(
                left: pw.BorderSide(color: slate, width: 3.5),
                top: pw.BorderSide(color: border, width: 0.6),
                right: pw.BorderSide(color: border, width: 0.6),
                bottom: pw.BorderSide(color: border, width: 0.6),
              ),
            ),
            child: pw.Text(
              'Sem Grupo (${ungrouped.length})',
              style: pw.TextStyle(
                fontSize: 10.5,
                fontWeight: pw.FontWeight.bold,
                color: navy,
              ),
            ),
          ),
        );
        for (final m in ungrouped) {
          widgets.add(publisherCard(m));
        }
      }
    }

    // Mudaram-se / desligados
    if (includeMovedOut && onlyGroupId == null && ws.notPublishers.isNotEmpty) {
      final moved = List<HourglassNotPublisher>.from(ws.notPublishers)
        ..sort((a, b) => a.fullName.compareTo(b.fullName));
      widgets.add(
        pw.Container(
          margin: const pw.EdgeInsets.only(top: 8, bottom: 5),
          padding: const pw.EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: pw.BoxDecoration(
            color: PdfColor.fromInt(0xFFFEF2F2),
            border: pw.Border(
              left: pw.BorderSide(color: PdfColors.red700, width: 3.5),
            ),
          ),
          child: pw.Text(
            'Mudaram-se / Não Publicadores (${moved.length})',
            style: pw.TextStyle(
              fontSize: 10.0,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.red900,
            ),
          ),
        ),
      );
      for (final np in moved) {
        widgets.add(
          pw.Container(
            margin: const pw.EdgeInsets.only(bottom: 3),
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: border, width: 0.5),
              borderRadius: pw.BorderRadius.circular(3),
            ),
            child: pw.Text(
              '${np.fullName}${np.phone.trim().isNotEmpty ? ' · Tel: ${np.phone.trim()}' : ''}',
              style: pw.TextStyle(fontSize: 8.2, color: slate),
            ),
          ),
        );
      }
    }

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(26, 26, 26, 26),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Página ${ctx.pageNumber}/${ctx.pagesCount} · Field Assistant',
            style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey600),
          ),
        ),
        build: (_) => widgets,
      ),
    );

    return pdf.save();
  }
}
