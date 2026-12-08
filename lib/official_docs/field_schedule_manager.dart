import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';

import '../appointments/brazil_holidays.dart';
import '../appointments/ministry_schedule_policy.dart';
import '../core/app_logger.dart';
import '../core/sync_timestamp.dart';
import '../database/app_database.dart';
import '../hourglass/hourglass_models.dart';
import 'field_schedule_models.dart';
import 'field_schedule_presets.dart';

class FieldScheduleTemplateBundle {
  final List<FieldScheduleTemplateSlot> slots;
  final List<FieldRegionStyle> regions;
  final String eyebrow;
  final String congregationSubtitle;
  final List<String> weekHeaders;

  const FieldScheduleTemplateBundle({
    required this.slots,
    required this.regions,
    required this.eyebrow,
    required this.congregationSubtitle,
    required this.weekHeaders,
  });

  factory FieldScheduleTemplateBundle.defaults() => FieldScheduleTemplateBundle(
    slots: FieldSchedulePresets.createDefaultWeeklySlots(),
    regions: FieldSchedulePresets.defaultRegions,
    eyebrow: FieldSchedulePresets.defaultEyebrow,
    congregationSubtitle: FieldSchedulePresets.defaultCongregationSubtitle,
    weekHeaders: FieldSchedulePresets.defaultWeekHeaders,
  );

  factory FieldScheduleTemplateBundle.fromJson(Map<String, dynamic> json) {
    final rawSlots = (json['slots'] as List?)
        ?.whereType<Map>()
        .map(
          (e) =>
              FieldScheduleTemplateSlot.fromJson(Map<String, dynamic>.from(e)),
        )
        .toList();
    final rawRegions = (json['regions'] as List?)
        ?.whereType<Map>()
        .map((e) => FieldRegionStyle.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final rawWeeks = (json['weekHeaders'] as List?)
        ?.map((e) => e.toString())
        .toList();

    return FieldScheduleTemplateBundle(
      slots: (rawSlots != null && rawSlots.isNotEmpty)
          ? rawSlots
          : FieldSchedulePresets.createDefaultWeeklySlots(),
      regions: (rawRegions != null && rawRegions.isNotEmpty)
          ? rawRegions
          : FieldSchedulePresets.defaultRegions,
      eyebrow: json['eyebrow']?.toString().trim().isNotEmpty == true
          ? json['eyebrow'].toString()
          : FieldSchedulePresets.defaultEyebrow,
      congregationSubtitle:
          json['congregationSubtitle']?.toString().trim().isNotEmpty == true
          ? json['congregationSubtitle'].toString()
          : FieldSchedulePresets.defaultCongregationSubtitle,
      weekHeaders: (rawWeeks != null && rawWeeks.isNotEmpty)
          ? rawWeeks
          : FieldSchedulePresets.defaultWeekHeaders,
    );
  }

  Map<String, dynamic> toJson() => {
    'slots': slots.map((s) => s.toJson()).toList(),
    'regions': regions.map((r) => r.toJson()).toList(),
    'eyebrow': eyebrow,
    'congregationSubtitle': congregationSubtitle,
    'weekHeaders': weekHeaders,
  };

  FieldScheduleTemplateBundle copyWith({
    List<FieldScheduleTemplateSlot>? slots,
    List<FieldRegionStyle>? regions,
    String? eyebrow,
    String? congregationSubtitle,
    List<String>? weekHeaders,
  }) {
    return FieldScheduleTemplateBundle(
      slots: slots ?? this.slots,
      regions: regions ?? this.regions,
      eyebrow: eyebrow ?? this.eyebrow,
      congregationSubtitle: congregationSubtitle ?? this.congregationSubtitle,
      weekHeaders: weekHeaders ?? this.weekHeaders,
    );
  }
}

/// Gerenciador Offline-First + E2EE de Programações Mensais de Campo e Cadastro Compacto de Territórios.
class FieldScheduleManager {
  static const String categorySchedule = 'official_field_schedule';
  static const String categoryWeeklyTemplate = 'official_field_schedule_tpl';
  static const String categoryTerritoryRegistry =
      'official_field_territory_reg';

  static const String _templateFixedId = 'official-field-schedule-template-v1';
  static const String _territoryFixedId =
      'official-field-territory-registry-v1';

  final AppDatabase db;
  final Uuid _uuid = const Uuid();

  FieldScheduleManager({required this.db});

  // ===========================================================================
  // MODELO SEMANAL RECORRENTE
  // ===========================================================================

  Future<FieldScheduleTemplateBundle> loadWeeklyTemplate() async {
    final row =
        await (db.select(db.knowledgeNotes)..where(
              (t) => t.id.equals(_templateFixedId) & t.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    if (row == null || row.content.trim().isEmpty) {
      return FieldScheduleTemplateBundle.defaults();
    }
    try {
      final map = jsonDecode(row.content);
      if (map is Map) {
        return FieldScheduleTemplateBundle.fromJson(
          Map<String, dynamic>.from(map),
        );
      }
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao carregar modelo semanal recorrente de campo',
        e,
        st,
      );
    }
    return FieldScheduleTemplateBundle.defaults();
  }

  Future<void> saveWeeklyTemplate(FieldScheduleTemplateBundle bundle) async {
    await _upsertNote(
      id: _templateFixedId,
      title: 'Modelo Semanal de Campo',
      content: jsonEncode(bundle.toJson()),
      category: categoryWeeklyTemplate,
      tags: '["official-field-template"]',
    );
  }

  // ===========================================================================
  // PEQUENO CADASTRO DE TERRITÓRIOS (+ FUSÃO COM HOURGLASS)
  // ===========================================================================

  Future<List<CompactTerritoryItem>> loadCompactTerritories({
    HourglassWorkspace? hourglassWorkspace,
  }) async {
    final row =
        await (db.select(db.knowledgeNotes)..where(
              (t) => t.id.equals(_territoryFixedId) & t.deletedAt.isNull(),
            ))
            .getSingleOrNull();

    List<CompactTerritoryItem> localList;
    if (row == null || row.content.trim().isEmpty) {
      localList = FieldSchedulePresets.createDefaultCompactTerritories();
    } else {
      try {
        final decoded = jsonDecode(row.content);
        if (decoded is List) {
          localList = decoded
              .whereType<Map>()
              .map(
                (e) =>
                    CompactTerritoryItem.fromJson(Map<String, dynamic>.from(e)),
              )
              .toList();
        } else {
          localList = FieldSchedulePresets.createDefaultCompactTerritories();
        }
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao ler cadastro compacto de territórios',
          e,
          st,
        );
        localList = FieldSchedulePresets.createDefaultCompactTerritories();
      }
    }

    if (hourglassWorkspace == null || hourglassWorkspace.territories.isEmpty) {
      return localList;
    }

    // Mescla territórios importados do Hourglass sem sobrescrever personalizações locais de saída/região
    final healthMap = {
      for (final h in hourglassWorkspace.buildTerritoryHealthList())
        h.territory.id: h,
    };
    final byCodeLower = <String, CompactTerritoryItem>{
      for (final item in localList) item.code.trim().toLowerCase(): item,
    };

    for (final ht in hourglassWorkspace.territories) {
      final codeKey = ht.number.trim().toLowerCase();
      if (codeKey.isEmpty) continue;
      final health = healthMap[ht.id];
      final lastIso = health?.lastWorkedDate != null
          ? '${health!.lastWorkedDate!.year}-${health.lastWorkedDate!.month.toString().padLeft(2, '0')}-${health.lastWorkedDate!.day.toString().padLeft(2, '0')}'
          : null;
      final inferredRegion = ht.locality.toLowerCase().contains('bet')
          ? 'betania'
          : (ht.locality.toLowerCase().contains('lago')
                ? 'lago_grande'
                : 'cidade');

      final existing = byCodeLower[codeKey];
      if (existing != null) {
        byCodeLower[codeKey] = existing.copyWith(
          locality: existing.locality.isEmpty ? ht.locality : existing.locality,
          lastWorkedIso: lastIso ?? existing.lastWorkedIso,
          archived: existing.archived || ht.disabled,
          hourglassTerritoryId: ht.id,
        );
      } else {
        byCodeLower[codeKey] = CompactTerritoryItem(
          id: 'hg-ter-${ht.id}',
          code: ht.number,
          locality: ht.locality,
          regionId: inferredRegion,
          notes: ht.notes,
          lastWorkedIso: lastIso,
          archived: ht.disabled,
          hourglassTerritoryId: ht.id,
        );
      }
    }

    final merged = byCodeLower.values.toList()
      ..sort((a, b) => a.code.compareTo(b.code));
    return merged;
  }

  Future<void> saveCompactTerritories(List<CompactTerritoryItem> list) async {
    await _upsertNote(
      id: _territoryFixedId,
      title: 'Cadastro Compacto de Territórios',
      content: jsonEncode(list.map((e) => e.toJson()).toList()),
      category: categoryTerritoryRegistry,
      tags: '["official-field-territories"]',
    );
  }

  Future<void> upsertCompactTerritory(CompactTerritoryItem item) async {
    final current = await loadCompactTerritories();
    final idx = current.indexWhere((t) => t.id == item.id);
    final updated = List<CompactTerritoryItem>.from(current);
    if (idx >= 0) {
      updated[idx] = item;
    } else {
      updated.add(item);
    }
    await saveCompactTerritories(updated);
  }

  Future<void> deleteCompactTerritory(String id) async {
    final current = await loadCompactTerritories();
    final updated = current.where((t) => t.id != id).toList();
    await saveCompactTerritories(updated);
  }

  // ===========================================================================
  // PROGRAMAÇÕES MENSAIS DE CAMPO (CRUD + GERAÇÃO AUTOMÁTICA)
  // ===========================================================================

  Stream<List<FieldScheduleDocument>> watchSchedules() {
    return (db.select(db.knowledgeNotes)
          ..where(
            (t) => t.category.equals(categorySchedule) & t.deletedAt.isNull(),
          )
          ..orderBy([
            (t) => drift.OrderingTerm(
              expression: t.updatedAt,
              mode: drift.OrderingMode.desc,
            ),
          ]))
        .watch()
        .map((rows) {
          final list = <FieldScheduleDocument>[];
          for (final r in rows) {
            final parsed = _parseScheduleRow(r);
            if (parsed != null) list.add(parsed);
          }
          list.sort((a, b) {
            final ym = (b.year * 100 + b.month).compareTo(
              a.year * 100 + a.month,
            );
            return ym != 0 ? ym : b.updatedAt.compareTo(a.updatedAt);
          });
          return list;
        });
  }

  FieldScheduleDocument? _parseScheduleRow(KnowledgeNoteEntry row) {
    try {
      final map = jsonDecode(row.content);
      if (map is Map) {
        return FieldScheduleDocument.fromJson(Map<String, dynamic>.from(map));
      }
    } catch (e, st) {
      AppLogger.warning(
        'Erro ao decodificar Programação de Campo (${row.id})',
        e,
        st,
      );
    }
    return null;
  }

  Future<void> saveSchedule(FieldScheduleDocument schedule) async {
    final stamped = schedule.copyWith(updatedAt: DateTime.now());
    await _upsertNote(
      id: stamped.id,
      title: stamped.title,
      content: stamped.encodeContentJson(),
      category: categorySchedule,
      tags: '["official-field-schedule"]',
    );
  }

  Future<void> deleteSchedule(String id) async {
    final existing = await (db.select(
      db.knowledgeNotes,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (existing == null) return;
    final now = DateTime.now().toUtc();
    await db.transaction(() async {
      await (db.update(db.knowledgeNotes)..where((t) => t.id.equals(id))).write(
        KnowledgeNotesCompanion(
          deletedAt: drift.Value(now),
          updatedAt: drift.Value(now),
          revision: drift.Value(existing.revision + 1),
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
              operation: 'DELETE',
              payload: jsonEncode({
                ...SyncTimestamp.normalizeMapDates(updated.toJson()),
                '_base': SyncTimestamp.normalizeMapDates(existing.toJson()),
              }),
              createdAt: now,
              status: const drift.Value('pending'),
            ),
          );
    });
  }

  /// Gera automaticamente todas as saídas de campo do mês a partir do Modelo Semanal,
  /// detectando feriados nacionais e eventos oficiais da Agenda (ex: Visita do Viajante, Assembleia)
  /// e sugerindo opcionalmente territórios menos trabalhados no Hourglass.
  Future<FieldScheduleDocument> generateMonthSchedule({
    required int year,
    required int month,
    String styleId = 'ticuna_official',
    HourglassWorkspace? hourglassWorkspace,
    List<AppointmentEntry> agendaAppointments = const [],
    bool markHolidays = true,
    bool suggestIdleTerritories = false,
    String? customTitle,
    String? customCongregationSubtitle,
  }) async {
    final bundle = await loadWeeklyTemplate();
    final holidays = markHolidays
        ? BrazilHolidays.forYear(year)
              .where((h) => h.date.year == year && h.date.month == month)
              .toList()
        : const <HolidayItem>[];

    final daysInMonth = DateTime(year, month + 1, 0).day;
    final idleRotation = suggestIdleTerritories && hourglassWorkspace != null
        ? hourglassWorkspace
              .suggestedTerritoriesForSchedule(limit: 40)
              .map((h) => h.territory)
              .toList()
        : const <HourglassTerritory>[];
    var idleCursor = 0;

    final entries = <FieldScheduleEntry>[];
    for (var day = 1; day <= daysInMonth; day++) {
      final date = DateTime(year, month, day);
      final dayIso =
          '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

      final matchingSlots =
          bundle.slots
              .where((s) => s.isActive && s.weekday == date.weekday)
              .toList()
            ..sort((a, b) => a.time.compareTo(b.time));
      if (matchingSlots.isEmpty) continue;

      final dayHoliday = holidays
          .where((h) => h.date.day == day && h.date.month == month)
          .firstOrNull;

      final officialEvent = agendaAppointments.where((a) {
        if (!MinistrySchedulePolicy.isOfficialBanner(a)) return false;
        return MinistrySchedulePolicy.spansDay(a, date);
      }).firstOrNull;

      final specialLabel = dayHoliday != null
          ? 'Feriado · ${dayHoliday.name}'
          : (officialEvent != null ? officialEvent.title : '');
      final isSpecialDay = specialLabel.isNotEmpty;

      for (final slot in matchingSlots) {
        final region = FieldSchedulePresets.resolveRegion(
          bundle.regions,
          slot.regionId,
        );
        var territory = slot.defaultTerritory;
        if (suggestIdleTerritories &&
            idleRotation.isNotEmpty &&
            slot.activityPt.toLowerCase().contains('casa em casa')) {
          final isBetania = slot.regionId == 'betania';
          final candidates = idleRotation.where((t) {
            final loc = t.locality.toLowerCase();
            return isBetania ? loc.contains('bet') : !loc.contains('bet');
          }).toList();
          final source = candidates.isNotEmpty ? candidates : idleRotation;
          territory = source[idleCursor % source.length].number;
          idleCursor++;
        }

        entries.add(
          FieldScheduleEntry(
            id: _uuid.v4(),
            dateIso: dayIso,
            dayLabel: FieldSchedulePresets.formatDayLabel(date),
            subLabel: isSpecialDay ? specialLabel : '',
            time: slot.time,
            regionId: region.id,
            regionName: region.name,
            regionColorHex: region.colorHex,
            activityPt: slot.activityPt,
            activityTicuna: slot.activityTicuna,
            locationPt: slot.locationPt,
            locationTicuna: slot.locationTicuna,
            conductor: slot.conductor,
            territory: territory,
            note: slot.note,
            highlightBadge: dayHoliday != null ? 'Feriado' : '',
            isHolidayOrSpecial: isSpecialDay,
          ),
        );
      }
    }

    final now = DateTime.now();
    final monthName =
        FieldSchedulePresets.ticunaMonths[(month - 1).clamp(0, 11)];
    final doc = FieldScheduleDocument(
      id: _uuid.v4(),
      title: customTitle?.trim().isNotEmpty == true
          ? customTitle!.trim()
          : 'Programação de Campo · $monthName $year',
      eyebrow: bundle.eyebrow,
      mainHeading: FieldSchedulePresets.defaultMainHeadingForMonth(month, year),
      congregationSubtitle:
          customCongregationSubtitle?.trim().isNotEmpty == true
          ? customCongregationSubtitle!.trim()
          : (hourglassWorkspace?.congregation.name.trim().isNotEmpty == true
                ? hourglassWorkspace!.congregation.name
                : bundle.congregationSubtitle),
      year: year,
      month: month,
      styleId: styleId,
      regions: bundle.regions,
      entries: entries,
      weekHeaders: bundle.weekHeaders,
      createdAt: now,
      updatedAt: now,
    );

    await saveSchedule(doc);
    return doc;
  }

  /// Clona uma programação existente para um mês/ano futuro ajustando datas semana a semana.
  Future<FieldScheduleDocument> duplicateToMonth(
    FieldScheduleDocument source, {
    required int targetYear,
    required int targetMonth,
    List<AppointmentEntry> agendaAppointments = const [],
  }) async {
    final holidays = BrazilHolidays.forYear(targetYear)
        .where((h) => h.date.year == targetYear && h.date.month == targetMonth)
        .toList();

    // Indexa saídas originais por (weekday, n-ésima ocorrência no mês)
    final byWeekdayAndOccurrence = <int, Map<int, List<FieldScheduleEntry>>>{};
    final dateOccurrenceCache = <String, int>{};

    for (final entry in source.entries) {
      final dt = entry.parsedDate;
      if (dt == null) continue;
      final occ = dateOccurrenceCache.putIfAbsent(
        entry.dateIso,
        () => ((dt.day - 1) ~/ 7) + 1,
      );
      byWeekdayAndOccurrence
          .putIfAbsent(dt.weekday, () => {})
          .putIfAbsent(occ, () => [])
          .add(entry);
    }

    final daysInTarget = DateTime(targetYear, targetMonth + 1, 0).day;
    final newEntries = <FieldScheduleEntry>[];

    for (var day = 1; day <= daysInTarget; day++) {
      final dt = DateTime(targetYear, targetMonth, day);
      final occ = ((day - 1) ~/ 7) + 1;
      final weekdayMap = byWeekdayAndOccurrence[dt.weekday];
      if (weekdayMap == null || weekdayMap.isEmpty) continue;

      final matched = weekdayMap[occ] ?? weekdayMap.values.first;
      final dayIso =
          '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

      final dayHoliday = holidays
          .where((h) => h.date.day == day && h.date.month == targetMonth)
          .firstOrNull;
      final officialEvent = agendaAppointments.where((a) {
        if (!MinistrySchedulePolicy.isOfficialBanner(a)) return false;
        return MinistrySchedulePolicy.spansDay(a, dt);
      }).firstOrNull;
      final specialLabel = dayHoliday != null
          ? 'Feriado · ${dayHoliday.name}'
          : (officialEvent != null ? officialEvent.title : '');

      for (final e in matched) {
        newEntries.add(
          e.copyWith(
            id: _uuid.v4(),
            dateIso: dayIso,
            dayLabel: FieldSchedulePresets.formatDayLabel(dt),
            subLabel: specialLabel,
            highlightBadge: dayHoliday != null ? 'Feriado' : '',
            isHolidayOrSpecial: specialLabel.isNotEmpty,
          ),
        );
      }
    }

    final now = DateTime.now();
    final monthName =
        FieldSchedulePresets.ticunaMonths[(targetMonth - 1).clamp(0, 11)];
    final cloned = source.copyWith(
      id: _uuid.v4(),
      title: 'Programação de Campo · $monthName $targetYear',
      mainHeading: FieldSchedulePresets.defaultMainHeadingForMonth(
        targetMonth,
        targetYear,
      ),
      year: targetYear,
      month: targetMonth,
      entries: newEntries,
      createdAt: now,
      updatedAt: now,
    );
    await saveSchedule(cloned);
    return cloned;
  }

  Future<void> _upsertNote({
    required String id,
    required String title,
    required String content,
    required String category,
    required String tags,
  }) async {
    final now = DateTime.now().toUtc();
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
              content: content,
              category: drift.Value(category),
              tags: drift.Value(tags),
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
        content: drift.Value(content),
        category: drift.Value(category),
        tags: drift.Value(tags),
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
