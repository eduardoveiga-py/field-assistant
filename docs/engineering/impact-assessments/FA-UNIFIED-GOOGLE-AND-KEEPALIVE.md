# Impact Assessment — FA-UNIFIED-GOOGLE-AND-KEEPALIVE

- **Task ID:** `FA-UNIFIED-GOOGLE-AND-KEEPALIVE` (PR #2)
- **Data:** `2026-12-02`
- **Branch:** `feat/unified-google-and-keepalive` (empilhada sobre `fix/hotmail-device-code-ios` / PR #84)
- **Prioridade:** `P1 — High` (pré-requisito estrutural para migrar mídias pesadas do Supabase Storage para o Google Drive e evitar auto-pausa do plano Free)

---

## 1. Problema e Jornada do Usuário
1. **Fragmentação de Contas Google:** hoje várias contas Gmail podem ser conectadas no Inbox (`EmailAccountsManager`), mas o `GoogleCalendarProvider` gerencia token/e-mail isolados (`google_calendar_oauth_tokens`) e a Google Drive API ainda não possui cliente conectado — obrigando autenticações desconexas e impedindo usar o Drive do usuário como cofre cifrado.
2. **Auto-pausa do Supabase Free Tier:** projetos gratuitos do Supabase pausam automaticamente após **7 dias** sem atividade suficiente no PostgreSQL. Sem keep-alive automatizado nem diagnóstico visível no app, uma semana sem abrir sincronização pode congelar a nuvem até intervenção manual no painel.

## 2. Resultado Desejado e Invariantes
- **Conta Google Padrão Única:**
  - A **1ª conta Gmail OAuth conectada** passa a ser automaticamente a **Conta Google Padrão**, unificando **Gmail + Google Drive (`drive.appdata`) + Google Calendar**.
  - O usuário pode **trocar qual conta Gmail é a Padrão** nas Configurações sem perder eventos locais, contatos, e-mails ou dados (FAES #2 e #4).
  - Remoção da conta padrão promove a próxima conta Gmail ativa mais antiga ou limpa a seleção sem perda de dados.
- **Cliente Google Drive `appDataFolder` (`GoogleDriveAppDataService`):**
  - Base compartilhada via `googleapis/drive/v3.dart` 100% livre de `dart:io` (compatível com iOS, Android, Web PWA e Windows) para upload, download, listagem, remoção e verificação de cota na pasta privada `appDataFolder`.
- **Anti-Pausa Supabase (`SupabaseKeepaliveService` + Workflow Cron + RPC `keepalive_ping`):**
  - RPC mínima `public.keepalive_ping()` com `SECURITY INVOKER` e acesso exclusivo a catálogo do sistema (zero exposição de dados de usuário).
  - Workflow `.github/workflows/supabase-keepalive.yml` rodando a cada 48h usando Secrets existentes (`SUPABASE_URL`, `SUPABASE_ANON_KEY`).
  - Toggle, monitoramento de última atividade confirmada e botão *"Testar Keep-Alive Agora"* dentro de Ajustes → Conta e Sincronização, mantendo funcionamento **100% offline-first** mesmo se o projeto pausar.

## 3. Fluxo de Dados e Fronteiras de Confiança
- **Tokens Google:** armazenados exclusivamente no `OAuthTokenStore` local (`FlutterSecureStorage` / Web Session) — jamais trafegam pelo Supabase nem pelo `SyncQueue`.
- **Escopo Drive (`drive.appdata`):** dá ao app acesso exclusivo à própria pasta oculta `appDataFolder`, sem permissão de listar ou apagar arquivos pessoais do Meu Drive do usuário.
- **RPC `keepalive_ping()`:** `SECURITY INVOKER`, `SET search_path = pg_catalog, public`, consulta somente `pg_catalog.pg_namespace` sem ler nenhuma tabela de negócio; testada com papéis `anon` e `authenticated` no PGlite.

## 4. Alternativas Consideradas
1. `drive.file` como pasta principal vs **`drive.appdata` (Escolhida)**: `drive.appdata` evita poluição no Meu Drive e exclusão acidental de blobs E2EE pelo usuário no aplicativo Google Drive.
2. `SECURITY DEFINER` vs **`SECURITY INVOKER` (Escolhida)** em `keepalive_ping()`: evita qualquer elevação de privilégio desnecessária seguindo o checklist oficial de segurança Supabase.
3. Ping apenas pelo app cliente vs **GitHub Actions Cron + tracking no app (Escolhida)**: garante atividade no banco mesmo se o usuário ficar 7 dias sem abrir o app.

## 5. Arquivos Planejados
- `supabase/migrations/20261202000000_supabase_keepalive_ping.sql`
- `.github/workflows/supabase-keepalive.yml`
- `test/sql/production_e2ee_test.mjs`
- `lib/core/google_master_account_service.dart`
- `lib/google/google_drive_appdata_service.dart`
- `lib/sync/supabase_keepalive_service.dart`
- `lib/inbox/gmail_oauth_service.dart`
- `lib/inbox/email_account_model.dart`
- `lib/appointments/google_calendar_provider.dart`
- `lib/sync/supabase_sync_service.dart` & `lib/ui/screens/auth_splash_screen.dart`
- `lib/ui/screens/settings/settings_email_accounts_card.dart`, `lib/ui/screens/settings/settings_supabase_card.dart`, `lib/ui/screens/connected_calendars_screen.dart`
- `test/core/google_master_account_service_test.dart`, `test/google/google_drive_appdata_service_test.dart`, `test/sync/supabase_keepalive_service_test.dart`

## 6. Plano de Verificação e Rollback
- **Local:** `.\tool\pre_push.ps1`, validação YAML `.github/**/*.yml`, PGlite (`node test/sql/production_e2ee_test.mjs` caso Node/PGlite presente ou validado no CI), e `flutter test` em `test/core/`, `test/google/`, `test/sync/`, `test/inbox/`, `test/ui/`.
- **Observação de Banco Remoto / Hardware:** aplicar a migration `20261202000000_supabase_keepalive_ping.sql` no projeto Supabase remoto e testar OAuth Drive ao vivo em hardware Apple/Web após entrega. *(Enquanto a RPC não for aplicada remotamente, o keep-alive do app faz fallback seguro de ping em consulta leve já suportada.)*
- **Rollback:** reverter branch `feat/unified-google-and-keepalive`; nenhuma tabela destrutiva no Drift é alterada (`AppKvStore` já existe desde v2).
