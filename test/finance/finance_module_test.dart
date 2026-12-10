import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/core/biometric_auth_service.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/finance/finance_models.dart';
import 'package:ministerio_pessoal/finance/finance_pdf_service.dart';
import 'package:ministerio_pessoal/finance/finance_repository.dart';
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
  });
}
