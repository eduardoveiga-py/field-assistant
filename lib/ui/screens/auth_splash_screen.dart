import 'dart:async';
import 'dart:ui';

import 'package:drift/drift.dart' as drift;
import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../appointments/calendar_provider.dart';
import '../../appointments/calendar_sync_coordinator.dart';
import '../../appointments/google_calendar_provider.dart';
import '../../core/app_logger.dart';
import '../../core/app_theme.dart';
import '../../core/app_version.dart';
import '../../database/app_database.dart';
import '../../sync/supabase_keepalive_service.dart';
import '../../google/google_auth_coordinator.dart';
import '../../inbox/email_account_model.dart';
import '../../inbox/email_sync_coordinator.dart';
import '../../inbox/gmail_oauth_service.dart';
import '../../inbox/microsoft_oauth_service.dart';
import '../../inbox/oauth_token_store.dart';
import '../../sync/media_integrity_scanner.dart';
import '../../sync/supabase_sync_service.dart';
import '../../sync/sync_owner_guard.dart';
import '../../sync/native_auth_callback.dart';
import '../main_navigation_shell.dart';
import '../providers.dart';
import 'auth_return_screen.dart';

enum _AuthGateState {
  loadingSplash,
  unauthenticated,
  authenticated,
  recovery,
  recoverySuccess,
  callbackError,
}

class AuthSplashScreen extends AuthGateShell {
  const AuthSplashScreen({super.key});
}

class AuthGateShell extends ConsumerStatefulWidget {
  const AuthGateShell({super.key});

  @override
  ConsumerState<AuthGateShell> createState() => _AuthGateShellState();
}

class _AuthGateShellState extends ConsumerState<AuthGateShell>
    with SingleTickerProviderStateMixin {
  _AuthGateState _gateState = _AuthGateState.loadingSplash;
  bool _isSplashActive = true;
  Session? _latestSession;
  String _statusMessage = 'Inicializando Assistente de Campo...';
  StreamSubscription<AuthState>? _authSub;
  StreamSubscription<Uri>? _linkSub;
  final NativeAuthCallback _callback = NativeAuthCallback();
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    _initializeAuthGate();
  }

  void _initializeAuthGate() async {
    if (kIsWeb) {
      try {
        final msService = MicrosoftOAuthService();
        final msRes = await msService.checkAndCompleteWebRedirect();
        if (msRes != null) {
          final db = ref.read(databaseProvider);
          final existingAccounts = await EmailAccountsManager.loadAccounts(db);
          final normalizedEmail = msRes.email.trim().toLowerCase();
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
            name: msRes.displayName?.isNotEmpty == true
                ? 'Outlook (${msRes.displayName})'
                : (msRes.email.isNotEmpty ? msRes.email : 'Outlook / Hotmail'),
            email: msRes.email,
            providerType: EmailProviderType.hotmail,
            incomingHost: 'graph.microsoft.com',
            incomingPort: 443,
            incomingProtocol: 'microsoft_graph',
            outgoingHost: 'graph.microsoft.com',
            outgoingPort: 443,
            outgoingSecurity: 'ssl',
            outgoingProtocol: 'microsoft_graph',
            username: msRes.email,
            createdAt: existing?.createdAt ?? DateTime.now(),
          );
          await EmailAccountsManager.saveAccount(db, acc);
          await const OAuthTokenStore().saveTokenBundle(
            acc.id,
            msRes.tokenBundle,
          );
          AppLogger.info(
            'Conta Microsoft (${msRes.email}) conectada com sucesso via Web Redirect.',
          );
        }
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao processar retorno Microsoft OAuth na Web: $e',
          e,
          st,
        );
      }
    }

    SupabaseClient? client;
    try {
      client = Supabase.instance.client;
    } catch (e, st) {
      AppLogger.debug('Supabase não inicializado no AuthSplashScreen: $e', st);
      client = null;
    }

    if (client != null) {
      _latestSession = client.auth.currentSession;
      _authSub = client.auth.onAuthStateChange.listen(
        (data) async {
          if (!mounted) return;
          _latestSession = data.session;
          if (data.event == AuthChangeEvent.passwordRecovery &&
              data.session != null) {
            setState(() => _gateState = _AuthGateState.recovery);
            return;
          }
          // Não sair da recuperação porque updateUser/refresh emitem outros eventos.
          if (_gateState == _AuthGateState.recovery ||
              _gateState == _AuthGateState.recoverySuccess) {
            if (data.event == AuthChangeEvent.signedOut) {
              setState(() => _gateState = _AuthGateState.unauthenticated);
            }
            return;
          }
          // Não transiciona prematuramente se a splash screen ainda estiver ativa
          if (!_isSplashActive) {
            if (data.event == AuthChangeEvent.signedOut &&
                data.session == null) {
              ref.read(e2eeServiceProvider).clearMemoryCache();
              try {
                final db = ref.read(databaseProvider);
                await (db.delete(
                  db.appKvStore,
                )..where((t) => t.key.equals('offline_mode_enabled'))).go();
              } catch (e, st) {
                AppLogger.warning(
                  'Falha ao limpar flag offline_mode_enabled após logout',
                  e,
                  st,
                );
              }
            } else if (data.event == AuthChangeEvent.tokenRefreshed &&
                data.session != null) {
              ref.read(e2eeStatusEpochProvider.notifier).bump();
            }
            setState(() {
              _gateState = data.session != null
                  ? _AuthGateState.authenticated
                  : _AuthGateState.unauthenticated;
            });
            if (data.session != null) {
              Future.microtask(() {
                if (mounted) {
                  ref.read(supabaseSyncServiceProvider).sync();
                  ref.read(calendarSyncCoordinatorProvider).syncAll();
                }
              });
            }
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          // Erros do stream também podem vir da renovação de sessão; não os
          // rotulamos como falha de um link sem saber sua origem.
          AppLogger.warning('Falha em evento de autenticação Supabase');
          // Estes códigos identificam links de uso único inválidos/expirados;
          // erros genéricos de rede ou login não são interpretados como callback.
          if (mounted &&
              error is AuthException &&
              (error.code == 'otp_expired' ||
                  error.statusCode == 'otp_expired')) {
            setState(() => _gateState = _AuthGateState.callbackError);
          }
        },
      );
    }

    // Na modalidade opt-in, o SDK não processa o link automaticamente. A
    // assinatura é criada APÓS o listener de autenticação, inclusive no cold start.
    if (client != null && NativeAuthCallback.enabled) {
      final callbackClient = client;
      _linkSub = AppLinks().uriLinkStream.listen(
        (uri) async {
          if (!_callback.claim(uri)) return;
          try {
            await callbackClient.auth.getSessionFromUrl(uri);
          } catch (_) {
            // Nunca imprimir a URI: ela pode conter códigos ou tokens.
            if (mounted) {
              setState(() => _gateState = _AuthGateState.callbackError);
            }
          }
        },
        onError: (Object _, StackTrace _) {
          if (mounted) {
            setState(() => _gateState = _AuthGateState.callbackError);
          }
        },
      );
    }

    // Verifica se modo offline foi ativado previamente
    bool isOfflineMode = false;
    try {
      final db = ref.read(databaseProvider);
      final offlineRow = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals('offline_mode_enabled'))).getSingleOrNull();
      isOfflineMode = offlineRow?.value == 'true';
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao ler flag offline_mode_enabled na splash',
        e,
        st,
      );
    }

    final hasSession = (_latestSession ?? client?.auth.currentSession) != null;
    final shouldAuthenticate = hasSession || isOfflineMode;
    final db = ref.read(databaseProvider);

    if (mounted) {
      setState(() {
        _statusMessage = hasSession
            ? (kIsWeb
                  ? 'Sincronizando registros e calendário...'
                  : 'Sincronizando registros, calendário e e-mails...')
            : (isOfflineMode
                  ? (kIsWeb
                        ? 'Carregando dados locais...'
                        : 'Carregando dados e sincronizando e-mails...')
                  : 'Inicializando Assistente de Campo...');
      });
    }

    // Saneia eventuais anexos legados com rawBytes antes de ler a fila/sincronização
    // (evita bloqueios pesados de JSON/IndexedDB ao abrir a PWA na Web).
    if (shouldAuthenticate) {
      try {
        await EmailSyncCoordinator.sanitizeLegacyAttachmentBlobs(db);
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao limpar blobs legados de anexos na inicialização',
          e,
          st,
        );
      }
    }

    // Prepara tarefas de sincronização bidirecional quando autenticado
    final syncTasks = <Future>[];
    if (shouldAuthenticate) {
      // Restaura/persiste tokens OAuth do Google (Gmail + Google Calendar) uma única vez na SplashScreen
      // para que a sessão inteira funcione sem reaberturas repetidas do diálogo do Google.
      syncTasks.add(() async {
        try {
          final hasGoogleCalendar = await GoogleCalendarProvider(db: db)
              .isAuthorized()
              .timeout(
                const Duration(milliseconds: 400),
                onTimeout: () => false,
              );
          await GoogleAuthCoordinator.warmUpAllOnSplash(
            db,
            gmailService: GmailOAuthService(),
            includeCalendar: hasGoogleCalendar,
          );
        } catch (e, st) {
          AppLogger.warning(
            'Falha não-bloqueante ao restaurar sessão Google na SplashScreen',
            e,
            st,
          );
        }
      }());
      // Verificador de integridade de mídia roda de forma não-bloqueante em background
      // (respeita offline e cofre E2EE fechado sem travar a entrada do usuário).
      unawaited(() async {
        try {
          final syncSvc = ref.read(supabaseSyncServiceProvider);
          final scanner = MediaIntegrityScanner(
            db: db,
            syncService: hasSession ? syncSvc : null,
          );
          await scanner.scanAndRepair(
            autoRepair: hasSession,
            interactiveDrive: false,
          );
        } catch (e, st) {
          AppLogger.debug(
            'Verificação automática de integridade de mídia adiada: $e',
            st,
          );
        }
      }());
    }
    if (hasSession) {
      syncTasks.add(
        ref.read(supabaseSyncServiceProvider).sync().catchError((
          Object e,
          StackTrace st,
        ) {
          AppLogger.warning(
            'Falha na sincronização Supabase durante a Splash Screen (seguindo offline)',
            e,
            st,
          );
          return const SyncProcessResult(
            totalProcessed: 0,
            successCount: 0,
            failureCount: 0,
            conflictCount: 0,
            message: 'Modo offline ou sem conexão',
          );
        }),
      );
      syncTasks.add(
        SupabaseKeepaliveService().pingIfDue(db).catchError((
          Object e,
          StackTrace st,
        ) {
          AppLogger.warning(
            'Falha não-bloqueante no keep-alive automático do Supabase',
            e,
            st,
          );
          return null;
        }),
      );
      syncTasks.add(
        ref.read(calendarSyncCoordinatorProvider).syncAll().catchError((
          Object e,
          StackTrace st,
        ) {
          AppLogger.warning(
            'Falha na sincronização de calendários durante a Splash Screen',
            e,
            st,
          );
          return CalendarSyncResult(
            success: false,
            eventsDownloaded: 0,
            eventsUploaded: 0,
          );
        }),
      );
    }

    if (shouldAuthenticate && !kIsWeb) {
      // Sincronização em background de e-mails para contas ativas cadastradas (nativo/desktop)
      syncTasks.add(() async {
        try {
          final emailCoordinator = EmailSyncCoordinator(
            db,
            jwEmailService: ref.read(jwEmailServiceProvider),
          );
          final emailRes = await emailCoordinator.syncAll(interactive: false);
          if (emailRes.totalMessagesSaved > 0) {
            AppLogger.info(
              'Splash Screen: ${emailRes.totalMessagesSaved} nova(s) mensagem(ns) de e-mail sincronizada(s)',
            );
          }
        } catch (e, st) {
          AppLogger.warning(
            'Falha na sincronização de e-mails durante a Splash Screen',
            e,
            st,
          );
        }
      }());
    }

    // Mínimo de 1800ms de exibição visual da Splash Screen (1500ms - 2000ms agradável)
    const minSplashDurationMs = 1800;
    final minTimerFuture = Future<void>.delayed(
      const Duration(milliseconds: minSplashDurationMs),
    );

    if (shouldAuthenticate && syncTasks.isNotEmpty) {
      // Usuário autenticado ou em modo offline local:
      // aguarda a sincronização na Splash Screen com timeout de resiliência (5s) para garantir atualização antes de navegar
      try {
        await Future.wait([minTimerFuture, Future.wait(syncTasks)])
            .timeout(const Duration(milliseconds: 5000), onTimeout: () => []);
      } catch (e, st) {
        AppLogger.warning(
          'Timeout/falha ao sincronizar na Splash Screen',
          e,
          st,
        );
      }

      if (mounted) {
        setState(() {
          _statusMessage = 'Sincronização concluída com sucesso!';
        });
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    } else {
      // Usuário não autenticado: aguarda a duração agradável mínima da Splash antes de seguir
      await minTimerFuture;
    }

    if (!mounted) return;

    _isSplashActive = false;
    _pulseController.stop();

    setState(() {
      if (_gateState != _AuthGateState.recovery &&
          _gateState != _AuthGateState.recoverySuccess &&
          _gateState != _AuthGateState.callbackError) {
        _gateState = (client?.auth.currentSession != null || isOfflineMode)
            ? _AuthGateState.authenticated
            : _AuthGateState.unauthenticated;
      }
    });

    if (shouldAuthenticate && kIsWeb) {
      // Na Web PWA, dispara a sincronização leve de e-mails apenas após sair da Splash
      // para nunca travar o carregamento inicial nem competir com a tela de boas-vindas.
      final emailService = ref.read(jwEmailServiceProvider);
      Future<void>.delayed(const Duration(milliseconds: 900), () async {
        try {
          final accounts = await EmailAccountsManager.loadAccounts(db);
          if (accounts.where((a) => a.isActive).isEmpty) return;
          final emailCoordinator = EmailSyncCoordinator(
            db,
            jwEmailService: emailService,
          );
          await emailCoordinator.syncAll(interactive: false, maxPerAccount: 30);
        } catch (e, st) {
          AppLogger.warning(
            'Falha na sincronização pós-abertura de e-mails na Web',
            e,
            st,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _linkSub?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    switch (_gateState) {
      case _AuthGateState.loadingSplash:
        return _SplashScreenView(
          pulseAnimation: _pulseController,
          statusMessage: _statusMessage,
          version: AppVersion.displayVersion,
        );
      case _AuthGateState.unauthenticated:
        return SupabaseAuthScreen(
          onAuthenticated: () async {
            final db = ref.read(databaseProvider);
            String? currentUserId;
            try {
              if (Supabase.instance.isInitialized) {
                currentUserId = Supabase.instance.client.auth.currentUser?.id;
              }
            } catch (_) {}

            if (currentUserId != null && currentUserId.isNotEmpty) {
              var prep =
                  await SyncOwnerGuard.prepareWorkspaceForAuthenticatedAccount(
                    db: db,
                    authenticatedUserId: currentUserId,
                  );
              if (prep.status ==
                      AccountWorkspacePreparationStatus
                          .requiresConfirmationDueToUnsyncedData &&
                  context.mounted) {
                final confirmed = await showDialog<bool>(
                  context: context,
                  barrierDismissible: false,
                  builder: (dialogCtx) => AlertDialog(
                    title: const Text('Troca de Conta Detectada'),
                    content: Text(
                      'Este dispositivo contém ${prep.pendingUnsyncedCount} alteração(ões) local(is) pendente(s) de outra conta. '
                      'Para proteger o isolamento entre contas, entrar agora limpará os dados locais da conta anterior neste dispositivo '
                      '(os dados já sincronizados na nuvem da outra conta permanecem preservados).',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(dialogCtx).pop(false),
                        child: const Text('Cancelar'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.of(dialogCtx).pop(true),
                        child: const Text('Limpar Local e Entrar'),
                      ),
                    ],
                  ),
                );
                if (confirmed != true) {
                  try {
                    await Supabase.instance.client.auth.signOut(
                      scope: SignOutScope.local,
                    );
                  } catch (_) {}
                  return;
                }
                prep =
                    await SyncOwnerGuard.prepareWorkspaceForAuthenticatedAccount(
                      db: db,
                      authenticatedUserId: currentUserId,
                      discardUnsyncedIfSwitching: true,
                    );
              }
            }

            try {
              await (db.delete(
                db.appKvStore,
              )..where((t) => t.key.equals('offline_mode_enabled'))).go();
            } catch (e, st) {
              AppLogger.warning(
                'Falha ao desativar modo offline ao autenticar',
                e,
                st,
              );
            }
            if (mounted) {
              setState(() {
                _gateState = _AuthGateState.authenticated;
              });
              ref.read(supabaseSyncServiceProvider).sync();
              ref.read(calendarSyncCoordinatorProvider).syncAll();
            }
          },
          onContinueOffline: () async {
            try {
              final db = ref.read(databaseProvider);
              await db
                  .into(db.appKvStore)
                  .insertOnConflictUpdate(
                    AppKvStoreCompanion.insert(
                      key: 'offline_mode_enabled',
                      value: 'true',
                      updatedAt: drift.Value(DateTime.now()),
                    ),
                  );
            } catch (e, st) {
              AppLogger.warning('Falha ao gravar offline_mode_enabled', e, st);
            }
            if (mounted) {
              setState(() {
                _gateState = _AuthGateState.authenticated;
              });
              // Modo offline local: nunca dispara sincronização remota com Supabase.
              ref.read(calendarSyncCoordinatorProvider).syncAll();
            }
          },
        );
      case _AuthGateState.authenticated:
        return const MainNavigationShell();
      case _AuthGateState.callbackError:
        return AuthReturnScreen(
          success: false,
          title: 'Link inválido ou expirado',
          message: 'Solicite um novo link de confirmação ou recuperação na tela de acesso.',
          actionLabel: 'Voltar',
          onAction: () => setState(() {
            _gateState = Supabase.instance.client.auth.currentSession != null
                ? _AuthGateState.authenticated
                : _AuthGateState.unauthenticated;
          }),
        );
      case _AuthGateState.recovery:
        return AuthNewPasswordScreen(
          updatePassword: (password) async {
            await Supabase.instance.client.auth.updateUser(
              UserAttributes(password: password),
            );
          },
          onSuccess: () =>
              setState(() => _gateState = _AuthGateState.recoverySuccess),
          onCancel: () async {
            try {
              await Supabase.instance.client.auth.signOut(
                scope: SignOutScope.local,
              );
            } catch (_) {
              // Sessão local pode já ter expirado.
            }
            if (mounted) {
              setState(() => _gateState = _AuthGateState.unauthenticated);
            }
          },
        );
      case _AuthGateState.recoverySuccess:
        return AuthReturnScreen(
          success: true,
          title: 'Senha atualizada',
          message: 'Sua senha foi alterada com sucesso.',
          actionLabel: 'Continuar',
          onAction: () => setState(() {
            _gateState = Supabase.instance.client.auth.currentSession != null
                ? _AuthGateState.authenticated
                : _AuthGateState.unauthenticated;
          }),
        );
    }
  }
}

class _SplashScreenView extends StatelessWidget {
  final Animation<double> pulseAnimation;
  final String statusMessage;
  final String version;

  const _SplashScreenView({
    required this.pulseAnimation,
    this.statusMessage = 'Inicializando Assistente de Campo...',
    this.version = AppVersion.displayVersion,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const ValueKey('splash_screen_scaffold'),
      body: Container(
        key: const ValueKey('splash_screen_view'),
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF070B14), Color(0xFF0F172A), Color(0xFF1E1B4B)],
          ),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: pulseAnimation,
                builder: (context, child) {
                  final scale = 1.0 + (pulseAnimation.value * 0.06);
                  return Transform.scale(
                    scale: scale,
                    child: Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [
                            AppTheme.primaryBlue.withValues(alpha: 0.35),
                            const Color(0xFF7C3AED).withValues(alpha: 0.35),
                          ],
                        ),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.25),
                          width: 1.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: AppTheme.primaryBlue.withValues(
                              alpha: 0.25 + (pulseAnimation.value * 0.2),
                            ),
                            blurRadius: 32,
                            spreadRadius: 4,
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.menu_book_rounded,
                        size: 46,
                        color: Colors.white,
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 24),
              const Text(
                'Assistente de Campo',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Ministério Pessoal • Sincronização em Nuvem',
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.white.withValues(alpha: 0.7),
                ),
              ),
              const SizedBox(height: 36),
              SizedBox(
                width: 200,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: const LinearProgressIndicator(
                    minHeight: 4,
                    backgroundColor: Colors.white12,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      Color(0xFF60A5FA),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                statusMessage,
                key: const ValueKey('splash_status_message'),
                style: TextStyle(
                  fontSize: 12.5,
                  color: Colors.white.withValues(alpha: 0.75),
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white12),
                ),
                child: Text(
                  '$version • Offline-First',
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 0.5,
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SupabaseAuthScreen extends StatefulWidget {
  final VoidCallback onAuthenticated;
  final VoidCallback? onContinueOffline;

  const SupabaseAuthScreen({
    super.key,
    required this.onAuthenticated,
    this.onContinueOffline,
  });

  @override
  State<SupabaseAuthScreen> createState() => _SupabaseAuthScreenState();
}

class _SupabaseAuthScreenState extends State<SupabaseAuthScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _nameController = TextEditingController();
  bool _isSignUp = false;
  bool _obscurePassword = true;
  bool _isLoading = false;
  String? _errorMessage;
  String? _infoMessage;
  bool _canResendConfirmation = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  String _translateAuthError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('email not confirmed')) {
      _canResendConfirmation = true;
      return 'Seu e-mail ainda não foi confirmado. Verifique sua caixa de entrada/spam ou clique em "Reenviar confirmação".';
    }
    if (lower.contains('invalid login credentials')) {
      return 'E-mail ou senha incorretos. Verifique seus dados ou cadastre uma nova conta.';
    }
    if (lower.contains('user already registered')) {
      return 'Este e-mail já está cadastrado. Mude para "Entrar na Conta".';
    }
    if (lower.contains('password should be at least')) {
      return 'A senha deve ter pelo menos 6 caracteres.';
    }
    return raw;
  }

  Future<void> _submit() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text.trim();
    final name = _nameController.text.trim();

    if (email.isEmpty || !email.contains('@')) {
      setState(() {
        _errorMessage = 'Informe um endereço de e-mail válido.';
        _infoMessage = null;
      });
      return;
    }
    if (password.length < 6) {
      setState(() {
        _errorMessage = 'A senha deve conter no mínimo 6 caracteres.';
        _infoMessage = null;
      });
      return;
    }

    if (!SupabaseSyncService.isInitialized) {
      setState(() {
        _errorMessage = 'Servidor de nuvem ainda não configurado nesta compilação. Toque em "Continuar em Modo Offline (Sem Conta)" e configure seu projeto em Configurações se desejar sincronizar.';
        _infoMessage = null;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _infoMessage = null;
      _canResendConfirmation = false;
    });

    try {
      final client = Supabase.instance.client;
      if (_isSignUp) {
        final res = await client.auth.signUp(
          email: email,
          password: password,
          emailRedirectTo: NativeAuthCallback.redirectTo,
          data: name.isNotEmpty ? {'full_name': name} : null,
        );
        if (res.session != null) {
          widget.onAuthenticated();
          return;
        } else {
          // Tenta login imediato caso confirmação de e-mail esteja desativada
          try {
            final signInRes = await client.auth.signInWithPassword(
              email: email,
              password: password,
            );
            if (signInRes.session != null) {
              widget.onAuthenticated();
              return;
            }
          } catch (e, st) {
            AppLogger.debug(
              'Login automático pós-cadastro requer confirmação de e-mail: $e',
              st,
            );
          }
          setState(() {
            _isSignUp = false;
            _infoMessage = 'Conta criada com sucesso! Se a confirmação por e-mail estiver ativa, confirme no seu e-mail antes de entrar.';
          });
        }
      } else {
        final res = await client.auth.signInWithPassword(
          email: email,
          password: password,
        );
        if (res.session != null) {
          widget.onAuthenticated();
          return;
        }
      }
    } on AuthException catch (e) {
      setState(() {
        _errorMessage = _translateAuthError(e.message);
      });
    } catch (e) {
      setState(() {
        _errorMessage = _translateAuthError(e.toString());
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _resendConfirmation() async {
    final email = _emailController.text.trim();
    if (email.isEmpty) return;
    if (!SupabaseSyncService.isInitialized) {
      setState(() {
        _errorMessage = 'Servidor de nuvem não configurado. Continue em Modo Offline e configure em Configurações.';
      });
      return;
    }
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      await Supabase.instance.client.auth.resend(
        type: OtpType.signup,
        email: email,
        emailRedirectTo: NativeAuthCallback.redirectTo,
      );
      setState(() {
        _infoMessage =
            'Link de confirmação reenviado para $email! Verifique também o Lixo Eletrônico / Spam.';
      });
    } catch (e) {
      setState(() {
        _errorMessage = 'Não foi possível reenviar: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _resetPassword() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() {
        _errorMessage = 'Digite seu e-mail no campo acima para receber o link de redefinição de senha.';
      });
      return;
    }
    if (!SupabaseSyncService.isInitialized) {
      setState(() {
        _errorMessage = 'Servidor de nuvem não configurado. Continue em Modo Offline e configure em Configurações.';
      });
      return;
    }
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(
        email,
        redirectTo: NativeAuthCallback.redirectTo,
      );
      setState(() {
        _infoMessage = 'E-mail de recuperação de senha enviado para $email.';
      });
    } catch (e) {
      setState(() {
        _errorMessage = 'Erro ao enviar recuperação: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF070B14), Color(0xFF0F172A), Color(0xFF1E1B4B)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                    child: Container(
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B).withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                          width: 1.2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.45),
                            blurRadius: 32,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppTheme.primaryBlue.withValues(
                                    alpha: 0.2,
                                  ),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: AppTheme.primaryBlue.withValues(
                                      alpha: 0.4,
                                    ),
                                  ),
                                ),
                                child: Icon(
                                  _isSignUp
                                      ? Icons.person_add_alt_1_rounded
                                      : Icons.lock_person_rounded,
                                  color: const Color(0xFF60A5FA),
                                  size: 26,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _isSignUp
                                          ? 'Criar Conta'
                                          : 'Entrar na Conta',
                                      style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Acesse sua conta para sincronizar suas visitas, estudos e territórios.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.white.withValues(
                                          alpha: 0.7,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                          if (_isSignUp) ...[
                            TextField(
                              controller: _nameController,
                              style: const TextStyle(color: Colors.white),
                              decoration: InputDecoration(
                                labelText: 'Seu Nome',
                                labelStyle: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.7),
                                ),
                                prefixIcon: const Icon(
                                  Icons.badge_outlined,
                                  color: Color(0xFF94A3B8),
                                ),
                                filled: true,
                                fillColor: Colors.black.withValues(alpha: 0.25),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: Colors.white.withValues(alpha: 0.18),
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(
                                    color: Color(0xFF60A5FA),
                                    width: 1.5,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                          ],
                          TextField(
                            controller: _emailController,
                            keyboardType: TextInputType.emailAddress,
                            style: const TextStyle(color: Colors.white),
                            onSubmitted: (_) => _submit(),
                            decoration: InputDecoration(
                              labelText: 'E-mail *',
                              labelStyle: TextStyle(
                                color: Colors.white.withValues(alpha: 0.7),
                              ),
                              prefixIcon: const Icon(
                                Icons.email_outlined,
                                color: Color(0xFF94A3B8),
                              ),
                              filled: true,
                              fillColor: Colors.black.withValues(alpha: 0.25),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.18),
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                  color: Color(0xFF60A5FA),
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          TextField(
                            controller: _passwordController,
                            obscureText: _obscurePassword,
                            style: const TextStyle(color: Colors.white),
                            onSubmitted: (_) => _submit(),
                            decoration: InputDecoration(
                              labelText: 'Senha *',
                              labelStyle: TextStyle(
                                color: Colors.white.withValues(alpha: 0.7),
                              ),
                              prefixIcon: const Icon(
                                Icons.lock_outline,
                                color: Color(0xFF94A3B8),
                              ),
                              suffixIcon: IconButton(
                                icon: Icon(
                                  _obscurePassword
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  color: const Color(0xFF94A3B8),
                                ),
                                onPressed: () {
                                  setState(() {
                                    _obscurePassword = !_obscurePassword;
                                  });
                                },
                              ),
                              filled: true,
                              fillColor: Colors.black.withValues(alpha: 0.25),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.18),
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                  color: Color(0xFF60A5FA),
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                          if (_errorMessage != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.red.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: Colors.redAccent.withValues(
                                    alpha: 0.4,
                                  ),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _errorMessage!,
                                    style: const TextStyle(
                                      color: Color(0xFFFCA5A5),
                                      fontSize: 12.5,
                                    ),
                                  ),
                                  if (_canResendConfirmation) ...[
                                    const SizedBox(height: 6),
                                    TextButton.icon(
                                      icon: const Icon(
                                        Icons.mark_email_read_outlined,
                                        size: 16,
                                        color: Color(0xFF93C5FD),
                                      ),
                                      label: const Text(
                                        'Reenviar e-mail de confirmação',
                                        style: TextStyle(
                                          color: Color(0xFF93C5FD),
                                          fontSize: 12,
                                        ),
                                      ),
                                      onPressed: _isLoading
                                          ? null
                                          : _resendConfirmation,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                          if (_infoMessage != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.green.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: Colors.greenAccent.withValues(
                                    alpha: 0.4,
                                  ),
                                ),
                              ),
                              child: Text(
                                _infoMessage!,
                                style: const TextStyle(
                                  color: Color(0xFF86EFAC),
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          ],
                          if (!_isSignUp) ...[
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: _isLoading ? null : _resetPassword,
                                child: const Text(
                                  'Esqueci minha senha',
                                  style: TextStyle(
                                    color: Color(0xFF60A5FA),
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                            ),
                          ] else
                            const SizedBox(height: 18),
                          const SizedBox(height: 6),
                          SizedBox(
                            height: 48,
                            child: ElevatedButton(
                              onPressed: _isLoading ? null : _submit,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF3B82F6),
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: _isLoading
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(
                                      _isSignUp
                                          ? 'Cadastrar e Entrar'
                                          : 'Entrar',
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          TextButton(
                            onPressed: _isLoading
                                ? null
                                : () {
                                    setState(() {
                                      _isSignUp = !_isSignUp;
                                      _errorMessage = null;
                                      _infoMessage = null;
                                    });
                                  },
                            child: Text(
                              _isSignUp
                                  ? 'Já possui uma conta? Entrar'
                                  : 'Não tem conta? Cadastrar',
                              style: const TextStyle(
                                color: Color(0xFF93C5FD),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextButton(
                            onPressed: _isLoading
                                ? null
                                : (widget.onContinueOffline ??
                                      widget.onAuthenticated),
                            child: const Text(
                              'Continuar em Modo Offline (Sem Conta)',
                              style: TextStyle(
                                color: Color(0xFF94A3B8),
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
