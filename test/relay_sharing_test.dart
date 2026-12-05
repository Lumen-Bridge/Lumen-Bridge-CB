import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/relay_auth.dart';

void main() {
  test('relay device parses owner, shared access and shared clients', () {
    final owner = RelayDevice.fromJson({
      'id': 'home-pc',
      'name': 'Home PC',
      'online': true,
      'access': 'owner',
      'owner': 'alice',
      'shared_with': ['bob'],
      'api_key': 'lm-key',
      'plugin_token': 'plugin-token',
    });
    expect(owner.isOwner, isTrue);
    expect(owner.owner, 'alice');
    expect(owner.sharedWith, ['bob']);
    expect(owner.apiKey, 'lm-key');
    expect(owner.pluginToken, 'plugin-token');

    final shared = RelayDevice.fromJson({
      'id': 'home-pc',
      'name': 'Home PC',
      'online': false,
      'access': 'shared',
      'owner': 'alice',
    });
    expect(shared.isOwner, isFalse);
    expect(shared.owner, 'alice');
  });

  test('server access fields survive a JSON round trip', () {
    final server = ServerConfig(
      id: 's1',
      name: 'Shared PC',
      baseUrl: 'http://192.168.1.10:1234',
      relayAccountId: 'acc',
      relayAccess: 'shared',
      relayOwner: 'alice',
      relayAccessLost: true,
    );
    final restored = ServerConfig.fromJson(server.toJson());
    expect(restored.relayAccess, 'shared');
    expect(restored.relayOwner, 'alice');
    expect(restored.relayAccessLost, isTrue);
  });

  test('legacy profiles keep owner access by default', () {
    final restored = ServerConfig.fromJson({
      'id': 's1',
      'name': 'Manual',
      'baseUrl': 'http://192.168.1.10:1234',
    });
    expect(restored.relayAccess, 'owner');
    expect(restored.relayAccessLost, isFalse);
  });
}
