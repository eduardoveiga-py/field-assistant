import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/knowledge/knowledge_manager.dart';
import 'package:ministerio_pessoal/knowledge/note_cover_config.dart';
import 'package:ministerio_pessoal/ui/widgets/knowledge/knowledge_ui_components.dart';
import 'package:ministerio_pessoal/ui/widgets/knowledge/note_cover_picker_dialog.dart';
import 'package:ministerio_pessoal/ui/widgets/knowledge/second_brain_database_views.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Area Default Cover Inheritance & Compact Cards', () {
    late AppDatabase db;
    late KnowledgeManager km;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      km = KnowledgeManager(db: db);
    });

    tearDown(() async {
      await db.close();
    });

    test('Area default cover is inherited by areaId or area tag, overridden by note cover, or disabled explicitly', () async {
      const areaCover = NoteCoverConfig(
        presetId: 'emerald_field',
        iconId: 'bible',
      );
      final area = await km.createArea(
        name: 'Ministério',
        coverJson: NoteCoverConfig.encodeAreaCoverJson(areaCover),
      );

      final inheritedByAreaId = await km.createNote(
        title: 'Nota da Área',
        content: 'Conteúdo bíblico.',
        areaId: area.id,
        tags: ['primeira', 'segunda'],
      );

      final inheritedByTag = await km.createNote(
        title: 'Nota etiquetada com a Área',
        content: 'Sem areaId, mas com tag.',
        tags: ['ministerio', 'campo'],
      );

      const customCover = NoteCoverConfig(
        presetId: 'amber_lantern',
        iconId: 'lightbulb',
      );
      final overridden = await km.createNote(
        title: 'Nota sobrescrita',
        content: 'Capa própria.',
        areaId: area.id,
        properties: NoteCoverConfig.mergeCoverIntoPropertiesMap(
          const {},
          customCover,
        ),
      );

      final optedOut = await km.createNote(
        title: 'Nota sem capa explícita',
        content: 'Opt-out.',
        areaId: area.id,
        properties: NoteCoverConfig.mergeCoverIntoPropertiesMap(
          const {},
          null,
          explicitNone: true,
        ),
      );

      final areas = [area];
      expect(
        NoteCoverConfig.resolveEffectiveCover(
          note: inheritedByAreaId,
          areas: areas,
        )?.presetId,
        'emerald_field',
      );
      expect(
        NoteCoverConfig.resolveEffectiveCover(
          note: inheritedByTag,
          areas: areas,
        )?.presetId,
        'emerald_field',
      );
      expect(
        NoteCoverConfig.resolveEffectiveCover(
          note: overridden,
          areas: areas,
        )?.presetId,
        'amber_lantern',
      );
      expect(
        NoteCoverConfig.resolveEffectiveCover(note: optedOut, areas: areas),
        isNull,
      );
    });

    testWidgets(
      'Cards render title over compact inherited cover and show ONLY the first tag',
      (tester) async {
        const areaCover = NoteCoverConfig(
          presetId: 'aurora_indigo',
          iconId: 'bible',
        );
        final area = await km.createArea(
          name: 'Estudo Pessoal',
          coverJson: NoteCoverConfig.encodeAreaCoverJson(areaCover),
        );
        final note = await km.createNote(
          title: 'Estudo Profundo de Romanos',
          content: 'Meditação semanal detalhada sobre Romanos 8.',
          areaId: area.id,
          tags: ['romanos', 'teologia', 'escatologia'],
        );
        final areasById = {area.id: area};

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  KnowledgeNoteListCard(
                    note: note,
                    tags: const ['romanos', 'teologia', 'escatologia'],
                    formattedDate: '03/12/2026',
                    isSelected: false,
                    isDark: false,
                    areas: [area],
                    onTap: () {},
                    trailingMenu: const Icon(Icons.more_vert),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Title overlaid inside the Stack with NoteCoverHeaderBackground
        final titleFinder = find.text('Estudo Profundo de Romanos');
        expect(titleFinder, findsOneWidget);
        expect(find.byType(NoteCoverHeaderBackground), findsOneWidget);
        final stackAncestors = find.ancestor(
          of: titleFinder,
          matching: find.byType(Stack),
        );
        expect(stackAncestors, isNotNull);

        // Only first tag appears on card
        expect(find.text('#romanos'), findsOneWidget);
        expect(find.text('#teologia'), findsNothing);
        expect(find.text('#escatologia'), findsNothing);

        // Gallery view also puts title on cover and shows only first tag
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NotesGalleryView(
                notes: [note],
                areasById: areasById,
                isDark: false,
                formatDate: (_) => '03/12/2026',
                onOpenNote: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Estudo Profundo de Romanos'), findsOneWidget);
        expect(find.byType(NoteCoverHeaderBackground), findsOneWidget);
        expect(find.text('#romanos'), findsOneWidget);
        expect(find.text('#teologia'), findsNothing);

        // Table view also displays only first tag
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NotesTableView(
                notes: [note],
                areasById: areasById,
                isDark: false,
                formatDate: (_) => '03/12/2026',
                onOpenNote: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('#romanos'), findsOneWidget);
        expect(find.text('#teologia'), findsNothing);
      },
    );
  });
}
