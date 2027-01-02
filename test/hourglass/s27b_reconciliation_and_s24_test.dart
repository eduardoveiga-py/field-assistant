import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ministerio_pessoal/database/app_database.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_models.dart';
import 'package:ministerio_pessoal/hourglass/congregation_accounts_repository.dart';
import 'package:ministerio_pessoal/hourglass/pdf_text_extractor.dart';
import 'package:ministerio_pessoal/hourglass/s24_receipt_service.dart';
import 'package:ministerio_pessoal/hourglass/s27b_domain_validators.dart';
import 'package:ministerio_pessoal/hourglass/statement_reconciliation_engine.dart';
import 'package:ministerio_pessoal/pdf/statement_cutoff_service.dart';

/// Gera bytes PNG mínimos sintéticos para testes de assinatura no S-24.
Uint8List _syntheticSignaturePng() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
    'S-27b Criterion 1 — Multi-statement composition (2 & 3 statements)',
    () {
      test('picks closing balance regardless of attachment order and flags duplicate/overlap/gap/broken chain', () {
        final s1 = StatementReconciliationEngine.parseStatement(
          docId: 'st-1',
          fileName: 'extrato_parte1.pdf',
          text: '''
Período: 01/11/2026 a 15/11/2026
Saldo anterior: R\$ 1.000,00
05/11/2026 Deposito caixa donativos 500,00 1.500,00
Saldo final: R\$ 1.500,00
''',
          targetMonthKey: '2026-11',
        );
        final s2 = StatementReconciliationEngine.parseStatement(
          docId: 'st-2',
          fileName: 'extrato_parte2.pdf',
          text: '''
Período: 16/11/2026 a 25/11/2026
Saldo anterior: R\$ 1.500,00
20/11/2026 Pagamento energia eletrica -200,00 1.300,00
Saldo final: R\$ 1.300,00
''',
          targetMonthKey: '2026-11',
        );
        final s3 = StatementReconciliationEngine.parseStatement(
          docId: 'st-3',
          fileName: 'extrato_parte3.pdf',
          text: '''
Período: 26/11/2026 a 30/11/2026
Saldo anterior: R\$ 1.300,00
28/11/2026 PIX Associacao Torre de Vigia -400,00 900,00
Saldo final: R\$ 900,00
''',
          targetMonthKey: '2026-11',
        );

        // Permutações diferentes de anexação -> Item 1 é sempre R$ 900,00
        for (final order in [
          [s1, s2, s3],
          [s3, s1, s2],
          [s2, s3, s1],
        ]) {
          final rep = StatementReconciliationEngine.composeMonthlyStatements(
            targetMonthKey: '2026-11',
            statements: order,
          );
          expect(rep.closingStatementId, 'st-3');
          expect(rep.item1Candidate?.amountCents, 90000);
          expect(rep.issues, isEmpty);
        }

        // Duplicado (mesmo hash)
        final dup = StatementReconciliationEngine.parseStatement(
          docId: 'st-dup',
          fileName: 'copia_parte3.pdf',
          sha256: s3.sha256,
          text: 'Saldo final: R\$ 900,00',
          targetMonthKey: '2026-11',
        );
        final dupRep = StatementReconciliationEngine.composeMonthlyStatements(
          targetMonthKey: '2026-11',
          statements: [s1, s2, s3, dup],
        );
        expect(dupRep.hasIssue(StatementSetIssueKind.duplicateHash), isTrue);

        // Sobreposição, lacuna e encadeamento quebrado
        final sOverlap = StatementReconciliationEngine.parseStatement(
          docId: 'st-ov',
          fileName: 'sobreposto.pdf',
          text: '''
Período: 12/11/2026 a 20/11/2026
Saldo anterior: R\$ 999,00
Saldo final: R\$ 800,00
''',
          targetMonthKey: '2026-11',
        );
        final sGap = StatementReconciliationEngine.parseStatement(
          docId: 'st-gap',
          fileName: 'com_lacuna.pdf',
          text: '''
Período: 24/11/2026 a 30/11/2026
Saldo anterior: R\$ 750,00
Saldo final: R\$ 700,00
''',
          targetMonthKey: '2026-11',
        );
        final issueRep = StatementReconciliationEngine.composeMonthlyStatements(
          targetMonthKey: '2026-11',
          statements: [s1, sOverlap, sGap],
        );
        expect(issueRep.hasIssue(StatementSetIssueKind.periodOverlap), isTrue);
        expect(issueRep.hasIssue(StatementSetIssueKind.periodGap), isTrue);
        expect(issueRep.hasIssue(StatementSetIssueKind.brokenChain), isTrue);
      });
    },
  );

  group(
    'S-27b Criterion 2 — Two-month cutoff & intact original extraction',
    () {
      test('suggests cutoff with date/balance, creates complementary adjacent cutoff, and repo preserves textual original', () async {
        const text = '''
Período: 20/11/2026 a 10/12/2026
28/11/2026 Deposito oferta local 300,00 1.250,00
03/12/2026 Pagamento agua -150,00 1.100,00
Saldo atual: R\$ 1.100,00
''';
        final parsed = StatementReconciliationEngine.parseStatement(
          docId: 'st-two',
          fileName: 'extrato_nov_dez.pdf',
          text: text,
          targetMonthKey: '2026-11',
        );
        expect(parsed.crossesMonths, isTrue);

        final suggestions = StatementCutoffService.suggestCutoffsForMonth(
          statement: parsed,
          targetMonthKey: '2026-11',
        );
        expect(suggestions.length, 1);
        final endCut = suggestions.single;
        expect(endCut.dimSide, StatementDimSide.below);
        expect(endCut.cutoffDateBr, '28/11/2026');
        expect(endCut.balanceAtCutoffCents, 125000);
        expect(endCut.linkedMonthKey, '2026-12');

        // Corte complementar para Dez/2026
        final decCut = endCut.buildComplementaryForMonth('2026-12');
        expect(decCut.dimSide, StatementDimSide.above);
        expect(decCut.balanceAtCutoffCents, 125000);
        expect(decCut.cutoffDateBr, '28/11/2026');

        // Aplicar corte ao composeMonthlyStatements faz o item 1 ser o saldo na linha de corte!
        final parsedWithCut = StatementReconciliationEngine.parseStatement(
          docId: 'st-two',
          fileName: 'extrato_nov_dez.pdf',
          text: text,
          targetMonthKey: '2026-11',
          cutoffs: [endCut.toJson()],
        );
        final comp = StatementReconciliationEngine.composeMonthlyStatements(
          targetMonthKey: '2026-11',
          statements: [parsedWithCut],
        );
        expect(comp.usedCutoff, isTrue);
        expect(comp.item1Candidate?.amountCents, 125000);

        // Repositório preserva original textual em loadExtractionBytes mesmo após substituir por PDF rasterizado
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = CongregationAccountsRepository(db: db);
        final originalBytes = Uint8List.fromList(utf8.encode(text));
        final doc = await repo.addDocument(
          slotKey: 'extratos_bancarios',
          scope: AccountFolderScope.currentMonth,
          periodKey: '2026-11',
          fileName: 'extrato_nov_dez.pdf',
          mimeType: 'application/pdf',
          bytes: originalBytes,
        );
        await repo.preserveOriginalBytesIfMissing(doc.id, originalBytes);
        final rasterizedPlaceholder = Uint8List.fromList([
          0x25,
          0x50,
          0x44,
          0x46,
        ]);
        await repo.replaceDocumentBytes(
          docId: doc.id,
          newBytes: rasterizedPlaceholder,
          newFileName: doc.fileName,
          sourceMeta: {
            'statementCutoffs': [endCut.toJson()],
          },
        );
        final extractedSrc = await repo.loadExtractionBytes(doc.id);
        expect(extractedSrc, originalBytes);

        // Multi-page Torre de Vigia detection via \f
        final hits = StatementCutoffService.detectTorreDeVigiaPagesFromText(
          'Pagina 1 movimentacoes normais\fPagina 2 PIX Associacao Torre de Vigia -500,00',
        );
        expect(hits, [1]);
      });
    },
  );

  group('S-27b Criterion 3 — Header current balance vs closing balance', () {
    test('prefers closing balance over header saldo atual and flags ambiguity when only header exists', () {
      final withClosing = StatementReconciliationEngine.parseStatement(
        docId: 'st-h1',
        fileName: 'mp_nov.pdf',
        text: '''
Mercado Pago — Extrato Novembro 2026
Saldo atual: R\$ 2.400,00
05/11/2026 Deposito 1.000,00 1.500,00
29/11/2026 Pagamento luz -200,00 1.300,00
Saldo final: R\$ 1.300,00
''',
        targetMonthKey: '2026-11',
      );
      expect(withClosing.closingBalanceCents, 130000);
      expect(withClosing.hasAmbiguousBalance, isFalse);

      final headerOnly = StatementReconciliationEngine.parseStatement(
        docId: 'st-h2',
        fileName: 'mp_ambiguo.pdf',
        text: '''
Mercado Pago
Saldo atual: R\$ 2.400,00
''',
        targetMonthKey: '2026-11',
      );
      expect(headerOnly.hasAmbiguousBalance, isTrue);
      expect(
        headerOnly.chosenClosingCandidate?.kind,
        BalanceCandidateKind.headerCurrent,
      );
    });
  });

  group('S-27b Criterion 4 — Reconciliation suggestions & provenance', () {
    test('derives suggestions for items 2, 3, 5, 7, and 8 with provenance and unaccepted by default', () {
      final stmt = StatementReconciliationEngine.parseStatement(
        docId: 'st-sug',
        fileName: 'extrato_nov.pdf',
        text: '''
Período: 01/11/2026 a 30/11/2026
10/11/2026 Tarifa manutencao de conta -15,00 985,00
15/11/2026 Rendimento automatico cdi 4,50 989,50
20/11/2026 Donativo eletronico donate.jw.org 120,00 1.109,50
''',
        targetMonthKey: '2026-11',
      );
      final hubRows = StatementReconciliationEngine.parseHubS26Rows('''
25 Deposito cofre semana 4 D 450,00
29 Pagamento internet G 99,90
''');
      final sugs = StatementReconciliationEngine.suggestReconciliationItems(
        targetMonthKey: '2026-11',
        statements: [stmt],
        hubRows: hubRows,
      );
      final items = sugs.map((s) => s.itemNumber).toSet();
      expect(items, containsAll([2, 3, 5, 7, 8]));
      expect(sugs.every((s) => !s.accepted && !s.dismissed), isTrue);
      expect(
        sugs.firstWhere((s) => s.itemNumber == 3).provenance.shortCitation,
        contains('extrato_nov.pdf'),
      );
    });
  });

  group(
    'S-27b Criterion 5 — Stamp lock, zero/negative balance & continuity',
    () {
      test('blocks nonzero diff, accepts zero/negative balance, allows §49 bypass, and checks continuity', () {
        const badRec = CongregationBankReconciliation(
          item1BankEndingBalanceCents: 100000,
        );
        final blocked = S27bDomainValidators.validateConfrontoBeforeStamp(
          monthKey: '2026-11',
          reconciliation: badRec,
          targetResumoContaCents: 95000,
          targetResumoOutraContaCents: null,
        );
        expect(blocked.canStamp, isFalse);
        expect(blocked.diffContaCents, 5000);

        // Zero legítimo
        const zeroRec = CongregationBankReconciliation(
          item1BankEndingBalanceCents: 0,
        );
        final zeroOk = S27bDomainValidators.validateConfrontoBeforeStamp(
          monthKey: '2026-11',
          reconciliation: zeroRec,
          targetResumoContaCents: 0,
          targetResumoOutraContaCents: null,
        );
        expect(zeroOk.canStamp, isTrue);

        // Saldo negativo legítimo
        const negRec = CongregationBankReconciliation(
          item1BankEndingBalanceCents: -2500,
        );
        final negOk = S27bDomainValidators.validateConfrontoBeforeStamp(
          monthKey: '2026-11',
          reconciliation: negRec,
          targetResumoContaCents: -2500,
          targetResumoOutraContaCents: null,
        );
        expect(negOk.canStamp, isTrue);

        // Bypass com ocorrência §49 aberta + aviso de continuidade
        final diff49 = AccountDifferenceRecord(
          id: 'dif-1',
          originMonthKey: '2026-11',
          description: 'Taxa bancária não lançada',
          amountCents: 5000,
          createdAtIso: '2026-12-02T10:00:00Z',
        );
        final bypass = S27bDomainValidators.validateConfrontoBeforeStamp(
          monthKey: '2026-11',
          reconciliation: badRec,
          targetResumoContaCents: 95000,
          targetResumoOutraContaCents: null,
          previousMonthItem9Cents: 80000,
          currentOpeningBalanceCents: 82000,
          linkedOpenDifference: diff49,
        );
        expect(bypass.canStamp, isTrue);
        expect(bypass.continuityOk, isFalse);
        expect(bypass.warnings, isNotEmpty);

        // Dez/2026+ exige Outra Conta
        final decMissingOther =
            S27bDomainValidators.validateConfrontoBeforeStamp(
              monthKey: '2026-12',
              reconciliation: zeroRec,
              targetResumoContaCents: 0,
              targetResumoOutraContaCents: 150000,
            );
        expect(decMissingOther.canStamp, isFalse);
      });
    },
  );

  group('S-27b Criterion 6 — S-24-T 05/21 fidelity & edge cases', () {
    test('generates valid single-page PDFs for donativo, pagamento, §49 adjustment, zerado §12, long names, and embedded PNG signature', () async {
      expect(S24ReceiptType.appSelectableTypes, [
        S24ReceiptType.donativo,
        S24ReceiptType.pagamento,
      ]);

      final sigPng = _syntheticSignaturePng();
      final cases = [
        const S24ReceiptData(
          id: 'r-don',
          monthKey: '2027-01',
          dateBr: '02/01/2027',
          type: S24ReceiptType.donativo,
          worldWorkCents: 25000,
          localCongregationCents: 35000,
          extraLines: [
            (
              description: 'Campanha especial de ajuda humanitaria',
              amountCents: 10000,
            ),
            (description: '', amountCents: 0),
            (description: '', amountCents: 0),
          ],
          filledBy: 'Irmão João da Silva Pereira dos Santos Neto',
          checkedBy: 'Irmão Carlos Alberto Mendes de Oliveira Filho',
        ),
        const S24ReceiptData(
          id: 'r-pag',
          monthKey: '2027-01',
          dateBr: '05/01/2027',
          type: S24ReceiptType.pagamento,
          extraLines: [
            (description: 'Reembolso material de limpeza', amountCents: 8450),
            (description: '', amountCents: 0),
            (description: '', amountCents: 0),
          ],
          filledBy: 'Servo de Contas',
          checkedBy: 'Secretário',
        ),
        const S24ReceiptData(
          id: 'r-49',
          monthKey: '2027-01',
          dateBr: '06/01/2027',
          type: S24ReceiptType.pagamento,
          isSection49Adjustment: true,
          extraLines: [
            (
              description: 'Ajuste § 49 — diferença apurada Nov/2026',
              amountCents: 1500,
            ),
            (description: '', amountCents: 0),
            (description: '', amountCents: 0),
          ],
          filledBy: 'Servo de Contas',
          checkedBy: 'Secretário e Coordenador',
        ),
        const S24ReceiptData(
          id: 'r-zero',
          monthKey: '2027-01',
          dateBr: '08/01/2027',
          type: S24ReceiptType.donativo,
          isZeroReceipt: true,
          filledBy: 'Servo de Contas',
          checkedBy: 'Secretário',
        ),
      ];

      for (final c in cases) {
        final bytes = await S24ReceiptPdfService.generatePdfBytes(
          c,
          filledBySignatureBytes: sigPng,
        );
        expect(bytes.length, greaterThan(1000));
        expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
        final pages = PdfTextExtractor.extractPagesText(bytes);
        expect(pages.length, 1);
        final txt = PdfTextExtractor.extractText(bytes);
        final compact = txt.replaceAll(RegExp(r'\s+'), '').toLowerCase();
        expect(compact, contains('recibo'));
        expect(compact, contains('escolhaotipo:'));
        expect(compact, contains('donativo'));
        expect(compact, contains('pagamento'));
        expect(compact, contains('depósitonocofre'));
        expect(compact, contains('adiantamento'));
        expect(compact, contains('total:'));
        expect(compact, contains('s-24-t05/21'));
        expect(compact, contains('(preenchidopor)'));
        expect(compact, contains('(conferidopor)'));
        if (c.isZeroReceipt) {
          expect(compact, contains('0,00'));
        }
      }
    });
  });

  group('S-27b Criterion 7 & 8 — Official symbols, GP exclusion, §8 limit, and governance workflows', () {
    test('uses official §33.3 symbols, excludes GP from totalDespesasCents, enforces §8 12m rule, and guards HUB ledger fields', () {
      final byCode = {
        for (final s in CongregationAccountsState.s26Symbols) s.code: s.meaning,
      };
      expect(byCode['D']!.toLowerCase(), contains('depósito'));
      expect(byCode['G']!.toLowerCase(), contains('gastos'));
      expect(byCode['GP']!.toLowerCase(), contains('projeto'));

      const ledger = CongregationMonthlyLedger(
        monthKey: '2026-11',
        despesasGeraisCents: 100000,
        assembleiaEventosCents: 20000,
        grandesDespesasPrevistasCents: 500000,
      );
      expect(ledger.totalDespesasCents, 120000); // GP fora do total!

      final ann = CongregationAccountsState.buildMonthlyAnnouncementText(
        monthKey: '2026-11',
        totalReceiptsCents: 200000,
        totalExpensesCents: ledger.totalDespesasCents,
        worldWorkCents: 50000,
        endingBalanceCents: 180000,
      );
      expect(ann, contains('500,00'));
      expect(ann, contains('1.200,00'));

      // §8: menos de 12 meses não é aprovável
      final partial = S27bDomainValidators.computeOfficialSaldoLimiteBase(
        monthsUsed: 6,
        s30TotalExpenses12mCents: 600000,
      );
      expect(partial.isApprovable, isFalse);

      final full = S27bDomainValidators.computeOfficialSaldoLimiteBase(
        monthsUsed: 12,
        s30TotalExpenses12mCents: 1200000,
        worldWorkSurplusDeductedCents: 100000,
        cfsrAboveAgreementDeductedCents: 50000,
        paidLargeExpensesDeductedCents: 50000,
      );
      expect(full.isApprovable, isTrue);
      expect(full.adjustedBase12mCents, 1000000);

      // Extrato nunca sobrescreve O/C/CE/J/D/G/GP do ledger
      final merged = const ExtractedAccountPdfData(
        rawText: 'Saldo final: R\$ 777,00',
        detectedForm: 'Extrato',
        allAmountsCents: [77700],
        donativosObraMundialCents: 999999,
        despesasGeraisCents: 888888,
        saldoFinalCents: 77700,
      ).mergeInto(ledger);
      expect(merged.saldoExtratoBancarioCents, 77700);
      expect(merged.despesasGeraisCents, 100000);
      expect(merged.donativosObraMundialCents, 0);
    });

    test('covers §49 difference, TO-62/Betel check, approval segregation, retention lock, and §55 destruction', () {
      final diff = AccountDifferenceRecord(
        id: 'd1',
        originMonthKey: '2026-11',
        description: 'Falta comprovante',
        amountCents: -1000,
        suspectedFraudOrTheft: true,
        twoInvestigators: const ['Irmão A'],
        createdAtIso: '2026-12-01T10:00:00Z',
      );
      expect(diff.openChecklistWarnings.length, greaterThanOrEqualTo(4));

      const to62 = To62BetelCheckRecord(
        monthKey: '2026-11',
        submittedDateBr: '05/12/2026',
        worldWorkBoxesCents: 20000,
        resolutionCents: 50000,
        surplusAddedToResolutionCents: 10000,
        betelDebitsDeductedFirstCents: 5000,
        reviewedBySecretaryOrPayer: true,
        jwOrgConfirmationArchived: true,
        receiptArchived: true,
        status: BetelMatchStatus.conferred,
      );
      expect(to62.isOnTime, isTrue);
      expect(to62.expectedTotalCents, 75000);
      expect(to62.warnings, isEmpty);

      const exp = ExpenseApprovalMeta(
        approvedBy: 'Irmão Coordenador',
        paidBy: 'Irmão Coordenador',
        dateBr: '10/11/2026',
        amountCents: 80000,
        basis: ExpenseApprovalBasis.coordinatorLimit,
        paymentMethod: ExpensePaymentMethod.cashFromDonations,
      );
      final seg = exp.validateSegregation(
        accountsServantName: 'Irmão Servo',
        approvedPayers: const ['Irmão P1', 'Irmão P2'],
        coordinatorLimitCents: 50000,
      );
      expect(seg.length, greaterThanOrEqualTo(4));

      const stateUnaudited = CongregationAccountsState();
      expect(
        S27bDomainValidators.checkS24DeletionLock(
          monthKey: '2026-11',
          state: stateUnaudited,
        ),
        isNotNull,
      );
      final stateAudited = CongregationAccountsState(
        audits: [
          CongregationQuarterAudit(
            quarterKey: CongregationAccountsState.quarterForMonth('2026-11')
                .key,
            label: 'Set–Nov/2026',
            auditorName: 'Auditor',
            completedAt: DateTime(2026, 12, 10),
          ),
        ],
      );
      expect(
        S27bDomainValidators.checkS24DeletionLock(
          monthKey: '2026-11',
          state: stateAudited,
        ),
        isNull,
      );
      expect(
        S27bDomainValidators.resolveMonthLifecycle(
          monthKey: '2026-11',
          state: stateAudited,
          now: DateTime(2027, 1, 2),
        ),
        ArchiveLifecycleState.audited,
      );
    });
  });
}
