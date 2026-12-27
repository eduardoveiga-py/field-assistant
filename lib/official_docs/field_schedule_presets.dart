import 'field_schedule_models.dart';

/// Padrões oficiais e regras padrão da Programação Mensal de Campo (`TORÜ PURACÜ`),
/// corrigidos com as traduções Ticuna canônicas do PDF original.
class FieldSchedulePresets {
  FieldSchedulePresets._();

  static const String defaultEyebrow =
      'PROGRAMAÇÃO MENSAL DE CAMPO · NGUNEÜ̃PANE YEUWACA\' PURACÜ';

  static const String defaultCongregationSubtitle =
      'Ticunagawa Santo Antonio do Iça arü Yaõgüü̃tücumü';

  static const List<String> defaultWeekHeaders = [
    'Norü wüi yüügu · Semana 1',
    'Norü tare yüügu · Semana 2',
    'Norü tamaẽ\'pü\' yüügu · Semana 3',
    'Norü ãgümücü yüügu · Semana 4',
    'Norü Wüimepü yüügu · Semana 5',
    'Norü Wüimepü yüügu · Semana 6',
  ];

  static const List<String> ticunaMonths = [
    'JANEIRO',
    'FEVEREIRO',
    'MARÇO',
    'ABRIL',
    'MAIO',
    'JUNHO',
    'JULHO',
    'AGOSTO',
    'SETẼBRUARÜ',
    'OTUBRUARÜ',
    'NOVẼBRUARÜ',
    'DEZẼBRUARÜ',
  ];

  static const List<String> ptWeekdaysShort = [
    'Segunda',
    'Terça',
    'Quarta',
    'Quinta',
    'Sexta',
    'Sábado',
    'Domingo',
  ];

  static const List<String> ptWeekdaysUpper = [
    'SEGUNDA',
    'TERÇA',
    'QUARTA',
    'QUINTA',
    'SEXTA',
    'SÁBADO',
    'DOMINGO',
  ];

  // Textos canônicos em Ticuna extraídos fielmente do PDF original:
  static const String ticunaTpl =
      'Poperagüarü Cutaü̃ruü̃maã togüemaã nüü̃ quiu i ore i meü̃';
  static const String ticunaStudiesRevisits =
      'Tupanaarü Oreca\' ingúe / Wenaarü duü̃ü̃güü̃ iyadaugü';
  static const String ticunaPhoneLetters =
      'Meü̃ i oreü̃ tiu i cagüruü̃wa / Poperagü wüü̃';
  static const String ticunaHouseToHouse = 'Orearü utchigüwa';
  static const String ticunaHouseAndStudies =
      'Orearü utchigüwa / Tupanaarü Oreca\' ingú\'e';
  static const String ticunaSearch = 'Naca\' idau Ticunagü';

  /// Calcula a semana calendário (Segunda a Domingo) dentro do mês [date.month]/[date.year],
  /// garantindo que a semana encerre sempre no Domingo e nunca divida uma visita de Terça–Domingo.
  static int weekIndexInMonth(DateTime date) {
    final firstWeekday = DateTime(date.year, date.month, 1).weekday; // 1..7
    return (((date.day + firstWeekday - 2) ~/ 7) + 1).clamp(1, 6);
  }

  static String formatDayLabel(DateTime date) {
    final dd = date.day.toString().padLeft(2, '0');
    final mm = date.month.toString().padLeft(2, '0');
    final dow = ptWeekdaysShort[date.weekday - 1];
    return '$dd/$mm $dow';
  }

  static String defaultMainHeadingForMonth(int month, int year) {
    final idx = (month - 1).clamp(0, 11);
    return 'TORÜ PURACÜ | ${ticunaMonths[idx]} $year GU';
  }

  static const List<FieldRegionStyle> defaultRegions = [
    FieldRegionStyle(id: 'betania', name: 'Betânia', colorHex: '#15803D'),
    FieldRegionStyle(id: 'cidade', name: 'Cidade', colorHex: '#1D4ED8'),
    FieldRegionStyle(
      id: 'lago_grande',
      name: 'Lago Grande',
      colorHex: '#C2590A',
    ),
    FieldRegionStyle(id: 'zoom', name: 'Zoom', colorHex: '#6D28D9'),
  ];

  static FieldRegionStyle resolveRegion(
    List<FieldRegionStyle> regions,
    String regionId,
  ) {
    for (final r in regions) {
      if (r.id == regionId) return r;
    }
    for (final r in defaultRegions) {
      if (r.id == regionId) return r;
    }
    return regions.isNotEmpty ? regions.first : defaultRegions.first;
  }

  static List<FieldScheduleCustomTag> createDefaultCustomTags() => const [
    FieldScheduleCustomTag(
      id: 'tag-feriado',
      label: 'Feriado',
      colorHex: '#B45309',
      bgColorHex: '#FEF3C7',
      isHoliday: true,
      forceTplOnThursday: true,
    ),
    FieldScheduleCustomTag(
      id: 'tag-visita-sc',
      label: 'Visita do SC',
      colorHex: '#1D4ED8',
      bgColorHex: '#DBEAFE',
      isHoliday: false,
      forceTplOnThursday: false,
    ),
    FieldScheduleCustomTag(
      id: 'tag-campanha',
      label: 'Campanha Especial',
      colorHex: '#0F766E',
      bgColorHex: '#CCFBF1',
      isHoliday: false,
      forceTplOnThursday: false,
    ),
    FieldScheduleCustomTag(
      id: 'tag-busca',
      label: 'Busca',
      colorHex: '#7C3AED',
      bgColorHex: '#EDE9FE',
      isHoliday: false,
      forceTplOnThursday: false,
    ),
  ];

  /// Grade semanal padrão recorrente corrigida conforme PDF original enviado.
  static List<FieldScheduleTemplateSlot> createDefaultWeeklySlots() => const [
    // Terça-feira (weekday = 2)
    FieldScheduleTemplateSlot(
      id: 'slot-tue-0630-betania',
      weekday: DateTime.tuesday,
      time: '06:30',
      regionId: 'betania',
      activityPt: 'TPL',
      activityTicuna: ticunaTpl,
      locationPt: 'Porto / Entrada Betânia',
      locationTicuna: 'TPL',
      conductor: 'Eduardo',
      defaultTerritory: 'TPL',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-tue-0830-betania',
      weekday: DateTime.tuesday,
      time: '08:30',
      regionId: 'betania',
      activityPt: 'Est. Bíblicos / revisitas',
      activityTicuna: ticunaStudiesRevisits,
      locationPt: 'Casa do Eduardo',
      locationTicuna: 'Eduardopatawa',
      conductor: 'Eduardo',
      defaultTerritory: '',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-tue-1530-betania',
      weekday: DateTime.tuesday,
      time: '15:30',
      regionId: 'betania',
      activityPt: 'Est. Bíblicos / revisitas',
      activityTicuna: ticunaStudiesRevisits,
      locationPt: 'Casa do Eduardo',
      locationTicuna: 'Eduardopatawa',
      conductor: 'Eduardo',
      defaultTerritory: '',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-tue-1530-cidade-tpl',
      weekday: DateTime.tuesday,
      time: '15:30',
      regionId: 'cidade',
      activityPt: 'TPL',
      activityTicuna: ticunaTpl,
      locationPt: 'Praça Central',
      locationTicuna: 'Praçawa',
      conductor: 'Monique e Jayana',
      defaultTerritory: 'TPL',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-tue-1900-zoom',
      weekday: DateTime.tuesday,
      time: '19:00',
      regionId: 'zoom',
      activityPt: 'Testemunho por telefone / Cartas',
      activityTicuna: ticunaPhoneLetters,
      locationPt: 'Zoom',
      locationTicuna: 'Zoomwa',
      conductor: 'Eduardo',
      defaultTerritory: '',
    ),

    // Quarta-feira (weekday = 3)
    FieldScheduleTemplateSlot(
      id: 'slot-wed-0800-betania',
      weekday: DateTime.wednesday,
      time: '08:00',
      regionId: 'betania',
      activityPt: 'Est. Bíblicos / revisitas',
      activityTicuna: ticunaStudiesRevisits,
      locationPt: 'Casa do Eduardo',
      locationTicuna: 'Eduardopatawa',
      conductor: 'Eduardo',
      defaultTerritory: '',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-wed-0830-lago',
      weekday: DateTime.wednesday,
      time: '08:30',
      regionId: 'lago_grande',
      activityPt: 'Est. Bíblicos / revisitas',
      activityTicuna: ticunaStudiesRevisits,
      locationPt: 'Lago Grande',
      locationTicuna: 'Rodrigopatawa',
      conductor: 'Danilo',
      defaultTerritory: '',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-wed-1430-lago',
      weekday: DateTime.wednesday,
      time: '14:30',
      regionId: 'lago_grande',
      activityPt: 'Est. Bíblicos / revisitas',
      activityTicuna: ticunaStudiesRevisits,
      locationPt: 'Lago Grande',
      locationTicuna: 'Rodrigopatawa',
      conductor: 'Juliana',
      defaultTerritory: '',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-wed-1530-betania',
      weekday: DateTime.wednesday,
      time: '15:30',
      regionId: 'betania',
      activityPt: 'Est. Bíblicos / revisitas',
      activityTicuna: ticunaStudiesRevisits,
      locationPt: 'Casa do Eduardo',
      locationTicuna: 'Eduardopatawa',
      conductor: 'Eduardo',
      defaultTerritory: '',
    ),

    // Quinta-feira (weekday = 4) — 1ª e última Quinta / Feriados viram TPL na geração
    FieldScheduleTemplateSlot(
      id: 'slot-thu-0800-cidade',
      weekday: DateTime.thursday,
      time: '08:00',
      regionId: 'cidade',
      activityPt: 'Testemunho por telefone / Cartas',
      activityTicuna: ticunaPhoneLetters,
      locationPt: 'Salão do Reino',
      locationTicuna: 'Ngutaque\'epataü̃wa',
      conductor: 'João',
      defaultTerritory: '',
    ),

    // Sexta-feira (weekday = 5)
    FieldScheduleTemplateSlot(
      id: 'slot-fri-0800-cidade-tpl',
      weekday: DateTime.friday,
      time: '08:00',
      regionId: 'cidade',
      activityPt: 'TPL',
      activityTicuna: ticunaTpl,
      locationPt: 'Praça Central',
      locationTicuna: 'Praçawa',
      conductor: 'Danilo',
      defaultTerritory: 'TPL',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-fri-0800-betania',
      weekday: DateTime.friday,
      time: '08:00',
      regionId: 'betania',
      activityPt: 'Est. Bíblicos / revisitas',
      activityTicuna: ticunaStudiesRevisits,
      locationPt: 'Casa do Eduardo',
      locationTicuna: 'Eduardopatawa',
      conductor: 'Eduardo',
      defaultTerritory: '',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-fri-1530-betania',
      weekday: DateTime.friday,
      time: '15:30',
      regionId: 'betania',
      activityPt: 'Est. Bíblicos / revisitas',
      activityTicuna: ticunaStudiesRevisits,
      locationPt: 'Casa do Eduardo',
      locationTicuna: 'Eduardopatawa',
      conductor: 'Eduardo',
      defaultTerritory: '',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-fri-1715-cidade',
      weekday: DateTime.friday,
      time: '17:15',
      regionId: 'cidade',
      activityPt: 'Casa em casa',
      activityTicuna: ticunaHouseToHouse,
      locationPt: 'Salão do Reino',
      locationTicuna: 'Ngutaque\'epataü̃wa',
      conductor: 'Danilo',
      defaultTerritory: 'SAE-01 / SFC-02',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-fri-1730-betania',
      weekday: DateTime.friday,
      time: '17:30',
      regionId: 'betania',
      activityPt: 'Casa em casa',
      activityTicuna: ticunaHouseToHouse,
      locationPt: 'Casa do Eduardo',
      locationTicuna: 'Eduardopatawa',
      conductor: 'Eduardo',
      defaultTerritory: 'B04 / B05',
    ),

    // Sábado (weekday = 6)
    FieldScheduleTemplateSlot(
      id: 'slot-sat-0800-betania',
      weekday: DateTime.saturday,
      time: '08:00',
      regionId: 'betania',
      activityPt: 'Casa em casa',
      activityTicuna: ticunaHouseToHouse,
      locationPt: 'Casa do Eduardo',
      locationTicuna: 'Eduardopatawa',
      conductor: 'Eduardo',
      defaultTerritory: 'B09 / B14',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-sat-0800-cidade',
      weekday: DateTime.saturday,
      time: '08:00',
      regionId: 'cidade',
      activityPt: 'Casa em casa',
      activityTicuna: ticunaHouseToHouse,
      locationPt: 'Em frente a casa do Altair',
      locationTicuna: 'Altairpatape\'ewa',
      conductor: 'João',
      defaultTerritory: 'SJ-01 / SJ-02',
    ),

    // Domingo (weekday = 7)
    FieldScheduleTemplateSlot(
      id: 'slot-sun-0800-betania',
      weekday: DateTime.sunday,
      time: '08:00',
      regionId: 'betania',
      activityPt: 'Casa em casa',
      activityTicuna: ticunaHouseToHouse,
      locationPt: 'Casa da Marna',
      locationTicuna: 'Marnapatawa',
      conductor: 'Danilo',
      defaultTerritory: 'B14 / B15',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-sun-0800-cidade',
      weekday: DateTime.sunday,
      time: '08:00',
      regionId: 'cidade',
      activityPt: 'Casa em casa',
      activityTicuna: ticunaHouseToHouse,
      locationPt: 'Salão do Reino',
      locationTicuna: 'Ngutaque\'epataü̃wa',
      conductor: 'Danilo',
      defaultTerritory: 'IND-01 / VMI-01',
    ),
  ];

  /// Programação especial da Semana Diferenciada (padrão Semana 3, quando Eduardo está na Cidade/Lago Grande).
  static List<FieldScheduleTemplateSlot> createDefaultDifferentiatedSlots() =>
      const [
        FieldScheduleTemplateSlot(
          id: 'diff-tue-0800-lago',
          weekday: DateTime.tuesday,
          time: '08:00',
          regionId: 'lago_grande',
          activityPt: 'Casa em casa',
          activityTicuna: ticunaHouseToHouse,
          locationPt: 'Lago Grande',
          locationTicuna: 'Rodrigopatawa',
          conductor: 'Eduardo',
          defaultTerritory: 'LG-08 / LG-04',
        ),
        FieldScheduleTemplateSlot(
          id: 'diff-tue-1530-cidade-tpl',
          weekday: DateTime.tuesday,
          time: '15:30',
          regionId: 'cidade',
          activityPt: 'TPL',
          activityTicuna: ticunaTpl,
          locationPt: 'Praça Central',
          locationTicuna: 'Praçawa',
          conductor: 'Monique e Jayana',
          defaultTerritory: 'TPL',
        ),
        FieldScheduleTemplateSlot(
          id: 'diff-tue-1900-zoom',
          weekday: DateTime.tuesday,
          time: '19:00',
          regionId: 'zoom',
          activityPt: 'Testemunho por telefone / Cartas',
          activityTicuna: ticunaPhoneLetters,
          locationPt: 'Zoom',
          locationTicuna: 'Zoomwa',
          conductor: 'Eduardo',
        ),
        FieldScheduleTemplateSlot(
          id: 'diff-wed-0830-lago',
          weekday: DateTime.wednesday,
          time: '08:30',
          regionId: 'lago_grande',
          activityPt: 'Casa em casa / Est. bíblicos',
          activityTicuna: ticunaHouseAndStudies,
          locationPt: 'Lago Grande',
          locationTicuna: 'Rodrigopatawa',
          conductor: 'Danilo',
        ),
        FieldScheduleTemplateSlot(
          id: 'diff-wed-1430-lago',
          weekday: DateTime.wednesday,
          time: '14:30',
          regionId: 'lago_grande',
          activityPt: 'Est. Bíblicos / revisitas',
          activityTicuna: ticunaStudiesRevisits,
          locationPt: 'Lago Grande',
          locationTicuna: 'Rodrigopatawa',
          conductor: 'Juliana',
        ),
        FieldScheduleTemplateSlot(
          id: 'diff-thu-0800-cidade',
          weekday: DateTime.thursday,
          time: '08:00',
          regionId: 'cidade',
          activityPt: 'Testemunho por telefone / Cartas',
          activityTicuna: ticunaPhoneLetters,
          locationPt: 'Salão do Reino',
          locationTicuna: 'Ngutaque\'epataü̃wa',
          conductor: 'João',
        ),
        FieldScheduleTemplateSlot(
          id: 'diff-fri-0800-cidade',
          weekday: DateTime.friday,
          time: '08:00',
          regionId: 'cidade',
          activityPt: 'Casa em casa',
          activityTicuna: ticunaHouseToHouse,
          locationPt: 'Salão do Reino',
          locationTicuna: 'Ngutaque\'epataü̃wa',
          conductor: 'Danilo',
          defaultTerritory: 'SAE-01',
        ),
        FieldScheduleTemplateSlot(
          id: 'diff-fri-1715-cidade',
          weekday: DateTime.friday,
          time: '17:15',
          regionId: 'cidade',
          activityPt: 'Busca / Casa em Casa',
          activityTicuna: ticunaHouseToHouse,
          locationPt: 'Salão do Reino',
          locationTicuna: 'Ngutaque\'epataü̃wa',
          conductor: 'Eduardo',
          defaultTerritory: 'SAE-02',
        ),
        FieldScheduleTemplateSlot(
          id: 'diff-sat-0800-cidade',
          weekday: DateTime.saturday,
          time: '08:00',
          regionId: 'cidade',
          activityPt: 'junto com a Portuguesa',
          activityTicuna: ticunaSearch,
          locationPt: 'A definir',
          locationTicuna: 'Definir',
          conductor: 'Eduardo',
        ),
        FieldScheduleTemplateSlot(
          id: 'diff-sun-0800-betania',
          weekday: DateTime.sunday,
          time: '08:00',
          regionId: 'betania',
          activityPt: 'Casa em casa',
          activityTicuna: ticunaHouseToHouse,
          locationPt: 'Casa da Marna',
          locationTicuna: 'Marnapatawa',
          conductor: 'Eduardo',
          defaultTerritory: 'B14 / B15',
        ),
        FieldScheduleTemplateSlot(
          id: 'diff-sun-0800-cidade',
          weekday: DateTime.sunday,
          time: '08:00',
          regionId: 'cidade',
          activityPt: 'Casa em casa',
          activityTicuna: ticunaHouseToHouse,
          locationPt: 'Em frente a casa do Altair',
          locationTicuna: 'Altairpatape\'ewa',
          conductor: 'Danilo',
          defaultTerritory: 'SJ-01 / SJ-02',
        ),
      ];

  static FieldScheduleGenerationRules createDefaultGenerationRules() =>
      FieldScheduleGenerationRules(
        showTicunaFirst: true,
        saturdayCityConductors: const ['Danilo', 'João'],
        sundayBetaniaOverseers: const ['Danilo', 'Eduardo'],
        differentiatedWeekNumber: 3,
        differentiatedWeekConductor: 'Eduardo',
        differentiatedWeekSlots: createDefaultDifferentiatedSlots(),
        thursdayFirstAndLastTpl: true,
        thursdayHolidayTpl: true,
        fridayCombineSubparts: true,
        fridayCityRepeatMode: FridayCityRepeatMode.alternateSatAndSun,
        sundayAlternatingBetaniaAllTogether: true,
        sundayAllTogetherTime: '09:00',
        betaniaNoRepeat: true,
        pullScVisitData: true,
        customTags: createDefaultCustomTags(),
      );

  /// Catálogo inicial compacto de territórios sugeridos pelos códigos do PDF.
  static List<CompactTerritoryItem> createDefaultCompactTerritories() => const [
    CompactTerritoryItem(
      id: 'ter-compact-tpl',
      code: 'TPL',
      locality: 'Testemunho Público Local',
      regionId: 'cidade',
      defaultDepartureLocation: 'Praça Central',
      defaultDepartureLocationTicuna: 'Praçawa',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-b04',
      code: 'B04 / B05',
      locality: 'Betânia',
      regionId: 'betania',
      defaultDepartureLocation: 'Casa do Eduardo',
      defaultDepartureLocationTicuna: 'Eduardopatawa',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-b09',
      code: 'B09 / B14',
      locality: 'Betânia',
      regionId: 'betania',
      defaultDepartureLocation: 'Casa do Eduardo',
      defaultDepartureLocationTicuna: 'Eduardopatawa',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-b14',
      code: 'B14 / B15',
      locality: 'Betânia',
      regionId: 'betania',
      defaultDepartureLocation: 'Casa da Marna',
      defaultDepartureLocationTicuna: 'Marnapatawa',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-sae01',
      code: 'SAE-01 / SFC-02',
      locality: 'Cidade · Santo Antônio / São Francisco',
      regionId: 'cidade',
      defaultDepartureLocation: 'Salão do Reino',
      defaultDepartureLocationTicuna: 'Ngutaque\'epataü̃wa',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-sj01',
      code: 'SJ-01 / SJ-02',
      locality: 'Cidade · São José',
      regionId: 'cidade',
      defaultDepartureLocation: 'Em frente a casa do Altair',
      defaultDepartureLocationTicuna: 'Altairpatape\'ewa',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-ind01',
      code: 'IND-01 / VMI-01',
      locality: 'Cidade · Industrial / Vila Militar',
      regionId: 'cidade',
      defaultDepartureLocation: 'Salão do Reino',
      defaultDepartureLocationTicuna: 'Ngutaque\'epataü̃wa',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-pla01',
      code: 'PLA-01',
      locality: 'Cidade · Praça Leão',
      regionId: 'cidade',
      defaultDepartureLocation: 'Praça Leão',
      defaultDepartureLocationTicuna: 'Praça Leão',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-tau01',
      code: 'TAU-01 / TAU-02',
      locality: 'Cidade · Taurí',
      regionId: 'cidade',
      defaultDepartureLocation: 'Casa do irmão Nahun',
      defaultDepartureLocationTicuna: 'Nahunpatawa',
    ),
  ];

  static const List<String> commonActivityPresetsPt = [
    'TPL',
    'Casa em casa',
    'Est. Bíblicos / revisitas',
    'Testemunho por telefone / Cartas',
    'Busca / Casa em Casa',
    'junto com a Portuguesa',
    'Casa em casa / Est. bíblicos',
    'Testemunho Informal',
  ];

  static const Map<String, String> activityTicunaByPt = {
    'TPL': ticunaTpl,
    'Casa em casa': ticunaHouseToHouse,
    'Est. Bíblicos / revisitas': ticunaStudiesRevisits,
    'Testemunho por telefone / Cartas': ticunaPhoneLetters,
    'Busca / Casa em Casa': ticunaHouseToHouse,
    'junto com a Portuguesa': ticunaSearch,
    'Casa em casa / Est. bíblicos': ticunaHouseAndStudies,
  };

  static const Map<String, String> defaultLocationTicunaByPt = {
    'Praça Central': 'Praçawa',
    'Casa do Eduardo': 'Eduardopatawa',
    'Zoom': 'Zoomwa',
    'Lago Grande': 'Rodrigopatawa',
    'Salão do Reino': 'Ngutaque\'epataü̃wa',
    'Em frente a casa do Altair': 'Altairpatape\'ewa',
    'Casa da Marna': 'Marnapatawa',
    'Casa do irmão Nahun': 'Nahunpatawa',
    'Praça Leão': 'Praça Leão',
    'Porto / Entrada Betânia': 'TPL',
    'A definir': 'Definir',
  };

  static String inferTicunaForActivity(String activityPt, String currentTic) {
    final trimmed = currentTic.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return activityTicunaByPt[activityPt.trim()] ?? '';
  }

  static String inferTicunaForLocation(String locationPt, String currentTic) {
    final trimmed = currentTic.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return defaultLocationTicunaByPt[locationPt.trim()] ?? '';
  }
}
