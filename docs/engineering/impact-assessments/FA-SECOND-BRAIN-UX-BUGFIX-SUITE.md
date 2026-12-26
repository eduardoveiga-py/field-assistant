# Impact Assessment — FA-SECOND-BRAIN-UX-BUGFIX-SUITE

- **Task ID:** `FA-SECOND-BRAIN-UX-BUGFIX-SUITE`
- **Data:** `2026-12-03`
- **Branch:** `feat/second-brain-ux-and-bugfixes`
- **Prioridade:** `P1 — High` (correção de bloqueios em produção no iPad/Gmail/Google Maps + evolução abrangente da Base de Conhecimento, Editor Rico, Tags e Menus)

---

## 1. Problema e Jornada do Usuário

Esta entrega ataca conjuntamente **3 falhas críticas de campo** e **14 melhorias interligadas de produtividade** solicitadas pelo usuário:

1. **Bug P1 — Congelamento em Ajustes no iPad (`SettingsScreen` / `BackupService`):** ao entrar em Ajustes no iPad, o `initState()` agenda imediatamente `performSilentBackupIfNeeded()` via `Future.microtask`, que executa serialização de todas as tabelas/anexos, criptografia AES-256-GCM, SHA-256 e validação com nova consulta completa (`previewBackup`) na **thread principal de UI**, bloqueando quadros e acionando congelamento da interface. Além disso, chamadas em `_loadOfflineLibraryCounts()`, `_EncryptedMediaDriveStoragePanelState._load()` e `_loadGoogleStatus()` disparam consultas concorrentes no mount sem tolerância ou isolamento de tempo.
2. **Bug P1 — Sincronização Gmail com HTTP 403 (`GmailOAuthService`):**
   - Os métodos `fetchMessages`, `markMessageRead`, `moveMessageToFolder`, `deleteMessage`, `downloadAttachment` e `sendEmail` chamam `getValidAccessToken(accountId)` **sem passar `requiredScopes: defaultScopes`**, fazendo `coversRequired` retornar `true` mesmo quando o token em cache contém apenas escopos de Calendar/Drive/identidade e causando rejeição `403 ACCESS_TOKEN_SCOPE_INSUFFICIENT`.
   - O método `_throwDescriptiveGmailError` captura qualquer `403`/`PERMISSION_DENIED` e sobrescreve o motivo real da API do Google com uma mensagem fixa genérica, impedindo diagnóstico claro e reautorização direta de escopos (`authorizeScopes`) no app.
3. **Bug P1 — Erro ao salvar "Ponto de Referência" usando Google Maps (`_showAddLandmarkModal` / `NativePlatformTerritoryMap`):**
   - No cadastro modal (`territory_modals.dart`), clicar em *Salvar Marco* com nome vazio faz `return` silencioso sem feedback; digitar coordenadas com vírgula decimal (teclado PT-BR no iPad/iPhone: `-4,2612`) ou colar `"lat, lng"` faz `double.tryParse` retornar `null`; não há `try/catch` nem estado `isSaving` no botão Salvar (qualquer erro deixa a tela travada aberta sem erro visível); e no Flutter Web com `google_maps_flutter_web`, `HtmlElementView` do Google Maps pode interceptar cliques sobre diálogos modais sem escudo DOM (`pointerEvents: none` durante modal). Além disso, `NativePlatformTerritoryMap` (`GoogleMap`/`AppleMap`) não expõe `onLongPress` como os motores vetorial/raster para marcar ponto direto no mapa.
4. **Menu Lateral Recolhível em Telas Grandes:** no `MainNavigationShell` (`>= 768px`), o `NavigationRail` fica permanentemente fixo, reduzindo a área útil de leitura e edição em iPads e Desktops.
5. **Menus `<select>`/`<option>` Pesquisáveis em Todo o App:** todos os menus de seleção (`DropdownButtonFormField`, `DropdownButton` e `PopupMenuButton`) precisam abrir com o primeiro campo sendo um campo de busca ao vivo que filtra a lista enquanto o usuário digita.
6. **Padronização Global de Tags + Inspeção + Autocompletar com 1 Clique:** tags existentes possuem variações com maiúsculas, acentos e espaços (`família`, `Saudações`, `Ministério`, `Cartas & Atas`, `official_bundle`). Padronizar em formato canônico (`tudo minúsculo`, `sem acento`, `sem espaço`, `hífen no lugar de espaço`, preservando prefixo interno `research:<id>` e sem alterar palavras do idioma Ticuna), migrar dados existentes no banco de forma não destrutiva e oferecer widget único com sugestões baseadas nas tags já cadastradas com adição em 1 clique.
7. **Base de Conhecimento — Cards Otimizados, Título sobre a Capa, Primeira Tag e Herança por Área:**
   - Exibir apenas a **primeira tag** nos cards de notas;
   - Colocar o **título em cima da capa do card** e compactar altura/espaçamento para ganhar espaço mantendo status, área, data e resumo;
   - Permitir que cada **Área (P.A.R.A.)** defina uma **capa padrão** (`coverJson`) herdada automaticamente por todas as notas vinculadas a ela (por `areaId` ou tag correspondente), mantendo substituição individual por nota;
   - Substituir o filtro simples de tag única na tela inicial da Base de Conhecimento por um seletor múltiplo de tags estilo `<option>` com pesquisa e seleção livre de quantas tags o usuário quiser.
8. **Marcador de Páginas ("Onde parei na leitura"):** permitir marcar a posição exata da leitura (scroll % + trecho âncora) em notas/documentos/questões/recursos/publicações, visualizar o marcador nos cards/cabeçalho e retornar com 1 clique ao ponto exato onde parou.
9. **Editor Rico Profissional, Emojis, Paste Inteligente do ChatGPT, Corretor Ortográfico e Formatação de Imagens:**
   - Emojis no editor e nos campos de título;
   - Troca de fonte (`PTSans`, `PTSerif`, `Caladea`, `CrimsonText`, `Lato`, etc.), listas numeradas (`1. `, `2. `), recuo/margem e alinhamento (`left`, `center`, `right`, `justify`);
   - Ao colar texto do ChatGPT, converter instantaneamente formatações Markdown (`##`, `--`/`- `, `**`, `1. `, citações, tabelas, links) enquanto diferencia literais que não são formatação (`#1`, `10--20`, `--flag`, URLs com `_`, `2 * 3`), com desfazer/texto puro rápido;
   - Corretor ortográfico automático offline em Português Brasileiro (`pt-BR`) com destaque visual de erros, sugestões inteligentes (acentos + Damerau-Levenshtein + fonética) e dicionário personalizado sem falsos positivos em termos bíblicos ou ortografia Ticuna;
   - Formatação de imagens inseridas: dimensionamento, recorte (crop real/não-destrutivo), movimentação dentro do texto (`anchorOffset` / parágrafos) e adaptação real do texto ao redor da imagem (`float left`/`right` via `LayoutBuilder` + `TextPainter`, além de centralizada/largura total) no leitor, editor e PDF.

---

## 2. Resultado Desejado e Invariantes

- **Offline-first & Isolamento de Conta (FAES #2):** zero dependência de rede para corretor ortográfico, emojis, recorte de imagem, marcadores de página, normalização de tags, busca em menus e cadastro de marcos no mapa.
- **Preservação de Dados & Retrocompatibilidade:** notas, capas, propriedades JSON, tags antigas e tokens OAuth existentes são migrados sem perda de dados (`KnowledgeNotes.propertiesJson` preservado; migração de tags preserva e mescla duplicatas normalizadas; prefixo `research:<id>` preservado).
- **Segurança & Feature Flag (`ENABLE_E2EE_SYNC`):** manter `defaultValue: false`; nenhuma alteração em RPCs SQL do Supabase que possa quebrar `sync_reject_unknown_columns.sql`; `KnowledgeAreas.coverJson` sincronizado via envelope E2EE existente e backup cifrado local.
- **Compatibilidade Web & Windows CI:** zero `dart:io` ou `sqlite3` direto em arquivos alcançáveis pela Web (usar conditional imports quando necessário); fechamento correto de `ScrollController`, `TextEditingController`, `FocusNode` e `AppDatabase`.
- **Proibição de `catch` Silencioso em Rede/Sync/Auth:** todos os erros do Gmail OAuth/API e gravação de marcos territoriais registram no `AppLogger` e exibem diagnóstico acionável ao usuário.

---

## 3. Pesquisa Técnica e Verificação de Licenças (FAES Phase C)

1. **Google Sign-In v7 (`google_sign_in ^7.2.0`) e Gmail API 403 (`ACCESS_TOKEN_SCOPE_INSUFFICIENT` vs `SERVICE_DISABLED`):**
   - Referência: Google Identity / Flutter `google_sign_in` 7.x separation of `authenticate()` and `authorizationClient.authorizeScopes()` (https://pub.dev/packages/google_sign_in , BSD-3-Clause) + Google Cloud OAuth Consent Screen / Gmail API REST error schema.
   - Lição aplicada: nunca reutilizar token em cache sem confirmar `GoogleMasterAccountService.bundleCoversScopes(bundle, requiredScopes)` contra `GmailOAuthService.defaultScopes`; extrair campo `reason` do JSON de erro da Gmail API para orientar corretamente entre reautorização de escopo, API desabilitada no Cloud Console ou usuário não listado em Usuários de Teste.
2. **Flutter Web `google_maps_flutter_web` e Bloqueio de Ponteiro (`HtmlElementView`):**
   - Referência: Flutter Web platform views render outside `<flt-glass-pane>` e consomem eventos de toque/clique de diálogos abertos por cima.
   - Lição aplicada: sem adicionar novas dependências externas ao `pubspec.yaml` (evitando conflito com PR #83 aberto), implementar controlador DOM condicional (`lib/territory/map_engine/google_maps_web_loader_web.dart` / `*_stub.dart`) que desativa temporariamente `pointer-events` dos elementos `.gm-style` / `flt-platform-view` enquanto um modal/picker estiver aberto sobre o mapa, somado à validação explícita, parser tolerante a vírgula/`"lat, lng"` e `onLongPress` no `NativePlatformTerritoryMap`.
3. **Corretor Ortográfico Offline em Português (`pt-BR`) e Licenças:**
   - Referência pesquisada: repositórios abertos `fserb/pt-br` (MIT), `EticaAI/linguistic-datasets-portuguese` (Unlicense) e Hunspell PT-BR/VERO (LGPLv3/MPL).
   - Decisão de arquitetura e licença: em vez de incorporar arquivos LGPL ou baixar dicionários em rede, construir motor 100% próprio em Dart puro (`PtBrSpellCheckService`) combinando léxico base curado em Português + regras morfológicas nominais/verbais do português + vocabulário teocrático/bíblico + dicionário do usuário persistido em `app_kv_store` + ignorador automático de palavras com marcações Ticuna/URLs/tags, usando `unorm_dart` e `archive` já presentes no projeto.
4. **Quebra de Texto Adaptada à Imagem (`Float Left / Right`) em Flutter:**
   - Referência: cálculo geométrico com `LayoutBuilder` + `TextPainter` usando busca binária na largura restante ao lado da caixa da imagem até exceder `imageHeight` e continuação em largura total abaixo (evitando dependência externa adicional).
   - Recorte de imagem (crop): suporta retângulo normalizado `crop=l,t,r,b` na renderização da UI (`ClipRect` + `Stack`/`Positioned`) em todas as origens (Picture Bank `app://ref/picture/...`, `data:image`, caminho local) e dimensionamento + contorno lado a lado (`left`/`right`) na exportação PDF (`KnowledgeAndEmailPdfService`) sem alterar `pubspec.yaml`.

---

## 4. Plano de Arquivos Afetados e Estratégia de Schema

### Banco de Dados & Sync (`schemaVersion => 10`)
- `lib/database/tables.dart`: adicionar coluna anulável `coverJson` em `KnowledgeAreas` (`TextColumn get coverJson => text().nullable()();`).
- `lib/database/app_database.dart` + `app_database.g.dart` (regenerado com `build_runner`):
  - Migração incremental `from < 10`: adicionar `cover_json` em `knowledge_areas` de modo idempotente (`PRAGMA table_info`) + executar normalização única de tags existentes via `TagNormalizationService`.
  - Reforço no `beforeOpen` para garantir existência da coluna e normalização idempotente (marcada via chave em `app_kv_store`).
  - Nota Supabase: `knowledge_areas` sincroniza via cofre cifrado E2EE (`encrypted_records`); as 26 tabelas relacionais da RPC `sync_reject_unknown_columns.sql` não sofrem quebra.

### Fatias Verticais Planejadas
1. **Fatia 1 (Bugs Críticos):**
   - `lib/ui/screens/settings_screen.dart`, `lib/settings/backup_service.dart`, `lib/ui/screens/settings/settings_supabase_card.dart`, `lib/sync/supabase_media_migration_service.dart`
   - `lib/inbox/gmail_oauth_service.dart`, `lib/inbox/email_sync_coordinator.dart`, `lib/ui/screens/inbox/inbox_sync_and_accounts.dart`, `lib/ui/screens/settings/settings_email_accounts_card.dart`, `lib/core/google_master_account_service.dart`
   - `lib/ui/screens/contacts_map/territory_modals.dart`, `lib/ui/screens/contacts_map/contacts_map_canvas.dart`, `lib/ui/screens/contacts_map_screen.dart`, `lib/ui/widgets/map/native_platform_territory_map.dart`, `lib/territory/map_engine/google_maps_web_loader*.dart`, `lib/territory/landmark_manager.dart`
2. **Fatia 2 (Menu Recolhível + Menus `<select>` Pesquisáveis + Padronização/Sugestões de Tags):**
   - `lib/ui/main_navigation_shell.dart`
   - `lib/ui/widgets/searchable_select.dart` + substituição nos formulários/filtros/menus de seleção em `lib/`
   - `lib/core/tag_normalizer.dart`, `lib/core/tag_normalization_service.dart`, `lib/ui/widgets/tag_input_with_suggestions.dart` + managers (`demo_data.dart`, `ticuna_repository.dart`, `official_doc_manager.dart`, `knowledge_manager.dart`, `research_manager.dart`, `experience_manager.dart`, `phone_contacts_manager.dart`, `email_contacts_manager.dart`, `picture_entry_model.dart`, `notion_import_parser.dart`) e telas/diálogos de tags.
3. **Fatia 3 (Cards, Capas por Área, Marcador de Páginas e Filtro Múltiplo de Tags):**
   - `lib/knowledge/note_cover_config.dart`, `lib/knowledge/knowledge_manager.dart`, `lib/knowledge/reading_bookmark_service.dart`
   - `lib/ui/widgets/knowledge/note_cover_picker_dialog.dart`, `lib/ui/widgets/knowledge/second_brain_dialogs.dart`, `lib/ui/widgets/knowledge/knowledge_ui_components.dart`, `lib/ui/widgets/knowledge/second_brain_database_views.dart`, `lib/ui/screens/knowledge_base_screen.dart`, `lib/ui/widgets/knowledge_item_reader_dialog.dart`
4. **Fatia 4 (Editor Rico, Emojis, Paste ChatGPT, Corretor Ortográfico e Formatação/Wrap de Imagens):**
   - `lib/core/spellcheck/pt_br_spellcheck_service.dart`
   - `lib/knowledge/smart_paste_markdown_parser.dart`
   - `lib/ui/widgets/emoji_picker_sheet.dart`
   - `lib/ui/widgets/inline_image_format_dialog.dart`, `lib/ui/widgets/app_inline_image_view.dart`
   - `lib/ui/widgets/rich_formatted_editing_controller.dart`, `lib/ui/widgets/rich_markdown_toolbar.dart`, `lib/ui/widgets/knowledge/second_brain_rich_editor.dart`, `lib/ui/widgets/knowledge/rich_block_markdown_view.dart`, `lib/ui/widgets/markdown_preview_text.dart`, `lib/ui/widgets/highlight_text_helper.dart`, `lib/reports/knowledge_and_email_pdf_service.dart`

---

## 5. Estratégia de Testes, Gates e Rollback

- **Testes novos e atualizados por fatia:**
  - `test/backup/silent_backup_performance_test.dart`, `test/inbox/gmail_oauth_service_test.dart`, `test/territory/landmark_modal_and_native_map_test.dart`
  - `test/core/tag_normalizer_and_migration_test.dart`, `test/ui/widgets/searchable_select_and_tag_suggestions_test.dart`, `test/ui/ipad_adaptive_master_detail_test.dart`
  - `test/knowledge/area_cover_inheritance_and_cards_test.dart`, `test/knowledge/reading_bookmark_service_test.dart`, `test/ui/widgets/knowledge_multitag_filter_test.dart`
  - `test/knowledge/smart_paste_markdown_parser_test.dart`, `test/core/pt_br_spellcheck_service_test.dart`, `test/ui/wysiwyg_and_picture_bank_picker_test.dart`, `test/ui/widgets/wrapped_image_layout_test.dart`
- **Gates locais obrigatórios:**
  - `dart run build_runner` via `flutter pub run build_runner build --delete-conflicting-outputs`
  - `dart format lib test integration_test`
  - `.\tool\pre_push.ps1` (`dart format --output=none --set-exit-if-changed` + `flutter analyze`)
  - `flutter test --no-pub` na suíte completa (sem regressões)
- **Limites de verificação sem hardware/credenciais externas:** teste ao vivo com OAuth Google em iPad físico e Google Maps JS em navegador com chave de produção serão explicitamente reportados como dependentes de ambiente real no Ledger final (nenhum resultado fabricado).
- **Rollback:** reverter para `master` (`git checkout master`) ou `git revert` na branch `feat/second-brain-ux-and-bugfixes`. A coluna `cover_json` é anulável e retrocompatível; normalização de tags pode ser revertida a partir de backup cifrado pré-alteração.

---

## 6. Evidências Executadas, Inventário de Arquivos e Gate Final FAES

### Inventário Completo de Alterações na Branch `feat/second-brain-ux-and-bugfixes` (base `ccccd36`)

Total `git diff --stat`: `98` arquivos rastreados alterados (`+6732 / -3007` linhas) + `22` novos arquivos/diretórios não rastreados (nenhuma alteração em `.github/**`, `pubspec.yaml` ou `pubspec.lock`).

- **Schema Drift v10 & Domínio / Dados:**
  - `lib/database/tables.dart`, `lib/database/app_database.dart`, `lib/database/app_database.g.dart`
  - `lib/database/domains/people_visits_repository.dart`, `lib/database/repository.dart`, `lib/core/demo_data.dart`
- **Padronização Global de Tags & Autocompletar (1-clique):**
  - `lib/core/tag_normalizer.dart` (novo), `lib/core/tag_normalization_service.dart` (novo), `lib/ui/widgets/tag_input_with_suggestions.dart` (novo)
  - `lib/contacts/phone_contacts_manager.dart`, `lib/experiences/experience_manager.dart`, `lib/inbox/email_contacts_manager.dart`, `lib/knowledge/knowledge_manager.dart`, `lib/knowledge/notion_import_parser.dart`, `lib/official_docs/official_doc_manager.dart`, `lib/picture_bank/picture_entry_model.dart`, `lib/research/research_manager.dart`, `lib/ticuna/models/ticuna_models.dart`, `lib/ticuna/ticuna_repository.dart`, `lib/ticuna/widgets/ticuna_audio_player_widget.dart`
- **Bug P1 — Congelamento em Ajustes (iPad), Gmail 403 e Google Maps Marco:**
  - `lib/settings/backup_service.dart`, `lib/ui/screens/settings_screen.dart`, `lib/ui/screens/settings/settings_supabase_card.dart`, `lib/ui/screens/settings/settings_email_accounts_card.dart`, `lib/ui/screens/settings/settings_email_signature_dialog.dart`, `lib/ui/widgets/settings/offline_library_dialog.dart`, `lib/ui/widgets/settings/sync_queue_management_sheet.dart`
  - `lib/inbox/gmail_oauth_service.dart`, `lib/inbox/email_sync_coordinator.dart`, `lib/ui/screens/inbox_screen.dart`, `lib/ui/screens/inbox/inbox_email_mutations.dart`, `lib/ui/screens/inbox/inbox_sync_and_accounts.dart`
  - `lib/territory/landmark_manager.dart`, `lib/territory/map_engine/google_maps_web_loader.dart`, `lib/territory/map_engine/google_maps_web_loader_stub.dart`, `lib/territory/map_engine/google_maps_web_loader_web.dart`, `lib/ui/widgets/map/native_platform_territory_map.dart`, `lib/ui/screens/contacts_map_screen.dart`, `lib/ui/screens/contacts_map/contacts_map_canvas.dart`, `lib/ui/screens/contacts_map/territory_modals.dart`
- **Menu Recolhível & Menus `<select>`/`<option>` Pesquisáveis App-Wide:**
  - `lib/ui/main_navigation_shell.dart`, `lib/ui/widgets/searchable_select.dart` (novo)
  - Telas e diálogos migrados: `lib/ui/screens/activities_screen.dart`, `lib/ui/screens/appointments_screen.dart`, `lib/ui/screens/appointments/appointments_action_modals.dart`, `lib/ui/screens/appointments/monthly_schedule_copy_wizard.dart`, `lib/ui/screens/connected_calendars_screen.dart`, `lib/ui/screens/dashboard_screen.dart`, `lib/ui/screens/download_maps_screen.dart`, `lib/ui/screens/email_contacts_screen.dart`, `lib/ui/screens/experiences_screen.dart`, `lib/ui/screens/inbox/inbox_capture_cards.dart`, `lib/ui/screens/inbox/inbox_compose_sheet.dart`, `lib/ui/screens/inbox/inbox_conversion_dialogs.dart`, `lib/ui/screens/inbox/inbox_email_card.dart`, `lib/ui/screens/inbox/inbox_jw_mail_tab.dart`, `lib/ui/screens/knowledge_base_screen.dart`, `lib/ui/screens/official_documents_screen.dart`, `lib/ui/screens/people_screen.dart`, `lib/ui/screens/person_detail_screen.dart`, `lib/ui/screens/person_detail/person_study_dialogs.dart`, `lib/ui/screens/person_detail/person_visit_and_profile_dialogs.dart`, `lib/ui/screens/phone_contacts_screen.dart`, `lib/ui/screens/picture_bank_screen.dart`, `lib/ui/screens/picture_bank/picture_editor_sheet.dart`, `lib/ui/screens/project_detail_screen.dart`, `lib/ui/screens/research_screen.dart`, `lib/ui/screens/studies_screen.dart`, `lib/ui/screens/studies/study_dialogs.dart`, `lib/ui/screens/tasks_screen.dart`, `lib/ui/screens/ticuna_screen.dart`, `lib/ui/widgets/add_person_dialog.dart`, `lib/ui/widgets/app_reference_picker_dialog.dart`, `lib/ui/widgets/global_appointment_scheduling_section.dart`, `lib/ui/widgets/official_docs/official_doc_profiles_dialog.dart`, `lib/ui/widgets/person_family_ties_tab.dart`, `lib/ui/widgets/person_publications_tab.dart`, `lib/ui/widgets/publication_reader_dialog.dart`, `lib/ui/widgets/quick_voice_note_dialog.dart`
- **Base de Conhecimento (Capas por Área, Título sobre Capa, 1ª Tag, Multi-Tag `<option>`, Marcador de Leitura):**
  - `lib/knowledge/note_cover_config.dart`, `lib/knowledge/reading_bookmark_service.dart` (novo)
  - `lib/ui/widgets/knowledge/multi_tag_filter_button.dart` (novo), `lib/ui/widgets/knowledge/note_cover_picker_dialog.dart`, `lib/ui/widgets/knowledge/second_brain_dialogs.dart`, `lib/ui/widgets/knowledge/knowledge_ui_components.dart`, `lib/ui/widgets/knowledge/second_brain_database_views.dart`, `lib/ui/widgets/knowledge_item_reader_dialog.dart`
- **Editor Rico Pro, Emojis (Editor & Títulos), Smart Paste ChatGPT, Corretor Ortográfico PT-BR & Imagens Adaptativas/PDF:**
  - `lib/core/spellcheck/pt_br_spellcheck_service.dart` (novo), `lib/knowledge/smart_paste_markdown_parser.dart` (novo), `lib/knowledge/inline_image_config.dart` (novo)
  - `lib/ui/widgets/emoji_picker_sheet.dart` (novo), `lib/ui/widgets/inline_image_format_dialog.dart` (novo), `lib/ui/widgets/wrapped_image_text_block.dart` (novo)
  - `lib/ui/widgets/highlight_text_helper.dart`, `lib/ui/widgets/rich_formatted_editing_controller.dart`, `lib/ui/widgets/rich_markdown_toolbar.dart`, `lib/ui/widgets/knowledge/second_brain_rich_editor.dart`, `lib/ui/widgets/knowledge/rich_block_markdown_view.dart`, `lib/ui/widgets/markdown_preview_text.dart`, `lib/ui/widgets/app_inline_image_view.dart`, `lib/reports/knowledge_and_email_pdf_service.dart`
- **Testes Criados e Atualizados (`test/`):**
  - Novos: `test/backup/silent_backup_performance_test.dart`, `test/core/pt_br_spellcheck_service_test.dart`, `test/core/tag_normalizer_and_migration_test.dart`, `test/knowledge/area_cover_inheritance_and_cards_test.dart`, `test/knowledge/reading_bookmark_service_test.dart`, `test/knowledge/smart_paste_markdown_parser_test.dart`, `test/territory/landmark_modal_and_native_map_test.dart`, `test/ui/widgets/knowledge_multitag_filter_test.dart`, `test/ui/widgets/searchable_select_and_tag_suggestions_test.dart`, `test/ui/widgets/wrapped_image_layout_test.dart`
  - Atualizados: `test/business_rules_enhancements_test.dart`, `test/database_migration_test.dart`, `test/features/dynamic_export_retention_and_calendar_test.dart`, `test/inbox/email_features_extended_test.dart`, `test/inbox/gmail_oauth_service_test.dart`, `test/ticuna/ticuna_repository_test.dart`, `test/ui/ipad_adaptive_master_detail_test.dart`, `test/ui/screens/email_contacts_screen_test.dart`, `test/ui/ux_inbox_pictures_contacts_map_pwa_test.dart`

### Comandos de Verificação Finais (Executados Após a Última Edição em Código)

| Verificação | Ambiente | Resultado | Exit Code |
|---|---|---|---|
| `dart format lib test integration_test` | Windows 11 / Dart SDK | `Formatted 607 files (0 changed) in 46.67 seconds.` | `0` |
| `.\tool\pre_push.ps1` (`--set-exit-if-changed` + `flutter analyze` via `subst D:\`) | Windows 11 / Flutter CLI | `Formatted 607 files (0 changed) in 35.39s` + `Analyzing D:\... No issues found! (ran in 42.9s)` | `0` |
| `flutter test --no-pub` (suíte completa sem filtros) | Windows 11 / VM Dart+Flutter | `28:30 +1992 ~1: All tests passed!` (`1.992` aprovados, `0` falhas, `1` skip pré-existente em `test/territory/geocoding/offline_geocoding_fts5_test.dart` por ausência do pacote regional do CI) | `0` |

### Verificações Não Executadas (Sem Hardware / Credenciais Ao Vivo Neste Ambiente)

1. **iPadOS físico (`Ajustes`, gestos touch, recorte/arrasto de imagem em tela real):** **NÃO VERIFICADO ao vivo** (coberto apenas por testes de widget e regressão de desempenho em VM Windows).
2. **Gmail OAuth & Gmail API em produção/Cloud Console real:** **NÃO VERIFICADO ao vivo** com conta Google real no Cloud Console / Usuários de Teste (coberto via mocks de cliente HTTP e verificação de escopo em `test/inbox/gmail_oauth_service_test.dart` e `test/inbox/email_sync_coordinator_test.dart`).
3. **Google Maps JS SDK / Apple MapKit interativo ao vivo no navegador/iOS ao salvar Ponto de Referência:** **NÃO VERIFICADO ao vivo** em navegador Web / iPad real (coberto via `test/territory/landmark_modal_and_native_map_test.dart`).
4. **Limitação conhecida em PDF (`KnowledgeAndEmailPdfService`):** o recorte `crop=l,t,r,b` na exportação PDF aplica ajuste dimensional proporcional em `pw.Container` sem rasterizar novo bitmap (na interface Flutter, `AppInlineImageView` recorta exatamente o viewport via `ClipRect` + `Stack`/`Positioned`).

### Scorecard FAES & Decisão do Gate

| Dimensão | Peso | Nota | Evidência |
|---|---:|---:|---|
| Corretude funcional e jornada do usuário | 15% | 9.5 | Todas as 17 demandas implementadas e exercitadas em testes automatizados; 3 fluxos aguardam smoke em hardware/OAuth ao vivo |
| Integridade de dados, migrações e recuperação | 15% | 9.8 | Migração Drift `v1..v10` validada em `test/database_migration_test.dart`, tags não-destrutivas, `propertiesJson` e `onCreate` limpos |
| Segurança, privacidade e isolamento de contas | 15% | 9.5 | Escopos explícitos OAuth, zero `catch` silencioso em sync/auth/map, sem alteração em `ENABLE_E2EE_SYNC` (`false`) nem RPCs Supabase |
| Comportamento offline-first e sincronização | 12% | 9.8 | Dicionário ortográfico, emojis, marcadores de página, normalização de tags, busca `<select>` e herança de capa 100% locais/offline |
| Arquitetura e manutenibilidade | 10% | 9.6 | `flutter analyze` `No issues found!`, `dart format` limpo, helpers compartilhados (`TagNormalizer`, `SearchableSelect`, `EmojiFieldButton`, `InlineImageConfig`) |
| UX, acessibilidade e qualidade iOS/iPadOS | 10% | 8.8 | UI adaptativa testada em viewport simulado + remoção de trabalho pesado do `initState` no iPad; hardware iPadOS real ainda não verificado |
| Testes automatizados e evidência de regressão | 10% | 9.8 | `+1992 ~1 -0` em `flutter test --no-pub` após última edição + 10 novas suítes específicas |
| Desempenho e eficiência de recursos | 5% | 9.6 | Adiação do silent backup e timeout/cancelamento de chamadas no mount de Ajustes; descarte de controllers/streams |
| Documentação e operabilidade | 4% | 9.7 | Impact Assessment atualizado com inventário completo, decisões, limites e rollback |
| Release/CI/CD e reprodutibilidade | 4% | 9.8 | `.\tool\pre_push.ps1` aprovado sem tocar em `.github/**`, `pubspec.yaml` ou `pubspec.lock` |

- **Média ponderada:** `9.58 / 10` (cálculo exato: `9,576`; dimensão UX/iPadOS ao vivo em `8.8 < 9.0` por ausência de teste físico no hardware iPadOS/Cloud Console).
- **Status do Gate FAES:** **`BLOCKED` para merge/tag/release em produção** até execução de validação manual em iPad físico, conta Google real (Cloud Console + Usuários de Teste + escopo `gmail.modify`) e mapa Web/iOS ao vivo. Branch `feat/second-brain-ux-and-bugfixes` pronta como checkpoint técnico verificado por suíte completa (`1.992` testes + analyzer + format limpos).
