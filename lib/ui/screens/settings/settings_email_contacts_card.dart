part of '../settings_screen.dart';

extension _SettingsEmailContactsCard on _SettingsScreenState {
  Widget _buildEmailContactsRegistryCard(bool isDark) {
    final db = ref.read(repositoryProvider).db;
    return Card(
      child: ExpansionTile(
        leading: const Icon(
          Icons.contacts_outlined,
          color: AppTheme.accentTeal,
        ),
        title: const Text(
          'Registro de Contatos de E-mail',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
        subtitle: const Text(
          'Gerencie nomes, e-mails, etiquetas e sugestões de destinatários',
          style: TextStyle(fontSize: 12),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: FutureBuilder<List<EmailContact>>(
              future: EmailContactsManager.loadSavedContacts(db),
              builder: (ctx, snapshot) {
                final contacts = snapshot.data ?? [];
                return _EmailContactsRegistryContent(
                  contacts: contacts,
                  isDark: isDark,
                  onManageAll: () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => const EmailContactsScreen(),
                      ),
                    );
                    if (mounted) _updateState(() {});
                  },
                  onAdd: () => _showEmailContactDialog(db),
                  onEdit: (c) => _showEmailContactDialog(db, existing: c),
                  onDelete: (c) async {
                    await EmailContactsManager.deleteContact(db, c.email);
                    if (mounted) {
                      _updateState(() {});
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Contato "${c.name.isNotEmpty ? c.name : c.email}" removido.',
                          ),
                        ),
                      );
                    }
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showEmailContactDialog(
    AppDatabase db, {
    EmailContact? existing,
  }) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _EmailContactFormDialog(db: db, existing: existing),
    );
    if (saved == true && mounted) {
      _updateState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            existing != null
                ? 'Contato atualizado com sucesso.'
                : 'Contato salvo com sucesso.',
          ),
        ),
      );
    }
  }
}

class _EmailContactsRegistryContent extends StatefulWidget {
  final List<EmailContact> contacts;
  final bool isDark;
  final VoidCallback onManageAll;
  final VoidCallback onAdd;
  final ValueChanged<EmailContact> onEdit;
  final ValueChanged<EmailContact> onDelete;

  const _EmailContactsRegistryContent({
    required this.contacts,
    required this.isDark,
    required this.onManageAll,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  State<_EmailContactsRegistryContent> createState() =>
      _EmailContactsRegistryContentState();
}

class _EmailContactsRegistryContentState
    extends State<_EmailContactsRegistryContent> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.contacts
        : widget.contacts.where((c) {
            return c.name.toLowerCase().contains(q) ||
                c.email.toLowerCase().contains(q) ||
                c.tags.any((t) => t.toLowerCase().contains(q));
          }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '${widget.contacts.length} contato(s)',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: widget.isDark
                    ? const Color(0xFF94A3B8)
                    : AppTheme.textMuted,
              ),
            ),
            const Spacer(),
            OutlinedButton.icon(
              key: const Key('btn_open_email_contacts_manager'),
              icon: const Icon(Icons.manage_accounts_outlined, size: 16),
              label: const Text('Gerenciar & Etiquetas'),
              onPressed: widget.onManageAll,
            ),
          ],
        ),
        if (widget.contacts.length > 4) ...[
          const SizedBox(height: 8),
          TextField(
            key: const Key('input_settings_contacts_search'),
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'Filtrar contato por nome, e-mail ou tag...',
              prefixIcon: const Icon(Icons.search, size: 18),
              suffixIcon: _searchCtrl.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 16),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() {});
                      },
                    )
                  : null,
              isDense: true,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
        const SizedBox(height: 8),
        if (widget.contacts.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Nenhum contato registrado ainda. Novos remetentes de e-mails recebidos serão salvos aqui automaticamente.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          )
        else if (filtered.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Nenhum contato corresponde ao filtro.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          )
        else
          ...filtered.map((c) {
            return ListTile(
              key: ValueKey('settings_contact_tile_${c.email}'),
              contentPadding: EdgeInsets.zero,
              onTap: () => widget.onEdit(c),
              leading: CircleAvatar(
                backgroundColor: AppTheme.accentTeal.withValues(alpha: 0.15),
                child: const Icon(
                  Icons.person,
                  color: AppTheme.accentTeal,
                  size: 20,
                ),
              ),
              title: Text(
                c.name.isNotEmpty ? c.name : c.email,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(c.email, style: const TextStyle(fontSize: 12)),
                  if (c.tags.isNotEmpty)
                    Text(
                      c.tags.map((t) => '#$t').join('  '),
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.accentTeal,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                ],
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: ValueKey('btn_settings_edit_contact_${c.email}'),
                    tooltip: 'Editar contato',
                    icon: const Icon(
                      Icons.edit_outlined,
                      color: AppTheme.accentTeal,
                      size: 20,
                    ),
                    onPressed: () => widget.onEdit(c),
                  ),
                  IconButton(
                    key: ValueKey('btn_settings_delete_contact_${c.email}'),
                    tooltip: 'Excluir contato',
                    icon: const Icon(
                      Icons.delete_outline,
                      color: Colors.redAccent,
                      size: 20,
                    ),
                    onPressed: () => widget.onDelete(c),
                  ),
                ],
              ),
            );
          }),
        const SizedBox(height: 12),
        ElevatedButton.icon(
          key: const Key('btn_settings_add_email_contact'),
          icon: const Icon(Icons.person_add, size: 18),
          label: const Text('Adicionar Contato Manualmente'),
          onPressed: widget.onAdd,
        ),
      ],
    );
  }
}

class _EmailContactFormDialog extends StatefulWidget {
  final AppDatabase db;
  final EmailContact? existing;

  const _EmailContactFormDialog({required this.db, this.existing});

  @override
  State<_EmailContactFormDialog> createState() =>
      _EmailContactFormDialogState();
}

class _EmailContactFormDialogState extends State<_EmailContactFormDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _tagsCtrl;
  String? _validationError;
  bool _saving = false;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existing?.name ?? '');
    _emailCtrl = TextEditingController(text: widget.existing?.email ?? '');
    _tagsCtrl = TextEditingController(
      text: widget.existing?.tags.join(', ') ?? '',
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _tagsCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        _isEditing ? 'Editar Contato de E-mail' : 'Novo Contato de E-mail',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('input_settings_contact_name'),
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Nome / Apelido do Contato',
                hintText: 'Ex: João Silva',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('input_settings_contact_email'),
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Endereço de E-mail *',
                hintText: 'nome@exemplo.com',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('input_settings_contact_tags'),
              controller: _tagsCtrl,
              decoration: const InputDecoration(
                labelText: 'Etiquetas (separadas por vírgula)',
                hintText: 'Ex: Congregação, Família',
              ),
            ),
            if (_validationError != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _validationError!,
                  style: const TextStyle(
                    color: Colors.redAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const Key('btn_settings_save_email_contact'),
          onPressed: _saving
              ? null
              : () async {
                  final em = _emailCtrl.text.trim();
                  if (em.isEmpty || !em.contains('@')) {
                    setState(() {
                      _validationError =
                          'Informe um endereço de e-mail válido.';
                    });
                    return;
                  }
                  final navigator = Navigator.of(context);
                  setState(() => _saving = true);
                  final tags = _tagsCtrl.text
                      .split(',')
                      .map((t) => t.trim().replaceAll('#', ''))
                      .where((t) => t.isNotEmpty)
                      .toList();

                  if (_isEditing) {
                    await EmailContactsManager.updateContact(
                      widget.db,
                      oldEmail: widget.existing!.email,
                      newEmail: em,
                      name: _nameCtrl.text.trim(),
                      tags: tags,
                    );
                  } else {
                    await EmailContactsManager.saveContact(
                      widget.db,
                      email: em,
                      name: _nameCtrl.text.trim(),
                      source: 'manual',
                      tags: tags,
                    );
                  }
                  if (mounted) navigator.pop(true);
                },
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}
