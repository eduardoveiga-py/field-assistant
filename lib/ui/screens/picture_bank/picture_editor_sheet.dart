part of '../picture_bank_screen.dart';

class _PictureEditorSheet extends StatefulWidget {
  final PictureEntry? existing;

  const _PictureEditorSheet({this.existing});

  @override
  State<_PictureEditorSheet> createState() => _PictureEditorSheetState();
}

class _PictureEditorSheetState extends State<_PictureEditorSheet> {
  late final RichFormattedEditingController _captionCtrl;
  late final TextEditingController _tagsCtrl;
  late final TextEditingController _urlCtrl;
  String? _pickedImageData;
  bool _isPicking = false;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _pickedImageData = existing?.imageData;
    _captionCtrl = existing != null
        ? RichFormattedEditingController.fromMarkup(existing.caption)
        : RichFormattedEditingController();
    _tagsCtrl = TextEditingController(text: existing?.tags.join(', ') ?? '');
    _urlCtrl = TextEditingController(
      text: (existing?.imageData.startsWith('http') ?? false)
          ? existing!.imageData
          : '',
    );
  }

  @override
  void dispose() {
    _captionCtrl.dispose();
    _tagsCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          top: 20,
          left: 20,
          right: 20,
          bottom: MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Icon(
                        _isEditing
                            ? Icons.edit_outlined
                            : Icons.add_photo_alternate,
                        color: AppTheme.accentTeal,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _isEditing
                            ? 'Editar Gravura'
                            : 'Adicionar ao Banco de Gravuras',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Center(
                child: Column(
                  children: [
                    if (_pickedImageData != null &&
                        _pickedImageData!.isNotEmpty)
                      Container(
                        height: 180,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppTheme.accentTeal,
                            width: 2,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: _PictureBankScreenState._buildPictureWidget(
                          _pickedImageData!,
                        ),
                      )
                    else
                      Container(
                        height: 120,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: Colors.grey.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Colors.grey.shade400,
                            style: BorderStyle.solid,
                          ),
                        ),
                        child: const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.image_outlined,
                              size: 40,
                              color: Colors.grey,
                            ),
                            SizedBox(height: 6),
                            Text(
                              'Nenhuma imagem selecionada',
                              style: TextStyle(
                                color: Colors.grey,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ElevatedButton.icon(
                          icon: _isPicking
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.folder_open, size: 18),
                          label: const Text('Escolher Imagem'),
                          onPressed: _isPicking
                              ? null
                              : () async {
                                  setState(() => _isPicking = true);
                                  try {
                                    final res = await FilePicker.pickFiles(
                                      type: FileType.image,
                                    );
                                    if (res.isNotEmpty) {
                                      final file = res.first;
                                      final lower = file.name.toLowerCase();
                                      final mime = lower.endsWith('.png')
                                          ? 'image/png'
                                          : (lower.endsWith('.webp')
                                                ? 'image/webp'
                                                : (lower.endsWith('.gif')
                                                      ? 'image/gif'
                                                      : 'image/jpeg'));
                                      if (kIsWeb) {
                                        final bytes = await file.readAsBytes();
                                        if (bytes.isEmpty) {
                                          if (mounted) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                                  const SnackBar(
                                                    content: Text(
                                                      'Não foi possível ler os bytes da imagem.',
                                                    ),
                                                  ),
                                                );
                                          }
                                        } else if (bytes.length >
                                            3 * 1024 * 1024) {
                                          if (mounted) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                                  const SnackBar(
                                                    content: Text(
                                                      'Na Web/PWA, gravuras aceitam até 3 MB.',
                                                    ),
                                                  ),
                                                );
                                          }
                                        } else {
                                          final b64 = base64Encode(bytes);
                                          if (mounted) {
                                            setState(() {
                                              _pickedImageData =
                                                  'data:$mime;base64,$b64';
                                            });
                                          }
                                        }
                                      } else {
                                        Uint8List? bytes;
                                        try {
                                          bytes = await file.readAsBytes();
                                        } catch (_) {}
                                        if ((bytes == null || bytes.isEmpty) &&
                                            file.path != null &&
                                            file.path!.isNotEmpty) {
                                          bytes = await readMediaBytes(
                                            file.path!,
                                          );
                                        }
                                        if (bytes != null && bytes.isNotEmpty) {
                                          final baseDir =
                                              await resolveDefaultDocumentsDir();
                                          final safeName = file.name
                                              .trim()
                                              .replaceAll(
                                                RegExp(r'[\\/:*?"<>|]'),
                                                '_',
                                              );
                                          final saved = await saveMediaBytes(
                                            baseDir: baseDir,
                                            subDir: 'pictures',
                                            fileName:
                                                '${DateTime.now().microsecondsSinceEpoch}_$safeName',
                                            bytes: bytes,
                                            mimeType: mime,
                                          );
                                          if (saved != null &&
                                              saved.isNotEmpty &&
                                              mounted) {
                                            setState(() {
                                              _pickedImageData = saved;
                                            });
                                          }
                                        } else if (mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                                const SnackBar(
                                                  content: Text(
                                                    'Não foi possível copiar a imagem selecionada.',
                                                  ),
                                                ),
                                              );
                                        }
                                      }
                                    }
                                  } catch (e) {
                                    debugPrint('Erro ao selecionar foto: $e');
                                    if (mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                'Erro ao anexar imagem: $e',
                                              ),
                                            ),
                                          );
                                    }
                                  } finally {
                                    if (mounted) {
                                      setState(() => _isPicking = false);
                                    }
                                  }
                                },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'Ou cole a URL direta da imagem (opcional)',
                  hintText: 'https://exemplo.com/imagem.jpg',
                  prefixIcon: Icon(Icons.link),
                  isDense: true,
                ),
                onChanged: (val) {
                  if (val.trim().startsWith('http')) {
                    setState(() => _pickedImageData = val.trim());
                  }
                },
              ),
              const SizedBox(height: 12),
              RichMarkdownToolbar(
                controller: _captionCtrl,
                initialReferenceCategory: AppRefCategory.picture,
                onChanged: () => setState(() {}),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _captionCtrl,
                minLines: 1,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Legenda da Foto / Gravura *',
                  hintText:
                      'Ex: Visita na comunidade Betânia / Ilustração Bíblica',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              TagInputWithSuggestions(
                tagsTextController: _tagsCtrl,
                labelText: 'Tags / Etiquetas',
                hintText: 'Ex: campo, estudo, solimoes, jandiatuba',
                accentColor: AppTheme.primaryBlue,
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    icon: const Icon(Icons.save),
                    label: Text(
                      _isEditing ? 'Salvar Alterações' : 'Salvar Gravura',
                    ),
                    onPressed: () {
                      final caption = RichFormattedEditingController.readMarkup(
                        _captionCtrl,
                      ).trim();
                      final image =
                          (_pickedImageData?.trim().isNotEmpty == true)
                          ? _pickedImageData!.trim()
                          : _urlCtrl.text.trim();
                      if (caption.isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Informe uma legenda para a gravura.',
                            ),
                            backgroundColor: AppTheme.alertRed,
                          ),
                        );
                        return;
                      }
                      if (image.isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Selecione uma imagem ou informe a URL.',
                            ),
                            backgroundColor: AppTheme.alertRed,
                          ),
                        );
                        return;
                      }
                      final rawTags = TagNormalizer.parseAndNormalize(
                        _tagsCtrl.text,
                      );
                      final now = DateTime.now();
                      Navigator.pop(
                        context,
                        PictureEntry(
                          id: widget.existing?.id ?? const Uuid().v4(),
                          caption: caption,
                          tags: rawTags,
                          imageData: image,
                          category: widget.existing?.category,
                          createdAt: widget.existing?.createdAt ?? now,
                          updatedAt: now,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
