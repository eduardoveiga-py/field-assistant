import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/sync/crypto/e2ee_service.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record_sync.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_vault_transport.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';
import 'package:ministerio_pessoal/sync/sync_conflict_resolver.dart';
import 'package:ministerio_pessoal/sync/sync_engine.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/widgets/settings/sync_queue_management_sheet.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _CloudStub {
  final Map<String, Map<String, dynamic>> vaults = {};
  final Map<String, EncryptedRemoteRecord> records = {};
  int _seq = 0;

  int nextSeq() => ++_seq;
}

class _VaultStub implements RecoveryVaultTransport {
  final _CloudStub cloud;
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
  final _CloudStub cloud;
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

SupabaseClient _createDummySupabaseClient() {
  final httpClient = MockClient(
    (req) async => http.Response('{"error":"unexpected"}', 500),
  );
  return SupabaseClient(
    'https://mock.supabase.co',
    'mock-anon-key',
    httpClient: httpClient,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    RecoveryKeyStore.resetForTesting();
  });

  group('SyncConflictResolver & E2EE Self-Healing Tests', () {
    const ownerId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

    test('TC-CONFLICT-01: Equivalência JSON canônica ignora retentionDate, localFilePath, ordem de chaves e labels', () {
      final localMeta = jsonEncode({
        'permanentRetention': true,
        'retentionDate': '2026-11-27T11:37:53.130Z',
        'email': {
          'id': 'AQMkADAW',
          'remoteUid': 5241363534534,
          'folderId': 'Caixa de Entrada',
          'labels': ['inbox', 'importante'],
          'isRead': false,
        },
        'protocol': 'graph',
      });
      final remoteMeta = jsonEncode({
        'protocol': 'graph',
        'email': {
          'isRead': false,
          'labels': ['importante', 'inbox'],
          'folderId': 'Caixa de Entrada',
          'remoteUid': 5241363534534,
          'id': 'AQMkADAW',
          'downloaded': true,
          'localFilePath': '/tmp/dev1/att.pdf',
        },
        'retentionDate': '2026-11-28T09:10:00.000Z',
        'permanentRetention': true,
      });

      expect(
        SyncConflictResolver.recordsDifferNonAudit(
          {
            'id': 'email_AQMkADAW',
            'content': 'Assunto\n\nCorpo',
            'metadata': localMeta,
            'attachments': '[]',
            'isProcessed': 0,
          },
          {
            'id': 'email_AQMkADAW',
            'content': 'Assunto\n\nCorpo',
            'metadata': remoteMeta,
            'attachments': '[]',
            'isProcessed': false,
          },
        ),
        isFalse,
      );
    });

    test('TC-CONFLICT-02: Merge determinístico de colisão INSERT em inbox_entries preserva retenção, leitura e anexos', () {
      final res = SyncEngine.tryAutoMergeCollision(
        table: 'inbox_entries',
        entityId: 'email_msg_1',
        localData: {
          'id': 'email_msg_1',
          'content': 'Boletim\n\nTexto completo',
          'sourceType': 'email',
          'isProcessed': false,
          'suggestedCategory': 'Geral',
          'attachments': jsonEncode([
            {'id': 'att1', 'filename': 'anexo_a.pdf'},
          ]),
          'metadata': jsonEncode({
            'permanentRetention': true,
            'retentionDate': '2026-11-27T11:00:00.000Z',
            'email': {
              'id': 'msg_1',
              'isRead': true,
              'labels': ['lido'],
            },
          }),
          'updatedAt': '2026-11-27T11:00:00.000Z',
        },
        remoteData: {
          'id': 'email_msg_1',
          'content': 'Boletim',
          'sourceType': 'email',
          'isProcessed': true,
          'suggestedCategory': 'Congregação',
          'attachments': jsonEncode([
            {'id': 'att2', 'filename': 'anexo_b.pdf'},
          ]),
          'metadata': jsonEncode({
            'permanentRetention': false,
            'retentionDate': '2026-11-27T10:59:58.000Z',
            'email': {
              'id': 'msg_1',
              'isRead': false,
              'labels': ['importante'],
            },
          }),
          'updatedAt': '2026-11-27T10:59:58.000Z',
        },
      );

      expect(res.hasConflict, isFalse);
      expect(res.mergedData['isProcessed'], isTrue);
      expect(res.mergedData['suggestedCategory'], equals('Congregação'));
      expect(res.mergedData['content'], equals('Boletim\n\nTexto completo'));
      final mergedAtts =
          jsonDecode(res.mergedData['attachments'] as String) as List;
      expect(mergedAtts.length, equals(2));
      final mergedMeta =
          jsonDecode(res.mergedData['metadata'] as String) as Map;
      expect(mergedMeta['permanentRetention'], isTrue);
      expect((mergedMeta['email'] as Map)['isRead'], isTrue);
      expect(
        ((mergedMeta['email'] as Map)['labels'] as List),
        containsAll(['lido', 'importante']),
      );
    });

    test('TC-CONFLICT-03: Conflitos escalares reais em outros módulos continuam protegidos sem sobrescrita', () {
      final res = SyncEngine.tryAutoMergeCollision(
        table: 'people',
        entityId: 'p_conflict',
        localData: {'id': 'p_conflict', 'name': 'Ana', 'phone': '1191111'},
        remoteData: {'id': 'p_conflict', 'name': 'Ana', 'phone': '1192222'},
        baseData: {'id': 'p_conflict', 'name': 'Ana', 'phone': '1190000'},
      );

      expect(res.hasConflict, isTrue);
      expect(res.conflicts.map((c) => c.fieldName), contains('phone'));
    });

    test('TC-CONFLICT-04: Dois dispositivos E2EE ingerindo mesmos e-mails com retentionDate distinto convergem sem conflito e sem travar itens saudáveis', () async {
      final cloud = _CloudStub();
      final client = _createDummySupabaseClient();
      final dir1 = await Directory.systemTemp.createTemp('conflict_dev1_');
      final dir2 = await Directory.systemTemp.createTemp('conflict_dev2_');
      final db1 = AppDatabase.forTesting(NativeDatabase.memory());
      final repo1 = AppRepository(db1);
      final db2 = AppDatabase.forTesting(NativeDatabase.memory());
      final repo2 = AppRepository(db2);

      addTearDown(() async {
        await db1.close();
        await db2.close();
        client.dispose();
        if (await dir1.exists()) await dir1.delete(recursive: true);
        if (await dir2.exists()) await dir2.delete(recursive: true);
      });

      final e2ee1 = E2eeService(
        db: db1,
        keyStore: RecoveryKeyStore(),
        vaultTransportOverride: _VaultStub(cloud, ownerId),
        recordTransportOverride: _RecordStub(cloud),
      );
      final phrase = await e2ee1.setupNewVault(ownerId);

      final e2ee2 = E2eeService(
        db: db2,
        keyStore: RecoveryKeyStore(),
        vaultTransportOverride: _VaultStub(cloud, ownerId),
        recordTransportOverride: _RecordStub(cloud),
      );
      await e2ee2.restoreVault(ownerId, phrase);

      final sync1 = SupabaseSyncService(
        db: db1,
        repository: repo1,
        clientOverride: client,
        e2eeServiceOverride: e2ee1,
        documentsDirectoryProvider: () async => dir1.path,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: ownerId,
      );
      final sync2 = SupabaseSyncService(
        db: db2,
        repository: repo2,
        clientOverride: client,
        e2eeServiceOverride: e2ee2,
        documentsDirectoryProvider: () async => dir2.path,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: ownerId,
      );
      addTearDown(() {
        sync1.dispose();
        sync2.dispose();
      });

      // Dispositivo 1 envia email_AQMk_1 com retentionDate A
      final t1 = DateTime.utc(2026, 11, 27, 11, 30, 0);
      final emailPayload1 = {
        'id': 'email_AQMk_1',
        'content': 'Convite Especial',
        'sourceType': 'email',
        'attachments': '[]',
        'metadata': jsonEncode({
          'permanentRetention': true,
          'retentionDate': t1.toIso8601String(),
          'email': {
            'id': 'AQMk_1',
            'remoteUid': 98765,
            'folderId': 'Caixa de Entrada',
            'isRead': false,
          },
        }),
        'isProcessed': false,
        'suggestedCategory': 'Geral',
        'capturedAt': t1.toIso8601String(),
        'createdAt': t1.toIso8601String(),
        'updatedAt': t1.toIso8601String(),
        'revision': 1,
      };
      await db1
          .into(db1.inboxEntries)
          .insert(
            InboxEntriesCompanion.insert(
              id: 'email_AQMk_1',
              content: 'Convite Especial',
              sourceType: const drift.Value('email'),
              attachments: const drift.Value('[]'),
              metadata: drift.Value(emailPayload1['metadata'] as String),
              capturedAt: t1,
              createdAt: t1,
              updatedAt: t1,
            ),
          );
      await db1
          .into(db1.syncQueue)
          .insert(
            SyncQueueCompanion.insert(
              id: 'sq1',
              entityType: 'inbox_entries',
              entityId: 'email_AQMk_1',
              operation: 'INSERT',
              payload: jsonEncode(emailPayload1),
              createdAt: t1,
            ),
          );
      final res1 = await sync1.sync();
      expect(res1.conflictCount, equals(0));
      expect(res1.successCount, equals(1));

      // Dispositivo 2 ingeriu o MESMO email offline 7 min depois + já tem 1 conflito antigo preso + 1 tarefa saudável pendente
      final t2 = DateTime.utc(2026, 11, 27, 11, 37, 53, 130);
      final emailMeta2 = jsonEncode({
        'permanentRetention': true,
        'retentionDate': t2.toIso8601String(),
        'email': {
          'folderId': 'Caixa de Entrada',
          'remoteUid': 98765,
          'id': 'AQMk_1',
          'isRead': false,
        },
      });
      await db2
          .into(db2.inboxEntries)
          .insert(
            InboxEntriesCompanion.insert(
              id: 'email_AQMk_1',
              content: 'Convite Especial',
              sourceType: const drift.Value('email'),
              attachments: const drift.Value('[]'),
              metadata: drift.Value(emailMeta2),
              capturedAt: t2,
              createdAt: t2,
              updatedAt: t2,
            ),
          );
      // Simula conflito legado pré-existente exatamente como no screenshot do usuário!
      await db2
          .into(db2.syncQueue)
          .insert(
            SyncQueueCompanion.insert(
              id: 'sq2_stuck_conflict',
              entityType: 'inbox_entries',
              entityId: 'email_AQMk_1',
              operation: 'INSERT',
              status: const drift.Value('conflict'),
              attempts: const drift.Value(1),
              lastError: const drift.Value(
                'Inserção local coincide com registro remoto diferente em inbox_entries (email_AQMk_1).',
              ),
              payload: jsonEncode({
                'id': 'email_AQMk_1',
                'content': 'Convite Especial',
                'sourceType': 'email',
                'attachments': '[]',
                'metadata': emailMeta2,
                '_remote': emailPayload1,
              }),
              createdAt: t2,
            ),
          );

      // Além disso, Dispositivo 2 criou uma pessoa pendente saudável
      await repo2.createPerson(
        name: 'Pessoa Pós-Conflito',
        phone: '+559288887777',
        address: 'Rua Saudável 10',
      );

      // Ao sincronizar no Dispositivo 2: reconcilia o conflito sozinho E envia a pessoa pendente!
      final res2 = await sync2.sync();
      expect(res2.conflictCount, equals(0));
      expect(res2.failureCount, equals(0));

      final remaining = await repo2.getUnresolvedSyncOperations();
      expect(remaining.where((op) => op.status == 'conflict'), isEmpty);
      expect(remaining, isEmpty);
    });

    test('TC-CONFLICT-06: Conflito genuíno em uma entidade não trava o envio de outros itens pendentes saudáveis', () async {
      final cloud = _CloudStub();
      final client = _createDummySupabaseClient();
      final dir1 = await Directory.systemTemp.createTemp('partial_dev1_');
      final dir2 = await Directory.systemTemp.createTemp('partial_dev2_');
      final db1 = AppDatabase.forTesting(NativeDatabase.memory());
      final repo1 = AppRepository(db1);
      final db2 = AppDatabase.forTesting(NativeDatabase.memory());
      final repo2 = AppRepository(db2);

      addTearDown(() async {
        await db1.close();
        await db2.close();
        client.dispose();
        if (await dir1.exists()) await dir1.delete(recursive: true);
        if (await dir2.exists()) await dir2.delete(recursive: true);
      });

      final e2ee1 = E2eeService(
        db: db1,
        keyStore: RecoveryKeyStore(),
        vaultTransportOverride: _VaultStub(cloud, ownerId),
        recordTransportOverride: _RecordStub(cloud),
      );
      final phrase = await e2ee1.setupNewVault(ownerId);
      final e2ee2 = E2eeService(
        db: db2,
        keyStore: RecoveryKeyStore(),
        vaultTransportOverride: _VaultStub(cloud, ownerId),
        recordTransportOverride: _RecordStub(cloud),
      );
      await e2ee2.restoreVault(ownerId, phrase);

      final sync1 = SupabaseSyncService(
        db: db1,
        repository: repo1,
        clientOverride: client,
        e2eeServiceOverride: e2ee1,
        documentsDirectoryProvider: () async => dir1.path,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: ownerId,
      );
      final sync2 = SupabaseSyncService(
        db: db2,
        repository: repo2,
        clientOverride: client,
        e2eeServiceOverride: e2ee2,
        documentsDirectoryProvider: () async => dir2.path,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: ownerId,
      );
      addTearDown(() {
        sync1.dispose();
        sync2.dispose();
      });

      // Dispositivo 1 e 2 inserem 'p_real_conflict' com telefones distintos (conflito real)
      final t = DateTime.utc(2026, 11, 27, 15);
      await db1
          .into(db1.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_real_conflict',
              name: 'Maria',
              phone: const drift.Value('11911110000'),
              status: const drift.Value('interessado'),
              firstContactAt: t,
              createdAt: t,
              updatedAt: t,
            ),
          );
      await db1
          .into(db1.syncQueue)
          .insert(
            SyncQueueCompanion.insert(
              id: 'sq_p1',
              entityType: 'people',
              entityId: 'p_real_conflict',
              operation: 'INSERT',
              payload: jsonEncode({
                'id': 'p_real_conflict',
                'name': 'Maria',
                'phone': '11911110000',
                'status': 'interessado',
              }),
              createdAt: t,
            ),
          );
      await sync1.sync();

      await db2
          .into(db2.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_real_conflict',
              name: 'Maria',
              phone: const drift.Value('11922220000'),
              status: const drift.Value('interessado'),
              firstContactAt: t,
              createdAt: t,
              updatedAt: t,
            ),
          );
      await db2
          .into(db2.syncQueue)
          .insert(
            SyncQueueCompanion.insert(
              id: 'sq_p2',
              entityType: 'people',
              entityId: 'p_real_conflict',
              operation: 'INSERT',
              payload: jsonEncode({
                'id': 'p_real_conflict',
                'name': 'Maria',
                'phone': '11922220000',
                'status': 'interessado',
              }),
              createdAt: t,
            ),
          );
      // Outro contato saudável pendente na fila
      final healthy = await repo2.createPerson(
        name: 'Contato Saudável Independente',
        phone: '11933330000',
      );

      final res2 = await sync2.sync();
      // O conflito real continua preservado em p_real_conflict...
      expect(res2.conflictCount, equals(1));
      final unresolved = await repo2.getUnresolvedSyncOperations();
      expect(unresolved.map((o) => o.entityId), contains('p_real_conflict'));
      // ...MAS o contato saudável foi enviado normalmente!
      expect(unresolved.map((o) => o.entityId), isNot(contains(healthy.id)));
    });

    testWidgets(
      'TC-CONFLICT-05: SyncQueueManagementSheet exibe Auto-Resolver e Em Lote quando há conflitos',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final repo = AppRepository(db);
        addTearDown(() async => db.close());

        final t = DateTime.utc(2026, 11, 27, 12);
        await db
            .into(db.inboxEntries)
            .insert(
              InboxEntriesCompanion.insert(
                id: 'email_sheet_1',
                content: 'Teste Fila',
                sourceType: const drift.Value('email'),
                attachments: const drift.Value('[]'),
                metadata: drift.Value(
                  jsonEncode({
                    'permanentRetention': true,
                    'retentionDate': t.toIso8601String(),
                    'email': {'id': 'sheet_1'},
                  }),
                ),
                capturedAt: t,
                createdAt: t,
                updatedAt: t,
              ),
            );
        await db
            .into(db.syncQueue)
            .insert(
              SyncQueueCompanion.insert(
                id: 'sq_sheet_1',
                entityType: 'inbox_entries',
                entityId: 'email_sheet_1',
                operation: 'INSERT',
                status: const drift.Value('conflict'),
                lastError: const drift.Value('Conflito email'),
                payload: jsonEncode({
                  'id': 'email_sheet_1',
                  'content': 'Teste Fila',
                  'sourceType': 'email',
                  'attachments': '[]',
                  'metadata': jsonEncode({
                    'permanentRetention': true,
                    'retentionDate': t.toIso8601String(),
                    'email': {'id': 'sheet_1'},
                  }),
                  '_remote': {
                    'id': 'email_sheet_1',
                    'content': 'Teste Fila',
                    'sourceType': 'email',
                    'status': 'unprocessed',
                    'isProcessed': false,
                    'suggestedCategory': 'Geral',
                    'capturedAt': t.toIso8601String(),
                    'attachments': '[]',
                    'metadata': jsonEncode({
                      'permanentRetention': true,
                      'retentionDate': '2026-11-27T11:00:00Z',
                      'email': {'id': 'sheet_1'},
                    }),
                  },
                }),
                createdAt: t,
              ),
            );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              repositoryProvider.overrideWithValue(repo),
            ],
            child: const MaterialApp(
              home: Scaffold(body: SyncQueueManagementSheet()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('btn_auto_resolve_conflicts')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('btn_batch_conflict_actions')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('btn_auto_resolve_conflicts')));
        await tester.pumpAndSettle();

        final remaining = await repo.getUnresolvedSyncOperations();
        expect(remaining, isEmpty);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
