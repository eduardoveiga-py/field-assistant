import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../core/sync_timestamp.dart';
import '../database/app_database.dart';
import '../database/repository.dart';
import '../sync/media_bytes.dart';
import '../sync/supabase_sync_service.dart';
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

/// Repositório Offline-First + E2EE Multi-dispositivo para Contas da Congregação (S-27b-T Ba 2/26).
///
/// - Metadados sincronizados via slice dedicado em `knowledge_notes` (`hourglass-cong-accounts-v1`).
/// - Binários (PDFs, imagens, comprovantes, planilhas) salvos localmente em `app_kv_store`
///   (`doc_bytes_<id>`) **E** registrados em `knowledge_documents` (`category: 'hourglass_cong_account'`)
///   + `sync_queue`, reutilizando o pipeline E2EE AES-256-GCM já existente do app (`knowledge_vault`
///   / Google Drive cifrado) para sincronização simultânea entre iPad, iPhone, PC PWA e Desktop!
class CongregationAccountsRepository {
  static const String sliceId = 'hourglass-cong-accounts-v1';
  static const String category = 'hourglass_cong_accounts';
  static const String docCategory = 'hourglass_cong_account';
  static const String docBytesKeyPrefix = 'doc_bytes_';
  static const String origDocBytesKeyPrefix = 'doc_orig_bytes_';
  static const String legacyDocBytesKeyPrefix = 'cong_acc_doc_';
  static const int webWarningSizeBytes = 4 * 1024 * 1024; // 4 MiB

  /// Cache em RAM de sessão para PDFs > 4 MiB na Web/PWA (evita estourar cota IndexedDB/Safari).
  static final Map<String, Uint8List> _sessionOrigCache = {};

  final AppDatabase db;
  final Future<String> Function()? documentsDirectoryProvider;
  final Uuid _uuid = const Uuid();
  String? lastLoadError;

  CongregationAccountsRepository({
    required this.db,
    this.documentsDirectoryProvider,
  });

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
      await _enqueueKnowledgeNoteSync(inserted, 'INSERT', now);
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
      await _enqueueKnowledgeNoteSync(updated, 'UPDATE', now);
    }
  }

  Future<void> _enqueueKnowledgeNoteSync(
    KnowledgeNoteEntry entry,
    String op,
    DateTime now,
  ) async {
    await db
        .into(db.syncQueue)
        .insert(
          SyncQueueCompanion.insert(
            id: _uuid.v4(),
            entityType: 'knowledge_notes',
            entityId: entry.id,
            operation: op,
            payload: jsonEncode(
              SyncTimestamp.normalizeMapDates(entry.toJson()),
            ),
            createdAt: now,
            status: const drift.Value('pending'),
          ),
        );
  }

  Future<void> _upsertSyncedKnowledgeDocument({
    required String docId,
    required String fileName,
    required String fileType,
    required int fileSize,
    required String periodKey,
    required String slotKey,
    required String notes,
    bool deleted = false,
    bool resetFilePathToVirtual = false,
  }) async {
    final now = DateTime.now().toUtc();
    final existing = await (db.select(
      db.knowledgeDocuments,
    )..where((t) => t.id.equals(docId))).getSingleOrNull();

    if (existing == null) {
      await db
          .into(db.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: docId,
              title: fileName,
              fileName: fileName,
              fileType: fileType,
              fileSize: fileSize,
              filePath: 'doc_bytes://$docId',
              description: drift.Value(notes),
              tags: drift.Value(
                jsonEncode(['hourglass_contas', 's27b', periodKey, slotKey]),
              ),
              category: const drift.Value(docCategory),
              createdAt: now,
              updatedAt: now,
              deletedAt: deleted ? drift.Value(now) : const drift.Value(null),
            ),
          );
      final inserted = await (db.select(
        db.knowledgeDocuments,
      )..where((t) => t.id.equals(docId))).getSingle();
      await db
          .into(db.syncQueue)
          .insert(
            SyncQueueCompanion.insert(
              id: _uuid.v4(),
              entityType: 'knowledge_documents',
              entityId: docId,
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
        db.knowledgeDocuments,
      )..where((t) => t.id.equals(docId))).write(
        KnowledgeDocumentsCompanion(
          title: drift.Value(fileName),
          fileName: drift.Value(fileName),
          fileType: drift.Value(fileType),
          fileSize: drift.Value(fileSize),
          filePath: resetFilePathToVirtual
              ? drift.Value('doc_bytes://$docId')
              : const drift.Value.absent(),
          description: drift.Value(notes),
          updatedAt: drift.Value(now),
          deletedAt: deleted ? drift.Value(now) : const drift.Value(null),
          revision: drift.Value(existing.revision + 1),
        ),
      );
      final updated = await (db.select(
        db.knowledgeDocuments,
      )..where((t) => t.id.equals(docId))).getSingle();
      await db
          .into(db.syncQueue)
          .insert(
            SyncQueueCompanion.insert(
              id: _uuid.v4(),
              entityType: 'knowledge_documents',
              entityId: docId,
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

  /// Adiciona um documento com **renomeação padronizada S-27b** e enfileira
  /// automaticamente para sincronização E2EE multi-dispositivo!
  Future<CongregationAccountDoc> addDocument({
    required AccountFolderScope scope,
    required String periodKey,
    required String slotKey,
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
    String notes = '',
    bool signed = false,
    bool autoRename = true,
    Map<String, dynamic>? sourceMeta,
  }) async {
    final state = await loadState();
    final isNewBetelStmt =
        slotKey == 'correspondencia_betel' &&
        CongregationAccountsState.isBetelStatementFileName(fileName);
    final seq =
        state.documents.where((d) {
          if (d.scope != scope ||
              d.normalizedMonthKey !=
                  (periodKey.contains('/')
                      ? periodKey.split('/').last
                      : periodKey) ||
              d.slotKey != slotKey) {
            return false;
          }
          if (slotKey == 'correspondencia_betel') {
            final dOrig = d.originalFileName.isNotEmpty
                ? d.originalFileName
                : d.fileName;
            return CongregationAccountsState.isBetelStatementFileName(dOrig) ==
                isNewBetelStmt;
          }
          return true;
        }).length +
        1;
    final finalName = autoRename
        ? CongregationAccountsState.buildStandardizedFileName(
            scope: scope,
            periodKey: periodKey,
            slotKey: slotKey,
            originalFileName: fileName,
            sequenceNumber: seq,
            signed: signed,
          )
        : fileName;

    final docId = _uuid.v4();
    await _saveBinaryBytes(docId, bytes);
    final ext = _extractExt(finalName);
    await _upsertSyncedKnowledgeDocument(
      docId: docId,
      fileName: finalName,
      fileType: ext,
      fileSize: bytes.length,
      periodKey: periodKey,
      slotKey: slotKey,
      notes: notes,
    );

    final doc = CongregationAccountDoc(
      id: docId,
      scope: scope,
      periodKey: periodKey,
      slotKey: slotKey,
      fileName: finalName,
      originalFileName: fileName,
      mimeType: mimeType,
      sizeBytes: bytes.length,
      uploadedAt: DateTime.now().toUtc(),
      notes: notes,
      signed: signed,
      hasBinary: true,
      sourceMeta: sourceMeta,
    );
    await saveState(state.copyWith(documents: [doc, ...state.documents]));
    return doc;
  }

  /// Substitui os bytes de um documento existente (ex.: após assinar o PDF) e re-sincroniza via E2EE.
  Future<void> replaceDocumentBytes({
    required String docId,
    required Uint8List newBytes,
    String? newFileName,
    bool? signed,
    Map<String, dynamic>? sourceMeta,
  }) async {
    await _saveBinaryBytes(docId, newBytes);
    await (db.delete(
      db.appKvStore,
    )..where((t) => t.key.equals('pending_doc_download_$docId'))).go();
    final state = await loadState();
    CongregationAccountDoc? target;
    final updated = state.documents.map((d) {
      if (d.id != docId) return d;
      final isSigned = signed ?? d.signed;
      var fname = newFileName ?? d.fileName;
      if (isSigned && !fname.toLowerCase().contains('assinado')) {
        final dot = fname.lastIndexOf('.');
        fname = dot != -1
            ? '${fname.substring(0, dot)} (assinado)${fname.substring(dot)}'
            : '$fname (assinado).pdf';
      }
      target = d.copyWith(
        sizeBytes: newBytes.length,
        fileName: fname,
        signed: isSigned,
        hasBinary: true,
        uploadedAt: DateTime.now().toUtc(),
        sourceMeta: sourceMeta ?? d.sourceMeta,
      );
      return target!;
    }).toList();
    if (target != null) {
      await _upsertSyncedKnowledgeDocument(
        docId: docId,
        fileName: target!.fileName,
        fileType: _extractExt(target!.fileName),
        fileSize: newBytes.length,
        periodKey: target!.periodKey,
        slotKey: target!.slotKey,
        notes: target!.notes,
        resetFilePathToVirtual: true,
      );
    }
    // Se o usuário assinou/rubricou um extrato bancário, marca automaticamente
    // `extratoRubricadoSecretario = true` no mês correspondente (§ 5)!
    var updatedLedgers = state.monthlyLedgers;
    if (target != null &&
        target!.signed &&
        target!.slotKey == 'extratos_bancarios' &&
        target!.normalizedMonthKey.length == 7) {
      final mk = target!.normalizedMonthKey;
      final existingLedger =
          updatedLedgers[mk] ?? CongregationMonthlyLedger(monthKey: mk);
      updatedLedgers = Map<String, CongregationMonthlyLedger>.from(
        updatedLedgers,
      )..[mk] = existingLedger.copyWith(extratoRubricadoSecretario: true);
    }
    await saveState(
      state.copyWith(documents: updated, monthlyLedgers: updatedLedgers),
    );
  }

  /// Padroniza os nomes de todos os arquivos já cadastrados conforme S-27b-T Ba 2/26.
  Future<int> standardizeAllFileNames() async {
    final state = await loadState();
    final counters = <String, int>{};
    int changed = 0;
    final updated = <CongregationAccountDoc>[];

    // Percorre em ordem cronológica ascendente para manter _01, _02 estáveis
    final ordered = List<CongregationAccountDoc>.from(state.documents)
      ..sort((a, b) => a.uploadedAt.compareTo(b.uploadedAt));

    for (final d in ordered) {
      final origName = d.originalFileName.isNotEmpty
          ? d.originalFileName
          : d.fileName;
      final subBucket = d.slotKey == 'correspondencia_betel'
          ? (CongregationAccountsState.isBetelStatementFileName(origName)
                ? '|betel_stmt'
                : '|thank_you')
          : '';
      final bucket =
          '${d.scope.id}|${d.normalizedMonthKey}|${d.slotKey}$subBucket';
      final seq = (counters[bucket] ?? 0) + 1;
      counters[bucket] = seq;
      final stdName = CongregationAccountsState.buildStandardizedFileName(
        scope: d.scope,
        periodKey: d.periodKey,
        slotKey: d.slotKey,
        originalFileName: origName,
        sequenceNumber: seq,
        signed: d.signed,
      );
      if (stdName != d.fileName) {
        changed++;
        await _upsertSyncedKnowledgeDocument(
          docId: d.id,
          fileName: stdName,
          fileType: _extractExt(stdName),
          fileSize: d.sizeBytes,
          periodKey: d.periodKey,
          slotKey: d.slotKey,
          notes: d.notes,
        );
      }
      updated.add(d.copyWith(fileName: stdName));
    }

    updated.sort((a, b) => b.uploadedAt.compareTo(a.uploadedAt));
    await saveState(state.copyWith(documents: updated));
    return changed;
  }

  Future<void> updateDocumentMeta({
    required String docId,
    String? notes,
    String? fileName,
    bool? signed,
  }) async {
    final state = await loadState();
    CongregationAccountDoc? target;
    final updated = state.documents.map((d) {
      if (d.id != docId) return d;
      target = d.copyWith(
        notes: notes ?? d.notes,
        fileName: fileName ?? d.fileName,
        signed: signed ?? d.signed,
      );
      return target!;
    }).toList();
    if (target != null) {
      await _upsertSyncedKnowledgeDocument(
        docId: docId,
        fileName: target!.fileName,
        fileType: _extractExt(target!.fileName),
        fileSize: target!.sizeBytes,
        periodKey: target!.periodKey,
        slotKey: target!.slotKey,
        notes: target!.notes,
      );
    }
    // Se o usuário assinou/rubricou um extrato bancário, marca automaticamente
    // `extratoRubricadoSecretario = true` no mês correspondente (§ 5)!
    var updatedLedgers = state.monthlyLedgers;
    if (target != null &&
        target!.signed &&
        target!.slotKey == 'extratos_bancarios' &&
        target!.normalizedMonthKey.length == 7) {
      final mk = target!.normalizedMonthKey;
      final existingLedger =
          updatedLedgers[mk] ?? CongregationMonthlyLedger(monthKey: mk);
      updatedLedgers = Map<String, CongregationMonthlyLedger>.from(
        updatedLedgers,
      )..[mk] = existingLedger.copyWith(extratoRubricadoSecretario: true);
    }
    await saveState(
      state.copyWith(documents: updated, monthlyLedgers: updatedLedgers),
    );
  }

  /// Preserva uma cópia limpa do `S-26` original antes da primeira gravação de Confronto,
  /// permitindo re-editar data/valores infinitas vezes sem pintar tinta sobre tinta!
  Future<void> preserveOriginalBytesIfMissing(
    String docId,
    Uint8List currentBytes,
  ) async {
    final existing = await loadOriginalBytes(docId);
    if (existing != null && existing.isNotEmpty) return;
    _sessionOrigCache[docId] = currentBytes;
    if (!kIsWeb || currentBytes.length <= webWarningSizeBytes) {
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion(
              key: drift.Value('$origDocBytesKeyPrefix$docId'),
              value: drift.Value(base64Encode(currentBytes)),
              updatedAt: drift.Value(DateTime.now().toUtc()),
            ),
          );
    }
  }

  /// Carrega a cópia limpa original (sem Confronto estampado), se existir.
  Future<Uint8List?> loadOriginalBytes(String docId) async {
    final mem = _sessionOrigCache[docId];
    if (mem != null && mem.isNotEmpty) return mem;
    final row =
        await (db.select(db.appKvStore)
              ..where((t) => t.key.equals('$origDocBytesKeyPrefix$docId')))
            .getSingleOrNull();
    if (row != null && row.value.isNotEmpty) {
      try {
        return base64Decode(row.value);
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao decodificar cópia original do S-26 ($docId)',
          e,
          st,
        );
      }
    }
    return null;
  }

  Future<bool> hasOriginalBytes(String docId) async {
    final b = await loadOriginalBytes(docId);
    return b != null && b.isNotEmpty;
  }

  /// Retorna os bytes **textuais originais** para extração/re-extração (evita ler o PDF
  /// rasterizado pós-corte ou pós-rubrica quando o original íntegro está preservado).
  Future<Uint8List?> loadExtractionBytes(
    String docId, {
    bool fetchRemoteIfMissing = false,
  }) async {
    final orig = await loadOriginalBytes(docId);
    if (orig != null && orig.isNotEmpty) return orig;
    return loadDocumentBytes(docId, fetchRemoteIfMissing: fetchRemoteIfMissing);
  }

  /// Restaura o PDF `S-26` original (remove o carimbo de Confronto e mantém a cópia limpa).
  Future<bool> restoreOriginalDocumentBytes(String docId) async {
    final orig = await loadOriginalBytes(docId);
    if (orig == null || orig.isEmpty) return false;
    final state = await loadState();
    final target = state.documents.where((d) => d.id == docId).firstOrNull;
    final restoredName = target == null
        ? 'S-26.pdf'
        : target.fileName
              .replaceAll(RegExp(r'\s*\(Confronto\)', caseSensitive: false), '')
              .trim();
    await replaceDocumentBytes(
      docId: docId,
      newBytes: orig,
      newFileName: restoredName.isEmpty ? 'S-26.pdf' : restoredName,
    );
    return true;
  }

  Future<void> deleteDocument(String docId) async {
    removeCachedWebDocumentBytes(docId);
    _sessionOrigCache.remove(docId);
    await (db.delete(
      db.appKvStore,
    )..where((t) => t.key.equals('$docBytesKeyPrefix$docId'))).go();
    await (db.delete(
      db.appKvStore,
    )..where((t) => t.key.equals('$origDocBytesKeyPrefix$docId'))).go();
    await (db.delete(
      db.appKvStore,
    )..where((t) => t.key.equals('$legacyDocBytesKeyPrefix$docId'))).go();
    await (db.delete(
      db.appKvStore,
    )..where((t) => t.key.equals('pending_doc_download_$docId'))).go();

    final state = await loadState();
    final target = state.documents.where((d) => d.id == docId).firstOrNull;
    if (target != null) {
      await _upsertSyncedKnowledgeDocument(
        docId: docId,
        fileName: target.fileName,
        fileType: _extractExt(target.fileName),
        fileSize: target.sizeBytes,
        periodKey: target.periodKey,
        slotKey: target.slotKey,
        notes: target.notes,
        deleted: true,
      );
    }
    final updated = state.documents.where((d) => d.id != docId).toList();
    await saveState(state.copyWith(documents: updated));
  }

  static bool _isVirtualOrRemotePath(String path) =>
      path.isEmpty ||
      path.startsWith('e2ee://') ||
      path.startsWith('gdrive://') ||
      path.startsWith('doc_bytes://');

  Future<Uint8List?> _readLocalDocumentBytes(String docId) async {
    final webCached = getCachedWebDocumentBytes(docId);
    if (webCached != null && webCached.isNotEmpty) return webCached;

    final docRow = await (db.select(
      db.knowledgeDocuments,
    )..where((t) => t.id.equals(docId))).getSingleOrNull();

    if (docRow != null && !_isVirtualOrRemotePath(docRow.filePath)) {
      try {
        final diskBytes = await readMediaBytes(docRow.filePath);
        if (diskBytes != null && diskBytes.isNotEmpty) {
          cacheWebLargeDocumentBytes(docId, diskBytes);
          return diskBytes;
        }
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao ler anexo de contas em disco (${docRow.filePath})',
          e,
          st,
        );
      }
    }

    // Fallback para rotação de UUID do sandbox (iOS / LiveContainer / reinstalação):
    // procura o mesmo arquivo pelo prefixo docId ou fileName no diretório documents atual.
    if (docRow != null && !kIsWeb && docRow.fileName.trim().isNotEmpty) {
      try {
        final baseDir = documentsDirectoryProvider != null
            ? await documentsDirectoryProvider!()
            : await resolveDefaultDocumentsDir();
        if (baseDir.isNotEmpty) {
          final safeName = _sanitizeFileName(docRow.fileName);
          for (final candidate in [
            '$baseDir/documents/${docId}_$safeName',
            '$baseDir/documents/$safeName',
            '$baseDir/$safeName',
          ]) {
            if (candidate == docRow.filePath) continue;
            final recovered = await readMediaBytes(candidate);
            if (recovered != null && recovered.isNotEmpty) {
              cacheWebLargeDocumentBytes(docId, recovered);
              if (!_isVirtualOrRemotePath(docRow.filePath)) {
                await (db.update(
                  db.knowledgeDocuments,
                )..where((t) => t.id.equals(docId))).write(
                  KnowledgeDocumentsCompanion(filePath: drift.Value(candidate)),
                );
              }
              return recovered;
            }
          }
        }
      } catch (e, st) {
        AppLogger.debug(
          'Fallback de diretório documents falhou para $docId: $e',
          st,
        );
      }
    }

    for (final key in [
      '$docBytesKeyPrefix$docId',
      '$legacyDocBytesKeyPrefix$docId',
    ]) {
      final row = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals(key))).getSingleOrNull();
      if (row != null && row.value.isNotEmpty) {
        try {
          final decoded = base64Decode(row.value);
          if (decoded.isNotEmpty) {
            cacheWebLargeDocumentBytes(docId, decoded);
            return decoded;
          }
        } catch (e, st) {
          AppLogger.warning(
            'Falha ao decodificar anexo de contas ($key)',
            e,
            st,
          );
        }
      }
    }

    return null;
  }

  /// Carrega os bytes de um documento tentando:
  /// 1. Se houver revisão remota mais nova pendente (`pending_doc_download_<id>`)
  ///    e `fetchRemoteIfMissing == true`, baixa a versão atual primeiro;
  /// 2. Cache RAM de sessão (arquivos grandes Web > 4 MiB e leituras rápidas);
  /// 3. Arquivo salvo em disco em `knowledge_documents.filePath` (iOS/Android/Desktop);
  /// 4. `app_kv_store` (`doc_bytes_<id>` / legado `cong_acc_doc_<id>`);
  /// 5. Download sob demanda cifrado via E2EE (Google Drive `appDataFolder` com
  ///    descoberta auto-curativa ou legado Supabase Storage).
  Future<Uint8List?> loadDocumentBytes(
    String docId, {
    bool fetchRemoteIfMissing = false,
    SupabaseSyncService? syncService,
  }) async {
    lastLoadError = null;
    final pendingRow =
        await (db.select(db.appKvStore)
              ..where((t) => t.key.equals('pending_doc_download_$docId')))
            .getSingleOrNull();
    final hasNewerRemotePending = pendingRow != null;

    if (fetchRemoteIfMissing && hasNewerRemotePending) {
      final downloaded = await _fetchRemoteDocBytes(
        docId,
        syncService: syncService,
      );
      if (downloaded != null && downloaded.isNotEmpty) {
        return downloaded;
      }
    }

    final local = await _readLocalDocumentBytes(docId);
    if (local != null && local.isNotEmpty) {
      return local;
    }

    if (fetchRemoteIfMissing && !hasNewerRemotePending) {
      return _fetchRemoteDocBytes(docId, syncService: syncService);
    }
    return null;
  }

  Future<Uint8List?> _fetchRemoteDocBytes(
    String docId, {
    SupabaseSyncService? syncService,
  }) async {
    try {
      final effectiveSync =
          syncService ??
          SupabaseSyncService(db: db, repository: AppRepository(db));
      final ok = await effectiveSync.downloadEncryptedMediaOnDemand(
        tableName: 'knowledge_documents',
        entityId: docId,
      );
      if (ok) {
        final refreshed = await _readLocalDocumentBytes(docId);
        if (refreshed != null && refreshed.isNotEmpty) {
          lastLoadError = null;
          return refreshed;
        }
        lastLoadError = 'O arquivo foi baixado, mas não pôde ser lido do armazenamento local neste dispositivo.';
      } else {
        lastLoadError = effectiveSync.lastMediaTransferError ?? 'Arquivo ainda não encontrado na nuvem E2EE nem no Google Drive padrão.';
      }
    } catch (e, st) {
      lastLoadError = 'Falha ao baixar anexo E2EE: $e';
      AppLogger.warning(
        'Falha ao baixar anexo E2EE sob demanda ($docId)',
        e,
        st,
      );
    }
    return null;
  }

  /// Arquiva um mês no Arquivo de 7 Anos (§ 52 / Ap. F § 2) **mantendo-o visível
  /// no Arquivo Corrente** com o selo `Arquivado (7 anos)`!
  Future<int> archiveMonthTo7Years(String monthKey) async {
    final state = await loadState();
    int count = 0;
    for (final d in state.documents) {
      if (d.scope != AccountFolderScope.permanent &&
          d.normalizedMonthKey == monthKey) {
        count++;
      }
    }
    final archived = <String>{...state.archivedMonthKeys, monthKey};
    final months = <String>{...state.currentMonths, monthKey}.toList()
      ..sort((a, b) => b.compareTo(a));
    await saveState(
      state.copyWith(archivedMonthKeys: archived, currentMonths: months),
    );
    return count;
  }

  /// Desarquiva um mês (remove do selo `Arquivado (7 anos)`).
  Future<int> restoreMonthFromArchive(String serviceYearAndMonth) async {
    final monthKey = serviceYearAndMonth.contains('/')
        ? serviceYearAndMonth.split('/').last
        : serviceYearAndMonth;
    final state = await loadState();
    int restored = 0;
    final updatedDocs = state.documents.map((d) {
      if (d.scope == AccountFolderScope.archive7y &&
          d.normalizedMonthKey == monthKey) {
        restored++;
        return d.copyWith(
          scope: AccountFolderScope.currentMonth,
          periodKey: monthKey,
        );
      }
      if (d.normalizedMonthKey == monthKey) restored++;
      return d;
    }).toList();
    final archived = Set<String>.from(state.archivedMonthKeys)
      ..remove(monthKey);
    final months = <String>{monthKey, ...state.currentMonths}.toList()
      ..sort((a, b) => b.compareTo(a));
    await saveState(
      state.copyWith(
        documents: updatedDocs,
        archivedMonthKeys: archived,
        currentMonths: months,
      ),
    );
    return restored;
  }

  /// Salva/atualiza o lançamento mensal estruturado (alimenta Saldo Limite automático!).
  Future<void> saveMonthlyLedger(CongregationMonthlyLedger ledger) async {
    final state = await loadState();
    final updated = Map<String, CongregationMonthlyLedger>.from(
      state.monthlyLedgers,
    );
    updated[ledger.monthKey] = ledger;
    await saveState(state.copyWith(monthlyLedgers: updated));
  }

  /// Gera pacote `.zip` completo e organizado segundo S-27b-T Ba 2/26.
  /// Inclui **todos os meses selecionados (mesmo arquivados)** e tenta baixar via E2EE
  /// qualquer arquivo cujo binário ainda não esteja salvo neste dispositivo.
  Future<CongregationAuditZipResult> exportAuditZipBytes({
    List<String>? monthsFilter,
    bool includePermanent = true,
    bool includeArchive7Years = false,
    bool fetchMissingFromCloud = true,
    bool reducedReportForExternalShare = false,
  }) async {
    final state = await loadState();
    final monthsIncluded =
        ((monthsFilter != null && monthsFilter.isNotEmpty)
              ? List<String>.from(monthsFilter)
              : List<String>.from(state.currentMonths))
          ..sort();

    final archive = Archive();
    int includedFiles = 0;
    final missingMandatory = <String>[];
    final missingBinary = <String>[];

    if (includePermanent) {
      final permComp = state.evaluatePermanentCompleteness();
      for (final m in permComp.missingRequiredSlots) {
        missingMandatory.add('Aprovações Permanentes -> ${m.title}');
      }
    }
    for (final mk in monthsIncluded) {
      final comp = state.evaluateMonthCompleteness(mk);
      for (final m in comp.missingRequiredSlots) {
        missingMandatory.add('${comp.label} -> ${m.title}');
      }
    }

    final reportText = reducedReportForExternalShare
        ? 'RELATÓRIO RESUMIDO DE COMPLETUDE (COMPARTILHAMENTO EXTERNO)\n'
              'Meses incluídos: ${monthsIncluded.join(', ')}\n'
              'Itens obrigatórios pendentes: ${missingMandatory.length}\n'
              '${missingMandatory.map((m) => '  • $m').join('\n')}\n'
        : state.buildCompletenessReportText(monthsIncluded: monthsIncluded);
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

    final addedPaths = <String>{};
    final shaEntries = <String>[];
    void addUniqueFile(String rawPath, Uint8List bytes) {
      var candidate = rawPath;
      int n = 2;
      while (addedPaths.contains(candidate)) {
        final dot = rawPath.lastIndexOf('.');
        candidate = dot != -1
            ? '${rawPath.substring(0, dot)}_$n${rawPath.substring(dot)}'
            : '${rawPath}_$n';
        n++;
      }
      addedPaths.add(candidate);
      final digest = sha256.convert(bytes).toString();
      shaEntries.add('$digest  $candidate');
      archive.addFile(ArchiveFile(candidate, bytes.length, bytes));
      includedFiles++;
    }

    // 1. Meses selecionados — S-26, S-30, TO-62 e Extrato na raiz do mês; demais em subpastas simples!
    for (final doc in state.documents) {
      if (doc.scope == AccountFolderScope.permanent) continue;
      final mk = doc.normalizedMonthKey;
      if (!monthsIncluded.contains(mk)) continue;
      final spec = monthlyByKey[doc.slotKey];
      final folder = spec?.folderName ?? _sanitize(doc.slotKey);
      final bytes = await loadDocumentBytes(
        doc.id,
        fetchRemoteIfMissing: fetchMissingFromCloud,
      );
      if (bytes == null || bytes.isEmpty) {
        missingBinary.add('$mk/${doc.fileName}');
        continue;
      }
      final path = (spec != null && spec.storeInMonthRoot) || folder.isEmpty
          ? '01 Arquivo Corrente/$mk/${_sanitizeFileName(doc.fileName)}'
          : '01 Arquivo Corrente/$mk/$folder/${_sanitizeFileName(doc.fileName)}';
      addUniqueFile(path, bytes);
    }

    // 2. Aprovações Permanentes — todos os arquivos juntos na raiz (sem subpastas)
    if (includePermanent) {
      for (final doc in state.docsForPermanent()) {
        final bytes = await loadDocumentBytes(
          doc.id,
          fetchRemoteIfMissing: fetchMissingFromCloud,
        );
        if (bytes == null || bytes.isEmpty) {
          missingBinary.add('Aprovações Permanentes/${doc.fileName}');
          continue;
        }
        final path =
            '02 Aprovações Permanentes/${_sanitizeFileName(doc.fileName)}';
        addUniqueFile(path, bytes);
      }
    }

    // 3. Arquivo de 7 Anos (separado por Ano de Serviço)
    if (includeArchive7Years) {
      for (final doc in state.docsForArchive()) {
        final mk = doc.normalizedMonthKey;
        final sy = CongregationAccountsState.serviceYearForMonth(mk);
        final spec = monthlyByKey[doc.slotKey] ?? permanentByKey[doc.slotKey];
        final folder = spec?.folderName ?? _sanitize(doc.slotKey);
        final bytes = await loadDocumentBytes(
          doc.id,
          fetchRemoteIfMissing: fetchMissingFromCloud,
        );
        if (bytes == null || bytes.isEmpty) {
          missingBinary.add('Arquivo 7 Anos/$sy/$mk/${doc.fileName}');
          continue;
        }
        final path = (spec != null && spec.storeInMonthRoot) || folder.isEmpty
            ? '03 Arquivo 7 Anos/$sy/$mk/${_sanitizeFileName(doc.fileName)}'
            : '03 Arquivo 7 Anos/$sy/$mk/$folder/${_sanitizeFileName(doc.fileName)}';
        addUniqueFile(path, bytes);
      }
    }

    // 4. Manifesto SHA-256 de integridade (prova de autenticidade p/ verificação/viajante)
    final shaBuf = StringBuffer()
      ..writeln('# Manifesto SHA-256 — Contas da Congregação (S-27b)')
      ..writeln('# Gerado em: ${DateTime.now().toUtc().toIso8601String()}');
    for (final line in shaEntries) {
      shaBuf.writeln(line);
    }
    final manifestBody = shaBuf.toString();
    final packageHash = sha256.convert(utf8.encode(manifestBody)).toString();
    shaBuf.writeln('# HASH CONSOLIDADO DO PACOTE: $packageHash');
    final shaBytes = Uint8List.fromList(utf8.encode(shaBuf.toString()));
    archive.addFile(
      ArchiveFile('00_SHA256SUMS.txt', shaBytes.length, shaBytes),
    );

    final encoded = ZipEncoder().encode(archive);
    return CongregationAuditZipResult(
      zipBytes: Uint8List.fromList(encoded),
      includedFiles: includedFiles,
      missingMandatoryItems: missingMandatory,
      missingBinaryFiles: missingBinary,
    );
  }

  Future<void> _saveBinaryBytes(String docId, Uint8List bytes) async {
    cacheWebLargeDocumentBytes(
      docId,
      bytes,
      pin: kIsWeb && bytes.length > webWarningSizeBytes,
    );
    if (!kIsWeb || bytes.length <= webWarningSizeBytes) {
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion(
              key: drift.Value('$docBytesKeyPrefix$docId'),
              value: drift.Value(base64Encode(bytes)),
              updatedAt: drift.Value(DateTime.now().toUtc()),
            ),
          );
    } else {
      AppLogger.warning(
        'Anexo de contas > 4 MiB na Web ($docId, ${bytes.length} bytes): mantido em cache RAM de sessão e enfileirado para upload E2EE.',
      );
    }
  }

  static String _extractExt(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot != -1 && dot < fileName.length - 1) {
      return fileName.substring(dot + 1).toLowerCase();
    }
    return 'pdf';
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
