import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

class ServerSecrets {
  const ServerSecrets({
    this.apiKey = '',
    this.bridgeToken = '',
    this.pluginToken = '',
    this.relayToken = '',
  });

  final String apiKey;
  final String bridgeToken;
  final String pluginToken;
  final String relayToken;

  bool get isEmpty =>
      apiKey.isEmpty &&
      bridgeToken.isEmpty &&
      pluginToken.isEmpty &&
      relayToken.isEmpty;
}

/// Storage for per-server secrets. The real implementation uses the platform
/// keystore through `flutter_secure_storage`. If no secure store is available,
/// secrets are kept in memory only and are never written to `lm_chat_data.json`.
abstract class SecretStore {
  Future<bool> isAvailable();

  /// True when the platform keystore protects the secrets. A private file
  /// fallback is still available, but the UI should say so.
  bool get isSecure;

  Future<ServerSecrets> read(String serverId);

  Future<void> write(String serverId, ServerSecrets secrets);

  Future<void> delete(String serverId);

  /// Raw key/value storage for non-server secrets (for example the sync
  /// identity seed).
  Future<String?> readSecret(String key);

  Future<void> writeSecret(String key, String value);

  Future<void> deleteSecret(String key);
}

class SecureSecretStore implements SecretStore {
  SecureSecretStore([this.storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage storage;
  bool? _available;

  @override
  bool get isSecure => true;

  static String _apiKey(String id) => 'lm_chat.$id.apiKey';
  static String _bridgeToken(String id) => 'lm_chat.$id.bridgeToken';
  static String _pluginToken(String id) => 'lm_chat.$id.pluginToken';
  static String _relayToken(String id) => 'lm_chat.$id.relayToken';
  static String _rawKey(String key) => 'lm_chat.$key';

  @override
  Future<bool> isAvailable() async {
    final cached = _available;
    if (cached != null) return cached;
    try {
      await storage.read(key: 'lm_chat.secret_probe');
      _available = true;
    } on MissingPluginException {
      _available = false;
    } on PlatformException {
      _available = false;
    } catch (_) {
      _available = false;
    }
    return _available!;
  }

  @override
  Future<ServerSecrets> read(String serverId) async {
    final apiKey = await storage.read(key: _apiKey(serverId)) ?? '';
    final bridgeToken = await storage.read(key: _bridgeToken(serverId)) ?? '';
    final pluginToken = await storage.read(key: _pluginToken(serverId)) ?? '';
    final relayToken = await storage.read(key: _relayToken(serverId)) ?? '';
    return ServerSecrets(
      apiKey: apiKey,
      bridgeToken: bridgeToken,
      pluginToken: pluginToken,
      relayToken: relayToken,
    );
  }

  @override
  Future<void> write(String serverId, ServerSecrets secrets) async {
    if (secrets.apiKey.isEmpty) {
      await storage.delete(key: _apiKey(serverId));
    } else {
      await storage.write(key: _apiKey(serverId), value: secrets.apiKey);
    }
    if (secrets.bridgeToken.isEmpty) {
      await storage.delete(key: _bridgeToken(serverId));
    } else {
      await storage.write(
        key: _bridgeToken(serverId),
        value: secrets.bridgeToken,
      );
    }
    if (secrets.pluginToken.isEmpty) {
      await storage.delete(key: _pluginToken(serverId));
    } else {
      await storage.write(
        key: _pluginToken(serverId),
        value: secrets.pluginToken,
      );
    }
    if (secrets.relayToken.isEmpty) {
      await storage.delete(key: _relayToken(serverId));
    } else {
      await storage.write(
        key: _relayToken(serverId),
        value: secrets.relayToken,
      );
    }
  }

  @override
  Future<void> delete(String serverId) async {
    await storage.delete(key: _apiKey(serverId));
    await storage.delete(key: _bridgeToken(serverId));
    await storage.delete(key: _pluginToken(serverId));
    await storage.delete(key: _relayToken(serverId));
  }

  @override
  Future<String?> readSecret(String key) => storage.read(key: _rawKey(key));

  @override
  Future<void> writeSecret(String key, String value) =>
      storage.write(key: _rawKey(key), value: value);

  @override
  Future<void> deleteSecret(String key) => storage.delete(key: _rawKey(key));
}

/// Private JSON file used when the platform has no Secret Service.
///
/// Linux desktops without gnome-keyring, KWallet or another
/// `org.freedesktop.secrets` provider would otherwise lose every token after
/// a restart. The file is written atomically with mode 0600; on Windows the
/// profile directory ACL applies instead.
class FileSecretStore implements SecretStore {
  FileSecretStore(this.file);

  final File file;
  Map<String, String>? _values;

  @override
  bool get isSecure => false;

  Future<Map<String, String>> _load() async {
    final cached = _values;
    if (cached != null) return cached;
    Map<String, String> values = {};
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        values = decoded.map(
          (key, value) => MapEntry(key.toString(), value.toString()),
        );
      }
    } catch (_) {
      values = {};
    }
    _values = values;
    return values;
  }

  Future<void> _flush() async {
    final values = _values ?? {};
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(values), flush: true);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', tmp.path]);
      } catch (_) {
        // chmod is best effort; the directory still belongs to the user.
      }
    } else if (await file.exists()) {
      // Windows does not replace an existing file with rename.
      await file.delete();
    }
    await tmp.rename(file.path);
  }

  @override
  Future<bool> isAvailable() async {
    try {
      await _load();
      await _flush();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<ServerSecrets> read(String serverId) async {
    final values = await _load();
    return ServerSecrets(
      apiKey: values['lm_chat.$serverId.apiKey'] ?? '',
      bridgeToken: values['lm_chat.$serverId.bridgeToken'] ?? '',
      pluginToken: values['lm_chat.$serverId.pluginToken'] ?? '',
      relayToken: values['lm_chat.$serverId.relayToken'] ?? '',
    );
  }

  Future<void> _put(String key, String value) async {
    final values = await _load();
    if (value.isEmpty) {
      values.remove(key);
    } else {
      values[key] = value;
    }
    _values = values;
    await _flush();
  }

  @override
  Future<void> write(String serverId, ServerSecrets secrets) async {
    await _put('lm_chat.$serverId.apiKey', secrets.apiKey);
    await _put('lm_chat.$serverId.bridgeToken', secrets.bridgeToken);
    await _put('lm_chat.$serverId.pluginToken', secrets.pluginToken);
    await _put('lm_chat.$serverId.relayToken', secrets.relayToken);
  }

  @override
  Future<void> delete(String serverId) async {
    await write(
      serverId,
      const ServerSecrets(apiKey: '', bridgeToken: '', pluginToken: ''),
    );
  }

  @override
  Future<String?> readSecret(String key) async {
    final values = await _load();
    return values[key];
  }

  @override
  Future<void> writeSecret(String key, String value) => _put(key, value);

  @override
  Future<void> deleteSecret(String key) => _put(key, '');
}

/// Uses the platform keystore when it is available and falls back to
/// [FileSecretStore], then to memory. Methods never throw because of a missing
/// Secret Service: relay login and settings keep working on minimal Linux
/// desktops.
class PlatformSecretStore implements SecretStore {
  PlatformSecretStore({
    FlutterSecureStorage? storage,
    Future<File> Function()? fallbackFile,
  }) : _secure = SecureSecretStore(storage ?? const FlutterSecureStorage()),
       _fallbackFile = fallbackFile ?? _defaultFallbackFile;

  final SecureSecretStore _secure;
  final Future<File> Function() _fallbackFile;
  final MemorySecretStore _memory = MemorySecretStore();

  SecretStore? _active;
  bool _secureMode = false;

  static Future<File> _defaultFallbackFile() async {
    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}${Platform.pathSeparator}secrets.json');
  }

  Future<SecretStore> _select() async {
    final selected = _active;
    if (selected != null) return selected;
    if (await _secure.isAvailable()) {
      _secureMode = true;
      _active = _secure;
      return _secure;
    }
    try {
      final fallback = FileSecretStore(await _fallbackFile());
      if (await fallback.isAvailable()) {
        _active = fallback;
        return fallback;
      }
    } catch (_) {
      // Fall through to memory.
    }
    _active = _memory;
    return _memory;
  }

  @override
  bool get isSecure => _secureMode;

  @override
  Future<bool> isAvailable() async {
    final selected = await _select();
    return selected != _memory;
  }

  @override
  Future<ServerSecrets> read(String serverId) async =>
      (await _select()).read(serverId);

  @override
  Future<void> write(String serverId, ServerSecrets secrets) async =>
      (await _select()).write(serverId, secrets);

  @override
  Future<void> delete(String serverId) async =>
      (await _select()).delete(serverId);

  @override
  Future<String?> readSecret(String key) async =>
      (await _select()).readSecret(key);

  @override
  Future<void> writeSecret(String key, String value) async =>
      (await _select()).writeSecret(key, value);

  @override
  Future<void> deleteSecret(String key) async =>
      (await _select()).deleteSecret(key);
}

/// In-memory store used by tests. It keeps secrets for the lifetime of the
/// process and never persists them.
class MemorySecretStore implements SecretStore {
  final Map<String, ServerSecrets> _values = {};
  final Map<String, String> _raw = {};

  @override
  bool get isSecure => true;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<ServerSecrets> read(String serverId) async =>
      _values[serverId] ?? const ServerSecrets();

  @override
  Future<void> write(String serverId, ServerSecrets secrets) async {
    if (secrets.isEmpty) {
      _values.remove(serverId);
    } else {
      _values[serverId] = secrets;
    }
  }

  @override
  Future<void> delete(String serverId) async {
    _values.remove(serverId);
  }

  @override
  Future<String?> readSecret(String key) async => _raw[key];

  @override
  Future<void> writeSecret(String key, String value) async {
    _raw[key] = value;
  }

  @override
  Future<void> deleteSecret(String key) async {
    _raw.remove(key);
  }
}
