import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../providers.dart';
import 'hourglass_report_attendance_dialogs.dart';

/// Dossiê de campo do publicador (S-21 & histórico de territórios S-13),
/// focado exclusivamente no ministério de campo — sem listas de privilégios/partes de reunião.
class HourglassPublisherDossierDialog extends ConsumerWidget {
  final HourglassWorkspace workspace;
  final HourglassPublisher publisher;

  const HourglassPublisherDossierDialog({
    super.key,
    required this.workspace,
    required this.publisher,
  });

  static Future<void> show(
    BuildContext context,
    HourglassWorkspace workspace,
    HourglassPublisher publisher,
  ) {
    return showDialog<void>(
      context: context,
      builder: (_) => HourglassPublisherDossierDialog(
        workspace: workspace,
        publisher: publisher,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liveWs =
        ref.watch(hourglassWorkspaceStreamProvider).value ?? workspace;
    final livePub = liveWs.publishersById[publisher.id] ?? publisher;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reports = liveWs.reports.where((r) => r.userId == livePub.id).toList()
      ..sort(
        (a, b) => (a.year * 100 + a.month).compareTo(b.year * 100 + b.month),
      );
    final recentReports = reports.length > 12
        ? reports.sublist(reports.length - 12)
        : reports;

    final terrById = {for (final t in liveWs.territories) t.id: t};
    final heldRecords =
        liveWs.territoryRecords.where((r) => r.userId == livePub.id).toList()
          ..sort((a, b) => b.start.compareTo(a.start));

    final groupName = livePub.groupId != null
        ? (liveWs.fsGroupsById[livePub.groupId!]?.name ??
              'Grupo ${livePub.groupId}')
        : 'Sem grupo';

    final phone = livePub.displayPhone;
    final whatsappDigits = phone.replaceAll(RegExp(r'[^0-9+]'), '');

    final totalHoursAll = recentReports.fold<double>(
      0.0,
      (s, r) => s + r.totalHoursWithCredit,
    );
    final avgHours = recentReports.isEmpty
        ? 0.0
        : totalHoursAll / recentReports.length;
    final latestStudies = recentReports.isNotEmpty
        ? (recentReports.last.studies ?? 0)
        : 0;

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700, maxHeight: 760),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: const Color(0xFF1B365D),
                    child: Text(
                      livePub.firstname.isNotEmpty
                          ? livePub.firstname[0].toUpperCase()
                          : '#',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 20,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          livePub.fullName,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          [livePub.statusPt, groupName].join(' · '),
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark
                                ? const Color(0xFF94A3B8)
                                : AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Lançar S-21'),
                    onPressed: () => showHourglassEditReportDialog(
                      context,
                      ref,
                      workspace: liveWs,
                      preselectedPublisher: livePub,
                    ),
                  ),
                  if (phone.isNotEmpty) ...[
                    OutlinedButton.icon(
                      icon: const Icon(Icons.phone, size: 16),
                      label: Text(phone),
                      onPressed: () => launchUrl(Uri.parse('tel:$phone')),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.chat_outlined, size: 16),
                      label: const Text('WhatsApp'),
                      onPressed: () => launchUrl(
                        Uri.parse('https://wa.me/$whatsappDigits'),
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                  ],
                  if (livePub.email.isNotEmpty)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.email_outlined, size: 16),
                      label: Text(livePub.email),
                      onPressed: () =>
                          launchUrl(Uri.parse('mailto:${livePub.email}')),
                    ),
                ],
              ),
              if (recentReports.isNotEmpty) ...[
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    Chip(
                      avatar: const Icon(Icons.schedule, size: 16),
                      label: Text(
                        'Média (12m): ${avgHours.toStringAsFixed(1)} h/mês',
                      ),
                    ),
                    Chip(
                      avatar: const Icon(Icons.menu_book, size: 16),
                      label: Text('Último mês: $latestStudies estudo(s)'),
                    ),
                    Chip(
                      avatar: const Icon(Icons.map_outlined, size: 16),
                      label: Text('${heldRecords.length} S-13'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text(
                  'Relatório S-21 (Horas + Abono nos últimos meses)',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 185,
                  child: BarChart(
                    BarChartData(
                      borderData: FlBorderData(show: false),
                      gridData: const FlGridData(show: true),
                      titlesData: FlTitlesData(
                        topTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        rightTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            getTitlesWidget: (val, _) {
                              final idx = val.toInt();
                              if (idx < 0 || idx >= recentReports.length) {
                                return const SizedBox.shrink();
                              }
                              final r = recentReports[idx];
                              return Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  '${r.month.toString().padLeft(2, '0')}/${(r.year % 100)}',
                                  style: const TextStyle(fontSize: 10),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      barGroups: [
                        for (var i = 0; i < recentReports.length; i++)
                          BarChartGroupData(
                            x: i,
                            barRods: [
                              BarChartRodData(
                                toY: recentReports[i].totalHoursWithCredit,
                                width: 14,
                                borderRadius: BorderRadius.circular(4),
                                color: AppTheme.primaryBlue,
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                for (final r in recentReports.reversed.take(8))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${r.yearMonthKey} · ${r.pioneer ?? 'Publicador'}',
                    ),
                    subtitle: Text(
                      [
                        '${r.hours.toStringAsFixed(1)}h',
                        if ((r.creditHours ?? 0) > 0)
                          '+${r.creditHours!.toStringAsFixed(0)}h abono',
                        if ((r.studies ?? 0) > 0) '${r.studies} estudos',
                        if (r.remarks != null && r.remarks!.isNotEmpty)
                          r.remarks!,
                      ].join(' · '),
                    ),
                    trailing: IconButton(
                      tooltip: 'Editar mês',
                      icon: const Icon(Icons.edit_outlined, size: 17),
                      onPressed: () => showHourglassEditReportDialog(
                        context,
                        ref,
                        workspace: liveWs,
                        preselectedPublisher: livePub,
                        existingReport: r,
                      ),
                    ),
                  ),
              ],
              if (heldRecords.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Histórico de Territórios S-13',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                for (final rec in heldRecords.take(8))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      rec.isActiveCheckout
                          ? Icons.explore
                          : Icons.check_circle_outline,
                      color: rec.isActiveCheckout
                          ? AppTheme.primaryBlue
                          : Colors.green,
                      size: 18,
                    ),
                    title: Text(() {
                      final t = terrById[rec.territoryId];
                      return t != null
                          ? '${t.number} — ${t.locality}'
                          : 'Território #${rec.territoryId}';
                    }()),
                    subtitle: Text(
                      rec.isActiveCheckout
                          ? 'Retirado em ${rec.start} · EM CAMPO'
                          : '${rec.start} → ${rec.end ?? ''}',
                    ),
                  ),
              ],
              if (livePub.emergencyContacts.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text(
                  'Contatos de Emergência',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                for (final ec in livePub.emergencyContacts)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.medical_services_outlined,
                      color: Colors.redAccent,
                      size: 18,
                    ),
                    title: Text(ec['name']?.toString() ?? 'Contato'),
                    subtitle: Text(
                      [
                        if (ec['relationship']?.toString().isNotEmpty == true)
                          ec['relationship'].toString(),
                        if (ec['phone']?.toString().isNotEmpty == true)
                          ec['phone'].toString(),
                      ].join(' · '),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
