import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/google/google_drive_appdata_service.dart';
import 'package:ministerio_pessoal/sync/crypto/e2ee_service.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_media_transfer.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record_sync.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_vault_transport.dart';
import 'package:ministerio_pessoal/sync/gdrive_e2ee_media_bridge.dart';
import 'package:ministerio_pessoal/sync/supabase_media_migration_service.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';
import 'package:path/path.dart' as p;
import 'package:supabase_flutter/supabase_flutter.dart';

class _MemRecordTransport implements PaginatedEncryptedRecordTransport {
  int _seq = 1;
  final Map<String, EncryptedRemoteRecord> rows = {};

  @override
  Future<EncryptedRemoteRecord?> fetch(String route) async => rows[route];

  @override
  Future<EncryptedWriteResult> compareAndSwap({
    required String route,
    required int expectedRevision,
    required Map<String, dynamic> envelope,
  }) async {
    final cur = rows[route];
    final rev = cur?.revision ?? 0;
    if (rev != expectedRevision) {
      return EncryptedWriteResult(success: false, revision: rev);
    }
    final nextRev = expectedRevision + 1;
    final seq = _seq++;
    rows[route] = EncryptedRemoteRecord(
      route: route,
      revision: nextRev,
      serverSeq: seq,
      envelope: Map<String, dynamic>.from(envelope),
    );
    return EncryptedWriteResult(
      success: true,
      revision: nextRev,
      serverSeq: seq,
    );
  }

  @override
  Future<List<EncryptedRemoteRecord>> pullSince({
    required int sinceSeq,
    int limit = 100,
  }) async => const [];
}

class _MemVaultTransport implements RecoveryVaultTransport {
  final Map<String, Map<String, dynamic>> vaults = {};
  final String owner;

  _MemVaultTransport(this.owner);

  @override
  Future<Map<String, dynamic>?> fetch() async => vaults[owner];

  @override
  Future<bool> createIfAbsent(Map<String, dynamic> proposed) async {
    if (vaults.containsKey(owner)) return false;
    vaults[owner] = Map<String, dynamic>.from(proposed);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ownerId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    RecoveryKeyStore.resetForTesting();
  });

  test('migra mídia legada do Supabase Storage -> Google Drive com verificação SHA-256 e aborta deleção se Drive falhar', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = AppRepository(db);

    final storageObjects = <String, Uint8List>{};
    final deleteRequests = <String>[];

    Uint8List extractMultipartOrRawBody(http.Request request) {
      final raw = request.bodyBytes;
      final contentType = request.headers['content-type'] ?? '';
      if (!contentType.contains('multipart/')) {
        return Uint8List.fromList(raw);
      }
      final boundaryMatch = RegExp(r'boundary=([^\s;]+)')
          .firstMatch(contentType);
      if (boundaryMatch == null) return Uint8List.fromList(raw);
      final boundary = '--${boundaryMatch.group(1)!.replaceAll('"', '')}';
      final text = latin1.decode(raw);
      final parts = text.split(boundary);
      for (var i = parts.length - 1; i >= 0; i--) {
        final part = parts[i];
        if (part.trim().isEmpty || part.trim() == '--') continue;
        var sep = part.indexOf('\r\n\r\n');
        var sepLen = 4;
        if (sep == -1) {
          sep = part.indexOf('\n\n');
          sepLen = 2;
        }
        if (sep == -1) continue;
        final headers = part.substring(0, sep).toLowerCase();
        if (headers.contains('application/json')) continue;
        var body = part.substring(sep + sepLen);
        if (body.endsWith('\r\n')) {
          body = body.substring(0, body.length - 2);
        } else if (body.endsWith('\n')) {
          body = body.substring(0, body.length - 1);
        }
        if (headers.contains('content-transfer-encoding: base64')) {
          return Uint8List.fromList(base64Decode(body.trim()));
        }
        return Uint8List.fromList(latin1.encode(body));
      }
      return Uint8List.fromList(raw);
    }

    final fakeSupa = SupabaseClient(
      'https://example.supabase.co',
      'anon-key',
      httpClient: MockClient((req) async {
        final urlStr = req.url.toString();
        if (req.method == 'POST' && urlStr.contains('/storage/v1/object/')) {
          final key = req.url.path.split('/storage/v1/object/').last;
          storageObjects[key] = extractMultipartOrRawBody(req);
          return http.Response(jsonEncode({'Key': key}), 200);
        }
        if (req.method == 'GET' && urlStr.contains('/storage/v1/object/')) {
          final key = req.url.path.split('/storage/v1/object/').last;
          final bytes = storageObjects[key];
          if (bytes == null) return http.Response('Missing', 404);
          return http.Response.bytes(bytes, 200);
        }
        if (req.method == 'DELETE' && urlStr.contains('/storage/v1/object/')) {
          final bodyText = utf8.decode(req.bodyBytes);
          deleteRequests.add(bodyText);
          return http.Response(jsonEncode([]), 200);
        }
        return http.Response('Unhandled $urlStr', 400);
      }),
    );

    final recTransport = _MemRecordTransport();
    final vaultTransport = _MemVaultTransport(ownerId);
    final e2ee = E2eeService(
      client: fakeSupa,
      db: db,
      vaultTransportOverride: vaultTransport,
      recordTransportOverride: recTransport,
    );
    await e2ee.setupNewVault(ownerId);
    final key = (await e2ee.getKey(ownerId))!;

    const docId = 'legacy_doc_1';
    final now = DateTime.now().toUtc();
    await db
        .into(db.knowledgeDocuments)
        .insert(
          KnowledgeDocumentsCompanion.insert(
            id: docId,
            title: 'Relatório Legado',
            fileName: 'relatorio_legado.pdf',
            fileType: 'pdf',
            fileSize: 32,
            filePath: 'e2ee://knowledge_vault/$docId',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'e2ee_media_version_v1_knowledge_documents_$docId',
            value: '1700000001',
            updatedAt: Value(now),
          ),
        );

    final transfer = EncryptedMediaTransfer(
      client: fakeSupa,
      owner: ownerId,
      key: key,
    );
    final legacyPlaintext = Uint8List.fromList(
      utf8.encode('conteudo pdf legado secreto 123'),
    );
    await transfer.uploadEncrypted(
      bucket: 'knowledge_vault',
      mediaId: docId,
      plaintextBytes: legacyPlaintext,
      versionId: '1700000001',
    );
    expect(storageObjects, isNotEmpty);

    const service = SupabaseMediaMigrationService();
    final candidates = await service.inspectMigratableSupabaseMedia(db);
    expect(candidates.length, 1);
    expect(candidates.first.entityId, docId);

    // 1) Simula falha no upload para o Google Drive -> NÃO pode apagar nada do Supabase
    final failingBridge = GdriveE2eeMediaBridge(
      driveFactory: (_) => GoogleDriveAppDataService(
        tokenProvider: ({bool interactive = false}) async => null,
      ),
    );
    final failReport = await service.migrateLegacyMediaToDrive(
      db: db,
      repository: repo,
      e2eeService: e2ee,
      ownerId: ownerId,
      legacyTransfer: transfer,
      loadLocalMap: (t, id) async => {'id': id, 'title': 'Relatório Legado'},
      gdriveBridge: failingBridge,
    );
    expect(failReport.migratedCount, 0);
    expect(failReport.supabaseDeletedCount, 0);
    expect(failReport.hasErrors, isTrue);
    expect(deleteRequests, isEmpty);

    // 2) Agora Drive online -> sobe cifrado, verifica roundtrip SHA-256, publica CAS e só então remove Supabase
    final driveBlobs = <String, Uint8List>{};
    final workingBridge = GdriveE2eeMediaBridge(
      driveFactory: (_) => GoogleDriveAppDataService(
        tokenProvider: ({bool interactive = false}) async => 'tok-ok',
        httpClient: MockClient((req) async {
          if (req.method == 'POST') {
            final bytes = extractMultipartOrRawBody(req);
            driveBlobs['drv_migrated_1'] = bytes;
            return http.Response(
              jsonEncode({'id': 'drv_migrated_1', 'size': '${bytes.length}'}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.method == 'GET') {
            return http.Response.bytes(
              driveBlobs['drv_migrated_1']!,
              200,
              headers: {'content-type': 'application/octet-stream'},
            );
          }
          return http.Response('', 400);
        }),
      ),
    );

    final okReport = await service.migrateLegacyMediaToDrive(
      db: db,
      repository: repo,
      e2eeService: e2ee,
      ownerId: ownerId,
      legacyTransfer: transfer,
      loadLocalMap: (t, id) async => {
        'id': id,
        'title': 'Relatório Legado',
        'fileName': 'relatorio_legado.pdf',
        'fileType': 'pdf',
        'fileSize': legacyPlaintext.length,
        'filePath': 'e2ee://knowledge_vault/$docId',
      },
      gdriveBridge: workingBridge,
    );
    expect(okReport.migratedCount, 1);
    expect(okReport.supabaseDeletedCount, 1);
    expect(okReport.hasErrors, isFalse);
    expect(deleteRequests, isNotEmpty);

    final driveRef = await GdriveE2eeMediaBridge.loadReference(
      db,
      'knowledge_documents',
      docId,
    );
    expect(driveRef?.fileId, 'drv_migrated_1');

    expect(await service.inspectMigratableSupabaseMedia(db), isEmpty);
  });

  test('migra voice_notes, ticuna_words/phrases, person_photos e valida travas (cofre fechado, SHA-256, conflito CAS)', () async {
    final tmpDir = Directory.systemTemp.createTempSync('fa_mig_all_');
    addTearDown(() => tmpDir.deleteSync(recursive: true));

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = AppRepository(db);

    final recTransport = _MemRecordTransport();
    final vaultTransport = _MemVaultTransport(ownerId);
    final fakeSupa = SupabaseClient(
      'https://example.supabase.co',
      'anon-key',
      httpClient: MockClient((req) async {
        if (req.method == 'DELETE') return http.Response('[]', 200);
        return http.Response('Missing', 404);
      }),
    );

    const service = SupabaseMediaMigrationService();

    // Sem itens migraveis -> relatório zerado
    final emptyReport = await service.migrateLegacyMediaToDrive(
      db: db,
      repository: repo,
      e2eeService: E2eeService(
        client: fakeSupa,
        db: db,
        vaultTransportOverride: vaultTransport,
        recordTransportOverride: recTransport,
      ),
      ownerId: ownerId,
      legacyTransfer: null,
      loadLocalMap: (_, _) async => null,
    );
    expect(emptyReport.totalCandidates, 0);

    // Popula registros locais em todas as 5 tabelas de mídia
    final now = DateTime.now().toUtc();
    const personId = 'mig_person_1';
    await db
        .into(db.people)
        .insert(
          PeopleCompanion.insert(
            id: personId,
            name: 'Contato Migração',
            firstContactAt: now,
            createdAt: now,
            updatedAt: now,
          ),
        );

    final audioVnFile = File(p.join(tmpDir.path, 'mig_vn.m4a'))
      ..writeAsBytesSync(Uint8List.fromList(utf8.encode('voice-note-local')));
    final audioWordFile = File(p.join(tmpDir.path, 'mig_word.m4a'))
      ..writeAsBytesSync(Uint8List.fromList(utf8.encode('ticuna-word-local')));
    final audioPhraseFile = File(
      p.join(tmpDir.path, 'mig_phrase.m4a'),
    )..writeAsBytesSync(Uint8List.fromList(utf8.encode('ticuna-phrase-local')));
    final photoFile = File(p.join(tmpDir.path, 'mig_photo.jpg'))
      ..writeAsBytesSync(Uint8List.fromList([10, 20, 30, 40]));

    await db
        .into(db.voiceNotes)
        .insert(
          VoiceNotesCompanion.insert(
            id: 'vn_m1',
            personId: personId,
            audioFilePath: Value(audioVnFile.path),
            transcription: 'Nota migrada',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.ticunaWords)
        .insert(
          TicunaWordsCompanion.insert(
            id: 'tw_m1',
            word: 'Wüi',
            translation: 'Um',
            audioPath: Value(audioWordFile.path),
            createdAt: now.toIso8601String(),
            updatedAt: now.toIso8601String(),
          ),
        );
    await db
        .into(db.ticunaPhrases)
        .insert(
          TicunaPhrasesCompanion.insert(
            id: 'tp_m1',
            phrase: 'Taü',
            translation: 'Bom dia',
            audioPath: Value(audioPhraseFile.path),
            createdAt: now.toIso8601String(),
            updatedAt: now.toIso8601String(),
          ),
        );
    await db
        .into(db.knowledgeDocuments)
        .insert(
          KnowledgeDocumentsCompanion.insert(
            id: 'kd_m1',
            title: 'Doc KV',
            fileName: 'doc_kv.pdf',
            fileType: 'pdf',
            fileSize: 8,
            filePath: 'e2ee://knowledge_vault/kd_m1',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'doc_bytes_kd_m1',
            value: base64Encode(utf8.encode('kv-doc-data')),
            updatedAt: Value(now),
          ),
        );
    // Fotos: uma com filePath local, outra com data:image/jpeg, outra base64 puro, e uma ausente (e2ee:// sem arquivo -> skip)
    await db
        .into(db.personPhotos)
        .insert(
          PersonPhotosCompanion.insert(
            id: 'ph_file',
            personId: personId,
            photoType: 'casa',
            filePath: Value(photoFile.path),
            createdAt: now,
          ),
        );
    await db
        .into(db.personPhotos)
        .insert(
          PersonPhotosCompanion.insert(
            id: 'ph_data',
            personId: personId,
            photoType: 'casa',
            imageData: Value(
              'data:image/jpeg;base64,${base64Encode([1, 3, 5, 7])}',
            ),
            createdAt: now,
          ),
        );
    await db
        .into(db.personPhotos)
        .insert(
          PersonPhotosCompanion.insert(
            id: 'ph_rawb64',
            personId: personId,
            photoType: 'casa',
            imageData: Value(base64Encode([9, 8, 7])),
            createdAt: now,
          ),
        );
    for (final key in [
      'e2ee_media_version_v1_voice_notes_vn_m1',
      'e2ee_media_version_v1_ticuna_words_tw_m1',
      'e2ee_media_version_v1_ticuna_phrases_tp_m1',
      'e2ee_media_version_v1_person_photos_ph_file',
      'e2ee_media_version_v1_person_photos_ph_data',
      'e2ee_media_version_v1_person_photos_ph_rawb64',
    ]) {
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: key,
              value: '1700000100',
              updatedAt: Value(now),
            ),
          );
    }

    final candidates = await service.inspectMigratableSupabaseMedia(db);
    expect(candidates.length, 7);

    // Cofre fechado -> aborta sem migrar
    final lockedE2ee = E2eeService(
      client: fakeSupa,
      db: db,
      vaultTransportOverride: vaultTransport,
      recordTransportOverride: recTransport,
    );
    final lockedReport = await service.migrateLegacyMediaToDrive(
      db: db,
      repository: repo,
      e2eeService: lockedE2ee,
      ownerId: ownerId,
      legacyTransfer: null,
      loadLocalMap: (_, _) async => null,
    );
    expect(lockedReport.hasErrors, isTrue);
    expect(lockedReport.skippedCount, 7);

    // Unlock vault -> executa migração com progresso para os 7 itens com bytes
    await lockedE2ee.setupNewVault(ownerId);
    final key = (await lockedE2ee.getKey(ownerId))!;

    final driveBlobs = <String, Uint8List>{};
    var driveSeq = 0;
    final okBridge = GdriveE2eeMediaBridge(
      driveFactory: (_) => GoogleDriveAppDataService(
        tokenProvider: ({bool interactive = false}) async => 'tok-ok',
        httpClient: MockClient((req) async {
          if (req.method == 'POST') {
            final id = 'drv_all_${++driveSeq}';
            final raw = req.bodyBytes;
            final bMatch = RegExp(r'boundary=([^\s;]+)')
                .firstMatch(req.headers['content-type'] ?? '');
            Uint8List payloadBytes = Uint8List.fromList(raw);
            if (bMatch != null) {
              final boundary = '--${bMatch.group(1)!.replaceAll('"', '')}';
              final parts = latin1.decode(raw).split(boundary);
              for (var i = parts.length - 1; i >= 0; i--) {
                final part = parts[i];
                if (part.trim().isEmpty || part.trim() == '--') continue;
                var sep = part.indexOf('\r\n\r\n');
                var sepLen = 4;
                if (sep == -1) {
                  sep = part.indexOf('\n\n');
                  sepLen = 2;
                }
                if (sep == -1) continue;
                final headers = part.substring(0, sep).toLowerCase();
                if (headers.contains('application/json')) {
                  continue;
                }
                var body = part.substring(sep + sepLen);
                if (body.endsWith('\r\n')) {
                  body = body.substring(0, body.length - 2);
                } else if (body.endsWith('\n')) {
                  body = body.substring(0, body.length - 1);
                }
                payloadBytes =
                    headers.contains('content-transfer-encoding: base64')
                    ? Uint8List.fromList(base64Decode(body.trim()))
                    : Uint8List.fromList(latin1.encode(body));
                break;
              }
            }
            driveBlobs[id] = payloadBytes;
            return http.Response(
              jsonEncode({'id': id, 'size': '${payloadBytes.length}'}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.method == 'GET') {
            final id = req.url.pathSegments.last;
            return http.Response.bytes(
              driveBlobs[id]!,
              200,
              headers: {'content-type': 'application/octet-stream'},
            );
          }
          return http.Response('', 400);
        }),
      ),
    );

    final progressLabels = <String>[];
    final transfer = EncryptedMediaTransfer(
      client: fakeSupa,
      owner: ownerId,
      key: key,
    );
    final syncService = SupabaseSyncService(
      db: db,
      repository: repo,
      supabaseUrl: 'https://example.supabase.co',
      supabaseAnonKey: 'anon-key',
      clientOverride: fakeSupa,
      allowEncryptedSyncForTesting: true,
      authenticatedOwnerOverrideForTesting: ownerId,
      e2eeServiceOverride: lockedE2ee,
      gdriveMediaBridgeOverride: okBridge,
    );

    final unauthReport = await syncService.migrateLegacySupabaseMediaToDrive(
      ownerIdOverride: '',
      onProgress: (_, _, label) => progressLabels.add(label),
    );
    expect(unauthReport.migratedCount, 7);
    expect(unauthReport.hasErrors, isFalse);
    expect(progressLabels.length, 7);

    // Item sem bytes locais nem transferência remota -> skippedCount == 1
    await db
        .into(db.personPhotos)
        .insert(
          PersonPhotosCompanion.insert(
            id: 'ph_skip',
            personId: personId,
            photoType: 'casa',
            filePath: const Value('e2ee://person_photos/ph_skip'),
            createdAt: now,
          ),
        );
    final skipReport = await service.migrateLegacyMediaToDrive(
      db: db,
      repository: repo,
      e2eeService: lockedE2ee,
      ownerId: ownerId,
      legacyTransfer: null,
      loadLocalMap: (_, _) async => null,
      gdriveBridge: okBridge,
    );
    expect(skipReport.skippedCount, 1);
    expect(skipReport.hasErrors, isFalse);
    await (db.delete(
      db.personPhotos,
    )..where((t) => t.id.equals('ph_skip'))).go();

    // Simula item com falha na verificação SHA-256 pós-upload e conflito CAS
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'e2ee_media_version_v1_voice_notes_vn_m1',
            value: '1700000199',
            updatedAt: Value(now),
          ),
        );
    // Remove ref para entrar novamente nos candidatos
    await (db.delete(db.appKvStore)..where(
          (t) => t.key.equals(
            GdriveE2eeMediaBridge.refKvKey('voice_notes', 'vn_m1'),
          ),
        ))
        .go();

    final corruptRoundtripBridge = _CorruptVerifyBridge(okBridge);
    final shaFailReport = await service.migrateLegacyMediaToDrive(
      db: db,
      repository: repo,
      e2eeService: lockedE2ee,
      ownerId: ownerId,
      legacyTransfer: transfer,
      loadLocalMap: (t, id) async => {'id': id, 'transcription': 'x'},
      gdriveBridge: corruptRoundtripBridge,
      onProgress: (_, _, label) => progressLabels.add(label),
    );
    expect(shaFailReport.hasErrors, isTrue);
    expect(
      shaFailReport.failures.first.error,
      contains('Falha na prova SHA-256'),
    );
    expect(progressLabels, isNotEmpty);

    // Wrapper exige conta Supabase conectada quando não há sessão nem owner autenticado
    final noOwnerSync = SupabaseSyncService(
      db: db,
      repository: repo,
      supabaseUrl: 'https://example.supabase.co',
      supabaseAnonKey: 'anon-key',
      clientOverride: fakeSupa,
      e2eeServiceOverride: lockedE2ee,
      gdriveMediaBridgeOverride: okBridge,
    );
    final noAuthReport = await noOwnerSync.migrateLegacySupabaseMediaToDrive();
    expect(noAuthReport.hasErrors, isTrue);
    expect(
      noAuthReport.failures.first.error,
      contains('Conecte sua conta Supabase'),
    );

    // Conflito CAS quando servidor já avançou revisão da rota (re-habilita vn_m1 limpando ref anterior do teste SHA)
    await (db.delete(db.appKvStore)..where(
          (t) => t.key.equals(
            GdriveE2eeMediaBridge.refKvKey('voice_notes', 'vn_m1'),
          ),
        ))
        .go();
    final staleCheckpoint = await lockedE2ee.getCheckpoint(ownerId);
    expect(staleCheckpoint, isNotNull);
    final route = await EncryptedRecord.route(
      key: key,
      owner: ownerId,
      entityType: 'voice_notes',
      entityId: 'vn_m1',
    );
    final existingRec = recTransport.rows[route];
    recTransport.rows[route] = EncryptedRemoteRecord(
      route: route,
      revision: (existingRec?.revision ?? 0) + 5,
      serverSeq: 999,
      envelope: existingRec?.envelope ?? const {},
    );
    final casConflictReport = await service.migrateLegacyMediaToDrive(
      db: db,
      repository: repo,
      e2eeService: lockedE2ee,
      ownerId: ownerId,
      legacyTransfer: transfer,
      loadLocalMap: (t, id) async => {
        'id': id,
        'personId': personId,
        'transcription': 'x',
        'createdAt': now.toIso8601String(),
        'updatedAt': now.toIso8601String(),
      },
      gdriveBridge: okBridge,
      verifyRoundtripAfterUpload: false,
    );
    expect(casConflictReport.hasErrors, isTrue);
    expect(
      casConflictReport.failures.first.error,
      contains('Conflito ou falha CAS'),
    );
  });
}

class _CorruptVerifyBridge extends GdriveE2eeMediaBridge {
  final GdriveE2eeMediaBridge inner;
  const _CorruptVerifyBridge(this.inner);

  @override
  Future<GdriveMediaReference> uploadEncryptedMedia({
    required AppDatabase db,
    required SecretKey key,
    required String owner,
    required String tableName,
    required String entityId,
    required String bucket,
    required String mediaId,
    required Uint8List plaintextBytes,
    String? ownerEmailHint,
    bool interactive = false,
  }) => inner.uploadEncryptedMedia(
    db: db,
    key: key,
    owner: owner,
    tableName: tableName,
    entityId: entityId,
    bucket: bucket,
    mediaId: mediaId,
    plaintextBytes: plaintextBytes,
    ownerEmailHint: ownerEmailHint,
    interactive: interactive,
  );

  @override
  Future<Uint8List> downloadDecryptedMedia({
    required AppDatabase db,
    required SecretKey key,
    required String owner,
    required GdriveMediaReference reference,
    bool interactive = false,
  }) async => Uint8List.fromList([0, 1, 2, 3, 255]);
}
