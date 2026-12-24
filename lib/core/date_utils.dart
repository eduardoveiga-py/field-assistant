import 'package:intl/intl.dart';

import 'app_logger.dart';

class AppDateUtils {
  static final DateFormat _dateFormat = DateFormat('dd/MM/yyyy');
  static final DateFormat _timeFormat = DateFormat('HH:mm');
  static final DateFormat _dateTimeFormat = DateFormat('dd/MM/yyyy HH:mm');

  /// Formata uma data no formato brasileiro DD/MM/AAAA
  static String formatDate(DateTime? date) {
    if (date == null) return '';
    return _dateFormat.format(date);
  }

  /// Formata hora no formato HH:mm
  static String formatTime(DateTime? date) {
    if (date == null) return '';
    return _timeFormat.format(date);
  }

  /// Formata data e hora no formato DD/MM/AAAA HH:mm
  static String formatDateTime(DateTime? date) {
    if (date == null) return '';
    return _dateTimeFormat.format(date);
  }

  /// Converte string ISO (YYYY-MM-DD ou timestamp ISO-8601) para o formato brasileiro DD/MM/AAAA.
  /// Se já estiver em DD/MM/AAAA ou não for data válida, devolve o texto original limpo.
  static String formatIsoToBr(String? raw) {
    if (raw == null) return '';
    final clean = raw.trim();
    if (clean.isEmpty) return '';
    if (RegExp(r'^\d{2}/\d{2}/\d{4}$').hasMatch(clean)) return clean;
    final isoMatch = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(clean);
    if (isoMatch != null) {
      final y = isoMatch.group(1)!;
      final m = isoMatch.group(2)!.padLeft(2, '0');
      final d = isoMatch.group(3)!.padLeft(2, '0');
      return '$d/$m/$y';
    }
    final dt = DateTime.tryParse(clean);
    if (dt != null) return formatDate(dt);
    return clean;
  }

  /// Converte data brasileira DD/MM/AAAA para ISO YYYY-MM-DD (armazenamento compatível com Hourglass).
  static String brToIso(String? raw) {
    if (raw == null) return '';
    final clean = raw.trim();
    if (clean.isEmpty) return '';
    final br = parseDate(clean);
    if (br != null) {
      return '${br.year.toString().padLeft(4, '0')}-${br.month.toString().padLeft(2, '0')}-${br.day.toString().padLeft(2, '0')}';
    }
    return clean;
  }

  /// Formata data e hora no formato brasileiro com 'às' (DD/MM/AAAA às HH:mm)
  static String formatDateTimeWithAt(DateTime? date) {
    if (date == null) return '';
    return '${formatDate(date)} às ${formatTime(date)}';
  }

  /// Converte string DD/MM/AAAA para DateTime
  static DateTime? parseDate(String text) {
    try {
      final parts = text.trim().split('/');
      if (parts.length != 3) return null;
      final day = int.parse(parts[0]);
      final month = int.parse(parts[1]);
      final year = int.parse(parts[2]);
      return DateTime(year, month, day);
    } catch (e, st) {
      AppLogger.debug('Falha ao interpretar data ($text): $e', st);
      return null;
    }
  }

  /// Formata duração em segundos para HH:mm ou Xh Ymin
  static String formatDuration(int totalSeconds) {
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    if (hours > 0 && minutes > 0) {
      return '${hours}h ${minutes}min';
    } else if (hours > 0) {
      return '${hours}h';
    } else {
      return '${minutes}min';
    }
  }
}
