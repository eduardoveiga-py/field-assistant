part of '../inbox_screen.dart';

extension _InboxCaptureCards on _InboxScreenState {
  Widget _buildEntryCard(InboxEntry entry, bool isDark) {
    final isAudio = entry.sourceType == 'audio' && entry.mediaPath != null;
    final isPlayingThisAudio =
        _currentlyPlayingPath == entry.mediaPath && _isPlaying;
    final attachmentsList = _parseJsonList(entry.attachments);

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.03),
            blurRadius: 6,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Linha do Cabeçalho: Tipo + Categoria + Ações Rápidas
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      _buildSourceBadge(entry.sourceType),
                      if (entry.suggestedCategory != null &&
                          entry.suggestedCategory!.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryBlue.withValues(
                                alpha: 0.12,
                              ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              _resolveCategoryLabel(entry),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10.5,
                                color: AppTheme.primaryBlue,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (entry.sourceType == 'email') ...[
                  IconButton(
                    key: Key('btn_capture_fullscreen_${entry.id}'),
                    icon: const Icon(
                      Icons.open_in_full_rounded,
                      size: 16,
                      color: AppTheme.primaryBlue,
                    ),
                    tooltip: 'Ler e-mail em tela cheia',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size(28, 28),
                      padding: EdgeInsets.zero,
                    ),
                    onPressed: () {
                      final emailMsg = _captureEntryToJwEmail(entry);
                      if (!emailMsg.isRead) {
                        unawaited(
                          _markEmailsReadStatus(
                            [emailMsg],
                            isRead: true,
                            showFeedback: false,
                          ),
                        );
                      }
                      _openEmailReaderScreen(
                        context,
                        emailMsg,
                        _cachedAccounts,
                      );
                    },
                  ),
                  const SizedBox(width: 4),
                ] else ...[
                  IconButton(
                    key: Key('btn_capture_reader_${entry.id}'),
                    icon: const Icon(
                      Icons.chrome_reader_mode_outlined,
                      size: 16,
                      color: AppTheme.primaryBlue,
                    ),
                    tooltip: 'Ler e sublinhar captura',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size(28, 28),
                      padding: EdgeInsets.zero,
                    ),
                    onPressed: () {
                      final inboxMgr = ref.read(inboxManagerProvider);
                      showKnowledgeItemReader(
                        context,
                        title: _resolveCategoryLabel(entry),
                        content: entry.content,
                        category: entry.suggestedCategory ?? 'Captura',
                        itemType: 'Captura Inbox',
                        subtitle: _formatDate(entry.capturedAt),
                        attachments: attachmentsList,
                        updatedAt: entry.updatedAt,
                        allowHighlights: true,
                        onContentUpdated: (updated) async {
                          await inboxMgr.updateEntry(
                            entry.id,
                            content: updated,
                          );
                        },
                        onDelete: () => inboxMgr.softDeleteEntry(entry.id),
                      );
                    },
                  ),
                  const SizedBox(width: 4),
                ],
                Text(
                  _formatDate(entry.capturedAt),
                  style: const TextStyle(fontSize: 10.5, color: Colors.grey),
                ),
                const SizedBox(width: 2),
                SearchablePopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  menuTitle: 'Ações da Captura',
                  iconSize: 18,
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(28, 28),
                    padding: EdgeInsets.zero,
                  ),
                  icon: const Icon(Icons.more_vert, size: 18),
                  onSelected: (val) => _handleCardMenuAction(val, entry),
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(
                      value: 'edit',
                      child: Row(
                        children: [
                          Icon(
                            Icons.edit_note,
                            size: 18,
                            color: AppTheme.primaryBlue,
                          ),
                          SizedBox(width: 8),
                          Text('Editar Captura'),
                        ],
                      ),
                    ),
                    if (entry.status == 'unprocessed')
                      const PopupMenuItem(
                        value: 'in_review',
                        child: Row(
                          children: [
                            Icon(
                              Icons.rate_review,
                              size: 18,
                              color: Colors.amber,
                            ),
                            SizedBox(width: 8),
                            Text('Marcar Em Análise'),
                          ],
                        ),
                      ),
                    const PopupMenuItem(
                      value: 'archive',
                      child: Row(
                        children: [
                          Icon(Icons.archive_outlined, size: 18),
                          SizedBox(width: 8),
                          Text('Arquivar'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'export',
                      child: Row(
                        children: [
                          Icon(
                            Icons.download_rounded,
                            size: 18,
                            color: Colors.blueAccent,
                          ),
                          SizedBox(width: 8),
                          Text('Exportar Item'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(
                            Icons.delete_outline,
                            size: 18,
                            color: Colors.redAccent,
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Excluir',
                            style: TextStyle(color: Colors.redAccent),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),

            // Conteúdo textual ou Cabeçalho de E-mail
            if (entry.sourceType == 'email') ...[
              Builder(
                builder: (context) {
                  final header = _extractCaptureEmailHeader(entry);
                  final senderName =
                      header.from != null && header.from!.isNotEmpty
                      ? EmailHtmlSanitizer.displaySenderName(header.from)
                      : null;
                  final subject =
                      header.subject != null &&
                          header.subject!.trim().isNotEmpty
                      ? header.subject!.trim()
                      : null;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (senderName != null) ...[
                        Row(
                          children: [
                            Icon(
                              Icons.person_outline,
                              size: 13,
                              color: isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                senderName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: isDark
                                      ? const Color(0xFF94A3B8)
                                      : const Color(0xFF64748B),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                      ],
                      if (subject != null) ...[
                        Text(
                          subject,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 4),
                      ],
                      Text(
                        EmailHtmlSanitizer.extractPlainText(
                          entry.content,
                          cleanMarkdown: true,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: isDark
                              ? const Color(0xFFCBD5E1)
                              : const Color(0xFF475569),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ] else ...[
              MarkdownPreviewText(
                text: entry.content,
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: isDark
                      ? const Color(0xFFF1F5F9)
                      : const Color(0xFF1E293B),
                ),
              ),
            ],

            // Player de Áudio incorporado
            if (isAudio) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF334155)
                        : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        isPlayingThisAudio
                            ? Icons.pause_circle_filled
                            : Icons.play_circle_fill,
                        color: AppTheme.primaryBlue,
                        size: 32,
                      ),
                      onPressed: () => _toggleAudio(entry.mediaPath!),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Áudio gravado (${entry.mediaDurationSeconds ?? 0}s)',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Anexos
            if (attachmentsList.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: attachmentsList.map((att) {
                  final name = att['name']?.toString() ?? 'Arquivo';
                  final type = att['type']?.toString() ?? 'file';
                  return ActionChip(
                    avatar: Icon(
                      type == 'image' ? Icons.image : Icons.attach_file,
                      size: 14,
                      color: AppTheme.primaryBlue,
                    ),
                    label: Text(
                      name,
                      style: const TextStyle(fontSize: 11),
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: () {
                      final path =
                          att['path']?.toString() ?? entry.mediaPath ?? '';
                      showUniversalAttachmentViewer(
                        context,
                        filePath: path,
                        title: name,
                        fileType: type,
                      );
                    },
                  );
                }).toList(),
              ),
            ],

            const SizedBox(height: 6),
            const Divider(height: 1),
            const SizedBox(height: 6),

            // Botões de Conversão Não-Destrutiva
            if (entry.status != 'converted')
              Wrap(
                spacing: 6,
                runSpacing: 5,
                children: [
                  _buildConvertButton(
                    label: 'Virar Tarefa',
                    icon: Icons.check_circle_outline,
                    color: const Color(0xFF10B981),
                    onTap: () => _showConvertToTaskDialog(entry),
                  ),
                  _buildConvertButton(
                    label: 'Virar Projeto',
                    icon: Icons.folder_special_outlined,
                    color: const Color(0xFF3B82F6),
                    onTap: () => _showConvertToProjectDialog(entry),
                  ),
                  _buildConvertButton(
                    label: 'Virar Nota',
                    icon: Icons.note_add_outlined,
                    color: const Color(0xFF8B5CF6),
                    onTap: () => _showConvertToNoteDialog(entry),
                  ),
                  _buildConvertButton(
                    label: 'Virar Pergunta',
                    icon: Icons.help_outline,
                    color: const Color(0xFFF59E0B),
                    onTap: () => _showConvertToQuestionDialog(entry),
                  ),
                ],
              )
            else
              Row(
                children: [
                  const Icon(Icons.check_circle, size: 16, color: Colors.green),
                  const SizedBox(width: 6),
                  Text(
                    'Convertido em ${_entityTypeLabel(entry.convertedEntityType ?? '')}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Colors.green,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSourceBadge(String sourceType) {
    IconData icon;
    Color color;
    String label;

    switch (sourceType) {
      case 'audio':
        icon = Icons.mic;
        color = Colors.redAccent;
        label = 'Áudio';
        break;
      case 'image':
        icon = Icons.image;
        color = Colors.purpleAccent;
        label = 'Foto';
        break;
      case 'file':
        icon = Icons.attach_file;
        color = Colors.orangeAccent;
        label = 'Arquivo';
        break;
      default:
        icon = Icons.edit_note;
        color = AppTheme.primaryBlue;
        label = 'Ideia';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConvertButton({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // DIÁLOGOS DE CONVERSÃO RÁPIDA
  // ==========================================
}
