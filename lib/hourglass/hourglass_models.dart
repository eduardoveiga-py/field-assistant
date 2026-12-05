import 'dart:convert';
import 'dart:math' as math;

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
    final tagsList = rawTags is List
        ? rawTags
              .map((e) => e.toString())
              .where((e) => e.trim().isNotEmpty)
              .toList()
        : const <String>[];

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
      groupId: (json['group_id'] as num?)?.toInt(),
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
  bool get isRegularPioneer => status.toLowerCase().contains('regular pioneer');
  bool get isSpecialPioneer => status.toLowerCase().contains('special pioneer');
  bool get isContinuousAuxPioneer =>
      status.toLowerCase().contains('auxiliary pioneer');
  bool get isBaptized =>
      !status.toLowerCase().contains('unbaptized') && status.trim().isNotEmpty;
  bool get isInactive => status.toLowerCase().contains('inactive');

  String get statusPt {
    final s = status.toLowerCase();
    if (s.contains('special pioneer')) return 'Pioneiro Especial';
    if (s.contains('regular pioneer')) return 'Pioneiro Regular';
    if (s.contains('auxiliary pioneer')) return 'Pioneiro Auxiliar Contínuo';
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
  final Map<String, dynamic> raw;

  const HourglassFsGroup({
    required this.id,
    this.name = '',
    this.overseerId,
    this.assistantId,
    this.notes = '',
    this.raw = const {},
  });

  factory HourglassFsGroup.fromJson(Map<String, dynamic> json) {
    return HourglassFsGroup(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: json['name']?.toString() ?? '',
      overseerId: (json['overseer_id'] as num?)?.toInt(),
      assistantId: (json['assistant_id'] as num?)?.toInt(),
      notes: json['notes']?.toString() ?? '',
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out['id'] = id;
    out['name'] = name;
    out['overseer_id'] = overseerId;
    out['assistant_id'] = assistantId;
    if (notes.isNotEmpty) out['notes'] = notes;
    return out;
  }
}

class HourglassAttendanceRow {
  final String month;
  final int attendanceGroupId;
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
    this.mwAvg = 0,
    this.mwCount = 0,
    this.mwTotal = 0,
    this.weAvg = 0,
    this.weCount = 0,
    this.weTotal = 0,
    this.raw = const {},
  });

  factory HourglassAttendanceRow.fromJson(Map<String, dynamic> json) {
    return HourglassAttendanceRow(
      month: json['month']?.toString() ?? '',
      attendanceGroupId: (json['attendanceGroupId'] as num?)?.toInt() ?? 0,
      mwAvg: (json['mwAvg'] as num?)?.toDouble() ?? 0,
      mwCount: (json['mwCount'] as num?)?.toInt() ?? 0,
      mwTotal: (json['mwTotal'] as num?)?.toInt() ?? 0,
      weAvg: (json['weAvg'] as num?)?.toDouble() ?? 0,
      weCount: (json['weCount'] as num?)?.toInt() ?? 0,
      weTotal: (json['weTotal'] as num?)?.toInt() ?? 0,
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out['month'] = month;
    out['attendanceGroupId'] = attendanceGroupId;
    out['mwAvg'] = mwAvg == mwAvg.roundToDouble() ? mwAvg.round() : mwAvg;
    out['mwCount'] = mwCount;
    out['mwTotal'] = mwTotal;
    out['weAvg'] = weAvg == weAvg.roundToDouble() ? weAvg.round() : weAvg;
    out['weCount'] = weCount;
    out['weTotal'] = weTotal;
    return out;
  }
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
      parsedUserId = (json['user_id'] as num?)?.toInt() ?? 0;
    }

    return HourglassReport(
      id: (json['id'] as num?)?.toInt() ?? 0,
      userId: parsedUserId,
      month: (json['month'] as num?)?.toInt() ?? 1,
      year: (json['year'] as num?)?.toInt() ?? DateTime.now().year,
      minutes: (json['minutes'] as num?)?.toInt() ?? 0,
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
  final Map<String, dynamic> raw;

  const HourglassMonthlyTotal({
    required this.month,
    this.pub = const HourglassMonthlyTierStat(),
    this.aux = const HourglassMonthlyTierStat(),
    this.reg = const HourglassMonthlyTierStat(),
    this.raw = const {},
  });

  factory HourglassMonthlyTotal.fromJson(Map<String, dynamic> json) {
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
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final out = Map<String, dynamic>.from(raw);
    out['month'] = month;
    out['pub'] = pub.toJson();
    out['aux'] = aux.toJson();
    out['reg'] = reg.toJson();
    return out;
  }

  int get totalStudies => pub.studies + aux.studies + reg.studies;
  double get totalHours => pub.hours + aux.hours + reg.hours;
  int get totalReportedCount => pub.count + aux.count + reg.count;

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

class HourglassTerritory {
  final int id;
  final String number;
  final String locality;
  final bool business;
  final String url;
  final String boundariesJson;
  final String annotationsJson;
  final String notes;
  final bool disabled;
  final List<String> tags;
  final Map<String, dynamic> raw;

  const HourglassTerritory({
    required this.id,
    required this.number,
    this.locality = '',
    this.business = false,
    this.url = '',
    this.boundariesJson = '',
    this.annotationsJson = '',
    this.notes = '',
    this.disabled = false,
    this.tags = const [],
    this.raw = const {},
  });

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
    final tagsList = rawTags is List
        ? rawTags
              .map((e) => e.toString())
              .where((e) => e.trim().isNotEmpty)
              .toList()
        : const <String>[];

    return HourglassTerritory(
      id: (json['id'] as num?)?.toInt() ?? 0,
      number: json['number']?.toString() ?? '',
      locality: json['locality']?.toString() ?? '',
      business: json['business'] == true || json['business'] == 1,
      url: json['url']?.toString() ?? '',
      boundariesJson: boundariesStr,
      annotationsJson: annotationsStr,
      notes: json['notes']?.toString() ?? '',
      disabled: json['disabled'] == true || json['disabled'] == 1,
      tags: tagsList,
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
    out['disabled'] = disabled;
    out['tags'] = tags;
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
    bool? disabled,
    List<String>? tags,
  }) {
    return HourglassTerritory(
      id: id ?? this.id,
      number: number ?? this.number,
      locality: locality ?? this.locality,
      business: business ?? this.business,
      url: url ?? this.url,
      boundariesJson: boundariesJson ?? this.boundariesJson,
      annotationsJson: annotationsJson ?? this.annotationsJson,
      notes: notes ?? this.notes,
      disabled: disabled ?? this.disabled,
      tags: tags ?? this.tags,
      raw: raw,
    );
  }

  /// Extrai anéis de polígonos do GeoJSON (`Polygon` ou `MultiPolygon`) sem dependências externas.
  List<List<GeoPointLatLng>> extractPolygons() {
    if (boundariesJson.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(boundariesJson);
      if (decoded is! Map<String, dynamic>) return const [];
      final type = decoded['type']?.toString() ?? '';
      final coords = decoded['coordinates'];
      final rings = <List<GeoPointLatLng>>[];

      void readRing(dynamic ringRaw) {
        if (ringRaw is! List) return;
        final pts = <GeoPointLatLng>[];
        for (final pt in ringRaw) {
          if (pt is List && pt.length >= 2) {
            final lon = (pt[0] as num?)?.toDouble();
            final lat = (pt[1] as num?)?.toDouble();
            if (lat != null && lon != null) {
              pts.add(GeoPointLatLng(lat, lon));
            }
          }
        }
        if (pts.length >= 3) rings.add(pts);
      }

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
      }
      return rings;
    } catch (_) {
      return const [];
    }
  }

  GeoPointLatLng? centroidPoint() {
    final polys = extractPolygons();
    if (polys.isEmpty) return null;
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
    if (count == 0) return null;
    return GeoPointLatLng(sumLat / count, sumLon / count);
  }
}

class HourglassTerritoryRecord {
  final int id;
  final int territoryId;
  final int userId;
  final String start;
  final String? end;
  final List<String> tags;
  final Map<String, dynamic> raw;

  const HourglassTerritoryRecord({
    required this.id,
    required this.territoryId,
    required this.userId,
    required this.start,
    this.end,
    this.tags = const [],
    this.raw = const {},
  });

  factory HourglassTerritoryRecord.fromJson(Map<String, dynamic> json) {
    final rawTags = json['tags'];
    final tagsList = rawTags is List
        ? rawTags
              .map((e) => e.toString())
              .where((e) => e.trim().isNotEmpty)
              .toList()
        : const <String>[];
    return HourglassTerritoryRecord(
      id: (json['id'] as num?)?.toInt() ?? 0,
      territoryId: (json['territory_id'] as num?)?.toInt() ?? 0,
      userId: (json['user_id'] as num?)?.toInt() ?? 0,
      start: json['start']?.toString() ?? '',
      end: json['end']?.toString(),
      tags: tagsList,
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
    out['tags'] = tags;
    return out;
  }

  bool get isActiveCheckout => end == null || end!.trim().isEmpty;

  DateTime? get startDate => DateTime.tryParse(start);
  DateTime? get endDate =>
      (end == null || end!.trim().isEmpty) ? null : DateTime.tryParse(end!);

  HourglassTerritoryRecord copyWith({String? start, String? end, int? userId}) {
    return HourglassTerritoryRecord(
      id: id,
      territoryId: territoryId,
      userId: userId ?? this.userId,
      start: start ?? this.start,
      end: end ?? this.end,
      tags: tags,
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
  final List<String> tags;
  final Map<String, dynamic> raw;

  const HourglassTerritoryAddress({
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
    this.tags = const [],
    this.raw = const {},
  });

  factory HourglassTerritoryAddress.fromJson(Map<String, dynamic> json) {
    double? x;
    double? y;
    final loc = json['location'];
    if (loc is Map) {
      x = (loc['x'] as num?)?.toDouble();
      y = (loc['y'] as num?)?.toDouble();
    }
    final rawTags = json['tags'];
    final tagsList = rawTags is List
        ? rawTags
              .map((e) => e.toString())
              .where((e) => e.trim().isNotEmpty)
              .toList()
        : const <String>[];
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
      tags: tagsList,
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
    out['tags'] = tags;
    if (longitude != null && latitude != null) {
      out['location'] = {'x': longitude, 'y': latitude};
    }
    return out;
  }

  HourglassTerritoryAddress copyWith({
    String? line1,
    String? line2,
    String? city,
    String? notes,
    String? name,
    String? phone,
    String? lastWorked,
    bool? dnc,
    String? status,
    double? longitude,
    double? latitude,
  }) {
    return HourglassTerritoryAddress(
      id: id,
      territoryId: territoryId,
      sortOrder: sortOrder,
      line1: line1 ?? this.line1,
      line2: line2 ?? this.line2,
      city: city ?? this.city,
      state: state,
      postalcode: postalcode,
      notes: notes ?? this.notes,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      lastWorked: lastWorked ?? this.lastWorked,
      lastWorkedBy: lastWorkedBy,
      dnc: dnc ?? this.dnc,
      lang: lang,
      status: status ?? this.status,
      longitude: longitude ?? this.longitude,
      latitude: latitude ?? this.latitude,
      hideOnMap: hideOnMap,
      tags: tags,
      raw: raw,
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
}

class HourglassTerritoryHealth {
  final HourglassTerritory territory;
  final HourglassTerritoryRecord? activeCheckout;
  final String? currentHolderName;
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
    this.lastRecord,
    this.lastWorkedDate,
    this.daysSinceLastWorked,
    required this.healthStatus,
    this.addressCount = 0,
    this.dncCount = 0,
    this.totalCheckoutsCount = 0,
  });
}

class HourglassPioneerPacing {
  final HourglassPublisher publisher;
  final int serviceYear;
  final int monthsReported;
  final double loggedHours;
  final double creditHours;
  final double totalHours;
  final double expectedPaceHours;
  final int totalStudies;

  const HourglassPioneerPacing({
    required this.publisher,
    required this.serviceYear,
    required this.monthsReported,
    required this.loggedHours,
    required this.creditHours,
    required this.totalHours,
    required this.expectedPaceHours,
    required this.totalStudies,
  });

  double get annualQuota => publisher.rpQuota ?? 600.0;
  double get varianceFromPace => totalHours - expectedPaceHours;
  double get remainingAnnualHours => math.max(0.0, annualQuota - totalHours);
  double get progressRatio =>
      annualQuota <= 0 ? 0.0 : (totalHours / annualQuota).clamp(0.0, 1.5);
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
    this.lastImportedAt,
    this.lastExportedAt,
  });

  bool get isEmpty =>
      publishers.isEmpty &&
      territories.isEmpty &&
      attendance.isEmpty &&
      reports.isEmpty &&
      monthlyTotals.isEmpty;

  Map<int, HourglassPublisher> get publishersById => {
    for (final p in publishers) p.id: p,
  };

  Map<int, HourglassFsGroup> get fsGroupsById => {
    for (final g in fsGroups) g.id: g,
  };

  String resolvePersonName(int userId) {
    final p = publishersById[userId];
    if (p != null) return p.shortDisplayName;
    for (final np in notPublishers) {
      if (np.userId == userId || np.id == userId) return np.fullName;
    }
    return 'Publicador #$userId';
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

      result.add(
        HourglassTerritoryHealth(
          territory: t,
          activeCheckout: active,
          currentHolderName: holderName,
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
    return result;
  }

  /// Recomenda territórios prioritários (não desabilitados, não designados, mais antigos primeiro)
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
    all.sort((a, b) {
      if (a.daysSinceLastWorked == null && b.daysSinceLastWorked == null) {
        return a.territory.number.compareTo(b.territory.number);
      }
      if (a.daysSinceLastWorked == null) return -1;
      if (b.daysSinceLastWorked == null) return 1;
      return b.daysSinceLastWorked!.compareTo(a.daysSinceLastWorked!);
    });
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
      monthsElapsedInSy = refM >= 9 ? (refM - 8) : (refM + 4);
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
      final expected = (monthsElapsedInSy * ((p.rpQuota ?? 600.0) / 12.0));
      pacing.add(
        HourglassPioneerPacing(
          publisher: p,
          serviceYear: serviceYear,
          monthsReported: syReports.length,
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

  List<HourglassPublisher> missingReportsForMonth(int year, int month) {
    final reportedIds = reports
        .where((r) => r.year == year && r.month == month)
        .map((r) => r.userId)
        .toSet();
    return publishers
        .where((p) => !p.isInactive && !reportedIds.contains(p.id))
        .toList();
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
      lastImportedAt: lastImportedAt ?? this.lastImportedAt,
      lastExportedAt: lastExportedAt ?? this.lastExportedAt,
    );
  }
}
