import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/biometric_auth_service.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/knowledge/knowledge_manager.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/knowledge_base_screen.dart';

class _UnlockedBiometric extends BiometricAuthService {
  @override
  bool get isSessionUnlocked => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('KnowledgeBaseScreen Home Multi-Tag Filter', () {
    testWidgets(
      'Home tag picker searches tags live and selects multiple tags simultaneously',
      (tester) async {
        tester.view.physicalSize = const Size(1100, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = AppRepository(db);
        final km = KnowledgeManager(db: db);

        await km.createNote(
          title: 'Nota sobre Fé',
          content: 'Hebreus 11',
          tags: ['fe-crista'],
        );
        await km.createNote(
          title: 'Nota sobre Profecia',
          content: 'Daniel 2',
          tags: ['profecias'],
        );
        await km.createNote(
          title: 'Nota sobre Oração',
          content: 'Salmos 65',
          tags: ['oracao'],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              repositoryProvider.overrideWithValue(repo),
              biometricAuthServiceProvider.overrideWithValue(
                _UnlockedBiometric(),
              ),
            ],
            child: const MaterialApp(home: KnowledgeBaseScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Nota sobre Fé'), findsOneWidget);
        expect(find.text('Nota sobre Profecia'), findsOneWidget);
        expect(find.text('Nota sobre Oração'), findsOneWidget);

        // Open home Multi-Tag selector
        final filterBtn = find.byKey(const Key('btn_kb_home_tag_filter'));
        expect(filterBtn, findsOneWidget);
        await tester.tap(filterBtn);
        await tester.pumpAndSettle();

        // Search input appears first and filters tags live (accent-insensitive)
        final searchInput = find.byKey(
          const Key('input_multitag_filter_search'),
        );
        expect(searchInput, findsOneWidget);
        await tester.enterText(searchInput, 'fé');
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('chk_filter_tag_fe-crista')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('chk_filter_tag_oracao')), findsNothing);

        await tester.tap(find.byKey(const Key('chk_filter_tag_fe-crista')));
        await tester.pumpAndSettle();

        // Clear search and pick a second tag too
        await tester.enterText(searchInput, '');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('chk_filter_tag_profecias')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('btn_tag_filter_done')));
        await tester.pumpAndSettle();

        // Both selected tags show notes, while 'Nota sobre Oração' is filtered out
        expect(find.text('Nota sobre Fé'), findsOneWidget);
        expect(find.text('Nota sobre Profecia'), findsOneWidget);
        expect(find.text('Nota sobre Oração'), findsNothing);
        expect(find.text('2 tags'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  });
}
