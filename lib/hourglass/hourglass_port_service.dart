import 'dart:convert';

import 'hourglass_models.dart';
import 'hourglass_publications.dart';
import 'hourglass_sc_visit_models.dart';

class HourglassImportDiff {
  final int publishersAdded;
  final int publishersUpdated;
  final int territoriesAdded;
  final int territoriesUpdated;
  final int territoryRecordsAdded;
  final int territoryAddressesAdded;
  final int reportsAdded;
  final int attendanceMonthsAdded;
  final int patchOpsCount;
  final bool hasRulesPatch;
  final bool isPatchOnly;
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
    this.patchOpsCount = 0,
    this.hasRulesPatch = false,
    this.isPatchOnly = false,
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
      attendanceMonthsAdded +
      patchOpsCount +
      (hasRulesPatch ? 1 : 0);
}

/// Serviço puro de Importação e Exportação Lossless para JSON do Hourglass
/// + sistema flexível de ajustes pontuais (patches & regras via JSON).
class HourglassPortService {
  HourglassPortService._();

  static const Set<String> _recognizedBackupKeys = {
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
    'faScVisits',
  };

  static const Set<String> _recognizedPatchKeys = {
    'rules',
    'scReportConfig',
    'faPatch',
    'adjustments',
    'congregationPatch',
    'publisherPatches',
    'attendancePatches',
    'publicationInventoryPatch',
    'territoryPatches',
    'territoryRecordPatches',
    'territoryAddressPatches',
  };

  static const Set<String> _recognizedKeys = {
    ..._recognizedBackupKeys,
    ..._recognizedPatchKeys,
  };

  /// Modelos prontos para copiar e aplicar pequenos ajustes ou importar pacotes via JSON.
  static const Map<String, String> quickJsonTemplates = {
    'Regras do Relatório SC e Assistência': '''{
  "rules": {
    "scReportTitle": "RELATÓRIO VISITA DO SUPERINTENDENTE DE CIRCUITO",
    "whatsappStartMonth": "2026-06",
    "requireNativeMajorityInRemote": true,
    "regularPioneerAnnualQuota": 600,
    "specialPioneerAnnualQuota": 1200,
    "pioneerAlertMonthlyHours": 60,
    "scCustomNotes": ""
  }
}''',
    'Ajuste Pontual de Inventário S-28': '''{
  "publicationInventoryPatch": {
    "month": "2025-12",
    "isCounted": true,
    "isSimulated": false,
    "notes": "Contagem oficial JW Hub Dezembro/2025",
    "items": {
      "lff": 54,
      "lffi": 96,
      "inv": 278,
      "wp20.2": 4022
    }
  }
}''',
    'Ajuste em Publicador / Assistência / S-13': '''{
  "publisherPatches": [
    { "name": "Nome do Publicador", "extraTags": ["Grupo de Construção"], "rpQuota": 600 }
  ],
  "attendancePatches": [
    { "month": "2026-11", "mwZoomNativos": 9, "weWhatsappNativos": 7 }
  ],
  "territoryAddressPatches": [
    { "line1": "Rua Exemplo, 120", "latitude": -3.1019, "longitude": -67.9401, "notes": "Casa azul" }
  ]
}''',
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

    final scVisits = _mapList(
      root['faScVisits'],
      HourglassScVisitSchedule.fromJson,
    );

    final rulesRaw = root['rules'] ?? root['scReportConfig'];
    final rules = rulesRaw is Map
        ? HourglassRulesConfig.fromJson(Map<String, dynamic>.from(rulesRaw))
        : const HourglassRulesConfig();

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
      scVisits: scVisits,
      rules: rules,
      lastImportedAt: DateTime.now(),
    );
  }

  static int _countPatchOps(Map<String, dynamic> root) {
    final nested = (root['faPatch'] is Map)
        ? Map<String, dynamic>.from(root['faPatch'] as Map)
        : ((root['adjustments'] is Map)
              ? Map<String, dynamic>.from(root['adjustments'] as Map)
              : null);
    int countIn(Map<String, dynamic> m) {
      var c = 0;
      if (m['congregationPatch'] is Map) c++;
      if (m['rules'] is Map || m['scReportConfig'] is Map) c++;
      for (final listKey in const [
        'publisherPatches',
        'attendancePatches',
        'territoryPatches',
        'territoryRecordPatches',
        'territoryAddressPatches',
      ]) {
        if (m[listKey] is List) c += (m[listKey] as List).length;
      }
      final pubPatch = m['publicationInventoryPatch'];
      if (pubPatch is Map) {
        if (pubPatch['items'] is Map) {
          c += (pubPatch['items'] as Map).length;
        } else if (pubPatch['items'] is List) {
          c += (pubPatch['items'] as List).length;
        } else {
          c++;
        }
      }
      return c;
    }

    return countIn(root) + (nested != null ? countIn(nested) : 0);
  }

  /// Calcula prévia resumida para backup completo ou JSON de ajuste/regra.
  static HourglassImportDiff computeDiffFromJson(
    HourglassWorkspace current,
    String rawJson,
  ) {
    final incoming = parseBackupJson(rawJson);
    final decoded = jsonDecode(rawJson.trim()) as Map;
    final root = Map<String, dynamic>.from(decoded);
    final baseDiff = computeDiff(current, incoming);
    final patchOps = _countPatchOps(root);
    final hasRules =
        root['rules'] is Map ||
        root['scReportConfig'] is Map ||
        (root['faPatch'] is Map &&
            ((root['faPatch'] as Map)['rules'] is Map ||
                (root['faPatch'] as Map)['scReportConfig'] is Map));
    final hasAnyBackupList = _recognizedBackupKeys.any(
      (k) => root.containsKey(k),
    );
    return HourglassImportDiff(
      publishersAdded: baseDiff.publishersAdded,
      publishersUpdated: baseDiff.publishersUpdated,
      territoriesAdded: baseDiff.territoriesAdded,
      territoriesUpdated: baseDiff.territoriesUpdated,
      territoryRecordsAdded: baseDiff.territoryRecordsAdded,
      territoryAddressesAdded: baseDiff.territoryAddressesAdded,
      reportsAdded: baseDiff.reportsAdded,
      attendanceMonthsAdded: baseDiff.attendanceMonthsAdded,
      patchOpsCount: patchOps,
      hasRulesPatch: hasRules,
      isPatchOnly: !hasAnyBackupList && (patchOps > 0 || hasRules),
      congregationTitle: (incoming.congregation.name.trim().isNotEmpty
          ? '${incoming.congregation.name} (${incoming.congregation.number})'
          : (current.congregation.name.trim().isNotEmpty
                ? '${current.congregation.name} (${current.congregation.number})'
                : baseDiff.congregationTitle)),
    );
  }

  /// Importa JSON oficial do Hourglass, pacote parcial ou patch/regras pontuais.
  static HourglassWorkspace applyJsonImport(
    HourglassWorkspace current,
    String rawJson, {
    bool replace = false,
  }) {
    final incoming = parseBackupJson(rawJson);
    final decoded = jsonDecode(rawJson.trim()) as Map;
    final root = Map<String, dynamic>.from(decoded);
    final hasBackupData = _recognizedBackupKeys.any((k) => root.containsKey(k));

    var next = (replace && hasBackupData) || current.isEmpty
        ? incoming
        : (hasBackupData ? mergeWorkspaces(current, incoming) : current);

    next = _applyPatchesFromMap(next, root);
    if (root['faPatch'] is Map) {
      next = _applyPatchesFromMap(
        next,
        Map<String, dynamic>.from(root['faPatch'] as Map),
      );
    }
    if (root['adjustments'] is Map) {
      next = _applyPatchesFromMap(
        next,
        Map<String, dynamic>.from(root['adjustments'] as Map),
      );
    }
    return next.copyWith(lastImportedAt: DateTime.now());
  }

  static HourglassWorkspace _applyPatchesFromMap(
    HourglassWorkspace ws,
    Map<String, dynamic> patchRoot,
  ) {
    var next = ws;

    final rulesRaw = patchRoot['rules'] ?? patchRoot['scReportConfig'];
    if (rulesRaw is Map) {
      next = next.copyWith(
        rules: next.rules.mergePatch(Map<String, dynamic>.from(rulesRaw)),
      );
    }

    if (patchRoot['congregationPatch'] is Map) {
      final cp = Map<String, dynamic>.from(
        patchRoot['congregationPatch'] as Map,
      );
      final mergedRaw = Map<String, dynamic>.from(next.congregation.toJson())
        ..addAll(cp);
      next = next.copyWith(
        congregation: HourglassCongregation.fromJson(mergedRaw),
      );
    }

    if (patchRoot['publisherPatches'] is List) {
      final list = List<HourglassPublisher>.from(next.publishers);
      for (final rawPatch
          in (patchRoot['publisherPatches'] as List).whereType<Map>()) {
        final pm = Map<String, dynamic>.from(rawPatch);
        final pid = (pm['id'] as num?)?.toInt();
        final targetName = (pm['name'] ?? pm['fullName'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        final idx = list.indexWhere(
          (p) =>
              (pid != null && p.id == pid) ||
              (targetName.isNotEmpty && p.fullName.toLowerCase() == targetName),
        );
        if (idx >= 0) {
          final merged = Map<String, dynamic>.from(list[idx].toJson());
          pm.forEach((k, v) {
            if (k == 'isSpecialPioneer') {
              merged['fa_special_pioneer'] = v;
            } else if (k == 'isNativeTicuna') {
              merged['fa_native_ticuna'] = v;
            } else if (k == 'extraTags' && v is List) {
              merged['fa_extra_tags'] = v;
            } else if (k == 'groupId') {
              merged['group_id'] = v;
            } else if (k == 'rpQuota') {
              merged['rpquota'] = v;
            } else if (k != 'name' && k != 'fullName') {
              merged[k] = v;
            }
          });
          list[idx] = HourglassPublisher.fromJson(merged);
        }
      }
      next = next.copyWith(publishers: list);
    }

    if (patchRoot['attendancePatches'] is List) {
      final rows = List<HourglassAttendanceRow>.from(next.attendance);
      for (final rawPatch
          in (patchRoot['attendancePatches'] as List).whereType<Map>()) {
        final am = Map<String, dynamic>.from(rawPatch);
        final mk = am['month']?.toString().trim() ?? '';
        if (mk.isEmpty) continue;
        final gid = (am['attendanceGroupId'] as num?)?.toInt() ?? 0;
        final idx = rows.indexWhere(
          (r) => r.month == mk && r.attendanceGroupId == gid,
        );
        final existing = idx >= 0
            ? rows[idx]
            : HourglassAttendanceRow(month: mk, attendanceGroupId: gid);
        final curJson = existing.toJson();
        final curCh = Map<String, dynamic>.from(
          curJson['fa_channels'] is Map
              ? curJson['fa_channels'] as Map
              : const {},
        );
        const channelKeys = {
          'mwNativos',
          'mwNativosW',
          'weNativos',
          'weNativosW',
          'mwHallTotal',
          'mwHallTotalW',
          'weHallTotal',
          'weHallTotalW',
          'mwHallNativos',
          'mwHallNativosW',
          'weHallNativos',
          'weHallNativosW',
          'mwZoomTotal',
          'mwZoomTotalW',
          'weZoomTotal',
          'weZoomTotalW',
          'mwZoomNativos',
          'mwZoomNativosW',
          'weZoomNativos',
          'weZoomNativosW',
          'mwWhatsappTotal',
          'mwWhatsappTotalW',
          'weWhatsappTotal',
          'weWhatsappTotalW',
          'mwWhatsappNativos',
          'mwWhatsappNativosW',
          'weWhatsappNativos',
          'weWhatsappNativosW',
        };
        am.forEach((k, v) {
          if (k == 'fa_channels' && v is Map) {
            curCh.addAll(Map<String, dynamic>.from(v));
          } else if (channelKeys.contains(k)) {
            curCh[k] = v;
          } else {
            curJson[k] = v;
          }
        });
        if (curCh.isNotEmpty) curJson['fa_channels'] = curCh;
        final patched = HourglassAttendanceRow.fromJson(curJson);
        if (idx >= 0) {
          rows[idx] = patched;
        } else {
          rows.add(patched);
        }
      }
      rows.sort((a, b) => b.month.compareTo(a.month));
      next = next.copyWith(attendance: rows);
    }

    if (patchRoot['publicationInventoryPatch'] is Map &&
        next.publications.isNotEmpty) {
      final invPatch = Map<String, dynamic>.from(
        patchRoot['publicationInventoryPatch'] as Map,
      );
      final mk = invPatch['month']?.toString().trim() ?? '';
      final itemsRaw = invPatch['items'];
      if (mk.isNotEmpty && itemsRaw is Map) {
        final byIdOrCode = <String, HourglassPublicationItem>{};
        for (final item in next.publications.items) {
          byIdOrCode[item.id.toLowerCase()] = item;
          if (item.code.isNotEmpty) {
            byIdOrCode[item.code.toLowerCase()] = item;
          }
          if (item.orderCode.isNotEmpty) {
            byIdOrCode[item.orderCode.toLowerCase()] = item;
          }
        }
        final reports = List<HourglassPublicationMonthReport>.from(
          next.publications.months,
        );
        final rIdx = reports.indexWhere((m) => m.month == mk);
        final curReport = rIdx >= 0
            ? reports[rIdx]
            : HourglassPublicationMonthReport(month: mk);
        final nextLines = Map<String, HourglassPublicationMonthlyLine>.from(
          curReport.linesByPubId,
        );
        itemsRaw.forEach((rawKey, val) {
          final item = byIdOrCode[rawKey.toString().trim().toLowerCase()];
          if (item == null) return;
          final prevLine = nextLines[item.id];
          if (val is num) {
            nextLines[item.id] =
                (prevLine ??
                        HourglassPublicationMonthlyLine(
                          publicationId: item.id,
                          closingStock: val.toInt(),
                        ))
                    .copyWith(closingStock: val.toInt(), isSimulated: false);
          } else if (val is Map) {
            final vm = Map<String, dynamic>.from(val);
            nextLines[item.id] = HourglassPublicationMonthlyLine(
              publicationId: item.id,
              openingStock:
                  (vm['openingStock'] as num?)?.toInt() ??
                  prevLine?.openingStock,
              received:
                  (vm['received'] as num?)?.toInt() ?? prevLine?.received ?? 0,
              closingStock:
                  (vm['closingStock'] as num?)?.toInt() ??
                  prevLine?.closingStock ??
                  0,
              recountAdjustment:
                  (vm['recountAdjustment'] as num?)?.toInt() ??
                  prevLine?.recountAdjustment,
              outgoingOverride:
                  (vm['outgoingOverride'] as num?)?.toInt() ??
                  prevLine?.outgoingOverride,
              isSimulated: vm['isSimulated'] as bool? ?? false,
              note: vm['note']?.toString() ?? prevLine?.note,
            );
          }
        });
        final updatedReport = curReport.copyWith(
          isCounted: invPatch['isCounted'] as bool? ?? curReport.isCounted,
          isSimulated: invPatch['isSimulated'] as bool? ?? false,
          notes: invPatch['notes']?.toString() ?? curReport.notes,
          linesByPubId: nextLines,
        );
        if (rIdx >= 0) {
          reports[rIdx] = updatedReport;
        } else {
          reports.add(updatedReport);
        }
        next = next.copyWith(
          publications: next.publications.copyWith(months: reports),
        );
      }
    }

    if (patchRoot['territoryAddressPatches'] is List) {
      final addrs = List<HourglassTerritoryAddress>.from(
        next.territoryAddresses,
      );
      var maxId = addrs.fold<int>(0, (p, e) => e.id > p ? e.id : p);
      for (final rawAddr
          in (patchRoot['territoryAddressPatches'] as List).whereType<Map>()) {
        final am = Map<String, dynamic>.from(rawAddr);
        final aid = (am['id'] as num?)?.toInt();
        var tid = (am['territoryId'] as num?)?.toInt();
        if (tid == null && am['territoryNumber'] != null) {
          final numStr = am['territoryNumber'].toString().trim().toLowerCase();
          tid = next.territories
              .where((t) => t.number.trim().toLowerCase() == numStr)
              .firstOrNull
              ?.id;
        }
        final lat =
            (am['latitude'] as num?)?.toDouble() ??
            (am['lat'] as num?)?.toDouble() ??
            (am['location'] is Map
                ? (am['location']['y'] as num?)?.toDouble()
                : null);
        final lon =
            (am['longitude'] as num?)?.toDouble() ??
            (am['lon'] as num?)?.toDouble() ??
            (am['lng'] as num?)?.toDouble() ??
            (am['location'] is Map
                ? (am['location']['x'] as num?)?.toDouble()
                : null);
        if (tid == null && lat != null && lon != null) {
          tid = next
              .recommendTerritoriesForLocation(
                latitude: lat,
                longitude: lon,
                limit: 1,
              )
              .firstOrNull
              ?.territory
              .id;
        }
        if (aid != null && aid > 0) {
          final idx = addrs.indexWhere((a) => a.id == aid);
          if (idx >= 0) {
            addrs[idx] = HourglassTerritoryAddress.fromJson({
              ...addrs[idx].toJson(),
              ...am,
              'territoryId': ?tid,
              if (lat != null && lon != null) 'location': {'x': lon, 'y': lat},
            });
            continue;
          }
        }
        if (tid != null) {
          maxId++;
          addrs.add(
            HourglassTerritoryAddress.fromJson({
              ...am,
              'id': maxId,
              'territoryId': tid,
              if (lat != null && lon != null) 'location': {'x': lon, 'y': lat},
              'fa_added_at': DateTime.now().toIso8601String(),
              'fa_added_month':
                  '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}',
            }),
          );
        }
      }
      next = next.copyWith(territoryAddresses: addrs);
    }

    if (patchRoot['territoryRecordPatches'] is List) {
      final recs = List<HourglassTerritoryRecord>.from(next.territoryRecords);
      var maxId = recs.fold<int>(0, (p, e) => e.id > p ? e.id : p);
      for (final rawRec
          in (patchRoot['territoryRecordPatches'] as List).whereType<Map>()) {
        final rm = Map<String, dynamic>.from(rawRec);
        final rid = (rm['id'] as num?)?.toInt();
        if (rm['delete'] == true && rid != null) {
          recs.removeWhere((r) => r.id == rid);
          continue;
        }
        if (rid != null && rid > 0) {
          final idx = recs.indexWhere((r) => r.id == rid);
          if (idx >= 0) {
            recs[idx] = HourglassTerritoryRecord.fromJson({
              ...recs[idx].toJson(),
              ...rm,
            });
            continue;
          }
        }
        var tid = (rm['territory_id'] as num?)?.toInt();
        if (tid == null && rm['territoryNumber'] != null) {
          final numStr = rm['territoryNumber'].toString().trim().toLowerCase();
          tid = next.territories
              .where((t) => t.number.trim().toLowerCase() == numStr)
              .firstOrNull
              ?.id;
        }
        if (tid != null &&
            (rm['start']?.toString().trim().isNotEmpty ?? false)) {
          maxId++;
          recs.add(
            HourglassTerritoryRecord.fromJson({
              ...rm,
              'id': maxId,
              'territory_id': tid,
            }),
          );
        }
      }
      next = next.copyWith(territoryRecords: recs);
    }

    if (patchRoot['territoryPatches'] is List) {
      final terrs = List<HourglassTerritory>.from(next.territories);
      for (final rawT
          in (patchRoot['territoryPatches'] as List).whereType<Map>()) {
        final tm = Map<String, dynamic>.from(rawT);
        final tid = (tm['id'] as num?)?.toInt();
        final tNum = tm['number']?.toString().trim().toLowerCase() ?? '';
        final idx = terrs.indexWhere(
          (t) =>
              (tid != null && t.id == tid) ||
              (tNum.isNotEmpty && t.number.trim().toLowerCase() == tNum),
        );
        if (idx >= 0) {
          terrs[idx] = HourglassTerritory.fromJson({
            ...terrs[idx].toJson(),
            ...tm,
          });
        }
      }
      next = next.copyWith(territories: terrs);
    }

    return next;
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
      backdropPolygons: incoming.backdropPolygons.isNotEmpty
          ? incoming.backdropPolygons
          : current.backdropPolygons,
      backdropSettings: incoming.backdropPolygons.isNotEmpty
          ? incoming.backdropSettings
          : current.backdropSettings,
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
      scVisits: () {
        final byId = <String, HourglassScVisitSchedule>{
          for (final v in current.scVisits) v.id: v,
        };
        for (final v in incoming.scVisits) {
          byId[v.id] = v;
        }
        return byId.values.toList()
          ..sort((a, b) => b.tuesdayStartIso.compareTo(a.tuesdayStartIso));
      }(),
      rules: incoming.rules.isDefault ? current.rules : incoming.rules,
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
      if (!workspace.rules.isDefault) 'rules': workspace.rules.toJson(),
      if (workspace.publications.isNotEmpty)
        'faPublications': workspace.publications.toJson(),
      if (workspace.scVisits.isNotEmpty)
        'faScVisits': workspace.scVisits.map((v) => v.toJson()).toList(),
    };

    if (pretty) {
      return const JsonEncoder.withIndent('  ').convert(map);
    }
    return jsonEncode(map);
  }
}
