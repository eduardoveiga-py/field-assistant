import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';

import '../appointments/brazil_holidays.dart';
import '../appointments/ministry_schedule_policy.dart';
import '../core/app_logger.dart';
import '../core/sync_timestamp.dart';
import '../database/app_database.dart';
import '../hourglass/hourglass_models.dart';
import '../hourglass/hourglass_repository.dart';
import '../hourglass/hourglass_sc_visit_models.dart';
import '../ticuna/ticuna_unicode_helper.dart';
import 'field_schedule_models.dart';
import 'field_schedule_presets.dart';
import 'field_schedule_template_models.dart';

class FieldScheduleTemplateBundle {
  final List<FieldScheduleTemplateSlot> slots;
  final List<FieldRegionStyle> regions;
  final String eyebrow;
  final String congregationSubtitle;
  final List<String> weekHeaders;
  final FieldScheduleGenerationRules rules;

  const FieldScheduleTemplateBundle({
    required this.slots,
    required this.regions,
    required this.eyebrow,
    required this.congregationSubtitle,
    required this.weekHeaders,
    this.rules = const FieldScheduleGenerationRules(),
  });

  factory FieldScheduleTemplateBundle.defaults() => FieldScheduleTemplateBundle(
    slots: FieldSchedulePresets.createDefaultWeeklySlots(),
    regions: FieldSchedulePresets.defaultRegions,
    eyebrow: FieldSchedulePresets.defaultEyebrow,
    congregationSubtitle: FieldSchedulePresets.defaultCongregationSubtitle,
    weekHeaders: FieldSchedulePresets.defaultWeekHeaders,
    rules: FieldSchedulePresets.createDefaultGenerationRules(),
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
    final rawRules = json['rules'];
    final parsedRules = rawRules is Map
        ? FieldScheduleGenerationRules.fromJson(
            Map<String, dynamic>.from(rawRules),
          )
        : FieldSchedulePresets.createDefaultGenerationRules();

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
      rules: parsedRules,
    );
  }

  Map<String, dynamic> toJson() => {
    'slots': slots.map((s) => s.toJson()).toList(),
    'regions': regions.map((r) => r.toJson()).toList(),
    'eyebrow': eyebrow,
    'congregationSubtitle': congregationSubtitle,
    'weekHeaders': weekHeaders,
    'rules': rules.toJson(),
  };

  FieldScheduleTemplateBundle copyWith({
    List<FieldScheduleTemplateSlot>? slots,
    List<FieldRegionStyle>? regions,
    String? eyebrow,
    String? congregationSubtitle,
    List<String>? weekHeaders,
    FieldScheduleGenerationRules? rules,
  }) {
    return FieldScheduleTemplateBundle(
      slots: slots ?? this.slots,
      regions: regions ?? this.regions,
      eyebrow: eyebrow ?? this.eyebrow,
      congregationSubtitle: congregationSubtitle ?? this.congregationSubtitle,
      weekHeaders: weekHeaders ?? this.weekHeaders,
      rules: rules ?? this.rules,
    );
  }
}

class _TerritoryPick {
  final String code;
  final String meetingPointPt;
  final String meetingPointTicuna;

  const _TerritoryPick({
    required this.code,
    this.meetingPointPt = '',
    this.meetingPointTicuna = '',
  });
}

/// Gerenciador Offline-First + E2EE de Programações Mensais de Campo e Cadastro Compacto de Territórios.
class FieldScheduleManager {
  static const String categorySchedule = 'official_field_schedule';
  static const String categoryWeeklyTemplate = 'official_field_schedule_tpl';
  static const String categoryTerritoryRegistry =
      'official_field_territory_reg';
  static const String categoryCustomPdfTemplate = 'official_field_pdf_template';

  static const String _templateFixedId = 'official-field-schedule-template-v1';
  static const String _territoryFixedId =
      'official-field-territory-registry-v1';

  final AppDatabase db;
  final Uuid _uuid = const Uuid();

  FieldScheduleManager({required this.db});

  // ===========================================================================
  // MODELO SEMANAL RECORRENTE & REGRAS DE GERAÇÃO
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

    // Mescla territórios importados do Hourglass trazendo locais de saída PT/Ticuna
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
      final inferredRegion = _inferRegionIdForTerritory(ht);

      final existing = byCodeLower[codeKey];
      if (existing != null) {
        byCodeLower[codeKey] = existing.copyWith(
          locality: existing.locality.isEmpty ? ht.locality : existing.locality,
          defaultDepartureLocation: ht.meetingPointPt.trim().isNotEmpty
              ? ht.meetingPointPt.trim()
              : existing.defaultDepartureLocation,
          defaultDepartureLocationTicuna:
              ht.meetingPointTicuna.trim().isNotEmpty
              ? ht.meetingPointTicuna.trim()
              : existing.defaultDepartureLocationTicuna,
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
          defaultDepartureLocation: ht.meetingPointPt.trim(),
          defaultDepartureLocationTicuna: ht.meetingPointTicuna.trim(),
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

  static String _inferRegionIdForTerritory(
    HourglassTerritory ht, {
    String? compactHintRegionId,
  }) {
    final explicit =
        '${ht.locality} ${ht.primaryRegionTagName} ${ht.tags.join(' ')}'
            .toLowerCase();
    if (explicit.contains('bet')) return 'betania';
    if (explicit.contains('lago')) return 'lago_grande';
    if (explicit.contains('cid') || explicit.contains('sede')) return 'cidade';

    final meeting = '${ht.meetingPointPt} ${ht.meetingPointTicuna} ${ht.notes}'
        .toLowerCase();
    if (meeting.contains('betânia') ||
        meeting.contains('betania') ||
        meeting.contains('eduardo') ||
        meeting.contains('marna')) {
      return 'betania';
    }
    if (meeting.contains('lago grande') || meeting.contains('rodrigo')) {
      return 'lago_grande';
    }

    if (compactHintRegionId != null && compactHintRegionId.trim().isNotEmpty) {
      return compactHintRegionId;
    }

    final code = ht.number.trim().toUpperCase();
    if (RegExp(r'^B\d').hasMatch(code)) return 'betania';
    if (code.startsWith('LG')) return 'lago_grande';
    return 'cidade';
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

  Future<void> deleteSchedule(String id) => _softDeleteKnowledgeNote(id);

  // ===========================================================================
  // MODELOS CUSTOMIZADOS DE PDF (IMPORTAÇÃO / EXPORTAÇÃO / EDIÇÃO VISUAL)
  // ===========================================================================

  Stream<List<FieldSchedulePdfTemplate>> watchCustomPdfTemplates() {
    return (db.select(db.knowledgeNotes)
          ..where(
            (t) =>
                t.category.equals(categoryCustomPdfTemplate) &
                t.deletedAt.isNull(),
          )
          ..orderBy([
            (t) => drift.OrderingTerm(
              expression: t.updatedAt,
              mode: drift.OrderingMode.desc,
            ),
          ]))
        .watch()
        .map((rows) {
          final list = <FieldSchedulePdfTemplate>[];
          for (final r in rows) {
            final parsed = _parseCustomTemplateRow(r);
            if (parsed != null) list.add(parsed);
          }
          return list;
        });
  }

  Future<List<FieldSchedulePdfTemplate>> loadCustomPdfTemplates() async {
    final rows =
        await (db.select(db.knowledgeNotes)
              ..where(
                (t) =>
                    t.category.equals(categoryCustomPdfTemplate) &
                    t.deletedAt.isNull(),
              )
              ..orderBy([
                (t) => drift.OrderingTerm(
                  expression: t.updatedAt,
                  mode: drift.OrderingMode.desc,
                ),
              ]))
            .get();
    final list = <FieldSchedulePdfTemplate>[];
    for (final r in rows) {
      final parsed = _parseCustomTemplateRow(r);
      if (parsed != null) list.add(parsed);
    }
    return list;
  }

  FieldSchedulePdfTemplate? _parseCustomTemplateRow(KnowledgeNoteEntry row) {
    try {
      final decoded = jsonDecode(row.content);
      if (decoded is Map) {
        return FieldSchedulePdfTemplate.fromJson(
          Map<String, dynamic>.from(decoded),
        ).copyWith(id: row.id, isBuiltIn: false);
      }
    } catch (e, st) {
      AppLogger.warning(
        'Erro ao decodificar modelo customizado (${row.id})',
        e,
        st,
      );
    }
    return null;
  }

  Future<FieldSchedulePdfTemplate> saveCustomPdfTemplate(
    FieldSchedulePdfTemplate template,
  ) async {
    final builtInIds = FieldSchedulePdfStyle.values.map((s) => s.id).toSet();
    final cleanId = template.id.trim();
    final safeId = (cleanId.isEmpty || builtInIds.contains(cleanId))
        ? 'custom_${_uuid.v4().substring(0, 8)}'
        : cleanId;
    final cleanName = template.name.trim().isEmpty
        ? 'Modelo Customizado'
        : template.name.trim();
    final normalized = template.copyWith(
      id: safeId,
      name: cleanName,
      isBuiltIn: false,
    );
    await _upsertNote(
      id: normalized.id,
      title: normalized.name,
      content: normalized.toPrettyJson(),
      category: categoryCustomPdfTemplate,
      tags: '["official-field-pdf-template"]',
    );
    return normalized;
  }

  Future<void> deleteCustomPdfTemplate(String id) =>
      _softDeleteKnowledgeNote(id);

  Future<void> _softDeleteKnowledgeNote(String id) async {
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

  /// Gera automaticamente todas as saídas de campo do mês aplicando todas as regras
  /// configuradas (quintas TPL, sub-partes Sexta 17:15, repetição Sexta<->Sáb/Dom,
  /// rodízio Sábado Danilo/João + Eduardo, alternância Domingos Betânia `Todos Juntos`
  /// com superintendentes de grupo, semana diferenciada e Visita do SC do Hourglass).
  Future<FieldScheduleDocument> generateMonthSchedule({
    required int year,
    required int month,
    String styleId = 'ticuna_official_a4',
    HourglassWorkspace? hourglassWorkspace,
    List<AppointmentEntry> agendaAppointments = const [],
    bool markHolidays = true,
    bool suggestIdleTerritories = false,
    String? customTitle,
    String? customCongregationSubtitle,
    FieldScheduleTemplateBundle? overrideBundle,
  }) async {
    if (hourglassWorkspace == null) {
      try {
        hourglassWorkspace = await HourglassRepository(db: db).loadWorkspace();
      } catch (e, st) {
        AppLogger.warning(
          'Não foi possível carregar HourglassWorkspace para geração da programação',
          e,
          st,
        );
      }
    }
    final bundle = overrideBundle ?? await loadWeeklyTemplate();
    final rules = bundle.rules;
    final holidays = markHolidays
        ? BrazilHolidays.forYear(year)
              .where((h) => h.date.year == year && h.date.month == month)
              .toList()
        : const <HolidayItem>[];

    final daysInMonth = DateTime(year, month + 1, 0).day;
    final thursdays = <int>[
      for (var d = 1; d <= daysInMonth; d++)
        if (DateTime(year, month, d).weekday == DateTime.thursday) d,
    ];
    final firstThursday = thursdays.isNotEmpty ? thursdays.first : -1;
    final lastThursday = thursdays.isNotEmpty ? thursdays.last : -1;

    final compactList = await loadCompactTerritories(
      hourglassWorkspace: hourglassWorkspace,
    );
    final compactByCode = <String, CompactTerritoryItem>{
      for (final c in compactList) c.code.trim().toUpperCase(): c,
    };

    // Identifica territórios já utilizados na programação do mês anterior para evitar repetições
    final existingScheduleRows =
        await (db.select(db.knowledgeNotes)..where(
              (t) => t.category.equals(categorySchedule) & t.deletedAt.isNull(),
            ))
            .get();
    final priorSchedules =
        existingScheduleRows
            .map(_parseScheduleRow)
            .whereType<FieldScheduleDocument>()
            .where((s) => (s.year * 100 + s.month) < (year * 100 + month))
            .toList()
          ..sort(
            (a, b) =>
                (b.year * 100 + b.month).compareTo(a.year * 100 + a.month),
          );
    final lastScheduledByCode = <String, String>{};
    for (final prior in priorSchedules) {
      for (final e in prior.entries) {
        final raw = e.territory.trim().toUpperCase();
        if (raw.isEmpty || raw == 'TPL') continue;
        for (final part in raw.split(RegExp(r'\s*/\s*'))) {
          final clean = part.trim();
          if (clean.isEmpty) continue;
          final prev = lastScheduledByCode[clean] ?? '';
          if (e.dateIso.compareTo(prev) > 0) {
            lastScheduledByCode[clean] = e.dateIso;
          }
        }
      }
    }

    // Seleciona e ordena territórios S-13 disponíveis (nunca trabalhados e mais antigos primeiro,
    // priorizando quem NÃO saiu nas programações anteriores — e, em esgotamento, o mais antigo)
    final allHealth = (suggestIdleTerritories && hourglassWorkspace != null)
        ? hourglassWorkspace
              .buildTerritoryHealthList()
              .where(
                (h) =>
                    h.healthStatus != HourglassTerritoryHealthStatus.disabled &&
                    h.healthStatus != HourglassTerritoryHealthStatus.assigned,
              )
              .toList()
        : const <HourglassTerritoryHealth>[];

    List<HourglassTerritory> buildSortedRegionPool(String regionId) {
      final filtered = <HourglassTerritoryHealth>[];
      for (final h in allHealth) {
        final hint =
            compactByCode[h.territory.number.trim().toUpperCase()]?.regionId;
        if (_inferRegionIdForTerritory(
              h.territory,
              compactHintRegionId: hint,
            ) ==
            regionId) {
          filtered.add(h);
        }
      }
      filtered.sort((a, b) {
        final aLast =
            lastScheduledByCode[a.territory.number.trim().toUpperCase()] ?? '';
        final bLast =
            lastScheduledByCode[b.territory.number.trim().toUpperCase()] ?? '';
        // 1º: nunca escalado anteriormente vem na frente; se ambos já saíram, quem saiu há mais tempo vem primeiro
        if (aLast != bLast) {
          if (aLast.isEmpty) return -1;
          if (bLast.isEmpty) return 1;
          return aLast.compareTo(bLast);
        }

        final da = a.daysSinceLastWorked;
        final dbVal = b.daysSinceLastWorked;
        if (da == null && dbVal != null) return -1;
        if (da != null && dbVal == null) return 1;
        if (da != null && dbVal != null && da != dbVal) {
          return dbVal.compareTo(da);
        }
        final workCmp = a.totalCheckoutsCount.compareTo(b.totalCheckoutsCount);
        if (workCmp != 0) return workCmp;
        return HourglassWorkspace.compareNaturalTerritoryNumber(
          a.territory.number,
          b.territory.number,
        );
      });
      return filtered.map((h) => h.territory).toList();
    }

    final cidadePool = buildSortedRegionPool('cidade');
    final betaniaPool = buildSortedRegionPool('betania');
    final lagoGrandePool = buildSortedRegionPool('lago_grande');

    // Fallback caso o usuário cadastre apenas no Cadastro Compacto (sem Hourglass)
    List<CompactTerritoryItem> compactFallbackPool(String regionId) {
      final list = compactList
          .where((c) => !c.archived && c.regionId == regionId)
          .toList();
      list.sort((a, b) {
        final aLast = lastScheduledByCode[a.code.trim().toUpperCase()] ?? '';
        final bLast = lastScheduledByCode[b.code.trim().toUpperCase()] ?? '';
        if (aLast != bLast) {
          if (aLast.isEmpty) return -1;
          if (bLast.isEmpty) return 1;
          return aLast.compareTo(bLast);
        }
        final la = a.lastWorkedIso ?? '';
        final lb = b.lastWorkedIso ?? '';
        if (la.isEmpty && lb.isNotEmpty) return -1;
        if (la.isNotEmpty && lb.isEmpty) return 1;
        return la.compareTo(lb);
      });
      return list;
    }

    final cidadeCompactFallback = compactFallbackPool('cidade');
    final betaniaCompactFallback = compactFallbackPool('betania');
    final lagoCompactFallback = compactFallbackPool('lago_grande');

    final usedCidadeIds = <int>{};
    final usedBetaniaIds = <int>{};
    final usedLagoIds = <int>{};
    final usedCompactIds = <String>{};

    _TerritoryPick? pickFromCompact(List<CompactTerritoryItem> pool) {
      if (!suggestIdleTerritories || pool.isEmpty) return null;
      final item = pool.firstWhere(
        (c) => !usedCompactIds.contains(c.id),
        orElse: () {
          usedCompactIds.removeAll(pool.map((c) => c.id));
          return pool.first;
        },
      );
      usedCompactIds.add(item.id);
      return _TerritoryPick(
        code: item.code.trim(),
        meetingPointPt: item.defaultDepartureLocation.trim(),
        meetingPointTicuna: item.defaultDepartureLocationTicuna.trim(),
      );
    }

    _TerritoryPick? pickNextCidade({bool combineSubparts = false}) {
      if (!suggestIdleTerritories) return null;
      if (cidadePool.isEmpty) return pickFromCompact(cidadeCompactFallback);
      HourglassTerritory? first;
      for (final t in cidadePool) {
        if (!usedCidadeIds.contains(t.id)) {
          first = t;
          break;
        }
      }
      if (first == null) {
        usedCidadeIds.clear();
        first = cidadePool.first;
      }
      usedCidadeIds.add(first.id);

      var code = first.number.trim();
      var pt = first.meetingPointPt.trim();
      var tic = first.meetingPointTicuna.trim();

      // Agrupa sub-partes (ex: TAU-01 e TAU-02) na Sexta 17:15
      if (combineSubparts) {
        final prefixMatch = RegExp(r'^([A-Za-z]+)-?\d+$').firstMatch(code);
        if (prefixMatch != null) {
          final prefix = prefixMatch.group(1)!.toUpperCase();
          final siblings = cidadePool.where((t) {
            if (t.id == first!.id || usedCidadeIds.contains(t.id)) {
              return false;
            }
            final m = RegExp(r'^([A-Za-z]+)-?\d+$').firstMatch(t.number.trim());
            return m != null && m.group(1)!.toUpperCase() == prefix;
          }).toList();
          if (siblings.isNotEmpty) {
            final partner = siblings.first;
            usedCidadeIds.add(partner.id);
            final pair = [code, partner.number.trim()]..sort();
            code = pair.join(' / ');
            if (pt.isEmpty) pt = partner.meetingPointPt.trim();
            if (tic.isEmpty) tic = partner.meetingPointTicuna.trim();
          }
        }
      }

      if (pt.isEmpty && tic.isEmpty) {
        final cmp = compactByCode[code.toUpperCase()];
        if (cmp != null) {
          pt = cmp.defaultDepartureLocation.trim();
          tic = cmp.defaultDepartureLocationTicuna.trim();
        }
      }
      return _TerritoryPick(
        code: code,
        meetingPointPt: pt,
        meetingPointTicuna: tic,
      );
    }

    _TerritoryPick? pickNextBetania() {
      if (!suggestIdleTerritories) return null;
      if (betaniaPool.isEmpty) return pickFromCompact(betaniaCompactFallback);
      HourglassTerritory? chosen;
      for (final t in betaniaPool) {
        if (!usedBetaniaIds.contains(t.id)) {
          chosen = t;
          break;
        }
      }
      if (chosen == null && !rules.betaniaNoRepeat) {
        usedBetaniaIds.clear();
        chosen = betaniaPool.first;
      }
      if (chosen == null) {
        usedBetaniaIds.clear();
        chosen = betaniaPool.first;
      }
      usedBetaniaIds.add(chosen.id);
      var pt = chosen.meetingPointPt.trim();
      var tic = chosen.meetingPointTicuna.trim();
      final code = chosen.number.trim();
      if (pt.isEmpty && tic.isEmpty) {
        final cmp = compactByCode[code.toUpperCase()];
        if (cmp != null) {
          pt = cmp.defaultDepartureLocation.trim();
          tic = cmp.defaultDepartureLocationTicuna.trim();
        }
      }
      return _TerritoryPick(
        code: code,
        meetingPointPt: pt,
        meetingPointTicuna: tic,
      );
    }

    _TerritoryPick? pickNextLagoGrande() {
      if (!suggestIdleTerritories) return null;
      if (lagoGrandePool.isEmpty) return pickFromCompact(lagoCompactFallback);
      HourglassTerritory? chosen;
      for (final t in lagoGrandePool) {
        if (!usedLagoIds.contains(t.id)) {
          chosen = t;
          break;
        }
      }
      if (chosen == null) {
        usedLagoIds.clear();
        chosen = lagoGrandePool.first;
      }
      usedLagoIds.add(chosen.id);
      var pt = chosen.meetingPointPt.trim();
      var tic = chosen.meetingPointTicuna.trim();
      final code = chosen.number.trim();
      if (pt.isEmpty && tic.isEmpty) {
        final cmp = compactByCode[code.toUpperCase()];
        if (cmp != null) {
          pt = cmp.defaultDepartureLocation.trim();
          tic = cmp.defaultDepartureLocationTicuna.trim();
        }
      }
      return _TerritoryPick(
        code: code,
        meetingPointPt: pt,
        meetingPointTicuna: tic,
      );
    }

    // Superintendentes de grupo do Hourglass para rodízio nos Domingos de Betânia
    final groupOverseerNames = _resolveGroupOverseers(
      hourglassWorkspace,
      rules.sundayBetaniaOverseers,
    );
    final satConductors = rules.saturdayCityConductors.isNotEmpty
        ? rules.saturdayCityConductors
        : const ['Danilo', 'João'];

    // Visitas do Superintendente de Circuito no mês
    final monthScVisits = _findMonthScVisits(
      hourglassWorkspace?.scVisits ?? const [],
      year,
      month,
    );

    final entries = <FieldScheduleEntry>[];
    final pendingFriRepeatByWeek = <int, _TerritoryPick>{};
    var satConductorCursor = 0;
    var sunBetaniaCursor = 0;
    var sundayCount = 0;
    var friRepeatWeekIndex = 0;

    for (var day = 1; day <= daysInMonth; day++) {
      final date = DateTime(year, month, day);
      final dayIso =
          '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      final weekIdx = FieldSchedulePresets.weekIndexInMonth(date);

      final dayHoliday = holidays
          .where((h) => h.date.day == day && h.date.month == month)
          .firstOrNull;

      final officialEvent = agendaAppointments.where((a) {
        if (!MinistrySchedulePolicy.isOfficialBanner(a)) return false;
        return MinistrySchedulePolicy.spansDay(a, date);
      }).firstOrNull;

      final scVisit = _matchScVisitForDay(monthScVisits, date);

      final isHoliday = dayHoliday != null;
      final isScDay = scVisit != null;
      final specialLabel = isHoliday
          ? 'Feriado · ${dayHoliday.name}'
          : (isScDay
                ? 'Semana da Visita do Superintendente de Circuito'
                : (officialEvent != null ? officialEvent.title : ''));
      final isSpecialDay = specialLabel.isNotEmpty;
      final badge = isHoliday ? 'Feriado' : (isScDay ? 'Visita do SC' : '');
      final tagColorHex = isHoliday ? '#B45309' : (isScDay ? '#1D4ED8' : '');
      final bgColorHex = isHoliday ? '#FEF3C7' : (isScDay ? '#DBEAFE' : '');

      // Se houver visita do SC com saídas/revisitas/TPL cadastrados para este dia
      if (rules.pullScVisitData && scVisit != null) {
        final scDayEntries = _buildScVisitDayEntries(
          scVisit: scVisit,
          date: date,
          dayIso: dayIso,
          regions: bundle.regions,
          compactByCode: compactByCode,
          tagColorHex: tagColorHex,
          bgColorHex: bgColorHex,
        );
        if (scDayEntries.isNotEmpty) {
          entries.addAll(scDayEntries);
          continue;
        }
      }

      // Seleciona grade regular ou diferenciada da semana
      final useDiffSlots =
          rules.differentiatedWeekNumber > 0 &&
          weekIdx == rules.differentiatedWeekNumber &&
          rules.differentiatedWeekSlots.isNotEmpty;
      final baseSourceSlots = useDiffSlots
          ? rules.differentiatedWeekSlots
          : bundle.slots;
      var matchingSlots =
          baseSourceSlots
              .where((s) => s.isActive && s.weekday == date.weekday)
              .toList()
            ..sort((a, b) => a.time.compareTo(b.time));

      if (matchingSlots.isEmpty) {
        // Caso seja um dia da Visita do SC sem saídas padrão (ex: Segunda-feira),
        // ainda exibe o lembrete caso a visita não tenha saídas lançadas
        if (isScDay && date.weekday != DateTime.monday) {
          entries.add(
            FieldScheduleEntry(
              id: _uuid.v4(),
              dateIso: dayIso,
              dayLabel: FieldSchedulePresets.formatDayLabel(date),
              subLabel: 'Semana da Visita do Superintendente de Circuito',
              time: '08:00',
              regionId: 'cidade',
              regionName: 'Cidade',
              regionColorHex: '#2563EB',
              activityPt: 'Programação especial da Visita do SC',
              activityTicuna: 'Visita do Superintendente de Circuito',
              locationPt: 'Salão do Reino',
              locationTicuna: 'Ngutaque\'epataü̃wa',
              conductor: scVisit.circuitOverseerName,
              highlightBadge: 'Visita do SC',
              tagColorHex: tagColorHex,
              bgColorHex: bgColorHex,
              isHolidayOrSpecial: true,
            ),
          );
        }
        continue;
      }

      // Regra dos Domingos alternados (Todos Juntos na Betânia vs Dividido)
      var isSundayBetaniaAllTogether = false;
      if (date.weekday == DateTime.sunday) {
        if (rules.sundayAlternatingBetaniaAllTogether &&
            sundayCount.isEven &&
            !useDiffSlots) {
          isSundayBetaniaAllTogether = true;
          matchingSlots = matchingSlots
              .where((s) => s.regionId == 'betania')
              .map((s) => s.copyWith(time: rules.sundayAllTogetherTime))
              .toList();
        }
        sundayCount++;
      }

      for (final rawSlot in matchingSlots) {
        var slot = rawSlot;

        // Regra de Quinta-feira TPL (1ª, última ou feriado)
        if (date.weekday == DateTime.thursday &&
            ((rules.thursdayFirstAndLastTpl &&
                    (day == firstThursday || day == lastThursday)) ||
                (rules.thursdayHolidayTpl && isHoliday))) {
          slot = slot.copyWith(
            activityPt: 'TPL',
            activityTicuna: FieldSchedulePresets.ticunaTpl,
            locationPt: 'Praça Central',
            locationTicuna: 'Praçawa',
            defaultTerritory: 'TPL',
          );
        }

        final region = FieldSchedulePresets.resolveRegion(
          bundle.regions,
          slot.regionId,
        );

        var territory = slot.defaultTerritory;
        var locPt = slot.locationPt;
        var locTic = TicunaUnicodeHelper.normalize(
          FieldSchedulePresets.inferTicunaForLocation(
            slot.locationPt,
            slot.locationTicuna,
          ),
        );
        var actPt = slot.activityPt;
        var actTic = TicunaUnicodeHelper.normalize(
          FieldSchedulePresets.inferTicunaForActivity(
            slot.activityPt,
            slot.activityTicuna,
          ),
        );
        var conductor = slot.conductor;
        var highlightBadge = badge;

        if (isSundayBetaniaAllTogether && slot.regionId == 'betania') {
          highlightBadge = highlightBadge.isNotEmpty
              ? '$highlightBadge · Todos Juntos'
              : 'Todos Juntos';
        }

        final isHouseToHouse =
            actPt.toLowerCase().contains('casa em casa') ||
            actTic.toLowerCase().contains('orearü utchigüwa');

        // Regras de dirigente de Sábado (Cidade)
        if (date.weekday == DateTime.saturday && slot.regionId == 'cidade') {
          if (useDiffSlots && rules.differentiatedWeekConductor.isNotEmpty) {
            conductor = rules.differentiatedWeekConductor;
          } else {
            conductor =
                satConductors[satConductorCursor % satConductors.length];
            satConductorCursor++;
          }
        }

        // Regras de dirigente de Domingo em Betânia (Superintendentes de Grupo)
        if (date.weekday == DateTime.sunday &&
            slot.regionId == 'betania' &&
            groupOverseerNames.isNotEmpty) {
          conductor =
              groupOverseerNames[sunBetaniaCursor % groupOverseerNames.length];
          sunBetaniaCursor++;
        }

        // Sugestão inteligente de territórios S-13 por localidade + Locais de saída PT/Ticuna
        if (suggestIdleTerritories && isHouseToHouse) {
          _TerritoryPick? pick;
          if (slot.regionId == 'betania') {
            pick = pickNextBetania();
          } else if (slot.regionId == 'lago_grande') {
            pick = pickNextLagoGrande();
          } else if (slot.regionId == 'cidade') {
            if (date.weekday == DateTime.friday && slot.time.startsWith('17')) {
              pick = pickNextCidade(
                combineSubparts: rules.fridayCombineSubparts,
              );
              if (pick != null) {
                pendingFriRepeatByWeek[weekIdx] = pick;
              }
            } else {
              final repeatSource = pendingFriRepeatByWeek[weekIdx];
              final repeatOnSat = switch (rules.fridayCityRepeatMode) {
                FridayCityRepeatMode.alwaysSaturday => true,
                FridayCityRepeatMode.alternateSatAndSun =>
                  friRepeatWeekIndex.isEven,
                _ => false,
              };
              final repeatOnSun = switch (rules.fridayCityRepeatMode) {
                FridayCityRepeatMode.alwaysSunday => true,
                FridayCityRepeatMode.alternateSatAndSun =>
                  friRepeatWeekIndex.isOdd,
                _ => false,
              };
              if (repeatSource != null &&
                  ((date.weekday == DateTime.saturday && repeatOnSat) ||
                      (date.weekday == DateTime.sunday && repeatOnSun))) {
                pick = repeatSource;
                pendingFriRepeatByWeek.remove(weekIdx);
                friRepeatWeekIndex++;
              } else {
                pick = pickNextCidade(combineSubparts: false);
              }
            }
          }

          if (pick != null) {
            territory = pick.code;
            if (pick.meetingPointPt.isNotEmpty) {
              locPt = pick.meetingPointPt;
            }
            if (pick.meetingPointTicuna.isNotEmpty) {
              locTic = TicunaUnicodeHelper.normalize(pick.meetingPointTicuna);
            }
          }
        } else if (!isHouseToHouse && territory.trim().toUpperCase() != 'TPL') {
          // Modalidades que não são casa em casa nem TPL não devem carregar códigos S-13 residuais
          territory = '';
        } else if (territory.trim().isNotEmpty) {
          final matchedCompact = compactByCode[territory.trim().toUpperCase()];
          if (matchedCompact != null) {
            if (matchedCompact.defaultDepartureLocation.trim().isNotEmpty) {
              locPt = matchedCompact.defaultDepartureLocation.trim();
            }
            if (matchedCompact.defaultDepartureLocationTicuna
                .trim()
                .isNotEmpty) {
              locTic = TicunaUnicodeHelper.normalize(
                matchedCompact.defaultDepartureLocationTicuna.trim(),
              );
            }
          }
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
            activityPt: actPt,
            activityTicuna: actTic,
            locationPt: locPt,
            locationTicuna: locTic,
            conductor: conductor,
            territory: territory,
            note: slot.note,
            highlightBadge: highlightBadge,
            tagColorHex: tagColorHex,
            bgColorHex: bgColorHex,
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
      showTicunaFirst: rules.showTicunaFirst,
      customTags: rules.customTags,
      createdAt: now,
      updatedAt: now,
    );

    await saveSchedule(doc);
    return doc;
  }

  List<String> _resolveGroupOverseers(
    HourglassWorkspace? ws,
    List<String> fallback,
  ) {
    if (ws == null || ws.fsGroups.isEmpty) {
      return fallback.isNotEmpty ? fallback : const ['Danilo', 'Eduardo'];
    }
    final names = <String>[];
    for (final g in ws.fsGroups) {
      final overseerId = g.overseerId;
      if (overseerId == null) continue;
      final full = ws.resolvePersonName(overseerId);
      final first = full.trim().split(RegExp(r'\s+')).first;
      if (first.isNotEmpty && !names.contains(first)) {
        names.add(first);
      }
    }
    if (names.isNotEmpty) return names;
    return fallback.isNotEmpty ? fallback : const ['Danilo', 'Eduardo'];
  }

  List<HourglassScVisitSchedule> _findMonthScVisits(
    List<HourglassScVisitSchedule> visits,
    int year,
    int month,
  ) {
    final monthStart = DateTime(year, month, 1);
    final monthEnd = DateTime(year, month + 1, 0, 23, 59, 59);
    return visits.where((v) {
      final raw = DateTime.tryParse(v.tuesdayStartIso.trim());
      if (raw == null) return false;
      final start = ScVisitDays.snapToTuesday(raw);
      final end = start.add(const Duration(days: 5));
      return !end.isBefore(monthStart) && !start.isAfter(monthEnd);
    }).toList();
  }

  HourglassScVisitSchedule? _matchScVisitForDay(
    List<HourglassScVisitSchedule> visits,
    DateTime date,
  ) {
    final dayOnly = DateTime(date.year, date.month, date.day);
    for (final v in visits) {
      final raw = DateTime.tryParse(v.tuesdayStartIso.trim());
      if (raw == null) continue;
      final sOnly = ScVisitDays.snapToTuesday(raw);
      final eOnly = sOnly.add(const Duration(days: 5));
      if (!dayOnly.isBefore(sOnly) && !dayOnly.isAfter(eOnly)) {
        return v;
      }
    }
    return null;
  }

  List<FieldScheduleEntry> _buildScVisitDayEntries({
    required HourglassScVisitSchedule scVisit,
    required DateTime date,
    required String dayIso,
    required List<FieldRegionStyle> regions,
    required Map<String, CompactTerritoryItem> compactByCode,
    required String tagColorHex,
    required String bgColorHex,
  }) {
    final items = scVisit.fieldItems
        .where((f) => f.weekday == date.weekday)
        .toList();
    final studies = scVisit.studyArrangements
        .where((s) => s.weekday == date.weekday)
        .toList();

    if (items.isEmpty && studies.isEmpty) {
      return const [];
    }

    final result = <FieldScheduleEntry>[];
    for (final f in items) {
      final isTplModality =
          f.modality.toLowerCase().contains('tpl') ||
          f.modality.toLowerCase().contains('público');
      final isBetania =
          f.location.toLowerCase().contains('eduardo') ||
          f.location.toLowerCase().contains('marna') ||
          f.location.toLowerCase().contains('bet');
      final regionId = f.location.toLowerCase().contains('zoom')
          ? 'zoom'
          : (f.location.toLowerCase().contains('lago')
                ? 'lago_grande'
                : (isBetania ? 'betania' : 'cidade'));
      final reg = FieldSchedulePresets.resolveRegion(regions, regionId);
      final matched = compactByCode[f.territory.trim().toUpperCase()];
      final locPt = f.location.trim().isNotEmpty
          ? f.location.trim()
          : (matched?.defaultDepartureLocation ??
                (isTplModality ? 'Praça Central' : 'Salão do Reino'));
      final locTic = TicunaUnicodeHelper.normalize(
        FieldSchedulePresets.inferTicunaForLocation(
          locPt,
          matched?.defaultDepartureLocationTicuna ?? '',
        ),
      );
      final resolvedTerritory = f.territory.trim().isNotEmpty
          ? f.territory.trim()
          : (isTplModality ? 'TPL' : '');
      result.add(
        FieldScheduleEntry(
          id: _uuid.v4(),
          dateIso: dayIso,
          dayLabel: FieldSchedulePresets.formatDayLabel(date),
          subLabel: 'Semana da Visita do Superintendente de Circuito',
          time: f.time,
          regionId: reg.id,
          regionName: reg.name,
          regionColorHex: reg.colorHex,
          activityPt: f.modality,
          activityTicuna: TicunaUnicodeHelper.normalize(
            FieldSchedulePresets.inferTicunaForActivity(f.modality, ''),
          ),
          locationPt: locPt,
          locationTicuna: locTic,
          conductor: f.conductor.trim().isNotEmpty
              ? f.conductor.trim()
              : scVisit.circuitOverseerName,
          territory: resolvedTerritory,
          note: [
            if (f.frontLabel.trim().isNotEmpty) f.frontLabel.trim(),
            if (f.notes.trim().isNotEmpty) f.notes.trim(),
          ].join(' · '),
          highlightBadge: 'Visita do SC',
          tagColorHex: tagColorHex,
          bgColorHex: bgColorHex,
          isHolidayOrSpecial: true,
        ),
      );
    }

    for (final s in studies) {
      final isBetania =
          s.addressOrLocation.toLowerCase().contains('bet') ||
          s.addressOrLocation.toLowerCase().contains('eduardo');
      final reg = FieldSchedulePresets.resolveRegion(
        regions,
        isBetania ? 'betania' : 'cidade',
      );
      result.add(
        FieldScheduleEntry(
          id: _uuid.v4(),
          dateIso: dayIso,
          dayLabel: FieldSchedulePresets.formatDayLabel(date),
          subLabel: 'Semana da Visita do Superintendente de Circuito',
          time: s.time,
          regionId: reg.id,
          regionName: reg.name,
          regionColorHex: reg.colorHex,
          activityPt: '${s.modality}: ${s.studentOrHouseholder}',
          activityTicuna: FieldSchedulePresets.ticunaStudiesRevisits,
          locationPt: s.addressOrLocation.trim().isNotEmpty
              ? s.addressOrLocation.trim()
              : 'Casa do Eduardo',
          locationTicuna: TicunaUnicodeHelper.normalize(
            FieldSchedulePresets.inferTicunaForLocation(
              s.addressOrLocation,
              '',
            ),
          ),
          conductor: s.instructorOrCompanion.trim().isNotEmpty
              ? s.instructorOrCompanion.trim()
              : scVisit.circuitOverseerName,
          territory: '',
          note: [
            s.frontRole,
            s.publicationLabel,
            s.lessonTitle,
          ].where((p) => p.trim().isNotEmpty).join(' · '),
          highlightBadge: 'Visita do SC',
          tagColorHex: tagColorHex,
          bgColorHex: bgColorHex,
          isHolidayOrSpecial: true,
        ),
      );
    }

    result.sort((a, b) => a.time.compareTo(b.time));
    return result;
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
            tagColorHex: dayHoliday != null ? '#B45309' : '',
            bgColorHex: dayHoliday != null ? '#FEF3C7' : '',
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
