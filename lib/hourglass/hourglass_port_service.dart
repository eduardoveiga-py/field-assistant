import 'dart:convert';

import 'hourglass_models.dart';
import 'hourglass_publications.dart';

class HourglassImportDiff {
  final int publishersAdded;
  final int publishersUpdated;
  final int territoriesAdded;
  final int territoriesUpdated;
  final int territoryRecordsAdded;
  final int territoryAddressesAdded;
  final int reportsAdded;
  final int attendanceMonthsAdded;
  final String congregationTitle;

  const HourglassImportDiff({
    required this.publishersAdded,
    required this.publishersUpdated,
    required this.territoriesAdded,
    required this.territoriesUpdated,
    required this.territoryRecordsAdded,
    required this.territoryAddressesAdded,
    required this.reportsAdded,
    required this.attendanceMonthsAdded,
    required this.congregationTitle,
  });

  int get totalChanges =>
      publishersAdded +
      publishersUpdated +
      territoriesAdded +
      territoriesUpdated +
      territoryRecordsAdded +
      territoryAddressesAdded +
      reportsAdded +
      attendanceMonthsAdded;
}

/// Serviço puro de Importação e Exportação Lossless para JSON do Hourglass.
class HourglassPortService {
  HourglassPortService._();

  static const Set<String> _recognizedKeys = {
    'congregation',
    'publishers',
    'notPublishers',
    'addresses',
    'fsGroups',
    'fs_groups',
    'fsgroups',
    'groups',
    'attendance',
    'reports',
    'monthlyTotals',
    'privileges',
    'userPrivileges',
    'territories',
    'territoryRecords',
    'territoryAddresses',
    'faPublications',
  };

  /// Interpreta um backup JSON completo do Hourglass com preservação lossless dos campos originais.
  static HourglassWorkspace parseBackupJson(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('O conteúdo JSON do Hourglass está vazio.');
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException catch (e) {
      throw FormatException('JSON inválido: ${e.message}');
    }

    if (decoded is! Map) {
      throw const FormatException(
        'Formato inválido: o arquivo do Hourglass deve conter um objeto JSON na raiz.',
      );
    }

    final root = Map<String, dynamic>.from(decoded);
    final hasAnyRecognizedKey = root.keys.any(_recognizedKeys.contains);
    if (!hasAnyRecognizedKey) {
      throw const FormatException(
        'Este JSON não contém nenhuma seção reconhecida do Hourglass (congregation, publishers, territories, reports ou attendance).',
      );
    }

    final congRaw = root['congregation'];
    final cong = congRaw is Map
        ? HourglassCongregation.fromJson(Map<String, dynamic>.from(congRaw))
        : const HourglassCongregation();

    final pubs = _mapList(root['publishers'], HourglassPublisher.fromJson);
    final notPubs = _mapList(
      root['notPublishers'],
      HourglassNotPublisher.fromJson,
    );
    final addrs = _rawMapList(root['addresses']);
    final fsGroups = _mapList(
      root['fsGroups'] ??
          root['fs_groups'] ??
          root['fsgroups'] ??
          root['groups'],
      HourglassFsGroup.fromJson,
    );

    var attRows = const <HourglassAttendanceRow>[];
    var attGroups = const <Map<String, dynamic>>[];
    final attRaw = root['attendance'];
    if (attRaw is Map) {
      attRows = _mapList(attRaw['attendance'], HourglassAttendanceRow.fromJson);
      attGroups = _rawMapList(attRaw['attendanceGroups']);
    } else if (attRaw is List) {
      attRows = _mapList(attRaw, HourglassAttendanceRow.fromJson);
    }

    final reports = _mapList(root['reports'], HourglassReport.fromJson);
    final monthlyTotals = _mapList(
      root['monthlyTotals'],
      HourglassMonthlyTotal.fromJson,
    );

    final privMap = <String, List<int>>{};
    final privRaw = root['privileges'];
    if (privRaw is Map) {
      privRaw.forEach((k, v) {
        if (v is List) {
          privMap[k.toString()] = v
              .whereType<num>()
              .map((n) => n.toInt())
              .toList();
        }
      });
    }

    final userPrivs = _rawMapList(root['userPrivileges']);
    final territories = _mapList(
      root['territories'],
      HourglassTerritory.fromJson,
    );
    final records = _mapList(
      root['territoryRecords'],
      HourglassTerritoryRecord.fromJson,
    );
    final tAddresses = _mapList(
      root['territoryAddresses'],
      HourglassTerritoryAddress.fromJson,
    );
    final pubRaw = root['faPublications'];
    final publications = pubRaw is Map
        ? HourglassPublicationsState.fromJson(Map<String, dynamic>.from(pubRaw))
        : const HourglassPublicationsState();

    return HourglassWorkspace(
      congregation: cong,
      publishers: pubs,
      notPublishers: notPubs,
      addresses: addrs,
      fsGroups: fsGroups,
      attendance: attRows,
      attendanceGroups: attGroups,
      reports: reports,
      monthlyTotals: monthlyTotals,
      privileges: privMap,
      userPrivileges: userPrivs,
      territories: territories,
      territoryRecords: records,
      territoryAddresses: tAddresses,
      publications: publications,
      lastImportedAt: DateTime.now(),
    );
  }

  static List<T> _mapList<T>(
    dynamic raw,
    T Function(Map<String, dynamic>) builder,
  ) {
    if (raw is! List) return const [];
    final out = <T>[];
    for (final item in raw) {
      if (item is Map) {
        out.add(builder(Map<String, dynamic>.from(item)));
      }
    }
    return out;
  }

  static List<Map<String, dynamic>> _rawMapList(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  /// Calcula prévia resumida de impacto antes de confirmar importação.
  static HourglassImportDiff computeDiff(
    HourglassWorkspace current,
    HourglassWorkspace incoming,
  ) {
    final curPubIds = current.publishers.map((e) => e.id).toSet();
    final pubsAdded = incoming.publishers
        .where((e) => !curPubIds.contains(e.id))
        .length;
    final pubsUpdated = incoming.publishers.length - pubsAdded;

    final curTerIds = current.territories.map((e) => e.id).toSet();
    final terAdded = incoming.territories
        .where((e) => !curTerIds.contains(e.id))
        .length;
    final terUpdated = incoming.territories.length - terAdded;

    final curRecIds = current.territoryRecords.map((e) => e.id).toSet();
    final recAdded = incoming.territoryRecords
        .where((e) => !curRecIds.contains(e.id))
        .length;

    final curAddrIds = current.territoryAddresses.map((e) => e.id).toSet();
    final addrAdded = incoming.territoryAddresses
        .where((e) => !curAddrIds.contains(e.id))
        .length;

    final curRepIds = current.reports.map((e) => e.id).toSet();
    final repAdded = incoming.reports
        .where((e) => !curRepIds.contains(e.id))
        .length;

    final curAttKeys = current.attendance
        .map((e) => '${e.month}_${e.attendanceGroupId}')
        .toSet();
    final attAdded = incoming.attendance
        .where((e) => !curAttKeys.contains('${e.month}_${e.attendanceGroupId}'))
        .length;

    final congName = incoming.congregation.name.trim().isNotEmpty
        ? '${incoming.congregation.name} (${incoming.congregation.number})'
        : 'Congregação';

    return HourglassImportDiff(
      publishersAdded: pubsAdded,
      publishersUpdated: pubsUpdated,
      territoriesAdded: terAdded,
      territoriesUpdated: terUpdated,
      territoryRecordsAdded: recAdded,
      territoryAddressesAdded: addrAdded,
      reportsAdded: repAdded,
      attendanceMonthsAdded: attAdded,
      congregationTitle: congName,
    );
  }

  /// Mescla duas bases do Hourglass por ID preservando registros existentes e incorporando novos/atualizados.
  static HourglassWorkspace mergeWorkspaces(
    HourglassWorkspace current,
    HourglassWorkspace incoming,
  ) {
    List<T> mergeById<T>(
      List<T> baseList,
      List<T> incList,
      int Function(T) idOf,
    ) {
      final map = <int, T>{for (final item in baseList) idOf(item): item};
      for (final item in incList) {
        map[idOf(item)] = item;
      }
      return map.values.toList();
    }

    List<HourglassAttendanceRow> mergeAttendance(
      List<HourglassAttendanceRow> baseList,
      List<HourglassAttendanceRow> incList,
    ) {
      final map = <String, HourglassAttendanceRow>{
        for (final r in baseList) '${r.month}_${r.attendanceGroupId}': r,
      };
      for (final r in incList) {
        final key = '${r.month}_${r.attendanceGroupId}';
        final prev = map[key];
        final preserved =
            (!r.channels.hasAnyData && prev != null && prev.channels.hasAnyData)
            ? r.copyWithChannels(prev.channels)
            : r;
        map[key] = preserved;
      }
      final list = map.values.toList()
        ..sort((a, b) => b.month.compareTo(a.month));
      return list;
    }

    List<HourglassPublisher> mergePublishers(
      List<HourglassPublisher> baseList,
      List<HourglassPublisher> incList,
    ) {
      final map = <int, HourglassPublisher>{for (final p in baseList) p.id: p};
      for (final inc in incList) {
        final prev = map[inc.id];
        if (prev != null) {
          final hasSp = inc.raw.containsKey('fa_special_pioneer');
          final hasNat = inc.raw.containsKey('fa_native_ticuna');
          final hasExtra = inc.raw.containsKey('fa_extra_tags');
          final hasNoGroupFlag = inc.raw.containsKey('fa_no_group');
          final keepUngrouped =
              !hasNoGroupFlag &&
              inc.groupId == null &&
              prev.isExplicitlyUngrouped;
          final mergedExtra = hasExtra
              ? inc.extraTags
              : (prev.extraTags.isNotEmpty
                    ? <String>[...prev.extraTags, ...inc.extraTags]
                    : inc.extraTags);
          map[inc.id] = inc.copyWith(
            clearGroupId: keepUngrouped,
            isSpecialPioneerOverride: hasSp
                ? (inc.raw['fa_special_pioneer'] as bool?)
                : (prev.raw['fa_special_pioneer'] as bool?),
            isNativeTicunaOverride: hasNat
                ? (inc.raw['fa_native_ticuna'] as bool?)
                : (prev.raw['fa_native_ticuna'] as bool?),
            extraTags: mergedExtra.isNotEmpty ? mergedExtra : null,
          );
        } else {
          map[inc.id] = inc;
        }
      }
      return map.values.toList();
    }

    List<HourglassFsGroup> mergeFsGroups(
      List<HourglassFsGroup> baseList,
      List<HourglassFsGroup> incList,
    ) {
      if (incList.isEmpty) {
        return List<HourglassFsGroup>.from(baseList);
      }
      final map = <int, HourglassFsGroup>{for (final g in baseList) g.id: g};
      final seenIds = <int>{};
      final out = <HourglassFsGroup>[];
      for (final inc in incList) {
        seenIds.add(inc.id);
        final prev = map[inc.id];
        if (prev != null && prev.raw['fa_group_override'] == true) {
          out.add(
            inc.copyWith(
              name: prev.name,
              overseerId: prev.overseerId,
              clearOverseerId: prev.overseerId == null,
              assistantId: prev.assistantId,
              clearAssistantId: prev.assistantId == null,
              memberIds: List<int>.from(prev.memberIds),
              raw: {...inc.raw, ...prev.raw, 'fa_group_override': true},
            ),
          );
        } else {
          out.add(inc);
        }
      }
      for (final base in baseList) {
        if (!seenIds.contains(base.id) &&
            base.raw['fa_group_override'] == true) {
          out.add(base);
        }
      }
      return out;
    }

    List<HourglassReport> mergeReports(
      List<HourglassReport> baseList,
      List<HourglassReport> incList,
    ) {
      String keyOf(HourglassReport r) =>
          r.id > 0 ? 'id:${r.id}' : 'u:${r.userId}_${r.year}_${r.month}';
      final map = <String, HourglassReport>{
        for (final r in baseList) keyOf(r): r,
      };
      for (final r in incList) {
        map[keyOf(r)] = r;
      }
      return map.values.toList();
    }

    List<HourglassMonthlyTotal> mergeTotals(
      List<HourglassMonthlyTotal> baseList,
      List<HourglassMonthlyTotal> incList,
    ) {
      final map = <String, HourglassMonthlyTotal>{
        for (final t in baseList) t.month: t,
      };
      for (final t in incList) {
        map[t.month] = t;
      }
      final list = map.values.toList()
        ..sort((a, b) => a.month.compareTo(b.month));
      return list;
    }

    final mergedPrivs = Map<String, List<int>>.from(current.privileges);
    incoming.privileges.forEach((k, v) {
      mergedPrivs[k] = List<int>.from(v);
    });

    final mergedCong =
        incoming.congregation.id != 0 ||
            incoming.congregation.name.trim().isNotEmpty
        ? incoming.congregation
        : current.congregation;

    return HourglassWorkspace(
      congregation: mergedCong,
      publishers: mergePublishers(current.publishers, incoming.publishers),
      notPublishers: mergeById(
        current.notPublishers,
        incoming.notPublishers,
        (e) => e.id,
      ),
      addresses: mergeById(
        current.addresses,
        incoming.addresses,
        (e) => (e['id'] as num?)?.toInt() ?? e.hashCode,
      ),
      fsGroups: mergeFsGroups(current.fsGroups, incoming.fsGroups),
      attendance: mergeAttendance(current.attendance, incoming.attendance),
      attendanceGroups: incoming.attendanceGroups.isNotEmpty
          ? incoming.attendanceGroups
          : current.attendanceGroups,
      reports: mergeReports(current.reports, incoming.reports),
      monthlyTotals: mergeTotals(current.monthlyTotals, incoming.monthlyTotals),
      privileges: mergedPrivs,
      userPrivileges: incoming.userPrivileges.isNotEmpty
          ? incoming.userPrivileges
          : current.userPrivileges,
      territories: mergeById(
        current.territories,
        incoming.territories,
        (e) => e.id,
      ),
      territoryRecords: mergeById(
        current.territoryRecords,
        incoming.territoryRecords,
        (e) => e.id,
      ),
      territoryAddresses: mergeById(
        current.territoryAddresses,
        incoming.territoryAddresses,
        (e) => e.id,
      ),
      publications: incoming.publications.isNotEmpty
          ? (incoming.publications.thumbnailsBase64.isEmpty &&
                    current.publications.thumbnailsBase64.isNotEmpty
                ? incoming.publications.copyWith(
                    thumbnailsBase64: current.publications.thumbnailsBase64,
                    coversSeeded:
                        current.publications.coversSeeded ||
                        incoming.publications.coversSeeded,
                  )
                : incoming.publications.copyWith(
                    coversSeeded:
                        current.publications.coversSeeded ||
                        incoming.publications.coversSeeded,
                  ))
          : current.publications,
      lastImportedAt: DateTime.now(),
      lastExportedAt: current.lastExportedAt,
      attendanceSheetSeeded:
          current.attendanceSheetSeeded ||
          incoming.attendanceSheetSeeded ||
          incoming.attendance.any((a) => a.channels.hasAnyData),
      publisherTagsSeeded:
          current.publisherTagsSeeded || incoming.publisherTagsSeeded,
      cityCensusSepOctSeeded:
          current.cityCensusSepOctSeeded || incoming.cityCensusSepOctSeeded,
    );
  }

  /// Exporta todo o workspace em formato JSON idêntico à estrutura oficial de exportação do Hourglass.
  static String exportToJson(
    HourglassWorkspace workspace, {
    bool pretty = true,
  }) {
    final map = <String, dynamic>{
      'congregation': workspace.congregation.toJson(),
      'publishers': workspace.publishers.map((p) => p.toJson()).toList(),
      'addresses': workspace.addresses,
      'fsGroups': workspace.fsGroups.map((g) => g.toJson()).toList(),
      'attendance': {
        'attendance': workspace.attendance.map((a) => a.toJson()).toList(),
        'attendanceGroups': workspace.attendanceGroups,
      },
      'reports': workspace.reports.map((r) => r.toJson()).toList(),
      'notPublishers': workspace.notPublishers.map((n) => n.toJson()).toList(),
      'monthlyTotals': workspace.monthlyTotals.map((m) => m.toJson()).toList(),
      'privileges': workspace.privileges,
      'territories': workspace.territories.map((t) => t.toJson()).toList(),
      'territoryRecords': workspace.territoryRecords
          .map((r) => r.toJson())
          .toList(),
      'territoryAddresses': workspace.territoryAddresses
          .map((a) => a.toJson())
          .toList(),
      'userPrivileges': workspace.userPrivileges,
      if (workspace.publications.isNotEmpty)
        'faPublications': workspace.publications.toJson(),
    };

    if (pretty) {
      return const JsonEncoder.withIndent('  ').convert(map);
    }
    return jsonEncode(map);
  }
}
