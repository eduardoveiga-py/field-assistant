import 'package:flutter/services.dart';

import 'finance_models.dart';

/// Máscara monetária brasileira (`0,00`, `1.250,40`) com proteção contra
/// digitação parcial, ponto decimal US (`166.80` -> `166,80`), colagem com
/// `R$` e zero multiplicação acidental por 100x.
class BrazilCurrencyInputFormatter extends TextInputFormatter {
  final bool allowNegative;

  const BrazilCurrencyInputFormatter({this.allowNegative = false});

  /// Formata centavos inteiros para exibição no campo (`125040` -> `1.250,40`).
  static String formatCentsForInput(int cents) {
    final negative = cents < 0;
    final abs = cents.abs();
    final integerPart = abs ~/ 100;
    final decPart = (abs % 100).toString().padLeft(2, '0');
    final intStr = integerPart.toString();
    final buf = StringBuffer();
    for (var i = 0; i < intStr.length; i++) {
      final posFromEnd = intStr.length - i;
      buf.write(intStr[i]);
      if (posFromEnd > 1 && posFromEnd % 3 == 1) {
        buf.write('.');
      }
    }
    return '${negative ? '-' : ''}$buf,$decPart';
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final raw = newValue.text;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }

    final isNeg = allowNegative && trimmed.startsWith('-');
    if (allowNegative && trimmed == '-') {
      return const TextEditingValue(
        text: '-',
        selection: TextSelection.collapsed(offset: 1),
      );
    }

    // Colagem ou entrada completa com separador decimal explícito (ex: "166.80", "1.250,40", "320,50", "R$ 50,00")
    // Detecta quando o texto saltou mais de 1 caractere ou veio sem máscara prévia.
    final deltaLen = (newValue.text.length - oldValue.text.length).abs();
    final oldDigits = oldValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    final newDigits = raw.replaceAll(RegExp(r'[^0-9]'), '');

    final looksLikeFormattedPaste =
        deltaLen > 1 &&
        (trimmed.contains(',') ||
            trimmed.contains('.') ||
            trimmed.contains('R\$'));

    int cents;
    if (looksLikeFormattedPaste) {
      cents = FinanceFormatters.parseCents(trimmed).abs();
    } else if (oldValue.text.isEmpty &&
        deltaLen > 1 &&
        !trimmed.contains(',') &&
        !trimmed.contains('.')) {
      // Entrada direta programática ou colagem de inteiro puro (ex: "250") -> R$ 250,00
      cents = (int.tryParse(newDigits) ?? 0) * 100;
    } else {
      // Digitação incremental (ou backspace) estilo banco BR (deslocamento por centavos)
      if (newDigits.isEmpty) {
        return isNeg
            ? const TextEditingValue(
                text: '-',
                selection: TextSelection.collapsed(offset: 1),
              )
            : const TextEditingValue(
                text: '',
                selection: TextSelection.collapsed(offset: 0),
              );
      }
      // Se usuário apenas digitou ',' ou '.' sobre uma máscara já formatada, preserva valor anterior
      if (newDigits == oldDigits &&
          (raw.endsWith(',') || raw.endsWith('.')) &&
          oldValue.text.contains(',')) {
        return oldValue;
      }
      // Limite seguro de 999.999.999,99 (11 dígitos)
      final cappedDigits = newDigits.length > 11
          ? newDigits.substring(0, 11)
          : newDigits;
      cents = int.tryParse(cappedDigits) ?? 0;
    }

    final formatted = formatCentsForInput(isNeg ? -cents : cents);
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}
