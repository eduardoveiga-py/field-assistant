part of '../repository.dart';

mixin _SyncQueueRepository on _AppRepositoryBase {
  Future<List<SyncQueueEntry>> getPendingSyncOperations({
    bool respectBackoff = false,
  }) async {
    final rows =
        await (db.select(db.syncQueue)
              ..where(
                (tbl) =>
                    tbl.status.equals('pending') |
                    tbl.status.equals('in_progress'),
              )
              ..orderBy([
                (t) => OrderingTerm(
                  expression: t.createdAt,
                  mode: OrderingMode.asc,
                ),
              ]))
            .get();
    if (!respectBackoff) return rows;
    final now = DateTime.now();
    return rows.where((op) {
      if (op.attempts <= 0) return true;
      final lastAttempt = op.lastAttemptAt ?? op.createdAt;
      return now.difference(lastAttempt) >=
          AppRepository.backoffFor(op.attempts);
    }).toList();
  }

  Future<List<SyncQueueEntry>> getFailedSyncOperations() {
    return (db.select(db.syncQueue)
          ..where((tbl) => tbl.status.equals('failed'))
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc),
          ]))
        .get();
  }

  Future<List<SyncQueueEntry>> getConflictSyncOperations() {
    return (db.select(db.syncQueue)
          ..where((tbl) => tbl.status.equals('conflict'))
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc),
          ]))
        .get();
  }

  Future<List<SyncQueueEntry>> getUnresolvedSyncOperations() {
    return (db.select(db.syncQueue)
          ..where(
            (tbl) => tbl.status.isIn([
              'pending',
              'in_progress',
              'failed',
              'conflict',
            ]),
          )
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc),
          ]))
        .get();
  }

  Stream<({int pending, int failed, int conflict})> watchSyncQueueCounts() {
    return (db.select(db.syncQueue)..where(
          (tbl) =>
              tbl.status.isIn(['pending', 'in_progress', 'failed', 'conflict']),
        ))
        .watch()
        .map((rows) {
          int pending = 0;
          int failed = 0;
          int conflict = 0;
          for (final row in rows) {
            if (row.status == 'failed') {
              failed++;
            } else if (row.status == 'conflict') {
              conflict++;
            } else {
              pending++;
            }
          }
          return (pending: pending, failed: failed, conflict: conflict);
        });
  }

  /// Expulga operações antigas já sincronizadas para prevenir inchaço do SQLite e backup
  Future<int> pruneOldSyncedOperations({
    Duration maxAge = const Duration(days: 30),
  }) async {
    final cutoff = DateTime.now().subtract(maxAge);
    return (db.delete(db.syncQueue)..where(
          (tbl) =>
              tbl.status.equals('synced') &
              tbl.createdAt.isSmallerThanValue(cutoff),
        ))
        .go();
  }

  Future<void> markSyncOperationSuccess(String id) async {
    await (db.update(db.syncQueue)..where((tbl) => tbl.id.equals(id))).write(
      const SyncQueueCompanion(status: Value('synced')),
    );
  }

  Future<void> markSyncOperationFailed(
    String id,
    String error, {
    bool forceFailed = false,
  }) async {
    final op = await (db.select(
      db.syncQueue,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
    if (op != null) {
      final nextAttempts = op.attempts + 1;
      await (db.update(db.syncQueue)..where((tbl) => tbl.id.equals(id))).write(
        SyncQueueCompanion(
          status: Value(
            (forceFailed || nextAttempts >= AppRepository.maxSyncAttempts)
                ? 'failed'
                : 'pending',
          ),
          attempts: Value(nextAttempts),
          lastError: Value(error),
          lastAttemptAt: Value(DateTime.now()),
        ),
      );
    }
  }

  Future<void> markSyncOperationConflict(
    String id,
    String error, {
    Map<String, dynamic>? remoteData,
    List<Map<String, dynamic>>? conflicts,
  }) async {
    final op = await (db.select(
      db.syncQueue,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
    if (op == null) return;

    String updatedPayload = op.payload;
    if (remoteData != null || conflicts != null) {
      try {
        final decoded = jsonDecode(op.payload);
        if (decoded is Map<String, dynamic>) {
          if (remoteData != null) decoded['_remote'] = remoteData;
          if (conflicts != null) decoded['_conflicts'] = conflicts;
          updatedPayload = jsonEncode(decoded);
        }
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao anexar metadados de conflito no payload de $id',
          e,
          st,
        );
      }
    }

    await (db.update(db.syncQueue)..where((tbl) => tbl.id.equals(id))).write(
      SyncQueueCompanion(
        status: const Value('conflict'),
        attempts: Value(op.attempts + 1),
        lastError: Value(error),
        lastAttemptAt: Value(DateTime.now()),
        payload: Value(updatedPayload),
      ),
    );
  }

  Future<int> retrySyncOperation(String id) async {
    return (db.update(db.syncQueue)..where((tbl) => tbl.id.equals(id))).write(
      const SyncQueueCompanion(
        status: Value('pending'),
        attempts: Value(0),
        lastError: Value(null),
        lastAttemptAt: Value(null),
      ),
    );
  }

  Future<void> resolveSyncConflictKeepLocal(String id) async {
    final op = await (db.select(
      db.syncQueue,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
    if (op == null) return;
    Map<String, dynamic> decoded = {};
    try {
      final raw = jsonDecode(op.payload);
      if (raw is Map<String, dynamic>) {
        decoded = Map<String, dynamic>.from(raw);
      }
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao decodificar payload ao manter versão local de $id',
        e,
        st,
      );
    }

    final now = DateTime.now().toUtc();
    final remoteRev = (decoded['_remote'] is Map)
        ? ((decoded['_remote']['revision'] as num?)?.toInt() ?? 1)
        : 1;
    final currentRev = (decoded['revision'] as num?)?.toInt() ?? 1;
    final nextRev = (remoteRev >= currentRev ? remoteRev : currentRev) + 1;
    decoded['revision'] = nextRev;
    decoded['updatedAt'] = now.toIso8601String();
    final hasRemoteBase = decoded['_remote'] is Map;
    if (hasRemoteBase) {
      decoded['_base'] = Map<String, dynamic>.from(decoded['_remote'] as Map);
    }
    decoded.remove('_remote');
    decoded.remove('_conflicts');

    final nextOperation =
        (op.operation.toUpperCase() == 'INSERT' && hasRemoteBase)
        ? const Value('UPDATE')
        : const Value<String>.absent();

    await db.transaction(() async {
      await _updateLocalEntityRevisionOnResolve(
        entityType: op.entityType,
        entityId: op.entityId,
        revision: nextRev,
        updatedAt: now,
      );
      await (db.update(db.syncQueue)..where((tbl) => tbl.id.equals(id))).write(
        SyncQueueCompanion(
          operation: nextOperation,
          status: const Value('pending'),
          attempts: const Value(0),
          lastError: const Value(null),
          lastAttemptAt: const Value(null),
          payload: Value(jsonEncode(decoded)),
        ),
      );
    });
  }

  static const Set<String> _revisionedTables = {
    'people',
    'visits',
    'bible_studies',
    'study_participants',
    'study_sessions',
    'appointments',
    'activity_records',
    'voice_notes',
    'phone_contacts',
    'territory_landmarks',
    'family_ties',
    'ministry_experiences',
    'person_photos',
    'person_publications',
    'research_articles',
    'research_tags',
    'territory_sectors',
    'student_manual_order',
    'app_languages',
    'ticuna_tags',
    'external_calendar_events',
    'calendar_event_links',
    'inbox_entries',
    'email_remote_actions',
    'synced_kv_entries',
    'projects',
    'tasks',
    'knowledge_notes',
    'knowledge_questions',
    'knowledge_documents',
    'knowledge_resources',
  };

  Future<void> _updateLocalEntityRevisionOnResolve({
    required String entityType,
    required String entityId,
    required int revision,
    required DateTime updatedAt,
  }) async {
    final normalized = entityType.toLowerCase();
    final tableName = switch (normalized) {
      'person' => 'people',
      'visit' => 'visits',
      'biblestudy' || 'biblestudies' => 'bible_studies',
      'studyparticipant' ||
      'studyparticipants' ||
      'biblestudyparticipants' ||
      'bible_study_participants' => 'study_participants',
      'studysession' ||
      'studysessions' ||
      'biblestudysessions' ||
      'bible_study_sessions' => 'study_sessions',
      'appointment' => 'appointments',
      'activityrecord' || 'activityrecords' => 'activity_records',
      'voicenote' || 'voicenotes' => 'voice_notes',
      'phonecontact' || 'phonecontacts' => 'phone_contacts',
      'territorylandmark' || 'territorylandmarks' => 'territory_landmarks',
      'familytie' || 'familyties' => 'family_ties',
      'ministryexperience' || 'ministryexperiences' => 'ministry_experiences',
      'personphoto' || 'personphotos' => 'person_photos',
      'personpublication' || 'personpublications' => 'person_publications',
      'researcharticle' || 'researcharticles' => 'research_articles',
      'researchtag' || 'researchtags' => 'research_tags',
      'territorysector' || 'territorysectors' => 'territory_sectors',
      'applanguage' || 'applanguages' => 'app_languages',
      'ticunatag' || 'ticunatags' => 'ticuna_tags',
      'studentmanualorder' => 'student_manual_order',
      'externalcalendarevent' ||
      'externalcalendarevents' => 'external_calendar_events',
      'calendareventlink' || 'calendareventlinks' => 'calendar_event_links',
      'emailremoteaction' || 'emailremoteactions' => 'email_remote_actions',
      'syncedkventry' || 'syncedkventries' => 'synced_kv_entries',
      _ => normalized,
    };
    if (!_revisionedTables.contains(tableName)) return;
    final pkCol = tableName == 'student_manual_order' ? 'study_id' : 'id';
    final updatedVal = tableName == 'ticuna_tags'
        ? Variable.withString(updatedAt.toUtc().toIso8601String())
        : Variable.withInt(updatedAt.millisecondsSinceEpoch ~/ 1000);
    await db.customUpdate(
      'UPDATE $tableName SET revision = ?, updated_at = ? WHERE $pkCol = ?',
      variables: [
        Variable.withInt(revision),
        updatedVal,
        Variable.withString(entityId),
      ],
    );
  }

  /// Reinicia todas as operações com falha definitiva ('failed' - dead letter) para nova tentativa
  Future<int> retryAllFailedOperations() async {
    return (db.update(
      db.syncQueue,
    )..where((tbl) => tbl.status.equals('failed'))).write(
      const SyncQueueCompanion(
        status: Value('pending'),
        attempts: Value(0),
        lastError: Value(null),
        lastAttemptAt: Value(null),
      ),
    );
  }
}
