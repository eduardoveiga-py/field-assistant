import 'package:uuid/uuid.dart';

/// Utilitário de formatação monetária BRL (`R$ 1.250,00`) sem dependência externa.
class FinanceFormatters {
  FinanceFormatters._();

  static String brl(int cents, {bool masked = false}) {
    if (masked) return 'R\$ ••••';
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
    return '${negative ? '-' : ''}R\$ $buf,$decPart';
  }

  static int parseCents(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll('R\$', '')
        .replaceAll(' ', '')
        .replaceAll('.', '')
        .replaceAll(',', '.');
    final val = double.tryParse(cleaned);
    if (val == null || val.isNaN || val.isInfinite) return 0;
    return (val * 100).round();
  }

  static String formatShortDate(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
  }
}

enum FinanceAccountType {
  checking('corrente', 'Conta Corrente'),
  savings('poupanca', 'Poupança'),
  wallet('carteira', 'Dinheiro / Carteira'),
  investment('investimento', 'Investimentos / CDB'),
  reserve('reserva', 'Reserva / Caixinha');

  final String id;
  final String label;
  const FinanceAccountType(this.id, this.label);

  static FinanceAccountType fromId(String? id) {
    for (final t in values) {
      if (t.id == id) return t;
    }
    return FinanceAccountType.checking;
  }
}

enum FinancePixKeyType {
  cpfCnpj('cpf_cnpj', 'CPF / CNPJ'),
  email('email', 'E-mail'),
  phone('telefone', 'Telefone'),
  random('aleatoria', 'Chave Aleatória'),
  copyPaste('copia_cola', 'PIX Copia e Cola');

  final String id;
  final String label;
  const FinancePixKeyType(this.id, this.label);

  static FinancePixKeyType fromId(String? id) {
    for (final t in values) {
      if (t.id == id) return t;
    }
    return FinancePixKeyType.cpfCnpj;
  }
}

class FinancePixKey {
  final String id;
  final FinancePixKeyType type;
  final String label;
  final String value;

  const FinancePixKey({
    required this.id,
    this.type = FinancePixKeyType.cpfCnpj,
    this.label = '',
    required this.value,
  });

  factory FinancePixKey.fromJson(Map<String, dynamic> json) => FinancePixKey(
    id: json['id']?.toString() ?? const Uuid().v4(),
    type: FinancePixKeyType.fromId(json['type']?.toString()),
    label: json['label']?.toString() ?? '',
    value: json['value']?.toString() ?? '',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.id,
    'label': label,
    'value': value,
  };
}

/// Conta bancária / carteira (NUNCA armazena senhas bancárias ou PINs do banco).
class FinanceAccount {
  final String id;
  final String name;
  final String institution;
  final FinanceAccountType type;
  final String holderName;
  final String agency;
  final String accountNumber;
  final int balanceCents;
  final String colorHex;
  final bool includeInTotal;
  final List<FinancePixKey> pixKeys;
  final String notes;

  const FinanceAccount({
    required this.id,
    required this.name,
    this.institution = '',
    this.type = FinanceAccountType.checking,
    this.holderName = '',
    this.agency = '',
    this.accountNumber = '',
    this.balanceCents = 0,
    this.colorHex = '#1D4ED8',
    this.includeInTotal = true,
    this.pixKeys = const [],
    this.notes = '',
  });

  factory FinanceAccount.fromJson(Map<String, dynamic> json) => FinanceAccount(
    id: json['id']?.toString() ?? const Uuid().v4(),
    name: json['name']?.toString() ?? 'Conta',
    institution: json['institution']?.toString() ?? '',
    type: FinanceAccountType.fromId(json['type']?.toString()),
    holderName: json['holderName']?.toString() ?? '',
    agency: json['agency']?.toString() ?? '',
    accountNumber: json['accountNumber']?.toString() ?? '',
    balanceCents: (json['balanceCents'] as num?)?.toInt() ?? 0,
    colorHex: json['colorHex']?.toString() ?? '#1D4ED8',
    includeInTotal: json['includeInTotal'] != false,
    pixKeys: ((json['pixKeys'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => FinancePixKey.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    notes: json['notes']?.toString() ?? '',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'institution': institution,
    'type': type.id,
    'holderName': holderName,
    'agency': agency,
    'accountNumber': accountNumber,
    'balanceCents': balanceCents,
    'colorHex': colorHex,
    'includeInTotal': includeInTotal,
    'pixKeys': pixKeys.map((p) => p.toJson()).toList(),
    'notes': notes,
  };

  FinanceAccount copyWith({
    String? id,
    String? name,
    String? institution,
    FinanceAccountType? type,
    String? holderName,
    String? agency,
    String? accountNumber,
    int? balanceCents,
    String? colorHex,
    bool? includeInTotal,
    List<FinancePixKey>? pixKeys,
    String? notes,
  }) => FinanceAccount(
    id: id ?? this.id,
    name: name ?? this.name,
    institution: institution ?? this.institution,
    type: type ?? this.type,
    holderName: holderName ?? this.holderName,
    agency: agency ?? this.agency,
    accountNumber: accountNumber ?? this.accountNumber,
    balanceCents: balanceCents ?? this.balanceCents,
    colorHex: colorHex ?? this.colorHex,
    includeInTotal: includeInTotal ?? this.includeInTotal,
    pixKeys: pixKeys ?? this.pixKeys,
    notes: notes ?? this.notes,
  );
}

/// Cartão de Crédito (apenas final, limite e ciclo — sem CVV/senha).
class FinanceCreditCard {
  final String id;
  final String name;
  final String issuer;
  final String last4Digits;
  final int limitCents;
  final int closingDay; // 1..31
  final int dueDay; // 1..31
  final String? linkedAccountId;
  final String colorHex;
  final String notes;

  const FinanceCreditCard({
    required this.id,
    required this.name,
    this.issuer = '',
    this.last4Digits = '',
    this.limitCents = 0,
    this.closingDay = 5,
    this.dueDay = 12,
    this.linkedAccountId,
    this.colorHex = '#7C3AED',
    this.notes = '',
  });

  factory FinanceCreditCard.fromJson(Map<String, dynamic> json) =>
      FinanceCreditCard(
        id: json['id']?.toString() ?? const Uuid().v4(),
        name: json['name']?.toString() ?? 'Cartão',
        issuer: json['issuer']?.toString() ?? '',
        last4Digits: json['last4Digits']?.toString() ?? '',
        limitCents: (json['limitCents'] as num?)?.toInt() ?? 0,
        closingDay: ((json['closingDay'] as num?)?.toInt() ?? 5).clamp(1, 31),
        dueDay: ((json['dueDay'] as num?)?.toInt() ?? 12).clamp(1, 31),
        linkedAccountId: json['linkedAccountId']?.toString(),
        colorHex: json['colorHex']?.toString() ?? '#7C3AED',
        notes: json['notes']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'issuer': issuer,
    'last4Digits': last4Digits,
    'limitCents': limitCents,
    'closingDay': closingDay,
    'dueDay': dueDay,
    if (linkedAccountId != null) 'linkedAccountId': linkedAccountId,
    'colorHex': colorHex,
    'notes': notes,
  };

  FinanceCreditCard copyWith({
    String? id,
    String? name,
    String? issuer,
    String? last4Digits,
    int? limitCents,
    int? closingDay,
    int? dueDay,
    String? linkedAccountId,
    String? colorHex,
    String? notes,
  }) => FinanceCreditCard(
    id: id ?? this.id,
    name: name ?? this.name,
    issuer: issuer ?? this.issuer,
    last4Digits: last4Digits ?? this.last4Digits,
    limitCents: limitCents ?? this.limitCents,
    closingDay: closingDay ?? this.closingDay,
    dueDay: dueDay ?? this.dueDay,
    linkedAccountId: linkedAccountId ?? this.linkedAccountId,
    colorHex: colorHex ?? this.colorHex,
    notes: notes ?? this.notes,
  );
}

/// Cofrinho / Meta de Economia vinculada ou não a uma conta bancária.
class FinancePiggyBank {
  final String id;
  final String name;
  final String? accountId;
  final int currentCents;
  final int targetCents;
  final int monthlyGoalCents;
  final String? targetDateIso;
  final String colorHex;
  final String notes;

  const FinancePiggyBank({
    required this.id,
    required this.name,
    this.accountId,
    this.currentCents = 0,
    this.targetCents = 0,
    this.monthlyGoalCents = 0,
    this.targetDateIso,
    this.colorHex = '#0D9488',
    this.notes = '',
  });

  double get progress =>
      targetCents <= 0 ? 0.0 : (currentCents / targetCents).clamp(0.0, 1.0);

  factory FinancePiggyBank.fromJson(Map<String, dynamic> json) =>
      FinancePiggyBank(
        id: json['id']?.toString() ?? const Uuid().v4(),
        name: json['name']?.toString() ?? 'Cofrinho',
        accountId: json['accountId']?.toString(),
        currentCents: (json['currentCents'] as num?)?.toInt() ?? 0,
        targetCents: (json['targetCents'] as num?)?.toInt() ?? 0,
        monthlyGoalCents: (json['monthlyGoalCents'] as num?)?.toInt() ?? 0,
        targetDateIso: json['targetDateIso']?.toString(),
        colorHex: json['colorHex']?.toString() ?? '#0D9488',
        notes: json['notes']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (accountId != null) 'accountId': accountId,
    'currentCents': currentCents,
    'targetCents': targetCents,
    'monthlyGoalCents': monthlyGoalCents,
    if (targetDateIso != null) 'targetDateIso': targetDateIso,
    'colorHex': colorHex,
    'notes': notes,
  };

  FinancePiggyBank copyWith({
    String? id,
    String? name,
    String? accountId,
    int? currentCents,
    int? targetCents,
    int? monthlyGoalCents,
    String? targetDateIso,
    String? colorHex,
    String? notes,
  }) => FinancePiggyBank(
    id: id ?? this.id,
    name: name ?? this.name,
    accountId: accountId ?? this.accountId,
    currentCents: currentCents ?? this.currentCents,
    targetCents: targetCents ?? this.targetCents,
    monthlyGoalCents: monthlyGoalCents ?? this.monthlyGoalCents,
    targetDateIso: targetDateIso ?? this.targetDateIso,
    colorHex: colorHex ?? this.colorHex,
    notes: notes ?? this.notes,
  );
}

enum FinanceTransactionType {
  income('income', 'Entrada'),
  expense('expense', 'Saída'),
  transfer('transfer', 'Transferência');

  final String id;
  final String label;
  const FinanceTransactionType(this.id, this.label);

  static FinanceTransactionType fromId(String? id) {
    for (final t in values) {
      if (t.id == id) return t;
    }
    return FinanceTransactionType.expense;
  }
}

enum FinanceTransactionStatus {
  paid('paid', 'Pago / Efetivado'),
  pending('pending', 'Futuro / Pendente');

  final String id;
  final String label;
  const FinanceTransactionStatus(this.id, this.label);

  static FinanceTransactionStatus fromId(String? id) {
    for (final s in values) {
      if (s.id == id) return s;
    }
    return FinanceTransactionStatus.paid;
  }
}

enum FinanceRecurrence {
  none('none', 'Única'),
  weekly('weekly', 'Semanal'),
  monthly('monthly', 'Mensal'),
  yearly('yearly', 'Anual');

  final String id;
  final String label;
  const FinanceRecurrence(this.id, this.label);

  static FinanceRecurrence fromId(String? id) {
    for (final r in values) {
      if (r.id == id) return r;
    }
    return FinanceRecurrence.none;
  }
}

class FinanceReceiptRef {
  final String id;
  final String fileName;
  final String mimeType; // 'image/jpeg', 'image/png', 'application/pdf'
  final int sizeBytes;
  final String? localPath;
  final String? inlineBase64;
  final String addedAtIso;

  const FinanceReceiptRef({
    required this.id,
    required this.fileName,
    required this.mimeType,
    this.sizeBytes = 0,
    this.localPath,
    this.inlineBase64,
    required this.addedAtIso,
  });

  bool get isPdf => mimeType.toLowerCase().contains('pdf');

  factory FinanceReceiptRef.fromJson(Map<String, dynamic> json) =>
      FinanceReceiptRef(
        id: json['id']?.toString() ?? const Uuid().v4(),
        fileName: json['fileName']?.toString() ?? 'comprovante',
        mimeType: json['mimeType']?.toString() ?? 'application/octet-stream',
        sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
        localPath: json['localPath']?.toString(),
        inlineBase64: json['inlineBase64']?.toString(),
        addedAtIso:
            json['addedAtIso']?.toString() ?? DateTime.now().toIso8601String(),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'fileName': fileName,
    'mimeType': mimeType,
    'sizeBytes': sizeBytes,
    if (localPath != null) 'localPath': localPath,
    if (inlineBase64 != null) 'inlineBase64': inlineBase64,
    'addedAtIso': addedAtIso,
  };
}

class FinanceTransaction {
  final String id;
  final FinanceTransactionType type;
  final int amountCents;
  final String description;
  final String category;
  final String counterparty; // Pagador ou recebedor
  final String? accountId;
  final String? destinationAccountId;
  final String? creditCardId;
  final String? piggyBankId;
  final String dateIso; // yyyy-MM-dd
  final FinanceTransactionStatus status;
  final FinanceRecurrence recurrence;
  final int? installmentIndex;
  final int? installmentTotal;
  final String? installmentGroupId;
  final List<String> tags;
  final String notes;
  final List<FinanceReceiptRef> receipts;

  const FinanceTransaction({
    required this.id,
    required this.type,
    required this.amountCents,
    required this.description,
    this.category = 'Outros',
    this.counterparty = '',
    this.accountId,
    this.destinationAccountId,
    this.creditCardId,
    this.piggyBankId,
    required this.dateIso,
    this.status = FinanceTransactionStatus.paid,
    this.recurrence = FinanceRecurrence.none,
    this.installmentIndex,
    this.installmentTotal,
    this.installmentGroupId,
    this.tags = const [],
    this.notes = '',
    this.receipts = const [],
  });

  DateTime? get parsedDate => DateTime.tryParse(dateIso);

  bool isOverdue(DateTime now) {
    if (status != FinanceTransactionStatus.pending) return false;
    final dt = parsedDate;
    if (dt == null) return false;
    final today = DateTime(now.year, now.month, now.day);
    return dt.isBefore(today);
  }

  String get displayDescription {
    if (installmentIndex != null && installmentTotal != null) {
      return '$description ($installmentIndex/$installmentTotal)';
    }
    return description;
  }

  factory FinanceTransaction.fromJson(Map<String, dynamic> json) =>
      FinanceTransaction(
        id: json['id']?.toString() ?? const Uuid().v4(),
        type: FinanceTransactionType.fromId(json['type']?.toString()),
        amountCents: (json['amountCents'] as num?)?.toInt() ?? 0,
        description: json['description']?.toString() ?? '',
        category: json['category']?.toString() ?? 'Outros',
        counterparty: json['counterparty']?.toString() ?? '',
        accountId: json['accountId']?.toString(),
        destinationAccountId: json['destinationAccountId']?.toString(),
        creditCardId: json['creditCardId']?.toString(),
        piggyBankId: json['piggyBankId']?.toString(),
        dateIso:
            json['dateIso']?.toString() ??
            DateTime.now().toIso8601String().split('T').first,
        status: FinanceTransactionStatus.fromId(json['status']?.toString()),
        recurrence: FinanceRecurrence.fromId(json['recurrence']?.toString()),
        installmentIndex: (json['installmentIndex'] as num?)?.toInt(),
        installmentTotal: (json['installmentTotal'] as num?)?.toInt(),
        installmentGroupId: json['installmentGroupId']?.toString(),
        tags: ((json['tags'] as List?) ?? const [])
            .map((e) => e.toString())
            .where((e) => e.trim().isNotEmpty)
            .toList(),
        notes: json['notes']?.toString() ?? '',
        receipts: ((json['receipts'] as List?) ?? const [])
            .whereType<Map>()
            .map(
              (e) => FinanceReceiptRef.fromJson(Map<String, dynamic>.from(e)),
            )
            .toList(),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.id,
    'amountCents': amountCents,
    'description': description,
    'category': category,
    'counterparty': counterparty,
    if (accountId != null) 'accountId': accountId,
    if (destinationAccountId != null)
      'destinationAccountId': destinationAccountId,
    if (creditCardId != null) 'creditCardId': creditCardId,
    if (piggyBankId != null) 'piggyBankId': piggyBankId,
    'dateIso': dateIso,
    'status': status.id,
    'recurrence': recurrence.id,
    if (installmentIndex != null) 'installmentIndex': installmentIndex,
    if (installmentTotal != null) 'installmentTotal': installmentTotal,
    if (installmentGroupId != null) 'installmentGroupId': installmentGroupId,
    'tags': tags,
    'notes': notes,
    'receipts': receipts.map((r) => r.toJson()).toList(),
  };

  FinanceTransaction copyWith({
    String? id,
    FinanceTransactionType? type,
    int? amountCents,
    String? description,
    String? category,
    String? counterparty,
    String? accountId,
    String? destinationAccountId,
    String? creditCardId,
    String? piggyBankId,
    String? dateIso,
    FinanceTransactionStatus? status,
    FinanceRecurrence? recurrence,
    int? installmentIndex,
    int? installmentTotal,
    String? installmentGroupId,
    List<String>? tags,
    String? notes,
    List<FinanceReceiptRef>? receipts,
  }) => FinanceTransaction(
    id: id ?? this.id,
    type: type ?? this.type,
    amountCents: amountCents ?? this.amountCents,
    description: description ?? this.description,
    category: category ?? this.category,
    counterparty: counterparty ?? this.counterparty,
    accountId: accountId ?? this.accountId,
    destinationAccountId: destinationAccountId ?? this.destinationAccountId,
    creditCardId: creditCardId ?? this.creditCardId,
    piggyBankId: piggyBankId ?? this.piggyBankId,
    dateIso: dateIso ?? this.dateIso,
    status: status ?? this.status,
    recurrence: recurrence ?? this.recurrence,
    installmentIndex: installmentIndex ?? this.installmentIndex,
    installmentTotal: installmentTotal ?? this.installmentTotal,
    installmentGroupId: installmentGroupId ?? this.installmentGroupId,
    tags: tags ?? this.tags,
    notes: notes ?? this.notes,
    receipts: receipts ?? this.receipts,
  );
}

class AccountAllocationSummary {
  final FinanceAccount account;
  final int piggyReservedCents;
  final int pendingOutflowsCents;
  final int freeCashCents;

  const AccountAllocationSummary({
    required this.account,
    required this.piggyReservedCents,
    required this.pendingOutflowsCents,
    required this.freeCashCents,
  });
}

class CreditCardStatementSummary {
  final FinanceCreditCard card;
  final int currentCycleCents;
  final int futureCyclesCents;
  final int availableLimitCents;
  final double utilizationPercent;
  final DateTime nextDueDate;
  final int daysUntilDue;

  const CreditCardStatementSummary({
    required this.card,
    required this.currentCycleCents,
    required this.futureCyclesCents,
    required this.availableLimitCents,
    required this.utilizationPercent,
    required this.nextDueDate,
    required this.daysUntilDue,
  });
}

class CashflowPoint {
  final DateTime date;
  final int projectedBalanceCents;
  final int inflowCents;
  final int outflowCents;

  const CashflowPoint({
    required this.date,
    required this.projectedBalanceCents,
    this.inflowCents = 0,
    this.outflowCents = 0,
  });
}

class CashflowForecastResult {
  final List<CashflowPoint> points;
  final int startingLiquidCents;
  final int endingProjectedCents;
  final int minProjectedCents;
  final DateTime? firstNegativeDate;

  const CashflowForecastResult({
    required this.points,
    required this.startingLiquidCents,
    required this.endingProjectedCents,
    required this.minProjectedCents,
    this.firstNegativeDate,
  });
}

class FinanceLedger {
  final List<FinanceAccount> accounts;
  final List<FinanceCreditCard> creditCards;
  final List<FinancePiggyBank> piggyBanks;
  final List<FinanceTransaction> transactions;
  final List<String> customCategories;
  final DateTime updatedAt;

  const FinanceLedger({
    this.accounts = const [],
    this.creditCards = const [],
    this.piggyBanks = const [],
    this.transactions = const [],
    this.customCategories = const [],
    required this.updatedAt,
  });

  static const List<String> defaultCategories = [
    'Salário / Renda',
    'Serviços / Extras',
    'Moradia / Energia / Água',
    'Mercado / Alimentação',
    'Transporte / Combustível',
    'Saúde / Farmácia',
    'Internet / Telefonia',
    'Doações / Congregação',
    'Educação / Livros',
    'Viagens / Assembleias',
    'Cartão de Crédito',
    'Lazer',
    'Outros',
  ];

  List<String> get allCategories =>
      {...defaultCategories, ...customCategories}.toList();

  factory FinanceLedger.empty() => FinanceLedger(updatedAt: DateTime.now());

  factory FinanceLedger.fromJson(Map<String, dynamic> json) => FinanceLedger(
    accounts: ((json['accounts'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => FinanceAccount.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    creditCards: ((json['creditCards'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => FinanceCreditCard.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    piggyBanks: ((json['piggyBanks'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => FinancePiggyBank.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    transactions: ((json['transactions'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => FinanceTransaction.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    customCategories: ((json['customCategories'] as List?) ?? const [])
        .map((e) => e.toString())
        .where((e) => e.trim().isNotEmpty)
        .toList(),
    updatedAt:
        DateTime.tryParse(json['updatedAt']?.toString() ?? '') ??
        DateTime.now(),
  );

  Map<String, dynamic> toJson() => {
    'accounts': accounts.map((a) => a.toJson()).toList(),
    'creditCards': creditCards.map((c) => c.toJson()).toList(),
    'piggyBanks': piggyBanks.map((p) => p.toJson()).toList(),
    'transactions': transactions.map((t) => t.toJson()).toList(),
    'customCategories': customCategories,
    'updatedAt': updatedAt.toIso8601String(),
  };

  FinanceLedger copyWith({
    List<FinanceAccount>? accounts,
    List<FinanceCreditCard>? creditCards,
    List<FinancePiggyBank>? piggyBanks,
    List<FinanceTransaction>? transactions,
    List<String>? customCategories,
    DateTime? updatedAt,
  }) => FinanceLedger(
    accounts: accounts ?? this.accounts,
    creditCards: creditCards ?? this.creditCards,
    piggyBanks: piggyBanks ?? this.piggyBanks,
    transactions: transactions ?? this.transactions,
    customCategories: customCategories ?? this.customCategories,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  int get totalConsolidatedBalanceCents => accounts
      .where((a) => a.includeInTotal)
      .fold<int>(0, (sum, a) => sum + a.balanceCents);

  int get totalPiggyBanksCents =>
      piggyBanks.fold<int>(0, (sum, p) => sum + p.currentCents);

  int pendingExpensesForMonth(int year, int month) {
    return transactions
        .where((t) {
          if (t.status != FinanceTransactionStatus.pending ||
              t.type != FinanceTransactionType.expense ||
              t.creditCardId != null) {
            return false;
          }
          final dt = t.parsedDate;
          return dt != null && dt.year == year && dt.month == month;
        })
        .fold<int>(0, (s, t) => s + t.amountCents);
  }

  int monthIncomePaid(int year, int month) {
    return transactions
        .where((t) {
          if (t.status != FinanceTransactionStatus.paid ||
              t.type != FinanceTransactionType.income) {
            return false;
          }
          final dt = t.parsedDate;
          return dt != null && dt.year == year && dt.month == month;
        })
        .fold<int>(0, (s, t) => s + t.amountCents);
  }

  int monthExpensePaid(int year, int month) {
    return transactions
        .where((t) {
          if (t.status != FinanceTransactionStatus.paid ||
              t.type != FinanceTransactionType.expense) {
            return false;
          }
          final dt = t.parsedDate;
          return dt != null && dt.year == year && dt.month == month;
        })
        .fold<int>(0, (s, t) => s + t.amountCents);
  }

  int freeAvailableCashCents(DateTime now) {
    final linkedPiggies = piggyBanks
        .where((p) => p.accountId != null && p.accountId!.isNotEmpty)
        .fold<int>(0, (s, p) => s + p.currentCents);
    return totalConsolidatedBalanceCents -
        linkedPiggies -
        pendingExpensesForMonth(now.year, now.month);
  }

  /// Divisão de valores por conta bancária (Cofrinhos + Contas Pendentes + Saldo Livre).
  AccountAllocationSummary accountAllocation(
    FinanceAccount account,
    DateTime now,
  ) {
    final piggy = piggyBanks
        .where((p) => p.accountId == account.id)
        .fold<int>(0, (s, p) => s + p.currentCents);
    final pendingOut = transactions
        .where((t) {
          if (t.accountId != account.id ||
              t.status != FinanceTransactionStatus.pending ||
              t.type != FinanceTransactionType.expense ||
              t.creditCardId != null) {
            return false;
          }
          final dt = t.parsedDate;
          return dt != null &&
              !dt.isAfter(DateTime(now.year, now.month + 1, 0));
        })
        .fold<int>(0, (s, t) => s + t.amountCents);

    return AccountAllocationSummary(
      account: account,
      piggyReservedCents: piggy,
      pendingOutflowsCents: pendingOut,
      freeCashCents: account.balanceCents - piggy - pendingOut,
    );
  }

  CreditCardStatementSummary cardStatement(
    FinanceCreditCard card,
    DateTime now,
  ) {
    final today = DateTime(now.year, now.month, now.day);
    var nextDue = DateTime(
      today.year,
      today.month,
      card.dueDay.clamp(1, DateTime(today.year, today.month + 1, 0).day),
    );
    if (!nextDue.isAfter(today) && nextDue != today) {
      final nm = DateTime(today.year, today.month + 1, 1);
      final maxD = DateTime(nm.year, nm.month + 1, 0).day;
      nextDue = DateTime(nm.year, nm.month, card.dueDay.clamp(1, maxD));
    }
    final closingBoundary = DateTime(
      nextDue.year,
      nextDue.month,
      card.closingDay.clamp(
        1,
        DateTime(nextDue.year, nextDue.month + 1, 0).day,
      ),
    );

    var currentCycle = 0;
    var futureCycles = 0;
    for (final t in transactions) {
      if (t.creditCardId != card.id ||
          t.type != FinanceTransactionType.expense ||
          t.status != FinanceTransactionStatus.pending) {
        continue;
      }
      final dt = t.parsedDate;
      if (dt == null) continue;
      if (!dt.isAfter(closingBoundary)) {
        currentCycle += t.amountCents;
      } else {
        futureCycles += t.amountCents;
      }
    }

    final totalOpen = currentCycle + futureCycles;
    final available = card.limitCents - totalOpen;
    final util = card.limitCents <= 0
        ? 0.0
        : ((totalOpen / card.limitCents) * 100).clamp(0.0, 999.0);

    return CreditCardStatementSummary(
      card: card,
      currentCycleCents: currentCycle,
      futureCyclesCents: futureCycles,
      availableLimitCents: available,
      utilizationPercent: util,
      nextDueDate: nextDue,
      daysUntilDue: nextDue.difference(today).inDays,
    );
  }

  /// Previsão de fluxo de caixa dia-a-dia para os próximos [days] dias (30, 60 ou 90),
  /// considerando saldo livre inicial, lançamentos futuros, faturas de cartão e recorrências.
  CashflowForecastResult buildCashflowForecast(
    DateTime startDate, {
    int days = 30,
  }) {
    final start = DateTime(startDate.year, startDate.month, startDate.day);
    final linkedPiggies = piggyBanks
        .where((p) => p.accountId != null && p.accountId!.isNotEmpty)
        .fold<int>(0, (s, p) => s + p.currentCents);
    var running = totalConsolidatedBalanceCents - linkedPiggies;
    final startingLiquid = running;

    final cardDueByDate = <String, int>{};
    for (final c in creditCards) {
      final summary = cardStatement(c, start);
      if (summary.currentCycleCents > 0) {
        final key =
            '${summary.nextDueDate.year}-${summary.nextDueDate.month.toString().padLeft(2, '0')}-${summary.nextDueDate.day.toString().padLeft(2, '0')}';
        cardDueByDate[key] =
            (cardDueByDate[key] ?? 0) + summary.currentCycleCents;
      }
    }

    final points = <CashflowPoint>[];
    var minProj = running;
    DateTime? firstNegative;

    for (var offset = 0; offset <= days; offset++) {
      final day = start.add(Duration(days: offset));
      final iso =
          '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

      var inflow = 0;
      var outflow = cardDueByDate[iso] ?? 0;

      for (final t in transactions) {
        if (t.creditCardId != null) continue;
        if (t.status == FinanceTransactionStatus.pending && t.dateIso == iso) {
          if (t.type == FinanceTransactionType.income) {
            inflow += t.amountCents;
          } else if (t.type == FinanceTransactionType.expense) {
            outflow += t.amountCents;
          }
        } else if (t.recurrence == FinanceRecurrence.monthly && offset > 0) {
          final origin = t.parsedDate;
          if (origin != null && origin.isBefore(day) && origin.day == day.day) {
            if (t.type == FinanceTransactionType.income) {
              inflow += t.amountCents;
            } else if (t.type == FinanceTransactionType.expense) {
              outflow += t.amountCents;
            }
          }
        }
      }

      running = running + inflow - outflow;
      if (running < minProj) minProj = running;
      if (running < 0 && firstNegative == null) firstNegative = day;

      points.add(
        CashflowPoint(
          date: day,
          projectedBalanceCents: running,
          inflowCents: inflow,
          outflowCents: outflow,
        ),
      );
    }

    return CashflowForecastResult(
      points: points,
      startingLiquidCents: startingLiquid,
      endingProjectedCents: running,
      minProjectedCents: minProj,
      firstNegativeDate: firstNegative,
    );
  }
}
