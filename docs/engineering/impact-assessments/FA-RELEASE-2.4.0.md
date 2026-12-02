# Impact Assessment — FA-RELEASE-2.4.0

- **Task ID:** `FA-RELEASE-2.4.0`
- **Data:** `2026-12-02`
- **Branch:** `chore/release-2.4.0` (criada a partir de `master` em `d9e21d9`)
- **Versão Anterior:** `2.3.0+17` (tag `v2.3.0`, IPA `25926819` bytes)
- **Versão Alvo:** `2.4.0+18` (tag `v2.4.0`, `2026-12-02`)
- **PRs Consolidados:** `#84` (Hotmail Device Code iOS), `#85` (Conta Google Unificada + Supabase Keep-Alive), `#86` (Google Drive E2EE Media Offload + Offline Email + Cobertura Sync `91.49%`), `#87` (Apple Maps / Google Maps + Territórios preservados).

---

## 1. Escopo e Jornada do Usuário Afetada

Consolida em build oficial multiplataforma (Android, iOS/iPadOS IPA, Web PWA, Windows, Linux e macOS + mapa SAI) todas as entregas integradas na `master`:

- **Inbox & Auth iOS (`#84`, `#86`):** Fluxo Microsoft Device Code (`microsoft_oauth_service.dart`), cache offline completo de anexos/imagens HTML (`email_offline_cache_service.dart`), offload E2EE de metadados extensos (`> 700 KiB`) e UI de leitura responsiva (`inbox_email_detail_pane.dart`).
- **Google Unificado & Anti-Pausa (`#85`):** `GoogleMasterAccountService` unificando Gmail + `drive.appdata` + Calendar, migração `keepalive_ping()`, workflow `supabase-keepalive.yml` (48h) e painel em `settings_supabase_card.dart`.
- **Google Drive E2EE Media (`#86`):** `GdriveE2eeMediaBridge`, `MediaSyncPreferenceService`, `SupabaseMediaMigrationService`, `flushPendingDriveUploads()` e políticas `autoAlways` / `onDemandOnly` / `localOnly`.
- **Mapas Nativos (`#87`):** Alternância entre Padrão do Dispositivo, Apple Maps (`apple_maps_flutter`) e Google Maps (`google_maps_flutter` via secret `GOOGLE_MAPS_API_KEY`) preservando territórios, setores, marcos e zonas `> 90d`.

---

## 2. Análise de Impacto e Invariantes FAES

| Invariante FAES | Avaliação para `2.4.0+18` |
|---|---|
| **Offline-First & Dados do Usuário** | Nenhum arquivo de usuário ou histórico é descartado em falhas do Drive/Supabase; fila `pending_drive_upload` e SQLite local garantem durabilidade offline. |
| **Consistência de Versão CI (`version_consistency`)** | `pubspec.yaml` (`2.4.0+18`), `lib/core/app_version.dart` (`'2.4.0'`, `18`, `'2026-12-02'`), `.release-please-manifest.json` (`2.4.0`), `apps.json` (`2.4.0`, `@v2.4.0`, tamanho real `25926819` para `2.3.0`) e tag `v2.4.0` alinhados. |
| **E2EE `defaultValue: false` & Secrets** | `ENABLE_E2EE_SYNC` permanece `false` por padrão em código; `GOOGLE_MAPS_API_KEY` e `MICROSOFT_CLIENT_ID` injetados apenas em CI via GitHub Secrets (`Info.plist`, `AndroidManifest.xml`, `--dart-define`). |
| **Gate A (Hardware Físico Apple)** | **DEFERIDO COM AUTORIZAÇÃO EXPLÍCITA DO PROPRIETÁRIO** neste host Windows para viabilizar a geração dos pacotes (IPA/APK/Web/Desktop) e validação presencial em iPhone/iPad via LiveContainer (itens 4 e 5 pendentes de hardware físico). |

---

## 3. Verificação Obrigatória e Critério de Rollback

- **Verificação Local:**
  1. `.\tool\pre_push.ps1` (formatação + `flutter analyze`)
  2. `flutter test --no-pub --coverage --reporter compact`
  3. `python tool/ci_coverage_check.py coverage/lcov.info --enforce-domain-min=80 --enforce-sync-min=90 --enforce-crypto-min=95`
  4. `flutter build web --release --no-pub --dart-define=ENABLE_E2EE_SYNC=true` + `node tool/web_e2e_test.mjs build/web`
- **Verificação Remota CI/CD:**
  - Checks exigidos do ruleset `Protect master` no PR da branch `chore/release-2.4.0`.
  - Após merge e push da tag `v2.4.0`: conclusão com sucesso de `build_android`, `ios_build_check`, `build_windows`, `build_linux`, `build_macos`, `build_sai_release_map`, `publish_release` e `deploy_web_pages`.
- **Rollback:**
  - Pré-tag: fechar PR `chore/release-2.4.0` e deletar branch.
  - Pós-tag: `gh release delete v2.4.0 --yes`, `git push origin :refs/tags/v2.4.0`, reverter commit em `master`, restaurando `v2.3.0` no `/releases/latest`.

---

## 4. Evidências Medidas (CI Run `46966369295` + Local)

- **Suíte Completa Flutter (CI Linux):** `1.962` testes aprovados, `1` ignorado pré-existente (`sai_real_package_test.dart`), `0` falhas.
- **Cobertura Obrigatória (`ci_coverage_check.py`):**
  - Overall: `52.771 / 96.003` (`54,97%`)
  - Domain: `9.175 / 11.180` (`82,07%`, meta `>= 80%`)
  - Sync total: `5.419 / 5.923` (`91,49%`, meta `>= 90%`)
  - Crypto/Guard: `1.101 / 1.136` (`96,92%`, meta `>= 95%`)
- **Web Browser E2E (`tool/web_e2e_test.mjs`):** Snapshot DOM atômico para leitura de `<flt-semantics>` validado 2x em Chromium headless (`58` nós semânticos após recarregamento, CSP estrita intacta, boot offline + navegação para Estudos, `0` erros).

