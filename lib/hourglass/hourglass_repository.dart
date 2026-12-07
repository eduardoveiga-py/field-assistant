import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../core/sync_timestamp.dart';
import '../database/app_database.dart';
import 'hourglass_models.dart';
import 'hourglass_port_service.dart';

/// Repositório Offline-First + E2EE de dados importados/gerenciados no Hub Hourglass.
/// Particiona em 5 notas internas reservadas (`hourglass_*` em `knowledge_notes`) para manter
/// cada envelope AES-256-GCM bem abaixo do limite de 1 MB e sincronizado entre dispositivos.
class HourglassRepository {
  static const String sliceMetaId = 'hourglass-meta-v1';
  static const String slicePeopleId = 'hourglass-people-v1';
  static const String sliceStatsId = 'hourglass-stats-v1';
  static const String sliceTerritoriesId = 'hourglass-territories-v1';
  static const String sliceAddressesId = 'hourglass-addresses-v1';

  static const String categoryMeta = 'hourglass_meta';
  static const String categoryPeople = 'hourglass_people';
  static const String categoryStats = 'hourglass_stats';
  static const String categoryTerritories = 'hourglass_territories';
  static const String categoryAddresses = 'hourglass_addresses';

  static const List<String> _allSliceIds = [
    sliceMetaId,
    slicePeopleId,
    sliceStatsId,
    sliceTerritoriesId,
    sliceAddressesId,
  ];

  final AppDatabase db;
  final Uuid _uuid = const Uuid();

  HourglassRepository({required this.db});

  Stream<HourglassWorkspace> watchWorkspace() {
    return (db.select(db.knowledgeNotes)
          ..where((t) => t.id.isIn(_allSliceIds) & t.deletedAt.isNull()))
        .watch()
        .map(_assembleFromRows);
  }

  Future<HourglassWorkspace> loadWorkspace() async {
    final rows = await (db.select(
      db.knowledgeNotes,
    )..where((t) => t.id.isIn(_allSliceIds) & t.deletedAt.isNull())).get();
    return _assembleFromRows(rows);
  }

  HourglassWorkspace _assembleFromRows(List<KnowledgeNoteEntry> rows) {
    final byId = {for (final r in rows) r.id: r};

    Map<String, dynamic> decodeSlice(String id) {
      final row = byId[id];
      if (row == null || row.content.trim().isEmpty) return {};
      try {
        final decoded = jsonDecode(row.content);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (e, st) {
        AppLogger.warning('Falha ao ler slice Hourglass ($id)', e, st);
      }
      return {};
    }

    final meta = decodeSlice(sliceMetaId);
    final people = decodeSlice(slicePeopleId);
    final stats = decodeSlice(sliceStatsId);
    final territoriesMap = decodeSlice(sliceTerritoriesId);
    final addrMap = decodeSlice(sliceAddressesId);

    final privMap = <String, List<int>>{};
    final rawPrivs = meta['privileges'];
    if (rawPrivs is Map) {
      rawPrivs.forEach((k, v) {
        if (v is List) {
          privMap[k.toString()] = v
              .whereType<num>()
              .map((e) => e.toInt())
              .toList();
        }
      });
    }

    return HourglassWorkspace(
      congregation: meta['congregation'] is Map
          ? HourglassCongregation.fromJson(
              Map<String, dynamic>.from(meta['congregation'] as Map),
            )
          : const HourglassCongregation(),
      addresses: _mapListRaw(meta['addresses']),
      fsGroups: _decodeTypedList(meta['fsGroups'], HourglassFsGroup.fromJson),
      privileges: privMap,
      userPrivileges: _mapListRaw(meta['userPrivileges']),
      lastImportedAt: meta['lastImportedAt'] != null
          ? DateTime.tryParse(meta['lastImportedAt'].toString())
          : null,
      lastExportedAt: meta['lastExportedAt'] != null
          ? DateTime.tryParse(meta['lastExportedAt'].toString())
          : null,
      publishers: _decodeTypedList(
        people['publishers'],
        HourglassPublisher.fromJson,
      ),
      notPublishers: _decodeTypedList(
        people['notPublishers'],
        HourglassNotPublisher.fromJson,
      ),
      attendance: _decodeTypedList(
        stats['attendance'],
        HourglassAttendanceRow.fromJson,
      ),
      attendanceGroups: _mapListRaw(stats['attendanceGroups']),
      reports: _decodeTypedList(stats['reports'], HourglassReport.fromJson),
      monthlyTotals: _decodeTypedList(
        stats['monthlyTotals'],
        HourglassMonthlyTotal.fromJson,
      ),
      territories: _decodeTypedList(
        territoriesMap['territories'],
        HourglassTerritory.fromJson,
      ),
      territoryRecords: _decodeTypedList(
        territoriesMap['territoryRecords'],
        HourglassTerritoryRecord.fromJson,
      ),
      territoryAddresses: _decodeTypedList(
        addrMap['territoryAddresses'],
        HourglassTerritoryAddress.fromJson,
      ),
    );
  }

  List<T> _decodeTypedList<T>(
    dynamic raw,
    T Function(Map<String, dynamic>) builder,
  ) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => builder(Map<String, dynamic>.from(e)))
        .toList();
  }

  List<Map<String, dynamic>> _mapListRaw(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<void> saveWorkspace(HourglassWorkspace workspace) async {
    await db.transaction(() async {
      await _upsertSlice(
        id: sliceMetaId,
        category: categoryMeta,
        title: 'Hourglass Meta',
        payload: {
          'congregation': workspace.congregation.toJson(),
          'addresses': workspace.addresses,
          'fsGroups': workspace.fsGroups.map((g) => g.toJson()).toList(),
          'privileges': workspace.privileges,
          'userPrivileges': workspace.userPrivileges,
          'lastImportedAt': workspace.lastImportedAt?.toUtc().toIso8601String(),
          'lastExportedAt': workspace.lastExportedAt?.toUtc().toIso8601String(),
        },
      );
      await _upsertSlice(
        id: slicePeopleId,
        category: categoryPeople,
        title: 'Hourglass Publicadores',
        payload: {
          'publishers': workspace.publishers.map((p) => p.toJson()).toList(),
          'notPublishers': workspace.notPublishers
              .map((n) => n.toJson())
              .toList(),
        },
      );
      await _upsertSlice(
        id: sliceStatsId,
        category: categoryStats,
        title: 'Hourglass Estatísticas',
        payload: {
          'attendance': workspace.attendance.map((a) => a.toJson()).toList(),
          'attendanceGroups': workspace.attendanceGroups,
          'reports': workspace.reports.map((r) => r.toJson()).toList(),
          'monthlyTotals': workspace.monthlyTotals
              .map((m) => m.toJson())
              .toList(),
        },
      );
      await _upsertSlice(
        id: sliceTerritoriesId,
        category: categoryTerritories,
        title: 'Hourglass Territórios & S-13',
        payload: {
          'territories': workspace.territories.map((t) => t.toJson()).toList(),
          'territoryRecords': workspace.territoryRecords
              .map((r) => r.toJson())
              .toList(),
        },
      );
      await _upsertSlice(
        id: sliceAddressesId,
        category: categoryAddresses,
        title: 'Hourglass Endereços',
        payload: {
          'territoryAddresses': workspace.territoryAddresses
              .map((a) => a.toJson())
              .toList(),
        },
      );
    });
  }

  Future<HourglassWorkspace> importBackupJson(
    String rawJson, {
    bool replace = false,
  }) async {
    final incoming = HourglassPortService.parseBackupJson(rawJson);
    final current = await loadWorkspace();
    final next = replace || current.isEmpty
        ? incoming
        : HourglassPortService.mergeWorkspaces(current, incoming);
    await saveWorkspace(next);
    return next;
  }

  Future<void> markExportedNow() async {
    final cur = await loadWorkspace();
    if (cur.isEmpty) return;
    final next = cur.copyWith(lastExportedAt: DateTime.now());
    await _upsertSlice(
      id: sliceMetaId,
      category: categoryMeta,
      title: 'Hourglass Meta',
      payload: {
        'congregation': next.congregation.toJson(),
        'addresses': next.addresses,
        'fsGroups': next.fsGroups.map((g) => g.toJson()).toList(),
        'privileges': next.privileges,
        'userPrivileges': next.userPrivileges,
        'lastImportedAt': next.lastImportedAt?.toUtc().toIso8601String(),
        'lastExportedAt': next.lastExportedAt?.toUtc().toIso8601String(),
      },
    );
  }

  Future<void> checkoutTerritory({
    required int territoryId,
    required int userId,
    required DateTime startDate,
    List<String> tags = const [],
  }) async {
    final ws = await loadWorkspace();
    final maxId = ws.territoryRecords.fold<int>(
      0,
      (prev, e) => e.id > prev ? e.id : prev,
    );
    final dateStr =
        '${startDate.year}-${startDate.month.toString().padLeft(2, '0')}-${startDate.day.toString().padLeft(2, '0')}';

    // Fecha automaticamente eventual S-13 pendente aberto neste território para evitar duas saídas simultâneas
    final updatedRecords = [
      for (final rec in ws.territoryRecords)
        if (rec.territoryId == territoryId && rec.isActiveCheckout)
          rec.copyWith(end: dateStr)
        else
          rec,
      HourglassTerritoryRecord(
        id: maxId + 1,
        territoryId: territoryId,
        userId: userId,
        start: dateStr,
        end: null,
        tags: tags,
      ),
    ];

    await _saveTerritoriesSlice(ws.copyWith(territoryRecords: updatedRecords));
  }

  Future<void> returnTerritory({
    required int recordId,
    required DateTime endDate,
  }) async {
    final ws = await loadWorkspace();
    final dateStr =
        '${endDate.year}-${endDate.month.toString().padLeft(2, '0')}-${endDate.day.toString().padLeft(2, '0')}';
    final updated = [
      for (final rec in ws.territoryRecords)
        if (rec.id == recordId) rec.copyWith(end: dateStr) else rec,
    ];
    await _saveTerritoriesSlice(ws.copyWith(territoryRecords: updated));
  }

  Future<void> upsertTerritoryRecord(HourglassTerritoryRecord record) async {
    final ws = await loadWorkspace();
    var target = record;
    if (target.id <= 0) {
      final maxId = ws.territoryRecords.fold<int>(
        0,
        (prev, e) => e.id > prev ? e.id : prev,
      );
      target = HourglassTerritoryRecord(
        id: maxId + 1,
        territoryId: record.territoryId,
        userId: record.userId,
        start: record.start,
        end: record.end,
        tags: record.tags,
        raw: record.raw,
      );
    }
    final list = List<HourglassTerritoryRecord>.from(ws.territoryRecords);
    final idx = list.indexWhere((r) => r.id == target.id);
    if (idx >= 0) {
      list[idx] = target;
    } else {
      list.add(target);
    }
    await _saveTerritoriesSlice(ws.copyWith(territoryRecords: list));
  }

  Future<void> deleteTerritoryRecord(int recordId) async {
    final ws = await loadWorkspace();
    final updated = ws.territoryRecords.where((r) => r.id != recordId).toList();
    await _saveTerritoriesSlice(ws.copyWith(territoryRecords: updated));
  }

  Future<HourglassTerritory> updateTerritoryGeoData({
    required int territoryId,
    List<List<GeoPointLatLng>>? polygons,
    List<HourglassMapAnnotation>? annotations,
  }) async {
    final ws = await loadWorkspace();
    final idx = ws.territories.indexWhere((t) => t.id == territoryId);
    if (idx < 0) {
      throw ArgumentError('Território #$territoryId não encontrado.');
    }
    final cur = ws.territories[idx];
    final next = cur.copyWith(
      boundariesJson: polygons != null
          ? HourglassTerritory.encodeMultiPolygonJson(polygons)
          : cur.boundariesJson,
      annotationsJson: annotations != null
          ? HourglassTerritory.encodeAnnotationsJson(annotations)
          : cur.annotationsJson,
    );
    final list = List<HourglassTerritory>.from(ws.territories);
    list[idx] = next;
    await _saveTerritoriesSlice(ws.copyWith(territories: list));
    return next;
  }

  Future<HourglassTerritory> upsertTerritory(
    HourglassTerritory territory,
  ) async {
    final ws = await loadWorkspace();
    var target = territory;
    if (target.id <= 0) {
      final maxId = ws.territories.fold<int>(
        0,
        (prev, e) => e.id > prev ? e.id : prev,
      );
      target = target.copyWith(id: maxId + 1);
    }
    final list = List<HourglassTerritory>.from(ws.territories);
    final idx = list.indexWhere((t) => t.id == target.id);
    if (idx >= 0) {
      list[idx] = target;
    } else {
      list.add(target);
    }
    await _saveTerritoriesSlice(ws.copyWith(territories: list));
    return target;
  }

  Future<HourglassTerritory> updateTerritoryTags({
    required int territoryId,
    required List<HourglassTerritoryTag> tagObjects,
  }) async {
    final ws = await loadWorkspace();
    final idx = ws.territories.indexWhere((t) => t.id == territoryId);
    if (idx < 0) {
      throw ArgumentError('Território #$territoryId não encontrado.');
    }
    final next = ws.territories[idx].copyWith(tagObjects: tagObjects);
    final list = List<HourglassTerritory>.from(ws.territories);
    list[idx] = next;
    await _saveTerritoriesSlice(ws.copyWith(territories: list));
    return next;
  }

  /// Renomeia e/ou altera a cor de uma etiqueta de território em toda a base (e mescla se já existir).
  Future<void> renameOrRecolorTerritoryTag({
    required String oldName,
    required String newName,
    String? newColor,
  }) async {
    final oldLower = oldName.trim().toLowerCase();
    final cleanNew = newName.trim();
    if (oldLower.isEmpty || cleanNew.isEmpty) return;

    final ws = await loadWorkspace();
    final existingTargetTag = ws.availableTerritoryTagObjects
        .where((t) => t.displayName.toLowerCase() == cleanNew.toLowerCase())
        .firstOrNull;

    final updated = <HourglassTerritory>[];
    var changed = false;
    for (final t in ws.territories) {
      final hasOld = t.tagObjects.any(
        (tg) => tg.displayName.toLowerCase() == oldLower,
      );
      if (!hasOld) {
        updated.add(t);
        continue;
      }
      changed = true;
      final seen = <String>{};
      final nextTags = <HourglassTerritoryTag>[];
      for (final tg in t.tagObjects) {
        final isMatch = tg.displayName.toLowerCase() == oldLower;
        final candidate = isMatch
            ? (existingTargetTag != null && cleanNew.toLowerCase() != oldLower
                  ? existingTargetTag.copyWith(
                      color: newColor ?? existingTargetTag.color,
                    )
                  : tg.copyWith(name: cleanNew, color: newColor ?? tg.color))
            : tg;
        final k = candidate.displayName.toLowerCase();
        if (k.isNotEmpty && seen.add(k)) {
          nextTags.add(candidate);
        }
      }
      updated.add(t.copyWith(tagObjects: nextTags));
    }
    if (changed) {
      await _saveTerritoriesSlice(ws.copyWith(territories: updated));
    }
  }

  /// Remove uma etiqueta de todos os territórios sem apagar os territórios.
  Future<void> deleteTerritoryTag(String tagName) async {
    final targetLower = tagName.trim().toLowerCase();
    if (targetLower.isEmpty) return;
    final ws = await loadWorkspace();
    var changed = false;
    final updated = <HourglassTerritory>[];
    for (final t in ws.territories) {
      final filtered = t.tagObjects
          .where((tg) => tg.displayName.toLowerCase() != targetLower)
          .toList();
      if (filtered.length != t.tagObjects.length) {
        changed = true;
        updated.add(t.copyWith(tagObjects: filtered));
      } else {
        updated.add(t);
      }
    }
    if (changed) {
      await _saveTerritoriesSlice(ws.copyWith(territories: updated));
    }
  }

  /// Cria uma nova etiqueta (com ID compatível com Hourglass) e opcionalmente vincula a territórios.
  Future<HourglassTerritoryTag> createAndAssignTerritoryTag({
    required String name,
    String color = 'info',
    List<int> territoryIds = const [],
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError('O nome da etiqueta não pode ficar vazio.');
    }
    final ws = await loadWorkspace();
    final existing = ws.availableTerritoryTagObjects
        .where((t) => t.displayName.toLowerCase() == cleanName.toLowerCase())
        .firstOrNull;

    var maxTagId = 50000;
    for (final t in ws.availableTerritoryTagObjects) {
      if (t.id != null && t.id! > maxTagId) {
        maxTagId = t.id!;
      }
    }
    final tag =
        existing?.copyWith(color: color) ??
        HourglassTerritoryTag(
          id: maxTagId + 1,
          name: cleanName,
          category: 'terr',
          color: color,
        );

    if (territoryIds.isNotEmpty) {
      final idSet = territoryIds.toSet();
      final nextTerrs = <HourglassTerritory>[];
      for (final t in ws.territories) {
        if (!idSet.contains(t.id)) {
          nextTerrs.add(t);
          continue;
        }
        final already = t.tagObjects.any(
          (tg) => tg.displayName.toLowerCase() == cleanName.toLowerCase(),
        );
        if (already) {
          nextTerrs.add(t);
        } else {
          nextTerrs.add(t.copyWith(tagObjects: [...t.tagObjects, tag]));
        }
      }
      await _saveTerritoriesSlice(ws.copyWith(territories: nextTerrs));
    }
    return tag;
  }

  Future<void> toggleAddressDnc(int addressId, bool dnc) async {
    final ws = await loadWorkspace();
    final updated = [
      for (final a in ws.territoryAddresses)
        if (a.id == addressId) a.copyWith(dnc: dnc) else a,
    ];
    await _saveAddressesSlice(ws.copyWith(territoryAddresses: updated));
  }

  Future<HourglassTerritoryAddress> upsertTerritoryAddress(
    HourglassTerritoryAddress address,
  ) async {
    final ws = await loadWorkspace();
    var target = address;
    if (target.id <= 0) {
      final maxId = ws.territoryAddresses.fold<int>(
        0,
        (prev, e) => e.id > prev ? e.id : prev,
      );
      final stampedRaw = target.addedAt == null
          ? HourglassTerritoryAddress.stampAddedRaw(address.raw, DateTime.now())
          : address.raw;
      target = HourglassTerritoryAddress(
        id: maxId + 1,
        territoryId: address.territoryId,
        sortOrder: address.sortOrder,
        line1: address.line1,
        line2: address.line2,
        city: address.city,
        state: address.state,
        postalcode: address.postalcode,
        notes: address.notes,
        name: address.name,
        phone: address.phone,
        lastWorked: address.lastWorked,
        lastWorkedBy: address.lastWorkedBy,
        dnc: address.dnc,
        lang: address.lang,
        status: address.status,
        longitude: address.longitude,
        latitude: address.latitude,
        hideOnMap: address.hideOnMap,
        tagObjects: address.tagObjects,
        raw: stampedRaw,
      );
    }
    final list = List<HourglassTerritoryAddress>.from(ws.territoryAddresses);
    final idx = list.indexWhere((a) => a.id == target.id);
    if (idx >= 0) {
      list[idx] = target;
    } else {
      list.add(target);
    }
    await _saveAddressesSlice(ws.copyWith(territoryAddresses: list));
    return target;
  }

  /// Atualiza em lote múltiplos endereços (ex.: geocodificação reversa em massa ou ordenação por rota).
  Future<void> upsertManyTerritoryAddresses(
    List<HourglassTerritoryAddress> addressesToSave,
  ) async {
    if (addressesToSave.isEmpty) return;
    final ws = await loadWorkspace();
    final byId = <int, HourglassTerritoryAddress>{
      for (final a in ws.territoryAddresses) a.id: a,
    };
    var nextId = ws.territoryAddresses.fold<int>(
      0,
      (prev, e) => e.id > prev ? e.id : prev,
    );
    for (final a in addressesToSave) {
      if (a.id <= 0) {
        nextId++;
        final stampedRaw = a.addedAt == null
            ? HourglassTerritoryAddress.stampAddedRaw(a.raw, DateTime.now())
            : a.raw;
        final created = HourglassTerritoryAddress(
          id: nextId,
          territoryId: a.territoryId,
          sortOrder: a.sortOrder,
          line1: a.line1,
          line2: a.line2,
          city: a.city,
          state: a.state,
          postalcode: a.postalcode,
          notes: a.notes,
          name: a.name,
          phone: a.phone,
          lastWorked: a.lastWorked,
          lastWorkedBy: a.lastWorkedBy,
          dnc: a.dnc,
          lang: a.lang,
          status: a.status,
          longitude: a.longitude,
          latitude: a.latitude,
          hideOnMap: a.hideOnMap,
          tagObjects: a.tagObjects,
          raw: stampedRaw,
        );
        byId[created.id] = created;
      } else {
        byId[a.id] = a;
      }
    }
    await _saveAddressesSlice(
      ws.copyWith(territoryAddresses: byId.values.toList()),
    );
  }

  /// Transfere um endereço para outro território (ex.: divisão de cartão).
  Future<void> transferTerritoryAddress({
    required int addressId,
    required int targetTerritoryId,
  }) async {
    final ws = await loadWorkspace();
    final targetMaxSort = ws.territoryAddresses
        .where((a) => a.territoryId == targetTerritoryId)
        .fold<int>(0, (prev, e) => e.sortOrder > prev ? e.sortOrder : prev);
    final updated = [
      for (final a in ws.territoryAddresses)
        if (a.id == addressId)
          a.copyWith(
            territoryId: targetTerritoryId,
            sortOrder: targetMaxSort + 1,
          )
        else
          a,
    ];
    await _saveAddressesSlice(ws.copyWith(territoryAddresses: updated));
  }

  Future<void> deleteTerritoryAddress(int addressId) async {
    final ws = await loadWorkspace();
    final updated = ws.territoryAddresses
        .where((a) => a.id != addressId)
        .toList();
    await _saveAddressesSlice(ws.copyWith(territoryAddresses: updated));
  }

  Future<void> upsertPublisher(HourglassPublisher publisher) async {
    final ws = await loadWorkspace();
    final list = List<HourglassPublisher>.from(ws.publishers);
    final idx = list.indexWhere((p) => p.id == publisher.id);
    if (idx >= 0) {
      list[idx] = publisher;
    } else {
      list.add(publisher);
    }
    await _savePeopleSlice(ws.copyWith(publishers: list));
  }

  Future<void> upsertAttendanceMonth(HourglassAttendanceRow row) async {
    final ws = await loadWorkspace();
    final list = List<HourglassAttendanceRow>.from(ws.attendance);
    final idx = list.indexWhere(
      (a) =>
          a.month == row.month && a.attendanceGroupId == row.attendanceGroupId,
    );
    if (idx >= 0) {
      list[idx] = row;
    } else {
      list.add(row);
    }
    list.sort((a, b) => b.month.compareTo(a.month));
    await _saveStatsSlice(ws.copyWith(attendance: list));
  }

  Future<HourglassReport> upsertReport(HourglassReport report) async {
    final ws = await loadWorkspace();
    var target = report;
    if (target.id <= 0) {
      final maxId = ws.reports.fold<int>(
        0,
        (prev, e) => e.id > prev ? e.id : prev,
      );
      target = target.copyWith(id: maxId + 1);
    }
    final list = List<HourglassReport>.from(ws.reports);
    final idx = list.indexWhere((r) => r.id == target.id);
    if (idx >= 0) {
      list[idx] = target;
    } else {
      final sameMonthIdx = list.indexWhere(
        (r) =>
            r.userId == target.userId &&
            r.year == target.year &&
            r.month == target.month,
      );
      if (sameMonthIdx >= 0) {
        target = target.copyWith(id: list[sameMonthIdx].id);
        list[sameMonthIdx] = target;
      } else {
        list.add(target);
      }
    }
    await _saveStatsSlice(ws.copyWith(reports: list));
    return target;
  }

  Future<void> clearWorkspace() async {
    final now = DateTime.now().toUtc();
    await db.transaction(() async {
      for (final id in _allSliceIds) {
        final existing = await (db.select(
          db.knowledgeNotes,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        if (existing == null || existing.deletedAt != null) continue;
        final nextRev = existing.revision + 1;
        await (db.update(
          db.knowledgeNotes,
        )..where((t) => t.id.equals(id))).write(
          KnowledgeNotesCompanion(
            deletedAt: drift.Value(now),
            updatedAt: drift.Value(now),
            revision: drift.Value(nextRev),
          ),
        );
        final row = await (db.select(
          db.knowledgeNotes,
        )..where((t) => t.id.equals(id))).getSingle();
        await db
            .into(db.syncQueue)
            .insert(
              SyncQueueCompanion.insert(
                id: _uuid.v4(),
                entityType: 'knowledge_notes',
                entityId: id,
                operation: 'DELETE',
                payload: jsonEncode(
                  SyncTimestamp.normalizeMapDates(row.toJson()),
                ),
                createdAt: now,
                status: const drift.Value('pending'),
              ),
            );
      }
    });
  }

  Future<void> _savePeopleSlice(HourglassWorkspace ws) => _upsertSlice(
    id: slicePeopleId,
    category: categoryPeople,
    title: 'Hourglass Publicadores',
    payload: {
      'publishers': ws.publishers.map((p) => p.toJson()).toList(),
      'notPublishers': ws.notPublishers.map((n) => n.toJson()).toList(),
    },
  );

  /// Atualiza ou cria um Grupo de Serviço de Campo (ex: Grupo 1, Dirigente, Ajudante e membros)
  /// preservando o payload compatível com o Hourglass no slice de metadados.
  Future<HourglassFsGroup> upsertFsGroup(HourglassFsGroup group) async {
    final ws = await loadWorkspace();
    final list = List<HourglassFsGroup>.from(ws.fsGroups);
    var target = group;
    if (target.id <= 0) {
      final maxId = list.fold<int>(0, (prev, g) => g.id > prev ? g.id : prev);
      target = HourglassFsGroup(
        id: maxId + 1,
        name: target.name.trim().isNotEmpty
            ? target.name.trim()
            : 'Grupo ${maxId + 1}',
        overseerId: target.overseerId,
        assistantId: target.assistantId,
        notes: target.notes,
        memberIds: target.memberIds,
        raw: target.raw,
      );
    }
    final idx = list.indexWhere((g) => g.id == target.id);
    if (idx >= 0) {
      list[idx] = target;
    } else {
      list.add(target);
    }
    await _upsertSlice(
      id: sliceMetaId,
      category: categoryMeta,
      title: 'Hourglass Meta',
      payload: {
        'congregation': ws.congregation.toJson(),
        'addresses': ws.addresses,
        'fsGroups': list.map((g) => g.toJson()).toList(),
        'privileges': ws.privileges,
        'userPrivileges': ws.userPrivileges,
        'lastImportedAt': ws.lastImportedAt?.toUtc().toIso8601String(),
        'lastExportedAt': ws.lastExportedAt?.toUtc().toIso8601String(),
      },
    );
    return target;
  }

  Future<void> _saveStatsSlice(HourglassWorkspace ws) => _upsertSlice(
    id: sliceStatsId,
    category: categoryStats,
    title: 'Hourglass Estatísticas',
    payload: {
      'attendance': ws.attendance.map((a) => a.toJson()).toList(),
      'attendanceGroups': ws.attendanceGroups,
      'reports': ws.reports.map((r) => r.toJson()).toList(),
      'monthlyTotals': ws.monthlyTotals.map((m) => m.toJson()).toList(),
    },
  );

  Future<void> _saveTerritoriesSlice(HourglassWorkspace ws) => _upsertSlice(
    id: sliceTerritoriesId,
    category: categoryTerritories,
    title: 'Hourglass Territórios & S-13',
    payload: {
      'territories': ws.territories.map((t) => t.toJson()).toList(),
      'territoryRecords': ws.territoryRecords.map((r) => r.toJson()).toList(),
    },
  );

  Future<void> _saveAddressesSlice(HourglassWorkspace ws) => _upsertSlice(
    id: sliceAddressesId,
    category: categoryAddresses,
    title: 'Hourglass Endereços',
    payload: {
      'territoryAddresses': ws.territoryAddresses
          .map((a) => a.toJson())
          .toList(),
    },
  );

  Future<void> _upsertSlice({
    required String id,
    required String category,
    required String title,
    required Map<String, dynamic> payload,
  }) async {
    final now = DateTime.now().toUtc();
    final encoded = jsonEncode(payload);
    final existing = await (db.select(
      db.knowledgeNotes,
    )..where((t) => t.id.equals(id))).getSingleOrNull();

    if (existing == null) {
      await db
          .into(db.knowledgeNotes)
          .insert(
            KnowledgeNotesCompanion.insert(
              id: id,
              title: title,
              content: encoded,
              category: drift.Value(category),
              tags: const drift.Value('["hourglass"]'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      final inserted = await (db.select(
        db.knowledgeNotes,
      )..where((t) => t.id.equals(id))).getSingle();
      await db
          .into(db.syncQueue)
          .insert(
            SyncQueueCompanion.insert(
              id: _uuid.v4(),
              entityType: 'knowledge_notes',
              entityId: id,
              operation: 'INSERT',
              payload: jsonEncode(
                SyncTimestamp.normalizeMapDates(inserted.toJson()),
              ),
              createdAt: now,
              status: const drift.Value('pending'),
            ),
          );
      return;
    }

    final nextRev = existing.revision + 1;
    await (db.update(db.knowledgeNotes)..where((t) => t.id.equals(id))).write(
      KnowledgeNotesCompanion(
        title: drift.Value(title),
        content: drift.Value(encoded),
        category: drift.Value(category),
        deletedAt: const drift.Value(null),
        updatedAt: drift.Value(now),
        revision: drift.Value(nextRev),
      ),
    );
    final updated = await (db.select(
      db.knowledgeNotes,
    )..where((t) => t.id.equals(id))).getSingle();
    await db
        .into(db.syncQueue)
        .insert(
          SyncQueueCompanion.insert(
            id: _uuid.v4(),
            entityType: 'knowledge_notes',
            entityId: id,
            operation: 'UPDATE',
            payload: jsonEncode(
              SyncTimestamp.normalizeMapDates(updated.toJson()),
            ),
            createdAt: now,
            status: const drift.Value('pending'),
          ),
        );
  }
}
