import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_publishers_pdf_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HourglassWorkspace buildSampleWorkspace() {
    return HourglassWorkspace(
      congregation: const HourglassCongregation(
        id: 1,
        name: 'Congregação Teste',
        number: 12345,
      ),
      fsGroups: const [
        HourglassFsGroup(
          id: 10,
          name: 'Grupo 1 — Centro',
          overseerId: 1,
          assistantId: 2,
          memberIds: [1, 2],
        ),
      ],
      publishers: const [
        HourglassPublisher(
          id: 1,
          firstname: 'Carlos',
          lastname: 'Silva',
          birth: '1980-05-14',
          baptism: '2000-09-20',
          cellphone: '(92) 99999-0001',
          email: 'carlos@exemplo.org',
          appt: 'elder',
          groupId: 10,
          emergencyContacts: [
            {
              'name': 'Ana Silva',
              'relation': 'Esposa',
              'phone': '(92) 99999-0002',
            },
          ],
          tags: ['Voluntário'],
          raw: {
            'fa_extra_tags': ['Voluntário'],
          },
          comments: 'Contato preferencial à noite.',
        ),
        HourglassPublisher(
          id: 2,
          firstname: 'Marcos',
          lastname: 'Souza',
          cellphone: '(92) 99999-0003',
          appt: 'ms',
          groupId: 10,
        ),
        HourglassPublisher(
          id: 3,
          firstname: 'Maria',
          lastname: 'Oliveira',
          homephone: '(92) 3333-0004',
          status: 'Regular Pioneer',
          raw: {'fa_no_group': true},
        ),
        HourglassPublisher(
          id: 4,
          firstname: 'José',
          lastname: 'Inativo',
          status: 'inactive',
          raw: {'fa_no_group': true},
        ),
      ],
      notPublishers: const [
        HourglassNotPublisher(
          id: 99,
          firstname: 'Pedro',
          lastname: 'Mudou',
          phone: '(92) 98888-7777',
          reason: 'Mudança',
        ),
      ],
    );
  }

  test(
    'generatePublishersDirectoryPdf produces valid non-empty PDF bytes',
    () async {
      final ws = buildSampleWorkspace();
      final bytes =
          await HourglassPublishersPdfService.generatePublishersDirectoryPdf(
            ws,
          );

      expect(bytes.length, greaterThan(1500));
      expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
    },
  );

  test('generatePublishersDirectoryPdf supports filtering to a single group and hiding optional sections', () async {
    final ws = buildSampleWorkspace();
    final bytes =
        await HourglassPublishersPdfService.generatePublishersDirectoryPdf(
          ws,
          onlyGroupId: 10,
          includeInactive: false,
          includeMovedOut: false,
          includeEmergencyContacts: false,
          includeDates: false,
          includeNotesAndTags: false,
        );

    expect(bytes.length, greaterThan(1000));
    expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
  });
}
