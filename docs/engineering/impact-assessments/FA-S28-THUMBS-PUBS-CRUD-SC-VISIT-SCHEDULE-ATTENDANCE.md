# FAES Impact Assessment — S-28 Full Thumbnails, Publishers CRUD, Circuit Overseer Visit Schedule (3 PDF Models) & Post-June 2026 Attendance Reconciliation

- **Branch:** `feat/second-brain-ux-and-bugfixes` (PR `#90`)
- **Modules:** `lib/hourglass/**`, `lib/sync/hourglass_sync_merger.dart`, `lib/ui/screens/hourglass/**`, `lib/ui/screens/hourglass_hub_screen.dart`

## 1. Intake, Problem Statement & Outcomes
1. **S-28 & Publications Thumbnails:**
   - **Problem:** Built-in publication covers (`assets/publications/covers/*.jpg`) are portrait (`196x252`, `96x126`), but `HourglassS28PdfService` (`18x18` / `16x16`) and `HourglassPublicationsTab` (`28x28`, `44x44`, `56x56`, `68x68`) used `BoxFit.cover`, cropping top and bottom cover titles/artwork.
   - **Outcome:** Render full, uncropped covers (`BoxFit.contain` inside clean square containers with neutral framing) across S-28 PDF, Inventory Review PDF, S-28 preview, Stock list, Thumbnails Manager, Built-in Cover Catalog, and Preview Dialog.
2. **Publishers Full CRUD Section:**
   - **Problem:** Users could view publisher dossiers, change field groups, add `extraTags`, and move publishers out, but had no UI to create a new publisher, edit full personal/contact/address/baptism/privilege data, or permanently delete a publisher.
   - **Outcome:** Dedicated **Publicadores** tab/section in `HourglassHubScreen` (also reachable from `HourglassPublisherDossierDialog`) with search, filters (status, privilege, native, group), full create/edit dialog (name, middle/last name, sex, birth, baptism, status, `appt` Elder/MS, congregation `privileges`, phones, email, address linked to `ws.addresses`, field group, `rpQuota`, native flag, extra tags, comments, emergency contacts), and safe delete / move-out actions.
3. **Circuit Overseer (Viajante) Visit Schedule & 3 PDF Templates:**
   - **Problem:** No structured planner exists for the Circuit Overseer's week (Tuesday meeting + Wednesday–Sunday field service, TPL, Bible studies, return visits, 3 special meetings with themes, weekend talks, lodging, daily lunches, and shepherding visits).
   - **Outcome:** Dedicated **Visita SC** (`Programação Visita`) tab in `HourglassHubScreen` supporting:
     - Multiple saved visits, Tuesday–Sunday chronological schedule (Tuesday meeting always on Tuesday; activities Wednesday–Sunday);
     - General metadata: Congregation info (auto-filled from `ws.congregation`), SC name & wife, **accompanied visit toggle** (other couple accompanying -> doubled study/revisit & shepherding arrangements for brother/sister & accompanying couple), lodging details, daily lunches (Wed–Sun, optional Tue);
     - Discourse & meeting themes: Tuesday Service Talk theme, Weekend Public Talk & Concluding Talk themes, and **3 special meetings with themes** (Pioneers, Ministerial Servants, Elders);
     - Field/TPL slots (Wed–Sun), Study & Return Visit arrangements (modality, study publication, lesson/point selector powered by `LffBookCatalog` 60 lessons + `lffi` 1–3 + `ll` 1–14, assigned front/person, host/instructor), and Shepherding visits (publishers/family visited + accompanying Elder/MS pulled from `ws.publishers`);
     - **3 visual PDF models** (`Executivo Institucional`, `Editorial Moderno`, `Quadro Mural Compacto`) generated offline-first with congregation header and Ticuna/PT diacritic font support (`OfficialDocFonts`).
4. **Attendance Channels & WhatsApp from June 2026:**
   - **Problem:** Audit of `HourglassAttendanceSheetParser` against `Downloads/hourglass-export (1).json` revealed:
     1. Importing `hourglass-export (1).json` sets `attendanceSheetSeeded = true` prematurely because `2025-12..2026-04` already contain `fa_channels`, skipping `2026-05..2026-12` channel seeding;
     2. `2026-10` had hardcoded `hallTotal` values causing `Hall + Zoom + WhatsApp != S-88 Total` on 5 meetings;
     3. `2026-08` midweek S5 (`mw5 = 36`) had no channel calibration;
     4. `reconcileChannelMajorityAndPreJuneWhatsapp` had a branch bug (`if ... hN += rem else hN += rem`) that could add `hallNativos` even when `hallTotal == 0` (observed on `2026-07` WE S2);
     5. Once `fa_attendance_sheet_v3` was stamped, updated reconciliation wouldn't re-run on existing workspaces.
   - **Outcome:** Fix all 5 bugs, bump stamp to `fa_attendance_sheet_v4` (preserved in `HourglassSyncMerger`), guarantee Zoom & WhatsApp ALWAYS have native majority (`natives * 2 > total` when `total > 0`), WhatsApp strictly from `2026-06` (excluding `2026-07`), `Hall + Zoom + WhatsApp == S-88 Total`, and zero alteration to S-88 totals/averages or monthly native totals.

## 2. Architecture, Data Flow & Trust Boundaries
- **Offline-first & E2EE Slices (`knowledge_notes`):**
  - Existing slices: `hourglass-meta-v1`, `hourglass-people-v1`, `hourglass-stats-v1`, `hourglass-territories-v1`, `hourglass-addresses-v1`, `hourglass-publications-v1`, `hourglass-pub-thumbs-v1`.
  - New slice: `hourglass-sc-visits-v1` (`category = 'hourglass_sc_visits'`) for `List<HourglassScVisitSchedule>`, merged deterministically by `id` + `updatedAt` in `HourglassSyncMerger`. Also included in `HourglassPortService` JSON export/import (`faScVisits`).
  - No Drift schema migration required (stored inside existing `knowledge_notes` E2EE slice architecture).
- **Web/Windows/iOS Compatibility:**
  - All new models, PDF services, and UI widgets use pure Dart + `pdf` + `OfficialDocFonts` + Material widgets (zero `dart:io` or `sqlite3` imports in UI/domain).

## 3. Edge Cases & Failure Modes
- Deleting a publisher removes their ID from `fsGroups[*].memberIds`/`overseerId`/`assistantId` and `privileges[*]` atomically in a DB transaction, while S-21/S-13 historical records remain resolvable via `notPublishers` or fallback label if permanently deleted; UI clearly separates reversible "Registrar Mudança" from permanent deletion.
- When `tot` in S-88 is smaller than existing remote non-natives, `reconcileChannelMajorityAndPreJuneWhatsapp` shifts non-natives from Zoom/WhatsApp to Salão (or caps natives safely) while preserving `tot` and `mwAvg`/`weAvg`.
- Empty/null `LffBookCatalog` matches or custom publications fall back gracefully to free-text lesson input.

## 4. Test & Verification Plan
- Unit tests for S-28 PDF generation (`BoxFit.contain` structure & valid PDF bytes).
- Unit tests for `HourglassAttendanceSheetParser` against `hourglass-export (1).json` structure (`2026-01..2026-12` S-88 totals unchanged, `Hall+Zoom+WA == Total`, `zN*2 > zT`, `wN*2 > wT`, pre-June/July WhatsApp absent, `hN <= hT`).
- Unit + repository tests for Publisher CRUD (`savePublisherWithDetails`, `deletePublisherPermanently`, address linking, privilege updates) and SC Visit Schedule CRUD + 3 PDF style generators + `HourglassSyncMerger` slice merge.
- Widget tests on mobile viewport (`390x844`) for `Publicadores` and `Visita SC` tabs without overflow.
- Run `.\tool\pre_push.ps1` (`dart format --output=none --set-exit-if-changed` + `flutter analyze`) and `flutter test` suites.

## 5. Rollback Plan
- All changes are additive or isolated to `lib/hourglass/**`, `lib/sync/hourglass_sync_merger.dart`, and `lib/ui/screens/hourglass/**`. Reverting the commit restores prior behavior without DB schema downgrade.
