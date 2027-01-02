import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';

import '../core/app_logger.dart';
import '../database/app_database.dart';
import '../picture_bank/picture_entry_model.dart';
import 'gdrive_e2ee_media_bridge.dart';
import 'media_bytes.dart';
import 'media_sync_preference_service.dart';
import 'supabase_sync_service.dart';

/// Estados canônicos de integridade de um anexo (Adendo A / ADR-016).
enum MediaIntegrityState {
  okLocal('ok_local', 'OK local'),
  okRemoto('ok_remoto', 'OK na nuvem'),
  somenteLocal('somente_local', 'Somente neste aparelho'),
  pendingDriveUpload('pending_drive_upload', 'Aguardando envio ao Drive'),
  ponteiroSemBinario('ponteiro_sem_binario', 'Ponteiro sem binário local'),
  pathOrfao('path_orfao', 'Caminho local órfão'),
  dataUriNaoResolvido('data_uri_nao_resolvido', 'Data URI não persistido'),
  colisaoDeNome('colisao_de_nome', 'Colisão de nome local'),
  localOnlyExplicito('local_only_explicito', 'Somente local (política)'),
  irrecuperavelNesteAparelho(
    'irrecuperavel_neste_aparelho',
    'Indisponível neste aparelho',
  );

  final String code;
  final String label;
  const MediaIntegrityState(this.code, this.label);

  static MediaIntegrityState fromCode(String raw) {
    for (final v in values) {
      if (v.code == raw) return v;
    }
    return MediaIntegrityState.irrecuperavelNesteAparelho;
  }
}

class MediaIntegrityItem {
  final String entityType;
  final String entityId;
  final String label;
  final MediaIntegrityState state;
  final String detail;
  final bool repaired;

  const MediaIntegrityItem({
    required this.entityType,
    required this.entityId,
    required this.label,
    required this.state,
    this.detail = '',
    this.repaired = false,
  });

  Map<String, dynamic> toJson() => {
    'entityType': entityType,
    'entityId': entityId,
    'label': label,
    'state': state.code,
    'detail': detail,
    'repaired': repaired,
  };

  factory MediaIntegrityItem.fromJson(Map<String, dynamic> map) =>
      MediaIntegrityItem(
        entityType: map['entityType']?.toString() ?? '',
        entityId: map['entityId']?.toString() ?? '',
        label: map['label']?.toString() ?? '',
        state: MediaIntegrityState.fromCode(map['state']?.toString() ?? ''),
        detail: map['detail']?.toString() ?? '',
        repaired: map['repaired'] == true,
      );
}

class MediaIntegrityReport {
  static const String kvKey = 'media_integrity_last_report_v1';

  final DateTime checkedAt;
  final Map<String, int> countsByState;
  final int repairedCount;
  final int deferredCount;
  final String? deferredReason;
  final List<MediaIntegrityItem> issues;

  const MediaIntegrityReport({
    required this.checkedAt,
    required this.countsByState,
    required this.repairedCount,
    this.deferredCount = 0,
    this.deferredReason,
    this.issues = const [],
  });

  int countOf(MediaIntegrityState state) => countsByState[state.code] ?? 0;

  int get pendingUploadCount =>
      countOf(MediaIntegrityState.pendingDriveUpload) +
      countOf(MediaIntegrityState.somenteLocal);

  int get unrecoverableCount =>
      countOf(MediaIntegrityState.irrecuperavelNesteAparelho) +
      countOf(MediaIntegrityState.pathOrfao);

  int get remoteOnlyCount => countOf(MediaIntegrityState.ponteiroSemBinario);

  int get unresolvedCount => issues
      .where(
        (i) =>
            !i.repaired &&
            i.state != MediaIntegrityState.okLocal &&
            i.state != MediaIntegrityState.okRemoto &&
            i.state != MediaIntegrityState.localOnlyExplicito,
      )
      .length;

  bool get hasUnresolvedIssues => unresolvedCount > 0 || deferredCount > 0;

  /// Mensagem curta e honesta para UI de status (nunca diz "Sincronizado" se há pendência).
  String get headlineSummary {
    if (!hasUnresolvedIssues) {
      return 'Todos os anexos verificados e íntegros.';
    }
    final parts = <String>[];
    final pendingUp = pendingUploadCount;
    if (pendingUp > 0) parts.add('$pendingUp aguardando envio');
    final remoteMissing = remoteOnlyCount;
    if (remoteMissing > 0) parts.add('$remoteMissing aguardando download');
    final unrec = unrecoverableCount;
    if (unrec > 0) parts.add('$unrec só disponível(is) em outro aparelho');
    final dataUri = countOf(MediaIntegrityState.dataUriNaoResolvido);
    if (dataUri > 0) parts.add('$dataUri data URI pendente(s)');
    final col = countOf(MediaIntegrityState.colisaoDeNome);
    if (col > 0) parts.add('$col colisão(ões) de nome');
    if (parts.isEmpty && deferredCount > 0) {
      return deferredReason ?? '$deferredCount verificação(ões) adiada(s).';
    }
    return 'Anexos: ${parts.join(' · ')}.';
  }

  Map<String, dynamic> toJson() => {
    'checkedAt': checkedAt.toUtc().toIso8601String(),
    'countsByState': countsByState,
    'repairedCount': repairedCount,
    'deferredCount': deferredCount,
    'deferredReason': deferredReason,
    'issues': issues.take(200).map((e) => e.toJson()).toList(),
  };

  factory MediaIntegrityReport.fromJson(Map<String, dynamic> map) =>
      MediaIntegrityReport(
        checkedAt:
            DateTime.tryParse(map['checkedAt']?.toString() ?? '')?.toUtc() ??
            DateTime.now().toUtc(),
        countsByState: (map['countsByState'] is Map)
            ? Map<String, dynamic>.from(map['countsByState'] as Map)
                  .map((k, v) => MapEntry(k, (v as num?)?.toInt() ?? 0))
            : const {},
        repairedCount: (map['repairedCount'] as num?)?.toInt() ?? 0,
        deferredCount: (map['deferredCount'] as num?)?.toInt() ?? 0,
        deferredReason: map['deferredReason']?.toString(),
        issues: (map['issues'] is List)
            ? (map['issues'] as List)
                  .whereType<Map>()
                  .map(
                    (e) => MediaIntegrityItem.fromJson(
                      Map<String, dynamic>.from(e),
                    ),
                  )
                  .toList()
            : const [],
      );
}

/// Verificador idempotente e não-bloqueante de integridade de anexos (Adendo A).
///
/// - Inventaria todas as superfícies com mídia/anexos no banco local.
/// - Repara automaticamente apenas o que for seguro e verificável neste aparelho,
///   sem duplicar registros (`(2)`) e respeitando `localOnly` / cofre E2EE fechado.
class MediaIntegrityScanner {
  final AppDatabase db;
  final SupabaseSyncService? syncService;
  final Future<String> Function()? documentsDirectoryProvider;
  final int maxRepairsPerRun;

  const MediaIntegrityScanner({
    required this.db,
    this.syncService,
    this.documentsDirectoryProvider,
    this.maxRepairsPerRun = 12,
  });

  static Future<MediaIntegrityReport?> loadLastReport(AppDatabase db) async {
    final row =
        await (db.select(db.appKvStore)
              ..where((t) => t.key.equals(MediaIntegrityReport.kvKey)))
            .getSingleOrNull();
    if (row == null || row.value.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(row.value);
      if (decoded is Map) {
        return MediaIntegrityReport.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (e, st) {
      AppLogger.debug('Relatório de integridade de mídia inválido: $e', st);
    }
    return null;
  }

  static Future<void> saveReport(
    AppDatabase db,
    MediaIntegrityReport report,
  ) async {
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: MediaIntegrityReport.kvKey,
            value: jsonEncode(report.toJson()),
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
  }

  static bool _isRemotePointer(String path) =>
      path.startsWith('gdrive://') || path.startsWith('e2ee://');

  static bool _isSafeHttp(String path) =>
      path.startsWith('http://') || path.startsWith('https://');

  static bool _isVirtualPointer(String path) =>
      path.startsWith('doc_bytes://') ||
      path.startsWith('app://') ||
      path.startsWith('assets/');

  static String _sanitizeFileName(String raw) {
    final clean = raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    return clean.isEmpty ? 'arquivo' : clean;
  }

  Future<String> _resolveBaseDir() async {
    if (documentsDirectoryProvider != null) {
      return await documentsDirectoryProvider!();
    }
    if (kIsWeb) return '';
    try {
      return await resolveDefaultDocumentsDir();
    } catch (e, st) {
      AppLogger.debug('Base dir indisponível no scanner de mídia: $e', st);
      return '';
    }
  }

  Future<bool> _hasKvBytes(String key) async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row != null && row.value.trim().isNotEmpty;
  }

  Future<MediaIntegrityReport> scanAndRepair({
    bool autoRepair = true,
    bool interactiveDrive = false,
    void Function(String progressLabel)? onProgress,
  }) async {
    final counts = <String, int>{};
    final issues = <MediaIntegrityItem>[];
    var repairedCount = 0;
    var deferredCount = 0;
    String? deferredReason;

    void record(MediaIntegrityItem item) {
      counts[item.state.code] = (counts[item.state.code] ?? 0) + 1;
      if (item.state != MediaIntegrityState.okLocal &&
          item.state != MediaIntegrityState.okRemoto &&
          item.state != MediaIntegrityState.localOnlyExplicito) {
        issues.add(item);
      } else if (item.repaired) {
        issues.add(item);
      }
    }

    final baseDir = await _resolveBaseDir();
    final canRepairRemote = autoRepair && syncService != null;
    final primaryEmail =
        await GdriveE2eeMediaBridge.resolvePrimaryEmailIfConfigured(db);
    final useDrive = await MediaSyncPreferenceService.isGoogleDrivePreferred(
      db,
    );
    final docPolicy = await MediaSyncPreferenceService.getPolicy(
      db,
      MediaSyncCategory.knowledgeDocuments,
    );
    final voicePolicy = await MediaSyncPreferenceService.getPolicy(
      db,
      MediaSyncCategory.voiceNotes,
    );
    final photoPolicy = await MediaSyncPreferenceService.getPolicy(
      db,
      MediaSyncCategory.personPhotos,
    );
    final ticunaPolicy = await MediaSyncPreferenceService.getPolicy(
      db,
      MediaSyncCategory.ticunaAudio,
    );

    final pendingUploads = await GdriveE2eeMediaBridge.listPendingDriveUploads(
      db,
    );
    final pendingUploadSet = {
      for (final p in pendingUploads) '${p.tableName}|${p.entityId}',
    };

    // 1. knowledge_documents (inclui Base de Conhecimento e Contas S-27b)
    onProgress?.call('Verificando documentos e contas...');
    final docs = await (db.select(
      db.knowledgeDocuments,
    )..where((t) => t.deletedAt.isNull())).get();
    final seenLocalPaths = <String, String>{};
    var repairAttempts = 0;

    for (final doc in docs) {
      if (docPolicy == MediaDownloadPolicy.localOnly) {
        record(
          MediaIntegrityItem(
            entityType: 'knowledge_documents',
            entityId: doc.id,
            label: doc.fileName,
            state: MediaIntegrityState.localOnlyExplicito,
            detail: 'Política localOnly ativa.',
          ),
        );
        continue;
      }

      final fp = doc.filePath.trim();
      final isPendingUpload = pendingUploadSet.contains(
        'knowledge_documents|${doc.id}',
      );
      final driveRef = await GdriveE2eeMediaBridge.loadReference(
        db,
        'knowledge_documents',
        doc.id,
      );
      var hasLocalBytes = false;
      Uint8List? recoveredBytes;

      if (getCachedWebDocumentBytes(doc.id)?.isNotEmpty == true) {
        hasLocalBytes = true;
      } else if (await _hasKvBytes('doc_bytes_${doc.id}') ||
          await _hasKvBytes('cong_acc_doc_${doc.id}')) {
        hasLocalBytes = true;
      } else if (fp.isNotEmpty &&
          !_isRemotePointer(fp) &&
          !_isVirtualPointer(fp) &&
          !fp.startsWith('data:')) {
        if (!kIsWeb && await localMediaExists(fp)) {
          hasLocalBytes = true;
        }
      }

      // Colisão de nome físico local entre dois documentos distintos
      if (!kIsWeb &&
          hasLocalBytes &&
          fp.isNotEmpty &&
          !_isRemotePointer(fp) &&
          !_isVirtualPointer(fp)) {
        final existingOwner = seenLocalPaths[fp];
        if (existingOwner != null && existingOwner != doc.id) {
          if (autoRepair &&
              baseDir.isNotEmpty &&
              repairAttempts < maxRepairsPerRun) {
            repairAttempts++;
            final origBytes = await readMediaBytes(fp);
            if (origBytes != null && origBytes.isNotEmpty) {
              final newPath = await saveMediaBytes(
                baseDir: baseDir,
                subDir: 'documents',
                fileName: '${doc.id}_${_sanitizeFileName(doc.fileName)}',
                bytes: origBytes,
              );
              if (newPath != null && newPath.isNotEmpty) {
                await (db.update(
                  db.knowledgeDocuments,
                )..where((t) => t.id.equals(doc.id))).write(
                  KnowledgeDocumentsCompanion(filePath: drift.Value(newPath)),
                );
                repairedCount++;
                record(
                  MediaIntegrityItem(
                    entityType: 'knowledge_documents',
                    entityId: doc.id,
                    label: doc.fileName,
                    state: MediaIntegrityState.okLocal,
                    detail: 'Colisão de nome resolvida com prefixo ID.',
                    repaired: true,
                  ),
                );
                continue;
              }
            }
          }
          record(
            MediaIntegrityItem(
              entityType: 'knowledge_documents',
              entityId: doc.id,
              label: doc.fileName,
              state: MediaIntegrityState.colisaoDeNome,
              detail: 'Compartilha o mesmo arquivo físico com $existingOwner.',
            ),
          );
          continue;
        }
        seenLocalPaths[fp] = doc.id;
      }

      // Data URI não persistido como documento binário
      if (!hasLocalBytes && fp.startsWith('data:')) {
        if (autoRepair && repairAttempts < maxRepairsPerRun) {
          repairAttempts++;
          final decoded = await readMediaBytes(fp);
          if (decoded != null && decoded.isNotEmpty) {
            if (!kIsWeb && baseDir.isNotEmpty) {
              final saved = await saveMediaBytes(
                baseDir: baseDir,
                subDir: 'documents',
                fileName: '${doc.id}_${_sanitizeFileName(doc.fileName)}',
                bytes: decoded,
              );
              if (saved != null && saved.isNotEmpty) {
                await (db.update(
                  db.knowledgeDocuments,
                )..where((t) => t.id.equals(doc.id))).write(
                  KnowledgeDocumentsCompanion(
                    filePath: drift.Value(saved),
                    sha256Checksum: drift.Value(
                      crypto.sha256.convert(decoded).toString(),
                    ),
                  ),
                );
                repairedCount++;
                hasLocalBytes = true;
              }
            } else if (kIsWeb && decoded.length <= 4 * 1024 * 1024) {
              await db
                  .into(db.appKvStore)
                  .insertOnConflictUpdate(
                    AppKvStoreCompanion.insert(
                      key: 'doc_bytes_${doc.id}',
                      value: base64Encode(decoded),
                      updatedAt: drift.Value(DateTime.now().toUtc()),
                    ),
                  );
              repairedCount++;
              hasLocalBytes = true;
            }
          }
        }
        if (!hasLocalBytes) {
          record(
            MediaIntegrityItem(
              entityType: 'knowledge_documents',
              entityId: doc.id,
              label: doc.fileName,
              state: MediaIntegrityState.dataUriNaoResolvido,
              detail: 'Data URI ainda não persistido em armazenamento binário.',
            ),
          );
          continue;
        }
      }

      // Fallback de diretório documents (rotação de UUID iOS/LiveContainer)
      if (!hasLocalBytes && !kIsWeb && baseDir.isNotEmpty) {
        final safeName = _sanitizeFileName(doc.fileName);
        for (final candidate in [
          '$baseDir/documents/${doc.id}_$safeName',
          '$baseDir/documents/$safeName',
          '$baseDir/$safeName',
        ]) {
          if (await localMediaExists(candidate)) {
            recoveredBytes = await readMediaBytes(candidate);
            if (recoveredBytes != null && recoveredBytes.isNotEmpty) {
              await (db.update(
                db.knowledgeDocuments,
              )..where((t) => t.id.equals(doc.id))).write(
                KnowledgeDocumentsCompanion(filePath: drift.Value(candidate)),
              );
              hasLocalBytes = true;
              repairedCount++;
              break;
            }
          }
        }
      }

      if (isPendingUpload) {
        if (hasLocalBytes &&
            canRepairRemote &&
            repairAttempts < maxRepairsPerRun) {
          repairAttempts++;
          final flushed = await syncService!.flushPendingDriveUploads(
            interactive: interactiveDrive,
          );
          final stillPending = await GdriveE2eeMediaBridge.isPendingDriveUpload(
            db,
            'knowledge_documents',
            doc.id,
          );
          if (!stillPending && flushed > 0) {
            repairedCount++;
            record(
              MediaIntegrityItem(
                entityType: 'knowledge_documents',
                entityId: doc.id,
                label: doc.fileName,
                state: MediaIntegrityState.okRemoto,
                detail: 'Envio pendente concluído e verificado no backend.',
                repaired: true,
              ),
            );
            continue;
          }
        }
        record(
          MediaIntegrityItem(
            entityType: 'knowledge_documents',
            entityId: doc.id,
            label: doc.fileName,
            state: hasLocalBytes
                ? MediaIntegrityState.pendingDriveUpload
                : MediaIntegrityState.irrecuperavelNesteAparelho,
            detail: hasLocalBytes
                ? 'Aguardando conexão/autorização para enviar ao Google Drive.'
                : 'Marcado como pendente, sem cópia local neste aparelho.',
          ),
        );
        continue;
      }

      if (hasLocalBytes) {
        final hasRemote = driveRef != null && driveRef.fileId.isNotEmpty;
        record(
          MediaIntegrityItem(
            entityType: 'knowledge_documents',
            entityId: doc.id,
            label: doc.fileName,
            state: hasRemote
                ? MediaIntegrityState.okLocal
                : MediaIntegrityState.somenteLocal,
            detail: hasRemote
                ? 'Cópia local íntegra e referência Drive presente.'
                : 'Disponível localmente; ainda sem ponteiro Drive confirmado.',
          ),
        );
        continue;
      }

      // Sem bytes locais: verifica se possui ponteiro remoto para baixar
      if (_isRemotePointer(fp) ||
          (driveRef != null && driveRef.fileId.isNotEmpty)) {
        if (useDrive && primaryEmail == null) {
          deferredCount++;
          deferredReason = 'Conecte sua Conta Google Padrão para baixar anexos do Google Drive.';
          record(
            MediaIntegrityItem(
              entityType: 'knowledge_documents',
              entityId: doc.id,
              label: doc.fileName,
              state: MediaIntegrityState.ponteiroSemBinario,
              detail: 'Aguardando conexão Google Drive neste aparelho.',
            ),
          );
          continue;
        }
        if (canRepairRemote && repairAttempts < maxRepairsPerRun) {
          repairAttempts++;
          final ok = await syncService!.downloadEncryptedMediaOnDemand(
            tableName: 'knowledge_documents',
            entityId: doc.id,
            interactive: interactiveDrive,
          );
          if (ok) {
            repairedCount++;
            record(
              MediaIntegrityItem(
                entityType: 'knowledge_documents',
                entityId: doc.id,
                label: doc.fileName,
                state: MediaIntegrityState.okLocal,
                detail: 'Baixado e verificado localmente.',
                repaired: true,
              ),
            );
            continue;
          }
        }
        record(
          MediaIntegrityItem(
            entityType: 'knowledge_documents',
            entityId: doc.id,
            label: doc.fileName,
            state: MediaIntegrityState.ponteiroSemBinario,
            detail: driveRef != null
                ? 'Ponteiro Drive presente; download ainda não concluído.'
                : 'Ponteiro remoto sem arquivo local neste aparelho.',
          ),
        );
        continue;
      }

      // Sem bytes locais e sem ponteiro remoto válido
      final state = (fp.isNotEmpty && !_isVirtualPointer(fp))
          ? MediaIntegrityState.pathOrfao
          : MediaIntegrityState.irrecuperavelNesteAparelho;
      record(
        MediaIntegrityItem(
          entityType: 'knowledge_documents',
          entityId: doc.id,
          label: doc.fileName,
          state: state,
          detail: state == MediaIntegrityState.pathOrfao
              ? 'Caminho local não existe neste aparelho ($fp).'
              : 'Bytes ausentes localmente e sem ponteiro remoto.',
        ),
      );
    }

    // 2. voice_notes
    onProgress?.call('Verificando notas de voz...');
    final voiceNotes = await (db.select(
      db.voiceNotes,
    )..where((t) => t.deletedAt.isNull())).get();
    for (final vn in voiceNotes) {
      if (voicePolicy == MediaDownloadPolicy.localOnly) {
        record(
          MediaIntegrityItem(
            entityType: 'voice_notes',
            entityId: vn.id,
            label: vn.transcription.trim().isNotEmpty
                ? vn.transcription.trim()
                : 'Nota de voz',
            state: MediaIntegrityState.localOnlyExplicito,
          ),
        );
        continue;
      }
      final ap = vn.audioFilePath?.trim() ?? '';
      if (ap.isEmpty) continue;
      final exists =
          !_isRemotePointer(ap) && !kIsWeb && await localMediaExists(ap);
      if (exists) {
        final hasRef =
            await GdriveE2eeMediaBridge.loadReference(
              db,
              'voice_notes',
              vn.id,
            ) !=
            null;
        record(
          MediaIntegrityItem(
            entityType: 'voice_notes',
            entityId: vn.id,
            label: vn.transcription.trim().isNotEmpty
                ? vn.transcription.trim()
                : 'Nota de voz',
            state: hasRef
                ? MediaIntegrityState.okLocal
                : MediaIntegrityState.somenteLocal,
          ),
        );
      } else {
        record(
          MediaIntegrityItem(
            entityType: 'voice_notes',
            entityId: vn.id,
            label: vn.transcription.trim().isNotEmpty
                ? vn.transcription.trim()
                : 'Nota de voz',
            state: _isRemotePointer(ap)
                ? MediaIntegrityState.ponteiroSemBinario
                : MediaIntegrityState.pathOrfao,
            detail: ap,
          ),
        );
      }
    }

    // 3. person_photos
    onProgress?.call('Verificando fotos de contatos...');
    final photos = await (db.select(
      db.personPhotos,
    )..where((t) => t.deletedAt.isNull())).get();
    for (final ph in photos) {
      if (photoPolicy == MediaDownloadPolicy.localOnly) {
        record(
          MediaIntegrityItem(
            entityType: 'person_photos',
            entityId: ph.id,
            label: 'Foto ${ph.id}',
            state: MediaIntegrityState.localOnlyExplicito,
          ),
        );
        continue;
      }
      final fp = ph.filePath?.trim() ?? '';
      final hasInlineData = ph.imageData.startsWith('data:image/');
      final exists =
          hasInlineData ||
          (!kIsWeb &&
              fp.isNotEmpty &&
              !_isRemotePointer(fp) &&
              await localMediaExists(fp));
      record(
        MediaIntegrityItem(
          entityType: 'person_photos',
          entityId: ph.id,
          label: 'Foto ${ph.id}',
          state: exists
              ? MediaIntegrityState.okLocal
              : (_isRemotePointer(fp)
                    ? MediaIntegrityState.ponteiroSemBinario
                    : MediaIntegrityState.pathOrfao),
          detail: exists ? '' : fp,
        ),
      );
    }

    // 4. ticuna_words / ticuna_phrases
    final ticunaWords = await db.select(db.ticunaWords).get();
    for (final w in ticunaWords) {
      final ap = w.audioPath?.trim() ?? '';
      if (ap.isEmpty || _isSafeHttp(ap)) continue;
      if (ticunaPolicy == MediaDownloadPolicy.localOnly) {
        record(
          MediaIntegrityItem(
            entityType: 'ticuna_words',
            entityId: w.id,
            label: w.word,
            state: MediaIntegrityState.localOnlyExplicito,
          ),
        );
        continue;
      }
      final ok = !kIsWeb && !_isRemotePointer(ap) && await localMediaExists(ap);
      record(
        MediaIntegrityItem(
          entityType: 'ticuna_words',
          entityId: w.id,
          label: w.word,
          state: ok
              ? MediaIntegrityState.okLocal
              : (_isRemotePointer(ap)
                    ? MediaIntegrityState.ponteiroSemBinario
                    : MediaIntegrityState.pathOrfao),
        ),
      );
    }

    // 5. inbox_entries, tasks, knowledge_notes, research_articles, ministry_experiences, knowledge_resources, picture_bank
    onProgress?.call('Verificando inbox, tarefas, notas e gravuras...');
    final inboxEntries = await (db.select(
      db.inboxEntries,
    )..where((t) => t.deletedAt.isNull())).get();
    for (final entry in inboxEntries) {
      final mp = entry.mediaPath?.trim() ?? '';
      if (mp.isNotEmpty && !_isSafeHttp(mp) && !_isVirtualPointer(mp)) {
        if (mp.startsWith('data:')) {
          record(
            MediaIntegrityItem(
              entityType: 'inbox_entries',
              entityId: entry.id,
              label: entry.content.trim().isNotEmpty
                  ? entry.content.trim()
                  : 'Captura inbox',
              state: MediaIntegrityState.okLocal,
            ),
          );
        } else {
          final exists = !kIsWeb && await localMediaExists(mp);
          record(
            MediaIntegrityItem(
              entityType: 'inbox_entries',
              entityId: entry.id,
              label: entry.content.trim().isNotEmpty
                  ? entry.content.trim()
                  : 'Captura inbox',
              state: exists
                  ? MediaIntegrityState.somenteLocal
                  : MediaIntegrityState.pathOrfao,
              detail: exists
                  ? 'Arquivo local de captura rápida (somente neste aparelho).'
                  : 'Caminho local inexistente: $mp',
            ),
          );
        }
      }
    }

    final tasks = await (db.select(
      db.tasks,
    )..where((t) => t.deletedAt.isNull())).get();
    for (final t in tasks) {
      await _auditJsonAttachments(
        entityType: 'tasks',
        entityId: t.id,
        label: t.title,
        rawJson: t.attachments,
        record: record,
      );
    }

    final notes = await (db.select(
      db.knowledgeNotes,
    )..where((t) => t.deletedAt.isNull())).get();
    for (final n in notes) {
      await _auditJsonAttachments(
        entityType: 'knowledge_notes',
        entityId: n.id,
        label: n.title,
        rawJson: n.attachments,
        record: record,
      );
    }

    final articles = await (db.select(
      db.researchArticles,
    )..where((t) => t.deletedAt.isNull())).get();
    for (final a in articles) {
      await _auditJsonAttachments(
        entityType: 'research_articles',
        entityId: a.id,
        label: a.title,
        rawJson: a.attachments,
        record: record,
      );
    }

    final exps = await (db.select(
      db.ministryExperiences,
    )..where((t) => t.deletedAt.isNull())).get();
    for (final ex in exps) {
      await _auditJsonAttachments(
        entityType: 'ministry_experiences',
        entityId: ex.id,
        label: ex.title,
        rawJson: ex.mediaUrls,
        record: record,
      );
    }

    final resources = await (db.select(
      db.knowledgeResources,
    )..where((t) => t.deletedAt.isNull())).get();
    for (final r in resources) {
      final lap = r.localAssetPath?.trim() ?? '';
      if (lap.isEmpty || _isSafeHttp(lap) || _isVirtualPointer(lap)) continue;
      final exists = !kIsWeb && await localMediaExists(lap);
      record(
        MediaIntegrityItem(
          entityType: 'knowledge_resources',
          entityId: r.id,
          label: r.title,
          state: exists
              ? MediaIntegrityState.somenteLocal
              : MediaIntegrityState.pathOrfao,
          detail: lap,
        ),
      );
    }

    final picEntries = await PictureBankManager.loadPictures(db);
    for (final pic in picEntries) {
      final data = pic.imageData.trim();
      if (data.isEmpty || _isSafeHttp(data) || data.startsWith('assets/')) {
        continue;
      }
      final picLabel = pic.caption.trim().isNotEmpty
          ? pic.caption.trim()
          : 'Gravura';
      if (data.startsWith('data:')) {
        record(
          MediaIntegrityItem(
            entityType: 'picture_bank',
            entityId: pic.id,
            label: picLabel,
            state: MediaIntegrityState.okLocal,
          ),
        );
      } else {
        final exists = !kIsWeb && await localMediaExists(data);
        record(
          MediaIntegrityItem(
            entityType: 'picture_bank',
            entityId: pic.id,
            label: picLabel,
            state: exists
                ? MediaIntegrityState.somenteLocal
                : MediaIntegrityState.pathOrfao,
            detail: exists
                ? 'Imagem local ainda não embutida/enviada.'
                : 'Caminho local inexistente: $data',
          ),
        );
      }
    }

    final report = MediaIntegrityReport(
      checkedAt: DateTime.now().toUtc(),
      countsByState: counts,
      repairedCount: repairedCount,
      deferredCount: deferredCount,
      deferredReason: deferredReason,
      issues: issues,
    );
    await saveReport(db, report);
    return report;
  }

  Future<void> _auditJsonAttachments({
    required String entityType,
    required String entityId,
    required String label,
    required String rawJson,
    required void Function(MediaIntegrityItem item) record,
  }) async {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty || trimmed == '[]') return;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! List) return;
      for (final raw in decoded) {
        final path = raw is String
            ? raw.trim()
            : (raw is Map
                  ? (raw['path'] ?? raw['url'] ?? '').toString().trim()
                  : '');
        if (path.isEmpty || _isSafeHttp(path) || _isVirtualPointer(path)) {
          continue;
        }
        if (path.startsWith('data:')) {
          record(
            MediaIntegrityItem(
              entityType: entityType,
              entityId: entityId,
              label: label,
              state: MediaIntegrityState.okLocal,
            ),
          );
          continue;
        }
        if (_isRemotePointer(path)) {
          record(
            MediaIntegrityItem(
              entityType: entityType,
              entityId: entityId,
              label: label,
              state: MediaIntegrityState.ponteiroSemBinario,
              detail: path,
            ),
          );
          continue;
        }
        final exists = !kIsWeb && await localMediaExists(path);
        record(
          MediaIntegrityItem(
            entityType: entityType,
            entityId: entityId,
            label: label,
            state: exists
                ? MediaIntegrityState.somenteLocal
                : MediaIntegrityState.pathOrfao,
            detail: path,
          ),
        );
      }
    } catch (e, st) {
      AppLogger.debug(
        'JSON de anexos inválido ($entityType/$entityId): $e',
        st,
      );
    }
  }
}
