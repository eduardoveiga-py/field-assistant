part of 'supabase_sync_service.dart';

String _e2eeCursorKey(String ownerId) => 'e2ee_last_server_seq_$ownerId';

String? _pendingMediaKvKey(String tableName, String entityId) {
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

final Map<String, Uint8List> _webLargeDocSessionCache = <String, Uint8List>{};
final Set<String> _pinnedWebDocIds = <String>{};
const int _webLargeDocCacheMaxEntries = 6;

/// Recupera bytes de documentos > 4 MiB armazenados em memória nesta sessão
/// (evita estourar a cota de base64 do IndexedDB/SQLite no Safari do iPad).
Uint8List? getCachedWebDocumentBytes(String entityId) =>
    _webLargeDocSessionCache[entityId];

/// Armazena bytes de documento no cache de sessão em RAM.
/// Use [pin] para uploads locais ainda não persistidos fora da RAM.
void cacheWebLargeDocumentBytes(
  String entityId,
  Uint8List bytes, {
  bool pin = false,
}) {
  _webLargeDocSessionCache.remove(entityId);
  _webLargeDocSessionCache[entityId] = bytes;
  if (pin) {
    _pinnedWebDocIds.add(entityId);
  }
  while (_webLargeDocSessionCache.length > _webLargeDocCacheMaxEntries) {
    final evictKey = _webLargeDocSessionCache.keys.firstWhere(
      (k) => !_pinnedWebDocIds.contains(k),
      orElse: () => '',
    );
    if (evictKey.isEmpty) break;
    _webLargeDocSessionCache.remove(evictKey);
  }
}

/// Remove um documento do cache em RAM de sessão.
void removeCachedWebDocumentBytes(String entityId) {
  _pinnedWebDocIds.remove(entityId);
  _webLargeDocSessionCache.remove(entityId);
}

void _cacheWebLargeDocumentBytes(String entityId, Uint8List bytes) =>
    cacheWebLargeDocumentBytes(entityId, bytes);

bool _isRemoteOrVirtualDocPath(String path) =>
    path.startsWith('e2ee://') ||
    path.startsWith('gdrive://') ||
    path.startsWith('doc_bytes://');

({String bucket, String mediaId})? _parseMediaPointerUri(
  String uri,
  String scheme,
) {
  final prefix = '$scheme://';
  if (!uri.startsWith(prefix)) return null;
  final rest = uri.substring(prefix.length).trim();
  final slash = rest.indexOf('/');
  if (slash <= 0 || slash + 1 >= rest.length) return null;
  final bucket = rest.substring(0, slash).trim();
  final mediaId = rest.substring(slash + 1).trim();
  if (bucket.isEmpty || mediaId.isEmpty) return null;
  return (bucket: bucket, mediaId: mediaId);
}

Uint8List? _tryDecodeBase64Bytes(String raw, String sourceKey) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  try {
    final payload = trimmed.startsWith('data:')
        ? (trimmed.contains(',')
              ? trimmed.substring(trimmed.indexOf(',') + 1)
              : '')
        : trimmed;
    if (payload.isEmpty) return null;
    final decoded = base64Decode(payload);
    return decoded.isEmpty ? null : decoded;
  } catch (e, st) {
    AppLogger.warning('Cache Base64 inválido ($sourceKey)', e, st);
    return null;
  }
}

({String ext, String mime}) _detectImageFormat(Uint8List bytes) {
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return (ext: 'png', mime: 'image/png');
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return (ext: 'webp', mime: 'image/webp');
  }
  if (bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46) {
    return (ext: 'gif', mime: 'image/gif');
  }
  return (ext: 'jpg', mime: 'image/jpeg');
}

mixin _SupabaseSyncE2eeMedia on _SupabaseSyncServiceBase {
  @override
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

  @override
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

  Future<EncryptedMediaUploadResult> _uploadMediaPayloadUnified({
    required String tableName,
    required String entityId,
    required String bucket,
    required String mediaId,
    required Uint8List bytes,
    required Map<String, dynamic> cleanPayload,
    required EncryptedMediaTransfer transfer,
    required List<String> errors,
    void Function(String pointerUri)? applyPointerFields,
  }) async {
    final category = MediaSyncPreferenceService.categoryForTable(tableName);
    if (category != null) {
      final policy = await MediaSyncPreferenceService.getPolicy(db, category);
      if (policy == MediaDownloadPolicy.localOnly) {
        cleanPayload['e2ee_media_storage'] = 'local_only';
        return EncryptedMediaUploadResult.none;
      }
    }

    final useDrivePref =
        await MediaSyncPreferenceService.isGoogleDrivePreferred(db);
    final primaryEmail =
        await GdriveE2eeMediaBridge.resolvePrimaryEmailIfConfigured(db);
    if (useDrivePref && (primaryEmail != null || hasCustomDriveBridge)) {
      // Evita re-upload duplicado logo após flushPendingDriveUploads quando o
      // payload já aponta para o fileId salvo e não houve edição local posterior.
      final existingRef = await GdriveE2eeMediaBridge.loadReference(
        db,
        tableName,
        entityId,
      );
      final payloadDriveId = cleanPayload['e2ee_drive_file_id']
          ?.toString()
          .trim();
      final payloadStorage = cleanPayload['e2ee_media_storage']?.toString();
      final payloadUpdatedAt = DateTime.tryParse(
        cleanPayload['updatedAt']?.toString() ??
            cleanPayload['updated_at']?.toString() ??
            '',
      )?.toUtc();
      if (payloadStorage == 'gdrive_appdata' &&
          existingRef != null &&
          payloadDriveId == existingRef.fileId &&
          existingRef.fileId.isNotEmpty &&
          (payloadUpdatedAt == null ||
              !payloadUpdatedAt.isAfter(existingRef.updatedAt))) {
        applyPointerFields?.call('gdrive://$bucket/$mediaId');
        cleanPayload['e2ee_media_bucket'] = bucket;
        cleanPayload['e2ee_media_id'] = mediaId;
        return EncryptedMediaUploadResult(
          success: true,
          bucket: bucket,
          mediaId: mediaId,
          newVersionId: '',
        );
      }

      try {
        final driveRef = await gdriveMediaBridge.uploadEncryptedMedia(
          db: db,
          key: transfer.key,
          owner: transfer.owner,
          tableName: tableName,
          entityId: entityId,
          bucket: bucket,
          mediaId: mediaId,
          plaintextBytes: bytes,
          ownerEmailHint: primaryEmail,
        );
        applyPointerFields?.call('gdrive://$bucket/$mediaId');
        cleanPayload['e2ee_media_storage'] = 'gdrive_appdata';
        cleanPayload['e2ee_drive_file_id'] = driveRef.fileId;
        cleanPayload['e2ee_drive_owner_email'] = driveRef.ownerEmail;
        cleanPayload['e2ee_media_sha256'] = driveRef.sha256;
        cleanPayload['e2ee_media_bytes'] = driveRef.sizeBytes;
        cleanPayload['e2ee_media_bucket'] = bucket;
        cleanPayload['e2ee_media_id'] = mediaId;
        cleanPayload.remove('e2ee_media_version');
        return EncryptedMediaUploadResult(
          success: true,
          bucket: bucket,
          mediaId: mediaId,
          newVersionId: '',
        );
      } catch (e, st) {
        final errText =
            'Falha ao enviar anexo ao Google Drive ($tableName/$entityId): $e';
        lastMediaTransferError = errText;
        errors.add(errText);
        AppLogger.warning(
          'Upload E2EE no Google Drive falhou ($tableName/$entityId); mantido na fila local sem publicar ponteiro quebrado',
          e,
          st,
        );
        await GdriveE2eeMediaBridge.markPendingDriveUpload(
          db,
          tableName: tableName,
          entityId: entityId,
          bucket: bucket,
          mediaId: mediaId,
        );
        // Não publica ponteiro `pending_drive_upload` como sucesso — mantém na fila
        // para retry automático com backoff e expõe o erro de forma honesta.
        return EncryptedMediaUploadResult.failure;
      }
    }

    final newVersionId = DateTime.now()
        .toUtc()
        .microsecondsSinceEpoch
        .toString();
    final prevVersionId =
        cleanPayload['e2ee_media_version']?.toString() ??
        await _getActiveMediaVersion(tableName, entityId);

    await transfer.uploadEncrypted(
      bucket: bucket,
      mediaId: mediaId,
      plaintextBytes: bytes,
      versionId: newVersionId,
    );
    applyPointerFields?.call('e2ee://$bucket/$mediaId');
    cleanPayload['e2ee_media_bucket'] = bucket;
    cleanPayload['e2ee_media_id'] = mediaId;
    cleanPayload['e2ee_media_version'] = newVersionId;
    return EncryptedMediaUploadResult(
      success: true,
      bucket: bucket,
      mediaId: mediaId,
      newVersionId: newVersionId,
      previousVersionId: prevVersionId,
    );
  }

  Future<Uint8List> _downloadMediaPayloadBytes({
    required String tableName,
    required String entityId,
    required String bucket,
    required String mediaId,
    required EncryptedMediaTransfer? transfer,
    required SecretKey key,
    required String owner,
    bool interactiveDrive = false,
  }) async {
    final useDrivePref =
        await MediaSyncPreferenceService.isGoogleDrivePreferred(db);
    final primaryEmail =
        await GdriveE2eeMediaBridge.resolvePrimaryEmailIfConfigured(db);
    final canQueryDrive =
        useDrivePref && (primaryEmail != null || hasCustomDriveBridge);

    var driveRef = await GdriveE2eeMediaBridge.loadReference(
      db,
      tableName,
      entityId,
    );

    if (driveRef != null && driveRef.fileId.isNotEmpty) {
      final refOwner = driveRef.ownerEmail.trim();
      if (refOwner.isNotEmpty &&
          primaryEmail != null &&
          primaryEmail.trim().isNotEmpty &&
          refOwner.toLowerCase() != primaryEmail.trim().toLowerCase() &&
          !hasCustomDriveBridge) {
        lastMediaTransferError =
            'Conecte a conta Google "$refOwner" para baixar este anexo do Google Drive (conta atual neste aparelho: "$primaryEmail").';
        throw StateError(lastMediaTransferError!);
      }
      if (refOwner.isNotEmpty &&
          primaryEmail == null &&
          !hasCustomDriveBridge) {
        lastMediaTransferError =
            'Conecte a conta Google "$refOwner" em Configurações → Google para baixar este anexo do Google Drive.';
        throw StateError(lastMediaTransferError!);
      }
      try {
        return await gdriveMediaBridge.downloadDecryptedMedia(
          db: db,
          key: key,
          owner: owner,
          reference: driveRef,
          interactive: interactiveDrive,
        );
      } catch (e, st) {
        final msg = e.toString().toLowerCase();
        final isNotFound = msg.contains('404') || msg.contains('not found');
        if (!isNotFound || !canQueryDrive) {
          rethrow;
        }
        AppLogger.warning(
          'Ponteiro antigo do Drive retornou 404 ($tableName/$entityId); redescobrindo arquivo mais recente em appDataFolder',
          e,
          st,
        );
        await GdriveE2eeMediaBridge.deleteReference(db, tableName, entityId);
        driveRef = null;
      }
    }

    if (driveRef == null &&
        useDrivePref &&
        primaryEmail == null &&
        !hasCustomDriveBridge) {
      lastMediaTransferError ??= 'Conta Google Padrão não conectada neste navegador/aparelho. Conecte em Configurações → Google e autorize o Google Drive (drive.appdata) para baixar anexos cifrados.';
    }

    // Descoberta auto-curativa no appDataFolder caso o ponteiro local ainda não exista.
    if (driveRef == null && canQueryDrive) {
      try {
        driveRef = await gdriveMediaBridge.findLatestMediaReference(
          db: db,
          tableName: tableName,
          entityId: entityId,
          bucket: bucket,
          mediaId: mediaId,
          ownerEmailHint: primaryEmail,
          interactive: interactiveDrive,
        );
        if (driveRef != null && driveRef.fileId.isNotEmpty) {
          return await gdriveMediaBridge.downloadDecryptedMedia(
            db: db,
            key: key,
            owner: owner,
            reference: driveRef,
            interactive: interactiveDrive,
          );
        }
        // Arquivo ainda não existe em appDataFolder do Google Drive.
        final accountLabel = primaryEmail ?? 'padrão';
        if (lastMediaTransferError != null &&
            lastMediaTransferError!.contains('pending_drive_upload')) {
          lastMediaTransferError =
              'O registro no servidor ainda indica "pending_drive_upload" e o arquivo também não foi encontrado no Google Drive (appDataFolder) da conta "$accountLabel". Reanexe o arquivo neste aparelho ou abra no aparelho onde o PDF ainda abre e toque em Sincronizar.';
        } else {
          lastMediaTransferError ??=
              'Arquivo não encontrado no Google Drive (appDataFolder) da conta "$accountLabel". Confirme se o envio foi concluído e se ambos usam a mesma Conta Google Padrão.';
        }
      } catch (e, st) {
        lastMediaTransferError =
            'Não foi possível acessar o Google Drive ($primaryEmail): $e';
        AppLogger.warning(
          'Falha na descoberta auto-curativa no Google Drive ($tableName/$entityId)',
          e,
          st,
        );
      }
    }

    if (transfer == null) {
      throw StateError(
        lastMediaTransferError ??
            'Arquivo ainda não encontrado no Google Drive nem no Supabase ($tableName/$entityId).',
      );
    }
    try {
      return await transfer.downloadDecrypted(bucket: bucket, mediaId: mediaId);
    } catch (e) {
      final errLower = e.toString().toLowerCase();
      final isStorageNotFound =
          errLower.contains('nosuchkey') ||
          errLower.contains('object not found') ||
          errLower.contains('"statuscode":"404"') ||
          errLower.contains('statuscode: 404');
      if (isStorageNotFound &&
          lastMediaTransferError != null &&
          lastMediaTransferError!.isNotEmpty) {
        throw StateError(lastMediaTransferError!);
      }
      rethrow;
    }
  }

  Future<Uint8List?> _readKnowledgeDocumentLocalBytes(
    KnowledgeDocumentEntry doc,
  ) async {
    final entityId = doc.id;
    Uint8List? bytes;

    // Para documentos de contas (ou ponteiro virtual doc_bytes://), prioriza
    // sempre o cache de sessão e app_kv_store (doc_bytes_<id>) para não reenviar
    // um PDF antigo salvo em disco após uma substituição/estampa.
    final preferKvBytes =
        doc.category == 'hourglass_cong_account' ||
        doc.filePath.startsWith('doc_bytes://');

    Future<Uint8List?> tryReadKvAndRam() async {
      final cached = getCachedWebDocumentBytes(entityId);
      if (cached != null && cached.isNotEmpty) return cached;
      for (final kvKey in ['doc_bytes_$entityId', 'cong_acc_doc_$entityId']) {
        final kv = await (db.select(
          db.appKvStore,
        )..where((t) => t.key.equals(kvKey))).getSingleOrNull();
        if (kv != null && kv.value.isNotEmpty) {
          final decoded = _tryDecodeBase64Bytes(kv.value, kvKey);
          if (decoded != null && decoded.isNotEmpty) return decoded;
        }
      }
      return null;
    }

    if (preferKvBytes) {
      bytes = await tryReadKvAndRam();
      if (bytes != null && bytes.isNotEmpty) return bytes;
    }

    if (doc.filePath.isNotEmpty && !_isRemoteOrVirtualDocPath(doc.filePath)) {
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
        final safeName = doc.fileName.trim().replaceAll(
          RegExp(r'[\\/:*?"<>|]'),
          '_',
        );
        for (final candidate in [
          '$baseDir/documents/${entityId}_$safeName',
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

    if ((bytes == null || bytes.isEmpty) && !preferKvBytes) {
      bytes = await tryReadKvAndRam();
    }

    return (bytes != null && bytes.isNotEmpty) ? bytes : null;
  }

  @override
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
          return await _uploadMediaPayloadUnified(
            tableName: tableName,
            entityId: entityId,
            bucket: 'voice_notes',
            mediaId: entityId,
            bytes: bytes,
            cleanPayload: cleanPayload,
            transfer: transfer,
            errors: errors,
          );
        }
        return EncryptedMediaUploadResult.none;
      }

      if (tableName == 'ticuna_words' || tableName == 'ticuna_phrases') {
        final camelAudio = cleanPayload['audioPath']?.toString();
        final snakeAudio = cleanPayload['audio_path']?.toString();
        final hasDrivePointer =
            cleanPayload['e2ee_media_storage'] == 'gdrive_appdata' &&
            (cleanPayload['e2ee_drive_file_id']?.toString().trim().isNotEmpty ==
                true) &&
            ((camelAudio?.startsWith('gdrive://') == true) ||
                (snakeAudio?.startsWith('gdrive://') == true));
        if (hasDrivePointer) {
          final ptr = camelAudio?.startsWith('gdrive://') == true
              ? camelAudio!
              : snakeAudio!;
          cleanPayload['audioPath'] = ptr;
          cleanPayload['audio_path'] = ptr;
          return EncryptedMediaUploadResult(
            success: true,
            bucket: 'ticuna_audio',
            mediaId: '${tableName}_$entityId',
            newVersionId: '',
          );
        }
        var audioPath = snakeAudio ?? camelAudio;
        if (audioPath == null || audioPath.isEmpty) {
          final localRow = await _getRawLocalMap(tableName, entityId);
          audioPath =
              localRow?['audio_path']?.toString() ??
              localRow?['audioPath']?.toString();
        }
        if (audioPath != null &&
            audioPath.isNotEmpty &&
            !audioPath.startsWith('http') &&
            !audioPath.startsWith('e2ee://') &&
            !audioPath.startsWith('gdrive://')) {
          final bytes = await readMediaBytes(audioPath);
          if (bytes == null || bytes.isEmpty) {
            errors.add(
              'Arquivo de áudio Ticuna local ausente ou vazio ($entityId).',
            );
            return EncryptedMediaUploadResult.failure;
          }
          final mediaId = '${tableName}_$entityId';
          return await _uploadMediaPayloadUnified(
            tableName: tableName,
            entityId: entityId,
            bucket: 'ticuna_audio',
            mediaId: mediaId,
            bytes: bytes,
            cleanPayload: cleanPayload,
            transfer: transfer,
            errors: errors,
            applyPointerFields: (pointerUri) {
              cleanPayload['audio_path'] = pointerUri;
              cleanPayload['audioPath'] = pointerUri;
            },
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
        final docPolicy = await MediaSyncPreferenceService.getPolicy(
          db,
          MediaSyncCategory.knowledgeDocuments,
        );
        if (docPolicy == MediaDownloadPolicy.localOnly) {
          cleanPayload['e2ee_media_storage'] = 'local_only';
          return EncryptedMediaUploadResult.none;
        }
        final bytes = await _readKnowledgeDocumentLocalBytes(doc);
        if (bytes == null || bytes.isEmpty) {
          // Atualização apenas de metadados: se o binário já possui referência
          // cifrada remota válida (Google Drive ou Supabase E2EE), preserva o
          // ponteiro completo sem exigir reenvio nem download do arquivo.
          final driveRef = await GdriveE2eeMediaBridge.loadReference(
            db,
            tableName,
            entityId,
          );
          if (driveRef != null && driveRef.fileId.isNotEmpty) {
            final bucket = driveRef.bucket.isNotEmpty
                ? driveRef.bucket
                : 'knowledge_vault';
            final mediaId = driveRef.mediaId.isNotEmpty
                ? driveRef.mediaId
                : entityId;
            cleanPayload['filePath'] = 'gdrive://$bucket/$mediaId';
            cleanPayload['e2ee_media_storage'] = 'gdrive_appdata';
            cleanPayload['e2ee_drive_file_id'] = driveRef.fileId;
            cleanPayload['e2ee_drive_owner_email'] = driveRef.ownerEmail;
            cleanPayload['e2ee_media_sha256'] = driveRef.sha256;
            cleanPayload['e2ee_media_bytes'] = driveRef.sizeBytes;
            cleanPayload['e2ee_media_bucket'] = bucket;
            cleanPayload['e2ee_media_id'] = mediaId;
            cleanPayload.remove('e2ee_media_version');
            return EncryptedMediaUploadResult(
              success: true,
              bucket: bucket,
              mediaId: mediaId,
              newVersionId: '',
            );
          }
          final e2eePtr = _parseMediaPointerUri(doc.filePath, 'e2ee');
          if (e2eePtr != null) {
            final activeVer = await _getActiveMediaVersion(tableName, entityId);
            cleanPayload['filePath'] = doc.filePath;
            cleanPayload['e2ee_media_bucket'] = e2eePtr.bucket;
            cleanPayload['e2ee_media_id'] = e2eePtr.mediaId;
            if (activeVer != null && activeVer.isNotEmpty) {
              cleanPayload['e2ee_media_version'] = activeVer;
            }
            return EncryptedMediaUploadResult(
              success: true,
              bucket: e2eePtr.bucket,
              mediaId: e2eePtr.mediaId,
              newVersionId: '',
            );
          }
          final gdrivePtr = _parseMediaPointerUri(doc.filePath, 'gdrive');
          final payloadDriveFileId = cleanPayload['e2ee_drive_file_id']
              ?.toString()
              .trim();
          if (gdrivePtr != null &&
              payloadDriveFileId != null &&
              payloadDriveFileId.isNotEmpty) {
            cleanPayload['filePath'] = doc.filePath;
            cleanPayload['e2ee_media_storage'] = 'gdrive_appdata';
            cleanPayload['e2ee_media_bucket'] = gdrivePtr.bucket;
            cleanPayload['e2ee_media_id'] = gdrivePtr.mediaId;
            return EncryptedMediaUploadResult(
              success: true,
              bucket: gdrivePtr.bucket,
              mediaId: gdrivePtr.mediaId,
              newVersionId: '',
            );
          }
          if (doc.deletedAt != null) {
            return EncryptedMediaUploadResult.none;
          }
          final useDrivePref =
              await MediaSyncPreferenceService.isGoogleDrivePreferred(db);
          final primaryEmail =
              await GdriveE2eeMediaBridge.resolvePrimaryEmailIfConfigured(db);
          if (useDrivePref && (primaryEmail != null || hasCustomDriveBridge)) {
            try {
              final discovered = await gdriveMediaBridge
                  .findLatestMediaReference(
                    db: db,
                    tableName: tableName,
                    entityId: entityId,
                    bucket: 'knowledge_vault',
                    mediaId: entityId,
                    ownerEmailHint: primaryEmail,
                  );
              if (discovered != null && discovered.fileId.isNotEmpty) {
                cleanPayload['filePath'] =
                    'gdrive://${discovered.bucket}/${discovered.mediaId}';
                cleanPayload['e2ee_media_storage'] = 'gdrive_appdata';
                cleanPayload['e2ee_drive_file_id'] = discovered.fileId;
                cleanPayload['e2ee_drive_owner_email'] = discovered.ownerEmail;
                cleanPayload['e2ee_media_sha256'] = discovered.sha256;
                cleanPayload['e2ee_media_bytes'] = discovered.sizeBytes;
                cleanPayload['e2ee_media_bucket'] = discovered.bucket;
                cleanPayload['e2ee_media_id'] = discovered.mediaId;
                cleanPayload.remove('e2ee_media_version');
                return EncryptedMediaUploadResult(
                  success: true,
                  bucket: discovered.bucket,
                  mediaId: discovered.mediaId,
                  newVersionId: '',
                );
              }
            } catch (e, st) {
              AppLogger.warning(
                'Falha ao verificar referência no Google Drive durante UPDATE de metadados ($tableName/$entityId)',
                e,
                st,
              );
            }
          }
          if (useDrivePref && primaryEmail == null && !hasCustomDriveBridge) {
            errors.add(
              'Binário de "${doc.fileName}" ausente neste aparelho e Conta Google Padrão não conectada. Conecte a mesma conta em Ajustes → Conta Google Padrão para sincronizar anexos via Google Drive.',
            );
            return EncryptedMediaUploadResult.failure;
          }
          errors.add(
            'Binário do documento ausente ou vazio ($entityId - "${doc.fileName}") e sem referência cifrada remota; upload E2EE abortado.',
          );
          return EncryptedMediaUploadResult.failure;
        }
        return await _uploadMediaPayloadUnified(
          tableName: tableName,
          entityId: entityId,
          bucket: 'knowledge_vault',
          mediaId: entityId,
          bytes: bytes,
          cleanPayload: cleanPayload,
          transfer: transfer,
          errors: errors,
          applyPointerFields: (pointerUri) {
            cleanPayload['filePath'] = pointerUri;
          },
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
            !fp.startsWith('e2ee://') &&
            !fp.startsWith('gdrive://')) {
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
          return await _uploadMediaPayloadUnified(
            tableName: tableName,
            entityId: entityId,
            bucket: 'person_photos',
            mediaId: entityId,
            bytes: bytes,
            cleanPayload: cleanPayload,
            transfer: transfer,
            errors: errors,
            applyPointerFields: (pointerUri) {
              cleanPayload['filePath'] = pointerUri;
              cleanPayload['imageData'] = '';
            },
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
          final uploadRes = await _uploadMediaPayloadUnified(
            tableName: tableName,
            entityId: entityId,
            bucket: 'knowledge_vault',
            mediaId: mediaId,
            bytes: offloadBytes,
            cleanPayload: cleanPayload,
            transfer: transfer,
            errors: errors,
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
          return uploadRes;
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

  @override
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

  @override
  Future<bool> _downloadEncryptedMediaForTable({
    required String tableName,
    required String entityId,
    required EncryptedMediaTransfer? transfer,
  }) async {
    if (transfer == null) return false;
    return _downloadEncryptedMediaWithVault(
      tableName: tableName,
      entityId: entityId,
      transfer: transfer,
      key: transfer.key,
      ownerId: transfer.owner,
    );
  }

  Future<bool> _downloadEncryptedMediaWithVault({
    required String tableName,
    required String entityId,
    required EncryptedMediaTransfer? transfer,
    required SecretKey key,
    required String ownerId,
    bool interactiveDrive = false,
  }) async {
    final resolvedKey = key;
    final resolvedOwner = ownerId;
    if (resolvedOwner.isEmpty) {
      return false;
    }
    try {
      if (tableName == 'voice_notes') {
        final bytes = await _downloadMediaPayloadBytes(
          tableName: tableName,
          entityId: entityId,
          bucket: 'voice_notes',
          mediaId: entityId,
          transfer: transfer,
          key: resolvedKey,
          owner: resolvedOwner,
          interactiveDrive: interactiveDrive,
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
        final bytes = await _downloadMediaPayloadBytes(
          tableName: tableName,
          entityId: entityId,
          bucket: 'ticuna_audio',
          mediaId: mediaId,
          transfer: transfer,
          key: resolvedKey,
          owner: resolvedOwner,
          interactiveDrive: interactiveDrive,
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
        if (doc == null) {
          lastMediaTransferError =
              'Metadado do documento ($entityId) ainda não sincronizado neste dispositivo.';
          return false;
        }
        final bytes = await _downloadMediaPayloadBytes(
          tableName: tableName,
          entityId: entityId,
          bucket: 'knowledge_vault',
          mediaId: entityId,
          transfer: transfer,
          key: resolvedKey,
          owner: resolvedOwner,
          interactiveDrive: interactiveDrive,
        );
        final expectedSha = doc.sha256Checksum?.trim().toLowerCase() ?? '';
        if (expectedSha.isNotEmpty && expectedSha.length == 64) {
          final actualSha = crypto.sha256.convert(bytes).toString();
          if (actualSha != expectedSha) {
            throw StateError(
              'Falha de integridade SHA-256 ao baixar "${doc.fileName}" ($entityId).',
            );
          }
        }
        final baseDir = await _resolveBaseDocsDir();
        final rawBaseName = doc.fileName.trim().isNotEmpty
            ? doc.fileName.trim()
            : '$entityId.pdf';
        final sanitizedName = rawBaseName
            .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
            .replaceAll(RegExp(r'^\.+'), '');
        final safeName = sanitizedName.isEmpty
            ? '$entityId.pdf'
            : '${entityId}_$sanitizedName';
        _cacheWebLargeDocumentBytes(entityId, bytes);
        if (!kIsWeb) {
          if (baseDir.isEmpty) {
            lastMediaTransferError =
                'Diretório local indisponível para gravar "${doc.fileName}".';
            await _markPendingMediaDownload(tableName, entityId);
            return false;
          }
          final localPath = await saveMediaBytes(
            baseDir: baseDir,
            subDir: 'documents',
            fileName: safeName,
            bytes: bytes,
          );
          if (localPath == null || localPath.isEmpty) {
            lastMediaTransferError =
                'Falha ao gravar "${doc.fileName}" no armazenamento local.';
            await _markPendingMediaDownload(tableName, entityId);
            return false;
          }
          await (db.update(
            db.knowledgeDocuments,
          )..where((t) => t.id.equals(entityId))).write(
            KnowledgeDocumentsCompanion(filePath: drift.Value(localPath)),
          );
        } else if (bytes.length <= 4 * 1024 * 1024) {
          await db
              .into(db.appKvStore)
              .insertOnConflictUpdate(
                AppKvStoreCompanion.insert(
                  key: 'doc_bytes_$entityId',
                  value: base64Encode(bytes),
                  updatedAt: drift.Value(DateTime.now().toUtc()),
                ),
              );
        } else {
          // Mantido em RAM nesta sessão para visualização imediata, mas NÃO limpa a
          // pendência nem retorna sucesso falso de persistência offline na Web (>4 MiB).
          lastMediaTransferError =
              'Documento "${doc.fileName}" (${(bytes.length / (1024 * 1024)).toStringAsFixed(1)} MB) excede o limite persistente de 4 MB na Web/PWA; mantido apenas em memória nesta sessão.';
          await _markPendingMediaDownload(tableName, entityId);
          return false;
        }
        await _clearPendingMediaDownload(tableName, entityId);
        return true;
      }

      if (tableName == 'person_photos') {
        final bytes = await _downloadMediaPayloadBytes(
          tableName: tableName,
          entityId: entityId,
          bucket: 'person_photos',
          mediaId: entityId,
          transfer: transfer,
          key: resolvedKey,
          owner: resolvedOwner,
          interactiveDrive: interactiveDrive,
        );
        final imageFmt = _detectImageFormat(bytes);
        final baseDir = await _resolveBaseDocsDir();
        if (!kIsWeb) {
          if (baseDir.isEmpty) {
            lastMediaTransferError =
                'Diretório local indisponível para gravar foto ($entityId).';
            await _markPendingMediaDownload(tableName, entityId);
            return false;
          }
          final localPath = await saveMediaBytes(
            baseDir: baseDir,
            subDir: 'person_photos',
            fileName: '$entityId.${imageFmt.ext}',
            bytes: bytes,
            mimeType: imageFmt.mime,
          );
          if (localPath == null || localPath.isEmpty) {
            lastMediaTransferError =
                'Falha ao gravar foto ($entityId) no armazenamento local.';
            await _markPendingMediaDownload(tableName, entityId);
            return false;
          }
          await (db.update(
            db.personPhotos,
          )..where((t) => t.id.equals(entityId))).write(
            PersonPhotosCompanion(
              filePath: drift.Value(localPath),
              imageData: const drift.Value(''),
            ),
          );
        } else if (bytes.length <= 3 * 1024 * 1024) {
          await (db.update(
            db.personPhotos,
          )..where((t) => t.id.equals(entityId))).write(
            PersonPhotosCompanion(
              imageData: drift.Value(
                'data:${imageFmt.mime};base64,${base64Encode(bytes)}',
              ),
            ),
          );
        } else {
          lastMediaTransferError =
              'Foto ($entityId, ${(bytes.length / (1024 * 1024)).toStringAsFixed(1)} MB) excede o limite de 3 MB na Web/PWA.';
          await _markPendingMediaDownload(tableName, entityId);
          return false;
        }
        await _clearPendingMediaDownload(tableName, entityId);
        return true;
      }

      if (tableName == 'inbox_entries') {
        final mediaId = 'inbox_meta_$entityId';
        final bytes = await _downloadMediaPayloadBytes(
          tableName: tableName,
          entityId: entityId,
          bucket: 'knowledge_vault',
          mediaId: mediaId,
          transfer: transfer,
          key: resolvedKey,
          owner: resolvedOwner,
          interactiveDrive: interactiveDrive,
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
      if (e is StateError &&
          lastMediaTransferError != null &&
          lastMediaTransferError!.isNotEmpty &&
          e.message == lastMediaTransferError) {
        // Mantém o diagnóstico legível (Drive não conectado / pendente / não encontrado).
      } else {
        lastMediaTransferError =
            'Falha ao baixar/decifrar mídia ($tableName/$entityId): $e';
      }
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
}
