import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/secret_store.dart';

void main() {
  late Directory temp;
  late File file;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('lumen-bridge-secrets');
    file = File('${temp.path}${Platform.pathSeparator}secrets.json');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('file store persists server secrets with private permissions', () async {
    final store = FileSecretStore(file);
    expect(await store.isAvailable(), isTrue);
    expect(store.isSecure, isFalse);

    await store.write(
      's1',
      const ServerSecrets(
        apiKey: 'api',
        bridgeToken: 'bridge',
        pluginToken: 'plugin',
        relayToken: 'relay',
      ),
    );
    final restored = await store.read('s1');
    expect(restored.apiKey, 'api');
    expect(restored.bridgeToken, 'bridge');
    expect(restored.pluginToken, 'plugin');
    expect(restored.relayToken, 'relay');

    if (!Platform.isWindows) {
      final mode = await Process.run('stat', ['-c', '%a', file.path]);
      expect(mode.stdout.toString().trim(), '600');
    }

    await store.delete('s1');
    expect((await store.read('s1')).isEmpty, isTrue);
  });

  test('file store keeps raw keys and survives a reload', () async {
    final first = FileSecretStore(file);
    await first.writeSecret('relay.refresh.1', 'token');
    final second = FileSecretStore(file);
    expect(await second.readSecret('relay.refresh.1'), 'token');
    await second.deleteSecret('relay.refresh.1');
    expect(await second.readSecret('relay.refresh.1'), isNull);
  });

  test('platform store falls back to the file without a keyring', () async {
    final store = PlatformSecretStore(fallbackFile: () async => file);
    expect(await store.isAvailable(), isTrue);
    expect(store.isSecure, isFalse);
    await store.writeSecret('relay.refresh.2', 'abc');
    expect(await store.readSecret('relay.refresh.2'), 'abc');
  });
}
