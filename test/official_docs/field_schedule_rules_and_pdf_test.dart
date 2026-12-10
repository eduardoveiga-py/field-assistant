import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_repository.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_sc_visit_models.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_manager.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_models.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_pdf_generator.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_presets.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_template_models.dart';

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

      // Renderiza todos os 7 modelos PDF sem erro e salva amostras das opções 1 e 2
      for (final st in FieldSchedulePdfStyle.values) {
        final Uint8List pdf = await FieldSchedulePdfGenerator.generatePdfBytes(
          doc.copyWith(includeBottomIllustrations: false),
          overrideStyle: st,
        );
        expect(pdf.length, greaterThan(1500));
        expect(utf8.decode(pdf.take(5).toList()), '%PDF-');
        if (st == FieldSchedulePdfStyle.ticunaOfficialA4 ||
            st == FieldSchedulePdfStyle.ticunaOfficial) {
          final rawStr = latin1.decode(pdf);
          final pageCount = RegExp(r'/Type\s*/Page(?:\s|>|/)')
              .allMatches(rawStr)
              .length;
          expect(
            pageCount,
            greaterThanOrEqualTo(2),
            reason: 'Estilo ${st.id} deve paginar em múltiplas páginas',
          );
          final scratch = Directory(
            'C:/Users/vanes/.gemini/antigravity/brain/0398e017-87d5-453f-9162-2d292c52f86e/scratch',
          );
          if (!scratch.existsSync()) scratch.createSync(recursive: true);
          final outName = st == FieldSchedulePdfStyle.ticunaOfficialA4
              ? 'verify_ticuna_official_a4_sample.pdf'
              : 'verify_ticuna_official_sample.pdf';
          File('${scratch.path}/$outName').writeAsBytesSync(pdf);
        }
      }
    });

    test('Puxa Visita SC salva no banco automaticamente (hourglassWorkspace=null), evita repetir territórios do mês anterior e sugere Lago Grande S-13', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final hgRepo = HourglassRepository(db: db);
      final manager = FieldScheduleManager(db: db);

      final ws = HourglassWorkspace(
        congregation: const HourglassCongregation(
          name: 'Ticunagawa Santo Antonio do Iça arü Yaõgüü̃tücumü',
        ),
        territories: [
          HourglassTerritory(
            id: 1,
            number: 'TAU-01',
            locality: 'Cidade',
            meetingPointPt: 'Casa do irmão Nahun',
            meetingPointTicuna: 'Nahunpatawa',
          ),
          HourglassTerritory(
            id: 2,
            number: 'SAE-01',
            locality: 'Cidade',
            meetingPointPt: 'Salão do Reino',
            meetingPointTicuna: 'Ngutaque\'epataü̃wa',
          ),
          HourglassTerritory(
            id: 3,
            number: 'SJ-01',
            locality: 'Cidade',
            meetingPointPt: 'Em frente a casa do Altair',
            meetingPointTicuna: 'Altairpatape\'ewa',
          ),
          HourglassTerritory(
            id: 301,
            number: 'MU-01',
            locality: 'Cidade',
            meetingPointPt: 'Praça da Matriz',
            meetingPointTicuna: 'Praçawa',
          ),
          HourglassTerritory(
            id: 302,
            number: 'PLA-02',
            locality: 'Cidade',
            meetingPointPt: 'Praça Leão',
            meetingPointTicuna: 'Praça Leão',
          ),
          HourglassTerritory(
            id: 303,
            number: 'SFC-02',
            locality: 'Cidade',
            meetingPointPt: 'Salão do Reino',
            meetingPointTicuna: 'Ngutaque\'epataü̃wa',
          ),
          HourglassTerritory(
            id: 4,
            number: 'B04',
            locality: 'Betânia',
            meetingPointPt: 'Casa do Eduardo',
            meetingPointTicuna: 'Eduardopatawa',
          ),
          HourglassTerritory(
            id: 5,
            number: 'B09',
            locality: 'Betânia',
            meetingPointPt: 'Casa do Eduardo',
            meetingPointTicuna: 'Eduardopatawa',
          ),
          HourglassTerritory(
            id: 6,
            number: 'B14',
            locality: 'Betânia',
            meetingPointPt: 'Casa da Marna',
            meetingPointTicuna: 'Marnapatawa',
          ),
          HourglassTerritory(
            id: 7,
            number: 'LG-01',
            locality: 'Lago Grande',
            meetingPointPt: 'Casa do Rodrigo (Lago Grande)',
            meetingPointTicuna: 'Rodrigopatawa',
          ),
          HourglassTerritory(
            id: 8,
            number: 'LG-04',
            locality: 'Lago Grande',
            meetingPointPt: 'Casa do Rodrigo (Lago Grande)',
            meetingPointTicuna: 'Rodrigopatawa',
          ),
        ],
        territoryRecords: const [
          // TAU-01 trabalhado em Jan -> Fevereiro NÃO deve repetir se SJ-01 estiver livre
          HourglassTerritoryRecord(
            id: 11,
            territoryId: 1,
            userId: 1,
            start: '2026-10-01',
            end: '2026-10-15',
          ),
          // LG-04 mais antigo que LG-01 (nunca trabalhado tem prioridade, depois o mais antigo)
          HourglassTerritoryRecord(
            id: 12,
            territoryId: 7,
            userId: 1,
            start: '2026-12-01',
            end: '2026-12-20',
          ),
        ],
        scVisits: [
          HourglassScVisitSchedule(
            id: 'sc-visit-jan',
            title: 'Visita Jan 2027',
            tuesdayStartIso: '2027-01-26',
            circuitOverseerName: 'Patrick Silva',
            fieldItems: const [
              HourglassScFieldItem(
                id: 'sc-f1',
                weekday: DateTime.wednesday,
                time: '08:00',
                modality: 'Casa em casa com SC',
                location: 'Casa do Eduardo',
                conductor: 'Patrick Silva',
                territory: 'B09',
              ),
              HourglassScFieldItem(
                id: 'sc-f2',
                weekday: DateTime.thursday,
                time: '08:00',
                modality: 'TPL',
                location: 'Praça Central',
                conductor: 'Patrick Silva',
              ),
            ],
            studyArrangements: const [
              HourglassScStudyArrangement(
                id: 'sc-s1',
                weekday: DateTime.wednesday,
                time: '15:00',
                modality: 'Estudo Bíblico',
                studentOrHouseholder: 'Mateus',
                addressOrLocation: 'Betânia',
                instructorOrCompanion: 'Eduardo',
              ),
            ],
            createdAt: DateTime(2027, 1, 1),
            updatedAt: DateTime(2027, 1, 1),
          ),
        ],
      );
      await hgRepo.saveWorkspace(ws);

      // 1. Chama passando hourglassWorkspace=null (simulando aba recém-aberta sem Hourglass montado)
      final janDoc = await manager.generateMonthSchedule(
        year: 2027,
        month: 1,
        suggestIdleTerritories: true,
      );

      // Valida que puxou as saídas de campo, TPL e estudos da Visita SC do banco!
      final jan27 = janDoc.entries
          .where((e) => e.dateIso == '2027-01-27')
          .toList();
      expect(jan27.any((e) => e.activityPt == 'Casa em casa com SC'), isTrue);
      expect(
        jan27.any((e) => e.activityPt.contains('Estudo Bíblico: Mateus')),
        isTrue,
      );
      final jan28 = janDoc.entries
          .where((e) => e.dateIso == '2027-01-28')
          .toList();
      expect(
        jan28.any((e) => e.activityPt == 'TPL' && e.territory == 'TPL'),
        isTrue,
      );

      // Semana 3 diferenciada (Lago Grande: Casa em casa) deve sugerir território LG-*!
      final lagoH2H = janDoc.entries
          .where(
            (e) =>
                e.regionId == 'lago_grande' &&
                e.activityPt.toLowerCase().contains('casa em casa'),
          )
          .toList();
      expect(lagoH2H, isNotEmpty);
      expect(lagoH2H.any((e) => e.territory.startsWith('LG-')), isTrue);

      // 2. Gera Fevereiro e garante que não começa repetindo exatamente o primeiro par de Janeiro quando outro S-13 está livre
      final febDoc = await manager.generateMonthSchedule(
        year: 2027,
        month: 2,
        suggestIdleTerritories: true,
      );
      final janFirstCidade = janDoc.entries
          .firstWhere(
            (e) =>
                e.regionId == 'cidade' &&
                e.activityPt.toLowerCase().contains('casa em casa') &&
                e.territory.isNotEmpty,
          )
          .territory;
      final febFirstCidade = febDoc.entries
          .firstWhere(
            (e) =>
                e.regionId == 'cidade' &&
                e.activityPt.toLowerCase().contains('casa em casa') &&
                e.territory.isNotEmpty,
          )
          .territory;
      expect(febFirstCidade, isNot(equals(janFirstCidade)));
    });

    test('Importação, exportação JSON/HTML, persistência customizada e geração PDF desacoplada', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final manager = FieldScheduleManager(db: db);
      final doc = await manager.generateMonthSchedule(year: 2026, month: 12);
      expect(doc.styleId, equals('ticuna_official_a4'));

      // 1. Payload desacoplado preserva semanas, dias e acentos Ticuna
      final payload = FieldScheduleRenderPayload.fromDocument(doc);
      expect(payload.weeks, isNotEmpty);
      expect(payload.meta.legend.length, greaterThanOrEqualTo(4));
      expect(payload.meta.title.contains('DEZẼBRUARÜ'), isTrue);

      // 2. Round-trip JSON do modelo oficial A4 + customização
      final baseTpl = FieldSchedulePdfTemplate.officialA4Default();
      final editedTpl = baseTpl.copyWith(
        id: 'ticuna_official_a4', // testa proteção contra colisão com built-in
        name: 'Circuito Personalizado A4',
        colors: baseTpl.colors.copyWith(headerStartHex: '#1E3A8A'),
        typography: baseTpl.typography.copyWith(titlePt: 19.5),
        marginTopMm: 12.5,
      );
      final roundTripped = FieldSchedulePdfTemplate.parseJson(
        editedTpl.toPrettyJson(),
      );
      expect(roundTripped.name, equals('Circuito Personalizado A4'));
      expect(roundTripped.colors.headerStartHex, equals('#1E3A8A'));
      expect(roundTripped.typography.titlePt, equals(19.5));
      expect(roundTripped.marginTopMm, equals(12.5));
      expect(roundTripped.isBuiltIn, isFalse);

      // JSON inválido deve lançar FormatException clara
      expect(
        () => FieldSchedulePdfTemplate.parseJson('{}'),
        throwsFormatException,
      );

      // 3. Persistência no SQLite e proteção de ID
      final savedTpl = await manager.saveCustomPdfTemplate(roundTripped);
      expect(savedTpl.id, isNot(equals('ticuna_official_a4')));
      expect(savedTpl.id.startsWith('custom_'), isTrue);

      final loadedList = await manager.loadCustomPdfTemplates();
      expect(loadedList.map((e) => e.id), contains(savedTpl.id));

      // Não aparece na busca comum de notas da Base de Conhecimento
      final nonOfficialNotes = await db.select(db.knowledgeNotes).get();
      final tplRow = nonOfficialNotes.firstWhere((n) => n.id == savedTpl.id);
      expect(
        tplRow.category,
        equals(FieldScheduleManager.categoryCustomPdfTemplate),
      );

      // 4. Gera PDF com modelo customizado + HTML exportável
      final customPdf = await FieldSchedulePdfGenerator.generatePdfBytes(
        doc.copyWith(styleId: savedTpl.id, includeBottomIllustrations: false),
        overrideTemplate: savedTpl,
      );
      expect(utf8.decode(customPdf.take(5).toList()), '%PDF-');
      final rawPages = RegExp(r'/Type\s*/Page(?:\s|>|/)')
          .allMatches(latin1.decode(customPdf))
          .length;
      expect(rawPages, greaterThanOrEqualTo(2));

      // 5. Gera também amostra real COM ilustração final para inspeção visual A4
      final a4WithIllust = await FieldSchedulePdfGenerator.generatePdfBytes(
        doc.copyWith(
          styleId: 'ticuna_official_a4',
          includeBottomIllustrations: true,
        ),
      );
      expect(utf8.decode(a4WithIllust.take(5).toList()), '%PDF-');
      final scratch = Directory(
        'C:/Users/vanes/.gemini/antigravity/brain/0398e017-87d5-453f-9162-2d292c52f86e/scratch',
      );
      if (!scratch.existsSync()) scratch.createSync(recursive: true);
      File('${scratch.path}/verify_ticuna_official_a4_full.pdf')
          .writeAsBytesSync(a4WithIllust);

      final html = FieldScheduleHtmlExporter.exportHtml(payload, savedTpl);
      expect(html, contains('<!DOCTYPE html>'));
      expect(html, contains('size: A4 portrait'));
      expect(html, contains('thead { display: table-header-group;'));
      expect(html, contains('.final-closing'));
      expect(html, contains('NGUNEÜ̃'));

      // 6. Exclusão lógica funciona
      await manager.deleteCustomPdfTemplate(savedTpl.id);
      final afterDelete = await manager.loadCustomPdfTemplates();
      expect(afterDelete.any((e) => e.id == savedTpl.id), isFalse);
    });
  });
}
