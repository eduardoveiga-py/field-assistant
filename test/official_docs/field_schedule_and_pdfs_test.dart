import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/appointments/ministry_schedule_policy.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_repository.dart';
import 'package:ministerio_pessoal/knowledge/knowledge_manager.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_manager.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_models.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_pdf_generator.dart';
import 'package:ministerio_pessoal/official_docs/field_schedule_presets.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/official_documents_screen.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group(
    'Programação Mensal de Campo — Padrão PDF, Edição, Territórios e 7 Estilos',
    () {
      test('Geração mensal usa padrão semanal do PDF, marca feriados/eventos oficiais, clona e funde territórios Hourglass', () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);

        final hgRepo = HourglassRepository(db: db);
        await hgRepo.importBackupJson(
          jsonEncode({
            'congregation': {
              'id': 1,
              'number': 123,
              'name': 'Congregação Teste',
            },
            'territories': [
              {
                'id': 10,
                'number': 'HG-99',
                'locality': 'Lago Grande',
                'disabled': false,
                'tags': [],
              },
            ],
            'territoryRecords': [],
            'territoryAddresses': [],
          }),
        );
        final hgWs = await hgRepo.loadWorkspace();

        final mgr = FieldScheduleManager(db: db);
        final eventAppt = AppointmentEntry(
          id: 'appt-visita-sc',
          title: '[Evento Teocrático] Visita do Viajante',
          startTime: DateTime(2026, 12, 8, 8, 0),
          endTime: DateTime(2026, 12, 13, 20, 0),
          durationMinutes: 720,
          blockCategory: MinistrySchedulePolicy.categoryOfficialBanner,
          isProvisional: false,
          revision: 1,
          status: 'pendente',
          createdAt: DateTime(2026, 11, 1),
          updatedAt: DateTime(2026, 11, 1),
        );

        final docDec = await mgr.generateMonthSchedule(
          year: 2026,
          month: 12,
          hourglassWorkspace: hgWs,
          agendaAppointments: [eventAppt],
          markHolidays: true,
          suggestIdleTerritories: true,
        );

        expect(docDec.mainHeading, equals('TORÜ PURACÜ | DEZẼBRUARÜ 2026 GU'));
        expect(
          docDec.regions.map((r) => r.name),
          containsAll(['Betânia', 'Cidade', 'Lago Grande', 'Zoom']),
        );
        expect(docDec.entries.length, greaterThan(50));

        // Verifica feriado de Natal (25/12/2026) marcado automaticamente
        final christmasRows = docDec.entries
            .where((e) => e.dateIso == '2026-12-25')
            .toList();
        expect(christmasRows, isNotEmpty);
        expect(christmasRows.first.isHolidayOrSpecial, isTrue);
        expect(christmasRows.first.subLabel, contains('Natal'));

        // Verifica evento oficial da Agenda (08/12/2026) detectado
        final visitRows = docDec.entries
            .where((e) => e.dateIso == '2026-12-08')
            .toList();
        expect(visitRows, isNotEmpty);
        expect(visitRows.first.isHolidayOrSpecial, isTrue);
        expect(visitRows.first.subLabel, contains('Visita do Viajante'));

        // Clona para Janeiro 2027 preservando horários/dirigentes e detectando Confraternização Universal (01/01)
        final docJan = await mgr.duplicateToMonth(
          docDec,
          targetYear: 2027,
          targetMonth: 1,
        );
        expect(docJan.mainHeading, equals('TORÜ PURACÜ | JANEIRO 2027 GU'));
        final jan1Rows = docJan.entries
            .where((e) => e.dateIso == '2027-01-01')
            .toList();
        expect(jan1Rows, isNotEmpty);
        expect(jan1Rows.first.subLabel, contains('Confraternização Universal'));

        // Pequeno cadastro de territórios + fusão com Hourglass
        await mgr.upsertCompactTerritory(
          const CompactTerritoryItem(
            id: 'ter-custom-1',
            code: 'B99',
            locality: 'Betânia Nova',
            regionId: 'betania',
            defaultDepartureLocation: 'Porto Betânia',
          ),
        );
        final unified = await mgr.loadCompactTerritories(
          hourglassWorkspace: hgWs,
        );
        expect(unified.any((t) => t.code == 'B99'), isTrue);
        expect(unified.any((t) => t.code == 'HG-99'), isTrue);

        // Programações e templates NÃO vazam na lista normal da Base de Conhecimento
        final km = KnowledgeManager(db: db);
        expect(await km.watchNotes().first, isEmpty);
      });

      test(
        'Todos os 7 estilos de PDF geram bytes %PDF válidos com glifos Ticuna',
        () async {
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);

          final mgr = FieldScheduleManager(db: db);
          final doc = await mgr.generateMonthSchedule(
            year: 2026,
            month: 12,
            customCongregationSubtitle: 'Congregação Teste Ticuna',
          );

          for (final style in FieldSchedulePdfStyle.values) {
            final pdfBytes = await FieldSchedulePdfGenerator.generatePdfBytes(
              doc.copyWith(styleId: style.id),
            );
            expect(
              pdfBytes.length,
              greaterThan(2500),
              reason: 'Estilo ${style.id} deve gerar PDF válido não vazio',
            );
            expect(
              utf8.decode(pdfBytes.sublist(0, 4)),
              equals('%PDF'),
              reason: 'Estilo ${style.id} deve ter cabeçalho %PDF',
            );
          }

          // Garante exatamente 7 estilos (Oficial A4 padrão + Cartão Largo paginado + 5 variações)
          expect(FieldSchedulePdfStyle.values.length, equals(7));
          expect(
            FieldSchedulePdfStyle.values.first,
            equals(FieldSchedulePdfStyle.ticunaOfficialA4),
          );
          expect(
            FieldSchedulePdfStyle.values[1],
            equals(FieldSchedulePdfStyle.ticunaOfficial),
          );
          expect(doc.styleId, equals('ticuna_official_a4'));
          expect(FieldSchedulePresets.ticunaMonths[11], equals('DEZẼBRUARÜ'));
        },
      );

      testWidgets(
        'OfficialDocumentsScreen alterna entre Cartas/Atas e Programação de Campo com geração automática',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);

          await tester.pumpWidget(
            ProviderScope(
              overrides: [databaseProvider.overrideWithValue(db)],
              child: const MaterialApp(home: OfficialDocumentsScreen()),
            ),
          );
          await tester.pumpAndSettle();

          // Modo inicial Cartas, Pautas & Atas funciona normalmente
          expect(find.byKey(const Key('btn_new_official_doc')), findsOneWidget);

          // Alterna para Programação de Campo
          await tester.tap(find.text('Programação de Campo'));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('btn_new_field_schedule')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('btn_field_schedule_territories')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('btn_field_schedule_template')),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const Key('btn_new_field_schedule')));
          await tester.pumpAndSettle();
          expect(
            find.text('Gerar Programação Mensal de Campo'),
            findsOneWidget,
          );

          await tester.tap(find.text('Gerar Mês'));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('btn_field_schedule_export_pdf')),
            findsOneWidget,
          );
          expect(find.byKey(const Key('btn_add_schedule_row')), findsOneWidget);

          // Abre Pequeno Cadastro de Territórios e fecha
          await tester.tap(
            find.byKey(const Key('btn_field_schedule_territories')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Pequeno Cadastro de Territórios'), findsOneWidget);
          await tester.tap(find.text('Fechar'));
          await tester.pumpAndSettle();

          // Abre Adicionar Saída
          await tester.tap(find.byKey(const Key('btn_add_schedule_row')));
          await tester.pumpAndSettle();
          expect(find.text('Adicionar Saída de Campo'), findsOneWidget);
          await tester.tap(find.text('Cancelar'));
          await tester.pumpAndSettle();

          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(milliseconds: 50));
        },
      );
    },
  );
}
