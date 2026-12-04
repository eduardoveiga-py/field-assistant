import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../core/sync_timestamp.dart';
import '../core/tag_normalizer.dart';
import '../notifications/local_reminder_service.dart';
import 'app_database.dart';

part 'domains/people_visits_repository.dart';
part 'domains/studies_schedule_repository.dart';
part 'domains/trash_and_maintenance_repository.dart';
part 'domains/sync_queue_repository.dart';

abstract class _AppRepositoryBase {
  AppDatabase get db;
  Uuid get _uuid;

  Future<List<BibleStudyEntry>> getAllStudies();

  Map<String, dynamic> _fullSyncJson(Map<String, dynamic> raw) {
    return SyncTimestamp.normalizeMapDates(raw);
  }

  Future<void> recordSyncOperation({
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
    Map<String, dynamic>? baseData,
  }) async {
    final finalPayload = _fullSyncJson(payload);
    if (baseData != null) {
      finalPayload['_base'] = _fullSyncJson(baseData);
    }
    await db
        .into(db.syncQueue)
        .insert(
          SyncQueueCompanion.insert(
            id: _uuid.v4(),
            entityType: entityType,
            entityId: entityId,
            operation: operation,
            payload: jsonEncode(finalPayload),
            createdAt: DateTime.now(),
            status: const Value('pending'),
          ),
        );
  }

  Future<void> _recordSyncOperation({
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
    Map<String, dynamic>? baseData,
  }) => recordSyncOperation(
    entityType: entityType,
    entityId: entityId,
    operation: operation,
    payload: payload,
    baseData: baseData,
  );
}

class AppRepository extends _AppRepositoryBase
    with
        _PeopleVisitsRepository,
        _StudiesScheduleRepository,
        _TrashAndMaintenanceRepository,
        _SyncQueueRepository {
  @override
  final AppDatabase db;
  @override
  final Uuid _uuid = const Uuid();

  AppRepository(this.db);

  static const int maxSyncAttempts = 5;

  static Duration backoffFor(int attempts) {
    final seconds = pow(2, attempts).clamp(1, 300).toInt();
    return Duration(seconds: seconds);
  }
}
