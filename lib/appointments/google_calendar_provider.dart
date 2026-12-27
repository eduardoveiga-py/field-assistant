import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/calendar/v3.dart' as gcal;
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../core/google_master_account_service.dart';
import '../core/google_sign_in_initializer.dart';
import '../database/app_database.dart';
import '../database/repository.dart';
import '../inbox/oauth_token_store.dart';
import 'calendar_provider.dart';

enum ExternalEventDeleteOutcome {
  deletedRemotely,
  hiddenReadOnlyOrLocal,
  queuedForRelay,
  failed,
}

class ExternalEventDeleteResult {
  final bool removed;
  final ExternalEventDeleteOutcome outcome;
  final bool wasReadOnlyRemote;
  final String? calendarId;
  final String? message;

  const ExternalEventDeleteResult({
    required this.removed,
    required this.outcome,
    this.wasReadOnlyRemote = false,
    this.calendarId,
    this.message,
  });
}

class _AuthenticatedClient extends http.BaseClient {
  final Map<String, String> _headers;
  final http.Client _client;
  final bool _ownsClient;

  _AuthenticatedClient(this._headers, {http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers.addAll(_headers);
    return _client.send(request);
  }

  @override
  void close() {
    if (_ownsClient) {
      _client.close();
    }
    super.close();
  }
}

class GoogleCalendarProvider implements CalendarProvider {
  final GoogleSignIn _googleSignIn;
  final FlutterSecureStorage _secureStorage;
  final OAuthTokenStore _tokenStore;
  final http.Client? _httpClientOverride;
  final AppDatabase? _db;
  final Uuid _uuid = const Uuid();
  static const String defaultWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
    defaultValue: '',
  );
  static const String defaultIosClientId = String.fromEnvironment(
    'GOOGLE_IOS_CLIENT_ID',
    defaultValue: '',
  );
  static const String _calendarScope =
      'https://www.googleapis.com/auth/calendar.events';
  static const String _calendarReadonlyScope =
      'https://www.googleapis.com/auth/calendar.readonly';
  static const String _emailScope =
      'https://www.googleapis.com/auth/userinfo.email';
  static const String _keySelectedCalendarId = 'google_calendar_selected_id';
  static const String _keyConnectedEmail = 'google_calendar_connected_email';
  static const String _keyAccountEmail = 'google_calendar_account_email';
  static const String _keyCalendarOAuthTokens = 'google_calendar_oauth_tokens';
  static const String _keyUserExplicitlyConnected =
      'google_calendar_explicitly_connected';
  static const String _keySyncTokenPrefix = 'google_calendar_synctoken_';
  static const String _keyReadOnlyCalendarIds = 'google_readonly_calendar_ids';

  /// IDs de calendários marcados como somente leitura (ex.: feriados públicos).
  Future<Set<String>> getReadOnlyCalendarIds() async {
    try {
      final raw = await _secureStorage.read(key: _keyReadOnlyCalendarIds);
      if (raw == null || raw.trim().isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<String>().toSet();
      }
      return {};
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao ler IDs de calendários somente leitura',
        e,
        st,
      );
      return {};
    }
  }

  Future<void> setReadOnlyCalendarIds(Set<String> ids) async {
    final previous = await getReadOnlyCalendarIds();
    await _secureStorage.write(
      key: _keyReadOnlyCalendarIds,
      value: jsonEncode(ids.toList()),
    );
    for (final id in previous.difference(ids)) {
      await _secureStorage.delete(key: '$_keySyncTokenPrefix$id');
    }
  }

  GoogleSignInAccount? _currentUser;
  Map<String, String>? _webAuthHeaders;
  String? _webUserEmail;
  String? lastError;
  bool _initialized = false;

  GoogleCalendarProvider({
    GoogleSignIn? googleSignIn,
    FlutterSecureStorage? secureStorage,
    OAuthTokenStore? tokenStore,
    this._db,
    @visibleForTesting http.Client? httpClient,
  }) : _googleSignIn = googleSignIn ?? GoogleSignIn.instance,
       _secureStorage = secureStorage ?? const FlutterSecureStorage(),
       _httpClientOverride = httpClient,
       _tokenStore =
           tokenStore ??
           OAuthTokenStore(
             secureStorage: secureStorage ?? const FlutterSecureStorage(),
           );

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    try {
      if (kIsWeb) {
        if (defaultWebClientId.trim().isEmpty) {
          lastError = 'Google Calendar na Web requer GOOGLE_WEB_CLIENT_ID configurado via --dart-define.';
          _initialized = true;
          return;
        }
        await GoogleSignInInitializer.ensureInitialized(
          _googleSignIn,
          clientId: defaultWebClientId,
        );
        _webUserEmail ??= await _secureStorage.read(key: _keyConnectedEmail);
      } else {
        final isIos = defaultTargetPlatform == TargetPlatform.iOS;
        final iosClientId = defaultIosClientId.trim();
        await GoogleSignInInitializer.ensureInitialized(
          _googleSignIn,
          clientId: isIos && iosClientId.isNotEmpty ? iosClientId : null,
        );
      }
    } catch (e) {
      lastError = e.toString();
    }
    _initialized = true;
  }

  Future<void> _saveConnectedEmail(String email) async {
    _webUserEmail = email;
    await _secureStorage.write(key: _keyConnectedEmail, value: email);
    await _secureStorage.write(key: _keyAccountEmail, value: email);
  }

  String? _extractBearerToken(Map<String, String>? headers) {
    if (headers == null) return null;
    final raw = headers['Authorization'] ?? headers['authorization'];
    if (raw != null && raw.toLowerCase().startsWith('bearer ')) {
      return raw.substring(7).trim();
    }
    return null;
  }

  Future<void> _fetchAndSaveWebUserEmail(Map<String, String> headers) async {
    try {
      final resp = await http.get(
        Uri.parse('https://www.googleapis.com/oauth2/v2/userinfo'),
        headers: headers,
      );
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final email = data['email'] as String?;
        if (email != null && email.isNotEmpty) {
          await _saveConnectedEmail(email);
        }
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao consultar userinfo Google Web', e, st);
    }
  }

  @override
  CalendarProviderType get providerType => CalendarProviderType.google;

  @override
  bool get isSupportedOnCurrentPlatform => true;

  /// Retorna um access token válido para o Google Calendar.
  /// Quando [forceAccountSwitch] é `true`, limpa tokens em cache e força novo
  /// seletor interativo de conta Google (usado no botão "Trocar").
  Future<String?> getValidAccessToken({
    bool interactive = false,
    bool forceAccountSwitch = false,
  }) async {
    await _ensureInitialized();

    if (forceAccountSwitch) {
      try {
        await _googleSignIn.signOut();
      } catch (e, st) {
        AppLogger.debug(
          'Aviso ao desconectar sessão anterior durante troca de conta Google: $e',
          st,
        );
      }
      _currentUser = null;
      _webAuthHeaders = null;
      _webUserEmail = null;
      await _tokenStore.deleteNamedTokenBundle(_keyCalendarOAuthTokens);
      await _secureStorage.delete(key: _keySelectedCalendarId);
    }

    // 1. Reutilização do token em cache (ou Conta Google Padrão unificada) se não expirado
    if (!forceAccountSwitch && _db != null) {
      try {
        final primaryAcc =
            await GoogleMasterAccountService.resolvePrimaryGoogleAccount(
              _db,
              persistAutoSelection: false,
            );
        if (primaryAcc != null) {
          final primaryBundle = await _tokenStore.readTokenBundle(
            primaryAcc.id,
          );
          final coversCalendar =
              primaryBundle != null &&
              primaryBundle.scopes.any(
                (s) =>
                    s == _calendarScope ||
                    s == GoogleMasterAccountService.calendarScope ||
                    s == _calendarReadonlyScope,
              );
          if (coversCalendar &&
              !primaryBundle.isExpiredOrExpiringSoon &&
              primaryBundle.accessToken.isNotEmpty) {
            await GoogleMasterAccountService.mirrorPrimaryBundleToCalendarIfPermitted(
              account: primaryAcc,
              bundle: primaryBundle,
              tokenStore: _tokenStore,
              secureStorage: _secureStorage,
            );
            _webAuthHeaders = {
              'Authorization': 'Bearer ${primaryBundle.accessToken}',
            };
            _webUserEmail = primaryAcc.email;
            return primaryBundle.accessToken;
          }
        }
      } catch (e, st) {
        AppLogger.debug(
          'Falha não-bloqueante ao consultar Conta Google Padrão no Calendário: $e',
          st,
        );
      }
    }

    final cached = forceAccountSwitch
        ? null
        : await _tokenStore.readNamedTokenBundle(_keyCalendarOAuthTokens);
    if (cached != null &&
        !cached.isExpiredOrExpiringSoon &&
        cached.accessToken.isNotEmpty) {
      _webAuthHeaders = {'Authorization': 'Bearer ${cached.accessToken}'};
      _webUserEmail ??= await _secureStorage.read(key: _keyConnectedEmail);
      _webUserEmail ??= await _secureStorage.read(key: _keyAccountEmail);
      return cached.accessToken;
    }

    // 2. Tentativa de renovação silenciosa
    if (!forceAccountSwitch && kIsWeb) {
      try {
        final silentHeaders = await _googleSignIn.authorizationClient
            .authorizationHeaders(const [
              _calendarScope,
              _calendarReadonlyScope,
              _emailScope,
            ], promptIfNecessary: false);
        final token = _extractBearerToken(silentHeaders);
        if (token != null && token.isNotEmpty) {
          final bundle = OAuthTokenBundle(
            accessToken: token,
            expiresAt: DateTime.now().add(const Duration(minutes: 55)),
            scopes: const [_calendarScope, _calendarReadonlyScope, _emailScope],
          );
          await _tokenStore.saveNamedTokenBundle(
            _keyCalendarOAuthTokens,
            bundle,
          );
          _webAuthHeaders = silentHeaders;
          if (_webUserEmail == null) {
            await _fetchAndSaveWebUserEmail(silentHeaders!);
          }
          return token;
        }
      } catch (e, st) {
        AppLogger.warning(
          'Falha na renovação silenciosa do Google Calendar (Web)',
          e,
          st,
        );
      }
    } else if (!forceAccountSwitch) {
      try {
        _currentUser ??= await _googleSignIn.attemptLightweightAuthentication();
        if (_currentUser != null) {
          final silentHeaders = await _currentUser!.authorizationClient
              .authorizationHeaders(const [
                _calendarScope,
                _calendarReadonlyScope,
                _emailScope,
              ], promptIfNecessary: false);
          final token = _extractBearerToken(silentHeaders);
          if (token != null && token.isNotEmpty) {
            final bundle = OAuthTokenBundle(
              accessToken: token,
              expiresAt: DateTime.now().add(const Duration(minutes: 55)),
              scopes: const [
                _calendarScope,
                _calendarReadonlyScope,
                _emailScope,
              ],
            );
            await _tokenStore.saveNamedTokenBundle(
              _keyCalendarOAuthTokens,
              bundle,
            );
            if (_currentUser!.email.isNotEmpty) {
              await _saveConnectedEmail(_currentUser!.email);
            }
            return token;
          }
        }
      } catch (e, st) {
        AppLogger.warning(
          'Falha na renovação silenciosa do Google Calendar',
          e,
          st,
        );
      }
    }

    // Se silencioso falhou e não é interativo, encerra sem popup
    if (!interactive) {
      return null;
    }

    // 3. Autenticação interativa (apenas quando interactive == true)
    if (kIsWeb) {
      try {
        final headers = await _googleSignIn.authorizationClient
            .authorizationHeaders(const [
              _calendarScope,
              _calendarReadonlyScope,
              _emailScope,
            ], promptIfNecessary: true);
        final token = _extractBearerToken(headers);
        if (token != null && token.isNotEmpty) {
          final bundle = OAuthTokenBundle(
            accessToken: token,
            expiresAt: DateTime.now().add(const Duration(minutes: 55)),
            scopes: const [_calendarScope, _calendarReadonlyScope, _emailScope],
          );
          await _tokenStore.saveNamedTokenBundle(
            _keyCalendarOAuthTokens,
            bundle,
          );
          _webAuthHeaders = headers;
          await _fetchAndSaveWebUserEmail(headers!);
          await _secureStorage.write(
            key: _keyUserExplicitlyConnected,
            value: 'true',
          );
          return token;
        }

        if (_googleSignIn.supportsAuthenticate()) {
          _currentUser = await _googleSignIn.authenticate(
            scopeHint: [_calendarScope, _calendarReadonlyScope, _emailScope],
          );
          if (_currentUser != null) {
            final h = await _currentUser!.authorizationClient
                .authorizationHeaders([
                  _calendarScope,
                  _calendarReadonlyScope,
                  _emailScope,
                ], promptIfNecessary: true);
            final t = _extractBearerToken(h);
            if (t != null && t.isNotEmpty) {
              final bundle = OAuthTokenBundle(
                accessToken: t,
                expiresAt: DateTime.now().add(const Duration(minutes: 55)),
                scopes: const [
                  _calendarScope,
                  _calendarReadonlyScope,
                  _emailScope,
                ],
              );
              await _tokenStore.saveNamedTokenBundle(
                _keyCalendarOAuthTokens,
                bundle,
              );
              _webAuthHeaders = h;
              if (_currentUser!.email.isNotEmpty) {
                await _saveConnectedEmail(_currentUser!.email);
              }
              await _secureStorage.write(
                key: _keyUserExplicitlyConnected,
                value: 'true',
              );
              return t;
            }
          }
        }
      } catch (e) {
        lastError = e.toString();
      }
      return null;
    }

    if (!_googleSignIn.supportsAuthenticate()) {
      lastError = 'Seletor nativo de conta Google indisponível nesta plataforma desktop. Selecione uma conta Gmail conectada ou use iOS/Android/Web.';
      return null;
    }

    try {
      _currentUser = await _googleSignIn.authenticate(
        scopeHint: [_calendarScope, _calendarReadonlyScope, _emailScope],
      );
      if (_currentUser != null) {
        final h = await _currentUser!.authorizationClient.authorizationHeaders([
          _calendarScope,
          _calendarReadonlyScope,
          _emailScope,
        ], promptIfNecessary: true);
        final t = _extractBearerToken(h);
        if (t != null && t.isNotEmpty) {
          final bundle = OAuthTokenBundle(
            accessToken: t,
            expiresAt: DateTime.now().add(const Duration(minutes: 55)),
            scopes: const [_calendarScope, _calendarReadonlyScope, _emailScope],
          );
          await _tokenStore.saveNamedTokenBundle(
            _keyCalendarOAuthTokens,
            bundle,
          );
          if (_currentUser!.email.isNotEmpty) {
            await _saveConnectedEmail(_currentUser!.email);
          }
          await _secureStorage.write(
            key: _keyUserExplicitlyConnected,
            value: 'true',
          );
          return t;
        }
      }
    } catch (e) {
      lastError = e.toString();
    }
    return null;
  }

  @override
  Future<bool> isAuthorized() async {
    try {
      final explicitlyConnected = await _secureStorage.read(
        key: _keyUserExplicitlyConnected,
      );
      if (explicitlyConnected != 'true') {
        return false;
      }

      await _ensureInitialized();
      final token = await getValidAccessToken(interactive: false);
      if (token != null && token.isNotEmpty) {
        return true;
      }
      final savedEmail = await _secureStorage.read(key: _keyConnectedEmail);
      return savedEmail != null && savedEmail.isNotEmpty;
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao verificar autorização do Google Calendar',
        e,
        st,
      );
      return false;
    }
  }

  @override
  Future<bool> requestAuthorization() async {
    lastError = null;
    final token = await getValidAccessToken(interactive: true);
    if (token != null && token.isNotEmpty) {
      return true;
    }
    lastError ??=
        'Não foi possível obter o token de acesso do Google Calendar.';
    return false;
  }

  /// Solicita explicitamente a troca de conta Google (ignora token em cache).
  Future<bool> switchAccount() async {
    lastError = null;
    final token = await getValidAccessToken(
      interactive: true,
      forceAccountSwitch: true,
    );
    if (token != null && token.isNotEmpty) {
      return true;
    }
    lastError ??= 'Não foi possível trocar a conta do Google Calendar.';
    return false;
  }

  @override
  Future<String?> getConnectedAccountName() async {
    if (kIsWeb && _webUserEmail != null && _webUserEmail!.isNotEmpty) {
      return _webUserEmail;
    }
    _webUserEmail ??= await _secureStorage.read(key: _keyConnectedEmail);
    _webUserEmail ??= await _secureStorage.read(key: _keyAccountEmail);
    if (_webUserEmail != null && _webUserEmail!.isNotEmpty) {
      return _webUserEmail;
    }
    if (_currentUser == null) {
      await isAuthorized();
    }
    return _currentUser?.email ??
        _webUserEmail ??
        (kIsWeb && _webAuthHeaders != null ? 'Conta Google Conectada' : null);
  }

  Future<gcal.CalendarApi?> _getCalendarApi() async {
    final token = await getValidAccessToken(interactive: false);
    if (token == null || token.isEmpty) {
      return null;
    }
    final headers = {'Authorization': 'Bearer $token'};
    final authClient = _AuthenticatedClient(
      headers,
      client: _httpClientOverride,
    );
    return gcal.CalendarApi(authClient);
  }

  @override
  Future<List<ExternalCalendarItem>> getAvailableCalendars() async {
    final api = await _getCalendarApi();
    if (api == null) return [];

    final accountLabel = _currentUser?.email ?? _webUserEmail ?? 'Google';
    try {
      final list = await api.calendarList.list();
      final items = list.items ?? [];
      if (items.isEmpty) {
        return [
          ExternalCalendarItem(
            id: 'primary',
            isPrimary: true,
            name: 'Agenda Principal ($accountLabel)',
            accountName: accountLabel,
            isReadOnly: false,
          ),
        ];
      }
      return items.map((c) {
        final isReadOnly =
            c.accessRole == 'reader' || c.accessRole == 'freeBusyReader';
        return ExternalCalendarItem(
          id: c.id ?? '',
          isPrimary: c.primary == true,
          name: c.summary ?? 'Google Agenda',
          accountName: accountLabel,
          isReadOnly: isReadOnly,
        );
      }).toList();
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao listar agendas do Google Calendar; usando primária',
        e,
        st,
      );
      return [
        ExternalCalendarItem(
          id: 'primary',
          isPrimary: true,
          name: 'Principal ($accountLabel)',
          accountName: accountLabel,
          isReadOnly: false,
        ),
      ];
    }
  }

  @override
  Future<String?> getSelectedCalendarId() async {
    return await _secureStorage.read(key: _keySelectedCalendarId) ?? 'primary';
  }

  @override
  Future<void> setSelectedCalendarId(String calendarId) async {
    await _secureStorage.write(key: _keySelectedCalendarId, value: calendarId);
  }

  Future<String> _getEffectiveCalendarId() async {
    final selected = await getSelectedCalendarId() ?? 'primary';
    if (selected != 'primary' && selected.trim().isNotEmpty) {
      return selected;
    }
    final calendars = await getAvailableCalendars();
    final primary = calendars
        .where((c) => c.isPrimary && c.id.isNotEmpty)
        .toList();
    if (primary.isNotEmpty) {
      final canonicalId = primary.first.id;
      await setSelectedCalendarId(canonicalId);
      return canonicalId;
    }
    return selected;
  }

  @override
  Future<void> disconnect() async {
    try {
      await _googleSignIn.signOut();
    } catch (e, st) {
      AppLogger.warning('Falha ao encerrar sessão Google Sign-In', e, st);
    }
    _currentUser = null;
    _webAuthHeaders = null;
    _webUserEmail = null;
    await _tokenStore.deleteNamedTokenBundle(_keyCalendarOAuthTokens);
    await _secureStorage.delete(key: _keySelectedCalendarId);
    await setReadOnlyCalendarIds({});
    await _secureStorage.delete(key: _keyReadOnlyCalendarIds);
    await _secureStorage.delete(key: _keyConnectedEmail);
    await _secureStorage.delete(key: _keyAccountEmail);
    await _secureStorage.delete(key: _keyUserExplicitlyConnected);
  }

  @override
  Future<CalendarSyncResult> syncEvents({
    required AppDatabase db,
    bool fullSync = false,
  }) async {
    lastError = null;
    final api = await _getCalendarApi();
    if (api == null) {
      return CalendarSyncResult(
        success: false,
        errorMessage:
            lastError ??
            'Não foi possível autenticar com a Google Calendar API.',
      );
    }

    final primaryId = await _getEffectiveCalendarId();
    final calendars = await getAvailableCalendars();
    final matches = calendars
        .where(
          (calendar) =>
              calendar.id == primaryId ||
              (primaryId == 'primary' && calendar.isPrimary),
        )
        .toList();
    if (matches.isNotEmpty && matches.first.isReadOnly) {
      return CalendarSyncResult(
        success: false,
        errorMessage: 'Selecione um calendário Google com permissão de edição nas configurações.',
      );
    }

    final ids = <String>{primaryId, ...await getReadOnlyCalendarIds()};
    var downloaded = 0;
    final errors = <String>[];
    for (final id in ids) {
      final result = await _syncCalendar(db, api, id, fullSync: fullSync);
      downloaded += result.eventsDownloaded;
      if (!result.success && result.errorMessage != null) {
        errors.add(result.errorMessage!);
      }
    }
    return CalendarSyncResult(
      success: errors.isEmpty,
      eventsDownloaded: downloaded,
      errorMessage: errors.isEmpty ? null : errors.join('; '),
    );
  }

  Future<CalendarSyncResult> _syncCalendar(
    AppDatabase db,
    gcal.CalendarApi api,
    String calendarId, {
    required bool fullSync,
  }) async {
    String? syncToken;
    if (!fullSync) {
      syncToken = await _secureStorage.read(
        key: '$_keySyncTokenPrefix$calendarId',
      );
    }

    int downloaded = 0;
    String? pageToken;
    String? nextSyncToken;
    bool needsFullSync = false;

    do {
      try {
        gcal.Events events;
        if (syncToken != null && syncToken.isNotEmpty && !needsFullSync) {
          events = await api.events.list(
            calendarId,
            syncToken: syncToken,
            pageToken: pageToken,
            singleEvents: true,
            showDeleted: true,
            maxResults: 250,
          );
        } else {
          final timeMin = DateTime.now()
              .subtract(const Duration(days: 90))
              .toUtc();
          final timeMax = DateTime.now().add(const Duration(days: 180)).toUtc();
          events = await api.events.list(
            calendarId,
            pageToken: pageToken,
            timeMin: timeMin,
            timeMax: timeMax,
            singleEvents: true,
            showDeleted: true,
            maxResults: 250,
          );
        }

        needsFullSync = false;
        pageToken = events.nextPageToken;
        nextSyncToken = events.nextSyncToken;

        final items = events.items ?? [];
        for (final item in items) {
          final eventId = item.id;
          if (eventId == null) continue;

          final isCancelled = item.status == 'cancelled';
          final startDt =
              item.start?.dateTime ?? item.start?.date ?? DateTime.now();
          final endDt =
              item.end?.dateTime ??
              item.end?.date ??
              startDt.add(const Duration(minutes: 30));

          final existing =
              await (db.select(db.externalCalendarEvents)..where(
                    (t) =>
                        t.provider.equals('google') &
                        t.externalEventId.equals(eventId),
                  ))
                  .getSingleOrNull();

          final now = DateTime.now();
          if (existing == null) {
            if (!isCancelled) {
              await db
                  .into(db.externalCalendarEvents)
                  .insert(
                    ExternalCalendarEventsCompanion.insert(
                      id: _uuid.v4(),
                      provider: 'google',
                      calendarId: calendarId,
                      externalEventId: eventId,
                      iCalUid: drift.Value(item.iCalUID),
                      title: item.summary ?? 'Evento Google',
                      location: drift.Value(item.location),
                      description: drift.Value(item.description),
                      startTime: startDt,
                      endTime: endDt,
                      timeZone: drift.Value(item.start?.timeZone),
                      isAllDay: drift.Value(item.start?.date != null),
                      externalStatus: drift.Value(item.status),
                      lastModifiedExternal: drift.Value(item.updated),
                      lastSyncedAt: drift.Value(now),
                      isDeletedExternal: const drift.Value(false),
                      etag: drift.Value(item.etag),
                      createdAt: now,
                      updatedAt: now,
                    ),
                  );
              downloaded++;
            }
          } else {
            var preservedLocalDelete = false;
            var preservedMetadata = existing.metadata;
            if (existing.deletedAt != null && !isCancelled) {
              if ((existing.metadata ?? '').contains('"hiddenLocally":true') ||
                  item.updated == null ||
                  !item.updated!.isAfter(existing.deletedAt!)) {
                preservedLocalDelete = true;
              }
            }
            await (db.update(
              db.externalCalendarEvents,
            )..where((t) => t.id.equals(existing.id))).write(
              ExternalCalendarEventsCompanion(
                title: drift.Value(item.summary ?? existing.title),
                location: drift.Value(item.location),
                description: drift.Value(item.description),
                startTime: drift.Value(startDt),
                endTime: drift.Value(endDt),
                timeZone: drift.Value(item.start?.timeZone),
                isAllDay: drift.Value(item.start?.date != null),
                externalStatus: drift.Value(item.status),
                lastModifiedExternal: drift.Value(item.updated),
                lastSyncedAt: drift.Value(now),
                isDeletedExternal: drift.Value(
                  isCancelled || preservedLocalDelete,
                ),
                deletedAt: preservedLocalDelete
                    ? drift.Value(existing.deletedAt)
                    : (isCancelled
                          ? drift.Value(existing.deletedAt ?? now)
                          : const drift.Value(null)),
                metadata: preservedMetadata != null
                    ? drift.Value(preservedMetadata)
                    : const drift.Value.absent(),
                etag: drift.Value(item.etag),
                updatedAt: drift.Value(now),
              ),
            );
            downloaded++;
          }
        }
      } on gcal.DetailedApiRequestError catch (e) {
        if (e.status == 410) {
          syncToken = null;
          pageToken = null;
          needsFullSync = true;
          continue;
        } else {
          if (e.status == 401) {
            _webAuthHeaders = null;
            lastError = 'A autorização do Google expirou. Reconecte a conta em Calendários Conectados.';
          }
          return CalendarSyncResult(
            success: false,
            errorMessage:
                lastError ?? 'Erro da API Google (${e.status}): ${e.message}',
            eventsDownloaded: downloaded,
          );
        }
      } catch (e) {
        return CalendarSyncResult(
          success: false,
          errorMessage: 'Falha durante sincronização: $e',
          eventsDownloaded: downloaded,
        );
      }
    } while (pageToken != null || needsFullSync);

    if (nextSyncToken != null) {
      await _secureStorage.write(
        key: '$_keySyncTokenPrefix$calendarId',
        value: nextSyncToken,
      );
    }

    return CalendarSyncResult(success: true, eventsDownloaded: downloaded);
  }

  @override
  Future<String?> pushAppointmentToExternal(
    AppDatabase db,
    AppointmentEntry appointment,
  ) async {
    final api = await _getCalendarApi();
    if (api == null) return null;

    final calendarId = await _getEffectiveCalendarId();

    final link =
        await (db.select(db.calendarEventLinks)..where(
              (t) =>
                  t.appointmentId.equals(appointment.id) &
                  t.provider.equals('google') &
                  t.deletedAt.isNull(),
            ))
            .getSingleOrNull();

    final gEvent = gcal.Event(
      summary: appointment.title,
      description: 'Sincronizado via Field Assistant Ministerial',
      location: appointment.locationNotes,
      start: gcal.EventDateTime(dateTime: appointment.startTime.toUtc()),
      end: gcal.EventDateTime(dateTime: appointment.endTime.toUtc()),
    );

    try {
      if (link != null && link.externalEventId.isNotEmpty) {
        final updated = await api.events.patch(
          gEvent,
          calendarId,
          link.externalEventId,
        );
        final now = DateTime.now();
        await (db.update(
          db.calendarEventLinks,
        )..where((t) => t.id.equals(link.id))).write(
          CalendarEventLinksCompanion(
            externalETagAtSync: drift.Value(updated.etag),
            localRevisionAtSync: drift.Value(appointment.revision),
            syncStatus: const drift.Value('synced'),
            updatedAt: drift.Value(now),
          ),
        );
        return updated.id;
      } else {
        final created = await api.events.insert(gEvent, calendarId);
        final now = DateTime.now();
        if (link != null) {
          await (db.update(
            db.calendarEventLinks,
          )..where((t) => t.id.equals(link.id))).write(
            CalendarEventLinksCompanion(
              externalEventId: drift.Value(created.id ?? _uuid.v4()),
              externalETagAtSync: drift.Value(created.etag),
              localRevisionAtSync: drift.Value(appointment.revision),
              syncStatus: const drift.Value('synced'),
              updatedAt: drift.Value(now),
            ),
          );
        } else {
          final linkId = _uuid.v4();
          await db
              .into(db.calendarEventLinks)
              .insert(
                CalendarEventLinksCompanion.insert(
                  id: linkId,
                  appointmentId: appointment.id,
                  externalEventId: created.id ?? _uuid.v4(),
                  provider: 'google',
                  syncStatus: const drift.Value('synced'),
                  localRevisionAtSync: drift.Value(appointment.revision),
                  externalETagAtSync: drift.Value(created.etag),
                  createdAt: now,
                  updatedAt: now,
                ),
              );
        }
        return created.id;
      }
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao criar/atualizar evento no Google Calendar',
        e,
        st,
      );
      return null;
    }
  }

  Future<void> _tombstoneExternalEventInDb(
    AppDatabase db, {
    ExternalCalendarEventEntry? existingRow,
    required String externalEventId,
    required bool hiddenLocally,
    required bool readOnlyRemote,
  }) async {
    final now = DateTime.now();
    final repo = AppRepository(db);
    if (existingRow != null) {
      Map<String, dynamic> metaMap = {};
      if (existingRow.metadata != null &&
          existingRow.metadata!.trim().isNotEmpty) {
        try {
          final parsed = jsonDecode(existingRow.metadata!);
          if (parsed is Map) {
            metaMap = Map<String, dynamic>.from(parsed);
          }
        } catch (e, st) {
          AppLogger.debug(
            'Metadados inválidos em externalCalendarEvents (${existingRow.id}): $e',
            st,
          );
        }
      }
      if (hiddenLocally) metaMap['hiddenLocally'] = true;
      if (readOnlyRemote) metaMap['readOnlyRemote'] = true;
      final metaJson = metaMap.isEmpty ? null : jsonEncode(metaMap);
      final nextRev = existingRow.revision + 1;
      await (db.update(
        db.externalCalendarEvents,
      )..where((t) => t.id.equals(existingRow.id))).write(
        ExternalCalendarEventsCompanion(
          isDeletedExternal: const drift.Value(true),
          deletedAt: drift.Value(now),
          updatedAt: drift.Value(now),
          revision: drift.Value(nextRev),
          metadata: drift.Value(metaJson),
        ),
      );
      await repo.recordSyncOperation(
        entityType: 'external_calendar_events',
        entityId: existingRow.id,
        operation: 'DELETE',
        payload: {
          'id': existingRow.id,
          'provider': existingRow.provider,
          'calendar_id': existingRow.calendarId,
          'external_event_id': existingRow.externalEventId,
          'title': existingRow.title,
          'start_time': existingRow.startTime.toUtc().toIso8601String(),
          'end_time': existingRow.endTime.toUtc().toIso8601String(),
          'is_deleted_external': true,
          'metadata': metaJson,
          'deleted_at': now.toUtc().toIso8601String(),
          'updated_at': now.toUtc().toIso8601String(),
          'created_at': existingRow.createdAt.toUtc().toIso8601String(),
          'revision': nextRev,
        },
      );
    }

    final links =
        await (db.select(db.calendarEventLinks)..where(
              (t) =>
                  t.externalEventId.equals(externalEventId) &
                  t.provider.equals('google') &
                  t.deletedAt.isNull(),
            ))
            .get();
    for (final link in links) {
      final nextRev = link.revision + 1;
      await (db.update(
        db.calendarEventLinks,
      )..where((t) => t.id.equals(link.id))).write(
        CalendarEventLinksCompanion(
          deletedAt: drift.Value(now),
          syncStatus: const drift.Value('synced'),
          updatedAt: drift.Value(now),
          revision: drift.Value(nextRev),
        ),
      );
      await repo.recordSyncOperation(
        entityType: 'calendar_event_links',
        entityId: link.id,
        operation: 'DELETE',
        payload: {
          'id': link.id,
          'appointment_id': link.appointmentId,
          'external_event_id': link.externalEventId,
          'provider': link.provider,
          'sync_status': 'synced',
          'deleted_at': now.toUtc().toIso8601String(),
          'updated_at': now.toUtc().toIso8601String(),
          'created_at': link.createdAt.toUtc().toIso8601String(),
          'revision': nextRev,
        },
      );
    }
  }

  /// Exclui um evento do Google Calendar pelo [externalEventId] ou pelo ID exibido
  /// (`external-calendar:<uuid>`). Quando a agenda é somente leitura (403/ACL) ou
  /// este dispositivo não está autenticado no Google, oculta na Agenda com tombstone
  /// E2EE e/ou enfileira execução delegada para dispositivo autorizado.
  Future<ExternalEventDeleteResult> deleteExternalEventDetailed(
    AppDatabase db,
    String externalEventId, {
    String? calendarIdOverride,
    bool allowHideReadOnly = true,
  }) async {
    final normalizedRowId = externalEventId.startsWith('external-calendar:')
        ? externalEventId.substring('external-calendar:'.length)
        : null;
    ExternalCalendarEventEntry? row;
    if (normalizedRowId != null) {
      row = await (db.select(
        db.externalCalendarEvents,
      )..where((t) => t.id.equals(normalizedRowId))).getSingleOrNull();
    }
    row ??=
        await (db.select(db.externalCalendarEvents)..where(
              (t) =>
                  t.provider.equals('google') &
                  t.externalEventId.equals(externalEventId),
            ))
            .getSingleOrNull();

    final actualExternalId = row?.externalEventId ?? externalEventId;
    final actualCalendarId =
        (calendarIdOverride?.trim().isNotEmpty == true
            ? calendarIdOverride!.trim()
            : null) ??
        row?.calendarId ??
        await _getEffectiveCalendarId();

    final readOnlyIds = await getReadOnlyCalendarIds();
    final isKnownReadOnly = readOnlyIds.contains(actualCalendarId);
    final api = await _getCalendarApi();

    if (api == null) {
      if (row == null && normalizedRowId == null) {
        return const ExternalEventDeleteResult(
          removed: false,
          outcome: ExternalEventDeleteOutcome.failed,
          message: 'Evento externo não localizado.',
        );
      }
      final now = DateTime.now();
      final actionId = _uuid.v4();
      final reqId = _uuid.v4();
      final payloadJson = jsonEncode({
        'calendarId': actualCalendarId,
        'externalEventId': actualExternalId,
        'localExternalRowId': row?.id,
      });
      await db
          .into(db.emailRemoteActions)
          .insert(
            EmailRemoteActionsCompanion.insert(
              id: actionId,
              accountId: 'google_calendar',
              actionType: 'calendar_delete',
              targetEntryId: drift.Value(row?.id ?? actualExternalId),
              payloadJson: payloadJson,
              clientRequestId: reqId,
              status: const drift.Value('pending'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await AppRepository(db).recordSyncOperation(
        entityType: 'email_remote_actions',
        entityId: actionId,
        operation: 'INSERT',
        payload: {
          'id': actionId,
          'account_id': 'google_calendar',
          'action_type': 'calendar_delete',
          'target_entry_id': row?.id ?? actualExternalId,
          'payload_json': payloadJson,
          'client_request_id': reqId,
          'status': 'pending',
          'created_at': now.toUtc().toIso8601String(),
          'updated_at': now.toUtc().toIso8601String(),
          'revision': 1,
        },
      );
      await _tombstoneExternalEventInDb(
        db,
        existingRow: row,
        externalEventId: actualExternalId,
        hiddenLocally: isKnownReadOnly,
        readOnlyRemote: isKnownReadOnly,
      );
      return ExternalEventDeleteResult(
        removed: true,
        outcome: ExternalEventDeleteOutcome.queuedForRelay,
        wasReadOnlyRemote: isKnownReadOnly,
        calendarId: actualCalendarId,
        message: 'Evento removido da Agenda; a exclusão no Google Calendar será efetivada assim que um dispositivo autorizado sincronizar.',
      );
    }

    if (isKnownReadOnly) {
      if (!allowHideReadOnly) {
        return ExternalEventDeleteResult(
          removed: false,
          outcome: ExternalEventDeleteOutcome.failed,
          wasReadOnlyRemote: true,
          calendarId: actualCalendarId,
          message: 'Agenda Google marcada como somente leitura.',
        );
      }
      await _tombstoneExternalEventInDb(
        db,
        existingRow: row,
        externalEventId: actualExternalId,
        hiddenLocally: true,
        readOnlyRemote: true,
      );
      return ExternalEventDeleteResult(
        removed: true,
        outcome: ExternalEventDeleteOutcome.hiddenReadOnlyOrLocal,
        wasReadOnlyRemote: true,
        calendarId: actualCalendarId,
        message: 'Evento ocultado da Agenda em todos os dispositivos (calendário Google original é somente leitura).',
      );
    }

    try {
      await api.events.delete(actualCalendarId, actualExternalId);
      await _tombstoneExternalEventInDb(
        db,
        existingRow: row,
        externalEventId: actualExternalId,
        hiddenLocally: false,
        readOnlyRemote: false,
      );
      return ExternalEventDeleteResult(
        removed: true,
        outcome: ExternalEventDeleteOutcome.deletedRemotely,
        calendarId: actualCalendarId,
        message: 'Evento excluído do Google Calendar e da Agenda.',
      );
    } on gcal.DetailedApiRequestError catch (e) {
      if (e.status == 404 || e.status == 410) {
        await _tombstoneExternalEventInDb(
          db,
          existingRow: row,
          externalEventId: actualExternalId,
          hiddenLocally: false,
          readOnlyRemote: false,
        );
        return ExternalEventDeleteResult(
          removed: true,
          outcome: ExternalEventDeleteOutcome.deletedRemotely,
          calendarId: actualCalendarId,
          message: 'Evento já removido do Google Calendar e limpo na Agenda.',
        );
      }
      if (e.status == 403 && allowHideReadOnly) {
        await setReadOnlyCalendarIds({...readOnlyIds, actualCalendarId});
        await _tombstoneExternalEventInDb(
          db,
          existingRow: row,
          externalEventId: actualExternalId,
          hiddenLocally: true,
          readOnlyRemote: true,
        );
        return ExternalEventDeleteResult(
          removed: true,
          outcome: ExternalEventDeleteOutcome.hiddenReadOnlyOrLocal,
          wasReadOnlyRemote: true,
          calendarId: actualCalendarId,
          message: 'Sem permissão de escrita neste calendário Google; evento removido da sua Agenda E2EE.',
        );
      }
      return ExternalEventDeleteResult(
        removed: false,
        outcome: ExternalEventDeleteOutcome.failed,
        calendarId: actualCalendarId,
        message: 'Erro da API Google (${e.status}): ${e.message}',
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao excluir evento no Google Calendar', e, st);
      return ExternalEventDeleteResult(
        removed: false,
        outcome: ExternalEventDeleteOutcome.failed,
        calendarId: actualCalendarId,
        message: 'Falha ao excluir evento no Google Calendar: $e',
      );
    }
  }

  @override
  Future<bool> deleteExternalEvent(
    AppDatabase db,
    String externalEventId,
  ) async {
    final res = await deleteExternalEventDetailed(
      db,
      externalEventId,
      allowHideReadOnly: false,
    );
    return res.removed;
  }
}
