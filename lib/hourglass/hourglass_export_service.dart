import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'hourglass_models.dart';

/// Snapshot leve (sem PII desnecessário) usado para detectar exatamente o que
/// mudou no Field Assistant desde a última sincronização/exportação para o Hourglass.
class HourglassSyncBaseline {
  final String savedAt;
  final Map<String, String> attendanceTotalHashes;
  final Map<String, String> territoryHashes;
  final Map<String, String> addressHashes;
  final Map<String, String> recordHashes;
  final Set<int> publisherIds;

  const HourglassSyncBaseline({
    required this.savedAt,
    required this.attendanceTotalHashes,
    required this.territoryHashes,
    required this.addressHashes,
    required this.recordHashes,
    required this.publisherIds,
  });

  factory HourglassSyncBaseline.fromWorkspace(
    HourglassWorkspace ws, {
    DateTime? now,
  }) {
    return HourglassSyncBaseline(
      savedAt: (now ?? DateTime.now()).toUtc().toIso8601String(),
      attendanceTotalHashes: {
        for (final row in ws.attendance)
          if (row.attendanceGroupId == 0)
            row.month: _hashString(
              jsonEncode(HourglassExportService.cleanAttendanceRow(row)),
            ),
      },
      territoryHashes: {
        for (final t in ws.territories)
          t.id.toString(): _hashString(
            jsonEncode(HourglassExportService.cleanTerritory(t)),
          ),
      },
      addressHashes: {
        for (final a in ws.territoryAddresses)
          a.id.toString(): _hashString(
            jsonEncode(HourglassExportService.cleanAddress(a)),
          ),
      },
      recordHashes: {
        for (final r in ws.territoryRecords)
          r.id.toString(): _hashString(
            jsonEncode(HourglassExportService.cleanTerritoryRecord(r)),
          ),
      },
      publisherIds: {for (final p in ws.publishers) p.id},
    );
  }

  Map<String, dynamic> toJson() => {
    'savedAt': savedAt,
    'attendanceTotalHashes': attendanceTotalHashes,
    'territoryHashes': territoryHashes,
    'addressHashes': addressHashes,
    'recordHashes': recordHashes,
    'publisherIds': publisherIds.toList()..sort(),
  };

  static HourglassSyncBaseline? tryFromJson(dynamic raw) {
    if (raw is! Map) return null;
    try {
      final savedAt = (raw['savedAt'] ?? '').toString();
      if (savedAt.isEmpty) return null;
      Map<String, String> readStrMap(dynamic v) {
        if (v is! Map) return {};
        return {
          for (final e in v.entries) e.key.toString(): e.value.toString(),
        };
      }

      final pubsRaw = raw['publisherIds'];
      final pubIds = <int>{};
      if (pubsRaw is List) {
        for (final item in pubsRaw) {
          final parsed = int.tryParse(item.toString());
          if (parsed != null) pubIds.add(parsed);
        }
      }
      return HourglassSyncBaseline(
        savedAt: savedAt,
        attendanceTotalHashes: readStrMap(raw['attendanceTotalHashes']),
        territoryHashes: readStrMap(raw['territoryHashes']),
        addressHashes: readStrMap(raw['addressHashes']),
        recordHashes: readStrMap(raw['recordHashes']),
        publisherIds: pubIds,
      );
    } catch (_) {
      return null;
    }
  }

  static String _hashString(String input) =>
      sha1.convert(utf8.encode(input)).toString().substring(0, 12);
}

/// Linha resumida de assistência apenas com TOTAIS das reuniões (sem nativos/Zoom/WhatsApp).
class HourglassAttendanceTotalSummary {
  final String month;
  final List<int?> mwWeeks;
  final List<int?> weWeeks;
  final int mwTotal;
  final int mwCount;
  final double mwAvg;
  final int weTotal;
  final int weCount;
  final double weAvg;
  final bool isNew;

  const HourglassAttendanceTotalSummary({
    required this.month,
    required this.mwWeeks,
    required this.weWeeks,
    required this.mwTotal,
    required this.mwCount,
    required this.mwAvg,
    required this.weTotal,
    required this.weCount,
    required this.weAvg,
    required this.isNew,
  });

  String get formattedLine {
    String fmtWeeks(List<int?> ws) {
      final parts = <String>[];
      for (var i = 0; i < ws.length; i++) {
        if (ws[i] != null && ws[i]! > 0) parts.add('S${i + 1}:${ws[i]}');
      }
      return parts.isEmpty ? '-' : parts.join(', ');
    }

    return '$month (${isNew ? "novo" : "atualizado"}): '
        'Meio de semana [$mwTotal total, média ${mwAvg.toStringAsFixed(0)}, ${fmtWeeks(mwWeeks)}] | '
        'Fim de semana [$weTotal total, média ${weAvg.toStringAsFixed(0)}, ${fmtWeeks(weWeeks)}]';
  }
}

/// Relatório estruturado das alterações pendentes para manter o Hourglass atualizado.
class HourglassUpdateReport {
  final String? baselineDate;
  final List<HourglassAttendanceTotalSummary> attendanceUpdates;
  final List<HourglassTerritory> newTerritories;
  final List<HourglassTerritory> updatedTerritories;
  final List<HourglassTerritoryAddress> newAddresses;
  final List<HourglassTerritoryAddress> updatedAddresses;
  final List<HourglassTerritoryRecord> checkouts;
  final List<HourglassTerritoryRecord> checkins;
  final int newPublishersCount;
  final Map<int, String> territoryNumbersById;
  final Map<int, String> personNamesById;

  const HourglassUpdateReport({
    required this.baselineDate,
    required this.attendanceUpdates,
    required this.newTerritories,
    required this.updatedTerritories,
    required this.newAddresses,
    required this.updatedAddresses,
    required this.checkouts,
    required this.checkins,
    required this.newPublishersCount,
    required this.territoryNumbersById,
    required this.personNamesById,
  });

  int get totalChangesCount =>
      attendanceUpdates.length +
      newTerritories.length +
      updatedTerritories.length +
      newAddresses.length +
      updatedAddresses.length +
      checkouts.length +
      checkins.length +
      newPublishersCount;

  bool get hasChanges => totalChangesCount > 0;

  String toReadableText() {
    final sb = StringBuffer();
    sb.writeln('=== RESUMO PARA ATUALIZAR O HOURGLASS ===');
    sb.writeln(
      'Base anterior: ${baselineDate != null ? baselineDate!.split("T").first : "nenhuma (exportação completa)"}',
    );
    sb.writeln('Total de itens para lançar/conferir: $totalChangesCount');
    sb.writeln(
      'Obs.: Assistência inclui APENAS os totais das reuniões (sem Nativos, Zoom ou WhatsApp).',
    );
    sb.writeln();

    if (attendanceUpdates.isNotEmpty) {
      sb.writeln('--- ASSISTÊNCIA (TOTAIS DAS REUNIÕES) ---');
      for (final a in attendanceUpdates) {
        sb.writeln('• ${a.formattedLine}');
      }
      sb.writeln();
    }

    if (checkouts.isNotEmpty) {
      sb.writeln('--- SAÍDAS DE TERRITÓRIO (S-13 CHECK-OUT) ---');
      for (final r in checkouts) {
        final num = territoryNumbersById[r.territoryId] ?? '#${r.territoryId}';
        final holder = personNamesById[r.userId] ?? 'ID ${r.userId}';
        sb.writeln('• Cartão $num -> $holder (Saída: ${r.start})');
      }
      sb.writeln();
    }

    if (checkins.isNotEmpty) {
      sb.writeln('--- ENTRADAS / DEVOLUÇÕES (S-13 CHECK-IN) ---');
      for (final r in checkins) {
        final num = territoryNumbersById[r.territoryId] ?? '#${r.territoryId}';
        final holder = personNamesById[r.userId] ?? 'ID ${r.userId}';
        sb.writeln(
          '• Cartão $num <- $holder (Saída: ${r.start} | Entrada: ${r.end})',
        );
      }
      sb.writeln();
    }

    if (newTerritories.isNotEmpty) {
      sb.writeln('--- NOVOS CARTÕES DE TERRITÓRIO ---');
      for (final t in newTerritories) {
        final tags = t.tags.isEmpty ? '' : ' [${t.tags.join(", ")}]';
        final biz = t.business ? ' (Comercial)' : '';
        sb.writeln('• ${t.number} — ${t.locality}$tags$biz');
      }
      sb.writeln();
    }

    if (updatedTerritories.isNotEmpty) {
      sb.writeln('--- CARTÕES ATUALIZADOS (POLÍGONO / INFO / STATUS) ---');
      for (final t in updatedTerritories) {
        final st = t.disabled ? ' [Desabilitado]' : '';
        sb.writeln('• ${t.number} — ${t.locality}$st');
      }
      sb.writeln();
    }

    if (newAddresses.isNotEmpty) {
      sb.writeln('--- NOVOS ENDEREÇOS ---');
      for (final a in newAddresses) {
        final num = territoryNumbersById[a.territoryId] ?? '#${a.territoryId}';
        final dnc = a.dnc ? ' [NÃO BATER]' : '';
        final gps = a.hasValidCoordinates
            ? ' (${a.latitude!.toStringAsFixed(5)}, ${a.longitude!.toStringAsFixed(5)})'
            : '';
        sb.writeln('• [$num] ${a.displayTitle}$dnc$gps');
      }
      sb.writeln();
    }

    if (updatedAddresses.isNotEmpty) {
      sb.writeln('--- ENDEREÇOS ATUALIZADOS / TRANSFERIDOS ---');
      for (final a in updatedAddresses) {
        final num = territoryNumbersById[a.territoryId] ?? '#${a.territoryId}';
        final lw = a.lastWorked != null && a.lastWorked!.isNotEmpty
            ? ' | Últ. visita: ${a.lastWorked!.split("T").first}'
            : '';
        final dnc = a.dnc ? ' [NÃO BATER]' : '';
        sb.writeln('• [$num] ${a.displayTitle}$dnc$lw');
      }
      sb.writeln();
    }

    if (newPublishersCount > 0) {
      sb.writeln('--- PUBLICADORES ---');
      sb.writeln('• $newPublishersCount novo(s) publicador(es) cadastrado(s).');
      sb.writeln();
    }

    if (!hasChanges) {
      sb.writeln(
        'Tudo atualizado! Nenhuma alteração pendente desde a última sincronização.',
      );
    }

    return sb.toString().trim();
  }
}

/// Serviço especializado de exportação limpa e comparação delta para manter
/// o Hourglass atualizado a partir do Field Assistant.
class HourglassExportService {
  HourglassExportService._();

  static Map<String, dynamic> _stripFaKeys(Map<String, dynamic> source) {
    final cleaned = <String, dynamic>{};
    for (final entry in source.entries) {
      final k = entry.key;
      if (k.startsWith('fa_') || k.startsWith('fa')) {
        if (k.startsWith('fa_') ||
            k == 'faPublications' ||
            k == 'faScVisits' ||
            k == 'faPatch') {
          continue;
        }
      }
      if (k == 'meetingPointPt' || k == 'meetingPointTicuna') {
        continue;
      }
      cleaned[k] = entry.value;
    }
    return cleaned;
  }

  /// Converte uma linha de assistência mantendo APENAS os totais oficiais do Hourglass
  /// (sem detalhamento de Nativos, Zoom ou WhatsApp).
  static Map<String, dynamic> cleanAttendanceRow(HourglassAttendanceRow row) {
    final raw = _stripFaKeys(Map<String, dynamic>.from(row.raw));
    final mwWeeks = row.mwWeeks;
    final weWeeks = row.weWeeks;
    final mwNonZero = mwWeeks.whereType<int>().where((v) => v > 0).toList();
    final weNonZero = weWeeks.whereType<int>().where((v) => v > 0).toList();

    final mwTotal = mwNonZero.fold<int>(0, (s, v) => s + v);
    final weTotal = weNonZero.fold<int>(0, (s, v) => s + v);
    final mwCount = mwNonZero.length;
    final weCount = weNonZero.length;
    final mwAvg = mwCount > 0 ? mwTotal / mwCount : 0.0;
    final weAvg = weCount > 0 ? weTotal / weCount : 0.0;

    return {
      ...raw,
      'month': row.month,
      'attendanceGroupId': row.attendanceGroupId,
      for (var i = 0; i < 5; i++) 'mw${i + 1}': mwWeeks[i],
      for (var i = 0; i < 5; i++) 'we${i + 1}': weWeeks[i],
      'mwTotal': mwTotal,
      'mwCount': mwCount,
      'mwAvg': mwAvg,
      'weTotal': weTotal,
      'weCount': weCount,
      'weAvg': weAvg,
    };
  }

  static Map<String, dynamic> cleanTerritory(HourglassTerritory t) {
    final json = _stripFaKeys(t.toJson());
    json.remove('meetingPointPt');
    json.remove('meetingPointTicuna');
    return json;
  }

  static Map<String, dynamic> cleanTerritoryRecord(HourglassTerritoryRecord r) {
    return _stripFaKeys(r.toJson());
  }

  static Map<String, dynamic> cleanAddress(HourglassTerritoryAddress a) {
    return _stripFaKeys(a.toJson());
  }

  /// Exporta JSON estrito 100% compatível com o esquema oficial do Hourglass:
  /// - Remove extensões exclusivas do Field Assistant (`faPublications`, `faScVisits`,
  ///   `rules`, `fa_channels`, `fa_meeting_log`, `fa_added_*`, `fa_worked_*`, etc.)
  /// - Registra APENAS o total das reuniões em `attendance` (sem Nativos/Zoom/WhatsApp).
  static String exportCleanHourglassJson(
    HourglassWorkspace ws, {
    bool pretty = true,
  }) {
    final map = <String, dynamic>{
      'congregation': _stripFaKeys(ws.congregation.toJson()),
      'publishers': ws.publishers.map((p) => _stripFaKeys(p.toJson())).toList(),
      'addresses': ws.addresses
          .map((a) => _stripFaKeys(Map<String, dynamic>.from(a)))
          .toList(),
      'fsGroups': ws.fsGroups.map((g) => _stripFaKeys(g.toJson())).toList(),
      'attendance': {
        'attendance': ws.attendance.map(cleanAttendanceRow).toList(),
        'attendanceGroups': ws.attendanceGroups
            .map((g) => _stripFaKeys(Map<String, dynamic>.from(g)))
            .toList(),
      },
      'reports': ws.reports.map((r) => _stripFaKeys(r.toJson())).toList(),
      'notPublishers': ws.notPublishers
          .map((n) => _stripFaKeys(n.toJson()))
          .toList(),
      'monthlyTotals': ws.monthlyTotals
          .map((m) => _stripFaKeys(m.toJson()))
          .toList(),
      'privileges': ws.privileges,
      'territories': ws.territories.map(cleanTerritory).toList(),
      'territoryRecords': ws.territoryRecords
          .map(cleanTerritoryRecord)
          .toList(),
      'territoryAddresses': ws.territoryAddresses.map(cleanAddress).toList(),
      'userPrivileges': ws.userPrivileges,
    };

    if (pretty) {
      return const JsonEncoder.withIndent('  ').convert(map);
    }
    return jsonEncode(map);
  }

  /// Gera relatório comparativo entre o estado atual e o [baseline] salvo.
  /// Quando [baseline] é nulo, lista os meses recentes e registros ativos para
  /// conferência inicial no Hourglass.
  static HourglassUpdateReport buildUpdateReport(
    HourglassWorkspace ws, {
    HourglassSyncBaseline? baseline,
  }) {
    final territoryNumbers = {for (final t in ws.territories) t.id: t.number};
    final personNames = {
      for (final p in ws.publishers) p.id: p.fullName,
      for (final n in ws.notPublishers) n.id: n.fullName,
    };

    final attUpdates = <HourglassAttendanceTotalSummary>[];
    for (final row in ws.attendance) {
      if (row.attendanceGroupId != 0) continue;
      final clean = cleanAttendanceRow(row);
      final hash = HourglassSyncBaseline._hashString(jsonEncode(clean));
      final prev = baseline?.attendanceTotalHashes[row.month];
      final changed = baseline == null
          ? (row.mwTotal > 0 || row.weTotal > 0)
          : (prev != hash);
      if (changed) {
        attUpdates.add(
          HourglassAttendanceTotalSummary(
            month: row.month,
            mwWeeks: row.mwWeeks,
            weWeeks: row.weWeeks,
            mwTotal: (clean['mwTotal'] as num).toInt(),
            mwCount: (clean['mwCount'] as num).toInt(),
            mwAvg: (clean['mwAvg'] as num).toDouble(),
            weTotal: (clean['weTotal'] as num).toInt(),
            weCount: (clean['weCount'] as num).toInt(),
            weAvg: (clean['weAvg'] as num).toDouble(),
            isNew: prev == null,
          ),
        );
      }
    }
    attUpdates.sort((a, b) => b.month.compareTo(a.month));

    final newTerritories = <HourglassTerritory>[];
    final updatedTerritories = <HourglassTerritory>[];
    if (baseline != null) {
      for (final t in ws.territories) {
        final hash = HourglassSyncBaseline._hashString(
          jsonEncode(cleanTerritory(t)),
        );
        final prev = baseline.territoryHashes[t.id.toString()];
        if (prev == null) {
          newTerritories.add(t);
        } else if (prev != hash) {
          updatedTerritories.add(t);
        }
      }
    }

    final newAddresses = <HourglassTerritoryAddress>[];
    final updatedAddresses = <HourglassTerritoryAddress>[];
    if (baseline != null) {
      for (final a in ws.territoryAddresses) {
        final hash = HourglassSyncBaseline._hashString(
          jsonEncode(cleanAddress(a)),
        );
        final prev = baseline.addressHashes[a.id.toString()];
        if (prev == null) {
          newAddresses.add(a);
        } else if (prev != hash) {
          updatedAddresses.add(a);
        }
      }
    }

    final checkouts = <HourglassTerritoryRecord>[];
    final checkins = <HourglassTerritoryRecord>[];
    for (final r in ws.territoryRecords) {
      final hash = HourglassSyncBaseline._hashString(
        jsonEncode(cleanTerritoryRecord(r)),
      );
      final prev = baseline?.recordHashes[r.id.toString()];
      if (baseline == null) {
        if (r.isActiveCheckout) {
          checkouts.add(r);
        }
      } else if (prev != hash) {
        if (r.isActiveCheckout) {
          checkouts.add(r);
        } else {
          checkins.add(r);
        }
      }
    }
    checkouts.sort((a, b) => b.start.compareTo(a.start));
    checkins.sort((a, b) => (b.end ?? b.start).compareTo(a.end ?? a.start));

    final newPublishersCount = baseline == null
        ? 0
        : ws.publishers
              .where((p) => !baseline.publisherIds.contains(p.id))
              .length;

    return HourglassUpdateReport(
      baselineDate: baseline?.savedAt,
      attendanceUpdates: attUpdates,
      newTerritories: newTerritories,
      updatedTerritories: updatedTerritories,
      newAddresses: newAddresses,
      updatedAddresses: updatedAddresses,
      checkouts: checkouts,
      checkins: checkins,
      newPublishersCount: newPublishersCount,
      territoryNumbersById: territoryNumbers,
      personNamesById: personNames,
    );
  }
}
