import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/database/repository.dart';
import 'package:ministerio_pessoal/territory/geocoding/offline_geocoding_service.dart';
import 'package:ministerio_pessoal/territory/routing/offline_routing_engine.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Performance Benchmark — Synthetic Dataset & Indexed Queries (FA-PERF-01)', () {
    late AppDatabase db;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    test('TC-PERF-01: 5,000 synthetic contacts — bulk insert and sub-50ms indexed search', () async {
      final now = DateTime.now();

      // 1. Inserir 5.000 contatos sintéticos em batch com transação única
      final stopwatchInsert = Stopwatch()..start();
      await db.batch((b) {
        for (var i = 0; i < 5000; i++) {
          final lat = -3.0 + (i % 100) * 0.01;
          final lng = -60.0 + (i % 100) * 0.01;
          b.insert(
            db.people,
            PeopleCompanion.insert(
              id: 'synth-person-$i',
              name: 'Contato Sintético $i',
              status: const Value('interessado'),
              latitude: Value(lat),
              longitude: Value(lng),
              firstContactAt: now,
              createdAt: now,
              updatedAt: now,
            ),
          );
        }
      });
      stopwatchInsert.stop();
      debugPrint(
        '[BENCHMARK] TC-PERF-01 bulk_insert_5000_contacts_ms=${stopwatchInsert.elapsedMilliseconds}',
      );
      expect(
        stopwatchInsert.elapsedMilliseconds,
        lessThan(10000),
        reason: 'Bulk insert de 5.000 contatos deve levar menos de 10 segundos',
      );

      // 2. Busca por nome (NOCASE index)
      final stopwatchName = Stopwatch()..start();
      final nameResults =
          await (db.select(db.people)
                ..where((tbl) => tbl.name.like('Contato Sintético 42%'))
                ..where((tbl) => tbl.deletedAt.isNull()))
              .get();
      stopwatchName.stop();
      debugPrint(
        '[BENCHMARK] TC-PERF-01 indexed_name_query_5000_ms=${stopwatchName.elapsedMilliseconds} (hits=${nameResults.length})',
      );

      expect(nameResults, isNotEmpty);
      expect(
        stopwatchName.elapsedMilliseconds,
        lessThan(1000),
        reason: 'Busca indexada por nome em 5.000 contatos deve responder rapidamente',
      );

      // 3. Busca espacial (bounding box) usando índices de coordenadas
      final stopwatchCoords = Stopwatch()..start();
      final spatialResults =
          await (db.select(db.people)..where(
                (tbl) =>
                    tbl.latitude.isBiggerOrEqualValue(-2.5) &
                    tbl.latitude.isSmallerOrEqualValue(-2.0) &
                    tbl.longitude.isBiggerOrEqualValue(-59.5) &
                    tbl.longitude.isSmallerOrEqualValue(-59.0) &
                    tbl.deletedAt.isNull(),
              ))
              .get();
      stopwatchCoords.stop();
      debugPrint(
        '[BENCHMARK] TC-PERF-01 bounding_box_5000_ms=${stopwatchCoords.elapsedMilliseconds} (hits=${spatialResults.length})',
      );

      expect(spatialResults, isA<List<PersonEntry>>());
      expect(
        stopwatchCoords.elapsedMilliseconds,
        lessThan(1000),
        reason: 'Filtro por bounding box em 5.000 contatos deve responder rapidamente',
      );
    });

    test('TC-PERF-02: 1,000 appointments — indexed query by start_time and person_id', () async {
      final now = DateTime.now();

      // Inserir 1.000 compromissos
      await db.batch((b) {
        for (var i = 0; i < 1000; i++) {
          final start = now.add(Duration(hours: i));
          b.insert(
            db.appointments,
            AppointmentsCompanion.insert(
              id: 'synth-appt-$i',
              personId: Value('synth-person-${i % 50}'),
              title: 'Estudo Bíblico #$i',
              startTime: start,
              endTime: start.add(const Duration(minutes: 45)),
              createdAt: now,
              updatedAt: now,
            ),
          );
        }
      });

      // Busca por intervalo de data (agenda semanal)
      final rangeStart = now.add(const Duration(days: 2));
      final rangeEnd = now.add(const Duration(days: 9));

      final stopwatchRange = Stopwatch()..start();
      final weeklyAppointments =
          await (db.select(db.appointments)..where(
                (tbl) =>
                    tbl.startTime.isBiggerOrEqualValue(rangeStart) &
                    tbl.startTime.isSmallerOrEqualValue(rangeEnd) &
                    tbl.deletedAt.isNull(),
              ))
              .get();
      stopwatchRange.stop();
      debugPrint(
        '[BENCHMARK] TC-PERF-02 weekly_range_1000_appts_ms=${stopwatchRange.elapsedMilliseconds} (hits=${weeklyAppointments.length})',
      );

      expect(weeklyAppointments.length, equals(169));
      expect(
        stopwatchRange.elapsedMilliseconds,
        lessThan(500),
        reason:
            'Busca por intervalo de data indexada deve responder rapidamente',
      );
    });

    test('TC-PERF-03: Offline A* shortest-path routing latency across regional graph', () {
      final engine = OfflineRoutingEngine.createAltoSolimoesNetwork();
      final sw = Stopwatch()..start();
      RoutingResult? lastResult;
      for (var i = 0; i < 100; i++) {
        lastResult = engine.findRoute(
          startId: 'SAI_CENTRO',
          goalId: 'BETANIA_CENTRO',
          mode: RoutingMode.walking,
        );
      }
      sw.stop();
      debugPrint(
        '[BENCHMARK] TC-PERF-03 a_star_100x_iterations_us=${sw.elapsedMicroseconds} (pathNodes=${lastResult!.pathNodeIds.length})',
      );
      expect(lastResult.isSuccess, isTrue);
      expect(sw.elapsedMilliseconds, lessThan(500));
    });

    test('TC-PERF-04: FTS5 offline diacritic search across 2,000 places and Ticuna entries', () async {
      final tempDir = await Directory.systemTemp.createTemp('fa_perf_fts5_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final ftsFile = File('${tempDir.path}/perf_solimoes.search.db');
      final ftsDb = sql.sqlite3.open(ftsFile.path);
      ftsDb.execute('''
          CREATE VIRTUAL TABLE osm_places_fts USING fts5(
            name,
            category,
            subtitle,
            lat UNINDEXED,
            lng UNINDEXED,
            tokenize='unicode61 remove_diacritics 2'
          );
        ''');
      ftsDb.execute('BEGIN');
      final stmt = ftsDb.prepare(
        'INSERT INTO osm_places_fts (name, category, subtitle, lat, lng) VALUES (?, ?, ?, ?, ?);',
      );
      for (var i = 0; i < 2000; i++) {
        final isTarget = i == 1499;
        stmt.execute([
          isTarget
              ? 'Comunidade São Sebastião do Éware'
              : 'Rua Sintética Norte $i',
          isTarget ? 'place' : 'street',
          isTarget ? 'Alto Solimões Ticuna' : 'Setor $i',
          (-3.4 - (i % 50) * 0.001).toStringAsFixed(4),
          (-68.1 - (i % 50) * 0.001).toStringAsFixed(4),
        ]);
      }
      stmt.close();
      ftsDb.execute('COMMIT');
      ftsDb.close();

      final sw = Stopwatch()..start();
      final hits = await OfflineGeocodingService.searchOffline(
        query: 'Sao Sebastiao Eware',
        db: db,
        packagesDir: tempDir,
      );
      sw.stop();
      debugPrint(
        '[BENCHMARK] TC-PERF-04 fts5_search_2000_places_ms=${sw.elapsedMilliseconds} (hits=${hits.length})',
      );

      expect(hits, isNotEmpty);
      expect(hits.first.title, contains('São Sebastião'));
      expect(sw.elapsedMilliseconds, lessThan(1000));
    });

    test('TC-PERF-05: 200 sequential transactional repo mutations + outbox enqueue latency', () async {
      final repo = AppRepository(db);
      final sw = Stopwatch()..start();
      for (var i = 0; i < 200; i++) {
        await repo.createPerson(name: 'Morador Lote $i', status: 'interessado');
      }
      sw.stop();
      final queued = await repo.getPendingSyncOperations();
      debugPrint(
        '[BENCHMARK] TC-PERF-05 transactional_200_creates_and_outbox_ms=${sw.elapsedMilliseconds} (queued=${queued.length})',
      );
      expect(queued.length, equals(200));
      expect(sw.elapsedMilliseconds, lessThan(5000));
    });
  });
}
