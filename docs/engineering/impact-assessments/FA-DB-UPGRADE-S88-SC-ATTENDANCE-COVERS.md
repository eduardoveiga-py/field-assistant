# Impact Assessment — DB Migration Fix, S-88 Oficial, SC Visit & Executive PDFs, Unified Attendance, Covers & Default Book Icon

Date: 2026-12-07  
Branch: `feat/second-brain-ux-and-bugfixes`

## 1. User Problem & Journey Map

1. **P0 Local Storage Initialization Crash (`Null check operator used on a null value`) on PWA & Windows:**
   - Opening the app against an existing database (pre-v11 on IndexedDB/Web WASM or Windows SQLite) throws `Null check operator used on a null value` in `FatalPersistenceScreen` (`lib/main.dart`).
   - Root cause reproduced in test: `AppDatabase.migration` (`onUpgrade`) ran `TagNormalizationService.normalizeAllStoredTags(this, force: true)` inside `if (from < 10)` **before** `if (from < 11)` added `ticuna_tags.{updated_at, deleted_at, revision}` (`$TicunaTagsTable.map` crashed on `revision!`). Additionally, legacy rows with unexpected `NULL`s across Drift tables could trigger null-check failures in `beforeOpen`.
2. **Official S-88 PDF Export (`S-88-T 12/18`):**
   - Users need an official S-88 (`REGISTRO DA ASSISTÊNCIA ÀS REUNIÕES CONGREGACIONAIS`) PDF displaying Congregation name (`Ticuna`), filtering strictly by **Ano de serviço** (`Setembro`–`Agosto`; e.g., in `2026-12`, the current Service Year is `2027` and previous is `2026`), defaulting to **previous + current Service Year side-by-side**, with two sections (**Reunião do meio de semana** and **Reunião do fim de semana**), and combined Total/Monthly Average formatting showing both Total and Nativos separated by a slash (e.g., `T: 35 / N: 17`).
3. **SC Visit & Executive PDF Upgrades + Cidade Address Census (`123`, Set +4, Out +5):**
   - Remove `Novos outras regiões` column since address census & searches apply only to `Cidade`.
   - Ensure Cidade total is `123` with September new addresses = `4`, October new addresses = `5`, and monthly cumulative (`Acumulado`) values reflecting this progression accurately ending at `123`.
   - Replace `MS` and `FS` abbreviations across reports and metrics with `Quinta` and `Sábado`.
   - Include **Grupos de Saída de Campo** (with **Superintendente** and **Ajudante** prominently highlighted) plus **Não designados / Sem grupo** in the SC Visit PDF, and modernize SC Visit & Executive PDFs for cleaner visual hierarchy and scanability.
4. **Unified Attendance Edit Dialog (`Hourglass > Assistência > Editar Assistência`):**
   - Replace confusing fragmented tabs (`Total S-88`, `Nativos`, `Zoom`, `WhatsApp`) with a clear unified per-meeting entry view (`Quinta` e `Sábado`, weeks `S1..S5`) where the user enters `Total` + `Nativos` per location (**Salão**, **Zoom**, **WhatsApp**), automatically calculating **Total Geral (S-88)** (`Total` and `Nativos`), **Soma Total**, and **Média dividida pelo nº de reuniões já lançadas**.
5. **Uploaded `miniaturas.zip` Covers & High-Resolution Default Book Icon Fallback:**
   - Apply all valid Ticuna covers from `miniaturas.zip` (`hf`, `inv`, `ld`, `lfb`, `lffi`, `ll`, `lmd`, `wfg`, `g18.2`, `g20.2`, `g22.1`, `wp18.3`, `wp19.2`, plus ready catalog `g26.1` / `wp26.1`), ignoring `bi-TCN.png`.
   - Generate a high-resolution PNG default book icon matching `padrão.jpg` and assign it as the active default fallback thumbnail for every publication without a real cover (including `bi-TCN` / `Outros`), while keeping upload/replacement controls accessible in `Miniaturas`.

## 2. Files Planned to Modify / Add

- `lib/database/app_database.dart` — reorder v10/v11 schema creation + add `_repairLegacyNullDefaults()` before `TagNormalizationService` in `onUpgrade` & `beforeOpen`; keep `db.close()` cleanup intact.
- `lib/core/tag_normalization_service.dart` — harden `inspectAllStoredTags`, `normalizeAllStoredTags`, and `collectAllRegisteredTags` against nullable legacy columns via targeted SQL / safe extraction.
- `assets/publications/covers/*` & `pubspec.yaml` — add sharp `default_book_icon.png` and `miniaturas.zip` covers.
- `lib/hourglass/hourglass_publication_covers.dart`, `lib/hourglass/hourglass_publications_seed.dart`, `lib/hourglass/hourglass_repository.dart`, `lib/hourglass/hourglass_s28_pdf_service.dart`, `lib/ui/screens/hourglass/hourglass_publications_tab.dart` — map new covers + crisp default book icon fallback for all uncovered items & `bi-TCN`.
- `lib/hourglass/hourglass_models.dart`, `lib/hourglass/hourglass_demo_seed.dart` (if Cidade seed dates live there) — fix Cidade census (`123`, Set `4`, Out `5`, cumulative history), Service Year helpers (`serviceYearForMonthKey`), and any `MS`/`FS` labels.
- `lib/hourglass/hourglass_s88_pdf_service.dart` (new cohesive PDF generator) + `lib/hourglass/hourglass_pdf_service.dart` + `lib/ui/screens/hourglass/hourglass_attendance_tab.dart` + `lib/ui/screens/hourglass/hourglass_hub_screen.dart` — official S-88 PDF (`S-88-T 12/18`), SC Visit PDF (Groups + Unassigned + Quinta/Sábado + Cidade-only census + modern layout), Executive PDF (modern layout + Quinta/Sábado).
- `lib/ui/screens/hourglass/hourglass_report_attendance_dialogs.dart` — redesigned unified `Editar Assistência` modal with automatic `Total S-88 = Salão + Zoom + WhatsApp` + live totals/averages.
- Tests (`test/repository_database_test.dart`, `test/hourglass/*`).

## 3. Data Safety, Account Isolation & Compatibility

- Offline-first & Web WASM safe (`dart:io` and `sqlite3` remain behind conditional imports).
- Migrations use idempotent DDL + transactional/safe NULL backfills, never deleting user data.
- `ENABLE_E2EE_SYNC` stays `defaultValue: false` in code.
- Rollback plan: pure additive UI/PDF/seed adjustments + safe idempotent SQLite repair.

## 4. Verification Plan

- Format & static analyzer via `.\tool\pre_push.ps1` (`dart format`, `flutter analyze`).
- Migration regression test (`v9` legacy NULLs -> `v11` upgrade) via `flutter test`.
- Unit & widget tests for S-88 Service Year calculations, Cidade census (`123`, Set `4`, Out `5`), unified attendance auto-calculation, SC Visit groups/unassigned PDF, and default book icon fallback.
- Visual PDF inspection via rendered QA PDFs in scratch directory.
- Push to `feat/second-brain-ux-and-bugfixes` and trigger `ci.yml` BETA workflow (`build_native_platforms=true`, `deploy_pages_preview=true`, `publish_beta_ipa=true`).
