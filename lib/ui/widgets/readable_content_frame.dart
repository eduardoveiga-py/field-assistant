import 'package:flutter/material.dart';

/// Centers and constrains content width on wide iPad/Web screens to maintain
/// an optimal reading measure without changing mobile layouts.
class ReadableContentFrame extends StatelessWidget {
  const ReadableContentFrame({
    super.key,
    required this.child,
    this.maxWidth = 860,
    this.padding = EdgeInsets.zero,
    this.alignment = Alignment.topCenter,
  });

  final Widget child;
  final double maxWidth;
  final EdgeInsetsGeometry padding;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: alignment,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}
