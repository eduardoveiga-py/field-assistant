import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';

/// Dossiê detalhado de um publicador importado do Hourglass: contatos, emergência,
/// privilégios e gráfico mensal S-21 de horas + abono + estudos bíblicos.
class HourglassPublisherDossierDialog extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reports =
        workspace.reports.where((r) => r.userId == publisher.id).toList()
          ..sort((a, b) {
            final ymA = a.year * 100 + a.month;
            final ymB = b.year * 100 + b.month;
            return ymA.compareTo(ymB);
          });
    final recentReports = reports.length > 12
        ? reports.sublist(reports.length - 12)
        : reports;

    final myPrivileges = <String>[];
    workspace.privileges.forEach((privKey, ids) {
      if (ids.contains(publisher.id)) {
        myPrivileges.add(_privilegeLabel(privKey));
      }
    });

    final groupName = publisher.groupId != null
        ? (workspace.fsGroupsById[publisher.groupId!]?.name ??
              'Grupo ${publisher.groupId}')
        : 'Sem grupo';

    final phone = publisher.displayPhone;
    final whatsappDigits = phone.replaceAll(RegExp(r'[^0-9+]'), '');

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 740),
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
                      publisher.firstname.isNotEmpty
                          ? publisher.firstname[0].toUpperCase()
                          : '#',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 20,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          publisher.fullName,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          [
                            publisher.statusPt,
                            if (publisher.apptPt.isNotEmpty) publisher.apptPt,
                            groupName,
                          ].join(' · '),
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
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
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
                  if (publisher.email.isNotEmpty)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.email_outlined, size: 16),
                      label: Text(publisher.email),
                      onPressed: () =>
                          launchUrl(Uri.parse('mailto:${publisher.email}')),
                    ),
                ],
              ),
              if (publisher.birth.isNotEmpty ||
                  publisher.baptism.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 14,
                  children: [
                    if (publisher.birth.isNotEmpty)
                      Text('Nascimento: ${publisher.birth}'),
                    if (publisher.baptism.isNotEmpty)
                      Text('Batismo: ${publisher.baptism}'),
                  ],
                ),
              ],
              if (publisher.emergencyContacts.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Contatos de Emergência',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                for (final ec in publisher.emergencyContacts)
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
              if (myPrivileges.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Designações & Privilégios',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final priv in myPrivileges)
                      Chip(
                        label: Text(priv, style: const TextStyle(fontSize: 11)),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ],
              if (recentReports.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text(
                  'Histórico Recente S-21 (Horas + Crédito)',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 180,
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
                const SizedBox(height: 10),
                for (final r in recentReports.reversed.take(6))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${r.yearMonthKey} · ${r.pioneer ?? 'Pub.'}'),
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
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String _privilegeLabel(String key) {
    return switch (key) {
      'conductFS' => 'Dirigente de Campo',
      'fs_assistant' => 'Ajudante de Grupo',
      'wt_conductor' => 'Dirigente Sentinela',
      'wm_reader' => 'Leitor Sentinela',
      'wm_chairman' => 'Presidente Fim de Semana',
      'mm_chairman' => 'Presidente Meio de Semana',
      'pt' => 'Discurso Público Local',
      'pt_out' => 'Discurso Público Fora',
      'publicMinistry' => 'Testemunho Público (TPL)',
      'cbs' => 'Dirigente Estudo Cong.',
      'cbs_reader' => 'Leitor Estudo Cong.',
      'attendant' => 'Indicador',
      'mics' => 'Microfone',
      'console' => 'Áudio / Som',
      'video' => 'Vídeo / Zoom',
      'zoom_attendant' => 'Indicador Zoom',
      'host' => 'Anfitrião',
      'cleaning' => 'Limpeza',
      _ => key,
    };
  }
}
