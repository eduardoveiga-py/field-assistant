# Impact Assessment & Design: FA-MULTI-UX-HOURGLASS-MAPS-DOCS-SUITE

**Date:** 2026-12-23  
**Branch:** `feat/second-brain-ux-and-bugfixes`  
**Status:** In Progress

## 1. Problem & Desired Outcome

The user requested 11 concrete improvements across Field Assistant:
1. Search & filter bars hide smoothly while scrolling down, reappear when scrolling up, and include a manual hide/show toggle button.
2. Web on iPhone (iOS Safari / PWA) reliably saves notes (currently fails/loses notes most of the time).
3. iPad (IPA) native text selection menu no longer overlaps the highlight color bar and copy button.
4. Official Letters & Minutes (Cartas e Atas) templates render without overlapping/overwritten text, leaked markup, or weird/inconsistent colors.
5. Hourglass export button + change checklist to keep Hourglass updated from Field Assistant (meeting attendance **totals only**, excluding native/Zoom/WhatsApp; tracking new/updated cards, new/updated addresses, and S-13 check-outs/check-ins).
6. Finance: include Cash on Hand ("Dinheiro em mãos").
7. City territory cards currently being worked: check off worked vs remaining addresses to avoid losing track.
8. Overview map ("Mapa Geral"): full-screen option, smooth pinch-to-zoom, and direct creation of addresses, cards, references, and polygons.
9. Click territories on overview map to enter map, inspect coverage info, edit cards/polygons/addresses/references.
10. Email attachments: actions to save to documents, convert to task/action, save as note, send to research, and download/share.
11. App-wide screen readability optimization (typography, line-height, dark/sun-mode contrast, iPad/Web reading width).

## 2. Reconnaissance Evidence & Root Causes

- **Web iPhone notes loss**: `_showNoteFormSheet` silently returns when title is empty (`knowledge_base_screen.dart:2811`), only catches `ArgumentError` (`:2884`), has no saving lock, no draft persistence, and uses `showModalBottomSheet` with default `isDismissible: true` / `enableDrag: true` (`adaptive_ministry_sheet.dart:20-21`) so keyboard-dismiss taps discard the note. Auto-save editors (`official_documents_screen.dart`, `field_schedule_workspace.dart`, `translation_workbench_tab.dart`) cancel debounce timers on `dispose()` without flushing, and Web lacks `pagehide`/`visibilitychange(hidden)` flush hooks.
- **iPad selection menu overlap**: `JwHighlightFloatingController` draws a `304x46` pill at `topMost - 64` in the root Overlay while `AdaptiveTextSelectionToolbar.buttonItems` independently renders at the same anchor above the selection across 4 editors/readers (`knowledge_item_reader_dialog.dart`, `bible_verse_popup_dialog.dart`, `markdown_preview_text.dart`, `second_brain_rich_editor.dart`/`rich_markdown_toolbar.dart`).
- **Cartas e Atas**: Unconstrained `pw.Row` / `Row` headers and metadata rows collide horizontally; `stationeryWatermark` uses fixed `height: 112`; cursive signatures clip in `32–36px` boxes; `OfficialMarkupParser` fails to parse `<p ...>` tags and `***bold italic***`; `contemporaryPanel`, `diplomaticGold`, `executiveMinimal`, `original`, and `stationeryWatermark` use conflicting hardcoded colors across Preview, PDF, and DOCX.
- **Hourglass export**: No real `.json`/`.zip` Hourglass file exists in the repository (excluded for PII safety; synthetic reference schema is in `test/hourglass/hourglass_port_and_hub_test.dart`). Existing `exportToJson` dumps FA-only extensions (`faPublications`, `faScVisits`, `rules`, `fa_channels`, `fa_meeting_log`, `fa_added_*`, `meetingPoint*`) with no delta/summary checklist since last sync.
- **Finance Cash on Hand**: `FinanceAccountType.wallet` already exists (`finance_models.dart:125`) and is already persisted, synced (E2EE KV), merged (CRDT), included in KPIs, transfers, cashflow, and PDF — it only lacks wallet-tailored UX, distinct icon/KPI, quick create/withdrawal shortcuts, and `cash` paymentMethod.
- **City territory worked addresses**: `HourglassWorkspace.isCityTerritory(t)` identifies city cards; active checkouts use `HourglassTerritoryRecord.isActiveCheckout`. `HourglassTerritoryAddress` has `lastWorked`/`lastWorkedBy`/`status`, but zero UI exists to check off worked vs remaining addresses during an active S-13 cycle.
- **Overview map**: `HourglassSlippyMapWidget` sits below 4 stacked filter/toolbar rows in a `Column` inside `TabBarView`; its pinch logic checks cumulative `details.scale >= 1.18 / <= 0.84` on a 160ms cooldown instead of continuous focal-point zoom; `ValueKey` resets center/zoom on layer count change; `onAnnotationTap` is unwired; no fullscreen or direct creation/coverage sheet exists.
- **Email attachments**: Only Open and Save-to-Documents exist per attachment; `_convertEmailToTask` drops `attachments` and `originInboxId`; no sheet exists for Task/Note/Research/Download actions.
- **Readability**: `AppTheme` omits global `fontSize`, `height`, and `letterSpacing` on `TextTheme`; `sunModeTheme` omits `surfaceContainer`/`onSurfaceVariant`; dark surfaces use light-mode `AppTheme.textMuted` (`#64748B`) or hardcoded `Colors.grey`; wide iPad/Web views lack `maxWidth` reading frames.

## 3. Data Flow, Compatibility & Safety

- **Zero breaking Drift schema migrations**:
  - Hourglass sync baseline stored in `hourglass-meta-v1` `raw['fa_hg_sync_baseline']`.
  - City worked cycle tracking stored in `HourglassTerritoryAddress.raw['fa_worked_record_id']` & `raw['fa_worked_at']` plus standard `lastWorked`.
  - Finance Cash on Hand uses existing `FinanceAccountType.wallet` in `finance_ledger_v1`.
  - Note drafts stored in `appKvStore` (`note_draft_*`), cleared only after committed DB save.
- **Multiplatform / Web safety**:
  - Conditional import `lib/core/web_page_flush.dart` (`_stub.dart` / `_web.dart`) for `pagehide` / `visibilitychange`.
  - Zero `dart:io` or `sqlite3` imports in Web-reachable code.
  - `ENABLE_E2EE_SYNC` remains `defaultValue: false`.
- **Offline-first & Account isolation**: All drafts, worked flags, cash wallet, Hourglass exports/baselines, and attachment conversions operate locally offline first and flow through existing sync queues / KV bridges.

## 4. Test & Verification Plan

- Unit tests:
  - `test/hourglass/hourglass_export_service_test.dart` (clean export strips FA extensions & native/Zoom/WhatsApp, keeps attendance totals only, detects new/updated cards, addresses, check-outs, check-ins).
  - `test/official_docs/official_docs_test.dart` (markup `<p>` & `***`, long header/metadata PDF layout, color consistency).
  - `test/finance/finance_cash_on_hand_test.dart` (wallet totals, transfer/withdrawal, bank vs cash breakdown).
  - `test/hourglass/city_worked_addresses_test.dart` (cycle check/uncheck, city filter, S-13 reset preserves `lastWorked`).
- Widget tests:
  - `test/ui/widgets/collapsible_filter_header_test.dart` (scroll-down hides, scroll-up shows, toggle button hides/shows, active-filter dot).
  - `test/ui/widgets/jw_highlight_unified_menu_test.dart` (single unified toolbar with no overlap, copy + color swatches work).
  - `test/ui/screens/hourglass_overview_fullscreen_test.dart` (fullscreen opens, zoom/create buttons, territory coverage sheet).
  - `test/ui/screens/inbox_attachment_actions_test.dart` (attachment action sheet options).
- Existing regression suites: `flutter test` on all modified modules + `.\tool\pre_push.ps1` (`dart format` + `flutter analyze`).

## 5. Rollback / Recovery

All changes are additive and backward-compatible on branch `feat/second-brain-ux-and-bugfixes`. Rollback is a clean `git revert` of commits without database migration reversal.
