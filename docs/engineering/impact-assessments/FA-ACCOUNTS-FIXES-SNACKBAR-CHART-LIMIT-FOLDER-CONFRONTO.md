# Impact Assessment — Contas da Congregação (S-27b): SnackBar, Gráfico 12m, Saldo Limite, Máscara BRL, Pasta Inteira, Obra Mundial e Página do Confronto

- **ID:** `FA-ACCOUNTS-FIXES-SNACKBAR-CHART-LIMIT-FOLDER-CONFRONTO`
- **Data:** 2026-12-26
- **Branch:** `feat/second-brain-ux-and-bugfixes`
- **Escopo:** `lib/core/app_theme.dart`, `lib/hourglass/`, `lib/pdf/`, `lib/ui/screens/hourglass/`, testes unitários/widget em `test/hourglass/`, `test/pdf/`, `test/ui/`.

## 1. Problema e Resultado Esperado
1. **SnackBar persistente e ilegível:** Em Flutter 3.47.8 (Material 3), `SnackBar` com `SnackBarAction` usa `persist: true` por padrão, nunca fechando automaticamente; além disso, `AppTheme` não define `snackBarTheme`, deixando o botão `"Visualizar"` com baixo contraste (texto claro sobre fundo branco no tema escuro). Resultado: fechar automaticamente (`persist: false`, duração explícita, ícone fechar) e alto contraste em todos os temas.
2. **Média mensal e Saldo Limite zerados na Web + gráfico 12m incorreto:**
   - **Causa-raiz crítica:** `1 << 60` em `SaldoLimiteBand.projectedMonthlyAverageCents` e `CongregationAccountsState.computeSaldoLimiteBand` avalia para `0` em JavaScript (`dart2js`), fazendo `.clamp(0, 0)` zerar a média mensal, faixa 2×–3× e projeção anualizada mesmo com `R$ 8.362,46` somados!
   - **Janela de 12 meses:** Com dados de Dez/2025 a Nov/2026 e Dez/2026 ainda vazio, `last12Months` ignorava Dez/2025 (mostrando 11/12 meses).
   - **Gráfico:** Rótulo `2.1k` sobreposto a `2.0k` devido a `maxY` não múltiplo do intervalo; linha azul (`Saldo Extrato`) caía para `0` nos meses onde apenas `S-26`/`S-30` foram importados.
   - **Número da congregação duplicado:** `(154484) (154484)` quando o nome já contém o número.
3. **Sugestão inteligente de Saldo Limite (2× a 3×) + máscara monetária:**
   - Sugerir um valor apropriado entre `2×` e `3×` com base na volatilidade/picos mensais das despesas regulares (`D + G`, sem `GP`), arredondado de forma limpa e estritamente dentro da faixa `[2×, 3×]`.
   - Reutilizar `BrazilCurrencyInputFormatter` e `FinanceFormatters.parseCents` (já existentes em `lib/finance/`) em todos os campos monetários de Contas da Congregação.
4. **Anexar pasta inteira para itens múltiplos:**
   - Adicionar `ReliableFilePicker.pickDirectory()` (Web: `<input type="file" webkitdirectory multiple>`; Nativo: `FilePicker.getDirectoryPath()` + listagem ordenada filtrando lixo de sistema; Stub seguro).
   - Exibir botão **Pasta** ao lado de **Anexar** em slots com múltiplos arquivos (`!spec.storeInMonthRoot`).
5. **Donativos para a Obra Mundial (caixas) em Dados Financeiros:**
   - Separar explicitamente `[O] Donativos Obra Mundial — Caixas` de `Resolução de donativo mensal` no parser (`S-26` e `S-30`), exibir `Obra Mundial (caixas)` no card **Dados Financeiros** e manter retrocompatibilidade total com JSON existente.
6. **Confronto na folha errada (ex.: outubro com 3 páginas):**
   - Extrair texto por página (`WebPdfRasterizer.extractTextByPage` na Web e `PdfTextExtractor.extractTextByPage` em Dart puro).
   - Detectar a página de Confronto por pontuação de termos oficiais; se não detectada por texto, usar **por padrão a última página** (`pages.length - 1`).
   - Quando o PDF tiver > 2 páginas ou não houver detecção textual confiável, abrir confirmação rápida com seletor de página + miniatura da página selecionada antes de carimbar.

## 2. Mapa de Componentes e Fluxo de Dados
- UI (`CongregationAccountsTab`, `CongregationAccounts12mChart`) → `CongregationAccountsRepository` → `AppDatabase` (`knowledge_notes`, `knowledge_documents`, `app_kv_store`, `sync_queue`).
- Leitura de PDF: `WebPdfRasterizer` (Web, `pdf.js` local sem `eval`) → `PdfTextExtractor` (Dart puro offline multiplataforma).
- Carimbo de Confronto: `PdfAnnotationService.stampConfrontoOnS26` → `replaceDocumentBytes` (local + fila E2EE).
- Sem alteração de schema Drift/Supabase, sem migração destrutiva, 100% offline-first e retrocompatível.

## 3. Riscos e Compatibilidade
- **Risco:** `1 << 62` também existe em `lib/ui/widgets/finance/finance_card_management_dialogs.dart:227` (fora do escopo desta tarefa — será reportado como follow-up).
- **Risco:** iOS/Web `webkitdirectory` pode variar em dispositivos móveis mais antigos; fallback continua sendo o seletor múltiplo **Anexar**.
- **Rollback:** `git revert` dos commits da tarefa restaura comportamento anterior sem perda de dados (apenas campo opcional `resolucaoMensalCents` com default `0`).

## 4. Plano de Testes
- Testes unitários de `computeSaldoLimiteBand`, `projectedMonthlyAverageCents`, `effective12Months`, sugestão 2×–3×, parser `S-26`/`S-30` (caixas vs resolução), `detectConfrontoPageIndex` (2 págs, 3 págs, sem texto), e JSON retrocompatível.
- Testes de carimbo de Confronto na página 3 (`pageIndex: 2`) e fallback para última página.
- Teste widget de gráfico 12m e tema `SnackBar`.
- Validação completa `.\tool\pre_push.ps1` (`dart format` + `flutter analyze`) e `flutter test` dos módulos afetados.
