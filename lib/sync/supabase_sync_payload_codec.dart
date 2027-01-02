import 'dart:convert';

import '../core/app_logger.dart';
import '../core/sync_timestamp.dart';

/// Codec puro para conversão e normalização de payloads entre Drift e Supabase.
class SupabaseSyncPayloadCodec {
  static String snakeToCamel(String s) {
    return s.replaceAllMapped(
      RegExp(r'_([a-z0-9])'),
      (m) => m.group(1)!.toUpperCase(),
    );
  }

  static String camelToSnake(String s) {
    return s.replaceAllMapped(
      RegExp(r'[A-Z]'),
      (m) => '_${m.group(0)!.toLowerCase()}',
    );
  }

  /// Sanitiza o payload antes de enviar para a nuvem.
  /// Para notas de voz, remove caminhos de arquivos locais da memória flash do dispositivo
  /// garantindo estrita privacidade e evitando vazamento de diretórios locais.
  static bool _isSafePortablePath(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return true;
    return trimmed.startsWith('gdrive://') ||
        trimmed.startsWith('e2ee://') ||
        trimmed.startsWith('doc_bytes://') ||
        trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.startsWith('data:') ||
        trimmed.startsWith('app://') ||
        trimmed.startsWith('assets/');
  }

  static void _stripIfLocalPath(Map<String, dynamic> map, String key) {
    final val = map[key];
    if (val is String && val.isNotEmpty && !_isSafePortablePath(val)) {
      map.remove(key);
    }
  }

  static Map<String, dynamic> sanitizePayload(
    String entityType,
    Map<String, dynamic> payload,
  ) {
    final sanitized = Map<String, dynamic>.from(payload);
    sanitized.remove('_base');
    sanitized.remove('baseData');
    sanitized.remove('_remote');
    sanitized.remove('_conflicts');
    if (entityType == 'voice_notes' || entityType == 'voiceNotes') {
      sanitized.remove('audio_file_path');
      sanitized.remove('audioFilePath');
    }
    if (entityType == 'ticuna_words' ||
        entityType == 'ticunaWords' ||
        entityType == 'ticuna_phrases' ||
        entityType == 'ticunaPhrases') {
      _stripIfLocalPath(sanitized, 'audio_path');
      _stripIfLocalPath(sanitized, 'audioPath');
    }
    if (entityType == 'knowledge_documents' ||
        entityType == 'knowledgeDocuments') {
      _stripIfLocalPath(sanitized, 'file_path');
      _stripIfLocalPath(sanitized, 'filePath');
    }
    if (entityType == 'knowledge_resources' ||
        entityType == 'knowledgeResources') {
      _stripIfLocalPath(sanitized, 'local_asset_path');
      _stripIfLocalPath(sanitized, 'localAssetPath');
    }
    if (entityType == 'inbox_entries' || entityType == 'inboxEntries') {
      _stripIfLocalPath(sanitized, 'media_path');
      _stripIfLocalPath(sanitized, 'mediaPath');
    }
    if (entityType == 'person_photos' || entityType == 'personPhotos') {
      _stripIfLocalPath(sanitized, 'file_path');
      _stripIfLocalPath(sanitized, 'filePath');
    }
    if (entityType == 'email_accounts' || entityType == 'emailAccounts') {
      for (final secretKey in [
        'password',
        'pass',
        'oauth_token',
        'oauthToken',
        'access_token',
        'accessToken',
        'refresh_token',
        'refreshToken',
        'id_token',
        'idToken',
      ]) {
        sanitized.remove(secretKey);
      }
    }
    return sanitized;
  }

  static const Set<String> jsonbColumns = {
    'tags',
    'attachments',
    'metadata',
    'sources',
    'media_urls',
    'participant_ids',
    'properties_json',
  };

  /// Converte payload com chaves camelCase para snake_case para envio PostgREST
  static Map<String, dynamic> toRemotePayload(
    String entityType,
    Map<String, dynamic> localPayload,
  ) {
    final normalizedDates = SyncTimestamp.normalizeMapDates(
      sanitizePayload(entityType, localPayload),
    );
    final Map<String, dynamic> remote = {};
    normalizedDates.forEach((key, value) {
      final snakeKey = key == 'dateTimeField'
          ? 'date_time_field'
          : camelToSnake(key);
      if (jsonbColumns.contains(snakeKey) && value is String) {
        final trimmed = value.trim();
        if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
          try {
            remote[snakeKey] = jsonDecode(trimmed);
            return;
          } catch (e, st) {
            AppLogger.debug(
              'Campo JSONB ($snakeKey) inválido mantido como string: $e',
              st,
            );
          }
        }
      }
      remote[snakeKey] = value;
    });
    if (entityType == 'ticuna_words' ||
        entityType == 'ticuna_phrases' ||
        entityType == 'ticunaWords' ||
        entityType == 'ticunaPhrases') {
      final rawAudioPath =
          (localPayload['audio_path'] ?? localPayload['audioPath'])?.toString();
      final existingRemote = remote['audio_path']?.toString();
      final candidate = (existingRemote != null && existingRemote.isNotEmpty)
          ? existingRemote
          : rawAudioPath;
      if (candidate != null &&
          candidate.isNotEmpty &&
          !_isSafePortablePath(candidate)) {
        final id = remote['id']?.toString() ?? '';
        if (id.isNotEmpty) {
          remote['audio_path'] = '${id}_pronunciation.m4a';
        }
      }
      if (remote.containsKey('is_favorite') && remote['is_favorite'] is bool) {
        remote['is_favorite'] = (remote['is_favorite'] as bool) ? 1 : 0;
      }
    }
    return remote;
  }

  /// Normaliza payload remoto convertendo chaves snake_case para camelCase
  static Map<String, dynamic> normalizeRemotePayload(
    Map<String, dynamic> remote,
  ) {
    final Map<String, dynamic> result = {};
    remote.forEach((key, value) {
      var camelKey = snakeToCamel(key);
      if (camelKey == 'dateTime') {
        camelKey = 'dateTimeField';
      }
      if (value is List || value is Map) {
        result[camelKey] = jsonEncode(value);
      } else if (value is int &&
          (camelKey == 'latitude' || camelKey == 'longitude')) {
        result[camelKey] = value.toDouble();
      } else {
        result[camelKey] = value;
      }
    });
    return result;
  }

  /// Mapeia o nome da entidade Drift para a tabela remota correspondente no PostgreSQL.
  /// Cobre todas as 26 tabelas sincronizadas em snake_case, camelCase, PascalCase, singular e plural.
  static String mapEntityToRemoteTable(String entityType) {
    final normalized = entityType.trim().toLowerCase();
    switch (normalized) {
      case 'people':
      case 'person':
      case 'personentry':
      case 'person_entry':
        return 'people';
      case 'visits':
      case 'visit':
      case 'visitentry':
      case 'visit_entry':
        return 'visits';
      case 'biblestudy':
      case 'biblestudies':
      case 'bible_study':
      case 'bible_studies':
        return 'bible_studies';
      case 'studyparticipant':
      case 'studyparticipants':
      case 'study_participant':
      case 'study_participants':
      case 'biblestudyparticipant':
      case 'biblestudyparticipants':
      case 'bible_study_participant':
      case 'bible_study_participants':
        return 'study_participants';
      case 'studysession':
      case 'studysessions':
      case 'study_session':
      case 'study_sessions':
      case 'biblestudysession':
      case 'biblestudysessions':
      case 'bible_study_session':
      case 'bible_study_sessions':
        return 'study_sessions';
      case 'appointments':
      case 'appointment':
      case 'appointmententry':
      case 'appointment_entry':
        return 'appointments';
      case 'activityrecord':
      case 'activityrecords':
      case 'activity_record':
      case 'activity_records':
        return 'activity_records';
      case 'voicenote':
      case 'voicenotes':
      case 'voice_note':
      case 'voice_notes':
        return 'voice_notes';
      case 'phonecontact':
      case 'phonecontacts':
      case 'phone_contact':
      case 'phone_contacts':
        return 'phone_contacts';
      case 'territorylandmark':
      case 'territorylandmarks':
      case 'territory_landmark':
      case 'territory_landmarks':
        return 'territory_landmarks';
      case 'researchtag':
      case 'researchtags':
      case 'research_tag':
      case 'research_tags':
        return 'research_tags';
      case 'researcharticle':
      case 'researcharticles':
      case 'research_article':
      case 'research_articles':
        return 'research_articles';
      case 'territorysector':
      case 'territorysectors':
      case 'territory_sector':
      case 'territory_sectors':
        return 'territory_sectors';
      case 'familytie':
      case 'familyties':
      case 'family_tie':
      case 'family_ties':
        return 'family_ties';
      case 'ministryexperience':
      case 'ministryexperiences':
      case 'ministry_experience':
      case 'ministry_experiences':
        return 'ministry_experiences';
      case 'personpublication':
      case 'personpublications':
      case 'person_publication':
      case 'person_publications':
        return 'person_publications';
      case 'personphoto':
      case 'personphotos':
      case 'person_photo':
      case 'person_photos':
        return 'person_photos';
      case 'inboxentry':
      case 'inboxentries':
      case 'inbox_entry':
      case 'inbox_entries':
        return 'inbox_entries';
      case 'emailaccount':
      case 'emailaccounts':
      case 'emailaccountdbentry':
      case 'email_account':
      case 'email_accounts':
        return 'email_accounts';
      case 'knowledgearea':
      case 'knowledgeareas':
      case 'knowledgeareaentry':
      case 'knowledge_area':
      case 'knowledge_areas':
        return 'knowledge_areas';
      case 'knowledgelink':
      case 'knowledgelinks':
      case 'knowledgelinkentry':
      case 'knowledge_link':
      case 'knowledge_links':
        return 'knowledge_links';
      case 'project':
      case 'projects':
        return 'projects';
      case 'task':
      case 'tasks':
        return 'tasks';
      case 'knowledgenote':
      case 'knowledgenotes':
      case 'knowledge_note':
      case 'knowledge_notes':
        return 'knowledge_notes';
      case 'knowledgequestion':
      case 'knowledgequestions':
      case 'knowledge_question':
      case 'knowledge_questions':
        return 'knowledge_questions';
      case 'knowledgedocument':
      case 'knowledgedocuments':
      case 'knowledge_document':
      case 'knowledge_documents':
        return 'knowledge_documents';
      case 'knowledgeresource':
      case 'knowledgeresources':
      case 'knowledge_resource':
      case 'knowledge_resources':
        return 'knowledge_resources';
      case 'ticunaword':
      case 'ticunawords':
      case 'ticuna_word':
      case 'ticuna_words':
        return 'ticuna_words';
      case 'ticunaphrase':
      case 'ticunaphrases':
      case 'ticuna_phrase':
      case 'ticuna_phrases':
        return 'ticuna_phrases';
      case 'applanguage':
      case 'applanguages':
      case 'app_language':
      case 'app_languages':
        return 'app_languages';
      case 'ticunatag':
      case 'ticunatags':
      case 'ticunatagdb':
      case 'ticuna_tag':
      case 'ticuna_tags':
        return 'ticuna_tags';
      case 'studentmanualorder':
      case 'student_manual_order':
        return 'student_manual_order';
      case 'externalcalendarevent':
      case 'externalcalendarevents':
      case 'external_calendar_event':
      case 'external_calendar_events':
        return 'external_calendar_events';
      case 'calendareventlink':
      case 'calendareventlinks':
      case 'calendar_event_link':
      case 'calendar_event_links':
        return 'calendar_event_links';
      case 'emailremoteaction':
      case 'emailremoteactions':
      case 'email_remote_action':
      case 'email_remote_actions':
        return 'email_remote_actions';
      case 'syncedkventry':
      case 'syncedkventries':
      case 'synced_kv_entry':
      case 'synced_kv_entries':
        return 'synced_kv_entries';
      default:
        return normalized;
    }
  }

  static String? isoString(dynamic val) {
    return SyncTimestamp.toIso8601String(val);
  }

  static bool coerceBool(dynamic val, {bool defaultValue = false}) {
    if (val == null) return defaultValue;
    if (val is bool) return val;
    if (val is num) return val != 0;
    final text = val.toString().trim().toLowerCase();
    if (text == 'true' || text == '1') return true;
    if (text == 'false' || text == '0') return false;
    return defaultValue;
  }

  static Map<String, dynamic> prepareEntryMap(
    String table,
    Map<String, dynamic> input,
  ) {
    final map = Map<String, dynamic>.from(input);
    final nowStr = DateTime.now().toUtc().toIso8601String();

    map['createdAt'] =
        isoString(map['createdAt']) ?? isoString(map['created_at']) ?? nowStr;
    map['updatedAt'] =
        isoString(map['updatedAt']) ?? isoString(map['updated_at']) ?? nowStr;
    map['deletedAt'] =
        isoString(map['deletedAt']) ?? isoString(map['deleted_at']);
    map['revision'] = map['revision'] is int
        ? map['revision']
        : int.tryParse(map['revision']?.toString() ?? '1') ?? 1;

    switch (table) {
      case 'people':
        map['status'] ??= 'interessado';
        map['tags'] ??= '[]';
        map['firstContactAt'] =
            isoString(map['firstContactAt']) ??
            isoString(map['first_contact_at']) ??
            map['createdAt'];
        map['lastContactAt'] =
            isoString(map['lastContactAt']) ??
            isoString(map['last_contact_at']);
        map['nextActionAt'] =
            isoString(map['nextActionAt']) ?? isoString(map['next_action_at']);
        break;
      case 'visits':
        map['dateTimeField'] =
            isoString(map['dateTimeField']) ??
            isoString(map['dateTime']) ??
            isoString(map['date_time_field']) ??
            isoString(map['date_time']) ??
            map['createdAt'];
        map['contactType'] ??= 'revisita';
        map['result'] ??= 'contato';
        map['suggestedReturnDate'] =
            isoString(map['suggestedReturnDate']) ??
            isoString(map['suggested_return_date']);
        break;
      case 'bible_studies':
        map['ownerId'] ??= 'local_user';
        map['startedAt'] =
            isoString(map['startedAt']) ??
            isoString(map['started_at']) ??
            map['createdAt'];
        map['status'] ??= 'ativo';
        map['publicationId'] ??= 'lff-book';
        map['language'] ??= 'pt';
        map['frequency'] ??= 'semanal';
        map['lastSessionAt'] =
            isoString(map['lastSessionAt']) ??
            isoString(map['last_session_at']);
        map['nextPlannedAt'] =
            isoString(map['nextPlannedAt']) ??
            isoString(map['next_planned_at']);
        break;
      case 'study_participants':
        map['isPrimary'] =
            map['isPrimary'] == true ||
            map['is_primary'] == true ||
            map['isPrimary'] == 1 ||
            map['is_primary'] == 1;
        break;
      case 'study_sessions':
        map['dateTimeField'] =
            isoString(map['dateTimeField']) ??
            isoString(map['dateTime']) ??
            isoString(map['date_time_field']) ??
            isoString(map['date_time']) ??
            map['createdAt'];
        map['status'] ??= 'realizada';
        map['participantIds'] ??= '[]';
        break;
      case 'appointments':
        map['durationMinutes'] = map['durationMinutes'] is int
            ? map['durationMinutes']
            : int.tryParse(map['durationMinutes']?.toString() ?? '30') ?? 30;
        map['status'] ??= 'planejado';
        map['isProvisional'] =
            map['isProvisional'] == true ||
            map['is_provisional'] == true ||
            map['isProvisional'] == 1 ||
            map['is_provisional'] == 1;
        map['startTime'] =
            isoString(map['startTime']) ??
            isoString(map['start_time']) ??
            map['createdAt'];
        map['endTime'] =
            isoString(map['endTime']) ??
            isoString(map['end_time']) ??
            map['createdAt'];
        break;
      case 'activity_records':
        map['date'] =
            isoString(map['date']) ??
            isoString(map['created_at']) ??
            map['createdAt'];
        map['durationSeconds'] = map['durationSeconds'] is int
            ? map['durationSeconds']
            : int.tryParse(map['durationSeconds']?.toString() ?? '0') ?? 0;
        map['modality'] ??= 'campo';
        break;
      case 'voice_notes':
        map['audioDurationSeconds'] = map['audioDurationSeconds'] is int
            ? map['audioDurationSeconds']
            : int.tryParse(map['audioDurationSeconds']?.toString() ?? '0') ?? 0;
        map['transcription'] ??= '';
        break;
      case 'phone_contacts':
        map['hasWhatsapp'] =
            map['hasWhatsapp'] == true ||
            map['has_whatsapp'] == true ||
            map['hasWhatsapp'] == 1 ||
            map['has_whatsapp'] == 1;
        map['hasSocial'] =
            map['hasSocial'] == true ||
            map['has_social'] == true ||
            map['hasSocial'] == 1 ||
            map['has_social'] == 1;
        map['tags'] ??= '[]';
        map['origin'] ??= 'Informal';
        map['phone'] ??= '';
        break;
      case 'territory_landmarks':
        map['category'] ??= 'outro';
        break;
      case 'family_ties':
        map['personId'] = map['personId'] ?? map['person_id'] ?? '';
        map['relatedPersonId'] =
            map['relatedPersonId'] ?? map['related_person_id'];
        map['relatedPersonName'] =
            map['relatedPersonName'] ?? map['related_person_name'] ?? '';
        map['relationshipType'] =
            map['relationshipType'] ?? map['relationship_type'] ?? '';
        break;
      case 'ministry_experiences':
        map['title'] = map['title'] ?? '';
        map['content'] = map['content'] ?? '';
        map['dateTimeField'] =
            isoString(map['dateTimeField']) ??
            isoString(map['dateTime']) ??
            isoString(map['date_time_field']) ??
            isoString(map['date_time']) ??
            map['createdAt'];
        if (map['mediaUrls'] is List) {
          map['mediaUrls'] = jsonEncode(map['mediaUrls']);
        }
        if (map['media_urls'] is List) {
          map['mediaUrls'] = jsonEncode(map['media_urls']);
        }
        map['mediaUrls'] ??= '[]';
        if (map['tags'] is List) {
          map['tags'] = jsonEncode(map['tags']);
        }
        map['tags'] ??= '[]';
        map['locationOrModality'] =
            map['locationOrModality'] ?? map['location_or_modality'];
        break;
      case 'person_photos':
        map['personId'] = map['personId'] ?? map['person_id'] ?? '';
        map['photoType'] = map['photoType'] ?? map['photo_type'] ?? 'person';
        map['filePath'] = map['filePath'] ?? map['file_path'];
        map['imageData'] = map['imageData'] ?? map['image_data'] ?? '';
        break;
      case 'person_publications':
        map['personId'] = map['personId'] ?? map['person_id'] ?? '';
        map['publicationTitle'] =
            map['publicationTitle'] ?? map['publication_title'] ?? '';
        map['itemType'] = map['itemType'] ?? map['item_type'] ?? 'entregue';
        map['status'] = map['status'] ?? 'entregue';
        map['date'] = isoString(map['date']) ?? map['createdAt'];
        map['notes'] = map['notes'];
        break;
      case 'research_articles':
        map['title'] = map['title'] ?? '';
        map['summary'] = map['summary'] ?? '';
        map['content'] = map['content'] ?? '';
        if (map['tags'] is List) {
          map['tags'] = jsonEncode(map['tags']);
        }
        map['tags'] ??= '[]';
        if (map['attachments'] is List) {
          map['attachments'] = jsonEncode(map['attachments']);
        }
        map['attachments'] ??= '[]';
        break;
      case 'research_tags':
        map['name'] = map['name'] ?? '';
        break;
      case 'territory_sectors':
        map['name'] = map['name'] ?? '';
        map['description'] = map['description'];
        break;
      case 'ticuna_words':
        map['word'] = map['word'] ?? '';
        map['translation'] = map['translation'] ?? '';
        if (map['tags'] is List) {
          map['tags'] = jsonEncode(map['tags']);
        }
        map['tags'] ??= '[]';
        break;
      case 'ticuna_phrases':
        map['phrase'] = map['phrase'] ?? '';
        map['translation'] = map['translation'] ?? '';
        if (map['tags'] is List) {
          map['tags'] = jsonEncode(map['tags']);
        }
        map['tags'] ??= '[]';
        break;
      case 'inbox_entries':
        if (map['attachments'] is List) {
          map['attachments'] = jsonEncode(map['attachments']);
        }
        map['attachments'] ??= '[]';
        if (map['metadata'] is Map) {
          map['metadata'] = jsonEncode(map['metadata']);
        }
        map['metadata'] ??= '{}';
        map['capturedAt'] =
            isoString(map['capturedAt']) ??
            isoString(map['captured_at']) ??
            map['createdAt'];
        map['processedAt'] =
            isoString(map['processedAt']) ?? isoString(map['processed_at']);
        break;
      case 'email_accounts':
        map['providerType'] =
            map['providerType'] ?? map['provider_type'] ?? 'custom';
        map['incomingHost'] = map['incomingHost'] ?? map['incoming_host'] ?? '';
        map['incomingPort'] =
            (map['incomingPort'] ?? map['incoming_port']) is int
            ? (map['incomingPort'] ?? map['incoming_port'])
            : int.tryParse(
                    (map['incomingPort'] ?? map['incoming_port'] ?? '993')
                        .toString(),
                  ) ??
                  993;
        map['incomingProtocol'] =
            map['incomingProtocol'] ?? map['incoming_protocol'] ?? 'imap';
        map['outgoingHost'] = map['outgoingHost'] ?? map['outgoing_host'] ?? '';
        map['outgoingPort'] =
            (map['outgoingPort'] ?? map['outgoing_port']) is int
            ? (map['outgoingPort'] ?? map['outgoing_port'])
            : int.tryParse(
                    (map['outgoingPort'] ?? map['outgoing_port'] ?? '587')
                        .toString(),
                  ) ??
                  587;
        map['outgoingSecurity'] =
            map['outgoingSecurity'] ?? map['outgoing_security'] ?? 'starttls';
        map['outgoingProtocol'] =
            map['outgoingProtocol'] ?? map['outgoing_protocol'] ?? 'smtp';
        map['username'] ??= map['email'] ?? '';
        map['isActive'] =
            map['isActive'] == true ||
            map['is_active'] == true ||
            map['isActive'] == 1 ||
            map['is_active'] == 1 ||
            (map['isActive'] == null && map['is_active'] == null);
        map['signatureHtml'] =
            map['signatureHtml'] ?? map['signature_html'] ?? '';
        break;
      case 'knowledge_areas':
        map['sortOrder'] = (map['sortOrder'] ?? map['sort_order']) is int
            ? (map['sortOrder'] ?? map['sort_order'])
            : int.tryParse(
                    (map['sortOrder'] ?? map['sort_order'] ?? '0').toString(),
                  ) ??
                  0;
        map['isArchived'] =
            map['isArchived'] == true ||
            map['is_archived'] == true ||
            map['isArchived'] == 1 ||
            map['is_archived'] == 1;
        break;
      case 'knowledge_links':
        map['sourceType'] = map['sourceType'] ?? map['source_type'] ?? 'note';
        map['sourceId'] = map['sourceId'] ?? map['source_id'] ?? '';
        map['targetType'] = map['targetType'] ?? map['target_type'] ?? 'note';
        map['targetId'] = map['targetId'] ?? map['target_id'] ?? '';
        map['targetUri'] = map['targetUri'] ?? map['target_uri'] ?? '';
        map['anchorText'] = map['anchorText'] ?? map['anchor_text'] ?? '';
        break;
      case 'projects':
        if (map['metadata'] is Map) {
          map['metadata'] = jsonEncode(map['metadata']);
        }
        map['metadata'] ??= '{}';
        map['areaId'] = map['areaId'] ?? map['area_id'];
        break;
      case 'tasks':
        if (map['attachments'] is List) {
          map['attachments'] = jsonEncode(map['attachments']);
        }
        map['attachments'] ??= '[]';
        if (map['metadata'] is Map) {
          map['metadata'] = jsonEncode(map['metadata']);
        }
        map['metadata'] ??= '{}';
        map['isRecurring'] = coerceBool(
          map['isRecurring'] ?? map['is_recurring'],
        );
        map['startDate'] =
            isoString(map['startDate']) ?? isoString(map['start_date']);
        map['dueDate'] =
            isoString(map['dueDate']) ?? isoString(map['due_date']);
        map['scheduledAt'] =
            isoString(map['scheduledAt']) ?? isoString(map['scheduled_at']);
        map['completedAt'] =
            isoString(map['completedAt']) ?? isoString(map['completed_at']);
        break;
      case 'knowledge_notes':
        map['isPinned'] = coerceBool(map['isPinned'] ?? map['is_pinned']);
        if (map['tags'] is List) map['tags'] = jsonEncode(map['tags']);
        map['tags'] ??= '[]';
        if (map['attachments'] is List) {
          map['attachments'] = jsonEncode(map['attachments']);
        }
        map['attachments'] ??= '[]';
        if (map['sources'] is List) map['sources'] = jsonEncode(map['sources']);
        map['sources'] ??= '[]';
        if (map['propertiesJson'] is Map) {
          map['propertiesJson'] = jsonEncode(map['propertiesJson']);
        }
        map['propertiesJson'] =
            map['propertiesJson'] ?? map['properties_json'] ?? '{}';
        map['areaId'] = map['areaId'] ?? map['area_id'];
        map['parentNoteId'] = map['parentNoteId'] ?? map['parent_note_id'];
        map['reviewLevel'] = (map['reviewLevel'] ?? map['review_level']) is int
            ? (map['reviewLevel'] ?? map['review_level'])
            : int.tryParse(
                    (map['reviewLevel'] ?? map['review_level'] ?? '0')
                        .toString(),
                  ) ??
                  0;
        map['nextReviewAt'] =
            isoString(map['nextReviewAt']) ?? isoString(map['next_review_at']);
        map['lastReviewedAt'] =
            isoString(map['lastReviewedAt']) ??
            isoString(map['last_reviewed_at']);
        break;
      case 'knowledge_questions':
        map['areaId'] = map['areaId'] ?? map['area_id'];
        map['reviewLevel'] = (map['reviewLevel'] ?? map['review_level']) is int
            ? (map['reviewLevel'] ?? map['review_level'])
            : int.tryParse(
                    (map['reviewLevel'] ?? map['review_level'] ?? '0')
                        .toString(),
                  ) ??
                  0;
        map['nextReviewAt'] =
            isoString(map['nextReviewAt']) ?? isoString(map['next_review_at']);
        map['lastReviewedAt'] =
            isoString(map['lastReviewedAt']) ??
            isoString(map['last_reviewed_at']);
        break;
      case 'knowledge_documents':
        if (map['tags'] is List) map['tags'] = jsonEncode(map['tags']);
        map['tags'] ??= '[]';
        map['areaId'] = map['areaId'] ?? map['area_id'];
        map['extractedText'] = map['extractedText'] ?? map['extracted_text'];
        break;
      case 'knowledge_resources':
        if (map['tags'] is List) map['tags'] = jsonEncode(map['tags']);
        map['tags'] ??= '[]';
        map['areaId'] = map['areaId'] ?? map['area_id'];
        break;
      case 'app_languages':
        map['diacritics'] ??= '[]';
        if (map['diacritics'] is List) {
          map['diacritics'] = jsonEncode(map['diacritics']);
        }
        map['isDefault'] = coerceBool(map['isDefault'] ?? map['is_default']);
        break;
      case 'ticuna_tags':
        map['name'] = (map['name']?.toString() ?? '').trim();
        map['createdAt'] =
            isoString(map['createdAt']) ??
            isoString(map['created_at']) ??
            nowStr;
        map['updatedAt'] =
            isoString(map['updatedAt']) ??
            isoString(map['updated_at']) ??
            map['createdAt'];
        break;
      case 'student_manual_order':
        map['studyId'] =
            (map['studyId'] ?? map['study_id'] ?? map['id'])?.toString() ?? '';
        map['id'] ??= map['studyId'];
        final rawIdx = map['manualIndex'] ?? map['manual_index'];
        map['manualIndex'] = rawIdx is int
            ? rawIdx
            : int.tryParse(rawIdx?.toString() ?? '0') ?? 0;
        break;
      case 'external_calendar_events':
        map['externalAccount'] =
            map['externalAccount'] ?? map['external_account'];
        map['calendarId'] =
            (map['calendarId'] ?? map['calendar_id'])?.toString() ?? 'primary';
        map['externalEventId'] =
            (map['externalEventId'] ?? map['external_event_id'])?.toString() ??
            map['id']?.toString() ??
            '';
        map['iCalUid'] = map['iCalUid'] ?? map['i_cal_uid'] ?? map['ical_uid'];
        map['timeZone'] = map['timeZone'] ?? map['time_zone'];
        map['startTime'] =
            isoString(map['startTime']) ??
            isoString(map['start_time']) ??
            nowStr;
        map['endTime'] =
            isoString(map['endTime']) ??
            isoString(map['end_time']) ??
            map['startTime'];
        map['isAllDay'] = coerceBool(map['isAllDay'] ?? map['is_all_day']);
        map['externalStatus'] = map['externalStatus'] ?? map['external_status'];
        map['lastModifiedExternal'] =
            isoString(map['lastModifiedExternal']) ??
            isoString(map['last_modified_external']);
        map['lastSyncedAt'] =
            isoString(map['lastSyncedAt']) ?? isoString(map['last_synced_at']);
        map['isDeletedExternal'] = coerceBool(
          map['isDeletedExternal'] ?? map['is_deleted_external'],
        );
        break;
      case 'calendar_event_links':
        map['appointmentId'] =
            (map['appointmentId'] ?? map['appointment_id'])?.toString() ?? '';
        map['externalEventId'] =
            (map['externalEventId'] ?? map['external_event_id'])?.toString() ??
            '';
        map['syncStatus'] =
            (map['syncStatus'] ?? map['sync_status'])?.toString() ??
            'pending_upload';
        map['lastError'] = map['lastError'] ?? map['last_error'];
        final rawLocalRev =
            map['localRevisionAtSync'] ?? map['local_revision_at_sync'];
        map['localRevisionAtSync'] = rawLocalRev is int
            ? rawLocalRev
            : int.tryParse(rawLocalRev?.toString() ?? '1') ?? 1;
        map['externalETagAtSync'] =
            map['externalETagAtSync'] ??
            map['external_e_tag_at_sync'] ??
            map['external_etag_at_sync'];
        map['pendingResolution'] =
            map['pendingResolution'] ?? map['pending_resolution'];
        break;
      case 'email_remote_actions':
        map['accountId'] =
            (map['accountId'] ?? map['account_id'])?.toString() ?? '';
        map['actionType'] =
            (map['actionType'] ?? map['action_type'])?.toString() ?? '';
        map['targetEntryId'] = map['targetEntryId'] ?? map['target_entry_id'];
        if (map['payloadJson'] is Map) {
          map['payloadJson'] = jsonEncode(map['payloadJson']);
        }
        map['payloadJson'] =
            (map['payloadJson'] ?? map['payload_json'])?.toString() ?? '{}';
        map['clientRequestId'] =
            (map['clientRequestId'] ?? map['client_request_id'])?.toString() ??
            map['id']?.toString() ??
            '';
        map['status'] = map['status']?.toString() ?? 'pending';
        map['claimedByDeviceId'] =
            map['claimedByDeviceId'] ?? map['claimed_by_device_id'];
        map['claimedAt'] =
            isoString(map['claimedAt']) ?? isoString(map['claimed_at']);
        map['executedAt'] =
            isoString(map['executedAt']) ?? isoString(map['executed_at']);
        map['errorMessage'] = map['errorMessage'] ?? map['error_message'];
        break;
      case 'synced_kv_entries':
        map['id'] = map['id']?.toString() ?? '';
        map['valueJson'] =
            (map['valueJson'] ?? map['value_json'])?.toString() ?? '';
        break;
    }
    return map;
  }
}
