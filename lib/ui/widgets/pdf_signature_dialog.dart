import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../core/app_logger.dart';
import '../../core/app_theme.dart';
import '../../database/app_database.dart';
import '../../hourglass/reliable_file_picker.dart';
import '../../pdf/pdf_annotation_service.dart';
import '../../pdf/saved_signatures_store.dart';
import '../../reports/binary_file_saver.dart';

/// Abre o gerenciador de assinaturas e rubricas salvas do usuário.
Future<void> showSavedSignaturesManagerDialog(
  BuildContext context, {
  required AppDatabase db,
}) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _SavedSignaturesManagerDialog(db: db),
  );
}

/// Abre o editor visual para assinar / rubricar / anotar qualquer PDF (ou imagem).
/// Retorna os bytes do PDF assinado se o usuário confirmar "Salvar PDF assinado".
/// Quando [onRegeneratePdf] é informado, habilita troca ao vivo de **modelo**, **estilo/timbre**
/// e **data da carta** direto dentro da tela!
Future<Uint8List?> showPdfSignatureDialog(
  BuildContext context, {
  required AppDatabase db,
  required Uint8List sourceBytes,
  required String fileName,
  bool isImage = false,
  List<({String id, String label})>? templateOptions,
  String? initialTemplateId,
  List<({String id, String label})>? layoutOptions,
  String? initialLayoutId,
  String? initialDateBr,
  bool initialIncludeSignatureVisuals = false,
  Future<Uint8List> Function({
    String? templateId,
    String? layoutId,
    String? dateBr,
    bool? includeSignatureVisuals,
  })?
  onRegeneratePdf,
}) {
  return showDialog<Uint8List>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PdfSignatureEditorDialog(
      db: db,
      sourceBytes: sourceBytes,
      fileName: fileName,
      isImage: isImage,
      templateOptions: templateOptions,
      initialTemplateId: initialTemplateId,
      layoutOptions: layoutOptions,
      initialLayoutId: initialLayoutId,
      initialDateBr: initialDateBr,
      initialIncludeSignatureVisuals: initialIncludeSignatureVisuals,
      onRegeneratePdf: onRegeneratePdf,
    ),
  );
}

/// Abre o quadro de desenho para criar uma nova assinatura ou rubrica em PNG transparente.
Future<SavedSignature?> showDrawSignatureDialog(
  BuildContext context, {
  required AppDatabase db,
  bool initialIsInitials = false,
}) {
  return showDialog<SavedSignature>(
    context: context,
    builder: (_) =>
        _DrawSignatureDialog(db: db, initialIsInitials: initialIsInitials),
  );
}

/// Importa uma imagem de assinatura pessoal (PNG/JPG/WebP) com opção de remover o fundo branco.
Future<SavedSignature?> showImportSignatureDialog(
  BuildContext context, {
  required AppDatabase db,
  required Uint8List rawBytes,
  String suggestedName = 'Assinatura Importada',
}) {
  return showDialog<SavedSignature>(
    context: context,
    builder: (_) => _ImportSignatureDialog(
      db: db,
      rawBytes: rawBytes,
      suggestedName: suggestedName,
    ),
  );
}

class _ImportSignatureDialog extends StatefulWidget {
  final AppDatabase db;
  final Uint8List rawBytes;
  final String suggestedName;

  const _ImportSignatureDialog({
    required this.db,
    required this.rawBytes,
    required this.suggestedName,
  });

  @override
  State<_ImportSignatureDialog> createState() => _ImportSignatureDialogState();
}

class _ImportSignatureDialogState extends State<_ImportSignatureDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  bool _isInitials = false;
  bool _removeWhiteBg = true;
  double _threshold = 225;
  bool _saving = false;
  Uint8List? _previewBytes;

  @override
  void initState() {
    super.initState();
    _nameCtrl.text = widget.suggestedName.trim().isEmpty
        ? 'Assinatura Importada'
        : widget.suggestedName.trim();
    _rebuildPreview();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<Uint8List> _convertToCleanPng({
    required Uint8List input,
    required bool stripWhite,
    required double threshold,
  }) async {
    final codec = await ui.instantiateImageCodec(input, targetWidth: 920);
    final frame = await codec.getNextFrame();
    final src = frame.image;
    final byteData = await src.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (byteData == null) {
      src.dispose();
      codec.dispose();
      return input;
    }
    final rgba = Uint8List.fromList(byteData.buffer.asUint8List());
    final t = threshold.round().clamp(140, 252);
    final w = src.width;
    final h = src.height;
    int minX = w, minY = h, maxX = -1, maxY = -1;
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        if (stripWhite) {
          final r = rgba[i];
          final g = rgba[i + 1];
          final b = rgba[i + 2];
          if (r >= t && g >= t && b >= t) {
            rgba[i + 3] = 0; // Fundo transparente
          }
        }
        if (rgba[i + 3] > 24) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }

    // Recorta automaticamente margens transparentes extras para que a assinatura
    // importada apareça sempre grande, nítida e proporcional!
    Uint8List outPixels = rgba;
    int outW = w;
    int outH = h;
    if (maxX >= minX && maxY >= minY) {
      const pad = 6;
      final cx0 = (minX - pad).clamp(0, w - 1);
      final cy0 = (minY - pad).clamp(0, h - 1);
      final cx1 = (maxX + pad).clamp(cx0, w - 1);
      final cy1 = (maxY + pad).clamp(cy0, h - 1);
      outW = cx1 - cx0 + 1;
      outH = cy1 - cy0 + 1;
      if (outW > 8 && outH > 8 && (outW < w - 12 || outH < h - 12)) {
        outPixels = Uint8List(outW * outH * 4);
        for (int dy = 0; dy < outH; dy++) {
          final srcOff = ((cy0 + dy) * w + cx0) * 4;
          final dstOff = dy * outW * 4;
          outPixels.setRange(dstOff, dstOff + outW * 4, rgba, srcOff);
        }
      } else {
        outW = w;
        outH = h;
      }
    }

    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      outPixels,
      outW,
      outH,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    final cleanImg = await completer.future;
    final pngData = await cleanImg.toByteData(format: ui.ImageByteFormat.png);
    cleanImg.dispose();
    src.dispose();
    codec.dispose();
    return pngData?.buffer.asUint8List() ?? input;
  }

  Future<void> _rebuildPreview() async {
    try {
      final png = await _convertToCleanPng(
        input: widget.rawBytes,
        stripWhite: _removeWhiteBg,
        threshold: _threshold,
      );
      if (mounted) setState(() => _previewBytes = png);
    } catch (_) {
      if (mounted) setState(() => _previewBytes = widget.rawBytes);
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final finalPng = _previewBytes ?? widget.rawBytes;
      final saved = await SavedSignaturesStore.addSignature(
        widget.db,
        name: _nameCtrl.text.trim(),
        pngBytes: finalPng,
        isInitials: _isInitials,
      );
      if (mounted) Navigator.pop(context, saved);
    } catch (e, st) {
      AppLogger.warning('Falha ao salvar assinatura importada', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Erro ao salvar: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Importar Assinatura Pessoal'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nome da assinatura',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  FilterChip(
                    label: const Text('Remover fundo branco'),
                    selected: _removeWhiteBg,
                    onSelected: (v) {
                      setState(() => _removeWhiteBg = v);
                      _rebuildPreview();
                    },
                  ),
                  FilterChip(
                    label: const Text('Rubrica curta'),
                    selected: _isInitials,
                    onSelected: (v) => setState(() => _isInitials = v),
                  ),
                ],
              ),
              if (_removeWhiteBg)
                Row(
                  children: [
                    const Text(
                      'Sensibilidade:',
                      style: TextStyle(fontSize: 12),
                    ),
                    Expanded(
                      child: Slider(
                        value: _threshold,
                        min: 150,
                        max: 250,
                        onChanged: (v) => setState(() => _threshold = v),
                        onChangeEnd: (_) => _rebuildPreview(),
                      ),
                    ),
                  ],
                ),
              Container(
                height: 160,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: _previewBytes != null
                    ? Image.memory(_previewBytes!, fit: BoxFit.contain)
                    : const Center(child: CircularProgressIndicator()),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.save_outlined, size: 18),
          label: const Text('Salvar assinatura'),
          onPressed: _saving ? null : _save,
        ),
      ],
    );
  }
}

class _SavedSignaturesManagerDialog extends StatefulWidget {
  final AppDatabase db;
  const _SavedSignaturesManagerDialog({required this.db});

  @override
  State<_SavedSignaturesManagerDialog> createState() =>
      _SavedSignaturesManagerDialogState();
}

class _SavedSignaturesManagerDialogState
    extends State<_SavedSignaturesManagerDialog> {
  List<SavedSignature> _items = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final loaded = await SavedSignaturesStore.loadAll(widget.db);
    if (!mounted) return;
    setState(() {
      _items = loaded;
      _loading = false;
    });
  }

  Future<void> _importFromImage() async {
    try {
      final picked = await ReliableFilePicker.pickFiles(
        allowMultiple: false,
        allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
      );
      if (picked.isEmpty) return;
      final file = picked.first;
      if (!mounted) return;
      final imported = await showImportSignatureDialog(
        context,
        db: widget.db,
        rawBytes: file.bytes,
        suggestedName: file.name.replaceAll(RegExp(r'\.[^.]+$'), ''),
      );
      if (imported != null) await _reload();
    } catch (e, st) {
      AppLogger.warning('Falha ao importar imagem de assinatura', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao importar assinatura: $e')),
        );
      }
    }
  }

  Future<void> _rename(SavedSignature sig) async {
    final ctrl = TextEditingController(text: sig.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Renomear assinatura'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Nome'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (newName == null || newName.isEmpty) return;
    await SavedSignaturesStore.renameSignature(
      widget.db,
      id: sig.id,
      newName: newName,
    );
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.draw_outlined, color: AppTheme.primaryBlue),
          SizedBox(width: 8),
          Text('Minhas Assinaturas & Rubricas'),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: _loading
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            : _items.isEmpty
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  'Nenhuma assinatura salva ainda. Crie sua assinatura completa e sua rubrica curta para carimbar PDFs em 1 toque.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey),
                ),
              )
            : ListView.separated(
                shrinkWrap: true,
                itemCount: _items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (ctx, i) {
                  final sig = _items[i];
                  final bytes = sig.decodeBytes();
                  return Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF1E293B)
                          : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isDark
                            ? Colors.white12
                            : const Color(0xFFCBD5E1),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 110,
                          height: 48,
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: bytes != null
                              ? Image.memory(bytes, fit: BoxFit.contain)
                              : const Icon(Icons.broken_image_outlined),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                sig.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                sig.isInitials
                                    ? 'Rubrica curta'
                                    : 'Assinatura completa',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Renomear',
                          icon: const Icon(Icons.edit_outlined, size: 19),
                          onPressed: () => _rename(sig),
                        ),
                        IconButton(
                          tooltip: 'Excluir',
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 19,
                            color: Colors.redAccent,
                          ),
                          onPressed: () async {
                            await SavedSignaturesStore.deleteSignature(
                              widget.db,
                              sig.id,
                            );
                            await _reload();
                          },
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.upload_file_outlined, size: 18),
          label: const Text('Importar imagem'),
          onPressed: _importFromImage,
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.short_text_rounded, size: 18),
          label: const Text('Nova Rubrica'),
          onPressed: () async {
            final created = await showDrawSignatureDialog(
              context,
              db: widget.db,
              initialIsInitials: true,
            );
            if (created != null) await _reload();
          },
        ),
        FilledButton.icon(
          icon: const Icon(Icons.draw_rounded, size: 18),
          label: const Text('Nova Assinatura'),
          onPressed: () async {
            final created = await showDrawSignatureDialog(
              context,
              db: widget.db,
              initialIsInitials: false,
            );
            if (created != null) await _reload();
          },
        ),
      ],
    );
  }
}

class _DrawSignatureDialog extends StatefulWidget {
  final AppDatabase db;
  final bool initialIsInitials;

  const _DrawSignatureDialog({
    required this.db,
    required this.initialIsInitials,
  });

  @override
  State<_DrawSignatureDialog> createState() => _DrawSignatureDialogState();
}

class _DrawSignatureDialogState extends State<_DrawSignatureDialog> {
  final List<List<Offset>> _strokes = [];
  List<Offset>? _activeStroke;
  final TextEditingController _nameCtrl = TextEditingController();
  late bool _isInitials;
  Color _penColor = const Color(0xFF0F2C59); // Azul caneta
  double _strokeWidth = 3.2;
  bool _saving = false;
  Size _canvasSize = const Size(460, 180);

  @override
  void initState() {
    super.initState();
    _isInitials = widget.initialIsInitials;
    _nameCtrl.text = _isInitials ? 'Minha Rubrica' : 'Minha Assinatura';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<Uint8List?> _renderPng() async {
    if (_strokes.isEmpty) return null;
    const scale = 2.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(scale);
    final painter = _SignaturePadPainter(
      strokes: _strokes,
      color: _penColor,
      strokeWidth: _strokeWidth,
    );
    painter.paint(canvas, _canvasSize);
    final picture = recorder.endRecording();
    final img = await picture.toImage(
      (_canvasSize.width * scale).round(),
      (_canvasSize.height * scale).round(),
    );
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  Future<void> _save() async {
    if (_strokes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Desenhe sua assinatura antes de salvar.'),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final png = await _renderPng();
      if (png == null || png.isEmpty) {
        throw StateError('Falha ao converter o desenho para imagem PNG.');
      }
      final saved = await SavedSignaturesStore.addSignature(
        widget.db,
        name: _nameCtrl.text.trim(),
        pngBytes: png,
        isInitials: _isInitials,
      );
      if (mounted) Navigator.pop(context, saved);
    } catch (e, st) {
      AppLogger.warning('Falha ao salvar assinatura desenhada', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Erro ao salvar: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isInitials ? 'Desenhar Rubrica' : 'Desenhar Assinatura'),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nome para identificar',
                  hintText: 'Ex.: Assinatura Secretário, Rubrica João',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                    label: const Text('Rubrica curta'),
                    selected: _isInitials,
                    onSelected: (v) => setState(() => _isInitials = v),
                  ),
                  for (final entry in const [
                    ('Azul', Color(0xFF0F2C59)),
                    ('Preto', Color(0xFF111827)),
                    ('Azul Caneta', Color(0xFF1D4ED8)),
                  ])
                    ChoiceChip(
                      label: Text(entry.$1),
                      selected: _penColor == entry.$2,
                      onSelected: (_) => setState(() => _penColor = entry.$2),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Text('Traço:', style: TextStyle(fontSize: 12)),
                  Expanded(
                    child: Slider(
                      value: _strokeWidth,
                      min: 1.5,
                      max: 6.0,
                      onChanged: (v) => setState(() => _strokeWidth = v),
                    ),
                  ),
                ],
              ),
              Container(
                height: 180,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFF94A3B8),
                    width: 1.5,
                  ),
                ),
                child: LayoutBuilder(
                  builder: (ctx, constraints) {
                    _canvasSize = Size(
                      constraints.maxWidth,
                      constraints.maxHeight,
                    );
                    return GestureDetector(
                      onPanStart: (details) {
                        setState(() {
                          _activeStroke = [details.localPosition];
                          _strokes.add(_activeStroke!);
                        });
                      },
                      onPanUpdate: (details) {
                        if (_activeStroke == null) return;
                        setState(() {
                          _activeStroke!.add(details.localPosition);
                        });
                      },
                      onPanEnd: (_) => _activeStroke = null,
                      child: Stack(
                        children: [
                          Positioned(
                            left: 20,
                            right: 20,
                            bottom: 36,
                            child: Container(
                              height: 1,
                              color: const Color(0xFFCBD5E1),
                            ),
                          ),
                          if (_strokes.isEmpty)
                            const Center(
                              child: Text(
                                'Assine aqui com o dedo, Apple Pencil ou mouse',
                                style: TextStyle(
                                  color: Color(0xFF94A3B8),
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          CustomPaint(
                            size: _canvasSize,
                            painter: _SignaturePadPainter(
                              strokes: _strokes,
                              color: _penColor,
                              strokeWidth: _strokeWidth,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.undo_rounded, size: 18),
          label: const Text('Desfazer'),
          onPressed: _strokes.isEmpty
              ? null
              : () => setState(() => _strokes.removeLast()),
        ),
        TextButton.icon(
          icon: const Icon(Icons.clear_rounded, size: 18),
          label: const Text('Limpar'),
          onPressed: _strokes.isEmpty
              ? null
              : () => setState(() => _strokes.clear()),
        ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          icon: _saving
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.save_outlined, size: 18),
          label: const Text('Salvar assinatura'),
          onPressed: _saving ? null : _save,
        ),
      ],
    );
  }
}

class _SignaturePadPainter extends CustomPainter {
  final List<List<Offset>> strokes;
  final Color color;
  final double strokeWidth;

  const _SignaturePadPainter({
    required this.strokes,
    required this.color,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;

    for (final stroke in strokes) {
      if (stroke.isEmpty) continue;
      if (stroke.length == 1) {
        canvas.drawCircle(
          stroke.first,
          strokeWidth / 2,
          paint..style = PaintingStyle.fill,
        );
        paint.style = PaintingStyle.stroke;
        continue;
      }
      final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
      for (int i = 1; i < stroke.length - 1; i++) {
        final mid = Offset(
          (stroke[i].dx + stroke[i + 1].dx) / 2,
          (stroke[i].dy + stroke[i + 1].dy) / 2,
        );
        path.quadraticBezierTo(stroke[i].dx, stroke[i].dy, mid.dx, mid.dy);
      }
      path.lineTo(stroke.last.dx, stroke.last.dy);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SignaturePadPainter oldDelegate) => true;
}

class _PdfSignatureEditorDialog extends StatefulWidget {
  final AppDatabase db;
  final Uint8List sourceBytes;
  final String fileName;
  final bool isImage;
  final List<({String id, String label})>? templateOptions;
  final String? initialTemplateId;
  final List<({String id, String label})>? layoutOptions;
  final String? initialLayoutId;
  final String? initialDateBr;
  final bool initialIncludeSignatureVisuals;
  final Future<Uint8List> Function({
    String? templateId,
    String? layoutId,
    String? dateBr,
    bool? includeSignatureVisuals,
  })?
  onRegeneratePdf;

  const _PdfSignatureEditorDialog({
    required this.db,
    required this.sourceBytes,
    required this.fileName,
    required this.isImage,
    this.templateOptions,
    this.initialTemplateId,
    this.layoutOptions,
    this.initialLayoutId,
    this.initialDateBr,
    this.initialIncludeSignatureVisuals = false,
    this.onRegeneratePdf,
  });

  @override
  State<_PdfSignatureEditorDialog> createState() =>
      _PdfSignatureEditorDialogState();
}

class _PdfSignatureEditorDialogState extends State<_PdfSignatureEditorDialog> {
  final Uuid _uuid = const Uuid();
  final TransformationController _zoomCtrl = TransformationController();
  late final TextEditingController _letterDateCtrl;
  late Uint8List _activeSourceBytes;
  String? _selectedTemplateId;
  String? _selectedLayoutId;
  late bool _includeSignatureVisuals;
  List<RasterizedPdfPage> _pages = const [];
  List<SavedSignature> _savedSignatures = const [];
  final List<PdfOverlayAnnotation> _annotations = [];
  int _currentPage = 0;
  String? _selectedId;
  bool _isDraggingOverlay = false;
  double _currentZoom = 1.0;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _activeSourceBytes = widget.sourceBytes;
    _selectedTemplateId = widget.initialTemplateId;
    _selectedLayoutId = widget.initialLayoutId;
    _includeSignatureVisuals = widget.initialIncludeSignatureVisuals;
    _letterDateCtrl = TextEditingController(
      text: (widget.initialDateBr != null && widget.initialDateBr!.isNotEmpty)
          ? widget.initialDateBr!
          : _todayBr(),
    );
    _zoomCtrl.addListener(_onZoomChanged);
    _init();
  }

  @override
  void dispose() {
    _zoomCtrl.removeListener(_onZoomChanged);
    _zoomCtrl.dispose();
    _letterDateCtrl.dispose();
    super.dispose();
  }

  void _onZoomChanged() {
    final s = _zoomCtrl.value.getMaxScaleOnAxis();
    if ((s - _currentZoom).abs() > 0.01 && mounted) {
      setState(() => _currentZoom = s);
    }
  }

  void _setZoom(double scale) {
    final clamped = scale.clamp(0.5, 4.0).toDouble();
    _zoomCtrl.value = Matrix4.identity()..scaleByDouble(clamped, clamped, 1, 1);
    setState(() => _currentZoom = clamped);
  }

  Future<void> _regenerateFromOptions() async {
    if (widget.onRegeneratePdf == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final regenerated = await widget.onRegeneratePdf!(
        templateId: _selectedTemplateId,
        layoutId: _selectedLayoutId,
        dateBr: _letterDateCtrl.text.trim(),
        includeSignatureVisuals: _includeSignatureVisuals,
      );
      _activeSourceBytes = regenerated;
      final pages = await PdfAnnotationService.rasterizePdf(
        regenerated,
        dpi: 150,
      );
      if (!mounted) return;
      setState(() {
        _pages = pages;
        if (_currentPage >= pages.length) _currentPage = 0;
        _loading = false;
      });
    } catch (e, st) {
      AppLogger.warning('Falha ao regenerar PDF no assinador', e, st);
      if (!mounted) return;
      setState(() {
        _error = 'Erro ao atualizar visualização: $e';
        _loading = false;
      });
    }
  }

  Future<void> _init() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final sigs = await SavedSignaturesStore.loadAll(widget.db);
      List<RasterizedPdfPage> pages;
      if (widget.isImage) {
        final codec = await ui.instantiateImageCodec(widget.sourceBytes);
        final frame = await codec.getNextFrame();
        final w = frame.image.width;
        final h = frame.image.height;
        frame.image.dispose();
        codec.dispose();
        pages = [
          RasterizedPdfPage(
            pageIndex: 0,
            pngBytes: widget.sourceBytes,
            widthPx: w,
            heightPx: h,
          ),
        ];
      } else {
        pages =
            await PdfAnnotationService.rasterizePdf(
              _activeSourceBytes,
              dpi: 150,
            ).timeout(
              const Duration(seconds: 20),
              onTimeout: () => throw TimeoutException(
                'Tempo limite ao renderizar o PDF no navegador. Verifique a conexão ou use "Baixar PDF original".',
              ),
            );
      }
      if (!mounted) return;
      setState(() {
        _savedSignatures = sigs;
        _pages = pages;
        _loading = false;
      });
    } catch (e, st) {
      AppLogger.warning('Falha ao abrir documento no assinador PDF', e, st);
      if (!mounted) return;
      setState(() {
        _error = 'Não foi possível renderizar este documento: $e';
        _loading = false;
      });
    }
  }

  PdfOverlayAnnotation? get _selected {
    if (_selectedId == null) return null;
    for (final a in _annotations) {
      if (a.id == _selectedId) return a;
    }
    return null;
  }

  Future<void> _addSignatureOverlay(SavedSignature sig) async {
    final bytes = sig.decodeBytes();
    if (bytes == null || bytes.isEmpty) return;
    double ar = 460 / 180;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      if (frame.image.height > 0) {
        ar = (frame.image.width / frame.image.height)
            .clamp(0.5, 8.0)
            .toDouble();
      }
      frame.image.dispose();
      codec.dispose();
    } catch (_) {}
    if (!mounted) return;
    double posX = 0.56;
    double posY = 0.78;
    double widthScale = sig.isInitials ? 0.14 : 0.24;
    if (_pages.isNotEmpty && _currentPage < _pages.length) {
      final detected = await PdfAnnotationService.detectAutoSignaturePosition(
        _pages[_currentPage],
        aspectRatio: ar,
      );
      posX = detected.posX;
      posY = detected.posY;
      widthScale = sig.isInitials
          ? (detected.widthScale * 0.65).clamp(0.08, 0.22)
          : detected.widthScale;
    }
    if (!mounted) return;
    final ann = PdfOverlayAnnotation(
      id: _uuid.v4(),
      pageIndex: _currentPage,
      kind: PdfOverlayKind.signature,
      posX: posX,
      posY: posY,
      widthScale: widthScale,
      aspectRatio: ar,
      imageBytes: bytes,
    );
    setState(() {
      _annotations.add(ann);
      _selectedId = ann.id;
    });
  }

  Future<void> _autoPlaceSelected() async {
    final sel = _selected;
    if (sel == null || _pages.isEmpty || sel.pageIndex >= _pages.length) return;
    final detected = await PdfAnnotationService.detectAutoSignaturePosition(
      _pages[sel.pageIndex],
      aspectRatio: sel.aspectRatio,
    );
    if (!mounted) return;
    setState(() {
      final idx = _annotations.indexWhere((e) => e.id == sel.id);
      if (idx == -1) return;
      _annotations[idx] = sel.copyWith(
        posX: detected.posX,
        posY: detected.posY,
        widthScale: sel.kind == PdfOverlayKind.signature
            ? detected.widthScale
            : sel.widthScale,
      );
    });
  }

  void _nudgeSelected(double dx, double dy) {
    final sel = _selected;
    if (sel == null) return;
    setState(() {
      final idx = _annotations.indexWhere((e) => e.id == sel.id);
      if (idx == -1) return;
      _annotations[idx] = sel.copyWith(
        posX: (sel.posX + dx).clamp(0.0, 0.96).toDouble(),
        posY: (sel.posY + dy).clamp(0.0, 0.96).toDouble(),
      );
    });
  }

  void _addQuickText(String text, {bool bold = false}) {
    final ann = PdfOverlayAnnotation(
      id: _uuid.v4(),
      pageIndex: _currentPage,
      kind: PdfOverlayKind.text,
      posX: 0.12,
      posY: 0.80,
      text: text,
      fontSizePt: 11,
      colorArgb: 0xFF0F2C59,
      bold: bold,
    );
    setState(() {
      _annotations.add(ann);
      _selectedId = ann.id;
    });
  }

  Future<void> _promptCustomText() async {
    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Adicionar texto ao PDF'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Texto (ex.: Aprovado, Data, Recibo nº)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Inserir'),
          ),
        ],
      ),
    );
    if (text != null && text.isNotEmpty) {
      _addQuickText(text);
    }
  }

  void _duplicateToAllPages(PdfOverlayAnnotation ann) {
    setState(() {
      for (int p = 0; p < _pages.length; p++) {
        if (p == ann.pageIndex) continue;
        _annotations.add(ann.copyWith(id: _uuid.v4(), pageIndex: p));
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Aplicado em todas as ${_pages.length} páginas.')),
    );
  }

  Future<Uint8List> _compilePdf() async {
    return PdfAnnotationService.buildSignedPdfFromPages(
      pages: _pages,
      annotations: _annotations,
    );
  }

  Future<void> _downloadSigned() async {
    setState(() => _saving = true);
    try {
      final bytes = await _compilePdf();
      final baseName = widget.fileName.replaceAll(
        RegExp(r'\.(pdf|png|jpg|jpeg|webp)$', caseSensitive: false),
        '',
      );
      await BinaryFileSaver.saveBytes(
        fileName: '${baseName}_assinado.pdf',
        bytes: bytes,
        mimeType: 'application/pdf',
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao baixar PDF assinado', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Erro ao gerar PDF: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveAndReturn() async {
    setState(() => _saving = true);
    try {
      final bytes = await _compilePdf();
      if (mounted) Navigator.pop(context, bytes);
    } catch (e, st) {
      AppLogger.warning('Falha ao salvar PDF assinado', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Erro ao assinar PDF: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _todayBr() {
    final n = DateTime.now();
    return '${n.day.toString().padLeft(2, '0')}/${n.month.toString().padLeft(2, '0')}/${n.year}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final currentPageObj = _pages.isNotEmpty ? _pages[_currentPage] : null;
    final pageAnns = _annotations
        .where((a) => a.pageIndex == _currentPage)
        .toList();
    final selected = _selected;

    return Dialog(
      insetPadding: const EdgeInsets.all(14),
      backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080, maxHeight: 820),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Cabeçalho
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
              child: Row(
                children: [
                  const Icon(Icons.draw_rounded, color: AppTheme.primaryBlue),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Assinar & Editar PDF — ${widget.fileName}',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const Text(
                          'Arraste a assinatura/rubrica ou texto sobre a página. Use o controle abaixo para ajustar o tamanho.',
                          style: TextStyle(fontSize: 11.5, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Diminuir zoom',
                    icon: const Icon(Icons.zoom_out_rounded, size: 20),
                    onPressed: _currentZoom > 0.55
                        ? () => _setZoom(_currentZoom - 0.25)
                        : null,
                  ),
                  InkWell(
                    onTap: () => _setZoom(1.0),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Text(
                        '${(_currentZoom * 100).round()}%',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Aumentar zoom',
                    icon: const Icon(Icons.zoom_in_rounded, size: 20),
                    onPressed: _currentZoom < 3.9
                        ? () => _setZoom(_currentZoom + 0.25)
                        : null,
                  ),
                  const SizedBox(width: 4),
                  if (_pages.length > 1) ...[
                    IconButton(
                      icon: const Icon(Icons.chevron_left),
                      onPressed: _currentPage > 0
                          ? () => setState(() {
                              _currentPage--;
                              _selectedId = null;
                            })
                          : null,
                    ),
                    Text(
                      '${_currentPage + 1}/${_pages.length}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right),
                      onPressed: _currentPage < _pages.length - 1
                          ? () => setState(() {
                              _currentPage++;
                              _selectedId = null;
                            })
                          : null,
                    ),
                  ],
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _saving ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),

            // Barra de ferramentas rápida
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('Nova Assinatura'),
                    onPressed: () async {
                      final sig = await showDrawSignatureDialog(
                        context,
                        db: widget.db,
                      );
                      if (sig == null) return;
                      final all = await SavedSignaturesStore.loadAll(widget.db);
                      if (!mounted) return;
                      setState(() => _savedSignatures = all);
                      _addSignatureOverlay(sig);
                    },
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.upload_file_outlined, size: 17),
                    label: const Text('Importar'),
                    onPressed: () async {
                      final dialogCtx = context;
                      final picked = await ReliableFilePicker.pickFiles(
                        allowMultiple: false,
                        allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
                      );
                      if (picked.isEmpty || !dialogCtx.mounted) return;
                      final sig = await showImportSignatureDialog(
                        dialogCtx,
                        db: widget.db,
                        rawBytes: picked.first.bytes,
                        suggestedName: picked.first.name.replaceAll(
                          RegExp(r'\.[^.]+$'),
                          '',
                        ),
                      );
                      if (sig == null) return;
                      final all = await SavedSignaturesStore.loadAll(widget.db);
                      if (!mounted) return;
                      setState(() => _savedSignatures = all);
                      _addSignatureOverlay(sig);
                    },
                  ),
                  const SizedBox(width: 8),
                  for (final sig in _savedSignatures) ...[
                    ActionChip(
                      avatar: const Icon(Icons.draw_outlined, size: 16),
                      label: Text(sig.name),
                      onPressed: () => _addSignatureOverlay(sig),
                    ),
                    const SizedBox(width: 6),
                  ],
                  const SizedBox(width: 6),
                  ActionChip(
                    avatar: const Icon(Icons.today_outlined, size: 16),
                    label: Text(_todayBr()),
                    onPressed: () => _addQuickText(_todayBr()),
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    avatar: const Icon(Icons.verified_outlined, size: 16),
                    label: const Text('Rubricado'),
                    onPressed: () =>
                        _addQuickText('Rubricado - ${_todayBr()}', bold: true),
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    avatar: const Icon(Icons.text_fields, size: 16),
                    label: const Text('Texto livre'),
                    onPressed: _promptCustomText,
                  ),
                ],
              ),
            ),
            const Divider(height: 1),

            // Barra de modelo, estilo/timbre e data da carta (quando aberto a partir de modelos!)
            if (widget.onRegeneratePdf != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                color: isDark
                    ? const Color(0xFF172033)
                    : const Color(0xFFF8FAFC),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (widget.templateOptions != null &&
                        widget.templateOptions!.isNotEmpty)
                      SizedBox(
                        width: 240,
                        child: DropdownButtonFormField<String>(
                          initialValue: _selectedTemplateId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Modelo',
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
                            ),
                          ),
                          items: [
                            for (final o in widget.templateOptions!)
                              DropdownMenuItem(
                                value: o.id,
                                child: Text(
                                  o.label,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v == null) return;
                            setState(() => _selectedTemplateId = v);
                            _regenerateFromOptions();
                          },
                        ),
                      ),
                    if (widget.layoutOptions != null &&
                        widget.layoutOptions!.isNotEmpty)
                      SizedBox(
                        width: 230,
                        child: DropdownButtonFormField<String>(
                          initialValue: _selectedLayoutId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Estilo do timbre',
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
                            ),
                          ),
                          items: [
                            for (final o in widget.layoutOptions!)
                              DropdownMenuItem(
                                value: o.id,
                                child: Text(
                                  o.label,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v == null) return;
                            setState(() => _selectedLayoutId = v);
                            _regenerateFromOptions();
                          },
                        ),
                      ),
                    SizedBox(
                      width: 145,
                      child: TextField(
                        controller: _letterDateCtrl,
                        style: const TextStyle(fontSize: 12),
                        decoration: const InputDecoration(
                          labelText: 'Data da carta',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                        ),
                        onSubmitted: (_) => _regenerateFromOptions(),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Escolher data no calendário',
                      icon: const Icon(Icons.calendar_today_outlined, size: 18),
                      onPressed: () async {
                        final parts = _letterDateCtrl.text.trim().split('/');
                        DateTime init = DateTime.now();
                        if (parts.length == 3) {
                          final d = int.tryParse(parts[0]);
                          final m = int.tryParse(parts[1]);
                          final y = int.tryParse(parts[2]);
                          if (d != null && m != null && y != null) {
                            init = DateTime(y, m, d);
                          }
                        }
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: init,
                          firstDate: DateTime(2015),
                          lastDate: DateTime(2035),
                        );
                        if (picked != null && mounted) {
                          _letterDateCtrl.text =
                              '${picked.day.toString().padLeft(2, '0')}/${picked.month.toString().padLeft(2, '0')}/${picked.year}';
                          await _regenerateFromOptions();
                        }
                      },
                    ),
                    FilterChip(
                      label: const Text(
                        'Manter assinaturas do estúdio',
                        style: TextStyle(fontSize: 12),
                      ),
                      tooltip: 'Marcado: respeita cada irmão (cursiva, oficial PNG ou em branco). Desmarcado: deixa todas as linhas em branco.',
                      selected: _includeSignatureVisuals,
                      onSelected: (v) {
                        setState(() => _includeSignatureVisuals = v);
                        _regenerateFromOptions();
                      },
                    ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Aplicar'),
                      onPressed: _loading ? null : _regenerateFromOptions,
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
            ],

            // Área central: visualização interativa da página com zoom
            Expanded(
              child: Container(
                color: isDark
                    ? const Color(0xFF020617)
                    : const Color(0xFFE2E8F0),
                alignment: Alignment.center,
                child: _loading
                    ? const CircularProgressIndicator()
                    : _error != null
                    ? Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.picture_as_pdf_outlined,
                              size: 46,
                              color: Colors.redAccent,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              _error!,
                              style: const TextStyle(color: Colors.redAccent),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              alignment: WrapAlignment.center,
                              children: [
                                OutlinedButton.icon(
                                  icon: const Icon(Icons.refresh, size: 17),
                                  label: const Text('Tentar novamente'),
                                  onPressed: _init,
                                ),
                                FilledButton.tonalIcon(
                                  icon: const Icon(
                                    Icons.download_rounded,
                                    size: 17,
                                  ),
                                  label: const Text('Baixar PDF original'),
                                  onPressed: () => BinaryFileSaver.saveBytes(
                                    fileName: widget.fileName,
                                    bytes: _activeSourceBytes,
                                    mimeType: 'application/pdf',
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      )
                    : currentPageObj == null
                    ? const Text('Nenhuma página encontrada.')
                    : InteractiveViewer(
                        transformationController: _zoomCtrl,
                        minScale: 0.5,
                        maxScale: 4.0,
                        panEnabled: !_isDraggingOverlay,
                        boundaryMargin: const EdgeInsets.all(200),
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: AspectRatio(
                              aspectRatio: currentPageObj.aspectRatio,
                              child: LayoutBuilder(
                                builder: (ctx, constraints) {
                                  final pageW = constraints.maxWidth;
                                  final pageH = constraints.maxHeight;
                                  return Container(
                                    decoration: const BoxDecoration(
                                      color: Colors.white,
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black26,
                                          blurRadius: 12,
                                        ),
                                      ],
                                    ),
                                    child: Stack(
                                      children: [
                                        Positioned.fill(
                                          child: RepaintBoundary(
                                            child: GestureDetector(
                                              onTap: () => setState(
                                                () => _selectedId = null,
                                              ),
                                              child: Image.memory(
                                                currentPageObj.pngBytes,
                                                fit: BoxFit.fill,
                                                gaplessPlayback: true,
                                              ),
                                            ),
                                          ),
                                        ),
                                        for (final ann in pageAnns)
                                          _DraggablePdfOverlay(
                                            key: ValueKey('ov_${ann.id}'),
                                            ann: ann,
                                            isSelected: ann.id == _selectedId,
                                            pageW: pageW,
                                            pageH: pageH,
                                            onSelect: () => setState(
                                              () => _selectedId = ann.id,
                                            ),
                                            onDragStateChanged: (dragging) {
                                              if (_isDraggingOverlay !=
                                                  dragging) {
                                                setState(
                                                  () => _isDraggingOverlay =
                                                      dragging,
                                                );
                                              }
                                            },
                                            onCommitPosition: (nx, ny) {
                                              final idx = _annotations
                                                  .indexWhere(
                                                    (e) => e.id == ann.id,
                                                  );
                                              if (idx != -1) {
                                                setState(() {
                                                  _selectedId = ann.id;
                                                  _annotations[idx] =
                                                      _annotations[idx]
                                                          .copyWith(
                                                            posX: nx,
                                                            posY: ny,
                                                          );
                                                });
                                              }
                                            },
                                          ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
            ),

            // Controles do item selecionado
            if (selected != null)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                color: isDark
                    ? const Color(0xFF1E293B)
                    : const Color(0xFFF8FAFC),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      selected.kind == PdfOverlayKind.signature
                          ? 'Tamanho da assinatura:'
                          : 'Tamanho da fonte:',
                      style: const TextStyle(fontSize: 12),
                    ),
                    SizedBox(
                      width: 180,
                      child: Slider(
                        value: selected.kind == PdfOverlayKind.signature
                            ? selected.widthScale.clamp(0.04, 0.85)
                            : selected.fontSizePt.clamp(7.0, 36.0),
                        min: selected.kind == PdfOverlayKind.signature
                            ? 0.04
                            : 7.0,
                        max: selected.kind == PdfOverlayKind.signature
                            ? 0.85
                            : 36.0,
                        onChanged: (v) {
                          setState(() {
                            final idx = _annotations.indexWhere(
                              (e) => e.id == selected.id,
                            );
                            if (idx != -1) {
                              _annotations[idx] =
                                  selected.kind == PdfOverlayKind.signature
                                  ? selected.copyWith(widthScale: v)
                                  : selected.copyWith(fontSizePt: v);
                            }
                          });
                        },
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Mover esquerda',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.arrow_left, size: 20),
                          onPressed: () => _nudgeSelected(-0.008, 0),
                        ),
                        IconButton(
                          tooltip: 'Mover cima',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.arrow_drop_up, size: 20),
                          onPressed: () => _nudgeSelected(0, -0.008),
                        ),
                        IconButton(
                          tooltip: 'Mover baixo',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.arrow_drop_down, size: 20),
                          onPressed: () => _nudgeSelected(0, 0.008),
                        ),
                        IconButton(
                          tooltip: 'Mover direita',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.arrow_right, size: 20),
                          onPressed: () => _nudgeSelected(0.008, 0),
                        ),
                      ],
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.auto_fix_high_outlined, size: 17),
                      label: const Text('Posicionar automático'),
                      onPressed: _autoPlaceSelected,
                    ),
                    if (_pages.length > 1)
                      TextButton.icon(
                        icon: const Icon(Icons.copy_all_outlined, size: 17),
                        label: const Text('Em todas as páginas'),
                        onPressed: () => _duplicateToAllPages(selected),
                      ),
                    TextButton.icon(
                      icon: const Icon(
                        Icons.delete_outline,
                        size: 17,
                        color: Colors.redAccent,
                      ),
                      label: const Text(
                        'Remover',
                        style: TextStyle(color: Colors.redAccent),
                      ),
                      onPressed: () => setState(() {
                        _annotations.removeWhere((e) => e.id == selected.id);
                        _selectedId = null;
                      }),
                    ),
                  ],
                ),
              ),

            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Text(
                    '${_annotations.length} item(ns) inserido(s)',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: const Text('Baixar PDF'),
                    onPressed: (_saving || _loading || _pages.isEmpty)
                        ? null
                        : _downloadSigned,
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    icon: _saving
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.check_circle_outline, size: 18),
                    label: const Text('Assinar & Salvar'),
                    onPressed: (_saving || _loading || _pages.isEmpty)
                        ? null
                        : _saveAndReturn,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Overlay isolado que atualiza apenas a própria posição em `60 FPS` durante o arraste,
/// evitando reconstruir a página PDF e o `InteractiveViewer` a cada pixel movido.
class _DraggablePdfOverlay extends StatefulWidget {
  final PdfOverlayAnnotation ann;
  final bool isSelected;
  final double pageW;
  final double pageH;
  final VoidCallback onSelect;
  final ValueChanged<bool> onDragStateChanged;
  final void Function(double posX, double posY) onCommitPosition;

  const _DraggablePdfOverlay({
    super.key,
    required this.ann,
    required this.isSelected,
    required this.pageW,
    required this.pageH,
    required this.onSelect,
    required this.onDragStateChanged,
    required this.onCommitPosition,
  });

  @override
  State<_DraggablePdfOverlay> createState() => _DraggablePdfOverlayState();
}

class _DraggablePdfOverlayState extends State<_DraggablePdfOverlay> {
  double? _dragX;
  double? _dragY;

  @override
  void didUpdateWidget(covariant _DraggablePdfOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_dragX == null && _dragY == null) return;
    if (oldWidget.ann.posX != widget.ann.posX ||
        oldWidget.ann.posY != widget.ann.posY) {
      _dragX = null;
      _dragY = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ann = widget.ann;
    final left = (_dragX ?? ann.posX) * widget.pageW;
    final top = (_dragY ?? ann.posY) * widget.pageH;

    Widget child;
    if (ann.kind == PdfOverlayKind.signature && ann.imageBytes != null) {
      final w = ann.widthScale * widget.pageW;
      final h = w / ann.aspectRatio;
      child = SizedBox(
        width: w,
        height: h,
        child: Image.memory(
          ann.imageBytes!,
          fit: BoxFit.contain,
          gaplessPlayback: true,
        ),
      );
    } else {
      child = Text(
        ann.text ?? '',
        style: TextStyle(
          color: Color(ann.colorArgb),
          fontSize: (ann.fontSizePt / 595.28) * widget.pageW,
          fontWeight: ann.bold ? FontWeight.bold : FontWeight.normal,
        ),
      );
    }

    return Positioned(
      left: left,
      top: top,
      child: RepaintBoundary(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onSelect,
          onPanStart: (_) {
            _dragX = ann.posX;
            _dragY = ann.posY;
            widget.onDragStateChanged(true);
            widget.onSelect();
          },
          onPanUpdate: (details) {
            setState(() {
              _dragX = ((_dragX ?? ann.posX) + details.delta.dx / widget.pageW)
                  .clamp(0.0, 0.94)
                  .toDouble();
              _dragY = ((_dragY ?? ann.posY) + details.delta.dy / widget.pageH)
                  .clamp(0.0, 0.94)
                  .toDouble();
            });
          },
          onPanEnd: (_) {
            final fx = _dragX ?? ann.posX;
            final fy = _dragY ?? ann.posY;
            _dragX = null;
            _dragY = null;
            widget.onDragStateChanged(false);
            widget.onCommitPosition(fx, fy);
          },
          onPanCancel: () {
            setState(() {
              _dragX = null;
              _dragY = null;
            });
            widget.onDragStateChanged(false);
          },
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              border: widget.isSelected
                  ? Border.all(color: AppTheme.primaryBlue, width: 1.5)
                  : Border.all(
                      color: AppTheme.primaryBlue.withValues(alpha: 0.25),
                      width: 1,
                    ),
              borderRadius: BorderRadius.circular(4),
              color: widget.isSelected
                  ? AppTheme.primaryBlue.withValues(alpha: 0.06)
                  : Colors.transparent,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
