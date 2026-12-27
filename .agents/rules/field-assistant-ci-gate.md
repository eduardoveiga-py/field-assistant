---
trigger: always_on
description: Regras obrigatórias de governança, CI, multiplataforma Web/iOS/Windows e workflow para todas as sessões de desenvolvimento no repositório field-assistant.
---

# Field Assistant CI Gate & Always-On Rules

Estas regras são de cumprimento obrigatório para o assistente em **toda e qualquer sessão** de desenvolvimento, manutenção, refatoração e auditoria no repositório `field-assistant`.

## Diretrizes Mandatórias de Sessão

1. **Leitura de Governança:**
   - Ler `AGENTS.md` antes de planejar alterações no repositório.

2. **Consulta a Especialistas (Skills):**
   - Consultar `.agents/skills/` sempre que a tarefa envolver:
     - Motor de mapas offline: `.agents/skills/map-engine-architect/SKILL.md`
     - Compatibilidade iOS e arquitetura offline-first: `.agents/skills/ios-offline-first-qa/SKILL.md`
     - Validação e preparação de Pull Request: `.agents/skills/flutter-pre-pr-gate/SKILL.md`
     - Criação de branches, alteração de `.github/**` e prevenção de regressões: `.agents/skills/github-pr-guardian/SKILL.md`

3. **Planejamento Prévio de Arquivos:**
   - Planejar brevemente os arquivos que serão tocados antes de iniciar as edições no código.

4. **Multiplataforma e Web-Safety (Conditional Imports):**
   - Nunca importar `dart:io` ou `package:sqlite3/sqlite3.dart` sem *conditional import* (`*_io.dart` / `*_web.dart`) em código alcançável pela Web.

5. **Feature Flag E2EE (Defesa em Profundidade):**
   - Manter `ENABLE_E2EE_SYNC` com `defaultValue: false` no código-fonte (ativação exclusiva via `--dart-define` no workflow).

6. **Desalocação de Recursos SQLite (Windows CI):**
   - Sempre fechar conexões SQLite (`db.close()` / `db.dispose()`) em métodos `stop()` e `dispose()` para evitar bloqueios de arquivo (file lock) no CI Windows.

7. **Validação Pré-Push / Pré-PR:**
   - Nunca fazer `git push` nem abrir PR sem antes executar `.\tool\pre_push.ps1` e `flutter test` do módulo alterado com exit code 0.
   - **Testes de regressão cruzada (UI compartilhada):** Sempre que alterar uma tela existente com abas, menus ou `SegmentedButton` (ex.: `HourglassTerritoriesTab`, `InboxScreen`, `CongregationAccountsTab`), procurar todos os testes em `test/` que citam a tela ou rótulo alterado (`Select-String -Path "test\**\*.dart" -Pattern "<ClasseOuRótulo>"`) e executá-los localmente antes do push.
   - **Prevenção de corte horizontal em `800×600`:** Ao adicionar segmentos a um `SegmentedButton` ou `TabBar` dentro de `SingleChildScrollView`, manter layout compacto (`showSelectedIcon: false`, `VisualDensity.compact`) para evitar empurrar abas vizinhas para fora da área clicável.
   - Em widget tests que tocam abas/botões dentro de barra rolável, sempre chamar `await tester.ensureVisible(finder)` antes de `tester.tap(finder)` e **nunca** ignorar avisos de `warnIfMissed`.

8. **Governança de Branches, PRs e `.github/**` (`github-pr-guardian`):**
   - Consultar a skill `github-pr-guardian` antes de criar qualquer branch, alterar `.github/**` ou abrir PR.
   - Rodar `gh pr list --state open --json number,title,files` no início de cada tarefa para prevenir conflitos entre PRs paralelos.
   - Validar sintaxe YAML de `.github/**/*.yml` sempre que houver alteração em workflows ou Dependabot.

9. **Proibição de `catch` Silencioso em Redes, Sincronização e Autenticação:**
   - Proibir `catch` silencioso em fluxos de rede/sync/auth voltados ao usuário; nunca usar `catch (_) {}` vazio sem registrar, acumular e expor os erros de forma clara na interface.

10. **Padrão de Criação de Artefatos de Teste e Canais BETA no GitHub Actions:**
   - Sempre que concluir validações locais (`.\tool\pre_push.ps1` + `flutter test` do módulo alterado) e enviar alterações de teste ao GitHub (commit/push em PR ou branch de trabalho, sem cortar release oficial `v*`), **disparar por padrão** o workflow completo com artefatos multiplataforma, preview PWA no GitHub Pages e canal alternativo BETA do IPA (ícone BETA distinto), sem perguntar antes:
     ```powershell
     gh workflow run ci.yml --ref <branch> -f build_native_platforms=true -f deploy_pages_preview=true -f publish_beta_ipa=true
     ```
   - Confirmar que a execução entrou em fila/andamento (`gh run list --workflow ci.yml --branch <branch> --limit 3`) e informar ao usuário:
     - O ID/link da execução para download dos artefatos de teste (Web, Android APK, iOS IPA, Windows, Linux e macOS);
     - A URL do PWA BETA publicado no GitHub Pages (`https://eduardoveiga-py.github.io/field-assistant/`); e
     - Os links alternativos do canal IPA BETA (`beta-test` pre-release: `apps-beta.json` e `app-beta-unsigned.ipa`).
