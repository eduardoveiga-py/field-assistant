import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_models.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_reminders.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_repository.dart';
import 'package:ministerio_pessoal/hourglass/congregation_official_templates.dart';
import 'package:ministerio_pessoal/hourglass/hourglass_models.dart';
import 'package:ministerio_pessoal/hourglass/pdf_text_extractor.dart';
import 'package:ministerio_pessoal/notifications/local_reminder_service.dart';
import 'package:ministerio_pessoal/official_docs/official_doc_models.dart';

void main() {
  test('defaultCurrentMonths returns 12 months back from today', () {
    final months = CongregationAccountsState.defaultCurrentMonths(
      DateTime(2026, 12, 25),
    );
    expect(months.length, 12);
    expect(months.first, '2026-12');
    expect(months.last, '2026-01');
  });

  test('buildStandardizedFileName produces simple human names without underscore overload', () {
    expect(
      CongregationAccountsState.buildStandardizedFileName(
        scope: AccountFolderScope.currentMonth,
        periodKey: '2026-11',
        slotKey: 's26',
        originalFileName: 'Scan_Aleatorio_123.PDF',
        sequenceNumber: 1,
        signed: true,
      ),
      'S-26 (assinado).pdf',
    );
    expect(
      CongregationAccountsState.buildStandardizedFileName(
        scope: AccountFolderScope.currentMonth,
        periodKey: '2026-11',
        slotKey: 'correspondencia_betel',
        originalFileName: 'carta.pdf',
        sequenceNumber: 1,
      ),
      'Carta de Agradecimento 01.pdf',
    );
    expect(
      CongregationAccountsState.buildStandardizedFileName(
        scope: AccountFolderScope.currentMonth,
        periodKey: '2026-11',
        slotKey: 'correspondencia_betel',
        originalFileName:
            'Extrato da Conta da Congregação em Betel - Novembro de 2026.pdf',
        sequenceNumber: 1,
      ),
      'Extrato da Conta da Congregação em Betel - Novembro 2026.pdf',
    );
    expect(
      CongregationAccountsState.buildStandardizedFileName(
        scope: AccountFolderScope.currentMonth,
        periodKey: '2026-11',
        slotKey: 'correspondencia_betel',
        originalFileName: 'Carta de Agradecimento - Novembro de 2026 – ATV.pdf',
        sequenceNumber: 1,
      ),
      'Carta de Agradecimento 01.pdf',
    );
    expect(
      CongregationAccountsState.buildStandardizedFileName(
        scope: AccountFolderScope.permanent,
        periodKey: 'permanent',
        slotKey: 'resolucao_mensal',
        originalFileName: 'resolucao.pdf',
        sequenceNumber: 2,
      ),
      'Resolução Anual 2.pdf',
    );
  });

  test(
    'CongregationBankReconciliation computes items 1..9 and Dec/2026+ Hub rule',
    () {
      expect(
        CongregationBankReconciliation.usesHubBalanceRemittanceRule('2026-11'),
        isFalse,
      );
      expect(
        CongregationBankReconciliation.usesHubBalanceRemittanceRule('2026-12'),
        isTrue,
      );
      const rec = CongregationBankReconciliation(
        filledDate: '01/12/2026',
        item1BankEndingBalanceCents: 149496, // R$ 1.494,96
        item2DepositsNotInStatementCents: 0,
        item3UnrecordedBankFeesCents: 0,
        item5PendingTransfers: [
          PendingReconciliationItem(
            reference: 'Betel #1234',
            amountCents: 23200,
          ),
          PendingReconciliationItem(
            reference: 'Despesa pend.',
            amountCents: 5000,
          ),
        ],
        confirmed: true,
      );
      expect(rec.item4Total1To3Cents, 149496);
      expect(rec.item6TotalPendingCents, 28200);
      // 1.494,96 - 282,00 = 1.212,96 (EXACT S-26 balance!)
      expect(rec.item9ReconciledBalanceCents, 121296);

      const ledger = CongregationMonthlyLedger(
        monthKey: '2026-11',
        saldoExtratoBancarioCents: 149496,
        saldoS26Cents: 121296,
        saldoS30Cents: 121296,
        reconciliation: rec,
      );
      final alerts = ledger.alerts(hasSignedBankStatement: true);
      expect(
        alerts.any((a) => a.contains('Divergência na conciliação')),
        isFalse,
      );
      expect(alerts.any((a) => a.contains('rubrica do Secretário')), isFalse);
    },
  );

  test(
    'S-30 is detected BEFORE S-26 even when instructions mention (S-26)',
    () {
      const s30Sample = '''
RELATORIO MENSAL DE CONTAS DA CONGREGACAO (S-30)
Instrucoes: arquivar junto com a Folha de Contas (S-26).
Congregacao Teste (99999) abril de 2026
Donativos para a congregacao (caixas de donativos) 154,00
Donativos para a congregacao (transferencias eletronicas) 55,98
Fundos de Betel 465,00
Juros bancarios 4,58
Resolucao de donativo mensal 51,00
Total das despesas da congregacao 514,00
Total de grandes despesas futuras 0,00
FUNDOS DA CONGREGACAO DISPONIVEIS NO FINAL DO MES 498,64
''';
      final parsed = PdfTextExtractor.parseAccountPdf(
        Uint8List(0),
        fileName: 'Relatorio.pdf',
        preExtractedText: s30Sample,
      );
      expect(parsed.detectedForm, 'S-30');
      expect(parsed.targetSlotKey, 's30');
      expect(parsed.saldoFinalCents, 49864);
      expect(parsed.donativosCongregacaoCents, 15400);
      expect(parsed.donativosEletronicosCents, 5598);
      expect(parsed.fundosBetelCents, 46500);
      expect(parsed.jurosRendimentosCents, 458);
      expect(parsed.despesasGeraisCents, 51400);
    },
  );

  test('autoSaldoLimiteBand calculates from monthlyLedgers excluding GP and supports manual override', () {
    final state = CongregationAccountsState(
      expectedAdjustmentsCents: 120000, // +1.200/yr
      monthlyLedgers: const {
        '2026-12': CongregationMonthlyLedger(
          monthKey: '2026-12',
          despesasGeraisCents: 100000, // R$ 1.000
          assembleiaEventosCents: 20000, // R$ 200
          grandesDespesasPrevistasCents: 500000, // GP excluded per § 10!
        ),
        '2026-11': CongregationMonthlyLedger(
          monthKey: '2026-11',
          despesasGeraisCents: 120000, // R$ 1.200
        ),
      },
    );
    final band = state.autoSaldoLimiteBand;
    expect(band.computedFromLedgers, isTrue);
    expect(band.monthsCountUsed, 2);
    // [A] = 1000 + 200 + 1200 = 2400 -> [A+B] = 3600 -> [C] = 300/month
    expect(band.expenses12mCents, 240000);
    expect(band.monthlyAverageCents, 30000);
    expect(band.min2xCents, 60000);
    expect(band.max3xCents, 90000);
    // Projeção anualizada (2/12 meses): 2400/2 * 12 = 14400 -> +1200 = 15600 -> /12 = 1300
    expect(band.projectedAnnualized12mCents, 1440000);
    expect(band.projectedMonthlyAverageCents, 130000);
    expect(band.projectedMin2xCents, 260000);
    expect(band.projectedMax3xCents, 390000);
    expect(state.effectiveSaldoLimiteCents, 60000);
    expect(state.autoExpenses12mCents, 240000);
    expect(state.autoLargeExpensesCents, 500000);
    expect(state.isLargeExpensesAutoInferred, isTrue);

    final withAuditFallback = state.copyWith(
      monthlyLedgers: {
        ...state.monthlyLedgers,
        '2026-12': state.monthlyLedgers['2026-12']!.copyWith(
          donativosObraMundialCents: 35000,
        ),
      },
      audits: const [
        CongregationQuarterAudit(
          quarterKey: '2026-09_2026-11',
          label: 'Set–Nov 2026',
          secretaryName: 'Carlos Secretário',
          accountsServantName: 'Pedro Servo',
        ),
      ],
    );
    expect(withAuditFallback.autoMonthlyResolutionCents, 35000);
    expect(withAuditFallback.isMonthlyResolutionAutoInferred, isTrue);
    expect(withAuditFallback.autoSecretaryName, 'Carlos Secretário');
    expect(withAuditFallback.autoAccountsServantName, 'Pedro Servo');

    final overridden = state.copyWith(manualSaldoLimiteOverrideCents: 150000);
    expect(overridden.effectiveSaldoLimiteCents, 150000);
  });

  test('monthly ledger alerts flag reconciliation, S-26 donations != 0, and > R\$ 30.000', () {
    const ledger = CongregationMonthlyLedger(
      monthKey: '2026-12',
      donativosObraMundialCents: 3500000,
      maiorDonativoEspecieCents: 3500000,
      saldoExtratoBancarioCents: 500000,
      saldoS26Cents: 490000,
      saldoS30Cents: 490000,
      diferencaDonativosS26Cents: 10000,
    );
    final alerts = ledger.alerts(approvedSaldoLimiteCents: 400000);
    expect(alerts.any((a) => a.contains('Divergência na conciliação')), isTrue);
    expect(alerts.any((a) => a.contains('R\$ 30.000,00')), isTrue);
    expect(alerts.any((a) => a.contains('deve ser R\$ 0,00')), isTrue);
    expect(alerts.any((a) => a.contains('acima do Saldo Limite')), isTrue);
  });

  test('official resolution and audit announcement texts match Appendix F § 1 and § 54', () {
    final res = CongregationAccountsState.buildMonthlyResolutionText(
      congregationName: 'Central',
      monthlyAmountCents: 35000,
      serviceYear: 2027,
    );
    expect(
      res,
      contains(
        'A congregação Central decidiu fazer um donativo mensal para a obra mundial',
      ),
    );
    expect(res, contains('R\$ 350,00'));
    expect(res, contains('ano de serviço de 2027'));
    expect(res, contains('Instruções para as Contas da Congregação (S-27b)'));

    final ann = CongregationAccountsState.buildAuditAnnouncementText(
      periodLabel: 'Set–Nov 2026',
    );
    expect(
      ann,
      'Gostaríamos de informar que a auditoria das contas da congregação do período de Set–Nov 2026 foi feita.',
    );
  });

  test('all 10 official document templates generate valid %PDF- bytes across styles', () async {
    const state = CongregationAccountsState(
      congregationName: 'Betânia',
      congregationNumber: '12345',
      coordinatorName: 'João Ancião',
      secretaryName: 'Carlos Secretário',
      accountsServantName: 'Pedro Servo',
      approvedPayers: ['Marcos', 'Lucas'],
      monthlyWorldWorkResolutionCents: 35000,
      expenses12mCents: 1200000,
    );
    const cong = HourglassCongregation(
      name: 'Betânia',
      number: 12345,
      address: 'Rua Principal, 100',
      phone: '(92) 99999-0000',
    );
    for (int i = 0; i < CongregationTemplateKind.values.length; i++) {
      final pdf = await CongregationOfficialTemplates.generatePdf(
        template: CongregationTemplateKind.values[i],
        style: CongregationLetterheadStyle
            .values[i % CongregationLetterheadStyle.values.length],
        accountsState: state,
        congregation: cong,
        targetMonthKey: '2026-11',
        donorName: 'Irmão Doador',
        donorAmountCents: 20000,
        auditorName: 'Paulo Auditor',
      );
      expect(ascii.decode(pdf.sublist(0, 5), allowInvalid: true), '%PDF-');
    }
  });

  test('repository auto-renames, registers E2EE knowledge_documents sync, keeps archived months visible, and exports ZIP', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    final repo = CongregationAccountsRepository(db: db);
    await repo.saveState(
      const CongregationAccountsState(
        congregationName: 'Betânia Teste',
        secretaryName: 'João Silva',
        accountsServantName: 'Pedro Souza',
        approvedPayers: ['Carlos', 'Pedro Souza'],
        expenses12mCents: 1200000,
      ),
    );

    final fakePdf = Uint8List.fromList(utf8.encode('%PDF-1.4\nfake\n'));
    final doc1 = await repo.addDocument(
      scope: AccountFolderScope.currentMonth,
      periodKey: '2026-11',
      slotKey: 's26',
      fileName: 'meu_arquivo_baguncado.pdf',
      mimeType: 'application/pdf',
      bytes: fakePdf,
      signed: true,
    );
    expect(doc1.fileName, 'S-26 (assinado).pdf');
    expect(doc1.originalFileName, 'meu_arquivo_baguncado.pdf');

    // Confirm E2EE knowledge_documents + sync_queue row created!
    final kd = await (db.select(
      db.knowledgeDocuments,
    )..where((t) => t.id.equals(doc1.id))).getSingleOrNull();
    expect(kd, isNotNull);
    expect(kd!.category, CongregationAccountsRepository.docCategory);
    final sq = await (db.select(
      db.syncQueue,
    )..where((t) => t.entityId.equals(doc1.id))).get();
    expect(sq, isNotEmpty);

    await repo.addDocument(
      scope: AccountFolderScope.permanent,
      periodKey: 'permanent',
      slotKey: 'resolucao_mensal',
      fileName: 'resolucao.pdf',
      mimeType: 'application/pdf',
      bytes: fakePdf,
    );

    // Archive month -> STAYS visible in Arquivo Corrente AND appears in Arquivo 7 anos!
    final moved = await repo.archiveMonthTo7Years('2026-11');
    expect(moved, 1);
    final archivedState = await repo.loadState();
    expect(archivedState.isMonthArchived('2026-11'), isTrue);
    expect(archivedState.docsForMonth('2026-11').length, 1);
    expect(archivedState.archivedServiceYears, contains('AS_2027'));

    // Export ZIP of archived month -> MUST STILL INCLUDE its files!
    final zipResult = await repo.exportAuditZipBytes(
      monthsFilter: ['2026-11'],
      includePermanent: true,
      fetchMissingFromCloud: false,
    );
    expect(zipResult.includedFiles, 2);
    expect(zipResult.missingBinaryFiles, isEmpty);

    final decoded = ZipDecoder().decodeBytes(zipResult.zipBytes);
    final paths = decoded.files.map((f) => f.name).toList();
    expect(paths, contains('00_RELATORIO_COMPLETUDE.txt'));
    expect(paths, contains('00_SHA256SUMS.txt'));
    final shaText = utf8.decode(decoded.findFile('00_SHA256SUMS.txt')!.content);
    expect(shaText, contains('HASH CONSOLIDADO DO PACOTE:'));
    expect(shaText, contains('S-26 (assinado).pdf'));
    expect(paths, contains('01 Arquivo Corrente/2026-11/S-26 (assinado).pdf'));
    expect(paths, contains('02 Aprovações Permanentes/Resolução Anual.pdf'));

    final restored = await repo.restoreMonthFromArchive('2026-11');
    expect(restored, 1);
    final restoredState = await repo.loadState();
    expect(restoredState.isMonthArchived('2026-11'), isFalse);
  });

  test(
    'PdfTextExtractor detects form type and extracts BRL amounts offline',
    () {
      final pdfSample = Uint8List.fromList(
        latin1.encode(
          '%PDF-1.4\n'
          'BT (Folha de Contas S-26) Tj '
          '(Obra mundial R\$ 350,00) Tj '
          '(Despesas gerais R\$ 1.245,80) Tj '
          '(Saldo final R\$ 2.500,00) Tj ET\n',
        ),
      );
      final parsed = PdfTextExtractor.parseAccountPdf(
        pdfSample,
        fileName: 'S-26_Nov.pdf',
      );
      expect(parsed.detectedForm, 'S-26');
      expect(parsed.donativosObraMundialCents, 35000);
      expect(parsed.despesasGeraisCents, 124580);
      expect(parsed.saldoFinalCents, 250000);
    },
  );

  test('PdfTextExtractor parses S-26 line-by-line symbols, TO-62, Resumo and detects month', () {
    const s26Text = '''
FOLHA DE CONTAS (S-26)
Congregacao Teste (99999) novembro de 2026
03 Rendimentos J 1,50
04 Rendimentos J 2,25
05 Compra material G 50,00
10 Obra mundial O 20,00
12 Congregacao C 80,00
12 Donativos depositados (caixas de donativos) D 100,00 100,00
15 Donativo eletronico CE 180,00
30 Para Betel - #123456 200,00
ENTRADAS
Saldo do mes anterior 0,00
ENTRADA 100,00 +
SAIDA 100,00 -
Total 0,00
CONTA
Saldo do mes anterior 500,00
Total 613,75
SALDO DISPONIVEL NO FINAL DO MES
613,75
''';
    final parsed = PdfTextExtractor.parseAccountPdf(
      Uint8List(0),
      fileName: 'S-26.pdf',
      preExtractedText: s26Text,
    );
    expect(parsed.detectedForm, 'S-26');
    expect(parsed.detectedMonthKey, '2026-11');
    expect(parsed.donativosObraMundialCents, 2000);
    expect(parsed.donativosCongregacaoCents, 8000);
    expect(parsed.donativosEletronicosCents, 18000);
    expect(parsed.depositosEspecieCents, 10000);
    expect(parsed.despesasGeraisCents, 5000);
    expect(parsed.jurosRendimentosCents, 375);
    expect(parsed.transferenciaBetelTo62Cents, 20000);
    expect(parsed.diferencaDonativosS26Cents, 0);
    expect(parsed.saldoFinalCents, 61375);
  });

  test('CongregationAccountsReminders builds valid recurring .ics and schedules local reminders', () async {
    final ics = CongregationAccountsReminders.buildIcsCalendar(
      congregationName: 'Betânia',
      referenceNow: DateTime(2026, 12, 10),
    );
    expect(ics, contains('BEGIN:VCALENDAR'));
    expect(ics, contains('RRULE:FREQ=MONTHLY;BYMONTHDAY=6'));
    expect(ics, contains('RRULE:FREQ=MONTHLY;BYMONTHDAY=25'));
    expect(ics, contains('RRULE:FREQ=YEARLY;BYMONTH=2,5,8,11;BYMONTHDAY=28'));
    expect(ics, contains('END:VCALENDAR'));

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final svc = LocalReminderService(db: db);
    final count =
        await CongregationAccountsReminders.scheduleUpcomingLocalReminders(
          svc,
          now: DateTime(2026, 12, 10),
        );
    expect(count, 3);
    final stored = await svc.getAllReminders();
    expect(stored.length, 3);
  });

  test('effective12Months anchors on latest closed month (Dez/2025..Nov/2026) when current month is empty', () {
    final ledgers = <String, CongregationMonthlyLedger>{
      for (final mk in [
        '2025-12',
        '2026-01',
        '2026-02',
        '2026-03',
        '2026-04',
        '2026-05',
        '2026-06',
        '2026-07',
        '2026-08',
        '2026-09',
        '2026-10',
        '2026-11',
      ])
        mk: CongregationMonthlyLedger(
          monthKey: mk,
          despesasGeraisCents: mk == '2026-10' ? 120000 : 70000,
          donativosObraMundialCents: 15000,
          resolucaoMensalCents: 5200,
        ),
    };
    final state = CongregationAccountsState(monthlyLedgers: ledgers);
    final months = state.effective12Months;
    expect(months.length, 12);
    expect(months.first, '2026-11');
    expect(months.last, '2025-12');

    final band = state.autoSaldoLimiteBand;
    expect(band.computedFromLedgers, isTrue);
    expect(band.monthsCountUsed, 12);
    // 11 * 700 + 1200 = 8900 -> /12 = 741.67
    expect(band.expenses12mCents, 890000);
    expect(band.monthlyAverageCents, 74167);
    expect(band.min2xCents, 148334);
    expect(band.max3xCents, 222501);
    expect(
      band.suggestedSaldoLimiteCents,
      inInclusiveRange(band.min2xCents, band.max3xCents),
    );
    expect(band.suggestedMultiplier, inInclusiveRange(2.0, 3.0));
    expect(state.autoMonthlyResolutionCents, 5200);
  });

  test('SaldoLimiteBand suggests higher reserve for volatile expenses than stable ones', () {
    final stable = CongregationAccountsState.computeSaldoLimiteBand(
      expenses12mCents: 1200000,
      monthlyExpensesCents: List.filled(12, 100000),
    );
    final volatile = CongregationAccountsState.computeSaldoLimiteBand(
      expenses12mCents: 1200000,
      monthlyExpensesCents: const [
        30000,
        30000,
        40000,
        40000,
        50000,
        50000,
        60000,
        70000,
        150000,
        180000,
        240000,
        260000,
      ],
    );
    expect(stable.monthlyAverageCents, 100000);
    expect(stable.suggestedSaldoLimiteCents, inInclusiveRange(200000, 300000));
    expect(
      volatile.suggestedSaldoLimiteCents,
      inInclusiveRange(200000, 300000),
    );
    expect(
      volatile.suggestedMultiplier,
      greaterThan(stable.suggestedMultiplier),
    );
    expect(
      volatile.suggestedSaldoLimiteCents,
      greaterThan(stable.suggestedSaldoLimiteCents),
    );
    expect(
      stable.balanceStatusLabel(250000),
      contains('Dentro da faixa oficial'),
    );
    expect(stable.balanceStatusLabel(150000), contains('Abaixo do mínimo'));
    expect(stable.balanceStatusLabel(350000), contains('Acima do máximo'));
  });

  test('S-30 separates world work box donations from monthly resolution', () {
    const s30Sample = '''
RELATORIO MENSAL DE CONTAS DA CONGREGACAO (S-30)
Congregacao Teste (99999) outubro de 2026
Donativos para a obra mundial (caixas de donativos) 185,50
Donativos para a congregacao (caixas de donativos) 240,00
Donativos para a congregacao (transferencias eletronicas) 80,00
Resolucao de donativo mensal 52,00
Total das despesas da congregacao 620,00
FUNDOS DA CONGREGACAO DISPONIVEIS NO FINAL DO MES 1.100,00
''';
    final parsed = PdfTextExtractor.parseAccountPdf(
      Uint8List(0),
      fileName: 'S-30.pdf',
      preExtractedText: s30Sample,
    );
    expect(parsed.detectedForm, 'S-30');
    expect(parsed.donativosObraMundialCents, 18550);
    expect(parsed.resolucaoMensalCents, 5200);
    expect(parsed.donativosCongregacaoCents, 24000);
    expect(parsed.donativosEletronicosCents, 8000);
    expect(parsed.saldoFinalCents, 110000);
  });

  test('detectConfrontoPageIndex handles 2-page, 3-page October S-26 and empty fallback to last page', () {
    final det2 = PdfTextExtractor.detectConfrontoPageIndex(const [
      'FOLHA DE CONTAS (S-26)\nSaldo disponível no final do mês 1.000,00',
      'CONFRONTO — CONTA BANCÁRIA\n1. Saldo final que aparece no extrato\n9. Saldo após confronto',
    ]);
    expect(det2.detectedByText, isTrue);
    expect(det2.pageIndex, 1);

    final det3 = PdfTextExtractor.detectConfrontoPageIndex(const [
      'FOLHA DE CONTAS (S-26) pagina 1 lançamentos',
      'FOLHA DE CONTAS (S-26) continuação\nSaldo disponível no final do mês 1.000,00',
      'CONFRONTO — CONTA BANCÁRIA\n1. Saldo final que aparece no extrato\n2. Depósitos que não aparecem\n9. Saldo após confronto',
    ]);
    expect(det3.detectedByText, isTrue);
    expect(det3.pageIndex, 2);

    final detFallback = PdfTextExtractor.detectConfrontoPageIndex(const [
      '',
      '',
      '',
    ]);
    expect(detFallback.detectedByText, isFalse);
    expect(detFallback.pageIndex, 2); // default to last page!
  });

  test('CongregationMonthlyLedger.fromJson is backward compatible when resolucaoMensalCents is absent', () {
    final ledger = CongregationMonthlyLedger.fromJson(const {
      'monthKey': '2026-10',
      'donativosObraMundialCents': 12300,
    });
    expect(ledger.donativosObraMundialCents, 12300);
    expect(ledger.resolucaoMensalCents, 0);
  });

  test('officialCurrentArchiveMonths follows S-27b (last quarter + unaudited months)', () {
    // Dez/2026 -> Set, Out, Nov (último trimestre) + Dez = 4 meses
    final dec = CongregationAccountsState.officialCurrentArchiveMonths(
      DateTime(2026, 12, 26),
    );
    expect(dec, ['2026-12', '2026-11', '2026-10', '2026-09']);

    // Jan/2027 -> Set..Nov + Dez, Jan = 5 meses
    final jan = CongregationAccountsState.officialCurrentArchiveMonths(
      DateTime(2027, 1, 15),
    );
    expect(jan, ['2027-01', '2026-12', '2026-11', '2026-10', '2026-09']);

    // Fev/2027 -> Set..Nov + Dez, Jan, Fev = 6 meses
    final feb = CongregationAccountsState.officialCurrentArchiveMonths(
      DateTime(2027, 2, 20),
    );
    expect(feb.length, 6);
    expect(feb.first, '2027-02');
    expect(feb.last, '2026-09');

    // Mar/2027 -> Dez..Fev + Mar = 4 meses
    final mar = CongregationAccountsState.officialCurrentArchiveMonths(
      DateTime(2027, 3, 5),
    );
    expect(mar, ['2027-03', '2027-02', '2027-01', '2026-12']);
  });

  test('lastDayOfMonthBr handles 28, 29 (leap year), 30 and 31 days', () {
    expect(
      CongregationBankReconciliation.lastDayOfMonthBr('2026-10'),
      '31/10/2026',
    );
    expect(
      CongregationBankReconciliation.lastDayOfMonthBr('2026-11'),
      '30/11/2026',
    );
    expect(
      CongregationBankReconciliation.lastDayOfMonthBr('2026-02'),
      '28/02/2026',
    );
    expect(
      CongregationBankReconciliation.lastDayOfMonthBr('2024-02'),
      '29/02/2024',
    );
  });

  test('repository preserves clean original S-26 bytes for lossless Confronto re-editing', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = CongregationAccountsRepository(db: db);
    final cleanBytes = Uint8List.fromList(utf8.encode('%PDF-1.4\nclean\n'));
    final stampedV1 = Uint8List.fromList(utf8.encode('%PDF-1.4\nstamped1\n'));
    final stampedV2 = Uint8List.fromList(utf8.encode('%PDF-1.4\nstamped2\n'));

    final doc = await repo.addDocument(
      scope: AccountFolderScope.currentMonth,
      periodKey: '2026-10',
      slotKey: 's26',
      fileName: 'S-26.pdf',
      mimeType: 'application/pdf',
      bytes: cleanBytes,
    );
    // First stamp preserves clean original
    await repo.preserveOriginalBytesIfMissing(doc.id, cleanBytes);
    await repo.replaceDocumentBytes(
      docId: doc.id,
      newBytes: stampedV1,
      newFileName: 'S-26 (Confronto).pdf',
    );
    // Second stamp must NOT overwrite clean original
    await repo.preserveOriginalBytesIfMissing(doc.id, stampedV1);
    await repo.replaceDocumentBytes(
      docId: doc.id,
      newBytes: stampedV2,
      newFileName: 'S-26 (Confronto).pdf',
    );

    expect(await repo.loadOriginalBytes(doc.id), cleanBytes);
    expect(await repo.loadDocumentBytes(doc.id), stampedV2);

    final restored = await repo.restoreOriginalDocumentBytes(doc.id);
    expect(restored, isTrue);
    expect(await repo.loadDocumentBytes(doc.id), cleanBytes);
    final st = await repo.loadState();
    expect(st.documents.firstWhere((d) => d.id == doc.id).fileName, 'S-26.pdf');
  });

  test('all 10 built-in S-27b templates and custom template generate valid PDFs via Cartas & Atas engine', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const state = CongregationAccountsState(
      congregationName: 'Betânia',
      congregationNumber: '12345',
      coordinatorName: 'João Ancião',
      secretaryName: 'Carlos Secretário',
      accountsServantName: 'Pedro Servo',
      approvedPayers: ['Marcos', 'Lucas'],
      monthlyWorldWorkResolutionCents: 35000,
      expenses12mCents: 1200000,
    );
    const cong = HourglassCongregation(
      name: 'Betânia',
      number: 12345,
      address: 'Rua Principal, 100',
      phone: '(92) 99999-0000',
    );

    final all = CongregationOfficialTemplates.resolveAllTemplates(state);
    expect(all.length, 10);

    final custom = const CongregationDocTemplate(
      id: 'custom_test_1',
      title: 'Declaração Personalizada',
      sectionRef: 'Extra',
      targetSlotKey: 'despesas',
      targetScope: AccountFolderScope.currentMonth,
      bodyMarkup: 'A congregação **{CONGREGACAO}** declara em {DATA}.',
    );
    final lh = const CongregationLetterheadConfig(
      layoutStyleId: 'diplomatic_gold',
      primaryColorHex: '#0F294A',
      accentColorHex: '#B4832E',
      bodyFontId: 'noto_sans',
      signatureFontId: 'great_vibes',
      signatureGroupTitle: 'Pelo Corpo de Anciãos,',
    );

    final pdfBytes = await CongregationOfficialTemplates.generateFromSpec(
      template: custom,
      letterhead: lh,
      accountsState: state,
      congregation: cong,
      targetMonthKey: '2026-12',
    );
    expect(ascii.decode(pdfBytes.sublist(0, 5), allowInvalid: true), '%PDF-');
  });

  test('TO-62 parser extracts date, confirmation ref, amount and evaluates day-6 deadline', () {
    const sample = '''
REGISTRO DE TRANSFERENCIA DE FUNDOS (TO-62)
Confirmacao #9876543
Data: 04/12/2026
Valor transferido R\$ 420,50
''';
    final parsed = PdfTextExtractor.parseAccountPdf(
      Uint8List(0),
      fileName: 'TO-62.pdf',
      preExtractedText: sample,
    );
    expect(parsed.detectedForm, 'TO-62');
    expect(parsed.detectedMonthKey, '2026-11');
    expect(parsed.to62DateBr, '04/12/2026');
    expect(parsed.to62ConfirmationRef, '#9876543');
    expect(parsed.transferenciaBetelTo62Cents, 42050);

    final merged = parsed.mergeInto(
      const CongregationMonthlyLedger(monthKey: '2026-11'),
    );
    expect(merged.to62EnviadoNoPrazo, isTrue);
    expect(merged.to62SubmittedDate, '04/12/2026');

    expect(
      CongregationAccountsState.isTo62DateOnTime('2026-11', '06/12/2026'),
      isTrue,
    );
    expect(
      CongregationAccountsState.isTo62DateOnTime('2026-11', '07/12/2026'),
      isFalse,
    );
  });

  test(
    'S-26 parser flags individual cash donation > R\$ 30.000 automatically',
    () {
      const s26Sample = '''
FOLHA DE CONTAS (S-26)
Congregacao Teste (99999) dezembro de 2026
10 Obra mundial O 35.000,00
10 Donativos depositados D 35.000,00 35.000,00
''';
      final parsed = PdfTextExtractor.parseAccountPdf(
        Uint8List(0),
        fileName: 'S-26.pdf',
        preExtractedText: s26Sample,
      );
      expect(parsed.maxCashDonationCents, 3500000);
      final merged = parsed.mergeInto(
        const CongregationMonthlyLedger(monthKey: '2026-12'),
      );
      expect(merged.maiorDonativoEspecieCents, 3500000);
      expect(merged.alerts().any((a) => a.contains('R\$ 30.000,00')), isTrue);
    },
  );

  test('audit readiness, Betel/ATV sub-badges, unsigned rubric badge, S-24 alert and 7y retention age', () {
    final now = DateTime.now().toUtc();
    final state = CongregationAccountsState(
      documents: [
        CongregationAccountDoc(
          id: 'd1',
          scope: AccountFolderScope.currentMonth,
          periodKey: '2026-11',
          slotKey: 'correspondencia_betel',
          fileName: 'Extrato Betel - Novembro 2026.pdf',
          originalFileName: 'Extrato da Conta em Betel.pdf',
          mimeType: 'application/pdf',
          sizeBytes: 1000,
          uploadedAt: now,
        ),
        CongregationAccountDoc(
          id: 'd2',
          scope: AccountFolderScope.currentMonth,
          periodKey: '2026-11',
          slotKey: 'extratos_bancarios',
          fileName: 'Extrato Bancário.pdf',
          mimeType: 'application/pdf',
          sizeBytes: 1000,
          uploadedAt: now,
          signed: false,
        ),
        CongregationAccountDoc(
          id: 'd3',
          scope: AccountFolderScope.currentMonth,
          periodKey: '2026-11',
          slotKey: 's25b',
          fileName: 'S-25b 01.pdf',
          mimeType: 'application/pdf',
          sizeBytes: 1000,
          uploadedAt: now,
        ),
      ],
      monthlyLedgers: const {
        '2026-11': CongregationMonthlyLedger(
          monthKey: '2026-11',
          s24ZeroConfirmed: true,
        ),
      },
    );

    expect(state.hasBetelStatementForMonth('2026-11'), isTrue);
    expect(state.hasThankYouLetterForMonth('2026-11'), isFalse);
    expect(state.hasUnsignedBankStatementForMonth('2026-11'), isTrue);

    final q = CongregationAccountsState.quarterForMonth('2026-11');
    expect(state.isS24DestructionPendingForQuarter(q), isTrue);

    final readiness = state.evaluateQuarterAuditReadiness(q);
    expect(readiness.any((r) => r.label.contains('Nov/2026') && !r.ok), isTrue);
    expect(
      readiness.any((r) => r.label.contains('S-24 destruídas') && !r.ok),
      isTrue,
    );

    expect(
      CongregationAccountsState.isServiceYearPast7Years(
        'AS_2018',
        DateTime(2026, 12, 26),
      ),
      isTrue,
    );
    expect(
      CongregationAccountsState.isServiceYearPast7Years(
        'AS_2025',
        DateTime(2026, 12, 26),
      ),
      isFalse,
    );
  });

  test('generateFromSpec honors customDateBr and SignerSlot keeps scale/offsetY backward compatible', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const state = CongregationAccountsState(
      congregationName: 'Betânia',
      coordinatorName: 'João',
      secretaryName: 'Carlos',
    );
    const cong = HourglassCongregation(name: 'Betânia', number: 12345);
    final tpl = CongregationOfficialTemplates.defaultBuiltInTemplates().first;
    final lh = const CongregationLetterheadConfig(
      layoutStyleId: 'classic_refined',
    );
    final pdf = await CongregationOfficialTemplates.generateFromSpec(
      template: tpl,
      letterhead: lh,
      accountsState: state,
      congregation: cong,
      targetMonthKey: '2026-10',
      customDateBr: '15/03/2025',
    );
    expect(ascii.decode(pdf.sublist(0, 5), allowInvalid: true), '%PDF-');

    final legacyJson = {'name': 'Eduardo', 'role': 'Secretário'};
    final slot = SignerSlot.fromJson(legacyJson);
    expect(slot.signatureScale, 1.0);
    expect(slot.signatureOffsetY, 0.0);

    final scaled = slot.copyWith(signatureScale: 2.2, signatureOffsetY: -6.0);
    final roundTrip = SignerSlot.fromJson(scaled.toJson());
    expect(roundTrip.signatureScale, 2.2);
    expect(roundTrip.signatureOffsetY, -6.0);
  });

  test('CongregationOtherAccountReconciliation computes items 1..8 and Dec/2026+ ledger alerts check both accounts', () {
    const other = CongregationOtherAccountReconciliation(
      filledDate: '31/12/2026',
      item1EndingBalanceCents: 13500,
      item2DepositsNotInStatementCents: 2000,
      item3UnrecordedFeesCents: 500,
      item5UnrecordedWithdrawals: [
        PendingReconciliationItem(
          reference: 'Saque Betel #1',
          amountCents: 1500,
        ),
        PendingReconciliationItem(
          reference: 'Saque Betel #2',
          amountCents: 500,
        ),
      ],
      item7UnrecordedInterestCents: 500,
      confirmed: true,
    );
    expect(other.item4Total1To3Cents, 16000);
    expect(other.item6TotalWithdrawalsCents, 2000);
    // 16000 - 2000 - 500 = 13500
    expect(other.item8ReconciledBalanceCents, 13500);

    final mainRec = CongregationBankReconciliation(
      filledDate: '31/12/2026',
      item1BankEndingBalanceCents: 109620,
      confirmed: true,
      otherAccount: other,
    );
    final roundTripRec = CongregationBankReconciliation.fromJson(
      mainRec.toJson(),
    );
    expect(roundTripRec.otherAccount, isNotNull);
    expect(roundTripRec.otherAccount!.item8ReconciledBalanceCents, 13500);

    // Backward compat: JSON without otherAccount deserializes to null.
    final legacyRec = CongregationBankReconciliation.fromJson(const {
      'filledDate': '30/11/2026',
      'item1BankEndingBalanceCents': 50000,
      'confirmed': true,
    });
    expect(legacyRec.otherAccount, isNull);

    final matchedLedger = CongregationMonthlyLedger(
      monthKey: '2026-12',
      saldoExtratoBancarioCents: 109620,
      saldoExtratoBetelCents: 13500,
      saldoContaS26Cents: 109620,
      saldoOutraContaS26Cents: 13500,
      saldoS26Cents: 123120,
      remessaViaBetelCents: 23000,
      remessaViaBancoCents: 0,
      to62EnviadoNoPrazo: true,
      reconciliation: mainRec,
    );
    expect(matchedLedger.effectiveSaldoContaS26Cents, 109620);
    expect(matchedLedger.totalRemessaCents, 23000);
    expect(matchedLedger.alerts(hasSignedBankStatement: true), isEmpty);

    // Mismatched Outra Conta (Betel) must raise explicit alert!
    final mismatched = matchedLedger.copyWith(saldoOutraContaS26Cents: 20000);
    final alerts = mismatched.alerts(hasSignedBankStatement: true);
    expect(alerts.any((a) => a.contains('Outra Conta (Betel)')), isTrue);
  });

  test('PdfTextExtractor parses Dec/2026+ S-26 with Betel deposit, remittance split and Resumo CONTA/OUTRA CONTA', () {
    const decS26 = '''
FOLHA DE CONTAS (S-26)
Congregacao Modelo (12345) dezembro de 2026
10 Obra mundial O 50,00
10 Congregacao C 50,00
10 Donativos depositados (caixas de donativos) D 100,00 100,00
22 Donativo eletronico CE 180,00
23 Electronic Contribution - 844410 (31/12/2026) CE 365,00
26 Pagamento em loja G 76,50
31 Electronic Contribution Applied to Remittance - 844410 (31/12/2026) 230,00
31 Deposit to Account - 844410 (31/12/2026) D 135,00 135,00
31 Para Betel - #844410 (01/01/2027) 230,00 0,00
Obra mundial (50,00)
Resolucao mensal (180,00) G
De donativos eletronicos 230,00
Da conta principal da congregacao 0,00
RESUMO
ENTRADAS
Saldo do mes anterior 0,00
ENTRADA 515,00 +
SAIDA 515,00 -
Total 0,00
CONTA
Saldo do mes anterior 1.213,54
Total 1.096,20
OUTRA CONTA
Saldo do mes anterior 0,00
Total 135,00
SALDO DISPONIVEL NO FINAL DO MES
1.231,20
''';
    final parsed = PdfTextExtractor.parseAccountPdf(
      Uint8List(0),
      fileName: 'S-26.pdf',
      preExtractedText: decS26,
    );
    expect(parsed.detectedForm, 'S-26');
    expect(parsed.detectedMonthKey, '2026-12');
    expect(parsed.fundosBetelCents, 13500);
    expect(parsed.remessaViaBetelCents, 23000);
    expect(parsed.remessaViaBancoCents, 0);
    expect(parsed.to62ConfirmationRef, '#844410');
    expect(parsed.saldoContaS26Cents, 109620);
    expect(parsed.saldoOutraContaS26Cents, 13500);
    expect(parsed.saldoFinalCents, 123120);
    expect(parsed.diferencaDonativosS26Cents, 0);
  });

  test('detectConfrontoLayout detects split 2-column Dec/2026+ layout, shifted page-3/4 layout, and legacy 1-column layout', () {
    Uint8List buildSyntheticPdf(List<String> pageStreams) {
      // Builds a valid minimal PDF-1.4 with /MediaBox [0 0 595.28 841.89] and uncompressed streams.
      final buf = StringBuffer();
      buf.writeln('%PDF-1.4');
      final offsets = <int>[0];
      void writeObj(int id, String body) {
        offsets.add(buf.length);
        buf.writeln('$id 0 obj');
        buf.writeln(body);
        buf.writeln('endobj');
      }

      final pageIds = <int>[];
      int nextId = 3;
      final pageContentPairs = <(int, int)>[];
      for (int i = 0; i < pageStreams.length; i++) {
        final pId = nextId++;
        final cId = nextId++;
        pageIds.add(pId);
        pageContentPairs.add((pId, cId));
      }

      writeObj(1, '<< /Type /Catalog /Pages 2 0 R >>');
      writeObj(
        2,
        '<< /Type /Pages /MediaBox [0 0 595.28 841.89] /Kids [${pageIds.map((id) => '$id 0 R').join(' ')}] /Count ${pageIds.length} >>',
      );
      for (int i = 0; i < pageContentPairs.length; i++) {
        final (pId, cId) = pageContentPairs[i];
        writeObj(
          pId,
          '<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 $nextId 0 R >> >> /Contents $cId 0 R >>',
        );
        final st = pageStreams[i];
        writeObj(cId, '<< /Length ${st.length} >>\nstream\n$st\nendstream');
      }
      writeObj(
        nextId,
        '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
      );

      final xrefOffset = buf.length;
      buf.writeln('xref');
      buf.writeln('0 ${offsets.length}');
      buf.writeln('0000000000 65535 f ');
      for (int i = 1; i < offsets.length; i++) {
        buf.writeln('${offsets[i].toString().padLeft(10, '0')} 00000 n ');
      }
      buf.writeln('trailer << /Size ${offsets.length} /Root 1 0 R >>');
      buf.writeln('startxref');
      buf.writeln('$xrefOffset');
      buf.writeln('%%EOF');
      return Uint8List.fromList(latin1.encode(buf.toString()));
    }

    String textAt(double nx, double ny, String text) {
      final px = (nx * 595.28).toStringAsFixed(2);
      final py = ((1 - ny) * 841.89).toStringAsFixed(2);
      return 'BT /F1 8 Tf 1 0 0 1 $px $py Tm ($text) Tj ET\n';
    }

    String lineAt(double nx0, double nx1, double ny) {
      final x = (nx0 * 595.28).toStringAsFixed(2);
      final y = ((1 - ny) * 841.89).toStringAsFixed(2);
      final w = ((nx1 - nx0) * 595.28).toStringAsFixed(2);
      return '$x $y $w 0.75 re f\n';
    }

    String buildTwoColStartPage(double yShift) {
      final sb = StringBuffer();
      sb.write(textAt(0.22, 0.25 + yShift, 'CONFRONTO'));
      sb.write(textAt(0.20, 0.27 + yShift, 'CONTA BANCARIA'));
      sb.write(textAt(0.58, 0.25 + yShift, 'CONFRONTO DE OUTRA CONTA'));
      sb.write(textAt(0.60, 0.27 + yShift, 'FUNDOS MANTIDOS EM BETEL'));

      sb.write(textAt(0.095, 0.30 + yShift, 'Data do preenchimento:'));
      sb.write(lineAt(0.25, 0.45, 0.30 + yShift));
      sb.write(textAt(0.57, 0.30 + yShift, 'Data do preenchimento:'));
      sb.write(textAt(0.72, 0.30 + yShift, '________________________'));

      for (final (num, dy) in [(1, 0.34), (2, 0.38), (3, 0.42), (4, 0.46)]) {
        sb.write(textAt(0.095, dy + yShift, '$num. Item $num'));
        sb.write(lineAt(0.33, 0.45, dy + yShift + 0.01));
        sb.write(textAt(0.54, dy + yShift, '$num. Item $num'));
        sb.write(lineAt(0.78, 0.90, dy + yShift + 0.01));
      }
      sb.write(textAt(0.095, 0.50 + yShift, '5. Transferencias'));
      sb.write(textAt(0.14, 0.53 + yShift, 'Valor'));
      sb.write(textAt(0.54, 0.50 + yShift, '5. Saques'));
      sb.write(textAt(0.58, 0.53 + yShift, 'Descricao Valor'));
      for (int r = 0; r < 3; r++) {
        final ry = 0.57 + yShift + r * 0.03;
        sb.write(lineAt(0.11, 0.29, ry));
        sb.write(lineAt(0.31, 0.42, ry));
        sb.write(lineAt(0.55, 0.73, ry));
        sb.write(lineAt(0.75, 0.87, ry));
      }
      sb.write(textAt(0.095, 0.69 + yShift, '6. Total'));
      sb.write(lineAt(0.33, 0.45, 0.70 + yShift));
      sb.write(textAt(0.54, 0.69 + yShift, '6. Total'));
      sb.write(lineAt(0.78, 0.90, 0.70 + yShift));
      sb.write(textAt(0.54, 0.74 + yShift, '7. Juros'));
      sb.write(lineAt(0.78, 0.90, 0.75 + yShift));
      sb.write(textAt(0.54, 0.79 + yShift, '8. Saldo apos confronto'));
      sb.write(lineAt(0.78, 0.90, 0.80 + yShift));
      return sb.toString();
    }

    String buildTwoColContPage() {
      final sb = StringBuffer();
      sb.write(textAt(0.095, 0.06, '7. Juros bancarios'));
      sb.write(lineAt(0.33, 0.45, 0.07));
      sb.write(textAt(0.095, 0.10, '8. Donativos eletronicos'));
      sb.write(lineAt(0.33, 0.45, 0.11));
      sb.write(textAt(0.095, 0.14, '9. Saldo apos confronto [Subtraia]'));
      sb.write(lineAt(0.33, 0.45, 0.15));
      sb.write(
        textAt(0.10, 0.19, '(O valor no item 9 deve ser igual a R\$ 1.096,20)'),
      );
      sb.write(
        textAt(0.55, 0.06, '(O valor no item 8 deve ser igual a R\$ 135,00)'),
      );
      sb.write(textAt(0.20, 0.28, 'RESUMO'));
      sb.write(textAt(0.09, 0.34, 'CONTA'));
      sb.write(textAt(0.11, 0.38, 'Total 1.096,20'));
      sb.write(textAt(0.09, 0.44, 'OUTRA CONTA'));
      sb.write(textAt(0.11, 0.48, 'Total 135,00'));
      sb.write(textAt(0.09, 0.54, 'SALDO DISPONIVEL NO FINAL DO MES 1.231,20'));
      return sb.toString();
    }

    // Case A: Dec/2026+ split across pages 2 & 3 (indices 1 & 2)
    final decPdf = buildSyntheticPdf([
      textAt(0.1, 0.08, 'FOLHA DE CONTAS (S-26)'),
      buildTwoColStartPage(0.0),
      buildTwoColContPage(),
    ]);
    final decLayout = PdfTextExtractor.detectConfrontoLayout(decPdf);
    expect(decLayout.hasOtherAccount, isTrue);
    expect(decLayout.detectedByStructure, isTrue);
    expect(decLayout.affectedPageIndices, [1, 2]);
    expect(decLayout.mainAccount.itemSlots.length, 8);
    expect(decLayout.mainAccount.itemSlots[7]!.pageIndex, 2);
    expect(decLayout.mainAccount.itemSlots[9]!.pageIndex, 2);
    expect(decLayout.otherAccount!.dateSlot, isNotNull);
    expect(decLayout.otherAccount!.itemSlots.length, 7);
    expect(decLayout.otherAccount!.item5Rows.length, 3);
    expect(decLayout.resumoContaTotalCents, 109620);
    expect(decLayout.resumoOutraContaTotalCents, 13500);

    // Case B: Longer month shifts Confronto down by +0.08 and onto pages 3 & 4 (indices 2 & 3)
    final shiftedPdf = buildSyntheticPdf([
      textAt(0.1, 0.08, 'FOLHA DE CONTAS (S-26) pag 1'),
      textAt(0.1, 0.08, 'FOLHA DE CONTAS (S-26) pag 2'),
      buildTwoColStartPage(0.08),
      buildTwoColContPage(),
    ]);
    final shiftedLayout = PdfTextExtractor.detectConfrontoLayout(shiftedPdf);
    expect(shiftedLayout.affectedPageIndices, [2, 3]);
    expect(
      shiftedLayout.mainAccount.itemSlots[1]!.lineY,
      closeTo(decLayout.mainAccount.itemSlots[1]!.lineY + 0.08, 0.005),
    );

    // Case C: Legacy pre-Dec/2026 single-column layout (no OUTRA CONTA)
    final legacyPage2 = StringBuffer()
      ..write(textAt(0.20, 0.14, 'CONFRONTO'))
      ..write(textAt(0.18, 0.17, 'CONTA BANCARIA'))
      ..write(textAt(0.095, 0.21, 'Data do preenchimento:'))
      ..write(lineAt(0.25, 0.45, 0.21))
      ..write(textAt(0.095, 0.25, '1. Saldo final'))
      ..write(lineAt(0.33, 0.45, 0.26))
      ..write(textAt(0.095, 0.30, '2. Depositos'))
      ..write(lineAt(0.33, 0.45, 0.31))
      ..write(textAt(0.095, 0.35, '3. Taxas'))
      ..write(lineAt(0.33, 0.45, 0.36))
      ..write(textAt(0.095, 0.40, '4. Total'))
      ..write(lineAt(0.33, 0.45, 0.41))
      ..write(textAt(0.095, 0.45, '5. Transferencias'))
      ..write(lineAt(0.11, 0.29, 0.50))
      ..write(lineAt(0.31, 0.42, 0.50))
      ..write(textAt(0.095, 0.56, '6. Total'))
      ..write(lineAt(0.33, 0.45, 0.57))
      ..write(textAt(0.095, 0.61, '7. Juros'))
      ..write(lineAt(0.33, 0.45, 0.62))
      ..write(textAt(0.095, 0.66, '8. Donativos'))
      ..write(lineAt(0.33, 0.45, 0.67))
      ..write(textAt(0.095, 0.71, '9. Saldo apos confronto'))
      ..write(lineAt(0.33, 0.45, 0.72));
    final legacyPdf = buildSyntheticPdf([
      textAt(0.1, 0.08, 'FOLHA DE CONTAS (S-26)'),
      legacyPage2.toString(),
    ]);
    final legacyLayout = PdfTextExtractor.detectConfrontoLayout(legacyPdf);
    expect(legacyLayout.hasOtherAccount, isFalse);
    expect(legacyLayout.detectedByStructure, isTrue);
    expect(legacyLayout.affectedPageIndices, [1]);
    expect(legacyLayout.mainAccount.itemSlots.length, 8);
    expect(legacyLayout.mainAccount.itemSlots[9]!.lineY, closeTo(0.72, 0.005));
    expect(legacyLayout.otherAccount, isNull);
  });
}
