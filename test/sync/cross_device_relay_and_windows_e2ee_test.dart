import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:eas_client/eas_client.dart' as eas;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/bible/nwt_bible_service.dart';
import 'package:ministerio_pessoal/core/biometric_auth_service.dart';
import 'package:ministerio_pessoal/core/spellcheck/pt_br_spellcheck_service.dart';
import 'package:ministerio_pessoal/dashboard/student_priority_engine.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_repository.dart';
import 'package:ministerio_pessoal/inbox/delegated_email_relay_service.dart';
import 'package:ministerio_pessoal/inbox/email_account_model.dart';
import 'package:ministerio_pessoal/inbox/email_contacts_manager.dart';
import 'package:ministerio_pessoal/inbox/email_sync_coordinator.dart';
import 'package:ministerio_pessoal/inbox/exchange_service.dart';
import 'package:ministerio_pessoal/inbox/jw_email_service.dart';
import 'package:ministerio_pessoal/knowledge/reading_bookmark_service.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_manager.dart';
import 'package:ministerio_pessoal/picture_bank/picture_entry_model.dart';
import 'package:ministerio_pessoal/settings/app_settings_manager.dart';
import 'package:ministerio_pessoal/sync/crypto/e2ee_service.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record_sync.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_vault_transport.dart';
import 'package:ministerio_pessoal/sync/realtime_sync_notifier.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_payload_codec.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';
import 'package:ministerio_pessoal/sync/synced_kv_bridge.dart';
import 'package:ministerio_pessoal/ticuna/ticuna_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _InMemoryRelayCloud {
  final Map<String, Map<String, dynamic>> vaults = {};
  final Map<String, EncryptedRemoteRecord> records = {};
  int _seq = 0;
  int nextSeq() => ++_seq;

  RecoveryVaultTransport vaultFor(String owner) => _RelayVaultStub(this, owner);
  PaginatedEncryptedRecordTransport recordsFor() => _RelayRecordStub(this);
}

class _RelayVaultStub implements RecoveryVaultTransport {
  final _InMemoryRelayCloud cloud;
  final String owner;
  _RelayVaultStub(this.cloud, this.owner);

  @override
  Future<Map<String, dynamic>?> fetch() async => cloud.vaults[owner];

  @override
  Future<bool> createIfAbsent(Map<String, dynamic> proposed) async {
    if (cloud.vaults.containsKey(owner)) return false;
    cloud.vaults[owner] = Map<String, dynamic>.from(proposed);
    return true;
  }
}

class _RelayRecordStub implements PaginatedEncryptedRecordTransport {
  final _InMemoryRelayCloud cloud;
  _RelayRecordStub(this.cloud);

  @override
  Future<EncryptedRemoteRecord?> fetch(String route) async =>
      cloud.records[route];

  @override
  Future<EncryptedWriteResult> compareAndSwap({
    required String route,
    required int expectedRevision,
    required Map<String, dynamic> envelope,
  }) async {
    final existing = cloud.records[route];
    if ((existing?.revision ?? 0) != expectedRevision) {
      return EncryptedWriteResult(success: false, revision: existing?.revision);
    }
    final rev = expectedRevision + 1;
    final seq = cloud.nextSeq();
    cloud.records[route] = EncryptedRemoteRecord(
      route: route,
      revision: rev,
      serverSeq: seq,
      envelope: Map<String, dynamic>.from(envelope),
    );
    return EncryptedWriteResult(success: true, revision: rev, serverSeq: seq);
  }

  @override
  Future<List<EncryptedRemoteRecord>> pullSince({
    required int sinceSeq,
    int limit = 100,
  }) async {
    final rows =
        cloud.records.values.where((r) => r.serverSeq > sinceSeq).toList()
          ..sort((a, b) => a.serverSeq.compareTo(b.serverSeq));
    return rows.take(limit).toList();
  }
}

class _FakeExchangeWriteSession implements ExchangeWriteSession {
  final List<String> calls = [];
  final List<String> sentSubjects = [];
  final List<String> clientRequestIds = [];
  final Map<String, bool> readStates = {};
  final Map<String, String> movedTargets = {};
  final List<String> deletedIds = [];

  @override
  Future<String> inboxId() async => 'eas_inbox';

  @override
  Future<List<eas.EasFolder>> mailFolders() async => const [
    eas.EasFolder(
      serverId: 'eas_inbox',
      parentId: '0',
      displayName: 'Inbox',
      type: eas.EasFolderType.defaultInbox,
    ),
    eas.EasFolder(
      serverId: 'eas_sent',
      parentId: '0',
      displayName: 'Sent Items',
      type: eas.EasFolderType.defaultSentItems,
    ),
    eas.EasFolder(
      serverId: 'eas_trash',
      parentId: '0',
      displayName: 'Deleted Items',
      type: eas.EasFolderType.defaultDeletedItems,
    ),
  ];

  @override
  Future<eas.SyncResult> readPage(String folder, String key) async =>
      const eas.SyncResult(
        syncKey: 'sk-1',
        status: 1,
        collectionId: 'eas_inbox',
      );

  @override
  Future<void> markEmailRead({
    required String folderId,
    required String serverId,
    required bool isRead,
    String? preferredSyncKey,
    void Function(String newSyncKey)? onSyncKeyAdvanced,
  }) async {
    calls.add('markRead:$folderId:$serverId:$isRead');
    readStates[serverId] = isRead;
    onSyncKeyAdvanced?.call('sk-2');
  }

  @override
  Future<String?> moveEmail({
    required String serverId,
    required String srcFolderId,
    required String dstFolderId,
  }) async {
    calls.add('move:$srcFolderId->$dstFolderId:$serverId');
    movedTargets[serverId] = dstFolderId;
    return 'moved_$serverId';
  }

  @override
  Future<String?> deleteEmail({
    required String serverId,
    required String folderId,
    bool permanent = false,
    String? preferredSyncKey,
    void Function(String newSyncKey)? onSyncKeyAdvanced,
  }) async {
    calls.add('delete:$folderId:$serverId:$permanent');
    deletedIds.add(serverId);
    return permanent ? null : 'trashed_$serverId';
  }

  @override
  Future<String?> findMessageServerId({
    required String folderId,
    required String subject,
    DateTime? aroundDate,
  }) async => null;

  @override
  Future<void> sendMail({
    required String to,
    required String subject,
    required String body,
    String? from,
    List<String> cc = const [],
    List<String> bcc = const [],
    List<Map<String, dynamic>> attachments = const [],
  }) async => sendMailRich(
    to: to,
    subject: subject,
    bodyText: body,
    from: from,
    cc: cc,
    bcc: bcc,
    attachments: attachments,
  );

  @override
  Future<void> sendMailRich({
    required String to,
    required String subject,
    required String bodyText,
    String? bodyHtml,
    String? from,
    List<String> cc = const [],
    List<String> bcc = const [],
    List<Map<String, dynamic>> attachments = const [],
    String? clientRequestId,
    String? replyToServerId,
    String? replyToCollectionId,
    String? forwardFromServerId,
    String? forwardFromCollectionId,
  }) async {
    calls.add('send:$to:$subject');
    sentSubjects.add(subject);
    if (clientRequestId != null) {
      clientRequestIds.add(clientRequestId);
    }
  }

  @override
  void close() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const owner = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
  late _InMemoryRelayCloud cloud;
  late SupabaseClient mockClient;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    RecoveryKeyStore.resetForTesting();
    cloud = _InMemoryRelayCloud();
    mockClient = SupabaseClient(
      'https://mock.supabase.co',
      'anon-key',
      httpClient: MockClient((req) async {
        return http.Response('[]', 200);
      }),
    );
  });

  Future<({AppDatabase db, AppRepository repo, SupabaseSyncService sync})>
  createDevice({String? restorePhrase}) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = AppRepository(db);
    final e2ee = E2eeService(
      db: db,
      keyStore: RecoveryKeyStore(),
      vaultTransportOverride: cloud.vaultFor(owner),
      recordTransportOverride: cloud.recordsFor(),
    );
    if (restorePhrase == null) {
      await e2ee.setupNewVault(owner);
    } else {
      final ok = await e2ee.restoreVault(owner, restorePhrase);
      expect(ok, isTrue);
    }
    final sync = SupabaseSyncService(
      db: db,
      repository: repo,
      clientOverride: mockClient,
      e2eeServiceOverride: e2ee,
      allowEncryptedSyncForTesting: true,
      authenticatedOwnerOverrideForTesting: owner,
    );
    return (db: db, repo: repo, sync: sync);
  }

  group(
    'Relay E2EE 3 Dispositivos (Exchange, Calendário e Todas as Janelas)',
    () {
      test('Dispositivo A offline -> B marca Exchange como lido, move, exclui e envia -> C enxerga imediatamente via E2EE -> A volta online e efetiva no servidor', () async {
        final e2eeSetupDb = AppDatabase.forTesting(NativeDatabase.memory());
        final setupE2ee = E2eeService(
          db: e2eeSetupDb,
          keyStore: RecoveryKeyStore(),
          vaultTransportOverride: cloud.vaultFor(owner),
          recordTransportOverride: cloud.recordsFor(),
        );
        final phrase = await setupE2ee.setupNewVault(owner);
        await e2eeSetupDb.close();
        RecoveryKeyStore.resetForTesting();

        // Dispositivo A (tem senha Exchange local)
        final devA = await createDevice(restorePhrase: phrase);
        addTearDown(devA.sync.dispose);
        addTearDown(devA.db.close);

        // Dispositivo B e Dispositivo C (NÃO têm senha Exchange local!)
        final devB = await createDevice(restorePhrase: phrase);
        addTearDown(devB.sync.dispose);
        addTearDown(devB.db.close);

        final devC = await createDevice(restorePhrase: phrase);
        addTearDown(devC.sync.dispose);
        addTearDown(devC.db.close);

        final exAcc = EmailAccount.createPreset(
          id: 'acc-ex-shared',
          providerType: EmailProviderType.exchange,
          name: 'Exchange Corporativo',
          email: 'usuario@jwpub.org',
          username: 'usuario@jwpub.org',
        );
        await EmailAccountsManager.saveAccount(
          devA.db,
          exAcc,
          password: 'segredo-exchange',
        );

        // A importa 2 e-mails Exchange não lidos e sobe para nuvem E2EE
        final msg1 = JwEmailMessage(
          id: 'eas_raw_1',
          subject: 'Carta da Filial',
          from: 'filial@jwpub.org',
          to: 'usuario@jwpub.org',
          accountEmail: 'usuario@jwpub.org',
          folderId: 'eas_inbox',
          folderName: 'Caixa de Entrada',
          date: DateTime.utc(2026, 12, 1, 10),
          bodyText: 'Conteúdo importante 1',
          isRead: false,
        );
        final msg2 = JwEmailMessage(
          id: 'eas_raw_2',
          subject: 'Relatório Mensal',
          from: 'secretario@jwpub.org',
          to: 'usuario@jwpub.org',
          accountEmail: 'usuario@jwpub.org',
          folderId: 'eas_inbox',
          folderName: 'Caixa de Entrada',
          date: DateTime.utc(2026, 12, 1, 11),
          bodyText: 'Conteúdo 2',
          isRead: false,
        );
        final coordA = EmailSyncCoordinator(devA.db);
        await coordA.persistSyncedMessages([msg1, msg2], 'exchange');
        for (final pair in [
          ('email_eas_raw_1', 'eas-srv-1'),
          ('email_eas_raw_2', 'eas-srv-2'),
        ]) {
          final r = await (devA.db.select(
            devA.db.inboxEntries,
          )..where((t) => t.id.equals(pair.$1))).getSingle();
          final meta = jsonDecode(r.metadata) as Map<String, dynamic>;
          meta['easServerId'] = pair.$2;
          meta['easCollectionId'] = 'eas_inbox';
          await (devA.db.update(
            devA.db.inboxEntries,
          )..where((t) => t.id.equals(pair.$1))).write(
            InboxEntriesCompanion(metadata: drift.Value(jsonEncode(meta))),
          );
          final updated = await (devA.db.select(
            devA.db.inboxEntries,
          )..where((t) => t.id.equals(pair.$1))).getSingle();
          await devA.repo.recordSyncOperation(
            entityType: 'inbox_entries',
            entityId: updated.id,
            operation: 'UPDATE',
            payload: updated.toJson(),
          );
        }
        await devA.sync.enqueueMissingLocalRecordsForSync(force: true);
        expect((await devA.sync.sync()).success, isTrue);

        // AGORA Dispositivo A ESTÁ OFFLINE!
        // B e C sincronizam apenas com E2EE (sem credenciais Exchange)
        expect((await devB.sync.sync()).success, isTrue);
        expect((await devC.sync.sync()).success, isTrue);

        final msgsInB = await JwEmailService(
          db: devB.db,
          biometricAuth: BiometricAuthService(),
        ).watchRetainedEmails().first;
        expect(msgsInB.length, equals(2));

        // B marca msg1 como LIDO, exclui/move msg2 para Lixeira e ENVIA novo e-mail
        final relayB = DelegatedEmailRelayService(
          devB.db,
          deviceIdOverride: 'dev-B',
          passwordReaderOverride: (_) async => null,
        );
        final coordB = EmailSyncCoordinator(devB.db, relayService: relayB);
        final bMsg1 = msgsInB.firstWhere((m) => m.id == 'eas_raw_1');
        final bMsg2 = msgsInB.firstWhere((m) => m.id == 'eas_raw_2');
        await coordB.updateReadStatus([bMsg1], isRead: true);
        await coordB.deleteMessages([bMsg2]);
        final sendRes = await relayB.enqueueEmailSend(
          acc: exAcc,
          to: 'superintendente@jwpub.org',
          subject: 'Resposta de Betânia',
          bodyText: 'Combinado para sábado!',
        );

        expect((await devB.sync.sync()).success, isTrue);

        // C puxa E2EE enquanto A AINDA ESTÁ OFFLINE -> enxerga leitura, exclusão E novo envio!
        expect((await devC.sync.sync()).success, isTrue);
        final msgsInC = await JwEmailService(
          db: devC.db,
          biometricAuth: BiometricAuthService(),
        ).watchRetainedEmails().first;
        final cMsg1 = msgsInC.firstWhere((m) => m.id == 'eas_raw_1');
        expect(cMsg1.isRead, isTrue);
        final cMsg2 = msgsInC.firstWhere((m) => m.id == 'eas_raw_2');
        expect(cMsg2.folderName, equals('Lixeira'));
        final cSent = msgsInC.firstWhere(
          (m) => m.subject == 'Resposta de Betânia',
        );
        expect(cSent.isPendingRelay, isTrue);

        // A volta ONLINE -> sincroniza, reivindica e efetiva tudo no Exchange oficial!
        expect((await devA.sync.sync()).success, isTrue);
        final fakeExchange = _FakeExchangeWriteSession();
        final relayA = DelegatedEmailRelayService(
          devA.db,
          deviceIdOverride: 'dev-A',
          passwordReaderOverride: (_) async => 'segredo-exchange',
          exchangeSessionFactory: (_, _, _) => fakeExchange,
        );
        final procA = await relayA.processPendingRelayActions();
        expect(procA.claimedAndExecuted, equals(3));
        expect(procA.failedPermanent, equals(0));
        expect(fakeExchange.readStates['eas-srv-1'], isTrue);
        expect(fakeExchange.deletedIds, contains('eas-srv-2'));
        expect(fakeExchange.sentSubjects, equals(['Resposta de Betânia']));
        expect(fakeExchange.clientRequestIds.single, isNotEmpty);

        // A empurra 'executed' via E2EE -> B e C confirmam conclusão
        expect((await devA.sync.sync()).success, isTrue);
        expect((await devB.sync.sync()).success, isTrue);
        expect((await devC.sync.sync()).success, isTrue);

        final actionsInC = await devC.db
            .select(devC.db.emailRemoteActions)
            .get();
        expect(actionsInC.every((a) => a.status == 'executed'), isTrue);
        final sentRowC = await (devC.db.select(
          devC.db.inboxEntries,
        )..where((t) => t.id.equals(sendRes.entryId))).getSingle();
        expect(jsonDecode(sentRowC.metadata)['pendingRelay'], isNot(isTrue));
      });

      test('Todas as janelas sincronizam via E2EE com merge semântico (Gravuras, Contatos, Corretor, Marcadores, Bíblia, Idiomas, Ordem, Prefs) sem vazar segredos', () async {
        final setupDb = AppDatabase.forTesting(NativeDatabase.memory());
        final setupE2ee = E2eeService(
          db: setupDb,
          keyStore: RecoveryKeyStore(),
          vaultTransportOverride: cloud.vaultFor(owner),
          recordTransportOverride: cloud.recordsFor(),
        );
        final phrase = await setupE2ee.setupNewVault(owner);
        await setupDb.close();
        RecoveryKeyStore.resetForTesting();

        final dev1 = await createDevice(restorePhrase: phrase);
        addTearDown(dev1.sync.dispose);
        addTearDown(dev1.db.close);

        final dev2 = await createDevice(restorePhrase: phrase);
        addTearDown(dev2.sync.dispose);
        addTearDown(dev2.db.close);

        // Dispositivo 1 escreve em várias janelas + segredo local proibido
        await PictureBankManager.savePicture(
          dev1.db,
          PictureEntry(
            id: 'pic-sync-1',
            caption: 'Barco no Içá',
            tags: const ['fluvial'],
            imageData: 'data:image/png;base64,AAA=',
            createdAt: DateTime.utc(2026, 12, 1),
            updatedAt: DateTime.utc(2026, 12, 1),
          ),
        );
        await EmailContactsManager.saveContact(
          dev1.db,
          email: 'irmao1@jwpub.org',
          name: 'Irmão 1',
          tags: const ['anciao'],
        );
        await PtBrSpellcheckService.instance.addCustomWord(
          'magutazinho',
          db: dev1.db,
        );
        await ReadingBookmarkService.saveBookmark(
          dev1.db,
          entry: ReadingBookmarkEntry(
            itemId: 'pub:lff',
            title: 'Seja Feliz',
            itemType: 'publication',
            scrollOffset: 140.0,
            maxScrollExtent: 400.0,
            progress: 0.35,
            updatedAt: DateTime.utc(2026, 12, 2),
          ),
        );
        await NwtBibleService.saveManualVerse(
          dev1.db,
          bookNumber: 19,
          chapter: 83,
          verse: 18,
          text: 'Cujo nome é Jeová.',
        );
        await dev1.repo.createLanguage(
          id: 'eng',
          name: 'English',
          code: 'eng',
          symbol: 'ENG',
        );
        final ticunaRepo1 = TicunaRepository(dev1.db);
        await ticunaRepo1.addTag('solimoes_sync');
        final person1 = await dev1.repo.createPerson(name: 'Estudante');
        final study1 = await dev1.repo.createStudy(
          title: 'Estudo LFF',
          publicationId: 'lff',
          participantPersonIds: [person1.id],
        );
        await StudentPriorityEngine.saveAllManualOrders(dev1.db, {
          study1.id: 3,
        });
        final settings1 = AppSettingsManager(dev1.db);
        addTearDown(settings1.dispose);
        await settings1.setString('pioneer_goal_hours', '50');
        // Chave secreta nunca deve ir para synced_kv_entries
        await dev1.db
            .into(dev1.db.appKvStore)
            .insertOnConflictUpdate(
              AppKvStoreCompanion.insert(
                key: 'jw_imap_password',
                value: 'SEGREDO_NAO_PODE_SINCRONIZAR',
              ),
            );

        expect((await dev1.sync.sync()).success, isTrue);

        // Verifica também palavra customizada adicionada offline em dev2 -> merge aditivo (união!)
        await PtBrSpellcheckService.instance.addCustomWord(
          'betaniazinho',
          db: dev2.db,
        );
        await EmailContactsManager.saveContact(
          dev2.db,
          email: 'irmao2@jwpub.org',
          name: 'Irmão 2',
          tags: const ['pioneiro'],
        );

        expect((await dev2.sync.sync()).success, isTrue);

        // Dev2 recebeu TUDO de Dev1 e manteve seus próprios dados no merge!
        final pics2 = await PictureBankManager.loadPictures(dev2.db);
        expect(pics2.any((p) => p.id == 'pic-sync-1'), isTrue);

        final contacts2 = await EmailContactsManager.loadSavedContacts(dev2.db);
        expect(
          contacts2.map((c) => c.email),
          containsAll(['irmao1@jwpub.org', 'irmao2@jwpub.org']),
        );

        final dictRow2 =
            await (dev2.db.select(dev2.db.appKvStore)..where(
                  (t) => t.key.equals(PtBrSpellcheckService.kvKeyCustomDict),
                ))
                .getSingle();
        expect(dictRow2.value, contains('magutazinho'));
        expect(dictRow2.value, contains('betaniazinho'));

        final bm2 = await ReadingBookmarkService.getBookmark(
          dev2.db,
          'pub:lff',
        );
        expect(bm2?.scrollOffset, equals(140.0));

        final bible2 = await NwtBibleService.lookupPassage(
          dev2.db,
          bookNumber: 19,
          chapter: 83,
          verseSpec: '18',
        );
        expect(bible2.verses.single.text, contains('Jeová'));

        final langs2 = await dev2.repo.getAllLanguages();
        expect(langs2.any((l) => l.id == 'eng'), isTrue);

        final tags2 = await TicunaRepository(dev2.db).getAllTags();
        expect(tags2.any((t) => t.name == 'solimoes-sync'), isTrue);

        final order2 = await StudentPriorityEngine.loadManualOrder(dev2.db);
        expect(order2[study1.id], equals(3));

        final pioneer2 = await AppSettingsManager(dev2.db)
            .getString('pioneer_goal_hours');
        expect(pioneer2, equals('50'));

        final leakedSecret = await (dev2.db.select(
          dev2.db.appKvStore,
        )..where((t) => t.key.equals('jw_imap_password'))).getSingleOrNull();
        expect(leakedSecret, isNull);
      });

      test('Hourglass, Programação de Campo e exclusão definitiva de residuais Ticuna/Holder convergem via E2EE entre aparelhos', () async {
        final setupDb = AppDatabase.forTesting(NativeDatabase.memory());
        final setupE2ee = E2eeService(
          db: setupDb,
          keyStore: RecoveryKeyStore(),
          vaultTransportOverride: cloud.vaultFor(owner),
          recordTransportOverride: cloud.recordsFor(),
        );
        final phrase = await setupE2ee.setupNewVault(owner);
        await setupDb.close();
        RecoveryKeyStore.resetForTesting();

        final dev1 = await createDevice(restorePhrase: phrase);
        addTearDown(dev1.sync.dispose);
        addTearDown(dev1.db.close);

        final dev2 = await createDevice(restorePhrase: phrase);
        addTearDown(dev2.sync.dispose);
        addTearDown(dev2.db.close);

        // Dev1 limpa pacote inicial Ticuna + holder images e importa Hourglass + Programação de Campo
        final tr1 = TicunaRepository(dev1.db);
        await tr1.getAllWords();
        await tr1.purgeBuiltInSeedItems();
        await PictureBankManager.purgePlaceholderSeedPictures(dev1.db);

        final hg1 = HourglassRepository(db: dev1.db);
        await hg1.importBackupJson(
          jsonEncode({
            'congregation': {'id': 77, 'number': 4455, 'name': 'Cong. Sync'},
            'publishers': [
              {
                'id': 1,
                'firstname': 'João',
                'lastname': 'Sync',
                'status': 'Baptized Publisher',
              },
            ],
            'territories': [
              {
                'id': 10,
                'number': 'SYNC-01',
                'locality': 'Cidade',
                'disabled': false,
                'tags': [],
              },
            ],
            'territoryRecords': [],
            'territoryAddresses': [],
          }),
        );
        final fs1 = FieldScheduleManager(db: dev1.db);
        await fs1.generateMonthSchedule(year: 2026, month: 12);

        expect((await dev1.sync.sync()).success, isTrue);
        expect((await dev2.sync.sync()).success, isTrue);

        // Dev2 recebeu Hourglass + Programação de Campo
        final hg2 = HourglassRepository(db: dev2.db);
        final ws2 = await hg2.loadWorkspace();
        expect(ws2.congregation.name, equals('Cong. Sync'));
        expect(ws2.territories.single.number, equals('SYNC-01'));

        final schedules2 = await FieldScheduleManager(db: dev2.db)
            .watchSchedules()
            .first;
        expect(schedules2.length, equals(1));
        expect(schedules2.single.mainHeading, contains('DEZẼBRUARÜ 2026'));

        // Mesmo abrindo TicunaRepository e PictureBank em Dev2 após sync, residuais NÃO voltam
        final tr2 = TicunaRepository(dev2.db);
        expect(await tr2.getAllWords(), isEmpty);
        expect(await tr2.getAllPhrases(), isEmpty);
        expect(await PictureBankManager.loadPictures(dev2.db), isEmpty);
      });
    },
  );

  group('Cobertura E2EE SyncedKvBridge, 36 tabelas e RealtimeSyncNotifier', () {
    test('SyncedKvBridge cobre publishKvDelete, merge de todas as janelas e filtros de segurança', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      // Chave secreta nunca é publicada
      await SyncedKvBridge.publishKvChange(
        db,
        key: 'jw_imap_password',
        value: 'segredo',
      );
      expect(await db.select(db.syncedKvEntries).get(), isEmpty);

      // Valor gigantesco (> maxEnvelopeSafeChars) não é capturado em snapshot
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'pioneer_goal_hours',
              value: 'x' * (SyncedKvBridge.maxEnvelopeSafeChars + 10),
              updatedAt: drift.Value(DateTime.now().toUtc()),
            ),
          );
      expect(
        await SyncedKvBridge.snapshotSyncableKvToSyncedTable(db),
        equals(0),
      );

      // Ciclo INSERT -> UPDATE -> DELETE em synced_kv_entries
      await SyncedKvBridge.publishKvChange(
        db,
        key: 'pioneer_goal_hours',
        value: '50',
      );
      await SyncedKvBridge.publishKvChange(
        db,
        key: 'pioneer_goal_hours',
        value: '70',
      );
      var entry = await (db.select(
        db.syncedKvEntries,
      )..where((t) => t.id.equals('pioneer_goal_hours'))).getSingle();
      expect(entry.revision, equals(2));

      // publishKvDelete em chave inexistente é no-op seguro; em existente enfileira DELETE
      await SyncedKvBridge.publishKvDelete(db, key: 'inexistente');
      await SyncedKvBridge.publishKvDelete(db, key: 'pioneer_goal_hours');
      entry = await (db.select(
        db.syncedKvEntries,
      )..where((t) => t.id.equals('pioneer_goal_hours'))).getSingle();
      expect(entry.deletedAt, isNotNull);

      // applyRemoteEntry com remoteDeletedAt apaga app_kv_store e notifica stream
      final appliedEvents = <String>[];
      final sub = SyncedKvBridge.onRemoteKeyApplied.listen(appliedEvents.add);
      addTearDown(sub.cancel);

      await SyncedKvBridge.applyRemoteEntry(
        db,
        key: 'pioneer_goal_hours',
        remoteValueJson: '70',
        remoteUpdatedAt: DateTime.utc(2026, 12, 3),
        remoteRevision: 3,
      );
      await SyncedKvBridge.applyRemoteEntry(
        db,
        key: 'pioneer_goal_hours',
        remoteValueJson: '',
        remoteUpdatedAt: DateTime.utc(2026, 12, 4),
        remoteDeletedAt: DateTime.utc(2026, 12, 4),
        remoteRevision: 4,
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        appliedEvents.where((k) => k == 'pioneer_goal_hours').length,
        equals(2),
      );
      expect(
        await (db.select(
          db.appKvStore,
        )..where((t) => t.key.equals('pioneer_goal_hours'))).getSingleOrNull(),
        isNull,
      );

      // Merge semântico de reading_bookmarks_v1
      final mergedBookmarks = SyncedKvBridge.mergeSyncedKvPayloads(
        key: 'reading_bookmarks_v1',
        localData: {
          'id': 'reading_bookmarks_v1',
          'valueJson': jsonEncode({
            'pub:a': {'updatedAt': '2026-12-01T10:00:00Z', 'progress': 0.2},
            'pub:b': {'updatedAt': '2026-12-03T10:00:00Z', 'progress': 0.9},
          }),
          'updatedAt': DateTime.utc(2026, 12, 2).millisecondsSinceEpoch,
        },
        remoteData: {
          'id': 'reading_bookmarks_v1',
          'valueJson': jsonEncode({
            'pub:a': {'updatedAt': '2026-12-02T10:00:00Z', 'progress': 0.5},
            'pub:c': {'updatedAt': '2026-12-01T10:00:00Z', 'progress': 0.1},
          }),
          'updatedAt': DateTime.utc(2026, 12, 2).toIso8601String(),
        },
      );
      final bmMap = jsonDecode(
        mergedBookmarks['valueJson'] as String,
      ) as Map<String, dynamic>;
      expect(bmMap['pub:a']['progress'], equals(0.5));
      expect(bmMap['pub:b']['progress'], equals(0.9));
      expect(bmMap['pub:c']['progress'], equals(0.1));

      // Merge semântico de picture_bank_entries_v1
      final mergedPics = SyncedKvBridge.mergeSyncedKvPayloads(
        key: 'picture_bank_entries_v1',
        localData: {
          'valueJson': jsonEncode([
            {
              'id': 'p1',
              'caption': 'Antiga',
              'createdAt': '2026-12-01T00:00:00Z',
              'updatedAt': '2026-12-01T00:00:00Z',
            },
            {
              'id': 'p2',
              'caption': 'Local',
              'createdAt': '2026-12-02T00:00:00Z',
              'updatedAt': '2026-12-02T00:00:00Z',
            },
          ]),
          'updatedAt': DateTime.utc(2026, 12, 2),
        },
        remoteData: {
          'valueJson': jsonEncode([
            {
              'id': 'p1',
              'caption': 'Atualizada',
              'createdAt': '2026-12-01T00:00:00Z',
              'updatedAt': '2026-12-03T00:00:00Z',
            },
            {
              'id': 'p3',
              'caption': 'Remota',
              'createdAt': '2026-12-03T00:00:00Z',
              'updatedAt': '2026-12-03T00:00:00Z',
            },
          ]),
          'updatedAt': 1796256000,
        },
      );
      final picsList = jsonDecode(mergedPics['valueJson'] as String) as List;
      expect(picsList.length, equals(3));
      expect(
        picsList.firstWhere((e) => e['id'] == 'p1')['caption'],
        equals('Atualizada'),
      );

      // Merge de Destaques e Versículos Manuais da Bíblia + JSON inválido fallback
      final mergedHl = SyncedKvBridge.mergeSyncedKvPayloads(
        key: 'bible_nwt_highlights_v1',
        localData: {
          'valueJson': jsonEncode({'1:1:1': 'yellow'}),
          'updatedAt': '2026-12-01T00:00:00Z',
        },
        remoteData: {
          'valueJson': jsonEncode({'1:1:2': 'blue'}),
          'updatedAt': '2026-12-02T00:00:00Z',
        },
      );
      expect(
        (jsonDecode(mergedHl['valueJson'] as String) as Map).keys,
        containsAll(['1:1:1', '1:1:2']),
      );

      final mergedManual = SyncedKvBridge.mergeSyncedKvPayloads(
        key: 'bible_nwt_manual_v1',
        localData: {
          'valueJson': jsonEncode({
            '19': {
              '83': {'18': 'Jeová'},
            },
          }),
          'updatedAt': '2026-12-01T00:00:00Z',
        },
        remoteData: {
          'valueJson': jsonEncode({
            '19': {
              '83': {'19': 'Altíssimo'},
            },
          }),
          'updatedAt': '2026-12-02T00:00:00Z',
        },
      );
      final manualDecoded =
          jsonDecode(mergedManual['valueJson'] as String) as Map;
      expect(manualDecoded['19']['83']['18'], equals('Jeová'));
      expect(manualDecoded['19']['83']['19'], equals('Altíssimo'));

      final malformed = SyncedKvBridge.mergeSyncedKvPayloads(
        key: 'reading_bookmarks_v1',
        localData: {'valueJson': '{broken'},
        remoteData: {'valueJson': '{}', 'updatedAt': '2026-12-02T00:00:00Z'},
      );
      expect(malformed['valueJson'], equals('{}'));
    });

    test('Ciclo INSERT, UPDATE e soft-DELETE E2EE nas tabelas de agenda externa, Idiomas, Tags Ticuna, Ordem e Relay + RealtimeSyncNotifier', () async {
      final setupDb = AppDatabase.forTesting(NativeDatabase.memory());
      final setupE2ee = E2eeService(
        db: setupDb,
        keyStore: RecoveryKeyStore(),
        vaultTransportOverride: cloud.vaultFor(owner),
        recordTransportOverride: cloud.recordsFor(),
      );
      final phrase = await setupE2ee.setupNewVault(owner);
      await setupDb.close();
      RecoveryKeyStore.resetForTesting();

      final dev1 = await createDevice(restorePhrase: phrase);
      addTearDown(dev1.sync.dispose);
      addTearDown(dev1.db.close);
      final dev2 = await createDevice(restorePhrase: phrase);
      addTearDown(dev2.sync.dispose);
      addTearDown(dev2.db.close);

      final now = DateTime.utc(2026, 12, 1, 10);
      final extRow = ExternalCalendarEventsCompanion.insert(
        id: 'ext-1',
        provider: 'google',
        externalAccount: const drift.Value('a@gmail.com'),
        calendarId: 'primary',
        externalEventId: 'gev-1',
        title: 'Reunião Google',
        startTime: now,
        endTime: now.add(const Duration(hours: 1)),
        isAllDay: const drift.Value(false),
        createdAt: now,
        updatedAt: now,
      );
      await dev1.db.into(dev1.db.externalCalendarEvents).insert(extRow);
      final insertedExt = await (dev1.db.select(
        dev1.db.externalCalendarEvents,
      )..where((t) => t.id.equals('ext-1'))).getSingle();
      await dev1.repo.recordSyncOperation(
        entityType: 'external_calendar_events',
        entityId: 'ext-1',
        operation: 'INSERT',
        payload: insertedExt.toJson(),
      );

      await dev1.db
          .into(dev1.db.calendarEventLinks)
          .insert(
            CalendarEventLinksCompanion.insert(
              id: 'lnk-1',
              appointmentId: 'app-1',
              externalEventId: 'gev-1',
              provider: 'google',
              createdAt: now,
              updatedAt: now,
            ),
          );
      final insertedLnk = await (dev1.db.select(
        dev1.db.calendarEventLinks,
      )..where((t) => t.id.equals('lnk-1'))).getSingle();
      await dev1.repo.recordSyncOperation(
        entityType: 'calendar_event_links',
        entityId: 'lnk-1',
        operation: 'INSERT',
        payload: insertedLnk.toJson(),
      );

      await dev1.repo.createLanguage(
        id: 'fr',
        name: 'Français',
        code: 'fr',
        symbol: 'FR',
      );
      final ticuna1 = TicunaRepository(dev1.db);
      final tag = await ticuna1.addTag('tabatinga');
      final person1 = await dev1.repo.createPerson(name: 'Ana');
      final study1 = await dev1.repo.createStudy(
        title: 'LFF',
        publicationId: 'lff',
        participantPersonIds: [person1.id],
      );
      await StudentPriorityEngine.saveAllManualOrders(dev1.db, {study1.id: 2});
      await SyncedKvBridge.publishKvChange(
        dev1.db,
        key: 'pioneer_goal_hours',
        value: '30',
      );

      expect((await dev1.sync.sync()).success, isTrue);
      expect((await dev2.sync.sync()).success, isTrue);

      // UPDATEs em dev1 -> aplicados via _updateLocalEntry em dev2
      final updatedExt = insertedExt.copyWith(
        title: 'Reunião Google Atualizada',
        revision: 2,
        updatedAt: now.add(const Duration(minutes: 5)),
      );
      await dev1.db.update(dev1.db.externalCalendarEvents).replace(updatedExt);
      await dev1.repo.recordSyncOperation(
        entityType: 'external_calendar_events',
        entityId: 'ext-1',
        operation: 'UPDATE',
        payload: {...updatedExt.toJson(), '_base': insertedExt.toJson()},
      );
      final updatedLnk = insertedLnk.copyWith(
        syncStatus: 'pending_upload',
        revision: 2,
        updatedAt: now.add(const Duration(minutes: 5)),
      );
      await dev1.db.update(dev1.db.calendarEventLinks).replace(updatedLnk);
      await dev1.repo.recordSyncOperation(
        entityType: 'calendar_event_links',
        entityId: 'lnk-1',
        operation: 'UPDATE',
        payload: {...updatedLnk.toJson(), '_base': insertedLnk.toJson()},
      );

      expect((await dev1.sync.sync()).success, isTrue);
      expect((await dev2.sync.sync()).success, isTrue);
      expect(
        (await (dev2.db.select(
          dev2.db.externalCalendarEvents,
        )..where((t) => t.id.equals('ext-1'))).getSingle()).title,
        equals('Reunião Google Atualizada'),
      );
      expect(
        (await (dev2.db.select(
          dev2.db.calendarEventLinks,
        )..where((t) => t.id.equals('lnk-1'))).getSingle()).syncStatus,
        equals('pending_upload'),
      );

      // Soft-DELETE tombstones propagam em dev2 para todas as novas tabelas
      await dev1.repo.deleteLanguage('fr');
      await ticuna1.deleteTag(tag.id);
      await SyncedKvBridge.publishKvDelete(dev1.db, key: 'pioneer_goal_hours');
      final delTime = now.add(const Duration(minutes: 10));
      await dev1.repo.recordSyncOperation(
        entityType: 'external_calendar_events',
        entityId: 'ext-1',
        operation: 'DELETE',
        payload: {'id': 'ext-1', 'deletedAt': delTime.toIso8601String()},
      );
      await dev1.repo.recordSyncOperation(
        entityType: 'calendar_event_links',
        entityId: 'lnk-1',
        operation: 'DELETE',
        payload: {'id': 'lnk-1', 'deletedAt': delTime.toIso8601String()},
      );
      await dev1.repo.recordSyncOperation(
        entityType: 'student_manual_order',
        entityId: study1.id,
        operation: 'DELETE',
        payload: {'id': study1.id, 'deletedAt': delTime.toIso8601String()},
      );

      expect((await dev1.sync.sync()).success, isTrue);
      expect((await dev2.sync.sync()).success, isTrue);
      expect(
        (await dev2.repo.getAllLanguages()).any((l) => l.id == 'fr'),
        isFalse,
      );
      expect(
        (await (dev2.db.select(
          dev2.db.externalCalendarEvents,
        )..where((t) => t.id.equals('ext-1'))).getSingle()).deletedAt,
        isNotNull,
      );

      // Codec prepareEntryMap (snake_case/bool/int/list) e RealtimeSyncNotifier
      final normExt = SupabaseSyncPayloadCodec.prepareEntryMap(
        'external_calendar_events',
        {
          'id': 'ext-snake',
          'external_account': 'x@gmail.com',
          'calendar_id': 'work',
          'external_event_id': 'e-99',
          'is_all_day': 1,
          'is_deleted_external': 'true',
          'start_time': now.millisecondsSinceEpoch ~/ 1000,
          'end_time': now.millisecondsSinceEpoch ~/ 1000,
        },
      );
      expect(normExt['isAllDay'], isTrue);
      expect(normExt['isDeletedExternal'], isTrue);
      expect(normExt['calendarId'], equals('work'));

      final normAction = SupabaseSyncPayloadCodec.prepareEntryMap(
        'email_remote_actions',
        {
          'id': 'act-snake',
          'account_id': 'acc-1',
          'action_type': 'email_read',
          'target_entry_id': 'email_1',
          'payload_json': {'isRead': true},
          'client_request_id': 'req-1',
        },
      );
      expect(normAction['accountId'], equals('acc-1'));
      expect(normAction['payloadJson'], isA<String>());

      final notifier = RealtimeSyncNotifier(instanceId: 'inst-A');
      expect(
        RealtimeSyncNotifier.channelTopicForOwner('user-1'),
        startsWith('sync_notify_'),
      );
      expect(
        notifier.shouldTriggerFromBroadcast({'sender': 'inst-A'}),
        isFalse,
      );
      expect(
        notifier.shouldTriggerFromBroadcast({
          'payload': {'sender': 'inst-B'},
        }),
        isTrue,
      );
      await notifier.notifyRemoteDevices();
      await notifier.dispose();
    });
  });
}
