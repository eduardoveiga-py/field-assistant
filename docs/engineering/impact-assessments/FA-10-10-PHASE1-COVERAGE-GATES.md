# Impact Assessment & Roadmap — FAES 10/10 Fase 1 (Cobertura >=90% Sync / >=80% Domínio & CI Gates)

- **Task ID:** `FA-10-10-PHASE1-COVERAGE-GATES`
- **Branch:** `feat/faes-phase1-coverage-gates` (baseada em `master` `1554d2e`)
- **Governance:** `AGENTS.md`, `.agents/rules/field-assistant-ci-gate.md`, `.agents/skills/field-assistant-engineering-standard/SKILL.md`, `.agents/skills/github-pr-guardian/SKILL.md`, `.agents/skills/business-rules-testing/SKILL.md`

---

## 1. Plano Geral em 3 Fases até FAES 10/10

1. **Fase 1 (esta PR — Cobertura, Contratos & CI Gates):**
   - Elevar `Sync total coverage` de `71.70%` (`3.701/5.162`) para `>= 90%`.
   - Elevar `Domain coverage` de `73.60%` (`8.032/10.913`) para `>= 80%`.
   - Manter `Crypto/Guard` em `>= 95%` (hoje `93.77%`).
   - Construir suíte de caracterização cobrindo todas as 27+ tabelas sincronizáveis e mídias E2EE antes de modularizar na Fase 2.
   - Ativar `--enforce-domain-min=80 --enforce-sync-min=90 --enforce-crypto-min=95` em `tool/ci_coverage_check.py` e `.github/workflows/ci.yml`.
2. **Fase 2 (PR seguinte — Modularização Arquitetural):**
   - Desmembrar módulos monolíticos (`supabase_sync_service.dart` 6.2k linhas, `inbox_screen.dart` 8.4k linhas, `settings_integration_cards.dart` 3.1k linhas, `contacts_map_*` ~2.1k linhas, `repository.dart` 2.0k linhas) sem alterar comportamento ou quebrar contratos cobertos pela Fase 1.
3. **Fase 3 (PR final de excelência — Web E2E Browser, Benchmarks, Acessibilidade iOS & Governança):**
   - Job CI headless browser real (Playwright / Flutter Web), testes de concorrência/migração extrema e *clock skew*, benchmarks de performance documentados e revisão formal de acessibilidade/LGPD/licenças.

---

## 2. Diagnóstico Real Baseado em `coverage/lcov.info` (Master `1554d2e`)

| Métrica | Atual | Alvo Fase 1 | Principais Lacunas Medidas |
|---|---:|---:|---|
| **Crypto/Guard** | `93.77%` (`1054/1124`) | `>= 95%` | `recovery_key_store.dart` (`18`), `web_key_persistence.dart` (`16`), `encrypted_media_transfer.dart` (`9`), `sync_owner_guard.dart` (`9`) |
| **Sync Total** | `71.70%` (`3701/5162`) | `>= 90%` | `supabase_sync_service.dart` (`1253` uncov), `sync_conflict_resolver.dart` (`43`), `realtime_sync_notifier.dart` (`37`), `media_bytes_io.dart` (`25`), `e2ee_local_backfill.dart` (`9`) |
| **Domain** | `73.60%` (`8032/10913`) | `>= 80%` | `google_calendar_provider.dart` (`314`), `backup_service.dart` (`360`), `repository.dart` (`272`), `app_locale_strings.dart` (`143`), `offline_geocoding_service.dart` (`93`), `mbtiles_native.dart` (`93`), `offline_map_package_manager.dart` (`67`), `calendar_sync_coordinator.dart` (`58`), `apple_eventkit_provider.dart` (`57`), `update_checker_service.dart` (`48`), `biometric_auth_service.dart` (`35`), `geolocation_stub.dart` (`35`), `landmark_manager.dart` (`53`) |

---

## 3. Arquivos Planejados para Esta PR

| Arquivo | Mudança | Justificativa |
|---|---|---|
| `lib/appointments/google_calendar_provider.dart` | Injeção opcional `http.Client? httpClient` em `_AuthenticatedClient` / construtor (`@visibleForTesting`) | Permite testar OAuth/Calendar REST API (`listCalendars`, `pull`, `push`, `410 syncToken`) sem rede externa mantendo comportamento idêntico em produção. |
| `test/sync/sync_service_tables_and_media_coverage_test.dart` | Testes round-trip E2EE para todas as tabelas, mídias cifradas, conflitos em lote, `RealtimeSyncNotifier`, `E2eeLocalBackfill`, `MediaBytes`, `WebKeyPersistence`, `RecoveryKeyStore`, `SyncPrivacyPolicy`, `NativeAuthCallback` | Cobre >90% de `lib/sync/` e cria rede de segurança para a modularização da Fase 2. |
| `test/appointments/google_and_apple_calendar_coverage_test.dart` | Cobertura completa de `GoogleCalendarProvider`, `AppleEventKitProvider` (simulando `TargetPlatform.iOS`) e `CalendarSyncCoordinator` | Elimina gaps de calendário (314 + 57 + 58 linhas). |
| `test/domain/domain_core_backup_repository_coverage_test.dart` | Cobertura de `AppLocaleStrings` (PT/EN/ES), `AppRepository`, `BackupService`, `UpdateCheckerService` e `BiometricAuthService` | Cobre gaps reais de domínio (`>700` linhas). |
| `test/territory/territory_domain_coverage_test.dart` | Cobertura de `OfflineGeocodingService`, `OfflineMapPackageManager`, `MBTilesNative` e `GeolocationHelper` | Cobre mapas/geocodificação/GPS nativo offline. |
| `tool/ci_coverage_check.py` & `.github/workflows/ci.yml` | Flags `--enforce-domain-min` e `--enforce-sync-min` no script e step do workflow `test_and_lint` | Impede regressão futura de cobertura automaticamente no CI. |

---

## 4. Segurança, Multiplataforma & Riscos
- **Web Safety / Conditional Imports:** nenhuma importação indevida de `dart:io` ou `sqlite3` fora dos stubs/conditional imports já existentes.
- **E2EE Flag:** `ENABLE_E2EE_SYNC` permanece `defaultValue: false`.
- **SQLite Lock no Windows CI:** todo `AppDatabase` e `MBTilesNative` aberto em teste será fechado em `tearDown`/`dispose()`.
- **CI Workflows (`.github/**`):** nenhuma alteração de `paths-ignore` raiz; sintaxe YAML validada com `yaml.safe_load`.

---

## 5. Resultados Finais Pós-Edição & Correções Reais Encontradas

### Bugs Reais Corrigidos Durante a Caracterização da Fase 1
1. `lib/sync/supabase_sync_service.dart` (`_coerceBool` + normalização ISO de datas em `_prepareEntryMap`):
   - **Problema:** `tasks.isRecurring` e `knowledge_notes.isPinned` falhavam com `type 'int' is not a subtype of type 'bool'` ao desserializar registros com `0`/`1` provenientes do SQLite/payload JSON; datas de `tasks` (`startDate`, `dueDate`, `scheduledAt`, `completedAt`) também podiam chegar em formatos heterogêneos.
   - **Correção:** conversão segura via `_coerceBool` e coerção ISO determinística no round-trip E2EE.
2. `lib/sync/sync_conflict_resolver.dart` (`tryAdditiveInsertMerge`):
   - **Problema:** quando um dispositivo tinha valor vazio/default (`'[]'`, `'{}'`, `''`) e o dispositivo remoto omitia o campo (`null`), `valuesEqualNormalized` retornava `false` e caía no ramo de conflito em vez de ignorar dois lados vazios.
   - **Correção:** adicionado `if (lEmpty && rEmpty) continue;` antes dos ramos de conflito não vazio, eliminando falsos conflitos em inserções concorrentes com defaults SQLite.

### Cobertura Medida (`lcov.info` pós-edição final)

| Métrica | Baseline (`master` `1554d2e`) | Fase 1 Medido (`task-5356`) | Gate CI Aplicado |
|---|---:|---:|:---:|
| **Domain coverage** | `73.60%` (`8032/10913`) | **`82.04%` (`8955/10916`)** | `>= 80%` |
| **Sync total coverage** | `71.70%` (`3701/5162`) | **`90.98%` (`4713/5180`)** | `>= 90%` |
| **Crypto/Guard coverage** | `93.77%` (`1054/1124`) | **`96.80%` (`1088/1124`)** | `>= 95%` |
| **Overall coverage** | — | **`54.05%` (`50363/93178`)** | Informative |

### Evidências de Verificação
- **Suíte Completa (`flutter test --no-pub --coverage`):** **1.907 testes aprovados**, **0 falhas**, **1 skip pré-existente** (`test/territory/sai_real_package_test.dart` — requer pacote regional gerado no CI).
- **Gate CI (`python tool/ci_coverage_check.py coverage/lcov.info --enforce-domain-min=80 --enforce-sync-min=90 --enforce-crypto-min=95`):** exit code **0**.
- **Análise Estática & Formatação (`.\tool\pre_push.ps1`):** `dart format` (`522` arquivos, `0` alterações) e `flutter analyze` (`No issues found!`) com exit code **0**.
- **Validação YAML (`.github/**/*.yml`):** `YAML OK` via `yaml.safe_load`.
- **Contratos SQL PGlite (`test/sql/*.mjs`):** todos os 6 arquivos (`experimental_encrypted_records_test.mjs`, `experimental_recovery_vault_test.mjs`, `production_e2ee_test.mjs`, `reconcile_and_scan_test.mjs`, `revoke_legacy_sync_upsert_test.mjs`, `sync_compare_and_swap_test.mjs`) **aprovados**.
- **Build Web Release (`flutter build web --release --no-pub --dart-define=ENABLE_E2EE_SYNC=true`):** aprovado (`Wasm dry run succeeded`, `Built build\web`).

---

## 6. Scorecard FAES Fase 1

| Dimensão | Peso | Nota | Ponderada | Justificativa Objetiva |
|---|:---:|:---:|:---:|---|
| 1. Correção Funcional & Jornada | 15% | 9.9 | 1.485 | Round-trip completo nas 29 entidades + 5 tipos de mídia E2EE e legado; 2 bugs reais de sync corrigidos. |
| 2. Integridade de Dados & Recuperação | 15% | 9.9 | 1.485 | Round-trip Backup v2/v3 INSERT+UPDATE com hash SHA-256 de áudio Ticuna e mídias em disco verificado. |
| 3. Segurança, Privacidade & Isolamento | 15% | 9.9 | 1.485 | `Crypto/Guard` elevado para **96.80%** (`>= 95%` no CI); `ENABLE_E2EE_SYNC` mantido `defaultValue: false`. |
| 4. Offline-First & Sync Seguro | 12% | 9.9 | 1.188 | `Sync total` em **90.98%** (`>= 90%` no CI), CAS merge 3-vias, rollbacks e contratos SQL PGlite verdes. |
| 5. Arquitetura & Manutenibilidade | 10% | 9.1 | 0.910 | Suíte de caracterização completa pronta; modularização dos monolitos planejada explicitamente para Fase 2. |
| 6. UX Mobile & Acessibilidade | 10% | 9.8 | 0.980 | Sem regressão de UI (`test/ui` + `test/widget_test.dart` aprovados na suíte completa). |
| 7. Testes & Evidência de Regressão | 10% | 9.9 | 0.990 | 1.907 testes aprovados, `Domain` 82.04% e gates automáticos no CI bloqueiam regressões. |
| 8. Desempenho & Eficiência | 5% | 9.6 | 0.480 | Build Web release e Wasm dry-run sem erros; benchmarks dedicados planejados para Fase 3. |
| 9. Documentação & Operabilidade | 4% | 9.9 | 0.396 | Assessment, scorecard, roadmap Fase 2/3 e evidências completas registradas. |
| 10. Release, CI/CD & Reprodutibilidade | 4% | 9.9 | 0.396 | Gates `--enforce-domain-min=80 --enforce-sync-min=90 --enforce-crypto-min=95` ativos no CI; pre-push OK. |
| **Total Ponderado Fase 1** | **100%** | — | **9.80 / 10.0** | **APPROVED (>= 9.7/10, mínima dimensão 9.1 >= 9.0, 0 P0/P1)** |

- **Rollback:** `git revert <commit-da-fase-1>` restaura exatamente `master` (`1554d2e`).
