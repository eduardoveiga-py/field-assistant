import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show GZipDecoder, GZipEncoder;
import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' as drift;

import '../core/google_master_account_service.dart';
import '../database/app_database.dart';
import '../google/google_drive_appdata_service.dart';
import 'crypto/recovery_crypto.dart';

class GdriveMediaReference {
  final String tableName;
  final String entityId;
  final String bucket;
  final String mediaId;
  final String fileId;
  final String ownerEmail;
  final String sha256;
  final int sizeBytes;
  final DateTime updatedAt;

  const GdriveMediaReference({
    required this.tableName,
    required this.entityId,
    required this.bucket,
    required this.mediaId,
    required this.fileId,
    required this.ownerEmail,
    required this.sha256,
    required this.sizeBytes,
    required this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
    'tableName': tableName,
    'entityId': entityId,
    'bucket': bucket,
    'mediaId': mediaId,
    'fileId': fileId,
    'ownerEmail': ownerEmail,
    'sha256': sha256,
    'sizeBytes': sizeBytes,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  static GdriveMediaReference? fromJson(Map<String, dynamic> map) {
    final fileId = map['fileId']?.toString().trim() ?? '';
    if (fileId.isEmpty) return null;
    return GdriveMediaReference(
      tableName: map['tableName']?.toString() ?? '',
      entityId: map['entityId']?.toString() ?? '',
      bucket: map['bucket']?.toString() ?? '',
      mediaId: map['mediaId']?.toString() ?? '',
      fileId: fileId,
      ownerEmail: map['ownerEmail']?.toString() ?? '',
      sha256: map['sha256']?.toString() ?? '',
      sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
      updatedAt:
          DateTime.tryParse(map['updatedAt']?.toString() ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
    );
  }
}

/// Ponte de mídia E2EE entre o cofre criptográfico do Field Assistant e o
/// `appDataFolder` da **Conta Google Padrão**, zerando o consumo de Storage do Supabase.
///
/// Protocolo do blob gravado no Drive (`fa_<bucket>_<mediaId>.enc`):
/// - O payload bruto (com compressão GZip condicional quando reduz o tamanho)
///   é selado localmente com [RecoveryCrypto.seal] (`AES-256-GCM`,
///   `kind: 'gdrive-media-v1'`, `id: '$bucket:$mediaId'`).
/// - O Google Drive recebe apenas JSON/bytes opacos autenticados.
class GdriveE2eeMediaBridge {
  static const String _envelopeKind = 'gdrive-media-v1';
  static const String _refPrefix = 'gdrive_media_ref_v1|';
  static const String _pendingUploadPrefix = 'pending_drive_upload_v1|';

  final GoogleDriveAppDataService Function(AppDatabase db)? _driveFactory;

  const GdriveE2eeMediaBridge({this._driveFactory});

  static String refKvKey(String tableName, String entityId) =>
      '$_refPrefix${tableName.trim()}|${entityId.trim()}';

  static String pendingUploadKvKey(String tableName, String entityId) =>
      '$_pendingUploadPrefix${tableName.trim()}|${entityId.trim()}';

  GoogleDriveAppDataService _resolveDrive(AppDatabase db) =>
      _driveFactory != null
      ? _driveFactory(db)
      : GoogleDriveAppDataService.forPrimaryAccount(db);

  static String _sanitizeFileSegment(String input) {
    final cleaned = input.trim().replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return cleaned.isEmpty ? 'item' : cleaned;
  }

  /// Verifica se existe Conta Google Padrão configurada no aparelho.
  static Future<String?> resolvePrimaryEmailIfConfigured(AppDatabase db) async {
    final primary =
        await GoogleMasterAccountService.resolvePrimaryGoogleAccount(
          db,
          persistAutoSelection: false,
        );
    return primary?.email;
  }

  static Future<void> saveReference(
    AppDatabase db,
    GdriveMediaReference reference,
  ) async {
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: refKvKey(reference.tableName, reference.entityId),
            value: jsonEncode(reference.toJson()),
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
  }

  static Future<GdriveMediaReference?> loadReference(
    AppDatabase db,
    String tableName,
    String entityId,
  ) async {
    final row =
        await (db.select(db.appKvStore)
              ..where((t) => t.key.equals(refKvKey(tableName, entityId))))
            .getSingleOrNull();
    if (row == null || row.value.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(row.value);
      if (decoded is Map) {
        return GdriveMediaReference.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (_) {}
    return null;
  }

  static String remoteBlobFileName(String bucket, String mediaId) =>
      'fa_${_sanitizeFileSegment(bucket)}_${_sanitizeFileSegment(mediaId)}.enc';

  static Future<void> deleteReference(
    AppDatabase db,
    String tableName,
    String entityId,
  ) async {
    await (db.delete(
      db.appKvStore,
    )..where((t) => t.key.equals(refKvKey(tableName, entityId)))).go();
  }

  static Future<void> saveReferenceFromRemotePayload(
    AppDatabase db, {
    required String tableName,
    required String entityId,
    required Map<String, dynamic> remoteRecord,
  }) async {
    final storage =
        (remoteRecord['e2ee_media_storage'] ?? remoteRecord['e2eeMediaStorage'])
            ?.toString();
    if (storage != 'gdrive_appdata') {
      return;
    }
    final fileId =
        (remoteRecord['e2ee_drive_file_id'] ?? remoteRecord['e2eeDriveFileId'])
            ?.toString()
            .trim() ??
        '';
    if (fileId.isEmpty) return;
    final ref = GdriveMediaReference(
      tableName: tableName,
      entityId: entityId,
      bucket:
          (remoteRecord['e2ee_media_bucket'] ?? remoteRecord['e2eeMediaBucket'])
              ?.toString() ??
          tableName,
      mediaId:
          (remoteRecord['e2ee_media_id'] ?? remoteRecord['e2eeMediaId'])
              ?.toString() ??
          entityId,
      fileId: fileId,
      ownerEmail:
          (remoteRecord['e2ee_drive_owner_email'] ??
                  remoteRecord['e2eeDriveOwnerEmail'])
              ?.toString() ??
          '',
      sha256:
          (remoteRecord['e2ee_media_sha256'] ?? remoteRecord['e2eeMediaSha256'])
              ?.toString() ??
          '',
      sizeBytes:
          ((remoteRecord['e2ee_media_bytes'] ?? remoteRecord['e2eeMediaBytes'])
                  as num?)
              ?.toInt() ??
          0,
      updatedAt: DateTime.now().toUtc(),
    );
    await saveReference(db, ref);
  }

  static Future<void> markPendingDriveUpload(
    AppDatabase db, {
    required String tableName,
    required String entityId,
    required String bucket,
    required String mediaId,
  }) async {
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: pendingUploadKvKey(tableName, entityId),
            value: jsonEncode({
              'tableName': tableName,
              'entityId': entityId,
              'bucket': bucket,
              'mediaId': mediaId,
              'markedAt': DateTime.now().toUtc().toIso8601String(),
            }),
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
  }

  static Future<void> clearPendingDriveUpload(
    AppDatabase db,
    String tableName,
    String entityId,
  ) async {
    await (db.delete(db.appKvStore)
          ..where((t) => t.key.equals(pendingUploadKvKey(tableName, entityId))))
        .go();
  }

  static Future<bool> isPendingDriveUpload(
    AppDatabase db,
    String tableName,
    String entityId,
  ) async {
    final row =
        await (db.select(db.appKvStore)..where(
              (t) => t.key.equals(pendingUploadKvKey(tableName, entityId)),
            ))
            .getSingleOrNull();
    return row != null;
  }

  static Future<List<({String tableName, String entityId})>>
  listPendingDriveUploads(AppDatabase db) async {
    final rows = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.like('$_pendingUploadPrefix%'))).get();
    final items = <({String tableName, String entityId})>[];
    for (final row in rows) {
      final rest = row.key.substring(_pendingUploadPrefix.length);
      final sep = rest.indexOf('|');
      if (sep > 0 && sep + 1 < rest.length) {
        items.add((
          tableName: rest.substring(0, sep),
          entityId: rest.substring(sep + 1),
        ));
      }
    }
    return items;
  }

  /// Prepara o envelope AES-256-GCM (com prefixo GZip condicional).
  static Future<Uint8List> sealMediaBytes({
    required SecretKey key,
    required String owner,
    required String bucket,
    required String mediaId,
    required Uint8List plaintextBytes,
  }) async {
    Uint8List framed;
    final gzipped = Uint8List.fromList(GZipEncoder().encode(plaintextBytes));
    if (gzipped.length + 1 < plaintextBytes.length + 1) {
      framed = Uint8List(gzipped.length + 1)
        ..[0] = 0x01
        ..setRange(1, gzipped.length + 1, gzipped);
    } else {
      framed = Uint8List(plaintextBytes.length + 1)
        ..[0] = 0x00
        ..setRange(1, plaintextBytes.length + 1, plaintextBytes);
    }

    final box = await RecoveryCrypto.seal(
      key: key,
      owner: owner,
      kind: _envelopeKind,
      id: '$bucket:$mediaId',
      plaintext: framed,
    );
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'v': 1,
          'bucket': bucket,
          'mediaId': mediaId,
          'plaintextSha256': crypto.sha256.convert(plaintextBytes).toString(),
          'box': box,
        }),
      ),
    );
  }

  /// Abre e autentica o envelope AES-256-GCM baixado do Google Drive.
  static Future<Uint8List> openMediaBytes({
    required SecretKey key,
    required String owner,
    required String bucket,
    required String mediaId,
    required Uint8List sealedBytes,
  }) async {
    final decoded = jsonDecode(utf8.decode(sealedBytes));
    if (decoded is! Map) {
      throw const FormatException('Envelope Google Drive E2EE inválido.');
    }
    final env = Map<String, dynamic>.from(decoded);
    final rawBox = env['box'];
    if (rawBox is! Map) {
      throw const FormatException(
        'Box criptográfico ausente no envelope Drive.',
      );
    }
    final framed = await RecoveryCrypto.open(
      key: key,
      owner: owner,
      kind: _envelopeKind,
      id: '$bucket:$mediaId',
      envelope: Map<String, dynamic>.from(rawBox),
    );
    if (framed.isEmpty) {
      return Uint8List(0);
    }
    final flag = framed[0];
    final body = framed.sublist(1);
    final plaintext = flag == 0x01
        ? Uint8List.fromList(GZipDecoder().decodeBytes(body))
        : Uint8List.fromList(body);

    final expectedPlainSha = env['plaintextSha256']?.toString();
    if (expectedPlainSha != null && expectedPlainSha.isNotEmpty) {
      final actualPlainSha = crypto.sha256.convert(plaintext).toString();
      if (actualPlainSha != expectedPlainSha) {
        throw StateError(
          'Hash SHA-256 de conteúdo diverge após decifrar mídia do Google Drive.',
        );
      }
    }
    return plaintext;
  }

  /// Criptografa e envia [plaintextBytes] ao `appDataFolder` da Conta Google Padrão.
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
  }) async {
    final drive = _resolveDrive(db);
    final existingRef = await loadReference(db, tableName, entityId);
    final existingFileId =
        (existingRef != null &&
            existingRef.bucket == bucket &&
            existingRef.mediaId == mediaId)
        ? existingRef.fileId
        : null;

    final sealed = await sealMediaBytes(
      key: key,
      owner: owner,
      bucket: bucket,
      mediaId: mediaId,
      plaintextBytes: plaintextBytes,
    );

    final remoteName = remoteBlobFileName(bucket, mediaId);
    final blobRef = await drive.uploadEncryptedBlob(
      remoteName: remoteName,
      encryptedBytes: sealed,
      existingFileId: existingFileId,
      appProperties: {
        'fa_table': tableName,
        'fa_bucket': bucket,
        'fa_id': mediaId,
      },
      interactive: interactive,
    );

    final resolvedEmail =
        ownerEmailHint ?? (await resolvePrimaryEmailIfConfigured(db)) ?? '';
    final reference = GdriveMediaReference(
      tableName: tableName,
      entityId: entityId,
      bucket: bucket,
      mediaId: mediaId,
      fileId: blobRef.fileId,
      ownerEmail: resolvedEmail,
      sha256: blobRef.sha256,
      sizeBytes: blobRef.sizeBytes,
      updatedAt: DateTime.now().toUtc(),
    );
    await saveReference(db, reference);
    await clearPendingDriveUpload(db, tableName, entityId);
    return reference;
  }

  /// Descoberta auto-curativa no `appDataFolder` da Conta Google Padrão quando
  /// o ponteiro local (`gdrive_media_ref_v1|...`) ainda não chegou ou foi perdido.
  Future<GdriveMediaReference?> findLatestMediaReference({
    required AppDatabase db,
    required String tableName,
    required String entityId,
    required String bucket,
    required String mediaId,
    String? ownerEmailHint,
    bool interactive = false,
  }) async {
    final drive = _resolveDrive(db);
    final targetName = remoteBlobFileName(bucket, mediaId);
    var matches = await drive.listAppDataFiles(
      exactName: targetName,
      pageSize: 20,
      interactive: interactive,
    );
    if (matches.isEmpty) {
      final allFiles = await drive.listAppDataFiles(
        pageSize: 100,
        interactive: interactive,
      );
      matches = allFiles
          .where((f) {
            final props = f.appProperties;
            final propId = props['fa_id']?.trim();
            final propTable = props['fa_table']?.trim();
            final propBucket = props['fa_bucket']?.trim();
            if (propId == mediaId &&
                (propTable == tableName || propBucket == bucket)) {
              return true;
            }
            return f.name == targetName;
          })
          .toList(growable: false);
    }
    if (matches.isEmpty) return null;
    matches.sort((a, b) {
      final at = a.modifiedTime ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bt = b.modifiedTime ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bt.compareTo(at);
    });
    final newest = matches.first;
    final resolvedEmail =
        ownerEmailHint ?? (await resolvePrimaryEmailIfConfigured(db)) ?? '';
    final reference = GdriveMediaReference(
      tableName: tableName,
      entityId: entityId,
      bucket: newest.appProperties['fa_bucket']?.trim().isNotEmpty == true
          ? newest.appProperties['fa_bucket']!.trim()
          : bucket,
      mediaId: newest.appProperties['fa_id']?.trim().isNotEmpty == true
          ? newest.appProperties['fa_id']!.trim()
          : mediaId,
      fileId: newest.fileId,
      ownerEmail: resolvedEmail,
      sha256: newest.appProperties['fa_sha256']?.trim() ?? '',
      sizeBytes: newest.sizeBytes,
      updatedAt: newest.modifiedTime?.toUtc() ?? DateTime.now().toUtc(),
    );
    await saveReference(db, reference);
    return reference;
  }

  /// Baixa e decifra um blob do `appDataFolder` validando SHA-256 e GCM MAC.
  Future<Uint8List> downloadDecryptedMedia({
    required AppDatabase db,
    required SecretKey key,
    required String owner,
    required GdriveMediaReference reference,
    bool interactive = false,
  }) async {
    final drive = _resolveDrive(db);
    final sealed = await drive.downloadEncryptedBlob(
      reference.fileId,
      expectedSha256: reference.sha256.isEmpty ? null : reference.sha256,
      interactive: interactive,
    );
    return openMediaBytes(
      key: key,
      owner: owner,
      bucket: reference.bucket,
      mediaId: reference.mediaId,
      sealedBytes: sealed,
    );
  }
}
