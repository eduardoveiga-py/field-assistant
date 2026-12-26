import 'dart:convert';

import 'hourglass_models.dart';

/// Resultado estruturado do parser inteligente de colagem S-13.
class S13PastePreview {
  final String detectedFormat; // 'json' | 'tsv' | 'delimited'
  final List<S13ParsedEntry> matchedEntries;
  final List<String> unmatchedTerritories;
  final List<String> newPublisherNames;
  final List<String> warnings;

  const S13PastePreview({
    required this.detectedFormat,
    required this.matchedEntries,
    this.unmatchedTerritories = const [],
    this.newPublisherNames = const [],
    this.warnings = const [],
  });

  bool get hasErrors => matchedEntries.isEmpty;
}

class S13ParsedEntry {
  final int lineNumber;
  final int territoryId;
  final String territoryNumber;
  final int? publisherId;
  final String publisherName;
  final String startIso;
  final String? endIso;
  final List<String> tags;

  const S13ParsedEntry({
    required this.lineNumber,
    required this.territoryId,
    required this.territoryNumber,
    required this.publisherId,
    required this.publisherName,
    required this.startIso,
    this.endIso,
    this.tags = const [],
  });
}

/// Diagnóstico completo de saúde e cobertura dos territórios.
class TerritoryAuditReport {
  final int totalTerritories;
  final int activeTerritories;
  final List<HourglassTerritory> missingPolygon;
  final List<HourglassTerritory> missingAddresses;
  final List<HourglassTerritoryHealth> assignedOver90Days;
  final List<HourglassTerritoryHealth> overdueOver180Days;
  final List<HourglassTerritoryHealth> neverWorked;
  final List<HourglassTerritoryAddress> duplicateAddressGroups;
  final double? averageCycleDays;
  final int totalRecords;
  final int totalAddresses;
  final int totalDncAddresses;

  const TerritoryAuditReport({
    required this.totalTerritories,
    required this.activeTerritories,
    required this.missingPolygon,
    required this.missingAddresses,
    required this.assignedOver90Days,
    required this.overdueOver180Days,
    required this.neverWorked,
    required this.duplicateAddressGroups,
    required this.averageCycleDays,
    required this.totalRecords,
    required this.totalAddresses,
    required this.totalDncAddresses,
  });

  int get issueCount =>
      missingPolygon.length +
      missingAddresses.length +
      assignedOver90Days.length +
      overdueOver180Days.length +
      duplicateAddressGroups.length;
}

/// Utilitários puros para gestão avançada de territórios e S-13:
/// copiar/exportar (JSON e Planilha TSV), colar inteligente com prévia,
/// formatação de datas e auditoria completa de cobertura.
class HourglassS13Tools {
  HourglassS13Tools._();

  static String formatDateBr(String? iso) {
    final dt = _tryParseDate(iso);
    if (dt == null) return '';
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
  }

  static String? normalizeToIso(String? raw) {
    final dt = _tryParseDate(raw);
    if (dt == null) return null;
    return '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  static DateTime? _tryParseDate(String? raw) {
    if (raw == null) return null;
    final clean = raw.trim();
    if (clean.isEmpty || clean == '-' || clean == '—') return null;

    // ISO YYYY-MM-DD (or timestamp)
    final isoMatch = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(clean);
    if (isoMatch != null) {
      final y = int.parse(isoMatch.group(1)!);
      final m = int.parse(isoMatch.group(2)!);
      final d = int.parse(isoMatch.group(3)!);
      if (m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        return DateTime(y, m, d);
      }
    }

    // BR DD/MM/YYYY or DD/MM/YY or DD-MM-YYYY
    final brMatch = RegExp(r'^(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{2,4})$')
        .firstMatch(clean);
    if (brMatch != null) {
      final d = int.parse(brMatch.group(1)!);
      final m = int.parse(brMatch.group(2)!);
      var y = int.parse(brMatch.group(3)!);
      if (y < 100) y += 2000;
      if (m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        return DateTime(y, m, d);
      }
    }

    return DateTime.tryParse(clean);
  }

  static List<HourglassTerritoryRecord> _filterRecords(
    HourglassWorkspace ws, {
    Set<int>? territoryIds,
    int? serviceYear,
  }) {
    final out = ws.territoryRecords.where((r) {
      if (territoryIds != null && !territoryIds.contains(r.territoryId)) {
        return false;
      }
      if (serviceYear != null) {
        final dt = _tryParseDate(r.start) ?? _tryParseDate(r.end);
        if (dt == null ||
            HourglassWorkspace.serviceYearOfDate(dt) != serviceYear) {
          return false;
        }
      }
      return true;
    }).toList();
    out.sort((a, b) {
      final tc = a.territoryId.compareTo(b.territoryId);
      if (tc != 0) return tc;
      return a.start.compareTo(b.start);
    });
    return out;
  }

  /// Exporta registros S-13 em JSON estruturado (preserva nomes, etiquetas, datas e IDs).
  static String exportS13ToJson(
    HourglassWorkspace ws, {
    Set<int>? territoryIds,
    int? serviceYear,
  }) {
    final terrById = {for (final t in ws.territories) t.id: t};
    final pubById = {for (final p in ws.publishers) p.id: p};
    final records = _filterRecords(
      ws,
      territoryIds: territoryIds,
      serviceYear: serviceYear,
    );
    final payload = {
      'format': 'field_assistant_s13_v1',
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'serviceYear': ?serviceYear,
      'records': [
        for (final r in records)
          {
            'territoryNumber': terrById[r.territoryId]?.number ?? '',
            'territoryLocality': terrById[r.territoryId]?.locality ?? '',
            'territoryTags': terrById[r.territoryId]?.tags ?? const <String>[],
            'publisherName': pubById[r.userId]?.fullName ?? '',
            'start': r.start,
            'end': r.end,
            'tags': r.tags,
          },
      ],
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Exporta registros S-13 em formato planilha (TSV) compatível com Excel / Google Sheets.
  static String exportS13ToTsv(
    HourglassWorkspace ws, {
    Set<int>? territoryIds,
    int? serviceYear,
  }) {
    final terrById = {for (final t in ws.territories) t.id: t};
    final pubById = {for (final p in ws.publishers) p.id: p};
    final records = _filterRecords(
      ws,
      territoryIds: territoryIds,
      serviceYear: serviceYear,
    );
    final buf = StringBuffer();
    buf.writeln(
      'Território\tLocalidade\tEtiquetas Terr.\tPublicador\tRetirada\tFinalização\tEtiquetas S-13',
    );
    for (final r in records) {
      final t = terrById[r.territoryId];
      final pub = pubById[r.userId]?.fullName ?? '';
      buf.writeln(
        [
          t?.number ?? '#${r.territoryId}',
          t?.locality ?? '',
          (t?.tags ?? const []).join(', '),
          pub,
          formatDateBr(r.start),
          formatDateBr(r.end),
          r.tags.join(', '),
        ].join('\t'),
      );
    }
    return buf.toString();
  }

  /// Exporta todos os territórios (incluindo datas mais recentes, cor e cobertura) em CSV/TSV.
  static String exportTerritoriesSummaryTsv(HourglassWorkspace ws) {
    final health = ws.buildTerritoryHealthList();
    final buf = StringBuffer();
    buf.writeln(
      'Território\tLocalidade\tEtiquetas\tCor\tStatus\tDirigente Atual\tÚlt. Retirada\tÚlt. Finalização\tTotal Ciclos\tEndereços\tPolígono',
    );
    for (final h in health) {
      final t = h.territory;
      final addrCount = ws.territoryAddresses
          .where((a) => a.territoryId == t.id)
          .length;
      final latestStart = h.activeCheckout?.start ?? h.lastRecord?.start ?? '';
      final latestEnd = h.lastRecord?.end ?? '';
      buf.writeln(
        [
          t.number,
          t.locality,
          t.tags.join(', '),
          t.resolvedPolygonColorHex(),
          h.healthStatus.label,
          h.currentHolderName ?? '',
          formatDateBr(latestStart),
          formatDateBr(latestEnd),
          '${h.totalCheckoutsCount}',
          '$addrCount',
          t.extractPolygons().isNotEmpty ? 'Sim' : 'Não',
        ].join('\t'),
      );
    }
    return buf.toString();
  }

  static HourglassTerritory? _matchTerritory(
    List<HourglassTerritory> territories,
    String rawNumber,
  ) {
    final target = rawNumber.trim().toLowerCase();
    if (target.isEmpty) return null;
    for (final t in territories) {
      if (t.number.trim().toLowerCase() == target) return t;
    }
    final norm = target.replaceAll(RegExp(r'[\s\-_]'), '');
    for (final t in territories) {
      if (t.number.trim().toLowerCase().replaceAll(RegExp(r'[\s\-_]'), '') ==
          norm) {
        return t;
      }
    }
    return null;
  }

  static HourglassPublisher? _matchPublisher(
    List<HourglassPublisher> publishers,
    String rawName,
  ) {
    final target = rawName.trim().toLowerCase();
    if (target.isEmpty) return null;
    for (final p in publishers) {
      if (p.fullName.trim().toLowerCase() == target) return p;
    }
    for (final p in publishers) {
      final full = p.fullName.trim().toLowerCase();
      if (full.contains(target) || target.contains(full)) return p;
    }
    return null;
  }

  /// Faz o parsing inteligente de marcações S-13 coladas em JSON, TSV (Excel/Sheets)
  /// ou texto delimitado (`T-01 | João Silva | 01/12/2026 | 20/12/2026 | Campanha`).
  static S13PastePreview parseS13PasteText(
    HourglassWorkspace ws,
    String rawText,
  ) {
    final text = rawText.trim();
    if (text.isEmpty) {
      return const S13PastePreview(
        detectedFormat: 'delimited',
        matchedEntries: [],
        warnings: ['Nenhum texto colado.'],
      );
    }

    final matched = <S13ParsedEntry>[];
    final unmatched = <String>{};
    final newPubs = <String>{};
    final warnings = <String>[];

    // 1) JSON
    if (text.startsWith('{') || text.startsWith('[')) {
      try {
        final decoded = jsonDecode(text);
        final list = decoded is List
            ? decoded
            : (decoded is Map && decoded['records'] is List
                  ? decoded['records'] as List
                  : <dynamic>[]);
        for (var i = 0; i < list.length; i++) {
          final item = list[i];
          if (item is! Map) continue;
          final numStr = (item['territoryNumber'] ?? item['territory'] ?? '')
              .toString()
              .trim();
          final t = _matchTerritory(ws.territories, numStr);
          if (t == null) {
            unmatched.add(numStr.isEmpty ? 'Linha ${i + 1}' : numStr);
            continue;
          }
          final startIso = normalizeToIso(item['start']?.toString());
          if (startIso == null) {
            warnings.add(
              'Linha ${i + 1} (${t.number}): data de retirada inválida.',
            );
            continue;
          }
          final endIso = normalizeToIso(item['end']?.toString());
          final pubName = (item['publisherName'] ?? item['publisher'] ?? '')
              .toString()
              .trim();
          final pub = _matchPublisher(ws.publishers, pubName);
          if (pub == null && pubName.isNotEmpty) {
            newPubs.add(pubName);
          }
          final rawTags = item['tags'];
          final tags = rawTags is List
              ? rawTags
                    .map((e) => e.toString().trim())
                    .where((e) => e.isNotEmpty)
                    .toList()
              : (rawTags is String
                    ? rawTags
                          .split(',')
                          .map((e) => e.trim())
                          .where((e) => e.isNotEmpty)
                          .toList()
                    : const <String>[]);
          matched.add(
            S13ParsedEntry(
              lineNumber: i + 1,
              territoryId: t.id,
              territoryNumber: t.number,
              publisherId: pub?.id,
              publisherName: pub?.fullName ?? pubName,
              startIso: startIso,
              endIso: endIso,
              tags: tags,
            ),
          );
        }
        return S13PastePreview(
          detectedFormat: 'json',
          matchedEntries: matched,
          unmatchedTerritories: unmatched.toList()..sort(),
          newPublisherNames: newPubs.toList()..sort(),
          warnings: warnings,
        );
      } catch (e) {
        warnings.add('JSON inválido, tentando leitura por linhas: $e');
      }
    }

    // 2) TSV (Excel / Google Sheets) ou linhas delimitadas (| ou ;)
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trimRight())
        .where((l) => l.trim().isNotEmpty)
        .toList();
    final isTsv = lines.any((l) => l.contains('\t'));

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      final cols = isTsv
          ? line.split('\t').map((c) => c.trim()).toList()
          : (line.contains('|')
                ? line.split('|').map((c) => c.trim()).toList()
                : line.split(';').map((c) => c.trim()).toList());
      if (cols.isEmpty) continue;
      // Ignora cabeçalho
      final firstLower = cols.first.toLowerCase();
      if (i == 0 && (firstLower.contains('territ') || firstLower == 'cartão')) {
        continue;
      }

      final tNum = cols[0];
      final t = _matchTerritory(ws.territories, tNum);
      if (t == null) {
        unmatched.add(tNum.isEmpty ? 'Linha ${i + 1}' : tNum);
        continue;
      }

      // Detecta formato:
      // 7 cols (export TSV): Terr | Local | TerrTags | Pub | Start | End | S13Tags
      // 4-5 cols: Terr | Pub | Start | End | [S13Tags]
      String pubName = '';
      String? startIso;
      String? endIso;
      List<String> tags = const [];

      if (cols.length >= 6) {
        pubName = cols[3];
        startIso = normalizeToIso(cols[4]);
        endIso = normalizeToIso(cols[5]);
        if (cols.length >= 7 && cols[6].isNotEmpty) {
          tags = cols[6]
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      } else {
        if (cols.length >= 2) pubName = cols[1];
        if (cols.length >= 3) startIso = normalizeToIso(cols[2]);
        if (cols.length >= 4) endIso = normalizeToIso(cols[3]);
        if (cols.length >= 5 && cols[4].isNotEmpty) {
          tags = cols[4]
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      }

      if (startIso == null) {
        warnings.add(
          'Linha ${i + 1} (${t.number}): data de retirada não reconhecida.',
        );
        continue;
      }
      final pub = _matchPublisher(ws.publishers, pubName);
      if (pub == null && pubName.isNotEmpty) {
        newPubs.add(pubName);
      }

      matched.add(
        S13ParsedEntry(
          lineNumber: i + 1,
          territoryId: t.id,
          territoryNumber: t.number,
          publisherId: pub?.id,
          publisherName: pub?.fullName ?? pubName,
          startIso: startIso,
          endIso: endIso,
          tags: tags,
        ),
      );
    }

    return S13PastePreview(
      detectedFormat: isTsv ? 'tsv' : 'delimited',
      matchedEntries: matched,
      unmatchedTerritories: unmatched.toList()..sort(),
      newPublisherNames: newPubs.toList()..sort(),
      warnings: warnings,
    );
  }

  /// Faz o parsing inteligente de marcações S-13 para UM único cartão.
  /// Aceita JSON, TSV/Excel, ou linhas simples com ou sem o número do cartão:
  /// - `João Silva | 01/12/2026 | 20/12/2026 | Campanha`
  /// - `T-01 | João Silva | 01/12/2026 | 20/12/2026 | Campanha`
  /// - `01/12/2026 | 20/12/2026`
  static S13PastePreview parseS13PasteTextForCard(
    HourglassWorkspace ws,
    HourglassTerritory card,
    String rawText,
  ) {
    final text = rawText.trim();
    if (text.isEmpty) {
      return const S13PastePreview(
        detectedFormat: 'delimited',
        matchedEntries: [],
        warnings: ['Nenhum texto colado.'],
      );
    }

    final matched = <S13ParsedEntry>[];
    final newPubs = <String>{};
    final warnings = <String>[];

    // 1) JSON
    if (text.startsWith('{') || text.startsWith('[')) {
      try {
        final decoded = jsonDecode(text);
        final list = decoded is List
            ? decoded
            : (decoded is Map && decoded['records'] is List
                  ? decoded['records'] as List
                  : <dynamic>[]);
        for (var i = 0; i < list.length; i++) {
          final item = list[i];
          if (item is! Map) continue;
          final startIso = normalizeToIso(item['start']?.toString());
          if (startIso == null) {
            warnings.add('Linha ${i + 1}: data de retirada inválida.');
            continue;
          }
          final endIso = normalizeToIso(item['end']?.toString());
          final pubName = (item['publisherName'] ?? item['publisher'] ?? '')
              .toString()
              .trim();
          final pub = _matchPublisher(ws.publishers, pubName);
          if (pub == null && pubName.isNotEmpty) newPubs.add(pubName);
          final rawTags = item['tags'];
          final tags = rawTags is List
              ? rawTags
                    .map((e) => e.toString().trim())
                    .where((e) => e.isNotEmpty)
                    .toList()
              : (rawTags is String
                    ? rawTags
                          .split(',')
                          .map((e) => e.trim())
                          .where((e) => e.isNotEmpty)
                          .toList()
                    : const <String>[]);
          matched.add(
            S13ParsedEntry(
              lineNumber: i + 1,
              territoryId: card.id,
              territoryNumber: card.number,
              publisherId: pub?.id,
              publisherName: pub?.fullName ?? pubName,
              startIso: startIso,
              endIso: endIso,
              tags: tags,
            ),
          );
        }
        return S13PastePreview(
          detectedFormat: 'json',
          matchedEntries: matched,
          newPublisherNames: newPubs.toList()..sort(),
          warnings: warnings,
        );
      } catch (e) {
        warnings.add('JSON inválido, tentando leitura por linhas: $e');
      }
    }

    // 2) TSV ou delimitado (| ou ;)
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trimRight())
        .where((l) => l.trim().isNotEmpty)
        .toList();
    final isTsv = lines.any((l) => l.contains('\t'));
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      final cols = isTsv
          ? line.split('\t').map((c) => c.trim()).toList()
          : (line.contains('|')
                ? line.split('|').map((c) => c.trim()).toList()
                : line.split(';').map((c) => c.trim()).toList());
      if (cols.isEmpty) continue;
      final firstLower = cols.first.toLowerCase();
      if (i == 0 &&
          (firstLower.contains('territ') ||
              firstLower.contains('publicador') ||
              firstLower.contains('retirada'))) {
        continue;
      }

      String pubName = '';
      String? startIso;
      String? endIso;
      List<String> tags = const [];

      if (cols.length >= 6) {
        // Formato exportação TSV completo
        pubName = cols[3];
        startIso = normalizeToIso(cols[4]);
        endIso = normalizeToIso(cols[5]);
        if (cols.length >= 7 && cols[6].isNotEmpty) {
          tags = cols[6]
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      } else if (normalizeToIso(cols[0]) != null) {
        // Somente datas: "01/12/2026 | 20/12/2026 | [Tag]"
        startIso = normalizeToIso(cols[0]);
        if (cols.length >= 2) endIso = normalizeToIso(cols[1]);
        if (cols.length >= 3 && cols[2].isNotEmpty) {
          tags = cols[2]
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      } else if (cols.length >= 2 && normalizeToIso(cols[1]) != null) {
        // "João Silva | 01/12/2026 | 20/12/2026 | [Tag]"
        pubName = cols[0];
        startIso = normalizeToIso(cols[1]);
        if (cols.length >= 3) endIso = normalizeToIso(cols[2]);
        if (cols.length >= 4 && cols[3].isNotEmpty) {
          tags = cols[3]
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      } else {
        // "T-01 | João Silva | 01/12/2026 | 20/12/2026 | [Tag]"
        if (cols.length >= 2) pubName = cols[1];
        if (cols.length >= 3) startIso = normalizeToIso(cols[2]);
        if (cols.length >= 4) endIso = normalizeToIso(cols[3]);
        if (cols.length >= 5 && cols[4].isNotEmpty) {
          tags = cols[4]
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      }

      if (startIso == null) {
        warnings.add('Linha ${i + 1}: data de retirada não reconhecida.');
        continue;
      }
      final pub = _matchPublisher(ws.publishers, pubName);
      if (pub == null && pubName.isNotEmpty) newPubs.add(pubName);

      matched.add(
        S13ParsedEntry(
          lineNumber: i + 1,
          territoryId: card.id,
          territoryNumber: card.number,
          publisherId: pub?.id,
          publisherName: pub?.fullName ?? pubName,
          startIso: startIso,
          endIso: endIso,
          tags: tags,
        ),
      );
    }

    return S13PastePreview(
      detectedFormat: isTsv ? 'tsv' : 'delimited',
      matchedEntries: matched,
      newPublisherNames: newPubs.toList()..sort(),
      warnings: warnings,
    );
  }

  /// Constrói relatório completo de auditoria, gargalos e oportunidades de melhoria.
  static TerritoryAuditReport buildTerritoryAudit(
    HourglassWorkspace ws, {
    DateTime? now,
  }) {
    final refNow = now ?? DateTime.now();
    final healthList = ws.buildTerritoryHealthList(now: refNow);
    final addrByTid = <int, List<HourglassTerritoryAddress>>{};
    for (final a in ws.territoryAddresses) {
      addrByTid.putIfAbsent(a.territoryId, () => []).add(a);
    }

    final missingPolygon = <HourglassTerritory>[];
    final missingAddresses = <HourglassTerritory>[];
    final assignedOver90 = <HourglassTerritoryHealth>[];
    final overdue180 = <HourglassTerritoryHealth>[];
    final neverWorked = <HourglassTerritoryHealth>[];

    for (final h in healthList) {
      if (h.territory.disabled) continue;
      if (h.territory.extractPolygons().isEmpty) {
        missingPolygon.add(h.territory);
      }
      if ((addrByTid[h.territory.id] ?? const []).isEmpty) {
        missingAddresses.add(h.territory);
      }
      if (h.healthStatus == HourglassTerritoryHealthStatus.overdueOver180d) {
        overdue180.add(h);
      } else if (h.healthStatus == HourglassTerritoryHealthStatus.neverWorked) {
        neverWorked.add(h);
      }
      final active = h.activeCheckout;
      if (active != null) {
        final sDt = _tryParseDate(active.start);
        if (sDt != null && refNow.difference(sDt).inDays >= 90) {
          assignedOver90.add(h);
        }
      }
    }

    // Endereços com mesmo título normalizado dentro do mesmo território
    final dupAddrs = <HourglassTerritoryAddress>[];
    final seenKey = <String, int>{};
    for (final a in ws.territoryAddresses) {
      final normTitle = a.line1.trim().toLowerCase();
      if (normTitle.isEmpty || normTitle.startsWith('ponto (')) continue;
      final key = '${a.territoryId}|$normTitle';
      seenKey[key] = (seenKey[key] ?? 0) + 1;
      if (seenKey[key]! > 1) {
        dupAddrs.add(a);
      }
    }

    // Média de dias para conclusão dos ciclos finalizados
    var totalDays = 0;
    var completedCount = 0;
    for (final r in ws.territoryRecords) {
      final s = _tryParseDate(r.start);
      final e = _tryParseDate(r.end);
      if (s != null && e != null && !e.isBefore(s)) {
        totalDays += e.difference(s).inDays;
        completedCount++;
      }
    }

    return TerritoryAuditReport(
      totalTerritories: ws.territories.length,
      activeTerritories: ws.territories.where((t) => !t.disabled).length,
      missingPolygon: missingPolygon,
      missingAddresses: missingAddresses,
      assignedOver90Days: assignedOver90,
      overdueOver180Days: overdue180,
      neverWorked: neverWorked,
      duplicateAddressGroups: dupAddrs,
      averageCycleDays: completedCount > 0 ? totalDays / completedCount : null,
      totalRecords: ws.territoryRecords.length,
      totalAddresses: ws.territoryAddresses.length,
      totalDncAddresses: ws.territoryAddresses.where((a) => a.dnc).length,
    );
  }
}
