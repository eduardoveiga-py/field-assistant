part of '../repository.dart';

mixin _PeopleVisitsRepository on _AppRepositoryBase {
  // --------------------------------------------------------------------------
  // MÓDULO: PESSOAS
  // --------------------------------------------------------------------------
  Stream<List<PersonEntry>> watchAllPeople() {
    return (db.select(db.people)
          ..where((tbl) => tbl.deletedAt.isNull())
          ..orderBy([
            (t) => OrderingTerm(expression: t.name, mode: OrderingMode.asc),
          ]))
        .watch();
  }

  Future<List<PersonEntry>> getAllPeople() {
    return (db.select(db.people)
          ..where((tbl) => tbl.deletedAt.isNull())
          ..orderBy([
            (t) => OrderingTerm(expression: t.name, mode: OrderingMode.asc),
          ]))
        .get();
  }

  Future<PersonEntry?> getPersonById(String id, {bool includeDeleted = false}) {
    final query = db.select(db.people)..where((tbl) => tbl.id.equals(id));
    if (!includeDeleted) {
      query.where((tbl) => tbl.deletedAt.isNull());
    }
    return query.getSingleOrNull();
  }

  Future<List<PersonEntry>> searchPeople(String query) async {
    final lower = query.trim().toLowerCase();
    if (lower.isEmpty) return getAllPeople();

    // Caminho SQL indexado (A7) para queries ASCII: evita carregar estudos e fazer O(P*S) em memória.
    if (!RegExp(r'[^\x00-\x7F]').hasMatch(lower)) {
      final like = '%$lower%';
      return db
          .customSelect(
            '''
        SELECT p.* FROM people p
        WHERE p.deleted_at IS NULL AND (
          lower(p.name) LIKE ?1 OR
          lower(coalesce(p.phone, '')) LIKE ?1 OR
          lower(coalesce(p.address, '')) LIKE ?1 OR
          lower(coalesce(p.general_notes, '')) LIKE ?1 OR
          lower(coalesce(p.next_action_note, '')) LIKE ?1 OR
          lower(coalesce(p.contact_restrictions, '')) LIKE ?1 OR
          lower(p.tags) LIKE ?1 OR
          lower(coalesce(p.preferred_schedule, '')) LIKE ?1 OR
          EXISTS (
            SELECT 1 FROM study_participants sp
            JOIN bible_studies bs ON bs.id = sp.study_id AND bs.deleted_at IS NULL
            WHERE sp.person_id = p.id AND sp.deleted_at IS NULL AND (
              lower(bs.title) LIKE ?1 OR
              lower(bs.publication_id) LIKE ?1
            )
          )
        )
        ORDER BY p.name COLLATE NOCASE ASC
        ''',
            variables: [Variable.withString(like)],
            readsFrom: {db.people, db.studyParticipants, db.bibleStudies},
          )
          .asyncMap(db.people.mapFromRow)
          .get();
    }

    // Fallback com suporte completo a diacríticos/acentos em O(P + S)
    final all = await getAllPeople();
    final studies = await getAllStudies();
    final participants = await (db.select(
      db.studyParticipants,
    )..where((tbl) => tbl.deletedAt.isNull())).get();

    final studiesById = {for (final s in studies) s.id: s};
    final Map<String, List<BibleStudyEntry>> personStudies = {};
    for (final p in participants) {
      final study = studiesById[p.studyId];
      if (study != null) {
        personStudies.putIfAbsent(p.personId, () => []).add(study);
      }
    }

    return all.where((p) {
      final name = p.name.toLowerCase();
      final phone = (p.phone ?? '').toLowerCase();
      final address = (p.address ?? '').toLowerCase();
      final notes = (p.generalNotes ?? '').toLowerCase();
      final nextAction = (p.nextActionNote ?? '').toLowerCase();
      final restrictions = (p.contactRestrictions ?? '').toLowerCase();
      final tags = p.tags.toLowerCase();
      final schedule = (p.preferredSchedule ?? '').toLowerCase();

      final matchesDirect =
          name.contains(lower) ||
          phone.contains(lower) ||
          address.contains(lower) ||
          notes.contains(lower) ||
          nextAction.contains(lower) ||
          restrictions.contains(lower) ||
          tags.contains(lower) ||
          schedule.contains(lower);

      if (matchesDirect) return true;

      final linked = personStudies[p.id] ?? [];
      for (final s in linked) {
        if (s.title.toLowerCase().contains(lower) ||
            s.publicationId.toLowerCase().contains(lower) ||
            (s.currentLesson != null &&
                'lição ${s.currentLesson}'.contains(lower)) ||
            (s.currentParagraph != null &&
                'parágrafo ${s.currentParagraph}'.contains(lower))) {
          return true;
        }
      }

      return false;
    }).toList();
  }

  Future<PersonEntry> createPerson({
    String? id,
    required String name,
    String? phone,
    String? address,
    double? latitude,
    double? longitude,
    DateTime? firstContactAt,
    String status = 'interessado',
    String? preferredSchedule,
    String? generalNotes,
    String? contactRestrictions,
    List<String> tags = const [],
    DateTime? lastContactAt,
    DateTime? nextActionAt,
    String? nextActionNote,
  }) async {
    final personId = id ?? _uuid.v4();
    final now = DateTime.now();

    final normalizedTags = TagNormalizer.normalizeList(tags);

    final entry = PersonEntry(
      id: personId,
      name: name.trim(),
      phone: phone?.trim(),
      address: address?.trim(),
      latitude: latitude,
      longitude: longitude,
      firstContactAt: firstContactAt ?? now,
      status: status,
      preferredSchedule: preferredSchedule,
      generalNotes: generalNotes,
      contactRestrictions: contactRestrictions,
      tags: jsonEncode(normalizedTags),
      lastContactAt: lastContactAt,
      nextActionAt: nextActionAt,
      nextActionNote: nextActionNote,
      createdAt: now,
      updatedAt: now,
      deletedAt: null,
      revision: 1,
    );

    await db.transaction(() async {
      await db.into(db.people).insert(entry);
      await _recordSyncOperation(
        entityType: 'people',
        entityId: personId,
        operation: 'INSERT',
        payload: entry.toJson(),
      );
    });

    return entry;
  }

  Future<void> updatePerson(PersonEntry person) async {
    final existing = await getPersonById(person.id);
    final now = DateTime.now();
    var normalizedTagsJson = person.tags;
    try {
      final decoded = jsonDecode(person.tags);
      if (decoded is List) {
        normalizedTagsJson = jsonEncode(
          TagNormalizer.normalizeList(decoded.map((e) => e.toString())),
        );
      }
    } catch (e, st) {
      AppLogger.debug(
        'Falha ao normalizar tags JSON ao atualizar pessoa (${person.id})',
        e,
        st,
      );
    }
    final updated = person.copyWith(
      tags: normalizedTagsJson,
      updatedAt: now,
      revision: person.revision + 1,
    );

    await db.transaction(() async {
      await db.update(db.people).replace(updated);
      await _recordSyncOperation(
        entityType: 'people',
        entityId: updated.id,
        operation: 'UPDATE',
        payload: updated.toJson(),
        baseData: existing?.toJson(),
      );
    });
  }

  /// Salva geocodificação apenas se o endereço ainda for o mesmo e ninguém
  /// tiver definido coordenadas enquanto a consulta estava em andamento.
  Future<bool> applyGeocodedCoordinates({
    required String personId,
    required String expectedAddress,
    required double latitude,
    required double longitude,
  }) async {
    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude.abs() > 90 ||
        longitude.abs() > 180 ||
        (latitude == 0 && longitude == 0)) {
      return false;
    }
    return db.transaction(() async {
      final current = await getPersonById(personId);
      if (current == null ||
          current.deletedAt != null ||
          current.address != expectedAddress ||
          (current.latitude != null &&
              current.longitude != null &&
              (current.latitude != 0 || current.longitude != 0))) {
        return false;
      }
      final updated = current.copyWith(
        latitude: Value(latitude),
        longitude: Value(longitude),
        updatedAt: DateTime.now(),
        revision: current.revision + 1,
      );
      await db.update(db.people).replace(updated);
      await _recordSyncOperation(
        entityType: 'people',
        entityId: personId,
        operation: 'UPDATE',
        payload: updated.toJson(),
        baseData: current.toJson(),
      );
      return true;
    });
  }

  Future<void> deletePerson(String id) async {
    final person = await getPersonById(id);
    if (person == null) return;
    final now = DateTime.now();
    final updated = person.copyWith(
      deletedAt: Value(now),
      updatedAt: now,
      revision: person.revision + 1,
    );

    await db.transaction(() async {
      await db.update(db.people).replace(updated);
      await _recordSyncOperation(
        entityType: 'people',
        entityId: id,
        operation: 'DELETE',
        payload: updated.toJson(),
        baseData: person.toJson(),
      );

      final participants = await (db.select(
        db.studyParticipants,
      )..where((t) => t.personId.equals(id) & t.deletedAt.isNull())).get();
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
    });
  }

  // --------------------------------------------------------------------------
  // MÓDULO: REVISITAS E HISTÓRICO DE ENCONTROS
  // --------------------------------------------------------------------------
  Stream<List<VisitEntry>> watchVisitsForPerson(String personId) {
    return (db.select(db.visits)
          ..where(
            (tbl) => tbl.personId.equals(personId) & tbl.deletedAt.isNull(),
          )
          ..orderBy([
            (t) => OrderingTerm(
              expression: t.dateTimeField,
              mode: OrderingMode.desc,
            ),
          ]))
        .watch();
  }

  Future<List<VisitEntry>> getVisitsForPerson(String personId) {
    return (db.select(db.visits)
          ..where(
            (tbl) => tbl.personId.equals(personId) & tbl.deletedAt.isNull(),
          )
          ..orderBy([
            (t) => OrderingTerm(
              expression: t.dateTimeField,
              mode: OrderingMode.desc,
            ),
          ]))
        .get();
  }

  Future<List<VisitEntry>> getAllVisits() {
    return (db.select(db.visits)..where((tbl) => tbl.deletedAt.isNull())).get();
  }

  Future<VisitEntry?> getVisitById(String id) {
    return (db.select(db.visits)
          ..where((tbl) => tbl.id.equals(id) & tbl.deletedAt.isNull()))
        .getSingleOrNull();
  }

  Future<VisitEntry> createVisit({
    String? id,
    required String personId,
    required DateTime dateTime,
    required String contactType,
    required String result,
    String? notes,
    String? topicsDiscussed,
    String? scriptureOrPub,
    String? expressedQuestion,
    String? nextStep,
    DateTime? suggestedReturnDate,
    String? appointmentId,
  }) async {
    final visitId = id ?? _uuid.v4();
    final now = DateTime.now();

    final entry = VisitEntry(
      id: visitId,
      personId: personId,
      dateTimeField: dateTime,
      contactType: contactType,
      result: result,
      notes: notes,
      topicsDiscussed: topicsDiscussed,
      scriptureOrPub: scriptureOrPub,
      expressedQuestion: expressedQuestion,
      nextStep: nextStep,
      suggestedReturnDate: suggestedReturnDate,
      appointmentId: appointmentId,
      createdAt: now,
      updatedAt: now,
      deletedAt: null,
      revision: 1,
    );

    await db.transaction(() async {
      await db.into(db.visits).insert(entry);

      // Atualiza metadados da pessoa sem apagar históricos prévios
      final person = await getPersonById(personId);
      if (person != null) {
        final updatePersonData = person.copyWith(
          lastContactAt: Value(dateTime),
          nextActionAt: suggestedReturnDate != null
              ? Value(suggestedReturnDate)
              : person.nextActionAt != null
              ? Value(person.nextActionAt)
              : const Value.absent(),
          nextActionNote: nextStep != null
              ? Value(nextStep)
              : person.nextActionNote != null
              ? Value(person.nextActionNote)
              : const Value.absent(),
          updatedAt: now,
          revision: person.revision + 1,
        );
        await db.update(db.people).replace(updatePersonData);
        await _recordSyncOperation(
          entityType: 'people',
          entityId: person.id,
          operation: 'UPDATE',
          payload: updatePersonData.toJson(),
          baseData: person.toJson(),
        );
      }

      await _recordSyncOperation(
        entityType: 'visits',
        entityId: visitId,
        operation: 'INSERT',
        payload: entry.toJson(),
      );
    });

    return entry;
  }

  Future<void> updateVisit(VisitEntry visit) async {
    final existing = await (db.select(
      db.visits,
    )..where((tbl) => tbl.id.equals(visit.id))).getSingleOrNull();
    final now = DateTime.now();
    final updated = visit.copyWith(
      updatedAt: now,
      revision: visit.revision + 1,
    );
    await db.transaction(() async {
      await db.update(db.visits).replace(updated);
      await _recordSyncOperation(
        entityType: 'visits',
        entityId: updated.id,
        operation: 'UPDATE',
        payload: updated.toJson(),
        baseData: existing?.toJson(),
      );
    });
  }

  Future<void> deleteVisit(String id) async {
    final visit = await (db.select(
      db.visits,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
    if (visit == null) return;
    final now = DateTime.now();
    final updated = visit.copyWith(
      deletedAt: Value(now),
      updatedAt: now,
      revision: visit.revision + 1,
    );
    await db.transaction(() async {
      await db.update(db.visits).replace(updated);
      await _recordSyncOperation(
        entityType: 'visits',
        entityId: id,
        operation: 'DELETE',
        payload: updated.toJson(),
        baseData: visit.toJson(),
      );
    });
  }
}
