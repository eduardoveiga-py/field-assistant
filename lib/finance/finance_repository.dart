import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../database/app_database.dart';
import '../sync/synced_kv_bridge.dart';
import 'finance_attachment_store.dart';
import 'finance_card_rates.dart';
import 'finance_category_catalog.dart';
import 'finance_models.dart';
import 'finance_statement_importer.dart';

/// Repositório Offline-First + E2EE para o módulo Finanças.
class FinanceRepository {
  static const String ledgerKvKey = 'finance_ledger_v1';
  static const String _txChunkPrefix = 'finance_ledger_tx_';
  static const String _receiptBlobPrefix = 'finance_blob_receipt_';
  static const String _imageBlobPrefix = 'finance_blob_img_';
  static const int maxInlineBase64Bytes = 640 * 1024;
  static const int _inlineBlobThresholdChars = 4096;
  static const int _ledgerSoftLimitChars = 650000;

  final AppDatabase db;
  final Uuid _uuid = const Uuid();

  FinanceRepository({required this.db});

  Stream<FinanceLedger> watchLedger() {
    return (db.select(db.appKvStore)..where(
          (t) => t.key.equals(ledgerKvKey) | t.key.like('$_txChunkPrefix%'),
        ))
        .watch()
        .map(_decodeLedgerRows);
  }

  Future<FinanceLedger> loadLedger() async {
    final rows =
        await (db.select(db.appKvStore)..where(
              (t) => t.key.equals(ledgerKvKey) | t.key.like('$_txChunkPrefix%'),
            ))
            .get();
    return _decodeLedgerRows(rows);
  }

  FinanceLedger _decodeLedgerRows(List<AppKvEntry> rows) {
    AppKvEntry? mainRow;
    final chunkRows = <AppKvEntry>[];
    for (final r in rows) {
      if (r.key == ledgerKvKey) {
        mainRow = r;
      } else if (r.key.startsWith(_txChunkPrefix)) {
        chunkRows.add(r);
      }
    }
    final base = _decodeLedger(mainRow?.value);
    if (chunkRows.isEmpty) return base;

    final byId = <String, FinanceTransaction>{
      for (final t in base.transactions) t.id: t,
    };
    for (final chunk in chunkRows) {
      try {
        final decoded = jsonDecode(chunk.value);
        if (decoded is List) {
          for (final item in decoded.whereType<Map>()) {
            final tx = FinanceTransaction.fromJson(
              Map<String, dynamic>.from(item),
            );
            final existing = byId[tx.id];
            if (existing == null) {
              byId[tx.id] = tx;
            } else {
              final eDt = existing.updatedAtIso != null
                  ? DateTime.tryParse(existing.updatedAtIso!)?.toUtc()
                  : null;
              final nDt = tx.updatedAtIso != null
                  ? DateTime.tryParse(tx.updatedAtIso!)?.toUtc()
                  : null;
              if (eDt == null || (nDt != null && nDt.isAfter(eDt))) {
                byId[tx.id] = tx;
              }
            }
          }
        }
      } catch (e, st) {
        AppLogger.warning(
          'Falha ao decodificar bloco financeiro ${chunk.key}',
          e,
          st,
        );
      }
    }
    final mergedTxs = byId.values.toList()
      ..sort((a, b) {
        final c = b.dateIso.compareTo(a.dateIso);
        return c != 0 ? c : a.id.compareTo(b.id);
      });
    return base.copyWith(transactions: mergedTxs);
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

  Future<void> _upsertKvAndSync(String key, String value, DateTime now) async {
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: key,
            value: value,
            updatedAt: drift.Value(now),
          ),
        );
    final published = await SyncedKvBridge.publishKvChange(
      db,
      key: key,
      value: value,
    );
    if (!published && SyncedKvBridge.isSyncableKey(key)) {
      AppLogger.warning(
        'Chave financeira "$key" excedeu o limite seguro E2EE (${value.length} chars).',
      );
    }
  }

  /// Carrega bytes de um comprovante de forma resiliente (arquivo local, inline ou blob KV E2EE).
  Future<Uint8List?> loadReceiptBytes(FinanceReceiptRef rec) async {
    final direct = await FinanceAttachmentStore.readBytes(
      localPath: rec.localPath,
      inlineBase64: rec.inlineBase64,
    );
    if (direct != null) return direct;
    final row =
        await (db.select(db.appKvStore)
              ..where((t) => t.key.equals('$_receiptBlobPrefix${rec.id}')))
            .getSingleOrNull();
    if (row == null || row.value.isEmpty) return null;
    try {
      return base64Decode(row.value);
    } catch (_) {
      return null;
    }
  }

  Future<FinanceLedger> saveLedger(FinanceLedger ledger) async {
    final now = DateTime.now().toUtc();
    final nowIso = now.toIso8601String();

    // 1. Descarrega binários grandes (>4 KB) para chaves KV dedicadas para manter
    //    `finance_ledger_v1` sempre compacto e dentro do envelope E2EE (<900 KB).
    final blobsToSave = <String, String>{};
    final compactAccounts = [
      for (final a in ledger.accounts)
        if (a.imageBase64 != null &&
            a.imageBase64!.length > _inlineBlobThresholdChars)
          () {
            blobsToSave['${_imageBlobPrefix}acc_${a.id}'] = a.imageBase64!;
            return a.copyWith(clearImageBase64: true);
          }()
        else
          a,
    ];
    final compactPiggies = [
      for (final p in ledger.piggyBanks)
        if (p.imageBase64 != null &&
            p.imageBase64!.length > _inlineBlobThresholdChars)
          () {
            blobsToSave['${_imageBlobPrefix}piggy_${p.id}'] = p.imageBase64!;
            return p.copyWith(clearImageBase64: true);
          }()
        else
          p,
    ];
    final compactCats = [
      for (final c in ledger.categoryConfigs)
        if (c.imageBase64 != null &&
            c.imageBase64!.length > _inlineBlobThresholdChars)
          () {
            blobsToSave['${_imageBlobPrefix}cat_${c.id}'] = c.imageBase64!;
            return c.copyWith(clearImage: true);
          }()
        else
          c,
    ];
    final compactTxs = <FinanceTransaction>[];
    for (final t in ledger.transactions) {
      var modifiedTx = false;
      final nextReceipts = <FinanceReceiptRef>[];
      for (final r in t.receipts) {
        if (r.inlineBase64 != null &&
            r.inlineBase64!.length > _inlineBlobThresholdChars) {
          blobsToSave['$_receiptBlobPrefix${r.id}'] = r.inlineBase64!;
          nextReceipts.add(
            FinanceReceiptRef(
              id: r.id,
              fileName: r.fileName,
              mimeType: r.mimeType,
              sizeBytes: r.sizeBytes,
              localPath: r.localPath,
              inlineBase64: null,
              addedAtIso: r.addedAtIso,
            ),
          );
          modifiedTx = true;
        } else if (r.inlineBase64 == null &&
            r.localPath != null &&
            r.localPath!.isNotEmpty) {
          final existingBlob =
              await (db.select(db.appKvStore)..where(
                    (row) => row.key.equals('$_receiptBlobPrefix${r.id}'),
                  ))
                  .getSingleOrNull();
          if (existingBlob == null) {
            final localBytes = await FinanceAttachmentStore.readBytes(
              localPath: r.localPath,
            );
            if (localBytes != null &&
                localBytes.isNotEmpty &&
                localBytes.length <= maxInlineBase64Bytes) {
              blobsToSave['$_receiptBlobPrefix${r.id}'] = base64Encode(
                localBytes,
              );
            }
          }
          nextReceipts.add(r);
        } else {
          nextReceipts.add(r);
        }
      }
      if (modifiedTx) {
        compactTxs.add(
          t.copyWith(
            receipts: nextReceipts,
            updatedAtIso: t.updatedAtIso ?? nowIso,
          ),
        );
      } else {
        compactTxs.add(
          t.updatedAtIso == null ? t.copyWith(updatedAtIso: nowIso) : t,
        );
      }
    }

    for (final blob in blobsToSave.entries) {
      final existingBlob = await (db.select(
        db.appKvStore,
      )..where((t) => t.key.equals(blob.key))).getSingleOrNull();
      if (existingBlob?.value != blob.value) {
        await _upsertKvAndSync(blob.key, blob.value, now);
      }
    }

    final stamped = ledger.copyWith(
      accounts: compactAccounts,
      piggyBanks: compactPiggies,
      categoryConfigs: compactCats,
      transactions: compactTxs,
      updatedAt: now,
    );

    var encoded = jsonEncode(stamped.toJson());
    final existingChunks = await (db.select(
      db.appKvStore,
    )..where((t) => t.key.like('$_txChunkPrefix%'))).get();

    if (encoded.length <= _ledgerSoftLimitChars) {
      // Cabe integralmente na chave principal: remove eventuais chunks obsoletos
      for (final oldChunk in existingChunks) {
        await (db.delete(
          db.appKvStore,
        )..where((t) => t.key.equals(oldChunk.key))).go();
        await SyncedKvBridge.publishKvDelete(db, key: oldChunk.key);
      }
      await _upsertKvAndSync(ledgerKvKey, encoded, now);
      return ledger.copyWith(updatedAt: now);
    }

    // Se exceder o teto suave (~2.500+ lançamentos), divide anos mais antigos em chunks E2EE
    final sortedTxs = List<FinanceTransaction>.from(compactTxs)
      ..sort((a, b) => b.dateIso.compareTo(a.dateIso));
    final keepInMainCount = sortedTxs.length > 600
        ? 600
        : sortedTxs.length ~/ 2;
    final mainTxs = sortedTxs.take(keepInMainCount).toList();
    final overflowTxs = sortedTxs.skip(keepInMainCount).toList();

    final byYear = <String, List<FinanceTransaction>>{};
    for (final t in overflowTxs) {
      final y = t.dateIso.length >= 4 ? t.dateIso.substring(0, 4) : 'legacy';
      (byYear[y] ??= <FinanceTransaction>[]).add(t);
    }

    final activeChunkKeys = <String>{};
    for (final entry in byYear.entries) {
      final key = '$_txChunkPrefix${entry.key}';
      activeChunkKeys.add(key);
      final chunkJson = jsonEncode(entry.value.map((t) => t.toJson()).toList());
      await _upsertKvAndSync(key, chunkJson, now);
    }
    for (final oldChunk in existingChunks) {
      if (!activeChunkKeys.contains(oldChunk.key)) {
        await (db.delete(
          db.appKvStore,
        )..where((t) => t.key.equals(oldChunk.key))).go();
        await SyncedKvBridge.publishKvDelete(db, key: oldChunk.key);
      }
    }

    final mainOnly = stamped.copyWith(transactions: mainTxs);
    encoded = jsonEncode(mainOnly.toJson());
    await _upsertKvAndSync(ledgerKvKey, encoded, now);
    return ledger.copyWith(updatedAt: now);
  }

  // ===========================================================================
  // CONTAS & PIX
  // ===========================================================================

  Future<FinanceLedger> upsertAccount(FinanceAccount account) async {
    final ledger = await loadLedger();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final stampedAcc = account.copyWith(updatedAtIso: nowIso);
    final list = List<FinanceAccount>.from(ledger.accounts);
    final idx = list.indexWhere((a) => a.id == stampedAcc.id);
    if (idx >= 0) {
      list[idx] = stampedAcc;
    } else {
      list.add(stampedAcc);
    }
    final nextDeleted = Map<String, String>.from(ledger.deletedItems)
      ..remove('acc:${stampedAcc.id}');
    return saveLedger(
      ledger.copyWith(accounts: list, deletedItems: nextDeleted),
    );
  }

  Future<FinanceLedger> deleteAccount(String id) async {
    final ledger = await loadLedger();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextDeleted = Map<String, String>.from(ledger.deletedItems)
      ..['acc:$id'] = nowIso;
    return saveLedger(
      ledger.copyWith(
        accounts: ledger.accounts.where((a) => a.id != id).toList(),
        deletedItems: nextDeleted,
      ),
    );
  }

  // ===========================================================================
  // CARTÕES DE CRÉDITO, FATURAS AGENDADAS & PAGAMENTO (TOTAL / PARCIAL + TAXAS MP)
  // ===========================================================================

  static String scheduledBillIdForCycle(
    String cardId,
    int dueYear,
    int dueMonth,
  ) => 'cc_bill_${cardId}_${dueYear}_${dueMonth.toString().padLeft(2, '0')}';

  FinanceLedger _syncScheduledCardBills(
    FinanceLedger ledger, {
    bool respectCardAutoPay = false,
  }) {
    if (ledger.creditCards.isEmpty &&
        !ledger.transactions.any(
          (t) => t.isScheduledCardBill || t.id.startsWith('cc_bill_'),
        )) {
      return ledger;
    }
    final now = DateTime.now();
    final nowIso = now.toUtc().toIso8601String();
    final billHorizonDue = DateTime(now.year, now.month + 13, 0);
    final accountIds = ledger.accounts.map((a) => a.id).toSet();
    final cardsById = {for (final c in ledger.creditCards) c.id: c};

    // Agrupa compras pendentes e abatimentos pagos por (cardId, dueYear, dueMonth)
    final pendingByCycle = <(String, int, int), int>{};
    final paidCreditsByCycle = <(String, int, int), int>{};
    final existingScheduleByCycle = <(String, int, int), FinanceTransaction>{};

    for (final t in ledger.transactions) {
      if (t.creditCardId == null) continue;
      final card = cardsById[t.creditCardId!];
      final dt = t.parsedDate;
      if (t.isCreditCardPayment) {
        final iy = t.invoiceYear ?? dt?.year;
        final im = t.invoiceMonth ?? dt?.month;
        if (iy == null || im == null) continue;
        final key = (t.creditCardId!, iy, im);
        if (t.status == FinanceTransactionStatus.paid) {
          paidCreditsByCycle[key] =
              (paidCreditsByCycle[key] ?? 0) + t.amountCents;
        } else if (t.isScheduledCardBill || t.id.startsWith('cc_bill_')) {
          existingScheduleByCycle[key] = t;
        }
        continue;
      }
      if (card == null ||
          dt == null ||
          t.type != FinanceTransactionType.expense ||
          t.status != FinanceTransactionStatus.pending) {
        continue;
      }
      final due = FinanceLedger.cardDueDateForPurchase(card, dt);
      // Não sintetiza faturas agendadas `cc_bill_` além de 12 meses para assinaturas
      // recorrentes longas (ex.: anuidades até 2039), evitando poluir o extrato/lançamentos.
      if (t.recurrence != FinanceRecurrence.none &&
          !t.isInstallment &&
          due.isAfter(billHorizonDue)) {
        continue;
      }
      final key = (card.id, due.year, due.month);
      pendingByCycle[key] = (pendingByCycle[key] ?? 0) + t.amountCents;
    }

    final nextDeleted = Map<String, String>.from(ledger.deletedItems);
    // Remove todas as entradas agendadas cc_bill_ pendentes para reconstruir de forma idempotente
    final nextTxs = ledger.transactions.where((t) {
      final isPendingBill =
          t.isCreditCardPayment &&
          t.status == FinanceTransactionStatus.pending &&
          (t.isScheduledCardBill || t.id.startsWith('cc_bill_'));
      if (isPendingBill) return false;
      return true;
    }).toList();

    final desiredBillIds = <String>{};
    for (final entry in pendingByCycle.entries) {
      final (cardId, dueYear, dueMonth) = entry.key;
      final card = cardsById[cardId];
      if (card == null) continue;
      final paidAlready = paidCreditsByCycle[entry.key] ?? 0;
      final rawRemaining = entry.value - paidAlready;
      final remainingCents = rawRemaining < 0 ? 0 : rawRemaining;
      if (remainingCents <= 0) continue;

      final billId = scheduledBillIdForCycle(cardId, dueYear, dueMonth);
      desiredBillIds.add(billId);
      nextDeleted.remove('tx:$billId');

      final existingBill = existingScheduleByCycle[entry.key];
      final maxD = DateTime(dueYear, dueMonth + 1, 0).day;
      final dueDt = DateTime(dueYear, dueMonth, card.dueDay.clamp(1, maxD));
      final dueIso =
          '${dueDt.year}-${dueDt.month.toString().padLeft(2, '0')}-${dueDt.day.toString().padLeft(2, '0')}';

      final candidateAcc = existingBill?.accountId ?? card.linkedAccountId;
      final effectiveAcc =
          (candidateAcc != null && accountIds.contains(candidateAcc))
          ? candidateAcc
          : (card.linkedAccountId != null &&
                    accountIds.contains(card.linkedAccountId)
                ? card.linkedAccountId
                : null);

      final autoExec = respectCardAutoPay
          ? (card.autoPayFromLinkedAccount && effectiveAcc != null)
          : (existingBill != null
                ? (existingBill.autoExecuteOnDueDate && effectiveAcc != null)
                : (card.autoPayFromLinkedAccount && effectiveAcc != null));

      final ymShort = FinanceFormatters.monthYearShort(dueYear, dueMonth);
      final billTx = FinanceTransaction(
        id: billId,
        type: FinanceTransactionType.expense,
        amountCents: remainingCents,
        description: 'Fatura ${card.name} ($ymShort)',
        category: 'Cartão de Crédito',
        counterparty: card.issuer.isNotEmpty ? card.issuer : card.name,
        accountId: effectiveAcc,
        creditCardId: card.id,
        dateIso: dueIso,
        status: FinanceTransactionStatus.pending,
        paymentMethod: autoExec ? 'auto' : 'manual',
        autoExecuteOnDueDate: autoExec,
        isCreditCardPayment: true,
        isScheduledCardBill: true,
        invoiceYear: dueYear,
        invoiceMonth: dueMonth,
        updatedAtIso:
            existingBill != null &&
                existingBill.amountCents == remainingCents &&
                existingBill.dateIso == dueIso &&
                existingBill.accountId == effectiveAcc &&
                existingBill.autoExecuteOnDueDate == autoExec
            ? existingBill.updatedAtIso
            : nowIso,
      );
      nextTxs.add(billTx);
    }

    // Marca como removidos agendamentos que não têm mais valor em aberto
    for (final oldBill in existingScheduleByCycle.values) {
      if (!desiredBillIds.contains(oldBill.id)) {
        nextDeleted['tx:${oldBill.id}'] = nowIso;
      }
    }

    nextTxs.sort((a, b) {
      final c = b.dateIso.compareTo(a.dateIso);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    return ledger.copyWith(transactions: nextTxs, deletedItems: nextDeleted);
  }

  Future<FinanceLedger> upsertCreditCard(FinanceCreditCard card) async {
    final ledger = await loadLedger();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final stampedCard = card.copyWith(updatedAtIso: nowIso);
    final list = List<FinanceCreditCard>.from(ledger.creditCards);
    final idx = list.indexWhere((c) => c.id == stampedCard.id);
    if (idx >= 0) {
      list[idx] = stampedCard;
    } else {
      list.add(stampedCard);
    }
    final nextDeleted = Map<String, String>.from(ledger.deletedItems)
      ..remove('card:${stampedCard.id}');
    final synced = _syncScheduledCardBills(
      ledger.copyWith(creditCards: list, deletedItems: nextDeleted),
      respectCardAutoPay: true,
    );
    return saveLedger(synced);
  }

  Future<FinanceLedger> deleteCreditCard(String id) async {
    final ledger = await loadLedger();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextDeleted = Map<String, String>.from(ledger.deletedItems)
      ..['card:$id'] = nowIso;
    final synced = _syncScheduledCardBills(
      ledger.copyWith(
        creditCards: ledger.creditCards.where((c) => c.id != id).toList(),
        deletedItems: nextDeleted,
      ),
    );
    return saveLedger(synced);
  }

  /// Paga total ou parcialmente uma fatura do cartão (ou adianta valor para liberar limite),
  /// debitando da conta bancária informada com total transparência contábil e opção
  /// de simular/lançar encargos do Mercado Pago (Rotativo ou Parcelamento + IOF).
  Future<FinanceLedger> payCreditCardAmount({
    required String cardId,
    required String paymentAccountId,
    required DateTime referenceDate,
    int? invoiceYear,
    int? invoiceMonth,
    int? partialAmountCents,
    FinanceCardPartialFinancingPlan? financingPlan,
  }) async {
    final ledger = await loadLedger();
    final card = ledger.creditCards.where((c) => c.id == cardId).firstOrNull;
    if (card == null) return ledger;

    final nowIso = DateTime.now().toUtc().toIso8601String();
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

    final rawRemainingOpen = cyclePendingTotal - partialAlreadyPaid;
    final remainingOpen = rawRemainingOpen < 0 ? 0 : rawRemainingOpen;
    final payCents = partialAmountCents ?? remainingOpen;
    if (payCents <= 0) return ledger;

    final updatedTx = List<FinanceTransaction>.from(ledger.transactions);
    final isFullSettle = payCents >= remainingOpen && remainingOpen > 0;
    final rawUnpaidAfter = remainingOpen - payCents;
    final unpaidBalanceAfterPay = rawUnpaidAfter < 0 ? 0 : rawUnpaidAfter;
    final applyFinancingCarryover =
        !isFullSettle &&
        unpaidBalanceAfterPay > 0 &&
        financingPlan != null &&
        financingPlan.strategy != CardPartialPaymentStrategy.advanceOnly &&
        financingPlan.carryOverToNextInvoice;

    if (isFullSettle || applyFinancingCarryover) {
      for (final idx in matchingIndices) {
        updatedTx[idx] = updatedTx[idx].copyWith(
          status: FinanceTransactionStatus.paid,
          updatedAtIso: nowIso,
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
            : 'Pagamento Parcial Fatura ${card.name} ($ymLabel)',
        category: 'Cartão de Crédito',
        counterparty: card.issuer.isNotEmpty ? card.issuer : card.name,
        accountId: paymentAccountId,
        creditCardId: card.id,
        dateIso: payIso,
        status: FinanceTransactionStatus.paid,
        isCreditCardPayment: true,
        invoiceYear: targetYear,
        invoiceMonth: targetMonth,
        appliedToBalance: true,
        updatedAtIso: nowIso,
      ),
    );

    if (applyFinancingCarryover) {
      final nextMonthDt = DateTime(targetYear, targetMonth + 1, 1);
      final firstPurchaseDt = FinanceLedger.purchaseDateForDueCycle(
        card,
        nextMonthDt.year,
        nextMonthDt.month,
      );
      String isoOf(DateTime d) =>
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

      if (financingPlan.strategy == CardPartialPaymentStrategy.revolving) {
        final sim = MercadoPagoCardRates.simulateRevolving(
          principalCents: unpaidBalanceAfterPay,
          monthlyRatePct: financingPlan.monthlyRatePct,
          days: financingPlan.daysInCycle,
          includeLateFees: financingPlan.includeLateFees,
          daysLate: financingPlan.daysLate,
        );
        updatedTx.insert(
          0,
          FinanceTransaction(
            id: _uuid.v4(),
            type: FinanceTransactionType.expense,
            amountCents: sim.totalFinancedWithChargesCents,
            description: 'Saldo Rotativo Fatura $ymLabel + Encargos MP',
            category: 'Cartão de Crédito',
            counterparty: card.issuer.isNotEmpty ? card.issuer : card.name,
            creditCardId: card.id,
            dateIso: isoOf(firstPurchaseDt),
            status: FinanceTransactionStatus.pending,
            paymentMethod: 'credit_card',
            notes:
                'Principal ${FinanceFormatters.brl(sim.principalCents)} + Juros ${sim.monthlyRatePct.toStringAsFixed(2)}% (${FinanceFormatters.brl(sim.interestCents)}) + IOF (${FinanceFormatters.brl(sim.iofCents)})${sim.lateFeesCents > 0 ? ' + Multa/Mora (${FinanceFormatters.brl(sim.lateFeesCents)})' : ''}',
            updatedAtIso: nowIso,
          ),
        );
      } else if (financingPlan.strategy ==
          CardPartialPaymentStrategy.installmentPlan) {
        final sim = MercadoPagoCardRates.simulateInstallmentPlan(
          principalCents: unpaidBalanceAfterPay,
          installments: financingPlan.installments,
          monthlyRatePct: financingPlan.monthlyRatePct,
        );
        final grpId = _uuid.v4();
        for (var i = 0; i < sim.installments; i++) {
          final cycleMonth = DateTime(
            nextMonthDt.year,
            nextMonthDt.month + i,
            1,
          );
          final pDt = FinanceLedger.purchaseDateForDueCycle(
            card,
            cycleMonth.year,
            cycleMonth.month,
          );
          updatedTx.insert(
            0,
            FinanceTransaction(
              id: _uuid.v4(),
              type: FinanceTransactionType.expense,
              amountCents: sim.installmentAmountCents,
              description: 'Parcelamento Fatura $ymLabel (${card.name})',
              category: 'Cartão de Crédito',
              counterparty: card.issuer.isNotEmpty ? card.issuer : card.name,
              creditCardId: card.id,
              dateIso: isoOf(pDt),
              status: FinanceTransactionStatus.pending,
              paymentMethod: 'credit_card',
              installmentIndex: i + 1,
              installmentTotal: sim.installments,
              installmentGroupId: grpId,
              notes:
                  'Principal ${FinanceFormatters.brl(sim.principalCents)} · Taxa ${sim.monthlyRatePct.toStringAsFixed(2)}%/mês + IOF (${FinanceFormatters.brl(sim.iofCents)})',
              updatedAtIso: nowIso,
            ),
          );
        }
      }
    }

    final updatedAccounts = _applyBalanceDelta(
      ledger.accounts,
      accountId: paymentAccountId,
      deltaCents: -payCents,
      nowIso: nowIso,
    );

    final synced = _syncScheduledCardBills(
      ledger.copyWith(accounts: updatedAccounts, transactions: updatedTx),
    );
    return saveLedger(synced);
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
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final stamped = piggy.copyWith(updatedAtIso: nowIso);
    final list = List<FinancePiggyBank>.from(ledger.piggyBanks);
    final idx = list.indexWhere((p) => p.id == stamped.id);
    if (idx >= 0) {
      list[idx] = stamped;
    } else {
      list.add(stamped);
    }
    final nextDeleted = Map<String, String>.from(ledger.deletedItems)
      ..remove('piggy:${stamped.id}');
    return saveLedger(
      ledger.copyWith(piggyBanks: list, deletedItems: nextDeleted),
    );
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

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final piggy = ledger.piggyBanks[idx];
    final nextVal = (piggy.currentCents + deltaCents).clamp(0, 999999999);
    final nextPiggies = List<FinancePiggyBank>.from(ledger.piggyBanks);
    nextPiggies[idx] = piggy.copyWith(
      currentCents: nextVal,
      updatedAtIso: nowIso,
    );

    final now = DateTime.now();
    final iso =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    var nextAccounts = ledger.accounts;
    var appliedToBal = false;
    if (accountId != null &&
        accountId.isNotEmpty &&
        (piggy.accountId == null || piggy.accountId!.isEmpty)) {
      nextAccounts = _applyBalanceDelta(
        nextAccounts,
        accountId: accountId,
        deltaCents: -deltaCents,
        nowIso: nowIso,
      );
      appliedToBal = true;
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
      appliedToBalance: appliedToBal,
      updatedAtIso: nowIso,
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
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextDeleted = Map<String, String>.from(ledger.deletedItems)
      ..['piggy:$id'] = nowIso;
    return saveLedger(
      ledger.copyWith(
        piggyBanks: ledger.piggyBanks.where((p) => p.id != id).toList(),
        deletedItems: nextDeleted,
      ),
    );
  }

  // ===========================================================================
  // LANÇAMENTOS (ENTRADAS, SAÍDAS, PARCELAS, RECORRÊNCIAS) & COMPROVANTES
  // ===========================================================================

  Future<FinanceLedger> recordTransaction(FinanceTransaction tx) async {
    final ledger = await loadLedger();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final txs = List<FinanceTransaction>.from(ledger.transactions);
    final existingIdx = txs.indexWhere((e) => e.id == tx.id);

    var nextAccounts = ledger.accounts;
    if (existingIdx >= 0) {
      nextAccounts = _applyTransactionEffect(
        nextAccounts,
        txs[existingIdx],
        reverse: true,
        nowIso: nowIso,
      );
    }

    final shouldMarkApplied =
        tx.status == FinanceTransactionStatus.paid &&
        (tx.creditCardId == null || tx.isCreditCardPayment);
    final stampedTx = tx.copyWith(
      appliedToBalance: shouldMarkApplied,
      updatedAtIso: nowIso,
    );

    if (existingIdx >= 0) {
      txs[existingIdx] = stampedTx;
    } else {
      txs.insert(0, stampedTx);
    }

    nextAccounts = _applyTransactionEffect(
      nextAccounts,
      stampedTx,
      reverse: false,
      nowIso: nowIso,
    );
    final nextDeleted = Map<String, String>.from(ledger.deletedItems)
      ..remove('tx:${stampedTx.id}');
    final synced = _syncScheduledCardBills(
      ledger.copyWith(
        accounts: nextAccounts,
        transactions: txs,
        deletedItems: nextDeleted,
      ),
    );
    return saveLedger(synced);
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
    final nowIso = DateTime.now().toUtc().toIso8601String();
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
          appliedToBalance: false,
          updatedAtIso: nowIso,
        ),
      );
    }

    final synced = _syncScheduledCardBills(ledger.copyWith(transactions: txs));
    return saveLedger(synced);
  }

  static DateTime _nthOccurrenceDate(
    DateTime startDate,
    FinanceRecurrence recurrence,
    int index, {
    int? anchorDay,
  }) {
    final dayPref = anchorDay ?? startDate.day;
    if (recurrence == FinanceRecurrence.monthly) {
      final ym = DateTime(startDate.year, startDate.month + index, 1);
      final maxDay = DateTime(ym.year, ym.month + 1, 0).day;
      return DateTime(ym.year, ym.month, dayPref.clamp(1, maxDay));
    }
    if (recurrence == FinanceRecurrence.yearly) {
      final y = startDate.year + index;
      final maxDay = DateTime(y, startDate.month + 1, 0).day;
      return DateTime(y, startDate.month, dayPref.clamp(1, maxDay));
    }
    return DateTime(
      startDate.year,
      startDate.month,
      startDate.day,
    ).add(Duration(days: 7 * index));
  }

  static int defaultContinuousCountFor(FinanceRecurrence recurrence) {
    switch (recurrence) {
      case FinanceRecurrence.weekly:
        return 56;
      case FinanceRecurrence.monthly:
        return 24;
      case FinanceRecurrence.yearly:
        return 5;
      case FinanceRecurrence.none:
        return 1;
    }
  }

  /// Cria uma série recorrente concreta (semanal, mensal ou anual) garantindo que o mês
  /// inicial e todos os seguintes apareçam com o mesmo `recurrenceGroupId`, preservando
  /// `recurrence` em cada ocorrência para que edições/exclusões em qualquer mês funcionem.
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
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final today = DateTime(now.year, now.month, now.day);
    final startDate = baseTx.parsedDate ?? today;
    final anchorDay = baseTx.recurrenceAnchorDay ?? startDate.day;
    final groupId = (baseTx.recurrenceGroupId?.isNotEmpty ?? false)
        ? baseTx.recurrenceGroupId!
        : _uuid.v4();
    final count = occurrences.clamp(1, 120);

    final dates = [
      for (var i = 0; i < count; i++)
        _nthOccurrenceDate(
          startDate,
          baseTx.recurrence,
          i,
          anchorDay: anchorDay,
        ),
    ];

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
      final applied =
          effectiveStatus == FinanceTransactionStatus.paid &&
          baseTx.creditCardId == null;
      final item = baseTx.copyWith(
        id: (i == 0 && baseTx.id.isNotEmpty) ? baseTx.id : _uuid.v4(),
        dateIso: isoOf(dt),
        status: effectiveStatus,
        recurrence: baseTx.recurrence,
        recurrenceGroupId: groupId,
        recurrenceAnchorDay: anchorDay,
        recurrenceEndIso: endIso,
        clearRecurrenceEndIso: continuous,
        appliedToBalance: applied,
        updatedAtIso: nowIso,
      );
      txs.insert(0, item);
      accounts = _applyTransactionEffect(
        accounts,
        item,
        reverse: false,
        nowIso: nowIso,
      );
    }

    txs.sort((a, b) => b.dateIso.compareTo(a.dateIso));
    final synced = _syncScheduledCardBills(
      ledger.copyWith(accounts: accounts, transactions: txs),
    );
    return saveLedger(synced);
  }

  /// Converte um lançamento avulso existente em série recorrente concreta,
  /// preservando o registro atual como âncora e gerando os próximos períodos.
  Future<FinanceLedger> convertToRecurringSeries({
    required FinanceTransaction anchorOld,
    required FinanceTransaction editedTemplate,
    int? occurrences,
    bool continuous = true,
    DateTime? referenceNow,
  }) async {
    if (editedTemplate.recurrence == FinanceRecurrence.none) {
      return recordTransaction(editedTemplate);
    }
    final ledger = await loadLedger();
    final now = referenceNow ?? DateTime.now();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final today = DateTime(now.year, now.month, now.day);
    final startDate = editedTemplate.parsedDate ?? today;
    final anchorDay = editedTemplate.recurrenceAnchorDay ?? startDate.day;
    final groupId = (anchorOld.recurrenceGroupId?.isNotEmpty ?? false)
        ? anchorOld.recurrenceGroupId!
        : _uuid.v4();
    final effectiveCount =
        (occurrences ??
                (continuous
                    ? defaultContinuousCountFor(editedTemplate.recurrence)
                    : 12))
            .clamp(1, 120);

    final dates = [
      for (var i = 0; i < effectiveCount; i++)
        _nthOccurrenceDate(
          startDate,
          editedTemplate.recurrence,
          i,
          anchorDay: anchorDay,
        ),
    ];

    String isoOf(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final endIso = continuous ? null : isoOf(dates.last);

    var accounts = ledger.accounts;
    final txs = List<FinanceTransaction>.from(ledger.transactions);
    final existingIdx = txs.indexWhere((e) => e.id == anchorOld.id);
    if (existingIdx >= 0) {
      accounts = _applyTransactionEffect(
        accounts,
        txs[existingIdx],
        reverse: true,
        nowIso: nowIso,
      );
      txs.removeAt(existingIdx);
    }

    for (var i = 0; i < dates.length; i++) {
      final dt = dates[i];
      final isFuture = dt.isAfter(today);
      final keepPaidAnchor =
          i == 0 && anchorOld.status == FinanceTransactionStatus.paid;
      final effectiveStatus = editedTemplate.creditCardId != null
          ? FinanceTransactionStatus.pending
          : (keepPaidAnchor
                ? FinanceTransactionStatus.paid
                : (!isFuture &&
                          (editedTemplate.autoExecuteOnDueDate ||
                              (i == 0 &&
                                  editedTemplate.status ==
                                      FinanceTransactionStatus.paid))
                      ? FinanceTransactionStatus.paid
                      : (isFuture
                            ? FinanceTransactionStatus.pending
                            : editedTemplate.status)));
      final applied =
          effectiveStatus == FinanceTransactionStatus.paid &&
          editedTemplate.creditCardId == null;
      final item = editedTemplate.copyWith(
        id: i == 0 ? anchorOld.id : _uuid.v4(),
        dateIso: isoOf(dt),
        status: effectiveStatus,
        recurrence: editedTemplate.recurrence,
        recurrenceGroupId: groupId,
        recurrenceAnchorDay: anchorDay,
        recurrenceEndIso: endIso,
        clearRecurrenceEndIso: continuous,
        appliedToBalance: applied,
        updatedAtIso: nowIso,
      );
      txs.insert(0, item);
      accounts = _applyTransactionEffect(
        accounts,
        item,
        reverse: false,
        nowIso: nowIso,
      );
    }

    txs.sort((a, b) => b.dateIso.compareTo(a.dateIso));
    final synced = _syncScheduledCardBills(
      ledger.copyWith(accounts: accounts, transactions: txs),
    );
    return saveLedger(synced);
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
  /// (`onlyThis`, `thisAndFuture`, `thisAndPast`, `allInSeries`) preservando ou deslocando
  /// datas corretamente, sem marcar meses futuros como pagos por engano e expandindo
  /// ocorrências faltantes quando necessário.
  Future<FinanceLedger> updateSeriesTransactions({
    required FinanceTransaction anchorOld,
    required FinanceTransaction editedTemplate,
    required FinanceSeriesScope scope,
    bool updateDateForSingleOnly = false,
    bool? applyStatusToSeries,
    DateTime? referenceNow,
  }) async {
    if (scope == FinanceSeriesScope.onlyThis) {
      final single = editedTemplate.copyWith(
        dateIso: updateDateForSingleOnly && editedTemplate.dateIso.isEmpty
            ? anchorOld.dateIso
            : editedTemplate.dateIso,
      );
      return recordTransaction(single);
    }

    final ledger = await loadLedger();
    final now = referenceNow ?? DateTime.now();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final today = DateTime(now.year, now.month, now.day);

    final targetIndices = _findSeriesTargetIndices(
      ledger,
      anchorOld,
      scope,
    ).toSet();
    if (targetIndices.isEmpty) {
      if (editedTemplate.recurrence != FinanceRecurrence.none) {
        return convertToRecurringSeries(
          anchorOld: anchorOld,
          editedTemplate: editedTemplate,
          referenceNow: now,
        );
      }
      return recordTransaction(editedTemplate);
    }

    var accounts = ledger.accounts;
    final txs = List<FinanceTransaction>.from(ledger.transactions);
    final explicitStatusToggle = applyStatusToSeries == true;

    final oldAnchorDt = anchorOld.parsedDate;
    final newAnchorDt = editedTemplate.parsedDate;
    final dateChanged =
        oldAnchorDt != null &&
        newAnchorDt != null &&
        editedTemplate.dateIso != anchorOld.dateIso;
    final monthShift = (oldAnchorDt != null && newAnchorDt != null)
        ? ((newAnchorDt.year - oldAnchorDt.year) * 12 +
              (newAnchorDt.month - oldAnchorDt.month))
        : 0;
    final dayDelta = (oldAnchorDt != null && newAnchorDt != null)
        ? newAnchorDt.difference(oldAnchorDt).inDays
        : 0;
    final resolvedGroupId =
        (editedTemplate.recurrenceGroupId?.isNotEmpty ?? false)
        ? editedTemplate.recurrenceGroupId!
        : ((anchorOld.recurrenceGroupId?.isNotEmpty ?? false)
              ? anchorOld.recurrenceGroupId!
              : (editedTemplate.recurrence != FinanceRecurrence.none
                    ? _uuid.v4()
                    : null));
    final newAnchorDay = newAnchorDt?.day ?? anchorOld.recurrenceAnchorDay;

    String isoOf(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    String computeUpdatedDateIso(FinanceTransaction old, bool isAnchor) {
      if (isAnchor) {
        return updateDateForSingleOnly ? old.dateIso : editedTemplate.dateIso;
      }
      if (updateDateForSingleOnly || !dateChanged) return old.dateIso;
      final oldDt = old.parsedDate;
      if (oldDt == null) return old.dateIso;
      if (editedTemplate.recurrence == FinanceRecurrence.weekly) {
        return isoOf(oldDt.add(Duration(days: dayDelta)));
      }
      if (editedTemplate.recurrence == FinanceRecurrence.yearly) {
        final targetY = oldDt.year + (newAnchorDt.year - oldAnchorDt.year);
        final maxD = DateTime(targetY, newAnchorDt.month + 1, 0).day;
        return isoOf(
          DateTime(targetY, newAnchorDt.month, newAnchorDt.day.clamp(1, maxD)),
        );
      }
      final ym = DateTime(oldDt.year, oldDt.month + monthShift, 1);
      final maxD = DateTime(ym.year, ym.month + 1, 0).day;
      return isoOf(DateTime(ym.year, ym.month, newAnchorDt.day.clamp(1, maxD)));
    }

    final coveredMonths = <String>{};
    final coveredIsos = <String>{};
    var seriesMaxDate = newAnchorDt ?? oldAnchorDt ?? today;

    for (final idx in targetIndices) {
      final old = txs[idx];
      accounts = _applyTransactionEffect(
        accounts,
        old,
        reverse: true,
        nowIso: nowIso,
      );

      final isAnchor = old.id == anchorOld.id;
      final nextDateIso = computeUpdatedDateIso(old, isAnchor);
      final nextDt = DateTime.tryParse(nextDateIso);
      if (nextDt != null && nextDt.isAfter(seriesMaxDate)) {
        seriesMaxDate = nextDt;
      }

      FinanceTransactionStatus targetStatus;
      if (explicitStatusToggle) {
        targetStatus = editedTemplate.status;
      } else if (isAnchor) {
        targetStatus = editedTemplate.creditCardId != null
            ? FinanceTransactionStatus.pending
            : editedTemplate.status;
      } else {
        // Em edições de campos (valor/descrição/auto), NUNCA marca meses futuros
        // como já pagos; eles continuam pendentes até o vencimento e executam no automático.
        final isFutureOcc = nextDt != null && nextDt.isAfter(today);
        if (editedTemplate.creditCardId != null) {
          targetStatus = FinanceTransactionStatus.pending;
        } else if (isFutureOcc) {
          targetStatus = FinanceTransactionStatus.pending;
        } else {
          targetStatus = old.status;
        }
      }

      final willApply =
          targetStatus == FinanceTransactionStatus.paid &&
          editedTemplate.creditCardId == null;
      final next = old.copyWith(
        type: editedTemplate.type,
        amountCents: editedTemplate.amountCents,
        description: editedTemplate.description,
        category: editedTemplate.category,
        counterparty: editedTemplate.counterparty,
        accountId: editedTemplate.accountId,
        clearAccountId: editedTemplate.accountId == null,
        destinationAccountId: editedTemplate.destinationAccountId,
        clearDestinationAccountId: editedTemplate.destinationAccountId == null,
        creditCardId: editedTemplate.creditCardId,
        clearCreditCardId: editedTemplate.creditCardId == null,
        dateIso: nextDateIso,
        status: targetStatus,
        recurrence: editedTemplate.recurrence,
        recurrenceGroupId: resolvedGroupId ?? old.recurrenceGroupId,
        recurrenceAnchorDay: newAnchorDay ?? old.recurrenceAnchorDay,
        tags: editedTemplate.tags,
        notes: editedTemplate.notes,
        paymentMethod: editedTemplate.paymentMethod,
        autoExecuteOnDueDate: editedTemplate.autoExecuteOnDueDate,
        receipts: isAnchor ? editedTemplate.receipts : old.receipts,
        appliedToBalance: willApply,
        updatedAtIso: nowIso,
      );
      txs[idx] = next;
      accounts = _applyTransactionEffect(
        accounts,
        next,
        reverse: false,
        nowIso: nowIso,
      );
    }

    // Garante que não existam buracos/meses pulados após o âncora quando a série é recorrente
    if (!explicitStatusToggle &&
        editedTemplate.recurrence != FinanceRecurrence.none &&
        (scope == FinanceSeriesScope.thisAndFuture ||
            scope == FinanceSeriesScope.allInSeries)) {
      for (final t in txs) {
        final sameGroup =
            resolvedGroupId != null && t.recurrenceGroupId == resolvedGroupId;
        if (!sameGroup) continue;
        if (t.dateIso.length >= 7) {
          coveredMonths.add(t.dateIso.substring(0, 7));
        }
        coveredIsos.add(t.dateIso);
      }

      final startOrigin = newAnchorDt ?? oldAnchorDt ?? today;
      final targetHorizonCount = defaultContinuousCountFor(
        editedTemplate.recurrence,
      );
      final endLimit =
          (editedTemplate.recurrenceEndIso != null &&
              editedTemplate.recurrenceEndIso!.isNotEmpty)
          ? DateTime.tryParse(editedTemplate.recurrenceEndIso!)
          : null;

      for (var i = 1; i < targetHorizonCount; i++) {
        final occDt = _nthOccurrenceDate(
          startOrigin,
          editedTemplate.recurrence,
          i,
          anchorDay: newAnchorDay,
        );
        if (endLimit != null && occDt.isAfter(endLimit)) break;
        final occIso = isoOf(occDt);
        final occYm = occIso.substring(0, 7);
        if (editedTemplate.skippedYearMonths.contains(occYm)) continue;
        final alreadyExists =
            editedTemplate.recurrence == FinanceRecurrence.weekly
            ? coveredIsos.contains(occIso)
            : coveredMonths.contains(occYm);
        if (alreadyExists) continue;

        final isFutureOcc = occDt.isAfter(today);
        final effStatus = editedTemplate.creditCardId != null || isFutureOcc
            ? FinanceTransactionStatus.pending
            : (editedTemplate.autoExecuteOnDueDate
                  ? FinanceTransactionStatus.paid
                  : FinanceTransactionStatus.pending);
        final willApply =
            effStatus == FinanceTransactionStatus.paid &&
            editedTemplate.creditCardId == null;
        final spawned = editedTemplate.copyWith(
          id: _uuid.v4(),
          dateIso: occIso,
          status: effStatus,
          recurrence: editedTemplate.recurrence,
          recurrenceGroupId: resolvedGroupId,
          recurrenceAnchorDay: newAnchorDay,
          appliedToBalance: willApply,
          receipts: const [],
          updatedAtIso: nowIso,
        );
        txs.add(spawned);
        coveredMonths.add(occYm);
        coveredIsos.add(occIso);
        accounts = _applyTransactionEffect(
          accounts,
          spawned,
          reverse: false,
          nowIso: nowIso,
        );
      }
    }

    txs.sort((a, b) => b.dateIso.compareTo(a.dateIso));
    final synced = _syncScheduledCardBills(
      ledger.copyWith(accounts: accounts, transactions: txs),
    );
    return saveLedger(synced);
  }

  /// Exclui um lançamento ou toda a série/parcelamento (para frente, para trás ou tudo),
  /// estornando impactos em conta bancária, gravando tombstones E2EE e impedindo que
  /// meses apagados voltem como projeção.
  Future<FinanceLedger> deleteSeriesTransactions({
    required FinanceTransaction anchorTx,
    required FinanceSeriesScope scope,
  }) async {
    final ledger = await loadLedger();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final targetIndices = _findSeriesTargetIndices(
      ledger,
      anchorTx,
      scope,
    ).toSet();
    if (targetIndices.isEmpty) return ledger;

    var accounts = ledger.accounts;
    final remaining = <FinanceTransaction>[];
    final nextDeleted = Map<String, String>.from(ledger.deletedItems);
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
        nextDeleted['tx:${t.id}'] = nowIso;
        accounts = _applyTransactionEffect(
          accounts,
          t,
          reverse: true,
          nowIso: nowIso,
        );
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
            kept = kept.copyWith(
              recurrenceEndIso: dayBeforeIso,
              updatedAtIso: nowIso,
            );
          } else if (scope == FinanceSeriesScope.onlyThis &&
              targetYm.isNotEmpty &&
              !t.skippedYearMonths.contains(targetYm)) {
            kept = kept.copyWith(
              skippedYearMonths: [...t.skippedYearMonths, targetYm],
              updatedAtIso: nowIso,
            );
          }
        }
        remaining.add(kept);
      }
    }

    final synced = _syncScheduledCardBills(
      ledger.copyWith(
        accounts: accounts,
        transactions: remaining,
        deletedItems: nextDeleted,
      ),
    );
    return saveLedger(synced);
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
    final nowIso = DateTime.now().toUtc().toIso8601String();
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
          updated.add(
            t.copyWith(recurrenceEndIso: dayBeforeIso, updatedAtIso: nowIso),
          );
          continue;
        } else if (scope == FinanceSeriesScope.onlyThis &&
            targetYm.isNotEmpty &&
            !t.skippedYearMonths.contains(targetYm)) {
          updated.add(
            t.copyWith(
              skippedYearMonths: [...t.skippedYearMonths, targetYm],
              updatedAtIso: nowIso,
            ),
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
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final stamped = category.copyWith(updatedAtIso: nowIso);
    final list = List<FinanceCategoryMeta>.from(ledger.categoryConfigs);
    final idx = list.indexWhere((c) => c.id == stamped.id);
    if (idx >= 0) {
      list[idx] = stamped;
    } else {
      list.add(stamped);
    }
    final nextDeleted = Map<String, String>.from(ledger.deletedItems)
      ..remove('cat:${stamped.id}');
    return saveLedger(
      ledger.copyWith(categoryConfigs: list, deletedItems: nextDeleted),
    );
  }

  Future<FinanceLedger> deleteCategoryConfig(String id) async {
    final ledger = await loadLedger();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextDeleted = Map<String, String>.from(ledger.deletedItems)
      ..['cat:$id'] = nowIso;
    return saveLedger(
      ledger.copyWith(
        categoryConfigs: ledger.categoryConfigs
            .where((c) => c.id != id)
            .toList(),
        deletedItems: nextDeleted,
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
        markAsPaid ??
        (entry.sourceTx.creditCardId == null &&
            effDt != null &&
            !effDt.isAfter(today));
    final physical = entry.sourceTx.copyWith(
      id: _uuid.v4(),
      dateIso: entry.effectiveDateIso,
      status: effectivePaid
          ? FinanceTransactionStatus.paid
          : FinanceTransactionStatus.pending,
      recurrence: entry.sourceTx.recurrence,
      recurrenceGroupId: entry.sourceTx.recurrenceGroupId ?? entry.sourceTx.id,
      recurrenceAnchorDay:
          entry.sourceTx.recurrenceAnchorDay ?? entry.sourceTx.parsedDate?.day,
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
    final nowIso = DateTime.now().toUtc().toIso8601String();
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
        appliedToBalance: applyNetDeltaToAccount,
        updatedAtIso: nowIso,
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
            a.copyWith(
              balanceCents: reconcileEndingBalanceCents,
              updatedAtIso: nowIso,
            )
          else
            a,
      ];
    } else if (applyNetDeltaToAccount && netDeltaCents != 0) {
      nextAccounts = _applyBalanceDelta(
        nextAccounts,
        accountId: accountId,
        deltaCents: netDeltaCents,
        nowIso: nowIso,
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
    String? nowIso,
  }) {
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
        nowIso: nowIso,
      );
    } else if (tx.type == FinanceTransactionType.expense &&
        tx.accountId != null) {
      out = _applyBalanceDelta(
        out,
        accountId: tx.accountId!,
        deltaCents: -tx.amountCents * factor,
        nowIso: nowIso,
      );
    } else if (tx.type == FinanceTransactionType.transfer) {
      if (tx.accountId != null) {
        out = _applyBalanceDelta(
          out,
          accountId: tx.accountId!,
          deltaCents: -tx.amountCents * factor,
          nowIso: nowIso,
        );
      }
      if (tx.destinationAccountId != null) {
        out = _applyBalanceDelta(
          out,
          accountId: tx.destinationAccountId!,
          deltaCents: tx.amountCents * factor,
          nowIso: nowIso,
        );
      }
    }
    return out;
  }

  List<FinanceAccount> _applyBalanceDelta(
    List<FinanceAccount> accounts, {
    required String accountId,
    required int deltaCents,
    String? nowIso,
  }) {
    return [
      for (final a in accounts)
        if (a.id == accountId)
          a.copyWith(
            balanceCents: a.balanceCents + deltaCents,
            updatedAtIso: nowIso ?? a.updatedAtIso,
          )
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
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final txs = List<FinanceTransaction>.from(ledger.transactions);
    txs[idx] = txs[idx].copyWith(
      autoExecuteOnDueDate: enabled,
      paymentMethod: enabled ? 'auto' : 'manual',
      updatedAtIso: nowIso,
    );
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
    final nowIso = DateTime.now().toUtc().toIso8601String();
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

    // 1. Efetiva lançamentos agendados (pending) não-cartão cujo vencimento chegou
    for (var i = 0; i < txs.length; i++) {
      final t = txs[i];
      if (!t.autoExecuteOnDueDate ||
          t.status != FinanceTransactionStatus.pending ||
          t.creditCardId != null ||
          t.isCreditCardPayment ||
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
        appliedToBalance: true,
        updatedAtIso: nowIso,
      );
      txs[i] = promoted;
      accounts = _applyTransactionEffect(
        accounts,
        promoted,
        reverse: false,
        nowIso: nowIso,
      );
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

    final groupedCandidates = <String, List<FinanceTransaction>>{};
    for (final t in txs) {
      if (!t.autoExecuteOnDueDate ||
          t.recurrence == FinanceRecurrence.none ||
          t.type == FinanceTransactionType.transfer ||
          t.isCreditCardPayment) {
        continue;
      }
      final validDest =
          (t.creditCardId != null && cardsById.containsKey(t.creditCardId)) ||
          (t.accountId != null && accountIds.contains(t.accountId));
      if (!validDest) continue;
      final gk = (t.recurrenceGroupId?.isNotEmpty ?? false)
          ? t.recurrenceGroupId!
          : t.id;
      (groupedCandidates[gk] ??= <FinanceTransaction>[]).add(t);
    }

    for (final entry in groupedCandidates.entries) {
      final groupItems = entry.value
        ..sort((a, b) => a.dateIso.compareTo(b.dateIso));
      final earliestOrigin = groupItems.first.parsedDate;
      final tpl = groupItems.last;
      if (earliestOrigin == null) continue;
      final groupId = entry.key;
      final sig = nameSigOf(tpl);
      final anchorDay = groupItems
          .map((e) => e.recurrenceAnchorDay ?? e.parsedDate?.day ?? 1)
          .reduce((a, b) => a > b ? a : b);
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
          recurrence: tpl.recurrence,
          recurrenceGroupId: groupId,
          recurrenceAnchorDay: anchorDay,
          paymentMethod: isCard
              ? 'credit_card'
              : (tpl.paymentMethod.isEmpty ? 'auto' : tpl.paymentMethod),
          autoExecuteOnDueDate: true,
          appliedToBalance: !isCard,
          updatedAtIso: nowIso,
        );
        txs.add(child);
        markCovered(child, effDate);
        if (!isCard) {
          accounts = _applyTransactionEffect(
            accounts,
            child,
            reverse: false,
            nowIso: nowIso,
          );
        }
        materializedRecurring++;
      }

      if (tpl.recurrence == FinanceRecurrence.monthly) {
        var cursor = DateTime(earliestOrigin.year, earliestOrigin.month + 1, 1);
        final minAllowed = DateTime(today.year - 1, today.month, 1);
        if (cursor.isBefore(minAllowed)) cursor = minAllowed;
        final endMonth = DateTime(today.year, today.month, 1);
        while (!cursor.isAfter(endMonth)) {
          final maxDay = DateTime(cursor.year, cursor.month + 1, 0).day;
          final eff = DateTime(
            cursor.year,
            cursor.month,
            anchorDay.clamp(1, maxDay),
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
        final startYear = (earliestOrigin.year + 1) < (today.year - 2)
            ? (today.year - 2)
            : (earliestOrigin.year + 1);
        for (var y = startYear; y <= today.year; y++) {
          final maxDay = DateTime(y, earliestOrigin.month + 1, 0).day;
          final eff = DateTime(
            y,
            earliestOrigin.month,
            anchorDay.clamp(1, maxDay),
          );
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
          earliestOrigin.year,
          earliestOrigin.month,
          earliestOrigin.day,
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

    // 3. Pagamento automático de faturas vencidas para cartões / faturas agendadas
    for (final card in ledger.creditCards) {
      final byDueIso = <String, List<int>>{};
      final partialPaidByCycle = <(int, int), int>{};
      final scheduledBillByCycle = <(int, int), int>{};
      for (var i = 0; i < txs.length; i++) {
        final t = txs[i];
        if (t.creditCardId != card.id ||
            t.type != FinanceTransactionType.expense) {
          continue;
        }
        final dt = t.parsedDate;
        if (dt == null) continue;
        if (t.isCreditCardPayment) {
          final py = t.invoiceYear ?? dt.year;
          final pm = t.invoiceMonth ?? dt.month;
          if (t.status == FinanceTransactionStatus.paid) {
            partialPaidByCycle[(py, pm)] =
                (partialPaidByCycle[(py, pm)] ?? 0) + t.amountCents;
          } else if (t.isScheduledCardBill || t.id.startsWith('cc_bill_')) {
            scheduledBillByCycle[(py, pm)] = i;
          }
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
        final schedIdx = dueDt != null
            ? scheduledBillByCycle[(dueDt.year, dueDt.month)]
            : null;
        final schedBill = schedIdx != null ? txs[schedIdx] : null;
        final effectiveAuto =
            schedBill?.autoExecuteOnDueDate ?? card.autoPayFromLinkedAccount;
        final effectiveAcc = schedBill?.accountId ?? card.linkedAccountId;
        if (!effectiveAuto ||
            effectiveAcc == null ||
            !accountIds.contains(effectiveAcc)) {
          continue;
        }

        var totalCycleCents = 0;
        for (final idx in entry.value) {
          totalCycleCents += txs[idx].amountCents;
          txs[idx] = txs[idx].copyWith(
            status: FinanceTransactionStatus.paid,
            updatedAtIso: nowIso,
          );
        }
        final alreadyPartial = dueDt == null
            ? 0
            : (partialPaidByCycle[(dueDt.year, dueDt.month)] ?? 0);
        final rawRemainingToDebit = totalCycleCents - alreadyPartial;
        final remainingToDebit = rawRemainingToDebit < 0
            ? 0
            : rawRemainingToDebit;
        if (remainingToDebit > 0) {
          final paymentRow = FinanceTransaction(
            id: _uuid.v4(),
            type: FinanceTransactionType.expense,
            amountCents: remainingToDebit,
            description: 'Pagamento Automático Fatura ${card.name}',
            category: 'Cartão de Crédito',
            counterparty: card.issuer.isNotEmpty ? card.issuer : card.name,
            accountId: effectiveAcc,
            creditCardId: card.id,
            dateIso: entry.key,
            status: FinanceTransactionStatus.paid,
            paymentMethod: 'auto',
            autoExecuteOnDueDate: true,
            isCreditCardPayment: true,
            invoiceYear: dueDt?.year,
            invoiceMonth: dueDt?.month,
            appliedToBalance: true,
            updatedAtIso: nowIso,
          );
          if (schedIdx != null) {
            txs[schedIdx] = paymentRow.copyWith(id: txs[schedIdx].id);
          } else {
            txs.add(paymentRow);
          }
          accounts = _applyBalanceDelta(
            accounts,
            accountId: effectiveAcc,
            deltaCents: -remainingToDebit,
            nowIso: nowIso,
          );
          paidCardCycles++;
        }
      }
    }

    final changes = promotedPending + materializedRecurring + paidCardCycles;
    if (changes == 0) {
      final syncedBills = _syncScheduledCardBills(ledger);
      if (!_scheduledBillsDiffer(ledger, syncedBills)) {
        return AutoSettlementReport(
          promotedPendingCount: 0,
          materializedRecurringCount: 0,
          paidCardCyclesCount: 0,
          ledger: ledger,
        );
      }
      final saved = await saveLedger(syncedBills);
      return AutoSettlementReport(
        promotedPendingCount: 0,
        materializedRecurringCount: 0,
        paidCardCyclesCount: 0,
        ledger: saved,
      );
    }

    txs.sort((a, b) => b.dateIso.compareTo(a.dateIso));
    final synced = _syncScheduledCardBills(
      ledger.copyWith(accounts: accounts, transactions: txs),
    );
    final saved = await saveLedger(synced);
    return AutoSettlementReport(
      promotedPendingCount: promotedPending,
      materializedRecurringCount: materializedRecurring,
      paidCardCyclesCount: paidCardCycles,
      ledger: saved,
    );
  }

  bool _scheduledBillsDiffer(FinanceLedger before, FinanceLedger after) {
    if (before.transactions.length != after.transactions.length ||
        before.deletedItems.length != after.deletedItems.length) {
      return true;
    }
    final beforeById = {
      for (final t in before.transactions)
        if (t.isScheduledCardBill || t.id.startsWith('cc_bill_')) t.id: t,
    };
    final afterById = {
      for (final t in after.transactions)
        if (t.isScheduledCardBill || t.id.startsWith('cc_bill_')) t.id: t,
    };
    if (beforeById.length != afterById.length) return true;
    for (final entry in afterById.entries) {
      final prev = beforeById[entry.key];
      if (prev == null) return true;
      final cur = entry.value;
      if (prev.amountCents != cur.amountCents ||
          prev.dateIso != cur.dateIso ||
          prev.accountId != cur.accountId ||
          prev.autoExecuteOnDueDate != cur.autoExecuteOnDueDate ||
          prev.status != cur.status) {
        return true;
      }
    }
    return false;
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
