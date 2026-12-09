import 'dart:convert';

import '../core/sync_timestamp.dart';

/// Mesclagem determinística e sem perda para os slices JSON do Hub Hourglass
/// armazenados em `knowledge_notes` (`hourglass-*`), evitando conflitos manuais
/// em inserções/atualizações concorrentes entre múltiplos dispositivos.
class HourglassSyncMerger {
  HourglassSyncMerger._();

  static bool isHourglassKnowledgeSlice(String table, String entityId) {
    final normalizedTable = table.trim().toLowerCase();
    return (normalizedTable == 'knowledge_notes' ||
            normalizedTable == 'knowledgenotes') &&
        entityId.trim().startsWith('hourglass-');
  }

  static Map<String, dynamic> mergeRecords({
    required String entityId,
    required Map<String, dynamic> localData,
    required Map<String, dynamic> remoteData,
    Map<String, dynamic>? baseData,
  }) {
    final localUpdated = SyncTimestamp.parse(
      localData['updatedAt'] ?? localData['updated_at'],
    );
    final remoteUpdated = SyncTimestamp.parse(
      remoteData['updatedAt'] ?? remoteData['updated_at'],
    );
    final preferRemote =
        localUpdated == null ||
        (remoteUpdated != null && !remoteUpdated.isBefore(localUpdated));

    final localContent = _decodeJsonMap(localData['content']);
    final remoteContent = _decodeJsonMap(remoteData['content']);
    final baseContent = baseData != null
        ? _decodeJsonMap(baseData['content'])
        : const <String, dynamic>{};

    final Map<String, dynamic> mergedContent;
    if (entityId.startsWith('hourglass-pub-thumbs-')) {
      mergedContent = _mergePubThumbs(
        local: localContent,
        remote: remoteContent,
        base: baseContent,
        preferRemote: preferRemote,
      );
    } else if (entityId == 'hourglass-publications-v1') {
      mergedContent = _mergePublications(
        local: localContent,
        remote: remoteContent,
        preferRemote: preferRemote,
      );
    } else if (entityId == 'hourglass-territories-v1') {
      mergedContent = _mergeTerritories(
        local: localContent,
        remote: remoteContent,
        preferRemote: preferRemote,
      );
    } else if (entityId == 'hourglass-addresses-v1') {
      mergedContent = _mergeAddresses(
        local: localContent,
        remote: remoteContent,
        preferRemote: preferRemote,
      );
    } else if (entityId == 'hourglass-people-v1') {
      mergedContent = _mergePeople(
        local: localContent,
        remote: remoteContent,
        preferRemote: preferRemote,
      );
    } else if (entityId == 'hourglass-stats-v1') {
      mergedContent = _mergeStats(
        local: localContent,
        remote: remoteContent,
        preferRemote: preferRemote,
      );
    } else if (entityId == 'hourglass-meta-v1') {
      mergedContent = _mergeMeta(
        local: localContent,
        remote: remoteContent,
        preferRemote: preferRemote,
      );
    } else if (entityId == 'hourglass-sc-visits-v1') {
      mergedContent = _mergeScVisits(
        local: localContent,
        remote: remoteContent,
        preferRemote: preferRemote,
      );
    } else {
      mergedContent = _shallowUnionPrefer(
        local: localContent,
        remote: remoteContent,
        preferRemote: preferRemote,
      );
    }

    final merged = Map<String, dynamic>.from(
      preferRemote ? remoteData : localData,
    );
    merged['id'] = entityId;
    merged['content'] = jsonEncode(mergedContent);
    merged['deletedAt'] = null;
    merged.remove('deleted_at');

    final revL = (localData['revision'] as num?)?.toInt() ?? 1;
    final revR = (remoteData['revision'] as num?)?.toInt() ?? 1;
    merged['revision'] = revL > revR ? revL : revR;

    final maxDt =
        (remoteUpdated != null &&
            (localUpdated == null || remoteUpdated.isAfter(localUpdated)))
        ? remoteUpdated
        : (localUpdated ?? DateTime.now().toUtc());
    merged['updatedAt'] = maxDt.toUtc().toIso8601String();
    merged.remove('updated_at');
    return merged;
  }

  static Map<String, dynamic> _decodeJsonMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return Map<String, dynamic>.from(raw);
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return <String, dynamic>{};
  }

  static Map<String, String> _extractStringMap(dynamic raw) {
    final out = <String, String>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        final key = k.toString();
        final val = v?.toString().trim() ?? '';
        if (key.isNotEmpty && val.isNotEmpty) {
          out[key] = val;
        }
      });
    }
    return out;
  }

  static Map<String, dynamic> _mergePubThumbs({
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
    required Map<String, dynamic> base,
    required bool preferRemote,
  }) {
    final lThumbs = _extractStringMap(local['thumbnailsBase64']);
    final rThumbs = _extractStringMap(remote['thumbnailsBase64']);
    final bThumbs = _extractStringMap(base['thumbnailsBase64']);
    final hasBase = bThumbs.isNotEmpty;

    final mergedThumbs = <String, String>{};
    final allKeys = <String>{...lThumbs.keys, ...rThumbs.keys}
      ..removeWhere((k) => k.isEmpty);
    final sortedKeys = allKeys.toList()..sort();

    for (final k in sortedKeys) {
      final l = lThumbs[k] ?? '';
      final r = rThumbs[k] ?? '';
      final b = bThumbs[k] ?? '';
      if (l == r) {
        if (l.isNotEmpty) mergedThumbs[k] = l;
        continue;
      }
      if (hasBase) {
        final lChanged = l != b;
        final rChanged = r != b;
        if (lChanged && !rChanged) {
          if (l.isNotEmpty) mergedThumbs[k] = l;
          continue;
        }
        if (rChanged && !lChanged) {
          if (r.isNotEmpty) mergedThumbs[k] = r;
          continue;
        }
      }
      if (l.isEmpty && r.isNotEmpty) {
        mergedThumbs[k] = r;
      } else if (r.isEmpty && l.isNotEmpty) {
        mergedThumbs[k] = l;
      } else {
        mergedThumbs[k] = preferRemote ? r : l;
      }
    }

    final seededV1 =
        local['fa_seeded_pub_covers_v1'] == true ||
        remote['fa_seeded_pub_covers_v1'] == true;
    final seededV2 =
        local['fa_seeded_pub_covers_v2'] == true ||
        remote['fa_seeded_pub_covers_v2'] == true;

    return <String, dynamic>{
      'thumbnailsBase64': mergedThumbs,
      if (seededV1) 'fa_seeded_pub_covers_v1': true,
      if (seededV2) 'fa_seeded_pub_covers_v2': true,
    };
  }

  static List<Map<String, dynamic>> _mergeMapListByKey({
    required dynamic localRaw,
    required dynamic remoteRaw,
    required String Function(Map<String, dynamic>) keyOf,
    required bool preferRemote,
    Map<String, dynamic> Function(
      Map<String, dynamic> local,
      Map<String, dynamic> remote,
    )?
    onCollision,
  }) {
    final lList = _asMapList(localRaw);
    final rList = _asMapList(remoteRaw);
    final first = preferRemote ? lList : rList;
    final second = preferRemote ? rList : lList;
    final byKey = <String, Map<String, dynamic>>{};
    final order = <String>[];

    void put(Map<String, dynamic> item, {required bool isSecond}) {
      final k = keyOf(item);
      if (!byKey.containsKey(k)) {
        byKey[k] = item;
        order.add(k);
        return;
      }
      if (!isSecond) return;
      if (onCollision != null) {
        final lItem = preferRemote ? byKey[k]! : item;
        final rItem = preferRemote ? item : byKey[k]!;
        byKey[k] = onCollision(lItem, rItem);
      } else {
        byKey[k] = item;
      }
    }

    for (final item in first) {
      put(item, isSecond: false);
    }
    for (final item in second) {
      put(item, isSecond: true);
    }
    return [for (final k in order) byKey[k]!];
  }

  static List<Map<String, dynamic>> _asMapList(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  static Map<String, dynamic> _mergePublications({
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
    required bool preferRemote,
  }) {
    final cats = _mergeMapListByKey(
      localRaw: local['categories'],
      remoteRaw: remote['categories'],
      keyOf: (c) => c['id']?.toString() ?? '',
      preferRemote: preferRemote,
    );
    final items = _mergeMapListByKey(
      localRaw: local['items'],
      remoteRaw: remote['items'],
      keyOf: (i) => i['id']?.toString() ?? '',
      preferRemote: preferRemote,
    );
    final months =
        _mergeMapListByKey(
          localRaw: local['months'],
          remoteRaw: remote['months'],
          keyOf: (m) => m['month']?.toString() ?? '',
          preferRemote: preferRemote,
          onCollision: (lMonth, rMonth) {
            final mergedLines = _mergeMapListByKey(
              localRaw: lMonth['lines'],
              remoteRaw: rMonth['lines'],
              keyOf: (line) => line['publicationId']?.toString() ?? '',
              preferRemote: preferRemote,
              onCollision: (lLine, rLine) {
                final lSim = lLine['isSimulated'] == true;
                final rSim = rLine['isSimulated'] == true;
                if (lSim != rSim) {
                  return lSim ? rLine : lLine;
                }
                return preferRemote ? rLine : lLine;
              },
            );
            final pref = preferRemote ? rMonth : lMonth;
            final other = preferRemote ? lMonth : rMonth;
            final wtPref =
                (pref['studyWatchtowerRequested'] as num?)?.toInt() ?? 0;
            final wtOther =
                (other['studyWatchtowerRequested'] as num?)?.toInt() ?? 0;
            final wbPref = (pref['workbookRequested'] as num?)?.toInt() ?? 0;
            final wbOther = (other['workbookRequested'] as num?)?.toInt() ?? 0;
            return {
              ...pref,
              'isCounted':
                  lMonth['isCounted'] == true || rMonth['isCounted'] == true,
              'isSimulated':
                  lMonth['isSimulated'] == true &&
                  rMonth['isSimulated'] == true,
              'studyWatchtowerRequested': wtPref > 0 ? wtPref : wtOther,
              'workbookRequested': wbPref > 0 ? wbPref : wbOther,
              'lines': mergedLines,
            };
          },
        )..sort(
          (a, b) => (a['month'] ?? '').toString().compareTo(
            (b['month'] ?? '').toString(),
          ),
        );

    final base = _shallowUnionPrefer(
      local: local,
      remote: remote,
      preferRemote: preferRemote,
    );
    base['categories'] = cats;
    base['items'] = items;
    base['months'] = months;
    base['initialized'] =
        local['initialized'] == true || remote['initialized'] == true;
    if (local['fa_seeded_pub_covers_v1'] == true ||
        remote['fa_seeded_pub_covers_v1'] == true) {
      base['fa_seeded_pub_covers_v1'] = true;
    }
    if (local['fa_s28_include_outros_v1'] == true ||
        remote['fa_s28_include_outros_v1'] == true) {
      base['fa_s28_include_outros_v1'] = true;
    }
    if (local['fa_dec2025_inventory_v1'] == true ||
        remote['fa_dec2025_inventory_v1'] == true) {
      base['fa_dec2025_inventory_v1'] = true;
    }
    return base;
  }

  static Map<String, dynamic> _mergeTerritories({
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
    required bool preferRemote,
  }) {
    final territories = _mergeMapListByKey(
      localRaw: local['territories'],
      remoteRaw: remote['territories'],
      keyOf: (t) => '${t['id'] ?? t['number'] ?? t.hashCode}',
      preferRemote: preferRemote,
      onCollision: (l, r) {
        final pref = Map<String, dynamic>.from(preferRemote ? r : l);
        final other = preferRemote ? l : r;
        if ((pref['boundaries'] == null ||
                pref['boundaries'].toString().trim().isEmpty) &&
            other['boundaries'] != null &&
            other['boundaries'].toString().trim().isNotEmpty) {
          pref['boundaries'] = other['boundaries'];
        }
        if ((pref['annotations'] == null ||
                pref['annotations'].toString().trim().isEmpty) &&
            other['annotations'] != null &&
            other['annotations'].toString().trim().isNotEmpty) {
          pref['annotations'] = other['annotations'];
        }
        return pref;
      },
    );
    final records = _mergeMapListByKey(
      localRaw: local['territoryRecords'],
      remoteRaw: remote['territoryRecords'],
      keyOf: (r) =>
          '${r['id'] ?? '${r['territory_id']}_${r['start']}_${r['user_id']}'}',
      preferRemote: preferRemote,
    );
    return {'territories': territories, 'territoryRecords': records};
  }

  static Map<String, dynamic> _mergeAddresses({
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
    required bool preferRemote,
  }) {
    final addresses = _mergeMapListByKey(
      localRaw: local['territoryAddresses'],
      remoteRaw: remote['territoryAddresses'],
      keyOf: (a) => '${a['id'] ?? '${a['territory_id']}_${a['line1']}'}',
      preferRemote: preferRemote,
    );
    return {'territoryAddresses': addresses};
  }

  static Map<String, dynamic> _mergePeople({
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
    required bool preferRemote,
  }) {
    final publishers = _mergeMapListByKey(
      localRaw: local['publishers'],
      remoteRaw: remote['publishers'],
      keyOf: (p) => '${p['id'] ?? p.hashCode}',
      preferRemote: preferRemote,
    );
    final notPublishers = _mergeMapListByKey(
      localRaw: local['notPublishers'],
      remoteRaw: remote['notPublishers'],
      keyOf: (n) => '${n['id'] ?? n.hashCode}',
      preferRemote: preferRemote,
    );
    return {
      'publishers': publishers,
      'notPublishers': notPublishers,
      if (local['fa_seeded_pub_tags_v1'] == true ||
          remote['fa_seeded_pub_tags_v1'] == true)
        'fa_seeded_pub_tags_v1': true,
    };
  }

  static Map<String, dynamic> _mergeStats({
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
    required bool preferRemote,
  }) {
    final attendance = _mergeMapListByKey(
      localRaw: local['attendance'],
      remoteRaw: remote['attendance'],
      keyOf: (a) => '${a['month'] ?? ''}_${a['attendanceGroupId'] ?? 0}',
      preferRemote: preferRemote,
    );
    final reports = _mergeMapListByKey(
      localRaw: local['reports'],
      remoteRaw: remote['reports'],
      keyOf: (r) {
        final id = (r['id'] as num?)?.toInt() ?? 0;
        return id > 0
            ? 'id:$id'
            : 'u:${r['user_id'] ?? 0}_${r['year'] ?? 0}_${r['month'] ?? 0}';
      },
      preferRemote: preferRemote,
    );
    final monthlyTotals = _mergeMapListByKey(
      localRaw: local['monthlyTotals'],
      remoteRaw: remote['monthlyTotals'],
      keyOf: (m) => '${m['month'] ?? ''}',
      preferRemote: preferRemote,
    );
    final attGroups = preferRemote
        ? ((_asMapList(remote['attendanceGroups']).isNotEmpty)
              ? _asMapList(remote['attendanceGroups'])
              : _asMapList(local['attendanceGroups']))
        : ((_asMapList(local['attendanceGroups']).isNotEmpty)
              ? _asMapList(local['attendanceGroups'])
              : _asMapList(remote['attendanceGroups']));

    return {
      'attendance': attendance,
      'attendanceGroups': attGroups,
      'reports': reports,
      'monthlyTotals': monthlyTotals,
      if (local['fa_attendance_sheet_v2'] == true ||
          remote['fa_attendance_sheet_v2'] == true)
        'fa_attendance_sheet_v2': true,
      if (local['fa_attendance_sheet_v3'] == true ||
          remote['fa_attendance_sheet_v3'] == true)
        'fa_attendance_sheet_v3': true,
      if (local['fa_attendance_sheet_v4'] == true ||
          remote['fa_attendance_sheet_v4'] == true)
        'fa_attendance_sheet_v4': true,
    };
  }

  static Map<String, dynamic> _mergeMeta({
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
    required bool preferRemote,
  }) {
    final base = _shallowUnionPrefer(
      local: local,
      remote: remote,
      preferRemote: preferRemote,
    );
    base['fsGroups'] = _mergeMapListByKey(
      localRaw: local['fsGroups'],
      remoteRaw: remote['fsGroups'],
      keyOf: (g) => '${g['id'] ?? g['name'] ?? g.hashCode}',
      preferRemote: preferRemote,
    );
    base['addresses'] = _mergeMapListByKey(
      localRaw: local['addresses'],
      remoteRaw: remote['addresses'],
      keyOf: (a) => '${a['id'] ?? a.hashCode}',
      preferRemote: preferRemote,
    );
    if (local['fa_city_census_sep_oct_2026_v1'] == true ||
        remote['fa_city_census_sep_oct_2026_v1'] == true) {
      base['fa_city_census_sep_oct_2026_v1'] = true;
    }
    return base;
  }

  static Map<String, dynamic> _mergeScVisits({
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
    required bool preferRemote,
  }) {
    final visits = _mergeMapListByKey(
      localRaw: local['scVisits'],
      remoteRaw: remote['scVisits'],
      keyOf: (v) => '${v['id'] ?? v.hashCode}',
      preferRemote: preferRemote,
      onCollision: (l, r) {
        final lDt = SyncTimestamp.parse(l['updatedAt']);
        final rDt = SyncTimestamp.parse(r['updatedAt']);
        if (lDt != null && rDt != null) {
          return rDt.isAfter(lDt) ? r : l;
        }
        return preferRemote ? r : l;
      },
    );
    return {'scVisits': visits};
  }

  static Map<String, dynamic> _shallowUnionPrefer({
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
    required bool preferRemote,
  }) {
    final first = preferRemote ? local : remote;
    final second = preferRemote ? remote : local;
    final out = Map<String, dynamic>.from(first);
    second.forEach((k, v) {
      if (v != null) {
        out[k] = v;
      } else {
        out.putIfAbsent(k, () => v);
      }
    });
    return out;
  }
}
