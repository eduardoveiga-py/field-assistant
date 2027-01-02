import 'congregation_accounts_models.dart';
import 'statement_reconciliation_engine.dart';

/// Resultado da trava obrigatória antes de carimbar o Confronto no S-26 (§§ 38–39).
class StampLockValidationResult {
  final bool canStamp;
  final bool balancedConta;
  final bool balancedOutraConta;
  final int diffContaCents;
  final int diffOutraContaCents;
  final bool continuityOk;
  final List<String> blockingReasons;
  final List<String> warnings;

  const StampLockValidationResult({
    required this.canStamp,
    required this.balancedConta,
    required this.balancedOutraConta,
    required this.diffContaCents,
    required this.diffOutraContaCents,
    required this.continuityOk,
    this.blockingReasons = const [],
    this.warnings = const [],
  });
}

/// Resultado da validação de leitura do conjunto S-26 / S-30 / TO-62 (§§ 33–37, §§ 40–44).
class HubValidationFinding {
  final String code;
  final String sectionRef;
  final String message;
  final bool isBlocking;

  const HubValidationFinding({
    required this.code,
    required this.sectionRef,
    required this.message,
    this.isBlocking = false,
  });
}

/// Grande despesa prevista (§ 10, § 43): reserva futura, nunca somada como despesa do mês.
class PlannedLargeExpense {
  final String id;
  final String description;
  final String targetDateBr;
  final int estimatedCents;
  final String? paidMonthKey;

  const PlannedLargeExpense({
    required this.id,
    required this.description,
    required this.targetDateBr,
    required this.estimatedCents,
    this.paidMonthKey,
  });

  bool get isPaid => paidMonthKey != null && paidMonthKey!.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'id': id,
    'description': description,
    'targetDateBr': targetDateBr,
    'estimatedCents': estimatedCents,
    if (paidMonthKey != null && paidMonthKey!.isNotEmpty)
      'paidMonthKey': paidMonthKey,
  };

  factory PlannedLargeExpense.fromJson(Map<String, dynamic> json) =>
      PlannedLargeExpense(
        id: json['id']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        targetDateBr: json['targetDateBr']?.toString() ?? '',
        estimatedCents: (json['estimatedCents'] as num?)?.toInt() ?? 0,
        paidMonthKey: json['paidMonthKey']?.toString(),
      );
}

/// Registro de ocorrência de diferença nas contas (§ 49).
class AccountDifferenceRecord {
  final String id;
  final String originMonthKey;
  final String description;
  final int amountCents; // positivo ou negativo
  final bool secretaryNotified;
  final bool analyzedByCommittee; // secretário + coordenador + servo
  final String? adjustmentS24DocId;
  final String? adjustmentMonthKey;
  final bool suspectedFraudOrTheft;
  final List<String> twoInvestigators;
  final bool to5Sent;
  final bool verifiedInS26;
  final bool closed;
  final String createdAtIso;
  final String? notes;

  const AccountDifferenceRecord({
    required this.id,
    required this.originMonthKey,
    required this.description,
    required this.amountCents,
    this.secretaryNotified = false,
    this.analyzedByCommittee = false,
    this.adjustmentS24DocId,
    this.adjustmentMonthKey,
    this.suspectedFraudOrTheft = false,
    this.twoInvestigators = const [],
    this.to5Sent = false,
    this.verifiedInS26 = false,
    this.closed = false,
    required this.createdAtIso,
    this.notes,
  });

  List<String> get openChecklistWarnings {
    if (closed) return const [];
    final out = <String>[];
    if (!secretaryNotified) {
      out.add('§ 49: Comunique imediatamente o secretário sobre a diferença.');
    }
    if (!analyzedByCommittee) {
      out.add(
        '§ 49: Falta análise conjunta (secretário + coordenador + servo de contas).',
      );
    }
    if (suspectedFraudOrTheft) {
      if (twoInvestigators.length < 2) {
        out.add(
          '§ 49: Suspeita de fraude/perda exige 2 irmãos investigadores.',
        );
      }
      if (!to5Sent) {
        out.add(
          '§ 49: Suspeita de fraude/perda exige envio do relatório TO-5.',
        );
      }
    } else if (adjustmentS24DocId == null || adjustmentS24DocId!.isEmpty) {
      out.add('§ 49: Anexe o S-24 de ajuste assinado pelos três irmãos.');
    }
    if (!verifiedInS26) {
      out.add('§ 49: Confirme que o ajuste apareceu no S-26 do mês corrente.');
    }
    return out;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'originMonthKey': originMonthKey,
    'description': description,
    'amountCents': amountCents,
    'secretaryNotified': secretaryNotified,
    'analyzedByCommittee': analyzedByCommittee,
    if (adjustmentS24DocId != null) 'adjustmentS24DocId': adjustmentS24DocId,
    if (adjustmentMonthKey != null) 'adjustmentMonthKey': adjustmentMonthKey,
    'suspectedFraudOrTheft': suspectedFraudOrTheft,
    if (twoInvestigators.isNotEmpty) 'twoInvestigators': twoInvestigators,
    'to5Sent': to5Sent,
    'verifiedInS26': verifiedInS26,
    'closed': closed,
    'createdAtIso': createdAtIso,
    if (notes != null && notes!.isNotEmpty) 'notes': notes,
  };

  factory AccountDifferenceRecord.fromJson(Map<String, dynamic> json) =>
      AccountDifferenceRecord(
        id: json['id']?.toString() ?? '',
        originMonthKey: json['originMonthKey']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        amountCents: (json['amountCents'] as num?)?.toInt() ?? 0,
        secretaryNotified: json['secretaryNotified'] == true,
        analyzedByCommittee: json['analyzedByCommittee'] == true,
        adjustmentS24DocId: json['adjustmentS24DocId']?.toString(),
        adjustmentMonthKey: json['adjustmentMonthKey']?.toString(),
        suspectedFraudOrTheft: json['suspectedFraudOrTheft'] == true,
        twoInvestigators:
            (json['twoInvestigators'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
        to5Sent: json['to5Sent'] == true,
        verifiedInS26: json['verifiedInS26'] == true,
        closed: json['closed'] == true,
        createdAtIso: json['createdAtIso']?.toString() ?? '',
        notes: json['notes']?.toString(),
      );
}

enum BetelMatchStatus {
  conferred('conferred', 'Conferido'),
  awaitingNextMonth('awaiting_next_month', 'Aguardando mês seguinte'),
  irregularityReported(
    'irregularity_reported',
    'Irregularidade comunicada ao Dep. Financeiro',
  );

  final String code;
  final String label;
  const BetelMatchStatus(this.code, this.label);

  static BetelMatchStatus fromCode(String? raw) {
    for (final s in values) {
      if (s.code == raw || s.name == raw) return s;
    }
    return BetelMatchStatus.awaitingNextMonth;
  }
}

/// Conferência linha a linha TO-62 × carta de agradecimento / extrato de Betel (§§ 26–28, §§ 46–48).
class To62BetelCheckRecord {
  final String monthKey;
  final String submittedDateBr;
  final int worldWorkBoxesCents;
  final int resolutionCents;
  final int surplusAddedToResolutionCents;
  final int betelDebitsDeductedFirstCents;
  final bool reviewedBySecretaryOrPayer;
  final bool jwOrgConfirmationArchived;
  final bool receiptArchived;
  final BetelMatchStatus status;
  final String? financeDeptNotifiedDateBr;
  final String? notes;

  const To62BetelCheckRecord({
    required this.monthKey,
    this.submittedDateBr = '',
    this.worldWorkBoxesCents = 0,
    this.resolutionCents = 0,
    this.surplusAddedToResolutionCents = 0,
    this.betelDebitsDeductedFirstCents = 0,
    this.reviewedBySecretaryOrPayer = false,
    this.jwOrgConfirmationArchived = false,
    this.receiptArchived = false,
    this.status = BetelMatchStatus.awaitingNextMonth,
    this.financeDeptNotifiedDateBr,
    this.notes,
  });

  int get expectedTotalCents =>
      worldWorkBoxesCents +
      resolutionCents +
      surplusAddedToResolutionCents -
      betelDebitsDeductedFirstCents;

  bool get isOnTime =>
      submittedDateBr.isNotEmpty &&
      CongregationAccountsState.isTo62DateOnTime(monthKey, submittedDateBr);

  List<String> get warnings {
    final w = <String>[];
    if (submittedDateBr.isEmpty) {
      w.add(
        '§ 26: Informe a data obrigatória de envio do TO-62 (prazo dia 6).',
      );
    } else if (!isOnTime) {
      w.add('§ 26: TO-62 enviado após o dia 6 ($submittedDateBr).');
    }
    if (!reviewedBySecretaryOrPayer) {
      w.add('§ 27: Falta revisão do secretário ou pagador aprovado.');
    }
    if (!jwOrgConfirmationArchived || !receiptArchived) {
      w.add('§ 27: Arquive a confirmação do jw.org e o comprovante do envio.');
    }
    if (status == BetelMatchStatus.irregularityReported &&
        (financeDeptNotifiedDateBr == null ||
            financeDeptNotifiedDateBr!.trim().isEmpty)) {
      w.add('§ 48: Registre a data em que o Dep. Financeiro foi notificado.');
    }
    return w;
  }

  Map<String, dynamic> toJson() => {
    'monthKey': monthKey,
    'submittedDateBr': submittedDateBr,
    'worldWorkBoxesCents': worldWorkBoxesCents,
    'resolutionCents': resolutionCents,
    'surplusAddedToResolutionCents': surplusAddedToResolutionCents,
    'betelDebitsDeductedFirstCents': betelDebitsDeductedFirstCents,
    'reviewedBySecretaryOrPayer': reviewedBySecretaryOrPayer,
    'jwOrgConfirmationArchived': jwOrgConfirmationArchived,
    'receiptArchived': receiptArchived,
    'status': status.code,
    if (financeDeptNotifiedDateBr != null)
      'financeDeptNotifiedDateBr': financeDeptNotifiedDateBr,
    if (notes != null && notes!.isNotEmpty) 'notes': notes,
  };

  factory To62BetelCheckRecord.fromJson(
    Map<String, dynamic> json,
  ) => To62BetelCheckRecord(
    monthKey: json['monthKey']?.toString() ?? '',
    submittedDateBr: json['submittedDateBr']?.toString() ?? '',
    worldWorkBoxesCents: (json['worldWorkBoxesCents'] as num?)?.toInt() ?? 0,
    resolutionCents: (json['resolutionCents'] as num?)?.toInt() ?? 0,
    surplusAddedToResolutionCents:
        (json['surplusAddedToResolutionCents'] as num?)?.toInt() ?? 0,
    betelDebitsDeductedFirstCents:
        (json['betelDebitsDeductedFirstCents'] as num?)?.toInt() ?? 0,
    reviewedBySecretaryOrPayer: json['reviewedBySecretaryOrPayer'] == true,
    jwOrgConfirmationArchived: json['jwOrgConfirmationArchived'] == true,
    receiptArchived: json['receiptArchived'] == true,
    status: BetelMatchStatus.fromCode(json['status']?.toString()),
    financeDeptNotifiedDateBr: json['financeDeptNotifiedDateBr']?.toString(),
    notes: json['notes']?.toString(),
  );
}

enum ExpenseApprovalBasis {
  coordinatorLimit,
  singleResolution,
  permanentResolution,
  cfsrAgreement,
}

enum ExpensePaymentMethod {
  bankTransferOrPix,
  debitCard,
  autoDebitOrScheduledPix,
  cashFromDonations,
}

/// Metadados de aprovação e segregação de funções por despesa (§ 4, §§ 20–25, § 29, Ap. A § 2, Ap. E).
class ExpenseApprovalMeta {
  final String approvedBy;
  final String paidBy;
  final String dateBr;
  final String reference;
  final int amountCents;
  final ExpenseApprovalBasis basis;
  final String? resolutionDocId;
  final ExpensePaymentMethod paymentMethod;
  final bool s24IssuedBeforeCash;
  final bool receiptVerified;

  const ExpenseApprovalMeta({
    required this.approvedBy,
    required this.paidBy,
    required this.dateBr,
    this.reference = '',
    required this.amountCents,
    required this.basis,
    this.resolutionDocId,
    this.paymentMethod = ExpensePaymentMethod.bankTransferOrPix,
    this.s24IssuedBeforeCash = false,
    this.receiptVerified = false,
  });

  List<String> validateSegregation({
    required String accountsServantName,
    required List<String> approvedPayers,
    required int coordinatorLimitCents,
  }) {
    final w = <String>[];
    final appNorm = approvedBy.trim().toLowerCase();
    final payNorm = paidBy.trim().toLowerCase();
    final srvNorm = accountsServantName.trim().toLowerCase();
    if (appNorm.isNotEmpty && payNorm.isNotEmpty && appNorm == payNorm) {
      w.add(
        'Segregação (§ 4/§ 20): Quem aprova não pode pagar a mesma despesa.',
      );
    }
    if (srvNorm.isNotEmpty && payNorm.isNotEmpty && srvNorm == payNorm) {
      w.add('Segregação (§ 4): O servo de contas não pode efetuar pagamentos.');
    }
    if (approvedPayers.isNotEmpty &&
        payNorm.isNotEmpty &&
        !approvedPayers.any((p) => p.trim().toLowerCase() == payNorm)) {
      w.add('§ 4: Pagador "$paidBy" não consta na lista de 2–5 aprovados.');
    }
    if (basis == ExpenseApprovalBasis.coordinatorLimit &&
        coordinatorLimitCents > 0 &&
        amountCents > coordinatorLimitCents) {
      w.add(
        '§ 20.3: Despesa acima do limite do coordenador exige resolução arquivada.',
      );
    }
    if (basis != ExpenseApprovalBasis.coordinatorLimit &&
        (resolutionDocId == null || resolutionDocId!.isEmpty)) {
      w.add(
        '§ 22: Vincule o documento da resolução/acordo que aprova o gasto.',
      );
    }
    if (paymentMethod == ExpensePaymentMethod.cashFromDonations &&
        !s24IssuedBeforeCash) {
      w.add(
        'Ap. E: Pagamento em espécie exige S-24 emitido antes da retirada.',
      );
    }
    return w;
  }
}

/// Ficha administrativa da conta bancária (§§ 3–5) — estritamente SEM credenciais, senhas, PIN ou CVV.
class BankAccountReferenceSheet {
  final String bankName;
  final String agencyMasked;
  final String accountMasked;
  final List<String> holders;
  final List<String> notificationRecipients;
  final bool debitCardEnabled;
  final bool autoDebitAuthorized;

  const BankAccountReferenceSheet({
    this.bankName = '',
    this.agencyMasked = '',
    this.accountMasked = '',
    this.holders = const [],
    this.notificationRecipients = const [],
    this.debitCardEnabled = false,
    this.autoDebitAuthorized = false,
  });

  Map<String, dynamic> toJson() => {
    'bankName': bankName,
    'agencyMasked': agencyMasked,
    'accountMasked': accountMasked,
    'holders': holders,
    'notificationRecipients': notificationRecipients,
    'debitCardEnabled': debitCardEnabled,
    'autoDebitAuthorized': autoDebitAuthorized,
  };

  factory BankAccountReferenceSheet.fromJson(Map<String, dynamic> json) =>
      BankAccountReferenceSheet(
        bankName: json['bankName']?.toString() ?? '',
        agencyMasked: json['agencyMasked']?.toString() ?? '',
        accountMasked: json['accountMasked']?.toString() ?? '',
        holders:
            (json['holders'] as List?)?.map((e) => e.toString()).toList() ??
            const [],
        notificationRecipients:
            (json['notificationRecipients'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
        debitCardEnabled: json['debitCardEnabled'] == true,
        autoDebitAuthorized: json['autoDebitAuthorized'] == true,
      );
}

enum ArchiveLifecycleState {
  inProgress('Em andamento'),
  closed('Fechado'),
  audited('Auditado'),
  archive7y('Arquivo (7 anos)'),
  eligibleForDisposal('Elegível a descarte (§ 52)');

  final String label;
  const ArchiveLifecycleState(this.label);
}

/// Registro auditável da destruição guiada de cópias de S-24 pós-auditoria (§ 55).
class S24DestructionRecord {
  final String quarterKey;
  final String destroyedDateBr;
  final String responsibleName;
  final String? nextPeriodExceptionNote;

  const S24DestructionRecord({
    required this.quarterKey,
    required this.destroyedDateBr,
    required this.responsibleName,
    this.nextPeriodExceptionNote,
  });

  Map<String, dynamic> toJson() => {
    'quarterKey': quarterKey,
    'destroyedDateBr': destroyedDateBr,
    'responsibleName': responsibleName,
    if (nextPeriodExceptionNote != null && nextPeriodExceptionNote!.isNotEmpty)
      'nextPeriodExceptionNote': nextPeriodExceptionNote,
  };

  factory S24DestructionRecord.fromJson(Map<String, dynamic> json) =>
      S24DestructionRecord(
        quarterKey: json['quarterKey']?.toString() ?? '',
        destroyedDateBr: json['destroyedDateBr']?.toString() ?? '',
        responsibleName: json['responsibleName']?.toString() ?? '',
        nextPeriodExceptionNote: json['nextPeriodExceptionNote']?.toString(),
      );
}

/// Cálculo oficial do Saldo Limite (§ 8):
/// Base = soma de "Total das despesas da congregação" (12 meses S-30) menos:
/// (1) excedente p/ obra mundial, (2) transferência CFSR acima do acordo e (3) grandes despesas previstas pagas.
/// Nunca projeta `< 12` meses como valor aprovável.
class OfficialSaldoLimiteResult {
  final int monthsUsed;
  final int rawTotalExpensesCents;
  final int deductionsCents;
  final int adjustedBase12mCents;
  final int monthlyAverageCents;
  final int min2xCents;
  final int max3xCents;
  final bool isApprovable; // true somente com 12 meses reais
  final String explanation;

  const OfficialSaldoLimiteResult({
    required this.monthsUsed,
    required this.rawTotalExpensesCents,
    required this.deductionsCents,
    required this.adjustedBase12mCents,
    required this.monthlyAverageCents,
    required this.min2xCents,
    required this.max3xCents,
    required this.isApprovable,
    required this.explanation,
  });
}

class S27bDomainValidators {
  S27bDomainValidators._();

  static OfficialSaldoLimiteResult computeOfficialSaldoLimiteBase({
    required int monthsUsed,
    required int s30TotalExpenses12mCents,
    int worldWorkSurplusDeductedCents = 0,
    int cfsrAboveAgreementDeductedCents = 0,
    int paidLargeExpensesDeductedCents = 0,
  }) {
    final deductions =
        worldWorkSurplusDeductedCents +
        cfsrAboveAgreementDeductedCents +
        paidLargeExpensesDeductedCents;
    final adjusted = (s30TotalExpenses12mCents - deductions).clamp(0, 1 << 50);
    final isApprovable = monthsUsed >= 12;
    final divisor = isApprovable ? 12.0 : (monthsUsed > 0 ? monthsUsed : 1);
    final monthlyAvg = isApprovable ? (adjusted / divisor).round() : 0;
    final min2x = monthlyAvg * 2;
    final max3x = monthlyAvg * 3;
    return OfficialSaldoLimiteResult(
      monthsUsed: monthsUsed,
      rawTotalExpensesCents: s30TotalExpenses12mCents,
      deductionsCents: deductions,
      adjustedBase12mCents: adjusted,
      monthlyAverageCents: monthlyAvg,
      min2xCents: min2x,
      max3xCents: max3x,
      isApprovable: isApprovable,
      explanation: isApprovable
          ? 'Base oficial de 12 meses completos (§ 8), deduzindo excedente obra mundial, CFSR acima do acordo e grandes despesas previstas pagas.'
          : 'Apenas $monthsUsed mês(es) disponível(is). § 8 exige 12 meses completos — não é permitido anualizar como valor aprovável sem justificativa documentada.',
    );
  }

  /// Valida se é seguro carimbar o Confronto no PDF alvo do S-26 (§§ 38–39).
  /// Aceita saldo legítimo zero ou negativo quando igual ao Resumo do PDF alvo.
  static StampLockValidationResult validateConfrontoBeforeStamp({
    required String monthKey,
    required CongregationBankReconciliation reconciliation,
    required int? targetResumoContaCents,
    required int? targetResumoOutraContaCents,
    int? previousMonthItem9Cents,
    int? currentOpeningBalanceCents,
    AccountDifferenceRecord? linkedOpenDifference,
  }) {
    final blocking = <String>[];
    final warnings = <String>[];
    final needsOther =
        CongregationBankReconciliation.usesOtherAccountReconciliationLayout(
          monthKey,
        );

    final item9 = reconciliation.item9ReconciledBalanceCents;
    final hasContaTarget = targetResumoContaCents != null;
    final diffConta = hasContaTarget ? item9 - targetResumoContaCents : 0;
    final balancedConta = hasContaTarget && diffConta == 0;

    if (!hasContaTarget) {
      blocking.add(
        'Resumo CONTA do PDF S-26 alvo não localizado — confira o PDF antes de carimbar.',
      );
    } else if (!balancedConta) {
      final hasValidDiffBypass =
          linkedOpenDifference != null && !linkedOpenDifference.closed;
      if (!hasValidDiffBypass) {
        blocking.add(
          'Diferença de ${CongregationAccountsState.formatBrl(diffConta)} no Confronto da Conta Bancária (Item 9 vs Resumo CONTA do PDF alvo). Corrija ou vincule uma ocorrência § 49 aberta.',
        );
      } else {
        warnings.add(
          'Carimbo autorizado com ocorrência § 49 aberta (${linkedOpenDifference.description}).',
        );
      }
    }

    int diffOutra = 0;
    var balancedOutra = true;
    if (needsOther) {
      final other = reconciliation.otherAccount;
      if (targetResumoOutraContaCents == null) {
        warnings.add(
          'Resumo OUTRA CONTA não encontrado no PDF S-26 alvo (layout Dez/2026+).',
        );
      } else if (other == null) {
        balancedOutra = false;
        blocking.add(
          'Confronto de Outra Conta / Betel obrigatório a partir de Dez/2026 (§ 39).',
        );
      } else {
        diffOutra =
            other.item8ReconciledBalanceCents - targetResumoOutraContaCents;
        balancedOutra = diffOutra == 0;
        if (!balancedOutra) {
          final hasValidDiffBypass =
              linkedOpenDifference != null && !linkedOpenDifference.closed;
          if (!hasValidDiffBypass) {
            blocking.add(
              'Diferença de ${CongregationAccountsState.formatBrl(diffOutra)} no Confronto de Outra Conta (Item 8 vs Resumo OUTRA CONTA).',
            );
          }
        }
      }
    }

    // Continuidade entre meses (item 9 anterior × saldo inicial do extrato atual)
    var continuityOk = true;
    if (previousMonthItem9Cents != null && currentOpeningBalanceCents != null) {
      if (previousMonthItem9Cents != currentOpeningBalanceCents) {
        continuityOk = false;
        warnings.add(
          'Quebra de continuidade: Item 9 do mês anterior (${CongregationAccountsState.formatBrl(previousMonthItem9Cents)}) diverge do saldo inicial do extrato (${CongregationAccountsState.formatBrl(currentOpeningBalanceCents)}).',
        );
      }
    }

    return StampLockValidationResult(
      canStamp: blocking.isEmpty,
      balancedConta: balancedConta,
      balancedOutraConta: balancedOutra,
      diffContaCents: diffConta,
      diffOutraContaCents: diffOutra,
      continuityOk: continuityOk,
      blockingReasons: blocking,
      warnings: warnings,
    );
  }

  /// Validador de leitura dos documentos do HUB (S-26 / S-30 / TO-62) — §§ 33–37 e §§ 40–44.
  static List<HubValidationFinding> validateHubDocumentsConsistency({
    required CongregationMonthlyLedger ledger,
    required List<HubS26Row> s26Rows,
    int? s30EndingBalanceCents,
    int? s26ResumoTotalCents,
  }) {
    final findings = <HubValidationFinding>[];

    if (ledger.diferencaDonativosS26Cents != 0) {
      findings.add(
        HubValidationFinding(
          code: 'donations_not_zero',
          sectionRef: '§ 37',
          message:
              'Categoria Donativos no S-26 não zerou (${CongregationAccountsState.formatBrl(ledger.diferencaDonativosS26Cents)}).',
          isBlocking: true,
        ),
      );
    }

    if (s30EndingBalanceCents != null &&
        s26ResumoTotalCents != null &&
        s30EndingBalanceCents != s26ResumoTotalCents) {
      findings.add(
        HubValidationFinding(
          code: 's30_s26_mismatch',
          sectionRef: '§ 44',
          message:
              'S-30 [i] (${CongregationAccountsState.formatBrl(s30EndingBalanceCents)}) diverge do Resumo do S-26 (${CongregationAccountsState.formatBrl(s26ResumoTotalCents)}).',
          isBlocking: true,
        ),
      );
    }

    for (final row in s26Rows) {
      final n = row.description.toLowerCase();
      if (row.symbol == 'CE' && (n.contains('caixa') || n.contains('cofre'))) {
        findings.add(
          HubValidationFinding(
            code: 'ce_in_cash_col',
            sectionRef: '§ 35',
            message:
                'Donativo eletrônico (CE) no dia ${row.day} parece lançado junto de caixas físicas: "${row.description}".',
          ),
        );
      }
      if (row.symbol == 'D' &&
          (n.contains('despesa') || n.contains('agua') || n.contains('luz'))) {
        findings.add(
          HubValidationFinding(
            code: 'legacy_symbol_d',
            sectionRef: '§ 33.3',
            message:
                'Símbolo "D" no dia ${row.day} indica Depósito oficialmente; verifique se "${row.description}" deveria ser "G" (gastos).',
          ),
        );
      }
    }

    return findings;
  }

  /// Determina se um S-24 pode ser excluído (bloqueia exclusão de trimestre ainda não auditado).
  static String? checkS24DeletionLock({
    required String monthKey,
    required CongregationAccountsState state,
  }) {
    final quarter = CongregationAccountsState.quarterForMonth(monthKey);
    final audited = state.audits.any(
      (a) => a.quarterKey == quarter.key && a.isCompleted,
    );
    if (!audited) {
      return 'Exclusão bloqueada: o trimestre ${quarter.label} ainda não foi auditado (§ 55). Use "Anular/corrigir" ou remova apenas anexos errados após confirmação.';
    }
    return null;
  }

  /// Calcula o estágio atual no ciclo de vida de arquivo de um mês (§§ 50–55, Ap. F).
  static ArchiveLifecycleState resolveMonthLifecycle({
    required String monthKey,
    required CongregationAccountsState state,
    DateTime? now,
  }) {
    final sy = CongregationAccountsState.serviceYearForMonth(monthKey);
    if (state.isMonthArchived(monthKey)) {
      if (CongregationAccountsState.isServiceYearPast7Years(sy, now)) {
        return ArchiveLifecycleState.eligibleForDisposal;
      }
      return ArchiveLifecycleState.archive7y;
    }
    final quarter = CongregationAccountsState.quarterForMonth(monthKey);
    final audited = state.audits.any(
      (a) => a.quarterKey == quarter.key && a.isCompleted,
    );
    if (audited) return ArchiveLifecycleState.audited;
    final ref = now ?? DateTime.now();
    final curKey = '${ref.year}-${ref.month.toString().padLeft(2, '0')}';
    return monthKey == curKey
        ? ArchiveLifecycleState.inProgress
        : ArchiveLifecycleState.closed;
  }
}
