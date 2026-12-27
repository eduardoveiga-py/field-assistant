import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../database/app_database.dart';
import '../sync/synced_kv_bridge.dart';

/// Assinatura ou rubrica desenhada pelo usuário e salva para reaproveitamento em PDFs.
class SavedSignature {
  final String id;
  final String name;
  final String pngBase64;
  final bool isInitials;
  final DateTime updatedAt;

  const SavedSignature({
    required this.id,
    required this.name,
    required this.pngBase64,
    this.isInitials = false,
    required this.updatedAt,
  });

  Uint8List? decodeBytes() {
    if (pngBase64.isEmpty) return null;
    try {
      return base64Decode(pngBase64);
    } catch (e, st) {
      AppLogger.warning('Falha ao decodificar assinatura salva "$name"', e, st);
      return null;
    }
  }

  SavedSignature copyWith({
    String? id,
    String? name,
    String? pngBase64,
    bool? isInitials,
    DateTime? updatedAt,
  }) {
    return SavedSignature(
      id: id ?? this.id,
      name: name ?? this.name,
      pngBase64: pngBase64 ?? this.pngBase64,
      isInitials: isInitials ?? this.isInitials,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'pngBase64': pngBase64,
    'isInitials': isInitials,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  factory SavedSignature.fromJson(Map<String, dynamic> json) {
    return SavedSignature(
      id: json['id']?.toString() ?? const Uuid().v4(),
      name: json['name']?.toString().trim().isNotEmpty == true
          ? json['name'].toString().trim()
          : 'Assinatura',
      pngBase64: json['pngBase64']?.toString() ?? '',
      isInitials: json['isInitials'] == true,
      updatedAt:
          DateTime.tryParse(json['updatedAt']?.toString() ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
    );
  }
}

/// Repositório offline-first + sincronizado via E2EE (`SyncedKvBridge`)
/// para assinaturas e rubricas salvas pelo usuário.
class SavedSignaturesStore {
  SavedSignaturesStore._();

  static const String kvKey = 'user_saved_signatures_v1';
  static const Uuid _uuid = Uuid();

  static Future<List<SavedSignature>> loadAll(AppDatabase db) async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(kvKey))).getSingleOrNull();
    if (row == null || row.value.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(row.value);
      if (decoded is! List) return const [];
      final list = <SavedSignature>[];
      for (final item in decoded) {
        if (item is Map) {
          final sig = SavedSignature.fromJson(Map<String, dynamic>.from(item));
          if (sig.pngBase64.isNotEmpty) list.add(sig);
        }
      }
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return list;
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao ler assinaturas salvas do banco local',
        e,
        st,
      );
      return const [];
    }
  }

  static Future<void> saveAll(
    AppDatabase db,
    List<SavedSignature> items,
  ) async {
    final encoded = jsonEncode(items.map((e) => e.toJson()).toList());
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion(
            key: const drift.Value(kvKey),
            value: drift.Value(encoded),
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
    await SyncedKvBridge.publishKvChange(db, key: kvKey, value: encoded);
  }

  static Future<SavedSignature> addSignature(
    AppDatabase db, {
    required String name,
    required Uint8List pngBytes,
    bool isInitials = false,
  }) async {
    final current = List<SavedSignature>.from(await loadAll(db));
    final created = SavedSignature(
      id: _uuid.v4(),
      name: name.trim().isEmpty
          ? (isInitials ? 'Rubrica' : 'Assinatura')
          : name.trim(),
      pngBase64: base64Encode(pngBytes),
      isInitials: isInitials,
      updatedAt: DateTime.now().toUtc(),
    );
    current.insert(0, created);
    await saveAll(db, current);
    return created;
  }

  static Future<void> renameSignature(
    AppDatabase db, {
    required String id,
    required String newName,
  }) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final current = await loadAll(db);
    final updated = current
        .map(
          (s) => s.id == id
              ? s.copyWith(name: trimmed, updatedAt: DateTime.now().toUtc())
              : s,
        )
        .toList();
    await saveAll(db, updated);
  }

  static Future<void> deleteSignature(AppDatabase db, String id) async {
    final current = await loadAll(db);
    final updated = current.where((s) => s.id != id).toList();
    await saveAll(db, updated);
  }
}
