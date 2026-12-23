import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/app_theme.dart';

/// Controller for toggling and observing visibility of a [CollapsibleFilterHeader].
class CollapsibleFilterController extends ChangeNotifier {
  CollapsibleFilterController({bool initiallyVisible = true})
    : _visible = initiallyVisible;

  bool _visible;
  bool _manuallyHidden = false;
  double _accumulatedDelta = 0.0;

  bool get visible => _visible;
  bool get manuallyHidden => _manuallyHidden;

  void show({bool clearManual = true}) {
    final changed = !_visible || (clearManual && _manuallyHidden);
    _visible = true;
    if (clearManual) _manuallyHidden = false;
    _accumulatedDelta = 0.0;
    if (changed) notifyListeners();
  }

  void hide({bool manual = false}) {
    final changed = _visible || (manual && !_manuallyHidden);
    _visible = false;
    if (manual) _manuallyHidden = true;
    _accumulatedDelta = 0.0;
    if (changed) notifyListeners();
  }

  void toggle() {
    if (_visible) {
      hide(manual: true);
    } else {
      show(clearManual: true);
    }
  }

  /// Processes vertical [ScrollNotification] events with hysteresis so small
  /// bounces or horizontal chip scrolling never flicker the filter bar.
  bool handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    // Ignore nested tiny scrollables (e.g. dropdown menus or textfields) only
    // when depth > 1 wouldn't break TabBarView children — we check viewport size.
    final pixels = notification.metrics.pixels;

    if (pixels <= 8 && !_manuallyHidden) {
      _accumulatedDelta = 0.0;
      if (!_visible) {
        _visible = true;
        notifyListeners();
      }
      return false;
    }

    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta;
      if (delta == null || delta == 0) return false;

      // Reset accumulator on direction reversal.
      if ((delta > 0 && _accumulatedDelta < 0) ||
          (delta < 0 && _accumulatedDelta > 0)) {
        _accumulatedDelta = 0.0;
      }
      _accumulatedDelta += delta;

      if (_accumulatedDelta > 20 && _visible) {
        _visible = false;
        _accumulatedDelta = 0.0;
        notifyListeners();
      } else if (_accumulatedDelta < -12 && !_visible && !_manuallyHidden) {
        _visible = true;
        _accumulatedDelta = 0.0;
        notifyListeners();
      }
    } else if (notification is UserScrollNotification) {
      if (notification.direction == ScrollDirection.forward &&
          !_visible &&
          !_manuallyHidden &&
          pixels > 8) {
        _visible = true;
        _accumulatedDelta = 0.0;
        notifyListeners();
      }
    }
    return false;
  }
}

/// Compact AppBar/toolbar button that toggles a [CollapsibleFilterController].
class FilterVisibilityToggleButton extends StatelessWidget {
  const FilterVisibilityToggleButton({
    super.key,
    required this.controller,
    this.hasActiveFilters = false,
    this.showLabel = false,
  });

  final CollapsibleFilterController controller;
  final bool hasActiveFilters;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final visible = controller.visible;
        final tooltip = visible
            ? 'Ocultar pesquisa e filtros'
            : 'Mostrar pesquisa e filtros';
        final icon = visible
            ? Icons.filter_list_off_rounded
            : Icons.filter_list_rounded;
        final accent = AppTheme.primaryColor(context);

        Widget iconWidget = Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(
              icon,
              size: 20,
              color: !visible && hasActiveFilters ? accent : null,
            ),
            if (!visible && hasActiveFilters)
              Positioned(
                right: -2,
                top: -2,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: accent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        );

        if (showLabel) {
          return TextButton.icon(
            key: const ValueKey('btn_toggle_filters'),
            onPressed: controller.toggle,
            icon: iconWidget,
            label: Text(
              visible
                  ? 'Ocultar filtros'
                  : (hasActiveFilters ? 'Filtros ativos' : 'Mostrar filtros'),
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 32),
            ),
          );
        }

        return IconButton(
          key: const ValueKey('btn_toggle_filters'),
          onPressed: controller.toggle,
          tooltip: tooltip,
          icon: iconWidget,
        );
      },
    );
  }
}

/// Wraps a fixed search/filter [header] above a scrollable [child] so that:
/// - Scrolling down smoothly collapses [header] to reclaim reading space.
/// - Scrolling up smoothly reveals [header] again (unless manually hidden).
/// - A discreet toggle button lets the user explicitly hide or show [header]
///   at any time, including showing an active-filter indicator when collapsed.
class CollapsibleFilterHeader extends StatefulWidget {
  const CollapsibleFilterHeader({
    super.key,
    required this.header,
    required this.child,
    this.controller,
    this.hasActiveFilters = false,
    this.activeFilterSummary,
    this.showToggleStrip = true,
    this.initiallyVisible = true,
  });

  final Widget header;
  final Widget child;
  final CollapsibleFilterController? controller;
  final bool hasActiveFilters;
  final String? activeFilterSummary;
  final bool showToggleStrip;
  final bool initiallyVisible;

  @override
  State<CollapsibleFilterHeader> createState() =>
      _CollapsibleFilterHeaderState();
}

class _CollapsibleFilterHeaderState extends State<CollapsibleFilterHeader>
    with SingleTickerProviderStateMixin {
  late CollapsibleFilterController _controller;
  bool _ownsController = false;

  @override
  void initState() {
    super.initState();
    if (widget.controller != null) {
      _controller = widget.controller!;
    } else {
      _controller = CollapsibleFilterController(
        initiallyVisible: widget.initiallyVisible,
      );
      _ownsController = true;
    }
  }

  @override
  void didUpdateWidget(covariant CollapsibleFilterHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (_ownsController) {
        _controller.dispose();
        _ownsController = false;
      }
      if (widget.controller != null) {
        _controller = widget.controller!;
      } else {
        _controller = CollapsibleFilterController(
          initiallyVisible: widget.initiallyVisible,
        );
        _ownsController = true;
      }
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final duration = disableAnim
        ? Duration.zero
        : const Duration(milliseconds: 220);

    return Column(
      children: [
        ListenableBuilder(
          listenable: _controller,
          builder: (context, _) {
            final visible = _controller.visible;
            final isDark = AppTheme.isDark(context);
            final accent = AppTheme.primaryColor(context);
            final borderColor = AppTheme.subtleBorder(context);

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRect(
                  child: AnimatedSize(
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: visible
                        ? widget.header
                        : const SizedBox(width: double.infinity, height: 0),
                  ),
                ),
                if (widget.showToggleStrip)
                  Material(
                    color: isDark
                        ? AppTheme.darkRailSurface.withValues(alpha: 0.72)
                        : AppTheme.lightRailSurface.withValues(alpha: 0.85),
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: borderColor, width: 0.7),
                        ),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 2,
                      ),
                      child: Row(
                        children: [
                          if (!visible && widget.hasActiveFilters)
                            Expanded(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: accent,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      widget.activeFilterSummary ??
                                          'Filtros ativos',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: accent,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else if (!visible)
                            Expanded(
                              child: Text(
                                'Pesquisa e filtros ocultos',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary(context),
                                ),
                              ),
                            )
                          else
                            const Spacer(),
                          const SizedBox(width: 8),
                          Flexible(
                            fit: FlexFit.loose,
                            child: InkWell(
                              key: const ValueKey('btn_toggle_filters'),
                              borderRadius: BorderRadius.circular(14),
                              onTap: _controller.toggle,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      visible
                                          ? Icons.keyboard_arrow_up_rounded
                                          : Icons.search_rounded,
                                      size: 16,
                                      color: visible
                                          ? AppTheme.textSecondary(context)
                                          : accent,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        visible
                                            ? 'Ocultar filtros'
                                            : 'Mostrar busca e filtros',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: visible
                                              ? AppTheme.textSecondary(context)
                                              : accent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: _controller.handleScrollNotification,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}
