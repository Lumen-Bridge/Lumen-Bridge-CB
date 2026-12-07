import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/server_share.dart';

void main() {
  test('old profiles without protocol remain LM Studio', () {
    final server = ServerConfig.fromJson({
      'id': 'old',
      'name': 'Old',
      'baseUrl': 'http://192.168.1.50:1234',
    });

    expect(server.protocol, ServerProtocol.lmStudio);
    expect(server.isExternal, isFalse);
    expect(server.supportsModelManagement, isTrue);
    expect(
      server.chatUri.toString(),
      'http://192.168.1.50:1234/v1/chat/completions',
    );
  });

  test('external protocol and default model survive a JSON round trip', () {
    final server = ServerConfig(
      id: 'anthropic',
      name: 'Claude',
      baseUrl: 'https://api.anthropic.com/v1',
      protocol: ServerProtocol.anthropic,
      defaultModel: 'claude-sonnet-4-20250514',
      apiKey: 'secret',
    );

    final json = server.toJson(includeSecrets: true);
    expect(json['protocol'], 'anthropic');
    expect(json['defaultModel'], 'claude-sonnet-4-20250514');

    final restored = ServerConfig.fromJson(json);
    expect(restored.protocol, ServerProtocol.anthropic);
    expect(restored.defaultModel, 'claude-sonnet-4-20250514');
    expect(
      restored.chatUri.toString(),
      'https://api.anthropic.com/v1/messages',
    );
  });

  test('external protocols ignore stale relay fields', () {
    final server = ServerConfig(
      id: 'openai',
      name: 'OpenAI',
      baseUrl: 'https://api.openai.com',
      protocol: ServerProtocol.openAiResponses,
      relayUrl: 'https://relay.example.com',
      relayDevice: 'home-pc',
      relayToken: 'token',
      connectionMode: ServerConnectionMode.mixed,
    );

    expect(server.usesRelay, isFalse);
    expect(server.relayConfigured, isFalse);
    expect(server.normalizedBase, 'https://api.openai.com');
    expect(server.chatUri.toString(), 'https://api.openai.com/v1/responses');
    expect(server.supportsModelManagement, isFalse);
    expect(server.supportsMcp, isFalse);
  });

  test('structured output support depends on the protocol', () {
    final jsonSchema = const ResponseFormat(
      mode: ResponseFormatMode.jsonSchema,
      schema: '{"type":"object"}',
    );
    final grammar = const ResponseFormat(mode: ResponseFormatMode.grammar);

    final lmStudio = ServerConfig(
      id: 'lm',
      name: 'LM',
      baseUrl: 'http://localhost:1234',
    );
    final openAi = ServerConfig(
      id: 'oa',
      name: 'OA',
      baseUrl: 'https://api.openai.com',
      protocol: ServerProtocol.openAiChat,
    );
    final anthropic = ServerConfig(
      id: 'an',
      name: 'AN',
      baseUrl: 'https://api.anthropic.com',
      protocol: ServerProtocol.anthropic,
    );

    expect(lmStudio.responseFormatError(jsonSchema), isNull);
    expect(lmStudio.responseFormatError(grammar), isNull);
    expect(openAi.responseFormatError(jsonSchema), isNull);
    expect(openAi.responseFormatError(grammar), isNotNull);
    expect(anthropic.responseFormatError(jsonSchema), isNotNull);
  });

  test('share codes keep protocol but never the API key', () {
    final server = ServerConfig(
      id: 'openrouter',
      name: 'OpenRouter',
      baseUrl: 'https://openrouter.ai/api',
      protocol: ServerProtocol.openAiChat,
      defaultModel: 'openai/gpt-4.1-mini',
      apiKey: 'secret',
    );

    final code = ServerShareCodec.encodeServer(
      server,
      ServerShareMode.withoutRelay,
    );
    final bundle = ServerShareCodec.decode(code);

    expect(bundle.servers, hasLength(1));
    expect(bundle.servers.first.protocol, ServerProtocol.openAiChat);
    expect(bundle.servers.first.defaultModel, 'openai/gpt-4.1-mini');
    expect(bundle.servers.first.apiKey, isEmpty);
  });

  test('address validation rejects malformed and non-HTTP URLs', () {
    ServerConfig config(String value) =>
        ServerConfig(id: 'id', name: 'name', baseUrl: value);

    expect(config('').addressError, 'Укажите адрес сервера');
    expect(config('http://').addressError, 'Некорректный адрес сервера');
    expect(
      config('ftp://example.com').addressError,
      'Адрес должен начинаться с http:// или https://',
    );
    expect(config('https://api.openai.com').addressError, isNull);
    expect(config('192.168.1.50:1234').addressError, isNull);
  });

  test('clone keeps protocol and default model', () {
    final server = ServerConfig(
      id: 'id',
      name: 'Name',
      baseUrl: 'https://api.openai.com',
      protocol: ServerProtocol.openAiChat,
      defaultModel: 'gpt-4.1-mini',
    );
    final copy = server.clone();
    expect(copy.protocol, server.protocol);
    expect(copy.defaultModel, server.defaultModel);
  });
}
