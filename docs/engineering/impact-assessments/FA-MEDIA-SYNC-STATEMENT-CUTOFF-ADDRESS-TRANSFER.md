# Impact Assessment: Sincronização Definitiva de Anexos E2EE, Corte Mensal em Extratos (Traço Vermelho) e Transferência Direta de Endereços

**Data:** 2027-01-01  
**Branch:** `feat/s26-betel-confronto-dynamic` (PR #96, empilhado sobre PR #90)  
**Referências do usuário:** `photo-1.png` (erro no iPad ao abrir `S-26 (Confronto).pdf`), `Extrato_Novembro_2026.pdf` (Mercado Pago 3 págs. encerrando com PIX para Associação Torre de Vigia).

---

## 1. Diagnóstico das 3 Frentes

### A. Sincronização de anexos entre dispositivos (Causa Raiz)
Foram identificadas falhas estruturais reais no fluxo `CongregationAccountsRepository` ↔ `SupabaseSyncService` ↔ `GdriveE2eeMediaBridge`:

1. **`loadDocumentBytes` nunca lê arquivos salvos em disco (`!kIsWeb`):**
   - `_downloadEncryptedMediaWithVault` em `lib/sync/supabase_sync_e2ee_media.dart` salva arquivos baixados em `$baseDir/documents/<nome>` e atualiza `knowledge_documents.filePath` (sem gravar `doc_bytes_<id>` no `app_kv_store`).
   - `CongregationAccountsRepository.loadDocumentBytes` só lia RAM cache e `app_kv_store` (`doc_bytes_<id>` / `cong_acc_doc_<id>`). Mesmo com download remoto bem-sucedido no iPad/iPhone/Desktop, retornava `null` e exibia *"ainda não está disponível localmente nem na nuvem E2EE"* (`photo-1.png`).
2. **Arquivo antigo no disco sobrepondo substituição (`replaceDocumentBytes`):**
   - `_readKnowledgeDocumentLocalBytes` lia `doc.filePath` antes de `doc_bytes_<id>`. Após substituir um PDF (ex.: estampar Confronto ou rubricar extrato), o sync podia reenviar o arquivo antigo em disco.
   - Além disso, `_upsertSyncedKnowledgeDocument` não atualizava `filePath` para `doc_bytes://<id>` em `UPDATE`.
3. **Colisão de nomes em disco entre meses distintos:**
   - `_downloadEncryptedMediaWithVault` gravava `documents/${doc.fileName}` sem prefixo `entityId`, permitindo que `S-26 (Confronto).pdf` de um mês sobrescrevesse o de outro mês e falhando com `ArgumentError` caso houvesse caracteres inválidos.
4. **Falha silenciosa de referência Drive ausente e sem descoberta:**
   - Quando `gdrive_media_ref_v1|...` não existia localmente (cursor antigo, revisão pulada pelo checkpoint, ou `pending_drive_upload`), `_downloadMediaPayloadBytes` ignorava o Google Drive e caía direto no Supabase Storage vazio.
   - `downloadEncryptedMediaOnDemand` não consultava `recordSync.readWithRecord` nem buscava o arquivo no `appDataFolder` do Drive (`exactName`).
5. **`flushPendingDriveUploads` incompleto e com upload duplicado:**
   - Não atualizava `cleanPayload['filePath'] = 'gdrive://...'` e reenfileirava `UPDATE` que disparava re-upload duplicado em `_uploadEncryptedMediaIfApplicable`.
   - `GoogleDriveAppDataService.uploadEncryptedBlob` não tratava HTTP `404` de `existingFileId` removido criando novo arquivo.
6. **Cache local obsoleto em atualizações remotas:**
   - Quando um documento já existia localmente e recebia nova revisão remota (`e2ee_drive_file_id` ou `e2ee_media_sha256` diferente), `loadDocumentBytes` devolvia a versão antiga sem checar `pending_doc_download_<id>`.
7. **Falta de disparo de sync e diagnóstico real na UI:**
   - `CongregationAccountsTab` não disparava `supabaseSyncServiceProvider.sync()` após anexar/substituir documentos, dizia *"sincronizado via E2EE"* antes do envio concluir e instanciava `SupabaseSyncService` novo em vez do provider compartilhado.

### B. Extratos divididos entre meses (Traço vermelho + suavização)
- Quando a remessa fecha após a virada do mês (ex.: PIX enviado para `Associação Torre de Vigia`), o extrato cobre parte de dois meses.
- Solução: serviço puro Dart/Web-safe `lib/pdf/statement_cutoff_service.dart` + diálogo interativo `lib/ui/widgets/statement_cutoff_dialog.dart`, acionado por botão direto em cada PDF do slot `extratos_bancarios`.
- Permite posicionar (por toque/arraste ou botões rápidos) linhas vermelhas de **Início do mês (suavizar acima)** e **Fim do mês (suavizar abaixo)** em qualquer página, com:
  - suavização translúcida configurável (35%–78%, padrão 62%) que enfraquece a cor dos lançamentos fora do mês **sem apagar nenhum caractere ou valor**;
  - opção de suavizar automaticamente páginas inteiras antes do início / depois do fim;
  - detecção automática de sugestão de página contendo `Torre de Vigia` / `Betel` via `PdfTextExtractor`;
  - preservação não-destrutiva do extrato original (`preserveOriginalBytesIfMissing`) e persistência das linhas em `doc.sourceMeta['statementCutoffs']` para reedição ou restauração.

### C. Transferência direta de endereços para outro cartão (Mapas)
- `HourglassRepository.transferTerritoryAddress` já existe, mas a UI só o expunha escondido dentro do modal de edição de um endereço individual.
- Solução:
  - Adicionar `transferManyTerritoryAddresses` em `lib/hourglass/hourglass_repository.dart` (transação única no slice de endereços, mantendo ordem e todos os campos/tags/DNC/ciclos).
  - Adicionar botão rápido de transferência **por linha** na lista de endereços do mapa (`hourglass_geojson_map_dialog.dart`) e **modo/diálogo de transferência em lote** (`ActionChip` **Transferir** com busca, selecionar todos/limpar e seletor do cartão destino).
  - Adicionar botão rápido de transferência também em `hourglass_city_addresses_view.dart`.

---

## 2. Riscos e Rollback
- **Sem mudança de schema SQLite ou RLS Supabase:** todas as correções operam sobre estruturas existentes (`knowledge_documents`, `app_kv_store`, `sync_queue`, `sourceMeta`).
- **Web-safety:** nenhuma importação incondicional de `dart:io` ou `sqlite3`.
- **Privacidade:** nenhum arquivo anexado pelo usuário (`photo-1.png`, `Extrato_Novembro_2026.pdf`) será commitado no repositório.
- **Rollback:** `git revert` dos commits desta entrega.

## 3. Bugs Adicionais Descobertos na Verificação e Evidências

1. **`normalizeRemotePayload` perdia chaves `e2ee_*` em `flushPendingDriveUploads`:**
   - Ao reenfileirar uploads pendentes, `_processQueueE2ee` convertia `e2ee_media_storage`, `e2ee_drive_file_id`, etc. para camelCase (`e2eeMediaStorage`, `e2eeDriveFileId`), quebrando a leitura no dispositivo remoto e a guarda contra re-upload.
   - **Correção:** `_processQueueE2ee` agora preserva chaves `e2ee_*` em snake_case e `GdriveE2eeMediaBridge.saveReferenceFromRemotePayload` aceita ambos os formatos (retrocompatibilidade com registros já na nuvem).
2. **Guards `!startsWith('gdrive://')` ausentes em `ticuna_words`/`ticuna_phrases` e `person_photos`:**
   - Após upload para Google Drive, o sync tentava ler `gdrive://...` como arquivo local.
   - **Correção:** guards adicionados e precedência de `audioPath` `gdrive://` preservada em `supabase_sync_e2ee_media.dart`.
3. **PDFs do Mercado Pago com `/Encrypt` (owner lock sem senha de usuário):**
   - `Extrato_Novembro_2026.pdf` possui dicionário `/Encrypt`, impedindo decodificação Dart pura de texto offline (`PdfTextExtractor`). Na Web, `WebPdfRasterizer.extractText` (pdf.js) extrai o texto e habilita a sugestão da página da `Associação Torre de Vigia`; em todas as plataformas, a rasterização e o traço vermelho funcionam normalmente.
4. **Glifos `▼`/`▲` ausentes na fonte Lato:** substituídos por etiqueta limpa em caixa alta sem aviso de fonte.

## 4. Testes Executados
- `dart format --output=none --set-exit-if-changed lib test integration_test` → `0` alterações.
- `flutter analyze --no-pub` nos 15 arquivos tocados/novos → `0` erros, `0` warnings (apenas 4 infos pré-existentes `deprecated_member_use` do SDK Flutter v3.47 em `package:flutter/material.dart`).
- `flutter test test/sync/ test/pdf/ test/hourglass/ test/ui/congregation_accounts_widgets_test.dart` → **308/309** na rodada inicial (a única falha expôs os bugs #1 e #2 acima).
- Reexecução após correção (`gdrive_e2ee_media_bridge_test.dart`, `media_sync_cross_device_fix_test.dart`, `statement_cutoff_service_test.dart`, `hourglass_address_transfer_test.dart`) → **13/13 passaram**.
- Checagem Web-safety nos 12 arquivos `lib/` tocados/novos → limpo (zero `dart:io` ou `sqlite3`).
- **Pendente:** validação ponta a ponta em dois dispositivos reais (iPad + iPhone/Web) para anexar/abrir/substituir documentos, aplicar traço vermelho em extrato real com 2 arquivos e transferir endereços entre cartões.
