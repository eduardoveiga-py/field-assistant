import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart' as drift;

import '../core/app_logger.dart';
import '../database/app_database.dart';
import '../database/repository.dart';
import 'crypto/e2ee_service.dart';
import 'crypto/encrypted_media_transfer.dart';
import 'gdrive_e2ee_media_bridge.dart';
import 'media_bytes.dart';
import 'supabase_sync_payload_codec.dart';

class MigrationCandidateSummary {
  final String tableName;
  final String entityId;
  final String bucket;
  final String mediaId;
  final String label;

  const MigrationCandidateSummary({
    required this.tableName,
    required this.entityId,
    required this.bucket,
    required this.mediaId,
    required this.label,
  });
}

class MediaMigrationFailure {
  final String tableName;
  final String entityId;
  final String error;

  const MediaMigrationFailure({
    required this.tableName,
    required this.entityId,
    required this.error,
  });
}

class MediaMigrationReport {
  final int totalCandidates;
  final int migratedCount;
  final int supabaseDeletedCount;
  final int skippedCount;
  final List<MediaMigrationFailure> failures;

  const MediaMigrationReport({
    required this.totalCandidates,
    required this.migratedCount,
    required this.supabaseDeletedCount,
    required this.skippedCount,
    required this.failures,
  });

  bool get hasErrors => failures.isNotEmpty;
}

/// Migra com segurança mídias anteriormente enviadas aos buckets do Supabase Storage
/// para o `appDataFolder` cifrado da Conta Google Padrão:
/// 1) Obtém os bytes originais (localmente ou via decifração `EncryptedMediaTransfer`).
/// 2) Criptografa com `RecoveryCrypto.seal` (AES-256-GCM) e envia ao Google Drive.
/// 3) Verifica integridade SHA-256 + atualiza o ponteiro autenticado no servidor/fila.
/// 4) Remove chunks/manifestos antigos do Supabase Storage **somente após confirmação**.
class SupabaseMediaMigrationService {
  const SupabaseMediaMigrationService();

  Future<List<MigrationCandidateSummary>> inspectMigratableSupabaseMedia(
    AppDatabase db,
  ) async {
    final versionRows = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.like('e2ee_media_version_v1_%'))).get();
    final versionedSet = versionRows.map((r) => r.key).toSet();

    final refRows = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.like('gdrive_media_ref_v1|%'))).get();
    final migratedKeys = refRows.map((r) => r.key).toSet();

    bool alreadyMigrated(String table, String id) =>
        migratedKeys.contains(GdriveE2eeMediaBridge.refKvKey(table, id));

    bool hasLegacyVersion(String table, String id) =>
        versionedSet.contains('e2ee_media_version_v1_${table}_$id');

    final candidates = <MigrationCandidateSummary>[];

    final voiceNotes = await (db.select(
      db.voiceNotes,
    )..where((t) => t.deletedAt.isNull())).get();
    for (final vn in voiceNotes) {
      if (alreadyMigrated('voice_notes', vn.id)) continue;
      final path = vn.audioFilePath ?? '';
      if (path.startsWith('e2ee://') ||
          (path.isNotEmpty && hasLegacyVersion('voice_notes', vn.id))) {
        candidates.add(
          MigrationCandidateSummary(
            tableName: 'voice_notes',
            entityId: vn.id,
            bucket: 'voice_notes',
            mediaId: vn.id,
            label: 'Nota de Voz (${vn.id})',
          ),
        );
      }
    }

    final words = await db.select(db.ticunaWords).get();
    for (final w in words) {
      if (alreadyMigrated('ticuna_words', w.id)) continue;
      final path = w.audioPath ?? '';
      if (path.startsWith('e2ee://') ||
          (path.isNotEmpty && hasLegacyVersion('ticuna_words', w.id))) {
        candidates.add(
          MigrationCandidateSummary(
            tableName: 'ticuna_words',
            entityId: w.id,
            bucket: 'ticuna_audio',
            mediaId: 'ticuna_words_${w.id}',
            label: 'Áudio Ticuna: ${w.word}',
          ),
        );
      }
    }

    final phrases = await db.select(db.ticunaPhrases).get();
    for (final p in phrases) {
      if (alreadyMigrated('ticuna_phrases', p.id)) continue;
      final path = p.audioPath ?? '';
      if (path.startsWith('e2ee://') ||
          (path.isNotEmpty && hasLegacyVersion('ticuna_phrases', p.id))) {
        candidates.add(
          MigrationCandidateSummary(
            tableName: 'ticuna_phrases',
            entityId: p.id,
            bucket: 'ticuna_audio',
            mediaId: 'ticuna_phrases_${p.id}',
            label: 'Frase Ticuna: ${p.phrase}',
          ),
        );
      }
    }

    final docs = await (db.select(
      db.knowledgeDocuments,
    )..where((t) => t.deletedAt.isNull())).get();
    for (final d in docs) {
      if (alreadyMigrated('knowledge_documents', d.id)) continue;
      if (d.filePath.startsWith('e2ee://') ||
          (d.filePath.isNotEmpty &&
              hasLegacyVersion('knowledge_documents', d.id))) {
        candidates.add(
          MigrationCandidateSummary(
            tableName: 'knowledge_documents',
            entityId: d.id,
            bucket: 'knowledge_vault',
            mediaId: d.id,
            label: 'Documento: ${d.title}',
          ),
        );
      }
    }

    final photos = await (db.select(
      db.personPhotos,
    )..where((t) => t.deletedAt.isNull())).get();
    for (final p in photos) {
      if (alreadyMigrated('person_photos', p.id)) continue;
      final fp = p.filePath ?? '';
      if (fp.startsWith('e2ee://') ||
          p.imageData.startsWith('e2ee://') ||
          ((fp.isNotEmpty || p.imageData.isNotEmpty) &&
              hasLegacyVersion('person_photos', p.id))) {
        candidates.add(
          MigrationCandidateSummary(
            tableName: 'person_photos',
            entityId: p.id,
            bucket: 'person_photos',
            mediaId: p.id,
            label: 'Foto de contato (${p.id})',
          ),
        );
      }
    }

    return candidates;
  }

  Future<Uint8List?> _loadLocalBytes(
    AppDatabase db,
    MigrationCandidateSummary c,
  ) async {
    switch (c.tableName) {
      case 'voice_notes':
        final row = await (db.select(
          db.voiceNotes,
        )..where((t) => t.id.equals(c.entityId))).getSingleOrNull();
        final path = row?.audioFilePath ?? '';
        if (path.isNotEmpty && !path.startsWith('e2ee://')) {
          return readMediaBytes(path);
        }
        return null;
      case 'ticuna_words':
        final row = await (db.select(
          db.ticunaWords,
        )..where((t) => t.id.equals(c.entityId))).getSingleOrNull();
        final path = row?.audioPath ?? '';
        if (path.isNotEmpty && !path.startsWith('e2ee://')) {
          return readMediaBytes(path);
        }
        return null;
      case 'ticuna_phrases':
        final row = await (db.select(
          db.ticunaPhrases,
        )..where((t) => t.id.equals(c.entityId))).getSingleOrNull();
        final path = row?.audioPath ?? '';
        if (path.isNotEmpty && !path.startsWith('e2ee://')) {
          return readMediaBytes(path);
        }
        return null;
      case 'knowledge_documents':
        final row = await (db.select(
          db.knowledgeDocuments,
        )..where((t) => t.id.equals(c.entityId))).getSingleOrNull();
        if (row != null &&
            row.filePath.isNotEmpty &&
            !row.filePath.startsWith('e2ee://')) {
          final bytes = await readMediaBytes(row.filePath);
          if (bytes != null && bytes.isNotEmpty) return bytes;
        }
        final kv =
            await (db.select(db.appKvStore)
                  ..where((t) => t.key.equals('doc_bytes_${c.entityId}')))
                .getSingleOrNull();
        if (kv != null && kv.value.isNotEmpty) {
          return base64Decode(kv.value);
        }
        return null;
      case 'person_photos':
        final row = await (db.select(
          db.personPhotos,
        )..where((t) => t.id.equals(c.entityId))).getSingleOrNull();
        if (row == null) return null;
        final fp = row.filePath ?? '';
        if (fp.isNotEmpty && !fp.startsWith('e2ee://')) {
          final bytes = await readMediaBytes(fp);
          if (bytes != null && bytes.isNotEmpty) return bytes;
        }
        if (row.imageData.isNotEmpty && !row.imageData.startsWith('e2ee://')) {
          if (row.imageData.startsWith('data:')) {
            return readMediaBytes(row.imageData);
          }
          try {
            return Uint8List.fromList(base64Decode(row.imageData));
          } catch (_) {}
        }
        return null;
      default:
        return null;
    }
  }

  /// Executa a migração completa dos itens identificados no Supabase Storage para o Google Drive.
  Future<MediaMigrationReport> migrateLegacyMediaToDrive({
    required AppDatabase db,
    required AppRepository repository,
    required E2eeService e2eeService,
    required String ownerId,
    required EncryptedMediaTransfer? legacyTransfer,
    required Future<Map<String, dynamic>?> Function(String table, String id)
    loadLocalMap,
    GdriveE2eeMediaBridge gdriveBridge = const GdriveE2eeMediaBridge(),
    bool verifyRoundtripAfterUpload = true,
    bool keepSupabaseBackup = false,
    void Function(int current, int total, String label)? onProgress,
  }) async {
    final candidates = await inspectMigratableSupabaseMedia(db);
    if (candidates.isEmpty) {
      return const MediaMigrationReport(
        totalCandidates: 0,
        migratedCount: 0,
        supabaseDeletedCount: 0,
        skippedCount: 0,
        failures: [],
      );
    }

    final recordSync = await e2eeService.getRecordSync(ownerId);
    final checkpoint = await e2eeService.getCheckpoint(ownerId);
    if (recordSync == null || checkpoint == null) {
      return MediaMigrationReport(
        totalCandidates: candidates.length,
        migratedCount: 0,
        supabaseDeletedCount: 0,
        skippedCount: candidates.length,
        failures: const [
          MediaMigrationFailure(
            tableName: 'vault',
            entityId: 'e2ee',
            error: 'Cofre E2EE de 24 palavras não desbloqueado para assinar a migração.',
          ),
        ],
      );
    }

    var migratedCount = 0;
    var supabaseDeletedCount = 0;
    var skippedCount = 0;
    final failures = <MediaMigrationFailure>[];

    for (var i = 0; i < candidates.length; i++) {
      final item = candidates[i];
      onProgress?.call(i + 1, candidates.length, item.label);
      try {
        var plaintext = await _loadLocalBytes(db, item);
        if ((plaintext == null || plaintext.isEmpty) &&
            legacyTransfer != null) {
          plaintext = await legacyTransfer.downloadDecrypted(
            bucket: item.bucket,
            mediaId: item.mediaId,
          );
        }
        if (plaintext == null || plaintext.isEmpty) {
          skippedCount++;
          continue;
        }

        final originalSha256 = crypto.sha256.convert(plaintext).toString();
        final driveRef = await gdriveBridge.uploadEncryptedMedia(
          db: db,
          key: recordSync.key,
          owner: recordSync.owner,
          tableName: item.tableName,
          entityId: item.entityId,
          bucket: item.bucket,
          mediaId: item.mediaId,
          plaintextBytes: plaintext,
        );

        if (verifyRoundtripAfterUpload) {
          final verifiedBytes = await gdriveBridge.downloadDecryptedMedia(
            db: db,
            key: recordSync.key,
            owner: recordSync.owner,
            reference: driveRef,
          );
          final roundtripSha256 = crypto.sha256
              .convert(verifiedBytes)
              .toString();
          if (roundtripSha256 != originalSha256) {
            throw StateError(
              'Falha na prova SHA-256 pós-upload ao Google Drive (${item.tableName}/${item.entityId}).',
            );
          }
        }

        // Publica novo ponteiro gdrive_appdata via CAS E2EE antes de apagar no Supabase Storage.
        final rawRow = await loadLocalMap(item.tableName, item.entityId);
        var pointerUpdated = false;
        if (rawRow != null) {
          final cleanPayload = SupabaseSyncPayloadCodec.normalizeRemotePayload(
            SupabaseSyncPayloadCodec.sanitizePayload(item.tableName, rawRow),
          );
          cleanPayload['e2ee_media_storage'] = 'gdrive_appdata';
          cleanPayload['e2ee_drive_file_id'] = driveRef.fileId;
          cleanPayload['e2ee_drive_owner_email'] = driveRef.ownerEmail;
          cleanPayload['e2ee_media_sha256'] = driveRef.sha256;
          cleanPayload['e2ee_media_bytes'] = driveRef.sizeBytes;
          cleanPayload['e2ee_media_bucket'] = item.bucket;
          cleanPayload['e2ee_media_id'] = item.mediaId;

          final expectedRev = await checkpoint.getKnownRevision(
            entityType: item.tableName,
            entityId: item.entityId,
          );
          final writeRes = await recordSync.writeSealed(
            entityType: item.tableName,
            entityId: item.entityId,
            expectedRevision: expectedRev,
            data: cleanPayload,
          );
          if (!writeRes.result.success) {
            throw StateError(
              'Conflito ou falha CAS ao atualizar ponteiro de mídia para ${item.tableName}/${item.entityId}.',
            );
          }
          await checkpoint.recordPushedEnvelope(
            route: writeRes.route,
            revision: expectedRev + 1,
            envelope: writeRes.envelope,
          );
          pointerUpdated = true;
        }

        // Somente remove do Supabase quando: ponteiro atualizado, backup não solicitado e Drive verificado.
        final versionKey =
            'e2ee_media_version_v1_${item.tableName}_${item.entityId}';
        final verRow = await (db.select(
          db.appKvStore,
        )..where((t) => t.key.equals(versionKey))).getSingleOrNull();
        final versionId = verRow?.value.trim();

        if (legacyTransfer != null && pointerUpdated && !keepSupabaseBackup) {
          if (versionId != null && versionId.isNotEmpty) {
            await legacyTransfer.purgeObsoleteVersion(
              bucket: item.bucket,
              mediaId: item.mediaId,
              versionId: versionId,
            );
          }
          final folderPrefix = '${legacyTransfer.owner}/e2ee/${item.mediaId}';
          final legacyTargets = <String>{
            legacyTransfer.manifestPath(item.mediaId),
          };
          try {
            final listed = await legacyTransfer.client.storage
                .from(item.bucket)
                .list(path: folderPrefix);
            for (final obj in listed) {
              if (obj.name.isNotEmpty && obj.name.endsWith('.enc')) {
                legacyTargets.add('$folderPrefix/${obj.name}');
              }
            }
          } catch (e, st) {
            AppLogger.debug(
              'Listagem dinâmica de chunks falhou ($folderPrefix); usando fallback 0..15: $e',
              st,
            );
            for (var chunkIdx = 0; chunkIdx < 16; chunkIdx++) {
              legacyTargets.add('$folderPrefix/chunk_$chunkIdx.enc');
            }
          }
          await legacyTransfer.client.storage
              .from(item.bucket)
              .remove(legacyTargets.toList(growable: false));
          supabaseDeletedCount++;
        }

        if (pointerUpdated) {
          await (db.delete(
            db.appKvStore,
          )..where((t) => t.key.equals(versionKey))).go();
        }
        migratedCount++;
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao migrar mídia ${item.tableName}/${item.entityId} para Google Drive',
          e,
          st,
        );
        failures.add(
          MediaMigrationFailure(
            tableName: item.tableName,
            entityId: item.entityId,
            error: e.toString(),
          ),
        );
      }
    }

    return MediaMigrationReport(
      totalCandidates: candidates.length,
      migratedCount: migratedCount,
      supabaseDeletedCount: supabaseDeletedCount,
      skippedCount: skippedCount,
      failures: failures,
    );
  }
}
