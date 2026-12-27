import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' as digest;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'recovery_crypto.dart';
import 'recovery_vault_verifier.dart';
import 'web_key_persistence.dart';
import 'web_key_persistence_stub.dart'
    if (dart.library.js_interop) 'web_key_persistence_web.dart';

/// Erro transitório ao consultar o cofre seguro do dispositivo (ex.: iOS Keychain
/// momentaneamente ocupado durante retomada de segundo plano).
class RecoveryKeyTransientException implements Exception {
  final Object cause;
  const RecoveryKeyTransientException(this.cause);

  @override
  String toString() =>
      'Falha transitória ao acessar armazenamento seguro: $cause';
}

/// Estado preciso da chave E2EE no dispositivo, distinguindo ausência real de
/// falha transitória do Keychain/Keystore durante retomada no iOS/iPadOS.
enum RecoveryKeyProbeStatus { installed, missing, webPinLocked, transientError }

/// Armazenamento local seguro da chave de recuperação E2EE.
/// No nativo (iOS/Android/Windows), usa Keychain / Keystore / DPAPI via [FlutterSecureStorage].
/// Na Web (`kIsWeb`), utiliza cache em sessão combinado com persistência cifrada no IndexedDB
/// encapsulada via WebCrypto (`extractable: false`) ou protegida por PIN PBKDF2-SHA256.
/// Armazena exclusivamente a chave derivada (SecretKey), nunca a frase de 24 palavras.
class RecoveryKeyStore {
  static const IOSOptions defaultIosOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
    synchronizable: false,
  );

  static const List<IOSOptions> _legacyAppleReadOptions = [
    IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
      synchronizable: false,
    ),
    IOSOptions(
      accessibility: KeychainAccessibility.unlocked,
      synchronizable: false,
    ),
    IOSOptions(synchronizable: false),
    IOSOptions(
      accessibility: KeychainAccessibility.first_unlock,
      synchronizable: false,
    ),
    IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
      synchronizable: true,
    ),
  ];

  static const AndroidOptions defaultAndroidOptions = AndroidOptions(
    resetOnError: false,
  );

  RecoveryKeyStore({
    FlutterSecureStorage? storage,
    WebKeyPersistenceAdapter? webPersistence,
  }) : _injectedStorage = storage,
       _storage =
           storage ??
           const FlutterSecureStorage(
             iOptions: defaultIosOptions,
             aOptions: defaultAndroidOptions,
           ),
       _injectedWebPersistence = webPersistence;

  final FlutterSecureStorage? _injectedStorage;
  final FlutterSecureStorage _storage;
  final WebKeyPersistenceAdapter? _injectedWebPersistence;
  static WebKeyPersistenceAdapter? _defaultPlatformWebPersistence;

  static Future<void> _tail = Future<void>.value();
  static final Map<String, String> _webMemoryKeys = {};
  static final Map<String, String> _nativeSessionFallbackCache = {};

  bool get _useWebStore => kIsWeb || _injectedWebPersistence != null;

  WebKeyPersistenceAdapter get _webAdapter =>
      _injectedWebPersistence ??
      (_defaultPlatformWebPersistence ??= createPlatformWebKeyPersistence());

  @visibleForTesting
  static void resetForTesting() {
    _tail = Future<void>.value();
    _webMemoryKeys.clear();
    _nativeSessionFallbackCache.clear();
    _defaultPlatformWebPersistence = null;
  }

  /// Limpa o cache de fallback em memória da sessão nativa (ex.: após logout explícito).
  static void clearSessionFallbackCache([String? owner]) {
    if (owner == null || owner.trim().isEmpty) {
      _nativeSessionFallbackCache.clear();
      return;
    }
    _nativeSessionFallbackCache.remove(_storageKey(owner.trim()));
  }

  bool get _isAppleNativePlatform =>
      !kIsWeb &&
      _injectedStorage == null &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  Future<String?> _readNativeWithRetry(String storageKey) async {
    Object? lastError;
    const delays = [
      Duration.zero,
      Duration(milliseconds: 90),
      Duration(milliseconds: 220),
    ];
    for (var i = 0; i < delays.length; i++) {
      if (delays[i] > Duration.zero) {
        await Future<void>.delayed(delays[i]);
      }
      try {
        final primary = await _storage.read(key: storageKey);
        if (primary != null) {
          return primary;
        }
        if (_isAppleNativePlatform) {
          for (final legacyOpt in _legacyAppleReadOptions) {
            try {
              final legacyVal = await _storage.read(
                key: storageKey,
                iOptions: legacyOpt,
              );
              if (legacyVal != null) {
                _decode(legacyVal);
                try {
                  await _storage.write(
                    key: storageKey,
                    value: legacyVal,
                    iOptions: defaultIosOptions,
                  );
                } catch (_) {
                  // Mesmo que a migração falhe neste instante, a chave válida foi lida.
                }
                return legacyVal;
              }
            } on FormatException {
              rethrow;
            } catch (_) {
              // Ignora tentativas de leitura em slots legados incompatíveis.
            }
          }
        }
        return null;
      } on FormatException {
        rethrow;
      } on PlatformException catch (e) {
        lastError = e;
      } catch (e) {
        lastError = e;
      }
    }
    final fallback = _nativeSessionFallbackCache[storageKey];
    if (fallback != null) {
      return fallback;
    }
    throw RecoveryKeyTransientException(lastError ?? 'PlatformException');
  }

  static Future<T> _serialized<T>(Future<T> Function() op) {
    final result = _tail.then((_) => op());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  @visibleForTesting
  static String storageKeyForTesting(String owner) => _storageKey(owner);

  static String _storageKey(String owner) {
    if (owner.isEmpty || owner.trim() != owner) {
      throw ArgumentError('Conta inválida.');
    }
    return 'e2ee_root_v1_${digest.sha256.convert(utf8.encode(owner))}';
  }

  static List<int> _decode(String value) {
    if (!value.startsWith('v1:')) {
      throw const FormatException('Chave local inválida.');
    }
    final raw = value.substring(3);
    if (raw.length != 44) throw const FormatException('Chave local inválida.');
    final bytes = base64Decode(raw);
    if (bytes.length != 32 || base64Encode(bytes) != raw) {
      throw const FormatException('Chave local inválida.');
    }
    return bytes;
  }

  static bool _equal(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// Indica o estado detalhado da chave no navegador ou dispositivo,
  /// distinguindo ausência real de erro transitório do armazenamento seguro.
  Future<RecoveryKeyProbeStatus> probeStatus(String owner) =>
      _serialized(() async {
        final storageKey = _storageKey(owner);
        if (_useWebStore) {
          if (_webMemoryKeys.containsKey(storageKey)) {
            _decode(_webMemoryKeys[storageKey]!);
            return RecoveryKeyProbeStatus.installed;
          }
          if (await _webAdapter.isPinLocked(storageKey)) {
            return RecoveryKeyProbeStatus.webPinLocked;
          }
          final restored = await _webAdapter.readKey(storageKey, owner);
          if (restored != null) {
            _webMemoryKeys[storageKey] = 'v1:${base64Encode(restored)}';
            return RecoveryKeyProbeStatus.installed;
          }
          return RecoveryKeyProbeStatus.missing;
        }
        try {
          final v = await _readNativeWithRetry(storageKey);
          if (v == null) {
            _nativeSessionFallbackCache.remove(storageKey);
            return RecoveryKeyProbeStatus.missing;
          }
          _decode(v);
          _nativeSessionFallbackCache[storageKey] = v;
          return RecoveryKeyProbeStatus.installed;
        } on RecoveryKeyTransientException {
          return RecoveryKeyProbeStatus.transientError;
        } on FormatException {
          return RecoveryKeyProbeStatus.transientError;
        }
      });

  /// Indica o estado detalhado de desbloqueio da chave no navegador/dispositivo.
  Future<WebKeyUnlockMode> getWebUnlockState(String owner) =>
      _serialized(() async {
        final storageKey = _storageKey(owner);
        if (!_useWebStore) {
          try {
            final v = await _readNativeWithRetry(storageKey);
            return v == null
                ? WebKeyUnlockMode.none
                : WebKeyUnlockMode.persistentBrowser;
          } on RecoveryKeyTransientException {
            return _nativeSessionFallbackCache.containsKey(storageKey)
                ? WebKeyUnlockMode.persistentBrowser
                : WebKeyUnlockMode.none;
          }
        }
        final memVal = _webMemoryKeys[storageKey];
        if (memVal != null) {
          _decode(memVal);
          final isPin = await _webAdapter.isPinLocked(storageKey);
          return isPin
              ? WebKeyUnlockMode.unlockedFromPin
              : WebKeyUnlockMode.persistentBrowser;
        }
        if (await _webAdapter.isPinLocked(storageKey)) {
          return WebKeyUnlockMode.pinLocked;
        }
        final restored = await _webAdapter.readKey(storageKey, owner);
        if (restored != null) {
          _webMemoryKeys[storageKey] = 'v1:${base64Encode(restored)}';
          return WebKeyUnlockMode.persistentBrowser;
        }
        return WebKeyUnlockMode.none;
      });

  Future<bool> isWebPinLocked(String owner) async {
    if (!_useWebStore) return false;
    final state = await getWebUnlockState(owner);
    return state == WebKeyUnlockMode.pinLocked;
  }

  /// Carrega a chave E2EE para [owner]. Retorna `null` se não instalada ou aguardando PIN na Web.
  Future<SecretKey?> load(String owner) => _serialized(() async {
    final storageKey = _storageKey(owner);
    if (_useWebStore) {
      final memVal = _webMemoryKeys[storageKey];
      if (memVal != null) {
        return SecretKey(_decode(memVal));
      }
      try {
        final persisted = await _webAdapter.readKey(storageKey, owner);
        if (persisted == null) return null;
        if (persisted.length != 32) {
          throw const FormatException('Chave E2EE Web com tamanho inválido.');
        }
        _webMemoryKeys[storageKey] = 'v1:${base64Encode(persisted)}';
        return SecretKey(persisted);
      } on WebPinLockedException {
        return null;
      }
    }
    final value = await _readNativeWithRetry(storageKey);
    if (value == null) {
      _nativeSessionFallbackCache.remove(storageKey);
      return null;
    }
    final decoded = _decode(value);
    _nativeSessionFallbackCache[storageKey] = value;
    return SecretKey(decoded);
  });

  /// Desbloqueia uma chave protegida por PIN PBKDF2-HMAC-SHA256 no navegador.
  /// Quando [convertToPersistent] é `true`, migra o armazenamento do navegador
  /// para persistência automática segura (`WebCrypto`), dispensando o PIN nos
  /// próximos carregamentos.
  Future<SecretKey> unlockWithPin({
    required String owner,
    required String pin,
    bool convertToPersistent = false,
  }) => _serialized(() async {
    final storageKey = _storageKey(owner);
    if (!_useWebStore) {
      final existing = await _storage.read(key: storageKey);
      if (existing == null) {
        throw StateError('Nenhuma chave instalada para $owner.');
      }
      return SecretKey(_decode(existing));
    }
    final keyBytes = await _webAdapter.unlockWithPin(storageKey, owner, pin);
    if (keyBytes.length != 32) {
      throw const FormatException('Chave restaurada com tamanho inválido.');
    }
    if (convertToPersistent) {
      await _webAdapter.writePersistentKey(storageKey, owner, keyBytes);
    }
    _webMemoryKeys[storageKey] = 'v1:${base64Encode(keyBytes)}';
    return SecretKey(keyBytes);
  });

  /// Converte uma chave Web já desbloqueada nesta sessão para persistência
  /// automática (`WebCrypto`), removendo a exigência de PIN nos próximos acessos.
  Future<bool> convertSessionToPersistent(String owner) =>
      _serialized(() async {
        if (!_useWebStore) return false;
        final storageKey = _storageKey(owner);
        final isPin = await _webAdapter.isPinLocked(storageKey);
        if (!isPin) return false;
        final memVal = _webMemoryKeys[storageKey];
        if (memVal == null) {
          throw const WebPinLockedException();
        }
        final rawBytes = Uint8List.fromList(_decode(memVal));
        await _webAdapter.writePersistentKey(storageKey, owner, rawBytes);
        return true;
      });

  /// Bloqueia apenas a sessão em RAM na Web, preservando o cofre protegido no IndexedDB.
  Future<void> lockWebSession(String owner) => _serialized(() async {
    if (!_useWebStore) return;
    _webMemoryKeys.remove(_storageKey(owner));
  });

  /// Copia a chave de recuperação entre contas (ex: local_user para usuário autenticado)
  Future<void> copyOwnerKey({
    required String fromOwner,
    required String toOwner,
  }) => _serialized(() async {
    if (fromOwner == toOwner) return;
    final fromKey = _storageKey(fromOwner);
    final toKey = _storageKey(toOwner);
    if (_useWebStore) {
      var mem = _webMemoryKeys[fromKey];
      if (mem == null) {
        try {
          final loaded = await _webAdapter.readKey(fromKey, fromOwner);
          if (loaded != null) {
            mem = 'v1:${base64Encode(loaded)}';
            _webMemoryKeys[fromKey] = mem;
          }
        } on WebPinLockedException {
          await _webAdapter.copyEntry(
            fromStorageKey: fromKey,
            fromOwner: fromOwner,
            toStorageKey: toKey,
            toOwner: toOwner,
          );
          return;
        }
      }
      if (mem != null) {
        final rawBytes = Uint8List.fromList(_decode(mem));
        _webMemoryKeys[toKey] = mem;
        await _webAdapter.writePersistentKey(toKey, toOwner, rawBytes);
      }
      return;
    }
    final k = await _storage.read(key: fromKey);
    if (k != null) {
      await _storage.write(key: toKey, value: k);
      _nativeSessionFallbackCache[toKey] = k;
    }
  });

  /// Valida a chave e a identidade de um cofre já conhecido antes de guardar a chave.
  Future<void> restoreVerified({
    required String owner,
    required String phrase,
    required String confirmation,
    required Map<String, dynamic> marker,
    required String expectedVaultId,
    String? webUnlockPin,
  }) async {
    final key = await RecoveryCrypto.keyFromPhrase(phrase);
    final id = await RecoveryVaultVerifier.verify(
      root: key,
      owner: owner,
      marker: marker,
    );
    if (id != expectedVaultId) {
      throw StateError('Identidade do cofre não confere; chave não instalada.');
    }
    await install(
      owner: owner,
      phrase: phrase,
      confirmation: confirmation,
      webUnlockPin: webUnlockPin,
      replaceLockedWebPin: webUnlockPin == null,
    );
  }

  /// Instala a chave derivada no armazenamento local seguro.
  /// Quando [webUnlockPin] é informado no modo Web, encapsula a chave no IndexedDB com
  /// PBKDF2-HMAC-SHA256 em vez de desbloqueio automático sem PIN.
  Future<void> install({
    required String owner,
    required String phrase,
    required String confirmation,
    String? webUnlockPin,
    bool replaceLockedWebPin = false,
  }) => _serialized(() async {
    final storageKey = _storageKey(owner);
    final proposed = await (await RecoveryCrypto.keyFromPhrase(phrase))
        .extractBytes();
    final confirmed = await (await RecoveryCrypto.keyFromPhrase(confirmation))
        .extractBytes();
    if (!_equal(proposed, confirmed)) {
      throw const FormatException('A confirmação da frase não confere.');
    }

    if (_useWebStore) {
      final serialized = 'v1:${base64Encode(proposed)}';
      final currentMem = _webMemoryKeys[storageKey];
      if (currentMem != null) {
        if (!_equal(_decode(currentMem), proposed)) {
          throw StateError(
            'Já existe outra chave local para esta conta; ela não foi substituída.',
          );
        }
      } else {
        try {
          final existingPersisted = await _webAdapter.readKey(
            storageKey,
            owner,
          );
          if (existingPersisted != null &&
              !_equal(existingPersisted, proposed)) {
            throw StateError(
              'Já existe outra chave local para esta conta; ela não foi substituída.',
            );
          }
        } on WebPinLockedException {
          if (webUnlockPin != null && webUnlockPin.trim().isNotEmpty) {
            final unlocked = await _webAdapter.unlockWithPin(
              storageKey,
              owner,
              webUnlockPin,
            );
            if (!_equal(unlocked, proposed)) {
              throw StateError(
                'Já existe outra chave local protegida por PIN para esta conta.',
              );
            }
          } else if (!replaceLockedWebPin) {
            throw const WebPinLockedException();
          }
        }
      }

      final proposedBytes = Uint8List.fromList(proposed);
      if (webUnlockPin != null && webUnlockPin.trim().isNotEmpty) {
        await _webAdapter.writePinProtectedKey(
          storageKey,
          owner,
          proposedBytes,
          webUnlockPin,
        );
      } else {
        await _webAdapter.writePersistentKey(storageKey, owner, proposedBytes);
      }
      _webMemoryKeys[storageKey] = serialized;
      return;
    }

    final current = await _storage.read(key: storageKey);
    if (current != null) {
      if (!_equal(_decode(current), proposed)) {
        throw StateError(
          'Já existe outra chave local para esta conta; ela não foi substituída.',
        );
      }
      return;
    }
    final serialized = 'v1:${base64Encode(proposed)}';
    await _storage.write(key: storageKey, value: serialized);

    final stored = await _storage.read(key: storageKey);
    if (stored == null || !_equal(_decode(stored), proposed)) {
      throw StateError('Não foi possível confirmar a gravação da chave local.');
    }
    _nativeSessionFallbackCache[storageKey] = serialized;
  });

  /// Limpa as credenciais locais
  Future<void> clear(String owner) => _serialized(() async {
    final storageKey = _storageKey(owner);
    _nativeSessionFallbackCache.remove(storageKey);
    if (_useWebStore) {
      _webMemoryKeys.remove(storageKey);
      await _webAdapter.deleteKey(storageKey);
      return;
    }
    await _storage.delete(key: storageKey);
  });
}
