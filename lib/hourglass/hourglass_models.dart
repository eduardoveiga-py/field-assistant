import 'dart:convert';
import 'dart:math' as math;

import 'hourglass_publications.dart';
import 'hourglass_sc_visit_models.dart';

enum HourglassTerritoryHealthStatus {
  disabled('Inativo / Desabilitado'),
  assigned('Em Campo Agora (Designado S-13)'),
  neverWorked('Nunca Trabalhado'),
  overdueOver180d('Parado (> 180 dias)'),
  due90To180d('Atenção (90–180 dias)'),
  recentUnder90d('Recente (< 90 dias)');

  final String label;
  const HourglassTerritoryHealthStatus(this.label);
}

class HourglassCongregation {
  final int id;
  final int number;
  final String name;
  final String address;
  final String phone;
  final String? mmTime;
  final int? mmDow;
  final String? wmTime;
  final int? wmDow;
  final String? countryName;
  final String? timezoneName;
  final Map<String, dynamic> raw;

  const HourglassCongregation({
    this.id = 0,
    this.number = 0,
    this.name = '',
    this.address = '',
    this.phone = '',
    this.mmTime,
    this.mmDow,
    this.wmTime,
    this.wmDow,
    this.countryName,
    this.timezoneName,
    this.raw = const {},
  });

  factory HourglassCongregation.fromJson(Map<String, dynamic> json) {
    final country = json['country'];
    final tz = json['timezone'];
    return HourglassCongregation(
      id: (json['id'] as num?)?.toInt() ?? 0,
      number: (json['number'] as num?)?.toInt() ?? 0,
      name: json['name']?.toString() ?? '',
      address: json['address']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      mmTime: json['mmtime']?.toString(),
      mmDow: (json['mmdow'] as num?)?.toInt(),
      wmTime: json['wmtime']?.toString(),
      wmDow: (json['wmdow'] as num?)?.toInt(),
      countryName: country is Map ? country['name']?.toString() : null,
      timezoneName: tz is Map ? tz['name']?.toString() : null,
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    if (id != 0 || !out.containsKey('id')) out['id'] = id;
    if (number != 0 || !out.containsKey('number')) out['number'] = number;
    if (name.isNotEmpty || !out.containsKey('name')) out['name'] = name;
    if (address.isNotEmpty || !out.containsKey('address')) {
      out['address'] = address;
    }
    if (phone.isNotEmpty || !out.containsKey('phone')) out['phone'] = phone;
    if (mmTime != null) out['mmtime'] = mmTime;
    if (mmDow != null) out['mmdow'] = mmDow;
    if (wmTime != null) out['wmtime'] = wmTime;
    if (wmDow != null) out['wmdow'] = wmDow;
    return out;
  }

  String get meetingScheduleSummary {
    const dows = [
      'Domingo',
      'Segunda',
      'Terça',
      'Quarta',
      'Quinta',
      'Sexta',
      'Sábado',
    ];
    String formatSlot(int? dow, String? time, String fallbackLabel) {
      if (dow == null || time == null || time.isEmpty) return '';
      final dowLabel = (dow >= 0 && dow < dows.length) ? dows[dow] : '';
      final shortTime = time.length >= 5 ? time.substring(0, 5) : time;
      return '$fallbackLabel: $dowLabel $shortTime'.trim();
    }

    final parts = [
      formatSlot(mmDow, mmTime, 'Meio de semana'),
      formatSlot(wmDow, wmTime, 'Fim de semana'),
    ].where((p) => p.isNotEmpty).toList();
    return parts.join(' · ');
  }
}

int? _hgParseNullableInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    return int.tryParse(trimmed) ?? double.tryParse(trimmed)?.toInt();
  }
  if (value is Map) {
    return _hgParseNullableInt(
      value['id'] ?? value['user_id'] ?? value['value'],
    );
  }
  return null;
}

class HourglassPublisher {
  final int id;
  final String firstname;
  final String lastname;
  final String middlename;
  final String sex;
  final String birth;
  final String baptism;
  final int? pioneerId;
  final String? appt;
  final String email;
  final String cellphone;
  final String homephone;
  final String otherphone;
  final int? groupId;
  final int? addressId;
  final int? familyId;
  final String status;
  final String firstMonth;
  final String comments;
  final double? rpQuota;
  final List<String> tags;
  final List<Map<String, dynamic>> emergencyContacts;
  final Map<String, dynamic> raw;

  const HourglassPublisher({
    required this.id,
    this.firstname = '',
    this.lastname = '',
    this.middlename = '',
    this.sex = '',
    this.birth = '',
    this.baptism = '',
    this.pioneerId,
    this.appt,
    this.email = '',
    this.cellphone = '',
    this.homephone = '',
    this.otherphone = '',
    this.groupId,
    this.addressId,
    this.familyId,
    this.status = '',
    this.firstMonth = '',
    this.comments = '',
    this.rpQuota,
    this.tags = const [],
    this.emergencyContacts = const [],
    this.raw = const {},
  });

  factory HourglassPublisher.fromJson(Map<String, dynamic> json) {
    final ecRaw = json['emergencycontacts'];
    final ecs = ecRaw is List
        ? ecRaw
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : const <Map<String, dynamic>>[];
    final rawTags = json['tags'];
    final tagsList = List<String>.from(
      HourglassTagParser.parseTagNames(rawTags),
    );
    final extraRaw = json['fa_extra_tags'];
    if (extraRaw != null) {
      final seenLower = tagsList.map((e) => e.toLowerCase()).toSet();
      for (final et in HourglassTagParser.parseTagNames(extraRaw)) {
        if (seenLower.add(et.toLowerCase())) {
          tagsList.add(et);
        }
      }
    }

    return HourglassPublisher(
      id: (json['id'] as num?)?.toInt() ?? 0,
      firstname: json['firstname']?.toString() ?? '',
      lastname: json['lastname']?.toString() ?? '',
      middlename: json['middlename']?.toString() ?? '',
      sex: json['sex']?.toString() ?? '',
      birth: json['birth']?.toString() ?? '',
      baptism: json['baptism']?.toString() ?? '',
      pioneerId: (json['pioneerid'] as num?)?.toInt(),
      appt: json['appt']?.toString(),
      email: json['email']?.toString() ?? '',
      cellphone: json['cellphone']?.toString() ?? '',
      homephone: json['homephone']?.toString() ?? '',
      otherphone: json['otherphone']?.toString() ?? '',
      groupId: _hgParseNullableInt(
        json['group_id'] ??
            json['groupId'] ??
            json['fs_group_id'] ??
            json['fsGroupId'] ??
            json['group'],
      ),
      addressId: (json['address_id'] as num?)?.toInt(),
      familyId: (json['family_id'] as num?)?.toInt(),
      status: json['status']?.toString() ?? '',
      firstMonth: json['firstmonth']?.toString() ?? '',
      comments: json['comments']?.toString() ?? '',
      rpQuota: (json['rpquota'] as num?)?.toDouble(),
      tags: tagsList,
      emergencyContacts: ecs,
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out['id'] = id;
    out['firstname'] = firstname;
    out['lastname'] = lastname;
    out['middlename'] = middlename;
    if (sex.isNotEmpty) out['sex'] = sex;
    if (birth.isNotEmpty) out['birth'] = birth;
    if (baptism.isNotEmpty) out['baptism'] = baptism;
    out['pioneerid'] = pioneerId;
    out['appt'] = appt;
    if (email.isNotEmpty) out['email'] = email;
    if (cellphone.isNotEmpty) out['cellphone'] = cellphone;
    if (homephone.isNotEmpty) out['homephone'] = homephone;
    if (otherphone.isNotEmpty) out['otherphone'] = otherphone;
    out['group_id'] = groupId;
    out['address_id'] = addressId;
    out['family_id'] = familyId;
    out['status'] = status;
    if (firstMonth.isNotEmpty) out['firstmonth'] = firstMonth;
    if (comments.isNotEmpty) out['comments'] = comments;
    out['rpquota'] = rpQuota;
    out['tags'] = tags;
    if (emergencyContacts.isNotEmpty || out.containsKey('emergencycontacts')) {
      out['emergencycontacts'] = emergencyContacts;
    }
    return out;
  }

  String get fullName {
    final parts = [
      firstname.trim(),
      middlename.trim(),
      lastname.trim(),
    ].where((p) => p.isNotEmpty).toList();
    return parts.isEmpty ? 'Publicador #$id' : parts.join(' ');
  }

  String get shortDisplayName {
    final f = firstname.trim();
    final l = lastname.trim();
    if (f.isNotEmpty && l.isNotEmpty) return '$f $l';
    return fullName;
  }

  String get displayPhone {
    for (final p in [cellphone, homephone, otherphone]) {
      final t = p.trim();
      if (t.isNotEmpty) return t;
    }
    return '';
  }

  bool get isElder => (appt ?? '').toLowerCase() == 'elder';
  bool get isMs => (appt ?? '').toLowerCase() == 'ms';

  bool get hasLocalSpecialOverride => raw['fa_special_pioneer'] == true;

  bool get isSpecialPioneer {
    final override = raw['fa_special_pioneer'];
    if (override is bool) return override;
    final lower = status.toLowerCase();
    if (lower.contains('special') || lower.contains('especial')) return true;
    return tags.any((t) {
      final tl = t.toLowerCase();
      return tl.contains('pioneiro especial') || tl.contains('special pioneer');
    });
  }

  bool get isRegularPioneer {
    if (isSpecialPioneer) return false;
    final lower = status.toLowerCase();
    return lower.contains('regular pioneer') ||
        lower.contains('pioneiro regular');
  }

  bool get isContinuousAuxPioneer {
    if (isSpecialPioneer || isRegularPioneer) return false;
    final lower = status.toLowerCase();
    return lower.contains('auxiliary pioneer') ||
        lower.contains('pioneiro auxiliar');
  }

  bool get isNativeTicuna {
    final override = raw['fa_native_ticuna'];
    if (override is bool) return override;
    if (raw['native'] == true || raw['ticuna'] == true) return true;
    if (tags.any((t) {
      final tl = t.toLowerCase();
      return tl.contains('nativ') || tl.contains('ticuna');
    })) {
      return true;
    }
    return comments.toLowerCase().contains('ticuna');
  }

  bool get isBaptized {
    final lower = status.toLowerCase().trim();
    if (lower.isEmpty) return false;
    return !lower.contains('unbaptized') &&
        !lower.contains('não batiz') &&
        !lower.contains('nao batiz');
  }

  bool get isInactive => status.toLowerCase().contains('inactive');

  bool get isExplicitlyUngrouped => raw['fa_no_group'] == true;

  /// Etiquetas extras atribuídas ao publicador (ex.: "Grupo de Construção").
  /// Combina `fa_extra_tags` com eventuais tags personalizadas em `tags` mantendo
  /// deduplicação case-insensitive.
  List<String> get extraTags {
    final seen = <String>{};
    final out = <String>[];
    if (raw['fa_extra_tags'] != null) {
      for (final t in HourglassTagParser.parseTagNames(raw['fa_extra_tags'])) {
        final clean = t.trim();
        if (clean.isEmpty) continue;
        if (seen.add(clean.toLowerCase())) {
          out.add(clean);
        }
      }
    }
    for (final t in tags) {
      final clean = t.trim();
      if (clean.isEmpty) continue;
      final tl = clean.toLowerCase();
      if (tl == 'nativo' ||
          tl == 'ticuna' ||
          tl == 'indígena' ||
          tl == 'indigena') {
        continue;
      }
      if (seen.add(tl)) {
        out.add(clean);
      }
    }
    return out;
  }

  HourglassPublisher copyWith({
    String? firstname,
    String? lastname,
    String? middlename,
    String? sex,
    String? birth,
    String? baptism,
    int? pioneerId,
    bool clearPioneerId = false,
    String? appt,
    bool clearAppt = false,
    String? email,
    String? cellphone,
    String? homephone,
    String? otherphone,
    int? groupId,
    bool clearGroupId = false,
    int? addressId,
    bool clearAddressId = false,
    int? familyId,
    bool clearFamilyId = false,
    String? status,
    String? firstMonth,
    String? comments,
    double? rpQuota,
    bool clearRpQuota = false,
    bool? isSpecialPioneerOverride,
    bool? isNativeTicunaOverride,
    List<String>? extraTags,
    List<String>? tags,
    List<Map<String, dynamic>>? emergencyContacts,
  }) {
    final nextRaw = Map<String, dynamic>.from(raw);
    if (clearGroupId) {
      nextRaw['fa_no_group'] = true;
    } else if (groupId != null) {
      nextRaw.remove('fa_no_group');
    }
    if (isSpecialPioneerOverride != null) {
      nextRaw['fa_special_pioneer'] = isSpecialPioneerOverride;
    }
    if (isNativeTicunaOverride != null) {
      nextRaw['fa_native_ticuna'] = isNativeTicunaOverride;
    }

    var nextTags = tags ?? this.tags;
    if (extraTags != null) {
      final prevExtraLower = this.extraTags.map((e) => e.toLowerCase()).toSet();
      final cleanedExtra = <String>[];
      final seen = <String>{};
      for (final t in extraTags) {
        final clean = t.trim();
        if (clean.isEmpty) continue;
        if (seen.add(clean.toLowerCase())) {
          cleanedExtra.add(clean);
        }
      }
      nextRaw['fa_extra_tags'] = cleanedExtra;
      final merged = <String>[
        for (final t in nextTags)
          if (!prevExtraLower.contains(t.trim().toLowerCase())) t,
      ];
      final mergedLower = merged.map((e) => e.trim().toLowerCase()).toSet();
      for (final t in cleanedExtra) {
        if (mergedLower.add(t.toLowerCase())) {
          merged.add(t);
        }
      }
      nextTags = merged;
    }
    if (tags != null || extraTags != null) {
      nextRaw['tags'] = nextTags;
    }

    return HourglassPublisher(
      id: id,
      firstname: firstname ?? this.firstname,
      lastname: lastname ?? this.lastname,
      middlename: middlename ?? this.middlename,
      sex: sex ?? this.sex,
      birth: birth ?? this.birth,
      baptism: baptism ?? this.baptism,
      pioneerId: clearPioneerId ? null : (pioneerId ?? this.pioneerId),
      appt: clearAppt ? null : (appt ?? this.appt),
      email: email ?? this.email,
      cellphone: cellphone ?? this.cellphone,
      homephone: homephone ?? this.homephone,
      otherphone: otherphone ?? this.otherphone,
      groupId: clearGroupId ? null : (groupId ?? this.groupId),
      addressId: clearAddressId ? null : (addressId ?? this.addressId),
      familyId: clearFamilyId ? null : (familyId ?? this.familyId),
      status: status ?? this.status,
      firstMonth: firstMonth ?? this.firstMonth,
      comments: comments ?? this.comments,
      rpQuota: clearRpQuota ? null : (rpQuota ?? this.rpQuota),
      tags: nextTags,
      emergencyContacts: emergencyContacts ?? this.emergencyContacts,
      raw: nextRaw,
    );
  }

  String get statusPt {
    if (isSpecialPioneer) return 'Pioneiro Especial';
    if (isRegularPioneer) return 'Pioneiro Regular';
    if (isContinuousAuxPioneer) return 'Pioneiro Auxiliar Contínuo';
    final s = status.toLowerCase();
    if (s.contains('unbaptized')) return 'Publicador Não Batizado';
    if (s.contains('inactive')) return 'Inativo';
    if (s.contains('baptized')) return 'Publicador Batizado';
    return status.isEmpty ? 'Publicador' : status;
  }

  String get apptPt {
    final a = (appt ?? '').toLowerCase();
    if (a == 'elder') return 'Ancião';
    if (a == 'ms') return 'Servo Ministerial';
    return '';
  }
}

class HourglassNotPublisher {
  final int id;
  final int? userId;
  final String firstname;
  final String lastname;
  final String status;
  final String reason;
  final String phone;
  final String comments;
  final Map<String, dynamic> raw;

  const HourglassNotPublisher({
    required this.id,
    this.userId,
    this.firstname = '',
    this.lastname = '',
    this.status = '',
    this.reason = '',
    this.phone = '',
    this.comments = '',
    this.raw = const {},
  });

  factory HourglassNotPublisher.fromJson(Map<String, dynamic> json) {
    final cell = json['cellphone']?.toString().trim() ?? '';
    final home = json['homephone']?.toString().trim() ?? '';
    final other = json['otherphone']?.toString().trim() ?? '';
    final pickedPhone = cell.isNotEmpty
        ? cell
        : (home.isNotEmpty ? home : other);
    return HourglassNotPublisher(
      id: (json['id'] as num?)?.toInt() ?? 0,
      userId: (json['users_id'] as num?)?.toInt(),
      firstname: json['firstname']?.toString() ?? '',
      lastname: json['lastname']?.toString() ?? '',
      status: json['status']?.toString() ?? '',
      reason: json['npreason']?.toString() ?? '',
      phone: pickedPhone,
      comments: json['comments']?.toString() ?? '',
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out['id'] = id;
    if (userId != null) out['users_id'] = userId;
    out['firstname'] = firstname;
    out['lastname'] = lastname;
    if (status.isNotEmpty) out['status'] = status;
    if (reason.isNotEmpty) out['npreason'] = reason;
    if (comments.isNotEmpty) out['comments'] = comments;
    return out;
  }

  String get fullName {
    final f = firstname.trim();
    final l = lastname.trim();
    final combined = '$f $l'.trim();
    return combined.isEmpty ? 'Registro #$id' : combined;
  }
}

class HourglassFsGroup {
  final int id;
  final String name;
  final int? overseerId;
  final int? assistantId;
  final String notes;
  final List<int> memberIds;
  final Map<String, dynamic> raw;

  const HourglassFsGroup({
    required this.id,
    this.name = '',
    this.overseerId,
    this.assistantId,
    this.notes = '',
    this.memberIds = const [],
    this.raw = const {},
  });

  factory HourglassFsGroup.fromJson(Map<String, dynamic> json) {
    final rawMembers = json.containsKey('fa_member_ids')
        ? json['fa_member_ids']
        : (json['members'] ??
              json['publishers'] ??
              json['users'] ??
              json['memberIds']);
    final memberIds = <int>[];
    if (rawMembers is List) {
      for (final m in rawMembers) {
        final pid = _hgParseNullableInt(m);
        if (pid != null && pid > 0) memberIds.add(pid);
      }
    }
    final parsedId =
        _hgParseNullableInt(
          json['id'] ?? json['group_id'] ?? json['groupId'] ?? json['number'],
        ) ??
        0;
    final parsedName =
        (json['name'] ?? json['title'] ?? json['label'])?.toString().trim() ??
        '';
    return HourglassFsGroup(
      id: parsedId,
      name: parsedName.isNotEmpty
          ? parsedName
          : (parsedId > 0 ? 'Grupo $parsedId' : ''),
      overseerId: _hgParseNullableInt(
        json['overseer_id'] ?? json['overseerId'] ?? json['overseer'],
      ),
      assistantId: _hgParseNullableInt(
        json['assistant_id'] ?? json['assistantId'] ?? json['assistant'],
      ),
      notes: json['notes']?.toString() ?? '',
      memberIds: memberIds,
      raw: Map<String, dynamic>.from(json),
    );
  }

  HourglassFsGroup copyWith({
    String? name,
    int? overseerId,
    bool clearOverseerId = false,
    int? assistantId,
    bool clearAssistantId = false,
    String? notes,
    List<int>? memberIds,
    Map<String, dynamic>? raw,
  }) {
    final nextRaw = raw != null
        ? Map<String, dynamic>.from(raw)
        : Map<String, dynamic>.from(this.raw);
    nextRaw['fa_group_override'] = true;
    return HourglassFsGroup(
      id: id,
      name: name ?? this.name,
      overseerId: clearOverseerId ? null : (overseerId ?? this.overseerId),
      assistantId: clearAssistantId ? null : (assistantId ?? this.assistantId),
      notes: notes ?? this.notes,
      memberIds: memberIds ?? this.memberIds,
      raw: nextRaw,
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out['id'] = id;
    out['name'] = name;
    out['overseer_id'] = overseerId;
    out['assistant_id'] = assistantId;
    if (notes.isNotEmpty) out['notes'] = notes;
    out['fa_member_ids'] = memberIds;
    return out;
  }
}

/// Detalhamento de participação na assistência (Salão, Nativos, Zoom, WhatsApp) por reunião (MS / FS),
/// suportando tanto totais mensais quanto lançamento semanal (`S1..S5`) idêntico ao S-88.
class HourglassAttendanceChannels {
  static const List<int?> _emptyWeeks = [null, null, null, null, null];

  final int? mwNativos;
  final int? weNativos;
  final int? mwHallTotal;
  final int? weHallTotal;
  final int? mwHallNativos;
  final int? weHallNativos;
  final int? mwZoomTotal;
  final int? weZoomTotal;
  final int? mwZoomNativos;
  final int? weZoomNativos;
  final int? mwWhatsappTotal;
  final int? weWhatsappTotal;
  final int? mwWhatsappNativos;
  final int? weWhatsappNativos;

  final List<int?> mwNativosWeeks;
  final List<int?> weNativosWeeks;
  final List<int?> mwHallTotalWeeks;
  final List<int?> weHallTotalWeeks;
  final List<int?> mwHallNativosWeeks;
  final List<int?> weHallNativosWeeks;
  final List<int?> mwZoomTotalWeeks;
  final List<int?> weZoomTotalWeeks;
  final List<int?> mwZoomNativosWeeks;
  final List<int?> weZoomNativosWeeks;
  final List<int?> mwWhatsappTotalWeeks;
  final List<int?> weWhatsappTotalWeeks;
  final List<int?> mwWhatsappNativosWeeks;
  final List<int?> weWhatsappNativosWeeks;

  const HourglassAttendanceChannels({
    this.mwNativos,
    this.weNativos,
    this.mwHallTotal,
    this.weHallTotal,
    this.mwHallNativos,
    this.weHallNativos,
    this.mwZoomTotal,
    this.weZoomTotal,
    this.mwZoomNativos,
    this.weZoomNativos,
    this.mwWhatsappTotal,
    this.weWhatsappTotal,
    this.mwWhatsappNativos,
    this.weWhatsappNativos,
    this.mwNativosWeeks = _emptyWeeks,
    this.weNativosWeeks = _emptyWeeks,
    this.mwHallTotalWeeks = _emptyWeeks,
    this.weHallTotalWeeks = _emptyWeeks,
    this.mwHallNativosWeeks = _emptyWeeks,
    this.weHallNativosWeeks = _emptyWeeks,
    this.mwZoomTotalWeeks = _emptyWeeks,
    this.weZoomTotalWeeks = _emptyWeeks,
    this.mwZoomNativosWeeks = _emptyWeeks,
    this.weZoomNativosWeeks = _emptyWeeks,
    this.mwWhatsappTotalWeeks = _emptyWeeks,
    this.weWhatsappTotalWeeks = _emptyWeeks,
    this.mwWhatsappNativosWeeks = _emptyWeeks,
    this.weWhatsappNativosWeeks = _emptyWeeks,
  });

  static List<int?> normalizeNonNegWeeks(List<int?>? src) => [
    for (var i = 0; i < 5; i++)
      (src != null && i < src.length && src[i] != null && src[i]! >= 0)
          ? src[i]
          : null,
  ];

  static double? _avgFrom(List<int?> weeks, int? scalarFallback) {
    final vals = weeks.whereType<int>().where((v) => v >= 0).toList();
    if (vals.isNotEmpty) {
      return vals.fold<int>(0, (s, v) => s + v) / vals.length;
    }
    return scalarFallback?.toDouble();
  }

  static int? _roundedFrom(List<int?> weeks, int? scalarFallback) {
    final a = _avgFrom(weeks, scalarFallback);
    return a?.round();
  }

  static List<int?> _parseWeeks(dynamic raw) {
    if (raw is! List) return _emptyWeeks;
    return [
      for (var i = 0; i < 5; i++)
        (i < raw.length)
            ? () {
                final v = _hgParseNullableInt(raw[i]);
                return (v != null && v >= 0) ? v : null;
              }()
            : null,
    ];
  }

  static double? _sumNullable(double? a, double? b) {
    if (a == null && b == null) return null;
    return (a ?? 0.0) + (b ?? 0.0);
  }

  factory HourglassAttendanceChannels.fromWeekly({
    List<int?>? mwNativosWeeks,
    List<int?>? weNativosWeeks,
    List<int?>? mwHallTotalWeeks,
    List<int?>? weHallTotalWeeks,
    List<int?>? mwHallNativosWeeks,
    List<int?>? weHallNativosWeeks,
    List<int?>? mwZoomTotalWeeks,
    List<int?>? weZoomTotalWeeks,
    List<int?>? mwZoomNativosWeeks,
    List<int?>? weZoomNativosWeeks,
    List<int?>? mwWhatsappTotalWeeks,
    List<int?>? weWhatsappTotalWeeks,
    List<int?>? mwWhatsappNativosWeeks,
    List<int?>? weWhatsappNativosWeeks,
    int? mwNativosFallback,
    int? weNativosFallback,
    int? mwHallTotalFallback,
    int? weHallTotalFallback,
    int? mwHallNativosFallback,
    int? weHallNativosFallback,
    int? mwZoomTotalFallback,
    int? weZoomTotalFallback,
    int? mwZoomNativosFallback,
    int? weZoomNativosFallback,
    int? mwWhatsappTotalFallback,
    int? weWhatsappTotalFallback,
    int? mwWhatsappNativosFallback,
    int? weWhatsappNativosFallback,
  }) {
    final nMwNat = normalizeNonNegWeeks(mwNativosWeeks);
    final nWeNat = normalizeNonNegWeeks(weNativosWeeks);
    final nMwHallTot = normalizeNonNegWeeks(mwHallTotalWeeks);
    final nWeHallTot = normalizeNonNegWeeks(weHallTotalWeeks);
    final nMwHallNat = normalizeNonNegWeeks(mwHallNativosWeeks);
    final nWeHallNat = normalizeNonNegWeeks(weHallNativosWeeks);
    final nMwZoomTot = normalizeNonNegWeeks(mwZoomTotalWeeks);
    final nWeZoomTot = normalizeNonNegWeeks(weZoomTotalWeeks);
    final nMwZoomNat = normalizeNonNegWeeks(mwZoomNativosWeeks);
    final nWeZoomNat = normalizeNonNegWeeks(weZoomNativosWeeks);
    final nMwWaTot = normalizeNonNegWeeks(mwWhatsappTotalWeeks);
    final nWeWaTot = normalizeNonNegWeeks(weWhatsappTotalWeeks);
    final nMwWaNat = normalizeNonNegWeeks(mwWhatsappNativosWeeks);
    final nWeWaNat = normalizeNonNegWeeks(weWhatsappNativosWeeks);
    return HourglassAttendanceChannels(
      mwNativosWeeks: nMwNat,
      weNativosWeeks: nWeNat,
      mwHallTotalWeeks: nMwHallTot,
      weHallTotalWeeks: nWeHallTot,
      mwHallNativosWeeks: nMwHallNat,
      weHallNativosWeeks: nWeHallNat,
      mwZoomTotalWeeks: nMwZoomTot,
      weZoomTotalWeeks: nWeZoomTot,
      mwZoomNativosWeeks: nMwZoomNat,
      weZoomNativosWeeks: nWeZoomNat,
      mwWhatsappTotalWeeks: nMwWaTot,
      weWhatsappTotalWeeks: nWeWaTot,
      mwWhatsappNativosWeeks: nMwWaNat,
      weWhatsappNativosWeeks: nWeWaNat,
      mwNativos: _roundedFrom(nMwNat, mwNativosFallback),
      weNativos: _roundedFrom(nWeNat, weNativosFallback),
      mwHallTotal: _roundedFrom(nMwHallTot, mwHallTotalFallback),
      weHallTotal: _roundedFrom(nWeHallTot, weHallTotalFallback),
      mwHallNativos: _roundedFrom(nMwHallNat, mwHallNativosFallback),
      weHallNativos: _roundedFrom(nWeHallNat, weHallNativosFallback),
      mwZoomTotal: _roundedFrom(nMwZoomTot, mwZoomTotalFallback),
      weZoomTotal: _roundedFrom(nWeZoomTot, weZoomTotalFallback),
      mwZoomNativos: _roundedFrom(nMwZoomNat, mwZoomNativosFallback),
      weZoomNativos: _roundedFrom(nWeZoomNat, weZoomNativosFallback),
      mwWhatsappTotal: _roundedFrom(nMwWaTot, mwWhatsappTotalFallback),
      weWhatsappTotal: _roundedFrom(nWeWaTot, weWhatsappTotalFallback),
      mwWhatsappNativos: _roundedFrom(nMwWaNat, mwWhatsappNativosFallback),
      weWhatsappNativos: _roundedFrom(nWeWaNat, weWhatsappNativosFallback),
    );
  }

  double? get mwNativosAvg => _avgFrom(mwNativosWeeks, mwNativos);
  double? get weNativosAvg => _avgFrom(weNativosWeeks, weNativos);
  double? get mwHallTotalAvg => _avgFrom(mwHallTotalWeeks, mwHallTotal);
  double? get weHallTotalAvg => _avgFrom(weHallTotalWeeks, weHallTotal);
  double? get mwHallNativosAvg => _avgFrom(mwHallNativosWeeks, mwHallNativos);
  double? get weHallNativosAvg => _avgFrom(weHallNativosWeeks, weHallNativos);
  double? get mwZoomTotalAvg => _avgFrom(mwZoomTotalWeeks, mwZoomTotal);
  double? get weZoomTotalAvg => _avgFrom(weZoomTotalWeeks, weZoomTotal);
  double? get mwZoomNativosAvg => _avgFrom(mwZoomNativosWeeks, mwZoomNativos);
  double? get weZoomNativosAvg => _avgFrom(weZoomNativosWeeks, weZoomNativos);
  double? get mwWhatsappTotalAvg =>
      _avgFrom(mwWhatsappTotalWeeks, mwWhatsappTotal);
  double? get weWhatsappTotalAvg =>
      _avgFrom(weWhatsappTotalWeeks, weWhatsappTotal);
  double? get mwWhatsappNativosAvg =>
      _avgFrom(mwWhatsappNativosWeeks, mwWhatsappNativos);
  double? get weWhatsappNativosAvg =>
      _avgFrom(weWhatsappNativosWeeks, weWhatsappNativos);

  double? get mwRemoteTotalAvg =>
      _sumNullable(mwZoomTotalAvg, mwWhatsappTotalAvg);
  double? get weRemoteTotalAvg =>
      _sumNullable(weZoomTotalAvg, weWhatsappTotalAvg);
  double? get mwRemoteNativosAvg =>
      _sumNullable(mwZoomNativosAvg, mwWhatsappNativosAvg);
  double? get weRemoteNativosAvg =>
      _sumNullable(weZoomNativosAvg, weWhatsappNativosAvg);

  bool get hasNativosData => mwNativosAvg != null || weNativosAvg != null;
  bool get hasHallData =>
      mwHallTotalAvg != null ||
      weHallTotalAvg != null ||
      mwHallNativosAvg != null ||
      weHallNativosAvg != null;
  bool get hasZoomData =>
      mwZoomTotalAvg != null ||
      weZoomTotalAvg != null ||
      mwZoomNativosAvg != null ||
      weZoomNativosAvg != null;
  bool get hasWhatsappData =>
      mwWhatsappTotalAvg != null ||
      weWhatsappTotalAvg != null ||
      mwWhatsappNativosAvg != null ||
      weWhatsappNativosAvg != null;

  bool get hasAnyData =>
      hasNativosData || hasHallData || hasZoomData || hasWhatsappData;

  factory HourglassAttendanceChannels.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const HourglassAttendanceChannels();
    final mwNatW = _parseWeeks(json['mwNativosW']);
    final weNatW = _parseWeeks(json['weNativosW']);
    final mwHallTotW = _parseWeeks(json['mwHallTotalW']);
    final weHallTotW = _parseWeeks(json['weHallTotalW']);
    final mwHallNatW = _parseWeeks(json['mwHallNativosW']);
    final weHallNatW = _parseWeeks(json['weHallNativosW']);
    final mwZoomTotW = _parseWeeks(json['mwZoomTotalW']);
    final weZoomTotW = _parseWeeks(json['weZoomTotalW']);
    final mwZoomNatW = _parseWeeks(json['mwZoomNativosW']);
    final weZoomNatW = _parseWeeks(json['weZoomNativosW']);
    final mwWaTotW = _parseWeeks(json['mwWhatsappTotalW']);
    final weWaTotW = _parseWeeks(json['weWhatsappTotalW']);
    final mwWaNatW = _parseWeeks(json['mwWhatsappNativosW']);
    final weWaNatW = _parseWeeks(json['weWhatsappNativosW']);

    return HourglassAttendanceChannels(
      mwNativosWeeks: mwNatW,
      weNativosWeeks: weNatW,
      mwHallTotalWeeks: mwHallTotW,
      weHallTotalWeeks: weHallTotW,
      mwHallNativosWeeks: mwHallNatW,
      weHallNativosWeeks: weHallNatW,
      mwZoomTotalWeeks: mwZoomTotW,
      weZoomTotalWeeks: weZoomTotW,
      mwZoomNativosWeeks: mwZoomNatW,
      weZoomNativosWeeks: weZoomNatW,
      mwWhatsappTotalWeeks: mwWaTotW,
      weWhatsappTotalWeeks: weWaTotW,
      mwWhatsappNativosWeeks: mwWaNatW,
      weWhatsappNativosWeeks: weWaNatW,
      mwNativos: _roundedFrom(mwNatW, _hgParseNullableInt(json['mwNativos'])),
      weNativos: _roundedFrom(weNatW, _hgParseNullableInt(json['weNativos'])),
      mwHallTotal: _roundedFrom(
        mwHallTotW,
        _hgParseNullableInt(json['mwHallTotal']),
      ),
      weHallTotal: _roundedFrom(
        weHallTotW,
        _hgParseNullableInt(json['weHallTotal']),
      ),
      mwHallNativos: _roundedFrom(
        mwHallNatW,
        _hgParseNullableInt(json['mwHallNativos']),
      ),
      weHallNativos: _roundedFrom(
        weHallNatW,
        _hgParseNullableInt(json['weHallNativos']),
      ),
      mwZoomTotal: _roundedFrom(
        mwZoomTotW,
        _hgParseNullableInt(json['mwZoomTotal']),
      ),
      weZoomTotal: _roundedFrom(
        weZoomTotW,
        _hgParseNullableInt(json['weZoomTotal']),
      ),
      mwZoomNativos: _roundedFrom(
        mwZoomNatW,
        _hgParseNullableInt(json['mwZoomNativos']),
      ),
      weZoomNativos: _roundedFrom(
        weZoomNatW,
        _hgParseNullableInt(json['weZoomNativos']),
      ),
      mwWhatsappTotal: _roundedFrom(
        mwWaTotW,
        _hgParseNullableInt(json['mwWhatsappTotal']),
      ),
      weWhatsappTotal: _roundedFrom(
        weWaTotW,
        _hgParseNullableInt(json['weWhatsappTotal']),
      ),
      mwWhatsappNativos: _roundedFrom(
        mwWaNatW,
        _hgParseNullableInt(json['mwWhatsappNativos']),
      ),
      weWhatsappNativos: _roundedFrom(
        weWaNatW,
        _hgParseNullableInt(json['weWhatsappNativos']),
      ),
    );
  }

  Map<String, dynamic> toJson() {
    final out = <String, dynamic>{};
    void put(String scalarKey, String weeksKey, int? scalar, List<int?> weeks) {
      final hasW = weeks.any((e) => e != null);
      final resolved = hasW ? _roundedFrom(weeks, scalar) : scalar;
      if (resolved != null) out[scalarKey] = resolved;
      if (hasW) out[weeksKey] = weeks;
    }

    put('mwNativos', 'mwNativosW', mwNativos, mwNativosWeeks);
    put('weNativos', 'weNativosW', weNativos, weNativosWeeks);
    put('mwHallTotal', 'mwHallTotalW', mwHallTotal, mwHallTotalWeeks);
    put('weHallTotal', 'weHallTotalW', weHallTotal, weHallTotalWeeks);
    put('mwHallNativos', 'mwHallNativosW', mwHallNativos, mwHallNativosWeeks);
    put('weHallNativos', 'weHallNativosW', weHallNativos, weHallNativosWeeks);
    put('mwZoomTotal', 'mwZoomTotalW', mwZoomTotal, mwZoomTotalWeeks);
    put('weZoomTotal', 'weZoomTotalW', weZoomTotal, weZoomTotalWeeks);
    put('mwZoomNativos', 'mwZoomNativosW', mwZoomNativos, mwZoomNativosWeeks);
    put('weZoomNativos', 'weZoomNativosW', weZoomNativos, weZoomNativosWeeks);
    put(
      'mwWhatsappTotal',
      'mwWhatsappTotalW',
      mwWhatsappTotal,
      mwWhatsappTotalWeeks,
    );
    put(
      'weWhatsappTotal',
      'weWhatsappTotalW',
      weWhatsappTotal,
      weWhatsappTotalWeeks,
    );
    put(
      'mwWhatsappNativos',
      'mwWhatsappNativosW',
      mwWhatsappNativos,
      mwWhatsappNativosWeeks,
    );
    put(
      'weWhatsappNativos',
      'weWhatsappNativosW',
      weWhatsappNativos,
      weWhatsappNativosWeeks,
    );
    return out;
  }
}

class HourglassAttendanceRow {
  final String month;
  final int attendanceGroupId;
  final List<int?> mwWeeks;
  final List<int?> weWeeks;
  final double mwAvg;
  final int mwCount;
  final int mwTotal;
  final double weAvg;
  final int weCount;
  final int weTotal;
  final Map<String, dynamic> raw;

  const HourglassAttendanceRow({
    required this.month,
    this.attendanceGroupId = 0,
    this.mwWeeks = const [null, null, null, null, null],
    this.weWeeks = const [null, null, null, null, null],
    this.mwAvg = 0,
    this.mwCount = 0,
    this.mwTotal = 0,
    this.weAvg = 0,
    this.weCount = 0,
    this.weTotal = 0,
    this.raw = const {},
  });

  HourglassAttendanceChannels get channels {
    final sub = raw['fa_channels'];
    if (sub is Map) {
      return HourglassAttendanceChannels.fromJson(
        Map<String, dynamic>.from(sub),
      );
    }
    return const HourglassAttendanceChannels();
  }

  /// Resolve total e média semanal oficial de Nativos para Quinta ou Sábado
  /// usando sempre a soma de canais válidos (`Salão + Zoom + WhatsApp`) com fallback
  /// em `mwNativosW`/`weNativosW` e máscara estrita nas semanas com reunião (`S-88`).
  ({int? totalNativos, double? avgNativos}) resolvedNativesSummary({
    required bool isWeekend,
  }) {
    final ch = channels;
    final s88Weeks = isWeekend ? weWeeks : mwWeeks;
    final sideHasWeeks = s88Weeks.any((e) => e != null && e > 0);
    final rawCount = isWeekend ? weCount : mwCount;
    final nonNullS88Count = s88Weeks
        .whereType<int>()
        .where((v) => v > 0)
        .length;
    final meetingsCount = rawCount > 0
        ? rawCount
        : (nonNullS88Count > 0 ? nonNullS88Count : 0);

    final directWeeks = isWeekend ? ch.weNativosWeeks : ch.mwNativosWeeks;
    final hallWeeks = isWeekend ? ch.weHallNativosWeeks : ch.mwHallNativosWeeks;
    final zoomWeeks = isWeekend ? ch.weZoomNativosWeeks : ch.mwZoomNativosWeeks;
    final waWeeks = isWeekend
        ? ch.weWhatsappNativosWeeks
        : ch.mwWhatsappNativosWeeks;

    var weekSum = 0;
    var weekCount = 0;
    for (var i = 0; i < 5; i++) {
      if (sideHasWeeks &&
          (i >= s88Weeks.length || s88Weeks[i] == null || s88Weeks[i]! <= 0)) {
        continue;
      }
      final h = hallWeeks[i];
      final z = zoomWeeks[i];
      final w = waWeeks[i];
      if (h != null || z != null || w != null) {
        weekSum += (h ?? 0) + (z ?? 0) + (w ?? 0);
        weekCount++;
      } else if (directWeeks[i] != null) {
        weekSum += directWeeks[i]!;
        weekCount++;
      }
    }
    if (weekCount > 0) {
      final denom = (meetingsCount > 0 && weekCount > meetingsCount)
          ? meetingsCount
          : weekCount;
      return (totalNativos: weekSum, avgNativos: weekSum / denom);
    }

    final scalarNat = isWeekend ? ch.weNativosAvg : ch.mwNativosAvg;
    if (scalarNat != null) {
      final estTot = meetingsCount > 0
          ? (scalarNat * meetingsCount).round()
          : scalarNat.round();
      return (totalNativos: estTot, avgNativos: scalarNat);
    }

    final hSc = isWeekend ? ch.weHallNativos : ch.mwHallNativos;
    final zSc = isWeekend ? ch.weZoomNativos : ch.mwZoomNativos;
    final wSc = isWeekend ? ch.weWhatsappNativos : ch.mwWhatsappNativos;
    if (hSc != null || zSc != null || wSc != null) {
      final sumAvg = ((hSc ?? 0) + (zSc ?? 0) + (wSc ?? 0)).toDouble();
      final estTot = meetingsCount > 0
          ? (sumAvg * meetingsCount).round()
          : sumAvg.round();
      return (totalNativos: estTot, avgNativos: sumAvg);
    }
    return (totalNativos: null, avgNativos: null);
  }

  /// Calcula a média semanal de um canal específico (`Zoom`, `WhatsApp`, `Salão`)
  /// ignorando slots de semana em que não houve reunião no S-88.
  double? resolvedChannelWeekAvg(
    List<int?> channelWeeks,
    int? scalarFallback, {
    required bool isWeekend,
  }) {
    final s88Weeks = isWeekend ? weWeeks : mwWeeks;
    final sideHasWeeks = s88Weeks.any((e) => e != null && e > 0);
    final vals = <int>[];
    for (var i = 0; i < 5; i++) {
      if (sideHasWeeks &&
          (i >= s88Weeks.length || s88Weeks[i] == null || s88Weeks[i]! <= 0)) {
        continue;
      }
      final v = i < channelWeeks.length ? channelWeeks[i] : null;
      if (v != null && v >= 0) {
        vals.add(v);
      }
    }
    if (vals.isNotEmpty) {
      return vals.fold<int>(0, (s, v) => s + v) / vals.length;
    }
    if (sideHasWeeks) {
      final nonEmpty = channelWeeks
          .whereType<int>()
          .where((v) => v >= 0)
          .toList();
      if (nonEmpty.isNotEmpty) {
        return nonEmpty.fold<int>(0, (s, v) => s + v) / nonEmpty.length;
      }
    }
    return scalarFallback?.toDouble();
  }

  double? get resolvedMidweekNativesAvg =>
      resolvedNativesSummary(isWeekend: false).avgNativos;
  double? get resolvedWeekendNativesAvg =>
      resolvedNativesSummary(isWeekend: true).avgNativos;
  double? get resolvedMwZoomTotalAvg => resolvedChannelWeekAvg(
    channels.mwZoomTotalWeeks,
    channels.mwZoomTotal,
    isWeekend: false,
  );
  double? get resolvedMwZoomNativosAvg => resolvedChannelWeekAvg(
    channels.mwZoomNativosWeeks,
    channels.mwZoomNativos,
    isWeekend: false,
  );
  double? get resolvedWeZoomTotalAvg => resolvedChannelWeekAvg(
    channels.weZoomTotalWeeks,
    channels.weZoomTotal,
    isWeekend: true,
  );
  double? get resolvedWeZoomNativosAvg => resolvedChannelWeekAvg(
    channels.weZoomNativosWeeks,
    channels.weZoomNativos,
    isWeekend: true,
  );
  double? get resolvedMwWhatsappTotalAvg => resolvedChannelWeekAvg(
    channels.mwWhatsappTotalWeeks,
    channels.mwWhatsappTotal,
    isWeekend: false,
  );
  double? get resolvedMwWhatsappNativosAvg => resolvedChannelWeekAvg(
    channels.mwWhatsappNativosWeeks,
    channels.mwWhatsappNativos,
    isWeekend: false,
  );
  double? get resolvedWeWhatsappTotalAvg => resolvedChannelWeekAvg(
    channels.weWhatsappTotalWeeks,
    channels.weWhatsappTotal,
    isWeekend: true,
  );
  double? get resolvedWeWhatsappNativosAvg => resolvedChannelWeekAvg(
    channels.weWhatsappNativosWeeks,
    channels.weWhatsappNativos,
    isWeekend: true,
  );
  double? get resolvedMwHallTotalAvg => resolvedChannelWeekAvg(
    channels.mwHallTotalWeeks,
    channels.mwHallTotal,
    isWeekend: false,
  );
  double? get resolvedWeHallTotalAvg => resolvedChannelWeekAvg(
    channels.weHallTotalWeeks,
    channels.weHallTotal,
    isWeekend: true,
  );
  double? get resolvedWeRemoteTotalAvg {
    final z = resolvedWeZoomTotalAvg;
    final w = resolvedWeWhatsappTotalAvg;
    if (z == null && w == null) return null;
    return (z ?? 0.0) + (w ?? 0.0);
  }

  double? get resolvedWeRemoteNativosAvg {
    final z = resolvedWeZoomNativosAvg;
    final w = resolvedWeWhatsappNativosAvg;
    if (z == null && w == null) return null;
    return (z ?? 0.0) + (w ?? 0.0);
  }

  List<Map<String, dynamic>> get meetingLogs {
    final sub = raw['fa_meeting_log'];
    if (sub is List) {
      return sub
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    }
    return const [];
  }

  HourglassAttendanceRow copyWithRawKey(String key, dynamic value) {
    final nextRaw = Map<String, dynamic>.from(raw);
    nextRaw[key] = value;
    return HourglassAttendanceRow(
      month: month,
      attendanceGroupId: attendanceGroupId,
      mwWeeks: mwWeeks,
      weWeeks: weWeeks,
      mwAvg: mwAvg,
      mwCount: mwCount,
      mwTotal: mwTotal,
      weAvg: weAvg,
      weCount: weCount,
      weTotal: weTotal,
      raw: nextRaw,
    );
  }

  HourglassAttendanceRow copyWithChannels(
    HourglassAttendanceChannels nextChannels,
  ) {
    final nextRaw = Map<String, dynamic>.from(raw);
    if (nextChannels.hasAnyData) {
      nextRaw['fa_channels'] = nextChannels.toJson();
    } else {
      nextRaw.remove('fa_channels');
    }
    return HourglassAttendanceRow(
      month: month,
      attendanceGroupId: attendanceGroupId,
      mwWeeks: mwWeeks,
      weWeeks: weWeeks,
      mwAvg: mwAvg,
      mwCount: mwCount,
      mwTotal: mwTotal,
      weAvg: weAvg,
      weCount: weCount,
      weTotal: weTotal,
      raw: nextRaw,
    );
  }

  factory HourglassAttendanceRow.fromJson(Map<String, dynamic> json) {
    int? parseWeek(dynamic v) {
      final parsed = _hgParseNullableInt(v);
      if (parsed == null || parsed <= 0) return null;
      return parsed;
    }

    return HourglassAttendanceRow(
      month: json['month']?.toString() ?? '',
      attendanceGroupId: _hgParseNullableInt(json['attendanceGroupId']) ?? 0,
      mwWeeks: [for (var i = 1; i <= 5; i++) parseWeek(json['mw$i'])],
      weWeeks: [for (var i = 1; i <= 5; i++) parseWeek(json['we$i'])],
      mwAvg: (json['mwAvg'] as num?)?.toDouble() ?? 0,
      mwCount: _hgParseNullableInt(json['mwCount']) ?? 0,
      mwTotal: _hgParseNullableInt(json['mwTotal']) ?? 0,
      weAvg: (json['weAvg'] as num?)?.toDouble() ?? 0,
      weCount: _hgParseNullableInt(json['weCount']) ?? 0,
      weTotal: _hgParseNullableInt(json['weTotal']) ?? 0,
      raw: Map<String, dynamic>.from(json),
    );
  }

  /// Reconstrói totais e médias mensais a partir das 5 semanas de Meio e Fim de Semana.
  factory HourglassAttendanceRow.fromWeeklyCounts({
    required String month,
    int attendanceGroupId = 0,
    required List<int?> midweekWeeks,
    required List<int?> weekendWeeks,
    HourglassAttendanceChannels? channels,
    Map<String, dynamic> raw = const {},
  }) {
    List<int?> normalize(List<int?> src) => [
      for (var i = 0; i < 5; i++)
        (i < src.length && src[i] != null && src[i]! > 0) ? src[i] : null,
    ];

    final mw = normalize(midweekWeeks);
    final we = normalize(weekendWeeks);

    final mwVals = mw.whereType<int>().toList();
    final weVals = we.whereType<int>().toList();
    final mwTot = mwVals.fold<int>(0, (s, v) => s + v);
    final weTot = weVals.fold<int>(0, (s, v) => s + v);
    final nextRaw = Map<String, dynamic>.from(raw);
    if (channels != null) {
      if (channels.hasAnyData) {
        nextRaw['fa_channels'] = channels.toJson();
      } else {
        nextRaw.remove('fa_channels');
      }
    }

    return HourglassAttendanceRow(
      month: month,
      attendanceGroupId: attendanceGroupId,
      mwWeeks: mw,
      weWeeks: we,
      mwCount: mwVals.length,
      mwTotal: mwTot,
      mwAvg: mwVals.isEmpty ? 0.0 : (mwTot / mwVals.length).roundToDouble(),
      weCount: weVals.length,
      weTotal: weTot,
      weAvg: weVals.isEmpty ? 0.0 : (weTot / weVals.length).roundToDouble(),
      raw: nextRaw,
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out['month'] = month;
    out['attendanceGroupId'] = attendanceGroupId;
    for (var i = 0; i < 5; i++) {
      final mwVal = i < mwWeeks.length ? mwWeeks[i] : null;
      if (mwVal != null && mwVal > 0) {
        out['mw${i + 1}'] = mwVal;
      } else {
        out.remove('mw${i + 1}');
      }
      final weVal = i < weWeeks.length ? weWeeks[i] : null;
      if (weVal != null && weVal > 0) {
        out['we${i + 1}'] = weVal;
      } else {
        out.remove('we${i + 1}');
      }
    }
    out['mwAvg'] = mwAvg == mwAvg.roundToDouble() ? mwAvg.round() : mwAvg;
    out['mwCount'] = mwCount;
    out['mwTotal'] = mwTotal;
    out['weAvg'] = weAvg == weAvg.roundToDouble() ? weAvg.round() : weAvg;
    out['weCount'] = weCount;
    out['weTotal'] = weTotal;
    return out;
  }

  bool get hasWeeklyBreakdown =>
      mwWeeks.any((e) => e != null && e > 0) ||
      weWeeks.any((e) => e != null && e > 0);
}

class HourglassReport {
  final int id;
  final int userId;
  final int month;
  final int year;
  final int minutes;
  final double? creditHours;
  final int? studies;
  final int? placements;
  final int? videoShowings;
  final int? returnVisits;
  final String? pioneer;
  final String? remarks;
  final String? submittedMonth;
  final String? reportedAt;
  final int? reportedBy;
  final Map<String, dynamic> raw;

  const HourglassReport({
    required this.id,
    required this.userId,
    required this.month,
    required this.year,
    this.minutes = 0,
    this.creditHours,
    this.studies,
    this.placements,
    this.videoShowings,
    this.returnVisits,
    this.pioneer,
    this.remarks,
    this.submittedMonth,
    this.reportedAt,
    this.reportedBy,
    this.raw = const {},
  });

  factory HourglassReport.fromJson(Map<String, dynamic> json) {
    final rawUser = json['user'];
    int parsedUserId = 0;
    if (rawUser is int) {
      parsedUserId = rawUser;
    } else if (rawUser is num) {
      parsedUserId = rawUser.toInt();
    } else if (rawUser is Map) {
      parsedUserId = (rawUser['id'] as num?)?.toInt() ?? 0;
    } else {
      parsedUserId =
          _hgParseNullableInt(
            json['user_id'] ?? json['userid'] ?? json['userId'],
          ) ??
          0;
    }

    final parsedMinutes =
        _hgParseNullableInt(json['minutes']) ??
        (((json['hours'] as num?)?.toDouble() ?? 0.0) * 60).round();

    return HourglassReport(
      id: (json['id'] as num?)?.toInt() ?? 0,
      userId: parsedUserId,
      month: (json['month'] as num?)?.toInt() ?? 1,
      year: (json['year'] as num?)?.toInt() ?? DateTime.now().year,
      minutes: parsedMinutes,
      creditHours: (json['credithours'] as num?)?.toDouble(),
      studies: (json['studies'] as num?)?.toInt(),
      placements: (json['placements'] as num?)?.toInt(),
      videoShowings: (json['videoshowings'] as num?)?.toInt(),
      returnVisits: (json['returnvisits'] as num?)?.toInt(),
      pioneer: json['pioneer']?.toString(),
      remarks: json['remarks']?.toString(),
      submittedMonth: json['submitted_month']?.toString(),
      reportedAt: json['reported_at']?.toString(),
      reportedBy: (json['reported_by'] as num?)?.toInt(),
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out['id'] = id;
    if (out['user'] is Map) {
      final userMap = Map<String, dynamic>.from(out['user'] as Map);
      userMap['id'] = userId;
      out['user'] = userMap;
    } else {
      out['user'] = {'id': userId};
    }
    out['month'] = month;
    out['year'] = year;
    out['minutes'] = minutes;
    out['minutes_as_hours'] = (minutes / 60).floor().toString();
    if (creditHours != null || out.containsKey('credithours')) {
      out['credithours'] = creditHours;
    }
    if (studies != null || out.containsKey('studies')) {
      out['studies'] = studies;
    }
    if (pioneer != null || out.containsKey('pioneer')) {
      out['pioneer'] = pioneer;
    }
    if (remarks != null || out.containsKey('remarks')) {
      out['remarks'] = remarks;
    }
    if (submittedMonth != null || out.containsKey('submitted_month')) {
      out['submitted_month'] = submittedMonth;
    }
    if (reportedAt != null || out.containsKey('reported_at')) {
      out['reported_at'] = reportedAt;
    }
    if (reportedBy != null || out.containsKey('reported_by')) {
      out['reported_by'] = reportedBy;
    }
    return out;
  }

  double get hours => minutes / 60.0;
  double get totalHoursWithCredit => hours + (creditHours ?? 0.0);
  String get yearMonthKey => '$year-${month.toString().padLeft(2, '0')}';

  int get serviceYear => month >= 9 ? year + 1 : year;

  HourglassReport copyWith({
    int? id,
    int? userId,
    int? month,
    int? year,
    int? minutes,
    double? creditHours,
    bool clearCreditHours = false,
    int? studies,
    bool clearStudies = false,
    String? pioneer,
    bool clearPioneer = false,
    String? remarks,
  }) {
    final targetYear = year ?? this.year;
    final targetMonth = month ?? this.month;
    return HourglassReport(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      month: targetMonth,
      year: targetYear,
      minutes: minutes ?? this.minutes,
      creditHours: clearCreditHours ? null : (creditHours ?? this.creditHours),
      studies: clearStudies ? null : (studies ?? this.studies),
      placements: placements,
      videoShowings: videoShowings,
      returnVisits: returnVisits,
      pioneer: clearPioneer ? null : (pioneer ?? this.pioneer),
      remarks: remarks ?? this.remarks,
      submittedMonth: '$targetYear-${targetMonth.toString().padLeft(2, '0')}',
      reportedAt: reportedAt ?? DateTime.now().toUtc().toIso8601String(),
      reportedBy: reportedBy,
      raw: raw,
    );
  }
}

class HourglassMonthlyTierStat {
  final int active;
  final int count;
  final double hours;
  final int minutes;
  final int lateReports;
  final int studies;
  final Map<String, dynamic> raw;

  const HourglassMonthlyTierStat({
    this.active = 0,
    this.count = 0,
    this.hours = 0,
    this.minutes = 0,
    this.lateReports = 0,
    this.studies = 0,
    this.raw = const {},
  });

  factory HourglassMonthlyTierStat.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const HourglassMonthlyTierStat();
    return HourglassMonthlyTierStat(
      active: (json['active'] as num?)?.toInt() ?? 0,
      count: (json['count'] as num?)?.toInt() ?? 0,
      hours: (json['hours'] as num?)?.toDouble() ?? 0,
      minutes: (json['minutes'] as num?)?.toInt() ?? 0,
      lateReports: (json['lateReports'] as num?)?.toInt() ?? 0,
      studies: (json['studies'] as num?)?.toInt() ?? 0,
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out['active'] = active;
    out['count'] = count;
    out['hours'] = hours == hours.roundToDouble() ? hours.round() : hours;
    out['minutes'] = minutes;
    out['lateReports'] = lateReports;
    out['studies'] = studies;
    return out;
  }
}

class HourglassMonthlyTotal {
  final String month;
  final HourglassMonthlyTierStat pub;
  final HourglassMonthlyTierStat aux;
  final HourglassMonthlyTierStat reg;
  final HourglassMonthlyTierStat spec;
  final bool rosterIncludesSpec;
  final Map<String, dynamic> raw;

  const HourglassMonthlyTotal({
    required this.month,
    this.pub = const HourglassMonthlyTierStat(),
    this.aux = const HourglassMonthlyTierStat(),
    this.reg = const HourglassMonthlyTierStat(),
    this.spec = const HourglassMonthlyTierStat(),
    this.rosterIncludesSpec = false,
    this.raw = const {},
  });

  factory HourglassMonthlyTotal.fromJson(Map<String, dynamic> json) {
    final specRaw =
        json['spec'] ?? json['special'] ?? json['specialPioneer'] ?? json['sp'];
    return HourglassMonthlyTotal(
      month: json['month']?.toString() ?? '',
      pub: HourglassMonthlyTierStat.fromJson(
        json['pub'] is Map
            ? Map<String, dynamic>.from(json['pub'] as Map)
            : null,
      ),
      aux: HourglassMonthlyTierStat.fromJson(
        json['aux'] is Map
            ? Map<String, dynamic>.from(json['aux'] as Map)
            : null,
      ),
      reg: HourglassMonthlyTierStat.fromJson(
        json['reg'] is Map
            ? Map<String, dynamic>.from(json['reg'] as Map)
            : null,
      ),
      spec: HourglassMonthlyTierStat.fromJson(
        specRaw is Map ? Map<String, dynamic>.from(specRaw) : null,
      ),
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out['month'] = month;
    out['pub'] = pub.toJson();
    out['aux'] = aux.toJson();
    out['reg'] = reg.toJson();
    if (spec.count > 0 || spec.hours > 0 || out.containsKey('spec')) {
      out['spec'] = spec.toJson();
    }
    return out;
  }

  // Subtotais da Congregação (S-1 enviado ao Escritório — exclui Pioneiros Especiais)
  int get congregationStudies => pub.studies + aux.studies + reg.studies;
  double get congregationHours => pub.hours + aux.hours + reg.hours;
  int get congregationReportedCount => pub.count + aux.count + reg.count;

  // Pioneiros Especiais (relatório próprio à filial, exibido separado + soma no Total Geral)
  int get specialStudies => spec.studies;
  double get specialHours => spec.hours;
  int get specialReportedCount => spec.count;
  double get avgHoursPerSpecialPioneer =>
      spec.count > 0 ? spec.hours / spec.count : 0.0;

  // Total Geral local (Congregação + Pioneiros Especiais)
  int get grandTotalStudies => congregationStudies + spec.studies;
  double get grandTotalHours => congregationHours + spec.hours;
  int get grandTotalReportedCount => congregationReportedCount + spec.count;

  int get totalStudies => congregationStudies;
  double get totalHours => congregationHours;
  int get totalReportedCount => congregationReportedCount;
  int get totalLateReports =>
      pub.lateReports + aux.lateReports + reg.lateReports + spec.lateReports;

  /// Base ativa no S-1 de Betel (inclui os Pioneiros Especiais no total quando `rosterIncludesSpec` é true).
  int get rosterActiveCount {
    final minReported = rosterIncludesSpec
        ? grandTotalReportedCount
        : congregationReportedCount;
    if (pub.active > 0 && aux.active == 0 && reg.active == 0) {
      return math.max(pub.active, minReported);
    }
    final activeSum = pub.active + aux.active + reg.active;
    return activeSum > 0 ? math.max(activeSum, minReported) : minReported;
  }

  /// Total Geral de publicadores ativos (sem duplicar PE quando já contados no rol S-1).
  int get grandRosterActiveCount {
    if (rosterIncludesSpec) {
      return math.max(rosterActiveCount, grandTotalReportedCount);
    }
    final spBase = spec.active > 0 ? spec.active : spec.count;
    return math.max(rosterActiveCount + spBase, grandTotalReportedCount);
  }

  /// Quantidade de publicadores ativos da congregação (excluindo Pioneiros Especiais).
  int get congregationActiveCount {
    final spBase = spec.active > 0 ? spec.active : spec.count;
    return math.max(congregationReportedCount, grandRosterActiveCount - spBase);
  }

  double get studiesPerReporter => congregationReportedCount > 0
      ? congregationStudies / congregationReportedCount
      : 0.0;
  double get studiesPerActive =>
      rosterActiveCount > 0 ? congregationStudies / rosterActiveCount : 0.0;
  double get avgHoursPerRegPioneer =>
      reg.count > 0 ? reg.hours / reg.count : 0.0;
  double get avgHoursPerAuxPioneer =>
      aux.count > 0 ? aux.hours / aux.count : 0.0;
  double get reportingParticipationRate => rosterActiveCount > 0
      ? (congregationReportedCount / rosterActiveCount).clamp(0.0, 1.0)
      : 0.0;
  double get pioneerShareRate => congregationReportedCount > 0
      ? ((aux.count + reg.count) / congregationReportedCount).clamp(0.0, 1.0)
      : 0.0;
  double get onTimeReportRate => totalReportedCount > 0
      ? ((totalReportedCount - totalLateReports) / totalReportedCount).clamp(
          0.0,
          1.0,
        )
      : 1.0;

  int? get serviceYear {
    final parts = month.split('-');
    if (parts.length != 2) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (y == null || m == null) return null;
    return m >= 9 ? y + 1 : y;
  }
}

class GeoPointLatLng {
  final double latitude;
  final double longitude;
  const GeoPointLatLng(this.latitude, this.longitude);
}

class HourglassGeoBounds {
  final double minLat;
  final double maxLat;
  final double minLon;
  final double maxLon;

  const HourglassGeoBounds({
    required this.minLat,
    required this.maxLat,
    required this.minLon,
    required this.maxLon,
  });

  GeoPointLatLng get center =>
      GeoPointLatLng((minLat + maxLat) / 2.0, (minLon + maxLon) / 2.0);
}

/// Utilitário resiliente para extrair nomes limpos de tags (suporta String, Map JSON e Map.toString() legado).
class HourglassTagParser {
  HourglassTagParser._();

  static final RegExp _keyTokenRegex = RegExp(
    r'(?:^|[{,])\s*(id|name|category|color|allow_multi|global)\s*:',
  );

  /// Reconstrói um mapa limpo a partir de strings legadas no formato Dart `Map.toString()`
  /// (ex: `{id: 20547, name: Cidade , category: terr, color: danger, allow_multi: true, global: false}`)
  /// ou de strings JSON válidas.
  static Map<String, dynamic>? tryParseSerializedTagMap(String rawInput) {
    final s = rawInput.trim();
    if (!s.startsWith('{') || !s.endsWith('}')) return null;

    // 1. Tenta JSON padrão primeiro
    try {
      final decoded = jsonDecode(s);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {
      // Continua para o parser de Dart Map.toString()
    }

    // 2. Parser estruturado para chaves conhecidas do Hourglass em Map.toString()
    final inner = s.substring(1, s.length - 1).trim();
    if (inner.isEmpty) return null;

    final matches = _keyTokenRegex.allMatches(s).toList();
    if (matches.isEmpty) return null;

    final parsed = <String, dynamic>{};
    for (var i = 0; i < matches.length; i++) {
      final m = matches[i];
      final key = m.group(1)!;
      final valueStart = m.end;
      final valueEnd = (i + 1 < matches.length)
          ? matches[i + 1].start
          : s.length - 1;
      if (valueEnd < valueStart) continue;
      final rawVal = s.substring(valueStart, valueEnd).trim();
      if (key == 'id') {
        parsed[key] = int.tryParse(rawVal) ?? rawVal;
      } else if (key == 'allow_multi' || key == 'global') {
        if (rawVal == 'true') {
          parsed[key] = true;
        } else if (rawVal == 'false') {
          parsed[key] = false;
        } else {
          parsed[key] = rawVal;
        }
      } else {
        var clean = rawVal;
        if ((clean.startsWith('"') && clean.endsWith('"')) ||
            (clean.startsWith("'") && clean.endsWith("'"))) {
          clean = clean.substring(1, clean.length - 1);
        }
        parsed[key] = clean.trim();
      }
    }

    if (!parsed.containsKey('name') && !parsed.containsKey('id')) {
      return null;
    }
    return parsed;
  }

  static List<String> parseTagNames(dynamic rawTags) {
    if (rawTags is! List) return const [];
    final seen = <String>{};
    final out = <String>[];
    for (final item in rawTags) {
      final tag = HourglassTerritoryTag.fromDynamic(item);
      final name = tag.displayName;
      if (name.isNotEmpty && seen.add(name.toLowerCase())) {
        out.add(name);
      }
    }
    return out;
  }

  static List<HourglassTerritoryTag> parseTagObjects(dynamic rawTags) {
    if (rawTags is! List) return const [];
    final seen = <String>{};
    final out = <HourglassTerritoryTag>[];
    for (final item in rawTags) {
      final tag = HourglassTerritoryTag.fromDynamic(item);
      final name = tag.displayName;
      if (name.isNotEmpty && seen.add(name.toLowerCase())) {
        out.add(tag);
      }
    }
    return out;
  }
}

/// Tag de grupo de território/endereço do Hourglass (suporta objetos JSON, strings ou Map.toString() legado).
class HourglassTerritoryTag {
  final int? id;
  final String name;
  final String category;
  final String color;
  final Map<String, dynamic>? raw;

  const HourglassTerritoryTag({
    this.id,
    required this.name,
    this.category = 'terr',
    this.color = '',
    this.raw,
  });

  String get displayName => name.trim();

  static const Map<String, int> semanticColorPalette = {
    'danger': 0xFFDC2626,
    'warning': 0xFFD97706,
    'info': 0xFF0284C7,
    'success': 0xFF16A34A,
    'primary': 0xFF2563EB,
    'secondary': 0xFF7C3AED,
    'light': 0xFF0D9488,
    'dark': 0xFF334155,
  };

  int get resolvedColorInt {
    final key = color.trim().toLowerCase();
    if (semanticColorPalette.containsKey(key)) {
      return semanticColorPalette[key]!;
    }
    if (key.startsWith('#') && key.length == 7) {
      final hex = int.tryParse(key.substring(1), radix: 16);
      if (hex != null) return 0xFF000000 | hex;
    }
    final lowerName = displayName.toLowerCase();
    if (lowerName.contains('cidade')) return 0xFFDC2626;
    if (lowerName.contains('betânia') || lowerName.contains('betania')) {
      return 0xFFD97706;
    }
    if (lowerName.contains('lago')) return 0xFF0284C7;
    if (lowerName.contains('comun')) return 0xFF7C3AED;
    if (lowerName.contains('comér') || lowerName.contains('comer')) {
      return 0xFF0284C7;
    }
    if (lowerName.contains('campanha') || lowerName.contains('especial')) {
      return 0xFFB45309;
    }
    if (lowerName.contains('celebra') || lowerName.contains('memorial')) {
      return 0xFF7C3AED;
    }
    if (lowerName.contains('congresso') || lowerName.contains('assembleia')) {
      return 0xFF0284C7;
    }
    if (lowerName.contains('viajante') ||
        lowerName.contains('superintendente') ||
        lowerName.contains('visita')) {
      return 0xFF0D9488;
    }
    return 0xFF0D9488;
  }

  HourglassTerritoryTag copyWith({
    int? id,
    String? name,
    String? category,
    String? color,
    Map<String, dynamic>? raw,
  }) {
    final nextName = (name ?? this.name).trim();
    final nextColor = color ?? this.color;
    final nextCategory = category ?? this.category;
    final nextId = id ?? this.id;
    Map<String, dynamic>? nextRaw;
    if (raw != null) {
      nextRaw = Map<String, dynamic>.from(raw);
    } else if (this.raw != null) {
      nextRaw = Map<String, dynamic>.from(this.raw!)
        ..['name'] = nextName
        ..['category'] = nextCategory
        ..['color'] = nextColor;
      if (nextId != null) nextRaw['id'] = nextId;
    }
    return HourglassTerritoryTag(
      id: nextId,
      name: nextName,
      category: nextCategory,
      color: nextColor,
      raw: nextRaw,
    );
  }

  factory HourglassTerritoryTag.fromDynamic(dynamic item) {
    if (item is HourglassTerritoryTag) {
      return item.name == item.name.trim()
          ? item
          : item.copyWith(name: item.name.trim());
    }
    if (item is Map) {
      final map = Map<String, dynamic>.from(item);
      return HourglassTerritoryTag(
        id: (map['id'] as num?)?.toInt() ?? int.tryParse('${map['id']}'),
        name: (map['name']?.toString() ?? '').trim(),
        category: (map['category']?.toString() ?? 'terr').trim(),
        color: (map['color']?.toString() ?? '').trim(),
        raw: map,
      );
    }
    final str = item?.toString().trim() ?? '';
    if (str.startsWith('{') && str.endsWith('}')) {
      final recovered = HourglassTagParser.tryParseSerializedTagMap(str);
      if (recovered != null) {
        final nameVal = (recovered['name']?.toString() ?? '').trim();
        if (nameVal.isNotEmpty) {
          return HourglassTerritoryTag(
            id:
                (recovered['id'] as num?)?.toInt() ??
                int.tryParse('${recovered['id']}'),
            name: nameVal,
            category: (recovered['category']?.toString() ?? 'terr').trim(),
            color: (recovered['color']?.toString() ?? '').trim(),
            raw: recovered,
          );
        }
      }
    }
    return HourglassTerritoryTag(name: str);
  }

  dynamic toJson() {
    if (raw != null) {
      final out = Map<String, dynamic>.from(raw!);
      out['name'] = name.trim();
      if (color.isNotEmpty) out['color'] = color;
      if (category.isNotEmpty) out['category'] = category;
      if (id != null) out['id'] = id;
      return out;
    }
    if (id != null || color.isNotEmpty) {
      return {
        if (id != null) 'id': id,
        'name': name.trim(),
        'category': category,
        if (color.isNotEmpty) 'color': color,
        'allow_multi': true,
        'global': false,
      };
    }
    return name.trim();
  }
}

/// Categorias visuais coloridas para pontos de referência / marcações GeoJSON no mapa e PDF.
enum HourglassMapAnnotationCategory {
  meetingPoint(1, 'Ponto de Saída', 0xFF1D4ED8),
  commerce(2, 'Comércio / Serviço', 0xFFD97706),
  landmark(3, 'Escola / Igreja / Marco', 0xFF7C3AED),
  waterAccess(4, 'Porto / Acesso Fluvial', 0xFF0D9488),
  caution(5, 'Atenção / Acesso Difícil', 0xFFDC2626),
  hall(6, 'Salão / Ponto Base', 0xFF15803D);

  final int code;
  final String label;
  final int argbColor;

  const HourglassMapAnnotationCategory(this.code, this.label, this.argbColor);

  static HourglassMapAnnotationCategory fromCodeAndLabel(
    int code,
    String label,
  ) {
    if (code >= 2 && code <= 6) {
      for (final c in values) {
        if (c.code == code) return c;
      }
    }
    final l = label.toLowerCase();
    if (l.contains('porto') ||
        l.contains('rio') ||
        l.contains('igarapé') ||
        l.contains('igarape') ||
        l.contains('canoa') ||
        l.contains('barco') ||
        l.contains('fluvial')) {
      return HourglassMapAnnotationCategory.waterAccess;
    }
    if (l.contains('escola') ||
        l.contains('igreja') ||
        l.contains('posto') ||
        l.contains('hospital') ||
        l.contains('praça') ||
        l.contains('praca')) {
      return HourglassMapAnnotationCategory.landmark;
    }
    if (l.contains('comérc') ||
        l.contains('comerc') ||
        l.contains('loja') ||
        l.contains('mercado') ||
        l.contains('feira')) {
      return HourglassMapAnnotationCategory.commerce;
    }
    if (l.contains('cuidado') ||
        l.contains('cachorro') ||
        l.contains('perigo') ||
        l.contains('atenção') ||
        l.contains('atencao') ||
        l.contains('bloqueio')) {
      return HourglassMapAnnotationCategory.caution;
    }
    if (l.contains('salão') ||
        l.contains('salao') ||
        l.contains('reunião') ||
        l.contains('reuniao') ||
        l.contains('congreg')) {
      return HourglassMapAnnotationCategory.hall;
    }
    return HourglassMapAnnotationCategory.meetingPoint;
  }
}

/// Anotação GeoJSON contida em `territory.annotations` (FeatureCollection com pontos/rótulos).
class HourglassMapAnnotation {
  final String label;
  final GeoPointLatLng point;
  final int hgType;
  final Map<String, dynamic> raw;

  const HourglassMapAnnotation({
    required this.label,
    required this.point,
    this.hgType = 1,
    this.raw = const {},
  });

  HourglassMapAnnotationCategory get category =>
      HourglassMapAnnotationCategory.fromCodeAndLabel(hgType, label);

  factory HourglassMapAnnotation.fromFeatureMap(Map<String, dynamic> feat) {
    final geom = feat['geometry'];
    final props = feat['properties'];
    double lat = 0;
    double lon = 0;
    if (geom is Map && geom['coordinates'] is List) {
      final coords = geom['coordinates'] as List;
      if (coords.length >= 2 && coords[0] is num && coords[1] is num) {
        lon = (coords[0] as num).toDouble();
        lat = (coords[1] as num).toDouble();
      }
    }
    final text = props is Map ? (props['text']?.toString() ?? '') : '';
    final hgType = props is Map ? ((props['hgType'] as num?)?.toInt() ?? 1) : 1;
    return HourglassMapAnnotation(
      label: text.trim(),
      point: GeoPointLatLng(lat, lon),
      hgType: hgType,
      raw: Map<String, dynamic>.from(feat),
    );
  }

  Map<String, dynamic> toFeatureJson() {
    final out = Map<String, dynamic>.from(raw);
    out['type'] = 'Feature';
    out['geometry'] = {
      'type': 'Point',
      'coordinates': [point.longitude, point.latitude],
    };
    final existingProps = out['properties'] is Map
        ? Map<String, dynamic>.from(out['properties'] as Map)
        : <String, dynamic>{};
    existingProps['text'] = label;
    existingProps['hgType'] = hgType;
    out['properties'] = existingProps;
    return out;
  }
}

class HourglassTerritory {
  final int id;
  final String number;
  final String locality;
  final bool business;
  final String url;
  final String boundariesJson;
  final String annotationsJson;
  final String notes;
  final String meetingPointPt;
  final String meetingPointTicuna;
  final bool disabled;
  final List<HourglassTerritoryTag> tagObjects;
  final Map<String, dynamic> raw;

  HourglassTerritory({
    required this.id,
    required this.number,
    this.locality = '',
    this.business = false,
    this.url = '',
    this.boundariesJson = '',
    this.annotationsJson = '',
    this.notes = '',
    this.meetingPointPt = '',
    this.meetingPointTicuna = '',
    this.disabled = false,
    List<String> tags = const [],
    List<HourglassTerritoryTag>? tagObjects,
    this.raw = const {},
  }) : tagObjects =
           tagObjects ??
           [
             for (final t in tags)
               if (t.trim().isNotEmpty) HourglassTerritoryTag(name: t.trim()),
           ];

  /// Paleta curada de 20 cores distintas e acessíveis para polígonos no Mapa Geral.
  static const List<String> distinctColorPalette = [
    '#2563EB', // Azul royal
    '#DC2626', // Vermelho vivo
    '#059669', // Verde esmeralda
    '#D97706', // Âmbar
    '#7C3AED', // Roxo
    '#0891B2', // Ciano
    '#DB2777', // Rosa magenta
    '#65A30D', // Lima
    '#EA580C', // Laranja
    '#4F46E5', // Índigo
    '#0D9488', // Verde-azulado
    '#B91C1C', // Carmesim
    '#0284C7', // Azul céu
    '#9333EA', // Violeta
    '#CA8A04', // Dourado escuro
    '#16A34A', // Verde folha
    '#E11D48', // Framboesa
    '#1D4ED8', // Azul cobalto
    '#C026D3', // Fúcsia
    '#475569', // Ardósia
  ];

  /// Retorna uma cor hexadecimal distinta determinística para qualquer índice/ID.
  static String defaultDistinctColorHex(int seed) {
    final safe = seed.abs();
    // Passo coprimo (7) com 20 garante forte contraste entre IDs consecutivos (T-01, T-02, T-03...).
    return distinctColorPalette[(safe * 7) % distinctColorPalette.length];
  }

  /// Cor personalizada do polígono armazenada em `raw['fa_polygon_color']`.
  String? get customPolygonColorHex {
    final v = raw['fa_polygon_color']?.toString().trim();
    if (v == null || v.isEmpty) return null;
    return v;
  }

  bool get hasCustomPolygonColor => customPolygonColorHex != null;

  /// Cor hexadecimal efetiva do polígono (personalizada ou automática distinta).
  String resolvedPolygonColorHex({int fallbackIndex = 0}) =>
      customPolygonColorHex ??
      defaultDistinctColorHex(id > 0 ? id - 1 : fallbackIndex);

  /// Valor inteiro ARGB da cor efetiva do polígono.
  int resolvedPolygonColorInt({int fallbackIndex = 0}) {
    final hex = resolvedPolygonColorHex(fallbackIndex: fallbackIndex)
        .replaceAll('#', '')
        .trim();
    final padded = hex.length == 6 ? 'FF$hex' : hex;
    return int.tryParse(padded, radix: 16) ?? 0xFF2563EB;
  }

  /// Nomes normalizados (sem espaços sobrando) das tags/filtros do território (ex.: Cidade, Betânia).
  List<String> get tags => [
    for (final t in tagObjects)
      if (t.displayName.isNotEmpty) t.displayName,
  ];

  /// Retorna a etiqueta/região principal (priorizando regiões conhecidas,
  /// depois categoria `terr` ou a primeira tag / localidade).
  String get primaryRegionTagName {
    bool isKnownRegion(String name) {
      final low = name.toLowerCase();
      return low.contains('betânia') ||
          low.contains('betania') ||
          low.contains('cidade') ||
          low.contains('comunid') ||
          low.contains('lago');
    }

    for (final t in tagObjects) {
      if (t.displayName.isNotEmpty &&
          t.category.trim().toLowerCase() == 'terr' &&
          isKnownRegion(t.displayName)) {
        return t.displayName;
      }
    }
    for (final name in tags) {
      if (isKnownRegion(name)) {
        return name;
      }
    }
    for (final t in tagObjects) {
      if (t.displayName.isNotEmpty &&
          t.category.trim().toLowerCase() == 'terr') {
        return t.displayName;
      }
    }
    if (tags.isNotEmpty) return tags.first;
    return locality.trim();
  }

  bool hasTag(String tagName) {
    final target = tagName.trim().toLowerCase();
    if (target.isEmpty) return true;
    return tags.any((t) => t.toLowerCase() == target);
  }

  factory HourglassTerritory.fromJson(Map<String, dynamic> json) {
    final rawBoundaries = json['boundaries'];
    final boundariesStr = rawBoundaries is String
        ? rawBoundaries
        : (rawBoundaries != null ? jsonEncode(rawBoundaries) : '');
    final rawAnnotations = json['annotations'];
    final annotationsStr = rawAnnotations is String
        ? rawAnnotations
        : (rawAnnotations != null ? jsonEncode(rawAnnotations) : '');
    final rawTags = json['tags'];
    final parsedTags = rawTags is List
        ? rawTags
              .map(HourglassTerritoryTag.fromDynamic)
              .where((t) => t.displayName.isNotEmpty)
              .toList()
        : const <HourglassTerritoryTag>[];

    return HourglassTerritory(
      id: (json['id'] as num?)?.toInt() ?? 0,
      number: json['number']?.toString() ?? '',
      locality: json['locality']?.toString() ?? '',
      business: json['business'] == true || json['business'] == 1,
      url: json['url']?.toString() ?? '',
      boundariesJson: boundariesStr,
      annotationsJson: annotationsStr,
      notes: json['notes']?.toString() ?? '',
      meetingPointPt: json['meetingPointPt']?.toString() ?? '',
      meetingPointTicuna: json['meetingPointTicuna']?.toString() ?? '',
      disabled: json['disabled'] == true || json['disabled'] == 1,
      tagObjects: parsedTags,
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out['id'] = id;
    out['number'] = number;
    out['locality'] = locality;
    out['business'] = business;
    out['url'] = url;
    out['boundaries'] = boundariesJson.isEmpty ? null : boundariesJson;
    if (annotationsJson.isNotEmpty || out.containsKey('annotations')) {
      out['annotations'] = annotationsJson.isEmpty ? null : annotationsJson;
    }
    out['notes'] = notes.isEmpty ? null : notes;
    out['meetingPointPt'] = meetingPointPt.isEmpty ? null : meetingPointPt;
    out['meetingPointTicuna'] = meetingPointTicuna.isEmpty
        ? null
        : meetingPointTicuna;
    out['disabled'] = disabled;
    out['tags'] = tagObjects.map((t) => t.toJson()).toList();
    return out;
  }

  HourglassTerritory copyWith({
    int? id,
    String? number,
    String? locality,
    bool? business,
    String? url,
    String? boundariesJson,
    String? annotationsJson,
    String? notes,
    String? meetingPointPt,
    String? meetingPointTicuna,
    bool? disabled,
    List<String>? tags,
    List<HourglassTerritoryTag>? tagObjects,
    String? polygonColorHex,
    bool clearPolygonColor = false,
    Map<String, dynamic>? raw,
  }) {
    final nextTagObjs =
        tagObjects ??
        (tags != null
            ? _mergeUpdatedTagNames(this.tagObjects, tags)
            : this.tagObjects);
    final nextRaw = Map<String, dynamic>.from(raw ?? this.raw);
    if (clearPolygonColor) {
      nextRaw.remove('fa_polygon_color');
    } else if (polygonColorHex != null) {
      final clean = polygonColorHex.trim();
      if (clean.isEmpty) {
        nextRaw.remove('fa_polygon_color');
      } else {
        nextRaw['fa_polygon_color'] = clean.startsWith('#') ? clean : '#$clean';
      }
    }
    return HourglassTerritory(
      id: id ?? this.id,
      number: number ?? this.number,
      locality: locality ?? this.locality,
      business: business ?? this.business,
      url: url ?? this.url,
      boundariesJson: boundariesJson ?? this.boundariesJson,
      annotationsJson: annotationsJson ?? this.annotationsJson,
      notes: notes ?? this.notes,
      meetingPointPt: meetingPointPt ?? this.meetingPointPt,
      meetingPointTicuna: meetingPointTicuna ?? this.meetingPointTicuna,
      disabled: disabled ?? this.disabled,
      tagObjects: nextTagObjs,
      raw: nextRaw,
    );
  }

  static List<HourglassTerritoryTag> _mergeUpdatedTagNames(
    List<HourglassTerritoryTag> existing,
    List<String> desiredNames,
  ) {
    final byLower = <String, HourglassTerritoryTag>{
      for (final t in existing) t.displayName.toLowerCase(): t,
    };
    return [
      for (final rawName in desiredNames)
        if (rawName.trim().isNotEmpty)
          byLower[rawName.trim().toLowerCase()] ??
              HourglassTerritoryTag(name: rawName.trim()),
    ];
  }

  /// Codifica anéis de polígonos em GeoJSON `MultiPolygon` válido e fechado compatível com Hourglass.
  static String encodeMultiPolygonJson(List<List<GeoPointLatLng>> rings) {
    final closedRings = <List<List<double>>>[];
    for (final ring in rings) {
      if (ring.length < 3) continue;
      final coords = [
        for (final p in ring) [p.longitude, p.latitude],
      ];
      final first = coords.first;
      final last = coords.last;
      if ((first[0] - last[0]).abs() > 1e-9 ||
          (first[1] - last[1]).abs() > 1e-9) {
        coords.add([first[0], first[1]]);
      }
      closedRings.add(coords);
    }
    if (closedRings.isEmpty) return '';
    return jsonEncode({
      'type': 'MultiPolygon',
      'coordinates': [
        for (final r in closedRings) [r],
      ],
    });
  }

  /// Codifica pontos/rótulos em `FeatureCollection` GeoJSON compatível com Hourglass `annotations`.
  static String encodeAnnotationsJson(
    List<HourglassMapAnnotation> annotations,
  ) {
    if (annotations.isEmpty) return '';
    return jsonEncode({
      'type': 'FeatureCollection',
      'features': [for (final a in annotations) a.toFeatureJson()],
    });
  }

  /// Extrai anéis de polígonos do GeoJSON (`Polygon`, `MultiPolygon` ou `FeatureCollection`).
  List<List<GeoPointLatLng>> extractPolygons() {
    if (boundariesJson.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(boundariesJson);
      final rings = <List<GeoPointLatLng>>[];

      void readRing(dynamic ringRaw) {
        if (ringRaw is! List) return;
        final pts = <GeoPointLatLng>[];
        for (final pt in ringRaw) {
          if (pt is List && pt.length >= 2) {
            final lon = (pt[0] as num?)?.toDouble();
            final lat = (pt[1] as num?)?.toDouble();
            if (lat != null &&
                lon != null &&
                lat.abs() <= 90 &&
                lon.abs() <= 180) {
              pts.add(GeoPointLatLng(lat, lon));
            }
          }
        }
        if (pts.length >= 3) rings.add(pts);
      }

      void parseGeometry(dynamic geom) {
        if (geom is! Map) return;
        final type = geom['type']?.toString() ?? '';
        final coords = geom['coordinates'];
        if (type == 'Polygon' && coords is List) {
          for (final ring in coords) {
            readRing(ring);
          }
        } else if (type == 'MultiPolygon' && coords is List) {
          for (final polygon in coords) {
            if (polygon is List && polygon.isNotEmpty) {
              readRing(polygon.first);
            }
          }
        } else if (type == 'Feature' && geom['geometry'] != null) {
          parseGeometry(geom['geometry']);
        } else if (type == 'FeatureCollection' && geom['features'] is List) {
          for (final f in geom['features'] as List) {
            parseGeometry(f);
          }
        }
      }

      parseGeometry(decoded);
      return rings;
    } catch (_) {
      return const [];
    }
  }

  /// Extrai anotações pontuais do campo `annotations` GeoJSON.
  List<HourglassMapAnnotation> extractAnnotations() {
    if (annotationsJson.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(annotationsJson);
      if (decoded is! Map) return const [];
      final features = decoded['features'];
      if (features is! List) return const [];
      final out = <HourglassMapAnnotation>[];
      for (final f in features) {
        if (f is Map) {
          final ann = HourglassMapAnnotation.fromFeatureMap(
            Map<String, dynamic>.from(f),
          );
          if (ann.point.latitude != 0 || ann.point.longitude != 0) {
            out.add(ann);
          }
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Bounding box combinando polígonos, anotações e endereços geolocalizados.
  HourglassGeoBounds? computeBoundingBox({
    List<HourglassTerritoryAddress> linkedAddresses = const [],
  }) {
    final pts = <GeoPointLatLng>[
      for (final ring in extractPolygons()) ...ring,
      for (final ann in extractAnnotations()) ann.point,
      for (final a in linkedAddresses)
        if (!a.hideOnMap &&
            a.latitude != null &&
            a.longitude != null &&
            (a.latitude != 0 || a.longitude != 0) &&
            a.latitude!.abs() <= 90 &&
            a.longitude!.abs() <= 180)
          GeoPointLatLng(a.latitude!, a.longitude!),
    ];
    if (pts.isEmpty) return null;
    var minLat = pts.first.latitude;
    var maxLat = pts.first.latitude;
    var minLon = pts.first.longitude;
    var maxLon = pts.first.longitude;
    for (final p in pts) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLon) minLon = p.longitude;
      if (p.longitude > maxLon) maxLon = p.longitude;
    }
    return HourglassGeoBounds(
      minLat: minLat,
      maxLat: maxLat,
      minLon: minLon,
      maxLon: maxLon,
    );
  }

  GeoPointLatLng? centroidPoint({
    List<HourglassTerritoryAddress> linkedAddresses = const [],
  }) {
    final polys = extractPolygons();
    if (polys.isNotEmpty) {
      double sumLat = 0;
      double sumLon = 0;
      var count = 0;
      for (final ring in polys) {
        for (final p in ring) {
          sumLat += p.latitude;
          sumLon += p.longitude;
          count++;
        }
      }
      if (count > 0) return GeoPointLatLng(sumLat / count, sumLon / count);
    }
    final anns = extractAnnotations();
    if (anns.isNotEmpty) {
      final sumLat = anns.fold<double>(0, (s, a) => s + a.point.latitude);
      final sumLon = anns.fold<double>(0, (s, a) => s + a.point.longitude);
      return GeoPointLatLng(sumLat / anns.length, sumLon / anns.length);
    }
    final geoAddrs = linkedAddresses
        .where(
          (a) =>
              !a.hideOnMap &&
              a.latitude != null &&
              a.longitude != null &&
              (a.latitude != 0 || a.longitude != 0),
        )
        .toList();
    if (geoAddrs.isNotEmpty) {
      final sumLat = geoAddrs.fold<double>(0, (s, a) => s + a.latitude!);
      final sumLon = geoAddrs.fold<double>(0, (s, a) => s + a.longitude!);
      return GeoPointLatLng(sumLat / geoAddrs.length, sumLon / geoAddrs.length);
    }
    return null;
  }
}

class HourglassTerritoryRecord {
  final int id;
  final int territoryId;
  final int userId;
  final String start;
  final String? end;
  final List<String> tags;
  final List<HourglassTerritoryTag>? _tagObjects;
  final Map<String, dynamic> raw;

  const HourglassTerritoryRecord({
    required this.id,
    required this.territoryId,
    required this.userId,
    required this.start,
    this.end,
    this.tags = const [],
    this.raw = const {},
  }) : _tagObjects = null;

  const HourglassTerritoryRecord._withTagObjects(
    this._tagObjects, {
    required this.id,
    required this.territoryId,
    required this.userId,
    required this.start,
    this.end,
    this.tags = const [],
    this.raw = const {},
  });

  List<HourglassTerritoryTag> get tagObjects =>
      _tagObjects ??
      [
        for (final t in tags)
          if (t.trim().isNotEmpty)
            HourglassTerritoryTag(name: t.trim(), category: 'terrrec'),
      ];

  bool hasTag(String tagName) {
    final target = tagName.trim().toLowerCase();
    if (target.isEmpty) return true;
    return tags.any((t) => t.toLowerCase() == target);
  }

  static List<HourglassTerritoryTag> _parseDynamicTagField(dynamic rawField) {
    if (rawField == null) return const [];
    if (rawField is List) {
      return HourglassTagParser.parseTagObjects(rawField);
    }
    if (rawField is String && rawField.trim().isNotEmpty) {
      final trimmed = rawField.trim();
      if (trimmed.startsWith('[')) {
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is List) {
            return HourglassTagParser.parseTagObjects(decoded);
          }
        } catch (_) {}
      }
      return HourglassTagParser.parseTagObjects([trimmed]);
    }
    if (rawField is Map) {
      return HourglassTagParser.parseTagObjects([rawField]);
    }
    return const [];
  }

  factory HourglassTerritoryRecord.fromJson(Map<String, dynamic> json) {
    final parsedTags = <HourglassTerritoryTag>[];
    final seenLower = <String>{};

    void addAllTags(dynamic rawField) {
      for (final t in _parseDynamicTagField(rawField)) {
        final k = t.displayName.toLowerCase();
        if (k.isNotEmpty && seenLower.add(k)) {
          parsedTags.add(t);
        }
      }
    }

    addAllTags(json['tags']);
    addAllTags(json['recordTags']);
    addAllTags(json['record_tags']);
    addAllTags(json['labels']);
    addAllTags(json['tag']);
    addAllTags(json['fa_extra_tags']);

    return HourglassTerritoryRecord._withTagObjects(
      parsedTags,
      id: (json['id'] as num?)?.toInt() ?? 0,
      territoryId: (json['territory_id'] as num?)?.toInt() ?? 0,
      userId: (json['user_id'] as num?)?.toInt() ?? 0,
      start: json['start']?.toString() ?? '',
      end: json['end']?.toString(),
      tags: [for (final t in parsedTags) t.displayName],
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out['id'] = id;
    out['territory_id'] = territoryId;
    out['user_id'] = userId;
    out['start'] = start;
    out['end'] = (end == null || end!.trim().isEmpty) ? null : end;
    final objs = tagObjects;
    final hadObjectTags =
        (raw['tags'] is List && (raw['tags'] as List).any((e) => e is Map)) ||
        objs.any((t) => t.id != null || t.color.isNotEmpty || t.raw != null);
    out['tags'] = hadObjectTags ? objs.map((t) => t.toJson()).toList() : tags;
    out.remove('fa_extra_tags');
    return out;
  }

  bool get isActiveCheckout => end == null || end!.trim().isEmpty;

  DateTime? get startDate => DateTime.tryParse(start);
  DateTime? get endDate =>
      (end == null || end!.trim().isEmpty) ? null : DateTime.tryParse(end!);

  HourglassTerritoryRecord copyWith({
    int? territoryId,
    String? start,
    String? end,
    bool clearEnd = false,
    int? userId,
    List<String>? tags,
    List<HourglassTerritoryTag>? tagObjects,
  }) {
    final nextTagObjs =
        tagObjects ??
        (tags != null
            ? HourglassTerritory._mergeUpdatedTagNames(this.tagObjects, tags)
            : _tagObjects);
    final nextTagNames = nextTagObjs != null
        ? [
            for (final t in nextTagObjs)
              if (t.displayName.isNotEmpty) t.displayName,
          ]
        : (tags ?? this.tags);
    return HourglassTerritoryRecord._withTagObjects(
      nextTagObjs,
      id: id,
      territoryId: territoryId ?? this.territoryId,
      userId: userId ?? this.userId,
      start: start ?? this.start,
      end: clearEnd ? null : (end ?? this.end),
      tags: nextTagNames,
      raw: raw,
    );
  }
}

class HourglassTerritoryAddress {
  final int id;
  final int territoryId;
  final int sortOrder;
  final String line1;
  final String line2;
  final String city;
  final String state;
  final String postalcode;
  final String notes;
  final String name;
  final String phone;
  final String? lastWorked;
  final int? lastWorkedBy;
  final bool dnc;
  final String lang;
  final String status;
  final double? longitude;
  final double? latitude;
  final bool hideOnMap;
  final List<HourglassTerritoryTag> tagObjects;
  final Map<String, dynamic> raw;

  HourglassTerritoryAddress({
    required this.id,
    required this.territoryId,
    this.sortOrder = 0,
    this.line1 = '',
    this.line2 = '',
    this.city = '',
    this.state = '',
    this.postalcode = '',
    this.notes = '',
    this.name = '',
    this.phone = '',
    this.lastWorked,
    this.lastWorkedBy,
    this.dnc = false,
    this.lang = '',
    this.status = '',
    this.longitude,
    this.latitude,
    this.hideOnMap = false,
    List<String> tags = const [],
    List<HourglassTerritoryTag>? tagObjects,
    this.raw = const {},
  }) : tagObjects =
           tagObjects ??
           [
             for (final t in tags)
               if (t.trim().isNotEmpty) HourglassTerritoryTag.fromDynamic(t),
           ];

  List<String> get tags => [
    for (final t in tagObjects)
      if (t.displayName.isNotEmpty) t.displayName,
  ];

  bool hasTag(String tagName) {
    final target = tagName.trim().toLowerCase();
    if (target.isEmpty) return true;
    return tags.any((t) => t.toLowerCase() == target);
  }

  factory HourglassTerritoryAddress.fromJson(Map<String, dynamic> json) {
    double? x;
    double? y;
    final loc = json['location'];
    if (loc is Map) {
      x = (loc['x'] as num?)?.toDouble();
      y = (loc['y'] as num?)?.toDouble();
    }
    final parsedTags = HourglassTagParser.parseTagObjects(json['tags']);
    return HourglassTerritoryAddress(
      id: (json['id'] as num?)?.toInt() ?? 0,
      territoryId: (json['territoryId'] as num?)?.toInt() ?? 0,
      sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      line1: json['line1']?.toString() ?? '',
      line2: json['line2']?.toString() ?? '',
      city: json['city']?.toString() ?? '',
      state: json['state']?.toString() ?? '',
      postalcode: json['postalcode']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      lastWorked: json['lastWorked']?.toString(),
      lastWorkedBy: (json['lastWorkedBy'] as num?)?.toInt(),
      dnc: json['dnc'] == true || json['dnc'] == 1,
      lang: json['lang']?.toString() ?? '',
      status: json['status']?.toString() ?? '',
      longitude: x,
      latitude: y,
      hideOnMap: json['hideOnMap'] == true || json['hideOnMap'] == 1,
      tagObjects: parsedTags,
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out['id'] = id;
    out['territoryId'] = territoryId;
    out['sortOrder'] = sortOrder;
    out['line1'] = line1;
    out['line2'] = line2;
    out['city'] = city;
    out['state'] = state;
    out['postalcode'] = postalcode;
    out['notes'] = notes;
    out['name'] = name;
    out['phone'] = phone;
    out['lastWorked'] = lastWorked;
    out['lastWorkedBy'] = lastWorkedBy;
    out['dnc'] = dnc;
    out['lang'] = lang;
    out['status'] = status;
    out['hideOnMap'] = hideOnMap;
    out['tags'] = tagObjects.map((t) => t.toJson()).toList();
    if (longitude != null && latitude != null) {
      out['location'] = {'x': longitude, 'y': latitude};
    }
    return out;
  }

  /// Indica se este endereço já foi marcado como trabalhado no ciclo S-13 atual.
  bool isWorkedInCycle(int? activeRecordId) {
    if (dnc) return false;
    final recRaw = raw['fa_worked_record_id'];
    if (recRaw == null) return false;
    if (activeRecordId == null) return false;
    return int.tryParse(recRaw.toString()) == activeRecordId;
  }

  /// Retorna uma cópia marcando/desmarcando este endereço como trabalhado no
  /// ciclo S-13 informado (preservando `lastWorked` como histórico no Hourglass).
  HourglassTerritoryAddress markWorkedInCycle({
    required int? recordId,
    required bool worked,
    String? isoDate,
    int? workedByPublisherId,
  }) {
    final nextRaw = Map<String, dynamic>.from(raw);
    if (worked && recordId != null) {
      final stamp = isoDate ?? DateTime.now().toIso8601String();
      nextRaw['fa_worked_record_id'] = recordId;
      nextRaw['fa_worked_at'] = stamp;
      return copyWith(
        lastWorked: stamp.split('T').first,
        lastWorkedBy: workedByPublisherId ?? lastWorkedBy,
        raw: nextRaw,
      );
    } else {
      nextRaw.remove('fa_worked_record_id');
      nextRaw.remove('fa_worked_at');
      return copyWith(raw: nextRaw);
    }
  }

  HourglassTerritoryAddress copyWith({
    int? territoryId,
    int? sortOrder,
    String? line1,
    String? line2,
    String? city,
    String? state,
    String? postalcode,
    String? notes,
    String? name,
    String? phone,
    String? lastWorked,
    int? lastWorkedBy,
    bool? dnc,
    String? lang,
    String? status,
    double? longitude,
    double? latitude,
    bool? hideOnMap,
    List<String>? tags,
    List<HourglassTerritoryTag>? tagObjects,
    Map<String, dynamic>? raw,
  }) {
    final nextTagObjs =
        tagObjects ??
        (tags != null
            ? HourglassTerritory._mergeUpdatedTagNames(this.tagObjects, tags)
            : this.tagObjects);
    return HourglassTerritoryAddress(
      id: id,
      territoryId: territoryId ?? this.territoryId,
      sortOrder: sortOrder ?? this.sortOrder,
      line1: line1 ?? this.line1,
      line2: line2 ?? this.line2,
      city: city ?? this.city,
      state: state ?? this.state,
      postalcode: postalcode ?? this.postalcode,
      notes: notes ?? this.notes,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      lastWorked: lastWorked ?? this.lastWorked,
      lastWorkedBy: lastWorkedBy ?? this.lastWorkedBy,
      dnc: dnc ?? this.dnc,
      lang: lang ?? this.lang,
      status: status ?? this.status,
      longitude: longitude ?? this.longitude,
      latitude: latitude ?? this.latitude,
      hideOnMap: hideOnMap ?? this.hideOnMap,
      tagObjects: nextTagObjs,
      raw: raw ?? this.raw,
    );
  }

  String get displayTitle {
    final l1 = line1.trim();
    final l2 = line2.trim();
    final nm = name.trim();
    final base = [l1, l2].where((s) => s.isNotEmpty).join(', ');
    if (base.isNotEmpty) return base;
    if (nm.isNotEmpty) return nm;
    return 'Endereço #$id';
  }

  bool get hasValidCoordinates =>
      latitude != null &&
      longitude != null &&
      (latitude != 0 || longitude != 0) &&
      latitude!.abs() <= 90 &&
      longitude!.abs() <= 180;

  /// Data de cadastro/descoberta no censo (quando registrado diretamente no app ou com `createdAt`).
  DateTime? get addedAt {
    final cand =
        raw['fa_added_at'] ??
        raw['createdAt'] ??
        raw['created_at'] ??
        raw['addedAt'];
    if (cand == null) return null;
    final parsed = DateTime.tryParse(cand.toString().trim());
    if (parsed != null) return parsed;
    final monthOnly = raw['fa_added_month']?.toString().trim() ?? '';
    final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(monthOnly);
    if (m != null) {
      return DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!), 1);
    }
    return null;
  }

  /// Mês (`YYYY-MM`) do cadastro do novo endereço no censo/cartão, ou null para base importada prévia.
  String? get addedMonthKey {
    final explicit = raw['fa_added_month']?.toString().trim() ?? '';
    if (RegExp(r'^\d{4}-\d{2}$').hasMatch(explicit)) return explicit;
    final dt = addedAt;
    if (dt == null) return null;
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
  }

  static Map<String, dynamic> stampAddedRaw(
    Map<String, dynamic> src,
    DateTime when,
  ) {
    final out = Map<String, dynamic>.from(src);
    out['fa_added_at'] = when.toIso8601String();
    out['fa_added_month'] =
        '${when.year}-${when.month.toString().padLeft(2, '0')}';
    return out;
  }

  static Map<String, dynamic> clearAddedRaw(Map<String, dynamic> src) {
    final out = Map<String, dynamic>.from(src);
    out.remove('fa_added_at');
    out.remove('fa_added_month');
    out.remove('createdAt');
    out.remove('created_at');
    out.remove('addedAt');
    return out;
  }
}

class HourglassTerritoryHealth {
  final HourglassTerritory territory;
  final HourglassTerritoryRecord? activeCheckout;
  final String? currentHolderName;
  final String? lastHolderName;
  final HourglassTerritoryRecord? lastRecord;
  final DateTime? lastWorkedDate;
  final int? daysSinceLastWorked;
  final HourglassTerritoryHealthStatus healthStatus;
  final int addressCount;
  final int dncCount;
  final int totalCheckoutsCount;

  const HourglassTerritoryHealth({
    required this.territory,
    this.activeCheckout,
    this.currentHolderName,
    this.lastHolderName,
    this.lastRecord,
    this.lastWorkedDate,
    this.daysSinceLastWorked,
    required this.healthStatus,
    this.addressCount = 0,
    this.dncCount = 0,
    this.totalCheckoutsCount = 0,
  });

  String? get effectiveResponsibleName => currentHolderName ?? lastHolderName;
}

enum HourglassS13SortField {
  priorityNextToWork('Próximo S-13'),
  code('Código'),
  locality('Localidade'),
  lastWorkedDate('Últ. Data'),
  holder('Responsável'),
  workCount('Qtd. Trabalhos'),
  addressCount('Endereços');

  final String label;
  const HourglassS13SortField(this.label);
}

class HourglassPioneerPacing {
  final HourglassPublisher publisher;
  final int serviceYear;
  final int monthsReported;
  final int monthsElapsedInSy;
  final double loggedHours;
  final double creditHours;
  final double totalHours;
  final double expectedPaceHours;
  final int totalStudies;

  const HourglassPioneerPacing({
    required this.publisher,
    required this.serviceYear,
    required this.monthsReported,
    this.monthsElapsedInSy = 12,
    required this.loggedHours,
    required this.creditHours,
    required this.totalHours,
    required this.expectedPaceHours,
    required this.totalStudies,
  });

  double get annualQuota => publisher.rpQuota ?? 600.0;
  double get varianceFromPace => totalHours - expectedPaceHours;
  double get remainingAnnualHours => math.max(0.0, annualQuota - totalHours);
  int get remainingMonthsInSy => math.max(0, 12 - monthsElapsedInSy);
  double get requiredMonthlyHoursRemaining => remainingMonthsInSy > 0
      ? remainingAnnualHours / remainingMonthsInSy
      : remainingAnnualHours;
  double get progressRatio =>
      annualQuota <= 0 ? 0.0 : (totalHours / annualQuota).clamp(0.0, 1.5);
  double get avgStudiesPerMonth =>
      monthsReported > 0 ? totalStudies / monthsReported : 0.0;
}

class HourglassRegionClosingSummary {
  final String tagName;
  final int totalTerritories;
  final int assignedNowCount;
  final int workedInPeriodCount;
  final int overdueOver180dCount;
  final int neverWorkedCount;
  final int due90To180dCount;
  final int recentUnder90dCount;
  final int noPolygonCount;
  final int totalAddressesCount;
  final int totalDncCount;
  final double? avgCycleDays;
  final List<HourglassTerritoryHealth> pendingInCycle;

  const HourglassRegionClosingSummary({
    required this.tagName,
    required this.totalTerritories,
    required this.assignedNowCount,
    required this.workedInPeriodCount,
    required this.overdueOver180dCount,
    required this.neverWorkedCount,
    required this.due90To180dCount,
    required this.recentUnder90dCount,
    required this.noPolygonCount,
    required this.totalAddressesCount,
    required this.totalDncCount,
    this.avgCycleDays,
    this.pendingInCycle = const [],
  });

  double get closingProgressRatio => totalTerritories == 0
      ? 0.0
      : (workedInPeriodCount / totalTerritories).clamp(0.0, 1.0);
  int get pendingCount => math.max(0, totalTerritories - workedInPeriodCount);
}

class HourglassRecordTagCoverageSummary {
  final HourglassTerritoryTag tag;
  final int totalActiveTerritories;
  final int workedTerritoriesCount;
  final int activeNowCount;
  final List<HourglassTerritoryHealth> pendingTerritories;

  const HourglassRecordTagCoverageSummary({
    required this.tag,
    required this.totalActiveTerritories,
    required this.workedTerritoriesCount,
    required this.activeNowCount,
    required this.pendingTerritories,
  });

  String get tagName => tag.displayName;
  int get pendingCount => pendingTerritories.length;
  double get progressRatio => totalActiveTerritories > 0
      ? (workedTerritoriesCount / totalActiveTerritories).clamp(0.0, 1.0)
      : 0.0;
}

class HourglassS13SheetRow {
  final HourglassTerritoryHealth health;
  final String primaryRegionTag;
  final String lastCompletedDateStr;
  final List<HourglassTerritoryRecord> chronologicalRecords;
  final int? serviceYear;

  const HourglassS13SheetRow({
    required this.health,
    required this.primaryRegionTag,
    required this.lastCompletedDateStr,
    required this.chronologicalRecords,
    this.serviceYear,
  });
}

class HourglassServiceYearComparison {
  final int currentServiceYear;
  final int previousServiceYear;
  final int comparedMonthsCount;
  final int currentMonthsCount;
  final int previousMonthsCount;
  final bool isSameCalendarSpan;
  final String currentPeriodSpanLabel;
  final String previousPeriodSpanLabel;
  final double avgActivePubsCurrent;
  final double avgActivePubsPrevious;
  final double avgRosterActiveCurrent;
  final double avgRosterActivePrevious;
  final double avgGrandActiveCurrent;
  final double avgGrandActivePrevious;
  final double avgHoursCurrent;
  final double avgHoursPrevious;
  final double avgStudiesCurrent;
  final double avgStudiesPrevious;
  final double avgSpecialCountCurrent;
  final double avgSpecialCountPrevious;
  final double avgSpecialHoursCurrent;
  final double avgSpecialHoursPrevious;
  final double avgSpecialStudiesCurrent;
  final double avgSpecialStudiesPrevious;
  final double avgMwAttendanceCurrent;
  final double avgMwAttendancePrevious;
  final double avgWeAttendanceCurrent;
  final double avgWeAttendancePrevious;

  // Métricas normalizadas pela base real de publicadores (eliminam distorção por redução/aumento do rol)
  final double avgStudiesPerPubCurrent;
  final double avgStudiesPerPubPrevious;
  final double participationRateCurrent;
  final double participationRatePrevious;
  final double pioneerShareRateCurrent;
  final double pioneerShareRatePrevious;
  final double hoursPerRegPioneerCurrent;
  final double hoursPerRegPioneerPrevious;
  final double hoursPerAuxPioneerCurrent;
  final double hoursPerAuxPioneerPrevious;
  final double mwAttendancePctOfPubsCurrent;
  final double mwAttendancePctOfPubsPrevious;
  final double weAttendancePctOfPubsCurrent;
  final double weAttendancePctOfPubsPrevious;
  final double lateReportsAvgCurrent;
  final double lateReportsAvgPrevious;
  final double onTimeRateCurrent;
  final double onTimeRatePrevious;

  const HourglassServiceYearComparison({
    required this.currentServiceYear,
    required this.previousServiceYear,
    required this.comparedMonthsCount,
    this.currentMonthsCount = 0,
    this.previousMonthsCount = 0,
    this.isSameCalendarSpan = false,
    this.currentPeriodSpanLabel = '',
    this.previousPeriodSpanLabel = '',
    required this.avgActivePubsCurrent,
    required this.avgActivePubsPrevious,
    this.avgRosterActiveCurrent = 0,
    this.avgRosterActivePrevious = 0,
    this.avgGrandActiveCurrent = 0,
    this.avgGrandActivePrevious = 0,
    required this.avgHoursCurrent,
    required this.avgHoursPrevious,
    required this.avgStudiesCurrent,
    required this.avgStudiesPrevious,
    this.avgSpecialCountCurrent = 0,
    this.avgSpecialCountPrevious = 0,
    this.avgSpecialHoursCurrent = 0,
    this.avgSpecialHoursPrevious = 0,
    this.avgSpecialStudiesCurrent = 0,
    this.avgSpecialStudiesPrevious = 0,
    required this.avgMwAttendanceCurrent,
    required this.avgMwAttendancePrevious,
    required this.avgWeAttendanceCurrent,
    required this.avgWeAttendancePrevious,
    this.avgStudiesPerPubCurrent = 0,
    this.avgStudiesPerPubPrevious = 0,
    this.participationRateCurrent = 0,
    this.participationRatePrevious = 0,
    this.pioneerShareRateCurrent = 0,
    this.pioneerShareRatePrevious = 0,
    this.hoursPerRegPioneerCurrent = 0,
    this.hoursPerRegPioneerPrevious = 0,
    this.hoursPerAuxPioneerCurrent = 0,
    this.hoursPerAuxPioneerPrevious = 0,
    this.mwAttendancePctOfPubsCurrent = 0,
    this.mwAttendancePctOfPubsPrevious = 0,
    this.weAttendancePctOfPubsCurrent = 0,
    this.weAttendancePctOfPubsPrevious = 0,
    this.lateReportsAvgCurrent = 0,
    this.lateReportsAvgPrevious = 0,
    this.onTimeRateCurrent = 1,
    this.onTimeRatePrevious = 1,
  });

  double? get headcountDeltaPct {
    final prevBase = avgGrandActivePrevious > 0
        ? avgGrandActivePrevious
        : (avgRosterActivePrevious > 0
              ? avgRosterActivePrevious
              : avgActivePubsPrevious);
    final curBase = avgGrandActiveCurrent > 0
        ? avgGrandActiveCurrent
        : (avgRosterActiveCurrent > 0
              ? avgRosterActiveCurrent
              : avgActivePubsCurrent);
    if (prevBase <= 0) return null;
    return (curBase - prevBase) / prevBase;
  }

  bool get hasSignificantHeadcountShift =>
      headcountDeltaPct != null && headcountDeltaPct!.abs() >= 0.15;
}

class HourglassRegionPeriodBreakdown {
  final String tagName;
  final int totalActiveCards;
  final int completed3m;
  final int completed6m;
  final int completed12m;
  final int inProgressNow;
  final int inProgressOver3m;
  final int inProgressOver6m;
  final int unworkedOver6m;
  final int unworkedOver12m;
  final int unworkedOver24m;
  final int neverWorked;

  const HourglassRegionPeriodBreakdown({
    required this.tagName,
    required this.totalActiveCards,
    required this.completed3m,
    required this.completed6m,
    required this.completed12m,
    required this.inProgressNow,
    required this.inProgressOver3m,
    required this.inProgressOver6m,
    required this.unworkedOver6m,
    required this.unworkedOver12m,
    required this.unworkedOver24m,
    required this.neverWorked,
  });
}

class HourglassTerritoryPeriodStats {
  final int totalCards;
  final int activeCards;
  final int disabledCards;
  final int assignedNowCount;
  final int unassignedCount;
  final int completed3mCount;
  final int completed6mCount;
  final int completed12mCount;
  final int inProgressAllCount;
  final int inProgressOver3mCount;
  final int inProgressOver6mCount;
  final int unworkedOver6mCount;
  final int unworkedOver12mCount;
  final int unworkedOver24mCount;
  final int neverWorkedCount;
  final double? avgCheckoutIntervalWeeks;
  final double? avgCheckoutDurationDays;
  final double coverage6mRatio;
  final double coverage12mRatio;
  final double publisherTerritoryParticipationRatio;
  final int totalAddressesCount;
  final int totalDncCount;
  final List<HourglassRegionPeriodBreakdown> byRegion;

  const HourglassTerritoryPeriodStats({
    required this.totalCards,
    required this.activeCards,
    required this.disabledCards,
    required this.assignedNowCount,
    required this.unassignedCount,
    required this.completed3mCount,
    required this.completed6mCount,
    required this.completed12mCount,
    required this.inProgressAllCount,
    required this.inProgressOver3mCount,
    required this.inProgressOver6mCount,
    required this.unworkedOver6mCount,
    required this.unworkedOver12mCount,
    required this.unworkedOver24mCount,
    required this.neverWorkedCount,
    this.avgCheckoutIntervalWeeks,
    this.avgCheckoutDurationDays,
    required this.coverage6mRatio,
    required this.coverage12mRatio,
    required this.publisherTerritoryParticipationRatio,
    required this.totalAddressesCount,
    required this.totalDncCount,
    this.byRegion = const [],
  });
}

class HourglassGroupHealthSummary {
  final HourglassFsGroup group;
  final String overseerName;
  final String assistantName;
  final int totalMembers;
  final int activeMembers;
  final int inactiveMembers;
  final int regularPioneersCount;
  final int specialPioneersCount;
  final int nativeMembersCount;
  final int baptizedCount;
  final int unbaptizedCount;
  final String? latestMonthKey;
  final int latestReportedCount;
  final int latestStudiesTotal;
  final double latestReportingRate;
  final double latestStudiesPerMember;

  const HourglassGroupHealthSummary({
    required this.group,
    required this.overseerName,
    required this.assistantName,
    required this.totalMembers,
    required this.activeMembers,
    required this.inactiveMembers,
    required this.regularPioneersCount,
    this.specialPioneersCount = 0,
    this.nativeMembersCount = 0,
    required this.baptizedCount,
    required this.unbaptizedCount,
    this.latestMonthKey,
    this.latestReportedCount = 0,
    this.latestStudiesTotal = 0,
    this.latestReportingRate = 0,
    this.latestStudiesPerMember = 0,
  });
}

class HourglassCityCensusMonthRow {
  final String month;
  final int cityNewCount;
  final int otherNewCount;
  final int cityCumulativeTotal;

  const HourglassCityCensusMonthRow({
    required this.month,
    required this.cityNewCount,
    required this.otherNewCount,
    required this.cityCumulativeTotal,
  });

  int get totalNewCount => cityNewCount + otherNewCount;
}

class HourglassCityCardCensusSummary {
  final HourglassTerritory territory;
  final int totalAddresses;
  final int activeAddresses;
  final int dncAddresses;
  final int newInPeriodCount;

  const HourglassCityCardCensusSummary({
    required this.territory,
    required this.totalAddresses,
    required this.activeAddresses,
    required this.dncAddresses,
    required this.newInPeriodCount,
  });
}

class HourglassCityCensusStats {
  final int cityCardsCount;
  final int cityTotalAddresses;
  final int cityActiveAddresses;
  final int cityDncAddresses;
  final int cityGeoAddresses;
  final int cityBaselineUnDatedCount;
  final int cityNewInPeriodCount;
  final int cityNewCurrentMonthCount;
  final int otherRegionsTotalAddresses;
  final int otherRegionsNewInPeriodCount;
  final int congregationTotalAddresses;
  final int congregationNewInPeriodCount;
  final int congregationNewCurrentMonthCount;
  final String currentMonthKey;
  final List<HourglassCityCensusMonthRow> monthlyRows;
  final List<HourglassCityCardCensusSummary> topCityCards;

  const HourglassCityCensusStats({
    required this.cityCardsCount,
    required this.cityTotalAddresses,
    required this.cityActiveAddresses,
    required this.cityDncAddresses,
    required this.cityGeoAddresses,
    required this.cityBaselineUnDatedCount,
    required this.cityNewInPeriodCount,
    required this.cityNewCurrentMonthCount,
    required this.otherRegionsTotalAddresses,
    required this.otherRegionsNewInPeriodCount,
    required this.congregationTotalAddresses,
    required this.congregationNewInPeriodCount,
    required this.congregationNewCurrentMonthCount,
    required this.currentMonthKey,
    this.monthlyRows = const [],
    this.topCityCards = const [],
  });
}

class HourglassCircuitOverseerSummary {
  final int monthsWindow;
  final String periodLabel;
  final String? startMonthKey;
  final String? endMonthKey;
  final DateTime? startDate;
  final DateTime? endDate;
  final DateTime generatedAt;
  final int totalRosterCount;
  final int activePublishersCount;
  final int congregationActivePublishersCount;
  final int inactivePublishersCount;
  final int baptizedCount;
  final int unbaptizedCount;
  final int nativeTotalCount;
  final int nativeBaptizedCount;
  final int nativeUnbaptizedCount;
  final int eldersCount;
  final int msCount;
  final int regularPioneersCount;
  final int specialPioneersCount;
  final int continuousAuxCount;
  final String? latestMonthKey;
  final double pctPublishersWithStudyLatest;
  final int unworkedTerritoriesInPeriodCount;
  final double unworkedTerritoriesInPeriodPct;
  final List<HourglassPublisher> missingLatestMonthPubs;
  final List<HourglassPublisher> inactivePublishersList;
  final HourglassServiceYearComparison? windowComparison;
  final HourglassServiceYearComparison? serviceYearComparison;
  final List<HourglassMonthlyTotal> recentTotals;
  final List<HourglassAttendanceRow> recentAttendance;
  final List<HourglassPioneerPacing> pioneerPacing;
  final List<HourglassGroupHealthSummary> groupSummaries;
  final HourglassTerritoryPeriodStats territoryStats;
  final HourglassCityCensusStats? cityAddressStats;
  final List<HourglassRegionClosingSummary> regionClosingSummaries;
  final List<HourglassFieldAlert> alerts;
  final Map<String, List<HourglassPublisher>> publisherTagGroups;
  final double avgPeriodRosterTotal;

  const HourglassCircuitOverseerSummary({
    required this.monthsWindow,
    required this.periodLabel,
    this.startMonthKey,
    this.endMonthKey,
    this.startDate,
    this.endDate,
    required this.generatedAt,
    required this.totalRosterCount,
    required this.activePublishersCount,
    this.congregationActivePublishersCount = 0,
    required this.inactivePublishersCount,
    required this.baptizedCount,
    required this.unbaptizedCount,
    this.nativeTotalCount = 0,
    this.nativeBaptizedCount = 0,
    this.nativeUnbaptizedCount = 0,
    required this.eldersCount,
    required this.msCount,
    required this.regularPioneersCount,
    required this.specialPioneersCount,
    required this.continuousAuxCount,
    this.latestMonthKey,
    required this.pctPublishersWithStudyLatest,
    this.unworkedTerritoriesInPeriodCount = 0,
    this.unworkedTerritoriesInPeriodPct = 0,
    this.missingLatestMonthPubs = const [],
    this.inactivePublishersList = const [],
    this.windowComparison,
    this.serviceYearComparison,
    this.recentTotals = const [],
    this.recentAttendance = const [],
    this.pioneerPacing = const [],
    this.groupSummaries = const [],
    required this.territoryStats,
    this.cityAddressStats,
    this.regionClosingSummaries = const [],
    this.alerts = const [],
    this.publisherTagGroups = const {},
    this.avgPeriodRosterTotal = 0,
  });

  static double? _avgNums(Iterable<double?> vals) {
    final nonNull = vals.whereType<double>().toList();
    if (nonNull.isEmpty) return null;
    return nonNull.reduce((a, b) => a + b) / nonNull.length;
  }

  double? get avgMidweekAttendance => _avgNums([
    for (final a in recentAttendance)
      if (a.mwAvg > 0) a.mwAvg,
  ]);

  double? get avgWeekendAttendance => _avgNums([
    for (final a in recentAttendance)
      if (a.weAvg > 0) a.weAvg,
  ]);

  double? get avgNativeMidweekAttendance =>
      _avgNums(recentAttendance.map((a) => a.resolvedMidweekNativesAvg));

  double? get avgNativeWeekendAttendance =>
      _avgNums(recentAttendance.map((a) => a.resolvedWeekendNativesAvg));

  double? get nativeMidweekPctOfRegistered =>
      (avgNativeMidweekAttendance != null && nativeTotalCount > 0)
      ? (avgNativeMidweekAttendance! / nativeTotalCount) * 100.0
      : null;

  double? get nativeWeekendPctOfRegistered =>
      (avgNativeWeekendAttendance != null && nativeTotalCount > 0)
      ? (avgNativeWeekendAttendance! / nativeTotalCount) * 100.0
      : null;

  double? get avgZoomMidweekTotal =>
      _avgNums(recentAttendance.map((a) => a.resolvedMwZoomTotalAvg));
  double? get avgZoomMidweekNativos =>
      _avgNums(recentAttendance.map((a) => a.resolvedMwZoomNativosAvg));
  double? get avgZoomWeekendTotal =>
      _avgNums(recentAttendance.map((a) => a.resolvedWeZoomTotalAvg));
  double? get avgZoomWeekendNativos =>
      _avgNums(recentAttendance.map((a) => a.resolvedWeZoomNativosAvg));

  double? get avgWhatsappMidweekTotal =>
      _avgNums(recentAttendance.map((a) => a.resolvedMwWhatsappTotalAvg));
  double? get avgWhatsappMidweekNativos =>
      _avgNums(recentAttendance.map((a) => a.resolvedMwWhatsappNativosAvg));
  double? get avgWhatsappWeekendTotal =>
      _avgNums(recentAttendance.map((a) => a.resolvedWeWhatsappTotalAvg));
  double? get avgWhatsappWeekendNativos =>
      _avgNums(recentAttendance.map((a) => a.resolvedWeWhatsappNativosAvg));

  double? get avgRemoteWeekendTotal =>
      _avgNums(recentAttendance.map((a) => a.resolvedWeRemoteTotalAvg));
  double? get avgRemoteWeekendNativos =>
      _avgNums(recentAttendance.map((a) => a.resolvedWeRemoteNativosAvg));

  double? get remoteWeekendSharePctOfS88 {
    final ratios = <double>[
      for (final a in recentAttendance)
        if (a.weAvg > 0 && a.resolvedWeRemoteTotalAvg != null)
          (a.resolvedWeRemoteTotalAvg! / a.weAvg) * 100.0,
    ];
    return ratios.isEmpty
        ? null
        : ratios.reduce((a, b) => a + b) / ratios.length;
  }

  double? get midweekToWeekendRetentionPct =>
      (avgMidweekAttendance != null &&
          avgWeekendAttendance != null &&
          avgWeekendAttendance! > 0)
      ? (avgMidweekAttendance! / avgWeekendAttendance!) * 100.0
      : null;

  double? get estimatedNonPublisherWeekendVisitors {
    final baseRef = avgPeriodRosterTotal > 0
        ? avgPeriodRosterTotal
        : activePublishersCount.toDouble();
    if (avgWeekendAttendance == null || baseRef <= 0) return null;
    return avgWeekendAttendance! - baseRef;
  }
}

/// Regras configuráveis e ajustes pontuais persistentes do módulo Hourglass (exportáveis/importáveis via JSON).
class HourglassRulesConfig {
  final String scReportTitle;
  final String whatsappStartMonth;
  final bool requireNativeMajorityInRemote;
  final double regularPioneerAnnualQuota;
  final double specialPioneerAnnualQuota;
  final double pioneerAlertMonthlyHours;
  final int territoryDueDays;
  final int territoryOverdueDays;
  final String scCustomNotes;
  final Map<String, dynamic> scMetricOverrides;

  const HourglassRulesConfig({
    this.scReportTitle = 'RELATÓRIO VISITA DO SUPERINTENDENTE DE CIRCUITO',
    this.whatsappStartMonth = '2026-06',
    this.requireNativeMajorityInRemote = true,
    this.regularPioneerAnnualQuota = 600.0,
    this.specialPioneerAnnualQuota = 1200.0,
    this.pioneerAlertMonthlyHours = 60.0,
    this.territoryDueDays = 90,
    this.territoryOverdueDays = 180,
    this.scCustomNotes = '',
    this.scMetricOverrides = const {},
  });

  String get effectiveScReportTitle {
    final t = scReportTitle.trim();
    if (t.isEmpty || t.toUpperCase().startsWith('DOSSIÊ VISITA')) {
      return 'RELATÓRIO VISITA DO SUPERINTENDENTE DE CIRCUITO';
    }
    return t;
  }

  bool get isDefault =>
      scReportTitle.trim() ==
          'RELATÓRIO VISITA DO SUPERINTENDENTE DE CIRCUITO' &&
      whatsappStartMonth == '2026-06' &&
      requireNativeMajorityInRemote == true &&
      regularPioneerAnnualQuota == 600.0 &&
      specialPioneerAnnualQuota == 1200.0 &&
      pioneerAlertMonthlyHours == 60.0 &&
      territoryDueDays == 90 &&
      territoryOverdueDays == 180 &&
      scCustomNotes.trim().isEmpty &&
      scMetricOverrides.isEmpty;

  factory HourglassRulesConfig.fromJson(Map<String, dynamic>? json) {
    if (json == null || json.isEmpty) return const HourglassRulesConfig();
    final rawTitle = json['scReportTitle']?.toString().trim() ?? '';
    return HourglassRulesConfig(
      scReportTitle: rawTitle.isNotEmpty
          ? rawTitle
          : 'RELATÓRIO VISITA DO SUPERINTENDENTE DE CIRCUITO',
      whatsappStartMonth:
          json['whatsappStartMonth']?.toString().trim().isNotEmpty == true
          ? json['whatsappStartMonth'].toString().trim()
          : '2026-06',
      requireNativeMajorityInRemote:
          json['requireNativeMajorityInRemote'] != false,
      regularPioneerAnnualQuota:
          (json['regularPioneerAnnualQuota'] as num?)?.toDouble() ?? 600.0,
      specialPioneerAnnualQuota:
          (json['specialPioneerAnnualQuota'] as num?)?.toDouble() ?? 1200.0,
      pioneerAlertMonthlyHours:
          (json['pioneerAlertMonthlyHours'] as num?)?.toDouble() ?? 60.0,
      territoryDueDays: (json['territoryDueDays'] as num?)?.toInt() ?? 90,
      territoryOverdueDays:
          (json['territoryOverdueDays'] as num?)?.toInt() ?? 180,
      scCustomNotes: json['scCustomNotes']?.toString() ?? '',
      scMetricOverrides: json['scMetricOverrides'] is Map
          ? Map<String, dynamic>.from(json['scMetricOverrides'] as Map)
          : const {},
    );
  }

  HourglassRulesConfig mergePatch(Map<String, dynamic> patch) {
    final base = toJson();
    patch.forEach((k, v) {
      if (v != null) base[k] = v;
    });
    return HourglassRulesConfig.fromJson(base);
  }

  Map<String, dynamic> toJson() => {
    'scReportTitle': effectiveScReportTitle,
    'whatsappStartMonth': whatsappStartMonth,
    'requireNativeMajorityInRemote': requireNativeMajorityInRemote,
    'regularPioneerAnnualQuota': regularPioneerAnnualQuota,
    'specialPioneerAnnualQuota': specialPioneerAnnualQuota,
    'pioneerAlertMonthlyHours': pioneerAlertMonthlyHours,
    'territoryDueDays': territoryDueDays,
    'territoryOverdueDays': territoryOverdueDays,
    if (scCustomNotes.trim().isNotEmpty) 'scCustomNotes': scCustomNotes.trim(),
    if (scMetricOverrides.isNotEmpty) 'scMetricOverrides': scMetricOverrides,
  };
}

class HourglassTerritoryMatch {
  final HourglassTerritory territory;
  final bool isInsidePolygon;
  final double distanceMeters;

  const HourglassTerritoryMatch({
    required this.territory,
    required this.isInsidePolygon,
    required this.distanceMeters,
  });

  String get reasonLabel {
    if (isInsidePolygon) return 'Dentro do polígono do cartão';
    if (distanceMeters < 1000) {
      return 'A ${distanceMeters.round()} m (mais próximo)';
    }
    return 'A ${(distanceMeters / 1000.0).toStringAsFixed(2)} km';
  }
}

enum HourglassFieldAlertSeverity { urgent, attention, info }

class HourglassFieldAlert {
  final HourglassFieldAlertSeverity severity;
  final String category;
  final String title;
  final String detail;
  final int? publisherId;
  final int? territoryId;

  const HourglassFieldAlert({
    required this.severity,
    required this.category,
    required this.title,
    required this.detail,
    this.publisherId,
    this.territoryId,
  });
}

/// Configurações globais de exibição da camada de fundo (bairros, zonas, referências).
class HourglassBackdropSettings {
  final bool enabled;
  final bool showLabels;
  final double fillOpacity;

  const HourglassBackdropSettings({
    this.enabled = true,
    this.showLabels = true,
    this.fillOpacity = 0.16,
  });

  factory HourglassBackdropSettings.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const HourglassBackdropSettings();
    final opacity = (json['fillOpacity'] as num?)?.toDouble() ?? 0.16;
    return HourglassBackdropSettings(
      enabled: json['enabled'] != false,
      showLabels: json['showLabels'] != false,
      fillOpacity: opacity.clamp(0.05, 0.55),
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'showLabels': showLabels,
    'fillOpacity': fillOpacity,
  };

  HourglassBackdropSettings copyWith({
    bool? enabled,
    bool? showLabels,
    double? fillOpacity,
  }) => HourglassBackdropSettings(
    enabled: enabled ?? this.enabled,
    showLabels: showLabels ?? this.showLabels,
    fillOpacity: (fillOpacity ?? this.fillOpacity).clamp(0.05, 0.55),
  );
}

/// Polígono de fundo (ex.: bairro importado de `.kmz`/`.kml`/`.geojson`) exibido
/// abaixo de todos os cartões de território sem criar cartões extras no S-13.
class HourglassBackdropPolygon {
  final String id;
  final String name;
  final String colorHex;
  final List<List<GeoPointLatLng>> rings;
  final bool visible;

  const HourglassBackdropPolygon({
    required this.id,
    required this.name,
    this.colorHex = '#64748B',
    this.rings = const [],
    this.visible = true,
  });

  int get colorValue {
    final clean = colorHex.trim().replaceFirst('#', '');
    if (clean.length == 6) {
      final parsed = int.tryParse('FF$clean', radix: 16);
      if (parsed != null) return parsed;
    } else if (clean.length == 8) {
      final parsed = int.tryParse(clean, radix: 16);
      if (parsed != null) return parsed;
    }
    return 0xFF64748B;
  }

  GeoPointLatLng? get centroid {
    var sumLat = 0.0;
    var sumLon = 0.0;
    var count = 0;
    for (final ring in rings) {
      for (final p in ring) {
        if (!p.latitude.isFinite || !p.longitude.isFinite) continue;
        sumLat += p.latitude;
        sumLon += p.longitude;
        count++;
      }
    }
    if (count == 0) return null;
    return GeoPointLatLng(sumLat / count, sumLon / count);
  }

  factory HourglassBackdropPolygon.fromJson(Map<String, dynamic> json) {
    final rings = <List<GeoPointLatLng>>[];
    final rawRings = json['rings'];
    if (rawRings is List) {
      for (final rawRing in rawRings) {
        if (rawRing is! List) continue;
        final pts = <GeoPointLatLng>[];
        for (final pt in rawRing) {
          if (pt is List && pt.length >= 2 && pt[0] is num && pt[1] is num) {
            pts.add(
              GeoPointLatLng(
                (pt[1] as num).toDouble(),
                (pt[0] as num).toDouble(),
              ),
            );
          }
        }
        if (pts.length >= 3) rings.add(pts);
      }
    }
    return HourglassBackdropPolygon(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Bairro',
      colorHex: json['colorHex']?.toString() ?? '#64748B',
      rings: rings,
      visible: json['visible'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'colorHex': colorHex,
    'visible': visible,
    'rings': [
      for (final ring in rings)
        [
          for (final p in ring) [p.longitude, p.latitude],
        ],
    ],
  };

  HourglassBackdropPolygon copyWith({
    String? id,
    String? name,
    String? colorHex,
    List<List<GeoPointLatLng>>? rings,
    bool? visible,
  }) => HourglassBackdropPolygon(
    id: id ?? this.id,
    name: name ?? this.name,
    colorHex: colorHex ?? this.colorHex,
    rings: rings ?? this.rings,
    visible: visible ?? this.visible,
  );
}

class HourglassWorkspace {
  final HourglassCongregation congregation;
  final List<HourglassPublisher> publishers;
  final List<HourglassNotPublisher> notPublishers;
  final List<Map<String, dynamic>> addresses;
  final List<HourglassFsGroup> fsGroups;
  final List<HourglassAttendanceRow> attendance;
  final List<Map<String, dynamic>> attendanceGroups;
  final List<HourglassReport> reports;
  final List<HourglassMonthlyTotal> monthlyTotals;
  final Map<String, List<int>> privileges;
  final List<Map<String, dynamic>> userPrivileges;
  final List<HourglassTerritory> territories;
  final List<HourglassTerritoryRecord> territoryRecords;
  final List<HourglassTerritoryAddress> territoryAddresses;
  final List<HourglassBackdropPolygon> backdropPolygons;
  final HourglassBackdropSettings backdropSettings;
  final HourglassPublicationsState publications;
  final List<HourglassScVisitSchedule> scVisits;
  final HourglassRulesConfig rules;
  final bool attendanceSheetSeeded;
  final bool publisherTagsSeeded;
  final bool cityCensusSepOctSeeded;
  final DateTime? lastImportedAt;
  final DateTime? lastExportedAt;

  const HourglassWorkspace({
    this.congregation = const HourglassCongregation(),
    this.publishers = const [],
    this.notPublishers = const [],
    this.addresses = const [],
    this.fsGroups = const [],
    this.attendance = const [],
    this.attendanceGroups = const [],
    this.reports = const [],
    this.monthlyTotals = const [],
    this.privileges = const {},
    this.userPrivileges = const [],
    this.territories = const [],
    this.territoryRecords = const [],
    this.territoryAddresses = const [],
    this.backdropPolygons = const [],
    this.backdropSettings = const HourglassBackdropSettings(),
    this.publications = const HourglassPublicationsState(),
    this.scVisits = const [],
    this.rules = const HourglassRulesConfig(),
    this.attendanceSheetSeeded = false,
    this.publisherTagsSeeded = false,
    this.cityCensusSepOctSeeded = false,
    this.lastImportedAt,
    this.lastExportedAt,
  });

  /// Polígonos de fundo efetivamente visíveis no mapa e nos PDFs.
  List<HourglassBackdropPolygon> get effectiveBackdropPolygons =>
      backdropSettings.enabled
      ? backdropPolygons.where((b) => b.visible && b.rings.isNotEmpty).toList()
      : const [];

  bool get isEmpty =>
      publishers.isEmpty &&
      territories.isEmpty &&
      attendance.isEmpty &&
      reports.isEmpty &&
      monthlyTotals.isEmpty &&
      publications.isEmpty &&
      scVisits.isEmpty;

  /// Determina o Ano de Serviço (01/set do ano anterior até 31/ago do ano corrente)
  /// correspondente a uma data [date]. Ex.: 2026-09-01 -> AS 2027; 2026-07-10 -> AS 2026.
  static int serviceYearOfDate(DateTime date) =>
      date.month >= 9 ? date.year + 1 : date.year;

  /// Determina o Ano de Serviço de um mês no formato `YYYY-MM` (Setembro..Agosto).
  /// Ex.: `2026-09` -> 2027; `2026-12` -> 2027; `2026-08` -> 2026.
  static int? serviceYearForMonthKey(String monthKey) {
    final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(monthKey.trim());
    if (m == null) return null;
    final y = int.parse(m.group(1)!);
    final mo = int.parse(m.group(2)!);
    if (mo < 1 || mo > 12) return null;
    return mo >= 9 ? y + 1 : y;
  }

  /// Lista as 12 chaves `YYYY-MM` de um Ano de Serviço [serviceYear]
  /// na ordem oficial do S-88 (`Setembro` do ano anterior até `Agosto`).
  static List<String> monthKeysForServiceYear(int serviceYear) {
    final out = <String>[];
    for (var mo = 9; mo <= 12; mo++) {
      out.add('${serviceYear - 1}-${mo.toString().padLeft(2, '0')}');
    }
    for (var mo = 1; mo <= 8; mo++) {
      out.add('$serviceYear-${mo.toString().padLeft(2, '0')}');
    }
    return out;
  }

  /// Par padrão para o formulário S-88 oficial: (Ano de serviço anterior, Ano de serviço atual).
  /// Ex.: em Dez/2026, retorna `(2026, 2027)`.
  static (int previousSy, int currentSy) defaultS88ServiceYearPair({
    DateTime? now,
  }) {
    final current = serviceYearOfDate(now ?? DateTime.now());
    return (current - 1, current);
  }

  /// Limites exatos [start, end] de um Ano de Serviço [serviceYear].
  static ({DateTime start, DateTime end}) serviceYearBounds(int serviceYear) =>
      (
        start: DateTime(serviceYear - 1, 9, 1),
        end: DateTime(serviceYear, 8, 31, 23, 59, 59),
      );

  /// Anos de Serviço presentes nos registros S-13, ordenados do mais recente ao mais antigo.
  List<int> get territoryServiceYearsAvailable {
    final years = <int>{serviceYearOfDate(DateTime.now())};
    for (final r in territoryRecords) {
      final end = r.endDate;
      final start = r.startDate;
      if (end != null) years.add(serviceYearOfDate(end));
      if (start != null) years.add(serviceYearOfDate(start));
    }
    final list = years.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  Map<int, HourglassPublisher> get publishersById => {
    for (final p in publishers) p.id: p,
  };

  Map<int, HourglassFsGroup> get fsGroupsById => {
    for (final g in fsGroups) g.id: g,
  };

  String resolvePersonName(int userId) {
    if (userId == 0) return 'Congregação / Geral';
    final p = publishersById[userId];
    if (p != null) return p.shortDisplayName;
    for (final np in notPublishers) {
      if (np.userId == userId || np.id == userId) return np.fullName;
    }
    return 'Publicador #$userId';
  }

  /// Comparação alfanumérica natural (`B1, B2, ..., B10` e `PLA-01, PLA-02`).
  static int compareNaturalTerritoryNumber(String a, String b) {
    final tokensRe = RegExp(r'(\d+|\D+)');
    final ta = tokensRe.allMatches(a.trim()).map((m) => m.group(0)!).toList();
    final tb = tokensRe.allMatches(b.trim()).map((m) => m.group(0)!).toList();
    final len = math.min(ta.length, tb.length);
    for (var i = 0; i < len; i++) {
      final na = int.tryParse(ta[i]);
      final nb = int.tryParse(tb[i]);
      if (na != null && nb != null) {
        final cmp = na.compareTo(nb);
        if (cmp != 0) return cmp;
      } else {
        final cmp = ta[i].toLowerCase().compareTo(tb[i].toLowerCase());
        if (cmp != 0) return cmp;
      }
    }
    return ta.length.compareTo(tb.length);
  }

  /// Tags completas com metadados (cor, id) encontradas nos territórios.
  List<HourglassTerritoryTag> get availableTerritoryTagObjects {
    const preferredOrder = ['Cidade', 'Betânia', 'Lago Grande', 'Comunidades'];
    final byLower = <String, HourglassTerritoryTag>{};
    for (final t in territories) {
      for (final tag in t.tagObjects) {
        final key = tag.displayName.toLowerCase();
        if (key.isEmpty) continue;
        final existing = byLower[key];
        if (existing == null ||
            (existing.id == null && tag.id != null) ||
            (existing.color.isEmpty && tag.color.isNotEmpty)) {
          byLower[key] = tag;
        }
      }
    }
    final ordered = <HourglassTerritoryTag>[];
    for (final p in preferredOrder) {
      final hit = byLower.remove(p.toLowerCase());
      if (hit != null) ordered.add(hit);
    }
    final rest = byLower.values.toList()
      ..sort(
        (a, b) =>
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
      );
    ordered.addAll(rest);
    return ordered;
  }

  /// Tags disponíveis nos territórios (ex.: Cidade, Lago Grande, Betânia, Comunidades) preservando ordem útil.
  List<String> get availableTerritoryTags => [
    for (final t in availableTerritoryTagObjects) t.displayName,
  ];

  /// Tags disponíveis nos endereços dos territórios.
  List<String> get availableAddressTags {
    final seen = <String, String>{};
    for (final a in territoryAddresses) {
      for (final tagName in a.tags) {
        final clean = tagName.trim();
        if (clean.isEmpty) continue;
        seen.putIfAbsent(clean.toLowerCase(), () => clean);
      }
    }
    final list = seen.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  /// Lista de dirigentes habilitados em `privileges['conductFS']`
  List<String> get fieldConductorNames {
    final ids = privileges['conductFS'] ?? const <int>[];
    final names = <String>{};
    for (final id in ids) {
      final p = publishersById[id];
      if (p != null && !p.isInactive) {
        names.add(
          p.firstname.trim().isNotEmpty ? p.firstname.trim() : p.fullName,
        );
      }
    }
    final list = names.toList()..sort();
    return list;
  }

  /// Endereço residencial vinculado a [publisher] em `ws.addresses` (se houver).
  Map<String, dynamic>? addressForPublisher(HourglassPublisher publisher) {
    final aid = publisher.addressId;
    if (aid == null) return null;
    for (final a in addresses) {
      if ((a['id'] as num?)?.toInt() == aid) return a;
    }
    return null;
  }

  /// Formata o endereço de [publisher] em texto legível (ou string vazia se não cadastrado).
  String formatPublisherAddress(HourglassPublisher publisher) {
    final addr = addressForPublisher(publisher);
    if (addr == null) return '';
    final line1 = addr['line1']?.toString().trim() ?? '';
    final line2 = addr['line2']?.toString().trim() ?? '';
    final city = addr['city']?.toString().trim() ?? '';
    final state = addr['state']?.toString().trim() ?? '';
    final cityState = [city, state].where((s) => s.isNotEmpty).join('/');
    return [line1, line2, cityState].where((s) => s.isNotEmpty).join(', ');
  }

  /// Lista as chaves de privilégios atribuídas ao publicador [publisherId].
  List<String> privilegesOfPublisher(int publisherId) {
    final out = <String>[];
    privileges.forEach((k, ids) {
      if (ids.contains(publisherId)) out.add(k);
    });
    out.sort();
    return out;
  }

  /// Lista de Anciãos e Servos Ministeriais ativos ordenados por nome.
  List<HourglassPublisher> get activeEldersAndMs {
    final list =
        publishers.where((p) => !p.isInactive && (p.isElder || p.isMs)).toList()
          ..sort((a, b) => a.fullName.compareTo(b.fullName));
    return list;
  }

  /// Calcula saúde e rodízio S-13 de todos os territórios importados
  List<HourglassTerritoryHealth> buildTerritoryHealthList({DateTime? now}) {
    final refNow = now ?? DateTime.now();
    final today = DateTime(refNow.year, refNow.month, refNow.day);
    final pubMap = publishersById;

    final recordsByTerritory = <int, List<HourglassTerritoryRecord>>{};
    for (final r in territoryRecords) {
      recordsByTerritory.putIfAbsent(r.territoryId, () => []).add(r);
    }

    final addressesByTerritory = <int, List<HourglassTerritoryAddress>>{};
    for (final a in territoryAddresses) {
      addressesByTerritory.putIfAbsent(a.territoryId, () => []).add(a);
    }

    final result = <HourglassTerritoryHealth>[];
    for (final t in territories) {
      final recs = List<HourglassTerritoryRecord>.from(
        recordsByTerritory[t.id] ?? const [],
      );
      recs.sort((a, b) {
        final da = a.endDate ?? a.startDate ?? DateTime(1900);
        final db = b.endDate ?? b.startDate ?? DateTime(1900);
        return db.compareTo(da);
      });

      final addrs = addressesByTerritory[t.id] ?? const [];
      final dncCount = addrs.where((a) => a.dnc).length;

      final active = recs.where((r) => r.isActiveCheckout).firstOrNull;
      final completed = recs.where((r) => !r.isActiveCheckout).toList();
      completed.sort((a, b) {
        final da = a.endDate ?? DateTime(1900);
        final db = b.endDate ?? DateTime(1900);
        return db.compareTo(da);
      });
      final lastCompleted = completed.firstOrNull;
      final lastWorked = lastCompleted?.endDate;
      final daysSince = lastWorked != null
          ? today
                .difference(
                  DateTime(lastWorked.year, lastWorked.month, lastWorked.day),
                )
                .inDays
          : null;

      late final HourglassTerritoryHealthStatus healthStatus;
      if (t.disabled) {
        healthStatus = HourglassTerritoryHealthStatus.disabled;
      } else if (active != null) {
        healthStatus = HourglassTerritoryHealthStatus.assigned;
      } else if (daysSince == null) {
        healthStatus = HourglassTerritoryHealthStatus.neverWorked;
      } else if (daysSince > 180) {
        healthStatus = HourglassTerritoryHealthStatus.overdueOver180d;
      } else if (daysSince >= 90) {
        healthStatus = HourglassTerritoryHealthStatus.due90To180d;
      } else {
        healthStatus = HourglassTerritoryHealthStatus.recentUnder90d;
      }

      final holderName = active != null
          ? (pubMap[active.userId]?.shortDisplayName ??
                resolvePersonName(active.userId))
          : null;
      final lastHolderName = lastCompleted != null
          ? (pubMap[lastCompleted.userId]?.shortDisplayName ??
                resolvePersonName(lastCompleted.userId))
          : (recs.isNotEmpty
                ? (pubMap[recs.first.userId]?.shortDisplayName ??
                      resolvePersonName(recs.first.userId))
                : null);

      result.add(
        HourglassTerritoryHealth(
          territory: t,
          activeCheckout: active,
          currentHolderName: holderName,
          lastHolderName: lastHolderName,
          lastRecord: recs.firstOrNull,
          lastWorkedDate: lastWorked,
          daysSinceLastWorked: daysSince,
          healthStatus: healthStatus,
          addressCount: addrs.length,
          dncCount: dncCount,
          totalCheckoutsCount: recs.length,
        ),
      );
    }
    return sortTerritoryHealthList(result);
  }

  /// Ordena lista de saúde S-13 por prioridade ("próximo a trabalhar: mais antigo e menos trabalhado")
  /// ou por qualquer coluna escolhida pelo usuário (ASC / DESC).
  static List<HourglassTerritoryHealth> sortTerritoryHealthList(
    List<HourglassTerritoryHealth> items, {
    HourglassS13SortField sortBy = HourglassS13SortField.priorityNextToWork,
    bool ascending = true,
  }) {
    final out = List<HourglassTerritoryHealth>.from(items);
    int comparePriority(
      HourglassTerritoryHealth a,
      HourglassTerritoryHealth b,
    ) {
      int bucket(HourglassTerritoryHealth h) {
        if (h.territory.disabled) return 2;
        if (h.activeCheckout != null) return 1;
        return 0;
      }

      final ba = bucket(a);
      final bb = bucket(b);
      if (ba != bb) return ba.compareTo(bb);

      if (ba == 0) {
        // Nunca trabalhados primeiro, depois maior tempo sem trabalhar (data mais antiga),
        // e em empate quem foi trabalhado menos vezes (`totalCheckoutsCount` menor).
        final da = a.daysSinceLastWorked;
        final db = b.daysSinceLastWorked;
        if (da == null && db != null) return -1;
        if (da != null && db == null) return 1;
        if (da != null && db != null && da != db) {
          return db.compareTo(da);
        }
        final workCmp = a.totalCheckoutsCount.compareTo(b.totalCheckoutsCount);
        if (workCmp != 0) return workCmp;
      } else if (ba == 1) {
        final sa = a.activeCheckout?.startDate ?? DateTime(1900);
        final sb = b.activeCheckout?.startDate ?? DateTime(1900);
        final cmp = sa.compareTo(sb);
        if (cmp != 0) return cmp;
      }

      return compareNaturalTerritoryNumber(
        a.territory.number,
        b.territory.number,
      );
    }

    out.sort((a, b) {
      int cmp;
      switch (sortBy) {
        case HourglassS13SortField.priorityNextToWork:
          cmp = comparePriority(a, b);
          break;
        case HourglassS13SortField.code:
          cmp = compareNaturalTerritoryNumber(
            a.territory.number,
            b.territory.number,
          );
          break;
        case HourglassS13SortField.locality:
          // Agrupa estritamente pela etiqueta/região principal primeiro
          // (Betânia juntas, Cidade juntas, Comunidades juntas, Lago Grande juntas)
          // antes de ordenar naturalmente pelo número e sublocalidade.
          final regionA = _primaryRegionSortKey(a.territory);
          final regionB = _primaryRegionSortKey(b.territory);
          cmp = regionA.compareTo(regionB);
          if (cmp == 0) {
            cmp = compareNaturalTerritoryNumber(
              a.territory.number,
              b.territory.number,
            );
          }
          if (cmp == 0) {
            cmp = a.territory.locality.toLowerCase().compareTo(
              b.territory.locality.toLowerCase(),
            );
          }
          break;
        case HourglassS13SortField.lastWorkedDate:
          final da = a.lastWorkedDate;
          final db = b.lastWorkedDate;
          if (da == null && db == null) {
            cmp = compareNaturalTerritoryNumber(
              a.territory.number,
              b.territory.number,
            );
          } else if (da == null) {
            cmp = -1;
          } else if (db == null) {
            cmp = 1;
          } else {
            cmp = da.compareTo(db);
          }
          break;
        case HourglassS13SortField.holder:
          final ha = (a.effectiveResponsibleName ?? '').trim().toLowerCase();
          final hb = (b.effectiveResponsibleName ?? '').trim().toLowerCase();
          if (ha.isEmpty && hb.isNotEmpty) {
            cmp = 1;
          } else if (ha.isNotEmpty && hb.isEmpty) {
            cmp = -1;
          } else {
            cmp = ha.compareTo(hb);
          }
          if (cmp == 0) {
            cmp = compareNaturalTerritoryNumber(
              a.territory.number,
              b.territory.number,
            );
          }
          break;
        case HourglassS13SortField.workCount:
          cmp = a.totalCheckoutsCount.compareTo(b.totalCheckoutsCount);
          if (cmp == 0) {
            cmp = compareNaturalTerritoryNumber(
              a.territory.number,
              b.territory.number,
            );
          }
          break;
        case HourglassS13SortField.addressCount:
          cmp = a.addressCount.compareTo(b.addressCount);
          if (cmp == 0) {
            cmp = compareNaturalTerritoryNumber(
              a.territory.number,
              b.territory.number,
            );
          }
          break;
      }
      return ascending ? cmp : -cmp;
    });
    return out;
  }

  /// Ordena endereços geolocalizados por rota de caminhada (vizinho mais próximo via Haversine).
  static List<HourglassTerritoryAddress> orderAddressesByNearestRoute(
    List<HourglassTerritoryAddress> addresses, {
    bool startFromFirst = false,
  }) {
    if (addresses.length <= 2) {
      return [
        for (var i = 0; i < addresses.length; i++)
          addresses[i].copyWith(sortOrder: i + 1),
      ];
    }

    bool hasValidCoord(HourglassTerritoryAddress a) =>
        a.latitude != null &&
        a.longitude != null &&
        (a.latitude != 0 || a.longitude != 0) &&
        a.latitude!.abs() <= 90 &&
        a.longitude!.abs() <= 180;

    final geo = addresses.where(hasValidCoord).toList();
    final nonGeo = addresses.where((a) => !hasValidCoord(a)).toList();
    if (geo.length <= 1) {
      final combined = [...geo, ...nonGeo];
      return [
        for (var i = 0; i < combined.length; i++)
          combined[i].copyWith(sortOrder: i + 1),
      ];
    }

    double distMeters(
      HourglassTerritoryAddress a,
      HourglassTerritoryAddress b,
    ) {
      const r = 6371000.0;
      final dLat = (b.latitude! - a.latitude!) * math.pi / 180.0;
      final dLon = (b.longitude! - a.longitude!) * math.pi / 180.0;
      final rLat1 = a.latitude! * math.pi / 180.0;
      final rLat2 = b.latitude! * math.pi / 180.0;
      final sinLat = math.sin(dLat / 2);
      final sinLon = math.sin(dLon / 2);
      final h =
          sinLat * sinLat + math.cos(rLat1) * math.cos(rLat2) * sinLon * sinLon;
      return 2 * r * math.atan2(math.sqrt(h), math.sqrt(1 - h));
    }

    // Quando startFromFirst=true, respeita o 1º endereço atual como ponto inicial
    // e encadeia sempre o vizinho mais próximo a partir dele.
    final remaining = List<HourglassTerritoryAddress>.from(geo);
    if (!startFromFirst) {
      remaining.sort((a, b) {
        final latCmp = b.latitude!.compareTo(a.latitude!);
        return latCmp != 0 ? latCmp : a.longitude!.compareTo(b.longitude!);
      });
    }
    final ordered = <HourglassTerritoryAddress>[remaining.removeAt(0)];
    while (remaining.isNotEmpty) {
      final cur = ordered.last;
      var bestIdx = 0;
      var bestDist = distMeters(cur, remaining.first);
      for (var i = 1; i < remaining.length; i++) {
        final d = distMeters(cur, remaining[i]);
        if (d < bestDist) {
          bestDist = d;
          bestIdx = i;
        }
      }
      ordered.add(remaining.removeAt(bestIdx));
    }

    final combined = [...ordered, ...nonGeo];
    return [
      for (var i = 0; i < combined.length; i++)
        combined[i].copyWith(sortOrder: i + 1),
    ];
  }

  /// Recomenda territórios prioritários (não desabilitados, não designados, mais antigos e menos trabalhados primeiro)
  List<HourglassTerritoryHealth> suggestedTerritoriesForSchedule({
    DateTime? now,
    int limit = 10,
  }) {
    final all = buildTerritoryHealthList(now: now)
        .where(
          (h) =>
              h.healthStatus != HourglassTerritoryHealthStatus.disabled &&
              h.healthStatus != HourglassTerritoryHealthStatus.assigned,
        )
        .toList();
    return all.take(limit).toList();
  }

  List<int> get serviceYearsAvailable {
    final years = <int>{};
    for (final r in reports) {
      years.add(r.serviceYear);
    }
    for (final m in monthlyTotals) {
      final sy = m.serviceYear;
      if (sy != null) years.add(sy);
    }
    final list = years.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  /// Calcula ritmo de horas e estudos dos Pioneiros Regulares/Especiais no Ano de Serviço informado
  List<HourglassPioneerPacing> buildPioneerPacing(
    int serviceYear, {
    int? currentYear,
    int? currentMonth,
  }) {
    final now = DateTime.now();
    final refY = currentYear ?? now.year;
    final refM = currentMonth ?? now.month;
    final currentSy = refM >= 9 ? refY + 1 : refY;

    int monthsElapsedInSy;
    if (serviceYear < currentSy) {
      monthsElapsedInSy = 12;
    } else if (serviceYear > currentSy) {
      monthsElapsedInSy = 0;
    } else {
      // Ancora o ritmo esperado aos meses efetivamente fechados/relatados do Ano de Serviço
      // (ex.: relatórios até novembro = 3 meses -> 150h PR / 300h PE, mesmo se já estivermos em dezembro).
      var maxReportedSlot = 0;
      for (final r in reports) {
        if (r.serviceYear == serviceYear) {
          final slot = r.month >= 9 ? (r.month - 8) : (r.month + 4);
          if (slot > maxReportedSlot) maxReportedSlot = slot;
        }
      }
      for (final m in monthlyTotals) {
        if (m.serviceYear == serviceYear &&
            (m.totalReportedCount > 0 || m.totalHours > 0)) {
          final mm = _monthNumberOfKey(m.month);
          if (mm != null) {
            final slot = mm >= 9 ? (mm - 8) : (mm + 4);
            if (slot > maxReportedSlot) maxReportedSlot = slot;
          }
        }
      }
      final calendarElapsed = refM >= 9 ? (refM - 8) : (refM + 4);
      monthsElapsedInSy = maxReportedSlot > 0
          ? maxReportedSlot.clamp(1, 12)
          : calendarElapsed;
    }

    final pioneers = publishers
        .where(
          (p) => (p.isRegularPioneer || p.isSpecialPioneer) && !p.isInactive,
        )
        .toList();

    final pacing = <HourglassPioneerPacing>[];
    for (final p in pioneers) {
      final syReports = reports
          .where((r) => r.userId == p.id && r.serviceYear == serviceYear)
          .toList();
      final logged = syReports.fold<double>(0.0, (sum, r) => sum + r.hours);
      final credit = syReports.fold<double>(
        0.0,
        (sum, r) => sum + (r.creditHours ?? 0.0),
      );
      final studies = syReports.fold<int>(
        0,
        (sum, r) => sum + (r.studies ?? 0),
      );
      final quota =
          p.rpQuota ??
          (p.isSpecialPioneer
              ? rules.specialPioneerAnnualQuota
              : rules.regularPioneerAnnualQuota);
      final expected = (monthsElapsedInSy * (quota / 12.0));
      pacing.add(
        HourglassPioneerPacing(
          publisher: p.rpQuota == null && p.isSpecialPioneer
              ? p.copyWith(rpQuota: quota)
              : p,
          serviceYear: serviceYear,
          monthsReported: syReports.length,
          monthsElapsedInSy: monthsElapsedInSy,
          loggedHours: logged,
          creditHours: credit,
          totalHours: logged + credit,
          expectedPaceHours: expected,
          totalStudies: studies,
        ),
      );
    }
    pacing.sort((a, b) => b.totalHours.compareTo(a.totalHours));
    return pacing;
  }

  /// Resume o fechamento e cobertura S-13 por região (`Cidade`, `Lago Grande`, `Betânia`, `Comunidades`, etc.).
  List<HourglassRegionClosingSummary> buildRegionCoverageSummaries({
    DateTime? now,
    int? cycleDaysWindow = 180,
    int? serviceYear,
  }) {
    final refNow = now ?? DateTime.now();
    final allHealth = buildTerritoryHealthList(now: refNow);
    final recordsByTid = <int, List<HourglassTerritoryRecord>>{};
    for (final r in territoryRecords) {
      recordsByTid.putIfAbsent(r.territoryId, () => []).add(r);
    }

    bool isWorkedInCycle(HourglassTerritoryHealth h) {
      if (serviceYear != null) {
        final syStart = DateTime(serviceYear - 1, 9, 1);
        final syEnd = DateTime(serviceYear, 8, 31);
        final recs =
            recordsByTid[h.territory.id] ?? const <HourglassTerritoryRecord>[];
        return recs.any((r) {
          final end = r.endDate;
          if (end == null) return false;
          final d = DateTime(end.year, end.month, end.day);
          return !d.isBefore(syStart) && !d.isAfter(syEnd);
        });
      }
      if (h.daysSinceLastWorked == null) return false;
      return h.daysSinceLastWorked! <= (cycleDaysWindow ?? 180);
    }

    HourglassRegionClosingSummary buildForTag(
      String tagName,
      List<HourglassTerritoryHealth> subset,
    ) {
      final activeSet = subset.where((h) => !h.territory.disabled).toList();
      var assigned = 0;
      var workedInCycle = 0;
      var overdue = 0;
      var never = 0;
      var due = 0;
      var recent = 0;
      var noPoly = 0;
      var addrTotal = 0;
      var dncTotal = 0;
      var durationDaysSum = 0;
      var durationCount = 0;
      final pending = <HourglassTerritoryHealth>[];

      for (final h in activeSet) {
        if (h.activeCheckout != null) assigned++;
        if (h.healthStatus == HourglassTerritoryHealthStatus.overdueOver180d) {
          overdue++;
        } else if (h.healthStatus ==
            HourglassTerritoryHealthStatus.neverWorked) {
          never++;
        } else if (h.healthStatus ==
            HourglassTerritoryHealthStatus.due90To180d) {
          due++;
        } else if (h.healthStatus ==
            HourglassTerritoryHealthStatus.recentUnder90d) {
          recent++;
        }
        if (h.territory.extractPolygons().isEmpty) noPoly++;
        addrTotal += h.addressCount;
        dncTotal += h.dncCount;

        if (isWorkedInCycle(h)) {
          workedInCycle++;
        } else {
          pending.add(h);
        }

        for (final rec
            in recordsByTid[h.territory.id] ??
                const <HourglassTerritoryRecord>[]) {
          final s = rec.startDate;
          final e = rec.endDate;
          if (s != null && e != null && !e.isBefore(s)) {
            durationDaysSum += e.difference(s).inDays + 1;
            durationCount++;
          }
        }
      }

      pending.sort((a, b) {
        if (a.daysSinceLastWorked == null && b.daysSinceLastWorked == null) {
          return a.territory.number.compareTo(b.territory.number);
        }
        if (a.daysSinceLastWorked == null) return -1;
        if (b.daysSinceLastWorked == null) return 1;
        return b.daysSinceLastWorked!.compareTo(a.daysSinceLastWorked!);
      });

      return HourglassRegionClosingSummary(
        tagName: tagName,
        totalTerritories: activeSet.length,
        assignedNowCount: assigned,
        workedInPeriodCount: workedInCycle,
        overdueOver180dCount: overdue,
        neverWorkedCount: never,
        due90To180dCount: due,
        recentUnder90dCount: recent,
        noPolygonCount: noPoly,
        totalAddressesCount: addrTotal,
        totalDncCount: dncTotal,
        avgCycleDays: durationCount > 0
            ? durationDaysSum / durationCount
            : null,
        pendingInCycle: pending,
      );
    }

    final summaries = <HourglassRegionClosingSummary>[
      buildForTag('Geral', allHealth),
      for (final tag in availableTerritoryTags)
        buildForTag(
          tag,
          allHealth.where((h) => h.territory.hasTag(tag)).toList(),
        ),
    ];
    return summaries;
  }

  static String _primaryRegionSortKey(HourglassTerritory t) {
    final tag = t.primaryRegionTagName;
    final lower = tag
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('â', 'a')
        .replaceAll('ã', 'a')
        .replaceAll('é', 'e')
        .replaceAll('ê', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ô', 'o')
        .replaceAll('ú', 'u');
    if (lower.isEmpty) return 'zzz';
    return lower;
  }

  /// Etiquetas utilizadas nas designações S-13 (`territoryRecords`), preservando cores do Hourglass.
  List<HourglassTerritoryTag> get availableTerritoryRecordTagObjects {
    final byLower = <String, HourglassTerritoryTag>{};
    for (final r in territoryRecords) {
      for (final t in r.tagObjects) {
        final name = t.displayName;
        if (name.isEmpty) continue;
        final key = name.toLowerCase();
        final prev = byLower[key];
        if (prev == null || (prev.color.isEmpty && t.color.isNotEmpty)) {
          byLower[key] = t;
        }
      }
    }
    final list = byLower.values.toList()
      ..sort(
        (a, b) =>
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
      );
    return list;
  }

  List<String> get availableTerritoryRecordTags => [
    for (final t in availableTerritoryRecordTagObjects) t.displayName,
  ];

  /// Resume quantos territórios ativos já receberam cada etiqueta de designação S-13
  /// (ex.: `Campanha`, `Celebração`, `Congresso`, `Visita do Viajante`) e quais ainda faltam trabalhar.
  List<HourglassRecordTagCoverageSummary> buildRecordTagCoverageSummaries({
    DateTime? now,
    int? serviceYear,
    List<HourglassTerritoryHealth>? scopeHealth,
  }) {
    final refNow = now ?? DateTime.now();
    final activeHealth = (scopeHealth ?? buildTerritoryHealthList(now: refNow))
        .where((h) => !h.territory.disabled)
        .toList();
    if (activeHealth.isEmpty) return const [];

    final syBounds = serviceYear != null
        ? serviceYearBounds(serviceYear)
        : null;
    final currentSy = serviceYearOfDate(refNow);

    bool matchesSy(HourglassTerritoryRecord r) {
      if (syBounds == null) return true;
      final syStart = syBounds.start;
      final syEnd = syBounds.end;
      final s = r.startDate;
      final e = r.endDate;
      if (e != null) {
        final de = DateTime(e.year, e.month, e.day);
        return !de.isBefore(syStart) && !de.isAfter(syEnd);
      }
      if (s != null) {
        final ds = DateTime(s.year, s.month, s.day);
        final startedInSy = !ds.isBefore(syStart) && !ds.isAfter(syEnd);
        final carriedIntoCurrentSy =
            serviceYear == currentSy && ds.isBefore(syStart);
        return startedInSy || carriedIntoCurrentSy;
      }
      return false;
    }

    final scopedIds = {for (final h in activeHealth) h.territory.id};
    final tagObjsByLower = <String, HourglassTerritoryTag>{};
    final workedTidsByTag = <String, Set<int>>{};
    final activeTidsByTag = <String, Set<int>>{};

    for (final r in territoryRecords) {
      if (!scopedIds.contains(r.territoryId) || !matchesSy(r)) continue;
      for (final t in r.tagObjects) {
        final key = t.displayName.toLowerCase();
        if (key.isEmpty) continue;
        final prev = tagObjsByLower[key];
        if (prev == null || (prev.color.isEmpty && t.color.isNotEmpty)) {
          tagObjsByLower[key] = t;
        }
        (workedTidsByTag[key] ??= <int>{}).add(r.territoryId);
        if (r.isActiveCheckout) {
          (activeTidsByTag[key] ??= <int>{}).add(r.territoryId);
        }
      }
    }

    if (tagObjsByLower.isEmpty) return const [];

    final keys = tagObjsByLower.keys.toList()..sort();
    return [
      for (final k in keys)
        HourglassRecordTagCoverageSummary(
          tag: tagObjsByLower[k]!,
          totalActiveTerritories: activeHealth.length,
          workedTerritoriesCount: (workedTidsByTag[k] ?? const {}).length,
          activeNowCount: (activeTidsByTag[k] ?? const {}).length,
          pendingTerritories: [
            for (final h in activeHealth)
              if (!(workedTidsByTag[k] ?? const {}).contains(h.territory.id)) h,
          ],
        ),
    ];
  }

  /// Monta as linhas cronológicas da Folha S-13 Clássica para exibição e PDF oficial.
  /// Quando [serviceYear] é informado (01/set/(SY-1) a 31/ago/SY):
  /// - `Últ. Concl.` recebe a última data concluída estritamente anterior ao início do Ano de Serviço;
  /// - `chronologicalRecords` contém TODOS os ciclos pertencentes ao Ano de Serviço selecionado.
  List<HourglassS13SheetRow> buildS13SheetRows({
    DateTime? now,
    String? tagFilter,
    Set<String> excludedTags = const {},
    String? addressTagFilter,
    String? recordTagFilter,
    bool? recordTagPendingOnly,
    HourglassTerritoryHealthStatus? statusFilter,
    String searchQuery = '',
    HourglassS13SortField sortBy = HourglassS13SortField.priorityNextToWork,
    bool ascending = true,
    int? serviceYear,
  }) {
    final refNow = now ?? DateTime.now();
    final allHealth = sortTerritoryHealthList(
      buildTerritoryHealthList(now: refNow),
      sortBy: sortBy,
      ascending: ascending,
    );
    final q = searchQuery.trim().toLowerCase();
    final excludedLower = {
      for (final t in excludedTags)
        if (t.trim().isNotEmpty) t.trim().toLowerCase(),
    };
    final addrTagLower = addressTagFilter?.trim().toLowerCase() ?? '';
    final recTagLower = recordTagFilter?.trim().toLowerCase() ?? '';
    final recsByTid = <int, List<HourglassTerritoryRecord>>{};
    for (final r in territoryRecords) {
      recsByTid.putIfAbsent(r.territoryId, () => []).add(r);
    }
    final addrsByTid = <int, List<HourglassTerritoryAddress>>{};
    for (final a in territoryAddresses) {
      addrsByTid.putIfAbsent(a.territoryId, () => []).add(a);
    }

    final syBounds = serviceYear != null
        ? serviceYearBounds(serviceYear)
        : null;
    final currentSy = serviceYearOfDate(refNow);

    final out = <HourglassS13SheetRow>[];
    for (final h in allHealth) {
      if (tagFilter != null &&
          tagFilter.trim().isNotEmpty &&
          !h.territory.hasTag(tagFilter)) {
        continue;
      }
      if (excludedLower.isNotEmpty &&
          h.territory.tags.any(
            (tg) => excludedLower.contains(tg.toLowerCase()),
          )) {
        continue;
      }
      final addrs = addrsByTid[h.territory.id] ?? const [];
      if (addrTagLower.isNotEmpty &&
          !addrs.any((a) => a.hasTag(addrTagLower))) {
        continue;
      }
      if (statusFilter != null && h.healthStatus != statusFilter) {
        continue;
      }

      final allRecs = List<HourglassTerritoryRecord>.from(
        recsByTid[h.territory.id] ?? const [],
      );
      allRecs.sort((a, b) {
        final sa = a.startDate ?? DateTime(1900);
        final sb = b.startDate ?? DateTime(1900);
        final cmp = sa.compareTo(sb);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });

      final List<HourglassTerritoryRecord> selectedRecs;
      DateTime? ultConclDate;
      if (syBounds == null) {
        selectedRecs = allRecs;
        ultConclDate = h.lastWorkedDate;
      } else {
        final syStart = syBounds.start;
        final syEnd = syBounds.end;
        for (final r in allRecs) {
          final done = r.endDate;
          if (done == null) continue;
          final d = DateTime(done.year, done.month, done.day);
          if (d.isBefore(syStart)) {
            if (ultConclDate == null || d.isAfter(ultConclDate)) {
              ultConclDate = d;
            }
          }
        }
        selectedRecs = <HourglassTerritoryRecord>[];
        for (final r in allRecs) {
          final s = r.startDate;
          final e = r.endDate;
          if (e != null) {
            final de = DateTime(e.year, e.month, e.day);
            if (!de.isBefore(syStart) && !de.isAfter(syEnd)) {
              selectedRecs.add(r);
            }
          } else if (s != null) {
            final ds = DateTime(s.year, s.month, s.day);
            final startedInSy = !ds.isBefore(syStart) && !ds.isAfter(syEnd);
            final carriedIntoCurrentSy =
                serviceYear == currentSy && ds.isBefore(syStart);
            if (startedInSy || carriedIntoCurrentSy) {
              selectedRecs.add(r);
            }
          }
        }
      }

      if (recTagLower.isNotEmpty) {
        final hasRecTag = selectedRecs.any((r) => r.hasTag(recTagLower));
        if (recordTagPendingOnly == true &&
            (hasRecTag || h.territory.disabled)) {
          continue;
        }
        if (recordTagPendingOnly != true && !hasRecTag) {
          continue;
        }
      }

      if (q.isNotEmpty) {
        final matches =
            h.territory.number.toLowerCase().contains(q) ||
            h.territory.locality.toLowerCase().contains(q) ||
            h.territory.notes.toLowerCase().contains(q) ||
            h.territory.tags.any((tg) => tg.toLowerCase().contains(q)) ||
            (h.effectiveResponsibleName?.toLowerCase().contains(q) ?? false) ||
            allRecs.any(
              (r) => r.tags.any((rt) => rt.toLowerCase().contains(q)),
            ) ||
            addrs.any(
              (a) =>
                  a.displayTitle.toLowerCase().contains(q) ||
                  a.notes.toLowerCase().contains(q) ||
                  a.name.toLowerCase().contains(q) ||
                  a.tags.any((at) => at.toLowerCase().contains(q)),
            );
        if (!matches) continue;
      }

      final lastDone = ultConclDate != null
          ? '${ultConclDate.year}-${ultConclDate.month.toString().padLeft(2, '0')}-${ultConclDate.day.toString().padLeft(2, '0')}'
          : '';
      out.add(
        HourglassS13SheetRow(
          health: h,
          primaryRegionTag: h.territory.primaryRegionTagName,
          lastCompletedDateStr: lastDone,
          chronologicalRecords: selectedRecs,
          serviceYear: serviceYear,
        ),
      );
    }
    return out;
  }

  /// Retorna todos os meses distintos (`YYYY-MM`) presentes em totais, S-21 ou assistência.
  List<String> get availableMonthKeys {
    final keys = <String>{
      for (final m in effectiveMonthlyTotals)
        if (m.month.trim().isNotEmpty) m.month.trim(),
      for (final r in reports) r.yearMonthKey,
      for (final a in primaryAttendanceRows)
        if (a.month.trim().isNotEmpty) a.month.trim(),
    }.toList()..sort();
    return keys;
  }

  /// Retorna a série principal de assistência (1 linha por mês, priorizando `attendanceGroupId == 0`)
  /// para evitar que subgrupos (Zoom/Sala B) distorçam médias, picos ou gráficos.
  List<HourglassAttendanceRow> get primaryAttendanceRows {
    final byMonth = <String, List<HourglassAttendanceRow>>{};
    for (final row in attendance) {
      if (row.month.trim().isEmpty) continue;
      if (row.mwAvg <= 0 &&
          row.weAvg <= 0 &&
          !row.hasWeeklyBreakdown &&
          !row.channels.hasAnyData) {
        continue;
      }
      byMonth.putIfAbsent(row.month, () => []).add(row);
    }
    final out = <HourglassAttendanceRow>[];
    for (final entry in byMonth.entries) {
      final rows = entry.value;
      HourglassAttendanceRow? best = rows
          .where((r) => r.attendanceGroupId == 0)
          .firstOrNull;
      if (best == null) {
        rows.sort((a, b) => b.weAvg.compareTo(a.weAvg));
        best = rows.first;
      }
      out.add(best);
    }
    out.sort((a, b) => a.month.compareTo(b.month));
    return out;
  }

  /// Resolve todos os Grupos de Serviço de Campo ordenados naturalmente (Grupo 1 primeiro),
  /// sintetizando automaticamente grupos referenciados por publicadores caso falte no `fsGroups`.
  List<HourglassFsGroup> get resolvedFsGroups {
    final byId = <int, HourglassFsGroup>{};
    for (final g in fsGroups) {
      if (byId.containsKey(g.id)) {
        final prev = byId[g.id]!;
        if (g.name.length > prev.name.length ||
            (prev.overseerId == null && g.overseerId != null)) {
          byId[g.id] = g;
        }
      } else {
        byId[g.id] = g;
      }
    }
    for (final p in publishers) {
      final gid = p.groupId;
      if (gid != null && !byId.containsKey(gid)) {
        byId[gid] = HourglassFsGroup(id: gid, name: 'Grupo $gid');
      }
    }
    final hasGroupOne = byId.values.any(
      (g) => g.id == 1 || g.name.trim().toLowerCase() == 'grupo 1',
    );
    final hasOtherGroups = byId.isNotEmpty;
    final hasUnlinkedPublishers = publishers.any(
      (p) => p.groupId == null && !p.isExplicitlyUngrouped,
    );
    if (!hasGroupOne && hasOtherGroups && hasUnlinkedPublishers) {
      byId[1] = const HourglassFsGroup(id: 1, name: 'Grupo 1');
    }
    final list = byId.values.toList()
      ..sort((a, b) {
        final na = a.name.trim().isNotEmpty ? a.name : 'Grupo ${a.id}';
        final nb = b.name.trim().isNotEmpty ? b.name : 'Grupo ${b.id}';
        final cmp = compareNaturalTerritoryNumber(na, nb);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });
    return list;
  }

  /// Resolve o grupo efetivo de [publisher] usando exatamente a mesma regra
  /// que [membersOfGroup], garantindo consistência entre Dossiê, S-21 e Grupos.
  HourglassFsGroup? groupOfPublisher(HourglassPublisher publisher) {
    if (publisher.isExplicitlyUngrouped) return null;
    final allGroups = resolvedFsGroups;
    if (allGroups.isEmpty) return null;
    if (publisher.groupId != null) {
      for (final g in allGroups) {
        if (g.id == publisher.groupId) return g;
      }
      return null;
    }
    for (final g in allGroups) {
      if (g.memberIds.contains(publisher.id)) return g;
    }
    if (allGroups.length > 1) {
      for (final g in allGroups) {
        if (g.id == 1 || g.name.trim().toLowerCase() == 'grupo 1') {
          return g;
        }
      }
    }
    return null;
  }

  /// Membros de um grupo de trabalho (respeita marcação explícita `Sem grupo`,
  /// `p.groupId == g.id` com precedência sobre `memberIds` obsoletos, e atribui
  /// ao Grupo 1 apenas legados sem `groupId` e sem saída explícita).
  List<HourglassPublisher> membersOfGroup(HourglassFsGroup group) {
    final allGroups = resolvedFsGroups;
    final isGroupOne =
        group.id == 1 || group.name.trim().toLowerCase() == 'grupo 1';
    final assignedElsewhereIds = <int>{
      for (final other in allGroups)
        if (other.id != group.id) ...other.memberIds,
    };
    final memberSet = group.memberIds.toSet();
    final matched = publishers.where((p) {
      if (p.isExplicitlyUngrouped) return false;
      if (p.groupId != null) return p.groupId == group.id;
      return memberSet.contains(p.id) ||
          (isGroupOne &&
              !assignedElsewhereIds.contains(p.id) &&
              allGroups.length > 1);
    }).toList()..sort((a, b) => a.fullName.compareTo(b.fullName));
    return matched;
  }

  /// Publicadores não designados para nenhum Grupo de Saída de Campo (`groupOfPublisher(p) == null`).
  List<HourglassPublisher> get ungroupedPublishers {
    final list = [
      for (final p in publishers)
        if (groupOfPublisher(p) == null) p,
    ]..sort((a, b) => a.fullName.compareTo(b.fullName));
    return list;
  }

  /// Lista todas as tags extras cadastradas nos publicadores, ordenadas alfabeticamente.
  List<String> get availablePublisherTags {
    final byLower = <String, String>{};
    for (final p in publishers) {
      for (final t in p.extraTags) {
        byLower.putIfAbsent(t.toLowerCase(), () => t);
      }
    }
    final list = byLower.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  /// Mapa de `<Etiqueta Extra, Publicadores>` (ordenados por nome).
  Map<String, List<HourglassPublisher>> buildPublisherTagGroups({
    bool activeOnly = false,
  }) {
    final grouped = <String, List<HourglassPublisher>>{};
    final canonicalLabel = <String, String>{};
    for (final p in publishers) {
      if (activeOnly && p.isInactive) continue;
      for (final t in p.extraTags) {
        final key = t.toLowerCase();
        final label = canonicalLabel.putIfAbsent(key, () => t);
        grouped.putIfAbsent(label, () => []).add(p);
      }
    }
    for (final list in grouped.values) {
      list.sort((a, b) => a.fullName.compareTo(b.fullName));
    }
    final sortedKeys = grouped.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return {for (final k in sortedKeys) k: grouped[k]!};
  }

  /// Totais mensais efetivos (usa `monthlyTotals`, sintetiza meses apenas em `reports`
  /// e separa rigorosamente Pioneiros Especiais (`spec`) dos Pioneiros Regulares (`reg`)).
  List<HourglassMonthlyTotal> get effectiveMonthlyTotals {
    final map = <String, HourglassMonthlyTotal>{};
    for (final m in monthlyTotals) {
      if (m.congregationReportedCount > 0 ||
          m.congregationHours > 0 ||
          m.spec.count > 0 ||
          m.spec.hours > 0 ||
          m.rosterActiveCount > 0) {
        map[m.month] = m;
      }
    }
    final pubMap = publishersById;
    final byMonthReports = <String, List<HourglassReport>>{};
    for (final r in reports) {
      byMonthReports.putIfAbsent(r.yearMonthKey, () => []).add(r);
    }

    bool isSpecialReport(HourglassReport r) {
      final p = pubMap[r.userId];
      if (p != null && p.isSpecialPioneer) return true;
      final pLower = (r.pioneer ?? '').toLowerCase();
      return pLower.contains('special') || pLower.contains('especial');
    }

    final currentCongActive = publishers
        .where((p) => !p.isInactive && !p.isSpecialPioneer)
        .length;

    byMonthReports.forEach((mk, list) {
      final existing = map[mk];
      var specCount = 0;
      var specMin = 0;
      var specStudies = 0;
      var indRegCount = 0;
      var overrideDeductCount = 0;
      var overrideDeductMin = 0;
      var overrideDeductStudies = 0;

      for (final r in list) {
        if (isSpecialReport(r)) {
          specCount++;
          specMin += r.minutes;
          specStudies += r.studies ?? 0;
          final p = pubMap[r.userId];
          final pLower = (r.pioneer ?? '').toLowerCase();
          if (p != null &&
              p.hasLocalSpecialOverride &&
              !pLower.contains('special')) {
            overrideDeductCount++;
            overrideDeductMin += r.minutes;
            overrideDeductStudies += r.studies ?? 0;
          }
        } else {
          final pLower = (r.pioneer ?? '').toLowerCase();
          final pObj = pubMap[r.userId];
          if (pLower.contains('regular') ||
              (pLower.isEmpty && pObj?.isRegularPioneer == true)) {
            indRegCount++;
          }
        }
      }

      if (existing != null) {
        // Reconcilia `monthlyTotals.reg`: no Hourglass o bucket `reg` e `pub.active` costumam incluir os PE.
        // Quando confirmado pelos relatórios individuais S-21 (ou override local), separamos horas/estudos dos PE
        // da Congregação S-1 mantendo o total de publicadores (Betel inclui PE no total de publicadores, não nas horas/estudos).
        if (existing.spec.count == 0 &&
            existing.spec.hours == 0 &&
            specCount > 0) {
          final regTotalMin = existing.reg.minutes > 0
              ? existing.reg.minutes
              : (existing.reg.hours * 60).round();
          final regTotalHours = existing.reg.hours > 0
              ? existing.reg.hours
              : regTotalMin / 60.0;
          final reconciledFullSpec =
              existing.reg.count >= specCount &&
              regTotalMin + 30 >= specMin &&
              existing.reg.studies >= specStudies &&
              (indRegCount == 0 || existing.reg.count > indRegCount);
          final deductCount = reconciledFullSpec
              ? specCount
              : overrideDeductCount;
          final deductMin = reconciledFullSpec ? specMin : overrideDeductMin;
          final deductStudies = reconciledFullSpec
              ? specStudies
              : overrideDeductStudies;

          var nextReg = existing.reg;
          if (deductCount > 0 && existing.reg.count > 0) {
            nextReg = HourglassMonthlyTierStat(
              active: math.max(0, existing.reg.active - deductCount),
              count: math.max(0, existing.reg.count - deductCount),
              hours: math.max(0.0, regTotalHours - deductMin / 60.0),
              minutes: math.max(0, regTotalMin - deductMin),
              lateReports: existing.reg.lateReports,
              studies: math.max(0, existing.reg.studies - deductStudies),
              raw: existing.reg.raw,
            );
          }
          final origReportedTotal =
              existing.pub.count + existing.aux.count + existing.reg.count;
          final specInActive =
              reconciledFullSpec ||
              (deductCount > 0 &&
                  existing.pub.active >= origReportedTotal &&
                  existing.pub.active >= currentCongActive + specCount);

          map[mk] = HourglassMonthlyTotal(
            month: existing.month,
            pub: existing.pub,
            aux: existing.aux,
            reg: nextReg,
            spec: HourglassMonthlyTierStat(
              active: specCount,
              count: specCount,
              minutes: specMin,
              hours: specMin / 60.0,
              studies: specStudies,
            ),
            rosterIncludesSpec: specInActive,
            raw: existing.raw,
          );
        }
        return;
      }

      var pubCount = 0;
      var pubStudies = 0;
      var auxCount = 0;
      var auxMin = 0;
      var auxStudies = 0;
      var regCount = 0;
      var regMin = 0;
      var regStudies = 0;

      for (final r in list) {
        if (isSpecialReport(r)) continue;
        final pLower = (r.pioneer ?? '').toLowerCase();
        final pObj = pubMap[r.userId];
        if (pLower.contains('regular') ||
            (pLower.isEmpty && pObj?.isRegularPioneer == true)) {
          regCount++;
          regMin += r.minutes;
          regStudies += r.studies ?? 0;
        } else if (pLower.contains('aux') ||
            (pLower.isEmpty && pObj?.isContinuousAuxPioneer == true)) {
          auxCount++;
          auxMin += r.minutes;
          auxStudies += r.studies ?? 0;
        } else {
          pubCount++;
          pubStudies += r.studies ?? 0;
        }
      }
      map[mk] = HourglassMonthlyTotal(
        month: mk,
        pub: HourglassMonthlyTierStat(
          active: currentCongActive,
          count: pubCount,
          studies: pubStudies,
        ),
        aux: HourglassMonthlyTierStat(
          count: auxCount,
          minutes: auxMin,
          hours: auxMin / 60.0,
          studies: auxStudies,
        ),
        reg: HourglassMonthlyTierStat(
          count: regCount,
          minutes: regMin,
          hours: regMin / 60.0,
          studies: regStudies,
        ),
        spec: HourglassMonthlyTierStat(
          active: specCount,
          count: specCount,
          minutes: specMin,
          hours: specMin / 60.0,
          studies: specStudies,
        ),
      );
    });
    final sorted = map.values.toList()
      ..sort((a, b) => a.month.compareTo(b.month));
    return sorted;
  }

  static String _formatSpanLabel(List<String> sortedMonths) {
    if (sortedMonths.isEmpty) return 'Sem meses';
    String fmtYm(String ym) {
      final p = ym.split('-');
      if (p.length == 2) return '${p[1]}/${p[0]}';
      return ym;
    }

    if (sortedMonths.length == 1) {
      return '${fmtYm(sortedMonths.first)} (1m)';
    }
    return '${fmtYm(sortedMonths.first)}–${fmtYm(sortedMonths.last)} (${sortedMonths.length}m)';
  }

  HourglassServiceYearComparison _computeComparisonBetween({
    required int currentLabelYear,
    required int previousLabelYear,
    required bool isSameCalendarSpan,
    required List<HourglassMonthlyTotal> curTotals,
    required List<HourglassMonthlyTotal> prevTotals,
    required List<HourglassAttendanceRow> curAtt,
    required List<HourglassAttendanceRow> prevAtt,
    required Map<String, int> activeByMonth,
    required Map<String, int> grandActiveByMonth,
    String? customCurrentSpanLabel,
    String? customPreviousSpanLabel,
  }) {
    double avg(Iterable<double> vals) {
      final list = vals.toList();
      if (list.isEmpty) return 0.0;
      return list.reduce((a, b) => a + b) / list.length;
    }

    int sumInt(Iterable<int> vals) => vals.fold<int>(0, (s, v) => s + v);
    double sumDouble(Iterable<double> vals) =>
        vals.fold<double>(0.0, (s, v) => s + v);

    final curReportedSum = sumInt(
      curTotals.map((m) => m.congregationReportedCount),
    );
    final prevReportedSum = sumInt(
      prevTotals.map((m) => m.congregationReportedCount),
    );
    final curActiveSum = sumInt(curTotals.map((m) => m.rosterActiveCount));
    final prevActiveSum = sumInt(prevTotals.map((m) => m.rosterActiveCount));
    final curStudiesSum = sumInt(curTotals.map((m) => m.congregationStudies));
    final prevStudiesSum = sumInt(prevTotals.map((m) => m.congregationStudies));
    final curPioSum = sumInt(curTotals.map((m) => m.aux.count + m.reg.count));
    final prevPioSum = sumInt(prevTotals.map((m) => m.aux.count + m.reg.count));
    final curRegCountSum = sumInt(curTotals.map((m) => m.reg.count));
    final prevRegCountSum = sumInt(prevTotals.map((m) => m.reg.count));
    final curRegHoursSum = sumDouble(curTotals.map((m) => m.reg.hours));
    final prevRegHoursSum = sumDouble(prevTotals.map((m) => m.reg.hours));
    final curAuxCountSum = sumInt(curTotals.map((m) => m.aux.count));
    final prevAuxCountSum = sumInt(prevTotals.map((m) => m.aux.count));
    final curAuxHoursSum = sumDouble(curTotals.map((m) => m.aux.hours));
    final prevAuxHoursSum = sumDouble(prevTotals.map((m) => m.aux.hours));
    final curLateSum = sumInt(curTotals.map((m) => m.totalLateReports));
    final prevLateSum = sumInt(prevTotals.map((m) => m.totalLateReports));

    final avgActivePubsCur = avg(
      curTotals.map((m) => m.congregationReportedCount.toDouble()),
    );
    final avgActivePubsPrev = avg(
      prevTotals.map((m) => m.congregationReportedCount.toDouble()),
    );
    final avgRosterCur = avg(
      curTotals.map((m) => m.congregationActiveCount.toDouble()),
    );
    final avgRosterPrev = avg(
      prevTotals.map((m) => m.congregationActiveCount.toDouble()),
    );
    final avgGrandCur = avg(
      curTotals.map((m) => m.grandRosterActiveCount.toDouble()),
    );
    final avgGrandPrev = avg(
      prevTotals.map((m) => m.grandRosterActiveCount.toDouble()),
    );

    double attendanceRatioAvg(
      List<HourglassAttendanceRow> attRows,
      double fallbackBase,
      double Function(HourglassAttendanceRow) selector,
    ) {
      final ratios = <double>[];
      for (final a in attRows) {
        final v = selector(a);
        if (v <= 0) continue;
        final base =
            (grandActiveByMonth[a.month] ??
            activeByMonth[a.month] ??
            fallbackBase.round());
        if (base > 0) {
          ratios.add((v / base) * 100.0);
        }
      }
      return avg(ratios);
    }

    final fallbackCurBase = avgGrandCur > 0
        ? avgGrandCur
        : (avgRosterCur > 0 ? avgRosterCur : avgActivePubsCur);
    final fallbackPrevBase = avgGrandPrev > 0
        ? avgGrandPrev
        : (avgRosterPrev > 0 ? avgRosterPrev : avgActivePubsPrev);

    final curMonthKeys = <String>{
      for (final t in curTotals) t.month,
      for (final a in curAtt) a.month,
    }.toList()..sort();
    final prevMonthKeys = <String>{
      for (final t in prevTotals) t.month,
      for (final a in prevAtt) a.month,
    }.toList()..sort();

    return HourglassServiceYearComparison(
      currentServiceYear: currentLabelYear,
      previousServiceYear: previousLabelYear,
      comparedMonthsCount: math.max(curTotals.length, curAtt.length),
      currentMonthsCount: curTotals.length,
      previousMonthsCount: prevTotals.length,
      isSameCalendarSpan: isSameCalendarSpan,
      currentPeriodSpanLabel:
          customCurrentSpanLabel ?? _formatSpanLabel(curMonthKeys),
      previousPeriodSpanLabel:
          customPreviousSpanLabel ?? _formatSpanLabel(prevMonthKeys),
      avgActivePubsCurrent: avgActivePubsCur,
      avgActivePubsPrevious: avgActivePubsPrev,
      avgRosterActiveCurrent: avgRosterCur,
      avgRosterActivePrevious: avgRosterPrev,
      avgGrandActiveCurrent: avgGrandCur,
      avgGrandActivePrevious: avgGrandPrev,
      avgHoursCurrent: avg(curTotals.map((m) => m.congregationHours)),
      avgHoursPrevious: avg(prevTotals.map((m) => m.congregationHours)),
      avgStudiesCurrent: avg(
        curTotals.map((m) => m.congregationStudies.toDouble()),
      ),
      avgStudiesPrevious: avg(
        prevTotals.map((m) => m.congregationStudies.toDouble()),
      ),
      avgSpecialCountCurrent: avg(
        curTotals.map((m) => m.specialReportedCount.toDouble()),
      ),
      avgSpecialCountPrevious: avg(
        prevTotals.map((m) => m.specialReportedCount.toDouble()),
      ),
      avgSpecialHoursCurrent: avg(curTotals.map((m) => m.specialHours)),
      avgSpecialHoursPrevious: avg(prevTotals.map((m) => m.specialHours)),
      avgSpecialStudiesCurrent: avg(
        curTotals.map((m) => m.specialStudies.toDouble()),
      ),
      avgSpecialStudiesPrevious: avg(
        prevTotals.map((m) => m.specialStudies.toDouble()),
      ),
      avgMwAttendanceCurrent: avg(curAtt.map((a) => a.mwAvg)),
      avgMwAttendancePrevious: avg(prevAtt.map((a) => a.mwAvg)),
      avgWeAttendanceCurrent: avg(curAtt.map((a) => a.weAvg)),
      avgWeAttendancePrevious: avg(prevAtt.map((a) => a.weAvg)),
      avgStudiesPerPubCurrent: curReportedSum > 0
          ? curStudiesSum / curReportedSum
          : 0.0,
      avgStudiesPerPubPrevious: prevReportedSum > 0
          ? prevStudiesSum / prevReportedSum
          : 0.0,
      participationRateCurrent: curActiveSum > 0
          ? (curReportedSum / curActiveSum).clamp(0.0, 1.0)
          : 0.0,
      participationRatePrevious: prevActiveSum > 0
          ? (prevReportedSum / prevActiveSum).clamp(0.0, 1.0)
          : 0.0,
      pioneerShareRateCurrent: curReportedSum > 0
          ? (curPioSum / curReportedSum).clamp(0.0, 1.0)
          : 0.0,
      pioneerShareRatePrevious: prevReportedSum > 0
          ? (prevPioSum / prevReportedSum).clamp(0.0, 1.0)
          : 0.0,
      hoursPerRegPioneerCurrent: curRegCountSum > 0
          ? curRegHoursSum / curRegCountSum
          : 0.0,
      hoursPerRegPioneerPrevious: prevRegCountSum > 0
          ? prevRegHoursSum / prevRegCountSum
          : 0.0,
      hoursPerAuxPioneerCurrent: curAuxCountSum > 0
          ? curAuxHoursSum / curAuxCountSum
          : 0.0,
      hoursPerAuxPioneerPrevious: prevAuxCountSum > 0
          ? prevAuxHoursSum / prevAuxCountSum
          : 0.0,
      mwAttendancePctOfPubsCurrent: attendanceRatioAvg(
        curAtt,
        fallbackCurBase,
        (a) => a.mwAvg,
      ),
      mwAttendancePctOfPubsPrevious: attendanceRatioAvg(
        prevAtt,
        fallbackPrevBase,
        (a) => a.mwAvg,
      ),
      weAttendancePctOfPubsCurrent: attendanceRatioAvg(
        curAtt,
        fallbackCurBase,
        (a) => a.weAvg,
      ),
      weAttendancePctOfPubsPrevious: attendanceRatioAvg(
        prevAtt,
        fallbackPrevBase,
        (a) => a.weAvg,
      ),
      lateReportsAvgCurrent: curTotals.isNotEmpty
          ? curLateSum / curTotals.length
          : 0.0,
      lateReportsAvgPrevious: prevTotals.isNotEmpty
          ? prevLateSum / prevTotals.length
          : 0.0,
      onTimeRateCurrent: curReportedSum > 0
          ? ((curReportedSum - curLateSum) / curReportedSum).clamp(0.0, 1.0)
          : 1.0,
      onTimeRatePrevious: prevReportedSum > 0
          ? ((prevReportedSum - prevLateSum) / prevReportedSum).clamp(0.0, 1.0)
          : 1.0,
    );
  }

  static int? _monthNumberOfKey(String ym) {
    final parts = ym.split('-');
    if (parts.length != 2) return null;
    return int.tryParse(parts[1]);
  }

  static int? _serviceYearOfKey(String ym) {
    final parts = ym.split('-');
    if (parts.length != 2) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (y == null || m == null) return null;
    return m >= 9 ? y + 1 : y;
  }

  /// Compara desempenho de campo e assistência entre o Ano de Serviço atual e o anterior
  /// (com alinhamento sazonal dos mesmos meses e normalização por publicador).
  HourglassServiceYearComparison? buildServiceYearComparison(
    int currentServiceYear, {
    bool alignCalendarMonths = true,
  }) {
    final prevSy = currentServiceYear - 1;
    final nonZeroTotals = effectiveMonthlyTotals;
    final curTotals = nonZeroTotals
        .where((m) => m.serviceYear == currentServiceYear)
        .toList();
    var prevTotals = nonZeroTotals
        .where((m) => m.serviceYear == prevSy)
        .toList();

    final validAtt = primaryAttendanceRows;
    final curAtt = validAtt
        .where((a) => _serviceYearOfKey(a.month) == currentServiceYear)
        .toList();
    var prevAtt = validAtt
        .where((a) => _serviceYearOfKey(a.month) == prevSy)
        .toList();

    if (curTotals.isEmpty && curAtt.isEmpty) return null;

    var sameSpan = false;
    if (alignCalendarMonths && curTotals.isNotEmpty && curTotals.length < 12) {
      final curMonthNums = {
        for (final t in curTotals)
          if (_monthNumberOfKey(t.month) != null) _monthNumberOfKey(t.month)!,
      };
      final alignedPrevTotals = prevTotals
          .where((t) => curMonthNums.contains(_monthNumberOfKey(t.month)))
          .toList();
      if (alignedPrevTotals.isNotEmpty) {
        prevTotals = alignedPrevTotals;
        sameSpan = true;
      }
      if (curAtt.isNotEmpty) {
        final curAttMonths = {
          for (final a in curAtt)
            if (_monthNumberOfKey(a.month) != null) _monthNumberOfKey(a.month)!,
        };
        final alignedPrevAtt = prevAtt
            .where((a) => curAttMonths.contains(_monthNumberOfKey(a.month)))
            .toList();
        if (alignedPrevAtt.isNotEmpty) {
          prevAtt = alignedPrevAtt;
        }
      }
    }

    final activeByMonth = <String, int>{
      for (final m in nonZeroTotals)
        if (m.rosterActiveCount > 0) m.month: m.rosterActiveCount,
    };
    final grandActiveByMonth = <String, int>{
      for (final m in nonZeroTotals)
        if (m.grandRosterActiveCount > 0) m.month: m.grandRosterActiveCount,
    };

    return _computeComparisonBetween(
      currentLabelYear: currentServiceYear,
      previousLabelYear: prevSy,
      isSameCalendarSpan: sameSpan,
      curTotals: curTotals,
      prevTotals: prevTotals,
      curAtt: curAtt,
      prevAtt: prevAtt,
      activeByMonth: activeByMonth,
      grandActiveByMonth: grandActiveByMonth,
    );
  }

  /// Compara um intervalo explícito `[startMonthKey, endMonthKey]` contra os N meses anteriores
  /// (ou usa os últimos `monthsWindow` meses caso o intervalo não seja informado).
  HourglassServiceYearComparison? buildWindowComparison({
    int monthsWindow = 6,
    String? startMonthKey,
    String? endMonthKey,
  }) {
    final totals = effectiveMonthlyTotals;
    final validAtt = primaryAttendanceRows;
    if (totals.isEmpty && validAtt.isEmpty) return null;

    var allMonths = availableMonthKeys;
    if (allMonths.isEmpty) return null;

    var effEnd = (endMonthKey != null && endMonthKey.trim().isNotEmpty)
        ? endMonthKey.trim()
        : allMonths.last;
    late String effStart;
    if (startMonthKey != null && startMonthKey.trim().isNotEmpty) {
      effStart = startMonthKey.trim();
    } else {
      final idxEnd = allMonths.lastIndexWhere((m) => m.compareTo(effEnd) <= 0);
      final takeStartIdx = idxEnd >= 0
          ? math.max(0, idxEnd - monthsWindow + 1)
          : math.max(0, allMonths.length - monthsWindow);
      effStart = allMonths[takeStartIdx];
    }
    if (effStart.compareTo(effEnd) > 0) {
      final tmp = effStart;
      effStart = effEnd;
      effEnd = tmp;
    }

    final startDt = _parseMonthStart(effStart);
    final endDt = _parseMonthStart(effEnd);
    final curTotals = totals
        .where(
          (m) =>
              m.month.compareTo(effStart) >= 0 &&
              m.month.compareTo(effEnd) <= 0,
        )
        .toList();
    final curAtt = validAtt
        .where(
          (a) =>
              a.month.compareTo(effStart) >= 0 &&
              a.month.compareTo(effEnd) <= 0,
        )
        .toList();

    final spanLen =
        (startDt != null && endDt != null && !endDt.isBefore(startDt))
        ? ((endDt.year - startDt.year) * 12 + (endDt.month - startDt.month) + 1)
        : math.max(curTotals.length, monthsWindow);
    final prevEndDt = startDt != null
        ? DateTime(startDt.year, startDt.month - 1, 1)
        : null;
    final prevStartDt = prevEndDt != null
        ? DateTime(prevEndDt.year, prevEndDt.month - (spanLen - 1), 1)
        : null;
    final prevStartKey = prevStartDt != null
        ? '${prevStartDt.year}-${prevStartDt.month.toString().padLeft(2, '0')}'
        : null;
    final prevEndKey = prevEndDt != null
        ? '${prevEndDt.year}-${prevEndDt.month.toString().padLeft(2, '0')}'
        : null;

    var prevTotals = (prevStartKey != null && prevEndKey != null)
        ? totals
              .where(
                (m) =>
                    m.month.compareTo(prevStartKey) >= 0 &&
                    m.month.compareTo(prevEndKey) <= 0,
              )
              .toList()
        : const <HourglassMonthlyTotal>[];
    if (prevTotals.isEmpty) {
      final beforeTotals = totals
          .where((m) => m.month.compareTo(effStart) < 0)
          .toList();
      if (beforeTotals.isNotEmpty) {
        final takeN = math.min(spanLen, beforeTotals.length);
        prevTotals = beforeTotals.sublist(beforeTotals.length - takeN);
      }
    }

    var prevAtt = (prevStartKey != null && prevEndKey != null)
        ? validAtt
              .where(
                (a) =>
                    a.month.compareTo(prevStartKey) >= 0 &&
                    a.month.compareTo(prevEndKey) <= 0,
              )
              .toList()
        : const <HourglassAttendanceRow>[];
    if (prevAtt.isEmpty && prevTotals.isNotEmpty) {
      final pStart = prevTotals.first.month;
      final pEnd = prevTotals.last.month;
      prevAtt = validAtt
          .where(
            (a) =>
                a.month.compareTo(pStart) >= 0 && a.month.compareTo(pEnd) <= 0,
          )
          .toList();
    }
    if (prevAtt.isEmpty) {
      final beforeAtt = validAtt
          .where((a) => a.month.compareTo(effStart) < 0)
          .toList();
      if (beforeAtt.isNotEmpty) {
        final takeN = math.min(spanLen, beforeAtt.length);
        prevAtt = beforeAtt.sublist(beforeAtt.length - takeN);
      }
    }

    final activeByMonth = <String, int>{
      for (final m in totals)
        if (m.rosterActiveCount > 0) m.month: m.rosterActiveCount,
    };
    final grandActiveByMonth = <String, int>{
      for (final m in totals)
        if (m.grandRosterActiveCount > 0) m.month: m.grandRosterActiveCount,
    };

    final curLabel = curTotals.isNotEmpty
        ? (curTotals.last.serviceYear ?? DateTime.now().year)
        : DateTime.now().year;
    final prevLabel = prevTotals.isNotEmpty
        ? (prevTotals.last.serviceYear ?? curLabel - 1)
        : curLabel - 1;

    return _computeComparisonBetween(
      currentLabelYear: curLabel,
      previousLabelYear: prevLabel,
      isSameCalendarSpan: false,
      curTotals: curTotals,
      prevTotals: prevTotals,
      curAtt: curAtt,
      prevAtt: prevAtt,
      activeByMonth: activeByMonth,
      grandActiveByMonth: grandActiveByMonth,
    );
  }

  static DateTime? _parseMonthStart(String ym) {
    final parts = ym.trim().split('-');
    if (parts.length != 2) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (y == null || m == null || m < 1 || m > 12) return null;
    return DateTime(y, m, 1);
  }

  /// Calcula estatísticas multi-janela dos territórios (3m/6m/12m, em progresso, não trabalhados e intervalo médio).
  HourglassTerritoryPeriodStats buildTerritoryPeriodStats({DateTime? now}) {
    final refNow = now ?? DateTime.now();
    final today = DateTime(refNow.year, refNow.month, refNow.day);
    final allHealth = buildTerritoryHealthList(now: refNow);
    final activeHealth = allHealth.where((h) => !h.territory.disabled).toList();
    final recsByTid = <int, List<HourglassTerritoryRecord>>{};
    for (final r in territoryRecords) {
      recsByTid.putIfAbsent(r.territoryId, () => []).add(r);
    }

    int completedWithin(HourglassTerritoryHealth h, int days) =>
        h.daysSinceLastWorked != null && h.daysSinceLastWorked! <= days ? 1 : 0;

    int? activeCheckoutDays(HourglassTerritoryHealth h) {
      final start = h.activeCheckout?.startDate;
      if (start == null) return null;
      return math.max(
        0,
        today.difference(DateTime(start.year, start.month, start.day)).inDays,
      );
    }

    HourglassRegionPeriodBreakdown summarizeSubset(
      String tagName,
      List<HourglassTerritoryHealth> subset,
    ) {
      var c3 = 0, c6 = 0, c12 = 0;
      var ipAll = 0, ip3 = 0, ip6 = 0;
      var uw6 = 0, uw12 = 0, uw24 = 0, never = 0;
      for (final h in subset) {
        c3 += completedWithin(h, 90);
        c6 += completedWithin(h, 180);
        c12 += completedWithin(h, 365);

        final openDays = activeCheckoutDays(h);
        if (h.activeCheckout != null) {
          ipAll++;
          if (openDays != null && openDays >= 90) ip3++;
          if (openDays != null && openDays >= 180) ip6++;
        }

        if (h.activeCheckout == null) {
          final d = h.daysSinceLastWorked;
          if (d == null) {
            never++;
            uw6++;
            uw12++;
            uw24++;
          } else {
            if (d > 180) uw6++;
            if (d > 365) uw12++;
            if (d > 730) uw24++;
          }
        }
      }
      return HourglassRegionPeriodBreakdown(
        tagName: tagName,
        totalActiveCards: subset.length,
        completed3m: c3,
        completed6m: c6,
        completed12m: c12,
        inProgressNow: ipAll,
        inProgressOver3m: ip3,
        inProgressOver6m: ip6,
        unworkedOver6m: uw6,
        unworkedOver12m: uw12,
        unworkedOver24m: uw24,
        neverWorked: never,
      );
    }

    final overall = summarizeSubset('Geral', activeHealth);
    final byRegion = <HourglassRegionPeriodBreakdown>[
      for (final tag in availableTerritoryTags)
        summarizeSubset(
          tag,
          activeHealth.where((h) => h.territory.hasTag(tag)).toList(),
        ),
    ];

    // Intervalo médio entre devolução e nova retirada + duração média de uso
    var intervalDaysSum = 0;
    var intervalCount = 0;
    var durationDaysSum = 0;
    var durationCount = 0;
    final cutoff12m = today.subtract(const Duration(days: 365));
    final uniqueHolders12m = <int>{};

    for (final h in activeHealth) {
      final recs =
          List<HourglassTerritoryRecord>.from(
            recsByTid[h.territory.id] ?? const [],
          )..sort((a, b) {
            final sa = a.startDate ?? DateTime(1900);
            final sb = b.startDate ?? DateTime(1900);
            return sa.compareTo(sb);
          });
      for (var i = 0; i < recs.length; i++) {
        final r = recs[i];
        final s = r.startDate;
        final e = r.endDate;
        if (s != null && !s.isBefore(cutoff12m) && r.userId > 0) {
          uniqueHolders12m.add(r.userId);
        } else if (e != null && !e.isBefore(cutoff12m) && r.userId > 0) {
          uniqueHolders12m.add(r.userId);
        }
        if (s != null && e != null && !e.isBefore(s)) {
          durationDaysSum += e.difference(s).inDays + 1;
          durationCount++;
        }
        if (i + 1 < recs.length && e != null) {
          final nextStart = recs[i + 1].startDate;
          if (nextStart != null && !nextStart.isBefore(e)) {
            intervalDaysSum += nextStart.difference(e).inDays;
            intervalCount++;
          }
        }
      }
    }

    final activePubsCount = publishers.where((p) => !p.isInactive).length;
    final assignedNow = activeHealth
        .where((h) => h.activeCheckout != null)
        .length;

    return HourglassTerritoryPeriodStats(
      totalCards: allHealth.length,
      activeCards: activeHealth.length,
      disabledCards: allHealth.length - activeHealth.length,
      assignedNowCount: assignedNow,
      unassignedCount: activeHealth.length - assignedNow,
      completed3mCount: overall.completed3m,
      completed6mCount: overall.completed6m,
      completed12mCount: overall.completed12m,
      inProgressAllCount: overall.inProgressNow,
      inProgressOver3mCount: overall.inProgressOver3m,
      inProgressOver6mCount: overall.inProgressOver6m,
      unworkedOver6mCount: overall.unworkedOver6m,
      unworkedOver12mCount: overall.unworkedOver12m,
      unworkedOver24mCount: overall.unworkedOver24m,
      neverWorkedCount: overall.neverWorked,
      avgCheckoutIntervalWeeks: intervalCount > 0
          ? (intervalDaysSum / intervalCount) / 7.0
          : (durationCount > 0
                ? (durationDaysSum / durationCount) / 7.0
                : null),
      avgCheckoutDurationDays: durationCount > 0
          ? durationDaysSum / durationCount
          : null,
      coverage6mRatio: activeHealth.isNotEmpty
          ? (overall.completed6m / activeHealth.length).clamp(0.0, 1.0)
          : 0.0,
      coverage12mRatio: activeHealth.isNotEmpty
          ? (overall.completed12m / activeHealth.length).clamp(0.0, 1.0)
          : 0.0,
      publisherTerritoryParticipationRatio: activePubsCount > 0
          ? (uniqueHolders12m.length / activePubsCount).clamp(0.0, 1.0)
          : 0.0,
      totalAddressesCount: territoryAddresses.length,
      totalDncCount: territoryAddresses.where((a) => a.dnc).length,
      byRegion: byRegion,
    );
  }

  /// Resume a saúde de cada Grupo de Serviço de Campo (`resolvedFsGroups`) para acompanhamento e visita do SC.
  List<HourglassGroupHealthSummary> buildGroupHealthSummaries() {
    String? latestYm;
    for (final r in reports) {
      if (latestYm == null || r.yearMonthKey.compareTo(latestYm) > 0) {
        latestYm = r.yearMonthKey;
      }
    }
    final latestByUser = <int, HourglassReport>{};
    if (latestYm != null) {
      for (final r in reports) {
        if (r.yearMonthKey == latestYm) {
          latestByUser[r.userId] = r;
        }
      }
    }

    final groups = resolvedFsGroups;
    final out = <HourglassGroupHealthSummary>[];
    for (final g in groups) {
      final members = membersOfGroup(g);
      final active = members.where((p) => !p.isInactive).toList();
      final inactiveCount = members.length - active.length;
      final regPios = active.where((p) => p.isRegularPioneer).length;
      final specPios = active.where((p) => p.isSpecialPioneer).length;
      final nativeCount = active.where((p) => p.isNativeTicuna).length;
      final baptized = active.where((p) => p.isBaptized).length;
      final unbaptized = active.length - baptized;

      var repCount = 0;
      var studiesSum = 0;
      for (final m in active) {
        final rep = latestByUser[m.id];
        if (rep != null) {
          repCount++;
          studiesSum += rep.studies ?? 0;
        }
      }

      out.add(
        HourglassGroupHealthSummary(
          group: g,
          overseerName: g.overseerId != null
              ? resolvePersonName(g.overseerId!)
              : '—',
          assistantName: g.assistantId != null
              ? resolvePersonName(g.assistantId!)
              : '—',
          totalMembers: members.length,
          activeMembers: active.length,
          inactiveMembers: inactiveCount,
          regularPioneersCount: regPios,
          specialPioneersCount: specPios,
          nativeMembersCount: nativeCount,
          baptizedCount: baptized,
          unbaptizedCount: unbaptized,
          latestMonthKey: latestYm,
          latestReportedCount: repCount,
          latestStudiesTotal: studiesSum,
          latestReportingRate: active.isNotEmpty
              ? (repCount / active.length).clamp(0.0, 1.0)
              : 0.0,
          latestStudiesPerMember: active.isNotEmpty
              ? studiesSum / active.length
              : 0.0,
        ),
      );
    }
    return out;
  }

  /// Gera dossiê completo de dados para a Visita do Superintendente de Circuito (SC),
  /// com suporte a período personalizado (`startMonthKey`..`endMonthKey`), distinção entre
  /// congregação e pioneiros especiais, marcação de nativos (Ticunas) e assistência por canal.
  HourglassCircuitOverseerSummary buildCircuitOverseerSummary({
    int monthsWindow = 6,
    String? startMonthKey,
    String? endMonthKey,
    DateTime? startDate,
    DateTime? endDate,
    DateTime? now,
  }) {
    final refNow = now ?? DateTime.now();
    final totals = effectiveMonthlyTotals;
    final validAtt = primaryAttendanceRows;
    final allMonths = availableMonthKeys;

    String? dateToYm(DateTime? d) =>
        d == null ? null : '${d.year}-${d.month.toString().padLeft(2, '0')}';

    var normStartDt = startDate != null
        ? DateTime(startDate.year, startDate.month, startDate.day)
        : null;
    var normEndDt = endDate != null
        ? DateTime(endDate.year, endDate.month, endDate.day)
        : null;
    if (normStartDt != null &&
        normEndDt != null &&
        normStartDt.isAfter(normEndDt)) {
      final tmp = normStartDt;
      normStartDt = normEndDt;
      normEndDt = tmp;
    }

    String? effEnd = (endMonthKey != null && endMonthKey.trim().isNotEmpty)
        ? endMonthKey.trim()
        : (dateToYm(normEndDt) ??
              (allMonths.isNotEmpty ? allMonths.last : null));
    String? effStart =
        (startMonthKey != null && startMonthKey.trim().isNotEmpty)
        ? startMonthKey.trim()
        : dateToYm(normStartDt);

    if (effStart == null && effEnd != null && allMonths.isNotEmpty) {
      final endAnchor = effEnd;
      final idxEnd = allMonths.lastIndexWhere(
        (m) => m.compareTo(endAnchor) <= 0,
      );
      final takeStartIdx = idxEnd >= 0
          ? math.max(0, idxEnd - monthsWindow + 1)
          : math.max(0, allMonths.length - monthsWindow);
      effStart = allMonths[takeStartIdx];
    }
    if (effStart != null && effEnd != null && effStart.compareTo(effEnd) > 0) {
      final tmp = effStart;
      effStart = effEnd;
      effEnd = tmp;
    }

    final recentTotals = (effStart != null && effEnd != null)
        ? totals
              .where(
                (m) =>
                    m.month.compareTo(effStart!) >= 0 &&
                    m.month.compareTo(effEnd!) <= 0,
              )
              .toList()
        : (totals.length > monthsWindow
              ? totals.sublist(totals.length - monthsWindow)
              : totals);
    final recentAtt = (effStart != null && effEnd != null)
        ? validAtt
              .where(
                (a) =>
                    a.month.compareTo(effStart!) >= 0 &&
                    a.month.compareTo(effEnd!) <= 0,
              )
              .toList()
        : (validAtt.length > monthsWindow
              ? validAtt.sublist(validAtt.length - monthsWindow)
              : validAtt);

    final activePubs = publishers.where((p) => !p.isInactive).toList();
    final inactivePubs = publishers.where((p) => p.isInactive).toList();
    final baptizedCount = activePubs.where((p) => p.isBaptized).length;
    final unbaptizedCount = activePubs.length - baptizedCount;
    final nativeActive = activePubs.where((p) => p.isNativeTicuna).toList();
    final nativeBaptizedCount = nativeActive.where((p) => p.isBaptized).length;
    final nativeUnbaptizedCount = nativeActive.length - nativeBaptizedCount;
    final elders = activePubs.where((p) => p.isElder).length;
    final ms = activePubs.where((p) => p.isMs).length;
    final regPios = activePubs.where((p) => p.isRegularPioneer).length;
    final specPios = activePubs.where((p) => p.isSpecialPioneer).length;
    final auxPios = activePubs.where((p) => p.isContinuousAuxPioneer).length;
    final congActiveCount = activePubs.length - specPios;

    String? latestYm;
    int? latestY;
    int? latestM;
    for (final r in reports) {
      if (effStart != null && effEnd != null) {
        if (r.yearMonthKey.compareTo(effStart) < 0 ||
            r.yearMonthKey.compareTo(effEnd) > 0) {
          continue;
        }
      }
      if (latestY == null ||
          (r.year * 100 + r.month) > (latestY * 100 + latestM!)) {
        latestY = r.year;
        latestM = r.month;
        latestYm = r.yearMonthKey;
      }
    }
    if (latestYm == null && recentTotals.isNotEmpty) {
      latestYm = recentTotals.last.month;
    }

    var pctWithStudy = 0.0;
    var missingLatest = const <HourglassPublisher>[];
    if (latestY != null && latestM != null) {
      final latestReps = reports
          .where((r) => r.year == latestY && r.month == latestM)
          .toList();
      if (latestReps.isNotEmpty) {
        final withStudy = latestReps.where((r) => (r.studies ?? 0) > 0).length;
        pctWithStudy = withStudy / latestReps.length;
      }
      missingLatest = missingReportsForMonth(latestY, latestM);
    }

    final availSy = serviceYearsAvailable;
    final currentSy = availSy.isNotEmpty
        ? availSy.first
        : (refNow.month >= 9 ? refNow.year + 1 : refNow.year);

    final startDt =
        normStartDt ??
        (effStart != null
            ? _parseMonthStart(effStart)
            : DateTime(refNow.year, refNow.month - monthsWindow + 1, 1));
    final endStartDt = effEnd != null
        ? _parseMonthStart(effEnd)
        : (normEndDt != null
              ? DateTime(normEndDt.year, normEndDt.month, 1)
              : DateTime(refNow.year, refNow.month, 1));
    final endDt =
        normEndDt ??
        (endStartDt != null
            ? DateTime(endStartDt.year, endStartDt.month + 1, 0)
            : refNow);

    final activeTerritories = territories.where((t) => !t.disabled).toList();
    final recsByTid = <int, List<HourglassTerritoryRecord>>{};
    for (final r in territoryRecords) {
      recsByTid.putIfAbsent(r.territoryId, () => []).add(r);
    }
    var unworkedInPeriod = 0;
    if (startDt != null) {
      for (final t in activeTerritories) {
        final recs = recsByTid[t.id] ?? const <HourglassTerritoryRecord>[];
        final workedInPeriod = recs.any((r) {
          final d = r.endDate ?? r.startDate;
          if (d == null) return false;
          final day = DateTime(d.year, d.month, d.day);
          return !day.isBefore(startDt) && !day.isAfter(endDt);
        });
        if (!workedInPeriod) unworkedInPeriod++;
      }
    }
    final unworkedPct = activeTerritories.isNotEmpty
        ? unworkedInPeriod / activeTerritories.length
        : 0.0;

    final spanKeys = <String>{?effStart, ?effEnd}.toList()..sort();
    final effMonthsCount = (startDt != null && endStartDt != null)
        ? math.max(
            1,
            (endStartDt.year - startDt.year) * 12 +
                (endStartDt.month - startDt.month) +
                1,
          )
        : monthsWindow;
    String dmy(DateTime d) =>
        '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
    final periodLabel = (normStartDt != null && normEndDt != null)
        ? '${dmy(normStartDt)} a ${dmy(normEndDt)} (${effMonthsCount}m)'
        : ((effStart != null && effEnd != null)
              ? '${effStart.split('-').reversed.join('/')} a ${effEnd.split('-').reversed.join('/')} (${effMonthsCount}m)'
              : (spanKeys.isEmpty
                    ? 'Últimos $monthsWindow meses'
                    : _formatSpanLabel(spanKeys)));

    final baseByMonth = {
      for (final m in totals)
        if (m.grandRosterActiveCount > 0) m.month: m.grandRosterActiveCount,
    };
    final periodBaseList = <int>[
      for (final a in recentAtt) baseByMonth[a.month] ?? activePubs.length,
    ];
    final avgPeriodBaseTotal = periodBaseList.isNotEmpty
        ? periodBaseList.fold<int>(0, (s, v) => s + v) / periodBaseList.length
        : (recentTotals.isNotEmpty
              ? recentTotals.fold<int>(
                      0,
                      (s, m) => s + m.grandRosterActiveCount,
                    ) /
                    recentTotals.length
              : activePubs.length.toDouble());

    return HourglassCircuitOverseerSummary(
      monthsWindow: effMonthsCount,
      periodLabel: periodLabel,
      startMonthKey: effStart,
      endMonthKey: effEnd,
      startDate: normStartDt,
      endDate: normEndDt,
      generatedAt: refNow,
      totalRosterCount: publishers.length,
      activePublishersCount: activePubs.length,
      congregationActivePublishersCount: congActiveCount,
      inactivePublishersCount: inactivePubs.length,
      baptizedCount: baptizedCount,
      unbaptizedCount: unbaptizedCount,
      nativeTotalCount: nativeActive.length,
      nativeBaptizedCount: nativeBaptizedCount,
      nativeUnbaptizedCount: nativeUnbaptizedCount,
      eldersCount: elders,
      msCount: ms,
      regularPioneersCount: regPios,
      specialPioneersCount: specPios,
      continuousAuxCount: auxPios,
      latestMonthKey: latestYm,
      pctPublishersWithStudyLatest: pctWithStudy,
      unworkedTerritoriesInPeriodCount: unworkedInPeriod,
      unworkedTerritoriesInPeriodPct: unworkedPct,
      missingLatestMonthPubs: missingLatest,
      inactivePublishersList: inactivePubs,
      windowComparison: buildWindowComparison(
        monthsWindow: monthsWindow,
        startMonthKey: effStart,
        endMonthKey: effEnd,
      ),
      serviceYearComparison: buildServiceYearComparison(currentSy),
      recentTotals: recentTotals.reversed.toList(),
      recentAttendance: recentAtt.reversed.toList(),
      pioneerPacing: buildPioneerPacing(
        currentSy,
        currentYear: refNow.year,
        currentMonth: refNow.month,
      ),
      groupSummaries: buildGroupHealthSummaries(),
      territoryStats: buildTerritoryPeriodStats(now: refNow),
      cityAddressStats: buildCityAddressCensusStats(
        startMonthKey: effStart,
        endMonthKey: effEnd,
        startDate: normStartDt,
        endDate: normEndDt,
        now: refNow,
      ),
      regionClosingSummaries: buildRegionCoverageSummaries(now: refNow),
      alerts: buildFieldPastoralAlerts(now: refNow),
      publisherTagGroups: buildPublisherTagGroups(),
      avgPeriodRosterTotal: avgPeriodBaseTotal,
    );
  }

  /// Identifica se o território faz parte da região urbana `Cidade`.
  static bool isCityTerritory(HourglassTerritory t) {
    if (t.hasTag('Cidade')) return true;
    final locLower = t.locality.trim().toLowerCase();
    return t.tags.isEmpty && locLower.contains('cidade');
  }

  /// Contabilidade e evolução mensal dos endereços da Cidade (censo & busca diretamente nos cartões).
  HourglassCityCensusStats buildCityAddressCensusStats({
    String? startMonthKey,
    String? endMonthKey,
    DateTime? startDate,
    DateTime? endDate,
    DateTime? now,
  }) {
    final refNow = now ?? DateTime.now();
    final curYm = '${refNow.year}-${refNow.month.toString().padLeft(2, '0')}';
    final normStart = startDate != null
        ? DateTime(startDate.year, startDate.month, startDate.day)
        : null;
    final normEnd = endDate != null
        ? DateTime(endDate.year, endDate.month, endDate.day)
        : null;

    final terrById = <int, HourglassTerritory>{
      for (final t in territories) t.id: t,
    };
    final activeCityTerrs = territories
        .where((t) => !t.disabled && isCityTerritory(t))
        .toList();

    bool isInSelectedPeriod(HourglassTerritoryAddress a) {
      final dt = a.addedAt;
      final ym = a.addedMonthKey;
      if (ym == null && dt == null) return false;
      if (normStart != null && normEnd != null && dt != null) {
        final d = DateTime(dt.year, dt.month, dt.day);
        return !d.isBefore(normStart) && !d.isAfter(normEnd);
      }
      if (ym != null && startMonthKey != null && endMonthKey != null) {
        return ym.compareTo(startMonthKey) >= 0 &&
            ym.compareTo(endMonthKey) <= 0;
      }
      return false;
    }

    var cityTot = 0;
    var cityAct = 0;
    var cityDnc = 0;
    var cityGeo = 0;
    var cityUndated = 0;
    var cityNewPeriod = 0;
    var cityNewCur = 0;

    var otherTot = 0;
    var otherNewPeriod = 0;
    var congNewPeriod = 0;
    var congNewCur = 0;

    final cityByMonth = <String, int>{};
    final otherByMonth = <String, int>{};
    final cityNewByTid = <int, int>{};
    final cityTotByTid = <int, int>{};
    final cityDncByTid = <int, int>{};

    for (final a in territoryAddresses) {
      final t = terrById[a.territoryId];
      if (t != null && t.disabled) continue;
      final inCity = t != null && isCityTerritory(t);
      final ym = a.addedMonthKey;
      final inPeriod = isInSelectedPeriod(a);
      final inCur = ym == curYm;

      if (inPeriod) congNewPeriod++;
      if (inCur) congNewCur++;

      if (inCity) {
        cityTot++;
        if (a.dnc) {
          cityDnc++;
        } else {
          cityAct++;
        }
        if (a.hasValidCoordinates) cityGeo++;
        if (ym == null) {
          cityUndated++;
        } else {
          cityByMonth[ym] = (cityByMonth[ym] ?? 0) + 1;
        }
        if (inPeriod) {
          cityNewPeriod++;
          cityNewByTid[a.territoryId] = (cityNewByTid[a.territoryId] ?? 0) + 1;
        }
        if (inCur) cityNewCur++;
        cityTotByTid[a.territoryId] = (cityTotByTid[a.territoryId] ?? 0) + 1;
        if (a.dnc) {
          cityDncByTid[a.territoryId] = (cityDncByTid[a.territoryId] ?? 0) + 1;
        }
      } else {
        otherTot++;
        if (ym != null) {
          otherByMonth[ym] = (otherByMonth[ym] ?? 0) + 1;
        }
        if (inPeriod) otherNewPeriod++;
      }
    }

    final monthKeys = <String>{
      ...cityByMonth.keys,
      ...otherByMonth.keys,
      if (startMonthKey != null && endMonthKey != null)
        for (final m in availableMonthKeys)
          if (m.compareTo(startMonthKey) >= 0 && m.compareTo(endMonthKey) <= 0)
            m,
    }.toList()..sort();

    final monthlyRows = <HourglassCityCensusMonthRow>[];
    var runningCity = cityUndated;
    for (final m in monthKeys) {
      final cNew = cityByMonth[m] ?? 0;
      final oNew = otherByMonth[m] ?? 0;
      runningCity += cNew;
      monthlyRows.add(
        HourglassCityCensusMonthRow(
          month: m,
          cityNewCount: cNew,
          otherNewCount: oNew,
          cityCumulativeTotal: runningCity,
        ),
      );
    }

    final cardSummaries =
        [
          for (final t in activeCityTerrs)
            HourglassCityCardCensusSummary(
              territory: t,
              totalAddresses: cityTotByTid[t.id] ?? 0,
              activeAddresses:
                  (cityTotByTid[t.id] ?? 0) - (cityDncByTid[t.id] ?? 0),
              dncAddresses: cityDncByTid[t.id] ?? 0,
              newInPeriodCount: cityNewByTid[t.id] ?? 0,
            ),
        ]..sort((a, b) {
          final cmpNew = b.newInPeriodCount.compareTo(a.newInPeriodCount);
          if (cmpNew != 0) return cmpNew;
          return compareNaturalTerritoryNumber(
            a.territory.number,
            b.territory.number,
          );
        });

    return HourglassCityCensusStats(
      cityCardsCount: activeCityTerrs.length,
      cityTotalAddresses: cityTot,
      cityActiveAddresses: cityAct,
      cityDncAddresses: cityDnc,
      cityGeoAddresses: cityGeo,
      cityBaselineUnDatedCount: cityUndated,
      cityNewInPeriodCount: cityNewPeriod,
      cityNewCurrentMonthCount: cityNewCur,
      otherRegionsTotalAddresses: otherTot,
      otherRegionsNewInPeriodCount: otherNewPeriod,
      congregationTotalAddresses: cityTot + otherTot,
      congregationNewInPeriodCount: congNewPeriod,
      congregationNewCurrentMonthCount: congNewCur,
      currentMonthKey: curYm,
      monthlyRows: monthlyRows.reversed.toList(),
      topCityCards: cardSummaries,
    );
  }

  /// Gera alertas pastorais práticos focados em Campo, Pioneiros (> 60h/mês), Relatórios e Territórios S-13.
  List<HourglassFieldAlert> buildFieldPastoralAlerts({DateTime? now}) {
    final refNow = now ?? DateTime.now();
    final alerts = <HourglassFieldAlert>[];

    // 1. Territórios em aberto há > 60 dias
    for (final h in buildTerritoryHealthList(now: refNow)) {
      final checkout = h.activeCheckout;
      if (checkout != null && checkout.startDate != null) {
        final daysOut = refNow.difference(checkout.startDate!).inDays;
        if (daysOut >= 60) {
          alerts.add(
            HourglassFieldAlert(
              severity: daysOut >= 120
                  ? HourglassFieldAlertSeverity.urgent
                  : HourglassFieldAlertSeverity.attention,
              category: 'S-13',
              title:
                  'Território ${h.territory.number} em campo há $daysOut dias',
              detail:
                  'Com ${h.currentHolderName ?? '-'} desde ${checkout.start}. Considere acompanhar devolução ou renovação.',
              territoryId: h.territory.id,
            ),
          );
        }
      }
    }

    // 2. Regiões com muitos territórios nunca trabalhados
    for (final summary in buildRegionCoverageSummaries(now: refNow).skip(1)) {
      if (summary.neverWorkedCount > 0) {
        alerts.add(
          HourglassFieldAlert(
            severity: summary.neverWorkedCount >= 5
                ? HourglassFieldAlertSeverity.attention
                : HourglassFieldAlertSeverity.info,
            category: 'S-13',
            title:
                '${summary.tagName}: ${summary.neverWorkedCount} mapa(s) nunca trabalhados',
            detail:
                '${summary.workedInPeriodCount}/${summary.totalTerritories} concluídos no ciclo (${(summary.closingProgressRatio * 100).round()}%).',
          ),
        );
      }
    }

    // 3. Apenas Pioneiros Regulares que precisam fazer > 60h/mês para fechar o requisito anual
    final availSy = serviceYearsAvailable;
    if (availSy.isNotEmpty) {
      final sy = availSy.first;
      for (final p in buildPioneerPacing(
        sy,
        currentYear: refNow.year,
        currentMonth: refNow.month,
      )) {
        if (!p.publisher.isSpecialPioneer &&
            p.remainingAnnualHours > 0 &&
            p.requiredMonthlyHoursRemaining > rules.pioneerAlertMonthlyHours) {
          alerts.add(
            HourglassFieldAlert(
              severity: p.requiredMonthlyHoursRemaining >= 75.0
                  ? HourglassFieldAlertSeverity.urgent
                  : HourglassFieldAlertSeverity.attention,
              category: 'Pioneiro',
              title:
                  '${p.publisher.shortDisplayName} (precisa ${p.requiredMonthlyHoursRemaining.toStringAsFixed(0)}h/mês)',
              detail: p.remainingMonthsInSy > 0
                  ? 'Soma ${p.totalHours.toStringAsFixed(0)}h/${p.annualQuota.toStringAsFixed(0)}h · precisa acima de 60h/mês nos próximos ${p.remainingMonthsInSy} mês(es).'
                  : 'Soma ${p.totalHours.toStringAsFixed(0)}h/${p.annualQuota.toStringAsFixed(0)}h · faltam ${p.remainingAnnualHours.toStringAsFixed(0)}h (>60h) no fechamento do Ano de Serviço.',
              publisherId: p.publisher.id,
            ),
          );
        }
      }
    }

    // 4. Relatórios S-21 ausentes no último mês lançado
    int? latestY;
    int? latestM;
    for (final r in reports) {
      if (latestY == null ||
          (r.year * 100 + r.month) > (latestY * 100 + latestM!)) {
        latestY = r.year;
        latestM = r.month;
      }
    }
    if (latestY != null && latestM != null) {
      final missing = missingReportsForMonth(latestY, latestM);
      if (missing.isNotEmpty) {
        alerts.add(
          HourglassFieldAlert(
            severity: HourglassFieldAlertSeverity.attention,
            category: 'S-21',
            title:
                '${missing.length} publicador(es) sem S-21 em ${latestM.toString().padLeft(2, '0')}/$latestY',
            detail: missing.take(5).map((e) => e.shortDisplayName).join(', '),
          ),
        );
      }
    }

    return alerts;
  }

  List<HourglassPublisher> missingReportsForMonth(int year, int month) {
    final reportedIds = reports
        .where((r) => r.year == year && r.month == month)
        .map((r) => r.userId)
        .toSet();
    return publishers
        .where((p) => !p.isInactive && !reportedIds.contains(p.id))
        .toList();
  }

  /// Calcula distância geodésica aproximada em metros (Haversine).
  static double geoDistanceMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const r = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLon = (lon2 - lon1) * math.pi / 180.0;
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return 2.0 * r * math.atan2(math.sqrt(a), math.sqrt(1.0 - a));
  }

  /// Verifica por ray-casting se o ponto `(lat, lon)` está dentro do anel [ring].
  static bool geoContainsPoint(
    List<GeoPointLatLng> ring,
    double lat,
    double lon,
  ) {
    if (ring.length < 3) return false;
    var inside = false;
    for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final xi = ring[i].longitude;
      final yi = ring[i].latitude;
      final xj = ring[j].longitude;
      final yj = ring[j].latitude;
      final denom = (yj - yi).abs() < 1e-12 ? 1e-12 : (yj - yi);
      final intersect =
          ((yi > lat) != (yj > lat)) &&
          (lon < (xj - xi) * (lat - yi) / denom + xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  static double _distanceToSegmentMeters(
    double lat,
    double lon,
    GeoPointLatLng a,
    GeoPointLatLng b,
  ) {
    final cosLat = math.cos(lat * math.pi / 180.0);
    final ax = (a.longitude - lon) * 111320.0 * cosLat;
    final ay = (a.latitude - lat) * 110540.0;
    final bx = (b.longitude - lon) * 111320.0 * cosLat;
    final by = (b.latitude - lat) * 110540.0;
    final dx = bx - ax;
    final dy = by - ay;
    final len2 = dx * dx + dy * dy;
    if (len2 <= 1e-9) return math.sqrt(ax * ax + ay * ay);
    final t = (-(ax * dx + ay * dy) / len2).clamp(0.0, 1.0);
    final px = ax + t * dx;
    final py = ay + t * dy;
    return math.sqrt(px * px + py * py);
  }

  /// Pesquisa os melhores cartões de território para inserir um novo endereço
  /// pela coordenada `(latitude, longitude)`: prioriza polígonos que contêm o ponto,
  /// depois o cartão mais próximo (bordas de polígono, anotações ou endereços já salvos).
  List<HourglassTerritoryMatch> recommendTerritoriesForLocation({
    required double latitude,
    required double longitude,
    int limit = 5,
    bool includeDisabled = false,
  }) {
    final addrsByTid = <int, List<HourglassTerritoryAddress>>{};
    for (final a in territoryAddresses) {
      addrsByTid.putIfAbsent(a.territoryId, () => []).add(a);
    }
    final matches = <HourglassTerritoryMatch>[];
    for (final t in territories) {
      if (!includeDisabled && t.disabled) continue;
      final polys = t.extractPolygons();
      var inside = false;
      var minDist = double.infinity;
      for (final ring in polys) {
        if (geoContainsPoint(ring, latitude, longitude)) {
          inside = true;
          minDist = 0.0;
          break;
        }
        for (var i = 0; i < ring.length; i++) {
          final next = ring[(i + 1) % ring.length];
          final d = _distanceToSegmentMeters(
            latitude,
            longitude,
            ring[i],
            next,
          );
          if (d < minDist) minDist = d;
        }
      }
      if (!inside) {
        for (final ann in t.extractAnnotations()) {
          final d = geoDistanceMeters(
            latitude,
            longitude,
            ann.point.latitude,
            ann.point.longitude,
          );
          if (d < minDist) minDist = d;
        }
        final linked = addrsByTid[t.id] ?? const [];
        for (final a in linked) {
          if (a.hasValidCoordinates) {
            final d = geoDistanceMeters(
              latitude,
              longitude,
              a.latitude!,
              a.longitude!,
            );
            if (d < minDist) minDist = d;
          }
        }
        if (!minDist.isFinite) {
          final c = t.centroidPoint(linkedAddresses: linked);
          if (c != null) {
            minDist = geoDistanceMeters(
              latitude,
              longitude,
              c.latitude,
              c.longitude,
            );
          }
        }
      }
      if (minDist.isFinite) {
        matches.add(
          HourglassTerritoryMatch(
            territory: t,
            isInsidePolygon: inside,
            distanceMeters: minDist,
          ),
        );
      }
    }
    matches.sort((a, b) {
      if (a.isInsidePolygon != b.isInsidePolygon) {
        return a.isInsidePolygon ? -1 : 1;
      }
      final dc = a.distanceMeters.compareTo(b.distanceMeters);
      return dc != 0
          ? dc
          : compareNaturalTerritoryNumber(
              a.territory.number,
              b.territory.number,
            );
    });
    return matches.take(limit).toList();
  }

  HourglassWorkspace copyWith({
    HourglassCongregation? congregation,
    List<HourglassPublisher>? publishers,
    List<HourglassNotPublisher>? notPublishers,
    List<Map<String, dynamic>>? addresses,
    List<HourglassFsGroup>? fsGroups,
    List<HourglassAttendanceRow>? attendance,
    List<Map<String, dynamic>>? attendanceGroups,
    List<HourglassReport>? reports,
    List<HourglassMonthlyTotal>? monthlyTotals,
    Map<String, List<int>>? privileges,
    List<Map<String, dynamic>>? userPrivileges,
    List<HourglassTerritory>? territories,
    List<HourglassTerritoryRecord>? territoryRecords,
    List<HourglassTerritoryAddress>? territoryAddresses,
    List<HourglassBackdropPolygon>? backdropPolygons,
    HourglassBackdropSettings? backdropSettings,
    HourglassPublicationsState? publications,
    List<HourglassScVisitSchedule>? scVisits,
    HourglassRulesConfig? rules,
    bool? attendanceSheetSeeded,
    bool? publisherTagsSeeded,
    bool? cityCensusSepOctSeeded,
    DateTime? lastImportedAt,
    DateTime? lastExportedAt,
  }) {
    return HourglassWorkspace(
      congregation: congregation ?? this.congregation,
      publishers: publishers ?? this.publishers,
      notPublishers: notPublishers ?? this.notPublishers,
      addresses: addresses ?? this.addresses,
      fsGroups: fsGroups ?? this.fsGroups,
      attendance: attendance ?? this.attendance,
      attendanceGroups: attendanceGroups ?? this.attendanceGroups,
      reports: reports ?? this.reports,
      monthlyTotals: monthlyTotals ?? this.monthlyTotals,
      privileges: privileges ?? this.privileges,
      userPrivileges: userPrivileges ?? this.userPrivileges,
      territories: territories ?? this.territories,
      territoryRecords: territoryRecords ?? this.territoryRecords,
      territoryAddresses: territoryAddresses ?? this.territoryAddresses,
      backdropPolygons: backdropPolygons ?? this.backdropPolygons,
      backdropSettings: backdropSettings ?? this.backdropSettings,
      publications: publications ?? this.publications,
      scVisits: scVisits ?? this.scVisits,
      rules: rules ?? this.rules,
      attendanceSheetSeeded:
          attendanceSheetSeeded ?? this.attendanceSheetSeeded,
      publisherTagsSeeded: publisherTagsSeeded ?? this.publisherTagsSeeded,
      cityCensusSepOctSeeded:
          cityCensusSepOctSeeded ?? this.cityCensusSepOctSeeded,
      lastImportedAt: lastImportedAt ?? this.lastImportedAt,
      lastExportedAt: lastExportedAt ?? this.lastExportedAt,
    );
  }
}
