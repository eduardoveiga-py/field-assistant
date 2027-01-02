import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/google_master_account_service.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/google/google_auth_coordinator.dart';
import 'package:ministerio_pessoal/inbox/email_account_model.dart';
import 'package:ministerio_pessoal/inbox/gmail_oauth_service.dart';
import 'package:ministerio_pessoal/inbox/oauth_token_store.dart';

class _FakeGmailOAuthService extends GmailOAuthService {
  int authCalls = 0;
  int warmUpCalls = 0;
  List<String>? lastRequestedScopes;
  bool lastIncludeDrive = false;
  bool lastIncludeCalendar = false;

  @override
  Future<GmailAuthResult?> authenticateUser({
    List<String>? scopes,
    String? clearCachedAccessToken,
  }) async {
    authCalls++;
    lastRequestedScopes = scopes;
    return GmailAuthResult(
      email: 'pioneiro@gmail.com',
      displayName: 'Pioneiro',
      tokenBundle: OAuthTokenBundle(
        accessToken: 'tok-unified-1',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        scopes: scopes ?? const [],
      ),
    );
  }

  @override
  Future<bool> warmUpSessionOnSplash({
    required List<({String id, String email})> gmailAccounts,
    bool includeCalendar = false,
    bool includeDrive = false,
    String? primaryAccountId,
  }) async {
    warmUpCalls++;
    lastIncludeDrive = includeDrive;
    lastIncludeCalendar = includeCalendar;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GoogleAuthCoordinator', () {
    late AppDatabase db;
    late OAuthTokenStore tokenStore;

    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
      GoogleAuthCoordinator.resetSessionGuardForTesting();
      db = AppDatabase.forTesting(NativeDatabase.memory());
      tokenStore = const OAuthTokenStore();
    });

    tearDown(() async {
      await db.close();
    });

    test('inspectStatus reports disconnected, missing Drive scope, and all-ready states accurately', () async {
      final disconnected = await GoogleAuthCoordinator.inspectStatus(
        db,
        tokenStore: tokenStore,
      );
      expect(disconnected.hasPrimaryAccount, isFalse);
      expect(disconnected.needsReconnect, isTrue);

      final acc = EmailAccount(
        id: 'g-1',
        name: 'Gmail',
        email: 'pioneiro@gmail.com',
        providerType: EmailProviderType.google,
        incomingHost: 'gmail.googleapis.com',
        incomingPort: 443,
        incomingProtocol: 'gmail_api',
        outgoingHost: 'gmail.googleapis.com',
        outgoingPort: 443,
        outgoingSecurity: 'ssl',
        outgoingProtocol: 'gmail_api',
        username: 'pioneiro@gmail.com',
        createdAt: DateTime.utc(2026, 1, 1),
      );
      await EmailAccountsManager.saveAccount(db, acc);
      await tokenStore.saveTokenBundle(
        acc.id,
        OAuthTokenBundle(
          accessToken: 'tok-only-mail',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
          scopes: GoogleMasterAccountService.gmailOnlyScopes,
        ),
      );

      final partial = await GoogleAuthCoordinator.inspectStatus(
        db,
        tokenStore: tokenStore,
      );
      expect(partial.hasPrimaryAccount, isTrue);
      expect(partial.hasGmailScope, isTrue);
      expect(partial.hasDriveScope, isFalse);
      expect(partial.hasCalendarScope, isFalse);
      expect(partial.needsReconnect, isTrue);
      expect(partial.message, contains('Google Drive'));

      // Now save unifiedPrimaryScopes (note: does NOT include .../auth/calendar)
      await tokenStore.saveTokenBundle(
        acc.id,
        OAuthTokenBundle(
          accessToken: 'tok-all',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
          scopes: GoogleMasterAccountService.unifiedPrimaryScopes,
        ),
      );
      final ready = await GoogleAuthCoordinator.inspectStatus(
        db,
        tokenStore: tokenStore,
      );
      expect(ready.allReady, isTrue);
      expect(ready.hasDriveScope, isTrue);
      expect(ready.hasCalendarScope, isTrue);
      expect(ready.needsReconnect, isFalse);
    });

    test('reconnectUnified asks unifiedPrimaryScopes once (including drive.appdata) and mirrors Calendar', () async {
      final fake = _FakeGmailOAuthService();
      final res = await GoogleAuthCoordinator.reconnectUnified(
        db,
        gmailService: fake,
        tokenStore: tokenStore,
      );
      expect(res, isNotNull);
      expect(fake.authCalls, 1);
      expect(
        fake.lastRequestedScopes,
        contains(GoogleMasterAccountService.driveAppDataScope),
      );
      expect(
        fake.lastRequestedScopes,
        contains(GoogleMasterAccountService.calendarEventsScope),
      );
      expect(GoogleAuthCoordinator.hasPromptedThisSession, isTrue);

      final calBundle = await tokenStore.readNamedTokenBundle(
        GoogleMasterAccountService.calendarTokenBundleKey,
      );
      expect(calBundle, isNotNull);
      expect(calBundle!.accessToken, 'tok-unified-1');

      // warmUpAllOnSplash runs silently with Drive + Calendar flags
      final ok = await GoogleAuthCoordinator.warmUpAllOnSplash(
        db,
        gmailService: fake,
        includeCalendar: true,
      );
      expect(ok, isTrue);
      expect(fake.warmUpCalls, 1);
      expect(fake.lastIncludeDrive, isTrue);
      expect(fake.lastIncludeCalendar, isTrue);
    });
  });
}
