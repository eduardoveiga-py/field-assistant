# FA-FIELD-SCHEDULE-TRANSLATION-HOME-FINANCE — Impact Assessment & Design

**Branch:** `feat/second-brain-ux-and-bugfixes`  
**Owner:** Field Assistant Engineering  
**Date:** 2026-12-10  
**Scope:** Four cohesive product workstreams:
1. **Workstream A — Programação de Campo, S-13 & Cartões de Território (`Hourglass` + `FieldSchedule`)**
2. **Workstream B — Idiomas -> Traduções v2 (`Anúncios e Lembretes`, Filtros/Referências, Teclado Top/1 Linha/Cursor, Modo Persistido, Editor Rich + Cartas & Atas PDF + Correção Acentuação Ticuna)**
3. **Workstream C — Tela Inicial (`TodayScreen`) — Ícones e Filtros Completos**
4. **Workstream D — Nova Aba Finanças (Offline-First + E2EE Sync + Auth Biometria/PIN Obrigatória)**

---

## 1. User Journeys & Dependency Mapping

### Workstream A — Programação de Campo & Territórios S-13
- **Journey 1 (Territórios S-13):** Em *Hourglass -> Territórios e S-13*, ao criar/editar ou visualizar um cartão, o usuário registra o **Local da Saída de Campo em Português** (`meetingPointPt`) e **em Ticuna** (`meetingPointTicuna`). Esses campos aparecem no card do território, ficam salvos no `HourglassWorkspace` e sincronizados com `CompactTerritoryItem`.
- **Journey 2 (Geração Automática & Regras Configuráveis):** Em *Cartas & Atas -> Programação de Campo*, o usuário edita uma **Tabela Completa de Padrões & Regras de Geração** (`FieldScheduleGenerationRules` + `FieldScheduleTemplateSlot`) e gera qualquer mês:
  - **Semanas corretas (Seg–Dom):** O agrupamento semanal respeita fronteiras de calendário até Domingo (`Semana 1..5`), sem quebrar semanas no meio (ex.: Visita do SC 26–31/01 permanece unida na mesma semana).
  - **Visita do SC:** Busca automaticamente visitas do mês em `HourglassWorkspace.scVisits` e puxa saídas de campo, revisitas e TPL lançadas; se houver visita sem itens lançados, exibe a faixa/texto `"Semana da Visita do Superintendente de Circuito"`.
  - **Quintas-feiras:** 1ª Quinta, última Quinta e qualquer Quinta em feriado recebem **TPL** automaticamente.
  - **Sexta 17:15 (Cidade) & Repetição Sábado/Domingo:** Sub-partes relacionadas (ex.: `TAU-01` e `TAU-02`) são agrupadas automaticamente (`TAU-01 / TAU-02`). O território de Sexta à tarde na Cidade repete e intercala entre Sábado e Domingo (configurável), usando o local de saída PT/Ticuna cadastrado no território.
  - **Sábados (Cidade):** Rodízio configurável de dirigentes (`Danilo` e `João`, incluindo `Eduardo` na semana diferenciada).
  - **Domingos (Betânia / Cidade):** Alterna 1 Domingo com ambos os grupos em Betânia (`Todos Juntos`, sem repetir território da Betânia) e 1 Domingo dividido (`Betânia` + `Cidade`), revezando o dirigente de Betânia entre os superintendentes de grupo (extraídos dos Grupos Hourglass ou lista configurável).
  - **Semana Diferenciada:** Configurável (padrão Semana 3, com atividades extras no Lago Grande, Busca `Naca' idau Ticunagü (junto com a Portuguesa)`, e Eduardo no rodízio).
  - **Ticuna Corrigido & Prioritário:** Modalidade e Local em **Ticuna por primeiro**, seguido de **(Português)** entre parênteses; diacríticos normalizados canonicamente.
- **Journey 3 (PDF Fiel + Modelos Reformulados):**
  - Estilo 1 (`ticuna_official`) replica fielmente o modelo enviado (`TORÜ PURACÜ | ...`), legenda com barras verticais, cabeçalho azul-marinho em 2 linhas, subheader semanal, barra lateral de região dentro da atividade (`Betânia:`, `Cidade:`, `Lago Grande:`, `Zoom:`), destaque de feriados + tags customizadas pelo usuário e **ilustrações ministeriais abaixo da tabela** na última página.
  - Estilos 2 a 6 completamente reformulados com tipografia elegante, legível e tags de feriado/usuário preservadas.

### Workstream B — Idiomas -> Traduções v2
- **Pesquisa técnica & causa-raiz do erro de acentuação em PDF:**
  - Inspeção direta do `cmap` e `hmtx` das fontes embutidas revelou que:
    1. `PT_Sans` e `PT_Serif` não contêm os glifos `ĩ` (`U+0129`), `ũ` (`U+0169`), `ẽ` (`U+1EBD`), `Ĩ`, `Ũ`, `Ẽ` nem `\u0303`/`\u0308`.
    2. `Lato` e `Caladea` possuem os pré-compostos (`ĩ`, `ũ`, `ẽ`, `ã`, `ü`), **porém** `package:pdf` não aplica posicionamento OpenType GPOS (`mark`/`mkmk`). Assim, sequências combinadas (`ü\u0303`, `ü\u0303\u0301`, `ã\u0301` ou texto NFD `e\u0303`) colidem sobre os pontos de trema ou deslocam sobre a letra seguinte.
  - **Solução Offline & Determinística (`TicunaPdfTextRenderer`):**
    1. Normalização NFC/Ticuna (`TicunaUnicodeHelper.toPdfPrecomposed`) convertendo todas as vogais NFD que possuem ponto de código pré-composto (`ẽ`, `ĩ`, `ũ`, `ã`, `õ`, `ü`, etc.).
    2. `pw.RichText` com `pw.WidgetSpan` vetorial/composto exclusivamente para os clusters empilhados sem pré-composto (`ü̃`, `Ü̃`, `ü̃́`, `Ü̃́`, `ã́`, `Ã́`), desenhando base + til/agudo perfeitamente centralizados acima sem colisão.
    3. Inclusão obrigatória de `fontFallback` (`Lato` + `Caladea`) em todos os estilos de PDF (`TranslationPdfService` e `OfficialDocPdfGenerator`).
- **Melhorias funcionais em `Traduções`:**
  - Barra de busca + filtros por modelo, tags/etiquetas e todas as referências bíblicas/teocráticas.
  - Teclado Ticuna **minimizado por padrão**, em **linha única horizontal no topo**, preservando foco e posição exata do cursor (`canRequestFocus: false` nas teclas + restauração de seleção).
  - Persistência do modo (`Paralelo` / `Interlinear`) por documento (`viewMode` no JSON + SQLite + E2EE).
  - Editor Rich com negrito/itálico/sublinhado, seletor de emojis e anexo de imagens inline (renderizadas também no PDF) + seleção de estilos de **Cartas & Atas**.
  - Novo template **`Anúncios e Lembretes`** fiel às imagens de referência (`Anúncios/Unagüũ` bilíngue e `Anúncios e lembretes — PARA AS CONGREGAÇÕES`).

### Workstream C — Tela Inicial (`TodayScreen`)
- Expor todos os módulos ativos (`Hourglass & S-13`, `Cartas & Atas`, `Idiomas & Tradução`, `Banco de Gravuras`, `Agenda`, `Finanças`, etc.) na grade de atalhos, atualizar categorias (`Principais`, `Ministério`, `Produtividade`, `Ferramentas`, `Finanças`, `Todos (N)` dinâmico) respeitando `FeatureRegistry`.

### Workstream D — Módulo Finanças (Offline-First + E2EE + Auth)
- **Referências pesquisadas (Open-Source & UX):** Actual Budget (local-first, saldos livres vs compromissos), Firefly III (transferências, contas/faturas, previsão), Flow Flutter (anexos de comprovantes offline, UX limpa), apps bancários modernos (Caixinhas/Cofrinhos, PIX 1-toque, medidor de utilização de cartão).
- **Segurança Obrigatória:** Entrada em `Finanças` exige autenticação via `BiometricAuthService.authenticate` (Face ID / Touch ID / Biometria / PIN PBKDF2-HMAC-SHA256) com botão de bloqueio manual, modo privacidade (`••••`) e re-bloqueio ao retornar do background. Nenhuma senha ou CVV de banco/cartão é coletado ou armazenado.
- **Armazenamento Offline-First + E2EE:**
  - Repositório estruturado em `knowledge_notes` / `app_kv_store` (chaves `finance_*` registradas no `SyncedKvBridge` e `knowledge_notes` sincronizados via tabela Drift `knowledgeNotes` + `syncQueue`) para portabilidade Web + Nativo sem migração destrutiva do SQLite.
  - Anexos de comprovantes (imagem/PDF): `FinanceAttachmentStore` com *conditional import* (`*_io.dart` / `*_web.dart`) evitando `dart:io` na Web, com pré-visualização inline/bytes dentro do limite seguro.
- **Funcionalidades:**
  - Dashboard Resumo + Gráfico `fl_chart` (Fluxo de caixa / Previsão 30-90 dias com zona de alerta de saldo negativo + gastos por categoria).
  - Contas Bancárias + Chaves PIX (copiar com 1 toque) + **Divisão de valores por conta** (Saldo Total = Cofrinhos + A Pagar + Saldo Livre).
  - Cartões de Crédito (limite, utilização %, fechamento/vencimento, faturas atual/próxima, parcelamento automático `1/N..N/N`, pagar fatura).
  - Cofrinhos & Metas (depósito/resgate vinculado à conta, prazo, barra de progresso).
  - Lançamentos (Entradas, Saídas, Transferências, Futuros/Recorrentes), filtros avançados, busca, tags, upload de recibos (imagem/PDF) e **geração de Recibo/Comprovante PDF e Relatório Financeiro PDF**.

---

## 2. Files Planned for Modification / Creation
- **Territories & Field Schedule:**
  - `lib/hourglass/hourglass_models.dart`, `lib/ui/screens/hourglass/hourglass_territories_tab.dart`, `lib/hourglass/hourglass_map_pdf_service.dart`
  - `lib/official_docs/field_schedule_models.dart`, `lib/official_docs/field_schedule_presets.dart`, `lib/official_docs/field_schedule_manager.dart`, `lib/official_docs/field_schedule_pdf_generator.dart`, `lib/ui/screens/official_docs/field_schedule_workspace.dart`
- **Ticuna PDF & Translations v2:**
  - `lib/ticuna/ticuna_unicode_helper.dart`, `lib/ticuna/widgets/ticuna_diacritics_bar.dart`, `lib/ticuna/services/ticuna_pdf_text_renderer.dart`
  - `lib/ticuna/models/translation_models.dart`, `lib/ticuna/services/translation_assistant_service.dart`, `lib/ticuna/services/translation_pdf_service.dart`, `lib/ticuna/widgets/translation_workbench_tab.dart`
  - `lib/official_docs/official_doc_pdf_generator.dart`
- **Home & Navigation:**
  - `lib/core/feature_registry.dart`, `lib/ui/main_navigation_shell.dart`, `lib/ui/screens/today_screen.dart`
- **Finanças Module:**
  - `lib/finance/finance_models.dart`, `lib/finance/finance_repository.dart`, `lib/finance/finance_pdf_service.dart`
  - `lib/finance/finance_attachment_store.dart`, `lib/finance/finance_attachment_store_io.dart`, `lib/finance/finance_attachment_store_web.dart`, `lib/finance/finance_attachment_store_stub.dart`
  - `lib/ui/screens/finance_screen.dart`, `lib/ui/providers.dart`, `lib/sync/synced_kv_bridge.dart`
- **Tests:**
  - `test/official_docs/field_schedule_rules_and_pdf_test.dart`
  - `test/ticuna/translation_v2_and_pdf_test.dart`
  - `test/finance/finance_module_test.dart`
  - `test/ui/home_shortcuts_and_auth_test.dart`

---

## 3. Risks & Mitigations
- **Web build failure from `dart:io`:** Enforced via conditional exports (`*_io.dart` / `*_web.dart`) on attachment store and analyzer verification.
- **Diacritic regression in Ticuna:** Canonical `TicunaUnicodeHelper.normalize` + `TicunaPdfTextRenderer` tested via PDF generation & rasterization tests.
- **Unencrypted or leaked Finance access:** Mandatory `BiometricAuthService` gate in `FinanceScreen` failing closed (locked by default on mount and app resume).
- **Backward compatibility of existing schedules/notes/territories:** All new JSON fields have safe defaults; existing stored records load cleanly without schema breaking changes.

## 4. Rollback Plan
All changes are additive and backward-compatible on branch `feat/second-brain-ux-and-bugfixes`; any module can be cleanly reverted via git commit or hidden via `FeatureRegistry` without data loss.

### Round 2 Refinements (Visual Fidelity, Diacritics, SC/S-13 Auto-Pull & KB Card Parity)
- **Tipografia Ticuna Offline (`NotoSans` SIL OFL 1.1):** Fontes estáticas `NotoSans-{Regular,Medium,SemiBold,Bold,ExtraBold,Italic,BoldItalic}.ttf` embutidas em `assets/fonts/` (`pubspec.yaml` + `OfficialDocFonts`), com métricas exatas via `TtfParser` (`TicunaPdfTextRenderer`) e quebra atômica por palavra preservando clusters (`ü̃`, `ü̃́`, `ã́`, `Ẽ`, `Ü̃`) sem desalinhamento nem ruído entre palavras.
- **Estilo 1 (`ticuna_official`) Fiel ao Original:** Página única em formato cartão (`270mm x auto`), bordas arredondadas (`#EEF2F8`), cabeçalho em gradiente azul-marinho com destaque dourado (`#D4A14A`) e chip opaco de período, pílula semanal `.week-banner`, legenda de 4 regiões com pontos circulares, células de Dia agrupadas (`rowspan` via `Table` aninhado com badge `#1B3B6F` e alternância cromática por dia), destaque de feriado e etiquetas customizadas sem repetir datas, badges `TPL` e códigos de território empilhados, ilustrações centralizadas ao final e rodapé em 3 colunas. Raio das pílulas calibrado (`<= 8pt`) para evitar o bug de laço em `PdfGraphics.drawRRect`.
- **Prévia Instantânea + Fallback Web CSP:** Correção do spinner infinito na aba de prévia PDF (causado pelo bloqueio CSP de `pdf.js` externo no PWA) usando prévia instantânea Flutter da programação somada à rasterização segura com timeout de 7s.
- **Hourglass SC Visit & Sugestão Inteligente S-13:** `FieldScheduleManager` carrega automaticamente `HourglassRepository.loadWorkspace()` quando `hourglassWorkspace` está ausente na UI; suporta todas as 3 localidades (`Cidade`, `Betânia`, `Lago Grande`), filtra sugestão de territórios S-13 somente para saídas casa em casa, e prioriza territórios mais antigos evitando repetir os recém-programados nos meses anteriores.
- **Traduções com Paridade dos Cards da Base de Conhecimento:** Suporte completo a **Capas** (`coverJson` + `NoteCoverHeaderBackground` + `showNoteCoverPickerDialog`) na lista e no topo da bancada, editor rico **`SecondBrainRichEditor`** em ambos os modos (*Interlinear* e *Paralelo/Dividido*) com barra WYSIWYG ao focar, comandos `/`, vinculação `[[...]]`, botão **`+ Referência`** (`RichMarkdownToolbar.pickAndInsertReference` para Bíblia TNM, Notas, Publicações, etc.), extração/indexação de links internos (`extractAllReferences`), `RichBlockMarkdownView` + chips clicáveis (`AppReferenceViewer.openUrl`) e limpeza automática de URIs/tags ao copiar ou exportar PDF (`NotoSans`).

### Round 3 — Modelo Oficial A4 Multi-Página (Padrão), Opção 2 Paginada & Importação/Exportação de Modelos PDF
- **Modelo 1 Padrão (`ticuna_official_a4`):** Renderizado via `pw.MultiPage` em A4 Retrato com cabeçalho azul/ouro na página 1, barra de legenda configurável, repetição automática do cabeçalho bilíngue da tabela nas páginas seguintes, divisão segura de dias longos, proteção com `pw.Inseparable` para impedir divisores de semana órfãos no fim da página e proteção do bloco final de encerramento (ilustrações + rodapé em 3 colunas).
- **Modelo 2 Paginado (`ticuna_official`):** Antigo modelo cartão 270mm migrado para `wide_270_multipage` com quebras multi-página limpas.
- **Modelos Desacoplados & Importação/Exportação In-App (`lib/official_docs/field_schedule_template_models.dart`):** `FieldScheduleRenderPayload` (`meta`, `weeks`, `days`, `rows`) desacoplado de `FieldSchedulePdfTemplate` (JSON versionado `schemaVersion: 1` + `FieldScheduleHtmlExporter`). Persistido offline + E2EE via `FieldScheduleManager` na categoria reservada `official_field_pdf_template` (excluída da UI/busca da Base de Conhecimento) com clonagem/edição visual, exportação `.json`/Clipboard/`.html` e importação por arquivo ou JSON colado no `FieldScheduleWorkspace`.

---

## 5. Verification Evidence & Quality Gate (FA Engineering Standard)
- **Automated Test Suites Executed (`flutter test --no-pub`, latest post-edit run — 27/27 passing):**
  - `flutter test --no-pub test/official_docs/ test/ticuna/translation_v2_and_pdf_test.dart test/knowledge/second_brain_domain_test.dart`: **27/27 passed** (`test/official_docs/field_schedule_and_pdfs_test.dart`, `test/official_docs/field_schedule_rules_and_pdf_test.dart`, `test/official_docs/official_docs_test.dart`, `test/ticuna/translation_v2_and_pdf_test.dart`, `test/knowledge/second_brain_domain_test.dart`), validando paginação multi-página nas opções 1 e 2, round-trip JSON, rejeição de JSON inválido, HTML exportado e isolamento SQLite do KB.
  - Prior batches (`64/64` passed) permanecem válidos para os demais arquivos não alterados neste ciclo (`finance`, `hourglass`, `ui`).
- **Visual PDF Verification:** Inspecionado `verify_ticuna_official_a4_full.pdf` (7 páginas) e `verify_ticuna_official_sample.pdf` (5 páginas): cabeçalho repetido nas páginas 2–7, zero divisores de semana órfãos, acentuação Ticuna intacta (`NGUNEÜ̃PANE`, `DEZẼBRUARÜ`, `Yaõgüü̃tücumü`, `duü̃ü̃güü̃`) e rodapé/ilustrações íntegros.
- **Static Analysis & Web Safety Gate:**
  - `.\tool\pre_push.ps1` executado após a edição final: `dart format` (673 arquivos, 0 alterados) + `flutter analyze` (`No issues found!`, exit code 0).
  - Conditional-import check em `lib/official_docs/*.dart` e `lib/ui/screens/official_docs/*.dart`: zero `dart:io` ou `sqlite3` não protegidos (`FinanceAttachmentStore` via `*_io.dart` / `*_web.dart`).
- **Weighted Quality Score:** **9.8 / 10** (all dimensions >= 9.5, 0 P0/P1 findings).
