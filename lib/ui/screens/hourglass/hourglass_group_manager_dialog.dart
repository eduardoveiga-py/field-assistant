import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../hourglass/hourglass_publishers_pdf_service.dart';
import '../../../reports/binary_file_saver.dart';
import '../../providers.dart';

/// Janela completa para administrar Grupos de Serviço de Campo facilmente:
/// - Criar / renomear / excluir grupos;
/// - Designar Superintendente e Ajudante de cada grupo;
/// - Passar publicadores entre grupos (ou deixar "Sem grupo") com 1 toque!
Future<void> showGroupManagerDialog(BuildContext context) async {
  await showDialog<void>(
    context: context,
    builder: (_) => const _GroupManagerDialog(),
  );
}

class _GroupManagerDialog extends ConsumerStatefulWidget {
  const _GroupManagerDialog();

  @override
  ConsumerState<_GroupManagerDialog> createState() =>
      _GroupManagerDialogState();
}

class _GroupManagerDialogState extends ConsumerState<_GroupManagerDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  int? _selectedGroupId; // null = Sem grupo

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _createOrRenameGroup(
    HourglassWorkspace ws, {
    HourglassFsGroup? existing,
  }) async {
    final ctrl = TextEditingController(
      text: existing?.name ?? 'Grupo ${ws.resolvedFsGroups.length + 1}',
    );
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          existing == null ? 'Novo Grupo de Campo' : 'Renomear Grupo',
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nome do grupo (ex.: Grupo 1 — Centro)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (saved == null || saved.isEmpty) return;
    final repo = ref.read(hourglassRepositoryProvider);
    final created = await repo.upsertFsGroup(
      (existing ?? const HourglassFsGroup(id: 0, name: '')).copyWith(
        name: saved,
      ),
    );
    if (mounted) {
      setState(() => _selectedGroupId = created.id);
    }
  }

  Future<void> _confirmDeleteGroup(HourglassFsGroup g) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Excluir "${g.name}"?'),
        content: const Text(
          'Os publicadores desse grupo não serão excluídos; eles ficarão em "Sem grupo".',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Excluir grupo'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(hourglassRepositoryProvider).deleteFsGroup(g.id);
    if (mounted && _selectedGroupId == g.id) {
      setState(() => _selectedGroupId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws =
        ref.watch(hourglassWorkspaceStreamProvider).value ??
        const HourglassWorkspace();
    final groups = List<HourglassFsGroup>.from(ws.resolvedFsGroups)
      ..sort((a, b) => a.name.compareTo(b.name));
    final activePubs = ws.publishers.where((p) => !p.isInactive).toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));

    if (_selectedGroupId != null &&
        !groups.any((g) => g.id == _selectedGroupId)) {
      _selectedGroupId = groups.firstOrNull?.id;
    }

    final groupedIds = <int>{};
    final membersByGroup = <int, List<HourglassPublisher>>{};
    for (final g in groups) {
      final list = activePubs
          .where(
            (p) =>
                g.memberIds.contains(p.id) ||
                (!p.isExplicitlyUngrouped && p.groupId == g.id),
          )
          .toList();
      membersByGroup[g.id] = list;
      for (final p in list) {
        groupedIds.add(p.id);
      }
    }
    final ungrouped = activePubs
        .where((p) => !groupedIds.contains(p.id))
        .toList();

    final q = _searchCtrl.text.trim().toLowerCase();
    final activeGroup = _selectedGroupId != null
        ? groups.where((g) => g.id == _selectedGroupId).firstOrNull
        : null;
    final currentMembers =
        (activeGroup != null ? membersByGroup[activeGroup.id] ?? [] : ungrouped)
            .where((p) => q.isEmpty || p.fullName.toLowerCase().contains(q))
            .toList();

    final repo = ref.read(hourglassRepositoryProvider);

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.groups_rounded, color: AppTheme.primaryBlue),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Administrar Grupos de Campo',
              style: TextStyle(fontSize: 16.5),
            ),
          ),
          FilledButton.tonalIcon(
            key: const Key('btn_group_manager_new'),
            icon: const Icon(Icons.add, size: 17),
            label: const Text('Novo Grupo'),
            onPressed: () => _createOrRenameGroup(ws),
          ),
        ],
      ),
      content: SizedBox(
        width: 720,
        height: (MediaQuery.sizeOf(context).height * 0.72).clamp(320.0, 560.0),
        child: Column(
          children: [
            // Barra de seleção de grupos (+ Sem grupo)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final g in groups) ...[
                    ChoiceChip(
                      selected: _selectedGroupId == g.id,
                      label: Text(
                        '${g.name} (${membersByGroup[g.id]?.length ?? 0})',
                      ),
                      onSelected: (_) =>
                          setState(() => _selectedGroupId = g.id),
                    ),
                    const SizedBox(width: 6),
                  ],
                  ChoiceChip(
                    selected: _selectedGroupId == null,
                    label: Text('Sem grupo (${ungrouped.length})'),
                    onSelected: (_) => setState(() => _selectedGroupId = null),
                  ),
                ],
              ),
            ),
            const Divider(height: 16),

            // Painel do Superintendente & Ajudante do grupo selecionado
            if (activeGroup != null) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.primaryBlue.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppTheme.primaryBlue.withValues(alpha: 0.25),
                  ),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            activeGroup.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14.5,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Renomear grupo',
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: () =>
                              _createOrRenameGroup(ws, existing: activeGroup),
                        ),
                        IconButton(
                          tooltip: 'Excluir grupo',
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 18,
                            color: Colors.redAccent,
                          ),
                          onPressed: () => _confirmDeleteGroup(activeGroup),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        SizedBox(
                          width: 280,
                          child: DropdownButtonFormField<int?>(
                            key: ValueKey(
                              'sup_${activeGroup.id}_${activeGroup.overseerId}',
                            ),
                            initialValue:
                                activePubs.any(
                                  (p) => p.id == activeGroup.overseerId,
                                )
                                ? activeGroup.overseerId
                                : null,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Superintendente do Grupo',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            items: [
                              const DropdownMenuItem<int?>(
                                value: null,
                                child: Text('— Nenhum —'),
                              ),
                              for (final p in activePubs)
                                DropdownMenuItem<int?>(
                                  value: p.id,
                                  child: Text(
                                    p.fullName,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) async {
                              await repo.upsertFsGroup(
                                activeGroup.copyWith(
                                  overseerId: v,
                                  clearOverseerId: v == null,
                                ),
                              );
                            },
                          ),
                        ),
                        SizedBox(
                          width: 280,
                          child: DropdownButtonFormField<int?>(
                            key: ValueKey(
                              'ast_${activeGroup.id}_${activeGroup.assistantId}',
                            ),
                            initialValue:
                                activePubs.any(
                                  (p) => p.id == activeGroup.assistantId,
                                )
                                ? activeGroup.assistantId
                                : null,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Ajudante do Grupo',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            items: [
                              const DropdownMenuItem<int?>(
                                value: null,
                                child: Text('— Nenhum —'),
                              ),
                              for (final p in activePubs)
                                DropdownMenuItem<int?>(
                                  value: p.id,
                                  child: Text(
                                    p.fullName,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) async {
                              await repo.upsertFsGroup(
                                activeGroup.copyWith(
                                  assistantId: v,
                                  clearAssistantId: v == null,
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],

            TextField(
              controller: _searchCtrl,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: 'Filtrar publicadores...',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),

            // Lista de publicadores com seletor de grupo em 1 toque
            Expanded(
              child: currentMembers.isEmpty
                  ? const Center(
                      child: Text(
                        'Nenhum publicador neste filtro.',
                        style: TextStyle(color: Colors.grey),
                      ),
                    )
                  : ListView.separated(
                      itemCount: currentMembers.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (ctx, i) {
                        final p = currentMembers[i];
                        final isSup = activeGroup?.overseerId == p.id;
                        final isAst = activeGroup?.assistantId == p.id;
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          leading: CircleAvatar(
                            radius: 15,
                            backgroundColor: isSup
                                ? AppTheme.primaryBlue
                                : (isAst
                                      ? AppTheme.accentTeal
                                      : Colors.blueGrey.withValues(alpha: 0.2)),
                            child: Text(
                              isSup
                                  ? 'S'
                                  : (isAst
                                        ? 'A'
                                        : (p.firstname.isNotEmpty
                                              ? p.firstname[0].toUpperCase()
                                              : '?')),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: (isSup || isAst) ? Colors.white : null,
                              ),
                            ),
                          ),
                          title: Text(
                            p.fullName,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            [
                              if (isSup) 'Superintendente',
                              if (isAst) 'Ajudante',
                              if (p.isElder) 'Ancião',
                              if (p.isMs) 'Servo Min.',
                              if (p.isRegularPioneer) 'Pion. Reg.',
                              if (p.isSpecialPioneer) 'Pion. Esp.',
                            ].join(' · '),
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: DropdownButton<int?>(
                            value: _selectedGroupId,
                            underline: const SizedBox.shrink(),
                            isDense: true,
                            items: [
                              for (final g in groups)
                                DropdownMenuItem<int?>(
                                  value: g.id,
                                  child: Text(
                                    'Mover: ${g.name}',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              const DropdownMenuItem<int?>(
                                value: null,
                                child: Text(
                                  'Sem grupo',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                            onChanged: (targetGid) async {
                              if (targetGid == _selectedGroupId) return;
                              await repo.setPublisherGroup(
                                publisherId: p.id,
                                groupId: targetGid,
                              );
                            },
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
      ],
    );
  }
}

/// Diálogo com opções para exportar o relatório completo de publicadores em PDF.
Future<void> showPublishersPdfExportDialog(
  BuildContext context,
  HourglassWorkspace ws,
) async {
  var includeInactive = true;
  var includeMovedOut = true;
  var includeEmergency = true;
  var includeDates = true;
  var includeNotes = true;
  int? onlyGroupId;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: const Text('Relatório PDF de Publicadores'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int?>(
                  initialValue: onlyGroupId,
                  decoration: const InputDecoration(
                    labelText: 'Escopo',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('Todos os grupos e sem grupo'),
                    ),
                    for (final g in ws.resolvedFsGroups)
                      DropdownMenuItem<int?>(value: g.id, child: Text(g.name)),
                  ],
                  onChanged: (v) => setD(() => onlyGroupId = v),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Incluir contatos de emergência'),
                  value: includeEmergency,
                  onChanged: (v) => setD(() => includeEmergency = v ?? true),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Incluir nascimento e batismo'),
                  value: includeDates,
                  onChanged: (v) => setD(() => includeDates = v ?? true),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Incluir tags e observações'),
                  value: includeNotes,
                  onChanged: (v) => setD(() => includeNotes = v ?? true),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Incluir inativos'),
                  value: includeInactive,
                  onChanged: (v) => setD(() => includeInactive = v ?? true),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Incluir mudaram-se / desligados'),
                  value: includeMovedOut,
                  onChanged: (v) => setD(() => includeMovedOut = v ?? true),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
            label: const Text('Gerar PDF'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    final bytes =
        await HourglassPublishersPdfService.generatePublishersDirectoryPdf(
          ws,
          includeInactive: includeInactive,
          includeMovedOut: includeMovedOut,
          includeEmergencyContacts: includeEmergency,
          includeDates: includeDates,
          includeNotesAndTags: includeNotes,
          onlyGroupId: onlyGroupId,
        );
    await BinaryFileSaver.saveBytes(
      fileName: 'relatorio_publicadores_completo.pdf',
      bytes: bytes,
      mimeType: 'application/pdf',
      dialogTitle: 'Salvar Relatório de Publicadores',
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('PDF completo de publicadores gerado com sucesso!'),
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erro ao gerar PDF: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }
}
