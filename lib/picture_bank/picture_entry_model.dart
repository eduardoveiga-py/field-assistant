import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';

import '../core/tag_normalizer.dart';
import '../database/app_database.dart';
import '../sync/synced_kv_bridge.dart';

/// Modelo de gravura/foto teocrática do Banco de Gravuras
class PictureEntry {
  final String id;
  final String caption;
  final List<String> tags;
  final String
  imageData; // Caminho de arquivo local, URL ou Base64 (data:image/...)
  final String? category;
  final DateTime createdAt;
  final DateTime updatedAt;

  const PictureEntry({
    required this.id,
    required this.caption,
    required this.tags,
    required this.imageData,
    this.category,
    required this.createdAt,
    required this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'caption': caption,
    'tags': tags,
    'imageData': imageData,
    'category': category,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory PictureEntry.fromJson(Map<String, dynamic> json) => PictureEntry(
    id: json['id'] as String? ?? const Uuid().v4(),
    caption: json['caption'] as String? ?? '(Sem legenda)',
    tags: TagNormalizer.normalizeList(
      (json['tags'] as List<dynamic>?)?.map((e) => e.toString()) ?? const [],
    ),
    imageData: json['imageData'] as String? ?? '',
    category: json['category'] as String?,
    createdAt: json['createdAt'] != null
        ? DateTime.tryParse(json['createdAt'] as String) ?? DateTime.now()
        : DateTime.now(),
    updatedAt: json['updatedAt'] != null
        ? DateTime.tryParse(json['updatedAt'] as String) ?? DateTime.now()
        : DateTime.now(),
  );

  PictureEntry copyWith({
    String? id,
    String? caption,
    List<String>? tags,
    String? imageData,
    String? category,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return PictureEntry(
      id: id ?? this.id,
      caption: caption ?? this.caption,
      tags: tags ?? this.tags,
      imageData: imageData ?? this.imageData,
      category: category ?? this.category,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Gerenciador com persistência local de gravuras no Drift (AppKvStore)
class PictureBankManager {
  static const String _kvKey = 'picture_bank_entries_v1';
  static const String skipSeedKvKey = 'picture_bank_skip_seed';
  static const String deletedIdsKvKey = 'picture_bank_deleted_ids_v1';

  static const Set<String> legacyPlaceholderSeedIds = {
    'seed_pic_1',
    'seed_pic_2',
    'seed_pic_3',
  };

  static bool isLegacyPlaceholderSeed(PictureEntry entry) {
    final cleanData = entry.imageData.trim();
    return legacyPlaceholderSeedIds.contains(entry.id) &&
        cleanData.startsWith('assets/images/placeholder_');
  }

  static Future<Set<String>> _loadDeletedIds(AppDatabase db) async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(deletedIdsKvKey))).getSingleOrNull();
    if (row == null || row.value.trim().isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(row.value);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toSet();
      }
    } catch (_) {}
    return <String>{};
  }

  static Future<void> _saveDeletedIds(AppDatabase db, Set<String> ids) async {
    final sorted = ids.map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
      ..sort();
    final encoded = jsonEncode(sorted);
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: deletedIdsKvKey,
            value: encoded,
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
    await SyncedKvBridge.publishKvChange(
      db,
      key: deletedIdsKvKey,
      value: encoded,
    );
  }

  static Future<void> _markSkipSeed(AppDatabase db) async {
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: skipSeedKvKey,
            value: 'true',
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
    await SyncedKvBridge.publishKvChange(db, key: skipSeedKvKey, value: 'true');
  }

  /// Carrega todas as gravuras armazenadas (sem recriar imagens placeholder residuais).
  static Future<List<PictureEntry>> loadPictures(AppDatabase db) async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(_kvKey))).getSingleOrNull();

    if (row == null || row.value.isEmpty) {
      return [];
    }

    try {
      final decoded = jsonDecode(row.value);
      if (decoded is List) {
        final deletedIds = await _loadDeletedIds(db);
        final list = <PictureEntry>[];
        final removedPlaceholderIds = <String>{};
        for (final raw in decoded) {
          final entry = PictureEntry.fromJson(
            Map<String, dynamic>.from(raw as Map),
          );
          if (deletedIds.contains(entry.id)) continue;
          if (isLegacyPlaceholderSeed(entry)) {
            removedPlaceholderIds.add(entry.id);
            continue;
          }
          list.add(entry);
        }
        if (removedPlaceholderIds.isNotEmpty) {
          await _saveDeletedIds(db, {...deletedIds, ...removedPlaceholderIds});
          await _markSkipSeed(db);
          await saveAll(db, list);
        }
        list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return list;
      }
    } catch (_) {}
    return [];
  }

  /// Remove explicitamente todas as gravuras placeholder/holder legadas e registra tombstones E2EE.
  static Future<int> purgePlaceholderSeedPictures(AppDatabase db) async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(_kvKey))).getSingleOrNull();
    final deletedIds = await _loadDeletedIds(db);
    var removedCount = 0;
    final kept = <PictureEntry>[];
    final nextDeleted = <String>{...deletedIds, ...legacyPlaceholderSeedIds};

    if (row != null && row.value.isNotEmpty) {
      try {
        final decoded = jsonDecode(row.value);
        if (decoded is List) {
          for (final raw in decoded) {
            final entry = PictureEntry.fromJson(
              Map<String, dynamic>.from(raw as Map),
            );
            if (isLegacyPlaceholderSeed(entry) ||
                entry.imageData.trim().startsWith(
                  'assets/images/placeholder_',
                )) {
              nextDeleted.add(entry.id);
              removedCount++;
              continue;
            }
            if (!nextDeleted.contains(entry.id)) {
              kept.add(entry);
            }
          }
        }
      } catch (_) {}
    }

    await _saveDeletedIds(db, nextDeleted);
    await _markSkipSeed(db);
    await saveAll(db, kept);
    return removedCount;
  }

  /// Salva todas as gravuras em lote
  static Future<void> saveAll(AppDatabase db, List<PictureEntry> list) async {
    final normalizedList = list
        .map((p) => p.copyWith(tags: TagNormalizer.normalizeList(p.tags)))
        .toList();
    final encoded = jsonEncode(normalizedList.map((p) => p.toJson()).toList());
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: _kvKey,
            value: encoded,
            updatedAt: drift.Value(DateTime.now()),
          ),
        );
    await SyncedKvBridge.publishKvChange(db, key: _kvKey, value: encoded);
  }

  /// Adiciona ou edita uma gravura
  static Future<void> savePicture(AppDatabase db, PictureEntry entry) async {
    final deletedIds = await _loadDeletedIds(db);
    if (deletedIds.remove(entry.id)) {
      await _saveDeletedIds(db, deletedIds);
    }
    final existing = await loadPictures(db);
    final map = {for (final p in existing) p.id: p};
    map[entry.id] = entry;

    final list = map.values.toList();
    list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    await saveAll(db, list);
  }

  /// Remove uma gravura do banco e grava tombstone E2EE para impedir ressurreição
  static Future<void> deletePicture(AppDatabase db, String id) async {
    final deletedIds = await _loadDeletedIds(db);
    deletedIds.add(id);
    await _saveDeletedIds(db, deletedIds);
    await _markSkipSeed(db);
    final existing = await loadPictures(db);
    final filtered = existing.where((p) => p.id != id).toList();
    await saveAll(db, filtered);
  }
}
