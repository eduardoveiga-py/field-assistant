part of 'supabase_sync_service.dart';

mixin _SupabaseSyncConflictReconciler on _SupabaseSyncServiceBase {
  bool _sameQueuedSnapshot(Map<String, dynamic> a, Map<String, dynamic> b) {
    const audit = {'ownerId', 'owner_id', 'revision', 'createdAt', 'updatedAt'};
    for (final key in {...a.keys, ...b.keys}) {
      if (audit.contains(key)) continue;
      final x = a[key], y = b[key];
      if (SyncTimestamp.dateFieldKeys.contains(key) && x != null && y != null) {
        final dx = SyncTimestamp.parse(x), dy = SyncTimestamp.parse(y);
        if (dx != null &&
            dy != null &&
            dx.millisecondsSinceEpoch ~/ 1000 ==
                dy.millisecondsSinceEpoch ~/ 1000) {
          continue;
        }
      }
      if (!_valuesEqualNormalized(x, y)) return false;
    }
    return true;
  }

  /// Compacta apenas cadeias verificáveis, ainda não enviadas. Também consolida
  /// com segurança cadeias estritamente `pending` (sem tentativas/erros anteriores)
  /// cujo estado final coincida com o snapshot atual do SQLite quando produtores
  /// antigos omitiram `_base`.
  @override
  Future<void> _coalescePendingChanges({
    bool forceResetPendingAttempts = false,
  }) async {
    await db.transaction(() async {
      if (forceResetPendingAttempts) {
        await (db.update(db.syncQueue)..where(
              (tbl) =>
                  tbl.status.equals('pending') |
                  tbl.status.equals('in_progress'),
            ))
            .write(
              const SyncQueueCompanion(
                status: drift.Value('pending'),
                attempts: drift.Value(0),
                lastError: drift.Value(null),
                lastAttemptAt: drift.Value(null),
              ),
            );
      }
      final all = await repository.getUnresolvedSyncOperations();
      final groups = <String, List<SyncQueueEntry>>{};
      for (final op in all) {
        final key = jsonEncode([
          SupabaseSyncPayloadCodec.mapEntityToRemoteTable(op.entityType),
          op.entityId,
        ]);
        (groups[key] ??= []).add(op);
      }
      for (final operations in groups.values) {
        // Mantém a proteção estrita de attempts != 0 para tabelas relacionais
        // (ex.: people — ver safety_regression_test.dart), mas permite consolidar
        // cadeias estritamente 'pending' de chaves singleton synced_kv_entries
        // (ex.: finance_ledger_v1) para não travar a fila em dezenas de pendências.
        final isSingletonKv =
            operations.first.entityType == 'synced_kv_entries';
        if (operations.length < 2 ||
            operations.any(
              (op) =>
                  op.status != 'pending' ||
                  (!isSingletonKv && op.attempts != 0),
            )) {
          continue;
        }
        final tableName = SupabaseSyncPayloadCodec.mapEntityToRemoteTable(
          operations.first.entityType,
        );
        final allInsertOrUpdate = operations.every(
          (op) =>
              const {'INSERT', 'UPDATE'}.contains(op.operation.toUpperCase()),
        );
        try {
          final payloads = <String, Map<String, dynamic>>{};
          int? revision(SyncQueueEntry op) {
            final payload = payloads[op.id]!;
            return (payload['revision'] as num?)?.toInt();
          }

          for (final op in operations) {
            final decoded = jsonDecode(op.payload);
            if (decoded is! Map<String, dynamic>) {
              throw const FormatException('payload');
            }
            payloads[op.id] = decoded;
          }

          var consolidatedStrict = false;
          if (allInsertOrUpdate &&
              operations.every((op) => revision(op) != null)) {
            operations.sort((a, b) => revision(a)!.compareTo(revision(b)!));
            if (operations
                .skip(1)
                .every((op) => op.operation.toUpperCase() == 'UPDATE')) {
              var valid = true;
              for (var i = 1; i < operations.length; i++) {
                final previous = operations[i - 1];
                final current = operations[i];
                final base = payloads[current.id]!['_base'];
                if (base is! Map ||
                    revision(current) != revision(previous)! + 1) {
                  valid = false;
                  break;
                }
                final previousSnapshot =
                    SupabaseSyncPayloadCodec.normalizeRemotePayload(
                      SupabaseSyncPayloadCodec.sanitizePayload(
                        previous.entityType,
                        payloads[previous.id]!,
                      ),
                    );
                final currentBase =
                    SupabaseSyncPayloadCodec.normalizeRemotePayload(
                      Map<String, dynamic>.from(base),
                    );
                if ((currentBase['revision'] as num?)?.toInt() !=
                        revision(previous) ||
                    !_sameQueuedSnapshot(previousSnapshot, currentBase)) {
                  valid = false;
                  break;
                }
              }
              final first = operations.first;
              final last = operations.last;
              final local = await _getLocalMap(tableName, last.entityId);
              final latest = SupabaseSyncPayloadCodec.normalizeRemotePayload(
                SupabaseSyncPayloadCodec.sanitizePayload(
                  last.entityType,
                  payloads[last.id]!,
                ),
              );
              final firstPayload = payloads[first.id]!;
              final canKeepBaseOrInsert =
                  first.operation.toUpperCase() != 'UPDATE' ||
                  firstPayload['_base'] is Map ||
                  firstPayload['baseData'] is Map;
              if (valid &&
                  canKeepBaseOrInsert &&
                  local != null &&
                  (local['revision'] as num?)?.toInt() == revision(last) &&
                  _sameQueuedSnapshot(latest, local)) {
                final combined = Map<String, dynamic>.from(payloads[last.id]!);
                combined.remove('_base');
                combined.remove('baseData');
                if (firstPayload['_base'] is Map) {
                  combined['_base'] = firstPayload['_base'];
                }
                if (firstPayload['baseData'] is Map) {
                  combined['baseData'] = firstPayload['baseData'];
                }
                await (db.update(
                  db.syncQueue,
                )..where((t) => t.id.equals(first.id))).write(
                  SyncQueueCompanion(
                    payload: drift.Value(jsonEncode(combined)),
                  ),
                );
                for (final superseded in operations.skip(1)) {
                  await (db.delete(
                    db.syncQueue,
                  )..where((t) => t.id.equals(superseded.id))).go();
                }
                consolidatedStrict = true;
              }
            }
          }

          if (!consolidatedStrict) {
            // Caminho seguro para cadeias puramente pending (ex.: UPDATEs legados de e-mail sem _base)
            operations.sort((a, b) {
              final cmp = a.createdAt.compareTo(b.createdAt);
              if (cmp != 0) return cmp;
              return (revision(a) ?? 0).compareTo(revision(b) ?? 0);
            });
            final prefixValid = operations
                .take(operations.length - 1)
                .every(
                  (op) => const {
                    'INSERT',
                    'UPDATE',
                  }.contains(op.operation.toUpperCase()),
                );
            final last = operations.last;
            final lastOpName = last.operation.toUpperCase();
            final tailValid = const {
              'INSERT',
              'UPDATE',
              'DELETE',
            }.contains(lastOpName);
            if (!prefixValid || !tailValid) continue;

            final local = await _getLocalMap(tableName, last.entityId);
            if (local == null) continue;

            final latestNormalized =
                SupabaseSyncPayloadCodec.normalizeRemotePayload(
                  SupabaseSyncPayloadCodec.sanitizePayload(
                    last.entityType,
                    payloads[last.id]!,
                  ),
                );
            final isSoftDeletedLocally = local['deletedAt'] != null;
            final matchesLatest = lastOpName == 'DELETE'
                ? isSoftDeletedLocally
                : (_sameQueuedSnapshot(latestNormalized, local) ||
                      (revision(last) != null &&
                          (local['revision'] as num?)?.toInt() ==
                              revision(last)));
            if (!matchesLatest) continue;

            final first = operations.first;
            final firstOpName = first.operation.toUpperCase();
            final combinedOp = lastOpName == 'DELETE'
                ? 'DELETE'
                : (firstOpName == 'INSERT' ? 'INSERT' : 'UPDATE');
            final combined = SyncTimestamp.normalizeMapDates(
              Map<String, dynamic>.from(local),
            );
            combined.remove('_base');
            combined.remove('baseData');
            if (combinedOp != 'INSERT') {
              for (final op in operations) {
                final p = payloads[op.id]!;
                if (p['_base'] is Map) {
                  combined['_base'] = p['_base'];
                  break;
                }
                if (p['baseData'] is Map) {
                  combined['baseData'] = p['baseData'];
                  break;
                }
              }
            }
            await (db.update(
              db.syncQueue,
            )..where((t) => t.id.equals(first.id))).write(
              SyncQueueCompanion(
                operation: drift.Value(combinedOp),
                payload: drift.Value(jsonEncode(combined)),
              ),
            );
            for (final superseded in operations.skip(1)) {
              await (db.delete(
                db.syncQueue,
              )..where((t) => t.id.equals(superseded.id))).go();
            }
          }
        } on FormatException {
          // Dados antigos ou incompletos não são consolidados automaticamente.
        } on TypeError {
          // Revisões ou bases incompatíveis exigem resolução explícita.
        }
      }
    });
  }

  /// Resolve um conflito da sync_queue aceitando a versão remota armazenada (ou baixando do servidor).
  @override
  Future<bool> resolveConflictAcceptRemote(String syncQueueId) async {
    if (!isConfigured && !_legacyTestMode) return false;
    SupabaseClient? client;
    String? activeOwnerId;
    if (!_legacyTestMode) {
      try {
        client = clientOverride ?? Supabase.instance.client;
      } catch (_) {
        return false;
      }
      final gate = await _evaluateSyncGate(client);
      if (gate.blockedResult != null) return false;
      activeOwnerId = gate.ownerId;
    }
    final op = await (db.select(
      db.syncQueue,
    )..where((t) => t.id.equals(syncQueueId))).getSingleOrNull();
    if (op == null) return false;

    final tableName = SupabaseSyncPayloadCodec.mapEntityToRemoteTable(
      op.entityType,
    );
    final otherOperations =
        await (db.select(db.syncQueue)..where(
              (t) =>
                  t.entityId.equals(op.entityId) &
                  t.id.isNotValue(op.id) &
                  t.status.isIn([
                    'pending',
                    'in_progress',
                    'failed',
                    'conflict',
                  ]),
            ))
            .get();
    if (otherOperations.any(
      (item) =>
          SupabaseSyncPayloadCodec.mapEntityToRemoteTable(item.entityType) ==
          tableName,
    )) {
      return false;
    }
    Map<String, dynamic>? remoteMap;
    try {
      final decoded = jsonDecode(op.payload);
      if (decoded is Map<String, dynamic> && decoded['_remote'] is Map) {
        remoteMap = SupabaseSyncPayloadCodec.normalizeRemotePayload(
          Map<String, dynamic>.from(decoded['_remote'] as Map),
        );
      }
    } catch (e, st) {
      AppLogger.debug(
        'Payload sem _remote JSON no conflito (${op.id}): $e',
        st,
      );
    }

    EncryptedRemoteRecord? authoritativeE2eeRemote;
    EncryptedRecordCheckpoint? e2eeCheckpoint;

    if (!_legacyTestMode && activeOwnerId != null) {
      final recordSync = await e2eeService.getRecordSync(activeOwnerId);
      e2eeCheckpoint = await e2eeService.getCheckpoint(activeOwnerId);
      if (recordSync == null || e2eeCheckpoint == null) return false;
      try {
        final route = await EncryptedRecord.route(
          key: recordSync.key,
          owner: recordSync.owner,
          entityType: tableName,
          entityId: op.entityId,
        );
        final remoteRecord = await recordSync.transport.fetch(route);
        if (remoteRecord != null) {
          final knownRevision = await e2eeCheckpoint.getKnownRevision(
            entityType: tableName,
            entityId: op.entityId,
          );
          if (remoteRecord.revision < knownRevision) {
            AppLogger.warning(
              'Rollback remoto detectado durante resolveConflictAcceptRemote ($tableName/${op.entityId})',
            );
            return false;
          }
          final opened = await EncryptedRecord.open(
            key: recordSync.key,
            owner: recordSync.owner,
            routeId: route,
            revision: remoteRecord.revision,
            envelope: remoteRecord.envelope,
          );
          if (opened['entityType'] != tableName ||
              opened['entityId'] != op.entityId) {
            return false;
          }
          if (opened['data'] is Map) {
            remoteMap = SupabaseSyncPayloadCodec.normalizeRemotePayload(
              Map<String, dynamic>.from(opened['data'] as Map),
            );
            remoteMap['id'] ??= op.entityId;
            remoteMap['revision'] = remoteRecord.revision;
            authoritativeE2eeRemote = remoteRecord;
          }
        }
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao buscar registro cifrado remoto para resolução de conflito',
          e,
          st,
        );
        return false;
      }
    } else if (remoteMap == null && isConfigured) {
      try {
        final legacyClient = clientOverride ?? Supabase.instance.client;
        final rows = await legacyClient
            .from(tableName)
            .select()
            .eq('id', op.entityId)
            .limit(1);
        if (rows.isNotEmpty) {
          remoteMap = SupabaseSyncPayloadCodec.normalizeRemotePayload(
            rows.first,
          );
        }
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao buscar registro remoto para resolução de conflito',
          e,
          st,
        );
      }
    }

    if (remoteMap == null) return false;

    final resolvedRemote = remoteMap;
    await db.transaction(() async {
      final isRemoteDeleted =
          resolvedRemote['_tombstone'] == true ||
          resolvedRemote['deletedAt'] != null ||
          resolvedRemote['deleted_at'] != null;
      final localExisting = await _getLocalMap(tableName, op.entityId);
      if (isRemoteDeleted) {
        if (localExisting != null) {
          await _softDeleteLocalEntry(
            tableName,
            op.entityId,
            resolvedRemote['deletedAt'] ?? resolvedRemote['deleted_at'],
          );
        }
      } else if (localExisting == null) {
        await _insertLocalEntry(tableName, resolvedRemote);
      } else {
        await _updateLocalEntry(tableName, resolvedRemote);
      }
      if (authoritativeE2eeRemote != null && e2eeCheckpoint != null) {
        await e2eeCheckpoint.recordPushedEnvelope(
          route: authoritativeE2eeRemote.route,
          revision: authoritativeE2eeRemote.revision,
          envelope: authoritativeE2eeRemote.envelope,
        );
      }
      await repository.markSyncOperationSuccess(op.id);
    });
    return true;
  }

  @override
  bool _hasConcurrentRemoteDivergence({
    required int remoteRev,
    required int localRev,
    required int? baseRev,
    required DateTime? remoteUpdated,
    required DateTime? localUpdated,
    required Map<String, dynamic> localData,
    required Map<String, dynamic> remoteData,
  }) {
    if (remoteRev > localRev) return true;
    if (baseRev != null && remoteRev > baseRev) return true;
    if (remoteUpdated != null &&
        localUpdated != null &&
        remoteUpdated.isAfter(localUpdated)) {
      return true;
    }
    if (remoteRev == localRev &&
        _recordsDifferNonAudit(localData, remoteData)) {
      return true;
    }
    return false;
  }

  bool _recordsDifferNonAudit(
    Map<String, dynamic> localData,
    Map<String, dynamic> remoteData,
  ) => SyncConflictResolver.recordsDifferNonAudit(localData, remoteData);

  bool _valuesEqualNormalized(dynamic a, dynamic b, {String? fieldKey}) =>
      SyncConflictResolver.valuesEqualNormalized(a, b, fieldKey: fieldKey);

  /// Reconcilia automaticamente conflitos falsos positivos ou mescláveis sem perda
  /// (ex: colisões de `INSERT` em `inbox_entries` por carimbos `retentionDate`
  /// ou exclusões já convergidas), inclusive filas presas de versões anteriores.
  Future<int> reconcileResolvableConflicts() =>
      _serializeSyncOperation(_reconcileResolvableConflictsInternal);

  Future<int> _reconcileResolvableConflictsInternal() async {
    final conflictOps =
        await (db.select(db.syncQueue)
              ..where((t) => t.status.equals('conflict'))
              ..orderBy([(t) => drift.OrderingTerm.asc(t.createdAt)]))
            .get();
    if (conflictOps.isEmpty) return 0;

    EncryptedRecordSync? recordSync;
    EncryptedRecordCheckpoint? checkpoint;
    if (!_legacyTestMode && isConfigured) {
      try {
        final client = clientOverride ?? Supabase.instance.client;
        final gate = await _evaluateSyncGate(client);
        if (gate.blockedResult == null && gate.ownerId != null) {
          recordSync = await e2eeService.getRecordSync(gate.ownerId!);
          checkpoint = await e2eeService.getCheckpoint(gate.ownerId!);
        }
      } catch (e, st) {
        AppLogger.debug(
          'Reconciliação automática operando somente com snapshot local _remote: $e',
          st,
        );
      }
    }

    var resolved = 0;
    for (final op in conflictOps) {
      try {
        final tableName = SupabaseSyncPayloadCodec.mapEntityToRemoteTable(
          op.entityType,
        );
        final decodedRaw = jsonDecode(op.payload);
        if (decodedRaw is! Map<String, dynamic>) continue;
        final decoded = Map<String, dynamic>.from(decodedRaw);

        Map<String, dynamic>? remoteMap;
        ({EncryptedRemoteRecord record, Map<String, dynamic> data})?
        liveRemoteOpened;

        if (decoded['_remote'] is Map) {
          remoteMap = SyncTimestamp.normalizeMapDates(
            SupabaseSyncPayloadCodec.normalizeRemotePayload(
              Map<String, dynamic>.from(decoded['_remote'] as Map),
            ),
          );
          remoteMap['id'] ??= op.entityId;
        } else if (recordSync != null) {
          try {
            liveRemoteOpened = await recordSync.readWithRecord(
              entityType: tableName,
              entityId: op.entityId,
            );
            if (liveRemoteOpened != null) {
              remoteMap = SyncTimestamp.normalizeMapDates(
                SupabaseSyncPayloadCodec.normalizeRemotePayload(
                  liveRemoteOpened.data,
                ),
              );
              remoteMap['id'] ??= op.entityId;
              remoteMap['revision'] = liveRemoteOpened.record.revision;
            }
          } catch (e, st) {
            AppLogger.debug(
              'Falha não-bloqueante ao buscar remoto na reconciliação de ${op.entityId}: $e',
              st,
            );
          }
        }

        if (remoteMap == null) continue;

        final opName = op.operation.toUpperCase();
        final isRemoteDeleted =
            remoteMap['_tombstone'] == true ||
            remoteMap['deletedAt'] != null ||
            remoteMap['deleted_at'] != null;

        if (opName == 'DELETE') {
          if (isRemoteDeleted) {
            await db.transaction(() async {
              if (liveRemoteOpened != null && checkpoint != null) {
                await checkpoint.recordPushedEnvelope(
                  route: liveRemoteOpened.record.route,
                  revision: liveRemoteOpened.record.revision,
                  envelope: liveRemoteOpened.record.envelope,
                );
              }
              await repository.markSyncOperationSuccess(op.id);
            });
            resolved++;
          }
          continue;
        }

        if (isRemoteDeleted || opName == 'HARD_DELETE') continue;

        final localMap = await _getLocalMap(tableName, op.entityId);
        if (localMap == null) continue;

        Map<String, dynamic>? baseData;
        if (decoded['_base'] is Map) {
          baseData = SyncTimestamp.normalizeMapDates(
            SupabaseSyncPayloadCodec.normalizeRemotePayload(
              Map<String, dynamic>.from(decoded['_base'] as Map),
            ),
          );
        }

        final autoMerge = SyncEngine.tryAutoMergeCollision(
          table: tableName,
          entityId: op.entityId,
          localData: localMap,
          remoteData: remoteMap,
          baseData: baseData,
        );
        if (autoMerge.hasConflict) continue;

        await db.transaction(() async {
          if (liveRemoteOpened != null && checkpoint != null) {
            await checkpoint.recordPushedEnvelope(
              route: liveRemoteOpened.record.route,
              revision: liveRemoteOpened.record.revision,
              envelope: liveRemoteOpened.record.envelope,
            );
          }
          if (autoMerge.mergedMatchesRemote) {
            await repository.markSyncOperationSuccess(op.id);
          } else {
            final remoteRev = (remoteMap!['revision'] as num?)?.toInt() ?? 1;
            final localRev = (localMap['revision'] as num?)?.toInt() ?? 1;
            final merged = Map<String, dynamic>.from(autoMerge.mergedData);
            merged['revision'] = max(remoteRev, localRev) + 1;
            merged['updatedAt'] = DateTime.now().toUtc().toIso8601String();
            await _updateLocalEntry(tableName, merged);
            final queued = Map<String, dynamic>.from(merged)
              ..['_base'] = remoteMap;
            await (db.update(
              db.syncQueue,
            )..where((t) => t.id.equals(op.id))).write(
              SyncQueueCompanion(
                operation: opName == 'INSERT'
                    ? const drift.Value('UPDATE')
                    : const drift.Value<String>.absent(),
                status: const drift.Value('pending'),
                attempts: const drift.Value(0),
                lastError: const drift.Value(null),
                lastAttemptAt: const drift.Value(null),
                payload: drift.Value(jsonEncode(queued)),
              ),
            );
          }
        });
        resolved++;
      } catch (e, st) {
        AppLogger.warning(
          'Erro ao tentar reconciliar conflito ${op.id}: $e',
          e,
          st,
        );
      }
    }

    if (resolved > 0) {
      final remainingConflicts = await (db.select(
        db.syncQueue,
      )..where((t) => t.status.equals('conflict'))).get();
      if (remainingConflicts.isEmpty) {
        _setStatus(SyncStatus.savedLocally);
      }
    }
    return resolved;
  }

  /// Resolve em lote todos os conflitos aceitando a versão da nuvem (Supabase).
  Future<({int resolved, int failed})> resolveAllConflictsAcceptRemote() async {
    final conflictOps =
        await (db.select(db.syncQueue)
              ..where((t) => t.status.equals('conflict'))
              ..orderBy([(t) => drift.OrderingTerm.asc(t.createdAt)]))
            .get();
    var resolved = 0;
    var failed = 0;
    for (final op in conflictOps) {
      final ok = await resolveConflictAcceptRemote(op.id);
      if (ok) {
        resolved++;
      } else {
        failed++;
      }
    }
    return (resolved: resolved, failed: failed);
  }

  /// Prepara em lote todos os conflitos mantendo a versão local e sincroniza em seguida.
  Future<int> resolveAllConflictsKeepLocal() async {
    final conflictOps =
        await (db.select(db.syncQueue)
              ..where((t) => t.status.equals('conflict'))
              ..orderBy([(t) => drift.OrderingTerm.asc(t.createdAt)]))
            .get();
    for (final op in conflictOps) {
      await repository.resolveSyncConflictKeepLocal(op.id);
    }
    return conflictOps.length;
  }
}
