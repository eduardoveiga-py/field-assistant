import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'congregation_accounts_models.dart';
import 'hourglass_models.dart';

/// Estilo visual do timbre (cabeçalho oficial) dos documentos da congregação.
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
}

/// Os 5 modelos oficiais de documentos com timbre e assinatura do Corpo de Anciãos.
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
}

/// Gerador de PDFs oficiais com 5 estilos de timbre da congregação e assinatura do Corpo de Anciãos.
class CongregationOfficialTemplates {
  CongregationOfficialTemplates._();

  static String _asciiSafe(String raw) => raw
      .replaceAll('—', '-')
      .replaceAll('–', '-')
      .replaceAll('•', '*')
      .replaceAll('“', '"')
      .replaceAll('”', '"')
      .replaceAll('‘', "'")
      .replaceAll('’', "'")
      .replaceAll('→', '->')
      .replaceAll('×', 'x')
      .replaceAll('✓', 'OK');

  static String _todayBr() {
    final n = DateTime.now();
    return '${n.day.toString().padLeft(2, '0')}/${n.month.toString().padLeft(2, '0')}/${n.year}';
  }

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
    final primary = PdfColor.fromInt(style.primaryArgb);
    final accent = PdfColor.fromInt(style.accentArgb);
    final congName = accountsState.congregationName.trim().isNotEmpty
        ? accountsState.congregationName.trim()
        : (congregation.name.trim().isNotEmpty
              ? congregation.name.trim()
              : '[Nome da Congregação]');
    final congNumber = accountsState.congregationNumber.trim().isNotEmpty
        ? accountsState.congregationNumber.trim()
        : (congregation.number != 0 ? congregation.number.toString() : '');
    final congAddress = congregation.address.trim();
    final congPhone = congregation.phone.trim();
    final now = DateTime.now();
    final serviceYear = now.month >= 9 ? now.year + 1 : now.year;

    final bodyWidgets = _buildTemplateBody(
      template: template,
      state: accountsState,
      congName: congName,
      serviceYear: serviceYear,
      primary: primary,
      accent: accent,
      donorName: donorName,
      donorAmountCents: donorAmountCents,
      auditorName: auditorName,
      quarterLabel: quarterLabel.isNotEmpty
          ? quarterLabel
          : CongregationAccountsState.quarterForMonth(targetMonthKey).label,
      customNotes: customNotes,
    );

    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(40, 34, 40, 34),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            _buildLetterhead(
              style: style,
              primary: primary,
              accent: accent,
              congName: congName,
              congNumber: congNumber,
              address: congAddress,
              phone: congPhone,
              docTitle: template.title,
              sectionRef: template.sectionRef,
            ),
            pw.SizedBox(height: 22),
            ...bodyWidgets,
            pw.Spacer(),
            _buildSignaturesBlock(
              primary: primary,
              coordinatorName: accountsState.coordinatorName,
              secretaryName: accountsState.secretaryName,
              bodySigPng: bodyOfEldersSignaturePng,
              secSigPng: secretarySignaturePng,
            ),
            pw.SizedBox(height: 12),
            pw.Divider(color: PdfColors.grey300, thickness: 0.6),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  _asciiSafe(
                    'Congregacao $congName${congNumber.isNotEmpty ? ' ($congNumber)' : ''}',
                  ),
                  style: const pw.TextStyle(
                    fontSize: 8.5,
                    color: PdfColors.grey600,
                  ),
                ),
                pw.Text(
                  _asciiSafe('Emitido em ${_todayBr()} - S-27b-T Ba'),
                  style: const pw.TextStyle(
                    fontSize: 8.5,
                    color: PdfColors.grey600,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    return doc.save();
  }

  static pw.Widget _buildLetterhead({
    required CongregationLetterheadStyle style,
    required PdfColor primary,
    required PdfColor accent,
    required String congName,
    required String congNumber,
    required String address,
    required String phone,
    required String docTitle,
    required String sectionRef,
  }) {
    final fullTitle = _asciiSafe(
      'CONGREGACAO ${congName.toUpperCase()}'
      '${congNumber.isNotEmpty ? '  |  Nº $congNumber' : ''}',
    );
    final contactLine = _asciiSafe(
      [
        if (address.isNotEmpty) address,
        if (phone.isNotEmpty) 'Tel: $phone',
      ].join('  *  '),
    );

    switch (style) {
      case CongregationLetterheadStyle.institucionalAzul:
      case CongregationLetterheadStyle.verdeSereno:
      case CongregationLetterheadStyle.borgonhaFormal:
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 14,
              ),
              decoration: pw.BoxDecoration(
                color: primary,
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'TESTEMUNHAS DE JEOVA - DOCUMENTO ADMINISTRATIVO',
                    style: const pw.TextStyle(
                      fontSize: 8.5,
                      color: PdfColors.grey200,
                      letterSpacing: 1.0,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    fullTitle,
                    style: pw.TextStyle(
                      fontSize: 15,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.white,
                    ),
                  ),
                  if (contactLine.isNotEmpty) ...[
                    pw.SizedBox(height: 2),
                    pw.Text(
                      contactLine,
                      style: const pw.TextStyle(
                        fontSize: 9,
                        color: PdfColors.grey200,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            pw.Container(height: 3, color: accent),
            pw.SizedBox(height: 12),
            pw.Text(
              _asciiSafe(docTitle),
              style: pw.TextStyle(
                fontSize: 14,
                fontWeight: pw.FontWeight.bold,
                color: primary,
              ),
            ),
            pw.Text(
              _asciiSafe('Base normativa: S-27b-T Ba ($sectionRef)'),
              style: const pw.TextStyle(
                fontSize: 9.5,
                color: PdfColors.grey700,
              ),
            ),
          ],
        );

      case CongregationLetterheadStyle.executivoMinimalista:
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Container(width: 5, height: 42, color: primary),
                pw.SizedBox(width: 10),
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        fullTitle,
                        style: pw.TextStyle(
                          fontSize: 14.5,
                          fontWeight: pw.FontWeight.bold,
                          color: primary,
                        ),
                      ),
                      if (contactLine.isNotEmpty)
                        pw.Text(
                          contactLine,
                          style: const pw.TextStyle(
                            fontSize: 9,
                            color: PdfColors.grey700,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 10),
            pw.Divider(color: primary, thickness: 1.2),
            pw.SizedBox(height: 8),
            pw.Text(
              _asciiSafe(docTitle.toUpperCase()),
              style: pw.TextStyle(
                fontSize: 12.5,
                fontWeight: pw.FontWeight.bold,
                color: accent,
                letterSpacing: 0.6,
              ),
            ),
            pw.Text(
              _asciiSafe('Ref.: Instrucoes para as Contas (S-27b $sectionRef)'),
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
            ),
          ],
        );

      case CongregationLetterheadStyle.editorialClassico:
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Divider(color: primary, thickness: 2.0),
            pw.SizedBox(height: 6),
            pw.Text(
              fullTitle,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                fontSize: 15,
                fontWeight: pw.FontWeight.bold,
                color: primary,
                letterSpacing: 0.5,
              ),
            ),
            if (contactLine.isNotEmpty)
              pw.Text(
                contactLine,
                textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(
                  fontSize: 9,
                  color: PdfColors.grey700,
                ),
              ),
            pw.SizedBox(height: 6),
            pw.Divider(color: accent, thickness: 0.9),
            pw.SizedBox(height: 10),
            pw.Text(
              _asciiSafe(docTitle),
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                fontSize: 13.5,
                fontWeight: pw.FontWeight.bold,
                color: primary,
              ),
            ),
            pw.Text(
              _asciiSafe('Instrucoes S-27b-T Ba ($sectionRef)'),
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
            ),
          ],
        );
    }
  }

  static List<pw.Widget> _buildTemplateBody({
    required CongregationTemplateKind template,
    required CongregationAccountsState state,
    required String congName,
    required int serviceYear,
    required PdfColor primary,
    required PdfColor accent,
    required String donorName,
    required int donorAmountCents,
    required String auditorName,
    required String quarterLabel,
    required String customNotes,
  }) {
    final pStyle = const pw.TextStyle(fontSize: 11.5, lineSpacing: 5);
    switch (template) {
      case CongregationTemplateKind.resolucaoObraMundial:
        final text = CongregationAccountsState.buildMonthlyResolutionText(
          congregationName: congName,
          monthlyAmountCents: state.monthlyWorldWorkResolutionCents,
          serviceYear: serviceYear,
        );
        return [
          pw.Text(_asciiSafe(text), style: pStyle),
          pw.SizedBox(height: 16),
          pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: accent, width: 0.8),
              borderRadius: pw.BorderRadius.circular(4),
              color: PdfColors.grey100,
            ),
            child: pw.Text(
              _asciiSafe(
                'Valor mensal aprovado: ${CongregationAccountsState.formatBrl(state.monthlyWorldWorkResolutionCents)}\n'
                'Ano de servico: $serviceYear\n'
                'Data da resolucao: ${_todayBr()}',
              ),
              style: const pw.TextStyle(fontSize: 10.5, lineSpacing: 4),
            ),
          ),
          if (customNotes.trim().isNotEmpty) ...[
            pw.SizedBox(height: 14),
            pw.Text(
              _asciiSafe('Observacoes: ${customNotes.trim()}'),
              style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
            ),
          ],
        ];

      case CongregationTemplateKind.listaAprovadosPagamento:
        final payers = state.approvedPayers;
        return [
          pw.Text(
            _asciiSafe(
              'O Corpo de Anciaos da Congregacao $congName aprova formalmente os irmaos abaixo relacionados '
              '(entre 2 e 5 irmaos) para autorizar e efetuar pagamentos das contas da congregacao, '
              'observando a segregacao de funcoes prevista no S-27b § 4 e § 20 (o Servo de Contas '
              'nao consta nesta lista):',
            ),
            style: pStyle,
          ),
          pw.SizedBox(height: 16),
          pw.TableHelper.fromTextArray(
            headerDecoration: pw.BoxDecoration(color: primary),
            headerStyle: pw.TextStyle(
              color: PdfColors.white,
              fontWeight: pw.FontWeight.bold,
              fontSize: 10.5,
            ),
            cellStyle: const pw.TextStyle(fontSize: 10.5),
            headers: const ['#', 'Nome Completo', 'Funcao / Assinatura'],
            data: payers.isEmpty
                ? [
                    ['1', '__________________________', '__________________'],
                    ['2', '__________________________', '__________________'],
                  ]
                : [
                    for (int i = 0; i < payers.length; i++)
                      [
                        '${i + 1}',
                        _asciiSafe(payers[i]),
                        'Aprovado p/ pagamento',
                      ],
                  ],
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            _asciiSafe(
              'Servo de Contas atual (NAO autorizado a aprovar/pagar): '
              '${state.accountsServantName.isEmpty ? "_______________________" : state.accountsServantName}',
            ),
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey800),
          ),
          if (state.coordinatorLimitCents > 0) ...[
            pw.SizedBox(height: 6),
            pw.Text(
              _asciiSafe(
                'Limite do Coordenador p/ despesas nao rotineiras (§ 20.3): '
                '${CongregationAccountsState.formatBrl(state.coordinatorLimitCents)}',
              ),
              style: const pw.TextStyle(fontSize: 10),
            ),
          ],
        ];

      case CongregationTemplateKind.aprovacaoSaldoLimite:
        final band = state.autoSaldoLimiteBand;
        final eff = state.effectiveSaldoLimiteCents;
        return [
          pw.Text(
            _asciiSafe(
              'A Comissao de Servico e o Corpo de Anciaos da Congregacao $congName definem, '
              'com base nas orientacoes de S-27b § 8, o Saldo Limite dos fundos da congregacao '
              'para o ano de servico de $serviceYear:',
            ),
            style: pStyle,
          ),
          pw.SizedBox(height: 14),
          pw.TableHelper.fromTextArray(
            headerDecoration: pw.BoxDecoration(color: primary),
            headerStyle: pw.TextStyle(
              color: PdfColors.white,
              fontWeight: pw.FontWeight.bold,
              fontSize: 10,
            ),
            cellStyle: const pw.TextStyle(fontSize: 10.5),
            headers: const ['Item do Calculo (§ 8)', 'Valor'],
            data: [
              [
                _asciiSafe('[A] Despesas regulares ultimos 12 meses (sem GP)'),
                CongregationAccountsState.formatBrl(band.expenses12mCents),
              ],
              [
                _asciiSafe('[B] Ajustes previstos para o proximo ano'),
                CongregationAccountsState.formatBrl(
                  band.expectedAdjustmentsCents,
                ),
              ],
              [
                _asciiSafe('[C] Media mensal = ([A] + [B]) / 12'),
                CongregationAccountsState.formatBrl(band.monthlyAverageCents),
              ],
              [
                _asciiSafe('Faixa oficial recomendada (2x a 3x [C])'),
                '${CongregationAccountsState.formatBrl(band.min2xCents)} a ${CongregationAccountsState.formatBrl(band.max3xCents)}',
              ],
              [
                _asciiSafe('SALDO LIMITE APROVADO'),
                CongregationAccountsState.formatBrl(eff),
              ],
            ],
          ),
          pw.SizedBox(height: 12),
          pw.Text(
            _asciiSafe(
              'Grandes despesas previstas (§ 10, controladas separadamente): '
              '${CongregationAccountsState.formatBrl(state.expectedLargeExpensesCents)}',
            ),
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          if (customNotes.trim().isNotEmpty) ...[
            pw.SizedBox(height: 10),
            pw.Text(
              _asciiSafe('Justificativa / Notas: ${customNotes.trim()}'),
              style: const pw.TextStyle(fontSize: 10),
            ),
          ],
        ];

      case CongregationTemplateKind.cartaAgradecimentoDoador:
        final dName = donorName.trim().isEmpty
            ? 'Prezado(a) irmao(a) / doador(a)'
            : donorName.trim();
        return [
          pw.Text(_asciiSafe('Data: ${_todayBr()}'), style: pStyle),
          pw.SizedBox(height: 12),
          pw.Text(_asciiSafe('$dName,'), style: pStyle),
          pw.SizedBox(height: 12),
          pw.Text(
            _asciiSafe(
              'Agradecemos sinceramente pelo seu donativo voluntario no valor de '
              '${CongregationAccountsState.formatBrl(donorAmountCents)}, '
              'recebido pela Congregacao $congName. Seu apoio generoso contribui '
              'diretamente para promover os interesses do Reino e suprir as necessidades '
              'da congregacao local.',
            ),
            style: pStyle,
          ),
          pw.SizedBox(height: 10),
          pw.Text(
            _asciiSafe(
              'Conforme orientacao das Instrucoes para as Contas da Congregacao (S-27b § 16), '
              'uma copia desta carta sera arquivada na pasta do Arquivo Corrente do mes.',
            ),
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          if (customNotes.trim().isNotEmpty) ...[
            pw.SizedBox(height: 10),
            pw.Text(
              _asciiSafe('Observacoes: ${customNotes.trim()}'),
              style: const pw.TextStyle(fontSize: 10),
            ),
          ],
        ];

      case CongregationTemplateKind.termoAuditoriaS25b:
        final aud = auditorName.trim().isEmpty
            ? '___________________________'
            : auditorName.trim();
        return [
          pw.Text(
            _asciiSafe(
              'Declaramos para os devidos fins que a verificacao/auditoria trimestral das '
              'contas da Congregacao $congName referente ao periodo de $quarterLabel foi '
              'realizada em conformidade com o formulario S-25b e as orientacoes S-27b §§ 53-55.',
            ),
            style: pStyle,
          ),
          pw.SizedBox(height: 14),
          pw.Bullet(
            text: _asciiSafe('Irmao auditor designado (§ 53): $aud'),
            style: const pw.TextStyle(fontSize: 10.5),
          ),
          pw.Bullet(
            text: _asciiSafe(
              'Segregacao confirmada: auditor diferente do Secretario (${state.secretaryName.isEmpty ? "—" : state.secretaryName}), '
              'do Servo de Contas (${state.accountsServantName.isEmpty ? "—" : state.accountsServantName}) '
              'e do auditor anterior.',
            ),
            style: const pw.TextStyle(fontSize: 10.5),
          ),
          pw.Bullet(
            text: _asciiSafe(
              'Anuncio padrao (§ 54): "${CongregationAccountsState.buildAuditAnnouncementText(periodLabel: quarterLabel)}"',
            ),
            style: const pw.TextStyle(fontSize: 10.5),
          ),
          pw.Bullet(
            text: _asciiSafe(
              'Pos-auditoria (§ 55): copias S-24 destinadas a destruicao serao descartadas com seguranca apos o termino.',
            ),
            style: const pw.TextStyle(fontSize: 10.5),
          ),
          if (customNotes.trim().isNotEmpty) ...[
            pw.SizedBox(height: 10),
            pw.Text(
              _asciiSafe('Notas da auditoria: ${customNotes.trim()}'),
              style: const pw.TextStyle(fontSize: 10),
            ),
          ],
        ];
    }
  }

  static pw.Widget _buildSignaturesBlock({
    required PdfColor primary,
    required String coordinatorName,
    required String secretaryName,
    Uint8List? bodySigPng,
    Uint8List? secSigPng,
  }) {
    pw.Widget sigSlot(String role, String name, Uint8List? png) {
      return pw.SizedBox(
        width: 220,
        child: pw.Column(
          children: [
            pw.SizedBox(
              height: 46,
              child: png != null && png.isNotEmpty
                  ? pw.Center(
                      child: pw.Image(
                        pw.MemoryImage(png),
                        fit: pw.BoxFit.contain,
                        height: 42,
                      ),
                    )
                  : pw.SizedBox.shrink(),
            ),
            pw.Container(height: 0.9, color: primary),
            pw.SizedBox(height: 4),
            pw.Text(
              _asciiSafe(role),
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: primary,
              ),
              textAlign: pw.TextAlign.center,
            ),
            if (name.trim().isNotEmpty)
              pw.Text(
                _asciiSafe(name.trim()),
                style: const pw.TextStyle(
                  fontSize: 8.5,
                  color: PdfColors.grey700,
                ),
              ),
          ],
        ),
      );
    }

    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        sigSlot('Corpo de Anciaos / Coordenador', coordinatorName, bodySigPng),
        sigSlot('Secretario', secretaryName, secSigPng),
      ],
    );
  }
}
