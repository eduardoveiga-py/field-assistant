# Impact Assessment & Architecture Design — Inbox Spacing, Picture Bank Menu, Contacts Management, Supabase Conflict Resolution & PWA Map Zoom/GPS

- **Task ID:** `FA-UX-SYNC-CONTACTS-MAP-FIXES`
- **Branch:** `fix/ux-sync-contacts-map-pwa` (baseada em `master` `a468e0d`)
- **Governance:** `AGENTS.md`, `.agents/rules/field-assistant-ci-gate.md`, `.agents/skills/field-assistant-engineering-standard/SKILL.md`, `.agents/skills/map-engine-architect/SKILL.md`, `.agents/skills/ios-offline-first-qa/SKILL.md`, `.agents/skills/offline-first-sync/SKILL.md`

---

## 1. Resumo dos Problemas Reportados & Evidências

1. **Inbox / Painel de Leitura de E-mail (`lib/ui/screens/inbox_screen.dart`):**
   - A barra inferior de ações (`Responder`, `Lida`, `Mover pasta`, `Excluir`, `Exportar`, `Virar Tarefa`, `Virar Pesquisa`) usa botões grandes em `Wrap` (`padding: symmetric(horizontal: 16, vertical: 10)`), quebrando em duas linhas (~112 px) e reduzindo a área visível do corpo do e-mail, somado a padding excessivo no cabeçalho e no container do corpo.
2. **Banco de Gravuras (`lib/ui/screens/picture_bank_screen.dart`):**
   - Os cards da grade não possuem menu de 3 pontos no canto superior direito e só permitem "Abrir gravura" ou "Excluir gravura" via `onLongPress` (ou entrando individualmente em `PictureDetailViewerScreen`), sem opção direta de **Editar** (legenda, tags, imagem/URL) e **Excluir** no card.
3. **Conflitos em Massa na Sincronização Supabase (`lib/sync/supabase_sync_service.dart`, `lib/sync/sync_engine.dart`, `lib/database/repository.dart`, `lib/ui/widgets/settings/sync_queue_management_sheet.dart`):**
   - 118 itens `inbox_entries • INSERT` presos em `conflict` bloqueiam 62 itens pendentes não relacionados.
   - `_valuesEqualNormalized` não compara JSON estruturalmente (`metadata`, `attachments`, `tags`) nem ignora carimbos voláteis de ingestão local (`retentionDate`, `retention_date`, `syncedAt`, `downloaded`, `localFilePath`, `rawEmlBase64`).
   - Quando dois dispositivos ingerem o mesmo e-mail (`email_*`), `_applyRemoteRecord` (`pendingOpName == 'INSERT'`) e `_processQueueE2ee` (falha de CAS em `INSERT`/`UPDATE`/`DELETE`) marcam conflito imediatamente sem tentar equivalência semântica, merge seguro de domínio ou merge 3-vias (`SyncEngine.mergeEntities`), e `_runSync` aborta toda a fila `pending` quando há qualquer conflito.
4. **Gerenciamento de Contatos de E-mail (`lib/ui/screens/settings/settings_integration_cards.dart`, `lib/ui/screens/email_contacts_screen.dart`, `lib/ui/screens/inbox_screen.dart`):**
   - Em **Configurações -> Registro de Contatos de E-mail**, cada contato mostra apenas o botão excluir (`Icons.delete_outline`), sem edição de nome/e-mail/tags e sem acesso rápido à tela completa `EmailContactsScreen`. Além disso, ao abrir `EmailContactsScreen` fora do seletor de composição (`onSelectEmail == null`), tocar em um item abre composição em vez de editar o contato.
5. **Zoom e Localização Inicial/GPS do Mapa na Web PWA (`lib/ui/screens/contacts_map/contacts_map_canvas.dart`, `lib/ui/screens/contacts_map_screen.dart`, `lib/territory/geolocation_web.dart`):**
   - **Zoom PWA:** `Listener.onPointerSignal` fica *fora* do `InteractiveViewer` (`trackpadScrollCausesScale: true`), sem registrar `GestureBinding.instance.pointerSignalResolver`, permitindo que o `InteractiveViewer` escale/desloque o `OverflowBox` internamente durante a janela de debounce (250ms), enquanto `_changeZoom` projeta `(viewerW/2 - dx) / scale` ignorando rotação e deslocamento do cursor/ponteiro — fazendo o mapa descentralizar e derivar para outra direção.
   - **GPS PWA:** `geolocation_web.dart` invoca `navigator.geolocation.getCurrentPosition(...)` sem `web.PositionOptions` (sem `enableHighAccuracy`, `timeout` ou fallback relaxado com `maximumAge`), sem diagnosticar contexto não-seguro/permissão negada, e `_fetchCurrentLocationAndUpdateCamera` pode falhar silenciosamente no boot deixando o mapa travado em `defaultLat/defaultLng`.

---

## 2. Plano de Arquivos & Arquitetura da Solução

| Área | Arquivos Afetados | Mudança Planejada |
| --- | --- | --- |
| **FA-1: Inbox UI** | `lib/ui/screens/inbox_screen.dart`, testes em `test/ui/` | Extrair `_buildEmailActionBar(...)` compacto (single-row `SingleChildScrollView` horizontal com botões compactos: Responder/Enviar, Lida, Mover, Tarefa, Pesquisa, Exportar, Excluir) para o painel dividido e modal de detalhes; reduzir paddings do cabeçalho e corpo de leitura. |
| **FA-2: Banco de Gravuras** | `lib/ui/screens/picture_bank_screen.dart`, `test/ui/` | Adicionar menu `PopupMenuButton<String>` (3 pontos `more_vert`) no canto superior direito de cada card com **Visualizar**, **Editar** e **Excluir**; generalizar `_showPictureEditorModal({PictureEntry? existing})` para criar/editar legenda, tags e imagem; incluir botão **Editar** também no visualizador `PictureDetailViewerScreen` e no `onLongPress`. |
| **FA-3: Sync & Conflitos** | `lib/sync/supabase_sync_service.dart`, `lib/sync/sync_engine.dart`, `lib/database/repository.dart`, `lib/ui/widgets/settings/sync_queue_management_sheet.dart`, testes em `test/sync/` | (a) Comparação canônica recursiva de JSON em `_valuesEqualNormalized` ignorando chaves voláteis de ingestão (`retentionDate`, `syncedAt`, `downloaded`, etc.); (b) Convergência idempotente e merge seguro para colisões de `INSERT`/`UPDATE` em `inbox_entries` e merge 3-vias (`SyncEngine.mergeEntities`) em falhas de CAS no `_processQueueE2ee` (e convergência limpa em `DELETE` já tombado remotamente); (c) Não travar o push de entidades saudáveis quando outra entidade está em conflito; (d) `reconcileResolvableConflicts()` automático antes do ciclo/desbloqueio para curar automaticamente os 118+ conflitos já existentes na fila do usuário; (e) Ações em lote no `SyncQueueManagementSheet` (`Auto-Resolver Inteligente`, `Manter Locais em Lote`, `Usar Nuvem em Lote`) com confirmação clara. |
| **FA-4: Contatos E-mail** | `lib/ui/screens/settings/settings_integration_cards.dart`, `lib/ui/screens/email_contacts_screen.dart`, `lib/ui/screens/inbox_screen.dart`, `test/ui/` | Restaurar edição completa de nome/apelido, e-mail e etiquetas (`EmailContactsManager.updateContact`) via toque no item e ícone `Icons.edit_outlined` em Configurações, exibir tags e busca rápida quando >5 contatos e botão para `EmailContactsScreen`; em `EmailContactsScreen`, abrir edição quando `onSelectEmail == null` com ação rápida de escrever/menu; reforçar atalho de Contatos na barra do JW Mail. |
| **FA-5: Mapa PWA Zoom & GPS** | `lib/territory/geolocation_web.dart`, `lib/territory/geolocation_stub.dart`, `lib/ui/screens/contacts_map_screen.dart`, `lib/ui/screens/contacts_map/contacts_map_canvas.dart`, `test/ui/` / `test/territory/` | (a) Registrar `PointerScrollEvent` no `pointerSignalResolver` com `trackpadScrollCausesScale: false` e controlar zoom por scroll/trackpad ancorado no cursor/foco sem dupla transformação do `InteractiveViewer`, corrigindo o cálculo inverso com rotação em `_changeZoom` e `onInteractionEnd`; (b) Configurar `web.PositionOptions` em duas etapas em `geolocation_web.dart` (alta precisão 8s -> fallback cache/rede `maximumAge: 300000`, 8s), verificar `isSecureContext` e `permissions`, centralizar de forma confiável no boot mesmo após layout e oferecer feedback claro caso o navegador exija gesto do usuário ou permissão. |

---

## 3. Segurança, Offline-First & Rollback

- **E2EE & Isolamento (`ENABLE_E2EE_SYNC`):** `defaultValue: false` inalterado; nenhum fallback plaintext; merge de conflitos E2EE opera exclusivamente após descriptografia local com a chave do proprietário e respeita estritamente `ownerId` + `SyncOwnerGuard`.
- **Web Safety:** `package:web` permanece isolado em `geolocation_web.dart` via conditional import; nenhum `dart:io` ou `sqlite3` alcançável pela Web.
- **Anti-Silenciamento:** Erros de geolocalização Web/nativa e sync são propagados de forma explícita e amigável; nenhum `catch (_) {}` novo em rede/sync/auth.
- **Preservação de Dados:** Nenhum registro de usuário ou e-mail retido é apagado no auto-merge (`permanentRetention` usa OR lógico `local || remote`, anexos/referências são preservados, exclusões explícitas vencem apenas com timestamp/tombstone válido).
- **Rollback:** Todas as alterações são localizadas no cliente Flutter sem quebra de schema remoto SQL; reversível por commit/revert da PR.

---

## 4. Verificação Planejada

1. Testes unitários/widget direcionados para cada correção (Inbox spacing, Picture Bank 3-dot/edit/delete, Email Contacts CRUD/Configurações, Sync JSON/CAS auto-merge & queue reconciliation, Map PWA zoom focal stability & GPS helper).
2. Suite completa: `dart format`, `.\tool\pre_push.ps1`, `flutter test --coverage`, `python tool/ci_coverage_check.py --enforce-crypto-min=90`, `node test/sql/*.mjs`, `flutter build web --release --dart-define=ENABLE_E2EE_SYNC=true`.
3. Meta do Gate FAES: nota ponderada >= 9.7/10, zero P0/P1 pendentes, todos os hard gates verdes.


---

## 5. FAES Quality Gate Scorecard & Final Verification

### 5.1 Verified Pre-Commit Checks (Post-Final Code Edit)

| Check | Command | Result |
|---|---|---|
| Format & Static Analysis | `dart format lib test integration_test` + `.\tool\pre_push.ps1` | **PASS** (exit 0; 518 files checked, 0 changed; `flutter analyze` `No issues found!`) |
| PGlite Sync CAS & RLS | `node test/sql/sync_compare_and_swap_test.mjs` | **PASS** (exit 0; insert, CAS update, stale race, unknown columns rejected, insert collision, RLS/owner isolation) |
| PGlite Legacy Upsert Revocation | `node test/sql/revoke_legacy_sync_upsert_test.mjs` | **PASS** (exit 0; `PUBLIC`, `anon`, `authenticated` revoked) |
| Web Release Build | `flutter build web --release --no-pub --dart-define=ENABLE_E2EE_SYNC=true` | **PASS** (exit 0; `√ Built build\web`, Wasm dry run succeeded) |
| Full Test Suite + Coverage | `flutter test --no-pub --coverage` | **PASS** (`+1882 ~1: All tests passed!`; 1 pre-existing skip in `test/territory/sai_real_package_test.dart` requiring CI regional package) |
| Crypto Coverage Gate | `python tool/ci_coverage_check.py coverage/lcov.info --enforce-crypto-min=90` | **PASS** (`Crypto/Guard: 1054/1124 (93.77%)`; Overall `51.42%`, Domain `73.60%`, Sync total `71.70%`) |

### 5.2 Checks Not Run Locally (Residual Verification Scope)

- Interactive live browser testing (desktop trackpad wheel/pinch + iOS Safari / Android Chrome HTTPS geolocation prompt) awaits PR merge and PWA Web deploy or staging preview.
- Live remote Supabase sync round-trip against production data (verified via PGlite RPC tests + deterministic sync engine tests locally).
- Physical iOS `.ipa` runtime smoke test (CI macOS runner handles iOS build after merge).

### 5.3 FAES Quality Gate Scorecard

| Dimension | Weight | Score | Evidence |
|---|---:|---:|---|
| Functional correctness and user journey | 15% | 9.7 | All 5 reported workflows fixed and covered by automated unit/widget tests (`+1882 ~1`). |
| Data integrity, migrations and recoverability | 15% | 9.8 | Canonical comparison strips only volatile device metadata; zero destructive overwrites; PGlite CAS/RLS tests pass. |
| Security, privacy and account isolation | 15% | 9.9 | `ENABLE_E2EE_SYNC` `defaultValue: false` preserved; Crypto/Guard coverage `93.77% >= 90%`; PWA `isSecureContext` enforced for GPS. |
| Offline-first and synchronization correctness | 12% | 9.8 | `SyncConflictResolver`, CAS failure recovery/retry, non-blocking healthy pending pushes, and batch `reconcileResolvableConflicts()`. |
| Architecture and maintainability | 10% | 9.6 | `SyncConflictResolver`, `_PictureEditorSheet`, `_EmailContactFormDialog`, and `_buildCompactEmailActionBar` eliminate inline duplication & lifecycle hazards. |
| UX, accessibility and iOS/iPadOS quality | 10% | 9.7 | Compact single-row reading bar (`1280px` & mobile safe), 3-dot card actions, restored contact editing/search/tags, explicit GPS activation banner. |
| Automated tests and regression evidence | 10% | 9.6 | Full suite `1882` passed (`1` CI artifact skip), SQL tests pass, Crypto/Guard `93.77%`; legacy Domain/Sync total remain below aspirational CI targets. |
| Performance and resource efficiency | 5% | 9.7 | Canonical comparison O(keys), pointer-signal resolver claims zoom gestures cleanly, icon tree-shaking reduced fonts >95%. |
| Documentation and operability | 4% | 9.8 | Complete impact assessment & scorecard; actionable batch conflict UI and GPS permission banners. |
| Release/CI/CD and reproducibility | 4% | 9.8 | Clean `.\tool\pre_push.ps1`, Web release build green, branch/PR workflow compliant. |

- **Weighted Score:** **9.75 / 10** (minimum dimension `9.6 >= 9.0`, zero unresolved P0/P1).
- **Gate Result:** **APPROVED** for PR & CI verification (note: live browser PWA hardware test and iOS hardware verification remain pending deploy after PR merge).

### 5.4 Rollback Plan

Revert the PR merge commit (`git revert -m 1 <merge_sha>`) or reset `fix/ux-sync-contacts-map-pwa` prior to merge; zero destructive SQL schema migrations are included.
