import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/knowledge/knowledge_manager.dart';
import 'package:ministerio_pessoal/knowledge/reading_bookmark_service.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/widgets/knowledge_item_reader_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ReadingBookmarkService & Page Bookmark Reader UI', () {
    late AppDatabase db;
    late KnowledgeManager km;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      km = KnowledgeManager(db: db);
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'saveBookmark persists in AppKvStore and syncs to note propertiesJson',
      () async {
        final note = await km.createNote(
          title: 'Artigo Longo',
          content: List.generate(
            40,
            (i) => 'Parágrafo $i de leitura.',
          ).join('\n\n'),
        );

        await ReadingBookmarkService.saveBookmark(
          db,
          entry: ReadingBookmarkEntry(
            itemId: 'note:${note.id}',
            title: note.title,
            itemType: 'Nota',
            scrollOffset: 420.0,
            maxScrollExtent: 1000.0,
            progress: 0.42,
            updatedAt: DateTime.utc(2026, 12, 3),
          ),
        );

        final loaded = await ReadingBookmarkService.getBookmark(
          db,
          'note:${note.id}',
        );
        expect(loaded, isNotNull);
        expect(loaded!.percent, 42);
        expect(loaded.scrollOffset, closeTo(420.0, 0.1));

        final refreshedNote = await (db.select(
          db.knowledgeNotes,
        )..where((t) => t.id.equals(note.id))).getSingle();
        final fromNote = ReadingBookmarkService.fromNotePropertiesJson(
          refreshedNote.propertiesJson,
          noteId: refreshedNote.id,
          title: refreshedNote.title,
        );
        expect(fromNote?.percent, 42);

        await ReadingBookmarkService.clearBookmark(db, 'note:${note.id}');
        expect(
          await ReadingBookmarkService.getBookmark(db, 'note:${note.id}'),
          isNull,
        );
      },
    );

    testWidgets(
      'KnowledgeItemReaderDialog saves scroll position and jumps back to bookmark',
      (tester) async {
        final note = await km.createNote(
          title: 'Discurso Extenso',
          content: List.generate(
            60,
            (i) =>
                'Bloco $i com bastante texto para gerar rolagem extensa na leitura.',
          ).join('\n\n'),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: Scaffold(
                body: KnowledgeItemReaderDialog(
                  title: note.title,
                  content: note.content,
                  category: 'study',
                  itemType: 'Nota',
                  backlinkTargetType: 'note',
                  backlinkTargetId: note.id,
                  bookmarkItemId: 'note:${note.id}',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Scroll down mid-document
        await tester.drag(
          find.byType(SingleChildScrollView).last,
          const Offset(0, -500),
        );
        await tester.pumpAndSettle();

        // Bookmark current position
        await tester.tap(find.byKey(const Key('btn_reader_bookmark_page')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('banner_reader_bookmark')), findsOneWidget);
        expect(
          find.byKey(const Key('btn_reader_jump_bookmark')),
          findsOneWidget,
        );

        final saved = await ReadingBookmarkService.getBookmark(
          db,
          'note:${note.id}',
        );
        expect(saved, isNotNull);
        expect(saved!.scrollOffset, greaterThan(0));

        // Scroll back to top, then click "Voltar onde parei"
        await tester.drag(
          find.byType(SingleChildScrollView).last,
          const Offset(0, 600),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('btn_reader_jump_bookmark')));
        await tester.pumpAndSettle();

        // Clear bookmark
        await tester.tap(find.byKey(const Key('btn_reader_clear_bookmark')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('banner_reader_bookmark')), findsNothing);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      },
    );
  });
}
