import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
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
import 'gdrive_e2ee_media_bridge.dart';
import 'media_sync_preference_service.dart';
import 'realtime_sync_notifier.dart';
import 'supabase_keepalive_service.dart';
import 'supabase_media_migration_service.dart';
import 'supabase_sync_payload_codec.dart';
import 'synced_kv_bridge.dart';

part 'supabase_sync_local_store.dart';
part 'supabase_sync_legacy_media.dart';
part 'supabase_sync_conflict_reconciler.dart';
part 'supabase_sync_remote_applier.dart';
part 'supabase_sync_legacy_transport.dart';
part 'supabase_sync_e2ee_media.dart';
part 'supabase_sync_e2ee_transport.dart';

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

abstract class _SupabaseSyncServiceBase {
  AppDatabase get db;
  AppRepository get repository;
  String get supabaseUrl;
  String get supabaseAnonKey;
  SupabaseClient? get clientOverride;
  Future<String> Function()? get documentsDirectoryProvider;
  bool get strictStorageAuth;
  E2eeService get e2eeService;
  GdriveE2eeMediaBridge get gdriveMediaBridge;
  bool get hasCustomDriveBridge;
  String? get lastMediaTransferError;
  set lastMediaTransferError(String? value);
  bool get allowLegacySyncForTesting;
  bool get allowEncryptedSyncForTesting;
  String? get authenticatedOwnerOverrideForTesting;
  bool get _legacyTestMode;
  bool get isConfigured;
  SyncStatus get _currentStatus;
  RealtimeSyncNotifier get realtimeNotifier;
  Future<void> Function(Set<String> appliedTables)? get onRemoteTablesApplied;

  Future<({String? ownerId, SyncProcessResult? blockedResult})>
  _evaluateSyncGate(SupabaseClient? client);
  Future<int> flushPendingDriveUploads({
    String? ownerIdOverride,
    bool interactive = false,
  });
  SyncProcessResult _blockedUntilEncryption();
  void _setStatus(SyncStatus status);
  Future<T> _serializeSyncOperation<T>(Future<T> Function() operation);
  Future<SyncProcessResult> sync();

  Future<void> _insertLocalEntry(String table, Map<String, dynamic> raw);
  Future<void> _updateLocalEntry(String table, Map<String, dynamic> raw);
  Future<void> _softDeleteLocalEntry(
    String table,
    String id,
    dynamic deletedAtVal,
  );
  Future<Map<String, dynamic>?> _getLocalMap(String table, String id);
  Future<Map<String, dynamic>?> _getRawLocalMap(String table, String id);

  Future<String> _resolveBaseDocsDir();
  Future<bool> _uploadVoiceNoteAudio(
    String id,
    SupabaseClient client,
    List<String> errors,
  );
  Future<bool> _uploadTicunaAudio(
    String id,
    String entityType,
    Map<String, dynamic> cleanPayload,
    SupabaseClient client,
    List<String> errors,
  );
  Future<bool> _downloadTicunaAudio(
    String id,
    String table,
    SupabaseClient client,
  );
  Future<bool> _downloadVoiceNoteAudio(String id, SupabaseClient client);
  Future<bool> _uploadKnowledgeDocument(
    String id,
    SupabaseClient client,
    List<String> errors,
  );
  Future<bool> _downloadKnowledgeDocument(String id, SupabaseClient client);
  Future<bool> _uploadPersonPhoto(
    String id,
    Map<String, dynamic> remotePayload,
    SupabaseClient client,
    List<String> errors,
  );
  Future<bool> _downloadPersonPhoto(String id, SupabaseClient client);
  Future<int> retryPendingMediaDownloads();

  Future<void> _coalescePendingChanges();
  Future<bool> resolveConflictAcceptRemote(String syncQueueId);
  bool _hasConcurrentRemoteDivergence({
    required int remoteRev,
    required int localRev,
    required int? baseRev,
    required DateTime? remoteUpdated,
    required DateTime? localUpdated,
    required Map<String, dynamic> localData,
    required Map<String, dynamic> remoteData,
  });

  Future<bool> _applyRemoteRecord({
    required String table,
    required Map<String, dynamic> remoteRecord,
    required SupabaseClient? client,
    required List<String> errors,
  });

  Future<SyncProcessResult> fetchRemoteChanges();
  Future<SyncProcessResult> processQueue();

  Future<EncryptedMediaTransfer?> _getEncryptedMediaTransfer(
    SupabaseClient client,
    String ownerId,
  );
  Future<void> _setActiveMediaVersion(
    String tableName,
    String entityId,
    String versionId,
  );
  Future<EncryptedMediaUploadResult> _uploadEncryptedMediaIfApplicable({
    required String tableName,
    required String entityId,
    required Map<String, dynamic> cleanPayload,
    required EncryptedMediaTransfer transfer,
    required List<String> errors,
  });
  Future<void> _markPendingMediaDownload(String tableName, String entityId);
  Future<bool> _downloadEncryptedMediaForTable({
    required String tableName,
    required String entityId,
    required EncryptedMediaTransfer? transfer,
  });

  Future<SyncProcessResult> _fetchRemoteChangesE2ee(
    SupabaseClient client,
    String ownerId,
  );
  Future<SyncProcessResult> _processQueueE2ee(
    SupabaseClient client,
    String ownerId,
  );
}

class SupabaseSyncService extends _SupabaseSyncServiceBase
    with
        _SupabaseSyncLocalStore,
        _SupabaseSyncLegacyMedia,
        _SupabaseSyncConflictReconciler,
        _SupabaseSyncRemoteApplier,
        _SupabaseSyncLegacyTransport,
        _SupabaseSyncE2eeMedia,
        _SupabaseSyncE2eeTransport {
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

  @override
  final AppDatabase db;
  @override
  final AppRepository repository;
  @override
  final String supabaseUrl;
  @override
  final String supabaseAnonKey;
  @override
  final SupabaseClient? clientOverride;
  @override
  final Future<String> Function()? documentsDirectoryProvider;
  @override
  final bool strictStorageAuth;

  final StreamController<SyncStatus> _statusController =
      StreamController<SyncStatus>.broadcast();
  @override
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
    'app_languages',
    'ticuna_tags',
    'student_manual_order',
    'external_calendar_events',
    'calendar_event_links',
    'email_remote_actions',
    'synced_kv_entries',
  ];

  /// Hook invocado após aplicação de tabelas remotas via E2EE (ex.: relay de ações).
  @override
  Future<void> Function(Set<String> appliedTables)? onRemoteTablesApplied;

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
    GdriveE2eeMediaBridge? gdriveMediaBridgeOverride,
  }) : e2eeService =
           e2eeServiceOverride ?? E2eeService(client: clientOverride, db: db),
       gdriveMediaBridge =
           gdriveMediaBridgeOverride ?? const GdriveE2eeMediaBridge(),
       _hasCustomDriveBridge = gdriveMediaBridgeOverride != null;

  /// Serviço de criptografia de ponta a ponta (E2EE)
  @override
  final E2eeService e2eeService;

  @override
  final GdriveE2eeMediaBridge gdriveMediaBridge;

  final bool _hasCustomDriveBridge;

  @override
  bool get hasCustomDriveBridge => _hasCustomDriveBridge;

  @override
  String? lastMediaTransferError;

  /// Apenas testes legados com cliente simulado; nunca habilita transferência em release.
  @visibleForTesting
  @override
  final bool allowLegacySyncForTesting;

  /// Apenas testes automatizados do motor E2EE completo; nunca habilita produção em release.
  @visibleForTesting
  @override
  final bool allowEncryptedSyncForTesting;

  /// Apenas testes automatizados sem sessão JWT real do Supabase Auth.
  @visibleForTesting
  @override
  final String? authenticatedOwnerOverrideForTesting;

  @override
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
  @override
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

    final keyStatus = await e2eeService.probeKeyStatus(
      ownerDecision.activeUserId!,
    );
    if (keyStatus == E2eeKeyStatus.transientError) {
      _setStatus(SyncStatus.savedLocally);
      const transientMsg =
          'Armazenamento seguro (Keychain/Keystore) momentaneamente ocupado ao retomar o app. Tentaremos novamente em instantes sem exigir as 24 palavras.';
      return (
        ownerId: null,
        blockedResult: const SyncProcessResult(
          totalProcessed: 0,
          successCount: 0,
          failureCount: 0,
          conflictCount: 0,
          errors: [transientMsg],
          message: transientMsg,
        ),
      );
    }
    if (keyStatus != E2eeKeyStatus.installed) {
      if (keyStatus == E2eeKeyStatus.webPinLocked ||
          await e2eeService.isWebPinLocked(ownerDecision.activeUserId!)) {
        _setStatus(SyncStatus.savedLocally);
        const pinLockedMsg =
            'Cofre protegido por PIN legado neste navegador. Desbloqueie uma última vez nas Configurações ou toque no ícone de nuvem para manter acesso automático via Supabase.';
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

  @override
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

  @override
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

  @override
  void _setStatus(SyncStatus status) {
    _currentStatus = status;
    if (!_statusController.isClosed) {
      _statusController.add(status);
    }
  }

  static String snakeToCamel(String s) =>
      SupabaseSyncPayloadCodec.snakeToCamel(s);

  static String camelToSnake(String s) =>
      SupabaseSyncPayloadCodec.camelToSnake(s);

  static Map<String, dynamic> sanitizePayload(
    String entityType,
    Map<String, dynamic> payload,
  ) => SupabaseSyncPayloadCodec.sanitizePayload(entityType, payload);

  static Map<String, dynamic> toRemotePayload(
    String entityType,
    Map<String, dynamic> localPayload,
  ) => SupabaseSyncPayloadCodec.toRemotePayload(entityType, localPayload);

  static Map<String, dynamic> normalizeRemotePayload(
    Map<String, dynamic> remote,
  ) => SupabaseSyncPayloadCodec.normalizeRemotePayload(remote);

  static String mapEntityToRemoteTable(String entityType) =>
      SupabaseSyncPayloadCodec.mapEntityToRemoteTable(entityType);

  /// Realiza o ciclo completo de sincronização bidirecional:
  /// 1. Busca e mescla alterações remotas (pull)
  /// 2. Executa backfill E2EE inicial de registros locais pré-existentes (uma vez por conta)
  /// 3. Envia mutações locais pendentes somente se o pull for bem-sucedido
  final RealtimeSyncNotifier _realtimeNotifier = RealtimeSyncNotifier();
  @override
  RealtimeSyncNotifier get realtimeNotifier => _realtimeNotifier;

  Future<SyncProcessResult>? _activeSync;
  Future<void> _operationsTail = Future<void>.value();

  // Pull e push não podem alterar a mesma fila simultaneamente, inclusive
  // quando acionados diretamente pela interface além do ciclo automático.
  @override
  Future<T> _serializeSyncOperation<T>(Future<T> Function() operation) {
    final result = _operationsTail.then((_) => operation());
    _operationsTail = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return result;
  }

  /// Renova proativamente a sessão JWT do Supabase após retorno de segundo plano
  /// (especialmente iPad/iOS após horas minimizado) antes de executar pull/push E2EE.
  Future<bool> ensureFreshSession([SupabaseClient? clientArg]) async {
    if (clientOverride != null) return true;
    SupabaseClient? client = clientArg;
    if (client == null && isInitialized) {
      try {
        client = Supabase.instance.client;
      } catch (_) {
        return false;
      }
    }
    if (client == null) return false;
    final session = client.auth.currentSession;
    if (session == null) return false;
    if (!session.isExpired) return true;
    try {
      await client.auth.refreshSession().timeout(const Duration(seconds: 8));
      return client.auth.currentSession != null;
    } on AuthException catch (e, st) {
      AppLogger.warning(
        'Sessão Supabase expirada ao retomar; aguardando reconexão ou login: ${e.message}',
        e,
        st,
      );
      return false;
    } catch (e, st) {
      AppLogger.debug(
        'Não foi possível renovar JWT no momento da retomada (seguindo offline-first): $e',
        st,
      );
      return false;
    }
  }

  /// Inicia inscrição Realtime opaca (Broadcast + `encrypted_records`) quando o gate E2EE permite.
  Future<void> ensureRealtimeStarted({
    required void Function() onRemoteActivity,
    bool forceReconnect = false,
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
    await ensureFreshSession(client);
    final gate = await _evaluateSyncGate(client);
    if (gate.blockedResult != null || gate.ownerId == null) return;
    await _realtimeNotifier.start(
      client: client,
      ownerId: gate.ownerId!,
      onRemoteActivity: onRemoteActivity,
      forceReconnect: forceReconnect,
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

  @override
  Future<SyncProcessResult> sync() {
    return _activeSync ??= _runSync().whenComplete(() => _activeSync = null);
  }

  Future<SyncProcessResult> _runSync() async {
    if (clientOverride == null && isInitialized) {
      await ensureFreshSession();
    }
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
        await SyncedKvBridge.snapshotSyncableKvToSyncedTable(db);
      } catch (e, st) {
        AppLogger.warning(
          'Falha não-bloqueante ao espelhar chaves KV sincronizáveis E2EE',
          e,
          st,
        );
      }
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
    if (!_legacyTestMode &&
        isConfigured &&
        pullResult.errors.isEmpty &&
        pushResult.errors.isEmpty) {
      try {
        await SupabaseKeepaliveService.recordConfirmedActivity(
          db,
          method: 'sync',
        );
      } catch (e, st) {
        AppLogger.debug(
          'Falha não-bloqueante ao registrar atividade keep-alive pós-sync: $e',
          st,
        );
      }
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

  /// Baixa e decifra sob demanda mídia E2EE (preferindo Google Drive appDataFolder
  /// e mantendo fallback para legado Supabase Storage), gravando no disco/Web cache local.
  Future<bool> downloadEncryptedMediaOnDemand({
    required String tableName,
    required String entityId,
    String? ownerIdOverride,
    bool interactive = true,
  }) async {
    lastMediaTransferError = null;
    SupabaseClient? client = clientOverride;
    if (client == null && isInitialized) {
      client = Supabase.instance.client;
    }
    final ownerId =
        (ownerIdOverride?.trim().isNotEmpty == true
            ? ownerIdOverride!.trim()
            : null) ??
        _resolveAuthenticatedUserId(client) ??
        await SyncOwnerGuard.getBoundOwnerId(db);
    if (ownerId == null || ownerId.isEmpty) {
      lastMediaTransferError = 'Conta Supabase não conectada neste dispositivo para baixar o arquivo.';
      return false;
    }
    final key = await e2eeService.getKey(ownerId);
    if (key == null) {
      lastMediaTransferError = 'Chave E2EE ausente neste dispositivo. Restaure sua frase-chave nas Configurações.';
      return false;
    }
    final localPending = await GdriveE2eeMediaBridge.isPendingDriveUpload(
      db,
      tableName,
      entityId,
    );
    if (localPending) {
      lastMediaTransferError =
          'Este arquivo está pendente de envio ao Google Drive neste próprio aparelho ($tableName/$entityId), mas a cópia local não pôde ser lida para envio. Use "Reanexar" no documento para restaurar e sincronizar.';
    }
    // Se o ponteiro do Drive ainda não estiver salvo localmente (ex.: revisão
    // ignorada pelo cursor ou upload concluído após o último sync), consulta o
    // registro cifrado mais recente antes de tentar baixar.
    final existingRef = await GdriveE2eeMediaBridge.loadReference(
      db,
      tableName,
      entityId,
    );
    if (existingRef == null && client != null) {
      try {
        final recordSync = await e2eeService.getRecordSync(ownerId);
        if (recordSync != null) {
          final remoteOpened = await recordSync.readWithRecord(
            entityType: tableName,
            entityId: entityId,
          );
          if (remoteOpened != null) {
            final storage =
                (remoteOpened.data['e2ee_media_storage'] ??
                        remoteOpened.data['e2eeMediaStorage'])
                    ?.toString();
            if (storage == 'pending_drive_upload' && !localPending) {
              lastMediaTransferError = 'O registro no servidor ainda está marcado como pendente de envio ao Google Drive (pending_drive_upload).';
            }
            await GdriveE2eeMediaBridge.saveReferenceFromRemotePayload(
              db,
              tableName: tableName,
              entityId: entityId,
              remoteRecord: remoteOpened.data,
            );
          }
        }
      } catch (e, st) {
        AppLogger.debug(
          'Falha não-bloqueante ao atualizar metadados remotos antes do download ($tableName/$entityId): $e',
          st,
        );
      }
    }
    final transfer = client != null
        ? await _getEncryptedMediaTransfer(client, ownerId)
        : null;
    return _downloadEncryptedMediaWithVault(
      tableName: tableName,
      entityId: entityId,
      transfer: transfer,
      key: key,
      ownerId: ownerId,
      interactiveDrive: interactive,
    );
  }

  /// Tenta enviar mídias criadas offline (`pending_drive_upload_v1|...`) agora
  /// para o Google Drive cifrado e enfileira atualização leve de ponteiro no Supabase.
  @override
  Future<int> flushPendingDriveUploads({
    String? ownerIdOverride,
    bool interactive = false,
  }) async {
    final pending = await GdriveE2eeMediaBridge.listPendingDriveUploads(db);
    if (pending.isEmpty) return 0;

    SupabaseClient? client = clientOverride;
    if (client == null && isInitialized) {
      client = Supabase.instance.client;
    }
    final ownerId =
        (ownerIdOverride?.trim().isNotEmpty == true
            ? ownerIdOverride!.trim()
            : null) ??
        _resolveAuthenticatedUserId(client) ??
        await SyncOwnerGuard.getBoundOwnerId(db);
    if (ownerId == null || ownerId.isEmpty) {
      lastMediaTransferError = 'Conta Supabase não conectada neste aparelho para reenviar pendências ao Google Drive.';
      return 0;
    }
    final key = await e2eeService.getKey(ownerId);
    if (key == null) {
      lastMediaTransferError = 'Chave E2EE ausente neste aparelho para reenviar pendências ao Google Drive.';
      return 0;
    }

    final primaryEmail =
        await GdriveE2eeMediaBridge.resolvePrimaryEmailIfConfigured(db);
    if (primaryEmail == null && !hasCustomDriveBridge) {
      lastMediaTransferError = 'Conta Google Padrão não conectada neste aparelho para reenviar pendências ao Google Drive.';
      return 0;
    }

    var flushed = 0;
    for (final item in pending) {
      final rowMap = await _getLocalMap(item.tableName, item.entityId);
      if (rowMap == null) {
        await GdriveE2eeMediaBridge.clearPendingDriveUpload(
          db,
          item.tableName,
          item.entityId,
        );
        continue;
      }
      final cleanPayload = SupabaseSyncPayloadCodec.normalizeRemotePayload(
        SupabaseSyncPayloadCodec.sanitizePayload(item.tableName, rowMap),
      );
      final mediaInfo = await _readLocalBytesForTable(
        item.tableName,
        item.entityId,
      );
      if (mediaInfo == null) {
        // Auto-cura: se o blob já estiver no Drive, apenas restaura o ponteiro e limpa a pendência.
        final bucket = item.tableName == 'knowledge_documents'
            ? 'knowledge_vault'
            : (item.tableName == 'ticuna_words' ||
                      item.tableName == 'ticuna_phrases'
                  ? 'ticuna_audio'
                  : item.tableName);
        final mediaId =
            (item.tableName == 'ticuna_words' ||
                item.tableName == 'ticuna_phrases')
            ? '${item.tableName}_${item.entityId}'
            : item.entityId;
        try {
          final existingDrive = await gdriveMediaBridge
              .findLatestMediaReference(
                db: db,
                tableName: item.tableName,
                entityId: item.entityId,
                bucket: bucket,
                mediaId: mediaId,
                ownerEmailHint: primaryEmail,
                interactive: interactive,
              );
          if (existingDrive != null && existingDrive.fileId.isNotEmpty) {
            final pointerUri =
                'gdrive://${existingDrive.bucket}/${existingDrive.mediaId}';
            if (item.tableName == 'knowledge_documents') {
              cleanPayload['filePath'] = pointerUri;
            } else if (item.tableName == 'ticuna_words' ||
                item.tableName == 'ticuna_phrases') {
              cleanPayload['audio_path'] = pointerUri;
              cleanPayload['audioPath'] = pointerUri;
            } else if (item.tableName == 'person_photos') {
              cleanPayload['filePath'] = pointerUri;
              cleanPayload['imageData'] = '';
            }
            cleanPayload['e2ee_media_storage'] = 'gdrive_appdata';
            cleanPayload['e2ee_drive_file_id'] = existingDrive.fileId;
            cleanPayload['e2ee_drive_owner_email'] = existingDrive.ownerEmail;
            cleanPayload['e2ee_media_sha256'] = existingDrive.sha256;
            cleanPayload['e2ee_media_bytes'] = existingDrive.sizeBytes;
            cleanPayload['e2ee_media_bucket'] = existingDrive.bucket;
            cleanPayload['e2ee_media_id'] = existingDrive.mediaId;
            cleanPayload.remove('e2ee_media_version');
            final existingFailed =
                await (db.select(db.syncQueue)..where(
                      (t) =>
                          t.entityType.equals(item.tableName) &
                          t.entityId.equals(item.entityId) &
                          (t.status.equals('failed') |
                              t.status.equals('pending')),
                    ))
                    .get();
            if (existingFailed.isNotEmpty) {
              final primaryOp = existingFailed.first;
              await (db.update(
                db.syncQueue,
              )..where((t) => t.id.equals(primaryOp.id))).write(
                SyncQueueCompanion(
                  payload: drift.Value(jsonEncode(cleanPayload)),
                  status: const drift.Value('pending'),
                  attempts: const drift.Value(0),
                  lastError: const drift.Value(null),
                  lastAttemptAt: const drift.Value(null),
                ),
              );
              for (var i = 1; i < existingFailed.length; i++) {
                await (db.delete(
                  db.syncQueue,
                )..where((t) => t.id.equals(existingFailed[i].id))).go();
              }
            } else {
              await repository.recordSyncOperation(
                entityType: item.tableName,
                entityId: item.entityId,
                operation: 'UPDATE',
                payload: cleanPayload,
              );
            }
            await GdriveE2eeMediaBridge.clearPendingDriveUpload(
              db,
              item.tableName,
              item.entityId,
            );
            flushed++;
            continue;
          }
        } catch (e, st) {
          AppLogger.warning(
            'Falha ao consultar Google Drive para pendência sem cópia local (${item.tableName}/${item.entityId})',
            e,
            st,
          );
        }
        lastMediaTransferError =
            'Pendência "${item.tableName}/${item.entityId}" sem cópia local neste aparelho e não encontrada no Google Drive. Use "Reanexar" no documento.';
        continue;
      }
      try {
        final ref = await gdriveMediaBridge.uploadEncryptedMedia(
          db: db,
          key: key,
          owner: ownerId,
          tableName: item.tableName,
          entityId: item.entityId,
          bucket: mediaInfo.bucket,
          mediaId: mediaInfo.mediaId,
          plaintextBytes: mediaInfo.bytes,
          ownerEmailHint: primaryEmail,
          interactive: interactive,
        );
        final pointerUri = 'gdrive://${mediaInfo.bucket}/${mediaInfo.mediaId}';
        if (item.tableName == 'knowledge_documents') {
          cleanPayload['filePath'] = pointerUri;
        } else if (item.tableName == 'ticuna_words' ||
            item.tableName == 'ticuna_phrases') {
          cleanPayload['audio_path'] = pointerUri;
          cleanPayload['audioPath'] = pointerUri;
        } else if (item.tableName == 'person_photos') {
          cleanPayload['filePath'] = pointerUri;
          cleanPayload['imageData'] = '';
        }
        cleanPayload['e2ee_media_storage'] = 'gdrive_appdata';
        cleanPayload['e2ee_drive_file_id'] = ref.fileId;
        cleanPayload['e2ee_drive_owner_email'] = ref.ownerEmail;
        cleanPayload['e2ee_media_sha256'] = ref.sha256;
        cleanPayload['e2ee_media_bytes'] = ref.sizeBytes;
        cleanPayload['e2ee_media_bucket'] = mediaInfo.bucket;
        cleanPayload['e2ee_media_id'] = mediaInfo.mediaId;
        cleanPayload.remove('e2ee_media_version');
        final existingFailed =
            await (db.select(db.syncQueue)..where(
                  (t) =>
                      t.entityType.equals(item.tableName) &
                      t.entityId.equals(item.entityId) &
                      (t.status.equals('failed') | t.status.equals('pending')),
                ))
                .get();
        if (existingFailed.isNotEmpty) {
          final primaryOp = existingFailed.first;
          await (db.update(
            db.syncQueue,
          )..where((t) => t.id.equals(primaryOp.id))).write(
            SyncQueueCompanion(
              payload: drift.Value(jsonEncode(cleanPayload)),
              status: const drift.Value('pending'),
              attempts: const drift.Value(0),
              lastError: const drift.Value(null),
              lastAttemptAt: const drift.Value(null),
            ),
          );
          for (var i = 1; i < existingFailed.length; i++) {
            await (db.delete(
              db.syncQueue,
            )..where((t) => t.id.equals(existingFailed[i].id))).go();
          }
        } else {
          await repository.recordSyncOperation(
            entityType: item.tableName,
            entityId: item.entityId,
            operation: 'UPDATE',
            payload: cleanPayload,
          );
        }
        flushed++;
      } catch (e, st) {
        lastMediaTransferError =
            'Falha ao enviar "${item.tableName}/${item.entityId}" ao Google Drive: $e';
        AppLogger.warning(
          'Ainda não foi possível reenviar mídia pendente ${item.tableName}/${item.entityId} para o Drive',
          e,
          st,
        );
      }
    }
    return flushed;
  }

  Future<({String bucket, String mediaId, Uint8List bytes})?>
  _readLocalBytesForTable(String tableName, String entityId) async {
    switch (tableName) {
      case 'voice_notes':
        final vn = await (db.select(
          db.voiceNotes,
        )..where((t) => t.id.equals(entityId))).getSingleOrNull();
        final path = vn?.audioFilePath ?? '';
        if (path.isEmpty) return null;
        final bytes = await readMediaBytes(path);
        if (bytes == null || bytes.isEmpty) return null;
        return (bucket: 'voice_notes', mediaId: entityId, bytes: bytes);
      case 'knowledge_documents':
        final doc = await (db.select(
          db.knowledgeDocuments,
        )..where((t) => t.id.equals(entityId))).getSingleOrNull();
        if (doc == null) return null;
        final bytes = await _readKnowledgeDocumentLocalBytes(doc);
        if (bytes == null || bytes.isEmpty) return null;
        return (bucket: 'knowledge_vault', mediaId: entityId, bytes: bytes);
      case 'person_photos':
        final photo = await (db.select(
          db.personPhotos,
        )..where((t) => t.id.equals(entityId))).getSingleOrNull();
        if (photo == null) return null;
        Uint8List? bytes;
        final fp = photo.filePath;
        if (fp != null &&
            fp.isNotEmpty &&
            !fp.startsWith('http') &&
            !fp.startsWith('e2ee://') &&
            !fp.startsWith('gdrive://')) {
          bytes = await readMediaBytes(fp);
        }
        if ((bytes == null || bytes.isEmpty) &&
            photo.imageData.startsWith('data:image/')) {
          final comma = photo.imageData.indexOf(',');
          if (comma != -1) {
            bytes = Uint8List.fromList(
              base64Decode(photo.imageData.substring(comma + 1)),
            );
          }
        }
        if (bytes == null || bytes.isEmpty) return null;
        return (bucket: 'person_photos', mediaId: entityId, bytes: bytes);
      case 'ticuna_words':
      case 'ticuna_phrases':
        final rowMap = await _getRawLocalMap(tableName, entityId);
        final audioPath =
            rowMap?['audio_path']?.toString() ??
            rowMap?['audioPath']?.toString() ??
            '';
        if (audioPath.isEmpty ||
            audioPath.startsWith('http') ||
            audioPath.startsWith('e2ee://') ||
            audioPath.startsWith('gdrive://')) {
          return null;
        }
        final bytes = await readMediaBytes(audioPath);
        if (bytes == null || bytes.isEmpty) return null;
        return (
          bucket: 'ticuna_audio',
          mediaId: '${tableName}_$entityId',
          bytes: bytes,
        );
      case 'inbox_entries':
        final rowMap = await _getRawLocalMap(tableName, entityId);
        if (rowMap == null) return null;
        final offloadBytes = Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'metadata': rowMap['metadata'],
              'attachments': rowMap['attachments'],
            }),
          ),
        );
        if (offloadBytes.isEmpty) return null;
        return (
          bucket: 'knowledge_vault',
          mediaId: 'inbox_meta_$entityId',
          bytes: offloadBytes,
        );
      default:
        return null;
    }
  }

  /// Migra mídias legadas presentes no Supabase Storage para o Google Drive cifrado
  /// da Conta Padrão com verificação SHA-256 antes de remover os blobs antigos.
  Future<MediaMigrationReport> migrateLegacySupabaseMediaToDrive({
    String? ownerIdOverride,
    void Function(int current, int total, String label)? onProgress,
  }) async {
    SupabaseClient? client = clientOverride;
    if (client == null && isInitialized) {
      client = Supabase.instance.client;
    }
    final ownerId =
        (ownerIdOverride?.trim().isNotEmpty == true
            ? ownerIdOverride!.trim()
            : null) ??
        _resolveAuthenticatedUserId(client) ??
        await SyncOwnerGuard.getBoundOwnerId(db);
    if (ownerId == null || ownerId.isEmpty) {
      return const MediaMigrationReport(
        totalCandidates: 0,
        migratedCount: 0,
        supabaseDeletedCount: 0,
        skippedCount: 0,
        failures: [
          MediaMigrationFailure(
            tableName: 'auth',
            entityId: 'supabase',
            error: 'Conecte sua conta Supabase antes de migrar arquivos.',
          ),
        ],
      );
    }
    final transfer = client != null
        ? await _getEncryptedMediaTransfer(client, ownerId)
        : null;
    return const SupabaseMediaMigrationService().migrateLegacyMediaToDrive(
      db: db,
      repository: repository,
      e2eeService: e2eeService,
      ownerId: ownerId,
      legacyTransfer: transfer,
      loadLocalMap: _getLocalMap,
      gdriveBridge: gdriveMediaBridge,
      onProgress: onProgress,
    );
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
