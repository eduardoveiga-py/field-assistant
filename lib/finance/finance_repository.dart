import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../database/app_database.dart';
import '../sync/synced_kv_bridge.dart';
import 'finance_attachment_store.dart';
import 'finance_models.dart';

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

    final closingBoundary = DateTime(
      summary.nextDueDate.year,
      summary.nextDueDate.month,
      card.closingDay.clamp(
        1,
        DateTime(
          summary.nextDueDate.year,
          summary.nextDueDate.month + 1,
          0,
        ).day,
      ),
    );

    final updatedTx = <FinanceTransaction>[];
    for (final t in ledger.transactions) {
      if (t.creditCardId == card.id &&
          t.type == FinanceTransactionType.expense &&
          t.status == FinanceTransactionStatus.pending) {
        final dt = t.parsedDate;
        if (dt != null && !dt.isAfter(closingBoundary)) {
          updatedTx.add(t.copyWith(status: FinanceTransactionStatus.paid));
          continue;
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
}
