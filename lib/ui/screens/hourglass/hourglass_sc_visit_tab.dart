import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../hourglass/hourglass_sc_visit_models.dart';
import '../../../hourglass/hourglass_sc_visit_pdf_service.dart';
import '../../../reports/binary_file_saver.dart';
import '../../providers.dart';

/// Aba dedicada à Programação Completa da Visita do Superintendente de Circuito (Viajante):
/// - Reunião sempre na Terça + almoços de Segunda a Domingo + atividades de Quarta a Domingo
/// - Hospedagem (dobrada para 2º casal quando visita acompanhada) e almoços no mesmo local
/// - 2 Reuniões Especiais com Temas (Pioneiros; Servos e Anciãos)
/// - Campo & TPL, Estudos Bíblicos / Revisitas (base LFF/LFFI/LL) com modo Visita Acompanhada (dobrado)
/// - Pastoreios preenchidos com o nome dos irmãos + opção de omitir pastoreios no PDF da congregação
/// - 3 Modelos Visuais à escolha + geração em PDF com cabeçalho da congregação.
class HourglassScVisitTab extends ConsumerStatefulWidget {
  final HourglassWorkspace workspace;

  const HourglassScVisitTab({super.key, required this.workspace});

  @override
  ConsumerState<HourglassScVisitTab> createState() =>
      _HourglassScVisitTabState();
}

class _HourglassScVisitTabState extends ConsumerState<HourglassScVisitTab> {
  String? _selectedVisitId;
  String _section = 'cronograma'; // 'cronograma', 'reunioes', 'estudos', 'pastoreios', 'modelos'
  bool _busyPdf = false;

  HourglassScVisitSchedule? _activeVisit(HourglassWorkspace ws) {
    if (ws.scVisits.isEmpty) return null;
    if (_selectedVisitId != null) {
      for (final v in ws.scVisits) {
        if (v.id == _selectedVisitId) return v;
      }
    }
    return ws.scVisits.first;
  }

  Future<void> _saveVisit(HourglassScVisitSchedule next) async {
    try {
      await ref
          .read(hourglassRepositoryProvider)
          .upsertScVisit(next.copyWith(updatedAt: DateTime.now()));
    } catch (e, st) {
      AppLogger.warning('Falha ao salvar programação de visita SC', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao salvar programação: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _createNewVisit(HourglassWorkspace ws) async {
    final now = DateTime.now();
    final tue = ScVisitDays.snapToTuesday(now);
    final picked = await showDatePicker(
      context: context,
      initialDate: tue,
      firstDate: DateTime(now.year - 2),
      lastDate: DateTime(now.year + 3),
      helpText: 'Selecione a Terça-feira (ou qualquer dia) da semana da visita',
    );
    if (picked == null || !mounted) return;
    final cong = ws.congregation;
    final weDay = (cong.wmDow == DateTime.sunday || cong.wmDow == 0)
        ? 'Domingo'
        : 'Sábado';
    final weTime = (cong.wmTime != null && cong.wmTime!.length >= 5)
        ? cong.wmTime!.substring(0, 5)
        : '16:00';
    final tueTime = (cong.mmTime != null && cong.mmTime!.length >= 5)
        ? cong.mmTime!.substring(0, 5)
        : '19:00';
    final created = HourglassScVisitSchedule.createDefault(
      referenceDate: picked,
      weekendDayLabel: weDay,
      weekendTime: weTime,
    ).copyWith(tuesdayMeetingTime: tueTime);

    await _saveVisit(created);
    if (mounted) {
      setState(() => _selectedVisitId = created.id);
    }
  }

  Future<void> _duplicateVisit(HourglassScVisitSchedule source) async {
    final baseTue = DateTime.tryParse(source.tuesdayStartIso) ?? DateTime.now();
    final nextTue = ScVisitDays.snapToTuesday(
      baseTue.add(const Duration(days: 182)),
    );
    final tueIso =
        '${nextTue.year}-${nextTue.month.toString().padLeft(2, '0')}-${nextTue.day.toString().padLeft(2, '0')}';
    final copy = HourglassScVisitSchedule(
      id: const Uuid().v4(),
      title: '${source.title} (Cópia)',
      tuesdayStartIso: tueIso,
      circuitOverseerName: source.circuitOverseerName,
      circuitOverseerWifeName: source.circuitOverseerWifeName,
      isAccompaniedVisit: source.isAccompaniedVisit,
      accompanyingBrotherName: source.accompanyingBrotherName,
      accompanyingSisterName: source.accompanyingSisterName,
      lodgingHost: source.lodgingHost,
      lodgingAddress: source.lodgingAddress,
      lodgingPhone: source.lodgingPhone,
      lodgingNotes: source.lodgingNotes,
      accompanyingLodgingHost: source.accompanyingLodgingHost,
      accompanyingLodgingAddress: source.accompanyingLodgingAddress,
      accompanyingLodgingPhone: source.accompanyingLodgingPhone,
      accompanyingLodgingNotes: source.accompanyingLodgingNotes,
      includeShepherdingInPdf: source.includeShepherdingInPdf,
      tuesdayMeetingTime: source.tuesdayMeetingTime,
      tuesdayServiceTalkTheme: source.tuesdayServiceTalkTheme,
      weekendDayLabel: source.weekendDayLabel,
      weekendMeetingTime: source.weekendMeetingTime,
      weekendPublicTalkTheme: source.weekendPublicTalkTheme,
      weekendClosingTalkTheme: source.weekendClosingTalkTheme,
      specialMeetings: source.specialMeetings,
      lunches: source.lunches,
      fieldItems: [
        for (final f in source.fieldItems)
          HourglassScFieldItem(
            id: const Uuid().v4(),
            weekday: f.weekday,
            time: f.time,
            modality: f.modality,
            frontLabel: f.frontLabel,
            location: f.location,
            conductor: f.conductor,
            territory: f.territory,
            notes: f.notes,
          ),
      ],
      studyArrangements: [
        for (final s in source.studyArrangements)
          HourglassScStudyArrangement(
            id: const Uuid().v4(),
            weekday: s.weekday,
            time: s.time,
            modality: s.modality,
            frontRole: s.frontRole,
            studentOrHouseholder: s.studentOrHouseholder,
            publicationCode: s.publicationCode,
            publicationLabel: s.publicationLabel,
            lessonTitle: s.lessonTitle,
            lessonPoint: s.lessonPoint,
            instructorOrCompanion: s.instructorOrCompanion,
            addressOrLocation: s.addressOrLocation,
            notes: s.notes,
          ),
      ],
      shepherdingVisits: [
        for (final sh in source.shepherdingVisits)
          HourglassScShepherdingVisit(
            id: const Uuid().v4(),
            weekday: sh.weekday,
            time: sh.time,
            teamLabel: sh.teamLabel,
            recipientName: sh.recipientName,
            companionPublisherIds: sh.companionPublisherIds,
            companionNamesFallback: sh.companionNamesFallback,
            location: sh.location,
            notes: sh.notes,
          ),
      ],
      generalNotes: source.generalNotes,
      pdfStyleId: source.pdfStyleId,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    await _saveVisit(copy);
    if (mounted) setState(() => _selectedVisitId = copy.id);
  }

  Future<void> _deleteVisit(HourglassScVisitSchedule v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Excluir programação da visita?'),
        content: Text('Deseja remover "${v.title}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(hourglassRepositoryProvider).deleteScVisit(v.id);
    if (mounted) setState(() => _selectedVisitId = null);
  }

  Future<void> _exportPdf(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v, {
    HourglassScVisitPdfStyle? styleOverride,
    bool? includeShepherdingOverride,
  }) async {
    setState(() => _busyPdf = true);
    try {
      final showShep = includeShepherdingOverride ?? v.includeShepherdingInPdf;
      final bytes = await HourglassScVisitPdfService.generatePdfBytes(
        ws,
        v,
        overrideStyle: styleOverride,
        includeShepherding: showShep,
      );
      final slug = v.tuesdayStartIso.replaceAll('-', '');
      final styleTag = (styleOverride?.id ?? v.pdfStyleId);
      final suffix = showShep ? '' : '_congregacao_sem_pastoreio';
      final fileName = 'programacao_visita_sc_${slug}_$styleTag$suffix.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Programação da Visita do Superintendente',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF "$fileName" gerado com sucesso!')),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar PDF de Visita SC', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao gerar PDF: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyPdf = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final visit = _activeVisit(ws);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (visit == null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryBlue.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.event_note_rounded,
                        size: 40,
                        color: AppTheme.primaryBlue,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Programação da Visita do Superintendente',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Organize com clareza a semana completa da visita: Reunião de Terça, almoços de Segunda a Domingo, atividades de Quarta a Domingo (campo, TPL, estudos e revisitas com índice Seja Feliz, pastoreios com os irmãos, hospedagem simples ou dobrada e as 2 reuniões especiais) e gere o PDF com ou sem pastoreios.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: Colors.grey),
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      key: const Key('btn_create_first_sc_visit'),
                      icon: const Icon(Icons.add),
                      label: const Text('Criar Programação da Visita'),
                      onPressed: () => _createNewVisit(ws),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final currentStyle = HourglassScVisitPdfStyle.fromId(visit.pdfStyleId);

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Cabeçalho moderno da Visita
        Card(
          color: const Color(0xFF0F2744),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.event_available,
                          color: Color(0xFFFCD34D),
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            visit.periodSpanLabel,
                            style: const TextStyle(
                              color: Color(0xFFFCD34D),
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (ws.scVisits.length > 1)
                          DropdownButton<String>(
                            dropdownColor: const Color(0xFF172554),
                            value: visit.id,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                            ),
                            underline: const SizedBox.shrink(),
                            items: [
                              for (final v in ws.scVisits)
                                DropdownMenuItem(
                                  value: v.id,
                                  child: Text(v.title),
                                ),
                            ],
                            onChanged: (id) =>
                                setState(() => _selectedVisitId = id),
                          ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Color(0xFF60A5FA)),
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Nova Visita'),
                          onPressed: () => _createNewVisit(ws),
                        ),
                        IconButton(
                          tooltip: 'Editar dados gerais e hospedagem',
                          icon: const Icon(
                            Icons.edit_outlined,
                            color: Colors.white,
                            size: 19,
                          ),
                          onPressed: () => _editGeneralInfoDialog(ws, visit),
                        ),
                        IconButton(
                          tooltip: 'Duplicar programação',
                          icon: const Icon(
                            Icons.copy_outlined,
                            color: Colors.white70,
                            size: 18,
                          ),
                          onPressed: () => _duplicateVisit(visit),
                        ),
                        IconButton(
                          tooltip: 'Excluir visita',
                          icon: const Icon(
                            Icons.delete_outline,
                            color: Colors.redAccent,
                            size: 18,
                          ),
                          onPressed: () => _deleteVisit(visit),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  visit.title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    Text(
                      ws.congregation.name.isNotEmpty
                          ? '${ws.congregation.name} (${ws.congregation.number})'
                          : 'Congregação Local',
                      style: const TextStyle(
                        color: Color(0xFFBFDBFE),
                        fontSize: 12.5,
                      ),
                    ),
                    if (visit.circuitOverseerName.trim().isNotEmpty)
                      Text(
                        'Viajante: ${visit.circuitOverseerName}${visit.circuitOverseerWifeName.trim().isNotEmpty ? ' & ${visit.circuitOverseerWifeName}' : ''}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    if (visit.lodgingHost.trim().isNotEmpty)
                      Text(
                        'Hospedagem 1: ${visit.lodgingHost}',
                        style: const TextStyle(
                          color: Color(0xFF99F6E4),
                          fontSize: 12.5,
                        ),
                      ),
                    if (visit.isAccompaniedVisit &&
                        visit.accompanyingLodgingHost.trim().isNotEmpty)
                      Text(
                        'Hospedagem 2: ${visit.accompanyingLodgingHost}',
                        style: const TextStyle(
                          color: Color(0xFFFDE68A),
                          fontSize: 12.5,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilterChip(
                      selected: visit.isAccompaniedVisit,
                      backgroundColor: const Color(0xFF1E3A8A),
                      selectedColor: const Color(0xFFB45309),
                      labelStyle: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                      ),
                      checkmarkColor: Colors.white,
                      label: Text(
                        visit.isAccompaniedVisit
                            ? 'Visita Acompanhada (Arranjos Dobrados)'
                            : 'Visita acompanhada por outro casal?',
                      ),
                      onSelected: (v) =>
                          _saveVisit(visit.copyWith(isAccompaniedVisit: v)),
                    ),
                    FilterChip(
                      selected: visit.includeShepherdingInPdf,
                      backgroundColor: const Color(0xFF1E3A8A),
                      selectedColor: const Color(0xFF0F766E),
                      labelStyle: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                      ),
                      checkmarkColor: Colors.white,
                      label: Text(
                        visit.includeShepherdingInPdf
                            ? 'PDF: Com Pastoreios (SC/Casais)'
                            : 'PDF: Sem Pastoreios (Congregação)',
                      ),
                      onSelected: (val) => _saveVisit(
                        visit.copyWith(includeShepherdingInPdf: val),
                      ),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0D9488),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: _busyPdf
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.picture_as_pdf, size: 16),
                      label: Text(
                        'PDF (${currentStyle.name.split('·').last.trim()})',
                      ),
                      onPressed: _busyPdf ? null : () => _exportPdf(ws, visit),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white38),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.hotel_outlined, size: 16),
                      label: const Text('Hospedagem & Casal'),
                      onPressed: () => _editGeneralInfoDialog(ws, visit),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<String>(
            segments: [
              const ButtonSegment(
                value: 'cronograma',
                icon: Icon(Icons.view_day_outlined, size: 16),
                label: Text('Ordem Terça–Dom'),
              ),
              const ButtonSegment(
                value: 'reunioes',
                icon: Icon(Icons.mic_none_outlined, size: 16),
                label: Text('Discursos, 2 Reuniões & Almoços'),
              ),
              ButtonSegment(
                value: 'estudos',
                icon: const Icon(Icons.menu_book_outlined, size: 16),
                label: Text(
                  'Estudos/Revisitas (${visit.studyArrangements.length})',
                ),
              ),
              ButtonSegment(
                value: 'pastoreios',
                icon: const Icon(Icons.favorite_outline, size: 16),
                label: Text('Pastoreios (${visit.shepherdingVisits.length})'),
              ),
              const ButtonSegment(
                value: 'modelos',
                icon: Icon(Icons.palette_outlined, size: 16),
                label: Text('3 Modelos PDF'),
              ),
            ],
            selected: {_section},
            onSelectionChanged: (s) => setState(() => _section = s.first),
          ),
        ),
        const SizedBox(height: 12),
        switch (_section) {
          'reunioes' => _buildTalksMeetingsAndLunchesSection(ws, visit, isDark),
          'estudos' => _buildStudiesSection(ws, visit, isDark),
          'pastoreios' => _buildShepherdingSection(ws, visit, isDark),
          'modelos' => _buildPdfModelsSection(ws, visit, isDark),
          _ => _buildChronologicalScheduleSection(ws, visit, isDark),
        },
      ],
    );
  }

  // ===========================================================================
  // 1. ORDEM CRONOLÓGICA COMPLETA (TERÇA REUNIÃO + QUARTA A DOMINGO ATIVIDADES)
  // ===========================================================================

  Widget _buildChronologicalScheduleSection(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
    bool isDark,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              icon: const Icon(Icons.add_location_alt_outlined, size: 17),
              label: const Text('+ Saída Campo / TPL'),
              onPressed: () => _editFieldItemDialog(ws, v, null),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.menu_book_outlined, size: 17),
              label: const Text('+ Estudo / Revisita'),
              onPressed: () => _editStudyDialog(ws, v, null),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.favorite_outline, size: 17),
              label: const Text('+ Pastoreio'),
              onPressed: () => _editShepherdingDialog(ws, v, null),
            ),
            if (v.isAccompaniedVisit)
              OutlinedButton.icon(
                icon: const Icon(Icons.control_point_duplicate, size: 17),
                label: const Text('Dobrar Campo p/ Casal Acomp.'),
                onPressed: () => _doubleFieldItemsForAccompaniedVisit(v),
              ),
          ],
        ),
        const SizedBox(height: 10),
        for (final wd in ScVisitDays.timelineWeekdays)
          _buildDayTimelineCard(ws, v, wd, isDark),
      ],
    );
  }

  Future<void> _doubleFieldItemsForAccompaniedVisit(
    HourglassScVisitSchedule v,
  ) async {
    final added = <HourglassScFieldItem>[
      for (final f in v.fieldItems)
        if (f.frontLabel != 'Acompanhante' &&
            !v.fieldItems.any(
              (other) =>
                  other.weekday == f.weekday &&
                  other.frontLabel == 'Acompanhante',
            ))
          HourglassScFieldItem(
            id: const Uuid().v4(),
            weekday: f.weekday,
            time: f.time,
            modality: f.modality,
            frontLabel: 'Acompanhante',
            location: f.location,
            conductor: v.accBrotherDisplay,
            territory: f.territory,
            notes: f.notes,
          ),
    ];
    if (added.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'As saídas de campo já possuem arranjos para o casal acompanhante.',
            ),
          ),
        );
      }
      return;
    }
    await _saveVisit(v.copyWith(fieldItems: [...v.fieldItems, ...added]));
  }

  Widget _buildDayTimelineCard(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
    int wd,
    bool isDark,
  ) {
    final dayLabel = ScVisitDays.formatDayWithDate(v.tuesdayStartIso, wd);
    final isMon = wd == DateTime.monday;
    final isTue = wd == DateTime.tuesday;
    final fields = v.fieldItems.where((f) => f.weekday == wd).toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    final studies = v.studyArrangements.where((s) => s.weekday == wd).toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    final specials = v.specialMeetings.where((m) => m.weekday == wd).toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    final shepherding =
        v.shepherdingVisits.where((s) => s.weekday == wd).toList()
          ..sort((a, b) => a.time.compareTo(b.time));
    final lunch = v.lunches.where((l) => l.weekday == wd).firstOrNull;
    final isWeekendTalkDay =
        (wd == DateTime.saturday &&
            v.weekendDayLabel.toLowerCase().contains('sáb')) ||
        (wd == DateTime.sunday &&
            v.weekendDayLabel.toLowerCase().contains('dom'));

    if (isMon &&
        fields.isEmpty &&
        studies.isEmpty &&
        specials.isEmpty &&
        shepherding.isEmpty &&
        (lunch == null ||
            (lunch.hostFamily.trim().isEmpty &&
                lunch.location.trim().isEmpty))) {
      return const SizedBox.shrink();
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              color: isTue
                  ? const Color(0xFF1E3A8A)
                        .withValues(alpha: isDark ? 0.35 : 0.08)
                  : AppTheme.primaryBlue.withValues(alpha: isDark ? 0.2 : 0.06),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(12),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  isTue
                      ? Icons.church_outlined
                      : (isMon
                            ? Icons.hotel_outlined
                            : Icons.calendar_today_outlined),
                  size: 16,
                  color: AppTheme.primaryBlue,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isTue
                        ? '$dayLabel · Reunião Semanal (Sempre na Terça)'
                        : (isMon
                              ? '$dayLabel · Chegada / Hospedagem'
                              : dayLabel),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                    ),
                  ),
                ),
                if (!isTue && !isMon)
                  IconButton(
                    tooltip: 'Adicionar campo/TPL neste dia',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.add_circle_outline, size: 19),
                    onPressed: () =>
                        _editFieldItemDialog(ws, v, null, defaultWeekday: wd),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(
              children: [
                if (isTue)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: _timePill(
                      v.tuesdayMeetingTime,
                      const Color(0xFF0F2744),
                    ),
                    title: const Text(
                      'Reunião de Meio de Semana · Discurso de Serviço do SC',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      v.tuesdayServiceTalkTheme.trim().isNotEmpty
                          ? 'Tema: ${v.tuesdayServiceTalkTheme.trim()}'
                          : 'Toque no lápis para definir o tema do discurso de terça',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => _editTalksDialog(v),
                    ),
                  ),
                for (final f in fields)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: _timePill(f.time, const Color(0xFF0D9488)),
                    title: Text(
                      '${f.modality}${f.frontLabel.trim().isNotEmpty ? ' (${f.frontLabel.trim()})' : ''} · ${f.location.isEmpty ? 'Salão do Reino' : f.location}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      [
                        if (f.conductor.isNotEmpty) 'Dirigente: ${f.conductor}',
                        if (f.territory.isNotEmpty)
                          'Território: ${f.territory}',
                        if (f.notes.isNotEmpty) f.notes,
                      ].join(' · '),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: () => _editFieldItemDialog(ws, v, f),
                        ),
                        IconButton(
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 18,
                            color: Colors.redAccent,
                          ),
                          onPressed: () => _saveVisit(
                            v.copyWith(
                              fieldItems: v.fieldItems
                                  .where((x) => x.id != f.id)
                                  .toList(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                for (final s in studies)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: _timePill(s.time, const Color(0xFF2563EB)),
                    title: Text(
                      '${s.modality} (${s.frontRole}) · ${s.studentOrHouseholder.isEmpty ? 'Estudante/Morador' : s.studentOrHouseholder}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      [
                        s.publicationLabel,
                        if (s.lessonTitle.isNotEmpty) s.lessonTitle,
                        if (s.lessonPoint.isNotEmpty) s.lessonPoint,
                        if (s.instructorOrCompanion.isNotEmpty)
                          'Com: ${s.instructorOrCompanion}',
                      ].join(' · '),
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => _editStudyDialog(ws, v, s),
                    ),
                  ),
                if (lunch != null)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: _timePill(lunch.time, const Color(0xFFD97706)),
                    title: Text(
                      'Almoço: ${lunch.hostFamily.trim().isEmpty ? 'A definir' : lunch.hostFamily.trim()}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: lunch.location.trim().isNotEmpty
                        ? Text(lunch.location.trim())
                        : null,
                    trailing: IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => _editLunchDialog(v, lunch),
                    ),
                  ),
                for (final m in specials)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: _timePill(m.time, const Color(0xFF7C3AED)),
                    title: Text(
                      '${m.title} (${m.location})',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      m.theme.trim().isNotEmpty
                          ? 'Tema: ${m.theme.trim()}'
                          : 'Toque para informar o tema desta reunião',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => _editSpecialMeetingDialog(v, m),
                    ),
                  ),
                for (final sh in shepherding)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: _timePill(sh.time, const Color(0xFFB45309)),
                    title: Text(
                      'Pastoreio (${v.resolveShepherdingTeamDisplay(sh.teamLabel)}): ${sh.recipientName.isEmpty ? 'A definir' : sh.recipientName}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      'Acompanha: ${_companionSummary(ws, sh)}${sh.location.isNotEmpty ? ' · ${sh.location}' : ''}',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => _editShepherdingDialog(ws, v, sh),
                    ),
                  ),
                if (isWeekendTalkDay)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: _timePill(
                      v.weekendMeetingTime,
                      const Color(0xFF0F2744),
                    ),
                    title: const Text(
                      'Reunião de Fim de Semana (Discurso Público + Encerramento)',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      'Público: ${v.weekendPublicTalkTheme.isEmpty ? 'A definir' : v.weekendPublicTalkTheme} · Final: ${v.weekendClosingTalkTheme.isEmpty ? 'A definir' : v.weekendClosingTalkTheme}',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => _editTalksDialog(v),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // 2. DISCURSOS, 3 REUNIÕES ESPECIAIS, HOSPEDAGEM & ALMOÇOS
  // ===========================================================================

  Widget _buildTalksMeetingsAndLunchesSection(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
    bool isDark,
  ) {
    return Column(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text(
                        'Discursos da Visita (Terça & Fim de Semana)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14.5,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Editar Temas'),
                      onPressed: () => _editTalksDialog(v),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event, color: AppTheme.primaryBlue),
                  title: Text(
                    'Terça-feira (${v.tuesdayMeetingTime}) · Discurso de Serviço',
                  ),
                  subtitle: Text(
                    v.tuesdayServiceTalkTheme.isEmpty
                        ? 'Tema não definido'
                        : v.tuesdayServiceTalkTheme,
                  ),
                ),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.weekend_outlined,
                    color: Color(0xFF0D9488),
                  ),
                  title: Text(
                    '${v.weekendDayLabel} (${v.weekendMeetingTime}) · Discurso Público',
                  ),
                  subtitle: Text(
                    v.weekendPublicTalkTheme.isEmpty
                        ? 'Tema não definido'
                        : v.weekendPublicTalkTheme,
                  ),
                ),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.campaign_outlined,
                    color: Color(0xFF7C3AED),
                  ),
                  title: Text(
                    '${v.weekendDayLabel} · Discurso de Encerramento do SC',
                  ),
                  subtitle: Text(
                    v.weekendClosingTalkTheme.isEmpty
                        ? 'Tema não definido'
                        : v.weekendClosingTalkTheme,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'As 2 Reuniões Especiais (Pioneiros · Servos e Anciãos)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                ),
                const SizedBox(height: 6),
                for (final m in v.specialMeetings)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 17,
                      backgroundColor: const Color(0xFF7C3AED)
                          .withValues(alpha: 0.14),
                      child: const Icon(
                        Icons.groups_outlined,
                        color: Color(0xFF7C3AED),
                        size: 18,
                      ),
                    ),
                    title: Text(
                      m.title,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      '${ScVisitDays.formatDayWithDate(v.tuesdayStartIso, m.weekday)} · ${m.time} · ${m.location}\nTema: ${m.theme.trim().isEmpty ? 'A definir' : m.theme.trim()}',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => _editSpecialMeetingDialog(v, m),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Hospedagem & Almoços de Cada Dia (Segunda a Domingo)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                ),
                const SizedBox(height: 6),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.hotel_outlined,
                    color: Color(0xFFB45309),
                  ),
                  title: Text(
                    v.lodgingHost.trim().isEmpty
                        ? 'Hospedagem${v.isAccompaniedVisit ? ' 1 (${v.scBrotherDisplay})' : ''}: A definir'
                        : 'Hospedagem${v.isAccompaniedVisit ? ' 1 (${v.scBrotherDisplay})' : ''}: ${v.lodgingHost.trim()}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    [
                      if (v.lodgingAddress.trim().isNotEmpty)
                        v.lodgingAddress.trim(),
                      if (v.lodgingPhone.trim().isNotEmpty)
                        'Tel: ${v.lodgingPhone.trim()}',
                      if (v.lodgingNotes.trim().isNotEmpty)
                        v.lodgingNotes.trim(),
                    ].join(' · '),
                  ),
                  trailing: TextButton(
                    onPressed: () => _editGeneralInfoDialog(ws, v),
                    child: const Text('Editar'),
                  ),
                ),
                if (v.isAccompaniedVisit)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.hotel_class_outlined,
                      color: Color(0xFF0D9488),
                    ),
                    title: Text(
                      v.accompanyingLodgingHost.trim().isEmpty
                          ? '2ª Hospedagem (${v.accBrotherDisplay}): A definir'
                          : '2ª Hospedagem (${v.accBrotherDisplay}): ${v.accompanyingLodgingHost.trim()}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      [
                        if (v.accompanyingLodgingAddress.trim().isNotEmpty)
                          v.accompanyingLodgingAddress.trim(),
                        if (v.accompanyingLodgingPhone.trim().isNotEmpty)
                          'Tel: ${v.accompanyingLodgingPhone.trim()}',
                        if (v.accompanyingLodgingNotes.trim().isNotEmpty)
                          v.accompanyingLodgingNotes.trim(),
                      ].join(' · '),
                    ),
                    trailing: TextButton(
                      onPressed: () => _editGeneralInfoDialog(ws, v),
                      child: const Text('Editar'),
                    ),
                  ),
                if (v.isAccompaniedVisit)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D9488).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'Almoços em local único (mesmo local para o casal SC e o casal acompanhante).',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF0F766E),
                        ),
                      ),
                    ),
                  ),
                const Divider(),
                for (final l in v.lunches)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: _timePill(l.time, const Color(0xFFD97706)),
                    title: Text(
                      '${ScVisitDays.formatDayWithDate(v.tuesdayStartIso, l.weekday)} · ${l.hostFamily.trim().isEmpty ? 'Anfitrião a definir' : l.hostFamily.trim()}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle:
                        l.location.trim().isNotEmpty ||
                            l.notes.trim().isNotEmpty
                        ? Text(
                            [
                              l.location,
                              l.notes,
                            ].where((s) => s.trim().isNotEmpty).join(' · '),
                          )
                        : null,
                    trailing: IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => _editLunchDialog(v, l),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // 3. ESTUDOS BÍBLICOS & REVISITAS (COM ÍNDICE LFF/LFFI/LL & DOBRADURA)
  // ===========================================================================

  Widget _buildStudiesSection(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
    bool isDark,
  ) {
    final sorted = List<HourglassScStudyArrangement>.from(v.studyArrangements)
      ..sort((a, b) {
        final c = a.weekday.compareTo(b.weekday);
        return c != 0 ? c : a.time.compareTo(b.time);
      });

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'Arranjos de Estudos Bíblicos & Revisitas',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (v.isAccompaniedVisit)
                      OutlinedButton.icon(
                        icon: const Icon(
                          Icons.control_point_duplicate,
                          size: 16,
                        ),
                        label: const Text('Dobrar para Casal Acompanhante'),
                        onPressed: () => _doubleStudiesForAccompaniedVisit(v),
                      ),
                    FilledButton.icon(
                      icon: const Icon(Icons.add, size: 17),
                      label: const Text('Novo Arranjo'),
                      onPressed: () => _editStudyDialog(ws, v, null),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              v.isAccompaniedVisit
                  ? 'Modo Visita Acompanhada ativo: organize arranjos para o Viajante, Esposa, Irmão Acompanhante e Irmã Acompanhante.'
                  : 'Escolha a modalidade, publicação de estudo e a lição diretamente da base Seja Feliz (lff / lffi) ou Escute a Deus (ll).',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const Divider(height: 18),
            if (sorted.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(
                  child: Text('Nenhum estudo ou revisita programado ainda.'),
                ),
              )
            else
              for (final s in sorted)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  color: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC),
                  child: ListTile(
                    onTap: () => _editStudyDialog(ws, v, s),
                    leading: _timePill(s.time, const Color(0xFF2563EB)),
                    title: Wrap(
                      spacing: 6,
                      runSpacing: 3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${ScVisitDays.formatDayWithDate(v.tuesdayStartIso, s.weekday)} · ${s.studentOrHouseholder.isEmpty ? 'Estudante / Morador' : s.studentOrHouseholder}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        _smallBadge(s.modality, const Color(0xFF2563EB)),
                        _smallBadge(s.frontRole, const Color(0xFF0F766E)),
                      ],
                    ),
                    subtitle: Text(
                      [
                        s.publicationLabel,
                        if (s.lessonTitle.isNotEmpty) s.lessonTitle,
                        if (s.lessonPoint.isNotEmpty) s.lessonPoint,
                        if (s.instructorOrCompanion.isNotEmpty)
                          'Acompanha: ${s.instructorOrCompanion}',
                        if (s.addressOrLocation.isNotEmpty) s.addressOrLocation,
                      ].join(' · '),
                    ),
                    trailing: IconButton(
                      icon: const Icon(
                        Icons.delete_outline,
                        color: Colors.redAccent,
                        size: 19,
                      ),
                      onPressed: () => _saveVisit(
                        v.copyWith(
                          studyArrangements: v.studyArrangements
                              .where((x) => x.id != s.id)
                              .toList(),
                        ),
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Future<void> _doubleStudiesForAccompaniedVisit(
    HourglassScVisitSchedule v,
  ) async {
    final existingRoles = {for (final s in v.studyArrangements) s.frontRole};
    final added = <HourglassScStudyArrangement>[];
    if (!existingRoles.contains('Acompanhante (Irmão)')) {
      added.add(
        HourglassScStudyArrangement(
          id: const Uuid().v4(),
          weekday: DateTime.wednesday,
          time: '09:30',
          modality: 'Estudo Bíblico',
          frontRole: 'Acompanhante (Irmão)',
          publicationCode: 'lff',
          publicationLabel: ScLessonCatalogHelper.publicationLabel('lff'),
        ),
      );
    }
    if (!existingRoles.contains('Acompanhante (Irmã)')) {
      added.add(
        HourglassScStudyArrangement(
          id: const Uuid().v4(),
          weekday: DateTime.thursday,
          time: '09:30',
          modality: 'Revisita',
          frontRole: 'Acompanhante (Irmã)',
          publicationCode: 'lffi',
          publicationLabel: ScLessonCatalogHelper.publicationLabel('lffi'),
        ),
      );
    }
    if (added.isEmpty) {
      added.add(
        HourglassScStudyArrangement(
          id: const Uuid().v4(),
          weekday: DateTime.friday,
          time: '15:00',
          modality: 'Estudo Bíblico',
          frontRole: 'Acompanhante (Irmão)',
          publicationCode: 'lff',
          publicationLabel: ScLessonCatalogHelper.publicationLabel('lff'),
        ),
      );
    }
    await _saveVisit(
      v.copyWith(studyArrangements: [...v.studyArrangements, ...added]),
    );
  }

  // ===========================================================================
  // 4. PASTOREIOS (PUXANDO ANCIÃOS & SERVOS DA LISTA DE PUBLICADORES)
  // ===========================================================================

  Widget _buildShepherdingSection(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
    bool isDark,
  ) {
    final sorted = List<HourglassScShepherdingVisit>.from(v.shepherdingVisits)
      ..sort((a, b) {
        final c = a.weekday.compareTo(b.weekday);
        return c != 0 ? c : a.time.compareTo(b.time);
      });

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'Visitas de Pastoreio',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (v.isAccompaniedVisit)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.group_add_outlined, size: 16),
                        label: const Text('Dobrar p/ Casal Acompanhante'),
                        onPressed: () => _doubleShepherding(v),
                      ),
                    FilledButton.icon(
                      icon: const Icon(Icons.add, size: 17),
                      label: const Text('Novo Pastoreio'),
                      onPressed: () => _editShepherdingDialog(ws, v, null),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Incluir Visitas de Pastoreio no PDF',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Ative para o PDF do Viajante/Casais; desative para enviar à congregação.',
                style: TextStyle(fontSize: 11.5),
              ),
              value: v.includeShepherdingInPdf,
              onChanged: (val) =>
                  _saveVisit(v.copyWith(includeShepherdingInPdf: val)),
            ),
            Text(
              'Informe os publicadores ou famílias visitadas e selecione quem acompanha entre os Anciãos e Servos Ministeriais cadastrados (${ws.activeEldersAndMs.length} disponíveis).',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const Divider(height: 18),
            if (sorted.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(
                  child: Text('Nenhuma visita de pastoreio adicionada ainda.'),
                ),
              )
            else
              for (final sh in sorted)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  color: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC),
                  child: ListTile(
                    onTap: () => _editShepherdingDialog(ws, v, sh),
                    leading: _timePill(sh.time, const Color(0xFFB45309)),
                    title: Wrap(
                      spacing: 6,
                      runSpacing: 3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${ScVisitDays.formatDayWithDate(v.tuesdayStartIso, sh.weekday)} · ${sh.recipientName.isEmpty ? 'Família / Publicador' : sh.recipientName}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        _smallBadge(
                          v.resolveShepherdingTeamDisplay(sh.teamLabel),
                          const Color(0xFFB45309),
                        ),
                      ],
                    ),
                    subtitle: Text(
                      [
                        'Acompanha: ${_companionSummary(ws, sh)}',
                        if (sh.location.isNotEmpty) sh.location,
                        if (sh.notes.isNotEmpty) sh.notes,
                      ].join(' · '),
                    ),
                    trailing: IconButton(
                      icon: const Icon(
                        Icons.delete_outline,
                        color: Colors.redAccent,
                        size: 19,
                      ),
                      onPressed: () => _saveVisit(
                        v.copyWith(
                          shepherdingVisits: v.shepherdingVisits
                              .where((x) => x.id != sh.id)
                              .toList(),
                        ),
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Future<void> _doubleShepherding(HourglassScVisitSchedule v) async {
    await _saveVisit(
      v.copyWith(
        shepherdingVisits: [
          ...v.shepherdingVisits,
          HourglassScShepherdingVisit(
            id: const Uuid().v4(),
            weekday: DateTime.wednesday,
            time: '16:30',
            teamLabel: 'Casal Acompanhante',
          ),
          HourglassScShepherdingVisit(
            id: const Uuid().v4(),
            weekday: DateTime.friday,
            time: '16:30',
            teamLabel: 'Casal Acompanhante',
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // 5. ESCOLHA ENTRE OS 3 MODELOS VISUAIS & GERAÇÃO DO PDF
  // ===========================================================================

  Widget _buildPdfModelsSection(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
    bool isDark,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Escolha o Modelo Visual do Relatório em PDF',
          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        const Text(
          'Todos os 3 modelos incluem o cabeçalho oficial com as informações da congregação, a ordem Terça (reunião) a Domingo (atividades) e fontes compatíveis com Ticuna/Português.',
          style: TextStyle(fontSize: 12.5, color: Colors.grey),
        ),
        const SizedBox(height: 10),
        Card(
          color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile.adaptive(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Incluir Visitas de Pastoreio no relatório padrão',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                    ),
                  ),
                  subtitle: const Text(
                    'Ativado = versão para o Viajante e casais · Desativado = versão para a Congregação',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  value: v.includeShepherdingInPdf,
                  onChanged: (val) =>
                      _saveVisit(v.copyWith(includeShepherdingInPdf: val)),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0F2744),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.groups_outlined, size: 16),
                      label: const Text(
                        'Gerar PDF Congregação (Sem Pastoreio)',
                      ),
                      onPressed: _busyPdf
                          ? null
                          : () => _exportPdf(
                              ws,
                              v,
                              includeShepherdingOverride: false,
                            ),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFB45309),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.favorite_outline, size: 16),
                      label: const Text('Gerar PDF Casais/SC (Com Pastoreio)'),
                      onPressed: _busyPdf
                          ? null
                          : () => _exportPdf(
                              ws,
                              v,
                              includeShepherdingOverride: true,
                            ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        for (final style in HourglassScVisitPdfStyle.values)
          () {
            final selected = v.pdfStyleId == style.id;
            final accent = switch (style) {
              HourglassScVisitPdfStyle.executiveNavy => const Color(0xFF0F2744),
              HourglassScVisitPdfStyle.modernEditorial => const Color(
                0xFF0D9488,
              ),
              HourglassScVisitPdfStyle.compactBulletin => const Color(
                0xFF334155,
              ),
            };
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: selected
                      ? accent
                      : Theme.of(context).dividerColor.withValues(alpha: 0.6),
                  width: selected ? 2 : 1,
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _saveVisit(v.copyWith(pdfStyleId: style.id)),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Miniatura esquemática do modelo
                      Container(
                        width: 64,
                        height: 82,
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Container(
                              height: 14,
                              decoration: BoxDecoration(
                                color: accent,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            const SizedBox(height: 4),
                            if (style ==
                                HourglassScVisitPdfStyle.modernEditorial) ...[
                              for (var k = 0; k < 4; k++)
                                Container(
                                  height: 9,
                                  margin: const EdgeInsets.only(bottom: 3),
                                  decoration: BoxDecoration(
                                    color: accent.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                            ] else if (style ==
                                HourglassScVisitPdfStyle.executiveNavy) ...[
                              Row(
                                children: [
                                  Expanded(
                                    child: Container(
                                      height: 16,
                                      color: Colors.amber.shade100,
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  Expanded(
                                    child: Container(
                                      height: 16,
                                      color: Colors.blue.shade50,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Container(
                                height: 28,
                                color: Colors.grey.shade200,
                              ),
                            ] else ...[
                              for (var k = 0; k < 5; k++)
                                Container(
                                  height: 6,
                                  margin: const EdgeInsets.only(bottom: 3),
                                  color: k.isEven
                                      ? Colors.grey.shade300
                                      : Colors.grey.shade100,
                                ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    style.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14.5,
                                    ),
                                  ),
                                ),
                                if (selected)
                                  Icon(
                                    Icons.check_circle,
                                    color: accent,
                                    size: 20,
                                  ),
                              ],
                            ),
                            Text(
                              style.subtitle,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: accent,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              style.description,
                              style: const TextStyle(fontSize: 12),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              children: [
                                if (!selected)
                                  OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    onPressed: () => _saveVisit(
                                      v.copyWith(pdfStyleId: style.id),
                                    ),
                                    child: const Text('Selecionar Modelo'),
                                  ),
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: accent,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  icon: const Icon(
                                    Icons.picture_as_pdf,
                                    size: 15,
                                  ),
                                  label: const Text('Gerar PDF'),
                                  onPressed: _busyPdf
                                      ? null
                                      : () async {
                                          await _saveVisit(
                                            v.copyWith(pdfStyleId: style.id),
                                          );
                                          await _exportPdf(
                                            ws,
                                            v.copyWith(pdfStyleId: style.id),
                                            styleOverride: style,
                                          );
                                        },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }(),
      ],
    );
  }

  // ===========================================================================
  // DIÁLOGOS DE EDIÇÃO
  // ===========================================================================

  Future<void> _editGeneralInfoDialog(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
  ) async {
    final titleCtrl = TextEditingController(text: v.title);
    final scCtrl = TextEditingController(text: v.circuitOverseerName);
    final wifeCtrl = TextEditingController(text: v.circuitOverseerWifeName);
    final accBroCtrl = TextEditingController(text: v.accompanyingBrotherName);
    final accSisCtrl = TextEditingController(text: v.accompanyingSisterName);
    final hostCtrl = TextEditingController(text: v.lodgingHost);
    final addrCtrl = TextEditingController(text: v.lodgingAddress);
    final phoneCtrl = TextEditingController(text: v.lodgingPhone);
    final lodgNotesCtrl = TextEditingController(text: v.lodgingNotes);
    final accHostCtrl = TextEditingController(text: v.accompanyingLodgingHost);
    final accAddrCtrl = TextEditingController(
      text: v.accompanyingLodgingAddress,
    );
    final accPhoneCtrl = TextEditingController(
      text: v.accompanyingLodgingPhone,
    );
    final accLodgNotesCtrl = TextEditingController(
      text: v.accompanyingLodgingNotes,
    );
    final genNotesCtrl = TextEditingController(text: v.generalNotes);
    var accompanied = v.isAccompaniedVisit;

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: const Text('Dados da Visita, Casal & Hospedagem'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Título da Visita',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: scCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Superintendente (Irmão)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: wifeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Esposa (Irmã)',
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
                      title: const Text('Visita acompanhada por outro casal'),
                      value: accompanied,
                      onChanged: (val) => setDState(() => accompanied = val),
                    ),
                    if (accompanied)
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: accBroCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Irmão Acompanhante',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: accSisCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Irmã Acompanhante',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: hostCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Local / Anfitrião da Hospedagem',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: addrCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Endereço da Hospedagem',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: phoneCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Telefone',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: lodgNotesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Observações da hospedagem',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    if (accompanied) ...[
                      const SizedBox(height: 12),
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '2ª Hospedagem (Casal Acompanhante)',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: accHostCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Local / Anfitrião da 2ª Hospedagem (Acompanhante)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: accAddrCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Endereço da 2ª Hospedagem',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: accPhoneCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Telefone 2ª Hosp.',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: accLodgNotesCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Observações da 2ª hospedagem',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    TextField(
                      controller: genNotesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Observações gerais do PDF',
                        border: OutlineInputBorder(),
                      ),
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
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;
      await _saveVisit(
        v.copyWith(
          title: titleCtrl.text.trim().isEmpty
              ? v.title
              : titleCtrl.text.trim(),
          circuitOverseerName: scCtrl.text.trim(),
          circuitOverseerWifeName: wifeCtrl.text.trim(),
          isAccompaniedVisit: accompanied,
          accompanyingBrotherName: accBroCtrl.text.trim(),
          accompanyingSisterName: accSisCtrl.text.trim(),
          lodgingHost: hostCtrl.text.trim(),
          lodgingAddress: addrCtrl.text.trim(),
          lodgingPhone: phoneCtrl.text.trim(),
          lodgingNotes: lodgNotesCtrl.text.trim(),
          accompanyingLodgingHost: accHostCtrl.text.trim(),
          accompanyingLodgingAddress: accAddrCtrl.text.trim(),
          accompanyingLodgingPhone: accPhoneCtrl.text.trim(),
          accompanyingLodgingNotes: accLodgNotesCtrl.text.trim(),
          generalNotes: genNotesCtrl.text.trim(),
        ),
      );
    } finally {
      titleCtrl.dispose();
      scCtrl.dispose();
      wifeCtrl.dispose();
      accBroCtrl.dispose();
      accSisCtrl.dispose();
      hostCtrl.dispose();
      addrCtrl.dispose();
      phoneCtrl.dispose();
      lodgNotesCtrl.dispose();
      accHostCtrl.dispose();
      accAddrCtrl.dispose();
      accPhoneCtrl.dispose();
      accLodgNotesCtrl.dispose();
      genNotesCtrl.dispose();
    }
  }

  Future<void> _editTalksDialog(HourglassScVisitSchedule v) async {
    final tueTimeCtrl = TextEditingController(text: v.tuesdayMeetingTime);
    final tueThemeCtrl = TextEditingController(text: v.tuesdayServiceTalkTheme);
    final weTimeCtrl = TextEditingController(text: v.weekendMeetingTime);
    final wePubCtrl = TextEditingController(text: v.weekendPublicTalkTheme);
    final weEndCtrl = TextEditingController(text: v.weekendClosingTalkTheme);
    var weDay = v.weekendDayLabel;

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: const Text('Temas dos Discursos (Terça & Fim de Semana)'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: tueTimeCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Horário Reunião de Terça (fixo na Terça)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: tueThemeCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Tema do Discurso de Serviço de Terça',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue:
                                (weDay == 'Domingo' || weDay == 'Sábado')
                                ? weDay
                                : 'Sábado',
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Dia Fim de Semana',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'Sábado',
                                child: Text('Sábado'),
                              ),
                              DropdownMenuItem(
                                value: 'Domingo',
                                child: Text('Domingo'),
                              ),
                            ],
                            onChanged: (val) {
                              if (val != null) setDState(() => weDay = val);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: weTimeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Horário Fim de Semana',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: wePubCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Tema do Discurso Público',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: weEndCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Tema do Discurso Final / Serviço (SC)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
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
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;
      await _saveVisit(
        v.copyWith(
          tuesdayMeetingTime: tueTimeCtrl.text.trim(),
          tuesdayServiceTalkTheme: tueThemeCtrl.text.trim(),
          weekendDayLabel: weDay,
          weekendMeetingTime: weTimeCtrl.text.trim(),
          weekendPublicTalkTheme: wePubCtrl.text.trim(),
          weekendClosingTalkTheme: weEndCtrl.text.trim(),
        ),
      );
    } finally {
      tueTimeCtrl.dispose();
      tueThemeCtrl.dispose();
      weTimeCtrl.dispose();
      wePubCtrl.dispose();
      weEndCtrl.dispose();
    }
  }

  Future<void> _editSpecialMeetingDialog(
    HourglassScVisitSchedule v,
    HourglassScSpecialMeeting m,
  ) async {
    var wd = m.weekday;
    final timeCtrl = TextEditingController(text: m.time);
    final locCtrl = TextEditingController(text: m.location);
    final themeCtrl = TextEditingController(text: m.theme);
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(m.title),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: wd,
                    decoration: const InputDecoration(
                      labelText: 'Dia da Semana',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final d in ScVisitDays.activityWeekdays)
                        DropdownMenuItem(
                          value: d,
                          child: Text(
                            ScVisitDays.formatDayWithDate(v.tuesdayStartIso, d),
                          ),
                        ),
                    ],
                    onChanged: (val) {
                      if (val != null) setDState(() => wd = val);
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: timeCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Horário',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: locCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Local',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: themeCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Tema da Reunião',
                      border: OutlineInputBorder(),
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
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;
      final nextList = [
        for (final item in v.specialMeetings)
          if (item.id == m.id)
            item.copyWith(
              weekday: wd,
              time: timeCtrl.text.trim(),
              location: locCtrl.text.trim(),
              theme: themeCtrl.text.trim(),
            )
          else
            item,
      ];
      await _saveVisit(v.copyWith(specialMeetings: nextList));
    } finally {
      timeCtrl.dispose();
      locCtrl.dispose();
      themeCtrl.dispose();
    }
  }

  Future<void> _editLunchDialog(
    HourglassScVisitSchedule v,
    HourglassScLunchSlot l,
  ) async {
    final hostCtrl = TextEditingController(text: l.hostFamily);
    final locCtrl = TextEditingController(text: l.location);
    final timeCtrl = TextEditingController(text: l.time);
    final notesCtrl = TextEditingController(text: l.notes);
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: Text(
            'Almoço · ${ScVisitDays.formatDayWithDate(v.tuesdayStartIso, l.weekday)}',
          ),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: hostCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Família / Anfitrião',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                if (v.lodgingHost.trim().isNotEmpty ||
                    v.lodgingAddress.trim().isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ActionChip(
                      avatar: const Icon(Icons.hotel_outlined, size: 15),
                      label: const Text(
                        'Preencher com a Hospedagem',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        hostCtrl.text = v.lodgingHost.trim().isNotEmpty
                            ? 'Na hospedagem (${v.lodgingHost.trim()})'
                            : 'Na hospedagem';
                        if (v.lodgingAddress.trim().isNotEmpty) {
                          locCtrl.text = v.lodgingAddress.trim();
                        }
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: timeCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Horário',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: locCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Local / Endereço',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: notesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Observações (opcional)',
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
              child: const Text('Salvar'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      final nextLunches = [
        for (final item in v.lunches)
          if (item.weekday == l.weekday)
            item.copyWith(
              hostFamily: hostCtrl.text.trim(),
              location: locCtrl.text.trim(),
              time: timeCtrl.text.trim(),
              notes: notesCtrl.text.trim(),
            )
          else
            item,
      ];
      await _saveVisit(v.copyWith(lunches: nextLunches));
    } finally {
      hostCtrl.dispose();
      locCtrl.dispose();
      timeCtrl.dispose();
      notesCtrl.dispose();
    }
  }

  Future<void> _editFieldItemDialog(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
    HourglassScFieldItem? existing, {
    int? defaultWeekday,
  }) async {
    var wd = existing?.weekday ?? defaultWeekday ?? DateTime.wednesday;
    var modality = existing?.modality ?? 'Casa em casa';
    var frontLabel = existing?.frontLabel ?? '';
    final timeCtrl = TextEditingController(text: existing?.time ?? '08:00');
    final locCtrl = TextEditingController(
      text: existing?.location ?? 'Salão do Reino',
    );
    final condCtrl = TextEditingController(text: existing?.conductor ?? '');
    final terCtrl = TextEditingController(text: existing?.territory ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    final conductorSuggestions = ws.fieldConductorNames;

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              existing == null ? 'Nova Saída de Campo / TPL' : 'Editar Saída',
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: wd,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Dia (Quarta–Dom)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: [
                              for (final d in ScVisitDays.activityWeekdays)
                                DropdownMenuItem(
                                  value: d,
                                  child: Text(
                                    ScVisitDays.formatDayWithDate(
                                      v.tuesdayStartIso,
                                      d,
                                    ),
                                  ),
                                ),
                            ],
                            onChanged: (val) {
                              if (val != null) setDState(() => wd = val);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 100,
                          child: TextField(
                            controller: timeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Horário',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue:
                          const [
                            'Casa em casa',
                            'TPL',
                            'Testemunho por telefone / Cartas',
                            'Testemunho Informal',
                            'Comunidades / Lago Grande',
                          ].contains(modality)
                          ? modality
                          : 'Casa em casa',
                      decoration: const InputDecoration(
                        labelText: 'Modalidade',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'Casa em casa',
                          child: Text('Casa em casa'),
                        ),
                        DropdownMenuItem(value: 'TPL', child: Text('TPL')),
                        DropdownMenuItem(
                          value: 'Testemunho por telefone / Cartas',
                          child: Text('Testemunho por telefone / Cartas'),
                        ),
                        DropdownMenuItem(
                          value: 'Testemunho Informal',
                          child: Text('Testemunho Informal'),
                        ),
                        DropdownMenuItem(
                          value: 'Comunidades / Lago Grande',
                          child: Text('Comunidades / Lago Grande'),
                        ),
                      ],
                      onChanged: (val) {
                        if (val != null) setDState(() => modality = val);
                      },
                    ),
                    const SizedBox(height: 8),
                    if (v.isAccompaniedVisit) ...[
                      DropdownButtonFormField<String>(
                        initialValue:
                            const [
                              '',
                              'SC',
                              'Acompanhante',
                            ].contains(frontLabel)
                            ? frontLabel
                            : '',
                        decoration: const InputDecoration(
                          labelText: 'Grupo / Casal (Visita Acompanhada)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: '',
                            child: Text('Geral (Congregação)'),
                          ),
                          DropdownMenuItem(
                            value: 'SC',
                            child: Text('Frente ${v.scBrotherDisplay} (SC)'),
                          ),
                          DropdownMenuItem(
                            value: 'Acompanhante',
                            child: Text(
                              'Frente ${v.accBrotherDisplay} (Acompanhante)',
                            ),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) setDState(() => frontLabel = val);
                        },
                      ),
                      const SizedBox(height: 8),
                    ],
                    TextField(
                      controller: locCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Local de Saída',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: condCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Dirigente',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    if (conductorSuggestions.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final c in conductorSuggestions.take(6))
                            ActionChip(
                              label: Text(
                                c,
                                style: const TextStyle(fontSize: 11),
                              ),
                              visualDensity: VisualDensity.compact,
                              onPressed: () =>
                                  setDState(() => condCtrl.text = c),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    TextField(
                      controller: terCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Território (opcional)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Observações',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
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
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;
      final item = HourglassScFieldItem(
        id: existing?.id ?? const Uuid().v4(),
        weekday: wd,
        time: timeCtrl.text.trim(),
        modality: modality,
        frontLabel: frontLabel,
        location: locCtrl.text.trim(),
        conductor: condCtrl.text.trim(),
        territory: terCtrl.text.trim(),
        notes: notesCtrl.text.trim(),
      );
      final nextList = [
        for (final f in v.fieldItems)
          if (f.id != item.id) f,
        item,
      ];
      await _saveVisit(v.copyWith(fieldItems: nextList));
    } finally {
      timeCtrl.dispose();
      locCtrl.dispose();
      condCtrl.dispose();
      terCtrl.dispose();
      notesCtrl.dispose();
    }
  }

  Future<void> _editStudyDialog(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
    HourglassScStudyArrangement? existing,
  ) async {
    var wd = existing?.weekday ?? DateTime.wednesday;
    var modality = existing?.modality ?? 'Estudo Bíblico';
    var frontRole = existing?.frontRole ?? 'Viajante (Irmão)';
    var pubCode = existing?.publicationCode ?? 'lff';
    final timeCtrl = TextEditingController(text: existing?.time ?? '09:30');
    final studentCtrl = TextEditingController(
      text: existing?.studentOrHouseholder ?? '',
    );
    final lessonCtrl = TextEditingController(text: existing?.lessonTitle ?? '');
    final pointCtrl = TextEditingController(text: existing?.lessonPoint ?? '');
    final instrCtrl = TextEditingController(
      text: existing?.instructorOrCompanion ?? '',
    );
    final addrCtrl = TextEditingController(
      text: existing?.addressOrLocation ?? '',
    );
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');

    final roleOptions = [
      'Viajante (Irmão)',
      'Esposa (Irmã)',
      if (v.isAccompaniedVisit) ...[
        'Acompanhante (Irmão)',
        'Acompanhante (Irmã)',
      ],
    ];
    if (!roleOptions.contains(frontRole)) {
      roleOptions.add(frontRole);
    }

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) {
            final lessonOptions =
                ScLessonCatalogHelper.lessonLabelsForPublication(pubCode);
            final pointOptions = ScLessonCatalogHelper.pointTitlesForLesson(
              pubCode,
              lessonCtrl.text,
            );
            return AlertDialog(
              title: Text(
                existing == null
                    ? 'Novo Arranjo de Estudo / Revisita'
                    : 'Editar Arranjo de Estudo / Revisita',
              ),
              content: SizedBox(
                width: 490,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<int>(
                              initialValue: wd,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Dia (Quarta–Dom)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: [
                                for (final d in ScVisitDays.activityWeekdays)
                                  DropdownMenuItem(
                                    value: d,
                                    child: Text(
                                      ScVisitDays.formatDayWithDate(
                                        v.tuesdayStartIso,
                                        d,
                                      ),
                                    ),
                                  ),
                              ],
                              onChanged: (val) {
                                if (val != null) setDState(() => wd = val);
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 100,
                            child: TextField(
                              controller: timeCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Horário',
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
                            child: DropdownButtonFormField<String>(
                              initialValue: modality,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Modalidade',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'Estudo Bíblico',
                                  child: Text('Estudo Bíblico'),
                                ),
                                DropdownMenuItem(
                                  value: 'Revisita',
                                  child: Text('Revisita'),
                                ),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  setDState(() => modality = val);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: frontRole,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Frente / Casal',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: [
                                for (final r in roleOptions)
                                  DropdownMenuItem(value: r, child: Text(r)),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  setDState(() => frontRole = val);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: studentCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nome do Estudante / Morador',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        initialValue:
                            kScStudyPublications.any((p) => p.code == pubCode)
                            ? pubCode
                            : 'other',
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Publicação de Estudo',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          for (final p in kScStudyPublications)
                            DropdownMenuItem(
                              value: p.code,
                              child: Text(p.label),
                            ),
                        ],
                        onChanged: (val) {
                          if (val == null) return;
                          setDState(() {
                            pubCode = val;
                            lessonCtrl.clear();
                            pointCtrl.clear();
                          });
                        },
                      ),
                      const SizedBox(height: 8),
                      if (lessonOptions.isNotEmpty)
                        DropdownButtonFormField<String>(
                          initialValue: lessonOptions.contains(lessonCtrl.text)
                              ? lessonCtrl.text
                              : null,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText:
                                'Lição a Considerar (Base Seja Feliz / LL)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: [
                            for (final l in lessonOptions)
                              DropdownMenuItem(
                                value: l,
                                child: Text(l, overflow: TextOverflow.ellipsis),
                              ),
                          ],
                          onChanged: (val) {
                            if (val == null) return;
                            setDState(() {
                              lessonCtrl.text = val;
                              pointCtrl.clear();
                            });
                          },
                        )
                      else
                        TextField(
                          controller: lessonCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Lição / Capítulo / Assunto',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      if (pointOptions.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          initialValue: pointOptions.contains(pointCtrl.text)
                              ? pointCtrl.text
                              : null,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Ponto da Lição (opcional)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: [
                            for (final pt in pointOptions)
                              DropdownMenuItem(
                                value: pt,
                                child: Text(
                                  pt,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setDState(() => pointCtrl.text = val);
                            }
                          },
                        ),
                      ] else ...[
                        const SizedBox(height: 8),
                        TextField(
                          controller: pointCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Subtítulo / Ponto (opcional)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      TextField(
                        controller: instrCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Publicador / Instrutor que acompanha',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: addrCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Endereço / Local',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: notesCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Observações',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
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
                  child: const Text('Salvar'),
                ),
              ],
            );
          },
        ),
      );
      if (ok != true) return;
      final item = HourglassScStudyArrangement(
        id: existing?.id ?? const Uuid().v4(),
        weekday: wd,
        time: timeCtrl.text.trim(),
        modality: modality,
        frontRole: frontRole,
        studentOrHouseholder: studentCtrl.text.trim(),
        publicationCode: pubCode,
        publicationLabel: ScLessonCatalogHelper.publicationLabel(pubCode),
        lessonTitle: lessonCtrl.text.trim(),
        lessonPoint: pointCtrl.text.trim(),
        instructorOrCompanion: instrCtrl.text.trim(),
        addressOrLocation: addrCtrl.text.trim(),
        notes: notesCtrl.text.trim(),
      );
      final nextList = [
        for (final s in v.studyArrangements)
          if (s.id != item.id) s,
        item,
      ];
      await _saveVisit(v.copyWith(studyArrangements: nextList));
    } finally {
      timeCtrl.dispose();
      studentCtrl.dispose();
      lessonCtrl.dispose();
      pointCtrl.dispose();
      instrCtrl.dispose();
      addrCtrl.dispose();
      notesCtrl.dispose();
    }
  }

  Future<void> _editShepherdingDialog(
    HourglassWorkspace ws,
    HourglassScVisitSchedule v,
    HourglassScShepherdingVisit? existing,
  ) async {
    var wd = existing?.weekday ?? DateTime.thursday;
    var teamLabel = existing?.teamLabel ?? 'Casal Visitante (SC)';
    final timeCtrl = TextEditingController(text: existing?.time ?? '16:30');
    final recCtrl = TextEditingController(text: existing?.recipientName ?? '');
    final fallbackCompCtrl = TextEditingController(
      text: existing?.companionNamesFallback ?? '',
    );
    final locCtrl = TextEditingController(text: existing?.location ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    final selectedCompanionIds = Set<int>.from(
      existing?.companionPublisherIds ?? const <int>[],
    );
    final eldersAndMs = ws.activeEldersAndMs;
    final activePubs = ws.publishers.where((p) => !p.isInactive).toList()
      ..sort((a, b) => a.shortDisplayName.compareTo(b.shortDisplayName));

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              existing == null ? 'Novo Pastoreio' : 'Editar Pastoreio',
            ),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: wd,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Dia (Quarta–Dom)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: [
                              for (final d in ScVisitDays.activityWeekdays)
                                DropdownMenuItem(
                                  value: d,
                                  child: Text(
                                    ScVisitDays.formatDayWithDate(
                                      v.tuesdayStartIso,
                                      d,
                                    ),
                                  ),
                                ),
                            ],
                            onChanged: (val) {
                              if (val != null) setDState(() => wd = val);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 100,
                          child: TextField(
                            controller: timeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Horário',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue:
                          const [
                            'Casal Visitante (SC)',
                            'Casal Acompanhante',
                          ].contains(teamLabel)
                          ? teamLabel
                          : 'Casal Visitante (SC)',
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Irmão / Responsável pelo Pastoreio',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        DropdownMenuItem(
                          value: 'Casal Visitante (SC)',
                          child: Text(
                            v.circuitOverseerName.trim().isNotEmpty
                                ? '${v.circuitOverseerName.trim()} (SC)'
                                : 'Superintendente (SC)',
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'Casal Acompanhante',
                          child: Text(
                            v.accompanyingBrotherName.trim().isNotEmpty
                                ? '${v.accompanyingBrotherName.trim()} (Acompanhante)'
                                : 'Irmão Acompanhante',
                          ),
                        ),
                      ],
                      onChanged: (val) {
                        if (val != null) setDState(() => teamLabel = val);
                      },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: recCtrl,
                      decoration: const InputDecoration(
                        labelText:
                            'Publicadores ou Família que recebem a visita',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    if (activePubs.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      SizedBox(
                        height: 34,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            for (final p in activePubs)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ActionChip(
                                  label: Text(
                                    p.shortDisplayName,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => setDState(() {
                                    final cur = recCtrl.text.trim();
                                    recCtrl.text = cur.isEmpty
                                        ? p.shortDisplayName
                                        : '$cur & ${p.shortDisplayName}';
                                  }),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    const Text(
                      'Quem acompanha (Ancião ou Servo Ministerial):',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (eldersAndMs.isEmpty)
                      const Text(
                        'Nenhum Ancião/SM marcado no cadastro de publicadores.',
                        style: TextStyle(fontSize: 11.5, color: Colors.grey),
                      )
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final p in eldersAndMs)
                            FilterChip(
                              label: Text(
                                '${p.shortDisplayName} (${p.isElder ? 'Anc.' : 'SM'})',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              visualDensity: VisualDensity.compact,
                              selected: selectedCompanionIds.contains(p.id),
                              onSelected: (sel) => setDState(() {
                                if (sel) {
                                  selectedCompanionIds.add(p.id);
                                } else {
                                  selectedCompanionIds.remove(p.id);
                                }
                              }),
                            ),
                        ],
                      ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: fallbackCompCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Outro acompanhante (opcional)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: locCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Local / Endereço',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Observações / Assunto',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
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
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;
      final item = HourglassScShepherdingVisit(
        id: existing?.id ?? const Uuid().v4(),
        weekday: wd,
        time: timeCtrl.text.trim(),
        teamLabel: teamLabel,
        recipientName: recCtrl.text.trim(),
        companionPublisherIds: selectedCompanionIds.toList(),
        companionNamesFallback: fallbackCompCtrl.text.trim(),
        location: locCtrl.text.trim(),
        notes: notesCtrl.text.trim(),
      );
      final nextList = [
        for (final s in v.shepherdingVisits)
          if (s.id != item.id) s,
        item,
      ];
      await _saveVisit(v.copyWith(shepherdingVisits: nextList));
    } finally {
      timeCtrl.dispose();
      recCtrl.dispose();
      fallbackCompCtrl.dispose();
      locCtrl.dispose();
      notesCtrl.dispose();
    }
  }

  String _companionSummary(
    HourglassWorkspace ws,
    HourglassScShepherdingVisit sh,
  ) {
    final names = <String>[];
    for (final pid in sh.companionPublisherIds) {
      final p = ws.publishersById[pid];
      if (p != null) {
        names.add(
          '${p.shortDisplayName}${p.apptPt.isNotEmpty ? ' (${p.apptPt})' : ''}',
        );
      }
    }
    if (sh.companionNamesFallback.trim().isNotEmpty) {
      names.add(sh.companionNamesFallback.trim());
    }
    return names.isEmpty ? 'A definir' : names.join(', ');
  }

  Widget _timePill(String time, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        time.isEmpty ? '—' : time,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }

  Widget _smallBadge(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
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
