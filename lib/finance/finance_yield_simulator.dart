import 'dart:math' as math;

/// Simulador de rendimento diário em CDI (foco padrão: Cofrinho Mercado Pago 120% CDI),
/// seguindo a convenção brasileira B3/ANBIMA de 252 dias úteis/ano, regra de teto
/// Meli+ (120% do CDI até R$ 10.000,00 e 100% no excedente), IOF regressivo (<30 dias)
/// e tabela regressiva de Imposto de Renda na fonte.
class FinanceYieldSimulator {
  FinanceYieldSimulator._();

  /// CDI Over de referência (dez/2026: Selic Meta 13,75% a.a. -> CDI ~13,65% a.a.).
  static const double defaultAnnualCdiPercent = 13.65;

  /// Percentual promocional do Cofrinho Mercado Pago (Meli+): 120% do CDI.
  static const double mercadoPagoCdiPercent = 120.0;

  /// Teto do benefício de 120% CDI no Cofrinho Mercado Pago: R$ 10.000,00.
  static const int mercadoPagoTierCapCents = 1000000;

  /// Taxa padrão para o excedente acima de R$ 10.000,00 no Mercado Pago.
  static const double mercadoPagoExcessCdiPercent = 100.0;

  /// Tabela regressiva oficial de IOF sobre o rendimento nos primeiros 29 dias corridos.
  static const List<int> iofPercentByDay = [
    96,
    93,
    90,
    86,
    83,
    80,
    76,
    73,
    70,
    66,
    63,
    60,
    56,
    53,
    50,
    46,
    43,
    40,
    36,
    33,
    30,
    26,
    23,
    20,
    16,
    13,
    10,
    6,
    3,
  ];

  /// Fator diário do CDI pela convenção B3/ANBIMA de 252 dias úteis ao ano.
  static double dailyCdiFactor(double annualCdiPercent) {
    final annualRate = annualCdiPercent / 100.0;
    if (annualRate <= 0) return 0.0;
    return math.pow(1.0 + annualRate, 1.0 / 252.0) - 1.0;
  }

  /// Alíquota oficial de IOF para resgate após [calendarDays] dias corridos.
  static double iofRateForCalendarDays(int calendarDays) {
    if (calendarDays <= 0) return 0.96;
    if (calendarDays >= 30) return 0.0;
    return iofPercentByDay[calendarDays - 1] / 100.0;
  }

  /// Alíquota oficial regressiva de IR para renda fixa após [calendarDays] dias corridos.
  static double irRateForCalendarDays(int calendarDays) {
    if (calendarDays <= 180) return 0.225;
    if (calendarDays <= 360) return 0.20;
    if (calendarDays <= 720) return 0.175;
    return 0.15;
  }

  /// Calcula rendimento bruto de 1 dia útil dado um saldo atual em centavos.
  static double dailyGrossYieldCents({
    required double currentBalanceCents,
    required double annualCdiPercent,
    required double cdiMultiplierPercent,
    bool applyMercadoPagoTierCap = false,
  }) {
    if (currentBalanceCents <= 0 ||
        annualCdiPercent <= 0 ||
        cdiMultiplierPercent <= 0) {
      return 0.0;
    }
    final dailyBase = dailyCdiFactor(annualCdiPercent);
    final primaryMult = cdiMultiplierPercent / 100.0;
    if (!applyMercadoPagoTierCap ||
        currentBalanceCents <= mercadoPagoTierCapCents) {
      return currentBalanceCents * dailyBase * primaryMult;
    }
    const excessMult = mercadoPagoExcessCdiPercent / 100.0;
    final tier1Yield = mercadoPagoTierCapCents * dailyBase * primaryMult;
    final tier2Yield =
        (currentBalanceCents - mercadoPagoTierCapCents) *
        dailyBase *
        excessMult;
    return tier1Yield + tier2Yield;
  }

  /// Executa simulação dia-a-dia de rendimento composto considerando aportes mensais,
  /// regra de faixa do Mercado Pago (opcional) e retenção de IOF/IR na fonte.
  static FinanceYieldSimulationResult simulate({
    required int principalCents,
    int monthlyContributionCents = 0,
    double annualCdiPercent = defaultAnnualCdiPercent,
    double cdiMultiplierPercent = mercadoPagoCdiPercent,
    int calendarDays = 365,
    bool applyMercadoPagoTierCap = true,
    bool deductTaxes = true,
  }) {
    final safePrincipal = math.max(0, principalCents);
    final safeMonthly = math.max(0, monthlyContributionCents);
    final safeDays = calendarDays.clamp(1, 3650);

    var balance = safePrincipal.toDouble();
    var invested = safePrincipal;

    // Aproxima 252 dias úteis em 365 dias corridos (21 dias úteis a cada 30,4167 dias)
    var businessDaysElapsed = 0;
    for (var day = 1; day <= safeDays; day++) {
      // Aporte mensal no dia 31, 61, 91...
      if (safeMonthly > 0 && day > 1 && (day - 1) % 30 == 0) {
        balance += safeMonthly;
        invested += safeMonthly;
      }

      // 5 em cada 7 dias (~252 dias úteis/ano)
      final dayOfWeek = (day - 1) % 7; // 0..4 úteis, 5..6 fim de semana
      final isBusinessDay = dayOfWeek < 5;
      if (isBusinessDay) {
        businessDaysElapsed++;
        balance += dailyGrossYieldCents(
          currentBalanceCents: balance,
          annualCdiPercent: annualCdiPercent,
          cdiMultiplierPercent: cdiMultiplierPercent,
          applyMercadoPagoTierCap: applyMercadoPagoTierCap,
        );
      }
    }

    final grossBalanceCents = balance.round();
    final grossProfitCents = math.max(0, grossBalanceCents - invested);

    final iofRate = deductTaxes ? iofRateForCalendarDays(safeDays) : 0.0;
    final irRate = deductTaxes ? irRateForCalendarDays(safeDays) : 0.0;
    final iofCents = (grossProfitCents * iofRate).round();
    final taxableAfterIof = math.max(0, grossProfitCents - iofCents);
    final irCents = (taxableAfterIof * irRate).round();
    final netProfitCents = math.max(0, grossProfitCents - iofCents - irCents);
    final netBalanceCents = invested + netProfitCents;

    // Rendimento diário estimado hoje (para o saldo inicial)
    final oneBusinessDayGross = dailyGrossYieldCents(
      currentBalanceCents: safePrincipal.toDouble(),
      annualCdiPercent: annualCdiPercent,
      cdiMultiplierPercent: cdiMultiplierPercent,
      applyMercadoPagoTierCap: applyMercadoPagoTierCap,
    );
    final oneDayNetCents = deductTaxes
        ? (oneBusinessDayGross * (1.0 - irRateForCalendarDays(365))).round()
        : oneBusinessDayGross.round();

    // Equivalente mensal (21 dias úteis) sobre o saldo inicial
    var monthSim = safePrincipal.toDouble();
    for (var i = 0; i < 21; i++) {
      monthSim += dailyGrossYieldCents(
        currentBalanceCents: monthSim,
        annualCdiPercent: annualCdiPercent,
        cdiMultiplierPercent: cdiMultiplierPercent,
        applyMercadoPagoTierCap: applyMercadoPagoTierCap,
      );
    }
    final monthGross = math.max(0, monthSim.round() - safePrincipal);
    final monthNet = deductTaxes
        ? (monthGross * (1.0 - 0.225)).round()
        : monthGross;

    final effectiveAnnualGrossPct = safePrincipal > 0 && safeDays >= 30
        ? ((math.pow(
                    grossBalanceCents / math.max(1, invested),
                    365 / safeDays,
                  ) -
                  1) *
              100.0)
        : (math.pow(
                    1 +
                        dailyCdiFactor(annualCdiPercent) *
                            (cdiMultiplierPercent / 100.0),
                    252,
                  ) -
                  1) *
              100.0;

    return FinanceYieldSimulationResult(
      principalCents: safePrincipal,
      monthlyContributionCents: safeMonthly,
      totalInvestedCents: invested,
      calendarDays: safeDays,
      businessDays: businessDaysElapsed,
      annualCdiPercent: annualCdiPercent,
      cdiMultiplierPercent: cdiMultiplierPercent,
      applyMercadoPagoTierCap: applyMercadoPagoTierCap,
      deductTaxes: deductTaxes,
      dailyGrossYieldCents: oneBusinessDayGross.round(),
      dailyNetYieldAfterIofCents: oneDayNetCents,
      monthlyGrossYieldCents: monthGross,
      monthlyNetYieldCents: monthNet,
      grossProfitCents: grossProfitCents,
      iofCents: iofCents,
      irCents: irCents,
      iofRatePercent: iofRate * 100.0,
      irRatePercent: irRate * 100.0,
      netProfitCents: netProfitCents,
      grossFinalBalanceCents: grossBalanceCents,
      netFinalBalanceCents: netBalanceCents,
      effectiveAnnualGrossPercent: effectiveAnnualGrossPct,
    );
  }

  /// Gera marcos resumidos padrão (1 dia útil, 7d, 30d, 180d, 1 ano, 2 anos).
  static List<FinanceYieldSimulationResult> buildMilestones({
    required int principalCents,
    int monthlyContributionCents = 0,
    double annualCdiPercent = defaultAnnualCdiPercent,
    double cdiMultiplierPercent = mercadoPagoCdiPercent,
    bool applyMercadoPagoTierCap = true,
    bool deductTaxes = true,
  }) {
    const horizonDays = [1, 7, 30, 180, 365, 730];
    return [
      for (final d in horizonDays)
        simulate(
          principalCents: principalCents,
          monthlyContributionCents: monthlyContributionCents,
          annualCdiPercent: annualCdiPercent,
          cdiMultiplierPercent: cdiMultiplierPercent,
          calendarDays: d,
          applyMercadoPagoTierCap: applyMercadoPagoTierCap,
          deductTaxes: deductTaxes,
        ),
    ];
  }
}

class FinanceYieldSimulationResult {
  final int principalCents;
  final int monthlyContributionCents;
  final int totalInvestedCents;
  final int calendarDays;
  final int businessDays;
  final double annualCdiPercent;
  final double cdiMultiplierPercent;
  final bool applyMercadoPagoTierCap;
  final bool deductTaxes;

  final int dailyGrossYieldCents;
  final int dailyNetYieldAfterIofCents;
  final int monthlyGrossYieldCents;
  final int monthlyNetYieldCents;

  final int grossProfitCents;
  final int iofCents;
  final int irCents;
  final double iofRatePercent;
  final double irRatePercent;
  final int netProfitCents;
  final int grossFinalBalanceCents;
  final int netFinalBalanceCents;
  final double effectiveAnnualGrossPercent;

  const FinanceYieldSimulationResult({
    required this.principalCents,
    required this.monthlyContributionCents,
    required this.totalInvestedCents,
    required this.calendarDays,
    required this.businessDays,
    required this.annualCdiPercent,
    required this.cdiMultiplierPercent,
    required this.applyMercadoPagoTierCap,
    required this.deductTaxes,
    required this.dailyGrossYieldCents,
    required this.dailyNetYieldAfterIofCents,
    required this.monthlyGrossYieldCents,
    required this.monthlyNetYieldCents,
    required this.grossProfitCents,
    required this.iofCents,
    required this.irCents,
    required this.iofRatePercent,
    required this.irRatePercent,
    required this.netProfitCents,
    required this.grossFinalBalanceCents,
    required this.netFinalBalanceCents,
    required this.effectiveAnnualGrossPercent,
  });

  String get horizonLabel {
    if (calendarDays == 1) return '1 dia útil';
    if (calendarDays == 7) return '7 dias';
    if (calendarDays == 30) return '30 dias (sem IOF)';
    if (calendarDays == 180) return '6 meses';
    if (calendarDays == 365) return '1 ano';
    if (calendarDays == 730) return '2 anos';
    return '$calendarDays dias';
  }
}
