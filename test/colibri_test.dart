import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/api.dart';
import 'package:lm_chat/colibri.dart';
import 'package:lm_chat/models.dart';

void main() {
  late HttpServer server;
  late ServerConfig config;
  late String mode;
  late List<String> paths;
  late bool rejectFormat;
  String? chatBody;

  setUp(() async {
    mode = 'colibri';
    paths = [];
    rejectFormat = false;
    chatBody = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    config = ServerConfig(
      id: 'colibri',
      name: 'colibri',
      baseUrl: 'http://127.0.0.1:${server.port}',
      protocol: ServerProtocol.colibri,
    );

    server.listen((request) async {
      final path = request.uri.path;
      paths.add(path);
      Future<void> json(Object value, [int status = 200]) async {
        request.response.statusCode = status;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(value));
        await request.response.close();
      }

      if (path == '/health') {
        if (mode == 'colibri') {
          return json({
            'status': 'ok',
            'arch': 'glm',
            'context_tokens': 65536,
            'kv_slots': 4,
            'engine_restarts': 0,
            'capabilities': ['chat', 'systemone'],
            'input_modalities': ['text'],
            'scheduler': {'active': 0, 'queued': 0},
          });
        }
        return json({'error': 'not found'}, 404);
      }
      if (path == '/api/v1/models') {
        if (mode == 'lmstudio') {
          return json({
            'models': [
              {
                'key': 'lm-model',
                'display_name': 'LM model',
                'type': 'llm',
                'max_context_length': 8192,
                'loaded_instances': [],
              },
            ],
          });
        }
        return json({'error': 'not found'}, 404);
      }
      if (path == '/v1/models') {
        if (mode == 'colibri') {
          return json({
            'object': 'list',
            'data': [
              {
                'id': 'glm-5.2',
                'object': 'model',
                'owned_by': 'colibri',
                'context_length': 65536,
                'max_model_len': 65536,
                'capabilities': ['chat', 'systemone'],
                'input_modalities': ['text', 'image'],
              },
            ],
          });
        }
        if (mode == 'openai') {
          return json({
            'object': 'list',
            'data': [
              {'id': 'generic-model', 'object': 'model'},
            ],
          });
        }
        return json({'error': 'not found'}, 404);
      }
      if (path == '/v1/chat/completions' && request.method == 'POST') {
        chatBody = await utf8.decodeStream(request);
        if (rejectFormat && chatBody!.contains('response_format')) {
          return json({
            'error': {
              'message':
                  '`response_format` grammars are not supported by the '
                  'qwen36 engine yet.',
              'param': 'response_format',
              'code': 'unsupported_parameter',
            },
          }, 400);
        }
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        request.response.bufferOutput = false;
        request.response.write(
          'data: {"choices":[{"index":0,"delta":{"reasoning_content":"думаю"}}]}\n\n',
        );
        request.response.write(
          'data: {"choices":[{"index":0,"delta":{"content":"Привет"}}]}\n\n',
        );
        request.response.write(
          'data: {"choices":[],"usage":{"prompt_tokens":5,'
          '"completion_tokens":2,"total_tokens":7}}\n\n',
        );
        request.response.write('data: [DONE]\n\n');
        await request.response.close();
        return;
      }
      if (path == '/experts') {
        return json({
          'rows': 2,
          'cols': 3,
          'map':
              '00'
              '40'
              '80'
              '01'
              '41'
              '81',
          'hits': '20',
          'seq': 4,
          'live_seq': 4,
          'steps': ['00010002'],
        });
      }
      if (path == '/profile') {
        return json({
          'seq': 1,
          'turns': [
            {'prompt_tokens': 10, 'completion_tokens': 4, 'tok_s': 12.5},
          ],
        });
      }
      if (path == '/power') {
        return json({'watts': 210.5});
      }
      return json({'error': 'not found'}, 404);
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  test('auto-detects colibri, LM Studio and generic OpenAI', () async {
    final client = LmClient();
    addTearDown(client.close);

    mode = 'colibri';
    expect(await client.detectProtocol(config), ServerProtocol.colibri);

    mode = 'lmstudio';
    expect(await client.detectProtocol(config), ServerProtocol.lmStudio);

    mode = 'openai';
    expect(await client.detectProtocol(config), ServerProtocol.openAiChat);
  });

  test(
    'colibri models are read from /v1/models with context and vision',
    () async {
      final client = LmClient();
      addTearDown(client.close);
      final models = await client.fetchModelsInfo(config);

      expect(models, hasLength(1));
      final model = models.single;
      expect(model.key, 'glm-5.2');
      expect(model.maxContextLength, 65536);
      expect(model.vision, isTrue);
      expect(model.isLoaded, isTrue);
      expect(model.capabilities, contains('chat'));
      expect(paths, isNot(contains('/api/v1/models')));
    },
  );

  test('colibri chat omits llama sampling fields and maps GBNF', () async {
    final client = LmClient();
    addTearDown(client.close);
    final chunks = await client
        .streamChat(
          server: config,
          model: 'glm-5.2',
          messages: [
            {'role': 'user', 'content': 'привет'},
          ],
          temperature: 0.7,
          topP: 0.9,
          topK: 40,
          repeatPenalty: 1.2,
          maxTokens: 128,
          ttlSeconds: 900,
          format: const ResponseFormat(
            mode: ResponseFormatMode.grammar,
            grammar: 'root ::= "ok"',
          ),
        )
        .toList();

    final body = jsonDecode(chatBody!) as Map<String, dynamic>;
    expect(body.containsKey('top_k'), isFalse);
    expect(body.containsKey('repeat_penalty'), isFalse);
    expect(body.containsKey('ttl'), isFalse);
    expect(body['response_format'], {
      'type': 'gbnf',
      'grammar': 'root ::= "ok"',
    });
    expect(chunks.map((chunk) => chunk.content).join(), 'Привет');
    expect(chunks.map((chunk) => chunk.reasoning).join(), 'думаю');
    expect(
      chunks.singleWhere((chunk) => chunk.usage != null).usage!.totalTokens,
      7,
    );
  });

  test('a rejected response_format is retried without it', () async {
    rejectFormat = true;
    final client = LmClient();
    addTearDown(client.close);
    final chunks = await client
        .streamChat(
          server: config,
          model: 'glm-5.2',
          messages: [
            {'role': 'user', 'content': 'привет'},
          ],
          temperature: 0.7,
          topP: 0.9,
          maxTokens: 128,
          format: const ResponseFormat(
            mode: ResponseFormatMode.jsonSchema,
            schema: '{"type":"object"}',
          ),
        )
        .toList();

    final body = jsonDecode(chatBody!) as Map<String, dynamic>;
    expect(body.containsKey('response_format'), isFalse);
    expect(chunks.map((chunk) => chunk.content).join(), 'Привет');
    expect(
      chunks.map((chunk) => chunk.notice).whereType<String>().join(),
      contains('формат'),
    );
  });

  test('ServerConfig persists the protocol and migrates old profiles', () {
    final json = config.toJson();
    expect(json['protocol'], 'colibri');
    expect(ServerConfig.fromJson(json).protocol, ServerProtocol.colibri);

    final old = ServerConfig.fromJson({
      'id': 'old',
      'name': 'Old',
      'baseUrl': 'http://127.0.0.1:1234',
    });
    // Profiles written by upstream without a protocol stay LM Studio.
    expect(old.protocol, ServerProtocol.lmStudio);
    expect(old.effectiveProtocol, ServerProtocol.lmStudio);

    // Profiles written by the old fork store `backend` instead.
    final legacy = ServerConfig.fromJson({
      'id': 'legacy',
      'name': 'Legacy',
      'baseUrl': 'http://127.0.0.1:1234',
      'backend': 'auto',
    });
    expect(legacy.protocol, ServerProtocol.auto);
    legacy.resolvedProtocol = ServerProtocol.colibri;
    expect(legacy.effectiveProtocol, ServerProtocol.colibri);

    final local = ServerConfig(
      id: 'local',
      name: 'colibri',
      baseUrl: 'http://127.0.0.1:9000',
      protocol: ServerProtocol.colibri,
      colibriCommand: '/opt/colibri/c/coli',
      colibriModelsDir: '/models',
      colibriModel: '/models/qwen',
      colibriHost: '0.0.0.0',
      colibriPort: 9000,
      colibriExtraArgs: '--kv-slots 4',
    );
    final restored = ServerConfig.fromJson(local.toJson());
    expect(restored.colibriCommand, '/opt/colibri/c/coli');
    expect(restored.colibriModelsDir, '/models');
    expect(restored.colibriModel, '/models/qwen');
    expect(restored.colibriHost, '0.0.0.0');
    expect(restored.colibriPort, 9000);
    expect(restored.colibriExtraArgs, '--kv-slots 4');
  });

  test('colibri telemetry parses health, experts and profile', () async {
    final client = LmClient();
    addTearDown(client.close);

    final health = await client.fetchColibriHealth(config);
    expect(health.ok, isTrue);
    expect(health.arch, 'glm');
    expect(health.contextTokens, 65536);
    expect(health.inputModalities, contains('text'));

    final experts = await client.fetchColibriExperts(config);
    expect(experts.rows, 2);
    expect(experts.cols, 3);
    expect(experts.tierAt(0, 1), 1);
    expect(experts.heatAt(0, 2), 0);
    // hits = 0x20: bit 5 is set, i.e. the sixth expert (row 1, col 2).
    expect(experts.hitAt(1, 2), isTrue);
    expect(experts.hitAt(0, 2), isFalse);
    expect(experts.steps, hasLength(1));

    final profile = await client.fetchColibriProfile(config);
    expect(profile.turns, hasLength(1));
    expect(profile.turns.single.tokensPerSecond, 12.5);

    final power = await client.fetchColibriPower(config);
    expect(power.available, isTrue);
    expect(power.watts, 210.5);
  });

  test('a restarting engine is still a colibri health answer', () {
    final health = ColibriHealth.fromJson({
      'status': 'restarting',
      'engine_restarts': 2,
    });
    expect(health.ok, isFalse);
    expect(health.status, 'restarting');
    expect(health.engineRestarts, 2);
  });

  test('LmModelInfo reads colibri fields directly', () {
    final info = LmModelInfo.fromJson({
      'id': 'glm-5.2',
      'context_length': 32768,
      'capabilities': ['chat'],
      'input_modalities': ['text', 'image'],
      'owned_by': 'colibri',
    }, served: true);
    expect(info.maxContextLength, 32768);
    expect(info.vision, isTrue);
    expect(info.isLoaded, isTrue);
    expect(info.capabilities, ['chat']);
    expect(info.ownedBy, 'colibri');
  });
}
