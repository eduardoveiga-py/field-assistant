# Impact Assessment — Hourglass SC Visit Attendance Channels (Nativos/Zoom/WhatsApp), Pioneer Study Averages, Credit Isolation & Date-Range Picker

- **Task ID:** `FA-HOURGLASS-SC-ATTENDANCE-CHANNELS-V3`
- **Branch:** `feat/second-brain-ux-and-bugfixes` (base commit `417591e`)
- **Date:** 2026-12-06

## 1. Problem & Desired Outcome
Feedback from Circuit Overseer (SC) PDF & Hub testing revealed 4 specific gaps plus a request for data-science recommendations:
1. **SC Block 4 (Meeting Attendance) + Weekly S-88/Zoom/WhatsApp Recording:**
   - Currently Block 4 shows S-88 averages + a conditional single table row for Nativos/Zoom/WhatsApp without showing Native attendance percentages against registered native publishers (`sc.nativeTotalCount`) or rendering a dedicated second table immediately below with monthly averages of Total/Natives for Zoom and WhatsApp.
   - `showHourglassEditAttendanceDialog` had weekly `S1..S5` inputs only for `Total S-88`, forcing `Nativos`, `Zoom`, and `WhatsApp` into single monthly integers even though they must be recorded per meeting (`S1..S5` midweek/weekend) and count across app metrics/statistics while keeping official S-88 totals unaltered.
   - Bug found in `HourglassAttendanceTab`: lines 707, 709, 720, 722 displayed midweek Zoom/WhatsApp values in weekend labels (`tW`, `nW`).
2. **SC Block 5 (Pioneer Tracking):**
   - Last column (`Estudos`) showed only total studies; owner requested `Total/Média` (e.g. `73/24.3`) with an explicit description without breaking the table layout.
   - Confirm & document transparently that `creditHours` only count toward pioneer quota/pacing (>60h/month shortfall checks), never inside S-1 general congregation totals.
3. **SC Visit Date Range Selection:**
   - While inline month dropdowns existed inside the collapsible `Relatório Visita do Superintendente (SC)` card on `Painel & Campo`, triggering SC PDF from the **AppBar PDF menu** (`6m`/`12m`), **`Ponte JSON` tab**, or custom calendar dates (`DD/MM/YYYY`) lacked a date-range picker dialog, causing users to lose date selection depending on entry point.
4. **Surgical Statistical Engineering Metrics:**
   - Include high-signal derived metrics already computable from Zoom/WhatsApp/S-88/S-21 data (Midweek/Weekend retention `MS÷FS`, estimated non-publisher visitors `FS - Base`, remote reach `(Zoom+WA)÷S-88 %`, Native attendance `%` vs registered natives, and study distribution).
5. **Cidade Address Census & Monthly Progression (`Censo Cidade`):**
   - Preserve existing imported Cidade addresses (`~123`) as prior undated baseline (`cityBaselineUnDatedCount`) without fabricating dates when editing GPS coordinates or tags.
   - Automatically stamp `fa_added_at` and `fa_added_month` (`YYYY-MM`) in `HourglassRepository.upsertTerritoryAddress` / `upsertManyTerritoryAddresses` when inserting new addresses (`id <= 0`) directly inside territory cards (`HourglassGeoJsonMapDialog`, with editable census date picker).
   - Expose monthly progression (`cityNewCount`, `otherNewCount`, `cityCumulativeTotal`) in SC Visit PDF Block 7B, `Painel & Campo` SC card, and `Territórios & S-13` (`Censo Cidade` modal).

## 2. Architecture & Data-Flow Audit
- **Offline-first & JSON Roundtrip Safety:** All channel weekly arrays (`mwZoomTotalW`, `weZoomTotalW`, `mwZoomNativosW`, `weZoomNativosW`, `mwWhatsappTotalW`, `weWhatsappTotalW`, `mwWhatsappNativosW`, `weWhatsappNativosW`, `mwNativosW`, `weNativosW`) are stored inside `HourglassAttendanceRow.raw['fa_channels']` alongside rounded summary integers (`mwZoomTotal`, etc.). Original Hourglass JSON keys remain untouched and 100% lossless.
- **Zero-vs-Empty Semantics:** Unlike S-88 total attendance where `0` or `null` means no meeting, Zoom/WhatsApp/Nativos channels allow explicit `0` (meeting happened, 0 natives connected remotely) distinct from empty `null` (not entered yet). Parsers (`_parseNonNegWeek` vs `_parsePosWeek`) preserve `0` in weekly channel lists while keeping empty cells excluded from averages.
- **Credit Hours Isolation (Verified in `lib/hourglass/hourglass_models.dart`):**
  - `effectiveMonthlyTotals` only sums `r.minutes` (logged field hours), excluding `r.creditHours`.
  - `buildWindowComparison` & `buildServiceYearComparison` strictly read `effectiveMonthlyTotals`.
  - `buildPioneerPacing` (Block 5 & Block 8 alerts) is the sole aggregator summing `logged + credit` against annual quota (`600h`/`1200h`).
- **Date Range Support (`startDate`/`endDate` + `startMonthKey`/`endMonthKey`):**
  - `buildCircuitOverseerSummary` & `generateCircuitOverseerVisitPdfBytes` accept optional `startDate`/`endDate` (`DateTime`) in addition to `startMonthKey`/`endMonthKey`, using exact calendar day boundaries for S-13 territory coverage and month keys (`YYYY-MM`) for S-1/S-88 series.

## 3. Affected Files
- `lib/hourglass/hourglass_models.dart`
- `lib/hourglass/hourglass_repository.dart`
- `lib/hourglass/hourglass_pdf_service.dart`
- `lib/ui/screens/hourglass/hourglass_attendance_tab.dart`
- `lib/ui/screens/hourglass/hourglass_report_attendance_dialogs.dart`
- `lib/ui/screens/hourglass/hourglass_dashboard_tab.dart`
- `lib/ui/screens/hourglass/hourglass_geojson_map_dialog.dart`
- `lib/ui/screens/hourglass/hourglass_territories_tab.dart`
- `lib/ui/screens/hourglass_hub_screen.dart`
- `test/hourglass/hourglass_port_and_hub_test.dart`
- `docs/engineering/impact-assessments/FA-HOURGLASS-SC-ATTENDANCE-CHANNELS-V3.md`

## 4. Test & Verification Plan
- Unit + serialization + backward compatibility: weekly S1..S5 channel parsing (with explicit `0` vs `null`), Zoom/WhatsApp averages, remote % share, `avgStudiesPerMonth` (`73/24.3`), `creditHours` strictly isolated from `congregationHours`/`grandTotalHours`, and custom `startDate`/`endDate` filtering on SC Summary & PDF.
- Widget & layout regression: `HourglassHubScreen` (AppBar PDF date-range menu, Ponte JSON date-range action, `Painel & Campo` SC card `De/Até` & calendar dialog), `HourglassAttendanceTab` (`Resumo S-88`, `Nativos (Ticunas)`, `Zoom`, `WhatsApp` without midweek/weekend swap bug), and `showHourglassEditAttendanceDialog` saving S1..S5 weekly values on Zoom & WhatsApp on mobile (`390x844`) & desktop without overflow.
- CI & Formatting gate: `dart format lib test integration_test`, `.\tool\pre_push.ps1`, `flutter test test/hourglass/ test/official_docs/ test/territory/ --no-pub`, push, and `gh workflow run ci.yml --ref feat/second-brain-ux-and-bugfixes -f build_native_platforms=true`.

## 5. Rollback Plan
Every addition in `HourglassAttendanceChannels` uses optional JSON keys under `fa_channels` and preserves scalar fallback fields; reverting commit rolls back cleanly with zero schema migration impact on Drift SQLite.
