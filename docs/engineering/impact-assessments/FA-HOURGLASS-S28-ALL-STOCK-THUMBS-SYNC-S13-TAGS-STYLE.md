# FAES Impact Assessment — S-28 Full Stock Coverage, Hourglass Thumbnail/Slice Sync Conflict Resolution, S-13 Assignment Tags & SC-Style S-13 PDF

- **Task ID:** `FA-HOURGLASS-S28-ALL-STOCK-THUMBS-SYNC-S13-TAGS-STYLE`
- **Branch:** `feat/second-brain-ux-and-bugfixes`
- **Date:** 2026-12-08

## 1. Problem & Desired Outcome

Four connected user-reported gaps in the Hourglass Hub & Sync engine:

1. **S-28 Missing Items in Stock (`Outros folhetos`, `Bíblia em Ticuna`, `Outras brochuras e livretos`):**
   - **Current state:** `HourglassPublicationsState.buildS28Summary()` (`lib/hourglass/hourglass_publications.dart`) filters `.where((a) => a.item.includeInS28 && !a.item.isOutros)`, and `HourglassPublicationsSeed.createTicunaInitialState()` (`lib/hourglass/hourglass_publications_seed.dart`) sets `includeInS28: false` on `pub_bibles_outros` (`bi-TCN` — Bíblia em Ticuna, Nov=1), `pub_brochures_outros` (Outras brochuras e livretos, Nov=100), and `pub_tracts_outros` (Outros folhetos, Nov=16475). Thus 3 of 28 stocked items are hidden from S-28.
   - **Outcome:** S-28 displays all items in stock (`includeInS28` items, without excluding `isOutros`), including `pub_bibles_outros` (`(bi-TCN) Bíblia em Ticuna (Outros)`), `pub_brochures_outros` (`Outras brochuras e livretos`), and `pub_tracts_outros` (`Outros folhetos`), both for new seeds and existing persisted `hourglass-publications-v1` slices.

2. **Sync Conflict on `knowledge_notes (hourglass-pub-thumbs-v1)` & Full Sync Resilience:**
   - **Current state:** `HourglassRepository` persists 7 deterministic `knowledge_notes` rows (`hourglass-meta-v1`, `hourglass-people-v1`, `hourglass-stats-v1`, `hourglass-territories-v1`, `hourglass-addresses-v1`, `hourglass-publications-v1`, `hourglass-pub-thumbs-v1`). When two devices independently seed/import/update any Hourglass slice (especially `hourglass-pub-thumbs-v1`), `_upsertSlice` emits `INSERT` (or `UPDATE` without `_base`), and `SyncEngine.tryAutoMergeCollision()` lacks a domain JSON merger for `hourglass-*` slices in `knowledge_notes`, resulting in `CONFLITO Nota (knowledge_notes) • INSERT (hourglass-pub-thumbs-v1)`. Additionally, if users upload many custom thumbnails exceeding 750 KB, a single slice could exceed the 1 MB E2EE envelope limit (`RecoveryCrypto.seal`).
   - **Outcome:**
     - Add `HourglassSyncMerger` (`lib/sync/hourglass_sync_merger.dart`) integrated into `SyncEngine.tryAutoMergeCollision` so all `hourglass-*` slices (especially `hourglass-pub-thumbs-v1`, `hourglass-publications-v1`, `hourglass-territories-v1`, `hourglass-addresses-v1`, `hourglass-people-v1`, `hourglass-stats-v1`, `hourglass-meta-v1`) merge deterministically and losslessly on both concurrent `INSERT` and `UPDATE` collisions, AND automatically heal already-stuck `conflict` rows via `reconcileResolvableConflicts()`.
     - Attach `_base` on `_upsertSlice` updates in `HourglassRepository` (and `FieldScheduleManager._upsertNote`).
     - Compress uploaded thumbnails (`<= 24 KB`, fallback `64 px`) and automatically shard `hourglass-pub-thumbs-v1` into overflow chunks (`hourglass-pub-thumbs-p2`, ...) whenever JSON size exceeds `700,000` chars so E2EE never hits the 1 MB envelope ceiling.

3. **Hourglass Territory Assignment Tags (`Campanha`, `Celebração`, `Congresso`, `Visita do Viajante`) on S-13:**
   - **Current state:** `HourglassTerritoryRecord` stores `tags: List<String>`, but strips tag object metadata/colors on `fromJson`/`toJson`, `copyWith` omits `tags`, `_showCheckoutDialog` and `_showEditS13RecordDialog` provide no tag picker, and neither the digital S-13 sheet nor the S-13 PDF renders or filters/summarizes record assignment tags.
   - **Outcome:**
     - Preserve `tagObjects` (including colors and Hourglass object format) losslessly in `HourglassTerritoryRecord` across `tags`, `recordTags`, `labels`, `tag`, and `fa_extra_tags`.
     - Add tag selection/editing (`Campanha`, `Celebração`, `Congresso`, `Visita do Viajante`, workspace tags, custom tags) in `Designar S-13` and `Editar Registro S-13`.
     - Render colored tag pills on Territory Cards, S-13 digital table cells, and S-13 PDF cycle cells.
     - Add campaign/assignment tag filter & progress tracking ("Feitos vs Faltam trabalhar") in `Territórios & S-13` and S-13 PDF.

4. **SC Visit Report Visual Style for S-13 PDF:**
   - **Current state:** `HourglassMapPdfService.generateS13SheetPdfBytes` uses an older minimal navy header and plain table styling, whereas `HourglassPdfService.generateCircuitOverseerVisitPdfBytes` uses modern SC styling (`0xFF0F2744` navy header with pill badge + right-side bordered box, 4 `_modernKpiCard` KPI cards, `_modernSectionHeader` numbered/badged dividers, light alternating rows, top-bordered footer).
   - **Outcome:** Align `generateS13SheetPdfBytes` with the SC report design system while keeping A4 landscape layout, all chronological cycles, region closing table (including `Cidade ("N" end.)`), and adding the assignment/campaign tag summary and colored cycle tag pills.

## 2. User Journey & Component Map

- **Publications & S-28:** `HourglassPublicationsTab` / `HourglassHubScreen` -> `HourglassPublicationsState.buildS28Summary` -> `HourglassS28PdfService.generateS28PdfBytes` -> `HourglassRepository` (`hourglass-publications-v1` & `hourglass-pub-thumbs-v1`).
- **Sync:** `HourglassRepository._upsertSlice` -> `sync_queue` -> `SupabaseSyncService._runSync` (`_reconcileResolvableConflictsInternal` -> `fetchRemoteChanges` -> `SyncedKvBridge.snapshotSyncableKvToSyncedTable` -> `E2eeLocalBackfill` -> `_processQueueE2ee`) -> `SyncEngine.tryAutoMergeCollision` -> `HourglassSyncMerger`.
- **Territories & S-13:** `HourglassTerritoriesTab` (`_buildCardsView`, `_buildS13AndClosingView`, `_showCheckoutDialog`, `_showEditS13RecordDialog`) -> `HourglassWorkspace` (`buildS13SheetRows`, `buildRecordTagCoverageSummaries`) -> `HourglassRepository` (`checkoutTerritory`, `upsertTerritoryRecord`) -> `HourglassMapPdfService.generateS13SheetPdfBytes`.

## 3. Data-Flow, Trust Boundaries & Compatibility

- Zero Drift schema version changes; all persistence remains inside existing E2EE-encrypted `knowledge_notes` rows (`hourglass_*` categories).
- `ENABLE_E2EE_SYNC` remains `defaultValue: false`.
- Existing `pub_bibles_outros`, `pub_brochures_outros`, `pub_tracts_outros` rows stored in user DBs are non-destructively upgraded via an idempotent flag (`fa_s28_include_outros_v1`) without losing user counts or custom thumbnails.
- No `dart:io` or `sqlite3` unconditional imports are introduced in Web-reachable code.

## 4. Test & Verification Plan

- Unit tests:
  - `HourglassPublicationsState.buildS28Summary` includes all 28 stocked items in Nov/2026 and all 30 in Sep/2026 (`pub_bibles_outros`, `pub_brochures_outros`, `pub_tracts_outros`), and S-28 PDF renders cleanly.
  - `HourglassRepository` idempotently upgrades legacy `hourglass-publications-v1` slices missing `fa_s28_include_outros_v1`.
  - `HourglassSyncMerger` + `SupabaseSyncService` end-to-end E2EE collision tests: concurrent `INSERT` of `hourglass-pub-thumbs-v1` (reproducing screenshot conflict) auto-merges both devices' thumbnails without error; already-stuck `conflict` rows heal via `reconcileResolvableConflicts()`; concurrent `INSERT`/`UPDATE` on `hourglass-territories-v1`, `hourglass-publications-v1`, `hourglass-stats-v1`, `hourglass-people-v1` merge losslessly; thumbnail sharding > 700 KB roundtrips cleanly.
  - `HourglassTerritoryRecord` parses `Campanha` tags (both object and string formats), preserves them on `copyWith` & `toJson`, `buildS13SheetRows` filters pending/done territories by record tag, and `generateS13SheetPdfBytes` generates valid SC-styled PDF with tag badges and campaign summary.
- Widget tests:
  - `HourglassTerritoriesTab` S-13 cells render `Campanha` tag badge, checkout/edit dialogs allow selecting/adding assignment tags, and campaign filter shows worked vs pending territories without overflow on mobile (`390x844`) and desktop (`1280x900`).
- Pre-push gate:
  - `dart format lib test integration_test`
  - `.\tool\pre_push.ps1`
  - `flutter test --no-pub test/hourglass/ test/sync/`

## 5. Rollback Plan

All changes are localized to Hourglass models/PDFs/UI, `HourglassRepository`, and `HourglassSyncMerger` without database migrations or destructive rewrites; reverting the commit restores prior behavior safely.
