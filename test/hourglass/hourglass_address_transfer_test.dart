import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('transferManyTerritoryAddresses moves selected addresses preserving order, tags, DNC, GPS, and notes', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = HourglassRepository(db: db);

    final ws = HourglassWorkspace(
      congregation: const HourglassCongregation(name: 'Teste', number: 1),
      territories: [
        HourglassTerritory(id: 1, number: 'SFC-01', locality: 'Cidade'),
        HourglassTerritory(id: 2, number: 'SFC-02', locality: 'Cidade'),
      ],
      territoryAddresses: [
        HourglassTerritoryAddress(
          id: 10,
          territoryId: 1,
          sortOrder: 1,
          line1: 'Rua A, 1',
          name: 'Ana',
          latitude: -3.101,
          longitude: -67.951,
        ),
        HourglassTerritoryAddress(
          id: 11,
          territoryId: 1,
          sortOrder: 2,
          line1: 'Rua B, 2',
          notes: 'Portão azul',
          dnc: true,
          tagObjects: const [HourglassTerritoryTag(id: 1, name: 'DNC')],
          latitude: -3.102,
          longitude: -67.952,
        ),
        HourglassTerritoryAddress(
          id: 12,
          territoryId: 1,
          sortOrder: 3,
          line1: 'Rua C, 3',
          latitude: -3.103,
          longitude: -67.953,
        ),
        HourglassTerritoryAddress(
          id: 20,
          territoryId: 2,
          sortOrder: 1,
          line1: 'Rua Destino, 9',
        ),
      ],
    );
    await repo.saveWorkspace(ws);

    final moved = await repo.transferManyTerritoryAddresses(
      addressIds: [12, 11],
      targetTerritoryId: 2,
    );
    expect(moved, 2);

    final reloaded = await repo.loadWorkspace();
    final t1 = reloaded.territoryAddresses
        .where((a) => a.territoryId == 1)
        .toList();
    final t2 =
        reloaded.territoryAddresses.where((a) => a.territoryId == 2).toList()
          ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    expect(t1.map((a) => a.id).toList(), [10]);
    expect(t2.map((a) => a.id).toList(), [20, 11, 12]);
    expect(t2.map((a) => a.sortOrder).toList(), [1, 2, 3]);

    final movedB = t2.firstWhere((a) => a.id == 11);
    expect(movedB.dnc, isTrue);
    expect(movedB.notes, 'Portão azul');
    expect(movedB.tags, contains('DNC'));
    expect(movedB.latitude, closeTo(-3.102, 1e-6));

    await expectLater(
      repo.transferManyTerritoryAddresses(
        addressIds: [10],
        targetTerritoryId: 999,
      ),
      throwsArgumentError,
    );
  });
}
