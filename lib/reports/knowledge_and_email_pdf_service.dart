import 'dart:convert';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/app_logger.dart';
import '../database/app_database.dart';
import '../inbox/email_html_sanitizer.dart';
import '../inbox/jw_email_service.dart';
import '../knowledge/inline_image_config.dart';
import '../knowledge/note_cover_config.dart';
import '../official_docs/official_doc_fonts.dart';
import '../official_docs/official_doc_models.dart';
import '../reports/binary_file_saver.dart';
import '../sync/media_bytes.dart';

/// Gerador 100% offline e multiplataforma (Web PWA + iOS + Android + Windows) de PDF
/// para E-mails, Capturas do Inbox e todas as abas da Base de Conhecimento.
class KnowledgeAndEmailPdfService {
  KnowledgeAndEmailPdfService._();

  static String sanitizeFileName(String raw, {String fallback = 'documento'}) {
    final clean = raw
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n]+'), '_')
        .replaceAll(RegExp(r'\s+'), '_');
    return clean.isEmpty ? fallback : clean;
  }

  static Future<pw.ThemeData> _buildUnicodePdfTheme() async {
    final sans = await OfficialDocFonts.loadPdfBundle('pt_sans');
    return pw.ThemeData.withFont(
      base: sans.base,
      bold: sans.bold,
      italic: sans.italic,
      boldItalic: sans.boldItalic,
    );
  }

  static String _cleanBodyText(String raw) {
    if (raw.trim().isEmpty) return '';
    final normalizedRaw = raw
        .replaceAll(RegExp(r'</?p\b[^>]*>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</?span\b[^>]*>', caseSensitive: false), '');
    final plain = EmailHtmlSanitizer.extractPlainText(
      normalizedRaw,
      cleanMarkdown: true,
    );
    // Remove emojis fora do plano latino para evitar glifos ausentes nas fontes TTF embutidas.
    return plain
        .replaceAll(
          RegExp(
            r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0E}\u{FE0F}]',
            unicode: true,
          ),
          '',
        )
        .replaceAll(RegExp(r' {2,}'), ' ')
        .trim();
  }

  static List<String> _splitParagraphs(String cleanText) {
    return cleanText
        .split(RegExp(r'\n{2,}'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
  }

  static Future<Uint8List> buildEmailPdfBytes(JwEmailMessage msg) async {
    final theme = await _buildUnicodePdfTheme();
    final pdf = pw.Document(
      title: msg.subject.trim().isEmpty ? '(Sem assunto)' : msg.subject,
      author: EmailHtmlSanitizer.displaySenderName(msg.from),
      theme: theme,
    );

    final rawBody = (msg.bodyHtml != null && msg.bodyHtml!.trim().isNotEmpty)
        ? msg.bodyHtml!
        : msg.bodyText;
    final cleanBody = _cleanBodyText(rawBody);
    final paragraphs = _splitParagraphs(cleanBody);
    final dateFmt = DateFormat('dd/MM/yyyy HH:mm').format(msg.date);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        footer: (ctx) => pw.Container(
          alignment: pw.Alignment.centerRight,
          padding: const pw.EdgeInsets.only(top: 8),
          child: pw.Text(
            'Field Assistant • Página ${ctx.pageNumber} de ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey600),
          ),
        ),
        build: (ctx) => [
          pw.Container(
            padding: const pw.EdgeInsets.only(bottom: 10),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: PdfColors.blue700, width: 1.5),
              ),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  msg.isHubCommunication
                      ? 'CORRESPONDÊNCIA HUB JW / E-MAIL'
                      : 'JW MAIL — CORRESPONDÊNCIA',
                  style: pw.TextStyle(
                    fontSize: 9,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.blue800,
                    letterSpacing: 1.0,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  msg.subject.trim().isEmpty ? '(Sem assunto)' : msg.subject,
                  style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.grey900,
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
              border: pw.Border.all(color: PdfColors.grey300),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                _metaLine('De', msg.from),
                _metaLine('Para', msg.to),
                if (msg.cc.isNotEmpty) _metaLine('CC', msg.cc.join(', ')),
                _metaLine('Data', dateFmt),
                if (msg.folderName != null && msg.folderName!.isNotEmpty)
                  _metaLine('Pasta', msg.folderName!),
                if (msg.tags.isNotEmpty)
                  _metaLine('Tags', msg.tags.map((t) => '#$t').join(' ')),
              ],
            ),
          ),
          pw.SizedBox(height: 16),
          if (paragraphs.isEmpty)
            pw.Text(
              '(Sem conteúdo textual)',
              style: pw.TextStyle(
                fontSize: 11,
                fontStyle: pw.FontStyle.italic,
                color: PdfColors.grey600,
              ),
            )
          else
            for (final p in paragraphs) ...[
              pw.Text(
                p,
                style: const pw.TextStyle(fontSize: 11, lineSpacing: 3),
              ),
              pw.SizedBox(height: 8),
            ],
          if (msg.attachments.isNotEmpty) ...[
            pw.SizedBox(height: 12),
            pw.Divider(color: PdfColors.grey300),
            pw.SizedBox(height: 6),
            pw.Text(
              'Anexos (${msg.attachments.length})',
              style: pw.TextStyle(
                fontSize: 11.5,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.blue900,
              ),
            ),
            pw.SizedBox(height: 4),
            for (final att in msg.attachments)
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 3),
                child: pw.Text(
                  '• ${att['name'] ?? 'anexo'}'
                  '${att['size'] is num ? ' (${((att['size'] as num) / 1024).toStringAsFixed(1)} KB)' : ''}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
              ),
          ],
        ],
      ),
    );
    return pdf.save();
  }

  static Future<String?> exportEmailPdf(JwEmailMessage msg) async {
    final bytes = await buildEmailPdfBytes(msg);
    final fileName =
        '${sanitizeFileName(msg.subject, fallback: 'email_retido')}.pdf';
    return BinaryFileSaver.saveBytes(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/pdf',
      dialogTitle: 'Exportar E-mail em PDF',
    );
  }

  static Future<Uint8List> buildInboxEntryPdfBytes(InboxEntry entry) async {
    final theme = await _buildUnicodePdfTheme();
    final pdf = pw.Document(title: 'Captura do Inbox', theme: theme);
    final dateFmt = DateFormat('dd/MM/yyyy HH:mm').format(entry.capturedAt);
    final paragraphs = _splitParagraphs(_cleanBodyText(entry.content));

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        build: (ctx) => [
          pw.Text(
            'INBOX — CAPTURA (${entry.sourceType.toUpperCase()})',
            style: pw.TextStyle(
              fontSize: 14,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.blue900,
            ),
          ),
          pw.SizedBox(height: 6),
          pw.Text(
            'Capturado em: $dateFmt'
            '${entry.suggestedCategory != null ? ' • Categoria: ${entry.suggestedCategory}' : ''}',
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          pw.Divider(color: PdfColors.blue700),
          pw.SizedBox(height: 10),
          for (final p in paragraphs) ...[
            pw.Text(p, style: const pw.TextStyle(fontSize: 11, lineSpacing: 3)),
            pw.SizedBox(height: 8),
          ],
        ],
      ),
    );
    return pdf.save();
  }

  static Future<String?> exportInboxEntryPdf(InboxEntry entry) async {
    final bytes = await buildInboxEntryPdfBytes(entry);
    final shortId = entry.id.length >= 8 ? entry.id.substring(0, 8) : entry.id;
    return BinaryFileSaver.saveBytes(
      fileName: 'inbox_captura_$shortId.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      dialogTitle: 'Exportar Captura em PDF',
    );
  }

  static pw.Widget _buildCoverBannerForPdf({
    required String title,
    required String itemType,
    required String category,
    required String dateText,
    required NoteCoverConfig cover,
    String? subtitle,
  }) {
    final preset = cover.resolvedPreset ?? NoteCoverConfig.presets.first;
    final startColor = PdfColor.fromInt(preset.startColor.toARGB32());
    final endColor = PdfColor.fromInt(preset.endColor.toARGB32());
    final imgBytes = cover.decodeImageBytes();
    pw.ImageProvider? coverImage;
    if (imgBytes != null) {
      try {
        coverImage = pw.MemoryImage(imgBytes);
      } catch (e, st) {
        AppLogger.debug('Falha ao embutir imagem de capa no PDF: $e', st);
      }
    }

    final metaLine =
        'Categoria: $category • Data: $dateText'
        '${subtitle != null && subtitle.trim().isNotEmpty ? ' • $subtitle' : ''}';

    final overlayText = pw.Padding(
      padding: const pw.EdgeInsets.all(18),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        mainAxisAlignment: pw.MainAxisAlignment.end,
        children: [
          pw.Text(
            'BASE DE CONHECIMENTO — ${itemType.toUpperCase()}',
            style: const pw.TextStyle(
              fontSize: 8.5,
              color: PdfColors.grey200,
              letterSpacing: 0.8,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            title,
            style: pw.TextStyle(
              fontSize: 18,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            metaLine,
            style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey200),
          ),
        ],
      ),
    );

    if (coverImage != null) {
      return pw.ClipRRect(
        horizontalRadius: 10,
        verticalRadius: 10,
        child: pw.SizedBox(
          height: 120,
          width: double.infinity,
          child: pw.Stack(
            children: [
              pw.Positioned.fill(
                child: pw.Image(coverImage, fit: pw.BoxFit.cover),
              ),
              pw.Positioned.fill(
                child: pw.Container(
                  color: const PdfColor(0.05, 0.08, 0.16, 0.56),
                ),
              ),
              pw.Positioned.fill(child: overlayText),
            ],
          ),
        ),
      );
    }

    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.symmetric(vertical: 6),
      decoration: pw.BoxDecoration(
        gradient: pw.LinearGradient(
          colors: [startColor, endColor],
          begin: pw.Alignment.topLeft,
          end: pw.Alignment.bottomRight,
        ),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(10)),
      ),
      child: overlayText,
    );
  }

  static String _stripRichInlineNoise(String raw) {
    return _cleanBodyText(
      raw
          .replaceAll(RegExp(r'</?p\b[^>]*>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'</?span\b[^>]*>', caseSensitive: false), ''),
    );
  }

  static Future<Map<String, OfficialPdfFontBundle>> _loadOptionalPdfFonts(
    String rawContent,
  ) async {
    final map = <String, OfficialPdfFontBundle>{};
    final fontMatches = RegExp(
      r'font-family\s*:\s*([^;"]+)',
      caseSensitive: false,
    ).allMatches(rawContent);
    for (final m in fontMatches) {
      final fam = m.group(1)!.split(',').first.replaceAll("'", '').trim();
      if (fam.isEmpty || map.containsKey(fam)) continue;
      final id = switch (fam.toLowerCase()) {
        'ptserif' => 'pt_serif',
        'caladea' => 'caladea',
        'crimsontext' => 'crimson_text',
        'ptsans' => 'pt_sans',
        'lato' => 'lato',
        'sacramento' => 'sacramento',
        'courgette' => 'courgette',
        _ => null,
      };
      if (id != null) {
        try {
          map[fam] = await OfficialDocFonts.loadPdfBundle(id);
        } catch (e, st) {
          AppLogger.debug('Falha ao carregar fonte PDF ($id): $e', st);
        }
      }
    }
    return map;
  }

  static Future<List<pw.Widget>> _buildRichPdfBodyWidgets(
    String rawContent, {
    required pw.ThemeData theme,
  }) async {
    if (rawContent.trim().isEmpty) {
      return [
        pw.Text(
          'Nenhum conteúdo adicional registrado.',
          style: pw.TextStyle(
            fontSize: 11,
            fontStyle: pw.FontStyle.italic,
            color: PdfColors.grey600,
          ),
        ),
      ];
    }

    final customFonts = await _loadOptionalPdfFonts(rawContent);
    final norm = rawContent.replaceAll('\r\n', '\n');
    final imageMatches = InlineImageConfig.imageRegex.allMatches(norm).toList();
    final widgets = <pw.Widget>[];

    pw.Widget renderTextBlock(String slice, {double availWidth = 523}) {
      final lines = slice.split('\n');
      final items = <pw.Widget>[];
      for (final rawLine in lines) {
        if (rawLine.trim().isEmpty) continue;
        final pM = RegExp(
          r'^<p\b([^>]*)>([\s\S]*)</p>\s*$',
          caseSensitive: false,
        ).firstMatch(rawLine);
        var align = pw.TextAlign.left;
        var marginLeft = 0.0;
        var inner = rawLine;
        if (pM != null) {
          final attrs = pM.group(1) ?? '';
          final alM = RegExp(
            r'text-align\s*:\s*(left|center|right|justify)',
            caseSensitive: false,
          ).firstMatch(attrs);
          align = switch ((alM?.group(1) ?? '').toLowerCase()) {
            'center' => pw.TextAlign.center,
            'right' => pw.TextAlign.right,
            'justify' => pw.TextAlign.justify,
            _ => pw.TextAlign.left,
          };
          final mlM = RegExp(
            r'margin-left\s*:\s*(\d+)px',
            caseSensitive: false,
          ).firstMatch(attrs);
          marginLeft = ((int.tryParse(mlM?.group(1) ?? '') ?? 0) * 0.7)
              .clamp(0, 72)
              .toDouble();
          inner = pM.group(2) ?? '';
        }
        OfficialPdfFontBundle? bundle;
        final famM = RegExp(
          r'font-family\s*:\s*([^;"]+)',
          caseSensitive: false,
        ).firstMatch(inner);
        if (famM != null) {
          final fam = famM
              .group(1)!
              .split(',')
              .first
              .replaceAll("'", '')
              .trim();
          bundle = customFonts[fam];
        }
        final cleanLine = _stripRichInlineNoise(inner);
        if (cleanLine.isEmpty) continue;
        items.add(
          pw.Padding(
            padding: pw.EdgeInsets.only(left: marginLeft, bottom: 5),
            child: pw.Text(
              cleanLine,
              textAlign: align,
              style: pw.TextStyle(
                fontSize: 11,
                lineSpacing: 3,
                font: bundle?.base,
                fontBold: bundle?.bold,
                fontItalic: bundle?.italic,
                fontBoldItalic: bundle?.boldItalic,
              ),
            ),
          ),
        );
      }
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: items,
      );
    }

    Future<pw.MemoryImage?> loadPdfImg(String src) async {
      final trimmed = src.trim();
      if (trimmed.startsWith('data:image')) {
        try {
          final comma = trimmed.indexOf(',');
          if (comma >= 0) {
            return pw.MemoryImage(base64Decode(trimmed.substring(comma + 1)));
          }
        } catch (e, st) {
          AppLogger.debug('Falha ao decodificar data URI em PDF: $e', st);
        }
        return null;
      }
      if (trimmed.isEmpty || trimmed.startsWith('app://')) return null;
      try {
        final bytes = await readMediaBytes(trimmed);
        if (bytes != null && bytes.isNotEmpty) {
          return pw.MemoryImage(bytes);
        }
      } catch (e, st) {
        AppLogger.debug(
          'Falha ao carregar imagem externa em PDF ($trimmed): $e',
          st,
        );
      }
      return null;
    }

    var cursor = 0;
    for (var i = 0; i < imageMatches.length; i++) {
      final m = imageMatches[i];
      if (m.start < cursor) continue;
      if (m.start > cursor) {
        final before = norm.substring(cursor, m.start);
        if (before.trim().isNotEmpty) {
          widgets.add(renderTextBlock(before));
          widgets.add(pw.SizedBox(height: 6));
        }
      }
      final alt = (m.group(1) ?? m.group(3) ?? 'Imagem').trim();
      final parsed = m.group(1) != null
          ? InlineImageConfig.parseMarkdownTarget(m.group(2) ?? '')
          : (src: (m.group(4) ?? '').trim(), config: const InlineImageConfig());
      final pdfImg = await loadPdfImg(parsed.src);
      final imgWidth = (parsed.config.width ?? 220).clamp(90.0, 440.0) * 0.78;
      final imgHeight = (imgWidth * 0.68).clamp(70.0, 220.0);
      final imgWidget = pdfImg != null
          ? pw.Container(
              width: imgWidth,
              height: parsed.config.hasCrop ? imgHeight : null,
              child: pw.Image(pdfImg, fit: pw.BoxFit.contain),
            )
          : pw.Container(
              width: imgWidth,
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.grey400),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
              ),
              child: pw.Text(
                alt.isEmpty ? '[Imagem]' : '[$alt]',
                style: const pw.TextStyle(
                  fontSize: 9.5,
                  color: PdfColors.grey700,
                ),
              ),
            );

      var nextCursor = m.end;
      while (nextCursor < norm.length && norm[nextCursor] == '\n') {
        nextCursor++;
      }

      if (parsed.config.wrapMode == InlineImageWrapMode.left ||
          parsed.config.wrapMode == InlineImageWrapMode.right) {
        final nextImgStart = (i + 1 < imageMatches.length)
            ? imageMatches[i + 1].start
            : norm.length;
        final adjacent = norm.substring(nextCursor, nextImgStart);
        final cleanAdj = _stripRichInlineNoise(adjacent);
        if (cleanAdj.isNotEmpty) {
          // Divide proporcionalmente pelo espaço lateral disponível no PDF
          final charsBeside =
              (((523 - imgWidth - 14) / 5.4) *
                      ((imgHeight / 15).floor().clamp(3, 18)))
                  .round()
                  .clamp(60, cleanAdj.length);
          var split = charsBeside;
          if (split < cleanAdj.length) {
            final sp = cleanAdj.lastIndexOf(' ', split);
            if (sp > 20) split = sp;
          }
          final topText = cleanAdj.substring(0, split).trimRight();
          final bottomText = cleanAdj.substring(split).trimLeft();
          final rowKids = parsed.config.wrapMode == InlineImageWrapMode.right
              ? <pw.Widget>[
                  pw.Expanded(
                    child: pw.Text(
                      topText,
                      style: const pw.TextStyle(fontSize: 11, lineSpacing: 3),
                    ),
                  ),
                  pw.SizedBox(width: 12),
                  imgWidget,
                ]
              : <pw.Widget>[
                  imgWidget,
                  pw.SizedBox(width: 12),
                  pw.Expanded(
                    child: pw.Text(
                      topText,
                      style: const pw.TextStyle(fontSize: 11, lineSpacing: 3),
                    ),
                  ),
                ];
          widgets.add(
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: rowKids,
            ),
          );
          if (bottomText.isNotEmpty) {
            widgets.add(pw.SizedBox(height: 6));
            widgets.add(
              pw.Text(
                bottomText,
                style: const pw.TextStyle(fontSize: 11, lineSpacing: 3),
              ),
            );
          }
          cursor = nextImgStart;
          continue;
        }
      }

      widgets.add(
        parsed.config.wrapMode == InlineImageWrapMode.center
            ? pw.Center(child: imgWidget)
            : imgWidget,
      );
      widgets.add(pw.SizedBox(height: 8));
      cursor = nextCursor;
    }

    if (cursor < norm.length) {
      final tail = norm.substring(cursor);
      if (tail.trim().isNotEmpty) {
        widgets.add(renderTextBlock(tail));
      }
    }
    return widgets;
  }

  static Future<Uint8List> buildSingleItemPdfBytes({
    required String title,
    required String content,
    required String itemType,
    required String category,
    String? subtitle,
    String? url,
    List<String> tags = const [],
    DateTime? updatedAt,
    NoteCoverConfig? cover,
  }) async {
    final theme = await _buildUnicodePdfTheme();
    final pdf = pw.Document(title: title, theme: theme);
    final bodyWidgets = await _buildRichPdfBodyWidgets(content, theme: theme);
    final dateText = updatedAt != null
        ? DateFormat('dd/MM/yyyy').format(updatedAt)
        : DateFormat('dd/MM/yyyy').format(DateTime.now());
    final hasCustomCover = cover != null && cover.hasCustomCover;

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Base de Conhecimento • Página ${ctx.pageNumber} de ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey600),
          ),
        ),
        build: (ctx) => [
          if (hasCustomCover) ...[
            _buildCoverBannerForPdf(
              title: title,
              itemType: itemType,
              category: category,
              dateText: dateText,
              subtitle: subtitle,
              cover: cover,
            ),
            pw.SizedBox(height: 10),
          ] else ...[
            pw.Text(
              'BASE DE CONHECIMENTO — ${itemType.toUpperCase()}',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.blue800,
                letterSpacing: 0.8,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              title,
              style: pw.TextStyle(
                fontSize: 17,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.grey900,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              'Categoria: $category • Data: $dateText'
              '${subtitle != null && subtitle.trim().isNotEmpty ? ' • $subtitle' : ''}',
              style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
            ),
          ],
          if (tags.isNotEmpty) ...[
            pw.SizedBox(height: 3),
            pw.Text(
              'Tags: ${tags.map((t) => '#$t').join(' ')}',
              style: const pw.TextStyle(
                fontSize: 9.5,
                color: PdfColors.blue700,
              ),
            ),
          ],
          if (url != null && url.trim().isNotEmpty) ...[
            pw.SizedBox(height: 3),
            pw.Text(
              'Link: $url',
              style: const pw.TextStyle(
                fontSize: 9.5,
                color: PdfColors.teal700,
              ),
            ),
          ],
          pw.SizedBox(height: 8),
          pw.Divider(color: PdfColors.blue700, thickness: 1.2),
          pw.SizedBox(height: 10),
          ...bodyWidgets,
        ],
      ),
    );
    return pdf.save();
  }

  static Future<String?> exportSingleItemPdf({
    required String title,
    required String content,
    required String itemType,
    required String category,
    String? subtitle,
    String? url,
    List<String> tags = const [],
    DateTime? updatedAt,
    NoteCoverConfig? cover,
  }) async {
    final bytes = await buildSingleItemPdfBytes(
      title: title,
      content: content,
      itemType: itemType,
      category: category,
      subtitle: subtitle,
      url: url,
      tags: tags,
      updatedAt: updatedAt,
      cover: cover,
    );
    return BinaryFileSaver.saveBytes(
      fileName:
          '${sanitizeFileName(title, fallback: itemType.toLowerCase())}.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      dialogTitle: 'Exportar $itemType em PDF',
    );
  }

  static Future<Uint8List> buildNotesListPdfBytes(
    List<KnowledgeNoteEntry> notes, {
    String? filterDescription,
  }) async {
    final theme = await _buildUnicodePdfTheme();
    final pdf = pw.Document(
      title: 'Base de Conhecimento — Notas',
      theme: theme,
    );
    final nowFmt = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Notas • Página ${ctx.pageNumber} de ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey600),
          ),
        ),
        build: (ctx) {
          final widgets = <pw.Widget>[
            _buildCollectionHeader(
              title: 'BASE DE CONHECIMENTO — NOTAS',
              subtitle:
                  '${notes.length} nota(s) • Exportado em $nowFmt${filterDescription != null ? ' • $filterDescription' : ''}',
            ),
          ];
          for (final n in notes) {
            final tags = _decodeTags(n.tags)
                .where((t) => !t.startsWith('research:'))
                .toList();
            final paras = _splitParagraphs(_cleanBodyText(n.content));
            widgets.add(
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 12),
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey300),
                  borderRadius: const pw.BorderRadius.all(
                    pw.Radius.circular(4),
                  ),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      n.title,
                      style: pw.TextStyle(
                        fontSize: 12.5,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.blue900,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      'Categoria: ${n.category} • Atualizado: ${DateFormat('dd/MM/yyyy').format(n.updatedAt)}'
                      '${tags.isNotEmpty ? ' • ${tags.map((t) => '#$t').join(' ')}' : ''}',
                      style: const pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColors.grey600,
                      ),
                    ),
                    pw.SizedBox(height: 6),
                    for (final p in paras) ...[
                      pw.Text(
                        p,
                        style: const pw.TextStyle(
                          fontSize: 10.5,
                          lineSpacing: 2.5,
                        ),
                      ),
                      pw.SizedBox(height: 4),
                    ],
                  ],
                ),
              ),
            );
          }
          return widgets;
        },
      ),
    );
    return pdf.save();
  }

  static Future<String?> exportNotesListPdf(
    List<KnowledgeNoteEntry> notes, {
    String? filterDescription,
  }) async {
    final bytes = await buildNotesListPdfBytes(
      notes,
      filterDescription: filterDescription,
    );
    return BinaryFileSaver.saveBytes(
      fileName: 'base_conhecimento_notas.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      dialogTitle: 'Exportar Notas em PDF',
    );
  }

  static Future<Uint8List> buildQuestionsListPdfBytes(
    List<KnowledgeQuestionEntry> questions, {
    String? filterDescription,
  }) async {
    final theme = await _buildUnicodePdfTheme();
    final pdf = pw.Document(
      title: 'Base de Conhecimento — Perguntas & Dúvidas',
      theme: theme,
    );
    final nowFmt = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Perguntas & Dúvidas • Página ${ctx.pageNumber} de ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey600),
          ),
        ),
        build: (ctx) {
          final widgets = <pw.Widget>[
            _buildCollectionHeader(
              title: 'BASE DE CONHECIMENTO — PERGUNTAS & DÚVIDAS',
              subtitle:
                  '${questions.length} dúvida(s) • Exportado em $nowFmt${filterDescription != null ? ' • $filterDescription' : ''}',
            ),
          ];
          for (final q in questions) {
            final isAnswered = q.status == 'answered';
            final ctxClean = q.context != null
                ? _cleanBodyText(q.context!)
                : '';
            final ansClean = q.answer != null ? _cleanBodyText(q.answer!) : '';
            widgets.add(
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 12),
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey300),
                  borderRadius: const pw.BorderRadius.all(
                    pw.Radius.circular(4),
                  ),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Expanded(
                          child: pw.Text(
                            q.question,
                            style: pw.TextStyle(
                              fontSize: 12,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.grey900,
                            ),
                          ),
                        ),
                        pw.SizedBox(width: 8),
                        pw.Text(
                          isAnswered ? 'Respondida' : 'Em Aberto',
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                            color: isAnswered
                                ? PdfColors.green800
                                : PdfColors.orange800,
                          ),
                        ),
                      ],
                    ),
                    if (ctxClean.isNotEmpty) ...[
                      pw.SizedBox(height: 4),
                      pw.Text(
                        'Contexto: $ctxClean',
                        style: const pw.TextStyle(
                          fontSize: 9.5,
                          color: PdfColors.grey700,
                        ),
                      ),
                    ],
                    if (ansClean.isNotEmpty) ...[
                      pw.SizedBox(height: 5),
                      pw.Text(
                        'Resposta: $ansClean',
                        style: const pw.TextStyle(
                          fontSize: 10.5,
                          lineSpacing: 2.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }
          return widgets;
        },
      ),
    );
    return pdf.save();
  }

  static Future<String?> exportQuestionsListPdf(
    List<KnowledgeQuestionEntry> questions, {
    String? filterDescription,
  }) async {
    final bytes = await buildQuestionsListPdfBytes(
      questions,
      filterDescription: filterDescription,
    );
    return BinaryFileSaver.saveBytes(
      fileName: 'base_conhecimento_duvidas.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      dialogTitle: 'Exportar Dúvidas em PDF',
    );
  }

  static Future<Uint8List> buildDocumentsListPdfBytes(
    List<KnowledgeDocumentEntry> docs, {
    String? filterDescription,
  }) async {
    final theme = await _buildUnicodePdfTheme();
    final pdf = pw.Document(
      title: 'Base de Conhecimento — Documentos',
      theme: theme,
    );
    final nowFmt = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Documentos • Página ${ctx.pageNumber} de ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey600),
          ),
        ),
        build: (ctx) {
          final widgets = <pw.Widget>[
            _buildCollectionHeader(
              title: 'BASE DE CONHECIMENTO — DOCUMENTOS',
              subtitle:
                  '${docs.length} documento(s) • Exportado em $nowFmt${filterDescription != null ? ' • $filterDescription' : ''}',
            ),
          ];
          for (final d in docs) {
            final tags = _decodeTags(d.tags);
            final sizeKb = (d.fileSize / 1024).toStringAsFixed(1);
            final desc = d.description != null
                ? _cleanBodyText(d.description!)
                : '';
            widgets.add(
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 10),
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey300),
                  borderRadius: const pw.BorderRadius.all(
                    pw.Radius.circular(4),
                  ),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      d.title,
                      style: pw.TextStyle(
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.blue900,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      '${d.fileName} (${d.fileType.toUpperCase()}) • $sizeKb KB • Categoria: ${d.category}'
                      '${tags.isNotEmpty ? ' • ${tags.map((t) => '#$t').join(' ')}' : ''}',
                      style: const pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColors.grey600,
                      ),
                    ),
                    if (desc.isNotEmpty) ...[
                      pw.SizedBox(height: 5),
                      pw.Text(
                        desc,
                        style: const pw.TextStyle(
                          fontSize: 10,
                          lineSpacing: 2.2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }
          return widgets;
        },
      ),
    );
    return pdf.save();
  }

  static Future<String?> exportDocumentsListPdf(
    List<KnowledgeDocumentEntry> docs, {
    String? filterDescription,
  }) async {
    final bytes = await buildDocumentsListPdfBytes(
      docs,
      filterDescription: filterDescription,
    );
    return BinaryFileSaver.saveBytes(
      fileName: 'base_conhecimento_documentos.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      dialogTitle: 'Exportar Lista de Documentos em PDF',
    );
  }

  static Future<Uint8List> buildResourcesListPdfBytes(
    List<KnowledgeResourceEntry> resources, {
    String? filterDescription,
  }) async {
    final theme = await _buildUnicodePdfTheme();
    final pdf = pw.Document(
      title: 'Base de Conhecimento — Recursos',
      theme: theme,
    );
    final nowFmt = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Recursos • Página ${ctx.pageNumber} de ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey600),
          ),
        ),
        build: (ctx) {
          final widgets = <pw.Widget>[
            _buildCollectionHeader(
              title: 'BASE DE CONHECIMENTO — RECURSOS',
              subtitle:
                  '${resources.length} recurso(s) • Exportado em $nowFmt${filterDescription != null ? ' • $filterDescription' : ''}',
            ),
          ];
          for (final r in resources) {
            final tags = _decodeTags(r.tags);
            final desc = r.description != null
                ? _cleanBodyText(r.description!)
                : '';
            widgets.add(
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 10),
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey300),
                  borderRadius: const pw.BorderRadius.all(
                    pw.Radius.circular(4),
                  ),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      r.title,
                      style: pw.TextStyle(
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.teal900,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      'Tipo: ${r.resourceType} • Categoria: ${r.category}'
                      '${tags.isNotEmpty ? ' • ${tags.map((t) => '#$t').join(' ')}' : ''}',
                      style: const pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColors.grey600,
                      ),
                    ),
                    if (r.url != null && r.url!.trim().isNotEmpty) ...[
                      pw.SizedBox(height: 3),
                      pw.Text(
                        r.url!,
                        style: const pw.TextStyle(
                          fontSize: 9,
                          color: PdfColors.blue700,
                        ),
                      ),
                    ],
                    if (desc.isNotEmpty) ...[
                      pw.SizedBox(height: 5),
                      pw.Text(
                        desc,
                        style: const pw.TextStyle(
                          fontSize: 10,
                          lineSpacing: 2.2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }
          return widgets;
        },
      ),
    );
    return pdf.save();
  }

  static Future<String?> exportResourcesListPdf(
    List<KnowledgeResourceEntry> resources, {
    String? filterDescription,
  }) async {
    final bytes = await buildResourcesListPdfBytes(
      resources,
      filterDescription: filterDescription,
    );
    return BinaryFileSaver.saveBytes(
      fileName: 'base_conhecimento_recursos.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      dialogTitle: 'Exportar Recursos em PDF',
    );
  }

  static Future<Uint8List> buildOfficialDocsIndexPdfBytes(
    List<OfficialDocumentRecord> docs,
  ) async {
    final theme = await _buildUnicodePdfTheme();
    final pdf = pw.Document(
      title: 'Base de Conhecimento — Cartas & Atas',
      theme: theme,
    );
    final nowFmt = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        build: (ctx) {
          final widgets = <pw.Widget>[
            _buildCollectionHeader(
              title: 'BASE DE CONHECIMENTO — CARTAS & ATAS',
              subtitle: '${docs.length} documento(s) • Exportado em $nowFmt',
            ),
          ];
          for (final d in docs) {
            final cleanBody = _cleanBodyText(d.bodyMarkup);
            widgets.add(
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 10),
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey300),
                  borderRadius: const pw.BorderRadius.all(
                    pw.Radius.circular(4),
                  ),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      d.title,
                      style: pw.TextStyle(
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.blue900,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      '${d.docType.label} • Atualizado em ${DateFormat('dd/MM/yyyy').format(d.updatedAt)}',
                      style: const pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColors.grey600,
                      ),
                    ),
                    if (cleanBody.isNotEmpty) ...[
                      pw.SizedBox(height: 5),
                      pw.Text(
                        cleanBody,
                        style: const pw.TextStyle(
                          fontSize: 10,
                          lineSpacing: 2.2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }
          return widgets;
        },
      ),
    );
    return pdf.save();
  }

  static Future<String?> exportOfficialDocsIndexPdf(
    List<OfficialDocumentRecord> docs,
  ) async {
    final bytes = await buildOfficialDocsIndexPdfBytes(docs);
    return BinaryFileSaver.saveBytes(
      fileName: 'base_conhecimento_cartas_e_atas.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      dialogTitle: 'Exportar Cartas & Atas em PDF',
    );
  }

  static pw.Widget _buildCollectionHeader({
    required String title,
    required String subtitle,
  }) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 14),
      padding: const pw.EdgeInsets.only(bottom: 8),
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          bottom: pw.BorderSide(color: PdfColors.blue700, width: 1.5),
        ),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            title,
            style: pw.TextStyle(
              fontSize: 14,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.blue900,
            ),
          ),
          pw.SizedBox(height: 3),
          pw.Text(
            subtitle,
            style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700),
          ),
        ],
      ),
    );
  }

  static pw.Widget _metaLine(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 2),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 48,
            child: pw.Text(
              '$label:',
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.grey800,
              ),
            ),
          ),
          pw.Expanded(
            child: pw.Text(value, style: const pw.TextStyle(fontSize: 9.5)),
          ),
        ],
      ),
    );
  }

  static List<String> _decodeTags(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString().trim())
            .where((t) => t.isNotEmpty)
            .toList();
      }
    } catch (e, st) {
      AppLogger.debug('Falha ao ler tags JSON no exportador PDF: $e', st);
    }
    return const [];
  }
}
