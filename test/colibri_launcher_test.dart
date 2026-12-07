import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/colibri_launcher.dart';
import 'package:lm_chat/models.dart';

void main() {
  test('splitCommand keeps quoted arguments together', () {
    expect(
      ColibriLauncher.splitCommand(
        r'''/opt/coli serve --model "/tmp/my model"''',
      ),
      ['/opt/coli', 'serve', '--model', '/tmp/my model'],
    );
    expect(ColibriLauncher.splitCommand('  a   b  '), ['a', 'b']);
  });

  test('serveArgs builds the coli serve command', () {
    final args = ColibriLauncher.serveArgs(
      modelPath: '/models/qwen',
      host: '0.0.0.0',
      port: 8010,
      apiKey: 'secret',
      extraArgs: '--kv-slots 4',
    );
    expect(args, [
      'serve',
      '--model',
      '/models/qwen',
      '--host',
      '0.0.0.0',
      '--port',
      '8010',
      '--api-key',
      'secret',
      '--allowed-host',
      '*',
      '--kv-slots',
      '4',
    ]);
  });

  test('an explicit --allowed-host is not duplicated', () {
    final args = ColibriLauncher.serveArgs(
      modelPath: '/models/qwen',
      host: '0.0.0.0',
      port: 8000,
      apiKey: 'secret',
      extraArgs: '--allowed-host 192.168.1.136',
    );
    expect(args.where((arg) => arg == '--allowed-host'), hasLength(1));
    expect(args, contains('192.168.1.136'));
    expect(args, isNot(contains('*')));
  });

  test('local model scan finds model directories and GGUF files', () async {
    final root = await Directory.systemTemp.createTemp('colibri-models-');
    addTearDown(() => root.delete(recursive: true));
    final model = Directory('${root.path}/Qwen3.6')..createSync();
    File('${model.path}/config.json').writeAsStringSync('{}');
    Directory('${root.path}/not-a-model').createSync();
    File('${root.path}/small.gguf').writeAsStringSync('GGUF');
    final nested = Directory('${root.path}/gguf/Nested')
      ..createSync(recursive: true);
    File('${nested.path}/nested.gguf').writeAsStringSync('GGUF');

    final models = await ColibriLauncher().listModels(root.path);
    expect(models.map((model) => model.name), [
      'nested.gguf',
      'Qwen3.6',
      'small.gguf',
    ]);
    expect(models.first.gguf, isTrue);
    expect(models[1].gguf, isFalse);
    expect(models.last.gguf, isTrue);
  });

  test('a leading ~ in the models directory is expanded', () {
    final server = ServerConfig(
      id: 's',
      name: 'colibri',
      baseUrl: 'http://127.0.0.1:8000',
      colibriModelsDir: '~/colibri-models',
    );
    final directory = server.effectiveColibriModelsDir;
    expect(directory, isNot(contains('~')));
    expect(directory, endsWith('colibri-models'));
  });

  test('binding to 0.0.0.0 is reached through loopback', () {
    final server = ServerConfig(
      id: 's',
      name: 'colibri',
      baseUrl: 'http://127.0.0.1:8000',
      colibriHost: '0.0.0.0',
      colibriPort: 8000,
    );
    expect(server.colibriClientHost, '127.0.0.1');
    expect(server.colibriBaseUrl, 'http://127.0.0.1:8000');
  });

  test('launcher is available on this desktop platform', () {
    expect(ColibriLauncher.supportsLocalLaunch, isTrue);
  });

  test('refuses local launch for a remote base URL', () async {
    final server = ServerConfig(
      id: 's',
      name: 'colibri',
      baseUrl: 'http://192.168.1.50:8000',
    );
    final result = await ColibriLauncher().start(
      server: server,
      model: const ColibriLocalModel(name: 'm', path: '/tmp/m'),
    );
    expect(result.ok, isFalse);
    expect(result.error, contains('127.0.0.1'));
  });

  test('refuses a network bind without an API key', () async {
    final server = ServerConfig(
      id: 's',
      name: 'colibri',
      baseUrl: 'http://127.0.0.1:8000',
      colibriHost: '0.0.0.0',
    );
    final result = await ColibriLauncher().start(
      server: server,
      model: const ColibriLocalModel(name: 'm', path: '/tmp/m'),
    );
    expect(result.ok, isFalse);
    expect(result.error, contains('API'));
  });
}
