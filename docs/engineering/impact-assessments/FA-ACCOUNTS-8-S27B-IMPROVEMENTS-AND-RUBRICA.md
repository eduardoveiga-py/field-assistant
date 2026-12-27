# Impact Assessment — 8 Melhorias S-27b e Rubrica Moderna por Página em Extratos Bancários

- **ID:** `FA-ACCOUNTS-8-S27B-IMPROVEMENTS-AND-RUBRICA`
- **Data:** 2026-12-26
- **Branch:** `feat/second-brain-ux-and-bugfixes`
- **Escopo:** `lib/official_docs/official_doc_pdf_generator.dart`, `lib/hourglass/congregation_accounts_models.dart`, `lib/hourglass/pdf_text_extractor.dart`, `lib/pdf/pdf_annotation_service.dart`, `lib/ui/screens/hourglass/congregation_accounts_tab.dart`, `test/`.

## 1. Requisitos
1. **Extração dedicada de `TO-62`:** extrair data de envio, confirmação `#` e valor, marcando automaticamente `to62EnviadoNoPrazo` se enviado até o dia 6 do mês seguinte (§ 26).
2. **Checklist "Pronto para Auditoria" (S-25b):** conferência de 1 clique dos 3 meses do trimestre + Aprovações Permanentes + confirmação de S-24 zerado (§ 12).
3. **Sub-verificação em `Carta de Agradecimento` (§ 50.7):** exibir badges separados **Extrato Betel** e **Carta ATV**.
4. **Alerta pós-auditoria de destruição de cópias `S-24` (§ 55):** aviso direto no trimestre/mês quando `S-25b` existir e `s24CopiesDestroyed` estiver pendente.
5. **Painel de retenção legal de 7 anos (§ 52):** mostrar idade do Ano de Serviço arquivado e sinalizar anos ≥ 7 anos para revisão manual (nunca apaga automaticamente).
6. **Alerta automático de donativo em espécie > R$ 30.000 (Ap. C § 5):** capturar maior lançamento individual em espécie (`D`/`O`/`C`) no parser e preservar o maior valor.
7. **Selo de rubrica no chip do mês (§ 5):** destacar visualmente meses cujo extrato anexado ainda não foi rubricado.
8. **Fallback `NotoSans` no PDF:** adicionar `noto_sans` ao `fontFallback` de `OfficialDocPdfGenerator` e nos carimbos de `PdfAnnotationService` para eliminar avisos de glifos `•`, `—`, Ticuna.
9. **Rubrica moderna e estilosa em TODAS as páginas do Extrato Bancário:** usar assinatura salva (`SavedSignaturesStore`) ou nome em cursiva, barra fina abaixo com **`SECRETÁRIO`** e **`RUBRICADO • DD/MM/AAAA`**, escolhendo automaticamente o canto mais limpo (menor densidade de pixels escuros) em cada página, com prévia visual e opção de troca manual de posição. Preserva cópia limpa original (`doc_orig_bytes_*`).

## 2. Segurança e Compatibilidade
- Sem alterações de schema Drift/Supabase; novos campos JSON (`s24ZeroConfirmed`, `to62SubmittedDate`) são opcionais e retrocompatíveis.
- Nenhuma exclusão automática de arquivos com 7+ anos.
- Rollback seguro via `git revert`.
