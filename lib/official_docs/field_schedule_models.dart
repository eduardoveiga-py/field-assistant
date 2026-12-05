import 'dart:convert';

import 'package:uuid/uuid.dart';

/// Estilos visuais disponíveis para geração em PDF da Programação Mensal de Campo
/// (1 padrão fiel ao modelo Ticuna/PT enviado + 5 variações completas).
enum FieldSchedulePdfStyle {
  ticunaOfficial(
    id: 'ticuna_official',
    name: '1 · Padrão Original (Ticuna / PT)',
    description: 'Modelo fiel ao PDF enviado: legenda colorida por região, cabeçalho bilíngue Ticuna/PT, separadores semanais e tarja lateral colorida.',
  ),
  modernEditorial(
    id: 'modern_editorial',
    name: '2 · Editorial Moderno Colorido',
    description: 'Cabeçalho azul/teal contemporâneo, cartões semanais com bordas suaves e leitura fluida no celular ou WhatsApp.',
  ),
  executiveCompactGrid(
    id: 'executive_compact',
    name: '3 · Quadro Compacto (Mural)',
    description: 'Grade densa e nítida projetada para imprimir todo o mês em poucas folhas para o quadro de anúncios.',
  ),
  weekendSplitCards(
    id: 'weekend_cards',
    name: '4 · Blocos Semanais & Badges',
    description: 'Visual escaneável com badges de horário, destaques em pill para locais especiais e leitura rápida dos dirigentes.',
  ),
  highContrastOutdoor(
    id: 'high_contrast_outdoor',
    name: '5 · Alto Contraste (Luz do Sol)',
    description: 'Tipografia robusta, contraste acentuado e marcadores espessos otimizados para uso externo no campo.',
  ),
  minimalistTypographic(
    id: 'minimalist_typographic',
    name: '6 · Clássico Tipográfico Serifado',
    description: 'Composição institucional sóbria com tipografia serifada tradicional, linhas sutis e visual clássico de revista.',
  );

  final String id;
  final String name;
  final String description;

  const FieldSchedulePdfStyle({
    required this.id,
    required this.name,
    required this.description,
  });

  static FieldSchedulePdfStyle fromId(String? id) {
    for (final s in values) {
      if (s.id == id) return s;
    }
    return FieldSchedulePdfStyle.ticunaOfficial;
  }
}

class FieldRegionStyle {
  final String id;
  final String name;
  final String colorHex;

  const FieldRegionStyle({
    required this.id,
    required this.name,
    required this.colorHex,
  });

  factory FieldRegionStyle.fromJson(Map<String, dynamic> json) =>
      FieldRegionStyle(
        id: json['id']?.toString() ?? 'cidade',
        name: json['name']?.toString() ?? 'Cidade',
        colorHex: json['colorHex']?.toString() ?? '#2563EB',
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'colorHex': colorHex,
  };

  FieldRegionStyle copyWith({String? id, String? name, String? colorHex}) =>
      FieldRegionStyle(
        id: id ?? this.id,
        name: name ?? this.name,
        colorHex: colorHex ?? this.colorHex,
      );
}

/// Regra semanal recorrente (Terça=2 .. Domingo=7) editável que alimenta a geração mensal automática.
class FieldScheduleTemplateSlot {
  final String id;
  final int weekday; // 1=Seg .. 7=Dom
  final String time;
  final String regionId;
  final String activityPt;
  final String activityTicuna;
  final String locationPt;
  final String locationTicuna;
  final String conductor;
  final String defaultTerritory;
  final String note;
  final bool isActive;

  const FieldScheduleTemplateSlot({
    required this.id,
    required this.weekday,
    required this.time,
    required this.regionId,
    required this.activityPt,
    this.activityTicuna = '',
    required this.locationPt,
    this.locationTicuna = '',
    this.conductor = '',
    this.defaultTerritory = '',
    this.note = '',
    this.isActive = true,
  });

  factory FieldScheduleTemplateSlot.fromJson(Map<String, dynamic> json) =>
      FieldScheduleTemplateSlot(
        id: json['id']?.toString() ?? const Uuid().v4(),
        weekday: (json['weekday'] as num?)?.toInt() ?? 2,
        time: json['time']?.toString() ?? '08:00',
        regionId: json['regionId']?.toString() ?? 'betania',
        activityPt: json['activityPt']?.toString() ?? '',
        activityTicuna: json['activityTicuna']?.toString() ?? '',
        locationPt: json['locationPt']?.toString() ?? '',
        locationTicuna: json['locationTicuna']?.toString() ?? '',
        conductor: json['conductor']?.toString() ?? '',
        defaultTerritory: json['defaultTerritory']?.toString() ?? '',
        note: json['note']?.toString() ?? '',
        isActive: json['isActive'] != false,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'weekday': weekday,
    'time': time,
    'regionId': regionId,
    'activityPt': activityPt,
    'activityTicuna': activityTicuna,
    'locationPt': locationPt,
    'locationTicuna': locationTicuna,
    'conductor': conductor,
    'defaultTerritory': defaultTerritory,
    'note': note,
    'isActive': isActive,
  };

  FieldScheduleTemplateSlot copyWith({
    String? id,
    int? weekday,
    String? time,
    String? regionId,
    String? activityPt,
    String? activityTicuna,
    String? locationPt,
    String? locationTicuna,
    String? conductor,
    String? defaultTerritory,
    String? note,
    bool? isActive,
  }) {
    return FieldScheduleTemplateSlot(
      id: id ?? this.id,
      weekday: weekday ?? this.weekday,
      time: time ?? this.time,
      regionId: regionId ?? this.regionId,
      activityPt: activityPt ?? this.activityPt,
      activityTicuna: activityTicuna ?? this.activityTicuna,
      locationPt: locationPt ?? this.locationPt,
      locationTicuna: locationTicuna ?? this.locationTicuna,
      conductor: conductor ?? this.conductor,
      defaultTerritory: defaultTerritory ?? this.defaultTerritory,
      note: note ?? this.note,
      isActive: isActive ?? this.isActive,
    );
  }
}

class FieldScheduleEntry {
  final String id;
  final String dateIso; // yyyy-MM-dd
  final String dayLabel; // ex: "01/12 Terça"
  final String subLabel; // ex: "Feriado · Todos Juntos"
  final String time; // ex: "06:30"
  final String regionId;
  final String regionName;
  final String regionColorHex;
  final String activityPt;
  final String activityTicuna;
  final String locationPt;
  final String locationTicuna;
  final String conductor;
  final String territory;
  final String note;
  final String highlightBadge; // ex: "Todos Juntos" ou "junto com a Portuguesa"
  final bool isHolidayOrSpecial;

  const FieldScheduleEntry({
    required this.id,
    required this.dateIso,
    required this.dayLabel,
    this.subLabel = '',
    required this.time,
    required this.regionId,
    required this.regionName,
    required this.regionColorHex,
    required this.activityPt,
    this.activityTicuna = '',
    required this.locationPt,
    this.locationTicuna = '',
    required this.conductor,
    this.territory = '',
    this.note = '',
    this.highlightBadge = '',
    this.isHolidayOrSpecial = false,
  });

  factory FieldScheduleEntry.fromJson(Map<String, dynamic> json) =>
      FieldScheduleEntry(
        id: json['id']?.toString() ?? const Uuid().v4(),
        dateIso: json['dateIso']?.toString() ?? '',
        dayLabel: json['dayLabel']?.toString() ?? '',
        subLabel: json['subLabel']?.toString() ?? '',
        time: json['time']?.toString() ?? '',
        regionId: json['regionId']?.toString() ?? 'betania',
        regionName: json['regionName']?.toString() ?? 'Betânia',
        regionColorHex: json['regionColorHex']?.toString() ?? '#0D9488',
        activityPt: json['activityPt']?.toString() ?? '',
        activityTicuna: json['activityTicuna']?.toString() ?? '',
        locationPt: json['locationPt']?.toString() ?? '',
        locationTicuna: json['locationTicuna']?.toString() ?? '',
        conductor: json['conductor']?.toString() ?? '',
        territory: json['territory']?.toString() ?? '',
        note: json['note']?.toString() ?? '',
        highlightBadge: json['highlightBadge']?.toString() ?? '',
        isHolidayOrSpecial: json['isHolidayOrSpecial'] == true,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'dateIso': dateIso,
    'dayLabel': dayLabel,
    'subLabel': subLabel,
    'time': time,
    'regionId': regionId,
    'regionName': regionName,
    'regionColorHex': regionColorHex,
    'activityPt': activityPt,
    'activityTicuna': activityTicuna,
    'locationPt': locationPt,
    'locationTicuna': locationTicuna,
    'conductor': conductor,
    'territory': territory,
    'note': note,
    'highlightBadge': highlightBadge,
    'isHolidayOrSpecial': isHolidayOrSpecial,
  };

  FieldScheduleEntry copyWith({
    String? id,
    String? dateIso,
    String? dayLabel,
    String? subLabel,
    String? time,
    String? regionId,
    String? regionName,
    String? regionColorHex,
    String? activityPt,
    String? activityTicuna,
    String? locationPt,
    String? locationTicuna,
    String? conductor,
    String? territory,
    String? note,
    String? highlightBadge,
    bool? isHolidayOrSpecial,
  }) {
    return FieldScheduleEntry(
      id: id ?? this.id,
      dateIso: dateIso ?? this.dateIso,
      dayLabel: dayLabel ?? this.dayLabel,
      subLabel: subLabel ?? this.subLabel,
      time: time ?? this.time,
      regionId: regionId ?? this.regionId,
      regionName: regionName ?? this.regionName,
      regionColorHex: regionColorHex ?? this.regionColorHex,
      activityPt: activityPt ?? this.activityPt,
      activityTicuna: activityTicuna ?? this.activityTicuna,
      locationPt: locationPt ?? this.locationPt,
      locationTicuna: locationTicuna ?? this.locationTicuna,
      conductor: conductor ?? this.conductor,
      territory: territory ?? this.territory,
      note: note ?? this.note,
      highlightBadge: highlightBadge ?? this.highlightBadge,
      isHolidayOrSpecial: isHolidayOrSpecial ?? this.isHolidayOrSpecial,
    );
  }

  DateTime? get parsedDate => DateTime.tryParse(dateIso);
}

class FieldScheduleDocument {
  final String id;
  final String title;
  final String eyebrow;
  final String mainHeading;
  final String congregationSubtitle;
  final int year;
  final int month;
  final String styleId;
  final List<FieldRegionStyle> regions;
  final List<FieldScheduleEntry> entries;
  final List<String> weekHeaders;
  final String colDayLabel;
  final String colTimeLabel;
  final String colActivityLabel;
  final String colLocationLabel;
  final String colConductorLabel;
  final String colTerritoryLabel;
  final String footerNote;
  final bool showWeekDividers;
  final DateTime createdAt;
  final DateTime updatedAt;

  const FieldScheduleDocument({
    required this.id,
    required this.title,
    required this.eyebrow,
    required this.mainHeading,
    required this.congregationSubtitle,
    required this.year,
    required this.month,
    this.styleId = 'ticuna_official',
    required this.regions,
    required this.entries,
    required this.weekHeaders,
    this.colDayLabel = 'NGUNEÜ̃ / DIA',
    this.colTimeLabel = 'ORA / HORÁRIO',
    this.colActivityLabel = 'PURACÜ / ATIVIDADE',
    this.colLocationLabel = 'NGETÁ / LOCAL (SAÍDA)',
    this.colConductorLabel = 'NAMAÃ CUÁ\'CÜ / DIRIGENTE',
    this.colTerritoryLabel = 'MAPAPANE / TERRITÓRIO',
    this.footerNote = '',
    this.showWeekDividers = true,
    required this.createdAt,
    required this.updatedAt,
  });

  factory FieldScheduleDocument.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now();
    return FieldScheduleDocument(
      id: json['id']?.toString() ?? const Uuid().v4(),
      title: json['title']?.toString() ?? 'Programação de Campo',
      eyebrow:
          json['eyebrow']?.toString() ??
          'PROGRAMAÇÃO MENSAL DE CAMPO · NGUNEÜ̃PANE YEUWACA\' PURACÜ',
      mainHeading: json['mainHeading']?.toString() ?? 'TORÜ PURACÜ',
      congregationSubtitle: json['congregationSubtitle']?.toString() ?? '',
      year: (json['year'] as num?)?.toInt() ?? now.year,
      month: (json['month'] as num?)?.toInt() ?? now.month,
      styleId: json['styleId']?.toString() ?? 'ticuna_official',
      regions: ((json['regions'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => FieldRegionStyle.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      entries: ((json['entries'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => FieldScheduleEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      weekHeaders: ((json['weekHeaders'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      colDayLabel: json['colDayLabel']?.toString() ?? 'NGUNEÜ̃ / DIA',
      colTimeLabel: json['colTimeLabel']?.toString() ?? 'ORA / HORÁRIO',
      colActivityLabel:
          json['colActivityLabel']?.toString() ?? 'PURACÜ / ATIVIDADE',
      colLocationLabel:
          json['colLocationLabel']?.toString() ?? 'NGETÁ / LOCAL (SAÍDA)',
      colConductorLabel:
          json['colConductorLabel']?.toString() ?? 'NAMAÃ CUÁ\'CÜ / DIRIGENTE',
      colTerritoryLabel:
          json['colTerritoryLabel']?.toString() ?? 'MAPAPANE / TERRITÓRIO',
      footerNote: json['footerNote']?.toString() ?? '',
      showWeekDividers: json['showWeekDividers'] != false,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString()) ?? now
          : now,
      updatedAt: json['updatedAt'] != null
          ? DateTime.tryParse(json['updatedAt'].toString()) ?? now
          : now,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'eyebrow': eyebrow,
    'mainHeading': mainHeading,
    'congregationSubtitle': congregationSubtitle,
    'year': year,
    'month': month,
    'styleId': styleId,
    'regions': regions.map((r) => r.toJson()).toList(),
    'entries': entries.map((e) => e.toJson()).toList(),
    'weekHeaders': weekHeaders,
    'colDayLabel': colDayLabel,
    'colTimeLabel': colTimeLabel,
    'colActivityLabel': colActivityLabel,
    'colLocationLabel': colLocationLabel,
    'colConductorLabel': colConductorLabel,
    'colTerritoryLabel': colTerritoryLabel,
    'footerNote': footerNote,
    'showWeekDividers': showWeekDividers,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  String encodeContentJson() => jsonEncode(toJson());

  FieldScheduleDocument copyWith({
    String? id,
    String? title,
    String? eyebrow,
    String? mainHeading,
    String? congregationSubtitle,
    int? year,
    int? month,
    String? styleId,
    List<FieldRegionStyle>? regions,
    List<FieldScheduleEntry>? entries,
    List<String>? weekHeaders,
    String? colDayLabel,
    String? colTimeLabel,
    String? colActivityLabel,
    String? colLocationLabel,
    String? colConductorLabel,
    String? colTerritoryLabel,
    String? footerNote,
    bool? showWeekDividers,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return FieldScheduleDocument(
      id: id ?? this.id,
      title: title ?? this.title,
      eyebrow: eyebrow ?? this.eyebrow,
      mainHeading: mainHeading ?? this.mainHeading,
      congregationSubtitle: congregationSubtitle ?? this.congregationSubtitle,
      year: year ?? this.year,
      month: month ?? this.month,
      styleId: styleId ?? this.styleId,
      regions: regions ?? this.regions,
      entries: entries ?? this.entries,
      weekHeaders: weekHeaders ?? this.weekHeaders,
      colDayLabel: colDayLabel ?? this.colDayLabel,
      colTimeLabel: colTimeLabel ?? this.colTimeLabel,
      colActivityLabel: colActivityLabel ?? this.colActivityLabel,
      colLocationLabel: colLocationLabel ?? this.colLocationLabel,
      colConductorLabel: colConductorLabel ?? this.colConductorLabel,
      colTerritoryLabel: colTerritoryLabel ?? this.colTerritoryLabel,
      footerNote: footerNote ?? this.footerNote,
      showWeekDividers: showWeekDividers ?? this.showWeekDividers,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Pequeno Cadastro de Territórios integrado entre Cartas & Atas e Hourglass Hub.
class CompactTerritoryItem {
  final String id;
  final String code;
  final String locality;
  final String regionId;
  final String defaultDepartureLocation;
  final String notes;
  final String? lastWorkedIso;
  final bool archived;
  final int? hourglassTerritoryId;

  const CompactTerritoryItem({
    required this.id,
    required this.code,
    this.locality = '',
    this.regionId = 'cidade',
    this.defaultDepartureLocation = '',
    this.notes = '',
    this.lastWorkedIso,
    this.archived = false,
    this.hourglassTerritoryId,
  });

  factory CompactTerritoryItem.fromJson(Map<String, dynamic> json) =>
      CompactTerritoryItem(
        id: json['id']?.toString() ?? const Uuid().v4(),
        code: json['code']?.toString() ?? '',
        locality: json['locality']?.toString() ?? '',
        regionId: json['regionId']?.toString() ?? 'cidade',
        defaultDepartureLocation:
            json['defaultDepartureLocation']?.toString() ?? '',
        notes: json['notes']?.toString() ?? '',
        lastWorkedIso: json['lastWorkedIso']?.toString(),
        archived: json['archived'] == true,
        hourglassTerritoryId: (json['hourglassTerritoryId'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'code': code,
    'locality': locality,
    'regionId': regionId,
    'defaultDepartureLocation': defaultDepartureLocation,
    'notes': notes,
    'lastWorkedIso': lastWorkedIso,
    'archived': archived,
    'hourglassTerritoryId': hourglassTerritoryId,
  };

  CompactTerritoryItem copyWith({
    String? id,
    String? code,
    String? locality,
    String? regionId,
    String? defaultDepartureLocation,
    String? notes,
    String? lastWorkedIso,
    bool? archived,
    int? hourglassTerritoryId,
  }) {
    return CompactTerritoryItem(
      id: id ?? this.id,
      code: code ?? this.code,
      locality: locality ?? this.locality,
      regionId: regionId ?? this.regionId,
      defaultDepartureLocation:
          defaultDepartureLocation ?? this.defaultDepartureLocation,
      notes: notes ?? this.notes,
      lastWorkedIso: lastWorkedIso ?? this.lastWorkedIso,
      archived: archived ?? this.archived,
      hourglassTerritoryId: hourglassTerritoryId ?? this.hourglassTerritoryId,
    );
  }
}
