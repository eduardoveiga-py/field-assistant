import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../core/sync_timestamp.dart';
import '../database/app_database.dart';
import 'hourglass_attendance_sheet_parser.dart';
import 'hourglass_export_service.dart';
import 'hourglass_models.dart';
import 'hourglass_port_service.dart';
import 'hourglass_publication_covers.dart';
import 'hourglass_publications.dart';
import 'hourglass_publications_seed.dart';
import 'hourglass_sc_visit_models.dart';

/// Repositório Offline-First + E2EE de dados importados/gerenciados no Hub Hourglass.
/// Particiona em 5 notas internas reservadas (`hourglass_*` em `knowledge_notes`) para manter
/// cada envelope AES-256-GCM bem abaixo do limite de 1 MB e sincronizado entre dispositivos.
class HourglassRepository {
  static const String sliceMetaId = 'hourglass-meta-v1';
  static const String slicePeopleId = 'hourglass-people-v1';
  static const String sliceStatsId = 'hourglass-stats-v1';
  static const String sliceTerritoriesId = 'hourglass-territories-v1';
  static const String sliceAddressesId = 'hourglass-addresses-v1';
  static const String slicePublicationsId = 'hourglass-publications-v1';
  static const String slicePubThumbsId = 'hourglass-pub-thumbs-v1';
  static const String sliceScVisitsId = 'hourglass-sc-visits-v1';

  static const String categoryMeta = 'hourglass_meta';
  static const String categoryPeople = 'hourglass_people';
  static const String categoryStats = 'hourglass_stats';
  static const String categoryTerritories = 'hourglass_territories';
  static const String categoryAddresses = 'hourglass_addresses';
  static const String categoryPublications = 'hourglass_publications';
  static const String categoryPubThumbs = 'hourglass_pub_thumbs';
  static const String categoryScVisits = 'hourglass_sc_visits';

  static const String slicePubThumbsChunkPrefix = 'hourglass-pub-thumbs-p';
  static const int maxThumbSliceChars = 700000;

  static const List<String> _allSliceIds = [
    sliceMetaId,
    slicePeopleId,
    sliceStatsId,
    sliceTerritoriesId,
    sliceAddressesId,
    slicePublicationsId,
    slicePubThumbsId,
    sliceScVisitsId,
  ];

  final AppDatabase db;
  final Uuid _uuid = const Uuid();

  HourglassRepository({required this.db});

  Stream<HourglassWorkspace> watchWorkspace() {
    return (db.select(db.knowledgeNotes)..where(
          (t) =>
              (t.id.isIn(_allSliceIds) |
                  t.id.like('$slicePubThumbsChunkPrefix%')) &
              t.deletedAt.isNull(),
        ))
        .watch()
        .map(_assembleFromRows);
  }

  Future<HourglassWorkspace> loadWorkspace() async {
    final rows =
        await (db.select(db.knowledgeNotes)..where(
              (t) =>
                  (t.id.isIn(_allSliceIds) |
                      t.id.like('$slicePubThumbsChunkPrefix%')) &
                  t.deletedAt.isNull(),
            ))
            .get();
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
    final pubRow = byId[slicePublicationsId];
    final pubMap = decodeSlice(slicePublicationsId);
    final scVisitsMap = decodeSlice(sliceScVisitsId);
    final thumbMap = decodeSlice(slicePubThumbsId);
    var coversSeeded = thumbMap['fa_seeded_pub_covers_v2'] == true;
    final thumbs = <String, String>{};
    void collectThumbsFrom(Map<String, dynamic> src) {
      if (src['fa_seeded_pub_covers_v2'] == true) {
        coversSeeded = true;
      }
      if (src['thumbnailsBase64'] is Map) {
        (src['thumbnailsBase64'] as Map).forEach((k, v) {
          final s = v?.toString().trim() ?? '';
          if (s.isNotEmpty) thumbs[k.toString()] = s;
        });
      }
    }

    collectThumbsFrom(thumbMap);
    final overflowThumbIds =
        rows
            .where((r) => r.id.startsWith(slicePubThumbsChunkPrefix))
            .map((r) => r.id)
            .toList()
          ..sort();
    for (final chunkId in overflowThumbIds) {
      collectThumbsFrom(decodeSlice(chunkId));
    }

    final cong = meta['congregation'] is Map
        ? HourglassCongregation.fromJson(
            Map<String, dynamic>.from(meta['congregation'] as Map),
          )
        : const HourglassCongregation();

    final isTicunaCong =
        cong.number == 154484 && !cong.name.toLowerCase().contains('teste');
    final rules = HourglassRulesConfig.fromJson(
      meta['rules'] is Map
          ? Map<String, dynamic>.from(meta['rules'] as Map)
          : null,
    );

    HourglassPublicationsState publicationsState;
    if (pubRow != null && pubMap.isNotEmpty) {
      publicationsState = HourglassPublicationsState.fromJson(
        pubMap,
        thumbsOverride: thumbs.isNotEmpty ? thumbs : null,
      ).copyWith(coversSeeded: coversSeeded);
      if (isTicunaCong &&
          publicationsState.initialized &&
          !publicationsState.dec2025Reconciled) {
        publicationsState = HourglassPublicationsSeed.reconcileDec2025IfNeeded(
          publicationsState,
        );
      }
    } else if (isTicunaCong) {
      publicationsState = HourglassPublicationsSeed.createTicunaInitialState(
        existingThumbnails: thumbs,
      ).copyWith(coversSeeded: coversSeeded);
    } else {
      publicationsState = thumbs.isNotEmpty || coversSeeded
          ? HourglassPublicationsState(
              thumbnailsBase64: thumbs,
              coversSeeded: coversSeeded,
            )
          : const HourglassPublicationsState();
    }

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

    final decodedPublishers = _decodeTypedList(
      people['publishers'],
      HourglassPublisher.fromJson,
    );
    final alreadySeededPubTags = people['fa_seeded_pub_tags_v1'] == true;
    final effectivePublishers =
        (isTicunaCong && !alreadySeededPubTags && decodedPublishers.isNotEmpty)
        ? _applyDefaultTicunaPublisherTags(decodedPublishers)
        : decodedPublishers;
    final decodedAttendance = _decodeTypedList(
      stats['attendance'],
      HourglassAttendanceRow.fromJson,
    );
    final statsAlreadySeeded = stats['fa_attendance_sheet_v2'] == true;
    final statsV4Reconciled = stats['fa_attendance_sheet_v4'] == true;
    final applySheet =
        isTicunaCong && !statsAlreadySeeded && decodedAttendance.isNotEmpty;
    var effectiveAttendance = applySheet
        ? HourglassAttendanceSheetParser.applyDefaultTicunaSheet(
            decodedAttendance,
            publishers: effectivePublishers,
          )
        : decodedAttendance;
    if (isTicunaCong &&
        !applySheet &&
        !statsV4Reconciled &&
        effectiveAttendance.isNotEmpty) {
      effectiveAttendance =
          HourglassAttendanceSheetParser.reconcileChannelMajorityAndPreJuneWhatsapp(
            effectiveAttendance,
            whatsappStartMonth: rules.whatsappStartMonth,
            requireNativeMajority: rules.requireNativeMajorityInRemote,
          );
    }

    return HourglassWorkspace(
      congregation: cong,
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
      publishers: effectivePublishers,
      notPublishers: _decodeTypedList(
        people['notPublishers'],
        HourglassNotPublisher.fromJson,
      ),
      attendance: effectiveAttendance,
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
      backdropPolygons: _decodeTypedList(
        territoriesMap['fa_backdrop_polygons'],
        HourglassBackdropPolygon.fromJson,
      ),
      backdropSettings: HourglassBackdropSettings.fromJson(
        territoriesMap['fa_backdrop_settings'] is Map
            ? Map<String, dynamic>.from(
                territoriesMap['fa_backdrop_settings'] as Map,
              )
            : null,
      ),
      publications: publicationsState,
      scVisits: _decodeTypedList(
        scVisitsMap['scVisits'],
        HourglassScVisitSchedule.fromJson,
      ),
      rules: rules,
      attendanceSheetSeeded: statsAlreadySeeded,
      publisherTagsSeeded: alreadySeededPubTags,
      cityCensusSepOctSeeded: meta['fa_city_census_sep_oct_2026_v1'] == true,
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

  Future<bool> _hasAttendanceSheetStamp() async {
    final row =
        await (db.select(db.knowledgeNotes)
              ..where((t) => t.id.equals(sliceStatsId) & t.deletedAt.isNull()))
            .getSingleOrNull();
    if (row == null) return false;
    try {
      final decoded = jsonDecode(row.content);
      return decoded is Map && decoded['fa_attendance_sheet_v2'] == true;
    } on FormatException {
      return false;
    }
  }

  Future<void> saveWorkspace(
    HourglassWorkspace workspace, {
    bool preserveExistingStamps = true,
    bool clearEmptyPubThumbs = false,
  }) async {
    await db.transaction(() async {
      final keepAttendanceStamp =
          workspace.attendanceSheetSeeded ||
          (preserveExistingStamps && await _hasAttendanceSheetStamp());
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
          if (!workspace.rules.isDefault) 'rules': workspace.rules.toJson(),
          if (workspace.cityCensusSepOctSeeded)
            'fa_city_census_sep_oct_2026_v1': true,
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
          if (workspace.publisherTagsSeeded) 'fa_seeded_pub_tags_v1': true,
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
          if (keepAttendanceStamp) 'fa_attendance_sheet_v2': true,
          if (keepAttendanceStamp ||
              (workspace.congregation.number == 154484 &&
                  workspace.attendance.isNotEmpty))
            'fa_attendance_sheet_v4': true,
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
          if (workspace.backdropPolygons.isNotEmpty)
            'fa_backdrop_polygons': workspace.backdropPolygons
                .map((b) => b.toJson())
                .toList(),
          'fa_backdrop_settings': workspace.backdropSettings.toJson(),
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
      if (workspace.publications.initialized ||
          workspace.publications.isNotEmpty) {
        await _savePublicationsSlice(workspace.publications);
        await _savePubThumbsSlice(
          workspace.publications.thumbnailsBase64,
          markCoversSeeded: workspace.publications.coversSeeded,
        );
      } else if (workspace.publications.thumbnailsBase64.isNotEmpty ||
          workspace.publications.coversSeeded) {
        await _savePubThumbsSlice(
          workspace.publications.thumbnailsBase64,
          markCoversSeeded: workspace.publications.coversSeeded,
        );
      } else if (clearEmptyPubThumbs) {
        final existingThumb =
            await (db.select(db.knowledgeNotes)..where(
                  (t) => t.id.equals(slicePubThumbsId) & t.deletedAt.isNull(),
                ))
                .getSingleOrNull();
        if (existingThumb != null) {
          await _savePubThumbsSlice(const {}, markCoversSeeded: false);
        }
      }
      if (workspace.scVisits.isNotEmpty) {
        await _saveScVisitsSlice(workspace.scVisits);
      }
    });
  }

  Future<void> upsertScVisit(HourglassScVisitSchedule visit) async {
    final ws = await loadWorkspace();
    final list = List<HourglassScVisitSchedule>.from(ws.scVisits);
    final idx = list.indexWhere((v) => v.id == visit.id);
    if (idx >= 0) {
      list[idx] = visit;
    } else {
      list.add(visit);
    }
    list.sort((a, b) => b.tuesdayStartIso.compareTo(a.tuesdayStartIso));
    await _saveScVisitsSlice(list);
  }

  Future<void> deleteScVisit(String visitId) async {
    final ws = await loadWorkspace();
    final list = ws.scVisits.where((v) => v.id != visitId).toList();
    await _saveScVisitsSlice(list);
  }

  Future<void> _saveScVisitsSlice(List<HourglassScVisitSchedule> visits) =>
      _upsertSlice(
        id: sliceScVisitsId,
        category: categoryScVisits,
        title: 'Hourglass Visitas do Superintendente',
        payload: {'scVisits': visits.map((v) => v.toJson()).toList()},
      );

  Future<HourglassWorkspace> importBackupJson(
    String rawJson, {
    bool replace = false,
  }) async {
    final current = await loadWorkspace();
    var next = HourglassPortService.applyJsonImport(
      current,
      rawJson,
      replace: replace,
    );
    final isTicunaCong =
        next.congregation.number == 154484 &&
        !next.congregation.name.toLowerCase().contains('teste');
    if (isTicunaCong && !next.publications.coversSeeded) {
      final basePub = next.publications.isNotEmpty
          ? next.publications
          : HourglassPublicationsSeed.createTicunaInitialState(
              existingThumbnails: next.publications.thumbnailsBase64,
            );
      final defaultCovers =
          await HourglassPublicationCovers.loadDefaultActiveThumbnailsBase64(
            items: basePub.items,
          );
      if (defaultCovers.isNotEmpty) {
        final mergedThumbs = Map<String, String>.from(defaultCovers)
          ..addAll(next.publications.thumbnailsBase64);
        next = next.copyWith(
          publications: next.publications.copyWith(
            thumbnailsBase64: mergedThumbs,
            coversSeeded: true,
          ),
        );
      }
    }
    final hasPostJuneChannelBreakdown = next.attendance.any(
      (a) =>
          a.month.compareTo(next.rules.whatsappStartMonth) >= 0 &&
          (a.channels.hasZoomData ||
              a.channels.hasWhatsappData ||
              a.channels.hasHallData),
    );
    if (hasPostJuneChannelBreakdown) {
      next = next.copyWith(attendanceSheetSeeded: true);
    }
    await saveWorkspace(
      next,
      preserveExistingStamps: !replace,
      clearEmptyPubThumbs: replace,
    );
    return next;
  }

  static const String _syncBaselineKvKey = 'hg_sync_baseline_v1';

  Future<HourglassSyncBaseline?> readHourglassSyncBaseline() async {
    try {
      final row = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals(_syncBaselineKvKey))).getSingleOrNull();
      if (row == null || row.value.isEmpty) return null;
      return HourglassSyncBaseline.tryFromJson(jsonDecode(row.value));
    } catch (e, st) {
      AppLogger.debug('Falha ao ler baseline do Hourglass: $e', st);
      return null;
    }
  }

  Future<void> saveHourglassSyncBaseline(HourglassWorkspace ws) async {
    final baseline = HourglassSyncBaseline.fromWorkspace(ws);
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: _syncBaselineKvKey,
            value: jsonEncode(baseline.toJson()),
            updatedAt: drift.Value(DateTime.now()),
          ),
        );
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
        if (!next.rules.isDefault) 'rules': next.rules.toJson(),
        if (next.cityCensusSepOctSeeded) 'fa_city_census_sep_oct_2026_v1': true,
      },
    );
  }

  Future<void> checkoutTerritory({
    required int territoryId,
    required int userId,
    required DateTime startDate,
    DateTime? endDate,
    List<String> tags = const [],
  }) async {
    final ws = await loadWorkspace();
    final maxId = ws.territoryRecords.fold<int>(
      0,
      (prev, e) => e.id > prev ? e.id : prev,
    );
    String fmt(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final dateStr = fmt(startDate);
    final endStr = endDate != null ? fmt(endDate) : null;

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
        end: endStr,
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

  static const String _s13UndoBackupKey = 'hourglass_s13_undo_backup_v1';

  Future<void> _saveS13UndoSnapshot(
    List<HourglassTerritoryRecord> records,
  ) async {
    final payload = jsonEncode({
      'savedAt': DateTime.now().toUtc().toIso8601String(),
      'records': records.map((r) => r.toJson()).toList(),
    });
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: _s13UndoBackupKey,
            value: payload,
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
  }

  Future<bool> hasLastS13Backup() async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(_s13UndoBackupKey))).getSingleOrNull();
    return row != null && row.value.trim().isNotEmpty;
  }

  /// Apaga todos os registros S-13 salvando backup automático para desfazer.
  Future<int> clearAllTerritoryRecords() async {
    final ws = await loadWorkspace();
    final previousCount = ws.territoryRecords.length;
    await _saveS13UndoSnapshot(ws.territoryRecords);
    await _saveTerritoriesSlice(ws.copyWith(territoryRecords: const []));
    return previousCount;
  }

  /// Apaga todos os registros S-13 de UM cartão específico salvando backup automático.
  Future<int> clearTerritoryRecordsForCard(int territoryId) async {
    final ws = await loadWorkspace();
    await _saveS13UndoSnapshot(ws.territoryRecords);
    final remaining = ws.territoryRecords
        .where((r) => r.territoryId != territoryId)
        .toList();
    final removed = ws.territoryRecords.length - remaining.length;
    await _saveTerritoriesSlice(ws.copyWith(territoryRecords: remaining));
    return removed;
  }

  /// Aplica marcações S-13 importadas apenas para UM cartão (adicionando ou substituindo).
  Future<void> applyImportedRecordsForCard({
    required int territoryId,
    required List<HourglassTerritoryRecord> records,
    required bool replaceExisting,
  }) async {
    final ws = await loadWorkspace();
    await _saveS13UndoSnapshot(ws.territoryRecords);
    final baseList = replaceExisting
        ? ws.territoryRecords
              .where((r) => r.territoryId != territoryId)
              .toList()
        : List<HourglassTerritoryRecord>.from(ws.territoryRecords);
    var nextId = baseList.fold<int>(0, (m, r) => r.id > m ? r.id : m) + 1;
    final prepared = <HourglassTerritoryRecord>[
      for (final r in records)
        HourglassTerritoryRecord(
          id: nextId++,
          territoryId: territoryId,
          userId: r.userId,
          start: r.start,
          end: r.end,
          tags: r.tags,
          raw: r.raw,
        ),
    ];
    await _saveTerritoriesSlice(
      ws.copyWith(territoryRecords: [...baseList, ...prepared]),
    );
  }

  /// Substitui ou mescla registros S-13 salvando backup automático para desfazer.
  Future<void> applyImportedTerritoryRecords({
    required List<HourglassTerritoryRecord> records,
    required bool replaceExisting,
  }) async {
    final ws = await loadWorkspace();
    await _saveS13UndoSnapshot(ws.territoryRecords);
    var nextId = replaceExisting
        ? 1
        : (ws.territoryRecords.fold<int>(0, (m, r) => r.id > m ? r.id : m) + 1);
    final prepared = <HourglassTerritoryRecord>[
      for (final r in records)
        HourglassTerritoryRecord(
          id: nextId++,
          territoryId: r.territoryId,
          userId: r.userId,
          start: r.start,
          end: r.end,
          tags: r.tags,
          raw: r.raw,
        ),
    ];
    final finalList = replaceExisting
        ? prepared
        : [...ws.territoryRecords, ...prepared];
    await _saveTerritoriesSlice(ws.copyWith(territoryRecords: finalList));
  }

  /// Restaura o último snapshot S-13 salvo antes de limpar ou colar em lote.
  Future<int> restoreLastS13Backup() async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(_s13UndoBackupKey))).getSingleOrNull();
    if (row == null || row.value.trim().isEmpty) return 0;
    final decoded = jsonDecode(row.value) as Map<String, dynamic>;
    final rawList = decoded['records'] as List<dynamic>? ?? const [];
    final restored = rawList
        .whereType<Map>()
        .map(
          (m) =>
              HourglassTerritoryRecord.fromJson(Map<String, dynamic>.from(m)),
        )
        .toList();
    final ws = await loadWorkspace();
    await _saveTerritoriesSlice(ws.copyWith(territoryRecords: restored));
    return restored.length;
  }

  /// Clona um território com opções granulares (polígono, referências, endereços, tags e S-13).
  Future<HourglassTerritory> cloneTerritory({
    required int sourceTerritoryId,
    String? newNumber,
    bool clonePolygon = true,
    bool cloneAnnotations = true,
    bool cloneAddresses = true,
    bool cloneTags = true,
    bool cloneRecords = false,
  }) async {
    final ws = await loadWorkspace();
    final src = ws.territories
        .where((t) => t.id == sourceTerritoryId)
        .firstOrNull;
    if (src == null) {
      throw ArgumentError('Território #$sourceTerritoryId não encontrado.');
    }
    final nextTerrId =
        ws.territories.fold<int>(0, (m, t) => t.id > m ? t.id : m) + 1;
    final clonedNumber = (newNumber != null && newNumber.trim().isNotEmpty)
        ? newNumber.trim()
        : '${src.number}-COPIA';
    final cloned = src.copyWith(
      id: nextTerrId,
      number: clonedNumber,
      boundariesJson: clonePolygon ? src.boundariesJson : '',
      annotationsJson: cloneAnnotations ? src.annotationsJson : '',
      tagObjects: cloneTags ? List.from(src.tagObjects) : const [],
      polygonColorHex: HourglassTerritory.defaultDistinctColorHex(
        nextTerrId - 1,
      ),
    );
    final nextTerrs = [...ws.territories, cloned];
    final nextAddrs = List<HourglassTerritoryAddress>.from(
      ws.territoryAddresses,
    );
    if (cloneAddresses) {
      var nextAddrId =
          nextAddrs.fold<int>(0, (m, a) => a.id > m ? a.id : m) + 1;
      for (final a in ws.territoryAddresses.where(
        (x) => x.territoryId == sourceTerritoryId,
      )) {
        nextAddrs.add(
          HourglassTerritoryAddress(
            id: nextAddrId++,
            territoryId: nextTerrId,
            sortOrder: a.sortOrder,
            line1: a.line1,
            line2: a.line2,
            city: a.city,
            state: a.state,
            postalcode: a.postalcode,
            notes: a.notes,
            name: a.name,
            phone: a.phone,
            dnc: a.dnc,
            lang: a.lang,
            status: a.status,
            longitude: a.longitude,
            latitude: a.latitude,
            hideOnMap: a.hideOnMap,
            tagObjects: List.from(a.tagObjects),
            raw: Map<String, dynamic>.from(a.raw)
              ..remove('fa_worked_record_id')
              ..remove('fa_worked_at')
              ..remove('fa_worked_by'),
          ),
        );
      }
    }
    final nextRecs = List<HourglassTerritoryRecord>.from(ws.territoryRecords);
    if (cloneRecords) {
      var nextRecId = nextRecs.fold<int>(0, (m, r) => r.id > m ? r.id : m) + 1;
      for (final r in ws.territoryRecords.where(
        (x) => x.territoryId == sourceTerritoryId,
      )) {
        nextRecs.add(
          HourglassTerritoryRecord(
            id: nextRecId++,
            territoryId: nextTerrId,
            userId: r.userId,
            start: r.start,
            end: r.end,
            tags: List.from(r.tags),
            raw: Map<String, dynamic>.from(r.raw),
          ),
        );
      }
    }
    await _saveTerritoriesSlice(
      ws.copyWith(territories: nextTerrs, territoryRecords: nextRecs),
    );
    await _saveAddressesSlice(
      (await loadWorkspace()).copyWith(territoryAddresses: nextAddrs),
    );
    return cloned;
  }

  /// Exclui um território junto com seus endereços e registros S-13.
  Future<void> deleteTerritory(int territoryId) async {
    await bulkDeleteTerritories([territoryId]);
  }

  Future<void> bulkDeleteTerritories(List<int> territoryIds) async {
    if (territoryIds.isEmpty) return;
    final idSet = territoryIds.toSet();
    final ws = await loadWorkspace();
    await _saveS13UndoSnapshot(ws.territoryRecords);
    await _saveTerritoriesSlice(
      ws.copyWith(
        territories: ws.territories
            .where((t) => !idSet.contains(t.id))
            .toList(),
        territoryRecords: ws.territoryRecords
            .where((r) => !idSet.contains(r.territoryId))
            .toList(),
      ),
    );
    final refreshed = await loadWorkspace();
    await _saveAddressesSlice(
      refreshed.copyWith(
        territoryAddresses: refreshed.territoryAddresses
            .where((a) => !idSet.contains(a.territoryId))
            .toList(),
      ),
    );
  }

  /// Mescla territórios secundários dentro do principal (polígonos, referências, endereços, tags e S-13).
  Future<HourglassTerritory> mergeTerritories({
    required int primaryTerritoryId,
    required List<int> secondaryTerritoryIds,
  }) async {
    final secSet = secondaryTerritoryIds
        .where((id) => id != primaryTerritoryId)
        .toSet();
    if (secSet.isEmpty) {
      final ws = await loadWorkspace();
      return ws.territories.firstWhere((t) => t.id == primaryTerritoryId);
    }
    final ws = await loadWorkspace();
    await _saveS13UndoSnapshot(ws.territoryRecords);
    final primary = ws.territories.firstWhere(
      (t) => t.id == primaryTerritoryId,
    );
    final secondaries = ws.territories
        .where((t) => secSet.contains(t.id))
        .toList();

    final mergedPolys = <List<GeoPointLatLng>>[...primary.extractPolygons()];
    final mergedAnns = <HourglassMapAnnotation>[
      ...primary.extractAnnotations(),
    ];
    final tagByLower = <String, HourglassTerritoryTag>{
      for (final tg in primary.tagObjects) tg.displayName.toLowerCase(): tg,
    };
    for (final s in secondaries) {
      mergedPolys.addAll(s.extractPolygons());
      mergedAnns.addAll(s.extractAnnotations());
      for (final tg in s.tagObjects) {
        tagByLower.putIfAbsent(tg.displayName.toLowerCase(), () => tg);
      }
    }
    final updatedPrimary = primary.copyWith(
      boundariesJson: HourglassTerritory.encodeMultiPolygonJson(mergedPolys),
      annotationsJson: HourglassTerritory.encodeAnnotationsJson(mergedAnns),
      tagObjects: tagByLower.values.toList(),
    );

    final nextTerrs = [
      for (final t in ws.territories)
        if (t.id == primaryTerritoryId)
          updatedPrimary
        else if (!secSet.contains(t.id))
          t,
    ];
    final nextRecs = [
      for (final r in ws.territoryRecords)
        secSet.contains(r.territoryId)
            ? r.copyWith(territoryId: primaryTerritoryId)
            : r,
    ];
    final nextAddrs = [
      for (final a in ws.territoryAddresses)
        secSet.contains(a.territoryId)
            ? a.copyWith(territoryId: primaryTerritoryId)
            : a,
    ];
    await _saveTerritoriesSlice(
      ws.copyWith(territories: nextTerrs, territoryRecords: nextRecs),
    );
    await _saveAddressesSlice(
      (await loadWorkspace()).copyWith(territoryAddresses: nextAddrs),
    );
    return updatedPrimary;
  }

  /// Atribui cores fortemente distintas para todos os territórios (ou subset informado).
  Future<int> assignDistinctColorsToAllTerritories({
    List<int>? territoryIds,
  }) async {
    final ws = await loadWorkspace();
    final filter = territoryIds?.toSet();
    final sorted = List<HourglassTerritory>.from(ws.territories)
      ..sort((a, b) => a.number.compareTo(b.number));
    final colorById = <int, String>{};
    for (var i = 0; i < sorted.length; i++) {
      if (filter == null || filter.contains(sorted[i].id)) {
        colorById[sorted[i].id] = HourglassTerritory.defaultDistinctColorHex(i);
      }
    }
    final updated = [
      for (final t in ws.territories)
        if (colorById.containsKey(t.id))
          t.copyWith(polygonColorHex: colorById[t.id])
        else
          t,
    ];
    await _saveTerritoriesSlice(ws.copyWith(territories: updated));
    return colorById.length;
  }

  Future<void> bulkUpdateTerritoryTags({
    required List<int> territoryIds,
    String? addTag,
    String? removeTag,
  }) async {
    final idSet = territoryIds.toSet();
    final addClean = addTag?.trim() ?? '';
    final remLower = removeTag?.trim().toLowerCase() ?? '';
    if (idSet.isEmpty || (addClean.isEmpty && remLower.isEmpty)) return;
    final ws = await loadWorkspace();
    final updated = [
      for (final t in ws.territories)
        if (!idSet.contains(t.id))
          t
        else
          () {
            var tags = List<HourglassTerritoryTag>.from(t.tagObjects);
            if (remLower.isNotEmpty) {
              tags.removeWhere(
                (tg) => tg.displayName.toLowerCase() == remLower,
              );
            }
            if (addClean.isNotEmpty &&
                !tags.any(
                  (tg) =>
                      tg.displayName.toLowerCase() == addClean.toLowerCase(),
                )) {
              tags.add(HourglassTerritoryTag(name: addClean, category: 'terr'));
            }
            return t.copyWith(tagObjects: tags);
          }(),
    ];
    await _saveTerritoriesSlice(ws.copyWith(territories: updated));
  }

  Future<int> bulkReturnActiveTerritories({
    required List<int> territoryIds,
    required DateTime endDate,
  }) async {
    final idSet = territoryIds.toSet();
    final dateStr =
        '${endDate.year}-${endDate.month.toString().padLeft(2, '0')}-${endDate.day.toString().padLeft(2, '0')}';
    final ws = await loadWorkspace();
    var count = 0;
    final updated = [
      for (final r in ws.territoryRecords)
        if (idSet.contains(r.territoryId) && (r.end == null || r.end!.isEmpty))
          () {
            count++;
            return r.copyWith(end: dateStr);
          }()
        else
          r,
    ];
    if (count > 0) {
      await _saveTerritoriesSlice(ws.copyWith(territoryRecords: updated));
    }
    return count;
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

  /// Marca ou desmarca um endereço como trabalhado no ciclo S-13 atual
  /// (usado nos cartões da cidade que estão em campo para não se perder).
  Future<void> toggleAddressWorkedInCycle({
    required int addressId,
    required int? recordId,
    required bool worked,
    int? workedByPublisherId,
  }) async {
    final ws = await loadWorkspace();
    final nowIso = DateTime.now().toIso8601String();
    final updated = [
      for (final a in ws.territoryAddresses)
        if (a.id == addressId)
          a.markWorkedInCycle(
            recordId: recordId,
            worked: worked,
            isoDate: nowIso,
            workedByPublisherId: workedByPublisherId,
          )
        else
          a,
    ];
    await _saveAddressesSlice(ws.copyWith(territoryAddresses: updated));
  }

  /// Limpa ou marca todos os endereços (exceto Não Bater) de um território no ciclo S-13.
  Future<void> setAllAddressesWorkedInCycle({
    required int territoryId,
    required int? recordId,
    required bool worked,
    int? workedByPublisherId,
  }) async {
    final ws = await loadWorkspace();
    final nowIso = DateTime.now().toIso8601String();
    final updated = [
      for (final a in ws.territoryAddresses)
        if (a.territoryId == territoryId && !a.dnc)
          a.markWorkedInCycle(
            recordId: recordId,
            worked: worked,
            isoDate: nowIso,
            workedByPublisherId: workedByPublisherId,
          )
        else
          a,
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
  }) => transferManyTerritoryAddresses(
    addressIds: [addressId],
    targetTerritoryId: targetTerritoryId,
  );

  /// Transfere um ou mais endereços diretamente para outro cartão de território,
  /// preservando a ordem relativa, etiquetas, DNC, GPS e histórico de ciclos.
  Future<int> transferManyTerritoryAddresses({
    required List<int> addressIds,
    required int targetTerritoryId,
  }) async {
    if (addressIds.isEmpty) return 0;
    final idSet = addressIds.toSet();
    final ws = await loadWorkspace();
    final targetExists = ws.territories.any((t) => t.id == targetTerritoryId);
    if (!targetExists) {
      throw ArgumentError('Cartão destino #$targetTerritoryId não encontrado.');
    }

    var nextSort = ws.territoryAddresses
        .where((a) => a.territoryId == targetTerritoryId)
        .fold<int>(0, (prev, e) => e.sortOrder > prev ? e.sortOrder : prev);

    // Mantém a ordem de exibição original dos endereços transferidos.
    final toMove =
        ws.territoryAddresses
            .where(
              (a) => idSet.contains(a.id) && a.territoryId != targetTerritoryId,
            )
            .toList()
          ..sort((a, b) {
            final byOrder = a.sortOrder.compareTo(b.sortOrder);
            return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
          });

    if (toMove.isEmpty) return 0;

    final newOrderById = <int, int>{};
    for (final a in toMove) {
      nextSort++;
      newOrderById[a.id] = nextSort;
    }

    final updated = [
      for (final a in ws.territoryAddresses)
        if (newOrderById.containsKey(a.id))
          a.copyWith(
            territoryId: targetTerritoryId,
            sortOrder: newOrderById[a.id]!,
          )
        else
          a,
    ];
    await _saveAddressesSlice(ws.copyWith(territoryAddresses: updated));
    return toMove.length;
  }

  Future<void> deleteTerritoryAddress(int addressId) async {
    final ws = await loadWorkspace();
    final updated = ws.territoryAddresses
        .where((a) => a.id != addressId)
        .toList();
    await _saveAddressesSlice(ws.copyWith(territoryAddresses: updated));
  }

  /// Garante para a congregação Ticuna (`154484`) a contabilidade histórica
  /// de Setembro/2026 (+4 novos na Cidade) e Outubro/2026 (+5 novos na Cidade),
  /// preservando o total real (ex.: 123 -> base prévia 114 + 4 Set = 118 + 5 Out = 123).
  Future<bool> ensureTicunaCityCensusHistoryIfNeeded() async {
    final ws = await loadWorkspace();
    if (ws.isEmpty || ws.cityCensusSepOctSeeded) return false;
    final isTicuna =
        ws.congregation.number == 154484 &&
        !ws.congregation.name.toLowerCase().contains('teste');
    if (!isTicuna) return false;

    final terrById = {for (final t in ws.territories) t.id: t};
    final cityIndices = <int>[];
    var sepCount = 0;
    var octCount = 0;
    final distinctMonths = <String>{};

    for (var i = 0; i < ws.territoryAddresses.length; i++) {
      final a = ws.territoryAddresses[i];
      final t = terrById[a.territoryId];
      if (t == null || t.disabled || !HourglassWorkspace.isCityTerritory(t)) {
        continue;
      }
      cityIndices.add(i);
      final ym = a.addedMonthKey;
      if (ym == '2026-09') sepCount++;
      if (ym == '2026-10') octCount++;
      if (ym != null) distinctMonths.add(ym);
    }

    if (cityIndices.length < 9 ||
        sepCount > 0 ||
        octCount > 0 ||
        distinctMonths.length > 1) {
      await _saveMetaSlice(ws.copyWith(cityCensusSepOctSeeded: true));
      return false;
    }

    cityIndices.sort((ia, ib) {
      final a = ws.territoryAddresses[ia];
      final b = ws.territoryAddresses[ib];
      final tc = a.territoryId.compareTo(b.territoryId);
      return tc != 0 ? tc : a.id.compareTo(b.id);
    });

    final updated = List<HourglassTerritoryAddress>.from(ws.territoryAddresses);
    final baselineCount = cityIndices.length - 9;
    final sepDate = DateTime(2026, 9, 15, 12);
    final octDate = DateTime(2026, 10, 15, 12);

    for (var k = 0; k < cityIndices.length; k++) {
      final idx = cityIndices[k];
      final old = updated[idx];
      final nextRaw = k < baselineCount
          ? HourglassTerritoryAddress.clearAddedRaw(old.raw)
          : (k < baselineCount + 4
                ? HourglassTerritoryAddress.stampAddedRaw(old.raw, sepDate)
                : HourglassTerritoryAddress.stampAddedRaw(old.raw, octDate));
      updated[idx] = HourglassTerritoryAddress(
        id: old.id,
        territoryId: old.territoryId,
        sortOrder: old.sortOrder,
        line1: old.line1,
        line2: old.line2,
        city: old.city,
        state: old.state,
        postalcode: old.postalcode,
        notes: old.notes,
        name: old.name,
        phone: old.phone,
        lastWorked: old.lastWorked,
        lastWorkedBy: old.lastWorkedBy,
        dnc: old.dnc,
        lang: old.lang,
        status: old.status,
        longitude: old.longitude,
        latitude: old.latitude,
        hideOnMap: old.hideOnMap,
        tagObjects: old.tagObjects,
        raw: nextRaw,
      );
    }

    await db.transaction(() async {
      await _saveAddressesSlice(ws.copyWith(territoryAddresses: updated));
      await _saveMetaSlice(ws.copyWith(cityCensusSepOctSeeded: true));
    });
    return true;
  }

  Future<void> upsertPublisher(HourglassPublisher publisher) async {
    await savePublisherWithDetails(publisher: publisher);
  }

  /// Cria ou atualiza um publicador com todos os seus dados, endereço vinculado
  /// (`ws.addresses`), grupo de campo (`fsGroups`) e privilégios (`ws.privileges`).
  Future<HourglassPublisher> savePublisherWithDetails({
    required HourglassPublisher publisher,
    Map<String, dynamic>? addressInput,
    bool clearAddress = false,
    List<String>? privilegeKeys,
  }) async {
    return db.transaction(() async {
      final ws = await loadWorkspace();
      var target = publisher;
      if (target.id <= 0) {
        var maxId = 0;
        for (final p in ws.publishers) {
          if (p.id > maxId) maxId = p.id;
        }
        for (final np in ws.notPublishers) {
          if (np.id > maxId) maxId = np.id;
          if ((np.userId ?? 0) > maxId) maxId = np.userId!;
        }
        target = HourglassPublisher(
          id: maxId + 1,
          firstname: target.firstname,
          lastname: target.lastname,
          middlename: target.middlename,
          sex: target.sex,
          birth: target.birth,
          baptism: target.baptism,
          pioneerId: target.pioneerId,
          appt: target.appt,
          email: target.email,
          cellphone: target.cellphone,
          homephone: target.homephone,
          otherphone: target.otherphone,
          groupId: target.groupId,
          addressId: target.addressId,
          familyId: target.familyId,
          status: target.status,
          firstMonth: target.firstMonth,
          comments: target.comments,
          rpQuota: target.rpQuota,
          tags: target.tags,
          emergencyContacts: target.emergencyContacts,
          raw: target.raw,
        );
      }

      // 1. Atualiza ou cria endereço em ws.addresses se informado
      var nextAddresses = List<Map<String, dynamic>>.from(ws.addresses);
      var addressesChanged = false;
      if (clearAddress) {
        target = target.copyWith(clearAddressId: true);
      } else if (addressInput != null) {
        final line1 = addressInput['line1']?.toString().trim() ?? '';
        final line2 = addressInput['line2']?.toString().trim() ?? '';
        final city = addressInput['city']?.toString().trim() ?? '';
        final state = addressInput['state']?.toString().trim() ?? '';
        final postal = addressInput['postalcode']?.toString().trim() ?? '';
        final hasAnyAddr =
            line1.isNotEmpty || line2.isNotEmpty || city.isNotEmpty;
        if (hasAnyAddr) {
          final existingId = target.addressId;
          final existingIdx = existingId != null
              ? nextAddresses.indexWhere(
                  (a) => (a['id'] as num?)?.toInt() == existingId,
                )
              : -1;
          final sharedByOthers =
              existingId != null &&
              ws.publishers.any(
                (p) => p.id != target.id && p.addressId == existingId,
              );
          if (existingIdx >= 0 && !sharedByOthers) {
            final prev = Map<String, dynamic>.from(nextAddresses[existingIdx]);
            prev['line1'] = line1;
            prev['line2'] = line2.isEmpty ? null : line2;
            prev['city'] = city;
            prev['state'] = state;
            prev['postalcode'] = postal.isEmpty ? null : postal;
            nextAddresses[existingIdx] = prev;
            addressesChanged = true;
          } else {
            final maxAddrId = nextAddresses.fold<int>(
              1900000,
              (prev, a) => math.max(prev, (a['id'] as num?)?.toInt() ?? 0),
            );
            final newAddrId = maxAddrId + 1;
            nextAddresses.add({
              'id': newAddrId,
              'line1': line1,
              'line2': line2.isEmpty ? null : line2,
              'city': city,
              'state': state,
              'postalcode': postal.isEmpty ? null : postal,
              'country': 'Brasil',
            });
            target = target.copyWith(addressId: newAddrId);
            addressesChanged = true;
          }
        } else if (target.addressId != null) {
          target = target.copyWith(clearAddressId: true);
        }
      }

      // 2. Atualiza lista de publicadores
      final list = List<HourglassPublisher>.from(ws.publishers);
      final idx = list.indexWhere((p) => p.id == target.id);
      if (idx >= 0) {
        list[idx] = target;
      } else {
        list.add(target);
      }

      // 3. Sincroniza grupo de campo
      final syncedGroups = _syncMemberInGroups(
        ws.fsGroups,
        publisherId: target.id,
        targetGroupId: target.isExplicitlyUngrouped ? null : target.groupId,
      );

      // 4. Sincroniza privilégios (ws.privileges)
      Map<String, List<int>>? nextPrivs;
      if (privilegeKeys != null) {
        final desired = privilegeKeys.toSet();
        nextPrivs = {};
        final allKeys = <String>{...ws.privileges.keys, ...desired};
        for (final k in allKeys) {
          final curList = List<int>.from(ws.privileges[k] ?? const []);
          if (desired.contains(k)) {
            if (!curList.contains(target.id)) curList.add(target.id);
          } else {
            curList.removeWhere((id) => id == target.id);
          }
          nextPrivs[k] = curList;
        }
      }

      await _savePeopleSlice(ws.copyWith(publishers: list));
      if (syncedGroups != null || addressesChanged || nextPrivs != null) {
        await _saveMetaSlice(
          ws.copyWith(
            fsGroups: syncedGroups ?? ws.fsGroups,
            addresses: nextAddresses,
            privileges: nextPrivs ?? ws.privileges,
          ),
        );
      }
      return target;
    });
  }

  /// Exclui definitivamente um publicador ativo (ou desligado), limpando
  /// referências em grupos de campo e privilégios. Mantém relatórios S-21 e
  /// registros S-13 intactos para auditoria histórica (ou permite desligamento
  /// reversível via [movePublisherOut]).
  Future<void> deletePublisherPermanently(int publisherId) async {
    await db.transaction(() async {
      final ws = await loadWorkspace();
      final nextPubs = ws.publishers.where((p) => p.id != publisherId).toList();
      final nextNotPubs = ws.notPublishers
          .where((n) => n.id != publisherId && n.userId != publisherId)
          .toList();

      var metaChanged = false;
      final nextGroups = <HourglassFsGroup>[];
      for (final g in ws.fsGroups) {
        final hasMember = g.memberIds.contains(publisherId);
        final isOverseer = g.overseerId == publisherId;
        final isAssistant = g.assistantId == publisherId;
        if (hasMember || isOverseer || isAssistant) {
          metaChanged = true;
          nextGroups.add(
            g.copyWith(
              memberIds: hasMember
                  ? g.memberIds.where((id) => id != publisherId).toList()
                  : g.memberIds,
              clearOverseerId: isOverseer,
              clearAssistantId: isAssistant,
            ),
          );
        } else {
          nextGroups.add(g);
        }
      }

      final nextPrivs = <String, List<int>>{};
      ws.privileges.forEach((k, ids) {
        if (ids.contains(publisherId)) {
          metaChanged = true;
          nextPrivs[k] = ids.where((id) => id != publisherId).toList();
        } else {
          nextPrivs[k] = ids;
        }
      });

      await _savePeopleSlice(
        ws.copyWith(publishers: nextPubs, notPublishers: nextNotPubs),
      );
      if (metaChanged) {
        await _saveMetaSlice(
          ws.copyWith(fsGroups: nextGroups, privileges: nextPrivs),
        );
      }
    });
  }

  Future<void> upsertPublishers(
    List<HourglassPublisher> updatedPublishers,
  ) async {
    if (updatedPublishers.isEmpty) return;
    await db.transaction(() async {
      final ws = await loadWorkspace();
      final byId = {for (final p in updatedPublishers) p.id: p};
      final existingIds = <int>{};
      final list = <HourglassPublisher>[];
      for (final p in ws.publishers) {
        existingIds.add(p.id);
        list.add(byId[p.id] ?? p);
      }
      for (final p in updatedPublishers) {
        if (!existingIds.contains(p.id)) {
          list.add(p);
        }
      }
      var nextGroups = ws.fsGroups;
      var groupsChanged = false;
      for (final p in updatedPublishers) {
        final synced = _syncMemberInGroups(
          nextGroups,
          publisherId: p.id,
          targetGroupId: p.isExplicitlyUngrouped ? null : p.groupId,
        );
        if (synced != null) {
          nextGroups = synced;
          groupsChanged = true;
        }
      }
      await _savePeopleSlice(ws.copyWith(publishers: list));
      if (groupsChanged) {
        await _saveMetaSlice(ws.copyWith(fsGroups: nextGroups));
      }
    });
  }

  /// Atualiza o grupo de um único publicador (inclusive `groupId == null` para `"Sem grupo"`),
  /// mantendo sincronizados `publishers[*].groupId`, `fa_no_group` e `fsGroups[*].memberIds`.
  Future<void> setPublisherGroup({
    required int publisherId,
    int? groupId,
  }) async {
    await db.transaction(() async {
      final ws = await loadWorkspace();
      final nextPubs = [
        for (final p in ws.publishers)
          if (p.id == publisherId)
            groupId == null
                ? p.copyWith(clearGroupId: true)
                : p.copyWith(groupId: groupId)
          else
            p,
      ];
      final syncedGroups = _syncMemberInGroups(
        ws.resolvedFsGroups,
        publisherId: publisherId,
        targetGroupId: groupId,
      );
      await _savePeopleSlice(ws.copyWith(publishers: nextPubs));
      await _saveMetaSlice(ws.copyWith(fsGroups: syncedGroups ?? ws.fsGroups));
    });
  }

  /// Move um publicador ativo (ex.: pioneiro que se mudou) para `notPublishers`
  /// com `npreason: 'moved'`, removendo-o da lista ativa e dos grupos de campo
  /// enquanto preserva 100% do histórico de relatórios S-21, S-1 passados e S-13.
  Future<HourglassNotPublisher?> movePublisherOut({
    required int publisherId,
    String reason = 'moved',
    String? note,
  }) async {
    return db.transaction(() async {
      final ws = await loadWorkspace();
      final idx = ws.publishers.indexWhere((p) => p.id == publisherId);
      if (idx < 0) return null;
      final pub = ws.publishers[idx];
      final nextPubs = [
        for (final p in ws.publishers)
          if (p.id != publisherId) p,
      ];

      final existingNpIdx = ws.notPublishers.indexWhere(
        (n) => n.userId == pub.id || n.id == pub.id,
      );
      final maxNpId = ws.notPublishers.fold<int>(
        400000,
        (prev, n) => n.id > prev ? n.id : prev,
      );
      final nextNpId = existingNpIdx >= 0
          ? ws.notPublishers[existingNpIdx].id
          : maxNpId + 1;

      final snapshot = pub.toJson();
      final combinedComments = [
        if (pub.comments.trim().isNotEmpty) pub.comments.trim(),
        if (note != null && note.trim().isNotEmpty) note.trim(),
      ].join(' · ');

      final npRaw = Map<String, dynamic>.from(snapshot)
        ..['id'] = nextNpId
        ..['users_id'] = pub.id
        ..['npreason'] = reason
        ..['created_at'] = DateTime.now().toUtc().toIso8601String()
        ..['fa_publisher_snapshot'] = snapshot;
      if (combinedComments.isNotEmpty) {
        npRaw['comments'] = combinedComments;
      }

      final movedRecord = HourglassNotPublisher.fromJson(npRaw);
      final nextNotPubs = List<HourglassNotPublisher>.from(ws.notPublishers);
      if (existingNpIdx >= 0) {
        nextNotPubs[existingNpIdx] = movedRecord;
      } else {
        nextNotPubs.add(movedRecord);
      }

      var groupsChanged = false;
      final nextGroups = <HourglassFsGroup>[];
      for (final g in ws.fsGroups) {
        final hasMember = g.memberIds.contains(pub.id);
        final isOverseer = g.overseerId == pub.id;
        final isAssistant = g.assistantId == pub.id;
        if (hasMember || isOverseer || isAssistant) {
          groupsChanged = true;
          nextGroups.add(
            g.copyWith(
              memberIds: hasMember
                  ? g.memberIds.where((id) => id != pub.id).toList()
                  : g.memberIds,
              clearOverseerId: isOverseer,
              clearAssistantId: isAssistant,
            ),
          );
        } else {
          nextGroups.add(g);
        }
      }

      await _savePeopleSlice(
        ws.copyWith(publishers: nextPubs, notPublishers: nextNotPubs),
      );
      if (groupsChanged) {
        await _saveMetaSlice(ws.copyWith(fsGroups: nextGroups));
      }
      return movedRecord;
    });
  }

  /// Reativa um registro de `notPublishers` (ex.: mudou-se registrado por engano)
  /// de volta para `publishers`, restaurando o snapshot original e mantendo S-21/S-13.
  Future<HourglassPublisher?> reactivateMovedPublisher(
    int notPublisherIdOrUserId,
  ) async {
    return db.transaction(() async {
      final ws = await loadWorkspace();
      final npIdx = ws.notPublishers.indexWhere(
        (n) =>
            n.userId == notPublisherIdOrUserId ||
            n.id == notPublisherIdOrUserId,
      );
      if (npIdx < 0) return null;
      final np = ws.notPublishers[npIdx];
      final snap = np.raw['fa_publisher_snapshot'];
      final baseMap = snap is Map
          ? Map<String, dynamic>.from(snap)
          : Map<String, dynamic>.from(np.raw);
      baseMap['id'] = np.userId ?? (baseMap['id'] as num?)?.toInt() ?? np.id;
      baseMap.remove('npreason');
      baseMap.remove('users_id');
      baseMap.remove('fa_publisher_snapshot');

      final restored = HourglassPublisher.fromJson(baseMap);
      final nextPubs = List<HourglassPublisher>.from(ws.publishers);
      if (!nextPubs.any((p) => p.id == restored.id)) {
        nextPubs.add(restored);
      }
      final nextNotPubs = [
        for (var i = 0; i < ws.notPublishers.length; i++)
          if (i != npIdx) ws.notPublishers[i],
      ];
      await _savePeopleSlice(
        ws.copyWith(publishers: nextPubs, notPublishers: nextNotPubs),
      );
      return restored;
    });
  }

  /// Define em lote todos os membros de [groupId]; quem estava nesse grupo e foi
  /// desmarcado passa explicitamente para `"Sem grupo"` (`fa_no_group`).
  Future<void> setGroupMembers({
    required int groupId,
    required Set<int> memberIds,
  }) async {
    await db.transaction(() async {
      final ws = await loadWorkspace();
      final resolved = ws.resolvedFsGroups;
      HourglassFsGroup? targetGroup;
      for (final g in resolved) {
        if (g.id == groupId) {
          targetGroup = g;
          break;
        }
      }
      final prevMemberIds = targetGroup != null
          ? ws.membersOfGroup(targetGroup).map((m) => m.id).toSet()
          : <int>{};

      final nextPubs = <HourglassPublisher>[];
      for (final p in ws.publishers) {
        if (memberIds.contains(p.id)) {
          nextPubs.add(p.copyWith(groupId: groupId));
        } else if (prevMemberIds.contains(p.id) || p.groupId == groupId) {
          nextPubs.add(p.copyWith(clearGroupId: true));
        } else {
          nextPubs.add(p);
        }
      }

      final baseGroups = List<HourglassFsGroup>.from(ws.fsGroups);
      if (targetGroup != null &&
          !baseGroups.any((g) => g.id == targetGroup!.id)) {
        baseGroups.add(targetGroup);
      }

      final nextGroups = <HourglassFsGroup>[];
      for (final g in baseGroups) {
        if (g.id == groupId) {
          final sorted = memberIds.toList()..sort();
          nextGroups.add(g.copyWith(memberIds: sorted));
        } else {
          final filtered = g.memberIds
              .where((id) => !memberIds.contains(id))
              .toList();
          nextGroups.add(
            filtered.length == g.memberIds.length
                ? g
                : g.copyWith(memberIds: filtered),
          );
        }
      }

      await _savePeopleSlice(ws.copyWith(publishers: nextPubs));
      await _saveMetaSlice(ws.copyWith(fsGroups: nextGroups));
    });
  }

  /// Exclui um Grupo de Campo e coloca seus antigos integrantes em `"Sem grupo"` explícito
  /// para que nunca caiam acidentalmente no Grupo 1.
  Future<void> deleteFsGroup(int groupId) async {
    await db.transaction(() async {
      final ws = await loadWorkspace();
      final target = ws.resolvedFsGroups
          .where((g) => g.id == groupId)
          .firstOrNull;
      final affectedIds = target != null
          ? ws.membersOfGroup(target).map((p) => p.id).toSet()
          : <int>{};
      final nextPubs = [
        for (final p in ws.publishers)
          if (p.groupId == groupId || affectedIds.contains(p.id))
            p.copyWith(clearGroupId: true)
          else
            p,
      ];
      final nextGroups = ws.fsGroups.where((g) => g.id != groupId).toList();
      await _savePeopleSlice(ws.copyWith(publishers: nextPubs));
      await _saveMetaSlice(ws.copyWith(fsGroups: nextGroups));
    });
  }

  List<HourglassFsGroup>? _syncMemberInGroups(
    List<HourglassFsGroup> groups, {
    required int publisherId,
    required int? targetGroupId,
  }) {
    if (groups.isEmpty) return null;
    var changed = false;
    final out = <HourglassFsGroup>[];
    for (final g in groups) {
      final has = g.memberIds.contains(publisherId);
      if (targetGroupId != null && g.id == targetGroupId) {
        if (!has) {
          changed = true;
          out.add(g.copyWith(memberIds: [...g.memberIds, publisherId]));
        } else {
          out.add(g);
        }
      } else if (has) {
        changed = true;
        out.add(
          g.copyWith(
            memberIds: g.memberIds.where((id) => id != publisherId).toList(),
          ),
        );
      } else {
        out.add(g);
      }
    }
    return changed ? out : null;
  }

  Future<void> savePublicationsState(
    HourglassPublicationsState state, {
    bool saveThumbnails = false,
  }) async {
    await db.transaction(() async {
      final ws = await loadWorkspace();
      final normalized = state.copyWith(initialized: true);
      await _savePublicationsSlice(normalized);
      if (saveThumbnails) {
        await _savePubThumbsSlice(
          normalized.thumbnailsBase64,
          markCoversSeeded:
              normalized.coversSeeded || ws.publications.coversSeeded,
        );
      }
    });
  }

  Future<void> updatePublicationThumbnail({
    required String publicationId,
    required String? base64Data,
  }) async {
    final ws = await loadWorkspace();
    final nextThumbs = Map<String, String>.from(
      ws.publications.thumbnailsBase64,
    );
    if (base64Data == null || base64Data.trim().isEmpty) {
      nextThumbs.remove(publicationId);
    } else {
      nextThumbs[publicationId] = base64Data.trim();
    }
    await _savePubThumbsSlice(
      nextThumbs,
      markCoversSeeded: ws.publications.coversSeeded,
    );
  }

  Future<int> applyBuiltInDefaultCovers({
    bool overwriteExisting = false,
  }) async {
    final ws = await loadWorkspace();
    final items = ws.publications.items.isNotEmpty
        ? ws.publications.items
        : HourglassPublicationsSeed.createTicunaInitialState().items;
    final defaults =
        await HourglassPublicationCovers.loadDefaultActiveThumbnailsBase64(
          items: items,
        );
    final nextThumbs = Map<String, String>.from(
      ws.publications.thumbnailsBase64,
    );
    var applied = 0;
    defaults.forEach((pubId, b64) {
      final hasCur = (nextThumbs[pubId]?.trim() ?? '').isNotEmpty;
      if (overwriteExisting || !hasCur) {
        nextThumbs[pubId] = b64;
        applied++;
      }
    });
    await _savePubThumbsSlice(nextThumbs, markCoversSeeded: true);
    return applied;
  }

  Future<HourglassPublicationsState> seedDefaultTicunaPublications() async {
    final ws = await loadWorkspace();
    final defaultCovers =
        await HourglassPublicationCovers.loadDefaultActiveThumbnailsBase64();
    final mergedThumbs = Map<String, String>.from(defaultCovers)
      ..addAll(ws.publications.thumbnailsBase64);
    final seeded = HourglassPublicationsSeed.createTicunaInitialState(
      existingThumbnails: mergedThumbs,
    ).copyWith(coversSeeded: true);
    await savePublicationsState(seeded, saveThumbnails: true);
    return seeded;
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
    await _saveStatsSlice(
      ws.copyWith(attendance: list),
      stampAttendanceSheet: true,
    );
  }

  /// Aplica ou importa registros da planilha Google Forms (CSV) no banco de dados
  /// sem duplicar meses nem corromper histórico prévio.
  Future<int> importAttendanceSheetCsv(
    String csvContent, {
    bool overwriteExistingWeeks = false,
  }) async {
    final entries = HourglassAttendanceSheetParser.parseGoogleFormAttendanceCsv(
      csvContent,
    );
    if (entries.isEmpty) return 0;
    final ws = await loadWorkspace();
    final merged =
        HourglassAttendanceSheetParser.mergeMeetingEntriesIntoAttendance(
          current: ws.attendance,
          entries: entries,
          overwriteExistingWeeks: overwriteExistingWeeks,
        );
    await _saveStatsSlice(
      ws.copyWith(attendance: merged),
      stampAttendanceSheet: true,
    );
    return entries.length;
  }

  Future<int> applyDefaultTicunaAttendanceSheet({
    bool overwriteExistingWeeks = false,
  }) async {
    final ws = await loadWorkspace();
    final merged = HourglassAttendanceSheetParser.applyDefaultTicunaSheet(
      ws.attendance,
      publishers: ws.publishers,
      overwriteExistingWeeks: overwriteExistingWeeks,
    );
    await _saveStatsSlice(
      ws.copyWith(attendance: merged),
      stampAttendanceSheet: true,
    );
    return merged.length;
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
    final allSlicesToClear =
        await (db.select(db.knowledgeNotes)..where(
              (t) =>
                  (t.id.isIn(_allSliceIds) |
                      t.id.like('$slicePubThumbsChunkPrefix%')) &
                  t.deletedAt.isNull(),
            ))
            .get();
    await db.transaction(() async {
      for (final existing in allSlicesToClear) {
        final id = existing.id;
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
                payload: jsonEncode({
                  ...SyncTimestamp.normalizeMapDates(row.toJson()),
                  '_base': SyncTimestamp.normalizeMapDates(existing.toJson()),
                }),
                createdAt: now,
                status: const drift.Value('pending'),
              ),
            );
      }
    });
  }

  static List<HourglassPublisher> _applyDefaultTicunaPublisherTags(
    List<HourglassPublisher> list,
  ) {
    final brunaCount = list
        .where((p) => p.firstname.trim().toLowerCase() == 'bruna')
        .length;
    return [
      for (final p in list)
        () {
          final first = p.firstname.trim().toLowerCase();
          final full = p.fullName.trim().toLowerCase();
          final isTarget =
              first == 'rondenei' ||
              full.contains('rondenei') ||
              (first == 'bruna' && brunaCount == 1);
          if (!isTarget || p.extraTags.isNotEmpty) return p;
          return p.copyWith(extraTags: const ['Grupo de Construção']);
        }(),
    ];
  }

  Future<void> _savePeopleSlice(HourglassWorkspace ws) => _upsertSlice(
    id: slicePeopleId,
    category: categoryPeople,
    title: 'Hourglass Publicadores',
    payload: {
      'publishers': ws.publishers.map((p) => p.toJson()).toList(),
      'notPublishers': ws.notPublishers.map((n) => n.toJson()).toList(),
      'fa_seeded_pub_tags_v1': true,
    },
  );

  /// Atualiza ou cria um Grupo de Serviço de Campo (ex: Grupo 1, Dirigente, Ajudante e membros)
  /// preservando o payload compatível com o Hourglass no slice de metadados.
  Future<HourglassFsGroup> upsertFsGroup(HourglassFsGroup group) async {
    final ws = await loadWorkspace();
    final list = List<HourglassFsGroup>.from(ws.fsGroups);
    var target = group;
    if (target.id <= 0) {
      final maxId = ws.resolvedFsGroups.fold<int>(
        0,
        (prev, g) => g.id > prev ? g.id : prev,
      );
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
        if (!ws.rules.isDefault) 'rules': ws.rules.toJson(),
        if (ws.cityCensusSepOctSeeded) 'fa_city_census_sep_oct_2026_v1': true,
      },
    );
    return target;
  }

  Future<void> _saveMetaSlice(HourglassWorkspace ws) => _upsertSlice(
    id: sliceMetaId,
    category: categoryMeta,
    title: 'Hourglass Meta',
    payload: {
      'congregation': ws.congregation.toJson(),
      'addresses': ws.addresses,
      'fsGroups': ws.fsGroups.map((g) => g.toJson()).toList(),
      'privileges': ws.privileges,
      'userPrivileges': ws.userPrivileges,
      'lastImportedAt': ws.lastImportedAt?.toUtc().toIso8601String(),
      'lastExportedAt': ws.lastExportedAt?.toUtc().toIso8601String(),
      if (!ws.rules.isDefault) 'rules': ws.rules.toJson(),
      if (ws.cityCensusSepOctSeeded) 'fa_city_census_sep_oct_2026_v1': true,
    },
  );

  Future<void> _savePublicationsSlice(HourglassPublicationsState pub) =>
      _upsertSlice(
        id: slicePublicationsId,
        category: categoryPublications,
        title: 'Hourglass Publicações & S-28',
        payload: pub.toJson(includeThumbnails: false),
      );

  Future<void> _savePubThumbsSlice(
    Map<String, String> thumbs, {
    bool markCoversSeeded = false,
  }) async {
    final cleaned = <String, String>{};
    final keys = thumbs.keys.toList()..sort();
    for (final k in keys) {
      final v = thumbs[k]?.trim() ?? '';
      if (k.trim().isNotEmpty && v.isNotEmpty) {
        cleaned[k] = v;
      }
    }

    final chunks = <Map<String, String>>[];
    var currentChunk = <String, String>{};
    var currentChars = 64;
    for (final entry in cleaned.entries) {
      final entryChars = entry.key.length + entry.value.length + 12;
      if (currentChunk.isNotEmpty &&
          currentChars + entryChars > maxThumbSliceChars) {
        chunks.add(currentChunk);
        currentChunk = <String, String>{};
        currentChars = 64;
      }
      currentChunk[entry.key] = entry.value;
      currentChars += entryChars;
    }
    if (currentChunk.isNotEmpty || chunks.isEmpty) {
      chunks.add(currentChunk);
    }

    await _upsertSlice(
      id: slicePubThumbsId,
      category: categoryPubThumbs,
      title: 'Hourglass Miniaturas de Publicações',
      payload: {
        'thumbnailsBase64': chunks.first,
        if (markCoversSeeded) 'fa_seeded_pub_covers_v1': true,
        if (markCoversSeeded) 'fa_seeded_pub_covers_v2': true,
      },
    );

    final activeOverflowIds = <String>{};
    for (var i = 1; i < chunks.length; i++) {
      final chunkId = '$slicePubThumbsChunkPrefix${i + 1}';
      activeOverflowIds.add(chunkId);
      await _upsertSlice(
        id: chunkId,
        category: categoryPubThumbs,
        title: 'Hourglass Miniaturas (Parte ${i + 1})',
        payload: {'thumbnailsBase64': chunks[i]},
      );
    }

    final existingOverflow =
        await (db.select(db.knowledgeNotes)..where(
              (t) =>
                  t.id.like('$slicePubThumbsChunkPrefix%') &
                  t.deletedAt.isNull(),
            ))
            .get();
    final now = DateTime.now().toUtc();
    for (final oldChunk in existingOverflow) {
      if (activeOverflowIds.contains(oldChunk.id)) continue;
      final nextRev = oldChunk.revision + 1;
      await (db.update(
        db.knowledgeNotes,
      )..where((t) => t.id.equals(oldChunk.id))).write(
        KnowledgeNotesCompanion(
          deletedAt: drift.Value(now),
          updatedAt: drift.Value(now),
          revision: drift.Value(nextRev),
        ),
      );
      final updated = await (db.select(
        db.knowledgeNotes,
      )..where((t) => t.id.equals(oldChunk.id))).getSingle();
      await db
          .into(db.syncQueue)
          .insert(
            SyncQueueCompanion.insert(
              id: _uuid.v4(),
              entityType: 'knowledge_notes',
              entityId: oldChunk.id,
              operation: 'DELETE',
              payload: jsonEncode({
                ...SyncTimestamp.normalizeMapDates(updated.toJson()),
                '_base': SyncTimestamp.normalizeMapDates(oldChunk.toJson()),
              }),
              createdAt: now,
              status: const drift.Value('pending'),
            ),
          );
    }
  }

  Future<void> _saveStatsSlice(
    HourglassWorkspace ws, {
    bool stampAttendanceSheet = false,
  }) async {
    final keepStamp =
        stampAttendanceSheet ||
        ws.attendanceSheetSeeded ||
        await _hasAttendanceSheetStamp();
    await _upsertSlice(
      id: sliceStatsId,
      category: categoryStats,
      title: 'Hourglass Estatísticas',
      payload: {
        'attendance': ws.attendance.map((a) => a.toJson()).toList(),
        'attendanceGroups': ws.attendanceGroups,
        'reports': ws.reports.map((r) => r.toJson()).toList(),
        'monthlyTotals': ws.monthlyTotals.map((m) => m.toJson()).toList(),
        if (keepStamp) 'fa_attendance_sheet_v2': true,
        if (keepStamp ||
            (ws.congregation.number == 154484 && ws.attendance.isNotEmpty))
          'fa_attendance_sheet_v4': true,
      },
    );
  }

  /// Salva os polígonos de fundo (bairros/zonas) sem criar cartões extras no S-13.
  Future<void> saveBackdropPolygons(
    List<HourglassBackdropPolygon> polygons, {
    HourglassBackdropSettings? settings,
  }) async {
    final ws = await loadWorkspace();
    await _saveTerritoriesSlice(
      ws.copyWith(
        backdropPolygons: polygons,
        backdropSettings: settings ?? ws.backdropSettings,
      ),
    );
  }

  /// Atualiza as configurações globais da camada de fundo (ligar/desligar, rótulos, opacidade).
  Future<void> saveBackdropSettings(HourglassBackdropSettings settings) async {
    final ws = await loadWorkspace();
    await _saveTerritoriesSlice(ws.copyWith(backdropSettings: settings));
  }

  /// Remove todos os polígonos de fundo cadastrados.
  Future<void> clearBackdropPolygons() async {
    final ws = await loadWorkspace();
    await _saveTerritoriesSlice(ws.copyWith(backdropPolygons: const []));
  }

  Future<void> _saveTerritoriesSlice(HourglassWorkspace ws) => _upsertSlice(
    id: sliceTerritoriesId,
    category: categoryTerritories,
    title: 'Hourglass Territórios & S-13',
    payload: {
      'territories': ws.territories.map((t) => t.toJson()).toList(),
      'territoryRecords': ws.territoryRecords.map((r) => r.toJson()).toList(),
      if (ws.backdropPolygons.isNotEmpty)
        'fa_backdrop_polygons': ws.backdropPolygons
            .map((b) => b.toJson())
            .toList(),
      'fa_backdrop_settings': ws.backdropSettings.toJson(),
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
            payload: jsonEncode({
              ...SyncTimestamp.normalizeMapDates(updated.toJson()),
              '_base': SyncTimestamp.normalizeMapDates(existing.toJson()),
            }),
            createdAt: now,
            status: const drift.Value('pending'),
          ),
        );
  }
}
