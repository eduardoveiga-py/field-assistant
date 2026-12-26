part of '../settings_screen.dart';

extension _SettingsEmailSignatureDialog on _SettingsScreenState {
  Future<void> _showSignatureDialog(AppDatabase db, EmailAccount acc) async {
    final sigCtrl = RichFormattedEditingController.fromHtml(acc.signatureHtml);

    try {
      await showDialog(
        context: context,
        builder: (ctx) {
          return StatefulBuilder(
            builder: (ctx, setDlgState) {
              Future<void> pickImage() async {
                try {
                  final result = await FilePicker.pickFiles(
                    type: FileType.image,
                  );
                  if (result.isNotEmpty) {
                    final file = result.first;
                    Uint8List? bytes;
                    try {
                      bytes = await file.readAsBytes();
                    } catch (_) {}
                    if (bytes == null || bytes.isEmpty) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Não foi possível ler os dados da imagem selecionada.',
                            ),
                          ),
                        );
                      }
                      return;
                    }
                    if (bytes.length > 200 * 1024) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'A imagem deve ter no máximo 200 KB para assinaturas leves.',
                            ),
                            backgroundColor: Colors.orange,
                          ),
                        );
                      }
                      return;
                    }
                    final ext = file.extension?.toLowerCase() ?? 'png';
                    final mime = ext == 'jpg' || ext == 'jpeg'
                        ? 'image/jpeg'
                        : 'image/png';
                    final b64 = base64Encode(bytes);
                    sigCtrl.addInlineImage(
                      alt: file.name,
                      src: 'data:$mime;base64,$b64',
                    );
                    setDlgState(() {});
                  }
                } catch (e, st) {
                  AppLogger.warning(
                    'Falha ao inserir imagem na assinatura',
                    e,
                    st,
                  );
                }
              }

              Future<void> pickFromPictureBank() async {
                final pic = await showPictureBankPickerModal(ctx, db: db);
                if (pic == null) return;
                String src = pic.imageData.trim();
                if (!src.startsWith('data:image/') &&
                    !src.startsWith('http://') &&
                    !src.startsWith('https://')) {
                  final bytes = await readMediaBytes(src);
                  if (bytes != null && bytes.isNotEmpty) {
                    if (bytes.length > 200 * 1024) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'A gravura selecionada excede 200 KB para assinatura.',
                            ),
                            backgroundColor: Colors.orange,
                          ),
                        );
                      }
                      return;
                    }
                    src = 'data:image/png;base64,${base64Encode(bytes)}';
                  }
                }
                final cleanCaption = MarkdownPreviewText.cleanMarkdown(
                  pic.caption,
                ).trim();
                sigCtrl.addInlineImage(
                  alt: cleanCaption.isEmpty ? 'Gravura' : cleanCaption,
                  src: src,
                );
                setDlgState(() {});
              }

              void showLinkDialog() {
                final selText =
                    sigCtrl.selection.isValid && !sigCtrl.selection.isCollapsed
                    ? sigCtrl.text.substring(
                        sigCtrl.selection.start,
                        sigCtrl.selection.end,
                      )
                    : '';
                showDialog(
                  context: ctx,
                  builder: (lCtx) => ManagedTextControllers(
                    initialTexts: ['', selText],
                    builder: (lCtx, lCtrls) {
                      final linkCtrl = lCtrls[0];
                      final textCtrl = lCtrls[1];
                      return AlertDialog(
                        title: const Text('Inserir Link'),
                        content: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextField(
                              controller: textCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Texto do link',
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: linkCtrl,
                              decoration: const InputDecoration(
                                labelText: 'URL (https://...)',
                              ),
                              keyboardType: TextInputType.url,
                            ),
                          ],
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(lCtx),
                            child: const Text('Cancelar'),
                          ),
                          ElevatedButton(
                            onPressed: () {
                              final url = linkCtrl.text.trim();
                              final linkText = textCtrl.text.trim().isNotEmpty
                                  ? textCtrl.text.trim()
                                  : url;
                              if (url.isNotEmpty) {
                                sigCtrl.insertLink(label: linkText, url: url);
                                setDlgState(() {});
                              }
                              Navigator.pop(lCtx);
                            },
                            child: const Text('Inserir'),
                          ),
                        ],
                      );
                    },
                  ),
                );
              }

              final currentHtml = sigCtrl.toHtml();

              return AlertDialog(
                title: Row(
                  children: [
                    const Icon(
                      Icons.draw_outlined,
                      color: AppTheme.primaryBlue,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Assinatura — ${acc.name}',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                content: SizedBox(
                  width: 600,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Barra de Ferramentas WYSIWYG (zero HTML bruto visível)
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.format_bold, size: 18),
                              tooltip: 'Negrito',
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                sigCtrl.toggleInlineStyle(bold: true);
                                setDlgState(() {});
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.format_italic, size: 18),
                              tooltip: 'Itálico',
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                sigCtrl.toggleInlineStyle(italic: true);
                                setDlgState(() {});
                              },
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.format_underlined,
                                size: 18,
                              ),
                              tooltip: 'Sublinhado',
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                sigCtrl.toggleInlineStyle(underline: true);
                                setDlgState(() {});
                              },
                            ),
                            SearchablePopupMenuButton<double>(
                              tooltip: 'Tamanho do texto',
                              icon: const Icon(Icons.format_size, size: 18),
                              onSelected: (val) {
                                sigCtrl.applyTextDecoration(fontSize: val);
                                setDlgState(() {});
                              },
                              itemBuilder: (ctx) => const [
                                PopupMenuItem(
                                  value: 11.0,
                                  child: Text('Pequeno (11px)'),
                                ),
                                PopupMenuItem(
                                  value: 13.0,
                                  child: Text('Normal (13px)'),
                                ),
                                PopupMenuItem(
                                  value: 16.0,
                                  child: Text('Grande (16px)'),
                                ),
                              ],
                            ),
                            SearchablePopupMenuButton<String>(
                              tooltip: 'Cor do texto',
                              icon: const Icon(
                                Icons.color_lens_outlined,
                                size: 18,
                              ),
                              onSelected: (val) {
                                sigCtrl.applyTextDecoration(textColorHex: val);
                                setDlgState(() {});
                              },
                              itemBuilder: (ctx) => const [
                                PopupMenuItem(
                                  value: '#1E40AF',
                                  child: Text('Azul Teocrático'),
                                ),
                                PopupMenuItem(
                                  value: '#15803D',
                                  child: Text('Verde'),
                                ),
                                PopupMenuItem(
                                  value: '#B91C1C',
                                  child: Text('Vermelho'),
                                ),
                                PopupMenuItem(
                                  value: '#4B5563',
                                  child: Text('Cinza Suave'),
                                ),
                                PopupMenuItem(
                                  value: '#0F172A',
                                  child: Text('Preto'),
                                ),
                              ],
                            ),
                            IconButton(
                              icon: const Icon(Icons.link, size: 18),
                              tooltip: 'Inserir Link',
                              visualDensity: VisualDensity.compact,
                              onPressed: showLinkDialog,
                            ),
                            IconButton(
                              icon: const Icon(Icons.image_outlined, size: 18),
                              tooltip: 'Imagem do Dispositivo (<= 200 KB)',
                              visualDensity: VisualDensity.compact,
                              onPressed: pickImage,
                            ),
                            IconButton(
                              key: const Key('btn_sig_picture_bank'),
                              icon: const Icon(
                                Icons.photo_library_outlined,
                                size: 18,
                              ),
                              tooltip: 'Escolher do Banco de Gravuras',
                              visualDensity: VisualDensity.compact,
                              onPressed: pickFromPictureBank,
                            ),
                          ],
                        ),
                        if (sigCtrl.inlineImages.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 92,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: sigCtrl.inlineImages.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 8),
                              itemBuilder: (_, idx) {
                                final img = sigCtrl.inlineImages[idx];
                                return SizedBox(
                                  width: 130,
                                  child: AppInlineImageView(
                                    src: img.src,
                                    alt: img.alt,
                                    maxHeight: 64,
                                    onRemove: () {
                                      sigCtrl.removeInlineImageAt(idx);
                                      setDlgState(() {});
                                    },
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),

                        // Campo de Edição WYSIWYG
                        TextField(
                          controller: sigCtrl,
                          maxLines: 4,
                          decoration: const InputDecoration(
                            hintText: 'Escreva a assinatura ou use os botões acima...\nEx: Atenciosamente,\nNome | Pioneiro',
                            border: OutlineInputBorder(),
                            contentPadding: EdgeInsets.all(10),
                          ),
                          onChanged: (_) => setDlgState(() {}),
                        ),
                        const SizedBox(height: 14),

                        const Text(
                          'Pré-visualização ao vivo:',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),

                        // Superfície Branca para Pré-Visualização
                        Theme(
                          data: ThemeData.light(),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFFE2E8F0),
                              ),
                            ),
                            child:
                                sigCtrl.text.trim().isEmpty &&
                                    sigCtrl.inlineImages.isEmpty
                                ? const Text(
                                    '(Nenhuma assinatura configurada)',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  )
                                : HtmlWidget(
                                    currentHtml,
                                    textStyle: const TextStyle(
                                      fontSize: 13,
                                      color: Color(0xFF1E293B),
                                    ),
                                    customWidgetBuilder: (element) {
                                      if (element.localName == 'img') {
                                        final src =
                                            element.attributes['src'] ?? '';
                                        if (src.startsWith('data:image/')) {
                                          final commaIndex = src.indexOf(',');
                                          if (commaIndex != -1) {
                                            try {
                                              final bytes = base64Decode(
                                                src.substring(commaIndex + 1),
                                              );
                                              return ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                      maxHeight: 64,
                                                    ),
                                                child: Image.memory(
                                                  bytes,
                                                  fit: BoxFit.contain,
                                                ),
                                              );
                                            } catch (_) {}
                                          }
                                        } else if (kIsWeb &&
                                            (src.startsWith('http://') ||
                                                src.startsWith('https://'))) {
                                          return ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxHeight: 64,
                                            ),
                                            child: EmailRemoteImage(
                                              url: src,
                                              alt: element.attributes['alt'],
                                            ),
                                          );
                                        }
                                      }
                                      return null;
                                    },
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancelar'),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryBlue,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.check, size: 16),
                    label: const Text('Salvar'),
                    onPressed: () async {
                      final updated = acc.copyWith(
                        signatureHtml: sigCtrl.toHtml().trim(),
                      );
                      await EmailAccountsManager.saveAccount(db, updated);
                      if (mounted) _updateState(() {});
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Assinatura salva com sucesso!'),
                            backgroundColor: Colors.green,
                          ),
                        );
                      }
                    },
                  ),
                ],
              );
            },
          );
        },
      );
    } finally {
      sigCtrl.dispose();
    }
  }
}
