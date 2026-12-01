import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/app_logger.dart';
import '../core/sync_timestamp.dart';
import '../database/app_database.dart';
import '../database/repository.dart';
import '../ui/providers.dart';
import 'domain_conflict_detector.dart';
import 'media_bytes.dart';
import 'native_auth_callback.dart';
import 'sync_conflict_resolver.dart';
import 'sync_engine.dart';
import 'sync_owner_guard.dart';
import 'sync_privacy_policy.dart';
import 'supabase_config.dart';
import 'crypto/e2ee_service.dart';
import 'crypto/encrypted_media_transfer.dart';
import 'crypto/encrypted_record.dart';
import 'crypto/encrypted_record_checkpoint.dart';
import 'crypto/encrypted_record_sync.dart';
import 'e2ee_local_backfill.dart';
import 'realtime_sync_notifier.dart';

class SyncProcessResult {
  final int totalProcessed;
  final int successCount;
  final int failureCount;
  final int conflictCount;
  final String message;
  final List<String> errors;

  const SyncProcessResult({
    required this.totalProcessed,
    required this.successCount,
    required this.failureCount,
    required this.conflictCount,
    required this.message,
    this.errors = const [],
  });

  bool get success => failureCount == 0 && conflictCount == 0 && errors.isEmpty;
}

class EncryptedMediaUploadResult {
  final bool success;
  final String? bucket;
  final String? mediaId;
  final String? newVersionId;
  final String? previousVersionId;

  const EncryptedMediaUploadResult({
    required this.success,
    this.bucket,
    this.mediaId,
    this.newVersionId,
    this.previousVersionId,
  });

  static const EncryptedMediaUploadResult failure = EncryptedMediaUploadResult(
    success: false,
  );
  static const EncryptedMediaUploadResult none = EncryptedMediaUploadResult(
    success: true,
  );
}

typedef SyncResult = SyncProcessResult;

/// Serviço de sincronização offline-first integrado com Supabase e fila persistente SQLite (Drift).
class SupabaseSyncService {
  static const String runtimeUrlStorageKey = 'runtime_supabase_url';
  static const String runtimeAnonKeyStorageKey = 'runtime_supabase_anon_key';

  static bool get isInitialized {
    try {
      Supabase.instance.client;
      return true;
    } catch (e) {
      AppLogger.debug('Supabase ainda não inicializado: $e');
      return false;
    }
  }

  /// Valida URL e Anon Key do projeto Supabase antes de inicializar ou salvar.
  static String? validateSupabaseCredentials(String url, String anonKey) {
    final cleanUrl = url.trim();
    final cleanKey = anonKey.trim();
    if (cleanUrl.isEmpty) {
      return 'Informe a URL do projeto Supabase (ex: https://xyz.supabase.co).';
    }
    final uri = Uri.tryParse(cleanUrl);
    final isLocalHost =
        uri != null &&
        uri.scheme == 'http' &&
        (uri.host == 'localhost' || uri.host == '127.0.0.1');
    final isHttps = uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
    if ((!isHttps && !isLocalHost) || cleanUrl.contains('your-supabase-url')) {
      return 'URL Supabase inválida. Utilize https://seu-projeto.supabase.co.';
    }
    if (cleanKey.isEmpty ||
        cleanKey.length < 20 ||
        cleanKey.contains('your-anon-key')) {
      return 'Chave Anon/Publishable inválida ou muito curta.';
    }
    return null;
  }

  /// Carrega credenciais Supabase configuradas em runtime no armazenamento seguro.
  static Future<({String url, String anonKey})?> loadRuntimeConfig({
    FlutterSecureStorage? storage,
  }) async {
    try {
      final secure = storage ?? const FlutterSecureStorage();
      final url = (await secure.read(key: runtimeUrlStorageKey))?.trim() ?? '';
      final key =
          (await secure.read(key: runtimeAnonKeyStorageKey))?.trim() ?? '';
      if (url.isEmpty || key.isEmpty) return null;
      if (validateSupabaseCredentials(url, key) != null) return null;
      return (url: url, anonKey: key);
    } catch (e, st) {
      AppLogger.warning('Falha ao ler configuração runtime do Supabase', e, st);
      return null;
    }
  }

  static Future<String?> getRuntimeUrl({FlutterSecureStorage? storage}) async {
    final cfg = await loadRuntimeConfig(storage: storage);
    return cfg?.url;
  }

  static Future<bool> hasRuntimeConfig({FlutterSecureStorage? storage}) async {
    return (await loadRuntimeConfig(storage: storage)) != null;
  }

  static Future<void> initialize({FlutterSecureStorage? storage}) async {
    String url = SupabaseConfig.url.trim();
    String anonKey = SupabaseConfig.publishableKey.trim();

    if (!SupabaseConfig.isConfigured) {
      final runtimeCfg = await loadRuntimeConfig(storage: storage);
      if (runtimeCfg != null) {
        url = runtimeCfg.url;
        anonKey = runtimeCfg.anonKey;
      } else {
        AppLogger.info(
          'Supabase não configurado (--dart-define ou armazenamento seguro runtime); '
          'aplicativo operando em modo offline-first sem credenciais hardcoded.',
        );
        return;
      }
    }

    if (!isInitialized) {
      await Supabase.initialize(
        url: url,
        publishableKey: anonKey,
        authOptions: FlutterAuthClientOptions(
          detectSessionInUri: !NativeAuthCallback.enabled,
        ),
      );
    }
  }

  /// Salva credenciais Supabase em runtime no armazenamento seguro e (re)inicializa o cliente.
  static Future<void> configureAndInitialize({
    required String url,
    required String anonKey,
    FlutterSecureStorage? storage,
    bool initializeClient = true,
  }) async {
    final cleanUrl = url.trim();
    final cleanKey = anonKey.trim();
    final validationError = validateSupabaseCredentials(cleanUrl, cleanKey);
    if (validationError != null) {
      throw FormatException(validationError);
    }

    final secure = storage ?? const FlutterSecureStorage();
    if (initializeClient) {
      if (isInitialized) {
        await Supabase.instance.dispose();
      }
      await Supabase.initialize(
        url: cleanUrl,
        publishableKey: cleanKey,
        authOptions: FlutterAuthClientOptions(
          detectSessionInUri: !NativeAuthCallback.enabled,
        ),
      );
    }

    await secure.write(key: runtimeUrlStorageKey, value: cleanUrl);
    await secure.write(key: runtimeAnonKeyStorageKey, value: cleanKey);
  }

  /// Remove a configuração runtime do Supabase do armazenamento seguro.
  static Future<void> clearRuntimeConfig({
    FlutterSecureStorage? storage,
    bool disposeClientIfNoCompileTime = true,
  }) async {
    final secure = storage ?? const FlutterSecureStorage();
    await secure.delete(key: runtimeUrlStorageKey);
    await secure.delete(key: runtimeAnonKeyStorageKey);
    if (isInitialized &&
        (disposeClientIfNoCompileTime || SupabaseConfig.isConfigured)) {
      await Supabase.instance.dispose();
    }
  }

  final AppDatabase db;
  final AppRepository repository;
  final String supabaseUrl;
  final String supabaseAnonKey;
  final SupabaseClient? clientOverride;
  final Future<String> Function()? documentsDirectoryProvider;
  final bool strictStorageAuth;

  final StreamController<SyncStatus> _statusController =
      StreamController<SyncStatus>.broadcast();
  SyncStatus _currentStatus = SyncStatus.savedLocally;

  static const List<String> syncTables = [
    'people',
    'visits',
    'bible_studies',
    'study_participants',
    'study_sessions',
    'appointments',
    'activity_records',
    'voice_notes',
    'phone_contacts',
    'territory_landmarks',
    'family_ties',
    'ministry_experiences',
    'person_photos',
    'person_publications',
    'research_articles',
    'research_tags',
    'territory_sectors',
    'email_accounts',
    'inbox_entries',
    'knowledge_areas',
    'projects',
    'tasks',
    'knowledge_notes',
    'knowledge_questions',
    'knowledge_documents',
    'knowledge_resources',
    'knowledge_links',
    'ticuna_words',
    'ticuna_phrases',
  ];

  SupabaseSyncService({
    required this.db,
    required this.repository,
    this.supabaseUrl = const String.fromEnvironment(
      'SUPABASE_URL',
      defaultValue: '',
    ),
    this.supabaseAnonKey = const String.fromEnvironment(
      'SUPABASE_ANON_KEY',
      defaultValue: '',
    ),
    this.clientOverride,
    this.documentsDirectoryProvider,
    this.strictStorageAuth = false,
    this.allowLegacySyncForTesting = false,
    this.allowEncryptedSyncForTesting = false,
    this.authenticatedOwnerOverrideForTesting,
    E2eeService? e2eeServiceOverride,
  }) : e2eeService =
           e2eeServiceOverride ?? E2eeService(client: clientOverride, db: db);

  /// Serviço de criptografia de ponta a ponta (E2EE)
  final E2eeService e2eeService;

  /// Apenas testes legados com cliente simulado; nunca habilita transferência em release.
  @visibleForTesting
  final bool allowLegacySyncForTesting;

  /// Apenas testes automatizados do motor E2EE completo; nunca habilita produção em release.
  @visibleForTesting
  final bool allowEncryptedSyncForTesting;

  /// Apenas testes automatizados sem sessão JWT real do Supabase Auth.
  @visibleForTesting
  final String? authenticatedOwnerOverrideForTesting;

  bool get _legacyTestMode =>
      kDebugMode && allowLegacySyncForTesting && clientOverride != null;
  bool get _encryptedTestMode =>
      kDebugMode && allowEncryptedSyncForTesting && clientOverride != null;

  static const _encryptedSyncPending =
      'Sincronização com Supabase pausada: criptografia ponta a ponta requer configuração ou restauração da frase nas Configurações. Dados e fila locais preservados.';

  static const _cloudSyncPausedUntilHomologation =
      'Sincronização em nuvem pausada em produção até homologação integral do E2EE em staging e dispositivos reais. Seus dados locais permanecem preservados offline.';

  static const _webSyncPausedMessage =
      'Sincronização persistente na Web está desabilitada por segurança (sem armazenamento de chaves hardware). Seus dados locais permanecem preservados.';

  String? _resolveAuthenticatedUserId(SupabaseClient? client) {
    final fromClient =
        client?.auth.currentUser?.id ?? client?.auth.currentSession?.user.id;
    if (fromClient != null && fromClient.trim().isNotEmpty) {
      return fromClient.trim();
    }
    if (kDebugMode &&
        clientOverride != null &&
        authenticatedOwnerOverrideForTesting != null &&
        authenticatedOwnerOverrideForTesting!.trim().isNotEmpty) {
      return authenticatedOwnerOverrideForTesting!.trim();
    }
    return null;
  }

  /// Gate centralizado fail-closed (FA-SEC-01, FA-SEC-04, FA-SEC-05):
  /// Valida política de privacidade, isolamento de conta (`SyncOwnerGuard`) e chave E2EE.
  Future<({String? ownerId, SyncProcessResult? blockedResult})>
  _evaluateSyncGate(SupabaseClient? client) async {
    if (!SyncPrivacyPolicy.canRunRemoteSync(
      allowInTesting: _encryptedTestMode,
    )) {
      final msg = kIsWeb && !SyncPrivacyPolicy.webPersistentSyncAllowed
          ? _webSyncPausedMessage
          : _cloudSyncPausedUntilHomologation;
      _setStatus(SyncStatus.savedLocally);
      return (
        ownerId: null,
        blockedResult: SyncProcessResult(
          totalProcessed: 0,
          successCount: 0,
          failureCount: 0,
          conflictCount: 0,
          errors: [msg],
          message: msg,
        ),
      );
    }

    final currentUserId = _resolveAuthenticatedUserId(client);
    final ownerDecision = await SyncOwnerGuard.evaluate(
      db: db,
      authenticatedUserId: currentUserId,
    );
    if (!ownerDecision.isAllowed) {
      _setStatus(SyncStatus.savedLocally);
      return (
        ownerId: null,
        blockedResult: SyncProcessResult(
          totalProcessed: 0,
          successCount: 0,
          failureCount: 0,
          conflictCount: 0,
          errors: [ownerDecision.message],
          message: ownerDecision.message,
        ),
      );
    }

    if (!await e2eeService.isKeyInstalled(ownerDecision.activeUserId!)) {
      if (await e2eeService.isWebPinLocked(ownerDecision.activeUserId!)) {
        _setStatus(SyncStatus.savedLocally);
        const pinLockedMsg =
            'Sincronização E2EE bloqueada por PIN neste navegador. Digite seu PIN de desbloqueio rápido nas Configurações ou na barra superior.';
        return (
          ownerId: null,
          blockedResult: const SyncProcessResult(
            totalProcessed: 0,
            successCount: 0,
            failureCount: 0,
            conflictCount: 0,
            errors: [pinLockedMsg],
            message: pinLockedMsg,
          ),
        );
      }
      return (ownerId: null, blockedResult: _blockedUntilEncryption());
    }

    return (ownerId: ownerDecision.activeUserId!, blockedResult: null);
  }

  SyncProcessResult _blockedUntilEncryption() {
    _setStatus(SyncStatus.savedLocally);
    return const SyncProcessResult(
      totalProcessed: 0,
      successCount: 0,
      failureCount: 0,
      conflictCount: 0,
      errors: [_encryptedSyncPending],
      message: _encryptedSyncPending,
    );
  }

  SyncStatus get currentStatus => _currentStatus;
  Stream<SyncStatus> get statusStream => _statusController.stream;

  bool get isConfigured {
    if (clientOverride != null) return true;
    final url = supabaseUrl.trim();
    final key = supabaseAnonKey.trim();
    if (url.isEmpty || key.isEmpty) return isInitialized;
    if (url.contains('your-supabase-url') || key.contains('your-anon-key')) {
      return false;
    }
    return true;
  }

  void _setStatus(SyncStatus status) {
    _currentStatus = status;
    if (!_statusController.isClosed) {
      _statusController.add(status);
    }
  }

  static String snakeToCamel(String s) {
    return s.replaceAllMapped(
      RegExp(r'_([a-z0-9])'),
      (m) => m.group(1)!.toUpperCase(),
    );
  }

  static String camelToSnake(String s) {
    return s.replaceAllMapped(
      RegExp(r'[A-Z]'),
      (m) => '_${m.group(0)!.toLowerCase()}',
    );
  }

  /// Sanitiza o payload antes de enviar para a nuvem.
  /// Para notas de voz, remove caminhos de arquivos locais da memória flash do dispositivo
  /// garantindo estrita privacidade e evitando vazamento de diretórios locais.
  static Map<String, dynamic> sanitizePayload(
    String entityType,
    Map<String, dynamic> payload,
  ) {
    final sanitized = Map<String, dynamic>.from(payload);
    sanitized.remove('_base');
    sanitized.remove('baseData');
    sanitized.remove('_remote');
    sanitized.remove('_conflicts');
    if (entityType == 'voice_notes' || entityType == 'voiceNotes') {
      sanitized.remove('audio_file_path');
      sanitized.remove('audioFilePath');
    }
    if (entityType == 'email_accounts' || entityType == 'emailAccounts') {
      for (final secretKey in [
        'password',
        'pass',
        'oauth_token',
        'oauthToken',
        'access_token',
        'accessToken',
        'refresh_token',
        'refreshToken',
        'id_token',
        'idToken',
      ]) {
        sanitized.remove(secretKey);
      }
    }
    return sanitized;
  }

  static const Set<String> _jsonbColumns = {
    'tags',
    'attachments',
    'metadata',
    'sources',
    'media_urls',
    'participant_ids',
    'properties_json',
  };

  /// Converte payload com chaves camelCase para snake_case para envio PostgREST
  static Map<String, dynamic> toRemotePayload(
    String entityType,
    Map<String, dynamic> localPayload,
  ) {
    final normalizedDates = SyncTimestamp.normalizeMapDates(
      sanitizePayload(entityType, localPayload),
    );
    final Map<String, dynamic> remote = {};
    normalizedDates.forEach((key, value) {
      final snakeKey = key == 'dateTimeField'
          ? 'date_time_field'
          : camelToSnake(key);
      if (_jsonbColumns.contains(snakeKey) && value is String) {
        final trimmed = value.trim();
        if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
          try {
            remote[snakeKey] = jsonDecode(trimmed);
            return;
          } catch (e, st) {
            AppLogger.debug(
              'Campo JSONB ($snakeKey) inválido mantido como string: $e',
              st,
            );
          }
        }
      }
      remote[snakeKey] = value;
    });
    if (entityType == 'ticuna_words' ||
        entityType == 'ticuna_phrases' ||
        entityType == 'ticunaWords' ||
        entityType == 'ticunaPhrases') {
      final audioPath = remote['audio_path']?.toString();
      if (audioPath != null &&
          audioPath.isNotEmpty &&
          !audioPath.startsWith('http')) {
        final id = remote['id']?.toString() ?? '';
        remote['audio_path'] = '${id}_pronunciation.m4a';
      }
      if (remote.containsKey('is_favorite') && remote['is_favorite'] is bool) {
        remote['is_favorite'] = (remote['is_favorite'] as bool) ? 1 : 0;
      }
    }
    return remote;
  }

  /// Normaliza payload remoto convertendo chaves snake_case para camelCase
  static Map<String, dynamic> normalizeRemotePayload(
    Map<String, dynamic> remote,
  ) {
    final Map<String, dynamic> result = {};
    remote.forEach((key, value) {
      var camelKey = snakeToCamel(key);
      if (camelKey == 'dateTime') {
        camelKey = 'dateTimeField';
      }
      if (value is List || value is Map) {
        result[camelKey] = jsonEncode(value);
      } else if (value is int &&
          (camelKey == 'latitude' || camelKey == 'longitude')) {
        result[camelKey] = value.toDouble();
      } else {
        result[camelKey] = value;
      }
    });
    return result;
  }

  /// Mapeia o nome da entidade Drift para a tabela remota correspondente no PostgreSQL.
  /// Cobre todas as 26 tabelas sincronizadas em snake_case, camelCase, PascalCase, singular e plural.
  static String mapEntityToRemoteTable(String entityType) {
    final normalized = entityType.trim().toLowerCase();
    switch (normalized) {
      case 'people':
      case 'person':
      case 'personentry':
      case 'person_entry':
        return 'people';
      case 'visits':
      case 'visit':
      case 'visitentry':
      case 'visit_entry':
        return 'visits';
      case 'biblestudy':
      case 'biblestudies':
      case 'bible_study':
      case 'bible_studies':
        return 'bible_studies';
      case 'studyparticipant':
      case 'studyparticipants':
      case 'study_participant':
      case 'study_participants':
      case 'biblestudyparticipant':
      case 'biblestudyparticipants':
      case 'bible_study_participant':
      case 'bible_study_participants':
        return 'study_participants';
      case 'studysession':
      case 'studysessions':
      case 'study_session':
      case 'study_sessions':
      case 'biblestudysession':
      case 'biblestudysessions':
      case 'bible_study_session':
      case 'bible_study_sessions':
        return 'study_sessions';
      case 'appointments':
      case 'appointment':
      case 'appointmententry':
      case 'appointment_entry':
        return 'appointments';
      case 'activityrecord':
      case 'activityrecords':
      case 'activity_record':
      case 'activity_records':
        return 'activity_records';
      case 'voicenote':
      case 'voicenotes':
      case 'voice_note':
      case 'voice_notes':
        return 'voice_notes';
      case 'phonecontact':
      case 'phonecontacts':
      case 'phone_contact':
      case 'phone_contacts':
        return 'phone_contacts';
      case 'territorylandmark':
      case 'territorylandmarks':
      case 'territory_landmark':
      case 'territory_landmarks':
        return 'territory_landmarks';
      case 'researchtag':
      case 'researchtags':
      case 'research_tag':
      case 'research_tags':
        return 'research_tags';
      case 'researcharticle':
      case 'researcharticles':
      case 'research_article':
      case 'research_articles':
        return 'research_articles';
      case 'territorysector':
      case 'territorysectors':
      case 'territory_sector':
      case 'territory_sectors':
        return 'territory_sectors';
      case 'familytie':
      case 'familyties':
      case 'family_tie':
      case 'family_ties':
        return 'family_ties';
      case 'ministryexperience':
      case 'ministryexperiences':
      case 'ministry_experience':
      case 'ministry_experiences':
        return 'ministry_experiences';
      case 'personpublication':
      case 'personpublications':
      case 'person_publication':
      case 'person_publications':
        return 'person_publications';
      case 'personphoto':
      case 'personphotos':
      case 'person_photo':
      case 'person_photos':
        return 'person_photos';
      case 'inboxentry':
      case 'inboxentries':
      case 'inbox_entry':
      case 'inbox_entries':
        return 'inbox_entries';
      case 'emailaccount':
      case 'emailaccounts':
      case 'emailaccountdbentry':
      case 'email_account':
      case 'email_accounts':
        return 'email_accounts';
      case 'knowledgearea':
      case 'knowledgeareas':
      case 'knowledgeareaentry':
      case 'knowledge_area':
      case 'knowledge_areas':
        return 'knowledge_areas';
      case 'knowledgelink':
      case 'knowledgelinks':
      case 'knowledgelinkentry':
      case 'knowledge_link':
      case 'knowledge_links':
        return 'knowledge_links';
      case 'project':
      case 'projects':
        return 'projects';
      case 'task':
      case 'tasks':
        return 'tasks';
      case 'knowledgenote':
      case 'knowledgenotes':
      case 'knowledge_note':
      case 'knowledge_notes':
        return 'knowledge_notes';
      case 'knowledgequestion':
      case 'knowledgequestions':
      case 'knowledge_question':
      case 'knowledge_questions':
        return 'knowledge_questions';
      case 'knowledgedocument':
      case 'knowledgedocuments':
      case 'knowledge_document':
      case 'knowledge_documents':
        return 'knowledge_documents';
      case 'knowledgeresource':
      case 'knowledgeresources':
      case 'knowledge_resource':
      case 'knowledge_resources':
        return 'knowledge_resources';
      case 'ticunaword':
      case 'ticunawords':
      case 'ticuna_word':
      case 'ticuna_words':
        return 'ticuna_words';
      case 'ticunaphrase':
      case 'ticunaphrases':
      case 'ticuna_phrase':
      case 'ticuna_phrases':
        return 'ticuna_phrases';
      default:
        return normalized;
    }
  }

  static String? _isoString(dynamic val) {
    return SyncTimestamp.toIso8601String(val);
  }

  static bool _coerceBool(dynamic val, {bool defaultValue = false}) {
    if (val == null) return defaultValue;
    if (val is bool) return val;
    if (val is num) return val != 0;
    final text = val.toString().trim().toLowerCase();
    if (text == 'true' || text == '1') return true;
    if (text == 'false' || text == '0') return false;
    return defaultValue;
  }

  Map<String, dynamic> _prepareEntryMap(
    String table,
    Map<String, dynamic> input,
  ) {
    final map = Map<String, dynamic>.from(input);
    final nowStr = DateTime.now().toUtc().toIso8601String();

    map['createdAt'] =
        _isoString(map['createdAt']) ?? _isoString(map['created_at']) ?? nowStr;
    map['updatedAt'] =
        _isoString(map['updatedAt']) ?? _isoString(map['updated_at']) ?? nowStr;
    map['deletedAt'] =
        _isoString(map['deletedAt']) ?? _isoString(map['deleted_at']);
    map['revision'] = map['revision'] is int
        ? map['revision']
        : int.tryParse(map['revision']?.toString() ?? '1') ?? 1;

    switch (table) {
      case 'people':
        map['status'] ??= 'interessado';
        map['tags'] ??= '[]';
        map['firstContactAt'] =
            _isoString(map['firstContactAt']) ??
            _isoString(map['first_contact_at']) ??
            map['createdAt'];
        map['lastContactAt'] =
            _isoString(map['lastContactAt']) ??
            _isoString(map['last_contact_at']);
        map['nextActionAt'] =
            _isoString(map['nextActionAt']) ??
            _isoString(map['next_action_at']);
        break;
      case 'visits':
        map['dateTimeField'] =
            _isoString(map['dateTimeField']) ??
            _isoString(map['dateTime']) ??
            _isoString(map['date_time_field']) ??
            _isoString(map['date_time']) ??
            map['createdAt'];
        map['contactType'] ??= 'revisita';
        map['result'] ??= 'contato';
        map['suggestedReturnDate'] =
            _isoString(map['suggestedReturnDate']) ??
            _isoString(map['suggested_return_date']);
        break;
      case 'bible_studies':
        map['ownerId'] ??= 'local_user';
        map['startedAt'] =
            _isoString(map['startedAt']) ??
            _isoString(map['started_at']) ??
            map['createdAt'];
        map['status'] ??= 'ativo';
        map['publicationId'] ??= 'lff-book';
        map['language'] ??= 'pt';
        map['frequency'] ??= 'semanal';
        map['lastSessionAt'] =
            _isoString(map['lastSessionAt']) ??
            _isoString(map['last_session_at']);
        map['nextPlannedAt'] =
            _isoString(map['nextPlannedAt']) ??
            _isoString(map['next_planned_at']);
        break;
      case 'study_participants':
        map['isPrimary'] =
            map['isPrimary'] == true ||
            map['is_primary'] == true ||
            map['isPrimary'] == 1 ||
            map['is_primary'] == 1;
        break;
      case 'study_sessions':
        map['dateTimeField'] =
            _isoString(map['dateTimeField']) ??
            _isoString(map['dateTime']) ??
            _isoString(map['date_time_field']) ??
            _isoString(map['date_time']) ??
            map['createdAt'];
        map['status'] ??= 'realizada';
        map['participantIds'] ??= '[]';
        break;
      case 'appointments':
        map['durationMinutes'] = map['durationMinutes'] is int
            ? map['durationMinutes']
            : int.tryParse(map['durationMinutes']?.toString() ?? '30') ?? 30;
        map['status'] ??= 'planejado';
        map['isProvisional'] =
            map['isProvisional'] == true ||
            map['is_provisional'] == true ||
            map['isProvisional'] == 1 ||
            map['is_provisional'] == 1;
        map['startTime'] =
            _isoString(map['startTime']) ??
            _isoString(map['start_time']) ??
            map['createdAt'];
        map['endTime'] =
            _isoString(map['endTime']) ??
            _isoString(map['end_time']) ??
            map['createdAt'];
        break;
      case 'activity_records':
        map['date'] =
            _isoString(map['date']) ??
            _isoString(map['created_at']) ??
            map['createdAt'];
        map['durationSeconds'] = map['durationSeconds'] is int
            ? map['durationSeconds']
            : int.tryParse(map['durationSeconds']?.toString() ?? '0') ?? 0;
        map['modality'] ??= 'campo';
        break;
      case 'voice_notes':
        map['audioDurationSeconds'] = map['audioDurationSeconds'] is int
            ? map['audioDurationSeconds']
            : int.tryParse(map['audioDurationSeconds']?.toString() ?? '0') ?? 0;
        map['transcription'] ??= '';
        break;
      case 'phone_contacts':
        map['hasWhatsapp'] =
            map['hasWhatsapp'] == true ||
            map['has_whatsapp'] == true ||
            map['hasWhatsapp'] == 1 ||
            map['has_whatsapp'] == 1;
        map['hasSocial'] =
            map['hasSocial'] == true ||
            map['has_social'] == true ||
            map['hasSocial'] == 1 ||
            map['has_social'] == 1;
        map['tags'] ??= '[]';
        map['origin'] ??= 'Informal';
        map['phone'] ??= '';
        break;
      case 'territory_landmarks':
        map['category'] ??= 'outro';
        break;
      case 'family_ties':
        map['personId'] = map['personId'] ?? map['person_id'] ?? '';
        map['relatedPersonId'] =
            map['relatedPersonId'] ?? map['related_person_id'];
        map['relatedPersonName'] =
            map['relatedPersonName'] ?? map['related_person_name'] ?? '';
        map['relationshipType'] =
            map['relationshipType'] ?? map['relationship_type'] ?? '';
        break;
      case 'ministry_experiences':
        map['title'] = map['title'] ?? '';
        map['content'] = map['content'] ?? '';
        map['dateTimeField'] =
            _isoString(map['dateTimeField']) ??
            _isoString(map['dateTime']) ??
            _isoString(map['date_time_field']) ??
            _isoString(map['date_time']) ??
            map['createdAt'];
        if (map['mediaUrls'] is List) {
          map['mediaUrls'] = jsonEncode(map['mediaUrls']);
        }
        if (map['media_urls'] is List) {
          map['mediaUrls'] = jsonEncode(map['media_urls']);
        }
        map['mediaUrls'] ??= '[]';
        if (map['tags'] is List) {
          map['tags'] = jsonEncode(map['tags']);
        }
        map['tags'] ??= '[]';
        map['locationOrModality'] =
            map['locationOrModality'] ?? map['location_or_modality'];
        break;
      case 'person_photos':
        map['personId'] = map['personId'] ?? map['person_id'] ?? '';
        map['photoType'] = map['photoType'] ?? map['photo_type'] ?? 'person';
        map['filePath'] = map['filePath'] ?? map['file_path'];
        map['imageData'] = map['imageData'] ?? map['image_data'] ?? '';
        break;
      case 'person_publications':
        map['personId'] = map['personId'] ?? map['person_id'] ?? '';
        map['publicationTitle'] =
            map['publicationTitle'] ?? map['publication_title'] ?? '';
        map['itemType'] = map['itemType'] ?? map['item_type'] ?? 'entregue';
        map['status'] = map['status'] ?? 'entregue';
        map['date'] = _isoString(map['date']) ?? map['createdAt'];
        map['notes'] = map['notes'];
        break;
      case 'research_articles':
        map['title'] = map['title'] ?? '';
        map['summary'] = map['summary'] ?? '';
        map['content'] = map['content'] ?? '';
        if (map['tags'] is List) {
          map['tags'] = jsonEncode(map['tags']);
        }
        map['tags'] ??= '[]';
        if (map['attachments'] is List) {
          map['attachments'] = jsonEncode(map['attachments']);
        }
        map['attachments'] ??= '[]';
        break;
      case 'research_tags':
        map['name'] = map['name'] ?? '';
        break;
      case 'territory_sectors':
        map['name'] = map['name'] ?? '';
        map['description'] = map['description'];
        break;
      case 'ticuna_words':
        map['word'] = map['word'] ?? '';
        map['translation'] = map['translation'] ?? '';
        if (map['tags'] is List) {
          map['tags'] = jsonEncode(map['tags']);
        }
        map['tags'] ??= '[]';
        break;
      case 'ticuna_phrases':
        map['phrase'] = map['phrase'] ?? '';
        map['translation'] = map['translation'] ?? '';
        if (map['tags'] is List) {
          map['tags'] = jsonEncode(map['tags']);
        }
        map['tags'] ??= '[]';
        break;
      case 'inbox_entries':
        if (map['attachments'] is List) {
          map['attachments'] = jsonEncode(map['attachments']);
        }
        map['attachments'] ??= '[]';
        if (map['metadata'] is Map) {
          map['metadata'] = jsonEncode(map['metadata']);
        }
        map['metadata'] ??= '{}';
        map['capturedAt'] =
            _isoString(map['capturedAt']) ??
            _isoString(map['captured_at']) ??
            map['createdAt'];
        map['processedAt'] =
            _isoString(map['processedAt']) ?? _isoString(map['processed_at']);
        break;
      case 'email_accounts':
        map['providerType'] =
            map['providerType'] ?? map['provider_type'] ?? 'custom';
        map['incomingHost'] = map['incomingHost'] ?? map['incoming_host'] ?? '';
        map['incomingPort'] =
            (map['incomingPort'] ?? map['incoming_port']) is int
            ? (map['incomingPort'] ?? map['incoming_port'])
            : int.tryParse(
                    (map['incomingPort'] ?? map['incoming_port'] ?? '993')
                        .toString(),
                  ) ??
                  993;
        map['incomingProtocol'] =
            map['incomingProtocol'] ?? map['incoming_protocol'] ?? 'imap';
        map['outgoingHost'] = map['outgoingHost'] ?? map['outgoing_host'] ?? '';
        map['outgoingPort'] =
            (map['outgoingPort'] ?? map['outgoing_port']) is int
            ? (map['outgoingPort'] ?? map['outgoing_port'])
            : int.tryParse(
                    (map['outgoingPort'] ?? map['outgoing_port'] ?? '587')
                        .toString(),
                  ) ??
                  587;
        map['outgoingSecurity'] =
            map['outgoingSecurity'] ?? map['outgoing_security'] ?? 'starttls';
        map['outgoingProtocol'] =
            map['outgoingProtocol'] ?? map['outgoing_protocol'] ?? 'smtp';
        map['username'] ??= map['email'] ?? '';
        map['isActive'] =
            map['isActive'] == true ||
            map['is_active'] == true ||
            map['isActive'] == 1 ||
            map['is_active'] == 1 ||
            (map['isActive'] == null && map['is_active'] == null);
        map['signatureHtml'] =
            map['signatureHtml'] ?? map['signature_html'] ?? '';
        break;
      case 'knowledge_areas':
        map['sortOrder'] = (map['sortOrder'] ?? map['sort_order']) is int
            ? (map['sortOrder'] ?? map['sort_order'])
            : int.tryParse(
                    (map['sortOrder'] ?? map['sort_order'] ?? '0').toString(),
                  ) ??
                  0;
        map['isArchived'] =
            map['isArchived'] == true ||
            map['is_archived'] == true ||
            map['isArchived'] == 1 ||
            map['is_archived'] == 1;
        break;
      case 'knowledge_links':
        map['sourceType'] = map['sourceType'] ?? map['source_type'] ?? 'note';
        map['sourceId'] = map['sourceId'] ?? map['source_id'] ?? '';
        map['targetType'] = map['targetType'] ?? map['target_type'] ?? 'note';
        map['targetId'] = map['targetId'] ?? map['target_id'] ?? '';
        map['targetUri'] = map['targetUri'] ?? map['target_uri'] ?? '';
        map['anchorText'] = map['anchorText'] ?? map['anchor_text'] ?? '';
        break;
      case 'projects':
        if (map['metadata'] is Map) {
          map['metadata'] = jsonEncode(map['metadata']);
        }
        map['metadata'] ??= '{}';
        map['areaId'] = map['areaId'] ?? map['area_id'];
        break;
      case 'tasks':
        if (map['attachments'] is List) {
          map['attachments'] = jsonEncode(map['attachments']);
        }
        map['attachments'] ??= '[]';
        if (map['metadata'] is Map) {
          map['metadata'] = jsonEncode(map['metadata']);
        }
        map['metadata'] ??= '{}';
        map['isRecurring'] = _coerceBool(
          map['isRecurring'] ?? map['is_recurring'],
        );
        map['startDate'] =
            _isoString(map['startDate']) ?? _isoString(map['start_date']);
        map['dueDate'] =
            _isoString(map['dueDate']) ?? _isoString(map['due_date']);
        map['scheduledAt'] =
            _isoString(map['scheduledAt']) ?? _isoString(map['scheduled_at']);
        map['completedAt'] =
            _isoString(map['completedAt']) ?? _isoString(map['completed_at']);
        break;
      case 'knowledge_notes':
        map['isPinned'] = _coerceBool(map['isPinned'] ?? map['is_pinned']);
        if (map['tags'] is List) map['tags'] = jsonEncode(map['tags']);
        map['tags'] ??= '[]';
        if (map['attachments'] is List) {
          map['attachments'] = jsonEncode(map['attachments']);
        }
        map['attachments'] ??= '[]';
        if (map['sources'] is List) map['sources'] = jsonEncode(map['sources']);
        map['sources'] ??= '[]';
        if (map['propertiesJson'] is Map) {
          map['propertiesJson'] = jsonEncode(map['propertiesJson']);
        }
        map['propertiesJson'] =
            map['propertiesJson'] ?? map['properties_json'] ?? '{}';
        map['areaId'] = map['areaId'] ?? map['area_id'];
        map['parentNoteId'] = map['parentNoteId'] ?? map['parent_note_id'];
        map['reviewLevel'] = (map['reviewLevel'] ?? map['review_level']) is int
            ? (map['reviewLevel'] ?? map['review_level'])
            : int.tryParse(
                    (map['reviewLevel'] ?? map['review_level'] ?? '0')
                        .toString(),
                  ) ??
                  0;
        map['nextReviewAt'] =
            _isoString(map['nextReviewAt']) ??
            _isoString(map['next_review_at']);
        map['lastReviewedAt'] =
            _isoString(map['lastReviewedAt']) ??
            _isoString(map['last_reviewed_at']);
        break;
      case 'knowledge_questions':
        map['areaId'] = map['areaId'] ?? map['area_id'];
        map['reviewLevel'] = (map['reviewLevel'] ?? map['review_level']) is int
            ? (map['reviewLevel'] ?? map['review_level'])
            : int.tryParse(
                    (map['reviewLevel'] ?? map['review_level'] ?? '0')
                        .toString(),
                  ) ??
                  0;
        map['nextReviewAt'] =
            _isoString(map['nextReviewAt']) ??
            _isoString(map['next_review_at']);
        map['lastReviewedAt'] =
            _isoString(map['lastReviewedAt']) ??
            _isoString(map['last_reviewed_at']);
        break;
      case 'knowledge_documents':
        if (map['tags'] is List) map['tags'] = jsonEncode(map['tags']);
        map['tags'] ??= '[]';
        map['areaId'] = map['areaId'] ?? map['area_id'];
        map['extractedText'] = map['extractedText'] ?? map['extracted_text'];
        break;
      case 'knowledge_resources':
        if (map['tags'] is List) map['tags'] = jsonEncode(map['tags']);
        map['tags'] ??= '[]';
        map['areaId'] = map['areaId'] ?? map['area_id'];
        break;
    }
    return map;
  }

  Future<void> _insertLocalEntry(String table, Map<String, dynamic> raw) async {
    final map = _prepareEntryMap(table, raw);
    switch (table) {
      case 'people':
        await db.into(db.people).insert(PersonEntry.fromJson(map));
        break;
      case 'visits':
        await db.into(db.visits).insert(VisitEntry.fromJson(map));
        break;
      case 'bible_studies':
        await db.into(db.bibleStudies).insert(BibleStudyEntry.fromJson(map));
        break;
      case 'study_participants':
        await db
            .into(db.studyParticipants)
            .insert(StudyParticipantEntry.fromJson(map));
        break;
      case 'study_sessions':
        await db.into(db.studySessions).insert(StudySessionEntry.fromJson(map));
        break;
      case 'appointments':
        await db.into(db.appointments).insert(AppointmentEntry.fromJson(map));
        break;
      case 'activity_records':
        await db
            .into(db.activityRecords)
            .insert(ActivityRecordEntry.fromJson(map));
        break;
      case 'voice_notes':
        await db.into(db.voiceNotes).insert(VoiceNoteEntry.fromJson(map));
        break;
      case 'phone_contacts':
        await db.into(db.phoneContacts).insert(PhoneContactEntry.fromJson(map));
        break;
      case 'territory_landmarks':
        await db
            .into(db.territoryLandmarks)
            .insert(TerritoryLandmarkEntry.fromJson(map));
        break;
      case 'family_ties':
        await db.into(db.familyTies).insert(FamilyTieEntry.fromJson(map));
        break;
      case 'ministry_experiences':
        await db
            .into(db.ministryExperiences)
            .insert(MinistryExperienceEntry.fromJson(map));
        break;
      case 'person_photos':
        await db.into(db.personPhotos).insert(PersonPhotoEntry.fromJson(map));
        break;
      case 'person_publications':
        await db
            .into(db.personPublications)
            .insert(PersonPublicationEntry.fromJson(map));
        break;
      case 'research_articles':
        await db
            .into(db.researchArticles)
            .insert(ResearchArticleEntry.fromJson(map));
        break;
      case 'research_tags':
        await db.into(db.researchTags).insert(ResearchTagEntry.fromJson(map));
        break;
      case 'territory_sectors':
        await db
            .into(db.territorySectors)
            .insert(TerritorySectorEntry.fromJson(map));
        break;
      case 'inbox_entries':
        await db.into(db.inboxEntries).insert(InboxEntry.fromJson(map));
        break;
      case 'email_accounts':
        await db
            .into(db.emailAccounts)
            .insert(EmailAccountDbEntry.fromJson(map));
        break;
      case 'knowledge_areas':
        await db
            .into(db.knowledgeAreas)
            .insert(KnowledgeAreaEntry.fromJson(map));
        break;
      case 'knowledge_links':
        await db
            .into(db.knowledgeLinks)
            .insert(KnowledgeLinkEntry.fromJson(map));
        break;
      case 'projects':
        await db.into(db.projects).insert(ProjectEntry.fromJson(map));
        break;
      case 'tasks':
        await db.into(db.tasks).insert(TaskEntry.fromJson(map));
        break;
      case 'knowledge_notes':
        await db
            .into(db.knowledgeNotes)
            .insert(KnowledgeNoteEntry.fromJson(map));
        break;
      case 'knowledge_questions':
        await db
            .into(db.knowledgeQuestions)
            .insert(KnowledgeQuestionEntry.fromJson(map));
        break;
      case 'knowledge_documents':
        await db
            .into(db.knowledgeDocuments)
            .insert(KnowledgeDocumentEntry.fromJson(map));
        break;
      case 'knowledge_resources':
        await db
            .into(db.knowledgeResources)
            .insert(KnowledgeResourceEntry.fromJson(map));
        break;
      case 'ticuna_words':
        await db.customInsert(
          'INSERT OR REPLACE INTO ticuna_words (id, word, translation, phonetics, grammatical_class, example_sentence, example_translation, notes, tags, is_favorite, review_level, review_count, last_reviewed_at, audio_path, audio_duration_seconds, language_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          variables: [
            drift.Variable.withString(map['id']?.toString() ?? ''),
            drift.Variable.withString(map['word']?.toString() ?? ''),
            drift.Variable.withString(map['translation']?.toString() ?? ''),
            drift.Variable.withString(map['phonetics']?.toString() ?? ''),
            drift.Variable.withString(
              map['grammatical_class']?.toString() ??
                  map['grammaticalClass']?.toString() ??
                  '',
            ),
            drift.Variable.withString(
              map['example_sentence']?.toString() ??
                  map['exampleSentence']?.toString() ??
                  '',
            ),
            drift.Variable.withString(
              map['example_translation']?.toString() ??
                  map['exampleTranslation']?.toString() ??
                  '',
            ),
            drift.Variable.withString(map['notes']?.toString() ?? ''),
            drift.Variable.withString(
              map['tags'] is List
                  ? jsonEncode(map['tags'])
                  : (map['tags']?.toString() ?? '[]'),
            ),
            drift.Variable.withInt(
              (map['is_favorite'] == 1 ||
                      map['is_favorite'] == true ||
                      map['isFavorite'] == 1 ||
                      map['isFavorite'] == true)
                  ? 1
                  : 0,
            ),
            drift.Variable.withInt(
              (map['review_level'] as num?)?.toInt() ??
                  (map['reviewLevel'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withInt(
              (map['review_count'] as num?)?.toInt() ??
                  (map['reviewCount'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withString(
              map['last_reviewed_at']?.toString() ??
                  map['lastReviewedAt']?.toString() ??
                  '',
            ),
            drift.Variable.withString(
              map['audio_path']?.toString() ??
                  map['audioPath']?.toString() ??
                  '',
            ),
            drift.Variable.withInt(
              (map['audio_duration_seconds'] as num?)?.toInt() ??
                  (map['audioDurationSeconds'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withString(
              map['language_id']?.toString() ??
                  map['languageId']?.toString() ??
                  'tca',
            ),
            drift.Variable.withString(
              _isoString(map['created_at'] ?? map['createdAt']) ??
                  DateTime.now().toIso8601String(),
            ),
            drift.Variable.withString(
              _isoString(map['updated_at'] ?? map['updatedAt']) ??
                  DateTime.now().toIso8601String(),
            ),
          ],
        );
        break;
      case 'ticuna_phrases':
        await db.customInsert(
          'INSERT OR REPLACE INTO ticuna_phrases (id, phrase, translation, category, phonetics, notes, tags, is_favorite, audio_path, audio_duration_seconds, language_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          variables: [
            drift.Variable.withString(map['id']?.toString() ?? ''),
            drift.Variable.withString(map['phrase']?.toString() ?? ''),
            drift.Variable.withString(map['translation']?.toString() ?? ''),
            drift.Variable.withString(map['category']?.toString() ?? ''),
            drift.Variable.withString(map['phonetics']?.toString() ?? ''),
            drift.Variable.withString(map['notes']?.toString() ?? ''),
            drift.Variable.withString(
              map['tags'] is List
                  ? jsonEncode(map['tags'])
                  : (map['tags']?.toString() ?? '[]'),
            ),
            drift.Variable.withInt(
              (map['is_favorite'] == 1 ||
                      map['is_favorite'] == true ||
                      map['isFavorite'] == 1 ||
                      map['isFavorite'] == true)
                  ? 1
                  : 0,
            ),
            drift.Variable.withString(
              map['audio_path']?.toString() ??
                  map['audioPath']?.toString() ??
                  '',
            ),
            drift.Variable.withInt(
              (map['audio_duration_seconds'] as num?)?.toInt() ??
                  (map['audioDurationSeconds'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withString(
              map['language_id']?.toString() ??
                  map['languageId']?.toString() ??
                  'tca',
            ),
            drift.Variable.withString(
              _isoString(map['created_at'] ?? map['createdAt']) ??
                  DateTime.now().toIso8601String(),
            ),
            drift.Variable.withString(
              _isoString(map['updated_at'] ?? map['updatedAt']) ??
                  DateTime.now().toIso8601String(),
            ),
          ],
        );
        break;
    }
  }

  Future<void> _updateLocalEntry(String table, Map<String, dynamic> raw) async {
    final map = _prepareEntryMap(table, raw);
    switch (table) {
      case 'people':
        await db.update(db.people).replace(PersonEntry.fromJson(map));
        break;
      case 'visits':
        await db.update(db.visits).replace(VisitEntry.fromJson(map));
        break;
      case 'bible_studies':
        await db.update(db.bibleStudies).replace(BibleStudyEntry.fromJson(map));
        break;
      case 'study_participants':
        await db
            .update(db.studyParticipants)
            .replace(StudyParticipantEntry.fromJson(map));
        break;
      case 'study_sessions':
        await db
            .update(db.studySessions)
            .replace(StudySessionEntry.fromJson(map));
        break;
      case 'appointments':
        await db
            .update(db.appointments)
            .replace(AppointmentEntry.fromJson(map));
        break;
      case 'activity_records':
        await db
            .update(db.activityRecords)
            .replace(ActivityRecordEntry.fromJson(map));
        break;
      case 'voice_notes':
        await db.update(db.voiceNotes).replace(VoiceNoteEntry.fromJson(map));
        break;
      case 'phone_contacts':
        await db
            .update(db.phoneContacts)
            .replace(PhoneContactEntry.fromJson(map));
        break;
      case 'territory_landmarks':
        await db
            .update(db.territoryLandmarks)
            .replace(TerritoryLandmarkEntry.fromJson(map));
        break;
      case 'family_ties':
        await db.update(db.familyTies).replace(FamilyTieEntry.fromJson(map));
        break;
      case 'ministry_experiences':
        await db
            .update(db.ministryExperiences)
            .replace(MinistryExperienceEntry.fromJson(map));
        break;
      case 'person_photos':
        await db
            .update(db.personPhotos)
            .replace(PersonPhotoEntry.fromJson(map));
        break;
      case 'person_publications':
        await db
            .update(db.personPublications)
            .replace(PersonPublicationEntry.fromJson(map));
        break;
      case 'research_articles':
        await db
            .update(db.researchArticles)
            .replace(ResearchArticleEntry.fromJson(map));
        break;
      case 'research_tags':
        await db
            .update(db.researchTags)
            .replace(ResearchTagEntry.fromJson(map));
        break;
      case 'territory_sectors':
        await db
            .update(db.territorySectors)
            .replace(TerritorySectorEntry.fromJson(map));
        break;
      case 'inbox_entries':
        await db.update(db.inboxEntries).replace(InboxEntry.fromJson(map));
        break;
      case 'email_accounts':
        await db
            .update(db.emailAccounts)
            .replace(EmailAccountDbEntry.fromJson(map));
        break;
      case 'knowledge_areas':
        await db
            .update(db.knowledgeAreas)
            .replace(KnowledgeAreaEntry.fromJson(map));
        break;
      case 'knowledge_links':
        await db
            .update(db.knowledgeLinks)
            .replace(KnowledgeLinkEntry.fromJson(map));
        break;
      case 'projects':
        await db.update(db.projects).replace(ProjectEntry.fromJson(map));
        break;
      case 'tasks':
        await db.update(db.tasks).replace(TaskEntry.fromJson(map));
        break;
      case 'knowledge_notes':
        await db
            .update(db.knowledgeNotes)
            .replace(KnowledgeNoteEntry.fromJson(map));
        break;
      case 'knowledge_questions':
        await db
            .update(db.knowledgeQuestions)
            .replace(KnowledgeQuestionEntry.fromJson(map));
        break;
      case 'knowledge_documents':
        await db
            .update(db.knowledgeDocuments)
            .replace(KnowledgeDocumentEntry.fromJson(map));
        break;
      case 'knowledge_resources':
        await db
            .update(db.knowledgeResources)
            .replace(KnowledgeResourceEntry.fromJson(map));
        break;
      case 'ticuna_words':
        await db.customInsert(
          'INSERT OR REPLACE INTO ticuna_words (id, word, translation, phonetics, grammatical_class, example_sentence, example_translation, notes, tags, is_favorite, review_level, review_count, last_reviewed_at, audio_path, audio_duration_seconds, language_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          variables: [
            drift.Variable.withString(map['id']?.toString() ?? ''),
            drift.Variable.withString(map['word']?.toString() ?? ''),
            drift.Variable.withString(map['translation']?.toString() ?? ''),
            drift.Variable.withString(map['phonetics']?.toString() ?? ''),
            drift.Variable.withString(
              map['grammatical_class']?.toString() ??
                  map['grammaticalClass']?.toString() ??
                  '',
            ),
            drift.Variable.withString(
              map['example_sentence']?.toString() ??
                  map['exampleSentence']?.toString() ??
                  '',
            ),
            drift.Variable.withString(
              map['example_translation']?.toString() ??
                  map['exampleTranslation']?.toString() ??
                  '',
            ),
            drift.Variable.withString(map['notes']?.toString() ?? ''),
            drift.Variable.withString(
              map['tags'] is List
                  ? jsonEncode(map['tags'])
                  : (map['tags']?.toString() ?? '[]'),
            ),
            drift.Variable.withInt(
              (map['is_favorite'] == 1 ||
                      map['is_favorite'] == true ||
                      map['isFavorite'] == 1 ||
                      map['isFavorite'] == true)
                  ? 1
                  : 0,
            ),
            drift.Variable.withInt(
              (map['review_level'] as num?)?.toInt() ??
                  (map['reviewLevel'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withInt(
              (map['review_count'] as num?)?.toInt() ??
                  (map['reviewCount'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withString(
              map['last_reviewed_at']?.toString() ??
                  map['lastReviewedAt']?.toString() ??
                  '',
            ),
            drift.Variable.withString(
              map['audio_path']?.toString() ??
                  map['audioPath']?.toString() ??
                  '',
            ),
            drift.Variable.withInt(
              (map['audio_duration_seconds'] as num?)?.toInt() ??
                  (map['audioDurationSeconds'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withString(
              map['language_id']?.toString() ??
                  map['languageId']?.toString() ??
                  'tca',
            ),
            drift.Variable.withString(
              _isoString(map['created_at'] ?? map['createdAt']) ??
                  DateTime.now().toIso8601String(),
            ),
            drift.Variable.withString(
              _isoString(map['updated_at'] ?? map['updatedAt']) ??
                  DateTime.now().toIso8601String(),
            ),
          ],
        );
        break;
      case 'ticuna_phrases':
        await db.customInsert(
          'INSERT OR REPLACE INTO ticuna_phrases (id, phrase, translation, category, phonetics, notes, tags, is_favorite, audio_path, audio_duration_seconds, language_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          variables: [
            drift.Variable.withString(map['id']?.toString() ?? ''),
            drift.Variable.withString(map['phrase']?.toString() ?? ''),
            drift.Variable.withString(map['translation']?.toString() ?? ''),
            drift.Variable.withString(map['category']?.toString() ?? ''),
            drift.Variable.withString(map['phonetics']?.toString() ?? ''),
            drift.Variable.withString(map['notes']?.toString() ?? ''),
            drift.Variable.withString(
              map['tags'] is List
                  ? jsonEncode(map['tags'])
                  : (map['tags']?.toString() ?? '[]'),
            ),
            drift.Variable.withInt(
              (map['is_favorite'] == 1 ||
                      map['is_favorite'] == true ||
                      map['isFavorite'] == 1 ||
                      map['isFavorite'] == true)
                  ? 1
                  : 0,
            ),
            drift.Variable.withString(
              map['audio_path']?.toString() ??
                  map['audioPath']?.toString() ??
                  '',
            ),
            drift.Variable.withInt(
              (map['audio_duration_seconds'] as num?)?.toInt() ??
                  (map['audioDurationSeconds'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withString(
              map['language_id']?.toString() ??
                  map['languageId']?.toString() ??
                  'tca',
            ),
            drift.Variable.withString(
              _isoString(map['created_at'] ?? map['createdAt']) ??
                  DateTime.now().toIso8601String(),
            ),
            drift.Variable.withString(
              _isoString(map['updated_at'] ?? map['updatedAt']) ??
                  DateTime.now().toIso8601String(),
            ),
          ],
        );
        break;
    }
  }

  Future<void> _softDeleteLocalEntry(
    String table,
    String id,
    dynamic deletedAtVal,
  ) async {
    final deletedAt = SyncTimestamp.parse(deletedAtVal) ?? DateTime.now();
    switch (table) {
      case 'people':
        await (db.update(db.people)..where((t) => t.id.equals(id))).write(
          PeopleCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'visits':
        await (db.update(db.visits)..where((t) => t.id.equals(id))).write(
          VisitsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'bible_studies':
        await (db.update(db.bibleStudies)..where((t) => t.id.equals(id))).write(
          BibleStudiesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'study_participants':
        await (db.update(
          db.studyParticipants,
        )..where((t) => t.id.equals(id))).write(
          StudyParticipantsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'study_sessions':
        await (db.update(db.studySessions)..where((t) => t.id.equals(id)))
            .write(StudySessionsCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'appointments':
        await (db.update(db.appointments)..where((t) => t.id.equals(id))).write(
          AppointmentsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'activity_records':
        await (db.update(db.activityRecords)..where((t) => t.id.equals(id)))
            .write(ActivityRecordsCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'voice_notes':
        await (db.update(db.voiceNotes)..where((t) => t.id.equals(id))).write(
          VoiceNotesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'phone_contacts':
        await (db.update(db.phoneContacts)..where((t) => t.id.equals(id)))
            .write(PhoneContactsCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'territory_landmarks':
        await (db.update(
          db.territoryLandmarks,
        )..where((t) => t.id.equals(id))).write(
          TerritoryLandmarksCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'family_ties':
        await (db.update(db.familyTies)..where((t) => t.id.equals(id))).write(
          FamilyTiesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'ministry_experiences':
        await (db.update(
          db.ministryExperiences,
        )..where((t) => t.id.equals(id))).write(
          MinistryExperiencesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'person_photos':
        await (db.update(db.personPhotos)..where((t) => t.id.equals(id))).write(
          PersonPhotosCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'person_publications':
        await (db.update(
          db.personPublications,
        )..where((t) => t.id.equals(id))).write(
          PersonPublicationsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'research_articles':
        await (db.update(
          db.researchArticles,
        )..where((t) => t.id.equals(id))).write(
          ResearchArticlesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'research_tags':
        await (db.update(db.researchTags)..where((t) => t.id.equals(id))).write(
          ResearchTagsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'territory_sectors':
        await (db.update(
          db.territorySectors,
        )..where((t) => t.id.equals(id))).write(
          TerritorySectorsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'inbox_entries':
        await (db.update(db.inboxEntries)..where((t) => t.id.equals(id))).write(
          InboxEntriesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'email_accounts':
        await (db.update(db.emailAccounts)..where((t) => t.id.equals(id)))
            .write(EmailAccountsCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'knowledge_areas':
        await (db.update(db.knowledgeAreas)..where((t) => t.id.equals(id)))
            .write(KnowledgeAreasCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'knowledge_links':
        await (db.update(db.knowledgeLinks)..where((t) => t.id.equals(id)))
            .write(KnowledgeLinksCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'projects':
        await (db.update(db.projects)..where((t) => t.id.equals(id))).write(
          ProjectsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'tasks':
        await (db.update(db.tasks)..where((t) => t.id.equals(id))).write(
          TasksCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'knowledge_notes':
        await (db.update(db.knowledgeNotes)..where((t) => t.id.equals(id)))
            .write(KnowledgeNotesCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'knowledge_questions':
        await (db.update(
          db.knowledgeQuestions,
        )..where((t) => t.id.equals(id))).write(
          KnowledgeQuestionsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'knowledge_documents':
        await (db.update(
          db.knowledgeDocuments,
        )..where((t) => t.id.equals(id))).write(
          KnowledgeDocumentsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'knowledge_resources':
        await (db.update(
          db.knowledgeResources,
        )..where((t) => t.id.equals(id))).write(
          KnowledgeResourcesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'ticuna_words':
        await db.customStatement('DELETE FROM ticuna_words WHERE id = ?', [id]);
        break;
      case 'ticuna_phrases':
        await db.customStatement('DELETE FROM ticuna_phrases WHERE id = ?', [
          id,
        ]);
        break;
    }
  }

  Future<Map<String, dynamic>?> _getLocalMap(String table, String id) async {
    final raw = await _getRawLocalMap(table, id);
    if (raw == null) return null;
    final normalized = normalizeRemotePayload(raw);
    return SyncTimestamp.normalizeMapDates(sanitizePayload(table, normalized));
  }

  Future<Map<String, dynamic>?> _getRawLocalMap(String table, String id) async {
    switch (table) {
      case 'people':
        final row = await (db.select(
          db.people,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'visits':
        final row = await (db.select(
          db.visits,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'bible_studies':
        final row = await (db.select(
          db.bibleStudies,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'study_participants':
        final row = await (db.select(
          db.studyParticipants,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'study_sessions':
        final row = await (db.select(
          db.studySessions,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'appointments':
        final row = await (db.select(
          db.appointments,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'activity_records':
        final row = await (db.select(
          db.activityRecords,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'voice_notes':
        final row = await (db.select(
          db.voiceNotes,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'phone_contacts':
        final row = await (db.select(
          db.phoneContacts,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'territory_landmarks':
        final row = await (db.select(
          db.territoryLandmarks,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'family_ties':
        final row = await (db.select(
          db.familyTies,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'ministry_experiences':
        final row = await (db.select(
          db.ministryExperiences,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'person_photos':
        final row = await (db.select(
          db.personPhotos,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'person_publications':
        final row = await (db.select(
          db.personPublications,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'research_articles':
        final row = await (db.select(
          db.researchArticles,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'research_tags':
        final row = await (db.select(
          db.researchTags,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'territory_sectors':
        final row = await (db.select(
          db.territorySectors,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'inbox_entries':
        final row = await (db.select(
          db.inboxEntries,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'email_accounts':
        final row = await (db.select(
          db.emailAccounts,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'knowledge_areas':
        final row = await (db.select(
          db.knowledgeAreas,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'knowledge_links':
        final row = await (db.select(
          db.knowledgeLinks,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'projects':
        final row = await (db.select(
          db.projects,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'tasks':
        final row = await (db.select(
          db.tasks,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'knowledge_notes':
        final row = await (db.select(
          db.knowledgeNotes,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'knowledge_questions':
        final row = await (db.select(
          db.knowledgeQuestions,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'knowledge_documents':
        final row = await (db.select(
          db.knowledgeDocuments,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'knowledge_resources':
        final row = await (db.select(
          db.knowledgeResources,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'ticuna_words':
        try {
          final rows = await db
              .customSelect(
                'SELECT * FROM ticuna_words WHERE id = ?',
                variables: [drift.Variable.withString(id)],
              )
              .get();
          if (rows.isEmpty) return null;
          return rows.first.data;
        } catch (e, st) {
          AppLogger.debug(
            'Falha ao ler ticuna_words ($id) em _getRawLocalMap: $e',
            st,
          );
          return null;
        }
      case 'ticuna_phrases':
        try {
          final rows = await db
              .customSelect(
                'SELECT * FROM ticuna_phrases WHERE id = ?',
                variables: [drift.Variable.withString(id)],
              )
              .get();
          if (rows.isEmpty) return null;
          return rows.first.data;
        } catch (e, st) {
          AppLogger.debug(
            'Falha ao ler ticuna_phrases ($id) em _getRawLocalMap: $e',
            st,
          );
          return null;
        }
      default:
        return null;
    }
  }

  /// Resolve a pasta correspondente ao UUID do usuário autenticado para armazenamento seguro.
  /// Retorna `null` quando não há sessão ativa em produção (evita pasta compartilhada 00000000-...).
  String? _resolveStorageFolder(SupabaseClient client) {
    final uid =
        client.auth.currentUser?.id ?? client.auth.currentSession?.user.id;
    if (uid != null && uid.isNotEmpty) {
      return uid;
    }
    if (clientOverride != null && !strictStorageAuth) {
      return 'test_mock_uid';
    }
    return null;
  }

  Future<String> _resolveBaseDocsDir() async {
    if (documentsDirectoryProvider != null) {
      return await documentsDirectoryProvider!();
    }
    return await resolveDefaultDocumentsDir();
  }

  void _assertPlaintextMediaAllowedInLegacyTestOnly() {
    if (!_legacyTestMode && !SyncPrivacyPolicy.unencryptedMediaAllowed) {
      throw StateError(
        'Transferência de mídia em texto claro bloqueada por SyncPrivacyPolicy (FA-SEC-01/03).',
      );
    }
  }

  Future<bool> _uploadVoiceNoteAudio(
    String id,
    SupabaseClient client,
    List<String> errors,
  ) async {
    _assertPlaintextMediaAllowedInLegacyTestOnly();
    try {
      final vn = await (db.select(
        db.voiceNotes,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      if (vn == null) {
        errors.add('Nota de voz local ausente ($id); upload não confirmado.');
        return false;
      }
      if (vn.audioFilePath != null && vn.audioFilePath!.isNotEmpty) {
        final bytes = await readMediaBytes(vn.audioFilePath!);
        if (bytes != null && bytes.isNotEmpty) {
          final userFolder = _resolveStorageFolder(client);
          if (userFolder == null) {
            errors.add(
              'Upload de áudio ($id) bloqueado: usuário não autenticado (sessão ausente).',
            );
            return false;
          }
          final rawFileName = id.endsWith('.m4a') ? id : '$id.m4a';
          final storagePath = '$userFolder/$rawFileName';
          await client.storage
              .from('voice_notes')
              .uploadBinary(
                storagePath,
                bytes,
                fileOptions: const FileOptions(upsert: true),
              );
          return true;
        }
        errors.add('Arquivo de áudio local ausente ou vazio ($id).');
        return false;
      }
      return true;
    } catch (e) {
      errors.add('Erro no upload de áudio de voice_notes ($id): $e');
      return false;
    }
  }

  Future<bool> _uploadTicunaAudio(
    String id,
    String entityType,
    Map<String, dynamic> cleanPayload,
    SupabaseClient client,
    List<String> errors,
  ) async {
    _assertPlaintextMediaAllowedInLegacyTestOnly();
    try {
      final audioPath =
          cleanPayload['audio_path']?.toString() ??
          cleanPayload['audioPath']?.toString();
      if (audioPath != null &&
          audioPath.isNotEmpty &&
          !audioPath.startsWith('http')) {
        final bytes = await readMediaBytes(audioPath);
        if (bytes != null && bytes.isNotEmpty) {
          final userFolder = _resolveStorageFolder(client);
          if (userFolder == null) {
            errors.add(
              'Upload de áudio Ticuna ($id) bloqueado: usuário não autenticado.',
            );
            return false;
          }
          final rawFileName = '${id}_pronunciation.m4a';
          final storagePath = '$userFolder/$rawFileName';
          try {
            await client.storage
                .from('ticuna_audio')
                .uploadBinary(
                  storagePath,
                  bytes,
                  fileOptions: const FileOptions(upsert: true),
                );
          } catch (e1, st1) {
            AppLogger.error(
              'Erro no upload de áudio Ticuna ($id) para ticuna_audio ($storagePath)',
              e1,
              st1,
            );
            errors.add(
              'Erro no upload de áudio Ticuna ($id) no bucket ticuna_audio: $e1',
            );
            return false;
          }
        } else {
          errors.add('Arquivo de áudio Ticuna local ausente ou vazio ($id).');
          return false;
        }
      }
      return true;
    } catch (e) {
      errors.add('Erro no upload de áudio Ticuna ($id): $e');
      return false;
    }
  }

  Future<bool> _downloadTicunaAudio(
    String id,
    String table,
    SupabaseClient client,
  ) async {
    try {
      final userFolder = _resolveStorageFolder(client);
      if (userFolder == null) {
        AppLogger.warning(
          'Download de áudio Ticuna ($id) adiado: usuário não autenticado.',
        );
        return false;
      }
      final rawFileName = '${id}_pronunciation.m4a';
      final storagePath = '$userFolder/$rawFileName';
      Uint8List? bytes;
      try {
        bytes = await client.storage.from('ticuna_audio').download(storagePath);
      } catch (e1) {
        AppLogger.debug('Fallback raiz ticuna_audio ($id): $e1');
        try {
          bytes = await client.storage
              .from('ticuna_audio')
              .download(rawFileName);
        } catch (e2, st2) {
          AppLogger.debug('Falha no download de ticuna_audio ($id): $e2', st2);
        }
      }

      if (bytes != null && bytes.isNotEmpty) {
        final baseDir = await _resolveBaseDocsDir();
        final localFilePath = await saveMediaBytes(
          baseDir: baseDir,
          subDir: 'ticuna_audio',
          fileName: rawFileName,
          bytes: bytes,
          mimeType: 'audio/m4a',
        );
        if (localFilePath == null || localFilePath.isEmpty) {
          throw Exception('Falha ao salvar áudio Ticuna no dispositivo: $id');
        }

        if (table == 'ticuna_words') {
          await db.customUpdate(
            'UPDATE ticuna_words SET audio_path = ? WHERE id = ?',
            variables: [
              drift.Variable.withString(localFilePath),
              drift.Variable.withString(id),
            ],
          );
        } else if (table == 'ticuna_phrases') {
          await db.customUpdate(
            'UPDATE ticuna_phrases SET audio_path = ? WHERE id = ?',
            variables: [
              drift.Variable.withString(localFilePath),
              drift.Variable.withString(id),
            ],
          );
        }
        await (db.delete(db.appKvStore)..where(
              (t) => t.key.equals('pending_ticuna_audio_download_${table}_$id'),
            ))
            .go();
        return true;
      }
      throw Exception('Arquivo de áudio Ticuna não disponível no storage: $id');
    } catch (e, st) {
      AppLogger.warning('Falha no download de áudio Ticuna ($id)', e, st);
      try {
        await db
            .into(db.appKvStore)
            .insertOnConflictUpdate(
              AppKvStoreCompanion.insert(
                key: 'pending_ticuna_audio_download_${table}_$id',
                value: DateTime.now().toUtc().toIso8601String(),
                updatedAt: drift.Value(DateTime.now()),
              ),
            );
      } catch (kvErr, kvSt) {
        AppLogger.warning(
          'Falha ao registrar pending_ticuna_audio_download ($id)',
          kvErr,
          kvSt,
        );
      }
      return false;
    }
  }

  Future<bool> _downloadVoiceNoteAudio(String id, SupabaseClient client) async {
    try {
      final userFolder = _resolveStorageFolder(client);
      if (userFolder == null) {
        AppLogger.warning(
          'Download de áudio voice_note ($id) adiado: usuário não autenticado.',
        );
        return false;
      }
      final rawFileName = id.endsWith('.m4a') ? id : '$id.m4a';
      final storagePath = '$userFolder/$rawFileName';
      Uint8List? bytes;
      try {
        bytes = await client.storage.from('voice_notes').download(storagePath);
      } catch (e1) {
        AppLogger.debug('Fallback raiz voice_notes ($storagePath): $e1');
        try {
          bytes = await client.storage
              .from('voice_notes')
              .download(rawFileName);
        } catch (dlErr, dlSt) {
          AppLogger.debug(
            'Fallback raiz voice_notes falhou ($rawFileName): $dlErr',
            dlSt,
          );
        }
      }

      if (bytes != null && bytes.isNotEmpty) {
        final baseDir = await _resolveBaseDocsDir();
        final localFilePath = await saveMediaBytes(
          baseDir: baseDir,
          subDir: 'voice_notes',
          fileName: rawFileName,
          bytes: bytes,
          mimeType: 'audio/m4a',
        );
        if (localFilePath == null || localFilePath.isEmpty) {
          throw Exception('Falha ao salvar áudio de nota de voz: $id');
        }

        await (db.update(db.voiceNotes)..where((t) => t.id.equals(id))).write(
          VoiceNotesCompanion(audioFilePath: drift.Value(localFilePath)),
        );

        await (db.delete(
          db.appKvStore,
        )..where((t) => t.key.equals('pending_audio_download_$id'))).go();
        return true;
      }
      throw Exception(
        'Arquivo de áudio não disponível para download no storage: $id',
      );
    } catch (e, st) {
      AppLogger.warning('Falha no download de áudio voice_notes ($id)', e, st);
      try {
        await db
            .into(db.appKvStore)
            .insertOnConflictUpdate(
              AppKvStoreCompanion.insert(
                key: 'pending_audio_download_$id',
                value: DateTime.now().toUtc().toIso8601String(),
                updatedAt: drift.Value(DateTime.now()),
              ),
            );
      } catch (kvErr, kvSt) {
        AppLogger.warning(
          'Falha ao registrar pending_audio_download ($id)',
          kvErr,
          kvSt,
        );
      }
      return false;
    }
  }

  /// Exclui o arquivo de áudio de uma nota de voz no Supabase Storage
  Future<bool> deleteVoiceNoteAudio(String id) async {
    if (!isConfigured) return false;
    SupabaseClient? client;
    try {
      client = clientOverride ?? Supabase.instance.client;
    } catch (e, st) {
      AppLogger.debug(
        'Supabase client indisponível em deleteVoiceNoteAudio ($id): $e',
        st,
      );
      return false;
    }
    if (!_legacyTestMode) {
      final gate = await _evaluateSyncGate(client);
      if (gate.blockedResult != null) return false;
      final transfer = await _getEncryptedMediaTransfer(client, gate.ownerId!);
      if (transfer == null) return false;
      try {
        await transfer.deleteEncrypted(bucket: 'voice_notes', mediaId: id);
        return true;
      } catch (e, st) {
        AppLogger.debug(
          'Falha ao excluir áudio E2EE voice_notes ($id): $e',
          st,
        );
        return false;
      }
    }
    return _deleteVoiceNoteAudio(id, client);
  }

  Future<bool> _deleteVoiceNoteAudio(String id, SupabaseClient client) async {
    try {
      final userFolder = _resolveStorageFolder(client);
      if (userFolder == null) return false;
      final rawFileName = id.endsWith('.m4a') ? id : '$id.m4a';
      await client.storage.from('voice_notes').remove([
        '$userFolder/$rawFileName',
        rawFileName,
      ]);
      return true;
    } catch (e, st) {
      AppLogger.debug('Falha ao excluir áudio voice_notes ($id): $e', st);
      return false;
    }
  }

  /// Exclui o arquivo de pronúncia Ticuna no Supabase Storage
  Future<bool> deleteTicunaAudio(String id) async {
    if (!isConfigured) return false;
    SupabaseClient? client;
    try {
      client = clientOverride ?? Supabase.instance.client;
    } catch (e, st) {
      AppLogger.debug(
        'Supabase client indisponível em deleteTicunaAudio ($id): $e',
        st,
      );
      return false;
    }
    if (!_legacyTestMode) {
      final gate = await _evaluateSyncGate(client);
      if (gate.blockedResult != null) return false;
      final transfer = await _getEncryptedMediaTransfer(client, gate.ownerId!);
      if (transfer == null) return false;
      try {
        await transfer.deleteEncrypted(
          bucket: 'ticuna_audio',
          mediaId: 'ticuna_words_$id',
        );
        await transfer.deleteEncrypted(
          bucket: 'ticuna_audio',
          mediaId: 'ticuna_phrases_$id',
        );
        return true;
      } catch (e, st) {
        AppLogger.debug('Falha ao remover áudio E2EE Ticuna ($id): $e', st);
        return false;
      }
    }
    return _deleteTicunaAudio(id, client);
  }

  Future<bool> _deleteTicunaAudio(String id, SupabaseClient client) async {
    try {
      final userFolder = _resolveStorageFolder(client);
      if (userFolder == null) return false;
      final rawFileName = '${id}_pronunciation.m4a';
      try {
        await client.storage.from('ticuna_audio').remove([
          '$userFolder/$rawFileName',
          rawFileName,
        ]);
      } on TypeError catch (e, st) {
        AppLogger.debug(
          'Resposta não-lista ao remover ticuna_audio ($rawFileName): $e',
          st,
        );
      }
      return true;
    } catch (e, st) {
      AppLogger.debug('Falha ao remover áudio Ticuna ($id): $e', st);
      return false;
    }
  }

  /// Realiza o upload do arquivo binário de um documento para o bucket privado knowledge_vault
  Future<bool> _uploadKnowledgeDocument(
    String id,
    SupabaseClient client,
    List<String> errors,
  ) async {
    _assertPlaintextMediaAllowedInLegacyTestOnly();
    try {
      final doc = await (db.select(
        db.knowledgeDocuments,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      if (doc == null) {
        errors.add('Documento local ausente ($id); upload não confirmado.');
        return false;
      }

      Uint8List? bytes;

      // 1. Tenta carregar via camada multiplataforma (arquivo físico no IO ou URI na Web)
      if (doc.filePath.isNotEmpty) {
        try {
          bytes = await readMediaBytes(doc.filePath);
        } catch (e, st) {
          AppLogger.debug(
            'Falha ao ler documento via filePath (${doc.filePath}): $e',
            st,
          );
        }
      }

      if ((bytes == null || bytes.isEmpty) &&
          !kIsWeb &&
          doc.fileName.isNotEmpty) {
        final baseDir = await _resolveBaseDocsDir();
        if (baseDir.isNotEmpty) {
          for (final candidate in [
            '$baseDir/documents/${doc.fileName}',
            '$baseDir/${doc.fileName}',
          ]) {
            try {
              bytes = await readMediaBytes(candidate);
              if (bytes != null && bytes.isNotEmpty) break;
            } catch (e, st) {
              AppLogger.debug(
                'Falha ao ler candidato knowledge_doc ($candidate): $e',
                st,
              );
            }
          }
        }
      }

      // 2. Busca no AppKvStore (cache de bytes Web/portátil)
      if (bytes == null || bytes.isEmpty) {
        final kv = await (db.select(
          db.appKvStore,
        )..where((t) => t.key.equals('doc_bytes_$id'))).getSingleOrNull();
        if (kv != null && kv.value.isNotEmpty) {
          try {
            bytes = base64Decode(kv.value);
          } catch (e, st) {
            AppLogger.warning('Cache Base64 doc_bytes_$id corrompido', e, st);
          }
        }
      }

      if (bytes != null && bytes.isNotEmpty) {
        final userFolder = _resolveStorageFolder(client);
        if (userFolder == null) {
          errors.add(
            'Upload de documento ($id) bloqueado: usuário não autenticado.',
          );
          return false;
        }
        final extension = doc.fileType.isNotEmpty
            ? doc.fileType.replaceAll('.', '')
            : 'pdf';
        final storageFileName = '$id.$extension';
        final storagePath = '$userFolder/$storageFileName';

        await client.storage
            .from('knowledge_vault')
            .uploadBinary(
              storagePath,
              bytes,
              fileOptions: const FileOptions(upsert: true),
            );
        return true;
      }
      errors.add(
        'Arquivo do documento ausente ou vazio ($id); metadados não comprovam upload.',
      );
      return false;
    } catch (e) {
      errors.add('Erro no upload de documento para knowledge_vault ($id): $e');
      return false;
    }
  }

  /// Realiza o download do arquivo binário do knowledge_vault e salva no armazenamento local
  Future<bool> _downloadKnowledgeDocument(
    String id,
    SupabaseClient client,
  ) async {
    try {
      final doc = await (db.select(
        db.knowledgeDocuments,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      if (doc == null) return false;

      final userFolder = _resolveStorageFolder(client);
      if (userFolder == null) {
        AppLogger.warning(
          'Download de documento ($id) adiado: usuário não autenticado.',
        );
        return false;
      }
      final extension = doc.fileType.isNotEmpty
          ? doc.fileType.replaceAll('.', '')
          : 'pdf';
      final storageFileName = '$id.$extension';
      final storagePath = '$userFolder/$storageFileName';

      Uint8List? bytes;
      try {
        bytes = await client.storage
            .from('knowledge_vault')
            .download(storagePath);
      } catch (e, st) {
        AppLogger.debug(
          'Download em $storagePath falhou; tentando caminho legado $storageFileName: $e',
          st,
        );
        try {
          bytes = await client.storage
              .from('knowledge_vault')
              .download(storageFileName);
        } catch (dlErr, dlSt) {
          AppLogger.debug(
            'Fallback raiz knowledge_vault falhou ($storageFileName): $dlErr',
            dlSt,
          );
        }
      }

      if (bytes != null && bytes.isNotEmpty) {
        final baseDir = await _resolveBaseDocsDir();
        final safeName = doc.fileName.isNotEmpty
            ? doc.fileName
            : storageFileName;
        if (!kIsWeb && baseDir.isNotEmpty) {
          final localFilePath = await saveMediaBytes(
            baseDir: baseDir,
            subDir: 'documents',
            fileName: safeName,
            bytes: bytes,
          );
          if (localFilePath != null) {
            await (db.update(
              db.knowledgeDocuments,
            )..where((t) => t.id.equals(id))).write(
              KnowledgeDocumentsCompanion(filePath: drift.Value(localFilePath)),
            );
          }
        } else {
          await db
              .into(db.appKvStore)
              .insertOnConflictUpdate(
                AppKvStoreCompanion.insert(
                  key: 'doc_bytes_$id',
                  value: base64Encode(bytes),
                  updatedAt: drift.Value(DateTime.now()),
                ),
              );
        }

        await (db.delete(
          db.appKvStore,
        )..where((t) => t.key.equals('pending_doc_download_$id'))).go();
        return true;
      }
      throw Exception(
        'Arquivo do documento não disponível para download no storage: $id',
      );
    } catch (e, st) {
      AppLogger.warning(
        'Falha no download de documento knowledge_vault ($id)',
        e,
        st,
      );
      try {
        await db
            .into(db.appKvStore)
            .insertOnConflictUpdate(
              AppKvStoreCompanion.insert(
                key: 'pending_doc_download_$id',
                value: DateTime.now().toUtc().toIso8601String(),
                updatedAt: drift.Value(DateTime.now()),
              ),
            );
      } catch (kvErr, kvSt) {
        AppLogger.warning(
          'Falha ao registrar pending_doc_download ($id)',
          kvErr,
          kvSt,
        );
      }
      return false;
    }
  }

  Future<bool> _uploadPersonPhoto(
    String id,
    Map<String, dynamic> remotePayload,
    SupabaseClient client,
    List<String> errors,
  ) async {
    _assertPlaintextMediaAllowedInLegacyTestOnly();
    try {
      final photo = await (db.select(
        db.personPhotos,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      if (photo == null) {
        errors.add('Foto local ausente ($id); upload não confirmado.');
        return false;
      }
      final localPath = photo.filePath;
      final inlineData = photo.imageData;

      Uint8List? bytes;
      if (localPath != null &&
          localPath.isNotEmpty &&
          !localPath.startsWith('http')) {
        try {
          bytes = await readMediaBytes(localPath);
        } catch (e, st) {
          AppLogger.warning('Falha ao ler arquivo local da foto $id', e, st);
        }
      }

      if ((bytes == null || bytes.isEmpty) &&
          inlineData.startsWith('data:image/')) {
        final commaIdx = inlineData.indexOf(',');
        if (commaIdx != -1) {
          try {
            bytes = Uint8List.fromList(
              base64Decode(inlineData.substring(commaIdx + 1)),
            );
          } catch (e, st) {
            AppLogger.warning('Falha ao decodificar base64 da foto $id', e, st);
          }
        }
      }

      // Remove caminhos locais do dispositivo antes de enviar ao PostgREST
      final rawFp = remotePayload['file_path']?.toString() ?? '';
      if (rawFp.startsWith('/') || RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(rawFp)) {
        remotePayload['file_path'] = null;
      }

      if (bytes == null || bytes.isEmpty) {
        // Um caminho de Storage já sincronizado não é um arquivo local pendente.
        if ((localPath == null ||
                localPath.isEmpty ||
                localPath.startsWith('http')) &&
            inlineData.isEmpty) {
          return true;
        }
        errors.add('Arquivo da foto ausente ou vazio ($id).');
        return false;
      }

      final userFolder = _resolveStorageFolder(client);
      if (userFolder == null) {
        errors.add('Usuário não autenticado para upload da foto $id.');
        return false;
      }
      final storagePath = '$userFolder/$id.jpg';
      await client.storage
          .from('person_photos')
          .uploadBinary(
            storagePath,
            bytes,
            fileOptions: const FileOptions(
              contentType: 'image/jpeg',
              upsert: true,
            ),
          );
      remotePayload['file_path'] = storagePath;
      remotePayload['image_data'] = '';
      return true;
    } catch (e, st) {
      AppLogger.warning('Falha no upload de person_photos ($id)', e, st);
      errors.add('Falha no upload da foto $id: $e');
      return false;
    }
  }

  Future<bool> _downloadPersonPhoto(String id, SupabaseClient client) async {
    try {
      final photo = await (db.select(
        db.personPhotos,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      final fp = photo?.filePath;
      if (fp == null || fp.isEmpty || fp.startsWith('http')) {
        return false;
      }
      if (fp.startsWith('/') || RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(fp)) {
        return true;
      }

      final userFolder = _resolveStorageFolder(client);
      final candidates = <String>{
        fp,
        if (userFolder != null) '$userFolder/$id.jpg',
        '$id.jpg',
      }.toList();

      Uint8List? bytes;
      for (final path in candidates) {
        try {
          final dl = await client.storage.from('person_photos').download(path);
          if (dl.isNotEmpty) {
            bytes = dl;
            break;
          }
        } catch (dlErr, dlSt) {
          AppLogger.debug(
            'Tentativa de download person_photos ($path) falhou: $dlErr',
            dlSt,
          );
        }
      }

      if (bytes != null && bytes.isNotEmpty) {
        if (!kIsWeb) {
          final baseDir = await _resolveBaseDocsDir();
          if (baseDir.isNotEmpty) {
            final localPath = await saveMediaBytes(
              baseDir: baseDir,
              subDir: 'person_photos',
              fileName: '$id.jpg',
              bytes: bytes,
            );
            if (localPath != null) {
              await (db.update(
                db.personPhotos,
              )..where((t) => t.id.equals(id))).write(
                PersonPhotosCompanion(
                  filePath: drift.Value(localPath),
                  imageData: const drift.Value(''),
                ),
              );
            }
          }
        } else {
          await (db.update(
            db.personPhotos,
          )..where((t) => t.id.equals(id))).write(
            PersonPhotosCompanion(
              imageData: drift.Value(
                'data:image/jpeg;base64,${base64Encode(bytes)}',
              ),
            ),
          );
        }

        await (db.delete(
          db.appKvStore,
        )..where((t) => t.key.equals('pending_photo_download_$id'))).go();
        return true;
      }
      throw Exception('Foto não disponível no storage person_photos: $id');
    } catch (e, st) {
      AppLogger.warning('Falha no download de foto person_photos ($id)', e, st);
      try {
        await db
            .into(db.appKvStore)
            .insertOnConflictUpdate(
              AppKvStoreCompanion.insert(
                key: 'pending_photo_download_$id',
                value: DateTime.now().toUtc().toIso8601String(),
                updatedAt: drift.Value(DateTime.now()),
              ),
            );
      } catch (e2, st2) {
        AppLogger.warning(
          'Falha ao registrar pendência de download de foto $id',
          e2,
          st2,
        );
      }
      return false;
    }
  }

  /// Retenta o download de áudios que falharam durante a recepção de metadados
  Future<int> retryPendingMediaDownloads() async {
    if (!isConfigured) return 0;
    SupabaseClient? client;
    try {
      client = clientOverride ?? Supabase.instance.client;
    } catch (e, st) {
      AppLogger.debug(
        'Cliente Supabase indisponível para retry de mídias: $e',
        st,
      );
      return 0;
    }

    EncryptedMediaTransfer? e2eeTransfer;
    if (!_legacyTestMode) {
      final gate = await _evaluateSyncGate(client);
      if (gate.blockedResult != null) return 0;
      e2eeTransfer = await _getEncryptedMediaTransfer(client, gate.ownerId!);
      if (e2eeTransfer == null) return 0;
    }

    final pendingVoiceNotes = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.like('pending_audio_download_%'))).get();

    int recovered = 0;
    for (final row in pendingVoiceNotes) {
      final id = row.key.replaceFirst('pending_audio_download_', '');
      final ok = e2eeTransfer != null
          ? await _downloadEncryptedMediaForTable(
              tableName: 'voice_notes',
              entityId: id,
              transfer: e2eeTransfer,
            )
          : await _downloadVoiceNoteAudio(id, client);
      if (ok) recovered++;
    }

    final pendingTicuna = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.like('pending_ticuna_audio_download_%'))).get();

    for (final row in pendingTicuna) {
      final suffix = row.key.replaceFirst('pending_ticuna_audio_download_', '');
      final parts = suffix.split('_');
      // Esperado: ticuna_words_ID ou ticuna_phrases_ID
      if (parts.length >= 3) {
        final table = '${parts[0]}_${parts[1]}';
        final id = parts.sublist(2).join('_');
        final ok = e2eeTransfer != null
            ? await _downloadEncryptedMediaForTable(
                tableName: table,
                entityId: id,
                transfer: e2eeTransfer,
              )
            : await _downloadTicunaAudio(id, table, client);
        if (ok) recovered++;
      }
    }

    final pendingDocs = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.like('pending_doc_download_%'))).get();

    for (final row in pendingDocs) {
      final id = row.key.replaceFirst('pending_doc_download_', '');
      final ok = e2eeTransfer != null
          ? await _downloadEncryptedMediaForTable(
              tableName: 'knowledge_documents',
              entityId: id,
              transfer: e2eeTransfer,
            )
          : await _downloadKnowledgeDocument(id, client);
      if (ok) recovered++;
    }

    final pendingPhotos = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.like('pending_photo_download_%'))).get();

    for (final row in pendingPhotos) {
      final id = row.key.replaceFirst('pending_photo_download_', '');
      final ok = e2eeTransfer != null
          ? await _downloadEncryptedMediaForTable(
              tableName: 'person_photos',
              entityId: id,
              transfer: e2eeTransfer,
            )
          : await _downloadPersonPhoto(id, client);
      if (ok) recovered++;
    }

    final pendingInboxMeta = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.like('pending_inbox_meta_download_%'))).get();

    for (final row in pendingInboxMeta) {
      final id = row.key.replaceFirst('pending_inbox_meta_download_', '');
      if (e2eeTransfer != null) {
        final ok = await _downloadEncryptedMediaForTable(
          tableName: 'inbox_entries',
          entityId: id,
          transfer: e2eeTransfer,
        );
        if (ok) recovered++;
      }
    }

    return recovered;
  }

  bool _sameQueuedSnapshot(Map<String, dynamic> a, Map<String, dynamic> b) {
    const audit = {'ownerId', 'owner_id', 'revision', 'createdAt', 'updatedAt'};
    for (final key in {...a.keys, ...b.keys}) {
      if (audit.contains(key)) continue;
      final x = a[key], y = b[key];
      if (SyncTimestamp.dateFieldKeys.contains(key) && x != null && y != null) {
        final dx = SyncTimestamp.parse(x), dy = SyncTimestamp.parse(y);
        if (dx != null &&
            dy != null &&
            dx.millisecondsSinceEpoch ~/ 1000 ==
                dy.millisecondsSinceEpoch ~/ 1000) {
          continue;
        }
      }
      if (!_valuesEqualNormalized(x, y)) return false;
    }
    return true;
  }

  /// Compacta apenas cadeias verificáveis, ainda não enviadas. Também consolida
  /// com segurança cadeias estritamente `pending` (sem tentativas/erros anteriores)
  /// cujo estado final coincida com o snapshot atual do SQLite quando produtores
  /// antigos omitiram `_base`.
  Future<void> _coalescePendingChanges({
    bool forceResetPendingAttempts = false,
  }) async {
    await db.transaction(() async {
      if (forceResetPendingAttempts) {
        await (db.update(db.syncQueue)..where(
              (tbl) =>
                  tbl.status.equals('pending') |
                  tbl.status.equals('in_progress'),
            ))
            .write(
              const SyncQueueCompanion(
                status: drift.Value('pending'),
                attempts: drift.Value(0),
                lastError: drift.Value(null),
                lastAttemptAt: drift.Value(null),
              ),
            );
      }
      final all = await repository.getUnresolvedSyncOperations();
      final groups = <String, List<SyncQueueEntry>>{};
      for (final op in all) {
        final key = jsonEncode([
          mapEntityToRemoteTable(op.entityType),
          op.entityId,
        ]);
        (groups[key] ??= []).add(op);
      }
      for (final operations in groups.values) {
        if (operations.length < 2 ||
            operations.any(
              (op) => op.status != 'pending' || op.attempts != 0,
            )) {
          continue;
        }
        final tableName = mapEntityToRemoteTable(operations.first.entityType);
        final allInsertOrUpdate = operations.every(
          (op) =>
              const {'INSERT', 'UPDATE'}.contains(op.operation.toUpperCase()),
        );
        try {
          final payloads = <String, Map<String, dynamic>>{};
          int? revision(SyncQueueEntry op) {
            final payload = payloads[op.id]!;
            return (payload['revision'] as num?)?.toInt();
          }

          for (final op in operations) {
            final decoded = jsonDecode(op.payload);
            if (decoded is! Map<String, dynamic>) {
              throw const FormatException('payload');
            }
            payloads[op.id] = decoded;
          }

          var consolidatedStrict = false;
          if (allInsertOrUpdate &&
              operations.every((op) => revision(op) != null)) {
            operations.sort((a, b) => revision(a)!.compareTo(revision(b)!));
            if (operations
                .skip(1)
                .every((op) => op.operation.toUpperCase() == 'UPDATE')) {
              var valid = true;
              for (var i = 1; i < operations.length; i++) {
                final previous = operations[i - 1];
                final current = operations[i];
                final base = payloads[current.id]!['_base'];
                if (base is! Map ||
                    revision(current) != revision(previous)! + 1) {
                  valid = false;
                  break;
                }
                final previousSnapshot = normalizeRemotePayload(
                  sanitizePayload(previous.entityType, payloads[previous.id]!),
                );
                final currentBase = normalizeRemotePayload(
                  Map<String, dynamic>.from(base),
                );
                if ((currentBase['revision'] as num?)?.toInt() !=
                        revision(previous) ||
                    !_sameQueuedSnapshot(previousSnapshot, currentBase)) {
                  valid = false;
                  break;
                }
              }
              final first = operations.first;
              final last = operations.last;
              final local = await _getLocalMap(tableName, last.entityId);
              final latest = normalizeRemotePayload(
                sanitizePayload(last.entityType, payloads[last.id]!),
              );
              final firstPayload = payloads[first.id]!;
              final canKeepBaseOrInsert =
                  first.operation.toUpperCase() != 'UPDATE' ||
                  firstPayload['_base'] is Map ||
                  firstPayload['baseData'] is Map;
              if (valid &&
                  canKeepBaseOrInsert &&
                  local != null &&
                  (local['revision'] as num?)?.toInt() == revision(last) &&
                  _sameQueuedSnapshot(latest, local)) {
                final combined = Map<String, dynamic>.from(payloads[last.id]!);
                combined.remove('_base');
                combined.remove('baseData');
                if (firstPayload['_base'] is Map) {
                  combined['_base'] = firstPayload['_base'];
                }
                if (firstPayload['baseData'] is Map) {
                  combined['baseData'] = firstPayload['baseData'];
                }
                await (db.update(
                  db.syncQueue,
                )..where((t) => t.id.equals(first.id))).write(
                  SyncQueueCompanion(
                    payload: drift.Value(jsonEncode(combined)),
                  ),
                );
                for (final superseded in operations.skip(1)) {
                  await (db.delete(
                    db.syncQueue,
                  )..where((t) => t.id.equals(superseded.id))).go();
                }
                consolidatedStrict = true;
              }
            }
          }

          if (!consolidatedStrict) {
            // Caminho seguro para cadeias puramente pending (ex.: UPDATEs legados de e-mail sem _base)
            operations.sort((a, b) {
              final cmp = a.createdAt.compareTo(b.createdAt);
              if (cmp != 0) return cmp;
              return (revision(a) ?? 0).compareTo(revision(b) ?? 0);
            });
            final prefixValid = operations
                .take(operations.length - 1)
                .every(
                  (op) => const {
                    'INSERT',
                    'UPDATE',
                  }.contains(op.operation.toUpperCase()),
                );
            final last = operations.last;
            final lastOpName = last.operation.toUpperCase();
            final tailValid = const {
              'INSERT',
              'UPDATE',
              'DELETE',
            }.contains(lastOpName);
            if (!prefixValid || !tailValid) continue;

            final local = await _getLocalMap(tableName, last.entityId);
            if (local == null) continue;

            final latestNormalized = normalizeRemotePayload(
              sanitizePayload(last.entityType, payloads[last.id]!),
            );
            final isSoftDeletedLocally = local['deletedAt'] != null;
            final matchesLatest = lastOpName == 'DELETE'
                ? isSoftDeletedLocally
                : (_sameQueuedSnapshot(latestNormalized, local) ||
                      (revision(last) != null &&
                          (local['revision'] as num?)?.toInt() ==
                              revision(last)));
            if (!matchesLatest) continue;

            final first = operations.first;
            final firstOpName = first.operation.toUpperCase();
            final combinedOp = lastOpName == 'DELETE'
                ? 'DELETE'
                : (firstOpName == 'INSERT' ? 'INSERT' : 'UPDATE');
            final combined = SyncTimestamp.normalizeMapDates(
              Map<String, dynamic>.from(local),
            );
            combined.remove('_base');
            combined.remove('baseData');
            if (combinedOp != 'INSERT') {
              for (final op in operations) {
                final p = payloads[op.id]!;
                if (p['_base'] is Map) {
                  combined['_base'] = p['_base'];
                  break;
                }
                if (p['baseData'] is Map) {
                  combined['baseData'] = p['baseData'];
                  break;
                }
              }
            }
            await (db.update(
              db.syncQueue,
            )..where((t) => t.id.equals(first.id))).write(
              SyncQueueCompanion(
                operation: drift.Value(combinedOp),
                payload: drift.Value(jsonEncode(combined)),
              ),
            );
            for (final superseded in operations.skip(1)) {
              await (db.delete(
                db.syncQueue,
              )..where((t) => t.id.equals(superseded.id))).go();
            }
          }
        } on FormatException {
          // Dados antigos ou incompletos não são consolidados automaticamente.
        } on TypeError {
          // Revisões ou bases incompatíveis exigem resolução explícita.
        }
      }
    });
  }

  Future<bool> _applyRemoteRecord({
    required String table,
    required Map<String, dynamic> remoteRecord,
    required SupabaseClient? client,
    required List<String> errors,
  }) async {
    final normalized = normalizeRemotePayload(remoteRecord);
    final id = normalized['id'] as String?;
    if (id == null || id.isEmpty) return false;

    try {
      var shouldDownloadMedia = false;
      final applied = await db.transaction(() async {
        final localMap = await _getLocalMap(table, id);
        final unresolved =
            (await (db.select(db.syncQueue)..where(
                      (t) =>
                          t.entityId.equals(id) &
                          (t.status.equals('pending') |
                              t.status.equals('in_progress') |
                              t.status.equals('conflict') |
                              t.status.equals('failed')),
                    ))
                    .get())
                .where((op) => mapEntityToRemoteTable(op.entityType) == table)
                .toList()
              ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

        // Tenta auto-reconciliar conflito isolado antes de abortar a aplicação remota.
        if (unresolved.length == 1 && unresolved.first.status == 'conflict') {
          final existingConflict = unresolved.first;
          final conflictOpName = existingConflict.operation.toUpperCase();
          final isRemoteTombstone =
              remoteRecord['_tombstone'] == true ||
              normalized['deletedAt'] != null ||
              normalized['deleted_at'] != null;
          if (isRemoteTombstone &&
              (conflictOpName == 'DELETE' || conflictOpName == 'HARD_DELETE')) {
            await _softDeleteLocalEntry(
              table,
              id,
              normalized['deletedAt'] ?? normalized['deleted_at'],
            );
            await (db.update(
              db.syncQueue,
            )..where((t) => t.id.equals(existingConflict.id))).write(
              const SyncQueueCompanion(
                status: drift.Value('synced'),
                lastError: drift.Value(null),
              ),
            );
            return true;
          }
          if (!isRemoteTombstone &&
              localMap != null &&
              conflictOpName != 'DELETE' &&
              conflictOpName != 'HARD_DELETE') {
            Map<String, dynamic>? conflictBase;
            try {
              final decodedConflict = jsonDecode(existingConflict.payload);
              if (decodedConflict is Map<String, dynamic> &&
                  decodedConflict['_base'] is Map) {
                conflictBase = normalizeRemotePayload(
                  Map<String, dynamic>.from(decodedConflict['_base'] as Map),
                );
              }
            } catch (_) {}
            final healed = SyncEngine.tryAutoMergeCollision(
              table: table,
              entityId: id,
              localData: localMap,
              remoteData: normalized,
              baseData: conflictBase,
            );
            if (!healed.hasConflict) {
              if (healed.mergedMatchesRemote) {
                await (db.update(
                  db.syncQueue,
                )..where((t) => t.id.equals(existingConflict.id))).write(
                  const SyncQueueCompanion(
                    status: drift.Value('synced'),
                    lastError: drift.Value(null),
                  ),
                );
                return true;
              } else {
                final remoteRev =
                    (normalized['revision'] as num?)?.toInt() ?? 1;
                final localRev = (localMap['revision'] as num?)?.toInt() ?? 1;
                final merged = Map<String, dynamic>.from(healed.mergedData);
                merged['revision'] = max(remoteRev, localRev) + 1;
                merged['updatedAt'] = DateTime.now().toUtc().toIso8601String();
                await _updateLocalEntry(table, merged);
                final queued = Map<String, dynamic>.from(merged)
                  ..['_base'] = normalized;
                await (db.update(
                  db.syncQueue,
                )..where((t) => t.id.equals(existingConflict.id))).write(
                  SyncQueueCompanion(
                    operation: const drift.Value('UPDATE'),
                    status: const drift.Value('pending'),
                    attempts: const drift.Value(0),
                    lastError: const drift.Value(null),
                    lastAttemptAt: const drift.Value(null),
                    payload: drift.Value(jsonEncode(queued)),
                  ),
                );
                return true;
              }
            }
          }
        }

        // Não sobrescreva edições enquanto há divergências não resolvidas.
        if (unresolved.any(
          (op) => op.status == 'conflict' || op.status == 'failed',
        )) {
          errors.add('Há operações não resolvidas em $table ($id).');
          _setStatus(SyncStatus.conflict);
          return false;
        }
        if (unresolved.length > 1) {
          final message =
              'Múltiplas alterações pendentes em $table ($id) exigem resolução.';
          errors.add(message);
          // Preserve todas as operações: resolvê-las individualmente como
          // conflitos poderia substituir alterações locais mais recentes.
          return false;
        }
        final pendingOp = unresolved.isEmpty ? null : unresolved.first;

        // Uma exclusão definitiva local não pode ser desfeita pelo pull.
        if (localMap == null &&
            pendingOp?.operation.toUpperCase() == 'HARD_DELETE') {
          return true;
        }
        if (localMap == null) {
          if (pendingOp != null) {
            errors.add(
              'Registro local ausente com alteração pendente em $table ($id).',
            );
            return false;
          }
          await _insertLocalEntry(table, normalized);
          shouldDownloadMedia = true;
          return true;
        }

        if (pendingOp != null) {
          final isRemoteTombstone =
              remoteRecord['_tombstone'] == true ||
              normalized['deletedAt'] != null ||
              normalized['deleted_at'] != null;
          final pendingOpName = pendingOp.operation.toUpperCase();
          if (isRemoteTombstone) {
            if (pendingOpName == 'DELETE' || pendingOpName == 'HARD_DELETE') {
              await _softDeleteLocalEntry(
                table,
                id,
                normalized['deletedAt'] ?? normalized['deleted_at'],
              );
              return true;
            }
            final message =
                'Conflito delete-vs-update em $table ($id): registro excluído remotamente enquanto possui alteração local pendente.';
            errors.add(message);
            await repository.markSyncOperationConflict(
              pendingOp.id,
              message,
              remoteData: normalized,
            );
            _setStatus(SyncStatus.conflict);
            return false;
          }
          final rawPayload =
              jsonDecode(pendingOp.payload) as Map<String, dynamic>;
          Map<String, dynamic>? baseData;
          var localData = localMap;

          if (rawPayload.containsKey('_base') && rawPayload['_base'] is Map) {
            baseData = normalizeRemotePayload(
              Map<String, dynamic>.from(rawPayload['_base'] as Map),
            );
          } else if (rawPayload.containsKey('baseData') &&
              rawPayload['baseData'] is Map) {
            baseData = normalizeRemotePayload(
              Map<String, dynamic>.from(rawPayload['baseData'] as Map),
            );
          } else if (pendingOpName == 'UPDATE') {
            final normalizedPayload = normalizeRemotePayload(rawPayload);
            localData = {...localMap, ...normalizedPayload};
            baseData = Map<String, dynamic>.from(localMap);
          }

          if (pendingOpName == 'INSERT') {
            final autoMerge = SyncEngine.tryAutoMergeCollision(
              table: table,
              entityId: id,
              localData: localData,
              remoteData: normalized,
              baseData: baseData,
            );
            if (!autoMerge.hasConflict) {
              if (autoMerge.mergedMatchesRemote) {
                await (db.update(
                  db.syncQueue,
                )..where((t) => t.id.equals(pendingOp.id))).write(
                  const SyncQueueCompanion(
                    status: drift.Value('synced'),
                    lastError: drift.Value(null),
                  ),
                );
                return true;
              }
              final remoteRev = (normalized['revision'] as num?)?.toInt() ?? 1;
              final localRev = (localMap['revision'] as num?)?.toInt() ?? 1;
              final merged = Map<String, dynamic>.from(autoMerge.mergedData);
              merged['revision'] = max(remoteRev, localRev) + 1;
              merged['updatedAt'] = DateTime.now().toUtc().toIso8601String();
              await _updateLocalEntry(table, merged);
              final queued = Map<String, dynamic>.from(merged)
                ..['_base'] = normalized;
              await (db.update(
                db.syncQueue,
              )..where((t) => t.id.equals(pendingOp.id))).write(
                SyncQueueCompanion(
                  operation: const drift.Value('UPDATE'),
                  status: const drift.Value('pending'),
                  attempts: const drift.Value(0),
                  lastError: const drift.Value(null),
                  lastAttemptAt: const drift.Value(null),
                  payload: drift.Value(jsonEncode(queued)),
                ),
              );
              return true;
            }
            final message =
                'Inserção local coincide com registro remoto diferente em $table ($id).';
            errors.add(message);
            await repository.markSyncOperationConflict(
              pendingOp.id,
              message,
              remoteData: normalized,
              conflicts: autoMerge.conflicts
                  .map(
                    (c) => {
                      'field': c.fieldName,
                      'local': c.localValue,
                      'remote': c.remoteValue,
                    },
                  )
                  .toList(),
            );
            _setStatus(SyncStatus.conflict);
            return false;
          }

          final autoMerge = SyncEngine.tryAutoMergeCollision(
            table: table,
            entityId: id,
            localData: localData,
            remoteData: normalized,
            baseData: baseData ?? const <String, dynamic>{},
          );

          if (autoMerge.hasConflict) {
            final conflictFields = autoMerge.conflicts
                .map((c) => c.fieldName)
                .join(', ');
            final errMsg =
                'Conflito detectado em $table ($id) nos campos: $conflictFields';
            errors.add(errMsg);
            await repository.markSyncOperationConflict(
              pendingOp.id,
              errMsg,
              remoteData: normalized,
              conflicts: autoMerge.conflicts
                  .map(
                    (c) => {
                      'field': c.fieldName,
                      'local': c.localValue,
                      'remote': c.remoteValue,
                    },
                  )
                  .toList(),
            );
            _setStatus(SyncStatus.conflict);
            return false;
          } else if (autoMerge.mergedMatchesRemote) {
            await _updateLocalEntry(table, normalized);
            await (db.update(
              db.syncQueue,
            )..where((t) => t.id.equals(pendingOp.id))).write(
              const SyncQueueCompanion(
                status: drift.Value('synced'),
                lastError: drift.Value(null),
              ),
            );
            return true;
          } else {
            final merged = Map<String, dynamic>.from(autoMerge.mergedData);
            if (baseData != null) {
              final remoteRev = (normalized['revision'] as num?)?.toInt() ?? 1;
              final localRev = (localMap['revision'] as num?)?.toInt() ?? 1;
              merged['revision'] = max(remoteRev, localRev) + 1;
              merged['updatedAt'] = DateTime.now().toUtc().toIso8601String();
            }
            await _updateLocalEntry(table, merged);
            final queued = Map<String, dynamic>.from(merged);
            if (baseData != null) {
              queued['_base'] = normalized;
            }
            await (db.update(
              db.syncQueue,
            )..where((t) => t.id.equals(pendingOp.id))).write(
              SyncQueueCompanion(payload: drift.Value(jsonEncode(queued))),
            );
            return true;
          }
        } else {
          final isRemoteDeleted =
              normalized['deletedAt'] != null ||
              normalized['deleted_at'] != null;
          if (isRemoteDeleted) {
            await _softDeleteLocalEntry(
              table,
              id,
              normalized['deletedAt'] ?? normalized['deleted_at'],
            );
            return true;
          } else {
            final localUpdatedAtStr = localMap['updatedAt']?.toString();
            final remoteUpdatedAtStr =
                normalized['updatedAt']?.toString() ??
                normalized['updated_at']?.toString();
            final localRev = localMap['revision'] as int? ?? 1;
            final remoteRev = normalized['revision'] as int? ?? 1;

            DateTime? localUpdated = SyncTimestamp.parse(localUpdatedAtStr);
            DateTime? remoteUpdated = SyncTimestamp.parse(remoteUpdatedAtStr);

            final isRemoteNewer = remoteUpdated != null && localUpdated != null
                ? (remoteUpdated.isAfter(localUpdated) ||
                      remoteUpdated.isAtSameMomentAs(localUpdated))
                : remoteRev >= localRev;

            if (isRemoteNewer) {
              await _updateLocalEntry(table, normalized);
              shouldDownloadMedia = true;
            }
            return true;
          }
        }
      });
      if (applied && shouldDownloadMedia && client != null) {
        if (table == 'voice_notes') {
          await _downloadVoiceNoteAudio(id, client);
        } else if (table == 'ticuna_words' || table == 'ticuna_phrases') {
          await _downloadTicunaAudio(id, table, client);
        } else if (table == 'knowledge_documents') {
          await _downloadKnowledgeDocument(id, client);
        } else if (table == 'person_photos') {
          await _downloadPersonPhoto(id, client);
        }
      }
      return applied;
    } catch (e) {
      errors.add('Erro ao aplicar registro remoto em $table ($id): $e');
      return false;
    }
  }

  /// Realiza o ciclo completo de sincronização bidirecional:
  /// 1. Busca e mescla alterações remotas (pull)
  /// 2. Executa backfill E2EE inicial de registros locais pré-existentes (uma vez por conta)
  /// 3. Envia mutações locais pendentes somente se o pull for bem-sucedido
  final RealtimeSyncNotifier _realtimeNotifier = RealtimeSyncNotifier();
  RealtimeSyncNotifier get realtimeNotifier => _realtimeNotifier;

  Future<SyncProcessResult>? _activeSync;
  Future<void> _operationsTail = Future<void>.value();

  // Pull e push não podem alterar a mesma fila simultaneamente, inclusive
  // quando acionados diretamente pela interface além do ciclo automático.
  Future<T> _serializeSyncOperation<T>(Future<T> Function() operation) {
    final result = _operationsTail.then((_) => operation());
    _operationsTail = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return result;
  }

  /// Inicia inscrição Realtime opaca (Broadcast + `encrypted_records`) quando o gate E2EE permite.
  Future<void> ensureRealtimeStarted({
    required void Function() onRemoteActivity,
  }) async {
    if (!isConfigured || _legacyTestMode) return;
    SupabaseClient? client;
    try {
      client = clientOverride ?? Supabase.instance.client;
    } catch (e, st) {
      AppLogger.debug(
        'Cliente Supabase indisponível ao iniciar Realtime E2EE: $e',
        st,
      );
      return;
    }
    final gate = await _evaluateSyncGate(client);
    if (gate.blockedResult != null || gate.ownerId == null) return;
    await _realtimeNotifier.start(
      client: client,
      ownerId: gate.ownerId!,
      onRemoteActivity: onRemoteActivity,
    );
  }

  Future<void> stopRealtime() => _realtimeNotifier.stop();

  /// Varre tabelas locais e enfileira registros que ainda não possuem checkpoint E2EE.
  Future<int> enqueueMissingLocalRecordsForSync({bool force = false}) {
    return _serializeSyncOperation(() async {
      if (!isConfigured || _legacyTestMode) return 0;
      SupabaseClient? client;
      try {
        client = clientOverride ?? Supabase.instance.client;
      } catch (e, st) {
        AppLogger.debug(
          'Cliente Supabase indisponível durante backfill E2EE: $e',
          st,
        );
        return 0;
      }
      final gate = await _evaluateSyncGate(client);
      if (gate.blockedResult != null || gate.ownerId == null) return 0;
      final ownerId = gate.ownerId!;
      final key = await e2eeService.getKey(ownerId);
      if (key == null) return 0;
      return E2eeLocalBackfill.enqueueMissingRecords(
        db: db,
        repository: repository,
        ownerId: ownerId,
        key: key,
        syncTables: syncTables,
        mapEntityToRemoteTable: mapEntityToRemoteTable,
        loadLocalRow: _getLocalMap,
        force: force,
      );
    });
  }

  /// Destrava explicitamente operações `pending` (ex.: pares legados sem `_base`
  /// ou em backoff), consolida e dispara sincronização completa.
  Future<({int consolidatedCount, SyncProcessResult syncResult})>
  unblockAndResyncPendingQueue({bool includeLocalBackfill = false}) async {
    await _serializeSyncOperation(() async {
      await _reconcileResolvableConflictsInternal();
      await _coalescePendingChanges(forceResetPendingAttempts: true);
    });
    if (includeLocalBackfill && !_legacyTestMode) {
      await enqueueMissingLocalRecordsForSync(force: true);
    }
    final remaining = await repository.getPendingSyncOperations();
    final res = await sync();
    return (consolidatedCount: remaining.length, syncResult: res);
  }

  Future<SyncProcessResult> sync() {
    return _activeSync ??= _runSync().whenComplete(() => _activeSync = null);
  }

  Future<SyncProcessResult> _runSync() async {
    try {
      await _serializeSyncOperation(_reconcileResolvableConflictsInternal);
    } catch (e, st) {
      AppLogger.warning(
        'Falha não-bloqueante ao reconciliar conflitos automáticos antes do sync',
        e,
        st,
      );
    }
    // C2: Pull-before-push: busca alterações remotas antes de enviar mutações locais
    final pullResult = await fetchRemoteChanges();
    // Somente falhas de transporte/pull impedem o push; conflitos isolados de uma
    // entidade não devem travar o envio das demais entidades saudáveis na fila.
    final hasNonConflictPullFailure =
        pullResult.failureCount > 0 ||
        (pullResult.errors.isNotEmpty && pullResult.conflictCount == 0);
    if (!isConfigured || hasNonConflictPullFailure) {
      return pullResult;
    }
    if (!_legacyTestMode) {
      try {
        await enqueueMissingLocalRecordsForSync(force: false);
      } catch (e, st) {
        AppLogger.warning(
          'Falha não-bloqueante ao verificar registros locais pré-existentes E2EE',
          e,
          st,
        );
      }
    }
    final pushResult = await processQueue();
    if (!_legacyTestMode && pushResult.successCount > 0) {
      unawaited(_realtimeNotifier.notifyRemoteDevices());
    }
    final totalConflicts = pullResult.conflictCount + pushResult.conflictCount;
    final allErrors = [...pullResult.errors, ...pushResult.errors];
    final issueParts = <String>[
      if (pushResult.failureCount > 0)
        '${pushResult.failureCount} bloqueado(s)/falha(s)',
      if (totalConflicts > 0) '$totalConflicts conflito(s)',
    ];
    final message = issueParts.isNotEmpty
        ? 'Sincronização bidirecional: ${pullResult.successCount} recebidos, ${pushResult.successCount} enviados (${issueParts.join(', ')}).'
        : 'Sincronização bidirecional: ${pullResult.successCount} recebidos, ${pushResult.successCount} enviados.';
    return SyncProcessResult(
      totalProcessed: pullResult.totalProcessed + pushResult.totalProcessed,
      successCount: pullResult.successCount + pushResult.successCount,
      failureCount: pullResult.failureCount + pushResult.failureCount,
      conflictCount: totalConflicts,
      errors: allErrors,
      message: message,
    );
  }

  /// Busca e avalia alterações remotas mais recentes de forma incremental e paginada
  Future<SyncProcessResult> fetchRemoteChanges() =>
      _serializeSyncOperation(_fetchRemoteChanges);

  Future<SyncProcessResult> _fetchRemoteChanges() async {
    if (!isConfigured) {
      _setStatus(SyncStatus.waitingConnection);
      return const SyncProcessResult(
        totalProcessed: 0,
        successCount: 0,
        failureCount: 0,
        conflictCount: 0,
        errors: ['Supabase não configurado. Busca remota suspensa.'],
        message: 'Supabase não configurado. Busca remota suspensa.',
      );
    }

    SupabaseClient? client;
    try {
      client = clientOverride ?? Supabase.instance.client;
    } catch (e, st) {
      AppLogger.warning(
        'Cliente Supabase indisponível durante fetchRemoteChanges',
        e,
        st,
      );
      return const SyncProcessResult(
        totalProcessed: 0,
        successCount: 0,
        failureCount: 0,
        conflictCount: 0,
        message: 'Cliente Supabase indisponível.',
        errors: ['Cliente Supabase indisponível.'],
      );
    }

    if (!_legacyTestMode) {
      final gate = await _evaluateSyncGate(client);
      if (gate.blockedResult != null) return gate.blockedResult!;
      return _fetchRemoteChangesE2ee(client, gate.ownerId!);
    }

    await _coalescePendingChanges();
    int totalProcessed = 0;
    int successCount = 0;
    int failureCount = 0;
    int conflictCount = 0;
    final List<String> errors = [];

    for (final table in syncTables) {
      try {
        final kvRow =
            await (db.select(db.appKvStore)
                  ..where((t) => t.key.equals('last_synced_at_$table')))
                .getSingleOrNull();
        final lastSyncedAt = SyncTimestamp.parse(kvRow?.value);

        const pageSize = 100;
        DateTime? newestUpdatedAt;
        String? pageTimestamp;
        String? pageId;
        var tableHadFailure = false;

        while (true) {
          var query = client.from(table).select();
          if (lastSyncedAt != null) {
            // Releia o último timestamp: registros distintos podem compartilhá-lo.
            query = query.gte(
              'updated_at',
              lastSyncedAt.toUtc().toIso8601String(),
            );
          }
          if (pageTimestamp != null && pageId != null) {
            query = query.or(
              'updated_at.gt.$pageTimestamp,and(updated_at.eq.$pageTimestamp,id.gt.$pageId)',
            );
          }

          final res = await query
              .order('updated_at', ascending: true)
              .order('id', ascending: true)
              .limit(pageSize);
          final List rows = res as List;
          if (rows.isEmpty) break;

          for (final rawItem in rows) {
            totalProcessed++;
            final map = rawItem as Map<String, dynamic>;
            final updatedAtRaw = map['updated_at'] ?? map['updatedAt'];
            final dt = SyncTimestamp.parse(updatedAtRaw);
            if (dt == null ||
                map['id'] == null ||
                map['id'].toString().isEmpty) {
              tableHadFailure = true;
              failureCount++;
              errors.add(
                'Registro remoto em $table sem ID ou updated_at válido.',
              );
              continue;
            }

            final applied = await _applyRemoteRecord(
              table: table,
              remoteRecord: map,
              client: client,
              errors: errors,
            );

            if (applied) {
              successCount++;
              if (table == 'appointments' && map['id'] != null) {
                try {
                  await AppointmentDomainConflictDetector.detectAndRecordOverlaps(
                    db,
                    appointmentId: map['id'].toString(),
                  );
                } catch (e) {
                  AppLogger.warning(
                    'Falha ao verificar conflito de domínio de agenda para ${map['id']}: $e',
                  );
                }
              } else if (table == 'bible_studies' && map['id'] != null) {
                try {
                  await BibleStudyDomainConflictDetector.detectAndRecordConflicts(
                    db,
                    studyId: map['id'].toString(),
                  );
                } catch (e) {
                  AppLogger.warning(
                    'Falha ao verificar conflito de domínio de estudo bíblico para ${map['id']}: $e',
                  );
                }
              } else if (table == 'tasks' && map['id'] != null) {
                try {
                  await TaskDomainConflictDetector.detectAndRecordConflicts(
                    db,
                    taskId: map['id'].toString(),
                  );
                } catch (e) {
                  AppLogger.warning(
                    'Falha ao verificar conflito de domínio de tarefa para ${map['id']}: $e',
                  );
                }
              }
              if (newestUpdatedAt == null || dt.isAfter(newestUpdatedAt)) {
                newestUpdatedAt = dt;
              }
            } else {
              tableHadFailure = true;
              if (_currentStatus == SyncStatus.conflict) {
                conflictCount++;
              } else {
                failureCount++;
              }
            }
          }

          if (rows.length < pageSize) break;
          final last = rows.last as Map<String, dynamic>;
          final lastTimestamp = SyncTimestamp.parse(
            last['updated_at'] ?? last['updatedAt'],
          );
          final lastId = last['id']?.toString();
          if (lastTimestamp == null || lastId == null || lastId.isEmpty) {
            throw StateError('Página de $table sem timestamp ou ID válido.');
          }
          final nextTimestamp = lastTimestamp.toUtc().toIso8601String();
          if (pageTimestamp == nextTimestamp && pageId == lastId) {
            throw StateError('A paginação de $table não avançou.');
          }
          pageTimestamp = nextTimestamp;
          pageId = lastId;
        }

        if (!tableHadFailure && newestUpdatedAt != null) {
          await db
              .into(db.appKvStore)
              .insertOnConflictUpdate(
                AppKvStoreCompanion.insert(
                  key: 'last_synced_at_$table',
                  value: newestUpdatedAt.toUtc().toIso8601String(),
                  updatedAt: drift.Value(DateTime.now()),
                ),
              );
        }
      } catch (e) {
        final err = 'Erro ao buscar alterações na tabela $table: $e';
        errors.add(err);
        failureCount++;
        _setStatus(SyncStatus.error);
      }
    }

    if (conflictCount > 0) {
      _setStatus(SyncStatus.conflict);
    } else if (failureCount > 0 || errors.isNotEmpty) {
      _setStatus(SyncStatus.error);
    } else {
      _setStatus(SyncStatus.synced);
    }

    return SyncProcessResult(
      totalProcessed: totalProcessed,
      successCount: successCount,
      failureCount: failureCount,
      conflictCount: conflictCount,
      errors: errors,
      message:
          '$totalProcessed registros remotos avaliados. $successCount mesclados com sucesso, $conflictCount conflitos, $failureCount falhas.',
    );
  }

  /// Resolve um conflito da sync_queue aceitando a versão remota armazenada (ou baixando do servidor).
  Future<bool> resolveConflictAcceptRemote(String syncQueueId) async {
    if (!isConfigured && !_legacyTestMode) return false;
    SupabaseClient? client;
    String? activeOwnerId;
    if (!_legacyTestMode) {
      try {
        client = clientOverride ?? Supabase.instance.client;
      } catch (_) {
        return false;
      }
      final gate = await _evaluateSyncGate(client);
      if (gate.blockedResult != null) return false;
      activeOwnerId = gate.ownerId;
    }
    final op = await (db.select(
      db.syncQueue,
    )..where((t) => t.id.equals(syncQueueId))).getSingleOrNull();
    if (op == null) return false;

    final tableName = mapEntityToRemoteTable(op.entityType);
    final otherOperations =
        await (db.select(db.syncQueue)..where(
              (t) =>
                  t.entityId.equals(op.entityId) &
                  t.id.isNotValue(op.id) &
                  t.status.isIn([
                    'pending',
                    'in_progress',
                    'failed',
                    'conflict',
                  ]),
            ))
            .get();
    if (otherOperations.any(
      (item) => mapEntityToRemoteTable(item.entityType) == tableName,
    )) {
      return false;
    }
    Map<String, dynamic>? remoteMap;
    try {
      final decoded = jsonDecode(op.payload);
      if (decoded is Map<String, dynamic> && decoded['_remote'] is Map) {
        remoteMap = normalizeRemotePayload(
          Map<String, dynamic>.from(decoded['_remote'] as Map),
        );
      }
    } catch (e, st) {
      AppLogger.debug(
        'Payload sem _remote JSON no conflito (${op.id}): $e',
        st,
      );
    }

    EncryptedRemoteRecord? authoritativeE2eeRemote;
    EncryptedRecordCheckpoint? e2eeCheckpoint;

    if (!_legacyTestMode && activeOwnerId != null) {
      final recordSync = await e2eeService.getRecordSync(activeOwnerId);
      e2eeCheckpoint = await e2eeService.getCheckpoint(activeOwnerId);
      if (recordSync == null || e2eeCheckpoint == null) return false;
      try {
        final route = await EncryptedRecord.route(
          key: recordSync.key,
          owner: recordSync.owner,
          entityType: tableName,
          entityId: op.entityId,
        );
        final remoteRecord = await recordSync.transport.fetch(route);
        if (remoteRecord != null) {
          final knownRevision = await e2eeCheckpoint.getKnownRevision(
            entityType: tableName,
            entityId: op.entityId,
          );
          if (remoteRecord.revision < knownRevision) {
            AppLogger.warning(
              'Rollback remoto detectado durante resolveConflictAcceptRemote ($tableName/${op.entityId})',
            );
            return false;
          }
          final opened = await EncryptedRecord.open(
            key: recordSync.key,
            owner: recordSync.owner,
            routeId: route,
            revision: remoteRecord.revision,
            envelope: remoteRecord.envelope,
          );
          if (opened['entityType'] != tableName ||
              opened['entityId'] != op.entityId) {
            return false;
          }
          if (opened['data'] is Map) {
            remoteMap = normalizeRemotePayload(
              Map<String, dynamic>.from(opened['data'] as Map),
            );
            remoteMap['id'] ??= op.entityId;
            remoteMap['revision'] = remoteRecord.revision;
            authoritativeE2eeRemote = remoteRecord;
          }
        }
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao buscar registro cifrado remoto para resolução de conflito',
          e,
          st,
        );
        return false;
      }
    } else if (remoteMap == null && isConfigured) {
      try {
        final legacyClient = clientOverride ?? Supabase.instance.client;
        final rows = await legacyClient
            .from(tableName)
            .select()
            .eq('id', op.entityId)
            .limit(1);
        if (rows.isNotEmpty) {
          remoteMap = normalizeRemotePayload(rows.first);
        }
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao buscar registro remoto para resolução de conflito',
          e,
          st,
        );
      }
    }

    if (remoteMap == null) return false;

    final resolvedRemote = remoteMap;
    await db.transaction(() async {
      final isRemoteDeleted =
          resolvedRemote['_tombstone'] == true ||
          resolvedRemote['deletedAt'] != null ||
          resolvedRemote['deleted_at'] != null;
      final localExisting = await _getLocalMap(tableName, op.entityId);
      if (isRemoteDeleted) {
        if (localExisting != null) {
          await _softDeleteLocalEntry(
            tableName,
            op.entityId,
            resolvedRemote['deletedAt'] ?? resolvedRemote['deleted_at'],
          );
        }
      } else if (localExisting == null) {
        await _insertLocalEntry(tableName, resolvedRemote);
      } else {
        await _updateLocalEntry(tableName, resolvedRemote);
      }
      if (authoritativeE2eeRemote != null && e2eeCheckpoint != null) {
        await e2eeCheckpoint.recordPushedEnvelope(
          route: authoritativeE2eeRemote.route,
          revision: authoritativeE2eeRemote.revision,
          envelope: authoritativeE2eeRemote.envelope,
        );
      }
      await repository.markSyncOperationSuccess(op.id);
    });
    return true;
  }

  /// Processa a fila persistente de sincronização com backoff exponencial e detecção de conflitos.
  Future<SyncProcessResult> processQueue() =>
      _serializeSyncOperation(_processQueue);

  Future<SyncProcessResult> _processQueue() async {
    if (!isConfigured) {
      await _coalescePendingChanges();
      final pendingOps = await repository.getPendingSyncOperations();
      if (pendingOps.isEmpty) {
        final unresolved = await repository.getUnresolvedSyncOperations();
        if (unresolved.isNotEmpty) {
          final conflicts = unresolved
              .where((op) => op.status == 'conflict')
              .length;
          final failures = unresolved.length - conflicts;
          _setStatus(conflicts > 0 ? SyncStatus.conflict : SyncStatus.error);
          return SyncProcessResult(
            totalProcessed: 0,
            successCount: 0,
            failureCount: failures,
            conflictCount: conflicts,
            errors: [
              'Há ${unresolved.length} operações não resolvidas na fila.',
            ],
            message: 'Existem alterações locais pendentes de resolução.',
          );
        }
        _setStatus(SyncStatus.synced);
        return const SyncProcessResult(
          totalProcessed: 0,
          successCount: 0,
          failureCount: 0,
          conflictCount: 0,
          message: 'Fila de sincronização vazia. Todos os registros locais estão preservados.',
        );
      }
      _setStatus(SyncStatus.waitingConnection);
      return SyncProcessResult(
        totalProcessed: pendingOps.length,
        successCount: 0,
        failureCount: 0,
        conflictCount: 0,
        errors: const [
          'Supabase não configurado; alterações ainda não enviadas.',
        ],
        message:
            'Supabase não configurado. ${pendingOps.length} registros mantidos salvos localmente no SQLite.',
      );
    }

    SupabaseClient? client;
    try {
      client = clientOverride ?? Supabase.instance.client;
    } catch (e, st) {
      AppLogger.warning(
        'Cliente Supabase não inicializado no processQueue',
        e,
        st,
      );
      _setStatus(SyncStatus.waitingConnection);
      final pendingOps = await repository.getPendingSyncOperations();
      return SyncProcessResult(
        totalProcessed: pendingOps.length,
        successCount: 0,
        failureCount: 0,
        conflictCount: 0,
        errors: const ['Cliente Supabase não inicializado.'],
        message: 'Cliente Supabase não inicializado. Registros salvos com segurança localmente.',
      );
    }

    if (!_legacyTestMode) {
      final gate = await _evaluateSyncGate(client);
      if (gate.blockedResult != null) return gate.blockedResult!;
      return _processQueueE2ee(client, gate.ownerId!);
    }

    await _coalescePendingChanges();
    final pendingOps = await repository.getPendingSyncOperations();
    if (pendingOps.isEmpty) {
      final unresolved = await repository.getUnresolvedSyncOperations();
      if (unresolved.isNotEmpty) {
        final conflicts = unresolved
            .where((op) => op.status == 'conflict')
            .length;
        final failures = unresolved.length - conflicts;
        _setStatus(conflicts > 0 ? SyncStatus.conflict : SyncStatus.error);
        return SyncProcessResult(
          totalProcessed: 0,
          successCount: 0,
          failureCount: failures,
          conflictCount: conflicts,
          errors: ['Há ${unresolved.length} operações não resolvidas na fila.'],
          message: 'Existem alterações locais pendentes de resolução.',
        );
      }
      _setStatus(SyncStatus.synced);
      return const SyncProcessResult(
        totalProcessed: 0,
        successCount: 0,
        failureCount: 0,
        conflictCount: 0,
        message: 'Fila de sincronização vazia. Todos os registros locais estão preservados.',
      );
    }

    _setStatus(SyncStatus.syncing);

    int success = 0;
    int failure = 0;
    int conflicts = 0;
    int deferred = 0;
    final List<String> errors = [];

    for (final op in pendingOps) {
      if (op.attempts >= AppRepository.maxSyncAttempts) {
        failure++;
        final maxErr =
            'Operação ${op.id} (${op.entityType}) excedeu o limite máximo de ${AppRepository.maxSyncAttempts} tentativas.';
        errors.add(maxErr);
        await repository.markSyncOperationFailed(
          op.id,
          maxErr,
          forceFailed: true,
        );
        continue;
      }

      final backoffSeconds = pow(2, op.attempts).clamp(1, 300).toInt();
      final now = DateTime.now();
      final lastAttempt = op.lastAttemptAt ?? op.createdAt;
      if (now.difference(lastAttempt).inSeconds < backoffSeconds &&
          op.attempts > 0) {
        deferred++;
        continue;
      }

      try {
        final tableName = mapEntityToRemoteTable(op.entityType);
        final related =
            (await (db.select(db.syncQueue)..where(
                      (t) =>
                          t.entityId.equals(op.entityId) &
                          (t.status.equals('pending') |
                              t.status.equals('in_progress') |
                              t.status.equals('conflict') |
                              t.status.equals('failed')),
                    ))
                    .get())
                .where(
                  (item) =>
                      mapEntityToRemoteTable(item.entityType) == tableName,
                )
                .toList();
        if (related.length > 1 ||
            related.any(
              (item) => item.status == 'conflict' || item.status == 'failed',
            )) {
          failure++;
          errors.add(
            'Operações não resolvidas para $tableName (${op.entityId}); envio suspenso para preservar os dados.',
          );
          continue;
        }
        final Map<String, dynamic> rawPayload =
            jsonDecode(op.payload) as Map<String, dynamic>;
        final operation = op.operation.toUpperCase();

        // F7/M10: Hidratação completa a partir do SQLite local antes do envio
        var cleanPayload = SyncTimestamp.normalizeMapDates(
          normalizeRemotePayload(sanitizePayload(op.entityType, rawPayload)),
        );
        final localRowMap = await _getLocalMap(tableName, op.entityId);
        if (localRowMap != null) {
          final isMinimalStub =
              cleanPayload.length <= 3 && cleanPayload.containsKey('id');
          if (isMinimalStub) {
            cleanPayload = Map<String, dynamic>.from(localRowMap);
          } else {
            for (final entry in localRowMap.entries) {
              cleanPayload.putIfAbsent(entry.key, () => entry.value);
            }
          }
          cleanPayload = sanitizePayload(op.entityType, cleanPayload);
        }

        if (operation == 'INSERT' || operation == 'UPDATE') {
          // C2 Camada 1: Pré-verificação estrita de revisão remota e merge 3-way
          final rawRemoteRows = await client
              .from(tableName)
              .select()
              .eq('id', op.entityId)
              .limit(1);
          final remoteRows = (rawRemoteRows as List)
              .whereType<Map<String, dynamic>>()
              .where((r) => r['id']?.toString() == op.entityId)
              .toList();
          if (remoteRows.isNotEmpty) {
            final remoteRecord = remoteRows.first;
            final normalizedRemote = SyncTimestamp.normalizeMapDates(
              normalizeRemotePayload(remoteRecord),
            );
            final remoteRev = normalizedRemote['revision'] as int? ?? 1;
            final localRev = cleanPayload['revision'] as int? ?? 1;
            final remoteUpdated = SyncTimestamp.parse(
              normalizedRemote['updatedAt'] ?? normalizedRemote['updated_at'],
            );
            final localUpdated = SyncTimestamp.parse(
              cleanPayload['updatedAt'] ?? cleanPayload['updated_at'],
            );

            final baseData =
                rawPayload.containsKey('_base') && rawPayload['_base'] is Map
                ? SyncTimestamp.normalizeMapDates(
                    normalizeRemotePayload(
                      rawPayload['_base'] as Map<String, dynamic>,
                    ),
                  )
                : <String, dynamic>{};
            final baseRev = (baseData['revision'] as num?)?.toInt();

            if (_hasConcurrentRemoteDivergence(
              remoteRev: remoteRev,
              localRev: localRev,
              baseRev: baseRev,
              remoteUpdated: remoteUpdated,
              localUpdated: localUpdated,
              localData: cleanPayload,
              remoteData: normalizedRemote,
            )) {
              final autoMerge = SyncEngine.tryAutoMergeCollision(
                table: tableName,
                entityId: op.entityId,
                localData: cleanPayload,
                remoteData: normalizedRemote,
                baseData: baseData,
              );
              if (autoMerge.hasConflict) {
                conflicts++;
                _setStatus(SyncStatus.conflict);
                final err =
                    'Conflito de mesclagem 3-way detectado em ${op.entityType} (${op.entityId})';
                errors.add(err);
                await repository.markSyncOperationConflict(
                  op.id,
                  err,
                  remoteData: normalizedRemote,
                  conflicts: autoMerge.conflicts
                      .map(
                        (c) => {
                          'field': c.fieldName,
                          'local': c.localValue,
                          'remote': c.remoteValue,
                        },
                      )
                      .toList(),
                );
                continue;
              } else {
                cleanPayload.addAll(autoMerge.mergedData);
                cleanPayload['revision'] = remoteRev + 1;
                cleanPayload['updatedAt'] = DateTime.now()
                    .toUtc()
                    .toIso8601String();
                await db.transaction(() async {
                  final currentOp = await (db.select(
                    db.syncQueue,
                  )..where((t) => t.id.equals(op.id))).getSingleOrNull();
                  final currentLocal = await _getLocalMap(
                    tableName,
                    op.entityId,
                  );
                  if (currentOp == null ||
                      currentOp.status != 'pending' ||
                      currentOp.payload != op.payload ||
                      jsonEncode(currentLocal) != jsonEncode(localRowMap)) {
                    throw StateError(
                      'Registro local mudou durante a sincronização; tente novamente.',
                    );
                  }
                  await _updateLocalEntry(tableName, cleanPayload);
                });
              }
            }
          }

          // Caminho exclusivo do harness legado de testes (_legacyTestMode).
          // Em produção (! _legacyTestMode), _processQueue já delegou a _processQueueE2ee.
          final remotePayload = toRemotePayload(op.entityType, cleanPayload);
          final currentUserId =
              client.auth.currentUser?.id ??
              client.auth.currentSession?.user.id;
          if (currentUserId != null && currentUserId.isNotEmpty) {
            remotePayload['owner_id'] = currentUserId;
          }

          if (tableName == 'person_photos') {
            final photoOk = await _uploadPersonPhoto(
              op.entityId,
              remotePayload,
              client,
              errors,
            );
            if (!photoOk) {
              failure++;
              await repository.markSyncOperationFailed(
                op.id,
                'Falha no upload binário da foto para o Storage (person_photos)',
              );
              continue;
            }
          }

          // A gravação deve ser atômica no servidor. Nunca contorne a trava
          // com um upsert direto quando a RPC falhar ou retornar algo inesperado.
          final rpcRes = await client.rpc(
            'sync_upsert_if_unchanged',
            params: {
              'p_table': tableName,
              'p_payload': remotePayload,
              'p_expected_record': remoteRows.isEmpty ? null : remoteRows.first,
            },
          );
          if (rpcRes is! Map<String, dynamic>) {
            throw StateError(
              'Resposta inválida da RPC sync_upsert_if_unchanged.',
            );
          }
          if (rpcRes['conflict'] == true ||
              rpcRes['code']?.toString() == '23505') {
            conflicts++;
            _setStatus(SyncStatus.conflict);
            final serverRec = rpcRes['server_record'] is Map<String, dynamic>
                ? normalizeRemotePayload(
                    rpcRes['server_record'] as Map<String, dynamic>,
                  )
                : null;
            final err =
                'Conflito otimista detectado pelo servidor em ${op.entityType} (${op.entityId})';
            errors.add(err);
            await repository.markSyncOperationConflict(
              op.id,
              err,
              remoteData: serverRec,
            );
            continue;
          }
          if (rpcRes['success'] != true) {
            throw StateError(
              'RPC sync_upsert_if_unchanged não confirmou a gravação.',
            );
          }

          if (tableName == 'voice_notes') {
            final audioOk = await _uploadVoiceNoteAudio(
              op.entityId,
              client,
              errors,
            );
            if (!audioOk) {
              failure++;
              await repository.markSyncOperationFailed(
                op.id,
                'Falha no upload do arquivo binário de áudio para o Storage',
              );
              continue;
            }
          } else if (tableName == 'ticuna_words' ||
              tableName == 'ticuna_phrases') {
            final audioOk = await _uploadTicunaAudio(
              op.entityId,
              op.entityType,
              cleanPayload,
              client,
              errors,
            );
            if (!audioOk) {
              failure++;
              await repository.markSyncOperationFailed(
                op.id,
                'Falha no upload do arquivo binário de áudio Ticuna para o Storage',
              );
              continue;
            }
          } else if (tableName == 'knowledge_documents') {
            final docOk = await _uploadKnowledgeDocument(
              op.entityId,
              client,
              errors,
            );
            if (!docOk) {
              failure++;
              await repository.markSyncOperationFailed(
                op.id,
                'Falha no upload do arquivo binário do documento para o Storage (knowledge_vault)',
              );
              continue;
            }
          }

          final acknowledged =
              await (db.update(db.syncQueue)..where(
                    (t) =>
                        t.id.equals(op.id) &
                        t.payload.equals(op.payload) &
                        t.status.isIn(['pending', 'in_progress']),
                  ))
                  .write(
                    const SyncQueueCompanion(status: drift.Value('synced')),
                  );
          if (acknowledged == 0) {
            failure++;
            errors.add(
              'A operação ${op.id} mudou durante o envio e permanece pendente.',
            );
          } else {
            success++;
          }
        } else if (operation == 'DELETE') {
          // Sem base verificável, apagar poderia ocultar alteração feita em outro aparelho.
          final rows = await client
              .from(tableName)
              .select()
              .eq('id', op.entityId)
              .limit(1);
          if (rows.isNotEmpty) {
            final remote = Map<String, dynamic>.from(rows.first);
            final base = rawPayload['_base'];
            final baseRevision = base is Map
                ? (base['revision'] as num?)?.toInt()
                : null;
            final remoteRevision = (remote['revision'] as num?)?.toInt();
            final baseUpdated = base is Map
                ? SyncTimestamp.parse(base['updatedAt'] ?? base['updated_at'])
                : null;
            final remoteUpdated = SyncTimestamp.parse(remote['updated_at']);
            if (baseRevision == null ||
                remoteRevision != baseRevision ||
                baseUpdated == null ||
                remoteUpdated == null ||
                baseUpdated.millisecondsSinceEpoch ~/ 1000 !=
                    remoteUpdated.millisecondsSinceEpoch ~/ 1000) {
              conflicts++;
              final message =
                  'Exclusão suspensa: estado remoto não corresponde à base em $tableName (${op.entityId}).';
              errors.add(message);
              await repository.markSyncOperationConflict(
                op.id,
                message,
                remoteData: normalizeRemotePayload(remote),
              );
              continue;
            }
            final nowIso = DateTime.now().toUtc().toIso8601String();
            final result = await client.rpc(
              'sync_upsert_if_unchanged',
              params: {
                'p_table': tableName,
                'p_payload': {
                  'id': op.entityId,
                  'deleted_at': nowIso,
                  'updated_at': nowIso,
                  'revision':
                      (cleanPayload['revision'] as num?)?.toInt() ??
                      baseRevision + 1,
                },
                'p_expected_record': remote,
              },
            );
            if (result is! Map || result['success'] != true) {
              conflicts++;
              final message =
                  'Exclusão suspensa: registro remoto mudou durante a operação em $tableName (${op.entityId}).';
              errors.add(message);
              await repository.markSyncOperationConflict(op.id, message);
              continue;
            }
          }
          // A lixeira deve ser restaurável: não remover binários no soft delete.
          final acknowledged =
              await (db.update(db.syncQueue)..where(
                    (t) =>
                        t.id.equals(op.id) &
                        t.payload.equals(op.payload) &
                        t.status.isIn(['pending', 'in_progress']),
                  ))
                  .write(
                    const SyncQueueCompanion(status: drift.Value('synced')),
                  );
          if (acknowledged == 0) {
            failure++;
            errors.add(
              'A operação ${op.id} mudou durante o envio e permanece pendente.',
            );
          } else {
            success++;
          }
        } else if (operation == 'HARD_DELETE') {
          // Filas legadas não conservam a base da exclusão definitiva, e remover
          // objetos de Storage não é atômico com PostgreSQL. Falhar fechado até
          // existir um protocolo recuperável com base e limpeza idempotente.
          conflicts++;
          final message =
              'Exclusão definitiva remota suspensa para proteger dados; requer revisão (${op.entityType}).';
          errors.add(message);
          await repository.markSyncOperationConflict(op.id, message);
        } else {
          failure++;
          final message = 'Operação de sincronização desconhecida: $operation';
          errors.add(message);
          await repository.markSyncOperationFailed(
            op.id,
            message,
            forceFailed: true,
          );
        }
      } on PostgrestException catch (e) {
        if (e.code == '23505' || e.code == '409') {
          conflicts++;
          _setStatus(SyncStatus.conflict);
          final err =
              'Conflito detectado na operação ${op.id} (${op.entityType}): ${e.message}';
          errors.add(err);
          await repository.markSyncOperationConflict(op.id, err);
        } else {
          failure++;
          final err =
              'Erro PostgREST na operação ${op.id} (${op.entityType}): ${e.message}';
          errors.add(err);
          await repository.markSyncOperationFailed(op.id, err);
        }
      } catch (e) {
        failure++;
        final err = 'Erro na operação ${op.id} (${op.entityType}): $e';
        errors.add(err);
        await repository.markSyncOperationFailed(op.id, err);
      }
    }

    final remaining = await repository.getUnresolvedSyncOperations();
    if (remaining.any((op) => op.status == 'conflict') || conflicts > 0) {
      _setStatus(SyncStatus.conflict);
    } else if (failure > 0 ||
        errors.isNotEmpty ||
        remaining.any((op) => op.status == 'failed')) {
      _setStatus(SyncStatus.error);
    } else if (remaining.isNotEmpty || deferred > 0) {
      _setStatus(SyncStatus.savedLocally);
    } else {
      _setStatus(SyncStatus.synced);
    }
    if (remaining.isNotEmpty && errors.isEmpty) {
      errors.add('${remaining.length} operações ainda aguardam sincronização.');
    }

    // Expulga operações sincronizadas antigas (> 30 dias) para manter o SQLite leve e veloz
    try {
      await repository.pruneOldSyncedOperations();
    } catch (e, st) {
      AppLogger.debug(
        'Falha ao limpar operações sincronizadas antigas: $e',
        st,
      );
    }

    return SyncProcessResult(
      totalProcessed: pendingOps.length,
      successCount: success,
      failureCount: failure,
      conflictCount: conflicts,
      errors: errors,
      message:
          'Sincronização: $success enviados, $failure falhas, $conflicts conflitos, ${remaining.length} pendentes.',
    );
  }

  bool _hasConcurrentRemoteDivergence({
    required int remoteRev,
    required int localRev,
    required int? baseRev,
    required DateTime? remoteUpdated,
    required DateTime? localUpdated,
    required Map<String, dynamic> localData,
    required Map<String, dynamic> remoteData,
  }) {
    if (remoteRev > localRev) return true;
    if (baseRev != null && remoteRev > baseRev) return true;
    if (remoteUpdated != null &&
        localUpdated != null &&
        remoteUpdated.isAfter(localUpdated)) {
      return true;
    }
    if (remoteRev == localRev &&
        _recordsDifferNonAudit(localData, remoteData)) {
      return true;
    }
    return false;
  }

  bool _recordsDifferNonAudit(
    Map<String, dynamic> localData,
    Map<String, dynamic> remoteData,
  ) => SyncConflictResolver.recordsDifferNonAudit(localData, remoteData);

  bool _valuesEqualNormalized(dynamic a, dynamic b, {String? fieldKey}) =>
      SyncConflictResolver.valuesEqualNormalized(a, b, fieldKey: fieldKey);

  // =========================================================================
  // MOTOR E2EE FAIL-CLOSED DE PRODUÇÃO (FA-SEC-01, FA-SEC-02, FA-SEC-03)
  // Zero chamadas às 26 tabelas plaintext; zero upload/download plaintext.
  // =========================================================================

  static String _e2eeCursorKey(String ownerId) =>
      'e2ee_last_server_seq_$ownerId';

  Future<EncryptedMediaTransfer?> _getEncryptedMediaTransfer(
    SupabaseClient client,
    String ownerId,
  ) async {
    final key = await e2eeService.getKey(ownerId);
    if (key == null) return null;
    return EncryptedMediaTransfer(client: client, owner: ownerId, key: key);
  }

  Future<String?> _getActiveMediaVersion(
    String tableName,
    String entityId,
  ) async {
    final row =
        await (db.select(db.appKvStore)..where(
              (t) =>
                  t.key.equals('active_media_version_${tableName}_$entityId'),
            ))
            .getSingleOrNull();
    return row?.value;
  }

  Future<void> _setActiveMediaVersion(
    String tableName,
    String entityId,
    String versionId,
  ) async {
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'active_media_version_${tableName}_$entityId',
            value: versionId,
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
  }

  Future<EncryptedMediaUploadResult> _uploadEncryptedMediaIfApplicable({
    required String tableName,
    required String entityId,
    required Map<String, dynamic> cleanPayload,
    required EncryptedMediaTransfer transfer,
    required List<String> errors,
  }) async {
    try {
      if (tableName == 'voice_notes') {
        final vn = await (db.select(
          db.voiceNotes,
        )..where((t) => t.id.equals(entityId))).getSingleOrNull();
        if (vn == null) {
          errors.add(
            'Nota de voz local ausente ($entityId); upload E2EE abortado.',
          );
          return EncryptedMediaUploadResult.failure;
        }
        if (vn.audioFilePath != null && vn.audioFilePath!.isNotEmpty) {
          final bytes = await readMediaBytes(vn.audioFilePath!);
          if (bytes == null || bytes.isEmpty) {
            errors.add('Arquivo de áudio local ausente ou vazio ($entityId).');
            return EncryptedMediaUploadResult.failure;
          }
          final newVersionId = DateTime.now()
              .toUtc()
              .microsecondsSinceEpoch
              .toString();
          final prevVersionId =
              cleanPayload['e2ee_media_version']?.toString() ??
              await _getActiveMediaVersion(tableName, entityId);

          await transfer.uploadEncrypted(
            bucket: 'voice_notes',
            mediaId: entityId,
            plaintextBytes: bytes,
            versionId: newVersionId,
          );
          cleanPayload['e2ee_media_bucket'] = 'voice_notes';
          cleanPayload['e2ee_media_id'] = entityId;
          cleanPayload['e2ee_media_version'] = newVersionId;
          return EncryptedMediaUploadResult(
            success: true,
            bucket: 'voice_notes',
            mediaId: entityId,
            newVersionId: newVersionId,
            previousVersionId: prevVersionId,
          );
        }
        return EncryptedMediaUploadResult.none;
      }

      if (tableName == 'ticuna_words' || tableName == 'ticuna_phrases') {
        final audioPath =
            cleanPayload['audio_path']?.toString() ??
            cleanPayload['audioPath']?.toString();
        if (audioPath != null &&
            audioPath.isNotEmpty &&
            !audioPath.startsWith('http') &&
            !audioPath.startsWith('e2ee://')) {
          final bytes = await readMediaBytes(audioPath);
          if (bytes == null || bytes.isEmpty) {
            errors.add(
              'Arquivo de áudio Ticuna local ausente ou vazio ($entityId).',
            );
            return EncryptedMediaUploadResult.failure;
          }
          final mediaId = '${tableName}_$entityId';
          final newVersionId = DateTime.now()
              .toUtc()
              .microsecondsSinceEpoch
              .toString();
          final prevVersionId =
              cleanPayload['e2ee_media_version']?.toString() ??
              await _getActiveMediaVersion(tableName, entityId);

          await transfer.uploadEncrypted(
            bucket: 'ticuna_audio',
            mediaId: mediaId,
            plaintextBytes: bytes,
            versionId: newVersionId,
          );
          cleanPayload['audio_path'] = 'e2ee://ticuna_audio/$mediaId';
          cleanPayload['audioPath'] = 'e2ee://ticuna_audio/$mediaId';
          cleanPayload['e2ee_media_version'] = newVersionId;
          return EncryptedMediaUploadResult(
            success: true,
            bucket: 'ticuna_audio',
            mediaId: mediaId,
            newVersionId: newVersionId,
            previousVersionId: prevVersionId,
          );
        }
        return EncryptedMediaUploadResult.none;
      }

      if (tableName == 'knowledge_documents') {
        final doc = await (db.select(
          db.knowledgeDocuments,
        )..where((t) => t.id.equals(entityId))).getSingleOrNull();
        if (doc == null) {
          errors.add(
            'Documento local ausente ($entityId); upload E2EE abortado.',
          );
          return EncryptedMediaUploadResult.failure;
        }
        Uint8List? bytes;
        if (doc.filePath.isNotEmpty && !doc.filePath.startsWith('e2ee://')) {
          bytes = await readMediaBytes(doc.filePath);
        }
        if (bytes == null || bytes.isEmpty) {
          final kv =
              await (db.select(db.appKvStore)
                    ..where((t) => t.key.equals('doc_bytes_$entityId')))
                  .getSingleOrNull();
          if (kv != null && kv.value.isNotEmpty) {
            bytes = base64Decode(kv.value);
          }
        }
        if (bytes == null || bytes.isEmpty) {
          errors.add(
            'Binário do documento ausente ou vazio ($entityId); upload E2EE abortado.',
          );
          return EncryptedMediaUploadResult.failure;
        }
        final newVersionId = DateTime.now()
            .toUtc()
            .microsecondsSinceEpoch
            .toString();
        final prevVersionId =
            cleanPayload['e2ee_media_version']?.toString() ??
            await _getActiveMediaVersion(tableName, entityId);

        await transfer.uploadEncrypted(
          bucket: 'knowledge_vault',
          mediaId: entityId,
          plaintextBytes: bytes,
          versionId: newVersionId,
        );
        cleanPayload['filePath'] = 'e2ee://knowledge_vault/$entityId';
        cleanPayload['e2ee_media_version'] = newVersionId;
        return EncryptedMediaUploadResult(
          success: true,
          bucket: 'knowledge_vault',
          mediaId: entityId,
          newVersionId: newVersionId,
          previousVersionId: prevVersionId,
        );
      }

      if (tableName == 'person_photos') {
        final photo = await (db.select(
          db.personPhotos,
        )..where((t) => t.id.equals(entityId))).getSingleOrNull();
        if (photo == null) {
          errors.add('Foto local ausente ($entityId); upload E2EE abortado.');
          return EncryptedMediaUploadResult.failure;
        }
        Uint8List? bytes;
        final fp = photo.filePath;
        if (fp != null &&
            fp.isNotEmpty &&
            !fp.startsWith('http') &&
            !fp.startsWith('e2ee://')) {
          bytes = await readMediaBytes(fp);
        }
        if ((bytes == null || bytes.isEmpty) &&
            photo.imageData.startsWith('data:image/')) {
          final commaIdx = photo.imageData.indexOf(',');
          if (commaIdx != -1) {
            bytes = Uint8List.fromList(
              base64Decode(photo.imageData.substring(commaIdx + 1)),
            );
          }
        }
        if (bytes != null && bytes.isNotEmpty) {
          final newVersionId = DateTime.now()
              .toUtc()
              .microsecondsSinceEpoch
              .toString();
          final prevVersionId =
              cleanPayload['e2ee_media_version']?.toString() ??
              await _getActiveMediaVersion(tableName, entityId);

          await transfer.uploadEncrypted(
            bucket: 'person_photos',
            mediaId: entityId,
            plaintextBytes: bytes,
            versionId: newVersionId,
          );
          cleanPayload['filePath'] = 'e2ee://person_photos/$entityId';
          cleanPayload['imageData'] = '';
          cleanPayload['e2ee_media_version'] = newVersionId;
          return EncryptedMediaUploadResult(
            success: true,
            bucket: 'person_photos',
            mediaId: entityId,
            newVersionId: newVersionId,
            previousVersionId: prevVersionId,
          );
        }
        return EncryptedMediaUploadResult.none;
      }

      if (tableName == 'inbox_entries') {
        final serializedLen = utf8.encode(jsonEncode(cleanPayload)).length;
        // Mantém ampla margem abaixo do teto de 1 MiB de encrypted_records (~700 KiB plaintext).
        if (serializedLen > 700 * 1024) {
          final rawMeta = cleanPayload['metadata'];
          final rawAtts = cleanPayload['attachments'];
          final offloadBytes = Uint8List.fromList(
            utf8.encode(
              jsonEncode({'metadata': rawMeta, 'attachments': rawAtts}),
            ),
          );
          final mediaId = 'inbox_meta_$entityId';
          final newVersionId = DateTime.now()
              .toUtc()
              .microsecondsSinceEpoch
              .toString();
          final prevVersionId =
              cleanPayload['e2ee_media_version']?.toString() ??
              await _getActiveMediaVersion(tableName, entityId);

          await transfer.uploadEncrypted(
            bucket: 'knowledge_vault',
            mediaId: mediaId,
            plaintextBytes: offloadBytes,
            versionId: newVersionId,
          );

          // Preserva metadados essenciais leves para renderização e filtros imediatos offline.
          try {
            final decodedMeta = rawMeta is String
                ? Map<String, dynamic>.from(jsonDecode(rawMeta) as Map)
                : (rawMeta is Map
                      ? Map<String, dynamic>.from(rawMeta)
                      : <String, dynamic>{});
            final emailRaw = decodedMeta['email'];
            if (emailRaw is Map) {
              final eMap = Map<String, dynamic>.from(emailRaw);
              eMap.remove('rawEmlBase64');
              final bodyHtml = eMap['bodyHtml']?.toString();
              if (bodyHtml != null && bodyHtml.length > 16384) {
                eMap.remove('bodyHtml');
                decodedMeta['bodyHydratedFromVaultPending'] = true;
              }
              final bodyTxt = eMap['bodyText']?.toString();
              if (bodyTxt != null && bodyTxt.length > 16384) {
                eMap['bodyText'] = bodyTxt.substring(0, 16384);
              }
              if (eMap['attachments'] is List) {
                eMap['attachments'] = (eMap['attachments'] as List).map((a) {
                  if (a is Map) {
                    final copy = Map<String, dynamic>.from(a);
                    copy.remove('rawBytes');
                    copy.remove('base64');
                    return copy;
                  }
                  return a;
                }).toList();
              }
              decodedMeta['email'] = eMap;
            }
            cleanPayload['metadata'] = jsonEncode(decodedMeta);
          } catch (_) {}

          final contentStr = cleanPayload['content']?.toString() ?? '';
          if (contentStr.length > 16384) {
            cleanPayload['content'] = contentStr.substring(0, 16384);
          }
          cleanPayload['attachments'] = '[]';
          cleanPayload['e2ee_media_bucket'] = 'knowledge_vault';
          cleanPayload['e2ee_media_id'] = mediaId;
          cleanPayload['e2ee_media_version'] = newVersionId;

          return EncryptedMediaUploadResult(
            success: true,
            bucket: 'knowledge_vault',
            mediaId: mediaId,
            newVersionId: newVersionId,
            previousVersionId: prevVersionId,
          );
        }
        return EncryptedMediaUploadResult.none;
      }

      return EncryptedMediaUploadResult.none;
    } catch (e, st) {
      AppLogger.warning(
        'Falha na criptografia/upload de mídia E2EE ($tableName/$entityId)',
        e,
        st,
      );
      errors.add('Falha no upload cifrado de mídia ($tableName/$entityId): $e');
      return EncryptedMediaUploadResult.failure;
    }
  }

  static String? _pendingMediaKvKey(String tableName, String entityId) {
    switch (tableName) {
      case 'voice_notes':
        return 'pending_audio_download_$entityId';
      case 'ticuna_words':
      case 'ticuna_phrases':
        return 'pending_ticuna_audio_download_${tableName}_$entityId';
      case 'knowledge_documents':
        return 'pending_doc_download_$entityId';
      case 'person_photos':
        return 'pending_photo_download_$entityId';
      case 'inbox_entries':
        return 'pending_inbox_meta_download_$entityId';
      default:
        return null;
    }
  }

  /// Ponte exclusiva de teste automatizado para validar offload cifrado (>700 KiB)
  /// de metadados extensos (`inbox_entries` / mídias) para `knowledge_vault`.
  @visibleForTesting
  Future<EncryptedMediaUploadResult> uploadEncryptedMediaForTesting({
    required String tableName,
    required String entityId,
    required Map<String, dynamic> cleanPayload,
    required EncryptedMediaTransfer transfer,
    required List<String> errors,
  }) => _uploadEncryptedMediaIfApplicable(
    tableName: tableName,
    entityId: entityId,
    cleanPayload: cleanPayload,
    transfer: transfer,
    errors: errors,
  );

  /// Ponte exclusiva de teste automatizado para validar reidratação E2EE do payload extenso.
  @visibleForTesting
  Future<bool> downloadEncryptedMediaForTesting({
    required String tableName,
    required String entityId,
    required EncryptedMediaTransfer transfer,
  }) => _downloadEncryptedMediaForTable(
    tableName: tableName,
    entityId: entityId,
    transfer: transfer,
  );

  Future<void> _markPendingMediaDownload(
    String tableName,
    String entityId,
  ) async {
    final key = _pendingMediaKvKey(tableName, entityId);
    if (key == null) return;
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: key,
            value: DateTime.now().toUtc().toIso8601String(),
            updatedAt: drift.Value(DateTime.now()),
          ),
        );
  }

  Future<void> _clearPendingMediaDownload(
    String tableName,
    String entityId,
  ) async {
    final key = _pendingMediaKvKey(tableName, entityId);
    if (key == null) return;
    await (db.delete(db.appKvStore)..where((t) => t.key.equals(key))).go();
  }

  Future<bool> _downloadEncryptedMediaForTable({
    required String tableName,
    required String entityId,
    required EncryptedMediaTransfer transfer,
  }) async {
    try {
      if (tableName == 'voice_notes') {
        final bytes = await transfer.downloadDecrypted(
          bucket: 'voice_notes',
          mediaId: entityId,
        );
        final baseDir = await _resolveBaseDocsDir();
        final fileName = entityId.endsWith('.m4a') ? entityId : '$entityId.m4a';
        final localPath = await saveMediaBytes(
          baseDir: baseDir,
          subDir: 'voice_notes',
          fileName: fileName,
          bytes: bytes,
          mimeType: 'audio/m4a',
        );
        if (localPath != null && localPath.isNotEmpty) {
          await (db.update(
            db.voiceNotes,
          )..where((t) => t.id.equals(entityId))).write(
            VoiceNotesCompanion(audioFilePath: drift.Value(localPath)),
          );
        }
        await _clearPendingMediaDownload(tableName, entityId);
        return true;
      }

      if (tableName == 'ticuna_words' || tableName == 'ticuna_phrases') {
        final mediaId = '${tableName}_$entityId';
        final bytes = await transfer.downloadDecrypted(
          bucket: 'ticuna_audio',
          mediaId: mediaId,
        );
        final baseDir = await _resolveBaseDocsDir();
        final localPath = await saveMediaBytes(
          baseDir: baseDir,
          subDir: 'ticuna_audio',
          fileName: '${entityId}_pronunciation.m4a',
          bytes: bytes,
          mimeType: 'audio/m4a',
        );
        if (localPath != null && localPath.isNotEmpty) {
          await db.customUpdate(
            'UPDATE $tableName SET audio_path = ? WHERE id = ?',
            variables: [
              drift.Variable.withString(localPath),
              drift.Variable.withString(entityId),
            ],
          );
        }
        await _clearPendingMediaDownload(tableName, entityId);
        return true;
      }

      if (tableName == 'knowledge_documents') {
        final doc = await (db.select(
          db.knowledgeDocuments,
        )..where((t) => t.id.equals(entityId))).getSingleOrNull();
        if (doc == null) return false;
        final bytes = await transfer.downloadDecrypted(
          bucket: 'knowledge_vault',
          mediaId: entityId,
        );
        final baseDir = await _resolveBaseDocsDir();
        final safeName = doc.fileName.isNotEmpty
            ? doc.fileName
            : '$entityId.pdf';
        if (!kIsWeb && baseDir.isNotEmpty) {
          final localPath = await saveMediaBytes(
            baseDir: baseDir,
            subDir: 'documents',
            fileName: safeName,
            bytes: bytes,
          );
          if (localPath != null && localPath.isNotEmpty) {
            await (db.update(
              db.knowledgeDocuments,
            )..where((t) => t.id.equals(entityId))).write(
              KnowledgeDocumentsCompanion(filePath: drift.Value(localPath)),
            );
          }
        }
        await _clearPendingMediaDownload(tableName, entityId);
        return true;
      }

      if (tableName == 'person_photos') {
        final bytes = await transfer.downloadDecrypted(
          bucket: 'person_photos',
          mediaId: entityId,
        );
        final baseDir = await _resolveBaseDocsDir();
        if (!kIsWeb && baseDir.isNotEmpty) {
          final localPath = await saveMediaBytes(
            baseDir: baseDir,
            subDir: 'person_photos',
            fileName: '$entityId.jpg',
            bytes: bytes,
          );
          if (localPath != null && localPath.isNotEmpty) {
            await (db.update(
              db.personPhotos,
            )..where((t) => t.id.equals(entityId))).write(
              PersonPhotosCompanion(
                filePath: drift.Value(localPath),
                imageData: const drift.Value(''),
              ),
            );
          }
        }
        await _clearPendingMediaDownload(tableName, entityId);
        return true;
      }

      if (tableName == 'inbox_entries') {
        final mediaId = 'inbox_meta_$entityId';
        final bytes = await transfer.downloadDecrypted(
          bucket: 'knowledge_vault',
          mediaId: mediaId,
        );
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map) {
          final metaVal = decoded['metadata'];
          final attsVal = decoded['attachments'];
          await (db.update(
            db.inboxEntries,
          )..where((t) => t.id.equals(entityId))).write(
            InboxEntriesCompanion(
              metadata: metaVal != null
                  ? drift.Value(
                      metaVal is String ? metaVal : jsonEncode(metaVal),
                    )
                  : const drift.Value.absent(),
              attachments: attsVal != null
                  ? drift.Value(
                      attsVal is String ? attsVal : jsonEncode(attsVal),
                    )
                  : const drift.Value.absent(),
            ),
          );
        }
        await _clearPendingMediaDownload(tableName, entityId);
        return true;
      }

      return true;
    } catch (e, st) {
      AppLogger.warning(
        'Download de mídia E2EE adiado ($tableName/$entityId); marcado para retentativa',
        e,
        st,
      );
      try {
        await _markPendingMediaDownload(tableName, entityId);
      } catch (_) {}
      return false;
    }
  }

  Future<SyncProcessResult> _fetchRemoteChangesE2ee(
    SupabaseClient client,
    String ownerId,
  ) async {
    final recordSync = await e2eeService.getRecordSync(ownerId);
    final checkpoint = await e2eeService.getCheckpoint(ownerId);
    final mediaTransfer = await _getEncryptedMediaTransfer(client, ownerId);
    if (recordSync == null || checkpoint == null || mediaTransfer == null) {
      return _blockedUntilEncryption();
    }
    final transport = recordSync.transport;
    if (transport is! PaginatedEncryptedRecordTransport) {
      _setStatus(SyncStatus.error);
      const msg =
          'Transporte E2EE sem suporte a pull paginado (server_seq); sincronização abortada fail-closed.';
      return const SyncProcessResult(
        totalProcessed: 0,
        successCount: 0,
        failureCount: 1,
        conflictCount: 0,
        errors: [msg],
        message: msg,
      );
    }

    await _coalescePendingChanges();
    final cursorKey = _e2eeCursorKey(ownerId);
    final cursorRow = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(cursorKey))).getSingleOrNull();
    var currentCursor = int.tryParse(cursorRow?.value ?? '0') ?? 0;

    int totalProcessed = 0;
    int successCount = 0;
    int failureCount = 0;
    int conflictCount = 0;
    final errors = <String>[];
    final pendingMediaDownloads = <({String table, String id})>[];

    const pageSize = 100;
    const maxPagesPerCycle = 20;
    try {
      // 1. Coleta páginas ordenadas por server_seq validando monotonicidade estrita.
      // A ordenação posterior por dependência de tabela (syncTables) evita deadlocks
      // de chave estrangeira quando um registro pai foi atualizado após um filho.
      final fetchedBatch = <EncryptedRemoteRecord>[];
      var fetchCursor = currentCursor;
      var fetchHadError = false;

      for (var pageIndex = 0; pageIndex < maxPagesPerCycle; pageIndex++) {
        final page = await transport.pullSince(
          sinceSeq: fetchCursor,
          limit: pageSize,
        );
        if (page.isEmpty) break;

        for (final remote in page) {
          if (remote.serverSeq <= 0 || remote.serverSeq <= fetchCursor) {
            fetchHadError = true;
            failureCount++;
            errors.add(
              'Cursor server_seq inválido ou não monotônico detectado (${remote.serverSeq} <= $fetchCursor).',
            );
            break;
          }
          fetchCursor = remote.serverSeq;
          fetchedBatch.add(remote);
        }
        if (fetchHadError || page.length < pageSize) break;
      }

      // 2. Autentica/ordena lote em ordem pai-antes-de-filho (syncTables)
      final orderedBatch = <({EncryptedRemoteRecord remote, int tableOrder})>[];
      var batchHadFailure = fetchHadError;

      for (final remote in fetchedBatch) {
        try {
          final peek = await EncryptedRecord.open(
            key: recordSync.key,
            owner: recordSync.owner,
            routeId: remote.route,
            revision: remote.revision,
            envelope: remote.envelope,
          );
          final entityType = peek['entityType'] as String;
          final table = mapEntityToRemoteTable(entityType);
          final idx = syncTables.indexOf(table);
          orderedBatch.add((
            remote: remote,
            tableOrder: idx >= 0 ? idx : syncTables.length,
          ));
        } catch (e) {
          batchHadFailure = true;
          totalProcessed++;
          failureCount++;
          errors.add(
            'Falha ao autenticar registro cifrado (${remote.route}): $e',
          );
        }
      }

      orderedBatch.sort((a, b) {
        final byTable = a.tableOrder.compareTo(b.tableOrder);
        if (byTable != 0) return byTable;
        return a.remote.serverSeq.compareTo(b.remote.serverSeq);
      });

      var highestBatchSeq = currentCursor;
      for (final entry in orderedBatch) {
        final remote = entry.remote;
        totalProcessed++;
        try {
          String? appliedTable;
          String? appliedId;
          var hasEncryptedMediaRef = false;
          final outcome = await checkpoint.applyRemoteRecord(
            remote: remote,
            apply: (entityType, entityId, data, revision) async {
              final table = mapEntityToRemoteTable(entityType);
              appliedTable = table;
              appliedId = entityId;
              final recordMap = Map<String, dynamic>.from(data);
              recordMap['id'] ??= entityId;
              recordMap['revision'] = revision;
              if (recordMap['_tombstone'] == true) {
                recordMap['deletedAt'] ??= DateTime.now()
                    .toUtc()
                    .toIso8601String();
                final localExisting = await _getLocalMap(table, entityId);
                if (localExisting == null) return true;
                return _applyRemoteRecord(
                  table: table,
                  remoteRecord: recordMap,
                  client: null,
                  errors: errors,
                );
              }
              hasEncryptedMediaRef =
                  recordMap['e2ee_media_bucket'] != null ||
                  recordMap['filePath']?.toString().startsWith('e2ee://') ==
                      true ||
                  recordMap['audioPath']?.toString().startsWith('e2ee://') ==
                      true ||
                  recordMap['audio_path']?.toString().startsWith('e2ee://') ==
                      true;
              return _applyRemoteRecord(
                table: table,
                remoteRecord: recordMap,
                client: null,
                errors: errors,
              );
            },
          );
          if (outcome == EncryptedApplyOutcome.applied) {
            successCount++;
            if (appliedTable == 'appointments' && appliedId != null) {
              try {
                await AppointmentDomainConflictDetector.detectAndRecordOverlaps(
                  db,
                  appointmentId: appliedId!,
                );
              } catch (e) {
                AppLogger.warning(
                  'Falha ao verificar conflito de domínio de agenda para $appliedId: $e',
                );
              }
            } else if (appliedTable == 'bible_studies' && appliedId != null) {
              try {
                await BibleStudyDomainConflictDetector.detectAndRecordConflicts(
                  db,
                  studyId: appliedId!,
                );
              } catch (e) {
                AppLogger.warning(
                  'Falha ao verificar conflito de domínio de estudo bíblico para $appliedId: $e',
                );
              }
            } else if (appliedTable == 'tasks' && appliedId != null) {
              try {
                await TaskDomainConflictDetector.detectAndRecordConflicts(
                  db,
                  taskId: appliedId!,
                );
              } catch (e) {
                AppLogger.warning(
                  'Falha ao verificar conflito de domínio de tarefa para $appliedId: $e',
                );
              }
            }
            if (hasEncryptedMediaRef &&
                appliedTable != null &&
                appliedId != null) {
              pendingMediaDownloads.add((table: appliedTable!, id: appliedId!));
            }
          } else if (outcome == EncryptedApplyOutcome.rejected) {
            batchHadFailure = true;
            if (_currentStatus == SyncStatus.conflict) {
              conflictCount++;
            } else {
              failureCount++;
            }
          }
          if (remote.serverSeq > highestBatchSeq) {
            highestBatchSeq = remote.serverSeq;
          }
        } catch (e) {
          batchHadFailure = true;
          if (_currentStatus == SyncStatus.conflict) {
            conflictCount++;
          } else {
            failureCount++;
          }
          errors.add('Falha ao aplicar registro cifrado (${remote.route}): $e');
        }
      }

      if (!batchHadFailure && highestBatchSeq > currentCursor) {
        currentCursor = highestBatchSeq;
        await db
            .into(db.appKvStore)
            .insertOnConflictUpdate(
              AppKvStoreCompanion.insert(
                key: cursorKey,
                value: currentCursor.toString(),
                updatedAt: drift.Value(DateTime.now()),
              ),
            );
      }
    } catch (e) {
      failureCount++;
      errors.add('Erro no pull cifrado E2EE: $e');
    }

    for (final media in pendingMediaDownloads) {
      await _downloadEncryptedMediaForTable(
        tableName: media.table,
        entityId: media.id,
        transfer: mediaTransfer,
      );
    }

    if (conflictCount > 0) {
      _setStatus(SyncStatus.conflict);
    } else if (failureCount > 0 || errors.isNotEmpty) {
      _setStatus(SyncStatus.error);
    } else {
      _setStatus(SyncStatus.synced);
    }

    return SyncProcessResult(
      totalProcessed: totalProcessed,
      successCount: successCount,
      failureCount: failureCount,
      conflictCount: conflictCount,
      errors: errors,
      message:
          '$totalProcessed registros cifrados avaliados. $successCount aplicados, $conflictCount conflitos, $failureCount falhas.',
    );
  }

  Future<SyncProcessResult> _processQueueE2ee(
    SupabaseClient client,
    String ownerId,
  ) async {
    final recordSync = await e2eeService.getRecordSync(ownerId);
    final checkpoint = await e2eeService.getCheckpoint(ownerId);
    final mediaTransfer = await _getEncryptedMediaTransfer(client, ownerId);
    if (recordSync == null || checkpoint == null || mediaTransfer == null) {
      return _blockedUntilEncryption();
    }

    await _coalescePendingChanges();
    final pendingOps = await repository.getPendingSyncOperations();
    if (pendingOps.isEmpty) {
      final unresolved = await repository.getUnresolvedSyncOperations();
      if (unresolved.isNotEmpty) {
        final conflicts = unresolved
            .where((op) => op.status == 'conflict')
            .length;
        final failures = unresolved.length - conflicts;
        _setStatus(conflicts > 0 ? SyncStatus.conflict : SyncStatus.error);
        return SyncProcessResult(
          totalProcessed: 0,
          successCount: 0,
          failureCount: failures,
          conflictCount: conflicts,
          errors: ['Há ${unresolved.length} operações não resolvidas na fila.'],
          message: 'Existem alterações locais pendentes de resolução.',
        );
      }
      _setStatus(SyncStatus.synced);
      return const SyncProcessResult(
        totalProcessed: 0,
        successCount: 0,
        failureCount: 0,
        conflictCount: 0,
        message: 'Fila E2EE vazia. Todos os registros locais estão protegidos.',
      );
    }

    _setStatus(SyncStatus.syncing);
    int success = 0;
    int failure = 0;
    int conflicts = 0;
    int deferred = 0;
    final errors = <String>[];

    for (final op in pendingOps) {
      if (op.attempts >= AppRepository.maxSyncAttempts) {
        failure++;
        final maxErr =
            'Operação ${op.id} (${op.entityType}) excedeu o limite máximo de ${AppRepository.maxSyncAttempts} tentativas.';
        errors.add(maxErr);
        await repository.markSyncOperationFailed(
          op.id,
          maxErr,
          forceFailed: true,
        );
        continue;
      }

      final backoffSeconds = pow(2, op.attempts).clamp(1, 300).toInt();
      final now = DateTime.now();
      final lastAttempt = op.lastAttemptAt ?? op.createdAt;
      if (now.difference(lastAttempt).inSeconds < backoffSeconds &&
          op.attempts > 0) {
        deferred++;
        continue;
      }

      try {
        final tableName = mapEntityToRemoteTable(op.entityType);
        final related =
            (await (db.select(db.syncQueue)..where(
                      (t) =>
                          t.entityId.equals(op.entityId) &
                          (t.status.equals('pending') |
                              t.status.equals('in_progress') |
                              t.status.equals('conflict') |
                              t.status.equals('failed')),
                    ))
                    .get())
                .where(
                  (item) =>
                      mapEntityToRemoteTable(item.entityType) == tableName,
                )
                .toList();
        if (related.length > 1 ||
            related.any(
              (item) => item.status == 'conflict' || item.status == 'failed',
            )) {
          failure++;
          errors.add(
            'Operações não resolvidas para $tableName (${op.entityId}); envio E2EE suspenso.',
          );
          continue;
        }

        final rawPayload = jsonDecode(op.payload) as Map<String, dynamic>;
        final operation = op.operation.toUpperCase();

        var cleanPayload = SyncTimestamp.normalizeMapDates(
          normalizeRemotePayload(sanitizePayload(op.entityType, rawPayload)),
        );
        final localRowMap = await _getLocalMap(tableName, op.entityId);
        if (localRowMap != null && operation != 'DELETE') {
          final isMinimalStub =
              cleanPayload.length <= 3 && cleanPayload.containsKey('id');
          if (isMinimalStub) {
            cleanPayload = Map<String, dynamic>.from(localRowMap);
          } else {
            for (final entry in localRowMap.entries) {
              cleanPayload.putIfAbsent(entry.key, () => entry.value);
            }
          }
          cleanPayload = sanitizePayload(op.entityType, cleanPayload);
        }

        if (operation == 'INSERT' || operation == 'UPDATE') {
          final mediaResult = await _uploadEncryptedMediaIfApplicable(
            tableName: tableName,
            entityId: op.entityId,
            cleanPayload: cleanPayload,
            transfer: mediaTransfer,
            errors: errors,
          );
          if (!mediaResult.success) {
            failure++;
            await repository.markSyncOperationFailed(
              op.id,
              'Falha no upload cifrado de mídia ($tableName/${op.entityId}); zero fallback plaintext.',
            );
            continue;
          }

          final expectedRevision = await checkpoint.getKnownRevision(
            entityType: tableName,
            entityId: op.entityId,
          );
          var sealedWrite = await recordSync.writeSealed(
            entityType: tableName,
            entityId: op.entityId,
            expectedRevision: expectedRevision,
            data: cleanPayload,
          );
          Map<String, dynamic>? mergedLocalToApply;
          var convergedWithRemote = false;

          if (!sealedWrite.result.success) {
            ({EncryptedRemoteRecord record, Map<String, dynamic> data})?
            remoteOpened;
            try {
              remoteOpened = await recordSync.readWithRecord(
                entityType: tableName,
                entityId: op.entityId,
                minimumRevision: expectedRevision,
              );
            } catch (e, st) {
              AppLogger.warning(
                'Falha ao ler registro remoto E2EE após colisão CAS ($tableName/${op.entityId}): $e',
                e,
                st,
              );
            }

            if (remoteOpened != null) {
              final remoteNormalized = SyncTimestamp.normalizeMapDates(
                normalizeRemotePayload(remoteOpened.data),
              );
              remoteNormalized['id'] ??= op.entityId;
              remoteNormalized['revision'] = remoteOpened.record.revision;

              final isRemoteTombstone =
                  remoteNormalized['_tombstone'] == true ||
                  remoteNormalized['deletedAt'] != null ||
                  remoteNormalized['deleted_at'] != null;

              if (!isRemoteTombstone) {
                Map<String, dynamic>? baseData;
                if (rawPayload.containsKey('_base') &&
                    rawPayload['_base'] is Map) {
                  baseData = SyncTimestamp.normalizeMapDates(
                    normalizeRemotePayload(
                      Map<String, dynamic>.from(rawPayload['_base'] as Map),
                    ),
                  );
                } else if (rawPayload.containsKey('baseData') &&
                    rawPayload['baseData'] is Map) {
                  baseData = SyncTimestamp.normalizeMapDates(
                    normalizeRemotePayload(
                      Map<String, dynamic>.from(rawPayload['baseData'] as Map),
                    ),
                  );
                }
                final autoMerge = SyncEngine.tryAutoMergeCollision(
                  table: tableName,
                  entityId: op.entityId,
                  localData: cleanPayload,
                  remoteData: remoteNormalized,
                  baseData: baseData,
                );
                if (!autoMerge.hasConflict) {
                  if (autoMerge.mergedMatchesRemote) {
                    if (mediaResult.newVersionId != null &&
                        mediaResult.bucket != null &&
                        mediaResult.mediaId != null) {
                      try {
                        await mediaTransfer.rollbackToVersion(
                          bucket: mediaResult.bucket!,
                          mediaId: mediaResult.mediaId!,
                          rejectedVersionId: mediaResult.newVersionId!,
                          previousVersionId: mediaResult.previousVersionId,
                        );
                      } catch (e, st) {
                        AppLogger.warning(
                          'Falha no rollback de mídia após convergência ($tableName/${op.entityId}): $e',
                          e,
                          st,
                        );
                      }
                    }
                    await db.transaction(() async {
                      await checkpoint.recordPushedEnvelope(
                        route: remoteOpened!.record.route,
                        revision: remoteOpened.record.revision,
                        envelope: remoteOpened.record.envelope,
                      );
                      final ack =
                          await (db.update(db.syncQueue)..where(
                                (t) =>
                                    t.id.equals(op.id) &
                                    t.payload.equals(op.payload) &
                                    t.status.isIn(['pending', 'in_progress']),
                              ))
                              .write(
                                const SyncQueueCompanion(
                                  status: drift.Value('synced'),
                                  lastError: drift.Value(null),
                                ),
                              );
                      if (ack == 0) {
                        throw StateError(
                          'A operação ${op.id} mudou durante convergência E2EE.',
                        );
                      }
                    });
                    convergedWithRemote = true;
                  } else {
                    final mergedPayload = SyncTimestamp.normalizeMapDates(
                      sanitizePayload(op.entityType, {
                        ...autoMerge.mergedData,
                        'revision': remoteOpened.record.revision + 1,
                        'updatedAt': DateTime.now().toUtc().toIso8601String(),
                      }),
                    );
                    final retryWrite = await recordSync.writeSealed(
                      entityType: tableName,
                      entityId: op.entityId,
                      expectedRevision: remoteOpened.record.revision,
                      data: mergedPayload,
                    );
                    if (retryWrite.result.success) {
                      sealedWrite = retryWrite;
                      mergedLocalToApply = mergedPayload;
                    }
                  }
                }
              }
            }

            if (convergedWithRemote) {
              success++;
              continue;
            }

            if (!sealedWrite.result.success) {
              // Em caso de conflito CAS irrecuperável no banco, descarta os blocos da nova versão
              // rejeitada sem afetar a versão previamente ativa (rollback seguro).
              if (mediaResult.newVersionId != null &&
                  mediaResult.bucket != null &&
                  mediaResult.mediaId != null) {
                try {
                  await mediaTransfer.rollbackToVersion(
                    bucket: mediaResult.bucket!,
                    mediaId: mediaResult.mediaId!,
                    rejectedVersionId: mediaResult.newVersionId!,
                    previousVersionId: mediaResult.previousVersionId,
                  );
                } catch (e, st) {
                  AppLogger.warning(
                    'Falha ao efetuar rollback de mídia rejeitada por CAS (${mediaResult.bucket}/${mediaResult.mediaId}): $e',
                    e,
                    st,
                  );
                }
              }

              conflicts++;
              _setStatus(SyncStatus.conflict);
              Map<String, dynamic>? remoteData;
              List<Map<String, dynamic>>? conflictDetails;
              if (remoteOpened != null) {
                remoteData = SyncTimestamp.normalizeMapDates(
                  normalizeRemotePayload(remoteOpened.data),
                );
                remoteData['id'] ??= op.entityId;
                remoteData['revision'] = remoteOpened.record.revision;
                final diff = SyncEngine.tryAutoMergeCollision(
                  table: tableName,
                  entityId: op.entityId,
                  localData: cleanPayload,
                  remoteData: remoteData,
                  baseData: rawPayload['_base'] is Map
                      ? normalizeRemotePayload(
                          Map<String, dynamic>.from(rawPayload['_base'] as Map),
                        )
                      : null,
                );
                if (diff.conflicts.isNotEmpty) {
                  conflictDetails = diff.conflicts
                      .map(
                        (c) => {
                          'field': c.fieldName,
                          'local': c.localValue,
                          'remote': c.remoteValue,
                        },
                      )
                      .toList();
                }
              }
              final err =
                  'Conflito CAS E2EE detectado em $tableName (${op.entityId}); revisão remota ${sealedWrite.result.revision ?? remoteOpened?.record.revision}.';
              errors.add(err);
              await repository.markSyncOperationConflict(
                op.id,
                err,
                remoteData: remoteData,
                conflicts: conflictDetails,
              );
              continue;
            }
          }

          // Commit CAS concluído no banco de dados com sucesso!
          if (mediaResult.newVersionId != null) {
            await _setActiveMediaVersion(
              tableName,
              op.entityId,
              mediaResult.newVersionId!,
            );
            // Expurgo seguro da versão obsoleta após confirmação do commit
            if (mediaResult.previousVersionId != null &&
                mediaResult.previousVersionId!.isNotEmpty &&
                mediaResult.previousVersionId != mediaResult.newVersionId &&
                mediaResult.bucket != null &&
                mediaResult.mediaId != null) {
              unawaited(
                mediaTransfer
                    .purgeObsoleteVersion(
                      bucket: mediaResult.bucket!,
                      mediaId: mediaResult.mediaId!,
                      versionId: mediaResult.previousVersionId!,
                    )
                    .catchError((e, st) {
                      AppLogger.debug(
                        'Falha ao expurgar versão obsoleta pós-commit: $e',
                        st,
                      );
                    }),
              );
            }
          }

          await db.transaction(() async {
            if (mergedLocalToApply != null) {
              await _updateLocalEntry(tableName, mergedLocalToApply);
            }
            await checkpoint.recordPushedEnvelope(
              route: sealedWrite.route,
              revision: sealedWrite.result.revision!,
              envelope: sealedWrite.envelope,
            );
            final ack =
                await (db.update(db.syncQueue)..where(
                      (t) =>
                          t.id.equals(op.id) &
                          t.payload.equals(op.payload) &
                          t.status.isIn(['pending', 'in_progress']),
                    ))
                    .write(
                      const SyncQueueCompanion(status: drift.Value('synced')),
                    );
            if (ack == 0) {
              throw StateError(
                'A operação ${op.id} mudou durante o envio E2EE e permanece pendente.',
              );
            }
          });
          success++;
        } else if (operation == 'DELETE') {
          final expectedRevision = await checkpoint.getKnownRevision(
            entityType: tableName,
            entityId: op.entityId,
          );
          final nowIso = DateTime.now().toUtc().toIso8601String();
          final tombstonePayload = <String, dynamic>{
            '_tombstone': true,
            'id': op.entityId,
            'deletedAt': cleanPayload['deletedAt'] ?? nowIso,
            'updatedAt': nowIso,
            'revision': expectedRevision + 1,
          };
          final sealedWrite = await recordSync.writeSealed(
            entityType: tableName,
            entityId: op.entityId,
            expectedRevision: expectedRevision,
            data: tombstonePayload,
          );
          if (!sealedWrite.result.success) {
            ({EncryptedRemoteRecord record, Map<String, dynamic> data})?
            remoteOpened;
            try {
              remoteOpened = await recordSync.readWithRecord(
                entityType: tableName,
                entityId: op.entityId,
                minimumRevision: expectedRevision,
              );
            } catch (e, st) {
              AppLogger.warning(
                'Falha ao ler registro remoto E2EE em exclusão CAS ($tableName/${op.entityId}): $e',
                e,
                st,
              );
            }

            final remoteAlreadyDeleted =
                remoteOpened == null ||
                remoteOpened.data['_tombstone'] == true ||
                remoteOpened.data['deletedAt'] != null ||
                remoteOpened.data['deleted_at'] != null;
            if (remoteAlreadyDeleted) {
              await db.transaction(() async {
                if (remoteOpened != null) {
                  await checkpoint.recordPushedEnvelope(
                    route: remoteOpened.record.route,
                    revision: remoteOpened.record.revision,
                    envelope: remoteOpened.record.envelope,
                  );
                }
                final ack =
                    await (db.update(db.syncQueue)..where(
                          (t) =>
                              t.id.equals(op.id) &
                              t.payload.equals(op.payload) &
                              t.status.isIn(['pending', 'in_progress']),
                        ))
                        .write(
                          const SyncQueueCompanion(
                            status: drift.Value('synced'),
                            lastError: drift.Value(null),
                          ),
                        );
                if (ack == 0) {
                  throw StateError(
                    'A operação DELETE ${op.id} mudou durante convergência.',
                  );
                }
              });
              success++;
              continue;
            }

            conflicts++;
            _setStatus(SyncStatus.conflict);
            final err =
                'Conflito CAS E2EE ao sincronizar exclusão de $tableName (${op.entityId}).';
            errors.add(err);
            await repository.markSyncOperationConflict(
              op.id,
              err,
              remoteData: Map<String, dynamic>.from(remoteOpened.data),
            );
            continue;
          }
          await db.transaction(() async {
            await checkpoint.recordPushedEnvelope(
              route: sealedWrite.route,
              revision: sealedWrite.result.revision!,
              envelope: sealedWrite.envelope,
            );
            final ack =
                await (db.update(db.syncQueue)..where(
                      (t) =>
                          t.id.equals(op.id) &
                          t.payload.equals(op.payload) &
                          t.status.isIn(['pending', 'in_progress']),
                    ))
                    .write(
                      const SyncQueueCompanion(status: drift.Value('synced')),
                    );
            if (ack == 0) {
              throw StateError(
                'A operação DELETE ${op.id} mudou durante o envio E2EE.',
              );
            }
          });
          success++;
        } else if (operation == 'HARD_DELETE') {
          conflicts++;
          final message =
              'Exclusão definitiva remota suspensa para proteger dados; requer revisão (${op.entityType}).';
          errors.add(message);
          await repository.markSyncOperationConflict(op.id, message);
        } else {
          failure++;
          final message = 'Operação de sincronização desconhecida: $operation';
          errors.add(message);
          await repository.markSyncOperationFailed(
            op.id,
            message,
            forceFailed: true,
          );
        }
      } catch (e, st) {
        AppLogger.warning(
          'Falha fail-closed no envio E2EE da operação ${op.id} (${op.entityType}); nenhum dado enviado em texto claro.',
          e,
          st,
        );
        failure++;
        final err = 'Erro E2EE na operação ${op.id} (${op.entityType}): $e';
        errors.add(err);
        await repository.markSyncOperationFailed(op.id, err);
      }
    }

    final remaining = await repository.getUnresolvedSyncOperations();
    if (remaining.any((op) => op.status == 'conflict') || conflicts > 0) {
      _setStatus(SyncStatus.conflict);
    } else if (failure > 0 ||
        errors.isNotEmpty ||
        remaining.any((op) => op.status == 'failed')) {
      _setStatus(SyncStatus.error);
    } else if (remaining.isNotEmpty || deferred > 0) {
      _setStatus(SyncStatus.savedLocally);
    } else {
      _setStatus(SyncStatus.synced);
    }
    if (remaining.isNotEmpty && errors.isEmpty) {
      errors.add('${remaining.length} operações ainda aguardam sincronização.');
    }

    try {
      await repository.pruneOldSyncedOperations();
    } catch (e, st) {
      AppLogger.debug(
        'Falha ao limpar operações sincronizadas antigas: $e',
        st,
      );
    }

    return SyncProcessResult(
      totalProcessed: pendingOps.length,
      successCount: success,
      failureCount: failure,
      conflictCount: conflicts,
      errors: errors,
      message:
          'Sincronização E2EE: $success enviados, $failure falhas, $conflicts conflitos, ${remaining.length} pendentes.',
    );
  }

  /// Reconcilia automaticamente conflitos falsos positivos ou mescláveis sem perda
  /// (ex: colisões de `INSERT` em `inbox_entries` por carimbos `retentionDate`
  /// ou exclusões já convergidas), inclusive filas presas de versões anteriores.
  Future<int> reconcileResolvableConflicts() =>
      _serializeSyncOperation(_reconcileResolvableConflictsInternal);

  Future<int> _reconcileResolvableConflictsInternal() async {
    final conflictOps =
        await (db.select(db.syncQueue)
              ..where((t) => t.status.equals('conflict'))
              ..orderBy([(t) => drift.OrderingTerm.asc(t.createdAt)]))
            .get();
    if (conflictOps.isEmpty) return 0;

    EncryptedRecordSync? recordSync;
    EncryptedRecordCheckpoint? checkpoint;
    if (!_legacyTestMode && isConfigured) {
      try {
        final client = clientOverride ?? Supabase.instance.client;
        final gate = await _evaluateSyncGate(client);
        if (gate.blockedResult == null && gate.ownerId != null) {
          recordSync = await e2eeService.getRecordSync(gate.ownerId!);
          checkpoint = await e2eeService.getCheckpoint(gate.ownerId!);
        }
      } catch (e, st) {
        AppLogger.debug(
          'Reconciliação automática operando somente com snapshot local _remote: $e',
          st,
        );
      }
    }

    var resolved = 0;
    for (final op in conflictOps) {
      try {
        final tableName = mapEntityToRemoteTable(op.entityType);
        final decodedRaw = jsonDecode(op.payload);
        if (decodedRaw is! Map<String, dynamic>) continue;
        final decoded = Map<String, dynamic>.from(decodedRaw);

        Map<String, dynamic>? remoteMap;
        ({EncryptedRemoteRecord record, Map<String, dynamic> data})?
        liveRemoteOpened;

        if (decoded['_remote'] is Map) {
          remoteMap = SyncTimestamp.normalizeMapDates(
            normalizeRemotePayload(
              Map<String, dynamic>.from(decoded['_remote'] as Map),
            ),
          );
          remoteMap['id'] ??= op.entityId;
        } else if (recordSync != null) {
          try {
            liveRemoteOpened = await recordSync.readWithRecord(
              entityType: tableName,
              entityId: op.entityId,
            );
            if (liveRemoteOpened != null) {
              remoteMap = SyncTimestamp.normalizeMapDates(
                normalizeRemotePayload(liveRemoteOpened.data),
              );
              remoteMap['id'] ??= op.entityId;
              remoteMap['revision'] = liveRemoteOpened.record.revision;
            }
          } catch (e, st) {
            AppLogger.debug(
              'Falha não-bloqueante ao buscar remoto na reconciliação de ${op.entityId}: $e',
              st,
            );
          }
        }

        if (remoteMap == null) continue;

        final opName = op.operation.toUpperCase();
        final isRemoteDeleted =
            remoteMap['_tombstone'] == true ||
            remoteMap['deletedAt'] != null ||
            remoteMap['deleted_at'] != null;

        if (opName == 'DELETE') {
          if (isRemoteDeleted) {
            await db.transaction(() async {
              if (liveRemoteOpened != null && checkpoint != null) {
                await checkpoint.recordPushedEnvelope(
                  route: liveRemoteOpened.record.route,
                  revision: liveRemoteOpened.record.revision,
                  envelope: liveRemoteOpened.record.envelope,
                );
              }
              await repository.markSyncOperationSuccess(op.id);
            });
            resolved++;
          }
          continue;
        }

        if (isRemoteDeleted || opName == 'HARD_DELETE') continue;

        final localMap = await _getLocalMap(tableName, op.entityId);
        if (localMap == null) continue;

        Map<String, dynamic>? baseData;
        if (decoded['_base'] is Map) {
          baseData = SyncTimestamp.normalizeMapDates(
            normalizeRemotePayload(
              Map<String, dynamic>.from(decoded['_base'] as Map),
            ),
          );
        }

        final autoMerge = SyncEngine.tryAutoMergeCollision(
          table: tableName,
          entityId: op.entityId,
          localData: localMap,
          remoteData: remoteMap,
          baseData: baseData,
        );
        if (autoMerge.hasConflict) continue;

        await db.transaction(() async {
          if (liveRemoteOpened != null && checkpoint != null) {
            await checkpoint.recordPushedEnvelope(
              route: liveRemoteOpened.record.route,
              revision: liveRemoteOpened.record.revision,
              envelope: liveRemoteOpened.record.envelope,
            );
          }
          if (autoMerge.mergedMatchesRemote) {
            await repository.markSyncOperationSuccess(op.id);
          } else {
            final remoteRev = (remoteMap!['revision'] as num?)?.toInt() ?? 1;
            final localRev = (localMap['revision'] as num?)?.toInt() ?? 1;
            final merged = Map<String, dynamic>.from(autoMerge.mergedData);
            merged['revision'] = max(remoteRev, localRev) + 1;
            merged['updatedAt'] = DateTime.now().toUtc().toIso8601String();
            await _updateLocalEntry(tableName, merged);
            final queued = Map<String, dynamic>.from(merged)
              ..['_base'] = remoteMap;
            await (db.update(
              db.syncQueue,
            )..where((t) => t.id.equals(op.id))).write(
              SyncQueueCompanion(
                operation: opName == 'INSERT'
                    ? const drift.Value('UPDATE')
                    : const drift.Value<String>.absent(),
                status: const drift.Value('pending'),
                attempts: const drift.Value(0),
                lastError: const drift.Value(null),
                lastAttemptAt: const drift.Value(null),
                payload: drift.Value(jsonEncode(queued)),
              ),
            );
          }
        });
        resolved++;
      } catch (e, st) {
        AppLogger.warning(
          'Erro ao tentar reconciliar conflito ${op.id}: $e',
          e,
          st,
        );
      }
    }

    if (resolved > 0) {
      final remainingConflicts = await (db.select(
        db.syncQueue,
      )..where((t) => t.status.equals('conflict'))).get();
      if (remainingConflicts.isEmpty) {
        _setStatus(SyncStatus.savedLocally);
      }
    }
    return resolved;
  }

  /// Resolve em lote todos os conflitos aceitando a versão da nuvem (Supabase).
  Future<({int resolved, int failed})> resolveAllConflictsAcceptRemote() async {
    final conflictOps =
        await (db.select(db.syncQueue)
              ..where((t) => t.status.equals('conflict'))
              ..orderBy([(t) => drift.OrderingTerm.asc(t.createdAt)]))
            .get();
    var resolved = 0;
    var failed = 0;
    for (final op in conflictOps) {
      final ok = await resolveConflictAcceptRemote(op.id);
      if (ok) {
        resolved++;
      } else {
        failed++;
      }
    }
    return (resolved: resolved, failed: failed);
  }

  /// Prepara em lote todos os conflitos mantendo a versão local e sincroniza em seguida.
  Future<int> resolveAllConflictsKeepLocal() async {
    final conflictOps =
        await (db.select(db.syncQueue)
              ..where((t) => t.status.equals('conflict'))
              ..orderBy([(t) => drift.OrderingTerm.asc(t.createdAt)]))
            .get();
    for (final op in conflictOps) {
      await repository.resolveSyncConflictKeepLocal(op.id);
    }
    return conflictOps.length;
  }

  void dispose() {
    unawaited(_realtimeNotifier.dispose());
    _statusController.close();
  }
}

/// Provider do serviço E2EE
final e2eeServiceProvider = Provider<E2eeService>((ref) {
  final repo = ref.watch(repositoryProvider);
  return E2eeService(db: repo.db);
});

/// Provider do serviço de sincronização do Supabase
final supabaseSyncServiceProvider = Provider<SupabaseSyncService>((ref) {
  final repo = ref.watch(repositoryProvider);
  final e2ee = ref.watch(e2eeServiceProvider);
  final service = SupabaseSyncService(
    db: repo.db,
    repository: repo,
    e2eeServiceOverride: e2ee,
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Stream provider do status reativo de sincronização
final syncStatusStreamProvider = StreamProvider<SyncStatus>((ref) {
  final syncService = ref.watch(supabaseSyncServiceProvider);
  return syncService.statusStream;
});
