import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_export_service.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';

void main() {
  HourglassWorkspace buildSampleWorkspace({
    List<HourglassTerritory>? territories,
    List<HourglassTerritoryAddress>? addresses,
    List<HourglassTerritoryRecord>? records,
    List<HourglassAttendanceRow>? attendance,
  }) {
    return HourglassWorkspace(
      congregation: const HourglassCongregation(
        id: 1,
        name: 'Tabatinga Central',
      ),
      publishers: const [
        HourglassPublisher(id: 10, firstname: 'João', lastname: 'Silva'),
      ],
      territories:
          territories ??
          [
            HourglassTerritory(
              id: 1,
              number: 'T-01',
              locality: 'Cidade',
              meetingPointPt: 'Praça Central',
              meetingPointTicuna: 'Kuma',
              tagObjects: const [
                HourglassTerritoryTag(id: 1, name: 'Cidade', category: 'terr'),
              ],
            ),
          ],
      territoryAddresses:
          addresses ??
          [
            HourglassTerritoryAddress(
              id: 100,
              territoryId: 1,
              line1: 'Rua Principal, 10',
              latitude: -4.23,
              longitude: -69.94,
              raw: const {
                'fa_added_at': '2026-10-01',
                'fa_added_month': '2026-10',
                'fa_worked_record_id': 500,
                'fa_worked_at': '2026-12-20T10:00:00Z',
              },
            ),
          ],
      territoryRecords:
          records ??
          const [
            HourglassTerritoryRecord(
              id: 500,
              territoryId: 1,
              userId: 10,
              start: '2026-12-01',
            ),
          ],
      attendance:
          attendance ??
          const [
            HourglassAttendanceRow(
              month: '2026-12',
              attendanceGroupId: 0,
              mwWeeks: [80, 85, null, null, null],
              weWeeks: [95, 100, null, null, null],
              mwTotal: 165,
              mwCount: 2,
              mwAvg: 82.5,
              weTotal: 195,
              weCount: 2,
              weAvg: 97.5,
              raw: {
                'fa_channels': {
                  'mwNativos': 30,
                  'mwZoomTotal': 20,
                  'mwWhatsappTotal': 10,
                },
                'fa_meeting_log': [
                  {'date': '2026-12-03', 'zoom': 20},
                ],
              },
            ),
          ],
    );
  }

  group('HourglassExportService', () {
    test(
      'clean export strips FA extensions and exports attendance totals only',
      () {
        final ws = buildSampleWorkspace();
        final jsonStr = HourglassExportService.exportCleanHourglassJson(ws);
        final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;

        expect(decoded.containsKey('faPublications'), isFalse);
        expect(decoded.containsKey('faScVisits'), isFalse);
        expect(decoded.containsKey('rules'), isFalse);

        final attList = ((decoded['attendance'] as Map)['attendance'] as List)
            .cast<Map>();
        expect(attList.length, 1);
        final row = attList.first;
        expect(row['mw1'], 80);
        expect(row['mw2'], 85);
        expect(row['mwTotal'], 165);
        expect(row['weTotal'], 195);
        expect(row.containsKey('fa_channels'), isFalse);
        expect(row.containsKey('fa_meeting_log'), isFalse);

        final terr = (decoded['territories'] as List).first as Map;
        expect(terr.containsKey('meetingPointPt'), isFalse);
        expect(terr.containsKey('meetingPointTicuna'), isFalse);

        final addr = (decoded['territoryAddresses'] as List).first as Map;
        expect(addr.containsKey('fa_added_at'), isFalse);
        expect(addr.containsKey('fa_added_month'), isFalse);
        expect(addr.containsKey('fa_worked_record_id'), isFalse);
        expect(addr.containsKey('fa_worked_at'), isFalse);
      },
    );

    test('diff report detects attendance, new/updated cards, addresses, checkouts and checkins', () {
      final baseWs = buildSampleWorkspace();
      final baseline = HourglassSyncBaseline.fromWorkspace(baseWs);

      final updatedWs = buildSampleWorkspace(
        territories: [
          HourglassTerritory(
            id: 1,
            number: 'T-01',
            locality: 'Cidade Centro',
            tagObjects: const [
              HourglassTerritoryTag(id: 1, name: 'Cidade', category: 'terr'),
            ],
          ),
          HourglassTerritory(id: 2, number: 'T-02', locality: 'Betânia'),
        ],
        addresses: [
          HourglassTerritoryAddress(
            id: 100,
            territoryId: 1,
            line1: 'Rua Principal, 10',
            lastWorked: '2026-12-21',
          ),
          HourglassTerritoryAddress(
            id: 101,
            territoryId: 2,
            line1: 'Av. Beira Rio, 5',
            latitude: -4.24,
            longitude: -69.95,
          ),
        ],
        records: const [
          HourglassTerritoryRecord(
            id: 500,
            territoryId: 1,
            userId: 10,
            start: '2026-12-01',
            end: '2026-12-22',
          ),
          HourglassTerritoryRecord(
            id: 501,
            territoryId: 2,
            userId: 10,
            start: '2026-12-23',
          ),
        ],
        attendance: const [
          HourglassAttendanceRow(
            month: '2026-12',
            attendanceGroupId: 0,
            mwWeeks: [80, 85, 90, null, null],
            weWeeks: [95, 100, null, null, null],
          ),
        ],
      );

      final report = HourglassExportService.buildUpdateReport(
        updatedWs,
        baseline: baseline,
      );

      expect(report.hasChanges, isTrue);
      expect(report.attendanceUpdates.length, 1);
      expect(report.attendanceUpdates.first.mwTotal, 255);
      expect(report.newTerritories.map((t) => t.number), ['T-02']);
      expect(report.updatedTerritories.map((t) => t.number), ['T-01']);
      expect(report.newAddresses.map((a) => a.id), [101]);
      expect(report.updatedAddresses.map((a) => a.id), [100]);
      expect(report.checkins.map((r) => r.id), [500]);
      expect(report.checkouts.map((r) => r.id), [501]);

      final text = report.toReadableText();
      expect(text, contains('T-02'));
      expect(text, contains('SAÍDAS DE TERRITÓRIO'));
      expect(text, contains('ENTRADA'));
      expect(text, contains('APENAS os totais'));
    });
  });

  group('City territory worked checklist', () {
    test(
      'markWorkedInCycle toggles active cycle flag and preserves lastWorked',
      () {
        final addr = HourglassTerritoryAddress(
          id: 1,
          territoryId: 1,
          line1: 'Rua A, 12',
        );
        expect(addr.isWorkedInCycle(77), isFalse);

        final worked = addr.markWorkedInCycle(
          recordId: 77,
          worked: true,
          isoDate: '2026-12-23T14:00:00Z',
          workedByPublisherId: 10,
        );
        expect(worked.isWorkedInCycle(77), isTrue);
        expect(worked.isWorkedInCycle(78), isFalse);
        expect(worked.lastWorked, '2026-12-23');
        expect(worked.lastWorkedBy, 10);

        final unchecked = worked.markWorkedInCycle(recordId: 77, worked: false);
        expect(unchecked.isWorkedInCycle(77), isFalse);
        expect(unchecked.lastWorked, '2026-12-23');
      },
    );

    test('DNC address is never treated as worked in cycle', () {
      final dncAddr = HourglassTerritoryAddress(
        id: 2,
        territoryId: 1,
        line1: 'Rua B, 99',
        dnc: true,
      ).markWorkedInCycle(recordId: 77, worked: true);
      expect(dncAddr.isWorkedInCycle(77), isFalse);
    });
  });
}
