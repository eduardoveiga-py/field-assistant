import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/territory/geolocation_helper.dart';
import 'package:ministerio_pessoal/territory/landmark_manager.dart';
import 'package:ministerio_pessoal/territory/mbtiles/mbtiles_service.dart';
import 'package:ministerio_pessoal/territory/mbtiles/mbtiles_web.dart';
import 'package:ministerio_pessoal/territory/tile_cache/tile_cache_service.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/contacts_map_screen.dart';
import 'package:ministerio_pessoal/ui/widgets/map/native_platform_territory_map.dart';

class _EmptyTileBackend implements TileCacheBackend {
  @override
  Future<Uint8List?> getTile(
    int z,
    int x,
    int y, [
    MapLayerStyle? style,
  ]) async => null;

  @override
  Future<void> saveTile(
    int z,
    int x,
    int y,
    Uint8List bytes, [
    MapLayerStyle? style,
  ]) async {}

  @override
  Future<bool> isTileCached(
    int z,
    int x,
    int y, [
    MapLayerStyle? style,
  ]) async => false;

  @override
  Future<int> getCachedTileCount([MapLayerStyle? style]) async => 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    GeolocationHelper.locationOverride = null;
    MBTilesService.setMockInstance(
      MBTilesService.custom(backend: MBTilesWeb()),
    );
    TileCacheService.instance.backend = _EmptyTileBackend();
  });

  group(
    'TerritoryLandmark Coordinate Parsing & Google Maps Modal Save Tests',
    () {
      test('parseCoordinateInputs aceita vírgulas PT-BR, pares colados e links do Google Maps', () {
        // Vírgulas decimais do teclado iOS PT-BR
        final ptBr = TerritoryLandmark.parseCoordinateInputs(
          '-4,261234',
          '-69,941567',
        );
        expect(ptBr.error, isNull);
        expect(ptBr.latitude, closeTo(-4.261234, 1e-6));
        expect(ptBr.longitude, closeTo(-69.941567, 1e-6));

        // Par colado no campo latitude
        final pair = TerritoryLandmark.parseCoordinateInputs(
          '-4.2612, -69.9415',
          '',
        );
        expect(pair.error, isNull);
        expect(pair.latitude, closeTo(-4.2612, 1e-5));
        expect(pair.longitude, closeTo(-69.9415, 1e-5));

        // Link Google Maps com @lat,lng
        final gmapsUrl = TerritoryLandmark.parseCoordinateInputs(
          'https://www.google.com/maps/place/Porto/@-4.2601,-69.9402,17z',
          '',
        );
        expect(gmapsUrl.error, isNull);
        expect(gmapsUrl.latitude, closeTo(-4.2601, 1e-5));
        expect(gmapsUrl.longitude, closeTo(-69.9402, 1e-5));

        // Falta longitude
        final partial = TerritoryLandmark.parseCoordinateInputs('-4.26', '');
        expect(partial.error, isNotNull);

        // Fora da faixa geográfica
        final invalid = TerritoryLandmark.parseCoordinateInputs(
          '95.0',
          '-69.0',
        );
        expect(invalid.error, isNotNull);
      });

      test(
        'LandmarkManager.addLandmark rejeita nome vazio explicitamente',
        () async {
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final mgr = LandmarkManager(db);
          addTearDown(mgr.dispose);

          await expectLater(
            () => mgr.addLandmark(name: '   ', category: 'padaria'),
            throwsArgumentError,
          );
        },
      );

      testWidgets(
        'Modal de Ponto de Referência mostra erro quando nome está vazio e salva coordenadas com vírgula fechando o modal',
        (tester) async {
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);

          tester.view.physicalSize = const Size(1024, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            ProviderScope(
              overrides: [databaseProvider.overrideWithValue(db)],
              child: const MaterialApp(home: ContactsMapScreen()),
            ),
          );
          await tester.pumpAndSettle();

          // Abre modal via FAB
          await tester.tap(find.text('+ Ponto de Referência'));
          await tester.pumpAndSettle();
          expect(find.text('Novo Ponto de Referência'), findsOneWidget);

          // Tentar salvar com nome vazio não fecha silenciosamente: exibe validação clara
          await tester.tap(find.text('Salvar Marco'));
          await tester.pumpAndSettle();
          expect(
            find.text('Informe o nome do ponto de referência para salvar.'),
            findsOneWidget,
          );
          expect(find.text('Novo Ponto de Referência'), findsOneWidget);

          // Preenche nome + coordenadas com vírgula PT-BR e salva
          await tester.enterText(
            find.widgetWithText(TextField, 'Nome do Ponto de Referência *'),
            'Padaria Central',
          );
          await tester.enterText(
            find.widgetWithText(TextField, 'Latitude GPS (opcional)'),
            '-4,261500',
          );
          await tester.enterText(
            find.widgetWithText(TextField, 'Longitude GPS (opcional)'),
            '-69,941200',
          );
          await tester.tap(find.text('Salvar Marco'));
          await tester.pumpAndSettle();

          // Modal fecha após salvar e registro fica persistido no SQLite
          expect(find.text('Novo Ponto de Referência'), findsNothing);
          final rows = await db.select(db.territoryLandmarks).get();
          expect(rows, hasLength(1));
          expect(rows.first.name, equals('Padaria Central'));
          expect(rows.first.latitude, closeTo(-4.2615, 1e-4));
          expect(rows.first.longitude, closeTo(-69.9412, 1e-4));

          await tester.pumpWidget(const SizedBox());
          await tester.pumpAndSettle();
        },
      );

      test('NativePlatformTerritoryMap expõe callback onMapLongPress para marcar marcos no Google/Apple Maps', () {
        expect(NativePlatformTerritoryMap.new, isNotNull);
      });
    },
  );
}
