import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/sync/crypto/e2ee_service.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_crypto.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/crypto/web_key_persistence.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/settings_screen.dart';
import 'package:ministerio_pessoal/ui/widgets/e2ee_setup_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    RecoveryKeyStore.resetForTesting();
  });

  Future<void> pumpUntilCondition(
    WidgetTester tester,
    bool Function() predicate, {
    int maxSteps = 100,
  }) async {
    for (var i = 0; i < maxSteps; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 25));
      if (predicate()) return;
    }
  }

  testWidgets(
    'E2eeSetupDialog exibe tabs, gera 24 palavras e valida checkbox',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = AppRepository(db);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            repositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(
            home: Scaffold(body: E2eeSetupDialog(userId: 'test-user-dialog')),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Criptografia Ponta a Ponta (E2EE)'), findsOneWidget);
      expect(find.text('Novo Cofre'), findsOneWidget);
      expect(find.text('Restaurar com Frase'), findsOneWidget);
      expect(find.text('Ativar Criptografia E2EE'), findsOneWidget);

      // O botão deve estar inicialmente desabilitado porque a checkbox não foi marcada
      final buttonFinder = find.widgetWithText(
        ElevatedButton,
        'Ativar Criptografia E2EE',
      );
      ElevatedButton button = tester.widget(buttonFinder);
      expect(button.onPressed, isNull);

      // Toca na checkbox
      final checkboxTileFinder = find.byType(CheckboxListTile);
      expect(checkboxTileFinder, findsOneWidget);
      await tester.tap(checkboxTileFinder);
      await tester.pumpAndSettle();

      button = tester.widget(buttonFinder);
      expect(button.onPressed, isNotNull);

      // Troca para a aba de restauração
      await tester.tap(find.text('Restaurar com Frase'));
      await tester.pumpAndSettle();

      expect(find.text('0 / 24 palavras'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField),
        'palavra1 palavra2 palavra3',
      );
      await tester.pumpAndSettle();
      expect(find.text('3 / 24 palavras'), findsOneWidget);

      await db.close();
    },
  );

  testWidgets('E2eeViewPhraseDialog exibe 24 palavras e botão de copiar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const phrase =
        'abaixar abelha abismo abrigo abrir absinto abutre acalmar acampamento acampar acatar aceitar acenar aceno acerto acesso acolher acordo acossar acudir acusar adaptar adega adeus';

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: E2eeViewPhraseDialog(phrase: phrase)),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Frase de Recuperação E2EE'), findsOneWidget);
    expect(find.text('abaixar'), findsOneWidget);

    // Rola para encontrar as últimas palavras se necessário
    await tester.scrollUntilVisible(find.text('adeus'), 100);
    expect(find.text('adeus'), findsOneWidget);
    expect(find.text('Copiar'), findsOneWidget);
    expect(find.text('Fechar'), findsOneWidget);
  });

  testWidgets(
    'E2eeSetupDialog Web exibe persistência automática sem toggle ou campos de criação de PIN',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = AppRepository(db);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            repositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: E2eeSetupDialog(
                userId: 'web-user',
                showWebPersistenceInfoOverride: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Persistência Automática neste Navegador (PWA)'),
        findsOneWidget,
      );
      expect(
        find.text('Proteger navegador com PIN rápido ao recarregar'),
        findsNothing,
      );
      expect(find.byType(Switch), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await db.close();
    },
  );

  testWidgets(
    'WebPinUnlockDialog rejeita PIN inválido fail-closed e converte navegador para persistência automática por padrão',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = AppRepository(db);
      final webAdapter = MemoryWebKeyPersistenceAdapter(
        pinWrapper: const WebPinKeyWrapper(iterations: 2000),
      );
      final keyStore = RecoveryKeyStore(webPersistence: webAdapter);
      final e2ee = E2eeService(db: db, keyStore: keyStore);
      final phrase = RecoveryCrypto.createPhrase();

      await tester.runAsync(() async {
        await keyStore.install(
          owner: 'web-pin-owner',
          phrase: phrase,
          confirmation: phrase,
          webUnlockPin: '998877',
        );
        await keyStore.lockWebSession('web-pin-owner');
        expect(await e2ee.isWebPinLocked('web-pin-owner'), isTrue);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            repositoryProvider.overrideWithValue(repo),
            e2eeServiceProvider.overrideWithValue(e2ee),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: ElevatedButton(
                  onPressed: () =>
                      WebPinUnlockDialog.show(ctx, userId: 'web-pin-owner'),
                  child: const Text('Abrir PIN'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Abrir PIN'));
      await tester.pumpAndSettle();

      // Checkbox de remover PIN deve iniciar marcada por padrão
      final checkbox = tester.widget<CheckboxListTile>(
        find.byType(CheckboxListTile),
      );
      expect(checkbox.value, isTrue);

      // Tentativa com PIN incorreto mantém cofre bloqueado
      await tester.enterText(find.byType(TextField), 'errado');
      await tester.tap(find.text('Desbloquear'));
      await tester.pump();
      await pumpUntilCondition(
        tester,
        () => find
            .text('PIN incorreto para desbloquear o cofre E2EE.')
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.text('PIN incorreto para desbloquear o cofre E2EE.'),
        findsOneWidget,
      );
      await tester.runAsync(() async {
        expect(await e2ee.isWebPinLocked('web-pin-owner'), isTrue);
      });

      // Tentativa com PIN correto desbloqueia e converte para persistentBrowser
      await tester.enterText(find.byType(TextField), '998877');
      await tester.tap(find.text('Desbloquear'));
      await tester.pump();
      await pumpUntilCondition(
        tester,
        () => find.byType(WebPinUnlockDialog).evaluate().isEmpty,
      );
      await tester.pump(const Duration(milliseconds: 50));

      await tester.runAsync(() async {
        expect(
          await e2ee.getWebUnlockMode('web-pin-owner'),
          WebKeyUnlockMode.persistentBrowser,
        );
        RecoveryKeyStore.resetForTesting();
        final afterReload = RecoveryKeyStore(webPersistence: webAdapter);
        expect(await afterReload.isWebPinLocked('web-pin-owner'), isFalse);
        expect(await afterReload.load('web-pin-owner'), isNotNull);
      });

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(db.close);
    },
  );

  testWidgets(
    'SettingsScreen permite remover PIN legado de sessão já desbloqueada sem redigitar 24 palavras',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await db
          .into(db.appKvStore)
          .insert(
            AppKvStoreCompanion.insert(
              key: 'last_silent_backup_timestamp',
              value: DateTime.now().toIso8601String(),
            ),
          );
      final repo = AppRepository(db);
      final webAdapter = MemoryWebKeyPersistenceAdapter(
        pinWrapper: const WebPinKeyWrapper(iterations: 2000),
      );
      final keyStore = RecoveryKeyStore(webPersistence: webAdapter);
      final e2ee = E2eeService(db: db, keyStore: keyStore);
      final phrase = RecoveryCrypto.createPhrase();

      await tester.runAsync(() async {
        await keyStore.install(
          owner: 'local_user',
          phrase: phrase,
          confirmation: phrase,
          webUnlockPin: '112233',
        );
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            repositoryProvider.overrideWithValue(repo),
            e2eeServiceProvider.overrideWithValue(e2ee),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.scrollUntilVisible(
        find.text('Conta e Sincronização (Supabase)'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Conta e Sincronização (Supabase)'));
      await tester.pumpAndSettle();

      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();

      final removePinBtn = find.text(
        'Manter Desbloqueado na PWA (Remover PIN)',
      );
      expect(removePinBtn, findsOneWidget);
      await tester.scrollUntilVisible(
        removePinBtn,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(removePinBtn);
      await tester.tap(removePinBtn);
      await tester.pump();
      await pumpUntilCondition(tester, () => removePinBtn.evaluate().isEmpty);
      await tester.pump(const Duration(milliseconds: 50));

      await tester.runAsync(() async {
        expect(
          await e2ee.getWebUnlockMode('local_user'),
          WebKeyUnlockMode.persistentBrowser,
        );
        RecoveryKeyStore.resetForTesting();
        final afterReload = RecoveryKeyStore(webPersistence: webAdapter);
        expect(await afterReload.isWebPinLocked('local_user'), isFalse);
        expect(await afterReload.load('local_user'), isNotNull);
      });

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await db.close();
    },
  );
}
