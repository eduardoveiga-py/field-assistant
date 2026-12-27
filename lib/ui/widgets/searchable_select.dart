import 'package:flutter/material.dart';

import '../../core/tag_normalizer.dart';

/// Extrai texto pesquisável legível a partir de qualquer árvore de widgets em um item de menu.
String extractSearchableWidgetText(Widget widget) {
  final buffer = StringBuffer();

  void visit(Widget node) {
    if (node is Text) {
      if (node.data != null && node.data!.isNotEmpty) {
        buffer.write(node.data);
        buffer.write(' ');
      } else if (node.textSpan != null) {
        buffer.write(node.textSpan!.toPlainText());
        buffer.write(' ');
      }
    } else if (node is RichText) {
      buffer.write(node.text.toPlainText());
      buffer.write(' ');
    } else if (node is Tooltip) {
      buffer.write(node.message ?? '');
      buffer.write(' ');
      if (node.child != null) visit(node.child!);
    } else if (node is SingleChildRenderObjectWidget && node.child != null) {
      visit(node.child!);
    } else if (node is MultiChildRenderObjectWidget) {
      for (final c in node.children) {
        visit(c);
      }
    } else if (node is ProxyWidget) {
      visit(node.child);
    } else if (node is Padding) {
      if (node.child != null) visit(node.child!);
    } else if (node is Align) {
      if (node.child != null) visit(node.child!);
    } else if (node is Container) {
      if (node.child != null) visit(node.child!);
    } else if (node is SizedBox) {
      if (node.child != null) visit(node.child!);
    } else if (node is Expanded) {
      visit(node.child);
    } else if (node is Flexible) {
      visit(node.child);
    } else if (node is Center) {
      if (node.child != null) visit(node.child!);
    } else if (node is Row) {
      for (final c in node.children) {
        visit(c);
      }
    } else if (node is Column) {
      for (final c in node.children) {
        visit(c);
      }
    } else if (node is Wrap) {
      for (final c in node.children) {
        visit(c);
      }
    } else if (node is InkWell) {
      if (node.child != null) visit(node.child!);
    } else if (node is DefaultTextStyle) {
      visit(node.child);
    } else if (node is IconTheme) {
      visit(node.child);
    } else if (node is Semantics) {
      if (node.child != null) visit(node.child!);
    }
  }

  visit(widget);
  return buffer.toString().trim();
}

String _normalizeSearchText(String input) =>
    TagNormalizer.stripAccents(input).toLowerCase().trim();

class _SearchableMenuOption<T> {
  final T? value;
  final Widget child;
  final String searchLabel;
  final bool enabled;
  final VoidCallback? onTap;

  const _SearchableMenuOption({
    required this.value,
    required this.child,
    required this.searchLabel,
    this.enabled = true,
    this.onTap,
  });
}

/// Abre o diálogo/menu de seleção tendo o campo de pesquisa como PRIMEIRO elemento no topo,
/// filtrando opções em tempo real conforme o usuário digita.
Future<({bool selected, T? value, VoidCallback? onTap})>
_showSearchablePickerDialog<T>({
  required BuildContext context,
  required List<_SearchableMenuOption<T>> options,
  T? currentValue,
  String? title,
  String searchHint = 'Pesquisar opção...',
  bool showSelectedCheck = true,
}) async {
  String query = '';
  final searchCtrl = TextEditingController();
  final searchFocus = FocusNode();

  try {
    final result =
        await showDialog<({bool selected, T? value, VoidCallback? onTap})>(
          context: context,
          builder: (dialogCtx) {
            return StatefulBuilder(
              builder: (ctx, setState) {
                final normQuery = _normalizeSearchText(query);
                final filtered = normQuery.isEmpty
                    ? options
                    : options
                          .where(
                            (opt) =>
                                _normalizeSearchText(opt.searchLabel)
                                    .contains(normQuery),
                          )
                          .toList();

                final isDark = Theme.of(ctx).brightness == Brightness.dark;
                return AlertDialog(
                  titlePadding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
                  contentPadding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title ?? 'Selecionar',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, size: 20),
                        tooltip: 'Fechar',
                        onPressed: () => Navigator.pop(dialogCtx, (
                          selected: false,
                          value: null,
                          onTap: null,
                        )),
                      ),
                    ],
                  ),
                  content: SizedBox(
                    width: 380,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // PRIMEIRO CAMPO DO MENU: campo de pesquisa ao vivo
                        TextField(
                          key: const Key('searchable_select_search_field'),
                          controller: searchCtrl,
                          focusNode: searchFocus,
                          autofocus: true,
                          onChanged: (v) => setState(() => query = v),
                          onSubmitted: (_) {
                            final firstEnabled = filtered
                                .where((o) => o.enabled)
                                .firstOrNull;
                            if (firstEnabled != null) {
                              Navigator.pop(dialogCtx, (
                                selected: true,
                                value: firstEnabled.value,
                                onTap: firstEnabled.onTap,
                              ));
                            }
                          },
                          decoration: InputDecoration(
                            hintText: searchHint,
                            prefixIcon: const Icon(Icons.search, size: 20),
                            suffixIcon: query.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear, size: 18),
                                    tooltip: 'Limpar busca',
                                    onPressed: () {
                                      searchCtrl.clear();
                                      setState(() => query = '');
                                    },
                                  )
                                : null,
                            isDense: true,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 320),
                          child: filtered.isEmpty
                              ? Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 24,
                                  ),
                                  child: Text(
                                    'Nenhuma opção encontrada para "$query".',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: isDark
                                          ? Colors.white60
                                          : Colors.black54,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                )
                              : ListView.separated(
                                  shrinkWrap: true,
                                  itemCount: filtered.length,
                                  separatorBuilder: (_, _) =>
                                      const Divider(height: 1, thickness: 0.5),
                                  itemBuilder: (itemCtx, idx) {
                                    final opt = filtered[idx];
                                    final isCurrent =
                                        showSelectedCheck &&
                                        opt.value == currentValue;
                                    return ListTile(
                                      dense: true,
                                      enabled: opt.enabled,
                                      selected: isCurrent,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      title: DefaultTextStyle.merge(
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: isCurrent
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                        ),
                                        child: opt.child,
                                      ),
                                      trailing: isCurrent
                                          ? Icon(
                                              Icons.check_rounded,
                                              size: 18,
                                              color: Theme.of(ctx)
                                                  .colorScheme
                                                  .primary,
                                            )
                                          : null,
                                      onTap: opt.enabled
                                          ? () => Navigator.pop(dialogCtx, (
                                              selected: true,
                                              value: opt.value,
                                              onTap: opt.onTap,
                                            ))
                                          : null,
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );
    return result ?? (selected: false, value: null, onTap: null);
  } finally {
    searchCtrl.dispose();
    searchFocus.dispose();
  }
}

/// Substituto pesquisável compatível com a API de `DropdownButtonFormField<T>`.
class SearchableDropdownFormField<T> extends StatelessWidget {
  final T? initialValue;
  final T? value;
  final List<DropdownMenuItem<T>>? items;
  final ValueChanged<T?>? onChanged;
  final FormFieldValidator<T>? validator;
  final InputDecoration? decoration;
  final Widget? hint;
  final Widget? disabledHint;
  final bool isExpanded;
  final bool isDense;
  final TextStyle? style;
  final Color? iconEnabledColor;
  final Widget? icon;
  final DropdownButtonBuilder? selectedItemBuilder;
  final FormFieldSetter<T>? onSaved;
  final AutovalidateMode? autovalidateMode;
  final String? menuTitle;
  final String searchHintText;
  final String Function(DropdownMenuItem<T> item)? searchLabelBuilder;

  const SearchableDropdownFormField({
    super.key,
    this.initialValue,
    this.value,
    required this.items,
    required this.onChanged,
    this.validator,
    this.onSaved,
    this.autovalidateMode,
    this.selectedItemBuilder,
    this.decoration,
    this.hint,
    this.disabledHint,
    this.isExpanded = true,
    this.isDense = true,
    this.style,
    this.iconEnabledColor,
    this.icon,
    this.menuTitle,
    this.searchHintText = 'Pesquisar opção...',
    this.searchLabelBuilder,
  });

  T? get _effectiveValue => value ?? initialValue;

  @override
  Widget build(BuildContext context) {
    final allItems = items ?? const [];
    final current = _effectiveValue;
    final matchingIdx = allItems.indexWhere((i) => i.value == current);
    final matchingItem = matchingIdx >= 0 ? allItems[matchingIdx] : null;
    final effDecoration = (decoration ?? const InputDecoration()).copyWith(
      isDense: decoration?.isDense ?? isDense,
    );
    final isEnabled = onChanged != null && allItems.isNotEmpty;

    return FormField<T>(
      key: ValueKey('searchable_form_field_$current'),
      initialValue: current,
      validator: validator,
      onSaved: onSaved,
      autovalidateMode: autovalidateMode,
      builder: (field) {
        final effectiveCurrent = field.value ?? current;
        final matchedIdx = allItems.indexWhere(
          (i) => i.value == effectiveCurrent,
        );
        final matched =
            (matchedIdx >= 0 ? allItems[matchedIdx] : null) ?? matchingItem;
        final effectiveIdx = matchedIdx >= 0 ? matchedIdx : matchingIdx;

        Widget displayChild;
        if (!isEnabled && disabledHint != null) {
          displayChild = disabledHint!;
        } else if (matched != null) {
          if (selectedItemBuilder != null && effectiveIdx >= 0) {
            final built = selectedItemBuilder!(context);
            displayChild = effectiveIdx < built.length
                ? built[effectiveIdx]
                : matched.child;
          } else {
            displayChild = matched.child;
          }
        } else if (hint != null) {
          displayChild = DefaultTextStyle.merge(
            style: TextStyle(color: Theme.of(context).hintColor),
            child: hint!,
          );
        } else {
          displayChild = Text(
            decoration?.hintText ?? 'Selecionar...',
            style: TextStyle(color: Theme.of(context).hintColor),
            overflow: TextOverflow.ellipsis,
          );
        }

        return InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: !isEnabled
              ? null
              : () async {
                  final opts = allItems
                      .map(
                        (item) => _SearchableMenuOption<T>(
                          value: item.value,
                          child: item.child,
                          enabled: item.enabled,
                          onTap: item.onTap,
                          searchLabel:
                              searchLabelBuilder?.call(item) ??
                              extractSearchableWidgetText(item.child),
                        ),
                      )
                      .toList();
                  final res = await _showSearchablePickerDialog<T>(
                    context: context,
                    options: opts,
                    currentValue: effectiveCurrent,
                    title:
                        menuTitle ?? decoration?.labelText ?? 'Escolher opção',
                    searchHint: searchHintText,
                  );
                  if (res.selected) {
                    res.onTap?.call();
                    field.didChange(res.value);
                    onChanged?.call(res.value);
                  }
                },
          child: InputDecorator(
            decoration: effDecoration.copyWith(errorText: field.errorText),
            isEmpty: matched == null && hint == null,
            child: Row(
              children: [
                if (isExpanded)
                  Expanded(
                    child: DefaultTextStyle.merge(
                      style: style ?? const TextStyle(fontSize: 14),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      child: displayChild,
                    ),
                  )
                else
                  DefaultTextStyle.merge(
                    style: style ?? const TextStyle(fontSize: 14),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    child: displayChild,
                  ),
                const SizedBox(width: 4),
                icon ??
                    Icon(
                      Icons.arrow_drop_down,
                      color: isEnabled
                          ? iconEnabledColor
                          : Theme.of(context).disabledColor,
                    ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Substituto pesquisável compatível com a API de `DropdownButton<T>`.
class SearchableDropdownButton<T> extends StatelessWidget {
  final T? value;
  final List<DropdownMenuItem<T>>? items;
  final ValueChanged<T?>? onChanged;
  final Widget? hint;
  final Widget? disabledHint;
  final Widget? underline;
  final Widget? icon;
  final Color? iconEnabledColor;
  final double iconSize;
  final bool isDense;
  final bool isExpanded;
  final TextStyle? style;
  final DropdownButtonBuilder? selectedItemBuilder;
  final EdgeInsetsGeometry? padding;
  final String? menuTitle;
  final String searchHintText;

  const SearchableDropdownButton({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.hint,
    this.disabledHint,
    this.underline,
    this.icon,
    this.iconEnabledColor,
    this.iconSize = 24.0,
    this.isDense = false,
    this.isExpanded = false,
    this.style,
    this.selectedItemBuilder,
    this.padding,
    this.menuTitle,
    this.searchHintText = 'Pesquisar opção...',
  });

  @override
  Widget build(BuildContext context) {
    final allItems = items ?? const [];
    final isEnabled = onChanged != null && allItems.isNotEmpty;
    final selectedIdx = allItems.indexWhere((i) => i.value == value);

    Widget displayWidget;
    if (!isEnabled && disabledHint != null) {
      displayWidget = disabledHint!;
    } else if (selectedIdx >= 0) {
      if (selectedItemBuilder != null) {
        final built = selectedItemBuilder!(context);
        displayWidget = selectedIdx < built.length
            ? built[selectedIdx]
            : allItems[selectedIdx].child;
      } else {
        displayWidget = allItems[selectedIdx].child;
      }
    } else {
      displayWidget = hint ?? const Text('Selecionar...');
    }

    final row = Row(
      mainAxisSize: isExpanded ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (isExpanded)
          Expanded(
            child: DefaultTextStyle.merge(
              style: style,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              child: displayWidget,
            ),
          )
        else
          DefaultTextStyle.merge(
            style: style,
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
            child: displayWidget,
          ),
        const SizedBox(width: 2),
        icon ??
            Icon(
              Icons.arrow_drop_down,
              size: iconSize,
              color: isEnabled
                  ? iconEnabledColor
                  : Theme.of(context).disabledColor,
            ),
      ],
    );

    final effectiveUnderline =
        underline ??
        Container(height: 1.0, color: Theme.of(context).dividerColor);

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: !isEnabled
          ? null
          : () async {
              final opts = allItems
                  .map(
                    (item) => _SearchableMenuOption<T>(
                      value: item.value,
                      child: item.child,
                      enabled: item.enabled,
                      onTap: item.onTap,
                      searchLabel: extractSearchableWidgetText(item.child),
                    ),
                  )
                  .toList();
              final res = await _showSearchablePickerDialog<T>(
                context: context,
                options: opts,
                currentValue: value,
                title: menuTitle ?? 'Escolher opção',
                searchHint: searchHintText,
              );
              if (res.selected) {
                res.onTap?.call();
                onChanged?.call(res.value);
              }
            },
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: isDense ? 32 : 40),
        child: Stack(
          alignment: Alignment.centerLeft,
          children: [
            Padding(
              padding:
                  padding ??
                  EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: isDense ? 4 : 8,
                  ),
              child: row,
            ),
            Positioned(left: 0, right: 0, bottom: 0, child: effectiveUnderline),
          ],
        ),
      ),
    );
  }
}

/// Substituto pesquisável compatível com a API de `PopupMenuButton<T>`,
/// exibindo campo de pesquisa como primeira linha do menu ao abrir.
class SearchablePopupMenuButton<T> extends StatelessWidget {
  final PopupMenuItemBuilder<T> itemBuilder;
  final T? initialValue;
  final PopupMenuItemSelected<T>? onSelected;
  final PopupMenuCanceled? onCanceled;
  final VoidCallback? onOpened;
  final String? tooltip;
  final Widget? icon;
  final double? iconSize;
  final Widget? child;
  final EdgeInsetsGeometry padding;
  final BoxConstraints? constraints;
  final bool enabled;
  final Offset offset;
  final ShapeBorder? shape;
  final PopupMenuPosition? position;
  final String searchHintText;
  final String? menuTitle;
  final ButtonStyle? style;

  const SearchablePopupMenuButton({
    super.key,
    required this.itemBuilder,
    this.initialValue,
    this.onSelected,
    this.onCanceled,
    this.onOpened,
    this.tooltip,
    this.icon,
    this.iconSize,
    this.child,
    this.padding = const EdgeInsets.all(8.0),
    this.constraints,
    this.enabled = true,
    this.offset = Offset.zero,
    this.shape,
    this.position,
    this.searchHintText = 'Pesquisar opção...',
    this.menuTitle,
    this.style,
  });

  Future<void> _openSearchableMenu(BuildContext context) async {
    onOpened?.call();
    final entries = itemBuilder(context);
    final opts = <_SearchableMenuOption<T>>[];
    for (final entry in entries) {
      if (entry is PopupMenuItem<T>) {
        final itemWidget = entry.child ?? Text('${entry.value}');
        opts.add(
          _SearchableMenuOption<T>(
            value: entry.value,
            child: itemWidget,
            enabled: entry.enabled,
            onTap: entry.onTap,
            searchLabel: extractSearchableWidgetText(itemWidget),
          ),
        );
      } else if (entry is CheckedPopupMenuItem<T>) {
        final itemWidget = entry.child ?? Text('${entry.value}');
        opts.add(
          _SearchableMenuOption<T>(
            value: entry.value,
            child: itemWidget,
            enabled: entry.enabled,
            onTap: entry.onTap,
            searchLabel: extractSearchableWidgetText(itemWidget),
          ),
        );
      }
    }

    final res = await _showSearchablePickerDialog<T>(
      context: context,
      options: opts,
      currentValue: initialValue,
      title: menuTitle ?? tooltip ?? 'Selecionar ação / opção',
      searchHint: searchHintText,
      showSelectedCheck: initialValue != null,
    );

    if (res.selected) {
      res.onTap?.call();
      if (res.value is T) {
        onSelected?.call(res.value as T);
      }
    } else {
      onCanceled?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (child != null) {
      Widget inner = InkWell(
        onTap: enabled ? () => _openSearchableMenu(context) : null,
        borderRadius: BorderRadius.circular(8),
        child: child,
      );
      if (constraints != null) {
        inner = ConstrainedBox(constraints: constraints!, child: inner);
      }
      if (tooltip != null && tooltip!.isNotEmpty) {
        inner = Tooltip(message: tooltip!, child: inner);
      }
      return inner;
    }

    return IconButton(
      icon: icon ?? const Icon(Icons.more_vert),
      iconSize: iconSize,
      padding: padding,
      constraints: constraints,
      style: style,
      tooltip: tooltip,
      onPressed: enabled ? () => _openSearchableMenu(context) : null,
    );
  }
}
