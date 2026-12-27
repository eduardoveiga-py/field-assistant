import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/finance/finance_models.dart';

void main() {
  const card = FinanceCreditCard(
    id: 'mp-1',
    name: 'Mercado Pago',
    limitCents: 100000, // R$ 1.000,00
    closingDay: 28,
    dueDay: 4,
  );

  test('paid advance payment in empty Dez/26 immediately frees limit against Jan/27 open charges', () {
    final now = DateTime(2026, 12, 24);
    final ledger = FinanceLedger(
      updatedAt: now,
      creditCards: const [card],
      transactions: const [
        FinanceTransaction(
          id: 'tx-jan-open',
          type: FinanceTransactionType.expense,
          amountCents: 84702, // R$ 847,02 (ciclo atual -> vence 04/01/2027)
          description: 'Compras Dezembro',
          category: 'Outros',
          creditCardId: 'mp-1',
          dateIso: '2026-12-20',
          status: FinanceTransactionStatus.pending,
        ),
        FinanceTransaction(
          id: 'tx-future-inst',
          type: FinanceTransactionType.expense,
          amountCents:
              50290, // R$ 502,90 (parcelas futuras -> vence 04/02/2027)
          description: 'Parcela futura',
          category: 'Outros',
          creditCardId: 'mp-1',
          dateIso: '2027-01-10',
          status: FinanceTransactionStatus.pending,
          installmentIndex: 2,
          installmentTotal: 2,
        ),
        FinanceTransaction(
          id: 'tx-adv-dec',
          type: FinanceTransactionType.expense,
          amountCents: 6190, // R$ 61,90 pago em Dez/26 (sem compras em Dez/26)
          description: 'Pagamento Parcial Fatura Mercado Pago (Dez/26)',
          category: 'Cartão de Crédito',
          creditCardId: 'mp-1',
          dateIso: '2026-12-23',
          status: FinanceTransactionStatus.paid,
          isCreditCardPayment: true,
          invoiceYear: 2026,
          invoiceMonth: 12,
        ),
      ],
    );

    final st = ledger.cardStatement(card, now);
    // 847,02 - 61,90 = 785,12 no ciclo atual
    expect(st.currentCycleCents, 78512);
    // 502,90 nas parcelas futuras
    expect(st.futureCyclesCents, 50290);
    // Total ocupado = 1.288,02 (antes era 1.349,92!)
    expect(st.totalOpenCents, 128802);
    expect(st.availableLimitCents, -28802);
  });

  test(
    'settled historical bill does not double-count payment as advance credit',
    () {
      final now = DateTime(2026, 12, 24);
      final ledger = FinanceLedger(
        updatedAt: now,
        creditCards: const [card],
        transactions: const [
          // Compra já paga de Nov/26 (venceu em Dez/26)
          FinanceTransaction(
            id: 'tx-nov-paid',
            type: FinanceTransactionType.expense,
            amountCents: 10000,
            description: 'Compra antiga',
            category: 'Outros',
            creditCardId: 'mp-1',
            dateIso: '2026-11-10',
            status: FinanceTransactionStatus.paid,
          ),
          // Pagamento exato da fatura Dez/26
          FinanceTransaction(
            id: 'tx-dec-bill-pay',
            type: FinanceTransactionType.expense,
            amountCents: 10000,
            description: 'Pagamento Fatura Dez/26',
            category: 'Cartão de Crédito',
            creditCardId: 'mp-1',
            dateIso: '2026-12-04',
            status: FinanceTransactionStatus.paid,
            isCreditCardPayment: true,
            invoiceYear: 2026,
            invoiceMonth: 12,
          ),
          // Compra pendente de Dez/26 (vence Jan/27)
          FinanceTransaction(
            id: 'tx-dec-open',
            type: FinanceTransactionType.expense,
            amountCents: 50000,
            description: 'Compra atual',
            category: 'Outros',
            creditCardId: 'mp-1',
            dateIso: '2026-12-15',
            status: FinanceTransactionStatus.pending,
          ),
        ],
      );

      final st = ledger.cardStatement(card, now);
      // Os R$ 100,00 pagos em Dez/26 quitaram a compra de R$ 100,00 -> ZERO crédito excedente!
      expect(st.currentCycleCents, 50000);
      expect(st.futureCyclesCents, 0);
      expect(st.totalOpenCents, 50000);
      expect(st.availableLimitCents, 50000);
    },
  );

  test(
    'payment exceeding settled historical bill only credits the true excess',
    () {
      final now = DateTime(2026, 12, 24);
      final ledger = FinanceLedger(
        updatedAt: now,
        creditCards: const [card],
        transactions: const [
          FinanceTransaction(
            id: 'tx-nov-paid',
            type: FinanceTransactionType.expense,
            amountCents: 10000,
            description: 'Compra antiga',
            category: 'Outros',
            creditCardId: 'mp-1',
            dateIso: '2026-11-10',
            status: FinanceTransactionStatus.paid,
          ),
          FinanceTransaction(
            id: 'tx-dec-pay-over',
            type: FinanceTransactionType.expense,
            amountCents:
                16190, // 100,00 quitou Nov/26 + 61,90 adiantamento real!
            description: 'Pagamento maior',
            category: 'Cartão de Crédito',
            creditCardId: 'mp-1',
            dateIso: '2026-12-23',
            status: FinanceTransactionStatus.paid,
            isCreditCardPayment: true,
            invoiceYear: 2026,
            invoiceMonth: 12,
          ),
          FinanceTransaction(
            id: 'tx-dec-open',
            type: FinanceTransactionType.expense,
            amountCents: 50000,
            description: 'Compra atual',
            category: 'Outros',
            creditCardId: 'mp-1',
            dateIso: '2026-12-15',
            status: FinanceTransactionStatus.pending,
          ),
        ],
      );

      final st = ledger.cardStatement(card, now);
      // 500,00 - 61,90 = 438,10
      expect(st.currentCycleCents, 43810);
      expect(st.availableLimitCents, 56190);
    },
  );
}
