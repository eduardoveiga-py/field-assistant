import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';

void main() {
  test('orderAddressesByNearestRoute with startFromFirst keeps first address and chains nearest neighbor', () {
    final addrA = HourglassTerritoryAddress(
      id: 1,
      territoryId: 10,
      line1: 'Start South',
      latitude: -4.2500,
      longitude: -69.9400,
    );
    final addrB = HourglassTerritoryAddress(
      id: 2,
      territoryId: 10,
      line1: 'Far North',
      latitude: -4.2100,
      longitude: -69.9400,
    );
    final addrC = HourglassTerritoryAddress(
      id: 3,
      territoryId: 10,
      line1: 'Near Start',
      latitude: -4.2480,
      longitude: -69.9400,
    );

    final fromFirst = HourglassWorkspace.orderAddressesByNearestRoute([
      addrA,
      addrB,
      addrC,
    ], startFromFirst: true);
    expect(fromFirst.map((a) => a.id).toList(), [1, 3, 2]);
    expect(fromFirst.map((a) => a.sortOrder).toList(), [1, 2, 3]);

    final fromNorth = HourglassWorkspace.orderAddressesByNearestRoute([
      addrA,
      addrB,
      addrC,
    ]);
    expect(fromNorth.first.id, 2);
  });
}
