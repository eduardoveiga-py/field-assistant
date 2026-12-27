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

    test('Mesclagem 3-way de thumbnails com baseData preserva exclusões locais, edições remotas e flags', () {
      final tBase = DateTime.utc(2026, 12, 8, 9, 0);
      final baseRec = {
        'id': HourglassRepository.slicePubThumbsId,
        'content': {
          'thumbnailsBase64': {
            'pub_keep': 'K1',
            'pub_del': 'D1',
            'pub_upd': 'U1',
          },
        },
        'revision': 1,
        'updatedAt': tBase.toIso8601String(),
      };
      final localRec = {
        'id': HourglassRepository.slicePubThumbsId,
        'content': jsonEncode({
          'thumbnailsBase64': {
            'pub_keep': 'K1',
            'pub_upd': 'U1',
            'pub_both': 'L_NEW',
            'pub_only_l': 'ONLY_L',
          },
          'fa_seeded_pub_covers_v1': true,
        }),
        'revision': 3,
        'updatedAt': tBase.add(const Duration(seconds: 20)).toIso8601String(),
      };
      final remoteRec = {
        'id': HourglassRepository.slicePubThumbsId,
        'content': jsonEncode({
          'thumbnailsBase64': {
            'pub_keep': 'K1',
            'pub_del': 'D1',
            'pub_upd': 'U2',
            'pub_both': 'R_NEW',
            'pub_only_r': 'ONLY_R',
          },
          'fa_seeded_pub_covers_v2': true,
        }),
        'revision': 2,
        'updatedAt': tBase.add(const Duration(seconds: 10)).toIso8601String(),
      };

      final res = SyncEngine.tryAutoMergeCollision(
        table: 'knowledge_notes',
        entityId: HourglassRepository.slicePubThumbsId,
        localData: localRec,
        remoteData: remoteRec,
        baseData: baseRec,
      );
      expect(res.hasConflict, isFalse);
      expect(res.mergedData['revision'], 3);
      final merged = jsonDecode(
        res.mergedData['content'] as String,
      ) as Map<String, dynamic>;
      final thumbs = (merged['thumbnailsBase64'] as Map).cast<String, String>();
      expect(thumbs['pub_keep'], 'K1');
      expect(thumbs.containsKey('pub_del'), isFalse);
      expect(thumbs['pub_upd'], 'U2');
      expect(thumbs['pub_both'], 'L_NEW');
      expect(thumbs['pub_only_l'], 'ONLY_L');
      expect(thumbs['pub_only_r'], 'ONLY_R');
      expect(merged['fa_seeded_pub_covers_v1'], isTrue);
      expect(merged['fa_seeded_pub_covers_v2'], isTrue);
    });

    test('HourglassSyncMerger mescla publicações (meses/linhas simuladas vs reais), territórios com boundaries/annotations e fallback JSON', () {
      final tLocal = DateTime.utc(2026, 12, 8, 10, 0);
      final tRemote = DateTime.utc(2026, 12, 8, 10, 5);

      final pubMerged = HourglassSyncMerger.mergeRecords(
        entityId: HourglassRepository.slicePublicationsId,
        localData: {
          'content': jsonEncode({
            'initialized': true,
            'fa_seeded_pub_covers_v1': true,
            'fa_s28_include_outros_v1': true,
            'categories': [
              {'id': 'cat_1', 'name': 'Bíblias'},
            ],
            'items': [
              {'id': 'pub_1', 'name': 'Bíblia Ticuna', 'includeInS28': true},
            ],
            'months': [
              {
                'month': '2026-10',
                'isCounted': true,
                'isSimulated': false,
                'studyWatchtowerRequested': 12,
                'workbookRequested': 0,
                'lines': [
                  {
                    'publicationId': 'pub_1',
                    'isSimulated': true,
                    'received': 0,
                  },
                  {
                    'publicationId': 'pub_2',
                    'isSimulated': false,
                    'received': 5,
                  },
                ],
              },
            ],
          }),
          'updatedAt': tLocal.toIso8601String(),
        },
        remoteData: {
          'content': jsonEncode({
            'initialized': false,
            'categories': [
              {'id': 'cat_1', 'name': 'Bíblias (Editado)'},
              {'id': 'cat_2', 'name': 'Folhetos'},
            ],
            'items': [
              {'id': 'pub_outros', 'name': 'Outros folhetos'},
            ],
            'months': [
              {
                'month': '2026-09',
                'isCounted': false,
                'isSimulated': false,
                'lines': const [],
              },
              {
                'month': '2026-10',
                'isCounted': false,
                'isSimulated': true,
                'studyWatchtowerRequested': 0,
                'workbookRequested': 15,
                'lines': [
                  {
                    'publicationId': 'pub_1',
                    'isSimulated': false,
                    'received': 20,
                  },
                  {
                    'publicationId': 'pub_2',
                    'isSimulated': false,
                    'received': 9,
                  },
                ],
              },
            ],
          }),
          'updatedAt': tRemote.toIso8601String(),
        },
      );
      final pubContent =
          jsonDecode(pubMerged['content'] as String) as Map<String, dynamic>;
      expect(pubContent['initialized'], isTrue);
      expect(pubContent['fa_seeded_pub_covers_v1'], isTrue);
      expect(pubContent['fa_s28_include_outros_v1'], isTrue);
      final months = (pubContent['months'] as List)
          .cast<Map<String, dynamic>>();
      expect(months.map((m) => m['month']), ['2026-09', '2026-10']);
      final oct = months[1];
      expect(oct['isCounted'], isTrue);
      expect(oct['isSimulated'], isFalse);
      expect(oct['studyWatchtowerRequested'], 12);
      expect(oct['workbookRequested'], 15);
      final octLines = (oct['lines'] as List).cast<Map<String, dynamic>>();
      expect(octLines[0]['isSimulated'], isFalse);
      expect(octLines[0]['received'], 20);
      expect(octLines[1]['received'], 9);

      final terrMerged = HourglassSyncMerger.mergeRecords(
        entityId: HourglassRepository.sliceTerritoriesId,
        localData: {
          'content': jsonEncode({
            'territories': [
              {
                'id': 1,
                'number': 'B01',
                'boundaries': '[[0,0],[1,1]]',
                'annotations': 'Nota local',
              },
            ],
            'territoryRecords': const [],
          }),
          'updatedAt': tLocal.toIso8601String(),
        },
        remoteData: {
          'content': jsonEncode({
            'territories': [
              {'id': 1, 'number': 'B01', 'boundaries': '', 'annotations': null},
            ],
            'territoryRecords': const [],
          }),
          'updatedAt': tRemote.toIso8601String(),
        },
      );
      final terrContent =
          jsonDecode(terrMerged['content'] as String) as Map<String, dynamic>;
      final t0 = (terrContent['territories'] as List).first as Map;
      expect(t0['boundaries'], '[[0,0],[1,1]]');
      expect(t0['annotations'], 'Nota local');

      final malformed = HourglassSyncMerger.mergeRecords(
        entityId: 'hourglass-custom-v1',
        localData: {'content': '{invalid-json'},
        remoteData: {
          'content': <Object?, Object?>{'note': null, 'ok': 'yes'},
        },
      );
      final malContent =
          jsonDecode(malformed['content'] as String) as Map<String, dynamic>;
      expect(malContent['ok'], 'yes');
      expect(malContent.containsKey('note'), isTrue);
    });

    test('HourglassSyncMerger mescla endereços, pessoas, estatísticas e meta sem perda', () {
      final tLocal = DateTime.utc(2026, 12, 8, 12, 0);
      final tRemote = DateTime.utc(2026, 12, 8, 11, 0);

      final addrRes = HourglassSyncMerger.mergeRecords(
        entityId: HourglassRepository.sliceAddressesId,
        localData: {
          'content': jsonEncode({
            'territoryAddresses': [
              {'id': 1, 'territory_id': 1, 'line1': 'Rua A'},
            ],
          }),
          'updatedAt': tLocal.toIso8601String(),
        },
        remoteData: {
          'content': jsonEncode({
            'territoryAddresses': [
              {'id': 2, 'territory_id': 1, 'line1': 'Rua B'},
            ],
          }),
          'updatedAt': tRemote.toIso8601String(),
        },
      );
      final addrList =
          (jsonDecode(addrRes['content'] as String)
                  as Map)['territoryAddresses']
              as List;
      expect(addrList.length, 2);

      final peopleRes = HourglassSyncMerger.mergeRecords(
        entityId: HourglassRepository.slicePeopleId,
        localData: {
          'content': jsonEncode({
            'publishers': [
              {'id': 1, 'name': 'Publicador 1'},
            ],
            'notPublishers': [
              {'id': 10, 'name': 'Contato 1'},
            ],
            'fa_seeded_pub_tags_v1': true,
          }),
          'updatedAt': tLocal.toIso8601String(),
        },
        remoteData: {
          'content': jsonEncode({
            'publishers': [
              {'id': 2, 'name': 'Publicador 2'},
            ],
            'notPublishers': [
              {'id': 11, 'name': 'Contato 2'},
            ],
          }),
          'updatedAt': tRemote.toIso8601String(),
        },
      );
      final peopleMap =
          jsonDecode(peopleRes['content'] as String) as Map<String, dynamic>;
      expect((peopleMap['publishers'] as List).length, 2);
      expect((peopleMap['notPublishers'] as List).length, 2);
      expect(peopleMap['fa_seeded_pub_tags_v1'], isTrue);

      final statsRes = HourglassSyncMerger.mergeRecords(
        entityId: HourglassRepository.sliceStatsId,
        localData: {
          'content': jsonEncode({
            'attendance': [
              {'month': '2026-10', 'attendanceGroupId': 1, 'weekend': 40},
            ],
            'attendanceGroups': const [],
            'reports': [
              {'id': 5, 'user_id': 1, 'year': 2026, 'month': 10, 'hours': 12},
              {'id': 0, 'user_id': 2, 'year': 2026, 'month': 10, 'hours': 8},
            ],
            'monthlyTotals': [
              {'month': '2026-10', 'publishers': 25},
            ],
            'fa_attendance_sheet_v2': true,
          }),
          'updatedAt': tLocal.toIso8601String(),
        },
        remoteData: {
          'content': jsonEncode({
            'attendance': [
              {'month': '2026-11', 'attendanceGroupId': 1, 'weekend': 45},
            ],
            'attendanceGroups': [
              {'id': 1, 'name': 'Grupo A'},
            ],
            'reports': [
              {'id': 6, 'user_id': 3, 'year': 2026, 'month': 10, 'hours': 15},
            ],
            'monthlyTotals': [
              {'month': '2026-11', 'publishers': 27},
            ],
          }),
          'updatedAt': tRemote.toIso8601String(),
        },
      );
      final statsMap =
          jsonDecode(statsRes['content'] as String) as Map<String, dynamic>;
      expect((statsMap['attendance'] as List).length, 2);
      expect((statsMap['attendanceGroups'] as List).length, 1);
      expect((statsMap['reports'] as List).length, 3);
      expect((statsMap['monthlyTotals'] as List).length, 2);
      expect(statsMap['fa_attendance_sheet_v2'], isTrue);

      final statsRemoteAtt = HourglassSyncMerger.mergeRecords(
        entityId: HourglassRepository.sliceStatsId,
        localData: {
          'content': jsonEncode({
            'attendanceGroups': [
              {'id': 1, 'name': 'Local'},
            ],
          }),
          'updatedAt': tRemote.toIso8601String(),
        },
        remoteData: {
          'content': jsonEncode({'attendanceGroups': const []}),
          'updatedAt': tLocal.toIso8601String(),
        },
      );
      expect(
        ((jsonDecode(statsRemoteAtt['content'] as String)
                    as Map)['attendanceGroups']
                as List)
            .first['name'],
        'Local',
      );

      final metaRes = HourglassSyncMerger.mergeRecords(
        entityId: HourglassRepository.sliceMetaId,
        localData: {
          'content': jsonEncode({
            'congregationName': 'Ticuna',
            'fsGroups': [
              {'id': 1, 'name': 'Grupo Betânia'},
            ],
            'addresses': [
              {'id': 100, 'line1': 'Sede'},
            ],
            'fa_city_census_sep_oct_2026_v1': true,
          }),
          'updatedAt': tLocal.toIso8601String(),
        },
        remoteData: {
          'content': jsonEncode({
            'fsGroups': [
              {'id': 2, 'name': 'Grupo Centro'},
            ],
            'addresses': [
              {'id': 101, 'line1': 'Anexo'},
            ],
          }),
          'updatedAt': tRemote.toIso8601String(),
        },
      );
      final metaMap =
          jsonDecode(metaRes['content'] as String) as Map<String, dynamic>;
      expect(metaMap['congregationName'], 'Ticuna');
      expect((metaMap['fsGroups'] as List).length, 2);
      expect((metaMap['addresses'] as List).length, 2);
      expect(metaMap['fa_city_census_sep_oct_2026_v1'], isTrue);

      final metaRulesRes = HourglassSyncMerger.mergeRecords(
        entityId: HourglassRepository.sliceMetaId,
        localData: {
          'content': jsonEncode({
            'rules': {
              'scReportTitle':
                  'RELATÓRIO VISITA DO SUPERINTENDENTE DE CIRCUITO',
              'whatsappStartMonth': '2026-06',
            },
          }),
          'updatedAt': tLocal.toIso8601String(),
        },
        remoteData: {
          'content': jsonEncode({'congregationName': 'Ticuna Remoto'}),
          'updatedAt': tRemote.toIso8601String(),
        },
      );
      final metaRulesMap =
          jsonDecode(metaRulesRes['content'] as String) as Map<String, dynamic>;
      expect(
        (metaRulesMap['rules'] as Map)['scReportTitle'],
        'RELATÓRIO VISITA DO SUPERINTENDENTE DE CIRCUITO',
      );

      final statsV3Res = HourglassSyncMerger.mergeRecords(
        entityId: HourglassRepository.sliceStatsId,
        localData: {
          'content': jsonEncode({'fa_attendance_sheet_v3': true}),
          'updatedAt': tLocal.toIso8601String(),
        },
        remoteData: {
          'content': jsonEncode({'fa_attendance_sheet_v2': true}),
          'updatedAt': tRemote.toIso8601String(),
        },
      );
      final statsV3Map =
          jsonDecode(statsV3Res['content'] as String) as Map<String, dynamic>;
      expect(statsV3Map['fa_attendance_sheet_v3'], isTrue);

      final pubDec25 = HourglassSyncMerger.mergeRecords(
        entityId: HourglassRepository.slicePublicationsId,
        localData: {
          'content': jsonEncode({
            'initialized': true,
            'fa_dec2025_inventory_v1': true,
            'months': [
              {
                'month': '2025-12',
                'lines': [
                  {'publicationId': 'pub_lff', 'closingStock': 54},
                  {'publicationId': 'pub_fg', 'closingStock': 5},
                ],
              },
            ],
          }),
          'updatedAt': tLocal.toIso8601String(),
        },
        remoteData: {
          'content': jsonEncode({
            'initialized': true,
            'months': [
              {
                'month': '2026-11',
                'lines': [
                  {'publicationId': 'pub_lff', 'closingStock': 77},
                ],
              },
            ],
          }),
          'updatedAt': tRemote.toIso8601String(),
        },
      );
      final pubDec25Map =
          jsonDecode(pubDec25['content'] as String) as Map<String, dynamic>;
      expect(pubDec25Map['fa_dec2025_inventory_v1'], isTrue);
    });
  });
}
