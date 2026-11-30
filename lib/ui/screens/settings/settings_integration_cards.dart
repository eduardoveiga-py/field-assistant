part of '../settings_screen.dart';

extension _SettingsIntegrationCards on _SettingsScreenState {
  Widget _buildLanguageSelectorCard(BuildContext context) {
    final currentLocale = ref.watch(appLocaleTypeProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.language, color: AppTheme.primaryBlue),
                SizedBox(width: 8),
                Text(
                  'Idioma do Aplicativo (i18n)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Alterne entre os idiomas suportados com suporte offline completo.',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? const Color(0xFFCBD5E1) : AppTheme.textMuted,
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: AppLocaleType.values.map((loc) {
                final isSelected = loc == currentLocale;
                return ChoiceChip(
                  label: Text('${loc.flagEmoji} ${loc.label}'),
                  selected: isSelected,
                  selectedColor: AppTheme.primaryBlue.withValues(alpha: 0.2),
                  onSelected: (val) {
                    if (val) {
                      ref.read(appLocaleTypeProvider.notifier).setLocale(loc);
                    }
                  },
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUpdateCheckerCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.system_update_rounded, color: Color(0xFF2563EB)),
                SizedBox(width: 8),
                Text(
                  'Atualizações do Aplicativo',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Versão Atual: ${AppVersion.fullDisplayVersion} (${AppVersion.releaseDate})',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            const SizedBox(height: 4),
            Text(
              'Verifique novas versões no GitHub Releases ou catálogo LiveContainer.',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? const Color(0xFFCBD5E1) : AppTheme.textMuted,
              ),
            ),
            const SizedBox(height: 12),
            if (_checkedUpdateInfo != null) ...[
              Builder(
                builder: (context) {
                  final status = _checkedUpdateInfo!.status;
                  final Color cardColor;
                  final IconData cardIcon;
                  final String cardTitle;

                  switch (status) {
                    case UpdateCheckStatus.updateAvailable:
                      cardColor = const Color(0xFF2563EB);
                      cardIcon = Icons.download_for_offline_rounded;
                      cardTitle =
                          'Nova Versão Disponível: v${_checkedUpdateInfo!.latestVersion}';
                      break;
                    case UpdateCheckStatus.upToDate:
                      cardColor = const Color(0xFF16A34A);
                      cardIcon = Icons.check_circle_rounded;
                      cardTitle = 'Você já está usando a versão mais recente!';
                      break;
                    case UpdateCheckStatus.sourceUnavailable:
                      cardColor = const Color(0xFFD97706);
                      cardIcon = Icons.cloud_off_rounded;
                      cardTitle = 'Fonte de atualização indisponível';
                      break;
                    case UpdateCheckStatus.checkFailed:
                      cardColor = const Color(0xFFDC2626);
                      cardIcon = Icons.error_outline_rounded;
                      cardTitle = 'Não foi possível verificar';
                      break;
                  }

                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: cardColor.withValues(alpha: isDark ? 0.3 : 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: cardColor.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(cardIcon, color: cardColor, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                cardTitle,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (_checkedUpdateInfo!.hasUpdate) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Lançamento: ${_checkedUpdateInfo!.releaseDate} • ${_checkedUpdateInfo!.formattedSize}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textMuted,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _checkedUpdateInfo!.releaseNotes,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                          const SizedBox(height: 10),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF2563EB),
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(
                              Icons.install_mobile_rounded,
                              size: 18,
                            ),
                            label: const Text('Atualizar Agora'),
                            onPressed: () {
                              ref
                                  .read(updateCheckerServiceProvider)
                                  .launchUpdate(_checkedUpdateInfo!);
                            },
                          ),
                        ] else if (status != UpdateCheckStatus.upToDate) ...[
                          const SizedBox(height: 6),
                          Text(
                            _checkedUpdateInfo!.releaseNotes,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),
            ],
            if (_updateError != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _updateError!,
                  style: const TextStyle(color: Colors.red, fontSize: 12),
                ),
              ),
              const SizedBox(height: 10),
            ],
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: _isCheckingUpdate
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 18),
                label: Text(
                  _isCheckingUpdate
                      ? 'Verificando atualizações...'
                      : 'Verificar Atualizações Agora',
                ),
                onPressed: _isCheckingUpdate
                    ? null
                    : () async {
                        _updateState(() {
                          _isCheckingUpdate = true;
                          _updateError = null;
                        });
                        try {
                          final info = await ref
                              .read(updateCheckStateProvider.notifier)
                              .check(force: true);
                          if (mounted) {
                            _updateState(() {
                              _checkedUpdateInfo = info;
                            });
                          }
                        } catch (e) {
                          if (mounted) {
                            _updateState(() {
                              _updateError = 'Falha ao buscar atualizações: $e';
                            });
                          }
                        } finally {
                          if (mounted) {
                            _updateState(() {
                              _isCheckingUpdate = false;
                            });
                          }
                        }
                      },
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Nota técnica: No iOS/LiveContainer, as políticas de sandbox impedem a auto-substituição do binário em execução; tocar em atualizar abre diretamente a fonte oficial no LiveContainer.',
              style: TextStyle(
                fontSize: 10.5,
                color: isDark ? const Color(0xFF94A3B8) : AppTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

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
                            kIsWeb
                                ? (webMode == WebKeyUnlockMode.unlockedFromPin
                                      ? 'Chave E2EE ativa na sessão e protegida por PIN PBKDF2-SHA256 no IndexedDB.'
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
                              if (kIsWeb &&
                                  webMode == WebKeyUnlockMode.unlockedFromPin)
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    await ref
                                        .read(e2eeServiceProvider)
                                        .lockWebSession(effectiveUserId);
                                    if (mounted) {
                                      _e2eeFuture = null;
                                      _updateState(() {});
                                    }
                                  },
                                  icon: const Icon(
                                    Icons.lock_outline,
                                    size: 16,
                                  ),
                                  label: const Text('Bloquear Sessão (PIN)'),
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
                            'Digite seu PIN de desbloqueio rápido para liberar a sincronização E2EE nesta sessão.',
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

  Future<void> _persistEmailAccountConfig({
    required AppDatabase db,
    required String email,
    required String pass,
    required String imapHost,
    required int imapPort,
    required String smtpHost,
    required int smtpPort,
    required String smtpSecurity,
  }) async {
    final now = Value(DateTime.now());
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'jw_imap_email',
            value: email,
            updatedAt: now,
          ),
        );
    await const FlutterSecureStorage().write(
      key: 'jw_imap_password',
      value: pass,
    );
    await (db.delete(
      db.appKvStore,
    )..where((t) => t.key.equals('jw_imap_password'))).go();
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'jw_imap_host',
            value: imapHost,
            updatedAt: now,
          ),
        );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'jw_imap_port',
            value: imapPort.toString(),
            updatedAt: now,
          ),
        );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'jw_smtp_host',
            value: smtpHost,
            updatedAt: now,
          ),
        );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'jw_smtp_port',
            value: smtpPort.toString(),
            updatedAt: now,
          ),
        );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'jw_smtp_security',
            value: smtpSecurity,
            updatedAt: now,
          ),
        );
    final acc = EmailAccount(
      id: EmailAccountsManager.legacyImapAccountId,
      name: 'JWPUB / IMAP Principal',
      email: email,
      providerType: email.toLowerCase().contains('jwpub')
          ? EmailProviderType.jwpub
          : EmailProviderType.custom,
      incomingHost: imapHost,
      incomingPort: imapPort,
      incomingProtocol: 'imap',
      outgoingHost: smtpHost,
      outgoingPort: smtpPort,
      outgoingSecurity: smtpSecurity,
      outgoingProtocol: 'smtp',
      username: email,
      createdAt: DateTime.now(),
    );
    await EmailAccountsManager.saveAccount(db, acc, password: pass);
  }

  Future<void> _testAndSaveJwEmail({bool includeImap = true}) async {
    final email = _jwEmailCtrl.text.trim();
    final pass = _jwPasswordCtrl.text;
    final imapHost = _jwHostCtrl.text.trim().isNotEmpty
        ? _jwHostCtrl.text.trim()
        : 'mail.jw.org';
    final imapPort = int.tryParse(_jwPortCtrl.text.trim()) ?? 993;
    final smtpHost = _jwSmtpHostCtrl.text.trim().isNotEmpty
        ? _jwSmtpHostCtrl.text.trim()
        : imapHost;
    final defaultSmtpPort = _jwSmtpSecurity == 'ssl' ? 465 : 587;
    final smtpPort =
        int.tryParse(_jwSmtpPortCtrl.text.trim()) ?? defaultSmtpPort;

    if (email.isEmpty || pass.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Preencha o e-mail e a senha antes de testar a conexão.',
          ),
        ),
      );
      return;
    }

    _updateState(() => _isTestingJwEmail = true);
    try {
      if (includeImap) {
        const imapClient = JwImapClient();
        await imapClient.verifyConnection(
          host: imapHost,
          port: imapPort,
          username: email,
          password: pass,
        );
      }

      const smtpClient = JwSmtpClient();
      await smtpClient.verifyConnection(
        host: smtpHost,
        port: smtpPort,
        username: email,
        password: pass,
        securityMode: _jwSmtpSecurity,
      );

      final db = ref.read(repositoryProvider).db;
      await _persistEmailAccountConfig(
        db: db,
        email: email,
        pass: pass,
        imapHost: imapHost,
        imapPort: imapPort,
        smtpHost: smtpHost,
        smtpPort: smtpPort,
        smtpSecurity: _jwSmtpSecurity,
      );

      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'jw_mail_protocol',
              value: 'imap',
              updatedAt: Value(DateTime.now()),
            ),
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              includeImap
                  ? 'Conexões IMAP e SMTP verificadas com sucesso! Configurações salvas com segurança.'
                  : 'Conexão SMTP ($smtpHost:$smtpPort) verificada com sucesso! Configurações salvas.',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Falha na verificação de e-mail: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
            duration: const Duration(seconds: 6),
          ),
        );
      }
    } finally {
      if (mounted) _updateState(() => _isTestingJwEmail = false);
    }
  }

  Future<void> _testExchange() async {
    final host = _exchangeHostCtrl.text.trim();
    final email = _exchangeEmailCtrl.text.trim();
    final password = _exchangePasswordCtrl.text;
    if (host.isEmpty || email.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Informe servidor, usuário e senha Exchange.'),
        ),
      );
      return;
    }
    _updateState(() => _isTestingExchange = true);
    try {
      const storage = FlutterSecureStorage();
      var deviceId = await storage.read(key: 'jw_eas_device_id');
      if (deviceId == null || deviceId.isEmpty) {
        deviceId = const Uuid().v4().replaceAll('-', '');
        await storage.write(key: 'jw_eas_device_id', value: deviceId);
      }
      final session = ExchangeProtocolSession(
        host: host,
        username: email,
        password: password,
        deviceId: deviceId,
      );
      try {
        await session.inboxId();
      } finally {
        session.close();
      }
      await storage.write(key: 'jw_eas_password', value: password);
      final db = ref.read(repositoryProvider).db;
      await db.transaction(() async {
        final now = Value(DateTime.now());
        for (final entry in {
          'jw_eas_host': host.toLowerCase(),
          'jw_eas_email': email,
          'jw_mail_protocol': 'exchange',
        }.entries) {
          await db
              .into(db.appKvStore)
              .insertOnConflictUpdate(
                AppKvStoreCompanion.insert(
                  key: entry.key,
                  value: entry.value,
                  updatedAt: now,
                ),
              );
        }
      });
      final easAcc = EmailAccount.createPreset(
        id: EmailAccountsManager.legacyEasAccountId,
        providerType: EmailProviderType.exchange,
        name: 'Exchange Principal',
        email: email,
        username: email,
        customHost: host.toLowerCase(),
      );
      await EmailAccountsManager.saveAccount(db, easAcc, password: password);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Conexão Exchange verificada e salva. As mensagens ainda não foram baixadas: abra Inbox & JW Mail e toque em Sincronizar.',
            ),
            backgroundColor: Colors.green,
            duration: Duration(seconds: 10),
          ),
        );
      }
    } catch (e) {
      String message =
          'Não foi possível verificar o Exchange. Confira servidor, autenticação e rede.';
      if (e is ExchangeException) message = e.message;
      if (e is eas.EasAuthException) message = 'Autenticação Exchange recusada. O provedor pode exigir OAuth ou outro método.';
      if (e is eas.EasForbiddenException) {
        message = 'O servidor negou acesso para este dispositivo ou conta.';
      }
      if (e is eas.EasCommandException && e.requiresProvisioning) message = 'O servidor exige políticas de segurança que o app ainda não aplica.';
      if (e is eas.EasRemoteWipeException) message = 'O servidor solicita ação de segurança; nada foi apagado ou confirmado pelo aplicativo.';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            duration: const Duration(seconds: 8),
          ),
        );
      }
    } finally {
      if (mounted) _updateState(() => _isTestingExchange = false);
    }
  }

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

  Future<void> _connectMicrosoftOAuth(AppDatabase db) async {
    try {
      final service = MicrosoftOAuthService();
      final res = await service.authenticateUser();
      if (res == null) return;

      final existingAccounts = await EmailAccountsManager.loadAccounts(db);
      final normalizedEmail = res.email.trim().toLowerCase();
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
            : (res.email.isNotEmpty ? res.email : 'Outlook / Hotmail'),
        email: res.email,
        providerType: EmailProviderType.hotmail,
        incomingHost: 'graph.microsoft.com',
        incomingPort: 443,
        incomingProtocol: 'microsoft_graph',
        outgoingHost: 'graph.microsoft.com',
        outgoingPort: 443,
        outgoingSecurity: 'ssl',
        outgoingProtocol: 'microsoft_graph',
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
            content: Text(
              'Conta Microsoft (${res.email}) conectada com sucesso!',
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
      await _connectMicrosoftOAuth(db);
    }
  }

  Future<void> _showSignatureDialog(AppDatabase db, EmailAccount acc) async {
    final sigCtrl = RichFormattedEditingController.fromHtml(acc.signatureHtml);

    try {
      await showDialog(
        context: context,
        builder: (ctx) {
          return StatefulBuilder(
            builder: (ctx, setDlgState) {
              Future<void> pickImage() async {
                try {
                  final result = await FilePicker.pickFiles(
                    type: FileType.image,
                  );
                  if (result.isNotEmpty) {
                    final file = result.first;
                    Uint8List? bytes;
                    try {
                      bytes = await file.readAsBytes();
                    } catch (_) {}
                    if (bytes == null || bytes.isEmpty) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Não foi possível ler os dados da imagem selecionada.',
                            ),
                          ),
                        );
                      }
                      return;
                    }
                    if (bytes.length > 200 * 1024) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'A imagem deve ter no máximo 200 KB para assinaturas leves.',
                            ),
                            backgroundColor: Colors.orange,
                          ),
                        );
                      }
                      return;
                    }
                    final ext = file.extension?.toLowerCase() ?? 'png';
                    final mime = ext == 'jpg' || ext == 'jpeg'
                        ? 'image/jpeg'
                        : 'image/png';
                    final b64 = base64Encode(bytes);
                    sigCtrl.addInlineImage(
                      alt: file.name,
                      src: 'data:$mime;base64,$b64',
                    );
                    setDlgState(() {});
                  }
                } catch (e, st) {
                  AppLogger.warning(
                    'Falha ao inserir imagem na assinatura',
                    e,
                    st,
                  );
                }
              }

              Future<void> pickFromPictureBank() async {
                final pic = await showPictureBankPickerModal(ctx, db: db);
                if (pic == null) return;
                String src = pic.imageData.trim();
                if (!src.startsWith('data:image/') &&
                    !src.startsWith('http://') &&
                    !src.startsWith('https://')) {
                  final bytes = await readMediaBytes(src);
                  if (bytes != null && bytes.isNotEmpty) {
                    if (bytes.length > 200 * 1024) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'A gravura selecionada excede 200 KB para assinatura.',
                            ),
                            backgroundColor: Colors.orange,
                          ),
                        );
                      }
                      return;
                    }
                    src = 'data:image/png;base64,${base64Encode(bytes)}';
                  }
                }
                final cleanCaption = MarkdownPreviewText.cleanMarkdown(
                  pic.caption,
                ).trim();
                sigCtrl.addInlineImage(
                  alt: cleanCaption.isEmpty ? 'Gravura' : cleanCaption,
                  src: src,
                );
                setDlgState(() {});
              }

              void showLinkDialog() {
                final selText =
                    sigCtrl.selection.isValid && !sigCtrl.selection.isCollapsed
                    ? sigCtrl.text.substring(
                        sigCtrl.selection.start,
                        sigCtrl.selection.end,
                      )
                    : '';
                showDialog(
                  context: ctx,
                  builder: (lCtx) => ManagedTextControllers(
                    initialTexts: ['', selText],
                    builder: (lCtx, lCtrls) {
                      final linkCtrl = lCtrls[0];
                      final textCtrl = lCtrls[1];
                      return AlertDialog(
                        title: const Text('Inserir Link'),
                        content: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextField(
                              controller: textCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Texto do link',
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: linkCtrl,
                              decoration: const InputDecoration(
                                labelText: 'URL (https://...)',
                              ),
                              keyboardType: TextInputType.url,
                            ),
                          ],
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(lCtx),
                            child: const Text('Cancelar'),
                          ),
                          ElevatedButton(
                            onPressed: () {
                              final url = linkCtrl.text.trim();
                              final linkText = textCtrl.text.trim().isNotEmpty
                                  ? textCtrl.text.trim()
                                  : url;
                              if (url.isNotEmpty) {
                                sigCtrl.insertLink(label: linkText, url: url);
                                setDlgState(() {});
                              }
                              Navigator.pop(lCtx);
                            },
                            child: const Text('Inserir'),
                          ),
                        ],
                      );
                    },
                  ),
                );
              }

              final currentHtml = sigCtrl.toHtml();

              return AlertDialog(
                title: Row(
                  children: [
                    const Icon(
                      Icons.draw_outlined,
                      color: AppTheme.primaryBlue,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Assinatura — ${acc.name}',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                content: SizedBox(
                  width: 600,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Barra de Ferramentas WYSIWYG (zero HTML bruto visível)
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.format_bold, size: 18),
                              tooltip: 'Negrito',
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                sigCtrl.toggleInlineStyle(bold: true);
                                setDlgState(() {});
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.format_italic, size: 18),
                              tooltip: 'Itálico',
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                sigCtrl.toggleInlineStyle(italic: true);
                                setDlgState(() {});
                              },
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.format_underlined,
                                size: 18,
                              ),
                              tooltip: 'Sublinhado',
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                sigCtrl.toggleInlineStyle(underline: true);
                                setDlgState(() {});
                              },
                            ),
                            PopupMenuButton<double>(
                              tooltip: 'Tamanho do texto',
                              icon: const Icon(Icons.format_size, size: 18),
                              onSelected: (val) {
                                sigCtrl.applyTextDecoration(fontSize: val);
                                setDlgState(() {});
                              },
                              itemBuilder: (ctx) => const [
                                PopupMenuItem(
                                  value: 11.0,
                                  child: Text('Pequeno (11px)'),
                                ),
                                PopupMenuItem(
                                  value: 13.0,
                                  child: Text('Normal (13px)'),
                                ),
                                PopupMenuItem(
                                  value: 16.0,
                                  child: Text('Grande (16px)'),
                                ),
                              ],
                            ),
                            PopupMenuButton<String>(
                              tooltip: 'Cor do texto',
                              icon: const Icon(
                                Icons.color_lens_outlined,
                                size: 18,
                              ),
                              onSelected: (val) {
                                sigCtrl.applyTextDecoration(textColorHex: val);
                                setDlgState(() {});
                              },
                              itemBuilder: (ctx) => const [
                                PopupMenuItem(
                                  value: '#1E40AF',
                                  child: Text('Azul Teocrático'),
                                ),
                                PopupMenuItem(
                                  value: '#15803D',
                                  child: Text('Verde'),
                                ),
                                PopupMenuItem(
                                  value: '#B91C1C',
                                  child: Text('Vermelho'),
                                ),
                                PopupMenuItem(
                                  value: '#4B5563',
                                  child: Text('Cinza Suave'),
                                ),
                                PopupMenuItem(
                                  value: '#0F172A',
                                  child: Text('Preto'),
                                ),
                              ],
                            ),
                            IconButton(
                              icon: const Icon(Icons.link, size: 18),
                              tooltip: 'Inserir Link',
                              visualDensity: VisualDensity.compact,
                              onPressed: showLinkDialog,
                            ),
                            IconButton(
                              icon: const Icon(Icons.image_outlined, size: 18),
                              tooltip: 'Imagem do Dispositivo (<= 200 KB)',
                              visualDensity: VisualDensity.compact,
                              onPressed: pickImage,
                            ),
                            IconButton(
                              key: const Key('btn_sig_picture_bank'),
                              icon: const Icon(
                                Icons.photo_library_outlined,
                                size: 18,
                              ),
                              tooltip: 'Escolher do Banco de Gravuras',
                              visualDensity: VisualDensity.compact,
                              onPressed: pickFromPictureBank,
                            ),
                          ],
                        ),
                        if (sigCtrl.inlineImages.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 92,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: sigCtrl.inlineImages.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 8),
                              itemBuilder: (_, idx) {
                                final img = sigCtrl.inlineImages[idx];
                                return SizedBox(
                                  width: 130,
                                  child: AppInlineImageView(
                                    src: img.src,
                                    alt: img.alt,
                                    maxHeight: 64,
                                    onRemove: () {
                                      sigCtrl.removeInlineImageAt(idx);
                                      setDlgState(() {});
                                    },
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),

                        // Campo de Edição WYSIWYG
                        TextField(
                          controller: sigCtrl,
                          maxLines: 4,
                          decoration: const InputDecoration(
                            hintText: 'Escreva a assinatura ou use os botões acima...\nEx: Atenciosamente,\nNome | Pioneiro',
                            border: OutlineInputBorder(),
                            contentPadding: EdgeInsets.all(10),
                          ),
                          onChanged: (_) => setDlgState(() {}),
                        ),
                        const SizedBox(height: 14),

                        const Text(
                          'Pré-visualização ao vivo:',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),

                        // Superfície Branca para Pré-Visualização
                        Theme(
                          data: ThemeData.light(),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFFE2E8F0),
                              ),
                            ),
                            child:
                                sigCtrl.text.trim().isEmpty &&
                                    sigCtrl.inlineImages.isEmpty
                                ? const Text(
                                    '(Nenhuma assinatura configurada)',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  )
                                : HtmlWidget(
                                    currentHtml,
                                    textStyle: const TextStyle(
                                      fontSize: 13,
                                      color: Color(0xFF1E293B),
                                    ),
                                    customWidgetBuilder: (element) {
                                      if (element.localName == 'img') {
                                        final src =
                                            element.attributes['src'] ?? '';
                                        if (src.startsWith('data:image/')) {
                                          final commaIndex = src.indexOf(',');
                                          if (commaIndex != -1) {
                                            try {
                                              final bytes = base64Decode(
                                                src.substring(commaIndex + 1),
                                              );
                                              return ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                      maxHeight: 64,
                                                    ),
                                                child: Image.memory(
                                                  bytes,
                                                  fit: BoxFit.contain,
                                                ),
                                              );
                                            } catch (_) {}
                                          }
                                        } else if (kIsWeb &&
                                            (src.startsWith('http://') ||
                                                src.startsWith('https://'))) {
                                          return ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxHeight: 64,
                                            ),
                                            child: EmailRemoteImage(
                                              url: src,
                                              alt: element.attributes['alt'],
                                            ),
                                          );
                                        }
                                      }
                                      return null;
                                    },
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancelar'),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryBlue,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.check, size: 16),
                    label: const Text('Salvar'),
                    onPressed: () async {
                      final updated = acc.copyWith(
                        signatureHtml: sigCtrl.toHtml().trim(),
                      );
                      await EmailAccountsManager.saveAccount(db, updated);
                      if (mounted) _updateState(() {});
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Assinatura salva com sucesso!'),
                            backgroundColor: Colors.green,
                          ),
                        );
                      }
                    },
                  ),
                ],
              );
            },
          );
        },
      );
    } finally {
      sigCtrl.dispose();
    }
  }

  Widget _buildEmailContactsRegistryCard(bool isDark) {
    final db = ref.read(repositoryProvider).db;
    return Card(
      child: ExpansionTile(
        leading: const Icon(
          Icons.contacts_outlined,
          color: AppTheme.accentTeal,
        ),
        title: const Text(
          'Registro de Contatos de E-mail',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
        subtitle: const Text(
          'Gerencie nomes, e-mails, etiquetas e sugestões de destinatários',
          style: TextStyle(fontSize: 12),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: FutureBuilder<List<EmailContact>>(
              future: EmailContactsManager.loadSavedContacts(db),
              builder: (ctx, snapshot) {
                final contacts = snapshot.data ?? [];
                return _EmailContactsRegistryContent(
                  contacts: contacts,
                  isDark: isDark,
                  onManageAll: () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => const EmailContactsScreen(),
                      ),
                    );
                    if (mounted) _updateState(() {});
                  },
                  onAdd: () => _showEmailContactDialog(db),
                  onEdit: (c) => _showEmailContactDialog(db, existing: c),
                  onDelete: (c) async {
                    await EmailContactsManager.deleteContact(db, c.email);
                    if (mounted) {
                      _updateState(() {});
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Contato "${c.name.isNotEmpty ? c.name : c.email}" removido.',
                          ),
                        ),
                      );
                    }
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showEmailContactDialog(
    AppDatabase db, {
    EmailContact? existing,
  }) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _EmailContactFormDialog(db: db, existing: existing),
    );
    if (saved == true && mounted) {
      _updateState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            existing != null
                ? 'Contato atualizado com sucesso.'
                : 'Contato salvo com sucesso.',
          ),
        ),
      );
    }
  }

  Widget _buildExchangeConfigCard() => Card(
    child: ExpansionTile(
      title: const Text(
        'Exchange ActiveSync',
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Conexão com servidor Exchange corporativo/teocrático para sincronização de pastas de e-mail e envio direto via protocolo ActiveSync.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _exchangeEmailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Usuário Exchange',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _exchangePasswordCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Senha Exchange',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _exchangeHostCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Servidor Exchange (somente nome)',
                  hintText: 'eas.exemplo.org',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Use somente o servidor oficial autorizado pelo provedor; sua senha será enviada a esse servidor via HTTPS.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _isTestingExchange ? null : _testExchange,
                child: Text(
                  _isTestingExchange
                      ? 'Testando Exchange...'
                      : 'Testar Exchange e salvar',
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _buildJwEmailConfigCard(bool isDark) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(
                  Icons.mark_email_unread_outlined,
                  color: AppTheme.primaryBlue,
                  size: 22,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Sincronização e Envio de E-mail (IMAP / SMTP)',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Use os servidores e portas IMAP e SMTP fornecidos pelo seu provedor. Exchange ActiveSync não é IMAP/SMTP; o teste não valida esse protocolo. O teste IMAP verifica acesso à INBOX sem baixar mensagens.',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? const Color(0xFFCBD5E1) : AppTheme.textMuted,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _jwEmailCtrl,
              decoration: const InputDecoration(
                labelText: 'E-mail Teocrático *',
                hintText: 'ex: usuario@jw.org ou usuario@jwpub.org',
                prefixIcon: Icon(Icons.email_outlined, size: 18),
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _jwPasswordCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Senha ou Senha de Aplicativo *',
                prefixIcon: Icon(Icons.lock_outline, size: 18),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _jwHostCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Servidor IMAP (Entrada)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 1,
                  child: TextField(
                    controller: _jwPortCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Porta',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _jwSmtpHostCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Servidor SMTP (Saída)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 1,
                  child: TextField(
                    controller: _jwSmtpPortCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Porta',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Text(
                  'Segurança SMTP:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 10),
                ChoiceChip(
                  label: const Text('STARTTLS (587)'),
                  selected: _jwSmtpSecurity == 'starttls',
                  onSelected: (_) {
                    _updateState(() {
                      _jwSmtpSecurity = 'starttls';
                      if (_jwSmtpPortCtrl.text.trim() == '465' ||
                          _jwSmtpPortCtrl.text.trim().isEmpty) {
                        _jwSmtpPortCtrl.text = '587';
                      }
                    });
                  },
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('SSL/TLS (465)'),
                  selected: _jwSmtpSecurity == 'ssl',
                  onSelected: (_) {
                    _updateState(() {
                      _jwSmtpSecurity = 'ssl';
                      if (_jwSmtpPortCtrl.text.trim() == '587' ||
                          _jwSmtpPortCtrl.text.trim().isEmpty) {
                        _jwSmtpPortCtrl.text = '465';
                      }
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryBlue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                  ),
                  icon: _isTestingJwEmail
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.save_outlined, size: 18),
                  label: Text(
                    _isTestingJwEmail
                        ? 'Testando Conexão...'
                        : 'Testar IMAP/SMTP e Salvar',
                  ),
                  onPressed: _isTestingJwEmail
                      ? null
                      : () => _testAndSaveJwEmail(includeImap: true),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.send_rounded, size: 16),
                  label: const Text('Testar Só SMTP'),
                  onPressed: _isTestingJwEmail
                      ? null
                      : () => _testAndSaveJwEmail(includeImap: false),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.clear, size: 16),
                  label: const Text('Limpar'),
                  onPressed: () async {
                    final db = ref.read(repositoryProvider).db;
                    await const FlutterSecureStorage().delete(
                      key: 'jw_imap_password',
                    );
                    for (final k in const [
                      'jw_imap_email',
                      'jw_imap_password',
                      'jw_imap_host',
                      'jw_imap_port',
                      'jw_smtp_host',
                      'jw_smtp_port',
                      'jw_smtp_security',
                    ]) {
                      await (db.delete(
                        db.appKvStore,
                      )..where((t) => t.key.equals(k))).go();
                    }
                    _updateState(() {
                      _jwEmailCtrl.clear();
                      _jwPasswordCtrl.clear();
                      _jwHostCtrl.text = 'mail.jw.org';
                      _jwPortCtrl.text = '993';
                      _jwSmtpHostCtrl.text = 'mail.jw.org';
                      _jwSmtpPortCtrl.text = '587';
                      _jwSmtpSecurity = 'starttls';
                    });
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Configurações removidas.'),
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EmailContactsRegistryContent extends StatefulWidget {
  final List<EmailContact> contacts;
  final bool isDark;
  final VoidCallback onManageAll;
  final VoidCallback onAdd;
  final ValueChanged<EmailContact> onEdit;
  final ValueChanged<EmailContact> onDelete;

  const _EmailContactsRegistryContent({
    required this.contacts,
    required this.isDark,
    required this.onManageAll,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  State<_EmailContactsRegistryContent> createState() =>
      _EmailContactsRegistryContentState();
}

class _EmailContactsRegistryContentState
    extends State<_EmailContactsRegistryContent> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.contacts
        : widget.contacts.where((c) {
            return c.name.toLowerCase().contains(q) ||
                c.email.toLowerCase().contains(q) ||
                c.tags.any((t) => t.toLowerCase().contains(q));
          }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '${widget.contacts.length} contato(s)',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: widget.isDark
                    ? const Color(0xFF94A3B8)
                    : AppTheme.textMuted,
              ),
            ),
            const Spacer(),
            OutlinedButton.icon(
              key: const Key('btn_open_email_contacts_manager'),
              icon: const Icon(Icons.manage_accounts_outlined, size: 16),
              label: const Text('Gerenciar & Etiquetas'),
              onPressed: widget.onManageAll,
            ),
          ],
        ),
        if (widget.contacts.length > 4) ...[
          const SizedBox(height: 8),
          TextField(
            key: const Key('input_settings_contacts_search'),
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'Filtrar contato por nome, e-mail ou tag...',
              prefixIcon: const Icon(Icons.search, size: 18),
              suffixIcon: _searchCtrl.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 16),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() {});
                      },
                    )
                  : null,
              isDense: true,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
        const SizedBox(height: 8),
        if (widget.contacts.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Nenhum contato registrado ainda. Novos remetentes de e-mails recebidos serão salvos aqui automaticamente.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          )
        else if (filtered.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Nenhum contato corresponde ao filtro.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          )
        else
          ...filtered.map((c) {
            return ListTile(
              key: ValueKey('settings_contact_tile_${c.email}'),
              contentPadding: EdgeInsets.zero,
              onTap: () => widget.onEdit(c),
              leading: CircleAvatar(
                backgroundColor: AppTheme.accentTeal.withValues(alpha: 0.15),
                child: const Icon(
                  Icons.person,
                  color: AppTheme.accentTeal,
                  size: 20,
                ),
              ),
              title: Text(
                c.name.isNotEmpty ? c.name : c.email,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(c.email, style: const TextStyle(fontSize: 12)),
                  if (c.tags.isNotEmpty)
                    Text(
                      c.tags.map((t) => '#$t').join('  '),
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.accentTeal,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                ],
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: ValueKey('btn_settings_edit_contact_${c.email}'),
                    tooltip: 'Editar contato',
                    icon: const Icon(
                      Icons.edit_outlined,
                      color: AppTheme.accentTeal,
                      size: 20,
                    ),
                    onPressed: () => widget.onEdit(c),
                  ),
                  IconButton(
                    key: ValueKey('btn_settings_delete_contact_${c.email}'),
                    tooltip: 'Excluir contato',
                    icon: const Icon(
                      Icons.delete_outline,
                      color: Colors.redAccent,
                      size: 20,
                    ),
                    onPressed: () => widget.onDelete(c),
                  ),
                ],
              ),
            );
          }),
        const SizedBox(height: 12),
        ElevatedButton.icon(
          key: const Key('btn_settings_add_email_contact'),
          icon: const Icon(Icons.person_add, size: 18),
          label: const Text('Adicionar Contato Manualmente'),
          onPressed: widget.onAdd,
        ),
      ],
    );
  }
}

class _EmailContactFormDialog extends StatefulWidget {
  final AppDatabase db;
  final EmailContact? existing;

  const _EmailContactFormDialog({required this.db, this.existing});

  @override
  State<_EmailContactFormDialog> createState() =>
      _EmailContactFormDialogState();
}

class _EmailContactFormDialogState extends State<_EmailContactFormDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _tagsCtrl;
  String? _validationError;
  bool _saving = false;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existing?.name ?? '');
    _emailCtrl = TextEditingController(text: widget.existing?.email ?? '');
    _tagsCtrl = TextEditingController(
      text: widget.existing?.tags.join(', ') ?? '',
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _tagsCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        _isEditing ? 'Editar Contato de E-mail' : 'Novo Contato de E-mail',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('input_settings_contact_name'),
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Nome / Apelido do Contato',
                hintText: 'Ex: João Silva',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('input_settings_contact_email'),
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Endereço de E-mail *',
                hintText: 'nome@exemplo.com',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('input_settings_contact_tags'),
              controller: _tagsCtrl,
              decoration: const InputDecoration(
                labelText: 'Etiquetas (separadas por vírgula)',
                hintText: 'Ex: Congregação, Família',
              ),
            ),
            if (_validationError != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _validationError!,
                  style: const TextStyle(
                    color: Colors.redAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const Key('btn_settings_save_email_contact'),
          onPressed: _saving
              ? null
              : () async {
                  final em = _emailCtrl.text.trim();
                  if (em.isEmpty || !em.contains('@')) {
                    setState(() {
                      _validationError =
                          'Informe um endereço de e-mail válido.';
                    });
                    return;
                  }
                  final navigator = Navigator.of(context);
                  setState(() => _saving = true);
                  final tags = _tagsCtrl.text
                      .split(',')
                      .map((t) => t.trim().replaceAll('#', ''))
                      .where((t) => t.isNotEmpty)
                      .toList();

                  if (_isEditing) {
                    await EmailContactsManager.updateContact(
                      widget.db,
                      oldEmail: widget.existing!.email,
                      newEmail: em,
                      name: _nameCtrl.text.trim(),
                      tags: tags,
                    );
                  } else {
                    await EmailContactsManager.saveContact(
                      widget.db,
                      email: em,
                      name: _nameCtrl.text.trim(),
                      source: 'manual',
                      tags: tags,
                    );
                  }
                  if (mounted) navigator.pop(true);
                },
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}
