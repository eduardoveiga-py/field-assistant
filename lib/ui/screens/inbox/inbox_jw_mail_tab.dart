part of '../inbox_screen.dart';

extension _InboxJwMailTab on _InboxScreenState {
  Widget _buildJwMailTab(bool isDark) {
    final emailService = ref.watch(jwEmailServiceProvider);
    final isLargeScreen = MediaQuery.sizeOf(context).width >= 700;

    return Column(
      children: [
        // Barra de Busca + Botão Sincronizar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 36,
                  child: TextField(
                    controller: _emailSearchController,
                    decoration: InputDecoration(
                      hintText:
                          'Pesquisar e-mails, assuntos, remetente ou tags...',
                      hintStyle: const TextStyle(fontSize: 12),
                      prefixIcon: const Icon(Icons.search, size: 18),
                      suffixIcon: _emailSearchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 16),
                              padding: EdgeInsets.zero,
                              onPressed: () {
                                _emailSearchController.clear();
                                _updateState(() {});
                              },
                            )
                          : null,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      isDense: true,
                    ),
                    style: const TextStyle(fontSize: 12),
                    onChanged: (val) => _updateState(() {}),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                key: const Key('btn_toggle_email_selection'),
                tooltip: _isEmailSelectionMode
                    ? 'Sair da seleção'
                    : 'Selecionar e-mails',
                icon: Icon(
                  _isEmailSelectionMode
                      ? Icons.checklist_rtl_rounded
                      : Icons.checklist_rounded,
                  size: 20,
                  color: _isEmailSelectionMode ? AppTheme.primaryBlue : null,
                ),
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  _updateState(() {
                    _isEmailSelectionMode = !_isEmailSelectionMode;
                    if (!_isEmailSelectionMode) {
                      _selectedEmailIds.clear();
                    }
                  });
                },
              ),
              const SizedBox(width: 4),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 36),
                ),
                onPressed: _isSyncingEmails ? null : _syncEmails,
                icon: _isSyncingEmails
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync, size: 16),
                label: Text(
                  _isSyncingEmails ? '...' : 'Sincronizar',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              if (isLargeScreen) ...[
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  key: const Key('btn_jw_mail_contacts'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 36),
                  ),
                  onPressed: _openEmailContactsManager,
                  icon: const Icon(Icons.contacts_outlined, size: 16),
                  label: const Text('Contatos', style: TextStyle(fontSize: 12)),
                ),
                const SizedBox(width: 6),
                FilledButton.icon(
                  key: const Key('btn_new_draft_header'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primaryBlue,
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 36),
                  ),
                  onPressed: _showNewDraftDialog,
                  icon: const Icon(Icons.edit_note, size: 16),
                  label: const Text(
                    'Novo Rascunho',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ],
          ),
        ),

        // Barra Dedicada de Pastas (Compacta)
        Container(
          key: const Key('email_folder_selector_bar'),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ...const [
                  'Todas as pastas',
                  'Caixa de Entrada',
                  'Enviadas',
                  'Rascunhos',
                  'Spam',
                  'Lixeira',
                ].map((folder) {
                  final currentFolder =
                      _selectedEmailFolder ?? 'Todas as pastas';
                  final isSelected = currentFolder == folder;
                  IconData icon;
                  switch (folder) {
                    case 'Caixa de Entrada':
                      icon = Icons.inbox_outlined;
                      break;
                    case 'Enviadas':
                    case 'Enviados':
                      icon = Icons.send_outlined;
                      break;
                    case 'Rascunhos':
                      icon = Icons.drafts_outlined;
                      break;
                    case 'Spam':
                      icon = Icons.report_outlined;
                      break;
                    case 'Lixeira':
                      icon = Icons.delete_outline;
                      break;
                    default:
                      icon = Icons.folder_outlined;
                  }
                  final chipKey =
                      'folder_chip_${folder.toLowerCase().replaceAll(' ', '_')}';
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: Key(chipKey),
                      avatar: Icon(icon, size: 14),
                      label: Text(folder, style: const TextStyle(fontSize: 11)),
                      selected: isSelected,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 0,
                      ),
                      selectedColor: AppTheme.primaryBlue.withValues(
                        alpha: 0.2,
                      ),
                      onSelected: (val) {
                        _updateState(() {
                          _selectedEmailFolder = folder == 'Todas as pastas'
                              ? null
                              : folder;
                          _stickyOpenedEmailId = null;
                          _selectedEmailIds.clear();
                        });
                      },
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
        const Divider(height: 1),

        // Aviso contextual de contas E2EE em dispositivos secundários / Web
        _buildSyncedAccountsBanner(isDark),

        // Lista Reativa de E-mails
        Expanded(
          child: StreamBuilder<List<JwEmailMessage>>(
            stream: emailService.watchRetainedEmails(
              hubOnly: false,
              tagFilter: _selectedEmailTag,
              searchQuery: _emailSearchController.text,
            ),
            builder: (ctx, snapshot) {
              if (snapshot.hasData) {
                _cachedEmails = snapshot.data!;
              }
              if (snapshot.connectionState == ConnectionState.waiting &&
                  _cachedEmails.isEmpty) {
                return const Center(child: CircularProgressIndicator());
              }
              final emails = snapshot.data ?? _cachedEmails;
              if (emails.isEmpty) {
                return Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.mark_email_unread_outlined,
                          size: 52,
                          color: Colors.grey.shade400,
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Nenhuma correspondência teocrática retida',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Configure suas contas de e-mail (JWPUB, Exchange, Google, Hotmail) em Ajustes e toque em Sincronizar Agora para baixar mensagens e anexos de todas as pastas.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: Colors.grey,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const SettingsScreen(),
                                  ),
                                );
                              },
                              icon: const Icon(
                                Icons.settings_outlined,
                                size: 18,
                              ),
                              label: const Text('Configurar E-mail'),
                            ),
                            FilledButton.icon(
                              onPressed: _syncEmails,
                              icon: const Icon(Icons.sync, size: 18),
                              label: const Text('Sincronizar Agora'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }

              final currentFolder = _selectedEmailFolder ?? 'Todas as pastas';
              final visible = emails.where((email) {
                if (_unreadOnly &&
                    email.isRead &&
                    email.id != _stickyOpenedEmailId) {
                  return false;
                }
                // Filtro por pasta
                if (currentFolder == 'Caixa de Entrada') {
                  final fn = (email.folderName ?? '').toLowerCase();
                  if (email.isDraft) return false;
                  if (fn.contains('enviad') ||
                      fn.contains('sent') ||
                      fn.contains('lixeir') ||
                      fn.contains('trash') ||
                      fn.contains('delet') ||
                      fn.contains('rascunh') ||
                      fn.contains('draft') ||
                      fn.contains('spam') ||
                      fn.contains('junk') ||
                      fn.contains('lixo eletr')) {
                    return false;
                  }
                } else if (currentFolder == 'Enviadas' ||
                    currentFolder == 'Enviados') {
                  final fn = (email.folderName ?? '').toLowerCase();
                  final hasSentLabel = email.labels.contains('SENT');
                  if (!fn.contains('enviad') &&
                      !fn.contains('sent') &&
                      !hasSentLabel) {
                    return false;
                  }
                } else if (currentFolder == 'Rascunhos') {
                  final fn = (email.folderName ?? '').toLowerCase();
                  if (!email.isDraft &&
                      !fn.contains('rascunh') &&
                      !fn.contains('draft')) {
                    return false;
                  }
                } else if (currentFolder == 'Spam') {
                  final fn = (email.folderName ?? '').toLowerCase();
                  if (!fn.contains('spam') &&
                      !fn.contains('junk') &&
                      !fn.contains('lixo eletr')) {
                    return false;
                  }
                } else if (currentFolder == 'Lixeira') {
                  final fn = (email.folderName ?? '').toLowerCase();
                  if (!fn.contains('lixeir') &&
                      !fn.contains('trash') &&
                      !fn.contains('delet')) {
                    return false;
                  }
                }

                // Filtro por conta de e-mail (Multi-contas)
                if (_selectedEmailAccount != null &&
                    _selectedEmailAccount!.isNotEmpty) {
                  final acc = _selectedEmailAccount!.toLowerCase();
                  final matchAccount =
                      (email.accountEmail?.toLowerCase() == acc) ||
                      email.from.toLowerCase().contains(acc) ||
                      email.to.toLowerCase().contains(acc);
                  if (!matchAccount) return false;
                }
                return true;
              }).toList();

              return FutureBuilder<List<EmailAccount>>(
                future: _getAccountsFuture(),
                builder: (ctx, accSnapshot) {
                  final accounts = accSnapshot.data ?? _cachedAccounts;
                  final visibleIds = visible.map((m) => m.id).toSet();
                  final selectedTargets = visible
                      .where((m) => _selectedEmailIds.contains(m.id))
                      .toList();
                  final allSelected =
                      visible.isNotEmpty &&
                      selectedTargets.length == visible.length;
                  final anyUnreadSelected = selectedTargets.any(
                    (m) => !m.isRead,
                  );
                  return Column(
                    children: [
                      if (_isEmailSelectionMode)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          margin: const EdgeInsets.fromLTRB(16, 4, 16, 2),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryBlue.withValues(
                              alpha: isDark ? 0.22 : 0.1,
                            ),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppTheme.primaryBlue.withValues(
                                alpha: 0.4,
                              ),
                            ),
                          ),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '${selectedTargets.length} selecionada(s)',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              TextButton(
                                key: const Key('btn_batch_select_all_emails'),
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                ),
                                onPressed: visible.isEmpty
                                    ? null
                                    : () {
                                        _updateState(() {
                                          if (allSelected) {
                                            _selectedEmailIds.clear();
                                          } else {
                                            _selectedEmailIds
                                              ..clear()
                                              ..addAll(visibleIds);
                                          }
                                        });
                                      },
                                child: Text(allSelected ? 'Limpar' : 'Todas'),
                              ),
                              FilledButton.tonalIcon(
                                key: const Key('btn_batch_move_folder'),
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.drive_file_move_outlined,
                                  size: 16,
                                ),
                                label: const Text(
                                  'Mover pasta',
                                  style: TextStyle(fontSize: 12),
                                ),
                                onPressed: selectedTargets.isEmpty
                                    ? null
                                    : () => _showMoveToFolderDialog(
                                        selectedTargets,
                                      ),
                              ),
                              FilledButton.tonalIcon(
                                key: const Key('btn_batch_mark_read'),
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                icon: Icon(
                                  anyUnreadSelected
                                      ? Icons.mark_email_read_outlined
                                      : Icons.mark_email_unread_outlined,
                                  size: 16,
                                ),
                                label: Text(
                                  anyUnreadSelected
                                      ? 'Marcar lida'
                                      : 'Não lida',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                onPressed: selectedTargets.isEmpty
                                    ? null
                                    : () => _markEmailsReadStatus(
                                        selectedTargets,
                                        isRead: anyUnreadSelected,
                                      ),
                              ),
                              FilledButton.tonalIcon(
                                key: const Key('btn_batch_delete_emails'),
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  foregroundColor: Colors.redAccent,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 16,
                                ),
                                label: const Text(
                                  'Excluir',
                                  style: TextStyle(fontSize: 12),
                                ),
                                onPressed: selectedTargets.isEmpty
                                    ? null
                                    : () => _deleteEmailsWithConfirm(
                                        selectedTargets,
                                      ),
                              ),
                              IconButton(
                                key: const Key('btn_exit_email_selection'),
                                icon: const Icon(Icons.close, size: 18),
                                tooltip: 'Sair da seleção',
                                visualDensity: VisualDensity.compact,
                                onPressed: () {
                                  _updateState(() {
                                    _isEmailSelectionMode = false;
                                    _selectedEmailIds.clear();
                                  });
                                },
                              ),
                            ],
                          ),
                        ),
                      // Barra de Seleção de Conta, Tags, Não Lidos e Contador
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: SizedBox(
                          height: 32,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            children: [
                              // Seletor de Conta (Todas as Caixas ou Conta Específica)
                              if (accounts.isNotEmpty) ...[
                                SearchablePopupMenuButton<String>(
                                  tooltip: 'Selecionar Caixa de E-mail',
                                  menuTitle: 'Selecionar Caixa de E-mail',
                                  initialValue: _selectedEmailAccount ?? '',
                                  child: Container(
                                    height: 32,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primaryBlue.withValues(
                                        alpha: 0.12,
                                      ),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.account_tree_outlined,
                                          size: 15,
                                          color: AppTheme.primaryBlue,
                                        ),
                                        const SizedBox(width: 4),
                                        Builder(
                                          builder: (ctx) {
                                            final currentAcc = accounts
                                                .cast<EmailAccount?>()
                                                .firstWhere(
                                                  (a) =>
                                                      a?.email.toLowerCase() ==
                                                      _selectedEmailAccount
                                                          ?.toLowerCase(),
                                                  orElse: () => null,
                                                );
                                            final displayAccount =
                                                currentAcc != null
                                                ? (currentAcc.name
                                                          .trim()
                                                          .isNotEmpty
                                                      ? currentAcc.name.trim()
                                                      : currentAcc.email.trim())
                                                : 'Todas as Caixas';
                                            return ConstrainedBox(
                                              constraints: const BoxConstraints(
                                                maxWidth: 130,
                                              ),
                                              child: Text(
                                                displayAccount,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.bold,
                                                  color: AppTheme.primaryBlue,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                        const Icon(
                                          Icons.arrow_drop_down,
                                          size: 16,
                                        ),
                                      ],
                                    ),
                                  ),
                                  onSelected: (val) {
                                    _updateState(() {
                                      _selectedEmailAccount = val.isEmpty
                                          ? null
                                          : val;
                                    });
                                  },
                                  itemBuilder: (ctx) => [
                                    const PopupMenuItem(
                                      value: '',
                                      child: Text(
                                        'Todas as Caixas (Unificado)',
                                      ),
                                    ),
                                    ...accounts.map(
                                      (a) => PopupMenuItem(
                                        value: a.email,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              a.name.trim().isNotEmpty
                                                  ? a.name.trim()
                                                  : a.email,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 13,
                                              ),
                                            ),
                                            if (a.name.trim().isNotEmpty &&
                                                a.name.trim() != a.email.trim())
                                              Text(
                                                a.email,
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.grey,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(width: 6),
                              ],
                              FilterChip(
                                key: const Key('filter_unread_chip'),
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 0,
                                ),
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                avatar: Icon(
                                  _unreadOnly
                                      ? Icons.mark_email_unread
                                      : Icons.mark_email_unread_outlined,
                                  size: 14,
                                ),
                                label: const Text(
                                  'Não lidos',
                                  style: TextStyle(fontSize: 11),
                                ),
                                selected: _unreadOnly,
                                selectedColor: AppTheme.primaryBlue.withValues(
                                  alpha: 0.2,
                                ),
                                onSelected: (val) {
                                  _updateState(() {
                                    _unreadOnly = val;
                                    _stickyOpenedEmailId = null;
                                  });
                                },
                              ),
                              const SizedBox(width: 6),
                              // Botão / Menu compacto de Tags
                              SearchablePopupMenuButton<String>(
                                tooltip: 'Filtrar por Tag',
                                menuTitle: 'Filtrar por Tag',
                                child: Container(
                                  height: 32,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _selectedEmailTag != null
                                        ? AppTheme.primaryBlue.withValues(
                                            alpha: 0.15,
                                          )
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: _selectedEmailTag != null
                                          ? AppTheme.primaryBlue
                                          : (isDark
                                                ? const Color(0xFF334155)
                                                : const Color(0xFFCBD5E1)),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.tag,
                                        size: 14,
                                        color: _selectedEmailTag != null
                                            ? AppTheme.primaryBlue
                                            : (isDark
                                                  ? Colors.white70
                                                  : Colors.black87),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        _selectedEmailTag != null
                                            ? '#$_selectedEmailTag'
                                            : 'Tags',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: _selectedEmailTag != null
                                              ? FontWeight.bold
                                              : FontWeight.normal,
                                          color: _selectedEmailTag != null
                                              ? AppTheme.primaryBlue
                                              : (isDark
                                                    ? Colors.white70
                                                    : Colors.black87),
                                        ),
                                      ),
                                      if (_selectedEmailTag != null) ...[
                                        const SizedBox(width: 4),
                                        InkWell(
                                          onTap: () => _updateState(
                                            () => _selectedEmailTag = null,
                                          ),
                                          child: const Icon(
                                            Icons.close,
                                            size: 13,
                                            color: AppTheme.primaryBlue,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                onSelected: (val) {
                                  _updateState(() {
                                    _selectedEmailTag = val.isEmpty
                                        ? null
                                        : val;
                                  });
                                },
                                itemBuilder: (ctx) => [
                                  const PopupMenuItem(
                                    value: '',
                                    child: Text('Todas as tags'),
                                  ),
                                  ...[
                                    'assembleia',
                                    'circuito',
                                    'cartas',
                                    'broadcasting',
                                    'notícias',
                                  ].map(
                                    (tag) => PopupMenuItem(
                                      value: tag,
                                      child: Text('#$tag'),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(width: 12),
                              // Contador de Mensagens
                              Center(
                                child: Text(
                                  '${visible.length} mensagem(ns)',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.grey,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 2),

                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final isMasterDetail = constraints.maxWidth >= 700;

                            if (visible.isEmpty) {
                              return Center(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.mail_outline,
                                      size: 48,
                                      color: Colors.grey.shade400,
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'Nenhum e-mail encontrado em "$currentFolder".',
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: Colors.grey.shade600,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }

                            final selectedMsg = visible.firstWhere(
                              (m) => m.id == _selectedEmailId,
                              orElse: () => visible.first,
                            );

                            final listWidget = ListView.separated(
                              key: const PageStorageKey('inbox_emails_list'),
                              controller: _emailsScrollController,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 4,
                              ),
                              itemCount: visible.length,
                              separatorBuilder: (c, i) =>
                                  const SizedBox(height: 4),
                              itemBuilder: (c, i) {
                                final msg = visible[i];
                                final isChecked = _selectedEmailIds.contains(
                                  msg.id,
                                );
                                final isSelected = _isEmailSelectionMode
                                    ? isChecked
                                    : (isMasterDetail &&
                                          msg.id == selectedMsg.id);
                                return _buildEmailCard(
                                  msg,
                                  isDark,
                                  isHub: false,
                                  isSelected: isSelected,
                                  isSelectionMode: _isEmailSelectionMode,
                                  isChecked: isChecked,
                                  accounts: accounts,
                                  onLongPress: () {
                                    _updateState(() {
                                      _isEmailSelectionMode = true;
                                      _selectedEmailIds.add(msg.id);
                                    });
                                  },
                                  onTap: () {
                                    if (_isEmailSelectionMode) {
                                      _updateState(() {
                                        if (_selectedEmailIds.contains(
                                          msg.id,
                                        )) {
                                          _selectedEmailIds.remove(msg.id);
                                        } else {
                                          _selectedEmailIds.add(msg.id);
                                        }
                                      });
                                      return;
                                    }
                                    _openEmailAndMarkRead(
                                      msg,
                                      accounts,
                                      isMasterDetail: isMasterDetail,
                                    );
                                  },
                                );
                              },
                            );

                            if (!isMasterDetail) {
                              return listWidget;
                            }

                            final listWidth = (constraints.maxWidth * 0.36)
                                .clamp(300.0, 420.0);

                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(width: listWidth, child: listWidget),
                                VerticalDivider(
                                  width: 1,
                                  thickness: 1,
                                  color: isDark
                                      ? const Color(0xFF334155)
                                      : const Color(0xFFE2E8F0),
                                ),
                                Expanded(
                                  child: _buildOutlookDetailPane(
                                    selectedMsg,
                                    isDark,
                                    accounts,
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  // ==========================================
  // ABA: HUB RESTRITO (TRAVA BIOMÉTRICA)
  // ==========================================
}
