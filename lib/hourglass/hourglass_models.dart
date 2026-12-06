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

  factory HourglassAttendanceRow.fromJson(Map<String, dynamic> json) {
    int? parseWeek(dynamic v) {
      if (v == null) return null;
      final parsed = (v as num?)?.toInt();
      if (parsed == null || parsed <= 0) return null;
      return parsed;
    }

    return HourglassAttendanceRow(
      month: json['month']?.toString() ?? '',
      attendanceGroupId: (json['attendanceGroupId'] as num?)?.toInt() ?? 0,
      mwWeeks: [for (var i = 1; i <= 5; i++) parseWeek(json['mw$i'])],
      weWeeks: [for (var i = 1; i <= 5; i++) parseWeek(json['we$i'])],
      mwAvg: (json['mwAvg'] as num?)?.toDouble() ?? 0,
      mwCount: (json['mwCount'] as num?)?.toInt() ?? 0,
      mwTotal: (json['mwTotal'] as num?)?.toInt() ?? 0,
      weAvg: (json['weAvg'] as num?)?.toDouble() ?? 0,
      weCount: (json['weCount'] as num?)?.toInt() ?? 0,
      weTotal: (json['weTotal'] as num?)?.toInt() ?? 0,
      raw: Map<String, dynamic>.from(json),
    );
  }

  /// Reconstrói totais e médias mensais a partir das 5 semanas de Meio e Fim de Semana.
  factory HourglassAttendanceRow.fromWeeklyCounts({
    required String month,
    int attendanceGroupId = 0,
    required List<int?> midweekWeeks,
    required List<int?> weekendWeeks,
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
      raw: raw,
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
    return HourglassReport(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      month: month ?? this.month,
      year: year ?? this.year,
      minutes: minutes ?? this.minutes,
      creditHours: clearCreditHours ? null : (creditHours ?? this.creditHours),
      studies: clearStudies ? null : (studies ?? this.studies),
      placements: placements,
      videoShowings: videoShowings,
      returnVisits: returnVisits,
      pioneer: clearPioneer ? null : (pioneer ?? this.pioneer),
      remarks: remarks ?? this.remarks,
      submittedMonth:
          '$year-${(month ?? this.month).toString().padLeft(2, '0')}',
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

/// Tag de grupo de território do Hourglass (suporta objetos JSON completos ou strings legadas).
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

  factory HourglassTerritoryTag.fromDynamic(dynamic item) {
    if (item is HourglassTerritoryTag) return item;
    if (item is Map) {
      final map = Map<String, dynamic>.from(item);
      return HourglassTerritoryTag(
        id: (map['id'] as num?)?.toInt(),
        name: map['name']?.toString() ?? '',
        category: map['category']?.toString() ?? 'terr',
        color: map['color']?.toString() ?? '',
        raw: map,
      );
    }
    return HourglassTerritoryTag(name: item?.toString() ?? '');
  }

  dynamic toJson() {
    if (raw != null) {
      final out = Map<String, dynamic>.from(raw!);
      out['name'] = name;
      return out;
    }
    if (id != null) {
      return {
        'id': id,
        'name': name,
        'category': category,
        if (color.isNotEmpty) 'color': color,
        'allow_multi': true,
        'global': false,
      };
    }
    return name;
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

  /// Nomes normalizados (sem espaços sobrando) das tags/filtros do território (ex.: Cidade, Betânia).
  List<String> get tags => [
    for (final t in tagObjects)
      if (t.displayName.isNotEmpty) t.displayName,
  ];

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
    bool? disabled,
    List<String>? tags,
    List<HourglassTerritoryTag>? tagObjects,
  }) {
    final nextTagObjs =
        tagObjects ??
        (tags != null
            ? _mergeUpdatedTagNames(this.tagObjects, tags)
            : this.tagObjects);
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
      tagObjects: nextTagObjs,
      raw: raw,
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

class HourglassS13SheetRow {
  final HourglassTerritoryHealth health;
  final String primaryRegionTag;
  final String lastCompletedDateStr;
  final List<HourglassTerritoryRecord> chronologicalRecords;

  const HourglassS13SheetRow({
    required this.health,
    required this.primaryRegionTag,
    required this.lastCompletedDateStr,
    required this.chronologicalRecords,
  });
}

class HourglassServiceYearComparison {
  final int currentServiceYear;
  final int previousServiceYear;
  final int comparedMonthsCount;
  final double avgActivePubsCurrent;
  final double avgActivePubsPrevious;
  final double avgHoursCurrent;
  final double avgHoursPrevious;
  final double avgStudiesCurrent;
  final double avgStudiesPrevious;
  final double avgMwAttendanceCurrent;
  final double avgMwAttendancePrevious;
  final double avgWeAttendanceCurrent;
  final double avgWeAttendancePrevious;

  const HourglassServiceYearComparison({
    required this.currentServiceYear,
    required this.previousServiceYear,
    required this.comparedMonthsCount,
    required this.avgActivePubsCurrent,
    required this.avgActivePubsPrevious,
    required this.avgHoursCurrent,
    required this.avgHoursPrevious,
    required this.avgStudiesCurrent,
    required this.avgStudiesPrevious,
    required this.avgMwAttendanceCurrent,
    required this.avgMwAttendancePrevious,
    required this.avgWeAttendanceCurrent,
    required this.avgWeAttendancePrevious,
  });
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
    if (userId == 0) return 'Congregação / Geral';
    final p = publishersById[userId];
    if (p != null) return p.shortDisplayName;
    for (final np in notPublishers) {
      if (np.userId == userId || np.id == userId) return np.fullName;
    }
    return 'Publicador #$userId';
  }

  /// Tags disponíveis nos territórios (ex.: Cidade, Lago Grande, Betânia, Comunidades) preservando ordem útil.
  List<String> get availableTerritoryTags {
    const preferredOrder = ['Cidade', 'Betânia', 'Lago Grande', 'Comunidades'];
    final seen = <String, String>{};
    for (final t in territories) {
      for (final tagName in t.tags) {
        final normalized = tagName.trim();
        if (normalized.isEmpty) continue;
        seen.putIfAbsent(normalized.toLowerCase(), () => normalized);
      }
    }
    final ordered = <String>[];
    for (final p in preferredOrder) {
      final hit = seen.remove(p.toLowerCase());
      if (hit != null) ordered.add(hit);
    }
    final rest = seen.values.toList()..sort();
    ordered.addAll(rest);
    return ordered;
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

  /// Monta as linhas cronológicas da Folha S-13 Clássica para exibição e PDF oficial.
  List<HourglassS13SheetRow> buildS13SheetRows({
    DateTime? now,
    String? tagFilter,
    HourglassTerritoryHealthStatus? statusFilter,
    String searchQuery = '',
  }) {
    final allHealth = buildTerritoryHealthList(now: now);
    final q = searchQuery.trim().toLowerCase();
    final recsByTid = <int, List<HourglassTerritoryRecord>>{};
    for (final r in territoryRecords) {
      recsByTid.putIfAbsent(r.territoryId, () => []).add(r);
    }
    final addrsByTid = <int, List<HourglassTerritoryAddress>>{};
    for (final a in territoryAddresses) {
      addrsByTid.putIfAbsent(a.territoryId, () => []).add(a);
    }

    final out = <HourglassS13SheetRow>[];
    for (final h in allHealth) {
      if (tagFilter != null &&
          tagFilter.trim().isNotEmpty &&
          !h.territory.hasTag(tagFilter)) {
        continue;
      }
      if (statusFilter != null && h.healthStatus != statusFilter) {
        continue;
      }
      if (q.isNotEmpty) {
        final addrs = addrsByTid[h.territory.id] ?? const [];
        final matches =
            h.territory.number.toLowerCase().contains(q) ||
            h.territory.locality.toLowerCase().contains(q) ||
            h.territory.notes.toLowerCase().contains(q) ||
            h.territory.tags.any((tg) => tg.toLowerCase().contains(q)) ||
            (h.currentHolderName?.toLowerCase().contains(q) ?? false) ||
            addrs.any(
              (a) =>
                  a.displayTitle.toLowerCase().contains(q) ||
                  a.notes.toLowerCase().contains(q),
            );
        if (!matches) continue;
      }

      final recs = List<HourglassTerritoryRecord>.from(
        recsByTid[h.territory.id] ?? const [],
      );
      recs.sort((a, b) {
        final sa = a.startDate ?? DateTime(1900);
        final sb = b.startDate ?? DateTime(1900);
        final cmp = sa.compareTo(sb);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });

      final lastDone = h.lastWorkedDate != null
          ? '${h.lastWorkedDate!.year}-${h.lastWorkedDate!.month.toString().padLeft(2, '0')}-${h.lastWorkedDate!.day.toString().padLeft(2, '0')}'
          : '';
      out.add(
        HourglassS13SheetRow(
          health: h,
          primaryRegionTag: h.territory.tags.isNotEmpty
              ? h.territory.tags.first
              : h.territory.locality,
          lastCompletedDateStr: lastDone,
          chronologicalRecords: recs,
        ),
      );
    }
    return out;
  }

  /// Compara desempenho de campo e assistência entre o Ano de Serviço atual e o anterior.
  HourglassServiceYearComparison? buildServiceYearComparison(
    int currentServiceYear,
  ) {
    final prevSy = currentServiceYear - 1;
    final nonZeroTotals = monthlyTotals
        .where((m) => m.totalReportedCount > 0 || m.totalHours > 0)
        .toList();
    final curTotals = nonZeroTotals
        .where((m) => m.serviceYear == currentServiceYear)
        .toList();
    final prevTotals = nonZeroTotals
        .where((m) => m.serviceYear == prevSy)
        .toList();

    int? attServiceYear(HourglassAttendanceRow r) {
      final parts = r.month.split('-');
      if (parts.length != 2) return null;
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      if (y == null || m == null) return null;
      return m >= 9 ? y + 1 : y;
    }

    final validAtt = attendance
        .where((a) => a.mwAvg > 0 || a.weAvg > 0)
        .toList();
    final curAtt = validAtt
        .where((a) => attServiceYear(a) == currentServiceYear)
        .toList();
    final prevAtt = validAtt.where((a) => attServiceYear(a) == prevSy).toList();

    if (curTotals.isEmpty && curAtt.isEmpty) return null;

    double avg(Iterable<double> vals) {
      final list = vals.toList();
      if (list.isEmpty) return 0.0;
      return list.reduce((a, b) => a + b) / list.length;
    }

    return HourglassServiceYearComparison(
      currentServiceYear: currentServiceYear,
      previousServiceYear: prevSy,
      comparedMonthsCount: math.max(curTotals.length, curAtt.length),
      avgActivePubsCurrent: avg(
        curTotals.map((m) => m.totalReportedCount.toDouble()),
      ),
      avgActivePubsPrevious: avg(
        prevTotals.map((m) => m.totalReportedCount.toDouble()),
      ),
      avgHoursCurrent: avg(curTotals.map((m) => m.totalHours)),
      avgHoursPrevious: avg(prevTotals.map((m) => m.totalHours)),
      avgStudiesCurrent: avg(curTotals.map((m) => m.totalStudies.toDouble())),
      avgStudiesPrevious: avg(prevTotals.map((m) => m.totalStudies.toDouble())),
      avgMwAttendanceCurrent: avg(curAtt.map((a) => a.mwAvg)),
      avgMwAttendancePrevious: avg(prevAtt.map((a) => a.mwAvg)),
      avgWeAttendanceCurrent: avg(curAtt.map((a) => a.weAvg)),
      avgWeAttendancePrevious: avg(prevAtt.map((a) => a.weAvg)),
    );
  }

  /// Gera alertas pastorais práticos focados em Campo, Pioneiros, Relatórios e Territórios S-13.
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

    // 3. Pioneiros regulares abaixo do ritmo
    final availSy = serviceYearsAvailable;
    if (availSy.isNotEmpty) {
      final sy = availSy.first;
      for (final p in buildPioneerPacing(
        sy,
        currentYear: refNow.year,
        currentMonth: refNow.month,
      )) {
        if (p.varianceFromPace < -10 && p.remainingAnnualHours > 0) {
          alerts.add(
            HourglassFieldAlert(
              severity: p.varianceFromPace < -35
                  ? HourglassFieldAlertSeverity.urgent
                  : HourglassFieldAlertSeverity.attention,
              category: 'Pioneiro',
              title:
                  '${p.publisher.shortDisplayName} (${p.varianceFromPace.round()}h vs ritmo)',
              detail:
                  'Soma ${p.totalHours.toStringAsFixed(0)}h/${p.annualQuota.toStringAsFixed(0)}h · precisa de ${p.requiredMonthlyHoursRemaining.toStringAsFixed(0)}h/mês nos próximos ${p.remainingMonthsInSy} mês(es).',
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
