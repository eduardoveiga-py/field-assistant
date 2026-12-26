# FAES Impact Assessment — SC Report Audit, Attendance Revision, Dec/2025 Inventory, Flexible JSON Patches & Smart Address Location Matching

- **Branch:** `feat/second-brain-ux-and-bugfixes` (PR `#90`)
- **Modules:** `lib/hourglass/**`, `lib/sync/hourglass_sync_merger.dart`, `lib/ui/screens/hourglass/**`, `lib/ui/screens/hourglass_hub_screen.dart`

## 1. User Journey & Dependencies
1. **SC Visit Report (`Relatório Visita do Superintendente`):**
   - Header reads `RELATÓRIO VISITA DO SUPERINTENDENTE DE CIRCUITO`.
   - Section 2 `Pioneiros Especiais (Média mensal separada)` shows variation in both hours (`% h`) and studies (`% est`).
   - Section 4 `Base (Tot/Nat)` `MÉDIA` row shows real period average monthly roster base (`avgPeriodRosterTotal / nativeTotalCount`) rather than snapshot count (`18 / 6`), and Section 4 `Visitantes/Estudantes est. Sábado` compares weekend attendance average against `avgPeriodRosterTotal`.
   - Section 4 and S-88 share one canonical native-attendance resolver (`Hall + Zoom + WhatsApp` per valid meeting week, strictly ignoring null/empty meeting weeks) so S-88 and SC Report always match.
2. **Meeting Attendance Channel Revision (`HourglassAttendanceSheetParser` & migration `fa_attendance_sheet_v3`):**
   - Preserve all S-88 weekly counts, monthly totals/averages, and S-88 monthly native counts.
   - Enforce WhatsApp only from `2026-06` onwards (prior months = Zoom only).
   - Remove the wrong `activeNativeRoster + 6 = 12` cap that truncated student/visitor natives (`28 -> 12`) and caused `weWhatsapp` natives (`4.5`) to look smaller than non-natives (`8.0`).
   - Enforce `natives > non-natives` across both Zoom and WhatsApp by rebalancing channel positions without altering meeting totals or native totals.
3. **December 2025 Publications Inventory Reconciliation (`HourglassPublicationsSeed` & `fa_dec2025_inventory_v1`):**
   - Anchor `2025-12` closing stock to the official JW Hub December 2025 movement PDF (`lff=54, fg=5, ld=19, lffi=96, lmd=10, jwcd9=0, jwcd10=487, inv=278, outros-folhetos=13768 (T-30..T-37), g18.2=632, g18.3=0, wp19.2=566, wp20.2=4022, wp21.1=54`).
   - Preserve `2026-09` (S-28 Set/26), `2026-10`, and `2026-11` (Inventário Nov/26) unchanged.
4. **Flexible JSON Patch & Rules Import (`HourglassPortService`, `HourglassRulesConfig`):**
   - Preserve 100% compatibility with standard `hourglass-export.json` backups.
   - Add non-destructive support for partial backups, `faPatch` (`publisherPatches`, `attendancePatches`, `publicationInventoryPatch`, `territoryPatches`, `territoryRecordPatches`, `territoryAddressPatches`, `congregationPatch`), and persistent `rules` (`HourglassRulesConfig`).
5. **S-13 Editing Discoverability & Smart New Address Placement:**
   - Make editing (`dirigente`, datas, etiquetas, em aberto/concluído, exclusão) unmistakably accessible via territory cards (`N S-13` history sheet), visible pencil icons in S-13 matrix cells, and action buttons in the `Ação S-13` column.
   - Add a **Cadastrar Novo Endereço** flow in `Territórios & S-13` that resolves GPS or geocoded street coordinates, ranks territory cards by polygon containment + distance (`recommendTerritoriesForLocation`), and lets the user insert in one click into the suggested card or pick another card.

## 2. Invariants & Offline-First / E2EE Guarantees
- All domain logic lives in pure Dart helpers (`hourglass_models.dart`, `hourglass_attendance_sheet_parser.dart`, `hourglass_publications.dart`, `hourglass_port_service.dart`).
- E2EE slices (`knowledge_notes`) preserve all stamps (`fa_attendance_sheet_v3`, `fa_dec2025_inventory_v1`, `rules`) in `HourglassSyncMerger`.
- Sync coverage (`lib/sync/`) remains `>= 90%`; domain coverage `>= 80%`.
