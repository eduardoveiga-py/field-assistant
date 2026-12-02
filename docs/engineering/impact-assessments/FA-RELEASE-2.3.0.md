# Impact Assessment — FA-RELEASE-2.3.0

- **Task ID:** `FA-RELEASE-2.3.0`
- **Data:** `2026-12-01`
- **Branch:** `chore/release-2.3.0` (criada a partir de `master` em `ad74e36`)
- **Versão Anterior:** `2.2.0+16` (tag `v2.2.0` em `a468e0d`, `2026-11-27`)
- **Versão Alvo:** `2.3.0+17` (tag `v2.3.0`, `2026-12-01`)
- **PR Relacionado:** Encerramento do draft automático `#42` (`release-please`) e consolidação completa em PR dedicado a partir de `chore/release-2.3.0`.

---

## 1. Escopo e Jornada do Usuário Afetada

Esta entrega consolida para uso em produção todas as evoluções integradas na `master` desde `v2.2.0` (`a468e0d` até `ad74e36`) e publica os artefatos oficiais multiplataforma via `.github/workflows/ci.yml`:

- **Web PWA (`deploy_web_pages`):** Desbloqueio automático da sessão E2EE Web via chave não exportável no IndexedDB (`FA-PWA-AUTO-UNLOCK`, `#77`), zoom/GPS no mapa PWA (`#73`), responsividade em `320px @ 2.0x` + headers acessíveis (`#76`), bloqueado em CI pelo teste real em Chromium (`tool/web_e2e_test.mjs`).
- **Mobile & Desktop (`publish_release`):** Android APK (`arm64-v8a` e universal), iOS unsigned IPA + `apps.json` atualizado para LiveContainer/SideStore/AltStore, Windows x64, Linux x64, macOS, mapa `.mbtiles` (Alto Solimões) e `SHA256SUMS.txt`.
- **Confiabilidade, Arquitetura e Cobertura:** Auto-reparo de fila/conflitos de sincronização (`#73`), modularização de serviços e telas críticas (`#75`), gates de cobertura (`Domain >= 80%`, `Sync >= 90%`, `Crypto/Guard >= 95%`, `#74`), testes extremos de durabilidade `TC-DUR-01..05` (`#76`, `#78`) e documentação operacional/LGPD/licenças (`#76`).
- **Itens Explicitamente Fora de Escopo (Gaveta):** Alterações de cache/quota no Supabase e transferência local P2P de anexos PWA -> iPad foram deixadas fora desta release por decisão do proprietário para evitar qualquer alteração no protocolo de sincronização nesta entrada em produção.

---

## 2. Análise de Impacto e Invariantes

| Invariante FAES | Avaliação para `2.3.0+17` |
|---|---|
| **Offline-First & Dados do Usuário** | Nenhum schema Drift, migração destrutiva ou fluxo de sincronização alterado; zero risco de perda/recriação de dados locais ou remotos. |
| **Consistência de Versão CI (`version_consistency`)** | `pubspec.yaml` (`2.3.0+17`), `lib/core/app_version.dart` (`'2.3.0'`, `17`, `'2026-12-01'`), `.release-please-manifest.json` (`2.3.0`), `apps.json` (`2.3.0`, URLs `@v2.3.0` sem `@master`/`@main`) e tag `v2.3.0` alinhados. |
| **E2EE `defaultValue: false`** | Inalterado em código-fonte; pipelines de build continuam injetando `--dart-define=ENABLE_E2EE_SYNC=true`. |
| **Isolamento de Testes & Guardrails** | `app_version_and_updater_test.dart` e `tier1_feature_coverage_test.dart` atualizados para refletir `2.3.0+17` e `2026-12-01` sem relaxar nenhuma asserção. |
| **Gate A (Hardware Físico Apple)** | **Deferido com autorização do proprietário (Opção 1)** neste host Windows; compilação Swift/iOS sem assinatura e geração do IPA seguem executadas no runner `macos-latest` do GitHub Actions (`ios_build_check` e `publish_release`). |

---

## 3. Arquivos Planejados para Alteração

1. `pubspec.yaml` (`version: 2.3.0+17`)
2. `.release-please-manifest.json` (`".": "2.3.0"`)
3. `lib/core/app_version.dart` (`version`, `buildNumber`, `releaseDate`)
4. `apps.json` (`version`, `versionDate`, `downloadURL`, `@v2.3.0`, descrição de lançamento e tamanho real `25877545` do IPA histórico `2.2.0`)
5. `CHANGELOG.md`, `README.md`, `release_notes_v2.3.0.md`
6. `test/core/app_version_and_updater_test.dart`, `test/e2e_suite/tiers/tier1_feature_coverage_test.dart`
7. `docs/engineering/impact-assessments/FA-RELEASE-2.3.0.md`, `docs/engineering/FAES_FINAL_SCORE.md`, `docs/engineering/PRODUCTION_READINESS.md`, `docs/engineering/RELEASE_READINESS.md`

---

## 4. Plano de Verificação e Critério de Rollback

- **Verificação Local Obrigatória (pós-edição):**
  1. `.\tool\pre_push.ps1` (exit `0`)
  2. `flutter test --no-pub --coverage --reporter compact` (`0` falhas)
  3. `python tool/ci_coverage_check.py coverage/lcov.info --enforce-domain-min=80 --enforce-sync-min=90 --enforce-crypto-min=95`
  4. `flutter build web --release --no-pub --dart-define=ENABLE_E2EE_SYNC=true` + `node tool/web_e2e_test.mjs build/web`
- **Verificação Remota Obrigatória (CI/CD):**
  - Todos os checks exigidos pelo ruleset `Protect master` no PR da branch `chore/release-2.3.0`.
  - Após merge e tag `v2.3.0`, validar conclusão com sucesso de `publish_release` (todas as plataformas + `apps.json` + `.mbtiles` + `SHA256SUMS.txt`) e `deploy_web_pages`.
- **Plano de Rollback:**
  - Antes do merge: fechar o PR e deletar a branch `chore/release-2.3.0`.
  - Pós-merge/tag: reverter o commit do PR em `master`, remover a GitHub Release e a tag remota `v2.3.0` (`gh release delete v2.3.0 --yes` e `git push origin :refs/tags/v2.3.0`), mantendo `v2.2.0` como release ativa.

---

## 5. Evidências Medidas Localmente (Pré-PR — `chore/release-2.3.0`)

- **`.\tool\pre_push.ps1`:** `Formatted 560 files (0 changed)`, `flutter analyze` `No issues found!`, exit code `0`.
- **`flutter test --no-pub --coverage --reporter compact`:** `1.922 passed`, `1 skipped` (`All other tests passed!`), exit code `0`.
- **`python tool/ci_coverage_check.py coverage/lcov.info --enforce-domain-min=80 --enforce-sync-min=90 --enforce-crypto-min=95`:**
  - Overall: `50617/93204` (`54.31%`)
  - Domain: `8962/10917` (`82.09%`, meta `>= 80%`)
  - Sync: `4765/5236` (`91.00%`, meta `>= 90%`)
  - Crypto/Guard: `1101/1136` (`96.92%`, meta `>= 95%`)
- **`flutter build web --release --no-pub --dart-define=ENABLE_E2EE_SYNC=true`:** `Built build\web`, exit code `0`.
- **`node tool/web_e2e_test.mjs build/web`:** `PASS: Real Chromium Web E2E verified ... (60 semantic nodes after reload, strict CSP intact, offline boot + Estudos navigation + clean reload, 0 errors)`, exit code `0`.
