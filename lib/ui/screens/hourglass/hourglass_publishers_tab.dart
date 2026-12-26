import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../core/date_utils.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../providers.dart';
import 'hourglass_group_manager_dialog.dart';
import 'hourglass_publisher_dossier_dialog.dart';
import 'hourglass_publisher_editor_dialog.dart';

/// Sessão completa para Criar, Editar e Excluir/Desligar Publicadores,
/// gerenciando nome, telefones, endereço, batismo, designação, privilégios e grupos.
class HourglassPublishersTab extends ConsumerStatefulWidget {
  final HourglassWorkspace workspace;

  const HourglassPublishersTab({super.key, required this.workspace});

  @override
  ConsumerState<HourglassPublishersTab> createState() =>
      _HourglassPublishersTabState();
}

class _HourglassPublishersTabState
    extends ConsumerState<HourglassPublishersTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _filter = 'ativos'; // 'ativos', 'designados', 'pioneiros', 'nativos', 'inativos', 'mudaram'

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirmDeleteOrMoveOut(
    HourglassWorkspace ws,
    HourglassPublisher p,
  ) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text('Remover ${p.shortDisplayName}?'),
        content: const Text(
          'Escolha como deseja remover este publicador:\n\n'
          '• Registrar Mudança / Desligar (Recomendado): remove da lista ativa e dos grupos preservando o histórico S-21 e S-13 de forma reversível.\n\n'
          '• Excluir Definitivamente: apaga o cadastro do rol, dos grupos e dos privilégios.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Cancelar'),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.drive_file_move_outline, size: 16),
            label: const Text('Registrar Mudança'),
            onPressed: () => Navigator.pop(dCtx, 'move'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            icon: const Icon(Icons.delete_forever_outlined, size: 16),
            label: const Text('Excluir Definitivo'),
            onPressed: () => Navigator.pop(dCtx, 'delete'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    try {
      final repo = ref.read(hourglassRepositoryProvider);
      if (choice == 'move') {
        await repo.movePublisherOut(publisherId: p.id, reason: 'moved');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '${p.shortDisplayName} movido(a) para Mudaram-se com histórico preservado.',
              ),
            ),
          );
        }
      } else if (choice == 'delete') {
        await repo.deletePublisherPermanently(p.id);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('${p.shortDisplayName} excluído(a) do rol.'),
            ),
          );
        }
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao remover publicador #${p.id}', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao remover publicador: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final q = _searchCtrl.text.trim().toLowerCase();

    final activeList = ws.publishers.where((p) => !p.isInactive).toList();
    final eldersCount = activeList.where((p) => p.isElder).length;
    final msCount = activeList.where((p) => p.isMs).length;
    final pioneersCount = activeList
        .where(
          (p) =>
              p.isSpecialPioneer ||
              p.isRegularPioneer ||
              p.isContinuousAuxPioneer,
        )
        .length;
    final nativesCount = activeList.where((p) => p.isNativeTicuna).length;

    bool matchesQuery(HourglassPublisher p) {
      if (q.isEmpty) return true;
      final addr = ws.formatPublisherAddress(p).toLowerCase();
      return p.fullName.toLowerCase().contains(q) ||
          p.displayPhone.toLowerCase().contains(q) ||
          p.email.toLowerCase().contains(q) ||
          addr.contains(q) ||
          p.apptPt.toLowerCase().contains(q) ||
          p.extraTags.any((t) => t.toLowerCase().contains(q));
    }

    final filteredPubs = ws.publishers.where((p) {
      if (!matchesQuery(p)) return false;
      switch (_filter) {
        case 'ativos':
          return !p.isInactive;
        case 'designados':
          return !p.isInactive && (p.isElder || p.isMs);
        case 'pioneiros':
          return !p.isInactive &&
              (p.isSpecialPioneer ||
                  p.isRegularPioneer ||
                  p.isContinuousAuxPioneer);
        case 'nativos':
          return !p.isInactive && p.isNativeTicuna;
        case 'inativos':
          return p.isInactive;
        default:
          return false;
      }
    }).toList()..sort((a, b) => a.fullName.compareTo(b.fullName));

    final filteredMoved = ws.notPublishers.where((np) {
      if (q.isEmpty) return true;
      return np.fullName.toLowerCase().contains(q) ||
          np.phone.toLowerCase().contains(q);
    }).toList()..sort((a, b) => a.fullName.compareTo(b.fullName));

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'Cadastro de Publicadores, Privilégios & Contatos',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        OutlinedButton.icon(
                          key: const Key('btn_manage_groups'),
                          icon: const Icon(Icons.groups_rounded, size: 17),
                          label: const Text('Grupos'),
                          onPressed: () => showGroupManagerDialog(context),
                        ),
                        OutlinedButton.icon(
                          key: const Key('btn_publishers_pdf'),
                          icon: const Icon(
                            Icons.picture_as_pdf_outlined,
                            size: 17,
                          ),
                          label: const Text('PDF Publicadores'),
                          onPressed: () =>
                              showPublishersPdfExportDialog(context, ws),
                        ),
                        FilledButton.icon(
                          key: const Key('btn_new_publisher'),
                          icon: const Icon(Icons.person_add_alt_1, size: 18),
                          label: const Text('Novo Publicador'),
                          onPressed: () =>
                              HourglassPublisherEditorDialog.show(context, ws),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _summaryChip(
                      '${activeList.length} ativos',
                      AppTheme.primaryBlue,
                    ),
                    _summaryChip(
                      '$eldersCount Anc. · $msCount SM',
                      const Color(0xFF0F766E),
                    ),
                    _summaryChip(
                      '$pioneersCount pioneiros',
                      const Color(0xFF7C3AED),
                    ),
                    _summaryChip(
                      '$nativesCount nativos',
                      const Color(0xFFD97706),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText:
                        'Buscar por nome, telefone, endereço, privilégio...',
                    prefixIcon: const Icon(Icons.search, size: 19),
                    suffixIcon: q.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () =>
                                setState(() => _searchCtrl.clear()),
                          )
                        : null,
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _filterChip('ativos', 'Ativos (${activeList.length})'),
                      const SizedBox(width: 6),
                      _filterChip(
                        'designados',
                        'Anciãos / SM (${eldersCount + msCount})',
                      ),
                      const SizedBox(width: 6),
                      _filterChip('pioneiros', 'Pioneiros ($pioneersCount)'),
                      const SizedBox(width: 6),
                      _filterChip('nativos', 'Nativos ($nativesCount)'),
                      const SizedBox(width: 6),
                      _filterChip(
                        'inativos',
                        'Inativos (${ws.publishers.where((p) => p.isInactive).length})',
                      ),
                      const SizedBox(width: 6),
                      _filterChip(
                        'mudaram',
                        'Mudaram-se (${ws.notPublishers.length})',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (_filter == 'mudaram') ...[
          if (filteredMoved.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Center(
                  child: Text('Nenhum publicador desligado / mudou-se.'),
                ),
              ),
            )
          else
            for (final np in filteredMoved)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.flight_takeoff_outlined, size: 18),
                  ),
                  title: Text(
                    np.fullName,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    [
                      if (np.status.isNotEmpty) np.status,
                      if (np.phone.isNotEmpty) np.phone,
                      if (np.comments.isNotEmpty) np.comments,
                    ].join(' · '),
                  ),
                  trailing: Wrap(
                    spacing: 4,
                    children: [
                      TextButton(
                        onPressed: () async {
                          await ref
                              .read(hourglassRepositoryProvider)
                              .reactivateMovedPublisher(np.userId ?? np.id);
                        },
                        child: const Text('Reativar'),
                      ),
                      IconButton(
                        tooltip: 'Excluir definitivamente',
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.redAccent,
                        ),
                        onPressed: () async {
                          await ref
                              .read(hourglassRepositoryProvider)
                              .deletePublisherPermanently(np.userId ?? np.id);
                        },
                      ),
                    ],
                  ),
                ),
              ),
        ] else if (filteredPubs.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(
                  q.isEmpty
                      ? 'Nenhum publicador nesta categoria.'
                      : 'Nenhum resultado para "$q".',
                ),
              ),
            ),
          )
        else
          for (final p in filteredPubs) _buildPublisherCard(ws, p),
      ],
    );
  }

  Widget _buildPublisherCard(HourglassWorkspace ws, HourglassPublisher p) {
    final grp = ws.groupOfPublisher(p);
    final addr = ws.formatPublisherAddress(p);
    final privs = ws.privilegesOfPublisher(p.id);
    final phone = p.displayPhone;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () =>
            HourglassPublisherEditorDialog.show(context, ws, existing: p),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: p.isElder
                    ? const Color(0xFF0F2744)
                    : p.isMs
                    ? const Color(0xFF0F766E)
                    : p.isRegularPioneer || p.isSpecialPioneer
                    ? const Color(0xFF7C3AED)
                    : AppTheme.primaryBlue,
                child: Text(
                  p.firstname.isNotEmpty ? p.firstname[0].toUpperCase() : '#',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          p.fullName,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14.5,
                          ),
                        ),
                        if (p.apptPt.isNotEmpty)
                          _badge(
                            p.apptPt,
                            p.isElder
                                ? const Color(0xFF1D4ED8)
                                : const Color(0xFF0F766E),
                          ),
                        if (p.isSpecialPioneer ||
                            p.isRegularPioneer ||
                            p.isContinuousAuxPioneer)
                          _badge(p.statusPt, const Color(0xFF7C3AED)),
                        if (p.isNativeTicuna)
                          _badge('Nativo', const Color(0xFFD97706)),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        p.statusPt,
                        grp != null ? grp.name : 'Sem grupo',
                        if (p.baptism.isNotEmpty)
                          'Bat.: ${AppDateUtils.formatIsoToBr(p.baptism)}'
                        else if (!p.isBaptized)
                          'Não batizado',
                        if (privs.isNotEmpty) '${privs.length} privilégio(s)',
                      ].join(' · '),
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    if (phone.isNotEmpty ||
                        addr.isNotEmpty ||
                        p.email.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        [
                          if (phone.isNotEmpty) phone,
                          if (addr.isNotEmpty) addr,
                          if (p.email.isNotEmpty) p.email,
                        ].join(' · '),
                        style: const TextStyle(fontSize: 12),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Ações do publicador',
                onSelected: (v) {
                  switch (v) {
                    case 'edit':
                      HourglassPublisherEditorDialog.show(
                        context,
                        ws,
                        existing: p,
                      );
                    case 'dossier':
                      HourglassPublisherDossierDialog.show(context, ws, p);
                    case 'delete':
                      _confirmDeleteOrMoveOut(ws, p);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'edit',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.edit_outlined, size: 18),
                      title: Text('Editar dados & privilégios'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'dossier',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.badge_outlined, size: 18),
                      title: Text('Dossiê S-21 & S-13'),
                    ),
                  ),
                  PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.delete_outline,
                        size: 18,
                        color: Colors.redAccent,
                      ),
                      title: Text(
                        'Excluir / Registrar mudança',
                        style: TextStyle(color: Colors.redAccent),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filterChip(String value, String label) {
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: _filter == value,
      onSelected: (_) => setState(() => _filter = value),
    );
  }

  Widget _summaryChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  Widget _badge(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
