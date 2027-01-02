import 'dart:convert';
import 'dart:math' as math;

enum AccountFolderScope {
  currentMonth('current_month', 'Arquivo Corrente'),
  permanent('permanent', 'Aprovações Permanentes'),
  archive7y('archive_7y', 'Arquivo (7 anos)');

  final String id;
  final String label;
  const AccountFolderScope(this.id, this.label);

  static AccountFolderScope fromId(String? raw) {
    for (final v in values) {
      if (v.id == raw) return v;
    }
    return AccountFolderScope.currentMonth;
  }
}

/// Especificação oficial de uma pasta/documento obrigatório segundo o S-27b-T Ba 2/26.
class AccountSlotSpec {
  final String key;
  final String folderName;
  final String shortCode;
  final String title;
  final String description;
  final String sectionRef;
  final bool required;
  final bool onlyLastMonthOfQuarter;
  final bool storeInMonthRoot;

  const AccountSlotSpec({
    required this.key,
    required this.folderName,
    required this.shortCode,
    required this.title,
    required this.description,
    required this.sectionRef,
    this.required = true,
    this.onlyLastMonthOfQuarter = false,
    this.storeInMonthRoot = false,
  });
}

/// Transferência eletrônica ou cheque registrado no S-26 mas ainda não compensado no banco (Item 5 do Confronto).
class PendingReconciliationItem {
  final String reference;
  final int amountCents;

  const PendingReconciliationItem({
    required this.reference,
    required this.amountCents,
  });

  Map<String, dynamic> toJson() => {
    'reference': reference,
    'amountCents': amountCents,
  };

  factory PendingReconciliationItem.fromJson(Map<String, dynamic> json) =>
      PendingReconciliationItem(
        reference: json['reference']?.toString() ?? '',
        amountCents: (json['amountCents'] as num?)?.toInt() ?? 0,
      );
}

/// **Confronto de Outra Conta — Fundos Mantidos em Betel** (Folha 2 da `S-26` a partir de Dez/2026, itens 1 a 8).
/// O item 8 deve ser igual ao campo "Total" da categoria "OUTRA CONTA" no quadro "RESUMO".
class CongregationOtherAccountReconciliation {
  final String filledDate; // DD/MM/AAAA
  final int item1EndingBalanceCents;
  final int item2DepositsNotInStatementCents;
  final int item3UnrecordedFeesCents;
  final List<PendingReconciliationItem> item5UnrecordedWithdrawals;
  final int item7UnrecordedInterestCents;
  final bool confirmed;

  const CongregationOtherAccountReconciliation({
    this.filledDate = '',
    this.item1EndingBalanceCents = 0,
    this.item2DepositsNotInStatementCents = 0,
    this.item3UnrecordedFeesCents = 0,
    this.item5UnrecordedWithdrawals = const [],
    this.item7UnrecordedInterestCents = 0,
    this.confirmed = false,
  });

  /// 4. Total dos itens 1 a 3.
  int get item4Total1To3Cents =>
      item1EndingBalanceCents +
      item2DepositsNotInStatementCents +
      item3UnrecordedFeesCents;

  /// 6. Total dos saques que não aparecem no extrato (-).
  int get item6TotalWithdrawalsCents =>
      item5UnrecordedWithdrawals.fold(0, (s, e) => s + e.amountCents);

  /// 8. Saldo após confronto = Item 4 - Item 6 - Item 7.
  int get item8ReconciledBalanceCents =>
      item4Total1To3Cents -
      item6TotalWithdrawalsCents -
      item7UnrecordedInterestCents;

  CongregationOtherAccountReconciliation copyWith({
    String? filledDate,
    int? item1EndingBalanceCents,
    int? item2DepositsNotInStatementCents,
    int? item3UnrecordedFeesCents,
    List<PendingReconciliationItem>? item5UnrecordedWithdrawals,
    int? item7UnrecordedInterestCents,
    bool? confirmed,
  }) {
    return CongregationOtherAccountReconciliation(
      filledDate: filledDate ?? this.filledDate,
      item1EndingBalanceCents:
          item1EndingBalanceCents ?? this.item1EndingBalanceCents,
      item2DepositsNotInStatementCents:
          item2DepositsNotInStatementCents ??
          this.item2DepositsNotInStatementCents,
      item3UnrecordedFeesCents:
          item3UnrecordedFeesCents ?? this.item3UnrecordedFeesCents,
      item5UnrecordedWithdrawals:
          item5UnrecordedWithdrawals ?? this.item5UnrecordedWithdrawals,
      item7UnrecordedInterestCents:
          item7UnrecordedInterestCents ?? this.item7UnrecordedInterestCents,
      confirmed: confirmed ?? this.confirmed,
    );
  }

  Map<String, dynamic> toJson() => {
    'filledDate': filledDate,
    'item1EndingBalanceCents': item1EndingBalanceCents,
    'item2DepositsNotInStatementCents': item2DepositsNotInStatementCents,
    'item3UnrecordedFeesCents': item3UnrecordedFeesCents,
    'item5UnrecordedWithdrawals': item5UnrecordedWithdrawals
        .map((e) => e.toJson())
        .toList(),
    'item7UnrecordedInterestCents': item7UnrecordedInterestCents,
    'confirmed': confirmed,
  };

  factory CongregationOtherAccountReconciliation.fromJson(
    Map<String, dynamic> json,
  ) {
    final items = json['item5UnrecordedWithdrawals'];
    return CongregationOtherAccountReconciliation(
      filledDate: json['filledDate']?.toString() ?? '',
      item1EndingBalanceCents:
          (json['item1EndingBalanceCents'] as num?)?.toInt() ?? 0,
      item2DepositsNotInStatementCents:
          (json['item2DepositsNotInStatementCents'] as num?)?.toInt() ?? 0,
      item3UnrecordedFeesCents:
          (json['item3UnrecordedFeesCents'] as num?)?.toInt() ?? 0,
      item5UnrecordedWithdrawals: items is List
          ? items
                .whereType<Map>()
                .map(
                  (e) => PendingReconciliationItem.fromJson(
                    Map<String, dynamic>.from(e),
                  ),
                )
                .toList()
          : const [],
      item7UnrecordedInterestCents:
          (json['item7UnrecordedInterestCents'] as num?)?.toInt() ?? 0,
      confirmed: json['confirmed'] == true,
    );
  }
}

/// **Confronto — Conta Bancária** (Folha 2 da `S-26`, itens 1 a 9).
/// A partir de **Dezembro/2026**, o S-26 também inclui o quadro lado a lado
/// **Confronto de Outra Conta — Fundos Mantidos em Betel** (itens 1 a 8), e as
/// remessas para Betel usam primeiro o saldo mantido em Betel / `donate.jw.org`,
/// enviando da conta bancária apenas eventual diferença.
class CongregationBankReconciliation {
  final String filledDate; // DD/MM/AAAA
  final int item1BankEndingBalanceCents;
  final int item2DepositsNotInStatementCents;
  final int item3UnrecordedBankFeesCents;
  final List<PendingReconciliationItem> item5PendingTransfers;
  final int item7UnrecordedInterestCents;
  final int item8UnrecordedElectronicDonationsCents;
  final bool confirmed;
  final CongregationOtherAccountReconciliation? otherAccount;

  const CongregationBankReconciliation({
    this.filledDate = '',
    this.item1BankEndingBalanceCents = 0,
    this.item2DepositsNotInStatementCents = 0,
    this.item3UnrecordedBankFeesCents = 0,
    this.item5PendingTransfers = const [],
    this.item7UnrecordedInterestCents = 0,
    this.item8UnrecordedElectronicDonationsCents = 0,
    this.confirmed = false,
    this.otherAccount,
  });

  /// 4. Total dos itens 1 a 3.
  int get item4Total1To3Cents =>
      item1BankEndingBalanceCents +
      item2DepositsNotInStatementCents +
      item3UnrecordedBankFeesCents;

  /// 6. Total das transferências eletrônicas/cheques ainda não processados (-).
  int get item6TotalPendingCents =>
      item5PendingTransfers.fold(0, (s, e) => s + e.amountCents);

  /// 9. Saldo após confronto = Item 4 - Item 6 - Item 7 - Item 8.
  int get item9ReconciledBalanceCents =>
      item4Total1To3Cents -
      item6TotalPendingCents -
      item7UnrecordedInterestCents -
      item8UnrecordedElectronicDonationsCents;

  /// Regra organizacional: a partir de Dez/2026, remessas usam primeiro o saldo
  /// mantido em Betel / `donate.jw.org` (completando com o banco se necessário),
  /// e o S-26 inclui o quadro "CONFRONTO DE OUTRA CONTA".
  static bool usesHubBalanceRemittanceRule(String monthKey) =>
      monthKey.compareTo('2026-12') >= 0;

  /// Alias explícito para indicar o layout S-26 de duas colunas (Dez/2026+).
  static bool usesOtherAccountReconciliationLayout(String monthKey) =>
      usesHubBalanceRemittanceRule(monthKey);

  /// Retorna o **último dia do mês** no formato `DD/MM/AAAA` (ex.: `'2026-10'` → `'31/10/2026'`).
  static String lastDayOfMonthBr(String monthKey) {
    final clean = monthKey.contains('/') ? monthKey.split('/').last : monthKey;
    final parts = clean.split('-');
    if (parts.length == 2) {
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      if (y != null && m != null && m >= 1 && m <= 12) {
        final d = DateTime(y, m + 1, 0);
        return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
      }
    }
    final now = DateTime.now();
    final d = DateTime(now.year, now.month + 1, 0);
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  CongregationBankReconciliation copyWith({
    String? filledDate,
    int? item1BankEndingBalanceCents,
    int? item2DepositsNotInStatementCents,
    int? item3UnrecordedBankFeesCents,
    List<PendingReconciliationItem>? item5PendingTransfers,
    int? item7UnrecordedInterestCents,
    int? item8UnrecordedElectronicDonationsCents,
    bool? confirmed,
    CongregationOtherAccountReconciliation? otherAccount,
    bool clearOtherAccount = false,
  }) {
    return CongregationBankReconciliation(
      filledDate: filledDate ?? this.filledDate,
      item1BankEndingBalanceCents:
          item1BankEndingBalanceCents ?? this.item1BankEndingBalanceCents,
      item2DepositsNotInStatementCents:
          item2DepositsNotInStatementCents ??
          this.item2DepositsNotInStatementCents,
      item3UnrecordedBankFeesCents:
          item3UnrecordedBankFeesCents ?? this.item3UnrecordedBankFeesCents,
      item5PendingTransfers:
          item5PendingTransfers ?? this.item5PendingTransfers,
      item7UnrecordedInterestCents:
          item7UnrecordedInterestCents ?? this.item7UnrecordedInterestCents,
      item8UnrecordedElectronicDonationsCents:
          item8UnrecordedElectronicDonationsCents ??
          this.item8UnrecordedElectronicDonationsCents,
      confirmed: confirmed ?? this.confirmed,
      otherAccount: clearOtherAccount
          ? null
          : (otherAccount ?? this.otherAccount),
    );
  }

  Map<String, dynamic> toJson() => {
    'filledDate': filledDate,
    'item1BankEndingBalanceCents': item1BankEndingBalanceCents,
    'item2DepositsNotInStatementCents': item2DepositsNotInStatementCents,
    'item3UnrecordedBankFeesCents': item3UnrecordedBankFeesCents,
    'item5PendingTransfers': item5PendingTransfers
        .map((e) => e.toJson())
        .toList(),
    'item7UnrecordedInterestCents': item7UnrecordedInterestCents,
    'item8UnrecordedElectronicDonationsCents':
        item8UnrecordedElectronicDonationsCents,
    'confirmed': confirmed,
    if (otherAccount != null) 'otherAccount': otherAccount!.toJson(),
  };

  factory CongregationBankReconciliation.fromJson(Map<String, dynamic> json) {
    final items = json['item5PendingTransfers'];
    final otherRaw = json['otherAccount'];
    return CongregationBankReconciliation(
      filledDate: json['filledDate']?.toString() ?? '',
      item1BankEndingBalanceCents:
          (json['item1BankEndingBalanceCents'] as num?)?.toInt() ?? 0,
      item2DepositsNotInStatementCents:
          (json['item2DepositsNotInStatementCents'] as num?)?.toInt() ?? 0,
      item3UnrecordedBankFeesCents:
          (json['item3UnrecordedBankFeesCents'] as num?)?.toInt() ?? 0,
      item5PendingTransfers: items is List
          ? items
                .whereType<Map>()
                .map(
                  (e) => PendingReconciliationItem.fromJson(
                    Map<String, dynamic>.from(e),
                  ),
                )
                .toList()
          : const [],
      item7UnrecordedInterestCents:
          (json['item7UnrecordedInterestCents'] as num?)?.toInt() ?? 0,
      item8UnrecordedElectronicDonationsCents:
          (json['item8UnrecordedElectronicDonationsCents'] as num?)?.toInt() ??
          0,
      confirmed: json['confirmed'] == true,
      otherAccount: otherRaw is Map
          ? CongregationOtherAccountReconciliation.fromJson(
              Map<String, dynamic>.from(otherRaw),
            )
          : null,
    );
  }
}

/// Resumo financeiro estruturado de um mês conforme S-27b-T Ba 2/26.
/// Alimenta automaticamente a Calculadora de Saldo Limite (§ 8), o Anúncio Mensal (§ 45)
/// e as alertas de conciliação (Extrato = S-26 = S-30 / Donativos = 0 / > R$ 30.000).
class CongregationMonthlyLedger {
  final String monthKey; // YYYY-MM
  final int donativosObraMundialCents; // O (caixas de donativos)
  final int resolucaoMensalCents; // Resolução mensal para a obra mundial
  final int donativosCongregacaoCents; // C
  final int donativosEletronicosCents; // CE
  final int fundosBetelCents; // F / depósito em Betel
  final int jurosRendimentosCents; // J
  final int despesasGeraisCents; // D
  final int assembleiaEventosCents; // G
  final int grandesDespesasPrevistasCents; // GP (não infla Saldo Limite § 10)
  final int transferenciaBetelTo62Cents; // TO-62 (total ou envio bancário)
  final int remessaViaBetelCents; // Dez/2026+: coberto por saldo em Betel / CE
  final int remessaViaBancoCents; // Dez/2026+: complemento da conta bancária
  final int depositosEspecieCents;
  final int maiorDonativoEspecieCents; // alerta > R$ 30.000 (Ap. C § 5)
  final int saldoExtratoBancarioCents;
  final int saldoExtratoBetelCents; // Dez/2026+: extrato Fundos em Betel
  final int saldoS26Cents; // Saldo disponível final no S-26 (total)
  final int saldoContaS26Cents; // Dez/2026+: Resumo -> CONTA -> Total
  final int
  saldoOutraContaS26Cents; // Dez/2026+: Resumo -> OUTRA CONTA -> Total
  final int saldoS30Cents;
  final int diferencaDonativosS26Cents; // ideal = 0 (§ 37)
  final bool to62EnviadoNoPrazo;
  final String to62SubmittedDate; // DD/MM/AAAA
  final bool extratoRubricadoSecretario;
  final bool
  s24ZeroConfirmed; // Confirma S-24 zerado quando sem donativos (§ 12)
  final String to62ConfirmationRef;
  final CongregationBankReconciliation? reconciliation;
  final String notas;

  const CongregationMonthlyLedger({
    required this.monthKey,
    this.donativosObraMundialCents = 0,
    this.resolucaoMensalCents = 0,
    this.donativosCongregacaoCents = 0,
    this.donativosEletronicosCents = 0,
    this.fundosBetelCents = 0,
    this.jurosRendimentosCents = 0,
    this.despesasGeraisCents = 0,
    this.assembleiaEventosCents = 0,
    this.grandesDespesasPrevistasCents = 0,
    this.transferenciaBetelTo62Cents = 0,
    this.remessaViaBetelCents = 0,
    this.remessaViaBancoCents = 0,
    this.depositosEspecieCents = 0,
    this.maiorDonativoEspecieCents = 0,
    this.saldoExtratoBancarioCents = 0,
    this.saldoExtratoBetelCents = 0,
    this.saldoS26Cents = 0,
    this.saldoContaS26Cents = 0,
    this.saldoOutraContaS26Cents = 0,
    this.saldoS30Cents = 0,
    this.diferencaDonativosS26Cents = 0,
    this.to62EnviadoNoPrazo = false,
    this.to62SubmittedDate = '',
    this.extratoRubricadoSecretario = false,
    this.s24ZeroConfirmed = false,
    this.to62ConfirmationRef = '',
    this.reconciliation,
    this.notas = '',
  });

  /// Alvo do Confronto — Conta Bancária (item 9):
  /// em Dez/2026+, usa `Resumo -> CONTA -> Total`; em meses anteriores usa `saldoS26Cents`.
  int get effectiveSaldoContaS26Cents =>
      saldoContaS26Cents > 0 ? saldoContaS26Cents : saldoS26Cents;

  /// Total da remessa enviada/aplicada a Betel (considerando a regra Dez/2026+).
  int get totalRemessaCents =>
      (remessaViaBetelCents > 0 || remessaViaBancoCents > 0)
      ? (remessaViaBetelCents + remessaViaBancoCents)
      : transferenciaBetelTo62Cents;

  /// Total de recebimentos do mês (`O + C + CE + J`).
  int get totalRecebimentosCents =>
      donativosObraMundialCents +
      donativosCongregacaoCents +
      donativosEletronicosCents +
      jurosRendimentosCents;

  /// Despesas regulares (entram na média de 12m do Saldo Limite § 8; exclui `GP` § 10).
  int get despesasRegularesCents =>
      despesasGeraisCents + assembleiaEventosCents;

  /// Total de despesas do mês (exclui `GP` — reserva futura § 10 / § 43 nunca infla despesa nem anúncio).
  int get totalDespesasCents => despesasRegularesCents;

  /// Verifica se o usuário lançou algum número neste mês.
  bool get hasAnyValue =>
      totalRecebimentosCents != 0 ||
      resolucaoMensalCents != 0 ||
      totalDespesasCents != 0 ||
      transferenciaBetelTo62Cents != 0 ||
      remessaViaBetelCents != 0 ||
      remessaViaBancoCents != 0 ||
      fundosBetelCents != 0 ||
      depositosEspecieCents != 0 ||
      saldoExtratoBancarioCents != 0 ||
      saldoExtratoBetelCents != 0 ||
      saldoS26Cents != 0 ||
      saldoContaS26Cents != 0 ||
      saldoOutraContaS26Cents != 0 ||
      saldoS30Cents != 0;

  /// Alertas automáticos conforme S-27b-T Ba 2/26.
  List<String> alerts({
    int approvedSaldoLimiteCents = 0,
    bool hasSignedBankStatement = false,
  }) {
    final out = <String>[];
    final isNewRule =
        CongregationBankReconciliation.usesHubBalanceRemittanceRule(monthKey);
    final targetContaS26 = effectiveSaldoContaS26Cents;
    final reconciledOk =
        reconciliation != null &&
        reconciliation!.confirmed &&
        reconciliation!.item9ReconciledBalanceCents == targetContaS26;
    if (hasAnyValue &&
        !reconciledOk &&
        (saldoExtratoBancarioCents != targetContaS26 ||
            (saldoS30Cents > 0 && saldoS26Cents != saldoS30Cents))) {
      out.add(
        isNewRule
            ? 'Divergência na conciliação da Conta Bancária: Extrato (${CongregationAccountsState.formatBrl(saldoExtratoBancarioCents)}) vs. '
                  'S-26 CONTA (${CongregationAccountsState.formatBrl(targetContaS26)}) — use o Confronto (itens 1–9) (§§ 38, 44).'
            : 'Divergência na conciliação: Extrato (${CongregationAccountsState.formatBrl(saldoExtratoBancarioCents)}), '
                  'S-26 (${CongregationAccountsState.formatBrl(saldoS26Cents)}) e '
                  'S-30 (${CongregationAccountsState.formatBrl(saldoS30Cents)}) devem fechar iguais — use o Confronto (S-26 pág. 2) (§§ 38, 44).',
      );
    }
    if (isNewRule &&
        (saldoOutraContaS26Cents > 0 || reconciliation?.otherAccount != null)) {
      final otherRec = reconciliation?.otherAccount;
      final otherOk =
          otherRec != null &&
          otherRec.confirmed &&
          otherRec.item8ReconciledBalanceCents == saldoOutraContaS26Cents;
      if (!otherOk) {
        final actualText = otherRec != null
            ? CongregationAccountsState.formatBrl(
                otherRec.item8ReconciledBalanceCents,
              )
            : 'pendente';
        out.add(
          'Divergência no Confronto de Outra Conta (Betel): apurado $actualText vs. '
          'S-26 OUTRA CONTA (${CongregationAccountsState.formatBrl(saldoOutraContaS26Cents)}) — item 8 deve fechar igual ao Resumo.',
        );
      }
    }
    if (diferencaDonativosS26Cents != 0) {
      out.add(
        'Total da seção Donativos no S-26 está em ${CongregationAccountsState.formatBrl(diferencaDonativosS26Cents)} (deve ser R\$ 0,00 — § 37).',
      );
    }
    if (maiorDonativoEspecieCents >
        CongregationAccountsState.cashDonationAlertThresholdCents) {
      out.add(
        'Grande donativo em espécie (${CongregationAccountsState.formatBrl(maiorDonativoEspecieCents)} > R\$ 30.000,00): notificar Betel imediatamente (Ap. C § 5).',
      );
    }
    if (approvedSaldoLimiteCents > 0 &&
        targetContaS26 > approvedSaldoLimiteCents) {
      final excess = targetContaS26 - approvedSaldoLimiteCents;
      out.add(
        'Saldo acima do Saldo Limite aprovado em ${CongregationAccountsState.formatBrl(excess)} (§ 9 / Ap. F § 1).',
      );
    }
    if (hasAnyValue && !to62EnviadoNoPrazo) {
      out.add('Pendente confirmar envio do TO-62 até o dia 6 (§ 26).');
    }
    if (hasAnyValue && !extratoRubricadoSecretario && !hasSignedBankStatement) {
      out.add(
        'Pendente confirmar rubrica do Secretário no extrato (ou assine o extrato no app — § 5).',
      );
    }
    return out;
  }

  CongregationMonthlyLedger copyWith({
    String? monthKey,
    int? donativosObraMundialCents,
    int? resolucaoMensalCents,
    int? donativosCongregacaoCents,
    int? donativosEletronicosCents,
    int? fundosBetelCents,
    int? jurosRendimentosCents,
    int? despesasGeraisCents,
    int? assembleiaEventosCents,
    int? grandesDespesasPrevistasCents,
    int? transferenciaBetelTo62Cents,
    int? remessaViaBetelCents,
    int? remessaViaBancoCents,
    int? depositosEspecieCents,
    int? maiorDonativoEspecieCents,
    int? saldoExtratoBancarioCents,
    int? saldoExtratoBetelCents,
    int? saldoS26Cents,
    int? saldoContaS26Cents,
    int? saldoOutraContaS26Cents,
    int? saldoS30Cents,
    int? diferencaDonativosS26Cents,
    bool? to62EnviadoNoPrazo,
    String? to62SubmittedDate,
    bool? extratoRubricadoSecretario,
    bool? s24ZeroConfirmed,
    String? to62ConfirmationRef,
    CongregationBankReconciliation? reconciliation,
    String? notas,
  }) {
    return CongregationMonthlyLedger(
      monthKey: monthKey ?? this.monthKey,
      donativosObraMundialCents:
          donativosObraMundialCents ?? this.donativosObraMundialCents,
      resolucaoMensalCents: resolucaoMensalCents ?? this.resolucaoMensalCents,
      donativosCongregacaoCents:
          donativosCongregacaoCents ?? this.donativosCongregacaoCents,
      donativosEletronicosCents:
          donativosEletronicosCents ?? this.donativosEletronicosCents,
      fundosBetelCents: fundosBetelCents ?? this.fundosBetelCents,
      jurosRendimentosCents:
          jurosRendimentosCents ?? this.jurosRendimentosCents,
      despesasGeraisCents: despesasGeraisCents ?? this.despesasGeraisCents,
      assembleiaEventosCents:
          assembleiaEventosCents ?? this.assembleiaEventosCents,
      grandesDespesasPrevistasCents:
          grandesDespesasPrevistasCents ?? this.grandesDespesasPrevistasCents,
      transferenciaBetelTo62Cents:
          transferenciaBetelTo62Cents ?? this.transferenciaBetelTo62Cents,
      remessaViaBetelCents: remessaViaBetelCents ?? this.remessaViaBetelCents,
      remessaViaBancoCents: remessaViaBancoCents ?? this.remessaViaBancoCents,
      depositosEspecieCents:
          depositosEspecieCents ?? this.depositosEspecieCents,
      maiorDonativoEspecieCents:
          maiorDonativoEspecieCents ?? this.maiorDonativoEspecieCents,
      saldoExtratoBancarioCents:
          saldoExtratoBancarioCents ?? this.saldoExtratoBancarioCents,
      saldoExtratoBetelCents:
          saldoExtratoBetelCents ?? this.saldoExtratoBetelCents,
      saldoS26Cents: saldoS26Cents ?? this.saldoS26Cents,
      saldoContaS26Cents: saldoContaS26Cents ?? this.saldoContaS26Cents,
      saldoOutraContaS26Cents:
          saldoOutraContaS26Cents ?? this.saldoOutraContaS26Cents,
      saldoS30Cents: saldoS30Cents ?? this.saldoS30Cents,
      diferencaDonativosS26Cents:
          diferencaDonativosS26Cents ?? this.diferencaDonativosS26Cents,
      to62EnviadoNoPrazo: to62EnviadoNoPrazo ?? this.to62EnviadoNoPrazo,
      to62SubmittedDate: to62SubmittedDate ?? this.to62SubmittedDate,
      extratoRubricadoSecretario:
          extratoRubricadoSecretario ?? this.extratoRubricadoSecretario,
      s24ZeroConfirmed: s24ZeroConfirmed ?? this.s24ZeroConfirmed,
      to62ConfirmationRef: to62ConfirmationRef ?? this.to62ConfirmationRef,
      reconciliation: reconciliation ?? this.reconciliation,
      notas: notas ?? this.notas,
    );
  }

  Map<String, dynamic> toJson() => {
    'monthKey': monthKey,
    'donativosObraMundialCents': donativosObraMundialCents,
    if (resolucaoMensalCents != 0) 'resolucaoMensalCents': resolucaoMensalCents,
    'donativosCongregacaoCents': donativosCongregacaoCents,
    'donativosEletronicosCents': donativosEletronicosCents,
    'fundosBetelCents': fundosBetelCents,
    'jurosRendimentosCents': jurosRendimentosCents,
    'despesasGeraisCents': despesasGeraisCents,
    'assembleiaEventosCents': assembleiaEventosCents,
    'grandesDespesasPrevistasCents': grandesDespesasPrevistasCents,
    'transferenciaBetelTo62Cents': transferenciaBetelTo62Cents,
    if (remessaViaBetelCents != 0) 'remessaViaBetelCents': remessaViaBetelCents,
    if (remessaViaBancoCents != 0) 'remessaViaBancoCents': remessaViaBancoCents,
    'depositosEspecieCents': depositosEspecieCents,
    'maiorDonativoEspecieCents': maiorDonativoEspecieCents,
    'saldoExtratoBancarioCents': saldoExtratoBancarioCents,
    if (saldoExtratoBetelCents != 0)
      'saldoExtratoBetelCents': saldoExtratoBetelCents,
    'saldoS26Cents': saldoS26Cents,
    if (saldoContaS26Cents != 0) 'saldoContaS26Cents': saldoContaS26Cents,
    if (saldoOutraContaS26Cents != 0)
      'saldoOutraContaS26Cents': saldoOutraContaS26Cents,
    'saldoS30Cents': saldoS30Cents,
    'diferencaDonativosS26Cents': diferencaDonativosS26Cents,
    'to62EnviadoNoPrazo': to62EnviadoNoPrazo,
    if (to62SubmittedDate.isNotEmpty) 'to62SubmittedDate': to62SubmittedDate,
    'extratoRubricadoSecretario': extratoRubricadoSecretario,
    if (s24ZeroConfirmed) 's24ZeroConfirmed': s24ZeroConfirmed,
    'to62ConfirmationRef': to62ConfirmationRef,
    if (reconciliation != null) 'reconciliation': reconciliation!.toJson(),
    'notas': notas,
  };

  factory CongregationMonthlyLedger.fromJson(Map<String, dynamic> json) {
    final recRaw = json['reconciliation'];
    return CongregationMonthlyLedger(
      monthKey: json['monthKey']?.toString() ?? '',
      donativosObraMundialCents:
          (json['donativosObraMundialCents'] as num?)?.toInt() ?? 0,
      resolucaoMensalCents:
          (json['resolucaoMensalCents'] as num?)?.toInt() ?? 0,
      donativosCongregacaoCents:
          (json['donativosCongregacaoCents'] as num?)?.toInt() ?? 0,
      donativosEletronicosCents:
          (json['donativosEletronicosCents'] as num?)?.toInt() ?? 0,
      fundosBetelCents: (json['fundosBetelCents'] as num?)?.toInt() ?? 0,
      jurosRendimentosCents:
          (json['jurosRendimentosCents'] as num?)?.toInt() ?? 0,
      despesasGeraisCents: (json['despesasGeraisCents'] as num?)?.toInt() ?? 0,
      assembleiaEventosCents:
          (json['assembleiaEventosCents'] as num?)?.toInt() ?? 0,
      grandesDespesasPrevistasCents:
          (json['grandesDespesasPrevistasCents'] as num?)?.toInt() ?? 0,
      transferenciaBetelTo62Cents:
          (json['transferenciaBetelTo62Cents'] as num?)?.toInt() ?? 0,
      remessaViaBetelCents:
          (json['remessaViaBetelCents'] as num?)?.toInt() ?? 0,
      remessaViaBancoCents:
          (json['remessaViaBancoCents'] as num?)?.toInt() ?? 0,
      depositosEspecieCents:
          (json['depositosEspecieCents'] as num?)?.toInt() ?? 0,
      maiorDonativoEspecieCents:
          (json['maiorDonativoEspecieCents'] as num?)?.toInt() ?? 0,
      saldoExtratoBancarioCents:
          (json['saldoExtratoBancarioCents'] as num?)?.toInt() ?? 0,
      saldoExtratoBetelCents:
          (json['saldoExtratoBetelCents'] as num?)?.toInt() ?? 0,
      saldoS26Cents: (json['saldoS26Cents'] as num?)?.toInt() ?? 0,
      saldoContaS26Cents: (json['saldoContaS26Cents'] as num?)?.toInt() ?? 0,
      saldoOutraContaS26Cents:
          (json['saldoOutraContaS26Cents'] as num?)?.toInt() ?? 0,
      saldoS30Cents: (json['saldoS30Cents'] as num?)?.toInt() ?? 0,
      diferencaDonativosS26Cents:
          (json['diferencaDonativosS26Cents'] as num?)?.toInt() ?? 0,
      to62EnviadoNoPrazo: json['to62EnviadoNoPrazo'] == true,
      to62SubmittedDate: json['to62SubmittedDate']?.toString() ?? '',
      extratoRubricadoSecretario: json['extratoRubricadoSecretario'] == true,
      s24ZeroConfirmed: json['s24ZeroConfirmed'] == true,
      to62ConfirmationRef: json['to62ConfirmationRef']?.toString() ?? '',
      reconciliation: recRaw is Map
          ? CongregationBankReconciliation.fromJson(
              Map<String, dynamic>.from(recRaw),
            )
          : null,
      notas: json['notas']?.toString() ?? '',
    );
  }
}

/// Documento armazenado em uma pasta das contas da congregação.
class CongregationAccountDoc {
  final String id;
  final AccountFolderScope scope;

  /// `YYYY-MM` para mês (mesmo se arquivado — o status é controlado por `archivedMonthKeys` e `scope`);
  /// `'permanent'` para Aprovações; `AS_XXXX/YYYY-MM` para legado arquivado.
  final String periodKey;
  final String slotKey;
  final String fileName;
  final String originalFileName;
  final String mimeType;
  final int sizeBytes;
  final DateTime uploadedAt;
  final String notes;
  final bool signed;
  final bool hasBinary;
  final Map<String, dynamic>? sourceMeta;

  const CongregationAccountDoc({
    required this.id,
    required this.scope,
    required this.periodKey,
    required this.slotKey,
    required this.fileName,
    this.originalFileName = '',
    required this.mimeType,
    required this.sizeBytes,
    required this.uploadedAt,
    this.notes = '',
    this.signed = false,
    this.hasBinary = true,
    this.sourceMeta,
  });

  /// Extrai sempre o `YYYY-MM` puro, mesmo quando `periodKey` é `AS_2027/2026-11`.
  String get normalizedMonthKey =>
      periodKey.contains('/') ? periodKey.split('/').last : periodKey;

  bool get isPdf =>
      fileName.toLowerCase().endsWith('.pdf') ||
      mimeType.toLowerCase().contains('pdf');

  bool get isImage {
    final lower = fileName.toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        mimeType.toLowerCase().startsWith('image/');
  }

  CongregationAccountDoc copyWith({
    String? id,
    AccountFolderScope? scope,
    String? periodKey,
    String? slotKey,
    String? fileName,
    String? originalFileName,
    String? mimeType,
    int? sizeBytes,
    DateTime? uploadedAt,
    String? notes,
    bool? signed,
    bool? hasBinary,
    Map<String, dynamic>? sourceMeta,
    bool clearSourceMeta = false,
  }) {
    return CongregationAccountDoc(
      id: id ?? this.id,
      scope: scope ?? this.scope,
      periodKey: periodKey ?? this.periodKey,
      slotKey: slotKey ?? this.slotKey,
      fileName: fileName ?? this.fileName,
      originalFileName: originalFileName ?? this.originalFileName,
      mimeType: mimeType ?? this.mimeType,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      uploadedAt: uploadedAt ?? this.uploadedAt,
      notes: notes ?? this.notes,
      signed: signed ?? this.signed,
      hasBinary: hasBinary ?? this.hasBinary,
      sourceMeta: clearSourceMeta ? null : (sourceMeta ?? this.sourceMeta),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'scope': scope.id,
    'periodKey': periodKey,
    'slotKey': slotKey,
    'fileName': fileName,
    'originalFileName': originalFileName,
    'mimeType': mimeType,
    'sizeBytes': sizeBytes,
    'uploadedAt': uploadedAt.toUtc().toIso8601String(),
    'notes': notes,
    'signed': signed,
    'hasBinary': hasBinary,
    if (sourceMeta != null) 'sourceMeta': sourceMeta,
  };

  factory CongregationAccountDoc.fromJson(Map<String, dynamic> json) {
    final fname = json['fileName']?.toString() ?? 'documento';
    final smRaw = json['sourceMeta'];
    return CongregationAccountDoc(
      id: json['id']?.toString() ?? '',
      scope: AccountFolderScope.fromId(json['scope']?.toString()),
      periodKey: json['periodKey']?.toString() ?? '',
      slotKey: json['slotKey']?.toString() ?? '',
      fileName: fname,
      originalFileName: json['originalFileName']?.toString() ?? fname,
      mimeType: json['mimeType']?.toString() ?? 'application/octet-stream',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      uploadedAt:
          DateTime.tryParse(json['uploadedAt']?.toString() ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      notes: json['notes']?.toString() ?? '',
      signed: json['signed'] == true,
      hasBinary: json['hasBinary'] != false,
      sourceMeta: smRaw is Map ? Map<String, dynamic>.from(smRaw) : null,
    );
  }
}

/// Controle de auditoria trimestral (`S-25b`) com verificação de segregação (§ 53).
class CongregationQuarterAudit {
  final String quarterKey;
  final String label;
  final String auditorName;
  final String previousAuditorName;
  final String secretaryName;
  final String accountsServantName;
  final DateTime? completedAt;
  final bool s24CopiesDestroyed;
  final bool announcedToCongregation;
  final String notes;

  const CongregationQuarterAudit({
    required this.quarterKey,
    required this.label,
    this.auditorName = '',
    this.previousAuditorName = '',
    this.secretaryName = '',
    this.accountsServantName = '',
    this.completedAt,
    this.s24CopiesDestroyed = false,
    this.announcedToCongregation = false,
    this.notes = '',
  });

  bool get isCompleted => completedAt != null;

  List<String> get segregationWarnings {
    final warnings = <String>[];
    final aud = _norm(auditorName);
    final prev = _norm(previousAuditorName);
    final sec = _norm(secretaryName);
    final srv = _norm(accountsServantName);
    if (aud.isEmpty) {
      warnings.add('Informe o irmão designado para a auditoria (§ 53).');
      return warnings;
    }
    if (sec.isNotEmpty && aud == sec) {
      warnings.add('O Secretário não pode auditar as contas (§ 53).');
    }
    if (srv.isNotEmpty && aud == srv) {
      warnings.add('O Servo de Contas não pode auditar as contas (§ 53).');
    }
    if (prev.isNotEmpty && aud == prev) {
      warnings.add(
        'Não designe o mesmo irmão para duas auditorias consecutivas (§ 53).',
      );
    }
    return warnings;
  }

  static String _norm(String s) => s.trim().toLowerCase();

  CongregationQuarterAudit copyWith({
    String? quarterKey,
    String? label,
    String? auditorName,
    String? previousAuditorName,
    String? secretaryName,
    String? accountsServantName,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    bool? s24CopiesDestroyed,
    bool? announcedToCongregation,
    String? notes,
  }) {
    return CongregationQuarterAudit(
      quarterKey: quarterKey ?? this.quarterKey,
      label: label ?? this.label,
      auditorName: auditorName ?? this.auditorName,
      previousAuditorName: previousAuditorName ?? this.previousAuditorName,
      secretaryName: secretaryName ?? this.secretaryName,
      accountsServantName: accountsServantName ?? this.accountsServantName,
      completedAt: clearCompletedAt ? null : (completedAt ?? this.completedAt),
      s24CopiesDestroyed: s24CopiesDestroyed ?? this.s24CopiesDestroyed,
      announcedToCongregation:
          announcedToCongregation ?? this.announcedToCongregation,
      notes: notes ?? this.notes,
    );
  }

  Map<String, dynamic> toJson() => {
    'quarterKey': quarterKey,
    'label': label,
    'auditorName': auditorName,
    'previousAuditorName': previousAuditorName,
    'secretaryName': secretaryName,
    'accountsServantName': accountsServantName,
    'completedAt': completedAt?.toUtc().toIso8601String(),
    's24CopiesDestroyed': s24CopiesDestroyed,
    'announcedToCongregation': announcedToCongregation,
    'notes': notes,
  };

  factory CongregationQuarterAudit.fromJson(Map<String, dynamic> json) {
    return CongregationQuarterAudit(
      quarterKey: json['quarterKey']?.toString() ?? '',
      label: json['label']?.toString() ?? '',
      auditorName: json['auditorName']?.toString() ?? '',
      previousAuditorName: json['previousAuditorName']?.toString() ?? '',
      secretaryName: json['secretaryName']?.toString() ?? '',
      accountsServantName: json['accountsServantName']?.toString() ?? '',
      completedAt: DateTime.tryParse(json['completedAt']?.toString() ?? ''),
      s24CopiesDestroyed: json['s24CopiesDestroyed'] == true,
      announcedToCongregation: json['announcedToCongregation'] == true,
      notes: json['notes']?.toString() ?? '',
    );
  }
}

/// Lembrete prático / prazo mensal das contas.
class CongregationAccountReminder {
  final String id;
  final String title;
  final String sectionRef;
  final String dueLabel;
  final bool done;

  const CongregationAccountReminder({
    required this.id,
    required this.title,
    required this.sectionRef,
    required this.dueLabel,
    this.done = false,
  });

  CongregationAccountReminder copyWith({
    String? id,
    String? title,
    String? sectionRef,
    String? dueLabel,
    bool? done,
  }) {
    return CongregationAccountReminder(
      id: id ?? this.id,
      title: title ?? this.title,
      sectionRef: sectionRef ?? this.sectionRef,
      dueLabel: dueLabel ?? this.dueLabel,
      done: done ?? this.done,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'sectionRef': sectionRef,
    'dueLabel': dueLabel,
    'done': done,
  };

  factory CongregationAccountReminder.fromJson(Map<String, dynamic> json) {
    return CongregationAccountReminder(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      sectionRef: json['sectionRef']?.toString() ?? '',
      dueLabel: json['dueLabel']?.toString() ?? '',
      done: json['done'] == true,
    );
  }
}

class FolderCompleteness {
  final String label;
  final int filledRequired;
  final int totalRequired;
  final int optionalFilled;
  final List<AccountSlotSpec> missingRequiredSlots;

  const FolderCompleteness({
    required this.label,
    required this.filledRequired,
    required this.totalRequired,
    required this.optionalFilled,
    required this.missingRequiredSlots,
  });

  double get ratio => totalRequired == 0 ? 1.0 : filledRequired / totalRequired;
  bool get isComplete => missingRequiredSlots.isEmpty;
}

class SaldoLimiteBand {
  final int expenses12mCents;
  final int expectedAdjustmentsCents;
  final int monthlyAverageCents; // [C] = (A + B) / 12
  final int min2xCents;
  final int max3xCents;
  final double suggestedMultiplier;
  final int suggestedSaldoLimiteCents;
  final String suggestionReason;
  final int maxMonthlyExpenseCents;
  final bool computedFromLedgers;
  final int monthsCountUsed;
  final int projectedAnnualized12mCents;

  const SaldoLimiteBand({
    required this.expenses12mCents,
    required this.expectedAdjustmentsCents,
    required this.monthlyAverageCents,
    required this.min2xCents,
    required this.max3xCents,
    this.suggestedMultiplier = 2.5,
    this.suggestedSaldoLimiteCents = 0,
    this.suggestionReason = '',
    this.maxMonthlyExpenseCents = 0,
    this.computedFromLedgers = false,
    this.monthsCountUsed = 0,
    this.projectedAnnualized12mCents = 0,
  });

  /// Arredonda um valor sugerido mantendo-o estritamente dentro de `[min2xCents, max3xCents]`.
  static int roundSuggestedWithinBand(
    int rawCents,
    int min2xCents,
    int max3xCents,
  ) {
    if (max3xCents <= min2xCents) return min2xCents;
    final clamped = rawCents.clamp(min2xCents, max3xCents);
    for (final step in const [5000, 1000, 500, 100]) {
      final rounded = (clamped / step).round() * step;
      if (rounded >= min2xCents && rounded <= max3xCents) {
        return rounded;
      }
    }
    return clamped;
  }

  /// Média mensal projetada quando há menos de 12 meses lançados.
  /// Evita `1 << 60`, que vira `0` em Dart Web (`dart2js`).
  int get projectedMonthlyAverageCents {
    final base = projectedAnnualized12mCents > 0
        ? projectedAnnualized12mCents
        : expenses12mCents;
    final rawTotal = base + expectedAdjustmentsCents;
    final safeTotal = rawTotal < 0 ? 0 : rawTotal;
    return (safeTotal / 12.0).round();
  }

  int get projectedMin2xCents => projectedMonthlyAverageCents * 2;
  int get projectedMax3xCents => projectedMonthlyAverageCents * 3;

  int get projectedSuggestedSaldoLimiteCents {
    if (projectedMonthlyAverageCents <= 0) return 0;
    final raw = (projectedMonthlyAverageCents * suggestedMultiplier).round();
    return roundSuggestedWithinBand(
      raw,
      projectedMin2xCents,
      projectedMax3xCents,
    );
  }

  /// Classifica o saldo bancário/S-26 atual frente à faixa oficial 2×–3×.
  String balanceStatusLabel(int currentBalanceCents) {
    if (currentBalanceCents <= 0 || min2xCents <= 0) return '';
    if (currentBalanceCents < min2xCents) {
      return 'Abaixo do mínimo (2×): falta ${CongregationAccountsState.formatBrl(min2xCents - currentBalanceCents)}';
    }
    if (currentBalanceCents > max3xCents) {
      return 'Acima do máximo (3×): excedente de ${CongregationAccountsState.formatBrl(currentBalanceCents - max3xCents)} (§ 9)';
    }
    return 'Dentro da faixa oficial 2×–3×';
  }
}

class OfficialBankInfo {
  final String entity;
  final String purpose;
  final String cnpj;
  final String bank;
  final String branch;
  final String account;

  const OfficialBankInfo({
    required this.entity,
    required this.purpose,
    required this.cnpj,
    required this.bank,
    required this.branch,
    required this.account,
  });

  String toCopyText() =>
      '$entity ($purpose)\nCNPJ: $cnpj\n$bank · Ag: $branch · CC: $account';
}

class S26SymbolInfo {
  final String code;
  final String meaning;
  const S26SymbolInfo(this.code, this.meaning);
}

/// Estado completo do módulo Contas da Congregação (S-27b-T Ba 2/26).
class CongregationAccountsState {
  static const int cashDonationAlertThresholdCents = 3000000; // R$ 30.000,00

  /// 10 itens oficiais mensais do Arquivo Corrente (§ 50) — nomes limpos e simples!
  /// `S-26`, `S-30`, `TO-62` e `Extrato Bancário` ficam direto na raiz da pasta do mês.
  static const List<AccountSlotSpec> monthlySlots = [
    AccountSlotSpec(
      key: 's26',
      folderName: '',
      shortCode: 'S-26',
      title: 'Folha de Contas (S-26)',
      description: 'Folha de contas mensal conferida; Total de Donativos deve fechar em R\$ 0,00.',
      sectionRef: '§§ 32–37',
      storeInMonthRoot: true,
    ),
    AccountSlotSpec(
      key: 's24_donativos',
      folderName: 'Donativos S-24',
      shortCode: 'S-24',
      title: 'Recibos de Donativos (S-24)',
      description: 'Recibos em ordem cronológica (incluindo S-24 zerado se houver) seguidos dos comprovantes bancários.',
      sectionRef: '§ 12, § 50.2',
    ),
    AccountSlotSpec(
      key: 'donativos_eletronicos',
      folderName: 'Donativos Eletrônicos',
      shortCode: 'Donativo Eletrônico',
      title: 'Donativos Eletrônicos',
      description:
          'Comprovantes de transferências/PIX/donate.jw.org (dispensa S-24).',
      sectionRef: '§ 15, § 50.3',
    ),
    AccountSlotSpec(
      key: 'despesas',
      folderName: 'Despesas',
      shortCode: 'Despesa',
      title: 'Despesas (Faturas, Recibos & Resoluções)',
      description: 'Faturas, extratos, comprovantes de pagamento, recibos S-24 de despesa e resoluções únicas.',
      sectionRef: '§§ 20–21, § 50.4',
    ),
    AccountSlotSpec(
      key: 'to62',
      folderName: '',
      shortCode: 'TO-62',
      title: 'TO-62 (Transferência p/ Betel)',
      description: 'Registro de transferência de fundos enviado até o dia 6 do mês seguinte.',
      sectionRef: '§§ 26–27, § 50.5',
      storeInMonthRoot: true,
    ),
    AccountSlotSpec(
      key: 'cartas_agradecimento',
      folderName: 'Cartas Doadores',
      shortCode: 'Carta Doador',
      title: 'Cartas de Agradecimento (Doadores)',
      description: 'Cópias das cartas de agradecimento fornecidas aos doadores da congregação.',
      sectionRef: '§ 16, § 50.6',
      required: false,
    ),
    AccountSlotSpec(
      key: 'correspondencia_betel',
      folderName: 'Carta de Agradecimento',
      shortCode: 'Carta de Agradecimento',
      title: 'Carta de Agradecimento (Betel)',
      description: 'Carta de agradecimento e extrato mensal emitido pelo Escritório (Betel).',
      sectionRef: '§§ 46–48, § 50.7',
    ),
    AccountSlotSpec(
      key: 's30',
      folderName: '',
      shortCode: 'S-30',
      title: 'Relatório Mensal de Contas (S-30)',
      description:
          'Relatório mensal consolidado pronto para o anúncio à congregação.',
      sectionRef: '§§ 40–45, § 50.8',
      storeInMonthRoot: true,
    ),
    AccountSlotSpec(
      key: 'extratos_bancarios',
      folderName: '',
      shortCode: 'Extrato Bancário',
      title: 'Extrato Bancário (Rubricado)',
      description: 'Extrato mensal inspecionado e rubricado pelo Secretário antes da conciliação.',
      sectionRef: '§ 5, § 38, § 50.9',
      storeInMonthRoot: true,
    ),
    AccountSlotSpec(
      key: 's25b',
      folderName: 'Auditoria S-25b',
      shortCode: 'S-25b',
      title: 'Verificação das Contas / Auditoria (S-25b)',
      description: 'Obrigatório no 3º mês de cada trimestre (Nov, Fev, Mai e Ago) — anexe o relatório assinado da verificação trimestral.',
      sectionRef: '§ 50.10, § 53',
      onlyLastMonthOfQuarter: true,
    ),
  ];

  /// 6 documentos oficiais da Pasta de Aprovações Permanentes (§ 51) — nomes simples!
  static const List<AccountSlotSpec> permanentSlots = [
    AccountSlotSpec(
      key: 'lista_aprovados_pagamento',
      folderName: 'Irmãos Aprovados Pagamentos',
      shortCode: 'Lista Aprovados Pagamentos',
      title: 'Lista de Irmãos Aprovados (Pagamentos)',
      description: 'Lista assinada com 2 a 5 irmãos aprovados para pagamentos. O Servo de Contas NÃO deve constar.',
      sectionRef: '§ 4, § 51.1',
    ),
    AccountSlotSpec(
      key: 'saldo_limite',
      folderName: 'Saldo Limite',
      shortCode: 'Saldo Limite',
      title: 'Valor do Saldo Limite Aprovado',
      description: 'Documento assinado pela Comissão de Serviço definindo o saldo limite (2× a 3× média mensal).',
      sectionRef: '§ 8, § 51.2',
    ),
    AccountSlotSpec(
      key: 'resolucao_mensal',
      folderName: 'Resolução Anual',
      shortCode: 'Resolução Anual',
      title: 'Resolução Anual — Obra Mundial',
      description: 'Texto oficial aprovado anualmente pela congregação (Apêndice F § 1).',
      sectionRef: '§§ 22–24, § 51.3',
    ),
    AccountSlotSpec(
      key: 'acordos_eletronicos',
      folderName: 'Acordos Eletrônicos',
      shortCode: 'Acordo Eletrônico',
      title: 'Acordos de Transferência / Débito Automático',
      description: 'Autorizações para terceiros realizarem débito automático, PIX automático ou transferência.',
      sectionRef: '§ 51.4, Ap. E § 5',
    ),
    AccountSlotSpec(
      key: 'aprovacao_depositos',
      folderName: 'Frequência de Depósitos',
      shortCode: 'Frequência de Depósitos',
      title: 'Aprovação de Frequência de Depósitos',
      description: 'Aprovação formal caso os depósitos ocorram com frequência menor que semanal (mín. 1/mês).',
      sectionRef: '§ 14, § 51.5',
      required: false,
    ),
    AccountSlotSpec(
      key: 'limite_coordenador_cfsr',
      folderName: 'Limite Coordenador e CFSR',
      shortCode: 'Limite Coordenador e CFSR',
      title: 'Limite do Coordenador / Acordo CFSR',
      description: 'Limite para despesas não rotineiras, acordo CFSR e aprovação para lançar donativo em espécie como despesa.',
      sectionRef: '§ 20.3, Ap. C § 3, § 51.6',
      required: false,
    ),
    AccountSlotSpec(
      key: 'outros_permanentes',
      folderName: '',
      shortCode: 'Outro Documento',
      title: 'Outros Documentos Permanentes',
      description: 'Atas, autorizações, acordos adicionais e demais documentos fora dos itens padrão acima.',
      sectionRef: '§ 51 (extras)',
      required: false,
    ),
  ];

  static const List<S26SymbolInfo> s26Symbols = [
    S26SymbolInfo('O', 'Donativos para a obra mundial'),
    S26SymbolInfo('C', 'Donativos para as despesas da congregação'),
    S26SymbolInfo('CE', 'Donativos eletrônicos'),
    S26SymbolInfo('F', 'Fundos em Betel (ATCJ)'),
    S26SymbolInfo('J', 'Rendimentos / juros de aplicações'),
    S26SymbolInfo('D', 'Depósito (entradas depositadas na conta)'),
    S26SymbolInfo('G', 'Gastos / despesas da congregação'),
    S26SymbolInfo(
      'GP',
      'Projeto de renovação/manutenção aprovado pelo treinador',
    ),
  ];

  static const List<OfficialBankInfo> officialBankDetails = [
    OfficialBankInfo(
      entity: 'ATV — Associação Torre de Vigia',
      purpose: 'Obra Mundial',
      cnpj: '33.755.687/0001-24',
      bank: 'Bradesco',
      branch: '3372-3',
      account: '40100-5',
    ),
    OfficialBankInfo(
      entity: 'ATV — Associação Torre de Vigia',
      purpose: 'Obra Mundial',
      cnpj: '33.755.687/0001-24',
      bank: 'Banco do Brasil',
      branch: '2414-7',
      account: '7000-9',
    ),
    OfficialBankInfo(
      entity: 'ATCJ — Associação das Testemunhas Cristãs de Jeová',
      purpose: 'Fundos em Betel',
      cnpj: '50.780.717/0001-71',
      bank: 'Bradesco',
      branch: '3372-3',
      account: '50450-5',
    ),
    OfficialBankInfo(
      entity: 'ATCJ — Associação das Testemunhas Cristãs de Jeová',
      purpose: 'Fundos em Betel',
      cnpj: '50.780.717/0001-71',
      bank: 'Banco do Brasil',
      branch: '2414-7',
      account: '65000-5',
    ),
  ];

  final String congregationName;
  final String congregationNumber;
  final String secretaryName;
  final String coordinatorName;
  final String accountsServantName;
  final List<String> approvedPayers;
  final int expenses12mCents;
  final int expectedAdjustmentsCents;
  final int approvedSaldoLimiteCents;
  final int? manualSaldoLimiteOverrideCents;
  final int expectedLargeExpensesCents;
  final int monthlyWorldWorkResolutionCents;
  final int coordinatorLimitCents;
  final int bankBalanceLastReconciledCents;
  final int s26BalanceLastReconciledCents;
  final int s30BalanceLastReconciledCents;
  final String lastReconciledMonth;
  final List<String> currentMonths;
  final Set<String> archivedMonthKeys;
  final List<CongregationAccountDoc> documents;
  final Map<String, CongregationMonthlyLedger> monthlyLedgers;
  final List<CongregationQuarterAudit> audits;
  final List<CongregationAccountReminder> reminders;
  final Map<String, dynamic>? letterheadConfigJson;
  final List<Map<String, dynamic>> letterheadProfilesJson;
  final List<Map<String, dynamic>> customTemplatesJson;
  final Map<String, Map<String, dynamic>> templateOverridesJson;
  final List<Map<String, dynamic>> s24ReceiptsJson;

  const CongregationAccountsState({
    this.congregationName = '',
    this.congregationNumber = '',
    this.secretaryName = '',
    this.coordinatorName = '',
    this.accountsServantName = '',
    this.approvedPayers = const [],
    this.expenses12mCents = 0,
    this.expectedAdjustmentsCents = 0,
    this.approvedSaldoLimiteCents = 0,
    this.manualSaldoLimiteOverrideCents,
    this.expectedLargeExpensesCents = 0,
    this.monthlyWorldWorkResolutionCents = 0,
    this.coordinatorLimitCents = 0,
    this.bankBalanceLastReconciledCents = 0,
    this.s26BalanceLastReconciledCents = 0,
    this.s30BalanceLastReconciledCents = 0,
    this.lastReconciledMonth = '',
    this.currentMonths = const [],
    this.archivedMonthKeys = const {},
    this.documents = const [],
    this.monthlyLedgers = const {},
    this.audits = const [],
    this.reminders = const [],
    this.letterheadConfigJson,
    this.letterheadProfilesJson = const [],
    this.customTemplatesJson = const [],
    this.templateOverridesJson = const {},
    this.s24ReceiptsJson = const [],
  });

  /// **Arquivo Corrente oficial (S-27b):**
  /// Último trimestre encerrado (Fev/Mai/Ago/Nov — 3 meses auditados) + meses seguintes
  /// ainda não auditados até o mês corrente (sempre 4 a 6 meses, ordem desc).
  static List<String> officialCurrentArchiveMonths([DateTime? now]) {
    final base = now ?? DateTime.now();
    final int monthsSinceQuarterEnd = switch (base.month) {
      12 => 1,
      1 => 2,
      2 => 3,
      3 => 1,
      4 => 2,
      5 => 3,
      6 => 1,
      7 => 2,
      8 => 3,
      9 => 1,
      10 => 2,
      _ => 3,
    };
    final totalMonths = 3 + monthsSinceQuarterEnd;
    final out = <String>[];
    for (int i = 0; i < totalMonths; i++) {
      final d = DateTime(base.year, base.month - i, 1);
      out.add('${d.year}-${d.month.toString().padLeft(2, '0')}');
    }
    return out;
  }

  /// Demais meses fora do Arquivo Corrente oficial (outros meses dos últimos 12m + antigos).
  List<String> get otherMonths {
    final activeSet = officialCurrentArchiveMonths().toSet();
    final out = <String>{};
    for (final m in last12Months) {
      if (!activeSet.contains(m)) out.add(m);
    }
    for (final m in currentMonths) {
      if (!activeSet.contains(m)) out.add(m);
    }
    for (final d in documents) {
      if (d.scope == AccountFolderScope.permanent) continue;
      final mk = d.normalizedMonthKey;
      if (mk.length == 7 && !activeSet.contains(mk)) out.add(mk);
    }
    for (final mk in monthlyLedgers.keys) {
      if (mk.length == 7 && !activeSet.contains(mk)) out.add(mk);
    }
    for (final mk in archivedMonthKeys) {
      if (mk.length == 7 && !activeSet.contains(mk)) out.add(mk);
    }
    return out.toList()..sort((a, b) => b.compareTo(a));
  }

  /// Retorna os **12 meses** para trás a partir do mês atual (ordem mais recente → mais antigo).
  static List<String> defaultCurrentMonths([DateTime? now]) {
    final base = now ?? DateTime.now();
    final out = <String>[];
    for (int i = 0; i < 12; i++) {
      final d = DateTime(base.year, base.month - i, 1);
      out.add('${d.year}-${d.month.toString().padLeft(2, '0')}');
    }
    return out;
  }

  /// Meses pertencentes à janela principal dos últimos 12 meses (ordem desc).
  List<String> get last12Months {
    final defaults = defaultCurrentMonths();
    final set = <String>{...defaults};
    return set.toList()..sort((a, b) => b.compareTo(a));
  }

  /// Janela móvel de 12 meses usada no **gráfico** e no **cálculo automático do Saldo Limite**.
  /// Se o mês corrente (ex.: Dez/2026) ainda não tem lançamentos mas há meses fechados
  /// (ex.: Dez/2025–Nov/2026), ancora no último mês lançado para cobrir 12/12 meses reais.
  List<String> get effective12Months {
    final defaults = last12Months;
    final currentMonth = defaults.first;
    final currentLedger = monthlyLedgers[currentMonth];
    if (currentLedger != null && currentLedger.hasAnyValue) {
      return defaults;
    }
    final latestWithData =
        monthlyLedgers.keys
            .where(
              (k) => k.length == 7 && (monthlyLedgers[k]?.hasAnyValue ?? false),
            )
            .toList()
          ..sort((a, b) => b.compareTo(a));
    if (latestWithData.isEmpty) return defaults;
    final anchorParts = latestWithData.first.split('-');
    final y = int.tryParse(anchorParts[0]);
    final m = int.tryParse(anchorParts[1]);
    if (y == null || m == null || m < 1 || m > 12) return defaults;
    final out = <String>[];
    for (int i = 0; i < 12; i++) {
      final d = DateTime(y, m - i, 1);
      out.add('${d.year}-${d.month.toString().padLeft(2, '0')}');
    }
    return out;
  }

  /// Meses mais antigos que 12 meses (com documentos, lançamentos ou adicionados manualmente).
  List<String> get olderMonths {
    final recent = last12Months.toSet();
    final older = <String>{};
    for (final m in currentMonths) {
      if (!recent.contains(m)) older.add(m);
    }
    for (final d in documents) {
      if (d.scope == AccountFolderScope.permanent) continue;
      final mk = d.normalizedMonthKey;
      if (mk.length == 7 && !recent.contains(mk)) older.add(mk);
    }
    for (final mk in monthlyLedgers.keys) {
      if (!recent.contains(mk)) older.add(mk);
    }
    for (final mk in archivedMonthKeys) {
      if (!recent.contains(mk)) older.add(mk);
    }
    return older.toList()..sort((a, b) => b.compareTo(a));
  }

  bool isMonthArchived(String monthKey) {
    if (archivedMonthKeys.contains(monthKey)) return true;
    return documents.any(
      (d) =>
          d.scope == AccountFolderScope.archive7y &&
          d.normalizedMonthKey == monthKey,
    );
  }

  /// Detecta se um nome de arquivo refere-se ao **Extrato da Conta da Congregação em Betel**
  /// (e não a uma carta de agradecimento ATV).
  static bool isBetelStatementFileName(String raw) {
    final lower = raw.toLowerCase();
    final isThankYouLetter =
        lower.contains('carta') ||
        lower.contains('agradec') ||
        lower.contains('atv');
    if (isThankYouLetter && !lower.contains('extrato')) return false;
    return lower.contains('extrato') ||
        lower.contains('betel') ||
        lower.contains('statement');
  }

  /// Nome completo do mês em português (ex.: `'2026-11'` → `'Novembro 2026'`).
  static String monthFullLabel(String monthKey) {
    const names = [
      '',
      'Janeiro',
      'Fevereiro',
      'Março',
      'Abril',
      'Maio',
      'Junho',
      'Julho',
      'Agosto',
      'Setembro',
      'Outubro',
      'Novembro',
      'Dezembro',
    ];
    final clean = monthKey.contains('/') ? monthKey.split('/').last : monthKey;
    final parts = clean.split('-');
    if (parts.length != 2) return clean;
    final m = int.tryParse(parts[1]) ?? 0;
    if (m < 1 || m > 12) return clean;
    return '${names[m]} ${parts[0]}';
  }

  /// Padrão simples e humano de nome de arquivo S-27b (mínimo de `_`!).
  /// Exemplos: `S-26.pdf`, `S-30.pdf`, `TO-62.pdf`, `Extrato Bancário.pdf`,
  /// `Extrato da Conta da Congregação em Betel - Novembro 2026.pdf`,
  /// `Carta de Agradecimento 01.pdf`, `Despesa 01.pdf`.
  static String buildStandardizedFileName({
    required AccountFolderScope scope,
    required String periodKey,
    required String slotKey,
    required String originalFileName,
    int sequenceNumber = 1,
    bool signed = false,
  }) {
    final dotIdx = originalFileName.lastIndexOf('.');
    final ext = (dotIdx != -1 && dotIdx < originalFileName.length - 1)
        ? originalFileName
              .substring(dotIdx + 1)
              .toLowerCase()
              .replaceAll(RegExp(r'[^a-z0-9]'), '')
        : 'pdf';
    final signedSuffix = signed ? ' (assinado)' : '';

    if (scope == AccountFolderScope.permanent) {
      final spec = permanentSlots.where((s) => s.key == slotKey).firstOrNull;
      final code = spec?.shortCode ?? _sanitizeSegment(slotKey);
      final seqSuffix = sequenceNumber > 1 ? ' $sequenceNumber' : '';
      return '$code$seqSuffix$signedSuffix.$ext';
    }

    if (slotKey == 'correspondencia_betel' &&
        isBetelStatementFileName(originalFileName)) {
      final monthFull = monthFullLabel(periodKey);
      final seqSuffix = sequenceNumber > 1 ? ' ($sequenceNumber)' : '';
      return 'Extrato da Conta da Congregação em Betel - $monthFull$seqSuffix$signedSuffix.$ext';
    }

    final spec = monthlySlots.where((s) => s.key == slotKey).firstOrNull;
    final code = spec?.shortCode ?? _sanitizeSegment(slotKey);
    if (spec != null && spec.storeInMonthRoot) {
      final seqSuffix = sequenceNumber > 1 ? ' ($sequenceNumber)' : '';
      return '$code$seqSuffix$signedSuffix.$ext';
    }
    final seq = sequenceNumber.toString().padLeft(2, '0');
    return '$code $seq$signedSuffix.$ext';
  }

  static String _sanitizeSegment(String raw) => raw
      .trim()
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')
      .replaceAll(RegExp(r'_+'), '_');

  static bool isQuarterEndMonth(String monthKey) {
    final parts = monthKey.split('-');
    if (parts.length != 2) return false;
    final m = int.tryParse(parts[1]) ?? 0;
    return m == 2 || m == 5 || m == 8 || m == 11;
  }

  static String serviceYearForMonth(String monthKey) {
    final parts = monthKey.split('-');
    if (parts.length != 2) return 'AS ${DateTime.now().year}';
    final y = int.tryParse(parts[0]) ?? DateTime.now().year;
    final m = int.tryParse(parts[1]) ?? 1;
    final sy = m >= 9 ? y + 1 : y;
    return 'AS $sy';
  }

  static String monthLabel(String monthKey) {
    const names = [
      '',
      'Jan',
      'Fev',
      'Mar',
      'Abr',
      'Mai',
      'Jun',
      'Jul',
      'Ago',
      'Set',
      'Out',
      'Nov',
      'Dez',
    ];
    final parts = monthKey.split('-');
    if (parts.length != 2) return monthKey;
    final m = int.tryParse(parts[1]) ?? 0;
    if (m < 1 || m > 12) return monthKey;
    return '${names[m]}/${parts[0]}';
  }

  static ({String key, String label, List<String> months}) quarterForMonth(
    String monthKey,
  ) {
    final parts = monthKey.split('-');
    final y =
        int.tryParse(parts.isNotEmpty ? parts[0] : '') ?? DateTime.now().year;
    final m = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 1;
    int startYear = y;
    int startMonth;
    if (m >= 9 && m <= 11) {
      startMonth = 9;
    } else if (m == 12) {
      startMonth = 12;
    } else if (m <= 2) {
      startYear = y - 1;
      startMonth = 12;
    } else if (m <= 5) {
      startMonth = 3;
    } else {
      startMonth = 6;
    }
    final months = <String>[];
    for (int i = 0; i < 3; i++) {
      final d = DateTime(startYear, startMonth + i, 1);
      months.add('${d.year}-${d.month.toString().padLeft(2, '0')}');
    }
    final first = months.first;
    final last = months.last;
    final label =
        '${monthLabel(first).split('/').first}–${monthLabel(last).split('/').first} ${last.split('-').first}';
    return (key: '${first}_$last', label: label, months: months);
  }

  /// Calculadora Oficial de Saldo Limite (S-27b § 8).
  /// Evita `1 << 60`, que vira `0` em Dart Web (`dart2js`) e zerava a média mensal.
  static SaldoLimiteBand computeSaldoLimiteBand({
    required int expenses12mCents,
    int expectedAdjustmentsCents = 0,
    bool computedFromLedgers = false,
    int monthsCountUsed = 0,
    List<int> monthlyExpensesCents = const [],
  }) {
    final rawTotal = expenses12mCents + expectedAdjustmentsCents;
    final total = rawTotal < 0 ? 0 : rawTotal;
    final avg = (total / 12.0).round();
    final min2x = avg * 2;
    final max3x = avg * 3;
    final projected =
        (computedFromLedgers && monthsCountUsed > 0 && monthsCountUsed < 12)
        ? ((expenses12mCents / monthsCountUsed) * 12).round()
        : expenses12mCents;

    final positives = monthlyExpensesCents.where((e) => e > 0).toList();
    double multiplier = 2.5;
    int maxMonthly = positives.isNotEmpty ? positives.reduce(math.max) : 0;
    String reason;

    if (positives.length >= 2) {
      final mean = positives.reduce((a, b) => a + b) / positives.length;
      double variance = 0;
      for (final v in positives) {
        final d = v - mean;
        variance += d * d;
      }
      final stdDev = math.sqrt(variance / positives.length);
      final cv = mean > 0 ? stdDev / mean : 0.0;
      final spikeRatio = mean > 0 ? maxMonthly / mean : 1.0;
      final rawMult =
          2.30 + (cv * 0.85) + math.max(0.0, spikeRatio - 1.35) * 0.25;
      multiplier = (rawMult.clamp(2.0, 3.0) * 20).round() / 20.0;
      final multLabel = multiplier.toStringAsFixed(2).replaceAll('.', ',');
      if (multiplier <= 2.35) {
        reason =
            'Despesas mensais estáveis — reserva próxima de $multLabel× cobre bem o mês.';
      } else if (multiplier <= 2.65) {
        reason =
            'Variação moderada entre meses — $multLabel× equilibra segurança e evita excesso.';
      } else {
        reason =
            'Picos sazonais (maior mês: ${formatBrl(maxMonthly)}) — reserva de $multLabel× dá margem segura.';
      }
    } else {
      reason =
          'Ponto central oficial (2,50×) entre o mínimo (2×) e o máximo (3×).';
    }

    final suggested = SaldoLimiteBand.roundSuggestedWithinBand(
      (avg * multiplier).round(),
      min2x,
      max3x,
    );

    return SaldoLimiteBand(
      expenses12mCents: expenses12mCents,
      expectedAdjustmentsCents: expectedAdjustmentsCents,
      monthlyAverageCents: avg,
      min2xCents: min2x,
      max3xCents: max3x,
      suggestedMultiplier: multiplier,
      suggestedSaldoLimiteCents: suggested,
      suggestionReason: reason,
      maxMonthlyExpenseCents: maxMonthly,
      computedFromLedgers: computedFromLedgers,
      monthsCountUsed: monthsCountUsed,
      projectedAnnualized12mCents: projected,
    );
  }

  /// Calcula automaticamente o Saldo Limite a partir dos lançamentos mensais registrados
  /// (usando os 12 meses de `effective12Months`, despesas regulares `D + G`, excluindo `GP` per § 10).
  /// Caso não haja lançamentos nessa janela, aproveita automaticamente quaisquer
  /// meses anteriores já importados; só usa `expenses12mCents` manual se não houver nenhum mês.
  SaldoLimiteBand get autoSaldoLimiteBand {
    final keys = effective12Months;
    int sum = 0;
    int used = 0;
    final monthlyList = <int>[];
    for (final mk in keys) {
      final l = monthlyLedgers[mk];
      if (l != null && l.despesasRegularesCents > 0) {
        sum += l.despesasRegularesCents;
        monthlyList.add(l.despesasRegularesCents);
        used++;
      }
    }
    if (used == 0) {
      final allKeys = monthlyLedgers.keys.toList()
        ..sort((a, b) => b.compareTo(a));
      for (final mk in allKeys) {
        if (used >= 12) break;
        final l = monthlyLedgers[mk];
        if (l != null && l.despesasRegularesCents > 0) {
          sum += l.despesasRegularesCents;
          monthlyList.add(l.despesasRegularesCents);
          used++;
        }
      }
    }
    if (used > 0) {
      return computeSaldoLimiteBand(
        expenses12mCents: sum,
        expectedAdjustmentsCents: expectedAdjustmentsCents,
        computedFromLedgers: true,
        monthsCountUsed: used,
        monthlyExpensesCents: monthlyList,
      );
    }
    return computeSaldoLimiteBand(
      expenses12mCents: expenses12mCents,
      expectedAdjustmentsCents: expectedAdjustmentsCents,
    );
  }

  /// Despesas 12m efetivas para pré-preenchimento (usa manual se > 0, senão soma dos meses lançados).
  int get autoExpenses12mCents => expenses12mCents > 0
      ? expenses12mCents
      : autoSaldoLimiteBand.expenses12mCents;

  /// Valor efetivo do Saldo Limite aprovado (respeita override manual se definido!).
  int get effectiveSaldoLimiteCents {
    if (manualSaldoLimiteOverrideCents != null &&
        manualSaldoLimiteOverrideCents! > 0) {
      return manualSaldoLimiteOverrideCents!;
    }
    if (approvedSaldoLimiteCents > 0) return approvedSaldoLimiteCents;
    return autoSaldoLimiteBand.min2xCents;
  }

  /// Resolução mensal Obra Mundial: usa o valor salvo ou infere automaticamente
  /// do lançamento mensal mais recente (`resolucaoMensalCents` ou fallback legado `donativosObraMundialCents`).
  int get autoMonthlyResolutionCents {
    if (monthlyWorldWorkResolutionCents > 0) {
      return monthlyWorldWorkResolutionCents;
    }
    final keys = monthlyLedgers.keys.toList()..sort((a, b) => b.compareTo(a));
    for (final k in keys) {
      final v = monthlyLedgers[k]?.resolucaoMensalCents ?? 0;
      if (v > 0) return v;
    }
    for (final k in keys) {
      final v = monthlyLedgers[k]?.donativosObraMundialCents ?? 0;
      if (v > 0) return v;
    }
    return 0;
  }

  bool get isMonthlyResolutionAutoInferred =>
      monthlyWorldWorkResolutionCents == 0 && autoMonthlyResolutionCents > 0;

  /// Grandes despesas previstas (§ 10): usa o valor salvo ou infere automaticamente
  /// do último `GP` encontrado nos lançamentos mensais.
  int get autoLargeExpensesCents {
    if (expectedLargeExpensesCents > 0) return expectedLargeExpensesCents;
    final keys = monthlyLedgers.keys.toList()..sort((a, b) => b.compareTo(a));
    for (final k in keys) {
      final v = monthlyLedgers[k]?.grandesDespesasPrevistasCents ?? 0;
      if (v > 0) return v;
    }
    return 0;
  }

  bool get isLargeExpensesAutoInferred =>
      expectedLargeExpensesCents == 0 && autoLargeExpensesCents > 0;

  /// Secretário: usa o campo salvo ou aproveita o último informado nas auditorias trimestrais.
  String get autoSecretaryName {
    if (secretaryName.trim().isNotEmpty) return secretaryName.trim();
    for (final a in audits) {
      if (a.secretaryName.trim().isNotEmpty) return a.secretaryName.trim();
    }
    return '';
  }

  /// Servo de Contas: usa o campo salvo ou aproveita o último informado nas auditorias trimestrais.
  String get autoAccountsServantName {
    if (accountsServantName.trim().isNotEmpty) {
      return accountsServantName.trim();
    }
    for (final a in audits) {
      if (a.accountsServantName.trim().isNotEmpty) {
        return a.accountsServantName.trim();
      }
    }
    return '';
  }

  /// Retorna os saldos mais recentes registrados nos lançamentos mensais (ou campos globais).
  CongregationMonthlyLedger? get latestLedgerWithValues {
    final keys = monthlyLedgers.keys.toList()..sort((a, b) => b.compareTo(a));
    for (final k in keys) {
      final l = monthlyLedgers[k];
      if (l != null && l.hasAnyValue) return l;
    }
    return null;
  }

  static String formatBrl(int cents) {
    final neg = cents < 0;
    final abs = cents.abs();
    final reais = abs ~/ 100;
    final dec = (abs % 100).toString().padLeft(2, '0');
    final s = reais.toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write('.');
      buf.write(s[i]);
    }
    return '${neg ? '-' : ''}R\$ $buf,$dec';
  }

  static String buildMonthlyResolutionText({
    required String congregationName,
    required int monthlyAmountCents,
    required int serviceYear,
  }) {
    final name = congregationName.trim().isEmpty
        ? '[Nome da Congregação]'
        : congregationName.trim();
    final value = formatBrl(monthlyAmountCents);
    return 'A congregação $name decidiu fazer um donativo mensal para a obra mundial '
        'das Testemunhas de Jeová no valor de $value para o ano de serviço de $serviceYear. '
        'Esse donativo mensal será feito usando os donativos que a congregação recebe. '
        'A congregação também decidiu enviar para a obra mundial das Testemunhas de Jeová '
        'os valores que ultrapassem o saldo limite da congregação por vários meses. '
        'Entendemos que o saldo limite para os fundos da congregação é determinado anualmente '
        'pelo corpo de anciãos, de acordo com as orientações fornecidas no documento '
        'Instruções para as Contas da Congregação (S-27b).';
  }

  /// Texto literal do Anúncio Mensal oficial (página 2 do formulário `S-30`).
  static String buildMonthlyAnnouncementText({
    required String monthKey,
    required int totalReceiptsCents,
    required int totalExpensesCents,
    required int worldWorkCents,
    required int endingBalanceCents,
  }) {
    final lbl = monthLabel(monthKey);
    final wwSentence = worldWorkCents > 0
        ? ' Foi enviado ${formatBrl(worldWorkCents)} para a obra mundial.'
        : '';
    return 'Uma cópia do Relatório Mensal de Contas da Congregação do mês de $lbl '
        'será colocada no quadro de anúncios. Em resumo, a congregação recebeu um '
        'total de ${formatBrl(totalReceiptsCents)}. As despesas da congregação para '
        'o mês deram um total de ${formatBrl(totalExpensesCents)}. Isso deixa no '
        'final do mês um saldo de ${formatBrl(endingBalanceCents)}.$wwSentence';
  }

  static String buildAuditAnnouncementText({required String periodLabel}) {
    final period = periodLabel.trim().isEmpty
        ? '[período]'
        : periodLabel.trim();
    return 'Gostaríamos de informar que a auditoria das contas da congregação '
        'do período de $period foi feita.';
  }

  List<String> get governanceWarnings {
    final warnings = <String>[];
    final effectiveServant = autoAccountsServantName.trim();
    final srv = effectiveServant.toLowerCase();
    if (approvedPayers.isNotEmpty && approvedPayers.length < 2) {
      warnings.add(
        'A lista de aprovados para pagamento deve ter entre 2 e 5 irmãos (§ 4, § 51.1).',
      );
    }
    if (approvedPayers.length > 5) {
      warnings.add(
        'A lista de aprovados para pagamento excede o máximo recomendado de 5 irmãos (§ 4).',
      );
    }
    if (srv.isNotEmpty &&
        approvedPayers.any((p) => p.trim().toLowerCase() == srv)) {
      warnings.add(
        'O Servo de Contas ($effectiveServant) NÃO pode constar na lista de aprovados para pagamento (§§ 4, 20, 29).',
      );
    }
    final latest = latestLedgerWithValues;
    final targetS26 =
        latest?.effectiveSaldoContaS26Cents ?? s26BalanceLastReconciledCents;
    final rec = latest?.reconciliation;
    final b = (rec != null && rec.confirmed)
        ? rec.item9ReconciledBalanceCents
        : (latest?.saldoExtratoBancarioCents ?? bankBalanceLastReconciledCents);
    final s30 = latest?.saldoS30Cents ?? s30BalanceLastReconciledCents;
    final s30Mismatch = s30 > 0 && (latest?.saldoS26Cents ?? targetS26) != s30;
    if (b != targetS26 || s30Mismatch) {
      warnings.add(
        'Conferência pendente: Extrato/Confronto (${formatBrl(b)}), '
        'S-26 (${formatBrl(targetS26)}) e '
        'S-30 (${formatBrl(s30)}) estão divergentes (§§ 38, 44).',
      );
    }
    return warnings;
  }

  /// Documentos de um mês — **inclui arquivados** para que nunca sumam do Arquivo Corrente!
  List<CongregationAccountDoc> docsForMonth(String monthKey) => documents
      .where(
        (d) =>
            d.scope != AccountFolderScope.permanent &&
            d.normalizedMonthKey == monthKey,
      )
      .toList();

  List<CongregationAccountDoc> docsForPermanent() =>
      documents.where((d) => d.scope == AccountFolderScope.permanent).toList();

  List<CongregationAccountDoc> docsForArchive() => documents
      .where(
        (d) =>
            d.scope == AccountFolderScope.archive7y ||
            (d.scope != AccountFolderScope.permanent &&
                archivedMonthKeys.contains(d.normalizedMonthKey)),
      )
      .toList();

  /// Verifica se a data de envio do TO-62 (`DD/MM/AAAA`) foi até o **dia 6 do mês seguinte** (§ 26).
  static bool isTo62DateOnTime(String monthKey, String submittedDateBr) {
    final mParts = monthKey.split('-');
    final dParts = submittedDateBr.trim().split('/');
    if (mParts.length != 2 || dParts.length != 3) return false;
    final y = int.tryParse(mParts[0]);
    final m = int.tryParse(mParts[1]);
    final day = int.tryParse(dParts[0]);
    final sm = int.tryParse(dParts[1]);
    final sy = int.tryParse(dParts[2]);
    if (y == null || m == null || day == null || sm == null || sy == null) {
      return false;
    }
    final submitted = DateTime(sy, sm, day);
    final deadline = DateTime(y, m + 1, 6);
    return !submitted.isAfter(deadline);
  }

  /// Idade aproximada em anos de um Ano de Serviço (`AS_2027` -> encerrado em Ago/2027).
  static int serviceYearAgeYears(String serviceYearKey, [DateTime? now]) {
    final m = RegExp(r'(20\d{2})').firstMatch(serviceYearKey);
    if (m == null) return 0;
    final endYear = int.tryParse(m.group(1)!) ?? 0;
    final base = now ?? DateTime.now();
    final endDate = DateTime(endYear, 8, 31);
    if (base.isBefore(endDate)) return 0;
    return base.difference(endDate).inDays ~/ 365;
  }

  static bool isServiceYearPast7Years(String serviceYearKey, [DateTime? now]) =>
      serviceYearAgeYears(serviceYearKey, now) >= 7;

  bool hasBankStatementForMonth(String monthKey) =>
      docsForMonth(monthKey).any((d) => d.slotKey == 'extratos_bancarios');

  bool hasSignedBankStatementForMonth(String monthKey) =>
      docsForMonth(monthKey)
          .any((d) => d.slotKey == 'extratos_bancarios' && d.signed) ||
      (monthlyLedgers[monthKey]?.extratoRubricadoSecretario ?? false);

  bool hasUnsignedBankStatementForMonth(String monthKey) =>
      hasBankStatementForMonth(monthKey) &&
      !hasSignedBankStatementForMonth(monthKey);

  bool hasBetelStatementForMonth(String monthKey) => docsForMonth(monthKey).any(
    (d) =>
        d.slotKey == 'correspondencia_betel' &&
        isBetelStatementFileName(
          d.originalFileName.isNotEmpty ? d.originalFileName : d.fileName,
        ),
  );

  bool hasThankYouLetterForMonth(String monthKey) => docsForMonth(monthKey).any(
    (d) =>
        d.slotKey == 'correspondencia_betel' &&
        !isBetelStatementFileName(
          d.originalFileName.isNotEmpty ? d.originalFileName : d.fileName,
        ),
  );

  /// Alerta pós-auditoria (§ 55): S-25b anexado ou auditoria registrada, mas cópias S-24
  /// ainda não foram marcadas como destruídas.
  bool isS24DestructionPendingForQuarter(
    ({String key, String label, List<String> months}) quarter,
  ) {
    final matchingAudits = audits.where(
      (a) => a.quarterKey.startsWith(quarter.key) || a.label == quarter.label,
    );
    if (matchingAudits.any((a) => a.s24CopiesDestroyed)) return false;
    final hasS25bDoc = quarter.months.any(
      (mk) => docsForMonth(mk).any((d) => d.slotKey == 's25b'),
    );
    return hasS25bDoc || matchingAudits.any((a) => a.isCompleted);
  }

  /// Checklist consolidado **"Pronto para Auditoria" (S-25b)** para um trimestre.
  List<({String label, bool ok, String detail})> evaluateQuarterAuditReadiness(
    ({String key, String label, List<String> months}) quarter,
  ) {
    final items = <({String label, bool ok, String detail})>[];
    for (final mk in quarter.months) {
      final lbl = monthLabel(mk);
      final docs = docsForMonth(mk);
      final ledger = monthlyLedgers[mk];
      final hasS26 = docs.any((d) => d.slotKey == 's26');
      final needsOther =
          CongregationBankReconciliation.usesHubBalanceRemittanceRule(mk) &&
          (ledger?.saldoOutraContaS26Cents ?? 0) > 0;
      final hasOtherConfronto =
          !needsOther ||
          (ledger?.reconciliation?.otherAccount?.confirmed ?? false);
      final hasConfronto =
          (((ledger?.reconciliation?.confirmed ?? false) &&
              hasOtherConfronto) ||
          docs.any(
            (d) =>
                d.slotKey == 's26' &&
                d.fileName.toLowerCase().contains('confronto'),
          ));
      final hasS30 = docs.any((d) => d.slotKey == 's30');
      final hasTo62 =
          docs.any((d) => d.slotKey == 'to62') ||
          (ledger?.to62EnviadoNoPrazo ?? false);
      final hasS24 =
          docs.any((d) => d.slotKey == 's24_donativos') ||
          (ledger?.s24ZeroConfirmed ?? false);
      final hasElec = docs.any((d) => d.slotKey == 'donativos_eletronicos');
      final hasDesp = docs.any((d) => d.slotKey == 'despesas');
      final hasBetel = hasBetelStatementForMonth(mk);
      final hasAtv = hasThankYouLetterForMonth(mk);
      final hasStmtSigned = hasSignedBankStatementForMonth(mk);

      final monthOk =
          hasS26 &&
          hasConfronto &&
          hasS30 &&
          hasTo62 &&
          hasS24 &&
          hasElec &&
          hasDesp &&
          hasBetel &&
          hasAtv &&
          hasStmtSigned;

      final missing = <String>[
        if (!hasS26) 'S-26',
        if (!hasConfronto) 'Confronto',
        if (!hasS30) 'S-30',
        if (!hasStmtSigned) 'Extrato rubricado (§ 5)',
        if (!hasTo62) 'TO-62 (§ 26)',
        if (!hasS24) 'S-24 ou S-24 zerado (§ 12)',
        if (!hasElec) 'Donativos Eletrônicos',
        if (!hasDesp) 'Despesas',
        if (!hasBetel) 'Extrato Betel (§ 50.7)',
        if (!hasAtv) 'Carta ATV (§ 50.7)',
      ];
      items.add((
        label: '$lbl — Documentos do mês',
        ok: monthOk,
        detail: monthOk
            ? 'Completo e conferido'
            : 'Falta: ${missing.join(', ')}',
      ));
    }

    final perm = evaluatePermanentCompleteness();
    items.add((
      label: 'Aprovações Permanentes (§ 51)',
      ok: perm.isComplete,
      detail: perm.isComplete
          ? '${perm.filledRequired}/${perm.totalRequired} obrigatórios OK'
          : 'Falta: ${perm.missingRequiredSlots.map((s) => s.shortCode).join(', ')}',
    ));

    final gov = governanceWarnings;
    items.add((
      label: 'Governança & Conciliação',
      ok: gov.isEmpty,
      detail: gov.isEmpty ? 'Sem alertas pendentes' : gov.join(' | '),
    ));

    final s24Pending = isS24DestructionPendingForQuarter(quarter);
    items.add((
      label: 'Pós-auditoria: cópias S-24 destruídas (§ 55)',
      ok: !s24Pending,
      detail: s24Pending
          ? 'Pendente confirmar destruição das cópias S-24 após auditoria.'
          : 'OK / Ainda não encerrada',
    ));
    return items;
  }

  List<String> get archivedServiceYears {
    final years = <String>{};
    for (final mk in archivedMonthKeys) {
      years.add(serviceYearForMonth(mk).replaceAll(' ', '_'));
    }
    for (final d in docsForArchive()) {
      years.add(serviceYearForMonth(d.normalizedMonthKey).replaceAll(' ', '_'));
    }
    final sorted = years.toList()..sort((a, b) => b.compareTo(a));
    return sorted;
  }

  FolderCompleteness evaluateMonthCompleteness(String monthKey) {
    final docs = docsForMonth(monthKey);
    final presentSlots = docs.map((d) => d.slotKey).toSet();
    final isQEnd = isQuarterEndMonth(monthKey);

    int totalReq = 0;
    int filledReq = 0;
    int optFilled = 0;
    final missing = <AccountSlotSpec>[];

    for (final spec in monthlySlots) {
      final applicable = !spec.onlyLastMonthOfQuarter || isQEnd;
      if (!applicable) continue;
      final hasDoc = presentSlots.contains(spec.key);
      if (spec.required) {
        totalReq++;
        if (hasDoc) {
          filledReq++;
        } else {
          missing.add(spec);
        }
      } else if (hasDoc) {
        optFilled++;
      }
    }

    return FolderCompleteness(
      label: monthLabel(monthKey),
      filledRequired: filledReq,
      totalRequired: totalReq,
      optionalFilled: optFilled,
      missingRequiredSlots: missing,
    );
  }

  FolderCompleteness evaluatePermanentCompleteness() {
    final docs = docsForPermanent();
    final presentSlots = docs.map((d) => d.slotKey).toSet();
    int totalReq = 0;
    int filledReq = 0;
    int optFilled = 0;
    final missing = <AccountSlotSpec>[];

    for (final spec in permanentSlots) {
      final hasDoc = presentSlots.contains(spec.key);
      if (spec.required) {
        totalReq++;
        if (hasDoc) {
          filledReq++;
        } else {
          missing.add(spec);
        }
      } else if (hasDoc) {
        optFilled++;
      }
    }
    return FolderCompleteness(
      label: 'Aprovações Permanentes',
      filledRequired: filledReq,
      totalRequired: totalReq,
      optionalFilled: optFilled,
      missingRequiredSlots: missing,
    );
  }

  static List<CongregationAccountReminder> defaultReminders([DateTime? now]) {
    final base = now ?? DateTime.now();
    final nextMonth = DateTime(base.year, base.month + 1, 6);
    final dueTo62 =
        '${nextMonth.day.toString().padLeft(2, '0')}/${nextMonth.month.toString().padLeft(2, '0')}/${nextMonth.year}';
    return [
      CongregationAccountReminder(
        id: 'rem_to62',
        title: 'Enviar registro TO-62 a Betel (transferências do mês)',
        sectionRef: '§ 26',
        dueLabel: 'Até $dueTo62',
      ),
      const CongregationAccountReminder(
        id: 'rem_deposit',
        title: 'Confirmar ao menos 1 depósito bancário no mês (sem misturar meses)',
        sectionRef: '§ 14',
        dueLabel: 'Mensal',
      ),
      const CongregationAccountReminder(
        id: 'rem_secretary_initial',
        title: 'Secretário inspecionar e rubricar o extrato bancário',
        sectionRef: '§ 5',
        dueLabel: 'Antes da conciliação',
      ),
      const CongregationAccountReminder(
        id: 'rem_reconcile',
        title:
            'Conferir fechamento: Extrato = S-26 = S-30 (Donativos = R\$ 0,00)',
        sectionRef: '§§ 37, 38, 44',
        dueLabel: 'Fechamento mensal',
      ),
      const CongregationAccountReminder(
        id: 'rem_s30_announce',
        title: 'Preparar e ler o Anúncio Mensal das Contas (S-30)',
        sectionRef: '§ 45',
        dueLabel: 'Mensal',
      ),
      const CongregationAccountReminder(
        id: 'rem_s25b_audit',
        title: 'Realizar verificação trimestral S-25b (3º mês) e destruir cópias S-24 após',
        sectionRef: '§§ 53–55',
        dueLabel: 'Nov, Fev, Mai, Ago',
      ),
    ];
  }

  String buildCompletenessReportText({required List<String> monthsIncluded}) {
    final buf = StringBuffer();
    final now = DateTime.now();
    final today =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
    buf.writeln(
      '==============================================================',
    );
    buf.writeln('RELATÓRIO DE COMPLETUDE — CONTAS DA CONGREGAÇÃO (S-27b-T Ba)');
    buf.writeln(
      '==============================================================',
    );
    buf.writeln('Gerado em: $today');
    if (congregationName.trim().isNotEmpty) {
      buf.writeln(
        'Congregação: $congregationName${congregationNumber.trim().isNotEmpty ? ' ($congregationNumber)' : ''}',
      );
    }
    if (coordinatorName.trim().isNotEmpty) {
      buf.writeln('Coordenador: $coordinatorName');
    }
    if (autoSecretaryName.isNotEmpty) {
      buf.writeln('Secretário: $autoSecretaryName');
    }
    if (autoAccountsServantName.isNotEmpty) {
      buf.writeln('Servo de Contas: $autoAccountsServantName');
    }
    if (approvedPayers.isNotEmpty) {
      buf.writeln('Aprovados p/ pagamento: ${approvedPayers.join(', ')}');
    }
    buf.writeln();

    final govWarnings = governanceWarnings;
    if (govWarnings.isNotEmpty) {
      buf.writeln('ALERTAS DE GOVERNANÇA E CONCILIAÇÃO:');
      for (final w in govWarnings) {
        buf.writeln('  - $w');
      }
      buf.writeln();
    }

    final band = autoSaldoLimiteBand;
    buf.writeln('RESUMO DO SALDO LIMITE (§ 8):');
    buf.writeln(
      '  Origem: ${band.computedFromLedgers ? 'Automático (${band.monthsCountUsed} mês(es) lançados)' : 'Manual'}',
    );
    buf.writeln('  Média mensal [C]: ${formatBrl(band.monthlyAverageCents)}');
    buf.writeln(
      '  Faixa oficial (2x a 3x): ${formatBrl(band.min2xCents)} a ${formatBrl(band.max3xCents)}',
    );
    buf.writeln(
      '  Sugestão recomendada (${band.suggestedMultiplier.toStringAsFixed(2).replaceAll('.', ',')}x): '
      '${formatBrl(band.suggestedSaldoLimiteCents)}',
    );
    if (band.computedFromLedgers &&
        band.monthsCountUsed > 0 &&
        band.monthsCountUsed < 12) {
      buf.writeln(
        '  Projeção anualizada (${band.monthsCountUsed}/12m): ${formatBrl(band.projectedAnnualized12mCents)}/ano · '
        'Média proj.: ${formatBrl(band.projectedMonthlyAverageCents)} · '
        'Faixa proj.: ${formatBrl(band.projectedMin2xCents)} a ${formatBrl(band.projectedMax3xCents)}',
      );
    }
    buf.writeln(
      '  Saldo limite efetivo: ${formatBrl(effectiveSaldoLimiteCents)}'
      '${manualSaldoLimiteOverrideCents != null ? ' (ajustado manualmente)' : ''}',
    );
    buf.writeln(
      '  Grandes despesas previstas (§ 10): ${formatBrl(autoLargeExpensesCents)}',
    );
    buf.writeln();

    final perm = evaluatePermanentCompleteness();
    buf.writeln(
      'PASTA 02 — APROVAÇÕES PERMANENTES (§ 51): ${perm.filledRequired}/${perm.totalRequired} obrigatórios',
    );
    if (perm.missingRequiredSlots.isEmpty) {
      buf.writeln('  [OK] Todos os documentos obrigatórios presentes.');
    } else {
      for (final m in perm.missingRequiredSlots) {
        buf.writeln('  [FALTA] ${m.title} (${m.sectionRef})');
      }
    }
    buf.writeln();

    buf.writeln('PASTA 01 — ARQUIVO CORRENTE (§ 50):');
    for (final mk in monthsIncluded) {
      final comp = evaluateMonthCompleteness(mk);
      final archTag = isMonthArchived(mk) ? ' [ARQUIVADO 7 ANOS]' : '';
      buf.writeln(
        '  • ${comp.label} ($mk)$archTag: ${comp.filledRequired}/${comp.totalRequired} obrigatórios'
        '${comp.optionalFilled > 0 ? ' + ${comp.optionalFilled} opcionais' : ''}',
      );
      final ledger = monthlyLedgers[mk];
      if (ledger != null && ledger.hasAnyValue) {
        buf.writeln(
          '      Obra Mundial (caixas): ${formatBrl(ledger.donativosObraMundialCents)} · '
          'Recebimentos: ${formatBrl(ledger.totalRecebimentosCents)} · '
          'Despesas: ${formatBrl(ledger.totalDespesasCents)} · '
          'TO-62: ${formatBrl(ledger.totalRemessaCents)} · '
          'Saldo Extrato: ${formatBrl(ledger.saldoExtratoBancarioCents)}',
        );
      }
      if (comp.missingRequiredSlots.isEmpty) {
        buf.writeln('      [OK] Nada falta!');
      } else {
        for (final m in comp.missingRequiredSlots) {
          buf.writeln('      [FALTA] ${m.title} (${m.sectionRef})');
        }
      }
    }
    buf.writeln();

    if (audits.isNotEmpty) {
      buf.writeln('CONTROLE DE AUDITORIAS TRIMESTRAIS (S-25b / §§ 53–55):');
      for (final a in audits) {
        final status = a.isCompleted
            ? 'Concluída em ${a.completedAt!.day.toString().padLeft(2, '0')}/${a.completedAt!.month.toString().padLeft(2, '0')}/${a.completedAt!.year}'
            : 'Pendente';
        buf.writeln('  • ${a.label}: $status · Auditor: ${a.auditorName}');
        for (final w in a.segregationWarnings) {
          buf.writeln('      [ATENÇÃO] $w');
        }
        if (a.isCompleted && !a.s24CopiesDestroyed) {
          buf.writeln(
            '      [PENDENTE] Destruir cópias S-24 pós-auditoria (§ 55).',
          );
        }
      }
      buf.writeln();
    }

    return buf.toString();
  }

  CongregationAccountsState copyWith({
    String? congregationName,
    String? congregationNumber,
    String? secretaryName,
    String? coordinatorName,
    String? accountsServantName,
    List<String>? approvedPayers,
    int? expenses12mCents,
    int? expectedAdjustmentsCents,
    int? approvedSaldoLimiteCents,
    int? manualSaldoLimiteOverrideCents,
    bool clearManualSaldoLimiteOverride = false,
    int? expectedLargeExpensesCents,
    int? monthlyWorldWorkResolutionCents,
    int? coordinatorLimitCents,
    int? bankBalanceLastReconciledCents,
    int? s26BalanceLastReconciledCents,
    int? s30BalanceLastReconciledCents,
    String? lastReconciledMonth,
    List<String>? currentMonths,
    Set<String>? archivedMonthKeys,
    List<CongregationAccountDoc>? documents,
    Map<String, CongregationMonthlyLedger>? monthlyLedgers,
    List<CongregationQuarterAudit>? audits,
    List<CongregationAccountReminder>? reminders,
    Map<String, dynamic>? letterheadConfigJson,
    List<Map<String, dynamic>>? letterheadProfilesJson,
    List<Map<String, dynamic>>? customTemplatesJson,
    Map<String, Map<String, dynamic>>? templateOverridesJson,
    List<Map<String, dynamic>>? s24ReceiptsJson,
  }) {
    return CongregationAccountsState(
      congregationName: congregationName ?? this.congregationName,
      congregationNumber: congregationNumber ?? this.congregationNumber,
      secretaryName: secretaryName ?? this.secretaryName,
      coordinatorName: coordinatorName ?? this.coordinatorName,
      accountsServantName: accountsServantName ?? this.accountsServantName,
      approvedPayers: approvedPayers ?? this.approvedPayers,
      expenses12mCents: expenses12mCents ?? this.expenses12mCents,
      expectedAdjustmentsCents:
          expectedAdjustmentsCents ?? this.expectedAdjustmentsCents,
      approvedSaldoLimiteCents:
          approvedSaldoLimiteCents ?? this.approvedSaldoLimiteCents,
      manualSaldoLimiteOverrideCents: clearManualSaldoLimiteOverride
          ? null
          : (manualSaldoLimiteOverrideCents ??
                this.manualSaldoLimiteOverrideCents),
      expectedLargeExpensesCents:
          expectedLargeExpensesCents ?? this.expectedLargeExpensesCents,
      monthlyWorldWorkResolutionCents:
          monthlyWorldWorkResolutionCents ??
          this.monthlyWorldWorkResolutionCents,
      coordinatorLimitCents:
          coordinatorLimitCents ?? this.coordinatorLimitCents,
      bankBalanceLastReconciledCents:
          bankBalanceLastReconciledCents ?? this.bankBalanceLastReconciledCents,
      s26BalanceLastReconciledCents:
          s26BalanceLastReconciledCents ?? this.s26BalanceLastReconciledCents,
      s30BalanceLastReconciledCents:
          s30BalanceLastReconciledCents ?? this.s30BalanceLastReconciledCents,
      lastReconciledMonth: lastReconciledMonth ?? this.lastReconciledMonth,
      currentMonths: currentMonths ?? this.currentMonths,
      archivedMonthKeys: archivedMonthKeys ?? this.archivedMonthKeys,
      documents: documents ?? this.documents,
      monthlyLedgers: monthlyLedgers ?? this.monthlyLedgers,
      audits: audits ?? this.audits,
      reminders: reminders ?? this.reminders,
      letterheadConfigJson: letterheadConfigJson ?? this.letterheadConfigJson,
      letterheadProfilesJson:
          letterheadProfilesJson ?? this.letterheadProfilesJson,
      customTemplatesJson: customTemplatesJson ?? this.customTemplatesJson,
      templateOverridesJson:
          templateOverridesJson ?? this.templateOverridesJson,
      s24ReceiptsJson: s24ReceiptsJson ?? this.s24ReceiptsJson,
    );
  }

  Map<String, dynamic> toJson() => {
    'congregationName': congregationName,
    'congregationNumber': congregationNumber,
    'secretaryName': secretaryName,
    'coordinatorName': coordinatorName,
    'accountsServantName': accountsServantName,
    'approvedPayers': approvedPayers,
    'expenses12mCents': expenses12mCents,
    'expectedAdjustmentsCents': expectedAdjustmentsCents,
    'approvedSaldoLimiteCents': approvedSaldoLimiteCents,
    if (manualSaldoLimiteOverrideCents != null)
      'manualSaldoLimiteOverrideCents': manualSaldoLimiteOverrideCents,
    'expectedLargeExpensesCents': expectedLargeExpensesCents,
    'monthlyWorldWorkResolutionCents': monthlyWorldWorkResolutionCents,
    'coordinatorLimitCents': coordinatorLimitCents,
    'bankBalanceLastReconciledCents': bankBalanceLastReconciledCents,
    's26BalanceLastReconciledCents': s26BalanceLastReconciledCents,
    's30BalanceLastReconciledCents': s30BalanceLastReconciledCents,
    'lastReconciledMonth': lastReconciledMonth,
    'currentMonths': currentMonths,
    'archivedMonthKeys': archivedMonthKeys.toList(),
    'documents': documents.map((d) => d.toJson()).toList(),
    'monthlyLedgers': {
      for (final e in monthlyLedgers.entries) e.key: e.value.toJson(),
    },
    'audits': audits.map((a) => a.toJson()).toList(),
    'reminders': reminders.map((r) => r.toJson()).toList(),
    if (letterheadConfigJson != null)
      'letterheadConfigJson': letterheadConfigJson,
    if (letterheadProfilesJson.isNotEmpty)
      'letterheadProfilesJson': letterheadProfilesJson,
    if (customTemplatesJson.isNotEmpty)
      'customTemplatesJson': customTemplatesJson,
    if (templateOverridesJson.isNotEmpty)
      'templateOverridesJson': templateOverridesJson,
    if (s24ReceiptsJson.isNotEmpty) 's24ReceiptsJson': s24ReceiptsJson,
  };

  factory CongregationAccountsState.fromJson(Map<String, dynamic> json) {
    final monthsRaw = json['currentMonths'];
    final archivedRaw = json['archivedMonthKeys'];
    final docsRaw = json['documents'];
    final ledgersRaw = json['monthlyLedgers'];
    final auditsRaw = json['audits'];
    final remRaw = json['reminders'];
    final payersRaw = json['approvedPayers'];
    final lhRaw = json['letterheadConfigJson'];
    final lhProfilesRaw = json['letterheadProfilesJson'];
    final customTplRaw = json['customTemplatesJson'];
    final overrideTplRaw = json['templateOverridesJson'];
    final s24Raw = json['s24ReceiptsJson'];

    final parsedOverrides = <String, Map<String, dynamic>>{};
    if (overrideTplRaw is Map) {
      for (final e in overrideTplRaw.entries) {
        if (e.value is Map) {
          parsedOverrides[e.key.toString()] = Map<String, dynamic>.from(
            e.value as Map,
          );
        }
      }
    }

    final defaults = defaultCurrentMonths();
    final parsedMonths = monthsRaw is List
        ? monthsRaw.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : <String>[];
    final mergedMonths = <String>{...defaults, ...parsedMonths}.toList()
      ..sort((a, b) => b.compareTo(a));

    final parsedArchived = archivedRaw is List
        ? archivedRaw
              .map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .toSet()
        : <String>{};

    final parsedLedgers = <String, CongregationMonthlyLedger>{};
    if (ledgersRaw is Map) {
      for (final entry in ledgersRaw.entries) {
        if (entry.value is Map) {
          final l = CongregationMonthlyLedger.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
          if (l.monthKey.isNotEmpty) parsedLedgers[entry.key.toString()] = l;
        }
      }
    }

    return CongregationAccountsState(
      congregationName: json['congregationName']?.toString() ?? '',
      congregationNumber: json['congregationNumber']?.toString() ?? '',
      secretaryName: json['secretaryName']?.toString() ?? '',
      coordinatorName: json['coordinatorName']?.toString() ?? '',
      accountsServantName: json['accountsServantName']?.toString() ?? '',
      approvedPayers: payersRaw is List
          ? payersRaw
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .toList()
          : const [],
      expenses12mCents: (json['expenses12mCents'] as num?)?.toInt() ?? 0,
      expectedAdjustmentsCents:
          (json['expectedAdjustmentsCents'] as num?)?.toInt() ?? 0,
      approvedSaldoLimiteCents:
          (json['approvedSaldoLimiteCents'] as num?)?.toInt() ?? 0,
      manualSaldoLimiteOverrideCents:
          (json['manualSaldoLimiteOverrideCents'] as num?)?.toInt(),
      expectedLargeExpensesCents:
          (json['expectedLargeExpensesCents'] as num?)?.toInt() ?? 0,
      monthlyWorldWorkResolutionCents:
          (json['monthlyWorldWorkResolutionCents'] as num?)?.toInt() ?? 0,
      coordinatorLimitCents:
          (json['coordinatorLimitCents'] as num?)?.toInt() ?? 0,
      bankBalanceLastReconciledCents:
          (json['bankBalanceLastReconciledCents'] as num?)?.toInt() ?? 0,
      s26BalanceLastReconciledCents:
          (json['s26BalanceLastReconciledCents'] as num?)?.toInt() ?? 0,
      s30BalanceLastReconciledCents:
          (json['s30BalanceLastReconciledCents'] as num?)?.toInt() ?? 0,
      lastReconciledMonth: json['lastReconciledMonth']?.toString() ?? '',
      currentMonths: mergedMonths,
      archivedMonthKeys: parsedArchived,
      documents: docsRaw is List
          ? docsRaw
                .whereType<Map>()
                .map(
                  (e) => CongregationAccountDoc.fromJson(
                    Map<String, dynamic>.from(e),
                  ),
                )
                .where((d) => d.id.isNotEmpty)
                .toList()
          : const [],
      monthlyLedgers: parsedLedgers,
      audits: auditsRaw is List
          ? auditsRaw
                .whereType<Map>()
                .map(
                  (e) => CongregationQuarterAudit.fromJson(
                    Map<String, dynamic>.from(e),
                  ),
                )
                .where((a) => a.quarterKey.isNotEmpty)
                .toList()
          : const [],
      reminders: remRaw is List
          ? remRaw
                .whereType<Map>()
                .map(
                  (e) => CongregationAccountReminder.fromJson(
                    Map<String, dynamic>.from(e),
                  ),
                )
                .where((r) => r.id.isNotEmpty)
                .toList()
          : defaultReminders(),
      letterheadConfigJson: lhRaw is Map
          ? Map<String, dynamic>.from(lhRaw)
          : null,
      letterheadProfilesJson: lhProfilesRaw is List
          ? lhProfilesRaw
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
          : const [],
      customTemplatesJson: customTplRaw is List
          ? customTplRaw
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
          : const [],
      templateOverridesJson: parsedOverrides,
      s24ReceiptsJson: s24Raw is List
          ? s24Raw
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
          : const [],
    );
  }

  static CongregationAccountsState decodeSafe(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return CongregationAccountsState(
        currentMonths: defaultCurrentMonths(),
        reminders: defaultReminders(),
      );
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return CongregationAccountsState.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (_) {}
    return CongregationAccountsState(
      currentMonths: defaultCurrentMonths(),
      reminders: defaultReminders(),
    );
  }
}
