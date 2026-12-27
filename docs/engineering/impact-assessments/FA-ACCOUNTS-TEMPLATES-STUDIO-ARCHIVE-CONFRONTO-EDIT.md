# Impact Assessment — Estúdio de Modelos & Timbre (Cartas e Atas), Ícone de Pasta, Confronto Editável (Último Dia do Mês) e Arquivo Corrente S-27b

- **ID:** `FA-ACCOUNTS-TEMPLATES-STUDIO-ARCHIVE-CONFRONTO-EDIT`
- **Data:** 2026-12-26
- **Branch:** `feat/second-brain-ux-and-bugfixes`
- **Escopo:** `lib/ui/main_navigation_shell.dart`, `lib/ui/screens/hourglass_hub_screen.dart`, `lib/hourglass/congregation_accounts_models.dart`, `lib/hourglass/congregation_accounts_repository.dart`, `lib/hourglass/congregation_official_templates.dart`, `lib/ui/screens/hourglass/congregation_templates_editor_dialog.dart`, `lib/ui/screens/hourglass/congregation_accounts_tab.dart`, testes em `test/`.

## 1. Requisitos e Mudanças
1. **Estúdio completo de modelos oficiais e timbre** reutilizando o motor de **Cartas & Atas** (`OfficialDocPdfGenerator`, `OfficialDocFonts`, `OfficialDocLayoutStyle`, `OfficialHeaderProfile`, `SignerSlot`):
   - Edição total de texto, placeholders dinâmicos, `Ref.`, `A/C`, subtítulo, título, endereço, contato, rodapé, numeração de página, cores primária/destaque, fontes independentes (cabeçalho/metadados/corpo/assinatura), tamanho da fonte, justificação e escolha entre os 7 estilos visuais.
   - **10 modelos embutidos baseados no S-27b** + CRUD completo para **criar, editar, duplicar, restaurar padrão e excluir** modelos personalizados.
   - **Assinaturas no rodapé** seguindo exatamente o layout da aba **Cartas & Atas** (título do grupo centralizado, até 3 signatários por linha, assinatura cursiva ou PNG desenhada salva em `SavedSignaturesStore`, nome e função).
2. **Ícone do menu lateral/inferior** de `Pastas de Serviço`: alterado de `Icons.hourglass_bottom` para `Icons.folder_shared` / `Icons.folder_shared_outlined`, alinhado à página inicial (`today_screen.dart`).
3. **Confronto bancário editável e data padrão:**
   - Preserva cópia limpa do `S-26` original em `doc_orig_bytes_<docId>` na primeira gravação de Confronto (impedindo sobreposição de tinta ao editar!).
   - Ação rápida **Editar Confronto** e **Restaurar S-26 original**.
   - Data padrão do Confronto = **último dia do mês** (`lastDayOfMonthBr(monthKey)`), com seletor de calendário na criação e edição.
4. **Arquivo Corrente estritamente conforme S-27b:**
   - Aba **Arquivo Corrente** exibe apenas o último trimestre encerrado (3 meses) + meses subsequentes em andamento (4–6 meses).
   - Nova aba dedicada **Demais Meses** para todos os outros meses (mantendo o gráfico 12m e o cálculo de Saldo Limite cobrindo `effective12Months`).
5. **Revisão S-27b (documentada na resposta):** melhorias recomendadas mantendo 100% dos lançamentos no `hub.jw.org`.

## 2. Compatibilidade & Rollback
- Sem alteração de schema Drift/Supabase; novos campos JSON (`letterheadConfig`, `customTemplates`, `templateOverrides`, `doc_orig_bytes_*`) são opcionais e retrocompatíveis.
- Rollback seguro via `git revert`.
