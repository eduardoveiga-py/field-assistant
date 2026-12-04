import 'dart:convert';

import 'package:drift/drift.dart' as drift show Value;

import '../core/app_logger.dart';
import '../database/app_database.dart';
import 'note_cover_config.dart';

/// Marcador de posição de leitura ("onde parei") salvo offline em [AppKvStore]
/// e sincronizado em `KnowledgeNotes.propertiesJson['readingBookmark']` para notas.
class ReadingBookmarkEntry {
  final String itemId;
  final String title;
  final String itemType;
  final double scrollOffset;
  final double maxScrollExtent;
  final double progress;
  final DateTime updatedAt;

  const ReadingBookmarkEntry({
    required this.itemId,
    required this.title,
    required this.itemType,
    required this.scrollOffset,
    required this.maxScrollExtent,
    required this.progress,
    required this.updatedAt,
  });

  int get percent => (progress.clamp(0.0, 1.0) * 100).round();

  Map<String, dynamic> toJson() => {
    'itemId': itemId,
    'title': title,
    'itemType': itemType,
    'scrollOffset': scrollOffset,
    'maxScrollExtent': maxScrollExtent,
    'progress': progress.clamp(0.0, 1.0),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  static ReadingBookmarkEntry? fromJson(dynamic raw, {String? fallbackItemId}) {
    if (raw is! Map) return null;
    final id = (raw['itemId']?.toString().trim().isNotEmpty == true)
        ? raw['itemId'].toString().trim()
        : (fallbackItemId ?? '');
    if (id.isEmpty) return null;

    double toDouble(dynamic v) {
      if (v is num) return v.toDouble();
      return double.tryParse(v?.toString() ?? '') ?? 0.0;
    }

    final offset = toDouble(raw['scrollOffset']).clamp(0.0, double.infinity);
    final maxExt = toDouble(raw['maxScrollExtent']).clamp(0.0, double.infinity);
    var progress = toDouble(raw['progress']);
    if (progress <= 0 && maxExt > 0 && offset > 0) {
      progress = (offset / maxExt).clamp(0.0, 1.0);
    }
    final parsedDate = DateTime.tryParse(raw['updatedAt']?.toString() ?? '');
    return ReadingBookmarkEntry(
      itemId: id,
      title: raw['title']?.toString() ?? '',
      itemType: raw['itemType']?.toString() ?? 'Item',
      scrollOffset: offset,
      maxScrollExtent: maxExt,
      progress: progress.clamp(0.0, 1.0),
      updatedAt: (parsedDate ?? DateTime.now()).toUtc(),
    );
  }
}

class ReadingBookmarkService {
  ReadingBookmarkService._();

  static const String kvKey = 'reading_bookmarks_v1';

  static String makeItemId({
    String? backlinkTargetType,
    String? backlinkTargetId,
    required String itemType,
    required String title,
  }) {
    final t = backlinkTargetType?.trim().toLowerCase() ?? '';
    final id = backlinkTargetId?.trim() ?? '';
    if (t.isNotEmpty && id.isNotEmpty) {
      return '$t:$id';
    }
    return '${itemType.trim().toLowerCase()}:${title.trim()}';
  }

  static ReadingBookmarkEntry? fromNotePropertiesJson(
    String rawPropertiesJson, {
    required String noteId,
    required String title,
  }) {
    final map = NoteCoverConfig.decodePropertiesMap(rawPropertiesJson);
    final raw = map['readingBookmark'];
    if (raw == null) return null;
    return ReadingBookmarkEntry.fromJson(raw, fallbackItemId: 'note:$noteId');
  }

  static Map<String, ReadingBookmarkEntry> _decodeMap(String? rawJson) {
    if (rawJson == null || rawJson.trim().isEmpty) {
      return <String, ReadingBookmarkEntry>{};
    }
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return <String, ReadingBookmarkEntry>{};
      final out = <String, ReadingBookmarkEntry>{};
      decoded.forEach((key, value) {
        final itemId = key.toString().trim();
        final entry = ReadingBookmarkEntry.fromJson(
          value,
          fallbackItemId: itemId,
        );
        if (entry != null) {
          out[entry.itemId] = entry;
        }
      });
      return out;
    } catch (e, st) {
      AppLogger.debug('Falha ao decodificar marcadores de leitura: $e', st);
      return <String, ReadingBookmarkEntry>{};
    }
  }

  static Future<Map<String, ReadingBookmarkEntry>> loadAll(
    AppDatabase db,
  ) async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(kvKey))).getSingleOrNull();
    return _decodeMap(row?.value);
  }

  static Stream<Map<String, ReadingBookmarkEntry>> watchAll(AppDatabase db) {
    return (db.select(db.appKvStore)..where((t) => t.key.equals(kvKey)))
        .watchSingleOrNull()
        .map((row) => _decodeMap(row?.value));
  }

  static Future<ReadingBookmarkEntry?> getBookmark(
    AppDatabase db,
    String itemId,
  ) async {
    final all = await loadAll(db);
    return all[itemId];
  }

  static Future<ReadingBookmarkEntry> saveBookmark(
    AppDatabase db, {
    required ReadingBookmarkEntry entry,
    bool syncNoteProperty = true,
  }) async {
    final all = await loadAll(db);
    all[entry.itemId] = entry;
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: kvKey,
            value: jsonEncode({
              for (final e in all.entries) e.key: e.value.toJson(),
            }),
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );

    if (syncNoteProperty && entry.itemId.startsWith('note:')) {
      final noteId = entry.itemId.substring(5);
      await _syncNoteBookmarkProperty(db, noteId, entry);
    }
    return entry;
  }

  static Future<void> clearBookmark(
    AppDatabase db,
    String itemId, {
    bool syncNoteProperty = true,
  }) async {
    final all = await loadAll(db);
    final existed = all.remove(itemId) != null;
    if (existed) {
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: kvKey,
              value: jsonEncode({
                for (final e in all.entries) e.key: e.value.toJson(),
              }),
              updatedAt: drift.Value(DateTime.now().toUtc()),
            ),
          );
    }
    if (syncNoteProperty && itemId.startsWith('note:')) {
      final noteId = itemId.substring(5);
      await _syncNoteBookmarkProperty(db, noteId, null);
    }
  }

  static Future<void> _syncNoteBookmarkProperty(
    AppDatabase db,
    String noteId,
    ReadingBookmarkEntry? entry,
  ) async {
    try {
      final note = await (db.select(
        db.knowledgeNotes,
      )..where((t) => t.id.equals(noteId))).getSingleOrNull();
      if (note == null) return;
      final props = NoteCoverConfig.decodePropertiesMap(note.propertiesJson);
      if (entry == null) {
        if (!props.containsKey('readingBookmark')) return;
        props.remove('readingBookmark');
      } else {
        props['readingBookmark'] = entry.toJson();
      }
      final now = DateTime.now().toUtc();
      await (db.update(
        db.knowledgeNotes,
      )..where((t) => t.id.equals(noteId))).write(
        KnowledgeNotesCompanion(
          propertiesJson: drift.Value(jsonEncode(props)),
          updatedAt: drift.Value(now),
          revision: drift.Value(note.revision + 1),
        ),
      );
    } catch (e, st) {
      AppLogger.debug(
        'Falha ao sincronizar marcador de leitura em propertiesJson ($noteId): $e',
        st,
      );
    }
  }
}
