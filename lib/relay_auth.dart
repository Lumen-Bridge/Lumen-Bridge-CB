import 'dart:convert';

import 'package:http/http.dart' as http;

class RelayAuthException implements Exception {
  const RelayAuthException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class RelayUser {
  const RelayUser({required this.id, required this.username, this.role = ''});

  final String id;
  final String username;
  final String role;

  factory RelayUser.fromJson(Map<String, dynamic> json) => RelayUser(
    id: json['id']?.toString() ?? '',
    username: json['username']?.toString() ?? '',
    role: json['role']?.toString() ?? '',
  );
}

class RelaySession {
  const RelaySession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
    required this.user,
  });

  final String accessToken;
  final String refreshToken;
  final int expiresIn;
  final RelayUser user;

  DateTime get accessExpiresAt =>
      DateTime.now().add(Duration(seconds: expiresIn <= 0 ? 900 : expiresIn));
}

class RelayDevice {
  const RelayDevice({
    required this.id,
    required this.name,
    required this.online,
    this.streams = 0,
    this.access = 'owner',
    this.owner = '',
    this.sharedWith = const [],
    this.apiKey = '',
    this.pluginToken = '',
    this.localLMStudio = '',
    this.localBridge = '',
    this.localPlugin = '',
    this.e2ePublicKey = '',
    this.services = const [],
    this.agentVersion = '',
    this.lastSeenAt = 0,
  });

  final String id;
  final String name;
  final bool online;
  final int streams;
  final String access;
  final String owner;
  final List<String> sharedWith;
  final String apiKey;
  final String pluginToken;
  final String localLMStudio;
  final String localBridge;
  final String localPlugin;
  final String e2ePublicKey;
  final List<String> services;
  final String agentVersion;
  final int lastSeenAt;

  bool get isOwner => access == 'owner';

  factory RelayDevice.fromJson(Map<String, dynamic> json) {
    final local = json['local'] is Map
        ? Map<String, dynamic>.from(json['local'] as Map)
        : const <String, dynamic>{};
    return RelayDevice(
      id: json['id']?.toString() ?? '',
      name: (json['name']?.toString() ?? '').trim().isEmpty
          ? 'LM Studio'
          : json['name'].toString().trim(),
      online: json['online'] == true,
      streams: (json['streams'] as num?)?.toInt() ?? 0,
      access: json['access']?.toString() ?? 'owner',
      owner: json['owner']?.toString() ?? '',
      sharedWith:
          (json['shared_with'] as List?)?.whereType<String>().toList() ??
          const [],
      apiKey: json['api_key']?.toString() ?? '',
      pluginToken: json['plugin_token']?.toString() ?? '',
      localLMStudio: local['lmstudio']?.toString() ?? '',
      localBridge: local['bridge']?.toString() ?? '',
      localPlugin: local['plugin']?.toString() ?? '',
      e2ePublicKey: json['e2e_public_key']?.toString() ?? '',
      services:
          (json['services'] as List?)?.whereType<String>().toList() ?? const [],
      agentVersion: json['agent_version']?.toString() ?? '',
      lastSeenAt: (json['last_seen_at'] as num?)?.toInt() ?? 0,
    );
  }
}

class RelayPairingCode {
  const RelayPairingCode({
    required this.code,
    required this.expiresAt,
    this.relayUrl = '',
  });

  final String code;
  final DateTime expiresAt;
  final String relayUrl;
}

/// Client for the relay account API (`/api/auth/*`).
class RelayAuthClient {
  RelayAuthClient(String baseUrl, [http.Client? client])
    : baseUrl = _normalize(baseUrl),
      _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;
  static const Duration _timeout = Duration(seconds: 25);

  static String _normalize(String value) {
    var url = value.trim();
    if (url.isEmpty) return '';
    if (!url.contains('://')) url = 'https://$url';
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  Uri _uri(String path) => Uri.parse('$baseUrl/api/auth/$path');

  Future<RelaySession> login(String username, String password) async {
    final response = await _client
        .post(
          _uri('login'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'username': username, 'password': password}),
        )
        .timeout(_timeout);
    final json = _decode(response);
    if (response.statusCode != 200 || json['ok'] != true) {
      throw RelayAuthException(
        _error(json, response.statusCode),
        statusCode: response.statusCode,
      );
    }
    return _session(json);
  }

  Future<RelaySession> refresh(String refreshToken) async {
    final response = await _client
        .post(
          _uri('refresh'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'refresh_token': refreshToken}),
        )
        .timeout(_timeout);
    final json = _decode(response);
    if (response.statusCode != 200 || json['ok'] != true) {
      throw RelayAuthException(
        _error(json, response.statusCode),
        statusCode: response.statusCode,
      );
    }
    return _session(json);
  }

  Future<RelayPairingCode> pairingCode(String accessToken) async {
    final response = await _client
        .post(
          _uri('pairing'),
          headers: {
            'Authorization': 'Bearer $accessToken',
            'Content-Type': 'application/json',
          },
          body: '{}',
        )
        .timeout(_timeout);
    final json = _decode(response);
    if (response.statusCode != 200 || json['ok'] != true) {
      throw RelayAuthException(
        _error(json, response.statusCode),
        statusCode: response.statusCode,
      );
    }
    final code = json['code']?.toString() ?? '';
    final expires = (json['expires_at'] as num?)?.toInt() ?? 0;
    if (code.isEmpty || expires <= 0) {
      throw const RelayAuthException('Relay не выдал код привязки');
    }
    return RelayPairingCode(
      code: code,
      expiresAt: DateTime.fromMillisecondsSinceEpoch(expires),
      relayUrl: json['relay_url']?.toString() ?? '',
    );
  }

  Future<List<RelayDevice>> devices(String accessToken) async {
    final response = await _client
        .get(_uri('devices'), headers: {'Authorization': 'Bearer $accessToken'})
        .timeout(_timeout);
    final json = _decode(response);
    if (response.statusCode != 200 || json['ok'] != true) {
      throw RelayAuthException(
        _error(json, response.statusCode),
        statusCode: response.statusCode,
      );
    }
    final list = json['devices'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((item) => RelayDevice.fromJson(Map<String, dynamic>.from(item)))
        .where((device) => device.id.isNotEmpty)
        .toList(growable: false);
  }

  Future<void> logout(String accessToken) async {
    try {
      await _client
          .post(
            _uri('logout'),
            headers: {'Authorization': 'Bearer $accessToken'},
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      // Logout is best-effort; local tokens are removed either way.
    }
  }

  void close() => _client.close();

  static RelaySession _session(Map<String, dynamic> json) {
    final access = json['access_token']?.toString() ?? '';
    final refresh = json['refresh_token']?.toString() ?? '';
    if (access.isEmpty || refresh.isEmpty) {
      throw RelayAuthException('Relay вернул неполный ответ входа.');
    }
    final user = json['user'] is Map
        ? RelayUser.fromJson(Map<String, dynamic>.from(json['user'] as Map))
        : const RelayUser(id: '', username: '');
    return RelaySession(
      accessToken: access,
      refreshToken: refresh,
      expiresIn: (json['expires_in'] as num?)?.toInt() ?? 900,
      user: user,
    );
  }

  static Map<String, dynamic> _decode(http.Response response) {
    if (response.body.trim().isEmpty) return const {};
    try {
      final value = jsonDecode(utf8.decode(response.bodyBytes));
      if (value is Map<String, dynamic>) return value;
      if (value is Map) return Map<String, dynamic>.from(value);
    } catch (_) {
      // Plain-text proxy error.
    }
    return const {};
  }

  static String _error(Map<String, dynamic> json, int status) {
    final message = json['error']?.toString().trim() ?? '';
    if (message.isNotEmpty) {
      if (message == 'invalid credentials') return 'Неверный логин или пароль.';
      if (message == 'too many attempts') {
        return 'Слишком много попыток. Попробуйте позже.';
      }
      return message;
    }
    if (status == 401) return 'Неверный логин или пароль.';
    if (status == 429) return 'Слишком много попыток. Попробуйте позже.';
    return 'Relay ответил $status';
  }
}
