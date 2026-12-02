# Ministério Pessoal v2.4.0 — Hotmail Device Code iOS, Google Unificado, Supabase Anti-Pausa, Drive E2EE & Mapas Nativos

## 🚀 Destaques da Versão 2.4.0

### ✉️ Hotmail / Outlook OAuth 2.0 Compatível com iOS IPA & LiveContainer (`#84`)
- **Microsoft Device Code Flow**: Elimina o erro `"O Safari não pode abrir a página porque o endereço é inválido"` ao autenticar/reconectar contas Outlook ou Hotmail no IPA iOS via LiveContainer/AltStore/SideStore. O app solicita código curto na Microsoft, exibe diálogo com cópia em 1 toque e botão direto para `microsoft.com/devicelogin`, mantendo o redirecionamento padrão no desktop/Web.

### 🔗 Conta Google Padrão Unificada & Anti-Pausa Supabase (`#85`)
- **Conta Google Mestre**: A primeira conta Google conectada (alterável em **Configurações**) unifica os escopos **Gmail + Google Drive (`drive.appdata`) + Google Calendar**.
- **Anti-Pausa Supabase Free Tier**: Protege projetos gratuitos contra pausa automática após 7 dias de inatividade com função SQL `keepalive_ping()`, agendamento GitHub Actions a cada 48h (`.github/workflows/supabase-keepalive.yml`), ping no startup e botão **Ping agora** com monitoramento de risco nas Configurações.

### ☁️ Google Drive E2EE Media Offload & E-mails Offline (`#86`)
- **Offload AES-256-GCM para `drive.appdata`**: Áudios (notas de voz e Ticuna), documentos PDF, fotos de contatos e anexos/metadados pesados da Inbox (`>700 KiB`) são cifrados localmente e enviados ao Google Drive oculto da Conta Padrão com fila persistente `pending_drive_upload`, reduzindo o uso de Supabase Storage.
- **Migrador Legado Verificado**: Migração opcional Supabase Storage → Google Drive com prova SHA-256 e CAS antes da remoção remota.
- **Leitura Offline na Caixa de Entrada**: Baixe anexos sob demanda ou armazene e-mails inteiros (anexos + imagens HTML) localmente para consulta offline.

### 🗺️ Motores de Mapa Nativos Preservação Total de Territórios (`#87`)
- **Apple Maps, Google Maps e Padrão do Dispositivo**: Seletor nas camadas do mapa sem perder nenhuma marcação de território, zonas esquecidas (`> 90d`), marcos, setores ou interações com contatos.

---

## 📱 LiveContainer & AltStore (iOS)
Adicione/atualize a fonte oficial:
`https://github.com/eduardoveiga-py/field-assistant/releases/latest/download/apps.json`
