import '../notifications/local_reminder_service.dart';

/// Lembretes recorrentes oficiais das Contas da Congregação (S-27b-T Ba 2/26)
/// e exportador RFC 5545 (`.ics`) compatível com iPhone, iPad, Google e Outlook Agenda.
class CongregationAccountsReminders {
  CongregationAccountsReminders._();

  /// Agenda no `LocalReminderService` os próximos prazos oficiais do S-27b:
  /// - Dia 6: TO-62 (§ 26)
  /// - Dia 25: Depósito mensal + conciliação Extrato = S-26 = S-30 (§§ 14, 38, 44)
  /// - Dia 28 do 3º mês do trimestre (Nov, Fev, Mai, Ago): Verificação S-25b (§§ 53–55)
  static Future<int> scheduleUpcomingLocalReminders(
    LocalReminderService service, {
    DateTime? now,
  }) async {
    final base = now ?? DateTime.now();
    final reminders = <ScheduledReminder>[];

    // Próximo dia 6 (TO-62)
    final to62Date = base.day <= 6
        ? DateTime(base.year, base.month, 6, 9, 0)
        : DateTime(base.year, base.month + 1, 6, 9, 0);
    reminders.add(
      ScheduledReminder(
        id: 'cong_s27b_to62_${to62Date.year}_${to62Date.month}',
        title: 'Contas (S-27b): Enviar TO-62 a Betel',
        description: 'Prazo oficial até o dia 6 para envio do Registro de Transferência de Fundos (S-27b § 26).',
        scheduledFor: to62Date,
        type: ReminderType.task,
        leadTimeMinutes: 120,
      ),
    );

    // Próximo dia 25 (depósito + conciliação)
    final depDate = base.day <= 25
        ? DateTime(base.year, base.month, 25, 9, 0)
        : DateTime(base.year, base.month + 1, 25, 9, 0);
    reminders.add(
      ScheduledReminder(
        id: 'cong_s27b_dep_${depDate.year}_${depDate.month}',
        title: 'Contas (S-27b): Depósito mensal & conciliação',
        description: 'Confirmar ao menos 1 depósito no mês sem misturar meses (§ 14) e conferir Extrato = S-26 = S-30 (§§ 38, 44).',
        scheduledFor: depDate,
        type: ReminderType.task,
        leadTimeMinutes: 120,
      ),
    );

    // Próximo fechamento trimestral S-25b (Fev, Mai, Ago, Nov)
    final qDate = _nextQuarterEndDate(base);
    reminders.add(
      ScheduledReminder(
        id: 'cong_s27b_s25b_${qDate.year}_${qDate.month}',
        title: 'Contas (S-27b): Verificação Trimestral S-25b',
        description: 'Realizar auditoria trimestral (§ 53), fazer anúncio (§ 54) e destruir cópias S-24 pós-auditoria (§ 55).',
        scheduledFor: qDate,
        type: ReminderType.task,
        leadTimeMinutes: 1440,
      ),
    );

    for (final r in reminders) {
      await service.scheduleReminder(r);
    }
    return reminders.length;
  }

  /// Gera arquivo de calendário `.ics` (RFC 5545) com recorrência automática!
  static String buildIcsCalendar({
    String congregationName = '',
    DateTime? referenceNow,
  }) {
    final now = (referenceNow ?? DateTime.now()).toUtc();
    final dtStamp = _formatIcsUtc(now);
    final label = congregationName.trim().isEmpty
        ? 'Congregação'
        : 'Congregação ${congregationName.trim()}';

    final nextTo62 = now.day <= 6
        ? DateTime(now.year, now.month, 6)
        : DateTime(now.year, now.month + 1, 6);
    final nextDep = now.day <= 25
        ? DateTime(now.year, now.month, 25)
        : DateTime(now.year, now.month + 1, 25);
    final nextQ = _nextQuarterEndDate(now);

    final buf = StringBuffer()
      ..writeln('BEGIN:VCALENDAR')
      ..writeln('VERSION:2.0')
      ..writeln('PRODID:-//Field Assistant//Contas S-27b//PT-BR')
      ..writeln('CALSCALE:GREGORIAN')
      ..writeln('METHOD:PUBLISH')
      ..writeln('X-WR-CALNAME:Contas $label (S-27b)');

    _writeEvent(
      buf,
      uid: 's27b-to62@field-assistant',
      dtStamp: dtStamp,
      date: nextTo62,
      summary: 'Contas ($label): Enviar TO-62 a Betel',
      description:
          'Prazo oficial até o dia 6 para envio do TO-62 (S-27b § 26).',
      rrule: 'FREQ=MONTHLY;BYMONTHDAY=6',
    );
    _writeEvent(
      buf,
      uid: 's27b-deposito@field-assistant',
      dtStamp: dtStamp,
      date: nextDep,
      summary: 'Contas ($label): Depósito mensal e conciliação S-26/S-30',
      description: 'Confirmar depósito bancário mensal (§ 14), rubrica do Secretário (§ 5) e fechamento Extrato = S-26 = S-30.',
      rrule: 'FREQ=MONTHLY;BYMONTHDAY=25',
    );
    _writeEvent(
      buf,
      uid: 's27b-s25b@field-assistant',
      dtStamp: dtStamp,
      date: nextQ,
      summary: 'Contas ($label): Verificação Trimestral S-25b',
      description: 'Auditoria trimestral em Fev, Mai, Ago e Nov (§§ 53–55) e destruição das cópias S-24 após término.',
      rrule: 'FREQ=YEARLY;BYMONTH=2,5,8,11;BYMONTHDAY=28',
    );

    buf.writeln('END:VCALENDAR');
    return buf.toString();
  }

  static DateTime _nextQuarterEndDate(DateTime base) {
    const qMonths = [2, 5, 8, 11];
    for (final m in qMonths) {
      final candidate = DateTime(base.year, m, 28, 9, 0);
      if (candidate.isAfter(base)) return candidate;
    }
    return DateTime(base.year + 1, 2, 28, 9, 0);
  }

  static void _writeEvent(
    StringBuffer buf, {
    required String uid,
    required String dtStamp,
    required DateTime date,
    required String summary,
    required String description,
    required String rrule,
  }) {
    final d =
        '${date.year}${date.month.toString().padLeft(2, '0')}${date.day.toString().padLeft(2, '0')}';
    buf
      ..writeln('BEGIN:VEVENT')
      ..writeln('UID:$uid')
      ..writeln('DTSTAMP:$dtStamp')
      ..writeln('DTSTART;VALUE=DATE:$d')
      ..writeln('RRULE:$rrule')
      ..writeln('SUMMARY:$summary')
      ..writeln('DESCRIPTION:$description')
      ..writeln('END:VEVENT');
  }

  static String _formatIcsUtc(DateTime dt) =>
      '${dt.year}${dt.month.toString().padLeft(2, '0')}${dt.day.toString().padLeft(2, '0')}'
      'T${dt.hour.toString().padLeft(2, '0')}${dt.minute.toString().padLeft(2, '0')}${dt.second.toString().padLeft(2, '0')}Z';
}
