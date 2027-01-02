import '../core/app_logger.dart';
import '../core/google_master_account_service.dart';
import '../database/app_database.dart';
import '../inbox/email_account_model.dart';
import '../inbox/gmail_oauth_service.dart';
import '../inbox/oauth_token_store.dart';

/// Estado consolidado de autenticação Google (Gmail + Drive appData + Agenda).
class GoogleAuthUnifiedStatus {
  final bool hasPrimaryAccount;
  final String? email;
  final bool hasGmailScope;
  final bool hasDriveScope;
  final bool hasCalendarScope;
  final bool tokenExpired;
  final bool needsReconnect;
  final String message;

  const GoogleAuthUnifiedStatus({
    required this.hasPrimaryAccount,
    this.email,
    required this.hasGmailScope,
    required this.hasDriveScope,
    required this.hasCalendarScope,
    required this.tokenExpired,
    required this.needsReconnect,
    required this.message,
  });

  bool get allReady =>
      hasPrimaryAccount &&
      hasGmailScope &&
      hasDriveScope &&
      hasCalendarScope &&
      !tokenExpired;
}

/// Coordenador único de autenticação Google para Gmail, Drive (`drive.appdata`)
/// e Google Agenda (`calendar.events` / `calendar.readonly`).
///
/// ## Limites reais por plataforma (Google OAuth / ADR-016)
/// - **Web/PWA (GIS):** access tokens expiram em ~1 hora e o Google **não** entrega
///   `refresh_token` durável no cliente sem backend OAuth confidencial. A renovação
///   silenciosa usa a sessão Google / FedCM (`attemptLightweightAuthentication`).
///   Safari/ITP pode expirar cookies periodicamente; quando isso ocorre, mostramos
///   um único aviso acionável em vez de disparar login no meio de abrir um arquivo.
/// - **iOS (incl. LiveContainer) e Android:** `google_sign_in` v7 mantém sessão
///   nativa em Keychain/CredentialManager com renovação silenciosa. Se revogado
///   ou container resetado, um único toque restaura os 3 serviços juntos.
/// - **Desktop (Windows/Linux/macOS):** guarded via `supportsAuthenticate()`.
class GoogleAuthCoordinator {
  GoogleAuthCoordinator._();

  static bool _promptedThisSession = false;
  static Future<bool>? _inFlightWarmUp;

  static bool get hasPromptedThisSession => _promptedThisSession;

  static void resetSessionGuardForTesting() {
    _promptedThisSession = false;
    _inFlightWarmUp = null;
  }

  static void markPromptedThisSession() {
    _promptedThisSession = true;
  }

  static bool hasCalendarScopeInBundle(OAuthTokenBundle? bundle) {
    if (bundle == null || bundle.accessToken.isEmpty) return false;
    return bundle.scopes.any(
      (s) =>
          s == GoogleMasterAccountService.calendarScope ||
          s == GoogleMasterAccountService.calendarEventsScope ||
          s == GoogleMasterAccountService.calendarReadonlyScope,
    );
  }

  static bool hasDriveScopeInBundle(OAuthTokenBundle? bundle) =>
      GoogleMasterAccountService.bundleCoversScopes(bundle, const [
        GoogleMasterAccountService.driveAppDataScope,
      ]);

  static bool hasGmailScopesInBundle(OAuthTokenBundle? bundle) =>
      GoogleMasterAccountService.bundleCoversScopes(
        bundle,
        GoogleMasterAccountService.gmailOnlyScopes,
      );

  /// Avalia o estado local real dos 3 serviços sem disparar popup.
  static Future<GoogleAuthUnifiedStatus> inspectStatus(
    AppDatabase db, {
    OAuthTokenStore tokenStore = const OAuthTokenStore(),
  }) async {
    final primary =
        await GoogleMasterAccountService.resolvePrimaryGoogleAccount(
          db,
          persistAutoSelection: false,
        );
    if (primary == null) {
      return const GoogleAuthUnifiedStatus(
        hasPrimaryAccount: false,
        hasGmailScope: false,
        hasDriveScope: false,
        hasCalendarScope: false,
        tokenExpired: false,
        needsReconnect: true,
        message: 'Nenhuma conta Google conectada neste aparelho. Conecte em Ajustes → Google para anexos do Drive e Agenda.',
      );
    }

    final bundle = await tokenStore.readTokenBundle(primary.id);
    final hasGmail = hasGmailScopesInBundle(bundle);
    final hasDrive = hasDriveScopeInBundle(bundle);
    final hasCal = hasCalendarScopeInBundle(bundle);
    final expired = bundle == null || bundle.isExpired;
    final missing = <String>[
      if (!hasGmail) 'Gmail',
      if (!hasDrive) 'Google Drive',
      if (!hasCal) 'Google Agenda',
    ];
    final needsReconnect = missing.isNotEmpty || expired;
    final msg = !needsReconnect
        ? 'Google conectado (${primary.email}): Gmail, Drive e Agenda prontos.'
        : (missing.isNotEmpty
              ? 'Autorização pendente (${missing.join(', ')}) em ${primary.email}. Reconecte em um toque.'
              : 'Sessão Google expirada em ${primary.email}. Reconecte em um toque para baixar anexos e sincronizar a agenda.');
    return GoogleAuthUnifiedStatus(
      hasPrimaryAccount: true,
      email: primary.email,
      hasGmailScope: hasGmail,
      hasDriveScope: hasDrive,
      hasCalendarScope: hasCal,
      tokenExpired: expired,
      needsReconnect: needsReconnect,
      message: msg,
    );
  }

  /// Warm-up single-flight na SplashScreen (silencioso, nunca abre popup repetido).
  static Future<bool> warmUpAllOnSplash(
    AppDatabase db, {
    required GmailOAuthService gmailService,
    required bool includeCalendar,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final running = _inFlightWarmUp;
    if (running != null) return running;

    final future = _runWarmUp(
      db,
      gmailService: gmailService,
      includeCalendar: includeCalendar,
    ).timeout(timeout, onTimeout: () => false);
    _inFlightWarmUp = future;
    try {
      return await future;
    } finally {
      _inFlightWarmUp = null;
    }
  }

  static Future<bool> _runWarmUp(
    AppDatabase db, {
    required GmailOAuthService gmailService,
    required bool includeCalendar,
  }) async {
    try {
      final accounts = await EmailAccountsManager.loadAccounts(db);
      final gmailTargets = accounts
          .where((a) => a.isActive && a.isGmailApi && a.email.trim().isNotEmpty)
          .map((a) => (id: a.id, email: a.email))
          .toList();
      final primary =
          await GoogleMasterAccountService.resolvePrimaryGoogleAccount(
            db,
            persistAutoSelection: false,
          );
      if (gmailTargets.isEmpty && !includeCalendar) {
        return false;
      }
      return await gmailService.warmUpSessionOnSplash(
        gmailAccounts: gmailTargets,
        includeCalendar: includeCalendar,
        includeDrive: primary != null,
        primaryAccountId: primary?.id,
      );
    } catch (e, st) {
      AppLogger.debug('Falha no warm-up Google unificado: $e', st);
      return false;
    }
  }

  /// Reconecta em um único consentimento cobrindo Gmail + Drive (`drive.appdata`) + Agenda.
  static Future<GmailAuthResult?> reconnectUnified(
    AppDatabase db, {
    GmailOAuthService? gmailService,
    OAuthTokenStore tokenStore = const OAuthTokenStore(),
    EmailAccount? targetAccount,
  }) async {
    final svc = gmailService ?? GmailOAuthService();
    final primary =
        targetAccount ??
        await GoogleMasterAccountService.resolvePrimaryGoogleAccount(
          db,
          persistAutoSelection: false,
        );
    final prevBundle = primary != null
        ? await tokenStore.readTokenBundle(primary.id)
        : null;
    _promptedThisSession = true;
    final res = await svc.authenticateUser(
      scopes: GoogleMasterAccountService.unifiedPrimaryScopes,
      clearCachedAccessToken: prevBundle?.accessToken,
    );
    if (res == null) return null;

    final accounts = await EmailAccountsManager.loadAccounts(db);
    final normEmail = res.email.trim().toLowerCase();
    final existing = accounts
        .where(
          (a) =>
              a.incomingProtocol == 'gmail_api' &&
              (a.email.trim().toLowerCase() == normEmail ||
                  a.username.trim().toLowerCase() == normEmail),
        )
        .firstOrNull;
    final account =
        existing ??
        EmailAccount(
          id: primary?.id ?? normEmail,
          name: res.displayName?.isNotEmpty == true
              ? 'Gmail (${res.displayName})'
              : res.email,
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
          createdAt: DateTime.now(),
        );
    await EmailAccountsManager.saveAccount(db, account);
    await tokenStore.saveTokenBundle(account.id, res.tokenBundle);
    await GoogleMasterAccountService.setPrimaryGoogleAccount(
      db,
      account.id,
      tokenStore: tokenStore,
    );
    await GoogleMasterAccountService.mirrorPrimaryBundleToCalendarIfPermitted(
      account: account,
      bundle: res.tokenBundle,
      tokenStore: tokenStore,
    );
    return res;
  }
}
