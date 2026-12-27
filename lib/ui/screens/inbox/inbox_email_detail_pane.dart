part of '../inbox_screen.dart';

extension _InboxEmailDetailPane on _InboxScreenState {
  Widget _buildOutlookDetailPane(
    JwEmailMessage msg,
    bool isDark,
    List<EmailAccount> accounts, {
    bool isFullScreen = false,
  }) {
    final acc = accounts.cast<EmailAccount?>().firstWhere(
      (a) => a?.email.toLowerCase() == (msg.accountEmail ?? '').toLowerCase(),
      orElse: () => accounts.cast<EmailAccount?>().firstWhere(
        (a) => a?.email.toLowerCase() == msg.to.toLowerCase(),
        orElse: () => null,
      ),
    );
    final isExchange = acc?.incomingProtocol == 'exchange';
    final rawName = acc?.name.trim() ?? '';
    final accountName =
        (rawName.isNotEmpty &&
            (isExchange || rawName.toLowerCase() != 'jw mail'))
        ? rawName
        : (isExchange
              ? 'JW Mail'
              : (acc?.isGmailApi == true
                    ? 'Gmail'
                    : (acc?.isMicrosoftGraph == true ? 'Outlook' : 'E-mail')));

    final senderName = EmailHtmlSanitizer.displaySenderName(msg.from);
    final senderEmail = EmailHtmlSanitizer.extractEmailAddress(msg.from);
    final initials = EmailHtmlSanitizer.senderInitials(msg.from);

    return Container(
      color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Cabeçalho Outlook compacto para maximizar área de leitura
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              border: Border(
                bottom: BorderSide(
                  color: isDark
                      ? const Color(0xFF334155)
                      : const Color(0xFFE2E8F0),
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Assunto + Botão Maximizar Tela Cheia
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: SelectableText(
                        msg.subject.trim().isEmpty
                            ? '(Sem assunto)'
                            : msg.subject,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: isDark
                              ? Colors.white
                              : const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    if (!isFullScreen)
                      IconButton(
                        key: const Key('btn_maximize_email'),
                        tooltip: 'Maximizar tela cheia',
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.all(6),
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        icon: const Icon(Icons.open_in_full, size: 18),
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (ctx) => Scaffold(
                                appBar: AppBar(
                                  title: Text(
                                    msg.subject.trim().isEmpty
                                        ? '(Sem assunto)'
                                        : msg.subject,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                body: _buildOutlookDetailPane(
                                  msg,
                                  isDark,
                                  accounts,
                                  isFullScreen: true,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 8),

                // Linha do remetente com Avatar, Nome/E-mail, Badges e Data
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    CircleAvatar(
                      radius: 17,
                      backgroundColor: AppTheme.primaryBlue.withValues(
                        alpha: 0.15,
                      ),
                      child: Text(
                        initials,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.primaryBlue,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  senderName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                              if (senderEmail.isNotEmpty &&
                                  senderEmail != senderName) ...[
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    '<$senderEmail>',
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
                          const SizedBox(height: 2),
                          Text(
                            'Para: ${msg.to}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          _formatDate(msg.date),
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF64748B),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Badge da Conta
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryBlue.withValues(
                                  alpha: 0.12,
                                ),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                accountName,
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.primaryBlue,
                                ),
                              ),
                            ),
                            if (msg.folderName != null &&
                                msg.folderName!.isNotEmpty) ...[
                              const SizedBox(width: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.grey.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  msg.folderName!,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w500,
                                    color: isDark
                                        ? const Color(0xFFCBD5E1)
                                        : const Color(0xFF475569),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Corpo rolável com HTML rico ou texto + Anexos
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (msg.isPendingRelay ||
                      (msg.relayError?.isNotEmpty ?? false)) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: (msg.relayError?.isNotEmpty ?? false)
                            ? Colors.red.withValues(alpha: 0.1)
                            : Colors.indigo.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: (msg.relayError?.isNotEmpty ?? false)
                              ? Colors.red.withValues(alpha: 0.4)
                              : Colors.indigo.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            (msg.relayError?.isNotEmpty ?? false)
                                ? Icons.error_outline
                                : Icons.cloud_sync_outlined,
                            size: 16,
                            color: (msg.relayError?.isNotEmpty ?? false)
                                ? Colors.red
                                : Colors.indigo,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              (msg.relayError?.isNotEmpty ?? false)
                                  ? 'Falha no servidor oficial: ${msg.relayError}'
                                  : 'Alteração ou envio sincronizado via E2EE — aguardando dispositivo autenticado efetivar no servidor.',
                              style: TextStyle(
                                fontSize: 12,
                                color: (msg.relayError?.isNotEmpty ?? false)
                                    ? Colors.red.shade700
                                    : (isDark
                                          ? Colors.indigo.shade200
                                          : Colors.indigo.shade800),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  _ProfessionalEmailBodyView(
                    text: msg.bodyText,
                    html: msg.bodyHtml,
                    isDark: isDark,
                    attachments: msg.attachments,
                    db: ref.read(repositoryProvider).db,
                    offlineEntryId: _resolveEmailEntryId(msg),
                  ),
                  _buildEmailReferencesBar(msg, isDark),
                  if (msg.attachments.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    const Divider(),
                    const SizedBox(height: 8),
                    Text(
                      'Anexos (${msg.attachments.length})',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: isDark
                            ? const Color(0xFFCBD5E1)
                            : const Color(0xFF334155),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: msg.attachments.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final att = entry.value;
                        final name = att['name']?.toString() ?? 'anexo';
                        final sizeVal = att['size'];
                        final sizeNum = sizeVal is num ? sizeVal : null;
                        final isPdf = name.toLowerCase().endsWith('.pdf');
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: ActionChip(
                                avatar: Icon(
                                  isPdf
                                      ? Icons.picture_as_pdf
                                      : Icons.attach_file,
                                  size: 16,
                                  color: isPdf
                                      ? Colors.redAccent
                                      : AppTheme.primaryBlue,
                                ),
                                label: Text(
                                  sizeNum != null && sizeNum > 0
                                      ? '$name (${(sizeNum / 1024).toStringAsFixed(1)} KB)'
                                      : name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onPressed: () => _openAttachment(
                                  context,
                                  msg,
                                  att,
                                  accounts,
                                  index: idx,
                                ),
                              ),
                            ),
                            IconButton(
                              key: ValueKey('btn_save_att_accounts_$idx'),
                              tooltip: 'Salvar em Contas (S-27b — padrão mês anterior)',
                              icon: const Icon(
                                Icons.account_balance_outlined,
                                size: 18,
                                color: AppTheme.primaryBlue,
                              ),
                              onPressed: () =>
                                  _saveAttachmentToCongregationAccounts(
                                    context,
                                    msg,
                                    att,
                                    index: idx,
                                  ),
                            ),
                            IconButton(
                              key: ValueKey('btn_archive_attachment_$idx'),
                              tooltip: 'Salvar nos Documentos / Google Drive Cifrado',
                              icon: const Icon(
                                Icons.cloud_upload_outlined,
                                size: 18,
                              ),
                              onPressed: () =>
                                  _archiveAttachmentToKnowledgeAndDrive(
                                    context,
                                    msg,
                                    att,
                                    index: idx,
                                  ),
                            ),
                            IconButton(
                              key: ValueKey('btn_attachment_actions_$idx'),
                              tooltip:
                                  'Mais ações (Tarefa, Nota, Pesquisa, Baixar)',
                              icon: const Icon(
                                Icons.more_vert_rounded,
                                size: 18,
                              ),
                              onPressed: () => _showEmailAttachmentActionsSheet(
                                context,
                                msg,
                                att,
                                index: idx,
                                accounts: accounts,
                              ),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                  ],
                ],
              ),
            ),
          ),

          // Barra inferior compacta de ações em linha única
          _buildCompactEmailActionBar(
            msg,
            isDark: isDark,
            keyPrefix: isFullScreen ? 'fullscreen_' : '',
            onDismissParent: isFullScreen ? () => Navigator.pop(context) : null,
          ),
        ],
      ),
    );
  }

  Widget _buildCompactEmailActionBar(
    JwEmailMessage msg, {
    required bool isDark,
    VoidCallback? onDismissParent,
    bool closeOnAllActions = false,
    bool embedInContainer = true,
    String keyPrefix = '',
  }) {
    const compactPadding = EdgeInsets.symmetric(horizontal: 8, vertical: 5);
    const compactTextStyle = TextStyle(
      fontSize: 11.5,
      fontWeight: FontWeight.w600,
    );
    const compactMinSize = Size(0, 30);

    final outlinedStyle = OutlinedButton.styleFrom(
      padding: compactPadding,
      minimumSize: compactMinSize,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: compactTextStyle,
      visualDensity: VisualDensity.compact,
      side: BorderSide(
        color: isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1),
      ),
    );
    final dangerStyle = OutlinedButton.styleFrom(
      foregroundColor: Colors.redAccent,
      padding: compactPadding,
      minimumSize: compactMinSize,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: compactTextStyle,
      visualDensity: VisualDensity.compact,
      side: BorderSide(color: Colors.redAccent.withValues(alpha: 0.45)),
    );
    final filledStyle = FilledButton.styleFrom(
      padding: compactPadding,
      minimumSize: compactMinSize,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: compactTextStyle,
      visualDensity: VisualDensity.compact,
    );

    Widget compactLabel(IconData icon, String text, {Color? iconColor}) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: iconColor),
          const SizedBox(width: 4),
          Text(text, style: compactTextStyle),
        ],
      );
    }

    final actions = <Widget>[
      if (msg.isDraft)
        FilledButton(
          key: Key('${keyPrefix}btn_email_send_draft'),
          style: filledStyle,
          onPressed: () {
            onDismissParent?.call();
            _showNewDraftDialog(existingDraft: msg);
          },
          child: compactLabel(Icons.send_rounded, 'Enviar E-mail'),
        )
      else ...[
        OutlinedButton(
          key: Key('${keyPrefix}btn_email_reply'),
          style: outlinedStyle,
          onPressed: () {
            onDismissParent?.call();
            final replyTo =
                JwSmtpClient.extractValidEmailAddress(msg.from) ?? msg.from;
            final replySubj = msg.subject.toLowerCase().startsWith('re:')
                ? msg.subject
                : 'Re: ${msg.subject}';
            _showNewDraftDialog(
              initialTo: replyTo,
              initialSubject: replySubj,
              initialAccountEmail: msg.accountEmail,
              composeActionType: 'email_reply',
              replyToEntryId: msg.id,
            );
          },
          child: compactLabel(Icons.reply_rounded, 'Responder'),
        ),
        const SizedBox(width: 5),
        OutlinedButton(
          key: Key('${keyPrefix}btn_email_forward'),
          style: outlinedStyle,
          onPressed: () {
            onDismissParent?.call();
            final fwdSubj =
                msg.subject.toLowerCase().startsWith('enc:') ||
                    msg.subject.toLowerCase().startsWith('fwd:')
                ? msg.subject
                : 'Enc: ${msg.subject}';
            final rawBody = msg.bodyHtml?.trim().isNotEmpty == true
                ? msg.bodyHtml!
                : msg.bodyText;
            _showNewDraftDialog(
              initialSubject: fwdSubj,
              initialBody:
                  '\n\n---------- Mensagem encaminhada ----------\nDe: ${msg.from}\nAssunto: ${msg.subject}\n\n$rawBody',
              initialAccountEmail: msg.accountEmail,
              initialAttachments: msg.attachments,
              composeActionType: 'email_forward',
              forwardFromEntryId: msg.id,
            );
          },
          child: compactLabel(Icons.forward_to_inbox_outlined, 'Encaminhar'),
        ),
      ],
      const SizedBox(width: 5),
      OutlinedButton(
        key: Key('${keyPrefix}btn_email_toggle_read'),
        style: outlinedStyle,
        onPressed: () async {
          if (closeOnAllActions) onDismissParent?.call();
          await _markEmailsReadStatus([msg], isRead: !msg.isRead);
        },
        child: compactLabel(
          msg.isRead
              ? Icons.mark_email_unread_outlined
              : Icons.mark_email_read_outlined,
          msg.isRead ? 'Não lida' : 'Lida',
        ),
      ),
      const SizedBox(width: 5),
      Tooltip(
        message: 'Mover para outra pasta',
        child: OutlinedButton(
          key: Key('${keyPrefix}btn_email_move_folder'),
          style: outlinedStyle,
          onPressed: () async {
            if (closeOnAllActions) onDismissParent?.call();
            await _showMoveToFolderDialog([msg]);
          },
          child: compactLabel(Icons.drive_file_move_outlined, 'Mover'),
        ),
      ),
      const SizedBox(width: 5),
      OutlinedButton(
        key: Key('${keyPrefix}btn_email_to_task'),
        style: outlinedStyle,
        onPressed: () {
          if (closeOnAllActions) onDismissParent?.call();
          _convertEmailToTask(msg);
        },
        child: compactLabel(Icons.check_circle_outline, 'Virar Tarefa'),
      ),
      const SizedBox(width: 5),
      OutlinedButton(
        key: Key('${keyPrefix}btn_email_to_research'),
        style: outlinedStyle,
        onPressed: () {
          if (closeOnAllActions) onDismissParent?.call();
          _convertEmailToResearch(msg);
        },
        child: compactLabel(Icons.menu_book, 'Virar Pesquisa'),
      ),
      const SizedBox(width: 5),
      OutlinedButton(
        key: Key('${keyPrefix}btn_email_save_offline'),
        style: outlinedStyle,
        onPressed: () {
          _saveEmailCompleteOffline(context, msg);
        },
        child: compactLabel(Icons.offline_pin_outlined, 'Offline'),
      ),
      const SizedBox(width: 5),
      FilledButton.tonal(
        key: Key('${keyPrefix}btn_email_export'),
        style: filledStyle,
        onPressed: () {
          if (closeOnAllActions) onDismissParent?.call();
          _showExportEmailModal(msg);
        },
        child: compactLabel(Icons.download_rounded, 'Exportar'),
      ),
      const SizedBox(width: 5),
      OutlinedButton(
        key: Key('${keyPrefix}btn_email_delete'),
        style: dangerStyle,
        onPressed: () async {
          onDismissParent?.call();
          await _confirmDeleteEmail(msg);
        },
        child: compactLabel(
          Icons.delete_outline,
          'Excluir',
          iconColor: Colors.redAccent,
        ),
      ),
    ];

    final rowContent = LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 520 && constraints.maxWidth.isFinite) {
          return Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(mainAxisSize: MainAxisSize.min, children: actions),
            ),
          );
        }
        return SingleChildScrollView(
          key: Key('${keyPrefix}email_detail_action_bar_scroll'),
          scrollDirection: Axis.horizontal,
          child: Row(mainAxisSize: MainAxisSize.min, children: actions),
        );
      },
    );

    if (!embedInContainer) {
      return rowContent;
    }

    return Container(
      key: Key('${keyPrefix}email_detail_action_bar'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        border: Border(
          top: BorderSide(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
          ),
        ),
      ),
      child: rowContent,
    );
  }

  void _showEmailDetailsModal(
    BuildContext context,
    JwEmailMessage msg, [
    List<EmailAccount>? accounts,
  ]) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.90,
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Barra Superior do Modal
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        msg.subject,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 6),

                // Metadados
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.shield_outlined,
                            size: 14,
                            color: Color(0xFF10B981),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            msg.isDraft
                                ? 'Rascunho'
                                : (msg.isPermanentRetained
                                      ? 'Cópia local salva'
                                      : 'E-mail sincronizado'),
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF047857),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (msg.folderName != null)
                        Text(
                          'Pasta: ${msg.folderName}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      Text(
                        'De: ${msg.from}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      Text(
                        'Para: ${msg.to}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      Text(
                        'Data: ${msg.date.day}/${msg.date.month}/${msg.date.year} às ${msg.date.hour}:${msg.date.minute.toString().padLeft(2, '0')}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      if (msg.tags.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Tags: ${msg.tags.map((t) => "#$t").join(" ")}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.primaryBlue,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Corpo
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ProfessionalEmailBodyView(
                          text: msg.bodyText,
                          html: msg.bodyHtml,
                          isDark: isDark,
                          attachments: msg.attachments,
                          db: ref.read(repositoryProvider).db,
                          offlineEntryId: _resolveEmailEntryId(msg),
                        ),
                        _buildEmailReferencesBar(msg, isDark),
                        if (msg.attachments.isNotEmpty) ...[
                          const SizedBox(height: 20),
                          const Text(
                            'Anexos:',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                          ...msg.attachments.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final att = entry.value;
                            final name = att['name']?.toString() ?? 'anexo';
                            final sizeVal = att['size'];
                            final sizeNum = sizeVal is num ? sizeVal : null;
                            Future<void> openAttachment() async {
                              final accs =
                                  accounts ??
                                  await EmailAccountsManager.loadAccounts(
                                    ref.read(repositoryProvider).db,
                                  );
                              if (!ctx.mounted) return;
                              await _openAttachment(
                                ctx,
                                msg,
                                att,
                                accs,
                                index: idx,
                              );
                            }

                            return ListTile(
                              dense: true,
                              leading: const Icon(
                                Icons.attach_file,
                                color: AppTheme.primaryBlue,
                              ),
                              title: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: sizeNum != null && sizeNum > 0
                                  ? Text(
                                      '${(sizeNum / 1024).toStringAsFixed(1)} KB',
                                    )
                                  : null,
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Salvar em Contas (S-27b — padrão mês anterior)',
                                    icon: const Icon(
                                      Icons.account_balance_outlined,
                                      color: AppTheme.primaryBlue,
                                    ),
                                    onPressed: () =>
                                        _saveAttachmentToCongregationAccounts(
                                          ctx,
                                          msg,
                                          att,
                                          index: idx,
                                        ),
                                  ),
                                  IconButton(
                                    tooltip: 'Salvar nos Documentos / Google Drive Cifrado',
                                    icon: const Icon(
                                      Icons.cloud_upload_outlined,
                                    ),
                                    onPressed: () =>
                                        _archiveAttachmentToKnowledgeAndDrive(
                                          ctx,
                                          msg,
                                          att,
                                          index: idx,
                                        ),
                                  ),
                                  IconButton(
                                    tooltip: 'Mais ações (Tarefa, Nota, Pesquisa, Baixar)',
                                    icon: const Icon(Icons.more_vert_rounded),
                                    onPressed: () =>
                                        _showEmailAttachmentActionsSheet(
                                          ctx,
                                          msg,
                                          att,
                                          index: idx,
                                          accounts: accounts,
                                        ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.open_in_new),
                                    onPressed: openAttachment,
                                  ),
                                ],
                              ),
                              onTap: openAttachment,
                            );
                          }),
                        ],
                      ],
                    ),
                  ),
                ),

                const Divider(height: 12),
                // Ações compactas em linha única
                _buildCompactEmailActionBar(
                  msg,
                  isDark: isDark,
                  embedInContainer: false,
                  closeOnAllActions: true,
                  keyPrefix: 'sheet_',
                  onDismissParent: () {
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ==========================================
  // SELETOR MODAL DE CONTATOS DE E-MAIL
  // ==========================================
}
