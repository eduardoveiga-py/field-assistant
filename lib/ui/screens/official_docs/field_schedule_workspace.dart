import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';
import 'package:uuid/uuid.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../core/web_page_flush.dart';
import '../../../finance/finance_attachment_store.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../hourglass/hourglass_sc_visit_models.dart';
import '../../../official_docs/field_schedule_manager.dart';
import '../../../official_docs/field_schedule_models.dart';
import '../../../official_docs/field_schedule_pdf_generator.dart';
import '../../../official_docs/field_schedule_presets.dart';
import '../../../official_docs/field_schedule_template_models.dart';
import '../../../reports/binary_file_saver.dart';
import '../../../ticuna/ticuna_unicode_helper.dart';
import '../../../ticuna/widgets/ticuna_diacritics_bar.dart';
import '../../providers.dart';

/// Workspace integrado dentro de Cartas & Atas para criação, edição,
/// padronização semanal recorrente, cadastro compacto de territórios,
/// importação/exportação de modelos visuais e geração de PDF da Programação de Campo.
class FieldScheduleWorkspace extends ConsumerStatefulWidget {
  const FieldScheduleWorkspace({super.key});

  @override
  ConsumerState<FieldScheduleWorkspace> createState() =>
      _FieldScheduleWorkspaceState();
}

class _FieldScheduleWorkspaceState
    extends ConsumerState<FieldScheduleWorkspace> {
  final Uuid _uuid = const Uuid();
  String? _selectedScheduleId;
  FieldScheduleDocument? _editingSchedule;
  bool _exporting = false;
  bool _showPreviewMobile = false;
  Timer? _autoSaveTimer;

  // Prévia rasterizada opcional do PDF escolhido (atualizada sob demanda sem travar build/Web)
  Uint8List? _lastPdfBytes;
  String? _lastPdfCacheKey;
  List<Uint8List>? _previewPages;
  String? _previewPagesCacheKey;
  bool _generatingPreview = false;
  String? _previewError;
  List<FieldSchedulePdfTemplate> _customTemplates = const [];
  StreamSubscription<List<FieldSchedulePdfTemplate>>? _customTemplatesSub;

  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _headingCtrl = TextEditingController();
  final TextEditingController _subtitleCtrl = TextEditingController();
  final TextEditingController _footerCtrl = TextEditingController();
  bool _suppressCtrlSync = false;

  FieldScheduleManager get _manager => ref.read(fieldScheduleManagerProvider);

  WebPageFlushUnregister? _unregisterWebFlush;

  @override
  void initState() {
    super.initState();
    _customTemplatesSub = _manager.watchCustomPdfTemplates().listen((tpls) {
      if (!mounted) return;
      setState(() => _customTemplates = tpls);
    });
    _unregisterWebFlush = registerWebPageFlushCallback(_flushPendingSave);
  }

  void _flushPendingSave() {
    if (_autoSaveTimer?.isActive == true && _editingSchedule != null) {
      _autoSaveTimer?.cancel();
      _autoSaveTimer = null;
      unawaited(_manager.saveSchedule(_editingSchedule!));
    }
  }

  @override
  void dispose() {
    _unregisterWebFlush?.call();
    _flushPendingSave();
    _customTemplatesSub?.cancel();
    _autoSaveTimer?.cancel();
    _titleCtrl.dispose();
    _headingCtrl.dispose();
    _subtitleCtrl.dispose();
    _footerCtrl.dispose();
    super.dispose();
  }

  FieldSchedulePdfTemplate? _resolveCustomTemplate(String styleId) {
    for (final t in _customTemplates) {
      if (t.id == styleId) return t;
    }
    return null;
  }

  FieldSchedulePdfTemplate _resolveEffectiveTemplate(String styleId) {
    final custom = _resolveCustomTemplate(styleId);
    if (custom != null) return custom;
    return FieldSchedulePdfTemplate.fromBuiltInStyle(
      FieldSchedulePdfStyle.fromId(styleId),
    );
  }

  String _styleDisplayName(String styleId) {
    final custom = _resolveCustomTemplate(styleId);
    if (custom != null) return '${custom.name} (Custom)';
    return FieldSchedulePdfStyle.fromId(styleId).name;
  }

  String _pdfCacheKeyFor(FieldScheduleDocument doc) {
    final custom = _resolveCustomTemplate(doc.styleId);
    final sig = custom == null ? 'builtin' : custom.toPrettyJson().hashCode;
    return '${doc.id}_${doc.styleId}_${sig}_${doc.updatedAt.toIso8601String()}';
  }

  Color _parseHexColor(String hex, Color fallback) {
    final clean = hex.trim().replaceFirst('#', '');
    if (clean.length == 6) {
      final v = int.tryParse('FF$clean', radix: 16);
      if (v != null) return Color(v);
    } else if (clean.length == 8) {
      final v = int.tryParse(clean, radix: 16);
      if (v != null) return Color(v);
    }
    return fallback;
  }

  void _bindSchedule(FieldScheduleDocument doc) {
    _autoSaveTimer?.cancel();
    _suppressCtrlSync = true;
    setState(() {
      _selectedScheduleId = doc.id;
      _editingSchedule = doc;
      _titleCtrl.text = doc.title;
      _headingCtrl.text = doc.mainHeading;
      _subtitleCtrl.text = doc.congregationSubtitle;
      _footerCtrl.text = doc.footerNote;
      _lastPdfBytes = null;
      _lastPdfCacheKey = null;
      _previewPages = null;
      _previewPagesCacheKey = null;
      _previewError = null;
      _generatingPreview = false;
    });
    _suppressCtrlSync = false;
  }

  Future<HourglassWorkspace?> _loadFreshHourglassWorkspace() async {
    final cached = ref.read(hourglassWorkspaceStreamProvider).value;
    if (cached != null) return cached;
    try {
      return await ref.read(hourglassRepositoryProvider).loadWorkspace();
    } catch (e, st) {
      AppLogger.warning('Falha ao carregar workspace Hourglass', e, st);
      return null;
    }
  }

  void _scheduleAutoSave() {
    if (_suppressCtrlSync || _editingSchedule == null) return;
    final current = _editingSchedule!.copyWith(
      title: _titleCtrl.text.trim().isNotEmpty
          ? _titleCtrl.text.trim()
          : _editingSchedule!.title,
      mainHeading: _headingCtrl.text,
      congregationSubtitle: _subtitleCtrl.text,
      footerNote: _footerCtrl.text,
      updatedAt: DateTime.now(),
    );
    setState(() {
      _editingSchedule = current;
      _lastPdfCacheKey = null;
      _previewPages = null;
      _previewPagesCacheKey = null;
    });
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(milliseconds: 500), () async {
      await _manager.saveSchedule(current);
    });
  }

  Future<void> _updateAndSaveSchedule(FieldScheduleDocument next) async {
    _autoSaveTimer?.cancel();
    setState(() {
      _editingSchedule = next;
      _lastPdfCacheKey = null;
      _previewPages = null;
      _previewPagesCacheKey = null;
      _previewError = null;
    });
    await _manager.saveSchedule(next);
  }

  Future<void> _openGenerateMonthDialog() async {
    final now = DateTime.now();
    final nextMonthDate = DateTime(now.year, now.month + 1, 1);
    var selMonth = nextMonthDate.month;
    var selYear = nextMonthDate.year;
    var selStyle = FieldSchedulePdfStyle.ticunaOfficialA4.id;
    var markHolidays = true;

    final hgWs = await _loadFreshHourglassWorkspace();
    var suggestIdleTerritories = hgWs != null && hgWs.territories.isNotEmpty;
    final bundle = await _manager.loadWeeklyTemplate();
    var diffWeek = bundle.rules.differentiatedWeekNumber;
    final defaultSub = hgWs != null && hgWs.congregation.name.trim().isNotEmpty
        ? hgWs.congregation.name
        : bundle.congregationSubtitle;
    final subtitleCtrl = TextEditingController(text: defaultSub);

    try {
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.auto_awesome, color: AppTheme.primaryBlue),
                SizedBox(width: 8),
                Expanded(child: Text('Gerar Programação Mensal de Campo')),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: selMonth,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Mês',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (var m = 1; m <= 12; m++)
                              DropdownMenuItem(
                                value: m,
                                child: Text(
                                  '$m - ${FieldSchedulePresets.ticunaMonths[m - 1]}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) setDState(() => selMonth = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 118,
                        child: DropdownButtonFormField<int>(
                          initialValue: selYear,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Ano',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (var y = now.year - 1; y <= now.year + 3; y++)
                              DropdownMenuItem(value: y, child: Text('$y')),
                          ],
                          onChanged: (v) {
                            if (v != null) setDState(() => selYear = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: selStyle,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Estilo do PDF (Padrão & Customizados)',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final custom in _customTemplates)
                        DropdownMenuItem(
                          value: custom.id,
                          child: Text(
                            '★ ${custom.name}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      for (final st in FieldSchedulePdfStyle.values)
                        DropdownMenuItem(
                          value: st.id,
                          child: Text(st.name, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDState(() => selStyle = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue: diffWeek,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Semana Diferenciada (Lago Grande / Busca)',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 0,
                        child: Text('Nenhuma (Todas padrão)'),
                      ),
                      DropdownMenuItem(value: 1, child: Text('Semana 1')),
                      DropdownMenuItem(value: 2, child: Text('Semana 2')),
                      DropdownMenuItem(
                        value: 3,
                        child: Text('Semana 3 (Padrão)'),
                      ),
                      DropdownMenuItem(value: 4, child: Text('Semana 4')),
                      DropdownMenuItem(value: 5, child: Text('Semana 5')),
                    ],
                    onChanged: (v) {
                      if (v != null) setDState(() => diffWeek = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: subtitleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nome / Subtítulo da Congregação',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Detectar feriados e eventos da Agenda'),
                    subtitle: const Text(
                      'Destaca automaticamente feriados nacionais e Visita do SC/Assembleias.',
                    ),
                    value: markHolidays,
                    onChanged: (v) => setDState(() => markHolidays = v),
                  ),
                  if (hgWs != null) ...[
                    const SizedBox(height: 8),
                    Builder(
                      builder: (_) {
                        final monthStart = DateTime(selYear, selMonth, 1);
                        final monthEnd = DateTime(
                          selYear,
                          selMonth + 1,
                          0,
                          23,
                          59,
                          59,
                        );
                        final visitsInMonth = hgWs.scVisits.where((v) {
                          final raw = DateTime.tryParse(
                            v.tuesdayStartIso.trim(),
                          );
                          if (raw == null) return false;
                          final s = ScVisitDays.snapToTuesday(raw);
                          final e = s.add(const Duration(days: 5));
                          return !e.isBefore(monthStart) &&
                              !s.isAfter(monthEnd);
                        }).toList();
                        final terrCount = hgWs.territories
                            .where((t) => !t.disabled)
                            .length;
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryBlue.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppTheme.primaryBlue.withValues(
                                alpha: 0.25,
                              ),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Hourglass conectado · $terrCount territórios S-13 ativos',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                visitsInMonth.isEmpty
                                    ? 'Nenhuma Visita do SC cadastrada em $selMonth/$selYear.'
                                    : 'Visita do SC detectada (${visitsInMonth.first.tuesdayStartIso}): ${visitsInMonth.first.fieldItems.length} saídas, ${visitsInMonth.first.studyArrangements.length} estudos.',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: visitsInMonth.isEmpty
                                      ? Colors.grey.shade600
                                      : const Color(0xFF1D4ED8),
                                  fontWeight: visitsInMonth.isEmpty
                                      ? FontWeight.normal
                                      : FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                  if (hgWs != null && hgWs.territories.isNotEmpty)
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Rodízio automático de territórios (Hourglass)',
                      ),
                      subtitle: const Text(
                        'Preenche saídas de casa em casa priorizando territórios S-13 há mais tempo sem trabalhar por localidade.',
                      ),
                      value: suggestIdleTerritories,
                      onChanged: (v) =>
                          setDState(() => suggestIdleTerritories = v),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.calendar_month),
                label: const Text('Gerar Mês'),
                onPressed: () => Navigator.pop(dCtx, true),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true) return;

      final appts = ref.read(appointmentsStreamProvider).value ?? const [];
      final updatedBundle = bundle.copyWith(
        rules: bundle.rules.copyWith(differentiatedWeekNumber: diffWeek),
      );
      await _manager.saveWeeklyTemplate(updatedBundle);
      final created = await _manager.generateMonthSchedule(
        year: selYear,
        month: selMonth,
        styleId: selStyle,
        hourglassWorkspace: hgWs,
        agendaAppointments: appts,
        markHolidays: markHolidays,
        suggestIdleTerritories: suggestIdleTerritories,
        customCongregationSubtitle: subtitleCtrl.text.trim(),
        overrideBundle: updatedBundle,
      );
      _bindSchedule(created);
    } finally {
      subtitleCtrl.dispose();
    }
  }

  Future<void> _duplicateCurrentToNextMonth() async {
    final cur = _editingSchedule;
    if (cur == null) return;
    final targetDate = DateTime(cur.year, cur.month + 1, 1);
    final appts = ref.read(appointmentsStreamProvider).value ?? const [];
    final cloned = await _manager.duplicateToMonth(
      cur,
      targetYear: targetDate.year,
      targetMonth: targetDate.month,
      agendaAppointments: appts,
    );
    _bindSchedule(cloned);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Programação clonada para ${cloned.mainHeading} mantendo seus dirigentes e locais!',
          ),
        ),
      );
    }
  }

  Future<void> _editOrAddRow({FieldScheduleEntry? existing}) async {
    final schedule = _editingSchedule;
    if (schedule == null) return;

    final hgWs = await _loadFreshHourglassWorkspace();
    final unifiedTerritories = await _manager.loadCompactTerritories(
      hourglassWorkspace: hgWs,
    );
    final bundle = await _manager.loadWeeklyTemplate();
    if (!mounted) return;

    final baseDate =
        existing?.parsedDate ?? DateTime(schedule.year, schedule.month, 1);
    var pickedDate = baseDate;
    var selectedRegionId = existing?.regionId ?? schedule.regions.first.id;
    var isSpecial = existing?.isHolidayOrSpecial ?? false;
    var tagColorHex = existing?.tagColorHex ?? '';
    var bgColorHex = existing?.bgColorHex ?? '';

    final availableTags = schedule.customTags.isNotEmpty
        ? schedule.customTags
        : FieldSchedulePresets.createDefaultCustomTags();

    final timeCtrl = TextEditingController(text: existing?.time ?? '08:00');
    final subLabelCtrl = TextEditingController(text: existing?.subLabel ?? '');
    final actPtCtrl = TextEditingController(
      text: existing?.activityPt ?? 'Casa em casa',
    );
    final actTicCtrl = TextEditingController(
      text: existing?.activityTicuna ?? FieldSchedulePresets.ticunaHouseToHouse,
    );
    final locPtCtrl = TextEditingController(text: existing?.locationPt ?? '');
    final locTicCtrl = TextEditingController(
      text: existing?.locationTicuna ?? '',
    );
    final condCtrl = TextEditingController(text: existing?.conductor ?? '');
    final terCtrl = TextEditingController(text: existing?.territory ?? '');
    final noteCtrl = TextEditingController(text: existing?.note ?? '');
    final badgeCtrl = TextEditingController(
      text: existing?.highlightBadge ?? '',
    );

    final suggestedConductors = <String>{
      for (final s in bundle.slots)
        if (s.conductor.trim().isNotEmpty) s.conductor.trim(),
      if (hgWs != null) ...hgWs.fieldConductorNames,
    }.toList()..sort();

    final suggestedLocations = <({String pt, String tic})>[
      for (final s in bundle.slots)
        if (s.locationPt.trim().isNotEmpty)
          (pt: s.locationPt.trim(), tic: s.locationTicuna.trim()),
    ];
    final seenLoc = <String>{};
    final uniqueLocations = suggestedLocations
        .where((e) => seenLoc.add(e.pt.toLowerCase()))
        .toList();

    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              existing == null ? 'Adicionar Saída de Campo' : 'Editar Saída',
            ),
            content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.date_range, size: 17),
                            label: Text(
                              FieldSchedulePresets.formatDayLabel(pickedDate),
                            ),
                            onPressed: () async {
                              final p = await showDatePicker(
                                context: dCtx,
                                initialDate: pickedDate,
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2035),
                              );
                              if (p != null) setDState(() => pickedDate = p);
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 110,
                          child: TextField(
                            controller: timeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Horário',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: selectedRegionId,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Região / Cor',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: [
                              for (final r in schedule.regions)
                                DropdownMenuItem(
                                  value: r.id,
                                  child: Text(r.name),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                setDState(() => selectedRegionId = v);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: actPtCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Atividade (Português)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: actTicCtrl,
                            style: TicunaUnicodeHelper.textStyle(),
                            inputFormatters: const [TicunaInputFormatter()],
                            decoration: const InputDecoration(
                              labelText: 'Atividade (Ticuna)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final preset
                            in FieldSchedulePresets.commonActivityPresetsPt)
                          ActionChip(
                            label: Text(
                              preset,
                              style: const TextStyle(fontSize: 11),
                            ),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              actPtCtrl.text = preset;
                              final tic = FieldSchedulePresets
                                  .activityTicunaByPt[preset];
                              if (tic != null) actTicCtrl.text = tic;
                              if (preset == 'TPL' &&
                                  terCtrl.text.trim().isEmpty) {
                                terCtrl.text = 'TPL';
                              }
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: locPtCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Local de Saída (Português)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: locTicCtrl,
                            style: TicunaUnicodeHelper.textStyle(),
                            inputFormatters: const [TicunaInputFormatter()],
                            decoration: const InputDecoration(
                              labelText: 'Local (Ticuna)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (uniqueLocations.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final loc in uniqueLocations.take(8))
                            ActionChip(
                              label: Text(
                                loc.pt,
                                style: const TextStyle(fontSize: 11),
                              ),
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                locPtCtrl.text = loc.pt;
                                locTicCtrl.text = loc.tic;
                              },
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: condCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Dirigente',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: terCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Território (livre ou toque abaixo)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (suggestedConductors.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      const Text(
                        'Dirigentes rápidos:',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final c in suggestedConductors)
                            ActionChip(
                              label: Text(
                                c,
                                style: const TextStyle(fontSize: 11),
                              ),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => condCtrl.text = c,
                            ),
                        ],
                      ),
                    ],
                    if (unifiedTerritories.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      const Text(
                        'Territórios cadastrados / Hourglass:',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final t in unifiedTerritories.where(
                            (e) => !e.archived,
                          ))
                            ActionChip(
                              label: Text(
                                t.lastWorkedIso != null
                                    ? '${t.code} (${t.lastWorkedIso})'
                                    : t.code,
                                style: const TextStyle(fontSize: 11),
                              ),
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                terCtrl.text = t.code;
                                if (t.defaultDepartureLocation.isNotEmpty) {
                                  locPtCtrl.text = t.defaultDepartureLocation;
                                }
                                if (t
                                    .defaultDepartureLocationTicuna
                                    .isNotEmpty) {
                                  locTicCtrl.text =
                                      t.defaultDepartureLocationTicuna;
                                }
                              },
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: subLabelCtrl,
                            decoration: const InputDecoration(
                              labelText:
                                  'Subtítulo do Dia (ex: Feriado, Visita)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: badgeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Destaque / Badge (ex: Todos Juntos)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Etiquetas rápidas (Feriado / Eventos / Tags):',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final tg in availableTags)
                          ActionChip(
                            label: Text(
                              tg.label,
                              style: const TextStyle(fontSize: 11),
                            ),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              setDState(() {
                                badgeCtrl.text = tg.label;
                                if (subLabelCtrl.text.trim().isEmpty) {
                                  subLabelCtrl.text = tg.label;
                                }
                                tagColorHex = tg.colorHex;
                                bgColorHex = tg.bgColorHex;
                                isSpecial = true;
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TicunaDiacriticsBar(controller: locTicCtrl, compact: true),
                    const SizedBox(height: 8),
                    TextField(
                      controller: noteCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nota abaixo do dirigente (ex: junto com a Portuguesa)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Destacar linha (Feriado / Especial)'),
                      value: isSpecial,
                      onChanged: (v) => setDState(() => isSpecial = v),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dCtx, true),
                child: const Text('Salvar Linha'),
              ),
            ],
          ),
        ),
      );
      if (saved != true) return;

      final region = FieldSchedulePresets.resolveRegion(
        schedule.regions,
        selectedRegionId,
      );
      final dayIso =
          '${pickedDate.year}-${pickedDate.month.toString().padLeft(2, '0')}-${pickedDate.day.toString().padLeft(2, '0')}';

      final updatedRow = FieldScheduleEntry(
        id: existing?.id ?? _uuid.v4(),
        dateIso: dayIso,
        dayLabel: FieldSchedulePresets.formatDayLabel(pickedDate),
        subLabel: subLabelCtrl.text.trim(),
        time: timeCtrl.text.trim(),
        regionId: region.id,
        regionName: region.name,
        regionColorHex: region.colorHex,
        activityPt: actPtCtrl.text.trim(),
        activityTicuna: actTicCtrl.text.trim(),
        locationPt: locPtCtrl.text.trim(),
        locationTicuna: locTicCtrl.text.trim(),
        conductor: condCtrl.text.trim(),
        territory: terCtrl.text.trim(),
        note: noteCtrl.text.trim(),
        highlightBadge: badgeCtrl.text.trim(),
        tagColorHex: isSpecial ? tagColorHex : '',
        bgColorHex: isSpecial ? bgColorHex : '',
        isHolidayOrSpecial: isSpecial,
      );

      final nextEntries = List<FieldScheduleEntry>.from(schedule.entries);
      if (existing != null) {
        final idx = nextEntries.indexWhere((e) => e.id == existing.id);
        if (idx >= 0) {
          nextEntries[idx] = updatedRow;
        } else {
          nextEntries.add(updatedRow);
        }
      } else {
        nextEntries.add(updatedRow);
      }
      nextEntries.sort((a, b) {
        final cmp = a.dateIso.compareTo(b.dateIso);
        return cmp != 0 ? cmp : a.time.compareTo(b.time);
      });

      await _updateAndSaveSchedule(schedule.copyWith(entries: nextEntries));
    } finally {
      timeCtrl.dispose();
      subLabelCtrl.dispose();
      actPtCtrl.dispose();
      actTicCtrl.dispose();
      locPtCtrl.dispose();
      locTicCtrl.dispose();
      condCtrl.dispose();
      terCtrl.dispose();
      noteCtrl.dispose();
      badgeCtrl.dispose();
    }
  }

  Future<void> _openTerritoryRegistryModal() async {
    final hgWs = await _loadFreshHourglassWorkspace();
    var items = await _manager.loadCompactTerritories(hourglassWorkspace: hgWs);
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.map_outlined, color: AppTheme.primaryBlue),
              const SizedBox(width: 8),
              const Expanded(child: Text('Pequeno Cadastro de Territórios')),
              FilledButton.icon(
                icon: const Icon(Icons.add, size: 17),
                label: const Text('Novo'),
                onPressed: () async {
                  final edited = await _showCompactTerritoryForm(dCtx);
                  if (edited != null) {
                    await _manager.upsertCompactTerritory(edited);
                    items = await _manager.loadCompactTerritories(
                      hourglassWorkspace: hgWs,
                    );
                    setDState(() {});
                  }
                },
              ),
            ],
          ),
          content: SizedBox(
            width: 580,
            height: 440,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Os territórios salvos aqui aparecem automaticamente nas programações mensais de campo e incorporam territórios importados do Hourglass.',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, idx) {
                      final t = items[idx];
                      return ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 15,
                          child: Text(
                            t.code.isNotEmpty
                                ? t.code.substring(
                                    0,
                                    t.code.length >= 2 ? 2 : 1,
                                  )
                                : '#',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        title: Text(
                          t.code,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          [
                            if (t.locality.isNotEmpty) t.locality,
                            if (t.defaultDepartureLocation.isNotEmpty)
                              'Saída: ${t.defaultDepartureLocation}',
                            if (t.lastWorkedIso != null)
                              'Últ.: ${t.lastWorkedIso}',
                            if (t.hourglassTerritoryId != null) 'Hourglass',
                          ].join(' · '),
                        ),
                        trailing: Wrap(
                          spacing: 2,
                          children: [
                            IconButton(
                              tooltip: 'Editar',
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              onPressed: () async {
                                final edited = await _showCompactTerritoryForm(
                                  dCtx,
                                  existing: t,
                                );
                                if (edited != null) {
                                  await _manager.upsertCompactTerritory(edited);
                                  items = await _manager.loadCompactTerritories(
                                    hourglassWorkspace: hgWs,
                                  );
                                  setDState(() {});
                                }
                              },
                            ),
                            IconButton(
                              tooltip: 'Excluir',
                              icon: const Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: Colors.redAccent,
                              ),
                              onPressed: () async {
                                await _manager.deleteCompactTerritory(t.id);
                                items = await _manager.loadCompactTerritories(
                                  hourglassWorkspace: hgWs,
                                );
                                setDState(() {});
                              },
                            ),
                          ],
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
              onPressed: () => Navigator.pop(dCtx),
              child: const Text('Fechar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<CompactTerritoryItem?> _showCompactTerritoryForm(
    BuildContext context, {
    CompactTerritoryItem? existing,
  }) async {
    final codeCtrl = TextEditingController(text: existing?.code ?? '');
    final locCtrl = TextEditingController(text: existing?.locality ?? '');
    final depCtrl = TextEditingController(
      text: existing?.defaultDepartureLocation ?? '',
    );
    final depTicCtrl = TextEditingController(
      text: existing?.defaultDepartureLocationTicuna ?? '',
    );
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    var regionId = existing?.regionId ?? 'cidade';

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              existing == null ? 'Novo Território' : 'Editar ${existing.code}',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: codeCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Código / Nome (ex: B04 / B05, SAE-01)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: regionId,
                    decoration: const InputDecoration(labelText: 'Região'),
                    items: [
                      for (final r in FieldSchedulePresets.defaultRegions)
                        DropdownMenuItem(value: r.id, child: Text(r.name)),
                    ],
                    onChanged: (v) {
                      if (v != null) setDState(() => regionId = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: locCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Localidade / Bairro',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: depCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Local de Saída (Português)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: depTicCtrl,
                    style: TicunaUnicodeHelper.textStyle(),
                    inputFormatters: const [TicunaInputFormatter()],
                    decoration: const InputDecoration(
                      labelText: 'Local de Saída (Ticuna)',
                    ),
                  ),
                  const SizedBox(height: 6),
                  TicunaDiacriticsBar(controller: depTicCtrl, compact: true),
                  const SizedBox(height: 8),
                  TextField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(labelText: 'Notas'),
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
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      );
      if (ok != true || codeCtrl.text.trim().isEmpty) return null;
      return (existing ?? CompactTerritoryItem(id: _uuid.v4(), code: ''))
          .copyWith(
            code: codeCtrl.text.trim(),
            locality: locCtrl.text.trim(),
            regionId: regionId,
            defaultDepartureLocation: depCtrl.text.trim(),
            defaultDepartureLocationTicuna: TicunaUnicodeHelper.normalize(
              depTicCtrl.text.trim(),
            ),
            notes: notesCtrl.text.trim(),
          );
    } finally {
      codeCtrl.dispose();
      locCtrl.dispose();
      depCtrl.dispose();
      depTicCtrl.dispose();
      notesCtrl.dispose();
    }
  }

  Future<void> _openWeeklyTemplateEditor() async {
    var bundle = await _manager.loadWeeklyTemplate();
    if (!mounted) return;
    var activeTab =
        0; // 0 = Tabela Padrão, 1 = Semana Diferenciada, 2 = Regras & Tags
    final satCondCtrl = TextEditingController(
      text: bundle.rules.saturdayCityConductors.join(', '),
    );
    final sunOverCtrl = TextEditingController(
      text: bundle.rules.sundayBetaniaOverseers.join(', '),
    );
    final diffCondCtrl = TextEditingController(
      text: bundle.rules.differentiatedWeekConductor,
    );
    final sunTimeCtrl = TextEditingController(
      text: bundle.rules.sundayAllTogetherTime,
    );

    Future<void> persistBundle(FieldScheduleTemplateBundle next) async {
      bundle = next;
      await _manager.saveWeeklyTemplate(next);
    }

    try {
      await showDialog<void>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) {
            final editingDiff = activeTab == 1;
            final activeSlots = editingDiff
                ? bundle.rules.differentiatedWeekSlots
                : bundle.slots;
            return AlertDialog(
              title: Row(
                children: [
                  const Icon(Icons.tune_rounded, color: AppTheme.primaryBlue),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Tabela de Padrões & Regras de Campo'),
                  ),
                  TextButton(
                    onPressed: () async {
                      final def = FieldScheduleTemplateBundle.defaults();
                      satCondCtrl.text = def.rules.saturdayCityConductors.join(
                        ', ',
                      );
                      sunOverCtrl.text = def.rules.sundayBetaniaOverseers.join(
                        ', ',
                      );
                      diffCondCtrl.text = def.rules.differentiatedWeekConductor;
                      sunTimeCtrl.text = def.rules.sundayAllTogetherTime;
                      await persistBundle(def);
                      setDState(() {});
                    },
                    child: const Text('Restaurar Padrão PDF'),
                  ),
                ],
              ),
              content: SizedBox(
                width: 820,
                height: 520,
                child: Column(
                  children: [
                    SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(
                          value: 0,
                          icon: Icon(Icons.table_chart_outlined, size: 16),
                          label: Text('Tabela Semanal'),
                        ),
                        ButtonSegment(
                          value: 1,
                          icon: Icon(Icons.event_repeat_outlined, size: 16),
                          label: Text('Semana Diferenciada'),
                        ),
                        ButtonSegment(
                          value: 2,
                          icon: Icon(Icons.rule_folder_outlined, size: 16),
                          label: Text('Rodízios & Tags'),
                        ),
                      ],
                      selected: {activeTab},
                      onSelectionChanged: (s) =>
                          setDState(() => activeTab = s.first),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: activeTab == 2
                          ? _buildRulesAndTagsTab(
                              dCtx,
                              bundle: bundle,
                              satCondCtrl: satCondCtrl,
                              sunOverCtrl: sunOverCtrl,
                              diffCondCtrl: diffCondCtrl,
                              sunTimeCtrl: sunTimeCtrl,
                              onChanged: (next) async {
                                await persistBundle(next);
                                setDState(() {});
                              },
                            )
                          : SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: SingleChildScrollView(
                                child: DataTable(
                                  headingRowHeight: 36,
                                  dataRowMinHeight: 46,
                                  dataRowMaxHeight: 62,
                                  columns: const [
                                    DataColumn(label: Text('Ativo')),
                                    DataColumn(label: Text('Dia')),
                                    DataColumn(label: Text('Hora')),
                                    DataColumn(label: Text('Região')),
                                    DataColumn(
                                      label: Text('Atividade (Ticuna / PT)'),
                                    ),
                                    DataColumn(
                                      label: Text('Saída (Ticuna / PT)'),
                                    ),
                                    DataColumn(label: Text('Dirigente')),
                                    DataColumn(label: Text('Terr.')),
                                    DataColumn(label: Text('Ações')),
                                  ],
                                  rows: [
                                    for (
                                      var idx = 0;
                                      idx < activeSlots.length;
                                      idx++
                                    )
                                      () {
                                        final slot = activeSlots[idx];
                                        final dayName =
                                            FieldSchedulePresets
                                                .ptWeekdaysShort[(slot.weekday -
                                                    1)
                                                .clamp(0, 6)];
                                        final reg =
                                            FieldSchedulePresets.resolveRegion(
                                              bundle.regions,
                                              slot.regionId,
                                            );
                                        return DataRow(
                                          cells: [
                                            DataCell(
                                              Switch(
                                                value: slot.isActive,
                                                onChanged: (v) async {
                                                  final copy =
                                                      List<
                                                        FieldScheduleTemplateSlot
                                                      >.from(activeSlots);
                                                  copy[idx] = slot.copyWith(
                                                    isActive: v,
                                                  );
                                                  await persistBundle(
                                                    editingDiff
                                                        ? bundle.copyWith(
                                                            rules: bundle.rules
                                                                .copyWith(
                                                                  differentiatedWeekSlots:
                                                                      copy,
                                                                ),
                                                          )
                                                        : bundle.copyWith(
                                                            slots: copy,
                                                          ),
                                                  );
                                                  setDState(() {});
                                                },
                                              ),
                                            ),
                                            DataCell(Text(dayName)),
                                            DataCell(Text(slot.time)),
                                            DataCell(Text(reg.name)),
                                            DataCell(
                                              ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                      maxWidth: 190,
                                                    ),
                                                child: Text(
                                                  '${slot.activityTicuna.isNotEmpty ? slot.activityTicuna : slot.activityPt} (${slot.activityPt})',
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  maxLines: 2,
                                                  style:
                                                      TicunaUnicodeHelper.textStyle(
                                                        fontSize: 11.5,
                                                      ),
                                                ),
                                              ),
                                            ),
                                            DataCell(
                                              ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                      maxWidth: 150,
                                                    ),
                                                child: Text(
                                                  '${slot.locationTicuna.isNotEmpty ? slot.locationTicuna : slot.locationPt} (${slot.locationPt})',
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  maxLines: 2,
                                                  style:
                                                      TicunaUnicodeHelper.textStyle(
                                                        fontSize: 11.5,
                                                      ),
                                                ),
                                              ),
                                            ),
                                            DataCell(Text(slot.conductor)),
                                            DataCell(
                                              Text(
                                                slot.defaultTerritory.isEmpty
                                                    ? '—'
                                                    : slot.defaultTerritory,
                                              ),
                                            ),
                                            DataCell(
                                              Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  IconButton(
                                                    tooltip: 'Editar linha',
                                                    icon: const Icon(
                                                      Icons.edit_outlined,
                                                      size: 18,
                                                    ),
                                                    onPressed: () async {
                                                      final edited =
                                                          await _editTemplateSlotDialog(
                                                            dCtx,
                                                            slot,
                                                            bundle.regions,
                                                          );
                                                      if (edited != null) {
                                                        final copy =
                                                            List<
                                                              FieldScheduleTemplateSlot
                                                            >.from(activeSlots);
                                                        copy[idx] = edited;
                                                        await persistBundle(
                                                          editingDiff
                                                              ? bundle.copyWith(
                                                                  rules: bundle
                                                                      .rules
                                                                      .copyWith(
                                                                        differentiatedWeekSlots:
                                                                            copy,
                                                                      ),
                                                                )
                                                              : bundle.copyWith(
                                                                  slots: copy,
                                                                ),
                                                        );
                                                        setDState(() {});
                                                      }
                                                    },
                                                  ),
                                                  IconButton(
                                                    tooltip: 'Remover linha',
                                                    icon: const Icon(
                                                      Icons.delete_outline,
                                                      size: 18,
                                                      color: Colors.redAccent,
                                                    ),
                                                    onPressed: () async {
                                                      final copy =
                                                          List<
                                                              FieldScheduleTemplateSlot
                                                            >.from(activeSlots)
                                                            ..removeAt(idx);
                                                      await persistBundle(
                                                        editingDiff
                                                            ? bundle.copyWith(
                                                                rules: bundle
                                                                    .rules
                                                                    .copyWith(
                                                                      differentiatedWeekSlots:
                                                                          copy,
                                                                    ),
                                                              )
                                                            : bundle.copyWith(
                                                                slots: copy,
                                                              ),
                                                      );
                                                      setDState(() {});
                                                    },
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        );
                                      }(),
                                  ],
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                if (activeTab != 2)
                  FilledButton.icon(
                    icon: const Icon(Icons.add),
                    label: Text(
                      editingDiff
                          ? 'Nova Linha (Diferenciada)'
                          : 'Nova Regra Semanal',
                    ),
                    onPressed: () async {
                      final created = await _editTemplateSlotDialog(
                        dCtx,
                        FieldScheduleTemplateSlot(
                          id: _uuid.v4(),
                          weekday: DateTime.saturday,
                          time: '08:00',
                          regionId: bundle.regions.first.id,
                          activityPt: 'Casa em casa',
                          activityTicuna:
                              FieldSchedulePresets.ticunaHouseToHouse,
                          locationPt: 'Salão do Reino',
                          locationTicuna: 'Ngutaque\'epataü̃wa',
                          conductor: '',
                        ),
                        bundle.regions,
                      );
                      if (created != null) {
                        final copy = [...activeSlots, created];
                        await persistBundle(
                          editingDiff
                              ? bundle.copyWith(
                                  rules: bundle.rules.copyWith(
                                    differentiatedWeekSlots: copy,
                                  ),
                                )
                              : bundle.copyWith(slots: copy),
                        );
                        setDState(() {});
                      }
                    },
                  ),
                TextButton(
                  onPressed: () => Navigator.pop(dCtx),
                  child: const Text('Fechar'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      satCondCtrl.dispose();
      sunOverCtrl.dispose();
      diffCondCtrl.dispose();
      sunTimeCtrl.dispose();
    }
  }

  Widget _buildRulesAndTagsTab(
    BuildContext context, {
    required FieldScheduleTemplateBundle bundle,
    required TextEditingController satCondCtrl,
    required TextEditingController sunOverCtrl,
    required TextEditingController diffCondCtrl,
    required TextEditingController sunTimeCtrl,
    required Future<void> Function(FieldScheduleTemplateBundle next) onChanged,
  }) {
    final rules = bundle.rules;
    List<String> splitCsv(String v) =>
        v.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

    return ListView(
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Mostrar Ticuna por primeiro e (Português) entre parênteses',
          ),
          value: rules.showTicunaFirst,
          onChanged: (v) => onChanged(
            bundle.copyWith(rules: rules.copyWith(showTicunaFirst: v)),
          ),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            '1ª e última Quinta do mês (e Quintas feriado) viram TPL',
          ),
          value: rules.thursdayFirstAndLastTpl,
          onChanged: (v) => onChanged(
            bundle.copyWith(
              rules: rules.copyWith(
                thursdayFirstAndLastTpl: v,
                thursdayHolidayTpl: v,
              ),
            ),
          ),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Sexta 17:15 (Cidade): designar sub-partes juntas (ex: TAU-01 / TAU-02)',
          ),
          value: rules.fridayCombineSubparts,
          onChanged: (v) => onChanged(
            bundle.copyWith(rules: rules.copyWith(fridayCombineSubparts: v)),
          ),
        ),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          initialValue: rules.fridayCityRepeatMode.id,
          decoration: const InputDecoration(
            labelText: 'Repetir território de Sexta à tarde no fim de semana',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          items: [
            for (final m in FridayCityRepeatMode.values)
              DropdownMenuItem(value: m.id, child: Text(m.label)),
          ],
          onChanged: (v) {
            if (v == null) return;
            onChanged(
              bundle.copyWith(
                rules: rules.copyWith(
                  fridayCityRepeatMode: FridayCityRepeatMode.fromId(v),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: satCondCtrl,
                decoration: const InputDecoration(
                  labelText: 'Dirigentes Sábado Cidade (vírgula)',
                  hintText: 'Danilo, João',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (v) => onChanged(
                  bundle.copyWith(
                    rules: rules.copyWith(saturdayCityConductors: splitCsv(v)),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: diffCondCtrl,
                decoration: const InputDecoration(
                  labelText: 'Dirigente Semana Diferenciada',
                  hintText: 'Eduardo',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (v) => onChanged(
                  bundle.copyWith(
                    rules: rules.copyWith(
                      differentiatedWeekConductor: v.trim(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<int>(
          initialValue: rules.differentiatedWeekNumber,
          decoration: const InputDecoration(
            labelText: 'Qual semana usa a Programação Diferenciada (Lago Grande / Busca)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          items: const [
            DropdownMenuItem(value: 0, child: Text('Nenhuma')),
            DropdownMenuItem(value: 1, child: Text('Semana 1')),
            DropdownMenuItem(value: 2, child: Text('Semana 2')),
            DropdownMenuItem(value: 3, child: Text('Semana 3 (Padrão)')),
            DropdownMenuItem(value: 4, child: Text('Semana 4')),
            DropdownMenuItem(value: 5, child: Text('Semana 5')),
          ],
          onChanged: (v) {
            if (v != null) {
              onChanged(
                bundle.copyWith(
                  rules: rules.copyWith(differentiatedWeekNumber: v),
                ),
              );
            }
          },
        ),
        const SizedBox(height: 8),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Domingos alternados: Betânia Todos Juntos ↔ Betânia + Cidade',
          ),
          value: rules.sundayAlternatingBetaniaAllTogether,
          onChanged: (v) => onChanged(
            bundle.copyWith(
              rules: rules.copyWith(sundayAlternatingBetaniaAllTogether: v),
            ),
          ),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Territórios da Betânia não repetem no mês'),
          value: rules.betaniaNoRepeat,
          onChanged: (v) => onChanged(
            bundle.copyWith(rules: rules.copyWith(betaniaNoRepeat: v)),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: sunOverCtrl,
                decoration: const InputDecoration(
                  labelText: 'Rodízio Superintendentes (Dom. Betânia)',
                  hintText: 'Danilo, Eduardo',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (v) => onChanged(
                  bundle.copyWith(
                    rules: rules.copyWith(sundayBetaniaOverseers: splitCsv(v)),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 145,
              child: TextField(
                controller: sunTimeCtrl,
                decoration: const InputDecoration(
                  labelText: 'Hora Todos Juntos',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (v) => onChanged(
                  bundle.copyWith(
                    rules: rules.copyWith(sundayAllTogetherTime: v.trim()),
                  ),
                ),
              ),
            ),
          ],
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Puxar dados da Visita do SC do Hourglass'),
          subtitle: const Text(
            'Se não houver saídas cadastradas na visita, exibe "Semana da Visita do Superintendente de Circuito".',
          ),
          value: rules.pullScVisitData,
          onChanged: (v) => onChanged(
            bundle.copyWith(rules: rules.copyWith(pullScVisitData: v)),
          ),
        ),
        const Divider(),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Etiquetas Personalizadas (Feriados & Eventos)',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            TextButton.icon(
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Nova Etiqueta'),
              onPressed: () async {
                final tag = await _promptNewCustomTag(context);
                if (tag != null) {
                  await onChanged(
                    bundle.copyWith(
                      rules: rules.copyWith(
                        customTags: [...rules.customTags, tag],
                      ),
                    ),
                  );
                }
              },
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final tg in rules.customTags)
              InputChip(
                label: Text(tg.label),
                onDeleted: () {
                  onChanged(
                    bundle.copyWith(
                      rules: rules.copyWith(
                        customTags: rules.customTags
                            .where((e) => e.id != tg.id)
                            .toList(),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ],
    );
  }

  Future<FieldScheduleCustomTag?> _promptNewCustomTag(
    BuildContext context,
  ) async {
    final labelCtrl = TextEditingController();
    var colorHex = '#B45309';
    var bgColorHex = '#FEF3C7';
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: const Text('Nova Etiqueta / Cor de Linha'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: labelCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nome da tag (ex: Assembleia, Feriado Local)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final pair in const [
                      ('#B45309', '#FEF3C7', 'Âmbar / Feriado'),
                      ('#1D4ED8', '#DBEAFE', 'Azul / Visita SC'),
                      ('#0F766E', '#CCFBF1', 'Verde / Campanha'),
                      ('#7C3AED', '#EDE9FE', 'Roxo / Especial'),
                      ('#BE123C', '#FFE4E6', 'Rosa / Alerta'),
                    ])
                      ChoiceChip(
                        label: Text(pair.$3),
                        selected: bgColorHex == pair.$2,
                        onSelected: (_) => setDState(() {
                          colorHex = pair.$1;
                          bgColorHex = pair.$2;
                        }),
                      ),
                  ],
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
                child: const Text('Adicionar'),
              ),
            ],
          ),
        ),
      );
      if (ok != true || labelCtrl.text.trim().isEmpty) return null;
      return FieldScheduleCustomTag(
        id: _uuid.v4(),
        label: labelCtrl.text.trim(),
        colorHex: colorHex,
        bgColorHex: bgColorHex,
      );
    } finally {
      labelCtrl.dispose();
    }
  }

  Future<FieldScheduleTemplateSlot?> _editTemplateSlotDialog(
    BuildContext context,
    FieldScheduleTemplateSlot slot,
    List<FieldRegionStyle> regions,
  ) async {
    var weekday = slot.weekday;
    var regionId = slot.regionId;
    final timeCtrl = TextEditingController(text: slot.time);
    final actPtCtrl = TextEditingController(text: slot.activityPt);
    final actTicCtrl = TextEditingController(text: slot.activityTicuna);
    final locPtCtrl = TextEditingController(text: slot.locationPt);
    final locTicCtrl = TextEditingController(text: slot.locationTicuna);
    final condCtrl = TextEditingController(text: slot.conductor);
    final terCtrl = TextEditingController(text: slot.defaultTerritory);

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: const Text('Editar Regra Recorrente'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: weekday,
                    decoration: const InputDecoration(
                      labelText: 'Dia da semana',
                    ),
                    items: [
                      for (var d = 1; d <= 7; d++)
                        DropdownMenuItem(
                          value: d,
                          child: Text(
                            FieldSchedulePresets.ptWeekdaysShort[d - 1],
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDState(() => weekday = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: regionId,
                    decoration: const InputDecoration(labelText: 'Região'),
                    items: [
                      for (final r in regions)
                        DropdownMenuItem(value: r.id, child: Text(r.name)),
                    ],
                    onChanged: (v) {
                      if (v != null) setDState(() => regionId = v);
                    },
                  ),
                  TextField(
                    controller: timeCtrl,
                    decoration: const InputDecoration(labelText: 'Horário'),
                  ),
                  TextField(
                    controller: actPtCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Atividade (PT)',
                    ),
                  ),
                  TextField(
                    controller: actTicCtrl,
                    style: TicunaUnicodeHelper.textStyle(),
                    inputFormatters: const [TicunaInputFormatter()],
                    decoration: const InputDecoration(
                      labelText: 'Atividade (Ticuna)',
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final preset
                          in FieldSchedulePresets.commonActivityPresetsPt)
                        ActionChip(
                          label: Text(
                            preset,
                            style: const TextStyle(fontSize: 10.5),
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            actPtCtrl.text = preset;
                            final tic =
                                FieldSchedulePresets.activityTicunaByPt[preset];
                            if (tic != null) actTicCtrl.text = tic;
                          },
                        ),
                    ],
                  ),
                  TextField(
                    controller: locPtCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Local Saída (PT)',
                    ),
                  ),
                  TextField(
                    controller: locTicCtrl,
                    style: TicunaUnicodeHelper.textStyle(),
                    inputFormatters: const [TicunaInputFormatter()],
                    decoration: const InputDecoration(
                      labelText: 'Local Saída (Ticuna)',
                    ),
                  ),
                  const SizedBox(height: 6),
                  TicunaDiacriticsBar(controller: locTicCtrl, compact: true),
                  TextField(
                    controller: condCtrl,
                    decoration: const InputDecoration(labelText: 'Dirigente'),
                  ),
                  TextField(
                    controller: terCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Território Padrão',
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
                child: const Text('Salvar Regra'),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return null;
      return slot.copyWith(
        weekday: weekday,
        regionId: regionId,
        time: timeCtrl.text.trim(),
        activityPt: actPtCtrl.text.trim(),
        activityTicuna: actTicCtrl.text.trim(),
        locationPt: locPtCtrl.text.trim(),
        locationTicuna: locTicCtrl.text.trim(),
        conductor: condCtrl.text.trim(),
        defaultTerritory: terCtrl.text.trim(),
      );
    } finally {
      timeCtrl.dispose();
      actPtCtrl.dispose();
      actTicCtrl.dispose();
      locPtCtrl.dispose();
      locTicCtrl.dispose();
      condCtrl.dispose();
      terCtrl.dispose();
    }
  }

  Future<void> _exportPdf({bool printOrShare = false}) async {
    final doc = _editingSchedule;
    if (doc == null || _exporting) return;
    setState(() => _exporting = true);
    try {
      final key = _pdfCacheKeyFor(doc);
      final customTpl = _resolveCustomTemplate(doc.styleId);
      final bytes = (_lastPdfCacheKey == key && _lastPdfBytes != null)
          ? _lastPdfBytes!
          : await FieldSchedulePdfGenerator.generatePdfBytes(
              doc,
              overrideTemplate: customTpl,
            );
      _lastPdfBytes = bytes;
      _lastPdfCacheKey = key;

      final safeSlug = doc.title
          .trim()
          .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
          .toLowerCase();
      final fileName =
          '${safeSlug.isEmpty ? 'programacao_campo' : safeSlug}_${doc.styleId}.pdf';

      if (printOrShare) {
        await Printing.sharePdf(bytes: bytes, filename: fileName);
      } else {
        await BinaryFileSaver.saveBytes(
          fileName: fileName,
          bytes: bytes,
          mimeType: 'application/pdf',
          dialogTitle: 'Exportar Programação de Campo em PDF',
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF "$fileName" gerado com sucesso!')),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao exportar PDF da Programação de Campo', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao gerar PDF: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Mantém HourglassWorkspace aquecido para leitura instantânea de Visita SC & S-13
    ref.watch(hourglassWorkspaceStreamProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isWide = MediaQuery.of(context).size.width >= 960;

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                key: const Key('btn_new_field_schedule'),
                onPressed: _openGenerateMonthDialog,
                icon: const Icon(Icons.auto_awesome, size: 18),
                label: const Text('Gerar Mês Automático'),
              ),
              OutlinedButton.icon(
                key: const Key('btn_field_schedule_territories'),
                onPressed: _openTerritoryRegistryModal,
                icon: const Icon(Icons.map_outlined, size: 18),
                label: const Text('Cadastro Territórios'),
              ),
              OutlinedButton.icon(
                key: const Key('btn_field_schedule_template'),
                onPressed: _openWeeklyTemplateEditor,
                icon: const Icon(Icons.repeat_rounded, size: 18),
                label: const Text('Padrão Semanal'),
              ),
              if (_editingSchedule != null) ...[
                OutlinedButton.icon(
                  onPressed: _duplicateCurrentToNextMonth,
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                  label: const Text('Clonar Próx. Mês'),
                ),
                FilledButton.tonalIcon(
                  key: const Key('btn_field_schedule_export_pdf'),
                  onPressed: _exporting ? null : () => _exportPdf(),
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                  label: Text(_exporting ? 'Gerando...' : 'Exportar PDF'),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: isWide
              ? Row(
                  children: [
                    SizedBox(
                      width: 260,
                      child: _buildSchedulesListPane(isDark),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: _editingSchedule == null
                          ? _buildEmptyState()
                          : Row(
                              children: [
                                Expanded(
                                  flex: 6,
                                  child: _buildScheduleEditorPane(isDark),
                                ),
                                const VerticalDivider(width: 1),
                                Expanded(
                                  flex: 5,
                                  child: _buildVisualPreviewPane(isDark),
                                ),
                              ],
                            ),
                    ),
                  ],
                )
              : (_editingSchedule == null
                    ? _buildSchedulesListPane(isDark)
                    : Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            child: Row(
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.arrow_back),
                                  onPressed: () => setState(() {
                                    _editingSchedule = null;
                                    _selectedScheduleId = null;
                                  }),
                                ),
                                Expanded(
                                  child: SegmentedButton<bool>(
                                    segments: const [
                                      ButtonSegment(
                                        value: false,
                                        label: Text('Editar'),
                                      ),
                                      ButtonSegment(
                                        value: true,
                                        label: Text('Estilos & Prévia'),
                                      ),
                                    ],
                                    selected: {_showPreviewMobile},
                                    onSelectionChanged: (s) => setState(
                                      () => _showPreviewMobile = s.first,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          Expanded(
                            child: _showPreviewMobile
                                ? _buildVisualPreviewPane(isDark)
                                : _buildScheduleEditorPane(isDark),
                          ),
                        ],
                      )),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.calendar_view_month_outlined,
              size: 56,
              color: AppTheme.primaryBlue,
            ),
            const SizedBox(height: 12),
            const Text(
              'Nenhuma programação selecionada',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              'Clique em "Gerar Mês Automático" para montar o calendário do mês com o padrão semanal Ticuna/PT, feriados e territórios, e exportar ou personalizar qualquer modelo de PDF.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _openGenerateMonthDialog,
              icon: const Icon(Icons.auto_awesome),
              label: const Text('Gerar Primeiro Mês'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSchedulesListPane(bool isDark) {
    return StreamBuilder<List<FieldScheduleDocument>>(
      stream: _manager.watchSchedules(),
      builder: (ctx, snap) {
        final list = snap.data ?? const [];
        if (list.isEmpty) return _buildEmptyState();
        return ListView.separated(
          padding: const EdgeInsets.all(8),
          itemCount: list.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (_, idx) {
            final s = list[idx];
            final selected = s.id == _selectedScheduleId;
            return ListTile(
              selected: selected,
              selectedTileColor: AppTheme.primaryBlue.withValues(alpha: 0.12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(
                  color: selected ? AppTheme.primaryBlue : Colors.grey.shade300,
                ),
              ),
              title: Text(
                s.mainHeading,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
              subtitle: Text(
                '${s.entries.length} saídas · ${_styleDisplayName(s.styleId)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
              trailing: IconButton(
                tooltip: 'Excluir programação',
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () async {
                  await _manager.deleteSchedule(s.id);
                  if (_selectedScheduleId == s.id) {
                    setState(() {
                      _selectedScheduleId = null;
                      _editingSchedule = null;
                    });
                  }
                },
              ),
              onTap: () => _bindSchedule(s),
            );
          },
        );
      },
    );
  }

  Widget _buildScheduleEditorPane(bool isDark) {
    final doc = _editingSchedule!;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _headingCtrl,
                  onChanged: (_) => _scheduleAutoSave(),
                  decoration: const InputDecoration(
                    labelText: 'Título Principal (ex: TORÜ PURACÜ | DEZẼBRUARÜ 2026 GU)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _subtitleCtrl,
                  onChanged: (_) => _scheduleAutoSave(),
                  decoration: const InputDecoration(
                    labelText: 'Subtítulo da Congregação',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _footerCtrl,
                  onChanged: (_) => _scheduleAutoSave(),
                  decoration: const InputDecoration(
                    labelText: 'Nota / Rodapé Institucional (opcional)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 12,
                  children: [
                    FilterChip(
                      label: const Text(
                        'Ticuna primeiro (PT entre parênteses)',
                      ),
                      selected: doc.showTicunaFirst,
                      onSelected: (v) => _updateAndSaveSchedule(
                        doc.copyWith(showTicunaFirst: v),
                      ),
                    ),
                    FilterChip(
                      label: const Text('Ilustrações abaixo da tabela'),
                      selected: doc.includeBottomIllustrations,
                      onSelected: (v) => _updateAndSaveSchedule(
                        doc.copyWith(includeBottomIllustrations: v),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            Text(
              'Saídas Programadas (${doc.entries.length})',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            FilledButton.tonalIcon(
              key: const Key('btn_add_schedule_row'),
              onPressed: () => _editOrAddRow(),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Adicionar Saída'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < doc.entries.length; i++)
          _buildEditableEntryCard(doc, doc.entries[i], i),
      ],
    );
  }

  Widget _buildEditableEntryCard(
    FieldScheduleDocument doc,
    FieldScheduleEntry e,
    int index,
  ) {
    final reg = FieldSchedulePresets.resolveRegion(doc.regions, e.regionId);
    final hex = e.regionColorHex.replaceFirst('#', '');
    final colorInt = int.tryParse(hex, radix: 16);
    final stripeColor = colorInt != null
        ? Color(0xFF000000 | colorInt)
        : AppTheme.primaryBlue;

    return Card(
      margin: const EdgeInsets.only(bottom: 7),
      child: IntrinsicHeight(
        child: Row(
          children: [
            Container(
              width: 5,
              decoration: BoxDecoration(
                color: stripeColor,
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(12),
                ),
              ),
            ),
            Expanded(
              child: ListTile(
                dense: true,
                title: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${e.dayLabel} · ${e.time}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: stripeColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        reg.name,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: stripeColor,
                        ),
                      ),
                    ),
                    if (e.isHolidayOrSpecial && e.subLabel.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          e.subLabel,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFFB45309),
                          ),
                        ),
                      ),
                  ],
                ),
                subtitle: Text(
                  '${doc.showTicunaFirst && e.activityTicuna.trim().isNotEmpty ? '${e.activityTicuna} (${e.activityPt})' : e.activityPt} · Saída: ${doc.showTicunaFirst && e.locationTicuna.trim().isNotEmpty ? '${e.locationTicuna} (${e.locationPt})' : e.locationPt} · Dir.: ${e.conductor}${e.territory.isNotEmpty ? ' · Terr.: ${e.territory}' : ''}',
                  style: TicunaUnicodeHelper.textStyle(fontSize: 12),
                ),
                trailing: Wrap(
                  spacing: 2,
                  children: [
                    IconButton(
                      tooltip: 'Editar saída',
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => _editOrAddRow(existing: e),
                    ),
                    IconButton(
                      tooltip: 'Excluir saída',
                      icon: const Icon(
                        Icons.delete_outline,
                        size: 18,
                        color: Colors.redAccent,
                      ),
                      onPressed: () async {
                        final next = List<FieldScheduleEntry>.from(doc.entries)
                          ..removeAt(index);
                        await _updateAndSaveSchedule(
                          doc.copyWith(entries: next),
                        );
                      },
                    ),
                  ],
                ),
                onTap: () => _editOrAddRow(existing: e),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _generatePreviewNow(FieldScheduleDocument doc) async {
    if (_generatingPreview) return;
    final cacheKey = _pdfCacheKeyFor(doc);
    setState(() {
      _generatingPreview = true;
      _previewError = null;
    });
    try {
      final customTpl = _resolveCustomTemplate(doc.styleId);
      final bytes = (_lastPdfCacheKey == cacheKey && _lastPdfBytes != null)
          ? _lastPdfBytes!
          : await FieldSchedulePdfGenerator.generatePdfBytes(
              doc,
              overrideTemplate: customTpl,
            );
      if (!mounted) return;
      _lastPdfBytes = bytes;
      _lastPdfCacheKey = cacheKey;

      List<Uint8List> pages = const [];
      try {
        pages = await FieldSchedulePdfGenerator.renderPngPages(
          bytes,
          dpi: 130,
        ).timeout(const Duration(seconds: 7));
      } catch (e, st) {
        AppLogger.warning(
          'Rasterização PDF indisponível neste ambiente, exibindo prévia vetorial',
          e,
          st,
        );
      }
      if (!mounted) return;
      setState(() {
        _generatingPreview = false;
        if (pages.isNotEmpty) {
          _previewPages = pages;
          _previewPagesCacheKey = cacheKey;
          _previewError = null;
        } else {
          _previewPages = null;
          _previewError = 'Prévia rasterizada indisponível neste navegador/dispositivo. Exibindo prévia visual interativa — toque em "Baixar PDF" para abrir o arquivo final.';
        }
      });
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar prévia da programação de campo', e, st);
      if (!mounted) return;
      setState(() {
        _generatingPreview = false;
        _previewError = 'Não foi possível gerar o PDF: $e';
      });
    }
  }

  Future<void> _exportTemplateFile(FieldSchedulePdfTemplate template) async {
    final safeSlug = template.name
        .trim()
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .toLowerCase();
    final fileName =
        '${safeSlug.isEmpty ? 'modelo_programacao' : safeSlug}.json';
    final bytes = Uint8List.fromList(utf8.encode(template.toPrettyJson()));
    await BinaryFileSaver.saveBytes(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/json',
      dialogTitle: 'Exportar Modelo Visual de Programação (.json)',
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Modelo "$fileName" exportado!')));
  }

  Future<void> _handleTemplateExportMenu(
    FieldScheduleDocument doc,
    String action,
  ) async {
    final tpl = _resolveEffectiveTemplate(doc.styleId);
    if (action == 'export_json') {
      await _exportTemplateFile(tpl);
      return;
    }
    if (action == 'copy_json') {
      await Clipboard.setData(ClipboardData(text: tpl.toPrettyJson()));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('JSON do modelo copiado para a área de transferência!'),
        ),
      );
      return;
    }
    if (action == 'export_html') {
      final payload = FieldScheduleRenderPayload.fromDocument(doc);
      final html = FieldScheduleHtmlExporter.exportHtml(payload, tpl);
      final safeSlug = doc.title
          .trim()
          .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
          .toLowerCase();
      final fileName = '${safeSlug.isEmpty ? 'programacao' : safeSlug}.html';
      await BinaryFileSaver.saveBytes(
        fileName: fileName,
        bytes: Uint8List.fromList(utf8.encode(html)),
        mimeType: 'text/html',
        dialogTitle: 'Exportar Programação em HTML',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('HTML "$fileName" exportado!')));
    }
  }

  Future<void> _openImportTemplateDialog(FieldScheduleDocument doc) async {
    final jsonCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    String? errorMsg;
    try {
      final saved = await showDialog<FieldSchedulePdfTemplate>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDState) => AlertDialog(
            title: const Text('Importar Modelo de Programação (.json)'),
            content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Importe um arquivo JSON de modelo (ou cole abaixo) para usar e editar no app sem alterar código.',
                      style: TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: () async {
                            try {
                              final picked = await FilePicker.pickFiles(
                                type: FileType.custom,
                                allowedExtensions: const ['json'],
                              );
                              if (picked.isEmpty) {
                                return;
                              }
                              final bytes =
                                  await FinanceAttachmentStore.readPickedFileBytes(
                                    picked.first,
                                  );
                              if (bytes == null) return;
                              final decoded = utf8.decode(
                                bytes,
                                allowMalformed: false,
                              );
                              setDState(() {
                                jsonCtrl.text = decoded;
                                errorMsg = null;
                                try {
                                  final parsed =
                                      FieldSchedulePdfTemplate.parseJson(
                                        decoded,
                                      );
                                  if (nameCtrl.text.trim().isEmpty) {
                                    nameCtrl.text = parsed.name;
                                  }
                                } catch (_) {
                                  // Validação final acontece ao importar.
                                }
                              });
                            } catch (e) {
                              setDState(
                                () => errorMsg = 'Erro ao ler arquivo: $e',
                              );
                            }
                          },
                          icon: const Icon(
                            Icons.upload_file_outlined,
                            size: 18,
                          ),
                          label: const Text('Escolher arquivo .json'),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () {
                            final base = _resolveEffectiveTemplate(doc.styleId);
                            setDState(() {
                              jsonCtrl.text = base.toPrettyJson();
                              nameCtrl.text = '${base.name} (Cópia)';
                              errorMsg = null;
                            });
                          },
                          child: const Text('Carregar atual como base'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nome do Modelo (opcional)',
                        hintText: 'Ex.: Padrão A4 Festivo ou Modelo Circuito',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: jsonCtrl,
                      maxLines: 10,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'JSON do Modelo',
                        hintText: '{ "schemaVersion": 1, "name": "...", ... }',
                        border: OutlineInputBorder(),
                        alignLabelWithHint: true,
                      ),
                    ),
                    if (errorMsg != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        errorMsg!,
                        style: const TextStyle(
                          color: Colors.redAccent,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              FilledButton.icon(
                onPressed: () async {
                  try {
                    var parsed = FieldSchedulePdfTemplate.parseJson(
                      jsonCtrl.text,
                    );
                    if (nameCtrl.text.trim().isNotEmpty) {
                      parsed = parsed.copyWith(name: nameCtrl.text.trim());
                    }
                    final stored = await _manager.saveCustomPdfTemplate(parsed);
                    if (ctx.mounted) Navigator.pop(ctx, stored);
                  } catch (e) {
                    setDState(() => errorMsg = 'JSON inválido: $e');
                  }
                },
                icon: const Icon(Icons.check_outlined, size: 18),
                label: const Text('Importar e Aplicar'),
              ),
            ],
          ),
        ),
      );
      if (saved != null && mounted) {
        final nextDoc = doc.copyWith(
          styleId: saved.id,
          updatedAt: DateTime.now(),
        );
        await _updateAndSaveSchedule(nextDoc);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Modelo "${saved.name}" aplicado!')),
          );
        }
      }
    } finally {
      jsonCtrl.dispose();
      nameCtrl.dispose();
    }
  }

  Future<void> _openCustomizeTemplateDialog(
    FieldScheduleDocument doc, {
    FieldSchedulePdfTemplate? baseTemplate,
  }) async {
    final seed = baseTemplate ?? _resolveEffectiveTemplate(doc.styleId);
    final isCloneOfBuiltIn = seed.isBuiltIn;
    final nameCtrl = TextEditingController(
      text: isCloneOfBuiltIn ? '${seed.name} (Personalizado)' : seed.name,
    );
    final descCtrl = TextEditingController(text: seed.description);
    final marginTopCtrl = TextEditingController(
      text: seed.marginTopMm.toStringAsFixed(1),
    );
    final marginSideCtrl = TextEditingController(
      text: seed.marginLeftMm.toStringAsFixed(1),
    );
    final marginBottomCtrl = TextEditingController(
      text: seed.marginBottomMm.toStringAsFixed(1),
    );
    final titlePtCtrl = TextEditingController(
      text: seed.typography.titlePt.toStringAsFixed(1),
    );
    final actMainPtCtrl = TextEditingController(
      text: seed.typography.actMainPt.toStringAsFixed(1),
    );
    final headerStartCtrl = TextEditingController(
      text: seed.colors.headerStartHex,
    );
    final headerBorderCtrl = TextEditingController(
      text: seed.colors.headerBorderHex,
    );
    final tableHeaderBgCtrl = TextEditingController(
      text: seed.colors.tableHeaderBgHex,
    );
    final dayNumBgCtrl = TextEditingController(text: seed.colors.dayNumBgHex);
    final weekBarBgCtrl = TextEditingController(text: seed.colors.weekBarBgHex);
    final pageBgCtrl = TextEditingController(text: seed.colors.pageBgHex);
    final colsCtrl = TextEditingController(
      text: seed.columnWidthsPct.map((e) => e.toStringAsFixed(1)).join(', '),
    );

    var pageFormat = seed.pageFormat;
    var showLegend = seed.showLegendBar;
    var showIllustrations = seed.showFooterIllustrations;
    var showFooterBar = seed.showFooterBar;
    var showMetaWeekBanner = seed.showMetaWeekBanner;
    var saveAsNewCopy = isCloneOfBuiltIn;
    String? formErr;

    try {
      final saved = await showDialog<FieldSchedulePdfTemplate>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDState) => AlertDialog(
            title: Text(
              isCloneOfBuiltIn
                  ? 'Personalizar Cópia do Modelo'
                  : 'Editar Modelo Visual',
            ),
            content: SizedBox(
              width: 580,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nome do Modelo',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: descCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Descrição',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: pageFormat,
                      decoration: const InputDecoration(
                        labelText: 'Formato & Paginação',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'a4_portrait',
                          child: Text('A4 Retrato Multi-Página (Oficial)'),
                        ),
                        DropdownMenuItem(
                          value: 'wide_270_multipage',
                          child: Text('Cartão Largo 270mm Multi-Página'),
                        ),
                        DropdownMenuItem(
                          value: 'a4_landscape',
                          child: Text('A4 Paisagem Multi-Página'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setDState(() => pageFormat = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: marginTopCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Margem Sup (mm)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: marginSideCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Laterais (mm)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: marginBottomCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Margem Inf (mm)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: titlePtCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Título (pt)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: actMainPtCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Texto Atividade (pt)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: headerStartCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Cor Cabeçalho (Hex)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: headerBorderCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Borda Dourada (Hex)',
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
                          child: TextField(
                            controller: tableHeaderBgCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Cabeçalho Tabela (Hex)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: dayNumBgCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Pílula do Dia (Hex)',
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
                          child: TextField(
                            controller: weekBarBgCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Faixa Semana (Hex)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: pageBgCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Fundo Página (Hex)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: colsCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Largura das 6 Colunas (%)',
                        hintText: '11.0, 8.5, 41.0, 17.5, 12.0, 10.0',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 6),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Mostrar barra de legendas das localidades',
                      ),
                      value: showLegend,
                      onChanged: (v) => setDState(() => showLegend = v ?? true),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Mostrar pílula da 1ª semana no meta-cabeçalho',
                      ),
                      value: showMetaWeekBanner,
                      onChanged: (v) =>
                          setDState(() => showMetaWeekBanner = v ?? false),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Incluir ilustrações finais'),
                      value: showIllustrations,
                      onChanged: (v) =>
                          setDState(() => showIllustrations = v ?? true),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Incluir barra de rodapé em 3 colunas'),
                      value: showFooterBar,
                      onChanged: (v) =>
                          setDState(() => showFooterBar = v ?? true),
                    ),
                    if (!isCloneOfBuiltIn)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Salvar como nova cópia'),
                        value: saveAsNewCopy,
                        onChanged: (v) =>
                            setDState(() => saveAsNewCopy = v ?? false),
                      ),
                    if (formErr != null)
                      Text(
                        formErr!,
                        style: const TextStyle(
                          color: Colors.redAccent,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              FilledButton.icon(
                onPressed: () async {
                  final parsedCols = colsCtrl.text
                      .split(',')
                      .map((s) => double.tryParse(s.trim()))
                      .whereType<double>()
                      .toList();
                  if (parsedCols.length != 6 || parsedCols.any((w) => w <= 0)) {
                    setDState(
                      () => formErr = 'Informe 6 percentuais válidos separados por vírgula.',
                    );
                    return;
                  }
                  double parseD(String raw, double fb, double min, double max) {
                    final v = double.tryParse(raw.trim().replaceAll(',', '.'));
                    if (v == null) return fb;
                    return v.clamp(min, max).toDouble();
                  }

                  final nextTpl = seed.copyWith(
                    id: saveAsNewCopy ? '' : seed.id,
                    name: nameCtrl.text.trim().isEmpty
                        ? 'Modelo Customizado'
                        : nameCtrl.text.trim(),
                    description: descCtrl.text.trim(),
                    isBuiltIn: false,
                    pageFormat: pageFormat,
                    marginTopMm: parseD(
                      marginTopCtrl.text,
                      seed.marginTopMm,
                      2.0,
                      30.0,
                    ),
                    marginRightMm: parseD(
                      marginSideCtrl.text,
                      seed.marginRightMm,
                      2.0,
                      30.0,
                    ),
                    marginBottomMm: parseD(
                      marginBottomCtrl.text,
                      seed.marginBottomMm,
                      2.0,
                      30.0,
                    ),
                    marginLeftMm: parseD(
                      marginSideCtrl.text,
                      seed.marginLeftMm,
                      2.0,
                      30.0,
                    ),
                    columnWidthsPct: parsedCols,
                    colors: seed.colors.copyWith(
                      headerStartHex: headerStartCtrl.text.trim(),
                      headerBorderHex: headerBorderCtrl.text.trim(),
                      tableHeaderBgHex: tableHeaderBgCtrl.text.trim(),
                      dayNumBgHex: dayNumBgCtrl.text.trim(),
                      weekBarBgHex: weekBarBgCtrl.text.trim(),
                      pageBgHex: pageBgCtrl.text.trim(),
                    ),
                    typography: seed.typography.copyWith(
                      titlePt: parseD(
                        titlePtCtrl.text,
                        seed.typography.titlePt,
                        10.0,
                        32.0,
                      ),
                      actMainPt: parseD(
                        actMainPtCtrl.text,
                        seed.typography.actMainPt,
                        6.0,
                        16.0,
                      ),
                    ),
                    showLegendBar: showLegend,
                    showMetaWeekBanner: showMetaWeekBanner,
                    showFooterIllustrations: showIllustrations,
                    showFooterBar: showFooterBar,
                  );
                  final stored = await _manager.saveCustomPdfTemplate(nextTpl);
                  if (ctx.mounted) Navigator.pop(ctx, stored);
                },
                icon: const Icon(Icons.save_outlined, size: 18),
                label: const Text('Salvar Modelo'),
              ),
            ],
          ),
        ),
      );
      if (saved != null && mounted) {
        await _updateAndSaveSchedule(
          doc.copyWith(styleId: saved.id, updatedAt: DateTime.now()),
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Modelo "${saved.name}" salvo e ativado!')),
          );
        }
      }
    } finally {
      nameCtrl.dispose();
      descCtrl.dispose();
      marginTopCtrl.dispose();
      marginSideCtrl.dispose();
      marginBottomCtrl.dispose();
      titlePtCtrl.dispose();
      actMainPtCtrl.dispose();
      headerStartCtrl.dispose();
      headerBorderCtrl.dispose();
      tableHeaderBgCtrl.dispose();
      dayNumBgCtrl.dispose();
      weekBarBgCtrl.dispose();
      pageBgCtrl.dispose();
      colsCtrl.dispose();
    }
  }

  Widget _buildVisualPreviewPane(bool isDark) {
    final doc = _editingSchedule!;
    final isCustomActive = _resolveCustomTemplate(doc.styleId) != null;
    final selectedBuiltIn = isCustomActive
        ? null
        : FieldSchedulePdfStyle.fromId(doc.styleId);
    final cacheKey = _pdfCacheKeyFor(doc);
    final hasValidRaster =
        _previewPages != null &&
        _previewPages!.isNotEmpty &&
        _previewPagesCacheKey == cacheKey;

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        const Text(
          'Modelos de PDF (Oficiais & Importados)',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
        const SizedBox(height: 8),
        for (final style in FieldSchedulePdfStyle.values)
          Card(
            margin: const EdgeInsets.only(bottom: 6),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(
                color: selectedBuiltIn?.id == style.id
                    ? AppTheme.primaryBlue
                    : Colors.grey.shade300,
              ),
            ),
            child: ListTile(
              dense: true,
              leading: Icon(
                selectedBuiltIn?.id == style.id
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: AppTheme.primaryBlue,
              ),
              title: Text(
                style.name,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              subtitle: Text(
                style.description,
                style: const TextStyle(fontSize: 11),
              ),
              onTap: () =>
                  _updateAndSaveSchedule(doc.copyWith(styleId: style.id)),
            ),
          ),
        if (_customTemplates.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text(
            'Modelos Customizados / Importados',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
          const SizedBox(height: 6),
          for (final custom in _customTemplates)
            Card(
              margin: const EdgeInsets.only(bottom: 6),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(
                  color: doc.styleId == custom.id
                      ? AppTheme.primaryBlue
                      : Colors.grey.shade300,
                ),
              ),
              child: ListTile(
                dense: true,
                leading: Icon(
                  doc.styleId == custom.id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: AppTheme.primaryBlue,
                ),
                title: Text(
                  custom.name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                subtitle: Text(
                  '${custom.pageFormat}${custom.description.trim().isNotEmpty ? ' · ${custom.description}' : ''}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Personalizar visual',
                      icon: const Icon(Icons.tune_outlined, size: 18),
                      onPressed: () => _openCustomizeTemplateDialog(
                        doc,
                        baseTemplate: custom,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Exportar JSON',
                      icon: const Icon(Icons.download_outlined, size: 18),
                      onPressed: () => _exportTemplateFile(custom),
                    ),
                    IconButton(
                      tooltip: 'Excluir modelo',
                      icon: const Icon(
                        Icons.delete_outline,
                        size: 18,
                        color: Colors.redAccent,
                      ),
                      onPressed: () async {
                        await _manager.deleteCustomPdfTemplate(custom.id);
                        if (!mounted) return;
                        if (doc.styleId == custom.id) {
                          await _updateAndSaveSchedule(
                            doc.copyWith(
                              styleId:
                                  FieldSchedulePdfStyle.ticunaOfficialA4.id,
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
                onTap: () =>
                    _updateAndSaveSchedule(doc.copyWith(styleId: custom.id)),
              ),
            ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _exporting ? null : () => _exportPdf(),
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
              label: const Text('Baixar PDF'),
            ),
            OutlinedButton.icon(
              onPressed: _exporting
                  ? null
                  : () => _exportPdf(printOrShare: true),
              icon: const Icon(Icons.share_outlined, size: 18),
              label: const Text('Compartilhar / Imprimir'),
            ),
            OutlinedButton.icon(
              key: const Key('btn_generate_schedule_preview'),
              onPressed: _generatingPreview
                  ? null
                  : () => _generatePreviewNow(doc),
              icon: _generatingPreview
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh, size: 18),
              label: Text(
                _generatingPreview
                    ? 'Gerando prévia...'
                    : 'Gerar Prévia Real PDF',
              ),
            ),
            OutlinedButton.icon(
              key: const Key('btn_import_schedule_template'),
              onPressed: () => _openImportTemplateDialog(doc),
              icon: const Icon(Icons.file_upload_outlined, size: 18),
              label: const Text('Importar Modelo (.json)'),
            ),
            OutlinedButton.icon(
              key: const Key('btn_customize_schedule_template'),
              onPressed: () => _openCustomizeTemplateDialog(doc),
              icon: const Icon(Icons.palette_outlined, size: 18),
              label: const Text('Personalizar / Clonar Visual'),
            ),
            PopupMenuButton<String>(
              key: const Key('btn_export_schedule_template'),
              onSelected: (action) => _handleTemplateExportMenu(doc, action),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'export_json',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.code_outlined, size: 18),
                    title: Text('Exportar Modelo (.json)'),
                  ),
                ),
                PopupMenuItem(
                  value: 'copy_json',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.copy_all_outlined, size: 18),
                    title: Text('Copiar JSON do Modelo'),
                  ),
                ),
                PopupMenuItem(
                  value: 'export_html',
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.html_outlined, size: 18),
                    title: Text('Exportar Programação em HTML (.html)'),
                  ),
                ),
              ],
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.ios_share_outlined, size: 18),
                    SizedBox(width: 6),
                    Text('Exportar Modelo / HTML'),
                    Icon(Icons.arrow_drop_down, size: 18),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (_previewError != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.amber.withValues(alpha: 0.4)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: Color(0xFFB45309),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _previewError!,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (hasValidRaster)
          Column(
            children: [
              for (var p = 0; p < _previewPages!.length; p++)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 8,
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Image.memory(_previewPages![p]),
                ),
            ],
          )
        else
          _buildInstantVisualSheetPreview(doc),
      ],
    );
  }

  Widget _buildInstantVisualSheetPreview(FieldScheduleDocument doc) {
    final tpl = _resolveEffectiveTemplate(doc.styleId);
    final hdrStart = _parseHexColor(
      tpl.colors.headerStartHex,
      const Color(0xFF0F2342),
    );
    final hdrMid = _parseHexColor(
      tpl.colors.headerMidHex,
      const Color(0xFF1B3B6F),
    );
    final hdrEnd = _parseHexColor(
      tpl.colors.headerEndHex,
      const Color(0xFF244C8A),
    );
    final hdrBorder = _parseHexColor(
      tpl.colors.headerBorderHex,
      const Color(0xFFD4A14A),
    );
    final eyebrowCol = _parseHexColor(
      tpl.colors.eyebrowHex,
      const Color(0xFFE8C988),
    );
    final dayNumBg = _parseHexColor(
      tpl.colors.dayNumBgHex,
      const Color(0xFF1B3B6F),
    );
    final byDate = <String, List<FieldScheduleEntry>>{};
    final sorted = List<FieldScheduleEntry>.from(doc.entries)
      ..sort((a, b) {
        final cmp = a.dateIso.compareTo(b.dateIso);
        return cmp != 0 ? cmp : a.time.compareTo(b.time);
      });
    for (final e in sorted) {
      byDate.putIfAbsent(e.dateIso, () => []).add(e);
    }
    final dateKeys = byDate.keys.toList()..sort();

    Color regionAccent(String id, String hex) {
      final low = id.toLowerCase();
      if (low.contains('bet')) return const Color(0xFF15803D);
      if (low.contains('lago')) return const Color(0xFFC2590A);
      if (low.contains('zoom')) return const Color(0xFF6D28D9);
      return const Color(0xFF1D4ED8);
    }

    Color regionTagBg(String id) {
      final low = id.toLowerCase();
      if (low.contains('bet')) return const Color(0xFFDCFCE7);
      if (low.contains('lago')) return const Color(0xFFFFEDD5);
      if (low.contains('zoom')) return const Color(0xFFEDE9FE);
      return const Color(0xFFDBEAFE);
    }

    Color regionTagFg(String id) {
      final low = id.toLowerCase();
      if (low.contains('bet')) return const Color(0xFF166534);
      if (low.contains('lago')) return const Color(0xFF9A3412);
      if (low.contains('zoom')) return const Color(0xFF5B21B6);
      return const Color(0xFF1E40AF);
    }

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF2F8),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFD4DDEA), width: 1.2),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [hdrStart, hdrMid, hdrEnd],
                  stops: const [0.0, 0.6, 1.0],
                ),
                border: Border(
                  bottom: BorderSide(color: hdrBorder, width: 3.5),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    doc.eyebrow.toUpperCase(),
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.0,
                      color: eyebrowCol,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    doc.mainHeading,
                    style: TicunaUnicodeHelper.textStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  if (doc.congregationSubtitle.trim().isNotEmpty)
                    Text(
                      doc.congregationSubtitle,
                      style: TicunaUnicodeHelper.textStyle(
                        fontSize: 10.5,
                        color: const Color(0xFFD6E3F8),
                      ),
                    ),
                ],
              ),
            ),
            Container(
              color: const Color(0xFFF8FAFD),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final r in doc.regions)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0xFFDCE4F0)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: regionAccent(r.id, r.colorHex),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            r.name,
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF334155),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFFE2E8F0)),
            if (dateKeys.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(
                  child: Text(
                    'Nenhuma saída programada neste documento.',
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                  ),
                ),
              )
            else
              for (var dIdx = 0; dIdx < dateKeys.length; dIdx++)
                Builder(
                  builder: (_) {
                    final dayEntries = byDate[dateKeys[dIdx]]!;
                    final first = dayEntries.first;
                    final dt = first.parsedDate;
                    final wd = dt != null
                        ? FieldSchedulePresets.ptWeekdaysUpper[dt.weekday - 1]
                        : first.dayLabel.toUpperCase();
                    final dayNum = dt != null
                        ? dt.day.toString().padLeft(2, '0')
                        : '';
                    final hasHoliday = dayEntries.any(
                      (e) =>
                          e.isHolidayOrSpecial &&
                          e.highlightBadge.toLowerCase().contains('feriado'),
                    );
                    final hasSc =
                        !hasHoliday &&
                        dayEntries.any(
                          (e) =>
                              e.isHolidayOrSpecial &&
                              e.highlightBadge.toLowerCase().contains('sc'),
                        );
                    final isEven = dIdx.isOdd;
                    final dayBg = hasHoliday
                        ? const Color(0xFFFEF3C7)
                        : (hasSc
                              ? const Color(0xFFDBEAFE)
                              : (isEven
                                    ? const Color(0xFFE9F0FA)
                                    : const Color(0xFFF1F5FB)));
                    final rowBg = hasHoliday
                        ? const Color(0xFFFFFBEB)
                        : (hasSc
                              ? const Color(0xFFF0F7FF)
                              : (isEven
                                    ? const Color(0xFFF8FAFD)
                                    : Colors.white));
                    final pillBg = hasHoliday
                        ? const Color(0xFFB45309)
                        : (hasSc ? const Color(0xFF1D4ED8) : dayNumBg);

                    return Container(
                      decoration: const BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: Color(0xFFC8D5E6),
                            width: 1.5,
                          ),
                        ),
                      ),
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Container(
                              width: 72,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: dayBg,
                                border: const Border(
                                  right: BorderSide(color: Color(0xFFD5DFEC)),
                                ),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    wd,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF1E3A5F),
                                    ),
                                  ),
                                  if (dayNum.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: pillBg,
                                        borderRadius: BorderRadius.circular(7),
                                      ),
                                      child: Text(
                                        dayNum,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Expanded(
                              child: Container(
                                color: rowBg,
                                child: Column(
                                  children: [
                                    for (
                                      var j = 0;
                                      j < dayEntries.length;
                                      j++
                                    ) ...[
                                      if (j > 0)
                                        const Divider(
                                          height: 1,
                                          color: Color(0xFFE6ECF4),
                                        ),
                                      Builder(
                                        builder: (_) {
                                          final e = dayEntries[j];
                                          final reg =
                                              FieldSchedulePresets.resolveRegion(
                                                doc.regions,
                                                e.regionId,
                                              );
                                          final accent = regionAccent(
                                            reg.id,
                                            reg.colorHex,
                                          );
                                          final actP =
                                              doc.showTicunaFirst &&
                                                  e.activityTicuna
                                                      .trim()
                                                      .isNotEmpty
                                              ? e.activityTicuna
                                              : e.activityPt;
                                          final actS =
                                              doc.showTicunaFirst &&
                                                  e.activityTicuna
                                                      .trim()
                                                      .isNotEmpty
                                              ? '(${e.activityPt})'
                                              : (e.activityTicuna
                                                        .trim()
                                                        .isNotEmpty
                                                    ? '(${e.activityTicuna})'
                                                    : '');
                                          final locP =
                                              doc.showTicunaFirst &&
                                                  e.locationTicuna
                                                      .trim()
                                                      .isNotEmpty
                                              ? e.locationTicuna
                                              : e.locationPt;

                                          return Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 6,
                                            ),
                                            child: Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.center,
                                              children: [
                                                Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 6,
                                                        vertical: 2,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: const Color(
                                                      0xFFEEF3FA,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          6,
                                                        ),
                                                    border: Border.all(
                                                      color: const Color(
                                                        0xFFD5E0F0,
                                                      ),
                                                    ),
                                                  ),
                                                  child: Text(
                                                    e.time,
                                                    style: const TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Color(0xFF0F2342),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Container(
                                                  width: 3,
                                                  height: 30,
                                                  color: accent,
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Wrap(
                                                        spacing: 5,
                                                        runSpacing: 2,
                                                        crossAxisAlignment:
                                                            WrapCrossAlignment
                                                                .center,
                                                        children: [
                                                          Container(
                                                            padding:
                                                                const EdgeInsets.symmetric(
                                                                  horizontal: 5,
                                                                  vertical: 1,
                                                                ),
                                                            decoration: BoxDecoration(
                                                              color:
                                                                  regionTagBg(
                                                                    reg.id,
                                                                  ),
                                                              borderRadius:
                                                                  BorderRadius.circular(
                                                                    4,
                                                                  ),
                                                            ),
                                                            child: Text(
                                                              reg.name
                                                                  .toUpperCase(),
                                                              style: TextStyle(
                                                                fontSize: 8.5,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                                color:
                                                                    regionTagFg(
                                                                      reg.id,
                                                                    ),
                                                              ),
                                                            ),
                                                          ),
                                                          Text(
                                                            actP,
                                                            style: TicunaUnicodeHelper.textStyle(
                                                              fontSize: 10.5,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                              color:
                                                                  const Color(
                                                                    0xFF0F172A,
                                                                  ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                      if (actS.isNotEmpty)
                                                        Text(
                                                          '$actS · $locP · ${e.conductor}',
                                                          style:
                                                              TicunaUnicodeHelper.textStyle(
                                                                fontSize: 9.5,
                                                                color:
                                                                    const Color(
                                                                      0xFF52627A,
                                                                    ),
                                                              ),
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Text(
                                                  e.territory.trim().isEmpty
                                                      ? '*'
                                                      : e.territory.trim(),
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w700,
                                                    color:
                                                        e.territory.trim() ==
                                                            'TPL'
                                                        ? const Color(
                                                            0xFF92400E,
                                                          )
                                                        : (e.territory
                                                                  .trim()
                                                                  .isEmpty
                                                              ? const Color(
                                                                  0xFF94A3B8,
                                                                )
                                                              : const Color(
                                                                  0xFF1E3A5F,
                                                                )),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
            if (doc.includeBottomIllustrations && tpl.showFooterIllustrations)
              Container(
                color: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    Flexible(
                      child: Image.asset(
                        'assets/official_docs/field_schedule_study.jpg',
                        height: 76,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Image.asset(
                        'assets/official_docs/field_schedule_tpl.jpg',
                        height: 76,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
