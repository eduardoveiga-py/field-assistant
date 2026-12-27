import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_logger.dart';
import '../../../core/app_theme.dart';
import '../../../hourglass/hourglass_models.dart';
import '../../../hourglass/hourglass_publication_covers.dart';
import '../../../hourglass/hourglass_publications.dart';
import '../../../hourglass/hourglass_s28_pdf_service.dart';
import '../../../reports/binary_file_saver.dart';
import '../../providers.dart';
import '../../widgets/settings/library_file_picker.dart';

/// Aba Publicações (Inventário, Chegadas, S-28 idêntico ao JW Hub, Estatísticas & Miniaturas).
class HourglassPublicationsTab extends ConsumerStatefulWidget {
  final HourglassWorkspace workspace;

  const HourglassPublicationsTab({super.key, required this.workspace});

  @override
  ConsumerState<HourglassPublicationsTab> createState() =>
      _HourglassPublicationsTabState();
}

class _HourglassPublicationsTabState
    extends ConsumerState<HourglassPublicationsTab> {
  String _subView = 'stock'; // 'stock', 'stats', 's28', 'thumbs'
  String? _selectedMonthKey;
  String? _categoryFilterId;
  HourglassPublicationStockStatus? _statusFilter;
  String _thumbsFilter = 'all'; // 'all', 'missing', 'has'
  bool _includeThumbnailsInS28 = true;
  bool _busyAction = false;
  bool _hydratingDefaultCovers = false;

  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _languageCtrl = TextEditingController(
    text: 'Ticuna',
  );
  final TextEditingController _studyWtCtrl = TextEditingController();
  final TextEditingController _workbookCtrl = TextEditingController();
  String? _syncedOrderMonth;

  @override
  void initState() {
    super.initState();
    _syncLanguageDefault(widget.workspace);
    _maybeHydrateBuiltInCovers(widget.workspace);
  }

  @override
  void didUpdateWidget(covariant HourglassPublicationsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace.congregation.name !=
        widget.workspace.congregation.name) {
      _syncLanguageDefault(widget.workspace);
    }
    if (!widget.workspace.publications.coversSeeded &&
        oldWidget.workspace.publications.coversSeeded !=
            widget.workspace.publications.coversSeeded) {
      _maybeHydrateBuiltInCovers(widget.workspace);
    }
  }

  void _maybeHydrateBuiltInCovers(HourglassWorkspace ws) {
    final isTicuna =
        ws.congregation.number == 154484 &&
        !ws.congregation.name.toLowerCase().contains('teste');
    if (_hydratingDefaultCovers ||
        !isTicuna ||
        ws.publications.isEmpty ||
        ws.publications.coversSeeded) {
      return;
    }
    _hydratingDefaultCovers = true;
    Future<void>.microtask(() async {
      try {
        await ref
            .read(hourglassRepositoryProvider)
            .applyBuiltInDefaultCovers(overwriteExisting: false);
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao aplicar capas padrão de publicações',
          e,
          st,
        );
      } finally {
        if (mounted) _hydratingDefaultCovers = false;
      }
    });
  }

  void _syncLanguageDefault(HourglassWorkspace ws) {
    final lower = ws.congregation.name.toLowerCase();
    if (lower.contains('ticuna')) {
      _languageCtrl.text = 'Ticuna';
    } else if (_languageCtrl.text.trim().isEmpty) {
      _languageCtrl.text = 'Português';
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _languageCtrl.dispose();
    _studyWtCtrl.dispose();
    _workbookCtrl.dispose();
    super.dispose();
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.redAccent : null,
      ),
    );
  }

  String _activeMonthKey(HourglassPublicationsState state) {
    final available = state.availableMonthKeys;
    if (available.isEmpty) {
      final now = DateTime.now();
      return '${now.year}-${now.month.toString().padLeft(2, '0')}';
    }
    if (_selectedMonthKey != null && available.contains(_selectedMonthKey)) {
      return _selectedMonthKey!;
    }
    return available.last;
  }

  void _syncMonthlyOrderControllers(
    HourglassPublicationsState state,
    String monthKey,
  ) {
    if (_syncedOrderMonth == monthKey) return;
    _syncedOrderMonth = monthKey;
    final rep = state.monthReportFor(monthKey);
    _studyWtCtrl.text = (rep?.studyWatchtowerRequested ?? 0) > 0
        ? '${rep!.studyWatchtowerRequested}'
        : '';
    _workbookCtrl.text = (rep?.workbookRequested ?? 0) > 0
        ? '${rep!.workbookRequested}'
        : '';
  }

  Future<String?> _compressPublicationThumbnail(Uint8List rawBytes) async {
    if (rawBytes.isEmpty) return null;
    for (final width in const [144, 112, 84, 64]) {
      try {
        final codec = await ui.instantiateImageCodec(
          rawBytes,
          targetWidth: width,
        );
        final frame = await codec.getNextFrame();
        final img = frame.image;
        final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
        img.dispose();
        codec.dispose();
        if (byteData == null) continue;
        final pngBytes = byteData.buffer.asUint8List();
        if (pngBytes.lengthInBytes <= 24 * 1024 || width == 64) {
          return base64Encode(pngBytes);
        }
      } catch (e, st) {
        AppLogger.warning('Falha ao comprimir miniatura de publicação', e, st);
        return null;
      }
    }
    return null;
  }

  Future<void> _uploadThumbnail(HourglassPublicationItem item) async {
    try {
      final picked = await pickLibraryFile(
        dialogTitle: 'Selecionar capa (${item.orderCodeWithLanguage})',
        allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
      );
      if (picked == null) return;
      final compressed = await _compressPublicationThumbnail(picked.bytes);
      if (compressed == null) {
        _showSnack(
          'Não foi possível processar esta imagem. Tente PNG ou JPG.',
          isError: true,
        );
        return;
      }
      await ref
          .read(hourglassRepositoryProvider)
          .updatePublicationThumbnail(
            publicationId: item.id,
            base64Data: compressed,
          );
      _showSnack('Miniatura de "${item.code}" atualizada!');
    } catch (e, st) {
      AppLogger.warning('Erro ao fazer upload de miniatura', e, st);
      _showSnack('Erro ao enviar miniatura: $e', isError: true);
    }
  }

  Future<void> _removeThumbnail(HourglassPublicationItem item) async {
    try {
      await ref
          .read(hourglassRepositoryProvider)
          .updatePublicationThumbnail(publicationId: item.id, base64Data: null);
      _showSnack('Miniatura de "${item.code}" removida.');
    } catch (e, st) {
      AppLogger.warning('Erro ao remover miniatura', e, st);
      _showSnack('Erro ao remover miniatura: $e', isError: true);
    }
  }

  Future<void> _uploadJwHubLogo() async {
    try {
      final picked = await pickLibraryFile(
        dialogTitle: 'Selecionar imagem do logotipo JW HUB',
        allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
      );
      if (picked == null) return;
      final compressed = await _compressPublicationThumbnail(picked.bytes);
      if (compressed == null) {
        _showSnack(
          'Não foi possível processar esta imagem. Tente PNG ou JPG.',
          isError: true,
        );
        return;
      }
      await ref
          .read(hourglassRepositoryProvider)
          .updatePublicationThumbnail(
            publicationId: HourglassPublicationCovers.jwHubLogoKey,
            base64Data: compressed,
          );
      _showSnack('Logotipo JW HUB atualizado para os PDFs S-28 e Inventário!');
    } catch (e, st) {
      AppLogger.warning('Erro ao enviar logotipo JW HUB', e, st);
      _showSnack('Erro ao enviar logotipo: $e', isError: true);
    }
  }

  Future<void> _resetJwHubLogo() async {
    try {
      await ref
          .read(hourglassRepositoryProvider)
          .updatePublicationThumbnail(
            publicationId: HourglassPublicationCovers.jwHubLogoKey,
            base64Data: null,
          );
      _showSnack('Logotipo JW HUB restaurado para o original!');
    } catch (e, st) {
      AppLogger.warning('Erro ao restaurar logotipo JW HUB', e, st);
      _showSnack('Erro ao restaurar logotipo: $e', isError: true);
    }
  }

  Widget _buildJwHubLogoPickerTile(
    HourglassPublicationsState state,
    bool isDark,
  ) {
    final customBytes = state.thumbnailBytesFor(
      HourglassPublicationCovers.jwHubLogoKey,
    );
    final hasCustom = HourglassS28PdfService.isValidRasterImage(customBytes);
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F242D) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: Theme.of(context).dividerColor.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: hasCustom
                    ? Image.memory(
                        customBytes!,
                        width: 40,
                        height: 40,
                        fit: BoxFit.cover,
                      )
                    : Image.asset(
                        HourglassPublicationCovers.jwHubLogoAssetPath,
                        width: 40,
                        height: 40,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          width: 40,
                          height: 40,
                          color: const Color(0xFFE36600),
                          alignment: Alignment.center,
                          child: const Text(
                            'JW\nHUB',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              height: 1.0,
                            ),
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Logotipo JW HUB (Cabeçalho S-28 / Inventário)',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5,
                      ),
                    ),
                    Text(
                      hasCustom
                          ? 'Imagem personalizada em uso'
                          : 'Imagem oficial JW HUB em uso',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Colors.grey,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.upload_outlined, size: 15),
                label: Text(
                  hasCustom ? 'Trocar Logo' : 'Enviar Foto do Logo',
                  style: const TextStyle(fontSize: 12),
                ),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: _uploadJwHubLogo,
              ),
              if (hasCustom)
                TextButton.icon(
                  icon: const Icon(Icons.restore, size: 15),
                  label: const Text(
                    'Usar Original',
                    style: TextStyle(fontSize: 12),
                  ),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _resetJwHubLogo,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _saveStandingRequests(
    HourglassPublicationsState state,
    String monthKey,
  ) async {
    final wt = int.tryParse(_studyWtCtrl.text.trim()) ?? 0;
    final wb = int.tryParse(_workbookCtrl.text.trim()) ?? 0;
    final months = List<HourglassPublicationMonthReport>.from(state.months);
    final idx = months.indexWhere((m) => m.month == monthKey);
    if (idx >= 0) {
      months[idx] = months[idx].copyWith(
        studyWatchtowerRequested: math.max(0, wt),
        workbookRequested: math.max(0, wb),
      );
    } else {
      months.add(
        HourglassPublicationMonthReport(
          month: monthKey,
          studyWatchtowerRequested: math.max(0, wt),
          workbookRequested: math.max(0, wb),
        ),
      );
    }
    try {
      await ref
          .read(hourglassRepositoryProvider)
          .savePublicationsState(state.copyWith(months: months));
      _showSnack(
        'Pedidos mensais salvos para ${HourglassPublicationsState.formatMonthPt(monthKey)}.',
      );
    } catch (e, st) {
      AppLogger.warning('Erro ao salvar pedidos de Sentinela/Apostila', e, st);
      _showSnack('Erro ao salvar pedidos: $e', isError: true);
    }
  }

  Future<void> _exportS28Pdf(HourglassWorkspace ws, String monthKey) async {
    setState(() => _busyAction = true);
    try {
      final bytes = await HourglassS28PdfService.generateS28PdfBytes(
        ws,
        monthKey: monthKey,
        includeThumbnails: _includeThumbnailsInS28,
        languageLabel: _languageCtrl.text.trim(),
      );
      final fileName = 'relatorio_s28_${monthKey.replaceAll('-', '_')}.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Relatório S-28',
      );
      _showSnack('Relatório S-28 "$fileName" gerado com sucesso!');
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar PDF S-28', e, st);
      _showSnack('Erro ao gerar PDF S-28: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _exportInventoryPdf(
    HourglassWorkspace ws,
    String monthKey,
  ) async {
    setState(() => _busyAction = true);
    try {
      final bytes =
          await HourglassS28PdfService.generateInventoryReviewPdfBytes(
            ws,
            monthKey: monthKey,
            includeThumbnails: _includeThumbnailsInS28,
            languageLabel: _languageCtrl.text.trim(),
          );
      final fileName = 'inventario_${monthKey.replaceAll('-', '_')}.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Relatório de Inventário',
      );
      _showSnack('Inventário "$fileName" gerado com sucesso!');
    } catch (e, st) {
      AppLogger.warning('Falha ao gerar PDF Inventário', e, st);
      _showSnack('Erro ao gerar PDF de Inventário: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _seedInitialDatabase() async {
    setState(() => _busyAction = true);
    try {
      await ref
          .read(hourglassRepositoryProvider)
          .seedDefaultTicunaPublications();
      setState(() {
        _selectedMonthKey = '2026-11';
        _syncedOrderMonth = null;
      });
      _showSnack('Base inicial de Publicações (Dez/25–Nov/26) carregada!');
    } catch (e, st) {
      AppLogger.warning('Falha ao carregar base de publicações', e, st);
      _showSnack('Erro ao carregar base: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final state = ws.publications;
    final monthKey = _activeMonthKey(state);
    _syncMonthlyOrderControllers(state, monthKey);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (state.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.inventory_2_outlined,
                  size: 56,
                  color: Color(0xFFDF711B),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Inventário de Publicações & S-28',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Gerencie o inventário mensal, chegadas, saídas médias de 6 meses, alertas de estoque e gere o S-28 oficial com miniaturas das capas.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      icon: const Icon(Icons.auto_fix_high),
                      label: const Text('Carregar Base Ticuna (Dez/25–Nov/26)'),
                      onPressed: _busyAction ? null : _seedInitialDatabase,
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.add),
                      label: const Text('Nova Publicação'),
                      onPressed: () => _showCreateOrEditItemDialog(state, null),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'stock',
                      icon: Icon(Icons.inventory_2_outlined, size: 15),
                      label: Text('Estoque'),
                    ),
                    ButtonSegment(
                      value: 'stats',
                      icon: Icon(Icons.analytics_outlined, size: 15),
                      label: Text('Estatísticas'),
                    ),
                    ButtonSegment(
                      value: 's28',
                      icon: Icon(Icons.description_outlined, size: 15),
                      label: Text('S-28'),
                    ),
                    ButtonSegment(
                      value: 'thumbs',
                      icon: Icon(Icons.photo_library_outlined, size: 15),
                      label: Text('Miniaturas'),
                    ),
                  ],
                  selected: {_subView},
                  onSelectionChanged: (s) => setState(() => _subView = s.first),
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(color: Theme.of(context).dividerColor),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: DropdownButton<String>(
                      value: monthKey,
                      isDense: true,
                      underline: const SizedBox.shrink(),
                      items: [
                        for (final mk in state.availableMonthKeys.reversed)
                          DropdownMenuItem(
                            value: mk,
                            child: Text(
                              HourglassPublicationsState.formatMonthPt(mk),
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            _selectedMonthKey = v;
                            _syncedOrderMonth = null;
                          });
                        }
                      },
                    ),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.calendar_month_outlined, size: 16),
                    label: const Text('+ Novo Mês'),
                    onPressed: _busyAction
                        ? null
                        : () => _showCreateMonthDialog(state, monthKey),
                  ),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                    label: const Text('PDF S-28'),
                    onPressed: _busyAction
                        ? null
                        : () => _exportS28Pdf(ws, monthKey),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.fact_check_outlined, size: 16),
                    label: const Text('Inventário'),
                    onPressed: _busyAction
                        ? null
                        : () => _exportInventoryPdf(ws, monthKey),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: switch (_subView) {
            'stats' => _buildStatsView(ws, state, monthKey, isDark),
            's28' => _buildS28AndCategoriesView(ws, state, monthKey, isDark),
            'thumbs' => _buildThumbnailsManagerView(ws, state, isDark),
            _ => _buildStockView(ws, state, monthKey, isDark),
          },
        ),
      ],
    );
  }

  Widget _buildStockView(
    HourglassWorkspace ws,
    HourglassPublicationsState state,
    String monthKey,
    bool isDark,
  ) {
    final analyses = state.analyzeMonth(monthKey, onlyPresentInMonth: true);
    final q = _searchCtrl.text.trim().toLowerCase();
    final sortedCats = List<HourglassPublicationCategory>.from(state.categories)
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    final filtered = analyses.where((a) {
      if (_categoryFilterId != null && a.category.id != _categoryFilterId) {
        return false;
      }
      if (_statusFilter != null && a.status != _statusFilter) {
        return false;
      }
      if (q.isEmpty) return true;
      return a.item.code.toLowerCase().contains(q) ||
          a.item.orderCode.toLowerCase().contains(q) ||
          a.item.reportName.toLowerCase().contains(q) ||
          a.item.fullName.toLowerCase().contains(q) ||
          a.category.name.toLowerCase().contains(q);
    }).toList();

    final monthRep = state.monthReportFor(monthKey);
    final totalUnits = analyses.fold<int>(0, (s, a) => s + a.closingStock);
    final totalArrived = analyses.fold<int>(0, (s, a) => s + a.receivedInMonth);
    final totalOut = analyses.fold<int>(0, (s, a) => s + a.outgoingInMonth);

    return ListView(
      key: const ValueKey('pub_stock_list'),
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${HourglassPublicationsState.formatMonthPt(monthKey)} · ${analyses.length} itens',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'Estoque total: $totalUnits un. · Chegaram: +$totalArrived · Saídas no mês: -$totalOut'
                          '${monthRep?.isCounted == false ? ' (Mês sem contagem oficial — estimado)' : ''}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: isDark
                                ? const Color(0xFF94A3B8)
                                : AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        FilledButton.icon(
                          icon: const Icon(Icons.edit_note, size: 18),
                          label: const Text('Lançar Mês em Lote'),
                          onPressed: () =>
                              _showBatchMonthEntryDialog(state, monthKey),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.add, size: 17),
                          label: const Text('Nova Publicação'),
                          onPressed: () =>
                              _showCreateOrEditItemDialog(state, null),
                        ),
                        () {
                          final manageable = state.items
                              .where(
                                (i) =>
                                    !i.isOutros || i.id == 'pub_bibles_outros',
                              )
                              .toList();
                          final missingCount = manageable
                              .where(
                                (i) =>
                                    !HourglassS28PdfService.isValidRasterImage(
                                      state.thumbnailBytesFor(i.id),
                                    ),
                              )
                              .length;
                          return OutlinedButton.icon(
                            icon: const Icon(
                              Icons.photo_library_outlined,
                              size: 16,
                            ),
                            label: Text(
                              missingCount > 0
                                  ? 'Miniaturas ($missingCount c/ padrão)'
                                  : 'Gerenciar Miniaturas',
                            ),
                            onPressed: () => setState(() {
                              _thumbsFilter = missingCount > 0
                                  ? 'missing'
                                  : 'all';
                              _subView = 'thumbs';
                            }),
                          );
                        }(),
                      ],
                    ),
                  ],
                ),
                const Divider(height: 18),
                const Text(
                  'Pedidos Mensais (Sem necessidade de inventário individual)',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 210,
                      child: TextField(
                        controller: _studyWtCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'A Sentinela de Estudo (qtd. pedida)',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 210,
                      child: TextField(
                        controller: _workbookCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Apostila Vida e Ministério (qtd.)',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.save_outlined, size: 17),
                      label: const Text('Salvar Pedidos'),
                      onPressed: () => _saveStandingRequests(state, monthKey),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        // Filtros e Busca
        TextField(
          controller: _searchCtrl,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText:
                'Buscar código (lffi, T-sfr, wp20.2), título ou categoria...',
            prefixIcon: const Icon(Icons.search, size: 19),
            isDense: true,
            suffixIcon: _searchCtrl.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () => setState(() => _searchCtrl.clear()),
                  )
                : null,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ChoiceChip(
                label: Text('Todas (${analyses.length})'),
                selected: _categoryFilterId == null,
                onSelected: (_) => setState(() => _categoryFilterId = null),
              ),
              for (final cat in sortedCats) ...[
                const SizedBox(width: 6),
                ChoiceChip(
                  label: Text(cat.name),
                  selected: _categoryFilterId == cat.id,
                  onSelected: (sel) =>
                      setState(() => _categoryFilterId = sel ? cat.id : null),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ChoiceChip(
                label: const Text('Todos status'),
                selected: _statusFilter == null,
                onSelected: (_) => setState(() => _statusFilter = null),
              ),
              for (final st in HourglassPublicationStockStatus.values) ...[
                const SizedBox(width: 6),
                ChoiceChip(
                  label: Text(st.label),
                  selected: _statusFilter == st,
                  onSelected: (sel) =>
                      setState(() => _statusFilter = sel ? st : null),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (filtered.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                child: Text('Nenhuma publicação encontrada neste filtro.'),
              ),
            ),
          )
        else
          for (final a in filtered)
            _buildPublicationOrderStyleCard(state, a, monthKey, isDark),
      ],
    );
  }

  Widget _buildPublicationOrderStyleCard(
    HourglassPublicationsState state,
    HourglassPublicationItemAnalysis a,
    String monthKey,
    bool isDark,
  ) {
    final thumbBytes = state.thumbnailBytesFor(a.item.id);
    final hasThumb = HourglassS28PdfService.isValidRasterImage(thumbBytes);
    final badgeColor = switch (a.status) {
      HourglassPublicationStockStatus.lowSupply => const Color(0xFFDC2626),
      HourglassPublicationStockStatus.stagnant => const Color(0xFFD97706),
      HourglassPublicationStockStatus.excess => const Color(0xFF7C3AED),
      HourglassPublicationStockStatus.normal => const Color(0xFF16A34A),
    };
    final cardBg = isDark ? const Color(0xFF1F242D) : const Color(0xFFFFFFFF);
    final thumbBg = isDark ? const Color(0xFF2B313C) : const Color(0xFFF1F5F9);

    return Card(
      color: cardBg,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: Theme.of(context).dividerColor.withValues(alpha: 0.45),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Miniatura da capa à esquerda (estilo JW Hub anexo)
            InkWell(
              onTap: () => _uploadThumbnail(a.item),
              borderRadius: BorderRadius.circular(6),
              child: Tooltip(
                message: hasThumb
                    ? 'Toque para alterar a miniatura'
                    : 'Toque para enviar miniatura da capa',
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    color: thumbBg,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: Theme.of(context).dividerColor
                          .withValues(alpha: 0.5),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(3),
                        child: hasThumb
                            ? Image.memory(thumbBytes!, fit: BoxFit.contain)
                            : Image.asset(
                                HourglassPublicationCovers
                                    .defaultBookIconAssetPath,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => Icon(
                                  Icons.menu_book_outlined,
                                  size: 26,
                                  color: isDark
                                      ? const Color(0xFF94A3B8)
                                      : AppTheme.textMuted,
                                ),
                              ),
                      ),
                      Positioned(
                        right: 2,
                        bottom: 2,
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Icon(
                            Icons.photo_camera,
                            size: 12,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          a.item.orderCodeWithLanguage,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: badgeColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: badgeColor.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Text(
                          a.status.label,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                            color: badgeColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${a.item.displayTitle} · ${a.category.name}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: isDark
                          ? const Color(0xFFCBD5E1)
                          : AppTheme.textDark,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(
                        'Estoque: ${a.closingStock}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        'Chegou no mês: +${a.receivedInMonth}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: a.receivedInMonth > 0
                              ? const Color(0xFF2563EB)
                              : null,
                          fontWeight: a.receivedInMonth > 0
                              ? FontWeight.w600
                              : null,
                        ),
                      ),
                      Text(
                        'Saída mês: ${a.outgoingInMonth}',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      Text(
                        'Média 6m: ${a.formattedAvg6m}/mês',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (a.monthsOfSupply != null && a.closingStock > 0)
                        Text(
                          'Cobertura: ${a.monthsOfSupply!.toStringAsFixed(1)} meses',
                          style: const TextStyle(fontSize: 12),
                        ),
                      if (a.recountAdjustment != 0)
                        Text(
                          'Reajuste inv.: ${a.recountAdjustment > 0 ? '+' : ''}${a.recountAdjustment}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF0284C7),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.edit, size: 14),
                        label: const Text(
                          'Lançar / Ajustar',
                          style: TextStyle(fontSize: 12),
                        ),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () =>
                            _showEditMonthlyLineDialog(state, a, monthKey),
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.image_outlined, size: 14),
                        label: Text(
                          hasThumb ? 'Trocar Miniatura' : 'Miniatura',
                          style: const TextStyle(fontSize: 12),
                        ),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => _uploadThumbnail(a.item),
                      ),
                      if (hasThumb)
                        IconButton(
                          tooltip: 'Remover miniatura',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.delete_outline, size: 17),
                          onPressed: () => _removeThumbnail(a.item),
                        ),
                      IconButton(
                        tooltip: 'Editar cadastro da publicação',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.tune, size: 17),
                        onPressed: () =>
                            _showCreateOrEditItemDialog(state, a.item),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatsView(
    HourglassWorkspace ws,
    HourglassPublicationsState state,
    String monthKey,
    bool isDark,
  ) {
    final analyses = state.analyzeMonth(monthKey, onlyPresentInMonth: true);
    final allAnalyses12m = state.analyzeMonth(
      monthKey,
      onlyPresentInMonth: false,
    );
    final alerts = state.buildStockAlerts(monthKey);
    final aggregates = state.buildMonthlyAggregates();

    final nonOutros = analyses.where((a) => !a.item.isOutros).toList();
    final s28Items = analyses.where((a) => a.item.includeInS28).toList();
    final totalStockAll = analyses.fold<int>(0, (s, a) => s + a.closingStock);
    final totalStockS28 = s28Items.fold<int>(0, (s, a) => s + a.closingStock);
    final totalOut12m = allAnalyses12m.fold<int>(
      0,
      (s, a) => s + a.totalOutgoing12m,
    );
    final totalRec12m = allAnalyses12m.fold<int>(
      0,
      (s, a) => s + a.totalReceived12m,
    );
    final stagnantList =
        nonOutros
            .where((a) => a.status == HourglassPublicationStockStatus.stagnant)
            .toList()
          ..sort((a, b) => b.closingStock.compareTo(a.closingStock));
    final excessList =
        nonOutros
            .where((a) => a.status == HourglassPublicationStockStatus.excess)
            .toList()
          ..sort((a, b) => b.closingStock.compareTo(a.closingStock));
    final reorderList = nonOutros.where((a) => a.suggestedOrderQty > 0).toList()
      ..sort(
        (a, b) => (a.monthsOfSupply ?? 999).compareTo(b.monthsOfSupply ?? 999),
      );

    final maxY = aggregates.fold<double>(
      100,
      (m, g) => math.max(
        m,
        math.max(g.totalReceived.toDouble(), g.totalOutgoing.toDouble()),
      ),
    );

    return ListView(
      key: const ValueKey('pub_stats_list'),
      padding: const EdgeInsets.all(14),
      children: [
        LayoutBuilder(
          builder: (_, box) {
            final w = box.maxWidth;
            final cols = w >= 920 ? 4 : (w >= 520 ? 2 : 1);
            final cardW = cols == 1 ? w : (w - 10 * (cols - 1)) / cols;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _kpiCard(
                  width: cardW,
                  title: 'Estoque Oficial S-28',
                  value: '$totalStockS28 un.',
                  subtitle: 'Total c/ Outros: $totalStockAll un.',
                  icon: Icons.menu_book,
                  color: const Color(0xFF1B365D),
                ),
                _kpiCard(
                  width: cardW,
                  title: 'Movimento 12 Meses',
                  value: '$totalOut12m saídas',
                  subtitle: 'Entradas: +$totalRec12m un.',
                  icon: Icons.swap_vert,
                  color: const Color(0xFF16A34A),
                ),
                _kpiCard(
                  width: cardW,
                  title: 'Excesso / Alto Saldo',
                  value: '${excessList.length} itens',
                  subtitle: excessList.isNotEmpty
                      ? 'Topo: ${excessList.first.item.code} (${excessList.first.closingStock})'
                      : 'Nenhum item acima do teto',
                  icon: Icons.warning_amber_rounded,
                  color: const Color(0xFF7C3AED),
                ),
                _kpiCard(
                  width: cardW,
                  title: 'Pouco Giro / Parados',
                  value: '${stagnantList.length} itens',
                  subtitle: stagnantList.isNotEmpty
                      ? 'Ex.: ${stagnantList.take(2).map((e) => e.item.code).join(', ')}'
                      : 'Todos girando',
                  icon: Icons.pause_circle_outline,
                  color: const Color(0xFFD97706),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        if (aggregates.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Entradas (Chegadas) vs Saídas Mensais (12 Meses)',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Azul = Chegaram no mês · Verde = Saídas distribuídas à congregação',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 200,
                    child: BarChart(
                      BarChartData(
                        maxY: maxY * 1.15,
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
                              getTitlesWidget: (v, _) {
                                final i = v.toInt();
                                if (i < 0 || i >= aggregates.length) {
                                  return const SizedBox.shrink();
                                }
                                final mk = aggregates[i].month;
                                final short = mk.length >= 7
                                    ? '${mk.substring(5)}/${mk.substring(2, 4)}'
                                    : mk;
                                return Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    short,
                                    style: const TextStyle(fontSize: 10),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        barGroups: [
                          for (var i = 0; i < aggregates.length; i++)
                            BarChartGroupData(
                              x: i,
                              barsSpace: 3,
                              barRods: [
                                BarChartRodData(
                                  toY: aggregates[i].totalReceived.toDouble(),
                                  width: 8,
                                  color: const Color(0xFF2563EB),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                                BarChartRodData(
                                  toY: aggregates[i].totalOutgoing.toDouble(),
                                  width: 8,
                                  color: const Color(0xFF16A34A),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Recomendações do Administrador de Estoque',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                ),
                const SizedBox(height: 8),
                const Text(
                  '1. Cobertura em Meses (Estoque ÷ Média 6m): indica exatamente por quantos meses cada publicação atual dura sem novos pedidos.\n'
                  '2. Revistas Antigas (2018–2021) & Folhetos Excedentes: concentre campanhas de campo nos itens acima de 18 meses de cobertura antes de solicitar mais.\n'
                  '3. Ponto de Reposição (< 2 meses de cobertura): gera sugestão automática para compor estoque de segurança de 4 meses.',
                  style: TextStyle(fontSize: 12.5, height: 1.4),
                ),
                if (reorderList.isNotEmpty) ...[
                  const Divider(height: 16),
                  const Text(
                    'Sugestão de Pedidos Prioritários',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  for (final r in reorderList)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.add_shopping_cart,
                        color: Color(0xFFDC2626),
                        size: 18,
                      ),
                      title: Text(
                        '${r.item.orderCodeWithLanguage} · Sugestão: +${r.suggestedOrderQty} un.',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        'Atual: ${r.closingStock} un. · Média: ${r.formattedAvg6m}/mês (${r.monthsOfSupply?.toStringAsFixed(1) ?? '0'} meses restantes)',
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Alertas Ativos de Inventário (${alerts.length})',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14.5,
                  ),
                ),
                const SizedBox(height: 8),
                if (alerts.isEmpty)
                  const Text('Nenhum alerta crítico ou de excesso neste mês.')
                else
                  for (final al in alerts)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        al.severity == HourglassPublicationAlertSeverity.urgent
                            ? Icons.error_outline
                            : al.severity ==
                                  HourglassPublicationAlertSeverity.attention
                            ? Icons.warning_amber_rounded
                            : Icons.info_outline,
                        color:
                            al.severity ==
                                HourglassPublicationAlertSeverity.urgent
                            ? const Color(0xFFDC2626)
                            : al.severity ==
                                  HourglassPublicationAlertSeverity.attention
                            ? const Color(0xFFD97706)
                            : const Color(0xFF0284C7),
                      ),
                      title: Text(
                        '[${al.category}] ${al.title}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(al.detail),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _kpiCard({
    required double width,
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
  }) {
    return SizedBox(
      width: width,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: color.withValues(alpha: 0.14),
                child: Icon(icon, color: color, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Colors.grey,
                      ),
                    ),
                    Text(
                      value,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildS28AndCategoriesView(
    HourglassWorkspace ws,
    HourglassPublicationsState state,
    String monthKey,
    bool isDark,
  ) {
    final s28 = state.buildS28Summary(monthKey);
    final sortedCats = List<HourglassPublicationCategory>.from(state.categories)
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    return ListView(
      key: const ValueKey('pub_s28_list'),
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Configuração & Emissão Retroativa do S-28 (Modelo JW Hub)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 170,
                      child: TextField(
                        controller: _languageCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Idioma no S-28',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    FilterChip(
                      selected: _includeThumbnailsInS28,
                      label: const Text('Incluir miniaturas no PDF S-28'),
                      onSelected: (v) =>
                          setState(() => _includeThumbnailsInS28 = v),
                    ),
                    FilledButton.icon(
                      icon: const Icon(Icons.picture_as_pdf, size: 17),
                      label: const Text('Gerar S-28 do Mês'),
                      onPressed: _busyAction
                          ? null
                          : () => _exportS28Pdf(ws, monthKey),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.fact_check, size: 17),
                      label: const Text('Gerar PDF Inventário'),
                      onPressed: _busyAction
                          ? null
                          : () => _exportInventoryPdf(ws, monthKey),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.photo_library_outlined, size: 17),
                      label: const Text('Gerenciar Miniaturas'),
                      onPressed: () => setState(() => _subView = 'thumbs'),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.restore, size: 17),
                      label: const Text('Restaurar Base Ticuna'),
                      onPressed: _busyAction ? null : _seedInitialDatabase,
                    ),
                  ],
                ),
                _buildJwHubLogoPickerTile(state, isDark),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Prévia S-28 — ${HourglassPublicationsState.formatMonthPt(monthKey)} | ${_languageCtrl.text.trim()} (Média de 6 contagens recentes)',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            'Relatórios recentes enviados: ${s28.recentSubmittedCount} de 6 · Toque em qualquer miniatura (todas categorias) para enviar/alterar a capa.',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Colors.grey,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final g in s28.groupedRows) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      g.category.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                  for (final row in g.rows)
                    () {
                      final tb = state.thumbnailBytesFor(row.item.id);
                      final okThumb = HourglassS28PdfService.isValidRasterImage(
                        tb,
                      );
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          vertical: 6,
                          horizontal: 8,
                        ),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: Theme.of(context).dividerColor
                                  .withValues(alpha: 0.4),
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            InkWell(
                              onTap: () => _uploadThumbnail(row.item),
                              borderRadius: BorderRadius.circular(4),
                              child: Tooltip(
                                message: okThumb
                                    ? 'Trocar miniatura (${row.item.code})'
                                    : 'Enviar miniatura (${row.item.code})',
                                child: Container(
                                  width: 32,
                                  height: 34,
                                  padding: const EdgeInsets.all(1.5),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF1F242D)
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: Theme.of(context).dividerColor
                                          .withValues(alpha: 0.6),
                                    ),
                                  ),
                                  child: _includeThumbnailsInS28
                                      ? (okThumb
                                            ? Image.memory(
                                                tb!,
                                                fit: BoxFit.contain,
                                              )
                                            : Image.asset(
                                                HourglassPublicationCovers
                                                    .defaultBookIconAssetPath,
                                                fit: BoxFit.contain,
                                                errorBuilder: (_, _, _) =>
                                                    const Icon(
                                                      Icons.menu_book_outlined,
                                                      size: 15,
                                                      color: Colors.grey,
                                                    ),
                                              ))
                                      : Icon(
                                          okThumb
                                              ? Icons.image
                                              : Icons.add_a_photo_outlined,
                                          size: 15,
                                          color: Colors.grey,
                                        ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 5,
                              child: Text(row.item.s28DisplayLabel),
                            ),
                            SizedBox(
                              width: 72,
                              child: Text(
                                '${row.closingStock}',
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 90,
                              child: Text(
                                row.monthsActiveIn6m > 0
                                    ? '${row.formattedAvg6m}/mês'
                                    : '—',
                                textAlign: TextAlign.right,
                              ),
                            ),
                          ],
                        ),
                      );
                    }(),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Categorias de Publicações (Futuras e Atuais)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14.5,
                        ),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.add, size: 17),
                      label: const Text('Nova Categoria'),
                      onPressed: () => _showCategoryDialog(state, null),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final c in sortedCats)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 14,
                      child: Text('${c.sortOrder}'),
                    ),
                    title: Text(c.name),
                    subtitle: Text(
                      '${state.items.where((i) => i.categoryId == c.id).length} publicação(ões)',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => _showCategoryDialog(state, c),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildThumbnailsManagerView(
    HourglassWorkspace ws,
    HourglassPublicationsState state,
    bool isDark,
  ) {
    final sortedCats = List<HourglassPublicationCategory>.from(state.categories)
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final catOrder = {for (final c in sortedCats) c.id: c.sortOrder};
    final manageableItems =
        state.items
            .where((i) => !i.isOutros || i.id == 'pub_bibles_outros')
            .toList()
          ..sort((a, b) {
            final co = (catOrder[a.categoryId] ?? 99).compareTo(
              catOrder[b.categoryId] ?? 99,
            );
            if (co != 0) return co;
            return a.sortOrder.compareTo(b.sortOrder);
          });

    final totalCount = manageableItems.length;
    final withThumbCount = manageableItems
        .where(
          (i) => HourglassS28PdfService.isValidRasterImage(
            state.thumbnailBytesFor(i.id),
          ),
        )
        .length;
    final missingCount = totalCount - withThumbCount;
    final progress = totalCount > 0 ? withThumbCount / totalCount : 0.0;
    final q = _searchCtrl.text.trim().toLowerCase();

    final filtered = manageableItems.where((i) {
      if (_categoryFilterId != null && i.categoryId != _categoryFilterId) {
        return false;
      }
      final hasThumb = HourglassS28PdfService.isValidRasterImage(
        state.thumbnailBytesFor(i.id),
      );
      if (_thumbsFilter == 'missing' && hasThumb) return false;
      if (_thumbsFilter == 'has' && !hasThumb) return false;
      if (q.isEmpty) return true;
      return i.code.toLowerCase().contains(q) ||
          i.orderCode.toLowerCase().contains(q) ||
          i.reportName.toLowerCase().contains(q) ||
          i.fullName.toLowerCase().contains(q);
    }).toList();

    return ListView(
      key: const ValueKey('pub_thumbs_list'),
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Central de Miniaturas & Capas',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$withThumbCount de $totalCount com capa própria · $missingCount usando ícone padrão',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: isDark
                                ? const Color(0xFF94A3B8)
                                : AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        FilledButton.tonalIcon(
                          icon: const Icon(Icons.auto_awesome, size: 17),
                          label: const Text('Aplicar Capas Padrão'),
                          onPressed: _busyAction ? null : _applyBuiltInCovers,
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.add, size: 17),
                          label: const Text('Nova Publicação'),
                          onPressed: () =>
                              _showCreateOrEditItemDialog(state, null),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: progress, minHeight: 7),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Atualize qualquer capa, envie as imagens que estão faltando (PNG/JPG/WebP) ou cadastre novos folhetos com capa no tamanho padrão dos relatórios.',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                _buildJwHubLogoPickerTile(state, isDark),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _searchCtrl,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Filtrar publicação ou código (lffi, T-sfr, wp21.2)...',
            prefixIcon: const Icon(Icons.search, size: 19),
            isDense: true,
            suffixIcon: _searchCtrl.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () => setState(() => _searchCtrl.clear()),
                  )
                : null,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ChoiceChip(
                label: Text('Todas ($totalCount)'),
                selected: _thumbsFilter == 'all',
                onSelected: (_) => setState(() => _thumbsFilter = 'all'),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                label: Text('Faltando ($missingCount)'),
                selected: _thumbsFilter == 'missing',
                onSelected: (_) => setState(() => _thumbsFilter = 'missing'),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                label: Text('Com miniatura ($withThumbCount)'),
                selected: _thumbsFilter == 'has',
                onSelected: (_) => setState(() => _thumbsFilter = 'has'),
              ),
              for (final cat in sortedCats) ...[
                const SizedBox(width: 6),
                ChoiceChip(
                  label: Text(cat.name),
                  selected: _categoryFilterId == cat.id,
                  onSelected: (sel) =>
                      setState(() => _categoryFilterId = sel ? cat.id : null),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (filtered.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Center(
                child: Text('Nenhuma publicação corresponde ao filtro atual.'),
              ),
            ),
          )
        else
          for (final item in filtered)
            _buildThumbnailManageCard(state, item, isDark),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Banco de Capas Prontas (Folhetos & Pendentes)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Capas já incluídas no app (como T-pry pendente e outros folhetos Ticuna). Cadastre o item no inventário com a capa vinculada ou vincule a uma publicação existente.',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 10),
                for (final spec in HourglassPublicationCovers.specs)
                  _buildBuiltInCoverCatalogTile(state, spec, isDark),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildThumbnailManageCard(
    HourglassPublicationsState state,
    HourglassPublicationItem item,
    bool isDark,
  ) {
    final thumbBytes = state.thumbnailBytesFor(item.id);
    final hasThumb = HourglassS28PdfService.isValidRasterImage(thumbBytes);
    final catName = state.categoriesById[item.categoryId]?.name ?? 'Geral';
    final builtInMatch = HourglassPublicationCovers.matchSpecForItem(item);
    final statusColor = hasThumb
        ? const Color(0xFF16A34A)
        : const Color(0xFFD97706);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            InkWell(
              onTap: () => hasThumb
                  ? _showThumbnailPreviewDialog(item, thumbBytes!)
                  : _uploadThumbnail(item),
              borderRadius: BorderRadius.circular(6),
              child: Container(
                width: 56,
                height: 56,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF2B313C)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: statusColor.withValues(alpha: 0.5)),
                ),
                child: hasThumb
                    ? Image.memory(thumbBytes!, fit: BoxFit.contain)
                    : Image.asset(
                        HourglassPublicationCovers.defaultBookIconAssetPath,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => Icon(
                          Icons.add_photo_alternate_outlined,
                          color: statusColor,
                          size: 24,
                        ),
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
                        item.orderCodeWithLanguage,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13.5,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          hasThumb ? 'Com capa' : 'Ícone padrão',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: statusColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${item.displayTitle} · $catName',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      FilledButton.tonalIcon(
                        icon: Icon(
                          hasThumb
                              ? Icons.edit_outlined
                              : Icons.upload_outlined,
                          size: 14,
                        ),
                        label: Text(
                          hasThumb ? 'Atualizar' : 'Inserir Imagem',
                          style: const TextStyle(fontSize: 12),
                        ),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => _uploadThumbnail(item),
                      ),
                      if (!hasThumb && builtInMatch != null)
                        OutlinedButton.icon(
                          icon: const Icon(Icons.auto_awesome, size: 14),
                          label: const Text(
                            'Usar Capa Ticuna',
                            style: TextStyle(fontSize: 12),
                          ),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () =>
                              _applyBuiltInSpecToItem(builtInMatch, item),
                        ),
                      if (hasThumb)
                        TextButton.icon(
                          icon: const Icon(Icons.delete_outline, size: 14),
                          label: const Text(
                            'Remover',
                            style: TextStyle(fontSize: 12),
                          ),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () => _removeThumbnail(item),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBuiltInCoverCatalogTile(
    HourglassPublicationsState state,
    HourglassBuiltInCoverSpec spec,
    bool isDark,
  ) {
    final matchingItem = state.items
        .where(
          (i) =>
              i.id == spec.defaultPubId ||
              i.code.toLowerCase() == spec.code.toLowerCase() ||
              i.orderCode.toLowerCase() == spec.orderCode.toLowerCase(),
        )
        .cast<HourglassPublicationItem?>()
        .firstWhere((e) => e != null, orElse: () => null);
    final isLinked =
        matchingItem != null &&
        HourglassS28PdfService.isValidRasterImage(
          state.thumbnailBytesFor(matchingItem.id),
        );

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F242D) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: Theme.of(context).dividerColor.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 46,
            height: 48,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF2B313C) : Colors.white,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Image.asset(
              spec.assetPath,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.image_not_supported_outlined, size: 32),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${spec.orderCode}${spec.bibleRef.isNotEmpty ? ' · ${spec.bibleRef}' : ''}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12.5,
                  ),
                ),
                Text(
                  spec.fullName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (matchingItem == null)
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.add, size: 14),
                        label: const Text(
                          'Cadastrar c/ Capa',
                          style: TextStyle(fontSize: 11.5),
                        ),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => _showCreateOrEditItemDialog(
                          state,
                          null,
                          preset: spec,
                        ),
                      )
                    else
                      OutlinedButton.icon(
                        icon: Icon(
                          isLinked ? Icons.check : Icons.link,
                          size: 14,
                        ),
                        label: Text(
                          isLinked ? 'Reaplicar Capa' : 'Aplicar Capa',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () =>
                            _applyBuiltInSpecToItem(spec, matchingItem),
                      ),
                    TextButton.icon(
                      icon: const Icon(Icons.swap_horiz, size: 14),
                      label: const Text(
                        'Vincular a outro item',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () =>
                          _showAssignCoverToItemDialog(state, spec),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _applyBuiltInCovers() async {
    setState(() => _busyAction = true);
    try {
      final applied = await ref
          .read(hourglassRepositoryProvider)
          .applyBuiltInDefaultCovers(overwriteExisting: false);
      _showSnack(
        applied > 0
            ? '$applied miniatura(s) padrão aplicada(s) sem alterar suas capas personalizadas!'
            : 'Todas as publicações correspondentes já estão com miniatura.',
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao aplicar capas padrão', e, st);
      _showSnack('Erro ao aplicar capas padrão: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _applyBuiltInSpecToItem(
    HourglassBuiltInCoverSpec spec,
    HourglassPublicationItem item,
  ) async {
    final b64 = await HourglassPublicationCovers.loadBase64(spec.assetPath);
    if (b64 == null) {
      _showSnack('Capa não pôde ser carregada dos assets.', isError: true);
      return;
    }
    await ref
        .read(hourglassRepositoryProvider)
        .updatePublicationThumbnail(publicationId: item.id, base64Data: b64);
    _showSnack('Capa de "${spec.code}" aplicada em "${item.code}"!');
  }

  Future<void> _showAssignCoverToItemDialog(
    HourglassPublicationsState state,
    HourglassBuiltInCoverSpec spec,
  ) async {
    final targets = state.items.where((i) => !i.isOutros).toList()
      ..sort((a, b) => a.code.compareTo(b.code));
    final picked = await showDialog<HourglassPublicationItem>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text('Vincular capa "${spec.orderCode}"'),
        content: SizedBox(
          width: 420,
          height: 360,
          child: ListView.builder(
            itemCount: targets.length,
            itemBuilder: (_, idx) {
              final it = targets[idx];
              return ListTile(
                dense: true,
                title: Text(it.orderCodeWithLanguage),
                subtitle: Text(
                  it.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(dCtx, it),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
    if (picked != null) {
      await _applyBuiltInSpecToItem(spec, picked);
    }
  }

  Future<void> _showThumbnailPreviewDialog(
    HourglassPublicationItem item,
    Uint8List bytes,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text(item.orderCodeWithLanguage),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(
                bytes,
                width: 180,
                height: 220,
                fit: BoxFit.contain,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              item.displayTitle,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dCtx);
              _removeThumbnail(item);
            },
            child: const Text('Remover'),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.edit_outlined, size: 16),
            label: const Text('Trocar Imagem'),
            onPressed: () {
              Navigator.pop(dCtx);
              _uploadThumbnail(item);
            },
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  Future<void> _showEditMonthlyLineDialog(
    HourglassPublicationsState state,
    HourglassPublicationItemAnalysis a,
    String monthKey,
  ) async {
    final stockCtrl = TextEditingController(text: '${a.closingStock}');
    final recCtrl = TextEditingController(text: '${a.receivedInMonth}');
    final adjCtrl = TextEditingController(
      text: a.recountAdjustment != 0 ? '${a.recountAdjustment}' : '',
    );
    var zeroOutMode =
        state
            .monthReportFor(monthKey)
            ?.linesByPubId[a.item.id]
            ?.outgoingOverride ==
        0;

    try {
      final result = await showDialog<String>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) {
            final nextClose = int.tryParse(stockCtrl.text.trim()) ?? 0;
            final nextRec = int.tryParse(recCtrl.text.trim()) ?? 0;
            final nextAdj = int.tryParse(adjCtrl.text.trim()) ?? 0;
            final previewOut = zeroOutMode
                ? 0
                : math.max(0, a.openingStock + nextRec + nextAdj - nextClose);
            return AlertDialog(
              title: Text(a.item.orderCodeWithLanguage),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a.item.displayTitle,
                      style: Theme.of(dCtx).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Saldo anterior: ${a.openingStock} un. (${HourglassPublicationsState.formatMonthPt(monthKey)})',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: stockCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setDState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Total / Estoque Atual',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: recCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setDState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Chegaram no Mês',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: adjCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        signed: true,
                      ),
                      onChanged: (_) => setDState(() {}),
                      decoration: const InputDecoration(
                        labelText:
                            'Ajuste manual de inventário (opcional, ex.: +50)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Chegada forma o estoque inicial (saída = 0)',
                        style: TextStyle(fontSize: 12.5),
                      ),
                      value: zeroOutMode,
                      onChanged: (v) => setDState(() => zeroOutMode = v),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Saída calculada no mês: $previewOut un.',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF16A34A),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.redAccent,
                  ),
                  onPressed: () => Navigator.pop(dCtx, 'remove'),
                  child: const Text('Remover do Mês'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dCtx, 'cancel'),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dCtx, 'save'),
                  child: const Text('Salvar'),
                ),
              ],
            );
          },
        ),
      );
      if (result == null || result == 'cancel') return;

      final months = List<HourglassPublicationMonthReport>.from(state.months);
      final idx = months.indexWhere((m) => m.month == monthKey);
      if (idx < 0) return;
      final rep = months[idx];
      final nextLines = Map<String, HourglassPublicationMonthlyLine>.from(
        rep.linesByPubId,
      );
      if (result == 'remove') {
        nextLines.remove(a.item.id);
      } else {
        final closeVal = math.max(0, int.tryParse(stockCtrl.text.trim()) ?? 0);
        final recVal = math.max(0, int.tryParse(recCtrl.text.trim()) ?? 0);
        final adjVal = int.tryParse(adjCtrl.text.trim());
        nextLines[a.item.id] = HourglassPublicationMonthlyLine(
          publicationId: a.item.id,
          closingStock: closeVal,
          received: recVal,
          recountAdjustment: adjVal != null && adjVal != 0 ? adjVal : null,
          outgoingOverride: zeroOutMode ? 0 : null,
          isSimulated: false,
        );
      }
      months[idx] = rep.copyWith(
        isCounted: true,
        isSimulated: false,
        linesByPubId: nextLines,
      );
      await ref
          .read(hourglassRepositoryProvider)
          .savePublicationsState(state.copyWith(months: months));
    } catch (e, st) {
      AppLogger.warning('Falha ao atualizar linha mensal de publicação', e, st);
      _showSnack('Erro ao salvar linha do mês: $e', isError: true);
    } finally {
      stockCtrl.dispose();
      recCtrl.dispose();
      adjCtrl.dispose();
    }
  }

  Future<void> _showBatchMonthEntryDialog(
    HourglassPublicationsState state,
    String monthKey,
  ) async {
    final sortedItems = List<HourglassPublicationItem>.from(state.items)
      ..sort((a, b) {
        final ca = state.categoriesById[a.categoryId]?.sortOrder ?? 999;
        final cb = state.categoriesById[b.categoryId]?.sortOrder ?? 999;
        if (ca != cb) return ca.compareTo(cb);
        return a.sortOrder.compareTo(b.sortOrder);
      });
    final curRep = state.monthReportFor(monthKey);
    final stockCtrls = <String, TextEditingController>{};
    final recCtrls = <String, TextEditingController>{};
    final included = <String>{};

    for (final item in sortedItems) {
      final line = curRep?.linesByPubId[item.id];
      if (line != null) {
        included.add(item.id);
        stockCtrls[item.id] = TextEditingController(
          text: '${line.closingStock}',
        );
        recCtrls[item.id] = TextEditingController(
          text: line.received > 0 ? '${line.received}' : '',
        );
      } else {
        stockCtrls[item.id] = TextEditingController(text: '0');
        recCtrls[item.id] = TextEditingController(text: '');
      }
    }

    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              'Lançamento do Mês — ${HourglassPublicationsState.formatMonthPt(monthKey)}',
            ),
            content: SizedBox(
              width: 560,
              height: 480,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Informe o Total em estoque e quantas Chegaram no mês. Itens desmarcados saem da contagem deste mês.',
                    style: Theme.of(dCtx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.separated(
                      itemCount: sortedItems.length,
                      separatorBuilder: (_, _) => const Divider(height: 8),
                      itemBuilder: (_, idx) {
                        final it = sortedItems[idx];
                        final checked = included.contains(it.id);
                        final titleLabel = it.isOutros
                            ? '${state.categoriesById[it.categoryId]?.name ?? ''} · Outros'
                            : it.s28DisplayLabel;
                        return LayoutBuilder(
                          builder: (_, box) {
                            final narrow = box.maxWidth < 430;
                            final totalField = TextField(
                              controller: stockCtrls[it.id],
                              enabled: checked,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Total',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            );
                            final recField = TextField(
                              controller: recCtrls[it.id],
                              enabled: checked,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Chegou',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            );
                            final checkBox = Checkbox(
                              value: checked,
                              onChanged: (v) => setDState(() {
                                if (v == true) {
                                  included.add(it.id);
                                } else {
                                  included.remove(it.id);
                                }
                              }),
                            );
                            if (narrow) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      checkBox,
                                      Expanded(
                                        child: Text(
                                          titleLabel,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      left: 36,
                                      bottom: 4,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(child: totalField),
                                        const SizedBox(width: 8),
                                        Expanded(child: recField),
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            }
                            return Row(
                              children: [
                                checkBox,
                                Expanded(
                                  flex: 3,
                                  child: Text(
                                    titleLabel,
                                    style: const TextStyle(fontSize: 12.5),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                SizedBox(width: 82, child: totalField),
                                const SizedBox(width: 6),
                                SizedBox(width: 82, child: recField),
                              ],
                            );
                          },
                        );
                      },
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
                child: const Text('Salvar Contagem'),
              ),
            ],
          ),
        ),
      );
      if (saved != true) return;

      final nextLines = <String, HourglassPublicationMonthlyLine>{};
      for (final id in included) {
        final prev = curRep?.linesByPubId[id];
        final closeVal = math.max(
          0,
          int.tryParse(stockCtrls[id]!.text.trim()) ?? 0,
        );
        final recVal = math.max(
          0,
          int.tryParse(recCtrls[id]!.text.trim()) ?? 0,
        );
        final unchanged =
            prev != null &&
            closeVal == prev.closingStock &&
            recVal == prev.received;
        nextLines[id] = unchanged
            ? prev
            : HourglassPublicationMonthlyLine(
                publicationId: id,
                closingStock: closeVal,
                received: recVal,
                openingStock: prev?.openingStock,
                recountAdjustment: prev?.recountAdjustment,
                note: prev?.note,
                isSimulated: false,
              );
      }

      final months = List<HourglassPublicationMonthReport>.from(state.months);
      final idx = months.indexWhere((m) => m.month == monthKey);
      final updated = HourglassPublicationMonthReport(
        month: monthKey,
        isCounted: true,
        isSimulated: false,
        studyWatchtowerRequested:
            int.tryParse(_studyWtCtrl.text.trim()) ??
            curRep?.studyWatchtowerRequested ??
            0,
        workbookRequested:
            int.tryParse(_workbookCtrl.text.trim()) ??
            curRep?.workbookRequested ??
            0,
        notes: curRep?.notes,
        linesByPubId: nextLines,
      );
      if (idx >= 0) {
        months[idx] = updated;
      } else {
        months.add(updated);
      }
      await ref
          .read(hourglassRepositoryProvider)
          .savePublicationsState(state.copyWith(months: months));
      _showSnack(
        'Contagem de ${HourglassPublicationsState.formatMonthPt(monthKey)} salva!',
      );
    } catch (e, st) {
      AppLogger.warning('Falha no lançamento em lote do mês', e, st);
      _showSnack('Erro ao salvar lote mensal: $e', isError: true);
    } finally {
      for (final c in stockCtrls.values) {
        c.dispose();
      }
      for (final c in recCtrls.values) {
        c.dispose();
      }
    }
  }

  Future<void> _showCreateMonthDialog(
    HourglassPublicationsState state,
    String baseMonthKey,
  ) async {
    final suggested = HourglassPublicationsState.nextMonthKey(baseMonthKey);
    final monthCtrl = TextEditingController(text: suggested);
    var copyFromPrevious = true;

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: const Text('Abrir Novo Mês de Inventário'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: monthCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Competência (AAAA-MM)',
                    hintText: '2026-12',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Copiar lista e saldos iniciais de $baseMonthKey',
                  ),
                  value: copyFromPrevious,
                  onChanged: (v) => setDState(() => copyFromPrevious = v),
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
                child: const Text('Criar Mês'),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;
      final newMk = monthCtrl.text.trim();
      if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(newMk)) {
        _showSnack(
          'Informe o mês no formato AAAA-MM (ex.: 2026-12).',
          isError: true,
        );
        return;
      }
      if (state.monthReportFor(newMk) != null) {
        setState(() {
          _selectedMonthKey = newMk;
          _syncedOrderMonth = null;
        });
        _showSnack('Mês $newMk já existe e foi selecionado.');
        return;
      }

      final baseRep = state.monthReportFor(baseMonthKey);
      final newLines = <String, HourglassPublicationMonthlyLine>{};
      if (copyFromPrevious && baseRep != null) {
        baseRep.linesByPubId.forEach((pubId, prevLine) {
          newLines[pubId] = HourglassPublicationMonthlyLine(
            publicationId: pubId,
            closingStock: prevLine.closingStock,
            received: 0,
            isSimulated: false,
          );
        });
      }

      final nextMonths = [
        ...state.months,
        HourglassPublicationMonthReport(
          month: newMk,
          isCounted: true,
          isSimulated: false,
          linesByPubId: newLines,
        ),
      ];
      await ref
          .read(hourglassRepositoryProvider)
          .savePublicationsState(state.copyWith(months: nextMonths));
      setState(() {
        _selectedMonthKey = newMk;
        _syncedOrderMonth = null;
      });
      _showSnack(
        'Mês ${HourglassPublicationsState.formatMonthPt(newMk)} criado com sucesso!',
      );
    } catch (e, st) {
      AppLogger.warning('Falha ao criar novo mês de publicações', e, st);
      _showSnack('Erro ao criar mês: $e', isError: true);
    } finally {
      monthCtrl.dispose();
    }
  }

  Future<void> _showCreateOrEditItemDialog(
    HourglassPublicationsState state,
    HourglassPublicationItem? existing, {
    HourglassBuiltInCoverSpec? preset,
  }) async {
    final cats = state.categories.isNotEmpty
        ? (List<HourglassPublicationCategory>.from(state.categories)
            ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)))
        : const [
            HourglassPublicationCategory(
              id: 'brochures',
              name: 'Brochuras e livretos',
              sortOrder: 1,
            ),
          ];
    final codeCtrl = TextEditingController(
      text: existing?.code ?? preset?.code ?? '',
    );
    final orderCodeCtrl = TextEditingController(
      text: existing?.orderCode ?? preset?.orderCode ?? '',
    );
    final langCtrl = TextEditingController(
      text: existing?.language ?? preset?.language ?? _languageCtrl.text.trim(),
    );
    final repNameCtrl = TextEditingController(
      text: existing?.reportName ?? preset?.reportName ?? '',
    );
    final fullNameCtrl = TextEditingController(
      text: existing?.fullName ?? preset?.fullName ?? '',
    );
    var catId = existing?.categoryId.isNotEmpty == true
        ? existing!.categoryId
        : (preset != null && cats.any((c) => c.id == preset.categoryId)
              ? preset.categoryId
              : cats.first.id);
    var isOutros = existing?.isOutros ?? false;
    var includeS28 = existing?.includeInS28 ?? true;
    final initStockCtrl = TextEditingController(text: '0');
    String? pendingCustomThumbB64;

    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDState) => AlertDialog(
            title: Text(
              existing == null ? 'Nova Publicação' : 'Editar ${existing.code}',
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: cats.any((c) => c.id == catId)
                          ? catId
                          : cats.first.id,
                      decoration: const InputDecoration(
                        labelText: 'Categoria',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        for (final c in cats)
                          DropdownMenuItem(value: c.id, child: Text(c.name)),
                      ],
                      onChanged: (v) {
                        if (v != null) setDState(() => catId = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: codeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Código curto (ex.: T-pry)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: orderCodeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Código pedido (ex.: T-pry-TCN)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: langCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Idioma',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: repNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nome curto S-28 (ex.: (T-pry) Oração)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: fullNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Título / Tema da edição (ex.: A Sentinela 2026 Nº 1 — Um futuro melhor)',
                        hintText: 'Deixe livre para exibir ano, número e o tema da revista',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (existing == null) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: initStockCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText:
                              'Estoque inicial em ${_activeMonthKey(state)}',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Agrupamento "Outros"'),
                      value: isOutros,
                      onChanged: (v) => setDState(() {
                        isOutros = v;
                      }),
                    ),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Incluir no Relatório S-28'),
                      value: includeS28,
                      onChanged: (v) => setDState(() => includeS28 = v),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(
                              Icons.photo_library_outlined,
                              size: 16,
                            ),
                            label: Text(
                              pendingCustomThumbB64 != null
                                  ? 'Capa selecionada'
                                  : (preset != null
                                        ? 'Usando capa ${preset.code} (Trocar...)'
                                        : 'Selecionar imagem da capa'),
                            ),
                            onPressed: () async {
                              final picked = await pickLibraryFile(
                                dialogTitle: 'Selecionar capa da publicação',
                                allowedExtensions: const [
                                  'png',
                                  'jpg',
                                  'jpeg',
                                  'webp',
                                ],
                              );
                              if (picked == null) return;
                              final compressed =
                                  await _compressPublicationThumbnail(
                                    picked.bytes,
                                  );
                              if (compressed != null) {
                                setDState(
                                  () => pendingCustomThumbB64 = compressed,
                                );
                              }
                            },
                          ),
                        ),
                      ],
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
                child: const Text('Salvar Publicação'),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;

      final code = codeCtrl.text.trim();
      final repName = repNameCtrl.text.trim().isNotEmpty
          ? repNameCtrl.text.trim()
          : (code.isNotEmpty
                ? '($code) ${fullNameCtrl.text.trim()}'
                : 'Novo Item');
      final fullName = fullNameCtrl.text.trim().isNotEmpty
          ? fullNameCtrl.text.trim()
          : repName;
      final id =
          existing?.id ??
          'pub_${DateTime.now().millisecondsSinceEpoch}_${code.replaceAll(RegExp(r'[^A-Za-z0-9]'), '')}';

      final item = HourglassPublicationItem(
        id: id,
        code: code.isNotEmpty ? code : id,
        orderCode: orderCodeCtrl.text.trim(),
        language: langCtrl.text.trim(),
        reportName: repName,
        fullName: fullName,
        categoryId: catId,
        isOutros: isOutros,
        includeInS28: includeS28,
        active: existing?.active ?? true,
        sortOrder: existing?.sortOrder ?? (state.items.length + 1),
        notes: existing?.notes,
      );

      final nextItems = List<HourglassPublicationItem>.from(state.items);
      final idx = nextItems.indexWhere((i) => i.id == id);
      if (idx >= 0) {
        nextItems[idx] = item;
      } else {
        nextItems.add(item);
      }

      var nextMonths = List<HourglassPublicationMonthReport>.from(state.months);
      if (existing == null) {
        final mk = _activeMonthKey(state);
        final initQty = math.max(
          0,
          int.tryParse(initStockCtrl.text.trim()) ?? 0,
        );
        final mIdx = nextMonths.indexWhere((m) => m.month == mk);
        final line = HourglassPublicationMonthlyLine(
          publicationId: id,
          openingStock: 0,
          received: initQty,
          closingStock: initQty,
          outgoingOverride: 0,
          isSimulated: false,
        );
        if (mIdx >= 0) {
          final rep = nextMonths[mIdx];
          final lines = Map<String, HourglassPublicationMonthlyLine>.from(
            rep.linesByPubId,
          )..[id] = line;
          nextMonths[mIdx] = rep.copyWith(linesByPubId: lines);
        } else {
          nextMonths.add(
            HourglassPublicationMonthReport(
              month: mk,
              isCounted: true,
              linesByPubId: {id: line},
            ),
          );
        }
      }

      final repo = ref.read(hourglassRepositoryProvider);
      await repo.savePublicationsState(
        state.copyWith(categories: cats, items: nextItems, months: nextMonths),
      );
      if (pendingCustomThumbB64 != null) {
        await repo.updatePublicationThumbnail(
          publicationId: id,
          base64Data: pendingCustomThumbB64,
        );
      } else if (preset != null) {
        final presetB64 = await HourglassPublicationCovers.loadBase64(
          preset.assetPath,
        );
        if (presetB64 != null) {
          await repo.updatePublicationThumbnail(
            publicationId: id,
            base64Data: presetB64,
          );
        }
      } else if (!state.thumbnailsBase64.containsKey(id)) {
        final autoSpec = HourglassPublicationCovers.matchSpecForItem(item);
        if (autoSpec != null) {
          final autoB64 = await HourglassPublicationCovers.loadBase64(
            autoSpec.assetPath,
          );
          if (autoB64 != null) {
            await repo.updatePublicationThumbnail(
              publicationId: id,
              base64Data: autoB64,
            );
          }
        }
      }
      _showSnack('Publicação "${item.code}" salva!');
    } catch (e, st) {
      AppLogger.warning('Falha ao salvar publicação', e, st);
      _showSnack('Erro ao salvar publicação: $e', isError: true);
    } finally {
      codeCtrl.dispose();
      orderCodeCtrl.dispose();
      langCtrl.dispose();
      repNameCtrl.dispose();
      fullNameCtrl.dispose();
      initStockCtrl.dispose();
    }
  }

  Future<void> _showCategoryDialog(
    HourglassPublicationsState state,
    HourglassPublicationCategory? existing,
  ) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final orderCtrl = TextEditingController(
      text: '${existing?.sortOrder ?? (state.categories.length + 1)}',
    );
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: Text(existing == null ? 'Nova Categoria' : 'Editar Categoria'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nome da Categoria (ex.: Vídeos & Cartazes)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: orderCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Ordem no S-28 / Inventário',
                  border: OutlineInputBorder(),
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
              child: const Text('Salvar Categoria'),
            ),
          ],
        ),
      );
      if (ok != true || nameCtrl.text.trim().isEmpty) return;

      final cat = HourglassPublicationCategory(
        id: existing?.id ?? 'cat_${DateTime.now().millisecondsSinceEpoch}',
        name: nameCtrl.text.trim(),
        sortOrder: int.tryParse(orderCtrl.text.trim()) ?? 99,
      );
      final nextCats = List<HourglassPublicationCategory>.from(
        state.categories,
      );
      final idx = nextCats.indexWhere((c) => c.id == cat.id);
      if (idx >= 0) {
        nextCats[idx] = cat;
      } else {
        nextCats.add(cat);
      }
      await ref
          .read(hourglassRepositoryProvider)
          .savePublicationsState(state.copyWith(categories: nextCats));
    } catch (e, st) {
      AppLogger.warning('Falha ao salvar categoria de publicações', e, st);
      _showSnack('Erro ao salvar categoria: $e', isError: true);
    } finally {
      nameCtrl.dispose();
      orderCtrl.dispose();
    }
  }
}
