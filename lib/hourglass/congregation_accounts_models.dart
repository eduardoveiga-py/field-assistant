import 'dart:convert';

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
  final String title;
  final String description;
  final String sectionRef;
  final bool required;
  final bool onlyLastMonthOfQuarter;

  const AccountSlotSpec({
    required this.key,
    required this.folderName,
    required this.title,
    required this.description,
    required this.sectionRef,
    this.required = true,
    this.onlyLastMonthOfQuarter = false,
  });
}

/// Documento armazenado em uma pasta das contas da congregação.
class CongregationAccountDoc {
  final String id;
  final AccountFolderScope scope;

  /// `YYYY-MM` para Arquivo Corrente; `'permanent'` para Aprovações; `AS_XXXX/YYYY-MM` ou `AS_XXXX` para Arquivo 7 anos.
  final String periodKey;
  final String slotKey;
  final String fileName;
  final String mimeType;
  final int sizeBytes;
  final DateTime uploadedAt;
  final String notes;
  final bool signed;
  final bool hasBinary;

  const CongregationAccountDoc({
    required this.id,
    required this.scope,
    required this.periodKey,
    required this.slotKey,
    required this.fileName,
    required this.mimeType,
    required this.sizeBytes,
    required this.uploadedAt,
    this.notes = '',
    this.signed = false,
    this.hasBinary = true,
  });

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
    String? mimeType,
    int? sizeBytes,
    DateTime? uploadedAt,
    String? notes,
    bool? signed,
    bool? hasBinary,
  }) {
    return CongregationAccountDoc(
      id: id ?? this.id,
      scope: scope ?? this.scope,
      periodKey: periodKey ?? this.periodKey,
      slotKey: slotKey ?? this.slotKey,
      fileName: fileName ?? this.fileName,
      mimeType: mimeType ?? this.mimeType,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      uploadedAt: uploadedAt ?? this.uploadedAt,
      notes: notes ?? this.notes,
      signed: signed ?? this.signed,
      hasBinary: hasBinary ?? this.hasBinary,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'scope': scope.id,
    'periodKey': periodKey,
    'slotKey': slotKey,
    'fileName': fileName,
    'mimeType': mimeType,
    'sizeBytes': sizeBytes,
    'uploadedAt': uploadedAt.toUtc().toIso8601String(),
    'notes': notes,
    'signed': signed,
    'hasBinary': hasBinary,
  };

  factory CongregationAccountDoc.fromJson(Map<String, dynamic> json) {
    return CongregationAccountDoc(
      id: json['id']?.toString() ?? '',
      scope: AccountFolderScope.fromId(json['scope']?.toString()),
      periodKey: json['periodKey']?.toString() ?? '',
      slotKey: json['slotKey']?.toString() ?? '',
      fileName: json['fileName']?.toString() ?? 'documento',
      mimeType: json['mimeType']?.toString() ?? 'application/octet-stream',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      uploadedAt:
          DateTime.tryParse(json['uploadedAt']?.toString() ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      notes: json['notes']?.toString() ?? '',
      signed: json['signed'] == true,
      hasBinary: json['hasBinary'] != false,
    );
  }
}

/// Controle de auditoria trimestral (`S-25b`) com verificação de segregação (§ 53).
class CongregationQuarterAudit {
  final String quarterKey; // Ex.: '2026-09_2026-11'
  final String label; // Ex.: 'Set–Nov 2026'
  final String auditorName;
  final String previousAuditorName;
  final String secretaryName;
  final String accountsServantName;
  final DateTime? completedAt;
  final bool s24CopiesDestroyed; // § 55
  final bool announcedToCongregation; // § 54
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

  /// Avisos automáticos de segregação de funções conforme S-27b § 53.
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

/// Resultado de completude de uma pasta (mensal ou permanente).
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

/// Resultado da Calculadora Oficial de Saldo Limite (S-27b § 8).
class SaldoLimiteBand {
  final int expenses12mCents;
  final int expectedAdjustmentsCents;
  final int monthlyAverageCents; // [C] = (A + B) / 12
  final int min2xCents;
  final int max3xCents;

  const SaldoLimiteBand({
    required this.expenses12mCents,
    required this.expectedAdjustmentsCents,
    required this.monthlyAverageCents,
    required this.min2xCents,
    required this.max3xCents,
  });
}

/// Dados bancários oficiais (Apêndice D §§ 2–3 — S-27b-T Ba 2/26).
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

/// Referência de símbolos oficiais da Folha de Contas S-26 (§ 33.3).
class S26SymbolInfo {
  final String code;
  final String meaning;
  const S26SymbolInfo(this.code, this.meaning);
}

/// Estado completo do módulo Contas da Congregação (S-27b-T Ba 2/26).
class CongregationAccountsState {
  static const int cashDonationAlertThresholdCents = 3000000; // R$ 30.000,00

  /// 10 pastas oficiais mensais do Arquivo Corrente (§ 50).
  static const List<AccountSlotSpec> monthlySlots = [
    AccountSlotSpec(
      key: 's26',
      folderName: '01_S-26_Folha_de_Contas',
      title: 'Folha de Contas (S-26)',
      description: 'Folha de contas mensal conferida; Total de Donativos deve fechar em R\$ 0,00.',
      sectionRef: '§§ 32–37',
    ),
    AccountSlotSpec(
      key: 's24_donativos',
      folderName: '02_S-24_Recibos_Donativos',
      title: 'Recibos de Donativos (S-24)',
      description: 'Recibos em ordem cronológica (incluindo S-24 zerado se houver) seguidos dos comprovantes bancários.',
      sectionRef: '§ 12, § 50.2',
    ),
    AccountSlotSpec(
      key: 'donativos_eletronicos',
      folderName: '03_Donativos_Eletronicos',
      title: 'Donativos Eletrônicos',
      description:
          'Comprovantes de transferências/PIX/donate.jw.org (dispensa S-24).',
      sectionRef: '§ 15, § 50.3',
    ),
    AccountSlotSpec(
      key: 'despesas',
      folderName: '04_Despesas_Faturas_S-24',
      title: 'Despesas (Faturas, Recibos & Resoluções)',
      description: 'Faturas, extratos, comprovantes de pagamento, recibos S-24 de despesa e resoluções únicas.',
      sectionRef: '§§ 20–21, § 50.4',
    ),
    AccountSlotSpec(
      key: 'to62',
      folderName: '05_TO-62_Transferencias_Betel',
      title: 'TO-62 (Transferência p/ Betel)',
      description: 'Registro de transferência de fundos enviado até o dia 6 do mês seguinte.',
      sectionRef: '§§ 26–27, § 50.5',
    ),
    AccountSlotSpec(
      key: 'cartas_agradecimento',
      folderName: '06_Cartas_Agradecimento_Doadores',
      title: 'Cartas de Agradecimento (Doadores)',
      description: 'Cópias das cartas de agradecimento fornecidas aos doadores da congregação.',
      sectionRef: '§ 16, § 50.6',
      required: false,
    ),
    AccountSlotSpec(
      key: 'correspondencia_betel',
      folderName: '07_Correspondencia_Extrato_Betel',
      title: 'Correspondência / Extrato de Betel',
      description: 'Carta de agradecimento e extrato mensal emitido pelo Escritório (Betel).',
      sectionRef: '§§ 46–48, § 50.7',
    ),
    AccountSlotSpec(
      key: 's30',
      folderName: '08_S-30_Relatorio_Mensal',
      title: 'Relatório Mensal de Contas (S-30)',
      description:
          'Relatório mensal consolidado pronto para o anúncio à congregação.',
      sectionRef: '§§ 40–45, § 50.8',
    ),
    AccountSlotSpec(
      key: 'extratos_bancarios',
      folderName: '09_Extratos_Bancarios_Rubricados',
      title: 'Extratos Bancários (Rubricados)',
      description: 'Extratos mensais inspecionados e rubricados pelo Secretário antes da conciliação.',
      sectionRef: '§ 5, § 38, § 50.9',
    ),
    AccountSlotSpec(
      key: 's25b',
      folderName: '10_S-25b_Relatorio_Auditoria',
      title: 'Relatório de Auditoria (S-25b)',
      description:
          'Obrigatório no último mês de cada trimestre (Nov, Fev, Mai e Ago).',
      sectionRef: '§ 50.10, § 53',
      onlyLastMonthOfQuarter: true,
    ),
  ];

  /// 6 documentos oficiais da Pasta de Aprovações Permanentes (§ 51).
  static const List<AccountSlotSpec> permanentSlots = [
    AccountSlotSpec(
      key: 'lista_aprovados_pagamento',
      folderName: '01_Lista_Irmaos_Aprovados_Pagamentos',
      title: 'Lista de Irmãos Aprovados (Pagamentos)',
      description: 'Lista assinada com 2 a 5 irmãos aprovados para pagamentos. O Servo de Contas NÃO deve constar.',
      sectionRef: '§ 4, § 51.1',
    ),
    AccountSlotSpec(
      key: 'saldo_limite',
      folderName: '02_Saldo_Limite_Aprovado',
      title: 'Valor do Saldo Limite Aprovado',
      description: 'Documento assinado pela Comissão de Serviço definindo o saldo limite (2× a 3× média mensal).',
      sectionRef: '§ 8, § 51.2',
    ),
    AccountSlotSpec(
      key: 'resolucao_mensal',
      folderName: '03_Resolucao_Anual_Obra_Mundial',
      title: 'Resolução Anual — Obra Mundial',
      description: 'Texto oficial aprovado anualmente pela congregação (Apêndice F § 1).',
      sectionRef: '§§ 22–24, § 51.3',
    ),
    AccountSlotSpec(
      key: 'acordos_eletronicos',
      folderName: '04_Acordos_Debito_Transferencia',
      title: 'Acordos de Transferência / Débito Automático',
      description: 'Autorizações para terceiros realizarem débito automático, PIX automático ou transferência.',
      sectionRef: '§ 51.4, Ap. E § 5',
    ),
    AccountSlotSpec(
      key: 'aprovacao_depositos',
      folderName: '05_Aprovacao_Frequencia_Depositos',
      title: 'Aprovação de Frequência de Depósitos',
      description: 'Aprovação formal caso os depósitos ocorram com frequência menor que semanal (mín. 1/mês).',
      sectionRef: '§ 14, § 51.5',
      required: false,
    ),
    AccountSlotSpec(
      key: 'limite_coordenador_cfsr',
      folderName: '06_Limite_Coordenador_CFSR_Aprovacoes',
      title: 'Limite do Coordenador / Acordo CFSR',
      description: 'Limite para despesas não rotineiras, acordo CFSR e aprovação para lançar donativo em espécie como despesa.',
      sectionRef: '§ 20.3, Ap. C § 3, § 51.6',
      required: false,
    ),
  ];

  /// Símbolos oficiais da Folha de Contas S-26 (§ 33.3).
  static const List<S26SymbolInfo> s26Symbols = [
    S26SymbolInfo('O', 'Donativos para a obra mundial'),
    S26SymbolInfo('C', 'Donativos para as despesas da congregação'),
    S26SymbolInfo('CE', 'Donativos eletrônicos'),
    S26SymbolInfo('F', 'Fundos em Betel (ATCJ)'),
    S26SymbolInfo('J', 'Rendimentos / juros de aplicações'),
    S26SymbolInfo('D', 'Despesas gerais da congregação'),
    S26SymbolInfo('G', 'Gastos com assembleias / eventos'),
    S26SymbolInfo('GP', 'Grandes despesas previstas'),
  ];

  /// Dados bancários oficiais ATV & ATCJ (Apêndice D §§ 2–3 — S-27b-T Ba 2/26).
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
  final String accountsServantName;
  final List<String>
  approvedPayers; // 2 a 5 irmãos; não incluir servo de contas
  final int expenses12mCents;
  final int expectedAdjustmentsCents;
  final int approvedSaldoLimiteCents;
  final int expectedLargeExpensesCents;
  final int monthlyWorldWorkResolutionCents;
  final int coordinatorLimitCents;
  final int bankBalanceLastReconciledCents;
  final int s26BalanceLastReconciledCents;
  final int s30BalanceLastReconciledCents;
  final String lastReconciledMonth;
  final List<String> currentMonths; // YYYY-MM (ordem desc)
  final List<CongregationAccountDoc> documents;
  final List<CongregationQuarterAudit> audits;
  final List<CongregationAccountReminder> reminders;

  const CongregationAccountsState({
    this.congregationName = '',
    this.congregationNumber = '',
    this.secretaryName = '',
    this.accountsServantName = '',
    this.approvedPayers = const [],
    this.expenses12mCents = 0,
    this.expectedAdjustmentsCents = 0,
    this.approvedSaldoLimiteCents = 0,
    this.expectedLargeExpensesCents = 0,
    this.monthlyWorldWorkResolutionCents = 0,
    this.coordinatorLimitCents = 0,
    this.bankBalanceLastReconciledCents = 0,
    this.s26BalanceLastReconciledCents = 0,
    this.s30BalanceLastReconciledCents = 0,
    this.lastReconciledMonth = '',
    this.currentMonths = const [],
    this.documents = const [],
    this.audits = const [],
    this.reminders = const [],
  });

  /// Retorna os 4 meses padrão do Arquivo Corrente (mês atual + 3 meses anteriores).
  static List<String> defaultCurrentMonths([DateTime? now]) {
    final base = now ?? DateTime.now();
    final out = <String>[];
    for (int i = 0; i < 4; i++) {
      final d = DateTime(base.year, base.month - i, 1);
      out.add('${d.year}-${d.month.toString().padLeft(2, '0')}');
    }
    return out;
  }

  /// Último mês do trimestre de auditoria oficial: Fev (02), Mai (05), Ago (08), Nov (11).
  static bool isQuarterEndMonth(String monthKey) {
    final parts = monthKey.split('-');
    if (parts.length != 2) return false;
    final m = int.tryParse(parts[1]) ?? 0;
    return m == 2 || m == 5 || m == 8 || m == 11;
  }

  /// Calcula o Ano de Serviço oficial (Set–Ago) para um `YYYY-MM`.
  /// Ex.: `2026-09` → `'AS 2027'`, `2026-08` → `'AS 2026'`.
  static String serviceYearForMonth(String monthKey) {
    final parts = monthKey.split('-');
    if (parts.length != 2) return 'AS ${DateTime.now().year}';
    final y = int.tryParse(parts[0]) ?? DateTime.now().year;
    final m = int.tryParse(parts[1]) ?? 1;
    final sy = m >= 9 ? y + 1 : y;
    return 'AS $sy';
  }

  /// Rótulo legível em português (`Dez/2026`).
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

  /// Retorna a chave e o rótulo do trimestre de auditoria (`Set–Nov`, `Dez–Fev`, `Mar–Mai`, `Jun–Ago`).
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
  static SaldoLimiteBand computeSaldoLimiteBand({
    required int expenses12mCents,
    int expectedAdjustmentsCents = 0,
  }) {
    final total = (expenses12mCents + expectedAdjustmentsCents).clamp(
      0,
      1 << 60,
    );
    final avg = (total / 12.0).round();
    return SaldoLimiteBand(
      expenses12mCents: expenses12mCents,
      expectedAdjustmentsCents: expectedAdjustmentsCents,
      monthlyAverageCents: avg,
      min2xCents: avg * 2,
      max3xCents: avg * 3,
    );
  }

  /// Formata centavos em BRL (`R$ 1.234,56`).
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

  /// Texto EXATO da Resolução Anual para a Obra Mundial (Apêndice F § 1 — S-27b-T Ba 2/26).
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

  /// Modelo do Anúncio Mensal das Contas (S-27b § 45).
  static String buildMonthlyAnnouncementText({
    required String monthKey,
    required int totalReceiptsCents,
    required int totalExpensesCents,
    required int worldWorkCents,
    required int endingBalanceCents,
  }) {
    final lbl = monthLabel(monthKey);
    return 'Relatório Mensal de Contas — $lbl (S-27b § 45)\n'
        '• Total de recebimentos: ${formatBrl(totalReceiptsCents)}\n'
        '• Total de despesas: ${formatBrl(totalExpensesCents)}\n'
        '• Donativo para a obra mundial: ${formatBrl(worldWorkCents)}\n'
        '• Saldo atual das contas: ${formatBrl(endingBalanceCents)}\n\n'
        'Agradecemos a todos os irmãos pelos seus donativos voluntários em apoio '
        'aos interesses do Reino.';
  }

  /// Texto EXATO do Anúncio de Auditoria (S-27b § 54).
  static String buildAuditAnnouncementText({required String periodLabel}) {
    final period = periodLabel.trim().isEmpty
        ? '[período]'
        : periodLabel.trim();
    return 'Gostaríamos de informar que a auditoria das contas da congregação '
        'do período de $period foi feita.';
  }

  /// Verifica se o Servo de Contas está indevidamente listado nos aprovados para pagamento (§§ 4, 20, 29).
  List<String> get governanceWarnings {
    final warnings = <String>[];
    final srv = accountsServantName.trim().toLowerCase();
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
        'O Servo de Contas ($accountsServantName) NÃO pode constar na lista de aprovados para pagamento (§§ 4, 20, 29).',
      );
    }
    if (s26BalanceLastReconciledCents != bankBalanceLastReconciledCents ||
        s30BalanceLastReconciledCents != s26BalanceLastReconciledCents) {
      warnings.add(
        'Conferência pendente: Extrato (${formatBrl(bankBalanceLastReconciledCents)}), '
        'S-26 (${formatBrl(s26BalanceLastReconciledCents)}) e '
        'S-30 (${formatBrl(s30BalanceLastReconciledCents)}) estão divergentes (§§ 38, 44).',
      );
    }
    return warnings;
  }

  /// Documentos efetivos de um mês no Arquivo Corrente.
  List<CongregationAccountDoc> docsForMonth(String monthKey) => documents
      .where(
        (d) =>
            d.scope == AccountFolderScope.currentMonth &&
            d.periodKey == monthKey,
      )
      .toList();

  /// Documentos da Pasta de Aprovações Permanentes.
  List<CongregationAccountDoc> docsForPermanent() =>
      documents.where((d) => d.scope == AccountFolderScope.permanent).toList();

  /// Documentos do Arquivo de 7 anos.
  List<CongregationAccountDoc> docsForArchive() =>
      documents.where((d) => d.scope == AccountFolderScope.archive7y).toList();

  /// Anos de serviço presentes no Arquivo de 7 anos.
  List<String> get archivedServiceYears {
    final years = <String>{};
    for (final d in docsForArchive()) {
      final top = d.periodKey.split('/').first.trim();
      if (top.isNotEmpty) years.add(top);
    }
    final sorted = years.toList()..sort((a, b) => b.compareTo(a));
    return sorted;
  }

  /// Avalia completude de um mês do Arquivo Corrente (9 ou 10 obrigatórios conforme trimestre).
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

  /// Avalia completude da Pasta de Aprovações Permanentes (§ 51).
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

  /// Lista de lembretes sugeridos para manter as contas em dia.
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
        title:
            'Realizar auditoria trimestral S-25b e destruir cópias S-24 após',
        sectionRef: '§§ 53–55',
        dueLabel: 'Nov, Fev, Mai, Ago',
      ),
    ];
  }

  /// Gera texto consolidado `00_RELATORIO_COMPLETUDE.txt` para o ZIP da verificação/viajante.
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
    if (secretaryName.trim().isNotEmpty) {
      buf.writeln('Secretário: $secretaryName');
    }
    if (accountsServantName.trim().isNotEmpty) {
      buf.writeln('Servo de Contas: $accountsServantName');
    }
    if (approvedPayers.isNotEmpty) {
      buf.writeln('Aprovados p/ pagamento: ${approvedPayers.join(', ')}');
    }
    buf.writeln();

    // Avisos de governança
    final govWarnings = governanceWarnings;
    if (govWarnings.isNotEmpty) {
      buf.writeln('⚠ ALERTAS DE GOVERNANÇA E CONCILIAÇÃO:');
      for (final w in govWarnings) {
        buf.writeln('  - $w');
      }
      buf.writeln();
    }

    // Saldo Limite
    final band = computeSaldoLimiteBand(
      expenses12mCents: expenses12mCents,
      expectedAdjustmentsCents: expectedAdjustmentsCents,
    );
    buf.writeln('RESUMO DO SALDO LIMITE (§ 8):');
    buf.writeln('  Média mensal [C]: ${formatBrl(band.monthlyAverageCents)}');
    buf.writeln(
      '  Faixa oficial (2x a 3x): ${formatBrl(band.min2xCents)} a ${formatBrl(band.max3xCents)}',
    );
    buf.writeln(
      '  Saldo limite aprovado: ${formatBrl(approvedSaldoLimiteCents)}',
    );
    buf.writeln(
      '  Grandes despesas previstas (§ 10): ${formatBrl(expectedLargeExpensesCents)}',
    );
    buf.writeln();

    // Aprovações Permanentes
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

    // Meses do Arquivo Corrente
    buf.writeln('PASTA 01 — ARQUIVO CORRENTE (§ 50):');
    for (final mk in monthsIncluded) {
      final comp = evaluateMonthCompleteness(mk);
      buf.writeln(
        '  • ${comp.label} ($mk): ${comp.filledRequired}/${comp.totalRequired} obrigatórios'
        '${comp.optionalFilled > 0 ? ' + ${comp.optionalFilled} opcionais' : ''}',
      );
      if (comp.missingRequiredSlots.isEmpty) {
        buf.writeln('      [OK] Nada falta!');
      } else {
        for (final m in comp.missingRequiredSlots) {
          buf.writeln('      [FALTA] ${m.title} (${m.sectionRef})');
        }
      }
    }
    buf.writeln();

    // Auditorias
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
    String? accountsServantName,
    List<String>? approvedPayers,
    int? expenses12mCents,
    int? expectedAdjustmentsCents,
    int? approvedSaldoLimiteCents,
    int? expectedLargeExpensesCents,
    int? monthlyWorldWorkResolutionCents,
    int? coordinatorLimitCents,
    int? bankBalanceLastReconciledCents,
    int? s26BalanceLastReconciledCents,
    int? s30BalanceLastReconciledCents,
    String? lastReconciledMonth,
    List<String>? currentMonths,
    List<CongregationAccountDoc>? documents,
    List<CongregationQuarterAudit>? audits,
    List<CongregationAccountReminder>? reminders,
  }) {
    return CongregationAccountsState(
      congregationName: congregationName ?? this.congregationName,
      congregationNumber: congregationNumber ?? this.congregationNumber,
      secretaryName: secretaryName ?? this.secretaryName,
      accountsServantName: accountsServantName ?? this.accountsServantName,
      approvedPayers: approvedPayers ?? this.approvedPayers,
      expenses12mCents: expenses12mCents ?? this.expenses12mCents,
      expectedAdjustmentsCents:
          expectedAdjustmentsCents ?? this.expectedAdjustmentsCents,
      approvedSaldoLimiteCents:
          approvedSaldoLimiteCents ?? this.approvedSaldoLimiteCents,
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
      documents: documents ?? this.documents,
      audits: audits ?? this.audits,
      reminders: reminders ?? this.reminders,
    );
  }

  Map<String, dynamic> toJson() => {
    'congregationName': congregationName,
    'congregationNumber': congregationNumber,
    'secretaryName': secretaryName,
    'accountsServantName': accountsServantName,
    'approvedPayers': approvedPayers,
    'expenses12mCents': expenses12mCents,
    'expectedAdjustmentsCents': expectedAdjustmentsCents,
    'approvedSaldoLimiteCents': approvedSaldoLimiteCents,
    'expectedLargeExpensesCents': expectedLargeExpensesCents,
    'monthlyWorldWorkResolutionCents': monthlyWorldWorkResolutionCents,
    'coordinatorLimitCents': coordinatorLimitCents,
    'bankBalanceLastReconciledCents': bankBalanceLastReconciledCents,
    's26BalanceLastReconciledCents': s26BalanceLastReconciledCents,
    's30BalanceLastReconciledCents': s30BalanceLastReconciledCents,
    'lastReconciledMonth': lastReconciledMonth,
    'currentMonths': currentMonths,
    'documents': documents.map((d) => d.toJson()).toList(),
    'audits': audits.map((a) => a.toJson()).toList(),
    'reminders': reminders.map((r) => r.toJson()).toList(),
  };

  factory CongregationAccountsState.fromJson(Map<String, dynamic> json) {
    final monthsRaw = json['currentMonths'];
    final docsRaw = json['documents'];
    final auditsRaw = json['audits'];
    final remRaw = json['reminders'];
    final payersRaw = json['approvedPayers'];
    final parsedMonths = monthsRaw is List
        ? monthsRaw.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : <String>[];
    return CongregationAccountsState(
      congregationName: json['congregationName']?.toString() ?? '',
      congregationNumber: json['congregationNumber']?.toString() ?? '',
      secretaryName: json['secretaryName']?.toString() ?? '',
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
      currentMonths: parsedMonths.isEmpty
          ? defaultCurrentMonths()
          : parsedMonths,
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
