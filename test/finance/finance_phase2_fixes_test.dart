import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/finance/finance_models.dart';
import 'package:ministerio_pessoal/finance/finance_repository.dart';

void main() {
  late AppDatabase db;
  late FinanceRepository repo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = FinanceRepository(db: db);
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'cardStatement reduces totalOpenCents using advance/excess card payments',
    () {
      const card = FinanceCreditCard(
        id: 'mp-1',
        name: 'Mercado Pago',
        limitCents: 100000,
        closingDay: 28,
        dueDay: 4,
      );
      final now = DateTime(2026, 12, 23);
      final ledger = FinanceLedger(
        updatedAt: now,
        creditCards: const [card],
        transactions: const [
          FinanceTransaction(
            id: 'tx-open-1',
            type: FinanceTransactionType.expense,
            amountCents: 60000,
            description: 'Compra atual',
            category: 'Outros',
            creditCardId: 'mp-1',
            dateIso: '2026-12-10',
            status: FinanceTransactionStatus.pending,
          ),
          FinanceTransaction(
            id: 'tx-future-1',
            type: FinanceTransactionType.expense,
            amountCents: 30000,
            description: 'Parcela 2/2',
            category: 'Outros',
            creditCardId: 'mp-1',
            dateIso: '2027-01-10',
            status: FinanceTransactionStatus.pending,
            installmentIndex: 2,
            installmentTotal: 2,
          ),
          FinanceTransaction(
            id: 'tx-pay-over',
            type: FinanceTransactionType.expense,
            amountCents: 70000,
            description: 'Pagamento antecipado',
            category: 'Cartão de Crédito',
            creditCardId: 'mp-1',
            dateIso: '2026-12-20',
            status: FinanceTransactionStatus.paid,
            isCreditCardPayment: true,
            invoiceYear: 2027,
            invoiceMonth: 1,
          ),
        ],
      );

      final st = ledger.cardStatement(card, now);
      // 600 + 300 - 700 = 200
      expect(st.totalOpenCents, 20000);
      expect(st.availableLimitCents, 80000);
    },
  );

  test('recordRecurringSeries does not synthesize cc_bill_ rows beyond 12 months for yearly card subscriptions', () async {
    const card = FinanceCreditCard(
      id: 'mp-card',
      name: 'Mercado Pago',
      limitCents: 100000,
      closingDay: 28,
      dueDay: 4,
    );
    await repo.upsertCreditCard(card);
    final now = DateTime.now();
    final tx = FinanceTransaction(
      id: 'nextdns-0',
      type: FinanceTransactionType.expense,
      amountCents: 7900,
      description: 'NextDNS',
      category: 'Assinaturas',
      creditCardId: card.id,
      dateIso: '${now.year}-${now.month.toString().padLeft(2, '0')}-10',
      status: FinanceTransactionStatus.pending,
      recurrence: FinanceRecurrence.yearly,
    );

    final ledger = await repo.recordRecurringSeries(
      baseTx: tx,
      occurrences: 10,
      continuous: true,
      referenceNow: now,
    );

    final scheduledBills = ledger.transactions
        .where((t) => t.isScheduledCardBill || t.id.startsWith('cc_bill_'))
        .toList();
    final horizon = DateTime(now.year, now.month + 13, 0);
    for (final bill in scheduledBills) {
      final dt = bill.parsedDate;
      expect(dt, isNotNull);
      expect(dt!.isAfter(horizon), isFalse);
    }
    expect(scheduledBills.length, lessThanOrEqualTo(2));
  });
}
