import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/finance/finance_models.dart';

void main() {
  test('computeAccountRunningBalances calculates exact bank statement balance after each paid movement', () {
    final now = DateTime(2026, 12, 25);
    const acc = FinanceAccount(
      id: 'acc-1',
      name: 'Mercado Pago',
      balanceCents: 95000, // saldo atual: R$ 950,00
    );
    final ledger = FinanceLedger(
      updatedAt: now,
      accounts: const [acc],
      transactions: const [
        FinanceTransaction(
          id: 't1',
          type: FinanceTransactionType.income,
          amountCents: 100000, // +1.000,00 em 20/12 -> saldo = 1.000,00
          description: 'Salário',
          accountId: 'acc-1',
          dateIso: '2026-12-20',
          status: FinanceTransactionStatus.paid,
        ),
        FinanceTransaction(
          id: 't2',
          type: FinanceTransactionType.expense,
          amountCents: 5000, // -50,00 em 22/12 -> saldo = 950,00
          description: 'Meli +',
          accountId: 'acc-1',
          dateIso: '2026-12-22',
          status: FinanceTransactionStatus.paid,
        ),
        // Compra no cartão (não afeta o saldo da conta até pagar fatura)
        FinanceTransaction(
          id: 't-card',
          type: FinanceTransactionType.expense,
          amountCents: 30000,
          description: 'Compra no cartão',
          creditCardId: 'card-1',
          dateIso: '2026-12-23',
          status: FinanceTransactionStatus.pending,
        ),
        // Despesa futura pendente (não entrou no saldo atual ainda)
        FinanceTransaction(
          id: 't-pending',
          type: FinanceTransactionType.expense,
          amountCents: 20000,
          description: 'Conta futura',
          accountId: 'acc-1',
          dateIso: '2026-12-28',
          status: FinanceTransactionStatus.pending,
        ),
      ],
    );

    final balances = ledger.computeAccountRunningBalances();
    expect(balances['t2'], 95000);
    expect(balances['t1'], 100000);
    expect(balances.containsKey('t-card'), isFalse);
    expect(balances.containsKey('t-pending'), isFalse);
  });
}
