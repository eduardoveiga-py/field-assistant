import 'package:uuid/uuid.dart';

import 'finance_category_catalog.dart';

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
    var s = raw.trim();
    if (s.isEmpty) return 0;
    final negative = s.startsWith('-');
    s = s.replaceAll(RegExp(r'[^0-9.,]'), '');
    if (s.isEmpty) return 0;

    final lastComma = s.lastIndexOf(',');
    final lastDot = s.lastIndexOf('.');
    String intPart;
    var decPart = '';

    if (lastComma >= 0 && lastDot >= 0) {
      final sepIdx = lastComma > lastDot ? lastComma : lastDot;
      final after = s.substring(sepIdx + 1).replaceAll(RegExp(r'[^0-9]'), '');
      if (after.length <= 2) {
        intPart = s.substring(0, sepIdx).replaceAll(RegExp(r'[^0-9]'), '');
        decPart = after;
      } else {
        intPart = s.replaceAll(RegExp(r'[^0-9]'), '');
      }
    } else if (lastComma >= 0) {
      final after = s
          .substring(lastComma + 1)
          .replaceAll(RegExp(r'[^0-9]'), '');
      if (after.length <= 2) {
        intPart = s.substring(0, lastComma).replaceAll(RegExp(r'[^0-9]'), '');
        decPart = after;
      } else {
        intPart = s.replaceAll(RegExp(r'[^0-9]'), '');
      }
    } else if (lastDot >= 0) {
      final dotCount = '.'.allMatches(s).length;
      final after = s.substring(lastDot + 1).replaceAll(RegExp(r'[^0-9]'), '');
      // Trata "166.80" / "166.8" como decimal e "1.250" / "1.250.000" como milhar BR.
      if (dotCount == 1 && after.length <= 2) {
        intPart = s.substring(0, lastDot).replaceAll(RegExp(r'[^0-9]'), '');
        decPart = after;
      } else {
        intPart = s.replaceAll(RegExp(r'[^0-9]'), '');
      }
    } else {
      intPart = s;
    }

    final whole = intPart.isEmpty ? 0 : (int.tryParse(intPart) ?? 0);
    final paddedDec = decPart.padRight(2, '0').substring(0, 2);
    final frac = int.tryParse(paddedDec) ?? 0;
    final total = whole * 100 + frac;
    return negative ? -total : total;
  }

  static String formatShortDate(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
  }

  static const List<String> ptMonthsFull = [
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

  static const List<String> ptMonthsShort = [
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

  static String monthYearLabel(int year, int month) =>
      '${ptMonthsFull[(month - 1).clamp(0, 11)]} $year';

  static String monthYearShort(int year, int month) =>
      '${ptMonthsShort[(month - 1).clamp(0, 11)]}/${year.toString().substring(2)}';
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
  final String? brandId;
  final String? iconKey;
  final String? coverPresetId;
  final String? imageBase64;
  final double? cdiPercent;
  final bool useMercadoPagoTierCap;
  final String? updatedAtIso;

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
    this.brandId,
    this.iconKey,
    this.coverPresetId,
    this.imageBase64,
    this.cdiPercent,
    this.useMercadoPagoTierCap = false,
    this.updatedAtIso,
  });

  FinanceBrandMeta? get detectedBrand {
    if (brandId != null && brandId!.isNotEmpty) {
      for (final b in FinanceCategoryCatalog.knownBrands) {
        if (b.id == brandId) return b;
      }
    }
    return FinanceCategoryCatalog.detectBrand('$institution $name');
  }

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
    brandId: json['brandId']?.toString(),
    iconKey: json['iconKey']?.toString(),
    coverPresetId: json['coverPresetId']?.toString(),
    imageBase64: json['imageBase64']?.toString(),
    cdiPercent: (json['cdiPercent'] as num?)?.toDouble(),
    useMercadoPagoTierCap: json['useMercadoPagoTierCap'] == true,
    updatedAtIso: json['updatedAtIso']?.toString(),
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
    if (brandId != null) 'brandId': brandId,
    if (iconKey != null) 'iconKey': iconKey,
    if (coverPresetId != null) 'coverPresetId': coverPresetId,
    if (imageBase64 != null) 'imageBase64': imageBase64,
    if (cdiPercent != null) 'cdiPercent': cdiPercent,
    if (useMercadoPagoTierCap) 'useMercadoPagoTierCap': useMercadoPagoTierCap,
    if (updatedAtIso != null && updatedAtIso!.isNotEmpty)
      'updatedAtIso': updatedAtIso,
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
    String? brandId,
    String? iconKey,
    String? coverPresetId,
    String? imageBase64,
    bool clearImageBase64 = false,
    double? cdiPercent,
    bool clearCdiPercent = false,
    bool? useMercadoPagoTierCap,
    String? updatedAtIso,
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
    brandId: brandId ?? this.brandId,
    iconKey: iconKey ?? this.iconKey,
    coverPresetId: coverPresetId ?? this.coverPresetId,
    imageBase64: clearImageBase64 ? null : (imageBase64 ?? this.imageBase64),
    cdiPercent: clearCdiPercent ? null : (cdiPercent ?? this.cdiPercent),
    useMercadoPagoTierCap: useMercadoPagoTierCap ?? this.useMercadoPagoTierCap,
    updatedAtIso: updatedAtIso ?? this.updatedAtIso,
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
  final bool autoPayFromLinkedAccount;
  final String colorHex;
  final String notes;
  final String? updatedAtIso;

  const FinanceCreditCard({
    required this.id,
    required this.name,
    this.issuer = '',
    this.last4Digits = '',
    this.limitCents = 0,
    this.closingDay = 5,
    this.dueDay = 12,
    this.linkedAccountId,
    this.autoPayFromLinkedAccount = false,
    this.colorHex = '#7C3AED',
    this.notes = '',
    this.updatedAtIso,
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
        autoPayFromLinkedAccount: json['autoPayFromLinkedAccount'] == true,
        colorHex: json['colorHex']?.toString() ?? '#7C3AED',
        notes: json['notes']?.toString() ?? '',
        updatedAtIso: json['updatedAtIso']?.toString(),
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
    'autoPayFromLinkedAccount': autoPayFromLinkedAccount,
    'colorHex': colorHex,
    'notes': notes,
    if (updatedAtIso != null && updatedAtIso!.isNotEmpty)
      'updatedAtIso': updatedAtIso,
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
    bool clearLinkedAccountId = false,
    bool? autoPayFromLinkedAccount,
    String? colorHex,
    String? notes,
    String? updatedAtIso,
  }) => FinanceCreditCard(
    id: id ?? this.id,
    name: name ?? this.name,
    issuer: issuer ?? this.issuer,
    last4Digits: last4Digits ?? this.last4Digits,
    limitCents: limitCents ?? this.limitCents,
    closingDay: closingDay ?? this.closingDay,
    dueDay: dueDay ?? this.dueDay,
    linkedAccountId: clearLinkedAccountId
        ? null
        : (linkedAccountId ?? this.linkedAccountId),
    autoPayFromLinkedAccount:
        autoPayFromLinkedAccount ?? this.autoPayFromLinkedAccount,
    colorHex: colorHex ?? this.colorHex,
    notes: notes ?? this.notes,
    updatedAtIso: updatedAtIso ?? this.updatedAtIso,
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
  final String? iconKey;
  final String? coverPresetId;
  final String? imageBase64;
  final double? cdiPercent;
  final bool useMercadoPagoTierCap;
  final String? updatedAtIso;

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
    this.iconKey,
    this.coverPresetId,
    this.imageBase64,
    this.cdiPercent,
    this.useMercadoPagoTierCap = false,
    this.updatedAtIso,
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
        iconKey: json['iconKey']?.toString(),
        coverPresetId: json['coverPresetId']?.toString(),
        imageBase64: json['imageBase64']?.toString(),
        cdiPercent: (json['cdiPercent'] as num?)?.toDouble(),
        useMercadoPagoTierCap: json['useMercadoPagoTierCap'] == true,
        updatedAtIso: json['updatedAtIso']?.toString(),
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
    if (iconKey != null) 'iconKey': iconKey,
    if (coverPresetId != null) 'coverPresetId': coverPresetId,
    if (imageBase64 != null) 'imageBase64': imageBase64,
    if (cdiPercent != null) 'cdiPercent': cdiPercent,
    if (useMercadoPagoTierCap) 'useMercadoPagoTierCap': useMercadoPagoTierCap,
    if (updatedAtIso != null && updatedAtIso!.isNotEmpty)
      'updatedAtIso': updatedAtIso,
  };

  FinancePiggyBank copyWith({
    String? id,
    String? name,
    String? accountId,
    bool clearAccountId = false,
    int? currentCents,
    int? targetCents,
    int? monthlyGoalCents,
    String? targetDateIso,
    String? colorHex,
    String? notes,
    String? iconKey,
    String? coverPresetId,
    String? imageBase64,
    bool clearImageBase64 = false,
    double? cdiPercent,
    bool clearCdiPercent = false,
    bool? useMercadoPagoTierCap,
    String? updatedAtIso,
  }) => FinancePiggyBank(
    id: id ?? this.id,
    name: name ?? this.name,
    accountId: clearAccountId ? null : (accountId ?? this.accountId),
    currentCents: currentCents ?? this.currentCents,
    targetCents: targetCents ?? this.targetCents,
    monthlyGoalCents: monthlyGoalCents ?? this.monthlyGoalCents,
    targetDateIso: targetDateIso ?? this.targetDateIso,
    colorHex: colorHex ?? this.colorHex,
    notes: notes ?? this.notes,
    iconKey: iconKey ?? this.iconKey,
    coverPresetId: coverPresetId ?? this.coverPresetId,
    imageBase64: clearImageBase64 ? null : (imageBase64 ?? this.imageBase64),
    cdiPercent: clearCdiPercent ? null : (cdiPercent ?? this.cdiPercent),
    useMercadoPagoTierCap: useMercadoPagoTierCap ?? this.useMercadoPagoTierCap,
    updatedAtIso: updatedAtIso ?? this.updatedAtIso,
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

enum FinanceSeriesScope {
  onlyThis('Apenas este lançamento'),
  thisAndFuture('Este e próximos meses (para frente)'),
  thisAndPast('Este e meses anteriores (para trás)'),
  allInSeries('Toda a série / parcelamento');

  final String label;
  const FinanceSeriesScope(this.label);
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
  final String? externalId;
  final String paymentMethod;
  final String? importSource;
  final String? recurrenceGroupId;
  final bool autoExecuteOnDueDate;
  final bool isCreditCardPayment;
  final int? invoiceYear;
  final int? invoiceMonth;
  final String? recurrenceEndIso;
  final List<String> skippedYearMonths;
  final int? recurrenceAnchorDay;
  final bool isScheduledCardBill;
  final bool appliedToBalance;
  final String? updatedAtIso;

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
    this.externalId,
    this.paymentMethod = '',
    this.importSource,
    this.recurrenceGroupId,
    this.autoExecuteOnDueDate = false,
    this.isCreditCardPayment = false,
    this.invoiceYear,
    this.invoiceMonth,
    this.recurrenceEndIso,
    this.skippedYearMonths = const [],
    this.recurrenceAnchorDay,
    this.isScheduledCardBill = false,
    this.appliedToBalance = false,
    this.updatedAtIso,
  });

  bool get isPartOfSeries =>
      (recurrenceGroupId != null && recurrenceGroupId!.isNotEmpty) ||
      (installmentGroupId != null && installmentGroupId!.isNotEmpty) ||
      recurrence != FinanceRecurrence.none;

  bool get isInstallment =>
      (installmentTotal != null && installmentTotal! > 1) ||
      (installmentGroupId != null && installmentGroupId!.isNotEmpty);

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
        externalId: json['externalId']?.toString(),
        paymentMethod: json['paymentMethod']?.toString() ?? '',
        importSource: json['importSource']?.toString(),
        recurrenceGroupId: json['recurrenceGroupId']?.toString(),
        autoExecuteOnDueDate: json['autoExecuteOnDueDate'] == true,
        isCreditCardPayment: json['isCreditCardPayment'] == true,
        invoiceYear: (json['invoiceYear'] as num?)?.toInt(),
        invoiceMonth: (json['invoiceMonth'] as num?)?.toInt(),
        recurrenceEndIso: json['recurrenceEndIso']?.toString(),
        skippedYearMonths: ((json['skippedYearMonths'] as List?) ?? const [])
            .map((e) => e.toString())
            .where((e) => e.trim().isNotEmpty)
            .toList(),
        recurrenceAnchorDay: (json['recurrenceAnchorDay'] as num?)?.toInt(),
        isScheduledCardBill: json['isScheduledCardBill'] == true,
        appliedToBalance: json['appliedToBalance'] == true,
        updatedAtIso: json['updatedAtIso']?.toString(),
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
    if (externalId != null && externalId!.isNotEmpty) 'externalId': externalId,
    if (paymentMethod.isNotEmpty) 'paymentMethod': paymentMethod,
    if (importSource != null && importSource!.isNotEmpty)
      'importSource': importSource,
    if (recurrenceGroupId != null && recurrenceGroupId!.isNotEmpty)
      'recurrenceGroupId': recurrenceGroupId,
    if (autoExecuteOnDueDate) 'autoExecuteOnDueDate': autoExecuteOnDueDate,
    if (isCreditCardPayment) 'isCreditCardPayment': isCreditCardPayment,
    if (invoiceYear != null) 'invoiceYear': invoiceYear,
    if (invoiceMonth != null) 'invoiceMonth': invoiceMonth,
    if (recurrenceEndIso != null && recurrenceEndIso!.isNotEmpty)
      'recurrenceEndIso': recurrenceEndIso,
    if (skippedYearMonths.isNotEmpty) 'skippedYearMonths': skippedYearMonths,
    if (recurrenceAnchorDay != null) 'recurrenceAnchorDay': recurrenceAnchorDay,
    if (isScheduledCardBill) 'isScheduledCardBill': isScheduledCardBill,
    if (appliedToBalance) 'appliedToBalance': appliedToBalance,
    if (updatedAtIso != null && updatedAtIso!.isNotEmpty)
      'updatedAtIso': updatedAtIso,
  };

  FinanceTransaction copyWith({
    String? id,
    FinanceTransactionType? type,
    int? amountCents,
    String? description,
    String? category,
    String? counterparty,
    String? accountId,
    bool clearAccountId = false,
    String? destinationAccountId,
    bool clearDestinationAccountId = false,
    String? creditCardId,
    bool clearCreditCardId = false,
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
    String? externalId,
    String? paymentMethod,
    String? importSource,
    String? recurrenceGroupId,
    bool? autoExecuteOnDueDate,
    bool? isCreditCardPayment,
    int? invoiceYear,
    int? invoiceMonth,
    String? recurrenceEndIso,
    bool clearRecurrenceEndIso = false,
    List<String>? skippedYearMonths,
    int? recurrenceAnchorDay,
    bool? isScheduledCardBill,
    bool? appliedToBalance,
    String? updatedAtIso,
  }) => FinanceTransaction(
    id: id ?? this.id,
    type: type ?? this.type,
    amountCents: amountCents ?? this.amountCents,
    description: description ?? this.description,
    category: category ?? this.category,
    counterparty: counterparty ?? this.counterparty,
    accountId: clearAccountId ? null : (accountId ?? this.accountId),
    destinationAccountId: clearDestinationAccountId
        ? null
        : (destinationAccountId ?? this.destinationAccountId),
    creditCardId: clearCreditCardId
        ? null
        : (creditCardId ?? this.creditCardId),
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
    externalId: externalId ?? this.externalId,
    paymentMethod: paymentMethod ?? this.paymentMethod,
    importSource: importSource ?? this.importSource,
    recurrenceGroupId: recurrenceGroupId ?? this.recurrenceGroupId,
    autoExecuteOnDueDate: autoExecuteOnDueDate ?? this.autoExecuteOnDueDate,
    isCreditCardPayment: isCreditCardPayment ?? this.isCreditCardPayment,
    invoiceYear: invoiceYear ?? this.invoiceYear,
    invoiceMonth: invoiceMonth ?? this.invoiceMonth,
    recurrenceEndIso: clearRecurrenceEndIso
        ? null
        : (recurrenceEndIso ?? this.recurrenceEndIso),
    skippedYearMonths: skippedYearMonths ?? this.skippedYearMonths,
    recurrenceAnchorDay: recurrenceAnchorDay ?? this.recurrenceAnchorDay,
    isScheduledCardBill: isScheduledCardBill ?? this.isScheduledCardBill,
    appliedToBalance: appliedToBalance ?? this.appliedToBalance,
    updatedAtIso: updatedAtIso ?? this.updatedAtIso,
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

  int get totalOpenCents => currentCycleCents + futureCyclesCents;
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

/// Ocorrência prevista virtualmente em um mês futuro oriunda de uma recorrência.
class FinanceProjectedEntry {
  final FinanceTransaction sourceTx;
  final String effectiveDateIso;
  final bool isCreditCardBill;

  const FinanceProjectedEntry({
    required this.sourceTx,
    required this.effectiveDateIso,
    this.isCreditCardBill = false,
  });

  FinanceTransaction toMaterializedTransaction({
    required String newId,
    FinanceTransactionStatus status = FinanceTransactionStatus.pending,
  }) => sourceTx.copyWith(
    id: newId,
    dateIso: effectiveDateIso,
    status: status,
    recurrence: FinanceRecurrence.none,
    recurrenceGroupId: sourceTx.recurrenceGroupId ?? sourceTx.id,
  );
}

class FinanceCategoryTotal {
  final String categoryName;
  final FinanceCategoryMeta meta;
  final int realizedCents;
  final int pendingCents;
  final int totalCents;
  final int budgetCents;
  final double sharePct;

  const FinanceCategoryTotal({
    required this.categoryName,
    required this.meta,
    required this.realizedCents,
    required this.pendingCents,
    required this.totalCents,
    required this.budgetCents,
    required this.sharePct,
  });

  bool get hasBudget => budgetCents > 0;
  double get budgetUsageRatio =>
      budgetCents <= 0 ? 0.0 : (totalCents / budgetCents).clamp(0.0, 2.0);
  bool get isOverBudget => budgetCents > 0 && totalCents > budgetCents;
}

class FinanceCardMonthBill {
  final FinanceCreditCard card;
  final DateTime dueDate;
  final int pendingCents;
  final int paidCents;
  final List<FinanceTransaction> items;

  const FinanceCardMonthBill({
    required this.card,
    required this.dueDate,
    required this.pendingCents,
    required this.paidCents,
    required this.items,
  });

  int get totalCents => pendingCents + paidCents;
}

/// Balancete contábil completo de um mês específico (passado, atual ou futuro até +12m),
/// incluindo exatamente quanto sobrou do mês anterior (`openingBalanceCents`), entradas,
/// gastos fixos/variáveis/cartão e sobra estimada para o mês seguinte (`closingBalanceCents`).
class FinanceMonthBalanceSheet {
  final int year;
  final int month;
  final String label;
  final String shortLabel;
  final bool isPastMonth;
  final bool isCurrentMonth;
  final bool isFutureMonth;

  final int openingBalanceCents;
  final int realizedIncomeCents;
  final int expectedIncomeCents;
  final int totalIncomeCents;

  final int realizedExpenseCents;
  final int pendingExpenseNonCardCents;
  final int projectedRecurringExpenseCents;
  final int creditCardBillsCents;
  final int totalExpenseCents;

  final int fixedExpenseCents;
  final int variableExpenseCents;

  final int netResultCents;
  final int closingBalanceCents;
  final double savingsRatePct;

  final List<FinanceTransaction> monthTransactions;
  final List<FinanceProjectedEntry> projectedEntries;
  final List<FinanceCardMonthBill> cardBills;
  final List<FinanceCategoryTotal> categoryBreakdown;
  final List<FinanceCategoryTotal> incomeBreakdown;

  const FinanceMonthBalanceSheet({
    required this.year,
    required this.month,
    required this.label,
    required this.shortLabel,
    required this.isPastMonth,
    required this.isCurrentMonth,
    required this.isFutureMonth,
    required this.openingBalanceCents,
    required this.realizedIncomeCents,
    required this.expectedIncomeCents,
    required this.totalIncomeCents,
    required this.realizedExpenseCents,
    required this.pendingExpenseNonCardCents,
    required this.projectedRecurringExpenseCents,
    required this.creditCardBillsCents,
    required this.totalExpenseCents,
    required this.fixedExpenseCents,
    required this.variableExpenseCents,
    required this.netResultCents,
    required this.closingBalanceCents,
    required this.savingsRatePct,
    required this.monthTransactions,
    required this.projectedEntries,
    required this.cardBills,
    required this.categoryBreakdown,
    required this.incomeBreakdown,
  });

  bool get isDeficitMonth => netResultCents < 0;
  bool get endsNegative => closingBalanceCents < 0;
  int get totalCardInvoicesCents =>
      cardBills.fold<int>(0, (sum, b) => sum + b.totalCents);
}

class FinanceLedger {
  final List<FinanceAccount> accounts;
  final List<FinanceCreditCard> creditCards;
  final List<FinancePiggyBank> piggyBanks;
  final List<FinanceTransaction> transactions;
  final List<String> customCategories;
  final List<FinanceCategoryMeta> categoryConfigs;
  final Map<String, String> deletedItems;
  final DateTime updatedAt;

  const FinanceLedger({
    this.accounts = const [],
    this.creditCards = const [],
    this.piggyBanks = const [],
    this.transactions = const [],
    this.customCategories = const [],
    this.categoryConfigs = const [],
    this.deletedItems = const {},
    required this.updatedAt,
  });

  static const List<String> defaultCategories = [
    'Mercado / Supermercado',
    'Aluguel / Moradia',
    'Energia / Luz',
    'Água & Saneamento',
    'Internet & Telefonia',
    'Assinaturas & Streaming',
    'Alimentação / Restaurantes',
    'Transporte / Combustível',
    'Saúde / Farmácia',
    'Salário / Renda',
    'Serviços / Extras',
    'Doações / Congregação',
    'Educação / Livros',
    'Viagens / Assembleias',
    'Cartão de Crédito',
    'Reserva / Cofrinho',
    'Lazer & Compras',
    'Taxas & Impostos',
    'Outros',
  ];

  List<FinanceCategoryMeta> get effectiveCategories =>
      FinanceCategoryCatalog.mergeCategories(categoryConfigs, customCategories);

  FinanceCategoryMeta resolveCategoryMeta(String name) =>
      FinanceCategoryCatalog.resolveCategoryMeta(name, effectiveCategories);

  List<String> get allCategories =>
      effectiveCategories.map((c) => c.name).toList();

  factory FinanceLedger.empty() => FinanceLedger(updatedAt: DateTime.now());

  factory FinanceLedger.fromJson(Map<String, dynamic> json) {
    final rawDeleted = json['deletedItems'];
    final deletedMap = <String, String>{};
    if (rawDeleted is Map) {
      rawDeleted.forEach((k, v) {
        final key = k.toString().trim();
        final val = v?.toString().trim() ?? '';
        if (key.isNotEmpty && val.isNotEmpty) {
          deletedMap[key] = val;
        }
      });
    }
    return FinanceLedger(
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
      categoryConfigs: ((json['categoryConfigs'] as List?) ?? const [])
          .whereType<Map>()
          .map(
            (e) => FinanceCategoryMeta.fromJson(Map<String, dynamic>.from(e)),
          )
          .toList(),
      deletedItems: deletedMap,
      updatedAt:
          DateTime.tryParse(json['updatedAt']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
    'accounts': accounts.map((a) => a.toJson()).toList(),
    'creditCards': creditCards.map((c) => c.toJson()).toList(),
    'piggyBanks': piggyBanks.map((p) => p.toJson()).toList(),
    'transactions': transactions.map((t) => t.toJson()).toList(),
    'customCategories': customCategories,
    'categoryConfigs': categoryConfigs.map((c) => c.toJson()).toList(),
    if (deletedItems.isNotEmpty) 'deletedItems': deletedItems,
    'updatedAt': updatedAt.toIso8601String(),
  };

  FinanceLedger copyWith({
    List<FinanceAccount>? accounts,
    List<FinanceCreditCard>? creditCards,
    List<FinancePiggyBank>? piggyBanks,
    List<FinanceTransaction>? transactions,
    List<String>? customCategories,
    List<FinanceCategoryMeta>? categoryConfigs,
    Map<String, String>? deletedItems,
    DateTime? updatedAt,
  }) => FinanceLedger(
    accounts: accounts ?? this.accounts,
    creditCards: creditCards ?? this.creditCards,
    piggyBanks: piggyBanks ?? this.piggyBanks,
    transactions: transactions ?? this.transactions,
    customCategories: customCategories ?? this.customCategories,
    categoryConfigs: categoryConfigs ?? this.categoryConfigs,
    deletedItems: deletedItems ?? this.deletedItems,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  /// Mescla sem perda (CRDT LWW-Element-Set com tombstones) dois snapshots
  /// de `FinanceLedger` de dispositivos distintos. Um segundo aparelho vazio
  /// ou desatualizado nunca apaga registros existentes do primeiro aparelho.
  static FinanceLedger merge(
    FinanceLedger local,
    FinanceLedger remote, {
    bool preferRemoteOnTie = true,
  }) {
    final mergedDeleted = <String, String>{...local.deletedItems};
    remote.deletedItems.forEach((k, rv) {
      final lv = mergedDeleted[k];
      if (lv == null) {
        mergedDeleted[k] = rv;
      } else {
        final ld = DateTime.tryParse(lv)?.toUtc();
        final rd = DateTime.tryParse(rv)?.toUtc();
        if (ld == null || (rd != null && rd.isAfter(ld))) {
          mergedDeleted[k] = rv;
        }
      }
    });

    bool isTombstoned(String prefix, String id, String? itemUpdatedIso) {
      final delIso = mergedDeleted['$prefix:$id'];
      if (delIso == null || delIso.isEmpty) return false;
      final delDt = DateTime.tryParse(delIso)?.toUtc();
      if (delDt == null) return true;
      final itemDt = itemUpdatedIso != null
          ? DateTime.tryParse(itemUpdatedIso)?.toUtc()
          : null;
      if (itemDt == null) return true;
      return !itemDt.isAfter(delDt);
    }

    List<T> mergeCollection<T>({
      required List<T> localItems,
      required List<T> remoteItems,
      required String prefix,
      required String Function(T) idOf,
      required String? Function(T) updatedIsoOf,
    }) {
      final byId = <String, T>{};
      for (final item in localItems) {
        final id = idOf(item);
        if (id.isNotEmpty) byId[id] = item;
      }
      for (final item in remoteItems) {
        final id = idOf(item);
        if (id.isEmpty) continue;
        final existing = byId[id];
        if (existing == null) {
          byId[id] = item;
        } else {
          final lDt = updatedIsoOf(existing) != null
              ? DateTime.tryParse(updatedIsoOf(existing)!)?.toUtc()
              : null;
          final rDt = updatedIsoOf(item) != null
              ? DateTime.tryParse(updatedIsoOf(item)!)?.toUtc()
              : null;
          if (lDt == null && rDt == null) {
            if (preferRemoteOnTie) byId[id] = item;
          } else if (lDt == null && rDt != null) {
            byId[id] = item;
          } else if (lDt != null && rDt != null) {
            if (rDt.isAfter(lDt) ||
                (rDt.isAtSameMomentAs(lDt) && preferRemoteOnTie)) {
              byId[id] = item;
            }
          }
        }
      }
      return byId.values
          .where((e) => !isTombstoned(prefix, idOf(e), updatedIsoOf(e)))
          .toList();
    }

    var mergedAccounts = mergeCollection<FinanceAccount>(
      localItems: local.accounts,
      remoteItems: remote.accounts,
      prefix: 'acc',
      idOf: (a) => a.id,
      updatedIsoOf: (a) => a.updatedAtIso,
    );
    final mergedCards = mergeCollection<FinanceCreditCard>(
      localItems: local.creditCards,
      remoteItems: remote.creditCards,
      prefix: 'card',
      idOf: (c) => c.id,
      updatedIsoOf: (c) => c.updatedAtIso,
    );
    final mergedPiggies = mergeCollection<FinancePiggyBank>(
      localItems: local.piggyBanks,
      remoteItems: remote.piggyBanks,
      prefix: 'piggy',
      idOf: (p) => p.id,
      updatedIsoOf: (p) => p.updatedAtIso,
    );
    final mergedTxs =
        mergeCollection<FinanceTransaction>(
          localItems: local.transactions,
          remoteItems: remote.transactions,
          prefix: 'tx',
          idOf: (t) => t.id,
          updatedIsoOf: (t) => t.updatedAtIso,
        )..sort((a, b) {
          final c = b.dateIso.compareTo(a.dateIso);
          return c != 0 ? c : a.id.compareTo(b.id);
        });
    final mergedCats = mergeCollection<FinanceCategoryMeta>(
      localItems: local.categoryConfigs,
      remoteItems: remote.categoryConfigs,
      prefix: 'cat',
      idOf: (c) => c.id,
      updatedIsoOf: (c) => c.updatedAtIso,
    );

    // Reconcilia deltas de transações pagas criadas concorrentemente offline na mesma conta
    final localAccById = {for (final a in local.accounts) a.id: a};
    final remoteAccById = {for (final a in remote.accounts) a.id: a};
    final localTxIds = {for (final t in local.transactions) t.id};
    final remoteTxIds = {for (final t in remote.transactions) t.id};

    final extraDeltaByAcc = <String, int>{};
    for (final t in mergedTxs) {
      if (!t.appliedToBalance ||
          t.status != FinanceTransactionStatus.paid ||
          (t.creditCardId != null && !t.isCreditCardPayment)) {
        continue;
      }
      final inLocal = localTxIds.contains(t.id);
      final inRemote = remoteTxIds.contains(t.id);
      if (inLocal == inRemote) continue; // Presente em ambos, nada extra

      void addDeltaIfWinnerCameFromOtherSide(String? accId, int delta) {
        if (accId == null || accId.isEmpty || delta == 0) return;
        final accL = localAccById[accId];
        final accR = remoteAccById[accId];
        if (accL == null || accR == null) return;
        final winnerAcc = mergedAccounts
            .where((a) => a.id == accId)
            .firstOrNull;
        if (winnerAcc == null) return;
        final lDt = accL.updatedAtIso != null
            ? DateTime.tryParse(accL.updatedAtIso!)?.toUtc()
            : null;
        final rDt = accR.updatedAtIso != null
            ? DateTime.tryParse(accR.updatedAtIso!)?.toUtc()
            : null;
        final remoteWonAcc = (lDt == null && rDt == null)
            ? preferRemoteOnTie
            : (lDt == null && rDt != null) ||
                  (lDt != null &&
                      rDt != null &&
                      (rDt.isAfter(lDt) ||
                          (rDt.isAtSameMomentAs(lDt) && preferRemoteOnTie)));
        if (inLocal && !inRemote && remoteWonAcc) {
          extraDeltaByAcc[accId] = (extraDeltaByAcc[accId] ?? 0) + delta;
        } else if (inRemote && !inLocal && !remoteWonAcc) {
          extraDeltaByAcc[accId] = (extraDeltaByAcc[accId] ?? 0) + delta;
        }
      }

      if (t.type == FinanceTransactionType.income) {
        addDeltaIfWinnerCameFromOtherSide(t.accountId, t.amountCents);
      } else if (t.type == FinanceTransactionType.expense) {
        addDeltaIfWinnerCameFromOtherSide(t.accountId, -t.amountCents);
      } else if (t.type == FinanceTransactionType.transfer) {
        addDeltaIfWinnerCameFromOtherSide(t.accountId, -t.amountCents);
        addDeltaIfWinnerCameFromOtherSide(
          t.destinationAccountId,
          t.amountCents,
        );
      }
    }

    if (extraDeltaByAcc.isNotEmpty) {
      mergedAccounts = [
        for (final a in mergedAccounts)
          if ((extraDeltaByAcc[a.id] ?? 0) != 0)
            a.copyWith(balanceCents: a.balanceCents + extraDeltaByAcc[a.id]!)
          else
            a,
      ];
    }

    final mergedCustomCats = <String>{
      ...local.customCategories,
      ...remote.customCategories,
    }.where((c) => c.trim().isNotEmpty).toList()..sort();

    final latestUpdated = local.updatedAt.isAfter(remote.updatedAt)
        ? local.updatedAt
        : remote.updatedAt;

    return FinanceLedger(
      accounts: mergedAccounts,
      creditCards: mergedCards,
      piggyBanks: mergedPiggies,
      transactions: mergedTxs,
      customCategories: mergedCustomCats,
      categoryConfigs: mergedCats,
      deletedItems: mergedDeleted,
      updatedAt: latestUpdated,
    );
  }

  int get totalConsolidatedBalanceCents => accounts
      .where((a) => a.includeInTotal)
      .fold<int>(0, (sum, a) => sum + a.balanceCents);

  /// Contas classificadas como dinheiro físico em mãos (`FinanceAccountType.wallet`).
  List<FinanceAccount> get walletAccounts =>
      accounts.where((a) => a.type == FinanceAccountType.wallet).toList();

  /// Total em espécie / dinheiro em mãos incluído no saldo consolidado.
  int get cashOnHandBalanceCents => accounts
      .where((a) => a.includeInTotal && a.type == FinanceAccountType.wallet)
      .fold<int>(0, (sum, a) => sum + a.balanceCents);

  /// Total em contas bancárias / digitais (excluindo dinheiro em mãos).
  int get bankAccountsBalanceCents => accounts
      .where((a) => a.includeInTotal && a.type != FinanceAccountType.wallet)
      .fold<int>(0, (sum, a) => sum + a.balanceCents);

  int get totalPiggyBanksCents =>
      piggyBanks.fold<int>(0, (sum, p) => sum + p.currentCents);

  int pendingExpensesForMonth(int year, int month) {
    final excludedAccIds = {
      for (final a in accounts)
        if (!a.includeInTotal) a.id,
    };
    return transactions
        .where((t) {
          if (t.status != FinanceTransactionStatus.pending ||
              t.type != FinanceTransactionType.expense ||
              t.creditCardId != null ||
              t.isCreditCardPayment) {
            return false;
          }
          if (t.accountId != null && excludedAccIds.contains(t.accountId)) {
            return false;
          }
          final dt = t.parsedDate;
          return dt != null && dt.year == year && dt.month == month;
        })
        .fold<int>(0, (s, t) => s + t.amountCents);
  }

  int monthIncomePaid(int year, int month) {
    final excludedAccIds = {
      for (final a in accounts)
        if (!a.includeInTotal) a.id,
    };
    return transactions
        .where((t) {
          if (t.status != FinanceTransactionStatus.paid ||
              t.type != FinanceTransactionType.income) {
            return false;
          }
          if (t.accountId != null && excludedAccIds.contains(t.accountId)) {
            return false;
          }
          final dt = t.parsedDate;
          return dt != null && dt.year == year && dt.month == month;
        })
        .fold<int>(0, (s, t) => s + t.amountCents);
  }

  int monthExpensePaid(int year, int month) {
    final excludedAccIds = {
      for (final a in accounts)
        if (!a.includeInTotal) a.id,
    };
    return transactions
        .where((t) {
          if (t.status != FinanceTransactionStatus.paid ||
              t.type != FinanceTransactionType.expense) {
            return false;
          }
          if (t.creditCardId == null &&
              t.accountId != null &&
              excludedAccIds.contains(t.accountId)) {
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
              t.creditCardId != null ||
              t.isCreditCardPayment) {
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

  /// Retorna a conta principal/padrão (primeira conta bancária não-carteira,
  /// ou a primeira conta cadastrada se só houver carteira).
  FinanceAccount? get defaultBankAccount {
    if (accounts.isEmpty) return null;
    for (final a in accounts) {
      if (a.type != FinanceAccountType.wallet) return a;
    }
    return accounts.first;
  }

  /// Calcula o saldo atualizado **por linha** do extrato, cobrindo:
  /// - Conta bancária padrão (ex.: Mercado Pago): parte do saldo real atual,
  ///   **reverte** lançamentos `paid` (mais recente → mais antigo) para o histórico,
  ///   e **projeta** lançamentos `pending` (mais antigo → mais recente) para mostrar
  ///   exatamente o impacto futuro (ex.: `+4.646,00` e `-38,90`)!
  /// - Carteira `Dinheiro em mãos`: calcula a mesma linha do tempo própria e devolve
  ///   o total atualizado de dinheiro em mãos sempre que a linha envolver a carteira!
  /// - Compras no cartão (`creditCardId != null && !isCreditCardPayment`) ficam fora
  ///   do extrato da conta corrente (não alteram o saldo bancário até o pagamento da fatura).
  Map<
    String,
    ({int balanceCents, bool isProjected, String label, bool isWallet})
  >
  computeStatementBalancesInOrder(List<FinanceTransaction> allSortedDesc) {
    final def = defaultBankAccount;
    final walletsById = {
      for (final a in accounts)
        if (a.type == FinanceAccountType.wallet) a.id: a,
    };
    final result =
        <
          String,
          ({int balanceCents, bool isProjected, String label, bool isWallet})
        >{};

    void computeForAccount(
      FinanceAccount acc, {
      required String label,
      required bool isWallet,
    }) {
      bool touchesAccount(FinanceTransaction t) {
        if (t.creditCardId != null && !t.isCreditCardPayment) return false;
        return t.accountId == acc.id || t.destinationAccountId == acc.id;
      }

      int signedDeltaFor(FinanceTransaction t) {
        if (t.type == FinanceTransactionType.transfer) {
          if (t.accountId == acc.id && t.destinationAccountId == acc.id) {
            return 0;
          }
          if (t.accountId == acc.id) return -t.amountCents;
          if (t.destinationAccountId == acc.id) return t.amountCents;
          return 0;
        }
        if (t.accountId != acc.id) return 0;
        return t.type == FinanceTransactionType.income
            ? t.amountCents
            : -t.amountCents;
      }

      // 1. Passado/realizado (paid): mais recente -> mais antigo, revertendo a partir do saldo real atual.
      var histBal = acc.balanceCents;
      for (final t in allSortedDesc) {
        if (!touchesAccount(t) || t.status != FinanceTransactionStatus.paid) {
          continue;
        }
        result[t.id] = (
          balanceCents: histBal,
          isProjected: false,
          label: label,
          isWallet: isWallet,
        );
        histBal -= signedDeltaFor(t);
      }

      // 2. Futuro/pendente (pending): mais antigo -> mais recente, somando/subtraindo do saldo real atual!
      var projBal = acc.balanceCents;
      for (final t in allSortedDesc.reversed) {
        if (!touchesAccount(t) ||
            t.status != FinanceTransactionStatus.pending) {
          continue;
        }
        projBal += signedDeltaFor(t);
        result[t.id] = (
          balanceCents: projBal,
          isProjected: true,
          label: label,
          isWallet: isWallet,
        );
      }
    }

    // Calcula primeiro a conta padrão; depois sobrescreve linhas de carteira com o total de Dinheiro em mãos.
    if (def != null) {
      computeForAccount(def, label: def.name, isWallet: false);
    }
    for (final w in walletsById.values) {
      if (w.id == def?.id) continue;
      computeForAccount(w, label: 'Mãos', isWallet: true);
    }
    return result;
  }

  /// Calcula o saldo atualizado da **conta padrão** (ex.: Mercado Pago) após cada
  /// movimentação em [displayOrder] (ordem mais recente → mais antiga).
  Map<String, int> computeDefaultAccountBalancesInOrder(
    List<FinanceTransaction> displayOrder,
  ) {
    final full = computeStatementBalancesInOrder(displayOrder);
    return {
      for (final e in full.entries)
        if (!e.value.isWallet) e.key: e.value.balanceCents,
    };
  }

  /// Calcula o saldo atualizado (extrato bancário) após cada movimentação `paid`
  /// vinculada a uma conta (ou carteira), andando do saldo atual para trás em ordem
  /// cronológica reversa. Compras no cartão de crédito não entram no extrato da conta
  /// até o pagamento da fatura (`isCreditCardPayment == true`).
  Map<String, int> computeAccountRunningBalances() {
    final balanceByAcc = <String, int>{
      for (final a in accounts) a.id: a.balanceCents,
    };
    final result = <String, int>{};

    // Ordena do mais recente para o mais antigo (desempate determinístico por id).
    final paidAccountTxs =
        transactions.where((t) {
          if (t.status != FinanceTransactionStatus.paid) return false;
          if (t.creditCardId != null && !t.isCreditCardPayment) return false;
          final hasOrigin = t.accountId != null && t.accountId!.isNotEmpty;
          final hasDest =
              t.destinationAccountId != null &&
              t.destinationAccountId!.isNotEmpty;
          return hasOrigin || hasDest;
        }).toList()..sort((a, b) {
          final cmp = b.dateIso.compareTo(a.dateIso);
          if (cmp != 0) return cmp;
          return b.id.compareTo(a.id);
        });

    for (final t in paidAccountTxs) {
      if (t.type == FinanceTransactionType.transfer) {
        final orig = t.accountId;
        final dest = t.destinationAccountId;
        if (orig != null && balanceByAcc.containsKey(orig)) {
          result[t.id] = balanceByAcc[orig]!;
          // Reverte a saída da conta de origem
          balanceByAcc[orig] = balanceByAcc[orig]! + t.amountCents;
        }
        if (dest != null && balanceByAcc.containsKey(dest)) {
          // Para transferências, guarda também o saldo de destino se a origem não existir
          result.putIfAbsent(t.id, () => balanceByAcc[dest]!);
          // Reverte a entrada na conta de destino
          balanceByAcc[dest] = balanceByAcc[dest]! - t.amountCents;
        }
      } else if (t.type == FinanceTransactionType.income) {
        final acc = t.accountId;
        if (acc != null && balanceByAcc.containsKey(acc)) {
          result[t.id] = balanceByAcc[acc]!;
          balanceByAcc[acc] = balanceByAcc[acc]! - t.amountCents;
        }
      } else if (t.type == FinanceTransactionType.expense) {
        final acc = t.accountId;
        if (acc != null && balanceByAcc.containsKey(acc)) {
          result[t.id] = balanceByAcc[acc]!;
          balanceByAcc[acc] = balanceByAcc[acc]! + t.amountCents;
        }
      }
    }
    return result;
  }

  CreditCardStatementSummary cardStatement(
    FinanceCreditCard card,
    DateTime now,
  ) {
    final today = DateTime(now.year, now.month, now.day);
    final currentCycleDue = cardDueDateForPurchase(card, today);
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
    final pendingByCycle = <(int, int), int>{};
    final settledByCycle = <(int, int), int>{};
    for (final t in transactions) {
      if (t.creditCardId != card.id ||
          t.isCreditCardPayment ||
          t.type != FinanceTransactionType.expense) {
        continue;
      }
      final dt = t.parsedDate;
      if (dt == null) continue;
      final due = cardDueDateForPurchase(card, dt);
      final k = (due.year, due.month);
      if (t.status == FinanceTransactionStatus.paid) {
        settledByCycle[k] = (settledByCycle[k] ?? 0) + t.amountCents;
        continue;
      }
      if (t.status != FinanceTransactionStatus.pending) continue;
      // Assinaturas recorrentes de meses futuros ainda não faturados não consomem
      // limite hoje; parcelamentos (12x), compras avulsas e assinaturas do ciclo
      // aberto atual consomem o limite normalmente.
      final isFutureSubscription =
          t.recurrence != FinanceRecurrence.none &&
          !t.isInstallment &&
          due.isAfter(currentCycleDue);
      if (isFutureSubscription) continue;
      pendingByCycle[k] = (pendingByCycle[k] ?? 0) + t.amountCents;
    }

    // Abate pagamentos parciais já lançados na conta para faturas em aberto.
    // Quando o pagamento foi lançado em um mês sem compras pendentes (ex.: adiantamento
    // em Dez/26 enquanto as compras estão em Jan/27), desconta primeiro eventuais compras
    // já marcadas como paid naquele mês para não duplicar; o excedente real vira crédito
    // imediato abatendo o limite ocupado!
    final partialCreditsByCycle = <(int, int), int>{};
    final remainingSettledByCycle = Map<(int, int), int>.from(settledByCycle);
    var excessCredits = 0;
    for (final t in transactions) {
      if (t.creditCardId != card.id ||
          !t.isCreditCardPayment ||
          t.status != FinanceTransactionStatus.paid) {
        continue;
      }
      final dt = t.parsedDate;
      final iy = t.invoiceYear ?? dt?.year;
      final im = t.invoiceMonth ?? dt?.month;
      if (iy == null || im == null) continue;
      final k = (iy, im);
      if ((pendingByCycle[k] ?? 0) > 0) {
        partialCreditsByCycle[k] =
            (partialCreditsByCycle[k] ?? 0) + t.amountCents;
      } else {
        final settledAvail = remainingSettledByCycle[k] ?? 0;
        if (settledAvail >= t.amountCents) {
          remainingSettledByCycle[k] = settledAvail - t.amountCents;
        } else {
          final trueAdvance = t.amountCents - settledAvail;
          remainingSettledByCycle[k] = 0;
          excessCredits += trueAdvance;
        }
      }
    }

    var currentCycle = 0;
    var futureCycles = 0;
    for (final entry in pendingByCycle.entries) {
      final rawOpen = entry.value - (partialCreditsByCycle[entry.key] ?? 0);
      final cycleOpen = rawOpen < 0 ? 0 : rawOpen;
      if (rawOpen < 0) {
        excessCredits += -rawOpen;
      }
      final cycleDue = DateTime(
        entry.key.$1,
        entry.key.$2,
        card.dueDay.clamp(1, DateTime(entry.key.$1, entry.key.$2 + 1, 0).day),
      );
      if (!cycleDue.isAfter(nextDue)) {
        currentCycle += cycleOpen;
      } else {
        futureCycles += cycleOpen;
      }
    }

    // Distribui eventual excedente pago em um ciclo aberto sobre os demais ciclos em aberto,
    // preservando a invariante totalOpenCents == currentCycleCents + futureCyclesCents.
    if (excessCredits > 0) {
      if (currentCycle >= excessCredits) {
        currentCycle -= excessCredits;
        excessCredits = 0;
      } else {
        excessCredits -= currentCycle;
        currentCycle = 0;
      }
      if (excessCredits > 0) {
        futureCycles = (futureCycles - excessCredits).clamp(0, futureCycles);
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

    final coveredGroupMonths = <String>{};
    final coveredNameMonths = <String>{};
    for (final t in transactions) {
      if (t.creditCardId != null && !t.isCreditCardPayment) continue;
      final dt = t.parsedDate;
      if (dt == null) continue;
      final ym = '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
      final sig =
          '${t.type.id}|${t.description.trim().toLowerCase()}|${resolveCategoryMeta(t.category).name.toLowerCase()}';
      coveredNameMonths.add('$sig|$ym');
      coveredGroupMonths.add('${t.id}|$ym');
      if (t.recurrenceGroupId != null && t.recurrenceGroupId!.isNotEmpty) {
        coveredGroupMonths.add('${t.recurrenceGroupId}|$ym');
      }
    }

    final points = <CashflowPoint>[];
    var minProj = running;
    DateTime? firstNegative;

    for (var offset = 0; offset <= days; offset++) {
      final day = start.add(Duration(days: offset));
      final ym = '${day.year}-${day.month.toString().padLeft(2, '0')}';
      final iso =
          '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

      var inflow = 0;
      var outflow = cardDueByDate[iso] ?? 0;
      final projectedGroupsThisDay = <String>{};

      for (final t in transactions) {
        if (t.creditCardId != null || t.isCreditCardPayment) continue;
        if (t.status == FinanceTransactionStatus.pending && t.dateIso == iso) {
          if (t.type == FinanceTransactionType.income) {
            inflow += t.amountCents;
          } else if (t.type == FinanceTransactionType.expense) {
            outflow += t.amountCents;
          }
        } else if (t.recurrence == FinanceRecurrence.monthly && offset > 0) {
          final origin = t.parsedDate;
          final anchorDay = t.recurrenceAnchorDay ?? origin?.day;
          if (origin == null ||
              anchorDay == null ||
              !origin.isBefore(day) ||
              anchorDay.clamp(1, DateTime(day.year, day.month + 1, 0).day) !=
                  day.day) {
            continue;
          }
          if (t.skippedYearMonths.contains(ym)) continue;
          if (t.recurrenceEndIso != null && t.recurrenceEndIso!.isNotEmpty) {
            final endDt = DateTime.tryParse(t.recurrenceEndIso!);
            if (endDt != null && day.isAfter(endDt)) continue;
          }
          final gid = (t.recurrenceGroupId?.isNotEmpty ?? false)
              ? t.recurrenceGroupId!
              : t.id;
          final sig =
              '${t.type.id}|${t.description.trim().toLowerCase()}|${resolveCategoryMeta(t.category).name.toLowerCase()}';
          if (coveredGroupMonths.contains('$gid|$ym') ||
              coveredNameMonths.contains('$sig|$ym') ||
              projectedGroupsThisDay.contains(gid)) {
            continue;
          }
          projectedGroupsThisDay.add(gid);
          if (t.type == FinanceTransactionType.income) {
            inflow += t.amountCents;
          } else if (t.type == FinanceTransactionType.expense) {
            outflow += t.amountCents;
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

  /// Determina a data exata de vencimento da fatura do cartão para uma compra na data [txDate].
  static DateTime cardDueDateForPurchase(
    FinanceCreditCard card,
    DateTime txDate,
  ) {
    final maxInTxMonth = DateTime(txDate.year, txDate.month + 1, 0).day;
    final closingInTxMonth = DateTime(
      txDate.year,
      txDate.month,
      card.closingDay.clamp(1, maxInTxMonth),
    );
    var closingMonth = DateTime(txDate.year, txDate.month, 1);
    if (txDate.isAfter(closingInTxMonth)) {
      closingMonth = DateTime(txDate.year, txDate.month + 1, 1);
    }
    final dueMonth = card.dueDay >= card.closingDay
        ? closingMonth
        : DateTime(closingMonth.year, closingMonth.month + 1, 1);
    final maxInDue = DateTime(dueMonth.year, dueMonth.month + 1, 0).day;
    return DateTime(
      dueMonth.year,
      dueMonth.month,
      card.dueDay.clamp(1, maxInDue),
    );
  }

  /// Retorna uma data de lançamento cujo vencimento cai exatamente em `(dueYear, dueMonth)`.
  static DateTime purchaseDateForDueCycle(
    FinanceCreditCard card,
    int dueYear,
    int dueMonth,
  ) {
    final closingMonth = card.dueDay >= card.closingDay
        ? DateTime(dueYear, dueMonth, 1)
        : DateTime(dueYear, dueMonth - 1, 1);
    return DateTime(closingMonth.year, closingMonth.month, 1);
  }

  /// Calcula o horizonte completo encadeado de [-monthsBack .. 0 .. +monthsForward] meses (padrão ±1 ano = 25 meses).
  /// Garante fidelidade contábil onde o saldo final de cada mês é exatamente a sobra inicial do mês seguinte.
  List<FinanceMonthBalanceSheet> buildTwelveMonthHorizon(
    DateTime anchorNow, {
    int monthsBack = 12,
    int monthsForward = 12,
  }) {
    final anchorYM = DateTime(anchorNow.year, anchorNow.month, 1);
    final m0Flow = _computeSingleMonthFlow(
      anchorYM.year,
      anchorYM.month,
      anchorNow,
    );

    // O saldo atual em conta já contém entradas/saídas EFETIVADAS no mês corrente.
    final m0Opening =
        totalConsolidatedBalanceCents -
        m0Flow.realizedIncomeCents +
        m0Flow.realizedExpenseCents;
    final m0Closing = m0Opening + m0Flow.netResultCents;
    final m0Sheet = _finalizeMonthSheet(
      m0Flow,
      openingBalanceCents: m0Opening,
      closingBalanceCents: m0Closing,
      anchorYM: anchorYM,
    );

    // Meses anteriores (-1 .. -monthsBack): caminha de trás para frente a partir de m0Opening
    final pastSheets = <FinanceMonthBalanceSheet>[];
    var nextMonthOpening = m0Opening;
    for (var i = 1; i <= monthsBack; i++) {
      final ym = DateTime(anchorYM.year, anchorYM.month - i, 1);
      final flow = _computeSingleMonthFlow(ym.year, ym.month, anchorNow);
      final closing = nextMonthOpening;
      // Para histórico consolidado já refletido no saldo atual, variação real = pagos no mês
      final realizedDelta =
          flow.realizedIncomeCents - flow.realizedExpenseCents;
      final opening = closing - realizedDelta;
      pastSheets.add(
        _finalizeMonthSheet(
          flow,
          openingBalanceCents: opening,
          closingBalanceCents: closing,
          anchorYM: anchorYM,
        ),
      );
      nextMonthOpening = opening;
    }

    // Meses futuros (+1 .. +monthsForward): encadeia para frente a partir de m0Closing
    final futureSheets = <FinanceMonthBalanceSheet>[];
    var prevClosing = m0Closing;
    for (var i = 1; i <= monthsForward; i++) {
      final ym = DateTime(anchorYM.year, anchorYM.month + i, 1);
      final flow = _computeSingleMonthFlow(ym.year, ym.month, anchorNow);
      final opening = prevClosing;
      final closing = opening + flow.netResultCents;
      futureSheets.add(
        _finalizeMonthSheet(
          flow,
          openingBalanceCents: opening,
          closingBalanceCents: closing,
          anchorYM: anchorYM,
        ),
      );
      prevClosing = closing;
    }

    return [...pastSheets.reversed, m0Sheet, ...futureSheets];
  }

  /// Retorna o Balancete completo do mês `(year, month)` conectado em cadeia com `anchorNow`.
  FinanceMonthBalanceSheet buildMonthBalanceSheet(
    int year,
    int month, {
    DateTime? anchorNow,
  }) {
    final anchor = anchorNow ?? DateTime.now();
    final anchorYM = DateTime(anchor.year, anchor.month, 1);
    final targetYM = DateTime(year, month, 1);
    final monthDiff =
        (targetYM.year - anchorYM.year) * 12 +
        (targetYM.month - anchorYM.month);
    final back = monthDiff < 0 ? (-monthDiff).clamp(12, 36) : 12;
    final fwd = monthDiff > 0 ? monthDiff.clamp(12, 36) : 12;
    final horizon = buildTwelveMonthHorizon(
      anchor,
      monthsBack: back,
      monthsForward: fwd,
    );
    return horizon.firstWhere(
      (s) => s.year == year && s.month == month,
      orElse: () => horizon.first,
    );
  }

  _RawMonthFlow _computeSingleMonthFlow(
    int year,
    int month,
    DateTime anchorNow,
  ) {
    final anchorYM = DateTime(anchorNow.year, anchorNow.month, 1);
    final targetYM = DateTime(year, month, 1);
    final isPast = targetYM.isBefore(anchorYM);
    final isCurrent =
        targetYM.year == anchorYM.year && targetYM.month == anchorYM.month;
    final isFuture = targetYM.isAfter(anchorYM);

    final cardsById = {for (final c in creditCards) c.id: c};
    final excludedAccIds = {
      for (final a in accounts)
        if (!a.includeInTotal) a.id,
    };
    final monthTxs = <FinanceTransaction>[];

    var realizedIncome = 0;
    var expectedIncome = 0;
    var realizedExpense = 0;
    var pendingExpenseNonCard = 0;

    final catRealizedExp = <String, int>{};
    final catPendingExp = <String, int>{};
    final catRealizedInc = <String, int>{};
    final catPendingInc = <String, int>{};

    // Rastrear recorrências já materializadas fisicamente neste mês para não duplicar projeções
    final coveredRecIds = <String>{};
    final coveredRecNames = <String>{};
    String recNameKey(FinanceTransaction t) =>
        '${t.type.id}|${t.description.trim().toLowerCase()}|${resolveCategoryMeta(t.category).name.toLowerCase()}';

    var realizedCardPaymentsInMonth = 0;
    for (final t in transactions) {
      final dt = t.parsedDate;
      if (dt == null) continue;
      if (dt.year == year && dt.month == month) {
        monthTxs.add(t);
        if (t.recurrence != FinanceRecurrence.none ||
            t.recurrenceGroupId != null) {
          coveredRecIds.add(t.id);
          if (t.recurrenceGroupId != null && t.recurrenceGroupId!.isNotEmpty) {
            coveredRecIds.add(t.recurrenceGroupId!);
          }
          coveredRecNames.add(recNameKey(t));
        }

        if (t.type == FinanceTransactionType.transfer) continue;
        if (t.creditCardId == null &&
            t.accountId != null &&
            excludedAccIds.contains(t.accountId)) {
          continue;
        }

        final resolvedCat = resolveCategoryMeta(t.category).name;

        if (t.type == FinanceTransactionType.income) {
          if (t.status == FinanceTransactionStatus.paid) {
            realizedIncome += t.amountCents;
            catRealizedInc[resolvedCat] =
                (catRealizedInc[resolvedCat] ?? 0) + t.amountCents;
          } else {
            expectedIncome += t.amountCents;
            catPendingInc[resolvedCat] =
                (catPendingInc[resolvedCat] ?? 0) + t.amountCents;
          }
        } else if (t.type == FinanceTransactionType.expense) {
          if (t.creditCardId != null && !t.isCreditCardPayment) {
            // Compra no cartão é contabilizada pelo vencimento da fatura abaixo
            continue;
          }
          // Fatura de cartão agendada (pending) é contabilizada via cardBills abaixo (zero dupla contagem)
          if (t.isCreditCardPayment &&
              t.status == FinanceTransactionStatus.pending) {
            continue;
          }
          if (t.status == FinanceTransactionStatus.paid) {
            realizedExpense += t.amountCents;
            if (t.isCreditCardPayment) {
              realizedCardPaymentsInMonth += t.amountCents;
            }
            catRealizedExp[resolvedCat] =
                (catRealizedExp[resolvedCat] ?? 0) + t.amountCents;
          } else {
            pendingExpenseNonCard += t.amountCents;
            catPendingExp[resolvedCat] =
                (catPendingExp[resolvedCat] ?? 0) + t.amountCents;
          }
        }
      }
    }

    // Faturas / parcelas de cartão de crédito cuja data de vencimento cai neste mês (year, month)
    final realCardItems = <String, List<FinanceTransaction>>{};
    final realCardPending = <String, int>{};
    final realCardPendingByCat = <String, Map<String, int>>{};
    final realCardPaid = <String, int>{};
    final partialCardPayments = <String, int>{};
    final paidCardItemsForCatAttribution = <FinanceTransaction>[];
    for (final card in creditCards) {
      final items = <FinanceTransaction>[];
      var pending = 0;
      final pendingByCat = <String, int>{};
      var paid = 0;
      var partialPaidForCycle = 0;
      for (final t in transactions) {
        if (t.creditCardId != card.id ||
            t.type != FinanceTransactionType.expense) {
          continue;
        }
        final dt = t.parsedDate;
        if (dt == null) continue;
        if (t.isCreditCardPayment) {
          final py = t.invoiceYear ?? dt.year;
          final pm = t.invoiceMonth ?? dt.month;
          if (py == year &&
              pm == month &&
              t.status == FinanceTransactionStatus.paid) {
            partialPaidForCycle += t.amountCents;
          }
          continue;
        }
        final due = cardDueDateForPurchase(card, dt);
        if (due.year == year && due.month == month) {
          items.add(t);
          if (t.recurrence != FinanceRecurrence.none ||
              t.recurrenceGroupId != null) {
            coveredRecIds.add(t.id);
            if (t.recurrenceGroupId != null &&
                t.recurrenceGroupId!.isNotEmpty) {
              coveredRecIds.add(t.recurrenceGroupId!);
            }
            coveredRecNames.add(recNameKey(t));
          }
          final resolvedCat = resolveCategoryMeta(t.category).name;
          if (t.status == FinanceTransactionStatus.pending) {
            pending += t.amountCents;
            pendingByCat[resolvedCat] =
                (pendingByCat[resolvedCat] ?? 0) + t.amountCents;
          } else {
            paid += t.amountCents;
            paidCardItemsForCatAttribution.add(t);
          }
        }
      }
      realCardItems[card.id] = items;
      realCardPending[card.id] = pending;
      realCardPendingByCat[card.id] = pendingByCat;
      realCardPaid[card.id] = paid;
      partialCardPayments[card.id] = partialPaidForCycle;
    }

    // Reatribui pagamentos de fatura feitos no mês às categorias reais das compras quitadas do mês
    if (realizedCardPaymentsInMonth > 0 &&
        paidCardItemsForCatAttribution.isNotEmpty) {
      final totalPaidItems = paidCardItemsForCatAttribution.fold<int>(
        0,
        (s, t) => s + t.amountCents,
      );
      final attributable = totalPaidItems < realizedCardPaymentsInMonth
          ? totalPaidItems
          : realizedCardPaymentsInMonth;
      if (attributable > 0) {
        final ccCatCur = catRealizedExp['Cartão de Crédito'] ?? 0;
        final deduct = attributable < ccCatCur ? attributable : ccCatCur;
        if (deduct > 0) {
          catRealizedExp['Cartão de Crédito'] = ccCatCur - deduct;
          var remainingToDistribute = deduct;
          for (var i = 0; i < paidCardItemsForCatAttribution.length; i++) {
            final item = paidCardItemsForCatAttribution[i];
            if (remainingToDistribute <= 0) break;
            final share = i == paidCardItemsForCatAttribution.length - 1
                ? remainingToDistribute
                : ((item.amountCents * deduct) ~/ totalPaidItems).clamp(
                    0,
                    remainingToDistribute,
                  );
            if (share > 0) {
              final cName = resolveCategoryMeta(item.category).name;
              catRealizedExp[cName] = (catRealizedExp[cName] ?? 0) + share;
              remainingToDistribute -= share;
            }
          }
        }
      }
    }

    // Projeções recorrentes virtuais (apenas se não materializadas neste mês)
    final projectedEntries = <FinanceProjectedEntry>[];
    final projectedCardItems = <String, List<FinanceTransaction>>{};
    final projectedCardPending = <String, int>{};
    final projectedCardPendingByCat = <String, Map<String, int>>{};
    var projectedRecExpense = 0;
    var projectedRecIncome = 0;
    final targetYmStr = '$year-${month.toString().padLeft(2, '0')}';
    if (!isPast) {
      final maxDayInMonth = DateTime(year, month + 1, 0).day;
      final addedIds = <String>{...coveredRecIds};
      final addedNames = <String>{...coveredRecNames};

      // Ordena templates do mais recente para mais antigo por série para pegar a regra vigente
      final templates =
          transactions
              .where(
                (t) =>
                    t.recurrence != FinanceRecurrence.none &&
                    t.type != FinanceTransactionType.transfer &&
                    !t.isCreditCardPayment &&
                    !(t.creditCardId == null &&
                        t.accountId != null &&
                        excludedAccIds.contains(t.accountId)),
              )
              .toList()
            ..sort((a, b) => b.dateIso.compareTo(a.dateIso));

      for (final t in templates) {
        final origin = t.parsedDate;
        if (origin == null) continue;
        final originYM = DateTime(origin.year, origin.month, 1);
        if (originYM.isAfter(targetYM)) continue;
        if (origin.year == year && origin.month == month) continue;
        if (t.skippedYearMonths.contains(targetYmStr)) continue;

        final groupKey = (t.recurrenceGroupId?.isNotEmpty ?? false)
            ? t.recurrenceGroupId!
            : t.id;
        final nameKey = recNameKey(t);
        if (addedIds.contains(t.id) ||
            addedIds.contains(groupKey) ||
            addedNames.contains(nameKey)) {
          continue;
        }

        bool appliesToMonth = false;
        var occurrencesInMonth = 1;
        if (t.recurrence == FinanceRecurrence.monthly) {
          appliesToMonth = true;
        } else if (t.recurrence == FinanceRecurrence.yearly) {
          appliesToMonth = origin.month == month;
        } else if (t.recurrence == FinanceRecurrence.weekly) {
          appliesToMonth = true;
          occurrencesInMonth = 4;
        }
        if (!appliesToMonth) continue;

        final anchorDay = t.recurrenceAnchorDay ?? origin.day;
        final targetDay = anchorDay.clamp(1, maxDayInMonth);
        final effDate = DateTime(year, month, targetDay);
        if (t.recurrenceEndIso != null && t.recurrenceEndIso!.isNotEmpty) {
          final endDt = DateTime.tryParse(t.recurrenceEndIso!);
          if (endDt != null && effDate.isAfter(endDt)) {
            continue;
          }
        }
        if (isCurrent &&
            effDate.isBefore(
              DateTime(anchorNow.year, anchorNow.month, anchorNow.day),
            )) {
          continue;
        }
        addedIds.add(t.id);
        addedIds.add(groupKey);
        addedNames.add(nameKey);

        final amt = t.amountCents * occurrencesInMonth;
        final iso =
            '${effDate.year}-${effDate.month.toString().padLeft(2, '0')}-${effDate.day.toString().padLeft(2, '0')}';
        final effTx = t.copyWith(amountCents: amt, dateIso: iso);
        projectedEntries.add(
          FinanceProjectedEntry(sourceTx: effTx, effectiveDateIso: iso),
        );

        final resolvedCat = resolveCategoryMeta(t.category).name;
        if (t.type == FinanceTransactionType.income) {
          projectedRecIncome += amt;
          catPendingInc[resolvedCat] = (catPendingInc[resolvedCat] ?? 0) + amt;
        } else {
          if (t.creditCardId != null && cardsById.containsKey(t.creditCardId)) {
            (projectedCardItems[t.creditCardId!] ??= <FinanceTransaction>[])
                .add(effTx);
            projectedCardPending[t.creditCardId!] =
                (projectedCardPending[t.creditCardId!] ?? 0) + amt;
            final cardCatMap = projectedCardPendingByCat[t.creditCardId!] ??=
                <String, int>{};
            cardCatMap[resolvedCat] = (cardCatMap[resolvedCat] ?? 0) + amt;
          } else {
            projectedRecExpense += amt;
            catPendingExp[resolvedCat] =
                (catPendingExp[resolvedCat] ?? 0) + amt;
          }
        }
      }
    }

    final cardBills = <FinanceCardMonthBill>[];
    var cardPendingBillsTotal = 0;
    for (final card in creditCards) {
      final items = <FinanceTransaction>[
        ...(realCardItems[card.id] ?? const []),
        ...(projectedCardItems[card.id] ?? const []),
      ];
      final partialPaid = partialCardPayments[card.id] ?? 0;
      if (items.isEmpty && partialPaid <= 0) continue;
      final rawPending =
          (realCardPending[card.id] ?? 0) +
          (projectedCardPending[card.id] ?? 0);
      final rawPaid = realCardPaid[card.id] ?? 0;
      final remainingPending = rawPending <= 0
          ? 0
          : (rawPending - partialPaid).clamp(0, rawPending);
      final effectivePaid = rawPending <= 0
          ? rawPaid
          : rawPaid + (rawPending - remainingPending);
      final maxDay = DateTime(year, month + 1, 0).day;
      final dueDt = DateTime(year, month, card.dueDay.clamp(1, maxDay));
      cardPendingBillsTotal += remainingPending;
      if (!isPast && remainingPending > 0 && rawPending > 0) {
        final combinedCat = <String, int>{
          ...(realCardPendingByCat[card.id] ?? const {}),
        };
        for (final e
            in (projectedCardPendingByCat[card.id] ?? const <String, int>{})
                .entries) {
          combinedCat[e.key] = (combinedCat[e.key] ?? 0) + e.value;
        }
        if (remainingPending == rawPending) {
          for (final e in combinedCat.entries) {
            catPendingExp[e.key] = (catPendingExp[e.key] ?? 0) + e.value;
          }
        } else {
          final entries = combinedCat.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value));
          var left = remainingPending;
          for (var i = 0; i < entries.length; i++) {
            if (left <= 0) break;
            final share = i == entries.length - 1
                ? left
                : ((entries[i].value * remainingPending) ~/ rawPending).clamp(
                    0,
                    left,
                  );
            if (share > 0) {
              catPendingExp[entries[i].key] =
                  (catPendingExp[entries[i].key] ?? 0) + share;
              left -= share;
            }
          }
        }
      }
      cardBills.add(
        FinanceCardMonthBill(
          card: card,
          dueDate: dueDt,
          pendingCents: remainingPending,
          paidCents: effectivePaid,
          items: items,
        ),
      );
    }

    // Total de entradas & saídas considerado para fluxo do mês
    final totalIncome =
        realizedIncome + (isPast ? 0 : (expectedIncome + projectedRecIncome));
    final totalExpense =
        realizedExpense +
        (isPast
            ? 0
            : (pendingExpenseNonCard +
                  projectedRecExpense +
                  cardPendingBillsTotal));

    // Separação Custos Fixos / Essenciais vs Variáveis
    var fixedExpense = 0;
    var variableExpense = 0;
    final allExpCats = {...catRealizedExp.keys, ...catPendingExp.keys};
    final expTotals = <FinanceCategoryTotal>[];
    for (final catName in allExpCats) {
      final meta = resolveCategoryMeta(catName);
      final r = catRealizedExp[catName] ?? 0;
      final p = isPast ? 0 : (catPendingExp[catName] ?? 0);
      final sum = r + p;
      if (sum <= 0) continue;
      if (meta.isEssential) {
        fixedExpense += sum;
      } else {
        variableExpense += sum;
      }
      expTotals.add(
        FinanceCategoryTotal(
          categoryName: catName,
          meta: meta,
          realizedCents: r,
          pendingCents: p,
          totalCents: sum,
          budgetCents: meta.monthlyBudgetCents,
          sharePct: totalExpense <= 0 ? 0.0 : (sum / totalExpense) * 100.0,
        ),
      );
    }
    expTotals.sort((a, b) => b.totalCents.compareTo(a.totalCents));

    final allIncCats = {...catRealizedInc.keys, ...catPendingInc.keys};
    final incTotals = <FinanceCategoryTotal>[];
    for (final catName in allIncCats) {
      final meta = resolveCategoryMeta(catName);
      final r = catRealizedInc[catName] ?? 0;
      final p = isPast ? 0 : (catPendingInc[catName] ?? 0);
      final sum = r + p;
      if (sum <= 0) continue;
      incTotals.add(
        FinanceCategoryTotal(
          categoryName: catName,
          meta: meta,
          realizedCents: r,
          pendingCents: p,
          totalCents: sum,
          budgetCents: 0,
          sharePct: totalIncome <= 0 ? 0.0 : (sum / totalIncome) * 100.0,
        ),
      );
    }
    incTotals.sort((a, b) => b.totalCents.compareTo(a.totalCents));

    monthTxs.sort((a, b) => b.dateIso.compareTo(a.dateIso));
    projectedEntries.sort(
      (a, b) => a.effectiveDateIso.compareTo(b.effectiveDateIso),
    );

    return _RawMonthFlow(
      year: year,
      month: month,
      isPastMonth: isPast,
      isCurrentMonth: isCurrent,
      isFutureMonth: isFuture,
      realizedIncomeCents: realizedIncome,
      expectedIncomeCents: isPast ? 0 : (expectedIncome + projectedRecIncome),
      totalIncomeCents: totalIncome,
      realizedExpenseCents: realizedExpense,
      pendingExpenseNonCardCents: isPast ? 0 : pendingExpenseNonCard,
      projectedRecurringExpenseCents: isPast ? 0 : projectedRecExpense,
      creditCardBillsCents: isPast ? 0 : cardPendingBillsTotal,
      totalExpenseCents: totalExpense,
      fixedExpenseCents: fixedExpense,
      variableExpenseCents: variableExpense,
      monthTransactions: monthTxs,
      projectedEntries: projectedEntries,
      cardBills: cardBills,
      categoryBreakdown: expTotals,
      incomeBreakdown: incTotals,
    );
  }

  FinanceMonthBalanceSheet _finalizeMonthSheet(
    _RawMonthFlow flow, {
    required int openingBalanceCents,
    required int closingBalanceCents,
    required DateTime anchorYM,
  }) {
    final savingsPct = flow.totalIncomeCents <= 0
        ? 0.0
        : ((flow.netResultCents / flow.totalIncomeCents) * 100.0).clamp(
            -999.0,
            100.0,
          );
    return FinanceMonthBalanceSheet(
      year: flow.year,
      month: flow.month,
      label: FinanceFormatters.monthYearLabel(flow.year, flow.month),
      shortLabel: FinanceFormatters.monthYearShort(flow.year, flow.month),
      isPastMonth: flow.isPastMonth,
      isCurrentMonth: flow.isCurrentMonth,
      isFutureMonth: flow.isFutureMonth,
      openingBalanceCents: openingBalanceCents,
      realizedIncomeCents: flow.realizedIncomeCents,
      expectedIncomeCents: flow.expectedIncomeCents,
      totalIncomeCents: flow.totalIncomeCents,
      realizedExpenseCents: flow.realizedExpenseCents,
      pendingExpenseNonCardCents: flow.pendingExpenseNonCardCents,
      projectedRecurringExpenseCents: flow.projectedRecurringExpenseCents,
      creditCardBillsCents: flow.creditCardBillsCents,
      totalExpenseCents: flow.totalExpenseCents,
      fixedExpenseCents: flow.fixedExpenseCents,
      variableExpenseCents: flow.variableExpenseCents,
      netResultCents: flow.netResultCents,
      closingBalanceCents: closingBalanceCents,
      savingsRatePct: savingsPct,
      monthTransactions: flow.monthTransactions,
      projectedEntries: flow.projectedEntries,
      cardBills: flow.cardBills,
      categoryBreakdown: flow.categoryBreakdown,
      incomeBreakdown: flow.incomeBreakdown,
    );
  }
}

class _RawMonthFlow {
  final int year;
  final int month;
  final bool isPastMonth;
  final bool isCurrentMonth;
  final bool isFutureMonth;
  final int realizedIncomeCents;
  final int expectedIncomeCents;
  final int totalIncomeCents;
  final int realizedExpenseCents;
  final int pendingExpenseNonCardCents;
  final int projectedRecurringExpenseCents;
  final int creditCardBillsCents;
  final int totalExpenseCents;
  final int fixedExpenseCents;
  final int variableExpenseCents;
  final List<FinanceTransaction> monthTransactions;
  final List<FinanceProjectedEntry> projectedEntries;
  final List<FinanceCardMonthBill> cardBills;
  final List<FinanceCategoryTotal> categoryBreakdown;
  final List<FinanceCategoryTotal> incomeBreakdown;

  int get netResultCents => totalIncomeCents - totalExpenseCents;

  const _RawMonthFlow({
    required this.year,
    required this.month,
    required this.isPastMonth,
    required this.isCurrentMonth,
    required this.isFutureMonth,
    required this.realizedIncomeCents,
    required this.expectedIncomeCents,
    required this.totalIncomeCents,
    required this.realizedExpenseCents,
    required this.pendingExpenseNonCardCents,
    required this.projectedRecurringExpenseCents,
    required this.creditCardBillsCents,
    required this.totalExpenseCents,
    required this.fixedExpenseCents,
    required this.variableExpenseCents,
    required this.monthTransactions,
    required this.projectedEntries,
    required this.cardBills,
    required this.categoryBreakdown,
    required this.incomeBreakdown,
  });
}
