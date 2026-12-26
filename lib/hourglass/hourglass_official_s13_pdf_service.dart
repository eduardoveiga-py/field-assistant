import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/date_utils.dart';
import '../official_docs/official_doc_fonts.dart';
import 'hourglass_models.dart';

/// Gerador fiel ao formulário oficial **S-13-T 01/22**
/// (*REGISTRO DE DESIGNAÇÃO DE TERRITÓRIO*):
/// - Somente os campos oficiais: `Ano de Serviço`, `Terr. n.º` (ex.: `B01`),
///   `Última data concluída*`, e 4 colunas `Designado para` com
///   `Data da designação` | `Data da conclusão`;
/// - Zero quebras de linha, zero reticências (`...`), zero texto escondido;
/// - 20 linhas por página com paginação automática quando há mais de 20 territórios
///   (ou mais de 4 ciclos para o mesmo território no ano de serviço).
class HourglassOfficialS13PdfService {
  HourglassOfficialS13PdfService._();

  static const int rowsPerPage = 20;
  static const int slotsPerRow = 4;

  /// Retorna apenas o código curto do cartão (ex.: `B01`), nunca localidade ou texto extra.
  static String shortTerritoryCode(String rawNumber) {
    final clean = rawNumber.trim();
    if (clean.isEmpty) return '';
    // Se vier algo como "B01 - Betânia", pega apenas "B01".
    final match = RegExp(r'^([A-Za-zÀ-ÿ0-9\-]+)').firstMatch(clean);
    return match?.group(1) ?? clean;
  }

  /// Mantém o nome em 1 linha legível: se passar de [maxChars], usa apenas o primeiro nome.
  static String compactPublisherName(String rawName, {int maxChars = 14}) {
    final clean = rawName.trim();
    if (clean.isEmpty) return '';
    if (clean.length <= maxChars) return clean;
    final first = clean.split(RegExp(r'\s+')).first;
    return first;
  }

  /// Data no formato padrão brasileiro curto `dd/MM/yyyy` (ou `dd/MM/yy` se muito longa).
  static String formatCellDate(String? rawIso, {bool compactYear = false}) {
    final br = AppDateUtils.formatIsoToBr(rawIso);
    if (br.isEmpty) return '';
    if (compactYear && br.length == 10) {
      return '${br.substring(0, 6)}${br.substring(8, 10)}';
    }
    return br;
  }

  static Future<Uint8List> generateOfficialS13Bytes(
    HourglassWorkspace ws, {
    String? tagFilter,
    Set<String> excludedTags = const {},
    int? serviceYear,
    List<HourglassTerritory>? explicitTerritories,
  }) async {
    final sans = await OfficialDocFonts.loadPdfBundle('lato');
    final pdf = pw.Document(
      title: 'S-13-T 01/22 — Registro de Designação de Território',
      theme: pw.ThemeData.withFont(
        base: sans.base,
        bold: sans.bold,
        italic: sans.italic,
        boldItalic: sans.boldItalic,
        fontFallback: [sans.base, sans.bold],
      ),
    );

    final effectiveList =
        explicitTerritories ??
        ws.territories.where((t) {
          if (t.disabled) return false;
          if (tagFilter != null &&
              tagFilter.trim().isNotEmpty &&
              !t.hasTag(tagFilter)) {
            return false;
          }
          if (excludedTags.any((ex) => t.hasTag(ex))) {
            return false;
          }
          return true;
        }).toList();

    final sortedTerrs = List<HourglassTerritory>.from(effectiveList)
      ..sort(
        (a, b) => HourglassWorkspace.compareNaturalTerritoryNumber(
          a.number,
          b.number,
        ),
      );

    // Monta linhas de dados (um território pode ocupar > 1 linha se tiver > 4 ciclos no ano)
    final allRows =
        <
          ({
            String code,
            String lastCompleted,
            List<HourglassTerritoryRecord?> slots,
          })
        >[];

    final syStart = serviceYear != null
        ? DateTime(serviceYear - 1, 9, 1)
        : null;
    final syEnd = serviceYear != null
        ? DateTime(serviceYear, 8, 31, 23, 59, 59)
        : null;

    for (final t in sortedTerrs) {
      final tRecs =
          ws.territoryRecords.where((r) => r.territoryId == t.id).toList()
            ..sort((a, b) => a.start.compareTo(b.start));

      // Última data concluída ANTERIOR ao Ano de Serviço (ou última concluída geral)
      String lastCompleted = '';
      if (syStart != null) {
        for (final r in tRecs.reversed) {
          final eDt = r.endDate;
          if (eDt != null && eDt.isBefore(syStart)) {
            lastCompleted = formatCellDate(r.end, compactYear: true);
            break;
          }
        }
      } else {
        for (final r in tRecs.reversed) {
          if (r.end != null && r.end!.trim().isNotEmpty) {
            lastCompleted = formatCellDate(r.end, compactYear: true);
            break;
          }
        }
      }

      // Ciclos dentro do Ano de Serviço (ou todos se serviceYear == null)
      final cycleRecs = tRecs.where((r) {
        if (syStart == null || syEnd == null) return true;
        final sDt = r.startDate ?? r.endDate;
        if (sDt == null) return false;
        return !sDt.isBefore(syStart) && !sDt.isAfter(syEnd);
      }).toList();

      final code = shortTerritoryCode(t.number);
      if (cycleRecs.isEmpty) {
        allRows.add((
          code: code,
          lastCompleted: lastCompleted,
          slots: List<HourglassTerritoryRecord?>.filled(slotsPerRow, null),
        ));
      } else {
        for (var i = 0; i < cycleRecs.length; i += slotsPerRow) {
          final chunk = cycleRecs.skip(i).take(slotsPerRow).toList();
          final slots = List<HourglassTerritoryRecord?>.filled(
            slotsPerRow,
            null,
          );
          for (var j = 0; j < chunk.length; j++) {
            slots[j] = chunk[j];
          }
          allRows.add((
            code: i == 0 ? code : '$code*',
            lastCompleted: i == 0 ? lastCompleted : '',
            slots: slots,
          ));
        }
      }
    }

    // Divide em páginas de exatamente 20 linhas (como o S-13-T oficial!)
    final totalPages = allRows.isEmpty
        ? 1
        : ((allRows.length + rowsPerPage - 1) ~/ rowsPerPage);

    const double wTerr = 40;
    const double wLast = 64;
    const double wPair =
        109; // 4 * 109 = 436 -> total 540 pt (cabe perfeito no A4 retrato!)
    const double rowHeight = 31.0;

    final black = PdfColors.black;
    final headerBg = PdfColor.fromInt(0xFFE6E6E6);

    pw.Widget cellText(
      String text, {
      double fontSize = 8.5,
      bool bold = false,
      pw.Alignment alignment = pw.Alignment.center,
    }) {
      if (text.trim().isEmpty) {
        return pw.SizedBox();
      }
      return pw.Container(
        alignment: alignment,
        padding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 1),
        child: pw.FittedBox(
          fit: pw.BoxFit.scaleDown,
          child: pw.Text(
            text,
            maxLines: 1,
            softWrap: false,
            style: pw.TextStyle(
              fontSize: fontSize,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
              color: black,
            ),
          ),
        ),
      );
    }

    for (var pageIdx = 0; pageIdx < totalPages; pageIdx++) {
      final slice = allRows
          .skip(pageIdx * rowsPerPage)
          .take(rowsPerPage)
          .toList();
      while (slice.length < rowsPerPage) {
        slice.add((
          code: '',
          lastCompleted: '',
          slots: List<HourglassTerritoryRecord?>.filled(slotsPerRow, null),
        ));
      }

      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.fromLTRB(27, 28, 27, 22),
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              // Título idêntico ao formulário S-13-T 01/22
              pw.Center(
                child: pw.Text(
                  'REGISTRO DE DESIGNAÇÃO DE TERRITÓRIO',
                  style: pw.TextStyle(
                    fontSize: 13.5,
                    fontWeight: pw.FontWeight.bold,
                    color: black,
                  ),
                ),
              ),
              pw.SizedBox(height: 12),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        'Ano de Serviço: ',
                        style: pw.TextStyle(
                          fontSize: 10.5,
                          fontWeight: pw.FontWeight.bold,
                          color: black,
                        ),
                      ),
                      pw.Container(
                        width: 90,
                        alignment: pw.Alignment.center,
                        decoration: const pw.BoxDecoration(
                          border: pw.Border(bottom: pw.BorderSide(width: 0.9)),
                        ),
                        child: pw.Text(
                          serviceYear != null ? '$serviceYear' : '',
                          style: pw.TextStyle(
                            fontSize: 10.5,
                            fontWeight: pw.FontWeight.bold,
                            color: black,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (totalPages > 1)
                    pw.Text(
                      'Página ${pageIdx + 1}/$totalPages',
                      style: const pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColors.grey700,
                      ),
                    ),
                ],
              ),
              pw.SizedBox(height: 8),

              // Cabeçalho exato da tabela oficial
              pw.Container(
                decoration: pw.BoxDecoration(
                  color: headerBg,
                  border: pw.Border.all(color: black, width: 1.5),
                ),
                child: pw.Row(
                  children: [
                    pw.Container(
                      width: wTerr,
                      height: 36,
                      alignment: pw.Alignment.center,
                      decoration: pw.BoxDecoration(
                        border: pw.Border(
                          right: pw.BorderSide(color: black, width: 1.0),
                        ),
                      ),
                      child: pw.Text(
                        'Terr.\nn.º',
                        textAlign: pw.TextAlign.center,
                        style: pw.TextStyle(
                          fontSize: 8.0,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                    pw.Container(
                      width: wLast,
                      height: 36,
                      alignment: pw.Alignment.center,
                      decoration: pw.BoxDecoration(
                        border: pw.Border(
                          right: pw.BorderSide(color: black, width: 1.5),
                        ),
                      ),
                      child: pw.Text(
                        'Última data\nconcluída*',
                        textAlign: pw.TextAlign.center,
                        style: pw.TextStyle(
                          fontSize: 7.5,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                    for (var s = 0; s < slotsPerRow; s++)
                      pw.Container(
                        width: wPair,
                        height: 36,
                        decoration: pw.BoxDecoration(
                          border: s < slotsPerRow - 1
                              ? pw.Border(
                                  right: pw.BorderSide(
                                    color: black,
                                    width: 1.5,
                                  ),
                                )
                              : null,
                        ),
                        child: pw.Column(
                          children: [
                            pw.Container(
                              height: 15,
                              width: wPair,
                              alignment: pw.Alignment.center,
                              decoration: pw.BoxDecoration(
                                border: pw.Border(
                                  bottom: pw.BorderSide(
                                    color: black,
                                    width: 0.7,
                                  ),
                                ),
                              ),
                              child: pw.Text(
                                'Designado para',
                                style: const pw.TextStyle(fontSize: 7.5),
                              ),
                            ),
                            pw.Expanded(
                              child: pw.Row(
                                children: [
                                  pw.Expanded(
                                    child: pw.Container(
                                      alignment: pw.Alignment.center,
                                      decoration: pw.BoxDecoration(
                                        border: pw.Border(
                                          right: pw.BorderSide(
                                            color: black,
                                            width: 0.7,
                                          ),
                                        ),
                                      ),
                                      child: pw.Text(
                                        'Data da\ndesignação',
                                        textAlign: pw.TextAlign.center,
                                        style: const pw.TextStyle(
                                          fontSize: 6.5,
                                        ),
                                      ),
                                    ),
                                  ),
                                  pw.Expanded(
                                    child: pw.Container(
                                      alignment: pw.Alignment.center,
                                      child: pw.Text(
                                        'Data da\nconclusão',
                                        textAlign: pw.TextAlign.center,
                                        style: const pw.TextStyle(
                                          fontSize: 6.5,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),

              // 20 linhas oficiais idênticas ao modelo S-13-T 01/22
              pw.Container(
                decoration: pw.BoxDecoration(
                  border: pw.Border(
                    left: pw.BorderSide(color: black, width: 1.5),
                    right: pw.BorderSide(color: black, width: 1.5),
                    bottom: pw.BorderSide(color: black, width: 1.5),
                  ),
                ),
                child: pw.Column(
                  children: [
                    for (var rIdx = 0; rIdx < slice.length; rIdx++)
                      pw.Container(
                        height: rowHeight,
                        decoration: pw.BoxDecoration(
                          border: rIdx < slice.length - 1
                              ? pw.Border(
                                  bottom: pw.BorderSide(
                                    color: black,
                                    width: 1.3,
                                  ),
                                )
                              : null,
                        ),
                        child: pw.Row(
                          children: [
                            // Terr. n.º
                            pw.Container(
                              width: wTerr,
                              height: rowHeight,
                              decoration: pw.BoxDecoration(
                                border: pw.Border(
                                  right: pw.BorderSide(
                                    color: black,
                                    width: 1.0,
                                  ),
                                ),
                              ),
                              child: cellText(
                                slice[rIdx].code,
                                fontSize: 9.0,
                                bold: true,
                              ),
                            ),
                            // Última data concluída*
                            pw.Container(
                              width: wLast,
                              height: rowHeight,
                              decoration: pw.BoxDecoration(
                                border: pw.Border(
                                  right: pw.BorderSide(
                                    color: black,
                                    width: 1.5,
                                  ),
                                ),
                              ),
                              child: cellText(
                                slice[rIdx].lastCompleted,
                                fontSize: 8.5,
                              ),
                            ),
                            // 4 pares Designado para + (Designação | Conclusão)
                            for (var s = 0; s < slotsPerRow; s++)
                              () {
                                final rec = slice[rIdx].slots[s];
                                final pubName = rec != null
                                    ? compactPublisherName(
                                        ws.resolvePersonName(rec.userId),
                                      )
                                    : '';
                                final dStart = rec != null
                                    ? formatCellDate(
                                        rec.start,
                                        compactYear: true,
                                      )
                                    : '';
                                final dEnd = rec != null
                                    ? formatCellDate(rec.end, compactYear: true)
                                    : '';
                                return pw.Container(
                                  width: wPair,
                                  height: rowHeight,
                                  decoration: pw.BoxDecoration(
                                    border: s < slotsPerRow - 1
                                        ? pw.Border(
                                            right: pw.BorderSide(
                                              color: black,
                                              width: 1.5,
                                            ),
                                          )
                                        : null,
                                  ),
                                  child: pw.Column(
                                    children: [
                                      pw.Container(
                                        height: 15.5,
                                        width: wPair,
                                        decoration: pw.BoxDecoration(
                                          border: pw.Border(
                                            bottom: pw.BorderSide(
                                              color: black,
                                              width: 0.6,
                                            ),
                                          ),
                                        ),
                                        child: cellText(
                                          pubName,
                                          fontSize: 8.2,
                                          bold: true,
                                        ),
                                      ),
                                      pw.Expanded(
                                        child: pw.Row(
                                          children: [
                                            pw.Expanded(
                                              child: pw.Container(
                                                decoration: pw.BoxDecoration(
                                                  border: pw.Border(
                                                    right: pw.BorderSide(
                                                      color: black,
                                                      width: 0.6,
                                                    ),
                                                  ),
                                                ),
                                                child: cellText(
                                                  dStart,
                                                  fontSize: 7.8,
                                                ),
                                              ),
                                            ),
                                            pw.Expanded(
                                              child: cellText(
                                                dEnd,
                                                fontSize: 7.8,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }(),
                          ],
                        ),
                      ),
                  ],
                ),
              ),

              pw.SizedBox(height: 6),
              pw.Text(
                '*Ao iniciar uma nova folha, use esta coluna para registrar a data em que cada território foi concluído pela última vez.',
                style: const pw.TextStyle(fontSize: 8.0),
              ),
              pw.SizedBox(height: 6),
              pw.Text(
                'S-13-T  01/22',
                style: pw.TextStyle(
                  fontSize: 8.5,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return pdf.save();
  }
}
