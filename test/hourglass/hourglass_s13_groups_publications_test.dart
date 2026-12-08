import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_attendance_sheet_parser.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_map_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_pdf_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_port_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_publications.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_publications_seed.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_repository.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_s28_pdf_service.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/hourglass/hourglass_publisher_dossier_dialog.dart';
import 'package:ministerio_pessoal/ui/screens/hourglass/hourglass_territories_tab.dart';
import 'package:ministerio_pessoal/ui/screens/hourglass_hub_screen.dart';

// 1x1 transparent PNG bytes for testing thumbnail persistence and PDF embedding.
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
  group('S-13 Anos de Serviço, Ciclos Ilimitados, Ordenação & Cidade', () {
    test(
      'Cálculo de Ano de Serviço Setembro–Agosto e Últ. Concl. anterior',
      () {
        expect(
          HourglassWorkspace.serviceYearOfDate(DateTime(2026, 7, 10)),
          2026,
        );
        expect(
          HourglassWorkspace.serviceYearOfDate(DateTime(2026, 8, 31)),
          2026,
        );
        expect(
          HourglassWorkspace.serviceYearOfDate(DateTime(2026, 9, 1)),
          2027,
        );
        expect(
          HourglassWorkspace.serviceYearOfDate(DateTime(2027, 8, 31)),
          2027,
        );
        expect(
          HourglassWorkspace.serviceYearOfDate(DateTime(2027, 9, 1)),
          2028,
        );

        final ws = HourglassWorkspace(
          congregation: const HourglassCongregation(
            id: 1,
            number: 888999,
            name: 'Cong Teste S13',
          ),
          publishers: const [
            HourglassPublisher(id: 1, firstname: 'João', lastname: 'Silva'),
          ],
          territories: [
            HourglassTerritory(
              id: 10,
              number: 'B01',
              locality: 'Betânia',
              tagObjects: const [HourglassTerritoryTag(name: 'Betânia')],
            ),
          ],
          territoryRecords: const [
            // Trabalho concluído em 10/julho/2026 -> pertence ao AS 2026 e vai para "Últ. Concl." no AS 2027
            HourglassTerritoryRecord(
              id: 1,
              territoryId: 10,
              userId: 1,
              start: '2026-06-20',
              end: '2026-07-10',
            ),
            // 6 ciclos no AS 2027 (set/2026..ago/2027) — nenhum deve ser truncado!
            HourglassTerritoryRecord(
              id: 2,
              territoryId: 10,
              userId: 1,
              start: '2026-09-05',
              end: '2026-10-12',
            ),
            HourglassTerritoryRecord(
              id: 3,
              territoryId: 10,
              userId: 1,
              start: '2026-10-18',
              end: '2026-11-25',
            ),
            HourglassTerritoryRecord(
              id: 4,
              territoryId: 10,
              userId: 1,
              start: '2026-12-01',
              end: '2027-01-14',
            ),
            HourglassTerritoryRecord(
              id: 5,
              territoryId: 10,
              userId: 1,
              start: '2027-02-01',
              end: '2027-03-19',
            ),
            HourglassTerritoryRecord(
              id: 6,
              territoryId: 10,
              userId: 1,
              start: '2027-04-02',
              end: '2027-05-15',
            ),
            HourglassTerritoryRecord(
              id: 7,
              territoryId: 10,
              userId: 1,
              start: '2027-06-05',
              end: '2027-07-22',
            ),
          ],
        );

        final rows2027 = ws.buildS13SheetRows(
          serviceYear: 2027,
          now: DateTime(2026, 12, 7),
        );
        expect(rows2027.length, 1);
        expect(rows2027.first.lastCompletedDateStr, '2026-07-10');
        expect(rows2027.first.chronologicalRecords.length, 6);

        final rows2026 = ws.buildS13SheetRows(
          serviceYear: 2026,
          now: DateTime(2026, 12, 7),
        );
        expect(rows2026.first.lastCompletedDateStr, '');
        expect(rows2026.first.chronologicalRecords.length, 1);
        expect(rows2026.first.chronologicalRecords.first.end, '2026-07-10');

        final rowsAll = ws.buildS13SheetRows(
          serviceYear: null,
          now: DateTime(2026, 12, 7),
        );
        expect(rowsAll.first.chronologicalRecords.length, 7);
      },
    );

    test('Ordenação S-13 por Localidade agrupa etiquetas sem misturar Betânia/Cidade/Comunidades/Lago Grande', () async {
      final ws = HourglassWorkspace(
        territories: [
          HourglassTerritory(
            id: 1,
            number: 'L01',
            locality: 'Lago Grande',
            tagObjects: const [HourglassTerritoryTag(name: 'Lago Grande')],
          ),
          HourglassTerritory(
            id: 2,
            number: 'SAE-01',
            locality: 'Santo Antônio',
            tagObjects: const [HourglassTerritoryTag(name: 'Cidade')],
          ),
          HourglassTerritory(
            id: 3,
            number: 'B23',
            locality: 'Betânia',
            tagObjects: const [HourglassTerritoryTag(name: 'Betânia')],
          ),
          HourglassTerritory(
            id: 4,
            number: 'MT-03',
            locality: 'Marituba',
            tagObjects: const [HourglassTerritoryTag(name: 'Comunidades')],
          ),
          HourglassTerritory(
            id: 5,
            number: 'IND-01',
            locality: 'Independência',
            tagObjects: const [HourglassTerritoryTag(name: 'Cidade')],
          ),
          HourglassTerritory(
            id: 6,
            number: 'B01',
            locality: 'Betânia',
            tagObjects: const [
              HourglassTerritoryTag(name: 'Prioridade', category: 'custom'),
              HourglassTerritoryTag(name: 'Betânia', category: 'terr'),
            ],
          ),
          HourglassTerritory(
            id: 7,
            number: 'JA-01',
            locality: 'Jacupara',
            tagObjects: const [HourglassTerritoryTag(name: 'Comunidades')],
          ),
        ],
        territoryAddresses: [
          for (var i = 1; i <= 123; i++)
            HourglassTerritoryAddress(
              id: i,
              territoryId: i.isEven ? 2 : 5,
              line1: 'Rua $i',
            ),
        ],
      );

      final rows = ws.buildS13SheetRows(
        sortBy: HourglassS13SortField.locality,
        ascending: true,
        now: DateTime(2026, 12, 7),
      );
      expect(rows.map((r) => r.health.territory.number).toList(), [
        'B01',
        'B23',
        'IND-01',
        'SAE-01',
        'JA-01',
        'MT-03',
        'L01',
      ]);

      final citySummary = ws
          .buildRegionCoverageSummaries(now: DateTime(2026, 12, 7))
          .firstWhere((s) => s.tagName == 'Cidade');
      expect(citySummary.totalAddressesCount, 123);

      final pdfBytes = await HourglassMapPdfService.generateS13SheetPdfBytes(
        ws,
        sortBy: HourglassS13SortField.locality,
        ascending: true,
        serviceYear: 2027,
        referenceNow: DateTime(2026, 12, 7),
      );
      expect(String.fromCharCodes(pdfBytes.take(4)), '%PDF');
    });
  });

  group(
    'Correção Bug de Grupos ("Sem grupo"), CRUD Completo & Tags Extras',
    () {
      test('Remover publicador para Sem grupo mantém consistência entre Grupos e Dossiê, além de persistir Tags Extras', () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = HourglassRepository(db: db);

        await repo.importBackupJson(
          jsonEncode({
            'congregation': {'id': 1, 'number': 990001, 'name': 'Cong Teste'},
            'fsGroups': [
              {
                'id': 1,
                'name': 'Grupo 1',
                'overseer_id': 1,
                'members': [3],
              },
              {
                'id': 2,
                'name': 'Grupo 2',
                'overseer_id': 2,
                'members': [21, 22],
              },
            ],
            'publishers': [
              {
                'id': 1,
                'firstname': 'Danilo',
                'lastname': 'Rick',
                'group_id': 1,
              },
              {
                'id': 2,
                'firstname': 'Rondenei',
                'lastname': 'Silva',
                'group_id': 2,
              },
              {'id': 3, 'firstname': 'Bruna', 'lastname': 'Souza'},
              {'id': 21, 'firstname': 'Irmão', 'lastname': 'Um', 'group_id': 2},
              {
                'id': 22,
                'firstname': 'Irmão',
                'lastname': 'Dois',
                'group_id': 2,
              },
            ],
          }),
        );

        // Tira os irmãos 21 e 22 para "Sem grupo"
        await repo.setPublisherGroup(publisherId: 21, groupId: null);
        await repo.setPublisherGroup(publisherId: 22, groupId: null);

        var ws = await repo.loadWorkspace();
        final g1 = ws.resolvedFsGroups.firstWhere((g) => g.id == 1);
        final g2 = ws.resolvedFsGroups.firstWhere((g) => g.id == 2);

        // NÃO podem ter ido para o Grupo 1 nem continuado no Grupo 2
        expect(
          ws.membersOfGroup(g1).map((p) => p.id),
          isNot(containsAll([21, 22])),
        );
        expect(
          ws.membersOfGroup(g2).map((p) => p.id),
          isNot(containsAll([21, 22])),
        );
        // Bruna (id 3) sem fa_no_group continua no Grupo 1 legado
        expect(ws.membersOfGroup(g1).map((p) => p.id), contains(3));

        final pub21 = ws.publishers.firstWhere((p) => p.id == 21);
        final pub22 = ws.publishers.firstWhere((p) => p.id == 22);
        expect(pub21.isExplicitlyUngrouped, isTrue);
        expect(ws.groupOfPublisher(pub21), isNull);
        expect(ws.groupOfPublisher(pub22), isNull);

        // Atribuir tag extra "Grupo de Construção" para Rondenei e Bruna
        final rond = ws.publishers
            .firstWhere((p) => p.id == 2)
            .copyWith(extraTags: const ['Grupo de Construção']);
        final bruna = ws.publishers
            .firstWhere((p) => p.id == 3)
            .copyWith(extraTags: const ['Grupo de Construção']);
        await repo.upsertPublisher(rond);
        await repo.upsertPublisher(bruna);

        ws = await repo.loadWorkspace();
        final tagGroups = ws.buildPublisherTagGroups();
        expect(tagGroups['Grupo de Construção']?.map((p) => p.id).toSet(), {
          2,
          3,
        });

        // Verifica fa_member_ids após remoção não ressuscitar membros antigos em reload
        expect(g2.memberIds, isNot(contains(21)));
        expect(g2.memberIds, isNot(contains(22)));

        // Exporta e re-importa JSON para garantir fidelidade lossless
        final exported = HourglassPortService.exportToJson(ws);
        final reparsed = HourglassPortService.parseBackupJson(exported);
        expect(
          reparsed.groupOfPublisher(
            reparsed.publishers.firstWhere((p) => p.id == 21),
          ),
          isNull,
        );
        expect(
          reparsed.buildPublisherTagGroups()['Grupo de Construção']?.length,
          2,
        );

        // Exclusão do Grupo 2 mantém ex-membro (id 2) em "Sem grupo" em vez de jogar no Grupo 1
        await repo.deleteFsGroup(2);
        ws = await repo.loadWorkspace();
        final rondAfterDel = ws.publishers.firstWhere((p) => p.id == 2);
        expect(ws.groupOfPublisher(rondAfterDel), isNull);
        expect(ws.membersOfGroup(g1).map((p) => p.id), isNot(contains(2)));

        // Verifica PDFs SC e Executivo incluindo etiquetas extras
        final execPdf = await HourglassPdfService.generateExecutivePdfBytes(ws);
        final scPdf =
            await HourglassPdfService.generateCircuitOverseerVisitPdfBytes(ws);
        expect(String.fromCharCodes(execPdf.take(4)), '%PDF');
        expect(String.fromCharCodes(scPdf.take(4)), '%PDF');
      });
    },
  );

  group('Publicações (Base 12 meses Ticuna, Estoque, S-28 Idêntico JW Hub & Miniaturas)', () {
    test('Base inicial Ticuna Dez/25–Nov/26 bate 100% Dez/25 (JW Hub), Set/26 (S-28), Nov/26 (Inventário) e chegadas', () async {
      final seeded = HourglassPublicationsSeed.createTicunaInitialState();

      expect(seeded.availableMonthKeys.length, 12);
      expect(seeded.availableMonthKeys.first, '2025-12');
      expect(seeded.availableMonthKeys.last, '2026-11');

      // 1. Fechamento exato do Inventário de Dezembro/2025 (Movimento Mensal JW Hub)
      final dec = seeded.monthReportFor('2025-12')!;
      final expectedDec = <String, int>{
        'pub_lff': 54,
        'pub_fg': 5,
        'pub_ld': 19,
        'pub_lffi': 96,
        'pub_lmd': 10,
        'pub_jwcd9': 0,
        'pub_jwcd10': 487,
        'pub_inv': 278,
        'pub_tracts_outros': 13768,
        'pub_g18_2': 632,
        'pub_g18_3': 0,
        'pub_wp19_2': 566,
        'pub_wp20_2': 4022,
        'pub_wp21_1': 54,
      };
      expectedDec.forEach((id, qty) {
        expect(
          dec.linesByPubId[id]?.closingStock,
          qty,
          reason: 'Dez/25 divergente para $id',
        );
      });

      // 2. Chegadas registradas a partir de Jan/2026 + Fev, Abr, Jun, Ago, Nov 2026
      final jan = seeded.monthReportFor('2026-01')!;
      expect(jan.linesByPubId['pub_lmd']!.received, 5);
      expect(jan.linesByPubId['pub_lfb']!.received, 40);
      expect(jan.linesByPubId['pub_wp19_1']!.received, 800);
      expect(jan.linesByPubId['pub_wp21_1']!.received, 800);
      expect(jan.linesByPubId['pub_wp21_2']!.received, 800);
      expect(jan.linesByPubId['pub_bibles_outros']!.received, 10);
      expect(jan.linesByPubId['pub_jwcd9']!.received, 500);
      expect(jan.linesByPubId['pub_jwcd4']!.received, 500);
      expect(jan.linesByPubId['pub_jwcd1']!.received, 500);
      expect(jan.linesByPubId['pub_inv']!.received, 500);
      expect(jan.linesByPubId['pub_g18_3']!.received, 800);
      expect(jan.linesByPubId['pub_g22_1']!.received, 800);
      expect(jan.linesByPubId['pub_ld']!.received, 68);
      expect(jan.linesByPubId['pub_ll']!.received, 136);
      expect(jan.linesByPubId['pub_lffi']!.received, 1190);
      expect(jan.linesByPubId['pub_hf']!.received, 84);

      expect(
        seeded.monthReportFor('2026-02')!.linesByPubId['pub_wp19_2']!.received,
        400,
      );
      expect(
        seeded.monthReportFor('2026-04')!.linesByPubId['pub_g18_2']!.received,
        800,
      );
      expect(
        seeded.monthReportFor('2026-04')!.linesByPubId['pub_lffi']!.received,
        1100,
      );
      expect(
        seeded.monthReportFor('2026-06')!.linesByPubId['pub_wp23_1']!.received,
        400,
      );
      expect(
        seeded.monthReportFor('2026-08')!.linesByPubId['pub_lffi']!.received,
        greaterThan(0),
      );

      // 3. Fechamento exato do S-28 de Setembro/2026
      final sep = seeded.monthReportFor('2026-09')!;
      final expectedSept = <String, int>{
        'pub_lfb': 42,
        'pub_lff': 40,
        'pub_hf': 252,
        'pub_ld': 59,
        'pub_lffi': 1854,
        'pub_ll': 122,
        'pub_lmd': 8,
        'pub_wfg': 1286,
        'pub_jwcd1': 418,
        'pub_jwcd4': 440,
        'pub_jwcd9': 440,
        'pub_jwcd10': 880,
        'pub_inv': 1460,
        'pub_g18_2': 1250,
        'pub_g18_3': 800,
        'pub_g19_2': 400,
        'pub_g22_1': 590,
        'pub_wp18_3': 800,
        'pub_wp19_1': 828,
        'pub_wp19_2': 1138,
        'pub_wp20_2': 3043,
        'pub_wp21_1': 86,
        'pub_wp21_2': 844,
        'pub_wp23_1': 1100,
      };
      expectedSept.forEach((id, qty) {
        expect(
          sep.linesByPubId[id]?.closingStock,
          qty,
          reason: 'Set/26 divergente para $id',
        );
      });

      // 4. Fechamento exato do Inventário de Novembro/2026
      final nov = seeded.monthReportFor('2026-11')!;
      final expectedNov = <String, int>{
        'pub_bibles_outros': 1,
        'pub_lfb': 52,
        'pub_lff': 20,
        'pub_hf': 263,
        'pub_ld': 46,
        'pub_lffi': 1766,
        'pub_ll': 454,
        'pub_lmd': 12,
        'pub_wfg': 1030,
        'pub_brochures_outros': 100,
        'pub_jwcd1': 350,
        'pub_jwcd4': 440,
        'pub_jwcd9': 700,
        'pub_inv': 1700,
        'pub_tdth': 200,
        'pub_tfam': 200,
        'pub_tsfr': 200,
        'pub_tracts_outros': 16475,
        'pub_g18_2': 1350,
        'pub_g18_3': 700,
        'pub_g22_1': 968,
        'pub_wp18_3': 298,
        'pub_wp19_1': 800,
        'pub_wp19_2': 866,
        'pub_wp20_2': 2952,
        'pub_wp21_1': 916,
        'pub_wp21_2': 836,
        'pub_wp23_1': 1100,
      };
      expectedNov.forEach((id, qty) {
        expect(
          nov.linesByPubId[id]?.closingStock,
          qty,
          reason: 'Nov/26 divergente para $id',
        );
      });
      // Chegadas de Nov/26 não somaram sobre anterior e formam 200 un.
      for (final tid in const ['pub_tdth', 'pub_tfam', 'pub_tsfr']) {
        expect(nov.linesByPubId[tid]!.received, 200);
        expect(nov.linesByPubId[tid]!.closingStock, 200);
      }

      // 5. Nenhuma média negativa, wp21.1 calibrada (~18/mês), 6 de 6 e oculta "Outros"
      final s28Sept = seeded.buildS28Summary('2026-09');
      expect(s28Sept.recentSubmittedCount, 6);
      final wp21Sept = s28Sept.groupedRows
          .expand((g) => g.rows)
          .firstWhere((r) => r.item.id == 'pub_wp21_1');
      expect(wp21Sept.avgMonthly6m, lessThanOrEqualTo(25));
      expect(wp21Sept.closingStock, 86);
      final s28Nov = seeded.buildS28Summary('2026-11');
      expect(s28Nov.recentSubmittedCount, 6);
      final wp21Nov = s28Nov.groupedRows
          .expand((g) => g.rows)
          .firstWhere((r) => r.item.id == 'pub_wp21_1');
      expect(wp21Nov.avgMonthly6m, lessThanOrEqualTo(25));
      expect(wp21Nov.closingStock, 916);
      final s28SeptIds = [
        for (final g in s28Sept.groupedRows)
          for (final r in g.rows) r.item.id,
      ];
      final s28NovIds = [
        for (final g in s28Nov.groupedRows)
          for (final r in g.rows) r.item.id,
      ];
      expect(s28SeptIds, contains('pub_bibles_outros'));
      expect(s28SeptIds, contains('pub_brochures_outros'));
      expect(s28SeptIds, contains('pub_tracts_outros'));
      expect(s28SeptIds, contains('pub_jwcd10'));
      expect(s28NovIds, contains('pub_bibles_outros'));
      expect(s28NovIds, contains('pub_brochures_outros'));
      expect(s28NovIds, contains('pub_tracts_outros'));
      expect(s28NovIds.length, expectedNov.length);
      for (final g in s28Sept.groupedRows) {
        for (final r in g.rows) {
          expect(r.avgMonthly6m, greaterThanOrEqualTo(0));
        }
      }

      // 6. PDF S-28 retroativo (miniaturas em TODAS as categorias) e PDF Inventário
      final thumbB64 = base64Encode(_samplePng1x1);
      final withThumb = seeded.copyWith(
        thumbnailsBase64: {
          'pub_lfb': thumbB64,
          'pub_lffi': thumbB64,
          'pub_jwcd1': thumbB64,
          'pub_tsfr': thumbB64,
          'pub_wp21_1': thumbB64,
        },
      );
      final ws = HourglassWorkspace(
        congregation: const HourglassCongregation(
          id: 1,
          number: 154484,
          name: 'Ticuna - Santo Antônio do Içá AM',
        ),
        publications: withThumb,
      );
      final s28Pdf = await HourglassS28PdfService.generateS28PdfBytes(
        ws,
        monthKey: '2026-09',
        includeThumbnails: true,
      );
      final invPdf =
          await HourglassS28PdfService.generateInventoryReviewPdfBytes(
            ws,
            monthKey: '2026-11',
          );
      expect(String.fromCharCodes(s28Pdf.take(4)), '%PDF');
      expect(String.fromCharCodes(invPdf.take(4)), '%PDF');
    });
  });

  group('Assistência Google Forms (Set–Dez/2026) & Widget Hub', () {
    test('Parser respeita regra maior=Total / menor=Nativos, decodifica observações e mescla sem duplicar', () async {
      final entries =
          HourglassAttendanceSheetParser.parseDefaultTicunaEntries();
      expect(entries.length, 24);

      // 17/09/2026 (legado): Zoom(TOTAL)=24, WhatsApp(TOTAL)=11 -> total=24, nativos=11
      final sep17 = entries.firstWhere((e) => e.isoDate == '2026-09-17');
      expect(sep17.total, 24);
      expect(sep17.nativos, 11);
      expect(sep17.isWeekend, isFalse);

      // 19/11/2026 ("12 nativos no Zoom"): total=21, nativos=12, zoomNativos=12
      final nov19 = entries.firstWhere((e) => e.isoDate == '2026-11-19');
      expect(nov19.total, 21);
      expect(nov19.nativos, 12);
      expect(nov19.zoomNativos, 12);
      expect(nov19.whatsappNativos, 0);

      // 03/12/2026 (novo schema completo): Salão=6(0), Zoom=15(11), WA=3(3), Tot=24(14)
      final dec03 = entries.firstWhere((e) => e.isoDate == '2026-12-03');
      expect(dec03.hallTotal, 6);
      expect(dec03.hallNativos, 0);
      expect(dec03.zoomTotal, 15);
      expect(dec03.zoomNativos, 11);
      expect(dec03.whatsappTotal, 3);
      expect(dec03.whatsappNativos, 3);
      expect(dec03.total, 24);
      expect(dec03.nativos, 14);

      // Mesclagem não destrutiva: preserva resumo S-88 completo de Setembro se já existente
      final existing = [
        const HourglassAttendanceRow(
          month: '2026-09',
          mwAvg: 25,
          mwCount: 4,
          mwTotal: 100,
          weAvg: 28,
          weCount: 4,
          weTotal: 112,
        ),
      ];
      final merged =
          HourglassAttendanceSheetParser.mergeMeetingEntriesIntoAttendance(
            current: existing,
            entries: entries,
          );
      final sepRow = merged.firstWhere((r) => r.month == '2026-09');
      expect(sepRow.mwCount, 4);
      expect(sepRow.mwAvg, 25);
      expect(sepRow.channels.mwNativosAvg, 11);
      expect(sepRow.channels.weNativosAvg, 13.5);

      final octRow = merged.firstWhere((r) => r.month == '2026-10');
      expect(octRow.mwWeeks, [17, 26, 27, 26, 26]);
      expect(octRow.weWeeks, [28, 29, 29, 22, null]);
      expect(octRow.channels.mwNativosWeeks, [4, 12, 13, 14, 11]);
      expect(octRow.channels.weNativosWeeks, [13, 13, 13, 7, null]);

      final novRow = merged.firstWhere((r) => r.month == '2026-11');
      expect(novRow.mwWeeks, [28, 31, 21, 23, null]);
      expect(novRow.weWeeks, [28, 28, 28, 39, 32]);
      expect(novRow.channels.mwZoomNativosWeeks[2], 12);

      final decRow = merged.firstWhere((r) => r.month == '2026-12');
      expect(decRow.channels.mwHallTotalAvg, 6);
      expect(decRow.channels.weHallTotalAvg, 6);
      expect(decRow.channels.mwZoomTotalAvg, 15);
      expect(decRow.channels.mwWhatsappNativosAvg, 3);

      // Idempotência via HourglassRepository e histórico completo (Jan, Jun–Dez/2026)
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = HourglassRepository(db: db);
      await repo.importBackupJson(
        jsonEncode({
          'congregation': {
            'id': 1,
            'number': 154484,
            'name': 'Ticuna - Santo Antônio do Içá AM',
          },
          'publishers': [
            for (var i = 1; i <= 35; i++)
              {
                'id': i,
                'firstname': 'Pub$i',
                'lastname': 'Ticuna',
                'status': 'Publisher',
                'tags': ['Nativo'],
              },
          ],
          'attendance': [
            {
              'month': '2026-01',
              'mw1': 40,
              'mw2': 42,
              'mw3': 44,
              'mw4': 43,
              'we1': 52,
              'we2': 54,
              'we3': 57,
              'we4': 55,
            },
            {
              'month': '2026-06',
              'mw1': 22,
              'mw2': 24,
              'mw3': 25,
              'mw4': 24,
              'we1': 35,
              'we2': 32,
              'we3': 34,
              'we4': 31,
            },
            {
              'month': '2026-07',
              'mw1': 21,
              'mw2': 23,
              'mw3': 20,
              'mw4': 24,
              'mw5': 22,
              'we1': 30,
              'we2': 31,
              'we3': 29,
              'we4': 33,
            },
            {
              'month': '2026-08',
              'mw1': 24,
              'mw2': 25,
              'mw3': 23,
              'mw4': 26,
              'we1': 31,
              'we2': 33,
              'we3': 32,
              'we4': 36,
              'we5': 34,
            },
            existing.first.toJson(),
          ],
        }),
      );
      await repo.applyDefaultTicunaAttendanceSheet();
      await repo.applyDefaultTicunaAttendanceSheet();
      final wsAfter = await repo.loadWorkspace();
      expect(wsAfter.attendance.where((a) => a.month == '2026-11').length, 1);
      expect(wsAfter.publications.availableMonthKeys.length, 12);

      // Verifica regras rigorosas de Jan, Jun, Jul, Ago, Set, Out, Nov, Dez/2026:
      final jan = wsAfter.attendance.firstWhere((a) => a.month == '2026-01');
      expect(jan.weWeeks[2], 57); // Total S-88 preservado intacto!
      expect(jan.channels.weNativosWeeks[2], 20);
      expect(jan.channels.hasWhatsappData, isFalse);

      final jun = wsAfter.attendance.firstWhere((a) => a.month == '2026-06');
      expect(jun.weWeeks, [35, 32, 34, 31, null]); // Nunca sobrescreveu totais!
      expect(
        jun.channels.mwWhatsappTotalWeeks[0],
        isNull,
      ); // 04/06 pré-WhatsApp
      expect(jun.channels.weZoomTotalWeeks[0], 10);
      expect(jun.channels.weZoomNativosWeeks[0], 9);
      expect(jun.channels.weWhatsappTotalWeeks[0], 19);
      expect(jun.channels.weWhatsappNativosWeeks[0], 19);

      final jul = wsAfter.attendance.firstWhere((a) => a.month == '2026-07');
      expect(jul.mwWeeks, [21, 23, 20, 24, 22]); // Totais preservados!
      expect(jul.channels.hasWhatsappData, isFalse); // Julho NÃO usa WhatsApp!
      expect(
        jul.channels.weNativosAvg!,
        greaterThan(jul.channels.mwNativosAvg!),
      );

      final aug = wsAfter.attendance.firstWhere((a) => a.month == '2026-08');
      expect(aug.weWeeks[3], 36);
      expect(aug.channels.weNativosWeeks[3], 14);
      expect(
        (aug.channels.weZoomTotalWeeks[3] ?? 0) +
            (aug.channels.weWhatsappTotalWeeks[3] ?? 0),
        16,
      );

      final sep = wsAfter.attendance.firstWhere((a) => a.month == '2026-09');
      expect(sep.mwAvg, 25); // S-88 oficial preservado
      expect(sep.channels.mwNativosWeeks, [13, 11, 11, 11, null]);
      expect(sep.channels.weNativosWeeks, [14, 15, 12, 15, null]);

      final nov = wsAfter.attendance.firstWhere((a) => a.month == '2026-11');
      expect(nov.channels.mwZoomNativosWeeks[2], 12);
      expect(nov.channels.mwWhatsappTotalWeeks[3], 0); // 26/11 Zoom apenas
      expect(nov.channels.mwZoomTotalWeeks[3], 16);
      expect(nov.channels.mwZoomNativosWeeks[3], 12);

      // Verifica preservação de fa_attendance_sheet_v2 após salvar S-1 (upsertReport)
      await repo.upsertReport(
        const HourglassReport(
          id: 0,
          userId: 1,
          year: 2026,
          month: 12,
          minutes: 1800,
        ),
      );
      final wsAfterReport = await repo.loadWorkspace();
      expect(wsAfterReport.attendanceSheetSeeded, isTrue);

      // Verifica que nenhum mês entre Jun–Dez possui nativos > total S-88 nem canais > S-88 total
      for (final mk in const [
        '2026-06',
        '2026-07',
        '2026-08',
        '2026-09',
        '2026-10',
        '2026-11',
        '2026-12',
      ]) {
        final r = wsAfter.attendance.firstWhere((a) => a.month == mk);
        for (var i = 0; i < 5; i++) {
          if (r.mwWeeks[i] != null && r.channels.mwNativosWeeks[i] != null) {
            expect(
              r.channels.mwNativosWeeks[i]!,
              lessThanOrEqualTo(r.mwWeeks[i]!),
              reason: '$mk MW S${i + 1} excedeu Total',
            );
          }
          if (r.mwWeeks[i] != null) {
            final sumMwChan =
                (r.channels.mwHallTotalWeeks[i] ?? 0) +
                (r.channels.mwZoomTotalWeeks[i] ?? 0) +
                (r.channels.mwWhatsappTotalWeeks[i] ?? 0);
            expect(
              sumMwChan,
              lessThanOrEqualTo(r.mwWeeks[i]!),
              reason: '$mk MW S${i + 1} canais excederam Total S-88',
            );
          }
          if (r.weWeeks[i] != null && r.channels.weNativosWeeks[i] != null) {
            expect(
              r.channels.weNativosWeeks[i]!,
              lessThanOrEqualTo(r.weWeeks[i]!),
              reason: '$mk WE S${i + 1} excedeu Total',
            );
          }
          if (r.weWeeks[i] != null) {
            final sumWeChan =
                (r.channels.weHallTotalWeeks[i] ?? 0) +
                (r.channels.weZoomTotalWeeks[i] ?? 0) +
                (r.channels.weWhatsappTotalWeeks[i] ?? 0);
            expect(
              sumWeChan,
              lessThanOrEqualTo(r.weWeeks[i]!),
              reason: '$mk WE S${i + 1} canais excederam Total S-88',
            );
          }
        }
      }
    });

    testWidgets(
      'Painel substitui ícone religioso, Grupos permite Sem grupo, e Aba Publicações renderiza sem overflow (390x844)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = HourglassRepository(db: db);
        await repo.importBackupJson(
          jsonEncode({
            'congregation': {
              'id': 1,
              'number': 154484,
              'name': 'Ticuna - Santo Antônio do Içá AM',
              'mmdow': 3,
              'mmtime': '19:30:00',
              'wmdow': 0,
              'wmtime': '09:30:00',
            },
            'publishers': [
              {
                'id': 1,
                'firstname': 'Rondenei',
                'lastname': 'Costa',
                'group_id': 1,
                'fa_extra_tags': ['Grupo de Construção'],
              },
              {
                'id': 2,
                'firstname': 'Bruna',
                'lastname': 'Lima',
                'group_id': 2,
                'fa_extra_tags': ['Grupo de Construção'],
              },
            ],
            'fsGroups': [
              {'id': 1, 'name': 'Grupo 1'},
              {'id': 2, 'name': 'Grupo 2'},
            ],
          }),
        );

        await tester.pumpWidget(_wrapHubScreen(db));
        await tester.pumpAndSettle();

        // Sem ícone religioso church_outlined no Painel & Campo
        expect(find.byIcon(Icons.church_outlined), findsNothing);
        expect(find.byIcon(Icons.domain_rounded), findsOneWidget);

        // Abre aba Publicações (índice 4)
        final pubTab = find.text('Publicações');
        expect(pubTab, findsOneWidget);
        await tester.ensureVisible(pubTab);
        await tester.tap(pubTab);
        await tester.pumpAndSettle();

        // Informa quantidade pedida para Sentinela de Estudo & Apostila e salva
        final wtField = find.widgetWithText(
          TextField,
          'A Sentinela de Estudo (qtd. pedida)',
        );
        expect(wtField, findsOneWidget);
        await tester.ensureVisible(wtField);
        await tester.enterText(wtField, '45');
        final saveOrdersBtn = find.text('Salvar Pedidos');
        await tester.ensureVisible(saveOrdersBtn);
        await tester.tap(saveOrdersBtn);
        await tester.pumpAndSettle();

        final savedWs = await repo.loadWorkspace();
        expect(
          savedWs.publications
              .monthReportFor('2026-11')
              ?.studyWatchtowerRequested,
          45,
        );

        // Busca publicações e verifica renderização de cards estilo pedido JW Hub
        final searchPubField = find.widgetWithText(
          TextField,
          'Buscar código (lffi, T-sfr, wp20.2), título ou categoria...',
        );
        await tester.ensureVisible(searchPubField);
        await tester.enterText(searchPubField, 'lffi');
        await tester.pumpAndSettle();
        expect(find.textContaining('lffi-TCN'), findsWidgets);

        await tester.enterText(searchPubField, 'T-sfr');
        await tester.pumpAndSettle();
        expect(find.textContaining('T-sfr-TCN'), findsWidgets);

        // Alterna para sub-aba Estatísticas e S-28
        final statsSubTab = find.text('Estatísticas');
        await tester.ensureVisible(statsSubTab);
        await tester.tap(statsSubTab);
        await tester.pumpAndSettle();
        expect(find.textContaining('Estoque Oficial S-28'), findsOneWidget);

        final s28SubTab = find.text('S-28');
        await tester.ensureVisible(s28SubTab);
        await tester.tap(s28SubTab);
        await tester.pumpAndSettle();
        expect(find.text('Enviar Foto do Logo'), findsOneWidget);
        final s28Scroll = find.descendant(
          of: find.byKey(const ValueKey('pub_s28_list')),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          find.textContaining('Prévia S-28'),
          200,
          scrollable: s28Scroll.first,
        );
        expect(find.textContaining('Prévia S-28'), findsOneWidget);

        // Abre aba Relatórios -> Grupos e verifica Tag Extra visível
        final repTab = find.text('Relatórios');
        await tester.ensureVisible(repTab);
        await tester.tap(repTab);
        await tester.pumpAndSettle();

        final gruposSeg = find.text('Grupos');
        await tester.ensureVisible(gruposSeg);
        await tester.tap(gruposSeg);
        await tester.pumpAndSettle();
        expect(find.text('Grupo de Construção'), findsWidgets);
        expect(find.text('Novo Grupo'), findsOneWidget);

        // Rola a lista de Grupos até Grupo 2 / Bruna Lima ficar bem visível
        await tester.drag(find.byType(ListView).last, const Offset(0, -320));
        await tester.pumpAndSettle();
        final brunaTile = find.text('Bruna Lima').first;
        await tester.ensureVisible(brunaTile);
        await tester.pumpAndSettle();
        await tester.tap(brunaTile);
        await tester.pumpAndSettle();
        expect(find.byType(HourglassPublisherDossierDialog), findsOneWidget);
        expect(find.textContaining('Grupo 2'), findsWidgets);

        final groupDropdown = find.byType(DropdownButton<int?>);
        expect(groupDropdown, findsOneWidget);
        await tester.ensureVisible(groupDropdown);
        await tester.pumpAndSettle();
        await tester.tap(groupDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sem grupo').last);
        await tester.pumpAndSettle();

        // Dossiê agora reflete "Sem grupo" e banco removeu do Grupo 2 E não jogou no Grupo 1!
        final wsAfterMove = await repo.loadWorkspace();
        final brunaAfter = wsAfterMove.publishers.firstWhere((p) => p.id == 2);
        expect(wsAfterMove.groupOfPublisher(brunaAfter), isNull);
        final g1After = wsAfterMove.resolvedFsGroups.firstWhere(
          (g) => g.id == 1,
        );
        final g2After = wsAfterMove.resolvedFsGroups.firstWhere(
          (g) => g.id == 2,
        );
        expect(
          wsAfterMove.membersOfGroup(g1After).map((p) => p.id),
          isNot(contains(2)),
        );
        expect(
          wsAfterMove.membersOfGroup(g2After).map((p) => p.id),
          isNot(contains(2)),
        );

        // Fecha dossiê antes de desmontar
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();

        // Desmonta árvore antes de fechar DB no Windows
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );

    testWidgets(
      'Folha S-13 digital exibe todos os ciclos trabalhados e Ano de Serviço em Desktop (1280x900)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = HourglassRepository(db: db);
        final now = DateTime.now();
        final sy = HourglassWorkspace.serviceYearOfDate(now);
        final syStartYear = sy - 1;
        await repo.importBackupJson(
          jsonEncode({
            'congregation': {'id': 1, 'number': 990002, 'name': 'Cong Desk'},
            'publishers': [
              {'id': 1, 'firstname': 'Pedro', 'lastname': 'Almeida'},
            ],
            'territories': [
              {
                'id': 10,
                'number': 'B01',
                'locality': 'Betânia',
                'tags': ['Betânia'],
              },
            ],
            'territoryRecords': [
              {
                'id': 1,
                'territory_id': 10,
                'user_id': 1,
                'start': '${syStartYear - 1}-06-15',
                'end': '${syStartYear - 1}-07-10',
              },
              for (var c = 0; c < 6; c++)
                {
                  'id': c + 2,
                  'territory_id': 10,
                  'user_id': 1,
                  'start': c < 4
                      ? '$syStartYear-${(9 + c).toString().padLeft(2, '0')}-01'
                      : '$sy-${(c - 3).toString().padLeft(2, '0')}-01',
                  'end': c < 4
                      ? '$syStartYear-${(9 + c).toString().padLeft(2, '0')}-15'
                      : '$sy-${(c - 3).toString().padLeft(2, '0')}-15',
                },
            ],
          }),
        );

        await tester.pumpWidget(_wrapHubScreen(db));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Territórios & S-13'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Folha S-13 & Fechamento'));
        await tester.pumpAndSettle();

        // DataTable exibe TODOS os 6 ciclos do AS atual + Últ. Concl. do ano anterior
        expect(find.text('Ciclo 5'), findsOneWidget);
        expect(find.text('Ciclo 6 (Recente)'), findsOneWidget);
        expect(find.text('${syStartYear - 1}-07-10'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );
  });

  group('Auditoria e Regressões S-13 / Salão / Publicações / Repositório', () {
    test('analyzeMonth inclui outubro simulado em 6m/12m enquanto buildS28Summary conta só meses reais', () {
      final seed = HourglassPublicationsSeed.createTicunaInitialState();
      final analysesNovAll = seed.analyzeMonth(
        '2026-11',
        onlyPresentInMonth: false,
      );
      final analysesNovPresent = seed.analyzeMonth(
        '2026-11',
        onlyPresentInMonth: true,
      );
      final aggs = seed.buildMonthlyAggregates();

      final totalAggOut = aggs.fold<int>(0, (s, a) => s + a.totalOutgoing);
      final totalAnalysisOut = analysesNovAll.fold<int>(
        0,
        (s, a) => s + a.totalOutgoing12m,
      );
      expect(totalAnalysisOut, totalAggOut);

      final wfg = analysesNovPresent.firstWhere((a) => a.item.code == 'wfg');
      expect(wfg.avgMonthly6m, greaterThan(0));
      expect(wfg.totalOutgoing12m, greaterThan(0));

      // Em Nov/2026 e Set/2026, usa exatamente as 6 contagens recentes -> sempre 6 de 6!
      expect(seed.buildS28Summary('2026-11').recentSubmittedCount, 6);
      expect(seed.buildS28Summary('2026-09').recentSubmittedCount, 6);
    });

    test('Território multi-tag prioriza região canônica (Cidade) sobre tags auxiliares na S-13', () {
      final ws = HourglassWorkspace(
        territories: [
          HourglassTerritory(
            id: 1,
            number: 'COM-01',
            locality: 'Centro',
            tags: ['Comercial', 'Cidade'],
          ),
          HourglassTerritory(
            id: 2,
            number: 'B01',
            locality: 'Betânia',
            tags: ['Betânia'],
          ),
        ],
        territoryRecords: const [],
      );
      expect(ws.territories.first.primaryRegionTagName, 'Cidade');
      final rows = ws.buildS13SheetRows(
        sortBy: HourglassS13SortField.locality,
        ascending: true,
      );
      expect(rows.map((r) => r.primaryRegionTag).toList(), [
        'Betânia',
        'Cidade',
      ]);
    });

    test('Parser de assistência limita soma de canais <= S-88/Nativos, preenche Salão 19/11 e respeita overwriteExistingWeeks=false', () {
      final octRow = HourglassAttendanceRow.fromWeeklyCounts(
        month: '2026-10',
        midweekWeeks: [17, 26, 27, 26, 26],
        weekendWeeks: [28, 29, 29, 22, null],
      );
      final novRow = HourglassAttendanceRow.fromWeeklyCounts(
        month: '2026-11',
        midweekWeeks: [28, 31, 21, 23, null],
        weekendWeeks: [28, 28, 28, 39, 32],
      );
      final out = HourglassAttendanceSheetParser.applyDefaultTicunaSheet([
        octRow,
        novRow,
      ]);
      final oct = out.firstWhere((r) => r.month == '2026-10');
      final octWeCap = oct.weWeeks[0]!;
      final octWeTotSum =
          (oct.channels.weHallTotalWeeks[0] ?? 0) +
          (oct.channels.weZoomTotalWeeks[0] ?? 0) +
          (oct.channels.weWhatsappTotalWeeks[0] ?? 0);
      expect(octWeTotSum, lessThanOrEqualTo(octWeCap));
      final octWeNatCap = oct.channels.weNativosWeeks[0]!;
      final octWeNatSum =
          (oct.channels.weHallNativosWeeks[0] ?? 0) +
          (oct.channels.weZoomNativosWeeks[0] ?? 0) +
          (oct.channels.weWhatsappNativosWeeks[0] ?? 0);
      expect(octWeNatSum, lessThanOrEqualTo(octWeNatCap));

      final nov = out.firstWhere((r) => r.month == '2026-11');
      // 19/11/2026: Total 21, Zoom 14 (12 nat) => Salão 7 (0 nat), WhatsApp 0
      expect(nov.channels.mwHallTotalWeeks[2], 7);
      expect(nov.channels.mwZoomTotalWeeks[2], 14);
      expect(nov.channels.mwZoomNativosWeeks[2], 12);
      expect(nov.channels.mwWhatsappTotalWeeks[2], 0);

      final customRow = HourglassAttendanceRow.fromWeeklyCounts(
        month: '2026-11',
        midweekWeeks: [28, 31, 21, 23, null],
        weekendWeeks: [28, 28, 28, 39, 32],
        channels: HourglassAttendanceChannels.fromWeekly(
          mwZoomNativosWeeks: [5, null, null, null, null],
        ),
      );
      final entries = HourglassAttendanceSheetParser.parseDefaultTicunaEntries()
          .where((e) => e.monthKey == '2026-11')
          .toList();
      final preserved =
          HourglassAttendanceSheetParser.mergeMeetingEntriesIntoAttendance(
            current: [customRow],
            entries: entries,
            overwriteExistingWeeks: false,
          );
      final novPreserved = preserved.firstWhere((r) => r.month == '2026-11');
      expect(novPreserved.channels.mwZoomNativosWeeks[0], 5);
    });

    test('Repositório preserva edição de Salão/Zoom após upsertReport, evita colisão com Grupo 1 sintético, limpa thumbs em replace e mergeWorkspaces mantém overrides', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = HourglassRepository(db: db);

      await repo.importBackupJson(
        jsonEncode({
          'congregation': {
            'id': 1,
            'number': 154484,
            'name': 'Ticuna - Santo Antônio do Içá AM',
          },
          'publishers': [
            {'id': 1, 'firstname': 'Rondenei', 'lastname': 'Silva'},
            {'id': 2, 'firstname': 'Danilo', 'lastname': 'Rick', 'group_id': 2},
          ],
          'attendance': [
            {
              'month': '2026-11',
              'attendanceGroupId': 0,
              'mwAvg': 26,
              'mwCount': 4,
              'mwTotal': 103,
              'weAvg': 31,
              'weCount': 5,
              'weTotal': 155,
              'mwWeeks': [28, 31, 21, 23, null],
              'weWeeks': [28, 28, 28, 39, 32],
            },
          ],
        }),
      );

      var ws = await repo.loadWorkspace();
      // Sem colisão ao criar grupo quando Grupo 1 é sintético e Grupo 2 vem de p.groupId
      final created = await repo.upsertFsGroup(
        const HourglassFsGroup(id: 0, name: 'Grupo Novo'),
      );
      expect(created.id, 3);

      final nov = ws.attendance.firstWhere((a) => a.month == '2026-11');
      await repo.upsertAttendanceMonth(
        nov.copyWithChannels(
          HourglassAttendanceChannels.fromWeekly(
            mwHallTotalWeeks: [9, 8, 7, 7, null],
            weHallTotalWeeks: nov.channels.weHallTotalWeeks,
            mwZoomTotalWeeks: nov.channels.mwZoomTotalWeeks,
            weZoomTotalWeeks: nov.channels.weZoomTotalWeeks,
            mwZoomNativosWeeks: [11, 10, 99, 12, null],
            weZoomNativosWeeks: nov.channels.weZoomNativosWeeks,
          ),
        ),
      );

      // Upsert de relatório S-21 não pode apagar fa_attendance_sheet_v2
      await repo.upsertReport(
        const HourglassReport(
          id: 0,
          userId: 1,
          month: 11,
          year: 2026,
          minutes: 600,
        ),
      );

      ws = await repo.loadWorkspace();
      final novReloaded = ws.attendance.firstWhere((a) => a.month == '2026-11');
      expect(ws.attendanceSheetSeeded, true);
      expect(novReloaded.channels.mwHallTotalWeeks[0], 9);
      expect(novReloaded.channels.mwZoomNativosWeeks[2], 99);

      // mergeWorkspaces mantém memberIds vazios quando fa_group_override == true, thumbs e flags
      final merged = HourglassPortService.mergeWorkspaces(
        HourglassWorkspace(
          fsGroups: const [
            HourglassFsGroup(
              id: 2,
              name: 'Grupo 2 Vazio',
              memberIds: [],
              raw: {'fa_group_override': true},
            ),
          ],
          publications: const HourglassPublicationsState().copyWith(
            thumbnailsBase64: {'lffi-TCN': base64Encode(_samplePng1x1)},
          ),
          attendanceSheetSeeded: true,
          publisherTagsSeeded: true,
        ),
        HourglassWorkspace(
          fsGroups: const [
            HourglassFsGroup(id: 2, name: 'Grupo 2', memberIds: [10, 20]),
          ],
          publications: HourglassPublicationsSeed.createTicunaInitialState(),
        ),
      );
      expect(merged.fsGroups.single.memberIds, isEmpty);
      expect(merged.fsGroups.single.raw['fa_group_override'], true);
      expect(
        merged.publications.thumbnailsBase64.containsKey('lffi-TCN'),
        true,
      );
      expect(merged.attendanceSheetSeeded, true);
      expect(merged.publisherTagsSeeded, true);

      // replace: true limpa thumbs antigas quando novo JSON não possui miniaturas
      await repo.updatePublicationThumbnail(
        publicationId: 'lffi-TCN',
        base64Data: base64Encode(_samplePng1x1),
      );
      await repo.importBackupJson(
        jsonEncode({
          'congregation': {'id': 1, 'number': 990005, 'name': 'Nova'},
        }),
        replace: true,
      );
      final replaced = await repo.loadWorkspace();
      expect(replaced.publications.thumbnailsBase64, isEmpty);
    });

    test(
      'S-28 PDF com miniaturas mistas e banner gera bytes válidos',
      () async {
        final seed = HourglassPublicationsSeed.createTicunaInitialState()
            .copyWith(
              thumbnailsBase64: {'lffi-TCN': base64Encode(_samplePng1x1)},
            );
        final ws = HourglassWorkspace(
          congregation: const HourglassCongregation(
            id: 1,
            number: 154484,
            name: 'Ticuna - Santo Antônio do Içá AM',
          ),
          publications: seed,
        );
        final s28Bytes = await HourglassS28PdfService.generateS28PdfBytes(
          ws,
          monthKey: '2026-09',
          includeThumbnails: true,
        );
        expect(s28Bytes.length, greaterThan(1500));
      },
    );

    testWidgets(
      'UI Regressões (390x844): Dropdown S-13, Aba Salão no diálogo de Assistência, Tags no S-21 e Lote de Publicações preservando ajustes',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = HourglassRepository(db: db);

        await repo.importBackupJson(
          jsonEncode({
            'congregation': {
              'id': 1,
              'number': 154484,
              'name': 'Ticuna - Santo Antônio do Içá AM',
            },
            'publishers': [
              {'id': 1, 'firstname': 'Rondenei', 'lastname': 'Silva'},
              {'id': 2, 'firstname': 'Bruna', 'lastname': 'Silva'},
            ],
            'reports': [
              {
                'id': 101,
                'user_id': 1,
                'month': 11,
                'year': 2026,
                'hours': 12,
                'studies': 2,
              },
            ],
            'territories': [
              {
                'id': 10,
                'number': 'B01',
                'locality': 'Betânia',
                'tags': ['Betânia'],
              },
            ],
            'territoryRecords': [
              {
                'id': 1,
                'territory_id': 10,
                'user_id': 1,
                'start': '2024-03-01',
                'end': '2024-03-10',
              },
            ],
          }),
        );

        // Personaliza uma linha de 2026-11 com outgoingOverride/recountAdjustment/note e 1 miniatura
        final wsSeeded = await repo.loadWorkspace();
        final pubInit = wsSeeded.publications;
        final novRep = pubInit.monthReportFor('2026-11')!;
        final wfgId = pubInit.items.firstWhere((i) => i.code == 'wfg').id;
        final novLines = Map<String, HourglassPublicationMonthlyLine>.from(
          novRep.linesByPubId,
        );
        novLines[wfgId] = novLines[wfgId]!.copyWith(
          recountAdjustment: 4,
          outgoingOverride: 17,
          note: 'Preservado na revisão',
        );
        await repo.savePublicationsState(
          pubInit.copyWith(
            months: [
              for (final m in pubInit.months)
                if (m.month == '2026-11')
                  m.copyWith(linesByPubId: novLines)
                else
                  m,
            ],
            thumbnailsBase64: {'lffi-TCN': base64Encode(_samplePng1x1)},
          ),
          saveThumbnails: true,
        );

        await tester.pumpWidget(_wrapHubScreen(db));
        await tester.pumpAndSettle();

        // 1. S-13 seleciona AS 2024 e exibe registro de 2024
        final curSy = HourglassWorkspace.serviceYearOfDate(DateTime.now());
        final terrTab = find.text('Territórios & S-13');
        await tester.ensureVisible(terrTab);
        await tester.tap(terrTab);
        await tester.pumpAndSettle();
        final s13Seg = find.text('Folha S-13 & Fechamento');
        await tester.ensureVisible(s13Seg);
        await tester.tap(s13Seg);
        await tester.pumpAndSettle();
        final syDrop = find.text('S-13: AS $curSy');
        await tester.ensureVisible(syDrop);
        await tester.tap(syDrop);
        await tester.pumpAndSettle();
        await tester.tap(find.text('S-13: AS 2024').last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final terrVertScroll = find.descendant(
          of: find.byType(HourglassTerritoriesTab),
          matching: find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          ),
        );
        final recCell2024 = find.textContaining('2024-03-10');
        await tester.scrollUntilVisible(
          recCell2024,
          250,
          scrollable: terrVertScroll.first,
        );
        expect(recCell2024, findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. Diálogo de Assistência preserva e edita Salão (sem perder ao editar Zoom)
        final attTab = find.text('Assistência');
        await tester.ensureVisible(attTab);
        await tester.tap(attTab);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final editAttBtn = find.text('Lançar / Editar Assistência');
        await tester.ensureVisible(editAttBtn);
        await tester.tap(editAttBtn);
        await tester.pumpAndSettle();
        final dialogFinder = find.byType(AlertDialog);
        expect(
          find.descendant(of: dialogFinder, matching: find.text('Salão')),
          findsWidgets,
        );
        await tester.enterText(
          find.bySemanticsLabel('Quinta S1 Salão Total'),
          '14',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Salvar Assistência'));
        await tester.pumpAndSettle();
        final wsAfterHall = await repo.loadWorkspace();
        final now = DateTime.now();
        final curYm = '${now.year}-${now.month.toString().padLeft(2, '0')}';
        expect(
          wsAfterHall.attendance
              .firstWhere((a) => a.month == curYm)
              .channels
              .mwHallTotalWeeks[0],
          14,
        );
        expect(tester.takeException(), isNull);

        // 3. Relatórios S-21 exibe tag extra Grupo de Construção para Rondenei
        final repTab = find.text('Relatórios');
        await tester.ensureVisible(repTab);
        await tester.tap(repTab);
        await tester.pumpAndSettle();
        final s21Seg = find.text('S-21');
        await tester.ensureVisible(s21Seg.last);
        await tester.tap(s21Seg.last);
        await tester.pumpAndSettle();
        expect(find.text('Grupo de Construção'), findsWidgets);
        expect(tester.takeException(), isNull);

        // 4. Aba Publicações: Lote em 390x844 sem overflow + preserva ajuste/nota, e Idioma S-28 ao vivo
        final pubTab = find.text('Publicações');
        await tester.ensureVisible(pubTab);
        await tester.tap(pubTab);
        await tester.pumpAndSettle();
        final batchBtn = find.text('Lançar Mês em Lote');
        await tester.ensureVisible(batchBtn);
        await tester.tap(batchBtn);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Salvar Contagem'));
        await tester.pumpAndSettle();

        final wsAfterBatch = await repo.loadWorkspace();
        final savedWfg = wsAfterBatch.publications
            .monthReportFor('2026-11')!
            .linesByPubId[wfgId]!;
        expect(savedWfg.recountAdjustment, 4);
        expect(savedWfg.outgoingOverride, 17);
        expect(savedWfg.note, 'Preservado na revisão');

        final s28SubTab = find.text('S-28').last;
        await tester.ensureVisible(s28SubTab);
        await tester.tap(s28SubTab);
        await tester.pumpAndSettle();
        final langField = find.widgetWithText(TextField, 'Idioma no S-28');
        await tester.ensureVisible(langField);
        await tester.enterText(langField, 'Espanhol');
        await tester.pumpAndSettle();
        expect(find.textContaining('Espanhol'), findsWidgets);

        // 5. Substitui workspace removendo 2024 enquanto _s13ServiceYear=2024 estava selecionado: sem assert de DropdownButton
        await tester.ensureVisible(terrTab);
        await tester.tap(terrTab);
        await tester.pumpAndSettle();
        await repo.importBackupJson(
          jsonEncode({
            'congregation': {'id': 1, 'number': 990009, 'name': 'Sem 2024'},
            'territories': [
              {
                'id': 20,
                'number': 'B02',
                'locality': 'Betânia',
                'tags': ['Betânia'],
              },
            ],
            'territoryRecords': const [],
          }),
          replace: true,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );

    testWidgets(
      'Miniaturas embutidas Ticuna carregam automaticamente e área Miniaturas opera sem overflow (390x844)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = HourglassRepository(db: db);

        await repo.importBackupJson(
          jsonEncode({
            'congregation': {
              'id': 1,
              'number': 154484,
              'name': 'Ticuna - Santo Antônio do Içá AM',
            },
            'publishers': [
              {'id': 1, 'firstname': 'Danilo', 'lastname': 'Rick'},
            ],
          }),
        );
        final seeded = await repo.seedDefaultTicunaPublications();
        expect(seeded.coversSeeded, true);
        for (final id in const [
          'pub_tsfr',
          'pub_tfam',
          'pub_tdth',
          'pub_lffi',
          'pub_g19_2',
          'pub_wp21_2',
        ]) {
          expect(
            HourglassS28PdfService.isValidRasterImage(
              seeded.thumbnailBytesFor(id),
            ),
            true,
            reason: 'Capa padrão embutida ausente para $id',
          );
        }

        await tester.pumpWidget(_wrapHubScreen(db));
        await tester.pumpAndSettle();

        final pubTab = find.text('Publicações');
        await tester.ensureVisible(pubTab);
        await tester.tap(pubTab);
        await tester.pumpAndSettle();

        final thumbsSeg = find.text('Miniaturas').first;
        await tester.ensureVisible(thumbsSeg);
        await tester.tap(thumbsSeg);
        await tester.pumpAndSettle();

        expect(find.text('Central de Miniaturas & Capas'), findsOneWidget);
        expect(find.text('Enviar Foto do Logo'), findsOneWidget);
        expect(find.textContaining('de 29 com capa própria'), findsWidgets);
        expect(tester.takeException(), isNull);

        final thumbsList = find.byKey(const ValueKey('pub_thumbs_list'));
        await tester.drag(thumbsList, const Offset(0, -260));
        await tester.pumpAndSettle();
        final missingChip = find.textContaining('Faltando (');
        expect(missingChip, findsOneWidget);
        await tester.tap(missingChip);
        await tester.pumpAndSettle();
        await tester.drag(thumbsList, const Offset(0, -180));
        await tester.pumpAndSettle();
        expect(find.textContaining('lff-TCN'), findsWidgets);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );

    test('Upgrade legado de hourglass-publications-v1 inclui Bíblia em Ticuna, Outras brochuras e Outros folhetos no S-28', () {
      final legacyJson = HourglassPublicationsSeed.createTicunaInitialState()
          .toJson(includeThumbnails: false);
      legacyJson.remove('fa_s28_include_outros_v1');
      final rawItems = (legacyJson['items'] as List)
          .cast<Map<String, dynamic>>()
          .map((m) {
            final copy = Map<String, dynamic>.from(m);
            if (copy['id'] == 'pub_bibles_outros' ||
                copy['id'] == 'pub_brochures_outros' ||
                copy['id'] == 'pub_tracts_outros') {
              copy['includeInS28'] = false;
              copy['reportName'] = 'Outros';
            }
            return copy;
          })
          .toList();
      legacyJson['items'] = rawItems;

      final upgraded = HourglassPublicationsState.fromJson(legacyJson);
      expect(upgraded.s28OutrosUpgraded, isTrue);
      final s28Nov = upgraded.buildS28Summary('2026-11');
      final rows = s28Nov.groupedRows.expand((g) => g.rows).toList();
      final ids = rows.map((r) => r.item.id).toSet();
      expect(ids, contains('pub_bibles_outros'));
      expect(ids, contains('pub_brochures_outros'));
      expect(ids, contains('pub_tracts_outros'));
      expect(
        rows
            .firstWhere((r) => r.item.id == 'pub_bibles_outros')
            .item
            .s28DisplayLabel,
        contains('Bíblia em Ticuna'),
      );
      expect(
        rows
            .firstWhere((r) => r.item.id == 'pub_tracts_outros')
            .item
            .s28DisplayLabel,
        'Outros folhetos',
      );
    });

    test('Etiquetas de designação S-13 (Campanha) aparecem no resumo, filtros feitos/faltam e PDF S-13 estilo SC', () async {
      final ws = HourglassWorkspace(
        congregation: const HourglassCongregation(
          id: 1,
          number: 154484,
          name: 'Ticuna - Santo Antônio do Içá AM',
        ),
        publishers: [
          const HourglassPublisher(
            id: 10,
            firstname: 'Eduardo',
            lastname: 'Veiga',
          ),
          const HourglassPublisher(
            id: 11,
            firstname: 'Rondenei',
            lastname: 'Araújo',
          ),
        ],
        territories: [
          HourglassTerritory(
            id: 1,
            number: 'B01',
            locality: 'Betânia',
            tags: const ['Betânia'],
          ),
          HourglassTerritory(
            id: 2,
            number: 'B02',
            locality: 'Betânia',
            tags: const ['Betânia'],
          ),
          HourglassTerritory(
            id: 3,
            number: 'B03',
            locality: 'Betânia',
            tags: const ['Betânia'],
            disabled: true,
          ),
        ],
        territoryRecords: [
          HourglassTerritoryRecord.fromJson({
            'id': 101,
            'territory_id': 1,
            'user_id': 10,
            'start': '2026-04-25',
            'end': '2026-04-25',
            'tags': [
              {'id': 501, 'name': 'Campanha', 'color': 'warning'},
            ],
          }),
          HourglassTerritoryRecord(
            id: 102,
            territoryId: 2,
            userId: 11,
            start: '2026-05-02',
            end: '2026-05-02',
          ),
        ],
      );

      expect(ws.availableTerritoryRecordTags, ['Campanha']);
      final summaries = ws.buildRecordTagCoverageSummaries(serviceYear: 2026);
      expect(summaries.length, 1);
      expect(summaries.first.tagName, 'Campanha');
      expect(summaries.first.workedTerritoriesCount, 1);
      expect(summaries.first.totalActiveTerritories, 2);
      expect(
        summaries.first.pendingTerritories.map((h) => h.territory.number),
        ['B02'],
      );

      final doneRows = ws.buildS13SheetRows(
        serviceYear: 2026,
        recordTagFilter: 'Campanha',
        recordTagPendingOnly: false,
      );
      expect(doneRows.map((r) => r.health.territory.number), ['B01']);

      final pendingRows = ws.buildS13SheetRows(
        serviceYear: 2026,
        recordTagFilter: 'Campanha',
        recordTagPendingOnly: true,
      );
      expect(pendingRows.map((r) => r.health.territory.number), ['B02']);

      final s13Pdf = await HourglassMapPdfService.generateS13SheetPdfBytes(
        ws,
        serviceYear: 2026,
      );
      expect(s13Pdf.length, greaterThan(1500));
      expect(String.fromCharCodes(s13Pdf.take(4)), '%PDF');
    });

    testWidgets(
      'Aba Territórios & S-13 exibe etiqueta Campanha na Folha S-13 e permite filtrar feitos/faltam sem overflow (390x844)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = HourglassRepository(db: db);

        await repo.importBackupJson(
          jsonEncode({
            'congregation': {
              'id': 1,
              'number': 154484,
              'name': 'Ticuna - Santo Antônio do Içá AM',
            },
            'publishers': [
              {'id': 10, 'firstname': 'Eduardo', 'lastname': 'Veiga'},
            ],
            'territories': [
              {
                'id': 1,
                'number': 'B01',
                'locality': 'Betânia',
                'tags': ['Betânia'],
              },
              {
                'id': 2,
                'number': 'B02',
                'locality': 'Betânia',
                'tags': ['Betânia'],
              },
            ],
            'territoryRecords': [
              {
                'id': 1,
                'territory_id': 1,
                'user_id': 10,
                'start': '2026-10-10',
                'end': '2026-10-18',
                'tags': ['Campanha'],
              },
            ],
          }),
          replace: true,
        );

        await tester.pumpWidget(_wrapHubScreen(db));
        await tester.pumpAndSettle();

        final terrTab = find.text('Territórios & S-13');
        await tester.ensureVisible(terrTab);
        await tester.tap(terrTab);
        await tester.pumpAndSettle();

        final s13Seg = find.text('Folha S-13 & Fechamento');
        await tester.ensureVisible(s13Seg);
        await tester.tap(s13Seg);
        await tester.pumpAndSettle();

        final downScrollable = find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .last;
        final campaignCardTitle = find.text(
          'Campanhas & Etiquetas de Designação S-13',
        );
        await tester.scrollUntilVisible(
          campaignCardTitle,
          200,
          scrollable: downScrollable,
        );
        await tester.pumpAndSettle();

        expect(campaignCardTitle, findsOneWidget);
        expect(find.text('Campanha'), findsWidgets);
        expect(find.textContaining('1/2 feitos'), findsOneWidget);

        final faltamBtn = find.widgetWithText(TextButton, 'Faltam');
        await tester.scrollUntilVisible(
          faltamBtn,
          150,
          scrollable: downScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(faltamBtn);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('B02'),
          200,
          scrollable: downScrollable,
        );
        expect(find.text('B02'), findsWidgets);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );

    test('Auditoria SC Report vs S-88, WhatsApp >=2026-06 com maioria nativa, Inventário Dec/2025, Patch/Rules JSON e Sugestão Espacial', () async {
      // 1. Reconciliação de canais: antes de 2026-06 sem WhatsApp; >= 2026-06 Zoom & WA maioria nativa; totais S-88 intactos.
      final apr = HourglassAttendanceRow.fromWeeklyCounts(
        month: '2026-04',
        midweekWeeks: [24, 26, 22, 25, null],
        weekendWeeks: [30, 32, 28, 34, null],
        channels: HourglassAttendanceChannels.fromWeekly(
          mwNativosWeeks: [12, 14, 10, 12, null],
          weNativosWeeks: [14, 16, 12, 16, null],
          mwHallTotalWeeks: [10, 10, 8, 10, null],
          mwHallNativosWeeks: [4, 4, 2, 4, null],
          mwZoomTotalWeeks: [10, 12, 10, 10, null],
          mwZoomNativosWeeks: [4, 6, 4, 4, null],
          mwWhatsappTotalWeeks: [4, 4, 4, 5, null],
          mwWhatsappNativosWeeks: [4, 4, 4, 4, null],
          weHallTotalWeeks: [12, 12, 10, 14, null],
          weHallNativosWeeks: [6, 6, 4, 6, null],
          weZoomTotalWeeks: [12, 14, 12, 14, null],
          weZoomNativosWeeks: [5, 7, 5, 7, null],
          weWhatsappTotalWeeks: [6, 6, 6, 6, null],
          weWhatsappNativosWeeks: [3, 3, 3, 3, null],
        ),
      );
      final jun = HourglassAttendanceRow.fromWeeklyCounts(
        month: '2026-06',
        midweekWeeks: [39, 36, 40, 41, null],
        weekendWeeks: [67, 52, 44, 41, null],
        channels: HourglassAttendanceChannels.fromWeekly(
          mwNativosWeeks: [12, 12, 12, 11, null],
          weNativosWeeks: [28, 14, 14, 12, null],
          mwHallTotalWeeks: [18, 14, 16, 17, null],
          mwHallNativosWeeks: [5, 4, 4, 4, null],
          mwZoomTotalWeeks: [13, 14, 16, 14, null],
          mwZoomNativosWeeks: [5, 6, 6, 5, null],
          mwWhatsappTotalWeeks: [8, 8, 8, 10, null],
          mwWhatsappNativosWeeks: [2, 2, 2, 2, null],
          weHallTotalWeeks: [26, 22, 18, 17, null],
          weHallNativosWeeks: [6, 4, 4, 4, null],
          weZoomTotalWeeks: [20, 18, 14, 12, null],
          weZoomNativosWeeks: [19, 8, 7, 5, null],
          weWhatsappTotalWeeks: [21, 12, 12, 12, null],
          weWhatsappNativosWeeks: [3, 2, 3, 3, null],
        ),
      );

      final reconciled =
          HourglassAttendanceSheetParser.reconcileChannelMajorityAndPreJuneWhatsapp(
            [apr, jun],
          );
      final aprRec = reconciled.firstWhere((r) => r.month == '2026-04');
      final junRec = reconciled.firstWhere((r) => r.month == '2026-06');

      // Pre-June WhatsApp zerado/removido (consolidado no Zoom) & S-88 intacto
      expect(aprRec.mwWeeks, apr.mwWeeks);
      expect(aprRec.weWeeks, apr.weWeeks);
      expect(aprRec.resolvedWeWhatsappTotalAvg, isNull);
      expect(aprRec.resolvedMwWhatsappTotalAvg, isNull);
      expect(aprRec.resolvedWeZoomTotalAvg, closeTo(19.0, 0.01));
      expect(aprRec.resolvedWeekendNativesAvg, closeTo(14.5, 0.01));

      // Zoom & WA pós-junho mantêm maioria nativa e somas idênticas ao S-88/Nativos
      for (var i = 0; i < 4; i++) {
        final zTot = junRec.channels.weZoomTotalWeeks[i]!;
        final zNat = junRec.channels.weZoomNativosWeeks[i]!;
        final wTot = junRec.channels.weWhatsappTotalWeeks[i]!;
        final wNat = junRec.channels.weWhatsappNativosWeeks[i]!;
        expect(zNat * 2, greaterThan(zTot));
        expect(wNat * 2, greaterThan(wTot));
        expect(
          (junRec.channels.weHallNativosWeeks[i] ?? 0) + zNat + wNat,
          jun.channels.weNativosWeeks[i],
        );
      }
      expect(junRec.weWeeks, jun.weWeeks);

      // 2. Canonical S-88 vs SC Report com base histórica 23.8 / 6 + regras JSON
      final sheetWithCap =
          HourglassAttendanceSheetParser.applyDefaultTicunaSheet([jun]);
      final junDefault = sheetWithCap.firstWhere((r) => r.month == '2026-06');
      // Garante que 07/06/2026 não sofre truncamento artificial em 12
      expect(junDefault.resolvedWeekendNativesAvg, greaterThan(12.0));

      final wsBase = HourglassWorkspace(
        publishers: [
          for (var i = 1; i <= 18; i++)
            HourglassPublisher(
              id: i,
              firstname: 'Pub',
              lastname: '$i',
              pioneerId: i <= 2 ? 1 : null,
              status: 'Active',
              tags: i <= 6 ? ['Ticuna'] : ['Brasileiro'],
            ),
        ],
        monthlyTotals: [
          HourglassMonthlyTotal(
            month: '2026-06',
            pub: const HourglassMonthlyTierStat(active: 24, count: 22),
            reg: const HourglassMonthlyTierStat(active: 2, count: 2),
            spec: const HourglassMonthlyTierStat(active: 2, count: 2),
          ),
          HourglassMonthlyTotal(
            month: '2026-11',
            pub: const HourglassMonthlyTierStat(active: 16, count: 15),
            reg: const HourglassMonthlyTierStat(active: 2, count: 2),
            spec: const HourglassMonthlyTierStat(active: 2, count: 2),
          ),
        ],
        attendance: [junRec],
        territories: [
          HourglassTerritory(
            id: 1,
            number: 'C01',
            locality: 'Centro',
            tags: ['Cidade'],
            boundariesJson: HourglassTerritory.encodeMultiPolygonJson([
              const [
                GeoPointLatLng(-3.1200, -67.9450),
                GeoPointLatLng(-3.1200, -67.9400),
                GeoPointLatLng(-3.1150, -67.9400),
                GeoPointLatLng(-3.1150, -67.9450),
              ],
            ]),
          ),
          HourglassTerritory(
            id: 2,
            number: 'B01',
            locality: 'Betânia',
            tags: ['Betânia'],
            boundariesJson: HourglassTerritory.encodeMultiPolygonJson([
              const [
                GeoPointLatLng(-3.1400, -67.9600),
                GeoPointLatLng(-3.1400, -67.9550),
                GeoPointLatLng(-3.1350, -67.9550),
                GeoPointLatLng(-3.1350, -67.9600),
              ],
            ]),
          ),
        ],
      );

      final sc = wsBase.buildCircuitOverseerSummary(
        startMonthKey: '2026-06',
        endMonthKey: '2026-11',
      );
      expect(sc.activePublishersCount, 18);
      expect(sc.avgPeriodRosterTotal, 28.0);
      // Visitantes = Sábado (51) - Base do período (28) = 23 (e não 51 - 18 = 33)
      expect(sc.estimatedNonPublisherWeekendVisitors, closeTo(23.0, 0.1));

      final pdfBytes =
          await HourglassPdfService.generateCircuitOverseerVisitPdfBytes(
            wsBase,
            startMonthKey: '2026-06',
            endMonthKey: '2026-11',
          );
      expect(pdfBytes.length, greaterThan(2000));
      expect(
        wsBase.rules.effectiveScReportTitle,
        'RELATÓRIO VISITA DO SUPERINTENDENTE DE CIRCUITO',
      );

      // 3. Inventário Dec/2025 preserva 2026-09 (S-28) e 2026-11 (atual)
      final seedPreDec25 = HourglassPublicationsState(
        initialized: true,
        dec2025Reconciled: false,
        items: HourglassPublicationsSeed.createTicunaInitialState().items
            .where((i) => i.id != 'pub_fg')
            .toList(),
        months: const [
          HourglassPublicationMonthReport(
            month: '2025-12',
            linesByPubId: {
              'pub_lff': HourglassPublicationMonthlyLine(
                publicationId: 'pub_lff',
                received: 1,
                closingStock: 10,
              ),
            },
          ),
          HourglassPublicationMonthReport(
            month: '2026-09',
            linesByPubId: {
              'pub_lff': HourglassPublicationMonthlyLine(
                publicationId: 'pub_lff',
                closingStock: 99,
              ),
            },
          ),
          HourglassPublicationMonthReport(
            month: '2026-11',
            linesByPubId: {
              'pub_lff': HourglassPublicationMonthlyLine(
                publicationId: 'pub_lff',
                closingStock: 77,
              ),
            },
          ),
        ],
      );
      final decRec = HourglassPublicationsSeed.reconcileDec2025IfNeeded(
        seedPreDec25,
      );
      expect(decRec.dec2025Reconciled, isTrue);
      expect(decRec.items.any((i) => i.id == 'pub_fg'), isTrue);
      final decMonth = decRec.months.firstWhere((m) => m.month == '2025-12');
      expect(decMonth.linesByPubId['pub_lff']?.closingStock, 54);
      expect(decMonth.linesByPubId['pub_fg']?.closingStock, 5);
      expect(decMonth.linesByPubId['pub_ld']?.closingStock, 19);
      expect(decMonth.linesByPubId['pub_lffi']?.closingStock, 96);
      expect(decMonth.linesByPubId['pub_lmd']?.closingStock, 10);
      expect(decMonth.linesByPubId['pub_jwcd9']?.closingStock, 0);
      expect(decMonth.linesByPubId['pub_jwcd10']?.closingStock, 487);
      expect(decMonth.linesByPubId['pub_inv']?.closingStock, 278);
      expect(decMonth.linesByPubId['pub_tracts_outros']?.closingStock, 13768);
      expect(decMonth.linesByPubId['pub_g18_2']?.closingStock, 632);
      expect(decMonth.linesByPubId['pub_g18_3']?.closingStock, 0);
      expect(decMonth.linesByPubId['pub_wp19_2']?.closingStock, 566);
      expect(decMonth.linesByPubId['pub_wp20_2']?.closingStock, 4022);
      expect(decMonth.linesByPubId['pub_wp21_1']?.closingStock, 54);
      expect(
        decRec.months
            .firstWhere((m) => m.month == '2026-09')
            .linesByPubId['pub_lff']
            ?.closingStock,
        99,
      );
      expect(
        decRec.months
            .firstWhere((m) => m.month == '2026-11')
            .linesByPubId['pub_lff']
            ?.closingStock,
        77,
      );

      // 4. Patch JSON universal + Rules Engine + Sugestão espacial
      final patched = HourglassPortService.applyJsonImport(
        wsBase,
        jsonEncode({
          'rules': {
            'scReportTitle': 'RELATÓRIO CUSTOMIZADO DE VISITA',
            'regularPioneerAnnualQuota': 450,
            'whatsappStartMonth': '2026-06',
            'scCustomNotes': 'Nota automática via JSON',
          },
          'territoryAddressPatches': [
            {
              'line1': 'Rua Nova Centro, 45',
              'city': 'Santo Antônio do Içá',
              'lat': -3.1175,
              'lon': -67.9425,
            },
          ],
        }),
      );
      expect(
        patched.rules.effectiveScReportTitle,
        'RELATÓRIO CUSTOMIZADO DE VISITA',
      );
      expect(patched.rules.regularPioneerAnnualQuota, 450);
      expect(patched.territoryAddresses.length, 1);
      expect(patched.territoryAddresses.first.territoryId, 1);

      final matches = patched.recommendTerritoriesForLocation(
        latitude: -3.1175,
        longitude: -67.9425,
      );
      expect(matches.first.territory.number, 'C01');
      expect(matches.first.isInsidePolygon, isTrue);
    });

    testWidgets(
      'Widget Hub (390x844): Cadastrar Novo Endereço com sugestão por localização e Editor/Exclusão S-13',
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
        await repo.importBackupJson(
          jsonEncode({
            'congregation': {'id': 1, 'number': 154484, 'name': 'Ticuna'},
            'publishers': [
              {'id': 10, 'firstname': 'Eduardo', 'lastname': 'Veiga'},
            ],
            'territories': [
              {
                'id': 1,
                'number': 'C01',
                'locality': 'Centro',
                'tags': ['Cidade'],
                'boundaries': HourglassTerritory.encodeMultiPolygonJson([
                  const [
                    GeoPointLatLng(-3.1200, -67.9450),
                    GeoPointLatLng(-3.1200, -67.9400),
                    GeoPointLatLng(-3.1150, -67.9400),
                    GeoPointLatLng(-3.1150, -67.9450),
                  ],
                ]),
              },
            ],
            'territoryRecords': [
              {
                'id': 1,
                'territory_id': 1,
                'user_id': 10,
                'start': '2026-10-10',
                'end': '2026-10-18',
                'tags': ['Campanha'],
              },
            ],
          }),
          replace: true,
        );

        await tester.pumpWidget(_wrapHubScreen(db));
        await tester.pumpAndSettle();

        final terrTab = find.text('Territórios & S-13');
        await tester.ensureVisible(terrTab);
        await tester.tap(terrTab);
        await tester.pumpAndSettle();

        // 1. Abre Cadastrar Novo Endereço, preenche rua + lat/lon dentro do polígono de C01 e insere na sugestão
        final addAddrBtn = find.text('End.').first;
        await tester.ensureVisible(addAddrBtn);
        await tester.tap(addAddrBtn);
        await tester.pumpAndSettle();

        expect(find.text('Cadastrar Novo Endereço + Sugestão'), findsOneWidget);
        await tester.enterText(
          find.widgetWithText(TextField, 'Rua / Endereço *'),
          'Av. Getúlio Vargas, 88',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Latitude'),
          '-3.1175',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Longitude'),
          '-67.9425',
        );
        await tester.pumpAndSettle();

        final insertSugBtn = find.text('Inserir na sugestão (C01)');
        expect(insertSugBtn, findsOneWidget);
        await tester.ensureVisible(insertSugBtn);
        await tester.tap(insertSugBtn);
        await tester.pumpAndSettle();

        final afterInsert = await repo.loadWorkspace();
        expect(
          afterInsert.territoryAddresses.any(
            (a) =>
                a.territoryId == 1 &&
                a.line1.contains('Av. Getúlio Vargas, 88'),
          ),
          isTrue,
        );
        expect(tester.takeException(), isNull);

        // Aguarda eventual SnackBar inferior desaparecer antes de tocar no chip inferior do cartão
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        // 2. Abre Histórico / Editor S-13 e aciona o diálogo de edição + exclusão
        final s13Chip = find.text('1 S-13 · Editar').first;
        await tester.ensureVisible(s13Chip);
        await tester.pumpAndSettle();
        await tester.tap(s13Chip);
        await tester.pumpAndSettle();

        expect(find.text('Histórico S-13 · C01'), findsOneWidget);
        await tester.tap(find.byTooltip('Editar ou excluir este S-13').first);
        await tester.pumpAndSettle();

        expect(find.textContaining('Editar Registro S-13'), findsOneWidget);
        await tester.tap(find.widgetWithText(TextButton, 'Excluir'));
        await tester.pumpAndSettle();
        expect(find.text('Excluir registro S-13?'), findsOneWidget);
        await tester.tap(
          find.widgetWithText(FilledButton, 'Confirmar Exclusão'),
        );
        await tester.pumpAndSettle();

        final afterDelete = await repo.loadWorkspace();
        expect(afterDelete.territoryRecords, isEmpty);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      },
    );
  });
}
