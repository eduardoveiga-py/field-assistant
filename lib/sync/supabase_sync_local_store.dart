part of 'supabase_sync_service.dart';

mixin _SupabaseSyncLocalStore on _SupabaseSyncServiceBase {
  @override
  Future<void> _insertLocalEntry(String table, Map<String, dynamic> raw) async {
    final map = SupabaseSyncPayloadCodec.prepareEntryMap(table, raw);
    switch (table) {
      case 'people':
        await db.into(db.people).insert(PersonEntry.fromJson(map));
        break;
      case 'visits':
        await db.into(db.visits).insert(VisitEntry.fromJson(map));
        break;
      case 'bible_studies':
        await db.into(db.bibleStudies).insert(BibleStudyEntry.fromJson(map));
        break;
      case 'study_participants':
        await db
            .into(db.studyParticipants)
            .insert(StudyParticipantEntry.fromJson(map));
        break;
      case 'study_sessions':
        await db.into(db.studySessions).insert(StudySessionEntry.fromJson(map));
        break;
      case 'appointments':
        await db.into(db.appointments).insert(AppointmentEntry.fromJson(map));
        break;
      case 'activity_records':
        await db
            .into(db.activityRecords)
            .insert(ActivityRecordEntry.fromJson(map));
        break;
      case 'voice_notes':
        await db.into(db.voiceNotes).insert(VoiceNoteEntry.fromJson(map));
        break;
      case 'phone_contacts':
        await db.into(db.phoneContacts).insert(PhoneContactEntry.fromJson(map));
        break;
      case 'territory_landmarks':
        await db
            .into(db.territoryLandmarks)
            .insert(TerritoryLandmarkEntry.fromJson(map));
        break;
      case 'family_ties':
        await db.into(db.familyTies).insert(FamilyTieEntry.fromJson(map));
        break;
      case 'ministry_experiences':
        await db
            .into(db.ministryExperiences)
            .insert(MinistryExperienceEntry.fromJson(map));
        break;
      case 'person_photos':
        await db.into(db.personPhotos).insert(PersonPhotoEntry.fromJson(map));
        break;
      case 'person_publications':
        await db
            .into(db.personPublications)
            .insert(PersonPublicationEntry.fromJson(map));
        break;
      case 'research_articles':
        await db
            .into(db.researchArticles)
            .insert(ResearchArticleEntry.fromJson(map));
        break;
      case 'research_tags':
        await db.into(db.researchTags).insert(ResearchTagEntry.fromJson(map));
        break;
      case 'territory_sectors':
        await db
            .into(db.territorySectors)
            .insert(TerritorySectorEntry.fromJson(map));
        break;
      case 'inbox_entries':
        await db.into(db.inboxEntries).insert(InboxEntry.fromJson(map));
        break;
      case 'email_accounts':
        await db
            .into(db.emailAccounts)
            .insert(EmailAccountDbEntry.fromJson(map));
        break;
      case 'knowledge_areas':
        await db
            .into(db.knowledgeAreas)
            .insert(KnowledgeAreaEntry.fromJson(map));
        break;
      case 'knowledge_links':
        await db
            .into(db.knowledgeLinks)
            .insert(KnowledgeLinkEntry.fromJson(map));
        break;
      case 'projects':
        await db.into(db.projects).insert(ProjectEntry.fromJson(map));
        break;
      case 'tasks':
        await db.into(db.tasks).insert(TaskEntry.fromJson(map));
        break;
      case 'knowledge_notes':
        await db
            .into(db.knowledgeNotes)
            .insert(KnowledgeNoteEntry.fromJson(map));
        break;
      case 'knowledge_questions':
        await db
            .into(db.knowledgeQuestions)
            .insert(KnowledgeQuestionEntry.fromJson(map));
        break;
      case 'knowledge_documents':
        await db
            .into(db.knowledgeDocuments)
            .insert(KnowledgeDocumentEntry.fromJson(map));
        break;
      case 'knowledge_resources':
        await db
            .into(db.knowledgeResources)
            .insert(KnowledgeResourceEntry.fromJson(map));
        break;
      case 'ticuna_words':
        await db.customInsert(
          'INSERT OR REPLACE INTO ticuna_words (id, word, translation, phonetics, grammatical_class, example_sentence, example_translation, notes, tags, is_favorite, review_level, review_count, last_reviewed_at, audio_path, audio_duration_seconds, language_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          variables: [
            drift.Variable.withString(map['id']?.toString() ?? ''),
            drift.Variable.withString(map['word']?.toString() ?? ''),
            drift.Variable.withString(map['translation']?.toString() ?? ''),
            drift.Variable.withString(map['phonetics']?.toString() ?? ''),
            drift.Variable.withString(
              map['grammatical_class']?.toString() ??
                  map['grammaticalClass']?.toString() ??
                  '',
            ),
            drift.Variable.withString(
              map['example_sentence']?.toString() ??
                  map['exampleSentence']?.toString() ??
                  '',
            ),
            drift.Variable.withString(
              map['example_translation']?.toString() ??
                  map['exampleTranslation']?.toString() ??
                  '',
            ),
            drift.Variable.withString(map['notes']?.toString() ?? ''),
            drift.Variable.withString(
              map['tags'] is List
                  ? jsonEncode(map['tags'])
                  : (map['tags']?.toString() ?? '[]'),
            ),
            drift.Variable.withInt(
              (map['is_favorite'] == 1 ||
                      map['is_favorite'] == true ||
                      map['isFavorite'] == 1 ||
                      map['isFavorite'] == true)
                  ? 1
                  : 0,
            ),
            drift.Variable.withInt(
              (map['review_level'] as num?)?.toInt() ??
                  (map['reviewLevel'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withInt(
              (map['review_count'] as num?)?.toInt() ??
                  (map['reviewCount'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withString(
              map['last_reviewed_at']?.toString() ??
                  map['lastReviewedAt']?.toString() ??
                  '',
            ),
            drift.Variable.withString(
              map['audio_path']?.toString() ??
                  map['audioPath']?.toString() ??
                  '',
            ),
            drift.Variable.withInt(
              (map['audio_duration_seconds'] as num?)?.toInt() ??
                  (map['audioDurationSeconds'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withString(
              map['language_id']?.toString() ??
                  map['languageId']?.toString() ??
                  'tca',
            ),
            drift.Variable.withString(
              SupabaseSyncPayloadCodec.isoString(
                    map['created_at'] ?? map['createdAt'],
                  ) ??
                  DateTime.now().toIso8601String(),
            ),
            drift.Variable.withString(
              SupabaseSyncPayloadCodec.isoString(
                    map['updated_at'] ?? map['updatedAt'],
                  ) ??
                  DateTime.now().toIso8601String(),
            ),
          ],
        );
        break;
      case 'ticuna_phrases':
        await db.customInsert(
          'INSERT OR REPLACE INTO ticuna_phrases (id, phrase, translation, category, phonetics, notes, tags, is_favorite, audio_path, audio_duration_seconds, language_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          variables: [
            drift.Variable.withString(map['id']?.toString() ?? ''),
            drift.Variable.withString(map['phrase']?.toString() ?? ''),
            drift.Variable.withString(map['translation']?.toString() ?? ''),
            drift.Variable.withString(map['category']?.toString() ?? ''),
            drift.Variable.withString(map['phonetics']?.toString() ?? ''),
            drift.Variable.withString(map['notes']?.toString() ?? ''),
            drift.Variable.withString(
              map['tags'] is List
                  ? jsonEncode(map['tags'])
                  : (map['tags']?.toString() ?? '[]'),
            ),
            drift.Variable.withInt(
              (map['is_favorite'] == 1 ||
                      map['is_favorite'] == true ||
                      map['isFavorite'] == 1 ||
                      map['isFavorite'] == true)
                  ? 1
                  : 0,
            ),
            drift.Variable.withString(
              map['audio_path']?.toString() ??
                  map['audioPath']?.toString() ??
                  '',
            ),
            drift.Variable.withInt(
              (map['audio_duration_seconds'] as num?)?.toInt() ??
                  (map['audioDurationSeconds'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withString(
              map['language_id']?.toString() ??
                  map['languageId']?.toString() ??
                  'tca',
            ),
            drift.Variable.withString(
              SupabaseSyncPayloadCodec.isoString(
                    map['created_at'] ?? map['createdAt'],
                  ) ??
                  DateTime.now().toIso8601String(),
            ),
            drift.Variable.withString(
              SupabaseSyncPayloadCodec.isoString(
                    map['updated_at'] ?? map['updatedAt'],
                  ) ??
                  DateTime.now().toIso8601String(),
            ),
          ],
        );
        break;
      default:
        await _upsertAdditionalSyncTable(table, map);
        break;
    }
  }

  Future<void> _upsertAdditionalSyncTable(
    String table,
    Map<String, dynamic> map,
  ) async {
    switch (table) {
      case 'app_languages':
        await db
            .into(db.appLanguages)
            .insertOnConflictUpdate(AppLanguageEntry.fromJson(map));
        break;
      case 'ticuna_tags':
        final tagEntry = TicunaTagDbEntry.fromJson(map);
        await db.customUpdate(
          'DELETE FROM ticuna_tags WHERE name = ? AND id != ?',
          variables: [
            drift.Variable.withString(tagEntry.name),
            drift.Variable.withString(tagEntry.id),
          ],
        );
        await db.into(db.ticunaTags).insertOnConflictUpdate(tagEntry);
        break;
      case 'student_manual_order':
        await db
            .into(db.studentManualOrder)
            .insertOnConflictUpdate(StudentManualOrderEntry.fromJson(map));
        break;
      case 'external_calendar_events':
        await db
            .into(db.externalCalendarEvents)
            .insertOnConflictUpdate(ExternalCalendarEventEntry.fromJson(map));
        break;
      case 'calendar_event_links':
        await db
            .into(db.calendarEventLinks)
            .insertOnConflictUpdate(CalendarEventLinkEntry.fromJson(map));
        break;
      case 'email_remote_actions':
        await db
            .into(db.emailRemoteActions)
            .insertOnConflictUpdate(EmailRemoteActionEntry.fromJson(map));
        break;
      case 'synced_kv_entries':
        final kv = SyncedKvEntry.fromJson(map);
        await SyncedKvBridge.applyRemoteEntry(
          db,
          key: kv.id,
          remoteValueJson: kv.valueJson,
          remoteUpdatedAt: kv.updatedAt,
          remoteDeletedAt: kv.deletedAt,
          remoteRevision: kv.revision,
        );
        break;
    }
  }

  @override
  Future<void> _updateLocalEntry(String table, Map<String, dynamic> raw) async {
    final map = SupabaseSyncPayloadCodec.prepareEntryMap(table, raw);
    switch (table) {
      case 'people':
        await db.update(db.people).replace(PersonEntry.fromJson(map));
        break;
      case 'visits':
        await db.update(db.visits).replace(VisitEntry.fromJson(map));
        break;
      case 'bible_studies':
        await db.update(db.bibleStudies).replace(BibleStudyEntry.fromJson(map));
        break;
      case 'study_participants':
        await db
            .update(db.studyParticipants)
            .replace(StudyParticipantEntry.fromJson(map));
        break;
      case 'study_sessions':
        await db
            .update(db.studySessions)
            .replace(StudySessionEntry.fromJson(map));
        break;
      case 'appointments':
        await db
            .update(db.appointments)
            .replace(AppointmentEntry.fromJson(map));
        break;
      case 'activity_records':
        await db
            .update(db.activityRecords)
            .replace(ActivityRecordEntry.fromJson(map));
        break;
      case 'voice_notes':
        await db.update(db.voiceNotes).replace(VoiceNoteEntry.fromJson(map));
        break;
      case 'phone_contacts':
        await db
            .update(db.phoneContacts)
            .replace(PhoneContactEntry.fromJson(map));
        break;
      case 'territory_landmarks':
        await db
            .update(db.territoryLandmarks)
            .replace(TerritoryLandmarkEntry.fromJson(map));
        break;
      case 'family_ties':
        await db.update(db.familyTies).replace(FamilyTieEntry.fromJson(map));
        break;
      case 'ministry_experiences':
        await db
            .update(db.ministryExperiences)
            .replace(MinistryExperienceEntry.fromJson(map));
        break;
      case 'person_photos':
        await db
            .update(db.personPhotos)
            .replace(PersonPhotoEntry.fromJson(map));
        break;
      case 'person_publications':
        await db
            .update(db.personPublications)
            .replace(PersonPublicationEntry.fromJson(map));
        break;
      case 'research_articles':
        await db
            .update(db.researchArticles)
            .replace(ResearchArticleEntry.fromJson(map));
        break;
      case 'research_tags':
        await db
            .update(db.researchTags)
            .replace(ResearchTagEntry.fromJson(map));
        break;
      case 'territory_sectors':
        await db
            .update(db.territorySectors)
            .replace(TerritorySectorEntry.fromJson(map));
        break;
      case 'inbox_entries':
        await db.update(db.inboxEntries).replace(InboxEntry.fromJson(map));
        break;
      case 'email_accounts':
        await db
            .update(db.emailAccounts)
            .replace(EmailAccountDbEntry.fromJson(map));
        break;
      case 'knowledge_areas':
        await db
            .update(db.knowledgeAreas)
            .replace(KnowledgeAreaEntry.fromJson(map));
        break;
      case 'knowledge_links':
        await db
            .update(db.knowledgeLinks)
            .replace(KnowledgeLinkEntry.fromJson(map));
        break;
      case 'projects':
        await db.update(db.projects).replace(ProjectEntry.fromJson(map));
        break;
      case 'tasks':
        await db.update(db.tasks).replace(TaskEntry.fromJson(map));
        break;
      case 'knowledge_notes':
        await db
            .update(db.knowledgeNotes)
            .replace(KnowledgeNoteEntry.fromJson(map));
        break;
      case 'knowledge_questions':
        await db
            .update(db.knowledgeQuestions)
            .replace(KnowledgeQuestionEntry.fromJson(map));
        break;
      case 'knowledge_documents':
        await db
            .update(db.knowledgeDocuments)
            .replace(KnowledgeDocumentEntry.fromJson(map));
        break;
      case 'knowledge_resources':
        await db
            .update(db.knowledgeResources)
            .replace(KnowledgeResourceEntry.fromJson(map));
        break;
      case 'ticuna_words':
        await db.customInsert(
          'INSERT OR REPLACE INTO ticuna_words (id, word, translation, phonetics, grammatical_class, example_sentence, example_translation, notes, tags, is_favorite, review_level, review_count, last_reviewed_at, audio_path, audio_duration_seconds, language_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          variables: [
            drift.Variable.withString(map['id']?.toString() ?? ''),
            drift.Variable.withString(map['word']?.toString() ?? ''),
            drift.Variable.withString(map['translation']?.toString() ?? ''),
            drift.Variable.withString(map['phonetics']?.toString() ?? ''),
            drift.Variable.withString(
              map['grammatical_class']?.toString() ??
                  map['grammaticalClass']?.toString() ??
                  '',
            ),
            drift.Variable.withString(
              map['example_sentence']?.toString() ??
                  map['exampleSentence']?.toString() ??
                  '',
            ),
            drift.Variable.withString(
              map['example_translation']?.toString() ??
                  map['exampleTranslation']?.toString() ??
                  '',
            ),
            drift.Variable.withString(map['notes']?.toString() ?? ''),
            drift.Variable.withString(
              map['tags'] is List
                  ? jsonEncode(map['tags'])
                  : (map['tags']?.toString() ?? '[]'),
            ),
            drift.Variable.withInt(
              (map['is_favorite'] == 1 ||
                      map['is_favorite'] == true ||
                      map['isFavorite'] == 1 ||
                      map['isFavorite'] == true)
                  ? 1
                  : 0,
            ),
            drift.Variable.withInt(
              (map['review_level'] as num?)?.toInt() ??
                  (map['reviewLevel'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withInt(
              (map['review_count'] as num?)?.toInt() ??
                  (map['reviewCount'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withString(
              map['last_reviewed_at']?.toString() ??
                  map['lastReviewedAt']?.toString() ??
                  '',
            ),
            drift.Variable.withString(
              map['audio_path']?.toString() ??
                  map['audioPath']?.toString() ??
                  '',
            ),
            drift.Variable.withInt(
              (map['audio_duration_seconds'] as num?)?.toInt() ??
                  (map['audioDurationSeconds'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withString(
              map['language_id']?.toString() ??
                  map['languageId']?.toString() ??
                  'tca',
            ),
            drift.Variable.withString(
              SupabaseSyncPayloadCodec.isoString(
                    map['created_at'] ?? map['createdAt'],
                  ) ??
                  DateTime.now().toIso8601String(),
            ),
            drift.Variable.withString(
              SupabaseSyncPayloadCodec.isoString(
                    map['updated_at'] ?? map['updatedAt'],
                  ) ??
                  DateTime.now().toIso8601String(),
            ),
          ],
        );
        break;
      case 'ticuna_phrases':
        await db.customInsert(
          'INSERT OR REPLACE INTO ticuna_phrases (id, phrase, translation, category, phonetics, notes, tags, is_favorite, audio_path, audio_duration_seconds, language_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          variables: [
            drift.Variable.withString(map['id']?.toString() ?? ''),
            drift.Variable.withString(map['phrase']?.toString() ?? ''),
            drift.Variable.withString(map['translation']?.toString() ?? ''),
            drift.Variable.withString(map['category']?.toString() ?? ''),
            drift.Variable.withString(map['phonetics']?.toString() ?? ''),
            drift.Variable.withString(map['notes']?.toString() ?? ''),
            drift.Variable.withString(
              map['tags'] is List
                  ? jsonEncode(map['tags'])
                  : (map['tags']?.toString() ?? '[]'),
            ),
            drift.Variable.withInt(
              (map['is_favorite'] == 1 ||
                      map['is_favorite'] == true ||
                      map['isFavorite'] == 1 ||
                      map['isFavorite'] == true)
                  ? 1
                  : 0,
            ),
            drift.Variable.withString(
              map['audio_path']?.toString() ??
                  map['audioPath']?.toString() ??
                  '',
            ),
            drift.Variable.withInt(
              (map['audio_duration_seconds'] as num?)?.toInt() ??
                  (map['audioDurationSeconds'] as num?)?.toInt() ??
                  0,
            ),
            drift.Variable.withString(
              map['language_id']?.toString() ??
                  map['languageId']?.toString() ??
                  'tca',
            ),
            drift.Variable.withString(
              SupabaseSyncPayloadCodec.isoString(
                    map['created_at'] ?? map['createdAt'],
                  ) ??
                  DateTime.now().toIso8601String(),
            ),
            drift.Variable.withString(
              SupabaseSyncPayloadCodec.isoString(
                    map['updated_at'] ?? map['updatedAt'],
                  ) ??
                  DateTime.now().toIso8601String(),
            ),
          ],
        );
        break;
      default:
        await _upsertAdditionalSyncTable(table, map);
        break;
    }
  }

  @override
  Future<void> _softDeleteLocalEntry(
    String table,
    String id,
    dynamic deletedAtVal,
  ) async {
    final deletedAt = SyncTimestamp.parse(deletedAtVal) ?? DateTime.now();
    switch (table) {
      case 'people':
        await (db.update(db.people)..where((t) => t.id.equals(id))).write(
          PeopleCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'visits':
        await (db.update(db.visits)..where((t) => t.id.equals(id))).write(
          VisitsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'bible_studies':
        await (db.update(db.bibleStudies)..where((t) => t.id.equals(id))).write(
          BibleStudiesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'study_participants':
        await (db.update(
          db.studyParticipants,
        )..where((t) => t.id.equals(id))).write(
          StudyParticipantsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'study_sessions':
        await (db.update(db.studySessions)..where((t) => t.id.equals(id)))
            .write(StudySessionsCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'appointments':
        await (db.update(db.appointments)..where((t) => t.id.equals(id))).write(
          AppointmentsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'activity_records':
        await (db.update(db.activityRecords)..where((t) => t.id.equals(id)))
            .write(ActivityRecordsCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'voice_notes':
        await (db.update(db.voiceNotes)..where((t) => t.id.equals(id))).write(
          VoiceNotesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'phone_contacts':
        await (db.update(db.phoneContacts)..where((t) => t.id.equals(id)))
            .write(PhoneContactsCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'territory_landmarks':
        await (db.update(
          db.territoryLandmarks,
        )..where((t) => t.id.equals(id))).write(
          TerritoryLandmarksCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'family_ties':
        await (db.update(db.familyTies)..where((t) => t.id.equals(id))).write(
          FamilyTiesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'ministry_experiences':
        await (db.update(
          db.ministryExperiences,
        )..where((t) => t.id.equals(id))).write(
          MinistryExperiencesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'person_photos':
        await (db.update(db.personPhotos)..where((t) => t.id.equals(id))).write(
          PersonPhotosCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'person_publications':
        await (db.update(
          db.personPublications,
        )..where((t) => t.id.equals(id))).write(
          PersonPublicationsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'research_articles':
        await (db.update(
          db.researchArticles,
        )..where((t) => t.id.equals(id))).write(
          ResearchArticlesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'research_tags':
        await (db.update(db.researchTags)..where((t) => t.id.equals(id))).write(
          ResearchTagsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'territory_sectors':
        await (db.update(
          db.territorySectors,
        )..where((t) => t.id.equals(id))).write(
          TerritorySectorsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'inbox_entries':
        await (db.update(db.inboxEntries)..where((t) => t.id.equals(id))).write(
          InboxEntriesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'email_accounts':
        await (db.update(db.emailAccounts)..where((t) => t.id.equals(id)))
            .write(EmailAccountsCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'knowledge_areas':
        await (db.update(db.knowledgeAreas)..where((t) => t.id.equals(id)))
            .write(KnowledgeAreasCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'knowledge_links':
        await (db.update(db.knowledgeLinks)..where((t) => t.id.equals(id)))
            .write(KnowledgeLinksCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'projects':
        await (db.update(db.projects)..where((t) => t.id.equals(id))).write(
          ProjectsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'tasks':
        await (db.update(db.tasks)..where((t) => t.id.equals(id))).write(
          TasksCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'knowledge_notes':
        await (db.update(db.knowledgeNotes)..where((t) => t.id.equals(id)))
            .write(KnowledgeNotesCompanion(deletedAt: drift.Value(deletedAt)));
        break;
      case 'knowledge_questions':
        await (db.update(
          db.knowledgeQuestions,
        )..where((t) => t.id.equals(id))).write(
          KnowledgeQuestionsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'knowledge_documents':
        await (db.update(
          db.knowledgeDocuments,
        )..where((t) => t.id.equals(id))).write(
          KnowledgeDocumentsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'knowledge_resources':
        await (db.update(
          db.knowledgeResources,
        )..where((t) => t.id.equals(id))).write(
          KnowledgeResourcesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'ticuna_words':
        await db.customStatement('DELETE FROM ticuna_words WHERE id = ?', [id]);
        break;
      case 'ticuna_phrases':
        await db.customStatement('DELETE FROM ticuna_phrases WHERE id = ?', [
          id,
        ]);
        break;
      case 'app_languages':
        await (db.update(db.appLanguages)..where((t) => t.id.equals(id))).write(
          AppLanguagesCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'ticuna_tags':
        await (db.update(db.ticunaTags)..where((t) => t.id.equals(id))).write(
          TicunaTagsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'student_manual_order':
        await (db.update(
          db.studentManualOrder,
        )..where((t) => t.studyId.equals(id))).write(
          StudentManualOrderCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'external_calendar_events':
        await (db.update(
          db.externalCalendarEvents,
        )..where((t) => t.id.equals(id))).write(
          ExternalCalendarEventsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'calendar_event_links':
        await (db.update(
          db.calendarEventLinks,
        )..where((t) => t.id.equals(id))).write(
          CalendarEventLinksCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'email_remote_actions':
        await (db.update(
          db.emailRemoteActions,
        )..where((t) => t.id.equals(id))).write(
          EmailRemoteActionsCompanion(deletedAt: drift.Value(deletedAt)),
        );
        break;
      case 'synced_kv_entries':
        await SyncedKvBridge.applyRemoteEntry(
          db,
          key: id,
          remoteValueJson: '',
          remoteUpdatedAt: deletedAt,
          remoteDeletedAt: deletedAt,
          remoteRevision: 1,
        );
        break;
    }
  }

  @override
  Future<Map<String, dynamic>?> _getLocalMap(String table, String id) async {
    final raw = await _getRawLocalMap(table, id);
    if (raw == null) return null;
    final normalized = SupabaseSyncPayloadCodec.normalizeRemotePayload(raw);
    return SyncTimestamp.normalizeMapDates(
      SupabaseSyncPayloadCodec.sanitizePayload(table, normalized),
    );
  }

  @override
  Future<Map<String, dynamic>?> _getRawLocalMap(String table, String id) async {
    switch (table) {
      case 'people':
        final row = await (db.select(
          db.people,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'visits':
        final row = await (db.select(
          db.visits,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'bible_studies':
        final row = await (db.select(
          db.bibleStudies,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'study_participants':
        final row = await (db.select(
          db.studyParticipants,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'study_sessions':
        final row = await (db.select(
          db.studySessions,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'appointments':
        final row = await (db.select(
          db.appointments,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'activity_records':
        final row = await (db.select(
          db.activityRecords,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'voice_notes':
        final row = await (db.select(
          db.voiceNotes,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'phone_contacts':
        final row = await (db.select(
          db.phoneContacts,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'territory_landmarks':
        final row = await (db.select(
          db.territoryLandmarks,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'family_ties':
        final row = await (db.select(
          db.familyTies,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'ministry_experiences':
        final row = await (db.select(
          db.ministryExperiences,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'person_photos':
        final row = await (db.select(
          db.personPhotos,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'person_publications':
        final row = await (db.select(
          db.personPublications,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'research_articles':
        final row = await (db.select(
          db.researchArticles,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'research_tags':
        final row = await (db.select(
          db.researchTags,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'territory_sectors':
        final row = await (db.select(
          db.territorySectors,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'inbox_entries':
        final row = await (db.select(
          db.inboxEntries,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'email_accounts':
        final row = await (db.select(
          db.emailAccounts,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'knowledge_areas':
        final row = await (db.select(
          db.knowledgeAreas,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'knowledge_links':
        final row = await (db.select(
          db.knowledgeLinks,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'projects':
        final row = await (db.select(
          db.projects,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'tasks':
        final row = await (db.select(
          db.tasks,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'knowledge_notes':
        final row = await (db.select(
          db.knowledgeNotes,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'knowledge_questions':
        final row = await (db.select(
          db.knowledgeQuestions,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'knowledge_documents':
        final row = await (db.select(
          db.knowledgeDocuments,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'knowledge_resources':
        final row = await (db.select(
          db.knowledgeResources,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'ticuna_words':
        try {
          final rows = await db
              .customSelect(
                'SELECT * FROM ticuna_words WHERE id = ?',
                variables: [drift.Variable.withString(id)],
              )
              .get();
          if (rows.isEmpty) return null;
          return rows.first.data;
        } catch (e, st) {
          AppLogger.debug(
            'Falha ao ler ticuna_words ($id) em _getRawLocalMap: $e',
            st,
          );
          return null;
        }
      case 'ticuna_phrases':
        try {
          final rows = await db
              .customSelect(
                'SELECT * FROM ticuna_phrases WHERE id = ?',
                variables: [drift.Variable.withString(id)],
              )
              .get();
          if (rows.isEmpty) return null;
          return rows.first.data;
        } catch (e, st) {
          AppLogger.debug(
            'Falha ao ler ticuna_phrases ($id) em _getRawLocalMap: $e',
            st,
          );
          return null;
        }
      case 'app_languages':
        final row = await (db.select(
          db.appLanguages,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'ticuna_tags':
        final row = await (db.select(
          db.ticunaTags,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'student_manual_order':
        final row = await (db.select(
          db.studentManualOrder,
        )..where((t) => t.studyId.equals(id))).getSingleOrNull();
        if (row == null) return null;
        final map = row.toJson();
        map['id'] = row.studyId;
        return map;
      case 'external_calendar_events':
        final row = await (db.select(
          db.externalCalendarEvents,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'calendar_event_links':
        final row = await (db.select(
          db.calendarEventLinks,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'email_remote_actions':
        final row = await (db.select(
          db.emailRemoteActions,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      case 'synced_kv_entries':
        final row = await (db.select(
          db.syncedKvEntries,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        return row?.toJson();
      default:
        return null;
    }
  }
}
