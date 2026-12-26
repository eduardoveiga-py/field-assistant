import 'hourglass_sync_merger.dart';
import 'sync_conflict_resolver.dart';
import 'synced_kv_bridge.dart';

enum SyncStatus {
  savedLocally,
  syncing,
  synced,
  waitingConnection,
  conflict,
  error,
}

class ConflictItem {
  final String entityType;
  final String entityId;
  final String fieldName;
  final dynamic localValue;
  final dynamic remoteValue;

  ConflictItem({
    required this.entityType,
    required this.entityId,
    required this.fieldName,
    required this.localValue,
    required this.remoteValue,
  });
}

class MergeResult {
  final bool hasConflict;
  final Map<String, dynamic> mergedData;
  final List<ConflictItem> conflicts;

  MergeResult({
    required this.hasConflict,
    required this.mergedData,
    this.conflicts = const [],
  });
}

class SyncEngine {
  /// Algoritmo de mesclagem em nível de campos (Field-Level Merge) com detecção explícita de conflitos.
  ///
  /// Regras:
  /// - Campos alterados em apenas um dos nós são integrados sem perda.
  /// - Campos idênticos não geram conflito.
  /// - Campos conflitantes retêm ambas as opções e sinalizam conflito explícito.
  static MergeResult mergeEntities({
    required String entityType,
    required String entityId,
    required Map<String, dynamic> localData,
    required Map<String, dynamic> remoteData,
    required Map<String, dynamic> baseData, // Estado comum antes da divergência
  }) {
    final merged = Map<String, dynamic>.from(localData);
    final conflicts = <ConflictItem>[];

    final allKeys = {...localData.keys, ...remoteData.keys};

    for (final key in allKeys) {
      if (SyncConflictResolver.ignoredAuditKeys.contains(key)) {
        continue;
      }

      final localVal = localData[key];
      final remoteVal = remoteData[key];
      final baseVal = baseData[key];

      final localChanged = !SyncConflictResolver.valuesEqualNormalized(
        localVal,
        baseVal,
        fieldKey: key,
      );
      final remoteChanged = !SyncConflictResolver.valuesEqualNormalized(
        remoteVal,
        baseVal,
        fieldKey: key,
      );

      if (!localChanged && remoteChanged) {
        // Remoto alterou, local não: aceita remoto com segurança
        merged[key] = remoteVal;
      } else if (localChanged && !remoteChanged) {
        // Local alterou, remoto não: mantém local
        merged[key] = localVal;
      } else if (localChanged && remoteChanged) {
        // Ambos alteraram
        if (SyncConflictResolver.valuesEqualNormalized(
          localVal,
          remoteVal,
          fieldKey: key,
        )) {
          // Alterações semanticamente idênticas (ex: JSON equivalente ou data UTC): sem conflito
          merged[key] = localVal;
        } else {
          // Conflito em mesmo campo: NÃO sobrescreve cegamente!
          conflicts.add(
            ConflictItem(
              entityType: entityType,
              entityId: entityId,
              fieldName: key,
              localValue: localVal,
              remoteValue: remoteVal,
            ),
          );
        }
      }
    }

    return MergeResult(
      hasConflict: conflicts.isNotEmpty,
      mergedData: merged,
      conflicts: conflicts,
    );
  }

  /// Tenta resolver automaticamente colisões seguras (sem perda de dados):
  /// 1. Equivalência semântica canônica (ignora carimbos voláteis e ordem JSON).
  /// 2. Mesclagem determinística de domínio para `inbox_entries` de e-mail.
  /// 3. Mesclagem 3-vias em nível de campo quando `_base` está disponível.
  /// 4. Mesclagem aditiva sem conflito para inserções concorrentes disjuntas.
  static ({
    bool hasConflict,
    Map<String, dynamic> mergedData,
    bool mergedMatchesRemote,
    List<ConflictItem> conflicts,
  })
  tryAutoMergeCollision({
    required String table,
    required String entityId,
    required Map<String, dynamic> localData,
    required Map<String, dynamic> remoteData,
    Map<String, dynamic>? baseData,
  }) {
    if (!SyncConflictResolver.recordsDifferNonAudit(localData, remoteData)) {
      return (
        hasConflict: false,
        mergedData: Map<String, dynamic>.from(remoteData),
        mergedMatchesRemote: true,
        conflicts: const <ConflictItem>[],
      );
    }

    if (baseData != null && baseData.isNotEmpty) {
      final threeWay = mergeEntities(
        entityType: table,
        entityId: entityId,
        localData: localData,
        remoteData: remoteData,
        baseData: baseData,
      );
      if (!threeWay.hasConflict) {
        return (
          hasConflict: false,
          mergedData: threeWay.mergedData,
          mergedMatchesRemote: !SyncConflictResolver.recordsDifferNonAudit(
            threeWay.mergedData,
            remoteData,
          ),
          conflicts: const <ConflictItem>[],
        );
      }
      if (table == 'inbox_entries' &&
          SyncConflictResolver.isEmailInboxRecord(
            entityId,
            localData,
            remoteData,
          )) {
        final merged = SyncConflictResolver.mergeInboxEntryRecords(
          localData: localData,
          remoteData: remoteData,
        );
        return (
          hasConflict: false,
          mergedData: merged,
          mergedMatchesRemote: !SyncConflictResolver.recordsDifferNonAudit(
            merged,
            remoteData,
          ),
          conflicts: const <ConflictItem>[],
        );
      }
      if (table == 'synced_kv_entries') {
        final merged = SyncedKvBridge.mergeSyncedKvPayloads(
          key: entityId,
          localData: localData,
          remoteData: remoteData,
        );
        return (
          hasConflict: false,
          mergedData: merged,
          mergedMatchesRemote: !SyncConflictResolver.recordsDifferNonAudit(
            merged,
            remoteData,
          ),
          conflicts: const <ConflictItem>[],
        );
      }
      if (HourglassSyncMerger.isHourglassKnowledgeSlice(table, entityId)) {
        final merged = HourglassSyncMerger.mergeRecords(
          entityId: entityId,
          localData: localData,
          remoteData: remoteData,
          baseData: baseData,
        );
        return (
          hasConflict: false,
          mergedData: merged,
          mergedMatchesRemote: !SyncConflictResolver.recordsDifferNonAudit(
            merged,
            remoteData,
          ),
          conflicts: const <ConflictItem>[],
        );
      }
      return (
        hasConflict: true,
        mergedData: threeWay.mergedData,
        mergedMatchesRemote: false,
        conflicts: threeWay.conflicts,
      );
    }

    if (HourglassSyncMerger.isHourglassKnowledgeSlice(table, entityId)) {
      final merged = HourglassSyncMerger.mergeRecords(
        entityId: entityId,
        localData: localData,
        remoteData: remoteData,
      );
      return (
        hasConflict: false,
        mergedData: merged,
        mergedMatchesRemote: !SyncConflictResolver.recordsDifferNonAudit(
          merged,
          remoteData,
        ),
        conflicts: const <ConflictItem>[],
      );
    }

    if (table == 'inbox_entries' &&
        SyncConflictResolver.isEmailInboxRecord(
          entityId,
          localData,
          remoteData,
        )) {
      final merged = SyncConflictResolver.mergeInboxEntryRecords(
        localData: localData,
        remoteData: remoteData,
      );
      return (
        hasConflict: false,
        mergedData: merged,
        mergedMatchesRemote: !SyncConflictResolver.recordsDifferNonAudit(
          merged,
          remoteData,
        ),
        conflicts: const <ConflictItem>[],
      );
    }

    if (table == 'synced_kv_entries') {
      final merged = SyncedKvBridge.mergeSyncedKvPayloads(
        key: entityId,
        localData: localData,
        remoteData: remoteData,
      );
      return (
        hasConflict: false,
        mergedData: merged,
        mergedMatchesRemote: !SyncConflictResolver.recordsDifferNonAudit(
          merged,
          remoteData,
        ),
        conflicts: const <ConflictItem>[],
      );
    }

    final additive = SyncConflictResolver.tryAdditiveInsertMerge(
      localData: localData,
      remoteData: remoteData,
    );
    if (additive != null) {
      return (
        hasConflict: false,
        mergedData: additive,
        mergedMatchesRemote: !SyncConflictResolver.recordsDifferNonAudit(
          additive,
          remoteData,
        ),
        conflicts: const <ConflictItem>[],
      );
    }

    final conflicts = <ConflictItem>[];
    final keys = {...localData.keys, ...remoteData.keys};
    for (final k in keys) {
      if (SyncConflictResolver.ignoredAuditKeys.contains(k)) continue;
      if (!SyncConflictResolver.valuesEqualNormalized(
        localData[k],
        remoteData[k],
        fieldKey: k,
      )) {
        conflicts.add(
          ConflictItem(
            entityType: table,
            entityId: entityId,
            fieldName: k,
            localValue: localData[k],
            remoteValue: remoteData[k],
          ),
        );
      }
    }
    return (
      hasConflict: conflicts.isNotEmpty,
      mergedData: Map<String, dynamic>.from(localData),
      mergedMatchesRemote: false,
      conflicts: conflicts,
    );
  }
}
