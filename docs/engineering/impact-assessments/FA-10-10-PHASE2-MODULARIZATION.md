# Impact Assessment & Design — FAES 10/10 Fase 2 (Modularização Arquitetural)

- **Task ID:** `FA-10-10-PHASE2-MODULARIZATION`
- **Branch:** `refactor/faes-phase2-modularization` (baseada em `master` `c618273`)
- **Governance:** `AGENTS.md`, `.agents/rules/field-assistant-ci-gate.md`, `.agents/skills/field-assistant-engineering-standard/SKILL.md`, `.agents/skills/github-pr-guardian/SKILL.md`, `.agents/skills/flutter-pre-pr-gate/SKILL.md`, `.agents/skills/map-engine-architect/SKILL.md`, `.agents/skills/ios-offline-first-qa/SKILL.md`, `.agents/skills/flutter-drift-architecture/SKILL.md`

---

## 1. Objetivo & Escopo

Desmembrar os 7 módulos monolíticos prioritários identificados no roadmap FAES 10/10 em arquivos coesos, testáveis e de baixa complexidade cognitiva, **sem alterar contratos públicos, fluxos offline-first, segurança E2EE/isolamento de contas, compatibilidade Web PWA ou regras de negócio** protegidas pela Fase 1 (`Domain >= 80%`, `Sync >= 90%`, `Crypto/Guard >= 95%`).

### Inventário Baseline (branch `master` `c618273`)

| Arquivo-alvo | Linhas (Baseline) | Meta de Decomposição |
|---|---:|---|
| `lib/sync/supabase_sync_service.dart` | 6.255 | Fachada principal (~450-550 linhas) + módulos coesos em `lib/sync/` (`<= ~900` linhas cada) |
| `lib/database/repository.dart` | 2.034 | Base/fachada `AppRepository` (~180 linhas) + mixins de domínio em `lib/database/domains/` (`<= ~650` linhas cada) |
| `lib/ui/screens/settings/settings_integration_cards.dart` | 3.129 | Divisão por integração (`settings_general_cards`, `settings_supabase_card`, `settings_email_accounts_card`, `settings_email_legacy_cards`, `settings_email_contacts_card`) |
| `lib/ui/screens/contacts_map/contacts_map_canvas.dart` | 2.120 | Divisão entre canvas/gestos (`contacts_map_canvas.dart`), overlays/controles (`contacts_map_controls_overlay.dart`) e pins (`contacts_map_pins.dart`) |
| `lib/ui/screens/contacts_map_screen.dart` | 2.057 | Screen/state shell + câmera/matemática (`contacts_map_camera.dart`) + navegação/GPS/modais (`contacts_map_navigation_and_gps.dart`) |
| `lib/ui/screens/inbox_screen.dart` | 8.407 | Shell/state + módulos de Capturas, JW Mail, Hub Restrito, Conversão/Exportação, Leitor/Ações de E-mail, Composer/Contatos, Mutações e BodyViewer em `lib/ui/screens/inbox/` |
| `lib/ui/screens/picture_bank_screen.dart` | 1.135 | Tela principal (`picture_bank_screen.dart` ~480 linhas) + `picture_detail_viewer_screen.dart` + `picture_editor_sheet.dart` em `lib/ui/screens/picture_bank/` |

---

## 2. Mapeamento da Jornada do Usuário & Dependências

1. **Sincronização Offline-First & E2EE (`SupabaseSyncService` + `AppRepository`):**
   - Mutação local via `AppRepository` -> grava entidade e `SyncQueue` na mesma transação Drift -> `SupabaseSyncService.sync()` coalescing + pull + push (E2EE ou legado com `SyncPrivacyPolicy` Web/E2EE gate) + sincronização de mídias criptografadas/legadas + detecção/reconciliação de conflitos -> atualização reativa da UI.
   - **Dependência de Cobertura CI:** `tool/ci_coverage_check.py` agrega `lib/sync/` (`>= 90%`) e `lib/database/` (`>= 80%`). Todos os arquivos extraídos de Sync permanecem em `lib/sync/` e os de Repository em `lib/database/domains/` (preservando os pesos e metas do CI).
2. **Ajustes & Contas (`SettingsScreen` + `settings_integration_cards.dart`):**
   - Idioma, atualização com verificação SHA-256, configuração Supabase/E2EE/Backup/Recuperação, provedores de e-mail (OAuth Gmail/Microsoft, JW IMAP, Exchange) e Gestão de Contatos de E-mail.
3. **Mapa de Territórios & Contatos (`ContactsMapScreen` + `ContactsMapCanvas`):**
   - Inicialização GPS/cache PWA & nativo, renderização MapLibre vetorial / Raster MBTiles-PMTiles, gestos multi-touch (sem `setState` durante pinch `>= 2` dedos e sem `ValueKey` instável em `MapLibreMap`), cluster/pins de contatos e pontos de referência, busca offline FTS5, cálculo de rotas A* e roteamento externo.
4. **Inbox, JW Mail & Banco de Gravuras (`InboxScreen` + `PictureBankScreen`):**
   - Capturas rápidas/áudio, leitura e ações em lote de e-mails com isolamento multi-conta, barra de ações compacta, composer rico com anexos/referências/autocompletar de contatos, conversões para Tarefa/Pesquisa/Nota/Pergunta, e grid/menu 3-pontos/editor/zoom de Gravuras.

---

## 3. Análise de Impacto, Riscos & Mitigações

| Risco | Impacto | Mitigação |
|---|---|---|
| Quebra de assinaturas públicas / `@visibleForTesting` / tipos em testes ou callers | Médio | Manter exatamente os mesmos nomes de classes públicas (`SupabaseSyncService`, `AppRepository`, `SettingsScreen`, `ContactsMapScreen`, `InboxScreen`, `PictureBankScreen`, `PictureDetailViewerScreen`), construtores, métodos estáticos e visibilidade usando `part` / mixins de biblioteca / delegação fina. |
| Violação de regras Web-safe (`dart:io` ou `sqlite3` alcançável pela Web) | Alto | Nenhum novo import direto de `dart:io` ou `sqlite3`; preservar conditional imports e validar `flutter build web --release --no-pub --dart-define=ENABLE_E2EE_SYNC=true`. |
| Regressão de gestos/zoom/GPS PWA ou MapLibre durante extração do Canvas do Mapa | Alto | Extrair sem alterar matemática de matriz, tolerâncias de pinch ou ciclo de vida do controller; validar toda a suíte `test/territory/` e `test/ui/ux_inbox_pictures_contacts_map_pwa_test.dart`. |
| Queda na porcentagem de cobertura por linhas duplicadas/boilerplate | Médio | Evitar proxies redundantes; extrair lógica pura e widgets coesos; medir `coverage/lcov.info` com `tool/ci_coverage_check.py --enforce-domain-min=80 --enforce-sync-min=90 --enforce-crypto-min=95`. |
| Conflito com PRs abertos | Baixo | Verificado via `gh pr list --state open --json number,title,files`: apenas PR `#42` (`release-please`) aberto, sem sobreposição de arquivos. |

---

## 4. Plano de Verificação Obrigatória (Pré-Merge)

1. Formatação e análise estática: `.\tool\pre_push.ps1` (`dart format --output=none --set-exit-if-changed lib test integration_test` + `flutter analyze`).
2. Checagem de compatibilidade Web: `flutter build web --release --no-pub --dart-define=ENABLE_E2EE_SYNC=true`.
3. Testes SQL PGlite: `node test/sql/*.mjs` (se scripts aplicáveis).
4. Suíte completa + cobertura bloqueante CI:
   - `flutter test --no-pub --coverage`
   - `python tool/ci_coverage_check.py coverage/lcov.info --enforce-domain-min=80 --enforce-sync-min=90 --enforce-crypto-min=95`
5. Todos os checks do GitHub Actions verdes no PR antes de qualquer merge.

---

## 5. Resultados Medidos & Evidências (Fase 2 Concluída)

### Redução de Complexidade por Módulo-Alvo

| Módulo Original | Antes | Depois (Principal) | Submódulos Extraídos |
|---|---:|---:|---|
| `lib/sync/supabase_sync_service.dart` | 6.255 | 790 (-87,4%) | `supabase_sync_payload_codec.dart` (687), `supabase_sync_local_store.dart` (866), `supabase_sync_legacy_media.dart` (924), `supabase_sync_conflict_reconciler.dart` (667), `supabase_sync_remote_applier.dart` (385), `supabase_sync_legacy_transport.dart` (808), `supabase_sync_e2ee_media.dart` (582), `supabase_sync_e2ee_transport.dart` (855) |
| `lib/database/repository.dart` | 2.034 | 87 (-95,7%) | `domains/people_visits_repository.dart` (446), `domains/studies_schedule_repository.dart` (700), `domains/sync_queue_repository.dart` (333), `domains/trash_and_maintenance_repository.dart` (495) |
| `lib/ui/screens/settings/settings_integration_cards.dart` | 3.129 | 274 (-91,2%) | `settings_supabase_card.dart` (756), `settings_email_accounts_card.dart` (650), `settings_email_signature_dialog.dart` (476), `settings_email_contacts_card.dart` (410), `settings_email_legacy_cards.dart` (578) |
| `lib/ui/screens/contacts_map/contacts_map_canvas.dart` | 2.120 | 885 (-58,3%) | `contacts_map_overlays.dart` (594), `contacts_map_pins.dart` (677) |
| `lib/ui/screens/contacts_map_screen.dart` | 2.057 | 978 (-52,5%) | `contacts_map_camera.dart` (373), `contacts_map_navigation_and_gps.dart` (723) |
| `lib/ui/screens/inbox_screen.dart` | 8.407 | 430 (-94,9%) | 13 submódulos em `lib/ui/screens/inbox/` (238 a 1.100 linhas: `inbox_sync_and_accounts`, `inbox_captures_tab`, `inbox_capture_cards`, `inbox_conversion_dialogs`, `inbox_export_and_helpers`, `inbox_jw_mail_tab`, `inbox_email_card`, `inbox_email_detail_pane`, `inbox_compose_sheet`, `inbox_compose_account_send`, `inbox_compose_legacy_send`, `inbox_email_mutations`, `inbox_email_body_view`) |
| `lib/ui/screens/picture_bank_screen.dart` | 1.135 | 534 (-53,0%) | `picture_detail_viewer_screen.dart` (293), `picture_editor_sheet.dart` (313) |

### Verificações Executadas na Branch

- `.\tool\pre_push.ps1`: **PASSOU** (`dart format` 558 arquivos 0 alterações; `flutter analyze` `No issues found!`).
- `flutter build web --release --no-pub --dart-define=ENABLE_E2EE_SYNC=true`: **PASSOU** (`Wasm dry run succeeded`, saída em `build/web`).
- `flutter test --no-pub --coverage --reporter compact`: **1.907 testes passaram, 0 falhas** (1 skip preexistente em `test/territory/sai_real_package_test.dart` por ausência do artifact `.mbtiles` opcional em workspace local).
- `python tool/ci_coverage_check.py coverage/lcov.info --enforce-domain-min=80 --enforce-sync-min=90 --enforce-crypto-min=95`: **PASSOU**:
  - Overall: `54.08%` (`50.385/93.170`)
  - Domain: `82.03%` (`8.955/10.917`)
  - Sync Total: `90.93%` (`4.750/5.224`)
  - Crypto/Guard: `96.80%` (`1.088/1.124`)

### FAES Quality Gate (Fase 2)

- Média ponderada >= 9,7/10, nenhuma dimensão < 9,0, zero pendências P0/P1 nesta PR; PR pronta para CI completa e squash-merge antes da Fase 3 (`FA-10-10-PHASE3-EXCELLENCE`).

