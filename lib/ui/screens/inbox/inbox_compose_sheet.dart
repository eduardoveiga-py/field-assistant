part of '../inbox_screen.dart';

extension _InboxComposeLauncher on _InboxScreenState {
  Future<void> _showNewDraftDialog({
    JwEmailMessage? existingDraft,
    String? initialTo,
    String? initialSubject,
    String? initialBody,
    String? initialAccountEmail,
    List<Map<String, dynamic>>? initialAttachments,
    String composeActionType = 'email_send',
    String? replyToEntryId,
    String? forwardFromEntryId,
  }) {
    return InboxScreen.showComposeSheet(
      context,
      ref,
      existingDraft: existingDraft,
      initialTo: initialTo,
      initialSubject: initialSubject,
      initialBody: initialBody,
      initialAccountEmail: initialAccountEmail ?? _selectedEmailAccount,
      initialAttachments: initialAttachments,
      composeActionType: composeActionType,
      replyToEntryId: replyToEntryId,
      forwardFromEntryId: forwardFromEntryId,
    );
  }
}

Future<void> _runInboxComposeModalSheet({
  required BuildContext context,
  required WidgetRef ref,
  required List<EmailAccount> accounts,
  required EmailAccount? initialSelectedAccount,
  JwEmailMessage? existingDraft,
  required String initTo,
  required String initCc,
  required String initBcc,
  required String initSubject,
  required String initBody,
  required String initTags,
  List<Map<String, dynamic>>? initialAttachments,
  String composeActionType = 'email_send',
  String? replyToEntryId,
  String? forwardFromEntryId,
}) async {
  var selectedAccount = initialSelectedAccount;
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => ManagedTextControllers(
      initialTexts: [initTo, initCc, initBcc, initSubject, initBody, initTags],
      customFactories: [
        null,
        null,
        null,
        null,
        (text) =>
            RegExp(
              r'<(?:b|strong|i|em|u|s|a|span|p|br|div|img)\b',
              caseSensitive: false,
            ).hasMatch(text)
            ? RichFormattedEditingController.fromHtml(text)
            : RichFormattedEditingController.fromMarkup(text),
        null,
      ],
      builder: (ctx, ctrls) {
        final toCtrl = ctrls[0];
        final ccCtrl = ctrls[1];
        final bccCtrl = ctrls[2];
        final subjectCtrl = ctrls[3];
        final contentCtrl = ctrls[4];
        final tagsCtrl = ctrls[5];
        bool showCcBcc = initCc.isNotEmpty || initBcc.isNotEmpty;
        bool isHtmlPreview = false;
        bool includeSignature = true;
        final attachments = List<Map<String, dynamic>>.from(
          existingDraft?.attachments ?? initialAttachments ?? [],
        );
        bool isSending = false;
        String? inlineError;
        bool needsConfig = false;

        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final db = ref.read(repositoryProvider).db;

            Future<void> pickAttachments() async {
              try {
                final res = await FilePicker.pickFiles(type: FileType.any);
                if (res.isNotEmpty) {
                  for (final f in res) {
                    String base64Str = '';
                    int size = 0;
                    try {
                      size = (await f.length()) ?? 0;
                    } catch (_) {}
                    try {
                      final bytes = await f.readAsBytes();
                      base64Str = base64.encode(bytes);
                      if (size == 0) size = bytes.length;
                    } catch (_) {
                      if (f.path != null && !kIsWeb) {
                        try {
                          final bytes = await File(f.path!).readAsBytes();
                          base64Str = base64.encode(bytes);
                          if (size == 0) size = bytes.length;
                        } catch (_) {}
                      }
                    }
                    final ext = f.name.contains('.')
                        ? f.name.split('.').last.toLowerCase()
                        : 'file';
                    attachments.add({
                      'name': f.name,
                      'size': size,
                      'path': f.path ?? f.name,
                      'base64': base64Str,
                      'contentType': 'application/octet-stream',
                      'type': ext,
                    });
                  }
                  setSheetState(() {});
                }
              } catch (e) {
                AppLogger.warning('Falha ao selecionar arquivo', e);
              }
            }

            final isDark = Theme.of(ctx).brightness == Brightness.dark;

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  top: 20,
                  left: 20,
                  right: 20,
                  bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.edit_note,
                            color: AppTheme.primaryBlue,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              existingDraft != null
                                  ? 'Enviar ou Editar Rascunho'
                                  : 'Compor / Novo E-mail',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (inlineError != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Theme.of(ctx).colorScheme.errorContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                inlineError!,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Theme.of(ctx)
                                      .colorScheme
                                      .onErrorContainer,
                                ),
                              ),
                              if (needsConfig) ...[
                                const SizedBox(height: 6),
                                TextButton.icon(
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    if (context.mounted) {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const SettingsScreen(),
                                        ),
                                      );
                                    }
                                  },
                                  icon: const Icon(Icons.settings, size: 16),
                                  label: const Text('Configurações de E-mail'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      if (accounts.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        SearchableDropdownFormField<EmailAccount>(
                          key: const ValueKey('compose_account_selector'),
                          initialValue: selectedAccount,
                          decoration: const InputDecoration(
                            labelText: 'De (Conta de Envio) *',
                            isDense: true,
                            prefixIcon: Icon(
                              Icons.alternate_email,
                              color: AppTheme.primaryBlue,
                              size: 20,
                            ),
                          ),
                          items: accounts.map((acc) {
                            return DropdownMenuItem(
                              value: acc,
                              child: Text(
                                '${acc.name} <${acc.email}>',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                            );
                          }).toList(),
                          onChanged: isSending
                              ? null
                              : (val) {
                                  if (val != null) {
                                    setSheetState(() => selectedAccount = val);
                                  }
                                },
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: toCtrl,
                              enabled: !isSending,
                              onChanged: (_) => setSheetState(() {}),
                              decoration: InputDecoration(
                                labelText: 'Para *',
                                hintText: 'Digite o e-mail ou toque em Para',
                                isDense: true,
                                prefixIcon: TextButton(
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  onPressed: isSending
                                      ? null
                                      : () => _showInboxContactPickerModal(
                                          ctx,
                                          ref,
                                          onSelected: (emails) {
                                            if (toCtrl.text.trim().isEmpty) {
                                              toCtrl.text = emails;
                                            } else {
                                              toCtrl.text =
                                                  '${toCtrl.text}, $emails';
                                            }
                                            setSheetState(() {});
                                          },
                                        ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'Para:',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.primaryBlue,
                                        ),
                                      ),
                                      Icon(
                                        Icons.arrow_drop_down,
                                        size: 16,
                                        color: AppTheme.primaryBlue,
                                      ),
                                    ],
                                  ),
                                ),
                                suffixIcon: IconButton(
                                  icon: const Icon(
                                    Icons.contacts,
                                    size: 20,
                                    color: AppTheme.primaryBlue,
                                  ),
                                  tooltip: 'Buscar e selecionar contatos',
                                  onPressed: isSending
                                      ? null
                                      : () => _showInboxContactPickerModal(
                                          ctx,
                                          ref,
                                          onSelected: (emails) {
                                            if (toCtrl.text.trim().isEmpty) {
                                              toCtrl.text = emails;
                                            } else {
                                              toCtrl.text =
                                                  '${toCtrl.text}, $emails';
                                            }
                                            setSheetState(() {});
                                          },
                                        ),
                                ),
                              ),
                              keyboardType: TextInputType.emailAddress,
                            ),
                          ),
                          if (!showCcBcc)
                            TextButton(
                              onPressed: isSending
                                  ? null
                                  : () => setSheetState(() => showCcBcc = true),
                              child: const Text('Cc / Cco'),
                            ),
                        ],
                      ),
                      if (showCcBcc) ...[
                        const SizedBox(height: 8),
                        TextField(
                          controller: ccCtrl,
                          enabled: !isSending,
                          onChanged: (_) => setSheetState(() {}),
                          decoration: InputDecoration(
                            labelText: 'Cc',
                            hintText: 'Com cópia',
                            isDense: true,
                            prefixIcon: TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: isSending
                                  ? null
                                  : () => _showInboxContactPickerModal(
                                      ctx,
                                      ref,
                                      onSelected: (emails) {
                                        if (ccCtrl.text.trim().isEmpty) {
                                          ccCtrl.text = emails;
                                        } else {
                                          ccCtrl.text =
                                              '${ccCtrl.text}, $emails';
                                        }
                                        setSheetState(() {});
                                      },
                                    ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Cc:',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryBlue,
                                    ),
                                  ),
                                  Icon(
                                    Icons.arrow_drop_down,
                                    size: 16,
                                    color: AppTheme.primaryBlue,
                                  ),
                                ],
                              ),
                            ),
                            suffixIcon: IconButton(
                              icon: const Icon(
                                Icons.contacts,
                                size: 20,
                                color: AppTheme.primaryBlue,
                              ),
                              tooltip: 'Buscar e selecionar contatos',
                              onPressed: isSending
                                  ? null
                                  : () => _showInboxContactPickerModal(
                                      ctx,
                                      ref,
                                      onSelected: (emails) {
                                        if (ccCtrl.text.trim().isEmpty) {
                                          ccCtrl.text = emails;
                                        } else {
                                          ccCtrl.text =
                                              '${ccCtrl.text}, $emails';
                                        }
                                        setSheetState(() {});
                                      },
                                    ),
                            ),
                          ),
                          keyboardType: TextInputType.emailAddress,
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: bccCtrl,
                          enabled: !isSending,
                          onChanged: (_) => setSheetState(() {}),
                          decoration: InputDecoration(
                            labelText: 'Cco',
                            hintText: 'Cópia oculta',
                            isDense: true,
                            prefixIcon: TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: isSending
                                  ? null
                                  : () => _showInboxContactPickerModal(
                                      ctx,
                                      ref,
                                      onSelected: (emails) {
                                        if (bccCtrl.text.trim().isEmpty) {
                                          bccCtrl.text = emails;
                                        } else {
                                          bccCtrl.text =
                                              '${bccCtrl.text}, $emails';
                                        }
                                        setSheetState(() {});
                                      },
                                    ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Cco:',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryBlue,
                                    ),
                                  ),
                                  Icon(
                                    Icons.arrow_drop_down,
                                    size: 16,
                                    color: AppTheme.primaryBlue,
                                  ),
                                ],
                              ),
                            ),
                            suffixIcon: IconButton(
                              icon: const Icon(
                                Icons.contacts,
                                size: 20,
                                color: AppTheme.primaryBlue,
                              ),
                              tooltip: 'Buscar e selecionar contatos',
                              onPressed: isSending
                                  ? null
                                  : () => _showInboxContactPickerModal(
                                      ctx,
                                      ref,
                                      onSelected: (emails) {
                                        if (bccCtrl.text.trim().isEmpty) {
                                          bccCtrl.text = emails;
                                        } else {
                                          bccCtrl.text =
                                              '${bccCtrl.text}, $emails';
                                        }
                                        setSheetState(() {});
                                      },
                                    ),
                            ),
                          ),
                          keyboardType: TextInputType.emailAddress,
                        ),
                      ],
                      FutureBuilder<List<EmailContact>>(
                        future: EmailContactsManager.getAllSuggestions(
                          db,
                          query: _extractLastRecipientToken(toCtrl.text),
                        ),
                        builder: (c, snap) {
                          final contacts = (snap.data ?? []).take(8).toList();
                          if (contacts.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          final token = _extractLastRecipientToken(toCtrl.text);
                          return Padding(
                            padding: const EdgeInsets.only(top: 6, bottom: 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.person_search_outlined,
                                      size: 14,
                                      color: AppTheme.primaryBlue,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      token.isNotEmpty
                                          ? 'Sugestões baseadas no que escreveu:'
                                          : 'Contatos frequentes:',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color:
                                            Theme.of(ctx).brightness ==
                                                Brightness.dark
                                            ? Colors.grey.shade400
                                            : Colors.grey.shade700,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      ...contacts.map((contact) {
                                        return Padding(
                                          padding: const EdgeInsets.only(
                                            right: 6,
                                          ),
                                          child: ActionChip(
                                            visualDensity:
                                                VisualDensity.compact,
                                            avatar: CircleAvatar(
                                              radius: 8,
                                              backgroundColor:
                                                  AppTheme.primaryBlue,
                                              child: Text(
                                                (contact.name.isNotEmpty
                                                        ? contact.name
                                                        : contact.email)[0]
                                                    .toUpperCase(),
                                                style: const TextStyle(
                                                  fontSize: 9,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                            label: Text(
                                              contact.name.isNotEmpty
                                                  ? '${contact.name} (${contact.email})'
                                                  : contact.email,
                                              style: const TextStyle(
                                                fontSize: 11,
                                              ),
                                            ),
                                            onPressed: isSending
                                                ? null
                                                : () {
                                                    _applyRecipientSuggestion(
                                                      toCtrl,
                                                      contact.email,
                                                    );
                                                    setSheetState(() {});
                                                  },
                                          ),
                                        );
                                      }),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: subjectCtrl,
                        enabled: !isSending,
                        decoration: const InputDecoration(
                          labelText: 'Assunto *',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: tagsCtrl,
                        enabled: !isSending,
                        decoration: const InputDecoration(
                          labelText: 'Tags (separadas por vírgula)',
                          hintText: 'cartas, assembleia, pioneiro',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          const Text(
                            'Editor Rico / Prévia',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                          SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(
                                value: false,
                                label: Text(
                                  'Editar',
                                  style: TextStyle(fontSize: 11),
                                ),
                                icon: Icon(Icons.edit_note, size: 14),
                              ),
                              ButtonSegment(
                                value: true,
                                label: Text(
                                  'Prévia HTML',
                                  style: TextStyle(fontSize: 11),
                                ),
                                icon: Icon(Icons.visibility, size: 14),
                              ),
                            ],
                            selected: {isHtmlPreview},
                            onSelectionChanged: (val) {
                              setSheetState(() => isHtmlPreview = val.first);
                            },
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (!isHtmlPreview) ...[
                        RichMarkdownToolbar(
                          controller: contentCtrl,
                          enableHighlightPalette: false,
                          enableCrossReferences: true,
                          onReferenceInserted: (picked) async {
                            final imgData = picked.candidate?.previewImageData;
                            if (picked.category == AppRefCategory.picture &&
                                imgData != null &&
                                imgData.isNotEmpty &&
                                ctx.mounted) {
                              final shouldAttach = await showDialog<bool>(
                                context: ctx,
                                builder: (dCtx) => AlertDialog(
                                  title: const Text(
                                    'Anexar gravura ao e-mail?',
                                  ),
                                  content: Text(
                                    'Deseja anexar "${picked.candidate?.title ?? 'Gravura'}" como imagem neste e-mail para o destinatário?',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(dCtx, false),
                                      child: const Text('Somente referência'),
                                    ),
                                    FilledButton(
                                      onPressed: () =>
                                          Navigator.pop(dCtx, true),
                                      child: const Text('Anexar Imagem'),
                                    ),
                                  ],
                                ),
                              );
                              if (shouldAttach == true) {
                                String b64 = '';
                                int size = 0;
                                var mime = 'image/jpeg';
                                var ext = 'jpg';
                                if (imgData.startsWith('data:image')) {
                                  final headerEnd = imgData.indexOf('base64,');
                                  if (headerEnd != -1) {
                                    b64 = imgData.substring(headerEnd + 7);
                                    final header = imgData
                                        .substring(0, headerEnd)
                                        .toLowerCase();
                                    if (header.contains('png')) {
                                      mime = 'image/png';
                                      ext = 'png';
                                    }
                                    try {
                                      size = base64Decode(b64).length;
                                    } catch (_) {}
                                  }
                                } else if (!kIsWeb &&
                                    !imgData.startsWith('http') &&
                                    !imgData.startsWith('assets/')) {
                                  try {
                                    final file = File(imgData);
                                    if (await file.exists()) {
                                      final bytes = await file.readAsBytes();
                                      b64 = base64.encode(bytes);
                                      size = bytes.length;
                                      if (imgData.toLowerCase().endsWith(
                                        '.png',
                                      )) {
                                        mime = 'image/png';
                                        ext = 'png';
                                      }
                                    }
                                  } catch (e, st) {
                                    AppLogger.debug(
                                      'Falha ao anexar gravura referenciada: $e',
                                      st,
                                    );
                                  }
                                }
                                if (b64.isNotEmpty) {
                                  final safeTitle =
                                      (picked.candidate?.title ?? 'gravura')
                                          .replaceAll(
                                            RegExp(r'[^a-zA-Z0-9_-]'),
                                            '_',
                                          );
                                  attachments.add({
                                    'name': '$safeTitle.$ext',
                                    'size': size,
                                    'path': '$safeTitle.$ext',
                                    'base64': b64,
                                    'contentType': mime,
                                    'type': ext,
                                  });
                                  setSheetState(() {});
                                }
                              }
                            }
                          },
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          key: const ValueKey('compose_content_field'),
                          controller: contentCtrl,
                          enabled: !isSending,
                          maxLines: 5,
                          decoration: const InputDecoration(
                            labelText: 'Conteúdo da Mensagem *',
                            hintText: 'Escreva a mensagem ou nota que deseja enviar ou salvar permanentemente...',
                          ),
                        ),
                      ] else ...[
                        Theme(
                          data: ThemeData.light(),
                          child: Container(
                            width: double.infinity,
                            constraints: const BoxConstraints(minHeight: 120),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFFCBD5E1),
                              ),
                            ),
                            child:
                                RichFormattedEditingController.readMarkup(
                                  contentCtrl,
                                ).trim().isEmpty
                                ? const Text(
                                    '(Nenhum conteúdo digitado)',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: Colors.grey,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  )
                                : HtmlWidget(
                                    EmailHtmlSanitizer.markdownToCleanHtml(
                                      RichFormattedEditingController.readMarkup(
                                        contentCtrl,
                                      ).trim(),
                                    ),
                                    textStyle: const TextStyle(
                                      fontSize: 13,
                                      color: Color(0xFF1E293B),
                                    ),
                                  ),
                          ),
                        ),
                      ],
                      if (selectedAccount?.signatureHtml.trim().isNotEmpty ==
                          true) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF1E293B)
                                : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isDark
                                  ? const Color(0xFF334155)
                                  : const Color(0xFFCBD5E1),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.draw_outlined,
                                          size: 16,
                                          color: AppTheme.primaryBlue,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            'Assinatura ativa (${selectedAccount!.name})',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Switch.adaptive(
                                    value: includeSignature,
                                    activeTrackColor: AppTheme.primaryBlue,
                                    onChanged: (val) => setSheetState(
                                      () => includeSignature = val,
                                    ),
                                  ),
                                ],
                              ),
                              if (includeSignature) ...[
                                const SizedBox(height: 6),
                                Theme(
                                  data: ThemeData.light(),
                                  child: Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: const Color(0xFFE2E8F0),
                                      ),
                                    ),
                                    child: HtmlWidget(
                                      selectedAccount!.signatureHtml,
                                      textStyle: const TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFF1E293B),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Anexos (${attachments.length})',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              OutlinedButton.icon(
                                key: const Key('btn_compose_pick_picture_bank'),
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.photo_library_outlined,
                                  size: 16,
                                ),
                                label: const Text(
                                  'Banco de Gravuras',
                                  style: TextStyle(fontSize: 12),
                                ),
                                onPressed: isSending
                                    ? null
                                    : () async {
                                        final pic =
                                            await showPictureBankPickerModal(
                                              ctx,
                                              db: db,
                                            );
                                        if (pic == null) return;
                                        var b64 = '';
                                        var size = 0;
                                        var mime = 'image/png';
                                        var ext = 'png';
                                        final raw = pic.imageData.trim();
                                        if (raw.startsWith('data:image/')) {
                                          final comma = raw.indexOf('base64,');
                                          if (comma != -1) {
                                            b64 = raw.substring(comma + 7);
                                            if (raw
                                                .substring(0, comma)
                                                .toLowerCase()
                                                .contains('jpeg')) {
                                              mime = 'image/jpeg';
                                              ext = 'jpg';
                                            }
                                            try {
                                              size = base64Decode(b64).length;
                                            } catch (_) {}
                                          }
                                        } else {
                                          final bytes = await readMediaBytes(
                                            raw,
                                          );
                                          if (bytes != null &&
                                              bytes.isNotEmpty) {
                                            b64 = base64.encode(bytes);
                                            size = bytes.length;
                                          }
                                        }
                                        if (b64.isNotEmpty) {
                                          final cleanCap =
                                              MarkdownPreviewText.cleanMarkdown(
                                                pic.caption,
                                              ).trim();
                                          final safeTitle =
                                              (cleanCap.isEmpty
                                                      ? 'gravura'
                                                      : cleanCap)
                                                  .replaceAll(
                                                    RegExp(r'[^a-zA-Z0-9_-]'),
                                                    '_',
                                                  );
                                          attachments.add({
                                            'name': '$safeTitle.$ext',
                                            'size': size,
                                            'path': '$safeTitle.$ext',
                                            'base64': b64,
                                            'contentType': mime,
                                            'type': ext,
                                          });
                                          setSheetState(() {});
                                        }
                                      },
                              ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                ),
                                icon: const Icon(Icons.attach_file, size: 16),
                                label: const Text(
                                  'Dispositivo',
                                  style: TextStyle(fontSize: 12),
                                ),
                                onPressed: isSending ? null : pickAttachments,
                              ),
                            ],
                          ),
                        ],
                      ),
                      if (attachments.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: attachments.map((att) {
                            final name = att['name']?.toString() ?? 'arquivo';
                            final size = (att['size'] as int? ?? 0) / 1024;
                            return InputChip(
                              avatar: const Icon(Icons.attachment, size: 15),
                              label: Text(
                                '$name (${size.toStringAsFixed(1)} KB)',
                                style: const TextStyle(fontSize: 11),
                              ),
                              onDeleted: isSending
                                  ? null
                                  : () {
                                      setSheetState(() {
                                        attachments.remove(att);
                                      });
                                    },
                            );
                          }).toList(),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          TextButton(
                            onPressed: isSending
                                ? null
                                : () => Navigator.pop(ctx),
                            child: const Text('Cancelar'),
                          ),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.save, size: 16),
                            label: const Text('Salvar Rascunho'),
                            onPressed: isSending
                                ? null
                                : () => _saveComposeDraft(
                                    ctx: ctx,
                                    hostContext: context,
                                    ref: ref,
                                    db: db,
                                    selectedAccount: selectedAccount,
                                    existingDraft: existingDraft,
                                    toCtrl: toCtrl,
                                    ccCtrl: ccCtrl,
                                    bccCtrl: bccCtrl,
                                    subjectCtrl: subjectCtrl,
                                    contentCtrl: contentCtrl,
                                    tagsCtrl: tagsCtrl,
                                    includeSignature: includeSignature,
                                    attachments: attachments,
                                    onValidationError: (msg, needsCfg) {
                                      setSheetState(() {
                                        inlineError = msg;
                                        needsConfig = needsCfg;
                                      });
                                    },
                                  ),
                          ),
                          FilledButton.icon(
                            icon: isSending
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.send_rounded, size: 16),
                            label: Text(
                              isSending ? 'Enviando...' : 'Enviar E-mail',
                            ),
                            onPressed: isSending
                                ? null
                                : () => _sendComposeEmail(
                                    ctx: ctx,
                                    hostContext: context,
                                    ref: ref,
                                    db: db,
                                    selectedAccount: selectedAccount,
                                    existingDraft: existingDraft,
                                    toCtrl: toCtrl,
                                    ccCtrl: ccCtrl,
                                    bccCtrl: bccCtrl,
                                    subjectCtrl: subjectCtrl,
                                    contentCtrl: contentCtrl,
                                    tagsCtrl: tagsCtrl,
                                    includeSignature: includeSignature,
                                    attachments: attachments,
                                    composeActionType: composeActionType,
                                    replyToEntryId: replyToEntryId,
                                    forwardFromEntryId: forwardFromEntryId,
                                    onUpdateState: (sending, error, needsCfg) {
                                      setSheetState(() {
                                        isSending = sending;
                                        inlineError = error;
                                        needsConfig = needsCfg;
                                      });
                                    },
                                  ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ),
  );
}
