import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'official_doc_fonts.dart';
import 'official_doc_models.dart';
import 'official_markup_parser.dart';

/// Gerador 100% offline e multiplataforma (PWA Web + Nativo) de PDF e PNG
/// para todos os 7 estilos visuais de Cartas, Pautas e Atas.
class OfficialDocPdfGenerator {
  OfficialDocPdfGenerator._();

  static PdfColor _hexColor(String hex, PdfColor fallback) {
    final cleaned = hex.trim().replaceFirst('#', '');
    if (cleaned.length != 6) return fallback;
    final val = int.tryParse(cleaned, radix: 16);
    if (val == null) return fallback;
    return PdfColor.fromInt(0xFF000000 | val);
  }

  static Future<Uint8List> generatePdfBytes({
    required OfficialDocumentRecord doc,
    OfficialHeaderProfile? header,
    required String signatureGroupTitle,
    required List<SignerSlot> signers,
  }) async {
    final style = OfficialDocLayoutStyle.fromId(doc.layoutStyleId);
    final fonts = doc.fontSpec;

    final headerFonts = await OfficialDocFonts.loadPdfBundle(
      fonts.headerFontId,
    );
    final metaFonts = await OfficialDocFonts.loadPdfBundle(fonts.metaFontId);
    final bodyFonts = await OfficialDocFonts.loadPdfBundle(fonts.bodyFontId);
    final notoFallback = await OfficialDocFonts.loadPdfBundle('noto_sans');
    final latoFallback = await OfficialDocFonts.loadPdfBundle('lato');
    final caladeaFallback = await OfficialDocFonts.loadPdfBundle('caladea');
    final defaultSigFonts = await OfficialDocFonts.loadPdfBundle(
      fonts.signatureFontId,
    );

    final perSignerFonts = <String, OfficialPdfFontBundle>{};
    for (final s in signers) {
      final fId = s.signatureFontIdOverride;
      if (fId != null && fId.isNotEmpty && !perSignerFonts.containsKey(fId)) {
        perSignerFonts[fId] = await OfficialDocFonts.loadPdfBundle(fId);
      }
    }

    final primaryColor = _hexColor(
      header?.primaryColorHex ?? '#1D4ED8',
      PdfColor.fromInt(0xFF1D4ED8),
    );
    final accentColor = _hexColor(
      header?.accentColorHex ?? '#0F766E',
      PdfColor.fromInt(0xFF0F766E),
    );

    final showHeader =
        doc.includeHeader && header != null && !header.isEmptyHeader;
    final showSignature =
        doc.includeSignature &&
        (signatureGroupTitle.trim().isNotEmpty || signers.isNotEmpty);

    final blocks = OfficialMarkupParser.parseBlocks(doc.bodyMarkup);
    final pdf = pw.Document(
      title: doc.title,
      author: header?.topSubtitle.isNotEmpty == true
          ? header!.topSubtitle
          : 'Ministério Pessoal',
      theme: pw.ThemeData.withFont(
        base: bodyFonts.base,
        bold: bodyFonts.bold,
        italic: bodyFonts.italic,
        boldItalic: bodyFonts.boldItalic,
        fontFallback: [
          notoFallback.base,
          notoFallback.bold,
          latoFallback.base,
          latoFallback.bold,
          caladeaFallback.base,
          caladeaFallback.bold,
        ],
      ),
    );

    final pageTheme = pw.PageTheme(
      pageFormat: PdfPageFormat.a4,
      margin: _marginsForStyle(style),
      buildBackground: (ctx) =>
          _buildPageBackground(style, header, primaryColor, accentColor),
    );

    pdf.addPage(
      pw.MultiPage(
        pageTheme: pageTheme,
        footer: (ctx) => _buildPageFooter(
          style: style,
          header: header,
          metaFonts: metaFonts,
          context: ctx,
        ),
        build: (ctx) {
          final widgets = <pw.Widget>[];

          if (showHeader) {
            widgets.add(
              _buildHeader(
                style: style,
                header: header,
                headerFonts: headerFonts,
                primaryColor: primaryColor,
                accentColor: accentColor,
              ),
            );
            widgets.add(pw.SizedBox(height: 14));
          }

          widgets.add(
            _buildMetadataSection(
              style: style,
              doc: doc,
              metaFonts: metaFonts,
              primaryColor: primaryColor,
              accentColor: accentColor,
            ),
          );
          widgets.add(pw.SizedBox(height: 12));

          widgets.addAll(
            _buildBodyBlocks(
              blocks: blocks,
              fonts: fonts,
              bodyFonts: bodyFonts,
              primaryColor: primaryColor,
              accentColor: accentColor,
            ),
          );

          if (showSignature) {
            widgets.add(pw.SizedBox(height: 18));
            widgets.add(
              _buildSignatureSection(
                style: style,
                groupTitle: signatureGroupTitle,
                signers: signers,
                metaFonts: metaFonts,
                defaultSigFonts: defaultSigFonts,
                perSignerFonts: perSignerFonts,
                primaryColor: primaryColor,
                accentColor: accentColor,
              ),
            );
          }

          return widgets;
        },
      ),
    );

    return pdf.save();
  }

  /// Rasteriza cada página do PDF gerado em PNG fiel (compatível com Web PWA + Nativo).
  static Future<List<Uint8List>> renderPngPages(
    Uint8List pdfBytes, {
    double dpi = 180,
  }) async {
    final pages = <Uint8List>[];
    await for (final raster in Printing.raster(pdfBytes, dpi: dpi)) {
      pages.add(await raster.toPng());
    }
    return pages;
  }

  static pw.EdgeInsets _marginsForStyle(OfficialDocLayoutStyle style) {
    switch (style) {
      case OfficialDocLayoutStyle.editorialModern:
        return const pw.EdgeInsets.fromLTRB(56, 40, 48, 48);
      case OfficialDocLayoutStyle.diplomaticGold:
        return const pw.EdgeInsets.fromLTRB(52, 54, 52, 58);
      case OfficialDocLayoutStyle.stationeryWatermark:
        return const pw.EdgeInsets.fromLTRB(52, 42, 52, 50);
      case OfficialDocLayoutStyle.original:
      case OfficialDocLayoutStyle.classicRefined:
      case OfficialDocLayoutStyle.executiveMinimal:
      case OfficialDocLayoutStyle.contemporaryPanel:
        return const pw.EdgeInsets.fromLTRB(48, 38, 48, 46);
    }
  }

  static pw.Widget _buildPageBackground(
    OfficialDocLayoutStyle style,
    OfficialHeaderProfile? header,
    PdfColor primaryColor,
    PdfColor accentColor,
  ) {
    switch (style) {
      case OfficialDocLayoutStyle.original:
        return pw.FullPage(
          ignoreMargins: true,
          child: pw.Align(
            alignment: pw.Alignment.topCenter,
            child: pw.Container(height: 3.5, color: primaryColor),
          ),
        );
      case OfficialDocLayoutStyle.classicRefined:
        return pw.FullPage(
          ignoreMargins: true,
          child: pw.Align(
            alignment: pw.Alignment.topCenter,
            child: pw.Row(
              children: [
                pw.Expanded(
                  flex: 7,
                  child: pw.Container(height: 9, color: primaryColor),
                ),
                pw.Expanded(
                  flex: 3,
                  child: pw.Container(height: 9, color: accentColor),
                ),
              ],
            ),
          ),
        );
      case OfficialDocLayoutStyle.editorialModern:
        return pw.FullPage(
          ignoreMargins: true,
          child: pw.Align(
            alignment: pw.Alignment.centerLeft,
            child: pw.Container(width: 8, color: primaryColor),
          ),
        );
      case OfficialDocLayoutStyle.stationeryWatermark:
        final mark = header?.topSubtitle.trim().isNotEmpty == true
            ? header!.topSubtitle.trim()
            : 'CORRESPONDÊNCIA';
        return pw.Center(
          child: pw.Transform.rotateBox(
            angle: 0.30,
            child: pw.Opacity(
              opacity: 0.045,
              child: pw.Text(
                mark,
                style: pw.TextStyle(
                  fontSize: 38,
                  fontWeight: pw.FontWeight.bold,
                  color: primaryColor,
                ),
              ),
            ),
          ),
        );
      case OfficialDocLayoutStyle.diplomaticGold:
        final gold = PdfColor.fromInt(0xFFB4832E);
        final navy = PdfColor.fromInt(0xFF0F294A);
        return pw.FullPage(
          ignoreMargins: true,
          child: pw.Padding(
            padding: const pw.EdgeInsets.all(18),
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  children: [
                    pw.Container(height: 2.2, color: navy),
                    pw.SizedBox(height: 2.2),
                    pw.Container(height: 0.8, color: gold),
                  ],
                ),
                pw.Column(
                  children: [
                    pw.Container(height: 0.8, color: gold),
                    pw.SizedBox(height: 2.2),
                    pw.Container(height: 1.8, color: navy),
                  ],
                ),
              ],
            ),
          ),
        );
      case OfficialDocLayoutStyle.executiveMinimal:
      case OfficialDocLayoutStyle.contemporaryPanel:
        return pw.SizedBox();
    }
  }

  static PdfColor _mixPdfColor(PdfColor a, PdfColor b, double t) {
    return PdfColor(
      a.red + (b.red - a.red) * t,
      a.green + (b.green - a.green) * t,
      a.blue + (b.blue - a.blue) * t,
    );
  }

  static pw.Widget? _buildHeaderLogo(
    OfficialHeaderProfile header,
    PdfColor primaryColor,
    PdfColor accentColor, {
    double size = 34,
  }) {
    final b64 = header.logoPngBase64.trim();
    if (b64.isNotEmpty) {
      try {
        final bytes = base64Decode(b64);
        if (bytes.isNotEmpty) {
          return pw.Container(
            width: size,
            height: size,
            alignment: pw.Alignment.center,
            child: pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.contain),
          );
        }
      } catch (_) {}
    }
    final exId = header.logoExampleId.trim();
    if (exId == 'emblema_circular') {
      return pw.CustomPaint(
        size: PdfPoint(size, size),
        painter: (PdfGraphics g, PdfPoint s) {
          final cx = s.x / 2;
          final cy = s.y / 2;
          final r = (s.x < s.y ? s.x : s.y) / 2;
          g
            ..setFillColor(primaryColor)
            ..drawEllipse(cx, cy, r * 0.94, r * 0.94)
            ..fillPath()
            ..setStrokeColor(accentColor)
            ..setLineWidth(r * 0.08)
            ..drawEllipse(cx, cy, r * 0.80, r * 0.80)
            ..strokePath()
            ..setStrokeColor(PdfColors.white)
            ..setLineWidth(r * 0.05)
            ..drawEllipse(cx, cy, r * 0.68, r * 0.68)
            ..strokePath()
            ..setFillColor(PdfColors.white)
            ..moveTo(cx, cy - r * 0.28)
            ..lineTo(cx - r * 0.40, cy - r * 0.16)
            ..lineTo(cx - r * 0.40, cy + r * 0.16)
            ..lineTo(cx, cy + r * 0.04)
            ..lineTo(cx + r * 0.40, cy + r * 0.16)
            ..lineTo(cx + r * 0.40, cy - r * 0.16)
            ..closePath()
            ..fillPath()
            ..setStrokeColor(primaryColor)
            ..setLineWidth(r * 0.05)
            ..drawLine(cx, cy - r * 0.28, cx, cy + r * 0.04)
            ..strokePath()
            ..setFillColor(accentColor)
            ..drawEllipse(cx, cy + r * 0.32, r * 0.11, r * 0.11)
            ..fillPath();
        },
      );
    }
    if (exId == 'monograma_moderno') {
      return pw.CustomPaint(
        size: PdfPoint(size, size),
        painter: (PdfGraphics g, PdfPoint s) {
          final w = s.x;
          final h = s.y;
          g
            ..setFillColor(primaryColor)
            ..drawRRect(
              w * 0.04,
              h * 0.04,
              w * 0.92,
              h * 0.92,
              w * 0.14,
              h * 0.14,
            )
            ..fillPath()
            ..setFillColor(accentColor)
            ..drawRect(w * 0.14, h * 0.14, w * 0.12, h * 0.72)
            ..fillPath()
            ..setFillColor(PdfColors.white)
            ..moveTo(w * 0.36, h * 0.58)
            ..lineTo(w * 0.62, h * 0.80)
            ..lineTo(w * 0.88, h * 0.58)
            ..closePath()
            ..fillPath()
            ..drawRect(w * 0.41, h * 0.24, w * 0.09, h * 0.28)
            ..fillPath()
            ..drawRect(w * 0.57, h * 0.24, w * 0.09, h * 0.28)
            ..fillPath()
            ..drawRect(w * 0.73, h * 0.24, w * 0.09, h * 0.28)
            ..fillPath()
            ..setFillColor(accentColor)
            ..drawRect(w * 0.36, h * 0.14, w * 0.52, h * 0.07)
            ..fillPath();
        },
      );
    }
    return null;
  }

  static pw.Widget _buildHeader({
    required OfficialDocLayoutStyle style,
    required OfficialHeaderProfile header,
    required OfficialPdfFontBundle headerFonts,
    required PdfColor primaryColor,
    required PdfColor accentColor,
  }) {
    final textDark = PdfColor.fromInt(0xFF0F172A);
    final textMuted = PdfColor.fromInt(0xFF475569);
    final logoWidget = _buildHeaderLogo(
      header,
      primaryColor,
      accentColor,
      size: 36,
    );

    if (style == OfficialDocLayoutStyle.diplomaticGold) {
      final gold = PdfColor.fromInt(0xFFB4832E);
      final navy = PdfColor.fromInt(0xFF0F294A);
      final phoneFormatted = OfficialHeaderProfile.formatBrPhone(
        header.contactPhone,
      );
      final emailFormatted = header.legacyContactIsPhone
          ? OfficialHeaderProfile.formatBrPhone(header.contactEmail)
          : header.contactEmail.trim();
      final contactParts = [
        if (header.addressLine1.trim().isNotEmpty) header.addressLine1.trim(),
        if (phoneFormatted.isNotEmpty) phoneFormatted,
        if (emailFormatted.isNotEmpty) emailFormatted,
      ].join('  •  ');
      return pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 10),
        decoration: pw.BoxDecoration(
          border: pw.Border(bottom: pw.BorderSide(color: gold, width: 1.0)),
        ),
        child: pw.Column(
          children: [
            if (logoWidget != null) ...[logoWidget, pw.SizedBox(height: 5)],
            if (header.topSubtitle.trim().isNotEmpty)
              pw.Text(
                header.topSubtitle.toUpperCase(),
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  font: headerFonts.bold,
                  fontSize: 8.8,
                  letterSpacing: 1.4,
                  color: gold,
                ),
              ),
            if (header.mainTitle.trim().isNotEmpty) ...[
              pw.SizedBox(height: 3),
              pw.Text(
                header.mainTitle,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  font: headerFonts.bold,
                  fontSize: 16,
                  color: navy,
                ),
              ),
            ],
            if (contactParts.isNotEmpty) ...[
              pw.SizedBox(height: 3),
              pw.Text(
                contactParts,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  font: headerFonts.base,
                  fontSize: 8.2,
                  color: textMuted,
                ),
              ),
            ],
          ],
        ),
      );
    }

    if (style == OfficialDocLayoutStyle.contemporaryPanel) {
      final panelBg = _mixPdfColor(
        primaryColor,
        PdfColor.fromInt(0xFF0B192C),
        0.58,
      );
      final panelAccent = _mixPdfColor(accentColor, PdfColors.white, 0.58);
      return pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: pw.BoxDecoration(
          color: panelBg,
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Expanded(
              flex: 3,
              child: pw.Row(
                children: [
                  if (logoWidget != null) ...[
                    logoWidget,
                    pw.SizedBox(width: 10),
                  ] else
                    ...[],
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        if (header.topSubtitle.trim().isNotEmpty)
                          pw.Text(
                            header.topSubtitle.toUpperCase(),
                            style: pw.TextStyle(
                              font: headerFonts.bold,
                              fontSize: 8.3,
                              letterSpacing: 1.0,
                              color: panelAccent,
                            ),
                          ),
                        if (header.mainTitle.trim().isNotEmpty) ...[
                          pw.SizedBox(height: 3),
                          pw.Text(
                            header.mainTitle,
                            style: pw.TextStyle(
                              font: headerFonts.bold,
                              fontSize: 15.5,
                              color: PdfColors.white,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Flexible(
              flex: 2,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  if (header.addressLine1.trim().isNotEmpty)
                    pw.Text(
                      header.addressLine1,
                      textAlign: pw.TextAlign.right,
                      style: pw.TextStyle(
                        font: headerFonts.base,
                        fontSize: 8,
                        color: PdfColor.fromInt(0xFFE2E8F0),
                      ),
                    ),
                  if (header.addressLine2.trim().isNotEmpty)
                    pw.Text(
                      header.addressLine2,
                      textAlign: pw.TextAlign.right,
                      style: pw.TextStyle(
                        font: headerFonts.base,
                        fontSize: 8,
                        color: PdfColor.fromInt(0xFFE2E8F0),
                      ),
                    ),
                  if (header.contactPhone.trim().isNotEmpty)
                    pw.Text(
                      OfficialHeaderProfile.formatBrPhone(header.contactPhone),
                      textAlign: pw.TextAlign.right,
                      style: pw.TextStyle(
                        font: headerFonts.bold,
                        fontSize: 8,
                        color: panelAccent,
                      ),
                    ),
                  if (header.contactEmail.trim().isNotEmpty)
                    pw.Text(
                      header.legacyContactIsPhone
                          ? OfficialHeaderProfile.formatBrPhone(
                              header.contactEmail,
                            )
                          : header.contactEmail.trim(),
                      textAlign: pw.TextAlign.right,
                      style: pw.TextStyle(
                        font: headerFonts.bold,
                        fontSize: 8,
                        color: panelAccent,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (style == OfficialDocLayoutStyle.stationeryWatermark) {
      return pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: pw.BoxDecoration(
          color: PdfColor.fromInt(0xFFF8FAFC),
          border: pw.Border(
            top: pw.BorderSide(color: primaryColor, width: 2.0),
            bottom: const pw.BorderSide(
              color: PdfColor.fromInt(0xFF94A3B8),
              width: 0.8,
            ),
          ),
        ),
        child: _twoColHeaderRow(
          header: header,
          headerFonts: headerFonts,
          titleColor: textDark,
          subColor: accentColor,
          rightColor: textMuted,
          emailColor: primaryColor,
        ),
      );
    }

    if (style == OfficialDocLayoutStyle.executiveMinimal) {
      return pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 10),
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(
              color: PdfColor.fromInt(0xFF1E293B),
              width: 1.2,
            ),
          ),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Expanded(
              flex: 3,
              child: pw.Row(
                children: [
                  if (logoWidget != null) ...[
                    logoWidget,
                    pw.SizedBox(width: 8),
                  ],
                  pw.ConstrainedBox(
                    constraints: const pw.BoxConstraints(
                      minWidth: 38,
                      minHeight: 34,
                    ),
                    child: pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      decoration: pw.BoxDecoration(
                        color: primaryColor,
                        borderRadius: const pw.BorderRadius.all(
                          pw.Radius.circular(3),
                        ),
                      ),
                      alignment: pw.Alignment.center,
                      child: pw.Column(
                        mainAxisAlignment: pw.MainAxisAlignment.center,
                        children: [
                          if (header.badgeTitle.trim().isNotEmpty)
                            pw.Text(
                              header.badgeTitle.trim(),
                              style: pw.TextStyle(
                                font: headerFonts.base,
                                fontSize: 6.0,
                                color: PdfColor.fromInt(0xFFE2E8F0),
                              ),
                            ),
                          if (header.extractedCode.isNotEmpty)
                            pw.Text(
                              header.extractedCode,
                              style: pw.TextStyle(
                                font: headerFonts.bold,
                                fontSize: 7.8,
                                color: PdfColors.white,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  pw.SizedBox(width: 10),
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        if (header.topSubtitle.trim().isNotEmpty)
                          pw.Text(
                            header.topSubtitle.toUpperCase(),
                            style: pw.TextStyle(
                              font: headerFonts.bold,
                              fontSize: 8.2,
                              letterSpacing: 0.7,
                              color: primaryColor,
                            ),
                          ),
                        if (header.mainTitle.trim().isNotEmpty)
                          pw.Text(
                            header.mainTitle,
                            style: pw.TextStyle(
                              font: headerFonts.bold,
                              fontSize: 14.5,
                              color: textDark,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(width: 10),
            pw.Flexible(
              flex: 2,
              child: _headerRightAddress(
                header: header,
                headerFonts: headerFonts,
                rightColor: textMuted,
                emailColor: primaryColor,
              ),
            ),
          ],
        ),
      );
    }

    if (style == OfficialDocLayoutStyle.editorialModern) {
      return pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 10),
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(
              color: PdfColor.fromInt(0xFFCBD5E1),
              width: 0.9,
            ),
          ),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Expanded(
              flex: 3,
              child: pw.Row(
                children: [
                  if (logoWidget != null) ...[
                    logoWidget,
                    pw.SizedBox(width: 8),
                  ],
                  pw.Expanded(
                    child: pw.Container(
                      padding: const pw.EdgeInsets.only(left: 9),
                      decoration: pw.BoxDecoration(
                        border: pw.Border(
                          left: pw.BorderSide(color: accentColor, width: 3),
                        ),
                      ),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          if (header.topSubtitle.trim().isNotEmpty)
                            pw.Text(
                              header.topSubtitle.toUpperCase(),
                              style: pw.TextStyle(
                                font: headerFonts.bold,
                                fontSize: 8.3,
                                letterSpacing: 0.8,
                                color: accentColor,
                              ),
                            ),
                          if (header.mainTitle.trim().isNotEmpty)
                            pw.Text(
                              header.mainTitle,
                              style: pw.TextStyle(
                                font: headerFonts.bold,
                                fontSize: 15.5,
                                color: textDark,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(width: 10),
            pw.Flexible(
              flex: 2,
              child: _headerRightAddress(
                header: header,
                headerFonts: headerFonts,
                rightColor: textMuted,
                emailColor: primaryColor,
              ),
            ),
          ],
        ),
      );
    }

    // original & classicRefined: barra dupla abaixo
    return pw.Column(
      children: [
        _twoColHeaderRow(
          header: header,
          headerFonts: headerFonts,
          titleColor: textDark,
          subColor: style == OfficialDocLayoutStyle.original
              ? primaryColor
              : accentColor,
          rightColor: textMuted,
          emailColor: primaryColor,
        ),
        pw.SizedBox(height: 8),
        pw.Container(height: 1.6, color: primaryColor),
        pw.SizedBox(height: 2),
        pw.Container(height: 0.8, color: accentColor),
      ],
    );
  }

  static pw.Widget _twoColHeaderRow({
    required OfficialHeaderProfile header,
    required OfficialPdfFontBundle headerFonts,
    required PdfColor titleColor,
    required PdfColor subColor,
    required PdfColor rightColor,
    required PdfColor emailColor,
  }) {
    final logoWidget = _buildHeaderLogo(header, emailColor, subColor, size: 36);
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        pw.Expanded(
          flex: 3,
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              if (logoWidget != null) ...[logoWidget, pw.SizedBox(width: 10)],
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    if (header.topSubtitle.trim().isNotEmpty)
                      pw.Text(
                        header.topSubtitle.toUpperCase(),
                        style: pw.TextStyle(
                          font: headerFonts.bold,
                          fontSize: 9,
                          letterSpacing: 0.4,
                          color: subColor,
                        ),
                      ),
                    if (header.mainTitle.trim().isNotEmpty) ...[
                      pw.SizedBox(height: 2),
                      pw.Text(
                        header.mainTitle,
                        style: pw.TextStyle(
                          font: headerFonts.bold,
                          fontSize: 15.5,
                          color: titleColor,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        pw.SizedBox(width: 10),
        pw.Flexible(
          flex: 2,
          child: _headerRightAddress(
            header: header,
            headerFonts: headerFonts,
            rightColor: rightColor,
            emailColor: emailColor,
          ),
        ),
      ],
    );
  }

  static pw.Widget _headerRightAddress({
    required OfficialHeaderProfile header,
    required OfficialPdfFontBundle headerFonts,
    required PdfColor rightColor,
    required PdfColor emailColor,
  }) {
    final phoneFormatted = OfficialHeaderProfile.formatBrPhone(
      header.contactPhone,
    );
    final rawEmail = header.contactEmail.trim();
    final emailFormatted = header.legacyContactIsPhone
        ? OfficialHeaderProfile.formatBrPhone(rawEmail)
        : rawEmail;
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        if (header.addressLine1.trim().isNotEmpty)
          pw.Text(
            header.addressLine1,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              font: headerFonts.base,
              fontSize: 8.5,
              color: rightColor,
            ),
          ),
        if (header.addressLine2.trim().isNotEmpty)
          pw.Text(
            header.addressLine2,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              font: headerFonts.base,
              fontSize: 8.5,
              color: rightColor,
            ),
          ),
        if (phoneFormatted.isNotEmpty)
          pw.Text(
            phoneFormatted,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              font: headerFonts.bold,
              fontSize: 8.5,
              color: emailColor,
            ),
          ),
        if (emailFormatted.isNotEmpty)
          pw.Text(
            emailFormatted,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              font: headerFonts.bold,
              fontSize: 8.5,
              color: emailColor,
            ),
          ),
      ],
    );
  }

  static pw.Widget _buildMetadataSection({
    required OfficialDocLayoutStyle style,
    required OfficialDocumentRecord doc,
    required OfficialPdfFontBundle metaFonts,
    required PdfColor primaryColor,
    required PdfColor accentColor,
  }) {
    final textDark = PdfColor.fromInt(0xFF0F172A);
    final textMuted = PdfColor.fromInt(0xFF475569);

    if (doc.docType.isMeeting) {
      return pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(
          color: PdfColor.fromInt(0xFFF8FAFC),
          border: pw.Border(
            left: pw.BorderSide(color: primaryColor, width: 2.5),
            top: const pw.BorderSide(
              color: PdfColor.fromInt(0xFFE2E8F0),
              width: 0.6,
            ),
            right: const pw.BorderSide(
              color: PdfColor.fromInt(0xFFE2E8F0),
              width: 0.6,
            ),
            bottom: const pw.BorderSide(
              color: PdfColor.fromInt(0xFFE2E8F0),
              width: 0.6,
            ),
          ),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              doc.referenceSubject.trim().isNotEmpty
                  ? doc.referenceSubject.trim()
                  : doc.title,
              style: pw.TextStyle(
                font: metaFonts.bold,
                fontSize: 11.5,
                color: primaryColor,
              ),
            ),
            pw.SizedBox(height: 5),
            pw.Wrap(
              spacing: 14,
              runSpacing: 3,
              children: [
                if (doc.meetingDateTime.trim().isNotEmpty)
                  _metaPair(
                    metaFonts,
                    'Data/Horário:',
                    doc.meetingDateTime,
                    textDark,
                    textMuted,
                  ),
                if (doc.meetingLocation.trim().isNotEmpty)
                  _metaPair(
                    metaFonts,
                    'Local:',
                    doc.meetingLocation,
                    textDark,
                    textMuted,
                  ),
                if (doc.participants.trim().isNotEmpty)
                  _metaPair(
                    metaFonts,
                    'Participantes:',
                    doc.participants,
                    textDark,
                    textMuted,
                  ),
                if (doc.openingPrayer.trim().isNotEmpty)
                  _metaPair(
                    metaFonts,
                    'Oração Inicial:',
                    doc.openingPrayer,
                    textDark,
                    textMuted,
                  ),
                if (doc.closingPrayer.trim().isNotEmpty)
                  _metaPair(
                    metaFonts,
                    'Oração Final:',
                    doc.closingPrayer,
                    textDark,
                    textMuted,
                  ),
              ],
            ),
          ],
        ),
      );
    }

    // Metadados de Carta (Apresentação ou Geral)
    if (style == OfficialDocLayoutStyle.editorialModern) {
      return pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(
          color: PdfColor.fromInt(0xFFF8FAFC),
          border: pw.Border(
            left: pw.BorderSide(color: primaryColor, width: 2.8),
            top: const pw.BorderSide(
              color: PdfColor.fromInt(0xFFE2E8F0),
              width: 0.6,
            ),
            right: const pw.BorderSide(
              color: PdfColor.fromInt(0xFFE2E8F0),
              width: 0.6,
            ),
            bottom: const pw.BorderSide(
              color: PdfColor.fromInt(0xFFE2E8F0),
              width: 0.6,
            ),
          ),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Text(
                    'Ref: ${doc.referenceSubject}',
                    style: pw.TextStyle(
                      font: metaFonts.bold,
                      fontSize: 10,
                      color: primaryColor,
                    ),
                  ),
                ),
                if (doc.locationDate.trim().isNotEmpty) ...[
                  pw.SizedBox(width: 12),
                  pw.Flexible(
                    child: pw.Text(
                      doc.locationDate,
                      textAlign: pw.TextAlign.right,
                      style: pw.TextStyle(
                        font: metaFonts.base,
                        fontSize: 8.8,
                        color: textMuted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (doc.recipientLine.trim().isNotEmpty) ...[
              pw.SizedBox(height: 4),
              pw.RichText(
                text: pw.TextSpan(
                  children: [
                    pw.TextSpan(
                      text: 'A/C: ',
                      style: pw.TextStyle(
                        font: metaFonts.bold,
                        fontSize: 9.5,
                        color: textDark,
                      ),
                    ),
                    pw.TextSpan(
                      text: doc.recipientLine,
                      style: pw.TextStyle(
                        font: metaFonts.base,
                        fontSize: 9.5,
                        color: textDark,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    }

    if (style == OfficialDocLayoutStyle.contemporaryPanel) {
      return pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            flex: 6,
            child: pw.Container(
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromInt(0xFFF8FAFC),
                border: pw.Border.all(
                  color: PdfColor.fromInt(0xFFE2E8F0),
                  width: 0.6,
                ),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'DESTINATÁRIO',
                    style: pw.TextStyle(
                      font: metaFonts.bold,
                      fontSize: 7.2,
                      color: accentColor,
                      letterSpacing: 0.7,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    'A/C: ${doc.recipientLine}',
                    style: pw.TextStyle(
                      font: metaFonts.base,
                      fontSize: 9.2,
                      color: textDark,
                    ),
                  ),
                ],
              ),
            ),
          ),
          pw.SizedBox(width: 8),
          pw.Expanded(
            flex: 4,
            child: pw.Container(
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromInt(0xFFF8FAFC),
                border: pw.Border.all(
                  color: PdfColor.fromInt(0xFFE2E8F0),
                  width: 0.6,
                ),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'ASSUNTO & DATA',
                    style: pw.TextStyle(
                      font: metaFonts.bold,
                      fontSize: 7.2,
                      color: accentColor,
                      letterSpacing: 0.7,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    'Ref: ${doc.referenceSubject}',
                    style: pw.TextStyle(
                      font: metaFonts.bold,
                      fontSize: 9.2,
                      color: textDark,
                    ),
                  ),
                  pw.Text(
                    doc.locationDate,
                    style: pw.TextStyle(
                      font: metaFonts.base,
                      fontSize: 8.2,
                      color: textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    // original / classicRefined / executiveMinimal / diplomaticGold / stationeryWatermark
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        if (doc.locationDate.trim().isNotEmpty)
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              doc.locationDate,
              style: pw.TextStyle(
                font: metaFonts.base,
                fontSize: 9.5,
                color: textMuted,
              ),
            ),
          ),
        pw.SizedBox(height: 5),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: doc.recipientLine.trim().isNotEmpty
                  ? pw.RichText(
                      text: pw.TextSpan(
                        children: [
                          pw.TextSpan(
                            text: 'A/C: ',
                            style: pw.TextStyle(
                              font: metaFonts.bold,
                              fontSize: 9.8,
                              color: style == OfficialDocLayoutStyle.original
                                  ? textDark
                                  : primaryColor,
                            ),
                          ),
                          pw.TextSpan(
                            text: doc.recipientLine,
                            style: pw.TextStyle(
                              font: metaFonts.base,
                              fontSize: 9.8,
                              color: textDark,
                            ),
                          ),
                        ],
                      ),
                    )
                  : pw.SizedBox(),
            ),
            if (doc.referenceSubject.trim().isNotEmpty) ...[
              pw.SizedBox(width: 12),
              pw.Flexible(
                child: pw.Container(
                  padding: style == OfficialDocLayoutStyle.classicRefined
                      ? const pw.EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        )
                      : pw.EdgeInsets.zero,
                  decoration: style == OfficialDocLayoutStyle.classicRefined
                      ? pw.BoxDecoration(
                          color: PdfColor.fromInt(0xFFF1F5F9),
                          border: pw.Border(
                            right: pw.BorderSide(
                              color: accentColor,
                              width: 2.2,
                            ),
                          ),
                        )
                      : null,
                  child: pw.Text(
                    'Ref: ${doc.referenceSubject}',
                    textAlign: pw.TextAlign.right,
                    style: pw.TextStyle(
                      font: metaFonts.bold,
                      fontSize: 9.8,
                      color: style == OfficialDocLayoutStyle.diplomaticGold
                          ? PdfColor.fromInt(0xFFB4832E)
                          : (style == OfficialDocLayoutStyle.original
                                ? primaryColor
                                : textDark),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  static pw.Widget _metaPair(
    OfficialPdfFontBundle fonts,
    String label,
    String val,
    PdfColor textDark,
    PdfColor textMuted,
  ) {
    return pw.RichText(
      text: pw.TextSpan(
        children: [
          pw.TextSpan(
            text: '$label ',
            style: pw.TextStyle(
              font: fonts.bold,
              fontSize: 8.8,
              color: textMuted,
            ),
          ),
          pw.TextSpan(
            text: val,
            style: pw.TextStyle(
              font: fonts.base,
              fontSize: 8.8,
              color: textDark,
            ),
          ),
        ],
      ),
    );
  }

  static List<pw.Widget> _buildBodyBlocks({
    required List<OfficialDocBlock> blocks,
    required OfficialFontSpec fonts,
    required OfficialPdfFontBundle bodyFonts,
    required PdfColor primaryColor,
    required PdfColor accentColor,
  }) {
    final textDark = PdfColor.fromInt(0xFF1E293B);
    final align = fonts.justifyBody ? pw.TextAlign.justify : pw.TextAlign.left;
    final out = <pw.Widget>[];

    for (final block in blocks) {
      switch (block.kind) {
        case OfficialBlockKind.heading:
          final hSize = block.headingLevel == 1
              ? fonts.bodyFontSizePt + 3.0
              : (block.headingLevel == 2
                    ? fonts.bodyFontSizePt + 1.5
                    : fonts.bodyFontSizePt + 0.5);
          out.add(
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 6, bottom: 3),
              child: _richRunsWidget(
                block.runs,
                bodyFonts,
                fontSize: hSize,
                forceBold: true,
                color: primaryColor,
                textAlign: pw.TextAlign.left,
              ),
            ),
          );
        case OfficialBlockKind.bulletItem:
          out.add(
            pw.Padding(
              padding: const pw.EdgeInsets.only(left: 10, bottom: 4),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    '•  ',
                    style: pw.TextStyle(
                      font: bodyFonts.bold,
                      fontSize: fonts.bodyFontSizePt,
                      color: accentColor,
                    ),
                  ),
                  pw.Expanded(
                    child: _richRunsWidget(
                      block.runs,
                      bodyFonts,
                      fontSize: fonts.bodyFontSizePt,
                      color: textDark,
                      textAlign: pw.TextAlign.left,
                    ),
                  ),
                ],
              ),
            ),
          );
        case OfficialBlockKind.numberedItem:
          out.add(
            pw.Padding(
              padding: const pw.EdgeInsets.only(left: 10, bottom: 4),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    '${block.numberIndex ?? 1}. ',
                    style: pw.TextStyle(
                      font: bodyFonts.bold,
                      fontSize: fonts.bodyFontSizePt,
                      color: primaryColor,
                    ),
                  ),
                  pw.Expanded(
                    child: _richRunsWidget(
                      block.runs,
                      bodyFonts,
                      fontSize: fonts.bodyFontSizePt,
                      color: textDark,
                      textAlign: pw.TextAlign.left,
                    ),
                  ),
                ],
              ),
            ),
          );
        case OfficialBlockKind.quote:
          out.add(
            pw.Container(
              margin: const pw.EdgeInsets.only(left: 6, bottom: 6, top: 2),
              padding: const pw.EdgeInsets.only(left: 8, top: 2, bottom: 2),
              decoration: pw.BoxDecoration(
                border: pw.Border(
                  left: pw.BorderSide(color: accentColor, width: 2),
                ),
              ),
              child: _richRunsWidget(
                block.runs,
                bodyFonts,
                fontSize: fonts.bodyFontSizePt - 0.3,
                color: PdfColor.fromInt(0xFF475569),
                textAlign: pw.TextAlign.left,
              ),
            ),
          );
        case OfficialBlockKind.divider:
          out.add(
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 6),
              child: pw.Divider(
                thickness: 0.6,
                color: PdfColor.fromInt(0xFFCBD5E1),
              ),
            ),
          );
        case OfficialBlockKind.paragraph:
          out.add(
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 7.5),
              child: _richRunsWidget(
                block.runs,
                bodyFonts,
                fontSize: fonts.bodyFontSizePt,
                color: textDark,
                textAlign: align,
              ),
            ),
          );
      }
    }
    return out;
  }

  static pw.Widget _richRunsWidget(
    List<OfficialTextRun> runs,
    OfficialPdfFontBundle bundle, {
    required double fontSize,
    required PdfColor color,
    required pw.TextAlign textAlign,
    bool forceBold = false,
  }) {
    return pw.RichText(
      textAlign: textAlign,
      text: pw.TextSpan(
        children: [
          for (final r in runs)
            pw.TextSpan(
              text: r.text,
              style: pw.TextStyle(
                font: bundle.pick(
                  isBold: forceBold || r.bold,
                  isItalic: r.italic,
                ),
                fontSize: fontSize,
                lineSpacing: 3.2,
                color: color,
                decoration: r.underline
                    ? pw.TextDecoration.underline
                    : (r.strikethrough
                          ? pw.TextDecoration.lineThrough
                          : pw.TextDecoration.none),
              ),
            ),
        ],
      ),
    );
  }

  static pw.Widget _buildSignatureSection({
    required OfficialDocLayoutStyle style,
    required String groupTitle,
    required List<SignerSlot> signers,
    required OfficialPdfFontBundle metaFonts,
    required OfficialPdfFontBundle defaultSigFonts,
    required Map<String, OfficialPdfFontBundle> perSignerFonts,
    required PdfColor primaryColor,
    required PdfColor accentColor,
  }) {
    final textDark = PdfColor.fromInt(0xFF0F172A);
    final textMuted = PdfColor.fromInt(0xFF64748B);
    final boxed = style == OfficialDocLayoutStyle.editorialModern;

    final rows = <List<SignerSlot>>[];
    for (var i = 0; i < signers.length; i += 3) {
      rows.add(
        signers.sublist(i, (i + 3 > signers.length) ? signers.length : i + 3),
      );
    }

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        if (groupTitle.trim().isNotEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 10),
            child: pw.Text(
              style == OfficialDocLayoutStyle.editorialModern ||
                      style == OfficialDocLayoutStyle.diplomaticGold
                  ? groupTitle.toUpperCase()
                  : groupTitle,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                font: metaFonts.bold,
                fontSize: 9.6,
                letterSpacing: style == OfficialDocLayoutStyle.editorialModern
                    ? 0.9
                    : 0.2,
                color: style == OfficialDocLayoutStyle.original
                    ? textDark
                    : primaryColor,
              ),
            ),
          ),
        for (final rowSlots in rows) ...[
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              for (var idx = 0; idx < rowSlots.length; idx++) ...[
                if (idx > 0) pw.SizedBox(width: 18),
                pw.Expanded(
                  child: _buildSingleSignerCell(
                    slot: rowSlots[idx],
                    metaFonts: metaFonts,
                    sigFonts:
                        (rowSlots[idx].signatureFontIdOverride != null &&
                            perSignerFonts.containsKey(
                              rowSlots[idx].signatureFontIdOverride!,
                            ))
                        ? perSignerFonts[rowSlots[idx]
                              .signatureFontIdOverride!]!
                        : defaultSigFonts,
                    textDark: textDark,
                    textMuted: textMuted,
                    lineColor: style == OfficialDocLayoutStyle.diplomaticGold
                        ? PdfColor.fromInt(0xFFB4832E)
                        : PdfColor.fromInt(0xFF94A3B8),
                    sigColor: PdfColor.fromInt(0xFF0F294A),
                    roleColor: boxed ? accentColor : textMuted,
                    boxed: boxed,
                  ),
                ),
              ],
            ],
          ),
          pw.SizedBox(height: 12),
        ],
      ],
    );
  }

  static pw.Widget _buildSingleSignerCell({
    required SignerSlot slot,
    required OfficialPdfFontBundle metaFonts,
    required OfficialPdfFontBundle sigFonts,
    required PdfColor textDark,
    required PdfColor textMuted,
    required PdfColor lineColor,
    required PdfColor sigColor,
    required PdfColor roleColor,
    required bool boxed,
  }) {
    final scale = slot.signatureScale.clamp(0.4, 3.5).toDouble();
    final offsetY = slot.signatureOffsetY.clamp(-24.0, 24.0).toDouble();
    pw.Widget signatureVisual;
    final b64 = slot.signaturePngBase64Override;
    if (b64 == 'BLANK') {
      // Linha em branco limpa para assinatura manual/arrastável no editor PDF.
      signatureVisual = pw.SizedBox(height: 32 * scale);
    } else if (b64 != null && b64.trim().isNotEmpty) {
      try {
        final imgBytes = base64Decode(b64.trim());
        signatureVisual = pw.SizedBox(
          height: 32 * scale,
          child: pw.Image(pw.MemoryImage(imgBytes), fit: pw.BoxFit.contain),
        );
      } catch (_) {
        signatureVisual = pw.Text(
          slot.name,
          style: pw.TextStyle(
            font: sigFonts.base,
            fontSize: 20 * scale,
            color: sigColor,
          ),
        );
      }
    } else {
      signatureVisual = pw.Text(
        slot.name,
        textAlign: pw.TextAlign.center,
        style: pw.TextStyle(
          font: sigFonts.base,
          fontSize: 20 * scale,
          color: sigColor,
        ),
      );
    }

    final slotBoxHeight = (42.0 * (scale > 1.0 ? scale : 1.0))
        .clamp(40.0, 88.0)
        .toDouble();
    final inner = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Container(
          height: slotBoxHeight,
          alignment: pw.Alignment.bottomCenter,
          padding: pw.EdgeInsets.only(
            bottom: (offsetY < 0 ? 0.0 : offsetY),
            top: (offsetY > 0 ? 0.0 : -offsetY),
          ),
          child: pw.FittedBox(fit: pw.BoxFit.scaleDown, child: signatureVisual),
        ),
        pw.SizedBox(height: 2),
        pw.Container(height: 0.75, color: lineColor),
        pw.SizedBox(height: 3),
        pw.Text(
          slot.name,
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
            font: metaFonts.bold,
            fontSize: 8.8,
            color: textDark,
          ),
        ),
        if (slot.role.trim().isNotEmpty)
          pw.Text(
            slot.role,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              font: metaFonts.base,
              fontSize: 7.8,
              color: roleColor,
            ),
          ),
      ],
    );

    if (!boxed) return inner;
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: pw.BoxDecoration(
        color: PdfColor.fromInt(0xFFF8FAFC),
        border: pw.Border.all(color: PdfColor.fromInt(0xFFE2E8F0), width: 0.6),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(3)),
      ),
      child: inner,
    );
  }

  static pw.Widget _buildPageFooter({
    required OfficialDocLayoutStyle style,
    required OfficialHeaderProfile? header,
    required OfficialPdfFontBundle metaFonts,
    required pw.Context context,
  }) {
    final showPages =
        (header?.showPageNumbers ?? false) ||
        style != OfficialDocLayoutStyle.original;
    final note = header?.footerNote.trim() ?? '';
    if (!showPages && note.isEmpty) return pw.SizedBox();

    return pw.Container(
      margin: const pw.EdgeInsets.only(top: 10),
      padding: const pw.EdgeInsets.only(top: 6),
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          top: pw.BorderSide(color: PdfColor.fromInt(0xFFE2E8F0), width: 0.5),
        ),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            child: pw.Text(
              note.isNotEmpty ? note : (header?.topSubtitle ?? ''),
              softWrap: true,
              textAlign: pw.TextAlign.left,
              style: pw.TextStyle(
                font: metaFonts.base,
                fontSize: 7.4,
                lineSpacing: 1.5,
                color: PdfColor.fromInt(0xFF64748B),
              ),
            ),
          ),
          if (showPages) ...[
            pw.SizedBox(width: 14),
            pw.Text(
              'Página ${context.pageNumber} de ${context.pagesCount}',
              style: pw.TextStyle(
                font: metaFonts.base,
                fontSize: 7.4,
                color: PdfColor.fromInt(0xFF64748B),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
