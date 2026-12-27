import 'package:drift/drift.dart' as drift;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../database/app_database.dart';
import '../inbox/email_account_model.dart';
import '../inbox/oauth_token_store.dart';
import '../sync/synced_kv_bridge.dart';
import 'app_logger.dart';

/// Gerencia a **Conta Google Padrão** do aplicativo (1ª conta Gmail conectada por
/// padrão, com troca explícita em Ajustes), unificando Gmail + Google Drive +
/// Google Calendar sob a mesma identidade sem perder dados locais.
class GoogleMasterAccountService {
  GoogleMasterAccountService._();

  static const String primaryAccountIdKvKey = 'primary_google_account_id';
  static const String primaryAccountEmailKvKey = 'primary_google_account_email';

  static const String gmailModifyScope =
      'https://www.googleapis.com/auth/gmail.modify';
  static const String gmailSendScope =
      'https://www.googleapis.com/auth/gmail.send';
  static const String userEmailScope =
      'https://www.googleapis.com/auth/userinfo.email';
  static const String calendarScope =
      'https://www.googleapis.com/auth/calendar';
  static const String calendarEventsScope =
      'https://www.googleapis.com/auth/calendar.events';
  static const String calendarReadonlyScope =
      'https://www.googleapis.com/auth/calendar.readonly';
  static const String driveAppDataScope =
      'https://www.googleapis.com/auth/drive.appdata';

  /// Escopos exclusivos de e-mail para contas Gmail secundárias.
  static const List<String> gmailOnlyScopes = [
    gmailModifyScope,
    gmailSendScope,
    userEmailScope,
  ];

  /// Conjunto unificado para a Conta Google Padrão (Gmail + Drive appDataFolder + Calendário).
  static const List<String> unifiedPrimaryScopes = [
    gmailModifyScope,
    gmailSendScope,
    userEmailScope,
    calendarEventsScope,
    calendarReadonlyScope,
    driveAppDataScope,
  ];

  /// Chaves compartilhadas com [GoogleCalendarProvider] para espelhamento transparente.
  static const String calendarTokenBundleKey = 'google_calendar_oauth_tokens';
  static const String calendarConnectedEmailKey =
      'google_calendar_connected_email';
  static const String calendarAccountEmailKey = 'google_calendar_account_email';
  static const String calendarSelectedIdKey = 'google_calendar_selected_id';
  static const String calendarExplicitlyConnectedKey =
      'google_calendar_explicitly_connected';
  static const String calendarSyncTokenPrefix = 'google_calendar_synctoken_';

  static Future<void> _writeKv(AppDatabase db, String key, String value) async {
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: key,
            value: value,
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
  }

  static Future<String?> _readKv(AppDatabase db, String key) async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    final val = row?.value.trim();
    return (val == null || val.isEmpty) ? null : val;
  }

  static Future<void> _deleteKv(AppDatabase db, String key) async {
    await (db.delete(db.appKvStore)..where((t) => t.key.equals(key))).go();
  }

  /// Observa reativamente o ID da Conta Google Padrão configurada.
  static Stream<String?> watchPrimaryAccountId(AppDatabase db) {
    final query = db.select(db.appKvStore)
      ..where((t) => t.key.equals(primaryAccountIdKvKey));
    return query.watchSingleOrNull().map((row) {
      final v = row?.value.trim();
      return (v == null || v.isEmpty) ? null : v;
    });
  }

  static bool _isEligibleGmailAccount(EmailAccount acc) =>
      acc.isActive && acc.isGmailApi && acc.email.trim().isNotEmpty;

  /// Resolve a Conta Google Padrão atual. Se ainda não houver seleção explícita,
  /// elege automaticamente a **1ª conta Gmail conectada** (mais antiga por `createdAt`).
  static Future<EmailAccount?> resolvePrimaryGoogleAccount(
    AppDatabase db, {
    bool persistAutoSelection = true,
  }) async {
    final accounts = await EmailAccountsManager.loadAccounts(db);
    final gmailAccounts = accounts.where(_isEligibleGmailAccount).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    if (gmailAccounts.isEmpty) {
      return null;
    }

    final savedId = await _readKv(db, primaryAccountIdKvKey);
    if (savedId != null) {
      for (final acc in gmailAccounts) {
        if (acc.id == savedId) {
          final savedEmail = await _readKv(db, primaryAccountEmailKvKey);
          if (savedEmail != acc.email && persistAutoSelection) {
            await _writeKv(db, primaryAccountEmailKvKey, acc.email);
          }
          return acc;
        }
      }
    }

    // fallback: promove a primeira conta Gmail conectada.
    final first = gmailAccounts.first;
    if (persistAutoSelection) {
      await _writeKv(db, primaryAccountIdKvKey, first.id);
      await _writeKv(db, primaryAccountEmailKvKey, first.email);
    }
    return first;
  }

  /// Define [accountId] como a Conta Google Padrão (Gmail + Drive + Calendário).
  /// Nunca apaga eventos locais, e-mails nem mídias em cache (FAES #2 e #4).
  static Future<EmailAccount> setPrimaryGoogleAccount(
    AppDatabase db,
    String accountId, {
    OAuthTokenStore? tokenStore,
    FlutterSecureStorage? secureStorage,
  }) async {
    final accounts = await EmailAccountsManager.loadAccounts(db);
    final target = accounts.cast<EmailAccount?>().firstWhere(
      (a) => a != null && a.id == accountId && _isEligibleGmailAccount(a),
      orElse: () => null,
    );
    if (target == null) {
      throw StateError(
        'Conta Gmail ativa ($accountId) não encontrada para definir como padrão.',
      );
    }

    final previousId = await _readKv(db, primaryAccountIdKvKey);
    final previousEmail = await _readKv(db, primaryAccountEmailKvKey);
    final switchingAccount =
        (previousId != null && previousId != target.id) ||
        (previousEmail != null &&
            previousEmail.trim().toLowerCase() !=
                target.email.trim().toLowerCase());

    await db.transaction(() async {
      await _writeKv(db, primaryAccountIdKvKey, target.id);
      await _writeKv(db, primaryAccountEmailKvKey, target.email);
    });
    await SyncedKvBridge.publishKvChange(
      db,
      key: primaryAccountIdKvKey,
      value: target.id,
    );
    await SyncedKvBridge.publishKvChange(
      db,
      key: primaryAccountEmailKvKey,
      value: target.email,
    );

    final secure = secureStorage ?? const FlutterSecureStorage();
    final store = tokenStore ?? OAuthTokenStore(secureStorage: secure);

    if (switchingAccount) {
      try {
        // Limpa apenas cursores incrementais de sync do calendário anterior;
        // todos os compromissos locais continuam 100% preservados.
        final allKeys = await secure.readAll();
        for (final key in allKeys.keys.toList(growable: false)) {
          if (key.startsWith(calendarSyncTokenPrefix) ||
              key == calendarSelectedIdKey) {
            await secure.delete(key: key);
          }
        }
      } catch (e, st) {
        AppLogger.warning(
          'Falha não-bloqueante ao redefinir tokens incrementais de calendário na troca de conta padrão',
          e,
          st,
        );
      }
    }

    final bundle = await store.readTokenBundle(target.id);
    if (bundle != null && bundle.accessToken.isNotEmpty) {
      await mirrorPrimaryBundleToCalendarIfPermitted(
        account: target,
        bundle: bundle,
        tokenStore: store,
        secureStorage: secure,
      );
    }

    return target;
  }

  /// Quando uma conta Gmail é excluída, promove automaticamente a próxima Gmail
  /// mais antiga sem apagar dados locais.
  static Future<EmailAccount?> handleAccountRemoved(
    AppDatabase db,
    String removedAccountId, {
    OAuthTokenStore? tokenStore,
    FlutterSecureStorage? secureStorage,
  }) async {
    final currentPrimaryId = await _readKv(db, primaryAccountIdKvKey);
    if (currentPrimaryId != removedAccountId) {
      return resolvePrimaryGoogleAccount(db);
    }

    final nextPrimary = await resolvePrimaryGoogleAccount(
      db,
      persistAutoSelection: false,
    );
    if (nextPrimary == null || nextPrimary.id == removedAccountId) {
      await _deleteKv(db, primaryAccountIdKvKey);
      await _deleteKv(db, primaryAccountEmailKvKey);
      return null;
    }

    return setPrimaryGoogleAccount(
      db,
      nextPrimary.id,
      tokenStore: tokenStore,
      secureStorage: secureStorage,
    );
  }

  /// Espelha um bundle OAuth da conta Google padrão para o provedor do Google Calendar
  /// quando o bundle contiver escopos de calendário.
  static Future<void> mirrorPrimaryBundleToCalendarIfPermitted({
    required EmailAccount account,
    required OAuthTokenBundle bundle,
    OAuthTokenStore? tokenStore,
    FlutterSecureStorage? secureStorage,
  }) async {
    final hasCalScope = bundle.scopes.any(
      (s) =>
          s == calendarScope ||
          s == calendarEventsScope ||
          s == calendarReadonlyScope,
    );
    if (!hasCalScope) return;

    final secure = secureStorage ?? const FlutterSecureStorage();
    final store = tokenStore ?? OAuthTokenStore(secureStorage: secure);

    await store.saveNamedTokenBundle(calendarTokenBundleKey, bundle);
    await secure.write(key: calendarConnectedEmailKey, value: account.email);
    await secure.write(key: calendarAccountEmailKey, value: account.email);
    await secure.write(key: calendarExplicitlyConnectedKey, value: 'true');
  }

  static bool bundleCoversScopes(
    OAuthTokenBundle? bundle,
    Iterable<String> requiredScopes,
  ) {
    if (bundle == null || bundle.accessToken.isEmpty) return false;
    for (final req in requiredScopes) {
      if (!bundle.scopes.contains(req)) {
        return false;
      }
    }
    return true;
  }
}
