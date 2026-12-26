# FAES Impact Assessment — Hourglass JSON Sanitization, High-Detail Street Maps, Territory/Address Tags, Reverse Geocoding Stepper, S-13 Ordering & Per-Publisher Analytics + Circuit Overseer Report

**Task ID:** `FA-HOURGLASS-MAPS-TAGS-ANALYTICS-SC-UPGRADE`  
**Branch:** `feat/second-brain-ux-and-bugfixes` (PR #90 active branch)  
**Date:** 2026-12-06  
**Status:** Design ready for incremental implementation  

---

## 1. Problem Statement & User Journey

Real-world iPad/PDF testing of the Hourglass integration surfaced six concrete product defects and high-value workflow gaps:

1. **Raw Dart Map / JSON Leaks Across Hourglass & Maps UI/PDFs:**
   - Symptom: `{id: 20547, name: Cidade , category: terr, color: danger, allow_multi: true, global: false}` appeared in region filter chips, `Fechamento de Territórios`, `Folha S-13 Digital`, `HourglassGeoJsonMapDialog` header, and `HourglassMapPdfService` PDF header.
   - Confirmed root cause:
     - Earlier imports serialized Hourglass tag maps via `.toString()` into local Drift `knowledge_notes` (`hourglass-territories-v1`). `HourglassTerritoryTag.fromDynamic` (`lib/hourglass/hourglass_models.dart`) only checked `item is Map`, passing stringified Dart map literals through verbatim.
     - Additionally, `HourglassPublisher.fromJson`, `HourglassTerritoryRecord.fromJson`, and `HourglassTerritoryAddress.fromJson` still decode `tags` via `.map((e) => e.toString())`, risking the same leak whenever Hourglass exports object tags on addresses/publishers/records.
   - Desired outcome: Reconstruct clean `HourglassTerritoryTag` objects automatically from both live Maps, valid JSON strings, and legacy Dart `.toString()` map literals (`{id: ..., name: ...}`) on read/load/render/export, eliminating all raw JSON leaks without requiring re-import.

2. **Territory Maps Too Distant & Missing Street Names (PDF & App):**
   - Symptom: In PDF (`PLA-01` at `Z16`), the map looked zoomed out with coarse brown roads, no street labels, and pin `#4` hidden under pin `#5`. In contrast, the in-app map at `Z17` (`IND-01`) displayed crisp OSM street names (`Rua Nossa Senhora da Saúde`, `Rua 7 de Setembro`) and building footprints.
   - Confirmed root cause:
     - `HourglassMapProjection.chooseFitZoom` returned integer zoom levels (`16`) with `paddingFactor: 0.78`, dropping a full zoom level (50% scale) whenever `Z17` slightly exceeded 78%.
     - At `Z <= 16`, `TileCacheService.getTileBytes` serves `br_am_solimoes.mbtiles` (`maxZoom: 16`) first if installed, and OSM Carto suppresses minor residential street labels below `Z17`.
     - Address pin numbering looped over `geoAddrs` (`0..k-1`) instead of preserving row numbers from the full `addrs` list, and overlapping coordinates hid pins underneath each other.
   - Desired outcome:
     - Continuous fractional best-fit zoom (`chooseContinuousFitZoom`) prioritizing polygons + all active address markers/annotations at ~85% frame fill.
     - High-detail street tile forcing (`tileZoom >= 17` at urban/neighborhood scale, up to `Z18`), scaled proportionally to the fractional viewport zoom with automatic offline cropped parent-tile fallback (`ClipRect` + `Positioned`) when offline.
     - Optional crisp vector minimap locator + QR code (`pw.BarcodeWidget`, Apache 2.0 `pdf` package) on territory map PDFs for instant external navigation, plus deterministic pin overlap offset and matching 1-based address row numbers.

3. **Territory & Address Tag Management + Include/Exclude Filtering:**
   - User need: Manage Hourglass territory tags (create, rename, recolor, delete) and assign tags inside both **Territory Cards** and **Individual Addresses** (e.g., `Comércio`, `Casa fechada`, `Ticuna`, `Surdo`, `Cachorro`), plus filter S-13 cards by **including** or **excluding** tags (e.g. "Nunca Trabalhado" excluding `"Comunidades"`).
   - Storage & round-trip: Preserves Hourglass tag object format on `HourglassTerritory` and clean lossless tag preservation on `HourglassTerritoryAddress`.

4. **Individual & Batch Reverse Geocoding Inside Address Editing:**
   - User need: Most imported addresses only contain `latitude`/`longitude` (`"Ponto do mapa"` or codes `E001`/`D001`). Inside `HourglassGeoJsonMapDialog`, open addresses one by one with `Anterior`/`Próximo`/`Salvar e Próximo`, automatically reverse-geocoding street/neighborhood/city from coordinates using `OfflineGeocodingService.reverseGeocode` (30-day Drift cache + 1 req/s Nominatim rate limit + transparent OSM disclosure), plus non-destructive 1-tap street autofill (never overwriting codes like `E001` silently) and a cancellable batch reverse-geocode action.

5. **S-13 Default Priority Order & Multi-Field Asc/Desc Sort:**
   - Default order: **"Próximo a trabalhar"** — available (non-disabled, non-assigned) territories first, prioritizing never-worked (`daysSinceLastWorked == null`) and oldest `lastWorkedDate`, tie-broken by fewer `totalCheckoutsCount` and natural alphanumeric code sort (`B01, B02, ..., B10`).
   - Full asc/desc sort selector in `Territórios & S-13` (synced across `Cartões`, `Folha S-13`, and `PDF S-13`) by: Prioridade S-13, Código/Nome, Localidade, Última Data, Responsável, Qtd. de Ciclos, Endereços/DNC.

6. **Per-Publisher Normalized Statistics, Collapsible Dashboard Sections, & Circuit Overseer (SC) Visit Report:**
   - Problem: Congregation headcount decreased from 39 last year to 20 (with 2 leaving). Comparing raw total hours, studies, and attendance made healthy/growing per-publisher engagement look like a ~45–50% collapse.
   - Solution:
     - Normalize all Service Year / Period comparisons by the active/reporting publisher base per month (`Estudos / Publicador`, `Taxa de Participação %`, `Horas / Pioneiro Regular`, `Assistência % da Base Ativa`, `Taxa de Pontualidade S-21` using `lateReports`), alongside explicit headcount context (`Base média: 20 vs 39 pub.`) and same-months-elapsed comparison.
     - Add Field Service Group (`fsGroups`) analytics, S-13 multi-window coverage (`3m/6m/12m`, in-progress `>3m/>6m`, unworked `>6m/>12m/>24m`, average checkout interval in weeks matching Hourglass PDF metrics), and `% com estudo bíblico`.
     - Add global **Recolher tudo / Expandir tudo** and individual collapsible sections across dashboard/stats cards to declutter mobile/tablet screens.
     - Add a surgical **Relatório Visita do Superintendente de Circuito (SC) — 6m / 12m** in-app card & PDF generator covering S-1 normalized trends, S-88 attendance vs active base, pioneer 600h pacing, group health, pastoral attention items, and S-13 regional coverage.

---

## 2. Research Sources & Open-Source License Verification

Researched active open-source congregation/territory tooling via web search (2026-12-06):
1. **`luontola/territory-bro`** (https://github.com/luontola/territory-bro — Apache License 2.0):
   - Patterns adapted conceptually (no code copied):
     - Printable territory cards with clear street context, boundary outlines, minimap region locator, and scannable **QR code** per card linking directly to digital navigation.
     - Privacy-conscious DNC tracking and clear status indicators.
2. **`sws2apps/organized-app`** (https://github.com/sws2apps/organized-app — Apache License 2.0):
   - Patterns adapted conceptually:
     - Unified S-1 / S-21 / S-88 reporting flow, field service group breakdown, and **Circuit Overseer visit** readiness views inside a local-first architecture.
3. **Territory Helper (reference UX patterns for primary + fine zoom & location management):**
   - Primary Zoom (integer raster tile detail level `Z17`/`Z18` so street names appear) + Fine Zoom (fractional bounding scale so territory polygons fill the viewport cleanly).
4. **Already-installed dependencies reused (zero new third-party dependencies added):**
   - `package:pdf` (`^3.13.1`, Apache 2.0) — includes `pw.BarcodeWidget` (`pw.Barcode.qrCode()`) natively.
   - `OfflineGeocodingService` (`lib/territory/geocoding/offline_geocoding_service.dart`) — Nominatim API with 30-day Drift `AppKvStore` cache, 1 req/s rate limit, and compliant `User-Agent`.

---

## 3. Privacy, Offline-First, Cross-Platform & Data Safety

- **Offline-first & Tile Policy (`FAES §5.5`):**
  - No bulk pre-downloading of OSM tiles. PDF & UI request only visible tiles in the viewport (`<= 36` tiles per card), caching them through `TileCacheService`.
  - When offline without `Z17` cached, both UI (`CachedTileWidget`) and PDF (`HourglassMapPdfService`) fall back to cleanly cropped `Z16`/`Z15` `.mbtiles` ancestor tiles, or vector grid if no tiles exist.
  - Reverse geocoding displays an explicit OpenStreetMap Nominatim privacy/rate-limit notice before external coordinate lookup and strictly caches responses locally for 30 days.
- **Data Preservation & Lossless Export:**
  - Zero Drift schema changes (`AppDatabase` unchanged); all new territory/address tags, sanitized tag maps, and coordinates remain inside the existing E2EE-encrypted `knowledge_notes` Hourglass slices (`hourglass-meta-v1`, `hourglass-people-v1`, `hourglass-stats-v1`, `hourglass-territories-v1`, `hourglass-addresses-v1`).
  - Updating or renaming tags preserves Hourglass object metadata (`id`, `category`, `color`, `allow_multi`, `global`) for lossless JSON export.
- **Multiplatform Safety:**
  - Zero unconditional `dart:io` or `sqlite3` imports; pure Flutter + `package:pdf` works cleanly on iOS, iPadOS, Android, Windows, and Web PWA.

---

## 4. Planned Files & Component Ownership

1. `lib/hourglass/hourglass_models.dart`:
   - Robust tag parsing (`HourglassTerritoryTag.fromDynamic` + `tryParseLegacyMapString` + `HourglassTagParser`) for territories, addresses, publishers, and records.
   - Natural alphanumeric sorting helper (`compareNaturalTerritoryNumber`), S-13 multi-field sorting (`HourglassS13SortField`, `sortTerritoryHealth`, `sortS13Rows`), default priority (`neverWorked` -> oldest `lastWorkedDate` -> fewest `totalCheckoutsCount`).
   - Normalized `HourglassServiceYearComparison` (raw + per-publisher metrics, same-period alignment), `HourglassTerritoryPeriodStats` (`3m/6m/12m`, in-progress `>3m/>6m`, unworked `>6m/>12m/>24m`, average checkout weeks), `HourglassGroupHealthSummary`, and `HourglassCircuitOverseerSummary`.
   - Nearest-neighbor walking route sorter (`orderAddressesByNearestRoute`) and clean address tag model (`tagObjects` + `tags`).
2. `lib/hourglass/hourglass_repository.dart`:
   - Auto-sanitize legacy stringified tag objects on load; tag CRUD (`upsertGlobalTerritoryTag`, `renameTerritoryTag`, `recolorTerritoryTag`, `deleteTerritoryTag`, `updateTerritoryTags`, `batchUpdateAddresses`).
3. `lib/hourglass/hourglass_map_projection.dart`:
   - `chooseContinuousFitZoom` (fractional best-fit zoom), fractional projection helpers, and deterministic pin-overlap cluster offset helper.
4. `lib/hourglass/hourglass_map_pdf_service.dart`:
   - Continuous fine zoom + forced `Z17`/`Z18` high-detail street tiles with cropped `.mbtiles` parent fallback, fixed 1-based address pin numbers, overlap nudging, optional region context minimap, QR code (`pw.BarcodeWidget`), address tags in table, and S-13 sort parity.
5. `lib/hourglass/hourglass_pdf_service.dart`:
   - Add `generateCircuitOverseerVisitPdfBytes` (6m / 12m comprehensive SC visit dossier with normalized per-publisher stats, S-1, S-88, pioneers, groups, pastoral alerts, and S-13 closing coverage).
6. `lib/ui/screens/hourglass/hourglass_slippy_map_widget.dart`:
   - Continuous fractional zoom, `Z17+` street-detail preference, accurate pin numbering, overlap nudging, and better bounding priority (polygons first + all active markers).
7. `lib/ui/screens/hourglass/hourglass_geojson_map_dialog.dart`:
   - Individual address editor stepper (`Anterior` / `Próximo` / `Salvar e Próximo`), automatic & manual OSM reverse geocoding (`OfflineGeocodingService.reverseGeocode`) with non-destructive code preservation, batch reverse-geocode with progress & cancellation, address tags editor/filter, route ordering button, and transfer address to another territory.
8. `lib/ui/screens/hourglass/hourglass_territories_tab.dart`:
   - Territory Tag Manager dialog (create, rename, recolor, delete), Include/Exclude tag filters (`Ocultar Comunidades`, etc.), Address Tag filter, S-13 priority default sort + multi-field ASC/DESC sort toolbar, quick tag chips on cards, and collapsible closing overview card.
9. `lib/ui/screens/hourglass/hourglass_dashboard_tab.dart`, `hourglass_attendance_tab.dart`, `hourglass_reports_tab.dart`, `hourglass_hub_screen.dart`:
   - Per-publisher normalized comparisons & KPIs, headcount shift context, fixed latest `activePubs` matching in Attendance, global `Recolher tudo / Expandir tudo` + individual collapsible stat cards, SC Visit card & PDF trigger.
10. `test/hourglass/hourglass_port_and_hub_test.dart`:
   - Regression tests for legacy `{id: 20547, name: Cidade , ...}` parsing/sanitization, S-13 priority & asc/desc sorting, include/exclude tag filters, tag manager mutations, fractional zoom + Z17 tile requests + QR PDF, reverse-geocode non-destructive stepper/batch (with mock `http.Client`), per-publisher normalization under 39->20 drop, collapsible dashboard controls, and SC Visit PDF generation.

---

## 5. Rollback & Risk Plan

- **Risk:** Reverse-geocoding batching hits Nominatim rate limits or lacks street names in remote riverine communities (`Comunidades`).
  - **Mitigation:** Uses existing 1 req/s serialized rate limiter + 30-day Drift cache + clear user disclosure + graceful fallback showing locality/coordinates without corrupting existing codes (`E001`/`D001`).
- **Risk:** Forcing Z17/Z18 tiles when offline on devices that only have `br_am_solimoes.mbtiles` (`maxZoom: 16`).
  - **Mitigation:** PDF renderer automatically checks parent tiles (`tileZoom - 1`, `tileZoom - 2`) and renders crisp clipped sub-quadrants when exact Z17/Z18 tile bytes are unavailable.
- **Rollback:** Pure domain/UI/PDF enhancement with zero database schema or Supabase migrations; cleanly revertible by git commit.
