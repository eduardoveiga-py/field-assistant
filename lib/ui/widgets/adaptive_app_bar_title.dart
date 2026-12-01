import 'package:flutter/material.dart';

/// Título adaptativo de AppBar com marcação semântica de cabeçalho para VoiceOver/TalkBack
/// e redução proporcional via [FittedBox] para evitar overflow/truncamento em iPhones `<375pt`
/// ou sob Dynamic Type elevado.
class AdaptiveAppBarTitle extends StatelessWidget {
  final String text;
  final TextStyle? style;

  const AdaptiveAppBarTitle(this.text, {super.key, this.style});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(text, style: style),
      ),
    );
  }
}
