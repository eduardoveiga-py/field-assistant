import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

enum HourglassPublicationAlertSeverity { urgent, attention, info }

enum HourglassPublicationStockStatus {
  lowSupply('Estoque Baixo'),
  stagnant('Pouco Giro'),
  excess('Excesso'),
  normal('Equilibrado');

  final String label;
  const HourglassPublicationStockStatus(this.label);
}

class HourglassPublicationCategory {
  final String id;
  final String name;
  final int sortOrder;

  const HourglassPublicationCategory({
    required this.id,
    required this.name,
    this.sortOrder = 0,
  });

  factory HourglassPublicationCategory.fromJson(Map<String, dynamic> json) {
    return HourglassPublicationCategory(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'sortOrder': sortOrder,
  };

  HourglassPublicationCategory copyWith({
    String? id,
    String? name,
    int? sortOrder,
  }) {
    return HourglassPublicationCategory(
      id: id ?? this.id,
      name: name ?? this.name,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }
}

class HourglassPublicationItem {
  final String id;
  final String code;
  final String orderCode;
  final String language;
  final String reportName;
  final String fullName;
  final String categoryId;
  final bool isOutros;
  final bool includeInS28;
  final bool active;
  final int sortOrder;
  final String? notes;

  const HourglassPublicationItem({
    required this.id,
    required this.code,
    this.orderCode = '',
    this.language = 'Ticuna',
    required this.reportName,
    required this.fullName,
    required this.categoryId,
    this.isOutros = false,
    this.includeInS28 = true,
    this.active = true,
    this.sortOrder = 0,
    this.notes,
  });

  String get s28DisplayLabel {
    final cleanRep = reportName.trim();
    if (isOutros) return cleanRep.isNotEmpty ? cleanRep : 'Outros';
    final cleanCode = code.trim();
    if (cleanCode.isEmpty) return cleanRep;
    if (cleanRep.startsWith('($cleanCode)')) return cleanRep;
    return '($cleanCode) $cleanRep';
  }

  String get orderCodeWithLanguage {
    final base = orderCode.trim().isNotEmpty
        ? orderCode.trim()
        : (isOutros ? reportName.trim() : code.trim());
    return language.trim().isNotEmpty ? '$base | ${language.trim()}' : base;
  }

  String get displayTitle =>
      fullName.trim().isNotEmpty ? fullName.trim() : s28DisplayLabel;

  factory HourglassPublicationItem.fromJson(Map<String, dynamic> json) {
    return HourglassPublicationItem(
      id: json['id']?.toString() ?? '',
      code: json['code']?.toString() ?? '',
      orderCode: json['orderCode']?.toString() ?? '',
      language: json['language']?.toString() ?? 'Ticuna',
      reportName: json['reportName']?.toString() ?? '',
      fullName: json['fullName']?.toString() ?? '',
      categoryId: json['categoryId']?.toString() ?? '',
      isOutros: json['isOutros'] == true,
      includeInS28: json['includeInS28'] != false,
      active: json['active'] != false,
      sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      notes: json['notes']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'code': code,
    'orderCode': orderCode,
    'language': language,
    'reportName': reportName,
    'fullName': fullName,
    'categoryId': categoryId,
    'isOutros': isOutros,
    'includeInS28': includeInS28,
    'active': active,
    'sortOrder': sortOrder,
    if (notes != null && notes!.trim().isNotEmpty) 'notes': notes,
  };

  HourglassPublicationItem copyWith({
    String? id,
    String? code,
    String? orderCode,
    String? language,
    String? reportName,
    String? fullName,
    String? categoryId,
    bool? isOutros,
    bool? includeInS28,
    bool? active,
    int? sortOrder,
    String? notes,
  }) {
    return HourglassPublicationItem(
      id: id ?? this.id,
      code: code ?? this.code,
      orderCode: orderCode ?? this.orderCode,
      language: language ?? this.language,
      reportName: reportName ?? this.reportName,
      fullName: fullName ?? this.fullName,
      categoryId: categoryId ?? this.categoryId,
      isOutros: isOutros ?? this.isOutros,
      includeInS28: includeInS28 ?? this.includeInS28,
      active: active ?? this.active,
      sortOrder: sortOrder ?? this.sortOrder,
      notes: notes ?? this.notes,
    );
  }
}

class HourglassPublicationMonthlyLine {
  final String publicationId;
  final int closingStock;
  final int received;
  final int? openingStock;
  final int? recountAdjustment;
  final int? outgoingOverride;
  final bool isSimulated;
  final String? note;

  const HourglassPublicationMonthlyLine({
    required this.publicationId,
    required this.closingStock,
    this.received = 0,
    this.openingStock,
    this.recountAdjustment,
    this.outgoingOverride,
    this.isSimulated = false,
    this.note,
  });

  factory HourglassPublicationMonthlyLine.fromJson(Map<String, dynamic> json) {
    return HourglassPublicationMonthlyLine(
      publicationId: json['publicationId']?.toString() ?? '',
      closingStock: (json['closingStock'] as num?)?.toInt() ?? 0,
      received: (json['received'] as num?)?.toInt() ?? 0,
      openingStock: (json['openingStock'] as num?)?.toInt(),
      recountAdjustment: (json['recountAdjustment'] as num?)?.toInt(),
      outgoingOverride: (json['outgoingOverride'] as num?)?.toInt(),
      isSimulated: json['isSimulated'] == true,
      note: json['note']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'publicationId': publicationId,
    'closingStock': closingStock,
    'received': received,
    if (openingStock != null) 'openingStock': openingStock,
    if (recountAdjustment != null && recountAdjustment != 0)
      'recountAdjustment': recountAdjustment,
    if (outgoingOverride != null) 'outgoingOverride': outgoingOverride,
    if (isSimulated) 'isSimulated': isSimulated,
    if (note != null && note!.trim().isNotEmpty) 'note': note,
  };

  HourglassPublicationMonthlyLine copyWith({
    int? closingStock,
    int? received,
    int? openingStock,
    int? recountAdjustment,
    bool clearRecountAdjustment = false,
    int? outgoingOverride,
    bool clearOutgoingOverride = false,
    bool? isSimulated,
    String? note,
  }) {
    return HourglassPublicationMonthlyLine(
      publicationId: publicationId,
      closingStock: closingStock ?? this.closingStock,
      received: received ?? this.received,
      openingStock: openingStock ?? this.openingStock,
      recountAdjustment: clearRecountAdjustment
          ? null
          : (recountAdjustment ?? this.recountAdjustment),
      outgoingOverride: clearOutgoingOverride
          ? null
          : (outgoingOverride ?? this.outgoingOverride),
      isSimulated: isSimulated ?? this.isSimulated,
      note: note ?? this.note,
    );
  }
}

class HourglassPublicationMonthReport {
  final String month; // YYYY-MM
  final bool isCounted;
  final bool isSimulated;
  final int studyWatchtowerRequested;
  final int workbookRequested;
  final String? notes;
  final Map<String, HourglassPublicationMonthlyLine> linesByPubId;

  const HourglassPublicationMonthReport({
    required this.month,
    this.isCounted = true,
    this.isSimulated = false,
    this.studyWatchtowerRequested = 0,
    this.workbookRequested = 0,
    this.notes,
    this.linesByPubId = const {},
  });

  factory HourglassPublicationMonthReport.fromJson(Map<String, dynamic> json) {
    final rawLines = json['lines'];
    final map = <String, HourglassPublicationMonthlyLine>{};
    if (rawLines is List) {
      for (final l in rawLines.whereType<Map>()) {
        final line = HourglassPublicationMonthlyLine.fromJson(
          Map<String, dynamic>.from(l),
        );
        if (line.publicationId.isNotEmpty) {
          map[line.publicationId] = line;
        }
      }
    } else if (rawLines is Map) {
      rawLines.forEach((k, v) {
        if (v is Map) {
          final m = Map<String, dynamic>.from(v);
          m['publicationId'] ??= k.toString();
          final line = HourglassPublicationMonthlyLine.fromJson(m);
          if (line.publicationId.isNotEmpty) {
            map[line.publicationId] = line;
          }
        }
      });
    }
    return HourglassPublicationMonthReport(
      month: json['month']?.toString() ?? '',
      isCounted: json['isCounted'] != false,
      isSimulated: json['isSimulated'] == true,
      studyWatchtowerRequested:
          (json['studyWatchtowerRequested'] as num?)?.toInt() ?? 0,
      workbookRequested: (json['workbookRequested'] as num?)?.toInt() ?? 0,
      notes: json['notes']?.toString(),
      linesByPubId: map,
    );
  }

  Map<String, dynamic> toJson() => {
    'month': month,
    'isCounted': isCounted,
    'isSimulated': isSimulated,
    'studyWatchtowerRequested': studyWatchtowerRequested,
    'workbookRequested': workbookRequested,
    if (notes != null && notes!.trim().isNotEmpty) 'notes': notes,
    'lines': [for (final l in linesByPubId.values) l.toJson()],
  };

  HourglassPublicationMonthReport copyWith({
    String? month,
    bool? isCounted,
    bool? isSimulated,
    int? studyWatchtowerRequested,
    int? workbookRequested,
    String? notes,
    Map<String, HourglassPublicationMonthlyLine>? linesByPubId,
  }) {
    return HourglassPublicationMonthReport(
      month: month ?? this.month,
      isCounted: isCounted ?? this.isCounted,
      isSimulated: isSimulated ?? this.isSimulated,
      studyWatchtowerRequested:
          studyWatchtowerRequested ?? this.studyWatchtowerRequested,
      workbookRequested: workbookRequested ?? this.workbookRequested,
      notes: notes ?? this.notes,
      linesByPubId: linesByPubId ?? this.linesByPubId,
    );
  }
}

class HourglassPublicationItemAnalysis {
  final HourglassPublicationItem item;
  final HourglassPublicationCategory category;
  final String month;
  final int openingStock;
  final int receivedInMonth;
  final int closingStock;
  final int outgoingInMonth;
  final int recountAdjustment;
  final double avgMonthly6m;
  final double avgMonthly12m;
  final int totalOutgoing12m;
  final int totalReceived12m;
  final int monthsActiveIn6m;
  final int zeroMovementStreakMonths;
  final double? monthsOfSupply;
  final int suggestedOrderQty;
  final HourglassPublicationStockStatus status;

  const HourglassPublicationItemAnalysis({
    required this.item,
    required this.category,
    required this.month,
    required this.openingStock,
    required this.receivedInMonth,
    required this.closingStock,
    required this.outgoingInMonth,
    required this.recountAdjustment,
    required this.avgMonthly6m,
    required this.avgMonthly12m,
    required this.totalOutgoing12m,
    required this.totalReceived12m,
    required this.monthsActiveIn6m,
    required this.zeroMovementStreakMonths,
    required this.monthsOfSupply,
    required this.suggestedOrderQty,
    required this.status,
  });

  String get formattedAvg6m {
    if ((avgMonthly6m - avgMonthly6m.roundToDouble()).abs() < 0.05) {
      return avgMonthly6m.round().toString();
    }
    return avgMonthly6m.toStringAsFixed(1);
  }
}

class HourglassPublicationAlert {
  final HourglassPublicationAlertSeverity severity;
  final String category;
  final String title;
  final String detail;
  final String? publicationId;

  const HourglassPublicationAlert({
    required this.severity,
    required this.category,
    required this.title,
    required this.detail,
    this.publicationId,
  });
}

class HourglassPublicationMonthAggregate {
  final String month;
  final int totalStock;
  final int totalReceived;
  final int totalOutgoing;
  final int studyWatchtowerRequested;
  final int workbookRequested;
  final bool isSimulated;

  const HourglassPublicationMonthAggregate({
    required this.month,
    required this.totalStock,
    required this.totalReceived,
    required this.totalOutgoing,
    required this.studyWatchtowerRequested,
    required this.workbookRequested,
    required this.isSimulated,
  });
}

class HourglassPublicationS28Summary {
  final String month;
  final int recentSubmittedCount;
  final List<
    ({
      HourglassPublicationCategory category,
      List<HourglassPublicationItemAnalysis> rows,
    })
  >
  groupedRows;

  const HourglassPublicationS28Summary({
    required this.month,
    required this.recentSubmittedCount,
    required this.groupedRows,
  });
}

class HourglassPublicationsState {
  final List<HourglassPublicationCategory> categories;
  final List<HourglassPublicationItem> items;
  final List<HourglassPublicationMonthReport> months;
  final Map<String, String> thumbnailsBase64;
  final bool initialized;
  final bool coversSeeded;
  final bool s28OutrosUpgraded;
  final bool dec2025Reconciled;

  const HourglassPublicationsState({
    this.categories = const [],
    this.items = const [],
    this.months = const [],
    this.thumbnailsBase64 = const {},
    this.initialized = false,
    this.coversSeeded = false,
    this.s28OutrosUpgraded = false,
    this.dec2025Reconciled = false,
  });

  bool get isEmpty => categories.isEmpty && items.isEmpty && months.isEmpty;
  bool get isNotEmpty => !isEmpty;

  List<String> get availableMonthKeys {
    final keys = [
      for (final m in months)
        if (m.month.trim().isNotEmpty) m.month.trim(),
    ]..sort();
    return keys;
  }

  String? get latestMonthKey {
    final keys = availableMonthKeys;
    return keys.isNotEmpty ? keys.last : null;
  }

  Map<String, HourglassPublicationCategory> get categoriesById => {
    for (final c in categories) c.id: c,
  };

  Map<String, HourglassPublicationItem> get itemsById => {
    for (final i in items) i.id: i,
  };

  static const String defaultBookIconThumbKey = '__default_book_icon__';

  bool hasRealThumbnail(String publicationId) {
    if (publicationId.startsWith('__')) return false;
    return thumbnailBytesFor(publicationId) != null;
  }

  Uint8List? thumbnailBytesFor(String publicationId) {
    final raw = thumbnailsBase64[publicationId]?.trim() ?? '';
    if (raw.isEmpty) return null;
    try {
      final idx = raw.indexOf('base64,');
      final payload = idx >= 0 ? raw.substring(idx + 7) : raw;
      final bytes = base64Decode(payload);
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  /// Retorna a miniatura real cadastrada da publicação ou, na ausência dela,
  /// o ícone padrão de livro salvo em [defaultBookIconThumbKey].
  Uint8List? thumbnailOrDefaultBytesFor(String publicationId) {
    return thumbnailBytesFor(publicationId) ??
        thumbnailBytesFor(defaultBookIconThumbKey);
  }

  HourglassPublicationMonthReport? monthReportFor(String monthKey) {
    for (final m in months) {
      if (m.month == monthKey) return m;
    }
    return null;
  }

  static List<String> trailingMonthKeys(String endMonthKey, int count) {
    final parts = endMonthKey.split('-');
    if (parts.length != 2) return [endMonthKey];
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (y == null || m == null) return [endMonthKey];
    final out = <String>[];
    for (var offset = count - 1; offset >= 0; offset--) {
      final dt = DateTime(y, m - offset, 1);
      out.add('${dt.year}-${dt.month.toString().padLeft(2, '0')}');
    }
    return out;
  }

  /// Retorna os até [count] meses efetivamente contados (`isCounted == true`)
  /// mais recentes até [endMonthKey], ignorando meses sem contagem como Out/2026.
  List<String> recentCountedMonthKeys(String endMonthKey, {int count = 6}) {
    final keys = [
      for (final m in months)
        if (m.month.compareTo(endMonthKey) <= 0 && m.isCounted) m.month,
    ]..sort();
    if (keys.length <= count) return keys;
    return keys.sublist(keys.length - count);
  }

  static String previousMonthKey(String monthKey) {
    final parts = monthKey.split('-');
    if (parts.length != 2) return monthKey;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (y == null || m == null) return monthKey;
    final dt = DateTime(y, m - 1, 1);
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
  }

  static String nextMonthKey(String monthKey) {
    final parts = monthKey.split('-');
    if (parts.length != 2) return monthKey;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (y == null || m == null) return monthKey;
    final dt = DateTime(y, m + 1, 1);
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
  }

  static String formatMonthPt(String monthKey) {
    const names = [
      'Janeiro',
      'Fevereiro',
      'Março',
      'Abril',
      'Maio',
      'Junho',
      'Julho',
      'Agosto',
      'Setembro',
      'Outubro',
      'Novembro',
      'Dezembro',
    ];
    final parts = monthKey.split('-');
    if (parts.length != 2) return monthKey;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (y == null || m == null || m < 1 || m > 12) return monthKey;
    return '${names[m - 1]} de $y';
  }

  /// Calcula entrada/saída/ajuste exatos de uma publicação em cada mês disponível até [targetMonthKey].
  ({int opening, int received, int closing, int outgoing, int adjustment})
  computeMonthlyNumbers(String pubId, String targetMonthKey) {
    final sortedMonths = List<HourglassPublicationMonthReport>.from(months)
      ..sort((a, b) => a.month.compareTo(b.month));
    int? prevClosing;
    for (final m in sortedMonths) {
      final line = m.linesByPubId[pubId];
      if (line == null) {
        if (m.month == targetMonthKey) {
          return (
            opening: prevClosing ?? 0,
            received: 0,
            closing: 0,
            outgoing: 0,
            adjustment: 0,
          );
        }
        continue;
      }
      final opening = prevClosing ?? line.openingStock ?? 0;
      final explicitAdj = line.recountAdjustment ?? 0;
      int outgoing;
      int adjustment;
      if (line.outgoingOverride != null) {
        outgoing = math.max(0, line.outgoingOverride!);
        adjustment = line.closingStock - (opening + line.received - outgoing);
      } else {
        final rawOut =
            opening + line.received + explicitAdj - line.closingStock;
        if (rawOut >= 0) {
          outgoing = rawOut;
          adjustment = explicitAdj;
        } else {
          outgoing = 0;
          adjustment = explicitAdj + (-rawOut);
        }
      }
      if (m.month == targetMonthKey) {
        return (
          opening: opening,
          received: line.received,
          closing: line.closingStock,
          outgoing: outgoing,
          adjustment: adjustment,
        );
      }
      prevClosing = line.closingStock;
    }
    return (
      opening: prevClosing ?? 0,
      received: 0,
      closing: 0,
      outgoing: 0,
      adjustment: 0,
    );
  }

  /// Constrói análise gerencial completa de todas as publicações no mês [monthKey].
  List<HourglassPublicationItemAnalysis> analyzeMonth(
    String monthKey, {
    bool onlyPresentInMonth = true,
  }) {
    final report = monthReportFor(monthKey);
    final sortedCats = List<HourglassPublicationCategory>.from(categories)
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final catMap = {for (final c in sortedCats) c.id: c};

    final counted6m = recentCountedMonthKeys(monthKey, count: 6);
    final keys6m = counted6m.isNotEmpty
        ? counted6m
        : trailingMonthKeys(monthKey, 6);
    final keys12m = trailingMonthKeys(monthKey, 12);
    final reportsByKey = {for (final m in months) m.month: m};

    final sortedItems = List<HourglassPublicationItem>.from(items)
      ..sort((a, b) {
        final ca = catMap[a.categoryId]?.sortOrder ?? 999;
        final cb = catMap[b.categoryId]?.sortOrder ?? 999;
        if (ca != cb) return ca.compareTo(cb);
        if (a.isOutros != b.isOutros) return a.isOutros ? 1 : -1;
        if (a.sortOrder != b.sortOrder) {
          return a.sortOrder.compareTo(b.sortOrder);
        }
        return a.code.toLowerCase().compareTo(b.code.toLowerCase());
      });

    final out = <HourglassPublicationItemAnalysis>[];
    for (final item in sortedItems) {
      final lineInTarget = report?.linesByPubId[item.id];
      if (onlyPresentInMonth && lineInTarget == null) continue;

      final cat =
          catMap[item.categoryId] ??
          HourglassPublicationCategory(
            id: item.categoryId,
            name: item.categoryId.isEmpty ? 'Outras' : item.categoryId,
            sortOrder: 999,
          );

      final curNums = computeMonthlyNumbers(item.id, monthKey);

      var sumOut6m = 0;
      var active6m = 0;
      for (final mk in keys6m) {
        final r = reportsByKey[mk];
        if (r != null && r.isCounted && r.linesByPubId.containsKey(item.id)) {
          active6m++;
          sumOut6m += computeMonthlyNumbers(item.id, mk).outgoing;
        }
      }
      final avg6m = active6m > 0 ? sumOut6m / active6m : 0.0;

      var sumOut12m = 0;
      var sumRec12m = 0;
      var active12m = 0;
      for (final mk in keys12m) {
        final r = reportsByKey[mk];
        if (r != null &&
            (r.isCounted || r.isSimulated) &&
            r.linesByPubId.containsKey(item.id)) {
          active12m++;
          final nums = computeMonthlyNumbers(item.id, mk);
          sumOut12m += nums.outgoing;
          sumRec12m += nums.received;
        }
      }
      final avg12m = active12m > 0 ? sumOut12m / active12m : 0.0;

      // Calcula sequência recente de meses com saída zero até monthKey
      var zeroStreak = 0;
      for (final mk in keys6m.reversed) {
        final r = reportsByKey[mk];
        if (r == null || !r.linesByPubId.containsKey(item.id)) break;
        if (computeMonthlyNumbers(item.id, mk).outgoing == 0) {
          zeroStreak++;
        } else {
          break;
        }
      }

      final monthsOfSupply = avg6m > 0.01
          ? curNums.closing / avg6m
          : (curNums.closing > 0 ? null : 0.0);

      // Meta conservadora de estoque de segurança: 4 meses de giro médio
      final desiredBuffer = (avg6m * 4.0).ceil();
      final suggestedOrder =
          (!item.isOutros && avg6m > 0 && curNums.closing < avg6m * 2.0)
          ? math.max(0, desiredBuffer - curNums.closing)
          : 0;

      final HourglassPublicationStockStatus status;
      if (curNums.closing <= 5 ||
          (monthsOfSupply != null && monthsOfSupply < 2.0 && avg6m >= 1.0)) {
        status = HourglassPublicationStockStatus.lowSupply;
      } else if (curNums.closing > 20 &&
          (zeroStreak >= 2 || (avg6m < 3.0 && curNums.closing >= 150))) {
        status = HourglassPublicationStockStatus.stagnant;
      } else if (curNums.closing >= 700 ||
          (monthsOfSupply != null &&
              monthsOfSupply >= 18.0 &&
              curNums.closing >= 150)) {
        status = HourglassPublicationStockStatus.excess;
      } else {
        status = HourglassPublicationStockStatus.normal;
      }

      out.add(
        HourglassPublicationItemAnalysis(
          item: item,
          category: cat,
          month: monthKey,
          openingStock: curNums.opening,
          receivedInMonth: curNums.received,
          closingStock: curNums.closing,
          outgoingInMonth: curNums.outgoing,
          recountAdjustment: curNums.adjustment,
          avgMonthly6m: avg6m,
          avgMonthly12m: avg12m,
          totalOutgoing12m: sumOut12m,
          totalReceived12m: sumRec12m,
          monthsActiveIn6m: active6m,
          zeroMovementStreakMonths: zeroStreak,
          monthsOfSupply: monthsOfSupply,
          suggestedOrderQty: suggestedOrder,
          status: status,
        ),
      );
    }
    return out;
  }

  /// Monta dados exatos para o Relatório S-28 do mês [monthKey] (médias das 6 contagens recentes).
  HourglassPublicationS28Summary buildS28Summary(String monthKey) {
    final keys6m = recentCountedMonthKeys(monthKey, count: 6);
    final submittedIn6 = keys6m.length;

    final analyses = analyzeMonth(
      monthKey,
      onlyPresentInMonth: true,
    ).where((a) => a.item.includeInS28).toList();

    final grouped =
        <
          String,
          ({
            HourglassPublicationCategory category,
            List<HourglassPublicationItemAnalysis> rows,
          })
        >{};
    for (final a in analyses) {
      grouped
          .putIfAbsent(a.category.id, () => (category: a.category, rows: []))
          .rows
          .add(a);
    }

    final sortedGroups = grouped.values.toList()
      ..sort((a, b) => a.category.sortOrder.compareTo(b.category.sortOrder));

    return HourglassPublicationS28Summary(
      month: monthKey,
      recentSubmittedCount: submittedIn6,
      groupedRows: sortedGroups,
    );
  }

  /// Monta dados agrupados por categoria no formato exato do Relatório de Inventário do JW Hub.
  List<
    ({
      HourglassPublicationCategory category,
      List<HourglassPublicationItemAnalysis> rows,
    })
  >
  buildInventoryGrouped(String monthKey, {bool includeArchivedZero = false}) {
    final analyses = analyzeMonth(
      monthKey,
      onlyPresentInMonth: !includeArchivedZero,
    );
    final grouped =
        <
          String,
          ({
            HourglassPublicationCategory category,
            List<HourglassPublicationItemAnalysis> rows,
          })
        >{};
    for (final a in analyses) {
      grouped
          .putIfAbsent(a.category.id, () => (category: a.category, rows: []))
          .rows
          .add(a);
    }
    final list = grouped.values.toList()
      ..sort((a, b) => a.category.sortOrder.compareTo(b.category.sortOrder));
    return list;
  }

  /// Série agregada mensal (estoque total, entradas, saídas e pedidos de Sentinela de Estudo / Apostila).
  List<HourglassPublicationMonthAggregate> buildMonthlyAggregates() {
    final sorted = List<HourglassPublicationMonthReport>.from(months)
      ..sort((a, b) => a.month.compareTo(b.month));
    final out = <HourglassPublicationMonthAggregate>[];
    for (final m in sorted) {
      var stockSum = 0;
      var recSum = 0;
      var outSum = 0;
      for (final pubId in m.linesByPubId.keys) {
        final nums = computeMonthlyNumbers(pubId, m.month);
        stockSum += nums.closing;
        recSum += nums.received;
        outSum += nums.outgoing;
      }
      out.add(
        HourglassPublicationMonthAggregate(
          month: m.month,
          totalStock: stockSum,
          totalReceived: recSum,
          totalOutgoing: outSum,
          studyWatchtowerRequested: m.studyWatchtowerRequested,
          workbookRequested: m.workbookRequested,
          isSimulated: m.isSimulated,
        ),
      );
    }
    return out;
  }

  /// Gera alertas práticos de administração de estoque para o mês [monthKey].
  List<HourglassPublicationAlert> buildStockAlerts(String monthKey) {
    final analyses = analyzeMonth(monthKey, onlyPresentInMonth: true);
    final alerts = <HourglassPublicationAlert>[];

    for (final a in analyses) {
      final code = a.item.isOutros
          ? '${a.category.name} (Outros)'
          : a.item.code;
      if (a.closingStock >= 1000 && !a.item.isOutros) {
        final yearsStr = a.monthsOfSupply != null
            ? '${(a.monthsOfSupply! / 12.0).toStringAsFixed(1)} anos'
            : 'sem giro';
        alerts.add(
          HourglassPublicationAlert(
            severity: HourglassPublicationAlertSeverity.urgent,
            category: 'Excesso Crítico',
            title: '$code com ${a.closingStock} un. em estoque',
            detail:
                '${a.item.displayTitle} — média ${a.formattedAvg6m}/mês ($yearsStr de estoque). Evitar novos pedidos e promover distribuição ou partilha.',
            publicationId: a.item.id,
          ),
        );
      } else if (a.status == HourglassPublicationStockStatus.excess &&
          !a.item.isOutros) {
        final mLabel = a.monthsOfSupply != null
            ? '${a.monthsOfSupply!.toStringAsFixed(0)} meses'
            : 'longo prazo';
        alerts.add(
          HourglassPublicationAlert(
            severity: HourglassPublicationAlertSeverity.attention,
            category: 'Quantidade Alta',
            title: '$code (${a.closingStock} un. · cobertura $mLabel)',
            detail:
                '${a.item.displayTitle} — média de ${a.formattedAvg6m}/mês.',
            publicationId: a.item.id,
          ),
        );
      }

      if (a.status == HourglassPublicationStockStatus.stagnant &&
          !a.item.isOutros) {
        alerts.add(
          HourglassPublicationAlert(
            severity: HourglassPublicationAlertSeverity.attention,
            category: 'Pouco Giro',
            title: '$code parado (${a.closingStock} un.)',
            detail:
                '${a.item.displayTitle} (${a.item.language}) — ${a.zeroMovementStreakMonths} mês(es) recentes sem saída ou giro de ${a.formattedAvg6m}/mês.',
            publicationId: a.item.id,
          ),
        );
      }

      if (a.status == HourglassPublicationStockStatus.lowSupply) {
        alerts.add(
          HourglassPublicationAlert(
            severity: a.closingStock <= 3
                ? HourglassPublicationAlertSeverity.urgent
                : HourglassPublicationAlertSeverity.attention,
            category: 'Estoque Baixo',
            title: '$code com apenas ${a.closingStock} un.',
            detail: a.suggestedOrderQty > 0
                ? '${a.item.displayTitle} — média ${a.formattedAvg6m}/mês. Sugestão de pedido: +${a.suggestedOrderQty} un.'
                : '${a.item.displayTitle} — verificar necessidade de novo pedido.',
            publicationId: a.item.id,
          ),
        );
      }

      if (a.recountAdjustment >= 50) {
        alerts.add(
          HourglassPublicationAlert(
            severity: HourglassPublicationAlertSeverity.info,
            category: 'Reajuste Inventário',
            title: '$code ajustado em +${a.recountAdjustment} un. no mês',
            detail: 'Diferença identificada entre contagem física e saldo anterior — preservada fora da média de saídas.',
            publicationId: a.item.id,
          ),
        );
      }
    }

    // Ordena por severidade (urgent -> attention -> info)
    alerts.sort((a, b) => a.severity.index.compareTo(b.severity.index));
    return alerts;
  }

  factory HourglassPublicationsState.fromJson(
    Map<String, dynamic> json, {
    Map<String, String>? thumbsOverride,
  }) {
    final cats = <HourglassPublicationCategory>[];
    if (json['categories'] is List) {
      for (final c in (json['categories'] as List).whereType<Map>()) {
        cats.add(
          HourglassPublicationCategory.fromJson(Map<String, dynamic>.from(c)),
        );
      }
    }
    final hasOutrosUpgrade = json['fa_s28_include_outros_v1'] == true;
    final items = <HourglassPublicationItem>[];
    if (json['items'] is List) {
      for (final i in (json['items'] as List).whereType<Map>()) {
        var item = HourglassPublicationItem.fromJson(
          Map<String, dynamic>.from(i),
        );
        if (!hasOutrosUpgrade) {
          item = _upgradeLegacyOutrosItemForS28(item);
        }
        items.add(item);
      }
    }
    final months = <HourglassPublicationMonthReport>[];
    if (json['months'] is List) {
      for (final m in (json['months'] as List).whereType<Map>()) {
        months.add(
          HourglassPublicationMonthReport.fromJson(
            Map<String, dynamic>.from(m),
          ),
        );
      }
    }
    months.sort((a, b) => a.month.compareTo(b.month));

    final thumbs = <String, String>{};
    if (json['thumbnailsBase64'] is Map) {
      (json['thumbnailsBase64'] as Map).forEach((k, v) {
        final s = v?.toString().trim() ?? '';
        if (s.isNotEmpty) thumbs[k.toString()] = s;
      });
    }
    if (thumbsOverride != null) {
      thumbs.addAll(thumbsOverride);
    }

    return HourglassPublicationsState(
      categories: cats,
      items: items,
      months: months,
      thumbnailsBase64: thumbs,
      initialized:
          json['initialized'] == true ||
          cats.isNotEmpty ||
          items.isNotEmpty ||
          months.isNotEmpty,
      coversSeeded: json['fa_seeded_pub_covers_v1'] == true,
      s28OutrosUpgraded: hasOutrosUpgrade || items.isNotEmpty,
      dec2025Reconciled: json['fa_dec2025_inventory_v1'] == true,
    );
  }

  static HourglassPublicationItem _upgradeLegacyOutrosItemForS28(
    HourglassPublicationItem item,
  ) {
    if (item.id == 'pub_bibles_outros') {
      final cleanRep = item.reportName.trim();
      final nextRep = (cleanRep.isEmpty || cleanRep.toLowerCase() == 'outros')
          ? '(bi-TCN) Bíblia em Ticuna (Outros)'
          : cleanRep;
      final nextLang = item.language.trim() == 'Ticuna (Outros)'
          ? 'Ticuna'
          : item.language;
      return item.copyWith(
        language: nextLang,
        reportName: nextRep,
        includeInS28: true,
      );
    }
    if (item.id == 'pub_brochures_outros') {
      final cleanRep = item.reportName.trim();
      final nextRep = (cleanRep.isEmpty || cleanRep.toLowerCase() == 'outros')
          ? 'Outras brochuras e livretos'
          : cleanRep;
      return item.copyWith(reportName: nextRep, includeInS28: true);
    }
    if (item.id == 'pub_tracts_outros') {
      final cleanRep = item.reportName.trim();
      final nextRep = (cleanRep.isEmpty || cleanRep.toLowerCase() == 'outros')
          ? 'Outros folhetos'
          : cleanRep;
      return item.copyWith(reportName: nextRep, includeInS28: true);
    }
    return item;
  }

  Map<String, dynamic> toJson({bool includeThumbnails = true}) => {
    'initialized': initialized,
    if (coversSeeded) 'fa_seeded_pub_covers_v1': true,
    if (s28OutrosUpgraded) 'fa_s28_include_outros_v1': true,
    if (dec2025Reconciled) 'fa_dec2025_inventory_v1': true,
    'categories': [for (final c in categories) c.toJson()],
    'items': [for (final i in items) i.toJson()],
    'months': [for (final m in months) m.toJson()],
    if (includeThumbnails && thumbnailsBase64.isNotEmpty)
      'thumbnailsBase64': thumbnailsBase64,
  };

  HourglassPublicationsState copyWith({
    List<HourglassPublicationCategory>? categories,
    List<HourglassPublicationItem>? items,
    List<HourglassPublicationMonthReport>? months,
    Map<String, String>? thumbnailsBase64,
    bool? initialized,
    bool? coversSeeded,
    bool? s28OutrosUpgraded,
    bool? dec2025Reconciled,
  }) {
    final sortedMonths = months != null
        ? (List<HourglassPublicationMonthReport>.from(months)
            ..sort((a, b) => a.month.compareTo(b.month)))
        : this.months;
    return HourglassPublicationsState(
      categories: categories ?? this.categories,
      items: items ?? this.items,
      months: sortedMonths,
      thumbnailsBase64: thumbnailsBase64 ?? this.thumbnailsBase64,
      initialized: initialized ?? this.initialized,
      coversSeeded: coversSeeded ?? this.coversSeeded,
      s28OutrosUpgraded: s28OutrosUpgraded ?? this.s28OutrosUpgraded,
      dec2025Reconciled: dec2025Reconciled ?? this.dec2025Reconciled,
    );
  }
}
