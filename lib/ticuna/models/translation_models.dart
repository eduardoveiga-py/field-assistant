import 'package:uuid/uuid.dart';

/// Tipos estruturais de segmento em um documento de tradução interlinear estilo MEPS.
enum TranslationSegmentKind {
  title('Título'),
  metadata('Cabeçalho'),
  heading('Seção / Tópico'),
  timing('Tempo / Nota'),
  boldPrompt('Destaque / Pergunta'),
  scripture('Texto Bíblico'),
  paragraph('Parágrafo');

  final String label;
  const TranslationSegmentKind(this.label);

  static TranslationSegmentKind fromName(String? raw) {
    for (final k in values) {
      if (k.name == raw) return k;
    }
    return TranslationSegmentKind.paragraph;
  }
}

/// Segmento bilíngue individual (texto-fonte em Português + tradução logo abaixo).
class TranslationSegment {
  final String id;
  final TranslationSegmentKind kind;
  final String sourceText;
  final String translatedText;
  final String notes;
  final bool isBold;
  final bool isReviewed;
  final String? imageBase64;
  final String? imageCaption;
  final DateTime updatedAt;

  const TranslationSegment({
    required this.id,
    this.kind = TranslationSegmentKind.paragraph,
    required this.sourceText,
    this.translatedText = '',
    this.notes = '',
    this.isBold = false,
    this.isReviewed = false,
    this.imageBase64,
    this.imageCaption,
    required this.updatedAt,
  });

  bool get isTranslated => translatedText.trim().isNotEmpty;
  bool get hasImage => imageBase64 != null && imageBase64!.trim().isNotEmpty;

  factory TranslationSegment.create({
    TranslationSegmentKind kind = TranslationSegmentKind.paragraph,
    required String sourceText,
    String translatedText = '',
    String notes = '',
    bool isBold = false,
    bool isReviewed = false,
    String? imageBase64,
    String? imageCaption,
  }) => TranslationSegment(
    id: const Uuid().v4(),
    kind: kind,
    sourceText: sourceText,
    translatedText: translatedText,
    notes: notes,
    isBold: isBold,
    isReviewed: isReviewed,
    imageBase64: imageBase64,
    imageCaption: imageCaption,
    updatedAt: DateTime.now().toUtc(),
  );

  factory TranslationSegment.fromJson(Map<String, dynamic> json) =>
      TranslationSegment(
        id: json['id']?.toString() ?? const Uuid().v4(),
        kind: TranslationSegmentKind.fromName(json['kind']?.toString()),
        sourceText: json['sourceText']?.toString() ?? '',
        translatedText: json['translatedText']?.toString() ?? '',
        notes: json['notes']?.toString() ?? '',
        isBold: json['isBold'] == true,
        isReviewed: json['isReviewed'] == true,
        imageBase64: json['imageBase64']?.toString(),
        imageCaption: json['imageCaption']?.toString(),
        updatedAt:
            DateTime.tryParse(json['updatedAt']?.toString() ?? '')?.toUtc() ??
            DateTime.now().toUtc(),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'sourceText': sourceText,
    'translatedText': translatedText,
    'notes': notes,
    'isBold': isBold,
    'isReviewed': isReviewed,
    if (imageBase64 != null && imageBase64!.isNotEmpty)
      'imageBase64': imageBase64,
    if (imageCaption != null && imageCaption!.isNotEmpty)
      'imageCaption': imageCaption,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  TranslationSegment copyWith({
    TranslationSegmentKind? kind,
    String? sourceText,
    String? translatedText,
    String? notes,
    bool? isBold,
    bool? isReviewed,
    String? imageBase64,
    bool clearImage = false,
    String? imageCaption,
    DateTime? updatedAt,
  }) => TranslationSegment(
    id: id,
    kind: kind ?? this.kind,
    sourceText: sourceText ?? this.sourceText,
    translatedText: translatedText ?? this.translatedText,
    notes: notes ?? this.notes,
    isBold: isBold ?? this.isBold,
    isReviewed: isReviewed ?? this.isReviewed,
    imageBase64: clearImage ? null : (imageBase64 ?? this.imageBase64),
    imageCaption: clearImage ? null : (imageCaption ?? this.imageCaption),
    updatedAt: (updatedAt ?? DateTime.now()).toUtc(),
  );
}

/// Documento completo de tradução segmentada (Discurso, Esboço, Artigo, Estudo, Carta).
class TranslationDocument {
  final String id;
  final String title;
  final String
  documentType; // 'esboco', 'discurso', 'artigo', 'estudo', 'geral'
  final String targetLanguageId; // ex: 'tca'
  final Map<String, String> metadata;
  final List<TranslationSegment> segments;
  final List<String> tags;
  final List<String> references;
  final String viewMode; // 'interlinear' | 'parallel'
  final String pdfLayoutStyleId; // 'clean' | OfficialDocLayoutStyle.id
  final String pdfBodyFontId;
  final String? headerProfileId;
  final String? coverJson;
  final DateTime createdAt;
  final DateTime updatedAt;

  const TranslationDocument({
    required this.id,
    required this.title,
    this.documentType = 'esboco',
    this.targetLanguageId = 'tca',
    this.metadata = const {},
    this.segments = const [],
    this.tags = const [],
    this.references = const [],
    this.viewMode = 'interlinear',
    this.pdfLayoutStyleId = 'clean',
    this.pdfBodyFontId = 'noto_sans',
    this.headerProfileId,
    this.coverJson,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get isParallelView => viewMode == 'parallel';

  int get totalCount => segments.length;

  int get translatedCount => segments.where((s) => s.isTranslated).length;

  int get reviewedCount => segments.where((s) => s.isReviewed).length;

  double get progress =>
      totalCount == 0 ? 0.0 : (translatedCount / totalCount).clamp(0.0, 1.0);

  int get sourceWordCount => segments.fold<int>(
    0,
    (acc, s) =>
        acc +
        s.sourceText
            .trim()
            .split(RegExp(r'\s+'))
            .where((w) => w.isNotEmpty)
            .length,
  );

  int get targetWordCount => segments.fold<int>(
    0,
    (acc, s) =>
        acc +
        s.translatedText
            .trim()
            .split(RegExp(r'\s+'))
            .where((w) => w.isNotEmpty)
            .length,
  );

  /// Estimativa conservadora de fala em idioma indígena / discurso (~105 ppm).
  int get estimatedSpeakingMinutes {
    final words = targetWordCount > 0 ? targetWordCount : sourceWordCount;
    if (words == 0) return 0;
    return (words / 105).ceil();
  }

  static Map<String, String> defaultDiscourseMetadata({
    String targetLanguageId = 'tca',
  }) {
    if (targetLanguageId == 'tca') {
      return const {
        'songLabel': 'Wiyae',
        'songValue': '',
        'themeLabel': 'Natchiga',
        'themeValue': '',
        'speakerLabel': 'Ore iucü',
        'speakerValue': '',
        'congLabel': 'Natücumü',
        'congValue': 'Ticuna',
      };
    }
    return const {
      'songLabel': 'Cântico',
      'songValue': '',
      'themeLabel': 'Esboço',
      'themeValue': '',
      'speakerLabel': 'Orador',
      'speakerValue': '',
      'congLabel': 'Congregação / Idioma',
      'congValue': '',
    };
  }

  static Map<String, String> defaultAnnouncementsMetadata({
    String targetLanguageId = 'tca',
  }) {
    return {
      'themeLabel': 'Mês / Edição',
      'themeValue': '',
      'sectionLabel': 'Seção',
      'sectionValue': 'PARA AS CONGREGAÇÕES',
      'congLabel': 'Natücumü',
      'congValue': targetLanguageId == 'tca' ? 'Ticuna' : targetLanguageId,
      'announcementMode': 'bilingual_bullets', // ou 'official_numbered'
    };
  }

  factory TranslationDocument.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now().toUtc();
    final rawMeta = json['metadata'];
    final meta = <String, String>{};
    if (rawMeta is Map) {
      rawMeta.forEach((k, v) {
        meta[k.toString()] = v?.toString() ?? '';
      });
    }
    return TranslationDocument(
      id: json['id']?.toString() ?? const Uuid().v4(),
      title: json['title']?.toString() ?? 'Nova Tradução',
      documentType: json['documentType']?.toString() ?? 'esboco',
      targetLanguageId: json['targetLanguageId']?.toString() ?? 'tca',
      metadata: meta,
      segments: ((json['segments'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => TranslationSegment.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      tags: ((json['tags'] as List?) ?? const [])
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList(),
      references: ((json['references'] as List?) ?? const [])
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList(),
      viewMode: json['viewMode']?.toString() == 'parallel'
          ? 'parallel'
          : 'interlinear',
      pdfLayoutStyleId: json['pdfLayoutStyleId']?.toString() ?? 'clean',
      pdfBodyFontId: json['pdfBodyFontId']?.toString() ?? 'noto_sans',
      headerProfileId: json['headerProfileId']?.toString(),
      coverJson: json['coverJson']?.toString(),
      createdAt:
          DateTime.tryParse(json['createdAt']?.toString() ?? '')?.toUtc() ??
          now,
      updatedAt:
          DateTime.tryParse(json['updatedAt']?.toString() ?? '')?.toUtc() ??
          now,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'documentType': documentType,
    'targetLanguageId': targetLanguageId,
    'metadata': metadata,
    'segments': segments.map((s) => s.toJson()).toList(),
    'tags': tags,
    'references': references,
    'viewMode': viewMode,
    'pdfLayoutStyleId': pdfLayoutStyleId,
    'pdfBodyFontId': pdfBodyFontId,
    if (headerProfileId != null) 'headerProfileId': headerProfileId,
    if (coverJson != null && coverJson!.trim().isNotEmpty)
      'coverJson': coverJson,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  TranslationDocument copyWith({
    String? title,
    String? documentType,
    String? targetLanguageId,
    Map<String, String>? metadata,
    List<TranslationSegment>? segments,
    List<String>? tags,
    List<String>? references,
    String? viewMode,
    String? pdfLayoutStyleId,
    String? pdfBodyFontId,
    String? headerProfileId,
    bool clearHeaderProfile = false,
    String? coverJson,
    bool clearCover = false,
    DateTime? updatedAt,
  }) => TranslationDocument(
    id: id,
    title: title ?? this.title,
    documentType: documentType ?? this.documentType,
    targetLanguageId: targetLanguageId ?? this.targetLanguageId,
    metadata: metadata ?? this.metadata,
    segments: segments ?? this.segments,
    tags: tags ?? this.tags,
    references: references ?? this.references,
    viewMode: viewMode ?? this.viewMode,
    pdfLayoutStyleId: pdfLayoutStyleId ?? this.pdfLayoutStyleId,
    pdfBodyFontId: pdfBodyFontId ?? this.pdfBodyFontId,
    headerProfileId: clearHeaderProfile
        ? null
        : (headerProfileId ?? this.headerProfileId),
    coverJson: clearCover ? null : (coverJson ?? this.coverJson),
    createdAt: createdAt,
    updatedAt: (updatedAt ?? DateTime.now()).toUtc(),
  );
}

/// Resumo leve de um documento para listagem rápida sem carregar todo o texto.
class TranslationDocumentSummary {
  final String id;
  final String title;
  final String documentType;
  final String targetLanguageId;
  final int totalSegments;
  final int translatedSegments;
  final int reviewedSegments;
  final List<String> tags;
  final List<String> references;
  final String? coverJson;
  final DateTime updatedAt;
  final bool isDeleted;

  const TranslationDocumentSummary({
    required this.id,
    required this.title,
    required this.documentType,
    required this.targetLanguageId,
    required this.totalSegments,
    required this.translatedSegments,
    required this.reviewedSegments,
    this.tags = const [],
    this.references = const [],
    this.coverJson,
    required this.updatedAt,
    this.isDeleted = false,
  });

  double get progress => totalSegments == 0
      ? 0.0
      : (translatedSegments / totalSegments).clamp(0.0, 1.0);

  factory TranslationDocumentSummary.fromDocument(TranslationDocument doc) =>
      TranslationDocumentSummary(
        id: doc.id,
        title: doc.title,
        documentType: doc.documentType,
        targetLanguageId: doc.targetLanguageId,
        totalSegments: doc.totalCount,
        translatedSegments: doc.translatedCount,
        reviewedSegments: doc.reviewedCount,
        tags: doc.tags,
        references: doc.references,
        coverJson: doc.coverJson,
        updatedAt: doc.updatedAt,
      );

  factory TranslationDocumentSummary.fromJson(Map<String, dynamic> json) =>
      TranslationDocumentSummary(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? 'Sem título',
        documentType: json['documentType']?.toString() ?? 'esboco',
        targetLanguageId: json['targetLanguageId']?.toString() ?? 'tca',
        totalSegments: (json['totalSegments'] as num?)?.toInt() ?? 0,
        translatedSegments: (json['translatedSegments'] as num?)?.toInt() ?? 0,
        reviewedSegments: (json['reviewedSegments'] as num?)?.toInt() ?? 0,
        tags: ((json['tags'] as List?) ?? const [])
            .map((e) => e.toString())
            .where((e) => e.trim().isNotEmpty)
            .toList(),
        references: ((json['references'] as List?) ?? const [])
            .map((e) => e.toString())
            .where((e) => e.trim().isNotEmpty)
            .toList(),
        coverJson: json['coverJson']?.toString(),
        updatedAt:
            DateTime.tryParse(json['updatedAt']?.toString() ?? '')?.toUtc() ??
            DateTime.now().toUtc(),
        isDeleted: json['isDeleted'] == true,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'documentType': documentType,
    'targetLanguageId': targetLanguageId,
    'totalSegments': totalSegments,
    'translatedSegments': translatedSegments,
    'reviewedSegments': reviewedSegments,
    'tags': tags,
    'references': references,
    if (coverJson != null && coverJson!.trim().isNotEmpty)
      'coverJson': coverJson,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'isDeleted': isDeleted,
  };
}

/// Entrada na Memória de Tradução (TM) para reuso de frases semelhantes.
class TranslationMemoryEntry {
  final String id;
  final String sourceText;
  final String targetText;
  final String targetLanguageId;
  final String? documentTitle;
  final int usageCount;
  final DateTime updatedAt;

  const TranslationMemoryEntry({
    required this.id,
    required this.sourceText,
    required this.targetText,
    this.targetLanguageId = 'tca',
    this.documentTitle,
    this.usageCount = 1,
    required this.updatedAt,
  });

  factory TranslationMemoryEntry.fromJson(Map<String, dynamic> json) =>
      TranslationMemoryEntry(
        id: json['id']?.toString() ?? const Uuid().v4(),
        sourceText: json['sourceText']?.toString() ?? '',
        targetText: json['targetText']?.toString() ?? '',
        targetLanguageId: json['targetLanguageId']?.toString() ?? 'tca',
        documentTitle: json['documentTitle']?.toString(),
        usageCount: (json['usageCount'] as num?)?.toInt() ?? 1,
        updatedAt:
            DateTime.tryParse(json['updatedAt']?.toString() ?? '')?.toUtc() ??
            DateTime.now().toUtc(),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'sourceText': sourceText,
    'targetText': targetText,
    'targetLanguageId': targetLanguageId,
    'documentTitle': documentTitle,
    'usageCount': usageCount,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  TranslationMemoryEntry copyWith({
    String? targetText,
    String? documentTitle,
    int? usageCount,
    DateTime? updatedAt,
  }) => TranslationMemoryEntry(
    id: id,
    sourceText: sourceText,
    targetText: targetText ?? this.targetText,
    targetLanguageId: targetLanguageId,
    documentTitle: documentTitle ?? this.documentTitle,
    usageCount: usageCount ?? this.usageCount,
    updatedAt: (updatedAt ?? DateTime.now()).toUtc(),
  );
}

/// Termo do Dicionário ou Frase Útil identificado automaticamente no segmento fonte.
class TranslationGlossaryHit {
  final String sourceTerm;
  final String targetTerm;
  final String? phonetics;
  final String? notes;
  final bool isPhrase;

  const TranslationGlossaryHit({
    required this.sourceTerm,
    required this.targetTerm,
    this.phonetics,
    this.notes,
    this.isPhrase = false,
  });
}

/// Sugestão da Memória de Tradução ranqueada por similaridade.
class TranslationTmSuggestion {
  final TranslationMemoryEntry entry;
  final double similarity;

  const TranslationTmSuggestion({
    required this.entry,
    required this.similarity,
  });

  bool get isExact => similarity >= 0.98;
  int get percent => (similarity.clamp(0.0, 1.0) * 100).round();
}

/// Referência bíblica detectada em um segmento em Português.
class DetectedBibleCitation {
  final int bookNumber;
  final int chapter;
  final String? verseSpec;
  final String label;

  const DetectedBibleCitation({
    required this.bookNumber,
    required this.chapter,
    this.verseSpec,
    required this.label,
  });
}

/// Alerta de controle de qualidade (QA) estilo MEPS/OmegaT.
class TranslationQaIssue {
  final String segmentId;
  final int segmentNumber;
  final String code;
  final String message;
  final String? suggestedFix;
  final bool isWarning;

  const TranslationQaIssue({
    required this.segmentId,
    required this.segmentNumber,
    required this.code,
    required this.message,
    this.suggestedFix,
    this.isWarning = true,
  });
}
