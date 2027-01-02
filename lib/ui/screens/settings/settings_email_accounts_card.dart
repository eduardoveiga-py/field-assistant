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
                    if (accounts.any((a) => a.isGmailApi)) ...[
                      _PrimaryGoogleAccountBanner(
                        db: db,
                        accounts: accounts,
                        onReconnectPrimary: (acc) => _connectGmailOAuth(
                          db,
                          requestUnifiedServices: true,
                          expectedEmail: acc.email,
                        ),
                        onPrimaryChanged: () {
                          if (mounted) _updateState(() {});
                        },
                      ),
                      const SizedBox(height: 10),
                    ],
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
                                  if (acc.isGmailApi)
                                    _GooglePrimaryAccountBadgeAndAction(
                                      db: db,
                                      account: acc,
                                      onPrimaryChanged: () {
                                        if (mounted) _updateState(() {});
                                      },
                                    ),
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
                                        final missingGmailScopes =
                                            acc.isGmailApi &&
                                            bundle != null &&
                                            !GoogleMasterAccountService.bundleCoversScopes(
                                              bundle,
                                              GmailOAuthService.defaultScopes,
                                            );
                                        final isExpiredWithoutRefresh =
                                            bundle == null ||
                                            (bundle.isExpired && !hasRefresh);
                                        final badgeColor =
                                            (isExpiredWithoutRefresh ||
                                                missingGmailScopes)
                                            ? Colors.amber.shade800
                                            : Colors.green;
                                        final badgeLabel = bundle == null
                                            ? 'Reconectar OAuth'
                                            : (missingGmailScopes
                                                  ? 'Permissão Gmail pendente'
                                                  : (isExpiredWithoutRefresh
                                                        ? 'Sessão Expirada'
                                                        : 'OAuth 2.0 Conectado'));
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
                SearchableDropdownFormField<EmailProviderType>(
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

  Future<void> _connectGmailOAuth(
    AppDatabase db, {
    bool? requestUnifiedServices,
    String? expectedEmail,
    String? clearCachedAccessToken,
  }) async {
    try {
      final currentPrimary =
          await GoogleMasterAccountService.resolvePrimaryGoogleAccount(
            db,
            persistAutoSelection: false,
          );
      final normalizedExpected = expectedEmail?.trim().toLowerCase();
      final shouldUnify =
          requestUnifiedServices ??
          (currentPrimary == null ||
              (normalizedExpected != null &&
                  currentPrimary.email.trim().toLowerCase() ==
                      normalizedExpected));
      final service = GmailOAuthService();
      final res = await service.authenticateUser(
        scopes: shouldUnify
            ? GoogleMasterAccountService.unifiedPrimaryScopes
            : null,
        clearCachedAccessToken: clearCachedAccessToken,
      );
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
      final primary =
          await GoogleMasterAccountService.resolvePrimaryGoogleAccount(db);
      if (primary != null && primary.id == acc.id) {
        await GoogleMasterAccountService.mirrorPrimaryBundleToCalendarIfPermitted(
          account: acc,
          bundle: res.tokenBundle,
        );
      }

      unawaited(() async {
        try {
          final syncRes = await EmailSyncCoordinator(db).syncAll();
          if (syncRes.hasErrors && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Conta Gmail conectada, mas sincronização retornou aviso: ${syncRes.failedDetails.first}',
                ),
                backgroundColor: Colors.amber.shade800,
              ),
            );
          }
        } catch (e, st) {
          AppLogger.warning(
            'Falha ao sincronizar Gmail após conexão OAuth',
            e,
            st,
          );
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Conta conectada, mas falha ao sincronizar e-mails: $e',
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
      final previous = await const OAuthTokenStore().readTokenBundle(acc.id);
      await _connectGmailOAuth(
        db,
        expectedEmail: acc.email,
        clearCachedAccessToken: previous?.accessToken,
      );
    } else if (acc.isMicrosoftGraph) {
      await _connectMicrosoftOAuth(db, accountEmailHint: acc.email);
    }
  }
}

class _PrimaryGoogleAccountBanner extends StatefulWidget {
  final AppDatabase db;
  final List<EmailAccount> accounts;
  final Future<void> Function(EmailAccount primaryAccount) onReconnectPrimary;
  final VoidCallback onPrimaryChanged;

  const _PrimaryGoogleAccountBanner({
    required this.db,
    required this.accounts,
    required this.onReconnectPrimary,
    required this.onPrimaryChanged,
  });

  @override
  State<_PrimaryGoogleAccountBanner> createState() =>
      _PrimaryGoogleAccountBannerState();
}

class _PrimaryGoogleAccountBannerState
    extends State<_PrimaryGoogleAccountBanner> {
  bool _checkingDrive = false;
  String? _driveStatusText;
  bool _driveStatusError = false;

  Future<void> _testDriveConnection() async {
    if (_checkingDrive) return;
    setState(() {
      _checkingDrive = true;
      _driveStatusText = null;
      _driveStatusError = false;
    });
    try {
      final drive = GoogleDriveAppDataService.forPrimaryAccount(widget.db);
      final status = await drive.checkConnection(interactive: true);
      if (!mounted) return;
      setState(() {
        _checkingDrive = false;
        _driveStatusError = !status.connected;
        _driveStatusText = status.connected
            ? 'Drive appData ativo (${status.email ?? 'conta padrão'})'
                  '${status.storageUsedBytes != null ? ' • ${(status.storageUsedBytes! / (1024 * 1024)).toStringAsFixed(1)} MB em uso' : ''}'
            : (status.errorMessage ??
                  'Drive ainda não autorizado nesta conta.');
      });
    } catch (e, st) {
      AppLogger.warning('Falha ao verificar Google Drive appData', e, st);
      if (!mounted) return;
      setState(() {
        _checkingDrive = false;
        _driveStatusError = true;
        _driveStatusText = 'Erro ao testar Drive: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<EmailAccount?>(
      future: GoogleMasterAccountService.resolvePrimaryGoogleAccount(widget.db),
      builder: (context, primarySnap) {
        final primary = primarySnap.data;
        if (primary == null) {
          return const SizedBox.shrink();
        }
        return FutureBuilder<OAuthTokenBundle?>(
          future: const OAuthTokenStore().readTokenBundle(primary.id),
          builder: (context, tokenSnap) {
            final bundle = tokenSnap.data;
            final hasGmail = GoogleMasterAccountService.bundleCoversScopes(
              bundle,
              GoogleMasterAccountService.gmailOnlyScopes,
            );
            final hasDrive = GoogleMasterAccountService.bundleCoversScopes(
              bundle,
              const [GoogleMasterAccountService.driveAppDataScope],
            );
            final hasCalendar =
                bundle != null &&
                bundle.accessToken.isNotEmpty &&
                bundle.scopes.any(
                  (s) =>
                      s == 'https://www.googleapis.com/auth/calendar' ||
                      s == 'https://www.googleapis.com/auth/calendar.events' ||
                      s == 'https://www.googleapis.com/auth/calendar.readonly',
                );

            return Container(
              key: const ValueKey('primary_google_account_banner'),
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.blue.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.blue.withValues(alpha: 0.28)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.verified_user_rounded,
                        size: 18,
                        color: AppTheme.primaryBlue,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Conta Google Padrão: ${primary.email}',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'A conta padrão unifica Gmail, Google Drive (pasta privada cifrada do app) e Google Agenda sem apagar dados locais ao trocar.',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _ServiceScopeChip(label: 'Gmail', active: hasGmail),
                      _ServiceScopeChip(
                        label: 'Drive appData',
                        active: hasDrive,
                      ),
                      _ServiceScopeChip(
                        label: 'Google Agenda',
                        active: hasCalendar,
                      ),
                    ],
                  ),
                  if (_driveStatusText != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _driveStatusText!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: _driveStatusError
                            ? Colors.red.shade700
                            : Colors.green.shade700,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      OutlinedButton.icon(
                        key: const ValueKey('test_primary_drive_btn'),
                        onPressed: _checkingDrive ? null : _testDriveConnection,
                        icon: _checkingDrive
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.cloud_done_outlined, size: 16),
                        label: Text(
                          _checkingDrive ? 'Verificando...' : 'Testar Drive',
                        ),
                      ),
                      if (!hasDrive || !hasCalendar)
                        FilledButton.tonalIcon(
                          key: const ValueKey('upgrade_primary_google_btn'),
                          onPressed: () async {
                            await widget.onReconnectPrimary(primary);
                            widget.onPrimaryChanged();
                          },
                          icon: const Icon(Icons.sync_lock_rounded, size: 16),
                          label: const Text('Autorizar Drive + Agenda'),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _ServiceScopeChip extends StatelessWidget {
  final String label;
  final bool active;

  const _ServiceScopeChip({required this.label, required this.active});

  @override
  Widget build(BuildContext context) {
    final color = active ? Colors.green.shade700 : Colors.orange.shade800;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            active ? Icons.check_circle_outline : Icons.pending_outlined,
            size: 13,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _GooglePrimaryAccountBadgeAndAction extends StatelessWidget {
  final AppDatabase db;
  final EmailAccount account;
  final VoidCallback onPrimaryChanged;

  const _GooglePrimaryAccountBadgeAndAction({
    required this.db,
    required this.account,
    required this.onPrimaryChanged,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<String?>(
      stream: GoogleMasterAccountService.watchPrimaryAccountId(db),
      builder: (context, streamSnap) {
        return FutureBuilder<EmailAccount?>(
          future: GoogleMasterAccountService.resolvePrimaryGoogleAccount(
            db,
            persistAutoSelection: false,
          ),
          builder: (context, resolvedSnap) {
            final primaryId = streamSnap.data ?? resolvedSnap.data?.id;
            final isPrimary = primaryId == account.id;
            if (isPrimary) {
              return Chip(
                key: ValueKey('primary_google_badge_${account.id}'),
                avatar: const Icon(
                  Icons.star_rounded,
                  size: 16,
                  color: AppTheme.primaryBlue,
                ),
                label: const Text(
                  'Padrão (Drive + Agenda)',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                ),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              );
            }
            return OutlinedButton.icon(
              key: ValueKey('set_primary_google_${account.id}'),
              onPressed: () async {
                try {
                  final updated =
                      await GoogleMasterAccountService.setPrimaryGoogleAccount(
                        db,
                        account.id,
                      );
                  onPrimaryChanged();
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        '${updated.email} agora é a Conta Google Padrão (Gmail + Drive + Agenda). Seus dados locais foram mantidos.',
                      ),
                    ),
                  );
                } catch (e, st) {
                  AppLogger.error('Erro ao definir Conta Google Padrão', e, st);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Não foi possível alterar conta padrão: $e',
                      ),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              },
              icon: const Icon(Icons.star_outline_rounded, size: 15),
              label: const Text(
                'Definir como Padrão',
                style: TextStyle(fontSize: 11),
              ),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
              ),
            );
          },
        );
      },
    );
  }
}
