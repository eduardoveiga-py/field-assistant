import 'dart:convert';
import 'dart:typed_data';

import '../official_docs/official_doc_fonts.dart';
import '../official_docs/official_doc_models.dart';
import '../official_docs/official_doc_pdf_generator.dart';
import 'congregation_accounts_models.dart';
import 'hourglass_models.dart';

/// Estilo visual rápido do timbre (mantido para compatibilidade com chamadas legadas).
enum CongregationLetterheadStyle {
  institucionalAzul('Institucional Azul', 0xFF1E3A5F, 0xFF2563EB),
  executivoMinimalista('Executivo Minimalista', 0xFF0F172A, 0xFF475569),
  editorialClassico('Editorial Clássico', 0xFF3F2E21, 0xFF8B5E3C),
  verdeSereno('Verde Sereno', 0xFF134E4A, 0xFF0D9488),
  borgonhaFormal('Borgonha Formal', 0xFF581C2E, 0xFF9F1239);

  final String label;
  final int primaryArgb;
  final int accentArgb;
  const CongregationLetterheadStyle(
    this.label,
    this.primaryArgb,
    this.accentArgb,
  );

  String get primaryHex =>
      '#${(primaryArgb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
  String get accentHex =>
      '#${(accentArgb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  OfficialDocLayoutStyle get mappedLayout => switch (this) {
    CongregationLetterheadStyle.institucionalAzul =>
      OfficialDocLayoutStyle.contemporaryPanel,
    CongregationLetterheadStyle.executivoMinimalista =>
      OfficialDocLayoutStyle.executiveMinimal,
    CongregationLetterheadStyle.editorialClassico =>
      OfficialDocLayoutStyle.diplomaticGold,
    CongregationLetterheadStyle.verdeSereno =>
      OfficialDocLayoutStyle.classicRefined,
    CongregationLetterheadStyle.borgonhaFormal =>
      OfficialDocLayoutStyle.editorialModern,
  };
}

/// Os 10 modelos oficiais embutidos conforme o manual **S-27b-T Ba 2/26**.
enum CongregationTemplateKind {
  resolucaoObraMundial(
    'Resolução Anual — Obra Mundial',
    'Apêndice F § 1',
    'resolucao_mensal',
    AccountFolderScope.permanent,
  ),
  listaAprovadosPagamento(
    'Lista de Irmãos Aprovados (Pagamentos)',
    '§ 4, § 51.1',
    'lista_aprovados_pagamento',
    AccountFolderScope.permanent,
  ),
  aprovacaoSaldoLimite(
    'Aprovação do Saldo Limite',
    '§ 8, § 51.2',
    'saldo_limite',
    AccountFolderScope.permanent,
  ),
  cartaAgradecimentoDoador(
    'Carta de Agradecimento ao Doador',
    '§ 16, § 50.6',
    'cartas_agradecimento',
    AccountFolderScope.currentMonth,
  ),
  termoAuditoriaS25b(
    'Termo de Verificação Trimestral (S-25b)',
    '§§ 53–55',
    's25b',
    AccountFolderScope.currentMonth,
  ),
  resolucaoUnicaDespesa(
    'Resolução Única (Despesa / Transferência)',
    '§ 21, Ap. F § 2',
    'despesas',
    AccountFolderScope.currentMonth,
  ),
  aprovacaoFrequenciaDepositos(
    'Aprovação de Frequência de Depósitos',
    '§ 14, § 51.5',
    'aprovacao_depositos',
    AccountFolderScope.permanent,
  ),
  limiteCoordenador(
    'Limite do Coordenador (Não Rotineiras)',
    '§ 20.3, § 51.6',
    'limite_coordenador_cfsr',
    AccountFolderScope.permanent,
  ),
  acordoEletronico(
    'Acordo de Transferência / Débito Automático',
    '§ 51.4, Ap. E § 5',
    'acordos_eletronicos',
    AccountFolderScope.permanent,
  ),
  aprovacaoDonativoEspecieCfsr(
    'Aprovação Donativo em Espécie / CFSR',
    'Ap. C § 3, § 51.6',
    'limite_coordenador_cfsr',
    AccountFolderScope.permanent,
  );

  final String title;
  final String sectionRef;
  final String targetSlotKey;
  final AccountFolderScope targetScope;
  const CongregationTemplateKind(
    this.title,
    this.sectionRef,
    this.targetSlotKey,
    this.targetScope,
  );

  String get id => 'builtin_$name';
}

/// Configuração completa e editável do timbre, cores, fontes, selo, logotipo e assinaturas
/// (100% compatível com o motor visual da aba **Cartas & Atas**, agora desacoplada dos modelos).
class CongregationLetterheadConfig {
  final String id;
  final String label;
  final String layoutStyleId;
  final String topSubtitle;
  final String mainTitle;
  final String addressLine1;
  final String addressLine2;
  final String contactPhone;
  final String contactEmail;
  final String primaryColorHex;
  final String accentColorHex;
  final String footerNote;
  final bool showPageNumbers;
  final String badgeTitle;
  final String badgeValue;
  final String logoPngBase64;
  final String logoExampleId;
  final String headerFontId;
  final String metaFontId;
  final String bodyFontId;
  final String signatureFontId;
  final double bodyFontSizePt;
  final bool justifyBody;
  final String signatureGroupTitle;
  final List<SignerSlot> signers;

  const CongregationLetterheadConfig({
    this.id = 'lh_default',
    this.label = 'Timbre Padrão',
    this.layoutStyleId = 'original',
    this.topSubtitle = 'TESTEMUNHAS DE JEOVÁ',
    this.mainTitle = 'CONGREGAÇÃO {CONGREGACAO}',
    this.addressLine1 = '{ENDERECO}',
    this.addressLine2 = '',
    this.contactPhone = '{TELEFONE}',
    this.contactEmail = '',
    this.primaryColorHex = '#1E3A5F',
    this.accentColorHex = '#2563EB',
    this.footerNote = 'Instruções para as Contas da Congregação (S-27b)',
    this.showPageNumbers = true,
    this.badgeTitle = 'CONG.',
    this.badgeValue = '{NUMERO}',
    this.logoPngBase64 = '',
    this.logoExampleId = '',
    this.headerFontId = 'pt_sans',
    this.metaFontId = 'pt_sans',
    this.bodyFontId = 'pt_serif',
    this.signatureFontId = 'sacramento',
    this.bodyFontSizePt = 10.5,
    this.justifyBody = true,
    this.signatureGroupTitle = 'Pelo Corpo de Anciãos,',
    this.signers = const [],
  });

  bool get hasLogo =>
      logoPngBase64.trim().isNotEmpty || logoExampleId.trim().isNotEmpty;

  OfficialFontSpec get fontSpec => OfficialFontSpec(
    headerFontId: headerFontId,
    metaFontId: metaFontId,
    bodyFontId: bodyFontId,
    signatureFontId: signatureFontId,
    bodyFontSizePt: bodyFontSizePt.clamp(8.5, 13.0),
    justifyBody: justifyBody,
  );

  CongregationLetterheadConfig copyWith({
    String? id,
    String? label,
    String? layoutStyleId,
    String? topSubtitle,
    String? mainTitle,
    String? addressLine1,
    String? addressLine2,
    String? contactPhone,
    String? contactEmail,
    String? primaryColorHex,
    String? accentColorHex,
    String? footerNote,
    bool? showPageNumbers,
    String? badgeTitle,
    String? badgeValue,
    String? logoPngBase64,
    String? logoExampleId,
    String? headerFontId,
    String? metaFontId,
    String? bodyFontId,
    String? signatureFontId,
    double? bodyFontSizePt,
    bool? justifyBody,
    String? signatureGroupTitle,
    List<SignerSlot>? signers,
  }) {
    return CongregationLetterheadConfig(
      id: id ?? this.id,
      label: label ?? this.label,
      layoutStyleId: layoutStyleId ?? this.layoutStyleId,
      topSubtitle: topSubtitle ?? this.topSubtitle,
      mainTitle: mainTitle ?? this.mainTitle,
      addressLine1: addressLine1 ?? this.addressLine1,
      addressLine2: addressLine2 ?? this.addressLine2,
      contactPhone: contactPhone ?? this.contactPhone,
      contactEmail: contactEmail ?? this.contactEmail,
      primaryColorHex: primaryColorHex ?? this.primaryColorHex,
      accentColorHex: accentColorHex ?? this.accentColorHex,
      footerNote: footerNote ?? this.footerNote,
      showPageNumbers: showPageNumbers ?? this.showPageNumbers,
      badgeTitle: badgeTitle ?? this.badgeTitle,
      badgeValue: badgeValue ?? this.badgeValue,
      logoPngBase64: logoPngBase64 ?? this.logoPngBase64,
      logoExampleId: logoExampleId ?? this.logoExampleId,
      headerFontId: headerFontId ?? this.headerFontId,
      metaFontId: metaFontId ?? this.metaFontId,
      bodyFontId: bodyFontId ?? this.bodyFontId,
      signatureFontId: signatureFontId ?? this.signatureFontId,
      bodyFontSizePt: bodyFontSizePt ?? this.bodyFontSizePt,
      justifyBody: justifyBody ?? this.justifyBody,
      signatureGroupTitle: signatureGroupTitle ?? this.signatureGroupTitle,
      signers: signers ?? this.signers,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'layoutStyleId': layoutStyleId,
    'topSubtitle': topSubtitle,
    'mainTitle': mainTitle,
    'addressLine1': addressLine1,
    'addressLine2': addressLine2,
    'contactPhone': contactPhone,
    'contactEmail': contactEmail,
    'primaryColorHex': primaryColorHex,
    'accentColorHex': accentColorHex,
    'footerNote': footerNote,
    'showPageNumbers': showPageNumbers,
    'badgeTitle': badgeTitle,
    'badgeValue': badgeValue,
    if (logoPngBase64.isNotEmpty) 'logoPngBase64': logoPngBase64,
    if (logoExampleId.isNotEmpty) 'logoExampleId': logoExampleId,
    'headerFontId': headerFontId,
    'metaFontId': metaFontId,
    'bodyFontId': bodyFontId,
    'signatureFontId': signatureFontId,
    'bodyFontSizePt': bodyFontSizePt,
    'justifyBody': justifyBody,
    'signatureGroupTitle': signatureGroupTitle,
    'signers': signers.map((s) => s.toJson()).toList(),
  };

  factory CongregationLetterheadConfig.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const CongregationLetterheadConfig();
    final rawSigners = json['signers'];
    final rawPhone = json['contactPhone']?.toString();
    final rawEmail = json['contactEmail']?.toString() ?? '';
    final legacyEmailIsPhone =
        rawPhone == null &&
        rawEmail.trim().isNotEmpty &&
        !rawEmail.contains('@');
    return CongregationLetterheadConfig(
      id: (json['id']?.toString().trim().isNotEmpty == true)
          ? json['id'].toString().trim()
          : 'lh_default',
      label: (json['label']?.toString().trim().isNotEmpty == true)
          ? json['label'].toString().trim()
          : 'Timbre Padrão',
      layoutStyleId: OfficialDocLayoutStyle.fromId(
        json['layoutStyleId']?.toString(),
      ).id,
      topSubtitle: json['topSubtitle']?.toString() ?? 'TESTEMUNHAS DE JEOVÁ',
      mainTitle: json['mainTitle']?.toString() ?? 'CONGREGAÇÃO {CONGREGACAO}',
      addressLine1: json['addressLine1']?.toString() ?? '{ENDERECO}',
      addressLine2: json['addressLine2']?.toString() ?? '',
      contactPhone: legacyEmailIsPhone ? rawEmail : (rawPhone ?? '{TELEFONE}'),
      contactEmail: legacyEmailIsPhone ? '' : rawEmail,
      primaryColorHex: json['primaryColorHex']?.toString() ?? '#1E3A5F',
      accentColorHex: json['accentColorHex']?.toString() ?? '#2563EB',
      footerNote:
          json['footerNote']?.toString() ??
          'Instruções para as Contas da Congregação (S-27b)',
      showPageNumbers: json['showPageNumbers'] as bool? ?? true,
      badgeTitle: json['badgeTitle']?.toString() ?? 'CONG.',
      badgeValue: json['badgeValue']?.toString() ?? '{NUMERO}',
      logoPngBase64: json['logoPngBase64']?.toString() ?? '',
      logoExampleId: json['logoExampleId']?.toString() ?? '',
      headerFontId: OfficialDocFonts.normalizeFontId(
        json['headerFontId']?.toString(),
        fallback: 'pt_sans',
      ),
      metaFontId: OfficialDocFonts.normalizeFontId(
        json['metaFontId']?.toString(),
        fallback: 'pt_sans',
      ),
      bodyFontId: OfficialDocFonts.normalizeFontId(
        json['bodyFontId']?.toString(),
        fallback: 'pt_serif',
      ),
      signatureFontId: OfficialDocFonts.normalizeFontId(
        json['signatureFontId']?.toString(),
        fallback: 'sacramento',
      ),
      bodyFontSizePt: ((json['bodyFontSizePt'] as num?)?.toDouble() ?? 10.5)
          .clamp(8.5, 13.0),
      justifyBody: json['justifyBody'] as bool? ?? true,
      signatureGroupTitle:
          json['signatureGroupTitle']?.toString() ?? 'Pelo Corpo de Anciãos,',
      signers: rawSigners is List
          ? rawSigners
                .whereType<Map>()
                .map((e) => SignerSlot.fromJson(Map<String, dynamic>.from(e)))
                .toList()
          : const [],
    );
  }
}

/// Modelo editável de documento das contas (10 embutidos S-27b + personalizados ilimitados).
class CongregationDocTemplate {
  final String id;
  final String title;
  final String sectionRef;
  final String targetSlotKey;
  final AccountFolderScope targetScope;
  final String referenceSubject;
  final String recipientLine;
  final String bodyMarkup;
  final bool isBuiltIn;
  final bool isOverridden;
  final String? signatureGroupTitleOverride;
  final List<SignerSlot>? signersOverride;

  const CongregationDocTemplate({
    required this.id,
    required this.title,
    required this.sectionRef,
    required this.targetSlotKey,
    required this.targetScope,
    this.referenceSubject = '',
    this.recipientLine = '',
    required this.bodyMarkup,
    this.isBuiltIn = false,
    this.isOverridden = false,
    this.signatureGroupTitleOverride,
    this.signersOverride,
  });

  CongregationDocTemplate copyWith({
    String? id,
    String? title,
    String? sectionRef,
    String? targetSlotKey,
    AccountFolderScope? targetScope,
    String? referenceSubject,
    String? recipientLine,
    String? bodyMarkup,
    bool? isBuiltIn,
    bool? isOverridden,
    String? signatureGroupTitleOverride,
    bool clearSignatureGroupTitleOverride = false,
    List<SignerSlot>? signersOverride,
    bool clearSignersOverride = false,
  }) {
    return CongregationDocTemplate(
      id: id ?? this.id,
      title: title ?? this.title,
      sectionRef: sectionRef ?? this.sectionRef,
      targetSlotKey: targetSlotKey ?? this.targetSlotKey,
      targetScope: targetScope ?? this.targetScope,
      referenceSubject: referenceSubject ?? this.referenceSubject,
      recipientLine: recipientLine ?? this.recipientLine,
      bodyMarkup: bodyMarkup ?? this.bodyMarkup,
      isBuiltIn: isBuiltIn ?? this.isBuiltIn,
      isOverridden: isOverridden ?? this.isOverridden,
      signatureGroupTitleOverride: clearSignatureGroupTitleOverride
          ? null
          : (signatureGroupTitleOverride ?? this.signatureGroupTitleOverride),
      signersOverride: clearSignersOverride
          ? null
          : (signersOverride ?? this.signersOverride),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'sectionRef': sectionRef,
    'targetSlotKey': targetSlotKey,
    'targetScope': targetScope.id,
    'referenceSubject': referenceSubject,
    'recipientLine': recipientLine,
    'bodyMarkup': bodyMarkup,
    'isBuiltIn': isBuiltIn,
    if (signatureGroupTitleOverride != null)
      'signatureGroupTitleOverride': signatureGroupTitleOverride,
    if (signersOverride != null)
      'signersOverride': signersOverride!.map((s) => s.toJson()).toList(),
  };

  factory CongregationDocTemplate.fromJson(
    Map<String, dynamic> json, {
    bool isBuiltIn = false,
    bool isOverridden = false,
  }) {
    final rawSigners = json['signersOverride'];
    return CongregationDocTemplate(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Modelo Personalizado',
      sectionRef: json['sectionRef']?.toString() ?? 'S-27b',
      targetSlotKey: json['targetSlotKey']?.toString() ?? 'despesas',
      targetScope: AccountFolderScope.fromId(json['targetScope']?.toString()),
      referenceSubject: json['referenceSubject']?.toString() ?? '',
      recipientLine: json['recipientLine']?.toString() ?? '',
      bodyMarkup: json['bodyMarkup']?.toString() ?? '',
      isBuiltIn: isBuiltIn || json['isBuiltIn'] == true,
      isOverridden: isOverridden,
      signatureGroupTitleOverride: json['signatureGroupTitleOverride']
          ?.toString(),
      signersOverride: rawSigners is List
          ? rawSigners
                .whereType<Map>()
                .map((e) => SignerSlot.fromJson(Map<String, dynamic>.from(e)))
                .toList()
          : null,
    );
  }
}

/// Gerador e catálogo completo de modelos oficiais S-27b usando o motor visual
/// **100% compatível com Cartas & Atas** (7 estilos, fontes offline SIL OFL/Ticuna,
/// cores personalizáveis, markup rico e bloco de assinaturas idêntico ao Cartas & Atas).
class CongregationOfficialTemplates {
  CongregationOfficialTemplates._();

  static const List<String> availablePlaceholders = [
    '{CONGREGACAO}',
    '{NUMERO}',
    '{ENDERECO}',
    '{TELEFONE}',
    '{DATA}',
    '{MES}',
    '{TRIMESTRE}',
    '{ANO_SERVICO}',
    '{VALOR_RESOLUCAO}',
    '{SALDO_LIMITE}',
    '{MEDIA_MENSAL}',
    '{FAIXA_2X}',
    '{FAIXA_3X}',
    '{DESPESAS_12M}',
    '{AJUSTES_PREVISTOS}',
    '{GRANDES_DESPESAS}',
    '{LIMITE_COORDENADOR}',
    '{COORDENADOR}',
    '{SECRETARIO}',
    '{SERVO_CONTAS}',
    '{APROVADOS}',
    '{AUDITOR}',
    '{DOADOR}',
    '{VALOR_DOADOR}',
    '{OBSERVACOES}',
  ];

  static String _todayBr() {
    final n = DateTime.now();
    return '${n.day.toString().padLeft(2, '0')}/${n.month.toString().padLeft(2, '0')}/${n.year}';
  }

  /// Os 10 modelos padrão do manual S-27b-T Ba 2/26.
  static List<CongregationDocTemplate> defaultBuiltInTemplates() => const [
    CongregationDocTemplate(
      id: 'builtin_resolucaoObraMundial',
      title: 'Resolução Anual — Obra Mundial',
      sectionRef: 'Apêndice F § 1',
      targetSlotKey: 'resolucao_mensal',
      targetScope: AccountFolderScope.permanent,
      referenceSubject: 'Resolução Mensal — Obra Mundial ({ANO_SERVICO})',
      recipientLine: 'Pasta de Aprovações Permanentes',
      isBuiltIn: true,
      bodyMarkup:
          'A congregação **{CONGREGACAO}** decidiu fazer um donativo mensal para a obra mundial das Testemunhas de Jeová no valor de **{VALOR_RESOLUCAO}** para o ano de serviço de **{ANO_SERVICO}**. Esse donativo mensal será feito usando os donativos que a congregação recebe.\n\n'
          'A congregação também decidiu enviar para a obra mundial das Testemunhas de Jeová os valores que ultrapassem o saldo limite da congregação por vários meses. Entendemos que o saldo limite para os fundos da congregação é determinado anualmente pelo corpo de anciãos, de acordo com as orientações fornecidas no documento *Instruções para as Contas da Congregação* (S-27b).\n\n'
          '---\n'
          '- **Valor mensal aprovado:** {VALOR_RESOLUCAO}\n'
          '- **Ano de serviço:** {ANO_SERVICO}\n'
          '- **Data da aprovação:** {DATA}\n'
          '{OBSERVACOES}',
    ),
    CongregationDocTemplate(
      id: 'builtin_listaAprovadosPagamento',
      title: 'Lista de Irmãos Aprovados (Pagamentos)',
      sectionRef: '§ 4, § 51.1',
      targetSlotKey: 'lista_aprovados_pagamento',
      targetScope: AccountFolderScope.permanent,
      referenceSubject: 'Irmãos Aprovados para Pagamentos (S-27b § 4)',
      recipientLine: 'Pasta de Aprovações Permanentes',
      isBuiltIn: true,
      bodyMarkup:
          'O Corpo de Anciãos da Congregação **{CONGREGACAO}** ({NUMERO}) aprova formalmente os irmãos abaixo relacionados (entre 2 e 5 irmãos) para autorizar e efetuar pagamentos das contas da congregação, observando a segregação de funções prevista no S-27b § 4 e § 20:\n\n'
          '**Irmãos aprovados:**\n'
          '- {APROVADOS}\n\n'
          '**Observações de governança:**\n'
          '- **Servo de Contas atual (não autorizado a aprovar/pagar):** {SERVO_CONTAS}\n'
          '- **Limite do Coordenador (§ 20.3):** {LIMITE_COORDENADOR}\n'
          '- **Data de atualização:** {DATA}\n'
          '{OBSERVACOES}',
    ),
    CongregationDocTemplate(
      id: 'builtin_aprovacaoSaldoLimite',
      title: 'Aprovação do Saldo Limite',
      sectionRef: '§ 8, § 51.2',
      targetSlotKey: 'saldo_limite',
      targetScope: AccountFolderScope.permanent,
      referenceSubject: 'Definição do Saldo Limite — {ANO_SERVICO}',
      recipientLine: 'Comissão de Serviço / Corpo de Anciãos',
      isBuiltIn: true,
      bodyMarkup:
          'A Comissão de Serviço e o Corpo de Anciãos da Congregação **{CONGREGACAO}** definem, com base nas orientações de **S-27b § 8**, o Saldo Limite dos fundos da congregação para o ano de serviço de **{ANO_SERVICO}**:\n\n'
          '## Cálculo Oficial (§ 8)\n'
          '- **[A] Despesas regulares (12 meses, sem GP):** {DESPESAS_12M}\n'
          '- **[B] Ajustes previstos para o próximo ano:** {AJUSTES_PREVISTOS}\n'
          '- **[C] Média mensal ([A] + [B]) ÷ 12:** {MEDIA_MENSAL}\n'
          '- **Faixa oficial recomendada (2× a 3×):** {FAIXA_2X} a {FAIXA_3X}\n'
          '- **SALDO LIMITE APROVADO:** **{SALDO_LIMITE}**\n\n'
          'Grandes despesas previstas (§ 10, controladas separadamente): **{GRANDES_DESPESAS}**.\n'
          '{OBSERVACOES}',
    ),
    CongregationDocTemplate(
      id: 'builtin_cartaAgradecimentoDoador',
      title: 'Carta de Agradecimento ao Doador',
      sectionRef: '§ 16, § 50.6',
      targetSlotKey: 'cartas_agradecimento',
      targetScope: AccountFolderScope.currentMonth,
      referenceSubject: 'Agradecimento por Donativo Voluntário',
      recipientLine: '{DOADOR}',
      isBuiltIn: true,
      bodyMarkup:
          'Prezado(a) **{DOADOR}**,\n\n'
          'Agradecemos sinceramente pelo seu donativo voluntário no valor de **{VALOR_DOADOR}**, recebido pela Congregação **{CONGREGACAO}** em **{DATA}**. Seu apoio generoso contribui diretamente para promover os interesses do Reino e suprir as necessidades da congregação local.\n\n'
          'Conforme orientação das *Instruções para as Contas da Congregação* (S-27b § 16), uma cópia desta carta é arquivada na pasta do Arquivo Corrente do mês de **{MES}**.\n'
          '{OBSERVACOES}',
    ),
    CongregationDocTemplate(
      id: 'builtin_termoAuditoriaS25b',
      title: 'Termo de Verificação Trimestral (S-25b)',
      sectionRef: '§§ 53–55',
      targetSlotKey: 's25b',
      targetScope: AccountFolderScope.currentMonth,
      referenceSubject: 'Verificação das Contas — {TRIMESTRE}',
      recipientLine: 'Pasta de Auditoria S-25b',
      isBuiltIn: true,
      bodyMarkup:
          'Declaramos que a verificação trimestral das contas da Congregação **{CONGREGACAO}** referente ao período de **{TRIMESTRE}** foi realizada em conformidade com o formulário **S-25b** e as orientações S-27b §§ 53–55.\n\n'
          '- **Irmão designado para a auditoria (§ 53):** {AUDITOR}\n'
          '- **Secretário:** {SECRETARIO}\n'
          '- **Servo de Contas:** {SERVO_CONTAS}\n'
          '- **Segregação confirmada:** auditor distinto do Secretário, do Servo de Contas e do auditor do trimestre anterior.\n'
          '- **Anúncio padrão (§ 54):** "Gostaríamos de informar que a auditoria das contas da congregação do período de {TRIMESTRE} foi feita."\n'
          '- **Pós-auditoria (§ 55):** cópias S-24 destinadas à destruição serão descartadas com segurança após a conclusão.\n'
          '{OBSERVACOES}',
    ),
    CongregationDocTemplate(
      id: 'builtin_resolucaoUnicaDespesa',
      title: 'Resolução Única (Despesa / Transferência)',
      sectionRef: '§ 21, Ap. F § 2',
      targetSlotKey: 'despesas',
      targetScope: AccountFolderScope.currentMonth,
      referenceSubject: 'Resolução Única — {MES}',
      recipientLine: 'Pasta de Despesas ({MES})',
      isBuiltIn: true,
      bodyMarkup:
          'Em **{DATA}**, a Congregação **{CONGREGACAO}** aprovou por resolução única a seguinte despesa/transferência extraordinária:\n\n'
          '- **Descrição / Finalidade:** [Descrever o serviço, compra ou remessa especial]\n'
          '- **Valor aprovado:** [R\$ 0,00]\n'
          '- **Origem dos recursos:** Fundos locais da congregação / Fundos mantidos em Betel\n\n'
          'Uma cópia assinada desta resolução deve ser arquivada junto ao comprovante de pagamento na pasta **Despesas** de **{MES}** (S-27b § 21).\n'
          '{OBSERVACOES}',
    ),
    CongregationDocTemplate(
      id: 'builtin_aprovacaoFrequenciaDepositos',
      title: 'Aprovação de Frequência de Depósitos',
      sectionRef: '§ 14, § 51.5',
      targetSlotKey: 'aprovacao_depositos',
      targetScope: AccountFolderScope.permanent,
      referenceSubject: 'Frequência de Depósitos Bancários (S-27b § 14)',
      recipientLine: 'Pasta de Aprovações Permanentes',
      isBuiltIn: true,
      bodyMarkup:
          'O Corpo de Anciãos da Congregação **{CONGREGACAO}** aprova que os depósitos bancários dos donativos em espécie sejam realizados com frequência inferior à semanal, respeitando o mínimo obrigatório de **pelo menos um depósito por mês** (sem misturar meses diferentes).\n\n'
          '- **Frequência aprovada:** [Quinzenal / Mensal]\n'
          '- **Motivo / Circunstância local:** [Ex.: distância até a agência bancária]\n'
          '- **Vigência:** Ano de serviço de **{ANO_SERVICO}** (revisar anualmente)\n'
          '{OBSERVACOES}',
    ),
    CongregationDocTemplate(
      id: 'builtin_limiteCoordenador',
      title: 'Limite do Coordenador (Não Rotineiras)',
      sectionRef: '§ 20.3, § 51.6',
      targetSlotKey: 'limite_coordenador_cfsr',
      targetScope: AccountFolderScope.permanent,
      referenceSubject: 'Limite para Despesas Não Rotineiras (§ 20.3)',
      recipientLine: 'Pasta de Aprovações Permanentes',
      isBuiltIn: true,
      bodyMarkup:
          'Conforme as orientações do **S-27b § 20.3**, o Corpo de Anciãos da Congregação **{CONGREGACAO}** autoriza o Coordenador do Corpo de Anciãos (**{COORDENADOR}**) a aprovar despesas não rotineiras até o limite máximo de **{LIMITE_COORDENADOR}** por despesa, sem necessidade de prévia votação de todo o corpo.\n\n'
          'Todas as despesas continuarão devidamente documentadas, submetidas à conferência do Servo de Contas (**{SERVO_CONTAS}**) e arquivadas na pasta **Despesas** do respectivo mês.\n'
          '{OBSERVACOES}',
    ),
    CongregationDocTemplate(
      id: 'builtin_acordoEletronico',
      title: 'Acordo de Transferência / Débito Automático',
      sectionRef: '§ 51.4, Ap. E § 5',
      targetSlotKey: 'acordos_eletronicos',
      targetScope: AccountFolderScope.permanent,
      referenceSubject: 'Autorização de Débito / Transferência Recorrente',
      recipientLine: 'Pasta de Aprovações Permanentes',
      isBuiltIn: true,
      bodyMarkup:
          'O Corpo de Anciãos da Congregação **{CONGREGACAO}** registra e aprova o seguinte acordo de pagamento eletrônico recorrente / débito automático / PIX automático, conforme **S-27b § 51.4** e **Apêndice E § 5**:\n\n'
          '- **Beneficiário / Fornecedor:** [Nome da empresa / concessionária]\n'
          '- **Serviço:** [Energia / Água / Internet / Outro]\n'
          '- **Modalidade:** [Débito automático / PIX automático / Transferência agendada]\n'
          '- **Data da aprovação:** {DATA}\n'
          '{OBSERVACOES}',
    ),
    CongregationDocTemplate(
      id: 'builtin_aprovacaoDonativoEspecieCfsr',
      title: 'Aprovação Donativo em Espécie / CFSR',
      sectionRef: 'Ap. C § 3, § 51.6',
      targetSlotKey: 'limite_coordenador_cfsr',
      targetScope: AccountFolderScope.permanent,
      referenceSubject: 'Aprovação — Donativo em Espécie / Acordo CFSR',
      recipientLine: 'Pasta de Aprovações Permanentes',
      isBuiltIn: true,
      bodyMarkup:
          'O Corpo de Anciãos da Congregação **{CONGREGACAO}** registra formalmente a aprovação prevista no **S-27b Apêndice C § 3** / **§ 51.6** referente ao lançamento de donativo em espécie como despesa ou acordo com a Comissão de Funcionamento do Salão do Reino (CFSR).\n\n'
          '- **Descrição do acordo/autorização:** [Detalhar termos aprovados]\n'
          '- **Data da aprovação:** {DATA}\n'
          '- **Vigência:** Ano de serviço de **{ANO_SERVICO}**\n'
          '{OBSERVACOES}',
    ),
  ];

  /// Retorna todos os modelos disponíveis (10 embutidos com eventuais edições do usuário + personalizados).
  static List<CongregationDocTemplate> resolveAllTemplates(
    CongregationAccountsState state,
  ) {
    final defaults = defaultBuiltInTemplates();
    final out = <CongregationDocTemplate>[];
    for (final def in defaults) {
      final ov = state.templateOverridesJson[def.id];
      if (ov != null) {
        out.add(
          CongregationDocTemplate.fromJson(
            ov,
            isBuiltIn: true,
            isOverridden: true,
          ),
        );
      } else {
        out.add(def);
      }
    }
    for (final raw in state.customTemplatesJson) {
      final t = CongregationDocTemplate.fromJson(raw, isBuiltIn: false);
      if (t.id.isNotEmpty) out.add(t);
    }
    return out;
  }

  static CongregationLetterheadConfig resolveLetterhead(
    CongregationAccountsState state,
  ) {
    final profiles = resolveLetterheadProfiles(state);
    return profiles.first;
  }

  /// Lista independente de perfis de Timbre (migra automaticamente o legado `letterheadConfigJson`).
  static List<CongregationLetterheadConfig> resolveLetterheadProfiles(
    CongregationAccountsState state,
  ) {
    if (state.letterheadProfilesJson.isNotEmpty) {
      final parsed = state.letterheadProfilesJson
          .map((m) => CongregationLetterheadConfig.fromJson(m))
          .toList();
      if (parsed.isNotEmpty) return parsed;
    }
    return [CongregationLetterheadConfig.fromJson(state.letterheadConfigJson)];
  }

  static CongregationLetterheadConfig findLetterheadProfile(
    CongregationAccountsState state,
    String? profileId,
  ) {
    final list = resolveLetterheadProfiles(state);
    if (profileId != null && profileId.trim().isNotEmpty) {
      final hit = list.where((p) => p.id == profileId.trim()).firstOrNull;
      if (hit != null) return hit;
    }
    return list.first;
  }

  static String _applyPlaceholders(String raw, Map<String, String> values) {
    var out = raw;
    values.forEach((k, v) {
      out = out.replaceAll(k, v);
    });
    return out;
  }

  static Map<String, String> _buildPlaceholderMap({
    required CongregationAccountsState state,
    required HourglassCongregation congregation,
    required String targetMonthKey,
    String donorName = '',
    int donorAmountCents = 0,
    String auditorName = '',
    String quarterLabel = '',
    String customNotes = '',
    String? customDateBr,
  }) {
    final now = DateTime.now();
    final effectiveDate =
        (customDateBr != null && customDateBr.trim().isNotEmpty)
        ? customDateBr.trim()
        : _todayBr();
    final serviceYear = now.month >= 9 ? now.year + 1 : now.year;
    final congName = state.congregationName.trim().isNotEmpty
        ? state.congregationName.trim()
        : (congregation.name.trim().isNotEmpty
              ? congregation.name.trim()
              : '[Nome da Congregação]');
    final congNumber = state.congregationNumber.trim().isNotEmpty
        ? state.congregationNumber.trim()
        : (congregation.number != 0 ? congregation.number.toString() : '');
    final band = state.autoSaldoLimiteBand;
    final effQ = quarterLabel.trim().isNotEmpty
        ? quarterLabel.trim()
        : CongregationAccountsState.quarterForMonth(targetMonthKey).label;
    final notesLine = customNotes.trim().isNotEmpty
        ? '\n**Observações:** ${customNotes.trim()}'
        : '';

    return {
      '{CONGREGACAO}': congName,
      '{NUMERO}': congNumber.isEmpty ? '—' : congNumber,
      '{ENDERECO}': congregation.address.trim(),
      '{TELEFONE}': OfficialHeaderProfile.formatBrPhone(
        congregation.phone.trim(),
      ),
      '{EMAIL}': '',
      '{DATA}': effectiveDate,
      '{MES}': CongregationAccountsState.monthFullLabel(targetMonthKey),
      '{TRIMESTRE}': effQ,
      '{ANO_SERVICO}': '$serviceYear',
      '{VALOR_RESOLUCAO}': CongregationAccountsState.formatBrl(
        state.autoMonthlyResolutionCents,
      ),
      '{SALDO_LIMITE}': CongregationAccountsState.formatBrl(
        state.effectiveSaldoLimiteCents,
      ),
      '{MEDIA_MENSAL}': CongregationAccountsState.formatBrl(
        band.monthlyAverageCents,
      ),
      '{FAIXA_2X}': CongregationAccountsState.formatBrl(band.min2xCents),
      '{FAIXA_3X}': CongregationAccountsState.formatBrl(band.max3xCents),
      '{DESPESAS_12M}': CongregationAccountsState.formatBrl(
        band.expenses12mCents,
      ),
      '{AJUSTES_PREVISTOS}': CongregationAccountsState.formatBrl(
        band.expectedAdjustmentsCents,
      ),
      '{GRANDES_DESPESAS}': CongregationAccountsState.formatBrl(
        state.autoLargeExpensesCents,
      ),
      '{LIMITE_COORDENADOR}': CongregationAccountsState.formatBrl(
        state.coordinatorLimitCents,
      ),
      '{COORDENADOR}': state.coordinatorName.trim().isEmpty
          ? '_______________________'
          : state.coordinatorName.trim(),
      '{SECRETARIO}': state.autoSecretaryName.isEmpty
          ? '_______________________'
          : state.autoSecretaryName,
      '{SERVO_CONTAS}': state.autoAccountsServantName.isEmpty
          ? '_______________________'
          : state.autoAccountsServantName,
      '{APROVADOS}': state.approvedPayers.isEmpty
          ? '_______________________\n- _______________________'
          : state.approvedPayers.join('\n- '),
      '{AUDITOR}': auditorName.trim().isEmpty
          ? '_______________________'
          : auditorName.trim(),
      '{DOADOR}': donorName.trim().isEmpty
          ? 'Prezado(a) irmão(ã) / doador(a)'
          : donorName.trim(),
      '{VALOR_DOADOR}': CongregationAccountsState.formatBrl(donorAmountCents),
      '{OBSERVACOES}': notesLine,
    };
  }

  /// Gera PDF oficial usando **integralmente o motor de Cartas & Atas**
  /// (timbre configurável em 7 estilos, fontes offline com Unicode/Ticuna,
  /// cores personalizáveis, texto editável com placeholders e bloco de assinaturas idêntico!).
  static Future<Uint8List> generateFromSpec({
    required CongregationDocTemplate template,
    required CongregationLetterheadConfig letterhead,
    required CongregationAccountsState accountsState,
    required HourglassCongregation congregation,
    required String targetMonthKey,
    String donorName = '',
    int donorAmountCents = 0,
    String auditorName = '',
    String quarterLabel = '',
    String customNotes = '',
    String? customDateBr,
    bool includeSignatureVisuals = true,
    List<SignerSlot>? signersOverride,
    String? signatureGroupTitleOverride,
  }) async {
    final effectiveDate =
        (customDateBr != null && customDateBr.trim().isNotEmpty)
        ? customDateBr.trim()
        : _todayBr();
    final vars = _buildPlaceholderMap(
      state: accountsState,
      congregation: congregation,
      targetMonthKey: targetMonthKey,
      donorName: donorName,
      donorAmountCents: donorAmountCents,
      auditorName: auditorName,
      quarterLabel: quarterLabel,
      customNotes: customNotes,
      customDateBr: effectiveDate,
    );

    final rawBadgeVal = _applyPlaceholders(letterhead.badgeValue, vars).trim();
    final resolvedBadgeVal = rawBadgeVal == '—' ? '' : rawBadgeVal;

    final header = OfficialHeaderProfile(
      id: letterhead.id,
      label: letterhead.label,
      topSubtitle: _applyPlaceholders(letterhead.topSubtitle, vars),
      mainTitle: _applyPlaceholders(letterhead.mainTitle, vars),
      addressLine1: _applyPlaceholders(letterhead.addressLine1, vars),
      addressLine2: _applyPlaceholders(letterhead.addressLine2, vars),
      contactPhone: OfficialHeaderProfile.formatBrPhone(
        _applyPlaceholders(letterhead.contactPhone, vars),
      ),
      contactEmail: _applyPlaceholders(letterhead.contactEmail, vars),
      primaryColorHex: letterhead.primaryColorHex,
      accentColorHex: letterhead.accentColorHex,
      footerNote: _applyPlaceholders(letterhead.footerNote, vars),
      showPageNumbers: letterhead.showPageNumbers,
      badgeTitle: _applyPlaceholders(letterhead.badgeTitle, vars).trim(),
      badgeValue: resolvedBadgeVal,
      logoPngBase64: letterhead.logoPngBase64,
      logoExampleId: letterhead.logoExampleId,
    );

    final resolvedSigners =
        (signersOverride ?? template.signersOverride ?? letterhead.signers)
            .where((s) => s.name.trim().isNotEmpty || s.role.trim().isNotEmpty)
            .toList();

    final effectiveSigners =
        (resolvedSigners.isNotEmpty
                ? resolvedSigners
                : [
                    SignerSlot(
                      name: accountsState.coordinatorName.trim().isNotEmpty
                          ? accountsState.coordinatorName.trim()
                          : 'Coordenador',
                      role: 'Coordenador do Corpo de Anciãos',
                    ),
                    SignerSlot(
                      name: accountsState.autoSecretaryName.isNotEmpty
                          ? accountsState.autoSecretaryName
                          : 'Secretário',
                      role: 'Secretário',
                    ),
                  ])
            .map(
              (s) => includeSignatureVisuals
                  ? s
                  : s.copyWith(signaturePngBase64Override: 'BLANK'),
            )
            .toList();

    final groupTitle =
        signatureGroupTitleOverride ??
        template.signatureGroupTitleOverride ??
        letterhead.signatureGroupTitle;

    final now = DateTime.now();
    final doc = OfficialDocumentRecord(
      id: template.id,
      title: _applyPlaceholders(template.title, vars),
      docType: OfficialDocType.generalLetter,
      layoutStyleId: letterhead.layoutStyleId,
      fontSpec: letterhead.fontSpec,
      includeHeader: true,
      includeSignature: true,
      locationDate: effectiveDate,
      referenceSubject: _applyPlaceholders(
        template.referenceSubject.isNotEmpty
            ? template.referenceSubject
            : template.title,
        vars,
      ),
      recipientLine: _applyPlaceholders(template.recipientLine, vars),
      bodyMarkup: _applyPlaceholders(template.bodyMarkup, vars),
      createdAt: now,
      updatedAt: now,
    );

    return OfficialDocPdfGenerator.generatePdfBytes(
      doc: doc,
      header: header,
      signatureGroupTitle: _applyPlaceholders(groupTitle, vars),
      signers: effectiveSigners,
    );
  }

  /// Wrapper retrocompatível para chamadas antigas (agora delega ao motor Cartas & Atas!).
  static Future<Uint8List> generatePdf({
    required CongregationTemplateKind template,
    required CongregationLetterheadStyle style,
    required CongregationAccountsState accountsState,
    required HourglassCongregation congregation,
    required String targetMonthKey,
    Uint8List? bodyOfEldersSignaturePng,
    Uint8List? secretarySignaturePng,
    String donorName = '',
    int donorAmountCents = 0,
    String auditorName = '',
    String quarterLabel = '',
    String customNotes = '',
  }) async {
    final all = resolveAllTemplates(accountsState);
    final spec =
        all.where((t) => t.id == template.id).firstOrNull ??
        defaultBuiltInTemplates().first;
    final lh = resolveLetterhead(accountsState).copyWith(
      layoutStyleId: style.mappedLayout.id,
      primaryColorHex: style.primaryHex,
      accentColorHex: style.accentHex,
    );
    final signers = <SignerSlot>[
      SignerSlot(
        name: accountsState.coordinatorName.trim().isNotEmpty
            ? accountsState.coordinatorName.trim()
            : 'Coordenador',
        role: 'Coordenador do Corpo de Anciãos',
        signaturePngBase64Override:
            bodyOfEldersSignaturePng != null &&
                bodyOfEldersSignaturePng.isNotEmpty
            ? base64Encode(bodyOfEldersSignaturePng)
            : null,
      ),
      SignerSlot(
        name: accountsState.autoSecretaryName.isNotEmpty
            ? accountsState.autoSecretaryName
            : 'Secretário',
        role: 'Secretário',
        signaturePngBase64Override:
            secretarySignaturePng != null && secretarySignaturePng.isNotEmpty
            ? base64Encode(secretarySignaturePng)
            : null,
      ),
    ];
    return generateFromSpec(
      template: spec,
      letterhead: lh,
      accountsState: accountsState,
      congregation: congregation,
      targetMonthKey: targetMonthKey,
      donorName: donorName,
      donorAmountCents: donorAmountCents,
      auditorName: auditorName,
      quarterLabel: quarterLabel,
      customNotes: customNotes,
      signersOverride: signers,
    );
  }
}
