import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../knowledge/inline_image_config.dart';
import 'app_inline_image_view.dart';

class InlineImageFormatResult {
  final InlineImageConfig config;
  final int anchorLine;
  final String alt;

  const InlineImageFormatResult({
    required this.config,
    required this.anchorLine,
    required this.alt,
  });
}

/// Diálogo completo de formatação de imagem incorporada:
/// - Redimensionamento (largura e predefinições)
/// - Recorte interativo (proporções rápidas + ajustes finos de borda)
/// - Adaptação e alinhamento do texto (esquerda/direita lado a lado ou bloco)
/// - Movimentação de posição dentro dos parágrafos do texto.
Future<InlineImageFormatResult?> showInlineImageFormatDialog(
  BuildContext context, {
  required String src,
  required String initialAlt,
  required InlineImageConfig initialConfig,
  required int initialAnchorLine,
  required int totalLines,
}) {
  return showDialog<InlineImageFormatResult>(
    context: context,
    builder: (ctx) => _InlineImageFormatDialog(
      src: src,
      initialAlt: initialAlt,
      initialConfig: initialConfig,
      initialAnchorLine: initialAnchorLine,
      totalLines: totalLines,
    ),
  );
}

class _InlineImageFormatDialog extends StatefulWidget {
  final String src;
  final String initialAlt;
  final InlineImageConfig initialConfig;
  final int initialAnchorLine;
  final int totalLines;

  const _InlineImageFormatDialog({
    required this.src,
    required this.initialAlt,
    required this.initialConfig,
    required this.initialAnchorLine,
    required this.totalLines,
  });

  @override
  State<_InlineImageFormatDialog> createState() =>
      _InlineImageFormatDialogState();
}

class _InlineImageFormatDialogState extends State<_InlineImageFormatDialog> {
  late final TextEditingController _altCtrl;
  late double _width;
  late InlineImageWrapMode _wrapMode;
  late double _cropLeft;
  late double _cropTop;
  late double _cropRight;
  late double _cropBottom;
  late int _anchorLine;

  @override
  void initState() {
    super.initState();
    _altCtrl = TextEditingController(text: widget.initialAlt);
    _width = (widget.initialConfig.width ?? 220).clamp(110.0, 480.0);
    _wrapMode = widget.initialConfig.wrapMode;
    final c = widget.initialConfig.cropRect ?? const Rect.fromLTRB(0, 0, 1, 1);
    _cropLeft = c.left.clamp(0.0, 0.85);
    _cropTop = c.top.clamp(0.0, 0.85);
    _cropRight = c.right.clamp(_cropLeft + 0.1, 1.0);
    _cropBottom = c.bottom.clamp(_cropTop + 0.1, 1.0);
    _anchorLine = widget.initialAnchorLine.clamp(
      0,
      widget.totalLines > 0 ? widget.totalLines : 0,
    );
  }

  @override
  void dispose() {
    _altCtrl.dispose();
    super.dispose();
  }

  InlineImageConfig get _previewConfig => InlineImageConfig(
    width: _width,
    wrapMode: _wrapMode,
    cropRect: Rect.fromLTRB(_cropLeft, _cropTop, _cropRight, _cropBottom),
    anchorLine: _anchorLine,
  );

  void _applyCropPreset(String kind) {
    setState(() {
      switch (kind) {
        case 'square':
          _cropLeft = 0.15;
          _cropRight = 0.85;
          _cropTop = 0.05;
          _cropBottom = 0.95;
          break;
        case 'wide':
          _cropLeft = 0.0;
          _cropRight = 1.0;
          _cropTop = 0.18;
          _cropBottom = 0.82;
          break;
        case 'center_zoom':
          _cropLeft = 0.15;
          _cropTop = 0.15;
          _cropRight = 0.85;
          _cropBottom = 0.85;
          break;
        case 'original':
        default:
          _cropLeft = 0.0;
          _cropTop = 0.0;
          _cropRight = 1.0;
          _cropBottom = 1.0;
          break;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final primary = AppTheme.primaryColor(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final maxAnchor = widget.totalLines > 0 ? widget.totalLines : 0;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 650),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Icon(Icons.photo_size_select_large, color: primary),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Formatar Imagem no Texto',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Pré-visualização ao vivo com recorte e largura
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF0F172A)
                            : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isDark
                              ? const Color(0xFF334155)
                              : const Color(0xFFE2E8F0),
                        ),
                      ),
                      child: Align(
                        alignment: _wrapMode == InlineImageWrapMode.right
                            ? Alignment.centerRight
                            : (_wrapMode == InlineImageWrapMode.center
                                  ? Alignment.center
                                  : Alignment.centerLeft),
                        child: SizedBox(
                          width: _width.clamp(110.0, 320.0),
                          child: AppInlineImageView(
                            src: widget.src,
                            alt: _altCtrl.text.trim(),
                            config: _previewConfig,
                            maxHeight: 150,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('input_img_format_alt'),
                      controller: _altCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Legenda da imagem',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Alinhamento & texto adaptado
                    const Text(
                      'Alinhamento e Adaptação do Texto',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final mode in InlineImageWrapMode.values)
                          ChoiceChip(
                            key: Key('chip_img_wrap_${mode.id}'),
                            label: Text(
                              mode.label,
                              style: const TextStyle(fontSize: 12),
                            ),
                            selected: _wrapMode == mode,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => setState(() => _wrapMode = mode),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Dimensionamento
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Tamanho (Largura)',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        Text(
                          '${_width.round()} px',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: primary,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      key: const Key('slider_img_width'),
                      min: 110,
                      max: 480,
                      divisions: 37,
                      value: _width,
                      onChanged: (v) => setState(() => _width = v),
                    ),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final preset in const [
                          (label: 'Pequena (150px)', w: 150.0),
                          (label: 'Média (220px)', w: 220.0),
                          (label: 'Grande (340px)', w: 340.0),
                        ])
                          ActionChip(
                            label: Text(
                              preset.label,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            visualDensity: VisualDensity.compact,
                            onPressed: () => setState(() => _width = preset.w),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Recorte (Crop)
                    const Text(
                      'Recortar Imagem',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ActionChip(
                          key: const Key('chip_img_crop_original'),
                          label: const Text(
                            'Original',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          onPressed: () => _applyCropPreset('original'),
                        ),
                        ActionChip(
                          key: const Key('chip_img_crop_wide'),
                          label: const Text(
                            'Panorâmica 16:9',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          onPressed: () => _applyCropPreset('wide'),
                        ),
                        ActionChip(
                          key: const Key('chip_img_crop_square'),
                          label: const Text(
                            'Centralizada 1:1',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          onPressed: () => _applyCropPreset('square'),
                        ),
                        ActionChip(
                          key: const Key('chip_img_crop_zoom'),
                          label: const Text(
                            'Foco Centro',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          onPressed: () => _applyCropPreset('center_zoom'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    _cropSliderRow(
                      label: 'Esquerda',
                      value: _cropLeft,
                      min: 0.0,
                      max: (_cropRight - 0.12).clamp(0.0, 0.88),
                      onChanged: (v) => setState(() => _cropLeft = v),
                    ),
                    _cropSliderRow(
                      label: 'Direita',
                      value: _cropRight,
                      min: (_cropLeft + 0.12).clamp(0.12, 1.0),
                      max: 1.0,
                      onChanged: (v) => setState(() => _cropRight = v),
                    ),
                    _cropSliderRow(
                      label: 'Topo',
                      value: _cropTop,
                      min: 0.0,
                      max: (_cropBottom - 0.12).clamp(0.0, 0.88),
                      onChanged: (v) => setState(() => _cropTop = v),
                    ),
                    _cropSliderRow(
                      label: 'Base',
                      value: _cropBottom,
                      min: (_cropTop + 0.12).clamp(0.12, 1.0),
                      max: 1.0,
                      onChanged: (v) => setState(() => _cropBottom = v),
                    ),
                    const SizedBox(height: 12),

                    // Movimentar dentro do texto
                    const Text(
                      'Posição dentro do Texto',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        IconButton.outlined(
                          key: const Key('btn_img_move_up'),
                          tooltip: 'Mover para cima no texto',
                          onPressed: _anchorLine > 0
                              ? () => setState(() => _anchorLine--)
                              : null,
                          icon: const Icon(
                            Icons.arrow_upward_rounded,
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _anchorLine == 0
                                ? 'Início do texto (linha 1)'
                                : (_anchorLine >= maxAnchor && maxAnchor > 0
                                      ? 'Final do texto (após linha $maxAnchor)'
                                      : 'Na altura da linha ${_anchorLine + 1}'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.outlined(
                          key: const Key('btn_img_move_down'),
                          tooltip: 'Mover para baixo no texto',
                          onPressed: _anchorLine < maxAnchor
                              ? () => setState(() => _anchorLine++)
                              : null,
                          icon: const Icon(
                            Icons.arrow_downward_rounded,
                            size: 18,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const Key('btn_img_format_apply'),
                    onPressed: () => Navigator.of(context).pop(
                      InlineImageFormatResult(
                        config: _previewConfig,
                        anchorLine: _anchorLine,
                        alt: _altCtrl.text.trim().isEmpty
                            ? 'Imagem'
                            : _altCtrl.text.trim(),
                      ),
                    ),
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('Aplicar'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cropSliderRow({
    required String label,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    final safeMax = max <= min ? min + 0.01 : max;
    final clamped = value.clamp(min, safeMax);
    return Row(
      children: [
        SizedBox(
          width: 68,
          child: Text(label, style: const TextStyle(fontSize: 11.5)),
        ),
        Expanded(
          child: Slider(
            value: clamped,
            min: min,
            max: safeMax,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 38,
          child: Text(
            '${(clamped * 100).round()}%',
            style: const TextStyle(fontSize: 11, color: Colors.grey),
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }
}
