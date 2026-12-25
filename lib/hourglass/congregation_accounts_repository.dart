import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../core/sync_timestamp.dart';
import '../database/app_database.dart';
import 'congregation_accounts_models.dart';

/// Resultado da geração do arquivo ZIP das contas da congregação.
class CongregationAuditZipResult {
  final Uint8List zipBytes;
  final int includedFiles;
  final List<String> missingMandatoryItems;
  final List<String> missingBinaryFiles;

  const CongregationAuditZipResult({
    required this.zipBytes,
    required this.includedFiles,
    required this.missingMandatoryItems,
    required this.missingBinaryFiles,
  });
}

/// Repositório Offline-First + E2EE para o módulo Contas da Congregação (S-27b-T Ba 2/26).
///
/// - Metadados sincronizados via slice dedicado em `knowledge_notes`
///   (`hourglass-cong-accounts-v1`).
/// - Bytes dos documentos (PDFs, comprovantes, extratos, planilhas) armazenados em
///   `app_kv_store` (`cong_acc_doc_<id>`) para visualização, assinatura e exportação ZIP
///   100% offline em Web/iOS/Windows/Linux/macOS (sem `dart:io`).
class CongregationAccountsRepository {
  static const String sliceId = 'hourglass-cong-accounts-v1';
  static const String category = 'hourglass_cong_accounts';
  static const String docBytesKeyPrefix = 'cong_acc_doc_';
  static const int webWarningSizeBytes = 4 * 1024 * 1024; // 4 MiB

  final AppDatabase db;
  final Uuid _uuid = const Uuid();

  CongregationAccountsRepository({required this.db});

  Stream<CongregationAccountsState> watchState() {
    return (db.select(db.knowledgeNotes)
          ..where((t) => t.id.equals(sliceId) & t.deletedAt.isNull()))
        .watchSingleOrNull()
        .map((row) => CongregationAccountsState.decodeSafe(row?.content));
  }

  Future<CongregationAccountsState> loadState() async {
    final row =
        await (db.select(db.knowledgeNotes)
              ..where((t) => t.id.equals(sliceId) & t.deletedAt.isNull()))
            .getSingleOrNull();
    return CongregationAccountsState.decodeSafe(row?.content);
  }

  Future<void> saveState(CongregationAccountsState state) async {
    final now = DateTime.now().toUtc();
    final encoded = jsonEncode(state.toJson());
    final existing = await (db.select(
      db.knowledgeNotes,
    )..where((t) => t.id.equals(sliceId))).getSingleOrNull();

    if (existing == null) {
      await db
          .into(db.knowledgeNotes)
          .insert(
            KnowledgeNotesCompanion.insert(
              id: sliceId,
              title: 'Contas da Congregação (S-27b)',
              content: encoded,
              category: const drift.Value(category),
              tags: const drift.Value('["hourglass","contas","s27b"]'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      final inserted = await (db.select(
        db.knowledgeNotes,
      )..where((t) => t.id.equals(sliceId))).getSingle();
      await db
          .into(db.syncQueue)
          .insert(
            SyncQueueCompanion.insert(
              id: _uuid.v4(),
              entityType: 'knowledge_notes',
              entityId: sliceId,
              operation: 'INSERT',
              payload: jsonEncode(
                SyncTimestamp.normalizeMapDates(inserted.toJson()),
              ),
              createdAt: now,
              status: const drift.Value('pending'),
            ),
          );
    } else {
      await (db.update(
        db.knowledgeNotes,
      )..where((t) => t.id.equals(sliceId))).write(
        KnowledgeNotesCompanion(
          content: drift.Value(encoded),
          updatedAt: drift.Value(now),
          deletedAt: const drift.Value(null),
        ),
      );
      final updated = await (db.select(
        db.knowledgeNotes,
      )..where((t) => t.id.equals(sliceId))).getSingle();
      await db
          .into(db.syncQueue)
          .insert(
            SyncQueueCompanion.insert(
              id: _uuid.v4(),
              entityType: 'knowledge_notes',
              entityId: sliceId,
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

  /// Salva os bytes de um documento em `app_kv_store` e retorna o registro atualizado.
  Future<CongregationAccountDoc> addDocument({
    required AccountFolderScope scope,
    required String periodKey,
    required String slotKey,
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
    String notes = '',
    bool signed = false,
  }) async {
    final docId = _uuid.v4();
    await _saveBinaryBytes(docId, bytes);
    final doc = CongregationAccountDoc(
      id: docId,
      scope: scope,
      periodKey: periodKey,
      slotKey: slotKey,
      fileName: fileName,
      mimeType: mimeType,
      sizeBytes: bytes.length,
      uploadedAt: DateTime.now().toUtc(),
      notes: notes,
      signed: signed,
      hasBinary: true,
    );
    final state = await loadState();
    await saveState(state.copyWith(documents: [doc, ...state.documents]));
    return doc;
  }

  /// Substitui os bytes de um documento existente (ex.: após assinar o PDF).
  Future<void> replaceDocumentBytes({
    required String docId,
    required Uint8List newBytes,
    String? newFileName,
    bool? signed,
  }) async {
    await _saveBinaryBytes(docId, newBytes);
    final state = await loadState();
    final updated = state.documents.map((d) {
      if (d.id != docId) return d;
      return d.copyWith(
        sizeBytes: newBytes.length,
        fileName: newFileName ?? d.fileName,
        signed: signed ?? d.signed,
        hasBinary: true,
        uploadedAt: DateTime.now().toUtc(),
      );
    }).toList();
    await saveState(state.copyWith(documents: updated));
  }

  Future<void> updateDocumentMeta({
    required String docId,
    String? notes,
    String? fileName,
    bool? signed,
  }) async {
    final state = await loadState();
    final updated = state.documents.map((d) {
      if (d.id != docId) return d;
      return d.copyWith(
        notes: notes ?? d.notes,
        fileName: fileName ?? d.fileName,
        signed: signed ?? d.signed,
      );
    }).toList();
    await saveState(state.copyWith(documents: updated));
  }

  Future<void> deleteDocument(String docId) async {
    await (db.delete(
      db.appKvStore,
    )..where((t) => t.key.equals('$docBytesKeyPrefix$docId'))).go();
    final state = await loadState();
    final updated = state.documents.where((d) => d.id != docId).toList();
    await saveState(state.copyWith(documents: updated));
  }

  Future<Uint8List?> loadDocumentBytes(String docId) async {
    final row =
        await (db.select(db.appKvStore)
              ..where((t) => t.key.equals('$docBytesKeyPrefix$docId')))
            .getSingleOrNull();
    if (row == null || row.value.isEmpty) return null;
    try {
      return base64Decode(row.value);
    } catch (e, st) {
      AppLogger.warning('Falha ao decodificar anexo de contas ($docId)', e, st);
      return null;
    }
  }

  /// Move todos os documentos de um mês do Arquivo Corrente para o Arquivo de 7 Anos (§ 52 / Ap. F § 2).
  Future<int> archiveMonthTo7Years(String monthKey) async {
    final state = await loadState();
    final sy = CongregationAccountsState.serviceYearForMonth(monthKey)
        .replaceAll(' ', '_');
    int moved = 0;
    final updatedDocs = state.documents.map((d) {
      if (d.scope == AccountFolderScope.currentMonth &&
          d.periodKey == monthKey) {
        moved++;
        return d.copyWith(
          scope: AccountFolderScope.archive7y,
          periodKey: '$sy/$monthKey',
        );
      }
      return d;
    }).toList();
    final remainingMonths = state.currentMonths
        .where((m) => m != monthKey)
        .toList();
    await saveState(
      state.copyWith(
        documents: updatedDocs,
        currentMonths: remainingMonths.isEmpty
            ? CongregationAccountsState.defaultCurrentMonths()
            : remainingMonths,
      ),
    );
    return moved;
  }

  /// Restaura um mês do Arquivo de 7 anos de volta ao Arquivo Corrente.
  Future<int> restoreMonthFromArchive(String serviceYearAndMonth) async {
    final parts = serviceYearAndMonth.split('/');
    final monthKey = parts.length > 1 ? parts.last : parts.first;
    final state = await loadState();
    int restored = 0;
    final updatedDocs = state.documents.map((d) {
      if (d.scope == AccountFolderScope.archive7y &&
          d.periodKey == serviceYearAndMonth) {
        restored++;
        return d.copyWith(
          scope: AccountFolderScope.currentMonth,
          periodKey: monthKey,
        );
      }
      return d;
    }).toList();
    final months = <String>{monthKey, ...state.currentMonths}.toList()
      ..sort((a, b) => b.compareTo(a));
    await saveState(
      state.copyWith(documents: updatedDocs, currentMonths: months),
    );
    return restored;
  }

  /// Gera pacote `.zip` organizado segundo S-27b-T Ba 2/26 para Verificação / Viajante.
  Future<CongregationAuditZipResult> exportAuditZipBytes({
    List<String>? monthsFilter,
    bool includePermanent = true,
    bool includeArchive7Years = false,
  }) async {
    final state = await loadState();
    final monthsIncluded =
        (monthsFilter != null && monthsFilter.isNotEmpty)
              ? monthsFilter
              : state.currentMonths
          ..sort();

    final archive = Archive();
    int includedFiles = 0;
    final missingMandatory = <String>[];
    final missingBinary = <String>[];

    // 1. Verificar itens obrigatórios faltantes
    if (includePermanent) {
      final permComp = state.evaluatePermanentCompleteness();
      for (final m in permComp.missingRequiredSlots) {
        missingMandatory.add('Aprovações Permanentes → ${m.title}');
      }
    }
    for (final mk in monthsIncluded) {
      final comp = state.evaluateMonthCompleteness(mk);
      for (final m in comp.missingRequiredSlots) {
        missingMandatory.add('${comp.label} → ${m.title}');
      }
    }

    // 2. Adicionar relatório consolidado na raiz do ZIP
    final reportText = state.buildCompletenessReportText(
      monthsIncluded: monthsIncluded,
    );
    final reportBytes = Uint8List.fromList(utf8.encode(reportText));
    archive.addFile(
      ArchiveFile(
        '00_RELATORIO_COMPLETUDE.txt',
        reportBytes.length,
        reportBytes,
      ),
    );

    final monthlyByKey = {
      for (final s in CongregationAccountsState.monthlySlots) s.key: s,
    };
    final permanentByKey = {
      for (final s in CongregationAccountsState.permanentSlots) s.key: s,
    };

    // 3. Pasta 01 — Arquivo Corrente
    for (final doc in state.documents) {
      if (doc.scope != AccountFolderScope.currentMonth) continue;
      if (!monthsIncluded.contains(doc.periodKey)) continue;
      final folder =
          monthlyByKey[doc.slotKey]?.folderName ?? _sanitize(doc.slotKey);
      final bytes = await loadDocumentBytes(doc.id);
      if (bytes == null || bytes.isEmpty) {
        missingBinary.add('${doc.periodKey}/${doc.fileName}');
        continue;
      }
      final path =
          '01_Arquivo_Corrente/${_sanitize(doc.periodKey)}/$folder/${_sanitizeFileName(doc.fileName)}';
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
      includedFiles++;
    }

    // 4. Pasta 02 — Aprovações Permanentes
    if (includePermanent) {
      for (final doc in state.docsForPermanent()) {
        final folder =
            permanentByKey[doc.slotKey]?.folderName ?? _sanitize(doc.slotKey);
        final bytes = await loadDocumentBytes(doc.id);
        if (bytes == null || bytes.isEmpty) {
          missingBinary.add('Aprovacoes_Permanentes/${doc.fileName}');
          continue;
        }
        final path =
            '02_Aprovacoes_Permanentes/$folder/${_sanitizeFileName(doc.fileName)}';
        archive.addFile(ArchiveFile(path, bytes.length, bytes));
        includedFiles++;
      }
    }

    // 5. Pasta 03 — Arquivo 7 Anos
    if (includeArchive7Years) {
      for (final doc in state.docsForArchive()) {
        final folder =
            monthlyByKey[doc.slotKey]?.folderName ??
            permanentByKey[doc.slotKey]?.folderName ??
            _sanitize(doc.slotKey);
        final bytes = await loadDocumentBytes(doc.id);
        if (bytes == null || bytes.isEmpty) {
          missingBinary.add('Arquivo_7_Anos/${doc.periodKey}/${doc.fileName}');
          continue;
        }
        final safePeriod = doc.periodKey
            .split('/')
            .map(_sanitize)
            .where((e) => e.isNotEmpty)
            .join('/');
        final path =
            '03_Arquivo_7_Anos/$safePeriod/$folder/${_sanitizeFileName(doc.fileName)}';
        archive.addFile(ArchiveFile(path, bytes.length, bytes));
        includedFiles++;
      }
    }

    final encoded = ZipEncoder().encode(archive);
    return CongregationAuditZipResult(
      zipBytes: Uint8List.fromList(encoded),
      includedFiles: includedFiles,
      missingMandatoryItems: missingMandatory,
      missingBinaryFiles: missingBinary,
    );
  }

  Future<void> _saveBinaryBytes(String docId, Uint8List bytes) async {
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion(
            key: drift.Value('$docBytesKeyPrefix$docId'),
            value: drift.Value(base64Encode(bytes)),
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
  }

  static String _sanitize(String raw) => raw
      .trim()
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
      .replaceAll(RegExp(r'_+'), '_');

  static String _sanitizeFileName(String raw) {
    final clean = raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    return clean.isEmpty ? 'documento' : clean;
  }
}
