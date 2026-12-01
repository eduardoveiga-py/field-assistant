# Field Assistant — Benchmarks de Desempenho Medidos

- **Data:** 1 de Dezembro de 2026
- **Versão / Build:** `2.2.0+16` (branch `feat/faes-phase3-excellence`)
- **Suíte Reprodutível:** [synthetic_dataset_benchmark_test.dart](../../test/perf/synthetic_dataset_benchmark_test.dart)
- **Ambiente de Medição:** Windows (`Flutter 3.47.8` / `Dart 3.13.7`), Drift/SQLite em memória (`NativeDatabase.memory()`) e SQLite FTS5 em disco temporário.

---

## 1. Resultados Verificados (Execução Direta)

Comando executado: `flutter test --no-pub --reporter expanded test/perf/synthetic_dataset_benchmark_test.dart` (`5/5` casos aprovados, Exit Code `0`).

| Caso | Carga Sintética | Tempo Medido | Meta Máxima em CI | Escopo / Observação |
|---|---|---:|---:|---|
| **TC-PERF-01 (Bulk Insert)** | 5.000 `PersonEntry` em transação única (`db.batch`) | **1.176 ms** | < 10.000 ms | Inserção em lote de 5.000 contatos com coordenadas geográficas |
| **TC-PERF-01 (Busca por Nome)** | Consulta indexada (`like 'Contato Sintético 42%'`) em 5.000 registros | **46 ms** | < 1.000 ms | 111 registros retornados (`deletedAt IS NULL`) |
| **TC-PERF-01 (Bounding Box)** | Filtro espacial `latitude`/`longitude` em 5.000 contatos | **535 ms** | < 1.000 ms | 2.500 registros dentro da janela |
| **TC-PERF-02 (Agenda Semanal)** | Consulta por intervalo de 7 dias em 1.000 `Appointments` | **49 ms** | < 500 ms | 169 compromissos retornados usando índice temporal |
| **TC-PERF-03 (Roteamento A*)** | 100 execuções sequenciais de menor caminho no grafo regional (`Alto Solimões`) | **18.155 µs** (~181,6 µs/rota) | < 500 ms | Caminho de 5 nós (`SAI_CENTRO` -> `BETANIA_CENTRO`), modo caminhada |
| **TC-PERF-04 (FTS5 Multilíngue)** | Busca sem acento (`'Sao Sebastiao Eware'`) em tabela FTS5 com 2.000 locais (`unicode61 remove_diacritics 2`) | **129 ms** | < 1.000 ms | Inclui abertura/consulta FTS5 via `OfflineGeocodingService.searchOffline` |
| **TC-PERF-05 (Escrita + Outbox)** | 200 mutações sequenciais via `AppRepository.createPerson` | **726 ms** (~3,63 ms/op) | < 5.000 ms | Gravação transacional simultânea na tabela `people` e na `sync_queue` (`200` ops) |

---

## 2. Notas de Eficiência Arquitetural

- **Rotação e gestos do Mapa (`ContactsMapScreen` / `ContactsMapCanvas`):** A rotação usa `ValueNotifier<double>` isolado e a trava de *pinch* preserva matriz durante gestos `>= 2` dedos sem disparar `setState` redundante.
- **KDF do Backup v3 (`BackupService`):** Derivação PBKDF2-HMAC-SHA256 com 600.000 iterações executada fora da UI thread para evitar *jank* na interface.
- **Armazenamento de Mídia E2EE (`EncryptedMediaTransfer`):** Imutabilidade por versão em chunks cifrados com AES-256-GCM reduz re-envios parciais e evita bloqueio do lote textual na `sync_queue`.
