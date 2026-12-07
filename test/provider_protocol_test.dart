import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/l10n.dart';
import 'package:lm_chat/providers/anthropic_protocol.dart';
import 'package:lm_chat/providers/openai_protocol.dart';

void main() {
  tearDown(() => L10n.setLanguage('ru'));

  test('Anthropic message_start does not claim exact completion tokens', () {
    final event = anthropicEventFromJson({
      'type': 'message_start',
      'message': {
        'usage': {'input_tokens': 12, 'output_tokens': 0},
      },
    }, promptTokens: 0);

    expect(event.promptTokens, 12);
    expect(event.chunks, hasLength(1));
    expect(event.chunks.first.usage!.promptTokens, 12);
    expect(event.chunks.first.usage!.completionTokens, isNull);
    expect(event.chunks.first.usage!.totalTokens, isNull);
  });

  test('Anthropic max_tokens produces a truncation notice', () {
    final event = anthropicEventFromJson({
      'type': 'message_delta',
      'usage': {'output_tokens': 7},
      'delta': {'stop_reason': 'max_tokens'},
    }, promptTokens: 10);

    expect(event.chunks.any((chunk) => chunk.notice != null), isTrue);
    expect(event.chunks.last.notice, 'Ответ обрезан по лимиту токенов');
  });

  test('OpenAI length finish reason produces a notice', () {
    final chunks = openAiCompletionsChunksFromEvent({
      'choices': [
        {
          'delta': {'content': 'part'},
          'finish_reason': 'length',
        },
      ],
    });

    expect(chunks.first.content, 'part');
    expect(chunks.last.notice, 'Ответ обрезан по лимиту токенов');
  });

  test('Responses incomplete produces a truncation notice', () {
    final chunks = responsesChunksFromEvent({
      'type': 'response.incomplete',
      'response': {
        'usage': {'input_tokens': 5, 'output_tokens': 2},
        'incomplete_details': {'reason': 'max_output_tokens'},
      },
    });

    expect(chunks.last.notice, 'Ответ обрезан по лимиту токенов');
  });
}
