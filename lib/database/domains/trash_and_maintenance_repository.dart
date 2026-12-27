part of '../repository.dart';

mixin _TrashAndMaintenanceRepository on _AppRepositoryBase {
  // --------------------------------------------------------------------------
  // MÓDULO: RECUPERAÇÃO DE EXCLUSÕES (LIXEIRA) - SEÇÃO 8.4
  // --------------------------------------------------------------------------
  Future<List<Map<String, dynamic>>> getDeletedItems() async {
    final List<Map<String, dynamic>> result = [];
    final people = await (db.select(
      db.people,
    )..where((tbl) => tbl.deletedAt.isNotNull())).get();
    for (final p in people) {
      result.add({
        'type': 'people',
        'id': p.id,
        'title': p.name,
        'subtitle': 'Contato',
        'deletedAt': p.deletedAt,
      });
    }
    final visits = await (db.select(
      db.visits,
    )..where((tbl) => tbl.deletedAt.isNotNull())).get();
    for (final v in visits) {
      result.add({
        'type': 'visits',
        'id': v.id,
        'title': 'Visita (${v.contactType})',
        'subtitle': v.topicsDiscussed ?? 'Sem assunto',
        'deletedAt': v.deletedAt,
      });
    }
    final studies = await (db.select(
      db.bibleStudies,
    )..where((tbl) => tbl.deletedAt.isNotNull())).get();
    for (final s in studies) {
      result.add({
        'type': 'bible_studies',
        'id': s.id,
        'title': s.title,
        'subtitle': 'Estudo Bíblico',
        'deletedAt': s.deletedAt,
      });
    }
    final appts = await (db.select(
      db.appointments,
    )..where((tbl) => tbl.deletedAt.isNotNull())).get();
    for (final a in appts) {
      result.add({
        'type': 'appointments',
        'id': a.id,
        'title': a.title,
        'subtitle': 'Compromisso',
        'deletedAt': a.deletedAt,
      });
    }
    final acts = await (db.select(
      db.activityRecords,
    )..where((tbl) => tbl.deletedAt.isNotNull())).get();
    for (final act in acts) {
      result.add({
        'type': 'activity_records',
        'id': act.id,
        'title': 'Atividade (${act.modality})',
        'subtitle': '${(act.durationSeconds / 60).round()} min',
        'deletedAt': act.deletedAt,
      });
    }
    final phoneContacts = await (db.select(
      db.phoneContacts,
    )..where((tbl) => tbl.deletedAt.isNotNull())).get();
    for (final pc in phoneContacts) {
      result.add({
        'type': 'phone_contacts',
        'id': pc.id,
        'title': pc.name,
        'subtitle': 'Contato Telefônico (${pc.phone})',
        'deletedAt': pc.deletedAt,
      });
    }
    result.sort(
      (a, b) =>
          (b['deletedAt'] as DateTime).compareTo(a['deletedAt'] as DateTime),
    );
    return result;
  }

  Future<void> restoreDeletedItem(String entityType, String id) async {
    final now = DateTime.now();
    await db.transaction(() async {
      Map<String, dynamic>? restoredJson;
      Map<String, dynamic>? baseJson;
      if (entityType == 'people') {
        final item = await (db.select(
          db.people,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        if (item != null) {
          baseJson = item.toJson();
          final updated = item.copyWith(
            deletedAt: const Value(null),
            updatedAt: now,
            revision: item.revision + 1,
          );
          await db.update(db.people).replace(updated);
          restoredJson = updated.toJson();
        }
      } else if (entityType == 'visits') {
        final item = await (db.select(
          db.visits,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        if (item != null) {
          baseJson = item.toJson();
          final updated = item.copyWith(
            deletedAt: const Value(null),
            updatedAt: now,
            revision: item.revision + 1,
          );
          await db.update(db.visits).replace(updated);
          restoredJson = updated.toJson();
        }
      } else if (entityType == 'bible_studies') {
        final item = await (db.select(
          db.bibleStudies,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        if (item != null) {
          baseJson = item.toJson();
          final updated = item.copyWith(
            deletedAt: const Value(null),
            updatedAt: now,
            revision: item.revision + 1,
          );
          await db.update(db.bibleStudies).replace(updated);
          restoredJson = updated.toJson();
        }
      } else if (entityType == 'appointments') {
        final item = await (db.select(
          db.appointments,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        if (item != null) {
          baseJson = item.toJson();
          final updated = item.copyWith(
            deletedAt: const Value(null),
            updatedAt: now,
            revision: item.revision + 1,
          );
          await db.update(db.appointments).replace(updated);
          restoredJson = updated.toJson();
        }
      } else if (entityType == 'activity_records') {
        final item = await (db.select(
          db.activityRecords,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        if (item != null) {
          baseJson = item.toJson();
          final updated = item.copyWith(
            deletedAt: const Value(null),
            updatedAt: now,
            revision: item.revision + 1,
          );
          await db.update(db.activityRecords).replace(updated);
          restoredJson = updated.toJson();
        }
      } else if (entityType == 'phone_contacts') {
        final item = await (db.select(
          db.phoneContacts,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        if (item != null) {
          baseJson = item.toJson();
          final updated = item.copyWith(
            deletedAt: const Value(null),
            updatedAt: now,
            revision: item.revision + 1,
          );
          await db.update(db.phoneContacts).replace(updated);
          restoredJson = updated.toJson();
        }
      }
      await _recordSyncOperation(
        entityType: entityType,
        entityId: id,
        operation: 'UPDATE',
        payload:
            restoredJson ??
            {
              'id': id,
              'deletedAt': null,
              'updatedAt': now.toUtc().toIso8601String(),
            },
        baseData: baseJson,
      );
    });
  }

  Future<void> permanentlyDeleteItem(String entityType, String id) async {
    await db.transaction(() async {
      if (entityType == 'people') {
        // Desvincula tarefas, artigos e notas sem apagá-los
        await (db.update(db.tasks)..where((t) => t.personId.equals(id))).write(
          const TasksCompanion(personId: Value(null)),
        );
        await (db.update(db.knowledgeNotes)
              ..where((t) => t.personId.equals(id)))
            .write(const KnowledgeNotesCompanion(personId: Value(null)));
        await (db.update(db.knowledgeQuestions)
              ..where((t) => t.personId.equals(id)))
            .write(const KnowledgeQuestionsCompanion(personId: Value(null)));
        await (db.update(db.knowledgeDocuments)
              ..where((t) => t.personId.equals(id)))
            .write(const KnowledgeDocumentsCompanion(personId: Value(null)));
        await (db.update(db.knowledgeResources)
              ..where((t) => t.personId.equals(id)))
            .write(const KnowledgeResourcesCompanion(personId: Value(null)));

        // Uma nota pode referenciar uma visita desta pessoa mesmo quando seu
        // personId é outro; remova-a antes da visita para respeitar a FK.
        final visits = await (db.select(
          db.visits,
        )..where((t) => t.personId.equals(id))).get();
        final visitIds = visits.map((v) => v.id).toList();
        final appointments = await (db.select(
          db.appointments,
        )..where((t) => t.personId.equals(id))).get();
        final appointmentIds = appointments.map((a) => a.id).toList();
        final now = DateTime.now();

        if (appointmentIds.isNotEmpty) {
          await (db.update(
            db.calendarEventLinks,
          )..where((t) => t.appointmentId.isIn(appointmentIds))).write(
            CalendarEventLinksCompanion(
              syncStatus: const Value('pending_upload'),
              deletedAt: Value(now),
              updatedAt: Value(now),
            ),
          );
        }

        await (db.delete(
          db.voiceNotes,
        )..where((t) => t.personId.equals(id) | t.visitId.isIn(visitIds))).go();
        await (db.update(
          db.phoneContacts,
        )..where((t) => t.convertedPersonId.equals(id))).write(
          const PhoneContactsCompanion(convertedPersonId: Value(null)),
        );
        await (db.delete(db.visits)..where((t) => t.personId.equals(id))).go();

        // Trata estudos: exclui estudos exclusivos; estudos compartilhados apenas perdem a participação
        final myParticipants = await (db.select(
          db.studyParticipants,
        )..where((t) => t.personId.equals(id))).get();

        for (final mp in myParticipants) {
          final allStudyParts =
              await (db.select(db.studyParticipants)..where(
                    (t) => t.studyId.equals(mp.studyId) & t.deletedAt.isNull(),
                  ))
                  .get();
          final otherParts = allStudyParts
              .where((p) => p.personId != id)
              .toList();
          if (otherParts.isEmpty) {
            final studyAppts = await (db.select(
              db.appointments,
            )..where((t) => t.studyId.equals(mp.studyId))).get();
            final studyApptIds = studyAppts.map((a) => a.id).toList();
            if (studyApptIds.isNotEmpty) {
              await LocalReminderService(db: db)
                  .cancelRemindersForAppointments(studyApptIds);
            }
            await (db.delete(
              db.studySessions,
            )..where((t) => t.studyId.equals(mp.studyId))).go();
            await (db.delete(
              db.appointments,
            )..where((t) => t.studyId.equals(mp.studyId))).go();
            await (db.delete(
              db.bibleStudies,
            )..where((t) => t.id.equals(mp.studyId))).go();
            await _recordSyncOperation(
              entityType: 'bible_studies',
              entityId: mp.studyId,
              operation: 'HARD_DELETE',
              payload: {'id': mp.studyId, 'hardDelete': true},
            );
          } else {
            // Estudo compartilhado com outros participantes:
            // Reatribui compromissos do estudo para o participante remanescente,
            // garantindo que o estudo e seus horários sejam preservados para os outros participantes
            final nextOwnerId = otherParts.first.personId;
            await (db.update(db.appointments)..where(
                  (t) => t.studyId.equals(mp.studyId) & t.personId.equals(id),
                ))
                .write(
                  AppointmentsCompanion(
                    personId: Value(nextOwnerId),
                    updatedAt: Value(now),
                  ),
                );
          }
        }

        await (db.delete(
          db.studyParticipants,
        )..where((t) => t.personId.equals(id))).go();

        // Cancela lembretes e remove compromissos exclusivos restantes da pessoa
        final remainingAppts = await (db.select(
          db.appointments,
        )..where((t) => t.personId.equals(id))).get();
        final remainingApptIds = remainingAppts.map((a) => a.id).toList();
        if (remainingApptIds.isNotEmpty) {
          await LocalReminderService(db: db)
              .cancelRemindersForAppointments(remainingApptIds);
        }
        await (db.delete(
          db.appointments,
        )..where((t) => t.personId.equals(id))).go();
        await (db.delete(db.familyTies)..where(
              (t) => t.personId.equals(id) | t.relatedPersonId.equals(id),
            ))
            .go();
        await (db.delete(
          db.personPhotos,
        )..where((t) => t.personId.equals(id))).go();
        await (db.delete(
          db.personPublications,
        )..where((t) => t.personId.equals(id))).go();
        await (db.delete(db.people)..where((t) => t.id.equals(id))).go();
      } else if (entityType == 'visits') {
        await (db.delete(
          db.voiceNotes,
        )..where((t) => t.visitId.equals(id))).go();
        await (db.delete(db.visits)..where((t) => t.id.equals(id))).go();
      } else if (entityType == 'bible_studies') {
        await (db.delete(
          db.voiceNotes,
        )..where((t) => t.studyId.equals(id))).go();
        await (db.delete(
          db.studyParticipants,
        )..where((t) => t.studyId.equals(id))).go();
        await (db.delete(
          db.studySessions,
        )..where((t) => t.studyId.equals(id))).go();
        final appointments = await (db.select(
          db.appointments,
        )..where((t) => t.studyId.equals(id))).get();
        final apptIds = appointments.map((a) => a.id).toList();
        if (apptIds.isNotEmpty) {
          final now = DateTime.now();
          await LocalReminderService(db: db)
              .cancelRemindersForAppointments(apptIds);
          await (db.update(
            db.calendarEventLinks,
          )..where((t) => t.appointmentId.isIn(apptIds))).write(
            CalendarEventLinksCompanion(
              syncStatus: const Value('pending_upload'),
              deletedAt: Value(now),
              updatedAt: Value(now),
            ),
          );
        }
        await (db.delete(
          db.appointments,
        )..where((t) => t.studyId.equals(id))).go();
        await (db.delete(db.bibleStudies)..where((t) => t.id.equals(id))).go();
      } else if (entityType == 'appointments') {
        final now = DateTime.now();
        await LocalReminderService(db: db).cancelRemindersForAppointment(id);
        await (db.update(
          db.calendarEventLinks,
        )..where((t) => t.appointmentId.equals(id))).write(
          CalendarEventLinksCompanion(
            syncStatus: const Value('pending_upload'),
            deletedAt: Value(now),
            updatedAt: Value(now),
          ),
        );
        await (db.delete(db.appointments)..where((t) => t.id.equals(id))).go();
      } else if (entityType == 'activity_records') {
        await (db.delete(
          db.activityRecords,
        )..where((t) => t.id.equals(id))).go();
      } else if (entityType == 'phone_contacts') {
        await (db.delete(db.phoneContacts)..where((t) => t.id.equals(id))).go();
      }
      await _recordSyncOperation(
        entityType: entityType,
        entityId: id,
        operation: 'HARD_DELETE',
        payload: {'id': id, 'hardDelete': true},
      );
    });
  }

  /// Limpa todos os dados locais do aplicativo (util para zerar banco de teste).
  Future<void> clearAllLocalData() async {
    await db.transaction(() async {
      // Remover dependências antes dos pais: SQLite aplica foreign_keys = ON.
      await db.delete(db.voiceNotes).go();
      await db.delete(db.studyParticipants).go();
      await db.delete(db.studySessions).go();
      await db.delete(db.calendarEventLinks).go();
      await db.delete(db.appointments).go();
      await db.delete(db.visits).go();
      await db.delete(db.phoneContacts).go();
      await db.delete(db.familyTies).go();
      await db.delete(db.personPhotos).go();
      await db.delete(db.personPublications).go();
      await db.delete(db.studentManualOrder).go();
      await db.delete(db.knowledgeResources).go();
      await db.delete(db.knowledgeDocuments).go();
      await db.delete(db.knowledgeQuestions).go();
      await db.delete(db.knowledgeNotes).go();
      await db.delete(db.tasks).go();
      await db.delete(db.projects).go();
      await db.delete(db.inboxEntries).go();
      await db.delete(db.bibleStudies).go();
      await db.delete(db.people).go();
      await db.delete(db.activityRecords).go();
      await db.delete(db.territoryLandmarks).go();
      await db.delete(db.ministryExperiences).go();
      await db.delete(db.researchArticles).go();
      await db.delete(db.researchTags).go();
      await db.delete(db.territorySectors).go();
      await db.delete(db.syncQueue).go();
      await db.delete(db.externalCalendarEvents).go();
      await db.delete(db.appLanguages).go();
      await db.delete(db.appKvStore).go();
      await db.delete(db.emailRemoteActions).go();
      await db.delete(db.syncedKvEntries).go();
      await db.delete(db.ticunaWords).go();
      await db.delete(db.ticunaPhrases).go();
      await db.delete(db.ticunaTags).go();
    });
  }

  // --------------------------------------------------------------------------
  // MÓDULO: IDIOMAS (FASE 2 / REGRA 11)
  // --------------------------------------------------------------------------
  Future<List<AppLanguageEntry>> getAllLanguages() {
    return (db.select(db.appLanguages)
          ..where((tbl) => tbl.deletedAt.isNull())
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.isDefault, mode: OrderingMode.desc),
            (t) => OrderingTerm(expression: t.name, mode: OrderingMode.asc),
          ]))
        .get();
  }

  Stream<List<AppLanguageEntry>> watchAllLanguages() {
    return (db.select(db.appLanguages)
          ..where((tbl) => tbl.deletedAt.isNull())
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.isDefault, mode: OrderingMode.desc),
            (t) => OrderingTerm(expression: t.name, mode: OrderingMode.asc),
          ]))
        .watch();
  }

  Future<AppLanguageEntry?> getLanguageById(String id) {
    return (db.select(db.appLanguages)
          ..where((tbl) => tbl.id.equals(id) & tbl.deletedAt.isNull()))
        .getSingleOrNull();
  }

  Future<void> createLanguage({
    required String id,
    required String name,
    required String code,
    required String symbol,
    String? diacritics,
    bool isDefault = false,
  }) async {
    final now = DateTime.now();
    final entry = AppLanguageEntry(
      id: id,
      name: name,
      code: code,
      symbol: symbol,
      diacritics: diacritics ?? '[]',
      isDefault: isDefault,
      createdAt: now,
      updatedAt: now,
      deletedAt: null,
      revision: 1,
    );
    await db.transaction(() async {
      await db.into(db.appLanguages).insertOnConflictUpdate(entry);
      await _recordSyncOperation(
        entityType: 'app_languages',
        entityId: id,
        operation: 'INSERT',
        payload: entry.toJson(),
      );
    });
  }

  Future<void> createLanguageCompanion(AppLanguagesCompanion companion) async {
    await db.transaction(() async {
      await db.into(db.appLanguages).insertOnConflictUpdate(companion);
      final id = companion.id.present ? companion.id.value : '';
      if (id.isNotEmpty) {
        final inserted = await (db.select(
          db.appLanguages,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        if (inserted != null) {
          await _recordSyncOperation(
            entityType: 'app_languages',
            entityId: id,
            operation: 'INSERT',
            payload: inserted.toJson(),
          );
        }
      }
    });
  }

  Future<void> deleteLanguage(String id) async {
    final existing = await (db.select(
      db.appLanguages,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
    if (existing == null) return;
    final now = DateTime.now();
    final updated = existing.copyWith(
      deletedAt: Value(now),
      updatedAt: now,
      revision: existing.revision + 1,
    );
    await db.transaction(() async {
      await db.update(db.appLanguages).replace(updated);
      await _recordSyncOperation(
        entityType: 'app_languages',
        entityId: id,
        operation: 'DELETE',
        payload: updated.toJson(),
        baseData: existing.toJson(),
      );
    });
  }
}
