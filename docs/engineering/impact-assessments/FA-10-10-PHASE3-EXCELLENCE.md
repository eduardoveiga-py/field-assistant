# Impact Assessment & Design — FAES 10/10 Fase 3 (Excelência Web E2E, Durabilidade, Benchmarks, Acessibilidade iOS & Governança)

- **Task ID:** `FA-10-10-PHASE3-EXCELLENCE`
- **Branch:** `feat/faes-phase3-excellence` (baseada em `master` `c6e40c4`)
- **Governance:** `AGENTS.md`, `.agents/rules/field-assistant-ci-gate.md`, `.agents/skills/field-assistant-engineering-standard/SKILL.md`, `.agents/skills/github-pr-guardian/SKILL.md`, `.agents/skills/flutter-pre-pr-gate/SKILL.md`, `.agents/skills/ios-offline-first-qa/SKILL.md`, `.agents/skills/mobile-ux-accessibility/SKILL.md`

---

## 1. Objetivo & Escopo

Entregar a etapa final de excelência de engenharia (Fase 3 do roadmap `FAES 10/10`) fechando todas as lacunas restantes identificadas nas fases anteriores com evidências reais e auditáveis:

1. **E2E Real em Navegador Web PWA (`tool/web_e2e_test.mjs` + `.github/workflows/ci.yml`):**
   - Servidor loopback seguro em `127.0.0.1` servindo o artefato compilado `build/web` em `/field-assistant/` (com validação estrita contra *path traversal* e tipos MIME `application/wasm`).
   - Execução em Chromium headless via Playwright validando: HTTP 200 de `index.html`, `manifest.json`, `sqlite3.wasm`, `drift_worker.js` e `flutter_bootstrap.js`; montagem real do motor Flutter Web e ativação da árvore semântica (`flt-semantics`); clique real em **"Continuar em Modo Offline (Sem Conta)"**; navegação real entre abas do `MainNavigationShell`; prova de saúde de persistência Drift Web sem `FatalPersistenceScreen`; recarregamento da página preservando execução limpa com zero `pageerror` / zero `console.error`.
   - Integração no CI (`.github/workflows/ci.yml`) com job `web_browser_e2e` (`needs: [ build_web ]`), bloqueando `deploy_web_pages` caso o navegador headless falhe, mantendo sintaxe aprovada no `actionlint` e conformidade com `CodeQL` (`javascript-typescript` / `actions`).
2. **Durabilidade Extrema, Concorrência & Clock Skew (`test/sync/sync_extreme_durability_test.dart`):**
   - Mutações concorrentes simultâneas multi-dispositivo na mesma entidade com preservação CAS e detecção explícita de conflito sem perda silenciosa.
   - *Clock skew* extremo (`+24h` futuro e `-24h` passado entre dispositivos) validando integridade monotônica (`server_seq` / revisão / reconciliação).
   - Falhas transitórias de mídia E2EE (HTTP `404`/`500`) com gravação de pendências (`pending_*_download_*`), recuperação idempotente via `retryPendingMediaDownloads()` e rollback transacional seguro no restore de backup corrompido.
3. **Benchmarks Reprodutíveis Documentados (`test/perf/synthetic_dataset_benchmark_test.dart` + `docs/engineering/PERFORMANCE_BENCHMARKS.md`):**
   - Expansão e execução medida dos benchmarks em dataset sintético: inserção em lote/consulta de 5.000 contatos, 1.000 compromissos por intervalo, normalização/busca FTS5 multilíngue (Português + Ticuna), roteamento offline A* em grafo sintético, coalescimento de fila de sincronização (`N=200`) e derivação PBKDF2 / staging de backup v3.
4. **Acessibilidade iOS/iPadOS, Prevenção de Overflow `<375pt` & Documentação Legal/Operacional:**
   - Componente compartilhado `lib/ui/widgets/adaptive_app_bar_title.dart` (`Semantics(header: true)` + `FittedBox(scaleDown)`) aplicado às telas secundárias com título `Text(...)` simples na `AppBar`.
   - Ampliação de `test/ui/accessibility_semantics_test.dart` cobrindo viewport `320px` + `TextScaler.linear(2.0)` + `Semantics(header: true)`.
   - Atualização honesta de documentação com números e evidências reproduzíveis: `docs/legal/THIRD_PARTY_LICENSES.md`, `docs/operations/RECOVERY_RUNBOOK.md`, `docs/privacy/LGPD_COMPLIANCE.md`, `docs/engineering/PRODUCTION_READINESS.md` e `docs/engineering/FAES_FINAL_SCORE.md` (mantendo explicitamente marcado como **DEFERIDO em hardware físico Apple** o Gate A até execução em iPhone/iPad reais).

---

## 2. Riscos & Mitigações

| Risco | Impacto | Mitigação |
|---|---|---|
| Flakiness de Flutter Web CanvasKit/Skwasm ou timeout no Chromium headless | Médio | Esperar `flutter-view` + ativação explícita de acessibilidade com timeouts folgados e diagnósticos detalhados de rede/console; evitar seletores dependentes de coordenadas fixas. |
| Alertas do `actionlint` ou `CodeQL (javascript-typescript)` em workflow ou `.mjs` | Alto | Manter actions fixadas por SHA idênticos ao restante do `ci.yml`, sanitizar caminhos no servidor estático (`path.resolve` + prefix check `path.sep`) e validar YAML localmente + no CI. |
| Quebra de testes existentes por mudança de texto/árvore de `AppBar` | Baixo | `AdaptiveAppBarTitle` preserva exatamente o mesmo `Text(title)` filho dentro de `Semantics(header: true, child: FittedBox(...))`; `find.text(...)` e `find.bySemanticsLabel(...)` continuam funcionando integralmente. |
| Falsa aprovação em hardware físico Apple não conectado | Alto | Seguir estritamente a regra FAES fail-closed: diferenciar de modo explícito o que foi verificado em simulação/Linux/Web headless/unitários do Gate A físico em dispositivo Apple real. |

---

## 3. Verificação Obrigatória (Pré-Merge)

1. `.\tool\pre_push.ps1` (`dart format` + `flutter analyze` com 0 issues).
2. `flutter build web --release --no-pub --dart-define=ENABLE_E2EE_SYNC=true` + `node tool/web_e2e_test.mjs build/web` passando em navegador Chromium real local.
3. Testes PGlite (`node test/sql/*.mjs`) e script YAML/`.github` check.
4. Suíte completa + cobertura bloqueante (`flutter test --no-pub --coverage` + `python tool/ci_coverage_check.py coverage/lcov.info --enforce-domain-min=80 --enforce-sync-min=90 --enforce-crypto-min=95`).
5. Todos os checks do GitHub Actions (incluindo o novo `Web Browser E2E (Playwright Chromium)` e `Lint GitHub Actions Workflows`) 100% verdes antes de mergear.

---

## 4. Resultados Medidos & Evidências (Pré-Merge)

- **YAML `.github/**/*.yml`:** `YAML OK: 15 files`.
- **Pre-push Gate (`.\tool\pre_push.ps1`):** `560` arquivos formatados (`0 changed`), `flutter analyze` `No issues found!`.
- **Web Build + Chromium Headless E2E:** `Wasm dry run succeeded`, `√ Built build\web`; `node tool/web_e2e_test.mjs build/web` -> `PASS: Real Chromium Web E2E verified` (`9 semantic nodes after reload`, CSP sem `'unsafe-eval'`, boot offline + Estudos + reload limpo, `0 errors`).
- **Acessibilidade & iOS/iPadOS Adaptativo (`5` suítes):** `28/28` testes aprovados após correção de 4 pontos de overflow em `320px @ 2.0x` (`studies_screen.dart`, `people_screen.dart`, `activities_screen.dart`, `trash_screen.dart`).
- **Suíte Completa (`flutter test --no-pub --coverage --reporter compact`):** `1.916` aprovados, `1` ignorado pré-existente (`test/territory/sai_real_package_test.dart`, exige `.mbtiles` local), `0` falhas.
- **Gates de Cobertura (`ci_coverage_check.py`):** Overall `50.515/93.200` (`54,20%`), Domain `8.962/10.917` (`82,09%`), Sync `4.752/5.224` (`90,96%`), Crypto/Guard `1.088/1.124` (`96,80%`).
- **Gate A (Hardware Físico Apple):** Explicitamente mantido como **DEFERIDO** neste ambiente Windows sem dispositivo Apple conectado.
