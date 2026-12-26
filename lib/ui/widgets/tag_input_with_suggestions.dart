import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_logger.dart';
import '../../core/app_theme.dart';
import '../../core/tag_normalization_service.dart';
import '../../core/tag_normalizer.dart';
import '../providers.dart';

/// Campo padronizado de entrada de tags com sugestões clicáveis baseadas em todas
/// as tags já cadastradas no app e normalização instantânea:
/// minúsculas, sem acentos, sem espaços e hífen no lugar de espaços.
class TagInputWithSuggestions extends StatefulWidget {
  /// Tags selecionadas no modo callback. Se omitido e [tagsTextController] for
  /// fornecido, sincroniza diretamente com a string separada por vírgulas do controller.
  final List<String>? selectedTags;
  final ValueChanged<List<String>>? onTagsChanged;
  final TextEditingController? tagsTextController;

  /// Sugestões explícitas adicionais ou específicas da tela; mescladas com as tags do banco.
  final List<String> extraSuggestions;

  /// Callback opcional acionado quando uma nova tag é adicionada (ex.: registrar em ResearchTags).
  final FutureOr<void> Function(String normalizedTag)? onTagAdded;

  final String labelText;
  final String hintText;
  final Color? accentColor;
  final int maxSuggestionsShown;
  final bool showSelectedChips;

  const TagInputWithSuggestions({
    super.key,
    this.selectedTags,
    this.onTagsChanged,
    this.tagsTextController,
    this.extraSuggestions = const [],
    this.onTagAdded,
    this.labelText = 'Tags / Etiquetas',
    this.hintText = 'Digite ou toque em uma sugestão abaixo...',
    this.accentColor,
    this.maxSuggestionsShown = 18,
    this.showSelectedChips = true,
  });

  @override
  State<TagInputWithSuggestions> createState() =>
      _TagInputWithSuggestionsState();
}

class _TagInputWithSuggestionsState extends State<TagInputWithSuggestions> {
  final TextEditingController _entryCtrl = TextEditingController();
  List<String> _registeredSuggestions = const [];
  bool _loadingSuggestions = false;

  @override
  void initState() {
    super.initState();
    _entryCtrl.addListener(_onInputChanged);
    widget.tagsTextController?.addListener(_onExternalControllerChanged);
    unawaited(_loadRegisteredSuggestions());
  }

  @override
  void didUpdateWidget(covariant TagInputWithSuggestions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tagsTextController != widget.tagsTextController) {
      oldWidget.tagsTextController?.removeListener(
        _onExternalControllerChanged,
      );
      widget.tagsTextController?.addListener(_onExternalControllerChanged);
    }
    if (oldWidget.extraSuggestions != widget.extraSuggestions) {
      _mergeExtras(widget.extraSuggestions);
    }
  }

  @override
  void dispose() {
    widget.tagsTextController?.removeListener(_onExternalControllerChanged);
    _entryCtrl.removeListener(_onInputChanged);
    _entryCtrl.dispose();
    super.dispose();
  }

  void _onInputChanged() {
    if (mounted) setState(() {});
  }

  void _onExternalControllerChanged() {
    if (mounted) setState(() {});
  }

  void _mergeExtras(List<String> extras) {
    if (extras.isEmpty) return;
    final seen = <String>{..._registeredSuggestions};
    final merged = List<String>.from(_registeredSuggestions);
    for (final raw in extras) {
      final norm = TagNormalizer.normalize(raw);
      if (norm.isNotEmpty && !norm.startsWith('research:') && seen.add(norm)) {
        merged.add(norm);
      }
    }
    if (mounted) {
      setState(() => _registeredSuggestions = merged);
    }
  }

  Future<void> _loadRegisteredSuggestions() async {
    if (_loadingSuggestions) return;
    _loadingSuggestions = true;
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      final db = container.read(databaseProvider);
      final tags = await TagNormalizationService.collectAllRegisteredTags(
        db,
        extraSuggestions: widget.extraSuggestions,
      );
      if (mounted) {
        setState(() => _registeredSuggestions = tags);
      }
    } catch (e, st) {
      AppLogger.debug(
        'Sugestões globais de tags indisponíveis fora do ProviderScope',
        e,
        st,
      );
      _mergeExtras(widget.extraSuggestions);
    } finally {
      _loadingSuggestions = false;
    }
  }

  List<String> get _currentTags {
    if (widget.selectedTags != null) {
      return widget.selectedTags!
          .map((t) => TagNormalizer.normalize(t))
          .where((t) => t.isNotEmpty)
          .toList();
    }
    final ctrl = widget.tagsTextController;
    if (ctrl != null) {
      return TagNormalizer.parseAndNormalize(ctrl.text);
    }
    return const [];
  }

  void _commitTags(List<String> next) {
    final normalized = TagNormalizer.normalizeList(next);
    if (widget.tagsTextController != null) {
      final formatted = normalized.join(', ');
      if (widget.tagsTextController!.text != formatted) {
        widget.tagsTextController!.text = formatted;
      }
    }
    widget.onTagsChanged?.call(normalized);
    if (mounted) setState(() {});
  }

  Future<void> _addRawInput([String? explicitValue]) async {
    final raw = explicitValue ?? _entryCtrl.text;
    final parsed = TagNormalizer.parseAndNormalize(raw);
    if (parsed.isEmpty) {
      _entryCtrl.clear();
      return;
    }
    final next = List<String>.from(_currentTags);
    for (final tag in parsed) {
      if (!next.contains(tag)) {
        next.add(tag);
        await widget.onTagAdded?.call(tag);
      }
      if (!_registeredSuggestions.contains(tag) &&
          !tag.startsWith('research:')) {
        _registeredSuggestions = [tag, ..._registeredSuggestions];
      }
    }
    _entryCtrl.clear();
    _commitTags(next);
  }

  Future<void> _addSuggestion(String tag) async {
    final norm = TagNormalizer.normalize(tag);
    if (norm.isEmpty) return;
    final next = List<String>.from(_currentTags);
    if (!next.contains(norm)) {
      next.add(norm);
      await widget.onTagAdded?.call(norm);
    }
    _entryCtrl.clear();
    _commitTags(next);
  }

  void _removeTag(String tag) {
    final next = List<String>.from(_currentTags)..remove(tag);
    _commitTags(next);
  }

  @override
  Widget build(BuildContext context) {
    final activeColor = widget.accentColor ?? AppTheme.primaryBlue;
    final current = _currentTags;
    final queryNorm = TagNormalizer.normalize(_entryCtrl.text);
    final rawTyped = _entryCtrl.text.trim();
    final previewNorm = TagNormalizer.normalize(rawTyped);

    final available = _registeredSuggestions
        .where(
          (t) =>
              !current.contains(t) &&
              (queryNorm.isEmpty || t.contains(queryNorm)),
        )
        .take(widget.maxSuggestionsShown)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showSelectedChips && current.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: current.map((tag) {
              return Chip(
                label: Text('#$tag', style: const TextStyle(fontSize: 11.5)),
                deleteIcon: const Icon(Icons.close, size: 15),
                visualDensity: VisualDensity.compact,
                backgroundColor: activeColor.withValues(alpha: 0.12),
                side: BorderSide(color: activeColor.withValues(alpha: 0.3)),
                onDeleted: () => _removeTag(tag),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _entryCtrl,
                decoration: InputDecoration(
                  labelText: widget.labelText,
                  hintText: widget.hintText,
                  prefixIcon: const Icon(Icons.tag, size: 18),
                  isDense: true,
                  helperText:
                      rawTyped.isNotEmpty &&
                          previewNorm.isNotEmpty &&
                          previewNorm != rawTyped
                      ? 'Padrão salvo: #$previewNorm'
                      : null,
                  helperStyle: TextStyle(fontSize: 11, color: activeColor),
                ),
                onSubmitted: (val) => unawaited(_addRawInput(val)),
              ),
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: 'Adicionar tag padronizada',
              icon: Icon(Icons.add_circle, color: activeColor, size: 28),
              onPressed: () => unawaited(_addRawInput()),
            ),
          ],
        ),
        if (available.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Sugestões (toque para adicionar):',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFF94A3B8)
                  : AppTheme.textMuted,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: available.map((tag) {
              return ActionChip(
                avatar: Icon(Icons.add, size: 14, color: activeColor),
                label: Text('#$tag', style: const TextStyle(fontSize: 11)),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                onPressed: () => unawaited(_addSuggestion(tag)),
              );
            }).toList(),
          ),
        ],
      ],
    );
  }
}
