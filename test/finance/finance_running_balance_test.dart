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

  test('computeDefaultAccountBalancesInOrder keeps default bank balance even for cash wallet outflows', () {
    final now = DateTime(2026, 12, 25);
    const mp = FinanceAccount(
      id: 'mp',
      name: 'Mercado Pago',
      type: FinanceAccountType.checking,
      balanceCents: 62751,
    );
    const wallet = FinanceAccount(
      id: 'cash',
      name: 'Dinheiro em mãos',
      type: FinanceAccountType.wallet,
      balanceCents: 10700,
    );
    final txs = const [
      FinanceTransaction(
        id: 'tx-cash',
        type: FinanceTransactionType.expense,
        amountCents: 800,
        description: 'Sabão em pó',
        accountId: 'cash',
        dateIso: '2026-12-23',
        status: FinanceTransactionStatus.paid,
      ),
      FinanceTransaction(
        id: 'tx-mp-1',
        type: FinanceTransactionType.expense,
        amountCents: 3200,
        description: 'Pão',
        accountId: 'mp',
        dateIso: '2026-12-22',
        status: FinanceTransactionStatus.paid,
      ),
      FinanceTransaction(
        id: 'tx-mp-2',
        type: FinanceTransactionType.expense,
        amountCents: 4288,
        description: 'Compras',
        accountId: 'mp',
        dateIso: '2026-12-22',
        status: FinanceTransactionStatus.paid,
      ),
    ];
    final ledger = FinanceLedger(
      updatedAt: now,
      accounts: const [wallet, mp], // mesmo com carteira primeiro, escolhe MP!
      transactions: txs,
    );
    expect(ledger.defaultBankAccount?.id, 'mp');
    final map = ledger.computeDefaultAccountBalancesInOrder(txs);
    // Saída em dinheiro não altera o saldo de Mercado Pago (627,51)
    expect(map['tx-cash'], isNull);
    expect(map['tx-mp-1'], 62751);
    expect(map['tx-mp-2'], 65951);

    final full = ledger.computeStatementBalancesInOrder(txs);
    // Carteira Dinheiro em mãos mostra o próprio total (107,00)
    expect(full['tx-cash']?.isWallet, isTrue);
    expect(full['tx-cash']?.balanceCents, 10700);
  });

  test('computeStatementBalancesInOrder projects future pending movements forward from current balance', () {
    final now = DateTime(2026, 12, 25);
    const mp = FinanceAccount(
      id: 'mp',
      name: 'Mercado Pago',
      type: FinanceAccountType.checking,
      balanceCents: 54571, // R$ 545,71
    );
    final txsDesc = const [
      FinanceTransaction(
        id: 'tx-tim',
        type: FinanceTransactionType.expense,
        amountCents: 3890, // -38,90 pendente
        description: 'TIM Black',
        accountId: 'mp',
        dateIso: '2026-12-30',
        status: FinanceTransactionStatus.pending,
      ),
      FinanceTransaction(
        id: 'tx-ajuda',
        type: FinanceTransactionType.income,
        amountCents: 464600, // +4.646,00 pendente
        description: 'Ajuda de manutenção',
        accountId: 'mp',
        dateIso: '2026-12-30',
        status: FinanceTransactionStatus.pending,
      ),
      FinanceTransaction(
        id: 'tx-card',
        type: FinanceTransactionType.expense,
        amountCents: 1390, // compra no cartão não altera conta corrente
        description: 'Prime Vídeo (1/12)',
        creditCardId: 'card-mp',
        dateIso: '2026-12-28',
        status: FinanceTransactionStatus.pending,
      ),
      FinanceTransaction(
        id: 'tx-shopee',
        type: FinanceTransactionType.expense,
        amountCents: 1990, // -19,90 pago
        description: 'Shopee VIP',
        accountId: 'mp',
        dateIso: '2026-12-24',
        status: FinanceTransactionStatus.paid,
      ),
      FinanceTransaction(
        id: 'tx-bolacha',
        type: FinanceTransactionType.expense,
        amountCents: 1500, // -15,00 pago
        description: 'Bolacha',
        accountId: 'mp',
        dateIso: '2026-12-20',
        status: FinanceTransactionStatus.paid,
      ),
    ];
    final ledger = FinanceLedger(
      updatedAt: now,
      accounts: const [mp],
      transactions: txsDesc,
    );
    final full = ledger.computeStatementBalancesInOrder(txsDesc);
    // Histórico (paid): andando para trás a partir de 545,71
    expect(full['tx-shopee']?.isProjected, isFalse);
    expect(full['tx-shopee']?.balanceCents, 54571);
    expect(full['tx-bolacha']?.balanceCents, 56561);
    // Cartão não afeta saldo bancário diretamente
    expect(full.containsKey('tx-card'), isFalse);
    // Projeção (pending): andando para frente (mais antigo -> mais recente)
    // tx-ajuda vem primeiro na ordem reversa: 545,71 + 4.646,00 = 5.191,71
    expect(full['tx-ajuda']?.isProjected, isTrue);
    expect(full['tx-ajuda']?.balanceCents, 519171);
    // tx-tim vem depois: 5.191,71 - 38,90 = 5.152,81
    expect(full['tx-tim']?.isProjected, isTrue);
    expect(full['tx-tim']?.balanceCents, 515281);
  });
}
