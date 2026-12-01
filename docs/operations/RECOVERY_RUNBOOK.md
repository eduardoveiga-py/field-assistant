# Runbook Operacional & Recuperação de Incidentes — Field Assistant

- **Versão de Referência:** `2.2.0+16`
- **Escopo:** Recuperação de backups v3, cofre E2EE (24 palavras / PIN Web), resolução de conflitos no Supabase, troca de conta (`SyncOwnerGuard`), recuperação de banco local e regeneração de mapas offline.

---

## 1. Perda de Acesso / Troca de Dispositivo com E2EE Ativo

1. **Restauração da Chave Mestra:**
   - Em um novo dispositivo após login na mesma conta Supabase, abra **Ajustes > Sincronização e Nuvem > Configurar / Restaurar E2EE**.
   - Selecione **Restaurar Cofre Existente** e informe a **frase mnemônica BIP-39 de 24 palavras**.
   - O sistema valida a frase contra `RecoveryVaultVerifier` no Supabase; uma frase incorreta falha de modo fechado (`SecretBoxAuthenticationError`) sem sobrescrever chaves nem baixar registros incompatíveis.
2. **Desbloqueio por PIN na Web PWA:**
   - Caso a sessão Web exiba bloqueio por PIN rápido (`isWebPinLocked`), informe o PIN na barra superior ou em Ajustes. Caso esqueça o PIN do navegador, restaure a chave usando a **frase de 24 palavras** (a frase re-emite um novo bloqueio local sem afetar a nuvem).
3. **Mídias Adiada (`pending_*_download_*`):**
   - Após restaurar o cofre, se alguma foto, documento PDF ou áudio ainda não estiver disponível no bucket na primeira leitura, `appKvStore` registra `pending_*_download_<id>`. Execute **Sincronizar Agora** em Ajustes ou reabra o app conectado para que `retryPendingMediaDownloads()` conclua a hidratação.

---

## 2. Backup Completo v3 & Recuperação após Falha de Restauração

- **Exportação:** `BackupService.exportEncryptedBackup(...)` expurga automaticamente a `sync_queue` para impedir duplicação ou colisão em dispositivos novos e cifra todo o snapshot com PBKDF2-HMAC-SHA256 (600.000 iterações) + AES-256-GCM.
- **Validação & Staging em 3 Fases:**
  1. `previewBackup(...)` verifica tag GCM/integridade e lista contagens antes de qualquer escrita no SQLite.
  2. `commitRestore(...)` gera snapshot de segurança pré-restore e executa importação em transação única SQLite (`PRAGMA foreign_keys = ON`).
  3. Qualquer erro de schema, truncamento ou disco ausente dispara *rollback* automático preservando 100% dos dados pré-existentes (`RestoreAbortedException`).

---

## 3. Resolução de Conflitos e Travamentos na Fila de Sincronização (`sync_queue`)

1. Abra **Ajustes > Estado da Sincronização > Fila de Sincronização (`SyncQueueManagementSheet`)**.
2. Filtre por **Conflitos** ou **Falhas**:
   - **Desbloquear & Reenviar:** executa `unblockAndResyncPendingQueue()`, reconciliando falsos positivos automáticos (ex.: carimbos idempotentes de `inbox_entries`), consolidando cadeias antigas via `_coalescePendingChanges` e re-executando pull antes do push.
   - **Manter Versão Local:** marca resolução explícita mantendo os dados do dispositivo e incrementando a revisão esperada (`resolveSyncConflictKeepLocal`).
   - **Aceitar Versão da Nuvem:** substitui o registro local pela cópia autoritativa da nuvem (`resolveConflictAcceptRemote` / `resolveAllConflictsAcceptRemote`).
3. **Aviso de Contas Antigas com Clock Dessincronizado (`Clock Skew`):**
   - O motor E2EE ordena pulls de forma monotônica pelo `server_seq` do PostgreSQL e protege gravações com Compare-And-Swap (`revision`), evitando que o relógio adiantado/atrasado de um aparelho sobreescreva dados válidos remotamente.

---

## 4. Banco Local Corrompido ou Erro Crítico `SQLite3MultipleCiphers`

- **Comportamento Fail-Closed:** Caso a chave do Keychain/KeyStore ou a cifra `sqlite3mc` estejam indisponíveis (`LocalDatabaseEncryption`), `constructDb` recusa abrir ou gravar em texto claro e exibe `FatalPersistenceScreen` com instruções de diagnóstico.
- **Procedimento:**
  1. **Não** limpe manualmente os dados do app antes de verificar se há Backup v3 recente ou cofre E2EE + frase de 24 palavras.
  2. Em cenários legítimos de restauração limpa, reinstale o app ou remova o workspace local após confirmar posse do arquivo `.json`/backup v3 cifrado ou das 24 palavras E2EE.

---

## 5. Isolamento entre Contas (`SyncOwnerGuard`)

- Se o usuário tentar autenticar com uma conta B sobre dados locais de uma conta A (`owner_id` diferente na tabela local), `SyncOwnerGuard` **bloqueia a sincronização** automaticamente para evitar mistura de dados/chaves.
- O operador deve:
  - Restaurar login para a Conta A **ou**
  - Exportar um Backup v3 da Conta A e realizar a limpeza explícita do workspace local antes de vincular a Conta B.

---

## 6. Verificação e Regeneração de Mapas Offline (PMTiles / MBTiles)

1. Valide integridade SHA-256 usando [verify_full_extent.py](../../tool/map/verify_full_extent.py) ou as somas em `SHA256SUMS.txt` dos artefatos de release.
2. Caso um pacote `.mbtiles`/`.pmtiles` corrompa ou não passe na verificação SHA-256 (`CorruptedPackageException`), exclua e baixe novamente em **Mapas Offline > Gerenciar Pacotes** ou regenere via [build_alto_solimoes_vector.sh](../../tool/map/build_alto_solimoes_vector.sh).
3. Consulte os logs do servidor loopback local (`127.0.0.1`) caso tiles vetoriais não renderizem; conexões SQLite de mapas são encerradas em `stop()` / `dispose()` para liberar travas no SO.
