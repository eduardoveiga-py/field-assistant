import '../../bible/nwt_bible_books.dart';
import '../models/ticuna_models.dart';
import '../models/translation_models.dart';
import '../ticuna_unicode_helper.dart';

/// Resultado estruturado da segmentação automática de um texto-fonte em Português.
class SegmentedSourceResult {
  final String detectedTitle;
  final Map<String, String> detectedMetadata;
  final List<TranslationSegment> segments;

  const SegmentedSourceResult({
    required this.detectedTitle,
    required this.detectedMetadata,
    required this.segments,
  });
}

/// Motor inteligente de tradução assistida offline-first (estilo MEPS + CAT tools):
/// - Segmentação automática de esboços, discursos, artigos e cartas
/// - Detecção de glossário no Dicionário & Frases Úteis do usuário
/// - Memória de Tradução (TM) com fuzzy matching por tokens e bigramas
/// - Detecção de citações bíblicas (TNM)
/// - Auditoria QA de consistência e diacríticos canônicos Ticuna
/// - Exportação interlinear, somente tradução e tabela paralela.
class TranslationAssistantService {
  TranslationAssistantService._();

  static final RegExp _numberedHeadingRegex = RegExp(
    r'^(?:\d+[\.\)]|[IVXLCDM]+\.|#+)\s+\S+',
  );
  static final RegExp _timingRegex = RegExp(
    r'^(?:Tempo|Duração|Dura[çc][ãa]o|Time)\s*:',
    caseSensitive: false,
  );
  static final RegExp _titlePrefixRegex = RegExp(
    r'^(?:N\.?[º°]\s*\d+|Esbo[çc]o\s+n\.?[º°]|#\s+)',
    caseSensitive: false,
  );

  /// Normaliza texto em Português para busca e comparação sem perder significado.
  static String normalizePt(String input) {
    var out = input.toLowerCase().trim();
    const map = {
      'á': 'a',
      'à': 'a',
      'â': 'a',
      'ã': 'a',
      'ä': 'a',
      'é': 'e',
      'è': 'e',
      'ê': 'e',
      'ë': 'e',
      'í': 'i',
      'ì': 'i',
      'î': 'i',
      'ï': 'i',
      'ó': 'o',
      'ò': 'o',
      'ô': 'o',
      'õ': 'o',
      'ö': 'o',
      'ú': 'u',
      'ù': 'u',
      'û': 'u',
      'ü': 'u',
      'ç': 'c',
      'ñ': 'n',
    };
    map.forEach((k, v) {
      out = out.replaceAll(k, v);
    });
    return out.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Segmenta automaticamente um texto colado em Português (ex.: esboço de discurso)
  /// em blocos prontos para tradução interlinear logo abaixo de cada parte.
  static SegmentedSourceResult segmentSourceText(
    String rawText, {
    String targetLanguageId = 'tca',
    bool splitBySentence = false,
  }) {
    final normalized = rawText.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) {
      return SegmentedSourceResult(
        detectedTitle: 'Nova Tradução',
        detectedMetadata: TranslationDocument.defaultDiscourseMetadata(
          targetLanguageId: targetLanguageId,
        ),
        segments: const [],
      );
    }

    final meta = Map<String, String>.from(
      TranslationDocument.defaultDiscourseMetadata(
        targetLanguageId: targetLanguageId,
      ),
    );
    String? detectedTitle;
    final rawLines = normalized.split('\n');
    final bodyBlocks = <String>[];
    final currentBuffer = <String>[];

    void flushBuffer() {
      if (currentBuffer.isEmpty) return;
      final joined = currentBuffer.join(' ').replaceAll(RegExp(r'\s+'), ' ');
      if (joined.trim().isNotEmpty) {
        bodyBlocks.add(joined.trim());
      }
      currentBuffer.clear();
    }

    bool inHeaderZone = true;
    for (var i = 0; i < rawLines.length; i++) {
      final line = rawLines[i].trim();
      if (line.isEmpty) {
        flushBuffer();
        continue;
      }

      // Captura título principal na primeira linha
      if (detectedTitle == null &&
          (i == 0 ||
              _titlePrefixRegex.hasMatch(line) ||
              line.startsWith('# '))) {
        detectedTitle = line.replaceFirst(RegExp(r'^#+\s*'), '').trim();
        continue;
      }

      // Captura metadados iniciais do esboço (Wiyae/Cântico, Natchiga/Esboço, Ore iucü/Orador, Natücumü/Congregação)
      if (inHeaderZone) {
        final colonIdx = line.indexOf(':');
        if (colonIdx > 0 && colonIdx <= 24) {
          final keyRaw = normalizePt(line.substring(0, colonIdx));
          final val = line.substring(colonIdx + 1).trim();
          if (keyRaw == 'cantico' || keyRaw == 'wiyae') {
            meta['songValue'] = val;
            continue;
          }
          if (keyRaw == 'esboco' || keyRaw == 'tema' || keyRaw == 'natchiga') {
            meta['themeValue'] = val;
            continue;
          }
          if (keyRaw == 'orador' || keyRaw == 'ore iucu') {
            meta['speakerValue'] = val;
            continue;
          }
          if (keyRaw == 'congregacao' ||
              keyRaw == 'idioma' ||
              keyRaw == 'natucumu') {
            meta['congValue'] = val;
            continue;
          }
        }
      }
      inHeaderZone = false;

      // Cabeçalhos numerados ou Tempo: formam blocos próprios
      if (_numberedHeadingRegex.hasMatch(line) ||
          _timingRegex.hasMatch(line) ||
          _isAllCapsHeading(line) ||
          _isFullyBoldWrapped(line)) {
        flushBuffer();
        bodyBlocks.add(line);
        continue;
      }

      // Linhas simples separadas no modo padrão ficam isoladas se curtas, ou agrupadas
      currentBuffer.add(line);
      if (splitBySentence ||
          line.endsWith(':') ||
          line.endsWith('?') ||
          line.endsWith('!')) {
        flushBuffer();
      } else {
        // Por padrão (como na imagem do usuário), cada parágrafo/linha distinta vira um segmento!
        flushBuffer();
      }
    }
    flushBuffer();

    final expandedBlocks = <String>[];
    if (splitBySentence) {
      for (final block in bodyBlocks) {
        if (_numberedHeadingRegex.hasMatch(block) ||
            _timingRegex.hasMatch(block) ||
            _isAllCapsHeading(block)) {
          expandedBlocks.add(block);
        } else {
          expandedBlocks.addAll(splitParagraphIntoSentences(block));
        }
      }
    } else {
      expandedBlocks.addAll(bodyBlocks);
    }

    final segments = <TranslationSegment>[];
    for (final block in expandedBlocks) {
      final isBoldWrapped = _isFullyBoldWrapped(block);
      final cleanText = isBoldWrapped
          ? block.substring(2, block.length - 2).trim()
          : block.replaceFirst(RegExp(r'^#+\s*'), '').trim();
      if (cleanText.isEmpty) continue;

      final kind = _classifyBlock(
        block,
        cleanText,
        isBoldWrapped: isBoldWrapped,
      );
      final bold =
          isBoldWrapped ||
          kind == TranslationSegmentKind.heading ||
          kind == TranslationSegmentKind.title;

      segments.add(
        TranslationSegment.create(
          kind: kind,
          sourceText: cleanText,
          isBold: bold,
        ),
      );
    }

    return SegmentedSourceResult(
      detectedTitle: detectedTitle ?? 'Nova Tradução',
      detectedMetadata: meta,
      segments: segments,
    );
  }

  /// Segmentação especializada para **Anúncios e Lembretes** (boletins `PARA AS CONGREGAÇÕES`
  /// numerados com títulos em negrito/itálico OU tópicos com hífen `- ` para tradução bilíngue).
  static SegmentedSourceResult segmentAnnouncementsSource(
    String rawText, {
    String targetLanguageId = 'tca',
  }) {
    final normalized = rawText.replaceAll('\r\n', '\n').trim();
    final meta = Map<String, String>.from(
      TranslationDocument.defaultAnnouncementsMetadata(
        targetLanguageId: targetLanguageId,
      ),
    );
    if (normalized.isEmpty) {
      return SegmentedSourceResult(
        detectedTitle: 'Anúncios e lembretes',
        detectedMetadata: meta,
        segments: const [],
      );
    }

    final lines = normalized.split('\n');
    String? title;
    final bodyBlocks = <String>[];
    final currentBuf = <String>[];

    void flushBuf() {
      if (currentBuf.isEmpty) return;
      final joined = currentBuf
          .join(' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (joined.isNotEmpty) bodyBlocks.add(joined);
      currentBuf.clear();
    }

    final monthLineRx = RegExp(
      r'^(?:janeiro|fevereiro|mar[çc]o|abril|maio|junho|julho|agosto|setembro|outubro|novembro|dezembro)\s+de\s+\d{4}$',
      caseSensitive: false,
    );
    final numberedItemRx = RegExp(r'^\d+[\.\)]\s+\S+');
    final bulletItemRx = RegExp(r'^[-\*•]\s+\S+');

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) {
        flushBuf();
        continue;
      }
      if (title == null &&
          (i == 0 ||
              line.toLowerCase().startsWith('anúncio') ||
              line.toLowerCase().startsWith('anuncio'))) {
        title = line.replaceFirst(RegExp(r'^#+\s*'), '').trim();
        if (title.toLowerCase().contains('unagü')) {
          meta['announcementMode'] = 'bilingual_bullets';
        }
        continue;
      }
      if (monthLineRx.hasMatch(line)) {
        meta['themeValue'] = line;
        meta['announcementMode'] = 'official_numbered';
        continue;
      }
      if (line.toUpperCase() == 'PARA AS CONGREGAÇÕES' ||
          line.toUpperCase() == 'PARA AS CONGREGACOES') {
        meta['sectionValue'] = line;
        meta['announcementMode'] = 'official_numbered';
        continue;
      }
      if (line.toLowerCase().startsWith('natücumü:') ||
          line.toLowerCase().startsWith('idioma:')) {
        meta['congValue'] = line.split(':').skip(1).join(':').trim();
        continue;
      }

      if (numberedItemRx.hasMatch(line) ||
          bulletItemRx.hasMatch(line) ||
          _isAllCapsHeading(line)) {
        flushBuf();
        if (numberedItemRx.hasMatch(line)) {
          meta['announcementMode'] = 'official_numbered';
        }
        currentBuf.add(line);
        continue;
      }

      currentBuf.add(line);
    }
    flushBuf();

    final segments = <TranslationSegment>[];
    for (final block in bodyBlocks) {
      final clean = block.replaceFirst(RegExp(r'^[-\*•]\s+'), '').trim();
      final isSectionHeading = _isAllCapsHeading(clean) && clean.length <= 70;
      segments.add(
        TranslationSegment.create(
          kind: isSectionHeading
              ? TranslationSegmentKind.heading
              : TranslationSegmentKind.paragraph,
          sourceText: clean,
          isBold: isSectionHeading,
        ),
      );
    }

    return SegmentedSourceResult(
      detectedTitle: title ?? 'Anúncios e lembretes',
      detectedMetadata: meta,
      segments: segments,
    );
  }

  /// Extrai todas as referências bíblicas, links internos `app://ref/...`,
  /// formulários e publicações presentes no documento para indexação e filtro.
  static List<String> extractAllReferences(TranslationDocument doc) {
    final refs = <String>{};
    final formCodeRx = RegExp(
      r'\b(?:S-\d{1,4}|A-\d{1,4}|CA-\d{1,3}|CO-\d{1,3}|jw\.org|JW Library)\b',
      caseSensitive: false,
    );
    final pubQuoteRx = RegExp(r'[“"]([^"”]{4,48})[”"]');
    final mdLinkRx = RegExp(r'\[([^\]]+)\]\(([^)\s]+)\)');
    final wikiLinkRx = RegExp(r'\[\[([^\]]+)\]\]');
    final tagStripRx = RegExp(
      r'</?(?:u|mark)(?:\s+[^>]*)?>',
      caseSensitive: false,
    );

    void scan(String text) {
      if (text.trim().isEmpty) return;
      refs.addAll(extractBibleCitations(text).map((c) => c.label));
      for (final m in mdLinkRx.allMatches(text)) {
        final label = (m.group(1) ?? '').replaceAll(tagStripRx, '').trim();
        if (label.isNotEmpty) refs.add(label);
      }
      for (final m in wikiLinkRx.allMatches(text)) {
        final title = (m.group(1) ?? '').trim();
        if (title.isNotEmpty) refs.add(title);
      }
      for (final m in formCodeRx.allMatches(text)) {
        final v = m.group(0)?.trim();
        if (v != null && v.isNotEmpty) refs.add(v);
      }
      for (final m in pubQuoteRx.allMatches(text)) {
        final v = m.group(1)?.trim();
        if (v != null &&
            v.isNotEmpty &&
            !v.toLowerCase().startsWith('disponível')) {
          refs.add(v);
        }
      }
    }

    scan(doc.title);
    for (final v in doc.metadata.values) {
      scan(v);
    }
    if ((doc.metadata['songValue'] ?? '').trim().isNotEmpty) {
      refs.add('Cântico ${doc.metadata['songValue']!.trim()}');
    }
    if ((doc.metadata['themeValue'] ?? '').trim().isNotEmpty &&
        doc.documentType == 'esboco') {
      refs.add('Esboço ${doc.metadata['themeValue']!.trim()}');
    }
    for (final seg in doc.segments) {
      scan(seg.sourceText);
      scan(seg.translatedText);
      scan(seg.notes);
    }
    final list = refs.toList()..sort();
    return list;
  }

  /// Importa rascunho já intercalado (linha PT seguida de linha traduzida abaixo).
  static SegmentedSourceResult parseBilingualInterlinear(
    String rawText, {
    String targetLanguageId = 'tca',
  }) {
    final lines = rawText
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) {
      return segmentSourceText('', targetLanguageId: targetLanguageId);
    }

    final meta = Map<String, String>.from(
      TranslationDocument.defaultDiscourseMetadata(
        targetLanguageId: targetLanguageId,
      ),
    );
    String? title;
    final remaining = <String>[];
    var inHeader = true;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (title == null &&
          (i == 0 ||
              _titlePrefixRegex.hasMatch(line) ||
              line.startsWith('# '))) {
        title = line.replaceFirst(RegExp(r'^#+\s*'), '').trim();
        continue;
      }
      if (inHeader) {
        final colonIdx = line.indexOf(':');
        if (colonIdx > 0 && colonIdx <= 24) {
          final keyRaw = normalizePt(line.substring(0, colonIdx));
          final val = line.substring(colonIdx + 1).trim();
          if (keyRaw == 'cantico' || keyRaw == 'wiyae') {
            meta['songValue'] = val;
            continue;
          }
          if (keyRaw == 'esboco' || keyRaw == 'tema' || keyRaw == 'natchiga') {
            meta['themeValue'] = val;
            continue;
          }
          if (keyRaw == 'orador' || keyRaw == 'ore iucu') {
            meta['speakerValue'] = val;
            continue;
          }
          if (keyRaw == 'congregacao' ||
              keyRaw == 'idioma' ||
              keyRaw == 'natucumu') {
            meta['congValue'] = val;
            continue;
          }
        }
      }
      inHeader = false;
      remaining.add(line);
    }

    final segments = <TranslationSegment>[];
    var idx = 0;
    while (idx < remaining.length) {
      final src = remaining[idx];
      final cleanSrc = _stripOuterBold(src);
      final isBold = _isFullyBoldWrapped(src);
      final kind = _classifyBlock(src, cleanSrc, isBoldWrapped: isBold);

      // Se for seção numerada ou Tempo:, normalmente não tem linha traduzida abaixo
      if (kind == TranslationSegmentKind.heading ||
          kind == TranslationSegmentKind.timing) {
        segments.add(
          TranslationSegment.create(
            kind: kind,
            sourceText: cleanSrc,
            isBold: true,
          ),
        );
        idx++;
        continue;
      }

      if (idx + 1 < remaining.length) {
        final next = remaining[idx + 1];
        final nextClean = _stripOuterBold(next);
        final nextKind = _classifyBlock(
          next,
          nextClean,
          isBoldWrapped: _isFullyBoldWrapped(next),
        );
        if (nextKind == TranslationSegmentKind.heading ||
            nextKind == TranslationSegmentKind.timing) {
          segments.add(
            TranslationSegment.create(
              kind: kind,
              sourceText: cleanSrc,
              isBold: isBold,
            ),
          );
          idx++;
          continue;
        }
        segments.add(
          TranslationSegment.create(
            kind: kind,
            sourceText: cleanSrc,
            translatedText: targetLanguageId == 'tca'
                ? TicunaUnicodeHelper.normalize(nextClean)
                : nextClean,
            isBold: isBold || _isFullyBoldWrapped(next),
          ),
        );
        idx += 2;
      } else {
        segments.add(
          TranslationSegment.create(
            kind: kind,
            sourceText: cleanSrc,
            isBold: isBold,
          ),
        );
        idx++;
      }
    }

    return SegmentedSourceResult(
      detectedTitle: title ?? 'Tradução Importada',
      detectedMetadata: meta,
      segments: segments,
    );
  }

  /// Divide um parágrafo em frases respeitando referências bíblicas (`3:16`) e abreviações (`N.º`).
  static List<String> splitParagraphIntoSentences(String paragraph) {
    final clean = paragraph.trim();
    if (clean.isEmpty) return const [];
    // Protege abreviações comuns antes de quebrar em . ! ?
    const marker = '\u0001';
    var protectedText = clean
        .replaceAllMapped(
          RegExp(r'\b(N\.º|N\.°|v\.|vv\.|cap\.|caps\.|p\.\s*ex\.|etc\.)'),
          (m) => m.group(0)!.replaceAll('.', marker),
        )
        .replaceAllMapped(
          RegExp(r'(\d+)\.(\d+)'),
          (m) => '${m.group(1)}$marker${m.group(2)}',
        );

    final parts = protectedText
        .split(RegExp(r'(?<=[.!?])\s+(?=[A-ZÁÀÂÃÉÊÍÓÔÕÚÜ0-9"“\*])'))
        .map((s) => s.replaceAll(marker, '.').trim())
        .where((s) => s.isNotEmpty)
        .toList();
    return parts.isEmpty ? [clean] : parts;
  }

  static bool _isAllCapsHeading(String line) {
    final letters = line.replaceAll(RegExp(r'[^A-Za-zÀ-ÿ]'), '');
    if (letters.length < 4) return false;
    return letters == letters.toUpperCase() && line.length <= 100;
  }

  static bool _isFullyBoldWrapped(String line) {
    final t = line.trim();
    return t.length > 4 && t.startsWith('**') && t.endsWith('**');
  }

  static String _stripOuterBold(String line) {
    final t = line.trim();
    if (_isFullyBoldWrapped(t)) {
      return t.substring(2, t.length - 2).trim();
    }
    return t;
  }

  static TranslationSegmentKind _classifyBlock(
    String raw,
    String clean, {
    required bool isBoldWrapped,
  }) {
    if (_timingRegex.hasMatch(clean)) return TranslationSegmentKind.timing;
    if (_numberedHeadingRegex.hasMatch(clean) ||
        raw.trim().startsWith('#') ||
        _isAllCapsHeading(clean)) {
      return TranslationSegmentKind.heading;
    }
    if (isBoldWrapped) return TranslationSegmentKind.boldPrompt;
    if (extractBibleCitations(clean).isNotEmpty && clean.length <= 65) {
      return TranslationSegmentKind.scripture;
    }
    return TranslationSegmentKind.paragraph;
  }

  /// Encontra termos do Dicionário e Frases Úteis do usuário que ocorrem no segmento fonte.
  static List<TranslationGlossaryHit> findGlossaryHits({
    required String sourceSegment,
    required List<TicunaWord> words,
    required List<TicunaPhrase> phrases,
    required String targetLanguageId,
    int limit = 12,
  }) {
    final srcNorm = normalizePt(sourceSegment);
    if (srcNorm.isEmpty) return const [];
    final srcTokens = _tokenize(srcNorm).toSet();

    final hits = <TranslationGlossaryHit>[];
    final seenTargets = <String>{};

    // 1. Verifica frases úteis cuja tradução em PT apareça ou tenha alta sobreposição
    for (final p in phrases) {
      final langOk = targetLanguageId == 'tca'
          ? (p.languageId == null || p.languageId == 'tca')
          : p.languageId == targetLanguageId;
      if (!langOk) continue;

      final ptNorm = normalizePt(p.translation);
      if (ptNorm.length < 4) continue;
      if (srcNorm.contains(ptNorm) || ptNorm.contains(srcNorm)) {
        final key = 'p:${p.phrase.toLowerCase()}';
        if (seenTargets.add(key)) {
          hits.add(
            TranslationGlossaryHit(
              sourceTerm: p.translation,
              targetTerm: p.phrase,
              phonetics: p.phonetics,
              notes: p.notes,
              isPhrase: true,
            ),
          );
        }
      }
    }

    // 2. Verifica palavras do dicionário (suportando múltiplas acepções separadas por / ou ,)
    for (final w in words) {
      final langOk = targetLanguageId == 'tca'
          ? (w.languageId == null || w.languageId == 'tca')
          : w.languageId == targetLanguageId;
      if (!langOk) continue;

      final aliases = w.translation
          .split(RegExp(r'[/,;]+'))
          .map(normalizePt)
          .where((a) => a.length >= 2);
      var matchedAlias = '';
      for (final alias in aliases) {
        if (alias.contains(' ')) {
          if (srcNorm.contains(alias)) {
            matchedAlias = alias;
            break;
          }
        } else if (srcTokens.contains(alias)) {
          matchedAlias = alias;
          break;
        }
      }
      if (matchedAlias.isNotEmpty) {
        final key = 'w:${w.word.toLowerCase()}';
        if (seenTargets.add(key)) {
          hits.add(
            TranslationGlossaryHit(
              sourceTerm: w.translation,
              targetTerm: w.word,
              phonetics: w.phonetics,
              notes: w.notes,
              isPhrase: false,
            ),
          );
        }
      }
    }

    if (hits.length > limit) return hits.sublist(0, limit);
    return hits;
  }

  /// Sugestões de Memória de Tradução (TM) ranqueadas por similaridade (exact + fuzzy).
  static List<TranslationTmSuggestion> findTmSuggestions({
    required String sourceSegment,
    required List<TranslationMemoryEntry> tmEntries,
    required List<TicunaPhrase> phrases,
    required String targetLanguageId,
    double minSimilarity = 0.38,
    int limit = 5,
  }) {
    final qNorm = normalizePt(sourceSegment);
    if (qNorm.isEmpty) return const [];

    final candidates = <TranslationTmSuggestion>[];
    final seenTargets = <String>{};

    void evaluate(TranslationMemoryEntry entry) {
      if (entry.targetLanguageId != targetLanguageId) return;
      if (entry.targetText.trim().isEmpty) return;
      final eNorm = normalizePt(entry.sourceText);
      if (eNorm.isEmpty) return;

      final sim = computeSimilarity(qNorm, eNorm);
      if (sim >= minSimilarity && seenTargets.add(entry.targetText.trim())) {
        candidates.add(TranslationTmSuggestion(entry: entry, similarity: sim));
      }
    }

    for (final entry in tmEntries) {
      evaluate(entry);
    }

    // Inclui frases cadastradas no módulo de Idiomas como fonte adicional de TM!
    for (final p in phrases) {
      final langOk = targetLanguageId == 'tca'
          ? (p.languageId == null || p.languageId == 'tca')
          : p.languageId == targetLanguageId;
      if (!langOk) continue;
      evaluate(
        TranslationMemoryEntry(
          id: 'phrase_${p.id}',
          sourceText: p.translation,
          targetText: p.phrase,
          targetLanguageId: targetLanguageId,
          documentTitle: 'Frases Úteis',
          usageCount: 1,
          updatedAt: p.updatedAt,
        ),
      );
    }

    candidates.sort((a, b) => b.similarity.compareTo(a.similarity));
    if (candidates.length > limit) return candidates.sublist(0, limit);
    return candidates;
  }

  /// Similaridade combinada Token-Jaccard + Bigrama de Caracteres (Dice), robusta para PT.
  static double computeSimilarity(String aNorm, String bNorm) {
    if (aNorm == bNorm) return 1.0;
    if (aNorm.isEmpty || bNorm.isEmpty) return 0.0;

    final tokA = _tokenize(aNorm).toSet();
    final tokB = _tokenize(bNorm).toSet();
    double jaccard = 0.0;
    if (tokA.isNotEmpty && tokB.isNotEmpty) {
      final inter = tokA.intersection(tokB).length;
      final union = tokA.union(tokB).length;
      jaccard = union == 0 ? 0.0 : inter / union;
    }

    final biA = _bigrams(aNorm);
    final biB = _bigrams(bNorm);
    double dice = 0.0;
    if (biA.isNotEmpty && biB.isNotEmpty) {
      var hits = 0;
      final copyB = List<String>.from(biB);
      for (final bg in biA) {
        final idx = copyB.indexOf(bg);
        if (idx >= 0) {
          hits++;
          copyB.removeAt(idx);
        }
      }
      dice = (2.0 * hits) / (biA.length + biB.length);
    }

    return (jaccard * 0.55) + (dice * 0.45);
  }

  static List<String> _tokenize(String norm) {
    return RegExp(r'[a-z0-9]+')
        .allMatches(norm)
        .map((m) => m.group(0)!)
        .where((w) => w.isNotEmpty)
        .toList();
  }

  static List<String> _bigrams(String s) {
    if (s.length < 2) return [s];
    final out = <String>[];
    for (var i = 0; i < s.length - 1; i++) {
      out.add(s.substring(i, i + 2));
    }
    return out;
  }

  /// Detecta citações bíblicas (ex: "Salmo 37:29", "João 3:16-17") dentro do texto em Português.
  static List<DetectedBibleCitation> extractBibleCitations(String text) {
    if (text.trim().isEmpty) return const [];
    final regex = RegExp(
      r'\b((?:[1-3]\s+)?[A-ZÁÀÂÃÉÊÍÓÔÕÚÜ][a-zA-Záàâãéêíóôõúüç\.]{1,20})\s+(\d{1,3}):(\d{1,3}(?:[\-–,]\s*\d{1,3})*)',
    );
    final out = <DetectedBibleCitation>[];
    final seen = <String>{};
    for (final m in regex.allMatches(text)) {
      final rawBook = (m.group(1) ?? '').replaceAll('.', '').trim();
      final chap = int.tryParse(m.group(2) ?? '');
      final verseSpec = m.group(3)?.replaceAll(' ', '');
      if (chap == null) continue;
      final book = NwtBibleBooks.findByQuery(rawBook);
      if (book == null || chap < 1 || chap > book.chapterCount) continue;
      final label = NwtBibleBooks.formatReferenceLabel(
        bookNumber: book.number,
        chapter: chap,
        verseSpec: verseSpec,
      );
      if (seen.add(label)) {
        out.add(
          DetectedBibleCitation(
            bookNumber: book.number,
            chapter: chap,
            verseSpec: verseSpec,
            label: label,
          ),
        );
      }
    }
    return out;
  }

  /// Auditoria QA estilo MEPS: diacríticos Ticuna canônicos, consistência e formatação.
  static List<TranslationQaIssue> analyzeDocumentQa(TranslationDocument doc) {
    final issues = <TranslationQaIssue>[];
    final byNormalizedSource = <String, Map<String, int>>{};

    for (var i = 0; i < doc.segments.length; i++) {
      final seg = doc.segments[i];
      final num = i + 1;
      final tr = seg.translatedText.trim();

      if (tr.isEmpty) {
        if (seg.kind != TranslationSegmentKind.timing) {
          issues.add(
            TranslationQaIssue(
              segmentId: seg.id,
              segmentNumber: num,
              code: 'untranslated',
              message: 'Segmento $num ainda sem tradução.',
              isWarning: false,
            ),
          );
        }
        continue;
      }

      if (doc.targetLanguageId == 'tca') {
        final normalized = TicunaUnicodeHelper.normalize(tr);
        if (normalized != tr) {
          issues.add(
            TranslationQaIssue(
              segmentId: seg.id,
              segmentNumber: num,
              code: 'unnormalized_diacritics',
              message:
                  'Segmento $num possui diacríticos Ticuna fora do padrão canônico WOL (~ / ´ soltos ou ordem alternativa).',
              suggestedFix: normalized,
            ),
          );
        }
      }

      final srcNorm = normalizePt(seg.sourceText);
      if (srcNorm.length >= 6) {
        final bucket = byNormalizedSource.putIfAbsent(
          srcNorm,
          () => <String, int>{},
        );
        bucket.putIfAbsent(tr, () => num);
      }
    }

    for (var i = 0; i < doc.segments.length; i++) {
      final seg = doc.segments[i];
      final tr = seg.translatedText.trim();
      if (tr.isEmpty) continue;
      final srcNorm = normalizePt(seg.sourceText);
      final variants = byNormalizedSource[srcNorm];
      if (variants != null && variants.length > 1) {
        issues.add(
          TranslationQaIssue(
            segmentId: seg.id,
            segmentNumber: i + 1,
            code: 'inconsistent_tm',
            message:
                'Segmento ${i + 1}: o mesmo texto em português recebeu ${variants.length} traduções diferentes neste documento.',
          ),
        );
      }
    }

    return issues;
  }

  /// Converte sintaxe de referências internas (`[Label](app://ref/...)` e `[[Título]]`)
  /// e tags `<mark>` para exibição limpa em texto simples/PDF/púlpito.
  static String stripInternalReferenceSyntax(
    String text, {
    bool keepMarkdownLinks = false,
  }) {
    var out = text;
    if (!keepMarkdownLinks) {
      out = out.replaceAllMapped(
        RegExp(r'\[([^\]]+)\]\((?:app://ref/|https?://)[^)\s]+\)'),
        (m) => m.group(1) ?? '',
      );
      out = out.replaceAllMapped(
        RegExp(r'\[\[([^\]]+)\]\]'),
        (m) => m.group(1) ?? '',
      );
    }
    return out
        .replaceAll(RegExp(r'</?mark(?:\s+[^>]*)?>', caseSensitive: false), '')
        .replaceAll(RegExp(r'</?p(?:\s+[^>]*)?>', caseSensitive: false), '');
  }

  /// Exporta exatamente no formato interlinear da imagem (PT seguido da tradução abaixo).
  static String exportInterlinearText(
    TranslationDocument doc, {
    bool markdown = false,
  }) {
    final buf = StringBuffer();
    if (markdown) {
      buf.writeln('# ${doc.title}');
    } else {
      buf.writeln(doc.title);
    }
    buf.writeln();

    void writeMeta(String labelKey, String valueKey) {
      final label = doc.metadata[labelKey]?.trim() ?? '';
      final val = doc.metadata[valueKey]?.trim() ?? '';
      if (label.isNotEmpty && val.isNotEmpty) {
        buf.writeln('$label: $val');
      }
    }

    writeMeta('songLabel', 'songValue');
    writeMeta('themeLabel', 'themeValue');
    writeMeta('speakerLabel', 'speakerValue');
    writeMeta('congLabel', 'congValue');
    if (buf.isNotEmpty) buf.writeln();

    for (final seg in doc.segments) {
      final src = stripInternalReferenceSyntax(
        seg.sourceText.trim(),
        keepMarkdownLinks: markdown,
      );
      final tr = stripInternalReferenceSyntax(
        seg.translatedText.trim(),
        keepMarkdownLinks: markdown,
      );
      if (src.isEmpty && tr.isEmpty) continue;

      if (seg.kind == TranslationSegmentKind.heading) {
        buf.writeln(markdown ? '## $src' : src);
        if (tr.isNotEmpty) {
          buf.writeln(markdown ? '## $tr' : tr);
        }
        buf.writeln();
        continue;
      }

      if (seg.kind == TranslationSegmentKind.timing) {
        buf.writeln(markdown ? '**$src**' : src);
        if (tr.isNotEmpty) {
          buf.writeln(markdown ? '**$tr**' : tr);
        }
        buf.writeln();
        continue;
      }

      final srcLine = (markdown && seg.isBold) ? '**$src**' : src;
      buf.writeln(srcLine);
      if (tr.isNotEmpty) {
        final trLine = (markdown && seg.isBold) ? '**$tr**' : tr;
        buf.writeln(trLine);
      }
      buf.writeln();
    }

    return buf.toString().trimRight();
  }

  /// Exporta somente o texto traduzido (limpo para leitura no púlpito ou ministério).
  static String exportTargetOnlyText(
    TranslationDocument doc, {
    bool markdown = false,
  }) {
    final buf = StringBuffer();
    buf.writeln(markdown ? '# ${doc.title}' : doc.title);
    buf.writeln();

    for (final seg in doc.segments) {
      final tr = stripInternalReferenceSyntax(
        seg.translatedText.trim(),
        keepMarkdownLinks: markdown,
      );
      if (tr.isEmpty) {
        if (seg.kind == TranslationSegmentKind.heading ||
            seg.kind == TranslationSegmentKind.timing) {
          final fallbackSrc = stripInternalReferenceSyntax(
            seg.sourceText.trim(),
            keepMarkdownLinks: markdown,
          );
          buf.writeln(markdown ? '## $fallbackSrc' : fallbackSrc);
          buf.writeln();
        }
        continue;
      }
      if (seg.kind == TranslationSegmentKind.heading) {
        buf.writeln(markdown ? '## $tr' : tr);
      } else if (markdown && seg.isBold) {
        buf.writeln('**$tr**');
      } else {
        buf.writeln(tr);
      }
      buf.writeln();
    }

    return buf.toString().trimRight();
  }

  /// Exporta tabela paralela Markdown (Português | Tradução).
  static String exportSideBySideMarkdown(TranslationDocument doc) {
    final buf = StringBuffer();
    buf.writeln('# ${doc.title}');
    buf.writeln();
    buf.writeln('| Português | Tradução |');
    buf.writeln('|---|---|');
    for (final seg in doc.segments) {
      final s = seg.sourceText.replaceAll('|', '\\|').replaceAll('\n', ' ');
      final t = seg.translatedText.replaceAll('|', '\\|').replaceAll('\n', ' ');
      buf.writeln('| $s | $t |');
    }
    return buf.toString().trimRight();
  }
}
