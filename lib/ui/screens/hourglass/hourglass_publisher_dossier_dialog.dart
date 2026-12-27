import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../core/date_utils.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../providers.dart';
import 'hourglass_publisher_editor_dialog.dart';
import 'hourglass_report_attendance_dialogs.dart';

/// Dossiê de campo do publicador (S-21 & histórico de territórios S-13),
/// focado exclusivamente no ministério de campo — sem listas de privilégios/partes de reunião.
class HourglassPublisherDossierDialog extends ConsumerWidget {
  final HourglassWorkspace workspace;
  final HourglassPublisher publisher;
  final bool isMovedOut;

  const HourglassPublisherDossierDialog({
    super.key,
    required this.workspace,
    required this.publisher,
    this.isMovedOut = false,
  });

  static Future<void> show(
    BuildContext context,
    HourglassWorkspace workspace,
    HourglassPublisher publisher, {
    bool isMovedOut = false,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => HourglassPublisherDossierDialog(
        workspace: workspace,
        publisher: publisher,
        isMovedOut: isMovedOut,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liveWs =
        ref.watch(hourglassWorkspaceStreamProvider).value ?? workspace;
    final livePub = liveWs.publishersById[publisher.id] ?? publisher;
    final currentlyMoved =
        isMovedOut || !liveWs.publishersById.containsKey(livePub.id);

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

    final resolvedGroups = liveWs.resolvedFsGroups;
    final pubGroup = liveWs.groupOfPublisher(livePub);
    final groupName = pubGroup != null
        ? (pubGroup.name.isNotEmpty ? pubGroup.name : 'Grupo ${pubGroup.id}')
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
                        if (livePub.extraTags.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final tag in livePub.extraTags)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0F766E)
                                        .withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: const Color(0xFF0F766E)
                                          .withValues(alpha: 0.35),
                                    ),
                                  ),
                                  child: Text(
                                    tag,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF0F766E),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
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
                  if (!currentlyMoved) ...[
                    FilledButton.icon(
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Editar Dados'),
                      onPressed: () => HourglassPublisherEditorDialog.show(
                        context,
                        liveWs,
                        existing: livePub,
                      ),
                    ),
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
                  ],
                  if (currentlyMoved)
                    OutlinedButton.icon(
                      icon: const Icon(
                        Icons.person_add_alt_1_outlined,
                        size: 16,
                      ),
                      label: const Text('Reativar na congregação'),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        final nav = Navigator.of(context);
                        try {
                          await ref
                              .read(hourglassRepositoryProvider)
                              .reactivateMovedPublisher(livePub.id);
                          nav.pop();
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                '${livePub.shortDisplayName} restaurado(a) para Publicadores Ativos.',
                              ),
                            ),
                          );
                        } catch (e, st) {
                          AppLogger.warning(
                            'Falha ao reativar publicador #${livePub.id}',
                            e,
                            st,
                          );
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text('Erro ao reativar: $e'),
                              backgroundColor: Colors.redAccent,
                            ),
                          );
                        }
                      },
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
              const SizedBox(height: 12),
              if (currentlyMoved)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: isDark ? 0.14 : 0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.amber.withValues(alpha: 0.45),
                    ),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.flight_takeoff_outlined, color: Colors.amber),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Publicador desligado / mudou-se. Histórico S-21, S-1 anteriores e territórios S-13 permanecem preservados sem contar como ativo ou pendente.',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                )
              else
                _buildLocalClassificationCard(
                  context,
                  ref,
                  livePub,
                  resolvedGroups,
                  pubGroup?.id,
                  liveWs.availablePublisherTags,
                  heldRecords.where((r) => r.isActiveCheckout).length,
                  isDark,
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
                          ? 'Retirado em ${AppDateUtils.formatIsoToBr(rec.start)} · EM CAMPO'
                          : '${AppDateUtils.formatIsoToBr(rec.start)} → ${AppDateUtils.formatIsoToBr(rec.end)}',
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

  Widget _buildLocalClassificationCard(
    BuildContext context,
    WidgetRef ref,
    HourglassPublisher pub,
    List<HourglassFsGroup> groups,
    int? resolvedGroupId,
    List<String> workspaceTags,
    int activeTerritoryCount,
    bool isDark,
  ) {
    Future<void> saveUpdate(HourglassPublisher next, String label) async {
      try {
        await ref.read(hourglassRepositoryProvider).upsertPublisher(next);
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao salvar classificação do publicador ($label)',
          e,
          st,
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Erro ao atualizar $label: $e'),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
      }
    }

    Future<void> updateGroup(int? nextId) async {
      try {
        await ref
            .read(hourglassRepositoryProvider)
            .setPublisherGroup(publisherId: pub.id, groupId: nextId);
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao atualizar Grupo de Campo do publicador #${pub.id}',
          e,
          st,
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Erro ao atualizar Grupo de Campo: $e'),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
      }
    }

    Future<void> addCustomTagDialog() async {
      final ctrl = TextEditingController();
      final result = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Adicionar Tag Extra'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Nome da tag (ex.: Grupo de Construção)',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Adicionar'),
            ),
          ],
        ),
      );
      ctrl.dispose();
      if (result != null && result.isNotEmpty) {
        final nextTags = [...pub.extraTags, result];
        await saveUpdate(pub.copyWith(extraTags: nextTags), 'Tags Extras');
      }
    }

    final validGroupIds = {for (final g in groups) g.id};
    final currentGroupValue =
        (resolvedGroupId != null && validGroupIds.contains(resolvedGroupId))
        ? resolvedGroupId
        : null;
    final currentTagLower = {for (final t in pub.extraTags) t.toLowerCase()};
    final suggestedTags = <String>[
      for (final t in ['Grupo de Construção', ...workspaceTags])
        if (!currentTagLower.contains(t.toLowerCase())) t,
    ];
    final uniqueSuggestions = <String>[];
    final seenSug = <String>{};
    for (final t in suggestedTags) {
      if (seenSug.add(t.toLowerCase())) uniqueSuggestions.add(t);
    }

    return Material(
      color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: Theme.of(context).dividerColor.withValues(alpha: 0.6),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Classificação, Grupo & Tags Extras',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Pioneiro Especial',
                style: TextStyle(fontSize: 13),
              ),
              subtitle: const Text(
                'Relatório separado do S-1 da congregação e somado no Total Geral',
                style: TextStyle(fontSize: 11.5),
              ),
              value: pub.isSpecialPioneer,
              onChanged: (v) => saveUpdate(
                pub.copyWith(isSpecialPioneerOverride: v),
                'Pioneiro Especial',
              ),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Publicador Nativo (Ticuna)',
                style: TextStyle(fontSize: 13),
              ),
              subtitle: const Text(
                'Computado nos totais de nativos (batizados / não batizados) do SC',
                style: TextStyle(fontSize: 11.5),
              ),
              value: pub.isNativeTicuna,
              onChanged: (v) => saveUpdate(
                pub.copyWith(isNativeTicunaOverride: v),
                'Nativo (Ticuna)',
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                const Text(
                  'Grupo de Campo:',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButton<int?>(
                    isExpanded: true,
                    isDense: true,
                    value: currentGroupValue,
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('Sem grupo'),
                      ),
                      for (final g in groups)
                        DropdownMenuItem<int?>(
                          value: g.id,
                          child: Text(
                            g.name.isNotEmpty ? g.name : 'Grupo ${g.id}',
                          ),
                        ),
                    ],
                    onChanged: updateGroup,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'Tags Extras:',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                ),
                TextButton.icon(
                  onPressed: addCustomTagDialog,
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('Nova tag', style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                  ),
                ),
              ],
            ),
            if (pub.extraTags.isNotEmpty || uniqueSuggestions.isNotEmpty)
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final tag in pub.extraTags)
                    InputChip(
                      label: Text(tag, style: const TextStyle(fontSize: 11.5)),
                      visualDensity: VisualDensity.compact,
                      selected: true,
                      onDeleted: () {
                        final remaining = pub.extraTags
                            .where((t) => t.toLowerCase() != tag.toLowerCase())
                            .toList();
                        saveUpdate(
                          pub.copyWith(extraTags: remaining),
                          'Tags Extras',
                        );
                      },
                    ),
                  for (final sug in uniqueSuggestions.take(4))
                    ActionChip(
                      avatar: const Icon(Icons.add, size: 14),
                      label: Text(sug, style: const TextStyle(fontSize: 11.5)),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        saveUpdate(
                          pub.copyWith(extraTags: [...pub.extraTags, sug]),
                          'Tags Extras',
                        );
                      },
                    ),
                ],
              ),
            const Divider(height: 20),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.drive_file_move_outline, size: 17),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.orange.shade700,
                  side: BorderSide(
                    color: Colors.orange.withValues(alpha: 0.45),
                  ),
                ),
                label: const Text(
                  'Registrar mudança / Desligar da congregação',
                ),
                onPressed: () async {
                  final noteCtrl = TextEditingController();
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (dCtx) => AlertDialog(
                      title: const Text('Registrar mudança de congregação'),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${pub.fullName} (${pub.statusPt}) sairá da lista de Publicadores Ativos e dos grupos de campo.',
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Todos os relatórios S-21, totais passados do S-1 e histórico S-13 serão preservados em "Mudaram-se / Não Publicadores" (operação reversível).',
                            style: TextStyle(fontSize: 12.5),
                          ),
                          if (activeTerritoryCount > 0) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Atenção: há $activeTerritoryCount território(s) em aberto no S-13 no nome deste publicador. Lembre-se de registrar a devolução no S-13.',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.orange,
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          TextField(
                            controller: noteCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Observação (opcional, ex.: Mudou-se em Dez/2026)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ],
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dCtx, false),
                          child: const Text('Cancelar'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(dCtx, true),
                          child: const Text('Confirmar mudança'),
                        ),
                      ],
                    ),
                  );
                  final noteText = noteCtrl.text.trim();
                  noteCtrl.dispose();
                  if (confirmed != true || !context.mounted) return;
                  final messenger = ScaffoldMessenger.of(context);
                  final nav = Navigator.of(context);
                  try {
                    await ref
                        .read(hourglassRepositoryProvider)
                        .movePublisherOut(
                          publisherId: pub.id,
                          reason: 'moved',
                          note: noteText.isEmpty ? null : noteText,
                        );
                    nav.pop();
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text(
                          '${pub.shortDisplayName} movido(a) para Mudaram-se com histórico S-21/S-13 preservado.',
                        ),
                      ),
                    );
                  } catch (e, st) {
                    AppLogger.warning(
                      'Falha ao registrar mudança do publicador #${pub.id}',
                      e,
                      st,
                    );
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text('Erro ao registrar mudança: $e'),
                        backgroundColor: Colors.redAccent,
                      ),
                    );
                  }
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
