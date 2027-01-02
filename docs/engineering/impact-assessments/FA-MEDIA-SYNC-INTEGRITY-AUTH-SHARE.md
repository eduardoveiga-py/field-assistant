# FA-MEDIA-SYNC-INTEGRITY-AUTH-SHARE — Impact Assessment & Design Plan

- **Data:** 2027-01-02
- **Branch:** `fix/media-sync-integrity-auth-share` (criada a partir de `feat/s26-betel-confronto-dynamic` / `08eef27`, que inclui PR #96 Contas/S-26)
- **Status:** Em implementação (FAES Fases B–E)

## 1. Problema e Resultado Desejado

1. Anexos criados em um aparelho (ex.: iPad via LiveContainer ou PWA) frequentemente não abrem em outro aparelho (PWA/notebook/iPhone/iPad) — e em alguns fluxos (Captura Rápida Web, `picture_bank` nativo, toolbar Markdown, `btn_kb_doc_from_picture_bank`) nascem sem bytes persistidos no próprio aparelho.
2. O status exibia **"Sincronizado • E2EE"** mesmo com `pending_drive_upload`, falhas de download silenciosas (`retryPendingMediaDownloads` sem nenhum chamador em produção), ou ausência da conexão local do Google Drive no navegador.
3. Autenticação Google fragmentada entre Gmail/Drive e Google Agenda (fluxos separados, bug em `bundleCoversScopes` no banner de Ajustes, bypass de `bundle.scopes.isEmpty`, ausência de `supportsAuthenticate()` no Desktop em `GmailOAuthService`).
4. Falta verificação automática de integridade de mídia na abertura do app (`AuthSplashScreen`) e falta opção segura de **link somente leitura** (revogável e com expiração) para o ZIP das Contas da Congregação.

## 2. Evidências Verificadas no Código (Reconhecimento Fase B)

### Confirmado diretamente no código
- **Causa 1 (5 tabelas + inbox offload > 700 KiB):** `lib/sync/supabase_sync_e2ee_media.dart` só transporta binários para `voice_notes`, `ticuna_words`, `ticuna_phrases`, `knowledge_documents`, `person_photos` e offload JSON de `inbox_entries > 700 KiB`. `tasks.attachments`, `knowledge_notes.attachments`, `research_articles.attachments`, `ministry_experiences.media_urls`, `knowledge_resources.local_asset_path` e os arquivos externos de `inbox_entries` / `picture_bank` não tinham transporte de binário. *(Nota: na branch atual `picture_bank_entries_v1` já sincroniza a lista JSON via `SyncedKvBridge`, mas no nativo guarda `file.path` bruto sem copiar bytes.)*
- **Causa 2 (download silencioso + retry morto):** `retryPendingMediaDownloads()` (`lib/sync/supabase_sync_legacy_media.dart:822`) possui **zero chamadores em `lib/`**. Em `_fetchRemoteChangesE2ee()`, o retorno de `_downloadEncryptedMediaForTable()` é ignorado e o cursor `e2ee_last_server_seq_<owner>` avança mesmo em falha de mídia.
- **Causa 3 (conta Google do receptor):** `GdriveE2eeMediaBridge._resolveDrive` ignora `ownerEmail` da referência e depende da conta primária local; `SupabaseMediaMigrationService` apaga chunks do Supabase mesmo se `rawRow == null` e só remove `chunk_0..15.enc`.
- **Causa 4 (falso sucesso em `pending_drive_upload`):** `_uploadMediaPayloadUnified` captura exceção do Drive, grava `e2ee_media_storage = 'pending_drive_upload'` e retorna `success: true`, publicando ponteiro quebrado no servidor. `flushPendingDriveUploads` não cobre `inbox_entries` nem novas tabelas.
- **Causa 5 (sucessos falsos na gravação local):** `_downloadEncryptedMediaWithVault` ignora falha de `baseDir` vazio, `saveMediaBytes == null` e descarta bytes Web > 4 MiB / foto > 3 MiB limpando pendência e retornando `true`; foto sempre grava `.jpg`; `sha256_checksum` não é conferido no download; ponteiros `gdrive://` ainda vazam em partes da releitura.
- **Causa 6 (viewer e sanitização):** `UniversalAttachmentViewerDialog` não decodifica `data:`/`blob:`, não consulta `doc_bytes_<id>`, não dispara download sob demanda para `gdrive://`/`e2ee://`, e usa `DeviceFileSource(widget.filePath)` bruto para áudio. `sanitizePayload` só limpa path de `voice_notes`.
- **Causa 7 (anexo nascendo quebrado):** `quick_capture_sheet.dart` na Web não persiste bytes de documento (`f.path ?? f.name`); `rich_markdown_toolbar.dart` insere path bruto no nativo; `picture_editor_sheet.dart` guarda `file.path` bruto no nativo e engole erro na Web; `knowledge_base_screen.dart` grava `doc_bytes_<id>` sem guarda Web > 4 MiB e `btn_kb_doc_from_picture_bank` omite bytes; `CongregationAccountsTab` já possui `_reattachDocBytes` (commit `08eef27`), mas não confirmava `fileId + sha256` no backend antes de reportar sucesso de upload.
- **Auth Google (Adendo B):**
  - `settings_email_accounts_card.dart:857-863` exige `.../auth/calendar` **E** `calendar.events`, enquanto `unifiedPrimaryScopes` pede `calendar.events` + `calendar.readonly`.
  - `settings_email_accounts_card.dart:905` mantém chip `Gmail` fixo `active: true`.
  - `gmail_oauth_service.dart:427` ignora verificação de escopos quando `bundle.scopes.isEmpty`.
  - `gmail_oauth_service.dart:209-242` não verifica `supportsAuthenticate()` no Desktop.
  - `gmail_oauth_service.dart:304-363` pede `calendarScope` não incluído em `unifiedPrimaryScopes` e sobrescreve `calendarTokenBundleKey` sem conferir `effectiveEmail`.
  - `google_calendar_provider.dart` abre fluxo OAuth separado pedindo apenas escopos de Agenda (sem `drive.appdata` nem Gmail).
- **ZIP Compartilhável (Adendo C):** `drive.appdata` não suporta compartilhamento por link; Supabase Storage já tem buckets privados com RLS por `auth.uid()` e suporta `createSignedUrl`.

## 3. Decisões de Arquitetura (ADR-016)

1. **Falha honesta no upload:** `_uploadMediaPayloadUnified` deixa de retornar `success: true` com `e2ee_media_storage = 'pending_drive_upload'` publicado. Em falha de Drive, mantém pendência local (`pending_drive_upload_v1|...`) e retorna `EncryptedMediaUploadResult.failure` (sem publicar ponteiro quebrado no servidor).
2. **Backend de mídia:** mantém **Google Drive `appDataFolder`** como primário (economia Supabase + privacidade), corrige `ownerEmail` diagnóstico/seleção, corrige `SupabaseMediaMigrationService` (nunca apagar chunks se `rawRow == null`, opção `keepSupabaseBackup`, probe dinâmico de chunks). Documenta trade-offs: sem backend confidencial próprio para `refresh_token`, cada dispositivo/PWA precisa autorizar a conta Google dona do Drive uma vez (enquanto `Supabase Storage` funciona apenas com login Supabase + frase E2EE).
3. **Verificador de integridade (`MediaIntegrityScanner`):** roda em `AuthSplashScreen` (com limite de tempo não-bloqueante e continuação em background) e manualmente em Configurações. Classifica todos os anexos nos 10 estados canônicos, auto-repara somente o que é seguro e verificável (nunca duplica registro como `(2)`), respeita `localOnly` e E2EE bloqueado.
4. **Coordenador único Google (`GoogleAuthCoordinator`):** centraliza `unifiedPrimaryScopes` (`gmail.modify`, `gmail.send`, `userinfo.email`, `calendar.events`, `calendar.readonly`, `drive.appdata`), remove o bypass de escopo vazio, unifica refresh silencioso e trava prompt único por sessão entre Gmail/Drive/Agenda.
5. **Link somente leitura para ZIP de Contas (`CongregationZipShareService`):** bucket privado `shared_exports` (RLS por `auth.uid()`) + `createSignedUrl` com expiração configurável (`24h`, `7d`, `30d`), revogação imediata via `storage.remove`, aviso explícito de que qualquer pessoa com o link pode baixar aquele ZIP específico (sem E2EE para destinatário externo, nunca automático) e checagem prévia de completude.

## 4. Plano de Testes e Rollback

- Testes automatizados de 2 dispositivos (bancos e diretórios separados), falha transitória + retry, Drive offline sem falso sucesso, conta Google ausente/diferente, Web >4 MiB / >3 MiB, colisão de `fileName`, PNG/WebP, `gdrive://` roundtrip edit, `UniversalAttachmentViewerDialog` com `data:` / download sob demanda / `localOnly`, `MediaIntegrityScanner` idempotente, `GoogleAuthCoordinator` sem prompt duplo, e `CongregationZipShareService` (create/signed URL/revoke/incomplete warning).
- Gates obrigatórios: `dart format --output=none --set-exit-if-changed lib test integration_test`, `flutter analyze`, suíte `flutter test`, `tool/ci_coverage_check.py` (Sync >= 90%, Crypto/Guard >= 95%).
- Rollback: branch isolada `fix/media-sync-integrity-auth-share`; commits pequenos reversíveis via `git revert <sha>`. Nenhuma migração destrutiva de dados locais.
