# Impact Assessment — FA-SYNC-KNOWLEDGE-DOCS-E2EE-MEDIA-FIX

## 1. Problem and outcome
- **User-visible problem:** Sync Queue shows 26 pending `Documento (knowledge_documents) • UPDATE` operations stuck at `Tentativas: 3` with the opaque error:
  `Falha no upload cifrado de mídia (knowledge_documents/<id>); zero fallback plaintext.`
- **Desired outcome:**
  1. Metadata-only `UPDATE` operations on `knowledge_documents` whose binary is already stored remotely (`gdrive://` with valid `gdrive_media_ref_v1` or `e2ee://`) sync cleanly while preserving all remote encrypted media metadata fields (no binary re-upload required, no silent pointer loss).
  2. Local binary resolution for `knowledge_documents` covers all existing local sources (local path, native IO `$baseDir/documents/<fileName>` & `$baseDir/<fileName>`, shared Web/session RAM cache for files > 4 MiB, `doc_bytes_<id>`, and legacy `cong_acc_doc_<id>`).
  3. `MediaDownloadPolicy.localOnly` is checked before failing on missing local bytes.
  4. When encrypted media upload genuinely fails (missing bytes with no valid remote pointer, corrupt cache, or Storage/crypto error), fail closed with **zero plaintext fallback** and persist the **exact diagnostic error** into `sync_queue.lastError` instead of discarding it.

## 2. Current behavior and evidence
- `lib/sync/supabase_sync_e2ee_media.dart` (`_uploadEncryptedMediaIfApplicable` for `knowledge_documents`, lines 288–330):
  - Only skips `e2ee://` (not `gdrive://` or `doc_bytes://`) before calling `readMediaBytes(doc.filePath)`.
  - Does not check `MediaDownloadPolicy.localOnly` before attempting to read bytes.
  - Does not check native IO filename fallbacks (`$baseDir/documents/${doc.fileName}`, `$baseDir/${doc.fileName}`), unlike `supabase_sync_legacy_media.dart:451-471`.
  - Does not check `getCachedWebDocumentBytes(entityId)` or legacy `cong_acc_doc_$entityId`.
  - Does not preserve an existing `gdrive_media_ref_v1` or `e2ee://` remote pointer when local bytes are unavailable on a metadata `UPDATE`.
  - Does not guard `base64Decode` against corrupt KV values.
- `lib/sync/supabase_sync_e2ee_transport.dart` (`_processQueueE2ee`, lines 480–495):
  - Discards the exact diagnostic string added to `errors` by `_uploadEncryptedMediaIfApplicable` and persists only `'Falha no upload cifrado de mídia ($tableName/${op.entityId}); zero fallback plaintext.'` to `sync_queue.lastError`.
- `lib/hourglass/congregation_accounts_repository.dart`:
  - Uses a private duplicate `_sessionLargeCache` map unreachable by `SupabaseSyncService` (Web files > 4 MiB are not persisted to `app_kv_store`).
  - `standardizeAllFileNames()` and `updateDocumentMeta()` enqueue `knowledge_documents • UPDATE` with `filePath: 'doc_bytes://$docId'` (or existing pointer), triggering re-evaluation in `_uploadEncryptedMediaIfApplicable`.
- `lib/sync/supabase_sync_service.dart` (`_readLocalBytesForTable`, lines 1012–1034):
  - Missing `doc_bytes://` skip, filename fallback, session cache lookup, legacy `cong_acc_doc_` lookup, and safe `base64Decode`.

## 3. User journey
1. User adds/imports documents in Pastas de Serviço (Contas da Congregação S-27b) or Base de Conhecimento across devices (Web/PWA, Windows, iOS).
2. User renames/standardizes filenames or updates metadata (title/notes/tags), creating `knowledge_documents • UPDATE` entries in `sync_queue`.
3. Sync runs (automatically or via "Sincronizar Agora" / "Desbloquear & Reenviar").
4. If local bytes exist (e.g., new file or signed/edited PDF), encrypted bytes are uploaded to Google Drive / Supabase Storage as before.
5. If local bytes are absent and a valid encrypted remote pointer exists, metadata syncs preserving the full remote pointer.
6. If neither local bytes nor a valid remote pointer exist (or upload fails), sync fails closed and displays the exact root cause in the Sync Queue card.

## 4. Component and dependency map
- `lib/sync/supabase_sync_e2ee_media.dart` (shared Web/session doc cache helpers + `_readKnowledgeDocumentLocalBytes` + remote pointer preservation + `localOnly` check + safe base64 decode).
- `lib/sync/supabase_sync_e2ee_transport.dart` (propagate diagnostic error from `errors` into `sync_queue.lastError`).
- `lib/sync/supabase_sync_service.dart` (`_readLocalBytesForTable` reuses `_readKnowledgeDocumentLocalBytes` for `flushPendingDriveUploads`).
- `lib/hourglass/congregation_accounts_repository.dart` (reuses `cacheWebLargeDocumentBytes` / `getCachedWebDocumentBytes` / `removeCachedWebDocumentBytes` instead of private duplicate `_sessionLargeCache`).

## 5. Data-flow and trust boundaries
- **No plaintext fallback:** fail-closed invariant preserved in all paths.
- **No data loss / pointer corruption:** preserving `gdrive://` always re-attaches full `GdriveMediaReference` fields (`e2ee_media_storage`, `e2ee_drive_file_id`, `e2ee_drive_owner_email`, `e2ee_media_sha256`, `e2ee_media_bytes`, `e2ee_media_bucket`, `e2ee_media_id`) from `app_kv_store` so the sealed remote envelope never loses its Drive file ID.
- **No silent fake success:** `gdrive://` without a valid `fileId`, `pending_drive_upload`, or missing local file with no remote pointer still fails closed.
- **Account isolation / Web safety:** no new `dart:io` or `sqlite3` imports; existing conditional imports (`media_bytes.dart`) reused.

## 6. Affected files, tables, APIs, platforms
- Dart files:
  - `lib/sync/supabase_sync_e2ee_media.dart`
  - `lib/sync/supabase_sync_e2ee_transport.dart`
  - `lib/sync/supabase_sync_service.dart`
  - `lib/hourglass/congregation_accounts_repository.dart`
- Tests:
  - `test/sync/gdrive_e2ee_media_bridge_test.dart` (existing + new regression cases)
  - New/extended unit tests verifying:
    - metadata `UPDATE` preserving `gdrive://` ref fields without local bytes
    - metadata `UPDATE` preserving `e2ee://` pointer + `active_media_version` without local bytes
    - `localOnly` policy allowing metadata `UPDATE` without local bytes
    - fallback to `cong_acc_doc_`, shared session RAM cache, and native IO filename fallback
    - corrupt base64 handled gracefully without crashing
    - fail-closed when bytes AND remote pointer are missing (exact diagnostic error stored in `sync_queue.lastError`)
    - real bytes still re-uploaded when local bytes exist (e.g. `replaceDocumentBytes`)
- Database/schema/RLS/migrations: **None** (no schema changes).
- Platforms: Web/PWA, Windows, Android, iOS, macOS, Linux.

## 7. Edge cases and failure modes
- `doc.filePath == 'gdrive://knowledge_vault/<id>'` with valid `gdrive_media_ref_v1` and no local bytes -> preserve all Drive fields, return success.
- `doc.filePath == 'gdrive://knowledge_vault/<id>'` with NO `gdrive_media_ref_v1` and NO `e2ee_drive_file_id` and no local bytes -> fail closed with clear error.
- `doc.filePath == 'e2ee://knowledge_vault/<id>'` with no local bytes -> preserve URI + bucket/mediaId/activeVersion, return success.
- `doc.filePath == 'doc_bytes://<id>'` with valid `gdrive_media_ref_v1` and no local bytes (e.g. after `standardizeAllFileNames()` on another device) -> preserve Drive fields, return success.
- `doc.filePath == 'doc_bytes://<id>'` with bytes only in `cong_acc_doc_<id>` or Web session RAM cache -> read and upload encrypted.
- Local document edited via `replaceDocumentBytes` (local bytes exist alongside existing `gdrive_media_ref_v1`) -> upload new bytes and update pointer metadata.
- `doc_bytes_<id>` contains corrupt base64 -> log warning and continue checking other fallbacks; fail closed with diagnostic detail if none yield valid bytes.

## 8. Compatibility / migration plan
- Zero schema or remote contract changes. Fully backward compatible with existing `app_kv_store` keys and remote `encrypted_records` envelopes.

## 9. Test plan
- Run `flutter test` on:
  - `test/sync/gdrive_e2ee_media_bridge_test.dart`
  - `test/sync/sync_queue_coalesce_and_backfill_test.dart`
  - `test/sync/sync_service_tables_and_media_coverage_test.dart`
  - `test/hourglass/congregation_accounts_test.dart`
  - `test/official_docs/official_docs_test.dart`
  - `test/regression_audit_and_fixes_test.dart`
- Run `dart format lib test integration_test` and `.\tool\pre_push.ps1` (`dart format --output=none --set-exit-if-changed` + `flutter analyze`).

## 10. Rollback and recovery plan
- Revert the single commit via `git revert <sha>`. No destructive local or remote migrations are introduced.

## 11. Alternatives considered
- **Skip media upload on `UPDATE` unconditionally:** rejected — breaks `replaceDocumentBytes()` when a user signs or stamps a PDF and needs the updated binary re-uploaded.
- **Keep generic `lastError`:** rejected — hides root cause from users and violates repository no-silent-error rules.
- **Import `congregation_accounts_repository.dart` from `supabase_sync_service.dart`:** rejected — introduces a circular import. Shared cache helpers belong in `supabase_sync_e2ee_media.dart`.

## 12. Risks and unresolved questions
- If any of the user's 26 local records genuinely lack both local bytes AND any remote `gdrive://` / `e2ee://` reference, they will intentionally remain fail-closed — now showing the **exact** reason (e.g. `Binário do documento ausente localmente...`) so the user can re-attach or inspect them directly instead of guessing.
