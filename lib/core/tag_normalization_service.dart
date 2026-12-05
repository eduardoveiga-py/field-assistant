import 'dart:convert';

import 'package:drift/drift.dart' as drift;

import '../core/app_logger.dart';
import '../database/app_database.dart';
import 'tag_normalizer.dart';

/// Exemplo concreto encontrado durante a auditoria de tags existentes.
class TagAuditFinding {
  final String sourceTable;
  final String recordId;
  final String originalTag;
  final String normalizedTag;

  const TagAuditFinding({
    required this.sourceTable,
    required this.recordId,
    required this.originalTag,
    required this.normalizedTag,
  });
}

/// Relatório da inspeção global de conformidade das tags cadastradas no banco local.
class TagAuditReport {
  final int recordsScanned;
  final int totalTagsChecked;
  final int alreadyStandardizedCount;
  final List<TagAuditFinding> nonStandardFindings;
  final Map<String, int> countByTable;

  const TagAuditReport({
    required this.recordsScanned,
    required this.totalTagsChecked,
    required this.alreadyStandardizedCount,
    required this.nonStandardFindings,
    required this.countByTable,
  });

  bool get isFullyStandardized => nonStandardFindings.isEmpty;
  int get nonStandardCount => nonStandardFindings.length;
}

/// Serviço de inspeção, migração não-destrutiva e agregação global de tags cadastradas.
class TagNormalizationService {
  const TagNormalizationService._();

  static const String normalizedMarkerKey = 'tags_normalized_v1';

  static Future<Set<String>> _listExistingTables(AppDatabase db) async {
    final rows = await db
        .customSelect("SELECT name FROM sqlite_master WHERE type='table'")
        .get();
    return rows.map((r) => r.read<String>('name')).toSet();
  }

  static List<String> decodeTagField(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == '[]') return const [];
    if (trimmed.startsWith('[')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is List) {
          return decoded
              .map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty)
              .toList();
        }
      } catch (e, st) {
        AppLogger.debug('Falha ao decodificar lista JSON de tags: $e', st);
      }
    }
    return trimmed
        .split(',')
        .map((e) => e.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  /// Realiza inspeção completa (somente leitura) de todas as tags salvas no banco.
  static Future<TagAuditReport> inspectAllStoredTags(AppDatabase db) async {
    int records = 0;
    int totalTags = 0;
    int canonicalCount = 0;
    final findings = <TagAuditFinding>[];
    final countByTable = <String, int>{};

    void checkTags(String table, String id, List<String> tags) {
      records++;
      for (final raw in tags) {
        final trimmed = raw.trim();
        if (trimmed.isEmpty) continue;
        totalTags++;
        countByTable[table] = (countByTable[table] ?? 0) + 1;
        final norm = TagNormalizer.normalize(trimmed);
        if (norm == trimmed) {
          canonicalCount++;
        } else {
          findings.add(
            TagAuditFinding(
              sourceTable: table,
              recordId: id,
              originalTag: trimmed,
              normalizedTag: norm,
            ),
          );
        }
      }
    }

    final existingTables = await _listExistingTables(db);

    if (existingTables.contains('people')) {
      for (final r in await db.select(db.people).get()) {
        checkTags('people', r.id, decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('phone_contacts')) {
      for (final r in await db.select(db.phoneContacts).get()) {
        checkTags('phone_contacts', r.id, decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('ministry_experiences')) {
      for (final r in await db.select(db.ministryExperiences).get()) {
        checkTags('ministry_experiences', r.id, decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('research_articles')) {
      for (final r in await db.select(db.researchArticles).get()) {
        checkTags('research_articles', r.id, decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('research_tags')) {
      for (final r in await db.select(db.researchTags).get()) {
        checkTags('research_tags', r.id, [r.name]);
      }
    }
    if (existingTables.contains('knowledge_notes')) {
      for (final r in await db.select(db.knowledgeNotes).get()) {
        checkTags('knowledge_notes', r.id, decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('knowledge_documents')) {
      for (final r in await db.select(db.knowledgeDocuments).get()) {
        checkTags('knowledge_documents', r.id, decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('knowledge_resources')) {
      for (final r in await db.select(db.knowledgeResources).get()) {
        checkTags('knowledge_resources', r.id, decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('ticuna_words')) {
      for (final r in await db.select(db.ticunaWords).get()) {
        checkTags('ticuna_words', r.id, decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('ticuna_phrases')) {
      for (final r in await db.select(db.ticunaPhrases).get()) {
        checkTags('ticuna_phrases', r.id, decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('ticuna_tags')) {
      for (final r in await db.select(db.ticunaTags).get()) {
        checkTags('ticuna_tags', r.id, [r.name]);
      }
    }

    if (existingTables.contains('app_kv_store')) {
      final emailContactsRow =
          await (db.select(db.appKvStore)
                ..where((t) => t.key.equals('email_contacts_registry')))
              .getSingleOrNull();
      if (emailContactsRow != null &&
          emailContactsRow.value.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(emailContactsRow.value);
          if (decoded is List) {
            for (final item in decoded) {
              if (item is Map && item['tags'] is List) {
                checkTags(
                  'email_contacts_registry',
                  item['email']?.toString() ?? 'unknown',
                  (item['tags'] as List).map((e) => e.toString()).toList(),
                );
              }
            }
          }
        } catch (e, st) {
          AppLogger.debug('Falha ao auditar email_contacts_registry: $e', st);
        }
      }

      final picBankRow =
          await (db.select(db.appKvStore)
                ..where((t) => t.key.equals('picture_bank_entries_v1')))
              .getSingleOrNull();
      if (picBankRow != null && picBankRow.value.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(picBankRow.value);
          if (decoded is List) {
            for (final item in decoded) {
              if (item is Map && item['tags'] is List) {
                checkTags(
                  'picture_bank_entries_v1',
                  item['id']?.toString() ?? 'unknown',
                  (item['tags'] as List).map((e) => e.toString()).toList(),
                );
              }
            }
          }
        } catch (e, st) {
          AppLogger.debug('Falha ao auditar picture_bank_entries_v1: $e', st);
        }
      }
    }

    return TagAuditReport(
      recordsScanned: records,
      totalTagsChecked: totalTags,
      alreadyStandardizedCount: canonicalCount,
      nonStandardFindings: findings,
      countByTable: countByTable,
    );
  }

  /// Normaliza todas as tags já salvas no SQLite e `app_kv_store` sem perder registros,
  /// mesclando tags que colidam após padronização.
  static Future<int> normalizeAllStoredTags(
    AppDatabase db, {
    bool force = false,
  }) async {
    final existingTables = await _listExistingTables(db);

    if (!force && existingTables.contains('app_kv_store')) {
      final marker = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals(normalizedMarkerKey))).getSingleOrNull();
      if (marker?.value == 'done') {
        return 0;
      }
    }

    int updatedRecords = 0;

    bool listDiffers(List<String> raw, List<String> norm, String rawField) {
      if (raw.length != norm.length) return true;
      for (int i = 0; i < raw.length; i++) {
        if (raw[i] != norm[i]) return true;
      }
      // Garante JSON array padrão em vez de CSV legado
      if (norm.isNotEmpty && !rawField.trim().startsWith('[')) return true;
      return false;
    }

    await db.transaction(() async {
      if (existingTables.contains('people')) {
        for (final r in await db.select(db.people).get()) {
          final raw = decodeTagField(r.tags);
          final norm = TagNormalizer.normalizeList(raw);
          if (listDiffers(raw, norm, r.tags)) {
            await (db.update(db.people)..where((t) => t.id.equals(r.id))).write(
              PeopleCompanion(tags: drift.Value(jsonEncode(norm))),
            );
            updatedRecords++;
          }
        }
      }

      if (existingTables.contains('phone_contacts')) {
        for (final r in await db.select(db.phoneContacts).get()) {
          final raw = decodeTagField(r.tags);
          final norm = TagNormalizer.normalizeList(raw);
          if (listDiffers(raw, norm, r.tags)) {
            await (db.update(
              db.phoneContacts,
            )..where((t) => t.id.equals(r.id))).write(
              PhoneContactsCompanion(tags: drift.Value(jsonEncode(norm))),
            );
            updatedRecords++;
          }
        }
      }

      if (existingTables.contains('ministry_experiences')) {
        for (final r in await db.select(db.ministryExperiences).get()) {
          final raw = decodeTagField(r.tags);
          final norm = TagNormalizer.normalizeList(raw);
          if (listDiffers(raw, norm, r.tags)) {
            await (db.update(
              db.ministryExperiences,
            )..where((t) => t.id.equals(r.id))).write(
              MinistryExperiencesCompanion(tags: drift.Value(jsonEncode(norm))),
            );
            updatedRecords++;
          }
        }
      }

      if (existingTables.contains('research_articles')) {
        for (final r in await db.select(db.researchArticles).get()) {
          final raw = decodeTagField(r.tags);
          final norm = TagNormalizer.normalizeList(raw);
          if (listDiffers(raw, norm, r.tags)) {
            await (db.update(
              db.researchArticles,
            )..where((t) => t.id.equals(r.id))).write(
              ResearchArticlesCompanion(tags: drift.Value(jsonEncode(norm))),
            );
            updatedRecords++;
          }
        }
      }

      // Mescla research_tags sem quebrar unicidade de nome normalizado
      if (existingTables.contains('research_tags')) {
        final seenResearchTagNames = <String>{};
        for (final r in await db.select(db.researchTags).get()) {
          if (r.deletedAt != null) continue;
          final norm = TagNormalizer.normalize(r.name);
          if (norm.isEmpty || !seenResearchTagNames.add(norm)) {
            await (db.delete(
              db.researchTags,
            )..where((t) => t.id.equals(r.id))).go();
            updatedRecords++;
          } else if (norm != r.name) {
            await (db.update(db.researchTags)..where((t) => t.id.equals(r.id)))
                .write(ResearchTagsCompanion(name: drift.Value(norm)));
            updatedRecords++;
          }
        }
      }

      if (existingTables.contains('knowledge_notes')) {
        for (final r in await db.select(db.knowledgeNotes).get()) {
          final raw = decodeTagField(r.tags);
          final norm = TagNormalizer.normalizeList(raw);
          if (listDiffers(raw, norm, r.tags)) {
            await (db.update(
              db.knowledgeNotes,
            )..where((t) => t.id.equals(r.id))).write(
              KnowledgeNotesCompanion(tags: drift.Value(jsonEncode(norm))),
            );
            updatedRecords++;
          }
        }
      }

      if (existingTables.contains('knowledge_documents')) {
        for (final r in await db.select(db.knowledgeDocuments).get()) {
          final raw = decodeTagField(r.tags);
          final norm = TagNormalizer.normalizeList(raw);
          if (listDiffers(raw, norm, r.tags)) {
            await (db.update(
              db.knowledgeDocuments,
            )..where((t) => t.id.equals(r.id))).write(
              KnowledgeDocumentsCompanion(tags: drift.Value(jsonEncode(norm))),
            );
            updatedRecords++;
          }
        }
      }

      if (existingTables.contains('knowledge_resources')) {
        for (final r in await db.select(db.knowledgeResources).get()) {
          final raw = decodeTagField(r.tags);
          final norm = TagNormalizer.normalizeList(raw);
          if (listDiffers(raw, norm, r.tags)) {
            await (db.update(
              db.knowledgeResources,
            )..where((t) => t.id.equals(r.id))).write(
              KnowledgeResourcesCompanion(tags: drift.Value(jsonEncode(norm))),
            );
            updatedRecords++;
          }
        }
      }

      if (existingTables.contains('ticuna_words')) {
        for (final r in await db.select(db.ticunaWords).get()) {
          final raw = decodeTagField(r.tags);
          final norm = TagNormalizer.normalizeList(raw);
          if (listDiffers(raw, norm, r.tags)) {
            await (db.update(
              db.ticunaWords,
            )..where((t) => t.id.equals(r.id))).write(
              TicunaWordsCompanion(tags: drift.Value(jsonEncode(norm))),
            );
            updatedRecords++;
          }
        }
      }

      if (existingTables.contains('ticuna_phrases')) {
        for (final r in await db.select(db.ticunaPhrases).get()) {
          final raw = decodeTagField(r.tags);
          final norm = TagNormalizer.normalizeList(raw);
          if (listDiffers(raw, norm, r.tags)) {
            await (db.update(
              db.ticunaPhrases,
            )..where((t) => t.id.equals(r.id))).write(
              TicunaPhrasesCompanion(tags: drift.Value(jsonEncode(norm))),
            );
            updatedRecords++;
          }
        }
      }

      if (existingTables.contains('ticuna_tags')) {
        final seenTicunaTagNames = <String>{};
        for (final r in await db.select(db.ticunaTags).get()) {
          final norm = TagNormalizer.normalize(r.name);
          if (norm.isEmpty || !seenTicunaTagNames.add(norm)) {
            await (db.delete(
              db.ticunaTags,
            )..where((t) => t.id.equals(r.id))).go();
            updatedRecords++;
          } else if (norm != r.name) {
            await (db.update(db.ticunaTags)..where((t) => t.id.equals(r.id)))
                .write(TicunaTagsCompanion(name: drift.Value(norm)));
            updatedRecords++;
          }
        }
      }

      if (existingTables.contains('app_kv_store')) {
        Future<void> normalizeKvListKey(String kvKey) async {
          final row = await (db.select(
            db.appKvStore,
          )..where((t) => t.key.equals(kvKey))).getSingleOrNull();
          if (row == null || row.value.trim().isEmpty) return;
          try {
            final decoded = jsonDecode(row.value);
            if (decoded is! List) return;
            var changed = false;
            final updatedList = <dynamic>[];
            for (final item in decoded) {
              if (item is Map) {
                final map = Map<String, dynamic>.from(item);
                if (map['tags'] is List) {
                  final raw = (map['tags'] as List)
                      .map((e) => e.toString())
                      .toList();
                  final norm = TagNormalizer.normalizeList(raw);
                  if (listDiffers(raw, norm, '[]')) {
                    map['tags'] = norm;
                    changed = true;
                    updatedRecords++;
                  }
                }
                updatedList.add(map);
              } else {
                updatedList.add(item);
              }
            }
            if (changed) {
              await db
                  .into(db.appKvStore)
                  .insertOnConflictUpdate(
                    AppKvStoreCompanion.insert(
                      key: kvKey,
                      value: jsonEncode(updatedList),
                      updatedAt: drift.Value(DateTime.now().toUtc()),
                    ),
                  );
            }
          } catch (e, st) {
            AppLogger.debug('Falha ao normalizar tags em $kvKey: $e', st);
          }
        }

        await normalizeKvListKey('email_contacts_registry');
        await normalizeKvListKey('picture_bank_entries_v1');

        await db
            .into(db.appKvStore)
            .insertOnConflictUpdate(
              AppKvStoreCompanion.insert(
                key: normalizedMarkerKey,
                value: 'done',
                updatedAt: drift.Value(DateTime.now().toUtc()),
              ),
            );
      }
    });

    return updatedRecords;
  }

  /// Agrega todas as tags registradas no banco inteiro (ordenadas por frequência e nome)
  /// para sugerir com 1 clique em qualquer campo de tag do aplicativo.
  static Future<List<String>> collectAllRegisteredTags(
    AppDatabase db, {
    Iterable<String> extraSuggestions = const [],
  }) async {
    final counts = <String, int>{};
    final existingTables = await _listExistingTables(db);

    void countAll(Iterable<String> raw) {
      for (final tag in raw) {
        final norm = TagNormalizer.normalize(tag);
        if (norm.isEmpty || TagNormalizer.isInternalReferenceTag(norm)) {
          continue;
        }
        counts[norm] = (counts[norm] ?? 0) + 1;
      }
    }

    if (existingTables.contains('people')) {
      for (final r in await (db.select(
        db.people,
      )..where((t) => t.deletedAt.isNull())).get()) {
        countAll(decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('phone_contacts')) {
      for (final r in await (db.select(
        db.phoneContacts,
      )..where((t) => t.deletedAt.isNull())).get()) {
        countAll(decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('ministry_experiences')) {
      for (final r in await (db.select(
        db.ministryExperiences,
      )..where((t) => t.deletedAt.isNull())).get()) {
        countAll(decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('research_articles')) {
      for (final r in await (db.select(
        db.researchArticles,
      )..where((t) => t.deletedAt.isNull())).get()) {
        countAll(decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('research_tags')) {
      for (final r in await (db.select(
        db.researchTags,
      )..where((t) => t.deletedAt.isNull())).get()) {
        countAll([r.name]);
      }
    }
    if (existingTables.contains('knowledge_notes')) {
      for (final r in await (db.select(
        db.knowledgeNotes,
      )..where((t) => t.deletedAt.isNull())).get()) {
        countAll(decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('knowledge_documents')) {
      for (final r in await (db.select(
        db.knowledgeDocuments,
      )..where((t) => t.deletedAt.isNull())).get()) {
        countAll(decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('knowledge_resources')) {
      for (final r in await (db.select(
        db.knowledgeResources,
      )..where((t) => t.deletedAt.isNull())).get()) {
        countAll(decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('ticuna_words')) {
      for (final r in await db.select(db.ticunaWords).get()) {
        countAll(decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('ticuna_phrases')) {
      for (final r in await db.select(db.ticunaPhrases).get()) {
        countAll(decodeTagField(r.tags));
      }
    }
    if (existingTables.contains('ticuna_tags')) {
      for (final r in await db.select(db.ticunaTags).get()) {
        countAll([r.name]);
      }
    }

    if (existingTables.contains('app_kv_store')) {
      for (final kvKey in const [
        'email_contacts_registry',
        'picture_bank_entries_v1',
      ]) {
        final row = await (db.select(
          db.appKvStore,
        )..where((t) => t.key.equals(kvKey))).getSingleOrNull();
        if (row != null && row.value.trim().isNotEmpty) {
          try {
            final decoded = jsonDecode(row.value);
            if (decoded is List) {
              for (final item in decoded) {
                if (item is Map && item['tags'] is List) {
                  countAll((item['tags'] as List).map((e) => e.toString()));
                }
              }
            }
          } catch (e, st) {
            AppLogger.debug(
              'Falha ao coletar sugestões de tags ($kvKey): $e',
              st,
            );
          }
        }
      }
    }

    for (final extra in extraSuggestions) {
      final norm = TagNormalizer.normalize(extra);
      if (norm.isNotEmpty && !TagNormalizer.isInternalReferenceTag(norm)) {
        counts.putIfAbsent(norm, () => 0);
      }
    }

    final sorted = counts.keys.toList()
      ..sort((a, b) {
        final cmp = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
        return cmp != 0 ? cmp : a.compareTo(b);
      });
    return sorted;
  }
}
