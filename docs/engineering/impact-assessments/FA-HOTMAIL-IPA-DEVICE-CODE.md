# Impact Assessment — FA-HOTMAIL-IPA-DEVICE-CODE

- **Task ID:** `FA-HOTMAIL-IPA-DEVICE-CODE`
- **Data:** `2026-12-02`
- **Branch:** `fix/hotmail-device-code-ios` (base: `master` em `bd15c33`)
- **Severidade:** `P1 — High` (fluxo principal de conexão/reconexão Hotmail/Outlook bloqueado na versão IPA via LiveContainer)

---

## 1. Problema e Jornada do Usuário
- **Sintoma relatado em produção (`v2.3.0+17` iOS/iPadOS IPA):** ao tentar reconectar ou conectar uma conta **Hotmail / Outlook (`microsoft_graph`)**, o aplicativo abre o navegador Safari para autenticação Microsoft; ao concluir o login e receber o redirecionamento, o Safari exibe:
  > *"O Safari não pode abrir a página porque o endereço é inválido."*
- **Resultado desejado:** permitir conectar e reconectar contas Microsoft pessoais (`@hotmail.com`, `@outlook.com`, `@live.com`) e corporativas dentro do IPA executado no **LiveContainer** (além de Android, Web e Desktop), mantendo 100% da persistência local segura no `OAuthTokenStore` (`FlutterSecureStorage`).

## 2. Comportamento Atual e Evidência
1. `MicrosoftOAuthService` (`lib/inbox/microsoft_oauth_service.dart:43, 158`) fixa `redirectUri = 'ministeriopessoal://oauth2redirect'` e no fluxo nativo executa `launchUrl(authUri, mode: LaunchMode.externalApplication)`, aguardando retorno via `AppLinks().uriLinkStream`.
2. Embora `ios/Runner/Info.plist:66-71` declare `ministeriopessoal` em `CFBundleURLTypes`, o artefato iOS distribuído (`app-release-unsigned.ipa`) roda dentro do contêiner **LiveContainer** (já sinalizado em `docs/auth-return-validation.md`).
3. No **LiveContainer**, o iOS não registra os esquemas de URL customizados do `Info.plist` do app convidado no LaunchServices/SpringBoard. Ao receber `302 → ministeriopessoal://oauth2redirect?code=...`, o Safari externo não encontra aplicativo registrado no SO e falha com endereço inválido. Mesmo `ASWebAuthenticationSession` (`flutter_web_auth_2`) consulta os esquemas do bundle host (LiveContainer), não do app convidado.

## 3. Mapa de Componentes, Dependências e Fronteiras de Dados
- **Serviço:** `lib/inbox/microsoft_oauth_service.dart` (`MicrosoftOAuthService`) — único responsável pelo OAuth Microsoft.
- **Armazenamento de Tokens:** `lib/inbox/oauth_token_store.dart` (`OAuthTokenStore`, Hardware Keychain/Keystore local, jamais enviado ao Supabase).
- **Chamadores na UI:**
  - `lib/ui/screens/settings/settings_email_accounts_card.dart` (`_connectMicrosoftOAuth`, `_reconnectOAuthAccount`)
  - `lib/ui/screens/inbox/inbox_email_mutations.dart` (`_reconnectAccountFromInbox`)
  - `lib/ui/screens/auth_splash_screen.dart` (`checkAndCompleteWebRedirect` — apenas `kIsWeb`, preservado intacto).
- **Alternativas consideradas (FAES Fase C):**
  1. `ASWebAuthenticationSession` (`flutter_web_auth_2`): **Rejeitada como solução principal** porque no LiveContainer o sistema verifica o `Info.plist` do host LiveContainer e não captura o scheme do app convidado.
  2. `WebView` embutida (`webview_flutter`): **Rejeitada como padrão** porque exige nova dependência nativa, perde sessões/FIDO2/passkeys do Safari e aumenta risco de bloqueios antifraude.
  3. **OAuth 2.0 Device Authorization Grant (`Device Code Flow`, RFC 8628 — Escolhida):** oficial da Microsoft (`/common/oauth2/v2.0/devicecode` + `https://microsoft.com/devicelogin` + polling `/token`), **não utiliza `redirect_uri` nem URL scheme**, funciona dentro de contêineres/sandboxes (LiveContainer, Desktop sem registry) e devolve `access_token` + `refresh_token` padrão para contas pessoais `@hotmail.com`/`@outlook.com`.

## 4. Desenho da Solução e Tratamento de Falhas
- **No `MicrosoftOAuthService`:**
  - Extrair helper privado compartilhado `_buildAuthResultFromTokenData(...)` para eliminar duplicação entre PKCE, Web Redirect e Device Code.
  - Adicionar `MicrosoftDeviceCodePrompt`, `requestDeviceCode()` e `pollDeviceCodeAuthentication(...)` tratando explicitamente:
    - HTTP != 200 em `/devicecode` (incluindo detecção de `unauthorized_client` / `AADSTS70002` orientando habilitar *"Allow public client flows = Yes"* no Microsoft Entra / Azure Portal).
    - `authorization_pending` (continua polling), `slow_down` (incrementa intervalo em `+5s`), `authorization_declined`, `expired_token`, `bad_verification_code`, e cancelamento responsivo pelo usuário (`isCancelled`).
  - Manter `authenticateUser()` (PKCE) e `checkAndCompleteWebRedirect()` inalterados para Android, Web e sideload direto.
- **Na UI (`lib/ui/widgets/microsoft_oauth_connect_dialog.dart`):**
  - Em `iOS` e Desktop (`!kIsWeb` exceto Android), `connectMicrosoftAccountWithFlow()` abre o diálogo de **Código de Dispositivo** diretamente: gera código, copia para área de transferência em 1 toque ao abrir `https://microsoft.com/devicelogin` no navegador padrão, exibe contagem regressiva/status, permite cancelar com segurança e também disponibiliza botão secundário **"Usar redirecionamento direto (fora do LiveContainer)"**.
  - Em `Web` e `Android`, preserva o fluxo PKCE direto de 1 toque sem alterar o comportamento existente.
- **Compatibilidade Web:** nenhum `dart:io` ou `sqlite3` adicionado; 100% compatível com PWA.

## 5. Arquivos Afetados
1. `docs/engineering/impact-assessments/FA-HOTMAIL-IPA-DEVICE-CODE.md` (este documento)
2. `lib/inbox/microsoft_oauth_service.dart`
3. `lib/ui/widgets/microsoft_oauth_connect_dialog.dart`
4. `lib/ui/screens/settings_screen.dart` + `lib/ui/screens/settings/settings_email_accounts_card.dart`
5. `lib/ui/screens/inbox_screen.dart` + `lib/ui/screens/inbox/inbox_email_mutations.dart`
6. `test/inbox/microsoft_oauth_service_test.dart`
7. `test/ui/microsoft_oauth_connect_dialog_test.dart`

## 6. Plano de Verificação e Rollback
- **Testes automatizados locais:**
  - `.\tool\pre_push.ps1` (formatação + `flutter analyze`, exit 0)
  - `flutter test test/inbox/ test/ui/microsoft_oauth_connect_dialog_test.dart`
- **Limitação honesta (Gate A):**
  - Verificação presencial em iPhone/iPad físico dentro do LiveContainer + confirmação de **"Allow public client flows = Yes"** no portal Microsoft Entra para `MICROSOFT_CLIENT_ID` dependem de execução externa pelo proprietário (**NOT VERIFIED** neste host Windows).
- **Rollback:** reverter o commit único da branch `fix/hotmail-device-code-ios` restaura instantaneamente o fluxo anterior sem migração de banco ou alteração remota.
