import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/finance/finance_models.dart';

void main() {
  test('FinanceLedger separates cash on hand (wallet) from bank accounts', () {
    final ledger = FinanceLedger(
      updatedAt: DateTime(2026, 12, 23),
      accounts: const [
        FinanceAccount(
          id: 'bank-1',
          name: 'Nubank',
          type: FinanceAccountType.checking,
          balanceCents: 150000,
        ),
        FinanceAccount(
          id: 'cash-1',
          name: 'Dinheiro em mãos',
          type: FinanceAccountType.wallet,
          balanceCents: 25000,
        ),
        FinanceAccount(
          id: 'cash-hidden',
          name: 'Troco excluído',
          type: FinanceAccountType.wallet,
          balanceCents: 5000,
          includeInTotal: false,
        ),
      ],
    );

    expect(ledger.walletAccounts.length, 2);
    expect(ledger.cashOnHandBalanceCents, 25000);
    expect(ledger.bankAccountsBalanceCents, 150000);
    expect(ledger.totalConsolidatedBalanceCents, 175000);
  });
}
