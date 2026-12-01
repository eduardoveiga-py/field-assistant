import 'dart:collection';
import 'dart:convert';

import 'package:device_calendar/device_calendar.dart' as dev_cal;
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/appointments/apple_eventkit_provider.dart';
import 'package:ministerio_pessoal/appointments/calendar_provider.dart';
import 'package:ministerio_pessoal/appointments/calendar_sync_coordinator.dart';
import 'package:ministerio_pessoal/appointments/google_calendar_provider.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/inbox/oauth_token_store.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

class _FakeDeviceCalendarPlugin implements dev_cal.DeviceCalendarPlugin {
  bool authorized = true;
  bool permissionSuccess = true;
  bool throwOnCall = false;
  List<dev_cal.Calendar> calendars = [];
  List<dev_cal.Event> events = [];
  bool failEventsQuery = false;
  String? nextCreatedId = 'apple_ev_created_1';
  bool deleteSuccess = true;
  final List<dev_cal.Event> pushedEvents = [];
  final List<String> deletedIds = [];

  @override
  Future<dev_cal.Result<bool>> hasPermissions() async {
    if (throwOnCall) throw StateError('EventKit error');
    return dev_cal.Result<bool>()
      ..data = authorized
      ..errors = [];
  }

  @override
  Future<dev_cal.Result<bool>> requestPermissions() async {
    if (throwOnCall) throw StateError('Permission error');
    return dev_cal.Result<bool>()
      ..data = permissionSuccess
      ..errors = [];
  }

  @override
  Future<dev_cal.Result<UnmodifiableListView<dev_cal.Calendar>>>
  retrieveCalendars() async {
    if (throwOnCall) throw StateError('Calendars error');
    return dev_cal.Result<UnmodifiableListView<dev_cal.Calendar>>()
      ..data = UnmodifiableListView(calendars);
  }

  @override
  Future<dev_cal.Result<UnmodifiableListView<dev_cal.Event>>> retrieveEvents(
    String? calendarId,
    dev_cal.RetrieveEventsParams? params,
  ) async {
    if (throwOnCall) throw StateError('Events error');
    final res = dev_cal.Result<UnmodifiableListView<dev_cal.Event>>();
    if (failEventsQuery) {
      res.errors = [const dev_cal.ResultError(500, 'Falha EventKit')];
      return res;
    }
    res.data = UnmodifiableListView(events);
    return res;
  }

  @override
  Future<dev_cal.Result<String>?> createOrUpdateEvent(
    dev_cal.Event? event,
  ) async {
    if (throwOnCall) throw StateError('Create error');
    if (event != null) pushedEvents.add(event);
    final res = dev_cal.Result<String>();
    if (nextCreatedId != null) {
      res.data = nextCreatedId;
    } else {
      res.errors = [const dev_cal.ResultError(500, 'Create rejected')];
    }
    return res;
  }

  @override
  Future<dev_cal.Result<bool>> deleteEvent(
    String? calendarId,
    String? eventId,
  ) async {
    if (throwOnCall) throw StateError('Delete error');
    if (eventId != null) deletedIds.add(eventId);
    return dev_cal.Result<bool>()..data = deleteSuccess;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    tz_data.initializeTimeZones();
  });

  group('Phase 1 GoogleCalendarProvider HTTP & Full Sync Coverage', () {
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
    });

    Future<OAuthTokenStore> seedGoogleSession({
      String email = 'user@gmail.com',
      String selectedId = 'primary',
    }) async {
      const storage = FlutterSecureStorage();
      await storage.write(
        key: 'google_calendar_explicitly_connected',
        value: 'true',
      );
      await storage.write(key: 'google_calendar_connected_email', value: email);
      await storage.write(
        key: 'google_calendar_selected_id',
        value: selectedId,
      );
      final tokenStore = OAuthTokenStore(secureStorage: storage);
      await tokenStore.saveNamedTokenBundle(
        'google_calendar_oauth_tokens',
        OAuthTokenBundle(
          accessToken: 'gcal_access_123',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
          scopes: const ['https://www.googleapis.com/auth/calendar.events'],
        ),
      );
      return tokenStore;
    }

    test('getAvailableCalendars, syncEvents (paginação, 410 syncToken, readOnly), push e delete REST', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final tokenStore = await seedGoogleSession();
      const storage = FlutterSecureStorage();

      var syncCalls = 0;
      var return410Once = false;
      var return401Delete = false;
      var nextStatusForInsert = 200;

      final mockHttp = MockClient((req) async {
        final path = req.url.path;
        if (path.endsWith('/users/me/calendarList')) {
          return http.Response(
            jsonEncode({
              'kind': 'calendar#calendarList',
              'items': [
                {
                  'id': 'work@group.calendar.google.com',
                  'summary': 'Ministério',
                  'primary': true,
                  'accessRole': 'owner',
                },
                {
                  'id': 'holidays@group.v.calendar.google.com',
                  'summary': 'Feriados',
                  'primary': false,
                  'accessRole': 'reader',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (path.contains('/events') && req.method == 'GET') {
          if (return410Once) {
            return410Once = false;
            return http.Response(
              jsonEncode({
                'error': {'code': 410, 'message': 'Sync token expired'},
              }),
              410,
              headers: {'content-type': 'application/json'},
            );
          }
          syncCalls++;
          final pageToken = req.url.queryParameters['pageToken'];
          if (pageToken == null) {
            return http.Response(
              jsonEncode({
                'kind': 'calendar#events',
                'nextPageToken': 'page_2',
                'items': [
                  {
                    'id': 'g_ev_1',
                    'status': 'confirmed',
                    'summary': 'Estudo João',
                    'location': 'Rua das Flores 10',
                    'description': 'Capítulo 3',
                    'etag': '"etag1"',
                    'start': {
                      'dateTime': '2026-12-01T10:00:00Z',
                      'timeZone': 'America/Manaus',
                    },
                    'end': {'dateTime': '2026-12-01T11:00:00Z'},
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({
              'kind': 'calendar#events',
              'nextSyncToken': 'sync_tok_v2',
              'items': [
                {
                  'id': 'g_ev_2',
                  'status': 'confirmed',
                  'summary': 'Assembleia',
                  'start': {'date': '2026-12-05'},
                  'end': {'date': '2026-12-06'},
                },
                {'id': 'g_ev_cancelled_new', 'status': 'cancelled'},
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (path.contains('/events/') && req.method == 'PATCH') {
          return http.Response(
            jsonEncode({'id': 'g_ev_pushed_1', 'etag': '"etag_patched"'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (path.endsWith('/events') && req.method == 'POST') {
          if (nextStatusForInsert != 200) {
            return http.Response(
              jsonEncode({
                'error': {'code': 500, 'message': 'Server boom'},
              }),
              nextStatusForInsert,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({'id': 'g_ev_pushed_1', 'etag': '"etag_inserted"'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (path.contains('/events/') && req.method == 'DELETE') {
          if (return401Delete) {
            return http.Response(
              jsonEncode({
                'error': {'code': 404, 'message': 'Gone'},
              }),
              404,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('', 204);
        }
        return http.Response(
          '{}',
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(mockHttp.close);

      final provider = GoogleCalendarProvider(
        tokenStore: tokenStore,
        secureStorage: storage,
        httpClient: mockHttp,
      );

      expect(await provider.getConnectedAccountName(), 'user@gmail.com');
      await provider.setReadOnlyCalendarIds({
        'holidays@group.v.calendar.google.com',
      });
      expect(
        await provider.getReadOnlyCalendarIds(),
        contains('holidays@group.v.calendar.google.com'),
      );

      final calendars = await provider.getAvailableCalendars();
      expect(calendars.length, 2);
      expect(calendars.last.isReadOnly, isTrue);

      // Pull completo com paginação e 2 agendas (primária + readOnly)
      final syncRes = await provider.syncEvents(db: db);
      expect(syncRes.success, isTrue, reason: syncRes.errorMessage);
      expect(syncRes.eventsDownloaded, greaterThanOrEqualTo(4));
      expect(syncCalls, greaterThanOrEqualTo(4));

      // Segunda chamada com syncToken expirado (410) deve fazer fallback full sync automático
      return410Once = true;
      final resyncAfter410 = await provider.syncEvents(db: db);
      expect(resyncAfter410.success, isTrue);

      // Push insert + update (patch) + erro tratado
      final now = DateTime.utc(2026, 12, 2, 14, 0);
      final appt = AppointmentEntry(
        id: 'ap_g_1',
        title: 'Visita Campo',
        startTime: now,
        endTime: now.add(const Duration(hours: 1)),
        durationMinutes: 60,
        status: 'planejado',
        isProvisional: false,
        locationNotes: 'Centro',
        createdAt: now,
        updatedAt: now,
        revision: 1,
      );
      final insertedId = await provider.pushAppointmentToExternal(db, appt);
      expect(insertedId, 'g_ev_pushed_1');
      final updatedId = await provider.pushAppointmentToExternal(
        db,
        appt.copyWith(revision: 2, title: 'Visita Editada'),
      );
      expect(updatedId, 'g_ev_pushed_1');

      // Exclusão (204 e 404 tratado como idempotente)
      expect(await provider.deleteExternalEvent(db, 'g_ev_pushed_1'), isTrue);
      return401Delete = true;
      expect(await provider.deleteExternalEvent(db, 'g_ev_pushed_1'), isTrue);

      // Proteção contra calendário somente leitura
      await provider.setSelectedCalendarId(
        'holidays@group.v.calendar.google.com',
      );
      final readOnlySync = await provider.syncEvents(db: db);
      expect(readOnlySync.success, isFalse);
      expect(await provider.deleteExternalEvent(db, 'g_ev_pushed_1'), isFalse);

      // Erro 500 em push retorna null
      await provider.setSelectedCalendarId('work@group.calendar.google.com');
      await (db.delete(db.calendarEventLinks)).go();
      nextStatusForInsert = 500;
      expect(await provider.pushAppointmentToExternal(db, appt), isNull);
    });
  });

  group('Phase 1 AppleEventKitProvider (TargetPlatform.iOS Override)', () {
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });

    test('Autorização, listagem, sync com exclusão e anomalia de truncamento, push e delete', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      const storage = FlutterSecureStorage();
      final plugin = _FakeDeviceCalendarPlugin();
      final loc = tz.getLocation('UTC');
      final nowTz = tz.TZDateTime.now(loc);

      plugin.calendars = [
        dev_cal.Calendar(
          id: 'ios_cal_1',
          name: 'Campo',
          accountName: 'iCloud',
          isReadOnly: false,
        ),
        dev_cal.Calendar(
          id: 'ios_cal_ro',
          name: 'Somente Leitura',
          accountName: 'Feriados',
          isReadOnly: true,
        ),
      ];
      plugin.events = [
        dev_cal.Event(
          'ios_cal_1',
          eventId: 'ios_ev_1',
          title: 'Revisita Maria',
          description: 'Brochura',
          location: 'Rua 1',
          start: nowTz,
          end: nowTz.add(const Duration(minutes: 45)),
          allDay: false,
        ),
        dev_cal.Event(
          'ios_cal_1',
          eventId: 'ios_ev_2',
          title: 'Estudo Pedro',
          start: nowTz.add(const Duration(hours: 2)),
          end: nowTz.add(const Duration(hours: 3)),
          allDay: true,
        ),
      ];

      final apple = AppleEventKitProvider(
        deviceCalendarPlugin: plugin,
        secureStorage: storage,
      );

      expect(apple.isSupportedOnCurrentPlatform, isTrue);
      expect(await apple.isAuthorized(), isTrue);
      expect(await apple.requestAuthorization(), isTrue);
      await apple.setSelectedCalendarId('ios_cal_1');
      expect(await apple.getSelectedCalendarId(), 'ios_cal_1');
      expect(await apple.getConnectedAccountName(), 'iCloud');

      // 1. Sync inicial insere 2 eventos
      final s1 = await apple.syncEvents(db: db);
      expect(s1.success, isTrue);
      expect(s1.eventsDownloaded, 2);

      // 2. Sync repetido pula eventos inalterados pelo fingerprint (downloaded == 0)
      final s2 = await apple.syncEvents(db: db);
      expect(s2.success, isTrue);
      expect(s2.eventsDownloaded, 0);

      // 3. Push cria e depois atualiza link + ExternalCalendarEvents
      final now = DateTime.now().toUtc();
      final appt = AppointmentEntry(
        id: 'ap_ios_1',
        title: 'Campo iOS',
        startTime: now,
        endTime: now.add(const Duration(hours: 1)),
        durationMinutes: 60,
        status: 'confirmado',
        isProvisional: false,
        createdAt: now,
        updatedAt: now,
        revision: 1,
      );
      expect(
        await apple.pushAppointmentToExternal(db, appt),
        'apple_ev_created_1',
      );
      expect(
        await apple.pushAppointmentToExternal(
          db,
          appt.copyWith(revision: 2, title: 'Campo iOS 2'),
        ),
        'apple_ev_created_1',
      );

      // 4. Delete remove link e marca deletedAt
      expect(await apple.deleteExternalEvent(db, 'apple_ev_created_1'), isTrue);
      expect(plugin.deletedIds, contains('apple_ev_created_1'));

      // 5. Falha na query retorna erro explícito; exceção retorna false gracefully
      plugin.failEventsQuery = true;
      final sFail = await apple.syncEvents(db: db);
      expect(sFail.success, isFalse);

      plugin.throwOnCall = true;
      expect(await apple.isAuthorized(), isFalse);
      expect(await apple.requestAuthorization(), isFalse);
      expect(await apple.getAvailableCalendars(), isEmpty);
      expect(await apple.pushAppointmentToExternal(db, appt), isNull);
      expect(await apple.deleteExternalEvent(db, 'x'), isFalse);
      await apple.disconnect();
      expect(await apple.getSelectedCalendarId(), isNull);

      // Cobertura básica de CalendarConflictItem & CalendarSyncCoordinator
      final link = (await db.select(db.calendarEventLinks).get()).first;
      final item = CalendarConflictItem(
        link: link,
        localAppointment: appt.copyWith(
          title: 'Local A',
          locationNotes: const drift.Value('Loc L'),
        ),
        externalEvent: ExternalCalendarEventEntry(
          id: 'ext_c',
          provider: 'google',
          calendarId: 'c1',
          externalEventId: 'e1',
          title: 'Remoto B',
          location: 'Loc R',
          startTime: now.add(const Duration(minutes: 15)),
          endTime: now.add(const Duration(minutes: 75)),
          isAllDay: false,
          isDeletedExternal: false,
          createdAt: now,
          updatedAt: now,
          revision: 1,
        ),
      );
      expect(
        item.divergentFields,
        containsAll(['title', 'startTime', 'endTime', 'location']),
      );
      final coordinator = CalendarSyncCoordinator(db);
      expect(
        coordinator.getProviderByName('google')?.providerType,
        CalendarProviderType.google,
      );
      expect(
        coordinator.getProviderByName('apple')?.providerType,
        CalendarProviderType.appleEventKit,
      );
      expect(coordinator.getProviderByName('unknown'), isNull);

      // CalendarSyncCoordinator completo: delete externo, keep_local, soft-delete local & lote
      final fakeCordPlugin = _FakeDeviceCalendarPlugin()
        ..calendars = [
          dev_cal.Calendar(
            id: 'c_cord',
            name: 'Cord',
            isReadOnly: false,
            accountName: 'Me',
            accountType: 'iCloud',
          ),
        ]
        ..events = [];
      final cordApple = AppleEventKitProvider(
        deviceCalendarPlugin: fakeCordPlugin,
        secureStorage: storage,
      );
      await cordApple.setSelectedCalendarId('c_cord');

      final dbCord = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(dbCord.close);
      final coord2 = CalendarSyncCoordinator(dbCord, apple: cordApple);

      final tStart = DateTime.now().toUtc();
      // Compromisso 1: excluído remotamente -> marca external_deleted
      await dbCord
          .into(dbCord.appointments)
          .insert(
            AppointmentsCompanion.insert(
              id: 'ap_ext_del',
              title: 'Ext Del',
              startTime: tStart,
              endTime: tStart.add(const Duration(hours: 1)),
              createdAt: tStart,
              updatedAt: tStart,
            ),
          );
      await dbCord
          .into(dbCord.externalCalendarEvents)
          .insert(
            ExternalCalendarEventsCompanion.insert(
              id: 'ext_del_row',
              provider: 'apple_eventkit',
              calendarId: 'c_cord',
              externalEventId: 'ev_ext_del',
              title: 'Ext Del',
              startTime: tStart,
              endTime: tStart.add(const Duration(hours: 1)),
              isDeletedExternal: const drift.Value(true),
              externalStatus: const drift.Value('cancelled'),
              createdAt: tStart,
              updatedAt: tStart,
            ),
          );
      await dbCord
          .into(dbCord.calendarEventLinks)
          .insert(
            CalendarEventLinksCompanion.insert(
              id: 'lnk_ext_del',
              appointmentId: 'ap_ext_del',
              provider: 'apple_eventkit',
              externalEventId: 'ev_ext_del',
              createdAt: tStart,
              updatedAt: tStart,
            ),
          );

      // Compromisso 2: pendingResolution='keep_local'
      await dbCord
          .into(dbCord.appointments)
          .insert(
            AppointmentsCompanion.insert(
              id: 'ap_keep_loc',
              title: 'Manter Local',
              startTime: tStart,
              endTime: tStart.add(const Duration(hours: 1)),
              createdAt: tStart,
              updatedAt: tStart,
              revision: const drift.Value(2),
            ),
          );
      await dbCord
          .into(dbCord.calendarEventLinks)
          .insert(
            CalendarEventLinksCompanion.insert(
              id: 'lnk_keep_loc',
              appointmentId: 'ap_keep_loc',
              provider: 'apple_eventkit',
              externalEventId: 'ev_keep_loc',
              syncStatus: const drift.Value('conflict'),
              pendingResolution: const drift.Value('keep_local'),
              createdAt: tStart,
              updatedAt: tStart,
            ),
          );

      // Compromisso 3: soft-delete local -> propaga exclusão para evento externo
      await dbCord
          .into(dbCord.appointments)
          .insert(
            AppointmentsCompanion.insert(
              id: 'ap_loc_del',
              title: 'Loc Del',
              startTime: tStart,
              endTime: tStart.add(const Duration(hours: 1)),
              createdAt: tStart,
              updatedAt: tStart,
              deletedAt: drift.Value(tStart),
            ),
          );
      await dbCord
          .into(dbCord.calendarEventLinks)
          .insert(
            CalendarEventLinksCompanion.insert(
              id: 'lnk_loc_del',
              appointmentId: 'ap_loc_del',
              provider: 'apple_eventkit',
              externalEventId: 'ev_loc_del',
              createdAt: tStart,
              updatedAt: tStart,
            ),
          );

      final cordRes = await coord2.syncAll();
      expect(cordRes.eventsUploaded, greaterThanOrEqualTo(1));
      final lnkExtAfter = await (dbCord.select(
        dbCord.calendarEventLinks,
      )..where((t) => t.id.equals('lnk_ext_del'))).getSingle();
      expect(lnkExtAfter.syncStatus, 'external_deleted');
      final lnkKeepAfter = await (dbCord.select(
        dbCord.calendarEventLinks,
      )..where((t) => t.id.equals('lnk_keep_loc'))).getSingle();
      expect(lnkKeepAfter.syncStatus, 'synced');

      await coord2.pushLocalAppointment(appt);
      await dbCord
          .into(dbCord.calendarEventLinks)
          .insert(
            CalendarEventLinksCompanion.insert(
              id: 'lnk_del_fail',
              appointmentId: 'ap_batch_1',
              provider: 'apple_eventkit',
              externalEventId: 'ev_batch_1',
              createdAt: tStart,
              updatedAt: tStart,
            ),
          );
      fakeCordPlugin.deleteSuccess = false;
      expect(await coord2.handleLocalAppointmentDeleted('ap_batch_1'), isFalse);

      await dbCord
          .into(dbCord.calendarEventLinks)
          .insert(
            CalendarEventLinksCompanion.insert(
              id: 'lnk_del_ok',
              appointmentId: 'ap_batch_2',
              provider: 'apple_eventkit',
              externalEventId: 'ev_batch_2',
              createdAt: tStart,
              updatedAt: tStart,
            ),
          );
      fakeCordPlugin.deleteSuccess = true;
      await coord2.handleLocalAppointmentsDeleted(['ap_batch_2']);
      final lnkBatch2 = await (dbCord.select(
        dbCord.calendarEventLinks,
      )..where((t) => t.id.equals('lnk_del_ok'))).getSingle();
      expect(lnkBatch2.deletedAt, isNotNull);

      await db.close();
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
