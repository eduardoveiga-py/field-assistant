import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/google_master_account_service.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/inbox/email_account_model.dart';
import 'package:ministerio_pessoal/inbox/oauth_token_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  EmailAccount makeGmail({
    required String id,
    required String email,
    required DateTime createdAt,
    bool isActive = true,
  }) {
    return EmailAccount(
      id: id,
      name: 'Gmail ($email)',
      email: email,
      providerType: EmailProviderType.google,
      incomingHost: 'gmail.googleapis.com',
      incomingPort: 443,
      incomingProtocol: 'gmail_api',
      outgoingHost: 'gmail.googleapis.com',
      outgoingPort: 443,
      outgoingSecurity: 'ssl',
      outgoingProtocol: 'gmail_api',
      username: email,
      isActive: isActive,
      createdAt: createdAt,
    );
  }

  EmailAccount makeHotmail({
    required String id,
    required String email,
    required DateTime createdAt,
  }) {
    return EmailAccount(
      id: id,
      name: 'Hotmail ($email)',
      email: email,
      providerType: EmailProviderType.hotmail,
      incomingHost: 'graph.microsoft.com',
      incomingPort: 443,
      incomingProtocol: 'microsoft_graph',
      outgoingHost: 'graph.microsoft.com',
      outgoingPort: 443,
      outgoingSecurity: 'ssl',
      outgoingProtocol: 'microsoft_graph',
      username: email,
      createdAt: createdAt,
    );
  }

  test('elege automaticamente a primeira conta Gmail conectada ignorando Hotmail e inativas', () async {
    final t0 = DateTime.utc(2026, 1, 1, 10, 0);
    await EmailAccountsManager.saveAccount(
      db,
      makeHotmail(id: 'hm_1', email: 'user@hotmail.com', createdAt: t0),
    );
    await EmailAccountsManager.saveAccount(
      db,
      makeGmail(
        id: 'gm_inactive',
        email: 'old_disabled@gmail.com',
        createdAt: t0.add(const Duration(minutes: 1)),
        isActive: false,
      ),
    );
    await EmailAccountsManager.saveAccount(
      db,
      makeGmail(
        id: 'gm_second',
        email: 'second@gmail.com',
        createdAt: t0.add(const Duration(hours: 2)),
      ),
    );
    await EmailAccountsManager.saveAccount(
      db,
      makeGmail(
        id: 'gm_first',
        email: 'first@gmail.com',
        createdAt: t0.add(const Duration(hours: 1)),
      ),
    );

    final resolved =
        await GoogleMasterAccountService.resolvePrimaryGoogleAccount(db);
    expect(resolved, isNotNull);
    expect(resolved!.id, 'gm_first');
    expect(resolved.email, 'first@gmail.com');

    final kvRow =
        await (db.select(db.appKvStore)..where(
              (t) => t.key.equals(
                GoogleMasterAccountService.primaryAccountIdKvKey,
              ),
            ))
            .getSingleOrNull();
    expect(kvRow?.value, 'gm_first');
  });

  test('troca de Conta Google Padrão preserva compromissos locais, limpa syncTokens antigos e espelha token do calendário', () async {
    final t0 = DateTime.utc(2026, 2, 1, 8, 0);
    final gm1 = makeGmail(id: 'gm_1', email: 'um@gmail.com', createdAt: t0);
    final gm2 = makeGmail(
      id: 'gm_2',
      email: 'dois@gmail.com',
      createdAt: t0.add(const Duration(days: 1)),
    );
    await EmailAccountsManager.saveAccount(db, gm1);
    await EmailAccountsManager.saveAccount(db, gm2);

    final now = DateTime.utc(2026, 3, 1, 14, 0);
    await db
        .into(db.appointments)
        .insert(
          AppointmentsCompanion.insert(
            id: 'appt_keep',
            title: 'Estudo Bíblico Presencial',
            startTime: now,
            endTime: now.add(const Duration(hours: 1)),
            createdAt: now,
            updatedAt: now,
          ),
        );

    const secure = FlutterSecureStorage();
    const tokenStore = OAuthTokenStore(secureStorage: secure);
    await secure.write(
      key: '${GoogleMasterAccountService.calendarSyncTokenPrefix}primary',
      value: 'old_sync_token',
    );
    await secure.write(
      key: GoogleMasterAccountService.calendarSelectedIdKey,
      value: 'old_cal_id',
    );

    final gm2Bundle = OAuthTokenBundle(
      accessToken: 'gm2-access-token',
      refreshToken: 'gm2-refresh-token',
      expiresAt: DateTime.utc(2027, 1, 1),
      scopes: GoogleMasterAccountService.unifiedPrimaryScopes,
    );
    await tokenStore.saveTokenBundle(gm2.id, gm2Bundle);

    // Elege a primeira primeiro
    await GoogleMasterAccountService.resolvePrimaryGoogleAccount(db);

    // Troca explícita para gm2
    final switched = await GoogleMasterAccountService.setPrimaryGoogleAccount(
      db,
      gm2.id,
      tokenStore: tokenStore,
      secureStorage: secure,
    );
    expect(switched.id, gm2.id);

    // Dados locais intactos
    final localAppts = await db.select(db.appointments).get();
    expect(localAppts.length, 1);
    expect(localAppts.first.id, 'appt_keep');

    // SyncToken antigo removido para evitar mistura de cursores entre contas
    expect(
      await secure.read(
        key: '${GoogleMasterAccountService.calendarSyncTokenPrefix}primary',
      ),
      isNull,
    );
    expect(
      await secure.read(key: GoogleMasterAccountService.calendarSelectedIdKey),
      isNull,
    );

    // Espelhamento para GoogleCalendarProvider realizado
    final calEmail = await secure.read(
      key: GoogleMasterAccountService.calendarConnectedEmailKey,
    );
    expect(calEmail, 'dois@gmail.com');

    final mirroredBundle = await tokenStore.readNamedTokenBundle(
      GoogleMasterAccountService.calendarTokenBundleKey,
    );
    expect(mirroredBundle, isNotNull);
    expect(mirroredBundle!.accessToken, 'gm2-access-token');
  });

  test('remover a Conta Google Padrão promove automaticamente a próxima Gmail e desconectar secundária mantém a padrão', () async {
    final t0 = DateTime.utc(2026, 4, 1);
    final gm1 = makeGmail(id: 'gm_1', email: 'um@gmail.com', createdAt: t0);
    final gm2 = makeGmail(
      id: 'gm_2',
      email: 'dois@gmail.com',
      createdAt: t0.add(const Duration(hours: 1)),
    );
    await EmailAccountsManager.saveAccount(db, gm1);
    await EmailAccountsManager.saveAccount(db, gm2);

    expect(
      (await GoogleMasterAccountService.resolvePrimaryGoogleAccount(db))?.id,
      'gm_1',
    );

    // Deletar gm_2 não muda gm_1
    await EmailAccountsManager.deleteAccount(db, gm2.id);
    expect(
      (await GoogleMasterAccountService.resolvePrimaryGoogleAccount(db))?.id,
      'gm_1',
    );

    // Re-adiciona gm_2 e remove gm_1 via EmailAccountsManager
    await EmailAccountsManager.saveAccount(db, gm2);
    await EmailAccountsManager.deleteAccount(db, gm1.id);
    final afterDelete =
        await GoogleMasterAccountService.resolvePrimaryGoogleAccount(db);
    expect(afterDelete?.id, 'gm_2');
  });

  test('bundleCoversScopes valida token e todos os escopos exigidos', () {
    final full = OAuthTokenBundle(
      accessToken: 'abc',
      expiresAt: DateTime.utc(2027, 1, 1),
      scopes: GoogleMasterAccountService.unifiedPrimaryScopes,
    );
    final mailOnly = OAuthTokenBundle(
      accessToken: 'abc',
      expiresAt: DateTime.utc(2027, 1, 1),
      scopes: GoogleMasterAccountService.gmailOnlyScopes,
    );
    final emptyToken = OAuthTokenBundle(
      accessToken: '',
      expiresAt: DateTime.utc(2027, 1, 1),
      scopes: const [GoogleMasterAccountService.driveAppDataScope],
    );

    expect(
      GoogleMasterAccountService.bundleCoversScopes(full, const [
        GoogleMasterAccountService.driveAppDataScope,
        GoogleMasterAccountService.calendarEventsScope,
      ]),
      isTrue,
    );
    expect(
      GoogleMasterAccountService.bundleCoversScopes(mailOnly, const [
        GoogleMasterAccountService.driveAppDataScope,
      ]),
      isFalse,
    );
    expect(
      GoogleMasterAccountService.bundleCoversScopes(emptyToken, const [
        GoogleMasterAccountService.driveAppDataScope,
      ]),
      isFalse,
    );
  });
}
