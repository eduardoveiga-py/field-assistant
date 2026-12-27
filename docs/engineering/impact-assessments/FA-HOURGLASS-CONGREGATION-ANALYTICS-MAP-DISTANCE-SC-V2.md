# FAES Impact Assessment — Hourglass Map Distance Control, Group 1 & Attendance Fixes, Special Pioneers/Native Classification & Circuit Overseer Visit Report v2

**Task ID:** `FA-HOURGLASS-CONGREGATION-ANALYTICS-MAP-DISTANCE-SC-V2`  
**Branch:** `feat/second-brain-ux-and-bugfixes` (PR #90 active branch)  
**Date:** 2026-12-06  

---

## 1. Root Causes Identified & User Journey Mapping

1. **Map Distance Locked Around ~100m (`HourglassMapProjection`, `HourglassSlippyMapWidget`, `HourglassMapPdfService`):**
   - Root cause: `chooseContinuousFitZoom` fixed `paddingFactor` at `0.85–0.86`, so compact territory blocks always landed near Z16.8 (~`50m–100m` scale bar) with no scale preset control.
   - Design: Add optional `targetDistanceMeters` presets (`Auto`, `50 m`, `100 m`, `150 m`, `200 m`, `400 m`, `800 m`) with `HourglassMapProjection.zoomForScaleDistance(...)` and lower the `Z17` detail tile preference threshold slightly (`>= 14.9`, capped at `<= 56` tiles) so broader map views (e.g. `200 m`) preserve crisp OSM street names.

2. **Group 1 Missing / Empty (`HourglassFsGroup` & `HourglassPublisher` & `HourglassReportsTab`):**
   - Root cause: Strict numeric casting (`as num?`) fails on stringified group/overseer IDs or alternate keys (`groupId`, `fs_groups`, nested `{id}` maps, or group `memberIds` arrays), and `buildGroupHealthSummaries()` / `_buildFieldGroupsView` only iterate `fsGroups` without synthesizing groups referenced by `publishers[].groupId` when `fsGroups` omits Group 1 metadata or uses `id: 0`.
   - Design: Resilient integer/map parsing on `HourglassFsGroup` and `HourglassPublisher`, support `fsGroups`/`fs_groups`/`groups`, bidirectional linking via embedded `members`/`publishers` arrays, and `resolvedFsGroups` synthesizing any referenced `groupId` cleanly sorted by natural ID/name (`Grupo 1` first). Also expose group selector inside `HourglassPublisherDossierDialog`.

3. **Special Pioneers Mixed With Regular Pioneers (`isSpecialPioneer`, `monthlyTotals`, S-1, SC Report):**
   - Root cause: `effectiveMonthlyTotals`, `buildGroupHealthSummaries`, `showHourglassEditReportDialog`, and `HourglassMonthlyTotal` collapsed `Special Pioneer` into `reg` (`Pioneiros Regulares`). Because Branch Special Pioneers do not submit their hours/studies inside Congregation S-1 (`monthlyTotals`), mixing them distorted Regular Pioneer counts, S-1 averages, Pioneer 600h pacing, and active headcount (`18 cong. + 2 PE = 20`).
   - Design: Enforce mutually exclusive `isSpecialPioneer` vs `isRegularPioneer`, add `HourglassMonthlyTierStat spec` to `HourglassMonthlyTotal`, aggregate `Special Pioneer` S-21 reports into `spec` cleanly (and auto-rebalance out of `reg` when locally overridden as Special Pioneer), and display **Subtotal Congregação (S-1)** + **Pioneiros Especiais** + **Total Geral** separately in Section 3 and normalized Section 2 of the SC Report.

4. **Strange Numbers in "Pico Registrado" & "Assistência Base" (`HourglassAttendanceTab` & `HourglassDashboardTab`):**
   - Root cause: Multiple `attendanceGroupId` rows per month caused subgroup counts (Zoom/Sala B/etc.) to collide with main congregation totals; `maxPeak` scanned all-time `sorted` instead of the selected `visible` window without meeting/month provenance; `rosterActiveCount` could double-count or mismatch current `20` active publishers when `monthlyTotals` lacked the latest month or used older `39`-publisher history.
   - Design: Introduce `primaryAttendanceRows` (deduplicating per month with priority `attendanceGroupId == 0`), compute `maxPeak` strictly on `visible` with exact meeting/month caption (`Fim Sem. · AAAA-MM`), and clearly present active congregation + special pioneer base (`18 cong. + 2 PE = 20`) alongside monthly `S-88` ratios.

5. **Attendance Sub-Channel Tabs (Total, Nativos, Zoom, WhatsApp) for Current & Past Months:**
   - Design: Store lossless structured channel breakdown in `HourglassAttendanceRow.raw['fa_channels']` (`mw`/`we` totals for `nativos`, `zoomTotal`, `zoomNativos`, `whatsappTotal`, `whatsappNativos`) without touching Drift schema or mutating core Hourglass `mwAvg`/`weAvg`/`mwTotal`/`weTotal` S-88 totals. Provide 4 dedicated sub-tabs in `HourglassAttendanceTab`, month selection/editing for historical months inside `showHourglassEditAttendanceDialog`, and an explicit S-88 channel breakdown table in the SC Report.

6. **Native (`Ticuna`) Marking & SC Report Precision (Points 1, 2, 3, 8 & Custom Date Range):**
   - Design: Add `isNativeTicuna` marker on `HourglassPublisher` (with toggle in `HourglassPublisherDossierDialog`), update Point 1 label to `"Dirigem estudos bíblicos"`, add `Total de Nativos (Ticunas)` (`Batizados` vs `Não Batizados`) to Point 1, add interactive start/end month pickers (`Mês Inicial`..`Mês Final`) for the SC report, display exact month-span dates in Point 2 headers + distinguish Congregation vs Special Pioneers, keep Point 8 pioneer alerts strictly for Regular Pioneers needing `> 60h/mês`, and include exact count + percentage of unworked active territories during the chosen period.

---

## 2. Privacy, Safety & Multiplatform Constraints

- Zero hardcoded real names (`Eduardo`/`Vanessa` or real publisher/congregation data) in source code or automated tests; synthetic fixtures only.
- Zero Drift schema or Supabase migrations; extensions stored cleanly in lossless `raw` fields of existing E2EE slices.
- Zero unconditional `dart:io` or `sqlite3` imports; Web/iOS/Windows/Android safe.
