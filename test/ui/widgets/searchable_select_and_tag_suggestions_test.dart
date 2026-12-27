import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/widgets/searchable_select.dart';
import 'package:ministerio_pessoal/ui/widgets/tag_input_with_suggestions.dart';

void main() {
  group('SearchableSelect & TagInputWithSuggestions Tests', () {
    testWidgets(
      'SearchableDropdownFormField opens with search input first and filters options live ignoring accents',
      (tester) async {
        String? pickedValue = 'campo';

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) =>
                    SearchableDropdownFormField<String>(
                      key: const Key('test_dropdown'),
                      initialValue: pickedValue,
                      decoration: const InputDecoration(
                        labelText: 'Modalidade',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'campo',
                          child: Text('De Casa em Casa'),
                        ),
                        DropdownMenuItem(
                          value: 'pregacao',
                          child: Text('Pregação Pública'),
                        ),
                        DropdownMenuItem(
                          value: 'estudo',
                          child: Text('Estudo Bíblico'),
                        ),
                      ],
                      onChanged: (v) => setState(() => pickedValue = v),
                    ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('test_dropdown')));
        await tester.pumpAndSettle();

        final searchField = find.byKey(
          const Key('searchable_select_search_field'),
        );
        expect(searchField, findsOneWidget);
        expect(find.text('De Casa em Casa'), findsWidgets);
        expect(find.text('Pregação Pública'), findsOneWidget);
        expect(find.text('Estudo Bíblico'), findsOneWidget);

        // Pesquisa sem acento "pregacao" deve filtrar apenas "Pregação Pública"
        await tester.enterText(searchField, 'pregacao');
        await tester.pumpAndSettle();

        expect(find.text('Pregação Pública'), findsOneWidget);
        expect(find.text('Estudo Bíblico'), findsNothing);

        await tester.tap(find.text('Pregação Pública'));
        await tester.pumpAndSettle();

        expect(pickedValue, equals('pregacao'));
      },
    );

    testWidgets(
      'SearchableDropdownButton and SearchablePopupMenuButton filter and invoke selection',
      (tester) async {
        String current = 'um';
        String? lastMenuAction;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Row(
                children: [
                  SearchableDropdownButton<String>(
                    key: const Key('btn_dropdown'),
                    value: current,
                    items: const [
                      DropdownMenuItem(value: 'um', child: Text('Opção Um')),
                      DropdownMenuItem(
                        value: 'dois',
                        child: Text('Opção Dois'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) current = v;
                    },
                  ),
                  SearchablePopupMenuButton<String>(
                    key: const Key('btn_popup'),
                    tooltip: 'Ações',
                    onSelected: (v) => lastMenuAction = v,
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'editar',
                        child: Text('Editar Item'),
                      ),
                      PopupMenuItem(
                        value: 'excluir',
                        child: Text('Excluir Item'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('btn_dropdown')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('searchable_select_search_field')),
          'dois',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Opção Dois'));
        await tester.pumpAndSettle();
        expect(current, equals('dois'));

        await tester.tap(find.byKey(const Key('btn_popup')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('searchable_select_search_field')),
          'excluir',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Excluir Item'));
        await tester.pumpAndSettle();
        expect(lastMenuAction, equals('excluir'));
      },
    );

    testWidgets(
      'TagInputWithSuggestions loads registered DB tags, filters and adds in 1 click normalized',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final now = DateTime.now().toUtc();
        await db
            .into(db.knowledgeNotes)
            .insert(
              KnowledgeNotesCompanion.insert(
                id: 'n1',
                title: 'Nota Existente',
                content: 'Texto',
                tags: const Value('["revisita-ativa", "estudo-biblico"]'),
                createdAt: now,
                updatedAt: now,
              ),
            );

        List<String> currentTags = [];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) => TagInputWithSuggestions(
                    selectedTags: currentTags,
                    onTagsChanged: (next) => setState(() => currentTags = next),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('#revisita-ativa'), findsOneWidget);
        expect(find.text('#estudo-biblico'), findsOneWidget);

        // Adiciona sugestão com 1 clique
        await tester.tap(find.text('#revisita-ativa'));
        await tester.pumpAndSettle();
        expect(currentTags, equals(['revisita-ativa']));

        // Digita nova tag com maiúsculas, acentos e espaço
        await tester.enterText(find.byType(TextField), 'Ação Social');
        await tester.pumpAndSettle();
        expect(find.text('Padrão salvo: #acao-social'), findsOneWidget);

        await tester.tap(find.byTooltip('Adicionar tag padronizada'));
        await tester.pumpAndSettle();
        expect(currentTags, equals(['revisita-ativa', 'acao-social']));
      },
    );
  });
}
