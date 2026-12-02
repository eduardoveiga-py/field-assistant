part of '../settings_screen.dart';

extension _SettingsEmailAccountsCard on _SettingsScreenState {
  Widget _buildMultiAccountsConfigCard(bool isDark) {
    final db = ref.read(repositoryProvider).db;
    return Card(
      child: ExpansionTile(
        leading: const Icon(
          Icons.mark_email_read_outlined,
          color: AppTheme.primaryBlue,
        ),
        title: const Text(
          'Multi-contas de E-mail (Google, Hotmail, JWPUB)',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
        subtitle: const Text(
          'Gerencie múltiplas caixas postais unificadas estilo Outlook',
          style: TextStyle(fontSize: 12),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: StreamBuilder<List<EmailAccount>>(
              stream: EmailAccountsManager.watchAccounts(db),
              builder: (ctx, snapshot) {
                final accounts = snapshot.data ?? [];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (accounts.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'Nenhuma conta adicional configurada. O Field Assistant pode sincronizar e-mails do Google, Hotmail, JWPUB ou servidores IMAP.',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      )
                    else
                      ...accounts.map((acc) {
                        IconData icon;
                        Color iconColor;
                        switch (acc.providerType) {
                          case EmailProviderType.google:
                            icon = Icons.mail;
                            iconColor = Colors.red;
                            break;
                          case EmailProviderType.hotmail:
                            icon = Icons.email;
                            iconColor = Colors.blue;
                            break;
                          case EmailProviderType.jwpub:
                            icon = Icons.library_books;
                            iconColor = AppTheme.primaryBlue;
                            break;
                          case EmailProviderType.exchange:
                            icon = Icons.business;
                            iconColor = Colors.teal;
                            break;
                          case EmailProviderType.custom:
                            icon = Icons.alternate_email;
                            iconColor = Colors.purple;
                            break;
                        }
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    backgroundColor: iconColor.withValues(
                                      alpha: 0.15,
                                    ),
                                    child: Icon(
                                      icon,
                                      color: iconColor,
                                      size: 20,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          acc.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                          ),
                                        ),
                                        Text(
                                          '${acc.email} (${acc.providerType.label})',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (acc.isOAuth)
                                    FutureBuilder<OAuthTokenBundle?>(
                                      future: const OAuthTokenStore()
                                          .readTokenBundle(acc.id),
                                      builder: (ctx, tokenSnap) {
                                        if (tokenSnap.connectionState ==
                                            ConnectionState.waiting) {
                                          return const SizedBox.shrink();
                                        }
                                        final bundle = tokenSnap.data;
                                        final hasRefresh =
                                            bundle?.refreshToken != null &&
                                            bundle!.refreshToken!.isNotEmpty;
                                        final isExpiredWithoutRefresh =
                                            bundle == null ||
                                            (bundle.isExpired && !hasRefresh);
                                        final badgeColor =
                                            isExpiredWithoutRefresh
                                            ? Colors.amber.shade800
                                            : Colors.green;
                                        final badgeLabel = bundle == null
                                            ? 'Reconectar OAuth'
                                            : (isExpiredWithoutRefresh
                                                  ? 'Sessão Expirada'
                                                  : 'OAuth 2.0 Conectado');
                                        return Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: badgeColor.withValues(
                                              alpha: 0.15,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                            border: Border.all(
                                              color: badgeColor.withValues(
                                                alpha: 0.5,
                                              ),
                                            ),
                                          ),
                                          child: Text(
                                            badgeLabel,
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: badgeColor,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        );
                                      },
                                    )
                                  else
                                    FutureBuilder<bool>(
                                      future:
                                          EmailAccountsManager.hasLocalCredentials(
                                            acc,
                                            db,
                                          ),
                                      builder: (ctx, credSnap) {
                                        if (credSnap.connectionState ==
                                            ConnectionState.waiting) {
                                          return const SizedBox.shrink();
                                        }
                                        final hasLocalCred =
                                            credSnap.data ?? false;
                                        final badgeColor =
                                            (kIsWeb &&
                                                !acc.supportsDirectBrowserSync)
                                            ? Colors.teal
                                            : (hasLocalCred
                                                  ? Colors.green
                                                  : Colors.amber.shade800);
                                        final badgeLabel =
                                            (kIsWeb &&
                                                !acc.supportsDirectBrowserSync)
                                            ? 'Leitura via Cofre E2EE'
                                            : (hasLocalCred
                                                  ? 'Credencial Ativa'
                                                  : 'Senha Local Pendente');
                                        return Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: badgeColor.withValues(
                                              alpha: 0.15,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                            border: Border.all(
                                              color: badgeColor.withValues(
                                                alpha: 0.5,
                                              ),
                                            ),
                                          ),
                                          child: Text(
                                            badgeLabel,
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: badgeColor,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  if (!kIsWeb && !acc.isOAuth)
                                    IconButton(
                                      tooltip: 'Definir / Atualizar Senha neste Aparelho',
                                      icon: const Icon(
                                        Icons.password_outlined,
                                        color: Colors.amber,
                                        size: 20,
                                      ),
                                      onPressed: () =>
                                          _showSetLocalEmailPasswordDialog(acc),
                                    ),
                                  IconButton(
                                    key: Key('btn_email_signature_${acc.id}'),
                                    tooltip: 'Assinatura do e-mail',
                                    icon: const Icon(
                                      Icons.draw_outlined,
                                      color: AppTheme.primaryBlue,
                                      size: 20,
                                    ),
                                    onPressed: () =>
                                        _showSignatureDialog(db, acc),
                                  ),
                                  if (acc.isOAuth)
                                    IconButton(
                                      tooltip: 'Reconectar conta',
                                      icon: const Icon(
                                        Icons.refresh,
                                        color: AppTheme.primaryBlue,
                                        size: 20,
                                      ),
                                      onPressed: () =>
                                          _reconnectOAuthAccount(db, acc),
                                    ),
                                  IconButton(
                                    tooltip: 'Remover conta',
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      color: Colors.redAccent,
                                      size: 20,
                                    ),
                                    onPressed: () async {
                                      await EmailAccountsManager.deleteAccount(
                                        db,
                                        acc.id,
                                      );
                                      if (mounted) _updateState(() {});
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      }),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.red.shade700,
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.mail, size: 18),
                          label: const Text('Conectar Gmail (OAuth 2.0)'),
                          onPressed: () => _connectGmailOAuth(db),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.blue.shade700,
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.email, size: 18),
                          label: const Text(
                            'Conectar Hotmail / Outlook (OAuth 2.0)',
                          ),
                          onPressed: () => _connectMicrosoftOAuth(db),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Conta Manual (IMAP/Exchange)'),
                          onPressed: () => _showAddEmailAccountDialog(db),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showAddEmailAccountDialog(AppDatabase db) async {
    var selectedProvider = EmailProviderType.google;
    final nameCtrl = TextEditingController(text: 'Google Pessoal');
    final emailCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final userCtrl = TextEditingController();
    final hostCtrl = TextEditingController();

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Adicionar Conta de E-mail'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<EmailProviderType>(
                  initialValue: selectedProvider,
                  decoration: const InputDecoration(
                    labelText: 'Provedor de E-mail',
                  ),
                  items: EmailProviderType.values.map((p) {
                    return DropdownMenuItem(value: p, child: Text(p.label));
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setDlgState(() {
                        selectedProvider = val;
                        nameCtrl.text = val.label;
                        hostCtrl.text = val.defaultHost;
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nome da Conta (ex: Gmail Pessoal)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Endereço de E-mail *',
                  ),
                  onChanged: (val) {
                    if (userCtrl.text.isEmpty) {
                      userCtrl.text = val;
                    }
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: userCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nome de Usuário / Login',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: passCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Senha ou Senha de Aplicativo *',
                  ),
                ),
                if (selectedProvider == EmailProviderType.custom ||
                    selectedProvider == EmailProviderType.exchange) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: hostCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Servidor / Host',
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () async {
                final email = emailCtrl.text.trim();
                final pass = passCtrl.text;
                if (email.isEmpty || !email.contains('@')) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Informe um e-mail válido.')),
                  );
                  return;
                }
                final acc = EmailAccount.createPreset(
                  providerType: selectedProvider,
                  name: nameCtrl.text.trim(),
                  email: email,
                  username: userCtrl.text.trim().isNotEmpty
                      ? userCtrl.text.trim()
                      : email,
                  customHost: hostCtrl.text.trim().isNotEmpty
                      ? hostCtrl.text.trim()
                      : null,
                );
                await EmailAccountsManager.saveAccount(db, acc, password: pass);
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) _updateState(() {});
              },
              child: const Text('Salvar Conta'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showSetLocalEmailPasswordDialog(EmailAccount acc) async {
    final passCtrl = TextEditingController();
    bool obscure = true;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Definir Senha Neste Aparelho'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'A conta "${acc.name}" (${acc.email}) foi sincronizada via E2EE sem senha na nuvem. '
                'Informe a senha ou senha de aplicativo apenas para o cofre deste dispositivo:',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: passCtrl,
                obscureText: obscure,
                decoration: InputDecoration(
                  labelText: 'Senha / App Password *',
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
            ElevatedButton(
              onPressed: () async {
                final pass = passCtrl.text.trim();
                if (pass.isEmpty) return;
                await EmailAccountsManager.setLocalAccountPassword(
                  acc.id,
                  pass,
                );
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  _updateState(() {});
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Senha salva no cofre seguro deste aparelho para ${acc.email}.',
                      ),
                      backgroundColor: Colors.green,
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
    passCtrl.dispose();
  }

  Future<void> _connectGmailOAuth(AppDatabase db) async {
    try {
      final service = GmailOAuthService();
      final res = await service.authenticateUser();
      if (res == null) return;

      final existingAccounts = await EmailAccountsManager.loadAccounts(db);
      final normalizedEmail = res.email.trim().toLowerCase();
      final existing = existingAccounts
          .where(
            (a) =>
                (a.email.trim().toLowerCase() == normalizedEmail ||
                    a.username.trim().toLowerCase() == normalizedEmail) &&
                a.incomingProtocol == 'gmail_api',
          )
          .firstOrNull;

      final acc = EmailAccount(
        id: existing?.id ?? const Uuid().v4(),
        name: res.displayName?.isNotEmpty == true
            ? 'Gmail (${res.displayName})'
            : (res.email.isNotEmpty ? res.email : 'Google Gmail'),
        email: res.email,
        providerType: EmailProviderType.google,
        incomingHost: 'gmail.googleapis.com',
        incomingPort: 443,
        incomingProtocol: 'gmail_api',
        outgoingHost: 'gmail.googleapis.com',
        outgoingPort: 443,
        outgoingSecurity: 'ssl',
        outgoingProtocol: 'gmail_api',
        username: res.email,
        createdAt: existing?.createdAt ?? DateTime.now(),
      );

      await EmailAccountsManager.saveAccount(db, acc);
      await const OAuthTokenStore().saveTokenBundle(acc.id, res.tokenBundle);

      unawaited(() async {
        try {
          await EmailSyncCoordinator(db).syncAll();
        } catch (_) {}
      }());

      if (mounted) {
        _updateState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Conta Gmail (${res.email}) conectada com sucesso!'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao conectar Gmail: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _connectMicrosoftOAuth(
    AppDatabase db, {
    String? accountEmailHint,
  }) async {
    try {
      final service = MicrosoftOAuthService();
      final res = await connectMicrosoftAccountWithFlow(
        context,
        service: service,
        accountEmailHint: accountEmailHint,
      );
      if (res == null) return;

      final existingAccounts = await EmailAccountsManager.loadAccounts(db);
      final effectiveEmail = res.email.trim().isNotEmpty
          ? res.email.trim()
          : (accountEmailHint?.trim() ?? '');
      final normalizedEmail = effectiveEmail.toLowerCase();
      final existing = existingAccounts
          .where(
            (a) =>
                (a.email.trim().toLowerCase() == normalizedEmail ||
                    a.username.trim().toLowerCase() == normalizedEmail) &&
                a.incomingProtocol == 'microsoft_graph',
          )
          .firstOrNull;

      final acc = EmailAccount(
        id: existing?.id ?? const Uuid().v4(),
        name: res.displayName?.isNotEmpty == true
            ? 'Outlook (${res.displayName})'
            : (effectiveEmail.isNotEmpty
                  ? effectiveEmail
                  : (existing?.name ?? 'Outlook / Hotmail')),
        email: effectiveEmail,
        providerType: EmailProviderType.hotmail,
        incomingHost: 'graph.microsoft.com',
        incomingPort: 443,
        incomingProtocol: 'microsoft_graph',
        outgoingHost: 'graph.microsoft.com',
        outgoingPort: 443,
        outgoingSecurity: 'ssl',
        outgoingProtocol: 'microsoft_graph',
        username: effectiveEmail,
        createdAt: existing?.createdAt ?? DateTime.now(),
      );

      await EmailAccountsManager.saveAccount(db, acc);
      await const OAuthTokenStore().saveTokenBundle(acc.id, res.tokenBundle);

      unawaited(() async {
        try {
          final syncRes = await EmailSyncCoordinator(db).syncAll();
          if (syncRes.hasErrors && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Conta conectada, mas sincronização retornou aviso: ${syncRes.failedDetails.first}',
                ),
                backgroundColor: Colors.amber.shade800,
              ),
            );
          }
        } catch (e, st) {
          AppLogger.warning(
            'Falha na sincronização inicial pós-conexão Microsoft',
            e,
            st,
          );
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Conta conectada, mas houve erro ao sincronizar: $e',
                ),
                backgroundColor: Colors.amber.shade800,
              ),
            );
          }
        }
      }());

      if (mounted) {
        _updateState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Conta Microsoft ($effectiveEmail) conectada com sucesso!',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao conectar Microsoft: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _reconnectOAuthAccount(AppDatabase db, EmailAccount acc) async {
    if (acc.isGmailApi) {
      await _connectGmailOAuth(db);
    } else if (acc.isMicrosoftGraph) {
      await _connectMicrosoftOAuth(db, accountEmailHint: acc.email);
    }
  }
}
