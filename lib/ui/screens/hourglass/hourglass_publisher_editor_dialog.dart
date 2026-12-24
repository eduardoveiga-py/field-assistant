import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../core/date_utils.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../providers.dart';

/// Metadados de exibição dos privilégios do Hourglass organizados por área.
class HourglassPrivilegeGroup {
  final String title;
  final Map<String, String> items;

  const HourglassPrivilegeGroup({required this.title, required this.items});
}

const List<HourglassPrivilegeGroup> kHourglassPrivilegeGroups = [
  HourglassPrivilegeGroup(
    title: 'Campo & Testemunho',
    items: {
      'conductFS': 'Dirigente de Campo',
      'publicMinistry': 'Testemunho Público / TPL',
      'initcall': 'Primeira Conversa',
      'rv': 'Revisita',
      'study': 'Estudo Bíblico',
      'hh': 'Ajudante de Campo',
    },
  ),
  HourglassPrivilegeGroup(
    title: 'Reuniões & Ensino',
    items: {
      'chairman': 'Presidente (Geral)',
      'mm_chairman': 'Presidente Meio de Semana',
      'wm_chairman': 'Presidente Fim de Semana',
      'wt_conductor': 'Dirigente de A Sentinela',
      'wm_reader': 'Leitor de A Sentinela',
      'cbs': 'Dirigente EBC',
      'cbs_reader': 'Leitor do EBC',
      'pt': 'Orador Discurso Público',
      'pt_out': 'Orador Fora da Congregação',
      'treasures': 'Tesouros da Palavra',
      'fm_discussion': 'Faça Seu Melhor (Discurso)',
      'lac': 'Nossa Vida Cristã',
      'localneeds': 'Necessidades Locais',
      'reading': 'Leitura da Bíblia',
      'stutalk': 'Discurso de Estudante',
      'openprayer': 'Oração Inicial',
      'closeprayer': 'Oração Final',
    },
  ),
  HourglassPrivilegeGroup(
    title: 'Apoio, Técnica & Serviços',
    items: {
      'attendant': 'Indicador',
      'mics': 'Microfones',
      'console': 'Som / Console',
      'video': 'Mídia / Vídeo',
      'zoom_attendant': 'Indicador Zoom',
      'interpreter': 'Intérprete',
      'cleaning': 'Limpeza do Salão',
      'security_attendant': 'Segurança',
    },
  ),
];

/// Diálogo completo para Criar ou Editar um Publicador (dados pessoais,
/// telefones, endereço, batismo, designação, status, grupo, privilégios e emergência).
class HourglassPublisherEditorDialog extends ConsumerStatefulWidget {
  final HourglassWorkspace workspace;
  final HourglassPublisher? existing;

  const HourglassPublisherEditorDialog({
    super.key,
    required this.workspace,
    this.existing,
  });

  static Future<HourglassPublisher?> show(
    BuildContext context,
    HourglassWorkspace workspace, {
    HourglassPublisher? existing,
  }) {
    return showDialog<HourglassPublisher>(
      context: context,
      builder: (_) => HourglassPublisherEditorDialog(
        workspace: workspace,
        existing: existing,
      ),
    );
  }

  @override
  ConsumerState<HourglassPublisherEditorDialog> createState() =>
      _HourglassPublisherEditorDialogState();
}

class _HourglassPublisherEditorDialogState
    extends ConsumerState<HourglassPublisherEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _firstCtrl;
  late final TextEditingController _middleCtrl;
  late final TextEditingController _lastCtrl;
  late final TextEditingController _birthCtrl;
  late final TextEditingController _baptismCtrl;
  late final TextEditingController _firstMonthCtrl;
  late final TextEditingController _cellCtrl;
  late final TextEditingController _homePhoneCtrl;
  late final TextEditingController _otherPhoneCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _line1Ctrl;
  late final TextEditingController _line2Ctrl;
  late final TextEditingController _cityCtrl;
  late final TextEditingController _stateCtrl;
  late final TextEditingController _postalCtrl;
  late final TextEditingController _rpQuotaCtrl;
  late final TextEditingController _commentsCtrl;
  late final TextEditingController _newTagCtrl;

  late String _sex;
  String? _appt; // null, 'Elder', 'MS'
  late String _status;
  int? _groupId;
  late bool _isSpecialPioneer;
  late bool _isNativeTicuna;
  late List<String> _extraTags;
  late Set<String> _selectedPrivs;
  late List<Map<String, dynamic>> _emergencyContacts;
  bool _saving = false;

  static const List<({String value, String label})> _statusOptions = [
    (value: 'Publisher', label: 'Publicador Batizado'),
    (value: 'Unbaptized Publisher', label: 'Publicador Não Batizado'),
    (
      value: 'Continuous Auxiliary Pioneer',
      label: 'Pioneiro Auxiliar Contínuo',
    ),
    (value: 'Regular Pioneer', label: 'Pioneiro Regular'),
    (value: 'Special Pioneer', label: 'Pioneiro Especial'),
    (value: 'Inactive', label: 'Inativo'),
  ];

  static String _normalizeStatusValue(String raw, bool isSpecial) {
    if (isSpecial) return 'Special Pioneer';
    final l = raw.toLowerCase().trim();
    if (l.contains('special') || l.contains('especial')) {
      return 'Special Pioneer';
    }
    if (l.contains('regular')) return 'Regular Pioneer';
    if (l.contains('aux')) return 'Continuous Auxiliary Pioneer';
    if (l.contains('unbapt') ||
        l.contains('não batiz') ||
        l.contains('nao batiz')) {
      return 'Unbaptized Publisher';
    }
    if (l.contains('inactive') || l.contains('inativo')) return 'Inactive';
    return 'Publisher';
  }

  @override
  void initState() {
    super.initState();
    final p = widget.existing;
    final addr = p != null ? widget.workspace.addressForPublisher(p) : null;

    _firstCtrl = TextEditingController(text: p?.firstname ?? '');
    _middleCtrl = TextEditingController(text: p?.middlename ?? '');
    _lastCtrl = TextEditingController(text: p?.lastname ?? '');
    _birthCtrl = TextEditingController(
      text: AppDateUtils.formatIsoToBr(p?.birth),
    );
    _baptismCtrl = TextEditingController(
      text: AppDateUtils.formatIsoToBr(p?.baptism),
    );
    _firstMonthCtrl = TextEditingController(text: p?.firstMonth ?? '');
    _cellCtrl = TextEditingController(text: p?.cellphone ?? '');
    _homePhoneCtrl = TextEditingController(text: p?.homephone ?? '');
    _otherPhoneCtrl = TextEditingController(text: p?.otherphone ?? '');
    _emailCtrl = TextEditingController(text: p?.email ?? '');
    _line1Ctrl = TextEditingController(text: addr?['line1']?.toString() ?? '');
    _line2Ctrl = TextEditingController(text: addr?['line2']?.toString() ?? '');
    _cityCtrl = TextEditingController(text: addr?['city']?.toString() ?? '');
    _stateCtrl = TextEditingController(text: addr?['state']?.toString() ?? '');
    _postalCtrl = TextEditingController(
      text: addr?['postalcode']?.toString() ?? '',
    );
    _rpQuotaCtrl = TextEditingController(
      text: p?.rpQuota != null ? p!.rpQuota!.round().toString() : '',
    );
    _commentsCtrl = TextEditingController(text: p?.comments ?? '');
    _newTagCtrl = TextEditingController();

    _sex = (p?.sex.toLowerCase() == 'female') ? 'Female' : 'Male';
    _appt = (p?.appt == 'Elder' || p?.appt == 'MS') ? p!.appt : null;
    _isSpecialPioneer = p?.isSpecialPioneer ?? false;
    _status = p != null
        ? _normalizeStatusValue(p.status, _isSpecialPioneer)
        : 'Publisher';
    _groupId = p != null ? widget.workspace.groupOfPublisher(p)?.id : null;
    _isNativeTicuna = p?.isNativeTicuna ?? false;
    _extraTags = List<String>.from(p?.extraTags ?? const []);
    _selectedPrivs = p != null
        ? widget.workspace.privilegesOfPublisher(p.id).toSet()
        : <String>{};
    _emergencyContacts = [
      for (final ec in p?.emergencyContacts ?? const <Map<String, dynamic>>[])
        Map<String, dynamic>.from(ec),
    ];
  }

  @override
  void dispose() {
    _firstCtrl.dispose();
    _middleCtrl.dispose();
    _lastCtrl.dispose();
    _birthCtrl.dispose();
    _baptismCtrl.dispose();
    _firstMonthCtrl.dispose();
    _cellCtrl.dispose();
    _homePhoneCtrl.dispose();
    _otherPhoneCtrl.dispose();
    _emailCtrl.dispose();
    _line1Ctrl.dispose();
    _line2Ctrl.dispose();
    _cityCtrl.dispose();
    _stateCtrl.dispose();
    _postalCtrl.dispose();
    _rpQuotaCtrl.dispose();
    _commentsCtrl.dispose();
    _newTagCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickIsoDate(TextEditingController ctrl, String title) async {
    final parsed =
        AppDateUtils.parseDate(ctrl.text.trim()) ??
        DateTime.tryParse(ctrl.text.trim());
    final initial = parsed ?? DateTime(1995, 1, 1);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1920),
      lastDate: DateTime(DateTime.now().year + 2),
      helpText: title,
    );
    if (picked != null && mounted) {
      ctrl.text = AppDateUtils.formatDate(picked);
      setState(() {});
    }
  }

  void _applyDefaultPrivilegesForAppt(String? appt) {
    setState(() {
      if (appt == 'Elder') {
        _selectedPrivs.addAll(const [
          'conductFS',
          'chairman',
          'mm_chairman',
          'wm_chairman',
          'wt_conductor',
          'cbs',
          'pt',
          'pt_out',
          'treasures',
          'fm_discussion',
          'lac',
          'localneeds',
          'openprayer',
          'closeprayer',
          'publicMinistry',
        ]);
      } else if (appt == 'MS') {
        _selectedPrivs.addAll(const [
          'conductFS',
          'pt',
          'treasures',
          'lac',
          'cbs_reader',
          'wm_reader',
          'openprayer',
          'closeprayer',
          'attendant',
          'mics',
          'publicMinistry',
        ]);
      }
    });
  }

  Future<void> _addEmergencyContact() async {
    final nameCtrl = TextEditingController();
    final relCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: const Text('Contato de Emergência'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nome *',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: relCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Parentesco / Relação',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Telefone',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Adicionar'),
            ),
          ],
        ),
      );
      if (ok == true && nameCtrl.text.trim().isNotEmpty && mounted) {
        setState(() {
          _emergencyContacts.add({
            'name': nameCtrl.text.trim(),
            if (relCtrl.text.trim().isNotEmpty)
              'relationship': relCtrl.text.trim(),
            if (phoneCtrl.text.trim().isNotEmpty)
              'cellphone': phoneCtrl.text.trim(),
          });
        });
      }
    } finally {
      nameCtrl.dispose();
      relCtrl.dispose();
      phoneCtrl.dispose();
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final isSp = _status == 'Special Pioneer' || _isSpecialPioneer;
      final parsedQuota = double.tryParse(
        _rpQuotaCtrl.text.trim().replaceAll(',', '.'),
      );
      final base = widget.existing ?? const HourglassPublisher(id: 0);
      final updated = base.copyWith(
        firstname: _firstCtrl.text.trim(),
        middlename: _middleCtrl.text.trim(),
        lastname: _lastCtrl.text.trim(),
        sex: _sex,
        birth: AppDateUtils.brToIso(_birthCtrl.text),
        baptism: AppDateUtils.brToIso(_baptismCtrl.text),
        firstMonth: _firstMonthCtrl.text.trim(),
        appt: _appt,
        clearAppt: _appt == null,
        status: _status,
        groupId: _groupId,
        clearGroupId: _groupId == null,
        cellphone: _cellCtrl.text.trim(),
        homephone: _homePhoneCtrl.text.trim(),
        otherphone: _otherPhoneCtrl.text.trim(),
        email: _emailCtrl.text.trim(),
        rpQuota: parsedQuota,
        clearRpQuota: parsedQuota == null,
        isSpecialPioneerOverride: isSp,
        isNativeTicunaOverride: _isNativeTicuna,
        extraTags: _extraTags,
        comments: _commentsCtrl.text.trim(),
        emergencyContacts: _emergencyContacts,
      );

      final addrMap = <String, dynamic>{
        'line1': _line1Ctrl.text.trim(),
        'line2': _line2Ctrl.text.trim(),
        'city': _cityCtrl.text.trim(),
        'state': _stateCtrl.text.trim(),
        'postalcode': _postalCtrl.text.trim(),
      };
      final hasAddr =
          _line1Ctrl.text.trim().isNotEmpty ||
          _line2Ctrl.text.trim().isNotEmpty ||
          _cityCtrl.text.trim().isNotEmpty;

      final saved = await ref
          .read(hourglassRepositoryProvider)
          .savePublisherWithDetails(
            publisher: updated,
            addressInput: hasAddr ? addrMap : null,
            clearAddress: !hasAddr,
            privilegeKeys: _selectedPrivs.toList()..sort(),
          );
      if (mounted) {
        Navigator.pop(context, saved);
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao salvar publicador Hourglass', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao salvar publicador: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    final groups = widget.workspace.resolvedFsGroups;
    final validGroupIds = {for (final g in groups) g.id};
    final safeGroupId = (_groupId != null && validGroupIds.contains(_groupId))
        ? _groupId
        : null;

    return Dialog(
      insetPadding: const EdgeInsets.all(14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 780),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
              decoration: BoxDecoration(
                color: AppTheme.primaryBlue.withValues(alpha: 0.08),
                border: Border(
                  bottom: BorderSide(color: Theme.of(context).dividerColor),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.person_outline_rounded,
                    color: AppTheme.primaryBlue,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isEdit
                          ? 'Editar Publicador · ${widget.existing!.shortDisplayName}'
                          : 'Novo Publicador',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _saving ? null : () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.all(18),
                  children: [
                    _sectionTitle('1. Identificação & Datas'),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _firstCtrl,
                            textCapitalization: TextCapitalization.words,
                            decoration: const InputDecoration(
                              labelText: 'Nome *',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Informe o nome'
                                : null,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            controller: _lastCtrl,
                            textCapitalization: TextCapitalization.words,
                            decoration: const InputDecoration(
                              labelText: 'Sobrenome',
                              border: OutlineInputBorder(),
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
                          child: TextFormField(
                            controller: _middleCtrl,
                            textCapitalization: TextCapitalization.words,
                            decoration: const InputDecoration(
                              labelText: 'Nome do meio (opcional)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: _sex,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Sexo',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'Male',
                                child: Text(
                                  'Masculino',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              DropdownMenuItem(
                                value: 'Female',
                                child: Text(
                                  'Feminino',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _sex = v);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        SizedBox(
                          width: 195,
                          child: TextFormField(
                            controller: _birthCtrl,
                            decoration: InputDecoration(
                              labelText: 'Nascimento (DD/MM/AAAA)',
                              border: const OutlineInputBorder(),
                              isDense: true,
                              suffixIcon: IconButton(
                                icon: const Icon(
                                  Icons.calendar_today,
                                  size: 17,
                                ),
                                onPressed: () => _pickIsoDate(
                                  _birthCtrl,
                                  'Data de nascimento',
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 195,
                          child: TextFormField(
                            controller: _baptismCtrl,
                            decoration: InputDecoration(
                              labelText: 'Batismo (DD/MM/AAAA)',
                              border: const OutlineInputBorder(),
                              isDense: true,
                              suffixIcon: IconButton(
                                icon: const Icon(
                                  Icons.calendar_today,
                                  size: 17,
                                ),
                                onPressed: () => _pickIsoDate(
                                  _baptismCtrl,
                                  'Data de batismo',
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 175,
                          child: TextFormField(
                            controller: _firstMonthCtrl,
                            decoration: const InputDecoration(
                              labelText: '1º Mês (AAAA-MM)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _sectionTitle('2. Contatos & Endereço'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        SizedBox(
                          width: 195,
                          child: TextFormField(
                            controller: _cellCtrl,
                            keyboardType: TextInputType.phone,
                            decoration: const InputDecoration(
                              labelText: 'Celular / WhatsApp',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 195,
                          child: TextFormField(
                            controller: _homePhoneCtrl,
                            keyboardType: TextInputType.phone,
                            decoration: const InputDecoration(
                              labelText: 'Telefone residencial',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 195,
                          child: TextFormField(
                            controller: _otherPhoneCtrl,
                            keyboardType: TextInputType.phone,
                            decoration: const InputDecoration(
                              labelText: 'Outro telefone',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'E-mail',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextFormField(
                            controller: _line1Ctrl,
                            decoration: const InputDecoration(
                              labelText: 'Endereço (Rua, nº)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            controller: _line2Ctrl,
                            decoration: const InputDecoration(
                              labelText: 'Bairro / Comunidade',
                              border: OutlineInputBorder(),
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
                          flex: 2,
                          child: TextFormField(
                            controller: _cityCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Cidade',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 72,
                          child: TextFormField(
                            controller: _stateCtrl,
                            decoration: const InputDecoration(
                              labelText: 'UF',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            controller: _postalCtrl,
                            decoration: const InputDecoration(
                              labelText: 'CEP',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _sectionTitle('3. Designação, Status & Grupo de Campo'),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String?>(
                            initialValue: _appt,
                            decoration: const InputDecoration(
                              labelText: 'Designação',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: null,
                                child: Text('Nenhuma (Publicador)'),
                              ),
                              DropdownMenuItem(
                                value: 'Elder',
                                child: Text('Ancião'),
                              ),
                              DropdownMenuItem(
                                value: 'MS',
                                child: Text('Servo Ministerial'),
                              ),
                            ],
                            onChanged: (v) {
                              setState(() => _appt = v);
                              if (_selectedPrivs.isEmpty && v != null) {
                                _applyDefaultPrivilegesForAppt(v);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: _status,
                            decoration: const InputDecoration(
                              labelText: 'Situação / Modalidade',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: [
                              for (final opt in _statusOptions)
                                DropdownMenuItem(
                                  value: opt.value,
                                  child: Text(
                                    opt.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              if (v == null) return;
                              setState(() {
                                _status = v;
                                _isSpecialPioneer = v == 'Special Pioneer';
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
                          flex: 2,
                          child: DropdownButtonFormField<int?>(
                            initialValue: safeGroupId,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Grupo de Campo',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: [
                              const DropdownMenuItem<int?>(
                                value: null,
                                child: Text('Sem grupo'),
                              ),
                              for (final g in groups)
                                DropdownMenuItem<int?>(
                                  value: g.id,
                                  child: Text(
                                    g.name.isNotEmpty
                                        ? g.name
                                        : 'Grupo ${g.id}',
                                  ),
                                ),
                            ],
                            onChanged: (v) => setState(() => _groupId = v),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            controller: _rpQuotaCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Cota anual (h)',
                              hintText: '600 / 1200',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Publicador Nativo (Ticuna)'),
                      value: _isNativeTicuna,
                      onChanged: (v) => setState(() => _isNativeTicuna = v),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _newTagCtrl,
                            decoration: const InputDecoration(
                              labelText:
                                  'Nova tag extra (ex: Grupo de Construção)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            onSubmitted: (_) => _addExtraTag(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Tag'),
                          onPressed: _addExtraTag,
                        ),
                      ],
                    ),
                    if (_extraTags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final t in _extraTags)
                            InputChip(
                              label: Text(t),
                              visualDensity: VisualDensity.compact,
                              onDeleted: () =>
                                  setState(() => _extraTags.remove(t)),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _sectionTitle(
                          '4. Privilégios (${_selectedPrivs.length})',
                        ),
                        if (_appt != null)
                          TextButton.icon(
                            icon: const Icon(Icons.auto_fix_high, size: 15),
                            label: Text(
                              'Aplicar padrão ${_appt == 'Elder' ? 'Ancião' : 'SM'}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            onPressed: () =>
                                _applyDefaultPrivilegesForAppt(_appt),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    for (final grp in kHourglassPrivilegeGroups) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 4),
                        child: Text(
                          grp.title,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.grey,
                          ),
                        ),
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final entry in grp.items.entries)
                            FilterChip(
                              label: Text(
                                entry.value,
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              visualDensity: VisualDensity.compact,
                              selected: _selectedPrivs.contains(entry.key),
                              onSelected: (sel) => setState(() {
                                if (sel) {
                                  _selectedPrivs.add(entry.key);
                                } else {
                                  _selectedPrivs.remove(entry.key);
                                }
                              }),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _sectionTitle('5. Contatos de Emergência & Notas'),
                        TextButton.icon(
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Adicionar'),
                          onPressed: _addEmergencyContact,
                        ),
                      ],
                    ),
                    for (var i = 0; i < _emergencyContacts.length; i++)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.medical_services_outlined,
                          size: 18,
                          color: Colors.redAccent,
                        ),
                        title: Text(
                          _emergencyContacts[i]['name']?.toString() ?? '',
                        ),
                        subtitle: Text(
                          [
                            if ((_emergencyContacts[i]['relationship']
                                        ?.toString() ??
                                    '')
                                .isNotEmpty)
                              _emergencyContacts[i]['relationship'].toString(),
                            if ((_emergencyContacts[i]['cellphone']
                                        ?.toString() ??
                                    '')
                                .isNotEmpty)
                              _emergencyContacts[i]['cellphone'].toString(),
                          ].join(' · '),
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () =>
                              setState(() => _emergencyContacts.removeAt(i)),
                        ),
                      ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _commentsCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Observações',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: Theme.of(context).dividerColor),
                ),
              ),
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: _saving ? null : () => Navigator.pop(context),
                      child: const Text('Cancelar'),
                    ),
                    FilledButton.icon(
                      icon: _saving
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined, size: 17),
                      label: Text(
                        isEdit ? 'Salvar Alterações' : 'Criar Publicador',
                      ),
                      onPressed: _saving ? null : _save,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _addExtraTag() {
    final clean = _newTagCtrl.text.trim();
    if (clean.isEmpty) return;
    setState(() {
      if (!_extraTags.any((t) => t.toLowerCase() == clean.toLowerCase())) {
        _extraTags.add(clean);
      }
      _newTagCtrl.clear();
    });
  }

  Widget _sectionTitle(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.bold,
        color: AppTheme.primaryBlue,
      ),
    );
  }
}
