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

  static Future<Set<String>> _listExistingColumns(
    AppDatabase db,
    String table,
  ) async {
    final cols = await db.customSelect('PRAGMA table_info($table)').get();
    return cols
        .map((r) => r.data['name']?.toString() ?? '')
        .where((s) => s.isNotEmpty)
        .toSet();
  }

  /// Lê `(id, value)` de uma tabela via SQL direcionado sem exigir mapeamento
  /// completo de colunas não relacionadas (protege migrações/bancos legados).
  static Future<List<({String id, String value, bool isDeleted})>>
  _readTableColumnRows(
    AppDatabase db, {
    required String table,
    required String valueColumn,
  }) async {
    final cols = await _listExistingColumns(db, table);
    if (!cols.contains('id') || !cols.contains(valueColumn)) {
      return const [];
    }
    final hasDeletedAt = cols.contains('deleted_at');
    final selectCols = hasDeletedAt
        ? 'id, $valueColumn AS _val, deleted_at AS _del'
        : 'id, $valueColumn AS _val';
    final rows = await db.customSelect('SELECT $selectCols FROM $table').get();
    final out = <({String id, String value, bool isDeleted})>[];
    for (final row in rows) {
      final id = row.data['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final val = row.data['_val']?.toString() ?? '';
      final isDeleted = hasDeletedAt && row.data['_del'] != null;
      out.add((id: id, value: val, isDeleted: isDeleted));
    }
    return out;
  }

  static Future<void> _updateSingleTextColumn(
    AppDatabase db, {
    required String table,
    required String column,
    required String id,
    required String value,
  }) async {
    await db.customUpdate(
      'UPDATE $table SET $column = ? WHERE id = ?',
      variables: [
        drift.Variable.withString(value),
        drift.Variable.withString(id),
      ],
    );
  }

  static Future<void> _deleteRowById(
    AppDatabase db, {
    required String table,
    required String id,
  }) async {
    await db.customUpdate(
      'DELETE FROM $table WHERE id = ?',
      variables: [drift.Variable.withString(id)],
    );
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

    const tagListTables = <String>[
      'people',
      'phone_contacts',
      'ministry_experiences',
      'research_articles',
      'knowledge_notes',
      'knowledge_documents',
      'knowledge_resources',
      'ticuna_words',
      'ticuna_phrases',
    ];
    for (final tbl in tagListTables) {
      if (!existingTables.contains(tbl)) continue;
      for (final r in await _readTableColumnRows(
        db,
        table: tbl,
        valueColumn: 'tags',
      )) {
        checkTags(tbl, r.id, decodeTagField(r.value));
      }
    }
    for (final tagTbl in const ['research_tags', 'ticuna_tags']) {
      if (!existingTables.contains(tagTbl)) continue;
      for (final r in await _readTableColumnRows(
        db,
        table: tagTbl,
        valueColumn: 'name',
      )) {
        checkTags(tagTbl, r.id, [r.value]);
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
      const jsonTagTables = <String>[
        'people',
        'phone_contacts',
        'ministry_experiences',
        'research_articles',
        'knowledge_notes',
        'knowledge_documents',
        'knowledge_resources',
        'ticuna_words',
        'ticuna_phrases',
      ];
      for (final tbl in jsonTagTables) {
        if (!existingTables.contains(tbl)) continue;
        for (final r in await _readTableColumnRows(
          db,
          table: tbl,
          valueColumn: 'tags',
        )) {
          final raw = decodeTagField(r.value);
          final norm = TagNormalizer.normalizeList(raw);
          if (listDiffers(raw, norm, r.value)) {
            await _updateSingleTextColumn(
              db,
              table: tbl,
              column: 'tags',
              id: r.id,
              value: jsonEncode(norm),
            );
            updatedRecords++;
          }
        }
      }

      // Mescla research_tags sem quebrar unicidade de nome normalizado
      if (existingTables.contains('research_tags')) {
        final seenResearchTagNames = <String>{};
        for (final r in await _readTableColumnRows(
          db,
          table: 'research_tags',
          valueColumn: 'name',
        )) {
          if (r.isDeleted) continue;
          final norm = TagNormalizer.normalize(r.value);
          if (norm.isEmpty || !seenResearchTagNames.add(norm)) {
            await _deleteRowById(db, table: 'research_tags', id: r.id);
            updatedRecords++;
          } else if (norm != r.value) {
            await _updateSingleTextColumn(
              db,
              table: 'research_tags',
              column: 'name',
              id: r.id,
              value: norm,
            );
            updatedRecords++;
          }
        }
      }

      if (existingTables.contains('ticuna_tags')) {
        final seenTicunaTagNames = <String>{};
        for (final r in await _readTableColumnRows(
          db,
          table: 'ticuna_tags',
          valueColumn: 'name',
        )) {
          if (r.isDeleted) continue;
          final norm = TagNormalizer.normalize(r.value);
          if (norm.isEmpty || !seenTicunaTagNames.add(norm)) {
            await _deleteRowById(db, table: 'ticuna_tags', id: r.id);
            updatedRecords++;
          } else if (norm != r.value) {
            await _updateSingleTextColumn(
              db,
              table: 'ticuna_tags',
              column: 'name',
              id: r.id,
              value: norm,
            );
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

    const tagTables = <String>[
      'people',
      'phone_contacts',
      'ministry_experiences',
      'research_articles',
      'knowledge_notes',
      'knowledge_documents',
      'knowledge_resources',
      'ticuna_words',
      'ticuna_phrases',
    ];
    for (final tbl in tagTables) {
      if (!existingTables.contains(tbl)) continue;
      for (final r in await _readTableColumnRows(
        db,
        table: tbl,
        valueColumn: 'tags',
      )) {
        if (r.isDeleted) continue;
        countAll(decodeTagField(r.value));
      }
    }
    for (final tagTbl in const ['research_tags', 'ticuna_tags']) {
      if (!existingTables.contains(tagTbl)) continue;
      for (final r in await _readTableColumnRows(
        db,
        table: tagTbl,
        valueColumn: 'name',
      )) {
        if (r.isDeleted) continue;
        countAll([r.value]);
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
