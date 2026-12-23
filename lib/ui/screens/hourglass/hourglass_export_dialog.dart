import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_export_service.dart';
import '../../../hourglass/hourglass_models.dart';

/// Diálogo dedicado para exportar dados limpos ao Hourglass e visualizar o
/// resumo de alterações (assistência apenas TOTAIS das reuniões + territórios,
/// novos cartões, novos endereços, atualizações, entradas e saídas S-13).
class HourglassExportDialog extends StatelessWidget {
  final HourglassWorkspace workspace;
  final HourglassSyncBaseline? baseline;
  final VoidCallback onDownloadCleanJson;
  final VoidCallback onDownloadFullFaBackup;
  final Future<void> Function(String text) onDownloadChecklistTxt;
  final Future<void> Function() onMarkSynced;

  const HourglassExportDialog({
    super.key,
    required this.workspace,
    required this.baseline,
    required this.onDownloadCleanJson,
    required this.onDownloadFullFaBackup,
    required this.onDownloadChecklistTxt,
    required this.onMarkSynced,
  });

  static Future<void> show(
    BuildContext context, {
    required HourglassWorkspace workspace,
    required HourglassSyncBaseline? baseline,
    required VoidCallback onDownloadCleanJson,
    required VoidCallback onDownloadFullFaBackup,
    required Future<void> Function(String text) onDownloadChecklistTxt,
    required Future<void> Function() onMarkSynced,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => HourglassExportDialog(
        workspace: workspace,
        baseline: baseline,
        onDownloadCleanJson: onDownloadCleanJson,
        onDownloadFullFaBackup: onDownloadFullFaBackup,
        onDownloadChecklistTxt: onDownloadChecklistTxt,
        onMarkSynced: onMarkSynced,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final report = HourglassExportService.buildUpdateReport(
      workspace,
      baseline: baseline,
    );
    final readable = report.toReadableText();
    final isDark = AppTheme.isDark(context);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 720),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF0F172A)
                    : const Color(0xFFF1F5F9),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(16),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.sync_alt_rounded,
                    color: AppTheme.primaryColor(context),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Exportar para o Hourglass',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Assistência: apenas totais das reuniões (sem Nativos, Zoom ou WhatsApp)',
                          style: TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _statPill(
                        context,
                        'Assistência',
                        report.attendanceUpdates.length,
                        AppTheme.primaryBlue,
                      ),
                      _statPill(
                        context,
                        'Saídas S-13',
                        report.checkouts.length,
                        AppTheme.alertAmber,
                      ),
                      _statPill(
                        context,
                        'Entradas S-13',
                        report.checkins.length,
                        AppTheme.successGreen,
                      ),
                      _statPill(
                        context,
                        'Novos Cartões',
                        report.newTerritories.length,
                        AppTheme.accentTeal,
                      ),
                      _statPill(
                        context,
                        'Cartões Edit.',
                        report.updatedTerritories.length,
                        Colors.indigo,
                      ),
                      _statPill(
                        context,
                        'Novos End.',
                        report.newAddresses.length,
                        Colors.teal,
                      ),
                      _statPill(
                        context,
                        'End. Editados',
                        report.updatedAddresses.length,
                        Colors.deepPurple,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF0B1120)
                          : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.subtleBorder(context)),
                    ),
                    child: SelectableText(
                      readable,
                      style: const TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        fontFamily: 'NotoSans',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    baseline == null
                        ? 'Dica: após atualizar o Hourglass, toque em "Marcar como Atualizado" para que na próxima vez o resumo mostre somente as novidades.'
                        : 'Comparado com o último marco salvo em ${baseline!.savedAt.split("T").first}.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary(context),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  OutlinedButton.icon(
                    key: const Key('btn_hg_export_copy_checklist'),
                    icon: const Icon(Icons.copy_rounded, size: 17),
                    label: const Text('Copiar Resumo'),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: readable));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Resumo copiado para a área de transferência.',
                            ),
                            duration: Duration(seconds: 2),
                          ),
                        );
                      }
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.description_outlined, size: 17),
                    label: const Text('Baixar .txt'),
                    onPressed: () => onDownloadChecklistTxt(readable),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.backup_outlined, size: 17),
                    label: const Text('Backup Completo FA'),
                    onPressed: () {
                      Navigator.of(context).pop();
                      onDownloadFullFaBackup();
                    },
                  ),
                  FilledButton.tonalIcon(
                    key: const Key('btn_hg_export_mark_synced'),
                    icon: const Icon(Icons.check_circle_outline, size: 17),
                    label: const Text('Marcar como Atualizado'),
                    onPressed: () async {
                      await onMarkSynced();
                      if (context.mounted) {
                        Navigator.of(context).pop();
                      }
                    },
                  ),
                  FilledButton.icon(
                    key: const Key('btn_hg_export_clean_json'),
                    icon: const Icon(Icons.file_download_rounded, size: 17),
                    label: const Text('Exportar JSON p/ Hourglass'),
                    onPressed: () {
                      Navigator.of(context).pop();
                      onDownloadCleanJson();
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statPill(BuildContext context, String label, int count, Color color) {
    final active = count > 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: active
            ? color.withValues(alpha: 0.14)
            : AppTheme.subtleContainer(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: active
              ? color.withValues(alpha: 0.45)
              : AppTheme.subtleBorder(context),
        ),
      ),
      child: Text(
        '$label: $count',
        style: TextStyle(
          fontSize: 12,
          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
          color: active ? color : AppTheme.textSecondary(context),
        ),
      ),
    );
  }
}
