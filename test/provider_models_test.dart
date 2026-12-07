import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/api.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';

class _MissingModelsClient extends LmClient {
  @override
  Future<List<LmModelInfo>> fetchModelsInfo(ServerConfig server) async {
    throw ApiException('not found', statusCode: 404);
  }
}

void main() {
  test('external 404 uses defaultModel and reports a warning', () async {
    final state = AppState(client: _MissingModelsClient());
    addTearDown(state.dispose);
    final server = ServerConfig(
      id: 'openai',
      name: 'OpenAI',
      baseUrl: 'https://api.openai.com',
      protocol: ServerProtocol.openAiChat,
      defaultModel: 'gpt-4.1-mini',
    );

    final result = await state.refreshModels(server);

    expect(result.error, isNull);
    expect(result.models, hasLength(1));
    expect(result.models.single.key, 'gpt-4.1-mini');
    expect(result.warning, contains('gpt-4.1-mini'));
  });

  test('external 404 without a default model asks for a manual ID', () async {
    final state = AppState(client: _MissingModelsClient());
    addTearDown(state.dispose);
    final server = ServerConfig(
      id: 'openai',
      name: 'OpenAI',
      baseUrl: 'https://api.openai.com',
      protocol: ServerProtocol.openAiChat,
    );

    final result = await state.refreshModels(server);

    expect(result.error, contains('Укажите ID модели вручную'));
    expect(result.models, isEmpty);
  });
}
