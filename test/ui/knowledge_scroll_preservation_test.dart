import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/knowledge/knowledge_manager.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/knowledge_base_screen.dart';
import 'package:ministerio_pessoal/ui/widgets/knowledge/knowledge_ui_components.dart';
import 'package:ministerio_pessoal/ui/widgets/knowledge_item_reader_dialog.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Preservação de Posição na Base de Conhecimento ao Salvar Edição', () {
    testWidgets(
      'KnowledgeItemReaderDialog mantém aberto e preserva posição de rolagem ao editar e salvar',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final km = KnowledgeManager(db: db);

        final longParagraphs = List.generate(
          35,
          (i) =>
              'Parágrafo ${i + 1}: Texto longo de leitura contínua para testar rolagem preservada ao salvar alterações.',
        ).join('\n\n');

        final note = await km.createNote(
          title: 'Nota Longa de Teste',
          content: longParagraphs,
          category: 'ministry',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              knowledgeManagerProvider.overrideWithValue(km),
            ],
            child: MaterialApp(
              localizationsDelegates: const [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: const [Locale('pt', 'BR')],
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () {
                      showKnowledgeItemReader(
                        ctx,
                        title: note.title,
                        content: note.content,
                        category: note.category,
                        itemType: 'Nota',
                        keepOpenOnEdit: true,
                        itemStream: km.watchNoteById(note.id).map((latest) {
                          if (latest == null) return null;
                          return KnowledgeReaderItemSnapshot(
                            title: latest.title,
                            content: latest.content,
                            category: latest.category,
                            updatedAt: latest.updatedAt,
                          );
                        }),
                        onEdit: () async {
                          await km.updateNote(
                            note.id,
                            content:
                                '$longParagraphs\n\nTrecho editado no final.',
                          );
                        },
                      );
                    },
                    child: const Text('Abrir Leitor'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir Leitor'));
        await tester.pumpAndSettle();

        // Rola o leitor para longe do topo
        final scrollable = find
            .descendant(
              of: find.byType(KnowledgeItemReaderDialog),
              matching: find.byType(SingleChildScrollView),
            )
            .last;
        await tester.drag(scrollable, const Offset(0, -600));
        await tester.pumpAndSettle();

        final scrollWidgetBefore = tester.widget<SingleChildScrollView>(
          scrollable,
        );
        final offsetBefore = scrollWidgetBefore.controller!.offset;
        expect(offsetBefore, greaterThan(200));

        // Toca em Editar sem fechar o leitor e atualiza a nota
        await tester.tap(find.byKey(const Key('btn_reader_edit')));
        await tester.pumpAndSettle();

        expect(find.byType(KnowledgeItemReaderDialog), findsOneWidget);
        expect(find.textContaining('Trecho editado no final.'), findsOneWidget);

        final scrollWidgetAfter = tester.widget<SingleChildScrollView>(
          scrollable,
        );
        expect(
          scrollWidgetAfter.controller!.offset,
          closeTo(offsetBefore, 5.0),
        );

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 20));
      },
    );

    testWidgets(
      'KnowledgeBaseScreen preserva posição no painel de detalhe após Salvar Alterações',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final km = KnowledgeManager(db: db);

        final longText = List.generate(
          40,
          (i) =>
              'Linha ${i + 1}: Conteúdo detalhado da nota na base de conhecimento.',
        ).join('\n\n');

        await km.createNote(
          title: 'Estudo Extenso',
          content: longText,
          category: 'ministry',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              knowledgeManagerProvider.overrideWithValue(km),
            ],
            child: const MaterialApp(
              localizationsDelegates: [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: [Locale('pt', 'BR')],
              home: KnowledgeBaseScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Seleciona a nota no split-view
        await tester.tap(find.text('Estudo Extenso'));
        await tester.pumpAndSettle();

        final detailScrollFinder = find.byKey(
          const PageStorageKey('kb_note_detail_scroll_'),
        );
        // Localiza o SingleChildScrollView pelo PageStorageKey dinâmico
        final detailScroll = find.byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.key is PageStorageKey &&
              (w.key as PageStorageKey).value.toString().startsWith(
                'kb_note_detail_scroll_',
              ),
        );
        expect(detailScrollFinder, findsNothing);
        expect(detailScroll, findsOneWidget);

        await tester.drag(detailScroll, const Offset(0, -500));
        await tester.pumpAndSettle();

        final offsetBefore = tester
            .widget<SingleChildScrollView>(detailScroll)
            .controller!
            .offset;
        expect(offsetBefore, greaterThan(150));

        // Abre edição pelo menu do cartão à esquerda enquanto o painel de leitura à direita está rolado, e salva
        final cardMore = find.descendant(
          of: find.byType(KnowledgeNoteListCard),
          matching: find.byIcon(Icons.more_vert),
        );
        await tester.tap(cardMore.first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Editar Nota'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('btn_note_form_save')));
        await tester.pumpAndSettle();

        final offsetAfter = tester
            .widget<SingleChildScrollView>(detailScroll)
            .controller!
            .offset;
        expect(offsetAfter, closeTo(offsetBefore, 10.0));

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 20));
      },
    );
  });
}
