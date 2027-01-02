# FAES Impact Assessment — S-27b Hub Reconciliation, Statement Cutoff, S-24 Fidelity & Governance

- **Task ID:** `FA-S27B-HUB-RECONCILIATION-S24`
- **Branch:** `feat/s27b-hub-reconciliation-s24` (stacked on `fix/media-sync-integrity-auth-share` `7f30636`, which includes PR #96 `08eef27`)
- **Normative reference:** S-27b-T Ba 2/26 ("Instruções para as contas da congregação") and S-24-T 05/21 ("RECIBO")
- **Date:** 2027-01-02

## 1. Problem & Desired Outcome

The JW HUB records all official congregation accounting entries. The app must act as a **read-only mirror, attachment-driven reconciler, S-24 receipt generator, validator, and archive manager** — never a competing ledger that silently diverges from the HUB.

## 2. Verified Diagnostic Matrix (Evidence vs. Prompt)

| Diagnostic Item | Code Evidence | Status |
|---|---|---|
| Confronto items 2/3/5/7/8 (and other account 2/3/5/7) have no attachment-driven suggestions | `lib/hourglass/pdf_text_extractor.dart` has no statement transaction parser (`parsedTransactionsCount` set only in `_parseS26:1259`). | **CONFIRMED** |
| Generic statement balance picks **first** label (`saldo disponível/final/atual`) | `pdf_text_extractor.dart:995-1001`, `_findAmountNear:1455-1470` top-down loop. | **CONFIRMED** |
| 2+ statements overwrite instead of composing/sorting/deduplicating | `congregation_accounts_tab.dart:271-307` (`_autoExtractAndMerge`) + `pdf_text_extractor.dart:93-130` (`mergeInto`). | **CONFIRMED** |
| Month detection iterates Jan→Dec and overrides destination folder | `pdf_text_extractor.dart:921,1383-1397`; `congregation_accounts_tab.dart:296`. | **CONFIRMED** |
| Cutoff rasterizes PDF destroying text; lacks date/balance metadata; rubrica & cutoff overwrite each other | `statement_cutoff_service.dart:24-94,224-324`; `detectTorreDeVigiaPagesFromText:211` splits on `\f` though `extractText` joins with `\n`; `congregation_accounts_tab.dart:4371-4373,4807`. | **CONFIRMED** |
| No accounting/Resumo lock before stamping S-26; `confirmed: true` always | `resumoContaTotalCents` / `resumoOutraContaTotalCents` never referenced outside `pdf_text_extractor.dart`; `congregation_accounts_tab.dart:957-989`. | **CONFIRMED** |
| `_parseS26` assigns `item 8` to `saldoOutraConta` unconditionally even in legacy 1-column S-26 | `pdf_text_extractor.dart:1189`. | **CONFIRMED (extra bug)** |
| S-26 symbols swapped (`D`=despesas, `G`=assembleias, `GP`=grandes despesas) | `congregation_accounts_models.dart:1257-1266` conflicts with official §33.3 and `pdf_text_extractor.dart:22,25`. | **CONFIRMED** |
| `grandesDespesasPrevistasCents` summed into `totalDespesasCents` | `congregation_accounts_models.dart:421-422`. | **CONFIRMED** |
| Saldo limite annualizes `< 12m` and ignores §8 deductions / justification metadata | `congregation_accounts_models.dart:1656-1787`. | **CONFIRMED** |
| No §49 difference model/workflow exists | Absent across `lib/hourglass/` and `lib/sync/`. | **CONFIRMED** |
| S-24 types (`Donativo/Pagamento/Depósito no cofre/Adiantamento`), `'Escolha o tipo:'`, and right-aligned `'TOTAL:'` | **Already fixed** on this branch in `lib/hourglass/s24_receipt_service.dart:10-26,271,349` (live PWA test was on older build `v2.4.0+18`). **Still broken:** `dottedLine` centers values (`bottomCenter:223`); `signatureLine` draws names inside signing area (`:306-310`); `pw.Spacer()` (`:420`) stretches gap; UI exposes all 4 checkboxes (`congregation_accounts_tab.dart:2930-2941`); saved signature PNG not wired. | **PARTIALLY REFUTED + REAL GAPS CONFIRMED** |
| Delete doc / S-24 lacks confirmation and retention lock | `congregation_accounts_tab.dart:2758-2788,5059-5067`; `deleteDocument` leaves `pending_doc_download_$docId`. | **CONFIRMED** |

## 3. Architecture & Ownership Boundaries

1. **`lib/hourglass/statement_reconciliation_engine.dart`** (new pure domain):
   - `StatementTransaction`, `ParsedStatement`, `BalanceCandidate`, `StatementSetReport`, `StatementIssue`, `ReconciliationSuggestion`, `ValueOrigin`, `FieldProvenance`.
   - Parses Brazilian bank statements (including Mercado Pago and common banks) and Betel/ATCJ statements into transactions, period range, and ranked balance candidates.
   - Composes 1, 2, 3+ statements regardless of attachment order; flags duplicate SHA-256, overlap, gap, broken chain, cross-month span, and folder-month mismatch.
   - Derives reviewable suggestions for bank items `2, 3, 5, 7, 8` and other-account items `2, 3, 5, 7` by crossing parsed S-26 HUB rows against statement transactions (never auto-applied without acceptance).
2. **`lib/hourglass/s27b_domain_validators.dart`** (new pure domain):
   - `validateConfrontoBeforeStamp` (§38/§39 lock against target PDF Resumo, supporting legitimate zero/negative balance and month-to-month continuity).
   - `validateHubDocumentsConsistency` (§33–37, §40–44 checks; outputs final-adjustment list, never silent edits).
   - `AccountDifferenceRecord` (§49), `To62BetelCheckRecord` (§26–28, §46–48), `ExpenseApprovalMeta` (§4, §20–25, §29, §31), `DonationDepositCheck` (§11–19, Ap. C), `BankAccountReferenceSheet` (§3–5, no credentials), `PlannedLargeExpense` (§10, §43), `ArchiveLifecycleState` & `S24DestructionRecord` (§50–55, Ap. F).
3. **`lib/pdf/statement_cutoff_service.dart`**:
   - Extends `StatementCutoffLine` with `cutoffDateBr`, `balanceAtCutoffCents`, `balanceSource`, `linkedMonthKey`, `originalSha256`.
   - Fixes multi-page Torre de Vigia detection (splits on `\n` or page list instead of `\f` only).
   - Adds `suggestCutoffsForMonth(ParsedStatement, String targetMonthKey)`.
4. **`lib/hourglass/congregation_accounts_models.dart`**:
   - Remaps `s26Symbols` to official §33.3 (`D`=Depósito, `G`=Gastos/despesas, `GP`=Projeto de renovação/manutenção aprovado pelo treinador).
   - Adds `symbolSchemaVersion` (`2`) and explicit migration helper `migrateLegacySymbolsIfNeeded` that preserves old numeric history and flags migrated ledgers with provenance.
   - Keeps `grandesDespesasPrevistasCents` out of `totalDespesasCents` / announcements.
   - Adds `PlannedLargeExpense`, `AccountDifferenceRecord`, `To62BetelCheckRecord`, `ExpenseApprovalMeta`, `DonationDepositCheck`, `BankAccountReferenceSheet`, `S24DestructionRecord`, `FieldProvenance`, and manual-override justification fields (`overrideReason`, `overrideDateBr`, `overrideDocRef`).
   - Disables `< 12m` annualization as approvable value in `SaldoLimiteBand`.
   - Updates `governanceWarnings`, `evaluateQuarterAuditReadiness`, `buildMonthlyAnnouncementText`, and `buildCompletenessReportText`.
5. **`lib/hourglass/congregation_accounts_repository.dart`**:
   - Adds `loadExtractionBytes(docId)` (always prefers intact original bytes over rasterized display PDFs).
   - Enforces retention lock for unaudited-quarter S-24 deletions.
   - Cleans `pending_doc_download_$docId` on `deleteDocument`.
   - Uses `evaluateQuarterAuditReadiness` in `exportAuditZipBytes` and supports reduced privacy-safe completeness report.
6. **`lib/hourglass/s24_receipt_service.dart`**:
   - Aligns values and date `bottomRight` on dotted lines; adds clear signing space above dotted lines (optional embedded PNG signature from `SavedSignaturesStore`, small printed name below caption); replaces `pw.Spacer()` with calibrated fixed spacing; supports explicit zero-value display (§12) and long descriptions/names; restricts `appSelectableTypes` to `[donativo, pagamento]` per S-27b Ap. E §1 while keeping all 4 official checkboxes on the printed form.
7. **`lib/ui/screens/hourglass/congregation_accounts_tab.dart`**:
   - Minimal, cohesive wiring to the domain engines: multi-statement Confronto panel, candidate picker, suggestion accept/reject, provenance badges, stamp lock, non-destructive cutoff/rubrica composition, restricted S-24 creation + saved signature application, deletion confirmations, official S-26 legend, §49/TO-62/§55 dialogs.

## 4. Compatibility & Migration Plan

- **Legacy persisted `CongregationAccountsState` JSON:** `symbolSchemaVersion` absent/1 is migrated read-safely via `migrateLegacySymbolsIfNeeded()` (moves old `D` despesas → `G`, old `G` assembleias → `G` note, old `GP` grandes despesas previstas → `plannedLargeExpenses` list, sets `legacyMigratedWarning` badge until user confirms). **Zero records are ever deleted.**
- **Existing `CongregationBankReconciliation` / `StatementCutoffLine`:** new fields are nullable/optional with safe defaults so existing JSON deserializes cleanly.
- **No Supabase schema migration required** (state remains inside existing E2EE `knowledge_notes` / `knowledge_documents` / `app_kv_store` payloads).

## 5. Security, Privacy & Offline-First Invariants

- Strictly offline-first: all PDF parsing, reconciliation, cutoff rendering, S-24 generation, and validators run locally with zero external API calls.
- Bank reference sheet (§3–5) stores only public administrative data (bank name, agency/account mask, holders, notification recipients) — never passwords, tokens, PINs, or card CVVs.
- Synthetic fixtures only in tests; no real financial PDFs committed.
- Original PDFs are always preserved before applying cutoffs, rubricas, signatures, or Confronto stamps.

## 6. Test Plan (Synthetic Fixtures Only)

1. 2 and 3 statements attached in arbitrary orders → closing balance always chosen; overlap, gap, duplicate SHA-256, broken chain alerts.
2. Two-month statement with cutoff → dim veil + red line, cutoff balance feeds reconciliation, original textual PDF re-extractable, complementary cuts across two months.
3. Header `'saldo atual'` ≠ closing balance → closing balance chosen or ambiguous candidates presented with snippet.
4. Suggestions for items 2/3/5/7/8 crossed against S-26, accept/reject state, provenance on every field.
5. Stamp lock blocks nonzero difference vs target PDF Resumo (CONTA & OUTRA CONTA); zero/negative legitimate balance closes; continuity checked.
6. S-24 PDF tests (donativo w/ 2 fixed + 1 extra, pagamento, ajuste §49, zerado §12, long names, embedded PNG signature) asserting exact labels, alignment, footer `S-24-T   05/21`, 1 page, and restricted UI types.
7. Official `D`/`G`/`GP` symbols + legacy migration, planned large expenses excluded from totals/announcement, §8 limit base without `< 12m` projection, override justification required, provenance/inferred seals.
8. §49 difference lifecycle, TO-62/Betel line-by-line check, approval/payment segregation, archive lifecycle, retention lock, guided §55 S-24 destruction.

## 7. Rollback Plan

Revert the commits on `feat/s27b-hub-reconciliation-s24` (or keep PR isolated from `fix/media-sync-integrity-auth-share` / PR #96). Because JSON additions are optional/additive and original PDFs remain preserved, downgrading loses only new optional metadata without corrupting existing records.
