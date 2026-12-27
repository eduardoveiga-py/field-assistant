import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_logger.dart';
import '../database/app_database.dart';
import '../ui/providers.dart';
import 'models/ticuna_models.dart';
import 'models/translation_models.dart';
import 'services/ticuna_audio_service.dart';
import 'services/translation_repository.dart';
import 'ticuna_repository.dart';

final ticunaRepositoryProvider = Provider<TicunaRepository>((ref) {
  final db = ref.watch(databaseProvider);
  return TicunaRepository(db);
});

final ticunaWordsStreamProvider = StreamProvider<List<TicunaWord>>((ref) {
  final repo = ref.watch(ticunaRepositoryProvider);
  return repo.watchWords();
});

final ticunaPhrasesStreamProvider = StreamProvider<List<TicunaPhrase>>((ref) {
  final repo = ref.watch(ticunaRepositoryProvider);
  return repo.watchPhrases();
});

final ticunaTagsStreamProvider = StreamProvider<List<TicunaTag>>((ref) {
  final repo = ref.watch(ticunaRepositoryProvider);
  return repo.watchTags();
});

final translationRepositoryProvider = Provider<TranslationRepository>((ref) {
  final db = ref.watch(databaseProvider);
  return TranslationRepository(db);
});

final translationDocSummariesStreamProvider =
    StreamProvider<List<TranslationDocumentSummary>>((ref) {
      final repo = ref.watch(translationRepositoryProvider);
      return repo.watchDocumentSummaries();
    });

final translationMemoryStreamProvider =
    StreamProvider<List<TranslationMemoryEntry>>((ref) {
      final repo = ref.watch(translationRepositoryProvider);
      return repo.watchTranslationMemory();
    });

final ticunaAudioServiceProvider = Provider<ITicunaAudioService>((ref) {
  final service = TicunaAudioService();
  ref.onDispose(() => service.dispose());
  return service;
});

final languagesStreamProvider = StreamProvider<List<AppLanguageEntry>>((ref) {
  final repo = ref.watch(repositoryProvider);
  return repo.watchAllLanguages();
});

class ActiveLanguageNotifier extends Notifier<AppLanguageEntry?> {
  @override
  AppLanguageEntry? build() {
    _loadPersisted();
    return null;
  }

  Future<void> _loadPersisted() async {
    try {
      final db = ref.read(databaseProvider);
      final row = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals('active_language_code'))).getSingleOrNull();
      if (row != null && row.value.isNotEmpty) {
        final lang =
            await (db.select(db.appLanguages)..where(
                  (t) => t.id.equals(row.value) | t.code.equals(row.value),
                ))
                .getSingleOrNull();
        if (lang != null) {
          state = lang;
        }
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao carregar idioma ativo persistido', e, st);
    }
  }

  Future<void> selectLanguage(AppLanguageEntry lang) async {
    state = lang;
    try {
      final db = ref.read(databaseProvider);
      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'active_language_code',
              value: lang.id,
              updatedAt: Value(DateTime.now()),
            ),
          );
    } catch (e, st) {
      AppLogger.warning('Falha ao persistir idioma ativo (${lang.id})', e, st);
    }
  }

  @override
  set state(AppLanguageEntry? value) => super.state = value;
  @override
  AppLanguageEntry? get state => super.state;
}

final activeLanguageProvider =
    NotifierProvider<ActiveLanguageNotifier, AppLanguageEntry?>(
      ActiveLanguageNotifier.new,
    );

final currentActiveLanguageProvider = Provider<AppLanguageEntry>((ref) {
  final explicit = ref.watch(activeLanguageProvider);
  if (explicit != null) return explicit;
  final languages = ref.watch(languagesStreamProvider).value;
  if (languages != null && languages.isNotEmpty) {
    try {
      return languages.firstWhere((l) => l.isDefault);
    } catch (e, st) {
      AppLogger.debug(
        'Idioma padrão não marcado na lista; usando o primeiro: $e',
        st,
      );
      return languages.first;
    }
  }
  return AppLanguageEntry(
    id: 'tca',
    name: 'Ticuna (Magüta)',
    code: 'tca',
    symbol: '🏹',
    diacritics: '["ĩ","ü̃","ü̃́","ũ","ã́","ẽ","Ĩ","Ü̃","Ü̃́","Ũ","Ã́","Ẽ"]',
    isDefault: true,
    createdAt: DateTime.now(),
    updatedAt: DateTime.now(),
    revision: 1,
  );
});

List<String> parseLanguageDiacritics(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  final trimmed = raw.trim();
  if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
    try {
      final list = jsonDecode(trimmed) as List;
      return list.map((e) => e.toString()).toList();
    } catch (e, st) {
      AppLogger.debug('Diacríticos de idioma não-JSON ($trimmed): $e', st);
    }
  }
  return trimmed
      .split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
}
