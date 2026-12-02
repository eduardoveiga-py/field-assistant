import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/google_master_account_service.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/inbox/email_account_model.dart';
import 'package:ministerio_pessoal/inbox/oauth_token_store.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/supabase_keepalive_service.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    RecoveryKeyStore.resetForTesting();
  });

  testWidgets(
    'Ajustes exibe Conta Google Padrão, permite trocar sem perder dados e controla proteção anti-pausa do Supabase',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = AppRepository(db);

      final t0 = DateTime.utc(2026, 5, 1, 9, 0);
      final gm1 = EmailAccount(
        id: 'gm_1',
        name: 'Gmail Principal',
        email: 'principal@gmail.com',
        providerType: EmailProviderType.google,
        incomingHost: 'gmail.googleapis.com',
        incomingPort: 443,
        incomingProtocol: 'gmail_api',
        outgoingHost: 'gmail.googleapis.com',
        outgoingPort: 443,
        outgoingSecurity: 'ssl',
        outgoingProtocol: 'gmail_api',
        username: 'principal@gmail.com',
        createdAt: t0,
      );
      final gm2 = EmailAccount(
        id: 'gm_2',
        name: 'Gmail Secundário',
        email: 'secundario@gmail.com',
        providerType: EmailProviderType.google,
        incomingHost: 'gmail.googleapis.com',
        incomingPort: 443,
        incomingProtocol: 'gmail_api',
        outgoingHost: 'gmail.googleapis.com',
        outgoingPort: 443,
        outgoingSecurity: 'ssl',
        outgoingProtocol: 'gmail_api',
        username: 'secundario@gmail.com',
        createdAt: t0.add(const Duration(days: 1)),
      );
      await EmailAccountsManager.saveAccount(db, gm1);
      await EmailAccountsManager.saveAccount(db, gm2);
      await const OAuthTokenStore().saveTokenBundle(
        gm2.id,
        OAuthTokenBundle(
          accessToken: 'tok-gm2',
          expiresAt: DateTime.utc(2027, 1, 1),
          scopes: GoogleMasterAccountService.unifiedPrimaryScopes,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            repositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Rola até Contas de E-mail e expande o painel
      await tester.scrollUntilVisible(
        find.text('Multi-contas de E-mail (Google, Hotmail, JWPUB)'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(
        find.text('Multi-contas de E-mail (Google, Hotmail, JWPUB)'),
      );
      await tester.tap(
        find.text('Multi-contas de E-mail (Google, Hotmail, JWPUB)'),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('primary_google_account_banner')),
      );
      expect(
        find.byKey(const ValueKey('primary_google_account_banner')),
        findsOneWidget,
      );
      expect(
        find.textContaining('Conta Google Padrão: principal@gmail.com'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('primary_google_badge_gm_1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('set_primary_google_gm_2')),
        findsOneWidget,
      );

      // Troca Conta Google Padrão para gm_2
      await tester.ensureVisible(
        find.byKey(const ValueKey('set_primary_google_gm_2')),
      );
      await tester.tap(find.byKey(const ValueKey('set_primary_google_gm_2')));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('primary_google_badge_gm_2')),
        findsOneWidget,
      );

      // Rola até o painel de proteção anti-pausa do Supabase
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('supabase_keepalive_panel')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('supabase_keepalive_panel')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('supabase_keepalive_panel')),
        findsOneWidget,
      );

      // Desativa e reativa o toggle Keep-Alive
      await tester.ensureVisible(
        find.byKey(const ValueKey('supabase_keepalive_switch')),
      );
      await tester.tap(find.byKey(const ValueKey('supabase_keepalive_switch')));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();
      expect(await SupabaseKeepaliveService.isEnabled(db), isFalse);

      await tester.tap(find.byKey(const ValueKey('supabase_keepalive_switch')));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();
      expect(await SupabaseKeepaliveService.isEnabled(db), isTrue);

      // Ping manual em ambiente offline exibe feedback explícito (zero falha silenciosa)
      await tester.ensureVisible(
        find.byKey(const ValueKey('supabase_keepalive_ping_btn')),
      );
      await tester.tap(
        find.byKey(const ValueKey('supabase_keepalive_ping_btn')),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('offline'), findsAtLeastNWidgets(1));

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
