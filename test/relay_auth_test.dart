import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/relay_auth.dart';

void main() {
  late HttpServer server;
  late RelayAuthClient client;
  var access = 'access-1';
  var refresh = 'refresh-1';

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    client = RelayAuthClient('http://127.0.0.1:${server.port}');
    access = 'access-1';
    refresh = 'refresh-1';
    server.listen((request) async {
      final path = request.uri.path;
      final body = request.method == 'POST'
          ? jsonDecode(await utf8.decodeStream(request)) as Map<String, dynamic>
          : const <String, dynamic>{};
      request.response.headers.contentType = ContentType.json;
      if (path == '/api/auth/login') {
        if (body['password'] != 'correct') {
          request.response.statusCode = 401;
          request.response.write('{"ok":false,"error":"invalid credentials"}');
        } else {
          request.response.write(
            jsonEncode({
              'ok': true,
              'access_token': access,
              'refresh_token': refresh,
              'expires_in': 900,
              'user': {'id': 'u1', 'username': 'alice', 'role': 'user'},
            }),
          );
        }
      } else if (path == '/api/auth/refresh') {
        if (body['refresh_token'] != refresh) {
          request.response.statusCode = 401;
          request.response.write(
            '{"ok":false,"error":"invalid refresh token"}',
          );
        } else {
          access = 'access-2';
          refresh = 'refresh-2';
          request.response.write(
            jsonEncode({
              'ok': true,
              'access_token': access,
              'refresh_token': refresh,
              'expires_in': 900,
              'user': {'id': 'u1', 'username': 'alice', 'role': 'user'},
            }),
          );
        }
      } else if (path == '/api/auth/devices') {
        if (request.headers.value('Authorization') != 'Bearer $access') {
          request.response.statusCode = 401;
          request.response.write('{"ok":false,"error":"unauthorized"}');
        } else {
          request.response.write(
            jsonEncode({
              'ok': true,
              'devices': [
                {
                  'id': 'pc-1',
                  'name': 'Home PC',
                  'online': true,
                  'streams': 2,
                  'local': {
                    'lmstudio': 'http://192.168.1.10:1234',
                    'bridge': 'http://192.168.1.10:1235',
                    'plugin': 'http://192.168.1.10:1236',
                  },
                  'e2e_public_key': 'key',
                  'services': ['lmstudio', 'bridge', 'plugin'],
                  'agent_version': '0.3.0',
                },
              ],
            }),
          );
        }
      } else if (path == '/api/auth/logout') {
        request.response.write('{"ok":true}');
      } else {
        request.response.statusCode = 404;
        request.response.write('{"ok":false}');
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    client.close();
    await server.close(force: true);
  });

  test('login returns tokens and maps bad credentials', () async {
    await expectLater(
      client.login('alice', 'wrong'),
      throwsA(
        isA<RelayAuthException>().having(
          (error) => error.message,
          'message',
          contains('Неверный логин'),
        ),
      ),
    );
    final session = await client.login('alice', 'correct');
    expect(session.accessToken, 'access-1');
    expect(session.refreshToken, 'refresh-1');
    expect(session.user.username, 'alice');
    expect(session.expiresIn, 900);
  });

  test('devices parse local endpoints and online state', () async {
    final session = await client.login('alice', 'correct');
    final devices = await client.devices(session.accessToken);
    expect(devices, hasLength(1));
    expect(devices.single.id, 'pc-1');
    expect(devices.single.name, 'Home PC');
    expect(devices.single.online, isTrue);
    expect(devices.single.streams, 2);
    expect(devices.single.localLMStudio, 'http://192.168.1.10:1234');
    expect(devices.single.e2ePublicKey, 'key');
  });

  test('refresh rotates the refresh token', () async {
    final session = await client.login('alice', 'correct');
    final next = await client.refresh(session.refreshToken);
    expect(next.accessToken, 'access-2');
    expect(next.refreshToken, 'refresh-2');
    await expectLater(
      client.refresh(session.refreshToken),
      throwsA(isA<RelayAuthException>()),
    );
  });

  test('account metadata survives a JSON roundtrip', () {
    const account = RelayAccount(
      id: 'a1',
      url: 'https://lm.example.com/',
      username: 'alice',
      userId: 'u1',
      displayName: 'Alice',
    );
    final restored = RelayAccount.fromJson(account.toJson());
    expect(restored.id, 'a1');
    expect(restored.normalizedUrl, 'https://lm.example.com');
    expect(restored.username, 'alice');
    expect(restored.displayName, 'Alice');
  });
}
