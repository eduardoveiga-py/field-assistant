import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_publications.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_repository.dart';
import 'package:ministerio_pessoal/sync/crypto/e2ee_service.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record_sync.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_vault_transport.dart';
import 'package:ministerio_pessoal/sync/hourglass_sync_merger.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';
import 'package:ministerio_pessoal/sync/sync_engine.dart';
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
  final mockHttp = MockClient((_) async => http.Response('{}', 200));
  return SupabaseClient(
    'https://example.supabase.co',
    'anon-key',
    httpClient: mockHttp,
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
}

Future<({SupabaseSyncService sync, String? phrase})> _buildSyncNode({
  required AppDatabase db,
  required _CloudStub cloud,
  required String ownerId,
  String? restorePhrase,
}) async {
  final e2ee = E2eeService(
    db: db,
    keyStore: RecoveryKeyStore(),
    vaultTransportOverride: _VaultStub(cloud, ownerId),
    recordTransportOverride: _RecordStub(cloud),
  );
  String? generatedPhrase;
  if (restorePhrase == null) {
    generatedPhrase = await e2ee.setupNewVault(ownerId);
  } else {
    await e2ee.restoreVault(ownerId, restorePhrase);
  }
  final sync = SupabaseSyncService(
    db: db,
    repository: AppRepository(db),
    supabaseUrl: 'https://example.supabase.co',
    supabaseAnonKey: 'anon-key',
    clientOverride: _createDummySupabaseClient(),
    allowEncryptedSyncForTesting: true,
    authenticatedOwnerOverrideForTesting: ownerId,
    e2eeServiceOverride: e2ee,
  );
  return (sync: sync, phrase: generatedPhrase);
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

  final samplePng = Uint8List.fromList([
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
    0x00,
    0x00,
    0x00,
    0x0D,
    0x49,
    0x48,
    0x44,
    0x52,
    0x00,
    0x00,
    0x00,
    0x01,
    0x00,
    0x00,
    0x00,
    0x01,
    0x08,
    0x06,
    0x00,
    0x00,
    0x00,
    0x1F,
    0x15,
    0xC4,
    0x89,
    0x00,
    0x00,
    0x00,
    0x0A,
    0x49,
    0x44,
    0x41,
    0x54,
    0x78,
    0x9C,
    0x63,
    0x00,
    0x01,
    0x00,
    0x00,
    0x05,
    0x00,
    0x01,
    0x0D,
    0x0A,
    0x2D,
    0xB4,
    0x00,
    0x00,
    0x00,
    0x00,
    0x49,
    0x45,
    0x4E,
    0x44,
    0xAE,
    0x42,
    0x60,
    0x82,
  ]);

  group('HourglassSyncMerger & E2EE cross-device convergence', () {
    test('Colisão concurrent INSERT em knowledge_notes (hourglass-pub-thumbs-v1) mescla miniaturas dos dois aparelhos sem conflito', () async {
      final cloud = _CloudStub();
      const owner = 'user-thumbs-sync';

      final dbA = AppDatabase.forTesting(NativeDatabase.memory());
      final dbB = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() async {
        await dbA.close();
        await dbB.close();
      });

      final nodeA = await _buildSyncNode(db: dbA, cloud: cloud, ownerId: owner);
      final nodeB = await _buildSyncNode(
        db: dbB,
        cloud: cloud,
        ownerId: owner,
        restorePhrase: nodeA.phrase,
      );
      final syncA = nodeA.sync;
      final syncB = nodeB.sync;
      addTearDown(() {
        syncA.dispose();
        syncB.dispose();
      });

      final repoA = HourglassRepository(db: dbA);
      final repoB = HourglassRepository(db: dbB);

      final thumbA = base64Encode(samplePng);
      final thumbB = base64Encode(Uint8List.fromList([...samplePng, 1]));

      await repoA.savePublicationsState(
        HourglassPublicationsState(
          initialized: true,
          thumbnailsBase64: {'pub_lffi': thumbA},
        ),
        saveThumbnails: true,
      );
      final resA = await syncA.sync();
      expect(resA.conflictCount, 0);
      expect(resA.failureCount, 0);

      // Aparelho B cria localmente hourglass-pub-thumbs-v1 antes de baixar o remoto (INSERT concorrente)
      await repoB.savePublicationsState(
        HourglassPublicationsState(
          initialized: true,
          thumbnailsBase64: {'pub_wp21_2': thumbB},
        ),
        saveThumbnails: true,
      );
      final resB = await syncB.sync();
      expect(resB.conflictCount, 0);
      expect(resB.failureCount, 0);

      // Agora A puxa o resultado mesclado de B
      final resA2 = await syncA.sync();
      expect(resA2.conflictCount, 0);

      final wsA = await repoA.loadWorkspace();
      final wsB = await repoB.loadWorkspace();
      expect(wsA.publications.thumbnailsBase64['pub_lffi'], thumbA);
      expect(wsA.publications.thumbnailsBase64['pub_wp21_2'], thumbB);
      expect(wsB.publications.thumbnailsBase64['pub_lffi'], thumbA);
      expect(wsB.publications.thumbnailsBase64['pub_wp21_2'], thumbB);
    });

    test('Conflito já preso em sync_queue (hourglass-pub-thumbs-v1 INSERT) se auto-cura via reconcileResolvableConflicts', () async {
      final cloud = _CloudStub();
      const owner = 'user-stuck-conflict';

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final node = await _buildSyncNode(db: db, cloud: cloud, ownerId: owner);
      final sync = node.sync;
      addTearDown(sync.dispose);

      final repo = HourglassRepository(db: db);
      final thumbLocal = base64Encode(samplePng);
      final thumbRemote = base64Encode(Uint8List.fromList([...samplePng, 7]));

      await repo.savePublicationsState(
        HourglassPublicationsState(
          initialized: true,
          thumbnailsBase64: {'pub_lffi': thumbLocal},
        ),
        saveThumbnails: true,
      );

      final pendingOps = await AppRepository(db).getPendingSyncOperations();
      final thumbOp = pendingOps.firstWhere(
        (op) => op.entityId == HourglassRepository.slicePubThumbsId,
      );

      await AppRepository(db).markSyncOperationConflict(
        thumbOp.id,
        'Inserção local coincide com registro remoto diferente em knowledge_notes (hourglass-pub-thumbs-v1).',
        remoteData: {
          'id': HourglassRepository.slicePubThumbsId,
          'title': 'Hourglass Miniaturas de Publicações',
          'category': HourglassRepository.categoryPubThumbs,
          'tags': '["hourglass"]',
          'content': jsonEncode({
            'thumbnailsBase64': {'pub_hf': thumbRemote},
            'fa_seeded_pub_covers_v2': true,
          }),
          'revision': 2,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        },
      );

      final healedCount = await sync.reconcileResolvableConflicts();
      expect(healedCount, 1);

      final conflicts = await AppRepository(db).getConflictSyncOperations();
      expect(conflicts, isEmpty);

      final ws = await repo.loadWorkspace();
      expect(ws.publications.thumbnailsBase64['pub_lffi'], thumbLocal);
      expect(ws.publications.thumbnailsBase64['pub_hf'], thumbRemote);
    });

    test('HourglassSyncMerger mescla territórios/registros (tags Campanha) e publicações sem perda', () {
      final now = DateTime.utc(2026, 12, 8, 10, 0);
      final localRec = {
        'id': HourglassRepository.sliceTerritoriesId,
        'title': 'Hourglass Territórios & S-13',
        'category': HourglassRepository.categoryTerritories,
        'content': jsonEncode({
          'territories': [
            {'id': 1, 'number': 'B01', 'locality': 'Betânia'},
          ],
          'territoryRecords': [
            {
              'id': 10,
              'territory_id': 1,
              'user_id': 5,
              'start': '2026-04-25',
              'end': '2026-04-25',
              'tags': ['Campanha'],
            },
          ],
        }),
        'revision': 1,
        'updatedAt': now.toIso8601String(),
      };
      final remoteRec = {
        'id': HourglassRepository.sliceTerritoriesId,
        'title': 'Hourglass Territórios & S-13',
        'category': HourglassRepository.categoryTerritories,
        'content': jsonEncode({
          'territories': [
            {'id': 1, 'number': 'B01', 'locality': 'Betânia'},
            {'id': 2, 'number': 'B02', 'locality': 'Betânia'},
          ],
          'territoryRecords': [
            {
              'id': 11,
              'territory_id': 2,
              'user_id': 6,
              'start': '2026-05-02',
              'end': null,
              'tags': ['Visita do Viajante'],
            },
          ],
        }),
        'revision': 1,
        'updatedAt': now.add(const Duration(seconds: 5)).toIso8601String(),
      };

      final mergeRes = SyncEngine.tryAutoMergeCollision(
        table: 'knowledge_notes',
        entityId: HourglassRepository.sliceTerritoriesId,
        localData: localRec,
        remoteData: remoteRec,
      );
      expect(mergeRes.hasConflict, isFalse);
      expect(
        HourglassSyncMerger.isHourglassKnowledgeSlice(
          'knowledge_notes',
          HourglassRepository.sliceTerritoriesId,
        ),
        isTrue,
      );

      final decoded = jsonDecode(
        mergeRes.mergedData['content'] as String,
      ) as Map<String, dynamic>;
      final terrs = (decoded['territories'] as List)
          .cast<Map<String, dynamic>>();
      final recs = (decoded['territoryRecords'] as List)
          .cast<Map<String, dynamic>>();
      expect(terrs.map((t) => t['number']), containsAll(['B01', 'B02']));
      expect(recs.length, 2);
      expect(
        recs
            .map((r) => HourglassTerritoryRecord.fromJson(r).tags)
            .expand((e) => e),
        containsAll(['Campanha', 'Visita do Viajante']),
      );
    });

    test('Chunking automático de miniaturas acima de 700 KB mantém cada envelope abaixo de 1 MB e faz roundtrip completo', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = HourglassRepository(db: db);

      final hugeThumb1 = 'A' * 400000;
      final hugeThumb2 = 'B' * 400000;

      await repo.savePublicationsState(
        HourglassPublicationsState(
          initialized: true,
          thumbnailsBase64: {'pub_a': hugeThumb1, 'pub_b': hugeThumb2},
        ),
        saveThumbnails: true,
      );

      final rows = await (db.select(
        db.knowledgeNotes,
      )..where((t) => t.id.like('hourglass-pub-thumbs-%'))).get();
      expect(rows.length, 2);
      for (final r in rows) {
        expect(r.content.length, lessThan(750000));
      }

      final ws = await repo.loadWorkspace();
      expect(ws.publications.thumbnailsBase64['pub_a'], hugeThumb1);
      expect(ws.publications.thumbnailsBase64['pub_b'], hugeThumb2);
    });
  });
}
