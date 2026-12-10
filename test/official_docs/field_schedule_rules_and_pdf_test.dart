import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_sc_visit_models.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_manager.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_models.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_pdf_generator.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_presets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Field Schedule Rules, Week Splitting & Ticuna PDF', () {
    test('weekIndexInMonth mantém Terça a Domingo sempre na mesma semana', () {
      // Dezembro 2026: Terça 8 .. Domingo 13 = Semana 2; 29..31 = Semana 5
      expect(FieldSchedulePresets.weekIndexInMonth(DateTime(2026, 12, 8)), 2);
      expect(FieldSchedulePresets.weekIndexInMonth(DateTime(2026, 12, 13)), 2);
      expect(FieldSchedulePresets.weekIndexInMonth(DateTime(2026, 12, 15)), 3);
      expect(FieldSchedulePresets.weekIndexInMonth(DateTime(2026, 12, 20)), 3);
      expect(FieldSchedulePresets.weekIndexInMonth(DateTime(2026, 12, 29)), 5);

      // Janeiro 2027: Visita do SC Terça 26 .. Domingo 31 ficam TODAS na Semana 5
      for (var d = 26; d <= 31; d++) {
        expect(
          FieldSchedulePresets.weekIndexInMonth(DateTime(2027, 1, d)),
          5,
          reason: 'Dia $d/01/2027 deve permanecer na Semana 5',
        );
      }
    });

    test('Geração aplica Quintas TPL, sub-partes Sexta, repetição Sáb/Dom, rodízio Dom Betânia, SC Visit e Locais PT/Ticuna', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final manager = FieldScheduleManager(db: db);

      final territories = [
        HourglassTerritory(
          id: 1,
          number: 'TAU-01',
          locality: 'Cidade',
          meetingPointPt: 'Casa do irmão Nahun',
          meetingPointTicuna: 'Nahunpatawa',
          tags: const ['Cidade'],
        ),
        HourglassTerritory(
          id: 2,
          number: 'TAU-02',
          locality: 'Cidade',
          meetingPointPt: 'Casa do irmão Nahun',
          meetingPointTicuna: 'Nahunpatawa',
          tags: const ['Cidade'],
        ),
        HourglassTerritory(
          id: 3,
          number: 'SAE-01',
          locality: 'Cidade',
          meetingPointPt: 'Salão do Reino',
          meetingPointTicuna: 'Ngutaque\'epataü̃wa',
          tags: const ['Cidade'],
        ),
        HourglassTerritory(
          id: 4,
          number: 'PLA-01',
          locality: 'Cidade',
          meetingPointPt: 'Praça Leão',
          meetingPointTicuna: 'Praça Leão',
          tags: const ['Cidade'],
        ),
        HourglassTerritory(
          id: 5,
          number: 'B04',
          locality: 'Betânia',
          meetingPointPt: 'Casa do Eduardo',
          meetingPointTicuna: 'Eduardopatawa',
          tags: const ['Betânia'],
        ),
        HourglassTerritory(
          id: 6,
          number: 'B05',
          locality: 'Betânia',
          meetingPointPt: 'Casa da Marna',
          meetingPointTicuna: 'Marnapatawa',
          tags: const ['Betânia'],
        ),
        HourglassTerritory(
          id: 7,
          number: 'B09',
          locality: 'Betânia',
          meetingPointPt: 'Casa do Eduardo',
          meetingPointTicuna: 'Eduardopatawa',
          tags: const ['Betânia'],
        ),
        HourglassTerritory(
          id: 8,
          number: 'B14',
          locality: 'Betânia',
          meetingPointPt: 'Casa da Marna',
          meetingPointTicuna: 'Marnapatawa',
          tags: const ['Betânia'],
        ),
      ];

      final hgWs = HourglassWorkspace(
        publishers: const [
          HourglassPublisher(id: 10, firstname: 'Danilo', lastname: 'Silva'),
          HourglassPublisher(id: 20, firstname: 'Eduardo', lastname: 'Veiga'),
        ],
        fsGroups: const [
          HourglassFsGroup(id: 1, name: 'Grupo Betânia 1', overseerId: 10),
          HourglassFsGroup(id: 2, name: 'Grupo Cidade 2', overseerId: 20),
        ],
        territories: territories,
        territoryRecords: const [
          // SAE-01 e PLA-01 trabalhados recentemente, deixando TAU-01 / TAU-02 mais antigos!
          HourglassTerritoryRecord(
            id: 101,
            territoryId: 3,
            userId: 10,
            start: '2026-12-01',
            end: '2026-12-10',
          ),
          HourglassTerritoryRecord(
            id: 102,
            territoryId: 4,
            userId: 10,
            start: '2026-12-12',
            end: '2026-12-20',
          ),
        ],
        scVisits: [
          HourglassScVisitSchedule(
            id: 'visit-jan-2027',
            title: 'Visita Jan 2027',
            tuesdayStartIso: '2027-01-26',
            circuitOverseerName: 'Ir. Patrick',
            createdAt: DateTime(2027, 1, 1),
            updatedAt: DateTime(2027, 1, 1),
          ),
        ],
      );

      final doc = await manager.generateMonthSchedule(
        year: 2027,
        month: 1,
        hourglassWorkspace: hgWs,
        suggestIdleTerritories: true,
        markHolidays: true,
      );

      // 1ª Quinta (07/01/2027) e Última Quinta (28/01/2027) devem ser TPL
      final jan07 = doc.entries
          .where((e) => e.dateIso == '2027-01-07')
          .toList();
      final jan28 = doc.entries
          .where((e) => e.dateIso == '2027-01-28')
          .toList();
      expect(jan07.any((e) => e.activityPt == 'TPL'), isTrue);
      expect(jan28.any((e) => e.activityPt == 'TPL'), isTrue);

      // Sexta 01/01 17:15 Cidade junta sub-partes TAU-01 / TAU-02 e puxa local PT/Ticuna!
      final jan01FriCity = doc.entries.firstWhere(
        (e) =>
            e.dateIso == '2027-01-01' &&
            e.time == '17:15' &&
            e.regionId == 'cidade',
      );
      expect(jan01FriCity.territory, 'TAU-01 / TAU-02');
      expect(jan01FriCity.locationPt, 'Casa do irmão Nahun');
      expect(jan01FriCity.locationTicuna, 'Nahunpatawa');

      // Semana 1 Domingo 03/01 deve ser "Todos Juntos" na Betânia (09:00, sem Cidade)
      final jan03Sun = doc.entries
          .where((e) => e.dateIso == '2027-01-03')
          .toList();
      expect(jan03Sun.length, 1);
      expect(jan03Sun.first.regionId, 'betania');
      expect(jan03Sun.first.highlightBadge, contains('Todos Juntos'));
      expect(jan03Sun.first.time, '09:00');

      // Domingo seguinte (10/01) deve ter Betânia + Cidade
      final jan10Sun = doc.entries
          .where((e) => e.dateIso == '2027-01-10')
          .toList();
      expect(jan10Sun.any((e) => e.regionId == 'betania'), isTrue);
      expect(jan10Sun.any((e) => e.regionId == 'cidade'), isTrue);

      // Semana 5 (Visita do SC sem itens cadastrados) exibe o banner esperado
      final jan26 = doc.entries
          .where((e) => e.dateIso == '2027-01-26')
          .toList();
      expect(
        jan26.any(
          (e) => e.subLabel.contains(
            'Semana da Visita do Superintendente de Circuito',
          ),
        ),
        isTrue,
      );

      // Tradução canônica Ticuna presente
      expect(
        jan01FriCity.activityTicuna,
        FieldSchedulePresets.ticunaHouseToHouse,
      );

      // Renderiza todos os 6 modelos PDF sem erro
      for (final st in FieldSchedulePdfStyle.values) {
        final Uint8List pdf = await FieldSchedulePdfGenerator.generatePdfBytes(
          doc.copyWith(includeBottomIllustrations: false),
          overrideStyle: st,
        );
        expect(pdf.length, greaterThan(1500));
        expect(utf8.decode(pdf.take(5).toList()), '%PDF-');
      }
    });
  });
}
