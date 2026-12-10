import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';

import '../../core/app_logger.dart';
import '../../database/app_database.dart';
import '../../sync/synced_kv_bridge.dart';
import '../models/translation_models.dart';
import '../ticuna_unicode_helper.dart';
import 'translation_assistant_service.dart';

/// Repositório Offline-First de Documentos de Tradução e Memória de Tradução (TM).
/// Persiste localmente em `AppKvStore` e publica alterações em `SyncedKvBridge`
/// para sincronização E2EE entre dispositivos sem perda de histórico.
class TranslationRepository {
  static const String indexKvKey = 'translation_docs_index_v1';
  static const String tmKvKey = 'translation_tm_v1';
  static const String docKeyPrefix = 'translation_doc_';
  static const int maxTmEntries = 2500;

  final AppDatabase db;
  final Uuid _uuid = const Uuid();

  TranslationRepository(this.db);

  static String docKey(String docId) => '$docKeyPrefix$docId';

  Stream<List<TranslationDocumentSummary>> watchDocumentSummaries({
    String? targetLanguageId,
  }) {
    return (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(indexKvKey))).watchSingleOrNull().map((row) {
      final list = _decodeSummaries(row?.value)
          .where((s) => !s.isDeleted)
          .where(
            (s) =>
                targetLanguageId == null ||
                s.targetLanguageId == targetLanguageId,
          )
          .toList();
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return list;
    });
  }

  Stream<List<TranslationMemoryEntry>> watchTranslationMemory({
    String? targetLanguageId,
  }) {
    return (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(tmKvKey))).watchSingleOrNull().map((row) {
      final list = _decodeTm(row?.value)
          .where(
            (e) =>
                targetLanguageId == null ||
                e.targetLanguageId == targetLanguageId,
          )
          .toList();
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return list;
    });
  }

  Future<List<TranslationDocumentSummary>> loadDocumentSummaries() async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(indexKvKey))).getSingleOrNull();
    return _decodeSummaries(row?.value).where((s) => !s.isDeleted).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  Future<TranslationDocument?> loadDocument(String id) async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(docKey(id)))).getSingleOrNull();
    if (row == null || row.value.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(row.value);
      if (decoded is Map) {
        return TranslationDocument.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (e, st) {
      AppLogger.warning(
        'Falha ao decodificar documento de tradução ($id)',
        e,
        st,
      );
    }
    return null;
  }

  Future<List<TranslationMemoryEntry>> loadTranslationMemory() async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(tmKvKey))).getSingleOrNull();
    return _decodeTm(row?.value);
  }

  /// Salva o documento e alimenta automaticamente a Memória de Tradução (TM)
  /// com os segmentos traduzidos.
  Future<TranslationDocument> saveDocument(
    TranslationDocument doc, {
    bool updateTranslationMemory = true,
  }) async {
    final now = DateTime.now().toUtc();
    final normalizedSegments = [
      for (final seg in doc.segments)
        doc.targetLanguageId == 'tca' && seg.translatedText.isNotEmpty
            ? seg.copyWith(
                translatedText: TicunaUnicodeHelper.normalize(
                  seg.translatedText,
                ),
              )
            : seg,
    ];
    final cleanDoc = doc.copyWith(
      segments: normalizedSegments,
      references: TranslationAssistantService.extractAllReferences(
        doc.copyWith(segments: normalizedSegments),
      ),
      updatedAt: now,
    );

    final encodedDoc = jsonEncode(cleanDoc.toJson());
    await _saveKv(docKey(cleanDoc.id), encodedDoc);

    // Atualiza índice de resumos
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(indexKvKey))).getSingleOrNull();
    final existing = _decodeSummaries(row?.value);
    final summary = TranslationDocumentSummary.fromDocument(cleanDoc);
    final nextSummaries = [
      for (final item in existing)
        if (item.id != cleanDoc.id) item,
      summary,
    ];
    await _saveKv(
      indexKvKey,
      jsonEncode(nextSummaries.map((e) => e.toJson()).toList()),
    );

    if (updateTranslationMemory) {
      await _recordSegmentsToTm(cleanDoc);
    }

    return cleanDoc;
  }

  Future<void> deleteDocument(String id) async {
    final now = DateTime.now().toUtc();
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(indexKvKey))).getSingleOrNull();
    final existing = _decodeSummaries(row?.value);
    final nextSummaries = <TranslationDocumentSummary>[];
    var found = false;
    for (final item in existing) {
      if (item.id == id) {
        found = true;
        nextSummaries.add(
          TranslationDocumentSummary(
            id: item.id,
            title: item.title,
            documentType: item.documentType,
            targetLanguageId: item.targetLanguageId,
            totalSegments: item.totalSegments,
            translatedSegments: item.translatedSegments,
            reviewedSegments: item.reviewedSegments,
            coverJson: item.coverJson,
            updatedAt: now,
            isDeleted: true,
          ),
        );
      } else {
        nextSummaries.add(item);
      }
    }
    if (!found) {
      nextSummaries.add(
        TranslationDocumentSummary(
          id: id,
          title: '',
          documentType: 'geral',
          targetLanguageId: 'tca',
          totalSegments: 0,
          translatedSegments: 0,
          reviewedSegments: 0,
          updatedAt: now,
          isDeleted: true,
        ),
      );
    }
    await _saveKv(
      indexKvKey,
      jsonEncode(nextSummaries.map((e) => e.toJson()).toList()),
    );
    await (db.delete(
      db.appKvStore,
    )..where((t) => t.key.equals(docKey(id)))).go();
    await SyncedKvBridge.publishKvDelete(db, key: docKey(id));
  }

  Future<void> _recordSegmentsToTm(TranslationDocument doc) async {
    final translated = doc.segments.where(
      (s) =>
          s.sourceText.trim().length >= 3 &&
          s.translatedText.trim().isNotEmpty &&
          s.kind != TranslationSegmentKind.timing,
    );
    if (translated.isEmpty) return;

    final current = await loadTranslationMemory();
    final byKey = <String, TranslationMemoryEntry>{};
    for (final entry in current) {
      final k =
          '${entry.targetLanguageId}|${TranslationAssistantService.normalizePt(entry.sourceText)}';
      byKey[k] = entry;
    }

    var changed = false;
    final now = DateTime.now().toUtc();
    for (final seg in translated) {
      final src = seg.sourceText.trim();
      final tr = seg.translatedText.trim();
      final k =
          '${doc.targetLanguageId}|${TranslationAssistantService.normalizePt(src)}';
      final prev = byKey[k];
      if (prev == null) {
        byKey[k] = TranslationMemoryEntry(
          id: _uuid.v4(),
          sourceText: src,
          targetText: tr,
          targetLanguageId: doc.targetLanguageId,
          documentTitle: doc.title,
          usageCount: 1,
          updatedAt: now,
        );
        changed = true;
      } else if (prev.targetText.trim() != tr) {
        byKey[k] = prev.copyWith(
          targetText: tr,
          documentTitle: doc.title,
          usageCount: prev.usageCount + 1,
          updatedAt: now,
        );
        changed = true;
      }
    }

    if (!changed) return;
    final list = byKey.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final trimmed = list.length > maxTmEntries
        ? list.sublist(0, maxTmEntries)
        : list;
    await _saveKv(tmKvKey, jsonEncode(trimmed.map((e) => e.toJson()).toList()));
  }

  Future<void> deleteTmEntry(String entryId) async {
    final current = await loadTranslationMemory();
    final next = current.where((e) => e.id != entryId).toList();
    await _saveKv(tmKvKey, jsonEncode(next.map((e) => e.toJson()).toList()));
  }

  Future<void> _saveKv(String key, String value) async {
    final now = DateTime.now().toUtc();
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: key,
            value: value,
            updatedAt: drift.Value(now),
          ),
        );
    await SyncedKvBridge.publishKvChange(db, key: key, value: value);
  }

  static List<TranslationDocumentSummary> _decodeSummaries(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map(
              (e) => TranslationDocumentSummary.fromJson(
                Map<String, dynamic>.from(e),
              ),
            )
            .where((s) => s.id.isNotEmpty)
            .toList();
      }
    } catch (e, st) {
      AppLogger.debug('Falha ao decodificar índice de traduções: $e', st);
    }
    return const [];
  }

  static List<TranslationMemoryEntry> _decodeTm(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map(
              (e) =>
                  TranslationMemoryEntry.fromJson(Map<String, dynamic>.from(e)),
            )
            .where((e) => e.sourceText.trim().isNotEmpty)
            .toList();
      }
    } catch (e, st) {
      AppLogger.debug('Falha ao decodificar Memória de Tradução: $e', st);
    }
    return const [];
  }
}
