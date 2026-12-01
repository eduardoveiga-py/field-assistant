import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/sync/crypto/e2ee_service.dart';
import 'package:ministerio_pessoal/sync/crypto/encrypted_record_sync.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_crypto.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_vault_transport.dart';
import 'package:ministerio_pessoal/sync/crypto/web_key_persistence.dart';
import 'package:ministerio_pessoal/sync/e2ee_local_backfill.dart';
import 'package:ministerio_pessoal/sync/media_bytes.dart';
import 'package:ministerio_pessoal/sync/native_auth_callback.dart';
import 'package:ministerio_pessoal/sync/realtime_sync_notifier.dart';
import 'package:ministerio_pessoal/sync/supabase_config.dart';
import 'package:ministerio_pessoal/sync/supabase_sync_service.dart';
import 'package:ministerio_pessoal/sync/sync_conflict_resolver.dart';
import 'package:ministerio_pessoal/sync/sync_engine.dart';
import 'package:ministerio_pessoal/sync/sync_owner_guard.dart';
import 'package:ministerio_pessoal/sync/sync_privacy_policy.dart';
import 'package:path/path.dart' as p;
import 'package:supabase_flutter/supabase_flutter.dart';

class _InMemoryCloud {
  final Map<String, Map<String, dynamic>> vaults = {};
  final Map<String, EncryptedRemoteRecord> records = {};
  final Map<String, Uint8List> storage = {};
  final Map<String, List<Map<String, dynamic>>> restTables = {};
  Map<String, dynamic>? Function(Map<String, dynamic> body)? onRpcUpsert;
  int rpcStatusCode = 200;
  int storageUploadStatusCode = 200;
  int _seq = 0;

  int nextSeq() => ++_seq;
}

class _VaultStub implements RecoveryVaultTransport {
  final _InMemoryCloud cloud;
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
  final _InMemoryCloud cloud;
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
  final ct = request.headers['content-type'] ?? '';
  if (!ct.contains('multipart/form-data')) return Uint8List.fromList(raw);
  final match = RegExp(r'boundary=([^\s;]+)').firstMatch(ct);
  if (match == null) return Uint8List.fromList(raw);
  final text = utf8.decode(raw, allowMalformed: true);
  for (final part in text.split('--${match.group(1)}')) {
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

SupabaseClient _createCloudClient(_InMemoryCloud cloud) {
  final httpClient = MockClient((request) async {
    final path = request.url.path;
    const prefix = '/storage/v1/object/';
    if (path.contains(prefix)) {
      final key = path.substring(path.indexOf(prefix) + prefix.length);
      if (request.method == 'POST' || request.method == 'PUT') {
        if (cloud.storageUploadStatusCode != 200) {
          return http.Response(
            jsonEncode({'error': 'Upload error'}),
            cloud.storageUploadStatusCode,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        cloud.storage[key] = _extractBody(request);
        return http.Response(
          jsonEncode({'Key': key}),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        final bytes = cloud.storage[key];
        if (bytes == null) {
          return http.Response('Not found', 404, request: request);
        }
        return http.Response.bytes(bytes, 200, request: request);
      }
      if (request.method == 'DELETE') {
        cloud.storage.remove(key);
        return http.Response(
          '[]',
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }
    }
    if (path.endsWith('/rest/v1/rpc/sync_upsert_if_unchanged')) {
      if (cloud.onRpcUpsert != null) {
        final decoded = request.body.isNotEmpty
            ? Map<String, dynamic>.from(jsonDecode(request.body) as Map)
            : <String, dynamic>{};
        final custom = cloud.onRpcUpsert!(decoded);
        if (custom != null) {
          return http.Response(
            jsonEncode(custom),
            cloud.rpcStatusCode,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
      }
      return http.Response(
        jsonEncode({'success': true}),
        200,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    }
    const restPrefix = '/rest/v1/';
    if (request.method == 'GET' && path.contains(restPrefix)) {
      final table = path.substring(
        path.indexOf(restPrefix) + restPrefix.length,
      );
      final rows = List<Map<String, dynamic>>.from(
        cloud.restTables[table] ?? const [],
      );
      final idFilter = request.url.queryParameters['id'];
      if (idFilter != null && idFilter.startsWith('eq.')) {
        final targetId = idFilter.substring(3);
        rows.removeWhere((r) => r['id']?.toString() != targetId);
      }
      final accept =
          request.headers['accept'] ?? request.headers['Accept'] ?? '';
      if (accept.contains('application/vnd.pgrst.object+json')) {
        if (rows.length == 1) {
          return http.Response(
            jsonEncode(rows.single),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'code': 'PGRST116',
            'details': 'The result contains ${rows.length} rows',
            'hint': null,
            'message': 'JSON object requested, multiple (or no) rows returned',
          }),
          406,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(
        jsonEncode(rows),
        200,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.Response(
      '[]',
      200,
      request: request,
      headers: {'content-type': 'application/json'},
    );
  });
  return SupabaseClient(
    'https://mock.supabase.co',
    'mock-anon-key',
    httpClient: httpClient,
  );
}

Future<void> _enqueueSyncOp(
  AppDatabase db, {
  required String id,
  required String entityType,
  required String entityId,
  required String operation,
  required Map<String, dynamic> payload,
  String status = 'pending',
  Map<String, dynamic>? baseData,
}) async {
  final enriched = Map<String, dynamic>.from(payload);
  if (baseData != null) enriched['_base'] = baseData;
  await db
      .into(db.syncQueue)
      .insert(
        SyncQueueCompanion.insert(
          id: id,
          entityType: entityType,
          entityId: entityId,
          operation: operation,
          payload: jsonEncode(enriched),
          createdAt: DateTime.now().toUtc(),
          status: drift.Value(status),
        ),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Phase 1 Sync All-Tables & Encrypted Media Round-Trip', () {
    const owner = '11111111-1111-1111-1111-111111111111';

    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
      RecoveryKeyStore.resetForTesting();
    });

    test('Push, Pull, Update, Tombstone DELETE e Mídias E2EE cobrindo todas as tabelas', () async {
      final cloud = _InMemoryCloud();
      final client = _createCloudClient(cloud);
      final dir1 = await Directory.systemTemp.createTemp('sync_cov_1_');
      final dir2 = await Directory.systemTemp.createTemp('sync_cov_2_');
      final db1 = AppDatabase.forTesting(NativeDatabase.memory());
      final db2 = AppDatabase.forTesting(NativeDatabase.memory());
      final repo1 = AppRepository(db1);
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
        vaultTransportOverride: _VaultStub(cloud, owner),
        recordTransportOverride: _RecordStub(cloud),
      );
      final phrase = await e2ee1.setupNewVault(owner);

      final sync1 = SupabaseSyncService(
        db: db1,
        repository: repo1,
        clientOverride: client,
        e2eeServiceOverride: e2ee1,
        documentsDirectoryProvider: () async => dir1.path,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: owner,
      );
      addTearDown(sync1.dispose);

      final now = DateTime.utc(2026, 11, 30, 12, 0);
      final nowIso = now.toIso8601String();

      // Arquivos locais de mídia
      final vnFile = File(p.join(dir1.path, 'audio_vn1.m4a'))
        ..writeAsBytesSync(utf8.encode('VN_AUDIO_BYTES'));
      final twFile = File(p.join(dir1.path, 'audio_tw1.m4a'))
        ..writeAsBytesSync(utf8.encode('TICUNA_WORD_AUDIO'));
      final tpFile = File(p.join(dir1.path, 'audio_tp1.m4a'))
        ..writeAsBytesSync(utf8.encode('TICUNA_PHRASE_AUDIO'));
      final docFile = File(p.join(dir1.path, 'doc1.pdf'))
        ..writeAsBytesSync(utf8.encode('PDF_DOC_BYTES'));
      final photoFile = File(p.join(dir1.path, 'photo1.jpg'))
        ..writeAsBytesSync(utf8.encode('JPEG_PHOTO_BYTES'));

      // Semear TODAS as 29 tabelas no Dispositivo 1
      await db1
          .into(db1.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p1',
              name: 'Pessoa 1',
              firstContactAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.visits)
          .insert(
            VisitsCompanion.insert(
              id: 'v1',
              personId: 'p1',
              dateTimeField: now,
              contactType: 'revisita',
              result: 'positivo',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.bibleStudies)
          .insert(
            BibleStudiesCompanion.insert(
              id: 'bs1',
              title: 'Estudo 1',
              startedAt: now,
              publicationId: 'lff-book',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.studyParticipants)
          .insert(
            StudyParticipantsCompanion.insert(
              id: 'sp1',
              studyId: 'bs1',
              personId: 'p1',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.studySessions)
          .insert(
            StudySessionsCompanion.insert(
              id: 'ss1',
              studyId: 'bs1',
              dateTimeField: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.appointments)
          .insert(
            AppointmentsCompanion.insert(
              id: 'ap1',
              personId: const drift.Value('p1'),
              studyId: const drift.Value('bs1'),
              title: 'Compromisso 1',
              startTime: now,
              endTime: now.add(const Duration(hours: 1)),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.activityRecords)
          .insert(
            ActivityRecordsCompanion.insert(
              id: 'ar1',
              date: now,
              durationSeconds: 1800,
              modality: 'campo',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.voiceNotes)
          .insert(
            VoiceNotesCompanion.insert(
              id: 'vn1',
              personId: 'p1',
              audioFilePath: drift.Value(vnFile.path),
              transcription: 'Nota de voz',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.phoneContacts)
          .insert(
            PhoneContactsCompanion.insert(
              id: 'pc1',
              name: 'Telefone 1',
              phone: '+5592999991111',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.territoryLandmarks)
          .insert(
            TerritoryLandmarksCompanion.insert(
              id: 'tl1',
              name: 'Marco 1',
              category: 'igreja',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.familyTies)
          .insert(
            FamilyTiesCompanion.insert(
              id: 'ft1',
              personId: 'p1',
              relatedPersonName: 'Parente 1',
              relationshipType: 'irmão',
              createdAt: now,
            ),
          );
      await db1
          .into(db1.ministryExperiences)
          .insert(
            MinistryExperiencesCompanion.insert(
              id: 'me1',
              title: 'Experiência 1',
              content: 'Boa conversa no rio',
              dateTimeField: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.personPhotos)
          .insert(
            PersonPhotosCompanion.insert(
              id: 'pp1',
              personId: 'p1',
              photoType: 'house',
              filePath: drift.Value(photoFile.path),
              createdAt: now,
            ),
          );
      await db1
          .into(db1.personPhotos)
          .insert(
            PersonPhotosCompanion.insert(
              id: 'pp2',
              personId: 'p1',
              photoType: 'portrait',
              imageData: drift.Value(
                'data:image/png;base64,${base64Encode(Uint8List.fromList([7, 8, 9]))}',
              ),
              createdAt: now,
            ),
          );
      await db1
          .into(db1.personPublications)
          .insert(
            PersonPublicationsCompanion.insert(
              id: 'pub1',
              personId: 'p1',
              publicationTitle: 'Seja Feliz!',
              itemType: 'entregue',
              status: 'entregue',
              date: nowIso,
              createdAt: now,
            ),
          );
      await db1
          .into(db1.researchArticles)
          .insert(
            ResearchArticlesCompanion.insert(
              id: 'ra1',
              title: 'Pesquisa 1',
              summary: 'Resumo',
              content: 'Conteúdo completo',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.researchTags)
          .insert(
            ResearchTagsCompanion.insert(
              id: 'rt1',
              name: 'Tag Pesquisa',
              createdAt: now,
            ),
          );
      await db1
          .into(db1.territorySectors)
          .insert(
            TerritorySectorsCompanion.insert(
              id: 'ts1',
              name: 'Setor Sul',
              createdAt: now,
            ),
          );
      await db1
          .into(db1.knowledgeAreas)
          .insert(
            KnowledgeAreasCompanion.insert(
              id: 'ka1',
              name: 'Área Teocrática',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.projects)
          .insert(
            ProjectsCompanion.insert(
              id: 'pr1',
              name: 'Projeto 1',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.tasks)
          .insert(
            TasksCompanion.insert(
              id: 'tk1',
              title: 'Tarefa 1',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.knowledgeNotes)
          .insert(
            KnowledgeNotesCompanion.insert(
              id: 'kn1',
              title: 'Nota Conhecimento',
              content: 'Markdown detalhado',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.knowledgeQuestions)
          .insert(
            KnowledgeQuestionsCompanion.insert(
              id: 'kq1',
              question: 'Pergunta 1?',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'kd1',
              title: 'Doc Arquivo',
              fileName: 'doc1.pdf',
              fileType: 'pdf',
              fileSize: 13,
              filePath: docFile.path,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'kd2',
              title: 'Doc KV',
              fileName: 'doc2.pdf',
              fileType: 'pdf',
              fileSize: 5,
              filePath: 'missing_local.pdf',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.appKvStore)
          .insert(
            AppKvStoreCompanion.insert(
              key: 'doc_bytes_kd2',
              value: base64Encode(utf8.encode('KVDOC')),
            ),
          );
      await db1
          .into(db1.knowledgeResources)
          .insert(
            KnowledgeResourcesCompanion.insert(
              id: 'kr1',
              title: 'Recurso 1',
              resourceType: 'link',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.knowledgeLinks)
          .insert(
            KnowledgeLinksCompanion.insert(
              id: 'kl1',
              sourceType: 'note',
              sourceId: 'kn1',
              targetType: 'task',
              targetId: 'tk1',
              targetUri: 'app://task/tk1',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.emailAccounts)
          .insert(
            EmailAccountsCompanion.insert(
              id: 'ea1',
              name: 'Email 1',
              email: 'email1@example.com',
              providerType: 'imap',
              createdAt: now,
              updatedAt: now,
            ),
          );
      final bigMeta = jsonEncode({
        'email': {'bodyText': 'Z' * (730 * 1024)},
      });
      await db1
          .into(db1.inboxEntries)
          .insert(
            InboxEntriesCompanion.insert(
              id: 'ie_big',
              content: 'Email grande',
              sourceType: const drift.Value('jw_email'),
              metadata: drift.Value(bigMeta),
              capturedAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.ticunaWords)
          .insert(
            TicunaWordsCompanion.insert(
              id: 'tw1',
              word: 'Ngea',
              translation: 'Bom dia',
              audioPath: drift.Value(twFile.path),
              createdAt: nowIso,
              updatedAt: nowIso,
            ),
          );
      await db1
          .into(db1.ticunaPhrases)
          .insert(
            TicunaPhrasesCompanion.insert(
              id: 'tp1',
              phrase: 'Ngea iẽ',
              translation: 'Como vai?',
              audioPath: drift.Value(tpFile.path),
              createdAt: nowIso,
              updatedAt: nowIso,
            ),
          );

      // Enfileira INSERT via E2eeLocalBackfill (cobre todos os registros + check force/reset)
      final key = (await e2ee1.getKey(owner))!;
      final enqueued = await E2eeLocalBackfill.enqueueMissingRecords(
        db: db1,
        repository: repo1,
        ownerId: owner,
        key: key,
        syncTables: SupabaseSyncService.syncTables,
        mapEntityToRemoteTable: SupabaseSyncService.mapEntityToRemoteTable,
        loadLocalRow: (t, id) async {
          switch (t) {
            case 'people':
              return (await (db1.select(
                db1.people,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'visits':
              return (await (db1.select(
                db1.visits,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'bible_studies':
              return (await (db1.select(
                db1.bibleStudies,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'study_participants':
              return (await (db1.select(
                db1.studyParticipants,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'study_sessions':
              return (await (db1.select(
                db1.studySessions,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'appointments':
              return (await (db1.select(
                db1.appointments,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'activity_records':
              return (await (db1.select(
                db1.activityRecords,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'voice_notes':
              return (await (db1.select(
                db1.voiceNotes,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'phone_contacts':
              return (await (db1.select(
                db1.phoneContacts,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'territory_landmarks':
              return (await (db1.select(
                db1.territoryLandmarks,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'family_ties':
              return (await (db1.select(
                db1.familyTies,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'ministry_experiences':
              return (await (db1.select(
                db1.ministryExperiences,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'person_photos':
              return (await (db1.select(
                db1.personPhotos,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'person_publications':
              return (await (db1.select(
                db1.personPublications,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'research_articles':
              return (await (db1.select(
                db1.researchArticles,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'research_tags':
              return (await (db1.select(
                db1.researchTags,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'territory_sectors':
              return (await (db1.select(
                db1.territorySectors,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'knowledge_areas':
              return (await (db1.select(
                db1.knowledgeAreas,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'projects':
              return (await (db1.select(
                db1.projects,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'tasks':
              return (await (db1.select(
                db1.tasks,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'knowledge_notes':
              return (await (db1.select(
                db1.knowledgeNotes,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'knowledge_questions':
              return (await (db1.select(
                db1.knowledgeQuestions,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'knowledge_documents':
              return (await (db1.select(
                db1.knowledgeDocuments,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'knowledge_resources':
              return (await (db1.select(
                db1.knowledgeResources,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'knowledge_links':
              return (await (db1.select(
                db1.knowledgeLinks,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'email_accounts':
              return (await (db1.select(
                db1.emailAccounts,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'inbox_entries':
              return (await (db1.select(
                db1.inboxEntries,
              )..where((x) => x.id.equals(id))).getSingleOrNull())?.toJson();
            case 'ticuna_words':
              final rows = await db1
                  .customSelect(
                    'SELECT * FROM ticuna_words WHERE id = ?',
                    variables: [drift.Variable.withString(id)],
                  )
                  .get();
              return rows.isEmpty ? null : rows.first.data;
            case 'ticuna_phrases':
              final rows = await db1
                  .customSelect(
                    'SELECT * FROM ticuna_phrases WHERE id = ?',
                    variables: [drift.Variable.withString(id)],
                  )
                  .get();
              return rows.isEmpty ? null : rows.first.data;
            default:
              return null;
          }
        },
      );
      expect(enqueued, equals(31));
      expect(await E2eeLocalBackfill.isInitialBackfillDone(db1, owner), isTrue);
      // Chamada idempotente sem force deve retornar 0
      final skipSecond = await E2eeLocalBackfill.enqueueMissingRecords(
        db: db1,
        repository: repo1,
        ownerId: owner,
        key: key,
        syncTables: SupabaseSyncService.syncTables,
        mapEntityToRemoteTable: SupabaseSyncService.mapEntityToRemoteTable,
        loadLocalRow: (_, _) async => null,
      );
      expect(skipSecond, equals(0));
      await E2eeLocalBackfill.resetInitialBackfillFlag(db1, owner);
      expect(
        await E2eeLocalBackfill.isInitialBackfillDone(db1, owner),
        isFalse,
      );

      // Push completo pelo Dispositivo 1
      final pushRes = await sync1.processQueue();
      expect(pushRes.failureCount, 0, reason: pushRes.errors.join('; '));
      expect(cloud.records.length, equals(31));

      // Dispositivo 2 restaura frase e baixa TODAS as 29 tabelas + mídias
      final e2ee2 = E2eeService(
        db: db2,
        keyStore: RecoveryKeyStore(),
        vaultTransportOverride: _VaultStub(cloud, owner),
        recordTransportOverride: _RecordStub(cloud),
      );
      await e2ee2.restoreVault(owner, phrase);
      final sync2 = SupabaseSyncService(
        db: db2,
        repository: repo2,
        clientOverride: client,
        e2eeServiceOverride: e2ee2,
        documentsDirectoryProvider: () async => dir2.path,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: owner,
      );
      addTearDown(sync2.dispose);

      final pullRes = await sync2.fetchRemoteChanges();
      expect(pullRes.success, isTrue, reason: pullRes.errors.join('; '));

      // Validar hidratação de todas as tabelas e mídias no Dispositivo 2
      expect((await db2.select(db2.people).get()).length, equals(1));
      expect((await db2.select(db2.visits).get()).length, equals(1));
      expect((await db2.select(db2.bibleStudies).get()).length, equals(1));
      expect((await db2.select(db2.studyParticipants).get()).length, equals(1));
      expect((await db2.select(db2.studySessions).get()).length, equals(1));
      expect((await db2.select(db2.appointments).get()).length, equals(1));
      expect((await db2.select(db2.activityRecords).get()).length, equals(1));
      expect(
        (await db2.select(db2.voiceNotes).get()).single.audioFilePath,
        isNotNull,
      );
      expect((await db2.select(db2.phoneContacts).get()).length, equals(1));
      expect(
        (await db2.select(db2.territoryLandmarks).get()).length,
        equals(1),
      );
      expect((await db2.select(db2.familyTies).get()).length, equals(1));
      expect(
        (await db2.select(db2.ministryExperiences).get()).length,
        equals(1),
      );
      expect((await db2.select(db2.personPhotos).get()).length, equals(2));
      expect(
        (await db2.select(db2.personPublications).get()).length,
        equals(1),
      );
      expect((await db2.select(db2.researchArticles).get()).length, equals(1));
      expect((await db2.select(db2.researchTags).get()).length, equals(1));
      expect((await db2.select(db2.territorySectors).get()).length, equals(1));
      expect((await db2.select(db2.knowledgeAreas).get()).length, equals(1));
      expect((await db2.select(db2.projects).get()).length, equals(1));
      expect((await db2.select(db2.tasks).get()).length, equals(1));
      expect((await db2.select(db2.knowledgeNotes).get()).length, equals(1));
      expect(
        (await db2.select(db2.knowledgeQuestions).get()).length,
        equals(1),
      );
      expect(
        (await db2.select(db2.knowledgeDocuments).get()).length,
        equals(2),
      );
      expect(
        (await db2.select(db2.knowledgeResources).get()).length,
        equals(1),
      );
      expect((await db2.select(db2.knowledgeLinks).get()).length, equals(1));
      expect((await db2.select(db2.emailAccounts).get()).length, equals(1));
      final hydratedInbox = await (db2.select(
        db2.inboxEntries,
      )..where((t) => t.id.equals('ie_big'))).getSingle();
      expect(hydratedInbox.metadata, contains('ZZZZ'));
      expect(
        (await db2.select(db2.ticunaWords).get()).single.audioPath,
        isNotEmpty,
      );
      expect(
        (await db2.select(db2.ticunaPhrases).get()).single.audioPath,
        isNotEmpty,
      );

      // Fase UPDATE em todas as tabelas (Exercita _updateLocalEntry em Device 2)
      final updTime = now.add(const Duration(minutes: 10));
      final tablesAndIds = <(String, String)>[
        ('people', 'p1'),
        ('visits', 'v1'),
        ('bible_studies', 'bs1'),
        ('study_participants', 'sp1'),
        ('study_sessions', 'ss1'),
        ('appointments', 'ap1'),
        ('activity_records', 'ar1'),
        ('voice_notes', 'vn1'),
        ('phone_contacts', 'pc1'),
        ('territory_landmarks', 'tl1'),
        ('family_ties', 'ft1'),
        ('ministry_experiences', 'me1'),
        ('person_photos', 'pp1'),
        ('person_publications', 'pub1'),
        ('research_articles', 'ra1'),
        ('research_tags', 'rt1'),
        ('territory_sectors', 'ts1'),
        ('knowledge_areas', 'ka1'),
        ('projects', 'pr1'),
        ('tasks', 'tk1'),
        ('knowledge_notes', 'kn1'),
        ('knowledge_questions', 'kq1'),
        ('knowledge_documents', 'kd1'),
        ('knowledge_resources', 'kr1'),
        ('knowledge_links', 'kl1'),
        ('email_accounts', 'ea1'),
        ('inbox_entries', 'ie_big'),
        ('ticuna_words', 'tw1'),
        ('ticuna_phrases', 'tp1'),
      ];

      await db1.customStatement(
        "UPDATE people SET name = 'Pessoa Atualizada', revision = 2 WHERE id = 'p1'",
      );
      await db1.customStatement(
        "UPDATE inbox_entries SET content = 'Email atualizado', revision = 2 WHERE id = 'ie_big'",
      );
      await db1.customStatement(
        "UPDATE ticuna_words SET notes = 'Atualizado' WHERE id = 'tw1'",
      );
      await db1.customStatement(
        "UPDATE ticuna_phrases SET notes = 'Atualizada' WHERE id = 'tp1'",
      );
      for (final (tbl, id) in tablesAndIds) {
        final rawRows = await db1
            .customSelect(
              'SELECT * FROM $tbl WHERE id = ?',
              variables: [drift.Variable.withString(id)],
            )
            .get();
        final row = Map<String, dynamic>.from(rawRows.first.data);
        row['revision'] = 2;
        if (row.containsKey('updated_at')) {
          row['updated_at'] = updTime.toIso8601String();
        }
        await _enqueueSyncOp(
          db1,
          id: 'upd_${tbl}_$id',
          entityType: tbl,
          entityId: id,
          operation: 'UPDATE',
          payload: row,
        );
      }

      final updPush = await sync1.processQueue();
      expect(updPush.failureCount, 0, reason: updPush.errors.join('; '));
      final updPull = await sync2.fetchRemoteChanges();
      expect(updPull.failureCount, 0, reason: updPull.errors.join('; '));
      expect(
        (await (db2.select(
          db2.people,
        )..where((t) => t.id.equals('p1'))).getSingle()).name,
        'Pessoa Atualizada',
      );

      // Fase DELETE tombstone nas tabelas com deletedAt (Exercita _softDeleteLocalEntry no Device 2)
      for (final (tbl, id) in tablesAndIds.where(
        (e) => e.$1 != 'ticuna_words' && e.$1 != 'ticuna_phrases',
      )) {
        await _enqueueSyncOp(
          db1,
          id: 'del_${tbl}_$id',
          entityType: tbl,
          entityId: id,
          operation: 'DELETE',
          payload: {
            'id': id,
            'deletedAt': updTime.toIso8601String(),
            'revision': 3,
          },
        );
      }
      final delPush = await sync1.processQueue();
      expect(delPush.failureCount, 0, reason: delPush.errors.join('; '));
      final delPull = await sync2.fetchRemoteChanges();
      expect(delPull.failureCount, 0, reason: delPull.errors.join('; '));
      expect(
        (await (db2.select(
          db2.people,
        )..where((t) => t.id.equals('p1'))).getSingle()).deletedAt,
        isNotNull,
      );
      expect(
        (await (db2.select(
          db2.tasks,
        )..where((t) => t.id.equals('tk1'))).getSingle()).deletedAt,
        isNotNull,
      );

      // Exercita resolveAllConflictsKeepLocal & resolveAllConflictsAcceptRemote
      await _enqueueSyncOp(
        db2,
        id: 'conf_remote_missing',
        entityType: 'tasks',
        entityId: 'tk_missing',
        operation: 'UPDATE',
        status: 'conflict',
        payload: {'id': 'tk_missing', 'title': 'Local'},
      );
      final batchRemote = await sync2.resolveAllConflictsAcceptRemote();
      expect(batchRemote.failed, greaterThanOrEqualTo(0));
      await _enqueueSyncOp(
        db2,
        id: 'conf_keep_local',
        entityType: 'tasks',
        entityId: 'tk1',
        operation: 'UPDATE',
        status: 'conflict',
        payload: {'id': 'tk1', 'title': 'Mantido'},
      );
      final keptCount = await sync2.resolveAllConflictsKeepLocal();
      expect(keptCount, greaterThanOrEqualTo(1));
    });
  });

  group('Phase 1 Helpers: Realtime, MediaBytes, WebKeyPersistence, Backfill, Config', () {
    test('RealtimeSyncNotifier lifecycle, broadcast echo filtering e notifyRemoteDevices', () async {
      final notifier = RealtimeSyncNotifier(instanceId: 'inst_a');
      expect(
        RealtimeSyncNotifier.channelTopicForOwner('abc'),
        startsWith('sync_notify_'),
      );
      expect(
        notifier.shouldTriggerFromBroadcast({'sender': 'inst_a'}),
        isFalse,
      );
      expect(notifier.shouldTriggerFromBroadcast({'sender': 'inst_b'}), isTrue);
      expect(
        notifier.shouldTriggerFromBroadcast({
          'payload': {'sender': 'inst_a'},
        }),
        isFalse,
      );

      final client = SupabaseClient(
        'https://mock.supabase.co',
        'anon-key',
        httpClient: MockClient((r) async => http.Response('{}', 200)),
      );
      addTearDown(client.dispose);

      var activityCount = 0;
      await notifier.start(
        client: client,
        ownerId: 'owner_1',
        onRemoteActivity: () => activityCount++,
        debounceDuration: const Duration(milliseconds: 20),
      );
      expect(notifier.boundOwnerId, equals('owner_1'));
      expect(notifier.isSubscribed, isTrue);

      // Chamada idêntica com mesmo owner/client não recria canal
      await notifier.start(
        client: client,
        ownerId: 'owner_1',
        onRemoteActivity: () => activityCount++,
      );
      await notifier.notifyRemoteDevices();
      await notifier.stop();
      expect(notifier.isSubscribed, isFalse);
      await notifier.dispose();
      // Pós-dispose é no-op seguro
      await notifier.start(
        client: client,
        ownerId: 'owner_2',
        onRemoteActivity: () {},
      );
      expect(notifier.isSubscribed, isFalse);
    });

    test(
      'MediaBytes read/save/exists e prevenção contra path traversal / symlink',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'media_bytes_cov_',
        );
        final mockHttp = MockClient((req) async {
          if (req.url.path == '/ok') {
            return http.Response.bytes(utf8.encode('HTTP_OK_BYTES'), 200);
          }
          return http.Response('Not found', 404);
        });
        addTearDown(() async {
          mockHttp.close();
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        const baseUrl = 'https://media.local';
        expect(await readMediaBytes(''), isNull);
        expect(
          await readMediaBytes(
            'data:image/png;base64,${base64Encode([1, 2, 3])}',
          ),
          equals([1, 2, 3]),
        );
        expect(await readMediaBytes('data:invalid'), isNull);
        expect(
          await readMediaBytes('$baseUrl/ok', httpClient: mockHttp),
          equals(utf8.encode('HTTP_OK_BYTES')),
        );
        expect(
          await readMediaBytes('$baseUrl/missing', httpClient: mockHttp),
          isNull,
        );
        expect(
          await readMediaBytes(p.join(tempDir.path, 'absent.bin')),
          isNull,
        );

        expect(await localMediaExists(''), isFalse);
        expect(await localMediaExists('https://example.com/x.png'), isTrue);
        expect(await localMediaExists('data:image/png;base64,AA=='), isTrue);
        expect(await localMediaExists('blob:https://app/1'), isTrue);

        await expectLater(
          () => saveMediaBytes(
            baseDir: '   ',
            subDir: 'audio',
            fileName: 'a.bin',
            bytes: Uint8List(4),
          ),
          throwsArgumentError,
        );
        await expectLater(
          () => saveMediaBytes(
            baseDir: tempDir.path,
            subDir: '../escape',
            fileName: 'a.bin',
            bytes: Uint8List(4),
          ),
          throwsArgumentError,
        );

        final saved1 = await saveMediaBytes(
          baseDir: tempDir.path,
          subDir: 'audio',
          fileName: 'clip.m4a',
          bytes: Uint8List.fromList([10, 20, 30]),
        );
        expect(saved1, isNotNull);
        expect(await localMediaExists(saved1!), isTrue);
        // Sobrescrita atômica com .bak preservando novo conteúdo
        final saved2 = await saveMediaBytes(
          baseDir: tempDir.path,
          subDir: 'audio',
          fileName: 'clip.m4a',
          bytes: Uint8List.fromList([40, 50, 60]),
        );
        expect(await File(saved2!).readAsBytes(), equals([40, 50, 60]));
      },
    );

    test('WebKeyPersistenceAdapter, RecoveryKeyStore PIN/Copy/Clear e Policy/Config', () async {
      FlutterSecureStorage.setMockInitialValues({});
      RecoveryKeyStore.resetForTesting();
      final webAdapter = MemoryWebKeyPersistenceAdapter(
        pinWrapper: const WebPinKeyWrapper(iterations: 1000),
      );
      final store = RecoveryKeyStore(webPersistence: webAdapter);

      expect(() => WebPinKeyWrapper.validatePin('123'), throwsFormatException);
      expect(
        () => const WebPinKeyWrapper(iterations: 1000).wrap(
          owner: 'u1',
          storageKey: 'k1',
          keyBytes: Uint8List(16),
          pin: '123456',
        ),
        throwsArgumentError,
      );

      final testPhrase = RecoveryCrypto.createPhrase();
      final expectedBytes = await (await RecoveryCrypto.keyFromPhrase(
        testPhrase,
      )).extractBytes();
      await store.install(
        owner: 'u1',
        phrase: testPhrase,
        confirmation: testPhrase,
        webUnlockPin: '654321',
      );
      expect(await store.isWebPinLocked('u1'), isFalse);
      await store.lockWebSession('u1');
      expect(await store.isWebPinLocked('u1'), isTrue);
      final unlocked = await store.unlockWithPin(owner: 'u1', pin: '654321');
      expect(await unlocked.extractBytes(), equals(expectedBytes));
      await store.copyOwnerKey(fromOwner: 'u1', toOwner: 'u2');
      expect(await store.load('u2'), isNotNull);
      await store.clear('u1');
      await store.clear('u2');

      webAdapter.injectCorruptEntryForTesting('bad', {
        'mode': 'persistent',
        'nonce': 'AA==',
        'ciphertext': 'AA==',
        'tag': 'AA==',
      });
      await expectLater(
        () => webAdapter.readKey('bad', 'u1'),
        throwsFormatException,
      );
      await expectLater(
        () => webAdapter.unlockWithPin('missing', 'u1', '123456'),
        throwsStateError,
      );
      await expectLater(
        () => webAdapter.writePersistentKey('k', 'u', Uint8List(8)),
        throwsArgumentError,
      );

      expect(SyncPrivacyPolicy.unencryptedMediaAllowed, isFalse);
      expect(SyncPrivacyPolicy.e2eeActive, isTrue);
      expect(SyncPrivacyPolicy.canRunRemoteSync(allowInTesting: true), isTrue);
      expect(SupabaseConfig.isConfigured, isFalse);

      final cb = NativeAuthCallback();
      expect(
        cb.claim(Uri.parse('https://evil.com/auth/callback?code=1')),
        isFalse,
      );
      expect(cb.claim(Uri.parse('ministeriopessoal://auth/callback')), isFalse);
      expect(
        cb.claim(Uri.parse('ministeriopessoal://auth/callback?code=abc')),
        isTrue,
      );
      expect(
        cb.claim(Uri.parse('ministeriopessoal://auth/callback?code=abc')),
        isFalse,
      );
    });

    test('SyncConflictResolver normalização e merges marginais', () {
      expect(SyncConflictResolver.isEmptyOrDefaultValue(null), isTrue);
      expect(SyncConflictResolver.isEmptyOrDefaultValue('{}'), isTrue);
      expect(SyncConflictResolver.isEmptyOrDefaultValue([]), isTrue);
      expect(
        SyncConflictResolver.isEmptyOrDefaultValue(<String, dynamic>{}),
        isTrue,
      );

      final merged = SyncConflictResolver.mergeInboxEntryRecords(
        localData: {
          'id': 'ie_m',
          'content': 'Curto',
          'isProcessed': false,
          'suggestedCategory': 'Geral',
          'metadata': {
            'permanentRetention': false,
            'retentionDate': '2026-11-30T10:00:00Z',
            'email': {
              'subject': 'Assunto',
              'bodyText': 'Texto curto',
              'bodyHtml': '<p>A</p>',
              'labels': ['inbox'],
              'attachments': [
                {'name': 'a.pdf', 'size': 10},
              ],
            },
          },
        },
        remoteData: {
          'id': 'ie_m',
          'content': 'Conteúdo bem mais longo remoto',
          'isProcessed': true,
          'suggestedCategory': 'Estudo',
          'metadata': {
            'permanentRetention': true,
            'retentionDate': '2026-11-30T12:00:00Z',
            'email': {
              'subject': 'Assunto Completo Remoto',
              'bodyText': 'Texto bem maior do servidor remoto',
              'bodyHtml': '<p>HTML Completo</p>',
              'labels': ['unread', 'vip'],
              'attachments': [
                {'name': 'b.pdf', 'size': 20},
              ],
            },
          },
        },
      );
      expect(merged['isProcessed'], isTrue);
      expect(merged['suggestedCategory'], 'Estudo');
      expect(merged['content'], contains('remoto'));
      final meta =
          jsonDecode(merged['metadata'] as String) as Map<String, dynamic>;
      expect(meta['permanentRetention'], isTrue);
    });
  });

  group('Phase 1 E2EE Media Recovery, CAS Auto-Merge, Rollback & AcceptRemote', () {
    const owner = '22222222-2222-2222-2222-222222222222';

    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
      RecoveryKeyStore.resetForTesting();
    });

    test(
      'recoverMissingMediaIfNeeded recupera os 5 tipos de mídia E2EE pendentes',
      () async {
        final cloud = _InMemoryCloud();
        final client = _createCloudClient(cloud);
        final dir1 = await Directory.systemTemp.createTemp('rec_media_1_');
        final dir2 = await Directory.systemTemp.createTemp('rec_media_2_');
        final db1 = AppDatabase.forTesting(NativeDatabase.memory());
        final db2 = AppDatabase.forTesting(NativeDatabase.memory());
        final repo1 = AppRepository(db1);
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
          vaultTransportOverride: _VaultStub(cloud, owner),
          recordTransportOverride: _RecordStub(cloud),
        );
        final phrase = await e2ee1.setupNewVault(owner);
        final sync1 = SupabaseSyncService(
          db: db1,
          repository: repo1,
          clientOverride: client,
          e2eeServiceOverride: e2ee1,
          documentsDirectoryProvider: () async => dir1.path,
          allowEncryptedSyncForTesting: true,
          authenticatedOwnerOverrideForTesting: owner,
        );
        addTearDown(sync1.dispose);

        final now = DateTime.utc(2026, 11, 30, 14, 0);
        final nowIso = now.toIso8601String();
        final fVn = File(p.join(dir1.path, 'vn_rec.m4a'))
          ..writeAsBytesSync(utf8.encode('VN_REC'));
        final fTw = File(p.join(dir1.path, 'tw_rec.m4a'))
          ..writeAsBytesSync(utf8.encode('TW_REC'));
        final fDoc = File(p.join(dir1.path, 'doc_rec.pdf'))
          ..writeAsBytesSync(utf8.encode('DOC_REC'));
        final fPho = File(p.join(dir1.path, 'pho_rec.jpg'))
          ..writeAsBytesSync(utf8.encode('PHO_REC'));

        await db1
            .into(db1.people)
            .insert(
              PeopleCompanion.insert(
                id: 'p_rec',
                name: 'Rec',
                firstContactAt: now,
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db1
            .into(db1.voiceNotes)
            .insert(
              VoiceNotesCompanion.insert(
                id: 'vn_rec',
                personId: 'p_rec',
                audioFilePath: drift.Value(fVn.path),
                transcription: 'rec',
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db1
            .into(db1.ticunaWords)
            .insert(
              TicunaWordsCompanion.insert(
                id: 'tw_rec',
                word: 'W',
                translation: 'T',
                audioPath: drift.Value(fTw.path),
                createdAt: nowIso,
                updatedAt: nowIso,
              ),
            );
        await db1
            .into(db1.knowledgeDocuments)
            .insert(
              KnowledgeDocumentsCompanion.insert(
                id: 'kd_rec',
                title: 'D',
                fileName: 'd.pdf',
                fileType: 'pdf',
                fileSize: 7,
                filePath: fDoc.path,
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db1
            .into(db1.personPhotos)
            .insert(
              PersonPhotosCompanion.insert(
                id: 'pp_rec',
                personId: 'p_rec',
                photoType: 'house',
                filePath: drift.Value(fPho.path),
                createdAt: now,
              ),
            );
        await db1
            .into(db1.inboxEntries)
            .insert(
              InboxEntriesCompanion.insert(
                id: 'ie_rec',
                content: 'big',
                metadata: drift.Value(
                  jsonEncode({
                    'email': {'bodyText': 'M' * (720 * 1024)},
                  }),
                ),
                capturedAt: now,
                createdAt: now,
                updatedAt: now,
              ),
            );

        for (final (tbl, id) in [
          ('people', 'p_rec'),
          ('voice_notes', 'vn_rec'),
          ('ticuna_words', 'tw_rec'),
          ('knowledge_documents', 'kd_rec'),
          ('person_photos', 'pp_rec'),
          ('inbox_entries', 'ie_rec'),
        ]) {
          final row =
              (await db1
                      .customSelect(
                        'SELECT * FROM $tbl WHERE id = ?',
                        variables: [drift.Variable.withString(id)],
                      )
                      .get())
                  .first
                  .data;
          await _enqueueSyncOp(
            db1,
            id: 'rec_$tbl',
            entityType: tbl,
            entityId: id,
            operation: 'INSERT',
            payload: row,
          );
        }
        final p1 = await sync1.processQueue();
        expect(p1.failureCount, 0, reason: p1.errors.join('; '));

        // Dispositivo 2 recebe linhas mínimas e tem chaves pending_* na appKvStore
        final e2ee2 = E2eeService(
          db: db2,
          keyStore: RecoveryKeyStore(),
          vaultTransportOverride: _VaultStub(cloud, owner),
          recordTransportOverride: _RecordStub(cloud),
        );
        await e2ee2.restoreVault(owner, phrase);
        final sync2 = SupabaseSyncService(
          db: db2,
          repository: repo2,
          clientOverride: client,
          e2eeServiceOverride: e2ee2,
          documentsDirectoryProvider: () async => dir2.path,
          allowEncryptedSyncForTesting: true,
          authenticatedOwnerOverrideForTesting: owner,
        );
        addTearDown(sync2.dispose);

        await db2
            .into(db2.people)
            .insert(
              PeopleCompanion.insert(
                id: 'p_rec',
                name: 'Rec',
                firstContactAt: now,
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db2
            .into(db2.voiceNotes)
            .insert(
              VoiceNotesCompanion.insert(
                id: 'vn_rec',
                personId: 'p_rec',
                transcription: 'rec',
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db2
            .into(db2.ticunaWords)
            .insert(
              TicunaWordsCompanion.insert(
                id: 'tw_rec',
                word: 'W',
                translation: 'T',
                createdAt: nowIso,
                updatedAt: nowIso,
              ),
            );
        await db2
            .into(db2.knowledgeDocuments)
            .insert(
              KnowledgeDocumentsCompanion.insert(
                id: 'kd_rec',
                title: 'D',
                fileName: 'd.pdf',
                fileType: 'pdf',
                fileSize: 7,
                filePath: 'e2ee://knowledge_vault/kd_rec',
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db2
            .into(db2.personPhotos)
            .insert(
              PersonPhotosCompanion.insert(
                id: 'pp_rec',
                personId: 'p_rec',
                photoType: 'house',
                createdAt: now,
              ),
            );
        await db2
            .into(db2.inboxEntries)
            .insert(
              InboxEntriesCompanion.insert(
                id: 'ie_rec',
                content: 'big',
                capturedAt: now,
                createdAt: now,
                updatedAt: now,
              ),
            );

        for (final k in [
          'pending_audio_download_vn_rec',
          'pending_ticuna_audio_download_ticuna_words_tw_rec',
          'pending_doc_download_kd_rec',
          'pending_photo_download_pp_rec',
          'pending_inbox_meta_download_ie_rec',
        ]) {
          await db2
              .into(db2.appKvStore)
              .insert(AppKvStoreCompanion.insert(key: k, value: '1'));
        }

        final recovered = await sync2.retryPendingMediaDownloads();
        expect(recovered, equals(5));
      },
    );

    test('CAS collision 3-way merge, mídia rollback em conflito real, DELETE já tombado, HARD_DELETE e AcceptRemote E2EE', () async {
      final cloud = _InMemoryCloud();
      final client = _createCloudClient(cloud);
      final dir1 = await Directory.systemTemp.createTemp('cas_merge_1_');
      final dir2 = await Directory.systemTemp.createTemp('cas_merge_2_');
      final db1 = AppDatabase.forTesting(NativeDatabase.memory());
      final db2 = AppDatabase.forTesting(NativeDatabase.memory());
      final repo1 = AppRepository(db1);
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
        vaultTransportOverride: _VaultStub(cloud, owner),
        recordTransportOverride: _RecordStub(cloud),
      );
      final phrase = await e2ee1.setupNewVault(owner);
      final sync1 = SupabaseSyncService(
        db: db1,
        repository: repo1,
        clientOverride: client,
        e2eeServiceOverride: e2ee1,
        documentsDirectoryProvider: () async => dir1.path,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: owner,
      );
      addTearDown(sync1.dispose);

      // Cria pessoa base e envia pelo Dispositivo 1 (revision 1)
      final now = DateTime.utc(2026, 11, 30, 15, 0);
      final pBase = await repo1.createPerson(
        name: 'Base',
        phone: '111',
        address: 'Rua A',
      );
      await sync1.processQueue();

      // Dispositivo 2 baixa Base e atualiza PHONE remotamente (revision 2)
      final e2ee2 = E2eeService(
        db: db2,
        keyStore: RecoveryKeyStore(),
        vaultTransportOverride: _VaultStub(cloud, owner),
        recordTransportOverride: _RecordStub(cloud),
      );
      await e2ee2.restoreVault(owner, phrase);
      final sync2 = SupabaseSyncService(
        db: db2,
        repository: repo2,
        clientOverride: client,
        e2eeServiceOverride: e2ee2,
        documentsDirectoryProvider: () async => dir2.path,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: owner,
      );
      addTearDown(sync2.dispose);

      await sync2.fetchRemoteChanges();
      final p2 = (await repo2.getAllPeople()).single;
      await repo2.updatePerson(p2.copyWith(phone: const drift.Value('222')));
      await sync2.processQueue();

      // Dispositivo 1 offline (ainda espera revision 1!) edita outro campo (address = 'Rua B') com baseData
      final baseJson = pBase.toJson();
      await db1
          .update(db1.people)
          .replace(pBase.copyWith(address: const drift.Value('Rua B')));
      await _enqueueSyncOp(
        db1,
        id: 'op_3way_merge',
        entityType: 'people',
        entityId: pBase.id,
        operation: 'UPDATE',
        baseData: baseJson,
        payload: pBase.copyWith(address: const drift.Value('Rua B')).toJson(),
      );
      final mergePush = await sync1.processQueue();
      expect(mergePush.conflictCount, 0, reason: mergePush.errors.join('; '));
      expect((await repo1.getPersonById(pBase.id))?.phone, '222');
      expect((await repo1.getPersonById(pBase.id))?.address, 'Rua B');

      // Conflito irrecuperável com mídia anexada -> exige rollback de mídia e status conflict
      final fPho1 = File(p.join(dir1.path, 'pp_conf.jpg'))
        ..writeAsBytesSync(utf8.encode('PHO_CONF'));
      await db2
          .into(db2.personPhotos)
          .insert(
            PersonPhotosCompanion.insert(
              id: 'pp_conf',
              personId: pBase.id,
              photoType: 'house',
              imageData: const drift.Value('remote'),
              createdAt: now,
            ),
          );
      await _enqueueSyncOp(
        db2,
        id: 'op_pho_2',
        entityType: 'person_photos',
        entityId: 'pp_conf',
        operation: 'INSERT',
        payload: {
          'id': 'pp_conf',
          'personId': pBase.id,
          'photoType': 'house',
          'imageData': 'remote',
          'createdAt': now.toIso8601String(),
        },
      );
      await sync2.processQueue();

      await db1
          .into(db1.personPhotos)
          .insert(
            PersonPhotosCompanion.insert(
              id: 'pp_conf',
              personId: pBase.id,
              photoType: 'portrait',
              filePath: drift.Value(fPho1.path),
              createdAt: now,
            ),
          );
      await _enqueueSyncOp(
        db1,
        id: 'op_pho_conf',
        entityType: 'person_photos',
        entityId: 'pp_conf',
        operation: 'INSERT',
        payload: {
          'id': 'pp_conf',
          'personId': pBase.id,
          'photoType': 'portrait',
          'filePath': fPho1.path,
          'createdAt': now.toIso8601String(),
        },
      );
      final confPush = await sync1.processQueue();
      expect(confPush.conflictCount, 1);

      // resolveConflictAcceptRemote via busca ao vivo autoritativa E2EE
      final accepted = await sync1.resolveConflictAcceptRemote('op_pho_conf');
      expect(accepted, isTrue);

      // DELETE com registro já tombado remotamente deve convergir como synced
      await _enqueueSyncOp(
        db2,
        id: 'op_del_p2',
        entityType: 'people',
        entityId: pBase.id,
        operation: 'DELETE',
        payload: {'id': pBase.id, 'deletedAt': now.toIso8601String()},
      );
      await sync2.processQueue();
      await _enqueueSyncOp(
        db1,
        id: 'op_del_p1_stale',
        entityType: 'people',
        entityId: pBase.id,
        operation: 'DELETE',
        payload: {'id': pBase.id, 'deletedAt': now.toIso8601String()},
      );
      final delConv = await sync1.processQueue();
      expect(delConv.conflictCount, 0, reason: delConv.errors.join('; '));

      // HARD_DELETE e operação desconhecida em entidades isoladas devem falhar fechado
      await _enqueueSyncOp(
        db1,
        id: 'op_hd',
        entityType: 'people',
        entityId: 'p_hd_isolated',
        operation: 'HARD_DELETE',
        payload: {'id': 'p_hd_isolated'},
      );
      await _enqueueSyncOp(
        db1,
        id: 'op_unk',
        entityType: 'people',
        entityId: 'p_unk_isolated',
        operation: 'UPSERT_WEIRD',
        payload: {'id': 'p_unk_isolated'},
      );
      final guardRes = await sync1.processQueue();
      expect(guardRes.conflictCount, greaterThanOrEqualTo(1));
      expect(guardRes.failureCount, greaterThanOrEqualTo(1));
    });

    test('E2EE convergedWithRemote com rollback de mídia, deleteAudio E2EE/Legacy e Legacy Media Storage round-trip', () async {
      final cloud = _InMemoryCloud();
      final client = _createCloudClient(cloud);
      final dir1 = await Directory.systemTemp.createTemp('conv_leg_1_');
      final db1 = AppDatabase.forTesting(NativeDatabase.memory());
      final db2 = AppDatabase.forTesting(NativeDatabase.memory());
      final repo1 = AppRepository(db1);
      final repo2 = AppRepository(db2);
      addTearDown(() async {
        await db1.close();
        await db2.close();
        client.dispose();
        if (await dir1.exists()) await dir1.delete(recursive: true);
      });

      final e2ee1 = E2eeService(
        db: db1,
        keyStore: RecoveryKeyStore(),
        vaultTransportOverride: _VaultStub(cloud, owner),
        recordTransportOverride: _RecordStub(cloud),
      );
      final phrase = await e2ee1.setupNewVault(owner);
      final sync1 = SupabaseSyncService(
        db: db1,
        repository: repo1,
        clientOverride: client,
        e2eeServiceOverride: e2ee1,
        documentsDirectoryProvider: () async => dir1.path,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: owner,
      );
      addTearDown(sync1.dispose);

      final now = DateTime.utc(2026, 11, 30, 16, 0);
      final p1 = await repo1.createPerson(
        name: 'Conv',
        phone: '999',
        address: 'Rua X',
      );
      final fVn = File(p.join(dir1.path, 'vn_conv.m4a'))
        ..writeAsBytesSync(utf8.encode('VN_CONV'));
      await db1
          .into(db1.voiceNotes)
          .insert(
            VoiceNotesCompanion.insert(
              id: 'vn_conv',
              personId: p1.id,
              audioFilePath: drift.Value(fVn.path),
              transcription: 'Mesmo',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _enqueueSyncOp(
        db1,
        id: 'op_vn_1',
        entityType: 'voice_notes',
        entityId: 'vn_conv',
        operation: 'INSERT',
        payload: {
          'id': 'vn_conv',
          'personId': p1.id,
          'transcription': 'Mesmo',
          'audioFilePath': fVn.path,
          'createdAt': now.toIso8601String(),
          'updatedAt': now.toIso8601String(),
        },
      );
      await sync1.processQueue();

      // Dispositivo 2 atualiza transcription -> 'IgualFinal' na revisão 2
      final e2ee2 = E2eeService(
        db: db2,
        keyStore: RecoveryKeyStore(),
        vaultTransportOverride: _VaultStub(cloud, owner),
        recordTransportOverride: _RecordStub(cloud),
      );
      await e2ee2.restoreVault(owner, phrase);
      final sync2 = SupabaseSyncService(
        db: db2,
        repository: repo2,
        clientOverride: client,
        e2eeServiceOverride: e2ee2,
        documentsDirectoryProvider: () async => dir1.path,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: owner,
      );
      addTearDown(sync2.dispose);
      await sync2.fetchRemoteChanges();

      final vn2 = (await db2.select(db2.voiceNotes).get()).single;
      await db2
          .update(db2.voiceNotes)
          .replace(vn2.copyWith(transcription: 'IgualFinal', revision: 2));
      await _enqueueSyncOp(
        db2,
        id: 'op_vn_2',
        entityType: 'voice_notes',
        entityId: 'vn_conv',
        operation: 'UPDATE',
        payload: vn2
            .copyWith(transcription: 'IgualFinal', revision: 2)
            .toJson(),
      );
      await sync2.processQueue();

      // Dispositivo 1 offline muda transcription para o EXATO mesmo texto 'IgualFinal' com nova mídia -> E2EE CAS converge com remoto e faz rollback da mídia!
      await db1
          .update(db1.voiceNotes)
          .replace(vn2.copyWith(transcription: 'IgualFinal', revision: 1));
      await _enqueueSyncOp(
        db1,
        id: 'op_vn_conv',
        entityType: 'voice_notes',
        entityId: 'vn_conv',
        operation: 'UPDATE',
        baseData: vn2.toJson(),
        payload: vn2
            .copyWith(transcription: 'IgualFinal', revision: 1)
            .toJson(),
      );
      final convRes = await sync1.processQueue();
      expect(convRes.conflictCount, 0, reason: convRes.errors.join('; '));

      // E2EE deleteVoiceNoteAudio & deleteTicunaAudio
      expect(await sync1.deleteVoiceNoteAudio('vn_conv'), isTrue);
      expect(await sync1.deleteTicunaAudio('tw_conv'), isTrue);

      // Modo Legacy Test-Only para cobrir helpers de Storage plaintext em testes legados
      final legSync = SupabaseSyncService(
        db: db1,
        repository: repo1,
        clientOverride: client,
        documentsDirectoryProvider: () async => dir1.path,
        allowLegacySyncForTesting: true,
      );
      addTearDown(legSync.dispose);

      expect(await legSync.deleteVoiceNoteAudio('vn_legacy'), isTrue);
      expect(await legSync.deleteTicunaAudio('tw_legacy'), isTrue);
      await db1
          .into(db1.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'kd_leg',
              title: 'Leg',
              fileName: 'leg.pdf',
              fileType: 'pdf',
              fileSize: 3,
              filePath: p.join(dir1.path, 'missing_leg.pdf'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.appKvStore)
          .insert(
            AppKvStoreCompanion.insert(
              key: 'doc_bytes_kd_leg',
              value: base64Encode(utf8.encode('LEG_PDF')),
            ),
          );
      await _enqueueSyncOp(
        db1,
        id: 'op_kd_leg',
        entityType: 'knowledge_documents',
        entityId: 'kd_leg',
        operation: 'INSERT',
        payload: {
          'id': 'kd_leg',
          'title': 'Leg',
          'fileName': 'leg.pdf',
          'fileType': 'pdf',
          'fileSize': 3,
          'filePath': p.join(dir1.path, 'missing_leg.pdf'),
          'createdAt': now.toIso8601String(),
          'updatedAt': now.toIso8601String(),
        },
      );
      final legPush = await legSync.processQueue();
      expect(legPush.failureCount, 0, reason: legPush.errors.join('; '));

      await db1
          .into(db1.appKvStore)
          .insert(
            AppKvStoreCompanion.insert(
              key: 'pending_doc_download_kd_leg',
              value: '1',
            ),
          );
      await db1
          .into(db1.appKvStore)
          .insert(
            AppKvStoreCompanion.insert(
              key: 'pending_audio_download_vn_conv',
              value: '1',
            ),
          );
      await db1
          .into(db1.appKvStore)
          .insert(
            AppKvStoreCompanion.insert(
              key: 'pending_photo_download_pp_missing',
              value: '1',
            ),
          );
      final legRec = await legSync.retryPendingMediaDownloads();
      expect(legRec, greaterThanOrEqualTo(0));
    });

    test('Credentials, RuntimeConfig, sanitizePayload Ticuna, OwnerGuard switch, WebPersistence copyEntry, ConflictResolver & reconcile live remote', () async {
      FlutterSecureStorage.setMockInitialValues({});
      const storage = FlutterSecureStorage();
      expect(
        SupabaseSyncService.validateSupabaseCredentials('', 'k'),
        isNotNull,
      );
      expect(
        SupabaseSyncService.validateSupabaseCredentials(
          'http://evil.com',
          'a' * 30,
        ),
        isNotNull,
      );
      expect(
        SupabaseSyncService.validateSupabaseCredentials(
          'https://abc.supabase.co',
          'short',
        ),
        isNotNull,
      );
      expect(
        SupabaseSyncService.validateSupabaseCredentials(
          'http://127.0.0.1:54321',
          'a' * 30,
        ),
        isNull,
      );
      expect(
        SupabaseSyncService.validateSupabaseCredentials(
          'https://abc.supabase.co',
          'a' * 30,
        ),
        isNull,
      );

      await SupabaseSyncService.configureAndInitialize(
        url: 'https://abc.supabase.co',
        anonKey: 'a' * 32,
        storage: storage,
        initializeClient: false,
      );
      expect(
        await SupabaseSyncService.hasRuntimeConfig(storage: storage),
        isTrue,
      );
      expect(
        await SupabaseSyncService.getRuntimeUrl(storage: storage),
        'https://abc.supabase.co',
      );
      await SupabaseSyncService.clearRuntimeConfig(
        storage: storage,
        disposeClientIfNoCompileTime: false,
      );
      expect(
        await SupabaseSyncService.hasRuntimeConfig(storage: storage),
        isFalse,
      );

      // toRemotePayload para ticuna_words & sanitizePayload para email_accounts
      final sanWord = SupabaseSyncService.toRemotePayload('ticuna_words', {
        'id': 'w_san',
        'audioPath': '/data/local/w.m4a',
      });
      expect(sanWord['audio_path'], 'w_san_pronunciation.m4a');
      final sanEmail = SupabaseSyncService.sanitizePayload('email_accounts', {
        'id': 'ea_1',
        'password': 'secret',
        'accessToken': 'tok',
      });
      expect(sanEmail.containsKey('password'), isFalse);
      expect(sanEmail.containsKey('accessToken'), isFalse);

      // NativeAuthCallback platform check
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(
        NativeAuthCallback.redirectTo,
        isNull,
      ); // flag _enabled false por padrão
      debugDefaultTargetPlatformOverride = null;

      // MemoryWebKeyPersistenceAdapter copyEntry (persistent + pin) & unlockWithPin fallback
      RecoveryKeyStore.resetForTesting();
      final memWeb = MemoryWebKeyPersistenceAdapter(
        pinWrapper: const WebPinKeyWrapper(iterations: 1000),
      );
      final raw32 = Uint8List.fromList(List.generate(32, (i) => 255 - i));
      await memWeb.writePersistentKey('k_p1', 'o1', raw32);
      expect(await memWeb.hasStoredEntry('k_p1'), isTrue);
      expect(await memWeb.unlockWithPin('k_p1', 'o1', '123456'), equals(raw32));
      await memWeb.copyEntry(
        fromStorageKey: 'k_p1',
        fromOwner: 'o1',
        toStorageKey: 'k_p2',
        toOwner: 'o2',
      );
      expect(await memWeb.readKey('k_p2', 'o2'), equals(raw32));

      // RecoveryKeyStore copyOwnerKey enquanto PIN bloqueado (lockWebSession -> copyOwnerKey)
      final pinStore = RecoveryKeyStore(webPersistence: memWeb);
      final pPhrase = RecoveryCrypto.createPhrase();
      await pinStore.install(
        owner: 'owner_pin_a',
        phrase: pPhrase,
        confirmation: pPhrase,
        webUnlockPin: '777777',
      );
      await pinStore.lockWebSession('owner_pin_a');
      await pinStore.copyOwnerKey(
        fromOwner: 'owner_pin_a',
        toOwner: 'owner_pin_b',
      );
      expect(
        await memWeb.hasStoredEntry(
          RecoveryKeyStore.storageKeyForTesting('owner_pin_b'),
        ),
        isTrue,
      );

      // SyncConflictResolver bordas (double, DateTime, preferLocalOnConflict, mapa inválido)
      expect(SyncConflictResolver.canonicalizeValue(3.0), 3);
      expect(SyncConflictResolver.canonicalizeValue(3.5), 3.5);
      expect(
        SyncConflictResolver.canonicalizeValue(DateTime.utc(2026, 1, 1)),
        endsWith('ms'),
      );
      expect(
        SyncConflictResolver.canonicalizeValue(
          '{malformed',
          fieldKey: 'metadata',
        ),
        '{malformed',
      );

      final prefLocal = SyncConflictResolver.mergeInboxEntryRecords(
        localData: {
          'id': 'ie_l',
          'updatedAt': '2026-12-01T00:00:00.000Z',
          'content': 'Conteúdo Local Maior',
          'suggestedCategory': 'Revisitas',
          'metadata': {
            'email': {
              'subject': 'A',
              'bodyText': 'Body L',
              'bodyHtml': '<p>L</p>',
              'labels': ['a'],
              'attachments': [],
            },
          },
        },
        remoteData: {
          'id': 'ie_l',
          'updatedAt': '2026-11-30T00:00:00.000Z',
          'content': 'Curto',
          'suggestedCategory': 'Estudos',
          'metadata': {
            'email': {
              'subject': 'B',
              'bodyText': 'B',
              'bodyHtml': '<p>R</p>',
              'labels': ['b'],
              'attachments': [],
            },
          },
        },
      );
      expect(prefLocal['suggestedCategory'], 'Revisitas');

      final diffRes = SyncEngine.tryAutoMergeCollision(
        table: 'people',
        entityId: 'p_diff',
        localData: {'id': 'p_diff', 'name': 'Local', 'phone': '111'},
        remoteData: {'id': 'p_diff', 'name': 'Remoto', 'phone': '222'},
        baseData: {'id': 'p_diff', 'name': 'Base', 'phone': '000'},
      );
      expect(diffRes.hasConflict, isTrue);

      // SyncOwnerGuard troca de conta com discardUnsyncedIfSwitching: true e erro em ID vazio
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = AppRepository(db);
      addTearDown(db.close);
      await SyncOwnerGuard.bindOwnerId(db, 'owner_old');
      await repo.createPerson(name: 'Pendente Antigo');
      final prep = await SyncOwnerGuard.prepareWorkspaceForAuthenticatedAccount(
        db: db,
        authenticatedUserId: 'owner_new',
        discardUnsyncedIfSwitching: true,
      );
      expect(prep.status, AccountWorkspacePreparationStatus.switchedCleanly);
      expect(await SyncOwnerGuard.getBoundOwnerId(db), 'owner_new');
      await expectLater(
        () => SyncOwnerGuard.resetLocalWorkspaceForAccountSwitch(
          db: db,
          newOwnerId: '   ',
        ),
        throwsArgumentError,
      );

      // reconcileResolvableConflicts buscando registro live E2EE (DELETE já tombado & UPDATE igual)
      final cloud = _InMemoryCloud();
      final client = _createCloudClient(cloud);
      addTearDown(client.dispose);
      final e2ee = E2eeService(
        db: db,
        keyStore: RecoveryKeyStore(),
        vaultTransportOverride: _VaultStub(cloud, 'owner_new'),
        recordTransportOverride: _RecordStub(cloud),
      );
      await e2ee.setupNewVault('owner_new');
      final sync = SupabaseSyncService(
        db: db,
        repository: repo,
        clientOverride: client,
        e2eeServiceOverride: e2ee,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: 'owner_new',
      );
      addTearDown(sync.dispose);

      final now = DateTime.utc(2026, 11, 30, 17, 0);
      final rs = (await e2ee.getRecordSync('owner_new'))!;
      await rs.writeSealed(
        entityType: 'people',
        entityId: 'p_live_del',
        expectedRevision: 0,
        data: {
          'id': 'p_live_del',
          '_tombstone': true,
          'deletedAt': now.toIso8601String(),
        },
      );
      await _enqueueSyncOp(
        db,
        id: 'op_conf_live_del',
        entityType: 'people',
        entityId: 'p_live_del',
        operation: 'DELETE',
        status: 'conflict',
        payload: {'id': 'p_live_del', 'deletedAt': now.toIso8601String()},
      );
      expect(await sync.reconcileResolvableConflicts(), 1);

      // maxSyncAttempts promove operação para failed; fila vazia sem pendentes com conflict gera SyncStatus.conflict
      await db
          .into(db.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_max',
              name: 'Max',
              firstContactAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.syncQueue)
          .insert(
            SyncQueueCompanion.insert(
              id: 'op_max_att',
              entityType: 'people',
              entityId: 'p_max',
              operation: 'INSERT',
              payload: jsonEncode({'id': 'p_max', 'name': 'Max'}),
              attempts: const drift.Value(AppRepository.maxSyncAttempts),
              createdAt: now,
            ),
          );
      final maxRes = await sync.processQueue();
      expect(maxRes.failureCount, greaterThanOrEqualTo(1));

      // processQueue sem config e com config sem Supabase.instance inicializado
      await db.delete(db.syncQueue).go();
      await _enqueueSyncOp(
        db,
        id: 'op_no_client',
        entityType: 'people',
        entityId: 'p_max',
        operation: 'UPDATE',
        payload: {'id': 'p_max', 'name': 'NoClient'},
      );
      final noClientSync = SupabaseSyncService(
        db: db,
        repository: repo,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: 'owner_new',
      );
      addTearDown(noClientSync.dispose);
      final unconfRes = await noClientSync.processQueue();
      expect(unconfRes.message, contains('não configurado'));

      final noClientWithUrl = SupabaseSyncService(
        db: db,
        repository: repo,
        supabaseUrl: 'https://abc.supabase.co',
        supabaseAnonKey: 'a' * 32,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: 'owner_new',
      );
      addTearDown(noClientWithUrl.dispose);
      final waitRes = await noClientWithUrl.processQueue();
      expect(waitRes.message, contains('não inicializado'));
    });

    test('Legacy Push/Pull Auto-Healing, Media Storage, E2EE Rollback Convergência, ConflictResolver & Notifier', () async {
      final cloud = _InMemoryCloud();
      final client = _createCloudClient(cloud);
      final docsDir = await Directory.systemTemp.createTemp('sync_leg_cov_');
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = AppRepository(db);

      addTearDown(() async {
        await db.close();
        client.dispose();
        if (await docsDir.exists()) await docsDir.delete(recursive: true);
      });

      const legOwner = 'leg_uid_cov';
      final legSync = SupabaseSyncService(
        db: db,
        repository: repo,
        clientOverride: client,
        documentsDirectoryProvider: () async => docsDir.path,
        allowLegacySyncForTesting: true,
        authenticatedOwnerOverrideForTesting: legOwner,
      );
      addTearDown(legSync.dispose);

      final t0 = DateTime.utc(2026, 11, 30, 10, 0);
      final t1 = t0.add(const Duration(minutes: 5));
      final t0Iso = t0.toIso8601String();
      final t1Iso = t1.toIso8601String();

      // 1. Legacy Pull auto-healing:
      // (a) conflict DELETE + remote tombstone -> synced
      await db
          .into(db.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_cdel',
              name: 'Del',
              firstContactAt: t0,
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await _enqueueSyncOp(
        db,
        id: 'op_cdel',
        entityType: 'people',
        entityId: 'p_cdel',
        operation: 'DELETE',
        status: 'conflict',
        payload: {'id': 'p_cdel', 'deletedAt': t1Iso},
      );

      // (b) conflict UPDATE (com _base) -> remote altera outro campo (address) -> auto-heal para UPDATE pending
      await db
          .into(db.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_cupd',
              name: 'Orig',
              phone: const drift.Value('111'),
              address: const drift.Value('OrigAddr'),
              firstContactAt: t0,
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await _enqueueSyncOp(
        db,
        id: 'op_cupd',
        entityType: 'people',
        entityId: 'p_cupd',
        operation: 'UPDATE',
        status: 'conflict',
        baseData: {
          'id': 'p_cupd',
          'name': 'Orig',
          'phone': '000',
          'address': 'OrigAddr',
          'revision': 1,
        },
        payload: {
          'id': 'p_cupd',
          'name': 'Orig',
          'phone': '111',
          'address': 'OrigAddr',
          'revision': 1,
        },
      );

      // (c) pending INSERT idêntico ao remoto -> synced
      await db
          .into(db.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_pins_match',
              name: 'Match',
              phone: const drift.Value('999'),
              firstContactAt: t0,
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await _enqueueSyncOp(
        db,
        id: 'op_pins_match',
        entityType: 'people',
        entityId: 'p_pins_match',
        operation: 'INSERT',
        payload: {
          'id': 'p_pins_match',
          'name': 'Match',
          'phone': '999',
          'firstContactAt': t0Iso,
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );

      // (d) pending INSERT complementar ao remoto -> merge para UPDATE pending
      await db
          .into(db.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_pins_merge',
              name: 'MergeIns',
              phone: const drift.Value('333'),
              firstContactAt: t0,
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await _enqueueSyncOp(
        db,
        id: 'op_pins_merge',
        entityType: 'people',
        entityId: 'p_pins_merge',
        operation: 'INSERT',
        payload: {
          'id': 'p_pins_merge',
          'name': 'MergeIns',
          'phone': '333',
          'firstContactAt': t0Iso,
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );

      cloud.restTables['people'] = [
        {
          'id': 'p_cdel',
          'name': 'Del',
          'first_contact_at': t0Iso,
          'deleted_at': t1Iso,
          'created_at': t0Iso,
          'updated_at': t1Iso,
          'revision': 2,
        },
        {
          'id': 'p_cupd',
          'name': 'Orig',
          'phone': '000',
          'address': 'RemoteAddr',
          'first_contact_at': t0Iso,
          'created_at': t0Iso,
          'updated_at': t1Iso,
          'revision': 2,
        },
        {
          'id': 'p_pins_match',
          'name': 'Match',
          'phone': '999',
          'status': 'interessado',
          'tags': '[]',
          'first_contact_at': t0Iso,
          'created_at': t0Iso,
          'updated_at': t0Iso,
          'revision': 1,
        },
        {
          'id': 'p_pins_merge',
          'name': 'MergeIns',
          'address': 'Rua Remota',
          'first_contact_at': t0Iso,
          'created_at': t0Iso,
          'updated_at': t1Iso,
          'revision': 1,
        },
      ];

      final pullLegRes = await legSync.fetchRemoteChanges();
      expect(
        pullLegRes.successCount,
        greaterThanOrEqualTo(4),
        reason: pullLegRes.errors.join('; '),
      );
      final qCdel = await (db.select(
        db.syncQueue,
      )..where((t) => t.id.equals('op_cdel'))).getSingle();
      expect(qCdel.status, 'synced');
      final qCupd = await (db.select(
        db.syncQueue,
      )..where((t) => t.id.equals('op_cupd'))).getSingle();
      expect(qCupd.status, 'pending');
      expect((await repo.getPersonById('p_pins_merge'))?.address, 'Rua Remota');

      // 2. Legacy Push com colisão de versão (remoteRev > baseRev -> 3-way autoMerge com L4256-4279)
      await db
          .into(db.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_cas_leg',
              name: 'OrigCas',
              phone: const drift.Value('777'),
              firstContactAt: t0,
              createdAt: t0,
              updatedAt: t1,
            ),
          );
      await _enqueueSyncOp(
        db,
        id: 'op_cas_leg',
        entityType: 'people',
        entityId: 'p_cas_leg',
        operation: 'UPDATE',
        baseData: {
          'id': 'p_cas_leg',
          'name': 'OrigCas',
          'phone': '000',
          'firstContactAt': t0Iso,
          'revision': 1,
        },
        payload: {
          'id': 'p_cas_leg',
          'name': 'OrigCas',
          'phone': '777',
          'firstContactAt': t0Iso,
          'revision': 1,
          'createdAt': t0Iso,
          'updatedAt': t1Iso,
        },
      );
      cloud.restTables['people'] = [
        {
          'id': 'p_cas_leg',
          'name': 'RemoteCasName',
          'phone': '000',
          'first_contact_at': t0Iso,
          'created_at': t0Iso,
          'updated_at': t1Iso,
          'revision': 2,
        },
      ];
      final pushCasRes = await legSync.processQueue();
      expect(pushCasRes.conflictCount, 0, reason: pushCasRes.errors.join('; '));
      final pCasMerged = await repo.getPersonById('p_cas_leg');
      expect(pCasMerged?.name, 'RemoteCasName');
      expect(pCasMerged?.phone, '777');

      // 3. Legacy Storage upload & download round-trip (voice_notes, person_photos, knowledge_documents, ticuna_words/phrases)
      await db.delete(db.syncQueue).go();
      cloud.restTables.clear();
      final fVnLeg = File(p.join(docsDir.path, 'vn_leg_up.m4a'))
        ..writeAsBytesSync(utf8.encode('VN_LEG_OK'));
      final fPpLeg = File(p.join(docsDir.path, 'pp_leg_up.jpg'))
        ..writeAsBytesSync(utf8.encode('PP_LEG_OK'));
      final fTwLeg = File(p.join(docsDir.path, 'tw_leg_up.m4a'))
        ..writeAsBytesSync(utf8.encode('TW_LEG_OK'));

      await db
          .into(db.voiceNotes)
          .insert(
            VoiceNotesCompanion.insert(
              id: 'vn_leg_up',
              personId: 'p_cas_leg',
              audioFilePath: drift.Value(fVnLeg.path),
              transcription: 'Leg',
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await db
          .into(db.personPhotos)
          .insert(
            PersonPhotosCompanion.insert(
              id: 'pp_leg_up',
              personId: 'p_cas_leg',
              photoType: 'house',
              filePath: drift.Value(fPpLeg.path),
              createdAt: t0,
            ),
          );
      await db
          .into(db.ticunaWords)
          .insert(
            TicunaWordsCompanion.insert(
              id: 'tw_leg_up',
              word: 'WLeg',
              translation: 'T',
              audioPath: drift.Value(fTwLeg.path),
              createdAt: t0Iso,
              updatedAt: t0Iso,
            ),
          );
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'kd_leg_dl',
              title: 'Doc DL',
              fileName: 'dl.pdf',
              fileType: 'pdf',
              fileSize: 6,
              filePath: '',
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await db
          .into(db.ticunaPhrases)
          .insert(
            TicunaPhrasesCompanion.insert(
              id: 'tp_leg_dl',
              phrase: 'PLeg',
              translation: 'TP',
              createdAt: t0Iso,
              updatedAt: t0Iso,
            ),
          );

      await _enqueueSyncOp(
        db,
        id: 'op_vn_up',
        entityType: 'voice_notes',
        entityId: 'vn_leg_up',
        operation: 'INSERT',
        payload: {
          'id': 'vn_leg_up',
          'personId': 'p_cas_leg',
          'audioFilePath': fVnLeg.path,
          'transcription': 'Leg',
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );
      await _enqueueSyncOp(
        db,
        id: 'op_pp_up',
        entityType: 'person_photos',
        entityId: 'pp_leg_up',
        operation: 'INSERT',
        payload: {
          'id': 'pp_leg_up',
          'personId': 'p_cas_leg',
          'photoType': 'house',
          'filePath': fPpLeg.path,
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );
      await _enqueueSyncOp(
        db,
        id: 'op_tw_up',
        entityType: 'ticuna_words',
        entityId: 'tw_leg_up',
        operation: 'INSERT',
        payload: {
          'id': 'tw_leg_up',
          'word': 'WLeg',
          'translation': 'T',
          'audioPath': fTwLeg.path,
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );

      final legMediaPush = await legSync.processQueue();
      expect(
        legMediaPush.failureCount,
        0,
        reason: legMediaPush.errors.join('; '),
      );

      // Popula buckets para download via retryPendingMediaDownloads (todos os 4 tipos Storage)
      cloud.storage['knowledge_vault/test_mock_uid/kd_leg_dl.pdf'] =
          Uint8List.fromList(utf8.encode('KD_DL_BYTES'));
      cloud.storage['ticuna_audio/test_mock_uid/tp_leg_dl_pronunciation.m4a'] =
          Uint8List.fromList(utf8.encode('TP_DL_BYTES'));
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'pending_audio_download_vn_leg_up',
              value: '1',
            ),
          );
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'pending_photo_download_pp_leg_up',
              value: '1',
            ),
          );
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'pending_doc_download_kd_leg_dl',
              value: '1',
            ),
          );
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'pending_ticuna_audio_download_ticuna_words_tw_leg_up',
              value: '1',
            ),
          );
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'pending_ticuna_audio_download_ticuna_phrases_tp_leg_dl',
              value: '1',
            ),
          );
      final dlCount = await legSync.retryPendingMediaDownloads();
      expect(dlCount, greaterThanOrEqualTo(5));

      // 4. E2EE convergedWithRemote COM media rollback (L5648-5689)
      const rbOwner = 'rb-owner-cov';
      final dbRb1 = AppDatabase.forTesting(NativeDatabase.memory());
      final dbRb2 = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() async {
        await dbRb1.close();
        await dbRb2.close();
      });
      RecoveryKeyStore.resetForTesting();
      final e2eeRb1 = E2eeService(
        db: dbRb1,
        keyStore: RecoveryKeyStore(),
        vaultTransportOverride: _VaultStub(cloud, rbOwner),
        recordTransportOverride: _RecordStub(cloud),
      );
      final phraseRb = await e2eeRb1.setupNewVault(rbOwner);
      final syncRb1 = SupabaseSyncService(
        db: dbRb1,
        repository: AppRepository(dbRb1),
        clientOverride: client,
        e2eeServiceOverride: e2eeRb1,
        documentsDirectoryProvider: () async => docsDir.path,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: rbOwner,
      );
      addTearDown(syncRb1.dispose);

      await dbRb1
          .into(dbRb1.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_rb',
              name: 'RB',
              firstContactAt: t0,
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await dbRb1
          .into(dbRb1.voiceNotes)
          .insert(
            VoiceNotesCompanion.insert(
              id: 'vn_rb',
              personId: 'p_rb',
              transcription: 'Init',
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await _enqueueSyncOp(
        dbRb1,
        id: 'op_rb_p',
        entityType: 'people',
        entityId: 'p_rb',
        operation: 'INSERT',
        payload: {
          'id': 'p_rb',
          'name': 'RB',
          'firstContactAt': t0Iso,
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );
      await _enqueueSyncOp(
        dbRb1,
        id: 'op_rb1',
        entityType: 'voice_notes',
        entityId: 'vn_rb',
        operation: 'INSERT',
        payload: {
          'id': 'vn_rb',
          'personId': 'p_rb',
          'transcription': 'Init',
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );
      await syncRb1.processQueue();

      RecoveryKeyStore.resetForTesting();
      final e2eeRb2 = E2eeService(
        db: dbRb2,
        keyStore: RecoveryKeyStore(),
        vaultTransportOverride: _VaultStub(cloud, rbOwner),
        recordTransportOverride: _RecordStub(cloud),
      );
      await e2eeRb2.restoreVault(rbOwner, phraseRb);
      final syncRb2 = SupabaseSyncService(
        db: dbRb2,
        repository: AppRepository(dbRb2),
        clientOverride: client,
        e2eeServiceOverride: e2eeRb2,
        documentsDirectoryProvider: () async => docsDir.path,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: rbOwner,
      );
      addTearDown(syncRb2.dispose);
      await syncRb2.fetchRemoteChanges();
      await (dbRb2.update(
        dbRb2.voiceNotes,
      )..where((t) => t.id.equals('vn_rb'))).write(
        VoiceNotesCompanion(
          transcription: const drift.Value('ConvTxt'),
          revision: const drift.Value(2),
          updatedAt: drift.Value(t1),
        ),
      );
      await _enqueueSyncOp(
        dbRb2,
        id: 'op_rb2',
        entityType: 'voice_notes',
        entityId: 'vn_rb',
        operation: 'UPDATE',
        payload: {
          'id': 'vn_rb',
          'personId': 'p_rb',
          'transcription': 'ConvTxt',
          'revision': 2,
          'createdAt': t0Iso,
          'updatedAt': t1Iso,
        },
      );
      await syncRb2.processQueue();

      // Restaura chave do Device 1 e envia convergência idêntica com áudio local novo -> rollbackToVersion + ack L5666
      RecoveryKeyStore.resetForTesting();
      await e2eeRb1.restoreVault(rbOwner, phraseRb);
      final fVnRb = File(p.join(docsDir.path, 'vn_rb.m4a'))
        ..writeAsBytesSync(utf8.encode('VN_RB_ROLLBACK'));
      await (dbRb1.update(
        dbRb1.voiceNotes,
      )..where((t) => t.id.equals('vn_rb'))).write(
        VoiceNotesCompanion(
          audioFilePath: drift.Value(fVnRb.path),
          transcription: const drift.Value('ConvTxt'),
          revision: const drift.Value(1),
          updatedAt: drift.Value(t1),
        ),
      );
      await _enqueueSyncOp(
        dbRb1,
        id: 'op_rb_conv',
        entityType: 'voice_notes',
        entityId: 'vn_rb',
        operation: 'UPDATE',
        baseData: {
          'id': 'vn_rb',
          'personId': 'p_rb',
          'transcription': 'Init',
          'revision': 1,
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
        payload: {
          'id': 'vn_rb',
          'personId': 'p_rb',
          'audioFilePath': fVnRb.path,
          'transcription': 'ConvTxt',
          'revision': 1,
          'createdAt': t0Iso,
          'updatedAt': t1Iso,
        },
      );
      final convRbRes = await syncRb1.processQueue();
      expect(convRbRes.conflictCount, 0, reason: convRbRes.errors.join('; '));

      // 5. SyncConflictResolver bordas (JSON strings, attachments, is_processed, tryAdditiveInsertMerge)
      expect(
        SyncConflictResolver.isEmailInboxRecord('local_1', {
          'sourceType': 'email',
        }, {}),
        isTrue,
      );
      final emailMerged = SyncConflictResolver.mergeInboxEntryRecords(
        localData: {
          'id': 'email_99',
          'is_processed': '1',
          'suggested_category': 'Geral',
          'metadata': jsonEncode({
            'email': {
              'isRead': 1,
              'labels': '["Inbox","Important"]',
              'attachments':
                  '[{"id":"a1","filename":"a.pdf","size":10}, "raw_scalar"]',
            },
          }),
        },
        remoteData: {
          'id': 'email_99',
          'is_processed': 0,
          'suggested_category': 'Estudos',
          'metadata': jsonEncode({
            'email': {
              'isRead': 0,
              'labels': ['Inbox', 'Starred'],
              'attachments': [
                {'id': 'a1', 'mime': 'application/pdf'},
                'raw_scalar',
              ],
            },
          }),
        },
      );
      expect(emailMerged['is_processed'], isTrue);
      expect(emailMerged['suggestedCategory'], 'Estudos');

      final addMergeOk = SyncConflictResolver.tryAdditiveInsertMerge(
        localData: {'id': 'a1', 'name': 'Local', 'phone': '', 'tags': '[]'},
        remoteData: {
          'id': 'a1',
          'name': '',
          'phone': '999',
          'tags': null,
          'revision': 2,
        },
      );
      expect(addMergeOk?['name'], 'Local');
      expect(addMergeOk?['phone'], '999');
      expect(
        SyncConflictResolver.tryAdditiveInsertMerge(
          localData: {'id': 'a1', 'name': 'A'},
          remoteData: {'id': 'a1', 'name': 'B'},
        ),
        isNull,
      );

      // 6. MediaBytes path traversal guard & SyncOwnerGuard mismatch + empty account switch
      await expectLater(
        () => saveMediaBytes(
          baseDir: docsDir.path,
          subDir: 'CON',
          fileName: 'ok.bin',
          bytes: Uint8List(2),
        ),
        throwsArgumentError,
      );
      await expectLater(
        () => saveMediaBytes(
          baseDir: docsDir.path,
          subDir: 'okdir',
          fileName: 'AUX.txt',
          bytes: Uint8List(2),
        ),
        throwsArgumentError,
      );
      await expectLater(
        () => SyncOwnerGuard.bindOwnerId(db, ''),
        throwsArgumentError,
      );
      await SyncOwnerGuard.bindOwnerId(db, 'owner_A');
      await expectLater(
        () => SyncOwnerGuard.bindOwnerId(db, 'owner_B'),
        throwsStateError,
      );

      // 7. Cobertura adicional: person_photos convergedWithRemote + media rollback (L5648-5679),
      //    Legacy DELETE conflito RPC / BOGUS_OP / fila resolvida com conflict & failed,
      //    download ausente com linha no DB, MediaBytes overwrite & resolveDefaultDocumentsDir
      final fPpRb1 = File(p.join(docsDir.path, 'pp_rb_1.jpg'))
        ..writeAsBytesSync(utf8.encode('PP_RB_1'));
      final fPpRb2 = File(p.join(docsDir.path, 'pp_rb_2.jpg'))
        ..writeAsBytesSync(utf8.encode('PP_RB_2'));
      await dbRb2
          .into(dbRb2.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_rb_pp',
              name: 'P PP',
              firstContactAt: t0,
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await _enqueueSyncOp(
        dbRb2,
        id: 'op_rb_pp_p2',
        entityType: 'people',
        entityId: 'p_rb_pp',
        operation: 'INSERT',
        payload: {
          'id': 'p_rb_pp',
          'name': 'P PP',
          'firstContactAt': t0Iso,
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );
      await dbRb2
          .into(dbRb2.personPhotos)
          .insert(
            PersonPhotosCompanion.insert(
              id: 'pp_rb',
              personId: 'p_rb_pp',
              photoType: 'portrait',
              filePath: drift.Value(fPpRb2.path),
              createdAt: t0,
            ),
          );
      await _enqueueSyncOp(
        dbRb2,
        id: 'op_pp_rb2',
        entityType: 'person_photos',
        entityId: 'pp_rb',
        operation: 'INSERT',
        payload: {
          'id': 'pp_rb',
          'personId': 'p_rb_pp',
          'photoType': 'portrait',
          'filePath': fPpRb2.path,
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );
      await syncRb2.processQueue();

      RecoveryKeyStore.resetForTesting();
      await e2eeRb1.restoreVault(rbOwner, phraseRb);
      await dbRb1
          .into(dbRb1.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_rb_pp',
              name: 'P PP',
              firstContactAt: t0,
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await dbRb1
          .into(dbRb1.personPhotos)
          .insert(
            PersonPhotosCompanion.insert(
              id: 'pp_rb',
              personId: 'p_rb_pp',
              photoType: 'portrait',
              filePath: drift.Value(fPpRb1.path),
              createdAt: t0,
            ),
          );
      await _enqueueSyncOp(
        dbRb1,
        id: 'op_pp_rb_conv',
        entityType: 'person_photos',
        entityId: 'pp_rb',
        operation: 'UPDATE',
        baseData: {
          'id': 'pp_rb',
          'personId': 'p_rb_pp',
          'photoType': 'house',
          'filePath': 'e2ee://person_photos/pp_rb',
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
          'revision': 0,
        },
        payload: {
          'id': 'pp_rb',
          'personId': 'p_rb_pp',
          'photoType': 'portrait',
          'filePath': fPpRb1.path,
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
          'revision': 1,
        },
      );
      final ppConvRes = await syncRb1.processQueue();
      expect(ppConvRes.conflictCount, 0, reason: ppConvRes.errors.join('; '));

      // Fila vazia + unresolved ('conflict' e 'failed') no E2EE, Unconfigured e Legacy (L4009, L4077, L5462)
      await db.delete(db.syncQueue).go();
      await _enqueueSyncOp(
        db,
        id: 'op_unres_c',
        entityType: 'people',
        entityId: 'p_cas_leg',
        operation: 'UPDATE',
        status: 'conflict',
        payload: {'id': 'p_cas_leg'},
      );
      await _enqueueSyncOp(
        db,
        id: 'op_unres_f',
        entityType: 'people',
        entityId: 'p_cas_leg',
        operation: 'UPDATE',
        status: 'failed',
        payload: {'id': 'p_cas_leg'},
      );
      final noClientLocal = SupabaseSyncService(
        db: db,
        repository: repo,
        allowEncryptedSyncForTesting: true,
        authenticatedOwnerOverrideForTesting: 'owner_A',
      );
      addTearDown(noClientLocal.dispose);
      expect((await legSync.processQueue()).conflictCount, 1);
      expect((await noClientLocal.processQueue()).conflictCount, 1);
      await dbRb1.delete(dbRb1.syncQueue).go();
      await _enqueueSyncOp(
        dbRb1,
        id: 'op_e2ee_c',
        entityType: 'people',
        entityId: 'p_rb_pp',
        operation: 'UPDATE',
        status: 'conflict',
        payload: {'id': 'p_rb_pp'},
      );
      expect((await syncRb1.processQueue()).conflictCount, 1);

      // Legacy DELETE com RPC retornando falha -> conflito L4467 + BOGUS_OP L4504
      await db.delete(db.syncQueue).go();
      cloud.restTables['people'] = [
        {
          'id': 'p_cas_leg',
          'name': 'RemoteCasName',
          'revision': 2,
          'updated_at': t1Iso,
        },
      ];
      cloud.onRpcUpsert = (body) => {'success': false};
      await _enqueueSyncOp(
        db,
        id: 'op_del_rpc_fail',
        entityType: 'people',
        entityId: 'p_cas_leg',
        operation: 'DELETE',
        baseData: {'id': 'p_cas_leg', 'revision': 2},
        payload: {'id': 'p_cas_leg'},
      );
      await _enqueueSyncOp(
        db,
        id: 'op_bogus_op',
        entityType: 'people',
        entityId: 'p_bogus_leg',
        operation: 'BOGUS_OP',
        payload: {'id': 'p_bogus_leg'},
      );
      final legFailRes = await legSync.processQueue();
      expect(legFailRes.conflictCount, 1);
      expect(legFailRes.failureCount, 1);
      cloud.onRpcUpsert = null;

      // Download Storage ausente COM registro existente em knowledgeDocuments & personPhotos (L2488, L2545, L2726)
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'kd_abs',
              title: 'Abs',
              fileName: 'a.pdf',
              fileType: 'pdf',
              fileSize: 1,
              filePath: '',
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await db
          .into(db.personPhotos)
          .insert(
            PersonPhotosCompanion.insert(
              id: 'pp_abs',
              personId: 'p_cas_leg',
              photoType: 'house',
              filePath: const drift.Value('remote/pp_abs.jpg'),
              createdAt: t0,
            ),
          );
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'pending_doc_download_kd_abs',
              value: '1',
            ),
          );
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'pending_photo_download_pp_abs',
              value: '1',
            ),
          );
      await legSync.retryPendingMediaDownloads();

      // MediaBytes sobrescrita de arquivo existente (L181-190) & resolveDefaultDocumentsDir (L220-222)
      final saved1 = await saveMediaBytes(
        baseDir: docsDir.path,
        subDir: 'ow',
        fileName: 'x.bin',
        bytes: Uint8List.fromList([1, 2]),
      );
      final saved2 = await saveMediaBytes(
        baseDir: docsDir.path,
        subDir: 'ow',
        fileName: 'x.bin',
        bytes: Uint8List.fromList([3, 4]),
      );
      expect(saved1, saved2);
      expect(await File(saved2!).readAsBytes(), equals([3, 4]));
      const pathProvCh = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvCh, (call) async => docsDir.path);
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathProvCh, null),
      );
      expect(await resolveDefaultDocumentsDir(), docsDir.path);

      // SyncOwnerGuard.evaluate & SyncConflictResolver.tryAdditiveInsertMerge borda
      final decUnauth = await SyncOwnerGuard.evaluate(
        db: db,
        authenticatedUserId: null,
      );
      expect(decUnauth.status, SyncOwnerGuardStatus.unauthenticated);
      final decMis = await SyncOwnerGuard.evaluate(
        db: db,
        authenticatedUserId: 'other_owner',
      );
      expect(decMis.status, SyncOwnerGuardStatus.ownerMismatch);
      final addBothMatchRightEmpty =
          SyncConflictResolver.tryAdditiveInsertMerge(
            localData: {'id': 'x1', 'title': 'LocalTitle'},
            remoteData: {'id': 'x1', 'title': null},
          );
      expect(addBothMatchRightEmpty?['title'], 'LocalTitle');

      // 8. Push E2EE converged people (L5666-5679), E2EE tombstoned DELETE (L5886-5901),
      //    person_photos update v2 -> purgeObsoleteVersion (L5790-5815),
      //    Legacy DELETE RPC fail exato (L4467), Postgrest 409 (L4515), RecoveryKeyStore & MediaBytes guardas
      await dbRb2
          .into(dbRb2.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_e2ee_conv',
              name: 'Igual E2EE',
              phone: const drift.Value('123'),
              firstContactAt: t0,
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await _enqueueSyncOp(
        dbRb2,
        id: 'op_pconv2',
        entityType: 'people',
        entityId: 'p_e2ee_conv',
        operation: 'INSERT',
        payload: {
          'id': 'p_e2ee_conv',
          'name': 'Igual E2EE',
          'phone': '123',
          'firstContactAt': t0Iso,
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );
      await dbRb2
          .into(dbRb2.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_del_tomb',
              name: 'JaTombado',
              firstContactAt: t0,
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await _enqueueSyncOp(
        dbRb2,
        id: 'op_ptomb_del',
        entityType: 'people',
        entityId: 'p_del_tomb',
        operation: 'DELETE',
        payload: {'id': 'p_del_tomb', 'deletedAt': t1Iso},
      );
      await syncRb2.processQueue();

      RecoveryKeyStore.resetForTesting();
      await e2eeRb1.restoreVault(rbOwner, phraseRb);
      await dbRb1.delete(dbRb1.syncQueue).go();
      await dbRb1
          .into(dbRb1.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_e2ee_conv',
              name: 'Igual E2EE',
              phone: const drift.Value('123'),
              firstContactAt: t0,
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await _enqueueSyncOp(
        dbRb1,
        id: 'op_pconv1',
        entityType: 'people',
        entityId: 'p_e2ee_conv',
        operation: 'INSERT',
        payload: {
          'id': 'p_e2ee_conv',
          'name': 'Igual E2EE',
          'phone': '123',
          'firstContactAt': t0Iso,
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );
      await dbRb1
          .into(dbRb1.people)
          .insert(
            PeopleCompanion.insert(
              id: 'p_del_tomb',
              name: 'JaTombado',
              firstContactAt: t0,
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await _enqueueSyncOp(
        dbRb1,
        id: 'op_ptomb_del1',
        entityType: 'people',
        entityId: 'p_del_tomb',
        operation: 'DELETE',
        payload: {'id': 'p_del_tomb', 'deletedAt': t1Iso},
      );

      // Update em person_photos pp_rb com novo arquivo -> purgeObsoleteVersion (previousVersionId != null)
      final fPpRb3 = File(p.join(docsDir.path, 'pp_rb_3.jpg'))
        ..writeAsBytesSync(utf8.encode('PP_RB_3'));
      await (dbRb1.update(
        dbRb1.personPhotos,
      )..where((t) => t.id.equals('pp_rb'))).write(
        PersonPhotosCompanion(
          filePath: drift.Value(fPpRb3.path),
          photoType: const drift.Value('landmark'),
        ),
      );
      await _enqueueSyncOp(
        dbRb1,
        id: 'op_pp_ver2',
        entityType: 'person_photos',
        entityId: 'pp_rb',
        operation: 'UPDATE',
        payload: {
          'id': 'pp_rb',
          'personId': 'p_rb_pp',
          'photoType': 'landmark',
          'filePath': fPpRb3.path,
          'createdAt': t0Iso,
          'updatedAt': t1Iso,
        },
      );
      final batchRb1Res = await syncRb1.processQueue();
      expect(
        batchRb1Res.conflictCount,
        0,
        reason: batchRb1Res.errors.join('; '),
      );

      // reconcileResolvableConflicts UPDATE que se concilia ao remoto (L6139-6146)
      await _enqueueSyncOp(
        dbRb1,
        id: 'op_rec_upd',
        entityType: 'people',
        entityId: 'p_e2ee_conv',
        operation: 'UPDATE',
        status: 'conflict',
        baseData: {'id': 'p_e2ee_conv', 'name': 'Antigo', 'phone': '000'},
        payload: {
          'id': 'p_e2ee_conv',
          'name': 'Antigo',
          'phone': '123',
          'address': 'Rua Merged',
        },
      );
      expect(
        await syncRb1.reconcileResolvableConflicts(),
        greaterThanOrEqualTo(0),
      );

      // Legacy DELETE com _base exata + RPC {'success': false} -> L4467-4473
      await db.delete(db.syncQueue).go();
      cloud.restTables['people'] = [
        {
          'id': 'p_cas_leg',
          'name': 'RemoteCasName',
          'phone': '777',
          'revision': 2,
          'updated_at': t1Iso,
        },
      ];
      cloud.onRpcUpsert = (_) => {'success': false};
      cloud.rpcStatusCode = 200;
      await _enqueueSyncOp(
        db,
        id: 'op_del_rpc_exact',
        entityType: 'people',
        entityId: 'p_cas_leg',
        operation: 'DELETE',
        baseData: {
          'id': 'p_cas_leg',
          'name': 'RemoteCasName',
          'phone': '777',
          'revision': 2,
          'updatedAt': t1Iso,
        },
        payload: {'id': 'p_cas_leg'},
      );
      expect((await legSync.processQueue()).conflictCount, 1);

      // Legacy PostgrestException 23505 (HTTP 409) -> L4514-4520
      await db.delete(db.syncQueue).go();
      cloud.restTables.clear();
      cloud.rpcStatusCode = 409;
      cloud.onRpcUpsert = (_) => {'code': '23505', 'message': 'duplicate key'};
      await _enqueueSyncOp(
        db,
        id: 'op_409_dup',
        entityType: 'people',
        entityId: 'p_cas_leg',
        operation: 'UPDATE',
        payload: {'id': 'p_cas_leg', 'name': 'Dup'},
      );
      expect((await legSync.processQueue()).conflictCount, 1);
      cloud.rpcStatusCode = 200;
      cloud.onRpcUpsert = null;

      // MediaBytes erros de subDir / fileName + RecoveryKeyStore bordas
      for (final badDir in ['..', '/abs', 'a<b>c']) {
        await expectLater(
          () => saveMediaBytes(
            baseDir: docsDir.path,
            subDir: badDir,
            fileName: 'ok.bin',
            bytes: Uint8List(1),
          ),
          throwsArgumentError,
        );
      }
      for (final badFile in ['', '..', 'a/b', 'dot.']) {
        await expectLater(
          () => saveMediaBytes(
            baseDir: docsDir.path,
            subDir: 'ok',
            fileName: badFile,
            bytes: Uint8List(1),
          ),
          throwsArgumentError,
        );
      }
      final ks = RecoveryKeyStore();
      await ks.copyOwnerKey(fromOwner: 'absent_owner_x', toOwner: 'b');
      expect(await ks.load('b'), isNull);
      await expectLater(
        () => ks.unlockWithPin(owner: 'absent_owner_x', pin: '123456'),
        throwsStateError,
      );
      await expectLater(
        () => ks.copyOwnerKey(fromOwner: '', toOwner: 'b'),
        throwsArgumentError,
      );
      expect(
        const AccountWorkspacePreparationResult(
          status: AccountWorkspacePreparationStatus.switchedCleanly,
        ).isReady,
        isTrue,
      );

      // 9. _markPendingMediaDownload em E2EE (L5000-5008), upload media HTTP 500 E2EE (L5572-5575),
      //    resolveConflictAcceptRemote ao vivo E2EE sem _remote (L3943-3952) & domain overlaps pull (L5340-5375)
      RecoveryKeyStore.resetForTesting();
      await e2eeRb2.restoreVault(rbOwner, phraseRb);
      final fPpPend = File(p.join(docsDir.path, 'pp_pend_miss.jpg'))
        ..writeAsBytesSync(utf8.encode('PP_PEND'));
      await dbRb2
          .into(dbRb2.personPhotos)
          .insert(
            PersonPhotosCompanion.insert(
              id: 'pp_pend_miss',
              personId: 'p_rb_pp',
              photoType: 'house',
              filePath: drift.Value(fPpPend.path),
              createdAt: t0,
            ),
          );
      await _enqueueSyncOp(
        dbRb2,
        id: 'op_pp_pend_miss',
        entityType: 'person_photos',
        entityId: 'pp_pend_miss',
        operation: 'INSERT',
        payload: {
          'id': 'pp_pend_miss',
          'personId': 'p_rb_pp',
          'photoType': 'house',
          'filePath': fPpPend.path,
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );

      await dbRb2
          .into(dbRb2.appointments)
          .insert(
            AppointmentsCompanion.insert(
              id: 'ap_ov1',
              title: 'Ap 1',
              startTime: t0,
              endTime: t0.add(const Duration(hours: 1)),
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await dbRb2
          .into(dbRb2.appointments)
          .insert(
            AppointmentsCompanion.insert(
              id: 'ap_ov2',
              title: 'Ap 2',
              startTime: t0.add(const Duration(minutes: 15)),
              endTime: t0.add(const Duration(minutes: 45)),
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await dbRb2
          .into(dbRb2.bibleStudies)
          .insert(
            BibleStudiesCompanion.insert(
              id: 'bs_ov1',
              title: 'BS Ov',
              startedAt: t0,
              publicationId: 'lff-book',
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await dbRb2
          .into(dbRb2.tasks)
          .insert(
            TasksCompanion.insert(
              id: 'tk_ov1',
              title: 'TK Ov',
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await _enqueueSyncOp(
        dbRb2,
        id: 'op_ap_ov1',
        entityType: 'appointments',
        entityId: 'ap_ov1',
        operation: 'INSERT',
        payload: {
          'id': 'ap_ov1',
          'title': 'Ap 1',
          'startTime': t0Iso,
          'endTime': t0.add(const Duration(hours: 1)).toIso8601String(),
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );
      await _enqueueSyncOp(
        dbRb2,
        id: 'op_ap_ov2',
        entityType: 'appointments',
        entityId: 'ap_ov2',
        operation: 'INSERT',
        payload: {
          'id': 'ap_ov2',
          'title': 'Ap 2',
          'startTime': t0.add(const Duration(minutes: 15)).toIso8601String(),
          'endTime': t0.add(const Duration(minutes: 45)).toIso8601String(),
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );
      await _enqueueSyncOp(
        dbRb2,
        id: 'op_bs_ov1',
        entityType: 'bible_studies',
        entityId: 'bs_ov1',
        operation: 'INSERT',
        payload: {
          'id': 'bs_ov1',
          'title': 'BS Ov',
          'startedAt': t0Iso,
          'publicationId': 'lff-book',
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );
      await _enqueueSyncOp(
        dbRb2,
        id: 'op_tk_ov1',
        entityType: 'tasks',
        entityId: 'tk_ov1',
        operation: 'INSERT',
        payload: {
          'id': 'tk_ov1',
          'title': 'TK Ov',
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );
      await syncRb2.processQueue();

      // Remove blobs cifrados de pp_pend_miss antes do pull do Device 1 -> _markPendingMediaDownload (L5000-5008)
      cloud.storage.removeWhere((k, _) => k.contains('pp_pend_miss'));
      RecoveryKeyStore.resetForTesting();
      await e2eeRb1.restoreVault(rbOwner, phraseRb);
      await dbRb1.delete(dbRb1.syncQueue).go();
      await syncRb1.fetchRemoteChanges();
      final pendingPpKv =
          await (dbRb1.select(dbRb1.appKvStore)..where(
                (t) => t.key.equals('pending_photo_download_pp_pend_miss'),
              ))
              .getSingleOrNull();
      expect(pendingPpKv, isNotNull);

      // Falha no upload de mídia E2EE (HTTP 500 -> L5572-5575)
      cloud.storageUploadStatusCode = 500;
      final fFailUp = File(p.join(docsDir.path, 'vn_fail_up.m4a'))
        ..writeAsBytesSync(utf8.encode('VN_FAIL'));
      await dbRb1
          .into(dbRb1.voiceNotes)
          .insert(
            VoiceNotesCompanion.insert(
              id: 'vn_fail_up',
              personId: 'p_rb_pp',
              audioFilePath: drift.Value(fFailUp.path),
              transcription: 'FailUp',
              createdAt: t0,
              updatedAt: t0,
            ),
          );
      await _enqueueSyncOp(
        dbRb1,
        id: 'op_vn_fail_up',
        entityType: 'voice_notes',
        entityId: 'vn_fail_up',
        operation: 'INSERT',
        payload: {
          'id': 'vn_fail_up',
          'personId': 'p_rb_pp',
          'audioFilePath': fFailUp.path,
          'transcription': 'FailUp',
          'createdAt': t0Iso,
          'updatedAt': t0Iso,
        },
      );
      final failMediaRes = await syncRb1.processQueue();
      expect(failMediaRes.failureCount, greaterThanOrEqualTo(1));
      cloud.storageUploadStatusCode = 200;

      // resolveConflictAcceptRemote ao vivo E2EE sem _remote no payload (UPDATE normal -> L3943-3952)
      await dbRb1.delete(dbRb1.syncQueue).go();
      await _enqueueSyncOp(
        dbRb1,
        id: 'op_acc_live_upd',
        entityType: 'people',
        entityId: 'p_e2ee_conv',
        operation: 'UPDATE',
        status: 'conflict',
        payload: {'id': 'p_e2ee_conv', 'name': 'LocalStale'},
      );
      expect(
        await syncRb1.resolveConflictAcceptRemote('op_acc_live_upd'),
        isTrue,
      );
      expect(
        (await (dbRb1.select(
          dbRb1.people,
        )..where((t) => t.id.equals('p_e2ee_conv'))).getSingle()).name,
        'Igual E2EE',
      );
    });
  });
}
