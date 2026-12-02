import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/territory/landmark_manager.dart';
import 'package:ministerio_pessoal/territory/map_engine/google_maps_config.dart';
import 'package:ministerio_pessoal/territory/map_engine/map_engine_selector.dart';
import 'package:ministerio_pessoal/territory/map_engine/raster_fallback_adapter.dart';
import 'package:ministerio_pessoal/territory/map_engine/territory_map_overlay_model.dart';
import 'package:ministerio_pessoal/territory/sector_manager.dart';
import 'package:ministerio_pessoal/territory/territory_coverage_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GoogleMapsConfig & Native Engine Selection (PR #4)', () {
    test('rejeita placeholders e strings vazias em isApiKeyConfiguredFor', () {
      expect(GoogleMapsConfig.isApiKeyConfiguredFor(overrideKey: ''), isFalse);
      expect(
        GoogleMapsConfig.isApiKeyConfiguredFor(overrideKey: '   '),
        isFalse,
      );
      expect(
        GoogleMapsConfig.isApiKeyConfiguredFor(
          overrideKey: 'YOUR_GOOGLE_MAPS_API_KEY',
        ),
        isFalse,
      );
      expect(
        GoogleMapsConfig.isApiKeyConfiguredFor(
          overrideKey: 'test-valid-key-value',
        ),
        isTrue,
      );
    });

    test('resolve deviceDefault para Apple Maps no iOS e Google Maps no Android/Web quando chave existe', () {
      final iosDefault = MapEngineSelector.resolve(
        preference: MapEnginePreference.deviceDefault,
        isWebOverride: false,
        targetPlatformOverride: TargetPlatform.iOS,
        googleMapsKeyConfiguredOverride: false,
      );
      addTearDown(() => iosDefault.adapter.dispose());
      expect(iosDefault.nativeProvider, NativeMapProviderKind.appleMaps);
      expect(iosDefault.usesNativePlatformMap, isTrue);
      expect(iosDefault.nativeFallbackReason, isNull);

      final androidWithKey = MapEngineSelector.resolve(
        preference: MapEnginePreference.deviceDefault,
        isWebOverride: false,
        targetPlatformOverride: TargetPlatform.android,
        googleMapsKeyConfiguredOverride: true,
      );
      addTearDown(() => androidWithKey.adapter.dispose());
      expect(androidWithKey.nativeProvider, NativeMapProviderKind.googleMaps);
      expect(androidWithKey.usesNativePlatformMap, isTrue);

      final webWithKey = MapEngineSelector.resolve(
        preference: MapEnginePreference.deviceDefault,
        isWebOverride: true,
        targetPlatformOverride: TargetPlatform.android,
        googleMapsKeyConfiguredOverride: true,
      );
      addTearDown(() => webWithKey.adapter.dispose());
      expect(webWithKey.nativeProvider, NativeMapProviderKind.googleMaps);
    });

    test('mantém fail-closed seguro para Google Maps/Apple Maps quando plataforma ou chave ausente', () {
      final androidNoKey = MapEngineSelector.resolve(
        preference: MapEnginePreference.googleMaps,
        isWebOverride: false,
        targetPlatformOverride: TargetPlatform.android,
        googleMapsKeyConfiguredOverride: false,
        platformSupportsMapLibre: false,
      );
      addTearDown(() => androidNoKey.adapter.dispose());
      expect(androidNoKey.nativeProvider, NativeMapProviderKind.none);
      expect(androidNoKey.adapter, isA<RasterFallbackAdapter>());
      expect(
        androidNoKey.nativeFallbackReason,
        contains('GOOGLE_MAPS_API_KEY'),
      );

      final desktopApple = MapEngineSelector.resolve(
        preference: MapEnginePreference.appleMaps,
        isWebOverride: false,
        targetPlatformOverride: TargetPlatform.windows,
        platformSupportsMapLibre: false,
      );
      addTearDown(() => desktopApple.adapter.dispose());
      expect(desktopApple.nativeProvider, NativeMapProviderKind.none);
      expect(desktopApple.nativeFallbackReason, isNotNull);
    });

    test('persiste e restaura preferência escolhida no appKvStore', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      expect(
        await MapEngineSelector.loadSavedPreference(db),
        MapEnginePreference.auto,
      );

      await MapEngineSelector.savePreference(
        db,
        MapEnginePreference.deviceDefault,
      );
      expect(
        await MapEngineSelector.loadSavedPreference(db),
        MapEnginePreference.deviceDefault,
      );

      await MapEngineSelector.savePreference(db, MapEnginePreference.appleMaps);
      expect(
        await MapEngineSelector.loadSavedPreference(db),
        MapEnginePreference.appleMaps,
      );
    });
  });

  group('TerritoryMapOverlayModel — Paridade de Marcações e Setores', () {
    test('projeta pinos coloridos, estrangeiros, destaque, halos >90d, marcos, setores e rota sem perda', () {
      final now = DateTime.now().toUtc();
      final contacts = [
        PersonEntry(
          id: 'p_study',
          name: 'Maria',
          status: 'estudo',
          address: 'Rua 1, Centro',
          tags: '',
          latitude: -3.101,
          longitude: -67.938,
          firstContactAt: now,
          createdAt: now,
          updatedAt: now,
          revision: 1,
        ),
        PersonEntry(
          id: 'p_forgotten',
          name: 'João',
          status: 'revisita',
          address: 'Rua 2, Centro',
          tags: '',
          latitude: -3.104,
          longitude: -67.941,
          firstContactAt: now,
          createdAt: now,
          updatedAt: now,
          revision: 1,
        ),
        PersonEntry(
          id: 'p_foreign',
          name: 'Pierre',
          status: 'interessado',
          address: 'Rua 3, Centro',
          tags: 'estrangeiro',
          latitude: -3.107,
          longitude: -67.935,
          firstContactAt: now,
          createdAt: now,
          updatedAt: now,
          revision: 1,
        ),
        PersonEntry(
          id: 'p_no_gps',
          name: 'Sem GPS',
          status: 'interessado',
          address: 'Centro',
          tags: '',
          firstContactAt: now,
          createdAt: now,
          updatedAt: now,
          revision: 1,
        ),
      ];

      final pinLayers = {
        'p_study': TerritoryPinLayer.activeStudy,
        'p_forgotten': TerritoryPinLayer.forgottenZone,
        'p_foreign': TerritoryPinLayer.interested,
      };

      final landmarks = [
        TerritoryLandmark(
          id: 'lm_1',
          name: 'Praça Matriz',
          category: 'praca',
          address: 'Centro',
          latitude: -3.102,
          longitude: -67.939,
          createdAt: now,
        ),
      ];

      final sectors = [
        TerritorySector(id: 'sec_centro', name: 'Centro', createdAt: now),
      ];

      final model = TerritoryMapOverlayModel.fromMapState(
        orderedContacts: contacts,
        pinLayers: pinLayers,
        landmarks: landmarks,
        sectors: sectors,
        showLandmarks: true,
        highlightPersonId: 'p_study',
        selectedPersonId: null,
        selectedLandmarkId: 'lm_1',
        userGpsLocation: (latitude: -3.100, longitude: -67.937),
        activeRoutePoints: const [
          TerritoryGeoPoint(latitude: -3.100, longitude: -67.937),
          TerritoryGeoPoint(latitude: -3.101, longitude: -67.938),
        ],
      );

      expect(model.contactPins, hasLength(3));
      expect(model.contactsWithoutCoordinatesCount, 1);

      final studyPin = model.contactPins.firstWhere((e) => e.id == 'p_study');
      expect(studyPin.isHighlighted, isTrue);
      expect(studyPin.color, const Color(0xFFD97706));

      final foreignPin = model.contactPins.firstWhere(
        (e) => e.id == 'p_foreign',
      );
      expect(foreignPin.isForeign, isTrue);
      expect(foreignPin.color, const Color(0xFF0284C7));

      expect(model.forgottenHalos, hasLength(1));
      expect(model.forgottenHalos.first.id, 'forgotten_halo_p_forgotten');
      expect(model.forgottenHalos.first.radiusMeters, 48.0);

      expect(model.landmarkPins, hasLength(1));
      expect(model.landmarkPins.first.isSelected, isTrue);

      expect(model.sectorPolygons, hasLength(1));
      expect(model.sectorPolygons.first.name, 'Centro');
      expect(model.sectorPolygons.first.ring.length, greaterThanOrEqualTo(4));

      expect(model.routePolylines, hasLength(1));
      expect(model.userGpsLocation, isNotNull);

      // Respeita toggle showLandmarks = false sem remover outros overlays
      final hiddenLandmarks = TerritoryMapOverlayModel.fromMapState(
        orderedContacts: contacts,
        pinLayers: pinLayers,
        landmarks: landmarks,
        sectors: sectors,
        showLandmarks: false,
      );
      expect(hiddenLandmarks.landmarkPins, isEmpty);
      expect(hiddenLandmarks.contactPins, hasLength(3));
    });
  });
}
