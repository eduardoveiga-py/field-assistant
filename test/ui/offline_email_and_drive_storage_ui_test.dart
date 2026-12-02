import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/biometric_auth_service.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/inbox/email_offline_cache_service.dart';
import 'package:ministerio_pessoal/inbox/jw_email_service.dart';
import 'package:ministerio_pessoal/sync/crypto/recovery_key_store.dart';
import 'package:ministerio_pessoal/sync/media_sync_preference_service.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/inbox_screen.dart';
import 'package:ministerio_pessoal/ui/screens/settings_screen.dart';

class _UnlockedBiometric extends BiometricAuthService {
  @override
  bool get isSessionUnlocked => true;
}

class _StubJwEmailService extends JwEmailService {
  _StubJwEmailService({required super.db, required super.biometricAuth});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    RecoveryKeyStore.resetForTesting();
  });

  testWidgets(
    'Ajustes controla preferências de Drive Cifrado, políticas por categoria e migração segura',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = AppRepository(db);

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
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('drive_media_storage_panel')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('drive_media_storage_panel')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('drive_media_storage_panel')),
        findsOneWidget,
      );

      // Alterna switch Drive Cifrado -> false -> true
      await tester.tap(
        find.byKey(const ValueKey('drive_media_storage_switch')),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();
      expect(
        await MediaSyncPreferenceService.isGoogleDrivePreferred(db),
        isFalse,
      );

      await tester.tap(
        find.byKey(const ValueKey('drive_media_storage_switch')),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();
      expect(
        await MediaSyncPreferenceService.isGoogleDrivePreferred(db),
        isTrue,
      );

      // Altera política de Documentos para Sob demanda
      await tester.ensureVisible(
        find.byKey(const ValueKey('media_policy_dropdown_knowledgeDocuments')),
      );
      await tester.tap(
        find.byKey(const ValueKey('media_policy_dropdown_knowledgeDocuments')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sob demanda').last);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();
      expect(
        await MediaSyncPreferenceService.getPolicy(
          db,
          MediaSyncCategory.knowledgeDocuments,
        ),
        MediaDownloadPolicy.onDemandOnly,
      );

      // Botão de migração quando sem login exibe aviso explícito sem silêncio
      await tester.ensureVisible(
        find.byKey(const ValueKey('migrate_supabase_to_drive_btn')),
      );
      await tester.tap(
        find.byKey(const ValueKey('migrate_supabase_to_drive_btn')),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Conecte sua conta Supabase'), findsOneWidget);

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Inbox salva e-mail completo offline e arquiva anexo para Base / Drive Cifrado',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = AppRepository(db);
      final now = DateTime.now().toUtc();

      const entryId = 'email_ui_offline_1';
      final attBase64 = base64Encode(utf8.encode('%PDF-1.4\nMapa S1\n%%EOF'));
      final attachments = [
        {
          'attachmentId': 'att_s1',
          'name': 'mapa_s1.pdf',
          'mimeType': 'application/pdf',
          'size': 25,
          'base64': attBase64,
        },
      ];
      final msgMeta = jsonEncode({
        'email': {
          'id': 'ui_offline_1',
          'subject': 'Território Setor 1',
          'from': 'secretario@exemplo.org',
          'to': 'eu@gmail.com',
          'date': now.toIso8601String(),
          'bodyText': 'Segue mapa em anexo.',
          'bodyHtml': '<p>Segue mapa em anexo.</p>',
          'isRead': false,
          'attachments': attachments,
          'accountEmail': 'eu@gmail.com',
        },
      });

      await db
          .into(db.inboxEntries)
          .insert(
            InboxEntriesCompanion.insert(
              id: entryId,
              sourceType: const drift.Value('email'),
              content: 'Território Setor 1\nSegue mapa em anexo.',
              metadata: drift.Value(msgMeta),
              attachments: drift.Value(jsonEncode(attachments)),
              capturedAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            repositoryProvider.overrideWithValue(repo),
            jwEmailServiceProvider.overrideWithValue(
              _StubJwEmailService(db: db, biometricAuth: _UnlockedBiometric()),
            ),
            biometricAuthServiceProvider.overrideWithValue(
              _UnlockedBiometric(),
            ),
          ],
          child: const MaterialApp(home: InboxScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('JW Mail'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Território Setor 1').first);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('btn_email_save_offline')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('btn_email_save_offline')));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();

      final offlineStatus = await EmailOfflineCacheService.getStatus(
        db,
        entryId,
      );
      expect(offlineStatus.cachedAttachmentCount, 1);

      final uploadBtn = find.byKey(const ValueKey('btn_archive_attachment_0'));
      expect(uploadBtn, findsOneWidget);
      await tester.ensureVisible(uploadBtn);
      await tester.pumpAndSettle();
      await tester.tap(uploadBtn);
      var savedDocs = await db.select(db.knowledgeDocuments).get();
      for (var i = 0; i < 10 && savedDocs.isEmpty; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();
        savedDocs = await db.select(db.knowledgeDocuments).get();
      }

      expect(savedDocs.length, 1);
      expect(savedDocs.first.fileName, 'mapa_s1.pdf');

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
