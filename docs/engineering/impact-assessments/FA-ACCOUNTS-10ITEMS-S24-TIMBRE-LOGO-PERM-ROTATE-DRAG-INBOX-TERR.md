# Impact Assessment — FA-ACCOUNTS-10ITEMS

**Branch:** `feat/second-brain-ux-and-bugfixes` (PR #90)
**Date:** 2026-12-26

## 1. Problem & Desired Outcome
10 user-reported improvements spanning Contas da Congregação (S-27b), Cartas & Atas, Assinar & Editar PDF, Inbox/JWPUB, and Territórios:
1. **Permanentes visibility, inline CRUD, rename, `outros_permanentes`, flat ZIP**: ensure finished PDFs created for Aprovações Permanentes appear directly in their slot, allow create/edit/rename/delete directly inside Permanentes, add `outros_permanentes` ("Outros Documentos"), and export all `02 Aprovações Permanentes/*` files flat (no subfolders).
2. **Rotate PDF/image 90° CW**: offline cross-platform rotation action on doc tiles inside month/permanent folders.
3. **60 FPS signature drag + auto-placement**: isolate drag updates using `ValueNotifier<Offset>` + `RepaintBoundary` (no full-dialog `setState` per frame) and add automatic placement targeting blank signature lines or cleanest whitespace.
4. **Territory city addresses area**: new `Endereços` sub-view in `HourglassTerritoriesTab` with full info, create/edit/delete, search + tag filters, and PDF report export.
5. **S-24 Official Receipt Builder (`S-24-T 05/21`)**: create/edit/delete landscape receipt matching attached `S-24_T.pdf`, saving directly to selected month (current month default, `s24_donativos` or `despesas`), persisted in `CongregationAccountsState.s24ReceiptsJson` with BRL masks.
6. **Inbox / JWPUB → Save directly to Contas**: action on PDF/image email attachments saving directly to Contas (default: **previous month**, auto-detecting slot/month via `PdfTextExtractor`).
7. **Timbre bug #1 (`executiveMinimal` duplicate `CONG.`)**: add editable `badgeTitle` + `badgeValue` to `OfficialHeaderProfile` & `CongregationLetterheadConfig` (shared by Contas and Cartas & Atas).
8. **Timbre bug #2 (`diplomaticGold` lines colliding with title)**: switch background to `pw.FullPage(ignoreMargins: true, ...)` and enlarge top/bottom margins (`54 pt`).
9. **Decouple Modelo × Timbre + edit existing generated PDFs**: independent `letterheadProfilesJson` list + `sourceMeta` on `CongregationAccountDoc` so any Modelo × Timbre can be picked when creating or regenerating/updating an existing PDF.
10. **Custom Logo + 2 base example logos**: PNG/JPG/WebP logo upload in any letterhead profile plus 2 deterministic built-in vector/canvas example emblems (`emblema_circular`, `monograma_moderno`).

## 2. Root Causes Verified
- `OfficialHeaderProfile.extractedCode` returns `'CONG.'` when no 4+ digit code is in `topSubtitle`; `executiveMinimal` renders `'CONG.'` above `header.extractedCode` → renders `CONG.` twice (`media_1798329158359_6f282a3f.png`).
- `OfficialDocPdfGenerator._buildPageBackground` for `diplomaticGold` used `pw.Positioned.fill` with `padding: 22` instead of `pw.FullPage(ignoreMargins: true, ...)` → navy/gold lines intersect the title (`media_1798329341640_98c6865a.png`).
- `_buildDraggableOverlay` calls dialog-level `setState` on every `onPanUpdate` frame while rebuilding `InteractiveViewer` + `Image.memory` → sluggish dragging.
- `exportAuditZipBytes` writes Permanent docs into `02 Aprovações Permanentes/$folder/$fileName` instead of flat `02 Aprovações Permanentes/$fileName`.
- `CongregationAccountsTab` Permanent slots only offer import (no inline `Criar PDF` / rename / edit-existing-PDF buttons), and no `outros_permanentes` slot exists.

## 3. Data Flow, Offline-First & Security
- Zero new `pubspec.yaml` dependencies (PR #94 is open for dep bumps).
- All persistence remains local-first in Drift (`knowledge_notes` JSON slice + `app_kv_store` + `knowledge_documents` + `sync_queue` for E2EE AES-256-GCM multi-device sync).
- Backward compatible JSON migrations: legacy `letterheadConfigJson` automatically migrates to a single default profile in `letterheadProfilesJson` if empty; new optional fields (`badgeTitle`, `badgeValue`, `logoPngBase64`, `logoExampleId`, `sourceMeta`, `s24ReceiptsJson`) default safely.
- Image processing (rotation, logos) uses `dart:ui` + `pdf` (100% Web/iOS/Windows safe, zero `dart:io` or `package:image`).
- `ENABLE_E2EE_SYNC` stays `defaultValue: false`.

## 4. Rollback & Verification
- Rollback: revert single commit on branch `feat/second-brain-ux-and-bugfixes`.
- Verification: targeted unit/widget tests + `.\tool\pre_push.ps1` + GitHub Actions CI & BETA workflow dispatch (`build_native_platforms=true`, `deploy_pages_preview=true`, `publish_beta_ipa=true`).
