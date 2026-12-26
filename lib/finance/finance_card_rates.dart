import 'dart:math' as math;

enum CardPartialPaymentStrategy {
  /// Apenas abate o valor pago na fatura atual sem gerar juros (adiantamento).
  advanceOnly('Abater sem encargos (adiantamento)'),

  /// Financia o saldo restante no Crédito Rotativo (até próximo vencimento) com juros + IOF.
  revolving('Crédito Rotativo (próxima fatura)'),

  /// Parcela o saldo restante em prestações mensais fixas (Tabela Price + IOF).
  installmentPlan('Parcelar saldo restante');

  final String label;
  const CardPartialPaymentStrategy(this.label);
}

/// Parâmetros e simulador das taxas oficiais de cartão de crédito (referência
/// **Mercado Pago / Mercado Crédito SCFI S.A.** segundo estatísticas do Banco Central
/// e legislação brasileira de IOF/CDC/Lei 14.690/2023).
///
/// Todos os percentuais são editáveis pelo usuário na UI para refletir a taxa exata
/// exibida no aplicativo Mercado Pago ou na fatura do banco emissor.
class MercadoPagoCardRates {
  MercadoPagoCardRates._();

  /// Média publicada pelo Banco Central para Crédito Rotativo (Mercado Crédito SCFI S.A.).
  static const double defaultRevolvingMonthlyPct = 18.01;

  /// Média publicada pelo Banco Central para Parcelamento de Fatura (Mercado Crédito SCFI S.A.).
  static const double defaultInstallmentMonthlyPct = 15.45;

  /// Multa legal máxima por atraso (CDC Art. 52 §1º).
  static const double defaultLateFinePct = 2.0;

  /// Juros de mora máximos por atraso (1% ao mês pro rata die).
  static const double defaultLateMoraMonthlyPct = 1.0;

  /// IOF adicional fixo sobre operações de crédito PF no Brasil.
  static const double iofFixedPct = 0.38;

  /// IOF diário sobre operações de crédito PF no Brasil (limitado a 365 dias).
  static const double iofDailyPct = 0.0082;

  /// Teto legal de juros e encargos no rotativo/parcelamento (Lei 14.690/2023):
  /// o total de juros e encargos financeiros não pode ultrapassar 100% da dívida original.
  static const double legalMaxChargesMultipleOfPrincipal = 1.0;

  /// Simula os encargos do **Crédito Rotativo** sobre [principalCents] durante [days] dias.
  static CardFinancingSimulation simulateRevolving({
    required int principalCents,
    double monthlyRatePct = defaultRevolvingMonthlyPct,
    int days = 30,
    bool includeLateFees = false,
    int daysLate = 0,
    double lateFinePct = defaultLateFinePct,
    double lateMoraMonthlyPct = defaultLateMoraMonthlyPct,
  }) {
    final safePrincipal = math.max(0, principalCents);
    if (safePrincipal == 0) {
      return const CardFinancingSimulation(
        strategy: CardPartialPaymentStrategy.revolving,
        principalCents: 0,
        installments: 1,
        monthlyRatePct: 0,
        interestCents: 0,
        iofCents: 0,
        lateFeesCents: 0,
        totalChargesCents: 0,
        totalFinancedWithChargesCents: 0,
        installmentAmountCents: 0,
        effectiveCetMonthlyPct: 0,
        cappedByLaw: false,
      );
    }

    final safeDays = days.clamp(1, 365);
    final safeMonthlyPct = math.max(0.0, monthlyRatePct);
    final monthlyRate = safeMonthlyPct / 100.0;
    final proportionalInterest =
        safePrincipal * (math.pow(1.0 + monthlyRate, safeDays / 30.0) - 1.0);
    final iofRate = (iofFixedPct + iofDailyPct * safeDays) / 100.0;
    final rawIof = (safePrincipal * iofRate).round();

    var rawLate = 0;
    if (includeLateFees) {
      final fine = (safePrincipal * (math.max(0.0, lateFinePct) / 100.0))
          .round();
      final mora =
          (safePrincipal *
                  (math.max(0.0, lateMoraMonthlyPct) / 100.0) *
                  (daysLate.clamp(0, 365) / 30.0))
              .round();
      rawLate = fine + mora;
    }

    final rawInterest = proportionalInterest.round();
    final maxAllowedCharges =
        (safePrincipal * legalMaxChargesMultipleOfPrincipal).round();
    final rawTotalCharges = rawInterest + rawIof + rawLate;
    final capped = rawTotalCharges > maxAllowedCharges;
    final totalCharges = capped ? maxAllowedCharges : rawTotalCharges;
    final finalInterest = capped
        ? math.max(0, totalCharges - rawIof - rawLate)
        : rawInterest;
    final totalWithCharges = safePrincipal + totalCharges;
    final cetMonthlyPct =
        ((math.pow(totalWithCharges / safePrincipal, 30.0 / safeDays) - 1.0) *
        100.0);

    return CardFinancingSimulation(
      strategy: CardPartialPaymentStrategy.revolving,
      principalCents: safePrincipal,
      installments: 1,
      monthlyRatePct: safeMonthlyPct,
      interestCents: finalInterest,
      iofCents: rawIof,
      lateFeesCents: rawLate,
      totalChargesCents: totalCharges,
      totalFinancedWithChargesCents: totalWithCharges,
      installmentAmountCents: totalWithCharges,
      effectiveCetMonthlyPct: cetMonthlyPct,
      cappedByLaw: capped,
    );
  }

  /// Simula **Parcelamento de Fatura** via Tabela Price com IOF sobre o saldo financiado.
  static CardFinancingSimulation simulateInstallmentPlan({
    required int principalCents,
    required int installments,
    double monthlyRatePct = defaultInstallmentMonthlyPct,
  }) {
    final safePrincipal = math.max(0, principalCents);
    final n = installments.clamp(2, 24);
    if (safePrincipal == 0) {
      return CardFinancingSimulation(
        strategy: CardPartialPaymentStrategy.installmentPlan,
        principalCents: 0,
        installments: n,
        monthlyRatePct: 0,
        interestCents: 0,
        iofCents: 0,
        lateFeesCents: 0,
        totalChargesCents: 0,
        totalFinancedWithChargesCents: 0,
        installmentAmountCents: 0,
        effectiveCetMonthlyPct: 0,
        cappedByLaw: false,
      );
    }

    final safeMonthlyPct = math.max(0.0, monthlyRatePct);
    final i = safeMonthlyPct / 100.0;

    // IOF aproximado pelo prazo médio ponderado das parcelas
    final avgDays = (((n + 1) / 2.0) * 30.0).clamp(1.0, 365.0);
    final iofRate = (iofFixedPct + iofDailyPct * avgDays) / 100.0;
    final iofCents = (safePrincipal * iofRate).round();
    final financedBase = safePrincipal + iofCents;

    int perInstallment;
    if (i <= 0) {
      perInstallment = (financedBase / n).ceil();
    } else {
      final powFactor = math.pow(1.0 + i, n);
      final pmt = financedBase * (i * powFactor) / (powFactor - 1.0);
      perInstallment = pmt.round();
    }

    var totalWithCharges = perInstallment * n;
    final maxAllowedTotal = safePrincipal * 2; // Teto legal de 100% de encargos
    final capped = totalWithCharges > maxAllowedTotal;
    if (capped) {
      totalWithCharges = maxAllowedTotal;
      perInstallment = (totalWithCharges / n).round();
      totalWithCharges = perInstallment * n;
    }

    final totalCharges = math.max(0, totalWithCharges - safePrincipal);
    final interestCents = math.max(0, totalCharges - iofCents);
    final cetMonthlyPct = safeMonthlyPct + (iofRate * 100.0 / n);

    return CardFinancingSimulation(
      strategy: CardPartialPaymentStrategy.installmentPlan,
      principalCents: safePrincipal,
      installments: n,
      monthlyRatePct: safeMonthlyPct,
      interestCents: interestCents,
      iofCents: iofCents,
      lateFeesCents: 0,
      totalChargesCents: totalCharges,
      totalFinancedWithChargesCents: totalWithCharges,
      installmentAmountCents: perInstallment,
      effectiveCetMonthlyPct: cetMonthlyPct,
      cappedByLaw: capped,
    );
  }
}

class CardFinancingSimulation {
  final CardPartialPaymentStrategy strategy;
  final int principalCents;
  final int installments;
  final double monthlyRatePct;
  final int interestCents;
  final int iofCents;
  final int lateFeesCents;
  final int totalChargesCents;
  final int totalFinancedWithChargesCents;
  final int installmentAmountCents;
  final double effectiveCetMonthlyPct;
  final bool cappedByLaw;

  const CardFinancingSimulation({
    required this.strategy,
    required this.principalCents,
    required this.installments,
    required this.monthlyRatePct,
    required this.interestCents,
    required this.iofCents,
    required this.lateFeesCents,
    required this.totalChargesCents,
    required this.totalFinancedWithChargesCents,
    required this.installmentAmountCents,
    required this.effectiveCetMonthlyPct,
    required this.cappedByLaw,
  });
}

class FinanceCardPartialFinancingPlan {
  final CardPartialPaymentStrategy strategy;
  final double monthlyRatePct;
  final int installments;
  final int daysInCycle;
  final bool includeLateFees;
  final int daysLate;
  final bool carryOverToNextInvoice;

  const FinanceCardPartialFinancingPlan({
    required this.strategy,
    this.monthlyRatePct = MercadoPagoCardRates.defaultRevolvingMonthlyPct,
    this.installments = 1,
    this.daysInCycle = 30,
    this.includeLateFees = false,
    this.daysLate = 0,
    this.carryOverToNextInvoice = true,
  });
}
