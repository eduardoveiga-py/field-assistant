/// Utilitário canônico de padronização de tags/etiquetas em todo o Field Assistant.
///
/// Regra oficial:
/// - Tudo minúsculo (`lowercase`)
/// - Sem acentos ou diacríticos combinantes
/// - Sem espaços (substituídos por `-` hífen)
/// - Preserva prefixos internos de vínculo como `research:<id>`.
class TagNormalizer {
  const TagNormalizer._();

  static final RegExp _combiningMarks = RegExp(r'[\u0300-\u036f]');
  static final RegExp _spacesAndSeparators = RegExp(r'[\s_/+\\|]+');
  static final RegExp _disallowedChars = RegExp(r'[^a-z0-9-]');
  static final RegExp _multipleHyphens = RegExp(r'-{2,}');
  static final RegExp _edgeHyphens = RegExp(r'^-+|-+$');

  static const Map<String, String> _diacriticMap = {
    'á': 'a',
    'à': 'a',
    'â': 'a',
    'ã': 'a',
    'ä': 'a',
    'å': 'a',
    'ā': 'a',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'ẽ': 'e',
    'ē': 'e',
    'í': 'i',
    'ì': 'i',
    'î': 'i',
    'ï': 'i',
    'ĩ': 'i',
    'ī': 'i',
    'ó': 'o',
    'ò': 'o',
    'ô': 'o',
    'õ': 'o',
    'ö': 'o',
    'ø': 'o',
    'ō': 'o',
    'ú': 'u',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ũ': 'u',
    'ū': 'u',
    'ç': 'c',
    'ñ': 'n',
    'ý': 'y',
    'ÿ': 'y',
    'ß': 'ss',
  };

  /// Remove acentos/diacríticos preservando letras-base latinas (100% puro Dart).
  static String stripAccents(String input) {
    if (input.isEmpty) return '';
    final noCombining = input.replaceAll(_combiningMarks, '');
    final buf = StringBuffer();
    for (final rune in noCombining.runes) {
      final ch = String.fromCharCode(rune);
      final lower = ch.toLowerCase();
      final mapped = _diacriticMap[lower];
      if (mapped != null) {
        final isUpper = ch != lower;
        buf.write(isUpper ? mapped.toUpperCase() : mapped);
      } else {
        buf.write(ch);
      }
    }
    return buf.toString();
  }

  /// Normaliza uma única tag para o formato canônico: minúscula, sem acento e com hífen.
  static String normalize(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    while (s.startsWith('#')) {
      s = s.substring(1).trim();
    }
    if (s.isEmpty) return '';

    // Preserva identificadores técnicos internos como research:<uuid>
    for (final prefix in const [
      'research:',
      'knowledge_note:',
      'knowledge_question:',
    ]) {
      if (s.toLowerCase().startsWith(prefix)) {
        final suffix = s.substring(prefix.length).trim().toLowerCase();
        if (suffix.isEmpty) return '';
        return '$prefix$suffix';
      }
    }

    s = stripAccents(s).toLowerCase();
    s = s.replaceAll('&', '-e-');
    s = s.replaceAll(_spacesAndSeparators, '-');
    s = s.replaceAll(_disallowedChars, '-');
    s = s.replaceAll(_multipleHyphens, '-');
    s = s.replaceAll(_edgeHyphens, '');
    return s;
  }

  /// Normaliza e remove duplicatas preservando a primeira ocorrência.
  static List<String> normalizeList(Iterable<String> rawTags) {
    final seen = <String>{};
    final out = <String>[];
    for (final raw in rawTags) {
      final norm = normalize(raw);
      if (norm.isNotEmpty && seen.add(norm)) {
        out.add(norm);
      }
    }
    return out;
  }

  /// Faz parse de string digitada pelo usuário (separada por `,` ou `;` ou múltiplas `#tags`).
  static List<String> parseAndNormalize(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return const [];
    // Se contém vírgula/ponto-e-vírgula, divide por separador mantendo frases multi-palavra como hífen.
    if (trimmed.contains(',') || trimmed.contains(';')) {
      return normalizeList(trimmed.split(RegExp(r'[,;]+')));
    }
    // Se usuário digitou múltiplas #hashtags separadas por espaço (#tag1 #tag2), divide em hashtags.
    if (RegExp(r'^#\S+(?:\s+#\S+)+$').hasMatch(trimmed)) {
      return normalizeList(trimmed.split(RegExp(r'\s+')));
    }
    final single = normalize(trimmed);
    return single.isEmpty ? const [] : [single];
  }

  /// Verifica se uma tag é exclusivamente um vínculo técnico interno.
  static bool isInternalReferenceTag(String tag) {
    final lower = tag.trim().toLowerCase();
    return lower.startsWith('research:') ||
        lower.startsWith('knowledge_note:') ||
        lower.startsWith('knowledge_question:');
  }

  /// Verifica se uma tag já está exatamente no formato canônico exigido.
  static bool isCanonical(String tag) {
    if (tag.isEmpty) return false;
    return normalize(tag) == tag;
  }
}
