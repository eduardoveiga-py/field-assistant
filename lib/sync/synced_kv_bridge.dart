import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../core/feature_registry.dart';
import '../core/sync_timestamp.dart';
import '../core/tag_normalizer.dart';
import '../database/app_database.dart';
import '../finance/finance_models.dart';
import '../settings/backup_service.dart';

/// Ponte E2EE para chaves de estado de UI/janelas em `AppKvStore`, sincronizando-as
/// via tabela `synced_kv_entries` (com merge semântico por domínio) e isolando
/// estritamente segredos/credenciais locais do aparelho.
class SyncedKvBridge {
  SyncedKvBridge._();

  static const int maxEnvelopeSafeChars = 900000;

  static final StreamController<String> _remoteAppliedController =
      StreamController<String>.broadcast();

  /// Stream emitida quando uma chave KV foi atualizada por pull remoto E2EE.
  static Stream<String> get onRemoteKeyApplied =>
      _remoteAppliedController.stream;

  static const Set<String> _exactSyncableKeys = {
    'picture_bank_entries_v1',
    'picture_bank_skip_seed',
    'picture_bank_deleted_ids_v1',
    'ticuna_skip_initial_seed',
    'ticuna_deleted_seed_keys_v1',
    'email_contacts_registry',
    'spellcheck_custom_dict_v1',
    'reading_bookmarks_v1',
    'bible_nwt_highlights_v1',
    'bible_nwt_manual_v1',
    'bible_compare_selected_ids_v1',
    'bible_nwt_catalog_v1',
    'bible_translations_catalog_v1',
    'pub_library_catalog_v1',
    'app_user_locale',
    'active_language_code',
    'pioneer_goal_hours',
    'pioneer_monthly_goal_hours',
    'pioneer_weekdays',
    'pioneer_designated_weekdays',
    'saved_calendar_url',
    'primary_google_account_id',
    'primary_google_account_email',
    'ui_desktop_sidebar_collapsed',
    'default_study_pub',
    'research_categories',
    'user_profile_name',
    'dashboard_goal',
    'hidden_external_calendar_events_v1',
    'translation_docs_index_v1',
    'translation_tm_v1',
    'finance_ledger_v1',
    'user_saved_signatures_v1',
  };

  static const List<String> _syncablePrefixes = [
    FeatureRegistry.prefix,
    'bible_tr_highlights_',
    'bible_nwt_book_',
    'bible_tr_',
    'pub_item_',
    'translation_doc_',
    'finance_',
  ];

  /// Retorna true somente para preferências e dados de usuário seguros para E2EE.
  /// Nunca permite sincronizar chaves de cofre E2EE, senhas, tokens OAuth, cursors ou GPS.
  static bool isSyncableKey(String key) {
    final clean = key.trim();
    if (clean.isEmpty) return false;
    if (BackupService.isProtectedKvKey(clean)) return false;
    final lower = clean.toLowerCase();
    if (lower.contains('password') ||
        lower.contains('token') ||
        lower.contains('secret') ||
        lower.startsWith('eas_sync_') ||
        lower.startsWith('eas_attachment_') ||
        lower.startsWith('doc_bytes_') ||
        lower.startsWith('last_known_gps') ||
        lower.startsWith('email_pending_remote_actions')) {
      return false;
    }
    if (_exactSyncableKeys.contains(clean)) return true;
    for (final p in _syncablePrefixes) {
      if (clean.startsWith(p)) return true;
    }
    return false;
  }

  /// Publica uma alteração de chave sincronizável em `synced_kv_entries` + `sync_queue`.
  /// Retorna `true` se enfileirada para sincronização E2EE, ou `false` se bloqueada
  /// (chave não elegível ou tamanho acima de [maxEnvelopeSafeChars]).
  static Future<bool> publishKvChange(
    AppDatabase db, {
    required String key,
    required String value,
  }) async {
    if (!isSyncableKey(key)) return false;
    if (value.length > maxEnvelopeSafeChars) {
      AppLogger.warning(
        'Chave KV "$key" excedeu o limite seguro de envelope E2EE (${value.length} chars); mantida localmente.',
      );
      return false;
    }
    final now = DateTime.now().toUtc();
    await db.transaction(() async {
      final existing = await (db.select(
        db.syncedKvEntries,
      )..where((t) => t.id.equals(key))).getSingleOrNull();
      final nextRev = (existing?.revision ?? 0) + 1;
      final op = existing == null ? 'INSERT' : 'UPDATE';

      await db
          .into(db.syncedKvEntries)
          .insertOnConflictUpdate(
            SyncedKvEntriesCompanion.insert(
              id: key,
              valueJson: value,
              updatedAt: now,
              deletedAt: const drift.Value(null),
              revision: drift.Value(nextRev),
            ),
          );

      final rowMap = <String, dynamic>{
        'id': key,
        'value_json': value,
        'updated_at': now.toIso8601String(),
        'deleted_at': null,
        'revision': nextRev,
      };
      if (existing != null) {
        rowMap['_base'] = SyncTimestamp.normalizeMapDates(existing.toJson());
      }

      final existingPending =
          await (db.select(db.syncQueue)
                ..where(
                  (t) =>
                      t.entityType.equals('synced_kv_entries') &
                      t.entityId.equals(key) &
                      t.status.equals('pending') &
                      t.attempts.equals(0),
                )
                ..orderBy([(t) => drift.OrderingTerm.desc(t.createdAt)])
                ..limit(1))
              .getSingleOrNull();

      if (existingPending != null) {
        // Preserva o _base da primeira alteração pendente não enviada, evitando
        // empilhar dezenas de linhas redundantes para chaves singleton (ex.: finance_ledger_v1).
        final mergedMap = Map<String, dynamic>.from(rowMap);
        try {
          final prevPayload = jsonDecode(existingPending.payload);
          if (prevPayload is Map && prevPayload['_base'] != null) {
            mergedMap['_base'] = prevPayload['_base'];
          }
        } catch (e, st) {
          AppLogger.warning(
            'Falha ao preservar _base pendente de $key; seguindo com snapshot atual.',
            e,
            st,
          );
        }
        await (db.update(
          db.syncQueue,
        )..where((t) => t.id.equals(existingPending.id))).write(
          SyncQueueCompanion(
            operation: drift.Value(
              existingPending.operation.toUpperCase() == 'INSERT'
                  ? 'INSERT'
                  : op,
            ),
            payload: drift.Value(
              jsonEncode(SyncTimestamp.normalizeMapDates(mergedMap)),
            ),
            createdAt: drift.Value(now),
          ),
        );
      } else {
        await db
            .into(db.syncQueue)
            .insert(
              SyncQueueCompanion.insert(
                id: const Uuid().v4(),
                entityType: 'synced_kv_entries',
                entityId: key,
                operation: op,
                payload: jsonEncode(SyncTimestamp.normalizeMapDates(rowMap)),
                createdAt: now,
                status: const drift.Value('pending'),
              ),
            );
      }
    });
    return true;
  }

  /// Marca uma chave KV sincronizável como removida remotamente via E2EE.
  static Future<void> publishKvDelete(
    AppDatabase db, {
    required String key,
  }) async {
    if (!isSyncableKey(key)) return;
    final now = DateTime.now().toUtc();
    final existing = await (db.select(
      db.syncedKvEntries,
    )..where((t) => t.id.equals(key))).getSingleOrNull();
    if (existing == null) return;
    final nextRev = existing.revision + 1;
    final updated = existing.copyWith(
      updatedAt: now,
      deletedAt: drift.Value(now),
      revision: nextRev,
    );
    await db.update(db.syncedKvEntries).replace(updated);
    final payloadMap = SyncTimestamp.normalizeMapDates(updated.toJson());
    payloadMap['_base'] = SyncTimestamp.normalizeMapDates(existing.toJson());
    await db
        .into(db.syncQueue)
        .insert(
          SyncQueueCompanion.insert(
            id: const Uuid().v4(),
            entityType: 'synced_kv_entries',
            entityId: key,
            operation: 'DELETE',
            payload: jsonEncode(payloadMap),
            createdAt: now,
            status: const drift.Value('pending'),
          ),
        );
  }

  /// Varre `app_kv_store` e garante que todas as chaves de janela elegíveis
  /// possuam espelho em `synced_kv_entries` antes de um ciclo `enqueueMissingLocalRecordsForSync`.
  static Future<int> snapshotSyncableKvToSyncedTable(AppDatabase db) async {
    final allKv = await db.select(db.appKvStore).get();
    final existingSynced = {
      for (final s in await db.select(db.syncedKvEntries).get()) s.id: s,
    };
    var queued = 0;
    for (final kv in allKv) {
      if (!isSyncableKey(kv.key)) continue;
      if (kv.value.length > maxEnvelopeSafeChars) continue;
      final existing = existingSynced[kv.key];
      final kvNewer =
          kv.updatedAt != null &&
          existing != null &&
          kv.updatedAt!.toUtc().isAfter(existing.updatedAt.toUtc());
      final contentDiffers = existing == null || existing.valueJson != kv.value;
      if (existing == null ||
          (contentDiffers && (kvNewer || kv.key.startsWith('finance_')))) {
        final published = await publishKvChange(
          db,
          key: kv.key,
          value: kv.value,
        );
        if (published) queued++;
      }
    }
    return queued;
  }

  /// Aplica uma entrada remota de `synced_kv_entries` fazendo merge semântico no `AppKvStore`.
  static Future<void> applyRemoteEntry(
    AppDatabase db, {
    required String key,
    required String remoteValueJson,
    required DateTime remoteUpdatedAt,
    DateTime? remoteDeletedAt,
    required int remoteRevision,
  }) async {
    if (!isSyncableKey(key)) return;
    final now = DateTime.now().toUtc();
    if (remoteDeletedAt != null) {
      await db
          .into(db.syncedKvEntries)
          .insertOnConflictUpdate(
            SyncedKvEntriesCompanion.insert(
              id: key,
              valueJson: remoteValueJson,
              updatedAt: remoteUpdatedAt.toUtc(),
              deletedAt: drift.Value(remoteDeletedAt.toUtc()),
              revision: drift.Value(remoteRevision),
            ),
          );
      await (db.delete(db.appKvStore)..where((t) => t.key.equals(key))).go();
      _notifyKeyApplied(key);
      return;
    }

    final localKv = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    final localSynced = await (db.select(
      db.syncedKvEntries,
    )..where((t) => t.id.equals(key))).getSingleOrNull();

    final localValue = localKv?.value;
    final localUpdated =
        localKv?.updatedAt?.toUtc() ?? localSynced?.updatedAt.toUtc();
    final remoteIsNewer =
        localUpdated == null || !remoteUpdatedAt.toUtc().isBefore(localUpdated);

    final deletedPictureIds = await _readDeletedSet(
      db,
      'picture_bank_deleted_ids_v1',
    );
    if (key == 'picture_bank_entries_v1') {
      final filteredRemote = _filterPictureBankList(
        remoteValueJson,
        deletedPictureIds,
      );
      final filteredLocal = localValue == null
          ? null
          : _filterPictureBankList(localValue, deletedPictureIds);
      final mergedRaw = _mergeDomainValue(
        key: key,
        localValue: filteredLocal,
        remoteValue: filteredRemote,
        preferRemote: remoteIsNewer,
      );
      final cleanedMerged = _filterPictureBankList(
        mergedRaw,
        deletedPictureIds,
      );
      await _persistMergedKv(
        db,
        key: key,
        mergedValue: cleanedMerged,
        remoteValueJson: remoteValueJson,
        remoteUpdatedAt: remoteUpdatedAt,
        localUpdated: localUpdated,
        remoteRevision: remoteRevision,
        localSynced: localSynced,
        now: now,
      );
      return;
    }

    final mergedValue = _mergeDomainValue(
      key: key,
      localValue: localValue,
      remoteValue: remoteValueJson,
      preferRemote: remoteIsNewer,
    );

    await _persistMergedKv(
      db,
      key: key,
      mergedValue: mergedValue,
      remoteValueJson: remoteValueJson,
      remoteUpdatedAt: remoteUpdatedAt,
      localUpdated: localUpdated,
      remoteRevision: remoteRevision,
      localSynced: localSynced,
      now: now,
    );

    if (key == 'picture_bank_deleted_ids_v1') {
      await _pruneLocalPictureBankWithTombstones(db, mergedValue);
    }
  }

  static Future<void> _persistMergedKv(
    AppDatabase db, {
    required String key,
    required String mergedValue,
    required String remoteValueJson,
    required DateTime remoteUpdatedAt,
    required DateTime? localUpdated,
    required int remoteRevision,
    required SyncedKvEntry? localSynced,
    required DateTime now,
  }) async {
    final effectiveUpdatedAt =
        localUpdated != null && localUpdated.isAfter(remoteUpdatedAt.toUtc())
        ? localUpdated
        : remoteUpdatedAt.toUtc();
    final mergedDiffersFromRemote =
        mergedValue != remoteValueJson &&
        mergedValue.length <= maxEnvelopeSafeChars;
    var effectiveRevision = remoteRevision > (localSynced?.revision ?? 0)
        ? remoteRevision
        : (localSynced?.revision ?? 0);

    // Se a mesclagem preservou itens locais que ainda não estavam no servidor,
    // publica um UPDATE na fila para que o outro aparelho também receba a união.
    if (mergedDiffersFromRemote) {
      final existingPending =
          await (db.select(db.syncQueue)..where(
                (t) =>
                    t.entityType.equals('synced_kv_entries') &
                    t.entityId.equals(key) &
                    (t.status.equals('pending') |
                        t.status.equals('in_progress')),
              ))
              .get();
      if (existingPending.isEmpty) {
        effectiveRevision += 1;
        final baseMap = <String, dynamic>{
          'id': key,
          'value_json': remoteValueJson,
          'updated_at': remoteUpdatedAt.toUtc().toIso8601String(),
          'deleted_at': null,
          'revision': remoteRevision,
        };
        final rowMap = <String, dynamic>{
          'id': key,
          'value_json': mergedValue,
          'updated_at': effectiveUpdatedAt.toIso8601String(),
          'deleted_at': null,
          'revision': effectiveRevision,
          '_base': baseMap,
        };
        await db
            .into(db.syncQueue)
            .insert(
              SyncQueueCompanion.insert(
                id: const Uuid().v4(),
                entityType: 'synced_kv_entries',
                entityId: key,
                operation: 'UPDATE',
                payload: jsonEncode(SyncTimestamp.normalizeMapDates(rowMap)),
                createdAt: now,
                status: const drift.Value('pending'),
              ),
            );
      }
    }

    await db
        .into(db.syncedKvEntries)
        .insertOnConflictUpdate(
          SyncedKvEntriesCompanion.insert(
            id: key,
            valueJson: mergedValue,
            updatedAt: effectiveUpdatedAt,
            deletedAt: const drift.Value(null),
            revision: drift.Value(effectiveRevision),
          ),
        );

    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: key,
            value: mergedValue,
            updatedAt: drift.Value(effectiveUpdatedAt),
          ),
        );
    _notifyKeyApplied(key);
  }

  static Future<Set<String>> _readDeletedSet(AppDatabase db, String key) async {
    try {
      final row = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals(key))).getSingleOrNull();
      if (row == null || row.value.trim().isEmpty) return <String>{};
      return _decodeStringList(row.value).map((e) => e.trim()).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  static bool _isPlaceholderSeedPicture(Map<String, dynamic> item) {
    final id = item['id']?.toString() ?? '';
    final imageData = item['imageData']?.toString().trim() ?? '';
    return id.startsWith('seed_pic_') &&
        imageData.startsWith('assets/images/placeholder_');
  }

  static String _filterPictureBankList(String rawJson, Set<String> deletedIds) {
    try {
      final list = _decodeMapList(rawJson);
      final filtered = list.where((item) {
        final id = item['id']?.toString() ?? '';
        if (id.isEmpty) return true;
        if (deletedIds.contains(id)) return false;
        if (_isPlaceholderSeedPicture(item)) return false;
        return true;
      }).toList();
      return jsonEncode(filtered);
    } catch (_) {
      return rawJson;
    }
  }

  static Future<void> _pruneLocalPictureBankWithTombstones(
    AppDatabase db,
    String deletedIdsJson,
  ) async {
    final deletedIds = _decodeStringList(deletedIdsJson)
        .map((e) => e.trim())
        .toSet();
    if (deletedIds.isEmpty) return;
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals('picture_bank_entries_v1'))).getSingleOrNull();
    if (row == null || row.value.trim().isEmpty) return;
    final pruned = _filterPictureBankList(row.value, deletedIds);
    if (pruned == row.value) return;
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'picture_bank_entries_v1',
            value: pruned,
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
    _notifyKeyApplied('picture_bank_entries_v1');
  }

  static void _notifyKeyApplied(String key) {
    if (!_remoteAppliedController.isClosed) {
      _remoteAppliedController.add(key);
    }
  }

  static String _mergeDomainValue({
    required String key,
    required String? localValue,
    required String remoteValue,
    required bool preferRemote,
  }) {
    if (localValue == null || localValue.trim().isEmpty) {
      return remoteValue;
    }
    if (localValue == remoteValue) return remoteValue;

    try {
      if (key == 'ticuna_skip_initial_seed' ||
          key == 'picture_bank_skip_seed') {
        if (localValue.trim() == 'true' || remoteValue.trim() == 'true') {
          return 'true';
        }
        return 'false';
      }

      if (key == 'ticuna_deleted_seed_keys_v1' ||
          key == 'picture_bank_deleted_ids_v1') {
        final localList = _decodeStringList(localValue);
        final remoteList = _decodeStringList(remoteValue);
        final merged = <String>{...localList, ...remoteList}
          ..removeWhere((s) => s.trim().isEmpty);
        final sorted = merged.map((s) => s.trim()).toList()..sort();
        return jsonEncode(sorted);
      }

      if (key == 'spellcheck_custom_dict_v1') {
        final localList = _decodeStringList(localValue);
        final remoteList = _decodeStringList(remoteValue);
        final merged = <String>{...localList, ...remoteList}
          ..removeWhere((s) => s.trim().isEmpty);
        final sorted = merged.map((s) => s.trim().toLowerCase()).toList()
          ..sort();
        return jsonEncode(sorted);
      }

      if (key == 'translation_docs_index_v1') {
        final lList = _decodeMapList(localValue);
        final rList = _decodeMapList(remoteValue);
        final byId = <String, Map<String, dynamic>>{};
        for (final item in lList) {
          final id = item['id']?.toString() ?? '';
          if (id.isNotEmpty) byId[id] = item;
        }
        for (final item in rList) {
          final id = item['id']?.toString() ?? '';
          if (id.isEmpty) continue;
          final existing = byId[id];
          if (existing == null) {
            byId[id] = item;
          } else {
            final lt = DateTime.tryParse(
              existing['updatedAt']?.toString() ?? '',
            );
            final rt = DateTime.tryParse(item['updatedAt']?.toString() ?? '');
            if (lt == null || (rt != null && !rt.isBefore(lt))) {
              byId[id] = item;
            }
          }
        }
        final list = byId.values.toList();
        list.sort((a, b) {
          final da = DateTime.tryParse(a['updatedAt']?.toString() ?? '');
          final dbDt = DateTime.tryParse(b['updatedAt']?.toString() ?? '');
          if (da == null || dbDt == null) return 0;
          return dbDt.compareTo(da);
        });
        return jsonEncode(list);
      }

      if (key == 'translation_tm_v1') {
        final lList = _decodeMapList(localValue);
        final rList = _decodeMapList(remoteValue);
        final byKey = <String, Map<String, dynamic>>{};
        String keyOf(Map<String, dynamic> m) =>
            '${m['targetLanguageId'] ?? 'tca'}|${(m['sourceText']?.toString() ?? '').trim().toLowerCase()}';
        for (final item in lList) {
          final k = keyOf(item);
          if (k.isNotEmpty) byKey[k] = item;
        }
        for (final item in rList) {
          final k = keyOf(item);
          if (k.isEmpty) continue;
          final existing = byKey[k];
          if (existing == null) {
            byKey[k] = item;
          } else {
            final lt = DateTime.tryParse(
              existing['updatedAt']?.toString() ?? '',
            );
            final rt = DateTime.tryParse(item['updatedAt']?.toString() ?? '');
            if (lt == null || (rt != null && !rt.isBefore(lt))) {
              byKey[k] = item;
            }
          }
        }
        final list = byKey.values.toList();
        list.sort((a, b) {
          final da = DateTime.tryParse(a['updatedAt']?.toString() ?? '');
          final dbDt = DateTime.tryParse(b['updatedAt']?.toString() ?? '');
          if (da == null || dbDt == null) return 0;
          return dbDt.compareTo(da);
        });
        return jsonEncode(list);
      }

      if (key == 'reading_bookmarks_v1') {
        final lMap = _decodeMap(localValue);
        final rMap = _decodeMap(remoteValue);
        final out = Map<String, dynamic>.from(lMap);
        rMap.forEach((k, rv) {
          final lv = out[k];
          if (lv is Map && rv is Map) {
            final lt = DateTime.tryParse(lv['updatedAt']?.toString() ?? '');
            final rt = DateTime.tryParse(rv['updatedAt']?.toString() ?? '');
            if (lt == null || (rt != null && !rt.isBefore(lt))) {
              out[k] = rv;
            }
          } else {
            out[k] = rv;
          }
        });
        return jsonEncode(out);
      }

      if (key == 'picture_bank_entries_v1') {
        final lList = _decodeMapList(localValue);
        final rList = _decodeMapList(remoteValue);
        final byId = <String, Map<String, dynamic>>{};
        for (final item in lList) {
          final id = item['id']?.toString() ?? '';
          if (id.isNotEmpty) byId[id] = item;
        }
        for (final item in rList) {
          final id = item['id']?.toString() ?? '';
          if (id.isEmpty) continue;
          final existing = byId[id];
          if (existing == null) {
            byId[id] = item;
          } else {
            final lt = DateTime.tryParse(
              existing['updatedAt']?.toString() ?? '',
            );
            final rt = DateTime.tryParse(item['updatedAt']?.toString() ?? '');
            if (lt == null || (rt != null && !rt.isBefore(lt))) {
              byId[id] = item;
            }
          }
        }
        final list = byId.values.toList();
        list.sort((a, b) {
          final da = DateTime.tryParse(a['createdAt']?.toString() ?? '');
          final dbDt = DateTime.tryParse(b['createdAt']?.toString() ?? '');
          if (da == null || dbDt == null) return 0;
          return dbDt.compareTo(da);
        });
        return jsonEncode(list);
      }

      if (key == 'email_contacts_registry') {
        final lList = _decodeMapList(localValue);
        final rList = _decodeMapList(remoteValue);
        final byEmail = <String, Map<String, dynamic>>{};
        for (final item in lList) {
          final email = (item['email']?.toString() ?? '').trim().toLowerCase();
          if (email.isNotEmpty) byEmail[email] = item;
        }
        for (final item in rList) {
          final email = (item['email']?.toString() ?? '').trim().toLowerCase();
          if (email.isEmpty) continue;
          final existing = byEmail[email];
          if (existing == null) {
            byEmail[email] = item;
          } else {
            final tags = TagNormalizer.normalizeList([
              ...((existing['tags'] as List?)?.map((e) => e.toString()) ??
                  const []),
              ...((item['tags'] as List?)?.map((e) => e.toString()) ??
                  const []),
            ]);
            final merged = Map<String, dynamic>.from(
              preferRemote ? item : existing,
            );
            merged['tags'] = tags;
            byEmail[email] = merged;
          }
        }
        return jsonEncode(byEmail.values.toList());
      }

      if (key == 'bible_nwt_highlights_v1' ||
          key.startsWith('bible_tr_highlights_')) {
        final lMap = _decodeMap(localValue);
        final rMap = _decodeMap(remoteValue);
        final out = Map<String, dynamic>.from(lMap);
        rMap.forEach((k, v) {
          if (!out.containsKey(k) || preferRemote) {
            out[k] = v;
          }
        });
        return jsonEncode(out);
      }

      if (key == 'finance_ledger_v1') {
        final lLedger = FinanceLedger.fromJson(_decodeMap(localValue));
        final rLedger = FinanceLedger.fromJson(_decodeMap(remoteValue));
        final merged = FinanceLedger.merge(
          lLedger,
          rLedger,
          preferRemoteOnTie: preferRemote,
        );
        return jsonEncode(merged.toJson());
      }

      if (key.startsWith('finance_ledger_tx_')) {
        final lList = _decodeMapList(localValue);
        final rList = _decodeMapList(remoteValue);
        final byId = <String, Map<String, dynamic>>{};
        for (final item in lList) {
          final id = item['id']?.toString() ?? '';
          if (id.isNotEmpty) byId[id] = item;
        }
        for (final item in rList) {
          final id = item['id']?.toString() ?? '';
          if (id.isEmpty) continue;
          final existing = byId[id];
          if (existing == null) {
            byId[id] = item;
          } else {
            final lt = DateTime.tryParse(
              existing['updatedAtIso']?.toString() ?? '',
            )?.toUtc();
            final rt = DateTime.tryParse(item['updatedAtIso']?.toString() ?? '')
                ?.toUtc();
            if (lt == null && rt == null) {
              if (preferRemote) byId[id] = item;
            } else if (lt == null && rt != null) {
              byId[id] = item;
            } else if (lt != null && rt != null) {
              if (rt.isAfter(lt) || (rt.isAtSameMomentAs(lt) && preferRemote)) {
                byId[id] = item;
              }
            }
          }
        }
        final list = byId.values.toList()
          ..sort(
            (a, b) => (b['dateIso']?.toString() ?? '').compareTo(
              a['dateIso']?.toString() ?? '',
            ),
          );
        return jsonEncode(list);
      }

      if (key == 'bible_nwt_manual_v1') {
        final lMap = _decodeMap(localValue);
        final rMap = _decodeMap(remoteValue);
        final out = Map<String, dynamic>.from(lMap);
        rMap.forEach((bookKey, rChapRaw) {
          if (rChapRaw is! Map) {
            if (!out.containsKey(bookKey) || preferRemote) {
              out[bookKey] = rChapRaw;
            }
            return;
          }
          final mergedBook = Map<String, dynamic>.from(
            (out[bookKey] as Map?) ?? const {},
          );
          rChapRaw.forEach((chapKey, rVerseRaw) {
            if (rVerseRaw is! Map) {
              if (!mergedBook.containsKey(chapKey) || preferRemote) {
                mergedBook[chapKey.toString()] = rVerseRaw;
              }
              return;
            }
            final mergedChap = Map<String, dynamic>.from(
              (mergedBook[chapKey.toString()] as Map?) ?? const {},
            );
            rVerseRaw.forEach((vKey, vVal) {
              if (!mergedChap.containsKey(vKey.toString()) || preferRemote) {
                mergedChap[vKey.toString()] = vVal;
              }
            });
            mergedBook[chapKey.toString()] = mergedChap;
          });
          out[bookKey] = mergedBook;
        });
        return jsonEncode(out);
      }
    } catch (e, st) {
      AppLogger.debug('Fallback LWW ao mesclar KV remoto ($key): $e', st);
    }

    return preferRemote ? remoteValue : localValue;
  }

  /// Mescla dois payloads de `synced_kv_entries` (`localData` vs `remoteData`) durante
  /// colisão CAS E2EE sem gerar falso conflito manual ao usuário.
  static Map<String, dynamic> mergeSyncedKvPayloads({
    required String key,
    required Map<String, dynamic> localData,
    required Map<String, dynamic> remoteData,
  }) {
    final localVal =
        (localData['valueJson'] ?? localData['value_json'])?.toString() ?? '';
    final remoteVal =
        (remoteData['valueJson'] ?? remoteData['value_json'])?.toString() ?? '';
    final localUpdated = _parsePayloadDate(
      localData['updatedAt'] ?? localData['updated_at'],
    );
    final remoteUpdated = _parsePayloadDate(
      remoteData['updatedAt'] ?? remoteData['updated_at'],
    );
    final preferRemote =
        localUpdated == null ||
        (remoteUpdated != null && !remoteUpdated.isBefore(localUpdated));

    final mergedValue = _mergeDomainValue(
      key: key,
      localValue: localVal,
      remoteValue: remoteVal,
      preferRemote: preferRemote,
    );

    final out = Map<String, dynamic>.from(remoteData);
    out['id'] = key;
    out['valueJson'] = mergedValue;
    out.remove('value_json');
    final latestUpdated =
        (localUpdated != null &&
            (remoteUpdated == null || localUpdated.isAfter(remoteUpdated)))
        ? localUpdated
        : (remoteUpdated ?? DateTime.now().toUtc());
    out['updatedAt'] = latestUpdated.toUtc().toIso8601String();
    out.remove('updated_at');
    out['deletedAt'] = null;
    out.remove('deleted_at');
    return out;
  }

  static DateTime? _parsePayloadDate(Object? raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toUtc();
    if (raw is int) {
      return raw > 100000000000
          ? DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true)
          : DateTime.fromMillisecondsSinceEpoch(raw * 1000, isUtc: true);
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim())?.toUtc();
    }
    return null;
  }

  static List<String> _decodeStringList(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is List) return decoded.map((e) => e.toString()).toList();
    return const [];
  }

  static Map<String, dynamic> _decodeMap(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    return {};
  }

  static List<Map<String, dynamic>> _decodeMapList(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return decoded
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return const [];
  }
}
