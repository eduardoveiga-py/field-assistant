import '../database/app_database.dart';

/// Escopo de alteração/exclusão para compromissos e saídas recorrentes.
enum RecurrenceEditScope {
  onlyThis,
  thisAndFuture,
  thisAndPrevious,
  allInSeries,
}

/// Regras centralizadas da Agenda do Ministério:
/// - Eventos oficiais multi-dia (Visita do Viajante, Assembleia, Congresso, Celebração)
/// - Filtro rigoroso de Horas Programadas (nunca somar reuniões congregacionais,
///   eventos oficiais, itens pessoais ou sub-atividades encaixadas em duplicidade)
/// - Blocos de horário de campo/revisitas e resolução de séries recorrentes.
class MinistrySchedulePolicy {
  MinistrySchedulePolicy._();

  static const String categoryOfficialBanner = 'official_banner';
  static const String categoryMinistryBlock = 'ministry_block';
  static const String categoryRevisitaSlot = 'revisita_slot';
  static const String categoryStudySlot = 'study_slot';
  static const String categoryActivitySlot = 'activity_slot';
  static const String categoryCongregationMeeting = 'congregation_meeting';
  static const String categoryNonMinistry = 'non_ministry';

  /// Retorna true para eventos teocráticos especiais multi-dia ou feriados oficiais
  /// que devem ser exibidos como faixa superior sem bloquear agendamentos no dia.
  static bool isOfficialBanner(AppointmentEntry appt) {
    if (appt.blockCategory == categoryOfficialBanner) return true;
    final t = appt.title.toLowerCase();
    return t.startsWith('[evento teocrático]') ||
        t.startsWith('[evento teocratico]') ||
        t.startsWith('[evento]') ||
        t.contains('visita do viajante') ||
        t.contains('visita do superintendente') ||
        t.contains('assembleia de circuito') ||
        t.contains('congresso regional') ||
        t.contains('celebração da morte') ||
        t.contains('celebracao da morte');
  }

  /// Indica se um compromisso é apenas informativo/não-bloqueante para o motor
  /// de disponibilidade (eventos oficiais em faixa, cancelados, concluídos).
  static bool isNonBlockingForAvailability(AppointmentEntry appt) {
    if (appt.deletedAt != null) return true;
    if (isOfficialBanner(appt)) return true;
    final status = appt.status.toLowerCase();
    return status == 'cancelado' ||
        status == 'nao_realizado' ||
        status == 'reagendado' ||
        status == 'realizado' ||
        status == 'concluido' ||
        status == 'concluído';
  }

  /// Verifica se [appt] incide no dia civil [day] (suporta faixas multi-dia).
  static bool spansDay(AppointmentEntry appt, DateTime day) {
    if (appt.deletedAt != null) return false;
    final d = DateTime(day.year, day.month, day.day);
    final startLocal = appt.startTime.toLocal();
    final endLocal = appt.endTime.toLocal();
    final startDay = DateTime(
      startLocal.year,
      startLocal.month,
      startLocal.day,
    );

    if (isOfficialBanner(appt) ||
        endLocal.difference(startLocal).inHours >= 18) {
      var effectiveEnd = endLocal;
      if (effectiveEnd.hour == 0 &&
          effectiveEnd.minute == 0 &&
          effectiveEnd.isAfter(startDay)) {
        effectiveEnd = effectiveEnd.subtract(const Duration(minutes: 1));
      }
      final endDay = DateTime(
        effectiveEnd.year,
        effectiveEnd.month,
        effectiveEnd.day,
      );
      return !d.isBefore(startDay) && !d.isAfter(endDay);
    }

    return startDay == d;
  }

  /// Fonte única de verdade para somar Horas Programadas do Ministério.
  /// Exclui expressamente:
  /// - Tarefas, projetos e eventos de calendários externos;
  /// - Eventos oficiais ([Evento Teocrático], Visita do Viajante, Assembleia, Congresso, Celebração);
  /// - Reuniões congregacionais (Meio de Semana, Fim de Semana, etc.);
  /// - Compromissos pessoais, viagens, folgas, ausências e outros não-ministeriais;
  /// - Atividades encaixadas dentro de um bloco pai (`parentBlockId != null`), evitando soma dupla.
  static bool countsTowardScheduledHours(AppointmentEntry appt) {
    if (appt.deletedAt != null) return false;
    if (appt.id.startsWith('task:') ||
        appt.id.startsWith('project:') ||
        appt.id.startsWith('external-calendar:')) {
      return false;
    }

    final status = appt.status.toLowerCase();
    if (status == 'cancelado' ||
        status == 'nao_realizado' ||
        status == 'reagendado') {
      return false;
    }

    if (appt.parentBlockId != null && appt.parentBlockId!.trim().isNotEmpty) {
      return false;
    }

    if (isOfficialBanner(appt)) return false;

    final cat = appt.blockCategory;
    if (cat == categoryCongregationMeeting || cat == categoryNonMinistry) {
      return false;
    }

    final titleLower = appt.title.toLowerCase();
    final notesLower = (appt.locationNotes ?? '').toLowerCase();

    if (notesLower.contains('tipo:nao_ministerio') ||
        notesLower.contains('tipo:reuniao')) {
      return false;
    }

    // Reuniões congregacionais não contam como horas de serviço de campo.
    final looksLikeMeeting =
        titleLower.contains('reunião') ||
        titleLower.contains('reuniao') ||
        titleLower.contains('reuniões') ||
        titleLower.contains('reunioes') ||
        titleLower.contains('meio de semana') ||
        titleLower.contains('fim de semana') ||
        titleLower.contains('vida e ministério') ||
        titleLower.contains('vida e ministerio') ||
        titleLower.contains('congregacional') ||
        titleLower.contains('sentinela') ||
        titleLower.contains('[reunião]') ||
        titleLower.contains('[reuniao]') ||
        titleLower.contains('celebração') ||
        titleLower.contains('celebracao') ||
        titleLower.contains('assembleia') ||
        titleLower.contains('congresso');
    final isExplicitFieldOrStudy =
        titleLower.contains('saída de campo') ||
        titleLower.contains('saida de campo') ||
        titleLower.contains('estudo') ||
        titleLower.contains('revisita') ||
        cat == categoryMinistryBlock ||
        cat == categoryRevisitaSlot ||
        cat == categoryStudySlot ||
        cat == categoryActivitySlot;
    if (looksLikeMeeting && !isExplicitFieldOrStudy) {
      return false;
    }

    if (titleLower.contains('ausência') ||
        titleLower.contains('ausencia') ||
        titleLower.contains('folga') ||
        titleLower.contains('viagem') ||
        titleLower.contains('pessoal') ||
        titleLower.contains('[ausência]') ||
        titleLower.contains('[folga]') ||
        titleLower.contains('[viagem]') ||
        titleLower.contains('[pessoal]') ||
        titleLower.contains('[outro]') ||
        titleLower.contains('médico') ||
        titleLower.contains('medico') ||
        titleLower.contains('dentista') ||
        titleLower.contains('feriado')) {
      return false;
    }

    return true;
  }

  /// Soma minutos e horas programadas válidas dentro do intervalo [periodStart]..[periodEnd].
  static ({int totalMinutes, int count}) summarizeScheduledHours(
    Iterable<AppointmentEntry> appointments, {
    DateTime? periodStart,
    DateTime? periodEnd,
  }) {
    var totalMinutes = 0;
    var count = 0;
    for (final a in appointments) {
      if (!countsTowardScheduledHours(a)) continue;
      if (periodStart != null &&
          a.startTime.isBefore(
            periodStart.subtract(const Duration(seconds: 1)),
          )) {
        continue;
      }
      if (periodEnd != null &&
          a.startTime.isAfter(periodEnd.add(const Duration(seconds: 1)))) {
        continue;
      }
      final rawDur = a.durationMinutes > 0
          ? a.durationMinutes
          : a.endTime.difference(a.startTime).inMinutes;
      final dur = rawDur > 0 ? rawDur : 30;
      totalMinutes += dur;
      count++;
    }
    return (totalMinutes: totalMinutes, count: count);
  }

  /// Indica se um compromisso pode atuar como Bloco/Turno para encaixar pessoas e atividades.
  static bool canHoldFittedActivities(AppointmentEntry appt) {
    if (appt.deletedAt != null) return false;
    if (appt.id.startsWith('task:') ||
        appt.id.startsWith('project:') ||
        appt.id.startsWith('external-calendar:')) {
      return false;
    }
    if (appt.parentBlockId != null && appt.parentBlockId!.trim().isNotEmpty) {
      return false;
    }
    if (isOfficialBanner(appt)) return false;
    if (!countsTowardScheduledHours(appt)) return false;
    if (appt.blockCategory == categoryMinistryBlock) return true;
    final t = appt.title.toLowerCase();
    return t.contains('saída de campo') ||
        t.contains('saida de campo') ||
        t.contains('horário de revisitas') ||
        t.contains('horario de revisitas') ||
        t.contains('bloco') ||
        t.contains('serviço de campo') ||
        t.contains('servico de campo') ||
        t.contains('testemunho');
  }

  /// Lista as atividades/pessoas já encaixadas dentro de [block].
  static List<AppointmentEntry> childrenOfBlock(
    AppointmentEntry block,
    Iterable<AppointmentEntry> allAppointments,
  ) {
    return allAppointments
        .where(
          (a) =>
              a.deletedAt == null &&
              a.status != 'cancelado' &&
              a.parentBlockId == block.id,
        )
        .toList()
      ..sort((a, b) => a.startTime.compareTo(b.startTime));
  }

  /// Calcula ocupação e próximo horário livre dentro de um bloco de horas.
  static ({
    int totalMinutes,
    int usedMinutes,
    int remainingMinutes,
    DateTime nextAvailableStart,
  })
  blockCapacity(
    AppointmentEntry block,
    Iterable<AppointmentEntry> allAppointments,
  ) {
    final totalDur = block.durationMinutes > 0
        ? block.durationMinutes
        : block.endTime.difference(block.startTime).inMinutes.clamp(30, 1440);
    final children = childrenOfBlock(block, allAppointments);
    var used = 0;
    for (final c in children) {
      used += c.durationMinutes > 0
          ? c.durationMinutes
          : c.endTime.difference(c.startTime).inMinutes;
    }
    final remaining = (totalDur - used).clamp(0, totalDur);

    var cursor = block.startTime;
    for (final c in children) {
      if (c.endTime.isAfter(cursor) && c.startTime.isBefore(block.endTime)) {
        cursor = c.endTime;
      }
    }
    if (cursor.isAfter(block.endTime)) {
      cursor = block.startTime;
    }
    return (
      totalMinutes: totalDur,
      usedMinutes: used,
      remainingMinutes: remaining,
      nextAvailableStart: cursor,
    );
  }

  /// Encontra os compromissos irmãos de uma série recorrente (por [recurrenceSeriesId]
  /// explícito ou fallback seguro para registros legados idênticos em dias diferentes).
  static List<AppointmentEntry> findSeriesSiblings(
    List<AppointmentEntry> allAppointments,
    AppointmentEntry anchor,
  ) {
    final sid = anchor.recurrenceSeriesId?.trim();
    if (sid != null && sid.isNotEmpty) {
      return allAppointments
          .where((a) => a.deletedAt == null && a.recurrenceSeriesId == sid)
          .toList()
        ..sort((a, b) => a.startTime.compareTo(b.startTime));
    }

    // Fallback para saídas/compromissos recorrentes criados antes da v11
    final anchorTitle = anchor.title.trim().toLowerCase();
    return allAppointments.where((a) {
      if (a.deletedAt != null) return false;
      if (a.title.trim().toLowerCase() != anchorTitle) return false;
      if (a.startTime.hour != anchor.startTime.hour ||
          a.startTime.minute != anchor.startTime.minute ||
          a.durationMinutes != anchor.durationMinutes) {
        return false;
      }
      final dayDiff = a.startTime.difference(anchor.startTime).inDays.abs();
      return dayDiff <= 370;
    }).toList()..sort((a, b) => a.startTime.compareTo(b.startTime));
  }

  /// Filtra os alvos da série conforme o escopo escolhido (apenas este dia,
  /// retroativo pra trás, pra frente ou todos).
  static List<AppointmentEntry> filterByScope(
    List<AppointmentEntry> seriesSiblings,
    AppointmentEntry anchor,
    RecurrenceEditScope scope,
  ) {
    switch (scope) {
      case RecurrenceEditScope.onlyThis:
        return [anchor];
      case RecurrenceEditScope.thisAndFuture:
        return seriesSiblings
            .where((a) => !a.startTime.isBefore(anchor.startTime))
            .toList();
      case RecurrenceEditScope.thisAndPrevious:
        return seriesSiblings
            .where((a) => !a.startTime.isAfter(anchor.startTime))
            .toList();
      case RecurrenceEditScope.allInSeries:
        return List<AppointmentEntry>.from(seriesSiblings);
    }
  }
}
