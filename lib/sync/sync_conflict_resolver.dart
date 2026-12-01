import 'dart:convert';

import 'package:collection/collection.dart';

import '../core/sync_timestamp.dart';

/// Utilitário puro e determinístico para normalização estrutural de JSON,
/// comparação semântica livre de carimbos voláteis locais e mesclagem segura
/// de registros sincronizados entre dispositivos.
class SyncConflictResolver {
  static const DeepCollectionEquality _deepEq = DeepCollectionEquality();

  static const Set<String> ignoredAuditKeys = {
    'ownerId',
    'owner_id',
    'revision',
    'updatedAt',
    'updated_at',
    'createdAt',
    'created_at',
    'lastSyncedAt',
    'last_synced_at',
  };

  /// Chaves de metadados locais que variam legitimamente por dispositivo durante
  /// ingestão independente (ex: data de retenção local, cache local de arquivo).
  static const Set<String> volatileMetadataKeys = {
    'retentionDate',
    'retention_date',
    'syncedAt',
    'synced_at',
    'fetchedAt',
    'fetched_at',
    'cachedAt',
    'cached_at',
    'localFilePath',
    'local_file_path',
    'downloaded',
    'rawEmlBase64',
    'raw_eml_base64',
    'rawBytes',
    'raw_bytes',
  };

  static const Set<String> _jsonLikeFields = {
    'metadata',
    'attachments',
    'tags',
    'propertiesJson',
    'properties_json',
    'headers',
    'labels',
    'sources',
    'mediaUrls',
    'media_urls',
    'participantIds',
    'participant_ids',
  };

  static bool isEmptyOrDefaultValue(dynamic value) {
    if (value == null) return true;
    if (value is String) {
      final t = value.trim();
      return t.isEmpty || t == '[]' || t == '{}';
    }
    if (value is List) return value.isEmpty;
    if (value is Map) return value.isEmpty;
    return false;
  }

  /// Converte mapas, listas, timestamps e strings JSON em estrutura canônica
  /// comparável independente de ordem de chaves, formato ISO ou metadados locais.
  static dynamic canonicalizeValue(
    dynamic value, {
    String? fieldKey,
    bool stripVolatileKeys = true,
  }) {
    if (value == null) return null;
    if (value is bool) return value;
    if (value is int) return value;
    if (value is double) {
      return value == value.roundToDouble() ? value.toInt() : value;
    }
    if (value is DateTime) {
      return '${value.toUtc().millisecondsSinceEpoch}ms';
    }
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      final result = <String, dynamic>{};
      for (final rawKey in keys) {
        if (stripVolatileKeys && volatileMetadataKeys.contains(rawKey)) {
          continue;
        }
        final canonical = canonicalizeValue(
          value[rawKey],
          fieldKey: rawKey,
          stripVolatileKeys: stripVolatileKeys,
        );
        if (canonical != null) {
          result[rawKey] = canonical;
        }
      }
      return result;
    }
    if (value is List) {
      final items = value
          .map(
            (e) => canonicalizeValue(e, stripVolatileKeys: stripVolatileKeys),
          )
          .toList();
      if (fieldKey == 'labels' || fieldKey == 'tags') {
        final uniqueStrings = items.every((e) => e is String);
        if (uniqueStrings) {
          final sorted = items.cast<String>().toSet().toList()..sort();
          return sorted;
        }
      }
      return items;
    }
    if (value is String) {
      final trimmed = value.trim();
      final looksJson =
          (trimmed.startsWith('{') && trimmed.endsWith('}')) ||
          (trimmed.startsWith('[') && trimmed.endsWith(']'));
      if (looksJson ||
          (fieldKey != null &&
              _jsonLikeFields.contains(fieldKey) &&
              (trimmed.startsWith('{') || trimmed.startsWith('[')))) {
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is Map || decoded is List) {
            return canonicalizeValue(
              decoded,
              fieldKey: fieldKey,
              stripVolatileKeys: stripVolatileKeys,
            );
          }
        } catch (_) {}
      }
      final dt = SyncTimestamp.parse(trimmed);
      if (dt != null) {
        return '${dt.toUtc().millisecondsSinceEpoch}ms';
      }
      return value;
    }
    return value;
  }

  /// Compara dois valores considerando equivalência `bool`/`int`, precisão
  /// numérica, timestamps ISO em UTC (±1ms) e JSON estrutural canônico.
  static bool valuesEqualNormalized(dynamic a, dynamic b, {String? fieldKey}) {
    if (a == b) return true;
    if (a == null || b == null) return false;

    if ((a is bool && b is int) || (a is int && b is bool)) {
      final aInt = a is bool ? (a ? 1 : 0) : a as int;
      final bInt = b is bool ? (b ? 1 : 0) : b as int;
      return aInt == bInt;
    }

    if (a is String && b is String) {
      final aDt = SyncTimestamp.parse(a);
      final bDt = SyncTimestamp.parse(b);
      if (aDt != null && bDt != null) {
        return aDt.difference(bDt).abs() <= const Duration(milliseconds: 1);
      }
    }

    final ca = canonicalizeValue(a, fieldKey: fieldKey);
    final cb = canonicalizeValue(b, fieldKey: fieldKey);
    if (_deepEq.equals(ca, cb)) return true;

    return false;
  }

  /// Verifica se dois registros diferem em qualquer campo não-auditoria.
  static bool recordsDifferNonAudit(
    Map<String, dynamic> localData,
    Map<String, dynamic> remoteData,
  ) {
    final keys = {...localData.keys, ...remoteData.keys};
    for (final k in keys) {
      if (ignoredAuditKeys.contains(k)) continue;
      final a = localData[k];
      final b = remoteData[k];
      if (a == null && b == null) continue;
      if (!valuesEqualNormalized(a, b, fieldKey: k)) {
        return true;
      }
    }
    return false;
  }

  /// Indica se um registro de `inbox_entries` corresponde a ingestão idempotente de e-mail.
  static bool isEmailInboxRecord(
    String entityId,
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) {
    if (entityId.startsWith('email_')) return true;
    final srcA = (a['sourceType'] ?? a['source_type'])?.toString();
    final srcB = (b['sourceType'] ?? b['source_type'])?.toString();
    return srcA == 'email' || srcB == 'email';
  }

  static Map<String, dynamic> _decodeJsonObject(dynamic raw) {
    if (raw is Map<String, dynamic>) return Map<String, dynamic>.from(raw);
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return <String, dynamic>{};
  }

  static List<dynamic> _decodeJsonList(dynamic raw) {
    if (raw is List) return List<dynamic>.from(raw);
    if (raw is String && raw.trim().startsWith('[')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) return List<dynamic>.from(decoded);
      } catch (_) {}
    }
    return <dynamic>[];
  }

  static bool _asBool(dynamic v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v is String) return v.toLowerCase() == 'true' || v == '1';
    return false;
  }

  static String _preferLongerNonEmpty(dynamic a, dynamic b) {
    final sA = a?.toString() ?? '';
    final sB = b?.toString() ?? '';
    if (sA.trim().isEmpty) return sB;
    if (sB.trim().isEmpty) return sA;
    return sA.length >= sB.length ? sA : sB;
  }

  static List<String> _unionStringLists(dynamic a, dynamic b) {
    final seen = <String>{};
    final out = <String>[];
    for (final list in [_decodeJsonList(a), _decodeJsonList(b)]) {
      for (final item in list) {
        final s = item?.toString().trim() ?? '';
        if (s.isNotEmpty && seen.add(s)) {
          out.add(s);
        }
      }
    }
    return out;
  }

  static List<dynamic> _mergeAttachmentLists(dynamic a, dynamic b) {
    final listA = _decodeJsonList(a);
    final listB = _decodeJsonList(b);
    final byKey = <String, dynamic>{};
    final fallback = <dynamic>[];

    void addItem(dynamic raw) {
      if (raw is Map) {
        final map = Map<String, dynamic>.from(raw);
        final key =
            (map['id'] ?? map['attachmentId'] ?? map['filename'] ?? map['name'])
                ?.toString();
        if (key != null && key.isNotEmpty) {
          final prev = byKey[key];
          if (prev is Map) {
            final merged = Map<String, dynamic>.from(prev);
            map.forEach((k, v) {
              if (!isEmptyOrDefaultValue(v)) {
                merged[k] = v;
              }
            });
            byKey[key] = merged;
          } else {
            byKey[key] = map;
          }
          return;
        }
      }
      if (!fallback.any((existing) => valuesEqualNormalized(existing, raw))) {
        fallback.add(raw);
      }
    }

    for (final item in listA) {
      addItem(item);
    }
    for (final item in listB) {
      addItem(item);
    }
    return [...byKey.values, ...fallback];
  }

  /// Mescla determinística e sem perda para registros `inbox_entries` de e-mail
  /// inseridos ou atualizados em paralelo em múltiplos dispositivos.
  static Map<String, dynamic> mergeInboxEntryRecords({
    required Map<String, dynamic> localData,
    required Map<String, dynamic> remoteData,
  }) {
    final localUpdated = SyncTimestamp.parse(
      localData['updatedAt'] ?? localData['updated_at'],
    );
    final remoteUpdated = SyncTimestamp.parse(
      remoteData['updatedAt'] ?? remoteData['updated_at'],
    );
    final preferLocalOnConflict =
        localUpdated != null &&
        (remoteUpdated == null || localUpdated.isAfter(remoteUpdated));

    final newer = preferLocalOnConflict ? localData : remoteData;
    final older = preferLocalOnConflict ? remoteData : localData;

    final merged = Map<String, dynamic>.from(remoteData);
    newer.forEach((k, v) {
      if (!isEmptyOrDefaultValue(v)) merged[k] = v;
    });
    older.forEach((k, v) {
      if (isEmptyOrDefaultValue(merged[k]) && !isEmptyOrDefaultValue(v)) {
        merged[k] = v;
      }
    });

    // Conteúdo mais rico/completo preservado sempre
    merged['content'] = _preferLongerNonEmpty(
      localData['content'],
      remoteData['content'],
    );

    // Progresso de processamento nunca regride
    final localProcessed = _asBool(
      localData['isProcessed'] ?? localData['is_processed'],
    );
    final remoteProcessed = _asBool(
      remoteData['isProcessed'] ?? remoteData['is_processed'],
    );
    final anyProcessed = localProcessed || remoteProcessed;
    if (localData.containsKey('isProcessed') ||
        remoteData.containsKey('isProcessed')) {
      merged['isProcessed'] = anyProcessed;
    } else if (localData.containsKey('is_processed') ||
        remoteData.containsKey('is_processed')) {
      merged['is_processed'] = anyProcessed;
    }

    // Categoria sugerida específica vence 'Geral'
    final catL =
        (localData['suggestedCategory'] ?? localData['suggested_category'])
            ?.toString();
    final catR =
        (remoteData['suggestedCategory'] ?? remoteData['suggested_category'])
            ?.toString();
    final chosenCat = (catL != null && catL.isNotEmpty && catL != 'Geral')
        ? (preferLocalOnConflict || catR == null || catR == 'Geral'
              ? catL
              : catR)
        : (catR != null && catR.isNotEmpty ? catR : (catL ?? 'Geral'));
    merged['suggestedCategory'] = chosenCat;
    merged.remove('suggested_category');

    // União de anexos
    final mergedAtts = _mergeAttachmentLists(
      localData['attachments'],
      remoteData['attachments'],
    );
    merged['attachments'] = jsonEncode(mergedAtts);

    // União estrutural de metadata JSON
    final metaL = _decodeJsonObject(localData['metadata']);
    final metaR = _decodeJsonObject(remoteData['metadata']);
    final metaMerged = <String, dynamic>{...metaR, ...metaL};

    final permRet =
        _asBool(metaL['permanentRetention']) ||
        _asBool(metaR['permanentRetention']);
    if (metaL.containsKey('permanentRetention') ||
        metaR.containsKey('permanentRetention')) {
      metaMerged['permanentRetention'] = permRet;
    }

    final retDtL = SyncTimestamp.parse(metaL['retentionDate']);
    final retDtR = SyncTimestamp.parse(metaR['retentionDate']);
    if (retDtL != null || retDtR != null) {
      final latestRet =
          (retDtR != null && (retDtL == null || retDtR.isAfter(retDtL)))
          ? retDtR
          : retDtL!;
      metaMerged['retentionDate'] = latestRet.toUtc().toIso8601String();
    }

    if (metaL['email'] is Map || metaR['email'] is Map) {
      final emailL = _decodeJsonObject(metaL['email']);
      final emailR = _decodeJsonObject(metaR['email']);
      final emailMerged = <String, dynamic>{};
      final emailOrder = preferLocalOnConflict
          ? [emailR, emailL]
          : [emailL, emailR];
      for (final src in emailOrder) {
        src.forEach((k, v) {
          if (!isEmptyOrDefaultValue(v) || !emailMerged.containsKey(k)) {
            emailMerged[k] = v;
          }
        });
      }
      if (emailL.containsKey('bodyText') || emailR.containsKey('bodyText')) {
        emailMerged['bodyText'] = _preferLongerNonEmpty(
          emailL['bodyText'],
          emailR['bodyText'],
        );
      }
      if (emailL.containsKey('bodyHtml') || emailR.containsKey('bodyHtml')) {
        emailMerged['bodyHtml'] = _preferLongerNonEmpty(
          emailL['bodyHtml'],
          emailR['bodyHtml'],
        );
      }
      if (emailL.containsKey('subject') || emailR.containsKey('subject')) {
        emailMerged['subject'] = _preferLongerNonEmpty(
          emailL['subject'],
          emailR['subject'],
        );
      }
      if (emailL.containsKey('labels') || emailR.containsKey('labels')) {
        emailMerged['labels'] = _unionStringLists(
          emailL['labels'],
          emailR['labels'],
        );
      }
      if (emailL.containsKey('attachments') ||
          emailR.containsKey('attachments')) {
        emailMerged['attachments'] = _mergeAttachmentLists(
          emailL['attachments'],
          emailR['attachments'],
        );
      }

      // Para leitura no e-mail: se carimbos são muito próximos (ingestão simultânea),
      // preserva Lida=true se qualquer dispositivo marcou; caso contrário respeita o mais recente.
      if (emailL.containsKey('isRead') || emailR.containsKey('isRead')) {
        final diffClose =
            localUpdated == null ||
            remoteUpdated == null ||
            localUpdated.difference(remoteUpdated).abs() <=
                const Duration(seconds: 10);
        if (diffClose) {
          emailMerged['isRead'] =
              _asBool(emailL['isRead']) || _asBool(emailR['isRead']);
        }
      }
      metaMerged['email'] = emailMerged;
    }

    merged['metadata'] = jsonEncode(metaMerged);

    final revL = (localData['revision'] as num?)?.toInt() ?? 1;
    final revR = (remoteData['revision'] as num?)?.toInt() ?? 1;
    merged['revision'] = revL > revR ? revL : revR;

    final maxDt =
        (remoteUpdated != null &&
            (localUpdated == null || remoteUpdated.isAfter(localUpdated)))
        ? remoteUpdated
        : (localUpdated ?? DateTime.now().toUtc());
    merged['updatedAt'] = maxDt.toUtc().toIso8601String();
    merged.remove('updated_at');

    return merged;
  }

  /// Tenta mesclar de forma puramente aditiva duas inserções concorrentes onde
  /// nenhum dos campos não-auditoria contém dois valores distintos e não-vazios.
  static Map<String, dynamic>? tryAdditiveInsertMerge({
    required Map<String, dynamic> localData,
    required Map<String, dynamic> remoteData,
  }) {
    final merged = Map<String, dynamic>.from(remoteData);
    final keys = {...localData.keys, ...remoteData.keys};
    for (final k in keys) {
      if (ignoredAuditKeys.contains(k)) continue;
      final l = localData[k];
      final r = remoteData[k];
      if (valuesEqualNormalized(l, r, fieldKey: k)) {
        if (!isEmptyOrDefaultValue(l) && isEmptyOrDefaultValue(r)) {
          merged[k] = l;
        }
        continue;
      }
      final lEmpty = isEmptyOrDefaultValue(l);
      final rEmpty = isEmptyOrDefaultValue(r);
      if (lEmpty && rEmpty) continue;
      if (!lEmpty && rEmpty) {
        merged[k] = l;
      } else if (lEmpty && !rEmpty) {
        merged[k] = r;
      } else {
        // Ambos possuem valores não-vazios diferentes para o mesmo campo escalar.
        return null;
      }
    }
    final revL = (localData['revision'] as num?)?.toInt() ?? 1;
    final revR = (remoteData['revision'] as num?)?.toInt() ?? 1;
    merged['revision'] = revL > revR ? revL : revR;
    return merged;
  }
}
