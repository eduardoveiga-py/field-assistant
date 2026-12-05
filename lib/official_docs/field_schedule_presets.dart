import 'field_schedule_models.dart';

/// Padrões base extraídos do PDF `TORÜ PURACÜ` (Programação Mensal de Campo),
/// mantendo 100% dos campos editáveis pelo usuário.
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
    FieldRegionStyle(id: 'betania', name: 'Betânia', colorHex: '#0D9488'),
    FieldRegionStyle(id: 'cidade', name: 'Cidade', colorHex: '#2563EB'),
    FieldRegionStyle(
      id: 'lago_grande',
      name: 'Lago Grande',
      colorHex: '#D97706',
    ),
    FieldRegionStyle(id: 'zoom', name: 'Zoom', colorHex: '#7C3AED'),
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

  /// Grade semanal padrão recorrente extraída fielmente do PDF enviado.
  static List<FieldScheduleTemplateSlot> createDefaultWeeklySlots() => const [
    // Terça-feira (weekday = 2)
    FieldScheduleTemplateSlot(
      id: 'slot-tue-0630-betania',
      weekday: DateTime.tuesday,
      time: '06:30',
      regionId: 'betania',
      activityPt: 'TPL',
      activityTicuna: 'Nguewaca\'',
      locationPt: 'Porto / Entrada Betânia',
      locationTicuna: 'Betâniagawa',
      conductor: 'Eduardo',
      defaultTerritory: 'TPL',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-tue-0830-betania',
      weekday: DateTime.tuesday,
      time: '08:30',
      regionId: 'betania',
      activityPt: 'Est. Bíblicos / revisitas',
      activityTicuna: 'Bíblia arü yaũta\'a',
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
      activityTicuna: 'Bíblia arü yaũta\'a',
      locationPt: 'Casa do Eduardo',
      locationTicuna: 'Eduardopatawa',
      conductor: 'Eduardo',
      defaultTerritory: '',
    ),
    FieldScheduleTemplateSlot(
      id: 'slot-tue-1900-zoom',
      weekday: DateTime.tuesday,
      time: '19:00',
      regionId: 'zoom',
      activityPt: 'Testemunho por telefone / Cartas',
      activityTicuna: 'Carta',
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
      activityTicuna: 'Bíblia arü yaũta\'a',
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
      activityTicuna: 'Bíblia arü yaũta\'a',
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
      activityTicuna: 'Bíblia arü yaũta\'a',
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
      activityTicuna: 'Bíblia arü yaũta\'a',
      locationPt: 'Casa do Eduardo',
      locationTicuna: 'Eduardopatawa',
      conductor: 'Eduardo',
      defaultTerritory: '',
    ),

    // Quinta-feira (weekday = 4)
    FieldScheduleTemplateSlot(
      id: 'slot-thu-0800-cidade',
      weekday: DateTime.thursday,
      time: '08:00',
      regionId: 'cidade',
      activityPt: 'Testemunho por telefone / Cartas',
      activityTicuna: 'Carta',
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
      activityTicuna: 'Nguewaca\'',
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
      activityTicuna: 'Bíblia arü yaũta\'a',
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
      activityTicuna: 'Bíblia arü yaũta\'a',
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
      activityTicuna: 'Ngúpaü̃',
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
      activityTicuna: 'Ngúpaü̃',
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
      activityTicuna: 'Ngúpaü̃',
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
      activityTicuna: 'Ngúpaü̃',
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
      activityTicuna: 'Ngúpaü̃',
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
      activityTicuna: 'Ngúpaü̃',
      locationPt: 'Salão do Reino',
      locationTicuna: 'Ngutaque\'epataü̃wa',
      conductor: 'Danilo',
      defaultTerritory: 'IND-01 / VMI-01',
    ),
  ];

  /// Catálogo inicial compacto de territórios sugeridos pelos códigos do PDF,
  /// totalmente editável, removível e sincronizado com o Hourglass.
  static List<CompactTerritoryItem> createDefaultCompactTerritories() => const [
    CompactTerritoryItem(
      id: 'ter-compact-tpl',
      code: 'TPL',
      locality: 'Testemunho Público Local',
      regionId: 'cidade',
      defaultDepartureLocation: 'Praça Central',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-b04',
      code: 'B04 / B05',
      locality: 'Betânia',
      regionId: 'betania',
      defaultDepartureLocation: 'Casa do Eduardo',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-b09',
      code: 'B09 / B14',
      locality: 'Betânia',
      regionId: 'betania',
      defaultDepartureLocation: 'Casa do Eduardo',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-b14',
      code: 'B14 / B15',
      locality: 'Betânia',
      regionId: 'betania',
      defaultDepartureLocation: 'Casa da Marna',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-sae01',
      code: 'SAE-01 / SFC-02',
      locality: 'Cidade · Santo Antônio / São Francisco',
      regionId: 'cidade',
      defaultDepartureLocation: 'Salão do Reino',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-sj01',
      code: 'SJ-01 / SJ-02',
      locality: 'Cidade · São José',
      regionId: 'cidade',
      defaultDepartureLocation: 'Em frente a casa do Altair',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-ind01',
      code: 'IND-01 / VMI-01',
      locality: 'Cidade · Industrial / Vila Militar',
      regionId: 'cidade',
      defaultDepartureLocation: 'Salão do Reino',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-pla01',
      code: 'PLA-01',
      locality: 'Cidade · Praça Leão',
      regionId: 'cidade',
      defaultDepartureLocation: 'Praça Leão',
    ),
    CompactTerritoryItem(
      id: 'ter-compact-sfc02',
      code: 'SFC-02',
      locality: 'Cidade · São Francisco',
      regionId: 'cidade',
      defaultDepartureLocation: 'Casa do Nahun',
    ),
  ];

  static const List<String> commonActivityPresetsPt = [
    'TPL',
    'Casa em casa',
    'Est. Bíblicos / revisitas',
    'Testemunho por telefone / Cartas',
    'Testemunho Informal',
    'Limpeza / Manutenção',
  ];

  static const Map<String, String> activityTicunaByPt = {
    'TPL': 'Nguewaca\'',
    'Casa em casa': 'Ngúpaü̃',
    'Est. Bíblicos / revisitas': 'Bíblia arü yaũta\'a',
    'Testemunho por telefone / Cartas': 'Carta',
  };
}
