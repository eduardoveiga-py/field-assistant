import 'package:flutter/material.dart';

import '../../../core/app_theme.dart';
import '../../../core/tag_normalizer.dart';

/// Seletor múltiplo de tags com campo de pesquisa no topo e escolha livre de
/// quantas tags o usuário desejar (estilo `<option>` múltiplo pesquisável).
class MultiTagFilterButton extends StatelessWidget {
  final List<String> availableTags;
  final Set<String> selectedTags;
  final ValueChanged<Set<String>> onChanged;
  final bool matchAllTags;
  final ValueChanged<bool>? onMatchAllChanged;
  final String label;

  const MultiTagFilterButton({
    super.key,
    required this.availableTags,
    required this.selectedTags,
    required this.onChanged,
    this.matchAllTags = false,
    this.onMatchAllChanged,
    this.label = 'Filtrar por Tags',
  });

  static String _searchFold(String raw) {
    final normalized = TagNormalizer.normalize(raw);
    return normalized.replaceAll('-', ' ');
  }

  Future<void> _openDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _MultiTagFilterDialog(
        availableTags: availableTags,
        initialSelection: selectedTags,
        initialMatchAll: matchAllTags,
        onChanged: onChanged,
        onMatchAllChanged: onMatchAllChanged,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = AppTheme.primaryColor(context);
    final hasSelection = selectedTags.isNotEmpty;
    final summary = selectedTags.isEmpty
        ? label
        : selectedTags.length == 1
        ? '#${selectedTags.first}'
        : '${selectedTags.length} tags';

    return InkWell(
      onTap: () => _openDialog(context),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: hasSelection
              ? primary.withValues(alpha: isDark ? 0.22 : 0.12)
              : (isDark ? const Color(0xFF151E32) : const Color(0xFFF1F5F9)),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: hasSelection
                ? primary.withValues(alpha: 0.55)
                : (isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : const Color(0xFFE2E8F0)),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.sell_outlined,
              size: 15,
              color: hasSelection
                  ? primary
                  : (isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF475569)),
            ),
            const SizedBox(width: 6),
            Text(
              summary,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: hasSelection ? FontWeight.w700 : FontWeight.w600,
                color: hasSelection
                    ? primary
                    : (isDark
                          ? const Color(0xFFE2E8F0)
                          : const Color(0xFF1E293B)),
              ),
            ),
            const SizedBox(width: 3),
            Icon(
              Icons.arrow_drop_down,
              size: 18,
              color: hasSelection ? primary : Colors.grey,
            ),
          ],
        ),
      ),
    );
  }
}

class _MultiTagFilterDialog extends StatefulWidget {
  final List<String> availableTags;
  final Set<String> initialSelection;
  final bool initialMatchAll;
  final ValueChanged<Set<String>> onChanged;
  final ValueChanged<bool>? onMatchAllChanged;

  const _MultiTagFilterDialog({
    required this.availableTags,
    required this.initialSelection,
    required this.initialMatchAll,
    required this.onChanged,
    this.onMatchAllChanged,
  });

  @override
  State<_MultiTagFilterDialog> createState() => _MultiTagFilterDialogState();
}

class _MultiTagFilterDialogState extends State<_MultiTagFilterDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  late final List<String> _sortedTags;
  late Set<String> _workingSelection;
  late bool _workingMatchAll;

  @override
  void initState() {
    super.initState();
    _sortedTags = widget.availableTags.toSet().toList()..sort();
    _workingSelection = Set<String>.from(widget.initialSelection);
    _workingMatchAll = widget.initialMatchAll;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _updateSelection(Set<String> next) {
    setState(() => _workingSelection = next);
    widget.onChanged(Set<String>.from(next));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = AppTheme.primaryColor(context);
    final q = MultiTagFilterButton._searchFold(_searchCtrl.text);
    final filtered = _sortedTags.where((tag) {
      if (q.isEmpty) return true;
      final folded = MultiTagFilterButton._searchFold(tag);
      return folded.contains(q) || tag.toLowerCase().contains(q);
    }).toList();

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 6),
              child: Row(
                children: [
                  Icon(Icons.sell_outlined, size: 19, color: primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _workingSelection.isEmpty
                          ? 'Selecionar Tags'
                          : 'Tags Selecionadas (${_workingSelection.length})',
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (_workingSelection.isNotEmpty)
                    TextButton(
                      key: const Key('btn_tag_filter_clear_all'),
                      onPressed: () => _updateSelection(<String>{}),
                      child: const Text('Limpar'),
                    ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
              child: TextField(
                key: const Key('input_multitag_filter_search'),
                controller: _searchCtrl,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Pesquisar tag...',
                  prefixIcon: const Icon(Icons.search, size: 19),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 17),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() {});
                          },
                        )
                      : null,
                  isDense: true,
                  filled: true,
                  fillColor: isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFF1F5F9),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            if (widget.onMatchAllChanged != null &&
                _workingSelection.length >= 2)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'Combinar:',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    ChoiceChip(
                      key: const Key('chip_tag_mode_any'),
                      label: const Text(
                        'Qualquer tag',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      selected: !_workingMatchAll,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) {
                        setState(() => _workingMatchAll = false);
                        widget.onMatchAllChanged?.call(false);
                      },
                    ),
                    ChoiceChip(
                      key: const Key('chip_tag_mode_all'),
                      label: const Text(
                        'Todas as tags',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      selected: _workingMatchAll,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) {
                        setState(() => _workingMatchAll = true);
                        widget.onMatchAllChanged?.call(true);
                      },
                    ),
                  ],
                ),
              ),
            const Divider(height: 1),
            Flexible(
              child: filtered.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Text(
                        _sortedTags.isEmpty
                            ? 'Nenhuma tag cadastrada ainda.'
                            : 'Nenhuma tag corresponde à pesquisa.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.grey),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: filtered.length,
                      itemBuilder: (_, idx) {
                        final tag = filtered[idx];
                        final checked = _workingSelection.contains(tag);
                        return CheckboxListTile(
                          key: Key('chk_filter_tag_$tag'),
                          dense: true,
                          value: checked,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(
                            '#$tag',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: checked
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          onChanged: (val) {
                            final next = Set<String>.from(_workingSelection);
                            if (val == true) {
                              next.add(tag);
                            } else {
                              next.remove(tag);
                            }
                            _updateSelection(next);
                          },
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
              child: Row(
                children: [
                  Text(
                    '${filtered.length} tag(s)',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const Spacer(),
                  FilledButton(
                    key: const Key('btn_tag_filter_done'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      _workingSelection.isEmpty
                          ? 'Fechar'
                          : 'Aplicar (${_workingSelection.length})',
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
