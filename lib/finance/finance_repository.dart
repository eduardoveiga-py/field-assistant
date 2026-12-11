import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../database/app_database.dart';
import '../sync/synced_kv_bridge.dart';
import 'finance_attachment_store.dart';
import 'finance_category_catalog.dart';
import 'finance_models.dart';
import 'finance_statement_importer.dart';

/// Repositório Offline-First + E2EE para o módulo Finanças.
class FinanceRepository {
  static const String ledgerKvKey = 'finance_ledger_v1';
  static const int maxInlineBase64Bytes = 250 * 1024;

  final AppDatabase db;
  final Uuid _uuid = const Uuid();

  FinanceRepository({required this.db});

  Stream<FinanceLedger> watchLedger() {
    return (db.select(db.appKvStore)..where((t) => t.key.equals(ledgerKvKey)))
        .watchSingleOrNull()
        .map((row) => _decodeLedger(row?.value));
  }

  Future<FinanceLedger> loadLedger() async {
    final row = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.equals(ledgerKvKey))).getSingleOrNull();
    return _decodeLedger(row?.value);
  }

  FinanceLedger _decodeLedger(String? raw) {
    if (raw == null || raw.trim().isEmpty) return FinanceLedger.empty();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return FinanceLedger.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (e, st) {
      AppLogger.warning('Falha ao decodificar ledger financeiro', e, st);
    }
    return FinanceLedger.empty();
  }

  Future<FinanceLedger> saveLedger(FinanceLedger ledger) async {
    final stamped = ledger.copyWith(updatedAt: DateTime.now().toUtc());
    final encoded = jsonEncode(stamped.toJson());
    final now = DateTime.now().toUtc();
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: ledgerKvKey,
            value: encoded,
            updatedAt: drift.Value(now),
          ),
        );
    await SyncedKvBridge.publishKvChange(db, key: ledgerKvKey, value: encoded);
    return stamped;
  }

  // ===========================================================================
  // CONTAS & PIX
  // ===========================================================================

  Future<FinanceLedger> upsertAccount(FinanceAccount account) async {
    final ledger = await loadLedger();
    final list = List<FinanceAccount>.from(ledger.accounts);
    final idx = list.indexWhere((a) => a.id == account.id);
    if (idx >= 0) {
      list[idx] = account;
    } else {
      list.add(account);
    }
    return saveLedger(ledger.copyWith(accounts: list));
  }

  Future<FinanceLedger> deleteAccount(String id) async {
    final ledger = await loadLedger();
    return saveLedger(
      ledger.copyWith(
        accounts: ledger.accounts.where((a) => a.id != id).toList(),
      ),
    );
  }

  // ===========================================================================
  // CARTÕES DE CRÉDITO & PAGAMENTO DE FATURA
  // ===========================================================================

  Future<FinanceLedger> upsertCreditCard(FinanceCreditCard card) async {
    final ledger = await loadLedger();
    final list = List<FinanceCreditCard>.from(ledger.creditCards);
    final idx = list.indexWhere((c) => c.id == card.id);
    if (idx >= 0) {
      list[idx] = card;
    } else {
      list.add(card);
    }
    return saveLedger(ledger.copyWith(creditCards: list));
  }

  Future<FinanceLedger> deleteCreditCard(String id) async {
    final ledger = await loadLedger();
    return saveLedger(
      ledger.copyWith(
        creditCards: ledger.creditCards.where((c) => c.id != id).toList(),
      ),
    );
  }

  /// Paga total ou parcialmente uma fatura do cartão (ou adianta valor para liberar limite),
  /// debitando da conta bancária informada com total transparência contábil.
  Future<FinanceLedger> payCreditCardAmount({
    required String cardId,
    required String paymentAccountId,
    required DateTime referenceDate,
    int? invoiceYear,
    int? invoiceMonth,
    int? partialAmountCents,
  }) async {
    final ledger = await loadLedger();
    final card = ledger.creditCards.where((c) => c.id == cardId).firstOrNull;
    if (card == null) return ledger;

    final summary = ledger.cardStatement(card, referenceDate);
    final targetYear = invoiceYear ?? summary.nextDueDate.year;
    final targetMonth = invoiceMonth ?? summary.nextDueDate.month;

    var cyclePendingTotal = 0;
    final matchingIndices = <int>[];
    for (var i = 0; i < ledger.transactions.length; i++) {
      final t = ledger.transactions[i];
      if (t.creditCardId != card.id ||
          t.isCreditCardPayment ||
          t.type != FinanceTransactionType.expense ||
          t.status != FinanceTransactionStatus.pending) {
        continue;
      }
      final dt = t.parsedDate;
      if (dt == null) continue;
      final due = FinanceLedger.cardDueDateForPurchase(card, dt);
      final matchesTarget = (invoiceYear != null && invoiceMonth != null)
          ? (due.year == targetYear && due.month == targetMonth)
          : !due.isAfter(summary.nextDueDate);
      if (matchesTarget) {
        matchingIndices.add(i);
        cyclePendingTotal += t.amountCents;
      }
    }

    var partialAlreadyPaid = 0;
    for (final t in ledger.transactions) {
      if (t.creditCardId != card.id ||
          !t.isCreditCardPayment ||
          t.status != FinanceTransactionStatus.paid) {
        continue;
      }
      final dt = t.parsedDate;
      final py = t.invoiceYear ?? dt?.year;
      final pm = t.invoiceMonth ?? dt?.month;
      if (py == targetYear && pm == targetMonth) {
        partialAlreadyPaid += t.amountCents;
      }
    }

    final remainingOpen = (cyclePendingTotal - partialAlreadyPaid).clamp(
      0,
      1 << 62,
    );
    final payCents = partialAmountCents ?? remainingOpen;
    if (payCents <= 0) return ledger;

    final updatedTx = List<FinanceTransaction>.from(ledger.transactions);
    final isFullSettle = payCents >= remainingOpen && remainingOpen > 0;
    if (isFullSettle) {
      for (final idx in matchingIndices) {
        updatedTx[idx] = updatedTx[idx].copyWith(
          status: FinanceTransactionStatus.paid,
        );
      }
    }

    final payIso =
        '${referenceDate.year}-${referenceDate.month.toString().padLeft(2, '0')}-${referenceDate.day.toString().padLeft(2, '0')}';
    final ymLabel = FinanceFormatters.monthYearShort(targetYear, targetMonth);
    updatedTx.insert(
      0,
      FinanceTransaction(
        id: _uuid.v4(),
        type: FinanceTransactionType.expense,
        amountCents: payCents,
        description: isFullSettle
            ? 'Pagamento Fatura ${card.name} ($ymLabel)'
            : 'Abatimento Parcial Fatura ${card.name} ($ymLabel)',
        category: 'Cartão de Crédito',
        counterparty: card.issuer.isNotEmpty ? card.issuer : card.name,
        accountId: paymentAccountId,
        creditCardId: card.id,
        dateIso: payIso,
        status: FinanceTransactionStatus.paid,
        isCreditCardPayment: true,
        invoiceYear: targetYear,
        invoiceMonth: targetMonth,
      ),
    );

    final updatedAccounts = _applyBalanceDelta(
      ledger.accounts,
      accountId: paymentAccountId,
      deltaCents: -payCents,
    );

    return saveLedger(
      ledger.copyWith(accounts: updatedAccounts, transactions: updatedTx),
    );
  }

  /// Liquida todas as compras pendentes do ciclo atual do cartão,
  /// debitando da conta bancária informada com total transparência.
  Future<FinanceLedger> payCreditCardCycle({
    required String cardId,
    required String paymentAccountId,
    required DateTime referenceDate,
  }) => payCreditCardAmount(
    cardId: cardId,
    paymentAccountId: paymentAccountId,
    referenceDate: referenceDate,
  );

  // ===========================================================================
  // COFRINHOS & METAS
  // ===========================================================================

  Future<FinanceLedger> upsertPiggyBank(FinancePiggyBank piggy) async {
    final ledger = await loadLedger();
    final list = List<FinancePiggyBank>.from(ledger.piggyBanks);
    final idx = list.indexWhere((p) => p.id == piggy.id);
    if (idx >= 0) {
      list[idx] = piggy;
    } else {
      list.add(piggy);
    }
    return saveLedger(ledger.copyWith(piggyBanks: list));
  }

  Future<FinanceLedger> movePiggyBankAmount({
    required String piggyId,
    required int deltaCents,
    String? accountId,
    String? note,
  }) async {
    final ledger = await loadLedger();
    final idx = ledger.piggyBanks.indexWhere((p) => p.id == piggyId);
    if (idx < 0 || deltaCents == 0) return ledger;

    final piggy = ledger.piggyBanks[idx];
    final nextVal = (piggy.currentCents + deltaCents).clamp(0, 999999999);
    final nextPiggies = List<FinancePiggyBank>.from(ledger.piggyBanks);
    nextPiggies[idx] = piggy.copyWith(currentCents: nextVal);

    final now = DateTime.now();
    final iso =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    // Se o cofrinho NÃO estiver vinculado à conta (reserva separada), movimenta a conta origem
    var nextAccounts = ledger.accounts;
    if (accountId != null &&
        accountId.isNotEmpty &&
        (piggy.accountId == null || piggy.accountId!.isEmpty)) {
      nextAccounts = _applyBalanceDelta(
        nextAccounts,
        accountId: accountId,
        deltaCents: -deltaCents,
      );
    }

    final tx = FinanceTransaction(
      id: _uuid.v4(),
      type: FinanceTransactionType.transfer,
      amountCents: deltaCents.abs(),
      description: deltaCents > 0
          ? 'Aporte no cofrinho: ${piggy.name}'
          : 'Resgate do cofrinho: ${piggy.name}',
      category: 'Reserva / Cofrinho',
      accountId: accountId ?? piggy.accountId,
      piggyBankId: piggy.id,
      dateIso: iso,
      status: FinanceTransactionStatus.paid,
      notes: note ?? '',
    );

    return saveLedger(
      ledger.copyWith(
        accounts: nextAccounts,
        piggyBanks: nextPiggies,
        transactions: [tx, ...ledger.transactions],
      ),
    );
  }

  Future<FinanceLedger> deletePiggyBank(String id) async {
    final ledger = await loadLedger();
    return saveLedger(
      ledger.copyWith(
        piggyBanks: ledger.piggyBanks.where((p) => p.id != id).toList(),
      ),
    );
  }

  // ===========================================================================
  // LANÇAMENTOS (ENTRADAS, SAÍDAS, PARCELAS, FUTUROS) & COMPROVANTES
  // ===========================================================================

  Future<FinanceLedger> recordTransaction(FinanceTransaction tx) async {
    final ledger = await loadLedger();
    final txs = List<FinanceTransaction>.from(ledger.transactions);
    final existingIdx = txs.indexWhere((e) => e.id == tx.id);

    var nextAccounts = ledger.accounts;
    if (existingIdx >= 0) {
      // Reverte efeito anterior no saldo se era efetivado
      nextAccounts = _applyTransactionEffect(
        nextAccounts,
        txs[existingIdx],
        reverse: true,
      );
      txs[existingIdx] = tx;
    } else {
      txs.insert(0, tx);
    }

    nextAccounts = _applyTransactionEffect(nextAccounts, tx, reverse: false);
    return saveLedger(
      ledger.copyWith(accounts: nextAccounts, transactions: txs),
    );
  }

  /// Cria compra parcelada no cartão de crédito ou parcelamento futuro (ex: 1/12 .. 12/12).
  Future<FinanceLedger> recordInstallments({
    required FinanceTransaction baseTx,
    required int totalInstallments,
    bool amountIsPerInstallment = false,
  }) async {
    if (totalInstallments <= 1) {
      return recordTransaction(baseTx);
    }
    final ledger = await loadLedger();
    final txs = List<FinanceTransaction>.from(ledger.transactions);
    final startDate = baseTx.parsedDate ?? DateTime.now();
    final groupId = _uuid.v4();
    final perPartCents = amountIsPerInstallment
        ? baseTx.amountCents
        : (baseTx.amountCents ~/ totalInstallments);
    final remainder = amountIsPerInstallment
        ? 0
        : (baseTx.amountCents - (perPartCents * totalInstallments));

    for (var i = 0; i < totalInstallments; i++) {
      final targetMonth = DateTime(startDate.year, startDate.month + i, 1);
      final maxDay = DateTime(targetMonth.year, targetMonth.month + 1, 0).day;
      final dt = DateTime(
        targetMonth.year,
        targetMonth.month,
        startDate.day.clamp(1, maxDay),
      );
      final iso =
          '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

      txs.insert(
        0,
        baseTx.copyWith(
          id: _uuid.v4(),
          amountCents: perPartCents + (i == 0 ? remainder : 0),
          dateIso: iso,
          status: FinanceTransactionStatus.pending,
          installmentIndex: i + 1,
          installmentTotal: totalInstallments,
          installmentGroupId: groupId,
        ),
      );
    }

    return saveLedger(ledger.copyWith(transactions: txs));
  }

  /// Cria uma série recorrente concreta (semanal, mensal ou anual) garantindo que o mês
  /// inicial e todos os seguintes apareçam com o mesmo `recurrenceGroupId` e suporte a
  /// edição/exclusão por escopo (este, para frente, para trás ou toda a série).
  Future<FinanceLedger> recordRecurringSeries({
    required FinanceTransaction baseTx,
    int occurrences = 13,
    bool continuous = true,
    DateTime? referenceNow,
  }) async {
    if (baseTx.recurrence == FinanceRecurrence.none) {
      return recordTransaction(baseTx);
    }
    final ledger = await loadLedger();
    final now = referenceNow ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final startDate = baseTx.parsedDate ?? today;
    final groupId = (baseTx.recurrenceGroupId?.isNotEmpty ?? false)
        ? baseTx.recurrenceGroupId!
        : _uuid.v4();
    final count = occurrences.clamp(1, 60);

    final dates = <DateTime>[];
    for (var i = 0; i < count; i++) {
      if (baseTx.recurrence == FinanceRecurrence.monthly) {
        final ym = DateTime(startDate.year, startDate.month + i, 1);
        final maxDay = DateTime(ym.year, ym.month + 1, 0).day;
        dates.add(DateTime(ym.year, ym.month, startDate.day.clamp(1, maxDay)));
      } else if (baseTx.recurrence == FinanceRecurrence.yearly) {
        final y = startDate.year + i;
        final maxDay = DateTime(y, startDate.month + 1, 0).day;
        dates.add(DateTime(y, startDate.month, startDate.day.clamp(1, maxDay)));
      } else {
        dates.add(
          DateTime(
            startDate.year,
            startDate.month,
            startDate.day,
          ).add(Duration(days: 7 * i)),
        );
      }
    }

    String isoOf(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final endIso = continuous ? null : isoOf(dates.last);

    var accounts = ledger.accounts;
    final txs = List<FinanceTransaction>.from(ledger.transactions);
    for (var i = 0; i < dates.length; i++) {
      final dt = dates[i];
      final isFuture = dt.isAfter(today);
      final effectiveStatus = baseTx.creditCardId != null
          ? FinanceTransactionStatus.pending
          : (!isFuture &&
                    (baseTx.autoExecuteOnDueDate ||
                        i == 0 &&
                            baseTx.status == FinanceTransactionStatus.paid)
                ? FinanceTransactionStatus.paid
                : (isFuture
                      ? FinanceTransactionStatus.pending
                      : baseTx.status));
      final item = baseTx.copyWith(
        id: (i == 0 && baseTx.id.isNotEmpty) ? baseTx.id : _uuid.v4(),
        dateIso: isoOf(dt),
        status: effectiveStatus,
        recurrenceGroupId: groupId,
        recurrenceEndIso: endIso,
        clearRecurrenceEndIso: continuous,
      );
      txs.insert(0, item);
      accounts = _applyTransactionEffect(accounts, item, reverse: false);
    }

    txs.sort((a, b) => b.dateIso.compareTo(a.dateIso));
    return saveLedger(ledger.copyWith(accounts: accounts, transactions: txs));
  }

  List<int> _findSeriesTargetIndices(
    FinanceLedger ledger,
    FinanceTransaction anchorTx,
    FinanceSeriesScope scope,
  ) {
    if (scope == FinanceSeriesScope.onlyThis) {
      final idx = ledger.transactions.indexWhere((t) => t.id == anchorTx.id);
      return idx >= 0 ? [idx] : const [];
    }

    bool sameSeries(FinanceTransaction t) {
      if (t.id == anchorTx.id) return true;
      if (anchorTx.recurrenceGroupId != null &&
          anchorTx.recurrenceGroupId!.isNotEmpty &&
          t.recurrenceGroupId == anchorTx.recurrenceGroupId) {
        return true;
      }
      if (anchorTx.installmentGroupId != null &&
          anchorTx.installmentGroupId!.isNotEmpty &&
          t.installmentGroupId == anchorTx.installmentGroupId) {
        return true;
      }
      // Fallback seguro para séries antigas sem groupId
      if ((anchorTx.recurrenceGroupId?.isEmpty ?? true) &&
          (anchorTx.installmentGroupId?.isEmpty ?? true) &&
          anchorTx.recurrence != FinanceRecurrence.none) {
        return t.recurrence == anchorTx.recurrence &&
            t.type == anchorTx.type &&
            t.description.trim().toLowerCase() ==
                anchorTx.description.trim().toLowerCase() &&
            ledger.resolveCategoryMeta(t.category).name ==
                ledger.resolveCategoryMeta(anchorTx.category).name;
      }
      return false;
    }

    final indices = <int>[];
    for (var i = 0; i < ledger.transactions.length; i++) {
      final t = ledger.transactions[i];
      if (!sameSeries(t)) continue;
      if (scope == FinanceSeriesScope.allInSeries) {
        indices.add(i);
      } else if (scope == FinanceSeriesScope.thisAndFuture) {
        final cmp = t.dateIso.compareTo(anchorTx.dateIso);
        if (cmp > 0 || t.id == anchorTx.id || (cmp == 0 && sameSeries(t))) {
          indices.add(i);
        }
      } else if (scope == FinanceSeriesScope.thisAndPast) {
        final cmp = t.dateIso.compareTo(anchorTx.dateIso);
        if (cmp < 0 || t.id == anchorTx.id || (cmp == 0 && sameSeries(t))) {
          indices.add(i);
        }
      }
    }
    return indices;
  }

  /// Atualiza um lançamento isolado ou recorrente/parcelado conforme escopo escolhido
  /// (`onlyThis`, `thisAndFuture`, `thisAndPast`, `allInSeries`) preservando datas e saldos.
  Future<FinanceLedger> updateSeriesTransactions({
    required FinanceTransaction anchorOld,
    required FinanceTransaction editedTemplate,
    required FinanceSeriesScope scope,
    bool updateDateForSingleOnly = true,
    bool? applyStatusToSeries,
  }) async {
    if (scope == FinanceSeriesScope.onlyThis) {
      return recordTransaction(editedTemplate);
    }
    final ledger = await loadLedger();
    final targetIndices = _findSeriesTargetIndices(
      ledger,
      anchorOld,
      scope,
    ).toSet();
    if (targetIndices.isEmpty) {
      return recordTransaction(editedTemplate);
    }

    var accounts = ledger.accounts;
    final txs = List<FinanceTransaction>.from(ledger.transactions);
    final shouldApplyStatus =
        applyStatusToSeries ?? (editedTemplate.status != anchorOld.status);

    for (final idx in targetIndices) {
      final old = txs[idx];
      accounts = _applyTransactionEffect(accounts, old, reverse: true);

      final isAnchor = old.id == anchorOld.id;
      final targetStatus = shouldApplyStatus
          ? editedTemplate.status
          : old.status;

      final next = old.copyWith(
        type: editedTemplate.type,
        amountCents: editedTemplate.amountCents,
        description: editedTemplate.description,
        category: editedTemplate.category,
        counterparty: editedTemplate.counterparty,
        accountId: editedTemplate.accountId,
        destinationAccountId: editedTemplate.destinationAccountId,
        creditCardId: editedTemplate.creditCardId,
        dateIso: isAnchor && !updateDateForSingleOnly
            ? editedTemplate.dateIso
            : old.dateIso,
        status: targetStatus,
        recurrence: editedTemplate.recurrence,
        tags: editedTemplate.tags,
        notes: editedTemplate.notes,
        paymentMethod: editedTemplate.paymentMethod,
        autoExecuteOnDueDate: editedTemplate.autoExecuteOnDueDate,
        receipts: isAnchor ? editedTemplate.receipts : old.receipts,
      );
      txs[idx] = next;
      accounts = _applyTransactionEffect(accounts, next, reverse: false);
    }

    txs.sort((a, b) => b.dateIso.compareTo(a.dateIso));
    return saveLedger(ledger.copyWith(accounts: accounts, transactions: txs));
  }

  /// Exclui um lançamento ou toda a série/parcelamento (para frente, para trás ou tudo),
  /// estornando impactos em conta bancária e impedindo que meses apagados voltem como projeção.
  Future<FinanceLedger> deleteSeriesTransactions({
    required FinanceTransaction anchorTx,
    required FinanceSeriesScope scope,
  }) async {
    final ledger = await loadLedger();
    final targetIndices = _findSeriesTargetIndices(
      ledger,
      anchorTx,
      scope,
    ).toSet();
    if (targetIndices.isEmpty) return ledger;

    var accounts = ledger.accounts;
    final remaining = <FinanceTransaction>[];
    final targetYm = anchorTx.dateIso.length >= 7
        ? anchorTx.dateIso.substring(0, 7)
        : '';
    final anchorDt = anchorTx.parsedDate;
    String? dayBeforeIso;
    if (anchorDt != null) {
      final prev = anchorDt.subtract(const Duration(days: 1));
      dayBeforeIso =
          '${prev.year}-${prev.month.toString().padLeft(2, '0')}-${prev.day.toString().padLeft(2, '0')}';
    }

    for (var i = 0; i < ledger.transactions.length; i++) {
      final t = ledger.transactions[i];
      if (targetIndices.contains(i)) {
        for (final rec in t.receipts) {
          await FinanceAttachmentStore.deleteLocal(rec.localPath);
        }
        accounts = _applyTransactionEffect(accounts, t, reverse: true);
      } else {
        var kept = t;
        final isSameGroup =
            (anchorTx.recurrenceGroupId != null &&
            anchorTx.recurrenceGroupId!.isNotEmpty &&
            t.recurrenceGroupId == anchorTx.recurrenceGroupId);
        if (isSameGroup) {
          if (scope == FinanceSeriesScope.thisAndFuture &&
              dayBeforeIso != null &&
              t.dateIso.compareTo(anchorTx.dateIso) < 0) {
            kept = kept.copyWith(recurrenceEndIso: dayBeforeIso);
          } else if (scope == FinanceSeriesScope.onlyThis &&
              targetYm.isNotEmpty &&
              !t.skippedYearMonths.contains(targetYm)) {
            kept = kept.copyWith(
              skippedYearMonths: [...t.skippedYearMonths, targetYm],
            );
          }
        }
        remaining.add(kept);
      }
    }

    return saveLedger(
      ledger.copyWith(accounts: accounts, transactions: remaining),
    );
  }

  /// Pula/encerra ou apaga uma ocorrência virtual ainda não materializada ([FinanceProjectedEntry]).
  Future<FinanceLedger> deleteOrSkipProjectedEntry({
    required FinanceProjectedEntry entry,
    required FinanceSeriesScope scope,
  }) async {
    final anchor = entry.sourceTx;
    if (scope == FinanceSeriesScope.allInSeries ||
        scope == FinanceSeriesScope.thisAndPast) {
      return deleteSeriesTransactions(anchorTx: anchor, scope: scope);
    }

    final ledger = await loadLedger();
    final gid = anchor.recurrenceGroupId;
    final targetYm = entry.effectiveDateIso.length >= 7
        ? entry.effectiveDateIso.substring(0, 7)
        : '';
    final effDt = DateTime.tryParse(entry.effectiveDateIso);
    final dayBefore = effDt?.subtract(const Duration(days: 1));
    final dayBeforeIso = dayBefore == null
        ? null
        : '${dayBefore.year}-${dayBefore.month.toString().padLeft(2, '0')}-${dayBefore.day.toString().padLeft(2, '0')}';

    final updated = <FinanceTransaction>[];
    for (final t in ledger.transactions) {
      final matches =
          t.id == anchor.id ||
          (gid != null && gid.isNotEmpty && t.recurrenceGroupId == gid);
      if (matches) {
        if (scope == FinanceSeriesScope.thisAndFuture && dayBeforeIso != null) {
          updated.add(t.copyWith(recurrenceEndIso: dayBeforeIso));
          continue;
        } else if (scope == FinanceSeriesScope.onlyThis &&
            targetYm.isNotEmpty &&
            !t.skippedYearMonths.contains(targetYm)) {
          updated.add(
            t.copyWith(skippedYearMonths: [...t.skippedYearMonths, targetYm]),
          );
          continue;
        }
      }
      updated.add(t);
    }
    return saveLedger(ledger.copyWith(transactions: updated));
  }

  Future<FinanceLedger> toggleTransactionPaidStatus(
    FinanceTransaction tx, {
    FinanceTransactionStatus? nextStatus,
    FinanceSeriesScope scope = FinanceSeriesScope.onlyThis,
  }) async {
    final target =
        nextStatus ??
        (tx.status == FinanceTransactionStatus.paid
            ? FinanceTransactionStatus.pending
            : FinanceTransactionStatus.paid);
    return updateSeriesTransactions(
      anchorOld: tx,
      editedTemplate: tx.copyWith(status: target),
      scope: scope,
      applyStatusToSeries: true,
    );
  }

  Future<FinanceLedger> markTransactionPaid(String txId) async {
    final ledger = await loadLedger();
    final idx = ledger.transactions.indexWhere((t) => t.id == txId);
    if (idx < 0) return ledger;
    final current = ledger.transactions[idx];
    if (current.status == FinanceTransactionStatus.paid) return ledger;

    final updated = current.copyWith(status: FinanceTransactionStatus.paid);
    return recordTransaction(updated);
  }

  Future<FinanceLedger> deleteTransaction(String txId) async {
    final ledger = await loadLedger();
    final idx = ledger.transactions.indexWhere((t) => t.id == txId);
    if (idx < 0) return ledger;
    return deleteSeriesTransactions(
      anchorTx: ledger.transactions[idx],
      scope: FinanceSeriesScope.onlyThis,
    );
  }

  // ===========================================================================
  // CATEGORIAS PERSONALIZADAS, PROJEÇÕES RECORRENTES & IMPORTAÇÃO EM LOTE
  // ===========================================================================

  Future<FinanceLedger> upsertCategoryConfig(
    FinanceCategoryMeta category,
  ) async {
    final ledger = await loadLedger();
    final list = List<FinanceCategoryMeta>.from(ledger.categoryConfigs);
    final idx = list.indexWhere((c) => c.id == category.id);
    if (idx >= 0) {
      list[idx] = category;
    } else {
      list.add(category);
    }
    return saveLedger(ledger.copyWith(categoryConfigs: list));
  }

  Future<FinanceLedger> deleteCategoryConfig(String id) async {
    final ledger = await loadLedger();
    return saveLedger(
      ledger.copyWith(
        categoryConfigs: ledger.categoryConfigs
            .where((c) => c.id != id)
            .toList(),
      ),
    );
  }

  Future<FinanceLedger> materializeProjectedTransaction(
    FinanceProjectedEntry entry, {
    bool? markAsPaid,
  }) async {
    final effDt = DateTime.tryParse(entry.effectiveDateIso);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final effectivePaid =
        markAsPaid ?? (effDt != null && !effDt.isAfter(today));
    final physical = entry.toMaterializedTransaction(
      newId: _uuid.v4(),
      status: effectivePaid
          ? FinanceTransactionStatus.paid
          : FinanceTransactionStatus.pending,
    );
    return recordTransaction(physical);
  }

  Future<FinanceLedger> importStatementRows({
    required List<StatementImportRow> rows,
    required String accountId,
    required String importSource,
    int? reconcileEndingBalanceCents,
    bool applyNetDeltaToAccount = false,
  }) async {
    final chosen = rows.where((r) => r.selected && !r.isDuplicate).toList();
    if (chosen.isEmpty && reconcileEndingBalanceCents == null) {
      return loadLedger();
    }

    final ledger = await loadLedger();
    final existingExtIds = ledger.transactions
        .map((t) => t.externalId?.trim())
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .toSet();

    final newTxs = <FinanceTransaction>[];
    var netDeltaCents = 0;

    for (final r in chosen) {
      final extId = r.externalId?.trim();
      if (extId != null && extId.isNotEmpty && existingExtIds.contains(extId)) {
        continue;
      }
      if (extId != null && extId.isNotEmpty) existingExtIds.add(extId);

      final tx = FinanceTransaction(
        id: _uuid.v4(),
        type: r.type,
        amountCents: r.amountCents,
        description: r.description,
        category: r.suggestedCategory,
        counterparty: r.counterparty,
        accountId: accountId,
        dateIso: r.dateIso,
        status: FinanceTransactionStatus.paid,
        tags: r.tags,
        notes: r.notes,
        externalId: extId,
        paymentMethod: r.paymentMethod,
        importSource: importSource,
      );
      newTxs.add(tx);
      if (r.type == FinanceTransactionType.income) {
        netDeltaCents += r.amountCents;
      } else if (r.type == FinanceTransactionType.expense) {
        netDeltaCents -= r.amountCents;
      }
    }

    var nextAccounts = ledger.accounts;
    if (reconcileEndingBalanceCents != null) {
      nextAccounts = [
        for (final a in nextAccounts)
          if (a.id == accountId)
            a.copyWith(balanceCents: reconcileEndingBalanceCents)
          else
            a,
      ];
    } else if (applyNetDeltaToAccount && netDeltaCents != 0) {
      nextAccounts = _applyBalanceDelta(
        nextAccounts,
        accountId: accountId,
        deltaCents: netDeltaCents,
      );
    }

    final combinedTxs = [...newTxs, ...ledger.transactions]
      ..sort((a, b) => b.dateIso.compareTo(a.dateIso));
    return saveLedger(
      ledger.copyWith(accounts: nextAccounts, transactions: combinedTxs),
    );
  }

  /// Armazena imagem ou PDF como comprovante offline-first ligado a um lançamento.
  Future<FinanceReceiptRef> createReceiptAttachment({
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    final id = _uuid.v4();
    final savedPath = await FinanceAttachmentStore.saveBytes(
      attachmentId: id,
      fileName: fileName,
      bytes: bytes,
    );
    return FinanceReceiptRef(
      id: id,
      fileName: fileName,
      mimeType: mimeType,
      sizeBytes: bytes.length,
      localPath: savedPath,
      inlineBase64: bytes.length <= maxInlineBase64Bytes
          ? base64Encode(bytes)
          : null,
      addedAtIso: DateTime.now().toIso8601String(),
    );
  }

  List<FinanceAccount> _applyTransactionEffect(
    List<FinanceAccount> accounts,
    FinanceTransaction tx, {
    required bool reverse,
  }) {
    // Transações pendentes ou compras no cartão não mexem no saldo bancário imediatamente,
    // exceto pagamentos de fatura de cartão (isCreditCardPayment: true).
    if (tx.status != FinanceTransactionStatus.paid ||
        (tx.creditCardId != null && !tx.isCreditCardPayment)) {
      return accounts;
    }
    final factor = reverse ? -1 : 1;
    var out = accounts;
    if (tx.type == FinanceTransactionType.income && tx.accountId != null) {
      out = _applyBalanceDelta(
        out,
        accountId: tx.accountId!,
        deltaCents: tx.amountCents * factor,
      );
    } else if (tx.type == FinanceTransactionType.expense &&
        tx.accountId != null) {
      out = _applyBalanceDelta(
        out,
        accountId: tx.accountId!,
        deltaCents: -tx.amountCents * factor,
      );
    } else if (tx.type == FinanceTransactionType.transfer) {
      if (tx.accountId != null) {
        out = _applyBalanceDelta(
          out,
          accountId: tx.accountId!,
          deltaCents: -tx.amountCents * factor,
        );
      }
      if (tx.destinationAccountId != null) {
        out = _applyBalanceDelta(
          out,
          accountId: tx.destinationAccountId!,
          deltaCents: tx.amountCents * factor,
        );
      }
    }
    return out;
  }

  List<FinanceAccount> _applyBalanceDelta(
    List<FinanceAccount> accounts, {
    required String accountId,
    required int deltaCents,
  }) {
    return [
      for (final a in accounts)
        if (a.id == accountId)
          a.copyWith(balanceCents: a.balanceCents + deltaCents)
        else
          a,
    ];
  }

  /// Alterna a execução automática de um lançamento ou assinatura recorrente.
  Future<FinanceLedger> toggleTransactionAutoExecute(
    String txId,
    bool enabled, {
    DateTime? referenceNow,
  }) async {
    final ledger = await loadLedger();
    final idx = ledger.transactions.indexWhere((t) => t.id == txId);
    if (idx < 0) return ledger;
    final txs = List<FinanceTransaction>.from(ledger.transactions);
    txs[idx] = txs[idx].copyWith(autoExecuteOnDueDate: enabled);
    final updated = await saveLedger(ledger.copyWith(transactions: txs));
    if (enabled) {
      final report = await processDueAutomaticTransactions(
        referenceNow ?? DateTime.now(),
      );
      return report.ledger;
    }
    return updated;
  }

  /// Executa de forma idempotente todos os lançamentos agendados, recorrências
  /// e faturas de cartão com débito/crédito automático cujo vencimento já chegou.
  Future<AutoSettlementReport> processDueAutomaticTransactions(
    DateTime referenceNow,
  ) async {
    final ledger = await loadLedger();
    final today = DateTime(
      referenceNow.year,
      referenceNow.month,
      referenceNow.day,
    );
    var accounts = List<FinanceAccount>.from(ledger.accounts);
    var txs = List<FinanceTransaction>.from(ledger.transactions);
    final accountIds = accounts.map((a) => a.id).toSet();

    var promotedPending = 0;
    var materializedRecurring = 0;
    var paidCardCycles = 0;

    // 1. Efetiva lançamentos agendados (pending) cujo vencimento chegou
    for (var i = 0; i < txs.length; i++) {
      final t = txs[i];
      if (!t.autoExecuteOnDueDate ||
          t.status != FinanceTransactionStatus.pending ||
          t.creditCardId != null ||
          t.accountId == null ||
          !accountIds.contains(t.accountId)) {
        continue;
      }
      final dt = t.parsedDate;
      if (dt == null) continue;
      final dueDay = DateTime(dt.year, dt.month, dt.day);
      if (dueDay.isAfter(today)) continue;

      final promoted = t.copyWith(
        status: FinanceTransactionStatus.paid,
        paymentMethod: t.paymentMethod.isEmpty ? 'auto' : t.paymentMethod,
      );
      txs[i] = promoted;
      accounts = _applyTransactionEffect(accounts, promoted, reverse: false);
      promotedPending++;
    }

    // 2. Materializa ocorrências vencidas de recorrências configuradas no automático
    final cardsById = {for (final c in ledger.creditCards) c.id: c};
    String ymOf(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}';
    String isoOf(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    String nameSigOf(FinanceTransaction t) =>
        '${t.type.id}|${t.description.trim().toLowerCase()}|${ledger.resolveCategoryMeta(t.category).name.toLowerCase()}';

    final coveredGroupMonth = <String>{};
    final coveredNameMonth = <String>{};
    final coveredGroupIso = <String>{};
    final coveredNameIso = <String>{};

    void markCovered(FinanceTransaction t, DateTime dt) {
      final ym = ymOf(dt);
      final iso = isoOf(dt);
      final sig = nameSigOf(t);
      coveredNameMonth.add('$sig|$ym');
      coveredNameIso.add('$sig|$iso');
      final gid = t.recurrenceGroupId?.trim();
      if (gid != null && gid.isNotEmpty) {
        coveredGroupMonth.add('$gid|$ym');
        coveredGroupIso.add('$gid|$iso');
      }
      coveredGroupMonth.add('${t.id}|$ym');
      coveredGroupIso.add('${t.id}|$iso');
      if (t.creditCardId != null && cardsById.containsKey(t.creditCardId)) {
        final due = FinanceLedger.cardDueDateForPurchase(
          cardsById[t.creditCardId!]!,
          dt,
        );
        final dueYm = ymOf(due);
        coveredNameMonth.add('$sig|$dueYm');
        if (gid != null && gid.isNotEmpty) {
          coveredGroupMonth.add('$gid|$dueYm');
        }
        coveredGroupMonth.add('${t.id}|$dueYm');
      }
    }

    for (final t in txs) {
      final dt = t.parsedDate;
      if (dt != null) markCovered(t, dt);
    }

    final templates = <FinanceTransaction>[];
    final seenTemplateGroup = <String>{};
    final candidateTemplates =
        txs
            .where(
              (t) =>
                  t.autoExecuteOnDueDate &&
                  t.recurrence != FinanceRecurrence.none &&
                  t.type != FinanceTransactionType.transfer &&
                  !t.isCreditCardPayment &&
                  ((t.creditCardId != null &&
                          cardsById.containsKey(t.creditCardId)) ||
                      (t.accountId != null &&
                          accountIds.contains(t.accountId))),
            )
            .toList()
          ..sort((a, b) => b.dateIso.compareTo(a.dateIso));
    for (final t in candidateTemplates) {
      final gk = (t.recurrenceGroupId?.isNotEmpty ?? false)
          ? t.recurrenceGroupId!
          : t.id;
      if (seenTemplateGroup.add(gk)) templates.add(t);
    }

    for (final tpl in templates) {
      final origin = tpl.parsedDate;
      if (origin == null) continue;
      final groupId = (tpl.recurrenceGroupId?.isNotEmpty ?? false)
          ? tpl.recurrenceGroupId!
          : tpl.id;
      final sig = nameSigOf(tpl);
      final endLimit =
          (tpl.recurrenceEndIso != null && tpl.recurrenceEndIso!.isNotEmpty)
          ? DateTime.tryParse(tpl.recurrenceEndIso!)
          : null;

      void spawnOccurrence(DateTime effDate) {
        final isCard =
            tpl.creditCardId != null && cardsById.containsKey(tpl.creditCardId);
        final child = tpl.copyWith(
          id: _uuid.v4(),
          dateIso: isoOf(effDate),
          status: isCard
              ? FinanceTransactionStatus.pending
              : FinanceTransactionStatus.paid,
          recurrence: FinanceRecurrence.none,
          recurrenceGroupId: groupId,
          paymentMethod: isCard
              ? 'credit_card'
              : (tpl.paymentMethod.isEmpty ? 'auto' : tpl.paymentMethod),
          autoExecuteOnDueDate: true,
        );
        txs.add(child);
        markCovered(child, effDate);
        if (!isCard) {
          accounts = _applyTransactionEffect(accounts, child, reverse: false);
        }
        materializedRecurring++;
      }

      if (tpl.recurrence == FinanceRecurrence.monthly) {
        var cursor = DateTime(origin.year, origin.month + 1, 1);
        final minAllowed = DateTime(today.year - 1, today.month, 1);
        if (cursor.isBefore(minAllowed)) cursor = minAllowed;
        final endMonth = DateTime(today.year, today.month, 1);
        while (!cursor.isAfter(endMonth)) {
          final maxDay = DateTime(cursor.year, cursor.month + 1, 0).day;
          final eff = DateTime(
            cursor.year,
            cursor.month,
            origin.day.clamp(1, maxDay),
          );
          final ym = ymOf(eff);
          if (!eff.isAfter(today) &&
              (endLimit == null || !eff.isAfter(endLimit)) &&
              !tpl.skippedYearMonths.contains(ym) &&
              !coveredGroupMonth.contains('$groupId|$ym') &&
              !coveredNameMonth.contains('$sig|$ym')) {
            spawnOccurrence(eff);
          }
          cursor = DateTime(cursor.year, cursor.month + 1, 1);
        }
      } else if (tpl.recurrence == FinanceRecurrence.yearly) {
        final startYear = (origin.year + 1) < (today.year - 2)
            ? (today.year - 2)
            : (origin.year + 1);
        for (var y = startYear; y <= today.year; y++) {
          final maxDay = DateTime(y, origin.month + 1, 0).day;
          final eff = DateTime(y, origin.month, origin.day.clamp(1, maxDay));
          final ym = ymOf(eff);
          if (!eff.isAfter(today) &&
              (endLimit == null || !eff.isAfter(endLimit)) &&
              !tpl.skippedYearMonths.contains(ym) &&
              !coveredGroupMonth.contains('$groupId|$ym') &&
              !coveredNameMonth.contains('$sig|$ym')) {
            spawnOccurrence(eff);
          }
        }
      } else if (tpl.recurrence == FinanceRecurrence.weekly) {
        var cursor = DateTime(
          origin.year,
          origin.month,
          origin.day,
        ).add(const Duration(days: 7));
        final cutoff = today.subtract(const Duration(days: 90));
        while (cursor.isBefore(cutoff)) {
          cursor = cursor.add(const Duration(days: 7));
        }
        while (!cursor.isAfter(today)) {
          final iso = isoOf(cursor);
          final ym = ymOf(cursor);
          if ((endLimit == null || !cursor.isAfter(endLimit)) &&
              !tpl.skippedYearMonths.contains(ym) &&
              !coveredGroupIso.contains('$groupId|$iso') &&
              !coveredNameIso.contains('$sig|$iso')) {
            spawnOccurrence(cursor);
          }
          cursor = cursor.add(const Duration(days: 7));
        }
      }
    }

    // 3. Pagamento automático de faturas vencidas para cartões configurados
    for (final card in ledger.creditCards) {
      if (!card.autoPayFromLinkedAccount ||
          card.linkedAccountId == null ||
          !accountIds.contains(card.linkedAccountId)) {
        continue;
      }
      final byDueIso = <String, List<int>>{};
      final partialPaidByCycle = <(int, int), int>{};
      for (var i = 0; i < txs.length; i++) {
        final t = txs[i];
        if (t.creditCardId != card.id ||
            t.type != FinanceTransactionType.expense) {
          continue;
        }
        final dt = t.parsedDate;
        if (dt == null) continue;
        if (t.isCreditCardPayment &&
            t.status == FinanceTransactionStatus.paid) {
          final py = t.invoiceYear ?? dt.year;
          final pm = t.invoiceMonth ?? dt.month;
          partialPaidByCycle[(py, pm)] =
              (partialPaidByCycle[(py, pm)] ?? 0) + t.amountCents;
          continue;
        }
        if (t.status != FinanceTransactionStatus.pending) continue;
        final due = FinanceLedger.cardDueDateForPurchase(card, dt);
        if (!due.isAfter(today)) {
          (byDueIso[isoOf(due)] ??= <int>[]).add(i);
        }
      }
      for (final entry in byDueIso.entries) {
        final dueDt = DateTime.tryParse(entry.key);
        var totalCycleCents = 0;
        for (final idx in entry.value) {
          totalCycleCents += txs[idx].amountCents;
          txs[idx] = txs[idx].copyWith(status: FinanceTransactionStatus.paid);
        }
        final alreadyPartial = dueDt == null
            ? 0
            : (partialPaidByCycle[(dueDt.year, dueDt.month)] ?? 0);
        final remainingToDebit = (totalCycleCents - alreadyPartial).clamp(
          0,
          1 << 62,
        );
        if (remainingToDebit > 0) {
          txs.add(
            FinanceTransaction(
              id: _uuid.v4(),
              type: FinanceTransactionType.expense,
              amountCents: remainingToDebit,
              description: 'Pagamento Automático Fatura ${card.name}',
              category: 'Cartão de Crédito',
              counterparty: card.issuer.isNotEmpty ? card.issuer : card.name,
              accountId: card.linkedAccountId,
              creditCardId: card.id,
              dateIso: entry.key,
              status: FinanceTransactionStatus.paid,
              paymentMethod: 'auto',
              autoExecuteOnDueDate: true,
              isCreditCardPayment: true,
              invoiceYear: dueDt?.year,
              invoiceMonth: dueDt?.month,
            ),
          );
          accounts = _applyBalanceDelta(
            accounts,
            accountId: card.linkedAccountId!,
            deltaCents: -remainingToDebit,
          );
          paidCardCycles++;
        }
      }
    }

    final changes = promotedPending + materializedRecurring + paidCardCycles;
    if (changes == 0) {
      return AutoSettlementReport(
        promotedPendingCount: 0,
        materializedRecurringCount: 0,
        paidCardCyclesCount: 0,
        ledger: ledger,
      );
    }

    txs.sort((a, b) => b.dateIso.compareTo(a.dateIso));
    final saved = await saveLedger(
      ledger.copyWith(accounts: accounts, transactions: txs),
    );
    return AutoSettlementReport(
      promotedPendingCount: promotedPending,
      materializedRecurringCount: materializedRecurring,
      paidCardCyclesCount: paidCardCycles,
      ledger: saved,
    );
  }
}

class AutoSettlementReport {
  final int promotedPendingCount;
  final int materializedRecurringCount;
  final int paidCardCyclesCount;
  final FinanceLedger ledger;

  const AutoSettlementReport({
    required this.promotedPendingCount,
    required this.materializedRecurringCount,
    required this.paidCardCyclesCount,
    required this.ledger,
  });

  int get totalChanges =>
      promotedPendingCount + materializedRecurringCount + paidCardCyclesCount;
}
