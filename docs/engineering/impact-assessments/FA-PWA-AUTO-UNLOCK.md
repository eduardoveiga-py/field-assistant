# Impact Assessment & Design — Remoção de PIN Obrigatório na PWA Web (`FA-PWA-AUTO-UNLOCK`)

- **Task ID:** `FA-PWA-AUTO-UNLOCK`
- **Branch:** `fix/web-pwa-remove-pin-lock` (baseada em `master` `56b0ff8`)
- **Governance:** `AGENTS.md`, `.agents/rules/field-assistant-ci-gate.md`, `.agents/skills/field-assistant-engineering-standard/SKILL.md`
- **Aprovação do Proprietário:** Escolha explícita registrada em conversa — manter modelo E2EE Zero-Knowledge com frase de 24 palavras (1x por navegador/dispositivo novo) e eliminar a exigência de PIN a cada recarregamento na Web PWA, convertendo navegadores já protegidos por PIN para persistência automática (`WebCrypto` não-extraível no `IndexedDB`) sem precisar redigitar as 24 palavras.

---

## 1. Problema & Objetivo

1. **Sintoma observado pelo usuário:** Em navegadores configurados no modo `pin` (`BrowserWebKeyPersistenceAdapter` em `web_key_persistence_web.dart`), a chave E2EE descriptografada permanece apenas em memória RAM (`RecoveryKeyStore._webMemoryKeys`). Ao recarregar/reiniciar a página PWA, a RAM é limpa (`WebKeyUnlockMode.pinLocked`), e `SupabaseSyncService._evaluateSyncGate` bloqueia a sincronização com a nuvem até que o usuário redigite o PIN em `WebPinUnlockDialog`. Além disso, a UI não oferecia conversão direta desse navegador para persistência automática sem apagar a chave e re-inserir as 24 palavras.
2. **Estado no iOS nativo:** No iOS (`!kIsWeb`), `RecoveryKeyStore` usa Apple Keychain (`KeychainAccessibility.first_unlock_this_device`), liberando a chave automaticamente após o desbloqueio normal do aparelho (sem PIN adicional por abertura).
3. **Objetivo:** Garantir que, uma vez configurada a chave E2EE de 24 palavras naquele navegador/aparelho, estar autenticado no Supabase seja suficiente para sincronizar automaticamente entre recarregamentos da PWA (usando `WebCrypto` não-extraível no `IndexedDB`), removendo a criação de novos bloqueios por PIN na PWA e oferecendo conversão em 1 passo para navegadores legados com PIN ativo.

---

## 2. Mapeamento Ponta a Ponta & Fronteiras de Confiança

- **Armazenamento Local Web:**
  - `lib/sync/crypto/web_key_persistence.dart` (`WebKeyPersistenceAdapter`, `MemoryWebKeyPersistenceAdapter`, `WebKeyUnlockMode`)
  - `lib/sync/crypto/web_key_persistence_web.dart` (`BrowserWebKeyPersistenceAdapter`: `mode: 'persistent'` usa `SubtleCrypto.generateKey(..., extractable: false)` + AES-256-GCM no `IndexedDB`)
  - `lib/sync/crypto/recovery_key_store.dart` (`RecoveryKeyStore`: serializa operações com `_serialized`, controla `_webMemoryKeys`, valida isolamento por `_storageKey(owner)`)
- **Serviço E2EE & Gate de Sync:**
  - `lib/sync/crypto/e2ee_service.dart` (`E2eeService`: `unlockWithWebPin`, `disableWebPinProtection`, `restoreVault`, `setupNewVault`)
  - `lib/sync/supabase_sync_service.dart` (`_evaluateSyncGate`)
- **UI:**
  - `lib/ui/widgets/e2ee_setup_dialog.dart` (`E2eeSetupDialog` sem toggle/inputs de criação de PIN na PWA; `WebPinUnlockDialog` com opção marcada por padrão para migrar o navegador para desbloqueio automático ao validar o PIN uma última vez)
  - `lib/ui/screens/settings/settings_supabase_card.dart` (botão para desativar PIN quando em `unlockedFromPin`, texto claro para cofres legados em `pinLocked`)
  - `lib/ui/screens/today_screen.dart` & `lib/ui/widgets/settings/sync_status_summary.dart` (mensagens consistentes para legados `pinLocked`)

### Invariantes Preservadas
- **Zero-Knowledge E2EE intacto:** A frase mnemônica de 24 palavras continua nunca sendo salva em `IndexedDB`/`localStorage`/Supabase; apenas os 32 bytes derivados são encapsulados por `CryptoKey` não-extraível no navegador.
- **Fail-Closed para cofres legados `pinLocked`:** Um navegador bloqueado por PIN nunca é convertido automaticamente *sem* prova criptográfica prévia — a conversão só ocorre após desbloqueio válido via PBKDF2-AES-GCM (`unlockWithWebPin(..., persistInBrowser: true)`), após já estar desbloqueado em RAM (`disableWebPinProtection`), ou após restauração verificada das 24 palavras contra o `marker` remoto (`restoreVault`).
- **Isolamento de Contas:** `_storageKey(owner)` mantém chave SHA-256 isolada por `ownerId` + AAD vinculada a `(owner, storageKey)`.
- **Compatibilidade com Testes & Plataforma Nativa:** Assinaturas existentes (`install`, `restoreVault`, `unlockWithWebPin`, `lockWebSession`) permanecem retrocompatíveis; iOS/Android/Windows não são afetados (`!kIsWeb` continua usando Keychain/Keystore/DPAPI).

---

## 3. Plano de Verificação & Rollback

1. **Testes Unitários / Crypto (`test/sync/crypto/recovery_key_store_test.dart`):**
   - Testar conversão fail-closed de `pinLocked` -> `persistentBrowser` após `unlockWithWebPin(..., persistInBrowser: true)`, provando que falha com PIN errado (não sobrescreve) e sobrevive ao `resetForTesting()` (reload simulado) sem PIN.
   - Testar `disableWebPinProtection` em sessão já desbloqueada (`unlockedFromPin` -> `persistentBrowser`).
   - Testar restauração das 24 palavras em navegador que tinha cofre `pinLocked` verificando transição limpa para `persistentBrowser`.
2. **Testes de Widget UI (`test/ui/widgets/e2ee_setup_dialog_test.dart`, `test/ui/map_rotation_and_e2ee_settings_test.dart`):**
   - Verificar que `E2eeSetupDialog` (incluindo variante Web / flag visual) não oferece mais criação de bloqueio por PIN e exibe explicação de persistência automática WebCrypto.
   - Verificar que `WebPinUnlockDialog` converte sessão protegida por PIN em `persistentBrowser` por padrão ao desbloquear e dispara sincronização.
   - Verificar botão *"Manter Desbloqueado na PWA (Remover PIN)"* em `SettingsSupabaseCard` / `SettingsScreen`.
3. **Gates Obrigatórios:** `.\tool\pre_push.ps1`, `flutter test --no-pub --coverage`, `python tool/ci_coverage_check.py coverage/lcov.info --enforce-domain-min=80 --enforce-sync-min=90 --enforce-crypto-min=95`, `flutter build web --release --no-pub --dart-define=ENABLE_E2EE_SYNC=true`, `node tool/web_e2e_test.mjs build/web` e todos os checks do PR no GitHub Actions.
4. **Rollback:** `git revert <merge-commit-sha>` em `master` restaura exatamente o comportamento anterior (`56b0ff8`).

---

## 4. Evidências Medidas & Verificação (Local)

- **`dart format lib test integration_test` & `.\tool\pre_push.ps1`:** `Formatted 560 files (0 changed)`, `flutter analyze` com **`No issues found!`** (`214.3s`), `ENABLE_E2EE_SYNC` mantido com `defaultValue: false` em `lib/sync/sync_privacy_policy.dart`.
- **Testes Direcionados (`e2ee_setup_dialog_test.dart`, `recovery_key_store_test.dart`, `map_rotation_and_e2ee_settings_test.dart`, `sync_service_tables_and_media_coverage_test.dart`):** **`41/41` aprovados (`0` falhas)**.
- **Suíte Completa (`flutter test --no-pub --coverage --reporter compact`):** **`1.922` aprovados**, **`1` ignorado pré-existente** (`test/territory/sai_real_package_test.dart`, exige `.mbtiles` local não versionado), **`0` falhas**.
- **Cobertura (`tool/ci_coverage_check.py`):**
  - Overall: **`50.618 / 93.204` (`54.31%`)**
  - Domain: **`8.962 / 10.917` (`82.09%`)** *(meta >= 80%)*
  - Sync total: **`4.765 / 5.236` (`91.00%`)** *(meta >= 90%)*
  - Crypto/Guard: **`1.101 / 1.136` (`96.92%`)** *(meta >= 95%)*
- **Build Web Release & Chromium E2E (`flutter build web --release --no-pub --dart-define=ENABLE_E2EE_SYNC=true` + `node tool/web_e2e_test.mjs build/web`):** `Wasm dry run succeeded`, `Built build\web`, `PASS: Real Chromium Web E2E verified` (`9` nós semânticos após reload, CSP estrita intacta, boot offline + navegação para Estudos + reload limpo, `0` erros).
- **Pendência explícita de hardware:** Gate A (validação em dispositivo físico iPhone/iPad — Apple Keychain + compilação `.ipa`) permanece deferido fora deste host Windows.
