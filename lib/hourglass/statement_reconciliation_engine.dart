import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;

/// Origem auditável de cada valor financeiro exibido pelo app (§ 33–39, princípio HUB-first).
enum ValueOrigin {
  hubDoc('hub_doc', 'HUB'),
  attachedDoc('attached_doc', 'Documento anexado'),
  manualCheck('manual_check', 'Digitado p/ conferência'),
  inferredConfirm('inferred_confirm', 'Inferido — confirmar');

  final String code;
  final String label;
  const ValueOrigin(this.code, this.label);

  static ValueOrigin fromCode(String? raw) {
    for (final v in values) {
      if (v.code == raw || v.name == raw) return v;
    }
    return ValueOrigin.manualCheck;
  }

  /// Selo curto para exibição na interface (ex.: "HUB em 05/12").
  String badgeText({String? dateBr}) {
    if (this == ValueOrigin.hubDoc && dateBr != null && dateBr.isNotEmpty) {
      return 'HUB em $dateBr';
    }
    return label;
  }
}

/// Metadado de procedência por campo (arquivo, página, trecho, hash e confirmação humana).
class FieldProvenance {
  final ValueOrigin origin;
  final String? docId;
  final String? fileName;
  final String? sha256;
  final int? pageIndex; // 0-based
  final String? snippet;
  final double? confidence; // 0.0..1.0
  final String? recordedAtIso;
  final String? confirmedBy;
  final String? confirmedAtIso;

  const FieldProvenance({
    required this.origin,
    this.docId,
    this.fileName,
    this.sha256,
    this.pageIndex,
    this.snippet,
    this.confidence,
    this.recordedAtIso,
    this.confirmedBy,
    this.confirmedAtIso,
  });

  String get shortCitation {
    final parts = <String>[];
    if (fileName != null && fileName!.trim().isNotEmpty) {
      parts.add(fileName!.trim());
    }
    if (pageIndex != null && pageIndex! >= 0) {
      parts.add('p. ${pageIndex! + 1}');
    }
    if (snippet != null && snippet!.trim().isNotEmpty) {
      final s = snippet!.trim();
      final clipped = s.length > 48 ? '${s.substring(0, 48)}…' : s;
      parts.add("'$clipped'");
    }
    if (parts.isEmpty) return origin.label;
    return parts.join(', ');
  }

  Map<String, dynamic> toJson() => {
    'origin': origin.code,
    if (docId != null && docId!.isNotEmpty) 'docId': docId,
    if (fileName != null && fileName!.isNotEmpty) 'fileName': fileName,
    if (sha256 != null && sha256!.isNotEmpty) 'sha256': sha256,
    if (pageIndex != null) 'pageIndex': pageIndex,
    if (snippet != null && snippet!.isNotEmpty) 'snippet': snippet,
    if (confidence != null) 'confidence': confidence,
    if (recordedAtIso != null && recordedAtIso!.isNotEmpty)
      'recordedAtIso': recordedAtIso,
    if (confirmedBy != null && confirmedBy!.isNotEmpty)
      'confirmedBy': confirmedBy,
    if (confirmedAtIso != null && confirmedAtIso!.isNotEmpty)
      'confirmedAtIso': confirmedAtIso,
  };

  factory FieldProvenance.fromJson(Map<String, dynamic> json) =>
      FieldProvenance(
        origin: ValueOrigin.fromCode(json['origin']?.toString()),
        docId: json['docId']?.toString(),
        fileName: json['fileName']?.toString(),
        sha256: json['sha256']?.toString(),
        pageIndex: (json['pageIndex'] as num?)?.toInt(),
        snippet: json['snippet']?.toString(),
        confidence: (json['confidence'] as num?)?.toDouble(),
        recordedAtIso: json['recordedAtIso']?.toString(),
        confirmedBy: json['confirmedBy']?.toString(),
        confirmedAtIso: json['confirmedAtIso']?.toString(),
      );
}

enum StatementTransactionKind {
  deposit,
  withdrawal,
  fee,
  interest,
  electronicDonation,
  betelTransfer,
  unknown,
}

class StatementTransaction {
  final DateTime date;
  final String description;
  final int amountCents; // positivo = crédito, negativo = débito
  final int? runningBalanceCents;
  final StatementTransactionKind kind;
  final int pageIndex;
  final String rawLine;

  const StatementTransaction({
    required this.date,
    required this.description,
    required this.amountCents,
    this.runningBalanceCents,
    required this.kind,
    required this.pageIndex,
    required this.rawLine,
  });

  String get monthKey =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}';

  String get dateBr =>
      '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
}

enum BalanceCandidateKind {
  cutoffLine,
  closingLabel,
  lastTransaction,
  openingLabel,
  headerCurrent,
  genericFallback,
}

class BalanceCandidate {
  final int amountCents;
  final String label;
  final int pageIndex;
  final String snippet;
  final BalanceCandidateKind kind;
  final double confidence;
  final DateTime? date;
  final String? docId;
  final String? fileName;
  final String? sha256;

  const BalanceCandidate({
    required this.amountCents,
    required this.label,
    required this.pageIndex,
    required this.snippet,
    required this.kind,
    required this.confidence,
    this.date,
    this.docId,
    this.fileName,
    this.sha256,
  });

  /// Prioridade de fechamento: corte do mês > rótulo de fechamento > último lançamento > fallback > saldo atual de cabeçalho.
  int get priorityRank => switch (kind) {
    BalanceCandidateKind.cutoffLine => 0,
    BalanceCandidateKind.closingLabel => 1,
    BalanceCandidateKind.lastTransaction => 2,
    BalanceCandidateKind.genericFallback => 3,
    BalanceCandidateKind.headerCurrent => 4,
    BalanceCandidateKind.openingLabel => 5,
  };

  FieldProvenance toProvenance() => FieldProvenance(
    origin: ValueOrigin.attachedDoc,
    docId: docId,
    fileName: fileName,
    sha256: sha256,
    pageIndex: pageIndex,
    snippet: snippet,
    confidence: confidence,
  );
}

class ParsedStatement {
  final String docId;
  final String fileName;
  final String sha256;
  final bool isBetel;
  final DateTime? periodStart;
  final DateTime? periodEnd;
  final List<String> detectedMonthKeys;
  final int? openingBalanceCents;
  final int? closingBalanceCents;
  final BalanceCandidate? chosenClosingCandidate;
  final List<BalanceCandidate> balanceCandidates;
  final bool hasAmbiguousBalance;
  final List<StatementTransaction> transactions;
  final bool crossesMonths;
  final bool textAvailable;
  final int? cutoffClosingBalanceCents;
  final DateTime? cutoffEndDate;
  final DateTime? cutoffStartDate;

  const ParsedStatement({
    required this.docId,
    required this.fileName,
    required this.sha256,
    this.isBetel = false,
    this.periodStart,
    this.periodEnd,
    this.detectedMonthKeys = const [],
    this.openingBalanceCents,
    this.closingBalanceCents,
    this.chosenClosingCandidate,
    this.balanceCandidates = const [],
    this.hasAmbiguousBalance = false,
    this.transactions = const [],
    this.crossesMonths = false,
    this.textAvailable = true,
    this.cutoffClosingBalanceCents,
    this.cutoffEndDate,
    this.cutoffStartDate,
  });

  DateTime? get effectiveEndDate => cutoffEndDate ?? periodEnd;
  DateTime? get effectiveStartDate => cutoffStartDate ?? periodStart;
  int? get effectiveClosingBalanceCents =>
      cutoffClosingBalanceCents ?? closingBalanceCents;
}

enum StatementSetIssueKind {
  duplicateHash,
  periodOverlap,
  periodGap,
  brokenChain,
  crossesMonthBoundary,
  folderMonthMismatch,
  ambiguousBalance,
  missingTextLayer,
}

class StatementSetIssue {
  final StatementSetIssueKind kind;
  final String message;
  final List<String> docIds;
  final bool isWarningOnly;

  const StatementSetIssue({
    required this.kind,
    required this.message,
    this.docIds = const [],
    this.isWarningOnly = true,
  });
}

class StatementSetReport {
  final String targetMonthKey;
  final List<ParsedStatement> orderedStatements;
  final BalanceCandidate? item1Candidate;
  final List<BalanceCandidate> allClosingCandidates;
  final List<StatementSetIssue> issues;
  final String? closingStatementId;
  final bool usedCutoff;

  const StatementSetReport({
    required this.targetMonthKey,
    required this.orderedStatements,
    this.item1Candidate,
    this.allClosingCandidates = const [],
    this.issues = const [],
    this.closingStatementId,
    this.usedCutoff = false,
  });

  bool hasIssue(StatementSetIssueKind kind) =>
      issues.any((i) => i.kind == kind);
}

class HubS26Row {
  final int day;
  final String description;
  final String symbol; // oficial §33.3: O, C, CE, F, J, D, G, GP
  final int amountCents;
  final bool isDepositLike;

  const HubS26Row({
    required this.day,
    required this.description,
    required this.symbol,
    required this.amountCents,
    this.isDepositLike = false,
  });
}

class ReconciliationSuggestion {
  final int itemNumber; // 2, 3, 5, 7 ou 8
  final bool isOtherAccount;
  final String label;
  final int amountCents;
  final String reference;
  final FieldProvenance provenance;
  final bool accepted;
  final bool dismissed;

  const ReconciliationSuggestion({
    required this.itemNumber,
    this.isOtherAccount = false,
    required this.label,
    required this.amountCents,
    this.reference = '',
    required this.provenance,
    this.accepted = false,
    this.dismissed = false,
  });

  ReconciliationSuggestion copyWith({bool? accepted, bool? dismissed}) =>
      ReconciliationSuggestion(
        itemNumber: itemNumber,
        isOtherAccount: isOtherAccount,
        label: label,
        amountCents: amountCents,
        reference: reference,
        provenance: provenance,
        accepted: accepted ?? this.accepted,
        dismissed: dismissed ?? this.dismissed,
      );
}

/// Motor puro de parsing, composição multi-extrato e sugestões de confronto (S-27b §§ 38–39).
/// Zero dependências de Flutter UI ou `dart:io` — 100% compatível com Web/PWA e nativo.
class StatementReconciliationEngine {
  StatementReconciliationEngine._();

  static final RegExp _brlSignedRegex = RegExp(
    r'([+-]?\s*(?:R\$\s*)?-?\d{1,3}(?:\.\d{3})*,\d{2}|[+-]?\s*(?:R\$\s*)?-?\d+,\d{2})\s*(C|D|CR|DR)?\b',
    caseSensitive: false,
  );
  static final RegExp _fullDateRegex = RegExp(
    r'\b(0?[1-9]|[12]\d|3[01])[/.-](0?[1-9]|1[0-2])[/.-](20\d{2})\b',
  );
  static final RegExp _shortDateRegex = RegExp(
    r'\b(0?[1-9]|[12]\d|3[01])/(0?[1-9]|1[0-2])\b',
  );
  static final RegExp _periodRangeRegex = RegExp(
    r'(0?[1-9]|[12]\d|3[01])[/.-](0?[1-9]|1[0-2])[/.-](20\d{2})\s*(?:a|at[eé]|-|–|to)\s*(0?[1-9]|[12]\d|3[01])[/.-](0?[1-9]|1[0-2])[/.-](20\d{2})',
    caseSensitive: false,
  );
  static final RegExp _ptMonthAbbrRegex = RegExp(
    r'\b(jan|fev|mar|abr|mai|jun|jul|ago|set|out|nov|dez)[a-zç.]*[\s/\-de]+(20\d{2})\b',
    caseSensitive: false,
  );

  static const Map<String, int> _monthPrefixMap = {
    'jan': 1,
    'fev': 2,
    'mar': 3,
    'abr': 4,
    'mai': 5,
    'jun': 6,
    'jul': 7,
    'ago': 8,
    'set': 9,
    'out': 10,
    'nov': 11,
    'dez': 12,
  };

  static String computeSha256(List<int> bytes) =>
      crypto.sha256.convert(bytes).toString();

  static String computeTextHash(String text) =>
      crypto.sha256.convert(utf8.encode(text)).toString();

  static String _norm(String s) {
    return s
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('à', 'a')
        .replaceAll('â', 'a')
        .replaceAll('ã', 'a')
        .replaceAll('é', 'e')
        .replaceAll('ê', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ô', 'o')
        .replaceAll('õ', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ç', 'c');
  }

  static int? parseSignedBrlToCents(String raw, {String? suffix}) {
    var clean = raw
        .replaceAll(RegExp(r'R\$', caseSensitive: false), '')
        .replaceAll(' ', '')
        .trim();
    var negative = false;
    if (clean.startsWith('-')) {
      negative = true;
      clean = clean.substring(1);
    } else if (clean.startsWith('+')) {
      clean = clean.substring(1);
    }
    clean = clean.replaceAll('.', '').replaceAll(',', '.');
    final parsed = double.tryParse(clean);
    if (parsed == null) return null;
    var cents = (parsed * 100).round();
    if (negative) cents = -cents;
    final suf = (suffix ?? '').toUpperCase();
    if (suf == 'D' || suf == 'DR') {
      cents = -cents.abs();
    } else if (suf == 'C' || suf == 'CR') {
      cents = cents.abs();
    }
    return cents;
  }

  static DateTime? parseDateBr(String raw) {
    final m = _fullDateRegex.firstMatch(raw.trim());
    if (m == null) return null;
    final d = int.tryParse(m.group(1)!);
    final mo = int.tryParse(m.group(2)!);
    final y = int.tryParse(m.group(3)!);
    if (d == null || mo == null || y == null) return null;
    try {
      return DateTime(y, mo, d);
    } catch (_) {
      return null;
    }
  }

  /// Faz parsing estruturado de um extrato bancário (Mercado Pago / bancos BR) ou Betel/ATCJ.
  static ParsedStatement parseStatement({
    required String text,
    required String fileName,
    String docId = '',
    String? sha256,
    bool isBetel = false,
    String? targetMonthKey,
    List<Map<String, dynamic>>? cutoffs,
  }) {
    final effectiveHash = (sha256 != null && sha256.isNotEmpty)
        ? sha256
        : computeTextHash(text);
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return ParsedStatement(
        docId: docId,
        fileName: fileName,
        sha256: effectiveHash,
        isBetel: isBetel,
        textAvailable: false,
      );
    }

    // Divide por páginas (\f quando disponível; senão página 0).
    final pages = text.contains('\f') ? text.split('\f') : <String>[text];
    final transactions = <StatementTransaction>[];
    final candidates = <BalanceCandidate>[];
    int? openingBalanceCents;
    DateTime? headerPeriodStart;
    DateTime? headerPeriodEnd;
    int? resolvedYear;

    // 1. Detecta período no cabeçalho (ex.: "Período: 01/11/2026 a 30/11/2026")
    final rangeMatch = _periodRangeRegex.firstMatch(text);
    if (rangeMatch != null) {
      final d1 = int.parse(rangeMatch.group(1)!);
      final m1 = int.parse(rangeMatch.group(2)!);
      final y1 = int.parse(rangeMatch.group(3)!);
      final d2 = int.parse(rangeMatch.group(4)!);
      final m2 = int.parse(rangeMatch.group(5)!);
      final y2 = int.parse(rangeMatch.group(6)!);
      headerPeriodStart = DateTime(y1, m1, d1);
      headerPeriodEnd = DateTime(y2, m2, d2);
      resolvedYear = y2;
    } else if (targetMonthKey != null &&
        RegExp(r'^\d{4}-\d{2}$').hasMatch(targetMonthKey)) {
      resolvedYear = int.tryParse(targetMonthKey.substring(0, 4));
    }
    final int defaultYear =
        resolvedYear ??
        () {
          final abbr = _ptMonthAbbrRegex.firstMatch(text);
          if (abbr != null) {
            return int.tryParse(abbr.group(2)!) ?? DateTime.now().year;
          }
          return DateTime.now().year;
        }();

    // 2. Percorre linhas por página para extrair transações e candidatos de saldo.
    for (var pIdx = 0; pIdx < pages.length; pIdx++) {
      final lines = pages[pIdx].split(RegExp(r'\r?\n'));
      for (var i = 0; i < lines.length; i++) {
        final rawLine = lines[i].trim();
        if (rawLine.isEmpty) continue;
        final n = _norm(rawLine);

        // Candidatos de saldo (priorizando fechamento sobre "saldo atual" de cabeçalho).
        final isOpeningLabel =
            n.contains('saldo anterior') ||
            n.contains('saldo inicial') ||
            n.contains('opening balance');
        final isClosingLabel =
            n.contains('saldo final') ||
            n.contains('saldo de fechamento') ||
            n.contains('saldo no fechamento') ||
            n.contains('saldo em fim') ||
            n.contains('ending balance') ||
            n.contains('closing balance') ||
            (n.contains('saldo disponivel') &&
                pIdx == pages.length - 1 &&
                i > 2);
        final isHeaderCurrent =
            n.contains('saldo atual') ||
            n.contains('saldo disponivel agora') ||
            n.contains('saldo em conta') ||
            (n.contains('saldo disponivel') && !isClosingLabel);

        if (isOpeningLabel || isClosingLabel || isHeaderCurrent) {
          final amt =
              _extractLastSignedAmount(rawLine) ??
              (i + 1 < lines.length
                  ? _extractLastSignedAmount(lines[i + 1])
                  : null);
          if (amt != null) {
            if (isOpeningLabel) {
              openingBalanceCents ??= amt;
              candidates.add(
                BalanceCandidate(
                  amountCents: amt,
                  label: 'Saldo anterior/inicial',
                  pageIndex: pIdx,
                  snippet: rawLine,
                  kind: BalanceCandidateKind.openingLabel,
                  confidence: 0.90,
                  docId: docId,
                  fileName: fileName,
                  sha256: effectiveHash,
                ),
              );
            } else if (isClosingLabel) {
              candidates.add(
                BalanceCandidate(
                  amountCents: amt,
                  label: 'Saldo final / fechamento',
                  pageIndex: pIdx,
                  snippet: rawLine,
                  kind: BalanceCandidateKind.closingLabel,
                  confidence: 0.95,
                  date: headerPeriodEnd,
                  docId: docId,
                  fileName: fileName,
                  sha256: effectiveHash,
                ),
              );
            } else if (isHeaderCurrent) {
              candidates.add(
                BalanceCandidate(
                  amountCents: amt,
                  label: 'Saldo atual (cabeçalho — pode incluir mês seguinte)',
                  pageIndex: pIdx,
                  snippet: rawLine,
                  kind: BalanceCandidateKind.headerCurrent,
                  confidence: 0.45,
                  docId: docId,
                  fileName: fileName,
                  sha256: effectiveHash,
                ),
              );
            }
          }
        }

        // Parser de linha de transação (data no início + descrição + valor [ + saldo parcial opcional ]).
        final tx = _tryParseTransactionLine(
          rawLine: rawLine,
          defaultYear: defaultYear,
          pageIndex: pIdx,
        );
        if (tx != null) {
          transactions.add(tx);
        }
      }
    }

    // 3. Período efetivo pelas transações ou cabeçalho.
    DateTime? periodStart = headerPeriodStart;
    DateTime? periodEnd = headerPeriodEnd;
    final monthSet = <String>{};
    if (transactions.isNotEmpty) {
      transactions.sort((a, b) => a.date.compareTo(b.date));
      final firstTxDate = transactions.first.date;
      final lastTxDate = transactions.last.date;
      periodStart ??= firstTxDate;
      periodEnd ??= lastTxDate;
      if (firstTxDate.isBefore(periodStart)) periodStart = firstTxDate;
      if (lastTxDate.isAfter(periodEnd)) periodEnd = lastTxDate;
      for (final tx in transactions) {
        monthSet.add(tx.monthKey);
      }
    }
    if (periodStart != null && periodEnd != null) {
      var cursor = DateTime(periodStart.year, periodStart.month, 1);
      final limit = DateTime(periodEnd.year, periodEnd.month, 1);
      while (!cursor.isAfter(limit)) {
        monthSet.add(
          '${cursor.year.toString().padLeft(4, '0')}-${cursor.month.toString().padLeft(2, '0')}',
        );
        cursor = DateTime(cursor.year, cursor.month + 1, 1);
      }
    }
    if (monthSet.isEmpty) {
      final abbr = _ptMonthAbbrRegex.firstMatch(text);
      if (abbr != null) {
        final mo =
            _monthPrefixMap[abbr.group(1)!.toLowerCase().substring(0, 3)];
        final yr = int.tryParse(abbr.group(2)!);
        if (mo != null && yr != null) {
          monthSet.add('$yr-${mo.toString().padLeft(2, '0')}');
        }
      }
    }
    final detectedMonths = monthSet.toList()..sort();

    // 4. Candidato do último lançamento dentro do mês alvo (ou do extrato inteiro).
    final lastTxWithBal = transactions
        .where((t) => t.runningBalanceCents != null)
        .toList();
    if (lastTxWithBal.isNotEmpty) {
      final scoped = targetMonthKey == null
          ? lastTxWithBal
          : lastTxWithBal.where((t) => t.monthKey == targetMonthKey).toList();
      final pick = scoped.isNotEmpty ? scoped.last : lastTxWithBal.last;
      candidates.add(
        BalanceCandidate(
          amountCents: pick.runningBalanceCents!,
          label: 'Saldo parcial após último lançamento (${pick.dateBr})',
          pageIndex: pick.pageIndex,
          snippet: pick.rawLine,
          kind: BalanceCandidateKind.lastTransaction,
          confidence: 0.92,
          date: pick.date,
          docId: docId,
          fileName: fileName,
          sha256: effectiveHash,
        ),
      );
    }

    // 5. Corte explícito do mês (se houver linha de corte com saldo gravado).
    int? cutoffClosingBalanceCents;
    DateTime? cutoffStartDate;
    DateTime? cutoffEndDate;
    if (cutoffs != null && cutoffs.isNotEmpty) {
      for (final rawCut in cutoffs) {
        final dimSide = rawCut['dimSide']?.toString() ?? 'below';
        final dateStr = rawCut['cutoffDateBr']?.toString();
        final bal = (rawCut['balanceAtCutoffCents'] as num?)?.toInt();
        final cutDate = dateStr != null ? parseDateBr(dateStr) : null;
        if (dimSide == 'below') {
          if (cutDate != null) cutoffEndDate = cutDate;
          if (bal != null) {
            cutoffClosingBalanceCents = bal;
            candidates.add(
              BalanceCandidate(
                amountCents: bal,
                label: 'Saldo na linha de corte (${dateStr ?? 'fim do mês'})',
                pageIndex: (rawCut['pageIndex'] as num?)?.toInt() ?? 0,
                snippet: rawCut['label']?.toString() ?? 'Corte fim do mês',
                kind: BalanceCandidateKind.cutoffLine,
                confidence: 0.99,
                date: cutDate,
                docId: docId,
                fileName: fileName,
                sha256: effectiveHash,
              ),
            );
          }
        } else if (dimSide == 'above' && cutDate != null) {
          cutoffStartDate = cutDate;
        }
      }
    }

    // 6. Ordenação e ambiguidade de saldo (ignora abertura como candidato de fechamento).
    final closingPool =
        candidates
            .where((c) => c.kind != BalanceCandidateKind.openingLabel)
            .toList()
          ..sort((a, b) {
            final cmp = a.priorityRank.compareTo(b.priorityRank);
            if (cmp != 0) return cmp;
            return b.confidence.compareTo(a.confidence);
          });

    BalanceCandidate? chosen;
    var ambiguous = false;
    if (closingPool.isNotEmpty) {
      final hasClosingOrCutoff = closingPool.any(
        (c) =>
            c.kind == BalanceCandidateKind.cutoffLine ||
            c.kind == BalanceCandidateKind.closingLabel ||
            c.kind == BalanceCandidateKind.lastTransaction,
      );
      if (hasClosingOrCutoff) {
        chosen = closingPool.first;
        // Se existe mais de um candidato forte (closing/lastTx/cutoff) com valores divergentes, marca ambíguo.
        final strongValues = closingPool
            .where(
              (c) =>
                  c.kind == BalanceCandidateKind.cutoffLine ||
                  c.kind == BalanceCandidateKind.closingLabel ||
                  c.kind == BalanceCandidateKind.lastTransaction,
            )
            .map((c) => c.amountCents)
            .toSet();
        if (strongValues.length > 1 && cutoffClosingBalanceCents == null) {
          ambiguous = true;
        }
      } else {
        // Só restou "saldo atual" de cabeçalho — NUNCA escolher silenciosamente se houver risco de mês seguinte!
        chosen = closingPool.first;
        ambiguous = true;
      }
    }

    return ParsedStatement(
      docId: docId,
      fileName: fileName,
      sha256: effectiveHash,
      isBetel: isBetel,
      periodStart: periodStart,
      periodEnd: periodEnd,
      detectedMonthKeys: detectedMonths,
      openingBalanceCents: openingBalanceCents,
      closingBalanceCents: chosen?.amountCents,
      chosenClosingCandidate: chosen,
      balanceCandidates: closingPool,
      hasAmbiguousBalance: ambiguous,
      transactions: transactions,
      crossesMonths: detectedMonths.length > 1,
      textAvailable: true,
      cutoffClosingBalanceCents: cutoffClosingBalanceCents,
      cutoffStartDate: cutoffStartDate,
      cutoffEndDate: cutoffEndDate,
    );
  }

  static StatementTransaction? _tryParseTransactionLine({
    required String rawLine,
    required int defaultYear,
    required int pageIndex,
  }) {
    DateTime? txDate;
    String rest = rawLine;
    final fullMatch = _fullDateRegex.firstMatch(rawLine);
    if (fullMatch != null && fullMatch.start <= 2) {
      txDate = DateTime(
        int.parse(fullMatch.group(3)!),
        int.parse(fullMatch.group(2)!),
        int.parse(fullMatch.group(1)!),
      );
      rest = rawLine.substring(fullMatch.end).trim();
    } else {
      final shortMatch = _shortDateRegex.firstMatch(rawLine);
      if (shortMatch != null && shortMatch.start <= 2) {
        txDate = DateTime(
          defaultYear,
          int.parse(shortMatch.group(2)!),
          int.parse(shortMatch.group(1)!),
        );
        rest = rawLine.substring(shortMatch.end).trim();
      }
    }
    if (txDate == null) return null;

    final matches = _brlSignedRegex.allMatches(rest).toList();
    if (matches.isEmpty) return null;

    final firstAmtMatch = matches.first;
    final description = rest
        .substring(0, firstAmtMatch.start)
        .replaceAll(RegExp(r'[\s|–—-]+$'), '')
        .trim();
    if (description.isEmpty) return null;

    final nDesc = _norm(description);
    // Ignora linhas puras de resumo/saldo anterior que não são transações reais
    if (nDesc == 'saldo anterior' ||
        nDesc == 'saldo inicial' ||
        nDesc == 'saldo final' ||
        nDesc == 'saldo atual') {
      return null;
    }

    final amountCents = parseSignedBrlToCents(
      firstAmtMatch.group(1)!,
      suffix: firstAmtMatch.group(2),
    );
    if (amountCents == null) return null;

    int? runningBal;
    if (matches.length >= 2) {
      final lastAmtMatch = matches.last;
      runningBal = parseSignedBrlToCents(
        lastAmtMatch.group(1)!,
        suffix: lastAmtMatch.group(2),
      );
    }

    final kind = _classifyTransaction(nDesc, amountCents);
    return StatementTransaction(
      date: txDate,
      description: description,
      amountCents: amountCents,
      runningBalanceCents: runningBal,
      kind: kind,
      pageIndex: pageIndex,
      rawLine: rawLine,
    );
  }

  static StatementTransactionKind _classifyTransaction(
    String nDesc,
    int amountCents,
  ) {
    if (nDesc.contains('torre de vigia') ||
        nDesc.contains('associacao torre') ||
        nDesc.contains('watchtower') ||
        nDesc.contains('atcj') ||
        nDesc.contains('betel')) {
      return StatementTransactionKind.betelTransfer;
    }
    if (nDesc.contains('donate.jw.org') ||
        nDesc.contains('donativo eletron') ||
        nDesc.contains('pix donativo') ||
        nDesc.contains('electronic donat')) {
      return StatementTransactionKind.electronicDonation;
    }
    if (nDesc.contains('tarifa') ||
        nDesc.contains('taxa ') ||
        nDesc.contains('iof') ||
        nDesc.contains('anuidade') ||
        nDesc.contains('manutencao de conta') ||
        nDesc.contains('ted/doc')) {
      return StatementTransactionKind.fee;
    }
    if (nDesc.contains('rendiment') ||
        nDesc.contains('juros') ||
        nDesc.contains('remunerac') ||
        nDesc.contains('cdi') ||
        nDesc.contains('cofrinho')) {
      return StatementTransactionKind.interest;
    }
    if (amountCents > 0) return StatementTransactionKind.deposit;
    if (amountCents < 0) return StatementTransactionKind.withdrawal;
    return StatementTransactionKind.unknown;
  }

  static int? _extractLastSignedAmount(String line) {
    final matches = _brlSignedRegex.allMatches(line).toList();
    if (matches.isEmpty) return null;
    final last = matches.last;
    return parseSignedBrlToCents(last.group(1)!, suffix: last.group(2));
  }

  /// Compõe 1, 2, 3+ extratos de forma determinística (independente da ordem de anexação).
  static StatementSetReport composeMonthlyStatements({
    required String targetMonthKey,
    required List<ParsedStatement> statements,
    List<String>? userOrderDocIds,
  }) {
    final issues = <StatementSetIssue>[];
    if (statements.isEmpty) {
      return StatementSetReport(
        targetMonthKey: targetMonthKey,
        orderedStatements: const [],
      );
    }

    // Detecta duplicados por SHA-256 (mantendo o primeiro no conjunto efetivo).
    final seenHashes = <String, String>{};
    final deduped = <ParsedStatement>[];
    for (final st in statements) {
      if (!st.textAvailable) {
        issues.add(
          StatementSetIssue(
            kind: StatementSetIssueKind.missingTextLayer,
            message:
                '${st.fileName} não possui texto extraível; confira ou use o PDF original antes do corte.',
            docIds: [st.docId],
          ),
        );
      }
      final prevId = seenHashes[st.sha256];
      if (prevId != null) {
        issues.add(
          StatementSetIssue(
            kind: StatementSetIssueKind.duplicateHash,
            message:
                'Extrato duplicado detectado (mesmo SHA-256): ${st.fileName}.',
            docIds: [prevId, st.docId],
          ),
        );
        continue;
      }
      seenHashes[st.sha256] = st.docId;
      deduped.add(st);
    }

    // Ordenação: manual do usuário se fornecida; senão cronológica por (effectiveEndDate, effectiveStartDate, fileName).
    final ordered = List<ParsedStatement>.from(deduped);
    if (userOrderDocIds != null && userOrderDocIds.isNotEmpty) {
      ordered.sort((a, b) {
        final ia = userOrderDocIds.indexOf(a.docId);
        final ib = userOrderDocIds.indexOf(b.docId);
        if (ia != -1 && ib != -1) return ia.compareTo(ib);
        if (ia != -1) return -1;
        if (ib != -1) return 1;
        return _compareChronological(a, b);
      });
    } else {
      ordered.sort(_compareChronological);
    }

    // Verifica cruzamento de mês, divergência com a pasta, ambiguidade de saldo.
    final monthEndDate = _endOfMonth(targetMonthKey);
    for (final st in ordered) {
      if (st.crossesMonths && st.cutoffClosingBalanceCents == null) {
        issues.add(
          StatementSetIssue(
            kind: StatementSetIssueKind.crossesMonthBoundary,
            message:
                '${st.fileName} abrange mais de um mês (${st.detectedMonthKeys.join(', ')}); demarque o corte do mês.',
            docIds: [st.docId],
          ),
        );
      }
      if (st.detectedMonthKeys.isNotEmpty &&
          !st.detectedMonthKeys.contains(targetMonthKey)) {
        issues.add(
          StatementSetIssue(
            kind: StatementSetIssueKind.folderMonthMismatch,
            message:
                '${st.fileName} indica período (${st.detectedMonthKeys.join(', ')}), divergente da pasta $targetMonthKey.',
            docIds: [st.docId],
          ),
        );
      }
      if (st.hasAmbiguousBalance) {
        issues.add(
          StatementSetIssue(
            kind: StatementSetIssueKind.ambiguousBalance,
            message:
                'Saldo final ambíguo em ${st.fileName}; confirme o candidato correto (evite "saldo atual" de cabeçalho).',
            docIds: [st.docId],
          ),
        );
      }
    }

    // Verifica sobreposição, lacuna e encadeamento quebrado entre extratos consecutivos.
    for (var i = 0; i < ordered.length - 1; i++) {
      final prev = ordered[i];
      final next = ordered[i + 1];
      final prevEnd = prev.effectiveEndDate;
      final nextStart = next.effectiveStartDate;
      if (prevEnd != null && nextStart != null) {
        final dayDiff = nextStart.difference(prevEnd).inDays;
        if (dayDiff < 0) {
          issues.add(
            StatementSetIssue(
              kind: StatementSetIssueKind.periodOverlap,
              message:
                  'Sobreposição de período entre ${prev.fileName} e ${next.fileName}.',
              docIds: [prev.docId, next.docId],
            ),
          );
        } else if (dayDiff > 1) {
          issues.add(
            StatementSetIssue(
              kind: StatementSetIssueKind.periodGap,
              message:
                  'Lacuna de ${dayDiff - 1} dia(s) entre ${prev.fileName} e ${next.fileName}.',
              docIds: [prev.docId, next.docId],
            ),
          );
        }
      }
      final prevClose = prev.effectiveClosingBalanceCents;
      final nextOpen = next.openingBalanceCents;
      if (prevClose != null && nextOpen != null && prevClose != nextOpen) {
        issues.add(
          StatementSetIssue(
            kind: StatementSetIssueKind.brokenChain,
            message:
                'Encadeamento quebrado: saldo final de ${prev.fileName} diverge do saldo inicial de ${next.fileName}.',
            docIds: [prev.docId, next.docId],
          ),
        );
      }
    }

    // Item 1 é sempre o saldo do extrato que FECHA o mês alvo (maior data efetiva até o corte/fim do mês).
    final allCandidates = <BalanceCandidate>[];
    for (final st in ordered) {
      allCandidates.addAll(st.balanceCandidates);
    }

    ParsedStatement closingStmt = ordered.last;
    if (monthEndDate != null) {
      final upToEnd = ordered.where((st) {
        final end = st.effectiveEndDate;
        return st.cutoffClosingBalanceCents != null ||
            (end != null && !end.isAfter(monthEndDate));
      }).toList();
      if (upToEnd.isNotEmpty) {
        upToEnd.sort(_compareChronological);
        closingStmt = upToEnd.last;
      } else {
        // Preferência para extrato que contenha o mês alvo e tenha corte definido.
        final matching = ordered
            .where((st) => st.detectedMonthKeys.contains(targetMonthKey))
            .toList();
        if (matching.isNotEmpty) {
          closingStmt = matching.last;
        }
      }
    }

    final item1 = closingStmt.chosenClosingCandidate;
    final usedCutoff = closingStmt.cutoffClosingBalanceCents != null;
    return StatementSetReport(
      targetMonthKey: targetMonthKey,
      orderedStatements: ordered,
      item1Candidate: item1,
      allClosingCandidates: allCandidates,
      issues: issues,
      closingStatementId: closingStmt.docId,
      usedCutoff: usedCutoff,
    );
  }

  static int _compareChronological(ParsedStatement a, ParsedStatement b) {
    final ea = a.effectiveEndDate;
    final eb = b.effectiveEndDate;
    if (ea != null && eb != null) {
      final cmp = ea.compareTo(eb);
      if (cmp != 0) return cmp;
    } else if (ea != null) {
      return 1;
    } else if (eb != null) {
      return -1;
    }
    final sa = a.effectiveStartDate;
    final sb = b.effectiveStartDate;
    if (sa != null && sb != null) {
      final cmp = sa.compareTo(sb);
      if (cmp != 0) return cmp;
    }
    return a.fileName.compareTo(b.fileName);
  }

  static DateTime? _endOfMonth(String monthKey) {
    final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(monthKey.trim());
    if (m == null) return null;
    final y = int.parse(m.group(1)!);
    final mo = int.parse(m.group(2)!);
    return DateTime(y, mo + 1, 0);
  }

  /// Deriva sugestões conferíveis para os itens 2, 3, 5, 7 e 8 (nunca aplicadas sem aceite explícito).
  static List<ReconciliationSuggestion> suggestReconciliationItems({
    required String targetMonthKey,
    required List<ParsedStatement> statements,
    required List<HubS26Row> hubRows,
    bool isOtherAccount = false,
  }) {
    final suggestions = <ReconciliationSuggestion>[];
    final allTxs = <({ParsedStatement stmt, StatementTransaction tx})>[];
    for (final st in statements) {
      for (final tx in st.transactions) {
        if (tx.monthKey == targetMonthKey) {
          allTxs.add((stmt: st, tx: tx));
        }
      }
    }

    // Item 3 — Tarifas/taxas bancárias presentes no extrato e não lançadas no S-26
    for (final rec in allTxs) {
      if (rec.tx.kind == StatementTransactionKind.fee &&
          rec.tx.amountCents < 0) {
        final feeCents = rec.tx.amountCents.abs();
        final matchedHub = hubRows.any(
          (r) =>
              r.symbol == 'G' &&
              r.amountCents == feeCents &&
              _norm(r.description).contains('tarifa'),
        );
        if (!matchedHub) {
          suggestions.add(
            ReconciliationSuggestion(
              itemNumber: 3,
              isOtherAccount: isOtherAccount,
              label: 'Taxa bancária não lançada (${rec.tx.dateBr})',
              amountCents: feeCents,
              reference: rec.tx.description,
              provenance: FieldProvenance(
                origin: ValueOrigin.attachedDoc,
                docId: rec.stmt.docId,
                fileName: rec.stmt.fileName,
                sha256: rec.stmt.sha256,
                pageIndex: rec.tx.pageIndex,
                snippet: rec.tx.rawLine,
                confidence: 0.85,
              ),
            ),
          );
        }
      }

      // Item 7 — Rendimentos/juros presentes no extrato e não lançados no S-26 (símbolo J)
      if (rec.tx.kind == StatementTransactionKind.interest &&
          rec.tx.amountCents > 0) {
        final intCents = rec.tx.amountCents;
        final matchedHub = hubRows.any(
          (r) => r.symbol == 'J' && r.amountCents == intCents,
        );
        if (!matchedHub) {
          suggestions.add(
            ReconciliationSuggestion(
              itemNumber: 7,
              isOtherAccount: isOtherAccount,
              label: 'Juros/rendimento não lançado (${rec.tx.dateBr})',
              amountCents: intCents,
              reference: rec.tx.description,
              provenance: FieldProvenance(
                origin: ValueOrigin.attachedDoc,
                docId: rec.stmt.docId,
                fileName: rec.stmt.fileName,
                sha256: rec.stmt.sha256,
                pageIndex: rec.tx.pageIndex,
                snippet: rec.tx.rawLine,
                confidence: 0.85,
              ),
            ),
          );
        }
      }

      // Item 8 (conta bancária apenas) — Donativos eletrônicos / PIX donate.jw.org fora do CE
      if (!isOtherAccount &&
          rec.tx.kind == StatementTransactionKind.electronicDonation &&
          rec.tx.amountCents > 0) {
        final ceCents = rec.tx.amountCents;
        final matchedHub = hubRows.any(
          (r) => r.symbol == 'CE' && r.amountCents == ceCents,
        );
        if (!matchedHub) {
          suggestions.add(
            ReconciliationSuggestion(
              itemNumber: 8,
              isOtherAccount: false,
              label: 'Donativo eletrônico não lançado (${rec.tx.dateBr})',
              amountCents: ceCents,
              reference: rec.tx.description,
              provenance: FieldProvenance(
                origin: ValueOrigin.attachedDoc,
                docId: rec.stmt.docId,
                fileName: rec.stmt.fileName,
                sha256: rec.stmt.sha256,
                pageIndex: rec.tx.pageIndex,
                snippet: rec.tx.rawLine,
                confidence: 0.82,
              ),
            ),
          );
        }
      }
    }

    // Item 2 — Depósitos lançados no S-26 (símbolo D / O+C depositados) ausentes no extrato do mês
    final depositAmountsInStmt = allTxs
        .where((r) => r.tx.amountCents > 0)
        .map((r) => r.tx.amountCents)
        .toList();
    for (final row in hubRows) {
      if (row.symbol == 'D' && row.amountCents > 0) {
        final matchIdx = depositAmountsInStmt.indexOf(row.amountCents);
        if (matchIdx == -1) {
          suggestions.add(
            ReconciliationSuggestion(
              itemNumber: 2,
              isOtherAccount: isOtherAccount,
              label: 'Depósito em trânsito (dia ${row.day})',
              amountCents: row.amountCents,
              reference: row.description,
              provenance: FieldProvenance(
                origin: ValueOrigin.hubDoc,
                snippet: '${row.day} ${row.description} [D]',
                confidence: 0.78,
              ),
            ),
          );
        } else {
          depositAmountsInStmt.removeAt(matchIdx);
        }
      }
    }

    // Item 5 — Remessas/pagamentos lançados no S-26 (símbolo G / Betel) não compensados no extrato
    final debitAmountsInStmt = allTxs
        .where((r) => r.tx.amountCents < 0)
        .map((r) => r.tx.amountCents.abs())
        .toList();
    for (final row in hubRows) {
      if (row.symbol == 'G' && row.amountCents > 0) {
        final matchIdx = debitAmountsInStmt.indexOf(row.amountCents);
        if (matchIdx == -1) {
          suggestions.add(
            ReconciliationSuggestion(
              itemNumber: 5,
              isOtherAccount: isOtherAccount,
              label: 'Pagamento/remessa não compensado (dia ${row.day})',
              amountCents: row.amountCents,
              reference: row.description,
              provenance: FieldProvenance(
                origin: ValueOrigin.hubDoc,
                snippet: '${row.day} ${row.description} [G]',
                confidence: 0.75,
              ),
            ),
          );
        } else {
          debitAmountsInStmt.removeAt(matchIdx);
        }
      }
    }

    return suggestions;
  }

  /// Extrai linhas de lançamento do texto de um S-26 (HUB) para cruzamento com extratos.
  static List<HubS26Row> parseHubS26Rows(String s26Text) {
    final rows = <HubS26Row>[];
    final txRow = RegExp(
      r'^\s*(\d{1,2})\s+(.+?)\s+(CE|GP|O|C|D|G|J|F)\s+(?:R\$\s*)?([\d.,]+)',
    );
    for (final raw in s26Text.split(RegExp(r'\r?\n'))) {
      final m = txRow.firstMatch(raw.trim());
      if (m == null) continue;
      final day = int.tryParse(m.group(1)!) ?? 0;
      final desc = m.group(2)!.trim();
      final sym = m.group(3)!;
      final cents = parseSignedBrlToCents(m.group(4)!) ?? 0;
      if (day >= 1 && day <= 31 && cents > 0) {
        rows.add(
          HubS26Row(
            day: day,
            description: desc,
            symbol: sym,
            amountCents: cents,
            isDepositLike: sym == 'D',
          ),
        );
      }
    }
    return rows;
  }
}
