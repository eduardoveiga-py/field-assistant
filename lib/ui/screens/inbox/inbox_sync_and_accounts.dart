part of '../inbox_screen.dart';

extension _InboxSyncAndAccounts on _InboxScreenState {
  String? _extractCaptureAccountEmail(InboxEntry entry) {
    if (entry.sourceType != 'email') {
      return null;
    }
    // 1. Tenta extrair de metadata (padrão gravado por EmailSyncCoordinator)
    if (entry.metadata.isNotEmpty) {
      try {
        final decoded = jsonDecode(entry.metadata);
        if (decoded is Map<String, dynamic>) {
          final emailMap = decoded['email'];
          if (emailMap is Map<String, dynamic>) {
            final acc = emailMap['accountEmail'];
            if (acc is String && acc.trim().isNotEmpty) {
              return acc.trim().toLowerCase();
            }
          }
          final direct = decoded['accountEmail'];
          if (direct is String && direct.trim().isNotEmpty) {
            return direct.trim().toLowerCase();
          }
        }
      } catch (_) {}
    }

    // 2. Fallback legado em attachments
    if (entry.attachments.isNotEmpty) {
      try {
        final decoded = jsonDecode(entry.attachments);
        if (decoded is Map<String, dynamic>) {
          final direct = decoded['accountEmail'];
          if (direct is String && direct.trim().isNotEmpty) {
            return direct.trim().toLowerCase();
          }
          final emailMap = decoded['email'];
          if (emailMap is Map<String, dynamic>) {
            final nested = emailMap['accountEmail'];
            if (nested is String && nested.trim().isNotEmpty) {
              return nested.trim().toLowerCase();
            }
          }
        }
      } catch (_) {}
    }
    return null;
  }

  ({String? from, String? subject}) _extractCaptureEmailHeader(
    InboxEntry entry,
  ) {
    if (entry.sourceType != 'email' || entry.metadata.isEmpty) {
      return (from: null, subject: null);
    }
    try {
      final decoded = jsonDecode(entry.metadata);
      if (decoded is Map<String, dynamic>) {
        final emailMap = decoded['email'];
        if (emailMap is Map<String, dynamic>) {
          final from = emailMap['from'] as String?;
          final subject = emailMap['subject'] as String?;
          return (from: from, subject: subject);
        }
      }
    } catch (_) {}
    return (from: null, subject: null);
  }

  List<InboxEntry> _filterCapturesByAccount(List<InboxEntry> entries) {
    if (_selectedCaptureAccount == '__all__') return entries;
    if (_selectedCaptureAccount == '__none__') {
      return entries.where((e) => e.sourceType != 'email').toList();
    }
    final target = _selectedCaptureAccount.trim().toLowerCase();
    return entries
        .where(
          (e) => _extractCaptureAccountEmail(e)?.trim().toLowerCase() == target,
        )
        .toList();
  }

  Widget _buildCaptureAccountFilterBar(bool isDark) {
    return FutureBuilder<List<EmailAccount>>(
      future: _getAccountsFuture(),
      builder: (context, snapshot) {
        final accounts = snapshot.data ?? const <EmailAccount>[];
        final items = <DropdownMenuItem<String>>[
          const DropdownMenuItem(
            value: '__all__',
            child: Text('Todas as caixas'),
          ),
          const DropdownMenuItem(
            value: '__none__',
            child: Text('Nenhuma (só manuais)'),
          ),
          for (final acc in accounts)
            DropdownMenuItem(
              value: acc.email.toLowerCase(),
              child: Text(
                acc.name.trim().isNotEmpty ? acc.name : acc.email,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ];
        final validValues = items.map((e) => e.value).toSet();
        final currentValue = validValues.contains(_selectedCaptureAccount)
            ? _selectedCaptureAccount
            : '__all__';
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: SearchableDropdownFormField<String>(
            initialValue: currentValue,
            isDense: true,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Caixa de captura',
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            items: items,
            onChanged: (value) {
              if (value == null) return;
              _updateState(() => _selectedCaptureAccount = value);
            },
          ),
        );
      },
    );
  }

  Future<void> _toggleAudio(String path) async {
    if (_currentlyPlayingPath == path && _isPlaying) {
      await _playerService.pause();
    } else {
      _currentlyPlayingPath = path;
      await _playerService.play(path);
    }
  }

  String _friendlySyncError(Object e, [EmailAccount? acc]) {
    return EmailSyncCoordinator.friendlyErrorMessage(e, acc);
  }

  Future<List<EmailAccount>> _findMissingLocalCredentialAccounts(
    AppDatabase db,
    List<EmailAccount> accounts,
  ) async {
    final missing = <EmailAccount>[];
    for (final acc in accounts) {
      if (!acc.isActive || acc.isOAuth) continue;
      if (!await EmailAccountsManager.hasLocalCredentials(acc, db)) {
        missing.add(acc);
      }
    }
    return missing;
  }

  Future<void> _promptLocalEmailPassword(EmailAccount acc) async {
    final ctrl = TextEditingController();
    var obscure = true;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Senha Local do Aparelho'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'A conta "${acc.name}" (${acc.email}) foi recebida via E2EE sem senha. '
                'Salve a senha localmente apenas neste aparelho:',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                obscureText: obscure,
                decoration: InputDecoration(
                  labelText: 'Senha / App Password',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    icon: Icon(
                      obscure ? Icons.visibility : Icons.visibility_off,
                    ),
                    onPressed: () => setDlgState(() => obscure = !obscure),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () async {
                final clean = ctrl.text.trim();
                if (clean.isEmpty) return;
                await EmailAccountsManager.setLocalAccountPassword(
                  acc.id,
                  clean,
                );
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  _updateState(() {
                    _accountsFuture = null;
                  });
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Credencial local salva para ${acc.email}.',
                      ),
                      backgroundColor: AppTheme.successGreen,
                    ),
                  );
                }
              },
              child: const Text('Salvar neste Aparelho'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
  }

  Widget _buildSyncedAccountsBanner(bool isDark) {
    final db = ref.read(repositoryProvider).db;
    return StreamBuilder<List<EmailAccount>>(
      stream: EmailAccountsManager.watchAccounts(db),
      builder: (context, snapshot) {
        final accounts = snapshot.data ?? const <EmailAccount>[];
        if (accounts.isEmpty) return const SizedBox.shrink();

        if (kIsWeb) {
          final hasNativeOnly = accounts.any(
            (a) => a.isActive && !a.supportsDirectBrowserSync,
          );
          if (!hasNativeOnly) return const SizedBox.shrink();
          return Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 2),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.teal.withValues(alpha: isDark ? 0.16 : 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.teal.withValues(alpha: 0.35)),
            ),
            child: const Row(
              children: [
                Icon(
                  Icons.verified_user_outlined,
                  size: 15,
                  color: Colors.teal,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Contas Exchange/IMAP sincronizadas via E2EE: leitura e pesquisa no navegador (senhas permanecem apenas nos aparelhos configurados).',
                    style: TextStyle(fontSize: 11, color: Colors.teal),
                  ),
                ),
              ],
            ),
          );
        }

        return FutureBuilder<List<EmailAccount>>(
          future: _findMissingLocalCredentialAccounts(db, accounts),
          builder: (context, missingSnap) {
            final missing = missingSnap.data ?? const <EmailAccount>[];
            if (missing.isEmpty) return const SizedBox.shrink();
            final target = missing.first;
            return Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 2),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: isDark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: Colors.amber.shade700.withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.vpn_key_outlined,
                    size: 15,
                    color: Colors.amber.shade700,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      missing.length == 1
                          ? '${target.email}: leitura E2EE ativa (sem senha local neste aparelho).'
                          : '${missing.length} contas E2EE sem senha local neste aparelho.',
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark
                            ? Colors.amber.shade200
                            : Colors.amber.shade900,
                      ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () => _promptLocalEmailPassword(target),
                    child: const Text(
                      'Definir Senha',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _syncEmails() async {
    if (_isSyncingEmails) return;
    _updateState(() => _isSyncingEmails = true);
    try {
      final db = ref.read(repositoryProvider).db;
      final coordinator = EmailSyncCoordinator(
        db,
        jwEmailService: ref.read(jwEmailServiceProvider),
      );
      final res = await coordinator.syncAll(interactive: true);

      unawaited(() async {
        try {
          await ref.read(supabaseSyncServiceProvider).sync();
        } catch (e, st) {
          AppLogger.debug(
            'Push/Pull Supabase pós-sync de e-mail adiado: $e',
            st,
          );
        }
      }());

      if (mounted) {
        if (res.failedDetails.isNotEmpty && res.accountsSynced == 0) {
          await _showSyncOrMutationErrorSnackBar(
            warnings: [
              'Falha na sincronização de e-mail:\n${res.failedDetails.join('\n')}',
            ],
            isError: true,
            duration: const Duration(seconds: 6),
          );
        } else if (res.accountsSynced > 0 && res.failedDetails.isNotEmpty) {
          await _showSyncOrMutationErrorSnackBar(
            warnings: [
              'Sincronização parcial: ${res.totalMessagesSaved} nova(s) mensagem(ns) de ${res.accountsSynced} conta(s). '
                  'Falhas:\n${res.failedDetails.join('\n')}',
            ],
            duration: const Duration(seconds: 6),
          );
        } else if (res.accountsSynced > 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Sincronização global concluída: ${res.totalMessagesSaved} nova(s) mensagem(ns) de ${res.accountsSynced} conta(s) e todas as pastas.',
              ),
              backgroundColor: AppTheme.successGreen,
            ),
          );
        } else {
          final accounts = await EmailAccountsManager.loadAccounts(db);
          if (!mounted) return;
          if (accounts.isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Nenhuma conta de e-mail cadastrada. Adicione uma em Configurações.',
                ),
              ),
            );
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Nenhuma conta ativa para sincronização.'),
              ),
            );
          }
        }
      }
      return;
    } catch (e, st) {
      AppLogger.warning('Erro ao sincronizar e-mails: $e', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Erro ao sincronizar e-mails: ${_friendlySyncError(e)}',
            ),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        _updateState(() => _isSyncingEmails = false);
      }
    }
  }

  Widget _buildLockedInboxScreen(bool isDark, dynamic biometric) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: const Color(0xFF6366F1).withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.fingerprint_rounded,
                size: 56,
                color: Color(0xFF6366F1),
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Área Protegida — Inbox & E-mails JW',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            const Text(
              'Todas as capturas, e-mails teocráticos permanentes e cartas do Hub estão protegidos por criptografia e biometria.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey, fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF6366F1),
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
              ),
              icon: const Icon(Icons.lock_open, size: 18),
              label: const Text(
                'Autenticar com Biometria / PIN',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              onPressed: () async {
                final authenticated = await biometric.authenticate(
                  context: context,
                  localizedReason: 'Confirme sua identidade para acessar a Inbox, cartas e e-mails.',
                );
                if (authenticated && mounted) {
                  _updateState(() {});
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openEmailContactsManager() async {
    final selectedEmail = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const EmailContactsScreen()),
    );
    if (selectedEmail != null && selectedEmail.trim().isNotEmpty && mounted) {
      _showNewDraftDialog(initialTo: selectedEmail.trim());
    }
  }
}
