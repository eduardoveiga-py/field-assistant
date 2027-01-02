import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../official_docs/official_doc_fonts.dart';
import 'congregation_accounts_models.dart';

/// Tipos oficiais do formulário **S-24-T 05/21** (`RECIBO`).
enum S24ReceiptType {
  donativo('Donativo', 's24_donativos'),
  pagamento('Pagamento', 'despesas'),
  depositoCofre('Depósito no cofre', 's24_donativos'),
  adiantamento('Adiantamento', 'despesas');

  final String label;
  final String targetSlotKey;
  const S24ReceiptType(this.label, this.targetSlotKey);

  /// S-27b Ap. E §1: o fluxo do app oferece apenas Donativo e Pagamento
  /// (as caixas "Depósito no cofre" e "Adiantamento" existem no formulário impresso
  /// oficial, mas não devem ser marcadas no fluxo padrão).
  static const List<S24ReceiptType> appSelectableTypes = [
    S24ReceiptType.donativo,
    S24ReceiptType.pagamento,
  ];

  static S24ReceiptType fromName(String? raw) {
    for (final t in values) {
      if (t.name == raw) return t;
    }
    return S24ReceiptType.donativo;
  }
}

/// Dados estruturados de um recibo **S-24-T 05/21** (persistidos em `s24ReceiptsJson` via E2EE).
class S24ReceiptData {
  final String id;
  final String monthKey; // YYYY-MM (padrão: mês atual)
  final String dateBr; // DD/MM/AAAA
  final S24ReceiptType type;
  final int worldWorkCents; // Donativos — Obra mundial
  final int localCongregationCents; // Donativos — Despesas da congregação local
  final List<({String description, int amountCents})>
  extraLines; // 3 linhas extras
  final String filledBy; // Nome exibido abaixo de (Preenchido por)
  final String checkedBy; // Nome exibido abaixo de (Conferido por)
  final String? linkedDocId;
  final bool isZeroReceipt; // Recibo zerado (§ 12)
  final bool isSection49Adjustment; // Ajuste de diferença (§ 49)

  const S24ReceiptData({
    required this.id,
    required this.monthKey,
    required this.dateBr,
    this.type = S24ReceiptType.donativo,
    this.worldWorkCents = 0,
    this.localCongregationCents = 0,
    this.extraLines = const [
      (description: '', amountCents: 0),
      (description: '', amountCents: 0),
      (description: '', amountCents: 0),
    ],
    this.filledBy = '',
    this.checkedBy = '',
    this.linkedDocId,
    this.isZeroReceipt = false,
    this.isSection49Adjustment = false,
  });

  int get totalCents =>
      worldWorkCents +
      localCongregationCents +
      extraLines.fold<int>(0, (s, e) => s + e.amountCents);

  S24ReceiptData copyWith({
    String? id,
    String? monthKey,
    String? dateBr,
    S24ReceiptType? type,
    int? worldWorkCents,
    int? localCongregationCents,
    List<({String description, int amountCents})>? extraLines,
    String? filledBy,
    String? checkedBy,
    String? linkedDocId,
    bool? isZeroReceipt,
    bool? isSection49Adjustment,
  }) {
    return S24ReceiptData(
      id: id ?? this.id,
      monthKey: monthKey ?? this.monthKey,
      dateBr: dateBr ?? this.dateBr,
      type: type ?? this.type,
      worldWorkCents: worldWorkCents ?? this.worldWorkCents,
      localCongregationCents:
          localCongregationCents ?? this.localCongregationCents,
      extraLines: extraLines ?? this.extraLines,
      filledBy: filledBy ?? this.filledBy,
      checkedBy: checkedBy ?? this.checkedBy,
      linkedDocId: linkedDocId ?? this.linkedDocId,
      isZeroReceipt: isZeroReceipt ?? this.isZeroReceipt,
      isSection49Adjustment:
          isSection49Adjustment ?? this.isSection49Adjustment,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'monthKey': monthKey,
    'dateBr': dateBr,
    'type': type.name,
    'worldWorkCents': worldWorkCents,
    'localCongregationCents': localCongregationCents,
    'extraLines': [
      for (final l in extraLines)
        {'description': l.description, 'amountCents': l.amountCents},
    ],
    'filledBy': filledBy,
    'checkedBy': checkedBy,
    if (linkedDocId != null) 'linkedDocId': linkedDocId,
    if (isZeroReceipt) 'isZeroReceipt': true,
    if (isSection49Adjustment) 'isSection49Adjustment': true,
  };

  factory S24ReceiptData.fromJson(Map<String, dynamic> json) {
    final rawExtras = json['extraLines'];
    final extras = <({String description, int amountCents})>[];
    if (rawExtras is List) {
      for (final e in rawExtras) {
        if (e is Map) {
          extras.add((
            description: e['description']?.toString() ?? '',
            amountCents: (e['amountCents'] as num?)?.toInt() ?? 0,
          ));
        }
      }
    }
    while (extras.length < 3) {
      extras.add((description: '', amountCents: 0));
    }
    return S24ReceiptData(
      id: json['id']?.toString() ?? '',
      monthKey: json['monthKey']?.toString() ?? '',
      dateBr: json['dateBr']?.toString() ?? '',
      type: S24ReceiptType.fromName(json['type']?.toString()),
      worldWorkCents: (json['worldWorkCents'] as num?)?.toInt() ?? 0,
      localCongregationCents:
          (json['localCongregationCents'] as num?)?.toInt() ?? 0,
      extraLines: extras.take(3).toList(),
      filledBy: json['filledBy']?.toString() ?? '',
      checkedBy: json['checkedBy']?.toString() ?? '',
      linkedDocId: json['linkedDocId']?.toString(),
      isZeroReceipt: json['isZeroReceipt'] == true,
      isSection49Adjustment: json['isSection49Adjustment'] == true,
    );
  }
}

/// Gerador vetorial fiel ao formulário oficial **S-24-T 05/21** (`RECIBO`).
/// Layout paisagem 210 × 125 mm, serifa clássica, 2×2 checkboxes, valores alinhados
/// à direita sobre a linha pontilhada, espaçamento calibrado sem vazio esticado,
/// área livre acima das linhas de assinatura (suporta assinatura PNG cadastrada),
/// nome impresso pequeno abaixo da legenda e rodapé `S-24-T  05/21`.
class S24ReceiptPdfService {
  S24ReceiptPdfService._();

  static const PdfPageFormat s24PageFormat = PdfPageFormat(
    210 * PdfPageFormat.mm,
    125 * PdfPageFormat.mm,
  );

  static String _fmtValue(int cents, {bool showZero = false}) {
    if (cents == 0 && !showZero) return '';
    return CongregationAccountsState.formatBrl(cents);
  }

  static Future<Uint8List> generatePdfBytes(
    S24ReceiptData data, {
    Uint8List? filledBySignatureBytes,
    Uint8List? checkedBySignatureBytes,
  }) async {
    final serif = await OfficialDocFonts.loadPdfBundle('pt_serif');
    final pdf = pw.Document(
      title: 'Recibo S-24 (${data.dateBr})',
      theme: pw.ThemeData.withFont(
        base: serif.base,
        bold: serif.bold,
        italic: serif.italic,
        boldItalic: serif.boldItalic,
      ),
    );

    final extras = List<({String description, int amountCents})>.from(
      data.extraLines,
    );
    while (extras.length < 3) {
      extras.add((description: '', amountCents: 0));
    }

    final filledSigImg =
        filledBySignatureBytes != null && filledBySignatureBytes.isNotEmpty
        ? pw.MemoryImage(filledBySignatureBytes)
        : null;
    final checkedSigImg =
        checkedBySignatureBytes != null && checkedBySignatureBytes.isNotEmpty
        ? pw.MemoryImage(checkedBySignatureBytes)
        : null;

    pw.Widget checkboxItem(S24ReceiptType type) {
      final checked =
          data.type == type && S24ReceiptType.appSelectableTypes.contains(type);
      return pw.Row(
        mainAxisSize: pw.MainAxisSize.min,
        children: [
          pw.Container(
            width: 10,
            height: 10,
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.black, width: 0.9),
            ),
            alignment: pw.Alignment.center,
            child: checked
                ? pw.CustomPaint(
                    size: const PdfPoint(8, 8),
                    painter: (PdfGraphics g, PdfPoint s) {
                      g
                        ..setStrokeColor(PdfColors.black)
                        ..setLineWidth(1.3)
                        ..moveTo(1.0, 4.0)
                        ..lineTo(3.2, 1.5)
                        ..lineTo(7.2, 6.8)
                        ..strokePath();
                    },
                  )
                : pw.SizedBox.shrink(),
          ),
          pw.SizedBox(width: 6),
          pw.Text(
            type.label,
            style: pw.TextStyle(font: serif.base, fontSize: 11.8),
          ),
        ],
      );
    }

    pw.Widget dottedValueLine({
      String? text,
      bool bold = false,
      double width = 104,
      pw.Alignment alignment = pw.Alignment.bottomRight,
    }) {
      return pw.Container(
        width: width,
        height: 15,
        padding: const pw.EdgeInsets.only(bottom: 0.8, right: 2),
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(
              color: PdfColors.black,
              width: 0.7,
              style: pw.BorderStyle.dashed,
            ),
          ),
        ),
        alignment: alignment,
        child: (text != null && text.isNotEmpty)
            ? pw.FittedBox(
                fit: pw.BoxFit.scaleDown,
                alignment: alignment,
                child: pw.Text(
                  text,
                  style: pw.TextStyle(
                    font: bold ? serif.bold : serif.base,
                    fontSize: 11.0,
                  ),
                ),
              )
            : pw.SizedBox.shrink(),
      );
    }

    pw.Widget solidDescLine(String label, {bool fixedLabel = false}) {
      if (fixedLabel) {
        return pw.Text(
          label,
          style: pw.TextStyle(font: serif.base, fontSize: 11.8),
        );
      }
      return pw.Container(
        constraints: const pw.BoxConstraints(minHeight: 15),
        padding: const pw.EdgeInsets.only(bottom: 0.8),
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(color: PdfColors.black, width: 0.7),
          ),
        ),
        alignment: pw.Alignment.bottomLeft,
        child: pw.Text(
          label,
          maxLines: 2,
          style: pw.TextStyle(font: serif.base, fontSize: 10.6),
        ),
      );
    }

    pw.Widget amountRow(
      String desc,
      int cents, {
      bool fixedLabel = false,
      bool isTotal = false,
      bool showZero = false,
    }) {
      return pw.Padding(
        padding: pw.EdgeInsets.only(bottom: isTotal ? 0.0 : 5.5),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Expanded(
              child: isTotal
                  ? pw.Align(
                      alignment: pw.Alignment.bottomRight,
                      child: pw.Text(
                        'TOTAL:',
                        style: pw.TextStyle(font: serif.bold, fontSize: 12.0),
                      ),
                    )
                  : solidDescLine(desc, fixedLabel: fixedLabel),
            ),
            pw.SizedBox(width: 16),
            dottedValueLine(
              text: isTotal
                  ? CongregationAccountsState.formatBrl(cents)
                  : _fmtValue(cents, showZero: showZero),
              bold: isTotal,
              alignment: pw.Alignment.bottomRight,
            ),
          ],
        ),
      );
    }

    pw.Widget signatureLine(
      String caption,
      String printedName, {
      pw.ImageProvider? signatureImage,
    }) {
      return pw.Expanded(
        child: pw.Column(
          children: [
            // Espaço livre acima da linha pontilhada para assinatura manuscrita ou PNG cadastrada
            pw.Container(
              width: double.infinity,
              height: 26,
              padding: const pw.EdgeInsets.only(bottom: 1.5),
              decoration: const pw.BoxDecoration(
                border: pw.Border(
                  bottom: pw.BorderSide(
                    color: PdfColors.black,
                    width: 0.7,
                    style: pw.BorderStyle.dashed,
                  ),
                ),
              ),
              alignment: pw.Alignment.bottomCenter,
              child: signatureImage != null
                  ? pw.Image(signatureImage, height: 22, fit: pw.BoxFit.contain)
                  : pw.SizedBox.shrink(),
            ),
            pw.SizedBox(height: 2.5),
            pw.Text(
              caption,
              style: pw.TextStyle(font: serif.base, fontSize: 8.8),
            ),
            if (printedName.trim().isNotEmpty) ...[
              pw.SizedBox(height: 1.0),
              pw.Text(
                printedName.trim(),
                maxLines: 2,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  font: serif.base,
                  fontSize: 7.4,
                  color: PdfColors.grey700,
                ),
              ),
            ],
          ],
        ),
      );
    }

    final showZeroFixed =
        data.isZeroReceipt &&
        data.totalCents == 0 &&
        data.type == S24ReceiptType.donativo;

    pdf.addPage(
      pw.Page(
        pageFormat: s24PageFormat,
        margin: const pw.EdgeInsets.fromLTRB(32, 16, 32, 12),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Center(
              child: pw.Text(
                'RECIBO',
                style: pw.TextStyle(
                  font: serif.bold,
                  fontSize: 18,
                  letterSpacing: 0.4,
                ),
              ),
            ),
            pw.SizedBox(height: 6),
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  flex: 6,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'Escolha o tipo:',
                        style: pw.TextStyle(font: serif.bold, fontSize: 12.0),
                      ),
                      pw.SizedBox(height: 3.5),
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(left: 14),
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Row(
                              children: [
                                pw.SizedBox(
                                  width: 142,
                                  child: checkboxItem(S24ReceiptType.donativo),
                                ),
                                checkboxItem(S24ReceiptType.pagamento),
                              ],
                            ),
                            pw.SizedBox(height: 3),
                            pw.Row(
                              children: [
                                pw.SizedBox(
                                  width: 142,
                                  child: checkboxItem(
                                    S24ReceiptType.depositoCofre,
                                  ),
                                ),
                                checkboxItem(S24ReceiptType.adiantamento),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(width: 12),
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'Data:',
                      style: pw.TextStyle(font: serif.bold, fontSize: 12.0),
                    ),
                    pw.SizedBox(width: 6),
                    dottedValueLine(
                      text: data.dateBr,
                      width: 90,
                      alignment: pw.Alignment.bottomRight,
                    ),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 10),
            pw.Padding(
              padding: const pw.EdgeInsets.only(left: 14),
              child: pw.Column(
                children: [
                  amountRow(
                    'Donativos — Obra mundial',
                    data.worldWorkCents,
                    fixedLabel: true,
                    showZero: showZeroFixed,
                  ),
                  amountRow(
                    'Donativos — Despesas da congregação local',
                    data.localCongregationCents,
                    fixedLabel: true,
                    showZero: showZeroFixed,
                  ),
                  for (final extra in extras)
                    amountRow(extra.description, extra.amountCents),
                  amountRow('', data.totalCents, isTotal: true),
                ],
              ),
            ),
            // Espaçamento vertical calibrado fiel ao S-24-T 05/21 (cabe integralmente em 125mm)
            pw.SizedBox(height: 14),
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                signatureLine(
                  '(Preenchido por)',
                  data.filledBy,
                  signatureImage: filledSigImg,
                ),
                pw.SizedBox(width: 28),
                signatureLine(
                  '(Conferido por)',
                  data.checkedBy,
                  signatureImage: checkedSigImg,
                ),
              ],
            ),
            pw.SizedBox(height: 8),
            pw.Text(
              'S-24-T  05/21',
              style: pw.TextStyle(font: serif.base, fontSize: 9.5),
            ),
          ],
        ),
      ),
    );

    return pdf.save();
  }
}
