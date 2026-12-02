import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/territory/map_engine/map_engine_selector.dart';
import 'package:ministerio_pessoal/territory/map_engine/territory_map_overlay_model.dart';
import 'package:ministerio_pessoal/territory/territory_coverage_engine.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/contacts_map_screen.dart';
import 'package:ministerio_pessoal/ui/widgets/map/map_layer_and_engine_sheet.dart';
import 'package:ministerio_pessoal/ui/widgets/map/native_platform_territory_map.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'showMapLayerAndEngineSheet exibe Padrão do Dispositivo, Apple Maps, Google Maps e modos offline sem overflow',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      MapEnginePreference? chosen;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    showMapLayerAndEngineSheet(
                      context: context,
                      currentPreference: MapEnginePreference.auto,
                      activeEngineName: 'Raster / Clássico',
                      activeVectorPackageId: null,
                      isEngineOverridden: false,
                      onPreferenceChanged: (pref) => chosen = pref,
                      onLayerStyleChanged: (_) {},
                      targetPlatformOverride: TargetPlatform.iOS,
                      isWebOverride: false,
                      googleKeyConfiguredOverride: true,
                    );
                  },
                  child: const Text('Abrir Motor'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir Motor'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('engine_chip_deviceDefault')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('engine_chip_appleMaps')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('engine_chip_googleMaps')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('engine_chip_auto')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('engine_chip_vectorMapLibre')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('engine_chip_rasterFallback')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('engine_chip_deviceDefault')),
      );
      await tester.tap(find.byKey(const ValueKey('engine_chip_deviceDefault')));
      await tester.pumpAndSettle();

      expect(chosen, MapEnginePreference.deviceDefault);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NativePlatformTerritoryMap protege contra crash sem API key ou offline Web e oferece retorno em 1 toque',
    (tester) async {
      var fallbackTapped = 0;
      final overlay = TerritoryMapOverlayModel(
        contactPins: const [
          TerritoryContactPinOverlay(
            id: 'c1',
            title: 'Ana',
            subtitle: 'Estudo Bíblico',
            latitude: -3.101,
            longitude: -67.938,
            layer: TerritoryPinLayer.activeStudy,
            color: Color(0xFF7C3AED),
            hueDegrees: 263,
            isHighlighted: false,
            isSelected: false,
            isForeign: false,
            isForgottenZone: false,
          ),
        ],
        landmarkPins: const [
          TerritoryLandmarkPinOverlay(
            id: 'lm1',
            name: 'Porto',
            categoryLabel: 'Transporte',
            latitude: -3.102,
            longitude: -67.939,
            color: Color(0xFF0284C7),
            hueDegrees: 200,
            isSelected: false,
          ),
        ],
        forgottenHalos: const [],
        sectorPolygons: const [
          TerritorySectorPolygonOverlay(
            id: 's1',
            name: 'Centro',
            ring: [
              TerritoryGeoPoint(latitude: -3.10, longitude: -67.93),
              TerritoryGeoPoint(latitude: -3.10, longitude: -67.94),
              TerritoryGeoPoint(latitude: -3.11, longitude: -67.94),
            ],
            strokeColor: Color(0xFF2563EB),
            fillColor: Color(0x282563EB),
          ),
        ],
        routePolylines: const [],
        userGpsLocation: null,
        contactsWithoutCoordinatesCount: 0,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NativePlatformTerritoryMap(
              provider: NativeMapProviderKind.googleMaps,
              overlayModel: overlay,
              initialLat: -3.102,
              initialLng: -67.939,
              initialZoom: 14,
              isWebOverride: false,
              platformOverride: TargetPlatform.android,
              googleApiKeyConfiguredOverride: false,
              onContactTapped: (_) {},
              onLandmarkTapped: (_) {},
              onFallbackToOffline: () => fallbackTapped++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('native_map_unavailable_panel')),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          '2 marcações locais e 1 setores permanecem íntegros',
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('btn_native_map_fallback_offline')),
      );
      await tester.pumpAndSettle();
      expect(fallbackTapped, 1);

      // Cenário Web offline: webScriptLoaderOverride retorna false sem travar nem lançar
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NativePlatformTerritoryMap(
              provider: NativeMapProviderKind.googleMaps,
              overlayModel: overlay,
              initialLat: -3.102,
              initialLng: -67.939,
              initialZoom: 14,
              isWebOverride: true,
              platformOverride: TargetPlatform.android,
              googleApiKeyConfiguredOverride: true,
              webScriptLoaderOverride: (_) async => false,
              onContactTapped: (_) {},
              onLandmarkTapped: (_) {},
              onFallbackToOffline: () => fallbackTapped++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('native_map_unavailable_panel')),
        findsOneWidget,
      );
      expect(find.textContaining('Tentar Novamente'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ContactsMapScreen seleciona Padrão do Dispositivo, persiste no AppKvStore e mantém contatos visíveis no fallback seguro',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = AppRepository(db);

      await tester.runAsync(() async {
        await repo.createPerson(
          name: 'Pedro Marcado',
          status: 'estudo',
          address: 'Av Brasil, Centro',
          latitude: -3.102,
          longitude: -67.939,
          firstContactAt: DateTime.now(),
        );
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            repositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(home: ContactsMapScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('btn_contacts_map_engine_picker')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('engine_chip_deviceDefault')));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(
        await MapEngineSelector.loadSavedPreference(db),
        MapEnginePreference.deviceDefault,
      );
      // Em host Windows de teste ou iOS sem plugin nativo, exibe aviso não bloqueante e mantém contato visível
      expect(find.textContaining('Pedro'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
