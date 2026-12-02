part of '../settings_screen.dart';

extension _SettingsSupabaseCard on _SettingsScreenState {
  Widget _buildSupabaseCard(BuildContext context) {
    final isSupabaseReady = SupabaseSyncService.isInitialized;
    User? currentUser;
    if (isSupabaseReady) {
      try {
        currentUser = Supabase.instance.client.auth.currentUser;
      } catch (e, st) {
        AppLogger.warning('Falha ao obter sessão Supabase atual', e, st);
        currentUser = null;
      }
    }
    final isConnected = currentUser != null;
    final userEmail = currentUser?.email ?? 'Nenhum usuário autenticado';

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: const [
                Icon(Icons.cloud_sync, color: Colors.blue),
                SizedBox(width: 8),
                Text(
                  'Conta e Sincronização (Supabase)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const Divider(),
            if (!isSupabaseReady) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.amber.shade700),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.cloud_off,
                      color: Colors.amber.shade800,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Sincronização na nuvem indisponível: Supabase não configurado ou falhou ao inicializar. Operando apenas localmente.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  isConnected
                      ? Icons.check_circle
                      : (isSupabaseReady
                            ? Icons.error_outline
                            : Icons.cloud_off),
                  color: isConnected
                      ? Colors.green
                      : (isSupabaseReady ? Colors.orange : Colors.red),
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  isConnected
                      ? 'Status: Conectado'
                      : (isSupabaseReady
                            ? 'Status: Não conectado'
                            : 'Status: Indisponível (offline)'),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: isConnected
                        ? Colors.green
                        : (isSupabaseReady ? Colors.orange : Colors.red),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text('E-mail: $userEmail', style: const TextStyle(fontSize: 14)),
            const SizedBox(height: 10),
            () {
              final effectiveUserId = currentUser?.id ?? 'local_user';
              return FutureBuilder<
                ({bool installed, WebKeyUnlockMode webMode})
              >(
                future: _getE2eeFuture(effectiveUserId),
                builder: (ctx, snapshot) {
                  final e2eeState = snapshot.data;
                  final isE2eeConfigured = e2eeState?.installed ?? false;
                  final webMode = e2eeState?.webMode ?? WebKeyUnlockMode.none;
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const SizedBox(height: 2);
                  }
                  if (isE2eeConfigured) {
                    return Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.green.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.green.shade400),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.lock,
                                color: Colors.green.shade700,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  'Criptografia de Ponta a Ponta Ativa (E2EE)',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: Colors.green,
                                  ),
                                ),
                              ),
                              Chip(
                                label: const Text(
                                  'Protegido',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: Colors.white,
                                  ),
                                ),
                                backgroundColor: Colors.green.shade700,
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            (kIsWeb ||
                                    webMode == WebKeyUnlockMode.unlockedFromPin)
                                ? (webMode == WebKeyUnlockMode.unlockedFromPin
                                      ? 'Chave E2EE ativa na sessão e protegida por PIN legado no IndexedDB.'
                                      : 'Chave E2EE persistida no navegador via WebCrypto não-extraível no IndexedDB (sem gravar suas 24 palavras).')
                                : 'Seus registros e mídias são cifrados no aparelho com chave BIP-39 e AES-256-GCM antes de trafegar na nuvem.',
                            style: const TextStyle(fontSize: 11),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              ElevatedButton.icon(
                                onPressed: () async {
                                  final updated = await E2eeSetupDialog.show(
                                    context,
                                    userId: effectiveUserId,
                                  );
                                  if (updated == true && mounted) {
                                    _e2eeFuture = null;
                                    _updateState(() {});
                                  }
                                },
                                icon: const Icon(Icons.sync_lock, size: 16),
                                label: const Text(
                                  'Configurar / Restaurar Chave (24 Palavras)',
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  final isInstalled = await ref
                                      .read(e2eeServiceProvider)
                                      .isKeyInstalled(effectiveUserId);
                                  final hasVault = currentUser != null
                                      ? await ref
                                            .read(e2eeServiceProvider)
                                            .hasRemoteVault(currentUser.id)
                                      : false;
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          hasVault
                                              ? 'Cofre remoto E2EE ativo e sincronizado com este dispositivo.'
                                              : (isInstalled
                                                    ? 'Chave E2EE instalada localmente neste dispositivo.'
                                                    : 'Chave E2EE não encontrada.'),
                                        ),
                                        backgroundColor: isInstalled
                                            ? Colors.green
                                            : Colors.orange,
                                      ),
                                    );
                                  }
                                },
                                icon: const Icon(Icons.verified_user, size: 16),
                                label: const Text('Verificar Status do Cofre'),
                              ),
                              if (webMode == WebKeyUnlockMode.unlockedFromPin)
                                FilledButton.icon(
                                  onPressed: () async {
                                    final converted = await ref
                                        .read(e2eeServiceProvider)
                                        .disableWebPinProtection(
                                          effectiveUserId,
                                        );
                                    if (context.mounted) {
                                      _e2eeFuture = null;
                                      _updateState(() {});
                                      if (converted) {
                                        ref
                                            .read(supabaseSyncServiceProvider)
                                            .sync();
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                              const SnackBar(
                                                content: Text(
                                                  'PIN removido neste navegador! Basta o acesso ao Supabase para sincronizar automaticamente.',
                                                ),
                                                backgroundColor: Colors.green,
                                              ),
                                            );
                                      }
                                    }
                                  },
                                  icon: const Icon(
                                    Icons.lock_open_rounded,
                                    size: 16,
                                  ),
                                  label: const Text(
                                    'Manter Desbloqueado na PWA (Remover PIN)',
                                  ),
                                ),
                              if (kIsWeb)
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.red.shade700,
                                  ),
                                  onPressed: () async {
                                    final confirm = await showDialog<bool>(
                                      context: context,
                                      builder: (dCtx) => AlertDialog(
                                        title: const Text(
                                          'Esquecer chave deste navegador?',
                                        ),
                                        content: const Text(
                                          'Isso remove a chave E2EE salva no IndexedDB deste navegador. Seus dados na nuvem não são apagados e você poderá restaurar usando sua frase de 24 palavras.',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(dCtx, false),
                                            child: const Text('Cancelar'),
                                          ),
                                          FilledButton(
                                            onPressed: () =>
                                                Navigator.pop(dCtx, true),
                                            child: const Text('Remover'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (confirm == true) {
                                      await ref
                                          .read(e2eeServiceProvider)
                                          .clearKey(effectiveUserId);
                                      if (mounted) {
                                        _e2eeFuture = null;
                                        _updateState(() {});
                                      }
                                    }
                                  },
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 16,
                                  ),
                                  label: const Text(
                                    'Esquecer Chave deste Navegador',
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    );
                  } else if (webMode == WebKeyUnlockMode.pinLocked) {
                    return Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.blue.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.blue.shade400),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.lock_clock_outlined,
                                color: Colors.blue.shade700,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  'Cofre E2EE Bloqueado por PIN neste Navegador',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Digite seu PIN legado uma última vez para liberar e ativar o acesso automático sem PIN usando apenas seu login Supabase.',
                            style: TextStyle(fontSize: 11),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                onPressed: () async {
                                  final unlocked =
                                      await WebPinUnlockDialog.show(
                                        context,
                                        userId: effectiveUserId,
                                      );
                                  if (unlocked == true && mounted) {
                                    _e2eeFuture = null;
                                    _updateState(() {});
                                  }
                                },
                                icon: const Icon(Icons.lock_open, size: 16),
                                label: const Text('Desbloquear com PIN'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  final updated = await E2eeSetupDialog.show(
                                    context,
                                    userId: effectiveUserId,
                                  );
                                  if (updated == true && mounted) {
                                    _e2eeFuture = null;
                                    _updateState(() {});
                                  }
                                },
                                icon: const Icon(Icons.key, size: 16),
                                label: const Text('Restaurar com 24 Palavras'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  } else {
                    return Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.amber.shade700),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.shield_outlined,
                                color: Colors.amber.shade900,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  'Chave E2EE de 24 Palavras Necessária',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: Colors.amber,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'A sincronização com a nuvem requer criptografia de ponta a ponta (E2EE) com frase de segurança de 24 palavras. Configure uma nova chave ou restaure sua frase existente a qualquer momento.',
                            style: TextStyle(fontSize: 11),
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton.icon(
                            onPressed: () async {
                              final updated = await E2eeSetupDialog.show(
                                context,
                                userId: effectiveUserId,
                              );
                              if (updated == true && mounted) {
                                _e2eeFuture = null;
                                _updateState(() {});
                              }
                            },
                            icon: const Icon(Icons.security, size: 16),
                            label: const Text(
                              'Configurar / Restaurar Chave de 24 Palavras',
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.amber.shade800,
                              foregroundColor: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                },
              );
            }(),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!isSupabaseReady)
                  ElevatedButton.icon(
                    onPressed: () async {
                      try {
                        await SupabaseSyncService.initialize();
                        if (mounted) _updateState(() {});
                      } catch (e, st) {
                        AppLogger.error('Falha ao inicializar Supabase', e, st);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Erro ao conectar Supabase: $e'),
                            ),
                          );
                        }
                      }
                    },
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Reconectar / Inicializar Padrão'),
                  ),
                ElevatedButton.icon(
                  onPressed: !isSupabaseReady
                      ? null
                      : () async {
                          try {
                            final result = await ref
                                .read(supabaseSyncServiceProvider)
                                .sync();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(result.message)),
                              );
                            }
                          } catch (e, st) {
                            AppLogger.error(
                              'Erro ao sincronizar via configurações',
                              e,
                              st,
                            );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Erro ao sincronizar: $e'),
                                ),
                              );
                            }
                          }
                        },
                  icon: const Icon(Icons.sync, size: 18),
                  label: const Text('Sincronizar Agora'),
                ),
                if (isConnected)
                  OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        await Supabase.instance.client.auth.signOut();
                        _updateState(() {});
                      } catch (e, st) {
                        AppLogger.warning(
                          'Falha ao fazer logout do Supabase',
                          e,
                          st,
                        );
                      }
                    },
                    icon: const Icon(Icons.logout, color: Colors.red, size: 18),
                    label: const Text(
                      'Sair da Conta (Logout)',
                      style: TextStyle(color: Colors.red),
                    ),
                  )
                else
                  ElevatedButton.icon(
                    onPressed: !isSupabaseReady
                        ? null
                        : () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (authContext) => SupabaseAuthScreen(
                                  onAuthenticated: () async {
                                    final db = ref.read(databaseProvider);
                                    String? currentUserId;
                                    try {
                                      if (Supabase.instance.isInitialized) {
                                        currentUserId = Supabase
                                            .instance
                                            .client
                                            .auth
                                            .currentUser
                                            ?.id;
                                      }
                                    } catch (_) {}
                                    if (currentUserId != null &&
                                        currentUserId.isNotEmpty) {
                                      final prep =
                                          await SyncOwnerGuard.prepareWorkspaceForAuthenticatedAccount(
                                            db: db,
                                            authenticatedUserId: currentUserId,
                                          );
                                      if (prep.status ==
                                              AccountWorkspacePreparationStatus
                                                  .requiresConfirmationDueToUnsyncedData &&
                                          authContext.mounted) {
                                        final confirmed = await showDialog<bool>(
                                          context: authContext,
                                          barrierDismissible: false,
                                          builder: (dialogCtx) => AlertDialog(
                                            title: const Text(
                                              'Troca de Conta Detectada',
                                            ),
                                            content: Text(
                                              'Este dispositivo contém ${prep.pendingUnsyncedCount} alteração(ões) local(is) pendente(s) de outra conta. '
                                              'Confirmar limpará os dados locais da conta anterior para manter isolamento total entre contas.',
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () =>
                                                    Navigator.of(dialogCtx)
                                                        .pop(false),
                                                child: const Text('Cancelar'),
                                              ),
                                              FilledButton(
                                                onPressed: () =>
                                                    Navigator.of(dialogCtx)
                                                        .pop(true),
                                                child: const Text(
                                                  'Limpar Local e Entrar',
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (confirmed != true) {
                                          try {
                                            await Supabase.instance.client.auth
                                                .signOut(
                                                  scope: SignOutScope.local,
                                                );
                                          } catch (_) {}
                                          return;
                                        }
                                        await SyncOwnerGuard.prepareWorkspaceForAuthenticatedAccount(
                                          db: db,
                                          authenticatedUserId: currentUserId,
                                          discardUnsyncedIfSwitching: true,
                                        );
                                      }
                                    }
                                    if (!mounted || !authContext.mounted) {
                                      return;
                                    }
                                    Navigator.of(authContext).pop();
                                    _updateState(() {});
                                  },
                                ),
                              ),
                            );
                          },
                    icon: const Icon(Icons.login, size: 18),
                    label: const Text('Fazer Login'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => _showRuntimeSupabaseConfigDialog(context),
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: Text(
                    isSupabaseReady
                        ? 'Configurar Servidor'
                        : 'Configurar Supabase (URL/Chave)',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _SupabaseKeepalivePanel(
              db: ref.read(databaseProvider),
              isSupabaseConfigured: isSupabaseReady,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showRuntimeSupabaseConfigDialog(BuildContext context) async {
    final existingUrl = await SupabaseSyncService.getRuntimeUrl() ?? '';
    final hasRuntime = await SupabaseSyncService.hasRuntimeConfig();
    if (!context.mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => ManagedTextControllers(
        initialTexts: [existingUrl, ''],
        builder: (ctx, ctrls) {
          final urlCtrl = ctrls[0];
          final keyCtrl = ctrls[1];
          bool isSaving = false;
          String? errorText;

          return StatefulBuilder(
            builder: (ctx, setDlgState) => AlertDialog(
              title: const Text('Configuração Runtime do Supabase'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      SupabaseConfig.isConfigured
                          ? 'Compilado com --dart-define. Definir URL/Chave aqui sobrescreve o servidor em runtime.'
                          : 'Informe a URL e a Chave Anon/Publishable para configurar o login sem recompilar o app. A sincronização em nuvem permanece pausada.',
                      style: const TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: urlCtrl,
                      enabled: !isSaving,
                      decoration: const InputDecoration(
                        labelText: 'Supabase URL *',
                        hintText: 'https://seu-projeto.supabase.co',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: TextInputType.url,
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: keyCtrl,
                      enabled: !isSaving,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: 'Supabase Anon / Publishable Key *',
                        hintText: hasRuntime
                            ? 'Informe para atualizar ou cole a chave...'
                            : 'sb_publishable_... ou eyJ...',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    if (errorText != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        errorText!,
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                if (hasRuntime)
                  TextButton(
                    onPressed: isSaving
                        ? null
                        : () async {
                            setDlgState(() => isSaving = true);
                            await SupabaseSyncService.clearRuntimeConfig();
                            await SupabaseSyncService.initialize();
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              _updateState(() {});
                              ScaffoldMessenger.of(this.context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Configuração runtime do Supabase removida.',
                                  ),
                                ),
                              );
                            }
                          },
                    child: const Text(
                      'Remover',
                      style: TextStyle(color: Colors.red),
                    ),
                  ),
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancelar'),
                ),
                ElevatedButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final validationError =
                              SupabaseSyncService.validateSupabaseCredentials(
                                urlCtrl.text,
                                keyCtrl.text,
                              );
                          if (validationError != null) {
                            setDlgState(() => errorText = validationError);
                            return;
                          }
                          setDlgState(() {
                            isSaving = true;
                            errorText = null;
                          });
                          try {
                            await SupabaseSyncService.configureAndInitialize(
                              url: urlCtrl.text,
                              anonKey: keyCtrl.text,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              _updateState(() {});
                              ScaffoldMessenger.of(this.context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Supabase inicializado com sucesso em runtime!',
                                  ),
                                  backgroundColor: AppTheme.successGreen,
                                ),
                              );
                            }
                          } catch (e, st) {
                            AppLogger.warning(
                              'Falha ao inicializar Supabase em runtime',
                              e,
                              st,
                            );
                            if (ctx.mounted) {
                              setDlgState(() {
                                isSaving = false;
                                errorText = 'Falha ao inicializar Supabase: $e';
                              });
                            }
                          }
                        },
                  child: Text(isSaving ? 'Conectando...' : 'Salvar e Conectar'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SupabaseKeepalivePanel extends StatefulWidget {
  final AppDatabase db;
  final bool isSupabaseConfigured;

  const _SupabaseKeepalivePanel({
    required this.db,
    required this.isSupabaseConfigured,
  });

  @override
  State<_SupabaseKeepalivePanel> createState() =>
      _SupabaseKeepalivePanelState();
}

class _SupabaseKeepalivePanelState extends State<_SupabaseKeepalivePanel> {
  final SupabaseKeepaliveService _keepaliveService = SupabaseKeepaliveService();
  late Future<SupabaseKeepaliveStatus> _statusFuture;
  bool _isPinging = false;
  String? _lastFeedback;
  bool _lastFeedbackError = false;

  @override
  void initState() {
    super.initState();
    _statusFuture = _keepaliveService.getStatus(widget.db);
  }

  @override
  void didUpdateWidget(covariant _SupabaseKeepalivePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.db != widget.db ||
        oldWidget.isSupabaseConfigured != widget.isSupabaseConfigured) {
      _reload();
    }
  }

  void _reload() {
    setState(() {
      _statusFuture = _keepaliveService.getStatus(widget.db);
    });
  }

  Future<void> _toggleEnabled(bool enabled) async {
    try {
      await SupabaseKeepaliveService.setEnabled(widget.db, enabled);
      if (!mounted) return;
      _lastFeedback = enabled
          ? 'Proteção anti-pausa ativada neste aparelho.'
          : 'Keep-alive automático pausado neste aparelho.';
      _lastFeedbackError = false;
      _reload();
    } catch (e, st) {
      AppLogger.error('Erro ao alterar keep-alive do Supabase', e, st);
      if (!mounted) return;
      setState(() {
        _lastFeedback = 'Erro ao salvar preferência: $e';
        _lastFeedbackError = true;
      });
    }
  }

  Future<void> _pingNow() async {
    if (_isPinging) return;
    setState(() {
      _isPinging = true;
      _lastFeedback = null;
      _lastFeedbackError = false;
    });
    try {
      final result = await _keepaliveService.pingNow(widget.db);
      if (!mounted) return;
      setState(() {
        _isPinging = false;
        _lastFeedback = result.message;
        _lastFeedbackError = !result.success;
        _statusFuture = _keepaliveService.getStatus(widget.db);
      });
    } catch (e, st) {
      AppLogger.error('Erro inesperado no ping manual do Supabase', e, st);
      if (!mounted) return;
      setState(() {
        _isPinging = false;
        _lastFeedback = 'Falha inesperada ao testar keep-alive: $e';
        _lastFeedbackError = true;
      });
    }
  }

  Future<void> _openDashboard(Uri uri) async {
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && mounted) {
        setState(() {
          _lastFeedback = 'Não foi possível abrir ${uri.toString()}';
          _lastFeedbackError = true;
        });
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao abrir painel Supabase', e, st);
      if (!mounted) return;
      setState(() {
        _lastFeedback = 'Falha ao abrir painel: $e';
        _lastFeedbackError = true;
      });
    }
  }

  (Color, String, IconData) _riskPresentation(SupabaseKeepaliveStatus status) {
    switch (status.riskLevel) {
      case SupabasePauseRisk.healthy:
        return (
          Colors.green.shade700,
          'Ativo (sem risco de pausa)',
          Icons.favorite_rounded,
        );
      case SupabasePauseRisk.warning:
        return (
          Colors.orange.shade800,
          'Atenção (${status.daysSinceLastActivity ?? '?'}d sem atividade)',
          Icons.schedule_rounded,
        );
      case SupabasePauseRisk.critical:
        return (
          Colors.red.shade700,
          'Risco de pausa (${status.daysSinceLastActivity ?? '7'}d+)',
          Icons.warning_amber_rounded,
        );
      case SupabasePauseRisk.unknown:
        return (
          Colors.blueGrey.shade600,
          widget.isSupabaseConfigured
              ? 'Ainda sem ping registrado'
              : 'Servidor não configurado',
          Icons.help_outline_rounded,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<SupabaseKeepaliveStatus>(
      future: _statusFuture,
      builder: (context, snapshot) {
        final status = snapshot.data;
        final isEnabled = status?.enabled ?? true;
        final (riskColor, riskLabel, riskIcon) = status == null
            ? (
                Colors.blueGrey.shade600,
                'Carregando atividade...',
                Icons.hourglass_empty_rounded,
              )
            : _riskPresentation(status);

        return Container(
          key: const ValueKey('supabase_keepalive_panel'),
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.35,
            ),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(riskIcon, size: 18, color: riskColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Proteção Anti-Pausa (Free Tier)',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: riskColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      riskLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: riskColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'O plano gratuito do Supabase pausa projetos após 7 dias seguidos sem atividade. '
                'Mantemos um workflow agendado a cada 48h e pings leves opcionais ao abrir o app.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 4),
              Material(
                type: MaterialType.transparency,
                child: SwitchListTile.adaptive(
                  key: const ValueKey('supabase_keepalive_switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text(
                    'Manter Supabase ativo ao abrir o app',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    status?.lastConfirmedAt != null
                        ? 'Última atividade: ${AppDateUtils.formatDateTime(status!.lastConfirmedAt!.toLocal())}'
                              '${status.lastMethod != null ? ' (${status.lastMethod})' : ''}'
                        : 'Nenhum registro local de ping ainda.',
                    style: const TextStyle(fontSize: 11),
                  ),
                  value: isEnabled,
                  onChanged: _toggleEnabled,
                ),
              ),
              if (_lastFeedback != null) ...[
                const SizedBox(height: 4),
                Text(
                  _lastFeedback!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: _lastFeedbackError
                        ? Colors.red.shade700
                        : Colors.green.shade700,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('supabase_keepalive_ping_btn'),
                    onPressed: _isPinging ? null : _pingNow,
                    icon: _isPinging
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.bolt_rounded, size: 16),
                    label: Text(
                      _isPinging ? 'Testando...' : 'Testar Keep-Alive Agora',
                    ),
                  ),
                  if (status?.dashboardUri != null)
                    TextButton.icon(
                      key: const ValueKey('supabase_keepalive_panel_btn'),
                      onPressed: () => _openDashboard(status!.dashboardUri),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: const Text('Abrir Painel Supabase'),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
