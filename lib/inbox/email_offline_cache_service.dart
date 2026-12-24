import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../core/app_logger.dart';
import '../database/app_database.dart';
import '../sync/media_bytes.dart';

class OfflineCachedAssetRef {
  final String key;
  final String fileName;
  final String mimeType;
  final String location; // caminho em disco (Nativo) ou chave KV (Web)
  final bool storedInKv;
  final String sha256;
  final int sizeBytes;
  final DateTime cachedAt;

  const OfflineCachedAssetRef({
    required this.key,
    required this.fileName,
    required this.mimeType,
    required this.location,
    required this.storedInKv,
    required this.sha256,
    required this.sizeBytes,
    required this.cachedAt,
  });

  Map<String, dynamic> toJson() => {
    'key': key,
    'fileName': fileName,
    'mimeType': mimeType,
    'location': location,
    'storedInKv': storedInKv,
    'sha256': sha256,
    'sizeBytes': sizeBytes,
    'cachedAt': cachedAt.toUtc().toIso8601String(),
  };

  static OfflineCachedAssetRef? fromJson(Map<String, dynamic> map) {
    final location = map['location']?.toString().trim() ?? '';
    if (location.isEmpty) return null;
    return OfflineCachedAssetRef(
      key: map['key']?.toString() ?? '',
      fileName: map['fileName']?.toString() ?? 'anexo',
      mimeType: map['mimeType']?.toString() ?? 'application/octet-stream',
      location: location,
      storedInKv: map['storedInKv'] as bool? ?? false,
      sha256: map['sha256']?.toString() ?? '',
      sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
      cachedAt:
          DateTime.tryParse(map['cachedAt']?.toString() ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
    );
  }
}

class OfflineEmailSnapshotStatus {
  final int cachedAttachmentCount;
  final int cachedImageCount;
  final int totalBytes;
  final DateTime? updatedAt;
  final List<String> failedImageUrls;
  final bool hadWebCorsLimitation;

  const OfflineEmailSnapshotStatus({
    required this.cachedAttachmentCount,
    required this.cachedImageCount,
    required this.totalBytes,
    this.updatedAt,
    this.failedImageUrls = const [],
    this.hadWebCorsLimitation = false,
  });

  bool get hasAnyOfflineData =>
      cachedAttachmentCount > 0 || cachedImageCount > 0;
}

/// Cache offline local (zero consumo de Supabase) para anexos e imagens de e-mails.
/// - Mobile/Desktop: grava arquivos criptografados em repouso pelo SO (`media_bytes.dart`).
/// - Web PWA: usa orçamento seguro em `app_kv_store` e sinaliza claramente limitações de CORS para `<img src="https://...">`.
class EmailOfflineCacheService {
  EmailOfflineCacheService._();

  static const String _manifestPrefix = 'email_offline_manifest_v1|';
  static const String _webBlobPrefix = 'email_offline_web_blob_v1|';
  static const int maxWebSingleBlobBytes = 3 * 1024 * 1024;
  static const int maxNativeRemoteImageBytes = 2 * 1024 * 1024;
  static const int maxRemoteImagesPerEmail = 25;

  static final RegExp _imgSrcRegex = RegExp(
    r"""<img\b[^>]*?\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)')""",
    caseSensitive: false,
  );

  static String manifestKey(String entryId) =>
      '$_manifestPrefix${entryId.trim()}';

  static String buildAttachmentCacheKey(
    Map<String, dynamic> attachment, {
    int index = 0,
  }) {
    final attId = (attachment['attachmentId'] ?? attachment['id'] ?? '')
        .toString()
        .trim();
    final fileRef = (attachment['fileReference'] ?? '').toString().trim();
    final name = (attachment['name'] ?? 'anexo_$index').toString().trim();
    if (attId.isNotEmpty) return 'id_$attId';
    if (fileRef.isNotEmpty) {
      return 'ref_${crypto.sha256.convert(utf8.encode(fileRef)).toString().substring(0, 16)}';
    }
    return 'idx_${index}_${crypto.sha256.convert(utf8.encode(name)).toString().substring(0, 12)}';
  }

  static String _sanitizeSegment(String value) {
    final cleaned = value.trim().replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return cleaned.isEmpty ? 'item' : cleaned;
  }

  static List<String> extractRemoteImageUrls(String html) {
    if (html.isEmpty) return const [];
    final seen = <String>{};
    final urls = <String>[];
    for (final match in _imgSrcRegex.allMatches(html)) {
      final raw = (match.group(1) ?? match.group(2) ?? '').trim();
      if (raw.isEmpty) continue;
      final lower = raw.toLowerCase();
      if (!lower.startsWith('https://') && !lower.startsWith('http://')) {
        continue;
      }
      if (seen.add(raw)) {
        urls.add(raw);
        if (urls.length >= maxRemoteImagesPerEmail) break;
      }
    }
    return urls;
  }

  static Future<Map<String, dynamic>> _loadRawManifest(
    AppDatabase db,
    String entryId,
  ) async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(manifestKey(entryId)))).getSingleOrNull();
    if (row == null || row.value.trim().isEmpty) {
      return {
        'attachments': <String, dynamic>{},
        'images': <String, dynamic>{},
      };
    }
    try {
      final decoded = jsonDecode(row.value);
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        map['attachments'] = map['attachments'] is Map
            ? Map<String, dynamic>.from(map['attachments'] as Map)
            : <String, dynamic>{};
        map['images'] = map['images'] is Map
            ? Map<String, dynamic>.from(map['images'] as Map)
            : <String, dynamic>{};
        return map;
      }
    } catch (_) {}
    return {'attachments': <String, dynamic>{}, 'images': <String, dynamic>{}};
  }

  static Future<void> _saveRawManifest(
    AppDatabase db,
    String entryId,
    Map<String, dynamic> manifest,
  ) async {
    manifest['updatedAt'] = DateTime.now().toUtc().toIso8601String();
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: manifestKey(entryId),
            value: jsonEncode(manifest),
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
  }

  static Future<OfflineCachedAssetRef> _persistBytes({
    required AppDatabase db,
    required String entryId,
    required String assetKey,
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
    bool forceKvForTesting = false,
  }) async {
    final sha = crypto.sha256.convert(bytes).toString();
    if (!kIsWeb && !forceKvForTesting) {
      String docsDir = '';
      try {
        docsDir = await resolveDefaultDocumentsDir();
      } catch (e, st) {
        AppLogger.debug(
          'Diretório de documentos indisponível; usando fallback KV local: $e',
          st,
        );
      }
      if (docsDir.isNotEmpty) {
        final safeName = '${sha.substring(0, 8)}_${_sanitizeSegment(fileName)}';
        final path = await saveMediaBytes(
          baseDir: docsDir,
          subDir: 'email_offline/${_sanitizeSegment(entryId)}',
          fileName: safeName,
          bytes: bytes,
          mimeType: mimeType,
        );
        if (path != null && path.isNotEmpty) {
          return OfflineCachedAssetRef(
            key: assetKey,
            fileName: fileName,
            mimeType: mimeType,
            location: path,
            storedInKv: false,
            sha256: sha,
            sizeBytes: bytes.length,
            cachedAt: DateTime.now().toUtc(),
          );
        }
      }
    }

    if (bytes.length > maxWebSingleBlobBytes) {
      throw StateError(
        'Arquivo excede o limite de cache local Web (${(maxWebSingleBlobBytes / (1024 * 1024)).toStringAsFixed(0)} MB). Use o envio ao Google Drive para arquivos maiores.',
      );
    }
    final kvKey =
        '$_webBlobPrefix${_sanitizeSegment(entryId)}|${_sanitizeSegment(assetKey)}';
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: kvKey,
            value: base64Encode(bytes),
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
    return OfflineCachedAssetRef(
      key: assetKey,
      fileName: fileName,
      mimeType: mimeType,
      location: kvKey,
      storedInKv: true,
      sha256: sha,
      sizeBytes: bytes.length,
      cachedAt: DateTime.now().toUtc(),
    );
  }

  static Future<Uint8List?> _readPersistedBytes(
    AppDatabase db,
    OfflineCachedAssetRef ref,
  ) async {
    if (ref.storedInKv) {
      final row = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals(ref.location))).getSingleOrNull();
      if (row == null || row.value.isEmpty) return null;
      return Uint8List.fromList(base64Decode(row.value));
    }
    if (!await localMediaExists(ref.location)) return null;
    return readMediaBytes(ref.location);
  }

  static Future<OfflineCachedAssetRef> cacheAttachmentBytes({
    required AppDatabase db,
    required String entryId,
    required String attachmentKey,
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
    bool forceKvForTesting = false,
  }) async {
    final ref = await _persistBytes(
      db: db,
      entryId: entryId,
      assetKey: attachmentKey,
      fileName: fileName,
      mimeType: mimeType,
      bytes: bytes,
      forceKvForTesting: forceKvForTesting,
    );
    final manifest = await _loadRawManifest(db, entryId);
    final atts = Map<String, dynamic>.from(manifest['attachments'] as Map);
    atts[attachmentKey] = ref.toJson();
    manifest['attachments'] = atts;
    await _saveRawManifest(db, entryId, manifest);
    return ref;
  }

  static Future<Uint8List?> readCachedAttachmentBytes({
    required AppDatabase db,
    required String entryId,
    required String attachmentKey,
  }) async {
    final manifest = await _loadRawManifest(db, entryId);
    final atts = manifest['attachments'] as Map<String, dynamic>;
    final rawRef = atts[attachmentKey];
    if (rawRef is! Map) return null;
    final ref = OfflineCachedAssetRef.fromJson(
      Map<String, dynamic>.from(rawRef),
    );
    if (ref == null) return null;
    final bytes = await _readPersistedBytes(db, ref);
    if (bytes != null && bytes.isNotEmpty) {
      return bytes;
    }
    return null;
  }

  static Future<bool> isAttachmentCached({
    required AppDatabase db,
    required String entryId,
    required String attachmentKey,
  }) async {
    final manifest = await _loadRawManifest(db, entryId);
    final atts = manifest['attachments'] as Map<String, dynamic>;
    final rawRef = atts[attachmentKey];
    if (rawRef is! Map) return false;
    final ref = OfflineCachedAssetRef.fromJson(
      Map<String, dynamic>.from(rawRef),
    );
    if (ref == null) return false;
    if (ref.storedInKv) {
      final row = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals(ref.location))).getSingleOrNull();
      return row != null && row.value.isNotEmpty;
    }
    return localMediaExists(ref.location);
  }

  static String? _inferImageMime(
    String? contentType,
    String url,
    Uint8List bytes,
  ) {
    final headerType = (contentType ?? '')
        .split(';')
        .first
        .trim()
        .toLowerCase();
    if (headerType.startsWith('image/')) return headerType;
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return 'image/gif';
    }
    final lowerUrl = url.toLowerCase();
    if (lowerUrl.contains('.png')) return 'image/png';
    if (lowerUrl.contains('.webp')) return 'image/webp';
    if (lowerUrl.contains('.jpg') || lowerUrl.contains('.jpeg')) {
      return 'image/jpeg';
    }
    return null;
  }

  /// Baixa e armazena imagens remotas `http(s)://` do corpo do e-mail localmente.
  static Future<OfflineEmailSnapshotStatus> cacheRemoteImagesForEmail({
    required AppDatabase db,
    required String entryId,
    required String html,
    http.Client? httpClient,
    bool forceKvForTesting = false,
  }) async {
    final urls = extractRemoteImageUrls(html);
    final manifest = await _loadRawManifest(db, entryId);
    final images = Map<String, dynamic>.from(manifest['images'] as Map);
    final failed = <String>[];
    var corsBlocked = false;

    final client = httpClient ?? http.Client();
    final ownsClient = httpClient == null;
    try {
      for (final url in urls) {
        if (images.containsKey(url)) continue;
        try {
          final resp = await client
              .get(Uri.parse(url))
              .timeout(const Duration(seconds: 10));
          if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) {
            failed.add(url);
            continue;
          }
          if (resp.bodyBytes.length > maxNativeRemoteImageBytes) {
            failed.add(url);
            continue;
          }
          final mime = _inferImageMime(
            resp.headers['content-type'],
            url,
            resp.bodyBytes,
          );
          if (mime == null) {
            failed.add(url);
            continue;
          }
          final urlHash = crypto.sha256
              .convert(utf8.encode(url))
              .toString()
              .substring(0, 14);
          final ext = mime.split('/').last.replaceAll('jpeg', 'jpg');
          final ref = await _persistBytes(
            db: db,
            entryId: entryId,
            assetKey: 'img_$urlHash',
            fileName: 'img_$urlHash.$ext',
            mimeType: mime,
            bytes: resp.bodyBytes,
            forceKvForTesting: forceKvForTesting,
          );
          images[url] = ref.toJson();
        } catch (e, st) {
          AppLogger.debug(
            'Não foi possível armazenar imagem externa do e-mail offline ($url): $e',
            st,
          );
          if (kIsWeb) corsBlocked = true;
          failed.add(url);
        }
      }
      manifest['images'] = images;
      await _saveRawManifest(db, entryId, manifest);
    } finally {
      if (ownsClient) client.close();
    }

    final status = await getStatus(db, entryId);
    return OfflineEmailSnapshotStatus(
      cachedAttachmentCount: status.cachedAttachmentCount,
      cachedImageCount: status.cachedImageCount,
      totalBytes: status.totalBytes,
      updatedAt: status.updatedAt,
      failedImageUrls: failed,
      hadWebCorsLimitation: corsBlocked,
    );
  }

  /// Injeta imagens já salvas no cache offline como `data:<mime>;base64,...`
  /// **somente em memória para exibição**, mantendo o SQLite e o Supabase leves.
  static Future<String> resolveOfflineHtmlWithCachedImages({
    required AppDatabase db,
    required String entryId,
    required String html,
  }) async {
    if (html.isEmpty) return html;
    final manifest = await _loadRawManifest(db, entryId);
    final images = manifest['images'] as Map<String, dynamic>;
    if (images.isEmpty) return html;

    var resolved = html;
    for (final entry in images.entries) {
      final url = entry.key;
      if (!resolved.contains(url)) continue;
      final rawRef = entry.value;
      if (rawRef is! Map) continue;
      final ref = OfflineCachedAssetRef.fromJson(
        Map<String, dynamic>.from(rawRef),
      );
      if (ref == null) continue;
      final bytes = await _readPersistedBytes(db, ref);
      if (bytes == null || bytes.isEmpty) continue;
      final dataUri = 'data:${ref.mimeType};base64,${base64Encode(bytes)}';
      resolved = resolved.replaceAll(url, dataUri);
    }
    return resolved;
  }

  static Future<OfflineEmailSnapshotStatus> getStatus(
    AppDatabase db,
    String entryId,
  ) async {
    final manifest = await _loadRawManifest(db, entryId);
    final atts = manifest['attachments'] as Map<String, dynamic>;
    final imgs = manifest['images'] as Map<String, dynamic>;
    var totalBytes = 0;
    for (final raw in [...atts.values, ...imgs.values]) {
      if (raw is Map && raw['sizeBytes'] is num) {
        totalBytes += (raw['sizeBytes'] as num).toInt();
      }
    }
    return OfflineEmailSnapshotStatus(
      cachedAttachmentCount: atts.length,
      cachedImageCount: imgs.length,
      totalBytes: totalBytes,
      updatedAt: DateTime.tryParse(manifest['updatedAt']?.toString() ?? ''),
    );
  }
}
