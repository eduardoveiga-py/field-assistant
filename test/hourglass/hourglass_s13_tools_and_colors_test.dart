import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/date_utils.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_repository.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_s13_tools.dart';

void main() {
  late AppDatabase db;
  late HourglassRepository repo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = HourglassRepository(db: db);
  });

  tearDown(() async {
    await db.close();
  });

  test('distinct default colors vary cleanly and respect custom overrides', () {
    final t1 = HourglassTerritory(id: 1, number: 'T-01');
    final t2 = HourglassTerritory(id: 2, number: 'T-02');
    final t3 = HourglassTerritory(id: 3, number: 'T-03');

    expect(t1.resolvedPolygonColorHex(), isNot(t2.resolvedPolygonColorHex()));
    expect(t2.resolvedPolygonColorHex(), isNot(t3.resolvedPolygonColorHex()));

    final custom = t1.copyWith(polygonColorHex: '#FF00AA');
    expect(custom.hasCustomPolygonColor, isTrue);
    expect(custom.resolvedPolygonColorHex(), '#FF00AA');

    final cleared = custom.copyWith(clearPolygonColor: true);
    expect(cleared.hasCustomPolygonColor, isFalse);
    expect(cleared.resolvedPolygonColorHex(), t1.resolvedPolygonColorHex());
  });

  test('HourglassS13Tools copies JSON/TSV and parses pasted markings accurately', () {
    final ws = HourglassWorkspace(
      publishers: const [
        HourglassPublisher(id: 10, firstname: 'João', lastname: 'Silva'),
      ],
      territories: [
        HourglassTerritory(
          id: 1,
          number: 'T-01',
          locality: 'Cidade',
          tags: const ['Cidade', 'Norte'],
        ),
        HourglassTerritory(id: 2, number: 'T-02', locality: 'Betânia'),
      ],
      territoryRecords: const [
        HourglassTerritoryRecord(
          id: 100,
          territoryId: 1,
          userId: 10,
          start: '2026-10-01',
          end: '2026-10-20',
          tags: ['Campanha'],
        ),
      ],
    );

    final jsonStr = HourglassS13Tools.exportS13ToJson(ws);
    final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
    expect(decoded['format'], 'field_assistant_s13_v1');
    final fromJson = HourglassS13Tools.parseS13PasteText(ws, jsonStr);
    expect(fromJson.detectedFormat, 'json');
    expect(fromJson.matchedEntries, hasLength(1));
    expect(fromJson.matchedEntries.first.territoryId, 1);
    expect(fromJson.matchedEntries.first.publisherId, 10);
    expect(fromJson.matchedEntries.first.tags, ['Campanha']);

    final tsvStr = HourglassS13Tools.exportS13ToTsv(ws);
    final fromTsv = HourglassS13Tools.parseS13PasteText(ws, tsvStr);
    expect(fromTsv.detectedFormat, 'tsv');
    expect(fromTsv.matchedEntries, hasLength(1));
    expect(fromTsv.matchedEntries.first.startIso, '2026-10-01');
    expect(fromTsv.matchedEntries.first.endIso, '2026-10-20');

    final piped =
        'T-02 | João Silva | 05/12/2026 | 20/12/2026 | Celebração\nT-99 | Maria | 01/12/2026';
    final fromPipe = HourglassS13Tools.parseS13PasteText(ws, piped);
    expect(fromPipe.matchedEntries, hasLength(1));
    expect(fromPipe.matchedEntries.first.territoryNumber, 'T-02');
    expect(fromPipe.matchedEntries.first.tags, ['Celebração']);
    expect(fromPipe.unmatchedTerritories, ['T-99']);
  });

  test('HourglassRepository clone, merge, distinct colors, clear & undo S-13 backup', () async {
    final t1 = await repo.upsertTerritory(
      HourglassTerritory(
        id: 0,
        number: 'T-01',
        locality: 'Cidade',
        tags: const ['Cidade'],
        boundariesJson: HourglassTerritory.encodeMultiPolygonJson(const [
          [
            GeoPointLatLng(-4.24, -69.94),
            GeoPointLatLng(-4.24, -69.93),
            GeoPointLatLng(-4.25, -69.93),
          ],
        ]),
      ),
    );
    await repo.upsertTerritoryAddress(
      HourglassTerritoryAddress(
        id: 0,
        territoryId: t1.id,
        line1: 'Rua A, 10',
        latitude: -4.245,
        longitude: -69.935,
      ),
    );
    await repo.checkoutTerritory(
      territoryId: t1.id,
      userId: 1,
      startDate: DateTime(2026, 12, 1),
    );

    final cloned = await repo.cloneTerritory(
      sourceTerritoryId: t1.id,
      newNumber: 'T-01-B',
      clonePolygon: true,
      cloneAddresses: true,
      cloneTags: true,
      cloneRecords: false,
    );
    expect(cloned.number, 'T-01-B');
    expect(cloned.extractPolygons(), hasLength(1));
    expect(
      cloned.resolvedPolygonColorHex(),
      isNot(t1.resolvedPolygonColorHex()),
    );

    var ws = await repo.loadWorkspace();
    expect(
      ws.territoryAddresses.where((a) => a.territoryId == cloned.id),
      hasLength(1),
    );

    // Clear & Restore S-13 backup
    final removed = await repo.clearAllTerritoryRecords();
    expect(removed, 1);
    expect((await repo.loadWorkspace()).territoryRecords, isEmpty);
    expect(await repo.hasLastS13Backup(), isTrue);

    final restored = await repo.restoreLastS13Backup();
    expect(restored, 1);
    expect((await repo.loadWorkspace()).territoryRecords, hasLength(1));

    // Distinct colors & merge
    final recolored = await repo.assignDistinctColorsToAllTerritories();
    expect(recolored, 2);
    final merged = await repo.mergeTerritories(
      primaryTerritoryId: t1.id,
      secondaryTerritoryIds: [cloned.id],
    );
    expect(merged.extractPolygons(), hasLength(2));
    ws = await repo.loadWorkspace();
    expect(ws.territories, hasLength(1));
    expect(ws.territoryAddresses, hasLength(2));

    // Audit report
    final audit = HourglassS13Tools.buildTerritoryAudit(ws);
    expect(audit.duplicateAddressGroups, hasLength(1));
    expect(audit.missingPolygon, isEmpty);
  });

  test(
    'AppDateUtils.formatIsoToBr formats ISO dates to dd/MM/yyyy app-wide',
    () {
      expect(AppDateUtils.formatIsoToBr('2026-12-24'), '24/12/2026');
      expect(AppDateUtils.formatIsoToBr('2026-12-24T14:30:00Z'), '24/12/2026');
      expect(AppDateUtils.formatIsoToBr('24/12/2026'), '24/12/2026');
      expect(AppDateUtils.formatIsoToBr(''), '');
      expect(AppDateUtils.formatIsoToBr(null), '');
    },
  );

  test(
    'per-card S-13 copy, paste (with or without card code), clear and restore',
    () async {
      final t1 = await repo.upsertTerritory(
        HourglassTerritory(id: 0, number: 'T-01', locality: 'Cidade'),
      );
      final t2 = await repo.upsertTerritory(
        HourglassTerritory(id: 0, number: 'T-02', locality: 'Betânia'),
      );
      await repo.checkoutTerritory(
        territoryId: t1.id,
        userId: 1,
        startDate: DateTime(2026, 10, 1),
      );
      await repo.checkoutTerritory(
        territoryId: t2.id,
        userId: 2,
        startDate: DateTime(2026, 11, 1),
      );

      final ws = await repo.loadWorkspace();
      final preview = HourglassS13Tools.parseS13PasteTextForCard(
        ws,
        t1,
        'João Silva | 01/12/2026 | 20/12/2026 | Campanha\n05/12/2026 | 18/12/2026',
      );
      expect(preview.matchedEntries, hasLength(2));
      expect(
        preview.matchedEntries.every((e) => e.territoryId == t1.id),
        isTrue,
      );
      expect(preview.matchedEntries.first.startIso, '2026-12-01');
      expect(preview.matchedEntries.first.endIso, '2026-12-20');

      await repo.applyImportedRecordsForCard(
        territoryId: t1.id,
        records: [
          for (final e in preview.matchedEntries)
            HourglassTerritoryRecord(
              id: 0,
              territoryId: t1.id,
              userId: e.publisherId ?? 0,
              start: e.startIso,
              end: e.endIso,
              tags: e.tags,
            ),
        ],
        replaceExisting: true,
      );
      final afterPaste = await repo.loadWorkspace();
      expect(
        afterPaste.territoryRecords.where((r) => r.territoryId == t1.id),
        hasLength(2),
      );
      // T-02 untouched!
      expect(
        afterPaste.territoryRecords.where((r) => r.territoryId == t2.id),
        hasLength(1),
      );

      final removed = await repo.clearTerritoryRecordsForCard(t1.id);
      expect(removed, 2);
      final afterClear = await repo.loadWorkspace();
      expect(
        afterClear.territoryRecords.where((r) => r.territoryId == t1.id),
        isEmpty,
      );
      expect(
        afterClear.territoryRecords.where((r) => r.territoryId == t2.id),
        hasLength(1),
      );

      await repo.restoreLastS13Backup();
      final afterUndo = await repo.loadWorkspace();
      expect(
        afterUndo.territoryRecords.where((r) => r.territoryId == t1.id),
        hasLength(2),
      );
    },
  );
}
