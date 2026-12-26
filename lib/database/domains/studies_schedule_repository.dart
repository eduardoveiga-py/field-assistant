part of '../repository.dart';

mixin _StudiesScheduleRepository on _AppRepositoryBase {
  // --------------------------------------------------------------------------
  // MÓDULO: ESTUDOS BÍBLICOS, PARTICIPANTES E SESSÕES
  // --------------------------------------------------------------------------
  Stream<List<BibleStudyEntry>> watchAllStudies() {
    return (db.select(db.bibleStudies)
          ..where((tbl) => tbl.deletedAt.isNull())
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.startedAt, mode: OrderingMode.desc),
          ]))
        .watch();
  }

  @override
  Future<List<BibleStudyEntry>> getAllStudies() {
    return (db.select(
      db.bibleStudies,
    )..where((tbl) => tbl.deletedAt.isNull())).get();
  }

  Future<BibleStudyEntry?> getStudyById(
    String id, {
    bool includeDeleted = false,
  }) {
    final query = db.select(db.bibleStudies)..where((tbl) => tbl.id.equals(id));
    if (!includeDeleted) {
      query.where((tbl) => tbl.deletedAt.isNull());
    }
    return query.getSingleOrNull();
  }

  Future<BibleStudyEntry?> getPrimaryStudyForPerson(String personId) async {
    final participants =
        await (db.select(db.studyParticipants)..where(
              (tbl) => tbl.personId.equals(personId) & tbl.deletedAt.isNull(),
            ))
            .get();
    if (participants.isEmpty) return null;
    final primary =
        participants.where((p) => p.isPrimary).firstOrNull ??
        participants.first;
    return (db.select(db.bibleStudies)..where(
          (tbl) => tbl.id.equals(primary.studyId) & tbl.deletedAt.isNull(),
        ))
        .getSingleOrNull();
  }

  Future<BibleStudyEntry> createStudy({
    String? id,
    required String title,
    String ownerId = 'local_user',
    DateTime? startedAt,
    String status = 'ativo',
    required String publicationId,
    String language = 'pt',
    int? currentLesson,
    int? currentParagraph,
    String? manualReference,
    String frequency = 'semanal',
    String? learningGoals,
    String? pendingDoubts,
    String? nextTopic,
    String? pauseOrCloseReason,
    DateTime? lastSessionAt,
    DateTime? nextPlannedAt,
    required List<String> participantPersonIds,
    String? primaryParticipantId,
  }) async {
    final studyId = id ?? _uuid.v4();
    final now = DateTime.now();

    final entry = BibleStudyEntry(
      id: studyId,
      title: title.trim(),
      ownerId: ownerId,
      startedAt: startedAt ?? now,
      status: status,
      publicationId: publicationId,
      language: language,
      currentLesson: currentLesson,
      currentParagraph: currentParagraph,
      manualReference: manualReference,
      frequency: frequency,
      learningGoals: learningGoals,
      pendingDoubts: pendingDoubts,
      nextTopic: nextTopic,
      pauseOrCloseReason: pauseOrCloseReason,
      lastSessionAt: lastSessionAt,
      nextPlannedAt: nextPlannedAt,
      createdAt: now,
      updatedAt: now,
      deletedAt: null,
      revision: 1,
    );

    await db.transaction(() async {
      await db.into(db.bibleStudies).insert(entry);

      // Adiciona participantes associados (M:N)
      for (final personId in participantPersonIds) {
        final partId = _uuid.v4();
        final isPrimary =
            (personId == primaryParticipantId) ||
            (primaryParticipantId == null &&
                personId == participantPersonIds.first);

        final partEntry = StudyParticipantEntry(
          id: partId,
          studyId: studyId,
          personId: personId,
          isPrimary: isPrimary,
          createdAt: now,
          updatedAt: now,
          deletedAt: null,
          revision: 1,
        );
        await db.into(db.studyParticipants).insert(partEntry);
        await _recordSyncOperation(
          entityType: 'study_participants',
          entityId: partId,
          operation: 'INSERT',
          payload: partEntry.toJson(),
        );
      }

      await _recordSyncOperation(
        entityType: 'bible_studies',
        entityId: studyId,
        operation: 'INSERT',
        payload: entry.toJson(),
      );
    });

    return entry;
  }

  Future<void> updateStudy(BibleStudyEntry study) async {
    final existing = await getStudyById(study.id);
    final now = DateTime.now();
    final updated = study.copyWith(
      updatedAt: now,
      revision: study.revision + 1,
    );
    await db.transaction(() async {
      await db.update(db.bibleStudies).replace(updated);
      await _recordSyncOperation(
        entityType: 'bible_studies',
        entityId: updated.id,
        operation: 'UPDATE',
        payload: updated.toJson(),
        baseData: existing?.toJson(),
      );
    });
  }

  Future<void> deleteStudy(String id) async {
    final study = await getStudyById(id);
    if (study == null) return;
    final now = DateTime.now();
    final updated = study.copyWith(
      deletedAt: Value(now),
      updatedAt: now,
      revision: study.revision + 1,
    );
    await db.transaction(() async {
      await db.update(db.bibleStudies).replace(updated);
      await _recordSyncOperation(
        entityType: 'bible_studies',
        entityId: id,
        operation: 'DELETE',
        payload: updated.toJson(),
        baseData: study.toJson(),
      );

      final participants = await (db.select(
        db.studyParticipants,
      )..where((t) => t.studyId.equals(id) & t.deletedAt.isNull())).get();
      for (final p in participants) {
        final updatedP = p.copyWith(
          deletedAt: Value(now),
          updatedAt: now,
          revision: p.revision + 1,
        );
        await db.update(db.studyParticipants).replace(updatedP);
        await _recordSyncOperation(
          entityType: 'study_participants',
          entityId: p.id,
          operation: 'DELETE',
          payload: updatedP.toJson(),
          baseData: p.toJson(),
        );
      }

      final sessions = await (db.select(
        db.studySessions,
      )..where((t) => t.studyId.equals(id) & t.deletedAt.isNull())).get();
      for (final s in sessions) {
        final updatedS = s.copyWith(
          deletedAt: Value(now),
          updatedAt: now,
          revision: s.revision + 1,
        );
        await db.update(db.studySessions).replace(updatedS);
        await _recordSyncOperation(
          entityType: 'study_sessions',
          entityId: s.id,
          operation: 'DELETE',
          payload: updatedS.toJson(),
          baseData: s.toJson(),
        );
      }
    });
  }

  Future<List<StudyParticipantEntry>> getParticipantsForStudy(String studyId) {
    return (db.select(
          db.studyParticipants,
        )..where((tbl) => tbl.studyId.equals(studyId) & tbl.deletedAt.isNull()))
        .get();
  }

  Future<StudySessionEntry> createStudySession({
    String? id,
    required String studyId,
    required DateTime dateTime,
    String? publicationCode,
    int? lessonCovered,
    String? paragraphsCovered,
    String? sessionNotes,
    String? pendingQuestions,
    String? nextStep,
    String status = 'realizada',
    List<String> participantIds = const [],
  }) async {
    final sessionId = id ?? _uuid.v4();
    final now = DateTime.now();

    final entry = StudySessionEntry(
      id: sessionId,
      studyId: studyId,
      dateTimeField: dateTime,
      publicationCode: publicationCode,
      lessonCovered: lessonCovered,
      paragraphsCovered: paragraphsCovered,
      sessionNotes: sessionNotes,
      pendingQuestions: pendingQuestions,
      nextStep: nextStep,
      status: status,
      participantIds: jsonEncode(participantIds),
      createdAt: now,
      updatedAt: now,
      deletedAt: null,
      revision: 1,
    );

    await db.transaction(() async {
      await db.into(db.studySessions).insert(entry);

      if (status == 'realizada') {
        final study = await getStudyById(studyId);
        if (study != null) {
          final parsedPara = paragraphsCovered != null
              ? (int.tryParse(paragraphsCovered) ??
                    int.tryParse(
                      paragraphsCovered.split(RegExp(r'[-–,]')).last.trim(),
                    ))
              : null;
          final updatedStudy = study.copyWith(
            lastSessionAt: Value(dateTime),
            currentLesson: lessonCovered != null
                ? Value(lessonCovered)
                : study.currentLesson != null
                ? Value(study.currentLesson)
                : const Value.absent(),
            currentParagraph: parsedPara != null
                ? Value(parsedPara)
                : study.currentParagraph != null
                ? Value(study.currentParagraph)
                : const Value.absent(),
            nextTopic: nextStep != null
                ? Value(nextStep)
                : study.nextTopic != null
                ? Value(study.nextTopic)
                : const Value.absent(),
            updatedAt: now,
            revision: study.revision + 1,
          );
          await db.update(db.bibleStudies).replace(updatedStudy);

          await _recordSyncOperation(
            entityType: 'bible_studies',
            entityId: study.id,
            operation: 'UPDATE',
            payload: updatedStudy.toJson(),
            baseData: study.toJson(),
          );
        }
      }

      await _recordSyncOperation(
        entityType: 'study_sessions',
        entityId: sessionId,
        operation: 'INSERT',
        payload: entry.toJson(),
      );
    });

    return entry;
  }

  Stream<List<StudySessionEntry>> watchSessionsForStudy(String studyId) {
    return (db.select(db.studySessions)
          ..where((tbl) => tbl.studyId.equals(studyId) & tbl.deletedAt.isNull())
          ..orderBy([
            (t) => OrderingTerm(
              expression: t.dateTimeField,
              mode: OrderingMode.desc,
            ),
          ]))
        .watch();
  }

  Future<List<StudySessionEntry>> getAllSessions() {
    return (db.select(
      db.studySessions,
    )..where((tbl) => tbl.deletedAt.isNull())).get();
  }

  Future<void> updateStudySession(StudySessionEntry session) async {
    final existing = await (db.select(
      db.studySessions,
    )..where((tbl) => tbl.id.equals(session.id))).getSingleOrNull();
    final now = DateTime.now();
    final updated = session.copyWith(
      updatedAt: now,
      revision: session.revision + 1,
    );
    await db.transaction(() async {
      await db.update(db.studySessions).replace(updated);
      await _recordSyncOperation(
        entityType: 'study_sessions',
        entityId: updated.id,
        operation: 'UPDATE',
        payload: updated.toJson(),
        baseData: existing?.toJson(),
      );
    });
  }

  Future<void> deleteStudySession(String id) async {
    final session = await (db.select(
      db.studySessions,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
    if (session == null) return;
    final now = DateTime.now();
    final updated = session.copyWith(
      deletedAt: Value(now),
      updatedAt: now,
      revision: session.revision + 1,
    );
    await db.transaction(() async {
      await db.update(db.studySessions).replace(updated);
      await _recordSyncOperation(
        entityType: 'study_sessions',
        entityId: id,
        operation: 'DELETE',
        payload: updated.toJson(),
        baseData: session.toJson(),
      );
    });
  }

  // --------------------------------------------------------------------------
  // MÓDULO: AGENDAMENTOS E COMPROMISSOS
  // --------------------------------------------------------------------------
  Stream<List<AppointmentEntry>> watchAppointments() {
    return (db.select(db.appointments)
          ..where((tbl) => tbl.deletedAt.isNull())
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.startTime, mode: OrderingMode.asc),
          ]))
        .watch();
  }

  Future<List<AppointmentEntry>> getAllAppointments() {
    return (db.select(db.appointments)
          ..where((tbl) => tbl.deletedAt.isNull())
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.startTime, mode: OrderingMode.asc),
          ]))
        .get();
  }

  Future<AppointmentEntry?> getAppointmentById(String id) {
    return (db.select(
      db.appointments,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
  }

  Future<AppointmentEntry> createAppointment({
    String? id,
    String? personId,
    String? studyId,
    required String title,
    required DateTime startTime,
    required DateTime endTime,
    int durationMinutes = 30,
    String status = 'planejado',
    String? previousAppointmentId,
    String? locationNotes,
    int? reminderMinutesBefore = 60,
    int? secondReminderMinutesBefore,
    bool isProvisional = false,
    String? recurrenceSeriesId,
    String? recurrenceRule,
    String? parentBlockId,
    String? blockCategory,
  }) async {
    final apptId = id ?? _uuid.v4();
    final now = DateTime.now();

    final entry = AppointmentEntry(
      id: apptId,
      personId: personId,
      studyId: studyId,
      title: title,
      startTime: startTime,
      endTime: endTime,
      durationMinutes: durationMinutes,
      status: status,
      previousAppointmentId: previousAppointmentId,
      locationNotes: locationNotes,
      reminderMinutesBefore: reminderMinutesBefore,
      secondReminderMinutesBefore: secondReminderMinutesBefore,
      isProvisional: isProvisional,
      recurrenceSeriesId: recurrenceSeriesId,
      recurrenceRule: recurrenceRule,
      parentBlockId: parentBlockId,
      blockCategory: blockCategory,
      createdAt: now,
      updatedAt: now,
      deletedAt: null,
      revision: 1,
    );

    await db.transaction(() async {
      await db.into(db.appointments).insert(entry);
      await _recordSyncOperation(
        entityType: 'appointments',
        entityId: apptId,
        operation: 'INSERT',
        payload: entry.toJson(),
      );
    });

    return entry;
  }

  Future<void> updateAppointment(AppointmentEntry appointment) async {
    final existing = await (db.select(
      db.appointments,
    )..where((tbl) => tbl.id.equals(appointment.id))).getSingleOrNull();
    final now = DateTime.now();
    final updated = appointment.copyWith(
      updatedAt: now,
      revision: appointment.revision + 1,
    );

    await db.transaction(() async {
      await db.update(db.appointments).replace(updated);

      // Atualiza Outbox: marca vínculos existentes como pendentes de envio aos calendários externos
      await (db.update(db.calendarEventLinks)..where(
            (tbl) =>
                tbl.appointmentId.equals(updated.id) & tbl.deletedAt.isNull(),
          ))
          .write(
            CalendarEventLinksCompanion(
              syncStatus: const Value('pending_upload'),
              updatedAt: Value(now),
            ),
          );

      await _recordSyncOperation(
        entityType: 'appointments',
        entityId: updated.id,
        operation: 'UPDATE',
        payload: updated.toJson(),
        baseData: existing?.toJson(),
      );
    });
  }

  /// Reagenda um compromisso preservando o histórico do anterior e associando o novo (Seção 5.4)
  Future<AppointmentEntry> rescheduleAppointment({
    required AppointmentEntry oldAppointment,
    required DateTime newStartTime,
    required DateTime newEndTime,
    int? durationMinutes,
    String? locationNotes,
  }) async {
    final now = DateTime.now();
    final newId = _uuid.v4();
    final dur = durationMinutes ?? oldAppointment.durationMinutes;

    final updatedOld = oldAppointment.copyWith(
      status: 'reagendado',
      updatedAt: now,
      revision: oldAppointment.revision + 1,
    );

    final newAppt = AppointmentEntry(
      id: newId,
      personId: oldAppointment.personId,
      studyId: oldAppointment.studyId,
      title: oldAppointment.title,
      startTime: newStartTime,
      endTime: newEndTime,
      durationMinutes: dur,
      status: 'confirmado',
      previousAppointmentId: oldAppointment.id,
      locationNotes: locationNotes ?? oldAppointment.locationNotes,
      reminderMinutesBefore: oldAppointment.reminderMinutesBefore,
      secondReminderMinutesBefore: oldAppointment.secondReminderMinutesBefore,
      isProvisional: false,
      recurrenceSeriesId: oldAppointment.recurrenceSeriesId,
      recurrenceRule: oldAppointment.recurrenceRule,
      parentBlockId: oldAppointment.parentBlockId,
      blockCategory: oldAppointment.blockCategory,
      createdAt: now,
      updatedAt: now,
      deletedAt: null,
      revision: 1,
    );

    await db.transaction(() async {
      await db.update(db.appointments).replace(updatedOld);
      await db.into(db.appointments).insert(newAppt);

      // Marca vínculos do compromisso antigo para atualização externa
      await (db.update(db.calendarEventLinks)..where(
            (tbl) =>
                tbl.appointmentId.equals(oldAppointment.id) &
                tbl.deletedAt.isNull(),
          ))
          .write(
            CalendarEventLinksCompanion(
              syncStatus: const Value('pending_upload'),
              updatedAt: Value(now),
            ),
          );

      await _recordSyncOperation(
        entityType: 'appointments',
        entityId: oldAppointment.id,
        operation: 'UPDATE',
        payload: updatedOld.toJson(),
        baseData: oldAppointment.toJson(),
      );

      await _recordSyncOperation(
        entityType: 'appointments',
        entityId: newId,
        operation: 'INSERT',
        payload: newAppt.toJson(),
      );
    });

    return newAppt;
  }

  Future<void> deleteAppointment(String id) async {
    final appt = await (db.select(
      db.appointments,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
    if (appt == null) return;
    final now = DateTime.now();
    final updated = appt.copyWith(
      deletedAt: Value(now),
      updatedAt: now,
      revision: appt.revision + 1,
    );
    await db.transaction(() async {
      await db.update(db.appointments).replace(updated);

      // Marca vínculos externos com pending_upload e soft delete para propagação da remoção
      await (db.update(db.calendarEventLinks)..where(
            (tbl) => tbl.appointmentId.equals(id) & tbl.deletedAt.isNull(),
          ))
          .write(
            CalendarEventLinksCompanion(
              syncStatus: const Value('pending_upload'),
              deletedAt: Value(now),
              updatedAt: Value(now),
            ),
          );

      await _recordSyncOperation(
        entityType: 'appointments',
        entityId: id,
        operation: 'DELETE',
        payload: updated.toJson(),
        baseData: appt.toJson(),
      );
    });
  }

  /// Atualiza em lote uma ou mais ocorrências de uma série/saída recorrente.
  Future<int> updateAppointmentSeries(
    List<AppointmentEntry> targets, {
    String? title,
    Duration? timeOfDayShift,
    int? durationMinutes,
    String? locationNotes,
    bool updateLocationNotes = false,
    String? blockCategory,
  }) async {
    if (targets.isEmpty) return 0;
    final now = DateTime.now();
    var count = 0;

    await db.transaction(() async {
      for (final target in targets) {
        final existing = await (db.select(
          db.appointments,
        )..where((tbl) => tbl.id.equals(target.id))).getSingleOrNull();
        if (existing == null || existing.deletedAt != null) continue;

        final nextStart = timeOfDayShift != null
            ? existing.startTime.add(timeOfDayShift)
            : existing.startTime;
        final nextDur = durationMinutes ?? existing.durationMinutes;
        final nextEnd = nextStart.add(Duration(minutes: nextDur));

        final updated = existing.copyWith(
          title: title ?? existing.title,
          startTime: nextStart,
          endTime: nextEnd,
          durationMinutes: nextDur,
          locationNotes: updateLocationNotes
              ? Value(locationNotes)
              : Value(existing.locationNotes),
          blockCategory: blockCategory != null
              ? Value(blockCategory)
              : Value(existing.blockCategory),
          updatedAt: now,
          revision: existing.revision + 1,
        );

        await db.update(db.appointments).replace(updated);
        await (db.update(db.calendarEventLinks)..where(
              (tbl) =>
                  tbl.appointmentId.equals(updated.id) & tbl.deletedAt.isNull(),
            ))
            .write(
              CalendarEventLinksCompanion(
                syncStatus: const Value('pending_upload'),
                updatedAt: Value(now),
              ),
            );
        await _recordSyncOperation(
          entityType: 'appointments',
          entityId: updated.id,
          operation: 'UPDATE',
          payload: updated.toJson(),
          baseData: existing.toJson(),
        );
        count++;
      }
    });
    return count;
  }

  /// Exclui em lote uma ou mais ocorrências (e eventuais sub-atividades encaixadas nelas).
  Future<int> deleteAppointmentSeries(List<AppointmentEntry> targets) async {
    if (targets.isEmpty) return 0;
    var count = 0;
    for (final target in targets) {
      final children =
          await (db.select(db.appointments)..where(
                (tbl) =>
                    tbl.parentBlockId.equals(target.id) &
                    tbl.deletedAt.isNull(),
              ))
              .get();
      for (final child in children) {
        await deleteAppointment(child.id);
      }
      await deleteAppointment(target.id);
      count++;
    }
    return count;
  }

  // --------------------------------------------------------------------------
  // MÓDULO: ATIVIDADES PESSOAIS
  // --------------------------------------------------------------------------
  Stream<List<ActivityRecordEntry>> watchActivities() {
    return (db.select(db.activityRecords)
          ..where((tbl) => tbl.deletedAt.isNull())
          ..orderBy([
            (t) => OrderingTerm(expression: t.date, mode: OrderingMode.desc),
          ]))
        .watch();
  }

  Future<List<ActivityRecordEntry>> getAllActivities() {
    return (db.select(db.activityRecords)
          ..where((tbl) => tbl.deletedAt.isNull())
          ..orderBy([
            (t) => OrderingTerm(expression: t.date, mode: OrderingMode.desc),
          ]))
        .get();
  }

  Future<ActivityRecordEntry> createActivityRecord({
    String? id,
    required DateTime date,
    required int durationSeconds,
    required String modality,
    String? notes,
  }) async {
    final activityId = id ?? _uuid.v4();
    final now = DateTime.now();

    final entry = ActivityRecordEntry(
      id: activityId,
      date: date,
      durationSeconds: durationSeconds,
      modality: modality,
      notes: notes,
      createdAt: now,
      updatedAt: now,
      deletedAt: null,
      revision: 1,
    );

    await db.transaction(() async {
      await db.into(db.activityRecords).insert(entry);
      await _recordSyncOperation(
        entityType: 'activity_records',
        entityId: activityId,
        operation: 'INSERT',
        payload: entry.toJson(),
      );
    });

    return entry;
  }

  Future<void> updateActivityRecord(ActivityRecordEntry activity) async {
    final existing = await (db.select(
      db.activityRecords,
    )..where((tbl) => tbl.id.equals(activity.id))).getSingleOrNull();
    final now = DateTime.now();
    final updated = activity.copyWith(
      updatedAt: now,
      revision: activity.revision + 1,
    );
    await db.transaction(() async {
      await db.update(db.activityRecords).replace(updated);
      await _recordSyncOperation(
        entityType: 'activity_records',
        entityId: updated.id,
        operation: 'UPDATE',
        payload: updated.toJson(),
        baseData: existing?.toJson(),
      );
    });
  }

  Future<void> deleteActivityRecord(String id) async {
    final act = await (db.select(
      db.activityRecords,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
    if (act == null) return;
    final now = DateTime.now();
    final updated = act.copyWith(
      deletedAt: Value(now),
      updatedAt: now,
      revision: act.revision + 1,
    );
    await db.transaction(() async {
      await db.update(db.activityRecords).replace(updated);
      await _recordSyncOperation(
        entityType: 'activity_records',
        entityId: id,
        operation: 'DELETE',
        payload: updated.toJson(),
        baseData: act.toJson(),
      );
    });
  }
}
