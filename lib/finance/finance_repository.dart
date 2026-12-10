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

  /// Liquida todas as compras pendentes do ciclo atual do cartão,
  /// debitando da conta bancária informada com total transparência.
  Future<FinanceLedger> payCreditCardCycle({
    required String cardId,
    required String paymentAccountId,
    required DateTime referenceDate,
  }) async {
    final ledger = await loadLedger();
    final card = ledger.creditCards.where((c) => c.id == cardId).firstOrNull;
    if (card == null) return ledger;

    final summary = ledger.cardStatement(card, referenceDate);
    if (summary.currentCycleCents <= 0) return ledger;

    final updatedTx = <FinanceTransaction>[];
    for (final t in ledger.transactions) {
      if (t.creditCardId == card.id &&
          t.type == FinanceTransactionType.expense &&
          t.status == FinanceTransactionStatus.pending) {
        final dt = t.parsedDate;
        if (dt != null) {
          final due = FinanceLedger.cardDueDateForPurchase(card, dt);
          if (!due.isAfter(summary.nextDueDate)) {
            updatedTx.add(t.copyWith(status: FinanceTransactionStatus.paid));
            continue;
          }
        }
      }
      updatedTx.add(t);
    }

    final payIso =
        '${referenceDate.year}-${referenceDate.month.toString().padLeft(2, '0')}-${referenceDate.day.toString().padLeft(2, '0')}';
    updatedTx.insert(
      0,
      FinanceTransaction(
        id: _uuid.v4(),
        type: FinanceTransactionType.expense,
        amountCents: summary.currentCycleCents,
        description: 'Pagamento Fatura ${card.name}',
        category: 'Cartão de Crédito',
        counterparty: card.issuer.isNotEmpty ? card.issuer : card.name,
        accountId: paymentAccountId,
        dateIso: payIso,
        status: FinanceTransactionStatus.paid,
      ),
    );

    final updatedAccounts = _applyBalanceDelta(
      ledger.accounts,
      accountId: paymentAccountId,
      deltaCents: -summary.currentCycleCents,
    );

    return saveLedger(
      ledger.copyWith(accounts: updatedAccounts, transactions: updatedTx),
    );
  }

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

  /// Cria compra parcelada no cartão de crédito ou parcelamento futuro (ex: 1/6 .. 6/6).
  Future<FinanceLedger> recordInstallments({
    required FinanceTransaction baseTx,
    required int totalInstallments,
  }) async {
    if (totalInstallments <= 1) {
      return recordTransaction(baseTx);
    }
    final ledger = await loadLedger();
    final txs = List<FinanceTransaction>.from(ledger.transactions);
    final startDate = baseTx.parsedDate ?? DateTime.now();
    final groupId = _uuid.v4();
    final perPartCents = baseTx.amountCents ~/ totalInstallments;
    final remainder = baseTx.amountCents - (perPartCents * totalInstallments);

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
    final old = ledger.transactions[idx];
    for (final rec in old.receipts) {
      await FinanceAttachmentStore.deleteLocal(rec.localPath);
    }
    final nextAccounts = _applyTransactionEffect(
      ledger.accounts,
      old,
      reverse: true,
    );
    final nextTxs = List<FinanceTransaction>.from(ledger.transactions)
      ..removeAt(idx);
    return saveLedger(
      ledger.copyWith(accounts: nextAccounts, transactions: nextTxs),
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
    // Transações pendentes ou no cartão de crédito não mexem no saldo bancário imediatamente
    if (tx.status != FinanceTransactionStatus.paid || tx.creditCardId != null) {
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

    final templates = txs
        .where(
          (t) =>
              t.autoExecuteOnDueDate &&
              t.recurrence != FinanceRecurrence.none &&
              t.type != FinanceTransactionType.transfer &&
              ((t.creditCardId != null &&
                      cardsById.containsKey(t.creditCardId)) ||
                  (t.accountId != null && accountIds.contains(t.accountId))),
        )
        .toList();

    for (final tpl in templates) {
      final origin = tpl.parsedDate;
      if (origin == null) continue;
      final groupId = (tpl.recurrenceGroupId?.isNotEmpty ?? false)
          ? tpl.recurrenceGroupId!
          : tpl.id;
      final sig = nameSigOf(tpl);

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
          if (!eff.isAfter(today)) {
            final ym = ymOf(eff);
            if (!coveredGroupMonth.contains('$groupId|$ym') &&
                !coveredNameMonth.contains('$sig|$ym')) {
              spawnOccurrence(eff);
            }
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
          if (!eff.isAfter(today)) {
            final ym = ymOf(eff);
            if (!coveredGroupMonth.contains('$groupId|$ym') &&
                !coveredNameMonth.contains('$sig|$ym')) {
              spawnOccurrence(eff);
            }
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
          if (!coveredGroupIso.contains('$groupId|$iso') &&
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
      for (var i = 0; i < txs.length; i++) {
        final t = txs[i];
        if (t.creditCardId != card.id ||
            t.type != FinanceTransactionType.expense ||
            t.status != FinanceTransactionStatus.pending) {
          continue;
        }
        final dt = t.parsedDate;
        if (dt == null) continue;
        final due = FinanceLedger.cardDueDateForPurchase(card, dt);
        if (!due.isAfter(today)) {
          (byDueIso[isoOf(due)] ??= <int>[]).add(i);
        }
      }
      for (final entry in byDueIso.entries) {
        var totalCycleCents = 0;
        for (final idx in entry.value) {
          totalCycleCents += txs[idx].amountCents;
          txs[idx] = txs[idx].copyWith(status: FinanceTransactionStatus.paid);
        }
        if (totalCycleCents > 0) {
          txs.add(
            FinanceTransaction(
              id: _uuid.v4(),
              type: FinanceTransactionType.expense,
              amountCents: totalCycleCents,
              description: 'Pagamento Automático Fatura ${card.name}',
              category: 'Cartão de Crédito',
              counterparty: card.issuer.isNotEmpty ? card.issuer : card.name,
              accountId: card.linkedAccountId,
              dateIso: entry.key,
              status: FinanceTransactionStatus.paid,
              paymentMethod: 'auto',
              autoExecuteOnDueDate: true,
            ),
          );
          accounts = _applyBalanceDelta(
            accounts,
            accountId: card.linkedAccountId!,
            deltaCents: -totalCycleCents,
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
