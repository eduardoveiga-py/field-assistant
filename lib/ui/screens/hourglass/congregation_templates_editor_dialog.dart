import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../../core/app_theme.dart';
import '../../../finance/finance_currency_input_formatter.dart';
import '../../../finance/finance_models.dart';
import '../../../hourglass/congregation_accounts_models.dart';
import '../../../hourglass/congregation_official_templates.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../official_docs/official_doc_fonts.dart';
import '../../../official_docs/official_doc_models.dart';
import '../../../official_docs/official_logo_examples.dart';
import '../../../pdf/saved_signatures_store.dart';

/// Resultado do Estúdio de Modelos & Timbre das Contas (S-27b).
class CongregationTemplateStudioResult {
  final CongregationLetterheadConfig letterhead;
  final List<CongregationLetterheadConfig> letterheadProfiles;
  final List<CongregationDocTemplate> customTemplates;
  final Map<String, Map<String, dynamic>> templateOverrides;
  final CongregationDocTemplate? generateTemplate;
  final bool openSignatureEditorAfter;
  final String donorName;
  final int donorAmountCents;
  final String auditorName;
  final String customNotes;
  final String customDateBr;

  const CongregationTemplateStudioResult({
    required this.letterhead,
    required this.letterheadProfiles,
    required this.customTemplates,
    required this.templateOverrides,
    this.generateTemplate,
    this.openSignatureEditorAfter = false,
    this.donorName = '',
    this.donorAmountCents = 0,
    this.auditorName = '',
    this.customNotes = '',
    this.customDateBr = '',
  });
}

/// Janela completa para **gerenciar separadamente Modelos (texto/seção) e Timbres (visual/cores/fontes/selo/logo/assinaturas)**
/// dos 10 modelos oficiais S-27b e **criar/editar/duplicar/excluir** novos modelos e timbres.
Future<CongregationTemplateStudioResult?> showCongregationTemplatesStudioDialog(
  BuildContext context, {
  required CongregationAccountsState state,
  required HourglassCongregation congregation,
  required List<SavedSignature> savedSignatures,
  String? initialTemplateId,
  String? initialLetterheadProfileId,
  int initialTabIndex = 0,
  String? initialDateBr,
  String? initialDonorName,
  int? initialDonorAmountCents,
  String? initialAuditorName,
  String? initialCustomNotes,
  bool isUpdatingExistingDoc = false,
  String? updatingFileName,
}) {
  return showDialog<CongregationTemplateStudioResult>(
    context: context,
    builder: (_) => _CongregationTemplatesStudioDialog(
      state: state,
      congregation: congregation,
      savedSignatures: savedSignatures,
      initialTemplateId: initialTemplateId,
      initialLetterheadProfileId: initialLetterheadProfileId,
      initialTabIndex: initialTabIndex,
      initialDateBr: initialDateBr,
      initialDonorName: initialDonorName,
      initialDonorAmountCents: initialDonorAmountCents,
      initialAuditorName: initialAuditorName,
      initialCustomNotes: initialCustomNotes,
      isUpdatingExistingDoc: isUpdatingExistingDoc,
      updatingFileName: updatingFileName,
    ),
  );
}

class _CongregationTemplatesStudioDialog extends StatefulWidget {
  final CongregationAccountsState state;
  final HourglassCongregation congregation;
  final List<SavedSignature> savedSignatures;
  final String? initialTemplateId;
  final String? initialLetterheadProfileId;
  final int initialTabIndex;
  final String? initialDateBr;
  final String? initialDonorName;
  final int? initialDonorAmountCents;
  final String? initialAuditorName;
  final String? initialCustomNotes;
  final bool isUpdatingExistingDoc;
  final String? updatingFileName;

  const _CongregationTemplatesStudioDialog({
    required this.state,
    required this.congregation,
    required this.savedSignatures,
    this.initialTemplateId,
    this.initialLetterheadProfileId,
    this.initialTabIndex = 0,
    this.initialDateBr,
    this.initialDonorName,
    this.initialDonorAmountCents,
    this.initialAuditorName,
    this.initialCustomNotes,
    this.isUpdatingExistingDoc = false,
    this.updatingFileName,
  });

  @override
  State<_CongregationTemplatesStudioDialog> createState() =>
      _CongregationTemplatesStudioDialogState();
}

class _CongregationTemplatesStudioDialogState
    extends State<_CongregationTemplatesStudioDialog>
    with SingleTickerProviderStateMixin {
  final Uuid _uuid = const Uuid();
  late final TabController _tabController;

  late List<CongregationLetterheadConfig> _letterheads;
  late String _selectedLetterheadId;
  late List<CongregationDocTemplate> _builtIns;
  late List<CongregationDocTemplate> _customs;
  late Map<String, Map<String, dynamic>> _overrides;
  late String _selectedId;

  // Controllers do modelo selecionado
  late final TextEditingController _titleCtrl;
  late final TextEditingController _sectionRefCtrl;
  late final TextEditingController _refSubjCtrl;
  late final TextEditingController _recipientCtrl;
  late final TextEditingController _bodyCtrl;

  // Controllers do timbre selecionado
  late final TextEditingController _lhLabelCtrl;
  late final TextEditingController _topSubCtrl;
  late final TextEditingController _mainTitleCtrl;
  late final TextEditingController _addr1Ctrl;
  late final TextEditingController _addr2Ctrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _footerCtrl;
  late final TextEditingController _badgeTitleCtrl;
  late final TextEditingController _badgeValueCtrl;
  late final TextEditingController _primaryHexCtrl;
  late final TextEditingController _accentHexCtrl;
  late final TextEditingController _sigGroupCtrl;

  // Campos de preenchimento rápido para geração
  final TextEditingController _donorCtrl = TextEditingController();
  final TextEditingController _donorValCtrl = TextEditingController();
  final TextEditingController _auditorCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();
  late final TextEditingController _dateCtrl;

  static const _colorSwatches = [
    '#1E3A5F',
    '#1D4ED8',
    '#0F766E',
    '#134E4A',
    '#581C2E',
    '#9F1239',
    '#3F2E21',
    '#B4832E',
    '#0F172A',
    '#475569',
    '#2563EB',
    '#0D9488',
  ];

  CongregationLetterheadConfig get _letterhead {
    final hit = _letterheads
        .where((p) => p.id == _selectedLetterheadId)
        .firstOrNull;
    return hit ?? _letterheads.first;
  }

  set _letterhead(CongregationLetterheadConfig next) {
    _letterheads = [
      for (final p in _letterheads) p.id == _selectedLetterheadId ? next : p,
    ];
  }

  void _loadLetterheadIntoControllers() {
    final lh = _letterhead;
    _lhLabelCtrl.text = lh.label;
    _topSubCtrl.text = lh.topSubtitle;
    _mainTitleCtrl.text = lh.mainTitle;
    _addr1Ctrl.text = lh.addressLine1;
    _addr2Ctrl.text = lh.addressLine2;
    _phoneCtrl.text = lh.contactPhone;
    _emailCtrl.text = lh.contactEmail;
    _footerCtrl.text = lh.footerNote;
    _badgeTitleCtrl.text = lh.badgeTitle;
    _badgeValueCtrl.text = lh.badgeValue;
    _primaryHexCtrl.text = lh.primaryColorHex;
    _accentHexCtrl.text = lh.accentColorHex;
    _sigGroupCtrl.text = lh.signatureGroupTitle;
  }

  void _createNewLetterhead() {
    _persistCurrentControllersIntoModel();
    final created = _letterhead.copyWith(
      id: 'lh_${_uuid.v4().substring(0, 8)}',
      label: 'Novo Timbre ${_letterheads.length + 1}',
    );
    setState(() {
      _letterheads = [..._letterheads, created];
      _selectedLetterheadId = created.id;
      _loadLetterheadIntoControllers();
    });
  }

  void _duplicateSelectedLetterhead() {
    _persistCurrentControllersIntoModel();
    final dup = _letterhead.copyWith(
      id: 'lh_${_uuid.v4().substring(0, 8)}',
      label: '${_letterhead.label} (Cópia)',
    );
    setState(() {
      _letterheads = [..._letterheads, dup];
      _selectedLetterheadId = dup.id;
      _loadLetterheadIntoControllers();
    });
  }

  void _deleteSelectedLetterhead() {
    if (_letterheads.length <= 1) return;
    setState(() {
      _letterheads = _letterheads
          .where((p) => p.id != _selectedLetterheadId)
          .toList();
      _selectedLetterheadId = _letterheads.first.id;
      _loadLetterheadIntoControllers();
    });
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 2),
    );
    _letterheads = CongregationOfficialTemplates.resolveLetterheadProfiles(
      widget.state,
    );
    _selectedLetterheadId =
        (widget.initialLetterheadProfileId != null &&
            _letterheads.any((p) => p.id == widget.initialLetterheadProfileId))
        ? widget.initialLetterheadProfileId!
        : _letterheads.first.id;

    if (_letterhead.signers.isEmpty) {
      _letterhead = _letterhead.copyWith(
        signers: [
          SignerSlot(
            name: widget.state.coordinatorName.trim().isNotEmpty
                ? widget.state.coordinatorName.trim()
                : 'Coordenador',
            role: 'Coordenador do Corpo de Anciãos',
          ),
          SignerSlot(
            name: widget.state.autoSecretaryName.isNotEmpty
                ? widget.state.autoSecretaryName
                : 'Secretário',
            role: 'Secretário',
          ),
        ],
      );
    }

    _overrides = {
      for (final e in widget.state.templateOverridesJson.entries)
        e.key: Map<String, dynamic>.from(e.value),
    };
    _builtIns = CongregationOfficialTemplates.defaultBuiltInTemplates().map((
      def,
    ) {
      final ov = _overrides[def.id];
      return ov != null
          ? CongregationDocTemplate.fromJson(
              ov,
              isBuiltIn: true,
              isOverridden: true,
            )
          : def;
    }).toList();
    _customs = widget.state.customTemplatesJson
        .map((raw) => CongregationDocTemplate.fromJson(raw, isBuiltIn: false))
        .where((t) => t.id.isNotEmpty)
        .toList();

    final all = _allTemplates;
    _selectedId =
        (widget.initialTemplateId != null &&
            all.any((t) => t.id == widget.initialTemplateId))
        ? widget.initialTemplateId!
        : all.first.id;

    _titleCtrl = TextEditingController();
    _sectionRefCtrl = TextEditingController();
    _refSubjCtrl = TextEditingController();
    _recipientCtrl = TextEditingController();
    _bodyCtrl = TextEditingController();
    _loadSelectedIntoControllers();

    _lhLabelCtrl = TextEditingController(text: _letterhead.label);
    _topSubCtrl = TextEditingController(text: _letterhead.topSubtitle);
    _mainTitleCtrl = TextEditingController(text: _letterhead.mainTitle);
    _addr1Ctrl = TextEditingController(text: _letterhead.addressLine1);
    _addr2Ctrl = TextEditingController(text: _letterhead.addressLine2);
    _phoneCtrl = TextEditingController(text: _letterhead.contactPhone);
    _emailCtrl = TextEditingController(text: _letterhead.contactEmail);
    _footerCtrl = TextEditingController(text: _letterhead.footerNote);
    _badgeTitleCtrl = TextEditingController(text: _letterhead.badgeTitle);
    _badgeValueCtrl = TextEditingController(text: _letterhead.badgeValue);
    _primaryHexCtrl = TextEditingController(text: _letterhead.primaryColorHex);
    _accentHexCtrl = TextEditingController(text: _letterhead.accentColorHex);
    _sigGroupCtrl = TextEditingController(
      text: _letterhead.signatureGroupTitle,
    );
    _donorCtrl.text = widget.initialDonorName ?? '';
    if ((widget.initialDonorAmountCents ?? 0) > 0) {
      _donorValCtrl.text = BrazilCurrencyInputFormatter.formatCentsForInput(
        widget.initialDonorAmountCents!,
      );
    }
    _auditorCtrl.text = widget.initialAuditorName ?? '';
    _notesCtrl.text = widget.initialCustomNotes ?? '';
    final now = DateTime.now();
    _dateCtrl = TextEditingController(
      text:
          (widget.initialDateBr != null &&
              widget.initialDateBr!.trim().isNotEmpty)
          ? widget.initialDateBr!.trim()
          : '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}',
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    _titleCtrl.dispose();
    _sectionRefCtrl.dispose();
    _refSubjCtrl.dispose();
    _recipientCtrl.dispose();
    _bodyCtrl.dispose();
    _lhLabelCtrl.dispose();
    _topSubCtrl.dispose();
    _mainTitleCtrl.dispose();
    _addr1Ctrl.dispose();
    _addr2Ctrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _footerCtrl.dispose();
    _badgeTitleCtrl.dispose();
    _badgeValueCtrl.dispose();
    _primaryHexCtrl.dispose();
    _accentHexCtrl.dispose();
    _sigGroupCtrl.dispose();
    _donorCtrl.dispose();
    _donorValCtrl.dispose();
    _auditorCtrl.dispose();
    _notesCtrl.dispose();
    _dateCtrl.dispose();
    super.dispose();
  }

  List<CongregationDocTemplate> get _allTemplates => [
    ..._builtIns,
    ..._customs,
  ];

  CongregationDocTemplate get _selectedTemplate =>
      _allTemplates.where((t) => t.id == _selectedId).firstOrNull ??
      _allTemplates.first;

  void _loadSelectedIntoControllers() {
    final t = _selectedTemplate;
    _titleCtrl.text = t.title;
    _sectionRefCtrl.text = t.sectionRef;
    _refSubjCtrl.text = t.referenceSubject;
    _recipientCtrl.text = t.recipientLine;
    _bodyCtrl.text = t.bodyMarkup;
  }

  void _persistCurrentControllersIntoModel() {
    final cur = _selectedTemplate;
    final updated = cur.copyWith(
      title: _titleCtrl.text.trim().isEmpty
          ? cur.title
          : _titleCtrl.text.trim(),
      sectionRef: _sectionRefCtrl.text.trim(),
      referenceSubject: _refSubjCtrl.text.trim(),
      recipientLine: _recipientCtrl.text.trim(),
      bodyMarkup: _bodyCtrl.text,
      isOverridden: cur.isBuiltIn ? true : cur.isOverridden,
    );
    _replaceTemplate(updated);
    _letterhead = _letterhead.copyWith(
      label: _lhLabelCtrl.text.trim().isEmpty
          ? _letterhead.label
          : _lhLabelCtrl.text.trim(),
      topSubtitle: _topSubCtrl.text,
      mainTitle: _mainTitleCtrl.text,
      addressLine1: _addr1Ctrl.text,
      addressLine2: _addr2Ctrl.text,
      contactPhone: _phoneCtrl.text.trim(),
      contactEmail: _emailCtrl.text.trim(),
      footerNote: _footerCtrl.text,
      badgeTitle: _badgeTitleCtrl.text.trim().isEmpty
          ? 'CONG.'
          : _badgeTitleCtrl.text.trim(),
      badgeValue: _badgeValueCtrl.text.trim(),
      primaryColorHex: _normalizeHex(
        _primaryHexCtrl.text,
        _letterhead.primaryColorHex,
      ),
      accentColorHex: _normalizeHex(
        _accentHexCtrl.text,
        _letterhead.accentColorHex,
      ),
      signatureGroupTitle: _sigGroupCtrl.text,
    );
  }

  void _replaceTemplate(CongregationDocTemplate updated) {
    if (updated.isBuiltIn) {
      _builtIns = [for (final t in _builtIns) t.id == updated.id ? updated : t];
      _overrides[updated.id] = updated.toJson();
    } else {
      _customs = [for (final t in _customs) t.id == updated.id ? updated : t];
    }
  }

  String _normalizeHex(String raw, String fallback) {
    final clean = raw.trim().replaceFirst('#', '').toUpperCase();
    if (RegExp(r'^[0-9A-F]{6}$').hasMatch(clean)) return '#$clean';
    return fallback;
  }

  Color _colorFromHex(String raw, Color fallback) {
    final clean = raw.trim().replaceFirst('#', '');
    if (clean.length != 6) return fallback;
    final val = int.tryParse(clean, radix: 16);
    if (val == null) return fallback;
    return Color(0xFF000000 | val);
  }

  void _createNewTemplate() {
    _persistCurrentControllersIntoModel();
    final newTpl = CongregationDocTemplate(
      id: 'custom_${_uuid.v4().substring(0, 8)}',
      title: 'Novo Modelo S-27b',
      sectionRef: 'Personalizado',
      targetSlotKey: 'despesas',
      targetScope: AccountFolderScope.currentMonth,
      referenceSubject: 'Documento — {MES}',
      recipientLine: 'Pasta de Contas ({MES})',
      bodyMarkup:
          'A Congregação **{CONGREGACAO}** ({NUMERO}) registra em **{DATA}**:\n\n'
          '- Escreva aqui o texto do seu modelo.\n'
          '{OBSERVACOES}',
      isBuiltIn: false,
    );
    setState(() {
      _customs = [..._customs, newTpl];
      _selectedId = newTpl.id;
      _loadSelectedIntoControllers();
    });
  }

  void _duplicateSelectedTemplate() {
    _persistCurrentControllersIntoModel();
    final cur = _selectedTemplate;
    final dup = cur.copyWith(
      id: 'custom_${_uuid.v4().substring(0, 8)}',
      title: '${cur.title} (Cópia)',
      isBuiltIn: false,
      isOverridden: false,
    );
    setState(() {
      _customs = [..._customs, dup];
      _selectedId = dup.id;
      _loadSelectedIntoControllers();
    });
  }

  void _restoreOrDeleteSelected() {
    final cur = _selectedTemplate;
    if (cur.isBuiltIn) {
      final def = CongregationOfficialTemplates.defaultBuiltInTemplates()
          .where((d) => d.id == cur.id)
          .firstOrNull;
      if (def == null) return;
      setState(() {
        _overrides.remove(cur.id);
        _builtIns = [for (final t in _builtIns) t.id == cur.id ? def : t];
        _loadSelectedIntoControllers();
      });
    } else {
      setState(() {
        _customs = _customs.where((t) => t.id != cur.id).toList();
        _selectedId = _builtIns.first.id;
        _loadSelectedIntoControllers();
      });
    }
  }

  void _insertPlaceholder(String placeholder) {
    final text = _bodyCtrl.text;
    final sel = _bodyCtrl.selection;
    final pos = sel.isValid ? sel.start : text.length;
    final next = text.replaceRange(
      pos,
      sel.isValid ? sel.end : pos,
      placeholder,
    );
    _bodyCtrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: pos + placeholder.length),
    );
  }

  void _finish({bool generate = false, bool signAfter = false}) {
    _persistCurrentControllersIntoModel();
    Navigator.pop(
      context,
      CongregationTemplateStudioResult(
        letterhead: _letterhead,
        letterheadProfiles: _letterheads,
        customTemplates: _customs,
        templateOverrides: _overrides,
        generateTemplate: generate ? _selectedTemplate : null,
        openSignatureEditorAfter: signAfter,
        donorName: _donorCtrl.text.trim(),
        donorAmountCents: FinanceFormatters.parseCents(_donorValCtrl.text),
        auditorName: _auditorCtrl.text.trim(),
        customNotes: _notesCtrl.text.trim(),
        customDateBr: _dateCtrl.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tpl = _selectedTemplate;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 740),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 6),
              child: Row(
                children: [
                  const Icon(Icons.style_outlined, color: AppTheme.primaryBlue),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Estúdio de Modelos, Timbre & Assinaturas (S-27b)',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (widget.updatingFileName != null &&
                            widget.updatingFileName!.isNotEmpty)
                          Text(
                            'Atualizando arquivo: ${widget.updatingFileName}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.primaryBlue,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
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
            ),
            TabBar(
              controller: _tabController,
              tabs: const [
                Tab(
                  icon: Icon(Icons.article_outlined, size: 17),
                  text: 'Modelo & Texto',
                ),
                Tab(
                  icon: Icon(Icons.palette_outlined, size: 17),
                  text: 'Timbre, Cores & Fontes',
                ),
                Tab(
                  icon: Icon(Icons.draw_outlined, size: 17),
                  text: 'Assinaturas (Cartas & Atas)',
                ),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildTemplateTab(tpl),
                  _buildLetterheadTab(),
                  _buildSignaturesTab(),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.save_outlined, size: 16),
                    label: const Text('Salvar alterações'),
                    onPressed: () => _finish(generate: false),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.draw_outlined, size: 16),
                    label: const Text('Gerar & Assinar'),
                    onPressed: () => _finish(generate: true, signAfter: true),
                  ),
                  FilledButton.icon(
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                    label: Text(
                      widget.isUpdatingExistingDoc
                          ? 'Atualizar PDF'
                          : 'Salvar & Gerar PDF',
                    ),
                    onPressed: () => _finish(generate: true),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTemplateTab(CongregationDocTemplate tpl) {
    final slotOptions = tpl.targetScope == AccountFolderScope.permanent
        ? CongregationAccountsState.permanentSlots
        : CongregationAccountsState.monthlySlots;
    final currentSlotKey = slotOptions.any((s) => s.key == tpl.targetSlotKey)
        ? tpl.targetSlotKey
        : slotOptions.first.key;

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.tonalIcon(
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Novo modelo'),
              onPressed: _createNewTemplate,
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.copy, size: 15),
              label: const Text('Duplicar'),
              onPressed: _duplicateSelectedTemplate,
            ),
            if (!tpl.isBuiltIn || tpl.isOverridden)
              TextButton.icon(
                icon: Icon(
                  tpl.isBuiltIn ? Icons.restore : Icons.delete_outline,
                  size: 16,
                  color: tpl.isBuiltIn ? Colors.amber : Colors.redAccent,
                ),
                label: Text(
                  tpl.isBuiltIn ? 'Restaurar padrão' : 'Excluir modelo',
                ),
                onPressed: _restoreOrDeleteSelected,
              ),
          ],
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          initialValue: _selectedId,
          decoration: InputDecoration(
            labelText:
                'Selecionar modelo (${_allTemplates.length} disponíveis)',
            isDense: true,
          ),
          items: [
            for (final t in _allTemplates)
              DropdownMenuItem(
                value: t.id,
                child: Text(
                  '${t.isBuiltIn ? '[S-27b]' : '[Meu]'} ${t.title} (${t.sectionRef})'
                  '${t.isOverridden ? ' *' : ''}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (id) {
            if (id == null) return;
            _persistCurrentControllersIntoModel();
            setState(() {
              _selectedId = id;
              _loadSelectedIntoControllers();
            });
          },
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: TextField(
                controller: _titleCtrl,
                decoration: const InputDecoration(
                  labelText: 'Título do modelo',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _sectionRefCtrl,
                decoration: const InputDecoration(
                  labelText: 'Ref. S-27b',
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<AccountFolderScope>(
                initialValue: tpl.targetScope,
                decoration: const InputDecoration(
                  labelText: 'Destino do arquivo',
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(
                    value: AccountFolderScope.currentMonth,
                    child: Text('Arquivo Corrente (mês)'),
                  ),
                  DropdownMenuItem(
                    value: AccountFolderScope.permanent,
                    child: Text('Aprovações Permanentes'),
                  ),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  final nextSlots = v == AccountFolderScope.permanent
                      ? CongregationAccountsState.permanentSlots
                      : CongregationAccountsState.monthlySlots;
                  setState(() {
                    _replaceTemplate(
                      tpl.copyWith(
                        targetScope: v,
                        targetSlotKey: nextSlots.first.key,
                      ),
                    );
                  });
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: currentSlotKey,
                decoration: const InputDecoration(
                  labelText: 'Pasta / Slot',
                  isDense: true,
                ),
                items: [
                  for (final s in slotOptions)
                    DropdownMenuItem(value: s.key, child: Text(s.shortCode)),
                ],
                onChanged: (k) {
                  if (k == null) return;
                  setState(() {
                    _replaceTemplate(tpl.copyWith(targetSlotKey: k));
                  });
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _refSubjCtrl,
                decoration: const InputDecoration(
                  labelText: 'Linha Ref. (cabeçalho)',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _recipientCtrl,
                decoration: const InputDecoration(
                  labelText: 'Linha A/C (destinatário)',
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const Text(
          'Campos automáticos (clique para inserir no texto):',
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final ph
                in CongregationOfficialTemplates.availablePlaceholders)
              ActionChip(
                label: Text(ph, style: const TextStyle(fontSize: 10.5)),
                visualDensity: VisualDensity.compact,
                onPressed: () => _insertPlaceholder(ph),
              ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _bodyCtrl,
          maxLines: 10,
          decoration: const InputDecoration(
            labelText: 'Texto do documento (suporta **negrito**, *itálico*, ## Título, - item, ---)',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 10),
        if (tpl.id == 'builtin_cartaAgradecimentoDoador') ...[
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _donorCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Doador ({DOADOR})',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _donorValCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: const [BrazilCurrencyInputFormatter()],
                  decoration: const InputDecoration(
                    labelText: 'Valor ({VALOR_DOADOR})',
                    prefixText: 'R\$ ',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (tpl.id == 'builtin_termoAuditoriaS25b') ...[
          TextField(
            controller: _auditorCtrl,
            decoration: const InputDecoration(
              labelText: 'Irmão auditor ({AUDITOR})',
              isDense: true,
            ),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                key: ValueKey('tpl_lh_sel_$_selectedLetterheadId'),
                initialValue: _selectedLetterheadId,
                decoration: const InputDecoration(
                  labelText: 'Timbre independente (separado do modelo)',
                  isDense: true,
                ),
                items: [
                  for (final p in _letterheads)
                    DropdownMenuItem(
                      value: p.id,
                      child: Text(
                        '${p.label} · ${OfficialDocLayoutStyle.fromId(p.layoutStyleId).name}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  _persistCurrentControllersIntoModel();
                  setState(() {
                    _selectedLetterheadId = v;
                    _loadLetterheadIntoControllers();
                  });
                },
              ),
            ),
            const SizedBox(width: 6),
            TextButton.icon(
              icon: const Icon(Icons.palette_outlined, size: 16),
              label: const Text('Gerenciar'),
              onPressed: () => _tabController.animateTo(1),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _dateCtrl,
                decoration: const InputDecoration(
                  labelText: 'Data da carta / aprovação ({DATA})',
                  helperText:
                      'Mantém a data original ao apenas atualizar o texto.',
                  isDense: true,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Escolher data no calendário',
              icon: const Icon(Icons.calendar_today_outlined, size: 19),
              onPressed: () async {
                final parts = _dateCtrl.text.trim().split('/');
                DateTime init = DateTime.now();
                if (parts.length == 3) {
                  final d = int.tryParse(parts[0]);
                  final m = int.tryParse(parts[1]);
                  final y = int.tryParse(parts[2]);
                  if (d != null && m != null && y != null) {
                    init = DateTime(y, m, d);
                  }
                }
                final picked = await showDatePicker(
                  context: context,
                  initialDate: init,
                  firstDate: DateTime(2015),
                  lastDate: DateTime(2035),
                );
                if (picked != null && mounted) {
                  setState(() {
                    _dateCtrl.text =
                        '${picked.day.toString().padLeft(2, '0')}/${picked.month.toString().padLeft(2, '0')}/${picked.year}';
                  });
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _notesCtrl,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Observações extras ({OBSERVACOES})',
            isDense: true,
          ),
        ),
      ],
    );
  }

  Widget _buildLetterheadTab() {
    final primaryColor = _colorFromHex(
      _primaryHexCtrl.text,
      AppTheme.primaryBlue,
    );
    final accentColor = _colorFromHex(_accentHexCtrl.text, AppTheme.accentTeal);
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.tonalIcon(
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Novo Timbre'),
              onPressed: _createNewLetterhead,
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.copy_outlined, size: 15),
              label: const Text('Duplicar'),
              onPressed: _duplicateSelectedLetterhead,
            ),
            if (_letterheads.length > 1)
              TextButton.icon(
                icon: const Icon(
                  Icons.delete_outline,
                  size: 16,
                  color: Colors.redAccent,
                ),
                label: const Text(
                  'Excluir timbre',
                  style: TextStyle(color: Colors.redAccent),
                ),
                onPressed: _deleteSelectedLetterhead,
              ),
          ],
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          key: ValueKey('lh_profile_$_selectedLetterheadId'),
          initialValue: _selectedLetterheadId,
          decoration: const InputDecoration(
            labelText: 'Perfil de Timbre selecionado',
            isDense: true,
          ),
          items: [
            for (final p in _letterheads)
              DropdownMenuItem(value: p.id, child: Text(p.label)),
          ],
          onChanged: (v) {
            if (v == null) return;
            _persistCurrentControllersIntoModel();
            setState(() {
              _selectedLetterheadId = v;
              _loadLetterheadIntoControllers();
            });
          },
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _lhLabelCtrl,
          decoration: const InputDecoration(
            labelText: 'Nome deste timbre',
            hintText: 'Ex.: Timbre Formal / Timbre Minimalista com Logo',
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          key: ValueKey(
            'lh_style_${_selectedLetterheadId}_${_letterhead.layoutStyleId}',
          ),
          initialValue: _letterhead.layoutStyleId,
          decoration: const InputDecoration(
            labelText: 'Estilo do Timbre (mesmos 7 estilos de Cartas & Atas)',
            isDense: true,
          ),
          items: [
            for (final st in OfficialDocLayoutStyle.values)
              DropdownMenuItem(value: st.id, child: Text(st.name)),
          ],
          onChanged: (v) {
            if (v == null) return;
            final st = OfficialDocLayoutStyle.fromId(v);
            setState(() {
              _letterhead = _letterhead.copyWith(
                layoutStyleId: st.id,
                headerFontId: st.defaultHeaderFontId,
                metaFontId: st.defaultMetaFontId,
                bodyFontId: st.defaultBodyFontId,
                signatureFontId: st.defaultSignatureFontId,
                justifyBody: st.defaultJustify,
              );
            });
          },
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _topSubCtrl,
          decoration: const InputDecoration(
            labelText: 'Subtítulo superior',
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _mainTitleCtrl,
          decoration: const InputDecoration(
            labelText: 'Título principal (aceita {CONGREGACAO}, {NUMERO})',
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _addr1Ctrl,
                decoration: const InputDecoration(
                  labelText: 'Endereço linha 1 ({ENDERECO})',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _addr2Ctrl,
                decoration: const InputDecoration(
                  labelText: 'Endereço linha 2',
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _phoneCtrl,
                decoration: const InputDecoration(
                  labelText: 'Telefone ({TELEFONE} — máscara automática)',
                  hintText: 'Ex.: (16) 99343-4431',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'E-mail da congregação',
                  hintText: 'Ex.: congregacao@jwpub.org',
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _footerCtrl,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Rodapé (quebra de linha automática no PDF)',
            isDense: true,
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _badgeTitleCtrl,
                decoration: const InputDecoration(
                  labelText: 'Rótulo do selo (Executivo Min.)',
                  hintText: 'Ex.: CONG.',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _badgeValueCtrl,
                decoration: const InputDecoration(
                  labelText: 'Valor/Número abaixo do selo',
                  hintText: 'Ex.: {NUMERO} ou 154484',
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            border: Border.all(color: Colors.grey.withValues(alpha: 0.3)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Logotipo do Timbre (opcional — upload próprio ou 2 modelos base)',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  OfficialLogoExample.buildPreview(
                    logoPngBase64: _letterhead.logoPngBase64,
                    logoExampleId: _letterhead.logoExampleId,
                    primaryColorHex: _primaryHexCtrl.text,
                    accentColorHex: _accentHexCtrl.text,
                    size: 46,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.upload_outlined, size: 16),
                          label: const Text('Enviar logotipo'),
                          onPressed: () async {
                            final picked = await FilePicker.pickFiles(
                              type: FileType.image,
                            );
                            if (picked.isEmpty || !mounted) return;
                            final bytes = await picked.first.readAsBytes();
                            if (bytes.isEmpty || !mounted) return;
                            setState(() {
                              _letterhead = _letterhead.copyWith(
                                logoPngBase64: base64Encode(bytes),
                                logoExampleId: '',
                              );
                            });
                          },
                        ),
                        for (final ex in OfficialLogoExample.all)
                          ChoiceChip(
                            label: Text(
                              ex.id == OfficialLogoExample.emblemaCircularId
                                  ? 'Modelo 1: Emblema Circular'
                                  : 'Modelo 2: Monograma Moderno',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            selected:
                                _letterhead.logoPngBase64.isEmpty &&
                                _letterhead.logoExampleId == ex.id,
                            onSelected: (v) => setState(() {
                              _letterhead = _letterhead.copyWith(
                                logoPngBase64: '',
                                logoExampleId: v ? ex.id : '',
                              );
                            }),
                          ),
                        if (_letterhead.hasLogo)
                          TextButton(
                            onPressed: () => setState(() {
                              _letterhead = _letterhead.copyWith(
                                logoPngBase64: '',
                                logoExampleId: '',
                              );
                            }),
                            child: const Text('Sem logo'),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Mostrar numeração de páginas no rodapé'),
          value: _letterhead.showPageNumbers,
          onChanged: (v) => setState(
            () => _letterhead = _letterhead.copyWith(showPageNumbers: v),
          ),
        ),
        const Divider(),
        _buildColorPickerRow(
          label: 'Cor primária (hex)',
          ctrl: _primaryHexCtrl,
          preview: primaryColor,
        ),
        const SizedBox(height: 8),
        _buildColorPickerRow(
          label: 'Cor de destaque (hex)',
          ctrl: _accentHexCtrl,
          preview: accentColor,
        ),
        const Divider(),
        Row(
          children: [
            Expanded(
              child: _fontDropdown(
                label: 'Fonte do Cabeçalho',
                value: _letterhead.headerFontId,
                options: OfficialDocFonts.textFonts,
                onChanged: (v) => setState(
                  () => _letterhead = _letterhead.copyWith(headerFontId: v),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _fontDropdown(
                label: 'Fonte de Metadados',
                value: _letterhead.metaFontId,
                options: OfficialDocFonts.textFonts,
                onChanged: (v) => setState(
                  () => _letterhead = _letterhead.copyWith(metaFontId: v),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _fontDropdown(
                label: 'Fonte do Corpo',
                value: _letterhead.bodyFontId,
                options: OfficialDocFonts.textFonts,
                onChanged: (v) => setState(
                  () => _letterhead = _letterhead.copyWith(bodyFontId: v),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _fontDropdown(
                label: 'Fonte da Assinatura (cursiva)',
                value: _letterhead.signatureFontId,
                options: OfficialDocFonts.signatureFonts,
                onChanged: (v) => setState(
                  () => _letterhead = _letterhead.copyWith(signatureFontId: v),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text(
              'Tamanho do corpo: ${_letterhead.bodyFontSizePt.toStringAsFixed(1)} pt',
              style: const TextStyle(fontSize: 12.5),
            ),
            Expanded(
              child: Slider(
                min: 8.5,
                max: 13.0,
                divisions: 9,
                value: _letterhead.bodyFontSizePt.clamp(8.5, 13.0),
                onChanged: (v) => setState(
                  () => _letterhead = _letterhead.copyWith(bodyFontSizePt: v),
                ),
              ),
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Justificar parágrafos do corpo'),
          value: _letterhead.justifyBody,
          onChanged: (v) => setState(
            () => _letterhead = _letterhead.copyWith(justifyBody: v),
          ),
        ),
      ],
    );
  }

  Widget _buildColorPickerRow({
    required String label,
    required TextEditingController ctrl,
    required Color preview,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: preview,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.grey),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 170,
              child: TextField(
                controller: ctrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: label, isDense: true),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final hex in _colorSwatches)
              InkWell(
                onTap: () => setState(() => ctrl.text = hex),
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: _colorFromHex(hex, AppTheme.primaryBlue),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: ctrl.text.trim().toUpperCase() == hex
                          ? Colors.white
                          : Colors.black26,
                      width: ctrl.text.trim().toUpperCase() == hex ? 2.2 : 1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _fontDropdown({
    required String label,
    required String value,
    required List<OfficialFontOption> options,
    required ValueChanged<String> onChanged,
  }) {
    final safeVal = options.any((o) => o.id == value)
        ? value
        : options.first.id;
    return DropdownButtonFormField<String>(
      initialValue: safeVal,
      decoration: InputDecoration(labelText: label, isDense: true),
      items: [
        for (final o in options)
          DropdownMenuItem(
            value: o.id,
            child: Text(o.displayName, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }

  Widget _buildSignaturesTab() {
    final signers = List<SignerSlot>.from(_letterhead.signers);
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        const Text(
          'Bloco de assinaturas idêntico à aba Cartas & Atas: título centralizado, até 3 signatários por linha, assinatura cursiva automática ou imagem desenhada salva.',
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _sigGroupCtrl,
          decoration: const InputDecoration(
            labelText: 'Título do bloco (ex.: Pelo Corpo de Anciãos, / A Comissão de Serviço,)',
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        for (int i = 0; i < signers.length; i++)
          _SignerEditorCard(
            index: i,
            slot: signers[i],
            savedSignatures: widget.savedSignatures,
            onChanged: (next) {
              signers[i] = next;
              setState(
                () => _letterhead = _letterhead.copyWith(signers: signers),
              );
            },
            onRemove: () {
              signers.removeAt(i);
              setState(
                () => _letterhead = _letterhead.copyWith(signers: signers),
              );
            },
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.person_add_outlined, size: 17),
          label: const Text('Adicionar signatário'),
          onPressed: () {
            signers.add(const SignerSlot(name: 'Novo Irmão', role: 'Ancião'));
            setState(
              () => _letterhead = _letterhead.copyWith(signers: signers),
            );
          },
        ),
      ],
    );
  }
}

class _SignerEditorCard extends StatelessWidget {
  final int index;
  final SignerSlot slot;
  final List<SavedSignature> savedSignatures;
  final ValueChanged<SignerSlot> onChanged;
  final VoidCallback onRemove;

  const _SignerEditorCard({
    required this.index,
    required this.slot,
    required this.savedSignatures,
    required this.onChanged,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final isBlankMode = slot.signaturePngBase64Override == 'BLANK';
    final hasOfficialPng =
        !isBlankMode &&
        slot.signaturePngBase64Override != null &&
        slot.signaturePngBase64Override!.trim().isNotEmpty;
    final matchingSaved = hasOfficialPng
        ? savedSignatures
              .where((s) => s.pngBase64 == slot.signaturePngBase64Override)
              .firstOrNull
        : null;
    final currentMode = isBlankMode
        ? 'blank'
        : (hasOfficialPng ? 'png' : 'cursive');

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            Row(
              children: [
                Text(
                  'Signatário ${index + 1}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Remover',
                  icon: const Icon(
                    Icons.delete_outline,
                    size: 18,
                    color: Colors.redAccent,
                  ),
                  onPressed: onRemove,
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    key: ValueKey('signer_name_$index'),
                    initialValue: slot.name,
                    decoration: const InputDecoration(
                      labelText: 'Nome',
                      isDense: true,
                    ),
                    onChanged: (v) => onChanged(slot.copyWith(name: v)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    key: ValueKey('signer_role_$index'),
                    initialValue: slot.role,
                    decoration: const InputDecoration(
                      labelText: 'Função',
                      isDense: true,
                    ),
                    onChanged: (v) => onChanged(slot.copyWith(role: v)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: ValueKey('sig_mode_${index}_$currentMode'),
              initialValue: currentMode,
              decoration: const InputDecoration(
                labelText: 'Modo desta assinatura',
                isDense: true,
              ),
              items: const [
                DropdownMenuItem(
                  value: 'cursive',
                  child: Text('Cursiva do app (Cartas & Atas)'),
                ),
                DropdownMenuItem(
                  value: 'blank',
                  child: Text('Em branco (vou assinar/posicionar no editor)'),
                ),
                DropdownMenuItem(
                  value: 'png',
                  child: Text('Assinatura oficial salva (PNG)'),
                ),
              ],
              onChanged: (mode) {
                if (mode == null) return;
                if (mode == 'blank') {
                  onChanged(slot.copyWith(signaturePngBase64Override: 'BLANK'));
                } else if (mode == 'cursive') {
                  onChanged(
                    SignerSlot(
                      elderId: slot.elderId,
                      name: slot.name,
                      role: slot.role,
                      signatureFontIdOverride: slot.signatureFontIdOverride,
                      signatureScale: slot.signatureScale,
                      signatureOffsetY: slot.signatureOffsetY,
                    ),
                  );
                } else if (mode == 'png') {
                  final firstPng = savedSignatures.isNotEmpty
                      ? savedSignatures.first.pngBase64
                      : slot.signaturePngBase64Override;
                  onChanged(
                    SignerSlot(
                      elderId: slot.elderId,
                      name: slot.name,
                      role: slot.role,
                      signatureFontIdOverride: slot.signatureFontIdOverride,
                      signaturePngBase64Override:
                          (firstPng != null && firstPng != 'BLANK')
                          ? firstPng
                          : null,
                      signatureScale: slot.signatureScale,
                      signatureOffsetY: slot.signatureOffsetY,
                    ),
                  );
                }
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (currentMode == 'cursive')
                  Expanded(
                    child: DropdownButtonFormField<String?>(
                      initialValue: slot.signatureFontIdOverride,
                      decoration: const InputDecoration(
                        labelText: 'Fonte cursiva',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: null,
                          child: Text('(Padrão do timbre)'),
                        ),
                        for (final f in OfficialDocFonts.signatureFonts)
                          DropdownMenuItem(
                            value: f.id,
                            child: Text(f.displayName),
                          ),
                      ],
                      onChanged: (v) =>
                          onChanged(slot.copyWith(signatureFontIdOverride: v)),
                    ),
                  ),
                if (currentMode == 'png' && savedSignatures.isNotEmpty)
                  Expanded(
                    child: DropdownButtonFormField<String?>(
                      initialValue: matchingSaved?.id,
                      decoration: const InputDecoration(
                        labelText: 'Assinatura oficial (PNG)',
                        isDense: true,
                      ),
                      items: [
                        for (final sig in savedSignatures)
                          DropdownMenuItem(
                            value: sig.id,
                            child: Text(sig.name),
                          ),
                      ],
                      onChanged: (sigId) {
                        final chosen = savedSignatures
                            .where((s) => s.id == sigId)
                            .firstOrNull;
                        onChanged(
                          slot.copyWith(
                            signaturePngBase64Override: chosen?.pngBase64,
                          ),
                        );
                      },
                    ),
                  ),
                if (currentMode == 'blank')
                  const Expanded(
                    child: Text(
                      'Esta linha sairá em branco no PDF para você inserir, mover, redimensionar ou excluir sua assinatura no editor.',
                      style: TextStyle(fontSize: 11.5, color: Colors.grey),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  'Tamanho: ${slot.signatureScale.toStringAsFixed(1)}×',
                  style: const TextStyle(fontSize: 11.5),
                ),
                Expanded(
                  child: Slider(
                    min: 0.5,
                    max: 3.0,
                    divisions: 25,
                    value: slot.signatureScale.clamp(0.5, 3.0),
                    onChanged: (v) =>
                        onChanged(slot.copyWith(signatureScale: v)),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Altura: ${slot.signatureOffsetY.round()} pt',
                  style: const TextStyle(fontSize: 11.5),
                ),
                Expanded(
                  child: Slider(
                    min: -14.0,
                    max: 14.0,
                    divisions: 28,
                    value: slot.signatureOffsetY.clamp(-14.0, 14.0),
                    onChanged: (v) =>
                        onChanged(slot.copyWith(signatureOffsetY: v)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
