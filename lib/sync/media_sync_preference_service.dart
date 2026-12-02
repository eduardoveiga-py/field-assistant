import 'package:drift/drift.dart' as drift;

import '../database/app_database.dart';

enum MediaSyncCategory {
  voiceNotes,
  ticunaAudio,
  knowledgeDocuments,
  personPhotos,
}

enum MediaDownloadPolicy {
  /// Baixa automaticamente sempre que sincronizar.
  autoAlways,

  /// Mantém somente o ponteiro e baixa sob demanda ao tocar.
  onDemandOnly,

  /// Mantém o arquivo apenas neste aparelho (não envia nem baixa mídia).
  localOnly,
}

/// Gerencia preferências de armazenamento e sincronização de mídias E2EE
/// (Google Drive `appDataFolder` vs fallback Supabase, download automático vs sob demanda).
class MediaSyncPreferenceService {
  MediaSyncPreferenceService._();

  static const String useDriveBackendKvKey = 'media_sync_use_gdrive_v1';
  static const String _policyPrefix = 'media_sync_policy_v1_';

  static MediaSyncCategory? categoryForTable(String tableName) {
    switch (tableName) {
      case 'voice_notes':
        return MediaSyncCategory.voiceNotes;
      case 'ticuna_words':
      case 'ticuna_phrases':
        return MediaSyncCategory.ticunaAudio;
      case 'knowledge_documents':
        return MediaSyncCategory.knowledgeDocuments;
      case 'person_photos':
        return MediaSyncCategory.personPhotos;
      default:
        return null;
    }
  }

  static String categoryLabel(MediaSyncCategory category) {
    switch (category) {
      case MediaSyncCategory.voiceNotes:
        return 'Notas de Voz';
      case MediaSyncCategory.ticunaAudio:
        return 'Áudios Ticuna';
      case MediaSyncCategory.knowledgeDocuments:
        return 'Documentos / PDFs (Base)';
      case MediaSyncCategory.personPhotos:
        return 'Fotos de Contatos';
    }
  }

  static Future<bool> isGoogleDrivePreferred(AppDatabase db) async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(useDriveBackendKvKey))).getSingleOrNull();
    if (row == null) return true;
    return row.value.trim().toLowerCase() != 'false';
  }

  static Future<void> setGoogleDrivePreferred(
    AppDatabase db,
    bool enabled,
  ) async {
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: useDriveBackendKvKey,
            value: enabled ? 'true' : 'false',
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
  }

  static Future<MediaDownloadPolicy> getPolicy(
    AppDatabase db,
    MediaSyncCategory category,
  ) async {
    final key = '$_policyPrefix${category.name}';
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    final raw = row?.value.trim();
    if (raw == null || raw.isEmpty) {
      return MediaDownloadPolicy.autoAlways;
    }
    return MediaDownloadPolicy.values.firstWhere(
      (v) => v.name == raw,
      orElse: () => MediaDownloadPolicy.autoAlways,
    );
  }

  static Future<void> setPolicy(
    AppDatabase db,
    MediaSyncCategory category,
    MediaDownloadPolicy policy,
  ) async {
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: '$_policyPrefix${category.name}',
            value: policy.name,
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
  }

  static Future<Map<MediaSyncCategory, MediaDownloadPolicy>> getAllPolicies(
    AppDatabase db,
  ) async {
    final result = <MediaSyncCategory, MediaDownloadPolicy>{};
    for (final cat in MediaSyncCategory.values) {
      result[cat] = await getPolicy(db, cat);
    }
    return result;
  }
}
