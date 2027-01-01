# Impact Assessment: Novo Layout S-26 (Dez/2026+), Confronto de Outra Conta (Betel) e Detecção Dinâmica de Posições

**Data:** 2027-01-01  
**Branch:** `feat/s26-betel-confronto-dynamic` (baseada em `origin/feat/second-brain-ux-and-bugfixes`, PR #90)  
**Escopo:** Contas da Congregação (`hourglass`), Extrator/Analisador de PDF (`pdf_text_extractor.dart`), Serviço de Carimbo PDF (`pdf_annotation_service.dart`), Interface de Confronto (`congregation_accounts_tab.dart`)

---

## 1. Problema e Objetivo

A partir de **dezembro de 2026**, o formulário oficial **Folha de Contas (S-26)** emitido pelo JW Hub mudou de layout e regra de remessa:

1. **Nova regra de remessa com saldo mantido em Betel:**
   - Quando o saldo mantido em Betel / donativos eletrônicos (`donate.jw.org`) é suficiente, a remessa é quitada por ele (`R$ 0,00` retirado da conta bancária principal).
   - Quando não é suficiente, utiliza-se o saldo em Betel e completa-se a diferença com fundos da conta bancária principal.
2. **Novo bloco "CONFRONTO DE OUTRA CONTA — FUNDOS MANTIDOS EM BETEL" (itens 1–8):**
   - Exibido lado a lado com o quadro **CONFRONTO — CONTA BANCÁRIA (itens 1–9)**.
   - Possui data de preenchimento (desenhada como underscores `________` no PDF do Safari/Quartz), itens 1–4, tabela de saques não registrados (item 5, Descrição + Valor, até 7 linhas), itens 6–8.
   - O item 8 deve igualar o campo `Total` da categoria `OUTRA CONTA` no quadro `RESUMO`.
3. **Quebra de página e deslocamento vertical dinâmico:**
   - Em meses com mais lançamentos, os quadros de confronto mudam de posição vertical e podem quebrar entre páginas (ex.: no PDF de dez/2026 anexado, itens 1–6 da Conta Bancária e 1–8 de Outra Conta ficam na página 2, enquanto itens 7–9 da Conta Bancária e o `RESUMO` ficam na página 3).
4. **Retrocompatibilidade total com meses anteriores (até nov/2026):**
   - Meses antigos continuam usando o layout de coluna única (`CONFRONTO — CONTA BANCÁRIA`, sem `OUTRA CONTA`) e precisam continuar podendo ser editados e re-estampados normalmente.

## 2. Evidência do PDF Real Anexado (Dezembro/2026)

Arquivo: `Folha_de_Contas_(S-26)_--_Contas_--_JW_Hub.pdf` (`%PDF-1.3`, 3 páginas, A4 `595.28 × 841.89 pt`, gerado por Quartz/Safari com `/Encoding /MacRomanEncoding`, fontes `/TT1`, `/TT2`, `/TT5`, matrizes `q/Q/cm` invertidas, linhas desenhadas via `re f` e `________` para a data da coluna direita).

Valores conferidos diretamente nas streams:
- **Entradas:** Anterior `0,00` | Entrada `515,00` | Saída `515,00` | Total `0,00`
- **Conta:** Anterior `1.213,54` | Entrada `500,16` | Saída `617,50` | **Total `1.096,20`** (alvo do item 9 da Conta Bancária)
- **Outra Conta (Betel):** Anterior `0,00` | Entrada `135,00` | Saída `0,00` | **Total `135,00`** (alvo do item 8 de Outra Conta)
- **Saldo Disponível no Final do Mês:** `1.231,20` (`1.096,20 + 135,00`)
- **Remessa `Para Betel – #844410`:** De donativos eletrônicos `230,00` (`50,00` obra mundial + `180,00` resolução) | Da conta principal da congregação `0,00`
- **Depósito em Betel (`Deposit to Account - 844410`):** `135,00`

### Coordenadas reais medidas (normalizadas `0..1`, origem topo-esquerdo)
- **Página 2 — Coluna Esquerda (`CONFRONTO — CONTA BANCÁRIA`):**
  - Data (`re f`): `x=0.2536..0.4529`, `y=0.3457`
  - Itens 1..4 (`re f`): `x=0.3362..0.4542`, `y=0.3859, 0.4330, 0.4667, 0.4870`
  - Item 5 (7 linhas): `ref x=0.1106..0.2891`, `val x=0.3117..0.4236`, `y=0.6366..0.8077`
  - Item 6 (`re f`): `x=0.3362..0.4542`, `y=0.8747`
- **Página 2 — Coluna Direita (`CONFRONTO DE OUTRA CONTA — FUNDOS MANTIDOS EM BETEL`):**
  - Data (`________`): `x=0.7262..0.896`, `y=0.3426`
  - Itens 1..4 (`re f`): `x=0.7788..0.8967`, `y=0.3859, 0.4330, 0.4667, 0.4870`
  - Item 5 (7 linhas): `desc x=0.5532..0.7317`, `val x=0.7543..0.8662`, `y=0.5626..0.7338`
  - Itens 6..8 (`re f`): `x=0.7788..0.8967`, `y=0.7809, 0.8146, 0.8613`
- **Página 3 — Coluna Esquerda (continuação):**
  - Itens 7..9 (`re f`): `x=0.3362..0.4542`, `y=0.0742, 0.1213, 0.1684`

## 3. Comportamento Atual e Limitações

1. `PdfAnnotationService.buildConfrontoAnnotationsOnS26Page2` usa coordenadas fixas (`y=0.1559..0.7858`) de uma única página e ignora completamente a coluna direita (`CONFRONTO DE OUTRA CONTA`) e quebras de página.
2. `PdfTextExtractor` só reconhece fontes `/(F\d+)` e não aplica pilha de transformações `q/Q/cm`, nem decodifica `MacRomanEncoding`, portanto falha ao extrair coordenadas/linhas e texto completo de PDFs gerados pelo Safari/Quartz.
3. `CongregationBankReconciliation` só modela itens 1–9 da Conta Bancária (sem `otherAccount` para itens 1–8 de Betel).
4. `CongregationMonthlyLedger` não separa `CONTA Total`, `OUTRA CONTA Total`, `Saldo Extrato Betel`, `Remessa via Betel` e `Complemento via Banco`.

## 4. Jornada do Usuário e Fluxo de Dados

1. Usuário importa o `S-26.pdf` (novo de Dez/2026+ ou antigo até Nov/2026) → `PdfTextExtractor.parseAccountPdf` lê `CONTA`, `OUTRA CONTA`, `SALDO DISPONÍVEL`, `Remessa via Betel` e `Complemento via Banco` (sem sobrescrever dados antigos).
2. Usuário abre **Confronto** no cartão do mês:
   - Se **até Nov/2026**: diálogo clássico de coluna única (Conta Bancária 1–9), preservando sugestão de TO-62 pendente no item 5.
   - Se **Dez/2026+**: diálogo com duas abas (**Conta Bancária (1–9)** e **Betel / Outra Conta (1–8)**), validando cada saldo contra o respectivo `Total` do `RESUMO` do S-26 e explicando a regra de uso do saldo em Betel + complemento bancário.
3. Ao clicar em **Salvar e escrever no S-26**:
   - Os dados são salvos offline em `knowledge_notes` (`hourglass-cong-accounts-v1`) e enfileirados em `sync_queue`.
   - `PdfTextExtractor.detectConfrontoLayout` analisa todas as páginas do `S-26` original limpo, detecta se é layout antigo (1 coluna) ou novo (2 colunas), localiza cada linha de preenchimento real (`re f`, `m/l S` ou `____`) e acompanha quebras de página.
   - Se houver mais de 2 páginas ou quebra entre páginas, mostra confirmação visual com miniaturas de todas as páginas detectadas antes de gravar.
   - `PdfAnnotationService.stampConfrontoOnS26WithLayout` grava cada valor alinhado exatamente sobre a sua linha (com alinhamento à direita nos valores monetários e truncamento seguro nas descrições) e salva a nova versão no slot `s26`.
4. Meses antigos sem `CONFRONTO DE OUTRA CONTA` ou PDFs escaneados sem vetor caem graciosamente na detecção de coluna única ou nas coordenadas calibradas legadas.

## 5. Arquivos Afetados

| Arquivo | Mudança |
|---|---|
| `lib/hourglass/congregation_accounts_models.dart` | Adicionar `CongregationOtherAccountReconciliation`, campo opcional `otherAccount` em `CongregationBankReconciliation`, e campos opcionais (`saldoContaS26Cents`, `saldoOutraContaS26Cents`, `saldoExtratoBetelCents`, `remessaViaBetelCents`, `remessaViaBancoCents`) em `CongregationMonthlyLedger`, mantendo serialização retrocompatível e alertas específicos para Dez/2026+. |
| `lib/hourglass/pdf_text_extractor.dart` | Adicionar suporte a `q/Q/cm`, fontes `TT\d+`/`F\d+`/`C\d+`, `MacRomanEncoding`, detecção de linhas horizontais (`re f`, `m/l S`, `____`), `detectConfrontoLayout` multi-página com detecção automática de layout antigo vs novo, e aprimorar `_parseS26` para os novos totais/lançamentos de Dez/2026+. |
| `lib/pdf/pdf_annotation_service.dart` | Adicionar `maxWidthScale` e `alignRight` opcionais em `PdfOverlayAnnotation`, adicionar `buildConfrontoAnnotationsFromLayout` e `stampConfrontoOnS26WithLayout` mantendo `buildConfrontoAnnotationsOnS26Page2` / `stampConfrontoOnS26` intactos para retrocompatibilidade. |
| `lib/ui/screens/hourglass/congregation_accounts_tab.dart` | Atualizar `_openReconciliationDialog`, `_stampReconciliationIntoS26`, `_extractPdfIntoMonth`, `_editMonthlyLedgerDialog` e resumo mensal para suportar Outra Conta (Betel), regra de remessa Dez/2026+, confirmação visual multi-página e meses anteriores intactos. |
| `test/hourglass/congregation_accounts_test.dart` | Testes de modelo, retrocompatibilidade JSON, alertas Dez/2026+, parsing S-26 Dez/2026+ (incluindo o PDF real embutido ou sintético Safari/Quartz + Skia/Chrome) e layout antigo. |
| `test/pdf/saved_signatures_and_stamp_test.dart` | Testes de `buildConfrontoAnnotationsFromLayout` e carimbo multi-página (Página 2 + Página 3, alinhamento à direita, coluna única legada e deslocamento vertical dinâmico). |

## 6. Segurança, Dados, Migração e Rollback

- **Zero migração de schema Drift/SQLite:** todos os novos campos ficam em JSON opcional dentro do slice já sincronizado `knowledge_notes` (`hourglass-cong-accounts-v1`).
- **Retrocompatibilidade:** JSONs antigos sem os novos campos desserializam com valores padrão (`0` / `null`).
- **Preservação do PDF original:** `preserveOriginalBytesIfMissing` continua guardando o `S-26` limpo antes do primeiro carimbo, permitindo re-edição infinita sem sobrepor tinta.
- **Web-safety:** nenhuma importação de `dart:io` ou `sqlite3`; usa apenas `dart:convert`, `dart:math`, `dart:typed_data` e `package:archive`.
- **Rollback:** basta reverter o branch/commit; como todos os campos novos são opcionais e ignorados por versões antigas, nenhum dado existente é corrompido.

## 7. Plano de Testes

1. `dart format --output=none --set-exit-if-changed lib test integration_test`
2. `flutter analyze`
3. `flutter test test/hourglass/congregation_accounts_test.dart test/pdf/saved_signatures_and_stamp_test.dart test/ui/congregation_accounts_widgets_test.dart`
4. Teste automatizado validando a extração de layout e valores **exatamente** contra um PDF sintético multi-página (espelhando o PDF Quartz/MacRoman real de Dez/2026 com quebra entre página 2 e página 3), **um PDF deslocado** (tabela maior mudando Y e jogando tudo para páginas 3–4), **um PDF Chrome/Skia** e **um PDF legado de coluna única** (até Nov/2026).
5. Verificação visual/manual no app: rodar o PDF real anexado diretamente via script de teste Dart local (sem commitar dados pessoais da congregação no repositório público!).

> Nota de privacidade: **NÃO** copiaremos o PDF real da congregação (que contém nome/número/lançamentos reais) para o repositório público GitHub. Usaremos apenas testes sintéticos com dados fictícios no repo, e rodaremos um teste temporário local contra o arquivo em `/home/antigravity/upload/...` para comprovar 100% de precisão na nossa verificação!
