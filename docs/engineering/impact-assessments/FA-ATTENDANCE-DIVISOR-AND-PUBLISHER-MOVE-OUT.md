# Impact Assessment: Attendance Zero-Week Divisor Bug, Safe Partial JSON Merge & Publisher Move-Out Workflow

## 1. Problem and Outcome
1. **Attendance & S-88 Divisor Bug (`2026-08` and sparse months):**
   - In `Editar Assistência`, weeks with `0` total across channels (`Salão=0, Zoom=null/0, WhatsApp=null/0`) were counted as held meetings (`launched = 5` instead of `3` in `2026-08` Quinta -> `82 / 5 = 16,4` instead of `27,3`), and weeks with `weHallNativosW[2] = 0` while `weTotal[2] = null` incremented `natWeeks = 5` while `launched = 4` (`Média (4r): T: 24 / N: 10` instead of `N: 12,5`).
   - In `HourglassS88PdfService._resolveNativos`, non-held weeks (`s88Weeks[i] == null`) still contributed to `weekCount` and `weekSum` if `fa_channels` held stale/seeded values (`62 / 5 = 12,4` instead of dividing by `4` active meetings).
   - `HourglassAttendanceSheetParser.applyDefaultTicunaSheet` only checked `idx >= maxActiveIdx` rather than skipping `existingMw[idx] == null` / `existingWe[idx] == null`, and `importBackupJson` did not stamp `fa_attendance_sheet_v2` when incoming backups brought explicit `fa_channels`.
   - `HourglassPortService.mergeWorkspaces` dropped non-override `fsGroups` when partial JSON omitted `fsGroups`, and dropped `cityCensusSepOctSeeded`.
2. **Moved Publishers Workflow (December 2026 departing pioneers):**
   - Users need a safe UI flow to record when pioneers/publishers move to another congregation (`notPublishers` with `npreason: 'moved'`, `users_id: pub.id`) while preserving **100%** of S-21 reports, S-1 past monthly totals, and S-13 territory history, removing them from active rosters, field groups, and missing-report prompts.

## 2. User Journey & Component Map
- **Attendance:** `HourglassAttendanceTab` -> `showHourglassEditAttendanceDialog` -> `HourglassUnifiedAttendanceMath` (`summarize`, `prefillSalaoFromLegacyS88`, `buildRowFromLocations`) -> `HourglassRepository.upsertAttendanceMonth` -> `HourglassS88PdfService.generateS88PdfBytes`.
- **Backup Merge:** `HourglassHubScreen._previewAndCommitImport` -> `HourglassRepository.importBackupJson` -> `HourglassPortService.mergeWorkspaces` -> `HourglassRepository.saveWorkspace` -> `loadWorkspace`.
- **Publisher Move-Out:** `HourglassReportsTab` -> `HourglassPublisherDossierDialog` -> `HourglassRepository.movePublisherOut` / `reactivateMovedPublisher` -> `_savePeopleSlice` + `_saveMetaSlice` (updates `publishers`, `notPublishers`, `fsGroups` while leaving `reports`, `monthlyTotals`, `territoryRecords` untouched).

## 3. Data-Flow, Edge Cases & Backward Compatibility
- Weeks with total attendance `<= 0` (`t == null || t <= 0`) must never count as held meetings in `summarize` or `_resolveNativos`; `n` for an inactive week (`t == null || t <= 0`) is treated as `null` in averages and PDF resolution unless no `s88Weeks` breakdown exists.
- `prefillSalaoFromLegacyS88` clears legacy zero-only `Salão` remnants on weeks where `s88Weeks[i] == null`.
- `movePublisherOut` checks for active S-13 checkouts and warns in the confirmation dialog, keeps `userId` linked in `HourglassNotPublisher` (`resolvePersonName` already resolves `notPublishers`), and supports reversible reactivation (`reactivateMovedPublisher`).

## 4. Test & Rollback Plan
- Regression tests in `test/hourglass/hourglass_s88_unified_census_covers_test.dart` and `test/hourglass/hourglass_s13_groups_publications_test.dart` covering:
  - Sparse `2026-08` zero-slot suppression in `HourglassUnifiedAttendanceMath.summarize`, `prefillSalaoFromLegacyS88`, `applyDefaultTicunaSheet`, and `HourglassS88PdfService.buildYearTable`.
  - `HourglassPortService.mergeWorkspaces` preserving `fsGroups` and `cityCensusSepOctSeeded` on partial JSON import, and `importBackupJson` stamping `fa_attendance_sheet_v2` when `fa_channels` are imported.
  - `HourglassRepository.movePublisherOut` and `reactivateMovedPublisher` preserving S-21 reports, S-1 history, and S-13 territory records while excluding moved publishers from active lists.
- Rollback: standard `git revert` of the fix commit; no destructive DB schema changes or migrations required.
