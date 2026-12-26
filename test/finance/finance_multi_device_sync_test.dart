import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/finance/finance_models.dart';
import 'package:ministerio_pessoal/finance/finance_repository.dart';
import 'package:ministerio_pessoal/sync/crypto/e2ee_service.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record_sync.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_vault_transport.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FinanceRelayCloud {
  final Map<String, Map<String, dynamic>> vaults = {};
  final Map<String, EncryptedRemoteRecord> records = {};
  int _seq = 0;

  int nextSeq() => ++_seq;

  RecoveryVaultTransport vaultFor(String owner) => _VaultStub(this, owner);

  PaginatedEncryptedRecordTransport recordsFor() => _RecordStub(this);
}

class _VaultStub implements RecoveryVaultTransport {
  final _FinanceRelayCloud cloud;
  final String owner;

  _VaultStub(this.cloud, this.owner);

  @override
  Future<Map<String, dynamic>?> fetch() async => cloud.vaults[owner];

  @override
  Future<bool> createIfAbsent(Map<String, dynamic> proposed) async {
    if (cloud.vaults.containsKey(owner)) return false;
    cloud.vaults[owner] = Map<String, dynamic>.from(proposed);
    return true;
  }
}

class _RecordStub implements PaginatedEncryptedRecordTransport {
  final _FinanceRelayCloud cloud;

  _RecordStub(this.cloud);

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  const owner = '11111111-2222-4333-8444-555555555555';
  late _FinanceRelayCloud cloud;
  late SupabaseClient mockClient;
  late Directory tempSupportDir;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    RecoveryKeyStore.resetForTesting();
    tempSupportDir = Directory.systemTemp.createTempSync('fin_sync_test_');
    addTearDown(() {
      if (tempSupportDir.existsSync()) {
        tempSupportDir.deleteSync(recursive: true);
      }
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async {
            if (call.method == 'getApplicationSupportDirectory' ||
                call.method == 'getTemporaryDirectory' ||
                call.method == 'getApplicationDocumentsDirectory') {
              return tempSupportDir.path;
            }
            return tempSupportDir.path;
          },
        );
    cloud = _FinanceRelayCloud();
    mockClient = SupabaseClient(
      'https://mock.supabase.co',
      'anon-key',
      httpClient: MockClient((req) async => http.Response('[]', 200)),
    );
  });

  Future<
    ({
      AppDatabase db,
      AppRepository repo,
      FinanceRepository fin,
      SupabaseSyncService sync,
      E2eeService e2ee,
    })
  >
  createDevice({String? restorePhrase}) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = AppRepository(db);
    final fin = FinanceRepository(db: db);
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
    return (db: db, repo: repo, fin: fin, sync: sync, e2ee: e2ee);
  }

  group('Finanças E2EE Multi-Device Sync (Sem perda de dados)', () {
    test('Ano inteiro no aparelho A + edição offline no aparelho B convergem por união e tombstones sem apagar histórico de A', () async {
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

      final devA = await createDevice(restorePhrase: phrase);
      addTearDown(devA.sync.dispose);
      addTearDown(devA.db.close);

      final devB = await createDevice(restorePhrase: phrase);
      addTearDown(devB.sync.dispose);
      addTearDown(devB.db.close);

      // Aparelho A cadastra conta MP 120% CDI, cartão e lançamentos do ano todo
      await devA.fin.upsertAccount(
        const FinanceAccount(
          id: 'acc-mp-a',
          name: 'Mercado Pago',
          balanceCents: 500000,
          cdiPercent: 120.0,
          useMercadoPagoTierCap: true,
        ),
      );
      await devA.fin.upsertCreditCard(
        const FinanceCreditCard(
          id: 'card-mp-a',
          name: 'Cartão MP',
          limitCents: 400000,
          closingDay: 10,
          dueDay: 17,
          linkedAccountId: 'acc-mp-a',
          autoPayFromLinkedAccount: true,
        ),
      );

      // 12 salários + compra parcelada 12x no cartão
      await devA.fin.recordRecurringSeries(
        baseTx: const FinanceTransaction(
          id: 'tx-sal-0',
          type: FinanceTransactionType.income,
          amountCents: 650000,
          description: 'Salário Anual A',
          category: 'Salário',
          accountId: 'acc-mp-a',
          dateIso: '2027-01-05',
          status: FinanceTransactionStatus.pending,
          recurrence: FinanceRecurrence.monthly,
          recurrenceGroupId: 'grp-sal-a',
          autoExecuteOnDueDate: true,
        ),
        occurrences: 12,
      );
      await devA.fin.recordInstallments(
        baseTx: const FinanceTransaction(
          id: 'tx-inst-0',
          type: FinanceTransactionType.expense,
          amountCents: 16680,
          description: 'Compra 12x A',
          category: 'Outros',
          creditCardId: 'card-mp-a',
          dateIso: '2027-01-03',
          status: FinanceTransactionStatus.pending,
        ),
        totalInstallments: 12,
        amountIsPerInstallment: true,
      );

      // Comprovante grande (>300KB) anexado no aparelho A -> blob offload E2EE
      final bigBytes = Uint8List.fromList(
        List<int>.generate(320 * 1024, (i) => (i * 17) & 0xFF),
      );
      final rec = await devA.fin.createReceiptAttachment(
        fileName: 'recibo_grande.png',
        mimeType: 'image/png',
        bytes: bigBytes,
      );
      await devA.fin.recordTransaction(
        FinanceTransaction(
          id: 'tx-comprovante-a',
          type: FinanceTransactionType.expense,
          amountCents: 9900,
          description: 'Item com Recibo Grande',
          accountId: 'acc-mp-a',
          dateIso: '2027-01-08',
          status: FinanceTransactionStatus.paid,
          receipts: [rec],
        ),
      );

      final ledgerAInitial = await devA.fin.loadLedger();
      final expectedAIds = ledgerAInitial.transactions.map((t) => t.id).toSet();
      expect(expectedAIds.length, greaterThanOrEqualTo(25));

      // B também abre o módulo offline e cria 1 lançamento local (antes de puxar A)
      await devB.fin.upsertAccount(
        const FinanceAccount(
          id: 'acc-b-local',
          name: 'Carteira B',
          balanceCents: 15000,
        ),
      );
      await devB.fin.recordTransaction(
        const FinanceTransaction(
          id: 'tx-only-b',
          type: FinanceTransactionType.expense,
          amountCents: 2500,
          description: 'Café criado offline no B',
          accountId: 'acc-b-local',
          dateIso: '2027-01-09',
          status: FinanceTransactionStatus.paid,
        ),
      );

      // A sincroniza -> sobe para a nuvem E2EE
      expect((await devA.sync.sync()).success, isTrue);

      // B sincroniza depois -> precisa receber TODO o ano de A e preservar o dado de B
      expect((await devB.sync.sync()).success, isTrue);

      final ledgerB = await devB.fin.loadLedger();
      final bIds = ledgerB.transactions.map((t) => t.id).toSet();
      expect(bIds.containsAll(expectedAIds), isTrue);
      expect(bIds.contains('tx-only-b'), isTrue);
      expect(
        ledgerB.accounts.map((a) => a.id),
        containsAll(['acc-mp-a', 'acc-b-local']),
      );

      // B deve conseguir carregar os bytes exatos do comprovante de 320 KB offloaded
      // mesmo sem o arquivo local original de A!
      final txWithRecOnB = ledgerB.transactions
          .where((t) => t.id == 'tx-comprovante-a')
          .single;
      final origRec = txWithRecOnB.receipts.single;
      final detachedRec = FinanceReceiptRef(
        id: origRec.id,
        fileName: origRec.fileName,
        mimeType: origRec.mimeType,
        sizeBytes: origRec.sizeBytes,
        localPath: '',
        inlineBase64: origRec.inlineBase64,
        addedAtIso: origRec.addedAtIso,
      );
      final bytesOnB = await devB.fin.loadReceiptBytes(detachedRec);
      expect(bytesOnB, isNotNull);
      expect(bytesOnB!.length, bigBytes.length);
      expect(bytesOnB.take(16).toList(), bigBytes.take(16).toList());

      // Aparelho original A sincroniza novamente -> JAMAIS apaga o ano todo de A!
      expect((await devA.sync.sync()).success, isTrue);
      final ledgerAAfter = await devA.fin.loadLedger();
      final aAfterIds = ledgerAAfter.transactions.map((t) => t.id).toSet();
      expect(aAfterIds.containsAll(expectedAIds), isTrue);
      expect(aAfterIds.contains('tx-only-b'), isTrue);

      // A exclui 'tx-only-b' (gera tombstone) e sincroniza -> B não ressuscita, B exclui também!
      await devA.fin.deleteTransaction('tx-only-b');
      expect((await devA.sync.sync()).success, isTrue);
      expect((await devB.sync.sync()).success, isTrue);

      final ledgerBAfterDel = await devB.fin.loadLedger();
      expect(
        ledgerBAfterDel.transactions.any((t) => t.id == 'tx-only-b'),
        isFalse,
      );
      expect(
        ledgerBAfterDel.transactions.any((t) => t.id == 'tx-comprovante-a'),
        isTrue,
      );
    });

    test('Segundo aparelho puxa mais de 2.000 registros E2EE (>20 páginas) em um único sync sem truncar o ledger financeiro', () async {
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

      final devA = await createDevice(restorePhrase: phrase);
      addTearDown(devA.sync.dispose);
      addTearDown(devA.db.close);

      // Enche mais de 2.050 registros remotos (ex.: notas antigas) antes da gravação financeira
      final rs = (await devA.e2ee.getRecordSync(owner))!;
      for (var start = 0; start < 2050; start += 50) {
        final end = (start + 50).clamp(0, 2050);
        await Future.wait([
          for (var i = start; i < end; i++)
            rs.write(
              entityType: 'synced_kv_entries',
              entityId: 'pad_$i',
              expectedRevision: 0,
              data: {
                'id': 'pad_$i',
                'valueJson': 'v$i',
                'updatedAt': '2026-01-01T00:00:00.000Z',
                'deleted': false,
              },
            ),
        ]);
      }

      // Agora A grava dados financeiros reais (seq > 2050!) e envia
      await devA.fin.upsertAccount(
        const FinanceAccount(
          id: 'acc-late-page',
          name: 'Conta Pós-Página 20',
          balanceCents: 98765,
        ),
      );
      await devA.fin.recordTransaction(
        const FinanceTransaction(
          id: 'tx-late-page',
          type: FinanceTransactionType.income,
          amountCents: 98765,
          description: 'Receita além de 20 páginas',
          accountId: 'acc-late-page',
          dateIso: '2027-05-10',
          status: FinanceTransactionStatus.paid,
        ),
      );
      expect((await devA.sync.sync()).success, isTrue);

      // Novo aparelho B sincroniza do zero em UM ciclo e precisa drenar TODAS as páginas
      final devB = await createDevice(restorePhrase: phrase);
      addTearDown(devB.sync.dispose);
      addTearDown(devB.db.close);

      expect((await devB.sync.sync()).success, isTrue);
      final ledgerB = await devB.fin.loadLedger();
      expect(ledgerB.accounts.any((a) => a.id == 'acc-late-page'), isTrue);
      expect(ledgerB.transactions.any((t) => t.id == 'tx-late-page'), isTrue);
    });
  });
}
