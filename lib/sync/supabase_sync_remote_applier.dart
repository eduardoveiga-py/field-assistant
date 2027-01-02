part of 'supabase_sync_service.dart';

mixin _SupabaseSyncRemoteApplier on _SupabaseSyncServiceBase {
  @override
  Future<bool> _applyRemoteRecord({
    required String table,
    required Map<String, dynamic> remoteRecord,
    required SupabaseClient? client,
    required List<String> errors,
  }) async {
    final normalized = SupabaseSyncPayloadCodec.normalizeRemotePayload(
      remoteRecord,
    );
    final id =
        (normalized['id'] ?? normalized['studyId'] ?? normalized['study_id'])
            ?.toString();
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
                .where(
                  (op) =>
                      SupabaseSyncPayloadCodec.mapEntityToRemoteTable(
                        op.entityType,
                      ) ==
                      table,
                )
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
                conflictBase = SupabaseSyncPayloadCodec.normalizeRemotePayload(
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
          if (await _shouldIgnoreDeletedTicunaSeedPull(table, normalized)) {
            return true;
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
            baseData = SupabaseSyncPayloadCodec.normalizeRemotePayload(
              Map<String, dynamic>.from(rawPayload['_base'] as Map),
            );
          } else if (rawPayload.containsKey('baseData') &&
              rawPayload['baseData'] is Map) {
            baseData = SupabaseSyncPayloadCodec.normalizeRemotePayload(
              Map<String, dynamic>.from(rawPayload['baseData'] as Map),
            );
          } else if (pendingOpName == 'UPDATE') {
            final normalizedPayload =
                SupabaseSyncPayloadCodec.normalizeRemotePayload(rawPayload);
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
              if (table == 'knowledge_documents') {
                final incomingFp =
                    (normalized['filePath'] ?? normalized['file_path'])
                        ?.toString() ??
                    '';
                final localFp =
                    (localMap['filePath'] ?? localMap['file_path'])
                        ?.toString() ??
                    '';
                final incomingIsPtr =
                    incomingFp.isEmpty ||
                    incomingFp.startsWith('gdrive://') ||
                    incomingFp.startsWith('e2ee://');
                final localIsReal =
                    localFp.isNotEmpty &&
                    !localFp.startsWith('gdrive://') &&
                    !localFp.startsWith('e2ee://') &&
                    !localFp.startsWith('doc_bytes://');
                if (incomingIsPtr && localIsReal) {
                  normalized['filePath'] = localFp;
                  normalized['file_path'] = localFp;
                }
              }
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

  /// Impede que sementes iniciais de Ticuna já excluídas pelo usuário ressuscitem via pull de outro aparelho.
  Future<bool> _shouldIgnoreDeletedTicunaSeedPull(
    String table,
    Map<String, dynamic> normalized,
  ) async {
    if (table != 'ticuna_words' &&
        table != 'ticuna_phrases' &&
        table != 'ticuna_tags') {
      return false;
    }
    final isRemoteTombstone =
        normalized['deletedAt'] != null || normalized['deleted_at'] != null;
    if (isRemoteTombstone) return false;

    final skipRow =
        await (db.select(db.appKvStore)
              ..where((t) => t.key.equals('ticuna_deleted_seed_keys_v1')))
            .getSingleOrNull();
    if (skipRow == null || skipRow.value.trim().isEmpty) return false;

    Set<String> deletedKeys;
    try {
      final decoded = jsonDecode(skipRow.value);
      if (decoded is! List) return false;
      deletedKeys = decoded
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toSet();
    } catch (_) {
      return false;
    }
    if (deletedKeys.isEmpty) return false;

    if (table == 'ticuna_words') {
      final audioPath =
          (normalized['audioPath'] ?? normalized['audio_path'])?.toString() ??
          '';
      if (audioPath.trim().isNotEmpty) return false;
      final word = (normalized['word']?.toString() ?? '').trim().toLowerCase();
      return word.isNotEmpty && deletedKeys.contains('word:$word');
    }
    if (table == 'ticuna_phrases') {
      final audioPath =
          (normalized['audioPath'] ?? normalized['audio_path'])?.toString() ??
          '';
      if (audioPath.trim().isNotEmpty) return false;
      final phrase = (normalized['phrase']?.toString() ?? '')
          .trim()
          .toLowerCase();
      return phrase.isNotEmpty && deletedKeys.contains('phrase:$phrase');
    }
    if (table == 'ticuna_tags') {
      final name = (normalized['name']?.toString() ?? '').trim().toLowerCase();
      return name.isNotEmpty && deletedKeys.contains('tag:$name');
    }
    return false;
  }
}
