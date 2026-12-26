# FA-E2EE-CROSS-DEVICE-EMAIL-SYNC-AND-UX — Impact Assessment & Design

**Status:** Approved for implementation (Scope aligned via user prompt + 4 interactive design confirmations)  
**Branch:** `feat/second-brain-ux-and-bugfixes` (updating PR `#90` as approved)  
**Target Release / Base:** `2.4.0+18` -> `master`

---

## 1. User Journeys & Requirements Summary

1. **App-Wide E2EE Cross-Device Sync & Delegated Email/Calendar Relay**:
   - After signing in with Supabase and unlocking the 24-word BIP-39 mnemonic on Device B and Device C (even if neither B nor C holds local email server credentials or Google OAuth tokens, e.g., Web or secondary mobile/desktop):
     - Both B and C read all synced emails, calendar events, notes, Bible markings, bookmarks, picture bank, email contacts, ministry activities, and schedules.
     - Actions performed on B (mark read/unread, move folder, delete, reply, forward, compose/send email, delete external Google event) immediately update synced state in Supabase E2EE (`encrypted_records`) and propagate via Realtime to C even while credential-holding Device A is offline.
     - When Device A comes online (or immediately via Realtime when online), Device A claims pending `email_remote_actions` idempotently (`claimedByDeviceId` + `claimedAt` + `clientRequestId`), executes them against Exchange ActiveSync / Microsoft Graph / Gmail REST / IMAP+SMTP / Google Calendar API, reconciles server IDs/statuses back into `inbox_entries` / `external_calendar_events` / `email_remote_actions`, and pushes the authoritative state via E2EE to B and C.
   - All user-facing screens that previously stored shared user data only in `AppKvStore` or un-synced Drift tables participate automatically via E2EE (`synced_kv_entries` + expanded `SupabaseSyncService.syncTables`), while device-local secrets/tokens/PINs/EAS cursors remain strictly local.
2. **Windows & Cross-Platform App Name and Icons**:
   - Fix Windows display name (`"Ministério Pessoal"`) and generate true multi-size ICO (`16, 24, 32, 48, 64, 128, 256`) matching the canonical Field Assistant emblem.
   - Standardize `"Ministério Pessoal"` and official Field Assistant icons across Windows, macOS (`app_icon_*.png`, `CFBundleDisplayName`, `MainMenu.xib`), Linux (window icon), Android (`android:label`), iOS, and Web.
3. **JW Highlight Floating Toolbar Copy Button**:
   - Add a Copy (`Copiar`) action button directly in `JwHighlightFloatingController` alongside the 6 highlight color swatches and remove-highlight action across rich editor, Bible comparison popup, Knowledge reader, and Markdown preview readers.
4. **Non-Flickering Spellchecker UI & Reliable PT-BR Dictionary Base**:
   - Eliminate vertical card blinking/jumping on every keystroke in `RichMarkdownToolbar` / `SecondBrainRichEditor` by using a non-layout-shifting anchored overlay suggestion bar and debouncing mid-word typing evaluation at the active caret.
   - Ship a verified MIT-licensed PT-BR word + verb conjugation + ICF frequency dictionary asset (`assets/spellcheck/pt_br_words.txt.gz` derived from `fserb/pt-br`, MIT License) paired with Portuguese morphological/enclitic analysis and phonetic/edit-distance ranked suggestions.
5. **Agenda Google Event Deletion, Activity/Outing Recurring Edit & Delete, and Revisitas Time Blocks**:
   - Allow deleting Google Calendar imported events in Agenda (including desktop Split-View): use the event's actual `calendarId`, delete remotely when writable (or queue E2EE `calendar_delete` relay when on secondary devices), and hide/tombstone synced via E2EE with a clear message if Google ACL is strictly reader-only (HTTP 403).
   - Enable editing and deleting single, future, or entire recurring series for field-service outings (`Saída de Campo`) and recurring appointments (`recurrenceSeriesId`, `recurrenceRule`), plus editing logged activities in `activities_screen.dart`.
   - Add `Horário para Revisitas` time blocks and `Encaixar Revisitas` capacity/slot fitting (from both Agenda and Person Detail / Visit flows) without triggering parent-block false conflicts in `AvailabilityEngine`.
6. **iPad/iOS Background Resume E2EE Keychain & Session Resilience**:
   - Prevent spurious 24-word recovery re-prompts when iPadOS temporarily locks Keychain access (`errSecInteractionNotAllowed` / `-25308`) after hours minimized or when migrating legacy Apple Keychain accessibility slots:
     - Retries native Keychain reads with backoff, migrates legacy Apple slots to `first_unlock`, preserves an in-memory session fallback cache (`_nativeSessionFallbackCache`), surfaces `RecoveryKeyTransientException` / `E2eeKeyStatus.transientError` distinctly from `missing`, proactively refreshes expired Supabase JWTs on app resume (`ensureFreshSession`), force-reconnects `RealtimeSyncNotifier`, and avoids clearing recovery keys on transient network/session glitches.

---

## 2. Authoritative External Research & License Compatibility

| Topic | Source / Spec | Key Findings & License |
| --- | --- | --- |
| PT-BR Dictionary | `github.com/fserb/pt-br` | **MIT License** — 145,744 lexical entries, 195,751 verb conjugations, 419,486 ICF frequency-scored tokens; compatible with commercial/proprietary/app distribution when LICENSE notice retained. Avoided LibreOffice/pythonprobr `palavras` due to MPL-2.0/LGPLv3 copyleft obligations. |
| Exchange ActiveSync Writes | Microsoft `[MS-ASCMD]` & `third_party/eas_client` (`lib/src/client/eas_client.dart`) | `Sync` `Change` (`EmailSerializer.serializeReadFlag`) requires prior non-zero `SyncKey` and server `ServerId`; `MoveItemsCommand` returns `DstMsgId` (new `ServerId`); `Delete` removes with `DeletesAsMoves` flag (`SyncDeleteItem`); `SendMailCommand`/`SmartReplyCommand`/`SmartForwardCommand` accept MIME + `ClientId` for duplicate prevention. |
| Windows & macOS Flutter Branding | Flutter Windows Runner (`Runner.rc`, `main.cpp`) & macOS (`Info.plist`, `MainMenu.xib`) | Multi-resolution `.ico` (`16..256` RGBA PNG/BMP frames) avoids Explorer/Taskbar scaling blur; `Runner.rc` requires explicit UTF-8 `#pragma code_page(65001)` + Unicode `1200` translation or `\u00e9` escapes for accented `"Ministério Pessoal"`; `BINARY_NAME` kept `"ministerio_pessoal"` to avoid breaking CI/paths. |

---

## 3. Architecture & Data Model Changes

### 3.1 Drift Schema v10 -> v11 (`lib/database/tables.dart`, `app_database.dart`)
1. New table **`EmailRemoteActions`** (`email_remote_actions`):
   - `id` (PK UUID), `accountId`, `actionType` (`email_read` | `email_move` | `email_delete` | `email_send` | `email_reply` | `email_forward` | `calendar_delete`), `targetEntryId` (nullable), `payloadJson` (target server IDs, collectionId, folder, permanent flag, MIME/compose payload, E2EE attachment media refs), `clientRequestId` (unique idempotency key for sends), `status` (`pending` | `claimed` | `executed` | `failed`), `claimedByDeviceId`, `claimedAt`, `executedAt`, `errorMessage`, `createdAt`, `updatedAt`, `deletedAt`, `revision`.
2. New table **`SyncedKvEntries`** (`synced_kv_entries`):
   - `id` (PK = canonical domain key, e.g. `picture_bank_entries_v1`, `email_contacts_registry`, `bible_nwt_highlights_v1`, `bible_nwt_manual_v1`, `reading_bookmarks_v1`, `spellcheck_custom_dict_v1`, `pub_library_bookmarks_v1`, etc.), `valueJson`, `updatedAt`, `deletedAt`, `revision`.
   - Security allowlist: ONLY explicit non-secret user-data keys sync; OAuth tokens, IMAP/Exchange passwords, biometric/PIN hashes, EAS `SyncKey` cursors, device salt/epoch, and local offline flags stay strictly in `appKvStore` / `FlutterSecureStorage`.
3. `Appointments` columns added cleanly (all nullable with safe defaults for zero-loss migration):
   - `recurrenceSeriesId` (`recurrence_series_id`), `recurrenceRule` (`recurrence_rule`), `parentBlockId` (`parent_block_id`), `blockCategory` (`block_category`).
4. `SupabaseSyncService.syncTables` expanded from 29 to **36 tables**:
   - Adds `student_manual_order`, `app_languages`, `ticuna_tags`, `external_calendar_events`, `calendar_event_links`, `email_remote_actions`, `synced_kv_entries`.
   - `ExternalCalendarEvents` and `CalendarEventLinks` included so calendar view & deletes sync across all devices, while local Google `syncToken` remains device-local.
   - Note: `encrypted_records` RLS + RPCs (`encrypted_record_cas`, `encrypted_records_pull_since`) require zero PostgreSQL schema changes because envelopes are opaque `(owner_id, route, revision, envelope)`.

### 3.2 Conflict & Security Invariants
- **No silent downgrade**: `ENABLE_E2EE_SYNC` retains `defaultValue: false`. Zero cleartext fallback.
- **No duplicate email sends**: Before sending on Device A/D, executor writes `status = 'claimed'`, `claimedByDeviceId = localDeviceId`, `claimedAt = nowUtc`, AND pushes/checks CAS or holds a local `sentClientRequestIds` idempotency guard; Exchange `SendMail` also passes deterministic `ClientId`.
- **Envelope size bound**: Attachments >= 200 KiB sent from an unauthenticated device use `GdriveE2eeMediaBridge` / chunked E2EE media reference rather than overflowing `encrypted_record_cas` `1,398,104`-char limit.
- **No silent catch blocks**: Auth/sync/mail relay errors are logged via `AppLogger` and surfaced on action rows (`errorMessage`) and inbox/agenda status banners.

---

## 4. Planned Files & Rollback Strategy

### Planned File Touchpoints (High-Level)
- **Icons & Branding**: `tool/generate_icons.ps1`, `windows/runner/main.cpp`, `windows/runner/Runner.rc`, `windows/runner/resources/app_icon.ico`, `macos/Runner/Info.plist`, `macos/Runner/Base.lproj/MainMenu.xib`, `macos/Runner/Assets.xcassets/AppIcon.appiconset/*.png`, `android/app/src/main/AndroidManifest.xml`, `linux/runner/my_application.cc`, `linux/CMakeLists.txt`, `linux/runner/assets/app_icon.png`, `web/*` (verified/regenerated).
- **JW Highlight Copy**: `lib/ui/widgets/jw_highlight_floating_toolbar.dart`, `rich_markdown_toolbar.dart`, `bible_verse_popup_dialog.dart`, `knowledge_item_reader_dialog.dart`, `markdown_preview_text.dart`.
- **Spellchecker**: `pubspec.yaml`, `assets/spellcheck/pt_br_words.txt.gz`, `assets/spellcheck/LICENSE_PT_BR.txt`, `lib/core/spellcheck/pt_br_spellcheck_service.dart`, `lib/ui/widgets/rich_formatted_editing_controller.dart`, `lib/ui/widgets/rich_markdown_toolbar.dart`.
- **Agenda & Revisitas**: `lib/database/tables.dart`, `lib/database/app_database.dart` (+ `.g.dart`), `lib/database/domains/studies_schedule_repository.dart`, `lib/appointments/availability_engine.dart`, `lib/appointments/google_calendar_provider.dart`, `lib/appointments/calendar_sync_coordinator.dart`, `lib/ui/screens/appointments_screen.dart`, `lib/ui/screens/appointments/appointments_action_modals.dart`, `lib/ui/screens/appointments/appointments_calendar_views.dart`, `lib/ui/widgets/appointments/appointment_detail_pane.dart`, `lib/ui/widgets/global_appointment_scheduling_section.dart`, `lib/ui/screens/activities_screen.dart`, `lib/ui/screens/person_detail/person_visit_and_profile_dialogs.dart`.
- **App-Wide E2EE Sync & Exchange Relay**: `lib/sync/supabase_sync_service.dart`, `lib/sync/supabase_sync_local_store.dart`, `lib/sync/supabase_sync_payload_codec.dart`, `lib/sync/sync_conflict_resolver.dart`, `lib/sync/e2ee_local_backfill.dart`, `lib/inbox/exchange_service.dart`, `lib/inbox/email_sync_coordinator.dart`, `lib/inbox/delegated_email_relay_service.dart` (new cohesive service), `lib/ui/screens/inbox_screen.dart`, `lib/ui/screens/inbox/inbox_email_mutations.dart`, `lib/ui/screens/inbox/inbox_compose_account_send.dart`, `lib/ui/screens/inbox/inbox_compose_legacy_send.dart`, `lib/ui/screens/inbox/inbox_email_card.dart`, `lib/ui/screens/inbox/inbox_email_detail_pane.dart`, `lib/ui/main_navigation_shell.dart`, `lib/sync/synced_kv_bridge.dart` + callers (`PictureBankManager`, `EmailContactsManager`, `NwtBibleService`, `ReadingBookmarkService`, `PtBrSpellcheckService`, `ImportedPublicationsService`, `TicunaRepository`, `AppSettingsManager`).
- **Tests**: Unit, migration (v10->v11), widget (highlight copy, non-flickering spellcheck overlay, Google delete, recurring edit/delete, revisita blocks), E2EE multi-device email relay simulation, SQL PGlite check, and static/pre-push gate.

### Rollback Strategy
Every slice is cleanly reversible via `git revert <commit>` or PR revert; Drift schema v11 adds only nullable columns on `appointments` and two new isolated tables (`email_remote_actions`, `synced_kv_entries`) with no destructive column drops.
