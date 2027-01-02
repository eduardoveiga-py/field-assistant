part of 'supabase_sync_service.dart';

mixin _SupabaseSyncE2eeTransport on _SupabaseSyncServiceBase {
  @override
  Future<SyncProcessResult> _fetchRemoteChangesE2ee(
    SupabaseClient client,
    String ownerId,
  ) async {
    final recordSync = await e2eeService.getRecordSync(ownerId);
    final checkpoint = await e2eeService.getCheckpoint(ownerId);
    final mediaTransfer = await _getEncryptedMediaTransfer(client, ownerId);
    if (recordSync == null || checkpoint == null || mediaTransfer == null) {
      final keyStatus = await e2eeService.probeKeyStatus(ownerId);
      if (keyStatus == E2eeKeyStatus.installed ||
          keyStatus == E2eeKeyStatus.transientError) {
        _setStatus(SyncStatus.savedLocally);
        const msg =
            'Aguardando estabilização da sessão ou Keychain ao retomar o aplicativo; chave local preservada.';
        return const SyncProcessResult(
          totalProcessed: 0,
          successCount: 0,
          failureCount: 0,
          conflictCount: 0,
          errors: [msg],
          message: msg,
        );
      }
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
    final appliedTables = <String>{};

    const pageSize = 100;
    // Drena o histórico completo (até 50.000 registros/ciclo) para que um novo
    // aparelho nunca inicie backfill/push antes de puxar os dados do 1º aparelho.
    const maxPagesPerCycle = 500;
    try {
      // 1. Coleta páginas ordenadas por server_seq validando monotonicidade estrita.
      // A ordenação posterior por dependência de tabela (SupabaseSyncService.syncTables) evita deadlocks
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

      // 2. Autentica/ordena lote em ordem pai-antes-de-filho (SupabaseSyncService.syncTables)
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
          final table = SupabaseSyncPayloadCodec.mapEntityToRemoteTable(
            entityType,
          );
          final idx = SupabaseSyncService.syncTables.indexOf(table);
          orderedBatch.add((
            remote: remote,
            tableOrder: idx >= 0 ? idx : SupabaseSyncService.syncTables.length,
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
              final table = SupabaseSyncPayloadCodec.mapEntityToRemoteTable(
                entityType,
              );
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
                  recordMap['e2ee_media_storage'] == 'gdrive_appdata' ||
                  recordMap['e2ee_media_bucket'] != null ||
                  recordMap['filePath']?.toString().startsWith('e2ee://') ==
                      true ||
                  recordMap['filePath']?.toString().startsWith('gdrive://') ==
                      true ||
                  recordMap['audioPath']?.toString().startsWith('e2ee://') ==
                      true ||
                  recordMap['audioPath']?.toString().startsWith('gdrive://') ==
                      true ||
                  recordMap['audio_path']?.toString().startsWith('e2ee://') ==
                      true ||
                  recordMap['audio_path']?.toString().startsWith('gdrive://') ==
                      true;
              final prevDriveRef = table == 'knowledge_documents'
                  ? await GdriveE2eeMediaBridge.loadReference(
                      db,
                      table,
                      entityId,
                    )
                  : null;
              await GdriveE2eeMediaBridge.saveReferenceFromRemotePayload(
                db,
                tableName: table,
                entityId: entityId,
                remoteRecord: recordMap,
              );
              if (table == 'knowledge_documents') {
                final incomingDriveId =
                    recordMap['e2ee_drive_file_id']?.toString().trim() ?? '';
                final incomingSha =
                    recordMap['e2ee_media_sha256']?.toString().trim() ?? '';
                final changedRemoteMedia =
                    (incomingDriveId.isNotEmpty &&
                        incomingDriveId != (prevDriveRef?.fileId ?? '')) ||
                    (incomingSha.isNotEmpty &&
                        incomingSha != (prevDriveRef?.sha256 ?? ''));
                if (changedRemoteMedia) {
                  removeCachedWebDocumentBytes(entityId);
                  await _markPendingMediaDownload(table, entityId);
                  hasEncryptedMediaRef = true;
                }
              }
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
            if (appliedTable != null) {
              appliedTables.add(appliedTable!);
            }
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
      final category = MediaSyncPreferenceService.categoryForTable(media.table);
      final policy = category != null
          ? await MediaSyncPreferenceService.getPolicy(db, category)
          : MediaDownloadPolicy.autoAlways;
      if (policy == MediaDownloadPolicy.onDemandOnly ||
          policy == MediaDownloadPolicy.localOnly) {
        await _markPendingMediaDownload(media.table, media.id);
        continue;
      }
      final ok = await _downloadEncryptedMediaForTable(
        tableName: media.table,
        entityId: media.id,
        transfer: mediaTransfer,
      );
      if (!ok) {
        failureCount++;
        final detail = lastMediaTransferError?.trim();
        errors.add(
          detail != null && detail.isNotEmpty
              ? detail
              : 'Falha ao baixar mídia cifrada (${media.table}/${media.id}).',
        );
      }
    }

    // Reprocessa automaticamente pendências anteriores de download que ficaram marcadas em appKvStore.
    try {
      await retryPendingMediaDownloads();
    } catch (e, st) {
      AppLogger.warning(
        'Falha não-bloqueante no retry automático de mídias pendentes',
        e,
        st,
      );
    }

    if (appliedTables.isNotEmpty) {
      try {
        await onRemoteTablesApplied?.call(
          Set<String>.unmodifiable(appliedTables),
        );
      } catch (e, st) {
        AppLogger.warning(
          'Falha não-bloqueante no hook pós-pull E2EE ($appliedTables)',
          e,
          st,
        );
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
          '$totalProcessed registros cifrados avaliados. $successCount aplicados, $conflictCount conflitos, $failureCount falhas.',
    );
  }

  @override
  Future<SyncProcessResult> _processQueueE2ee(
    SupabaseClient client,
    String ownerId,
  ) async {
    final recordSync = await e2eeService.getRecordSync(ownerId);
    final checkpoint = await e2eeService.getCheckpoint(ownerId);
    final mediaTransfer = await _getEncryptedMediaTransfer(client, ownerId);
    if (recordSync == null || checkpoint == null || mediaTransfer == null) {
      final keyStatus = await e2eeService.probeKeyStatus(ownerId);
      if (keyStatus == E2eeKeyStatus.installed ||
          keyStatus == E2eeKeyStatus.transientError) {
        _setStatus(SyncStatus.savedLocally);
        const msg =
            'Aguardando estabilização da sessão ou Keychain ao retomar o aplicativo; chave local preservada.';
        return const SyncProcessResult(
          totalProcessed: 0,
          successCount: 0,
          failureCount: 0,
          conflictCount: 0,
          errors: [msg],
          message: msg,
        );
      }
      return _blockedUntilEncryption();
    }

    try {
      await flushPendingDriveUploads(ownerIdOverride: ownerId);
    } catch (e, st) {
      AppLogger.warning(
        'Falha não-bloqueante ao reenviar mídias pendentes para Google Drive',
        e,
        st,
      );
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
        final tableName = SupabaseSyncPayloadCodec.mapEntityToRemoteTable(
          op.entityType,
        );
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
                      SupabaseSyncPayloadCodec.mapEntityToRemoteTable(
                        item.entityType,
                      ) ==
                      tableName,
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
          SupabaseSyncPayloadCodec.normalizeRemotePayload(
            SupabaseSyncPayloadCodec.sanitizePayload(op.entityType, rawPayload),
          ),
        );
        // Preserva chaves de protocolo `e2ee_*` em snake_case (ex.: gravadas por
        // flushPendingDriveUploads), evitando que normalizeRemotePayload as
        // converta para camelCase e quebre a leitura no dispositivo remoto.
        for (final entry in rawPayload.entries) {
          if (entry.key.startsWith('e2ee_')) {
            cleanPayload.remove(
              SupabaseSyncPayloadCodec.snakeToCamel(entry.key),
            );
            cleanPayload[entry.key] = entry.value;
          }
        }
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
          cleanPayload = SupabaseSyncPayloadCodec.sanitizePayload(
            op.entityType,
            cleanPayload,
          );
        }

        if (operation == 'INSERT' || operation == 'UPDATE') {
          final errorsBeforeMedia = errors.length;
          final mediaResult = await _uploadEncryptedMediaIfApplicable(
            tableName: tableName,
            entityId: op.entityId,
            cleanPayload: cleanPayload,
            transfer: mediaTransfer,
            errors: errors,
          );
          if (!mediaResult.success) {
            failure++;
            final mediaDetail = errors.length > errorsBeforeMedia
                ? errors.sublist(errorsBeforeMedia).join(' | ').trim()
                : '';
            final lastErrMsg = mediaDetail.isNotEmpty
                ? (mediaDetail.contains('zero fallback plaintext')
                      ? mediaDetail
                      : '$mediaDetail (zero fallback plaintext).')
                : 'Falha no upload cifrado de mídia ($tableName/${op.entityId}); zero fallback plaintext.';
            await repository.markSyncOperationFailed(op.id, lastErrMsg);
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
                SupabaseSyncPayloadCodec.normalizeRemotePayload(
                  remoteOpened.data,
                ),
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
                    SupabaseSyncPayloadCodec.normalizeRemotePayload(
                      Map<String, dynamic>.from(rawPayload['_base'] as Map),
                    ),
                  );
                } else if (rawPayload.containsKey('baseData') &&
                    rawPayload['baseData'] is Map) {
                  baseData = SyncTimestamp.normalizeMapDates(
                    SupabaseSyncPayloadCodec.normalizeRemotePayload(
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
                      SupabaseSyncPayloadCodec.sanitizePayload(op.entityType, {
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
                  SupabaseSyncPayloadCodec.normalizeRemotePayload(
                    remoteOpened.data,
                  ),
                );
                remoteData['id'] ??= op.entityId;
                remoteData['revision'] = remoteOpened.record.revision;
                final diff = SyncEngine.tryAutoMergeCollision(
                  table: tableName,
                  entityId: op.entityId,
                  localData: cleanPayload,
                  remoteData: remoteData,
                  baseData: rawPayload['_base'] is Map
                      ? SupabaseSyncPayloadCodec.normalizeRemotePayload(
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
}
