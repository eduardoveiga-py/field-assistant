# FAES Impact Assessment — Hourglass S-13 Service Year, Locality Ordering, Groups Fix & Management, Publisher Extra Tags & Publications/S-28 Module

- **Task ID:** `FA-HOURGLASS-S13-SY-GROUPS-TAGS-PUBLICATIONS-S28`
- **Branch:** `feat/second-brain-ux-and-bugfixes`
- **Date:** 2026-12-07

## 1. Problem & Desired Outcome

Seven cohesive improvements and one new subsystem were requested in the Hourglass Congregation Hub:
1. **S-13 Service Year Division (Sept–Aug) & Full Cycles Display:**
   - Service years run September 1 (`SY - 1`) through August 31 (`SY`) (e.g., Sept 2026 starts AS 2027; Sept 2027 starts AS 2028).
   - `Últ. Concl.` on a service year's S-13 sheet must show the most recent completion date strictly prior to that service year (e.g., `2026-07-10` in AS 2026 becomes `Últ. Concl.` when AS 2027 starts in Sept 2026).
   - All worked cycles must fit on both the digital S-13 sheet and S-13 PDF (previously truncated to the last 4 cycles).
2. **S-13 Ordering by Locality (`HourglassS13SortField.locality`):**
   - Sorting by locality mixed territories from `Cidade`, `Comunidades`, `Betânia`, and `Lago Grande` because it sorted directly by sub-neighborhood `locality` instead of grouping by the primary region tag first (`Betânia` B01..B23 together, `Cidade` together, `Comunidades` together, `Lago Grande` together) and natural territory number within each tag.
3. **S-13 PDF Cidade Address Count in Quotes:**
   - In `ACOMPANHAMENTO DE FECHAMENTO POR REGIÃO (ÚLTIMOS 180 DIAS)` in the S-13 PDF, the `Cidade` row must display the number of addresses in Cidade inside quotes (e.g. `Cidade ("123" end.)`).
4. **Field Groups Bug Fix & Full Group Management:**
   - Root cause verified in `HourglassWorkspace.membersOfGroup`: publishers with `groupId == null` (even when explicitly set to `"Sem grupo"` from Group 2) were unconditionally captured by Grupo 1 fallback logic, and stale `fsGroups[*].memberIds` could also retain old membership.
   - Fix with explicit `fa_no_group` marker on `clearGroupId`, synchronized `memberIds`, unified `groupOfPublisher` resolution, and complete group CRUD + member move/assign UI (create, edit, delete, batch assign/move members, 1-tap move to group or "Sem grupo").
5. **Publisher Extra Tags (e.g., `Grupo de Construção`):**
   - Allow adding/editing/filtering extra tags on publishers (persisted losslessly in `tags` + `fa_extra_tags`), surfaced in publisher tiles, group summary, dossier, Dashboard SC summary, Executive PDF, and Circuit Overseer Visit PDF.
6. **Non-Religious Icon on `Painel & Campo`:**
   - Replace `Icons.church_outlined` in `lib/ui/screens/hourglass/hourglass_dashboard_tab.dart` line 240 with a non-religious icon (`Icons.domain_rounded`).
7. **New `Publicações` Tab, Seeded 12-Month History (Dec/2025–Nov/2026), Analytics & Exact S-28 PDF:**
   - New tab in `HourglassHubScreen` (`Publicações`) with dynamic categories, catalog items, monthly `Total` + `Recebido` entry, `Sentinela de estudo` and `Apostila` standing order request fields, automatic Nov/2026 + Sept/2026 + Dec/2025–Nov/2026 arrivals seeding for Ticuna (`154484`) with realistic seasonal movement simulation and non-negative recount handling.
   - Stock administrator statistics, charts, reorder guidance, and actionable alerts (excess stock, low turnover, low supply, aging periodicals, recount adjustments).
   - Retroactive & current **S-28 PDF (`MOVIMENTO MENSAL DE PUBLICAÇÕES`)** matching JW Hub's layout, headers, JW HUB orange badge, typography, 3-column table, 6-month rolling average, page footer, NO missing-reports notice, plus optional user-uploaded cover thumbnails shown both in-app and in S-28 PDF, plus **Inventory Review PDF**.

## 2. Current Behavior & Dependency Map

- **Storage & Sync (`HourglassRepository`):** Uses reserved `knowledge_notes` rows (`hourglass_*` categories), already isolated from Knowledge search/notes/review and synced via AES-256-GCM E2EE `sync_queue`. Adding `hourglass-publications-v1` (`hourglass_publications`) and `hourglass-pub-thumbs-v1` (`hourglass_pub_thumbs`) keeps every slice well under the 1 MB envelope limit and requires zero Drift schema migration or Supabase SQL changes.
- **Cross-Feature Dependencies:**
  - `HourglassHubScreen`: currently 5 tabs (`Painel & Campo`, `Assistência`, `Relatórios`, `Territórios & S-13`, `Ponte JSON`) -> expands to 6 tabs inserting `Publicações` at index 4 (`Ponte JSON` moves to 5; indices `0..3` remain unchanged).
  - `HourglassPortService`: preserves `faPublications` losslessly in JSON backup/export without breaking standard Hourglass imports.
  - `HourglassPdfService` & `HourglassMapPdfService`: read `HourglassWorkspace` domain helpers (`buildS13SheetRows`, `buildRegionCoverageSummaries`, `buildCircuitOverseerSummary`, `buildPublisherTagGroups`).
  - `pickLibraryFile` + `NoteCoverConfig.compressImageForCover`: multiplatform image picking & resizing (Web/iOS/Android/Windows) without unconditional `dart:io`.

## 3. Edge Cases & Failure Modes

- **Group 1 Auto-Recovery vs Explicit "Sem grupo":** Existing Hourglass exports omit `group_id` for Group 1 members, while user-unassigned members must stay in "Sem grupo". Distinguishing `raw['fa_no_group'] == true` solves both without regressing legacy imports.
- **Physical Inventory Recounts (> prior + arrivals):** When Nov/2026 physical counts exceed Sept/2026 counts (`wp21.1`, `ll`, `g22.1`, `jwcd9`, `inv`, etc.), treating the upward correction as an explicit recount adjustment (`inventoryAdjustment`) prevents negative monthly movement and keeps the 6-month rolling average realistic and non-negative.
- **S-13 Open Checkouts Spanning Service Year Boundary:** Completed records belong to the service year of their `endDate`; active checkouts (`end == null`) belong to the active/current service year (unless future-dated), while `Últ. Concl.` strictly inspects completions prior to `syStart`.
- **S-13 Multi-Cycle Table Overflow:** Rendering up to 6 cycles per row on A4 landscape and emitting continuation rows for cycles 7+ ensures no cycle is ever dropped or clipped.
- **Web Safety & Memory Limits:** Thumbnails compressed to <= 32 KB each (`targetWidth: 160` PNG/JPEG) in a separate slice (`hourglass_pub_thumbs`) keep sync envelopes small and avoid `dart:io`.

## 4. Test & Verification Plan

- Unit tests:
  - Service year boundaries (`2026-08-31` -> AS 2026, `2026-09-01` -> AS 2027), `Últ. Concl.` carryover (`2026-07-10` into AS 2027), and S-13 sheets with 6+ cycles rendering all cycles in rows and PDF.
  - Locality sorting keeping `Betânia`, `Cidade`, `Comunidades`, `Lago Grande` strictly contiguous in natural order.
  - Group 2 -> "Sem grupo" fix (`fa_no_group`), deleting groups, creating groups, batch-moving members, and dossier/tab consistency.
  - Publisher extra tags (`Grupo de Construção`) persistence, JSON roundtrip, SC summary, and PDF inclusion.
  - Publications seed verification (Nov/2026 exact stock totals, Sept/2026 exact S-28 totals, 12-month arrivals accuracy, non-negative 6m rolling averages, Sentinela de estudo & Apostila requests, stock alerts, thumbnail roundtrip, and S-28 PDF generation excluding missing-reports notice).
- Widget tests:
  - Non-religious icon in `Painel & Campo` (`Icons.church_outlined` absent).
  - Group management dialogs, publisher tag editor, S-13 Service Year selector, and `Publicações` tab (mobile `390x844` and desktop `1280x900` without overflow).
- Pre-push gate:
  - `dart format lib test integration_test`
  - `.\tool\pre_push.ps1`
  - `flutter test --no-pub test/hourglass/ test/official_docs/ test/territory/`

## 5. Rollback Plan

All new persistence uses additive `hourglass_publications` / `hourglass_pub_thumbs` slices and optional `raw` keys (`fa_no_group`, `fa_extra_tags`), with zero Drift schema version changes; reverting the commit restores prior state cleanly without data loss.
