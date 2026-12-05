# FAES Impact Assessment — Residual Seeds Fix, Programação Mensal de Campo (6 PDF Styles) & Hourglass Congregation/Territory Hub

**Status:** Approved for implementation (Vertical Slices 1–3)  
**Branch:** `feat/second-brain-ux-and-bugfixes`  
**Owner:** Antigravity / Field Assistant Engineering  

---

## 1. User Journeys & Root Causes Mapped

### 1.1 Returning Residual Seeds (Ticuna words/phrases & Placeholder Images)
- **User symptom:** Even after deleting initial Ticuna words/phrases and placeholder ("holder") pictures (`assets/images/placeholder_solimoes.png`, `placeholder_betania.png`, `placeholder_estudo.png`), they reappear after restart, account switch, or multi-device E2EE sync.
- **Confirmed code root causes:**
  1. `TicunaRepository._doInitTables()` (`lib/ticuna/ticuna_repository.dart`) checked `SELECT COUNT(*) FROM ticuna_words == 0 && ticuna_skip_initial_seed != 'true'`, then called `_seedInitialData()` using random `_uuid.v4()` IDs on every device. None of `deleteWord`, `deletePhrase`, `deleteTag`, `importFromJson(replace: true)`, or `importFromCsv(replace: true)` persisted `ticuna_skip_initial_seed = 'true'`.
  2. `ticuna_skip_initial_seed` was NOT listed in `SyncedKvBridge._exactSyncableKeys`, so Device B never received Device A's opt-out flag and re-seeded fresh random UUIDs before E2EE pull completed.
  3. Deleting a default word/phrase on Device A could still pull an older random-UUID copy generated offline on Device B because no semantic tombstone (`ticuna_deleted_seed_keys_v1`) blocked stale seed resurrection during remote sync.
  4. `PictureBankManager.loadPictures(db)` (`lib/picture_bank/picture_entry_model.dart`) auto-seeded `seed_pic_1..3` pointing to non-existent `assets/images/placeholder_*.png` files whenever `picture_bank_entries_v1` was missing/empty, and `SyncedKvBridge._mergeDomainValue('picture_bank_entries_v1')` merged by `id` union without tombstones (`picture_bank_deleted_ids_v1`), resurrecting deleted placeholder images across devices.

### 1.2 Programação Mensal de Campo in "Cartas & Atas" + 6 PDF Styles + Compact Territory Registry
- **User journey:** Inside `Cartas & Atas` (`OfficialDocumentsScreen`), switch smoothly between formal documents (`Cartas, Pautas & Atas`) and `Programação de Campo`. Create or duplicate a monthly field service schedule from the standardized weekly baseline extracted from `Torü_Puracü_-_Dezẽbruarü_2026_gu.pdf` (Terça–Domingo slots, Betânia/Cidade/Lago Grande/Zoom regions, bilingual Ticuna + PT headers and activities, week banners `Norü wüi yüügu · Semana 1`..`5`), automatically recognize holidays/special events from `BrazilHolidays` + local `Appointments`, edit any field in any row freely, manage a compact Territory Registry linked bidirectionally with Hourglass territories, preview live in-app, and export to **6 distinct PDF styles** (`1 · Padrão Original`, `2 · Editorial Moderno`, `3 · Compacto Mural`, `4 · Cartões por Semana`, `5 · Alto Contraste Campo`, `6 · Clássico Tipográfico`).

### 1.3 Hourglass Congregation, Territories & Statistics Hub (New Tab + Manual JSON Import/Export)
- **User journey:** Open the dedicated **Hourglass** tab in `MainNavigationShell` (`AppFeature.hourglass`, toggleable via `FeatureRegistry`). Import an Hourglass JSON backup via file picker or clipboard JSON with pre-import diff preview (`Mesclar` or `Substituir`), persist partitioned slices offline in Drift (`knowledge_notes` E2EE-synced), inspect rich dashboards with `fl_chart` graphics (`attendance` midweek vs weekend, monthly hours/studies/pioneer credits, service-year 600h pioneer quota pacing, active/irregular/S-21 status, privilege matrix), manage S-13 territory checkouts/returns, view GeoJSON `MultiPolygon` boundaries & address/DNC pins offline via custom vector canvas, auto-feed conductors (`conductFS`) & least-recently-worked territories into `Programação de Campo`, and export back a lossless Hourglass-compatible JSON or S-13 PDF report.

---

## 2. Privacy, Security & Multiplatform Compliance

- **Zero real PII in repo:** None of the personal data, phone numbers, emails, birthdates, coordinates, or private remarks from the user's attached `hourglass-export.json` will ever be placed into `lib/`, `assets/`, or `test/`. All automated tests use synthetic fixtures.
- **E2EE & Size Guard:** Hourglass workspace slices are stored in `knowledge_notes` under reserved `hourglass_*` categories (`hourglass_meta`, `hourglass_people`, `hourglass_stats`, `hourglass_territories`, `hourglass_addresses`), each well below the 1 MB Supabase `encrypted_record_cas` limit, encrypted client-side with AES-256-GCM before leaving the device, and wiped cleanly on account switch via `SyncOwnerGuard`.
- **Web/Windows/iOS compatibility:**
  - Zero unconditional `dart:io` or `sqlite3` imports in Web-reachable code; file import/export reuses `file_picker` + `BinaryFileSaver`.
  - PDF fonts reuse existing bundled SIL OFL TTF fonts (`OfficialDocFonts`) supporting Ticuna nasal stacked diacritics (`ü̃`, `ẽ`, `ã`, etc.) across iOS/Windows/Linux/Web without network calls.
  - Zero silent `catch (_) {}` blocks in sync/import/export UI flows; all validation errors and parse failures surface actionable messages.

---

## 3. Planned File Inventory

### Modified Files
- `lib/sync/synced_kv_bridge.dart` — register `ticuna_skip_initial_seed`, `ticuna_deleted_seed_keys_v1`, `picture_bank_skip_seed`, `picture_bank_deleted_ids_v1`; tombstone-aware merge & pruning.
- `lib/sync/supabase_sync_remote_applier.dart` — block stale unedited Ticuna default seeds whose canonical key is in `ticuna_deleted_seed_keys_v1` during remote pull.
- `lib/ticuna/ticuna_repository.dart` — deterministic seed IDs, skip flag set after initial seed / delete / replace-import, tombstone tracking for deleted seed items, re-add unblocking, and `purgeBuiltInSeedItems()`.
- `lib/picture_bank/picture_entry_model.dart` — eliminate automatic seeding of broken `assets/images/placeholder_*.png` holder entries, track deleted IDs + skip flag, filter stale unedited seed placeholders, add `purgePlaceholderSeedPictures()`.
- `lib/core/feature_registry.dart` — add `AppFeature.hourglass` safely with default enabled state and non-destructive toggle preservation.
- `lib/ui/main_navigation_shell.dart` — wire `AppFeature.hourglass` icon, label, and `HourglassHubScreen`.
- `lib/official_docs/official_doc_manager.dart` — extend `isReservedCategory` to include `official_field_*` and `hourglass_*`.
- `lib/ui/screens/official_documents_screen.dart` — add segmented workspace toggle (`Cartas, Pautas & Atas` | `Programação de Campo`).
- `lib/ui/screens/settings_screen.dart` — expose manual maintenance button `"Remover Itens Residuais (Ticuna & Gravuras Holder)"`.
- `lib/ui/providers.dart` — expose providers for `FieldScheduleManager`, `FieldTerritoryManager`, and `HourglassRepository`.

### New Files
- `lib/hourglass/hourglass_models.dart` — lossless Hourglass schema models, analytics calculators, S-13 health status, pioneer quota pacing, privilege helpers.
- `lib/hourglass/hourglass_port_service.dart` — lossless JSON parser, diff preview calculator, and compatible JSON re-exporter.
- `lib/hourglass/hourglass_repository.dart` — partitioned E2EE-synced Drift persistence + stream watchers + S-13 checkout/return & address DNC mutations.
- `lib/ui/screens/hourglass_hub_screen.dart` (+ modular tab/dialog parts under `lib/ui/screens/hourglass/`) — KPI dashboard, `fl_chart` charts, S-13 territory & GeoJSON offline map canvas, publishers & privileges matrix, and import/export bridge.
- `lib/official_docs/field_schedule_models.dart` — models for monthly schedule, row items, weekly template slots, region styles, compact territories, and 6 PDF styles enum.
- `lib/official_docs/field_schedule_presets.dart` — standardized weekly template extracted verbatim from the attached PDF (`Torü_Puracü`), Ticuna month/week labels, helper defaults.
- `lib/official_docs/field_schedule_manager.dart` — E2EE-synced CRUD, automatic month generator (weekly baseline + `BrazilHolidays` + `Appointments` special events + territory rotation + Hourglass `conductFS` suggestions), compact territory registry + Hourglass bridge.
- `lib/official_docs/field_schedule_pdf_generator.dart` — PDF renderer supporting all **6 distinct visual styles** + `OfficialDocFonts` Ticuna glyphs.
- `lib/ui/screens/official_docs/field_schedule_workspace.dart` (+ dialogs for row editing, weekly template editor, compact territory registry, and PDF style picker).
- Tests covering residual seeds non-resurrection & E2EE sync, Hourglass lossless import/export + stats + S-13, and Field Schedule generation + all 6 PDF styles.

---

## 4. Rollback & Verification Plan
- **Verification:** `dart run` / `dart format --output=none --set-exit-if-changed lib test integration_test`, `.\tool\pre_push.ps1`, targeted module tests + full `flutter test --no-pub --coverage`, PGlite SQL checks (`node test/sql/*.mjs`), and `tool/ci_coverage_check.py`.
- **Rollback:** Zero Drift schema changes and zero Supabase RPC changes mean reverting the commit(s) cleanly rolls back without orphaned migrations; local `knowledge_notes` with `hourglass_*` / `official_field_*` are safely isolated by `isReservedCategory`.
