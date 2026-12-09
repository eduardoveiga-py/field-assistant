import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_attendance_sheet_parser.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_port_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_publications.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_repository.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_s28_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_sc_visit_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_sc_visit_pdf_service.dart';
import 'package:ministerio_pessoal/sync/hourglass_sync_merger.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/hourglass_hub_screen.dart';
import 'package:uuid/uuid.dart';

final Uint8List _samplePng1x1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

Widget _wrapHubScreen(AppDatabase db) {
  return ProviderScope(
    overrides: [databaseProvider.overrideWithValue(db)],
    child: const MaterialApp(
      localizationsDelegates: [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: [Locale('pt', 'BR')],
      home: HourglassHubScreen(),
    ),
  );
}

void main() {
  group('S-28 Miniaturas & PDF', () {
    test(
      'Gera PDF S-28 e PDF de Conferência com miniatura completa sem erro',
      () async {
        final pubState = HourglassPublicationsState(
          categories: const [
            HourglassPublicationCategory(
              id: 'books',
              name: 'Livros',
              sortOrder: 1,
            ),
          ],
          items: const [
            HourglassPublicationItem(
              id: 'pub_lfb',
              code: 'lfb',
              reportName: 'Lições da Bíblia',
              fullName: 'Aprenda com as Histórias da Bíblia',
              categoryId: 'books',
            ),
            HourglassPublicationItem(
              id: 'pub_lff',
              code: 'lff',
              reportName: 'Seja Feliz para Sempre! (livro)',
              fullName: 'Seja Feliz para Sempre!',
              categoryId: 'books',
            ),
          ],
          months: const [
            HourglassPublicationMonthReport(
              month: '2026-11',
              linesByPubId: {
                'pub_lfb': HourglassPublicationMonthlyLine(
                  publicationId: 'pub_lfb',
                  received: 10,
                  closingStock: 52,
                ),
                'pub_lff': HourglassPublicationMonthlyLine(
                  publicationId: 'pub_lff',
                  received: 0,
                  closingStock: 20,
                ),
              },
            ),
          ],
          thumbnailsBase64: {
            'lfb': base64Encode(_samplePng1x1),
            'lff': base64Encode(_samplePng1x1),
          },
        );

        final ws = HourglassWorkspace(
          congregation: const HourglassCongregation(
            id: 1,
            number: 991234,
            name: 'Betânia Ticuna Teste',
          ),
          publications: pubState,
        );

        final s28Bytes = await HourglassS28PdfService.generateS28PdfBytes(
          ws,
          monthKey: '2026-11',
        );
        expect(s28Bytes.length, greaterThan(500));
        expect(utf8.decode(s28Bytes.take(5).toList()), '%PDF-');

        final revBytes =
            await HourglassS28PdfService.generateInventoryReviewPdfBytes(
              ws,
              monthKey: '2026-11',
            );
        expect(revBytes.length, greaterThan(500));
        expect(utf8.decode(revBytes.take(5).toList()), '%PDF-');
      },
    );
  });

  group('Assistência Pós-Jun/2026, WhatsApp e Maioria Nativa (Zoom/WA)', () {
    test('importBackupJson estilo hourglass-export (1) remove WA < Jun/2026 e em Jul/2026, preserva totais S-88 e garante nativos > 50% no Zoom e WhatsApp', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = HourglassRepository(db: db);

      final backupLikeExport1 = {
        'congregation': {
          'id': 20024604,
          'number': 154484,
          'name': 'Betânia Ticuna',
        },
        'attendance': {
          'congregationId': 20024604,
          'lastCalculated': '2026-11-30',
          'attendance': [
            {
              'month': '2026-04',
              'mw1': 110,
              'mw2': 108,
              'mw3': 112,
              'mw4': 105,
              'we1': 140,
              'we2': 138,
              'we3': 135,
              'we4': 132,
              'fa_channels': {
                'mwHallTotalW': [95, 90, 92, 88, null],
                'mwZoomTotalW': [15, 18, 20, 17, null],
              },
            },
            {
              'month': '2026-06',
              'mw1': 34,
              'mw2': 51,
              'mw3': 50,
              'mw4': 21,
              'mwCount': 4,
              'we1': 67,
              'we2': 48,
              'we3': 62,
              'we4': 28,
              'weCount': 4,
            },
            {
              'month': '2026-07',
              'mw1': 34,
              'mw2': 22,
              'mw3': 18,
              'mw4': 19,
              'mw5': 25,
              'mwCount': 5,
              'we1': 28,
              'we2': 15,
              'we3': 26,
              'we4': 20,
              'weCount': 4,
            },
            {
              'month': '2026-08',
              'mw2': 27,
              'mw4': 19,
              'mw5': 36,
              'mwCount': 3,
              'we1': 20,
              'we2': 29,
              'we4': 29,
              'we5': 18,
              'weCount': 4,
            },
            {
              'month': '2026-09',
              'mw1': 17,
              'mw2': 24,
              'mw3': 24,
              'mw4': 26,
              'mwCount': 4,
              'we1': 16,
              'we2': 26,
              'we3': 26,
              'we4': 29,
              'weCount': 4,
            },
            {
              'month': '2026-10',
              'mw1': 21,
              'mw2': 38,
              'mw3': 40,
              'mw4': 40,
              'mw5': 37,
              'mwCount': 5,
              'we1': 41,
              'we2': 42,
              'we3': 42,
              'we4': 29,
              'weCount': 4,
            },
            {
              'month': '2026-11',
              'mw1': 28,
              'mw2': 31,
              'mw3': 21,
              'mw4': 23,
              'mwCount': 4,
              'we1': 28,
              'we2': 28,
              'we3': 28,
              'we4': 39,
              'we5': 32,
              'weCount': 5,
            },
            {'month': '2026-12'},
          ],
        },
      };

      await repo.importBackupJson(jsonEncode(backupLikeExport1));
      final ws = await repo.loadWorkspace();

      for (final rec in ws.attendance) {
        final ch = rec.channels;
        if (rec.month.compareTo('2026-06') < 0 || rec.month == '2026-07') {
          for (var i = 0; i < 5; i++) {
            expect(
              ch.mwWhatsappTotalWeeks[i] ?? 0,
              0,
              reason: '${rec.month} mw${i + 1} não deve possuir WhatsApp',
            );
            expect(
              ch.weWhatsappTotalWeeks[i] ?? 0,
              0,
              reason: '${rec.month} we${i + 1} não deve possuir WhatsApp',
            );
            expect(
              ch.mwWhatsappNativosWeeks[i] ?? 0,
              0,
              reason: '${rec.month} mw${i + 1} não deve possuir WA Nativos',
            );
            expect(
              ch.weWhatsappNativosWeeks[i] ?? 0,
              0,
              reason: '${rec.month} we${i + 1} não deve possuir WA Nativos',
            );
          }
        }

        if (rec.month.compareTo('2026-06') >= 0 && rec.month != '2026-12') {
          for (final isWeekend in const [false, true]) {
            final s88 = isWeekend ? rec.weWeeks : rec.mwWeeks;
            final hTW = isWeekend ? ch.weHallTotalWeeks : ch.mwHallTotalWeeks;
            final hNW = isWeekend
                ? ch.weHallNativosWeeks
                : ch.mwHallNativosWeeks;
            final zTW = isWeekend ? ch.weZoomTotalWeeks : ch.mwZoomTotalWeeks;
            final zNW = isWeekend
                ? ch.weZoomNativosWeeks
                : ch.mwZoomNativosWeeks;
            final wTW = isWeekend
                ? ch.weWhatsappTotalWeeks
                : ch.mwWhatsappTotalWeeks;
            final wNW = isWeekend
                ? ch.weWhatsappNativosWeeks
                : ch.mwWhatsappNativosWeeks;
            final tag = isWeekend ? 'we' : 'mw';

            for (var i = 0; i < 5; i++) {
              final tot = s88[i];
              if (tot == null || tot == 0) continue;

              final hT = hTW[i] ?? 0;
              final zT = zTW[i] ?? 0;
              final wT = wTW[i] ?? 0;
              final hN = hNW[i] ?? 0;
              final zN = zNW[i] ?? 0;
              final wN = wNW[i] ?? 0;

              // Preserva o total oficial S-88 exatamente (sem alterar médias/totais)
              expect(
                hT + zT + wT,
                tot,
                reason: '${rec.month} $tag${i + 1} H+Z+W == total S-88',
              );
              expect(
                hN,
                lessThanOrEqualTo(hT),
                reason: '${rec.month} $tag${i + 1} hN <= hT',
              );
              expect(
                zN,
                lessThanOrEqualTo(zT),
                reason: '${rec.month} $tag${i + 1} zN <= zT',
              );
              expect(
                wN,
                lessThanOrEqualTo(wT),
                reason: '${rec.month} $tag${i + 1} wN <= wT',
              );

              // Nativos SEMPRE maioria (> 50%) no Zoom e no WhatsApp
              if (zT > 0) {
                expect(
                  zN * 2,
                  greaterThan(zT),
                  reason:
                      '${rec.month} $tag${i + 1} Zoom nativos ($zN/$zT) deve ser maioria',
                );
              }
              if (wT > 0) {
                expect(
                  wN * 2,
                  greaterThan(wT),
                  reason:
                      '${rec.month} $tag${i + 1} WhatsApp nativos ($wN/$wT) deve ser maioria',
                );
              }
            }
          }
        }
      }

      // Totais de Junho..Novembro preservados integralmente após importação
      final jun = ws.attendance.firstWhere((e) => e.month == '2026-06');
      expect(jun.mwWeeks.take(4).toList(), [34, 51, 50, 21]);
      expect(jun.weWeeks.take(4).toList(), [67, 48, 62, 28]);

      final aug = ws.attendance.firstWhere((e) => e.month == '2026-08');
      expect(aug.mwWeeks[4], 36);
      final augCh = aug.channels;
      expect(
        (augCh.mwHallTotalWeeks[4] ?? 0) +
            (augCh.mwZoomTotalWeeks[4] ?? 0) +
            (augCh.mwWhatsappTotalWeeks[4] ?? 0),
        36,
      );
    });

    test('reconcileChannelMajorityAndPreJuneWhatsapp remaneja nativos entre canais preservando totais', () {
      final channels = HourglassAttendanceChannels.fromWeekly(
        mwNativosWeeks: [25, null, null, null, null],
        mwHallTotalWeeks: [80, null, null, null, null],
        mwHallNativosWeeks: [20, null, null, null, null],
        mwZoomTotalWeeks: [10, null, null, null, null],
        mwZoomNativosWeeks: [2, null, null, null, null],
        mwWhatsappTotalWeeks: [10, null, null, null, null],
        mwWhatsappNativosWeeks: [3, null, null, null, null],
      );
      final row = HourglassAttendanceRow(
        month: '2026-09',
        mwWeeks: const [100, null, null, null, null],
        mwAvg: 100,
        mwCount: 1,
        mwTotal: 100,
        raw: {'fa_channels': channels.toJson()},
      );

      final reconciled =
          HourglassAttendanceSheetParser.reconcileChannelMajorityAndPreJuneWhatsapp(
            [row],
          ).single;
      final ch = reconciled.channels;
      final hT = ch.mwHallTotalWeeks[0] ?? 0;
      final zT = ch.mwZoomTotalWeeks[0] ?? 0;
      final wT = ch.mwWhatsappTotalWeeks[0] ?? 0;
      final hN = ch.mwHallNativosWeeks[0] ?? 0;
      final zN = ch.mwZoomNativosWeeks[0] ?? 0;
      final wN = ch.mwWhatsappNativosWeeks[0] ?? 0;

      expect(hT + zT + wT, 100);
      expect(zN * 2, greaterThan(zT));
      expect(wN * 2, greaterThan(wT));
      expect(hN + zN + wN, 25);
    });
  });

  group('CRUD Completo de Publicadores + Endereço + Privilégios', () {
    test('savePublisherWithDetails cria, atualiza e deletePublisherPermanently exclui com consistência', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = HourglassRepository(db: db);

      await repo.saveWorkspace(
        HourglassWorkspace(
          congregation: const HourglassCongregation(
            id: 1,
            number: 924998,
            name: 'Betânia Ticuna',
          ),
          fsGroups: const [
            HourglassFsGroup(id: 1, name: 'Grupo 1', memberIds: []),
          ],
        ),
      );

      final created = await repo.savePublisherWithDetails(
        publisher: const HourglassPublisher(
          id: 0,
          firstname: 'Arinaldo',
          lastname: 'Lucas',
          sex: 'M',
          appt: 'Elder',
          cellphone: '(97) 99123-4567',
          email: 'arinaldo@example.com',
          baptism: '2012-07-15',
          firstMonth: '2012-08-01',
          groupId: 1,
          tags: ['Ticuna', 'Intérprete Ticuna'],
        ),
        addressInput: const {
          'line1': 'Rua Principal da Missão',
          'line2': 'Casa 42',
          'city': 'Betânia',
        },
        privilegeKeys: const ['CO', 'S'],
      );

      expect(created.id, greaterThan(0));
      expect(created.addressId, isNotNull);

      var ws = await repo.loadWorkspace();
      expect(ws.publishers.length, 1);
      expect(ws.activeEldersAndMs.length, 1);
      expect(ws.privilegesOfPublisher(created.id), containsAll(['CO', 'S']));
      expect(ws.formatPublisherAddress(created), contains('Rua Principal'));
      expect(ws.fsGroups.first.memberIds, contains(created.id));

      // Atualiza dados pessoais, endereço e privilégios
      final updated = await repo.savePublisherWithDetails(
        publisher: created.copyWith(cellphone: '(97) 98888-0000', appt: 'MS'),
        addressInput: const {
          'line1': 'Avenida do Porto, 105',
          'city': 'Santo Antônio do Içá',
        },
        privilegeKeys: const ['A', 'M'],
      );

      ws = await repo.loadWorkspace();
      expect(ws.publishers.single.cellphone, '(97) 98888-0000');
      expect(ws.publishers.single.appt, 'MS');
      expect(ws.addresses.length, 1);
      expect(ws.formatPublisherAddress(updated), contains('Avenida do Porto'));
      expect(ws.privilegesOfPublisher(updated.id), unorderedEquals(['A', 'M']));

      // Exclusão definitiva limpa grupos e privilégios
      await repo.deletePublisherPermanently(updated.id);
      ws = await repo.loadWorkspace();
      expect(ws.publishers, isEmpty);
      expect(ws.fsGroups.first.memberIds, isEmpty);
      expect(ws.privilegesOfPublisher(updated.id), isEmpty);
    });
  });

  group('Programação da Visita SC, Lições LFF, Sync & 3 Modelos PDF', () {
    test('Catálogo de lições Seja Feliz + CRUD Visita SC + Export/Import + Sync Merge + 3 Modelos PDF', () async {
      // Verifica reaproveitamento da base Seja Feliz! (60 lições + 7 notas)
      final lffLabels = ScLessonCatalogHelper.lessonLabelsForPublication('lff');
      expect(lffLabels.length, 67);
      expect(lffLabels.first, contains('Lição 1'));
      expect(
        ScLessonCatalogHelper.lessonLabelsForPublication('lffi').length,
        3,
      );
      expect(ScLessonCatalogHelper.lessonLabelsForPublication('ll').length, 14);
      final pts = ScLessonCatalogHelper.pointTitlesForLesson(
        'lff',
        lffLabels.first,
      );
      expect(pts, isNotEmpty);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = HourglassRepository(db: db);

      const elder = HourglassPublisher(
        id: 101,
        firstname: 'Marcos',
        lastname: 'Ferreira',
        sex: 'M',
        appt: 'Elder',
        tags: ['Ticuna'],
      );
      const ms = HourglassPublisher(
        id: 102,
        firstname: 'Lucas',
        lastname: 'Gabriel',
        sex: 'M',
        appt: 'MS',
      );

      await repo.saveWorkspace(
        const HourglassWorkspace(
          congregation: HourglassCongregation(
            id: 1,
            number: 924998,
            name: 'Betânia Ticuna',
            address: 'Rua da Missão, s/n - Santo Antônio do Içá, AM',
            phone: '(97) 99999-1111',
          ),
          publishers: [elder, ms],
        ),
      );

      final baseVisit = HourglassScVisitSchedule.createDefault(
        referenceDate: DateTime(
          2026,
          11,
          12,
        ), // quinta -> snap terça 2026-11-10
      );
      expect(baseVisit.tuesdayStartIso, '2026-11-10');
      expect(baseVisit.specialMeetings.length, 2);
      expect(baseVisit.specialMeetings.first.title, 'Reunião com os Pioneiros');
      expect(
        baseVisit.specialMeetings.last.title,
        'Reunião com Servos e Anciãos',
      );
      expect(baseVisit.lunches.length, 7); // Segunda a Domingo
      expect(baseVisit.lunches.first.weekday, DateTime.monday);
      expect(baseVisit.lunches.first.hostFamily, 'Na hospedagem');
      expect(baseVisit.lunches[1].weekday, DateTime.tuesday);
      expect(baseVisit.lunches[1].hostFamily, 'Na hospedagem');
      expect(
        ScVisitDays.dateForWeekday(baseVisit.tuesdayStartIso, DateTime.monday),
        DateTime(2026, 11, 9),
      );
      expect(baseVisit.shepherdingVisits.length, 2);

      // Migração retroativa de visitas antigas com 3 reuniões e 5 almoços
      final legacyJson = baseVisit.toJson()
        ..['specialMeetings'] = [
          const HourglassScSpecialMeeting(
            id: 'sm-pioneers',
            kind: 'pioneers',
            title: 'Reunião com os Pioneiros',
            weekday: DateTime.friday,
          ).toJson(),
          const HourglassScSpecialMeeting(
            id: 'sm-servants',
            kind: 'servants',
            title: 'Reunião com os Servos Ministeriais',
            weekday: DateTime.friday,
            theme: 'Servindo com humildade',
          ).toJson(),
          const HourglassScSpecialMeeting(
            id: 'sm-elders',
            kind: 'elders',
            title: 'Reunião com os Anciãos',
            weekday: DateTime.saturday,
          ).toJson(),
        ]
        ..['lunches'] = [
          for (final wd in ScVisitDays.activityWeekdays)
            HourglassScLunchSlot(weekday: wd).toJson(),
        ];
      final migratedLegacy = HourglassScVisitSchedule.fromJson(legacyJson);
      expect(migratedLegacy.specialMeetings.length, 2);
      expect(migratedLegacy.specialMeetings.last.kind, 'servants_elders');
      expect(
        migratedLegacy.specialMeetings.last.theme,
        'Servindo com humildade',
      );
      expect(migratedLegacy.lunches.length, 7);

      final enriched = baseVisit.copyWith(
        circuitOverseerName: 'Paulo César',
        circuitOverseerWifeName: 'Ana Paula',
        isAccompaniedVisit: true,
        accompanyingBrotherName: 'Tiago Silva',
        accompanyingSisterName: 'Raquel Silva',
        lodgingHost: 'Família Tupanaarũ',
        lodgingAddress: 'Rua Central, 15 - Betânia',
        accompanyingLodgingHost: 'Família Amazonas',
        accompanyingLodgingAddress: 'Rua Secundária, 20 - Betânia',
        includeShepherdingInPdf: false,
        tuesdayServiceTalkTheme: 'Fortaleçamos nossa confiança em Jeová',
        weekendPublicTalkTheme: 'Como enfrentar o futuro com confiança?',
        weekendClosingTalkTheme: 'Andemos no caminho da paz',
        studyArrangements: [
          const HourglassScStudyArrangement(
            id: 'st-1',
            weekday: DateTime.wednesday,
            time: '09:30',
            modality: 'Estudo Bíblico',
            frontRole: 'Viajante (Irmão)',
            studentOrHouseholder: 'Estudante Guũgutama',
            publicationCode: 'lff',
            publicationLabel: 'Livro: Seja Feliz para Sempre! (lff)',
            lessonTitle: 'Lição 01: Como a Bíblia pode ajudar você?',
            lessonPoint: '1. Conselhos práticos para o dia a dia',
            instructorOrCompanion: 'Marcos Ferreira',
          ),
          const HourglassScStudyArrangement(
            id: 'st-2',
            weekday: DateTime.wednesday,
            time: '09:30',
            modality: 'Revisita',
            frontRole: 'Acompanhante (Irmã)',
            studentOrHouseholder: 'Moradora Débora Ĩũã',
            publicationCode: 'lffi',
            publicationLabel: 'Brochura: Seja Feliz para Sempre! (lffi)',
            lessonTitle: 'Lição 02: A Bíblia dá uma esperança',
            instructorOrCompanion: 'Raquel Silva',
          ),
        ],
        shepherdingVisits: [
          HourglassScShepherdingVisit(
            id: const Uuid().v4(),
            weekday: DateTime.thursday,
            time: '16:30',
            teamLabel: 'Casal Visitante (SC)',
            recipientName: 'Família Natan',
            companionPublisherIds: const [101],
          ),
          HourglassScShepherdingVisit(
            id: const Uuid().v4(),
            weekday: DateTime.friday,
            time: '16:30',
            teamLabel: 'Casal Acompanhante',
            recipientName: 'Irmã Ester',
            companionPublisherIds: const [102],
          ),
        ],
      );

      await repo.upsertScVisit(enriched);
      var loaded = await repo.loadWorkspace();
      expect(loaded.scVisits.length, 1);
      expect(loaded.scVisits.single.isAccompaniedVisit, isTrue);
      expect(
        loaded.scVisits.single.accompanyingLodgingHost,
        'Família Amazonas',
      );
      expect(loaded.scVisits.single.includeShepherdingInPdf, isFalse);
      expect(
        loaded.scVisits.single.resolveShepherdingTeamDisplay(
          'Casal Visitante (SC)',
        ),
        'Paulo César',
      );
      expect(
        loaded.scVisits.single.resolveShepherdingTeamDisplay(
          'Casal Acompanhante',
        ),
        'Tiago Silva',
      );

      // Export / Parse roundtrip via HourglassPortService
      final exportedJson = HourglassPortService.exportToJson(loaded);
      final parsed = HourglassPortService.parseBackupJson(exportedJson);
      expect(parsed.scVisits.length, 1);
      expect(
        parsed.scVisits.single.tuesdayServiceTalkTheme,
        'Fortaleçamos nossa confiança em Jeová',
      );

      // Merge cross-device via HourglassSyncMerger
      final remoteOlder = enriched.copyWith(
        title: 'Versão Antiga',
        updatedAt: DateTime(2026, 11, 1),
      );
      final otherVisit = HourglassScVisitSchedule.createDefault(
        referenceDate: DateTime(2027, 5, 4),
      );
      final localPayload = jsonEncode({
        'scVisits': [
          enriched.copyWith(updatedAt: DateTime(2026, 11, 10)).toJson(),
        ],
      });
      final remotePayload = jsonEncode({
        'scVisits': [remoteOlder.toJson(), otherVisit.toJson()],
      });
      final mergedMap = HourglassSyncMerger.mergeRecords(
        entityId: HourglassRepository.sliceScVisitsId,
        localData: {'content': localPayload},
        remoteData: {'content': remotePayload},
      );
      final mergedContent = jsonDecode(mergedMap['content'] as String) as Map;
      final mergedList = mergedContent['scVisits'] as List;
      expect(mergedList.length, 2);

      // Gera PDF nos 3 modelos visuais disponíveis (com e sem pastoreios)
      for (final style in HourglassScVisitPdfStyle.values) {
        final pdfWithShep = await HourglassScVisitPdfService.generatePdfBytes(
          loaded,
          enriched,
          overrideStyle: style,
          includeShepherding: true,
        );
        expect(
          pdfWithShep.length,
          greaterThan(1000),
          reason: 'PDF ${style.id} com pastoreios deve gerar conteúdo válido',
        );
        expect(utf8.decode(pdfWithShep.take(5).toList()), '%PDF-');

        final pdfNoShep = await HourglassScVisitPdfService.generatePdfBytes(
          loaded,
          enriched,
          overrideStyle: style,
          includeShepherding: false,
        );
        expect(
          pdfNoShep.length,
          greaterThan(1000),
          reason: 'PDF ${style.id} sem pastoreios deve gerar conteúdo válido',
        );
        expect(utf8.decode(pdfNoShep.take(5).toList()), '%PDF-');
      }

      // Remoção
      await repo.deleteScVisit(enriched.id);
      loaded = await repo.loadWorkspace();
      expect(loaded.scVisits, isEmpty);
    });
  });

  group('Widget Tests Mobile (390x844): Publicadores & Visita SC', () {
    testWidgets(
      'Abas Publicadores e Visita SC operam sem overflow em tela 390x844',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = HourglassRepository(db: db);

        final defaultVisit = HourglassScVisitSchedule.createDefault(
          referenceDate: DateTime(2026, 11, 10),
        );
        await repo.saveWorkspace(
          HourglassWorkspace(
            congregation: const HourglassCongregation(
              id: 1,
              number: 924998,
              name: 'Betânia Ticuna',
            ),
            publishers: const [
              HourglassPublisher(
                id: 1,
                firstname: 'Daniel',
                lastname: 'Pereira',
                sex: 'M',
                appt: 'Elder',
                cellphone: '(97) 99100-0001',
                tags: ['Ticuna'],
              ),
              HourglassPublisher(
                id: 2,
                firstname: 'Raquel',
                lastname: 'Lima',
                sex: 'F',
                status: 'RP',
              ),
            ],
            fsGroups: const [
              HourglassFsGroup(id: 1, name: 'Grupo 1', memberIds: [1, 2]),
            ],
            scVisits: [defaultVisit],
          ),
        );

        await tester.pumpWidget(_wrapHubScreen(db));
        await tester.pumpAndSettle();

        // Vai para a aba Publicadores
        await tester.ensureVisible(find.text('Publicadores'));
        await tester.tap(find.text('Publicadores'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('btn_new_publisher')), findsOneWidget);
        expect(find.textContaining('Daniel Pereira'), findsOneWidget);
        expect(find.textContaining('Raquel Lima'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Abre dialog de novo publicador em 390x844
        await tester.tap(find.byKey(const Key('btn_new_publisher')));
        await tester.pumpAndSettle();
        expect(find.text('Novo Publicador'), findsWidgets);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Vai para a aba Visita SC
        await tester.ensureVisible(find.text('Visita SC'));
        await tester.tap(find.text('Visita SC'));
        await tester.pumpAndSettle();

        expect(find.text('Ordem Terça–Dom'), findsOneWidget);
        expect(find.textContaining('Terça'), findsWidgets);
        expect(find.text('3 Modelos PDF'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Navega pelas sub-visões da Visita SC em 390x844
        await tester.ensureVisible(
          find.text('Discursos, 2 Reuniões & Almoços'),
        );
        await tester.tap(find.text('Discursos, 2 Reuniões & Almoços'));
        await tester.pumpAndSettle();
        expect(find.textContaining('2 Reuniões Especiais'), findsWidgets);
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(find.text('Pastoreios (2)'));
        await tester.tap(find.text('Pastoreios (2)'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(find.text('3 Modelos PDF'));
        await tester.tap(find.text('3 Modelos PDF'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Modelo 1 · Executivo Institucional'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Modelo 2 · Editorial Moderno'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Modelo 3 · Mural / Quadro Compacto'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 10));
      },
    );
  });
}
