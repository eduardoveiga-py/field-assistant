# FAES Impact Assessment — Hourglass Field Intelligence, Real Map GeoJSON/Editor/PDF & Folha S-13 Tracking

**Task ID:** `FA-HOURGLASS-FIELD-MAPS-S13-UPGRADE`  
**Branch:** `feat/second-brain-ux-and-bugfixes`  
**Status:** Design approved for incremental implementation  

---

## 1. Problem Statement & User Journey

The first iteration of the Hourglass module delivered JSON lossless import/export, a basic dashboard, an S-13 card list, and a GeoJSON polygon dialog, but real usage revealed four major gaps:

1. **Irrelevant Privilege / Meeting-Part UI & Shallow Field/Attendance Insights:**
   - The People tab exposed an Hourglass privilege matrix (`mm_chairman`, `wt_conductor`, `cbs_reader`, `attendant`, `mics`, etc.) and publisher dossier privilege chips, which the user does not want displayed.
   - Meanwhile, rich field service data (`monthlyTotals`, 418 `reports`, 40 months of `attendance` including weekly `mw1..mw5` and `we1..we5`, and `fsGroups`) had only a single chart and no interactive attendance/report tracking, comparison, or weekly capture.
2. **GeoJSON Map Missing Base Map + Lacking Editor & PDF Export:**
   - `HourglassGeoJsonMapDialog` painted GeoJSON polygons and dots over a solid `#0F172A` background instead of real cartographic tiles (`TileCacheService` / OSM / Satellite / Topo / Dark / `.mbtiles` offline), and ignored GeoJSON `annotations` (`Point` markers like `"01"`, `"02"`).
   - Users could not create or adjust polygons interactively on the map, reposition/edit/delete addresses cleanly, or export a visual **Territory Map PDF** displaying background map tiles (when cached/online), boundaries, numbered pins, DNC flags, and address tables.
3. **Folha S-13 Closing & Hourglass Territory Tag Filters Missing:**
   - Hourglass stores territory group tags as JSON objects (`{"id": 20547, "name": "Cidade "}`, `"Betânia"`, `"Lago Grande"`, `"Comunidades"`). `HourglassTerritory.fromJson` previously called `.toString()` on each tag object, producing raw map strings instead of normalized tag names and corrupting edited exports.
   - No authentic **Folha S-13 matrix sheet**, no region closing coverage tracker (% completed in cycle / service year, missing territories, average turnaround days), no multi-territory overview map by tag, and no S-13 PDF sheet existed.

---

## 2. Privacy, Offline-First & Multiplatform Constraints

- **Zero Real PII in Repo:** No personal data, phone numbers, coordinates, or congregation exports from user attachments are committed in source or tests. Synthetic fixtures only.
- **Tiles & Offline Policy (`FAES §5.5`):** Reuses the existing `TileCacheService` (`CachedTileWidget`, `.mbtiles` offline backend, disk/memory cache, 2-connection rate limit, `User-Agent`, `FLUTTER_TEST` network guard, and attribution labels). Zero bulk downloading against OSM tile policies.
- **Lossless Round-Trip Preservation:** Even though `privileges` and `userPrivileges` are hidden from UI matrices (keeping only optional `conductFS` assistance for `Programação de Campo` schedules), they remain preserved intact inside `HourglassWorkspace` and `HourglassPortService.exportToJson()`.
- **Web / Windows / iOS / iPadOS Safety:** No unconditional `dart:io` or `sqlite3` imports; pure Flutter canvas/stack slippy tiles + vector overlay works consistently across desktop dialogs, tablets, phones, and Web PWA. PDF rendering uses bundled SIL OFL TTF fonts (`OfficialDocFonts`).

---

## 3. Architecture & File Plan

### Domain, Port & PDF (`lib/hourglass/`)
- `lib/hourglass/hourglass_models.dart`:
  - `HourglassTerritoryTag` & `HourglassMapAnnotation` models with lossless `raw` preservation + normalized names (`Cidade`, `Lago Grande`, `Betânia`, `Comunidades`).
  - GeoJSON `Polygon` / `MultiPolygon` / `Point` annotation encoders, auto-closing rings, bounding box computation (polygons + annotations + addresses), and centroid fallback to annotations/addresses.
  - Weekly `attendance` fields (`mw1..mw5`, `we1..we5`) with auto-recomputed counts, totals, and averages.
  - `HourglassWorkspace` analytics: region closing summaries (`buildRegionCoverageSummaries`), classical S-13 matrix rows (`buildS13SheetRows`), service-year comparison (`buildServiceYearComparison`), actionable field alerts (`buildFieldPastoralAlerts`), and `resolvePersonName(0) -> 'Congregação / Geral'`.
- `lib/hourglass/hourglass_repository.dart`:
  - Mutations for `upsertAttendanceMonth`, `upsertReport`, `upsertTerritoryRecord`, `deleteTerritoryRecord`, `updateTerritoryGeoData`, and `deleteTerritoryAddress`, keeping E2EE-encrypted `hourglass_*` slices intact.
- `lib/hourglass/hourglass_map_projection.dart`:
  - Shared Web Mercator projection helpers (`lon2pixelX`, `lat2pixelY`, `pixelX2lon`, `pixelY2lat`, `computeFitViewport`) reused identically by both UI map canvas and PDF renderer.
- `lib/hourglass/hourglass_map_pdf_service.dart` & `lib/hourglass/hourglass_pdf_service.dart`:
  - **Territory Map PDF** (single territory or filtered deck): fetches cached/online map tiles (`PNG`/`JPEG` validated) or offline coordinate grid, renders vector polygons, numbered address pins, DNC badges, annotations, north arrow, scale bar, attribution, and complete address/S-13 table.
  - **Folha S-13 Oficial PDF**: landscape S-13-T registration ledger with region closing summary, honoring active filters.

### UI & Interactive Maps (`lib/ui/screens/hourglass/` & `lib/ui/screens/hourglass_hub_screen.dart`)
- `lib/ui/screens/hourglass/hourglass_slippy_map_widget.dart`: real slippy tile canvas (`OSM`, `Satélite`, `Relevo`, `Escuro`, `.mbtiles`), metric scale bar, attribution badge, single & multi-territory rendering, polygon vertex editor (tap to append, drag/tap to move/remove), and tap-to-pin address/annotation creation.
- `lib/ui/screens/hourglass/hourglass_geojson_map_dialog.dart`: full interactive map + polygon editor + address/DNC/annotation manager + 1-click Territory Map PDF + external map navigation.
- `lib/ui/screens/hourglass/hourglass_dashboard_tab.dart`: KPIs, service-year comparison, hours/studies trends, modality participation chart (`Pub`/`Aux`/`Reg`), pioneer 600h pacing with remaining monthly average needed, and actionable field alerts.
- `lib/ui/screens/hourglass/hourglass_attendance_tab.dart`: weekly `1ª..5ª Semana` attendance chart, monthly midweek/weekend trends, attendance-to-publisher ratio, and weekly attendance editor.
- `lib/ui/screens/hourglass/hourglass_reports_tab.dart`: S-1 monthly totals ledger, individual S-21 monthly drilldown, missing/0h/no-study filter, manual S-21 report editor, and field groups view (no privileges matrix).
- `lib/ui/screens/hourglass/hourglass_territories_tab.dart`: dynamic region filters (`Cidade`, `Lago Grande`, `Betânia`, `Comunidades`), S-13 status/coverage filters, 3 sub-views (`Cartões`, `Folha S-13 & Fechamento`, `Mapa Geral`), and batch PDF export.
- `lib/ui/screens/hourglass/hourglass_publisher_dossier_dialog.dart`: field-focused S-21 profile (contacts, emergency, group, S-21 chart & quick report edit, S-13 territory history; removes meeting-part privilege clutter).
- `lib/ui/screens/hourglass_hub_screen.dart`: streamlined 5-tab hub + PDF/JSON actions.

---

## 4. Verification & Rollback Plan

- **Verification:** `dart format --output=none --set-exit-if-changed lib test integration_test`, `.\tool\pre_push.ps1`, `flutter test --no-pub test/hourglass/ test/official_docs/ test/widget_test.dart`, and full test suite + coverage script before final gate evaluation.
- **Rollback:** Zero Drift schema changes and zero Supabase migrations; git revert restores prior state safely while preserving synced slices.
