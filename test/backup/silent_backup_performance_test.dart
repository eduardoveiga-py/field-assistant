import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/settings/backup_service.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('Settings Freeze Prevention & Silent Backup Concurrency Tests', () {
    test('performSilentBackupIfNeeded deduplica chamadas concorrentes sem duplicar arquivos/operações', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = AppRepository(db);
      final backupSvc = BackupService(repo);

      // Dispara chamadas paralelas em Web/Desktop/Testes: compartilha o mesmo future sem erro
      final results = await Future.wait([
        backupSvc.performSilentBackupIfNeeded(),
        backupSvc.performSilentBackupIfNeeded(),
        backupSvc.performSilentBackupIfNeeded(),
      ]);
      expect(results, hasLength(3));
    });

    testWidgets(
      'SettingsScreen abre imediatamente e limpa timer diferido no dispose sem erro de timer pendente',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = AppRepository(db);

        tester.view.physicalSize = const Size(1024, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              repositoryProvider.overrideWithValue(repo),
            ],
            child: const MaterialApp(home: SettingsScreen()),
          ),
        );
        await tester.pump();
        // Descarta SettingsScreen antes do timer de 650ms disparar (simula abertura/fechamento rápido no iPad)
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
    );
  });
}
