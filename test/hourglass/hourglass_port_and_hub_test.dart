import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/feature_registry.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_map_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_map_projection.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_port_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_repository.dart';
import 'package:ministerio_pessoal/knowledge/knowledge_manager.dart';
import 'package:ministerio_pessoal/knowledge/knowledge_search_common.dart';
import 'package:ministerio_pessoal/territory/geocoding_service.dart';
import 'package:ministerio_pessoal/ui/main_navigation_shell.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/hourglass/hourglass_geojson_map_dialog.dart';
import 'package:ministerio_pessoal/ui/screens/hourglass/hourglass_publisher_dossier_dialog.dart';
import 'package:ministerio_pessoal/ui/screens/hourglass/hourglass_slippy_map_widget.dart';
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
        'mw1': 45,
        'mw2': 50,
        'mw3': 48,
        'mw4': 49,
        'mwAvg': 48,
        'mwCount': 4,
        'mwTotal': 192,
        'we1': 54,
        'we2': 58,
        'we3': 56,
        'we4': 56,
        'weAvg': 56,
        'weCount': 4,
        'weTotal': 224,
      },
      {
        'month': '2026-11',
        'attendanceGroupId': 0,
        'mw1': 50,
        'mw2': 52,
        'mw3': 50,
        'mw4': 52,
        'mwAvg': 51,
        'mwCount': 4,
        'mwTotal': 204,
        'we1': 58,
        'we2': 61,
        'we3': 60,
        'we4': 61,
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
      'annotations': jsonEncode({
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'geometry': {
              'type': 'Point',
              'coordinates': [-68.0014, -3.1013],
            },
            'properties': {'text': '01 ', 'hgType': 1},
          },
        ],
      }),
      'disabled': false,
      'tags': [
        {
          'id': 8620,
          'name': 'Betânia',
          'category': 'terr',
          'color': 'warning',
          'allow_multi': true,
          'global': false,
        },
      ],
    },
    {
      'id': 302,
      'number': 'T-02',
      'locality': 'Cidade Norte',
      'business': false,
      'url': '',
      'boundaries': null,
      'disabled': false,
      'tags': [
        {
          'id': 20547,
          'name': 'Cidade ',
          'category': 'terr',
          'color': 'danger',
          'allow_multi': true,
          'global': false,
        },
      ],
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
        expect(find.text('Painel & Campo'), findsOneWidget);
        expect(find.text('Assistência'), findsOneWidget);
        expect(find.text('Relatórios'), findsOneWidget);
        expect(find.text('Territórios & S-13'), findsOneWidget);
        expect(find.text('Privilégios'), findsNothing);

        await tester.tap(find.text('Territórios & S-13'));
        await tester.pumpAndSettle();
        expect(find.text('T-01'), findsOneWidget);
        expect(find.text('T-02'), findsOneWidget);

        // Filtra por tag normalizada do Hourglass ('Cidade ' -> 'Cidade')
        await tester.tap(find.text('Cidade (1)'));
        await tester.pumpAndSettle();
        expect(find.text('T-02'), findsOneWidget);
        expect(find.text('T-01'), findsNothing);
        await tester.tap(find.text('Todas Regiões (2)'));
        await tester.pumpAndSettle();

        // Alterna para Endereços, Folha S-13 & Fechamento e Mapa Geral sem overflows
        final addressesSeg = find.text('Endereços');
        await tester.ensureVisible(addressesSeg);
        await tester.tap(addressesSeg);
        await tester.pumpAndSettle();

        final s13Seg = find.text('Folha S-13 & Fechamento');
        await tester.ensureVisible(s13Seg);
        await tester.tap(s13Seg);
        await tester.pumpAndSettle();
        expect(
          find.text('Fechamento de Territórios por Região'),
          findsOneWidget,
        );

        final mapSeg = find.text('Mapa Geral');
        await tester.ensureVisible(mapSeg);
        await tester.tap(mapSeg);
        await tester.pumpAndSettle();
        expect(find.byType(HourglassSlippyMapWidget), findsOneWidget);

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

    test('HourglassTerritory tags, S-13 por região, assistência semanal, projeção Mercator e PDFs de Mapa/S-13 funcionam ponta a ponta', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = HourglassRepository(db: db);
      final ws = await repo.importBackupJson(_syntheticHourglassJson());

      // Tags normalizadas + lossless preservation
      expect(ws.availableTerritoryTags, containsAll(['Cidade', 'Betânia']));
      expect(ws.resolvePersonName(0), equals('Congregação / Geral'));
      final t301 = ws.territories.firstWhere((t) => t.id == 301);
      expect(t301.hasTag('betânia'), isTrue);
      expect(t301.extractAnnotations().single.label, equals('01'));
      final exportedTags = jsonDecode(
        HourglassPortService.exportToJson(ws),
      )['territories'][0]['tags'];
      expect(exportedTags, isList);
      expect(exportedTags.first, isA<Map>());

      // Weekly attendance parsing & recalculation
      final octAtt = ws.attendance.firstWhere((a) => a.month == '2026-10');
      expect(octAtt.hasWeeklyBreakdown, isTrue);
      expect(octAtt.mwWeeks.whereType<int>(), equals([45, 50, 48, 49]));
      final editedAtt = HourglassAttendanceRow.fromWeeklyCounts(
        month: '2026-12',
        midweekWeeks: const [30, 32, 34, null, null],
        weekendWeeks: const [40, 42, null, null, null],
      );
      expect(editedAtt.mwCount, equals(3));
      expect(editedAtt.mwTotal, equals(96));
      expect(editedAtt.mwAvg, equals(32));
      await repo.upsertAttendanceMonth(editedAtt);

      // S-21 upsert + polygon save
      await repo.upsertReport(
        const HourglassReport(
          id: 0,
          userId: 103,
          month: 10,
          year: 2026,
          minutes: 2400,
          studies: 2,
          pioneer: 'Regular',
        ),
      );
      await repo.updateTerritoryGeoData(
        territoryId: 302,
        polygons: const [
          [
            GeoPointLatLng(-3.105, -67.951),
            GeoPointLatLng(-3.105, -67.953),
            GeoPointLatLng(-3.107, -67.953),
          ],
        ],
        annotations: const [
          HourglassMapAnnotation(
            label: 'A1',
            point: GeoPointLatLng(-3.106, -67.952),
          ),
        ],
      );

      final updated = await repo.loadWorkspace();
      final t302 = updated.territories.firstWhere((t) => t.id == 302);
      expect(t302.extractPolygons().single.length, equals(4)); // auto-fechou
      expect(t302.extractAnnotations().single.label, equals('A1'));
      expect(
        updated.reports.where((r) => r.userId == 103).single.hours,
        closeTo(40.0, 0.01),
      );

      // Resumo de fechamento S-13 por região
      final summaries = updated.buildRegionCoverageSummaries(
        now: DateTime(2026, 3, 1),
      );
      expect(summaries.any((s) => s.tagName == 'Betânia'), isTrue);
      expect(summaries.any((s) => s.tagName == 'Cidade'), isTrue);

      // Round-trip de projeção Mercator
      final px = HourglassMapProjection.lon2pixelX(-67.952, 16);
      final py = HourglassMapProjection.lat2pixelY(-3.106, 16);
      expect(HourglassMapProjection.pixelX2lon(px, 16), closeTo(-67.952, 1e-5));
      expect(HourglassMapProjection.pixelY2lat(py, 16), closeTo(-3.106, 1e-5));

      // PDFs de Mapa GeoJSON + Endereços (com mosaico de tiles PNG reais e fallback offline) e Folha S-13
      final tinyPng = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      );
      final mapPdf = await HourglassMapPdfService.generateTerritoryMapPdfBytes(
        updated,
        [t301, t302],
        includeTiles: true,
        tileFetcher: (_, _, _, _) async => tinyPng,
      );
      expect(mapPdf.length, greaterThan(2000));
      expect(utf8.decode(mapPdf.sublist(0, 4)), equals('%PDF'));

      final mapPdfOffline =
          await HourglassMapPdfService.generateTerritoryMapPdfBytes(updated, [
            t301,
          ], includeTiles: false);
      expect(utf8.decode(mapPdfOffline.sublist(0, 4)), equals('%PDF'));

      final s13Pdf = await HourglassMapPdfService.generateS13SheetPdfBytes(
        updated,
        tagFilter: 'Betânia',
        referenceNow: DateTime(2026, 12, 5),
      );
      expect(s13Pdf.length, greaterThan(2000));
      expect(utf8.decode(s13Pdf.sublist(0, 4)), equals('%PDF'));
    });

    testWidgets(
      'HourglassGeoJsonMapDialog abre mapa real com editor de polígono e botão PDF em Desktop e Mobile',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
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
            child: const MaterialApp(
              home: Scaffold(body: HourglassGeoJsonMapDialog(territoryId: 301)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(HourglassSlippyMapWidget), findsOneWidget);
        expect(find.text('PDF Mapa'), findsOneWidget);
        expect(find.text('Editar Polígono'), findsOneWidget);
        expect(find.text('Rua das Flores, 42'), findsOneWidget);

        await tester.tap(find.text('Editar Polígono'));
        await tester.pumpAndSettle();
        expect(find.text('Salvar Divisa'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));

        // Valida também em tela Mobile (390x844) sem overflows
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(
              home: Scaffold(body: HourglassGeoJsonMapDialog(territoryId: 301)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(HourglassSlippyMapWidget), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'HourglassHubScreen e Dossiê S-21 navegam por Assistência e Relatórios sem overflows em Mobile (390x844)',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = HourglassRepository(db: db);
        final ws = await repo.importBackupJson(_syntheticHourglassJson());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(home: HourglassHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Assistência semanal (rola o ListView em tela mobile para materializar o card inferior)
        await tester.ensureVisible(find.text('Assistência'));
        await tester.tap(find.text('Assistência'));
        await tester.pumpAndSettle();
        expect(find.text('Lançar / Editar Assistência'), findsOneWidget);
        await tester.drag(find.byType(ListView).first, const Offset(0, -450));
        await tester.pumpAndSettle();
        expect(find.textContaining('Detalhe Semana a Semana'), findsOneWidget);

        // Relatórios S-1, S-21 e Grupos
        await tester.ensureVisible(find.text('Relatórios'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Relatórios'));
        await tester.pumpAndSettle();
        expect(find.text('Totais S-1'), findsOneWidget);
        await tester.ensureVisible(find.text('S-21'));
        await tester.tap(find.text('S-21'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Grupos'));
        await tester.tap(find.text('Grupos'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Grupo 1'), findsOneWidget);

        // Abre Dossiê de campo S-21
        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: Scaffold(
                body: HourglassPublisherDossierDialog(
                  workspace: ws,
                  publisher: ws.publishers.first,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Lançar S-21'), findsOneWidget);
        expect(find.text('Designações & Privilégios'), findsNothing);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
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
          matching: find.text('Pastas de Serviço'),
        );
        expect(hourglassRailLabel, findsOneWidget);
        await tester.ensureVisible(hourglassRailLabel);
        await tester.pumpAndSettle();
        await tester.tap(hourglassRailLabel);
        await tester.pumpAndSettle();

        expect(find.byType(HourglassHubScreen), findsOneWidget);
        expect(
          find.text('Pastas de Serviço · Gestão Congregacional'),
          findsOneWidget,
        );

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

        final hourglassMoreItem = find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Pastas de Serviço'),
        );
        expect(hourglassMoreItem, findsOneWidget);
        await tester.ensureVisible(hourglassMoreItem);
        await tester.pumpAndSettle();
        await tester.tap(hourglassMoreItem);
        await tester.pumpAndSettle();

        expect(find.byType(HourglassHubScreen), findsOneWidget);
        expect(
          find.text('Pastas de Serviço · Gestão Congregacional'),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );

    test('Sanitização de Map.toString legado, Gerenciador de Etiquetas, Ordenação S-13 e Projeção Z17+/Pinos Sobrepostos', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = HourglassRepository(db: db);

      final legacyBackup = jsonEncode({
        'congregation': {'id': 1, 'number': 154484, 'name': 'Cong Teste'},
        'publishers': [
          {
            'id': 1,
            'firstname': 'João',
            'lastname': 'Pedro',
            'status': 'Publisher',
          },
          {
            'id': 2,
            'firstname': 'Maria',
            'lastname': 'Silva',
            'status': 'Publisher',
          },
        ],
        'territories': [
          {
            'id': 10,
            'number': 'T-10',
            'locality': 'Bairro Novo',
            'tags': [
              '{id: 20547, name: Cidade , category: terr, color: danger, allow_multi: true, global: false}',
            ],
            'boundaries': '{"type":"Polygon","coordinates":[[[-67.943,-3.105],[-67.940,-3.105],[-67.940,-3.103],[-67.943,-3.103],[-67.943,-3.105]]]}',
          },
          {
            'id': 2,
            'number': 'T-2',
            'locality': 'Lago Grande',
            'tags': [
              '{id: 8619, name: Lago Grande, category: terr, color: info, allow_multi: true, global: false}',
            ],
          },
          {
            'id': 3,
            'number': 'COM-01',
            'locality': 'Aldeia Alto',
            'tags': [
              '{id: 45569, name: Comunidades, category: terr, color: light, allow_multi: true, global: false}',
            ],
          },
        ],
        'territoryRecords': [
          {
            'id': 501,
            'territoryId': 10,
            'userId': 1,
            'start': '2025-05-01',
            'end': '2025-06-01',
          },
          {
            'id': 502,
            'territoryId': 10,
            'userId': 2,
            'start': '2026-01-10',
            'end': '2026-02-01',
          },
        ],
        'territoryAddresses': [
          {
            'id': 901,
            'territoryId': 10,
            'sortOrder': 1,
            'line1': 'D001',
            'tags': ['{id: 99, name: Comércio, category: addr, color: info}'],
            'location': {'x': -67.9415, 'y': -3.1040},
          },
          {
            'id': 902,
            'territoryId': 10,
            'sortOrder': 2,
            'line1': 'D002',
            'location': {'x': -67.9415, 'y': -3.1040},
          },
        ],
      });

      final ws = await repo.importBackupJson(legacyBackup);
      expect(
        ws.availableTerritoryTags,
        containsAll(['Cidade', 'Lago Grande', 'Comunidades']),
      );
      expect(ws.availableTerritoryTags.any((t) => t.contains('{id:')), isFalse);
      expect(ws.territoryAddresses.first.tags, ['Comércio']);

      // Exportação limpa preserva objeto estruturado e remove lixo Map.toString()
      final exported = HourglassPortService.exportToJson(ws);
      expect(exported.contains('{id: 20547'), isFalse);

      // Prioridade S-13: T-2 e COM-01 nunca foram trabalhados (ordenados antes de T-10)
      final priority = ws.buildTerritoryHealthList();
      expect(priority.last.territory.number, 'T-10');
      expect(priority.first.territory.number, isNot('T-10'));

      // Excluir tag 'Comunidades' remove COM-01 da Folha S-13; filtro endereço 'Comércio' isola T-10
      final noComunidades = ws.buildS13SheetRows(
        excludedTags: const {'Comunidades'},
      );
      expect(
        noComunidades.any((r) => r.health.territory.number == 'COM-01'),
        isFalse,
      );
      final onlyComercio = ws.buildS13SheetRows(addressTagFilter: 'Comércio');
      expect(onlyComercio.map((r) => r.health.territory.number).toList(), [
        'T-10',
      ]);

      // Ordenação natural por código ASC e DESC
      final byCodeAsc = HourglassWorkspace.sortTerritoryHealthList(
        priority,
        sortBy: HourglassS13SortField.code,
        ascending: true,
      );
      expect(byCodeAsc.map((h) => h.territory.number).toList(), [
        'COM-01',
        'T-2',
        'T-10',
      ]);
      final byCodeDesc = HourglassWorkspace.sortTerritoryHealthList(
        priority,
        sortBy: HourglassS13SortField.code,
        ascending: false,
      );
      expect(byCodeDesc.map((h) => h.territory.number).toList(), [
        'T-10',
        'T-2',
        'COM-01',
      ]);

      // Tag Manager: criar, renomear/recolorir, excluir + transferir endereço
      await repo.createAndAssignTerritoryTag(
        name: 'Centro Expandido',
        color: 'primary',
        territoryIds: [10],
      );
      await repo.renameOrRecolorTerritoryTag(
        oldName: 'Centro Expandido',
        newName: 'Centro Comercial',
        newColor: 'warning',
      );
      var updatedWs = await repo.loadWorkspace();
      final t10 = updatedWs.territories.firstWhere((t) => t.id == 10);
      expect(t10.hasTag('Centro Comercial'), isTrue);
      expect(
        t10.tagObjects
            .firstWhere((e) => e.displayName == 'Centro Comercial')
            .color,
        'warning',
      );

      await repo.deleteTerritoryTag('Centro Comercial');
      updatedWs = await repo.loadWorkspace();
      expect(
        updatedWs.territories
            .firstWhere((t) => t.id == 10)
            .hasTag('Centro Comercial'),
        isFalse,
      );

      await repo.transferTerritoryAddress(addressId: 902, targetTerritoryId: 2);
      updatedWs = await repo.loadWorkspace();
      expect(
        updatedWs.territoryAddresses.firstWhere((a) => a.id == 902).territoryId,
        2,
      );

      // Projeção contínua + Zoom de detalhe Z17+ + Pinos sobrepostos separados preservando nº exato
      const bounds = HourglassGeoBounds(
        minLat: -3.105,
        maxLat: -3.103,
        minLon: -67.943,
        maxLon: -67.940,
      );
      final fitZoom = HourglassMapProjection.chooseContinuousFitZoom(
        bounds: bounds,
        viewportWidth: 540,
        viewportHeight: 420,
      );
      expect(fitZoom, greaterThan(16.0));
      final originPx = HourglassMapProjection.lon2pixelX(
        bounds.minLon,
        fitZoom,
      );
      final originPy = HourglassMapProjection.lat2pixelY(
        bounds.maxLat,
        fitZoom,
      );
      expect(
        HourglassMapProjection.chooseDetailTileZoom(
          effectiveZoom: fitZoom,
          originPx: originPx,
          originPy: originPy,
          viewportWidth: 540,
          viewportHeight: 420,
        ),
        greaterThanOrEqualTo(17),
      );

      final pins = HourglassMapProjection.layoutAddressPins(
        allSortedAddresses: ws.territoryAddresses,
        project: (_, _) => (x: 100.0, y: 100.0),
        minSpacing: 16.0,
      );
      expect(pins.length, 2);
      expect(pins[0].displayNumber, 1);
      expect(pins[1].displayNumber, 2);
      expect(pins[1].isDisplaced, isTrue);
      final distSq =
          (pins[0].pinX - pins[1].pinX) * (pins[0].pinX - pins[1].pinX) +
          (pins[0].pinY - pins[1].pinY) * (pins[0].pinY - pins[1].pinY);
      expect(distSq, greaterThanOrEqualTo(15.5 * 15.5));

      final pdfMap = await HourglassMapPdfService.generateTerritoryMapPdfBytes(
        ws,
        [t10],
        includeTiles: false,
      );
      expect(String.fromCharCodes(pdfMap.take(4)), '%PDF');
    });

    test('Normalização por publicador corrige distorção 39->20 e gera PDF Visita do Superintendente (SC)', () async {
      final ws = HourglassWorkspace(
        congregation: const HourglassCongregation(
          id: 1,
          number: 154484,
          name: 'Ticuna — Sto. Antônio do Içá',
        ),
        publishers: [
          for (var i = 1; i <= 20; i++)
            HourglassPublisher(
              id: i,
              firstname: 'Pub$i',
              lastname: 'Teste',
              status: i <= 2 ? 'Regular Pioneer' : 'Publisher',
              appt: i == 1 ? 'Elder' : (i == 2 ? 'MS' : ''),
              groupId: i <= 10 ? 1 : 2,
            ),
        ],
        fsGroups: const [
          HourglassFsGroup(id: 1, name: 'Grupo Centro', overseerId: 1),
          HourglassFsGroup(id: 2, name: 'Grupo Bairro', overseerId: 2),
        ],
        monthlyTotals: const [
          // Ano anterior: 39 publicadores, 21 estudos (0.54/pub), 240h
          HourglassMonthlyTotal(
            month: '2025-10',
            pub: HourglassMonthlyTierStat(active: 39, count: 39, studies: 12),
            aux: HourglassMonthlyTierStat(count: 2, hours: 60, studies: 3),
            reg: HourglassMonthlyTierStat(count: 3, hours: 180, studies: 6),
          ),
          // Período atual: 20 publicadores, 16 estudos (0.80/pub!), 180h
          HourglassMonthlyTotal(
            month: '2026-10',
            pub: HourglassMonthlyTierStat(active: 20, count: 20, studies: 10),
            aux: HourglassMonthlyTierStat(count: 1, hours: 30, studies: 2),
            reg: HourglassMonthlyTierStat(count: 2, hours: 150, studies: 4),
          ),
        ],
        attendance: const [
          HourglassAttendanceRow(
            month: '2025-10',
            mwAvg: 34,
            mwCount: 4,
            weAvg: 42, // 42/39 = 108%
            weCount: 4,
          ),
          HourglassAttendanceRow(
            month: '2026-10',
            mwAvg: 21,
            mwCount: 4,
            weAvg: 24, // 24/20 = 120%!
            weCount: 4,
          ),
        ],
        territories: [
          HourglassTerritory(
            id: 1,
            number: 'T-01',
            locality: 'Cidade',
            tags: ['Cidade'],
          ),
          HourglassTerritory(
            id: 2,
            number: 'T-02',
            locality: 'Betânia',
            tags: ['Betânia'],
          ),
        ],
        territoryRecords: const [
          HourglassTerritoryRecord(
            id: 1,
            territoryId: 1,
            userId: 1,
            start: '2026-09-01',
            end: '2026-10-01',
          ),
        ],
      );

      final cmp = ws.buildWindowComparison(monthsWindow: 1);
      expect(cmp, isNotNull);
      expect(cmp!.hasSignificantHeadcountShift, isTrue);
      expect(cmp.avgStudiesCurrent, lessThan(cmp.avgStudiesPrevious));
      expect(
        cmp.avgStudiesPerPubCurrent,
        greaterThan(cmp.avgStudiesPerPubPrevious),
      );
      expect(
        cmp.weAttendancePctOfPubsCurrent,
        greaterThan(cmp.weAttendancePctOfPubsPrevious),
      );
      expect(cmp.weAttendancePctOfPubsCurrent, greaterThan(100.0));

      final sc = ws.buildCircuitOverseerSummary(
        monthsWindow: 6,
        now: DateTime(2026, 11, 1),
      );
      expect(sc.activePublishersCount, 20);
      expect(sc.eldersCount, 1);
      expect(sc.msCount, 1);
      expect(sc.regularPioneersCount, 2);
      expect(sc.territoryStats.completed3mCount, 1);
      expect(sc.territoryStats.neverWorkedCount, 1);

      final scPdf =
          await HourglassPdfService.generateCircuitOverseerVisitPdfBytes(
            ws,
            monthsWindow: 6,
            referenceNow: DateTime(2026, 11, 1),
          );
      expect(String.fromCharCodes(scPdf.take(4)), '%PDF');
    });

    testWidgets(
      'UI exibe etiquetas limpas (sem JSON), recolhe/expande Dashboard e puxa rua via GPS no Stepper',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = HourglassRepository(db: db);
        final payload = jsonEncode({
          'congregation': {'id': 1, 'number': 154484, 'name': 'Cong Teste'},
          'publishers': [
            {
              'id': 1,
              'firstname': 'João',
              'lastname': 'Pedro',
              'status': 'Regular Pioneer',
            },
          ],
          'monthlyTotals': [
            {
              'month': '2026-10',
              'pub': {'active': 20, 'count': 20, 'studies': 16},
              'aux': {'count': 0, 'hours': 0},
              'reg': {'count': 2, 'hours': 100},
            },
          ],
          'territories': [
            {
              'id': 10,
              'number': 'IND-01',
              'locality': 'Cidade',
              'tags': [
                '{id: 20547, name: Cidade , category: terr, color: danger, allow_multi: true, global: false}',
              ],
            },
          ],
          'territoryAddresses': [
            {
              'id': 1,
              'territoryId': 10,
              'sortOrder': 1,
              'line1': 'D001',
              'location': {'x': -67.9415, 'y': -3.1040},
            },
            {
              'id': 2,
              'territoryId': 10,
              'sortOrder': 2,
              'line1': 'D002',
              'location': {'x': -67.9420, 'y': -3.1045},
            },
          ],
        });
        await repo.importBackupJson(payload);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              hourglassReverseGeocodeProvider.overrideWithValue(
                (lat, lon) async => ReverseGeocodingResult(
                  latitude: lat,
                  longitude: lon,
                  street: 'Rua Nossa Senhora da Saúde',
                  neighborhood: 'Centro',
                  city: 'Santo Antônio do Içá',
                  state: 'AM',
                ),
              ),
            ],
            child: const MaterialApp(home: HourglassHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Dashboard recolher tudo / mostrar tudo + card Visita do SC
        expect(
          find.text('Relatório Visita do Superintendente (SC)'),
          findsOneWidget,
        );
        expect(find.text('Recolher tudo'), findsOneWidget);
        await tester.tap(find.text('Recolher tudo'));
        await tester.pumpAndSettle();
        expect(find.text('Mostrar tudo'), findsOneWidget);

        // Nenhuma string JSON crua visível na aba Territórios & S-13
        await tester.tap(find.text('Territórios & S-13'));
        await tester.pumpAndSettle();
        expect(find.textContaining('{id:'), findsNothing);
        expect(find.text('Cidade (1)'), findsOneWidget);
        expect(find.text('Etiquetas'), findsOneWidget);

        // Abre modal Mapa Real & GeoJSON e testa stepper + reverse geocode
        await tester.tap(find.text('Mapa Real & GeoJSON'));
        await tester.pumpAndSettle();
        expect(find.text('D001'), findsOneWidget);
        await tester.tap(find.text('D001'));
        await tester.pumpAndSettle();

        expect(find.text('1 / 2'), findsOneWidget);
        expect(find.text('Usar Rua & Preservar "D001"'), findsOneWidget);
        await tester.tap(find.text('Usar Rua & Preservar "D001"'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Salvar e Próximo'));
        await tester.pumpAndSettle();
        expect(find.text('2 / 2'), findsOneWidget);

        final savedWs = await repo.loadWorkspace();
        final addr1 = savedWs.territoryAddresses.firstWhere((a) => a.id == 1);
        expect(addr1.line1, 'Rua Nossa Senhora da Saúde');
        expect(addr1.line2, contains('D001'));

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );

    test('escala por distância preserva detalhes, recupera Grupo 1, separa PE, apura Nativos, canais Zoom/WhatsApp e intervalo SC', () async {
      // 1. Escala por distância + régua exata + tiles Z17
      final zooms = [
        for (final d in HourglassMapProjection.scaleDistancePresets)
          HourglassMapProjection.zoomForScaleDistance(
            latitude: -3.10,
            distanceMeters: d,
          ),
      ];
      for (var i = 0; i < zooms.length - 1; i++) {
        expect(zooms[i], greaterThan(zooms[i + 1]));
      }
      for (
        var i = 0;
        i < HourglassMapProjection.scaleDistancePresets.length;
        i++
      ) {
        final dist = HourglassMapProjection.scaleDistancePresets[i];
        final bar = HourglassMapProjection.chooseScaleBar(
          latitude: -3.10,
          zoom: zooms[i],
          minWidth: 36,
          maxWidth: 115,
        );
        expect(bar.meters, equals(dist));
      }
      final tileZ200 = HourglassMapProjection.chooseDetailTileZoom(
        effectiveZoom: zooms[3], // 200m
        originPx: 0,
        originPy: 0,
        viewportWidth: 539,
        viewportHeight: 390,
        preferStreetDetail: true,
        maxTileCount: 56,
      );
      expect(tileZ200, greaterThanOrEqualTo(17));

      // 2. Grupo 1 sintetizado + IDs string/num + PE separado + Nativos + >60h/mês + Canais S-88
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = HourglassRepository(db: db);

      final rawJson = jsonEncode({
        'congregation': {'id': 1, 'number': 990001, 'name': 'Cong Norte Teste'},
        'fsgroups': [
          {'id': 2, 'name': 'Grupo 2', 'overseerId': 12},
        ],
        'publishers': [
          {
            'id': 10,
            'firstname': 'Especial',
            'lastname': 'Um',
            'status': 'Regular Pioneer',
            'group_id': '1',
            'baptism': '2015-05-01',
            'fa_special_pioneer': true,
            'fa_native_ticuna': false,
          },
          {
            'id': 11,
            'firstname': 'Especial',
            'lastname': 'Dois',
            'status': 'Special',
            'groupId': 1,
            'baptism': '2016-06-01',
          },
          {
            'id': 12,
            'firstname': 'Regular',
            'lastname': 'Atrasado',
            'status': 'Regular Pioneer',
            'groupId': 2,
            'baptism': '2018-03-01',
            'fa_native_ticuna': true,
          },
          {
            'id': 13,
            'firstname': 'Regular',
            'lastname': 'EmDia',
            'status': 'Regular Pioneer',
            'groupId': 1,
            'baptism': '2019-07-01',
            'fa_native_ticuna': true,
          },
          {
            'id': 14,
            'firstname': 'Publicador',
            'lastname': 'Nativo',
            'status': 'Unbaptized Publisher',
            'groupId': 1,
            'baptism': '',
            'fa_native_ticuna': true,
          },
        ],
        'monthlyTotals': [
          {
            'month': '2026-06',
            'pub': {'active': 18, 'count': 12, 'hours': 90, 'studies': 10},
            'aux': {'count': 2, 'hours': 62, 'studies': 3},
            'reg': {'count': 4, 'hours': 180, 'studies': 8},
          },
          {
            'month': '2026-07',
            'pub': {'active': 18, 'count': 12, 'hours': 96, 'studies': 11},
            'aux': {'count': 1, 'hours': 30, 'studies': 2},
            'reg': {'count': 4, 'hours': 190, 'studies': 9},
          },
          {
            'month': '2026-08',
            'pub': {'active': 18, 'count': 12, 'hours': 88, 'studies': 9},
            'aux': {'count': 1, 'hours': 32, 'studies': 1},
            'reg': {'count': 4, 'hours': 185, 'studies': 8},
          },
        ],
        'reports': [
          // Especial Um (override local: era contado no reg -> deve ser separado para spec!)
          {
            'userid': 10,
            'year': 2026,
            'month': 7,
            'hours': 100,
            'studies': 6,
            'pioneer': 'Regular',
          },
          // Especial Dois (status Special)
          {
            'userid': 11,
            'year': 2026,
            'month': 7,
            'hours': 105,
            'studies': 7,
            'pioneer': 'Special',
          },
          // Regular Atrasado: 2025-09..2026-07 acumulando só 240h (falta 360h / 1 mês => > 60h/mês!)
          {
            'userid': 12,
            'year': 2026,
            'month': 7,
            'hours': 240,
            'studies': 2,
            'pioneer': 'Regular',
          },
          // Regular EmDia: 550h (falta só 50h/mês <= 60h/mês -> não deve disparar alerta >60h)
          {
            'userid': 13,
            'year': 2026,
            'month': 7,
            'hours': 550,
            'studies': 3,
            'pioneer': 'Regular',
          },
          {'userid': 14, 'year': 2026, 'month': 7, 'hours': 8, 'studies': 1},
        ],
        'attendance': [
          {
            'month': '2026-06',
            'attendanceGroupId': 0,
            'mw1': 32,
            'mw2': 34,
            'we1': 41,
            'we2': 43,
            'mwAvg': 33,
            'weAvg': 42,
          },
          // Subgrupo não deve sobrescrever o pico principal nem distorcer média
          {
            'month': '2026-06',
            'attendanceGroupId': 5,
            'mw1': 99,
            'we1': 99,
            'mwAvg': 99,
            'weAvg': 99,
          },
          {
            'month': '2026-07',
            'attendanceGroupId': 0,
            'mw1': 35,
            'mw2': 37,
            'we1': 44,
            'we2': 46,
            'mwAvg': 36,
            'weAvg': 45,
          },
        ],
        'territories': [
          {'id': 501, 'number': 'T-01', 'locality': 'Centro'},
          {'id': 502, 'number': 'T-02', 'locality': 'Comunidade'},
        ],
        'territoryRecords': [
          // T-01 trabalhado em 2026-07 (dentro do período 2026-06..2026-08)
          {
            'id': 1,
            'territory_id': 501,
            'user_id': 12,
            'start': '2026-06-15',
            'end': '2026-07-10',
          },
          // T-02 trabalhado só em 2026-01 (fora do período -> deve contar como não trabalhado no período!)
          {
            'id': 2,
            'territory_id': 502,
            'user_id': 13,
            'start': '2025-12-01',
            'end': '2026-01-15',
          },
        ],
      });

      var ws = await repo.importBackupJson(rawJson);

      // Verifica Grupo 1 recuperado e ordenado primeiro
      final groups = ws.resolvedFsGroups;
      expect(groups.length, equals(2));
      expect(groups.first.id, equals(1));
      expect(groups.first.name, equals('Grupo 1'));
      expect(
        ws.membersOfGroup(groups.first).map((p) => p.id),
        containsAll([10, 11, 13, 14]),
      );

      // Verifica separação de PE (10 & 11) vs Congregação em effectiveMonthlyTotals
      final jul = ws.effectiveMonthlyTotals.firstWhere(
        (m) => m.month == '2026-07',
      );
      expect(jul.spec.count, equals(2));
      expect(jul.specialHours, equals(205));
      expect(jul.specialStudies, equals(13));
      expect(
        jul.grandTotalHours,
        equals(jul.congregationHours + jul.specialHours),
      );
      expect(
        jul.grandTotalStudies,
        equals(jul.congregationStudies + jul.specialStudies),
      );

      // Verifica assistência primária sem subgrupo 5 e lançamento retroativo de canais
      expect(ws.primaryAttendanceRows.length, equals(2));
      expect(
        ws.primaryAttendanceRows.every((a) => a.attendanceGroupId == 0),
        isTrue,
      );
      final junRow = ws.primaryAttendanceRows.firstWhere(
        (a) => a.month == '2026-06',
      );
      await repo.upsertAttendanceMonth(
        junRow.copyWithChannels(
          const HourglassAttendanceChannels(
            mwNativos: 20,
            weNativos: 26,
            mwZoomTotal: 5,
            weZoomTotal: 8,
            mwZoomNativos: 3,
            weZoomNativos: 5,
            mwWhatsappTotal: 7,
            weWhatsappTotal: 10,
            mwWhatsappNativos: 6,
            weWhatsappNativos: 8,
          ),
        ),
      );
      ws = await repo.loadWorkspace();
      final reloadedJun = ws.primaryAttendanceRows.firstWhere(
        (a) => a.month == '2026-06',
      );
      expect(reloadedJun.mwAvg, equals(33));
      expect(reloadedJun.weAvg, equals(42));
      expect(reloadedJun.channels.weNativos, equals(26));
      expect(reloadedJun.channels.weZoomTotal, equals(8));
      expect(reloadedJun.channels.weZoomNativos, equals(5));
      expect(reloadedJun.channels.weWhatsappTotal, equals(10));
      expect(reloadedJun.channels.weWhatsappNativos, equals(8));

      // Roundtrip lossless preserva canais
      final exported = HourglassPortService.exportToJson(ws);
      final reimported = HourglassPortService.parseBackupJson(exported);
      final exportedJun = reimported.primaryAttendanceRows.firstWhere(
        (a) => a.month == '2026-06',
      );
      expect(exportedJun.channels.weZoomNativos, equals(5));
      expect(exportedJun.channels.weWhatsappNativos, equals(8));

      // Verifica pastoreio estritamente > 60h/mês e excluindo PEs
      final alerts = ws.buildFieldPastoralAlerts(now: DateTime(2026, 7, 15));
      final prAlerts = alerts.where((a) => a.category == 'Pioneiro').toList();
      expect(prAlerts.any((a) => a.publisherId == 12), isTrue);
      expect(prAlerts.any((a) => a.publisherId == 13), isFalse);
      expect(
        prAlerts.any((a) => a.publisherId == 10 || a.publisherId == 11),
        isFalse,
      );

      // Verifica SC Visit Summary com período inicial/final, nativos e territórios não trabalhados no período
      final sc = ws.buildCircuitOverseerSummary(
        startMonthKey: '2026-06',
        endMonthKey: '2026-08',
        now: DateTime(2026, 8, 15),
      );
      expect(sc.startMonthKey, equals('2026-06'));
      expect(sc.endMonthKey, equals('2026-08'));
      expect(sc.specialPioneersCount, equals(2));
      expect(sc.congregationActivePublishersCount, equals(3));
      expect(sc.activePublishersCount, equals(5));
      expect(sc.nativeTotalCount, equals(3));
      expect(sc.nativeBaptizedCount, equals(2));
      expect(sc.nativeUnbaptizedCount, equals(1));
      expect(sc.unworkedTerritoriesInPeriodCount, equals(1)); // T-02!

      // Gera PDF da Visita SC e Mapa PDF com distância customizada
      final scPdf =
          await HourglassPdfService.generateCircuitOverseerVisitPdfBytes(
            ws,
            startMonthKey: '2026-06',
            endMonthKey: '2026-08',
            referenceNow: DateTime(2026, 8, 15),
          );
      expect(String.fromCharCodes(scPdf.take(4)), '%PDF');

      final mapPdf = await HourglassMapPdfService.generateTerritoryMapPdfBytes(
        ws,
        [ws.territories.first],
        includeTiles: false,
        targetDistanceMeters: 200,
      );
      expect(String.fromCharCodes(mapPdf.take(4)), '%PDF');
    });

    testWidgets(
      'UI exibe Grupo 1, badges PE/Nativo, 4 sub-abas em Assistência e filtros De/Até do SC',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = HourglassRepository(db: db);
        await repo.importBackupJson(
          jsonEncode({
            'congregation': {
              'id': 1,
              'number': 990002,
              'name': 'Cong Sul Teste',
            },
            'publishers': [
              {
                'id': 1,
                'firstname': 'Especial',
                'lastname': 'Silva',
                'status': 'Special',
                'groupId': 1,
                'baptism': '2017-01-01',
                'fa_native_ticuna': true,
              },
              {
                'id': 2,
                'firstname': 'Publicador',
                'lastname': 'Costa',
                'status': 'Publisher',
                'groupId': 1,
                'baptism': '',
                'fa_native_ticuna': true,
              },
            ],
            'monthlyTotals': [
              {
                'month': '2026-09',
                'pub': {'active': 18, 'count': 18, 'hours': 150, 'studies': 12},
                'aux': {'count': 0, 'hours': 0},
                'reg': {'count': 2, 'hours': 100, 'studies': 4},
              },
              {
                'month': '2026-10',
                'pub': {'active': 18, 'count': 18, 'hours': 160, 'studies': 14},
                'aux': {'count': 0, 'hours': 0},
                'reg': {'count': 2, 'hours': 110, 'studies': 5},
              },
            ],
            'attendance': [
              {
                'month': '2026-09',
                'attendanceGroupId': 0,
                'mwAvg': 30,
                'weAvg': 38,
              },
              {
                'month': '2026-10',
                'attendanceGroupId': 0,
                'mwAvg': 32,
                'weAvg': 40,
              },
            ],
          }),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(home: HourglassHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Painel SC exibe nova redação "Dirigem estudos bíblicos" e contagem Nativos
        expect(find.textContaining('Dirigem estudos bíblicos'), findsOneWidget);
        expect(
          find.textContaining('Nativos (Ticunas): 2 total'),
          findsOneWidget,
        );

        // Aba Assistência exibe as 4 sub-abas
        await tester.tap(find.text('Assistência'));
        await tester.pumpAndSettle();
        expect(find.text('Resumo S-88'), findsOneWidget);
        expect(find.text('Nativos (Ticunas)'), findsOneWidget);
        expect(find.text('Zoom'), findsOneWidget);
        expect(find.text('WhatsApp'), findsOneWidget);

        await tester.tap(find.text('Zoom'));
        await tester.pumpAndSettle();
        expect(
          find.text('Assistência · Zoom (Total & Nativos)'),
          findsOneWidget,
        );

        // Aba Relatórios -> Grupos exibe Grupo 1 recuperado + PE + Nativo (Ticuna)
        await tester.tap(find.text('Relatórios'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Grupos'));
        await tester.pumpAndSettle();
        expect(find.text('Grupo 1'), findsOneWidget);
        expect(find.text('PE'), findsOneWidget);
        expect(find.text('Nativo (Ticuna)'), findsWidgets);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );

    test('reconcilia Betel S-1 sem duplicar 22 pub, calcula ritmo 150h/300h em Set-Nov, recupera Grupo 1 sem group_id e gera mapa Z18+ com tags coloridas', () async {
      // 1. Tiles Z18/Z19 no PDF em escala urbana 16.7
      final pdfTileZoom = HourglassMapProjection.chooseDetailTileZoom(
        effectiveZoom: 16.7,
        originPx: 0,
        originPy: 0,
        viewportWidth: 539,
        viewportHeight: 344,
        preferStreetDetail: true,
        maxTileZoom: 19,
        maxTileCount: 96,
      );
      expect(pdfTileZoom, greaterThanOrEqualTo(18));

      // 2. Reconciliação S-1 (6+1+11+2 = 20 total), ritmo 3m Set-Nov e Grupo 1 automático para sem grupo
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = HourglassRepository(db: db);

      final payload = jsonEncode({
        'congregation': {'id': 1, 'number': 990003, 'name': 'Cong Modelo 20'},
        'fsGroups': [
          {'id': 2, 'name': 'Grupo 2', 'overseer_id': 1, 'assistant_id': 2},
        ],
        'publishers': [
          {
            'id': 1,
            'firstname': 'Especial',
            'lastname': 'A',
            'status': 'Special',
            'group_id': 2,
          },
          {
            'id': 2,
            'firstname': 'Especial',
            'lastname': 'B',
            'status': 'Special',
            'group_id': 2,
          },
          {
            'id': 3,
            'firstname': 'Dirigente',
            'lastname': 'G1',
            'status': 'Regular Pioneer',
            'appt': 'Elder',
          },
          for (var id = 4; id <= 13; id++)
            {
              'id': id,
              'firstname': 'Pioneiro',
              'lastname': 'P$id',
              'status': 'Regular Pioneer',
            },
          {
            'id': 14,
            'firstname': 'Auxiliar',
            'lastname': 'Unico',
            'status': 'Auxiliary Pioneer',
          },
          for (var id = 15; id <= 20; id++)
            {
              'id': id,
              'firstname': 'Pub',
              'lastname': 'N$id',
              'status': 'Baptized Publisher',
            },
        ],
        'monthlyTotals': [
          {
            'month': '2026-11',
            'pub': {'active': 20, 'count': 6, 'studies': 3},
            'aux': {'count': 1, 'hours': 25, 'studies': 2},
            // Hourglass inclui 11 PR (453h, 49 est) + 2 PE (245h, 46 est) = 13 / 698h / 95 est
            'reg': {'count': 13, 'hours': 698, 'studies': 95},
          },
        ],
        'reports': [
          // 2 PE em Set, Out, Nov (total ~300h em 3 meses)
          {
            'id': 101,
            'userid': 1,
            'year': 2026,
            'month': 9,
            'hours': 100,
            'studies': 10,
            'pioneer': 'Special',
          },
          {
            'id': 102,
            'userid': 1,
            'year': 2026,
            'month': 10,
            'hours': 100,
            'studies': 10,
            'pioneer': 'Special',
          },
          {
            'id': 103,
            'userid': 1,
            'year': 2026,
            'month': 11,
            'hours': 125,
            'studies': 24,
            'pioneer': 'Special',
          },
          {
            'id': 201,
            'userid': 2,
            'year': 2026,
            'month': 9,
            'hours': 95,
            'studies': 8,
            'pioneer': 'Special',
          },
          {
            'id': 202,
            'userid': 2,
            'year': 2026,
            'month': 10,
            'hours': 105,
            'studies': 9,
            'pioneer': 'Special',
          },
          {
            'id': 203,
            'userid': 2,
            'year': 2026,
            'month': 11,
            'hours': 120,
            'studies': 22,
            'pioneer': 'Special',
          },
          // 11 PR em 2026-11 (somando exatos 453h e 49 est)
          {
            'id': 301,
            'userid': 3,
            'year': 2026,
            'month': 11,
            'hours': 53,
            'studies': 9,
            'pioneer': 'Regular',
          },
          for (var id = 4; id <= 13; id++)
            {
              'id': 300 + id,
              'userid': id,
              'year': 2026,
              'month': 11,
              'hours': 40,
              'studies': 4,
              'pioneer': 'Regular',
            },
        ],
        'territories': [
          {
            'id': 701,
            'number': 'IND-01',
            'locality': 'Cidade',
            'annotations': jsonEncode({
              'type': 'FeatureCollection',
              'features': [
                {
                  'type': 'Feature',
                  'geometry': {
                    'type': 'Point',
                    'coordinates': [-67.951, -3.107],
                  },
                  'properties': {'text': 'Escola Central', 'hgType': 3},
                },
              ],
            }),
          },
        ],
        'territoryAddresses': [
          {
            'id': 801,
            'territoryId': 701,
            'sortOrder': 1,
            'line1': 'Igarapé do Franco',
            'name': 'Morador Confidencial Oculto',
            'phone': '99999-0000',
            'notes': 'Casa azul',
            'tags': ['Ticuna', 'Comércio'],
            'location': {'x': -67.9512, 'y': -3.1072},
          },
        ],
      });

      var ws = await repo.importBackupJson(payload);

      // S-1 reconciliado: 11 PR (453h, 49 est), Cong S-1 (478h, 54 est), PE (245h, 46 est), Total Geral 20/20 (723h, 100 est)
      final nov = ws.effectiveMonthlyTotals.firstWhere(
        (m) => m.month == '2026-11',
      );
      expect(nov.reg.count, equals(11));
      expect(nov.reg.hours, closeTo(453.0, 0.1));
      expect(nov.reg.studies, equals(49));
      expect(nov.spec.count, equals(2));
      expect(nov.specialHours, closeTo(245.0, 0.1));
      expect(nov.specialStudies, equals(46));
      expect(nov.congregationHours, closeTo(478.0, 0.1));
      expect(nov.congregationStudies, equals(54));
      expect(nov.grandTotalHours, closeTo(723.0, 0.1));
      expect(nov.grandTotalStudies, equals(100));
      expect(nov.grandTotalReportedCount, equals(20));
      expect(nov.grandRosterActiveCount, equals(20));

      // Ritmo esperado em AS 2027 mesmo consultado em dezembro: ancorado a Set-Nov (3m = 150h PR, 300h PE)
      final pacing = ws.buildPioneerPacing(
        2027,
        currentYear: 2026,
        currentMonth: 12,
      );
      final pePace = pacing.firstWhere((p) => p.publisher.id == 1);
      final prPace = pacing.firstWhere((p) => p.publisher.id == 3);
      expect(pePace.expectedPaceHours, closeTo(300.0, 0.1));
      expect(prPace.expectedPaceHours, closeTo(150.0, 0.1));
      expect(prPace.remainingMonthsInSy, equals(9));

      // Grupo 1 recuperado automaticamente com os 18 publicadores restantes (sem group_id) + edição de dirigente sem ajudante
      final groups = ws.resolvedFsGroups;
      expect(groups.length, equals(2));
      expect(groups.first.id, equals(1));
      expect(groups.first.name, equals('Grupo 1'));
      expect(ws.membersOfGroup(groups.first).length, equals(18));
      expect(ws.membersOfGroup(groups.last).length, equals(2));

      await repo.upsertFsGroup(
        groups.first.copyWith(overseerId: 3, clearAssistantId: true),
      );
      ws = await repo.loadWorkspace();
      final g1Saved = ws.resolvedFsGroups.firstWhere((g) => g.id == 1);
      expect(g1Saved.overseerId, equals(3));
      expect(g1Saved.assistantId, isNull);

      // Categoria colorida de ponto de referência + Mapa PDF com multi-tags sem vazar PII
      final anns = ws.territories.first.extractAnnotations();
      expect(
        anns.single.category,
        equals(HourglassMapAnnotationCategory.landmark),
      );

      final mapPdf = await HourglassMapPdfService.generateTerritoryMapPdfBytes(
        ws,
        ws.territories,
        includeTiles: false,
        targetDistanceMeters: 150,
      );
      expect(String.fromCharCodes(mapPdf.take(4)), '%PDF');
      expect(
        utf8
            .decode(mapPdf, allowMalformed: true)
            .contains('Morador Confidencial Oculto'),
        isFalse,
      );

      final scPdf =
          await HourglassPdfService.generateCircuitOverseerVisitPdfBytes(
            ws,
            monthsWindow: 1,
            referenceNow: DateTime(2026, 12, 6),
          );
      expect(String.fromCharCodes(scPdf.take(4)), '%PDF');
    });

    test('Zoom/WhatsApp semanais S1..S5 (zero explícito), % nativos cadastrados, creditHours isolado do S-1, média de estudos 73/24.3, censo Cidade por mês e datas SC', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = HourglassRepository(db: db);

      final ws = HourglassWorkspace(
        congregation: const HourglassCongregation(
          id: 1,
          number: 1001,
          name: 'Congregação Teste Canais',
        ),
        publishers: const [
          HourglassPublisher(
            id: 1,
            firstname: 'Especial',
            lastname: 'PE',
            status: 'Special',
            tags: ['Nativo'],
          ),
          HourglassPublisher(
            id: 2,
            firstname: 'Regular',
            lastname: 'PR',
            status: 'Regular Pioneer',
            tags: ['Nativo'],
          ),
          HourglassPublisher(
            id: 3,
            firstname: 'Publicador',
            lastname: 'Comum',
            status: 'Baptized Publisher',
          ),
          HourglassPublisher(
            id: 4,
            firstname: 'Ticuna',
            lastname: 'Quatro',
            status: 'Baptized Publisher',
            tags: ['Ticuna'],
          ),
        ],
        reports: const [
          // Especial com 73 estudos em 3 meses -> 73/24.3
          HourglassReport(
            id: 1,
            userId: 1,
            year: 2026,
            month: 9,
            minutes: 100 * 60,
            studies: 24,
            pioneer: 'Special',
          ),
          HourglassReport(
            id: 2,
            userId: 1,
            year: 2026,
            month: 10,
            minutes: 100 * 60,
            studies: 24,
            pioneer: 'Special',
          ),
          HourglassReport(
            id: 3,
            userId: 1,
            year: 2026,
            month: 11,
            minutes: 100 * 60,
            creditHours: 10,
            studies: 25,
            pioneer: 'Special',
          ),
          // Pioneiro Regular com 40h campo + 15h crédito em 11/2026
          HourglassReport(
            id: 4,
            userId: 2,
            year: 2026,
            month: 11,
            minutes: 40 * 60,
            creditHours: 15,
            studies: 4,
            pioneer: 'Regular',
          ),
          HourglassReport(
            id: 5,
            userId: 3,
            year: 2026,
            month: 11,
            minutes: 0,
            studies: 1,
          ),
        ],
        attendance: [
          HourglassAttendanceRow.fromWeeklyCounts(
            month: '2026-11',
            midweekWeeks: [20, 22, null, null, null],
            weekendWeeks: [26, 28, null, null, null],
            channels: HourglassAttendanceChannels.fromWeekly(
              mwNativosWeeks: [2, 3, null, null, null],
              weNativosWeeks: [3, 3, null, null, null],
              mwZoomTotalWeeks: [4, 6, null, null, null],
              mwZoomNativosWeeks: [0, 2, null, null, null],
              weZoomTotalWeeks: [8, 10, null, null, null],
              weZoomNativosWeeks: [0, 2, null, null, null],
              mwWhatsappTotalWeeks: [2, 4, null, null, null],
              mwWhatsappNativosWeeks: [1, 3, null, null, null],
              weWhatsappTotalWeeks: [4, 4, null, null, null],
              weWhatsappNativosWeeks: [2, 2, null, null, null],
            ),
          ),
        ],
        territories: [
          HourglassTerritory(
            id: 1,
            number: 'IND-01',
            locality: 'Cidade',
            tags: ['Cidade'],
          ),
          HourglassTerritory(
            id: 2,
            number: 'COM-01',
            locality: 'Comunidade',
            tags: ['Comunidades'],
          ),
        ],
        territoryRecords: const [
          HourglassTerritoryRecord(
            id: 1,
            territoryId: 1,
            userId: 1,
            start: '2026-11-10',
            end: '2026-11-15',
          ),
          HourglassTerritoryRecord(
            id: 2,
            territoryId: 2,
            userId: 2,
            start: '2026-09-01',
            end: '2026-09-05',
          ),
        ],
        territoryAddresses: [
          // 2 endereços baseline da Cidade (sem data)
          HourglassTerritoryAddress(
            id: 1,
            territoryId: 1,
            line1: 'Rua 7 de Setembro, 10',
          ),
          HourglassTerritoryAddress(
            id: 2,
            territoryId: 1,
            line1: 'Rua 7 de Setembro, 20',
            dnc: true,
          ),
          // 1 endereço novo em 2026-10 na Cidade
          HourglassTerritoryAddress(
            id: 3,
            territoryId: 1,
            line1: 'Rua Nova, 30',
            raw: HourglassTerritoryAddress.stampAddedRaw(
              const {},
              DateTime(2026, 10, 12),
            ),
          ),
          // 1 endereço novo em 2026-11 na Cidade + 1 em Comunidades em 2026-11
          HourglassTerritoryAddress(
            id: 4,
            territoryId: 1,
            line1: 'Beco Novo, 40',
            raw: HourglassTerritoryAddress.stampAddedRaw(
              const {},
              DateTime(2026, 11, 18),
            ),
          ),
          HourglassTerritoryAddress(
            id: 5,
            territoryId: 2,
            line1: 'Porto da Comunidade',
            raw: HourglassTerritoryAddress.stampAddedRaw(
              const {},
              DateTime(2026, 11, 20),
            ),
          ),
        ],
      );

      // 0. Repositório carimba mês/data automaticamente ao cadastrar novo endereço (id == 0) no cartão
      await repo.saveWorkspace(ws);
      final inserted = await repo.upsertTerritoryAddress(
        HourglassTerritoryAddress(
          id: 0,
          territoryId: 1,
          line1: 'Casa Recém-Encontrada Censo',
        ),
      );
      expect(inserted.addedAt, isNotNull);
      expect(inserted.addedMonthKey, isNotNull);

      // 1. Roundtrip preserva semanas S1..S5 com 0 explícito distinto de null
      final roundtripRow = HourglassAttendanceRow.fromJson(
        ws.attendance.single.toJson(),
      );
      expect(roundtripRow.channels.weZoomTotalAvg, closeTo(9.0, 0.01));
      expect(roundtripRow.channels.weZoomNativosAvg, closeTo(1.0, 0.01));
      expect(roundtripRow.channels.mwNativosAvg, closeTo(2.5, 0.01));
      expect(roundtripRow.channels.weNativosAvg, closeTo(3.0, 0.01));
      expect(roundtripRow.channels.weRemoteTotalAvg, closeTo(13.0, 0.01));

      // 2. creditHours NÃO entra nos totais gerais S-1 (40h PR + 0h pub = 40h cong, 100h PE = 140h geral),
      // mas entra no ritmo anual dos pioneiros (40+15 = 55h PR, 300+10 = 310h PE)
      final nov = ws.effectiveMonthlyTotals.firstWhere(
        (m) => m.month == '2026-11',
      );
      expect(nov.reg.hours, closeTo(40.0, 0.01));
      expect(nov.congregationHours, closeTo(40.0, 0.01));
      expect(nov.specialHours, closeTo(100.0, 0.01));
      expect(nov.grandTotalHours, closeTo(140.0, 0.01));

      final pacing = ws.buildPioneerPacing(
        2027,
        currentYear: 2026,
        currentMonth: 12,
      );
      final pe = pacing.firstWhere((p) => p.publisher.id == 1);
      final pr = pacing.firstWhere((p) => p.publisher.id == 2);
      expect(pe.loggedHours, closeTo(300.0, 0.01));
      expect(pe.creditHours, closeTo(10.0, 0.01));
      expect(pe.totalHours, closeTo(310.0, 0.01));
      expect(pe.totalStudies, equals(73));
      expect(pe.avgStudiesPerMonth, closeTo(73 / 3.0, 0.05));
      expect(pr.totalHours, closeTo(55.0, 0.01));

      // 3. Summary com datas exatas (10/11/2026 a 30/11/2026) calcula S-13, % nativos e Censo Cidade mensal
      final sc = ws.buildCircuitOverseerSummary(
        startDate: DateTime(2026, 11, 10),
        endDate: DateTime(2026, 11, 30),
        now: DateTime(2026, 12, 6),
      );
      expect(sc.nativeTotalCount, equals(3));
      expect(sc.avgNativeWeekendAttendance, closeTo(3.0, 0.01));
      expect(sc.nativeWeekendPctOfRegistered, closeTo(100.0, 0.1));
      expect(sc.avgZoomWeekendTotal, closeTo(9.0, 0.01));
      expect(sc.avgZoomWeekendNativos, closeTo(1.0, 0.01));
      expect(sc.avgWhatsappWeekendTotal, closeTo(4.0, 0.01));
      expect(sc.avgWhatsappWeekendNativos, closeTo(2.0, 0.01));
      expect(sc.remoteWeekendSharePctOfS88, closeTo((13.0 / 27.0) * 100, 0.2));
      expect(
        sc.unworkedTerritoriesInPeriodCount,
        equals(1),
      ); // só COM-01 fora de 10..30/11
      expect(sc.periodLabel, contains('10/11/2026 a 30/11/2026'));

      final cs = sc.cityAddressStats!;
      expect(cs.cityTotalAddresses, equals(4));
      expect(cs.cityActiveAddresses, equals(3));
      expect(cs.cityDncAddresses, equals(1));
      expect(cs.cityBaselineUnDatedCount, equals(2));
      expect(cs.cityNewInPeriodCount, equals(1));
      expect(cs.otherRegionsTotalAddresses, equals(1));
      final novCensus = cs.monthlyRows.firstWhere((r) => r.month == '2026-11');
      expect(novCensus.cityNewCount, equals(1));
      expect(novCensus.otherNewCount, equals(1));
      expect(novCensus.cityCumulativeTotal, equals(4));

      final pdf =
          await HourglassPdfService.generateCircuitOverseerVisitPdfBytes(
            ws,
            startDate: DateTime(2026, 11, 10),
            endDate: DateTime(2026, 11, 30),
            referenceNow: DateTime(2026, 12, 6),
          );
      expect(String.fromCharCodes(pdf.take(4)), '%PDF');
    });

    testWidgets(
      'Diálogo semanal Zoom/WhatsApp (S1..S5), Seletor de Datas SC e Censo Cidade operam sem overflow em Mobile (390x844)',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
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
            child: const MaterialApp(
              localizationsDelegates: [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: [Locale('pt', 'BR'), Locale('en', 'US')],
              home: HourglassHubScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Botão Escolher Datas no Painel SC abre diálogo de seleção de período/datas
        final verticalScroll = find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .first;
        await tester.scrollUntilVisible(
          find.text('Escolher Datas...'),
          240,
          scrollable: verticalScroll,
        );
        await tester.ensureVisible(find.text('Escolher Datas...'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Escolher Datas...'));
        await tester.pumpAndSettle();
        expect(find.text('Período do Relatório · Visita SC'), findsOneWidget);
        expect(find.text('Últimos 6 meses'), findsWidgets);
        await tester.tap(find.text('Aplicar Período'));
        await tester.pumpAndSettle();

        // 2. Navega para Assistência -> Zoom -> Lançar mês exibe S1..S5 para Zoom Total & Nativos
        await tester.ensureVisible(find.text('Assistência'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Assistência'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Zoom'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Zoom'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Lançar mês'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lançar mês'));
        await tester.pumpAndSettle();

        expect(find.text('Quinta (Reunião do meio de semana)'), findsOneWidget);
        expect(find.text('Sábado (Reunião do fim de semana)'), findsOneWidget);
        await tester.enterText(
          find.bySemanticsLabel('Quinta S1 Zoom Total'),
          '5',
        );
        await tester.enterText(
          find.bySemanticsLabel('Quinta S2 Zoom Total'),
          '7',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('T: 12'), findsWidgets);
        await tester.tap(find.text('Salvar Assistência'));
        await tester.pumpAndSettle();

        // 3. Aba Territórios & S-13 abre modal de Censo Cidade
        await tester.ensureVisible(find.text('Territórios & S-13'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Territórios & S-13'));
        await tester.pumpAndSettle();
        final censoChip = find.textContaining('Censo Cidade:');
        await tester.ensureVisible(censoChip);
        await tester.pumpAndSettle();
        expect(censoChip, findsOneWidget);
        await tester.tap(censoChip);
        await tester.pumpAndSettle();
        expect(
          find.text('Censo & Busca — Endereços da Cidade'),
          findsOneWidget,
        );
        await tester.tap(find.text('Fechar'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 10));
      },
    );
  });
}
