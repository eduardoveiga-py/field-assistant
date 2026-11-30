import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/biometric_auth_service.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/inbox/email_account_model.dart';
import 'package:ministerio_pessoal/inbox/email_contacts_manager.dart';
import 'package:ministerio_pessoal/picture_bank/picture_entry_model.dart';
import 'package:ministerio_pessoal/territory/geolocation_helper.dart';
import 'package:ministerio_pessoal/territory/map_engine/map_engine_selector.dart';
import 'package:ministerio_pessoal/territory/map_engine_adapter.dart';
import 'package:ministerio_pessoal/territory/mbtiles/mbtiles_service.dart';
import 'package:ministerio_pessoal/territory/mbtiles/mbtiles_web.dart';
import 'package:ministerio_pessoal/territory/tile_cache/tile_cache_service.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/contacts_map_screen.dart';
import 'package:ministerio_pessoal/ui/screens/email_contacts_screen.dart';
import 'package:ministerio_pessoal/ui/screens/inbox_screen.dart';
import 'package:ministerio_pessoal/ui/screens/picture_bank_screen.dart';
import 'package:ministerio_pessoal/ui/screens/settings_screen.dart';

class _UnlockedBio extends BiometricAuthService {
  @override
  bool get isSessionUnlocked => true;
}

class _NullTiles implements TileCacheBackend {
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

class _NoopMapAdapter implements MapEngineAdapter {
  final List<MapViewportState> moves = [];
  @override
  String get engineName => 'TestRaster';
  @override
  MapEngineCapabilities get capabilities => const MapEngineCapabilities(
    vectorRendering: false,
    supportsRotation: true,
    supportsTilt: false,
    supportsOfflinePackages: false,
    supportsOfflineContactsOverlay: true,
    supportsOfflineRouting: false,
  );
  @override
  Future<void> initialize() async {}
  @override
  Future<void> moveCamera(MapViewportState viewport) async {
    moves.add(viewport);
  }

  @override
  Future<void> setOfflinePackages(List<OfflineMapPackageManifest> pkgs) async {}
  @override
  void dispose() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    drift.driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    GeolocationHelper.locationOverride = null;
  });

  tearDown(() {
    GeolocationHelper.locationOverride = null;
  });

  group('UX Fixes Verification (Inbox, Gravuras, Contatos, Mapa PWA)', () {
    testWidgets(
      'TC-UX-01: Barra inferior do e-mail fica em linha única compacta (altura <= 56px) e barra JW Mail exibe Contatos',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final repo = AppRepository(db);
        addTearDown(() async => db.close());

        final acc = EmailAccount.createPreset(
          providerType: EmailProviderType.hotmail,
          name: 'Hotmail',
          email: 'user@hotmail.com',
          username: 'user@hotmail.com',
        );
        await EmailAccountsManager.saveAccount(db, acc);

        final now = DateTime.now().toUtc();
        await db
            .into(db.inboxEntries)
            .insert(
              InboxEntriesCompanion.insert(
                id: 'email_compact_bar_1',
                content: 'Pedido Teste\n\nConteúdo do email',
                sourceType: const drift.Value('email'),
                metadata: drift.Value(
                  jsonEncode({
                    'email': {
                      'id': 'compact_bar_1',
                      'from': 'Remetente <rem@teste.org>',
                      'to': 'user@hotmail.com',
                      'subject': 'Pedido Teste',
                      'bodyText': 'Conteúdo do email',
                      'bodyHtml': '<p>Conteúdo HTML</p>',
                      'date': now.toIso8601String(),
                      'folderName': 'Caixa de Entrada',
                      'accountEmail': 'user@hotmail.com',
                      'isRead': false,
                    },
                  }),
                ),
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
              biometricAuthServiceProvider.overrideWithValue(_UnlockedBio()),
            ],
            child: const MaterialApp(home: InboxScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('JW Mail'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('btn_jw_mail_contacts')), findsOneWidget);

        await tester.tap(find.text('Pedido Teste').first);
        await tester.pumpAndSettle();

        final barFinder = find.byKey(const Key('email_detail_action_bar'));
        expect(barFinder, findsOneWidget);
        final barSize = tester.getSize(barFinder);
        expect(
          barSize.height,
          lessThanOrEqualTo(56.0),
          reason: 'Barra inferior compacta deve ocupar apenas 1 linha',
        );
        expect(find.text('Responder'), findsOneWidget);
        expect(find.text('Virar Tarefa'), findsOneWidget);
        expect(find.text('Virar Pesquisa'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'TC-UX-02: Banco de Gravuras exibe menu 3 pontos no card com Visualizar, Editar e Excluir diretamente',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final repo = AppRepository(db);
        addTearDown(() async => db.close());

        final now = DateTime.now();
        await PictureBankManager.saveAll(db, [
          PictureEntry(
            id: 'pic_edit_test',
            caption: 'Gravura Original',
            tags: const ['campo', 'estudo'],
            imageData: 'assets/images/placeholder_estudo.png',
            createdAt: now,
            updatedAt: now,
          ),
        ]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              repositoryProvider.overrideWithValue(repo),
            ],
            child: const MaterialApp(home: PictureBankScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final menuFinder = find.byKey(
          const Key('btn_picture_menu_pic_edit_test'),
        );
        expect(menuFinder, findsOneWidget);

        // Abre menu 3 pontos e toca em Editar sem abrir tela cheia
        await tester.tap(menuFinder);
        await tester.pumpAndSettle();
        expect(find.text('Visualizar'), findsOneWidget);
        expect(find.text('Editar'), findsOneWidget);
        expect(find.text('Excluir'), findsOneWidget);

        await tester.tap(find.text('Editar'));
        await tester.pumpAndSettle();
        expect(find.text('Editar Gravura'), findsOneWidget);

        final captionField = find.widgetWithText(TextField, 'Gravura Original');
        await tester.enterText(captionField, 'Gravura Editada Direto');
        await tester.tap(find.text('Salvar Alterações'));
        await tester.pumpAndSettle();

        expect(find.text('Gravura Editada Direto'), findsOneWidget);

        // Agora exclui diretamente pelo menu 3 pontos
        await tester.tap(menuFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Excluir'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Excluir'));
        await tester.pumpAndSettle();

        final loaded = await PictureBankManager.loadPictures(db);
        expect(loaded, isEmpty);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'TC-UX-03: Registro de Contatos em Configurações permite editar nome/tags e EmailContactsScreen edita ao tocar',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final repo = AppRepository(db);
        addTearDown(() async => db.close());

        await EmailContactsManager.saveContact(
          db,
          email: 'irmao@teste.org',
          name: 'Sem Nome',
          source: 'auto_sender',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              repositoryProvider.overrideWithValue(repo),
            ],
            child: const MaterialApp(home: SettingsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final tileTitle = find.text('Registro de Contatos de E-mail');
        await tester.dragUntilVisible(
          tileTitle,
          find.byType(ListView).first,
          const Offset(0, -300),
        );
        await tester.pumpAndSettle();
        await tester.tap(tileTitle);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('btn_open_email_contacts_manager')),
          findsOneWidget,
        );
        final editBtn = find.byKey(
          const ValueKey('btn_settings_edit_contact_irmao@teste.org'),
        );
        expect(editBtn, findsOneWidget);

        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('input_settings_contact_name')),
          'Irmão Carlos',
        );
        await tester.enterText(
          find.byKey(const Key('input_settings_contact_tags')),
          'Anciãos, Congregação',
        );
        await tester.tap(
          find.byKey(const Key('btn_settings_save_email_contact')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Irmão Carlos'), findsOneWidget);
        expect(find.text('#Anciãos  #Congregação'), findsOneWidget);

        // Na tela independente de Contatos de E-mail, tocar no item abre edição diretamente
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              repositoryProvider.overrideWithValue(repo),
            ],
            child: const MaterialApp(home: EmailContactsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Irmão Carlos'));
        await tester.pumpAndSettle();
        expect(find.text('Editar Contato'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'TC-UX-04: Mapa PWA aplica zoom por scroll ancorado sem descentralizar e exibe banner para ativar GPS quando bloqueado',
      (tester) async {
        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final repo = AppRepository(db);
        addTearDown(() async => db.close());

        MBTilesService.setMockInstance(
          MBTilesService.custom(backend: MBTilesWeb()),
        );
        TileCacheService.instance.backend = _NullTiles();

        var allowGps = false;
        GeolocationHelper.locationOverride = () async {
          if (!allowGps) {
            return const GeolocationResult(
              status: GeolocationStatus.permissionDenied,
            );
          }
          return const GeolocationResult(
            status: GeolocationStatus.success,
            coordinates: (latitude: -23.5505, longitude: -46.6333),
          );
        };

        final adapter = _NoopMapAdapter();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              repositoryProvider.overrideWithValue(repo),
            ],
            child: MaterialApp(
              home: ContactsMapScreen(
                mapEngineAdapter: adapter,
                initialEnginePreference: MapEnginePreference.rasterFallback,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        // Quando GPS falha/bloqueado no startup sem cache, mostra banner acionável
        expect(
          find.byKey(const Key('banner_map_gps_activation')),
          findsOneWidget,
        );
        expect(find.text('Z: 15'), findsOneWidget);

        // Concede GPS e clica no botão do banner -> centraliza na posição real e remove banner
        allowGps = true;
        await tester.tap(find.byKey(const Key('btn_activate_map_gps_banner')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('banner_map_gps_activation')),
          findsNothing,
        );
        expect(adapter.moves.last.latitude, closeTo(-23.5505, 0.001));
        expect(adapter.moves.last.longitude, closeTo(-46.6333, 0.001));

        // Dispara scroll do mouse no centro do mapa: deve ampliar sem derivar lat/lng para outra direção
        final mapCenter = tester.getCenter(find.byType(InteractiveViewer));
        final testPointer = TestPointer(1, PointerDeviceKind.mouse);
        await tester.sendEventToBinding(testPointer.hover(mapCenter));
        await tester.sendEventToBinding(
          testPointer.scroll(const Offset(0, -140)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Z: 16'), findsOneWidget);
        final iv = tester.widget<InteractiveViewer>(
          find.byType(InteractiveViewer),
        );
        final matrix = iv.transformationController!.value;
        // Não deve ter saltado desproporcionalmente após zoom no centro
        expect(iv.trackpadScrollCausesScale, isFalse);
        expect(matrix.getMaxScaleOnAxis(), inInclusiveRange(0.7, 1.32));

        // Zoom fora do centro (cursor deslocado) + gesto PointerScaleEvent de trackpad
        final offCenter = mapCenter + const Offset(110, -70);
        final translationBeforeOffCenter = Offset(
          matrix.storage[12],
          matrix.storage[13],
        );
        await tester.pump(const Duration(milliseconds: 140));
        await tester.sendEventToBinding(testPointer.hover(offCenter));
        await tester.sendEventToBinding(
          testPointer.scroll(const Offset(0, -140)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Z: 17'), findsOneWidget);
        final matrixAfterOffCenter = iv.transformationController!.value;
        final translationAfterOffCenter = Offset(
          matrixAfterOffCenter.storage[12],
          matrixAfterOffCenter.storage[13],
        );
        expect(
          (translationAfterOffCenter - translationBeforeOffCenter).distance,
          lessThan(400.0),
          reason: 'Zoom ancorado no cursor não pode arremessar o mapa para outra direção',
        );

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
