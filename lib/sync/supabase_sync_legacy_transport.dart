part of 'supabase_sync_service.dart';

mixin _SupabaseSyncLegacyTransport on _SupabaseSyncServiceBase {
  /// Busca e avalia alterações remotas mais recentes de forma incremental e paginada
  @override
  Future<SyncProcessResult> fetchRemoteChanges() =>
      _serializeSyncOperation(_fetchRemoteChanges);

  Future<SyncProcessResult> _fetchRemoteChanges() async {
    if (!isConfigured) {
      _setStatus(SyncStatus.waitingConnection);
      return const SyncProcessResult(
        totalProcessed: 0,
        successCount: 0,
        failureCount: 0,
        conflictCount: 0,
        errors: ['Supabase não configurado. Busca remota suspensa.'],
        message: 'Supabase não configurado. Busca remota suspensa.',
      );
    }

    SupabaseClient? client;
    try {
      client = clientOverride ?? Supabase.instance.client;
    } catch (e, st) {
      AppLogger.warning(
        'Cliente Supabase indisponível durante fetchRemoteChanges',
        e,
        st,
      );
      return const SyncProcessResult(
        totalProcessed: 0,
        successCount: 0,
        failureCount: 0,
        conflictCount: 0,
        message: 'Cliente Supabase indisponível.',
        errors: ['Cliente Supabase indisponível.'],
      );
    }

    if (!_legacyTestMode) {
      final gate = await _evaluateSyncGate(client);
      if (gate.blockedResult != null) return gate.blockedResult!;
      return _fetchRemoteChangesE2ee(client, gate.ownerId!);
    }

    await _coalescePendingChanges();
    int totalProcessed = 0;
    int successCount = 0;
    int failureCount = 0;
    int conflictCount = 0;
    final List<String> errors = [];

    for (final table in SupabaseSyncService.syncTables) {
      try {
        final kvRow =
            await (db.select(db.appKvStore)
                  ..where((t) => t.key.equals('last_synced_at_$table')))
                .getSingleOrNull();
        final lastSyncedAt = SyncTimestamp.parse(kvRow?.value);

        const pageSize = 100;
        DateTime? newestUpdatedAt;
        String? pageTimestamp;
        String? pageId;
        var tableHadFailure = false;

        while (true) {
          var query = client.from(table).select();
          if (lastSyncedAt != null) {
            // Releia o último timestamp: registros distintos podem compartilhá-lo.
            query = query.gte(
              'updated_at',
              lastSyncedAt.toUtc().toIso8601String(),
            );
          }
          if (pageTimestamp != null && pageId != null) {
            query = query.or(
              'updated_at.gt.$pageTimestamp,and(updated_at.eq.$pageTimestamp,id.gt.$pageId)',
            );
          }

          final res = await query
              .order('updated_at', ascending: true)
              .order('id', ascending: true)
              .limit(pageSize);
          final List rows = res as List;
          if (rows.isEmpty) break;

          for (final rawItem in rows) {
            totalProcessed++;
            final map = rawItem as Map<String, dynamic>;
            final updatedAtRaw = map['updated_at'] ?? map['updatedAt'];
            final dt = SyncTimestamp.parse(updatedAtRaw);
            if (dt == null ||
                map['id'] == null ||
                map['id'].toString().isEmpty) {
              tableHadFailure = true;
              failureCount++;
              errors.add(
                'Registro remoto em $table sem ID ou updated_at válido.',
              );
              continue;
            }

            final applied = await _applyRemoteRecord(
              table: table,
              remoteRecord: map,
              client: client,
              errors: errors,
            );

            if (applied) {
              successCount++;
              if (table == 'appointments' && map['id'] != null) {
                try {
                  await AppointmentDomainConflictDetector.detectAndRecordOverlaps(
                    db,
                    appointmentId: map['id'].toString(),
                  );
                } catch (e) {
                  AppLogger.warning(
                    'Falha ao verificar conflito de domínio de agenda para ${map['id']}: $e',
                  );
                }
              } else if (table == 'bible_studies' && map['id'] != null) {
                try {
                  await BibleStudyDomainConflictDetector.detectAndRecordConflicts(
                    db,
                    studyId: map['id'].toString(),
                  );
                } catch (e) {
                  AppLogger.warning(
                    'Falha ao verificar conflito de domínio de estudo bíblico para ${map['id']}: $e',
                  );
                }
              } else if (table == 'tasks' && map['id'] != null) {
                try {
                  await TaskDomainConflictDetector.detectAndRecordConflicts(
                    db,
                    taskId: map['id'].toString(),
                  );
                } catch (e) {
                  AppLogger.warning(
                    'Falha ao verificar conflito de domínio de tarefa para ${map['id']}: $e',
                  );
                }
              }
              if (newestUpdatedAt == null || dt.isAfter(newestUpdatedAt)) {
                newestUpdatedAt = dt;
              }
            } else {
              tableHadFailure = true;
              if (_currentStatus == SyncStatus.conflict) {
                conflictCount++;
              } else {
                failureCount++;
              }
            }
          }

          if (rows.length < pageSize) break;
          final last = rows.last as Map<String, dynamic>;
          final lastTimestamp = SyncTimestamp.parse(
            last['updated_at'] ?? last['updatedAt'],
          );
          final lastId = last['id']?.toString();
          if (lastTimestamp == null || lastId == null || lastId.isEmpty) {
            throw StateError('Página de $table sem timestamp ou ID válido.');
          }
          final nextTimestamp = lastTimestamp.toUtc().toIso8601String();
          if (pageTimestamp == nextTimestamp && pageId == lastId) {
            throw StateError('A paginação de $table não avançou.');
          }
          pageTimestamp = nextTimestamp;
          pageId = lastId;
        }

        if (!tableHadFailure && newestUpdatedAt != null) {
          await db
              .into(db.appKvStore)
              .insertOnConflictUpdate(
                AppKvStoreCompanion.insert(
                  key: 'last_synced_at_$table',
                  value: newestUpdatedAt.toUtc().toIso8601String(),
                  updatedAt: drift.Value(DateTime.now()),
                ),
              );
        }
      } catch (e) {
        final err = 'Erro ao buscar alterações na tabela $table: $e';
        errors.add(err);
        failureCount++;
        _setStatus(SyncStatus.error);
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
          '$totalProcessed registros remotos avaliados. $successCount mesclados com sucesso, $conflictCount conflitos, $failureCount falhas.',
    );
  }

  /// Processa a fila persistente de sincronização com backoff exponencial e detecção de conflitos.
  @override
  Future<SyncProcessResult> processQueue() =>
      _serializeSyncOperation(_processQueue);

  Future<SyncProcessResult> _processQueue() async {
    if (!isConfigured) {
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
            errors: [
              'Há ${unresolved.length} operações não resolvidas na fila.',
            ],
            message: 'Existem alterações locais pendentes de resolução.',
          );
        }
        _setStatus(SyncStatus.synced);
        return const SyncProcessResult(
          totalProcessed: 0,
          successCount: 0,
          failureCount: 0,
          conflictCount: 0,
          message: 'Fila de sincronização vazia. Todos os registros locais estão preservados.',
        );
      }
      _setStatus(SyncStatus.waitingConnection);
      return SyncProcessResult(
        totalProcessed: pendingOps.length,
        successCount: 0,
        failureCount: 0,
        conflictCount: 0,
        errors: const [
          'Supabase não configurado; alterações ainda não enviadas.',
        ],
        message:
            'Supabase não configurado. ${pendingOps.length} registros mantidos salvos localmente no SQLite.',
      );
    }

    SupabaseClient? client;
    try {
      client = clientOverride ?? Supabase.instance.client;
    } catch (e, st) {
      AppLogger.warning(
        'Cliente Supabase não inicializado no processQueue',
        e,
        st,
      );
      _setStatus(SyncStatus.waitingConnection);
      final pendingOps = await repository.getPendingSyncOperations();
      return SyncProcessResult(
        totalProcessed: pendingOps.length,
        successCount: 0,
        failureCount: 0,
        conflictCount: 0,
        errors: const ['Cliente Supabase não inicializado.'],
        message: 'Cliente Supabase não inicializado. Registros salvos com segurança localmente.',
      );
    }

    if (!_legacyTestMode) {
      final gate = await _evaluateSyncGate(client);
      if (gate.blockedResult != null) return gate.blockedResult!;
      return _processQueueE2ee(client, gate.ownerId!);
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
        message: 'Fila de sincronização vazia. Todos os registros locais estão preservados.',
      );
    }

    _setStatus(SyncStatus.syncing);

    int success = 0;
    int failure = 0;
    int conflicts = 0;
    int deferred = 0;
    final List<String> errors = [];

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
            'Operações não resolvidas para $tableName (${op.entityId}); envio suspenso para preservar os dados.',
          );
          continue;
        }
        final Map<String, dynamic> rawPayload =
            jsonDecode(op.payload) as Map<String, dynamic>;
        final operation = op.operation.toUpperCase();

        // F7/M10: Hidratação completa a partir do SQLite local antes do envio
        var cleanPayload = SyncTimestamp.normalizeMapDates(
          SupabaseSyncPayloadCodec.normalizeRemotePayload(
            SupabaseSyncPayloadCodec.sanitizePayload(op.entityType, rawPayload),
          ),
        );
        final localRowMap = await _getLocalMap(tableName, op.entityId);
        if (localRowMap != null) {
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
          // C2 Camada 1: Pré-verificação estrita de revisão remota e merge 3-way
          final rawRemoteRows = await client
              .from(tableName)
              .select()
              .eq('id', op.entityId)
              .limit(1);
          final remoteRows = (rawRemoteRows as List)
              .whereType<Map<String, dynamic>>()
              .where((r) => r['id']?.toString() == op.entityId)
              .toList();
          if (remoteRows.isNotEmpty) {
            final remoteRecord = remoteRows.first;
            final normalizedRemote = SyncTimestamp.normalizeMapDates(
              SupabaseSyncPayloadCodec.normalizeRemotePayload(remoteRecord),
            );
            final remoteRev = normalizedRemote['revision'] as int? ?? 1;
            final localRev = cleanPayload['revision'] as int? ?? 1;
            final remoteUpdated = SyncTimestamp.parse(
              normalizedRemote['updatedAt'] ?? normalizedRemote['updated_at'],
            );
            final localUpdated = SyncTimestamp.parse(
              cleanPayload['updatedAt'] ?? cleanPayload['updated_at'],
            );

            final baseData =
                rawPayload.containsKey('_base') && rawPayload['_base'] is Map
                ? SyncTimestamp.normalizeMapDates(
                    SupabaseSyncPayloadCodec.normalizeRemotePayload(
                      rawPayload['_base'] as Map<String, dynamic>,
                    ),
                  )
                : <String, dynamic>{};
            final baseRev = (baseData['revision'] as num?)?.toInt();

            if (_hasConcurrentRemoteDivergence(
              remoteRev: remoteRev,
              localRev: localRev,
              baseRev: baseRev,
              remoteUpdated: remoteUpdated,
              localUpdated: localUpdated,
              localData: cleanPayload,
              remoteData: normalizedRemote,
            )) {
              final autoMerge = SyncEngine.tryAutoMergeCollision(
                table: tableName,
                entityId: op.entityId,
                localData: cleanPayload,
                remoteData: normalizedRemote,
                baseData: baseData,
              );
              if (autoMerge.hasConflict) {
                conflicts++;
                _setStatus(SyncStatus.conflict);
                final err =
                    'Conflito de mesclagem 3-way detectado em ${op.entityType} (${op.entityId})';
                errors.add(err);
                await repository.markSyncOperationConflict(
                  op.id,
                  err,
                  remoteData: normalizedRemote,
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
                continue;
              } else {
                cleanPayload.addAll(autoMerge.mergedData);
                cleanPayload['revision'] = remoteRev + 1;
                cleanPayload['updatedAt'] = DateTime.now()
                    .toUtc()
                    .toIso8601String();
                await db.transaction(() async {
                  final currentOp = await (db.select(
                    db.syncQueue,
                  )..where((t) => t.id.equals(op.id))).getSingleOrNull();
                  final currentLocal = await _getLocalMap(
                    tableName,
                    op.entityId,
                  );
                  if (currentOp == null ||
                      currentOp.status != 'pending' ||
                      currentOp.payload != op.payload ||
                      jsonEncode(currentLocal) != jsonEncode(localRowMap)) {
                    throw StateError(
                      'Registro local mudou durante a sincronização; tente novamente.',
                    );
                  }
                  await _updateLocalEntry(tableName, cleanPayload);
                });
              }
            }
          }

          // Caminho exclusivo do harness legado de testes (_legacyTestMode).
          // Em produção (! _legacyTestMode), _processQueue já delegou a _processQueueE2ee.
          final remotePayload = SupabaseSyncPayloadCodec.toRemotePayload(
            op.entityType,
            cleanPayload,
          );
          final currentUserId =
              client.auth.currentUser?.id ??
              client.auth.currentSession?.user.id;
          if (currentUserId != null && currentUserId.isNotEmpty) {
            remotePayload['owner_id'] = currentUserId;
          }

          if (tableName == 'person_photos') {
            final photoOk = await _uploadPersonPhoto(
              op.entityId,
              remotePayload,
              client,
              errors,
            );
            if (!photoOk) {
              failure++;
              await repository.markSyncOperationFailed(
                op.id,
                'Falha no upload binário da foto para o Storage (person_photos)',
              );
              continue;
            }
          }

          // A gravação deve ser atômica no servidor. Nunca contorne a trava
          // com um upsert direto quando a RPC falhar ou retornar algo inesperado.
          final rpcRes = await client.rpc(
            'sync_upsert_if_unchanged',
            params: {
              'p_table': tableName,
              'p_payload': remotePayload,
              'p_expected_record': remoteRows.isEmpty ? null : remoteRows.first,
            },
          );
          if (rpcRes is! Map<String, dynamic>) {
            throw StateError(
              'Resposta inválida da RPC sync_upsert_if_unchanged.',
            );
          }
          if (rpcRes['conflict'] == true ||
              rpcRes['code']?.toString() == '23505') {
            conflicts++;
            _setStatus(SyncStatus.conflict);
            final serverRec = rpcRes['server_record'] is Map<String, dynamic>
                ? SupabaseSyncPayloadCodec.normalizeRemotePayload(
                    rpcRes['server_record'] as Map<String, dynamic>,
                  )
                : null;
            final err =
                'Conflito otimista detectado pelo servidor em ${op.entityType} (${op.entityId})';
            errors.add(err);
            await repository.markSyncOperationConflict(
              op.id,
              err,
              remoteData: serverRec,
            );
            continue;
          }
          if (rpcRes['success'] != true) {
            throw StateError(
              'RPC sync_upsert_if_unchanged não confirmou a gravação.',
            );
          }

          if (tableName == 'voice_notes') {
            final audioOk = await _uploadVoiceNoteAudio(
              op.entityId,
              client,
              errors,
            );
            if (!audioOk) {
              failure++;
              await repository.markSyncOperationFailed(
                op.id,
                'Falha no upload do arquivo binário de áudio para o Storage',
              );
              continue;
            }
          } else if (tableName == 'ticuna_words' ||
              tableName == 'ticuna_phrases') {
            final audioOk = await _uploadTicunaAudio(
              op.entityId,
              op.entityType,
              cleanPayload,
              client,
              errors,
            );
            if (!audioOk) {
              failure++;
              await repository.markSyncOperationFailed(
                op.id,
                'Falha no upload do arquivo binário de áudio Ticuna para o Storage',
              );
              continue;
            }
          } else if (tableName == 'knowledge_documents') {
            final docOk = await _uploadKnowledgeDocument(
              op.entityId,
              client,
              errors,
            );
            if (!docOk) {
              failure++;
              await repository.markSyncOperationFailed(
                op.id,
                'Falha no upload do arquivo binário do documento para o Storage (knowledge_vault)',
              );
              continue;
            }
          }

          final acknowledged =
              await (db.update(db.syncQueue)..where(
                    (t) =>
                        t.id.equals(op.id) &
                        t.payload.equals(op.payload) &
                        t.status.isIn(['pending', 'in_progress']),
                  ))
                  .write(
                    const SyncQueueCompanion(status: drift.Value('synced')),
                  );
          if (acknowledged == 0) {
            failure++;
            errors.add(
              'A operação ${op.id} mudou durante o envio e permanece pendente.',
            );
          } else {
            success++;
          }
        } else if (operation == 'DELETE') {
          // Sem base verificável, apagar poderia ocultar alteração feita em outro aparelho.
          final rows = await client
              .from(tableName)
              .select()
              .eq('id', op.entityId)
              .limit(1);
          if (rows.isNotEmpty) {
            final remote = Map<String, dynamic>.from(rows.first);
            final base = rawPayload['_base'];
            final baseRevision = base is Map
                ? (base['revision'] as num?)?.toInt()
                : null;
            final remoteRevision = (remote['revision'] as num?)?.toInt();
            final baseUpdated = base is Map
                ? SyncTimestamp.parse(base['updatedAt'] ?? base['updated_at'])
                : null;
            final remoteUpdated = SyncTimestamp.parse(remote['updated_at']);
            if (baseRevision == null ||
                remoteRevision != baseRevision ||
                baseUpdated == null ||
                remoteUpdated == null ||
                baseUpdated.millisecondsSinceEpoch ~/ 1000 !=
                    remoteUpdated.millisecondsSinceEpoch ~/ 1000) {
              conflicts++;
              final message =
                  'Exclusão suspensa: estado remoto não corresponde à base em $tableName (${op.entityId}).';
              errors.add(message);
              await repository.markSyncOperationConflict(
                op.id,
                message,
                remoteData: SupabaseSyncPayloadCodec.normalizeRemotePayload(
                  remote,
                ),
              );
              continue;
            }
            final nowIso = DateTime.now().toUtc().toIso8601String();
            final result = await client.rpc(
              'sync_upsert_if_unchanged',
              params: {
                'p_table': tableName,
                'p_payload': {
                  'id': op.entityId,
                  'deleted_at': nowIso,
                  'updated_at': nowIso,
                  'revision':
                      (cleanPayload['revision'] as num?)?.toInt() ??
                      baseRevision + 1,
                },
                'p_expected_record': remote,
              },
            );
            if (result is! Map || result['success'] != true) {
              conflicts++;
              final message =
                  'Exclusão suspensa: registro remoto mudou durante a operação em $tableName (${op.entityId}).';
              errors.add(message);
              await repository.markSyncOperationConflict(op.id, message);
              continue;
            }
          }
          // A lixeira deve ser restaurável: não remover binários no soft delete.
          final acknowledged =
              await (db.update(db.syncQueue)..where(
                    (t) =>
                        t.id.equals(op.id) &
                        t.payload.equals(op.payload) &
                        t.status.isIn(['pending', 'in_progress']),
                  ))
                  .write(
                    const SyncQueueCompanion(status: drift.Value('synced')),
                  );
          if (acknowledged == 0) {
            failure++;
            errors.add(
              'A operação ${op.id} mudou durante o envio e permanece pendente.',
            );
          } else {
            success++;
          }
        } else if (operation == 'HARD_DELETE') {
          // Filas legadas não conservam a base da exclusão definitiva, e remover
          // objetos de Storage não é atômico com PostgreSQL. Falhar fechado até
          // existir um protocolo recuperável com base e limpeza idempotente.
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
      } on PostgrestException catch (e) {
        if (e.code == '23505' || e.code == '409') {
          conflicts++;
          _setStatus(SyncStatus.conflict);
          final err =
              'Conflito detectado na operação ${op.id} (${op.entityType}): ${e.message}';
          errors.add(err);
          await repository.markSyncOperationConflict(op.id, err);
        } else {
          failure++;
          final err =
              'Erro PostgREST na operação ${op.id} (${op.entityType}): ${e.message}';
          errors.add(err);
          await repository.markSyncOperationFailed(op.id, err);
        }
      } catch (e) {
        failure++;
        final err = 'Erro na operação ${op.id} (${op.entityType}): $e';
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

    // Expulga operações sincronizadas antigas (> 30 dias) para manter o SQLite leve e veloz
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
          'Sincronização: $success enviados, $failure falhas, $conflicts conflitos, ${remaining.length} pendentes.',
    );
  }
}
