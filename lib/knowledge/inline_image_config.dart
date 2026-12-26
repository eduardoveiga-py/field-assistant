import 'package:flutter/material.dart';

/// Modo de alinhamento e fluxo de texto ao redor da imagem incorporada.
enum InlineImageWrapMode {
  block('block', 'Abaixo / Bloco'),
  left('left', 'Esquerda (texto ao lado)'),
  right('right', 'Direita (texto ao lado)'),
  center('center', 'Centralizada');

  final String id;
  final String label;
  const InlineImageWrapMode(this.id, this.label);

  static InlineImageWrapMode fromId(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    for (final v in values) {
      if (v.id == clean) return v;
    }
    return InlineImageWrapMode.block;
  }
}

/// Metadados não destrutivos de formatação para imagens no editor e leitor:
/// redimensionamento ([width]), recorte normalizado ([cropRect] 0..1),
/// posicionamento ([anchorLine]) e adaptação de texto ([wrapMode]).
class InlineImageConfig {
  final double? width;
  final InlineImageWrapMode wrapMode;
  final Rect? cropRect;
  final int? anchorLine;

  const InlineImageConfig({
    this.width,
    this.wrapMode = InlineImageWrapMode.block,
    this.cropRect,
    this.anchorLine,
  });

  static final RegExp imageRegex = RegExp(
    r'!\[([^\]]*)\]\(([^\)]+)\)|(?:<u\b[^>]*>)?\[([^\]]*)\]\((app://ref/picture/[^)\s]+)\)(?:</u>)?',
    multiLine: true,
    caseSensitive: false,
  );

  bool get hasCrop =>
      cropRect != null &&
      (cropRect!.left > 0.005 ||
          cropRect!.top > 0.005 ||
          cropRect!.right < 0.995 ||
          cropRect!.bottom < 0.995);

  bool get hasCustomFormatting =>
      width != null || wrapMode != InlineImageWrapMode.block || hasCrop;

  InlineImageConfig copyWith({
    double? width,
    bool clearWidth = false,
    InlineImageWrapMode? wrapMode,
    Rect? cropRect,
    bool clearCrop = false,
    int? anchorLine,
    bool clearAnchor = false,
  }) {
    return InlineImageConfig(
      width: clearWidth ? null : (width ?? this.width),
      wrapMode: wrapMode ?? this.wrapMode,
      cropRect: clearCrop ? null : (cropRect ?? this.cropRect),
      anchorLine: clearAnchor ? null : (anchorLine ?? this.anchorLine),
    );
  }

  String encodeMetadata() {
    final parts = <String>[];
    if (width != null) {
      parts.add('w=${width!.round().clamp(80, 720)}');
    }
    if (wrapMode != InlineImageWrapMode.block) {
      parts.add('wrap=${wrapMode.id}');
    }
    if (hasCrop) {
      final c = cropRect!;
      parts.add(
        'crop=${c.left.toStringAsFixed(3)},${c.top.toStringAsFixed(3)},'
        '${c.right.toStringAsFixed(3)},${c.bottom.toStringAsFixed(3)}',
      );
    }
    return parts.join(';');
  }

  String toMarkdownTarget(String src) {
    final cleanSrc = src.trim();
    if (!hasCustomFormatting) return cleanSrc;
    final meta = encodeMetadata();
    if (meta.isEmpty) return cleanSrc;
    return '$cleanSrc "imgcfg:$meta"';
  }

  static ({String src, InlineImageConfig config}) parseMarkdownTarget(
    String rawInnerParens,
  ) {
    final trimmed = rawInnerParens.trim();
    final cfgMatch = RegExp(
      r'\s+"imgcfg:([^"]*)"\s*$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (cfgMatch == null) {
      return (src: trimmed, config: const InlineImageConfig());
    }
    final cleanSrc = trimmed.substring(0, cfgMatch.start).trim();
    final rawMeta = cfgMatch.group(1) ?? '';
    double? width;
    var wrap = InlineImageWrapMode.block;
    Rect? cropRect;

    for (final token in rawMeta.split(';')) {
      final eq = token.indexOf('=');
      if (eq <= 0) continue;
      final k = token.substring(0, eq).trim().toLowerCase();
      final v = token.substring(eq + 1).trim();
      if (k == 'w') {
        width = double.tryParse(v)?.clamp(80.0, 720.0);
      } else if (k == 'wrap') {
        wrap = InlineImageWrapMode.fromId(v);
      } else if (k == 'crop') {
        final nums = v
            .split(',')
            .map((n) => double.tryParse(n.trim()))
            .toList();
        if (nums.length == 4 && nums.every((e) => e != null)) {
          final l = nums[0]!.clamp(0.0, 0.9);
          final t = nums[1]!.clamp(0.0, 0.9);
          final r = nums[2]!.clamp(l + 0.08, 1.0);
          final b = nums[3]!.clamp(t + 0.08, 1.0);
          cropRect = Rect.fromLTRB(l, t, r, b);
        }
      }
    }

    return (
      src: cleanSrc,
      config: InlineImageConfig(
        width: width,
        wrapMode: wrap,
        cropRect: cropRect,
      ),
    );
  }
}
