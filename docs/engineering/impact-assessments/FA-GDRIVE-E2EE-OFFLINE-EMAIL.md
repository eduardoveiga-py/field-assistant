# Impact Assessment — Google Drive E2EE Media Storage, On-Demand Sync & Offline Email Cache (FA-GDRIVE-E2EE-OFFLINE-EMAIL)

- **Branch:** `feat/gdrive-e2ee-media-and-offline-email` (stacked on PR #85 `feat/unified-google-and-keepalive` / PR #84)
- **Date:** 2026-12-02
- **Standard:** `.agents/skills/field-assistant-engineering-standard/SKILL.md`

## 1. User Journey & Problem Statement

1. **Economia de Supabase Free Tier e sincronização multi-dispositivo (PWA ↔ iPhone/iPad):**
   - Áudios de notas de voz (`voice_notes`), áudios Ticuna (`ticuna_words`, `ticuna_phrases`), documentos da Base de Conhecimento (`knowledge_documents`), fotos de contatos (`person_photos`) e arquivos promovidos consumiam diretamente os buckets do Supabase Storage (limite de 1 GB no plano gratuito).
   - Com a Conta Google Padrão unificada (#85), toda mídia pesada passa a ser cifrada no cliente (`AES-256-GCM` via `RecoveryCrypto.seal`) e gravada na pasta privada oculta do aplicativo no Google Drive (`appDataFolder`, escopo `drive.appdata`).
   - Apenas ponteiros leves autenticados (`e2ee_media_storage: 'gdrive_appdata'`, `e2ee_drive_file_id`, `e2ee_drive_owner_email`, `e2ee_media_sha256`, `e2ee_media_bytes`) trafegam no envelope `encrypted_records` do Supabase.
2. **Offline-first & Download sob demanda entre aparelhos:**
   - Arquivos criados offline permanecem 100% funcionais localmente; registros recebem fila `pending_drive_upload` em `app_kv_store` e sobem para o Drive na próxima sincronização com a Conta Google Padrão autenticada.
   - Em outros aparelhos, `MediaSyncPreferenceService` permite escolher por categoria entre **Sincronização Automática**, **Sob Demanda** (economizar armazenamento local; botão "Baixar do Drive • X KB" e download automático ao abrir) ou **Apenas Local**.
3. **Migração segura de mídias já existentes no Supabase Storage:**
   - `SupabaseMediaMigrationService` baixa e decifra mídias legadas de `EncryptedMediaTransfer`, envia cifradas ao `appDataFolder`, verifica SHA-256 após upload, publica o novo ponteiro `gdrive_appdata` via CAS em `encrypted_records` e **somente após confirmação** remove chunks/manifestos antigos do Supabase Storage.
4. **Leitura Offline de E-mails (Anexos e Imagens):**
   - `EmailOfflineCacheService` armazena anexos baixados e imagens HTML remotas em cache local seguro (disco no Nativo; orçamento limitado no `app_kv_store` na Web) sem inflar `inbox_entries` nem `encrypted_records` no Supabase.
   - Botão explícito **"Salvar Offline"** baixa todos os anexos pendentes + imagens externas `https://` suportadas (com disclosure explícito de restrição CORS no navegador Web) e permite promover anexos para a Base de Conhecimento (sincronizável via Google Drive Cifrado).

## 2. Architecture & Security Constraints

- **Zero Plaintext on Drive or Supabase:** blobs no Google Drive usam `RecoveryCrypto.seal` com a mesma `SecretKey` E2EE de 24 palavras do usuário e integridade SHA-256 verificada em download.
- **Compatibilidade Web / Windows / iOS / Android:** zero `dart:io` em arquivos alcançáveis pela Web (reuso exclusivo de `media_bytes.dart`).
- **Retrocompatibilidade:** ponteiros legados `e2ee://<bucket>/<id>` continuam legíveis pelo caminho `EncryptedMediaTransfer` até serem migrados.
- **Nenhuma falha silenciosa:** falhas de Drive, migração, download sob demanda ou cache de imagem exibem diagnóstico explícito na UI e são registradas via `AppLogger`.

## 3. Planned File Inventory

- `lib/sync/media_sync_preference_service.dart` (new)
- `lib/sync/gdrive_e2ee_media_bridge.dart` (new)
- `lib/sync/supabase_media_migration_service.dart` (new)
- `lib/sync/supabase_sync_e2ee_media.dart` (modified)
- `lib/sync/supabase_sync_e2ee_transport.dart` (modified)
- `lib/sync/supabase_sync_service.dart` (modified)
- `lib/inbox/email_offline_cache_service.dart` (new)
- `lib/ui/screens/inbox/inbox_email_card.dart` (modified)
- `lib/ui/screens/inbox/inbox_email_detail_pane.dart` (modified)
- `lib/ui/screens/inbox/inbox_email_body_view.dart` (modified)
- `lib/ui/screens/knowledge_base_screen.dart` (modified)
- `lib/ui/screens/settings/settings_supabase_card.dart` (modified)
- `lib/ui/screens/settings_screen.dart` (modified)
- `test/sync/gdrive_e2ee_media_bridge_test.dart` (new)
- `test/sync/supabase_media_migration_service_test.dart` (new)
- `test/inbox/email_offline_cache_service_test.dart` (new)
- `test/ui/offline_email_and_drive_storage_ui_test.dart` (new)

## 4. Verification Plan

1. Roundtrip AES-256-GCM + Gzip condicional + SHA-256 no `GdriveE2eeMediaBridge` usando mock REST Drive API v3.
2. Push/pull E2EE entre dois aparelhos provando que bytes binários vão apenas para Drive `appDataFolder` quando Gmail padrão está conectado, e apenas metadados leves trafegam em `encrypted_records`.
3. Política `onDemandOnly` e `localOnly` impedindo upload/download automático indevido e preservando retrocompatibilidade `e2ee://`.
4. `SupabaseMediaMigrationService` garantindo zero deleção no Supabase em caso de erro de upload/hash, e deleção confirmada após sucesso.
5. `EmailOfflineCacheService` validando persistência offline de anexos/imagens (incluindo fallback seguro e limites Web) + widget tests na UI.
6. Gate `dart format --output=none --set-exit-if-changed`, `dart analyze`, `flutter analyze --no-pub` via `D:\`, e `flutter test --no-pub`.
