# Impact Assessment: Correção de Sobreposição, Enquadramento e Referências de Ruas no PDF de Mapa de Território

**Data:** 2027-01-01  
**Branch:** `feat/s26-betel-confronto-dynamic` (PR #96, empilhado sobre PR #90)  
**Arquivo de referência reportado:** `mapa_territorio_SFC-02.pdf`

## 1. Problema Observado

No PDF `mapa_territorio_SFC-02.pdf` (0 polígonos, 9 endereços geolocalizados, zoom automático `Z17.8`):
1. **Elementos sobrepostos encobrindo endereços:**
   - Minimapa regional fixo em `(left: 8, top: 8, 66×46)` cobria os pinos **1** e **2**.
   - Barra de legenda e atribuição fixa em `(right: 8, bottom: 8)` cobria os pinos **8** e **9**.
   - Barra de escala e selo `N ↑ · Z17.8` também ocupavam cantos internos do canvas do mapa.
2. **Enquadramento excessivamente fechado (`Z17.8`, `paddingFactor: 0.86`):**
   - Pinos **1, 3, 4 e 6** ficavam colados na borda superior (com o pino 1 parcialmente cortado).
   - Quase nenhuma rua vicinal, cruzamento ou via de acesso aparecia ao redor para orientar como chegar a cada endereço.
3. **Colisão de rótulos de logradouro (`_computeStreetLabelOverlays`):**
   - Clamp legado `top.clamp(54.0, mapH - 26.0)` empurrava rótulos para cima/baixo próximos dos cantos.
   - Checagem de colisão simplificada usava janela fixa (`24×12`) e testava apenas uma posição fixa acima do centroide, podendo encobrir pinos ou outros rótulos.

## 2. Solução Projetada

Alteração focalizada em `lib/hourglass/hourglass_map_pdf_service.dart` (sem alterar schema, sync, tiles ou estilos MapLibre):

1. **Zero overlays dentro da área útil do mapa:**
   - **Faixa superior externa** (acima do mapa): barra de escala à esquerda + orientação e zoom (`N ↑ · Zxx.x (Txx)`) à direita.
   - **Canvas do mapa limpo (`539 × 332 pt`)**: apenas tiles, polígonos, hastes guias, pinos numerados, marcadores de referência e rótulos de rua sem colisão.
   - **Faixa inferior externa** (abaixo do mapa): legenda de cores à esquerda + atribuição (`© OpenStreetMap contributors`) à direita.
   - **Minimapa regional deslocado** para o card de metadados logo abaixo do mapa (ao lado de `Centro GPS` / link Google Maps e `QR Rota GPS`).
2. **Enquadramento automático com contexto urbano de ruas:**
   - Territórios com **endereços e sem polígono** (`polygons.isEmpty`): `paddingFactor: 0.62`, `maxZoom: 16.9`, `singlePointZoom: 16.5`, garantindo margem de respiro e vias/cruzamentos ao redor.
   - Territórios **com polígono**: `paddingFactor: 0.74`, `maxZoom: 17.5`, mantendo a divisa inteira confortável dentro da moldura com contexto de acesso.
   - `edgeMargin: 18.0` em `layoutAddressPins` para impedir que qualquer círculo ou borda branca seja cortada na moldura.
   - Quando o usuário escolhe explicitamente `targetDistanceMeters`, a escolha manual é preservada.
3. **Posicionamento anti-colisão real (AABB) para rótulos de rua e badges de referência:**
   - Novo algoritmo público estático `computeStreetLabelOverlays` (com `estimateStreetLabelBox` compartilhado com os testes) testa múltiplos candidatos ao redor do centroide e de cada pino da rua (`acima`, `abaixo`, `direita`, `esquerda`, diagonais e deslocamentos ampliados), trunca nomes `> 32` caracteres e valida sobreposição completa AABB contra:
     - Todos os pinos numerados (com folga de `13.5 pt` do centro);
     - Todos os rótulos já posicionados (`gap: 4.0 pt`);
     - Marcadores de referência e suas etiquetas (`blockedRects`, `gap: 2.0 pt`);
     - Bordas internas do mapa (`margin: 6.0 pt`).
   - Etiquetas de `HourglassMapAnnotation` também testam 4 lados ao redor do ícone evitando colisão com pinos e rótulos.
   - As faixas externas superior e inferior usam `pw.Border` não-uniforme **sem** `borderRadius` para cumprir a asserção do `package:pdf` (`Border.paint`).

## 3. Riscos e Rollback

- **Risco baixo:** mudança isolada à geração de PDF em `hourglass_map_pdf_service.dart`, preservando todos os fluxos de tela, banco e sincronização.
- **Altura da página A4:** faixa superior (~18 pt) + mapa (332 pt) + faixa inferior (~16 pt) ≈ 366 pt (contra 344 pt anteriores — diferença de apenas ~22 pt, mantendo cartões típicos de 1 página em folha única).
- **Web-safety:** nenhuma importação de `dart:io` ou `sqlite3`.
- **Rollback:** `git revert` do commit único desta correção.

## 4. Plano e Evidência de Testes

- Testes unitários adicionados em `test/hourglass/hourglass_map_pdf_layout_test.dart`:
  1. Território estilo `SFC-02` (0 polígonos, 9 endereços espalhados): zoom automático `<= 16.9`, preset manual `targetDistanceMeters` respeitado, todos os pinos com folga real das 4 bordas (`>= 18 pt`), zero rótulo de rua colidindo com pinos, `blockedRects` ou outros rótulos, e PDF válido `%PDF-`.
  2. Liberação da zona superior (`top < 54 pt`, sem clamp legado do minimapa) e truncamento de nomes `> 32` caracteres.
  3. Território com polígono + anotações + múltiplos territórios (minimapa contextual no card inferior): PDF válido `%PDF-` sem exceções.
- Checagens executadas:
  - `dart format --output=none --set-exit-if-changed lib test integration_test` → `0 changed` (747 arquivos).
  - `flutter analyze lib/hourglass/hourglass_map_pdf_service.dart test/hourglass/hourglass_map_pdf_layout_test.dart` → `No issues found!`.
  - `flutter analyze --no-pub` (repositório completo) → `0` erros, `0` warnings e `0` infos fora de `deprecated_member_use` do SDK Flutter v3.47.
  - `flutter test test/hourglass/` → `118/118` testes aprovados.
- **Pendente:** inspeção visual do PDF real com tiles online/offline no iPhone/iPad/Web após build BETA.
