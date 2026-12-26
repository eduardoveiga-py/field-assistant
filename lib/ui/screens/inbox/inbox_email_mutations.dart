part of '../inbox_screen.dart';

extension _InboxEmailMutations on _InboxScreenState {
  Future<void> _convertEmailToTask(JwEmailMessage msg) async {
    try {
      final safeAttachments = JwEmailMessage.sanitizeAttachmentsForPersistence(
        msg.attachments,
      );
      await ref
          .read(taskManagerProvider)
          .createTask(
            title: msg.subject,
            description:
                'E-mail de ${msg.from}:\n\n${EmailHtmlSanitizer.stripMarkdown(msg.bodyText)}',
            priority: 'normal',
            category: 'ministry',
            originInboxId: _resolveEmailEntryId(msg),
            tags: msg.tags,
            attachments: safeAttachments.isNotEmpty ? safeAttachments : null,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('E-mail convertido em Tarefa com sucesso!'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Erro ao converter: $e')));
      }
    }
  }

  Future<void> _convertEmailToResearch(JwEmailMessage msg) async {
    try {
      await ref
          .read(researchManagerProvider)
          .addArticle(
            title: msg.subject,
            summary: 'Correspondência JW de ${msg.from}',
            content: EmailHtmlSanitizer.stripMarkdown(msg.bodyText),
            tags: msg.tags.isNotEmpty ? msg.tags : ['email_retido'],
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Correspondência convertida em Artigo de Pesquisa!'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao converter em pesquisa: $e')),
        );
      }
    }
  }

  JwEmailMessage _captureEntryToJwEmail(InboxEntry entry) {
    if (entry.metadata.isNotEmpty) {
      try {
        final decoded = jsonDecode(entry.metadata);
        if (decoded is Map<String, dynamic> && decoded['email'] is Map) {
          final emailMap = Map<String, dynamic>.from(decoded['email'] as Map);
          return JwEmailMessage.fromJson(emailMap);
        }
      } catch (_) {}
    }
    final lines = entry.content.trim().split('\n');
    final subject = lines.isNotEmpty && lines.first.trim().isNotEmpty
        ? lines.first.trim()
        : 'E-mail capturado';
    final body = lines.length > 1
        ? lines.sublist(1).join('\n').trim()
        : entry.content.trim();
    return JwEmailMessage(
      id: entry.id,
      subject: subject,
      from: _extractCaptureAccountEmail(entry) ?? 'Remetente desconhecido',
      to: '',
      accountEmail: _extractCaptureAccountEmail(entry),
      date: entry.capturedAt,
      bodyText: body,
      attachments: _parseJsonList(entry.attachments),
      isRead: true,
    );
  }

  Future<void> _openEmailAndMarkRead(
    JwEmailMessage msg,
    List<EmailAccount> accounts, {
    required bool isMasterDetail,
    bool openModalInstead = false,
    bool isHub = false,
  }) async {
    _updateState(() {
      _selectedEmailId = msg.id;
      _stickyOpenedEmailId = msg.id;
      if (!msg.isRead) {
        _cachedEmails = _cachedEmails
            .map((e) => e.id == msg.id ? e.copyWith(isRead: true) : e)
            .toList();
      }
    });

    final openedMsg = msg.isRead ? msg : msg.copyWith(isRead: true);
    if (!msg.isRead) {
      unawaited(
        _markEmailsReadStatus([msg], isRead: true, showFeedback: false),
      );
    }

    if (openModalInstead) {
      _showEmailDetailsModal(context, openedMsg, accounts);
    } else if (!isMasterDetail) {
      _openEmailReaderScreen(context, openedMsg, accounts);
    }
  }

  Future<void> _reconnectAccountFromInbox(EmailAccount acc) async {
    try {
      final db = ref.read(repositoryProvider).db;
      OAuthTokenBundle? newBundle;
      if (acc.isGmailApi) {
        final primary =
            await GoogleMasterAccountService.resolvePrimaryGoogleAccount(
              db,
              persistAutoSelection: false,
            );
        final useUnified = primary == null || primary.id == acc.id;
        newBundle = await GmailOAuthService().reauthorizeAccountScopes(
          accountId: acc.id,
          scopes: useUnified
              ? GoogleMasterAccountService.unifiedPrimaryScopes
              : GmailOAuthService.defaultScopes,
        );
      } else if (acc.isMicrosoftGraph) {
        final res = await connectMicrosoftAccountWithFlow(
          context,
          accountEmailHint: acc.email,
        );
        newBundle = res?.tokenBundle;
      }
      if (newBundle == null) return;
      await const OAuthTokenStore().saveTokenBundle(acc.id, newBundle);
      if (acc.isGmailApi) {
        await GoogleMasterAccountService.mirrorPrimaryBundleToCalendarIfPermitted(
          account: acc,
          bundle: newBundle,
        );
      }
      _lastAuthWarnAt.remove(acc.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${acc.name} reconectada! Sincronizando alterações pendentes...',
          ),
          backgroundColor: AppTheme.successGreen,
        ),
      );
      unawaited(
        EmailSyncCoordinator(
          db,
          jwEmailService: ref.read(jwEmailServiceProvider),
        ).syncAll(interactive: true),
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao reconectar conta ${acc.name}', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Não foi possível reconectar ${acc.name}: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    }
  }

  Future<void> _showSyncOrMutationErrorSnackBar({
    required List<String> warnings,
    bool passive = false,
    bool isError = false,
    Duration duration = const Duration(seconds: 4),
    String prefix = '',
  }) async {
    if (!mounted || warnings.isEmpty) return;
    final primaryText = warnings.first;
    final lower = primaryText.toLowerCase();
    final isAuthIssue =
        lower.contains('expirad') ||
        lower.contains('autentica') ||
        lower.contains('reconectar') ||
        lower.contains('reautorizar') ||
        lower.contains('escopo') ||
        lower.contains('403') ||
        lower.contains('401') ||
        lower.contains('token');

    EmailAccount? matchedOAuthAcc;
    if (isAuthIssue) {
      final db = ref.read(repositoryProvider).db;
      final accounts = _cachedAccounts.isNotEmpty
          ? _cachedAccounts
          : await EmailAccountsManager.loadAccounts(db);
      for (final acc in accounts) {
        if (!acc.isOAuth) continue;
        if (lower.contains(acc.name.toLowerCase()) ||
            lower.contains(acc.email.toLowerCase()) ||
            (acc.isGmailApi && lower.contains('gmail')) ||
            (acc.isMicrosoftGraph &&
                (lower.contains('microsoft') ||
                    lower.contains('outlook') ||
                    lower.contains('hotmail')))) {
          matchedOAuthAcc = acc;
          break;
        }
      }
      if (passive && matchedOAuthAcc != null) {
        final lastAt = _lastAuthWarnAt[matchedOAuthAcc.id];
        if (lastAt != null &&
            DateTime.now().difference(lastAt) < const Duration(seconds: 30)) {
          return;
        }
        _lastAuthWarnAt[matchedOAuthAcc.id] = DateTime.now();
      }
    }

    if (!mounted) return;
    final displayText = prefix.isNotEmpty ? '$prefix$primaryText' : primaryText;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(displayText),
        backgroundColor: isError
            ? Theme.of(context).colorScheme.error
            : Colors.orange.shade800,
        duration: duration,
        action: matchedOAuthAcc != null
            ? SnackBarAction(
                label:
                    (lower.contains('403') ||
                        lower.contains('escopo') ||
                        lower.contains('reautorizar'))
                    ? 'Reautorizar'
                    : 'Reconectar',
                textColor: Colors.white,
                onPressed: () => _reconnectAccountFromInbox(matchedOAuthAcc!),
              )
            : null,
      ),
    );
  }

  Future<void> _markEmailsReadStatus(
    List<JwEmailMessage> targets, {
    required bool isRead,
    bool showFeedback = true,
  }) async {
    if (targets.isEmpty) return;
    try {
      final db = ref.read(repositoryProvider).db;
      final coordinator = EmailSyncCoordinator(
        db,
        jwEmailService: ref.read(jwEmailServiceProvider),
      );
      final res = await coordinator.updateReadStatus(
        targets,
        isRead: isRead,
        interactive: showFeedback,
      );
      if (!mounted) return;
      unawaited(() async {
        try {
          await ref.read(supabaseSyncServiceProvider).sync();
        } catch (e, st) {
          AppLogger.debug('Sync pós-leitura de e-mail adiado: $e', st);
        }
      }());
      if (showFeedback) {
        _updateState(() {
          _isEmailSelectionMode = false;
          _selectedEmailIds.clear();
        });
      }
      if (res.warnings.isNotEmpty) {
        await _showSyncOrMutationErrorSnackBar(
          warnings: res.warnings,
          passive: !showFeedback,
        );
      } else if (showFeedback) {
        final label = isRead ? 'lida(s)' : 'não lida(s)';
        final syncSuffix = res.remoteSynced > 0
            ? ' e sincronizada(s) com o servidor.'
            : (res.delegatedRelay > 0
                  ? ' (sincronizado via E2EE — aguardando dispositivo autenticado).'
                  : '.');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${targets.length} mensagem(ns) marcada(s) como $label$syncSuffix',
            ),
          ),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao atualizar status de leitura', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Erro ao atualizar leitura: ${_friendlySyncError(e)}',
            ),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    }
  }

  Future<void> _showMoveToFolderDialog(List<JwEmailMessage> targets) async {
    if (targets.isEmpty) return;
    const folders = [
      ('Caixa de Entrada', Icons.inbox_outlined),
      ('Enviadas', Icons.send_outlined),
      ('Rascunhos', Icons.drafts_outlined),
      ('Spam', Icons.report_gmailerrorred_outlined),
      ('Lixeira', Icons.delete_outline),
    ];
    final destination = await showDialog<String>(
      context: context,
      builder: (dlgCtx) => SimpleDialog(
        title: Text(
          targets.length == 1
              ? 'Mover e-mail para pasta'
              : 'Mover ${targets.length} e-mails para pasta',
        ),
        children: folders.map((item) {
          return SimpleDialogOption(
            key: Key('opt_move_folder_${item.$1}'),
            onPressed: () => Navigator.pop(dlgCtx, item.$1),
            child: Row(
              children: [
                Icon(item.$2, size: 18, color: AppTheme.primaryBlue),
                const SizedBox(width: 12),
                Text(item.$1),
              ],
            ),
          );
        }).toList(),
      ),
    );
    if (destination == null || !mounted) return;

    try {
      final db = ref.read(repositoryProvider).db;
      final coordinator = EmailSyncCoordinator(
        db,
        jwEmailService: ref.read(jwEmailServiceProvider),
      );
      final res = await coordinator.moveMessagesToFolder(
        targets,
        targetFolderName: destination,
        interactive: true,
      );
      if (!mounted) return;
      unawaited(() async {
        try {
          await ref.read(supabaseSyncServiceProvider).sync();
        } catch (e, st) {
          AppLogger.debug('Sync pós-movimentação de e-mail adiado: $e', st);
        }
      }());
      _updateState(() {
        _isEmailSelectionMode = false;
        _selectedEmailIds.clear();
        if (targets.any((m) => m.id == _selectedEmailId)) {
          _stickyOpenedEmailId = null;
        }
      });
      if (res.warnings.isNotEmpty) {
        await _showSyncOrMutationErrorSnackBar(
          warnings: res.warnings,
          prefix:
              '${targets.length} mensagem(ns) movida(s) para "$destination". ',
        );
      } else {
        final syncNote = res.remoteSynced > 0
            ? ' e atualizado no servidor.'
            : (res.delegatedRelay > 0
                  ? ' (enviado via E2EE — aguardando dispositivo autenticado).'
                  : '.');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${targets.length} mensagem(ns) movida(s) para "$destination"$syncNote',
            ),
          ),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao mover e-mails para $destination', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao mover pasta: ${_friendlySyncError(e)}'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    }
  }

  Future<void> _deleteEmailsWithConfirm(List<JwEmailMessage> targets) async {
    if (targets.isEmpty) return;
    final allInTrash = targets.every((m) => m.folderName == 'Lixeira');
    final isSingle = targets.length == 1;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text(
          allInTrash
              ? (isSingle
                    ? 'Excluir permanentemente?'
                    : 'Excluir ${targets.length} permanentemente?')
              : (isSingle
                    ? 'Excluir e-mail?'
                    : 'Excluir ${targets.length} e-mails?'),
        ),
        content: Text(
          allInTrash
              ? 'As mensagens já estão na Lixeira e serão removidas permanentemente do aplicativo e do servidor.'
              : 'As mensagens serão movidas para a Lixeira local e no servidor conectado.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            key: const Key('btn_confirm_delete_emails'),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dlgCtx, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    try {
      final db = ref.read(repositoryProvider).db;
      final coordinator = EmailSyncCoordinator(
        db,
        jwEmailService: ref.read(jwEmailServiceProvider),
      );
      final res = await coordinator.deleteMessages(targets, interactive: true);
      if (!mounted) return;
      unawaited(() async {
        try {
          await ref.read(supabaseSyncServiceProvider).sync();
        } catch (e, st) {
          AppLogger.debug('Sync pós-exclusão de e-mail adiado: $e', st);
        }
      }());
      _updateState(() {
        _isEmailSelectionMode = false;
        _selectedEmailIds.clear();
        if (targets.any((m) => m.id == _selectedEmailId)) {
          _selectedEmailId = null;
          _stickyOpenedEmailId = null;
        }
      });
      final relaySuffix = res.delegatedRelay > 0
          ? ' Sincronizado via E2EE para efetivação no servidor.'
          : '';
      final msg = allInTrash
          ? '${targets.length} e-mail(s) excluído(s) definitivamente.$relaySuffix'
          : '${targets.length} e-mail(s) movido(s) para a Lixeira.$relaySuffix';
      if (res.warnings.isNotEmpty) {
        await _showSyncOrMutationErrorSnackBar(
          warnings: res.warnings,
          prefix: '$msg ',
        );
      } else {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao excluir e-mails', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao excluir e-mails: ${_friendlySyncError(e)}'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    }
  }

  Future<void> _confirmDeleteEmail(JwEmailMessage msg) async {
    await _deleteEmailsWithConfirm([msg]);
  }
}

Future<void> _showInboxContactPickerModal(
  BuildContext context,
  WidgetRef ref, {
  required ValueChanged<String> onSelected,
}) async {
  final db = ref.read(repositoryProvider).db;
  final allContacts = await EmailContactsManager.getAllSuggestions(db);
  if (!context.mounted) return;
  final searchCtrl = TextEditingController();
  final selectedEmails = <String>{};

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) {
        final query = searchCtrl.text.trim().toLowerCase();
        final filtered = allContacts.where((c) {
          return query.isEmpty ||
              c.name.toLowerCase().contains(query) ||
              c.email.toLowerCase().contains(query);
        }).toList();

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.85,
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.contacts, color: AppTheme.primaryBlue),
                          SizedBox(width: 8),
                          Text(
                            'Selecionar Destinatários',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: searchCtrl,
                    decoration: InputDecoration(
                      hintText: 'Pesquisar por nome ou e-mail...',
                      prefixIcon: const Icon(Icons.search),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onChanged: (_) => setModalState(() {}),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.person_search,
                                  size: 48,
                                  color: Colors.grey.shade400,
                                ),
                                const SizedBox(height: 8),
                                const Text(
                                  'Nenhum contato encontrado.',
                                  style: TextStyle(color: Colors.grey),
                                ),
                              ],
                            ),
                          )
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (c, i) {
                              final contact = filtered[i];
                              final isChecked = selectedEmails.contains(
                                contact.email,
                              );
                              return CheckboxListTile(
                                value: isChecked,
                                onChanged: (val) {
                                  setModalState(() {
                                    if (val == true) {
                                      selectedEmails.add(contact.email);
                                    } else {
                                      selectedEmails.remove(contact.email);
                                    }
                                  });
                                },
                                title: Text(
                                  contact.name.isNotEmpty
                                      ? contact.name
                                      : contact.email,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                                subtitle: Text(
                                  contact.email,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                secondary: CircleAvatar(
                                  radius: 18,
                                  backgroundColor: AppTheme.primaryBlue
                                      .withValues(alpha: 0.12),
                                  child: Text(
                                    (contact.name.isNotEmpty
                                            ? contact.name
                                            : contact.email)[0]
                                        .toUpperCase(),
                                    style: const TextStyle(
                                      color: AppTheme.primaryBlue,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${selectedEmails.length} selecionado(s)',
                        style: const TextStyle(
                          fontSize: 13,
                          color: Colors.grey,
                        ),
                      ),
                      FilledButton(
                        onPressed: selectedEmails.isEmpty
                            ? null
                            : () {
                                onSelected(selectedEmails.join(', '));
                                Navigator.pop(ctx);
                              },
                        child: const Text('Confirmar Destinatários'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

// ==========================================
// COMPOR / EDITAR / ENVIAR E-MAIL TEOCRÁTICO
// ==========================================

String _extractLastRecipientToken(String text) {
  if (text.isEmpty) return '';
  final parts = text.split(',');
  return parts.last.trim();
}

void _applyRecipientSuggestion(TextEditingController ctrl, String email) {
  final raw = ctrl.text;
  final parts = raw
      .split(',')
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isNotEmpty) {
    final last = parts.last;
    if (!last.contains('@') || !last.endsWith('.')) {
      parts.removeLast();
    }
  }
  if (!parts.contains(email)) {
    parts.add(email);
  }
  ctrl.text = parts.join(', ');
}
