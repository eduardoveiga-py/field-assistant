import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/app_logger.dart';
import '../../core/web_page_flush.dart';
import '../../database/app_database.dart';
import '../../finance/finance_attachment_store.dart';
import '../../knowledge/note_cover_config.dart';
import '../../official_docs/official_doc_fonts.dart';
import '../../official_docs/official_doc_models.dart';
import '../../references/app_reference.dart';
import '../../reports/binary_file_saver.dart';
import '../../ui/providers.dart';
import '../../ui/widgets/app_reference_viewer.dart';
import '../../ui/widgets/bible_verse_popup_dialog.dart';
import '../../ui/widgets/knowledge/knowledge_ui_components.dart';
import '../../ui/widgets/knowledge/note_cover_picker_dialog.dart';
import '../../ui/widgets/knowledge/rich_block_markdown_view.dart';
import '../../ui/widgets/knowledge/second_brain_rich_editor.dart';
import '../../ui/widgets/managed_text_controllers.dart';
import '../../ui/widgets/rich_formatted_editing_controller.dart';
import '../../ui/widgets/rich_markdown_toolbar.dart';
import '../models/ticuna_models.dart';
import '../models/translation_models.dart';
import '../services/translation_assistant_service.dart';
import '../services/translation_pdf_service.dart';
import '../ticuna_providers.dart';
import '../ticuna_unicode_helper.dart';
import 'ticuna_diacritics_bar.dart';

/// Aba 3 do módulo Idiomas: Bancada Inteligente de Tradução Interlinear (estilo MEPS).
/// Permite colar textos em Português, segmentar automaticamente, traduzir logo abaixo
/// com o teclado especial Ticuna, consultar glossário/dicionário + Memória de Tradução
/// (fuzzy matching), verificar consistência/diacríticos (QA) e exportar PDF/Texto.
class TranslationWorkbenchTab extends ConsumerStatefulWidget {
  final AppLanguageEntry activeLang;
  final List<String> activeDiacritics;
  final List<TicunaWord> words;
  final List<TicunaPhrase> phrases;
  final String externalSearchQuery;

  const TranslationWorkbenchTab({
    super.key,
    required this.activeLang,
    required this.activeDiacritics,
    required this.words,
    required this.phrases,
    this.externalSearchQuery = '',
  });

  @override
  ConsumerState<TranslationWorkbenchTab> createState() =>
      TranslationWorkbenchTabState();
}

class TranslationWorkbenchTabState
    extends ConsumerState<TranslationWorkbenchTab> {
  TranslationDocument? _activeDoc;
  bool _loadingDoc = false;
  bool _saving = false;
  bool _showKeyboard = false; // Inicia minimizado por padrão
  bool _sideBySideView = false;
  bool _metadataExpanded = false;
  String _segmentFilter = 'all'; // 'all', 'pending', 'unreviewed'
  String? _focusedSegmentId;
  String _listTypeFilter = 'all';
  String? _listTagFilter;
  String? _listRefFilter;
  final TextEditingController _listSearchCtrl = TextEditingController();
  Timer? _autoSaveTimer;

  final Map<String, RichFormattedEditingController> _targetCtrls = {};
  final Map<String, FocusNode> _targetFocusNodes = {};
  final ScrollController _editorScrollCtrl = ScrollController();

  WebPageFlushUnregister? _unregisterWebFlush;

  @override
  void initState() {
    super.initState();
    _unregisterWebFlush = registerWebPageFlushCallback(() {
      if (_autoSaveTimer?.isActive == true && _activeDoc != null) {
        _autoSaveTimer?.cancel();
        _autoSaveTimer = null;
        unawaited(
          ref.read(translationRepositoryProvider).saveDocument(_activeDoc!),
        );
      }
    });
  }

  @override
  void dispose() {
    _unregisterWebFlush?.call();
    if (_autoSaveTimer?.isActive == true && _activeDoc != null) {
      _autoSaveTimer?.cancel();
      unawaited(
        ref.read(translationRepositoryProvider).saveDocument(_activeDoc!),
      );
    } else {
      _autoSaveTimer?.cancel();
    }
    _listSearchCtrl.dispose();
    for (final c in _targetCtrls.values) {
      c.dispose();
    }
    for (final f in _targetFocusNodes.values) {
      f.dispose();
    }
    _editorScrollCtrl.dispose();
    super.dispose();
  }

  /// Acionado pelo FAB da `TicunaScreen` quando a aba Traduções está ativa.
  Future<void> openNewTranslationFlow() => _showNewTranslationDialog();

  RichFormattedEditingController _controllerFor(TranslationSegment seg) {
    return _targetCtrls.putIfAbsent(seg.id, () {
      final ctrl = RichFormattedEditingController.fromMarkup(
        seg.translatedText,
      );
      ctrl.setSpellCheckEnabled(widget.activeLang.id != 'tca');
      ctrl.addListener(
        () => _onSegmentTranslationTyped(
          seg.id,
          RichFormattedEditingController.readMarkup(ctrl),
        ),
      );
      return ctrl;
    });
  }

  void _replaceSegmentCtrlContent(String segId, String rawMarkup) {
    final old = _targetCtrls.remove(segId);
    final fresh = RichFormattedEditingController.fromMarkup(rawMarkup);
    fresh.setSpellCheckEnabled(widget.activeLang.id != 'tca');
    fresh.selection = TextSelection.collapsed(offset: fresh.text.length);
    fresh.addListener(
      () => _onSegmentTranslationTyped(
        segId,
        RichFormattedEditingController.readMarkup(fresh),
      ),
    );
    _targetCtrls[segId] = fresh;
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    _onSegmentTranslationTyped(segId, rawMarkup);
  }

  FocusNode _focusNodeFor(TranslationSegment seg) {
    return _targetFocusNodes.putIfAbsent(seg.id, () {
      final node = FocusNode();
      node.addListener(() {
        if (node.hasFocus && mounted) {
          setState(() => _focusedSegmentId = seg.id);
        }
      });
      return node;
    });
  }

  void _disposeUnusedControllers(TranslationDocument doc) {
    final activeIds = {for (final s in doc.segments) s.id};
    final toRemove = _targetCtrls.keys
        .where((id) => !activeIds.contains(id))
        .toList();
    for (final id in toRemove) {
      _targetCtrls.remove(id)?.dispose();
      _targetFocusNodes.remove(id)?.dispose();
    }
  }

  void _clearEditorControllers() {
    for (final c in _targetCtrls.values) {
      c.dispose();
    }
    _targetCtrls.clear();
    for (final f in _targetFocusNodes.values) {
      f.dispose();
    }
    _targetFocusNodes.clear();
    _focusedSegmentId = null;
  }

  void _onSegmentTranslationTyped(String segId, String newValue) {
    final doc = _activeDoc;
    if (doc == null) return;
    final idx = doc.segments.indexWhere((s) => s.id == segId);
    if (idx < 0) return;
    if (doc.segments[idx].translatedText == newValue) return;

    final updatedSeg = doc.segments[idx].copyWith(translatedText: newValue);
    final nextSegments = List<TranslationSegment>.from(doc.segments);
    nextSegments[idx] = updatedSeg;
    setState(() {
      _activeDoc = doc.copyWith(segments: nextSegments);
    });
    _scheduleAutoSave();
  }

  void _scheduleAutoSave() {
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted && _activeDoc != null) {
        unawaited(_persistActiveDoc(silent: true));
      }
    });
  }

  Future<void> _persistActiveDoc({bool silent = false}) async {
    final doc = _activeDoc;
    if (doc == null) return;
    _autoSaveTimer?.cancel();
    if (mounted) setState(() => _saving = true);
    try {
      final saved = await ref
          .read(translationRepositoryProvider)
          .saveDocument(doc);
      if (mounted) {
        setState(() {
          _activeDoc = saved;
          _saving = false;
        });
        if (!silent) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Tradução salva na Memória de Tradução!'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao salvar tradução', e, st);
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao salvar tradução: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _openDocument(String id) async {
    setState(() => _loadingDoc = true);
    try {
      final loaded = await ref
          .read(translationRepositoryProvider)
          .loadDocument(id);
      if (!mounted) return;
      _clearEditorControllers();
      setState(() {
        _activeDoc = loaded;
        _sideBySideView = loaded?.isParallelView ?? false;
        _focusedSegmentId = loaded != null && loaded.segments.isNotEmpty
            ? loaded.segments.first.id
            : null;
        _loadingDoc = false;
      });
    } catch (e, st) {
      AppLogger.warning('Falha ao abrir tradução ($id)', e, st);
      if (mounted) {
        setState(() => _loadingDoc = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao abrir documento: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _closeDocument() async {
    await _persistActiveDoc(silent: true);
    if (!mounted) return;
    _clearEditorControllers();
    setState(() => _activeDoc = null);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (_loadingDoc) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_activeDoc != null) {
      return _buildWorkbenchView(_activeDoc!, isDark: isDark);
    }
    return _buildDocumentListView(isDark: isDark);
  }

  // ===========================================================================
  // 1. LISTA DE TRADUÇÕES & CRIAÇÃO INTELIGENTE
  // ===========================================================================

  Widget _buildDocumentListView({required bool isDark}) {
    final summariesAsync = ref.watch(translationDocSummariesStreamProvider);
    final tmAsync = ref.watch(translationMemoryStreamProvider);
    final allSummaries = summariesAsync.value ?? const [];
    final tmEntries = (tmAsync.value ?? const [])
        .where((e) => e.targetLanguageId == widget.activeLang.id)
        .toList();

    final qLocal = _listSearchCtrl.text.trim().toLowerCase();
    final qExt = widget.externalSearchQuery.trim().toLowerCase();
    final q = qLocal.isNotEmpty ? qLocal : qExt;

    final langDocs = allSummaries
        .where((s) => s.targetLanguageId == widget.activeLang.id)
        .toList();
    final allTags = <String>{for (final d in langDocs) ...d.tags}.toList()
      ..sort();
    final allRefs = <String>{for (final d in langDocs) ...d.references}.toList()
      ..sort();

    final filtered = langDocs.where((s) {
      if (_listTypeFilter != 'all' && s.documentType != _listTypeFilter) {
        return false;
      }
      if (_listTagFilter != null &&
          !s.tags.any(
            (t) => t.toLowerCase() == _listTagFilter!.toLowerCase(),
          )) {
        return false;
      }
      if (_listRefFilter != null &&
          !s.references.any(
            (r) => r.toLowerCase() == _listRefFilter!.toLowerCase(),
          )) {
        return false;
      }
      if (q.isNotEmpty) {
        final hay = [
          s.title,
          _docTypeLabel(s.documentType),
          ...s.tags,
          ...s.references,
        ].join(' ').toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 92),
      children: [
        // Banner de Assistência Inteligente Estilo MEPS
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                const Color(0xFF0D9488).withValues(alpha: isDark ? 0.25 : 0.12),
                const Color(0xFF1D4ED8).withValues(alpha: isDark ? 0.22 : 0.08),
              ],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: const Color(0xFF0D9488).withValues(alpha: 0.30),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.translate_rounded,
                    color: Color(0xFF0D9488),
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Estúdio de Tradução (${widget.activeLang.name})',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  ActionChip(
                    key: const Key('btn_open_tm_manager'),
                    avatar: const Icon(Icons.memory_rounded, size: 15),
                    label: Text(
                      'Memória (${tmEntries.length})',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _showTranslationMemoryDialog(tmEntries),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Inspirado no fluxo MEPS: cole o texto em português, divida em partes e traduza logo abaixo com teclado ${widget.activeLang.name}, glossário automático do seu dicionário, Memória de Tradução e PDF interlinear.',
                style: TextStyle(
                  fontSize: 12.2,
                  height: 1.38,
                  color: isDark ? Colors.grey.shade300 : Colors.grey.shade700,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const Key('btn_new_translation_doc'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0D9488),
                    ),
                    icon: const Icon(Icons.add, size: 17),
                    label: const Text('Nova Tradução (Colar Texto)'),
                    onPressed: _showNewTranslationDialog,
                  ),
                  OutlinedButton.icon(
                    key: const Key('btn_import_kb_translation'),
                    icon: const Icon(Icons.menu_book_outlined, size: 17),
                    label: const Text('Da Base de Conhecimento'),
                    onPressed: _importFromKnowledgeBaseDialog,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Barra completa de Pesquisa, Tipos, Tags e Todas as Referências
        TextField(
          key: const Key('field_translation_list_search'),
          controller: _listSearchCtrl,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Buscar tradução, tag, referência bíblica ou S-38...',
            prefixIcon: const Icon(Icons.search, size: 19),
            suffixIcon: _listSearchCtrl.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () {
                      _listSearchCtrl.clear();
                      setState(() {});
                    },
                  )
                : null,
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final item in const [
                ('all', 'Todos'),
                ('esboco', 'Esboço'),
                ('anuncios', 'Anúncios e Lembretes'),
                ('discurso', 'Discurso'),
                ('artigo', 'Artigo'),
                ('estudo', 'Estudo'),
                ('geral', 'Geral'),
              ]) ...[
                FilterChip(
                  label: Text(item.$2, style: const TextStyle(fontSize: 11.5)),
                  selected: _listTypeFilter == item.$1,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _listTypeFilter = item.$1),
                ),
                const SizedBox(width: 6),
              ],
              if (allRefs.isNotEmpty)
                ActionChip(
                  avatar: Icon(
                    Icons.menu_book_outlined,
                    size: 15,
                    color: _listRefFilter != null
                        ? const Color(0xFF0D9488)
                        : null,
                  ),
                  label: Text(
                    _listRefFilter != null
                        ? 'Ref: $_listRefFilter'
                        : 'Referências (${allRefs.length})',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _showReferenceFilterPicker(allRefs),
                ),
            ],
          ),
        ),
        if (allTags.isNotEmpty) ...[
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                const Icon(Icons.label_outline, size: 15, color: Colors.grey),
                const SizedBox(width: 6),
                for (final tg in allTags) ...[
                  ChoiceChip(
                    label: Text('#$tg', style: const TextStyle(fontSize: 11)),
                    selected: _listTagFilter == tg,
                    visualDensity: VisualDensity.compact,
                    onSelected: (on) =>
                        setState(() => _listTagFilter = on ? tg : null),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        if (filtered.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Icon(
                    Icons.subtitles_outlined,
                    size: 46,
                    color: isDark ? Colors.grey.shade600 : Colors.grey.shade400,
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Nenhuma tradução em andamento',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15.5,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Toque em "Nova Tradução" para colar um esboço de discurso, artigo ou carta em português e traduzir parte por parte.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Colors.grey.shade500,
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          for (final s in filtered)
            _buildDocumentSummaryCard(s, isDark: isDark),
      ],
    );
  }

  // ===========================================================================
  // 2. BANCADA INTERLINEAR ATIVA (PORTUGUÊS + TRADUÇÃO LOGO ABAIXO)
  // ===========================================================================

  Widget _buildWorkbenchView(TranslationDocument doc, {required bool isDark}) {
    final tmEntries =
        ref.watch(translationMemoryStreamProvider).value ?? const [];
    final qaIssues = TranslationAssistantService.analyzeDocumentQa(doc);
    final warningCount = qaIssues.where((i) => i.isWarning).length;
    final isWide = MediaQuery.sizeOf(context).width >= 820;

    final visibleSegments = <({int index, TranslationSegment segment})>[];
    for (var i = 0; i < doc.segments.length; i++) {
      final seg = doc.segments[i];
      if (_segmentFilter == 'pending' && seg.isTranslated) continue;
      if (_segmentFilter == 'unreviewed' && seg.isReviewed) continue;
      visibleSegments.add((index: i, segment: seg));
    }

    TranslationSegment? focusedSeg;
    if (_focusedSegmentId != null) {
      for (final s in doc.segments) {
        if (s.id == _focusedSegmentId) {
          focusedSeg = s;
          break;
        }
      }
    }
    focusedSeg ??= doc.segments.isNotEmpty ? doc.segments.first : null;

    final glossaryHits = focusedSeg == null
        ? const <TranslationGlossaryHit>[]
        : TranslationAssistantService.findGlossaryHits(
            sourceSegment: focusedSeg.sourceText,
            words: widget.words,
            phrases: widget.phrases,
            targetLanguageId: doc.targetLanguageId,
          );
    final tmSuggestions = focusedSeg == null
        ? const <TranslationTmSuggestion>[]
        : TranslationAssistantService.findTmSuggestions(
            sourceSegment: focusedSeg.sourceText,
            tmEntries: tmEntries,
            phrases: widget.phrases,
            targetLanguageId: doc.targetLanguageId,
          );

    final docCover = NoteCoverConfig.fromPropertiesJson(doc.coverJson ?? '');
    final hasHeaderCover = docCover != null && docCover.hasCustomCover;

    return Column(
      children: [
        // Barra superior do documento ativo (com suporte a capa estilo Base de Conhecimento)
        Stack(
          children: [
            if (hasHeaderCover) ...[
              Positioned.fill(
                child: NoteCoverHeaderBackground(cover: docCover, height: 112),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.48),
                        Colors.black.withValues(alpha: 0.72),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            Container(
              color: hasHeaderCover
                  ? Colors.transparent
                  : (isDark
                        ? const Color(0xFF0F172A)
                        : const Color(0xFFF1F5F9)),
              padding: const EdgeInsets.fromLTRB(8, 8, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Voltar à lista de traduções',
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: hasHeaderCover ? Colors.white : null,
                        ),
                        onPressed: _closeDocument,
                      ),
                      Expanded(
                        child: InkWell(
                          onTap: () => _editDocumentTitleAndMetaDialog(doc),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                doc.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14.5,
                                  color: hasHeaderCover ? Colors.white : null,
                                ),
                              ),
                              Text(
                                '${doc.translatedCount}/${doc.totalCount} partes · ${doc.targetWordCount} palavras · ~${doc.estimatedSpeakingMinutes} min${_saving ? ' · Salvando...' : ''}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: hasHeaderCover
                                      ? Colors.white70
                                      : (isDark
                                            ? Colors.grey.shade400
                                            : Colors.grey.shade700),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        key: const Key('btn_toggle_view_mode'),
                        tooltip: _sideBySideView
                            ? 'Modo Interlinear (abaixo)'
                            : 'Modo Paralelo (lado a lado)',
                        icon: Icon(
                          _sideBySideView
                              ? Icons.view_agenda_outlined
                              : Icons.view_column_outlined,
                          color: hasHeaderCover
                              ? Colors.tealAccent.shade200
                              : const Color(0xFF0D9488),
                        ),
                        onPressed: () {
                          final next = !_sideBySideView;
                          setState(() {
                            _sideBySideView = next;
                            _activeDoc = doc.copyWith(
                              viewMode: next ? 'parallel' : 'interlinear',
                            );
                          });
                          unawaited(_persistActiveDoc(silent: true));
                        },
                      ),
                      IconButton(
                        key: const Key('btn_translation_cover'),
                        tooltip: 'Personalizar Capa do Cartão',
                        icon: Icon(
                          Icons.photo_library_outlined,
                          size: 20,
                          color: hasHeaderCover ? Colors.white : null,
                        ),
                        onPressed: () => _customizeDocumentCover(doc),
                      ),
                      IconButton(
                        key: const Key('btn_translation_pdf_style'),
                        tooltip: 'Estilo PDF (Cartas & Atas / Fontes)',
                        icon: Icon(
                          Icons.palette_outlined,
                          size: 20,
                          color: hasHeaderCover ? Colors.white : null,
                        ),
                        onPressed: () => _showPdfStyleSettingsDialog(doc),
                      ),
                      TextButton.icon(
                        key: const Key('btn_translation_qa'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: warningCount > 0
                              ? Colors.orangeAccent
                              : (hasHeaderCover
                                    ? Colors.greenAccent.shade200
                                    : const Color(0xFF10B981)),
                        ),
                        icon: Icon(
                          warningCount > 0
                              ? Icons.warning_amber_rounded
                              : Icons.verified_outlined,
                          size: 17,
                        ),
                        label: Text(
                          warningCount > 0 ? 'QA ($warningCount)' : 'QA OK',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        onPressed: () => _showQaAuditSheet(doc, qaIssues),
                      ),
                      PopupMenuButton<String>(
                        key: const Key('btn_translation_export_menu'),
                        tooltip: 'Exportar / Salvar',
                        icon: Icon(
                          Icons.ios_share_rounded,
                          size: 20,
                          color: hasHeaderCover ? Colors.white : null,
                        ),
                        onSelected: (val) => _handleExportAction(doc, val),
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'pdf_interlinear',
                            child: Text(
                              'Gerar PDF Interlinear (PT + Tradução)',
                            ),
                          ),
                          PopupMenuItem(
                            value: 'pdf_target',
                            child: Text('Gerar PDF Somente Tradução'),
                          ),
                          PopupMenuItem(
                            value: 'copy_interlinear',
                            child: Text(
                              'Copiar Texto Interlinear (PT + Trad.)',
                            ),
                          ),
                          PopupMenuItem(
                            value: 'copy_target',
                            child: Text('Copiar Somente Tradução'),
                          ),
                          PopupMenuItem(
                            value: 'copy_table',
                            child: Text('Copiar Tabela Paralela (Markdown)'),
                          ),
                          PopupMenuItem(
                            value: 'save_kb',
                            child: Text('Salvar na Base de Conhecimento'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: Text('Todas (${doc.totalCount})'),
                          selected: _segmentFilter == 'all',
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) =>
                              setState(() => _segmentFilter = 'all'),
                        ),
                        const SizedBox(width: 6),
                        ChoiceChip(
                          label: Text(
                            'Faltantes (${doc.totalCount - doc.translatedCount})',
                          ),
                          selected: _segmentFilter == 'pending',
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) =>
                              setState(() => _segmentFilter = 'pending'),
                        ),
                        const SizedBox(width: 6),
                        ChoiceChip(
                          label: Text(
                            'Por Revisar (${doc.totalCount - doc.reviewedCount})',
                          ),
                          selected: _segmentFilter == 'unreviewed',
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) =>
                              setState(() => _segmentFilter = 'unreviewed'),
                        ),
                        const SizedBox(width: 6),
                        ActionChip(
                          avatar: Icon(
                            _metadataExpanded
                                ? Icons.expand_less
                                : Icons.tune_rounded,
                            size: 15,
                          ),
                          label: const Text(
                            'Cabeçalho (Wiyae/Natchiga)',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(
                            () => _metadataExpanded = !_metadataExpanded,
                          ),
                        ),
                        const SizedBox(width: 6),
                        ActionChip(
                          avatar: const Icon(Icons.add, size: 15),
                          label: const Text(
                            '+ Parte',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: () =>
                              _addSegmentAfter(doc, doc.segments.length - 1),
                        ),
                        if (focusedSeg != null) ...[
                          const SizedBox(width: 6),
                          ActionChip(
                            key: const Key('btn_translation_insert_ref_top'),
                            avatar: const Icon(
                              Icons.add_link_rounded,
                              size: 15,
                            ),
                            label: const Text(
                              '+ Referência',
                              style: TextStyle(fontSize: 11.5),
                            ),
                            visualDensity: VisualDensity.compact,
                            onPressed: () =>
                                _insertReferenceIntoSegment(doc, focusedSeg!),
                          ),
                        ],
                        const SizedBox(width: 6),
                        ActionChip(
                          avatar: Icon(
                            _showKeyboard
                                ? Icons.keyboard_hide_outlined
                                : Icons.keyboard_outlined,
                            size: 15,
                          ),
                          label: Text(
                            _showKeyboard
                                ? 'Ocultar Teclado'
                                : 'Teclado Ticuna',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: () =>
                              setState(() => _showKeyboard = !_showKeyboard),
                        ),
                      ],
                    ),
                  ),
                  if (_showKeyboard && widget.activeDiacritics.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    TicunaDiacriticsBar(
                      key: const Key('top_ticuna_keyboard_bar'),
                      controller: focusedSeg != null
                          ? _controllerFor(focusedSeg)
                          : null,
                      targetFocusNode: focusedSeg != null
                          ? _focusNodeFor(focusedSeg)
                          : null,
                      compact: true,
                      singleRow: true,
                      diacritics: widget.activeDiacritics,
                      onCharacterInserted: (_) {
                        if (focusedSeg != null) {
                          final c = _controllerFor(focusedSeg);
                          _onSegmentTranslationTyped(
                            focusedSeg.id,
                            RichFormattedEditingController.readMarkup(c),
                          );
                        }
                      },
                    ),
                  ],
                  if (focusedSeg != null) ...[
                    const SizedBox(height: 6),
                    _buildRichEditorToolbar(doc, focusedSeg, isDark: isDark),
                  ],
                  if (_metadataExpanded) _buildMetadataEditorCard(doc, isDark),
                ],
              ),
            ),
          ],
        ),
        const Divider(height: 1),
        // Lista de segmentos interlineares
        Expanded(
          child: visibleSegments.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Nenhum segmento nesta visualização.'),
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: () => setState(() => _segmentFilter = 'all'),
                        child: const Text('Mostrar todas as partes'),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  key: PageStorageKey('translation_editor_${doc.id}'),
                  controller: _editorScrollCtrl,
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
                  itemCount: visibleSegments.length,
                  itemBuilder: (ctx, i) {
                    final item = visibleSegments[i];
                    return _buildSegmentCard(
                      doc,
                      item.index,
                      item.segment,
                      isDark: isDark,
                      sideBySide:
                          (isWide || MediaQuery.sizeOf(context).width >= 540) &&
                          _sideBySideView,
                    );
                  },
                ),
        ),
        // Painel Inferior Fixo: apenas Sugestões MEPS (Glossário + TM)
        _buildDockedAssistantAndKeyboard(
          doc,
          focusedSeg: focusedSeg,
          glossaryHits: glossaryHits,
          tmSuggestions: tmSuggestions,
          isDark: isDark,
        ),
      ],
    );
  }

  Widget _buildMetadataEditorCard(TranslationDocument doc, bool isDark) {
    final m = doc.metadata;
    final entries = [
      (
        label: m['songLabel'] ?? 'Wiyae',
        key: 'songValue',
        val: m['songValue'] ?? '',
      ),
      (
        label: m['themeLabel'] ?? 'Natchiga',
        key: 'themeValue',
        val: m['themeValue'] ?? '',
      ),
      (
        label: m['speakerLabel'] ?? 'Ore iucü',
        key: 'speakerValue',
        val: m['speakerValue'] ?? '',
      ),
      (
        label: m['congLabel'] ?? 'Natücumü',
        key: 'congValue',
        val: m['congValue'] ?? '',
      ),
    ];

    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? Colors.white10 : Colors.grey.shade300,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Metadados do Cabeçalho (Cântico, Esboço, Orador, Congregação)',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => _editDocumentTitleAndMetaDialog(doc),
                child: const Text('Editar'),
              ),
            ],
          ),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final e in entries)
                Text(
                  '${e.label}: ${e.val.isEmpty ? '—' : e.val}',
                  style: TicunaUnicodeHelper.textStyle(
                    fontSize: 12,
                    color: isDark ? Colors.grey.shade300 : Colors.black87,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentCard(
    TranslationDocument doc,
    int index,
    TranslationSegment seg, {
    required bool isDark,
    required bool sideBySide,
  }) {
    final ctrl = _controllerFor(seg);
    final focusNode = _focusNodeFor(seg);
    final isFocused = _focusedSegmentId == seg.id;
    final citations = TranslationAssistantService.extractBibleCitations(
      '${seg.sourceText}\n${seg.translatedText}',
    );
    final extractedLinks = extractMarkdownLinks(
      '${seg.sourceText}\n${seg.translatedText}',
    );
    final sourceHasRichSyntax =
        SecondBrainBlockParser.containsRichBlocks(seg.sourceText) ||
        RegExp(
          r'\[[^\]]+\]\([^)\s]+\)|</?(?:u|mark)\b|\*\*|\*',
          caseSensitive: false,
        ).hasMatch(seg.sourceText);

    final borderColor = isFocused
        ? const Color(0xFF0D9488)
        : (seg.isReviewed
              ? const Color(0xFF10B981).withValues(alpha: 0.45)
              : (isDark ? Colors.white12 : Colors.grey.shade300));

    final sourceBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFF0D9488).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                '#${index + 1} · ${seg.kind.label}',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF0D9488),
                ),
              ),
            ),
            const SizedBox(width: 6),
            if (seg.isBold)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'NEGRITO',
                  style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold),
                ),
              ),
            const Spacer(),
            IconButton(
              tooltip: 'Inserir referência cruzada (Bíblia, Nota, Publicação)',
              visualDensity: VisualDensity.compact,
              icon: const Icon(
                Icons.add_link_rounded,
                size: 18,
                color: Color(0xFF2563EB),
              ),
              onPressed: () => _insertReferenceIntoSegment(doc, seg),
            ),
            IconButton(
              tooltip: 'Alternar Negrito',
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Icons.format_bold_rounded,
                size: 17,
                color: seg.isBold ? const Color(0xFF0D9488) : Colors.grey,
              ),
              onPressed: () =>
                  _updateSegment(doc, seg.copyWith(isBold: !seg.isBold)),
            ),
            IconButton(
              tooltip: seg.isReviewed
                  ? 'Revisado (toque para desmarcar)'
                  : 'Marcar como revisado',
              visualDensity: VisualDensity.compact,
              icon: Icon(
                seg.isReviewed
                    ? Icons.check_circle_rounded
                    : Icons.check_circle_outline_rounded,
                size: 18,
                color: seg.isReviewed ? const Color(0xFF10B981) : Colors.grey,
              ),
              onPressed: () => _updateSegment(
                doc,
                seg.copyWith(isReviewed: !seg.isReviewed),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Ações da parte',
              icon: const Icon(Icons.more_vert, size: 17),
              onSelected: (val) => _handleSegmentMenu(doc, index, seg, val),
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'edit_pt',
                  child: Text('Editar texto em Português'),
                ),
                const PopupMenuItem(
                  value: 'insert_ref',
                  child: Text('+ Inserir Referência / Texto Bíblico'),
                ),
                const PopupMenuItem(
                  value: 'pick_image',
                  child: Text('Anexar foto na parte'),
                ),
                const PopupMenuItem(
                  value: 'split',
                  child: Text('Dividir esta parte em 2'),
                ),
                if (index + 1 < doc.segments.length)
                  const PopupMenuItem(
                    value: 'merge_next',
                    child: Text('Mesclar com a parte abaixo'),
                  ),
                const PopupMenuItem(
                  value: 'add_below',
                  child: Text('+ Inserir nova parte abaixo'),
                ),
                if (seg.translatedText.trim().isNotEmpty)
                  const PopupMenuItem(
                    value: 'save_dict',
                    child: Text('Salvar no Dicionário / Frases Úteis'),
                  ),
                const PopupMenuItem(
                  value: 'delete',
                  child: Text(
                    'Remover parte',
                    style: TextStyle(color: Colors.redAccent),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (seg.hasImage)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 160),
                    child: Image.memory(
                      base64Decode(seg.imageBase64!),
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                Positioned(
                  top: 4,
                  right: 4,
                  child: CircleAvatar(
                    radius: 13,
                    backgroundColor: Colors.black54,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      icon: const Icon(
                        Icons.close,
                        size: 14,
                        color: Colors.white,
                      ),
                      tooltip: 'Remover imagem',
                      onPressed: () =>
                          _updateSegment(doc, seg.copyWith(clearImage: true)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (sourceHasRichSyntax)
          RichBlockMarkdownView(
            text: seg.sourceText,
            isDark: isDark,
            allowHighlights: true,
            onLinkTap: (url) => AppReferenceViewer.openUrl(context, url),
            style: TextStyle(
              fontSize: seg.kind == TranslationSegmentKind.heading ? 15 : 13.8,
              fontWeight:
                  seg.isBold || seg.kind == TranslationSegmentKind.heading
                  ? FontWeight.bold
                  : FontWeight.w500,
              height: 1.4,
              color: isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B),
            ),
          )
        else
          SelectableText(
            seg.sourceText,
            style: TextStyle(
              fontSize: seg.kind == TranslationSegmentKind.heading ? 15 : 13.8,
              fontWeight:
                  seg.isBold || seg.kind == TranslationSegmentKind.heading
                  ? FontWeight.bold
                  : FontWeight.w500,
              height: 1.4,
              color: isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B),
            ),
          ),
      ],
    );

    final targetBlock = SecondBrainRichEditor(
      key: Key('translation_seg_field_${seg.id}'),
      controller: ctrl,
      focusNode: focusNode,
      inputFormatters: widget.activeLang.id == 'tca'
          ? const [TicunaInputFormatter()]
          : null,
      textStyle: TicunaUnicodeHelper.textStyle(
        fontSize: seg.kind == TranslationSegmentKind.heading ? 15 : 14.2,
        fontWeight: seg.isBold || seg.kind == TranslationSegmentKind.heading
            ? FontWeight.bold
            : FontWeight.normal,
        height: 1.45,
        color: isDark ? Colors.white : const Color(0xFF0F172A),
      ),
      labelText: '',
      hintText:
          'Traduza em ${widget.activeLang.name} (/ comandos, [[ referências)...',
      minLines: sideBySide ? 3 : 2,
      maxLines: 14,
      showToolbar: isFocused,
      isDense: true,
      filled: true,
      fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      enableHighlightPalette: true,
      enableCrossReferences: true,
      enableImagePicker: true,
      initialReferenceCategory: AppRefCategory.bible,
      onCreateInlineNote: (title) =>
          _createInlineKbNoteFromTranslation(doc, title),
      onChanged: () => _onSegmentTranslationTyped(
        seg.id,
        RichFormattedEditingController.readMarkup(ctrl),
      ),
    );

    final referencesFooter = (citations.isNotEmpty || extractedLinks.isNotEmpty)
        ? Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final cit in citations)
                  ActionChip(
                    avatar: const Icon(
                      Icons.menu_book_rounded,
                      size: 14,
                      color: Color(0xFF2563EB),
                    ),
                    label: Text(
                      cit.label,
                      style: const TextStyle(fontSize: 11),
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      final db = ref.read(databaseProvider);
                      showBibleVersePopup(
                        context,
                        db: db,
                        bookNumber: cit.bookNumber,
                        chapter: cit.chapter,
                        verseSpec: cit.verseSpec,
                      );
                    },
                  ),
                for (final link in extractedLinks)
                  ActionChip(
                    avatar: Icon(
                      link.isBible
                          ? Icons.menu_book_rounded
                          : Icons.link_rounded,
                      size: 14,
                      color: const Color(0xFF0D9488),
                    ),
                    label: Text(
                      link.label,
                      style: const TextStyle(fontSize: 11),
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        AppReferenceViewer.openUrl(context, link.url),
                  ),
              ],
            ),
          )
        : null;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: borderColor, width: isFocused ? 1.6 : 1.0),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (sideBySide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: sourceBlock),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: targetBlock,
                    ),
                  ),
                ],
              )
            else ...[
              sourceBlock,
              const SizedBox(height: 8),
              targetBlock,
            ],
            ?referencesFooter,
          ],
        ),
      ),
    );
  }

  Widget _buildDockedAssistantAndKeyboard(
    TranslationDocument doc, {
    required TranslationSegment? focusedSeg,
    required List<TranslationGlossaryHit> glossaryHits,
    required List<TranslationTmSuggestion> tmSuggestions,
    required bool isDark,
  }) {
    final activeCtrl = focusedSeg != null ? _controllerFor(focusedSeg) : null;
    final hasAssistChips = glossaryHits.isNotEmpty || tmSuggestions.isNotEmpty;
    if (!hasAssistChips || activeCtrl == null) {
      return const SizedBox.shrink();
    }

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        border: Border(
          top: BorderSide(
            color: isDark ? Colors.white12 : Colors.grey.shade300,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final tm in tmSuggestions)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ActionChip(
                    key: Key('chip_tm_suggestion_${tm.entry.id}'),
                    backgroundColor: const Color(0xFF1D4ED8)
                        .withValues(alpha: 0.12),
                    avatar: const Icon(
                      Icons.auto_awesome,
                      size: 14,
                      color: Color(0xFF2563EB),
                    ),
                    label: Text(
                      'TM ${tm.percent}%: ${tm.entry.targetText}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TicunaUnicodeHelper.textStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: isDark
                            ? Colors.lightBlue.shade200
                            : const Color(0xFF1E3A8A),
                      ),
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      if (focusedSeg != null) {
                        _replaceSegmentCtrlContent(
                          focusedSeg.id,
                          tm.entry.targetText,
                        );
                      }
                    },
                  ),
                ),
              for (final g in glossaryHits)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ActionChip(
                    backgroundColor: const Color(0xFF0D9488)
                        .withValues(alpha: 0.12),
                    label: Text(
                      '${g.sourceTerm} → ${g.targetTerm}',
                      style: TicunaUnicodeHelper.textStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: isDark
                            ? const Color(0xFF5EEAD4)
                            : const Color(0xFF0F766E),
                      ),
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      final cur = activeCtrl.text.trim();
                      final insert = cur.isEmpty
                          ? g.targetTerm
                          : ' ${g.targetTerm}';
                      TicunaDiacriticsBar.insertCharacter(
                        activeCtrl,
                        insert,
                        focusNode: focusedSeg != null
                            ? _focusNodeFor(focusedSeg)
                            : null,
                      );
                      if (focusedSeg != null) {
                        _onSegmentTranslationTyped(
                          focusedSeg.id,
                          RichFormattedEditingController.readMarkup(activeCtrl),
                        );
                      }
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // 3. DIÁLOGOS DE SEGMENTAÇÃO, EDIÇÃO, QA, TM E EXPORTAÇÃO
  // ===========================================================================

  Future<void> _showNewTranslationDialog({
    String? prefillText,
    String? prefillTitle,
  }) async {
    var mode = 'paragraph'; // 'paragraph', 'sentence', 'bilingual'
    var docType = 'esboco';

    final created = await showDialog<TranslationDocument>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: [prefillTitle ?? '', prefillText ?? ''],
        builder: (dCtx, ctrls) {
          final titleCtrl = ctrls[0];
          final rawCtrl = ctrls[1];
          return StatefulBuilder(
            builder: (dCtx, setDState) => AlertDialog(
              title: Row(
                children: [
                  const Icon(Icons.translate_rounded, color: Color(0xFF0D9488)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('Nova Tradução (${widget.activeLang.name})'),
                  ),
                ],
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
                            flex: 2,
                            child: TextField(
                              controller: titleCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Título (opcional · auto-detectado)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: docType,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Tipo',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'esboco',
                                  child: Text('Esboço'),
                                ),
                                DropdownMenuItem(
                                  value: 'anuncios',
                                  child: Text('Anúncios e Lembretes'),
                                ),
                                DropdownMenuItem(
                                  value: 'discurso',
                                  child: Text('Discurso'),
                                ),
                                DropdownMenuItem(
                                  value: 'artigo',
                                  child: Text('Artigo'),
                                ),
                                DropdownMenuItem(
                                  value: 'estudo',
                                  child: Text('Estudo'),
                                ),
                                DropdownMenuItem(
                                  value: 'carta',
                                  child: Text('Carta'),
                                ),
                                DropdownMenuItem(
                                  value: 'geral',
                                  child: Text('Geral'),
                                ),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setDState(() {
                                    docType = v;
                                    if (v == 'anuncios') {
                                      mode = 'announcements';
                                    } else if (mode == 'announcements') {
                                      mode = 'paragraph';
                                    }
                                  });
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: mode,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Modo de Segmentação Inteligente',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'paragraph',
                            child: Text(
                              'Por Parágrafo / Linha (Padrão Esboço)',
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'announcements',
                            child: Text(
                              'Anúncios & Lembretes (Numerado / Bullets)',
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'sentence',
                            child: Text('Por Frase (Segmentos curtos)'),
                          ),
                          DropdownMenuItem(
                            value: 'bilingual',
                            child: Text(
                              'Importar Texto Bilíngue (PT + Tradução)',
                            ),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) setDState(() => mode = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        key: const Key('field_translation_source_paste'),
                        controller: rawCtrl,
                        maxLines: 9,
                        minLines: 6,
                        decoration: const InputDecoration(
                          labelText: 'Cole aqui o texto em Português *',
                          hintText: 'N.º 8 — Viva para fazer a vontade de Deus\nCântico: 52\nOrador: Eduardo Veiga\n\n1. O ESPÍRITO DE INDEPENDÊNCIA...\nTempo: 2 minutos\nTodos nós gostamos de ter liberdade.',
                          border: OutlineInputBorder(),
                          alignLabelWithHint: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dCtx),
                  child: const Text('Cancelar'),
                ),
                FilledButton.icon(
                  key: const Key('btn_confirm_create_translation'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0D9488),
                  ),
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                  label: const Text('Segmentar & Traduzir'),
                  onPressed: () {
                    final raw = rawCtrl.text.trim();
                    if (raw.isEmpty) return;
                    final segmented = mode == 'bilingual'
                        ? TranslationAssistantService.parseBilingualInterlinear(
                            raw,
                            targetLanguageId: widget.activeLang.id,
                          )
                        : (mode == 'announcements' || docType == 'anuncios')
                        ? TranslationAssistantService.segmentAnnouncementsSource(
                            raw,
                            targetLanguageId: widget.activeLang.id,
                          )
                        : TranslationAssistantService.segmentSourceText(
                            raw,
                            targetLanguageId: widget.activeLang.id,
                            splitBySentence: mode == 'sentence',
                          );
                    final now = DateTime.now().toUtc();
                    final doc = TranslationDocument(
                      id: const Uuid().v4(),
                      title: titleCtrl.text.trim().isNotEmpty
                          ? titleCtrl.text.trim()
                          : segmented.detectedTitle,
                      documentType: docType,
                      targetLanguageId: widget.activeLang.id,
                      metadata: segmented.detectedMetadata,
                      segments: segmented.segments.isEmpty
                          ? [TranslationSegment.create(sourceText: raw)]
                          : segmented.segments,
                      createdAt: now,
                      updatedAt: now,
                    );
                    Navigator.pop(dCtx, doc);
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
    if (created == null || !mounted) return;
    final saved = await ref
        .read(translationRepositoryProvider)
        .saveDocument(created);
    if (!mounted) return;
    _clearEditorControllers();
    setState(() {
      _activeDoc = saved;
      _focusedSegmentId = saved.segments.isNotEmpty
          ? saved.segments.first.id
          : null;
    });
  }

  Future<void> _importFromKnowledgeBaseDialog() async {
    final km = ref.read(knowledgeManagerProvider);
    final notes = await km.watchNotes().first;
    if (!mounted) return;
    if (notes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Nenhuma nota encontrada na Base de Conhecimento.'),
        ),
      );
      return;
    }
    final picked = await showDialog<KnowledgeNoteEntry>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Importar Nota da Base de Conhecimento'),
        content: SizedBox(
          width: 460,
          height: 360,
          child: ListView.separated(
            itemCount: notes.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, idx) {
              final n = notes[idx];
              return ListTile(
                title: Text(
                  n.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  n.content.replaceAll('\n', ' '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(dCtx, n),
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
    if (picked == null || !mounted) return;
    await _showNewTranslationDialog(
      prefillTitle: picked.title,
      prefillText: picked.content,
    );
  }

  void _updateSegment(TranslationDocument doc, TranslationSegment next) {
    final list = [
      for (final s in doc.segments)
        if (s.id == next.id) next else s,
    ];
    setState(() {
      _activeDoc = doc.copyWith(segments: list);
    });
    _scheduleAutoSave();
  }

  Future<void> _handleSegmentMenu(
    TranslationDocument doc,
    int index,
    TranslationSegment seg,
    String action,
  ) async {
    if (action == 'edit_pt') {
      await _editSourceTextDialog(doc, seg);
      return;
    }
    if (action == 'insert_ref') {
      await _insertReferenceIntoSegment(doc, seg);
      return;
    }
    if (action == 'pick_image') {
      await _pickImageForSegment(doc, seg);
      return;
    }
    if (action == 'split') {
      await _splitSegmentDialog(doc, index, seg);
      return;
    }
    if (action == 'merge_next' && index + 1 < doc.segments.length) {
      final nextSeg = doc.segments[index + 1];
      final merged = seg.copyWith(
        sourceText: '${seg.sourceText.trim()} ${nextSeg.sourceText.trim()}',
        translatedText: [
          if (seg.translatedText.trim().isNotEmpty) seg.translatedText.trim(),
          if (nextSeg.translatedText.trim().isNotEmpty)
            nextSeg.translatedText.trim(),
        ].join(' '),
      );
      final nextList = List<TranslationSegment>.from(doc.segments);
      nextList[index] = merged;
      nextList.removeAt(index + 1);
      final updatedDoc = doc.copyWith(segments: nextList);
      setState(() => _activeDoc = updatedDoc);
      _replaceSegmentCtrlContent(seg.id, merged.translatedText);
      _disposeUnusedControllers(updatedDoc);
      _scheduleAutoSave();
      return;
    }
    if (action == 'add_below') {
      await _addSegmentAfter(doc, index);
      return;
    }
    if (action == 'save_dict') {
      await _promoteSegmentToDictionary(seg);
      return;
    }
    if (action == 'delete') {
      final nextList = doc.segments.where((s) => s.id != seg.id).toList();
      final updatedDoc = doc.copyWith(segments: nextList);
      _disposeUnusedControllers(updatedDoc);
      setState(() => _activeDoc = updatedDoc);
      _scheduleAutoSave();
    }
  }

  Future<void> _editSourceTextDialog(
    TranslationDocument doc,
    TranslationSegment seg,
  ) async {
    var kind = seg.kind;
    final editedText = await showDialog<String>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: [seg.sourceText],
        builder: (dCtx, ctrls) {
          final ctrl = ctrls[0];
          return StatefulBuilder(
            builder: (dCtx, setDState) => AlertDialog(
              title: const Text('Editar Texto-Fonte (Português)'),
              content: SizedBox(
                width: 460,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<TranslationSegmentKind>(
                      initialValue: kind,
                      decoration: const InputDecoration(
                        labelText: 'Tipo do Segmento',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        for (final k in TranslationSegmentKind.values)
                          DropdownMenuItem(value: k, child: Text(k.label)),
                      ],
                      onChanged: (v) {
                        if (v != null) setDState(() => kind = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: ctrl,
                      maxLines: 5,
                      decoration: const InputDecoration(
                        labelText: 'Texto em Português',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dCtx),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dCtx, ctrl.text.trim()),
                  child: const Text('Salvar'),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (editedText == null || editedText.isEmpty) return;
    _updateSegment(doc, seg.copyWith(sourceText: editedText, kind: kind));
  }

  Future<void> _splitSegmentDialog(
    TranslationDocument doc,
    int index,
    TranslationSegment seg,
  ) async {
    final sentences = TranslationAssistantService.splitParagraphIntoSentences(
      seg.sourceText,
    );
    List<String> parts;
    if (sentences.length >= 2) {
      parts = [sentences.first, sentences.sublist(1).join(' ')];
    } else {
      final words = seg.sourceText.trim().split(RegExp(r'\s+'));
      if (words.length < 2) return;
      final mid = (words.length / 2).ceil();
      parts = [words.sublist(0, mid).join(' '), words.sublist(mid).join(' ')];
    }

    final splitResult = await showDialog<({String p1, String p2})>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: [parts[0], parts[1]],
        builder: (dCtx, ctrls) {
          final firstCtrl = ctrls[0];
          final secondCtrl = ctrls[1];
          return AlertDialog(
            title: const Text('Dividir Parte em Duas'),
            content: SizedBox(
              width: 460,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: firstCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Parte 1 (Português)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: secondCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Parte 2 (Português)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dCtx, (
                  p1: firstCtrl.text.trim(),
                  p2: secondCtrl.text.trim(),
                )),
                child: const Text('Dividir'),
              ),
            ],
          );
        },
      ),
    );
    if (splitResult == null ||
        splitResult.p1.isEmpty ||
        splitResult.p2.isEmpty) {
      return;
    }

    final nextList = List<TranslationSegment>.from(doc.segments);
    nextList[index] = seg.copyWith(sourceText: splitResult.p1);
    nextList.insert(
      index + 1,
      TranslationSegment.create(
        kind: seg.kind,
        sourceText: splitResult.p2,
        isBold: seg.isBold,
      ),
    );
    setState(() => _activeDoc = doc.copyWith(segments: nextList));
    _scheduleAutoSave();
  }

  Future<void> _addSegmentAfter(TranslationDocument doc, int index) async {
    final addedText = await showDialog<String>(
      context: context,
      builder: (dCtx) => ManagedTextControllers(
        initialTexts: const [''],
        builder: (dCtx, ctrls) {
          final ptCtrl = ctrls[0];
          return AlertDialog(
            title: const Text('Inserir Nova Parte'),
            content: TextField(
              controller: ptCtrl,
              maxLines: 4,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Texto em Português',
                border: OutlineInputBorder(),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dCtx, ptCtrl.text.trim()),
                child: const Text('Adicionar'),
              ),
            ],
          );
        },
      ),
    );
    if (addedText == null || addedText.isEmpty) return;
    final created = TranslationSegment.create(sourceText: addedText);
    final nextList = List<TranslationSegment>.from(doc.segments);
    final insertPos = (index + 1).clamp(0, nextList.length);
    nextList.insert(insertPos, created);
    setState(() {
      _activeDoc = doc.copyWith(segments: nextList);
      _focusedSegmentId = created.id;
    });
    _scheduleAutoSave();
  }

  Future<void> _promoteSegmentToDictionary(TranslationSegment seg) async {
    final tr = seg.translatedText.trim();
    final pt = seg.sourceText.trim();
    if (tr.isEmpty || pt.isEmpty) return;
    final repo = ref.read(ticunaRepositoryProvider);
    final isShort = tr.split(RegExp(r'\s+')).length <= 3;
    if (isShort) {
      await repo.addWord(
        word: tr,
        translation: pt,
        languageId: widget.activeLang.id,
        tags: const ['traducao'],
      );
    } else {
      await repo.addPhrase(
        phrase: tr,
        translation: pt,
        category: 'Traduções',
        languageId: widget.activeLang.id,
        tags: const ['traducao'],
      );
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isShort
                ? 'Termo "$tr" adicionado ao Dicionário!'
                : 'Frase adicionada em Frases Úteis!',
          ),
        ),
      );
    }
  }

  Future<void> _editDocumentTitleAndMetaDialog(TranslationDocument doc) async {
    final result =
        await showDialog<
          ({
            String title,
            String song,
            String theme,
            String speaker,
            String cong,
            String tagsCsv,
          })
        >(
          context: context,
          builder: (dCtx) => ManagedTextControllers(
            initialTexts: [
              doc.title,
              doc.metadata['songValue'] ?? '',
              doc.metadata['themeValue'] ?? '',
              doc.metadata['speakerValue'] ?? '',
              doc.metadata['congValue'] ?? '',
              doc.tags.join(', '),
            ],
            builder: (dCtx, ctrls) {
              final titleCtrl = ctrls[0];
              final songCtrl = ctrls[1];
              final themeCtrl = ctrls[2];
              final speakerCtrl = ctrls[3];
              final congCtrl = ctrls[4];
              final tagsCtrl = ctrls[5];
              return AlertDialog(
                title: const Text('Título, Etiquetas & Metadados'),
                content: SizedBox(
                  width: 440,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextField(
                          controller: titleCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Título',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: tagsCtrl,
                          decoration: const InputDecoration(
                            labelText:
                                'Tags / Etiquetas (separadas por vírgula)',
                            hintText: 'Ex: discurso, visita sc, dezembro',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: songCtrl,
                          inputFormatters: widget.activeLang.id == 'tca'
                              ? const [TicunaInputFormatter()]
                              : null,
                          decoration: InputDecoration(
                            labelText:
                                '${doc.metadata['songLabel'] ?? 'Wiyae'} (Cântico)',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: themeCtrl,
                          inputFormatters: widget.activeLang.id == 'tca'
                              ? const [TicunaInputFormatter()]
                              : null,
                          decoration: InputDecoration(
                            labelText:
                                '${doc.metadata['themeLabel'] ?? 'Natchiga'} (Esboço/Tema/Mês)',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: speakerCtrl,
                          decoration: InputDecoration(
                            labelText:
                                '${doc.metadata['speakerLabel'] ?? 'Ore iucü'} (Orador)',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: congCtrl,
                          inputFormatters: widget.activeLang.id == 'tca'
                              ? const [TicunaInputFormatter()]
                              : null,
                          decoration: InputDecoration(
                            labelText:
                                '${doc.metadata['congLabel'] ?? 'Natücumü'} (Idioma/Cong.)',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dCtx),
                    child: const Text('Cancelar'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dCtx, (
                      title: titleCtrl.text.trim(),
                      song: songCtrl.text.trim(),
                      theme: themeCtrl.text.trim(),
                      speaker: speakerCtrl.text.trim(),
                      cong: congCtrl.text.trim(),
                      tagsCsv: tagsCtrl.text.trim(),
                    )),
                    child: const Text('Salvar'),
                  ),
                ],
              );
            },
          ),
        );
    if (result == null) return;
    final nextMeta = Map<String, String>.from(doc.metadata)
      ..['songValue'] = result.song
      ..['themeValue'] = result.theme
      ..['speakerValue'] = result.speaker
      ..['congValue'] = result.cong;
    final nextTags = result.tagsCsv
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    setState(() {
      _activeDoc = doc.copyWith(
        title: result.title.isEmpty ? doc.title : result.title,
        metadata: nextMeta,
        tags: nextTags,
      );
    });
    await _persistActiveDoc(silent: true);
  }

  Future<void> _showQaAuditSheet(
    TranslationDocument doc,
    List<TranslationQaIssue> issues,
  ) async {
    final fixableDiacritics = issues
        .where(
          (i) => i.code == 'unnormalized_diacritics' && i.suggestedFix != null,
        )
        .toList();
    await showDialog<void>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Auditoria QA & Consistência (Estilo MEPS)'),
        content: SizedBox(
          width: 480,
          height: 360,
          child: issues.isEmpty
              ? const Center(
                  child: Text(
                    'Nenhum problema encontrado! Diacríticos canônicos, consistência e segmentos validados.',
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView.separated(
                  itemCount: issues.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, idx) {
                    final iss = issues[idx];
                    return ListTile(
                      leading: Icon(
                        iss.isWarning
                            ? Icons.warning_amber_rounded
                            : Icons.info_outline,
                        color: iss.isWarning ? Colors.orange : Colors.blue,
                      ),
                      title: Text(
                        iss.message,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      onTap: () {
                        Navigator.pop(dCtx);
                        setState(() => _focusedSegmentId = iss.segmentId);
                      },
                    );
                  },
                ),
        ),
        actions: [
          if (fixableDiacritics.isNotEmpty)
            FilledButton.icon(
              icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
              label: Text('Normalizar ${fixableDiacritics.length} Ticuna'),
              onPressed: () {
                final fixById = {
                  for (final f in fixableDiacritics)
                    f.segmentId: f.suggestedFix!,
                };
                final nextSegs = [
                  for (final s in doc.segments)
                    if (fixById.containsKey(s.id))
                      s.copyWith(translatedText: fixById[s.id]!)
                    else
                      s,
                ];
                for (final e in fixById.entries) {
                  _targetCtrls[e.key]?.text = e.value;
                }
                setState(() => _activeDoc = doc.copyWith(segments: nextSegs));
                _scheduleAutoSave();
                Navigator.pop(dCtx);
              },
            ),
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  Future<void> _showTranslationMemoryDialog(
    List<TranslationMemoryEntry> entries,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text('Memória de Tradução (${widget.activeLang.name})'),
        content: SizedBox(
          width: 500,
          height: 360,
          child: entries.isEmpty
              ? const Center(
                  child: Text(
                    'A Memória de Tradução aprende automaticamente conforme você traduz seus textos.',
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView.separated(
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, idx) {
                    final e = entries[idx];
                    return ListTile(
                      title: Text(
                        e.sourceText,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      subtitle: Text(
                        e.targetText,
                        style: TicunaUnicodeHelper.textStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF0D9488),
                        ),
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, size: 18),
                        onPressed: () => ref
                            .read(translationRepositoryProvider)
                            .deleteTmEntry(e.id),
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleExportAction(
    TranslationDocument doc,
    String action,
  ) async {
    await _persistActiveDoc(silent: true);
    if (!mounted) return;
    if (action == 'pdf_interlinear' || action == 'pdf_target') {
      final targetOnly = action == 'pdf_target';
      OfficialHeaderProfile? headerProfile;
      if (doc.headerProfileId != null && doc.headerProfileId!.isNotEmpty) {
        final profiles =
            ref.read(officialDocBundleStreamProvider).value?.headers ??
            const <OfficialHeaderProfile>[];
        headerProfile = profiles
            .where((p) => p.id == doc.headerProfileId)
            .firstOrNull;
      }
      final bytes = await TranslationPdfService.generatePdfBytes(
        doc,
        targetOnly: targetOnly,
        headerProfile: headerProfile,
      );
      final slug = doc.title
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      final fileName =
          '${slug.isEmpty ? 'traducao' : slug}_${targetOnly ? 'limpo' : 'interlinear'}.pdf';
      await BinaryFileSaver.saveBytes(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'application/pdf',
        dialogTitle: 'Salvar Tradução em PDF',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF "$fileName" gerado com sucesso!')),
        );
      }
      return;
    }

    if (action == 'copy_interlinear') {
      final text = TranslationAssistantService.exportInterlinearText(doc);
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Texto interlinear copiado!')),
        );
      }
      return;
    }

    if (action == 'copy_target') {
      final text = TranslationAssistantService.exportTargetOnlyText(doc);
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Texto traduzido copiado!')),
        );
      }
      return;
    }

    if (action == 'copy_table') {
      final text = TranslationAssistantService.exportSideBySideMarkdown(doc);
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tabela Markdown copiada!')),
        );
      }
      return;
    }

    if (action == 'save_kb') {
      final km = ref.read(knowledgeManagerProvider);
      final content = TranslationAssistantService.exportInterlinearText(
        doc,
        markdown: true,
      );
      final props = (doc.coverJson ?? '').trim().isNotEmpty
          ? NoteCoverConfig.decodePropertiesMap(doc.coverJson!)
          : null;
      await km.createNote(
        title: '${doc.title} (${widget.activeLang.name})',
        content: content,
        category: 'ministry',
        properties: props?.isNotEmpty == true ? props : null,
        tags: ['traducao', widget.activeLang.code],
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Tradução salva na Base de Conhecimento!'),
          ),
        );
      }
    }
  }

  Future<void> _confirmDeleteDoc(TranslationDocumentSummary s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Excluir tradução?'),
        content: Text('Deseja remover "${s.title}"?'),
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
    if (ok == true) {
      await ref.read(translationRepositoryProvider).deleteDocument(s.id);
    }
  }

  static String _docTypeLabel(String type) {
    switch (type) {
      case 'esboco':
        return 'Esboço';
      case 'anuncios':
        return 'Anúncios e Lembretes';
      case 'discurso':
        return 'Discurso';
      case 'artigo':
        return 'Artigo';
      case 'estudo':
        return 'Estudo';
      case 'carta':
        return 'Carta';
      default:
        return 'Tradução';
    }
  }

  Widget _buildDocumentSummaryCard(
    TranslationDocumentSummary s, {
    required bool isDark,
  }) {
    final cover = NoteCoverConfig.fromPropertiesJson(s.coverJson ?? '');
    final hasCover = cover != null && cover.hasCustomCover;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _openDocument(s.id),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasCover)
              Stack(
                children: [
                  Positioned.fill(
                    child: NoteCoverHeaderBackground(cover: cover, height: 68),
                  ),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.22),
                            Colors.black.withValues(alpha: 0.68),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            cover.resolvedIconData ?? Icons.translate_rounded,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _docTypeLabel(s.documentType),
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white70,
                                ),
                              ),
                              Text(
                                s.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Alterar capa',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.photo_library_outlined,
                            size: 18,
                            color: Colors.white,
                          ),
                          onPressed: () => _customizeSummaryCover(s),
                        ),
                        IconButton(
                          tooltip: 'Excluir tradução',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 19,
                            color: Colors.redAccent,
                          ),
                          onPressed: () => _confirmDeleteDoc(s),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!hasCover) ...[
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0D9488)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            _docTypeLabel(s.documentType),
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF0D9488),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${s.translatedSegments}/${s.totalSegments} partes · ${s.reviewedSegments} revisadas',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: isDark
                                  ? Colors.grey.shade400
                                  : Colors.grey.shade600,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Personalizar Capa',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.photo_library_outlined,
                            size: 18,
                          ),
                          onPressed: () => _customizeSummaryCover(s),
                        ),
                        IconButton(
                          tooltip: 'Excluir tradução',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 19,
                            color: Colors.redAccent,
                          ),
                          onPressed: () => _confirmDeleteDoc(s),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      s.title,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ] else
                    Text(
                      '${s.translatedSegments}/${s.totalSegments} partes · ${s.reviewedSegments} revisadas',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark
                            ? Colors.grey.shade400
                            : Colors.grey.shade600,
                      ),
                    ),
                  if (s.tags.isNotEmpty || s.references.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final tg in s.tags.take(4))
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.teal.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              '#$tg',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF0F766E),
                              ),
                            ),
                          ),
                        for (final rf in s.references.take(3))
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.blue.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              rf,
                              style: const TextStyle(
                                fontSize: 10.5,
                                color: Color(0xFF1D4ED8),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: s.progress,
                      minHeight: 6,
                      backgroundColor: isDark
                          ? Colors.white10
                          : Colors.grey.shade200,
                      color: s.progress >= 0.99
                          ? const Color(0xFF10B981)
                          : const Color(0xFF0D9488),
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

  Future<void> _customizeSummaryCover(TranslationDocumentSummary s) async {
    final doc = await ref
        .read(translationRepositoryProvider)
        .loadDocument(s.id);
    if (doc == null || !mounted) return;
    await _customizeDocumentCover(doc, updateActiveDoc: false);
  }

  Future<void> _customizeDocumentCover(
    TranslationDocument doc, {
    bool updateActiveDoc = true,
  }) async {
    final initialCover = NoteCoverConfig.fromPropertiesJson(
      doc.coverJson ?? '',
    );
    final outcome = await showNoteCoverPickerDialog(
      context,
      initialCover: initialCover,
      pictureBankDb: ref.read(databaseProvider),
      previewTitle: doc.title,
    );
    if (outcome == null || !mounted) return;

    String? nextCoverJson;
    if (!outcome.cleared && !outcome.explicitNone && outcome.cover != null) {
      final merged = NoteCoverConfig.mergeCoverIntoPropertiesMap(
        const {},
        outcome.cover,
      );
      nextCoverJson = merged.isNotEmpty ? jsonEncode(merged) : null;
    }

    final updated = nextCoverJson == null
        ? doc.copyWith(clearCover: true)
        : doc.copyWith(coverJson: nextCoverJson);

    if (updateActiveDoc && _activeDoc?.id == doc.id) {
      setState(() => _activeDoc = updated);
      await _persistActiveDoc(silent: true);
    } else {
      await ref.read(translationRepositoryProvider).saveDocument(updated);
    }
  }

  Future<void> _insertReferenceIntoSegment(
    TranslationDocument doc,
    TranslationSegment seg,
  ) async {
    final node = _focusNodeFor(seg);
    if (_focusedSegmentId != seg.id) {
      setState(() => _focusedSegmentId = seg.id);
    }
    final ctrl = _controllerFor(seg);
    await RichMarkdownToolbar.pickAndInsertReference(
      context,
      db: ref.read(databaseProvider),
      controller: ctrl,
      initialCategory: AppRefCategory.bible,
      onChanged: () => _onSegmentTranslationTyped(
        seg.id,
        RichFormattedEditingController.readMarkup(ctrl),
      ),
    );
    if (mounted && !node.hasFocus) {
      node.requestFocus();
    }
  }

  Future<AppReferenceCandidate?> _createInlineKbNoteFromTranslation(
    TranslationDocument doc,
    String title,
  ) async {
    final km = ref.read(knowledgeManagerProvider);
    final note = await km.createNote(
      title: title,
      content: '',
      category: 'study',
      tags: ['traducao', widget.activeLang.code],
    );
    return AppReferenceCandidate(
      category: AppRefCategory.note,
      id: note.id,
      title: note.title,
      subtitle: 'Nota vinculada a: ${doc.title}',
    );
  }

  Widget _buildRichEditorToolbar(
    TranslationDocument doc,
    TranslationSegment focusedSeg, {
    required bool isDark,
  }) {
    return Focus(
      canRequestFocus: false,
      descendantsAreFocusable: false,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _richBtn(
              icon: Icons.add_link_rounded,
              tooltip: 'Inserir Referência / Versículo / Nota ([[)',
              onTap: () => _insertReferenceIntoSegment(doc, focusedSeg),
            ),
            _richBtn(
              icon: Icons.emoji_emotions_outlined,
              tooltip: 'Inserir Emoji',
              onTap: () => _pickEmojiForSegment(focusedSeg),
            ),
            _richBtn(
              icon: Icons.image_outlined,
              tooltip: 'Anexar Imagem destacada na parte',
              onTap: () => _pickImageForSegment(doc, focusedSeg),
            ),
            _richBtn(
              icon: Icons.photo_library_outlined,
              tooltip: 'Personalizar Capa da Tradução',
              onTap: () => _customizeDocumentCover(doc),
            ),
            if (doc.documentType == 'anuncios') ...[
              const SizedBox(width: 6),
              ChoiceChip(
                label: Text(
                  doc.metadata['announcementMode'] == 'official_numbered'
                      ? 'Estilo: PARA AS CONGREGAÇÕES'
                      : 'Estilo: Anúncios/Unagüũ',
                  style: const TextStyle(fontSize: 11),
                ),
                selected: true,
                visualDensity: VisualDensity.compact,
                onSelected: (_) {
                  final cur = doc.metadata['announcementMode'];
                  final nextMode = cur == 'official_numbered'
                      ? 'bilingual_bullets'
                      : 'official_numbered';
                  final nextMeta = Map<String, String>.from(doc.metadata)
                    ..['announcementMode'] = nextMode;
                  setState(() {
                    _activeDoc = doc.copyWith(metadata: nextMeta);
                  });
                  unawaited(_persistActiveDoc(silent: true));
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _richBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        canRequestFocus: false,
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          child: Icon(icon, size: 17),
        ),
      ),
    );
  }

  Future<void> _pickEmojiForSegment(TranslationSegment seg) async {
    const emojis = [
      '📖',
      '🙏',
      '✨',
      '📌',
      '📝',
      '🎤',
      '🕊️',
      '🌍',
      '💬',
      '✅',
      '❤️',
      '🤝',
      '🏠',
      '⏳',
      '📅',
      '🔔',
    ];
    final chosen = await showDialog<String>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Inserir Emoji'),
        content: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final em in emojis)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => Navigator.pop(dCtx, em),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(em, style: const TextStyle(fontSize: 22)),
                ),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    final ctrl = _controllerFor(seg);
    TicunaDiacriticsBar.insertCharacter(
      ctrl,
      chosen,
      focusNode: _focusNodeFor(seg),
    );
    _onSegmentTranslationTyped(
      seg.id,
      RichFormattedEditingController.readMarkup(ctrl),
    );
  }

  Future<void> _pickImageForSegment(
    TranslationDocument doc,
    TranslationSegment seg,
  ) async {
    final files = await FilePicker.pickFiles(type: FileType.image);
    final picked = files.firstOrNull;
    if (picked == null) return;
    final bytes = await FinanceAttachmentStore.readPickedFileBytes(picked);
    if (bytes == null || bytes.isEmpty) return;
    final caption = picked.name;
    _updateSegment(
      doc,
      seg.copyWith(imageBase64: base64Encode(bytes), imageCaption: caption),
    );
  }

  Future<void> _showReferenceFilterPicker(List<String> allRefs) async {
    final chosen = await showDialog<String?>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Filtrar por Referência'),
        content: SizedBox(
          width: 420,
          height: 360,
          child: ListView(
            children: [
              ListTile(
                title: const Text('Todas as referências (Limpar filtro)'),
                selected: _listRefFilter == null,
                onTap: () => Navigator.pop(dCtx, '__CLEAR__'),
              ),
              const Divider(height: 1),
              for (final r in allRefs)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.bookmark_outline, size: 18),
                  title: Text(r),
                  selected: _listRefFilter == r,
                  onTap: () => Navigator.pop(dCtx, r),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() => _listRefFilter = chosen == '__CLEAR__' ? null : chosen);
  }

  Future<void> _showPdfStyleSettingsDialog(TranslationDocument doc) async {
    final profiles =
        ref.read(officialDocBundleStreamProvider).value?.headers ??
        const <OfficialHeaderProfile>[];
    var selStyle = doc.pdfLayoutStyleId;
    var selFont = doc.pdfBodyFontId;
    var selHeaderId = doc.headerProfileId ?? '';

    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDState) => AlertDialog(
          title: const Text('Layout & Fontes do PDF (Cartas & Atas)'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: selStyle,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Estilo Visual do PDF',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: 'clean',
                        child: Text('Padrão Direto (Esboço / Anúncio Limpo)'),
                      ),
                      for (final st in OfficialDocLayoutStyle.values)
                        DropdownMenuItem(
                          value: st.id,
                          child: Text('Cartas & Atas · ${st.name}'),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDState(() => selStyle = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: selFont,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Fonte Tipográfica (100% Ticuna Offline)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final f in OfficialDocFonts.textFonts)
                        DropdownMenuItem(
                          value: f.id,
                          child: Text(f.displayName),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDState(() => selFont = v);
                    },
                  ),
                  if (profiles.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: profiles.any((p) => p.id == selHeaderId)
                          ? selHeaderId
                          : '',
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Cabeçalho / Timbre da Congregação',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('Sem timbre de cabeçalho'),
                        ),
                        for (final p in profiles)
                          DropdownMenuItem(value: p.id, child: Text(p.label)),
                      ],
                      onChanged: (v) {
                        if (v != null) setDState(() => selHeaderId = v);
                      },
                    ),
                  ],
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
              child: const Text('Aplicar'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _activeDoc = doc.copyWith(
        pdfLayoutStyleId: selStyle,
        pdfBodyFontId: selFont,
        headerProfileId: selHeaderId.isEmpty ? null : selHeaderId,
        clearHeaderProfile: selHeaderId.isEmpty,
      );
    });
    await _persistActiveDoc(silent: true);
  }
}
