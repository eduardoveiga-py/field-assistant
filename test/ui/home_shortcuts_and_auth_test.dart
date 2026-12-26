import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/today_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  testWidgets(
    'Tela Inicial exibe todos os filtros e ícones dos módulos sem truncamento',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      await tester.binding.setSurfaceSize(const Size(1100, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const MaterialApp(
            localizationsDelegates: [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: [Locale('pt', 'BR')],
            home: Scaffold(body: TodayScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Principais'), findsOneWidget);
      expect(find.text('Ministério'), findsOneWidget);
      expect(find.text('Produtividade'), findsOneWidget);
      expect(find.text('Ferramentas'), findsOneWidget);
      expect(find.text('Finanças'), findsWidgets);
      expect(find.textContaining('Todos ('), findsOneWidget);

      await tester.tap(find.textContaining('Todos ('));
      await tester.pumpAndSettle();

      expect(find.text('Idiomas & Trad.'), findsOneWidget);
      expect(find.text('Cartas & Atas'), findsOneWidget);
      expect(find.text('Pastas de Serviço'), findsOneWidget);
      expect(find.text('Gravuras'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    },
  );
}
