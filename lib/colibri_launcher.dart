import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

/// A model found on the local machine: either a colibri model directory (with
/// `config.json`) or a single GGUF file.
class ColibriLocalModel {
  const ColibriLocalModel({
    required this.name,
    required this.path,
    this.gguf = false,
  });

  final String name;
  final String path;
  final bool gguf;

  String get displayName => gguf ? '$name (GGUF)' : name;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ColibriLocalModel && other.path == path;

  @override
  int get hashCode => path.hashCode;
}

class ColibriLaunchResult {
  const ColibriLaunchResult({
    required this.ok,
    this.error,
    this.ready = false,
    this.baseUrl,
    this.logs = const [],
  });

  final bool ok;
  final String? error;

  /// The server answered `/v1/models` before the startup timeout.
  final bool ready;
  final String? baseUrl;
  final List<String> logs;
}

class _RunningColibri {
  _RunningColibri({required this.process});

  final Process process;
}

/// Starts and stops a local `coli serve` process for the desktop app.
///
/// Chat traffic still goes through colibri's OpenAI-compatible HTTP API; this
/// service only owns the model process. On Android/iOS it is intentionally
/// unavailable: the server runs on a computer.
class ColibriLauncher {
  static const int maxLogLines = 240;

  final Map<String, _RunningColibri> _running = {};
  final Map<String, List<String>> _logs = {};

  bool isRunning(String serverId) => _running[serverId]?.process != null;

  Process? processFor(String serverId) => _running[serverId]?.process;

  List<String> logsFor(String serverId) =>
      List.unmodifiable(_logs[serverId] ?? const []);

  static bool get supportsLocalLaunch =>
      Platform.isLinux || Platform.isWindows || Platform.isMacOS;

  /// Finds model directories and `.gguf` files in [directory].
  Future<List<ColibriLocalModel>> listModels(String directory) async {
    final value = directory.trim();
    if (value.isEmpty) return const [];
    final root = Directory(value);
    if (!await root.exists()) return const [];
    final models = <ColibriLocalModel>[];
    try {
      await _scanModels(root, 0, models);
    } catch (_) {
      // An unreadable folder is reported by the caller as an empty list.
    }
    models.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return models;
  }

  /// colibri's setup keeps model directories at the top level and GGUF models
  /// under `gguf/<name>/`. A depth limit avoids walking a whole models disk.
  Future<void> _scanModels(
    Directory directory,
    int depth,
    List<ColibriLocalModel> out,
  ) async {
    if (depth > 3) return;
    await for (final entity in directory.list(followLinks: false)) {
      final name = _basename(entity.path);
      if (name.startsWith('.')) continue;
      if (entity is Directory) {
        final config = File(
          '${entity.path}${Platform.pathSeparator}config.json',
        );
        if (await config.exists()) {
          out.add(ColibriLocalModel(name: name, path: entity.path));
          continue;
        }
        await _scanModels(entity, depth + 1, out);
      } else if (entity is File &&
          entity.path.toLowerCase().endsWith('.gguf')) {
        out.add(ColibriLocalModel(name: name, path: entity.path, gguf: true));
      }
    }
  }

  static List<String> serveArgs({
    required String modelPath,
    required String host,
    required int port,
    String apiKey = '',
    String extraArgs = '',
  }) {
    final bind = host.trim().isEmpty ? '127.0.0.1' : host.trim();
    final extra = splitCommand(extraArgs);
    final nonLoopback =
        bind != '127.0.0.1' && bind != 'localhost' && bind != '::1';
    // colibri's DNS-rebinding guard rejects a LAN IP Host header unless it is
    // listed. The launcher requires an API key for a non-loopback bind, so
    // accepting any Host here does not expose an unauthenticated service.
    final addAllowedHost = nonLoopback && !extra.contains('--allowed-host');
    return [
      'serve',
      '--model',
      modelPath,
      '--host',
      bind,
      '--port',
      '$port',
      if (apiKey.trim().isNotEmpty) ...['--api-key', apiKey.trim()],
      if (addAllowedHost) ...['--allowed-host', '*'],
      ...extra,
    ];
  }

  /// Splits a command line into tokens, honouring single and double quotes.
  /// It is deliberately small: the launcher is local and the command is typed
  /// by the user, not received from the network.
  static List<String> splitCommand(String input) {
    final result = <String>[];
    final buffer = StringBuffer();
    String? quote;
    for (var index = 0; index < input.length; index++) {
      final char = input[index];
      if (quote != null) {
        if (char == quote) {
          quote = null;
        } else {
          buffer.write(char);
        }
      } else if (char == '"' || char == "'") {
        quote = char;
      } else if (char.trim().isEmpty) {
        if (buffer.isNotEmpty) {
          result.add(buffer.toString());
          buffer.clear();
        }
      } else {
        buffer.write(char);
      }
    }
    if (buffer.isNotEmpty) result.add(buffer.toString());
    return result;
  }

  Future<ColibriLaunchResult> start({
    required ServerConfig server,
    required ColibriLocalModel model,
    void Function()? onChanged,
  }) async {
    if (!supportsLocalLaunch) {
      return const ColibriLaunchResult(
        ok: false,
        error:
            'Локальный запуск доступен только на компьютере '
            '(Linux, Windows или macOS).',
      );
    }
    if (isRunning(server.id)) {
      return const ColibriLaunchResult(
        ok: false,
        error: 'Сервер colibri уже запущен из этого приложения.',
      );
    }
    // Local launch owns a process on this machine; a remote base URL would be
    // overwritten with 127.0.0.1 and the user would lose the remote profile.
    if (!server.hasLoopbackBase) {
      return const ColibriLaunchResult(
        ok: false,
        error:
            'Локальный запуск доступен только для адреса 127.0.0.1. '
            'Для удалённого colibri запустите `coli serve` на том '
            'компьютере.',
      );
    }
    final host = server.colibriHost.trim().isEmpty
        ? '127.0.0.1'
        : server.colibriHost.trim();
    final loopback =
        host == '127.0.0.1' || host == 'localhost' || host == '::1';
    if (!loopback && server.apiKey.trim().isEmpty) {
      return const ColibriLaunchResult(
        ok: false,
        error:
            'Для запуска на 0.0.0.0 или сетевом адресе нужен API-токен: '
            'colibri не даёт открыть сервер без авторизации.',
      );
    }
    final command = server.colibriCommand.trim().isEmpty
        ? 'coli'
        : server.colibriCommand.trim();
    final args = serveArgs(
      modelPath: model.path,
      host: server.colibriHost,
      port: server.colibriPort,
      apiKey: server.apiKey,
      extraArgs: server.colibriExtraArgs,
    );
    final logs = _logs.putIfAbsent(server.id, () => <String>[]);
    logs.clear();
    final commandLine = [...splitCommand(command), ...args];
    _append(logs, '> ${_printableCommand(commandLine)}', onChanged);
    try {
      final process = await _startProcess(commandLine);
      final running = _RunningColibri(process: process);
      _running[server.id] = running;
      process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) => _append(logs, line, onChanged));
      process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) => _append(logs, line, onChanged));
      unawaited(
        process.exitCode.then((code) {
          _append(logs, '[процесс завершился: $code]', onChanged);
          if (identical(_running[server.id], running)) {
            _running.remove(server.id);
          }
          onChanged?.call();
        }),
      );
      onChanged?.call();
      final ready = await _waitReady(server, onChanged: onChanged);
      if (!isRunning(server.id)) {
        return ColibriLaunchResult(
          ok: false,
          error:
              'coli serve завершился, не дождавшись готовности. '
              'Смотрите лог запуска.',
          logs: logs,
        );
      }
      return ColibriLaunchResult(
        ok: true,
        ready: ready,
        baseUrl: server.colibriBaseUrl,
        logs: logs,
      );
    } catch (error) {
      _append(logs, 'Ошибка запуска: $error', onChanged);
      return ColibriLaunchResult(ok: false, error: '$error', logs: logs);
    }
  }

  Future<void> stop(ServerConfig server, {void Function()? onChanged}) async {
    final logs = _logs.putIfAbsent(server.id, () => <String>[]);
    final running = _running.remove(server.id);
    if (running != null) {
      _append(logs, 'Останавливаю colibri…', onChanged);
      if (Platform.isWindows) {
        running.process.kill();
      } else {
        running.process.kill(ProcessSignal.sigterm);
      }
      try {
        await running.process.exitCode.timeout(const Duration(seconds: 10));
      } on TimeoutException {
        _append(
          logs,
          'Не завершился по SIGTERM, завершаю принудительно.',
          onChanged,
        );
        if (Platform.isWindows) {
          running.process.kill();
        } else {
          running.process.kill(ProcessSignal.sigkill);
        }
      }
      onChanged?.call();
      return;
    }
    // The process may have been started outside this app; ask the CLI to stop
    // the server on the configured port.
    final command = server.colibriCommand.trim().isEmpty
        ? 'coli'
        : server.colibriCommand.trim();
    final commandLine = [
      ...splitCommand(command),
      'stop',
      '--port',
      '${server.colibriPort}',
    ];
    _append(logs, '> ${_printableCommand(commandLine)}', onChanged);
    try {
      final process = await _startProcess(commandLine);
      process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) => _append(logs, line, onChanged));
      process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) => _append(logs, line, onChanged));
      await process.exitCode.timeout(const Duration(seconds: 15));
    } catch (error) {
      _append(logs, 'Не удалось остановить: $error', onChanged);
    }
    onChanged?.call();
  }

  Future<Process> _startProcess(List<String> commandLine) {
    final executable = commandLine.first;
    final args = commandLine.skip(1).toList();
    if (Platform.isWindows) {
      final lower = executable.toLowerCase();
      if (lower == 'coli' || lower.endsWith('.cmd') || lower.endsWith('.bat')) {
        return Process.start(executable, args, runInShell: true);
      }
      return Process.start(executable, args);
    }
    // Direct execution keeps the PID we later stop; `python3 /path/coli`,
    // `coli` and an absolute script path all arrive here as executable + args.
    return Process.start(executable, args);
  }

  Future<bool> _waitReady(
    ServerConfig server, {
    void Function()? onChanged,
  }) async {
    final deadline = DateTime.now().add(const Duration(minutes: 5));
    while (DateTime.now().isBefore(deadline)) {
      if (!isRunning(server.id)) return false;
      if (await _probe(server)) return true;
      onChanged?.call();
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    return false;
  }

  Future<bool> _probe(ServerConfig server) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final request = await client.getUrl(
        Uri.parse('${server.colibriBaseUrl}/v1/models'),
      );
      if (server.apiKey.trim().isNotEmpty) {
        request.headers.set('Authorization', 'Bearer ${server.apiKey.trim()}');
      }
      final response = await request.close().timeout(
        const Duration(seconds: 3),
      );
      await response.drain<void>();
      return response.statusCode < 500;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  void _append(List<String> logs, String line, void Function()? onChanged) {
    logs.add(line);
    while (logs.length > maxLogLines) {
      logs.removeAt(0);
    }
    onChanged?.call();
  }

  static String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final index = normalized.lastIndexOf('/');
    return index == -1 ? normalized : normalized.substring(index + 1);
  }

  static String _printableCommand(List<String> commandLine) {
    final out = <String>[];
    for (var index = 0; index < commandLine.length; index++) {
      if (index > 0 && commandLine[index - 1] == '--api-key') {
        out.add("'***'");
      } else {
        out.add(_quote(commandLine[index]));
      }
    }
    return out.join(' ');
  }

  static String _quote(String value) => "'${value.replaceAll("'", "'\\''")}'";
}
