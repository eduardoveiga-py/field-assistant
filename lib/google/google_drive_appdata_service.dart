import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;

import '../core/google_master_account_service.dart';
import '../database/app_database.dart';
import '../inbox/gmail_oauth_service.dart';

typedef GoogleDriveTokenProvider = Future<String?> Function({bool interactive});

class GoogleDriveConnectionStatus {
  final bool connected;
  final String? email;
  final String? displayName;
  final int? storageUsedBytes;
  final int? storageLimitBytes;
  final String? errorMessage;

  const GoogleDriveConnectionStatus({
    required this.connected,
    this.email,
    this.displayName,
    this.storageUsedBytes,
    this.storageLimitBytes,
    this.errorMessage,
  });
}

class GoogleDriveBlobRef {
  final String fileId;
  final String name;
  final int sizeBytes;
  final String sha256;
  final DateTime? modifiedTime;

  const GoogleDriveBlobRef({
    required this.fileId,
    required this.name,
    required this.sizeBytes,
    required this.sha256,
    this.modifiedTime,
  });
}

class GoogleDriveFileSummary {
  final String fileId;
  final String name;
  final int sizeBytes;
  final DateTime? modifiedTime;
  final Map<String, String> appProperties;

  const GoogleDriveFileSummary({
    required this.fileId,
    required this.name,
    required this.sizeBytes,
    this.modifiedTime,
    this.appProperties = const {},
  });
}

class _GoogleDriveBearerClient extends http.BaseClient {
  final String _accessToken;
  final http.Client _inner;
  final bool _ownsInner;

  _GoogleDriveBearerClient(this._accessToken, {http.Client? inner})
    : _inner = inner ?? http.Client(),
      _ownsInner = inner == null;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['Authorization'] = 'Bearer $_accessToken';
    return _inner.send(request);
  }

  @override
  void close() {
    if (_ownsInner) {
      _inner.close();
    }
    super.close();
  }
}

/// Cliente Google Drive REST API v3 voltado exclusivamente à pasta privada
/// oculta do aplicativo (`appDataFolder`, escopo `drive.appdata`).
///
/// 100% compatível com Web PWA, iOS IPA, Android e Desktop (zero `dart:io`).
class GoogleDriveAppDataService {
  final GoogleDriveTokenProvider _tokenProvider;
  final http.Client? _httpClientOverride;

  GoogleDriveAppDataService({
    required this._tokenProvider,
    http.Client? httpClient,
  }) : _httpClientOverride = httpClient;

  /// Cria cliente conectado à **Conta Google Padrão** definida no banco local.
  factory GoogleDriveAppDataService.forPrimaryAccount(
    AppDatabase db, {
    GmailOAuthService? gmailService,
    http.Client? httpClient,
  }) {
    final effectiveGmail = gmailService ?? GmailOAuthService();
    return GoogleDriveAppDataService(
      httpClient: httpClient,
      tokenProvider: ({bool interactive = false}) async {
        final primary =
            await GoogleMasterAccountService.resolvePrimaryGoogleAccount(db);
        if (primary == null) return null;
        return effectiveGmail.getValidAccessToken(
          primary.id,
          requiredScopes: const [GoogleMasterAccountService.driveAppDataScope],
          allowInteractiveRefresh: interactive,
        );
      },
    );
  }

  Future<T> _withDriveApi<T>({
    required bool interactive,
    required Future<T> Function(drive.DriveApi api) fn,
  }) async {
    final token = await _tokenProvider(interactive: interactive);
    if (token == null || token.trim().isEmpty) {
      throw StateError(
        'Conta Google Padrão sem autorização ativa para Google Drive (drive.appdata).',
      );
    }

    final authClient = _GoogleDriveBearerClient(
      token.trim(),
      inner: _httpClientOverride,
    );
    try {
      final api = drive.DriveApi(authClient);
      return await fn(api);
    } finally {
      authClient.close();
    }
  }

  /// Verifica saúde da conexão Drive (`drive.appdata`) e cota do usuário.
  Future<GoogleDriveConnectionStatus> checkConnection({
    bool interactive = false,
  }) async {
    try {
      return await _withDriveApi(
        interactive: interactive,
        fn: (api) async {
          final about = await api.about.get(
            $fields: 'user(emailAddress,displayName),storageQuota(usage,limit)',
          );
          final usage = int.tryParse(about.storageQuota?.usage ?? '');
          final limit = int.tryParse(about.storageQuota?.limit ?? '');
          return GoogleDriveConnectionStatus(
            connected: true,
            email: about.user?.emailAddress,
            displayName: about.user?.displayName,
            storageUsedBytes: usage,
            storageLimitBytes: limit,
          );
        },
      );
    } catch (e) {
      return GoogleDriveConnectionStatus(
        connected: false,
        errorMessage: e.toString().replaceFirst(RegExp(r'^Exception:\s*'), ''),
      );
    }
  }

  /// Envia (ou atualiza) um blob cifrado em `appDataFolder`, retornando metadado + SHA-256.
  Future<GoogleDriveBlobRef> uploadEncryptedBlob({
    required String remoteName,
    required Uint8List encryptedBytes,
    String? existingFileId,
    Map<String, String>? appProperties,
    bool interactive = false,
  }) async {
    if (remoteName.trim().isEmpty) {
      throw ArgumentError.value(remoteName, 'remoteName', 'Nome inválido');
    }
    if (encryptedBytes.isEmpty) {
      throw ArgumentError.value(
        encryptedBytes,
        'encryptedBytes',
        'Blob vazio não pode ser enviado',
      );
    }

    final digest = crypto.sha256.convert(encryptedBytes).toString();
    final props = <String, String>{
      ...?appProperties,
      'fa_sha256': digest,
      'fa_v': '1',
    };

    return _withDriveApi(
      interactive: interactive,
      fn: (api) async {
        final media = drive.Media(
          Stream<List<int>>.value(encryptedBytes),
          encryptedBytes.length,
          contentType: 'application/octet-stream',
        );

        drive.File? updatedResult;
        if (existingFileId != null && existingFileId.trim().isNotEmpty) {
          // Nota API v3: nunca passar `parents` dentro de files.update.
          final updateMeta = drive.File()
            ..name = remoteName.trim()
            ..appProperties = props;
          try {
            updatedResult = await api.files.update(
              updateMeta,
              existingFileId.trim(),
              uploadMedia: media,
              $fields: 'id,name,size,modifiedTime,appProperties',
            );
          } on drive.DetailedApiRequestError catch (e) {
            if (e.status != 404) rethrow;
            // Se o fileId antigo foi removido no Drive, recria o blob com segurança.
          }
        }
        final drive.File result;
        if (updatedResult != null) {
          result = updatedResult;
        } else {
          final createMeta = drive.File()
            ..name = remoteName.trim()
            ..parents = ['appDataFolder']
            ..mimeType = 'application/octet-stream'
            ..appProperties = props;
          result = await api.files.create(
            createMeta,
            uploadMedia: drive.Media(
              Stream<List<int>>.value(encryptedBytes),
              encryptedBytes.length,
              contentType: 'application/octet-stream',
            ),
            $fields: 'id,name,size,modifiedTime,appProperties',
          );
        }

        final id = result.id;
        if (id == null || id.isEmpty) {
          throw StateError('Google Drive não retornou fileId após upload.');
        }

        return GoogleDriveBlobRef(
          fileId: id,
          name: result.name ?? remoteName.trim(),
          sizeBytes: int.tryParse(result.size ?? '') ?? encryptedBytes.length,
          sha256: digest,
          modifiedTime: result.modifiedTime,
        );
      },
    );
  }

  /// Baixa os bytes integrais de um blob cifrado em `appDataFolder`.
  Future<Uint8List> downloadEncryptedBlob(
    String fileId, {
    String? expectedSha256,
    bool interactive = false,
  }) async {
    if (fileId.trim().isEmpty) {
      throw ArgumentError.value(fileId, 'fileId', 'ID de arquivo vazio');
    }

    final bytes = await _withDriveApi(
      interactive: interactive,
      fn: (api) async {
        final response = await api.files.get(
          fileId.trim(),
          downloadOptions: drive.DownloadOptions.fullMedia,
        );
        if (response is! drive.Media) {
          throw StateError(
            'Resposta inesperada ao baixar arquivo do Google Drive.',
          );
        }
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          builder.add(chunk);
        }
        return builder.takeBytes();
      },
    );

    if (expectedSha256 != null && expectedSha256.trim().isNotEmpty) {
      final actual = crypto.sha256.convert(bytes).toString();
      if (actual != expectedSha256.trim().toLowerCase()) {
        throw StateError(
          'Falha de integridade SHA-256 no download do Google Drive ($fileId).',
        );
      }
    }

    return bytes;
  }

  /// Lista arquivos armazenados pelo app dentro de `appDataFolder`.
  Future<List<GoogleDriveFileSummary>> listAppDataFiles({
    String? exactName,
    int pageSize = 100,
    bool interactive = false,
  }) async {
    final safeName = exactName?.trim();
    final query = (safeName != null && safeName.isNotEmpty)
        ? "name = '${safeName.replaceAll("'", "\\'")}' and trashed = false"
        : 'trashed = false';

    return _withDriveApi(
      interactive: interactive,
      fn: (api) async {
        final items = <GoogleDriveFileSummary>[];
        String? pageToken;
        do {
          final list = await api.files.list(
            spaces: 'appDataFolder',
            q: query,
            pageSize: pageSize.clamp(1, 1000),
            pageToken: pageToken,
            $fields:
                'nextPageToken,files(id,name,size,modifiedTime,appProperties)',
          );
          for (final f in list.files ?? const <drive.File>[]) {
            if (f.id == null || f.id!.isEmpty) continue;
            items.add(
              GoogleDriveFileSummary(
                fileId: f.id!,
                name: f.name ?? '',
                sizeBytes: int.tryParse(f.size ?? '') ?? 0,
                modifiedTime: f.modifiedTime,
                appProperties: {
                  for (final entry
                      in (f.appProperties ?? const <String, String?>{}).entries)
                    if (entry.value != null) entry.key: entry.value!,
                },
              ),
            );
          }
          pageToken = list.nextPageToken;
        } while (pageToken != null && pageToken.isNotEmpty);
        return items;
      },
    );
  }

  /// Remove um blob em `appDataFolder` (trata 404 como já removido).
  Future<bool> deleteAppDataFile(
    String fileId, {
    bool interactive = false,
  }) async {
    if (fileId.trim().isEmpty) return false;
    return _withDriveApi(
      interactive: interactive,
      fn: (api) async {
        try {
          await api.files.delete(fileId.trim());
          return true;
        } on drive.DetailedApiRequestError catch (e) {
          if (e.status == 404) return true;
          rethrow;
        }
      },
    );
  }

  /// Calcula o SHA-256 hex em UTF-8 ou bytes brutos de forma consistente.
  static String sha256Hex(List<int> bytes) =>
      crypto.sha256.convert(bytes).toString();

  static String encodeManifestJson(Map<String, dynamic> manifest) =>
      jsonEncode(manifest);
}
