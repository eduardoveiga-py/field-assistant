import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import '../core/app_logger.dart';
import '../core/google_master_account_service.dart';
import '../core/google_sign_in_initializer.dart';
import 'email_html_sanitizer.dart';
import 'jw_email_service.dart';
import 'oauth_token_store.dart';

/// Resultado do fluxo de autenticação do Gmail
class GmailAuthResult {
  final String email;
  final String? displayName;
  final OAuthTokenBundle tokenBundle;

  const GmailAuthResult({
    required this.email,
    this.displayName,
    required this.tokenBundle,
  });
}

/// Indica que a conta Google autenticada precisa conceder/reautorizar escopos do Gmail (HTTP 403 / escopo ausente).
class GmailScopeAuthorizationRequiredException implements Exception {
  final String message;
  final String? accountId;
  final String? accountEmail;
  final List<String> missingScopes;

  const GmailScopeAuthorizationRequiredException(
    this.message, {
    this.accountId,
    this.accountEmail,
    this.missingScopes = const [],
  });

  @override
  String toString() => message;
}

/// Serviço de integração com o Gmail via OAuth 2.0 e Gmail REST API v1
class GmailOAuthService {
  final http.Client _httpClient;
  final GoogleSignIn _googleSignIn;
  final OAuthTokenStore _tokenStore;

  static const String gmailModifyScope =
      GoogleMasterAccountService.gmailModifyScope;
  static const String gmailSendScope =
      GoogleMasterAccountService.gmailSendScope;
  static const String userEmailScope =
      GoogleMasterAccountService.userEmailScope;
  static const String calendarScope = GoogleMasterAccountService.calendarScope;
  static const String calendarReadonlyScope =
      GoogleMasterAccountService.calendarReadonlyScope;
  static const String driveAppDataScope =
      GoogleMasterAccountService.driveAppDataScope;

  static const String calendarTokenBundleKey =
      GoogleMasterAccountService.calendarTokenBundleKey;

  static const List<String> defaultScopes =
      GoogleMasterAccountService.gmailOnlyScopes;

  static const List<String> unifiedPrimaryScopes =
      GoogleMasterAccountService.unifiedPrimaryScopes;

  static const String defaultWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
    defaultValue: '',
  );
  static const String defaultIosClientId = String.fromEnvironment(
    'GOOGLE_IOS_CLIENT_ID',
    defaultValue: '',
  );

  bool _initialized = false;
  String? _lastAuthenticatedEmail;

  GmailOAuthService({
    http.Client? httpClient,
    GoogleSignIn? googleSignIn,
    OAuthTokenStore? tokenStore,
  }) : _httpClient = httpClient ?? http.Client(),
       _googleSignIn = googleSignIn ?? GoogleSignIn.instance,
       _tokenStore = tokenStore ?? const OAuthTokenStore();

  String? get lastAuthenticatedEmail => _lastAuthenticatedEmail;

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    try {
      if (kIsWeb) {
        if (defaultWebClientId.trim().isNotEmpty) {
          await GoogleSignInInitializer.ensureInitialized(
            _googleSignIn,
            clientId: defaultWebClientId,
          );
        }
      } else {
        final isIos = defaultTargetPlatform == TargetPlatform.iOS;
        final iosClientId = defaultIosClientId.trim();
        await GoogleSignInInitializer.ensureInitialized(
          _googleSignIn,
          clientId: isIos && iosClientId.isNotEmpty ? iosClientId : null,
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao inicializar GoogleSignIn no Gmail', e, st);
    }
    _initialized = true;
  }

  static String? _extractBearerToken(Map<String, String>? headers) {
    if (headers == null || headers.isEmpty) return null;
    final authHeader = headers['Authorization'] ?? headers['authorization'];
    if (authHeader == null || authHeader.isEmpty) return null;
    return authHeader
        .replaceFirst(RegExp(r'^Bearer\s+', caseSensitive: false), '')
        .trim();
  }

  /// Autentica o usuário no Google com os escopos do Gmail (ou [scopes] unificados
  /// incluindo Google Drive e Google Calendar para a Conta Google Padrão).
  Future<GmailAuthResult?> authenticateUser({
    List<String>? scopes,
    String? clearCachedAccessToken,
  }) async {
    final targetScopes = (scopes != null && scopes.isNotEmpty)
        ? scopes
        : defaultScopes;
    await _ensureInitialized();
    if (clearCachedAccessToken != null &&
        clearCachedAccessToken.trim().isNotEmpty) {
      try {
        await _googleSignIn.authorizationClient.clearAuthorizationToken(
          accessToken: clearCachedAccessToken.trim(),
        );
      } catch (e, st) {
        AppLogger.debug(
          'Aviso ao limpar cache de token OAuth anterior: $e',
          st,
        );
      }
    }
    try {
      if (kIsWeb) {
        Map<String, String>? headers;
        try {
          headers = await _googleSignIn.authorizationClient
              .authorizationHeaders(targetScopes, promptIfNecessary: true);
        } catch (_) {}

        String? token = _extractBearerToken(headers);

        String email = '';
        String? displayName;

        if (token != null && token.isNotEmpty) {
          try {
            final userinfoResp = await _httpClient.get(
              Uri.parse('https://www.googleapis.com/oauth2/v2/userinfo'),
              headers: {'Authorization': 'Bearer $token'},
            );
            if (userinfoResp.statusCode == 200) {
              final data =
                  jsonDecode(userinfoResp.body) as Map<String, dynamic>;
              email = data['email'] as String? ?? '';
              displayName = data['name'] as String?;
            }
          } catch (_) {}
        }

        if (token == null || token.isEmpty) {
          final account = await _googleSignIn.authenticate(
            scopeHint: targetScopes,
          );
          email = account.email;
          displayName = account.displayName;
          try {
            final accHeaders = await account.authorizationClient
                .authorizationHeaders(targetScopes, promptIfNecessary: true);
            token = _extractBearerToken(accHeaders);
          } catch (_) {}
        }

        if (token != null && token.isNotEmpty) {
          _lastAuthenticatedEmail = email;
          final bundle = OAuthTokenBundle(
            accessToken: token,
            refreshToken: null,
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
            scopes: targetScopes,
          );
          return GmailAuthResult(
            email: email,
            displayName: displayName,
            tokenBundle: bundle,
          );
        }
        return null;
      }

      // Plataformas móveis nativas (iOS e Android) — guard para Desktop sem suporte
      if (!_googleSignIn.supportsAuthenticate()) {
        throw UnsupportedError(
          'Autenticação interativa do Google Sign-In não é suportada nesta plataforma desktop.',
        );
      }
      final account = await _googleSignIn.authenticate(scopeHint: targetScopes);

      String? token;
      try {
        final headers = await account.authorizationClient.authorizationHeaders(
          targetScopes,
          promptIfNecessary: true,
        );
        token = _extractBearerToken(headers);
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao obter credenciais/escopos do Google: $e',
          e,
          st,
        );
        throw Exception('Falha ao autorizar escopos Google: $e');
      }

      if (token != null && token.isNotEmpty) {
        _lastAuthenticatedEmail = account.email;
        final bundle = OAuthTokenBundle(
          accessToken: token,
          refreshToken: null,
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
          scopes: targetScopes,
        );
        return GmailAuthResult(
          email: account.email,
          displayName: account.displayName,
          tokenBundle: bundle,
        );
      }
      return null;
    } catch (e, st) {
      AppLogger.warning('Falha na autenticação do Google/Gmail: $e', e, st);
      rethrow;
    }
  }

  /// Conveniência: autentica e retorna o bundle de tokens
  Future<OAuthTokenBundle?> authenticate({List<String>? scopes}) async {
    final result = await authenticateUser(scopes: scopes);
    return result?.tokenBundle;
  }

  /// Restaura e persiste tokens Google (Gmail + Google Calendar + Drive appDataFolder)
  /// já na SplashScreen para evitar reautenticações repetidas durante a sessão.
  ///
  /// Executa primeiro em modo silencioso; na Web PWA, caso algum serviço Google
  /// esteja expirado/desconectado no dispositivo atual, dispara no máximo UMA
  /// tentativa via FedCM (`attemptLightweightAuthentication`) por sessão.
  Future<bool> warmUpSessionOnSplash({
    required List<({String id, String email})> gmailAccounts,
    bool includeCalendar = false,
    bool includeDrive = false,
    String? primaryAccountId,
  }) async {
    if (gmailAccounts.isEmpty && !includeCalendar && !includeDrive) {
      return false;
    }

    final gmailNeedingRefresh = <({String id, String email})>[];
    for (final acc in gmailAccounts) {
      final b = await _tokenStore.readTokenBundle(acc.id);
      final missingDrive =
          includeDrive &&
          primaryAccountId == acc.id &&
          !GoogleMasterAccountService.bundleCoversScopes(b, const [
            driveAppDataScope,
          ]);
      if (b == null ||
          b.isExpiredOrExpiringSoon ||
          b.accessToken.isEmpty ||
          missingDrive) {
        gmailNeedingRefresh.add(acc);
      }
    }

    var calendarNeedsRefresh = false;
    if (includeCalendar) {
      final calBundle = await _tokenStore.readNamedTokenBundle(
        calendarTokenBundleKey,
      );
      calendarNeedsRefresh =
          calBundle == null ||
          calBundle.isExpiredOrExpiringSoon ||
          calBundle.accessToken.isEmpty;
    }

    if (gmailNeedingRefresh.isEmpty && !calendarNeedsRefresh) {
      return true;
    }

    await _ensureInitialized();
    final combinedScopes = <String>{
      if (gmailAccounts.isNotEmpty) ...defaultScopes,
      if (includeCalendar) ...[
        GoogleMasterAccountService.calendarEventsScope,
        calendarReadonlyScope,
        userEmailScope,
      ],
      if (includeDrive) driveAppDataScope,
    }.toList();

    Future<bool> saveTokenForConnectedServices(
      String? token, {
      String? signedEmail,
    }) async {
      if (token == null || token.isEmpty) return false;
      var effectiveEmail = signedEmail?.trim().toLowerCase() ?? '';
      if (effectiveEmail.isEmpty) {
        try {
          final resp = await _httpClient
              .get(
                Uri.parse('https://www.googleapis.com/oauth2/v2/userinfo'),
                headers: {'Authorization': 'Bearer $token'},
              )
              .timeout(const Duration(seconds: 3));
          if (resp.statusCode == 200) {
            final data = jsonDecode(resp.body) as Map<String, dynamic>;
            effectiveEmail = (data['email'] as String? ?? '')
                .trim()
                .toLowerCase();
          }
        } catch (e, st) {
          AppLogger.debug('Falha ao ler userinfo no warmUp da Splash: $e', st);
        }
      }

      final nowPlus55 = DateTime.now().add(const Duration(minutes: 55));
      var matchedPrimary = false;
      for (final acc in gmailNeedingRefresh) {
        if (effectiveEmail.isEmpty ||
            acc.email.trim().toLowerCase() == effectiveEmail) {
          await _tokenStore.saveTokenBundle(
            acc.id,
            OAuthTokenBundle(
              accessToken: token,
              expiresAt: nowPlus55,
              scopes: combinedScopes,
            ),
          );
          if (primaryAccountId == null || acc.id == primaryAccountId) {
            matchedPrimary = true;
          }
        }
      }
      if (includeCalendar && (matchedPrimary || effectiveEmail.isEmpty)) {
        await _tokenStore.saveNamedTokenBundle(
          calendarTokenBundleKey,
          OAuthTokenBundle(
            accessToken: token,
            expiresAt: nowPlus55,
            scopes: combinedScopes,
          ),
        );
      }
      return true;
    }

    // 1. Tentativa silenciosa primeiro (zero UI)
    try {
      final headers = await _googleSignIn.authorizationClient
          .authorizationHeaders(combinedScopes, promptIfNecessary: false)
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
      final silentToken = _extractBearerToken(headers);
      if (await saveTokenForConnectedServices(silentToken)) {
        return true;
      }
    } catch (e, st) {
      AppLogger.debug(
        'Warm-up silencioso Google na Splash não obteve token: $e',
        st,
      );
    }

    // 2. Uma única tentativa lightweight (One-Tap / FedCM) na Splash por sessão
    if (!GoogleSignInInitializer.hasPromptedWebSession) {
      GoogleSignInInitializer.markWebSessionPrompted();
      try {
        final account = await _googleSignIn
            .attemptLightweightAuthentication()
            ?.timeout(const Duration(seconds: 4), onTimeout: () => null);
        if (account != null) {
          final headers = await account.authorizationClient
              .authorizationHeaders(combinedScopes, promptIfNecessary: false)
              .timeout(const Duration(seconds: 3), onTimeout: () => null);
          final tok = _extractBearerToken(headers);
          if (await saveTokenForConnectedServices(
            tok,
            signedEmail: account.email,
          )) {
            return true;
          }
        }
      } catch (e, st) {
        AppLogger.debug(
          'Warm-up lightweight Google na Splash encerrado sem sessão: $e',
          st,
        );
      }
    }
    return false;
  }

  /// Retorna um token de acesso válido, renovando silenciosamente ou interativamente (se permitido)
  Future<String?> getValidAccessToken(
    String accountId, {
    List<String>? requiredScopes,
    bool allowInteractiveRefresh = false,
  }) async {
    final bundle = await _tokenStore.readTokenBundle(accountId);
    final neededScopes = <String>{
      ...defaultScopes,
      if (bundle != null) ...bundle.scopes,
      ...?requiredScopes,
    }.toList();
    final coversRequired =
        requiredScopes == null ||
        requiredScopes.isEmpty ||
        GoogleMasterAccountService.bundleCoversScopes(bundle, requiredScopes);

    if (bundle != null &&
        !bundle.isExpiredOrExpiringSoon &&
        bundle.accessToken.isNotEmpty &&
        coversRequired) {
      return bundle.accessToken;
    }

    await _ensureInitialized();

    Future<String?> saveAndReturn(String? newToken) async {
      if (newToken == null || newToken.isEmpty) return null;
      final updated = OAuthTokenBundle(
        accessToken: newToken,
        refreshToken: bundle?.refreshToken,
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        scopes: neededScopes,
      );
      await _tokenStore.saveTokenBundle(accountId, updated);
      return newToken;
    }

    try {
      if (kIsWeb) {
        // 1. Renovação estritamente silenciosa na Web (NÃO dispara FedCM One-Tap
        // nem popup de escolha de conta ao apenas clicar em um e-mail).
        try {
          final headers = await _googleSignIn.authorizationClient
              .authorizationHeaders(neededScopes, promptIfNecessary: false);
          final saved = await saveAndReturn(_extractBearerToken(headers));
          if (saved != null) return saved;
        } catch (e, st) {
          AppLogger.debug(
            'Renovação silenciosa Web do Gmail indisponível no momento: $e',
            st,
          );
        }

        // 2. Interativo (apenas quando acionado explicitamente pelo usuário)
        if (allowInteractiveRefresh) {
          try {
            final headers = await _googleSignIn.authorizationClient
                .authorizationHeaders(neededScopes, promptIfNecessary: true);
            final saved = await saveAndReturn(_extractBearerToken(headers));
            if (saved != null) return saved;
          } catch (e, st) {
            AppLogger.debug(
              'Falha na reautorização direta GIS Web; tentando authenticate(): $e',
              st,
            );
          }

          try {
            final account =
                await _googleSignIn.attemptLightweightAuthentication() ??
                await _googleSignIn.authenticate(scopeHint: neededScopes);
            final headers = await account.authorizationClient
                .authorizationHeaders(neededScopes, promptIfNecessary: true);
            final saved = await saveAndReturn(_extractBearerToken(headers));
            if (saved != null) return saved;
          } catch (e, st) {
            AppLogger.warning(
              'Falha ao renovar sessão Web do Gmail interativamente',
              e,
              st,
            );
          }
        }
      } else {
        // Mobile silencioso
        if (bundle == null && !allowInteractiveRefresh) {
          return null;
        }
        final account = await _googleSignIn.attemptLightweightAuthentication();
        if (account != null) {
          String? newToken;
          try {
            final headers = await account.authorizationClient
                .authorizationHeaders(neededScopes, promptIfNecessary: false);
            newToken = _extractBearerToken(headers);
          } catch (_) {}
          final saved = await saveAndReturn(newToken);
          if (saved != null) return saved;
        }

        // Mobile interativo se permitido
        if (allowInteractiveRefresh) {
          try {
            final authenticated = await _googleSignIn.authenticate(
              scopeHint: neededScopes,
            );
            final headers = await authenticated.authorizationClient
                .authorizationHeaders(neededScopes, promptIfNecessary: true);
            final saved = await saveAndReturn(_extractBearerToken(headers));
            if (saved != null) return saved;
          } catch (e, st) {
            AppLogger.warning(
              'Falha ao renovar sessão mobile do Gmail interativamente',
              e,
              st,
            );
          }
        }
      }
    } catch (e, st) {
      AppLogger.warning('Erro inesperado ao renovar token do Gmail', e, st);
    }

    // Fallback: se ainda estiver dentro do prazo real de expiração e cobrir os escopos
    if (coversRequired &&
        bundle != null &&
        DateTime.now().isBefore(bundle.expiresAt) &&
        bundle.accessToken.isNotEmpty) {
      return bundle.accessToken;
    }
    if (!coversRequired || bundle == null || bundle.isExpired) {
      return null;
    }
    return bundle.accessToken.isNotEmpty ? bundle.accessToken : null;
  }

  /// Decodificador Base64Url resiliente que repara padding ausente
  static Uint8List decodeBase64UrlBytes(String input) {
    var clean = input.replaceAll('-', '+').replaceAll('_', '/').trim();
    final remainder = clean.length % 4;
    if (remainder > 0) {
      clean += '=' * (4 - remainder);
    }
    return base64.decode(clean);
  }

  /// Decodifica string Base64Url resiliente para UTF-8
  static String decodeBase64UrlString(String input) {
    if (input.isEmpty) return '';
    try {
      return utf8.decode(decodeBase64UrlBytes(input), allowMalformed: true);
    } catch (_) {
      return '';
    }
  }

  /// Mapeia labels do Gmail para as pastas de exibição do Field Assistant
  static String mapLabelToFolderName(List<String> labelIds) {
    if (labelIds.contains('DRAFT')) return 'Rascunhos';
    if (labelIds.contains('SENT')) return 'Enviadas';
    if (labelIds.contains('TRASH')) return 'Lixeira';
    if (labelIds.contains('SPAM')) return 'Spam';
    return 'Caixa de Entrada';
  }

  /// Garante um token com escopos obrigatórios do Gmail antes de chamar a Gmail API.
  Future<String> _requireGmailToken(
    String accountId, {
    bool allowInteractiveRefresh = false,
    String? accountEmail,
    List<String> requiredScopes = defaultScopes,
  }) async {
    final token = await getValidAccessToken(
      accountId,
      requiredScopes: requiredScopes,
      allowInteractiveRefresh: allowInteractiveRefresh,
    );
    if (token != null && token.isNotEmpty) {
      return token;
    }

    final bundle = await _tokenStore.readTokenBundle(accountId);
    if (bundle != null &&
        bundle.scopes.isNotEmpty &&
        !GoogleMasterAccountService.bundleCoversScopes(
          bundle,
          requiredScopes,
        )) {
      throw GmailScopeAuthorizationRequiredException(
        'A conta Google conectada ainda não concedeu todas as permissões do Gmail (403 — escopo insuficiente). Toque em "Reautorizar" e aceite o acesso ao Gmail.',
        accountId: accountId,
        accountEmail: accountEmail,
        missingScopes: requiredScopes,
      );
    }
    throw Exception(
      'Conta Gmail não autenticada ou token expirado. Reconecte nas Configurações.',
    );
  }

  /// Força reautorização interativa dos escopos do Gmail limpando cache obsoleto.
  Future<OAuthTokenBundle?> reauthorizeAccountScopes({
    required String accountId,
    List<String>? scopes,
  }) async {
    final targetScopes = (scopes != null && scopes.isNotEmpty)
        ? scopes
        : defaultScopes;
    final previous = await _tokenStore.readTokenBundle(accountId);
    final res = await authenticateUser(
      scopes: targetScopes,
      clearCachedAccessToken: previous?.accessToken,
    );
    if (res == null) return null;
    await _tokenStore.saveTokenBundle(accountId, res.tokenBundle);
    return res.tokenBundle;
  }

  static ({String reason, String message, String status}) _parseGoogleApiError(
    String raw,
  ) {
    final jsonStart = raw.indexOf('{');
    if (jsonStart >= 0) {
      try {
        final decoded = jsonDecode(raw.substring(jsonStart));
        if (decoded is Map) {
          final errObj = decoded['error'];
          if (errObj is Map) {
            final status = errObj['status']?.toString() ?? '';
            final message = errObj['message']?.toString() ?? '';
            var reason = '';
            final errors = errObj['errors'];
            if (errors is List && errors.isNotEmpty && errors.first is Map) {
              reason = (errors.first as Map)['reason']?.toString() ?? '';
            }
            if (reason.isEmpty) {
              final details = errObj['details'];
              if (details is List) {
                for (final d in details) {
                  if (d is Map && d['reason'] != null) {
                    reason = d['reason'].toString();
                    break;
                  }
                }
              }
            }
            return (reason: reason, message: message, status: status);
          }
        }
      } catch (e, st) {
        AppLogger.debug('Falha ao extrair JSON de erro da Gmail API: $e', st);
      }
    }
    return (reason: '', message: '', status: '');
  }

  static Never _throwDescriptiveGmailError(
    String error, {
    String? accountId,
    String? accountEmail,
  }) {
    final parsed = _parseGoogleApiError(error);
    final lower = error.toLowerCase();
    final combinedLower =
        '$lower ${parsed.reason.toLowerCase()} ${parsed.status.toLowerCase()} ${parsed.message.toLowerCase()}';

    if (combinedLower.contains('access_token_scope_insufficient') ||
        combinedLower.contains('insufficientpermissions') ||
        combinedLower.contains('insufficient authentication scopes')) {
      throw GmailScopeAuthorizationRequiredException(
        'Acesso à Gmail API negado (403 — Escopo insuficiente): a conta Google não possui permissão ativa do Gmail. Toque em "Reautorizar" para conceder acesso ao Gmail.',
        accountId: accountId,
        accountEmail: accountEmail,
        missingScopes: defaultScopes,
      );
    }

    if (combinedLower.contains('ratelimitexceeded') ||
        combinedLower.contains('userratelimitexceeded') ||
        combinedLower.contains('dailylimitexceeded') ||
        combinedLower.contains('quotaexceeded')) {
      final detail = parsed.message.isNotEmpty ? parsed.message : parsed.reason;
      throw Exception(
        'Limite temporário da Gmail API atingido (403${detail.isNotEmpty ? ' — $detail' : ''}). Aguarde alguns minutos e sincronize novamente.',
      );
    }

    if (combinedLower.contains('service_disabled') ||
        combinedLower.contains('accessnotconfigured') ||
        combinedLower.contains('has not been used in project') ||
        combinedLower.contains('it is disabled')) {
      final detail = parsed.message.isNotEmpty
          ? parsed.message
          : 'Gmail API desativada no projeto Cloud Console.';
      throw Exception(
        'Acesso à Gmail API negado (403): $detail Certifique-se de ativar a "Gmail API" no Google Cloud Console.',
      );
    }

    if (error.contains('403') || error.contains('PERMISSION_DENIED')) {
      final detail = parsed.message.isNotEmpty
          ? parsed.message
          : (parsed.reason.isNotEmpty ? parsed.reason : error);
      throw Exception(
        'Acesso à Gmail API negado (403): $detail. Certifique-se de ativar a "Gmail API" no Google Cloud Console, declarar os escopos do Gmail e cadastrar o usuário em Usuários de Teste.',
      );
    }
    if (error.contains('401') || error.contains('UNAUTHENTICATED')) {
      throw Exception(
        'Sessão do Gmail expirada ou não autorizada (401). Reconecte a conta nas Configurações.',
      );
    }
    throw Exception('Falha ao sincronizar Gmail: $error');
  }

  /// Sincroniza e busca mensagens de e-mail do Gmail com paginação real.
  ///
  /// Quando [knownMessageIds] contém o ID da mensagem, consulta apenas
  /// `format=metadata` para reconciliar estado (`isRead`, pasta e labels)
  /// sem baixar novamente corpo nem anexos.
  Future<List<JwEmailMessage>> fetchMessages({
    required String accountId,
    required String accountEmail,
    int maxResults = 200,
    bool allowInteractiveRefresh = false,
    Set<String> knownMessageIds = const {},
    List<String>? folderWarnings,
  }) async {
    final token = await _requireGmailToken(
      accountId,
      allowInteractiveRefresh: allowInteractiveRefresh,
      accountEmail: accountEmail,
    );

    final authHeaders = {
      'Authorization': 'Bearer $token',
      'Accept': 'application/json',
    };

    final labelsToSync = ['INBOX', 'SENT', 'DRAFT', 'SPAM', 'TRASH'];
    final seenMessageIds = <String>{};
    final messages = <JwEmailMessage>[];
    String? lastError;
    var successCalls = 0;

    int getLabelQuota(String labelId) {
      if (maxResults <= 30) {
        return (maxResults / labelsToSync.length).ceil().clamp(1, 30);
      }
      switch (labelId) {
        case 'INBOX':
        case 'SENT':
          return ((maxResults * 60) / 195).round().clamp(5, 100);
        default:
          return ((maxResults * 25) / 195).round().clamp(5, 50);
      }
    }

    for (final labelId in labelsToSync) {
      try {
        final labelQuota = getLabelQuota(labelId);
        final allMessageRefs = <Map<String, dynamic>>[];
        String? pageToken;
        var pageCount = 0;
        const maxPagesPerLabel = 10;

        do {
          pageCount++;
          final remaining = labelQuota - allMessageRefs.length;
          final pageSize = remaining.clamp(1, 50);
          var listUrl =
              'https://gmail.googleapis.com/gmail/v1/users/me/messages?labelIds=$labelId&maxResults=$pageSize';
          if (pageToken != null && pageToken.isNotEmpty) {
            listUrl += '&pageToken=$pageToken';
          }
          final listResp = await _httpClient.get(
            Uri.parse(listUrl),
            headers: authHeaders,
          );
          if (listResp.statusCode != 200) {
            lastError =
                'Gmail API HTTP ${listResp.statusCode}: ${listResp.body}';
            AppLogger.warning(
              'Falha ao listar mensagens da label $labelId: $lastError',
            );
            if (labelId == 'INBOX' && allMessageRefs.isEmpty) {
              if (listResp.statusCode == 403 &&
                  lastError.toLowerCase().contains('scope')) {
                await _tokenStore.deleteTokenBundle(accountId);
              }
              _throwDescriptiveGmailError(
                lastError,
                accountId: accountId,
                accountEmail: accountEmail,
              );
            }
            folderWarnings?.add('Gmail ($labelId): $lastError');
            break;
          }
          successCalls++;

          final listData = jsonDecode(listResp.body) as Map<String, dynamic>;
          final refs = listData['messages'] as List<dynamic>? ?? [];
          for (final r in refs) {
            if (r is Map) {
              allMessageRefs.add(Map<String, dynamic>.from(r));
            }
          }
          pageToken = listData['nextPageToken'] as String?;
        } while (pageToken != null &&
            pageToken.isNotEmpty &&
            allMessageRefs.length < labelQuota &&
            pageCount < maxPagesPerLabel);

        var fetchedForLabel = 0;
        String? lastMessageError;

        // Processa os detalhes das mensagens em lotes paralelos controlados (menor concorrência na Web)
        final batchSize = kIsWeb ? 4 : 6;
        for (var i = 0; i < allMessageRefs.length; i += batchSize) {
          final batch = allMessageRefs.sublist(
            i,
            (i + batchSize > allMessageRefs.length)
                ? allMessageRefs.length
                : i + batchSize,
          );

          final batchFutures = batch.map((ref) async {
            final id = ref['id'] as String?;
            if (id == null) return null;
            if (seenMessageIds.contains(id)) return null;
            seenMessageIds.add(id);

            final isKnown = knownMessageIds.contains(id);

            try {
              final msgUrl = isKnown
                  ? 'https://gmail.googleapis.com/gmail/v1/users/me/messages/$id?format=metadata&metadataHeaders=From&metadataHeaders=To&metadataHeaders=Subject&metadataHeaders=Date'
                  : 'https://gmail.googleapis.com/gmail/v1/users/me/messages/$id?format=full';
              final msgUri = Uri.parse(msgUrl);
              final msgResp = await _httpClient.get(
                msgUri,
                headers: authHeaders,
              );
              if (msgResp.statusCode == 200) {
                final msgData =
                    jsonDecode(msgResp.body) as Map<String, dynamic>;
                if (isKnown) {
                  return parseGmailMessage(
                    msgData,
                    accountEmail: accountEmail,
                    preferredFolder: mapLabelToFolderName([labelId]),
                  )?.copyWith(isMetadataOnly: true);
                }
                final parsed = await parseGmailMessageAsync(
                  msgData,
                  accountEmail: accountEmail,
                  preferredFolder: mapLabelToFolderName([labelId]),
                  authHeaders: authHeaders,
                  httpClient: _httpClient,
                );
                return parsed;
              } else {
                lastMessageError =
                    'HTTP ${msgResp.statusCode}: ${msgResp.body}';
                AppLogger.warning(
                  'Falha ao buscar mensagem $id: HTTP ${msgResp.statusCode}',
                );
              }
            } catch (e, st) {
              lastMessageError = e.toString();
              AppLogger.warning(
                'Erro ao processar mensagem Gmail $id: $e',
                e,
                st,
              );
            }
            return null;
          });

          final results = await Future.wait(batchFutures);
          for (final parsed in results) {
            if (parsed != null) {
              messages.add(parsed);
              fetchedForLabel++;
            }
          }
          if (kIsWeb) {
            await Future<void>.delayed(Duration.zero);
          }
        }

        final currentMsgError = lastMessageError;
        if (allMessageRefs.isNotEmpty &&
            fetchedForLabel == 0 &&
            currentMsgError != null) {
          AppLogger.error(
            'Todas as mensagens listadas para a label $labelId falharam ao baixar: $currentMsgError',
          );
          _throwDescriptiveGmailError(
            currentMsgError,
            accountId: accountId,
            accountEmail: accountEmail,
          );
        }
      } catch (e, st) {
        if (labelId == 'INBOX') rethrow;
        lastError = e.toString();
        folderWarnings?.add('Gmail ($labelId): $lastError');
        AppLogger.warning(
          'Erro na chamada da label $labelId do Gmail: $e',
          e,
          st,
        );
      }
    }

    if (successCalls == 0 && lastError != null) {
      _throwDescriptiveGmailError(
        lastError,
        accountId: accountId,
        accountEmail: accountEmail,
      );
    }

    return messages;
  }

  /// Faz o parsing de um payload JSON de mensagem do Gmail para `JwEmailMessage`
  static JwEmailMessage? parseGmailMessage(
    Map<String, dynamic> msgData, {
    required String accountEmail,
    String? preferredFolder,
  }) {
    final id = msgData['id'] as String?;
    if (id == null) return null;

    final labelIds =
        (msgData['labelIds'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];
    final isDraft = labelIds.contains('DRAFT');
    final isRead = !labelIds.contains('UNREAD');
    final folderName = preferredFolder ?? mapLabelToFolderName(labelIds);

    final payload = msgData['payload'] as Map<String, dynamic>? ?? {};
    final headersList = payload['headers'] as List<dynamic>? ?? [];
    final headers = <String, String>{};
    for (final h in headersList) {
      if (h is Map && h['name'] != null && h['value'] != null) {
        headers[(h['name'] as String).toLowerCase()] = h['value'] as String;
      }
    }

    final subject = headers['subject'] ?? '(Sem assunto)';
    final from = headers['from'] ?? accountEmail;
    final to = headers['to'] ?? '';
    final ccRaw = headers['cc'] ?? '';
    final bccRaw = headers['bcc'] ?? '';
    final cc = ccRaw.isNotEmpty
        ? ccRaw
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList()
        : <String>[];
    final bcc = bccRaw.isNotEmpty
        ? bccRaw
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList()
        : <String>[];

    DateTime date = DateTime.now();
    final internalDate = msgData['internalDate'] as String?;
    if (internalDate != null) {
      final millis = int.tryParse(internalDate);
      if (millis != null) {
        date = DateTime.fromMillisecondsSinceEpoch(millis);
      }
    } else if (headers['date'] != null) {
      date = DateTime.tryParse(headers['date']!) ?? DateTime.now();
    }

    // Extração recursiva de corpo e anexos
    final bodyTexts = <String>[];
    final bodyHtmls = <String>[];
    final attachments = <Map<String, dynamic>>[];

    void parsePart(Map<String, dynamic> part) {
      final mimeType = (part['mimeType'] as String? ?? '').toLowerCase().trim();
      final filename = part['filename'] as String? ?? '';
      final body = part['body'] as Map<String, dynamic>? ?? {};
      final attachmentId = body['attachmentId'] as String?;
      final size = body['size'] as int? ?? 0;
      final data = body['data'] as String?;

      final partHeadersList = part['headers'] as List<dynamic>? ?? [];
      String? contentId;
      var isInline = false;
      for (final ph in partHeadersList) {
        if (ph is Map && ph['name'] != null && ph['value'] != null) {
          final hName = ph['name'].toString().toLowerCase().trim();
          final hVal = ph['value'].toString().trim();
          if (hName == 'content-id') {
            contentId = hVal.replaceAll(RegExp(r'^<|>$'), '').trim();
          } else if (hName == 'content-disposition') {
            if (hVal.toLowerCase().contains('inline')) {
              isInline = true;
            }
          }
        }
      }
      if (contentId != null && contentId.isNotEmpty) {
        isInline = true;
      }

      if (filename.isNotEmpty || attachmentId != null || contentId != null) {
        Uint8List? rawBytes;
        String? base64Str;
        if (data != null && data.isNotEmpty) {
          rawBytes = decodeBase64UrlBytes(data);
          base64Str = base64.encode(rawBytes);
        }
        attachments.add({
          'name': filename.isNotEmpty ? filename : (contentId ?? 'anexo'),
          'attachmentId': attachmentId ?? '',
          'size': size > 0 ? size : (rawBytes?.length ?? 0),
          'contentType': mimeType.isNotEmpty
              ? mimeType
              : 'application/octet-stream',
          'mimeType': mimeType.isNotEmpty
              ? mimeType
              : 'application/octet-stream',
          'isInline': isInline,
          'contentId': contentId,
          'base64': base64Str,
          'type': _determineFileType(filename, mimeType),
          'rawBytes': rawBytes,
        });
      } else if (mimeType == 'text/plain' && data != null) {
        bodyTexts.add(decodeBase64UrlString(data));
      } else if (mimeType == 'text/html' && data != null) {
        bodyHtmls.add(decodeBase64UrlString(data));
      }

      final subparts = part['parts'] as List<dynamic>?;
      if (subparts != null) {
        for (final sp in subparts) {
          if (sp is Map<String, dynamic>) {
            parsePart(sp);
          } else if (sp is Map) {
            parsePart(Map<String, dynamic>.from(sp));
          }
        }
      }
    }

    parsePart(payload);

    final rawBodyText = bodyTexts.join('\n\n').trim();
    final bodyHtml = bodyHtmls.isNotEmpty ? bodyHtmls.join('\n') : null;
    final bodyText = rawBodyText.isNotEmpty
        ? rawBodyText
        : (bodyHtml != null
              ? EmailHtmlSanitizer.extractPlainText(bodyHtml)
              : '');

    final numericUid =
        int.tryParse(id.replaceAll(RegExp(r'\D'), '')) ??
        (id.hashCode.abs() % 1000000000);

    return JwEmailMessage(
      id: id,
      remoteUid: numericUid,
      folderId: folderName,
      folderName: folderName,
      subject: subject,
      from: from,
      to: to,
      cc: cc,
      bcc: bcc,
      accountEmail: accountEmail,
      date: date,
      bodyText: bodyText.isNotEmpty
          ? bodyText
          : (bodyHtml != null
                ? bodyHtml.replaceAll(RegExp(r'<[^>]*>'), '')
                : ''),
      bodyHtml: bodyHtml,
      attachments: attachments,
      isRead: isRead,
      isDraft: isDraft,
      labels: labelIds,
    );
  }

  /// Faz o parsing de um payload JSON de mensagem do Gmail e baixa automaticamente anexos inline ou pequenos (<= 2MB)
  static Future<JwEmailMessage?> parseGmailMessageAsync(
    Map<String, dynamic> msgData, {
    required String accountEmail,
    String? preferredFolder,
    Map<String, String>? authHeaders,
    http.Client? httpClient,
  }) async {
    final msg = parseGmailMessage(
      msgData,
      accountEmail: accountEmail,
      preferredFolder: preferredFolder,
    );
    if (msg == null) return null;
    if (authHeaders == null || httpClient == null || msg.attachments.isEmpty) {
      return msg;
    }

    const maxSingleBytes = 2 * 1024 * 1024; // 2 MB
    const maxCumulativeBytes = 5 * 1024 * 1024; // 5 MB
    var cumulative = 0;

    for (final att in msg.attachments) {
      final size = att['size'] as int? ?? 0;
      if (att['rawBytes'] != null) {
        cumulative += size;
      }
    }

    final enrichedAttachments = <Map<String, dynamic>>[];
    for (final att in msg.attachments) {
      final copy = Map<String, dynamic>.from(att);
      final isInline = copy['isInline'] as bool? ?? false;
      final size = copy['size'] as int? ?? 0;
      final attId = copy['attachmentId'] as String? ?? '';
      final hasBytes = copy['rawBytes'] != null;

      if (!hasBytes &&
          attId.isNotEmpty &&
          (isInline || size <= maxSingleBytes) &&
          (cumulative + size <= maxCumulativeBytes)) {
        try {
          final encodedMsgId = Uri.encodeComponent(_stripEmailPrefix(msg.id));
          final encodedAttId = Uri.encodeComponent(attId);
          final uri = Uri.parse(
            'https://gmail.googleapis.com/gmail/v1/users/me/messages/$encodedMsgId/attachments/$encodedAttId',
          );
          final resp = await httpClient.get(uri, headers: authHeaders);
          if (resp.statusCode == 200) {
            final dataMap = jsonDecode(resp.body) as Map<String, dynamic>;
            final rawData = dataMap['data'] as String?;
            if (rawData != null && rawData.isNotEmpty) {
              final bytes = decodeBase64UrlBytes(rawData);
              copy['rawBytes'] = bytes;
              copy['base64'] = base64.encode(bytes);
              cumulative += bytes.length;
            }
          }
        } catch (e, st) {
          AppLogger.warning(
            'Falha ao baixar anexo inline/pequeno Gmail $attId: $e',
            e,
            st,
          );
        }
      }
      enrichedAttachments.add(copy);
    }

    return JwEmailMessage(
      id: msg.id,
      remoteUid: msg.remoteUid,
      folderId: msg.folderId,
      folderName: msg.folderName,
      subject: msg.subject,
      from: msg.from,
      to: msg.to,
      cc: msg.cc,
      bcc: msg.bcc,
      accountEmail: msg.accountEmail,
      date: msg.date,
      bodyText: msg.bodyText,
      bodyHtml: msg.bodyHtml,
      attachments: enrichedAttachments,
      isRead: msg.isRead,
      isDraft: msg.isDraft,
      labels: msg.labels,
      isHubCommunication: msg.isHubCommunication,
      hubType: msg.hubType,
    );
  }

  static String _stripEmailPrefix(String id) =>
      id.startsWith('email_') ? id.substring(6) : id;

  /// Atualiza status de leitura (`UNREAD`) na Gmail REST API.
  Future<bool> markMessageRead({
    required String accountId,
    required String messageId,
    required bool isRead,
    bool allowInteractiveRefresh = false,
  }) async {
    final token = await _requireGmailToken(
      accountId,
      allowInteractiveRefresh: allowInteractiveRefresh,
    );
    final rawId = Uri.encodeComponent(_stripEmailPrefix(messageId));
    final uri = Uri.parse(
      'https://gmail.googleapis.com/gmail/v1/users/me/messages/$rawId/modify',
    );
    final resp = await _httpClient.post(
      uri,
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode(
        isRead
            ? {
                'removeLabelIds': ['UNREAD'],
              }
            : {
                'addLabelIds': ['UNREAD'],
              },
      ),
    );
    if (resp.statusCode == 200) return true;
    _throwDescriptiveGmailError(
      'HTTP ${resp.statusCode}: ${resp.body}',
      accountId: accountId,
    );
  }

  /// Move mensagem no Gmail entre pastas (`Caixa de Entrada`, `Enviadas`, `Spam`, `Lixeira`).
  Future<bool> moveMessageToFolder({
    required String accountId,
    required String messageId,
    required String targetFolderName,
    bool allowInteractiveRefresh = false,
  }) async {
    final token = await _requireGmailToken(
      accountId,
      allowInteractiveRefresh: allowInteractiveRefresh,
    );
    final rawId = Uri.encodeComponent(_stripEmailPrefix(messageId));
    final headers = {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    };

    if (targetFolderName == 'Lixeira') {
      final resp = await _httpClient.post(
        Uri.parse(
          'https://gmail.googleapis.com/gmail/v1/users/me/messages/$rawId/trash',
        ),
        headers: headers,
      );
      if (resp.statusCode == 200) return true;
      _throwDescriptiveGmailError(
        'HTTP ${resp.statusCode}: ${resp.body}',
        accountId: accountId,
      );
    }

    // Garante saída da Lixeira antes de aplicar outra label
    final untrashResp = await _httpClient.post(
      Uri.parse(
        'https://gmail.googleapis.com/gmail/v1/users/me/messages/$rawId/untrash',
      ),
      headers: headers,
    );
    if (untrashResp.statusCode != 200 &&
        untrashResp.statusCode != 400 &&
        untrashResp.statusCode != 404) {
      _throwDescriptiveGmailError(
        'HTTP ${untrashResp.statusCode}: ${untrashResp.body}',
        accountId: accountId,
      );
    }

    final List<String> addLabels;
    final List<String> removeLabels;
    switch (targetFolderName) {
      case 'Spam':
        addLabels = ['SPAM'];
        removeLabels = ['INBOX'];
        break;
      case 'Enviadas':
      case 'Enviados':
        addLabels = ['SENT'];
        removeLabels = ['SPAM', 'INBOX'];
        break;
      case 'Caixa de Entrada':
      default:
        addLabels = ['INBOX'];
        removeLabels = ['SPAM'];
        break;
    }

    final resp = await _httpClient.post(
      Uri.parse(
        'https://gmail.googleapis.com/gmail/v1/users/me/messages/$rawId/modify',
      ),
      headers: headers,
      body: jsonEncode({
        'addLabelIds': addLabels,
        'removeLabelIds': removeLabels,
      }),
    );
    if (resp.statusCode == 200) return true;
    _throwDescriptiveGmailError(
      'HTTP ${resp.statusCode}: ${resp.body}',
      accountId: accountId,
    );
  }

  /// Move mensagem para Lixeira ou exclui permanentemente na Gmail REST API.
  Future<bool> deleteMessage({
    required String accountId,
    required String messageId,
    bool permanent = false,
    bool allowInteractiveRefresh = false,
  }) async {
    if (!permanent) {
      return moveMessageToFolder(
        accountId: accountId,
        messageId: messageId,
        targetFolderName: 'Lixeira',
        allowInteractiveRefresh: allowInteractiveRefresh,
      );
    }
    final token = await _requireGmailToken(
      accountId,
      allowInteractiveRefresh: allowInteractiveRefresh,
    );
    final rawId = Uri.encodeComponent(_stripEmailPrefix(messageId));
    final resp = await _httpClient.delete(
      Uri.parse(
        'https://gmail.googleapis.com/gmail/v1/users/me/messages/$rawId',
      ),
      headers: {'Authorization': 'Bearer $token'},
    );
    if (resp.statusCode == 200 ||
        resp.statusCode == 204 ||
        resp.statusCode == 404) {
      return true;
    }
    _throwDescriptiveGmailError(
      'HTTP ${resp.statusCode}: ${resp.body}',
      accountId: accountId,
    );
  }

  static String _determineFileType(String filename, String mimeType) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.pdf') || mimeType.contains('pdf')) return 'pdf';
    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.gif') ||
        mimeType.startsWith('image/')) {
      return 'image';
    }
    if (lower.endsWith('.doc') ||
        lower.endsWith('.docx') ||
        lower.endsWith('.txt') ||
        lower.endsWith('.rtf') ||
        mimeType.contains('word') ||
        mimeType.contains('document')) {
      return 'doc';
    }
    return 'file';
  }

  /// Download sob demanda de um anexo do Gmail
  Future<Uint8List> downloadAttachment({
    required String accountId,
    required String messageId,
    required String attachmentId,
    bool allowInteractiveRefresh = false,
  }) async {
    final token = await _requireGmailToken(
      accountId,
      allowInteractiveRefresh: allowInteractiveRefresh,
    );

    final encodedMsgId = Uri.encodeComponent(_stripEmailPrefix(messageId));
    final encodedAttId = Uri.encodeComponent(attachmentId);
    final uri = Uri.parse(
      'https://gmail.googleapis.com/gmail/v1/users/me/messages/$encodedMsgId/attachments/$encodedAttId',
    );
    final resp = await _httpClient.get(
      uri,
      headers: {'Authorization': 'Bearer $token', 'Accept': 'application/json'},
    );

    if (resp.statusCode != 200) {
      _throwDescriptiveGmailError(
        'HTTP ${resp.statusCode}: ${resp.body}',
        accountId: accountId,
      );
    }

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final rawBase64 = data['data'] as String? ?? '';
    return decodeBase64UrlBytes(rawBase64);
  }

  /// Envia um e-mail via Gmail REST API montando mensagem RFC 2822 e retorna o ID remoto gerado (se disponível).
  Future<String?> sendEmail({
    required String accountId,
    required String from,
    required List<String> to,
    List<String>? cc,
    List<String>? bcc,
    required String subject,
    String? bodyText,
    String? bodyHtml,
    List<Map<String, dynamic>>? attachments,
  }) async {
    final token = await _requireGmailToken(
      accountId,
      allowInteractiveRefresh: true,
      accountEmail: from,
    );

    final rfc2822 = buildRfc2822(
      from: from,
      to: to,
      cc: cc,
      bcc: bcc,
      subject: subject,
      bodyText: bodyText,
      bodyHtml: bodyHtml,
      attachments: attachments,
    );

    final bytes = utf8.encode(rfc2822);
    final rawBase64Url = base64Url.encode(bytes).replaceAll('=', '');

    final uri = Uri.parse(
      'https://gmail.googleapis.com/gmail/v1/users/me/messages/send',
    );
    final resp = await _httpClient.post(
      uri,
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'raw': rawBase64Url}),
    );

    if (resp.statusCode != 200 && resp.statusCode != 201) {
      _throwDescriptiveGmailError(
        'HTTP ${resp.statusCode}: ${resp.body}',
        accountId: accountId,
        accountEmail: from,
      );
    }

    if (resp.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map && decoded['id'] != null) {
          final id = decoded['id'].toString().trim();
          if (id.isNotEmpty) return id;
        }
      } catch (e, st) {
        AppLogger.debug(
          'Falha ao ler id retornado em sendEmail do Gmail: $e',
          st,
        );
      }
    }
    return null;
  }

  /// Constrói mensagem compatível com RFC 2822
  static String buildRfc2822({
    required String from,
    required List<String> to,
    List<String>? cc,
    List<String>? bcc,
    required String subject,
    String? bodyText,
    String? bodyHtml,
    List<Map<String, dynamic>>? attachments,
  }) {
    final buffer = StringBuffer();
    final boundaryMixed =
        '===_Mixed_Part_${DateTime.now().millisecondsSinceEpoch}_===';
    final boundaryAlt =
        '===_Alt_Part_${DateTime.now().millisecondsSinceEpoch}_===';
    final hasAttachments = attachments != null && attachments.isNotEmpty;
    final hasHtml = bodyHtml != null && bodyHtml.trim().isNotEmpty;

    String encodeHeader(String val) {
      final sanitized = val.replaceAll('\r', '').replaceAll('\n', '');
      final isAscii = RegExp(r'^[\x00-\x7F]*$').hasMatch(sanitized);
      if (isAscii) return sanitized;
      return '=?UTF-8?B?${base64.encode(utf8.encode(sanitized))}?=';
    }

    String formatRfcDate(DateTime dt) {
      final utc = dt.toUtc();
      const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      const months = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      String two(int n) => n.toString().padLeft(2, '0');
      return '${weekdays[utc.weekday - 1]}, ${two(utc.day)} ${months[utc.month - 1]} '
          '${utc.year} ${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)} +0000';
    }

    buffer.write('From: $from\r\n');
    buffer.write('To: ${to.join(', ')}\r\n');
    if (cc != null && cc.isNotEmpty) {
      buffer.write('Cc: ${cc.join(', ')}\r\n');
    }
    if (bcc != null && bcc.isNotEmpty) {
      buffer.write('Bcc: ${bcc.join(', ')}\r\n');
    }
    buffer.write('Subject: ${encodeHeader(subject)}\r\n');
    buffer.write('Date: ${formatRfcDate(DateTime.now())}\r\n');
    buffer.write('MIME-Version: 1.0\r\n');

    if (hasAttachments) {
      buffer.write(
        'Content-Type: multipart/mixed; boundary="$boundaryMixed"\r\n\r\n',
      );

      // Parte do conteúdo textual
      buffer.write('--$boundaryMixed\r\n');
      if (hasHtml) {
        buffer.write(
          'Content-Type: multipart/alternative; boundary="$boundaryAlt"\r\n\r\n',
        );
        buffer.write('--$boundaryAlt\r\n');
        buffer.write('Content-Type: text/plain; charset=UTF-8\r\n');
        buffer.write('Content-Transfer-Encoding: 8bit\r\n\r\n');
        buffer.write('${bodyText ?? ''}\r\n\r\n');
        buffer.write('--$boundaryAlt\r\n');
        buffer.write('Content-Type: text/html; charset=UTF-8\r\n');
        buffer.write('Content-Transfer-Encoding: 8bit\r\n\r\n');
        buffer.write('$bodyHtml\r\n\r\n');
        buffer.write('--$boundaryAlt--\r\n');
      } else {
        buffer.write('Content-Type: text/plain; charset=UTF-8\r\n');
        buffer.write('Content-Transfer-Encoding: 8bit\r\n\r\n');
        buffer.write('${bodyText ?? ''}\r\n\r\n');
      }

      // Anexos
      for (final att in attachments) {
        final name = att['name'] as String? ?? 'anexo';
        final mime =
            att['contentType'] as String? ?? 'application/octet-stream';
        final bytes =
            att['bytes'] as Uint8List? ??
            (att['rawBytes'] as Uint8List? ?? Uint8List(0));

        buffer.write('--$boundaryMixed\r\n');
        buffer.write('Content-Type: $mime; name="${encodeHeader(name)}"\r\n');
        buffer.write(
          'Content-Disposition: attachment; filename="${encodeHeader(name)}"\r\n',
        );
        buffer.write('Content-Transfer-Encoding: base64\r\n\r\n');

        final b64 = base64.encode(bytes);
        // Divide em linhas de 76 chars
        for (int i = 0; i < b64.length; i += 76) {
          final end = (i + 76 < b64.length) ? i + 76 : b64.length;
          buffer.write('${b64.substring(i, end)}\r\n');
        }
        buffer.write('\r\n');
      }

      buffer.write('--$boundaryMixed--\r\n');
    } else if (hasHtml) {
      buffer.write(
        'Content-Type: multipart/alternative; boundary="$boundaryAlt"\r\n\r\n',
      );
      buffer.write('--$boundaryAlt\r\n');
      buffer.write('Content-Type: text/plain; charset=UTF-8\r\n');
      buffer.write('Content-Transfer-Encoding: 8bit\r\n\r\n');
      buffer.write('${bodyText ?? ''}\r\n\r\n');
      buffer.write('--$boundaryAlt\r\n');
      buffer.write('Content-Type: text/html; charset=UTF-8\r\n');
      buffer.write('Content-Transfer-Encoding: 8bit\r\n\r\n');
      buffer.write('$bodyHtml\r\n\r\n');
      buffer.write('--$boundaryAlt--\r\n');
    } else {
      buffer.write('Content-Type: text/plain; charset=UTF-8\r\n');
      buffer.write('Content-Transfer-Encoding: 8bit\r\n\r\n');
      buffer.write('${bodyText ?? ''}\r\n');
    }

    return buffer.toString();
  }
}
