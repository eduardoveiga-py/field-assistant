# Impact Assessment: Finance Card Limit, Auto-Bill Outflow in Lançamentos & Balancete Category Distribution

## 1. Problem & Desired Outcome
Three user-reported defects in the Finance module:
1. **Credit card limit appears full ("sempre que eu olho aparece o limite cheio")**:
   - Recurring subscriptions on a credit card (`recurrence != none && !isInstallment`) launched when `today` is between `closingDay + 1` and `dueDay` were skipped by `cardStatement()` because `isFutureSubscription` compared `due.isAfter(nextDue)` instead of `due.isAfter(cardDueDateForPurchase(card, today))`.
   - In `_openTransactionDialog`, `DropdownButtonFormField<FinanceTransactionStatus>` used `initialValue: status` without a `Key`, so switching from `Conta / PIX` (`paid`) to `Cartão de Crédito` (`pending`) left the dropdown visually displaying `"Fatura já paga (não ocupa)"`.
2. **Card bill payment as automatic outflow in Lançamentos**:
   - `processDueAutomaticTransactions()` returned early when `changes == 0` without running `_syncScheduledCardBills()`, leaving existing/synced/imported card purchases without a consolidated `cc_bill_YYYY_MM` entry until another mutation occurred.
   - In Lançamentos (`_buildTransactionsTab`), `cc_bill_*` and `isCreditCardPayment` rows passed their due date into `cardDueDateForPurchase()`, displaying the wrong invoice month (`Fatura MM+1/YYYY` when `dueDay > closingDay`), and hid the debited bank account name.
3. **Balancete "Distribuição de Gastos" sum mismatch**:
   - In `_computeSingleMonthFlow()`, when a credit card cycle had partial or advance payments (`partialPaid > 0` while `rawPending > 0`), `cardPendingBillsTotal` was reduced to `remainingPending = rawPending - partialPaid`, but `catPendingExp` still contained the full `rawPending` (and `catRealizedExp['Cartão de Crédito']` also contained `partialPaid` if paid in the same month). Thus `sum(categoryBreakdown.totalCents) != sheet.totalExpenseCents`.
   - Projected recurrences also did not filter out accounts with `includeInTotal == false` (`excludedAccIds`).

## 2. Affected Files
- `lib/finance/finance_models.dart` (`cardStatement`, `_computeSingleMonthFlow`)
- `lib/finance/finance_repository.dart` (`processDueAutomaticTransactions` + `_syncScheduledCardBills` helper)
- `lib/ui/screens/finance_screen.dart` (`_buildTransactionsTab` card payment subtitle/invoice month, `_openTransactionDialog` status dropdown key)
- `test/finance/finance_module_test.dart` (regression tests for all 3 fixes)

## 3. Data-Flow, Offline-First & Sync Safety
- No Drift schema changes, no Supabase RLS/schema changes, no E2EE flag changes.
- `_syncScheduledCardBills` only persists when `transactions` or `deletedItems` actually change, avoiding unnecessary KV/sync writes on every screen open.
- Category distribution maintains the exact accounting invariant:
  - `sum(categoryBreakdown.realizedCents) == realizedExpenseCents`
  - `sum(categoryBreakdown.pendingCents) == pendingExpenseNonCardCents + projectedRecurringExpenseCents + creditCardBillsCents` (0 for past months)
  - `sum(categoryBreakdown.totalCents) == totalExpenseCents`

## 4. Test Plan & Rollback
- Run `.\tool\pre_push.ps1` and `flutter test test/finance/finance_module_test.dart test/finance/finance_multi_device_sync_test.dart`.
- Rollback: `git revert` of the single commit on `feat/second-brain-ux-and-bugfixes`.
