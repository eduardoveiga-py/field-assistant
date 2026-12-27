import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

/// Preset de gradiente para cartões/capas de categorias, contas e cofrinhos financeiros.
class FinanceCoverPreset {
  final String id;
  final String label;
  final String startHex;
  final String endHex;
  final String accentHex;

  const FinanceCoverPreset({
    required this.id,
    required this.label,
    required this.startHex,
    required this.endHex,
    required this.accentHex,
  });

  Color get startColor => parseHexColor(startHex, const Color(0xFF0F172A));
  Color get endColor => parseHexColor(endHex, const Color(0xFF1E3A8A));
  Color get accentColor => parseHexColor(accentHex, const Color(0xFF60A5FA));

  LinearGradient toGradient() => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [startColor, endColor],
  );

  static Color parseHexColor(String hex, Color fallback) {
    final clean = hex.trim().replaceFirst('#', '').toUpperCase();
    if (clean.length == 6) {
      final parsed = int.tryParse('FF$clean', radix: 16);
      if (parsed != null) return Color(parsed);
    } else if (clean.length == 8) {
      final parsed = int.tryParse(clean, radix: 16);
      if (parsed != null) return Color(parsed);
    }
    return fallback;
  }
}

/// Opção de ícone curado (compatível com icon tree-shaking no Flutter Web/iOS).
class FinanceIconOption {
  final String key;
  final String label;
  final IconData icon;

  const FinanceIconOption({
    required this.key,
    required this.label,
    required this.icon,
  });
}

/// Metadados visuais e orçamentários de uma categoria financeira.
class FinanceCategoryMeta {
  final String id;
  final String name;
  final String iconKey;
  final String colorHex;
  final String coverPresetId;
  final int monthlyBudgetCents;
  final String kind; // 'expense' | 'income' | 'both'
  final bool isEssential;
  final String? imageBase64;
  final bool isBuiltIn;
  final String? updatedAtIso;

  const FinanceCategoryMeta({
    required this.id,
    required this.name,
    required this.iconKey,
    this.colorHex = '#2563EB',
    this.coverPresetId = 'cobalt_ocean',
    this.monthlyBudgetCents = 0,
    this.kind = 'expense',
    this.isEssential = false,
    this.imageBase64,
    this.isBuiltIn = false,
    this.updatedAtIso,
  });

  IconData get iconData => FinanceCategoryCatalog.iconForKey(iconKey);
  Color get color =>
      FinanceCoverPreset.parseHexColor(colorHex, const Color(0xFF2563EB));
  FinanceCoverPreset get coverPreset =>
      FinanceCategoryCatalog.coverForId(coverPresetId);

  factory FinanceCategoryMeta.fromJson(Map<String, dynamic> json) =>
      FinanceCategoryMeta(
        id: json['id']?.toString() ?? const Uuid().v4(),
        name: json['name']?.toString() ?? 'Categoria',
        iconKey: json['iconKey']?.toString() ?? 'category',
        colorHex: json['colorHex']?.toString() ?? '#2563EB',
        coverPresetId: json['coverPresetId']?.toString() ?? 'cobalt_ocean',
        monthlyBudgetCents: (json['monthlyBudgetCents'] as num?)?.toInt() ?? 0,
        kind: json['kind']?.toString() ?? 'expense',
        isEssential: json['isEssential'] == true,
        imageBase64: json['imageBase64']?.toString(),
        isBuiltIn: json['isBuiltIn'] == true,
        updatedAtIso: json['updatedAtIso']?.toString(),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'iconKey': iconKey,
    'colorHex': colorHex,
    'coverPresetId': coverPresetId,
    'monthlyBudgetCents': monthlyBudgetCents,
    'kind': kind,
    'isEssential': isEssential,
    if (imageBase64 != null && imageBase64!.isNotEmpty)
      'imageBase64': imageBase64,
    'isBuiltIn': isBuiltIn,
    if (updatedAtIso != null && updatedAtIso!.isNotEmpty)
      'updatedAtIso': updatedAtIso,
  };

  FinanceCategoryMeta copyWith({
    String? id,
    String? name,
    String? iconKey,
    String? colorHex,
    String? coverPresetId,
    int? monthlyBudgetCents,
    String? kind,
    bool? isEssential,
    String? imageBase64,
    bool clearImage = false,
    bool? isBuiltIn,
    String? updatedAtIso,
  }) => FinanceCategoryMeta(
    id: id ?? this.id,
    name: name ?? this.name,
    iconKey: iconKey ?? this.iconKey,
    colorHex: colorHex ?? this.colorHex,
    coverPresetId: coverPresetId ?? this.coverPresetId,
    monthlyBudgetCents: monthlyBudgetCents ?? this.monthlyBudgetCents,
    kind: kind ?? this.kind,
    isEssential: isEssential ?? this.isEssential,
    imageBase64: clearImage ? null : (imageBase64 ?? this.imageBase64),
    isBuiltIn: isBuiltIn ?? this.isBuiltIn,
    updatedAtIso: updatedAtIso ?? this.updatedAtIso,
  );
}

/// Emblema visual reconhecido automaticamente para bancos, corretoras e serviços.
class FinanceBrandMeta {
  final String id;
  final String displayName;
  final String monogram;
  final String primaryHex;
  final String secondaryHex;
  final String iconKey;

  const FinanceBrandMeta({
    required this.id,
    required this.displayName,
    required this.monogram,
    required this.primaryHex,
    required this.secondaryHex,
    required this.iconKey,
  });

  Color get primaryColor =>
      FinanceCoverPreset.parseHexColor(primaryHex, const Color(0xFF1D4ED8));
  Color get secondaryColor =>
      FinanceCoverPreset.parseHexColor(secondaryHex, const Color(0xFF0F172A));
  IconData get iconData => FinanceCategoryCatalog.iconForKey(iconKey);
}

class FinanceCategoryCatalog {
  FinanceCategoryCatalog._();

  static const List<FinanceCoverPreset> coverPresets = [
    FinanceCoverPreset(
      id: 'cobalt_ocean',
      label: 'Azul Executivo',
      startHex: '#0F172A',
      endHex: '#1E3A8A',
      accentHex: '#60A5FA',
    ),
    FinanceCoverPreset(
      id: 'mercado_pago_sky',
      label: 'Céu Mercado Pago',
      startHex: '#0077B6',
      endHex: '#009EE3',
      accentHex: '#90E0EF',
    ),
    FinanceCoverPreset(
      id: 'emerald_growth',
      label: 'Esmeralda Mercado',
      startHex: '#064E3B',
      endHex: '#0D9488',
      accentHex: '#5EEAD4',
    ),
    FinanceCoverPreset(
      id: 'royal_violet',
      label: 'Violeta Assinaturas',
      startHex: '#3B0764',
      endHex: '#7C3AED',
      accentHex: '#C4B5FD',
    ),
    FinanceCoverPreset(
      id: 'solar_amber',
      label: 'Âmbar Energia',
      startHex: '#78350F',
      endHex: '#D97706',
      accentHex: '#FCD34D',
    ),
    FinanceCoverPreset(
      id: 'crimson_rose',
      label: 'Rubi & Cartão',
      startHex: '#881337',
      endHex: '#BE123C',
      accentHex: '#FDA4AF',
    ),
    FinanceCoverPreset(
      id: 'slate_graphite',
      label: 'Grafite Contábil',
      startHex: '#1E293B',
      endHex: '#334155',
      accentHex: '#CBD5E1',
    ),
  ];

  static FinanceCoverPreset coverForId(String? id) {
    for (final p in coverPresets) {
      if (p.id == id) return p;
    }
    return coverPresets.first;
  }

  static const List<FinanceIconOption> iconOptions = [
    FinanceIconOption(
      key: 'shopping_cart',
      label: 'Mercado',
      icon: Icons.shopping_cart_rounded,
    ),
    FinanceIconOption(
      key: 'wifi',
      label: 'Internet / Wi-Fi',
      icon: Icons.wifi_rounded,
    ),
    FinanceIconOption(
      key: 'bolt',
      label: 'Energia / Luz',
      icon: Icons.bolt_rounded,
    ),
    FinanceIconOption(
      key: 'water_drop',
      label: 'Água',
      icon: Icons.water_drop_rounded,
    ),
    FinanceIconOption(
      key: 'home_work',
      label: 'Aluguel / Casa',
      icon: Icons.home_work_rounded,
    ),
    FinanceIconOption(
      key: 'subscriptions',
      label: 'Assinaturas',
      icon: Icons.subscriptions_rounded,
    ),
    FinanceIconOption(
      key: 'restaurant',
      label: 'Alimentação',
      icon: Icons.restaurant_rounded,
    ),
    FinanceIconOption(
      key: 'directions_car',
      label: 'Transporte',
      icon: Icons.directions_car_rounded,
    ),
    FinanceIconOption(
      key: 'local_hospital',
      label: 'Saúde',
      icon: Icons.local_hospital_rounded,
    ),
    FinanceIconOption(
      key: 'menu_book',
      label: 'Educação',
      icon: Icons.menu_book_rounded,
    ),
    FinanceIconOption(
      key: 'volunteer_activism',
      label: 'Doações',
      icon: Icons.volunteer_activism_rounded,
    ),
    FinanceIconOption(
      key: 'payments',
      label: 'Salário / Renda',
      icon: Icons.payments_rounded,
    ),
    FinanceIconOption(
      key: 'work',
      label: 'Serviços / Extras',
      icon: Icons.work_outline_rounded,
    ),
    FinanceIconOption(
      key: 'savings',
      label: 'Cofrinho / Reserva',
      icon: Icons.savings_rounded,
    ),
    FinanceIconOption(
      key: 'credit_card',
      label: 'Cartão',
      icon: Icons.credit_card_rounded,
    ),
    FinanceIconOption(
      key: 'flight',
      label: 'Viagens',
      icon: Icons.flight_takeoff_rounded,
    ),
    FinanceIconOption(
      key: 'shopping_bag',
      label: 'Compras / Lazer',
      icon: Icons.shopping_bag_rounded,
    ),
    FinanceIconOption(
      key: 'receipt',
      label: 'Taxas / Tributos',
      icon: Icons.receipt_long_rounded,
    ),
    FinanceIconOption(
      key: 'phone',
      label: 'Celular',
      icon: Icons.smartphone_rounded,
    ),
    FinanceIconOption(
      key: 'tv',
      label: 'Streaming / TV',
      icon: Icons.tv_rounded,
    ),
    FinanceIconOption(
      key: 'cloud',
      label: 'Nuvem / App',
      icon: Icons.cloud_done_rounded,
    ),
    FinanceIconOption(
      key: 'coffee',
      label: 'Café / Lanches',
      icon: Icons.local_cafe_rounded,
    ),
    FinanceIconOption(
      key: 'build',
      label: 'Manutenção',
      icon: Icons.build_rounded,
    ),
    FinanceIconOption(key: 'pets', label: 'Pets', icon: Icons.pets_rounded),
    FinanceIconOption(
      key: 'fitness',
      label: 'Academia',
      icon: Icons.fitness_center_rounded,
    ),
    FinanceIconOption(
      key: 'gift',
      label: 'Presentes',
      icon: Icons.card_giftcard_rounded,
    ),
    FinanceIconOption(
      key: 'account_balance',
      label: 'Banco / PIX',
      icon: Icons.account_balance_rounded,
    ),
    FinanceIconOption(
      key: 'category',
      label: 'Geral',
      icon: Icons.category_rounded,
    ),
  ];

  static final Map<String, IconData> _iconMap = {
    for (final opt in iconOptions) opt.key: opt.icon,
  };

  static IconData iconForKey(String? key) =>
      _iconMap[key] ?? Icons.category_rounded;

  static const List<FinanceCategoryMeta> builtInCategories = [
    FinanceCategoryMeta(
      id: 'cat_mercado',
      name: 'Mercado / Supermercado',
      iconKey: 'shopping_cart',
      colorHex: '#16A34A',
      coverPresetId: 'emerald_growth',
      kind: 'expense',
      isEssential: true,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_aluguel',
      name: 'Aluguel / Moradia',
      iconKey: 'home_work',
      colorHex: '#4338CA',
      coverPresetId: 'cobalt_ocean',
      kind: 'expense',
      isEssential: true,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_energia',
      name: 'Energia / Luz',
      iconKey: 'bolt',
      colorHex: '#D97706',
      coverPresetId: 'solar_amber',
      kind: 'expense',
      isEssential: true,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_agua',
      name: 'Água & Saneamento',
      iconKey: 'water_drop',
      colorHex: '#0EA5E9',
      coverPresetId: 'mercado_pago_sky',
      kind: 'expense',
      isEssential: true,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_internet',
      name: 'Internet & Telefonia',
      iconKey: 'wifi',
      colorHex: '#0284C7',
      coverPresetId: 'mercado_pago_sky',
      kind: 'expense',
      isEssential: true,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_assinaturas',
      name: 'Assinaturas & Streaming',
      iconKey: 'subscriptions',
      colorHex: '#9333EA',
      coverPresetId: 'royal_violet',
      kind: 'expense',
      isEssential: false,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_alimentacao',
      name: 'Alimentação / Restaurantes',
      iconKey: 'restaurant',
      colorHex: '#EA580C',
      coverPresetId: 'solar_amber',
      kind: 'expense',
      isEssential: false,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_transporte',
      name: 'Transporte / Combustível',
      iconKey: 'directions_car',
      colorHex: '#2563EB',
      coverPresetId: 'cobalt_ocean',
      kind: 'expense',
      isEssential: true,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_saude',
      name: 'Saúde / Farmácia',
      iconKey: 'local_hospital',
      colorHex: '#E11D48',
      coverPresetId: 'crimson_rose',
      kind: 'expense',
      isEssential: true,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_salario',
      name: 'Salário / Renda',
      iconKey: 'payments',
      colorHex: '#0D9488',
      coverPresetId: 'emerald_growth',
      kind: 'income',
      isEssential: true,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_servicos',
      name: 'Serviços / Extras',
      iconKey: 'work',
      colorHex: '#0891B2',
      coverPresetId: 'mercado_pago_sky',
      kind: 'income',
      isEssential: false,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_doacoes',
      name: 'Doações / Congregação',
      iconKey: 'volunteer_activism',
      colorHex: '#059669',
      coverPresetId: 'emerald_growth',
      kind: 'expense',
      isEssential: true,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_educacao',
      name: 'Educação / Livros',
      iconKey: 'menu_book',
      colorHex: '#7C3AED',
      coverPresetId: 'royal_violet',
      kind: 'expense',
      isEssential: false,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_viagens',
      name: 'Viagens / Assembleias',
      iconKey: 'flight',
      colorHex: '#4F46E5',
      coverPresetId: 'cobalt_ocean',
      kind: 'expense',
      isEssential: false,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_cartao',
      name: 'Cartão de Crédito',
      iconKey: 'credit_card',
      colorHex: '#6D28D9',
      coverPresetId: 'royal_violet',
      kind: 'expense',
      isEssential: true,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_cofrinho',
      name: 'Reserva / Cofrinho',
      iconKey: 'savings',
      colorHex: '#0F766E',
      coverPresetId: 'emerald_growth',
      kind: 'both',
      isEssential: true,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_lazer',
      name: 'Lazer & Compras',
      iconKey: 'shopping_bag',
      colorHex: '#DB2777',
      coverPresetId: 'crimson_rose',
      kind: 'expense',
      isEssential: false,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_taxas',
      name: 'Taxas & Impostos',
      iconKey: 'receipt',
      colorHex: '#475569',
      coverPresetId: 'slate_graphite',
      kind: 'expense',
      isEssential: true,
      isBuiltIn: true,
    ),
    FinanceCategoryMeta(
      id: 'cat_outros',
      name: 'Outros',
      iconKey: 'category',
      colorHex: '#64748B',
      coverPresetId: 'slate_graphite',
      kind: 'both',
      isEssential: false,
      isBuiltIn: true,
    ),
  ];

  static const List<FinanceBrandMeta> knownBrands = [
    FinanceBrandMeta(
      id: 'mercado_pago',
      displayName: 'Mercado Pago',
      monogram: 'MP',
      primaryHex: '#009EE3',
      secondaryHex: '#005A8D',
      iconKey: 'account_balance',
    ),
    FinanceBrandMeta(
      id: 'nubank',
      displayName: 'Nubank',
      monogram: 'Nu',
      primaryHex: '#820AD1',
      secondaryHex: '#4C0677',
      iconKey: 'credit_card',
    ),
    FinanceBrandMeta(
      id: 'inter',
      displayName: 'Banco Inter',
      monogram: 'IN',
      primaryHex: '#FF7A00',
      secondaryHex: '#C2410C',
      iconKey: 'account_balance',
    ),
    FinanceBrandMeta(
      id: 'itau',
      displayName: 'Itaú',
      monogram: 'IT',
      primaryHex: '#EC7000',
      secondaryHex: '#0038A8',
      iconKey: 'account_balance',
    ),
    FinanceBrandMeta(
      id: 'caixa',
      displayName: 'Caixa',
      monogram: 'CX',
      primaryHex: '#005CA9',
      secondaryHex: '#F39200',
      iconKey: 'account_balance',
    ),
    FinanceBrandMeta(
      id: 'bb',
      displayName: 'Banco do Brasil',
      monogram: 'BB',
      primaryHex: '#0038A8',
      secondaryHex: '#D97706',
      iconKey: 'account_balance',
    ),
    FinanceBrandMeta(
      id: 'bradesco',
      displayName: 'Bradesco',
      monogram: 'BR',
      primaryHex: '#CC092F',
      secondaryHex: '#7F1D1D',
      iconKey: 'account_balance',
    ),
    FinanceBrandMeta(
      id: 'santander',
      displayName: 'Santander',
      monogram: 'ST',
      primaryHex: '#EC0000',
      secondaryHex: '#991B1B',
      iconKey: 'account_balance',
    ),
    FinanceBrandMeta(
      id: 'picpay',
      displayName: 'PicPay',
      monogram: 'PP',
      primaryHex: '#11C76F',
      secondaryHex: '#065F46',
      iconKey: 'payments',
    ),
    FinanceBrandMeta(
      id: 'c6',
      displayName: 'C6 Bank',
      monogram: 'C6',
      primaryHex: '#1E293B',
      secondaryHex: '#0F172A',
      iconKey: 'credit_card',
    ),
    FinanceBrandMeta(
      id: 'netflix',
      displayName: 'Netflix',
      monogram: 'NF',
      primaryHex: '#E50914',
      secondaryHex: '#7F1D1D',
      iconKey: 'tv',
    ),
    FinanceBrandMeta(
      id: 'spotify',
      displayName: 'Spotify',
      monogram: 'SP',
      primaryHex: '#1DB954',
      secondaryHex: '#14532D',
      iconKey: 'subscriptions',
    ),
    FinanceBrandMeta(
      id: 'youtube',
      displayName: 'YouTube / Google',
      monogram: 'YT',
      primaryHex: '#DC2626',
      secondaryHex: '#991B1B',
      iconKey: 'tv',
    ),
    FinanceBrandMeta(
      id: 'amazon',
      displayName: 'Amazon / Prime',
      monogram: 'AZ',
      primaryHex: '#0EA5E9',
      secondaryHex: '#0F172A',
      iconKey: 'shopping_bag',
    ),
    FinanceBrandMeta(
      id: 'apple',
      displayName: 'Apple / iCloud',
      monogram: 'AP',
      primaryHex: '#334155',
      secondaryHex: '#0F172A',
      iconKey: 'cloud',
    ),
    FinanceBrandMeta(
      id: 'starlink',
      displayName: 'Starlink',
      monogram: 'SL',
      primaryHex: '#0284C7',
      secondaryHex: '#0F172A',
      iconKey: 'wifi',
    ),
    FinanceBrandMeta(
      id: 'vivo_claro_tim',
      displayName: 'Telefonia / Fibra',
      monogram: 'NET',
      primaryHex: '#7C3AED',
      secondaryHex: '#1D4ED8',
      iconKey: 'wifi',
    ),
    FinanceBrandMeta(
      id: 'energia_br',
      displayName: 'Energia Elétrica',
      monogram: 'LUZ',
      primaryHex: '#D97706',
      secondaryHex: '#78350F',
      iconKey: 'bolt',
    ),
    FinanceBrandMeta(
      id: 'ifood',
      displayName: 'iFood',
      monogram: 'iF',
      primaryHex: '#EA1D2C',
      secondaryHex: '#991B1B',
      iconKey: 'restaurant',
    ),
    FinanceBrandMeta(
      id: 'uber',
      displayName: 'Uber / Mobilidade',
      monogram: 'UB',
      primaryHex: '#1E293B',
      secondaryHex: '#0F172A',
      iconKey: 'directions_car',
    ),
  ];

  static FinanceBrandMeta? detectBrand(String raw) {
    final low = _fold(raw);
    if (low.isEmpty) return null;
    if (low.contains('mercado pago') ||
        low.contains('mercadopago') ||
        low.contains('mp *')) {
      return knownBrands[0];
    }
    if (low.contains('nubank') || low.contains('nu pagamentos')) {
      return knownBrands[1];
    }
    if (low.contains('banco inter') || RegExp(r'\binter\b').hasMatch(low)) {
      return knownBrands[2];
    }
    if (low.contains('itau')) return knownBrands[3];
    if (low.contains('caixa')) return knownBrands[4];
    if (low.contains('banco do brasil') || RegExp(r'\bbb\b').hasMatch(low)) {
      return knownBrands[5];
    }
    if (low.contains('bradesco')) return knownBrands[6];
    if (low.contains('santander')) return knownBrands[7];
    if (low.contains('picpay')) return knownBrands[8];
    if (low.contains('c6 bank') || low.contains('c6bank')) {
      return knownBrands[9];
    }
    if (low.contains('netflix')) return knownBrands[10];
    if (low.contains('spotify')) return knownBrands[11];
    if (low.contains('youtube') || low.contains('google')) {
      return knownBrands[12];
    }
    if (low.contains('amazon') || low.contains('prime video')) {
      return knownBrands[13];
    }
    if (low.contains('apple') || low.contains('icloud')) {
      return knownBrands[14];
    }
    if (low.contains('starlink')) return knownBrands[15];
    if (low.contains('vivo') ||
        low.contains('claro') ||
        low.contains('tim ') ||
        low.contains('oi fibra')) {
      return knownBrands[16];
    }
    if (low.contains('enel') ||
        low.contains('equatorial') ||
        low.contains('energisa') ||
        low.contains('cemig') ||
        low.contains('copel') ||
        low.contains('light') ||
        low.contains('amazonas energia')) {
      return knownBrands[17];
    }
    if (low.contains('ifood')) return knownBrands[18];
    if (low.contains('uber') || low.contains('99app')) {
      return knownBrands[19];
    }
    return null;
  }

  /// Combina categorias nativas + customizações/orçamentos do usuário, preservando ordem intuitiva.
  static List<FinanceCategoryMeta> mergeCategories(
    List<FinanceCategoryMeta> customConfigs,
    List<String> legacyCustomNames,
  ) {
    final byId = <String, FinanceCategoryMeta>{
      for (final c in builtInCategories) c.id: c,
    };
    final byNameLower = <String, String>{
      for (final c in builtInCategories) c.name.toLowerCase(): c.id,
    };

    for (final cfg in customConfigs) {
      final nameKey = cfg.name.trim().toLowerCase();
      final mappedId = byId.containsKey(cfg.id)
          ? cfg.id
          : (byNameLower[nameKey] ?? cfg.id);
      byId[mappedId] = cfg.copyWith(id: mappedId);
      if (nameKey.isNotEmpty) byNameLower[nameKey] = mappedId;
    }

    for (final legacyName in legacyCustomNames) {
      final clean = legacyName.trim();
      if (clean.isEmpty) continue;
      final lower = clean.toLowerCase();
      if (!byNameLower.containsKey(lower)) {
        final newId = 'cat_custom_${lower.hashCode.abs()}';
        byId[newId] = FinanceCategoryMeta(
          id: newId,
          name: clean,
          iconKey: inferIconKeyForName(clean),
          colorHex: '#4F46E5',
          coverPresetId: 'cobalt_ocean',
          kind: 'both',
        );
        byNameLower[lower] = newId;
      }
    }

    return byId.values.toList();
  }

  /// Resolve metadados ricos de qualquer categoria (incluindo nomes legados antes da v2).
  static FinanceCategoryMeta resolveCategoryMeta(
    String categoryName,
    List<FinanceCategoryMeta> mergedCategories,
  ) {
    final clean = categoryName.trim();
    final lower = _fold(clean);
    for (final c in mergedCategories) {
      if (_fold(c.name) == lower) return c;
    }
    // Mapeamento inteligente de categorias antigas do ledger -> novas categorias ricas
    if (lower.contains('mercado') || lower.contains('supermerc')) {
      return mergedCategories.firstWhere(
        (c) => c.id == 'cat_mercado',
        orElse: () => builtInCategories.first,
      );
    }
    if (lower.contains('energia') || lower.contains('luz')) {
      return mergedCategories.firstWhere(
        (c) => c.id == 'cat_energia',
        orElse: () => builtInCategories[2],
      );
    }
    if (lower.contains('moradia') || lower.contains('aluguel')) {
      return mergedCategories.firstWhere(
        (c) => c.id == 'cat_aluguel',
        orElse: () => builtInCategories[1],
      );
    }
    if (lower.contains('agua')) {
      return mergedCategories.firstWhere(
        (c) => c.id == 'cat_agua',
        orElse: () => builtInCategories[3],
      );
    }
    if (lower.contains('internet') || lower.contains('telef')) {
      return mergedCategories.firstWhere(
        (c) => c.id == 'cat_internet',
        orElse: () => builtInCategories[4],
      );
    }
    if (lower.contains('assinat') || lower.contains('stream')) {
      return mergedCategories.firstWhere(
        (c) => c.id == 'cat_assinaturas',
        orElse: () => builtInCategories[5],
      );
    }
    if (lower.contains('alimenta') || lower.contains('restaur')) {
      return mergedCategories.firstWhere(
        (c) => c.id == 'cat_alimentacao',
        orElse: () => builtInCategories[6],
      );
    }
    return mergedCategories.last;
  }

  static String inferIconKeyForName(String name) {
    final low = _fold(name);
    if (low.contains('mercado') || low.contains('compra')) {
      return 'shopping_cart';
    }
    if (low.contains('internet') || low.contains('wifi')) return 'wifi';
    if (low.contains('luz') || low.contains('energ')) return 'bolt';
    if (low.contains('agua')) return 'water_drop';
    if (low.contains('aluguel') || low.contains('casa')) return 'home_work';
    if (low.contains('assinat') || low.contains('stream')) {
      return 'subscriptions';
    }
    if (low.contains('aliment') || low.contains('restaur')) return 'restaurant';
    if (low.contains('transp') ||
        low.contains('gasol') ||
        low.contains('uber')) {
      return 'directions_car';
    }
    if (low.contains('saude') || low.contains('farm')) {
      return 'local_hospital';
    }
    if (low.contains('salar') || low.contains('renda')) return 'payments';
    if (low.contains('cofr') || low.contains('reserv')) return 'savings';
    if (low.contains('pet')) return 'pets';
    if (low.contains('academia') || low.contains('esporte')) return 'fitness';
    return 'category';
  }

  static String _fold(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[áàâãä]'), 'a')
      .replaceAll(RegExp(r'[éèêë]'), 'e')
      .replaceAll(RegExp(r'[íìîï]'), 'i')
      .replaceAll(RegExp(r'[óòôõö]'), 'o')
      .replaceAll(RegExp(r'[úùûü]'), 'u')
      .replaceAll('ç', 'c');
}
