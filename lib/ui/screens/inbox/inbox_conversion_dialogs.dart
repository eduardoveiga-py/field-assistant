part of '../inbox_screen.dart';

extension _InboxConversionDialogs on _InboxScreenState {
  void _showConvertToTaskDialog(InboxEntry entry) {
    String priority = 'normal';
    String category = entry.suggestedCategory ?? 'ministry';
    DateTime? dueDate;

    showAdaptiveMinistrySheet(
      context: context,
      title: 'Converter em Tarefa',
      titleLeading: const Icon(
        Icons.check_circle_outline,
        color: Color(0xFF10B981),
      ),
      builder: (ctx, scroll) => ManagedTextControllers(
        initialTexts: [MarkdownPreviewText.cleanMarkdown(entry.content), ''],
        customFactories: [
          null,
          (text) => RichFormattedEditingController.fromMarkup(text),
        ],
        builder: (ctx, ctrls) {
          final titleCtrl = ctrls[0];
          final descCtrl = ctrls[1];

          return StatefulBuilder(
            builder: (ctx, setModalState) {
              return SingleChildScrollView(
                controller: scroll,
                physics: const ClampingScrollPhysics(),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: titleCtrl,
                        decoration: InputDecoration(
                          labelText: 'Título da Tarefa',
                          border: const OutlineInputBorder(),
                          suffixIcon: EmojiFieldButton(controller: titleCtrl),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: SearchableDropdownFormField<String>(
                              initialValue: priority,
                              decoration: const InputDecoration(
                                labelText: 'Prioridade',
                                border: OutlineInputBorder(),
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'low',
                                  child: Text('Baixa'),
                                ),
                                DropdownMenuItem(
                                  value: 'normal',
                                  child: Text('Normal'),
                                ),
                                DropdownMenuItem(
                                  value: 'high',
                                  child: Text('Alta'),
                                ),
                                DropdownMenuItem(
                                  value: 'urgent',
                                  child: Text('Urgente'),
                                ),
                              ],
                              onChanged: (v) =>
                                  setModalState(() => priority = v ?? 'normal'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: SearchableDropdownFormField<String>(
                              initialValue: category,
                              decoration: const InputDecoration(
                                labelText: 'Categoria',
                                border: OutlineInputBorder(),
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'ministry',
                                  child: Text('Ministério'),
                                ),
                                DropdownMenuItem(
                                  value: 'personal',
                                  child: Text('Pessoal'),
                                ),
                                DropdownMenuItem(
                                  value: 'study',
                                  child: Text('Estudo'),
                                ),
                              ],
                              onChanged: (v) => setModalState(
                                () => category = v ?? 'ministry',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ListTile(
                        title: Text(
                          dueDate == null
                              ? 'Definir Data de Vencimento'
                              : 'Vencimento: ${_formatDate(dueDate!)}',
                        ),
                        trailing: const Icon(Icons.calendar_today),
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: DateTime.now(),
                            firstDate: DateTime.now().subtract(
                              const Duration(days: 30),
                            ),
                            lastDate: DateTime.now().add(
                              const Duration(days: 365),
                            ),
                          );
                          if (picked != null) {
                            setModalState(() => dueDate = picked);
                          }
                        },
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: () async {
                          final title = titleCtrl.text.trim().isEmpty
                              ? MarkdownPreviewText.cleanMarkdown(entry.content)
                              : titleCtrl.text.trim();
                          final desc =
                              RichFormattedEditingController.readMarkup(
                                descCtrl,
                              ).trim();
                          final inboxMgr = ref.read(inboxManagerProvider);
                          await inboxMgr.convertToTask(
                            entry.id,
                            title: title,
                            description: desc.isNotEmpty ? desc : null,
                            priority: priority,
                            category: category,
                            dueDate: dueDate,
                          );
                          if (ctx.mounted) {
                            Navigator.of(ctx).pop();
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(
                                content: Text('Tarefa criada com sucesso!'),
                              ),
                            );
                          }
                        },
                        child: const Text(
                          'Confirmar Conversão em Tarefa',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  void _showConvertToProjectDialog(InboxEntry entry) {
    String category = entry.suggestedCategory ?? 'ministry';

    showAdaptiveMinistrySheet(
      context: context,
      title: 'Converter em Projeto',
      titleLeading: const Icon(
        Icons.folder_special_outlined,
        color: Color(0xFF3B82F6),
      ),
      builder: (ctx, scroll) => ManagedTextControllers(
        initialTexts: [MarkdownPreviewText.cleanMarkdown(entry.content), ''],
        customFactories: [
          null,
          (text) => RichFormattedEditingController.fromMarkup(text),
        ],
        builder: (ctx, ctrls) {
          final nameCtrl = ctrls[0];
          final objCtrl = ctrls[1];

          return SingleChildScrollView(
            controller: scroll,
            physics: const ClampingScrollPhysics(),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nome do Projeto',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: objCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Objetivo Principal',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF3B82F6),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: () async {
                      final name = nameCtrl.text.trim().isEmpty
                          ? MarkdownPreviewText.cleanMarkdown(entry.content)
                          : nameCtrl.text.trim();
                      final obj = RichFormattedEditingController.readMarkup(
                        objCtrl,
                      ).trim();
                      final inboxMgr = ref.read(inboxManagerProvider);
                      await inboxMgr.convertToProject(
                        entry.id,
                        name: name,
                        objective: obj.isNotEmpty ? obj : null,
                        category: category,
                      );
                      if (ctx.mounted) {
                        Navigator.of(ctx).pop();
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(
                            content: Text('Projeto criado com sucesso!'),
                          ),
                        );
                      }
                    },
                    child: const Text(
                      'Confirmar Conversão em Projeto',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showConvertToNoteDialog(InboxEntry entry) {
    final cleanNoteTitle = MarkdownPreviewText.cleanMarkdown(entry.content);
    final initTitle = cleanNoteTitle.length > 40
        ? '${cleanNoteTitle.substring(0, 40)}...'
        : cleanNoteTitle;

    showAdaptiveMinistrySheet(
      context: context,
      title: 'Converter em Nota de Conhecimento',
      titleLeading: const Icon(
        Icons.note_add_outlined,
        color: Color(0xFF8B5CF6),
      ),
      builder: (ctx, scroll) => ManagedTextControllers(
        initialTexts: [initTitle, entry.content],
        customFactories: [
          null,
          (text) => RichFormattedEditingController.fromMarkup(text),
        ],
        builder: (ctx, ctrls) {
          final titleCtrl = ctrls[0];
          final contentCtrl = ctrls[1];

          return SingleChildScrollView(
            controller: scroll,
            physics: const ClampingScrollPhysics(),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: titleCtrl,
                    decoration: InputDecoration(
                      labelText: 'Título da Nota',
                      border: const OutlineInputBorder(),
                      suffixIcon: EmojiFieldButton(controller: titleCtrl),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: contentCtrl,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Conteúdo',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF8B5CF6),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: () async {
                      final title = titleCtrl.text.trim().isEmpty
                          ? 'Nova Nota'
                          : titleCtrl.text.trim();
                      final content = RichFormattedEditingController.readMarkup(
                        contentCtrl,
                      ).trim();
                      final inboxMgr = ref.read(inboxManagerProvider);
                      await inboxMgr.convertToNote(
                        entry.id,
                        title: title,
                        content: content,
                      );
                      if (ctx.mounted) {
                        Navigator.of(ctx).pop();
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Nota salva na Base de Conhecimento!',
                            ),
                          ),
                        );
                      }
                    },
                    child: const Text(
                      'Confirmar Conversão em Nota',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showConvertToQuestionDialog(InboxEntry entry) {
    showAdaptiveMinistrySheet(
      context: context,
      title: 'Converter em Dúvida Teocrática',
      titleLeading: const Icon(Icons.help_outline, color: Color(0xFFF59E0B)),
      builder: (ctx, scroll) => ManagedTextControllers(
        initialTexts: [MarkdownPreviewText.cleanMarkdown(entry.content)],
        builder: (ctx, ctrls) {
          final qCtrl = ctrls[0];

          return SingleChildScrollView(
            controller: scroll,
            physics: const ClampingScrollPhysics(),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: qCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Pergunta ou Assunto Bíblico',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFF59E0B),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: () async {
                      final qText = qCtrl.text.trim().isEmpty
                          ? MarkdownPreviewText.cleanMarkdown(entry.content)
                          : qCtrl.text.trim();
                      final inboxMgr = ref.read(inboxManagerProvider);
                      await inboxMgr.convertToQuestion(
                        entry.id,
                        question: qText,
                      );
                      if (ctx.mounted) {
                        Navigator.of(ctx).pop();
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Dúvida registrada para pesquisa bíblica!',
                            ),
                          ),
                        );
                      }
                    },
                    child: const Text(
                      'Confirmar Conversão em Dúvida',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _handleCardMenuAction(String action, InboxEntry entry) async {
    final inboxMgr = ref.read(inboxManagerProvider);
    if (action == 'edit') {
      _showEditInboxEntryModal(entry);
    } else if (action == 'in_review') {
      await inboxMgr.markInReview(entry.id);
    } else if (action == 'archive') {
      await inboxMgr.archiveEntry(entry.id);
    } else if (action == 'delete') {
      await inboxMgr.softDeleteEntry(entry.id);
    } else if (action == 'export') {
      _showExportInboxModal(entry);
    }
  }

  void _showEditInboxEntryModal(InboxEntry entry) {
    String? category = entry.suggestedCategory;

    showAdaptiveMinistrySheet(
      context: context,
      title: 'Editar Captura',
      titleLeading: const Icon(Icons.edit_note, color: AppTheme.primaryBlue),
      builder: (ctx, scroll) => ManagedTextControllers(
        initialTexts: [entry.content],
        customFactories: [
          (text) => RichFormattedEditingController.fromMarkup(text),
        ],
        builder: (ctx, ctrls) {
          final contentCtrl = ctrls[0];

          return StatefulBuilder(
            builder: (ctx, setModalState) {
              return SingleChildScrollView(
                controller: scroll,
                physics: const ClampingScrollPhysics(),
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    RichMarkdownToolbar(controller: contentCtrl),
                    const SizedBox(height: 8),
                    TextField(
                      controller: contentCtrl,
                      maxLines: 5,
                      decoration: const InputDecoration(
                        labelText: 'Conteúdo da Captura',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 14),
                    SearchableDropdownFormField<String>(
                      initialValue: category,
                      decoration: const InputDecoration(
                        labelText: 'Categoria Sugerida',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: null,
                          child: Text('Sem categoria'),
                        ),
                        DropdownMenuItem(
                          value: 'ministry',
                          child: Text('Ministério'),
                        ),
                        DropdownMenuItem(
                          value: 'personal',
                          child: Text('Pessoal'),
                        ),
                        DropdownMenuItem(value: 'study', child: Text('Estudo')),
                        DropdownMenuItem(
                          value: 'question',
                          child: Text('Dúvida'),
                        ),
                        DropdownMenuItem(value: 'idea', child: Text('Ideia')),
                      ],
                      onChanged: (v) => setModalState(() => category = v),
                    ),
                    const SizedBox(height: 18),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryBlue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: () async {
                        final updated =
                            RichFormattedEditingController.readMarkup(
                              contentCtrl,
                            ).trim();
                        if (updated.isEmpty) return;
                        final inboxMgr = ref.read(inboxManagerProvider);
                        await inboxMgr.updateEntry(
                          entry.id,
                          content: updated,
                          suggestedCategory: category,
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Captura atualizada com sucesso!'),
                            ),
                          );
                        }
                      },
                      child: const Text(
                        'Salvar Alterações',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  // ==========================================
  // FORMATAÇÃO E AUXILIARES
  // ==========================================
}
