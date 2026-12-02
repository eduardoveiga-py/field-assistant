# Ministério Pessoal v2.3.0 — Desbloqueio Automático E2EE no PWA, Endurecimento FAES, Web E2E Real & Estabilidade de Produção

## 🚀 Destaques da Versão 2.3.0

### 🔐 PWA Web E2EE Sem PIN Obrigatório ao Recarregar
- **Auto-Unlock WebCrypto em IndexedDB**: A chave mestra do cofre E2EE no navegador agora é protegida com chave de *wrapping* não exportável armazenada no IndexedDB, eliminando a necessidade de digitar PIN a cada recarregamento enquanto preserva o modelo *zero-knowledge*. Contas já existentes migram automaticamente em 1 passo após o próximo desbloqueio.

### 🔄 Sincronização E2EE, Auto-Reparo & Durabilidade Extrema
- **Self-Healing & Integridade de Backups**: Reforço no auto-reparo de conflitos e da fila de sincronização, gestão de contatos de e-mail e suíte de durabilidade extrema (`TC-DUR-01` a `TC-DUR-05`) garantindo isolamento de conta e falha fechada diante de backups adulterados.

### 📱 UX Mobile/Web, Acessibilidade & Mapa PWA
- **Polimento Diário de Campo**: Barra de ações compacta para leitura de e-mails, menu de contexto aprimorado no Banco de Gravuras, ajustes de zoom/GPS no mapa PWA, prevenção de overflow em telas `320px @ 2.0x` e `AdaptiveAppBarTitle` com `Semantics(header: true)` para VoiceOver/leitores de tela.

### 🏗️ Arquitetura, Gates de Qualidade & Conformidade
- **Modularização & Verificação Contínua**: Refatoração modular dos serviços de sincronização, repositório, configurações, mapa, caixa de entrada e Banco de Gravuras; Playwright Web E2E real (`web_browser_e2e`) integrado antes do deploy Web Pages; gates automáticos de cobertura (`Domain >= 80%`, `Sync >= 90%`, `Crypto/Guard >= 95%`); documentação de LGPD, Runbook Operacional e Inventário de Licenças (`THIRD_PARTY_LICENSES.md`).

---

## 📱 LiveContainer & AltStore (iOS)
Para atualizar ou instalar pelo LiveContainer / SideStore / AltStore, adicione a fonte oficial:
`https://github.com/eduardoveiga-py/field-assistant/releases/latest/download/apps.json`
