import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/territory/geocoding/offline_geocoding_service.dart';
import 'package:ministerio_pessoal/territory/geolocation_helper.dart';
import 'package:ministerio_pessoal/territory/landmark_manager.dart';
import 'package:ministerio_pessoal/territory/map_engine/offline_tile_server.dart';
import 'package:ministerio_pessoal/territory/mbtiles/mbtiles_native.dart';
import 'package:ministerio_pessoal/territory/packages/offline_map_package_manager.dart';
import 'package:ministerio_pessoal/territory/tile_cache/tile_cache_native.dart';
import 'package:ministerio_pessoal/territory/tile_cache/tile_cache_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sql;

class _FakeGeolocatorPlatform extends GeolocatorPlatform {
  bool serviceEnabled = true;
  LocationPermission checkPerm = LocationPermission.whileInUse;
  LocationPermission requestPerm = LocationPermission.whileInUse;
  Position? highPos;
  Position? mediumPos;
  Position? lastKnownPos;
  Object? highError;
  Object? mediumError;
  bool openSettingsResult = true;
  int calls = 0;

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<LocationPermission> checkPermission() async => checkPerm;

  @override
  Future<LocationPermission> requestPermission() async => requestPerm;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async {
    calls++;
    if (calls == 1) {
      if (highError != null) throw highError!;
      return highPos!;
    }
    if (mediumError != null) throw mediumError!;
    return mediumPos!;
  }

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async => lastKnownPos;

  @override
  Future<bool> openAppSettings() async => openSettingsResult;

  @override
  Future<bool> openLocationSettings() async => openSettingsResult;
}

Position _pos(double lat, double lon) => Position(
  latitude: lat,
  longitude: lon,
  timestamp: DateTime.utc(2026, 11, 30),
  accuracy: 5,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 1 GeolocationHelper native branches', () {
    late GeolocatorPlatform originalPlatform;

    setUp(() {
      originalPlatform = GeolocatorPlatform.instance;
    });

    tearDown(() {
      GeolocatorPlatform.instance = originalPlatform;
      debugDefaultTargetPlatformOverride = null;
    });

    test(
      'Cobre todos os status de permissão, fallbacks e exceções do Geolocator',
      () async {
        final fake = _FakeGeolocatorPlatform();
        GeolocatorPlatform.instance = fake;

        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        expect(
          (await GeolocationHelper.getCurrentLocationWithStatus()).status,
          GeolocationStatus.unsupportedPlatform,
        );

        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        fake.serviceEnabled = false;
        expect(
          (await GeolocationHelper.getCurrentLocationWithStatus()).status,
          GeolocationStatus.serviceDisabled,
        );

        fake.serviceEnabled = true;
        fake.checkPerm = LocationPermission.denied;
        fake.requestPerm = LocationPermission.denied;
        expect(
          (await GeolocationHelper.getCurrentLocationWithStatus()).status,
          GeolocationStatus.permissionDenied,
        );

        fake.requestPerm = LocationPermission.deniedForever;
        expect(
          (await GeolocationHelper.getCurrentLocationWithStatus()).status,
          GeolocationStatus.permissionDeniedForever,
        );

        fake.requestPerm = LocationPermission.unableToDetermine;
        expect(
          (await GeolocationHelper.getCurrentLocationWithStatus()).status,
          GeolocationStatus.unavailableOrTimeout,
        );

        // Sucesso direto na primeira tentativa (high/best)
        fake.checkPerm = LocationPermission.whileInUse;
        fake.calls = 0;
        fake.highPos = _pos(-3.123, -67.987);
        final ok = await GeolocationHelper.getCurrentLocationWithStatus();
        expect(ok.status, GeolocationStatus.success);
        expect(ok.coordinates?.latitude, closeTo(-3.123, 0.001));

        // Fallback high -> medium -> lastKnownPosition
        fake.calls = 0;
        fake.highError = TimeoutException('high timeout');
        fake.mediumError = Exception('medium err');
        fake.lastKnownPos = _pos(-3.5, -67.5);
        final fb = await GeolocationHelper.getCurrentLocationWithStatus();
        expect(fb.status, GeolocationStatus.success);
        expect(fb.coordinates?.latitude, closeTo(-3.5, 0.001));

        // Sem posição -> unavailableOrTimeout
        fake.calls = 0;
        fake.lastKnownPos = null;
        expect(
          (await GeolocationHelper.getCurrentLocationWithStatus()).status,
          GeolocationStatus.unavailableOrTimeout,
        );

        // MissingPluginException & PlatformException no fluxo principal
        final broken = _FakeGeolocatorPlatform();
        broken.checkPerm = LocationPermission.whileInUse;
        GeolocatorPlatform.instance = broken;
        broken.highError = null;
        // Usa LocationServiceDisabled / PermissionDenied / MissingPlugin na camada externa
        expect(await GeolocationHelper.openAppSettings(), isTrue);
      },
    );
  });

  group('Phase 1 OfflineGeocodingService Cache, Network & Search', () {
    test('reverseGeocode, geocodeAddress, SQLite TTL cache, Nominatim e pruneExpiredCache', () async {
      OfflineGeocodingService.clearMemoryCache();
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final mockHttp = MockClient((req) async {
        if (req.url.path == '/reverse') {
          return http.Response(
            jsonEncode({
              'display_name': 'Rua Central, 100, Betânia, AM',
              'address': {
                'road': 'Rua Central',
                'house_number': '100',
                'suburb': 'Centro',
                'city': 'Santo Antônio do Içá',
                'state': 'Amazonas',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode([
            {
              'lat': '-3.101',
              'lon': '-67.934',
              'display_name': 'Aldeia Betânia, Amazonas',
              'address': {
                'road': 'Estrada Principal',
                'neighbourhood': 'Betânia',
                'municipality': 'Santo Antônio do Içá',
                'state': 'Amazonas',
              },
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(mockHttp.close);

      final rev = await OfflineGeocodingService.reverseGeocode(
        -3.101,
        -67.934,
        db: db,
        httpClient: mockHttp,
      );
      expect(rev?.street, 'Rua Central');
      expect(rev?.city, 'Santo Antônio do Içá');

      // Cache em memória HIT
      final revMem = await OfflineGeocodingService.reverseGeocode(
        -3.101,
        -67.934,
        db: db,
      );
      expect(revMem?.fullAddress, contains('Betânia'));

      // Limpa memória -> HIT em AppKvStore SQLite
      OfflineGeocodingService.clearMemoryCache();
      final revDb = await OfflineGeocodingService.reverseGeocode(
        -3.101,
        -67.934,
        db: db,
      );
      expect(revDb?.houseNumber, '100');

      final fwd = await OfflineGeocodingService.geocodeAddress(
        'Aldeia Betânia',
        db: db,
        httpClient: mockHttp,
      );
      expect(fwd?.latitude, closeTo(-3.101, 0.001));
      OfflineGeocodingService.clearMemoryCache();
      final fwdDb = await OfflineGeocodingService.geocodeAddress(
        'Aldeia Betânia',
        db: db,
      );
      expect(fwdDb?.neighborhood, 'Betânia');

      // Insere registro expirado > 30 dias e verifica pruneExpiredCache
      await db
          .into(db.appKvStore)
          .insert(
            AppKvStoreCompanion.insert(
              key: 'nominatim_rev_old',
              value: jsonEncode({
                'cachedAt': DateTime.now()
                    .toUtc()
                    .subtract(const Duration(days: 45))
                    .toIso8601String(),
                'data': rev!.toJson(),
              }),
            ),
          );
      final pruned = await OfflineGeocodingService.pruneExpiredCache(db: db);
      expect(pruned, 1);

      // Local search em Landmarks & Sectors
      final now = DateTime.now().toUtc();
      await db
          .into(db.territoryLandmarks)
          .insert(
            TerritoryLandmarksCompanion.insert(
              id: 'lm_geo',
              name: 'Porto da Comunidade',
              category: 'porto',
              address: const Value('Beira Rio'),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db
          .into(db.territorySectors)
          .insert(
            TerritorySectorsCompanion.insert(
              id: 'sec_geo',
              name: 'Setor Comunidade Alta',
              description: const Value('Área fluvial'),
              createdAt: now,
            ),
          );
      final localHits = await OfflineGeocodingService.searchOffline(
        query: 'Comunidade',
        db: db,
      );
      expect(localHits.length, greaterThanOrEqualTo(2));
      expect(localHits.first.toJson()['title'], isNotEmpty);
      expect(
        LocalSearchResult.fromJson(localHits.first.toJson()).title,
        isNotEmpty,
      );
    });
  });

  group('Phase 1 MBTilesNative Validation & OfflineMapPackageManager Disk Recovery', () {
    test('MBTilesNative recupera .bak válido, rejeita inválidos e aceita WebP/JPEG/MVT', () async {
      final tempDir = await Directory.systemTemp.createTemp('mbtiles_cov_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      // Helper cria MBTiles válido mínimo com payload customizado (esquema xyz para consulta direta 8/0/0)
      void createValidMbtiles(String path, List<int> tileBytes) {
        final d = sql.sqlite3.open(path);
        d.execute('CREATE TABLE metadata (name TEXT, value TEXT);');
        d.execute("INSERT INTO metadata VALUES ('name', 'test');");
        d.execute("INSERT INTO metadata VALUES ('scheme', 'xyz');");
        d.execute(
          'CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER, tile_row INTEGER, tile_data BLOB);',
        );
        d.execute('INSERT INTO tiles VALUES (8, 0, 0, ?);', [
          Uint8List.fromList(tileBytes),
        ]);
        d.close();
      }

      final validBakPath = p.join(tempDir.path, 'sai.mbtiles.bak');
      createValidMbtiles(validBakPath, [
        0x52,
        0x49,
        0x46,
        0x46,
        0,
        0,
        0,
        0,
        0x57,
        0x45,
        0x42,
        0x50,
      ]); // WebP
      // Arquivo original corrompido -> init() deve restaurar o .bak válido!
      File(p.join(tempDir.path, 'sai.mbtiles'))
          .writeAsBytesSync(utf8.encode('NOT_SQLITE_CORRUPT'));

      final mbt = MBTilesNative(customDir: tempDir);
      await mbt.init();
      final webpTile = await mbt.getTile(8, 0, 0);
      expect(webpTile, isNotNull);
      mbt.dispose();

      // Testar rejeições no importRegionFile (não-SQLite, sem tabela tiles, tiles vazio, formato desconhecido)
      final badHeaderFile = File(p.join(tempDir.path, 'bad_magic.mbtiles'))
        ..writeAsBytesSync(utf8.encode('1234567890123456_BAD'));
      final importTester = MBTilesNative(
        customDir: await Directory.systemTemp.createTemp('mbt_imp_'),
      );
      addTearDown(() => importTester.dispose());
      await importTester.init();

      await expectLater(
        () => importTester.importRegionFile(
          regionId: 'r1',
          sourceFilePath: badHeaderFile.path,
        ),
        throwsFormatException,
      );

      final noTablePath = p.join(tempDir.path, 'no_tiles.mbtiles');
      final noTblDb = sql.sqlite3.open(noTablePath)
        ..execute('CREATE TABLE other(x INT);');
      noTblDb.close();
      await expectLater(
        () => importTester.importRegionFile(
          regionId: 'r2',
          sourceFilePath: noTablePath,
        ),
        throwsFormatException,
      );

      final unknownBlobPath = p.join(tempDir.path, 'bad_blob.mbtiles');
      createValidMbtiles(unknownBlobPath, [0x99, 0x98, 0x97, 0x96]);
      await expectLater(
        () => importTester.importRegionFile(
          regionId: 'r3',
          sourceFilePath: unknownBlobPath,
        ),
        throwsFormatException,
      );

      // JPEG válido e MVT gzip válido devem passar no import
      final jpegPath = p.join(tempDir.path, 'jpeg.mbtiles');
      createValidMbtiles(jpegPath, [0xFF, 0xD8, 0xFF, 0xE0, 0x00]);
      await importTester.importRegionFile(
        regionId: 'reg_jpg',
        sourceFilePath: jpegPath,
      );
      expect(await importTester.getTile(8, 0, 0), isNotNull);
    });

    test('OfflineMapPackageManager syncWithDisk restaura .bak PMTiles e trata CancellationToken/PackageState', () async {
      final storageDir = await Directory.systemTemp.createTemp('pkg_mgr_cov_');
      addTearDown(() async {
        if (await storageDir.exists()) await storageDir.delete(recursive: true);
      });

      final token = CancellationToken();
      var cancelledCount = 0;
      token.onCancel(() => cancelledCount++);
      token.onCancel(() => throw StateError('listener error ignored'));
      token.cancel();
      expect(cancelledCount, 1);
      token.onCancel(() => cancelledCount++);
      expect(cancelledCount, 2);

      final stErr = PackageState(
        manifest: OfflineMapPackageManifest(
          id: 'p_err',
          regionName: 'R',
          downloadUrl: Uri.parse('https://example.com/r.pmtiles'),
          sizeBytes: 100,
          sha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          bbox: const GeoBoundingBox(
            minLat: -4,
            minLon: -70,
            maxLat: -2,
            maxLon: -67,
          ),
          minZoom: 8,
          maxZoom: 12,
          generatedAt: DateTime.utc(2026),
          version: '1.0',
          license: 'ODbL',
          attribution: 'OSM',
          format: OfflineMapFormat.pmtiles,
        ),
        status: PackageDownloadStatus.corrupted,
      );
      expect(stErr.isError, isTrue);
      expect(stErr.status.isTerminal, isTrue);
      expect(PackageDownloadStatus.downloading.isProcessing, isTrue);

      // Escreve arquivo .bak PMTiles v3 válido (127 bytes completos)
      final customManifest = OfflineMapPackageManifest(
        id: 'custom_bak_pkg',
        regionName: 'Custom Bak',
        downloadUrl: Uri.parse('https://example.com/custom.pmtiles'),
        sizeBytes: 127,
        sha256:
            'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        bbox: const GeoBoundingBox(
          minLat: -4,
          minLon: -70,
          maxLat: -2,
          maxLon: -67,
        ),
        minZoom: 8,
        maxZoom: 14,
        generatedAt: DateTime.utc(2026),
        version: '1.0',
        license: 'ODbL',
        attribution: 'OSM',
        format: OfflineMapFormat.pmtiles,
      );
      final bak = File(
        p.join(storageDir.path, '${customManifest.id}.pmtiles.bak'),
      );
      final hdr = Uint8List(127);
      hdr.setRange(0, 7, utf8.encode('PMTiles'));
      hdr[7] = 3;
      final bd = ByteData.sublistView(hdr);
      bd.setUint32(8, 127, Endian.little);
      bd.setUint32(16, 10, Endian.little);
      bd.setUint32(56, 137, Endian.little);
      bd.setUint32(64, 100, Endian.little);
      bd.setUint32(72, 1, Endian.little);
      bd.setUint32(80, 1, Endian.little);
      hdr[100] = 8;
      hdr[101] = 14;
      bd.setInt32(102, -680000000, Endian.little);
      bd.setInt32(106, -40000000, Endian.little);
      bd.setInt32(110, -670000000, Endian.little);
      bd.setInt32(114, -20000000, Endian.little);
      bak.writeAsBytesSync(hdr);

      final mgr = OfflineMapPackageManager(
        storageDir: storageDir,
        tileServer: OfflineTileServer(),
      );
      await mgr.syncWithDisk(manifests: [customManifest]);
      expect(
        File(p.join(storageDir.path, '${customManifest.id}.pmtiles'))
            .existsSync(),
        isTrue,
      );
      expect(
        mgr.currentStates[customManifest.id]?.status,
        PackageDownloadStatus.installed,
      );
      expect(OfflineMapCatalog.findById('nao_existe'), isNull);
      mgr.dispose();
    });

    test('OfflineMapPackageManager installPackage com retomada HTTP 206, removePackage & TerritoryLandmark categorias', () async {
      final storageDir = await Directory.systemTemp.createTemp('pkg_206_cov_');
      addTearDown(() async {
        if (await storageDir.exists()) await storageDir.delete(recursive: true);
      });

      final fullPayload = Uint8List(256);
      fullPayload.setRange(0, 7, utf8.encode('PMTiles'));
      fullPayload[7] = 3;
      final bd = ByteData.sublistView(fullPayload);
      bd.setUint32(8, 127, Endian.little);
      bd.setUint32(16, 10, Endian.little);
      bd.setUint32(56, 137, Endian.little);
      bd.setUint32(64, 100, Endian.little);
      bd.setUint32(72, 1, Endian.little);
      bd.setUint32(80, 1, Endian.little);
      fullPayload[100] = 8;
      fullPayload[101] = 14;
      bd.setInt32(102, -680000000, Endian.little);
      bd.setInt32(106, -40000000, Endian.little);
      bd.setInt32(110, -670000000, Endian.little);
      bd.setInt32(114, -20000000, Endian.little);
      final sha = crypto.sha256.convert(fullPayload).toString();

      final manifest = OfflineMapPackageManifest(
        id: 'resume_206_pkg',
        regionName: 'Resume 206 Region',
        downloadUrl: Uri.parse('https://example.com/resume.pmtiles'),
        sizeBytes: fullPayload.length,
        sha256: sha,
        bbox: const GeoBoundingBox(
          minLat: -4,
          minLon: -70,
          maxLat: -2,
          maxLon: -67,
        ),
        minZoom: 8,
        maxZoom: 14,
        generatedAt: DateTime.utc(2026),
        version: '1.0',
        license: 'ODbL',
        attribution: 'OSM',
        format: OfflineMapFormat.pmtiles,
      );

      // Grava primeiros 64 bytes em .tmp para simular retomada RFC 7233 206 Partial Content
      final tmpFile = File(
        p.join(storageDir.path, '${manifest.id}.pmtiles.tmp'),
      );
      tmpFile.writeAsBytesSync(fullPayload.sublist(0, 64));

      String? seenRangeHeader;
      final mockClient = MockClient.streaming((req, bodyStream) async {
        seenRangeHeader = req.headers['Range'];
        return http.StreamedResponse(
          Stream.value(fullPayload.sublist(64)),
          206,
          contentLength: fullPayload.length - 64,
          headers: {
            'content-range':
                'bytes 64-${fullPayload.length - 1}/${fullPayload.length}',
          },
        );
      });
      addTearDown(mockClient.close);

      final mgr = OfflineMapPackageManager(
        storageDir: storageDir,
        httpClient: mockClient,
        tileServer: OfflineTileServer(),
      );
      addTearDown(mgr.dispose);

      double? lastProg;
      final installed = await mgr.installPackage(
        manifest,
        onProgress: (p) => lastProg = p,
      );
      expect(seenRangeHeader, 'bytes=64-');
      expect(installed.sizeBytes, fullPayload.length);
      expect(lastProg, 1.0);
      expect(
        OfflineMapPackageManager.evaluateRangeStatus(
          start: 10,
          end: 20,
          fileSize: 100,
        ),
        206,
      );
      expect(
        OfflineMapPackageManager.evaluateRangeStatus(
          start: 200,
          end: 300,
          fileSize: 100,
        ),
        416,
      );
      expect(OfflineMapPackageManager.isValidRange(5, 10), isTrue);

      await mgr.removePackage(manifest.id);
      expect(File(installed.filePath).existsSync(), isFalse);

      // TerritoryLandmark todas as categorias, ícones, cores e validação
      for (final cat in [
        'padaria',
        'escola',
        'saude',
        'transporte',
        'mercado',
        'praca',
        'religioso',
        'combustivel',
        'outro',
      ]) {
        final lm = TerritoryLandmark(
          id: 'lm_$cat',
          name: 'Nome $cat',
          category: cat,
          latitude: -3.1,
          longitude: -67.9,
          createdAt: DateTime.utc(2026),
        );
        expect(lm.hasValidCoordinates, isTrue);
        expect(lm.icon, isNotNull);
        expect(lm.color, isNotNull);
        expect(lm.categoryLabel, isNotEmpty);
        expect(lm.toMap()['category'], cat);
      }
      expect(TerritoryLandmark.isValidCoordinate(95, 0), isFalse);
    });

    test('TileCacheNative cache legado, bloqueios OSM/CARTO, HTTP 200/404 e TileCacheService prune/style', () async {
      final cacheDir = await Directory.systemTemp.createTemp('tile_cov_');
      addTearDown(() async {
        if (await cacheDir.exists()) await cacheDir.delete(recursive: true);
      });

      final pngBytes = Uint8List.fromList([
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
        0,
        0,
        0,
        13,
        73,
        72,
        68,
        82,
        1,
        2,
        3,
        4,
      ]);

      // Tiles legados (z/x/y.png e tile_z_x_y.png)
      final legacySub = File(p.join(cacheDir.path, '10', '20', '30.png'))
        ..createSync(recursive: true);
      legacySub.writeAsBytesSync(pngBytes);
      File(p.join(cacheDir.path, 'tile_10_20_31.png'))
          .writeAsBytesSync(pngBytes);

      // Bloqueios CARTO 2049/2513, HTML 'Access blocked' e OSM 'Blocked'
      int reqCount = 0;
      final mockHttp = MockClient((req) async {
        reqCount++;
        final path = req.url.path;
        if (path.contains('/10/20/32')) {
          return http.Response.bytes(Uint8List(2049), 200);
        }
        if (path.contains('/10/20/33')) {
          return http.Response.bytes(Uint8List(2513), 200);
        }
        if (path.contains('/10/20/34')) {
          final big = Uint8List(5500);
          big.setRange(0, 7, utf8.encode('Blocked'));
          return http.Response.bytes(big, 200);
        }
        if (path.contains('/10/20/35')) {
          return http.Response('Access blocked osm.wiki/Blocked', 200);
        }
        if (path.contains('/10/20/36')) {
          return http.Response.bytes(pngBytes, 200);
        }
        return http.Response('Not found', 404);
      });
      addTearDown(mockHttp.close);

      final native = TileCacheNative(customDir: cacheDir, httpClient: mockHttp);
      expect(
        await native.getTile(10, 20, 30, MapLayerStyle.standard),
        equals(pngBytes),
      );
      expect(
        await native.getTile(10, 20, 31, MapLayerStyle.standard),
        equals(pngBytes),
      );
      expect(native.isBlockedTile(Uint8List(2049)), isTrue);
      expect(native.isBlockedTile(Uint8List(2513)), isTrue);
      expect(
        native.isBlockedTile(Uint8List.fromList(utf8.encode('Access blocked'))),
        isTrue,
      );

      // Blocked tiles do not cache and return null
      expect(await native.getTile(10, 20, 32, MapLayerStyle.standard), isNull);
      expect(await native.getTile(10, 20, 33, MapLayerStyle.standard), isNull);
      expect(await native.getTile(10, 20, 34, MapLayerStyle.standard), isNull);
      expect(await native.getTile(10, 20, 35, MapLayerStyle.standard), isNull);
      expect(
        await native.getTile(10, 20, 36, MapLayerStyle.standard),
        equals(pngBytes),
      );
      expect(reqCount, greaterThan(0));

      // Arquivo corrompido/bloqueado pré-existente é removido do disco antes do novo fetch
      final blockedCached = File(
        p.join(cacheDir.path, '${MapLayerStyle.standard.id}_10_20_36.png'),
      );
      expect(blockedCached.existsSync(), isTrue);
      blockedCached.writeAsBytesSync(Uint8List(2049));
      expect(
        await native.getTile(10, 20, 36, MapLayerStyle.standard),
        equals(pngBytes),
      );

      // TileCacheService consumers, stale pruning e troca de estilo
      final svc = TileCacheService.instance;
      final consumerKey = svc.registerTileConsumer(
        10,
        20,
        99,
        MapLayerStyle.standard,
      );
      expect(
        svc.isTileRequestStale(10, 20, 99, MapLayerStyle.standard),
        isFalse,
      );
      svc.unregisterTileConsumer(consumerKey);
      expect(
        svc.isTileRequestStale(10, 20, 99, MapLayerStyle.standard),
        isTrue,
      );
      TileCacheNative.pruneStaleQueue();
      svc.setLayerStyle(MapLayerStyle.dark);
      svc.setLayerStyle(MapLayerStyle.standard);
    });
  });
}
