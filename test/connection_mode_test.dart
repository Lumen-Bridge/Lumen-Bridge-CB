import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/server_share.dart';

ServerConfig _server({
  String baseUrl = 'http://192.168.1.50:1234',
  String relayUrl = 'https://relay.example.com',
  String relayDevice = 'home-pc',
  String relayToken = 'relay-token',
  ServerConnectionMode mode = ServerConnectionMode.mixed,
}) => ServerConfig(
  id: 'server',
  name: 'PC',
  baseUrl: baseUrl,
  relayUrl: relayUrl,
  relayDevice: relayDevice,
  relayToken: relayToken,
  relayE2e: true,
  relayPublicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
  connectionMode: mode,
);

void main() {
  test('relay profiles always use E2E after migration', () {
    final server = ServerConfig.fromJson({
      'id': 'c',
      'name': 'C',
      'relayUrl': 'https://relay.example.com',
      'relayDevice': 'home-pc',
      'relayE2e': false,
      'relayPublicKey': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
    });

    expect(server.relayE2e, isTrue);
    expect(server.hasRelayE2e, isTrue);
  });

  test('old profiles without a mode become mixed when relay is present', () {
    final withRelay = ServerConfig.fromJson({
      'id': 'a',
      'name': 'A',
      'baseUrl': 'http://192.168.1.50:1234',
      'relayUrl': 'https://relay.example.com',
      'relayDevice': 'home-pc',
    });
    final withoutRelay = ServerConfig.fromJson({
      'id': 'b',
      'name': 'B',
      'baseUrl': 'http://192.168.1.50:1234',
    });

    expect(withRelay.connectionMode, ServerConnectionMode.mixed);
    expect(withoutRelay.connectionMode, ServerConnectionMode.local);
  });

  test('local mode never uses the relay or leaks its token', () {
    final server = _server(mode: ServerConnectionMode.local);

    expect(server.usesRelay, isFalse);
    expect(server.normalizedBase, 'http://192.168.1.50:1234');
    expect(server.relayHeaders, isEmpty);
    expect(server.hasRelayE2e, isFalse);
    expect(server.effectivePluginUrl, 'http://192.168.1.50:1236');
  });

  test('relay mode uses the relay for all services', () {
    final server = _server(mode: ServerConnectionMode.relay);

    expect(server.usesRelay, isTrue);
    expect(server.normalizedBase, 'https://relay.example.com/d/home-pc');
    expect(server.normalizedBridge, 'https://relay.example.com/d/home-pc');
    expect(server.effectivePluginUrl, 'https://relay.example.com/d/home-pc');
    expect(server.relayHeaders, {'X-Relay-Token': 'relay-token'});
    expect(server.hasRelayE2e, isTrue);
  });

  test('mixed mode starts on relay and switches to LAN after probing', () {
    final server = _server();
    expect(server.usesRelay, isTrue);

    server.relayActive = false;
    expect(server.usesRelay, isFalse);
    expect(server.normalizedBase, 'http://192.168.1.50:1234');
    expect(server.relayHeaders, isEmpty);

    server.relayActive = true;
    expect(server.usesRelay, isTrue);
    expect(server.normalizedBase, 'https://relay.example.com/d/home-pc');
  });

  test('a mixed server without relay behaves as local', () {
    final server = _server(relayUrl: '', relayDevice: '', relayToken: '');
    server.relayActive = true;

    expect(server.usesRelay, isFalse);
    expect(server.normalizedBase, 'http://192.168.1.50:1234');
  });

  test('the mode survives JSON and share-code roundtrips', () {
    for (final mode in ServerConnectionMode.values) {
      final server = _server(mode: mode);
      final restored = ServerConfig.fromJson(
        jsonDecode(jsonEncode(server.toJson())) as Map<String, dynamic>,
      );
      expect(restored.connectionMode, mode);
    }

    final relay = _server(mode: ServerConnectionMode.relay);
    final bundle = ServerShareCodec.decode(
      ServerShareCodec.encodeServer(relay, ServerShareMode.withRelay),
    );
    expect(bundle.servers.single.connectionMode, ServerConnectionMode.relay);

    final local = _server(mode: ServerConnectionMode.mixed);
    final lanBundle = ServerShareCodec.decode(
      ServerShareCodec.encodeServer(local, ServerShareMode.withoutRelay),
    );
    expect(lanBundle.servers.single.connectionMode, ServerConnectionMode.local);
    expect(lanBundle.servers.single.relayUrl, isEmpty);
  });

  test('relay security is ignored in local mode but checked in relay mode', () {
    final local = _server(
      relayUrl: 'http://public.example.com',
      mode: ServerConnectionMode.local,
    );
    expect(local.baseSecurityError, isNull);

    final relay = _server(
      relayUrl: 'http://public.example.com',
      mode: ServerConnectionMode.relay,
    );
    expect(relay.baseSecurityError, contains('HTTPS'));
  });
}
