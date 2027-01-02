import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../pdf/pdf_annotation_service.dart';
import '../../pdf/statement_cutoff_service.dart';

class StatementCutoffResult {
  final List<StatementCutoffLine> lines;
  final double dimOpacity;
  final bool dimOutsidePages;
  final bool restoreOriginal;

  const StatementCutoffResult({
    required this.lines,
    required this.dimOpacity,
    required this.dimOutsidePages,
    this.restoreOriginal = false,
  });
}

/// Diálogo interativo para marcar início e fim do mês vigente com traço vermelho
/// sobre qualquer página do extrato bancário e suavizar lançamentos fora do mês
/// (mantendo todos os textos e valores 100% legíveis).
Future<StatementCutoffResult?> showStatementCutoffDialog(
  BuildContext context, {
  required String documentTitle,
  required String monthLabel,
  required List<RasterizedPdfPage> pages,
  List<StatementCutoffLine> initialLines = const [],
  double initialDimOpacity = StatementCutoffService.defaultDimOpacity,
  bool initialDimOutsidePages = true,
  List<int> suggestedClosingPages = const [],
  bool hasOriginalBackup = false,
}) {
  return showDialog<StatementCutoffResult>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _StatementCutoffDialog(
      documentTitle: documentTitle,
      monthLabel: monthLabel,
      pages: pages,
      initialLines: initialLines,
      initialDimOpacity: initialDimOpacity,
      initialDimOutsidePages: initialDimOutsidePages,
      suggestedClosingPages: suggestedClosingPages,
      hasOriginalBackup: hasOriginalBackup,
    ),
  );
}

class _StatementCutoffDialog extends StatefulWidget {
  final String documentTitle;
  final String monthLabel;
  final List<RasterizedPdfPage> pages;
  final List<StatementCutoffLine> initialLines;
  final double initialDimOpacity;
  final bool initialDimOutsidePages;
  final List<int> suggestedClosingPages;
  final bool hasOriginalBackup;

  const _StatementCutoffDialog({
    required this.documentTitle,
    required this.monthLabel,
    required this.pages,
    required this.initialLines,
    required this.initialDimOpacity,
    required this.initialDimOutsidePages,
    required this.suggestedClosingPages,
    required this.hasOriginalBackup,
  });

  @override
  State<_StatementCutoffDialog> createState() => _StatementCutoffDialogState();
}

class _StatementCutoffDialogState extends State<_StatementCutoffDialog> {
  final Uuid _uuid = const Uuid();
  late List<StatementCutoffLine> _lines;
  late double _dimOpacity;
  late bool _dimOutsidePages;
  late int _pageIdx;
  String? _selectedLineId;
  StatementDimSide _tapSide = StatementDimSide.below;

  @override
  void initState() {
    super.initState();
    _lines = widget.initialLines.map((l) => l.copyWith()).toList();
    _dimOpacity = widget.initialDimOpacity
        .clamp(
          StatementCutoffService.minDimOpacity,
          StatementCutoffService.maxDimOpacity,
        )
        .toDouble();
    _dimOutsidePages = widget.initialDimOutsidePages;
    _pageIdx = _lines.isNotEmpty
        ? _lines.first.pageIndex.clamp(0, widget.pages.length - 1)
        : (widget.suggestedClosingPages.isNotEmpty
              ? widget.suggestedClosingPages.first.clamp(
                  0,
                  widget.pages.length - 1,
                )
              : 0);
    _selectedLineId = _lines.firstOrNull?.id;
  }

  void _addOrMoveLine(StatementDimSide side, double yNorm) {
    final existingIdx = _lines.indexWhere(
      (l) => l.pageIndex == _pageIdx && l.dimSide == side,
    );
    final defaultLabel = side == StatementDimSide.above
        ? 'Início ${widget.monthLabel}'
        : 'Fim ${widget.monthLabel}';
    setState(() {
      if (existingIdx >= 0) {
        final updated = _lines[existingIdx].copyWith(yNorm: yNorm);
        _lines[existingIdx] = updated;
        _selectedLineId = updated.id;
      } else {
        final created = StatementCutoffLine(
          id: _uuid.v4(),
          pageIndex: _pageIdx,
          yNorm: yNorm,
          dimSide: side,
          label: defaultLabel,
        );
        _lines.add(created);
        _selectedLineId = created.id;
      }
      _tapSide = side;
    });
  }

  void _moveSelectedLine(double yNorm) {
    if (_selectedLineId == null) {
      _addOrMoveLine(_tapSide, yNorm);
      return;
    }
    final idx = _lines.indexWhere((l) => l.id == _selectedLineId);
    if (idx < 0 || _lines[idx].pageIndex != _pageIdx) {
      _addOrMoveLine(_tapSide, yNorm);
      return;
    }
    setState(() {
      _lines[idx] = _lines[idx].copyWith(yNorm: yNorm);
    });
  }

  void _removeLine(String id) {
    setState(() {
      _lines.removeWhere((l) => l.id == id);
      if (_selectedLineId == id) {
        _selectedLineId = _lines.firstOrNull?.id;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.pages[_pageIdx];
    final dimBands = StatementCutoffService.computeDimBandsForPage(
      pageIndex: _pageIdx,
      allLines: _lines,
      dimOutsidePages: _dimOutsidePages,
    );
    final pageLines = _lines.where((l) => l.pageIndex == _pageIdx).toList();
    final selectedLine = _lines
        .where((l) => l.id == _selectedLineId)
        .firstOrNull;

    return AlertDialog(
      title: Row(
        children: [
          const Icon(
            Icons.horizontal_rule_rounded,
            color: Color(StatementCutoffService.lineColorArgb),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Corte Mensal (Traço Vermelho) — ${widget.monthLabel}',
              style: const TextStyle(fontSize: 16),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Toque ou arraste na página do extrato "${widget.documentTitle}" para posicionar o traço vermelho. '
                'Os lançamentos fora do mês ficarão suavizados, sem apagar nenhuma informação.',
                style: const TextStyle(fontSize: 12),
              ),
              if (widget.suggestedClosingPages.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1D4ED8).withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: const Color(0xFF1D4ED8).withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    'Dica: menção à Associação Torre de Vigia / Betel detectada na(s) pág. '
                    '${widget.suggestedClosingPages.map((i) => i + 1).join(', ')}.',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF1E40AF),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ChoiceChip(
                    avatar: const Icon(
                      Icons.vertical_align_top_rounded,
                      size: 16,
                    ),
                    label: const Text('Início do mês (suavizar acima)'),
                    selected: _tapSide == StatementDimSide.above,
                    onSelected: (_) => _addOrMoveLine(
                      StatementDimSide.above,
                      pageLines
                              .where((l) => l.dimSide == StatementDimSide.above)
                              .firstOrNull
                              ?.yNorm ??
                          0.34,
                    ),
                  ),
                  ChoiceChip(
                    avatar: const Icon(
                      Icons.vertical_align_bottom_rounded,
                      size: 16,
                    ),
                    label: const Text('Fim do mês (suavizar abaixo)'),
                    selected: _tapSide == StatementDimSide.below,
                    onSelected: (_) => _addOrMoveLine(
                      StatementDimSide.below,
                      pageLines
                              .where((l) => l.dimSide == StatementDimSide.below)
                              .firstOrNull
                              ?.yNorm ??
                          0.68,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Página ${_pageIdx + 1} / ${widget.pages.length}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (widget.pages.length > 1)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Página anterior',
                          icon: const Icon(Icons.chevron_left),
                          onPressed: _pageIdx > 0
                              ? () => setState(() => _pageIdx--)
                              : null,
                        ),
                        IconButton(
                          tooltip: 'Próxima página',
                          icon: const Icon(Icons.chevron_right),
                          onPressed: _pageIdx < widget.pages.length - 1
                              ? () => setState(() => _pageIdx++)
                              : null,
                        ),
                      ],
                    ),
                ],
              ),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 380),
                  child: AspectRatio(
                    aspectRatio: page.aspectRatio.clamp(0.5, 2.0).toDouble(),
                    child: LayoutBuilder(
                      builder: (_, box) {
                        void handleDy(double dy) {
                          if (box.maxHeight <= 0) return;
                          final norm = (dy / box.maxHeight)
                              .clamp(0.02, 0.98)
                              .toDouble();
                          _moveSelectedLine(norm);
                        }

                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (d) => handleDy(d.localPosition.dy),
                          onVerticalDragUpdate: (d) =>
                              handleDy(d.localPosition.dy),
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              border: Border.all(color: Colors.grey.shade400),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: Image.memory(
                                    page.pngBytes,
                                    fit: BoxFit.fill,
                                  ),
                                ),
                                for (final band in dimBands)
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    top: band.topNorm * box.maxHeight,
                                    height:
                                        (band.bottomNorm - band.topNorm) *
                                        box.maxHeight,
                                    child: IgnorePointer(
                                      child: Container(
                                        color: Colors.white.withValues(
                                          alpha: _dimOpacity,
                                        ),
                                      ),
                                    ),
                                  ),
                                for (final line in pageLines) ...[
                                  Positioned(
                                    left: 8,
                                    right: 8,
                                    top: (line.yNorm * box.maxHeight) - 1.5,
                                    child: IgnorePointer(
                                      child: Container(
                                        height: 3.0,
                                        color: const Color(
                                          StatementCutoffService.lineColorArgb,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (line.label.trim().isNotEmpty)
                                    Positioned(
                                      right: 10,
                                      top:
                                          line.dimSide == StatementDimSide.above
                                          ? (line.yNorm * box.maxHeight) + 3
                                          : (line.yNorm * box.maxHeight) - 18,
                                      child: IgnorePointer(
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(
                                              StatementCutoffService
                                                  .lineColorArgb,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              3,
                                            ),
                                          ),
                                          child: Text(
                                            '${line.dimSide == StatementDimSide.above ? '▼ ' : '▲ '}${line.label.trim().toUpperCase()}',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 8.5,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (selectedLine != null) ...[
                TextFormField(
                  key: ValueKey('cutoff_label_${selectedLine.id}'),
                  initialValue: selectedLine.label,
                  decoration: InputDecoration(
                    labelText:
                        'Etiqueta do traço (pág. ${selectedLine.pageIndex + 1} · ${selectedLine.dimSide == StatementDimSide.above ? 'Início' : 'Fim'})',
                    isDense: true,
                    suffixIcon: IconButton(
                      tooltip: 'Remover este traço',
                      icon: const Icon(
                        Icons.delete_outline,
                        color: Colors.redAccent,
                        size: 18,
                      ),
                      onPressed: () => _removeLine(selectedLine.id),
                    ),
                  ),
                  onChanged: (v) {
                    final idx = _lines.indexWhere(
                      (l) => l.id == selectedLine.id,
                    );
                    if (idx >= 0) {
                      _lines[idx] = _lines[idx].copyWith(label: v);
                    }
                  },
                ),
                const SizedBox(height: 6),
              ],
              if (_lines.isNotEmpty) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final l in _lines)
                      InputChip(
                        selected: l.id == _selectedLineId,
                        label: Text(
                          'Pág. ${l.pageIndex + 1} · ${l.dimSide == StatementDimSide.above ? 'Início' : 'Fim'} (${(l.yNorm * 100).round()}%)',
                          style: const TextStyle(fontSize: 11),
                        ),
                        onPressed: () => setState(() {
                          _selectedLineId = l.id;
                          _pageIdx = l.pageIndex.clamp(
                            0,
                            widget.pages.length - 1,
                          );
                          _tapSide = l.dimSide;
                        }),
                        onDeleted: () => _removeLine(l.id),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
              ],
              Row(
                children: [
                  const Text(
                    'Suavização fora do mês:',
                    style: TextStyle(fontSize: 12),
                  ),
                  Expanded(
                    child: Slider(
                      value: _dimOpacity,
                      min: StatementCutoffService.minDimOpacity,
                      max: StatementCutoffService.maxDimOpacity,
                      label: '${(_dimOpacity * 100).round()}%',
                      onChanged: (v) => setState(() => _dimOpacity = v),
                    ),
                  ),
                  Text(
                    '${(_dimOpacity * 100).round()}%',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _dimOutsidePages,
                title: const Text(
                  'Suavizar automaticamente páginas inteiras antes do início / após o fim',
                  style: TextStyle(fontSize: 12),
                ),
                onChanged: (v) => setState(() => _dimOutsidePages = v ?? true),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.hasOriginalBackup)
          TextButton.icon(
            icon: const Icon(Icons.restore_page_outlined, size: 17),
            label: const Text('Restaurar original'),
            onPressed: () => Navigator.pop(
              context,
              StatementCutoffResult(
                lines: const [],
                dimOpacity: _dimOpacity,
                dimOutsidePages: _dimOutsidePages,
                restoreOriginal: true,
              ),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.check, size: 17),
          label: const Text('Aplicar traço vermelho'),
          onPressed: _lines.isEmpty
              ? null
              : () => Navigator.pop(
                  context,
                  StatementCutoffResult(
                    lines: List.unmodifiable(_lines),
                    dimOpacity: _dimOpacity,
                    dimOutsidePages: _dimOutsidePages,
                  ),
                ),
        ),
      ],
    );
  }
}
