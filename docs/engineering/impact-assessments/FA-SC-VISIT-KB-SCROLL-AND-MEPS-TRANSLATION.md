# Impact Assessment — Visita do SC, Posição na Base de Conhecimento & Aba Traduções (Estilo MEPS)

**Branch:** `feat/second-brain-ux-and-bugfixes`
**Date:** 2026-12-09
**Scope:**
1. Programação da Visita do Superintendente de Circuito (`hourglass_sc_visit_models.dart`, `hourglass_sc_visit_tab.dart`, `hourglass_sc_visit_pdf_service.dart`).
2. Preservação de posição de leitura e rolagem ao salvar alterações na Base de Conhecimento (`knowledge_base_screen.dart`, `knowledge_ui_components.dart`, `knowledge_item_reader_dialog.dart`).
3. Nova aba **Traduções** no módulo de Idiomas (`ticuna_screen.dart`, `lib/ticuna/*`, `lib/sync/synced_kv_bridge.dart`), baseada nos fluxos de trabalho do sistema **MEPS** e ferramentas CAT/interlineares open-source.

---

## 1. Problem & Desired Outcomes

### 1.1 Visita do Superintendente de Circuito (SC)
- **Problemas / Gaps atuais:**
  1. Cria 3 reuniões especiais (`Pioneiros`, `Servos Ministeriais`, `Anciãos`), quando na prática atual são **2 reuniões**: *Reunião com os Pioneiros* e *Reunião com Servos e Anciãos*.
  2. Lista de almoços cobre apenas Quarta a Domingo (`activityWeekdays`), omitindo **Segunda e Terça** (que normalmente ocorrem na hospedagem), e o card de Terça oculta o almoço (`!isTue`).
  3. Quando `isAccompaniedVisit == true` (visita acompanhada por outro casal), existe campo para o segundo casal, estudos e pastoreio, mas **falta uma segunda hospedagem** e helper para **dobrar também as saídas de campo**, mantendo os **almoços em local único (não dobrados)**.
  4. O relatório PDF sempre inclui as Visitas de Pastoreio, impedindo reaproveitar a mesma programação para gerar 1 PDF para a **congregação (sem pastoreio)** e 1 PDF para o **viajante/casais (com pastoreio)**.
  5. Na seção de Pastoreio, exibe os rótulos genéricos `Casal Visitante (SC)` / `Casal Acompanhante` em vez de preencher automaticamente com o **nome dos irmãos** já informados nos campos `circuitOverseerName` e `accompanyingBrotherName`.
- **Resultado desejado:** Modelo, UI e os 3 estilos de PDF atualizados com compatibilidade retroativa com visitas já salvas no banco local/sync.

### 1.2 Base de Conhecimento — Posição de Leitura / Card ao Salvar
- **Problema:** Ao editar uma nota e clicar em "Salvar Alterações", a lista/card na aba Base de Conhecimento ou a leitura do texto volta ao topo (posição 0), fazendo o usuário perder onde estava lendo ou editando.
- **Causas-raiz identificadas:**
  1. `KnowledgeItemReaderDialog` chama `Navigator.of(context).pop()` ao tocar em *Editar*, fechando o leitor e perdendo tanto o diálogo quanto o `ScrollController.offset` da leitura.
  2. Em modo dividido (`KnowledgeNoteDetailPane`), `_buildNoteDetailSidePane` recria `FutureBuilder(km.getNoteAncestors)` e `StreamBuilder(km.watchSubpages / watchBacklinksFor)` a cada emissão de `km.watchNotes()`, causando flutuação de layout e reset de rolagem ao salvar.
  3. Listas (`listPane` em Notas, Dúvidas, Documentos, Recursos) não possuem `PageStorageKey` nem `ScrollController` persistente no estado da tela.
- **Resultado desejado:**
  1. Manter o leitor aberto ou reatualizá-lo via stream/callback preservando o `ScrollController.offset` exato após salvar alterações.
  2. Estabilizar futures/streams de `KnowledgeNoteDetailPane` e preservar o `offset` por `note.id` e nas listas da Base de Conhecimento com `PageStorageKey` + `ScrollController`.

### 1.3 Idiomas — Aba "Traduções" & Sistema Inteligente Estilo MEPS
- **Problema:** O usuário traduz frequentemente textos em Português (esboços de discursos, artigos, apresentações, cartas) para Ticuna (e outros idiomas cadastrados) dividindo em partes/parágrafos e traduzindo logo abaixo (formato interlinear da imagem de referência: título, `Wiyae`, `Natchiga`, `Ore iucü`, `Natücumü`, seções numeradas, `Tempo: ...`, perguntas em negrito `**...**`).
- **Pesquisa (MEPS & Projetos Open-Source no GitHub):**
  - **MEPS (Multilanguage Electronic Publishing System):** Sistema proprietário da Watchtower criado para fluxo editorial multilíngue humano (não é tradutor automático). Seus pilares são: (a) painel de texto-mestre lado a lado / alinhado por segmento com tradução humana controlada; (b) glossários integrados e memória de traduções anteriores para consistência terminológica teológica; (c) suporte tipográfico preciso a escritas complexas e diacríticos empilhados; (d) publicação/exportação uniforme mantendo negritos, títulos e estrutura.
  - **Projetos GitHub pesquisados:**
    - `OmegaT` (`flathub/org.omegat.OmegaT`, GPL-3.0): CAT tool clássica com Memória de Tradução (TM) com fuzzy matching e reconhecimento automático de glossário por segmento.
    - `Softcatala/translation-memory-tools` (GPL): extração de terminologia, checagem de consistência e QA bilíngue.
    - `aranggitoar/interlinear-bible-simple-editor` & `wydengyre/bitextual` & `jenh/epub-ocr-and-translate`: alinhamento por parágrafo/segmento e exportação interlinear (PT + tradução logo abaixo) e paralela.
    - *Licença:* Nenhum código externo foi copiado; apenas conceitos arquiteturais e UX foram adaptados em código Dart 100% original.
- **Resultado desejado:** Nova 3ª aba **Traduções** em `TicunaScreen` com:
  1. **Editor Interlinear Inteligente por Segmentos** (Português acima, tradução logo abaixo, como no fluxo real do usuário e na imagem enviada), com teclado especial dinâmico (`TicunaDiacriticsBar` + `TicunaInputFormatter`) sempre acessível para o campo ativo!
  2. **Segmentação Inteligente de Texto Colado** (detecta título, metadados, seções numeradas, `Tempo:`, negritos `**...**`, citações bíblicas, parágrafos ou frases), além de **Dividir segmento**, **Mesclar com próximo**, **Reordenar/Adicionar**, e marcação de **Revisado**.
  3. **Painel de Assistência CAT Estilo MEPS (100% Offline-First):**
     - **Correspondências do Dicionário & Frases Úteis:** destaca automaticamente palavras/expressões do segmento PT encontradas no vocabulário do idioma ativo e permite inserir a tradução no cursor com 1 toque.
     - **Memória de Tradução (TM) com Fuzzy Matching:** aprende automaticamente cada segmento traduzido e sugere correspondências exatas ou similares (score Dice/Jaccard por tokens e bigramas) de traduções anteriores.
     - **Detector de Textos Bíblicos Offline (NWT):** reconhece referências bíblicas no segmento PT e abre pré-visualização rápida sem sair da tradução.
     - **Verificador de Consistência & Diacríticos (QA):** detecta diacríticos Ticuna não normalizados (com correção em 1 toque), frases idênticas com traduções divergentes no mesmo documento e formatação `**negrito**` faltante.
     - **Estimador de Ritmo / Duração de Discurso:** contagem de palavras PT vs tradução e estimativa de tempo de fala.
  4. **Exportação e Integração:**
     - Copiar / Compartilhar **Interlinear (PT + Tradução abaixo)**, **Somente Tradução (Texto Limpo para Leitura/Discurso)**, **Lado a Lado (Markdown)**.
     - **Gerar PDF Profissional** (formato interlinear idêntico à imagem enviada ou somente tradução) usando fontes offline com suporte a Ticuna.
     - **Salvar na Base de Conhecimento** como nota formatada.

---

## 2. Data Flow, Persistence & Compatibility

- **SC Visit (`HourglassScVisitSchedule`):**
  - Armazenado em JSON no slice `hourglass-sc-visits-v1` (`knowledge_notes`, sync automático via `HourglassSyncMerger`).
  - Novos campos com valores padrão seguros:
    - `accompanyingLodgingHost`, `accompanyingLodgingAddress`, `accompanyingLodgingPhone`, `accompanyingLodgingNotes` (`''`)
    - `includeShepherdingInPdf` (`true`)
    - `HourglassScFieldItem.frontLabel` (`''`)
  - Migração transparente no `fromJson`:
    - Reuniões legadas (`servants` + `elders`) consolidadas em `servants_elders` (`Reunião com Servos e Anciãos`) preservando temas/notas preenchidos.
    - Almoços garantindo presença de Segunda a Domingo (`lunchWeekdays`).
- **Base de Conhecimento:** Sem alteração de schema ou dados persistidos; apenas gestão de estado de UI, `ScrollController` e atualização reativa in-place no leitor.
- **Traduções:**
  - Persistência offline-first via `AppKvStore` + `SyncedKvBridge` (`translation_docs_index_v1`, `translation_tm_v1`, prefixo `translation_doc_` para cada documento), com merge LWW/por ID em `SyncedKvBridge` para sincronização E2EE entre dispositivos sem exigir mudança de `schemaVersion` do Drift.

---

## 3. Affected Files

- `lib/hourglass/hourglass_sc_visit_models.dart`
- `lib/hourglass/hourglass_sc_visit_pdf_service.dart`
- `lib/ui/screens/hourglass/hourglass_sc_visit_tab.dart`
- `lib/ui/screens/knowledge_base_screen.dart`
- `lib/ui/widgets/knowledge/knowledge_ui_components.dart`
- `lib/ui/widgets/knowledge_item_reader_dialog.dart`
- `lib/ticuna/models/translation_models.dart` (novo)
- `lib/ticuna/services/translation_assistant_service.dart` (novo)
- `lib/ticuna/services/translation_repository.dart` (novo)
- `lib/ticuna/services/translation_pdf_service.dart` (novo)
- `lib/ticuna/widgets/translation_workbench_tab.dart` (novo)
- `lib/ticuna/ticuna_providers.dart`
- `lib/ui/screens/ticuna_screen.dart`
- `lib/sync/synced_kv_bridge.dart`
- Testes novos e atualizados em `test/hourglass/`, `test/knowledge/`, `test/ticuna/`.

---

## 4. Test & Verification Plan

1. `.\tool\pre_push.ps1` (`dart format` + `flutter analyze`, exit 0).
2. `flutter test test/hourglass/hourglass_publishers_sc_visit_s28_test.dart` (atualizado para 2 reuniões, almoços Seg–Dom, 2ª hospedagem, opção sem pastoreio no PDF, nomes dos irmãos no pastoreio).
3. Testes de widget/integração para preservação de scroll na Base de Conhecimento (`test/ui/knowledge_scroll_preservation_test.dart`).
4. Testes unitários e de widget para Traduções (`test/ticuna/translation_assistant_test.dart`), cobrindo segmentação inteligente, TM fuzzy matching, glossário, QA Ticuna, persistência/sync KV, PDF interlinear e UI responsiva mobile/desktop.
5. Checagem de compatibilidade Web (nenhum `dart:io` ou `sqlite3` incondicional nos novos arquivos).
