import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/api.dart';
import 'package:lm_chat/models.dart';

void main() {
  late HttpServer server;
  late String baseUrl;
  String? lastBody;
  Map<String, String> lastHeaders = const {};
  String? lastPath;
  bool rejectTemperature = false;

  setUp(() async {
    lastBody = null;
    lastHeaders = const {};
    lastPath = null;
    rejectTemperature = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    baseUrl = 'http://127.0.0.1:${server.port}';

    server.listen((request) async {
      lastPath = request.uri.path;
      final headers = <String, String>{};
      request.headers.forEach((name, values) {
        headers[name] = values.join(',');
      });
      lastHeaders = headers;
      if (request.method == 'POST') {
        lastBody = await utf8.decodeStream(request);
      }
      switch (request.uri.path) {
        case '/v1/models':
          request.response.headers.contentType = ContentType.json;
          if (lastHeaders['x-api-key'] != null) {
            request.response.write(
              jsonEncode({
                'data': [
                  {
                    'id': 'claude-sonnet-4-20250514',
                    'type': 'model',
                    'display_name': 'Claude Sonnet 4',
                  },
                ],
              }),
            );
          } else {
            request.response.write(
              jsonEncode({
                'data': [
                  {'id': 'gpt-4.1-mini', 'object': 'model'},
                  {'id': 'text-embedding-3-small', 'object': 'model'},
                ],
              }),
            );
          }
          await request.response.close();
        case '/v1/chat/completions':
          final body = jsonDecode(lastBody ?? '{}') as Map<String, dynamic>;
          if (rejectTemperature && body.containsKey('temperature')) {
            rejectTemperature = false;
            request.response.statusCode = 400;
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode({
                'error': {'message': "Unsupported value: 'temperature'"},
              }),
            );
            await request.response.close();
            return;
          }
          if (body.containsKey('max_tokens')) {
            request.response.statusCode = 400;
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode({
                'error': {
                  'message':
                      "Unsupported parameter: 'max_tokens'. "
                      "Use 'max_completion_tokens' instead.",
                },
              }),
            );
            await request.response.close();
            return;
          }
          await _sse(request, [
            '{"choices":[{"delta":{"content":"Hi"}}]}',
            '{"choices":[{"delta":{"reasoning_content":"think"}}]}',
            '{"choices":[],"usage":{"prompt_tokens":5,'
                '"completion_tokens":2,"total_tokens":7}}',
            '[DONE]',
          ]);
        case '/v1/responses':
          await _sse(request, [
            '{"type":"response.output_text.delta","delta":"Hello"}',
            '{"type":"response.reasoning_text.delta","delta":"why"}',
            '{"type":"response.completed","response":{"usage":'
                '{"input_tokens":4,"output_tokens":3,"total_tokens":7}}}',
          ]);
        case '/v1/messages':
          await _sse(request, [
            '{"type":"message_start","message":{"usage":'
                '{"input_tokens":10,"output_tokens":0}}}',
            '{"type":"content_block_delta","delta":'
                '{"type":"thinking_delta","thinking":"plan"}}',
            '{"type":"content_block_delta","delta":'
                '{"type":"text_delta","text":"Привет"}}',
            '{"type":"message_delta","usage":{"output_tokens":4}}',
            '{"type":"message_stop"}',
          ]);
        default:
          request.response.statusCode = 404;
          await request.response.close();
      }
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  ServerConfig config(ServerProtocol protocol) => ServerConfig(
    id: 'test',
    name: 'test',
    baseUrl: baseUrl,
    protocol: protocol,
    apiKey: 'test-key',
  );

  test('OpenAI and Anthropic model lists are parsed', () async {
    final client = LmClient();
    addTearDown(client.close);

    final openAi = await client.fetchModelsInfo(
      config(ServerProtocol.openAiChat),
    );
    expect(openAi.map((model) => model.key), contains('gpt-4.1-mini'));

    final anthropic = await client.fetchModelsInfo(
      config(ServerProtocol.anthropic),
    );
    expect(anthropic, hasLength(1));
    expect(anthropic.first.key, 'claude-sonnet-4-20250514');
    expect(anthropic.first.displayName, 'Claude Sonnet 4');
    expect(anthropic.first.isLlm, isTrue);
    expect(lastHeaders['anthropic-version'], '2023-06-01');
    expect(lastHeaders['x-api-key'], 'test-key');
  });

  test('OpenAI chat streams text, reasoning and usage', () async {
    final client = LmClient();
    addTearDown(client.close);

    final chunks = await client
        .streamChat(
          server: config(ServerProtocol.openAiChat),
          model: 'gpt-4.1-mini',
          messages: [
            {'role': 'system', 'content': 'Be brief'},
            {'role': 'user', 'content': 'Hello'},
          ],
          temperature: 0.7,
          topP: 0.9,
          maxTokens: 100,
        )
        .toList();

    expect(chunks.map((chunk) => chunk.content).join(), 'Hi');
    expect(chunks.map((chunk) => chunk.reasoning).join(), 'think');
    expect(
      chunks.where((chunk) => chunk.usage != null).last.usage!.totalTokens,
      7,
    );

    final body = jsonDecode(lastBody!) as Map<String, dynamic>;
    expect(lastPath, '/v1/chat/completions');
    expect(body['messages'], isNotEmpty);
    expect(body['stream'], isTrue);
    expect(body['stream_options'], {'include_usage': true});
    expect(body.containsKey('top_k'), isFalse);
    expect(body.containsKey('repeat_penalty'), isFalse);
    expect(lastHeaders['authorization'], 'Bearer test-key');
  });

  test('OpenAI retries with max_completion_tokens', () async {
    final client = LmClient();
    addTearDown(client.close);

    final chunks = await client
        .streamChat(
          server: config(ServerProtocol.openAiChat),
          model: 'gpt-5',
          messages: [
            {'role': 'user', 'content': 'Hello'},
          ],
          temperature: 1,
          topP: 1,
          maxTokens: 50,
        )
        .toList();

    expect(chunks.map((chunk) => chunk.content).join(), 'Hi');
    final body = jsonDecode(lastBody!) as Map<String, dynamic>;
    expect(body['max_completion_tokens'], 50);
    expect(body.containsKey('max_tokens'), isFalse);
  });

  test('OpenAI reports parameters the provider rejected', () async {
    rejectTemperature = true;
    final client = LmClient();
    addTearDown(client.close);

    final chunks = await client
        .streamChat(
          server: config(ServerProtocol.openAiChat),
          model: 'gpt-5',
          messages: [
            {'role': 'user', 'content': 'Hello'},
          ],
          temperature: 0.7,
          topP: 0.9,
          maxTokens: 0,
        )
        .toList();

    final notice = chunks.map((chunk) => chunk.notice).whereType<String>();
    expect(notice, contains('Провайдер не принял параметры: temperature'));
    final body = jsonDecode(lastBody!) as Map<String, dynamic>;
    expect(body.containsKey('temperature'), isFalse);
    expect(chunks.map((chunk) => chunk.content).join(), 'Hi');
  });

  test('Responses API builds input and parses events', () async {
    final client = LmClient();
    addTearDown(client.close);

    final chunks = await client
        .streamChat(
          server: config(ServerProtocol.openAiResponses),
          model: 'gpt-4.1-mini',
          messages: [
            {'role': 'system', 'content': 'Be brief'},
            {
              'role': 'user',
              'content': [
                {'type': 'text', 'text': 'What is this?'},
                {
                  'type': 'image_url',
                  'image_url': {'url': 'data:image/png;base64,AAAA'},
                },
              ],
            },
          ],
          temperature: 0.5,
          topP: 0.8,
          maxTokens: 120,
          format: const ResponseFormat(
            mode: ResponseFormatMode.jsonSchema,
            schema: '{"type":"object"}',
          ),
        )
        .toList();

    expect(chunks.map((chunk) => chunk.content).join(), 'Hello');
    expect(chunks.map((chunk) => chunk.reasoning).join(), 'why');
    final usage = chunks.where((chunk) => chunk.usage != null).last.usage!;
    expect(usage.promptTokens, 4);
    expect(usage.completionTokens, 3);
    expect(usage.totalTokens, 7);

    final body = jsonDecode(lastBody!) as Map<String, dynamic>;
    expect(lastPath, '/v1/responses');
    expect(body['instructions'], 'Be brief');
    expect(body['store'], isFalse);
    expect(body['max_output_tokens'], 120);
    expect(body['text'], {
      'format': {
        'type': 'json_schema',
        'name': 'response',
        'schema': {'type': 'object'},
        'strict': true,
      },
    });
    final input = body['input'] as List;
    expect(input, hasLength(1));
    final parts = (input.first as Map)['content'] as List;
    expect(parts.first, {'type': 'input_text', 'text': 'What is this?'});
    expect(parts.last['type'], 'input_image');
    expect(parts.last['image_url'], 'data:image/png;base64,AAAA');
  });

  test('Anthropic converts history, images and streams deltas', () async {
    final client = LmClient();
    addTearDown(client.close);

    final chunks = await client
        .streamChat(
          server: config(ServerProtocol.anthropic),
          model: 'claude-sonnet-4-20250514',
          messages: [
            {'role': 'system', 'content': 'Be brief'},
            {'role': 'user', 'content': 'one'},
            {
              'role': 'user',
              'content': [
                {'type': 'text', 'text': 'look'},
                {
                  'type': 'image_url',
                  'image_url': {'url': 'data:image/png;base64,AAAA'},
                },
              ],
            },
            {'role': 'assistant', 'content': 'two'},
          ],
          temperature: 0.7,
          topP: 0.9,
          topK: 40,
          maxTokens: 0,
        )
        .toList();

    expect(chunks.map((chunk) => chunk.content).join(), 'Привет');
    expect(chunks.map((chunk) => chunk.reasoning).join(), 'plan');
    final usage = chunks.where((chunk) => chunk.usage != null).last.usage!;
    expect(usage.promptTokens, 10);
    expect(usage.completionTokens, 4);
    expect(usage.totalTokens, 14);

    final body = jsonDecode(lastBody!) as Map<String, dynamic>;
    expect(lastPath, '/v1/messages');
    expect(lastHeaders['x-api-key'], 'test-key');
    expect(lastHeaders['anthropic-version'], '2023-06-01');
    expect(body['system'], 'Be brief');
    expect(body['max_tokens'], 4096);
    expect(body['top_k'], 40);
    expect(body['temperature'], 0.7);

    final messages = body['messages'] as List;
    expect(messages, hasLength(2));
    expect(messages[0]['role'], 'user');
    final parts = messages[0]['content'] as List;
    expect(parts, hasLength(3));
    expect(parts[0], {'type': 'text', 'text': 'one'});
    expect(parts[1], {'type': 'text', 'text': 'look'});
    expect(parts[2], {
      'type': 'image',
      'source': {'type': 'base64', 'media_type': 'image/png', 'data': 'AAAA'},
    });
    expect(messages[1]['role'], 'assistant');
  });
}

Future<void> _sse(HttpRequest request, List<String> events) async {
  request.response.headers.contentType = ContentType('text', 'event-stream');
  for (final event in events) {
    request.response.add(utf8.encode('data: $event\n\n'));
  }
  await request.response.close();
}
