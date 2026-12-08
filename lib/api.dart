import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'api_exception.dart';
import 'chat_chunks.dart';
import 'colibri.dart';
import 'e2e.dart';
import 'format_utils.dart';
import 'l10n.dart';
import 'models.dart';
import 'providers/anthropic_protocol.dart';
import 'providers/openai_protocol.dart';
import 'providers/provider_common.dart';
import 'stream_probe.dart';

export 'api_exception.dart';
export 'chat_chunks.dart';
export 'providers/anthropic_protocol.dart' show buildAnthropicBody;
export 'providers/openai_protocol.dart'
    show buildOpenAiChatBody, buildOpenAiResponsesBody;

class _OpenAiSendResult {
  const _OpenAiSendResult(this.response, this.dropped);

  final http.StreamedResponse response;
  final List<String> dropped;
}

class ModelLoadResult {
  const ModelLoadResult({
    this.gpuConfirmed,
    this.warning,
    this.command,
    this.viaBridge = false,
  });

  /// null — GPU-параметр не запрашивался; true — сервер подтвердил его.
  final bool? gpuConfirmed;

  /// Понятное объяснение, если параметр не применился.
  final String? warning;

  /// Готовая команда `lms load` для ручного запуска на сервере.
  final String? command;

  /// true — модель загружена через HTTP-мостик к `lms`.
  final bool viaBridge;
}

class BridgeHealth {
  const BridgeHealth({
    required this.ok,
    this.version,
    this.apiVersion,
    this.features = const [],
    this.error,
  });

  final bool ok;
  final String? version;
  final int? apiVersion;
  final List<String> features;
  final String? error;

  /// Old bridges have no `api` field; assume `/chat` exists and let the 404
  /// fallback decide.
  bool get supportsChat => apiVersion == null || features.contains('chat');
}

class BridgeEstimateResult {
  const BridgeEstimateResult({this.output = '', this.error});

  final String output;
  final String? error;

  bool get ok => error == null;
}

/// The bridge is too old and has no `/chat` endpoint.
class BridgeChatUnsupported implements Exception {
  const BridgeChatUnsupported();
}

class LmClient {
  LmClient({
    this.idleTimeout = const Duration(minutes: 10),
    this.responseTimeout = const Duration(minutes: 10),
    this.bridgeRetryWindow = const Duration(minutes: 10),
    this.bridgeRetryMinDelay = const Duration(seconds: 1),
    this.bridgeRetryMaxDelay = const Duration(seconds: 15),
  });

  /// How long to wait for the next byte of a streamed answer before giving up.
  ///
  /// LM Studio sends nothing while the model generates a large tool call: the
  /// whole call arrives as a single event at the end. A tool call that writes a
  /// big file can take minutes, so a short idle timeout used to close the
  /// socket mid-answer and the server logged "Client disconnected".
  final Duration idleTimeout;

  /// How long to wait for the response headers. Loading a model and processing
  /// a long prompt can take minutes before the stream starts.
  final Duration responseTimeout;

  /// How long a bridge job may stay unreachable before the app gives up.
  ///
  /// The generation keeps running on the server, so a short dropout (Wi-Fi
  /// roaming, a `502/503/504` from a proxy in front of the bridge) does not
  /// lose the answer: polling resumes from the last received `jobSeq`.
  final Duration bridgeRetryWindow;

  /// Pause before the first retry. It doubles up to [bridgeRetryMaxDelay].
  final Duration bridgeRetryMinDelay;

  /// Upper bound for the pause between bridge retries.
  final Duration bridgeRetryMaxDelay;

  http.Client? _client;

  http.Client get _http => _client ??= http.Client();

  /// Checks whether the LAN address answers without switching transports.
  /// Any HTTP response below 500 counts as reachable: a 401 still proves that
  /// LM Studio is running, while a timeout or connection error means the app is
  /// probably away from the local network.
  Future<bool> probeLocal(ServerConfig server, {Duration? timeout}) async {
    final base = server.lanBase;
    if (base.isEmpty) return false;
    final headers = <String, String>{};
    final key = server.apiKey.trim();
    if (server.effectiveProtocol == ServerProtocol.anthropic) {
      headers['anthropic-version'] = _anthropicVersion;
      if (key.isNotEmpty) headers['x-api-key'] = key;
    } else if (key.isNotEmpty) {
      headers['Authorization'] = 'Bearer $key';
    }
    try {
      final response = await _http
          .get(Uri.parse('$base/v1/models'), headers: headers)
          .timeout(timeout ?? const Duration(milliseconds: 1500));
      if (response.statusCode == 401 && key.isEmpty) {
        // The LAN endpoint requires a token that only the agent knows how to
        // inject; account profiles should use the relay route instead.
        return false;
      }
      return response.statusCode < 500;
    } catch (_) {
      return false;
    }
  }

  /// Wraps the shared client when this server uses E2E over the relay.
  http.Client _clientFor(ServerConfig server) {
    final base = _http;
    if (!server.hasRelayE2e) return base;
    return RelayE2eClient(server, base);
  }

  /// Refuses cleartext API requests to public hosts before any socket is opened.
  void _ensureBaseSafe(ServerConfig server) {
    final error = server.baseSecurityError;
    if (error != null) throw ApiException(error);
  }

  /// Refuses cleartext bridge requests to public hosts.
  void _ensureBridgeSafe(ServerConfig server) {
    final error = server.bridgeSecurityError;
    if (error != null) throw ApiException('Мост: $error');
  }

  bool _cancelled = false;
  String? _activeJob;
  ServerConfig? _activeJobServer;

  /// Aborts the in-flight request, if any.
  void close() {
    _client?.close();
    _client = null;
  }

  /// Stops the running bridge job and closes the connection.
  Future<void> abort() async {
    _cancelled = true;
    final job = _activeJob;
    final server = _activeJobServer;
    _activeJob = null;
    _activeJobServer = null;
    close();
    if (job != null && server != null) {
      try {
        await _cancelBridgeJob(server, job);
      } catch (_) {
        // The job will expire on the server anyway.
      }
    }
  }

  Map<String, String> _headers(ServerConfig server) {
    final headers = <String, String>{'Content-Type': 'application/json'};
    headers.addAll(server.relayHeaders);
    final key = server.apiKey.trim();
    if (server.protocol == ServerProtocol.anthropic) {
      headers['anthropic-version'] = _anthropicVersion;
      if (key.isNotEmpty) headers['x-api-key'] = key;
    } else if (key.isNotEmpty) {
      headers['Authorization'] = 'Bearer $key';
    }
    return headers;
  }

  // ------------------------------------------------------------------ bridge

  Map<String, String> _bridgeHeaders(ServerConfig server) {
    final headers = <String, String>{'Content-Type': 'application/json'};
    headers.addAll(server.relayHeaders);
    // colibri's proxy uses the server API token for /chat; LM Studio's
    // separate bridge uses the plugin token.
    final token = server.isColibri
        ? server.apiKey.trim()
        : server.effectiveBridgeToken;
    if (token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  /// Maps a 0..1 offload ratio to the value accepted by `lms load --gpu`.
  String _bridgeGpu(double ratio) {
    if (ratio <= 0) return 'off';
    if (ratio >= 1) return 'max';
    return ratio.toStringAsFixed(2);
  }

  Future<BridgeHealth> bridgeHealth(ServerConfig server) async {
    _ensureBridgeSafe(server);
    final response = await _clientFor(server)
        .get(server.bridgeUri('health'), headers: _bridgeHeaders(server))
        .timeout(const Duration(seconds: 10));
    final decoded = _decodeBridge(_bodyText(response));
    if (response.statusCode == 200 && decoded['ok'] == true) {
      final version = decoded['lms']?.toString();
      final apiVersion = (decoded['api'] as num?)?.toInt();
      final features =
          (decoded['features'] as List?)?.whereType<String>().toList(
            growable: false,
          ) ??
          const <String>[];
      return BridgeHealth(
        ok: true,
        version: version,
        apiVersion: apiVersion,
        features: features,
      );
    }
    return BridgeHealth(ok: false, error: _bridgeError(response, decoded));
  }

  /// Loads a model on the server through the `lms` bridge. Unlike the REST
  /// endpoint this supports real GPU offload.
  Future<ModelLoadResult> bridgeLoad(
    ServerConfig server,
    String model, {
    int? contextLength,
    int? ttlSeconds,
    double? gpuRatio,
  }) async {
    _ensureBridgeSafe(server);
    final body = <String, dynamic>{
      'model': model,
      if (contextLength != null && contextLength > 0)
        'context_length': contextLength,
      if (ttlSeconds != null && ttlSeconds > 0) 'ttl': ttlSeconds,
      if (gpuRatio != null) 'gpu': _bridgeGpu(gpuRatio),
    };
    final response = await _clientFor(server)
        .post(
          server.bridgeUri('load'),
          headers: _bridgeHeaders(server),
          body: jsonEncode(body),
        )
        .timeout(const Duration(minutes: 15));
    final decoded = _decodeBridge(_bodyText(response));
    if (response.statusCode != 200 || decoded['ok'] == false) {
      throw ApiException(_bridgeError(response, decoded));
    }
    return ModelLoadResult(
      viaBridge: true,
      gpuConfirmed: gpuRatio == null ? null : true,
    );
  }

  Future<void> bridgeUnload(
    ServerConfig server, {
    String? model,
    bool all = false,
  }) async {
    _ensureBridgeSafe(server);
    final body = all ? {'all': true} : {'model': model ?? ''};
    final response = await _clientFor(server)
        .post(
          server.bridgeUri('unload'),
          headers: _bridgeHeaders(server),
          body: jsonEncode(body),
        )
        .timeout(const Duration(minutes: 2));
    final decoded = _decodeBridge(_bodyText(response));
    if (response.statusCode != 200 || decoded['ok'] == false) {
      throw ApiException(_bridgeError(response, decoded));
    }
  }

  /// Reports estimated memory usage without loading the model.
  Future<BridgeEstimateResult> bridgeEstimate(
    ServerConfig server,
    String model, {
    int? contextLength,
    double? gpuRatio,
  }) async {
    _ensureBridgeSafe(server);
    final body = <String, dynamic>{
      'model': model,
      if (contextLength != null && contextLength > 0)
        'context_length': contextLength,
      if (gpuRatio != null) 'gpu': _bridgeGpu(gpuRatio),
    };
    final response = await _clientFor(server)
        .post(
          server.bridgeUri('estimate'),
          headers: _bridgeHeaders(server),
          body: jsonEncode(body),
        )
        .timeout(const Duration(minutes: 2));
    final decoded = _decodeBridge(_bodyText(response));
    if (response.statusCode != 200 || decoded['ok'] == false) {
      return BridgeEstimateResult(error: _bridgeError(response, decoded));
    }
    return BridgeEstimateResult(
      output: (decoded['output'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> _decodeBridge(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // Not JSON: the caller falls back to the raw body.
    }
    return const <String, dynamic>{};
  }

  String _bridgeError(http.Response response, Map<String, dynamic> decoded) {
    if (response.statusCode == 401) {
      return L10n.t('Неверный токен мостика (401)');
    }
    if (response.statusCode == 404) {
      return L10n.t(
        'Мостик не найден (404). Проверьте адрес и обновите '
        'lms_gpu_bridge.py.',
      );
    }
    final error = decoded['error'];
    if (error is String && error.trim().isNotEmpty) {
      return bridgeErrorMessage(error);
    }
    var detail = sanitizeCliOutput(_bodyText(response));
    if (detail.length > 300) detail = '${detail.substring(0, 300)}…';
    return 'Ошибка мостика ${response.statusCode}'
        '${detail.isEmpty ? '' : ': $detail'}';
  }

  /// Lists models with metadata (context size, loaded state) via the native
  /// `/api/v1/models` endpoint and falls back to OpenAI-compatible `/v1/models`
  /// on older LM Studio builds.
  Future<List<LmModelInfo>> fetchModelsInfo(ServerConfig server) async {
    _ensureBaseSafe(server);
    final protocol = server.effectiveProtocol;
    if (protocol == ServerProtocol.anthropic) {
      return _fetchAnthropicModels(server);
    }
    if (protocol.usesOpenAi) {
      return _fetchOpenAiModels(server, served: server.isColibri);
    }
    final response = await _clientFor(server)
        .get(server.apiV1('models'), headers: _headers(server))
        .timeout(const Duration(seconds: 20));

    if (response.statusCode == 200) {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map && decoded['models'] is List) {
        return _parseModels(decoded['models'] as List);
      }
    } else if (response.statusCode != 404 && response.statusCode != 405) {
      throw ApiException(_httpError(response.statusCode, response.body));
    }

    final compat = await _clientFor(server)
        .get(server.modelsUri, headers: _headers(server))
        .timeout(const Duration(seconds: 20));
    if (compat.statusCode != 200) {
      throw ApiException(_httpError(compat.statusCode, compat.body));
    }
    final decoded = jsonDecode(utf8.decode(compat.bodyBytes));
    final list = decoded is Map ? decoded['data'] : decoded;
    if (list is! List) {
      throw ApiException(L10n.t('Неожиданный ответ от сервера моделей'));
    }
    return _parseModels(list);
  }

  List<LmModelInfo> _parseModels(List list, {bool served = false}) =>
      parseModelList(list, served: served);

  Future<List<LmModelInfo>> _fetchOpenAiModels(
    ServerConfig server, {
    bool served = false,
  }) async {
    final response = await _clientFor(server)
        .get(server.modelsUri, headers: _headers(server))
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw ApiException(
        _httpError(
          response.statusCode,
          response.body,
          protocol: server.effectiveProtocol,
        ),
        statusCode: response.statusCode,
      );
    }
    final decoded = _decodeJson(response.bodyBytes);
    final list = decoded is Map ? decoded['data'] : decoded;
    if (list is! List) {
      throw ApiException(L10n.t('Неожиданный ответ от сервера моделей'));
    }
    return _parseModels(list, served: served);
  }

  Future<List<LmModelInfo>> _fetchAnthropicModels(ServerConfig server) async {
    final uri = server.modelsUri.replace(
      queryParameters: const {'limit': '1000'},
    );
    final response = await _clientFor(server)
        .get(uri, headers: _headers(server))
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw ApiException(
        _httpError(
          response.statusCode,
          response.body,
          protocol: server.effectiveProtocol,
        ),
        statusCode: response.statusCode,
      );
    }
    final decoded = _decodeJson(response.bodyBytes);
    final list = decoded is Map ? decoded['data'] : decoded;
    if (list is! List) {
      throw ApiException(L10n.t('Неожиданный ответ от сервера моделей'));
    }
    return _parseModels(list);
  }

  Object? _decodeJson(List<int> bytes) {
    try {
      return jsonDecode(utf8.decode(bytes));
    } catch (_) {
      throw ApiException(L10n.t('Сервер вернул некорректный JSON'));
    }
  }

  /// Decodes a response as UTF-8 regardless of the header casing.
  ///
  /// `package:http` looks up `content-type` in lowercase; a response rebuilt
  /// from an E2E frame with a canonical `Content-Type` key would fall back to
  /// Latin-1. The proxy, LM Studio and colibri all speak UTF-8.
  String _bodyText(http.Response response) =>
      utf8.decode(response.bodyBytes, allowMalformed: true);

  /// Detects the API family of a [ServerProtocol.auto] profile.
  ///
  /// Returns null when the server cannot be reached or answers nothing
  /// recognisable, so the caller can keep the previous assumption instead of
  /// overwriting a working profile while offline.
  Future<ServerProtocol?> detectProtocol(ServerConfig server) async {
    _ensureBaseSafe(server);
    final client = _clientFor(server);
    final headers = _headers(server);

    Future<http.Response?> get(String path, Duration timeout) async {
      try {
        return await client
            .get(Uri.parse('${server.normalizedBase}$path'), headers: headers)
            .timeout(timeout);
      } catch (_) {
        return null;
      }
    }

    Map<String, dynamic>? decode(http.Response response) {
      if (response.statusCode != 200) return null;
      try {
        final value = jsonDecode(utf8.decode(response.bodyBytes));
        return value is Map ? Map<String, dynamic>.from(value) : null;
      } catch (_) {
        return null;
      }
    }

    final health = decode(
      await get('/health', const Duration(seconds: 3)) ?? http.Response('', 0),
    );
    if (health != null && _looksLikeColibriHealth(health)) {
      return ServerProtocol.colibri;
    }

    final native = decode(
      await get('/api/v1/models', const Duration(seconds: 3)) ??
          http.Response('', 0),
    );
    if (native != null && native['models'] is List) {
      return ServerProtocol.lmStudio;
    }

    final compat = decode(
      await get('/v1/models', const Duration(seconds: 5)) ??
          http.Response('', 0),
    );
    if (compat != null) {
      final list = compat['data'];
      if (list is List && list.isNotEmpty && list.first is Map) {
        final first = Map<String, dynamic>.from(list.first as Map);
        if (first['owned_by'] == 'colibri' || first['capabilities'] is List) {
          return ServerProtocol.colibri;
        }
        return ServerProtocol.openAiChat;
      }
    }
    return null;
  }

  bool _looksLikeColibriHealth(Map<String, dynamic> json) {
    if (json['arch'] != null ||
        json['scheduler'] != null ||
        json['kv_slots'] != null ||
        json['engine_restarts'] != null) {
      return true;
    }
    final capabilities = json['capabilities'];
    return capabilities is List && capabilities.contains('systemone');
  }

  /// Reads colibri's `/health`. Unlike `/v1/models`, it also reports an engine
  /// that is restarting or down while the HTTP side is still alive.
  Future<ColibriHealth> fetchColibriHealth(ServerConfig server) async {
    _ensureBaseSafe(server);
    final response = await _clientFor(server)
        .get(
          Uri.parse('${server.normalizedBase}/health'),
          headers: _headers(server),
        )
        .timeout(const Duration(seconds: 10));
    // 503 is colibri's normal answer while the engine is restarting or down;
    // the body still carries the status the panel needs to show.
    final decoded = _decodeJsonObject(
      response,
      'состояние colibri',
      allowedStatuses: const {200, 503},
    );
    return ColibriHealth.fromJson(decoded);
  }

  Future<ColibriExperts> fetchColibriExperts(
    ServerConfig server, {
    int? since,
  }) async {
    _ensureBaseSafe(server);
    final query = since == null ? '' : '?since=$since';
    final response = await _clientFor(server)
        .get(
          Uri.parse('${server.normalizedBase}/experts$query'),
          headers: _headers(server),
        )
        .timeout(const Duration(seconds: 10));
    final decoded = _decodeJsonObject(response, 'карта экспертов colibri');
    return ColibriExperts.fromJson(decoded);
  }

  Future<ColibriProfile> fetchColibriProfile(ServerConfig server) async {
    _ensureBaseSafe(server);
    final response = await _clientFor(server)
        .get(
          Uri.parse('${server.normalizedBase}/profile'),
          headers: _headers(server),
        )
        .timeout(const Duration(seconds: 10));
    final decoded = _decodeJsonObject(response, 'профиль colibri');
    return ColibriProfile.fromJson(decoded);
  }

  Future<ColibriPower> fetchColibriPower(ServerConfig server) async {
    _ensureBaseSafe(server);
    final response = await _clientFor(server)
        .get(
          Uri.parse('${server.normalizedBase}/power'),
          headers: _headers(server),
        )
        .timeout(const Duration(seconds: 10));
    final decoded = _decodeJsonObject(response, 'энергопотребление colibri');
    return ColibriPower.fromJson(decoded);
  }

  Map<String, dynamic> _decodeJsonObject(
    http.Response response,
    String what, {
    Set<int> allowedStatuses = const {200},
  }) {
    if (!allowedStatuses.contains(response.statusCode)) {
      throw ApiException(_httpError(response.statusCode, _bodyText(response)));
    }
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // The caller gets a readable error below.
    }
    throw ApiException('Неожиданный ответ: $what');
  }

  /// Loads a model with explicit launch configuration.
  ///
  /// `physical_batch_size` and `parallel` need LM Studio 0.4.15 / 0.4.0 or
  /// newer. GPU offload ratio is sent as `gpu: {ratio}` (the shape used by the
  /// LM Studio SDK). If the server rejects an advanced field with 400/422, the
  /// request is retried without it and the result warns which settings were
  /// not applied.
  Future<ModelLoadResult> loadModel(
    ServerConfig server,
    String model, {
    int? contextLength,
    int? evalBatchSize,
    int? physicalBatchSize,
    int? maxConcurrentPredictions,
    bool? flashAttention,
    bool? offloadKvCache,
    double? gpuRatio,
  }) async {
    _ensureBaseSafe(server);
    final base = <String, dynamic>{
      'model': model,
      if (contextLength != null && contextLength > 0)
        'context_length': contextLength,
      if (evalBatchSize != null && evalBatchSize > 0)
        'eval_batch_size': evalBatchSize,
      'flash_attention': ?flashAttention,
      'offload_kv_cache_to_gpu': ?offloadKvCache,
    };

    final ratio = gpuRatio == null
        ? null
        : gpuRatio < 0
        ? 0.0
        : gpuRatio > 1
        ? 1.0
        : gpuRatio;
    final optional = <String, dynamic>{
      if (ratio != null) 'gpu': {'ratio': ratio},
      if (physicalBatchSize != null && physicalBatchSize > 0)
        'physical_batch_size': physicalBatchSize,
      if (maxConcurrentPredictions != null && maxConcurrentPredictions > 0)
        'parallel': maxConcurrentPredictions,
    };

    // Drop the least-supported field first: REST has no documented `gpu`,
    // physical batch size appeared in 0.4.15, `parallel` in 0.4.
    const dropOrder = ['gpu', 'physical_batch_size', 'parallel'];
    final dropped = <String>[];
    late http.Response response;
    while (true) {
      response = await _postLoad(server, {
        ...base,
        ...optional,
        if (optional.containsKey('gpu')) 'echo_load_config': true,
      });
      if (response.statusCode != 400 && response.statusCode != 422) break;
      String? next;
      for (final key in dropOrder) {
        if (optional.containsKey(key)) {
          next = key;
          break;
        }
      }
      if (next == null) break;
      optional.remove(next);
      dropped.add(next);
    }
    _ensureLoadOk(response);

    bool? gpuConfirmed;
    if (ratio != null) {
      gpuConfirmed = dropped.contains('gpu')
          ? false
          : _gpuEchoed(response.body);
    }

    final warnings = <String>[];
    if (dropped.contains('gpu')) {
      warnings.add(
        'LM Studio не принимает передачу на GPU через REST API, '
        'поэтому модель загружена с настройками сервера. '
        'Задайте оффлоад вручную на Ubuntu:',
      );
    }
    final rejected = [
      if (dropped.contains('physical_batch_size')) 'physical batch size',
      if (dropped.contains('parallel')) 'max concurrent predictions',
    ];
    if (rejected.isNotEmpty) {
      final hints = <String>[
        if (dropped.contains('physical_batch_size'))
          'physical batch size — LM Studio 0.4.15+',
        if (dropped.contains('parallel'))
          'max concurrent predictions — LM Studio 0.4.0+',
      ];
      warnings.add(
        'LM Studio не приняла ${rejected.join(' и ')} — эти параметры '
        'не применены (${hints.join(', ')}).',
      );
    }
    if (ratio != null && gpuConfirmed == false && !dropped.contains('gpu')) {
      warnings.add(
        'Сервер принял запрос, но не подтвердил передачу на GPU '
        'в ответе. Проверьте настройки модели в LM Studio.',
      );
    }

    return ModelLoadResult(
      gpuConfirmed: gpuConfirmed,
      warning: warnings.isEmpty ? null : warnings.join('\n\n'),
      command: dropped.contains('gpu') ? gpuCommand(model, ratio!) : null,
    );
  }

  Future<http.Response> _postLoad(
    ServerConfig server,
    Map<String, dynamic> body,
  ) {
    return _clientFor(server)
        .post(
          server.apiV1('models/load'),
          headers: _headers(server),
          body: jsonEncode(body),
        )
        .timeout(const Duration(minutes: 10));
  }

  void _ensureLoadOk(http.Response response) {
    if (response.statusCode != 200) {
      throw ApiException(_httpError(response.statusCode, response.body));
    }
  }

  /// Detects a GPU-related field in the echoed `load_config`.
  bool _gpuEchoed(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return false;
      final config = decoded['load_config'];
      if (config is! Map) return false;
      for (final key in config.keys) {
        final name = key.toString().toLowerCase();
        if (name == 'offload_kv_cache_to_gpu') continue;
        if (name.contains('gpu') || name == 'offload_ratio') return true;
      }
    } catch (_) {
      // Body is not JSON.
    }
    return false;
  }

  Future<void> unloadModel(ServerConfig server, String instanceId) async {
    _ensureBaseSafe(server);
    final response = await _clientFor(server)
        .post(
          server.apiV1('models/unload'),
          headers: _headers(server),
          body: jsonEncode({'instance_id': instanceId}),
        )
        .timeout(const Duration(seconds: 60));
    if (response.statusCode != 200) {
      throw ApiException(_httpError(response.statusCode, response.body));
    }
  }

  // ------------------------------------------------------------- bridge chat

  /// Starts a generation on the bridge and streams its events. The answer keeps
  /// being produced on the server even if the app is frozen or killed.
  Stream<ChatChunk> streamChatViaBridge({
    required ServerConfig server,
    required String model,
    required List<Map<String, dynamic>> messages,
    required double temperature,
    required double topP,
    int topK = 0,
    double repeatPenalty = 1.0,
    required int maxTokens,
    ResponseFormat? format,
    int? ttlSeconds,
    String? jobId,
    void Function(String job)? onJob,
    void Function(int next)? onSeq,
  }) async* {
    _ensureBridgeSafe(server);
    _cancelled = false;
    final job = jobId ?? newId();
    final body = jsonEncode(
      _chatRequestBody(
        model: model,
        messages: messages,
        temperature: temperature,
        topP: topP,
        topK: topK,
        repeatPenalty: repeatPenalty,
        maxTokens: maxTokens,
        format: format,
        ttlSeconds: ttlSeconds,
        job: job,
        protocol: server.effectiveProtocol,
      ),
    );

    // The bridge dedupes by job id, so a retried start cannot generate the
    // same answer twice if the first response was lost.
    DateTime? retryingSince;
    var delay = bridgeRetryMinDelay;
    late http.Response response;
    while (true) {
      try {
        response = await _clientFor(server)
            .post(
              server.bridgeUri('chat'),
              headers: _bridgeHeaders(server),
              body: body,
            )
            .timeout(const Duration(seconds: 60));
      } catch (_) {
        if (_cancelled) return;
        final since = retryingSince ??= DateTime.now();
        if (!_bridgeRetryAllowed(since)) rethrow;
        if (!await _bridgePause(delay)) return;
        delay = _nextBridgeDelay(delay);
        continue;
      }
      if (_isTransientBridgeStatus(response.statusCode)) {
        final since = retryingSince ??= DateTime.now();
        if (!_bridgeRetryAllowed(since)) {
          throw ApiException(
            _bridgeError(response, _decodeBridge(_bodyText(response))),
          );
        }
        if (!await _bridgePause(delay)) return;
        delay = _nextBridgeDelay(delay);
        continue;
      }
      retryingSince = null;
      delay = bridgeRetryMinDelay;
      break;
    }

    if (response.statusCode == 404 || response.statusCode == 405) {
      throw const BridgeChatUnsupported();
    }
    final decoded = _decodeBridge(_bodyText(response));
    if (response.statusCode != 200 || decoded['ok'] == false) {
      throw ApiException(_bridgeError(response, decoded));
    }

    _activeJob = job;
    _activeJobServer = server;
    onJob?.call(job);
    yield* _pollBridgeJob(server, job, since: 0, onSeq: onSeq);
  }

  /// Re-attaches to a job that was started earlier (for example before the
  /// process was killed) and streams the events that have not been seen yet.
  Stream<ChatChunk> streamBridgeJob(
    ServerConfig server,
    String job, {
    int since = 0,
    void Function(int next)? onSeq,
  }) async* {
    _ensureBridgeSafe(server);
    _cancelled = false;
    _activeJob = job;
    _activeJobServer = server;
    yield* _pollBridgeJob(server, job, since: since, onSeq: onSeq);
  }

  Stream<ChatChunk> _pollBridgeJob(
    ServerConfig server,
    String job, {
    required int since,
    void Function(int next)? onSeq,
  }) async* {
    var next = since;
    DateTime? retryingSince;
    var delay = bridgeRetryMinDelay;
    try {
      while (!_cancelled) {
        http.Response response;
        try {
          response = await _clientFor(server)
              .get(
                server.bridgeUri('chat/$job?since=$next&wait=20'),
                headers: _bridgeHeaders(server),
              )
              .timeout(const Duration(seconds: 40));
        } catch (_) {
          if (_cancelled) return;
          final started = retryingSince ??= DateTime.now();
          if (!_bridgeRetryAllowed(started)) rethrow;
          if (!await _bridgePause(delay)) return;
          delay = _nextBridgeDelay(delay);
          continue;
        }

        if (_isTransientBridgeStatus(response.statusCode)) {
          final started = retryingSince ??= DateTime.now();
          if (!_bridgeRetryAllowed(started)) {
            throw ApiException(
              _bridgeError(response, _decodeBridge(_bodyText(response))),
            );
          }
          // Keep `next` unchanged: after the outage the job continues from
          // the last event the app has actually shown.
          if (!await _bridgePause(delay)) return;
          delay = _nextBridgeDelay(delay);
          continue;
        }

        retryingSince = null;
        delay = bridgeRetryMinDelay;
        final decoded = _decodeBridge(_bodyText(response));
        if (response.statusCode == 404) {
          throw ApiException('Задание на сервере не найдено или истекло');
        }
        if (response.statusCode != 200 || decoded['ok'] == false) {
          throw ApiException(_bridgeError(response, decoded));
        }

        final events = decoded['events'];
        if (events is List) {
          for (final item in events) {
            if (item is! Map) continue;
            final content = item['content']?.toString() ?? '';
            final reasoning = item['reasoning']?.toString() ?? '';
            final seq = (item['seq'] as num?)?.toInt();
            if (content.isNotEmpty || reasoning.isNotEmpty) {
              yield ChatChunk(content, reasoning);
            }
            // The consumer has already appended this event, so it is safe to
            // persist the new position even if the process dies right after.
            if (seq != null && seq > next) next = seq;
            onSeq?.call(next);
          }
        }

        final value = (decoded['next'] as num?)?.toInt();
        if (value != null && value > next) next = value;
        onSeq?.call(next);

        final error = decoded['error'];
        if (error is String && error.trim().isNotEmpty) {
          throw ApiException(bridgeAuthHint(bridgeErrorMessage(error.trim())));
        }

        final usage = decoded['usage'];
        final elapsed = (decoded['elapsed_ms'] as num?)?.toInt();
        final isDone = decoded['done'] == true;
        if (usage is Map || (isDone && elapsed != null)) {
          yield ChatChunk(
            '',
            '',
            usage: usage is Map ? ChatUsage.fromJson(usage) : null,
            elapsedMs: elapsed,
          );
        }
        if (isDone) break;
      }
    } finally {
      _activeJob = null;
      _activeJobServer = null;
    }
  }

  /// A proxy in front of the bridge reports a temporary outage this way.
  static bool _isTransientBridgeStatus(int status) =>
      status == 502 || status == 503 || status == 504;

  bool _bridgeRetryAllowed(DateTime since) =>
      DateTime.now().difference(since) < bridgeRetryWindow;

  Duration _nextBridgeDelay(Duration current) {
    final next = current * 2;
    return next > bridgeRetryMaxDelay ? bridgeRetryMaxDelay : next;
  }

  /// Sleeps in small steps so Stop closes the stream without waiting for the
  /// whole backoff delay.
  Future<bool> _bridgePause(Duration delay) async {
    final end = DateTime.now().add(delay);
    while (!_cancelled) {
      final left = end.difference(DateTime.now());
      if (left <= Duration.zero) return true;
      await Future<void>.delayed(
        left < const Duration(milliseconds: 200)
            ? left
            : const Duration(milliseconds: 200),
      );
    }
    return false;
  }

  Future<void> _cancelBridgeJob(ServerConfig server, String job) async {
    _ensureBridgeSafe(server);
    await _clientFor(server)
        .post(
          server.bridgeUri('chat/$job/cancel'),
          headers: _bridgeHeaders(server),
          body: '{}',
        )
        .timeout(const Duration(seconds: 10));
  }

  /// Splits an SSE body into lines and applies the idle timeout to raw bytes.
  ///
  /// The timer must reset on any network activity, not only on a complete
  /// line: LM Studio delivers a huge tool call as one `data:` line, so a
  /// line-based timeout can fire while the line is still arriving.
  Stream<String> _sseLines(http.StreamedResponse response, String message) {
    Stream<List<int>> body = response.stream;
    if (StreamProbe.instance.recording) {
      body = body.map((chunk) {
        StreamProbe.instance.bytes(chunk.length);
        return chunk;
      });
    }
    final bytes = body.timeout(
      idleTimeout,
      onTimeout: (sink) {
        sink.addError(ApiException(message));
        sink.close();
      },
    );
    return bytes.transform(utf8.decoder).transform(const LineSplitter());
  }

  Stream<ChatChunk> streamChat({
    required ServerConfig server,
    required String model,
    required List<Map<String, dynamic>> messages,
    required double temperature,
    required double topP,
    int topK = 0,
    double repeatPenalty = 1.0,
    required int maxTokens,
    ResponseFormat? format,
    int? ttlSeconds,
  }) async* {
    _ensureBaseSafe(server);
    switch (server.protocol) {
      case ServerProtocol.openAiChat:
        yield* _streamOpenAiChat(
          server: server,
          model: model,
          messages: messages,
          temperature: temperature,
          topP: topP,
          maxTokens: maxTokens,
          format: format,
        );
        return;
      case ServerProtocol.openAiResponses:
        yield* _streamOpenAiResponses(
          server: server,
          model: model,
          messages: messages,
          temperature: temperature,
          topP: topP,
          maxTokens: maxTokens,
          format: format,
        );
        return;
      case ServerProtocol.anthropic:
        yield* _streamAnthropic(
          server: server,
          model: model,
          messages: messages,
          temperature: temperature,
          topP: topP,
          topK: topK,
          maxTokens: maxTokens,
        );
        return;
      case ServerProtocol.lmStudio:
      case ServerProtocol.colibri:
      case ServerProtocol.auto:
        break;
    }
    Future<http.StreamedResponse> send({
      required bool withUsage,
      required bool withFormat,
    }) {
      final request = http.Request('POST', server.chatUri);
      _headers(server).forEach((key, value) => request.headers[key] = value);
      request.headers['Accept'] = 'text/event-stream';
      request.body = jsonEncode(
        _chatRequestBody(
          model: model,
          messages: messages,
          temperature: temperature,
          topP: topP,
          topK: topK,
          repeatPenalty: repeatPenalty,
          maxTokens: maxTokens,
          format: withFormat ? format : null,
          ttlSeconds: ttlSeconds,
          includeUsage: withUsage,
          protocol: server.effectiveProtocol,
        ),
      );
      return _clientFor(server).send(request).timeout(responseTimeout);
    }

    var withUsage = true;
    var withFormat = format != null;
    String? notice;
    late http.StreamedResponse response;
    while (true) {
      response = await send(withUsage: withUsage, withFormat: withFormat);
      if (response.statusCode != 400 && response.statusCode != 422) break;
      final body = await response.stream.bytesToString();
      if (withFormat && body.contains('response_format')) {
        // colibri's qwen36 engine (and some others) reject response_format
        // grammars. The answer matters more than the exact shape: retry
        // without it and tell the user.
        withFormat = false;
        notice =
            'Сервер не поддерживает выбранный формат ответа; '
            'ответ получен без него.';
        continue;
      }
      if (withUsage && _mentionsStreamOptions(body)) {
        // Older LM Studio builds reject stream_options. Retry without it: the
        // answer is more important than exact token statistics.
        withUsage = false;
        continue;
      }
      // The request was rejected for another reason (bad max_tokens, unknown
      // model, …): retrying without a field would only hide it.
      throw ApiException(_httpError(response.statusCode, body));
    }
    if (response.statusCode != 200) {
      final body = await response.stream.bytesToString();
      throw ApiException(_httpError(response.statusCode, body));
    }
    if (notice != null) yield ChatChunk('', '', notice: notice);

    final lines = _sseLines(
      response,
      'Сервер не присылал данных, пока готовил ответ. '
      'Большой запрос или вызов инструмента мог не уложиться в таймаут. '
      'Проверьте LM Studio и подключение к сети.',
    );
    await for (final line in lines) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;
      final payload = trimmed.substring(5).trim();
      if (payload.isEmpty) continue;
      if (payload == '[DONE]') break;

      final json = decodeEventPayload(payload);
      if (json == null) continue;
      for (final chunk in openAiCompletionsChunksFromEvent(json)) {
        yield chunk;
      }
    }
  }

  Stream<ChatChunk> _streamOpenAiChat({
    required ServerConfig server,
    required String model,
    required List<Map<String, dynamic>> messages,
    required double temperature,
    required double topP,
    required int maxTokens,
    ResponseFormat? format,
  }) async* {
    final body = buildOpenAiChatBody(
      model: model,
      messages: messages,
      temperature: temperature,
      topP: topP,
      maxTokens: maxTokens,
      format: format,
    );
    final sent = await _sendOpenAi(server, body, format: format);
    if (sent.dropped.isNotEmpty) {
      yield ChatChunk(
        '',
        '',
        notice: L10n.tf('Провайдер не принял параметры: {fields}', {
          'fields': sent.dropped.join(', '),
        }),
      );
    }
    yield* _parseOpenAiCompletions(sent.response, server);
  }

  Stream<ChatChunk> _streamOpenAiResponses({
    required ServerConfig server,
    required String model,
    required List<Map<String, dynamic>> messages,
    required double temperature,
    required double topP,
    required int maxTokens,
    ResponseFormat? format,
  }) async* {
    final body = buildOpenAiResponsesBody(
      model: model,
      messages: messages,
      temperature: temperature,
      topP: topP,
      maxTokens: maxTokens,
      format: format,
    );
    final sent = await _sendOpenAi(server, body);
    if (sent.dropped.isNotEmpty) {
      yield ChatChunk(
        '',
        '',
        notice: L10n.tf('Провайдер не принял параметры: {fields}', {
          'fields': sent.dropped.join(', '),
        }),
      );
    }
    final response = sent.response;
    if (response.statusCode != 200) {
      final error = await response.stream.bytesToString();
      throw ApiException(
        _httpError(response.statusCode, error, protocol: server.protocol),
        statusCode: response.statusCode,
      );
    }
    final lines = _sseLines(
      response,
      L10n.t(
        'Провайдер не присылал данных, пока готовил ответ. '
        'Проверьте подключение и лимиты аккаунта.',
      ),
    );
    await for (final line in lines) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;
      final payload = trimmed.substring(5).trim();
      if (payload.isEmpty || payload == '[DONE]') continue;
      final json = decodeEventPayload(payload);
      if (json == null) continue;
      for (final chunk in responsesChunksFromEvent(json)) {
        yield chunk;
      }
    }
  }

  Stream<ChatChunk> _streamAnthropic({
    required ServerConfig server,
    required String model,
    required List<Map<String, dynamic>> messages,
    required double temperature,
    required double topP,
    required int topK,
    required int maxTokens,
  }) async* {
    final request = http.Request('POST', server.chatUri);
    _headers(server).forEach((key, value) => request.headers[key] = value);
    request.headers['Accept'] = 'text/event-stream';
    request.body = jsonEncode(
      buildAnthropicBody(
        model: model,
        messages: messages,
        temperature: temperature,
        topP: topP,
        topK: topK,
        maxTokens: maxTokens,
      ),
    );
    final response = await _clientFor(server)
        .send(request)
        .timeout(responseTimeout);
    if (response.statusCode != 200) {
      final error = await response.stream.bytesToString();
      throw ApiException(
        _httpError(response.statusCode, error, protocol: server.protocol),
        statusCode: response.statusCode,
      );
    }

    var promptTokens = 0;
    final lines = _sseLines(
      response,
      L10n.t(
        'Anthropic не присылал данных, пока готовил ответ. '
        'Проверьте подключение и лимиты аккаунта.',
      ),
    );
    await for (final line in lines) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;
      final payload = trimmed.substring(5).trim();
      if (payload.isEmpty || payload == '[DONE]') continue;
      final json = decodeEventPayload(payload);
      if (json == null) continue;
      final event = anthropicEventFromJson(json, promptTokens: promptTokens);
      promptTokens = event.promptTokens ?? promptTokens;
      for (final chunk in event.chunks) {
        yield chunk;
      }
      if (event.done) return;
    }
  }

  Future<_OpenAiSendResult> _sendOpenAi(
    ServerConfig server,
    Map<String, dynamic> body, {
    ResponseFormat? format,
  }) async {
    Object? lastBody;
    final dropped = <String>[];
    for (var attempt = 0; attempt < 7; attempt++) {
      final request = http.Request('POST', server.chatUri);
      _headers(server).forEach((key, value) => request.headers[key] = value);
      request.headers['Accept'] = 'text/event-stream';
      request.body = jsonEncode(body);
      final response = await _clientFor(server)
          .send(request)
          .timeout(responseTimeout);
      if (response.statusCode != 400 && response.statusCode != 422) {
        return _OpenAiSendResult(response, dropped);
      }
      final text = await response.stream.bytesToString();
      lastBody = text;
      var retried = false;
      if (body.containsKey('stream_options') &&
          _mentions(text, 'stream_options')) {
        body.remove('stream_options');
        retried = true;
      } else if (body.containsKey('max_tokens') &&
          _mentions(text, 'max_completion_tokens')) {
        body['max_completion_tokens'] = body.remove('max_tokens');
        retried = true;
      } else if (body.containsKey('temperature') &&
          _mentions(text, 'temperature')) {
        body.remove('temperature');
        dropped.add('temperature');
        retried = true;
      } else if (body.containsKey('top_p') && _mentions(text, 'top_p')) {
        body.remove('top_p');
        dropped.add('top_p');
        retried = true;
      } else if (body.containsKey('max_output_tokens') &&
          _mentions(text, 'max_output_tokens')) {
        body.remove('max_output_tokens');
        dropped.add('max_output_tokens');
        retried = true;
      } else if (body.containsKey('response_format') &&
          _mentions(text, 'response_format')) {
        final current = body['response_format'];
        if (format?.mode == ResponseFormatMode.json &&
            current is Map &&
            current['type'] == 'json_schema') {
          body['response_format'] = const {'type': 'json_object'};
        } else {
          body.remove('response_format');
          dropped.add('response_format');
        }
        retried = true;
      } else if (body.containsKey('text') &&
          (_mentions(text, 'text.format') ||
              _mentions(text, 'response_format'))) {
        body.remove('text');
        dropped.add('text.format');
        retried = true;
      }
      if (!retried) {
        throw ApiException(
          _httpError(response.statusCode, text, protocol: server.protocol),
          statusCode: response.statusCode,
        );
      }
    }
    throw ApiException(
      _httpError(400, lastBody?.toString() ?? '', protocol: server.protocol),
      statusCode: 400,
    );
  }

  Stream<ChatChunk> _parseOpenAiCompletions(
    http.StreamedResponse response,
    ServerConfig server,
  ) async* {
    if (response.statusCode != 200) {
      final body = await response.stream.bytesToString();
      throw ApiException(
        _httpError(response.statusCode, body, protocol: server.protocol),
        statusCode: response.statusCode,
      );
    }
    final lines = _sseLines(
      response,
      L10n.t(
        'Провайдер не присылал данных, пока готовил ответ. '
        'Проверьте подключение и лимиты аккаунта.',
      ),
    );
    await for (final line in lines) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;
      final payload = trimmed.substring(5).trim();
      if (payload.isEmpty) continue;
      if (payload == '[DONE]') break;
      final json = decodeEventPayload(payload);
      if (json == null) continue;
      for (final chunk in openAiCompletionsChunksFromEvent(json)) {
        yield chunk;
      }
    }
  }

  /// Streams a chat through LM Studio's native `/api/v1/chat` endpoint, which
  /// is the only one accepting `integrations` and therefore the only one where
  /// the model can call plugin/MCP tools.
  ///
  /// LM Studio executes the tools itself and reports them as `tool_call`
  /// events, so the app only has to forward the final text.
  Stream<ChatChunk> streamChatWithMcp({
    required ServerConfig server,
    required String model,
    required List<Map<String, dynamic>> messages,
    required String integrationId,
    required double temperature,
    required double topP,
    int topK = 0,
    double repeatPenalty = 1.0,
    required int maxTokens,
    int? contextLength,
  }) async* {
    _ensureBaseSafe(server);
    final body = jsonEncode(
      buildMcpChatBody(
        model: model,
        messages: messages,
        integrationId: integrationId,
        temperature: temperature,
        topP: topP,
        topK: topK,
        repeatPenalty: repeatPenalty,
        maxTokens: maxTokens,
        contextLength: contextLength,
      ),
    );
    final request = http.Request('POST', server.apiV1('chat'));
    _headers(server).forEach((key, value) => request.headers[key] = value);
    request.headers['Accept'] = 'text/event-stream';
    request.body = body;
    StreamProbe.instance.begin(
      stream: 'mcp',
      model: model,
      integrationId: integrationId,
      messages: messages.length,
      requestBytes: utf8.encode(body).length,
      idleTimeout: idleTimeout,
    );

    var completed = false;
    try {
      final response = await _clientFor(server)
          .send(request)
          .timeout(responseTimeout);
      if (response.statusCode != 200) {
        final error = await response.stream.bytesToString();
        throw ApiException(_httpError(response.statusCode, error));
      }

      final lines = _sseLines(
        response,
        'Сервер не присылал событий, пока готовил ответ. '
        'Большой запрос или вызов инструмента мог не уложиться в таймаут. '
        'Проверьте LM Studio и подключение к сети.',
      );

      await for (final line in lines) {
        final trimmed = line.trim();
        if (!trimmed.startsWith('data:')) continue;
        final payload = trimmed.substring(5).trim();
        if (payload.isEmpty) continue;

        final Map<String, dynamic> json;
        try {
          json = jsonDecode(payload) as Map<String, dynamic>;
        } catch (_) {
          continue;
        }

        StreamProbe.instance.event(json, payloadBytes: payload.length);
        final chunk = mcpChunkFromEvent(json);
        if (chunk != null) yield chunk;
        if (json['type'] == 'chat.end') break;
      }
      completed = true;
    } catch (error) {
      StreamProbe.instance.finish(
        errorType: error.runtimeType.toString(),
        messageLength: error.toString().length,
      );
      rethrow;
    } finally {
      StreamProbe.instance.finish(errorType: completed ? null : 'cancelled');
    }
  }
}

/// One place for the OpenAI-compatible request body. Direct LM Studio and the
/// bridge differ only in `stream_options` and the optional job id.
Map<String, dynamic> _chatRequestBody({
  required String model,
  required List<Map<String, dynamic>> messages,
  required double temperature,
  required double topP,
  int topK = 0,
  double repeatPenalty = 1.0,
  required int maxTokens,
  ResponseFormat? format,
  int? ttlSeconds,
  bool includeUsage = true,
  String? job,
  ServerProtocol protocol = ServerProtocol.lmStudio,
}) => {
  'model': model,
  'messages': messages,
  'temperature': temperature,
  'top_p': topP,
  if (protocol != ServerProtocol.colibri && topK > 0) 'top_k': topK,
  if (protocol != ServerProtocol.colibri && repeatPenalty > 1.0)
    'repeat_penalty': repeatPenalty,
  if (maxTokens > 0) 'max_tokens': maxTokens,
  if (protocol == ServerProtocol.lmStudio &&
      ttlSeconds != null &&
      ttlSeconds > 0)
    'ttl': ttlSeconds,
  'stream': true,
  if (includeUsage) 'stream_options': {'include_usage': true},
  ...?format?.requestFields(protocol: protocol),
  'job': ?job,
};

/// Body for LM Studio's native `/api/v1/chat`.
///
/// The native endpoint takes a single `input` plus an optional `system_prompt`
/// instead of a `messages` array, so the app's history is folded into a plain
/// transcript. The last user turn becomes the actual input: it keeps tool
/// calls and replies readable by the model.
Map<String, dynamic> buildMcpChatBody({
  required String model,
  required List<Map<String, dynamic>> messages,
  required String integrationId,
  required double temperature,
  required double topP,
  int topK = 0,
  double repeatPenalty = 1.0,
  required int maxTokens,
  int? contextLength,
}) {
  final system = <String>[];
  final turns = <MapEntry<String, String>>[];
  for (final message in messages) {
    final role = message['role']?.toString() ?? 'user';
    final content = message['content']?.toString().trim() ?? '';
    if (content.isEmpty) continue;
    if (role == 'system') {
      system.add(content);
    } else if (role == 'assistant') {
      turns.add(MapEntry('Ассистент', content));
    } else {
      turns.add(MapEntry('Пользователь', content));
    }
  }

  var input = '';
  if (turns.isNotEmpty && turns.last.key == 'Пользователь') {
    input = turns.removeLast().value;
  }
  final transcript = turns
      .map((turn) => '${turn.key}: ${turn.value}')
      .join('\n');
  final systemPrompt = [
    ...system,
    if (transcript.isNotEmpty) 'История диалога:\n$transcript',
  ].join('\n\n');

  return {
    'model': model,
    'input': input.isEmpty ? 'Продолжи диалог.' : input,
    if (systemPrompt.isNotEmpty) 'system_prompt': systemPrompt,
    'integrations': [
      {'type': 'plugin', 'id': integrationId},
    ],
    'stream': true,
    // Do not keep server-side copies of the conversation.
    'store': false,
    'temperature': temperature,
    'top_p': topP,
    if (topK > 0) 'top_k': topK,
    if (repeatPenalty > 1.0) 'repeat_penalty': repeatPenalty,
    if (maxTokens > 0) 'max_output_tokens': maxTokens,
    if (contextLength != null && contextLength > 0)
      'context_length': contextLength,
  };
}

/// Upper bound for tool arguments/output kept in the chat file. Directory
/// listings and command output can be large; the full text is still visible in
/// the LM Studio log.
const int _maxToolText = 20000;

String _clampToolText(String text) => text.length <= _maxToolText
    ? text
    : '${text.substring(0, _maxToolText)}\n…';

/// Formats `tool_call.arguments` from `/api/v1/chat` for storage and display.
/// LM Studio sends a JSON object; older builds may send a raw string.
String formatToolArguments(Object? value) {
  if (value == null) return '';
  if (value is String) return _clampToolText(value.trim());
  try {
    return _clampToolText(const JsonEncoder.withIndent('  ').convert(value));
  } catch (_) {
    return _clampToolText(value.toString());
  }
}

/// Converts one SSE payload of `/api/v1/chat` into a [ChatChunk].
///
/// Returns null for events that carry nothing to display. Server-side errors
/// are raised so the caller can surface them like any other API failure.
ChatChunk? mcpChunkFromEvent(Map<String, dynamic> json) {
  switch (json['type']) {
    case 'message.delta':
      return ChatChunk(json['content']?.toString() ?? '', '');
    case 'reasoning.delta':
      return ChatChunk('', json['content']?.toString() ?? '');
    case 'tool_call.start':
      // LM Studio 0.4.28 leaves the name out here; `tool_call.name` follows.
      return ChatChunk(
        '',
        '',
        toolCall: ToolCallEvent(
          kind: ToolCallEventKind.start,
          name: json['tool']?.toString() ?? '',
        ),
      );
    case 'tool_call.name':
      return ChatChunk(
        '',
        '',
        toolCall: ToolCallEvent(
          kind: ToolCallEventKind.name,
          name: json['tool_name']?.toString() ?? json['tool']?.toString() ?? '',
        ),
      );
    case 'tool_call.arguments':
      return ChatChunk(
        '',
        '',
        toolCall: ToolCallEvent(
          kind: ToolCallEventKind.arguments,
          name: json['tool']?.toString() ?? json['tool_name']?.toString() ?? '',
          arguments: formatToolArguments(json['arguments']),
        ),
      );
    case 'tool_call.success':
      return ChatChunk(
        '',
        '',
        toolCall: ToolCallEvent(
          kind: ToolCallEventKind.success,
          name: json['tool']?.toString() ?? json['tool_name']?.toString() ?? '',
          arguments: formatToolArguments(json['arguments']),
          output: _clampToolText(json['output']?.toString() ?? ''),
        ),
      );
    case 'tool_call.failure':
      final metadata = json['metadata'];
      final info = metadata is Map ? metadata : const {};
      final name =
          info['tool_name']?.toString() ??
          json['tool_name']?.toString() ??
          json['tool']?.toString() ??
          'tool';
      final reason =
          json['reason']?.toString() ??
          info['reason']?.toString() ??
          'Инструмент не выполнен';
      return ChatChunk(
        '',
        '',
        toolCall: ToolCallEvent(
          kind: ToolCallEventKind.failure,
          name: name,
          arguments: formatToolArguments(
            info['arguments'] ?? json['arguments'],
          ),
          error: _clampToolText(reason),
        ),
      );
    case 'error':
      final error = json['error'];
      throw ApiException(
        error is Map
            ? (error['message']?.toString() ?? 'Ошибка сервера')
            : (error?.toString() ?? 'Ошибка сервера'),
      );
    case 'chat.end':
      final result = json['result'];
      final stats = result is Map ? result['stats'] : null;
      if (stats is! Map) return null;
      final prompt = (stats['input_tokens'] as num?)?.toInt();
      final completion = (stats['total_output_tokens'] as num?)?.toInt();
      if (prompt == null && completion == null) return null;
      return ChatChunk(
        '',
        '',
        usage: ChatUsage(
          promptTokens: prompt,
          completionTokens: completion,
          totalTokens: (prompt ?? 0) + (completion ?? 0),
        ),
      );
    default:
      return null;
  }
}

bool _mentionsStreamOptions(String body) {
  final text = body.toLowerCase();
  return text.contains('stream_options') || text.contains('stream options');
}

bool _mentions(String body, String field) =>
    body.toLowerCase().contains(field.toLowerCase());

String _httpError(int code, String body, {ServerProtocol? protocol}) {
  var detail = body.trim();
  try {
    final json = jsonDecode(body);
    if (json is Map) {
      final error = json['error'];
      if (error is Map && error['message'] is String) {
        detail = error['message'] as String;
      } else if (error is String) {
        detail = error;
      } else if (json['message'] is String) {
        detail = json['message'] as String;
      }
    }
  } catch (_) {
    // Body is not JSON, keep the raw text.
  }
  if (detail.length > 300) detail = '${detail.substring(0, 300)}…';
  final external = protocol != null && protocol.isExternal;
  switch (code) {
    case 426:
      return L10n.t(
        'Сервер принимает только E2E-запросы. Обновите агент на машине с '
        'LM Studio и привяжите сервер заново: без шифрования доступ закрыт.',
      );
    case 401:
      if (protocol == ServerProtocol.anthropic) {
        return L10n.t(
          'Неверный или отсутствующий API-ключ Anthropic (401). '
          'Проверьте ключ в настройках сервера.',
        );
      }
      if (external) {
        return L10n.t(
          'Неверный или отсутствующий API-ключ (401). '
          'Проверьте ключ в настройках сервера.',
        );
      }
      return L10n.t(
        'Неверный или отсутствующий API-токен LM Studio (401). '
        'Укажите токен в настройках сервера.',
      );
    case 403:
      if (!external && detail.toLowerCase().contains('plugin')) {
        return L10n.t(
          'LM Studio запретила плагины (403). Включите в Server Settings '
          '«Allow calling servers from mcp.json», разрешение плагинов у '
          'API-токена, добавьте lm-computer в mcp.json и перезапустите '
          'LM Studio. Нативного плагина в Integrations для API недостаточно.',
        );
      }
      return L10n.t('Доступ запрещён (403)');
    case 404:
      if (external) {
        return L10n.t(
          'Метод не найден (404). Проверьте адрес API и выбранный протокол.',
        );
      }
      return L10n.t('Метод не найден (404). Возможно, LM Studio старше 0.4.0.');
    default:
      return L10n.tf('Ошибка {code}{detail}', {
        'code': code,
        'detail': detail.isEmpty ? '' : ': $detail',
      });
  }
}

const String _anthropicVersion = '2023-06-01';

/// Turns raw `lms` output into one readable message. Older bridges returned the
/// whole spinner history, so this also drops progress frames and keeps the
/// engine error line.
String bridgeErrorMessage(String message) {
  final clean = sanitizeCliOutput(message);
  final lower = clean.toLowerCase();
  if (lower.contains('exited before becoming healthy') ||
      lower.contains('sigabrt')) {
    String? errorLine;
    for (final line in clean.split('\n')) {
      if (line.toLowerCase().contains('error')) errorLine = line;
    }
    final detail = errorLine == null ? '' : '\n\n$errorLine';
    return L10n.t(
          'LM Studio не смогла загрузить модель: движок llama-server упал. '
          'Если ответ уже генерируется, это предупреждение можно игнорировать. '
          'Иначе уменьшите контекст, смените квант или перезапустите LM Studio.',
        ) +
        detail;
  }
  if (clean.length > 500) return '${clean.substring(0, 500)}…';
  return clean.isEmpty ? message : clean;
}

/// Adds an actionable hint when LM Studio rejects a bridge request because the
/// bridge process runs without the LM Studio API token.
///
/// The bridge calls `/v1/chat/completions` on behalf of the app, so enabling
/// authentication in LM Studio breaks bridge chat until the token is passed to
/// the bridge as `LMS_API_KEY`.
String bridgeAuthHint(String message) {
  final lower = message.toLowerCase();
  final authProblem =
      lower.contains('api token') || lower.contains('authorization');
  if (!authProblem) return message;
  return '$message\n\n'
      'Мостик обращается к LM Studio без токена. Отключите «Чат через мост» '
      'в настройках сервера или задайте LMS_API_KEY в сервисе lms-gpu-bridge.';
}

/// Builds a ready-to-run `lms load` command for manual GPU offload.
String gpuCommand(String model, double ratio) {
  final value = ratio <= 0
      ? 'off'
      : ratio >= 1
      ? 'max'
      : ratio.toStringAsFixed(2);
  final quoted = "'${model.replaceAll("'", "'\\''")}'";
  return 'lms load $quoted --gpu $value';
}

String friendlyNetworkError(Object error) {
  // Prefer the exception type: string matching breaks as soon as the platform
  // or the http package changes its wording.
  if (error is SocketException) {
    final text = error.toString().toLowerCase();
    if (text.contains('failed host lookup') || text.contains('nodename')) {
      return 'Не удалось найти сервер. Проверьте адрес.';
    }
    return 'Не удалось подключиться. Проверьте адрес сервера, сеть и '
        'брандмауэр. Для LM Studio также включите «Serve on Local Network».';
  }
  if (error is HandshakeException) {
    return 'Не удалось установить защищённое соединение (TLS). '
        'Проверьте сертификат сервера.';
  }
  if (error is TimeoutException) {
    return 'Сервер не ответил вовремя. Возможно, модель ещё загружается '
        'или провайдер отвечает медленно.';
  }
  if (error is HttpException) {
    return 'Соединение прервано: ${error.message}';
  }

  final text = error.toString().toLowerCase();
  if (text.contains('failed host lookup') || text.contains('nodename')) {
    return 'Не удалось найти сервер. Проверьте адрес.';
  }
  if (text.contains('connection refused') ||
      text.contains('connection failed') ||
      text.contains('socketexception')) {
    return 'Не удалось подключиться. Проверьте адрес сервера, сеть и '
        'брандмауэр. Для LM Studio также включите «Serve on Local Network».';
  }
  if (text.contains('timed out') || text.contains('timeout')) {
    return 'Сервер не ответил вовремя. Возможно, модель ещё загружается '
        'или провайдер отвечает медленно.';
  }
  if (text.contains('connection closed') || text.contains('aborted')) {
    return 'Соединение прервано.';
  }
  return error.toString();
}
