import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:local_auth/local_auth.dart';
import 'package:ministerio_pessoal/core/app_theme.dart';
import 'package:ministerio_pessoal/core/biometric_auth_service.dart';
import 'package:ministerio_pessoal/core/i18n/app_locale_strings.dart';
import 'package:ministerio_pessoal/core/update_checker_service.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/settings/app_settings_manager.dart';
import 'package:ministerio_pessoal/settings/backup_service.dart';
import 'package:ministerio_pessoal/ui/providers.dart' as global_providers;
import 'package:path/path.dart' as p;

class _FakeLocalAuth implements LocalAuthentication {
  bool supported = true;
  bool canCheck = true;
  bool authResult = true;

  @override
  Future<bool> isDeviceSupported() async => supported;

  @override
  Future<bool> get canCheckBiometrics async => canCheck;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #authenticate) {
      return Future<bool>.value(authResult);
    }
    return super.noSuchMethod(invocation);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 1 AppLocaleStrings & Locale Notifier (PT/EN/ES)', () {
    test('Todos os getters e providers em PT-BR, EN-US e ES-ES', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      for (final loc in AppLocaleType.values) {
        final s = AppLocaleStrings.of(loc);
        expect(loc.toLocale.languageCode, isNotEmpty);
        expect(AppLocaleType.fromCode(loc.code), loc);
        expect(AppLocaleType.fromCode(null), AppLocaleType.ptBR);
        expect(
          [
            s.appTitle,
            s.confirm,
            s.cancel,
            s.save,
            s.edit,
            s.delete,
            s.close,
            s.search,
            s.loading,
            s.success,
            s.error,
            s.offlineMode,
            s.navToday,
            s.navPeople,
            s.navPhones,
            s.navAgenda,
            s.navStudies,
            s.navDashboard,
            s.navExperiences,
            s.navNotes,
            s.navLanguages,
            s.navTerritoryMaps,
            s.navSettings,
            s.greetingMorning,
            s.greetingAfternoon,
            s.greetingEvening,
            s.greetingGeneral,
            s.updatesTitle,
            s.updatesCheckBtn,
            s.updatesChecking,
            s.updatesUpToDate,
            s.updatesAvailable,
            s.updatesInstallBtn,
            s.updatesReleaseNotes,
            s.updatesLiveContainerHint,
            s.territoryCoverageIndex,
            s.territoryForgottenZones,
            s.territoryImportExport,
            s.territoryExportKml,
            s.territoryExportGeoJson,
            s.territoryExportCsv,
            s.territoryImportFile,
            s.territoryDuplicateAlert,
            s.doorstepScheduleTitle,
            s.doorstepSuggestedSlots,
            s.doorstepConflictAlert,
            s.doorstepConfirmBooking,
            s.languageAssistantTitle,
            s.languageSituationalPhrases,
            s.languageCompareMode,
            s.languageFlashcards,
            s.languageSearchHistory,
          ].every((v) => v.isNotEmpty),
          isTrue,
        );
      }

      final container = ProviderContainer(
        overrides: [global_providers.databaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);

      await container
          .read(appLocaleTypeProvider.notifier)
          .setLocale(AppLocaleType.enUS);
      expect(container.read(appStringsProvider).confirm, 'Confirm');
      final saved = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals(AppLocaleNotifier.kvKey))).getSingle();
      expect(saved.value, 'en_US');
    });
  });

  group('Phase 1 AppRepository CRUD, Lixeira, Sessões, Idiomas & Queue', () {
    test('Cobre Lixeira (get/restore/permanentlyDelete), StudySessions, Languages e RetryQueue', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = AppRepository(db);

      final person = await repo.createPerson(
        name: 'Carlos Lixeira',
        phone: '111',
        address: 'Rua A',
      );
      expect(
        await repo.applyGeocodedCoordinates(
          personId: person.id,
          expectedAddress: 'Rua A',
          latitude: -3.1,
          longitude: -67.9,
        ),
        isTrue,
      );
      expect(await repo.searchPeople('Carlos'), isNotEmpty);

      final study = await repo.createStudy(
        title: 'Estudo Carlos',
        publicationId: 'lff-book',
        participantPersonIds: [person.id],
      );
      expect((await repo.getPrimaryStudyForPerson(person.id))?.id, study.id);
      expect((await repo.getParticipantsForStudy(study.id)), isNotEmpty);
      expect((await repo.getStudyById(study.id))?.id, study.id);
      await repo.updateStudy(study.copyWith(title: 'Estudo Carlos Rev'));

      final sess = await repo.createStudySession(
        studyId: study.id,
        dateTime: DateTime.now().toUtc(),
        lessonCovered: 3,
        paragraphsCovered: '1-4',
        nextStep: 'Parágrafo 5',
      );
      expect(await repo.getAllSessions(), isNotEmpty);
      await repo.updateStudySession(
        sess.copyWith(sessionNotes: const Value('Ótimo progresso')),
      );
      await repo.deleteStudySession(sess.id);

      final visit = await repo.createVisit(
        personId: person.id,
        dateTime: DateTime.now().toUtc(),
        contactType: 'revisita',
        result: 'Bom',
      );
      expect((await repo.getVisitById(visit.id))?.id, visit.id);
      await repo.updateVisit(visit.copyWith(notes: const Value('Nota visita')));

      final appt = await repo.createAppointment(
        title: 'Revisita Agendada',
        startTime: DateTime.now().toUtc(),
        endTime: DateTime.now().toUtc().add(const Duration(minutes: 30)),
        personId: person.id,
      );
      expect((await repo.getAppointmentById(appt.id))?.id, appt.id);
      final newStart = DateTime.now().toUtc().add(const Duration(days: 1));
      final rescheduled = await repo.rescheduleAppointment(
        oldAppointment: appt,
        newStartTime: newStart,
        newEndTime: newStart.add(const Duration(minutes: 45)),
        durationMinutes: 45,
      );
      expect(rescheduled.previousAppointmentId, appt.id);

      final act = await repo.createActivityRecord(
        date: DateTime.now().toUtc(),
        durationSeconds: 3600,
        modality: 'campo',
      );
      await repo.updateActivityRecord(
        act.copyWith(notes: const Value('Manhã')),
      );

      // Exclusão lógica -> getDeletedItems -> restoreDeletedItem -> delete -> permanentlyDeleteItem
      await repo.deleteVisit(visit.id);
      await repo.deleteStudy(study.id);
      await repo.deleteAppointment(rescheduled.id);
      await repo.deleteActivityRecord(act.id);
      await repo.deletePerson(person.id);

      final trash = await repo.getDeletedItems();
      expect(trash.length, greaterThanOrEqualTo(5));
      for (final item in trash) {
        await repo.restoreDeletedItem(
          item['type'] as String,
          item['id'] as String,
        );
      }
      expect((await repo.getPersonById(person.id)), isNotNull);

      await repo.permanentlyDeleteItem('people', person.id);
      expect(
        (await repo.getPersonById(person.id, includeDeleted: true)),
        isNull,
      );

      // Idiomas
      await repo.createLanguage(
        id: 'lang_tca',
        name: 'Ticuna',
        code: 'tca',
        symbol: 'TCA',
        diacritics: 'ãẽĩõũü',
        isDefault: true,
      );
      expect((await repo.getLanguageById('lang_tca'))?.code, 'tca');
      expect(await repo.getAllLanguages(), isNotEmpty);
      await repo.deleteLanguage('lang_tca');

      // Fila failed -> retrySyncOperation / retryAllFailedOperations / prune / clearAllLocalData
      await repo.createPerson(name: 'Fila Retry');
      final ops = await repo.getPendingSyncOperations();
      expect(ops, isNotEmpty);
      await repo.markSyncOperationFailed(
        ops.first.id,
        'err',
        forceFailed: true,
      );
      expect(await repo.getFailedSyncOperations(), isNotEmpty);
      expect(await repo.retrySyncOperation(ops.first.id), 1);
      await repo.markSyncOperationFailed(
        ops.first.id,
        'err2',
        forceFailed: true,
      );
      expect(await repo.retryAllFailedOperations(), 1);
      await repo.markSyncOperationSuccess(ops.first.id);
      await repo.clearAllLocalData();
      expect(await repo.getAllPeople(), isEmpty);
    });
  });

  group(
    'Phase 1 BackupService Silent Backup, ProtectedKeys & Restore Errors',
    () {
      test('performSilentBackupIfNeeded, isProtectedKvKey e rejeição de arquivos inválidos', () async {
        FlutterSecureStorage.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('bak_cov_');
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final repo = AppRepository(db);
        final service = BackupService(
          repo,
          documentsDirectoryProvider: () async => tempDir,
        );
        addTearDown(() async {
          await db.close();
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        expect(
          BackupService.isProtectedKvKey('device_silent_backup_secret'),
          isTrue,
        );
        expect(
          BackupService.isProtectedKvKey('e2ee_checkpoint_v1_abc'),
          isTrue,
        );
        expect(BackupService.isProtectedKvKey('user_theme_mode'), isFalse);

        await repo.createPerson(name: 'Dado Backup');
        expect(await service.performSilentBackupIfNeeded(), isTrue);
        expect(await service.getLastSilentBackupDate(), isNotNull);
        // Sem force dentro de 24h retorna false
        expect(await service.performSilentBackupIfNeeded(), isFalse);
        // Com force: true regrava atomicamente
        expect(await service.performSilentBackupIfNeeded(force: true), isTrue);

        final exported = await service.exportEncryptedBackup(
          'Pass#2026!',
          iterations: 2000,
        );
        expect(exported, isNotEmpty);
        expect(await service.getLastSafetySnapshotData(), isNull);

        // Rejeições fail-closed de previewBackup
        await expectLater(
          () => service.previewBackup(
            encryptedDataString: '{corrupt',
            password: 'Pass#2026!',
          ),
          throwsA(isA<FormatException>()),
        );
        await expectLater(
          () => service.previewBackup(
            encryptedDataString: exported,
            password: 'WrongPassword',
          ),
          throwsA(isA<Exception>()),
        );
      });
    },
  );

  group('Phase 1 BiometricAuthService Legacy Upgrade, RemovePin & UpdateCheckerService', () {
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
    });

    test('BiometricAuthService upgrade legado SHA-256 -> PBKDF2, authenticateWithBiometrics e removePin', () async {
      const storage = FlutterSecureStorage();
      const salt = 'legacy_salt_hex';
      final legacyHash = crypto.sha256
          .convert(utf8.encode('$salt:4321'))
          .toString();
      await storage.write(key: 'app_security_pin_salt', value: salt);
      await storage.write(key: 'app_security_pin_hash', value: legacyHash);

      final fakeBio = _FakeLocalAuth();
      final svc = BiometricAuthService(
        auth: fakeBio,
        storage: storage,
        pbkdf2Iterations: 1000,
      );

      // Verifica PIN legado e migra transparentemente para PBKDF2
      expect(await svc.verifyPin('4321'), isTrue);
      expect(
        await storage.read(key: 'app_security_pin_kdf'),
        'pbkdf2_hmac_sha256:1000',
      );

      // removePin bloqueia se sem biometria; permite com biometria ativa
      svc.lockSession();
      fakeBio.supported = false;
      await expectLater(() => svc.removePin('4321'), throwsStateError);

      svc.lockSession();
      fakeBio.supported = true;
      expect(await svc.removePin('4321'), isTrue);

      svc.lockSession();
      expect(await svc.authenticateWithBiometrics(), isTrue);
    });

    test('UpdateCheckerService rejeita ausência de SHA-256, erro HTTP e hash divergente', () async {
      final tempDir = await Directory.systemTemp.createTemp('upd_cov_');
      addTearDown(() async {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final mockClient = MockClient((req) async {
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          return http.Response('', 404);
        }
        if (req.url.path.contains('fail500')) {
          return http.Response('err', 500);
        }
        return http.Response.bytes(utf8.encode('APK_PAYLOAD'), 200);
      });
      addTearDown(mockClient.close);

      final checker = UpdateCheckerService(client: mockClient);

      final resNoSha = await checker.downloadAndVerifyUpdate(
        AppUpdateInfo(
          hasUpdate: true,
          currentVersion: '2.0.0',
          latestVersion: '2.1.0',
          releaseDate: '2026-11-30',
          releaseNotes: 'Fix',
          downloadUrl: 'https://example.com/app.apk',
          sourceCatalogUrl: 'https://example.com/apps.json',
        ),
        customSaveDirPath: tempDir.path,
        launchInstaller: false,
      );
      expect(resNoSha.verified, isFalse);

      final resHttp = await checker.downloadAndVerifyUpdate(
        AppUpdateInfo(
          hasUpdate: true,
          currentVersion: '2.0.0',
          latestVersion: '2.1.0',
          releaseDate: '2026-11-30',
          releaseNotes: 'Fix',
          downloadUrl: 'https://example.com/fail500.apk',
          sourceCatalogUrl: 'https://example.com/apps.json',
          sha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        ),
        customSaveDirPath: tempDir.path,
        launchInstaller: false,
      );
      expect(resHttp.verified, isFalse);

      final resMismatch = await checker.downloadAndVerifyUpdate(
        AppUpdateInfo(
          hasUpdate: true,
          currentVersion: '2.0.0',
          latestVersion: '2.1.0',
          releaseDate: '2026-11-30',
          releaseNotes: 'Fix',
          downloadUrl: 'https://example.com/app.apk',
          sourceCatalogUrl: 'https://example.com/apps.json',
          sha256: '0000000000000000000000000000000000000000000000000000000000000000',
        ),
        customSaveDirPath: tempDir.path,
        launchInstaller: false,
      );
      expect(resMismatch.verified, isFalse);
      expect(checker.lastInstallError, contains('SHA-256'));
    });

    testWidgets(
      'AppTheme lightTheme, darkTheme, sunModeTheme e helpers contextuais',
      (tester) async {
        GoogleFonts.config.allowRuntimeFetching = false;
        expect(AppTheme.lightTheme.brightness, Brightness.light);
        expect(AppTheme.darkTheme.brightness, Brightness.dark);
        expect(AppTheme.sunModeTheme.brightness, Brightness.light);

        Color? lightPrimary;
        Color? darkPrimary;
        await tester.pumpWidget(
          Column(
            children: [
              Expanded(
                child: MaterialApp(
                  theme: AppTheme.lightTheme,
                  home: Builder(
                    builder: (ctx) {
                      lightPrimary = AppTheme.primaryColor(ctx);
                      expect(AppTheme.isDark(ctx), isFalse);
                      expect(AppTheme.textPrimary(ctx), AppTheme.textDark);
                      expect(AppTheme.textSecondary(ctx), AppTheme.textMuted);
                      expect(AppTheme.surfaceColor(ctx), AppTheme.surfaceLight);
                      expect(AppTheme.cardColor(ctx), AppTheme.cardLight);
                      AppTheme.subtleBorder(ctx);
                      AppTheme.subtleContainer(ctx);
                      AppTheme.railSurface(ctx);
                      return const SizedBox();
                    },
                  ),
                ),
              ),
              Expanded(
                child: MaterialApp(
                  theme: AppTheme.darkTheme,
                  themeMode: ThemeMode.dark,
                  home: Builder(
                    builder: (ctx) {
                      darkPrimary = AppTheme.primaryColor(ctx);
                      expect(AppTheme.isDark(ctx), isTrue);
                      expect(
                        AppTheme.textPrimary(ctx),
                        AppTheme.darkTextPrimary,
                      );
                      expect(
                        AppTheme.textSecondary(ctx),
                        AppTheme.darkTextMuted,
                      );
                      expect(
                        AppTheme.surfaceColor(ctx),
                        AppTheme.darkScaffoldBg,
                      );
                      expect(AppTheme.cardColor(ctx), AppTheme.darkCardSurface);
                      AppTheme.subtleBorder(ctx);
                      AppTheme.subtleContainer(ctx);
                      AppTheme.railSurface(ctx);
                      return const SizedBox();
                    },
                  ),
                ),
              ),
            ],
          ),
        );
        expect(lightPrimary, AppTheme.lightPrimary);
        expect(darkPrimary, AppTheme.darkPrimary);
      },
    );

    test('BackupService Round-Trip Completo (28 tabelas + mídias + UPDATE em restore) & AppSettingsManager', () async {
      final dir1 = await Directory.systemTemp.createTemp('bak_rt1_');
      final dir2 = await Directory.systemTemp.createTemp('bak_rt2_');
      final db1 = AppDatabase.forTesting(NativeDatabase.memory());
      final db2 = AppDatabase.forTesting(NativeDatabase.memory());
      final repo1 = AppRepository(db1);
      final repo2 = AppRepository(db2);
      addTearDown(() async {
        await db1.close();
        await db2.close();
        if (await dir1.exists()) await dir1.delete(recursive: true);
        if (await dir2.exists()) await dir2.delete(recursive: true);
      });

      final now = DateTime.utc(2026, 11, 30, 14, 0);
      final nowIso = now.toIso8601String();
      final vnFile = File(p.join(dir1.path, 'vn_bak.m4a'))
        ..writeAsBytesSync(utf8.encode('VN_BAK'));
      final twFile = File(p.join(dir1.path, 'tw_bak.m4a'))
        ..writeAsBytesSync(utf8.encode('TW_BAK'));
      final tpFile = File(p.join(dir1.path, 'tp_bak.m4a'))
        ..writeAsBytesSync(utf8.encode('TP_BAK'));
      final docFile = File(p.join(dir1.path, 'doc_bak.pdf'))
        ..writeAsBytesSync(utf8.encode('DOC_BAK'));
      final phoFile = File(p.join(dir1.path, 'pho_bak.jpg'))
        ..writeAsBytesSync(utf8.encode('PHO_BAK'));

      await db1
          .into(db1.people)
          .insert(
            PeopleCompanion.insert(
              id: 'bp1',
              name: 'Pessoa Bak',
              firstContactAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.visits)
          .insert(
            VisitsCompanion.insert(
              id: 'bv1',
              personId: 'bp1',
              dateTimeField: now,
              contactType: 'revisita',
              result: 'positivo',
              notes: const Value('Visita'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.bibleStudies)
          .insert(
            BibleStudiesCompanion.insert(
              id: 'bbs1',
              title: 'Estudo Bak',
              startedAt: now,
              publicationId: 'lff-book',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.studyParticipants)
          .insert(
            StudyParticipantsCompanion.insert(
              id: 'bsp1',
              studyId: 'bbs1',
              personId: 'bp1',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.studySessions)
          .insert(
            StudySessionsCompanion.insert(
              id: 'bss1',
              studyId: 'bbs1',
              dateTimeField: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.appointments)
          .insert(
            AppointmentsCompanion.insert(
              id: 'bap1',
              title: 'Campo',
              startTime: now,
              endTime: now.add(const Duration(hours: 1)),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.activityRecords)
          .insert(
            ActivityRecordsCompanion.insert(
              id: 'bar1',
              date: now,
              durationSeconds: 5400,
              modality: 'campo',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.voiceNotes)
          .insert(
            VoiceNotesCompanion.insert(
              id: 'bvn1',
              personId: 'bp1',
              audioFilePath: Value(vnFile.path),
              transcription: 'Txt',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.phoneContacts)
          .insert(
            PhoneContactsCompanion.insert(
              id: 'bpc1',
              name: 'Tel',
              phone: '9999',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.territoryLandmarks)
          .insert(
            TerritoryLandmarksCompanion.insert(
              id: 'btl1',
              name: 'Marco',
              category: 'igreja',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.familyTies)
          .insert(
            FamilyTiesCompanion.insert(
              id: 'bft1',
              personId: 'bp1',
              relatedPersonName: 'Mãe',
              relationshipType: 'mãe',
              createdAt: now,
            ),
          );
      await db1
          .into(db1.ministryExperiences)
          .insert(
            MinistryExperiencesCompanion.insert(
              id: 'bme1',
              title: 'Exp',
              content: 'Boa',
              dateTimeField: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.personPhotos)
          .insert(
            PersonPhotosCompanion.insert(
              id: 'bpp1',
              personId: 'bp1',
              photoType: 'house',
              filePath: Value(phoFile.path),
              createdAt: now,
            ),
          );
      await db1
          .into(db1.personPublications)
          .insert(
            PersonPublicationsCompanion.insert(
              id: 'bpub1',
              personId: 'bp1',
              publicationTitle: 'Folheto',
              itemType: 'entregue',
              status: 'entregue',
              date: nowIso,
              createdAt: now,
            ),
          );
      await db1
          .into(db1.researchArticles)
          .insert(
            ResearchArticlesCompanion.insert(
              id: 'bra1',
              title: 'Pesq',
              summary: 'S',
              content: 'C',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.researchTags)
          .insert(
            ResearchTagsCompanion.insert(
              id: 'brt1',
              name: 'Tag',
              createdAt: now,
            ),
          );
      await db1
          .into(db1.territorySectors)
          .insert(
            TerritorySectorsCompanion.insert(
              id: 'bts1',
              name: 'Setor',
              createdAt: now,
            ),
          );
      await db1
          .into(db1.knowledgeAreas)
          .insert(
            KnowledgeAreasCompanion.insert(
              id: 'bka1',
              name: 'Área',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.projects)
          .insert(
            ProjectsCompanion.insert(
              id: 'bpr1',
              name: 'Proj',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.tasks)
          .insert(
            TasksCompanion.insert(
              id: 'btk1',
              title: 'Task',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.knowledgeNotes)
          .insert(
            KnowledgeNotesCompanion.insert(
              id: 'bkn1',
              title: 'Nota',
              content: 'Body',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.knowledgeQuestions)
          .insert(
            KnowledgeQuestionsCompanion.insert(
              id: 'bkq1',
              question: 'Q?',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.knowledgeDocuments)
          .insert(
            KnowledgeDocumentsCompanion.insert(
              id: 'bkd1',
              title: 'Doc',
              fileName: 'doc_bak.pdf',
              fileType: 'pdf',
              fileSize: 7,
              filePath: docFile.path,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.knowledgeResources)
          .insert(
            KnowledgeResourcesCompanion.insert(
              id: 'bkr1',
              title: 'Res',
              resourceType: 'link',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.knowledgeLinks)
          .insert(
            KnowledgeLinksCompanion.insert(
              id: 'bkl1',
              sourceType: 'note',
              sourceId: 'bkn1',
              targetType: 'task',
              targetId: 'btk1',
              targetUri: 'app://task/btk1',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.inboxEntries)
          .insert(
            InboxEntriesCompanion.insert(
              id: 'bie1',
              content: 'Inbox',
              capturedAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.appLanguages)
          .insert(
            AppLanguagesCompanion.insert(
              id: 'lang_tca',
              name: 'Ticuna',
              code: 'tca',
              symbol: '🏹',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db1
          .into(db1.ticunaWords)
          .insert(
            TicunaWordsCompanion.insert(
              id: 'btw1',
              word: 'Ngea',
              translation: 'Oi',
              audioPath: Value(twFile.path),
              createdAt: nowIso,
              updatedAt: nowIso,
            ),
          );
      await db1
          .into(db1.ticunaPhrases)
          .insert(
            TicunaPhrasesCompanion.insert(
              id: 'btp1',
              phrase: 'Ngea iẽ',
              translation: 'Tudo bem',
              audioPath: Value(tpFile.path),
              createdAt: nowIso,
              updatedAt: nowIso,
            ),
          );

      final svc1 = BackupService(
        repo1,
        documentsDirectoryProvider: () async => dir1,
      );
      final svc2 = BackupService(
        repo2,
        documentsDirectoryProvider: () async => dir2,
      );

      // Exporta V3 (>= 600k? usa v2 iter 1000 rápido aqui para cobrir todas tabelas) e V3 error guard
      await expectLater(
        () => svc1.exportEncryptedBackupV3('Pass#1', iterations: 10),
        throwsArgumentError,
      );
      final encrypted = await svc1.exportEncryptedBackup(
        'BackupPass!123',
        iterations: 1000,
        formatVersion: 2,
      );

      // 1ª Restauração em banco vazio -> cobre ramos INSERT e cópia de áudio/doc/ticuna
      final prev1 = await svc2.previewBackup(
        encryptedDataString: encrypted,
        password: 'BackupPass!123',
      );
      final res1 = await svc2.commitRestore(prev1);
      expect(res1.restoredRecordsCount, greaterThanOrEqualTo(25));

      // Regrava timestamps antigos em db2 -> 2ª Restauração cobre ramos UPDATE + _reconstituteSyncQueue('UPDATE')
      final oldDt = now.subtract(const Duration(days: 2));
      final oldIso = oldDt.toIso8601String();
      await (db2.update(db2.inboxEntries))
          .write(InboxEntriesCompanion(updatedAt: Value(oldDt)));
      await (db2.update(db2.knowledgeAreas))
          .write(KnowledgeAreasCompanion(updatedAt: Value(oldDt)));
      await (db2.update(db2.projects))
          .write(ProjectsCompanion(updatedAt: Value(oldDt)));
      await (db2.update(db2.tasks))
          .write(TasksCompanion(updatedAt: Value(oldDt)));
      await (db2.update(db2.knowledgeNotes))
          .write(KnowledgeNotesCompanion(updatedAt: Value(oldDt)));
      await (db2.update(db2.knowledgeQuestions))
          .write(KnowledgeQuestionsCompanion(updatedAt: Value(oldDt)));
      await (db2.update(db2.knowledgeDocuments))
          .write(KnowledgeDocumentsCompanion(updatedAt: Value(oldDt)));
      await (db2.update(db2.knowledgeResources))
          .write(KnowledgeResourcesCompanion(updatedAt: Value(oldDt)));
      await (db2.update(db2.knowledgeLinks))
          .write(KnowledgeLinksCompanion(updatedAt: Value(oldDt)));
      await (db2.update(db2.familyTies))
          .write(FamilyTiesCompanion(updatedAt: Value(oldDt)));
      await (db2.update(db2.ministryExperiences))
          .write(MinistryExperiencesCompanion(updatedAt: Value(oldDt)));
      await (db2.update(db2.appLanguages))
          .write(AppLanguagesCompanion(updatedAt: Value(oldDt)));
      await db2.customStatement('UPDATE ticuna_words SET updated_at = ?', [
        oldIso,
      ]);
      await db2.customStatement('UPDATE ticuna_phrases SET updated_at = ?', [
        oldIso,
      ]);

      final prev2 = await svc2.previewBackup(
        encryptedDataString: encrypted,
        password: 'BackupPass!123',
      );
      final res2 = await svc2.commitRestore(prev2);
      expect(res2.restoredRecordsCount, greaterThanOrEqualTo(10));

      // AppSettingsManager, AppSettingsNotifier & AsyncAppSettingsNotifier (FIFO + error handling)
      final mgr = AppSettingsManager(db1);
      void badListener(Map<String, String> _) =>
          throw StateError('listener boom');
      mgr.addListener(badListener);
      await mgr.init();
      await mgr.setString('k1', 'v1');
      expect(mgr.getCachedString('k1'), 'v1');
      await mgr.remove('k1');
      expect(await mgr.getString('k1'), isNull);
      mgr.removeListener(badListener);

      final ctn = ProviderContainer(
        overrides: [global_providers.databaseProvider.overrideWithValue(db1)],
      );
      addTearDown(ctn.dispose);
      final notif = ctn.read(appSettingsNotifierProvider.notifier);
      await notif.setString('ui_k', 'ui_v');
      expect(notif.get('ui_k'), 'ui_v');
      expect(notif.status, AppSettingsStatus.ready);
      expect(notif.lastError, isNull);
      await notif.remove('ui_k');

      final asyncNotif = ctn.read(asyncAppSettingsNotifierProvider.notifier);
      await ctn.read(asyncAppSettingsNotifierProvider.future);
      await asyncNotif.setString('async_k', 'async_v');
      await asyncNotif.remove('async_k');

      final closedDb = AppDatabase.forTesting(NativeDatabase.memory());
      await closedDb.select(closedDb.appKvStore).get();
      await closedDb.close();
      final errMgr = AppSettingsManager(closedDb);
      await errMgr.init();
      expect(errMgr.status, AppSettingsStatus.error);
      expect(errMgr.lastError, isNotNull);
      await expectLater(
        () => errMgr.setString('k_err', 'v'),
        throwsA(anything),
      );

      final errCtn = ProviderContainer(
        overrides: [
          global_providers.databaseProvider.overrideWithValue(closedDb),
        ],
      );
      addTearDown(errCtn.dispose);
      final errAsync = errCtn.read(asyncAppSettingsNotifierProvider.notifier);
      await expectLater(() => errAsync.setString('a', 'b'), throwsA(anything));
      await expectLater(() => errAsync.remove('a'), throwsA(anything));
    });
  });
}
