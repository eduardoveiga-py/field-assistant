import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/feature_registry.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_port_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_repository.dart';
import 'package:ministerio_pessoal/knowledge/knowledge_manager.dart';
import 'package:ministerio_pessoal/knowledge/knowledge_search_common.dart';
import 'package:ministerio_pessoal/ui/main_navigation_shell.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/hourglass_hub_screen.dart';

String _syntheticHourglassJson() => jsonEncode({
  'congregation': {
    'id': 99001,
    'number': 880123,
    'name': 'Congregação Modelo Teste',
    'address': 'Rua Central, 100',
    'phone': '0000-0000',
    'mmdow': 3,
    'mmtime': '19:30:00',
    'wmdow': 0,
    'wmtime': '09:30:00',
    'custom_unknown': 'preservar-lossless',
  },
  'publishers': [
    {
      'id': 101,
      'firstname': 'Ana',
      'lastname': 'Silva',
      'middlename': '',
      'status': 'Regular Pioneer',
      'appt': 'Elder',
      'group_id': 1,
      'cellphone': '+55 92 90000-0001',
      'tags': ['pioneiro'],
      'emergencycontacts': [
        {
          'name': 'Contato Teste',
          'relationship': 'Cônjuge',
          'phone': '90000-0002',
        },
      ],
    },
    {
      'id': 102,
      'firstname': 'Bruno',
      'lastname': 'Costa',
      'middlename': '',
      'status': 'Baptized Publisher',
      'appt': 'MS',
      'group_id': 1,
      'cellphone': '+55 92 90000-0003',
      'tags': [],
    },
    {
      'id': 103,
      'firstname': 'Clara',
      'lastname': 'Mendes',
      'middlename': '',
      'status': 'Regular Pioneer',
      'appt': null,
      'group_id': 1,
      'tags': [],
    },
  ],
  'notPublishers': [
    {
      'id': 501,
      'users_id': 999,
      'firstname': 'Lucas',
      'lastname': 'Apoio',
      'npreason': 'Associado',
      'status': 'Not Publisher',
    },
  ],
  'addresses': [
    {'id': 201, 'line1': 'Av. Principal', 'city': 'Cidade Teste'},
  ],
  'fsGroups': [
    {
      'id': 1,
      'name': 'Grupo 1 — Centro',
      'overseer_id': 101,
      'assistant_id': 102,
    },
  ],
  'attendance': {
    'attendance': [
      {
        'month': '2026-10',
        'attendanceGroupId': 0,
        'mwAvg': 48,
        'mwCount': 4,
        'mwTotal': 192,
        'weAvg': 56,
        'weCount': 4,
        'weTotal': 224,
      },
      {
        'month': '2026-11',
        'attendanceGroupId': 0,
        'mwAvg': 51,
        'mwCount': 4,
        'mwTotal': 204,
        'weAvg': 60,
        'weCount': 4,
        'weTotal': 240,
      },
    ],
    'attendanceGroups': [
      {'id': 0, 'name': ''},
    ],
  },
  'reports': [
    {
      'id': 7001,
      'user': {'id': 101},
      'month': 10,
      'year': 2026,
      'minutes': 3120,
      'minutes_as_hours': '52',
      'credithours': 4,
      'studies': 3,
      'pioneer': 'Regular',
      'remarks': null,
    },
    {
      'id': 7002,
      'user': {'id': 102},
      'month': 10,
      'year': 2026,
      'minutes': 0,
      'minutes_as_hours': '0',
      'studies': 1,
      'pioneer': null,
    },
  ],
  'monthlyTotals': [
    {
      'month': '2026-10',
      'pub': {
        'active': 30,
        'count': 12,
        'hours': 0,
        'minutes': 0,
        'studies': 14,
      },
      'aux': {
        'active': 0,
        'count': 2,
        'hours': 30,
        'minutes': 1800,
        'studies': 3,
      },
      'reg': {
        'active': 0,
        'count': 5,
        'hours': 255,
        'minutes': 15300,
        'studies': 18,
      },
    },
  ],
  'privileges': {
    'conductFS': [101, 102],
    'wt_conductor': [101],
  },
  'userPrivileges': [
    {'congregation_id': 99001, 'user_id': 101, 'conductFS': true},
  ],
  'territories': [
    {
      'id': 301,
      'number': 'T-01',
      'locality': 'Betânia Centro',
      'business': false,
      'url': '',
      'boundaries': jsonEncode({
        'type': 'MultiPolygon',
        'coordinates': [
          [
            [
              [-68.001, -3.101],
              [-68.002, -3.101],
              [-68.002, -3.102],
              [-68.001, -3.102],
              [-68.001, -3.101],
            ],
          ],
        ],
      }),
      'disabled': false,
      'tags': ['betania'],
    },
    {
      'id': 302,
      'number': 'T-02',
      'locality': 'Cidade Norte',
      'business': false,
      'url': '',
      'boundaries': null,
      'disabled': false,
      'tags': [],
    },
  ],
  'territoryRecords': [
    {
      'id': 901,
      'territory_id': 301,
      'user_id': 101,
      'start': '2026-01-10',
      'end': '2026-02-15',
      'tags': [],
    },
  ],
  'territoryAddresses': [
    {
      'id': 4001,
      'territoryId': 301,
      'sortOrder': 1,
      'line1': 'Rua das Flores, 42',
      'city': 'Cidade Teste',
      'dnc': false,
      'location': {'x': -68.0015, 'y': -3.1015},
      'tags': [],
    },
    {
      'id': 4002,
      'territoryId': 301,
      'sortOrder': 2,
      'line1': 'Rua das Flores, 88',
      'city': 'Cidade Teste',
      'dnc': true,
      'notes': 'Não bater',
      'location': {'x': -68.0017, 'y': -3.1017},
      'tags': [],
    },
  ],
});

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('HourglassPortService & HourglassRepository', () {
    test('parseBackupJson + saveWorkspace + exportToJson mantém fidelidade lossless, saúde S-13, GeoJSON e ritmo de pioneiros', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final repo = HourglassRepository(db: db);
      final parsed = await repo.importBackupJson(_syntheticHourglassJson());

      expect(parsed.congregation.name, equals('Congregação Modelo Teste'));
      expect(parsed.publishers.length, equals(3));
      expect(parsed.fieldConductorNames, containsAll(['Ana', 'Bruno']));

      // Verifica saúde S-13 + sugestão de rodízio (T-02 nunca trabalhado vem antes de T-01)
      final refNow = DateTime(2026, 12, 5);
      final health = parsed.buildTerritoryHealthList(now: refNow);
      expect(health.length, equals(2));
      expect(
        health.firstWhere((h) => h.territory.number == 'T-01').dncCount,
        equals(1),
      );
      expect(
        health.firstWhere((h) => h.territory.number == 'T-02').healthStatus,
        equals(HourglassTerritoryHealthStatus.neverWorked),
      );
      final suggested = parsed.suggestedTerritoriesForSchedule(now: refNow);
      expect(suggested.first.territory.number, equals('T-02'));

      // Extração de polígono GeoJSON
      final polys = parsed.territories.first.extractPolygons();
      expect(polys.length, equals(1));
      expect(polys.first.length, equals(5));
      expect(parsed.territories.first.centroidPoint(), isNotNull);

      // Checkout S-13 e Toggle DNC refletidos no JSON exportado lossless
      await repo.checkoutTerritory(
        territoryId: 302,
        userId: 102,
        startDate: DateTime(2026, 12, 5),
      );
      await repo.toggleAddressDnc(4001, true);

      final updatedWs = await repo.loadWorkspace();
      final t302Health = updatedWs
          .buildTerritoryHealthList(now: refNow)
          .firstWhere((h) => h.territory.id == 302);
      expect(
        t302Health.healthStatus,
        equals(HourglassTerritoryHealthStatus.assigned),
      );
      expect(t302Health.currentHolderName, equals('Bruno Costa'));

      final exportedStr = HourglassPortService.exportToJson(updatedWs);
      final exportedMap = jsonDecode(exportedStr) as Map<String, dynamic>;
      expect(
        exportedMap['congregation']['custom_unknown'],
        equals('preservar-lossless'),
      );
      final reParsed = HourglassPortService.parseBackupJson(exportedStr);
      expect(reParsed.territoryRecords.length, equals(2));
      expect(
        reParsed.territoryAddresses.firstWhere((a) => a.id == 4001).dnc,
        isTrue,
      );

      // Pacing pioneiros (Ano Serv. 2027 = Set/2026..Ago/2027 -> Out/2026 conta para 2027)
      final pacing = updatedWs.buildPioneerPacing(
        2027,
        currentYear: 2026,
        currentMonth: 11,
      );
      final anaPace = pacing.firstWhere((p) => p.publisher.id == 101);
      expect(anaPace.totalHours, closeTo(56.0, 0.1));

      // Isolamento: slices Hourglass não vazam em Base de Conhecimento / busca
      final km = KnowledgeManager(db: db);
      expect(await km.watchNotes().first, isEmpty);
      final searchRes = await KnowledgeSearchCommon.fallbackSearch(
        db,
        'Congregação Modelo',
      );
      expect(searchRes, isEmpty);

      // Rejeita JSON inválido com FormatException claro
      expect(
        () => HourglassPortService.parseBackupJson('{"foo": 123}'),
        throwsFormatException,
      );
    });

    test(
      'HourglassPdfService gera relatório S-13 & estatísticas válido',
      () async {
        final ws = HourglassPortService.parseBackupJson(
          _syntheticHourglassJson(),
        );
        final bytes = await HourglassPdfService.generateExecutivePdfBytes(ws);
        expect(bytes.length, greaterThan(1500));
        expect(utf8.decode(bytes.sublist(0, 4)), equals('%PDF'));
      },
    );

    testWidgets(
      'HourglassHubScreen renderiza estado populado com abas e FeatureRegistry toggle',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);

        final repo = HourglassRepository(db: db);
        await repo.importBackupJson(_syntheticHourglassJson());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(home: HourglassHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Congregação Modelo Teste'), findsWidgets);
        expect(find.text('Painel & Estatísticas'), findsOneWidget);
        expect(find.text('Territórios & S-13'), findsOneWidget);

        await tester.tap(find.text('Territórios & S-13'));
        await tester.pumpAndSettle();
        expect(find.text('T-01'), findsOneWidget);
        expect(find.text('T-02'), findsOneWidget);

        // FeatureRegistry preserva toggle da aba Hourglass
        expect(
          FeatureRegistry.isFeatureEnabled(AppFeature.hourglass.id, const {}),
          isTrue,
        );
        expect(
          FeatureRegistry.isFeatureEnabled(AppFeature.hourglass.id, {
            FeatureRegistry.settingKey(AppFeature.hourglass): 'false',
          }),
          isFalse,
        );

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'MainNavigationShell expõe Hourglass no NavigationRail (Desktop/iPad) e no menu Mais (Mobile)',
      (tester) async {
        // 1. Desktop / iPad (>= 768px)
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final desktopDb = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(desktopDb.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(desktopDb)],
            child: const MaterialApp(
              localizationsDelegates: [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: [Locale('pt', 'BR')],
              home: MainNavigationShell(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final hourglassRailLabel = find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('Hourglass'),
        );
        expect(hourglassRailLabel, findsOneWidget);
        await tester.ensureVisible(hourglassRailLabel);
        await tester.pumpAndSettle();
        await tester.tap(hourglassRailLabel);
        await tester.pumpAndSettle();

        expect(find.byType(HourglassHubScreen), findsOneWidget);
        expect(find.text('Hourglass · Gestão Congregacional'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));

        // 2. Mobile (< 768px)
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;

        final mobileDb = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(mobileDb.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(mobileDb)],
            child: const MaterialApp(
              localizationsDelegates: [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: [Locale('pt', 'BR')],
              home: MainNavigationShell(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final maisNav = find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Mais'),
        );
        expect(maisNav, findsOneWidget);
        await tester.tap(maisNav);
        await tester.pumpAndSettle();

        final hourglassMoreItem = find.text('Hourglass & S-13');
        expect(hourglassMoreItem, findsOneWidget);
        await tester.ensureVisible(hourglassMoreItem);
        await tester.pumpAndSettle();
        await tester.tap(hourglassMoreItem);
        await tester.pumpAndSettle();

        expect(find.byType(HourglassHubScreen), findsOneWidget);
        expect(find.text('Hourglass · Gestão Congregacional'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );
  });
}
