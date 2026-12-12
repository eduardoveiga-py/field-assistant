import 'package:uuid/uuid.dart';

import '../publications/lff_book_catalog.dart';

/// Os 3 modelos visuais disponíveis para o relatório PDF da Visita do Superintendente de Circuito.
enum HourglassScVisitPdfStyle {
  executiveNavy(
    id: 'executive_navy',
    name: 'Modelo 1 · Executivo Institucional',
    subtitle: 'Azul Marinho & Dourado · Quadros executivos + seções completas',
    description: 'Cabeçalho oficial da congregação, painel de hospedagem e discursos, cronograma Terça–Domingo e tabelas dedicadas de estudos, pastoreios e almoços.',
  ),
  modernEditorial(
    id: 'modern_editorial',
    name: 'Modelo 2 · Editorial Moderno',
    subtitle: 'Teal & Cartões por Dia · Leitura rápida no celular e impressão',
    description: 'Cartões diários em ordem cronológica (Terça à noite + Quarta a Domingo) com badges coloridos por modalidade, ideal para WhatsApp e leitura visual rápida.',
  ),
  compactBulletin(
    id: 'compact_bulletin',
    name: 'Modelo 3 · Mural / Quadro Compacto',
    subtitle: 'Grade A4 Densa · Ideal para o quadro de anúncios e equipe',
    description: 'Layout enxuto de alta legibilidade em tabelas estruturadas para imprimir em poucas folhas, fixar no quadro e entregar aos anciãos.',
  );

  final String id;
  final String name;
  final String subtitle;
  final String description;

  const HourglassScVisitPdfStyle({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.description,
  });

  static HourglassScVisitPdfStyle fromId(String? id) {
    for (final s in values) {
      if (s.id == id) return s;
    }
    return HourglassScVisitPdfStyle.executiveNavy;
  }
}

/// Publicações de estudo disponíveis para seleção nos arranjos de Estudo Bíblico / Revisita.
class ScStudyPublicationOption {
  final String code;
  final String label;

  const ScStudyPublicationOption({required this.code, required this.label});
}

const List<ScStudyPublicationOption> kScStudyPublications = [
  ScStudyPublicationOption(
    code: 'lff',
    label: 'Livro: Seja Feliz para Sempre! (lff)',
  ),
  ScStudyPublicationOption(
    code: 'lffi',
    label: 'Brochura: Seja Feliz para Sempre! (lffi)',
  ),
  ScStudyPublicationOption(
    code: 'll',
    label: 'Brochura: Escute a Deus e Viva para Sempre (ll)',
  ),
  ScStudyPublicationOption(
    code: 'lfb',
    label: 'Livro: Aprenda com as Histórias da Bíblia (lfb)',
  ),
  ScStudyPublicationOption(code: 'other', label: 'Outra Publicação / Bíblia'),
];

/// Catálogo de lições aproveitado diretamente da base oficial [LffBookCatalog]
/// para `lff` (60 lições + 7 notas), `lffi` (3 lições) e `ll` (14 lições).
class ScLessonCatalogHelper {
  ScLessonCatalogHelper._();

  static const List<String> _llLessonTitles = [
    '1. Quem é Deus?',
    '2. Deus se importa com você?',
    '3. Como podemos saber a verdade sobre Deus?',
    '4. Quem é Jesus?',
    '5. Por que Jesus morreu?',
    '6. O que acontece quando morremos?',
    '7. Quem controla o mundo?',
    '8. Por que Deus permite o sofrimento?',
    '9. O que é o Reino de Deus?',
    '10. O que o Reino de Deus fará?',
    '11. Como ter uma família feliz?',
    '12. Que religião Deus aprova?',
    '13. O que fazer para agradar a Deus?',
    '14. Você quer viver para sempre?',
  ];

  static List<String> lessonLabelsForPublication(String pubCode) {
    switch (pubCode) {
      case 'lff':
        return [
          for (final l in LffBookCatalog.lessons) l.displayName,
          for (final n in LffBookCatalog.endnotes)
            'Nota ${n.number}: ${n.title}',
        ];
      case 'lffi':
        return [for (final l in LffBookCatalog.lessons.take(3)) l.displayName];
      case 'll':
        return _llLessonTitles;
      default:
        return const [];
    }
  }

  static List<String> pointTitlesForLesson(String pubCode, String lessonLabel) {
    if (pubCode != 'lff' && pubCode != 'lffi') return const [];
    final m = RegExp(r'^Lição\s+(\d+)').firstMatch(lessonLabel.trim());
    if (m == null) return const [];
    final num = int.tryParse(m.group(1)!);
    if (num == null) return const [];
    for (final l in LffBookCatalog.lessons) {
      if (l.number == num) return l.pointTitles;
    }
    return const [];
  }

  static String publicationLabel(String code) {
    for (final p in kScStudyPublications) {
      if (p.code == code) return p.label;
    }
    return code;
  }
}

/// Utilitário de dias da semana da visita (sempre Terça = reunião; Quarta..Domingo = atividades).
class ScVisitDays {
  ScVisitDays._();

  /// Ordem canônica de 2 (Terça) a 7 (Domingo).
  static const List<int> visitWeekdays = [
    DateTime.tuesday,
    DateTime.wednesday,
    DateTime.thursday,
    DateTime.friday,
    DateTime.saturday,
    DateTime.sunday,
  ];

  /// Dias de atividades de campo/estudos/pastoreio (Quarta a Domingo).
  static const List<int> activityWeekdays = [
    DateTime.wednesday,
    DateTime.thursday,
    DateTime.friday,
    DateTime.saturday,
    DateTime.sunday,
  ];

  /// Dias da lista de almoços (Segunda a Domingo, incluindo Segunda e Terça na hospedagem).
  static const List<int> lunchWeekdays = [
    DateTime.monday,
    DateTime.tuesday,
    DateTime.wednesday,
    DateTime.thursday,
    DateTime.friday,
    DateTime.saturday,
    DateTime.sunday,
  ];

  /// Dias exibidos no cronograma (inclui Segunda quando houver almoço/chegada, Terça..Domingo).
  static const List<int> timelineWeekdays = [
    DateTime.monday,
    DateTime.tuesday,
    DateTime.wednesday,
    DateTime.thursday,
    DateTime.friday,
    DateTime.saturday,
    DateTime.sunday,
  ];

  static String weekdayPt(int weekday) {
    switch (weekday) {
      case DateTime.monday:
        return 'Segunda-feira';
      case DateTime.tuesday:
        return 'Terça-feira';
      case DateTime.wednesday:
        return 'Quarta-feira';
      case DateTime.thursday:
        return 'Quinta-feira';
      case DateTime.friday:
        return 'Sexta-feira';
      case DateTime.saturday:
        return 'Sábado';
      case DateTime.sunday:
        return 'Domingo';
      default:
        return 'Dia $weekday';
    }
  }

  static String weekdayShortPt(int weekday) {
    switch (weekday) {
      case DateTime.monday:
        return 'Segunda';
      case DateTime.tuesday:
        return 'Terça';
      case DateTime.wednesday:
        return 'Quarta';
      case DateTime.thursday:
        return 'Quinta';
      case DateTime.friday:
        return 'Sexta';
      case DateTime.saturday:
        return 'Sábado';
      case DateTime.sunday:
        return 'Domingo';
      default:
        return weekdayPt(weekday);
    }
  }

  static DateTime snapToTuesday(DateTime date) {
    final clean = DateTime(date.year, date.month, date.day);
    final diff = clean.weekday - DateTime.tuesday;
    if (diff == 0) return clean;
    if (diff > 0) return clean.subtract(Duration(days: diff));
    return clean.subtract(Duration(days: 7 + diff));
  }

  static DateTime? dateForWeekday(String tuesdayIso, int weekday) {
    final base = DateTime.tryParse(tuesdayIso.trim());
    if (base == null) return null;
    if (weekday == DateTime.monday) {
      return base.subtract(const Duration(days: 1));
    }
    final offset = (weekday - DateTime.tuesday).clamp(0, 5);
    return base.add(Duration(days: offset));
  }

  static String formatDayWithDate(String tuesdayIso, int weekday) {
    final dt = dateForWeekday(tuesdayIso, weekday);
    final name = weekdayShortPt(weekday);
    if (dt == null) return name;
    final dd = dt.day.toString().padLeft(2, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    return '$name ($dd/$mm)';
  }
}

/// Uma das 2 reuniões especiais da semana da visita (Pioneiros; Servos e Anciãos).
class HourglassScSpecialMeeting {
  final String id;
  final String
  kind; // 'pioneers', 'servants_elders' (legado: 'servants', 'elders')
  final String title;
  final int weekday; // 3..7 (Quarta..Domingo) ou 2 (Terça)
  final String time;
  final String location;
  final String theme;
  final String notes;

  const HourglassScSpecialMeeting({
    required this.id,
    required this.kind,
    required this.title,
    required this.weekday,
    this.time = '',
    this.location = 'Salão do Reino',
    this.theme = '',
    this.notes = '',
  });

  factory HourglassScSpecialMeeting.fromJson(Map<String, dynamic> json) =>
      HourglassScSpecialMeeting(
        id: json['id']?.toString() ?? const Uuid().v4(),
        kind: json['kind']?.toString() ?? 'pioneers',
        title: json['title']?.toString() ?? 'Reunião Especial',
        weekday: (json['weekday'] as num?)?.toInt() ?? DateTime.friday,
        time: json['time']?.toString() ?? '',
        location: json['location']?.toString() ?? 'Salão do Reino',
        theme: json['theme']?.toString() ?? '',
        notes: json['notes']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'title': title,
    'weekday': weekday,
    'time': time,
    'location': location,
    'theme': theme,
    'notes': notes,
  };

  HourglassScSpecialMeeting copyWith({
    String? title,
    int? weekday,
    String? time,
    String? location,
    String? theme,
    String? notes,
  }) => HourglassScSpecialMeeting(
    id: id,
    kind: kind,
    title: title ?? this.title,
    weekday: weekday ?? this.weekday,
    time: time ?? this.time,
    location: location ?? this.location,
    theme: theme ?? this.theme,
    notes: notes ?? this.notes,
  );
}

/// Almoço diário da semana da visita (Quarta a Domingo, podendo incluir Terça).
class HourglassScLunchSlot {
  final int weekday;
  final String hostFamily;
  final String location;
  final String time;
  final String notes;

  const HourglassScLunchSlot({
    required this.weekday,
    this.hostFamily = '',
    this.location = '',
    this.time = '12:00',
    this.notes = '',
  });

  factory HourglassScLunchSlot.fromJson(Map<String, dynamic> json) =>
      HourglassScLunchSlot(
        weekday: (json['weekday'] as num?)?.toInt() ?? DateTime.wednesday,
        hostFamily: json['hostFamily']?.toString() ?? '',
        location: json['location']?.toString() ?? '',
        time: json['time']?.toString() ?? '12:00',
        notes: json['notes']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
    'weekday': weekday,
    'hostFamily': hostFamily,
    'location': location,
    'time': time,
    'notes': notes,
  };

  HourglassScLunchSlot copyWith({
    int? weekday,
    String? hostFamily,
    String? location,
    String? time,
    String? notes,
  }) => HourglassScLunchSlot(
    weekday: weekday ?? this.weekday,
    hostFamily: hostFamily ?? this.hostFamily,
    location: location ?? this.location,
    time: time ?? this.time,
    notes: notes ?? this.notes,
  );
}

/// Saída de campo / TPL da semana da visita (Quarta a Domingo).
class HourglassScFieldItem {
  final String id;
  final int weekday; // 3..7 (Quarta..Domingo)
  final String time;
  final String modality; // Casa em casa, TPL, Telefone/Cartas, Informal, etc.
  final String frontLabel; // '' ou 'SC' / 'Acompanhante' em visitas dobradas
  final String location;
  final String conductor;
  final String territory;
  final String notes;

  const HourglassScFieldItem({
    required this.id,
    required this.weekday,
    this.time = '08:00',
    this.modality = 'Casa em casa',
    this.frontLabel = '',
    this.location = 'Salão do Reino',
    this.conductor = '',
    this.territory = '',
    this.notes = '',
  });

  factory HourglassScFieldItem.fromJson(Map<String, dynamic> json) =>
      HourglassScFieldItem(
        id: json['id']?.toString() ?? const Uuid().v4(),
        weekday: (json['weekday'] as num?)?.toInt() ?? DateTime.wednesday,
        time: json['time']?.toString() ?? '08:00',
        modality: json['modality']?.toString() ?? 'Casa em casa',
        frontLabel: json['frontLabel']?.toString() ?? '',
        location: json['location']?.toString() ?? '',
        conductor: json['conductor']?.toString() ?? '',
        territory: json['territory']?.toString() ?? '',
        notes: json['notes']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'weekday': weekday,
    'time': time,
    'modality': modality,
    'frontLabel': frontLabel,
    'location': location,
    'conductor': conductor,
    'territory': territory,
    'notes': notes,
  };

  HourglassScFieldItem copyWith({
    int? weekday,
    String? time,
    String? modality,
    String? frontLabel,
    String? location,
    String? conductor,
    String? territory,
    String? notes,
  }) => HourglassScFieldItem(
    id: id,
    weekday: weekday ?? this.weekday,
    time: time ?? this.time,
    modality: modality ?? this.modality,
    frontLabel: frontLabel ?? this.frontLabel,
    location: location ?? this.location,
    conductor: conductor ?? this.conductor,
    territory: territory ?? this.territory,
    notes: notes ?? this.notes,
  );
}

/// Arranjo de Estudo Bíblico ou Revisita (suporta frentes dobradas quando visita acompanhada).
class HourglassScStudyArrangement {
  final String id;
  final int weekday; // 3..7
  final String time;
  final String modality; // 'Estudo Bíblico' | 'Revisita'
  final String frontRole; // 'Viajante (Irmão)', 'Esposa (Irmã)', 'Acompanhante (Irmão)', 'Acompanhante (Irmã)'
  final String studentOrHouseholder;
  final String publicationCode; // 'lff', 'lffi', 'll', 'lfb', 'other'
  final String publicationLabel;
  final String lessonTitle;
  final String lessonPoint;
  final String instructorOrCompanion;
  final String addressOrLocation;
  final String notes;

  const HourglassScStudyArrangement({
    required this.id,
    required this.weekday,
    this.time = '09:30',
    this.modality = 'Estudo Bíblico',
    this.frontRole = 'Viajante (Irmão)',
    this.studentOrHouseholder = '',
    this.publicationCode = 'lff',
    this.publicationLabel = 'Livro: Seja Feliz para Sempre! (lff)',
    this.lessonTitle = '',
    this.lessonPoint = '',
    this.instructorOrCompanion = '',
    this.addressOrLocation = '',
    this.notes = '',
  });

  factory HourglassScStudyArrangement.fromJson(Map<String, dynamic> json) =>
      HourglassScStudyArrangement(
        id: json['id']?.toString() ?? const Uuid().v4(),
        weekday: (json['weekday'] as num?)?.toInt() ?? DateTime.wednesday,
        time: json['time']?.toString() ?? '09:30',
        modality: json['modality']?.toString() ?? 'Estudo Bíblico',
        frontRole: json['frontRole']?.toString() ?? 'Viajante (Irmão)',
        studentOrHouseholder: json['studentOrHouseholder']?.toString() ?? '',
        publicationCode: json['publicationCode']?.toString() ?? 'lff',
        publicationLabel:
            json['publicationLabel']?.toString() ??
            ScLessonCatalogHelper.publicationLabel(
              json['publicationCode']?.toString() ?? 'lff',
            ),
        lessonTitle: json['lessonTitle']?.toString() ?? '',
        lessonPoint: json['lessonPoint']?.toString() ?? '',
        instructorOrCompanion: json['instructorOrCompanion']?.toString() ?? '',
        addressOrLocation: json['addressOrLocation']?.toString() ?? '',
        notes: json['notes']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'weekday': weekday,
    'time': time,
    'modality': modality,
    'frontRole': frontRole,
    'studentOrHouseholder': studentOrHouseholder,
    'publicationCode': publicationCode,
    'publicationLabel': publicationLabel,
    'lessonTitle': lessonTitle,
    'lessonPoint': lessonPoint,
    'instructorOrCompanion': instructorOrCompanion,
    'addressOrLocation': addressOrLocation,
    'notes': notes,
  };

  HourglassScStudyArrangement copyWith({
    int? weekday,
    String? time,
    String? modality,
    String? frontRole,
    String? studentOrHouseholder,
    String? publicationCode,
    String? publicationLabel,
    String? lessonTitle,
    String? lessonPoint,
    String? instructorOrCompanion,
    String? addressOrLocation,
    String? notes,
  }) => HourglassScStudyArrangement(
    id: id,
    weekday: weekday ?? this.weekday,
    time: time ?? this.time,
    modality: modality ?? this.modality,
    frontRole: frontRole ?? this.frontRole,
    studentOrHouseholder: studentOrHouseholder ?? this.studentOrHouseholder,
    publicationCode: publicationCode ?? this.publicationCode,
    publicationLabel: publicationLabel ?? this.publicationLabel,
    lessonTitle: lessonTitle ?? this.lessonTitle,
    lessonPoint: lessonPoint ?? this.lessonPoint,
    instructorOrCompanion: instructorOrCompanion ?? this.instructorOrCompanion,
    addressOrLocation: addressOrLocation ?? this.addressOrLocation,
    notes: notes ?? this.notes,
  );
}

/// Visita de Pastoreio durante a semana (padrão 2; dobra para 4+ quando acompanhado).
class HourglassScShepherdingVisit {
  final String id;
  final int weekday; // 3..7
  final String time;
  final String teamLabel; // 'Casal Visitante (SC)' | 'Casal Acompanhante'
  final String recipientName; // Publicador(es) ou Família visitada
  final List<int> companionPublisherIds; // Ancião ou Servo da lista
  final String companionNamesFallback;
  final String location;
  final String notes;

  const HourglassScShepherdingVisit({
    required this.id,
    required this.weekday,
    this.time = '16:30',
    this.teamLabel = 'Casal Visitante (SC)',
    this.recipientName = '',
    this.companionPublisherIds = const [],
    this.companionNamesFallback = '',
    this.location = '',
    this.notes = '',
  });

  factory HourglassScShepherdingVisit.fromJson(Map<String, dynamic> json) =>
      HourglassScShepherdingVisit(
        id: json['id']?.toString() ?? const Uuid().v4(),
        weekday: (json['weekday'] as num?)?.toInt() ?? DateTime.thursday,
        time: json['time']?.toString() ?? '16:30',
        teamLabel: json['teamLabel']?.toString() ?? 'Casal Visitante (SC)',
        recipientName: json['recipientName']?.toString() ?? '',
        companionPublisherIds:
            ((json['companionPublisherIds'] as List?) ?? const [])
                .whereType<num>()
                .map((e) => e.toInt())
                .toList(),
        companionNamesFallback:
            json['companionNamesFallback']?.toString() ?? '',
        location: json['location']?.toString() ?? '',
        notes: json['notes']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'weekday': weekday,
    'time': time,
    'teamLabel': teamLabel,
    'recipientName': recipientName,
    'companionPublisherIds': companionPublisherIds,
    'companionNamesFallback': companionNamesFallback,
    'location': location,
    'notes': notes,
  };

  HourglassScShepherdingVisit copyWith({
    int? weekday,
    String? time,
    String? teamLabel,
    String? recipientName,
    List<int>? companionPublisherIds,
    String? companionNamesFallback,
    String? location,
    String? notes,
  }) => HourglassScShepherdingVisit(
    id: id,
    weekday: weekday ?? this.weekday,
    time: time ?? this.time,
    teamLabel: teamLabel ?? this.teamLabel,
    recipientName: recipientName ?? this.recipientName,
    companionPublisherIds: companionPublisherIds ?? this.companionPublisherIds,
    companionNamesFallback:
        companionNamesFallback ?? this.companionNamesFallback,
    location: location ?? this.location,
    notes: notes ?? this.notes,
  );
}

/// Programação Completa da Visita do Superintendente de Circuito (Terça a Domingo).
class HourglassScVisitSchedule {
  final String id;
  final String title;
  final String tuesdayStartIso; // yyyy-MM-dd (sempre Terça-feira)
  final String circuitOverseerName;
  final String circuitOverseerWifeName;
  final bool isAccompaniedVisit;
  final String accompanyingBrotherName;
  final String accompanyingSisterName;
  final String lodgingHost;
  final String lodgingAddress;
  final String lodgingPhone;
  final String lodgingNotes;
  final String accompanyingLodgingHost;
  final String accompanyingLodgingAddress;
  final String accompanyingLodgingPhone;
  final String accompanyingLodgingNotes;
  final bool includeShepherdingInPdf;
  final String tuesdayMeetingTime;
  final String tuesdayServiceTalkTheme;
  final String weekendDayLabel; // ex: 'Sábado' ou 'Domingo'
  final String weekendMeetingTime;
  final String weekendPublicTalkTheme;
  final String weekendClosingTalkTheme;
  final List<HourglassScSpecialMeeting> specialMeetings;
  final List<HourglassScLunchSlot> lunches;
  final List<HourglassScFieldItem> fieldItems;
  final List<HourglassScStudyArrangement> studyArrangements;
  final List<HourglassScShepherdingVisit> shepherdingVisits;
  final String generalNotes;
  final String pdfStyleId;
  final DateTime createdAt;
  final DateTime updatedAt;

  const HourglassScVisitSchedule({
    required this.id,
    required this.title,
    required this.tuesdayStartIso,
    this.circuitOverseerName = '',
    this.circuitOverseerWifeName = '',
    this.isAccompaniedVisit = false,
    this.accompanyingBrotherName = '',
    this.accompanyingSisterName = '',
    this.lodgingHost = '',
    this.lodgingAddress = '',
    this.lodgingPhone = '',
    this.lodgingNotes = '',
    this.accompanyingLodgingHost = '',
    this.accompanyingLodgingAddress = '',
    this.accompanyingLodgingPhone = '',
    this.accompanyingLodgingNotes = '',
    this.includeShepherdingInPdf = true,
    this.tuesdayMeetingTime = '19:00',
    this.tuesdayServiceTalkTheme = '',
    this.weekendDayLabel = 'Sábado',
    this.weekendMeetingTime = '16:00',
    this.weekendPublicTalkTheme = '',
    this.weekendClosingTalkTheme = '',
    this.specialMeetings = const [],
    this.lunches = const [],
    this.fieldItems = const [],
    this.studyArrangements = const [],
    this.shepherdingVisits = const [],
    this.generalNotes = '',
    this.pdfStyleId = 'executive_navy',
    required this.createdAt,
    required this.updatedAt,
  });

  static HourglassScVisitSchedule createDefault({
    DateTime? referenceDate,
    String? weekendTime,
    String? weekendDayLabel,
  }) {
    final now = DateTime.now();
    final tue = ScVisitDays.snapToTuesday(referenceDate ?? now);
    final tueIso =
        '${tue.year}-${tue.month.toString().padLeft(2, '0')}-${tue.day.toString().padLeft(2, '0')}';
    final sun = tue.add(const Duration(days: 5));
    final title =
        'Visita do SC · ${tue.day.toString().padLeft(2, '0')}/${tue.month.toString().padLeft(2, '0')} a ${sun.day.toString().padLeft(2, '0')}/${sun.month.toString().padLeft(2, '0')}/${sun.year}';
    return HourglassScVisitSchedule(
      id: const Uuid().v4(),
      title: title,
      tuesdayStartIso: tueIso,
      tuesdayMeetingTime: '19:00',
      weekendDayLabel: weekendDayLabel ?? 'Sábado',
      weekendMeetingTime: weekendTime ?? '16:00',
      specialMeetings: [
        const HourglassScSpecialMeeting(
          id: 'sm-pioneers',
          kind: 'pioneers',
          title: 'Reunião com os Pioneiros',
          weekday: DateTime.friday,
          time: '15:00',
          location: 'Salão do Reino',
        ),
        const HourglassScSpecialMeeting(
          id: 'sm-servants-elders',
          kind: 'servants_elders',
          title: 'Reunião com Servos e Anciãos',
          weekday: DateTime.saturday,
          time: '14:00',
          location: 'Salão do Reino',
        ),
      ],
      lunches: [
        for (final wd in ScVisitDays.lunchWeekdays)
          HourglassScLunchSlot(
            weekday: wd,
            time: '12:00',
            hostFamily: (wd == DateTime.monday || wd == DateTime.tuesday)
                ? 'Na hospedagem'
                : '',
          ),
      ],
      fieldItems: [
        HourglassScFieldItem(
          id: const Uuid().v4(),
          weekday: DateTime.wednesday,
          time: '08:00',
          modality: 'Casa em casa',
          location: 'Salão do Reino',
        ),
        HourglassScFieldItem(
          id: const Uuid().v4(),
          weekday: DateTime.thursday,
          time: '08:00',
          modality: 'TPL',
          location: 'Praça Central',
        ),
        HourglassScFieldItem(
          id: const Uuid().v4(),
          weekday: DateTime.friday,
          time: '08:00',
          modality: 'Casa em casa',
          location: 'Salão do Reino',
        ),
        HourglassScFieldItem(
          id: const Uuid().v4(),
          weekday: DateTime.saturday,
          time: '08:00',
          modality: 'Casa em casa',
          location: 'Salão do Reino',
        ),
        HourglassScFieldItem(
          id: const Uuid().v4(),
          weekday: DateTime.sunday,
          time: '08:00',
          modality: 'Casa em casa',
          location: 'Salão do Reino',
        ),
      ],
      studyArrangements: [
        HourglassScStudyArrangement(
          id: const Uuid().v4(),
          weekday: DateTime.wednesday,
          time: '09:30',
          modality: 'Estudo Bíblico',
          frontRole: 'Viajante (Irmão)',
          publicationCode: 'lff',
          publicationLabel: ScLessonCatalogHelper.publicationLabel('lff'),
        ),
        HourglassScStudyArrangement(
          id: const Uuid().v4(),
          weekday: DateTime.thursday,
          time: '09:30',
          modality: 'Revisita',
          frontRole: 'Esposa (Irmã)',
          publicationCode: 'lffi',
          publicationLabel: ScLessonCatalogHelper.publicationLabel('lffi'),
        ),
      ],
      shepherdingVisits: [
        HourglassScShepherdingVisit(
          id: const Uuid().v4(),
          weekday: DateTime.wednesday,
          time: '16:30',
          teamLabel: 'Casal Visitante (SC)',
        ),
        HourglassScShepherdingVisit(
          id: const Uuid().v4(),
          weekday: DateTime.thursday,
          time: '16:30',
          teamLabel: 'Casal Visitante (SC)',
        ),
      ],
      createdAt: now,
      updatedAt: now,
    );
  }

  String get scBrotherDisplay => circuitOverseerName.trim().isNotEmpty
      ? circuitOverseerName.trim()
      : 'Superintendente (SC)';

  String get accBrotherDisplay => accompanyingBrotherName.trim().isNotEmpty
      ? accompanyingBrotherName.trim()
      : 'Irmão Acompanhante';

  String resolveShepherdingTeamDisplay(String teamLabel) {
    final trimmed = teamLabel.trim();
    if (trimmed.isEmpty ||
        trimmed == 'Casal Visitante (SC)' ||
        trimmed == 'Superintendente (SC)') {
      return scBrotherDisplay;
    }
    if (trimmed == 'Casal Acompanhante' || trimmed == 'Irmão Acompanhante') {
      return accBrotherDisplay;
    }
    return trimmed;
  }

  static List<HourglassScSpecialMeeting> _normalizeSpecialMeetings(
    List<HourglassScSpecialMeeting> raw,
  ) {
    if (raw.isEmpty) {
      return const [
        HourglassScSpecialMeeting(
          id: 'sm-pioneers',
          kind: 'pioneers',
          title: 'Reunião com os Pioneiros',
          weekday: DateTime.friday,
          time: '15:00',
          location: 'Salão do Reino',
        ),
        HourglassScSpecialMeeting(
          id: 'sm-servants-elders',
          kind: 'servants_elders',
          title: 'Reunião com Servos e Anciãos',
          weekday: DateTime.saturday,
          time: '14:00',
          location: 'Salão do Reino',
        ),
      ];
    }
    final hasCombined = raw.any((m) => m.kind == 'servants_elders');
    if (hasCombined) return raw;
    final servants = raw.where((m) => m.kind == 'servants').firstOrNull;
    final elders = raw.where((m) => m.kind == 'elders').firstOrNull;
    if (servants == null && elders == null) return raw;

    final out = <HourglassScSpecialMeeting>[
      for (final m in raw)
        if (m.kind != 'servants' && m.kind != 'elders') m,
    ];
    final primary =
        (servants != null &&
            servants.theme.trim().isNotEmpty &&
            (elders == null || elders.theme.trim().isEmpty))
        ? servants
        : (elders ?? servants!);
    final themes = [
      if (servants != null && servants.theme.trim().isNotEmpty)
        servants.theme.trim(),
      if (elders != null && elders.theme.trim().isNotEmpty) elders.theme.trim(),
    ];
    final notes = [
      if (servants != null && servants.notes.trim().isNotEmpty)
        servants.notes.trim(),
      if (elders != null && elders.notes.trim().isNotEmpty) elders.notes.trim(),
    ];
    out.add(
      HourglassScSpecialMeeting(
        id: 'sm-servants-elders',
        kind: 'servants_elders',
        title: 'Reunião com Servos e Anciãos',
        weekday: primary.weekday,
        time: primary.time,
        location: primary.location,
        theme: themes.join(' · '),
        notes: notes.join(' · '),
      ),
    );
    return out;
  }

  static List<HourglassScLunchSlot> _normalizeLunches(
    List<HourglassScLunchSlot> raw,
  ) {
    final byDay = <int, HourglassScLunchSlot>{
      for (final l in raw) l.weekday: l,
    };
    return [
      for (final wd in ScVisitDays.lunchWeekdays)
        byDay[wd] ??
            HourglassScLunchSlot(
              weekday: wd,
              time: '12:00',
              hostFamily: (wd == DateTime.monday || wd == DateTime.tuesday)
                  ? 'Na hospedagem'
                  : '',
            ),
    ];
  }

  String get periodSpanLabel {
    final tue = DateTime.tryParse(tuesdayStartIso);
    if (tue == null) return tuesdayStartIso;
    final sun = tue.add(const Duration(days: 5));
    String f(DateTime d) =>
        '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
    return 'Terça ${f(tue)} a Domingo ${f(sun)}';
  }

  factory HourglassScVisitSchedule.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now();
    return HourglassScVisitSchedule(
      id: json['id']?.toString() ?? const Uuid().v4(),
      title: json['title']?.toString() ?? 'Programação Visita do SC',
      tuesdayStartIso: json['tuesdayStartIso']?.toString() ?? '',
      circuitOverseerName: json['circuitOverseerName']?.toString() ?? '',
      circuitOverseerWifeName:
          json['circuitOverseerWifeName']?.toString() ?? '',
      isAccompaniedVisit: json['isAccompaniedVisit'] == true,
      accompanyingBrotherName:
          json['accompanyingBrotherName']?.toString() ?? '',
      accompanyingSisterName: json['accompanyingSisterName']?.toString() ?? '',
      lodgingHost: json['lodgingHost']?.toString() ?? '',
      lodgingAddress: json['lodgingAddress']?.toString() ?? '',
      lodgingPhone: json['lodgingPhone']?.toString() ?? '',
      lodgingNotes: json['lodgingNotes']?.toString() ?? '',
      accompanyingLodgingHost:
          json['accompanyingLodgingHost']?.toString() ?? '',
      accompanyingLodgingAddress:
          json['accompanyingLodgingAddress']?.toString() ?? '',
      accompanyingLodgingPhone:
          json['accompanyingLodgingPhone']?.toString() ?? '',
      accompanyingLodgingNotes:
          json['accompanyingLodgingNotes']?.toString() ?? '',
      includeShepherdingInPdf: json['includeShepherdingInPdf'] != false,
      tuesdayMeetingTime: json['tuesdayMeetingTime']?.toString() ?? '19:00',
      tuesdayServiceTalkTheme:
          json['tuesdayServiceTalkTheme']?.toString() ?? '',
      weekendDayLabel: json['weekendDayLabel']?.toString() ?? 'Sábado',
      weekendMeetingTime: json['weekendMeetingTime']?.toString() ?? '16:00',
      weekendPublicTalkTheme: json['weekendPublicTalkTheme']?.toString() ?? '',
      weekendClosingTalkTheme:
          json['weekendClosingTalkTheme']?.toString() ?? '',
      specialMeetings: _normalizeSpecialMeetings(
        ((json['specialMeetings'] as List?) ?? const [])
            .whereType<Map>()
            .map(
              (e) => HourglassScSpecialMeeting.fromJson(
                Map<String, dynamic>.from(e),
              ),
            )
            .toList(),
      ),
      lunches: _normalizeLunches(
        ((json['lunches'] as List?) ?? const [])
            .whereType<Map>()
            .map(
              (e) =>
                  HourglassScLunchSlot.fromJson(Map<String, dynamic>.from(e)),
            )
            .toList(),
      ),
      fieldItems: ((json['fieldItems'] as List?) ?? const [])
          .whereType<Map>()
          .map(
            (e) => HourglassScFieldItem.fromJson(Map<String, dynamic>.from(e)),
          )
          .toList(),
      studyArrangements: ((json['studyArrangements'] as List?) ?? const [])
          .whereType<Map>()
          .map(
            (e) => HourglassScStudyArrangement.fromJson(
              Map<String, dynamic>.from(e),
            ),
          )
          .toList(),
      shepherdingVisits: ((json['shepherdingVisits'] as List?) ?? const [])
          .whereType<Map>()
          .map(
            (e) => HourglassScShepherdingVisit.fromJson(
              Map<String, dynamic>.from(e),
            ),
          )
          .toList(),
      generalNotes: json['generalNotes']?.toString() ?? '',
      pdfStyleId: json['pdfStyleId']?.toString() ?? 'executive_navy',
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
    'tuesdayStartIso': tuesdayStartIso,
    'circuitOverseerName': circuitOverseerName,
    'circuitOverseerWifeName': circuitOverseerWifeName,
    'isAccompaniedVisit': isAccompaniedVisit,
    'accompanyingBrotherName': accompanyingBrotherName,
    'accompanyingSisterName': accompanyingSisterName,
    'lodgingHost': lodgingHost,
    'lodgingAddress': lodgingAddress,
    'lodgingPhone': lodgingPhone,
    'lodgingNotes': lodgingNotes,
    'accompanyingLodgingHost': accompanyingLodgingHost,
    'accompanyingLodgingAddress': accompanyingLodgingAddress,
    'accompanyingLodgingPhone': accompanyingLodgingPhone,
    'accompanyingLodgingNotes': accompanyingLodgingNotes,
    'includeShepherdingInPdf': includeShepherdingInPdf,
    'tuesdayMeetingTime': tuesdayMeetingTime,
    'tuesdayServiceTalkTheme': tuesdayServiceTalkTheme,
    'weekendDayLabel': weekendDayLabel,
    'weekendMeetingTime': weekendMeetingTime,
    'weekendPublicTalkTheme': weekendPublicTalkTheme,
    'weekendClosingTalkTheme': weekendClosingTalkTheme,
    'specialMeetings': specialMeetings.map((e) => e.toJson()).toList(),
    'lunches': lunches.map((e) => e.toJson()).toList(),
    'fieldItems': fieldItems.map((e) => e.toJson()).toList(),
    'studyArrangements': studyArrangements.map((e) => e.toJson()).toList(),
    'shepherdingVisits': shepherdingVisits.map((e) => e.toJson()).toList(),
    'generalNotes': generalNotes,
    'pdfStyleId': pdfStyleId,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  HourglassScVisitSchedule copyWith({
    String? title,
    String? tuesdayStartIso,
    String? circuitOverseerName,
    String? circuitOverseerWifeName,
    bool? isAccompaniedVisit,
    String? accompanyingBrotherName,
    String? accompanyingSisterName,
    String? lodgingHost,
    String? lodgingAddress,
    String? lodgingPhone,
    String? lodgingNotes,
    String? accompanyingLodgingHost,
    String? accompanyingLodgingAddress,
    String? accompanyingLodgingPhone,
    String? accompanyingLodgingNotes,
    bool? includeShepherdingInPdf,
    String? tuesdayMeetingTime,
    String? tuesdayServiceTalkTheme,
    String? weekendDayLabel,
    String? weekendMeetingTime,
    String? weekendPublicTalkTheme,
    String? weekendClosingTalkTheme,
    List<HourglassScSpecialMeeting>? specialMeetings,
    List<HourglassScLunchSlot>? lunches,
    List<HourglassScFieldItem>? fieldItems,
    List<HourglassScStudyArrangement>? studyArrangements,
    List<HourglassScShepherdingVisit>? shepherdingVisits,
    String? generalNotes,
    String? pdfStyleId,
    DateTime? updatedAt,
  }) {
    return HourglassScVisitSchedule(
      id: id,
      title: title ?? this.title,
      tuesdayStartIso: tuesdayStartIso ?? this.tuesdayStartIso,
      circuitOverseerName: circuitOverseerName ?? this.circuitOverseerName,
      circuitOverseerWifeName:
          circuitOverseerWifeName ?? this.circuitOverseerWifeName,
      isAccompaniedVisit: isAccompaniedVisit ?? this.isAccompaniedVisit,
      accompanyingBrotherName:
          accompanyingBrotherName ?? this.accompanyingBrotherName,
      accompanyingSisterName:
          accompanyingSisterName ?? this.accompanyingSisterName,
      lodgingHost: lodgingHost ?? this.lodgingHost,
      lodgingAddress: lodgingAddress ?? this.lodgingAddress,
      lodgingPhone: lodgingPhone ?? this.lodgingPhone,
      lodgingNotes: lodgingNotes ?? this.lodgingNotes,
      accompanyingLodgingHost:
          accompanyingLodgingHost ?? this.accompanyingLodgingHost,
      accompanyingLodgingAddress:
          accompanyingLodgingAddress ?? this.accompanyingLodgingAddress,
      accompanyingLodgingPhone:
          accompanyingLodgingPhone ?? this.accompanyingLodgingPhone,
      accompanyingLodgingNotes:
          accompanyingLodgingNotes ?? this.accompanyingLodgingNotes,
      includeShepherdingInPdf:
          includeShepherdingInPdf ?? this.includeShepherdingInPdf,
      tuesdayMeetingTime: tuesdayMeetingTime ?? this.tuesdayMeetingTime,
      tuesdayServiceTalkTheme:
          tuesdayServiceTalkTheme ?? this.tuesdayServiceTalkTheme,
      weekendDayLabel: weekendDayLabel ?? this.weekendDayLabel,
      weekendMeetingTime: weekendMeetingTime ?? this.weekendMeetingTime,
      weekendPublicTalkTheme:
          weekendPublicTalkTheme ?? this.weekendPublicTalkTheme,
      weekendClosingTalkTheme:
          weekendClosingTalkTheme ?? this.weekendClosingTalkTheme,
      specialMeetings: specialMeetings ?? this.specialMeetings,
      lunches: lunches ?? this.lunches,
      fieldItems: fieldItems ?? this.fieldItems,
      studyArrangements: studyArrangements ?? this.studyArrangements,
      shepherdingVisits: shepherdingVisits ?? this.shepherdingVisits,
      generalNotes: generalNotes ?? this.generalNotes,
      pdfStyleId: pdfStyleId ?? this.pdfStyleId,
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }
}
