# Assessment de Impacto Técnico — PR #4: Mapas Nativos (Dispositivo Padrão, Apple Maps e Google Maps) com Preservação de Overlays Offline

- **ID / Iniciativa:** `FA-NATIVE-MAPS-OVERLAYS`
- **Branch:** `feat/native-platform-maps-with-overlays` (stacked sobre `feat/gdrive-e2ee-media-and-offline-email` / PR #86 -> PR #85 -> PR #84)
- **Data:** 2026-12-02
- **Autoria:** Engenharia Field Assistant (padrão FAES)

---

## 1. Problema e Objetivo do Usuário
Hoje o mapa de territórios (`ContactsMapScreen`) alterna apenas entre motor offline **Raster/OSM** e **MapLibre Vetorial**. Quando o usuário toca em `"Mapa Padrão"`, o app sai da experiência interna e abre o Google Maps no navegador/app externo sem os alfinetes territoriais, zonas esquecidas (`>90 dias`), marcos de referência, polígonos de setores, destaque de contato ou fichas de registro de visita.

Esta PR entrega alternância **nativa e in-app** para:
1. **Mapa Padrão do Dispositivo (`deviceDefault`)**: resolve automaticamente para Apple Maps (`MapKit`) em iOS/iPadOS/macOS e Google Maps no Android/Web (quando `GOOGLE_MAPS_API_KEY` está configurada), com fallback seguro e explícito quando offline ou no Desktop Windows.
2. **Apple Maps (`appleMaps`)**: via `apple_maps_flutter` (`^1.4.0`), nativo no iOS/iPadOS sem exigência de chave de API adicional.
3. **Google Maps Integrado (`googleMaps`)**: via `google_maps_flutter` (`^2.20.0`) + `google_maps_flutter_web` (`^0.6.5`), com chave injetada exclusivamente via segredo de CI (`GOOGLE_MAPS_API_KEY`).
4. **Preservação 100% das marcações e opções**: motor agnóstico `TerritoryMapOverlayModel` mantém alfinetes coloridos por status (`TerritoryPinLayer`), pontos estrangeiros, marcos de referência, halos de zona esquecida (>90 dias), envoltória convexa dos setores territoriais, ponto de localização GPS, toque nos pinos abrindo os mesmos bottom sheets de contato/marco e barra superior/flutuante com alternância instantânea para modos offline (`MapLibre Vetorial` e `Raster Offline`).

---

## 2. Mapeamento de Arquivos e Impacto

### Arquivos novos planejados
- `docs/engineering/impact-assessments/FA-NATIVE-MAPS-OVERLAYS.md`: este documento.
- `lib/territory/map_engine/google_maps_config.dart`: leitura segura de `--dart-define=GOOGLE_MAPS_API_KEY`, resolução de disponibilidade por plataforma (`kIsWeb` / `defaultTargetPlatform`) e helpers descritivos.
- `lib/territory/map_engine/google_maps_web_loader.dart` (+ `_stub.dart` e `_web.dart` via conditional import): carregamento dinâmico e sob demanda da Google Maps JavaScript API no PWA apenas quando o usuário escolhe Google Maps e há chave configurada (zero bloqueio de boot offline no `web/index.html`).
- `lib/territory/map_engine/territory_map_overlay_model.dart`: projeção desacoplada e pura (testável em VM headless/Web) de contatos, status/camadas, zonas esquecidas (`>90d`), marcos de referência, setores (`TerritorySector`) e contato destacado.
- `lib/ui/widgets/map/native_platform_territory_map.dart`: wrapper multiplataforma para `AppleMap` (`apple_maps_flutter`) e `GoogleMap` (`google_maps_flutter`), com sincronização de câmera, anotações/marcadores, círculos de zona esquecida, polígonos de setores, fallback gracioso (Windows Desktop / build sem `GOOGLE_MAPS_API_KEY` / perda de rede Web) com retorno em 1 toque ao mapa offline.
- `test/territory/map_engine/native_platform_map_test.dart`: testes unitários para resolução de preferência `deviceDefault` / `appleMaps` / `googleMaps` / `auto`, proteção fail-closed sem API key e geração determinística de overlays/cores/halos/setores.
- `test/ui/map_layer_and_engine_selector_test.dart`: testes de widget garantindo presença das novas opções no sheet `"Camadas e Motor do Mapa"`, persistência da escolha em `appKvStore` e aviso explícito/fallback sem crash quando Google Maps ou Apple Maps não estão disponíveis no host de teste/Desktop.

### Arquivos alterados planejados
- `pubspec.yaml` & `pubspec.lock`: adição de `apple_maps_flutter`, `google_maps_flutter` e `google_maps_flutter_web`.
- `docs/legal/THIRD_PARTY_LICENSES.md`: registro das licenças verificadas nos arquivos `LICENSE` após resolução.
- `lib/territory/map_engine/map_engine_selector.dart`: extensão do `enum MapEnginePreference` (`auto`, `deviceDefault`, `appleMaps`, `googleMaps`, `vectorMapLibre`, `rasterFallback`), resolução por plataforma (`resolveNativeEngine`) e persistência/leitura segura via string estável.
- `lib/ui/widgets/map/map_layer_and_engine_sheet.dart`: exibição clara das opções nativas (Padrão do Dispositivo, Apple Maps, Google Maps) + modos offline (MapLibre Vetorial, Raster Offline) com badges de suporte/disponibilidade.
- `lib/ui/screens/contacts_map_screen.dart`, `lib/ui/screens/contacts_map/contacts_map_canvas.dart`, `lib/ui/screens/contacts_map/contacts_map_navigation_and_gps.dart`, `lib/ui/screens/contacts_map/contacts_map_camera.dart`, `lib/ui/screens/contacts_map/contacts_map_overlays.dart`: persistência da preferência em `appKvStore`, renderização condicional do `NativePlatformTerritoryMap` usando `TerritoryMapOverlayModel`, chip discreto de status/troca rápida de motor + botão de fallback em 1 toque para mapa offline, sincronização de centro/zoom/GPS com os botões existentes de localização, zoom e recenter.
- `android/app/build.gradle.kts` & `android/app/src/main/AndroidManifest.xml`: placeholder `GOOGLE_MAPS_API_KEY` via variável de ambiente/propriedade Gradle (`com.google.android.geo.API_KEY`), com default vazio seguro caso builds locais/PRs sem segredo sejam compilados.
- `ios/Runner/Info.plist` & `ios/Runner/AppDelegate.swift`: `io.flutter.embedded_views_preview = true`, chave `GOOGLE_MAPS_API_KEY` vazia em repositório (preenchida apenas em runtime de CI) e inicialização guardada `#if canImport(GoogleMaps)` que **nunca** chama `GMSServices.provideAPIKey` nem instancia `GMSMapView` quando a chave está ausente.
- `web/index.html`: liberação mínima na Content Security Policy (`script-src` e `connect-src` / `img-src` para `maps.googleapis.com` e `maps.gstatic.com`), sem script blocante de boot nem exposição de chave no HTML.
- `.github/workflows/ci.yml`, `.github/workflows/android-check.yml`, `.github/workflows/iphone-test-release.yml`, `.github/workflows/iphone-ipa-v135.yml`, `.github/workflows/iphone-ipa-v136.yml`: repasse de `GOOGLE_MAPS_API_KEY` via `--dart-define` / Gradle env / `Info.plist` nos jobs com acesso aos Secrets.

---

## 3. Riscos e Invariantes Não Negociáveis
1. **Proteção total de segredos (`GOOGLE_MAPS_API_KEY`):** a chave não deve ser comitada nem impressa em logs, código-fonte, HTML ou documentação.
2. **Prevenção de crash nativo iOS (`GMSServicesException`):** o SDK Google Maps iOS aborta o processo caso `GMSMapView` seja criado sem `GMSServices.provideAPIKey`. Mitigação dupla: guarda em `AppDelegate.swift` + bloqueio preventivo em Dart (`GoogleMapsConfig.isApiKeyConfigured`) antes de montar `GoogleMap`.
3. **Isolamento Web / Windows Desktop:** zero imports diretos de `dart:io` nos arquivos novos alcançáveis pela Web; `apple_maps_flutter` e `google_maps_flutter` não possuem implementação Windows Desktop, devendo renderizar fallback informativo + switcher offline sem exceções.
4. **Offline-First garantido:** o padrão `MapEnginePreference.auto` permanece offline-first (`MapLibre` / `Raster` local); o usuário escolhe livremente Apple Maps ou Google Maps e pode alternar de volta com 1 toque se ficar sem internet no campo.
5. **Preservação de dados e testes existentes:** testes que instanciam `ContactsMapScreen` com `mapEngineAdapter` ou `initialEnginePreference` explícito continuam determinísticos e sem chamadas de rede ou plugins ausentes.
