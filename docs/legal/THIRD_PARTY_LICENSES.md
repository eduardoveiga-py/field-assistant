# Inventário de Licenças de Terceiros e Conformidade — Field Assistant

- **Data da Auditoria:** 1 de Dezembro de 2026
- **Versão / Build:** `2.2.0+16`
- **Arquivo de Referência:** `pubspec.yaml` + `pubspec.lock` (**245 componentes** gerados via [generate_sbom.py](../../tool/generate_sbom.py))

---

## 1. Dependências Diretas de Produção (Verificadas via `LICENSE` em `.dart_tool/package_config.json` e `third_party/`)

| Pacote | Versão / Origem | Licença Verificada | Notas |
|---|---|---|---|
| `enough_mail` | `third_party/enough_mail` (v2.1.6 base) | **MPL-2.0** | Alterações locais apenas em constraints de `intl`/`xml` registradas em [LOCAL_CHANGES.md](../../third_party/enough_mail/LOCAL_CHANGES.md). |
| `eas_client` | `third_party/eas_client` (0.1.0-alpha.3) | **MIT** | Vendored conforme [LOCAL_CHANGES.md](../../third_party/eas_client/LOCAL_CHANGES.md). |
| `app_links` | pub.dev (`^7.2.2`) | **Apache-2.0** | Deep linking / callback auth |
| `apple_maps_flutter` | pub.dev (`^1.4.0`) | **BSD-2-Clause** | Renderização nativa Apple Maps (`MapKit`) em iOS |
| `archive` | pub.dev (`^4.7.1`) | **MIT** | Compactação ZIP/GZip |
| `audio_session` | pub.dev (`^0.2.4`) | **MIT** | Sessão AVAudio / foco de áudio |
| `audioplayers` | pub.dev (`^6.8.1`) | **MIT** | Reprodução de áudio local |
| `bip39_mnemonic` | pub.dev (`^4.1.0`) | **MIT** | Frases de recuperação de 24 palavras |
| `clock` | pub.dev (`^1.1.2`) | **Apache-2.0** | Injeção determinística de tempo |
| `collection` | pub.dev (`^1.18.0`) | **BSD-3-Clause** | Utilitários de coleção |
| `crypto` | pub.dev (`^3.0.8`) | **BSD-3-Clause** | HMAC / SHA-256 / PBKDF2 |
| `cryptography` | pub.dev (`^2.9.0`) | **Apache-2.0** | AES-256-GCM / primitivas Web/Native |
| `cupertino_icons` | pub.dev (`^2.0.0`) | **MIT** | Ícones iOS/macOS |
| `device_calendar` | pub.dev (`^4.3.3`) | **BSD-3-Clause** | Integração Apple EventKit / calendário nativo |
| `drift` | pub.dev (`^2.35.3`) | **MIT** | ORM tipado reativo SQLite / Web Wasm |
| `encrypt` | pub.dev (`^5.0.3`) | **BSD-3-Clause** | Wrapper AES-GCM/PointyCastle para Backup v3 |
| `file_picker` | pub.dev (`^13.4.1`) | **MIT** | Seleção de arquivos multiplataforma |
| `fl_chart` | pub.dev (`^1.3.0`) | **MIT** | Gráficos do dashboard |
| `flutter_riverpod` | pub.dev (`^3.4.3`) | **MIT** | Gerenciamento de estado e DI |
| `flutter_secure_storage` | pub.dev (`^11.2.0`) | **BSD-3-Clause** | Keychain (iOS/macOS) / KeyStore (Android) / Cripto local |
| `flutter_widget_from_html_core` | pub.dev (`^0.17.4`) | **MIT** | Renderização HTML segura no leitor de e-mail |
| `geolocator` | pub.dev (`^14.0.1`) | **MIT** | Localização GPS nativa & PWA |
| `google_fonts` | pub.dev (`^9.0.0`) | **BSD-3-Clause** | Fontes tipográficas auxiliares |
| `google_maps_flutter` | pub.dev (`^2.20.0`) | **BSD-3-Clause** | Motor Google Maps integrado (Android/iOS) com overlays locais |
| `google_maps_flutter_web` | pub.dev (`^0.6.5`) | **BSD-3-Clause** | Integração Google Maps JavaScript API para PWA Web |
| `google_sign_in` | pub.dev (`^7.2.0`) | **BSD-3-Clause** | OAuth Google Workspace / Gmail / Agenda |
| `googleapis` | pub.dev (`^19.0.0`) | **BSD-3-Clause** | Clientes REST Google Drive/Calendar/Gmail |
| `http` | pub.dev (`^1.6.0`) | **BSD-3-Clause** | Cliente HTTP multiplataforma |
| `image_picker` | pub.dev (`^1.2.4`) | **BSD-3-Clause** | Seleção de capas/fotos da câmera/galeria |
| `intl` | pub.dev (`^0.20.3`) | **BSD-3-Clause** | Formatação de datas/idiomas |
| `local_auth` | pub.dev (`^3.0.2`) | **BSD-3-Clause** | Face ID / Touch ID / biometria do SO |
| `maplibre_gl` | pub.dev (`^0.28.0`) | **BSD-3-Clause** | Renderização vetorial MapLibre GL |
| `open_filex` | pub.dev (`^5.0.0`) | **BSD-3-Clause** | Abertura nativa de documentos/anexos |
| `path` | pub.dev (`^1.9.1`) | **BSD-3-Clause** | Normalização canônica (`p.isWithin`) |
| `path_provider` | pub.dev (`^2.1.6`) | **BSD-3-Clause** | Diretórios privados do aplicativo |
| `pdf` | pub.dev (`^3.13.1`) | **Apache-2.0** | Geração de PDFs teocráticos / relatórios / notas |
| `printing` | pub.dev (`^5.15.1`) | **Apache-2.0** | Compartilhamento e pré-visualização PDF |
| `record` | pub.dev (`^7.2.0`) | **BSD-3-Clause** | Gravação segura de notas de voz |
| `shelf` | pub.dev (`^1.4.1`) | **BSD-3-Clause** | Servidor loopback RFC 7233 para tiles offline |
| `speech_to_text` | pub.dev (`^7.5.0`) | **BSD-3-Clause** | Ditado opcional via serviço do SO |
| `sqlite3` | pub.dev (`^3.9.1`, hook `sqlite3mc`) | **MIT** | Motor SQLite3MultipleCiphers + FTS5 + Wasm |
| `supabase_flutter` | pub.dev (`^2.18.3`) | **MIT** | Cliente Auth/Storage/Realtime/RPC Supabase |
| `timezone` | pub.dev (`^0.9.4`) | **BSD-2-Clause** | Fusos IANA para agenda/ICS |
| `url_launcher` | pub.dev (`^6.3.3`) | **BSD-3-Clause** | Abertura segura de links / Organic Maps |
| `uuid` | pub.dev (`^4.6.0`) | **MIT** | Identificadores UUID v4 offline-first |
| `web` | pub.dev (`^1.1.1`) | **BSD-3-Clause** | Interop Web moderno (`dart:js_interop`) |
| `xml` | pub.dev (`^7.1.0`) | **MIT** | Parsers EPUB / Exchange EAS / KML |

---

## 2. Dados Cartográficos, Fontes & Software Auxiliar

- **Dados geográficos e pacotes regionais:** OpenStreetMap — **Open Database License (ODbL)** (`© OpenStreetMap contributors`), com atribuição visível na interface do mapa.
- **Base léxica ortográfica PT-BR (`assets/spellcheck/pt_br_words.txt.gz`):** Derivada de `fserb/pt-br` (Copyright 2021 Fernando Serboncini) — **Licença MIT**, com texto integral preservado em [LICENSE_PT_BR.txt](../../assets/spellcheck/LICENSE_PT_BR.txt).
- **Tipografia embutida (`assets/fonts/`):** `PT Serif`, `Caladea`, `Crimson Text`, `PT Sans` — SIL Open Font License (OFL-1.1) / Apache-2.0 conforme empacotamento em `assets/fonts/`.
- **Testes SQL locais (`package.json`) e CI:** `@electric-sql/pglite` e `pg` usados apenas em ambiente de desenvolvimento/CI (`test/sql/`), nunca distribuídos no binário final do aplicativo.
- **Geração contínua de SBOM:** Executada em toda PR pelo workflow [security-scan.yml](../../.github/workflows/security-scan.yml) gerando artefato CycloneDX 1.5 (`sbom-cyclonedx.json`).
