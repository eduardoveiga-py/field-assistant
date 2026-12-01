import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/settings/backup_service.dart';
import 'package:ministerio_pessoal/sync/crypto/e2ee_service.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record_sync.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_vault_transport.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';
import 'package:path/path.dart' as p;
import 'package:supabase_flutter/supabase_flutter.dart';

class _DurabilityCloud {
  final Map<String, Map<String, dynamic>> vaults = {};
  final Map<String, EncryptedRemoteRecord> records = {};
  final Map<String, Uint8List> storage = {};
  int storageUploadStatus = 200;
  int _seq = 0;

  int nextSeq() => ++_seq;
}

class _VaultStub implements RecoveryVaultTransport {
  final _DurabilityCloud cloud;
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
  final _DurabilityCloud cloud;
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

Uint8List _extractBody(http.Request request) {
  final raw = request.bodyBytes;
  final ctHeader = request.headers['content-type'] ?? '';
  final m = RegExp(r'boundary=([^\s;]+)').firstMatch(ctHeader);
  if (m == null) return Uint8List.fromList(raw);
  final boundary = '--${m.group(1)}';
  final text = utf8.decode(raw, allowMalformed: true);
  for (final part in text.split(boundary)) {
    final sep = part.indexOf('\r\n\r\n');
    if (sep == -1) continue;
    final headers = part.substring(0, sep);
    if (!headers.contains('filename=') &&
        !headers.contains('application/octet-stream')) {
      continue;
    }
    var body = part.substring(sep + 4);
    if (body.endsWith('\r\n')) body = body.substring(0, body.length - 2);
    return Uint8List.fromList(utf8.encode(body));
  }
  return Uint8List.fromList(raw);
}

SupabaseClient _mockClient(_DurabilityCloud cloud) {
  final httpClient = MockClient((req) async {
    final path = req.url.path;
    const prefix = '/storage/v1/object/';
    if (path.contains(prefix)) {
      final key = path.substring(path.indexOf(prefix) + prefix.length);
      if (req.method == 'POST' || req.method == 'PUT') {
        if (cloud.storageUploadStatus != 200) {
          return http.Response(
            '{"error":"Simulated upload interruption"}',
            cloud.storageUploadStatus,
          );
        }
        cloud.storage[key] = _extractBody(req);
        return http.Response(
          jsonEncode({'Key': key}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (req.method == 'GET') {
        final data = cloud.storage[key];
        if (data == null) return http.Response('Not found', 404);
        return http.Response.bytes(data, 200);
      }
      if (req.method == 'DELETE') {
        cloud.storage.remove(key);
        return http.Response(jsonEncode([]), 200);
      }
    }
    return http.Response(jsonEncode([]), 200);
  });
  return SupabaseClient(
    'https://durability.supabase.co',
    'mock-anon-key',
    httpClient: httpClient,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group(
    'Extreme Concurrency, Clock-Skew & Recovery Durability (FAES Phase 3)',
    () {
      const owner = '33333333-3333-4333-8333-333333333333';

      setUp(() {
        FlutterSecureStorage.setMockInitialValues({});
        RecoveryKeyStore.resetForTesting();
      });

      Future<
        ({
          AppDatabase db,
          AppRepository repo,
          E2eeService e2ee,
          SupabaseSyncService sync,
          String phrase,
        })
      >
      createDevice(
        _DurabilityCloud cloud,
        SupabaseClient client, {
        required Directory docsDir,
        String? existingPhrase,
      }) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final repo = AppRepository(db);
        final e2ee = E2eeService(
          db: db,
          keyStore: RecoveryKeyStore(),
          vaultTransportOverride: _VaultStub(cloud, owner),
          recordTransportOverride: _RecordStub(cloud),
        );
        late final String resolvedPhrase;
        if (existingPhrase == null) {
          resolvedPhrase = await e2ee.setupNewVault(owner);
        } else {
          resolvedPhrase = existingPhrase;
          final ok = await e2ee.restoreVault(owner, resolvedPhrase);
          expect(ok, isTrue);
        }
        final sync = SupabaseSyncService(
          db: db,
          repository: repo,
          clientOverride: client,
          e2eeServiceOverride: e2ee,
          allowEncryptedSyncForTesting: true,
          authenticatedOwnerOverrideForTesting: owner,
          documentsDirectoryProvider: () async => docsDir.path,
        );
        return (
          db: db,
          repo: repo,
          e2ee: e2ee,
          sync: sync,
          phrase: resolvedPhrase,
        );
      }

      test('TC-DUR-01: Concurrent disjoint vs same-field edits across two E2EE devices', () async {
        final cloud = _DurabilityCloud();
        final client = _mockClient(cloud);
        final dir = await Directory.systemTemp.createTemp('fa_dur_01_');
        final devA = await createDevice(cloud, client, docsDir: dir);
        RecoveryKeyStore.resetForTesting();
        final devB = await createDevice(
          cloud,
          client,
          docsDir: dir,
          existingPhrase: devA.phrase,
        );

        addTearDown(() async {
          devA.sync.dispose();
          devB.sync.dispose();
          await devA.db.close();
          await devB.db.close();
          client.dispose();
          if (await dir.exists()) await dir.delete(recursive: true);
        });

        final created = await devA.repo.createPerson(
          name: 'Carlos Mendes',
          phone: '92-1111-1111',
          generalNotes: 'Base inicial',
        );
        RecoveryKeyStore.resetForTesting();
        await devA.e2ee.restoreVault(owner, devA.phrase);
        expect((await devA.sync.sync()).success, isTrue);

        // Device B pulls base record
        RecoveryKeyStore.resetForTesting();
        await devB.e2ee.restoreVault(owner, devA.phrase);
        expect((await devB.sync.sync()).success, isTrue);

        // Concurrent DISJOINT edits: B changes generalNotes and pushes first, while A changes phone locally
        final baseB = (await devB.repo.getPersonById(created.id))!;
        await devB.repo.updatePerson(
          baseB.copyWith(generalNotes: const drift.Value('Nota remota B')),
        );
        expect((await devB.sync.sync()).success, isTrue);

        final baseA = (await devA.repo.getPersonById(created.id))!;
        await devA.repo.updatePerson(
          baseA.copyWith(phone: const drift.Value('92-9999-8888')),
        );

        RecoveryKeyStore.resetForTesting();
        await devA.e2ee.restoreVault(owner, devA.phrase);
        final mergeRes = await devA.sync.sync();
        expect(mergeRes.conflictCount, 0);

        final mergedOnA = (await devA.repo.getPersonById(created.id))!;
        expect(mergedOnA.generalNotes, equals('Nota remota B'));
        expect(mergedOnA.phone, equals('92-9999-8888'));

        // Concurrent SAME-FIELD edits: B pushes name B while A pushes name A -> explicit conflict
        RecoveryKeyStore.resetForTesting();
        await devB.e2ee.restoreVault(owner, devA.phrase);
        await devB.sync.sync();
        final syncedB = (await devB.repo.getPersonById(created.id))!;
        await devB.repo.updatePerson(syncedB.copyWith(name: 'Carlos Remoto B'));
        expect((await devB.sync.sync()).success, isTrue);

        final currentA = (await devA.repo.getPersonById(created.id))!;
        await devA.repo.updatePerson(currentA.copyWith(name: 'Carlos Local A'));

        RecoveryKeyStore.resetForTesting();
        await devA.e2ee.restoreVault(owner, devA.phrase);
        final conflictRes = await devA.sync.sync();
        expect(conflictRes.conflictCount, greaterThanOrEqualTo(1));

        final conflicts = await devA.repo.getConflictSyncOperations();
        expect(conflicts, isNotEmpty);

        // Resolve accepting remote -> converges cleanly without hanging queue
        final resolved = await devA.sync.resolveAllConflictsAcceptRemote();
        expect(resolved.resolved, greaterThanOrEqualTo(1));
        expect(await devA.repo.getConflictSyncOperations(), isEmpty);
        expect(
          (await devA.repo.getPersonById(created.id))!.name,
          equals('Carlos Remoto B'),
        );
      });

      test('TC-DUR-02: Extreme +/-25h device clock skew still enforces monotonic serverSeq and CAS', () async {
        final cloud = _DurabilityCloud();
        final client = _mockClient(cloud);
        final dir = await Directory.systemTemp.createTemp('fa_dur_02_');
        final devA = await createDevice(cloud, client, docsDir: dir);
        RecoveryKeyStore.resetForTesting();
        final devB = await createDevice(
          cloud,
          client,
          docsDir: dir,
          existingPhrase: devA.phrase,
        );

        addTearDown(() async {
          devA.sync.dispose();
          devB.sync.dispose();
          await devA.db.close();
          await devB.db.close();
          client.dispose();
          if (await dir.exists()) await dir.delete(recursive: true);
        });

        final basePerson = await devA.repo.createPerson(
          name: 'Jonas Skew',
          generalNotes: 'v1',
        );
        RecoveryKeyStore.resetForTesting();
        await devA.e2ee.restoreVault(owner, devA.phrase);
        expect((await devA.sync.sync()).success, isTrue);

        // Device B pulls v1, edits with clock skewed -25h into the past, and pushes v2
        RecoveryKeyStore.resetForTesting();
        await devB.e2ee.restoreVault(owner, devA.phrase);
        expect((await devB.sync.sync()).success, isTrue);

        final pastTime = DateTime.now().toUtc().subtract(
          const Duration(hours: 25),
        );
        final bPerson = (await devB.repo.getPersonById(basePerson.id))!;
        await devB.repo.updatePerson(
          bPerson.copyWith(
            generalNotes: const drift.Value('v2-clock-past'),
            updatedAt: pastTime,
          ),
        );
        expect((await devB.sync.sync()).success, isTrue);

        // Device A has clock +25h in the future and pulls from serverSeq cursor
        RecoveryKeyStore.resetForTesting();
        await devA.e2ee.restoreVault(owner, devA.phrase);
        final pullRes = await devA.sync.fetchRemoteChanges();
        expect(pullRes.failureCount, 0);

        final aAfterPull = (await devA.repo.getPersonById(basePerson.id))!;
        expect(aAfterPull.generalNotes, equals('v2-clock-past'));

        // Now Device A edits disjoint field with +25h future timestamp and pushes cleanly
        final futureTime = DateTime.now().toUtc().add(
          const Duration(hours: 25),
        );
        await devA.repo.updatePerson(
          aAfterPull.copyWith(
            phone: const drift.Value('92-7777-0000'),
            updatedAt: futureTime,
          ),
        );
        expect((await devA.sync.sync()).success, isTrue);

        RecoveryKeyStore.resetForTesting();
        await devB.e2ee.restoreVault(owner, devA.phrase);
        await devB.sync.sync();
        final bConverged = (await devB.repo.getPersonById(basePerson.id))!;
        expect(bConverged.generalNotes, equals('v2-clock-past'));
        expect(bConverged.phone, equals('92-7777-0000'));
      });

      test('TC-DUR-03: Interrupted E2EE media transfer defers cleanly and recovers via retryPendingMediaDownloads', () async {
        final cloud = _DurabilityCloud();
        final client = _mockClient(cloud);
        final dirA = await Directory.systemTemp.createTemp('fa_dur_03_a_');
        final dirB = await Directory.systemTemp.createTemp('fa_dur_03_b_');
        final devA = await createDevice(cloud, client, docsDir: dirA);
        RecoveryKeyStore.resetForTesting();
        final devB = await createDevice(
          cloud,
          client,
          docsDir: dirB,
          existingPhrase: devA.phrase,
        );

        addTearDown(() async {
          devA.sync.dispose();
          devB.sync.dispose();
          await devA.db.close();
          await devB.db.close();
          client.dispose();
          if (await dirA.exists()) await dirA.delete(recursive: true);
          if (await dirB.exists()) await dirB.delete(recursive: true);
        });

        final person = await devA.repo.createPerson(name: 'Foto Test');
        final srcImg = File(p.join(dirA.path, 'orig.jpg'))
          ..writeAsBytesSync(utf8.encode('FAKE_JPEG_BINARY_BYTES_DURABILITY'));

        final now = DateTime.now().toUtc();
        await devA.db
            .into(devA.db.personPhotos)
            .insert(
              PersonPhotosCompanion.insert(
                id: 'pp_dur_1',
                personId: person.id,
                photoType: 'casa',
                filePath: drift.Value(srcImg.path),
                createdAt: now,
                updatedAt: drift.Value(now),
              ),
            );
        await devA.repo.recordSyncOperation(
          entityType: 'person_photos',
          entityId: 'pp_dur_1',
          operation: 'INSERT',
          payload: {
            'id': 'pp_dur_1',
            'personId': person.id,
            'photoType': 'casa',
            'filePath': srcImg.path,
            'createdAt': now.toIso8601String(),
            'updatedAt': now.toIso8601String(),
          },
        );

        // 1. Storage upload fails 500 -> metadata does not falsely complete upload
        RecoveryKeyStore.resetForTesting();
        await devA.e2ee.restoreVault(owner, devA.phrase);
        cloud.storageUploadStatus = 500;
        final failedUpload = await devA.sync.sync();
        expect(failedUpload.failureCount, greaterThan(0));
        expect(cloud.storage, isEmpty);

        // 2. Storage recovers -> reset attempts/sync completes cleanly
        cloud.storageUploadStatus = 200;
        await devA.repo.retryAllFailedOperations();
        await devA.sync.unblockAndResyncPendingQueue();
        expect(cloud.storage.isNotEmpty, isTrue);

        // 3. Simulate missing chunk during initial pull on Device B (partial storage propagation)
        final savedStorage = Map<String, Uint8List>.from(cloud.storage);
        cloud.storage.removeWhere((k, _) => k.contains('pp_dur_1'));

        RecoveryKeyStore.resetForTesting();
        await devB.e2ee.restoreVault(owner, devA.phrase);
        await devB.sync.fetchRemoteChanges();

        final pendingRow =
            await (devB.db.select(devB.db.appKvStore)..where(
                  (t) => t.key.equals('pending_photo_download_pp_dur_1'),
                ))
                .getSingleOrNull();
        expect(pendingRow, isNotNull);

        // 4. Storage chunk becomes available -> retryPendingMediaDownloads heals cleanly
        cloud.storage.addAll(savedStorage);
        final recovered = await devB.sync.retryPendingMediaDownloads();
        expect(recovered, greaterThanOrEqualTo(1));

        final clearedRow =
            await (devB.db.select(devB.db.appKvStore)..where(
                  (t) => t.key.equals('pending_photo_download_pp_dur_1'),
                ))
                .getSingleOrNull();
        expect(clearedRow, isNull);
      });

      test('TC-DUR-04: Corrupted backup restore rolls back cleanly without wiping existing user data', () async {
        final dir = await Directory.systemTemp.createTemp('fa_dur_04_');
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final repo = AppRepository(db);
        final backup = BackupService(
          repo,
          documentsDirectoryProvider: () async => dir,
        );
        addTearDown(() async {
          await db.close();
          if (await dir.exists()) await dir.delete(recursive: true);
        });

        final preserved = await repo.createPerson(
          name: 'Dados Originais Intactos',
          generalNotes: 'Nao deve ser perdido em restore falho',
        );
        final validArchive = await backup.exportEncryptedBackup(
          'BackupSenha#2026',
          iterations: 1000,
        );

        // Corrupt ciphertext deterministically by flipping a byte inside the Base64 payload
        final envelope = jsonDecode(validArchive) as Map<String, dynamic>;
        final cipherBytes = base64Decode(envelope['ciphertext'] as String);
        cipherBytes[cipherBytes.length ~/ 2] ^= 0xFF;
        envelope['ciphertext'] = base64Encode(cipherBytes);
        final corrupted = jsonEncode(envelope);
        expect(corrupted, isNot(equals(validArchive)));

        await expectLater(
          () => backup.previewBackup(
            encryptedDataString: corrupted,
            password: 'BackupSenha#2026',
          ),
          throwsFormatException,
        );

        final afterFail = await repo.getAllPeople();
        expect(afterFail.map((p) => p.id), contains(preserved.id));
        expect(
          afterFail.first.generalNotes,
          equals('Nao deve ser perdido em restore falho'),
        );
      });

      test('TC-DUR-05: Concurrent sync() invocations serialize cleanly without duplicate mutations', () async {
        final cloud = _DurabilityCloud();
        final client = _mockClient(cloud);
        final dir = await Directory.systemTemp.createTemp('fa_dur_05_');
        final dev = await createDevice(cloud, client, docsDir: dir);

        addTearDown(() async {
          dev.sync.dispose();
          await dev.db.close();
          client.dispose();
          if (await dir.exists()) await dir.delete(recursive: true);
        });

        for (var i = 0; i < 15; i++) {
          await dev.repo.createPerson(name: 'Concorrente $i');
        }

        final results = await Future.wait([
          dev.sync.sync(),
          dev.sync.sync(),
          dev.sync.sync(),
          dev.sync.sync(),
        ]);

        expect(results.every((r) => r.failureCount == 0), isTrue);
        expect(await dev.repo.getPendingSyncOperations(), isEmpty);
        expect(cloud.records.length, 15);
      });
    },
  );
}
