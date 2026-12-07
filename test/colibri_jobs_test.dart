import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/generation_controller.dart';
import 'package:lm_chat/models.dart';

void main() {
  test('a colibri server uses its base URL for resumable chat jobs', () {
    final server = ServerConfig(
      id: 'server',
      name: 'PC',
      baseUrl: 'http://192.168.1.5:8000',
      protocol: ServerProtocol.colibri,
    );

    expect(server.supportsBridge, isTrue);
    expect(server.hasBridge, isTrue);
    expect(server.normalizedBridge, 'http://192.168.1.5:8000');
  });

  test('the generation controller streams colibri /chat jobs', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    var started = 0;
    var polled = 0;
    String? job;

    http.listen((request) async {
      final path = request.uri.path;
      if (path == '/health') {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"ok":true,"api":2,"features":["chat"],"models":1}',
        );
        await request.response.close();
        return;
      }
      if (path == '/chat' && request.method == 'POST') {
        started++;
        final body = await utf8.decoder.bind(request).join();
        final payload = jsonDecode(body) as Map<String, dynamic>;
        job = payload['job']?.toString() ?? 'job-1';
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'ok': true, 'job': job}));
        await request.response.close();
        return;
      }
      if (job != null && path == '/chat/$job') {
        polled++;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'ok': true,
            'events': [
              {'seq': 1, 'content': 'привет', 'reasoning': ''},
            ],
            'next': 1,
            'done': true,
            'error': null,
            'usage': {
              'prompt_tokens': 5,
              'completion_tokens': 1,
              'total_tokens': 6,
            },
            'elapsed_ms': 1000,
          }),
        );
        await request.response.close();
        return;
      }
      request.response.statusCode = 404;
      await request.response.close();
    });

    final config = ServerConfig(
      id: 'server',
      name: 'PC',
      baseUrl: 'http://127.0.0.1:${http.port}',
      protocol: ServerProtocol.colibri,
    );
    final chat = ChatSession(
      id: 'chat',
      serverId: config.id,
      model: 'model',
      launch: const LaunchSettings(loadOnDemand: false),
    );
    final message = ChatMessage(id: 'a1', role: 'assistant');
    final controller = GenerationController();
    addTearDown(controller.dispose);

    final chunks = await controller
        .begin(
          server: config,
          chat: chat,
          placeholder: message,
          history: [
            {'role': 'user', 'content': 'hi'},
          ],
          onBridgeUnsupported: (message) => fail(message),
        )
        .toList();

    expect(started, 1);
    expect(polled, 1);
    expect(chunks.map((chunk) => chunk.content).join(), 'привет');
    expect(message.jobId, job);
  });
  test('a temporary relay outage does not lose a colibri job', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    var polls = 0;
    String? job;

    http.listen((request) async {
      final path = request.uri.path;
      if (path == '/health') {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"ok":true,"api":2,"features":["chat"],"models":1}',
        );
        await request.response.close();
        return;
      }
      if (path == '/chat' && request.method == 'POST') {
        final body = await utf8.decoder.bind(request).join();
        final payload = jsonDecode(body) as Map<String, dynamic>;
        job = payload['job']?.toString() ?? 'job-relay';
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'ok': true, 'job': job}));
        await request.response.close();
        return;
      }
      if (job != null && path == '/chat/$job') {
        polls++;
        request.response.headers.contentType = ContentType.json;
        if (polls <= 2) {
          // The relay answers 503 while its agent reconnects.
          request.response.statusCode = 503;
          request.response.write('{"ok":false,"error":"agent offline"}');
          await request.response.close();
          return;
        }
        request.response.write(
          jsonEncode({
            'ok': true,
            'events': [
              {'seq': 1, 'content': 'привет', 'reasoning': ''},
            ],
            'next': 1,
            'done': true,
            'error': null,
          }),
        );
        await request.response.close();
        return;
      }
      request.response.statusCode = 404;
      await request.response.close();
    });

    final config = ServerConfig(
      id: 'server',
      name: 'PC',
      baseUrl: 'http://127.0.0.1:${http.port}',
      protocol: ServerProtocol.colibri,
    );
    final chat = ChatSession(
      id: 'chat',
      serverId: config.id,
      model: 'model',
      launch: const LaunchSettings(loadOnDemand: false),
    );
    final message = ChatMessage(id: 'a1', role: 'assistant');
    final controller = GenerationController();
    addTearDown(controller.dispose);

    final chunks = await controller
        .begin(
          server: config,
          chat: chat,
          placeholder: message,
          history: [
            {'role': 'user', 'content': 'hi'},
          ],
          onBridgeUnsupported: (message) => fail(message),
        )
        .toList();

    expect(polls, 3);
    expect(chunks.map((chunk) => chunk.content).join(), 'привет');
    expect(message.jobId, job);
  });
}
