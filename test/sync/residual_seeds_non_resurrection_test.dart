import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/picture_bank/picture_entry_model.dart';
import 'package:ministerio_pessoal/sync/synced_kv_bridge.dart';
import 'package:ministerio_pessoal/ticuna/ticuna_repository.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group(
    'Eliminação definitiva de dados residuais (Ticuna & Gravuras Holder)',
    () {
      test('PictureBankManager vazio nunca auto-semeia imagens placeholder_ e limpa seed_pic_* legadas preservando gravuras reais', () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);

        // 1. Banco vazio retorna lista vazia sem gerar placeholder_*.png
        final emptyLoaded = await PictureBankManager.loadPictures(db);
        expect(emptyLoaded, isEmpty);

        // 2. Insere mistura de legadas placeholder + 1 gravura real do usuário
        final now = DateTime.utc(2026, 12, 1);
        await PictureBankManager.saveAll(db, [
          PictureEntry(
            id: 'seed_pic_1',
            caption: 'Rio Solimões Holder',
            tags: const ['solimoes'],
            imageData: 'assets/images/placeholder_solimoes.png',
            createdAt: now,
            updatedAt: now,
          ),
          PictureEntry(
            id: 'real_user_pic',
            caption: 'Foto Real de Campo',
            tags: const ['campo'],
            imageData: 'data:image/png;base64,iVBORw0KGgo=',
            createdAt: now,
            updatedAt: now,
          ),
        ]);

        final cleaned = await PictureBankManager.loadPictures(db);
        expect(cleaned.length, equals(1));
        expect(cleaned.single.id, equals('real_user_pic'));

        // 3. Tombstone E2EE foi gravado e bloqueia ressurreição por pull remoto
        await SyncedKvBridge.applyRemoteEntry(
          db,
          key: 'picture_bank_entries_v1',
          remoteValueJson: jsonEncode([
            {
              'id': 'seed_pic_1',
              'caption': 'Tentativa de Ressurreição',
              'tags': ['solimoes'],
              'imageData': 'assets/images/placeholder_solimoes.png',
              'createdAt': now.toIso8601String(),
              'updatedAt': now.add(const Duration(days: 5)).toIso8601String(),
            },
            {
              'id': 'real_user_pic',
              'caption': 'Foto Real de Campo',
              'tags': ['campo'],
              'imageData': 'data:image/png;base64,iVBORw0KGgo=',
              'createdAt': now.toIso8601String(),
              'updatedAt': now.toIso8601String(),
            },
          ]),
          remoteUpdatedAt: now.add(const Duration(days: 5)),
          remoteRevision: 4,
        );

        final afterSync = await PictureBankManager.loadPictures(db);
        expect(afterSync.any((p) => p.id == 'seed_pic_1'), isFalse);
        expect(afterSync.any((p) => p.id == 'real_user_pic'), isTrue);
      });

      test('TicunaRepository não re-semeia após exclusão manual nem após purgeBuiltInSeedItems()', () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);

        final repo = TicunaRepository(db);
        final initialWords = await repo.getAllWords();
        expect(initialWords, isNotEmpty);

        // Usuário adiciona uma palavra própria
        final customWord = await repo.addWord(
          word: 'Ngoxü̃ Personalizada',
          translation: 'Palavra real do usuário',
        );

        // Usuário limpa o pacote inicial residual
        final purged = await repo.purgeBuiltInSeedItems();
        expect(purged.words, greaterThan(0));
        expect(purged.phrases, greaterThan(0));

        // Palavra real do usuário foi 100% preservada
        var currentWords = await repo.getAllWords();
        expect(currentWords.length, equals(1));
        expect(currentWords.single.id, equals(customWord.id));
        expect(await repo.getAllPhrases(), isEmpty);

        // Reabrir o repositório NUNCA mais re-insere o pacote padrão
        final reopenedRepo = TicunaRepository(db);
        currentWords = await reopenedRepo.getAllWords();
        expect(currentWords.length, equals(1));
        expect(currentWords.single.id, equals(customWord.id));
        expect(await reopenedRepo.getAllPhrases(), isEmpty);

        // Apagar até a última palavra também não re-semeia na próxima abertura
        await reopenedRepo.deleteWord(customWord.id);
        final thirdRepo = TicunaRepository(db);
        expect(await thirdRepo.getAllWords(), isEmpty);
        expect(await thirdRepo.getAllPhrases(), isEmpty);
      });

      test('SyncedKvBridge preserva flags ticuna_skip_initial_seed e picture_bank_skip_seed como true irreversíveis em merge', () {
        expect(
          SyncedKvBridge.isSyncableKey(TicunaRepository.skipSeedKvKey),
          isTrue,
        );
        expect(
          SyncedKvBridge.isSyncableKey(TicunaRepository.deletedSeedKeysKvKey),
          isTrue,
        );
        expect(
          SyncedKvBridge.isSyncableKey(PictureBankManager.skipSeedKvKey),
          isTrue,
        );
        expect(
          SyncedKvBridge.isSyncableKey(PictureBankManager.deletedIdsKvKey),
          isTrue,
        );

        final mergedSkip = SyncedKvBridge.mergeSyncedKvPayloads(
          key: TicunaRepository.skipSeedKvKey,
          localData: {'valueJson': 'true', 'updatedAt': '2026-12-01T00:00:00Z'},
          remoteData: {
            'valueJson': 'false',
            'updatedAt': '2026-12-05T00:00:00Z',
          },
        );
        expect(mergedSkip['valueJson'], equals('true'));
      });
    },
  );
}
