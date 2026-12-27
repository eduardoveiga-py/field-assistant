import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_attendance_sheet_parser.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_publication_covers.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_publications_seed.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_repository.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_s28_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_s88_pdf_service.dart';
import 'package:ministerio_pessoal/ui/screens/hourglass/hourglass_report_attendance_dialogs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('S-88 Oficial, Ano de Serviço e Matemática Unificada de Assistência', () {
    test('defaultS88ServiceYearPair em Dez/2026 retorna (2026, 2027) e set-ago correto', () {
      expect(
        HourglassWorkspace.defaultS88ServiceYearPair(
          now: DateTime(2026, 12, 7),
        ),
        (2026, 2027),
      );
      expect(
        HourglassWorkspace.defaultS88ServiceYearPair(
          now: DateTime(2026, 8, 31),
        ),
        (2025, 2026),
      );
      expect(HourglassWorkspace.serviceYearForMonthKey('2026-09'), 2027);
      expect(HourglassWorkspace.serviceYearForMonthKey('2026-12'), 2027);
      expect(HourglassWorkspace.serviceYearForMonthKey('2026-08'), 2026);
      final months2027 = HourglassWorkspace.monthKeysForServiceYear(2027);
      expect(months2027.length, 12);
      expect(months2027.first, '2026-09');
      expect(months2027.last, '2027-08');
    });

    test('HourglassUnifiedAttendanceMath soma Salão+Zoom+WA, calcula média e valida Nativos <= Total', () {
      final err = HourglassUnifiedAttendanceMath.findNativesExceedingTotalError(
        meetingLabel: 'Quinta',
        hallTot: [10, null, null, null, null],
        hallNat: [12, null, null, null, null],
        zoomTot: [5, null, null, null, null],
        zoomNat: [3, null, null, null, null],
        waTot: [2, null, null, null, null],
        waNat: [1, null, null, null, null],
      );
      expect(err, contains('Quinta · S1 (Salão)'));

      final sum = HourglassUnifiedAttendanceMath.summarize(
        hallTot: [20, 22, null, 21, null],
        hallNat: [8, 9, null, 8, null],
        zoomTot: [10, 11, null, 12, null],
        zoomNat: [6, 6, null, 7, null],
        waTot: [5, 5, null, 6, null],
        waNat: [3, 2, null, 4, null],
      );
      expect(sum.s88WeeklyTotals, [35, 38, null, 39, null]);
      expect(sum.s88WeeklyNativos, [17, 17, null, 19, null]);
      expect(sum.launchedCount, 3);
      expect(sum.sumTotal, 112);
      expect(sum.sumNativos, 53);
      expect(sum.avgTotal, closeTo(112 / 3, 0.001));
      expect(sum.avgNativos, closeTo(53 / 3, 0.001));

      final row = HourglassUnifiedAttendanceMath.buildRowFromLocations(
        month: '2026-11',
        mwHallTot: [20, 22, null, 21, null],
        mwHallNat: [8, 9, null, 8, null],
        mwZoomTot: [10, 11, null, 12, null],
        mwZoomNat: [6, 6, null, 7, null],
        mwWaTot: [5, 5, null, 6, null],
        mwWaNat: [3, 2, null, 4, null],
        weHallTot: [25, 27, null, null, null],
        weHallNat: [12, 13, null, null, null],
        weZoomTot: [12, 10, null, null, null],
        weZoomNat: [8, 6, null, null, null],
        weWaTot: [5, 6, null, null, null],
        weWaNat: [3, 4, null, null, null],
      );
      expect(row.mwWeeks, [35, 38, null, 39, null]);
      expect(row.mwTotal, 112);
      expect(row.mwCount, 3);
      expect(row.weTotal, 85);
      expect(row.weCount, 2);
      expect(row.channels.mwNativosWeeks, [17, 17, null, 19, null]);
      expect(row.channels.mwHallTotalWeeks, [20, 22, null, 21, null]);

      final prefill = HourglassUnifiedAttendanceMath.prefillSalaoFromLegacyS88(
        s88Weeks: [35, null, null, null, null],
        legacyNativosWeeks: [17, null, null, null, null],
        hallTotWeeks: [null, null, null, null, null],
        hallNatWeeks: [null, null, null, null, null],
        zoomTotWeeks: [10, null, null, null, null],
        zoomNatWeeks: [6, null, null, null, null],
        waTotWeeks: [5, null, null, null, null],
        waNatWeeks: [3, null, null, null, null],
      );
      expect(prefill.prefilled, isTrue);
      expect(prefill.hallTot.first, 20);
      expect(prefill.hallNat.first, 8);
    });

    test(
      'HourglassS88PdfService agrupa por Ano de Serviço e gera PDF S-88 válido',
      () async {
        final rowSep = HourglassUnifiedAttendanceMath.buildRowFromLocations(
          month: '2026-09',
          mwHallTot: [20, 22, 19, 21, null],
          mwHallNat: [9, 10, 8, 9, null],
          mwZoomTot: [10, 9, 11, 10, null],
          mwZoomNat: [5, 5, 6, 5, null],
          mwWaTot: [5, 4, 5, 4, null],
          mwWaNat: [3, 2, 3, 3, null],
          weHallTot: [26, 28, 24, 26, null],
          weHallNat: [12, 14, 11, 12, null],
          weZoomTot: [12, 11, 13, 12, null],
          weZoomNat: [7, 6, 8, 7, null],
          weWaTot: [6, 5, 6, 5, null],
          weWaNat: [4, 3, 4, 3, null],
        );
        final rowAugPrev = HourglassUnifiedAttendanceMath.buildRowFromLocations(
          month: '2026-08',
          mwHallTot: [19, 20, 21, 20, null],
          mwHallNat: [8, 9, 10, 9, null],
          mwZoomTot: [9, 10, 9, 10, null],
          mwZoomNat: [5, 5, 5, 5, null],
          mwWaTot: [4, 5, 4, 5, null],
          mwWaNat: [2, 3, 2, 3, null],
          weHallTot: [24, 25, 26, 25, null],
          weHallNat: [11, 12, 12, 11, null],
          weZoomTot: [11, 10, 12, 11, null],
          weZoomNat: [6, 6, 7, 6, null],
          weWaTot: [5, 5, 5, 5, null],
          weWaNat: [3, 3, 3, 3, null],
        );
        final ws = HourglassWorkspace(
          congregation: const HourglassCongregation(
            name: 'Ticuna',
            number: 154484,
          ),
          attendance: [rowAugPrev, rowSep],
        );

        final table2027 = HourglassS88PdfService.buildYearTable(
          ws,
          serviceYear: 2027,
          isWeekend: false,
        );
        expect(table2027.months.first.monthKey, '2026-09');
        expect(table2027.months.first.monthName, 'Setembro');
        expect(table2027.months.first.meetingsCount, 4);
        expect(table2027.months.first.totalAttendance, 140);
        expect(table2027.months.first.totalNativos, 68);
        expect(
          HourglassS88PdfService.formatTotalAndNatives(140, 68),
          'T: 140 / N: 68',
        );
        expect(
          HourglassS88PdfService.formatAvgTotalAndNatives(35, 17),
          'T: 35 / N: 17',
        );

        final pdfBytes = await HourglassS88PdfService.generateS88PdfBytes(
          ws,
          referenceNow: DateTime(2026, 12, 7),
        );
        expect(pdfBytes.length, greaterThan(1000));
        expect(String.fromCharCodes(pdfBytes.take(4)), '%PDF');
      },
    );
  });

  group('Censo Cidade (123, Set +4, Out +5), Grupos SC PDF & Ícone Padrão', () {
    test('ensureTicunaCityCensusHistoryIfNeeded ajusta 123 endereços para base 114 + Set 4 + Out 5', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() async => db.close());
      final repo = HourglassRepository(db: db);

      final bulkDate = DateTime(2026, 11, 20, 10);
      final addrs = [
        for (var i = 1; i <= 123; i++)
          HourglassTerritoryAddress(
            id: i,
            territoryId: i <= 60 ? 1 : 2,
            line1: 'Rua $i',
            city: 'Santo Antônio do Içá',
            raw: HourglassTerritoryAddress.stampAddedRaw({'id': i}, bulkDate),
          ),
      ];
      final ws = HourglassWorkspace(
        congregation: const HourglassCongregation(
          name: 'Ticuna',
          number: 154484,
        ),
        territories: [
          HourglassTerritory(
            id: 1,
            number: 'C-01',
            locality: 'Centro',
            tags: const ['Cidade'],
          ),
          HourglassTerritory(
            id: 2,
            number: 'C-02',
            locality: 'Bairro Novo',
            tags: const ['Cidade'],
          ),
        ],
        territoryAddresses: addrs,
      );
      await repo.saveWorkspace(ws);

      final changed = await repo.ensureTicunaCityCensusHistoryIfNeeded();
      expect(changed, isTrue);
      // Segunda chamada deve ser idempotente (no-op)
      expect(await repo.ensureTicunaCityCensusHistoryIfNeeded(), isFalse);

      final reloaded = await repo.loadWorkspace();
      final stats = reloaded.buildCityAddressCensusStats(
        startMonthKey: '2026-09',
        endMonthKey: '2026-12',
        now: DateTime(2026, 12, 7),
      );
      expect(stats.cityTotalAddresses, 123);
      expect(stats.cityBaselineUnDatedCount, 114);
      final sep = stats.monthlyRows.firstWhere((r) => r.month == '2026-09');
      final oct = stats.monthlyRows.firstWhere((r) => r.month == '2026-10');
      expect(sep.cityNewCount, 4);
      expect(sep.cityCumulativeTotal, 118);
      expect(oct.cityNewCount, 5);
      expect(oct.cityCumulativeTotal, 123);
    });

    test('PDF Visita SC inclui grupos com Superintendente/Ajudante e Sem Grupo + PDF Executivo', () async {
      final ws = HourglassWorkspace(
        congregation: const HourglassCongregation(
          name: 'Ticuna',
          number: 154484,
        ),
        fsGroups: const [
          HourglassFsGroup(
            id: 1,
            name: 'Grupo 1',
            overseerId: 10,
            assistantId: 11,
            memberIds: [10, 11, 12],
          ),
        ],
        publishers: [
          const HourglassPublisher(
            id: 10,
            firstname: 'João',
            lastname: 'Superintendente',
            groupId: 1,
            appt: 'elder',
            raw: {'status': 'ativo'},
          ),
          const HourglassPublisher(
            id: 11,
            firstname: 'Pedro',
            lastname: 'Ajudante',
            groupId: 1,
            appt: 'ms',
            raw: {'status': 'ativo'},
          ),
          const HourglassPublisher(
            id: 12,
            firstname: 'Maria',
            lastname: 'Publicadora',
            groupId: 1,
            raw: {'status': 'ativo'},
          ),
          const HourglassPublisher(
            id: 99,
            firstname: 'Carlos',
            lastname: 'Sem Grupo',
            raw: {'fa_no_group': true, 'status': 'ativo'},
          ),
        ],
        attendance: [
          HourglassUnifiedAttendanceMath.buildRowFromLocations(
            month: '2026-11',
            mwHallTot: [20, 21, 20, 22, null],
            mwHallNat: [10, 11, 10, 11, null],
            mwZoomTot: [8, 7, 8, 7, null],
            mwZoomNat: [5, 4, 5, 4, null],
            mwWaTot: [4, 4, 4, 4, null],
            mwWaNat: [2, 2, 2, 2, null],
            weHallTot: [26, 28, 27, 27, null],
            weHallNat: [14, 15, 14, 14, null],
            weZoomTot: [10, 10, 10, 10, null],
            weZoomNat: [6, 6, 6, 6, null],
            weWaTot: [6, 5, 6, 6, null],
            weWaNat: [3, 3, 3, 3, null],
          ),
        ],
      );
      expect(ws.ungroupedPublishers.map((p) => p.id), [99]);

      final scBytes =
          await HourglassPdfService.generateCircuitOverseerVisitPdfBytes(
            ws,
            monthsWindow: 6,
            referenceNow: DateTime(2026, 12, 7),
          );
      expect(scBytes.length, greaterThan(1500));
      expect(String.fromCharCodes(scBytes.take(4)), '%PDF');

      final execBytes = await HourglassPdfService.generateExecutivePdfBytes(ws);
      expect(execBytes.length, greaterThan(1200));
      expect(String.fromCharCodes(execBytes.take(4)), '%PDF');
    });

    test('Capas miniaturas.zip + default_book_icon cobrem itens sem capa e bi-TCN usa padrão', () async {
      final seedState = HourglassPublicationsSeed.createTicunaInitialState();
      final builtInMap =
          await HourglassPublicationCovers.loadDefaultActiveThumbnailsBase64(
            items: seedState.items,
          );
      expect(
        builtInMap.containsKey(HourglassPublicationCovers.defaultBookIconKey),
        isTrue,
      );
      expect(builtInMap.containsKey('pub_hf'), isTrue);
      expect(builtInMap.containsKey('pub_inv'), isTrue);
      expect(builtInMap.containsKey('pub_ld'), isTrue);
      expect(builtInMap.containsKey('pub_lfb'), isTrue);
      expect(builtInMap.containsKey('pub_lffi'), isTrue);
      expect(builtInMap.containsKey('pub_ll'), isTrue);
      expect(builtInMap.containsKey('pub_lmd'), isTrue);
      expect(builtInMap.containsKey('pub_wfg'), isTrue);
      expect(builtInMap.containsKey('pub_g18_2'), isTrue);
      expect(builtInMap.containsKey('pub_g22_1'), isTrue);
      expect(builtInMap.containsKey('pub_wp18_3'), isTrue);
      expect(builtInMap.containsKey('pub_wp19_2'), isTrue);
      // bi-TCN deve usar exclusivamente o ícone padrão
      expect(builtInMap.containsKey('pub_bibles_outros'), isFalse);

      final hydrated = seedState.copyWith(thumbnailsBase64: builtInMap);
      final defaultBytes = hydrated.thumbnailBytesFor(
        HourglassPublicationCovers.defaultBookIconKey,
      );
      expect(HourglassS28PdfService.isValidRasterImage(defaultBytes), isTrue);
      expect(
        hydrated.thumbnailOrDefaultBytesFor('pub_bibles_outros'),
        equals(defaultBytes),
      );
      expect(
        hydrated.thumbnailOrDefaultBytesFor('pub_lff'),
        equals(defaultBytes),
      );
      expect(hydrated.hasRealThumbnail('pub_bibles_outros'), isFalse);
      expect(hydrated.hasRealThumbnail('pub_lfb'), isTrue);

      final ws = HourglassWorkspace(
        congregation: const HourglassCongregation(
          name: 'Ticuna',
          number: 154484,
        ),
        publications: hydrated,
      );
      final s28Bytes = await HourglassS28PdfService.generateS28PdfBytes(
        ws,
        monthKey: '2026-11',
      );
      expect(s28Bytes.length, greaterThan(1500));
      final invBytes =
          await HourglassS28PdfService.generateInventoryReviewPdfBytes(
            ws,
            monthKey: '2026-11',
          );
      expect(invBytes.length, greaterThan(1500));
    });
  });

  group(
    'Regressões: Divisor S-88/Zeros, Merge Parcial e Mudança de Pioneiros',
    () {
      test('Semanas zeradas (0/0) e S3 vazia não inflam reuniões nem reduzem média de Nativos', () {
        // Simula exatamente o cenário reportado em 2026-08 Quinta (S1=0/0, S3=0/0)
        final mwSummary = HourglassUnifiedAttendanceMath.summarize(
          hallTot: [0, 12, 0, 6, 20],
          hallNat: [0, 0, 0, 0, 0],
          zoomTot: [null, 9, 0, 7, 9],
          zoomNat: [null, 6, 0, 4, 6],
          waTot: [null, 6, 0, 6, 7],
          waNat: [null, 5, 0, 4, 7],
        );
        expect(mwSummary.launchedCount, 3);
        expect(mwSummary.sumTotal, 82);
        expect(mwSummary.sumNativos, 32);
        expect(mwSummary.avgTotal, closeTo(82 / 3, 0.001));
        expect(mwSummary.avgNativos, closeTo(32 / 3, 0.001));
        expect(mwSummary.s88WeeklyTotals, [null, 27, null, 19, 36]);
        expect(mwSummary.s88WeeklyNativos, [null, 11, null, 8, 13]);

        // Simula Sábado com S3 sem reunião e hallNat=0 em S3
        final weSummary = HourglassUnifiedAttendanceMath.summarize(
          hallTot: [7, 11, null, 13, 7],
          hallNat: [0, 0, 0, 0, 0],
          zoomTot: [7, 10, null, 8, 6],
          zoomNat: [5, 7, null, 7, 5],
          waTot: [6, 8, null, 8, 5],
          waNat: [6, 8, null, 7, 5],
        );
        expect(weSummary.launchedCount, 4);
        expect(weSummary.sumTotal, 96);
        expect(weSummary.sumNativos, 50);
        expect(weSummary.avgTotal, closeTo(24.0, 0.001));
        expect(weSummary.avgNativos, closeTo(12.5, 0.001));

        // Prefill não preenche 0 em semanas sem reunião
        final prefill =
            HourglassUnifiedAttendanceMath.prefillSalaoFromLegacyS88(
              s88Weeks: [null, 27, null, 19, 36],
              legacyNativosWeeks: [null, 11, null, 8, 13],
              hallTotWeeks: [0, 12, 0, 6, 20],
              hallNatWeeks: [0, 0, 0, 0, 0],
              zoomTotWeeks: [null, 9, 0, 7, 9],
              zoomNatWeeks: [null, 6, 0, 4, 6],
              waTotWeeks: [null, 6, 0, 6, 7],
              waNatWeeks: [null, 5, 0, 4, 7],
            );
        expect(prefill.hallTot[0], isNull);
        expect(prefill.hallTot[2], isNull);
        expect(prefill.hallNat[0], isNull);
        expect(prefill.hallNat[2], isNull);
      });

      test('HourglassS88PdfService e applyDefaultTicunaSheet ignoram semanas sem reunião em Ago/2026', () {
        final rawAug = HourglassAttendanceRow.fromJson({
          'month': '2026-08',
          'attendanceGroupId': 0,
          'mw2': 27,
          'mw4': 19,
          'mw5': 36,
          'mwAvg': 27,
          'mwCount': 3,
          'mwTotal': 82,
          'we1': 20,
          'we2': 29,
          'we4': 29,
          'we5': 18,
          'weAvg': 24,
          'weCount': 4,
          'weTotal': 96,
        });

        final applied = HourglassAttendanceSheetParser.applyDefaultTicunaSheet([
          rawAug,
        ]);
        final aug = applied.firstWhere((r) => r.month == '2026-08');
        expect(aug.channels.mwNativosWeeks[0], isNull);
        expect(aug.channels.mwNativosWeeks[2], isNull);
        expect(aug.channels.weNativosWeeks[2], isNull);

        // Mesmo se uma semana sem reunião (S3) tiver resíduo stale em fa_channels, S-88 ignora
        final staleRow = aug.copyWithChannels(
          HourglassAttendanceChannels.fromWeekly(
            mwNativosWeeks: const [12, 11, 11, 8, 13],
            weNativosWeeks: const [11, 15, 12, 14, 10],
            weZoomNativosWeeks: const [5, 7, 6, 7, 5],
            weWhatsappNativosWeeks: const [6, 8, 6, 7, 5],
          ),
        );
        final ws = HourglassWorkspace(
          congregation: const HourglassCongregation(
            name: 'Ticuna',
            number: 154484,
          ),
          attendance: [staleRow],
        );
        final mwTable = HourglassS88PdfService.buildYearTable(
          ws,
          serviceYear: 2026,
          isWeekend: false,
        );
        final weTable = HourglassS88PdfService.buildYearTable(
          ws,
          serviceYear: 2026,
          isWeekend: true,
        );
        final augMwEntry = mwTable.months.firstWhere(
          (m) => m.monthKey == '2026-08',
        );
        final augWeEntry = weTable.months.firstWhere(
          (m) => m.monthKey == '2026-08',
        );
        expect(augMwEntry.meetingsCount, 3);
        expect(augMwEntry.totalNativos, 32);
        expect(augMwEntry.weeklyAvgNativos, closeTo(32 / 3, 0.001));
        expect(augWeEntry.meetingsCount, 4);
        expect(augWeEntry.totalNativos, 50);
        expect(augWeEntry.weeklyAvgNativos, closeTo(12.5, 0.001));
      });

      test('mergeWorkspaces preserva fsGroups não-override e importBackupJson trava fa_attendance_sheet_v2', () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(() async => db.close());
        final repo = HourglassRepository(db: db);

        final initial = HourglassWorkspace(
          congregation: const HourglassCongregation(
            name: 'Ticuna',
            number: 154484,
          ),
          fsGroups: const [
            HourglassFsGroup(id: 188271, name: 'Grupo 2', memberIds: [1]),
          ],
          publishers: const [
            HourglassPublisher(id: 1, firstname: 'Ana', groupId: 188271),
          ],
          cityCensusSepOctSeeded: true,
        );
        await repo.saveWorkspace(initial);

        final partialJson = jsonEncode({
          'congregation': {},
          'publishers': [],
          'fsGroups': [],
          'attendance': [
            {
              'month': '2026-08',
              'attendanceGroupId': 0,
              'mw2': 27,
              'mw4': 19,
              'mw5': 36,
              'mwAvg': 27,
              'mwCount': 3,
              'mwTotal': 82,
              'we1': 20,
              'we2': 29,
              'we4': 29,
              'we5': 18,
              'weAvg': 24,
              'weCount': 4,
              'weTotal': 96,
              'fa_channels': {
                'mwNativosW': [null, 11, null, 8, 13],
                'weNativosW': [11, 15, null, 14, 10],
              },
            },
          ],
        });

        await repo.importBackupJson(partialJson, replace: false);
        final reloaded = await repo.loadWorkspace();
        expect(reloaded.fsGroups.map((g) => g.id), [188271]);
        expect(reloaded.attendanceSheetSeeded, isTrue);
        expect(reloaded.cityCensusSepOctSeeded, isTrue);
        final aug = reloaded.attendance.firstWhere((a) => a.month == '2026-08');
        expect(aug.channels.weNativosWeeks, [11, 15, null, 14, 10]);
        expect(aug.channels.weNativosAvg, closeTo(12.5, 0.001));
      });

      test('movePublisherOut e reactivateMovedPublisher preservam S-21, S-1 e S-13 sem manter na lista ativa', () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(() async => db.close());
        final repo = HourglassRepository(db: db);

        final ws = HourglassWorkspace(
          congregation: const HourglassCongregation(
            name: 'Ticuna',
            number: 154484,
          ),
          fsGroups: const [
            HourglassFsGroup(
              id: 1,
              name: 'Grupo 1',
              overseerId: 10,
              memberIds: [10, 20],
            ),
          ],
          publishers: const [
            HourglassPublisher(
              id: 10,
              firstname: 'Dirigente',
              status: 'Baptized Publisher',
              groupId: 1,
            ),
            HourglassPublisher(
              id: 20,
              firstname: 'Pioneira',
              lastname: 'Silva',
              status: 'Regular Pioneer',
              groupId: 1,
            ),
          ],
          reports: const [
            HourglassReport(
              id: 501,
              userId: 20,
              year: 2026,
              month: 11,
              minutes: 3000,
              studies: 2,
              pioneer: 'Regular Pioneer',
            ),
          ],
          territories: [
            HourglassTerritory(id: 1, number: 'T-01', locality: 'Centro'),
          ],
          territoryRecords: const [
            HourglassTerritoryRecord(
              id: 901,
              territoryId: 1,
              userId: 20,
              start: '2026-10-01',
              end: '2026-11-15',
            ),
          ],
        );
        await repo.saveWorkspace(ws);

        final moved = await repo.movePublisherOut(
          publisherId: 20,
          note: 'Mudou-se em Dez/2026',
        );
        expect(moved, isNotNull);
        expect(moved!.userId, 20);
        expect(moved.reason, 'moved');

        final afterMove = await repo.loadWorkspace();
        expect(afterMove.publishers.map((p) => p.id), [10]);
        expect(afterMove.notPublishers.length, 1);
        expect(afterMove.fsGroups.first.memberIds, [10]);
        // Histórico S-21 e S-13 permanece 100% preservado
        expect(afterMove.reports.where((r) => r.userId == 20).length, 1);
        expect(
          afterMove.territoryRecords.where((r) => r.userId == 20).length,
          1,
        );
        expect(afterMove.resolvePersonName(20), 'Pioneira Silva');

        // Reativação opcional restaura exatamente na lista ativa
        final restored = await repo.reactivateMovedPublisher(20);
        expect(restored, isNotNull);
        final afterRestore = await repo.loadWorkspace();
        expect(afterRestore.publishers.map((p) => p.id), containsAll([10, 20]));
        expect(afterRestore.notPublishers, isEmpty);
      });
    },
  );
}
