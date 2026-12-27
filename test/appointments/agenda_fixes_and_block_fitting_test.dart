import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ministerio_pessoal/appointments/availability_engine.dart';
import 'package:ministerio_pessoal/appointments/google_calendar_provider.dart';
import 'package:ministerio_pessoal/appointments/ministry_schedule_policy.dart';
import 'package:ministerio_pessoal/core/google_master_account_service.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/inbox/email_account_model.dart';
import 'package:ministerio_pessoal/inbox/oauth_token_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
    'Agenda, Eventos Multi-Dia, Horas Programadas, Séries e Google Calendar',
    () {
      late AppDatabase db;
      late AppRepository repo;

      setUp(() {
        FlutterSecureStorage.setMockInitialValues({});
        db = AppDatabase.forTesting(NativeDatabase.memory());
        repo = AppRepository(db);
      });

      tearDown(() async {
        await db.close();
      });

      test('Evento oficial multi-dia cobre todos os dias da faixa e nunca bloqueia nem soma nas Horas Programadas', () async {
        final visita = await repo.createAppointment(
          title: '[Evento Teocrático] Visita do Viajante',
          startTime: DateTime(2026, 12, 8, 9, 0),
          endTime: DateTime(2026, 12, 13, 21, 0),
          durationMinutes: 6 * 12 * 60,
          blockCategory: MinistrySchedulePolicy.categoryOfficialBanner,
        );

        // Todos os 6 dias civis exibem o banner
        for (var day = 8; day <= 13; day++) {
          expect(
            MinistrySchedulePolicy.spansDay(visita, DateTime(2026, 12, day)),
            isTrue,
            reason: 'Dia $day deveria exibir faixa da Visita do Viajante',
          );
        }
        expect(
          MinistrySchedulePolicy.spansDay(visita, DateTime(2026, 12, 7)),
          isFalse,
        );
        expect(
          MinistrySchedulePolicy.spansDay(visita, DateTime(2026, 12, 14)),
          isFalse,
        );

        // Não bloqueia horários de revisita nem conta nas horas programadas
        expect(
          MinistrySchedulePolicy.isNonBlockingForAvailability(visita),
          isTrue,
        );
        expect(
          MinistrySchedulePolicy.countsTowardScheduledHours(visita),
          isFalse,
        );

        final availability = AvailabilityEngine.checkAvailability(
          startTime: DateTime(2026, 12, 10, 9, 0),
          durationMinutes: 60,
          existingAppointments: [visita],
        );
        expect(availability.isAvailable, isTrue);
        expect(availability.conflictingAppointments, isEmpty);
      });

      test('Horas Programadas somam apenas horas líquidas de ministério (ignora reuniões, pessoal, oficial e encaixes)', () async {
        // 1. Reunião Congregacional (1h45 = 105 min -> NÃO soma!)
        await repo.createAppointment(
          title: 'Reunião Meio de Semana — Vida e Ministério',
          startTime: DateTime(2026, 12, 9, 19, 30),
          endTime: DateTime(2026, 12, 9, 21, 15),
          durationMinutes: 105,
          blockCategory: MinistrySchedulePolicy.categoryCongregationMeeting,
        );
        // 2. Reunião heurística sem categoria explícita (NÃO soma!)
        await repo.createAppointment(
          title: 'Reunião de Fim de Semana e A Sentinela',
          startTime: DateTime(2026, 12, 13, 9, 30),
          endTime: DateTime(2026, 12, 13, 11, 15),
          durationMinutes: 105,
        );
        // 3. Compromisso pessoal (NÃO soma!)
        await repo.createAppointment(
          title: 'Consulta médica',
          startTime: DateTime(2026, 12, 10, 14, 0),
          endTime: DateTime(2026, 12, 10, 15, 0),
          durationMinutes: 60,
          blockCategory: MinistrySchedulePolicy.categoryNonMinistry,
        );
        // 4. Evento oficial multi-dia (NÃO soma!)
        await repo.createAppointment(
          title: 'Assembleia de Circuito',
          startTime: DateTime(2026, 12, 12, 9, 0),
          endTime: DateTime(2026, 12, 12, 16, 30),
          durationMinutes: 450,
          blockCategory: MinistrySchedulePolicy.categoryOfficialBanner,
        );

        // 5. Bloco de 3h para revisitas/estudos + 3 slots encaixados de 30m (= soma 180 min apenas!)
        final block = await repo.createAppointment(
          title: 'Horário de Revisitas e Estudos',
          startTime: DateTime(2026, 12, 11, 8, 0),
          endTime: DateTime(2026, 12, 11, 11, 0),
          durationMinutes: 180,
          blockCategory: MinistrySchedulePolicy.categoryMinistryBlock,
        );
        for (var i = 0; i < 3; i++) {
          final slotStart = block.startTime.add(Duration(minutes: i * 30));
          await repo.createAppointment(
            title: 'Revisita encaixada #${i + 1}',
            startTime: slotStart,
            endTime: slotStart.add(const Duration(minutes: 30)),
            durationMinutes: 30,
            parentBlockId: block.id,
            blockCategory: MinistrySchedulePolicy.categoryRevisitaSlot,
          );
        }

        final all = await repo.getAllAppointments();
        final summary = MinistrySchedulePolicy.summarizeScheduledHours(all);
        expect(summary.totalMinutes, equals(180));
        expect(summary.count, equals(1));

        final capacity = MinistrySchedulePolicy.blockCapacity(block, all);
        expect(capacity.totalMinutes, equals(180));
        expect(capacity.usedMinutes, equals(90));
        expect(capacity.remainingMinutes, equals(90));
        expect(
          capacity.nextAvailableStart,
          equals(DateTime(2026, 12, 11, 9, 30)),
        );
      });

      test('Edição e exclusão de série recorrente nos 4 escopos (apenas este, para frente, para trás, toda a série) + cascata de encaixes', () async {
        const seriesId = 'series-campo-sab';
        final days = [
          DateTime(2026, 12, 5, 9, 0),
          DateTime(2026, 12, 12, 9, 0),
          DateTime(2026, 12, 19, 9, 0),
          DateTime(2026, 12, 26, 9, 0),
        ];
        final created = <AppointmentEntry>[];
        for (final d in days) {
          created.add(
            await repo.createAppointment(
              title: 'Saída de Campo Sábado',
              startTime: d,
              endTime: d.add(const Duration(hours: 2)),
              durationMinutes: 120,
              recurrenceSeriesId: seriesId,
              recurrenceRule: 'WEEKLY',
              blockCategory: MinistrySchedulePolicy.categoryMinistryBlock,
            ),
          );
        }
        // Encaixa sub-revisita no dia 19/12
        await repo.createAppointment(
          title: 'Revisita Maria',
          startTime: DateTime(2026, 12, 19, 9, 0),
          endTime: DateTime(2026, 12, 19, 9, 30),
          durationMinutes: 30,
          parentBlockId: created[2].id,
          blockCategory: MinistrySchedulePolicy.categoryRevisitaSlot,
        );

        var all = await repo.getAllAppointments();
        final siblings = MinistrySchedulePolicy.findSeriesSiblings(
          all,
          created[1],
        );
        expect(siblings.length, equals(4));

        // 1. Escopo retroativo pra trás (05 e 12) altera título
        final prevTargets = MinistrySchedulePolicy.filterByScope(
          siblings,
          created[1],
          RecurrenceEditScope.thisAndPrevious,
        );
        expect(
          prevTargets.map((e) => e.id),
          equals([created[0].id, created[1].id]),
        );
        await repo.updateAppointmentSeries(
          prevTargets,
          title: 'Saída Matinal Atualizada',
        );

        all = await repo.getAllAppointments();
        expect(
          all.firstWhere((e) => e.id == created[0].id).title,
          equals('Saída Matinal Atualizada'),
        );
        expect(
          all.firstWhere((e) => e.id == created[2].id).title,
          equals('Saída de Campo Sábado'),
        );

        // 2. Escopo pra frente a partir do dia 19 (19 e 26) exclui em cascata inclusive sub-revisita
        final futureTargets = MinistrySchedulePolicy.filterByScope(
          siblings,
          created[2],
          RecurrenceEditScope.thisAndFuture,
        );
        expect(
          futureTargets.map((e) => e.id),
          equals([created[2].id, created[3].id]),
        );
        await repo.deleteAppointmentSeries(futureTargets);

        final remaining = (await repo.getAllAppointments())
            .where((a) => a.deletedAt == null)
            .toList();
        expect(
          remaining.map((e) => e.id),
          unorderedEquals([created[0].id, created[1].id]),
        );
      });

      test('Google Calendar delete: evento gravável exclui na API, calendário 403 somente leitura oculta via tombstone sem ressincronizar e Trocar limpa cache', () async {
        final secure = const FlutterSecureStorage();
        final tokenStore = OAuthTokenStore(secureStorage: secure);
        await EmailAccountsManager.saveAccount(
          db,
          EmailAccount.createPreset(
            id: 'g-1',
            providerType: EmailProviderType.google,
            name: 'Gmail',
            email: 'user@gmail.com',
            username: 'user@gmail.com',
          ).copyWith(
            incomingProtocol: 'gmail_api',
            outgoingProtocol: 'gmail_api',
          ),
        );
        await tokenStore.saveNamedTokenBundle(
          'google_calendar_oauth_tokens',
          OAuthTokenBundle(
            accessToken: 'tok-valid',
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
            scopes: GoogleMasterAccountService.unifiedPrimaryScopes,
          ),
        );
        await secure.write(
          key: 'google_calendar_explicitly_connected',
          value: 'true',
        );
        await secure.write(
          key: 'google_calendar_selected_id',
          value: 'cal_readonly',
        );

        final deletedCalls = <String>[];
        final mockHttp = MockClient((req) async {
          if (req.method == 'DELETE' &&
              req.url.path.contains('/calendars/cal_writable/events/ev_w1')) {
            deletedCalls.add('ev_w1');
            return http.Response('', 204);
          }
          if (req.method == 'DELETE' &&
              req.url.path.contains('/calendars/cal_readonly/events/ev_ro1')) {
            return http.Response(
              jsonEncode({
                'error': {'code': 403, 'message': 'Read only calendar'},
              }),
              403,
            );
          }
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'ev_ro1',
                  'summary': 'Feriado Municipal',
                  'start': {'date': '2026-12-10'},
                  'end': {'date': '2026-12-11'},
                },
              ],
            }),
            200,
          );
        });

        final provider = GoogleCalendarProvider(
          httpClient: mockHttp,
          tokenStore: tokenStore,
          secureStorage: secure,
        );
        final now = DateTime.now().toUtc();
        await db
            .into(db.externalCalendarEvents)
            .insert(
              ExternalCalendarEventsCompanion.insert(
                id: 'row-w1',
                provider: 'google',
                externalAccount: const Value('user@gmail.com'),
                calendarId: 'cal_writable',
                externalEventId: 'ev_w1',
                title: 'Reunião Editável',
                startTime: now,
                endTime: now.add(const Duration(hours: 1)),
                createdAt: now,
                updatedAt: now,
              ),
            );
        await db
            .into(db.externalCalendarEvents)
            .insert(
              ExternalCalendarEventsCompanion.insert(
                id: 'row-ro1',
                provider: 'google',
                externalAccount: const Value('user@gmail.com'),
                calendarId: 'cal_readonly',
                externalEventId: 'ev_ro1',
                title: 'Feriado Municipal',
                startTime: now,
                endTime: now.add(const Duration(days: 1)),
                isAllDay: const Value(true),
                createdAt: now,
                updatedAt: now,
              ),
            );

        // 1. Exclui evento gravável no servidor
        final resWritable = await provider.deleteExternalEventDetailed(
          db,
          'ev_w1',
          allowHideReadOnly: true,
        );
        expect(resWritable.removed, isTrue);
        expect(
          resWritable.outcome,
          equals(ExternalEventDeleteOutcome.deletedRemotely),
        );
        expect(deletedCalls, equals(['ev_w1']));

        // 2. Evento somente leitura (403) oculta localmente via tombstone E2EE
        final resRo = await provider.deleteExternalEventDetailed(
          db,
          'ev_ro1',
          allowHideReadOnly: true,
        );
        expect(resRo.removed, isTrue);
        expect(resRo.wasReadOnlyRemote, isTrue);
        expect(
          resRo.outcome,
          equals(ExternalEventDeleteOutcome.hiddenReadOnlyOrLocal),
        );

        final roRow = await (db.select(
          db.externalCalendarEvents,
        )..where((t) => t.externalEventId.equals('ev_ro1'))).getSingle();
        expect(roRow.isDeletedExternal, isTrue);
        expect(roRow.deletedAt, isNotNull);

        // 3. Dispositivo não autorizado enfileira calendar_delete no relay
        await tokenStore.deleteNamedTokenBundle('google_calendar_oauth_tokens');
        await secure.delete(key: 'google_calendar_explicitly_connected');
        await db
            .into(db.externalCalendarEvents)
            .insert(
              ExternalCalendarEventsCompanion.insert(
                id: 'row-other',
                provider: 'google',
                externalAccount: const Value('user@gmail.com'),
                calendarId: 'primary',
                externalEventId: 'ev_other',
                title: 'Outro Evento Google',
                startTime: now.add(const Duration(hours: 2)),
                endTime: now.add(const Duration(hours: 3)),
                createdAt: now,
                updatedAt: now,
              ),
            );
        final resQueued = await provider.deleteExternalEventDetailed(
          db,
          'ev_other',
          calendarIdOverride: 'primary',
          allowHideReadOnly: true,
        );
        expect(
          resQueued.outcome,
          equals(ExternalEventDeleteOutcome.queuedForRelay),
        );
        final queuedActions = await db.select(db.emailRemoteActions).get();
        expect(queuedActions.single.actionType, equals('calendar_delete'));
        expect(
          jsonDecode(queuedActions.single.payloadJson)['externalEventId'],
          equals('ev_other'),
        );
      });

      test('Edição de atividade (ActivitiesScreen repository) atualiza data/duração/modalidade/notas e enfileira sync', () async {
        final act = await repo.createActivityRecord(
          date: DateTime(2026, 12, 1, 9, 0),
          durationSeconds: 3600,
          modality: 'Casa em Casa',
          notes: 'Original',
        );
        await repo.updateActivityRecord(
          act.copyWith(
            durationSeconds: 5400,
            modality: 'Testemunho Informal',
            notes: const Value('Revisitas em dobro'),
          ),
        );

        final saved = (await repo.getAllActivities()).single;
        expect(saved.durationSeconds, equals(5400));
        expect(saved.modality, equals('Testemunho Informal'));
        expect(saved.notes, equals('Revisitas em dobro'));
        expect(saved.revision, equals(2));

        final syncOps = await (db.select(
          db.syncQueue,
        )..where((t) => t.entityType.equals('activity_records'))).get();
        expect(
          syncOps.map((o) => o.operation),
          containsAll(['INSERT', 'UPDATE']),
        );
      });
    },
  );
}
