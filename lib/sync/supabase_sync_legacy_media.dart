part of 'supabase_sync_service.dart';

mixin _SupabaseSyncLegacyMedia on _SupabaseSyncServiceBase {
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

  @override
  Future<String> _resolveBaseDocsDir() async {
    if (documentsDirectoryProvider != null) {
      return await documentsDirectoryProvider!();
    }
    try {
      return await resolveDefaultDocumentsDir();
    } on Exception catch (e, st) {
      AppLogger.debug(
        'Diretório de documentos indisponível; usando fallback KV quando aplicável: $e',
        st,
      );
      return '';
    }
  }

  void _assertPlaintextMediaAllowedInLegacyTestOnly() {
    if (!_legacyTestMode && !SyncPrivacyPolicy.unencryptedMediaAllowed) {
      throw StateError(
        'Transferência de mídia em texto claro bloqueada por SyncPrivacyPolicy (FA-SEC-01/03).',
      );
    }
  }

  @override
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

  @override
  Future<bool> _uploadTicunaAudio(
    String id,
    String entityType,
    Map<String, dynamic> cleanPayload,
    SupabaseClient client,
    List<String> errors,
  ) async {
    _assertPlaintextMediaAllowedInLegacyTestOnly();
    try {
      final rawLocal = await _getRawLocalMap(
        entityType == 'ticunaWords' || entityType == 'ticuna_words'
            ? 'ticuna_words'
            : 'ticuna_phrases',
        id,
      );
      final audioPath =
          cleanPayload['audio_path']?.toString() ??
          cleanPayload['audioPath']?.toString() ??
          rawLocal?['audio_path']?.toString() ??
          rawLocal?['audioPath']?.toString();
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

  @override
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

  @override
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
  @override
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
  @override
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

  @override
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

  @override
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
  @override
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

    Future<bool> shouldAutoRetry(String tableName) async {
      final cat = MediaSyncPreferenceService.categoryForTable(tableName);
      if (cat == null) return true;
      final policy = await MediaSyncPreferenceService.getPolicy(db, cat);
      return policy == MediaDownloadPolicy.autoAlways;
    }

    int recovered = 0;
    if (await shouldAutoRetry('voice_notes')) {
      final pendingVoiceNotes = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.like('pending_audio_download_%'))).get();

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
    }

    if (await shouldAutoRetry('ticuna_words')) {
      final pendingTicuna = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.like('pending_ticuna_audio_download_%'))).get();

      for (final row in pendingTicuna) {
        final suffix = row.key.replaceFirst(
          'pending_ticuna_audio_download_',
          '',
        );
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
    }

    if (await shouldAutoRetry('knowledge_documents')) {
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
    }

    if (await shouldAutoRetry('person_photos')) {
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
}
