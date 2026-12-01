part of '../inbox_screen.dart';

extension _InboxEmailCard on _InboxScreenState {
  Widget _buildEmailCard(
    JwEmailMessage msg,
    bool isDark, {
    bool isHub = false,
    bool isSelected = false,
    bool isSelectionMode = false,
    bool isChecked = false,
    VoidCallback? onTap,
    VoidCallback? onLongPress,
    List<EmailAccount>? accounts,
  }) {
    final cleanPreview = EmailHtmlSanitizer.extractPlainText(
      msg.bodyText.isNotEmpty ? msg.bodyText : msg.bodyHtml,
      cleanMarkdown: true,
    ).replaceAll('\n', ' ').trim();
    final isUnread = !msg.isRead;
    final senderName = EmailHtmlSanitizer.displaySenderName(msg.from);
    final initials = EmailHtmlSanitizer.senderInitials(msg.from);

    String? accBadge;
    if (!isHub && accounts != null && accounts.isNotEmpty) {
      final acc = accounts.firstWhereOrNull(
        (a) => a.email.toLowerCase() == (msg.accountEmail ?? '').toLowerCase(),
      );
      if (acc != null) {
        final isExchange = acc.incomingProtocol == 'exchange';
        final rawName = acc.name.trim();
        if (isExchange) {
          accBadge = rawName.isNotEmpty ? rawName : 'JW Mail';
        } else {
          if (rawName.isNotEmpty && rawName.toLowerCase() != 'jw mail') {
            accBadge = rawName;
          } else if (acc.isGmailApi) {
            accBadge = 'Gmail';
          } else if (acc.isMicrosoftGraph) {
            accBadge = 'Outlook';
          } else {
            accBadge = 'E-mail';
          }
        }
      }
    }

    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onLongPress: onLongPress,
      onTap:
          onTap ??
          () => _openEmailAndMarkRead(
            msg,
            accounts ?? _cachedAccounts,
            isMasterDetail: false,
            openModalInstead: true,
            isHub: isHub,
          ),
      child: Container(
        decoration: BoxDecoration(
          color: isSelected
              ? (isDark
                    ? const Color(0xFF1E3A8A).withValues(alpha: 0.35)
                    : const Color(0xFFDBEAFE))
              : (isDark ? const Color(0xFF1E293B) : Colors.white),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected
                ? AppTheme.primaryBlue
                : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Indicador não lido + Avatar (ou Checkbox em modo de seleção)
            if (isSelectionMode)
              SizedBox(
                width: 32,
                height: 32,
                child: Checkbox(
                  key: Key('chk_email_${msg.id}'),
                  value: isChecked,
                  visualDensity: VisualDensity.compact,
                  onChanged: (_) => onTap?.call(),
                ),
              )
            else
              Stack(
                clipBehavior: Clip.none,
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: isHub
                        ? const Color(0xFF8B5CF6).withValues(alpha: 0.16)
                        : (msg.isDraft
                              ? Colors.amber.withValues(alpha: 0.16)
                              : AppTheme.primaryBlue.withValues(alpha: 0.12)),
                    child: Text(
                      initials,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: isHub
                            ? const Color(0xFF8B5CF6)
                            : (msg.isDraft
                                  ? Colors.amber.shade800
                                  : AppTheme.primaryBlue),
                      ),
                    ),
                  ),
                  if (isUnread)
                    Positioned(
                      top: -2,
                      left: -2,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: AppTheme.primaryBlue,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
            const SizedBox(width: 10),

            // Conteúdo principal
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Linha 1: Remetente + Anexo + Data + Menu
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          senderName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: isUnread
                                ? FontWeight.w700
                                : FontWeight.w600,
                            color: isDark
                                ? (isUnread
                                      ? Colors.white
                                      : const Color(0xFFCBD5E1))
                                : (isUnread
                                      ? Colors.black87
                                      : const Color(0xFF334155)),
                          ),
                        ),
                      ),
                      if (msg.attachments.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.attach_file,
                          size: 14,
                          color: Colors.blueGrey,
                        ),
                      ],
                      const SizedBox(width: 6),
                      Text(
                        _formatDate(msg.date),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: isUnread
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: isUnread
                              ? (isDark
                                    ? Colors.blue.shade300
                                    : AppTheme.primaryBlue)
                              : Colors.grey,
                        ),
                      ),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert, size: 16),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        tooltip: 'Mais opções',
                        onSelected: (val) async {
                          if (val == 'toggle_read') {
                            await _markEmailsReadStatus([
                              msg,
                            ], isRead: !msg.isRead);
                          } else if (val == 'move_folder') {
                            await _showMoveToFolderDialog([msg]);
                          } else if (val == 'export') {
                            _showExportEmailModal(msg);
                          } else if (val == 'to_task') {
                            _convertEmailToTask(msg);
                          } else if (val == 'to_research') {
                            _convertEmailToResearch(msg);
                          } else if (val == 'delete') {
                            await _deleteEmailsWithConfirm([msg]);
                          }
                        },
                        itemBuilder: (ctx) => [
                          PopupMenuItem(
                            value: 'toggle_read',
                            child: Row(
                              children: [
                                Icon(
                                  msg.isRead
                                      ? Icons.mark_email_unread_outlined
                                      : Icons.mark_email_read_outlined,
                                  size: 18,
                                  color: AppTheme.primaryBlue,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  msg.isRead
                                      ? 'Marcar como não lida'
                                      : 'Marcar como lida',
                                ),
                              ],
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'move_folder',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.drive_file_move_outlined,
                                  size: 18,
                                  color: Colors.indigoAccent,
                                ),
                                SizedBox(width: 8),
                                Text('Mover para pasta...'),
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
                                Text('Exportar (.pdf / .md / .eml)'),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'to_task',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.check_circle_outline,
                                  size: 18,
                                  color: Colors.green,
                                ),
                                SizedBox(width: 8),
                                Text('Virar Tarefa'),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'to_research',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.menu_book,
                                  size: 18,
                                  color: Colors.purple,
                                ),
                                SizedBox(width: 8),
                                Text('Virar Artigo de Pesquisa'),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                  color: Colors.redAccent,
                                ),
                                SizedBox(width: 8),
                                Text('Excluir'),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),

                  if (msg.isDraft ||
                      isHub ||
                      (accBadge != null && accBadge.isNotEmpty)) ...[
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 4,
                      runSpacing: 2,
                      children: [
                        if (msg.isDraft)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'Rascunho',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: Colors.amber,
                              ),
                            ),
                          ),
                        if (isHub)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF8B5CF6)
                                  .withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              msg.hubType == 'form' ? 'Formulário' : 'Carta',
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF8B5CF6),
                              ),
                            ),
                          ),
                        if (accBadge != null && accBadge.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryBlue.withValues(
                                alpha: 0.14,
                              ),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              accBadge,
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.primaryBlue,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 2),

                  // Linha 2: Assunto (destaque) + prévia
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          msg.subject.trim().isEmpty
                              ? '(Sem assunto)'
                              : msg.subject,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: isUnread
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: isDark
                                ? (isUnread
                                      ? const Color(0xFFF1F5F9)
                                      : const Color(0xFFCBD5E1))
                                : (isUnread
                                      ? const Color(0xFF0F172A)
                                      : const Color(0xFF334155)),
                          ),
                        ),
                      ),
                      if (cleanPreview.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '— $cleanPreview',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // MODAL DE DETALHES DE E-MAIL / CARTA
  // ==========================================

  Future<void> _openAttachment(
    BuildContext context,
    JwEmailMessage msg,
    Map<String, dynamic> att,
    List<EmailAccount> accounts,
  ) async {
    final name = att['name']?.toString() ?? 'anexo';
    final rawPath = att['path']?.toString().trim();
    final hasPath = rawPath != null && rawPath.isNotEmpty;
    final rawType = att['type']?.toString().trim();
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    final type = (rawType != null && rawType.isNotEmpty)
        ? rawType
        : (ext.isNotEmpty ? ext : 'file');
    final base64Str = att['base64']?.toString();
    final rawBytesVal = att['rawBytes'];
    Uint8List? rawBytes;
    if (rawBytesVal is Uint8List) {
      rawBytes = rawBytesVal;
    } else if (rawBytesVal is List) {
      rawBytes = Uint8List.fromList(rawBytesVal.whereType<int>().toList());
    }

    if (rawBytes == null && base64Str != null && base64Str.isNotEmpty) {
      try {
        var cleaned = base64Str.trim();
        final idx = cleaned.indexOf('base64,');
        if (cleaned.startsWith('data:') && idx != -1) {
          cleaned = cleaned.substring(idx + 7);
        }
        cleaned = cleaned.replaceAll(RegExp(r'\s+'), '');
        rawBytes = base64.decode(cleaned);
        att['rawBytes'] = rawBytes;
      } catch (_) {}
    }

    if (rawBytes == null && !hasPath) {
      final attachmentId = att['attachmentId'] as String?;
      if (attachmentId != null && attachmentId.isNotEmpty) {
        try {
          final acc = accounts.cast<EmailAccount?>().firstWhere(
            (a) =>
                a?.email.toLowerCase() ==
                (msg.accountEmail ?? '').toLowerCase(),
            orElse: () => accounts.cast<EmailAccount?>().firstWhere(
              (a) => a?.isOAuth == true,
              orElse: () => null,
            ),
          );
          if (acc != null) {
            Uint8List? downloaded;
            if (acc.incomingProtocol == 'gmail_api') {
              downloaded = await GmailOAuthService().downloadAttachment(
                accountId: acc.id,
                messageId: msg.id,
                attachmentId: attachmentId,
              );
            } else if (acc.incomingProtocol == 'microsoft_graph') {
              downloaded = await MicrosoftOAuthService().downloadAttachment(
                accountId: acc.id,
                messageId: msg.id,
                attachmentId: attachmentId,
              );
            }
            if (downloaded != null && downloaded.isNotEmpty) {
              rawBytes = downloaded;
              att['rawBytes'] = downloaded;
            }
          }
        } catch (e) {
          AppLogger.warning('Falha ao baixar anexo sob demanda: $e');
        }
      }
    }

    if (!context.mounted) return;
    if (rawBytes == null && !hasPath) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Anexo indisponível para abrir.')),
      );
      return;
    }
    showUniversalAttachmentViewer(
      context,
      filePath: hasPath ? rawPath : name,
      title: name,
      fileType: type,
      bytes: rawBytes,
    );
  }

  void _openEmailReaderScreen(
    BuildContext context,
    JwEmailMessage msg,
    List<EmailAccount> accounts,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          appBar: AppBar(
            title: Text(
              msg.subject.trim().isEmpty ? '(Sem assunto)' : msg.subject,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          body: SafeArea(
            child: _buildOutlookDetailPane(
              msg,
              isDark,
              accounts,
              isFullScreen: true,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmailReferencesBar(JwEmailMessage msg, bool isDark) {
    final sources = '${msg.bodyText}\n${msg.bodyHtml ?? ''}';
    final refs = <({String label, String url})>[];
    final seen = <String>{};

    for (final m in RegExp(
      r'\[([^\]]+)\]\((app://ref/[^\)]+)\)',
    ).allMatches(sources)) {
      final url = m.group(2)?.trim() ?? '';
      final label = m.group(1)?.trim() ?? 'Referência';
      if (url.isNotEmpty && seen.add(url)) {
        refs.add((label: label, url: url));
      }
    }
    for (final m in RegExp(
      r'href=["\x27](app://ref/[^"\x27]+)["\x27][^>]*>([^<]+)<',
      caseSensitive: false,
    ).allMatches(sources)) {
      final url = m.group(1)?.trim() ?? '';
      final label = m.group(2)?.trim() ?? 'Referência';
      if (url.isNotEmpty && seen.add(url)) {
        refs.add((label: label, url: url));
      }
    }

    if (refs.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.accentTeal.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.bookmark_outline,
                size: 15,
                color: AppTheme.accentTeal,
              ),
              SizedBox(width: 6),
              Text(
                'Referências do App neste E-mail:',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: refs.map((r) {
              return ActionChip(
                avatar: const Icon(
                  Icons.open_in_new,
                  size: 14,
                  color: AppTheme.accentTeal,
                ),
                label: Text(r.label, style: const TextStyle(fontSize: 12)),
                onPressed: () => AppReferenceViewer.openUrl(context, r.url),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}
