import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/biometric_auth_service.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/finance/finance_card_rates.dart';
import 'package:ministerio_pessoal/finance/finance_category_catalog.dart';
import 'package:ministerio_pessoal/finance/finance_currency_input_formatter.dart';
import 'package:ministerio_pessoal/finance/finance_models.dart';
import 'package:ministerio_pessoal/finance/finance_pdf_service.dart';
import 'package:ministerio_pessoal/finance/finance_repository.dart';
import 'package:ministerio_pessoal/finance/finance_statement_importer.dart';
import 'package:ministerio_pessoal/finance/finance_yield_simulator.dart';
import 'package:ministerio_pessoal/sync/synced_kv_bridge.dart';
import 'package:ministerio_pessoal/ui/providers.dart';
import 'package:ministerio_pessoal/ui/screens/finance_screen.dart';

class _FakeBiometricAuthService extends BiometricAuthService {
  bool unlocked;
  bool allowAuthenticate;

  _FakeBiometricAuthService({
    this.unlocked = false,
    this.allowAuthenticate = false,
  });

  @override
  bool get isSessionUnlocked => unlocked;

  @override
  void lockSession() {
    unlocked = false;
    notifyListeners();
  }

  @override
  Future<bool> authenticate({
    BuildContext? context,
    String localizedReason = '',
  }) async {
    if (allowAuthenticate) {
      unlocked = true;
      notifyListeners();
      return true;
    }
    return false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Módulo Finanças — Regras, Previsão, PDFs & Autenticação', () {
    test('Contas, PIX, Divisão de Valores, Cartão Parcelado, Cofrinho, Previsão 30d e PDFs', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = FinanceRepository(db: db);

      expect(
        SyncedKvBridge.isSyncableKey(FinanceRepository.ledgerKvKey),
        isTrue,
      );

      await repo.upsertAccount(
        const FinanceAccount(
          id: 'acc-nubank',
          name: 'Nubank',
          institution: 'Nu Pagamentos',
          balanceCents: 200000, // R$ 2.000,00
          pixKeys: [
            FinancePixKey(
              id: 'px-1',
              type: FinancePixKeyType.email,
              value: 'eduardo@exemplo.com',
            ),
          ],
        ),
      );

      await repo.upsertPiggyBank(
        const FinancePiggyBank(
          id: 'pig-emerg',
          name: 'Reserva Emergência',
          accountId: 'acc-nubank',
          currentCents: 80000, // R$ 800,00
          targetCents: 500000,
        ),
      );

      await repo.upsertCreditCard(
        const FinanceCreditCard(
          id: 'card-1',
          name: 'Cartão Nu',
          last4Digits: '4321',
          limitCents: 300000,
          closingDay: 10,
          dueDay: 17,
          linkedAccountId: 'acc-nubank',
        ),
      );

      final today = DateTime(2027, 1, 5);
      await repo.recordInstallments(
        baseTx: FinanceTransaction(
          id: 'tx-install',
          type: FinanceTransactionType.expense,
          amountCents: 60000, // 3x R$ 200,00
          description: 'Notebook Estudo',
          creditCardId: 'card-1',
          dateIso: '2027-01-05',
          status: FinanceTransactionStatus.pending,
        ),
        totalInstallments: 3,
      );

      // Conta futura pendente que levará saldo livre projetado para baixo se grande
      await repo.recordTransaction(
        const FinanceTransaction(
          id: 'tx-pending-rent',
          type: FinanceTransactionType.expense,
          amountCents: 150000, // R$ 1.500,00 vence dia 20/01
          description: 'Aluguel Janeiro',
          accountId: 'acc-nubank',
          dateIso: '2027-01-20',
          status: FinanceTransactionStatus.pending,
        ),
      );

      var ledger = await repo.loadLedger();
      final acc = ledger.accounts.first;
      final alloc = ledger.accountAllocation(acc, today);
      expect(alloc.piggyReservedCents, 80000);
      expect(alloc.pendingOutflowsCents, 150000);
      expect(
        alloc.freeCashCents,
        200000 - 80000 - 150000,
      ); // -30000 (-R$ 300,00)

      final forecast = ledger.buildCashflowForecast(today, days: 30);
      expect(forecast.firstNegativeDate, isNotNull);
      expect(forecast.minProjectedCents, lessThan(0));

      final cardSt = ledger.cardStatement(ledger.creditCards.first, today);
      expect(cardSt.currentCycleCents, 20000);
      expect(cardSt.futureCyclesCents, 40000);

      // Pagar fatura do ciclo atual debita da conta e liquida parcela 1/3
      ledger = await repo.payCreditCardCycle(
        cardId: 'card-1',
        paymentAccountId: 'acc-nubank',
        referenceDate: today,
      );
      expect(ledger.accounts.first.balanceCents, 180000);

      final reportPdf = await FinancePdfService.generateMonthlyReportPdf(
        ledger: ledger,
        filteredTransactions: ledger.transactions,
        periodLabel: '01/2027',
        referenceDate: today,
      );
      expect(reportPdf.length, greaterThan(1500));
      expect(utf8.decode(reportPdf.take(5).toList()), '%PDF-');

      final receiptPdf = await FinancePdfService.generateReceiptPdf(
        transaction: ledger.transactions.first,
        accountName: 'Nubank',
        cityLabel: 'Santo Antônio do Içá',
      );
      expect(receiptPdf.length, greaterThan(1500));
      expect(utf8.decode(receiptPdf.take(5).toList()), '%PDF-');
    });

    testWidgets(
      'FinanceScreen exige autenticação obrigatória antes de revelar dados',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final fakeAuth = _FakeBiometricAuthService(
          unlocked: false,
          allowAuthenticate: false,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              biometricAuthServiceProvider.overrideWithValue(fakeAuth),
            ],
            child: const MaterialApp(
              localizationsDelegates: [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: [Locale('pt', 'BR')],
              home: FinanceScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enquanto não autenticado, permanece bloqueado!
        expect(find.text('Área Financeira Protegida'), findsOneWidget);
        expect(find.byKey(const Key('fab_finance_new_tx')), findsNothing);

        // Libera biometria e desbloqueia
        fakeAuth.allowAuthenticate = true;
        await tester.tap(find.byKey(const Key('btn_unlock_finance')));
        await tester.pumpAndSettle();

        expect(find.text('Saldo Consolidado em Contas'), findsOneWidget);
        expect(find.byKey(const Key('fab_finance_new_tx')), findsOneWidget);

        // Botão bloquear tranca imediatamente
        await tester.tap(find.byKey(const Key('btn_lock_finance')));
        await tester.pumpAndSettle();
        expect(find.text('Área Financeira Protegida'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    test('Horizonte ±12 meses com carryover encadeado, recorrências, cartões, categorias/orçamento e Balancete PDF', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = FinanceRepository(db: db);

      await repo.upsertAccount(
        const FinanceAccount(
          id: 'acc-mp',
          name: 'Mercado Pago Principal',
          institution: 'Mercado Pago',
          balanceCents: 150000, // R$ 1.500,00 em Dez/2026
        ),
      );
      await repo.upsertCreditCard(
        const FinanceCreditCard(
          id: 'card-mp',
          name: 'Cartão MP',
          limitCents: 400000,
          closingDay: 10,
          dueDay: 17,
          linkedAccountId: 'acc-mp',
        ),
      );

      // Salário recorrente em Dezembro/2026 -> deve projetar para Jan/2027 .. Dez/2027
      await repo.recordTransaction(
        const FinanceTransaction(
          id: 'tx-sal-dec',
          type: FinanceTransactionType.income,
          amountCents: 400000, // R$ 4.000,00
          description: 'Salário Mensal',
          category: 'Salário / Renda',
          accountId: 'acc-mp',
          dateIso: '2026-12-05',
          status: FinanceTransactionStatus.paid,
          recurrence: FinanceRecurrence.monthly,
        ),
      );
      // Aluguel mensal recorrente dia 10
      await repo.recordTransaction(
        const FinanceTransaction(
          id: 'tx-rent-dec',
          type: FinanceTransactionType.expense,
          amountCents: 120000, // R$ 1.200,00
          description: 'Aluguel Casa',
          category: 'Aluguel / Moradia',
          accountId: 'acc-mp',
          dateIso: '2026-12-10',
          status: FinanceTransactionStatus.paid,
          recurrence: FinanceRecurrence.monthly,
        ),
      );
      // Compra no cartão dia 15/12 (após fechamento dia 10) -> vence em Jan/2027!
      await repo.recordTransaction(
        const FinanceTransaction(
          id: 'tx-card-dec15',
          type: FinanceTransactionType.expense,
          amountCents: 35000, // R$ 350,00
          description: 'Supermercado Atacadão',
          category: 'Mercado / Supermercado',
          creditCardId: 'card-mp',
          dateIso: '2026-12-15',
          status: FinanceTransactionStatus.pending,
        ),
      );
      // Compra em Janeiro já agendada (Energia / Luz)
      await repo.recordTransaction(
        const FinanceTransaction(
          id: 'tx-luz-jan',
          type: FinanceTransactionType.expense,
          amountCents: 25000, // R$ 250,00
          description: 'Conta de Luz Equatorial',
          category: 'Energia / Luz',
          accountId: 'acc-mp',
          dateIso: '2027-01-12',
          status: FinanceTransactionStatus.pending,
        ),
      );

      // Teto de orçamento R$ 300 em Mercado para validar alerta
      await repo.upsertCategoryConfig(
        FinanceCategoryCatalog.builtInCategories.first.copyWith(
          monthlyBudgetCents: 30000,
        ),
      );

      var ledger = await repo.loadLedger();
      final anchor = DateTime(2026, 12, 10);
      final horizon = ledger.buildTwelveMonthHorizon(
        anchor,
        monthsBack: 12,
        monthsForward: 12,
      );
      expect(horizon.length, 25);
      expect('${horizon.first.year}-${horizon.first.month}', '2025-12');
      expect('${horizon.last.year}-${horizon.last.month}', '2027-12');

      final dec26 = horizon.firstWhere((m) => m.year == 2026 && m.month == 12);
      final jan27 = horizon.firstWhere((m) => m.year == 2027 && m.month == 1);
      final feb27 = horizon.firstWhere((m) => m.year == 2027 && m.month == 2);

      // Sobra inicial de Janeiro = Sobra final de Dezembro (carryover exato!)
      expect(jan27.openingBalanceCents, equals(dec26.closingBalanceCents));
      expect(feb27.openingBalanceCents, equals(jan27.closingBalanceCents));

      // Janeiro inclui salário projetado (+400.000), aluguel projetado (-120.000), luz agendada (-25.000) e fatura cartão de 15/12 (-35.000)!
      expect(jan27.totalIncomeCents, 400000);
      expect(jan27.creditCardBillsCents, 35000);
      expect(jan27.totalExpenseCents, 120000 + 25000 + 35000);
      expect(jan27.netResultCents, 400000 - 180000);

      // Categoria Mercado (350,00) excedeu teto (300,00)
      final mercadoCat = jan27.categoryBreakdown.firstWhere(
        (c) => c.categoryName == 'Mercado / Supermercado',
      );
      expect(mercadoCat.isOverBudget, isTrue);

      // Efetivar projeção de Aluguel em Janeiro não duplica despesa em Janeiro!
      final rentProj = jan27.projectedEntries.firstWhere(
        (p) => p.sourceTx.description == 'Aluguel Casa',
      );
      ledger = await repo.materializeProjectedTransaction(rentProj);
      final jan27After = ledger.buildMonthBalanceSheet(
        2027,
        1,
        anchorNow: anchor,
      );
      expect(jan27After.totalExpenseCents, equals(jan27.totalExpenseCents));
      final horizonAfter = ledger.buildTwelveMonthHorizon(anchor);

      // PDF Balancete completo
      final pdfBytes = await FinancePdfService.generateMonthlyReportPdf(
        ledger: ledger,
        filteredTransactions: jan27After.monthTransactions,
        periodLabel: jan27After.label,
        referenceDate: DateTime(2027, 1, 1),
        monthSheet: jan27After,
        horizon: horizonAfter,
      );
      expect(utf8.decode(pdfBytes.take(5).toList()), '%PDF-');
      final scratch = Directory(
        'C:/Users/vanes/.gemini/antigravity/brain/0398e017-87d5-453f-9162-2d292c52f86e/scratch',
      );
      if (!scratch.existsSync()) scratch.createSync(recursive: true);
      File('${scratch.path}/verify_finance_balancete_sample.pdf')
          .writeAsBytesSync(pdfBytes);
    });

    test('Importador Mercado Pago (CSV, XLSX, OFX, PDF texto) extrai campos ricos, deduplica e concilia saldo', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = FinanceRepository(db: db);

      await repo.upsertAccount(
        const FinanceAccount(
          id: 'acc-mp',
          name: 'Mercado Pago',
          institution: 'Mercado Pago',
          balanceCents: 100000,
        ),
      );
      var ledger = await repo.loadLedger();

      // 1. Mercado Pago CSV (padrão RELEASE_DATE;TRANSACTION_TYPE;REFERENCE_ID...)
      const mpCsv = '''
RELEASE_DATE;TRANSACTION_TYPE;REFERENCE_ID;TRANSACTION_NET_AMOUNT;PARTIAL_BALANCE;DESCRIPTION
2026-12-02T10:15:00-03:00;Transferencia Pix enviada;9988776655;-150,50;2349,50;Pix enviado para Supermercado Atacadao
2026-12-04T14:20:00-03:00;Pagamento de conta;9988776656;-120,00;2229,50;Energia Equatorial Luz Dezembro
2026-12-05T08:00:00-03:00;Pix recebido;9988776657;3500,00;5729,50;Salario Mensal Empresa
2026-12-06T19:00:00-03:00;Pagamento assinatura;9988776658;-55,90;5673,60;Netflix Assinatura Mensal
2026-12-08T09:10:00-03:00;Pagamento de conta;9988776659;-99,90;5573,70;Claro Fibra Internet
''';
      final csvSummary = FinanceStatementImporter.parseBytes(
        bytes: Uint8List.fromList(utf8.encode(mpCsv)),
        fileName: 'extrato_mercado_pago_dez.csv',
        existingLedger: ledger,
      );
      expect(csvSummary.detectedFormat, 'mercado_pago_csv');
      expect(csvSummary.rows.length, 5);
      expect(csvSummary.detectedEndingBalanceCents, 557370);
      expect(csvSummary.totalInflowCents, 350000);
      expect(
        csvSummary.rows
            .firstWhere((r) => r.externalId == '9988776655')
            .suggestedCategory,
        'Mercado / Supermercado',
      );
      expect(
        csvSummary.rows
            .firstWhere((r) => r.externalId == '9988776656')
            .suggestedCategory,
        'Energia / Luz',
      );
      expect(
        csvSummary.rows
            .firstWhere((r) => r.externalId == '9988776658')
            .suggestedCategory,
        'Assinaturas & Streaming',
      );
      expect(
        csvSummary.rows
            .firstWhere((r) => r.externalId == '9988776659')
            .suggestedCategory,
        'Internet & Telefonia',
      );

      // Importa e concilia saldo
      ledger = await repo.importStatementRows(
        rows: csvSummary.rows,
        accountId: 'acc-mp',
        importSource: csvSummary.detectedFormat,
        reconcileEndingBalanceCents: csvSummary.detectedEndingBalanceCents,
      );
      expect(ledger.accounts.first.balanceCents, 557370);
      expect(ledger.transactions.length, 5);

      // Reimportar o mesmo CSV deve marcar 100% como duplicado!
      final dupCheck = FinanceStatementImporter.parseBytes(
        bytes: Uint8List.fromList(utf8.encode(mpCsv)),
        fileName: 'extrato_mercado_pago_dez.csv',
        existingLedger: ledger,
      );
      expect(dupCheck.duplicateCount, 5);
      expect(dupCheck.selectedCount, 0);

      // 2. Planilha XLSX real gerada em memória (simulando cabeçalho deslocado do Mercado Pago)
      final arch = Archive()
        ..addFile(
          ArchiveFile.string(
            'xl/sharedStrings.xml',
            '''<?xml version="1.0" encoding="UTF-8"?>
<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <si><t>Relatório Mercado Pago</t></si>
  <si><t>Data</t></si>
  <si><t>Descrição</t></si>
  <si><t>ID da operação</t></si>
  <si><t>Valor líquido</t></si>
  <si><t>Saldo parcial</t></si>
  <si><t>10/12/2026</t></si>
  <si><t>Vivo Fibra Internet Residencial</t></si>
  <si><t>7766554433</t></si>
  <si><t>-119,90</t></si>
  <si><t>5453,80</t></si>
</sst>''',
          ),
        )
        ..addFile(
          ArchiveFile.string(
            'xl/worksheets/sheet1.xml',
            '''<?xml version="1.0" encoding="UTF-8"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <sheetData>
    <row r="1"><c r="A1" t="s"><v>0</v></c></row>
    <row r="3">
      <c r="A3" t="s"><v>1</v></c>
      <c r="B3" t="s"><v>2</v></c>
      <c r="C3" t="s"><v>3</v></c>
      <c r="D3" t="s"><v>4</v></c>
      <c r="E3" t="s"><v>5</v></c>
    </row>
    <row r="4">
      <c r="A4" t="s"><v>6</v></c>
      <c r="B4" t="s"><v>7</v></c>
      <c r="C4" t="s"><v>8</v></c>
      <c r="D4" t="s"><v>9</v></c>
      <c r="E4" t="s"><v>10</v></c>
    </row>
  </sheetData>
</worksheet>''',
          ),
        );
      final xlsxBytes = Uint8List.fromList(ZipEncoder().encode(arch));
      final xlsxSummary = FinanceStatementImporter.parseBytes(
        bytes: xlsxBytes,
        fileName: 'movimentacoes_mercadopago.xlsx',
        existingLedger: ledger,
      );
      expect(xlsxSummary.detectedFormat, 'mercado_pago_xlsx');
      expect(xlsxSummary.rows.length, 1);
      expect(xlsxSummary.rows.first.externalId, '7766554433');
      expect(xlsxSummary.rows.first.suggestedCategory, 'Internet & Telefonia');
      expect(xlsxSummary.detectedEndingBalanceCents, 545380);

      // 3. OFX SGML padrão brasileiro
      const ofxSample = '''
OFXHEADER:100
<OFX>
<BANKMSGSRSV1><STMTTRNRS><STMTRS>
<BANKACCTFROM><BANKID>0323<ACCTID>123456</BANKACCTFROM>
<BANKTRANLIST>
<STMTTRN>
<TRNTYPE>DEBIT
<DTPOSTED>20261211120000[-3:BRT]
<TRNAMT>-89.90
<FITID>FIT-901
<MEMO>Spotify Premium Assinatura
</BANKTRANLIST>
<LEDGERBAL><BALAMT>5363.90</LEDGERBAL>
</STMTRS></STMTTRNRS></BANKMSGSRSV1>
</OFX>''';
      final ofxSummary = FinanceStatementImporter.parseText(
        rawText: ofxSample,
        fileName: 'banco.ofx',
        existingLedger: ledger,
      );
      expect(ofxSummary.detectedFormat, 'ofx');
      expect(ofxSummary.rows.length, 1);
      expect(ofxSummary.rows.first.amountCents, 8990);
      expect(
        ofxSummary.rows.first.suggestedCategory,
        'Assinaturas & Streaming',
      );

      // 4. Texto estilo PDF do Mercado Pago
      const mpFreeText = '''
12/12/2026 Transferencia Pix enviada Supermercado Mateus 8877665544 -R\$ 210,45 R\$ 5.153,45
''';
      final txtSummary = FinanceStatementImporter.parseText(
        rawText: mpFreeText,
        fileName: 'extrato_pdf.txt',
        existingLedger: ledger,
      );
      expect(txtSummary.rows.length, 1);
      expect(txtSummary.rows.first.externalId, '8877665544');
      expect(txtSummary.rows.first.suggestedCategory, 'Mercado / Supermercado');
      expect(txtSummary.detectedEndingBalanceCents, 515345);
    });

    testWidgets(
      'FinanceScreen navega entre meses (±1 ano), exibe gráficos fl_chart e abre importador Mercado Pago',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = FinanceRepository(db: db);
        await repo.upsertAccount(
          const FinanceAccount(
            id: 'acc-1',
            name: 'Mercado Pago',
            institution: 'Mercado Pago',
            balanceCents: 250000,
          ),
        );
        await repo.recordTransaction(
          FinanceTransaction(
            id: 'tx-ui-1',
            type: FinanceTransactionType.expense,
            amountCents: 45000,
            description: 'Supermercado Dezembro',
            category: 'Mercado / Supermercado',
            accountId: 'acc-1',
            dateIso:
                '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-05',
            status: FinanceTransactionStatus.paid,
          ),
        );

        final fakeAuth = _FakeBiometricAuthService(
          unlocked: true,
          allowAuthenticate: true,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              biometricAuthServiceProvider.overrideWithValue(fakeAuth),
            ],
            child: const MaterialApp(
              localizationsDelegates: [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: [Locale('pt', 'BR')],
              home: FinanceScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Navega para próximo mês usando botão '>'
        await tester.tap(find.byKey(const Key('btn_finance_next_month')));
        await tester.pumpAndSettle();
        expect(find.text('Planejamento'), findsOneWidget);

        // Abre aba Balancete & Gráficos e confirma fl_chart PieChart/BarChart
        await tester.tap(find.text('Balancete & Gráficos'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Balancete Contábil'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byType(BarChart),
          250,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .last,
        );
        await tester.pumpAndSettle();
        expect(find.byType(BarChart), findsOneWidget);

        // Abre Importador Mercado Pago e testa colar extrato
        await tester.tap(find.byKey(const Key('btn_appbar_import_statement')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Importar Extrato (Mercado Pago'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('btn_toggle_paste_statement')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('field_paste_statement_text')),
          'RELEASE_DATE;TRANSACTION_TYPE;REFERENCE_ID;TRANSACTION_NET_AMOUNT;PARTIAL_BALANCE;DESCRIPTION\n2027-01-03;Pix enviado;555444333;-80,00;2420,00;Mercado Central',
        );
        await tester.tap(find.byKey(const Key('btn_analyze_pasted_statement')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Importar 1 lançamento(s)'), findsOneWidget);

        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'Permite criar despesa no cartão (inclusive cadastrando cartão inline) e exibe total da fatura no final do mês',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = FinanceRepository(db: db);
        await repo.upsertAccount(
          const FinanceAccount(
            id: 'acc-main',
            name: 'Conta Corrente',
            balanceCents: 300000,
          ),
        );

        final fakeAuth = _FakeBiometricAuthService(
          unlocked: true,
          allowAuthenticate: true,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              biometricAuthServiceProvider.overrideWithValue(fakeAuth),
            ],
            child: const MaterialApp(
              localizationsDelegates: [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: [Locale('pt', 'BR')],
              home: FinanceScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Scroll até card "Faturas de Cartão" e clica "+ Gasto no Cartão"
        final cardExpBtn = find.byKey(
          const Key('btn_summary_add_card_expense'),
        );
        await tester.scrollUntilVisible(
          cardExpBtn,
          200,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('finance_summary_listview')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.tap(cardExpBtn);
        await tester.pumpAndSettle();

        // Sem cartões ainda -> botão inline para cadastrar cartão aparece
        expect(
          find.byKey(const Key('btn_inline_add_card_in_tx')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('btn_inline_add_card_in_tx')));
        await tester.pumpAndSettle();

        final now = DateTime.now();
        final closingDay = 28;
        final dueDay = DateTime(now.year, now.month + 1, 0).day;
        await tester.enterText(
          find.byKey(const Key('field_card_name')),
          'Nubank Violeta',
        );
        await tester.enterText(
          find.byKey(const Key('field_card_closing_day')),
          '$closingDay',
        );
        await tester.enterText(
          find.byKey(const Key('field_card_due_day')),
          '$dueDay',
        );
        await tester.tap(find.byKey(const Key('btn_save_finance_card')));
        await tester.pumpAndSettle();

        // Agora com cartão criado, exibe preview da fatura e permite lançar a despesa
        expect(find.textContaining('Entra na fatura de '), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('field_tx_desc')),
          'Compra Supermercado Cartão',
        );
        await tester.enterText(
          find.byKey(const Key('field_tx_amount')),
          '320,50',
        );
        await tester.tap(find.byKey(const Key('btn_save_finance_tx')));
        await tester.pumpAndSettle();

        // Confere persistência no ledger + atualização na tela (e na fatura mensal)
        final savedLedger = await repo.loadLedger();
        expect(savedLedger.creditCards.length, 1);
        final cardTx = savedLedger.transactions
            .where((t) => t.description == 'Compra Supermercado Cartão')
            .firstOrNull;
        expect(cardTx, isNotNull);
        expect(cardTx!.creditCardId, savedLedger.creditCards.first.id);
        expect(cardTx.amountCents, 32050);

        final dueDt = FinanceLedger.cardDueDateForPurchase(
          savedLedger.creditCards.first,
          cardTx.parsedDate!,
        );
        final dueSheet = savedLedger.buildMonthBalanceSheet(
          dueDt.year,
          dueDt.month,
          anchorNow: now,
        );
        expect(dueSheet.totalCardInvoicesCents, 32050);
        expect(dueSheet.cardBills.single.totalCents, 32050);

        // Quando hoje já caiu dentro do mesmo ciclo de fatura, aparece direto no card do mês
        if (dueDt.year == now.year && dueDt.month == now.month) {
          expect(find.textContaining('320,50'), findsWidgets);
        }

        // Test cardStatement alignment quando dueDay < closingDay (ex.: fecha 25, vence 05)
        final cardJanDue = const FinanceCreditCard(
          id: 'c-jan',
          name: 'Inter',
          limitCents: 200000,
          closingDay: 25,
          dueDay: 5,
        );
        final ledger2 = FinanceLedger(
          updatedAt: DateTime(2026, 12, 10),
          creditCards: [cardJanDue],
          transactions: [
            const FinanceTransaction(
              id: 't1',
              type: FinanceTransactionType.expense,
              amountCents: 15000,
              description: 'Compra Dez',
              creditCardId: 'c-jan',
              dateIso: '2026-12-10',
              status: FinanceTransactionStatus.pending,
            ),
            const FinanceTransaction(
              id: 't2',
              type: FinanceTransactionType.expense,
              amountCents: 20000,
              description: 'Compra Jan após fechamento',
              creditCardId: 'c-jan',
              dateIso: '2027-01-10',
              status: FinanceTransactionStatus.pending,
            ),
          ],
        );
        final st = ledger2.cardStatement(cardJanDue, DateTime(2026, 12, 10));
        expect(st.nextDueDate, DateTime(2027, 1, 5));
        expect(st.currentCycleCents, 15000);
        expect(st.futureCyclesCents, 20000);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    testWidgets(
      'Efetivação automática (débito, crédito, recorrências vencidas e fatura automática) atualiza saldo sem ação manual e é idempotente',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = FinanceRepository(db: db);

        await repo.upsertAccount(
          const FinanceAccount(
            id: 'acc-auto',
            name: 'Mercado Pago',
            balanceCents: 100000, // R$ 1.000,00
          ),
        );
        await repo.upsertCreditCard(
          const FinanceCreditCard(
            id: 'card-auto',
            name: 'Nubank Auto',
            limitCents: 500000,
            closingDay: 25,
            dueDay: 5,
            linkedAccountId: 'acc-auto',
            autoPayFromLinkedAccount: true,
          ),
        );

        // 1. Pendente agendado vencido (entrada + saída)
        await repo.recordTransaction(
          const FinanceTransaction(
            id: 'p-inc',
            type: FinanceTransactionType.income,
            amountCents: 50000, // +500
            description: 'Freela Agendado',
            accountId: 'acc-auto',
            dateIso: '2026-12-08',
            status: FinanceTransactionStatus.pending,
            autoExecuteOnDueDate: true,
          ),
        );
        await repo.recordTransaction(
          const FinanceTransaction(
            id: 'p-exp',
            type: FinanceTransactionType.expense,
            amountCents: 20000, // -200
            description: 'Energia Programada',
            category: 'Energia / Luz',
            accountId: 'acc-auto',
            dateIso: '2026-12-10',
            status: FinanceTransactionStatus.pending,
            autoExecuteOnDueDate: true,
          ),
        );
        // Futuro ainda não vencido NÃO deve ser efetivado hoje (10/12)
        await repo.recordTransaction(
          const FinanceTransaction(
            id: 'p-future',
            type: FinanceTransactionType.expense,
            amountCents: 30000,
            description: 'Conta Futura Dez 28',
            accountId: 'acc-auto',
            dateIso: '2026-12-28',
            status: FinanceTransactionStatus.pending,
            autoExecuteOnDueDate: true,
          ),
        );

        // 2. Recorrência mensal originada em Nov/2026 (venceu dia 05/12) -> materializa em Dez e credita
        await repo.recordTransaction(
          const FinanceTransaction(
            id: 'rec-sal',
            type: FinanceTransactionType.income,
            amountCents: 300000, // +3000 em 05/12
            description: 'Salário Mensal',
            category: 'Salário / Renda',
            accountId: 'acc-auto',
            dateIso: '2026-11-05',
            status: FinanceTransactionStatus.paid,
            recurrence: FinanceRecurrence.monthly,
            autoExecuteOnDueDate: true,
          ),
        );

        // 3. Compra no cartão feita em 2026-11-20 (fecha 25/11, vence 05/12 <= 10/12) -> fatura automática
        await repo.recordTransaction(
          const FinanceTransaction(
            id: 'cc-nov',
            type: FinanceTransactionType.expense,
            amountCents: 15000, // -150 na fatura 05/12
            description: 'Supermercado Nov',
            creditCardId: 'card-auto',
            dateIso: '2026-11-20',
            status: FinanceTransactionStatus.pending,
          ),
        );

        final rep1 = await repo.processDueAutomaticTransactions(
          DateTime(2026, 12, 10),
        );
        expect(rep1.promotedPendingCount, 2);
        expect(rep1.materializedRecurringCount, 1);
        expect(rep1.paidCardCyclesCount, 1);
        expect(rep1.totalChanges, 4);

        // Saldo: 1000 + 500 - 200 + 3000 - 150 = R$ 4.150,00 (415000)
        // Nota: recordTransaction da rec-sal com status paid em Nov já havia somado +3000 no início -> saldo era 4000,
        // então: 4000 + 500 - 200 + 3000 (Dez) - 150 (fatura) = 715000!
        expect(rep1.ledger.accounts.single.balanceCents, 715000);
        expect(
          rep1.ledger.transactions
              .where((t) => t.id == 'p-future')
              .single
              .status,
          FinanceTransactionStatus.pending,
        );

        // Segunda chamada no mesmo dia é 100% idempotente
        final rep2 = await repo.processDueAutomaticTransactions(
          DateTime(2026, 12, 10),
        );
        expect(rep2.totalChanges, 0);
        expect(rep2.ledger.accounts.single.balanceCents, 715000);

        // UI: abrir Novo Lançamento, marcar switch automático p/ data de hoje e salvar -> saldo debita imediatamente
        final fakeAuth = _FakeBiometricAuthService(
          unlocked: true,
          allowAuthenticate: true,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              biometricAuthServiceProvider.overrideWithValue(fakeAuth),
            ],
            child: const MaterialApp(
              localizationsDelegates: [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: [Locale('pt', 'BR')],
              home: FinanceScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('fab_finance_new_tx')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('field_tx_desc')),
          'Água Automática UI',
        );
        await tester.enterText(
          find.byKey(const Key('field_tx_amount')),
          '50,00',
        );
        final autoSw = find.byKey(const Key('switch_tx_auto_execute'));
        await tester.ensureVisible(autoSw);
        await tester.tap(autoSw);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('btn_save_finance_tx')));
        await tester.pumpAndSettle();

        final afterUi = await repo.loadLedger();
        final uiTx = afterUi.transactions
            .where((t) => t.description == 'Água Automática UI')
            .single;
        expect(uiTx.autoExecuteOnDueDate, isTrue);
        expect(uiTx.status, FinanceTransactionStatus.paid);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    test('Série recorrente aparece em janeiro + meses seguintes, suporta edição/exclusão por escopo (só este, para frente, para trás, todos) e bloqueia reaparição fantasma', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = FinanceRepository(db: db);
      await repo.upsertAccount(
        const FinanceAccount(
          id: 'acc-ser',
          name: 'Nubank',
          balanceCents: 200000, // R$ 2.000,00
        ),
      );

      // Cria recorrência mensal a partir de Janeiro/2027 por 6 meses (contínuo=true gera 6 ocorrências ou 13 se contínuo)
      final baseTx = const FinanceTransaction(
        id: 'base-jan',
        type: FinanceTransactionType.expense,
        amountCents: 15000, // R$ 150,00
        description: 'Internet Fibra',
        category: 'Internet & Telefonia',
        accountId: 'acc-ser',
        dateIso: '2027-01-10',
        status: FinanceTransactionStatus.paid,
        recurrence: FinanceRecurrence.monthly,
        autoExecuteOnDueDate: true,
      );
      var ledger = await repo.recordRecurringSeries(
        baseTx: baseTx,
        occurrences: 13,
        continuous: true,
        referenceNow: DateTime(2026, 12, 10),
      );

      // Verifica presença concreta em Janeiro/2027 e nos demais meses
      final janSheet = ledger.buildMonthBalanceSheet(
        2027,
        1,
        anchorNow: DateTime(2026, 12, 10),
      );
      final marSheet = ledger.buildMonthBalanceSheet(
        2027,
        3,
        anchorNow: DateTime(2026, 12, 10),
      );
      expect(
        janSheet.monthTransactions
            .where((t) => t.description == 'Internet Fibra')
            .length,
        1,
      );
      expect(
        marSheet.monthTransactions
            .where((t) => t.description == 'Internet Fibra')
            .length,
        1,
      );
      expect(janSheet.totalExpenseCents, 15000);
      // Saldo de Dezembro hoje NÃO foi alterado por lançamentos futuros de Jan..Dez/2027
      expect(ledger.accounts.single.balanceCents, 200000);

      // Edição PARA FRENTE a partir de Março/2027 -> muda valor para R$ 180,00 de Março em diante sem mexer Jan/Fev
      final marTx = ledger.transactions
          .where((t) => t.dateIso.startsWith('2027-03'))
          .single;
      ledger = await repo.updateSeriesTransactions(
        anchorOld: marTx,
        editedTemplate: marTx.copyWith(amountCents: 18000),
        scope: FinanceSeriesScope.thisAndFuture,
      );
      expect(
        ledger.transactions
            .where((t) => t.dateIso.startsWith('2027-01'))
            .single
            .amountCents,
        15000,
      );
      expect(
        ledger.transactions
            .where((t) => t.dateIso.startsWith('2027-02'))
            .single
            .amountCents,
        15000,
      );
      expect(
        ledger.transactions
            .where((t) => t.dateIso.startsWith('2027-03'))
            .single
            .amountCents,
        18000,
      );
      expect(
        ledger.transactions
            .where((t) => t.dateIso.startsWith('2027-06'))
            .single
            .amountCents,
        18000,
      );

      // Alterar situação PARA TRÁS a partir de Fev/2027 (Jan/Fev viram paid -> debita 300, não mexe Mar+)
      final febTx = ledger.transactions
          .where((t) => t.dateIso.startsWith('2027-02'))
          .single;
      ledger = await repo.toggleTransactionPaidStatus(
        febTx,
        nextStatus: FinanceTransactionStatus.paid,
        scope: FinanceSeriesScope.thisAndPast,
      );
      expect(
        ledger.transactions
            .where((t) => t.dateIso.startsWith('2027-01'))
            .single
            .status,
        FinanceTransactionStatus.paid,
      );
      expect(
        ledger.transactions
            .where((t) => t.dateIso.startsWith('2027-02'))
            .single
            .status,
        FinanceTransactionStatus.paid,
      );
      expect(
        ledger.transactions
            .where((t) => t.dateIso.startsWith('2027-03'))
            .single
            .status,
        FinanceTransactionStatus.pending,
      );
      expect(ledger.accounts.single.balanceCents, 170000); // 2000 - 150 - 150

      // Exclusão APENAS DE UM MÊS (Maio/2027) não apaga outros meses e não reaparece como projeção virtual
      final mayTx = ledger.transactions
          .where((t) => t.dateIso.startsWith('2027-05'))
          .single;
      ledger = await repo.deleteSeriesTransactions(
        anchorTx: mayTx,
        scope: FinanceSeriesScope.onlyThis,
      );
      final maySheet = ledger.buildMonthBalanceSheet(
        2027,
        5,
        anchorNow: DateTime(2026, 12, 10),
      );
      expect(maySheet.totalExpenseCents, 0);
      expect(maySheet.projectedEntries, isEmpty);

      // Exclusão PARA FRENTE a partir de Abril/2027 remove Abr..Jan/28 e impede projeções virtuais futuras, mantendo Jan/Fev
      final aprTx = ledger.transactions
          .where((t) => t.dateIso.startsWith('2027-04'))
          .single;
      ledger = await repo.deleteSeriesTransactions(
        anchorTx: aprTx,
        scope: FinanceSeriesScope.thisAndFuture,
      );
      expect(
        ledger.transactions.where((t) => t.dateIso.compareTo('2027-04') >= 0),
        isEmpty,
      );
      expect(
        ledger
            .buildMonthBalanceSheet(2027, 8, anchorNow: DateTime(2026, 12, 10))
            .projectedEntries,
        isEmpty,
      );

      // Exclusão TODA A SÉRIE remove também Jan/Fev/Mar e restaura 100% do saldo bancário original
      final janRemaining = ledger.transactions.first;
      ledger = await repo.deleteSeriesTransactions(
        anchorTx: janRemaining,
        scope: FinanceSeriesScope.allInSeries,
      );
      expect(ledger.transactions, isEmpty);
      expect(ledger.accounts.single.balanceCents, 200000);
    });

    testWidgets(
      'Cartão: parcelamento 15x ocupa limite total, pagamento parcial libera limite imediatamente e modal Ver Lançamentos funciona',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = FinanceRepository(db: db);

        await repo.upsertAccount(
          const FinanceAccount(
            id: 'acc-cc',
            name: 'Itaú',
            balanceCents: 500000, // R$ 5.000,00
          ),
        );
        const card = FinanceCreditCard(
          id: 'card-cc',
          name: 'Itaú Click',
          limitCents: 300000, // R$ 3.000,00
          closingDay: 25,
          dueDay: 30,
          linkedAccountId: 'acc-cc',
        );
        await repo.upsertCreditCard(card);

        // Compra em 15x de R$ 100,00 (= R$ 1.500,00 total ocupando limite)
        final now = DateTime.now();
        final purchaseIso =
            '${now.year}-${now.month.toString().padLeft(2, '0')}-10';
        var ledger = await repo.recordInstallments(
          baseTx: FinanceTransaction(
            id: 'cc-15x',
            type: FinanceTransactionType.expense,
            amountCents: 10000,
            description: 'Geladeira Nova',
            category: 'Aluguel / Moradia',
            creditCardId: card.id,
            dateIso: purchaseIso,
          ),
          totalInstallments: 15,
          amountIsPerInstallment: true,
        );

        var st = ledger.cardStatement(card, now);
        expect(st.currentCycleCents + st.futureCyclesCents, 150000);
        expect(st.availableLimitCents, 150000); // 3000 - 1500

        // Determina mês da 1ª parcela
        final firstDue = FinanceLedger.cardDueDateForPurchase(
          card,
          DateTime.parse(purchaseIso),
        );

        // Pagar uma parte (R$ 40,00 da parcela de R$ 100,00) -> libera +R$ 40,00 de limite sem double-count
        ledger = await repo.payCreditCardAmount(
          cardId: card.id,
          paymentAccountId: 'acc-cc',
          referenceDate: now,
          invoiceYear: firstDue.year,
          invoiceMonth: firstDue.month,
          partialAmountCents: 4000,
        );

        expect(ledger.accounts.single.balanceCents, 496000); // 5000 - 40
        st = ledger.cardStatement(card, now);
        expect(st.availableLimitCents, 154000); // 3000 - (1500 - 40) = 1540!

        final dueSheet = ledger.buildMonthBalanceSheet(
          firstDue.year,
          firstDue.month,
          anchorNow: now,
        );
        expect(dueSheet.cardBills.single.paidCents, 4000);
        expect(dueSheet.cardBills.single.pendingCents, 6000);
        // Soma realizada no banco (40) + fatura restante no cartão (60) = exatamente 100 (sem dupla contagem!)
        expect(dueSheet.totalExpenseCents, 10000);

        // Pagar o restante (R$ 60,00) quita a parcela do mês 1!
        ledger = await repo.payCreditCardAmount(
          cardId: card.id,
          paymentAccountId: 'acc-cc',
          referenceDate: now,
          invoiceYear: firstDue.year,
          invoiceMonth: firstDue.month,
          partialAmountCents: 6000,
        );
        st = ledger.cardStatement(card, now);
        expect(st.availableLimitCents, 160000); // 3000 - 1400 restantes!

        // Abre UI -> Contas, PIX & Cartões -> clica Ver Lançamentos e Pagar / Abater
        final fakeAuth = _FakeBiometricAuthService(
          unlocked: true,
          allowAuthenticate: true,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              biometricAuthServiceProvider.overrideWithValue(fakeAuth),
            ],
            child: const MaterialApp(
              localizationsDelegates: [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: [Locale('pt', 'BR')],
              home: FinanceScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tabCards = find.text('Contas, PIX & Cartões');
        await tester.ensureVisible(tabCards);
        await tester.tap(tabCards);
        await tester.pumpAndSettle();

        final viewBtn = find.byKey(const Key('btn_view_card_txs_card-cc'));
        await tester.scrollUntilVisible(
          viewBtn,
          200,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('finance_accounts_cards_listview')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.ensureVisible(viewBtn);
        await tester.pumpAndSettle();
        await tester.tap(viewBtn);
        await tester.pumpAndSettle();

        // Verifica que o modal "Ver Lançamentos" abre com parcelas e botão Pagar / Abater Fatura
        expect(
          find.byKey(const Key('btn_card_statement_pay_partial')),
          findsOneWidget,
        );
        expect(find.textContaining('Disponível:'), findsWidgets);

        await tester.tap(find.text('Fechar'));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    test('Máscara monetária e parser exato evitam erro 100x (ex.: 166.80, 1.250,40)', () {
      expect(FinanceFormatters.parseCents('166,80'), 16680);
      expect(FinanceFormatters.parseCents('166.80'), 16680);
      expect(FinanceFormatters.parseCents('R\$ 1.250,40'), 125040);
      expect(FinanceFormatters.parseCents('R\$ 2,001.60'), 200160);
      expect(FinanceFormatters.parseCents('50'), 5000);
      expect(FinanceFormatters.parseCents('50.5'), 5050);
      expect(FinanceFormatters.parseCents('-450,25'), -45025);

      const formatter = BrazilCurrencyInputFormatter();
      // Digitação incremental estilo caixa (dígito a dígito)
      var cur = const TextEditingValue(text: '');
      for (final ch in ['1', '6', '6', '8', '0']) {
        cur = formatter.formatEditUpdate(
          cur,
          TextEditingValue(
            text: '${cur.text}$ch',
            selection: TextSelection.collapsed(offset: cur.text.length + 1),
          ),
        );
      }
      expect(cur.text, '166,80');

      // Colagem / entrada completa com ponto decimal ou milhar
      TextEditingValue pasteStr(String v) => formatter.formatEditUpdate(
        const TextEditingValue(text: ''),
        TextEditingValue(
          text: v,
          selection: TextSelection.collapsed(offset: v.length),
        ),
      );
      expect(pasteStr('166.80').text, '166,80');
      expect(pasteStr('1.250,40').text, '1.250,40');
      expect(pasteStr('250').text, '250,00');
      expect(
        BrazilCurrencyInputFormatter.formatCentsForInput(-45025),
        '-450,25',
      );
    });

    test('Simulador de rendimento diário CDI (Mercado Pago 120% CDI + teto R\$ 10 mil + IOF/IR)', () {
      final mp5k30d = FinanceYieldSimulator.simulate(
        principalCents: 500000,
        calendarDays: 30,
      );
      expect(mp5k30d.dailyGrossYieldCents, greaterThan(0));
      expect(mp5k30d.iofCents, 0); // >= 30 dias isenta IOF
      expect(mp5k30d.irRatePercent, closeTo(22.5, 0.01));
      expect(mp5k30d.netProfitCents, greaterThan(5000));

      final mp5k10d = FinanceYieldSimulator.simulate(
        principalCents: 500000,
        calendarDays: 10,
      );
      expect(mp5k10d.iofCents, greaterThan(0)); // < 30 dias cobra IOF

      // Teto Meli+ R$ 10 mil: acima de R$ 10k o excedente rende 100% CDI
      final capped = FinanceYieldSimulator.simulate(
        principalCents: 2000000,
        calendarDays: 365,
        applyMercadoPagoTierCap: true,
      );
      final uncapped = FinanceYieldSimulator.simulate(
        principalCents: 2000000,
        calendarDays: 365,
        applyMercadoPagoTierCap: false,
      );
      expect(capped.grossProfitCents, lessThan(uncapped.grossProfitCents));
      expect(capped.irRatePercent, closeTo(17.5, 0.01));
    });

    test('Conversão para recorrência, edição com shift de data sem aprovar futuro manualmente, dia 31 e 56 semanas', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = FinanceRepository(db: db);

      await repo.upsertAccount(
        const FinanceAccount(
          id: 'acc-rec',
          name: 'Conta Fixa',
          balanceCents: 1000000,
        ),
      );

      // Lançamento inicialmente NÃO recorrente no dia 31
      const singleTx = FinanceTransaction(
        id: 'tx-convert-1',
        type: FinanceTransactionType.expense,
        amountCents: 10000,
        description: 'Aluguel',
        category: 'Moradia',
        accountId: 'acc-rec',
        dateIso: '2027-01-31',
        status: FinanceTransactionStatus.paid,
      );
      await repo.recordTransaction(singleTx);

      // Converte para mensal contínua (ancora dia 31 -> fev 28 -> mar 31!)
      await repo.convertToRecurringSeries(
        anchorOld: singleTx,
        editedTemplate: singleTx.copyWith(
          recurrence: FinanceRecurrence.monthly,
          autoExecuteOnDueDate: true,
        ),
        continuous: true,
        referenceNow: DateTime(2027, 1, 15),
      );

      var ledger = await repo.loadLedger();
      final janAfterConvert = ledger.transactions
          .where((t) => t.dateIso == '2027-01-31')
          .single;
      final febTx = ledger.transactions
          .where((t) => t.dateIso == '2027-02-28')
          .single;
      final marTx = ledger.transactions
          .where((t) => t.dateIso == '2027-03-31')
          .single;
      expect(febTx.recurrence, FinanceRecurrence.monthly);
      expect(febTx.recurrenceAnchorDay, 31);
      expect(febTx.status, FinanceTransactionStatus.pending);
      expect(janAfterConvert.recurrenceGroupId, febTx.recurrenceGroupId);
      expect(marTx.recurrenceAnchorDay, 31);

      // Edita Fev para dia 25 e valor R$ 150,00 (thisAndFuture, updateDateForSingleOnly: false)
      // Mesmo com template.status == paid, futuros DEVEM continuar pending + autoExecute!
      await repo.updateSeriesTransactions(
        anchorOld: febTx,
        editedTemplate: febTx.copyWith(
          dateIso: '2027-02-25',
          amountCents: 15000,
          status: FinanceTransactionStatus.paid,
          autoExecuteOnDueDate: true,
        ),
        scope: FinanceSeriesScope.thisAndFuture,
        updateDateForSingleOnly: false,
        referenceNow: DateTime(2027, 2, 1),
      );

      ledger = await repo.loadLedger();
      final janCheck = ledger.transactions
          .where((t) => t.id == janAfterConvert.id)
          .single;
      expect(janCheck.amountCents, 10000); // Passado intacto!

      final marShifted = ledger.transactions
          .where((t) => t.dateIso == '2027-03-25')
          .single;
      expect(marShifted.amountCents, 15000);
      expect(marShifted.status, FinanceTransactionStatus.pending);
      expect(marShifted.autoExecuteOnDueDate, isTrue);

      // Quando chega abril (2027-04-26), processDueAutomaticTransactions efetiva Mar e Abr sem pular!
      final balBeforeAuto = ledger.accounts.single.balanceCents;
      expect(balBeforeAuto, 975000); // Jan (-10k) + Feb anchor (-15k)
      await repo.processDueAutomaticTransactions(DateTime(2027, 4, 26));
      ledger = await repo.loadLedger();
      expect(
        ledger.transactions
            .where((t) => t.dateIso == '2027-02-25')
            .single
            .status,
        FinanceTransactionStatus.paid,
      );
      expect(
        ledger.transactions
            .where((t) => t.dateIso == '2027-03-25')
            .single
            .status,
        FinanceTransactionStatus.paid,
      );
      expect(
        ledger.transactions
            .where((t) => t.dateIso == '2027-04-25')
            .single
            .status,
        FinanceTransactionStatus.paid,
      );
      // Descontou Mar + Abr (2 * R$ 150,00 = R$ 300,00), totalizando R$ 945.000 centavos
      expect(ledger.accounts.single.balanceCents, balBeforeAuto - 30000);
      expect(ledger.accounts.single.balanceCents, 945000);

      // Recorrência semanal contínua gera >= 56 semanas (>1 ano completo)
      expect(
        FinanceRepository.defaultContinuousCountFor(FinanceRecurrence.weekly),
        56,
      );
      await repo.recordRecurringSeries(
        baseTx: const FinanceTransaction(
          id: 'tx-wk-0',
          type: FinanceTransactionType.expense,
          amountCents: 5000,
          description: 'Feira Semanal',
          accountId: 'acc-rec',
          dateIso: '2027-01-04',
          status: FinanceTransactionStatus.pending,
          recurrence: FinanceRecurrence.weekly,
          autoExecuteOnDueDate: true,
        ),
        occurrences: FinanceRepository.defaultContinuousCountFor(
          FinanceRecurrence.weekly,
        ),
        continuous: true,
      );
      ledger = await repo.loadLedger();
      expect(
        ledger.transactions
            .where((t) => t.description == 'Feira Semanal')
            .length,
        56,
      );
    });

    testWidgets(
      'Compra 12x de R\$ 166,80 no cartão desconta limite total, gera fatura consolidada no vencimento, aceita pagamento parcial c/ taxas Mercado Pago e não lista 12 botões na Aba 1',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = FinanceRepository(db: db);

        final baseDate = DateTime.now();
        final purchaseIso =
            '${baseDate.year}-${baseDate.month.toString().padLeft(2, '0')}-02';

        await repo.upsertAccount(
          const FinanceAccount(
            id: 'acc-mp',
            name: 'Mercado Pago',
            balanceCents: 500000,
          ),
        );
        const card = FinanceCreditCard(
          id: 'card-mp',
          name: 'Cartão Mercado Pago',
          limitCents: 300000, // R$ 3.000,00
          closingDay: 10,
          dueDay: 17,
          linkedAccountId: 'acc-mp',
          autoPayFromLinkedAccount: true,
        );
        await repo.upsertCreditCard(card);

        await repo.recordInstallments(
          baseTx: FinanceTransaction(
            id: 'tx-12x-0',
            type: FinanceTransactionType.expense,
            amountCents: 16680, // R$ 166,80/mês
            description: 'Notebook 12x',
            category: 'Outros',
            creditCardId: card.id,
            dateIso: purchaseIso,
            status: FinanceTransactionStatus.pending,
          ),
          totalInstallments: 12,
          amountIsPerInstallment: true,
        );

        var ledger = await repo.loadLedger();
        var st = ledger.cardStatement(
          card,
          DateTime(baseDate.year, baseDate.month, 3),
        );
        expect(st.totalOpenCents, 200160); // 12 * 166,80 = R$ 2.001,60
        expect(st.availableLimitCents, 99840); // 3000 - 2001,60 = R$ 998,40

        // Verifica criação das 12 saídas consolidadas da fatura na data de vencimento (dia 17)
        final scheduledBills = ledger.transactions
            .where((t) => t.isScheduledCardBill && t.isCreditCardPayment)
            .toList();
        expect(scheduledBills.length, 12);
        expect(scheduledBills.every((b) => b.amountCents == 16680), isTrue);
        expect(scheduledBills.every((b) => b.dateIso.endsWith('-17')), isTrue);

        // Pagamento parcial na fatura 1: paga R$ 66,80 e financia R$ 100,00 no Rotativo Mercado Pago (18,01% + IOF)
        final firstDue = FinanceLedger.cardDueDateForPurchase(
          card,
          DateTime.parse(purchaseIso),
        );
        ledger = await repo.payCreditCardAmount(
          cardId: card.id,
          paymentAccountId: 'acc-mp',
          referenceDate: DateTime(firstDue.year, firstDue.month, firstDue.day),
          invoiceYear: firstDue.year,
          invoiceMonth: firstDue.month,
          partialAmountCents: 6680,
          financingPlan: const FinanceCardPartialFinancingPlan(
            strategy: CardPartialPaymentStrategy.revolving,
            monthlyRatePct: MercadoPagoCardRates.defaultRevolvingMonthlyPct,
          ),
        );

        // Banco saiu R$ 66,80 -> R$ 4.933,20
        expect(ledger.accounts.single.balanceCents, 493320);

        // Saldo restante R$ 100,00 + encargos Mercado Pago (juros + IOF) entrou na fatura seguinte
        final month2Due = DateTime(firstDue.year, firstDue.month + 1, 17);
        final simExpected = MercadoPagoCardRates.simulateRevolving(
          principalCents: 10000,
          monthlyRatePct: MercadoPagoCardRates.defaultRevolvingMonthlyPct,
        );
        final sheetMonth2 = ledger.buildMonthBalanceSheet(
          month2Due.year,
          month2Due.month,
          anchorNow: DateTime(firstDue.year, firstDue.month, firstDue.day),
        );
        expect(
          sheetMonth2.cardBills.single.pendingCents,
          16680 + simExpected.totalFinancedWithChargesCents,
        );

        // UI Aba 1 NÃO lista as 11 parcelas individuais como "Pagar", exibe apenas Fatura consolidada
        final fakeAuth = _FakeBiometricAuthService(
          unlocked: true,
          allowAuthenticate: true,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              biometricAuthServiceProvider.overrideWithValue(fakeAuth),
            ],
            child: const MaterialApp(
              localizationsDelegates: [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: [Locale('pt', 'BR')],
              home: FinanceScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Notebook 12x (1/12)'), findsNothing);
        final cardViewBtn = find.byKey(Key('btn_summary_view_card_${card.id}'));
        await tester.scrollUntilVisible(
          cardViewBtn,
          200,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('finance_summary_listview')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Disponível:'), findsWidgets);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );

    test('Limite do cartão desconta assinatura do ciclo aberto atual, gera saída automática de fatura e balancete fecha soma 100%', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = FinanceRepository(db: db);

      await repo.upsertAccount(
        const FinanceAccount(
          id: 'acc-nubank',
          name: 'Nubank',
          balanceCents: 500000, // R$ 5.000,00
        ),
      );
      const card = FinanceCreditCard(
        id: 'card-nu',
        name: 'Nu Gold',
        limitCents: 300000, // R$ 3.000,00
        closingDay: 5,
        dueDay: 12,
        linkedAccountId: 'acc-nubank',
        autoPayFromLinkedAccount: true,
      );
      await repo.upsertCreditCard(card);

      // Compra recorrente no ciclo aberto atual (dia 11/12, após fechamento 05, antes do vencimento 12/12 -> vence 12/01/2027)
      final today = DateTime(2026, 12, 11);
      await repo.recordRecurringSeries(
        baseTx: FinanceTransaction(
          id: 'tx-sub-1',
          type: FinanceTransactionType.expense,
          amountCents: 5000, // R$ 50,00
          description: 'Streaming Mensal',
          category: 'Assinaturas & Streaming',
          creditCardId: card.id,
          dateIso: '2026-12-11',
          status: FinanceTransactionStatus.pending,
          recurrence: FinanceRecurrence.monthly,
          autoExecuteOnDueDate: true,
        ),
        occurrences: 12,
        referenceNow: today,
      );
      // Compra avulsa no mesmo ciclo aberto (vence 12/01/2027)
      await repo.recordTransaction(
        FinanceTransaction(
          id: 'tx-single-1',
          type: FinanceTransactionType.expense,
          amountCents: 45000, // R$ 450,00
          description: 'Supermercado Dezembro',
          category: 'Mercado / Supermercado',
          creditCardId: card.id,
          dateIso: '2026-12-11',
          status: FinanceTransactionStatus.pending,
        ),
      );

      var ledger = await repo.loadLedger();
      final st = ledger.cardStatement(card, today);
      expect(st.futureCyclesCents, 50000); // R$ 50 + R$ 450 = R$ 500,00
      expect(st.availableLimitCents, 250000); // R$ 3.000 - R$ 500 = R$ 2.500,00

      // Mesmo se removermos a fatura agendada manualmente (simulando legado/sync),
      // processDueAutomaticTransactions(today) com changes==0 deve recriar cc_bill_ como saída automática.
      final withoutBills = ledger.copyWith(
        transactions: ledger.transactions
            .where((t) => !t.isScheduledCardBill)
            .toList(),
      );
      await repo.saveLedger(withoutBills);
      final report = await repo.processDueAutomaticTransactions(today);
      ledger = report.ledger;
      final janBill = ledger.transactions
          .where((t) => t.id == 'cc_bill_${card.id}_2027_01')
          .firstOrNull;
      expect(janBill, isNotNull);
      expect(janBill!.amountCents, 50000);
      expect(janBill.autoExecuteOnDueDate, isTrue);
      expect(janBill.accountId, 'acc-nubank');
      expect(janBill.invoiceYear, 2027);
      expect(janBill.invoiceMonth, 1);

      // Pagamento parcial de R$ 200,00 na fatura de Jan/2027 (em Jan/2027)
      ledger = await repo.payCreditCardAmount(
        cardId: card.id,
        paymentAccountId: 'acc-nubank',
        referenceDate: DateTime(2027, 1, 5),
        invoiceYear: 2027,
        invoiceMonth: 1,
        partialAmountCents: 20000,
      );
      final janSheet = ledger.buildMonthBalanceSheet(
        2027,
        1,
        anchorNow: DateTime(2027, 1, 5),
      );
      final catSum = janSheet.categoryBreakdown.fold<int>(
        0,
        (s, c) => s + c.totalCents,
      );
      final catRealizedSum = janSheet.categoryBreakdown.fold<int>(
        0,
        (s, c) => s + c.realizedCents,
      );
      final catPendingSum = janSheet.categoryBreakdown.fold<int>(
        0,
        (s, c) => s + c.pendingCents,
      );
      final pctSum = janSheet.categoryBreakdown.fold<double>(
        0.0,
        (s, c) => s + c.sharePct,
      );
      expect(janSheet.totalExpenseCents, 50000);
      expect(catSum, janSheet.totalExpenseCents);
      expect(catRealizedSum, janSheet.realizedExpenseCents);
      expect(
        catPendingSum,
        janSheet.pendingExpenseNonCardCents +
            janSheet.projectedRecurringExpenseCents +
            janSheet.creditCardBillsCents,
      );
      expect(pctSum, closeTo(100.0, 0.05));
    });
  });
}
