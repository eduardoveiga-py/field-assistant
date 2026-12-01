# Impact Assessment & Design — Correção Determinística do Teste `TC-DUR-04` (`FA-DUR04-DETERMINISTIC-CORRUPTION`)

- **Task ID:** `FA-DUR04-DETERMINISTIC-CORRUPTION`
- **Branch:** `fix/deterministic-dur04-backup-corruption` (baseada em `master` `b90e177`)
- **Gatilho:** Falha intermitente observada no workflow `CI / CD Pipeline` (run `46736580120`, job `Flutter Analyze, Format & Test`) após o merge do PR #77 (`b90e177`).

---

## 1. Causa Raiz (Verificada)

Em [`test/sync/sync_extreme_durability_test.dart`](../../../test/sync/sync_extreme_durability_test.dart), o teste `TC-DUR-04` tentava corromper o backup cifrado substituindo o caractere central da string JSON por `'X'`:

```dart
'${validArchive.substring(0, validArchive.length ~/ 2)}X${validArchive.substring((validArchive.length ~/ 2) + 1)}'
```

Como `exportEncryptedBackup` gera `salt` e `iv` aleatórios por execução, a string Base64 de `ciphertext` é aleatória e possui probabilidade de **1 em 64 (~1,56%)** de já conter `'X'` exatamente no índice `validArchive.length ~/ 2`. Quando isso ocorria, `corrupted == validArchive` (envelope idêntico sem adulteração), fazendo `previewBackup(...)` retornar `RestorePreview` normalmente em vez de lançar `FormatException`, causando falha aleatória no CI e bloqueando `Deploy Web to GitHub Pages`.

---

## 2. Solução & Invariantes

- **Correção aplicada:** Decodificar o JSON externo (`envelope`), decodificar `envelope['ciphertext']` via `base64Decode`, inverter todos os bits de um byte real (`cipherBytes[cipherBytes.length ~/ 2] ^= 0xFF`), recodificar em Base64/JSON e validar explicitamente `expect(corrupted, isNot(equals(validArchive)))`.
- **Impacto em produção:** Zero alterações em `lib/`; `BackupService` continua intacto (rejeitando qualquer adulteração AES-256-GCM com `FormatException`).
- **Rollback:** `git revert <merge-commit-sha>`.

---

## 3. Verificação

- Executar `dart format lib test integration_test` + `.\tool\pre_push.ps1` + `flutter test --no-pub test/sync/sync_extreme_durability_test.dart`.
- Abrir PR, validar 100% dos checks no GitHub Actions, realizar squash-merge em `master` e confirmar execução completa de `Deploy Web to GitHub Pages`.
