import '../api_exception.dart';
import '../chat_chunks.dart';
import '../l10n.dart';
import '../models.dart';
import 'provider_common.dart';

/// Body for an OpenAI-compatible `/v1/chat/completions` endpoint.
Map<String, dynamic> buildOpenAiChatBody({
  required String model,
  required List<Map<String, dynamic>> messages,
  required double temperature,
  required double topP,
  required int maxTokens,
  ResponseFormat? format,
}) => {
  'model': model,
  'messages': messages,
  'stream': true,
  'stream_options': const {'include_usage': true},
  if (temperature >= 0) 'temperature': temperature,
  if (topP >= 0) 'top_p': topP,
  if (maxTokens > 0) 'max_tokens': maxTokens,
  if (format != null && format.mode != ResponseFormatMode.grammar)
    ...?format.requestFields(),
};

/// Body for the OpenAI Responses API (`/v1/responses`).
Map<String, dynamic> buildOpenAiResponsesBody({
  required String model,
  required List<Map<String, dynamic>> messages,
  required double temperature,
  required double topP,
  required int maxTokens,
  ResponseFormat? format,
}) {
  final instructions = <String>[];
  final input = <Map<String, dynamic>>[];
  for (final message in messages) {
    final role = message['role']?.toString() ?? 'user';
    final content = message['content'];
    if (role == 'system') {
      final text = contentText(content);
      if (text.isNotEmpty) instructions.add(text);
      continue;
    }
    if (role != 'user' && role != 'assistant') continue;
    final normalized = responsesContent(content);
    if (normalized == null) continue;
    input.add({'role': role, 'content': normalized});
  }
  final text = _responsesTextFormat(format);
  return {
    'model': model,
    if (instructions.isNotEmpty) 'instructions': instructions.join('\n\n'),
    'input': input,
    'stream': true,
    // Do not keep server-side copies of the conversation.
    'store': false,
    'text': ?text,
    if (temperature >= 0 && temperature <= 2) 'temperature': temperature,
    if (topP >= 0 && topP <= 1) 'top_p': topP,
    if (maxTokens > 0) 'max_output_tokens': maxTokens,
  };
}

Map<String, dynamic>? _responsesTextFormat(ResponseFormat? format) {
  if (format == null || format.isText) return null;
  final fields = format.requestFields();
  final wrapper = fields?['response_format'];
  if (wrapper is! Map) return null;
  final type = wrapper['type']?.toString() ?? '';
  if (type == 'json_schema') {
    final schema = wrapper['json_schema'];
    if (schema is Map) {
      return {
        'format': {
          'type': 'json_schema',
          'name': schema['name']?.toString() ?? 'response',
          'schema': schema['schema'] ?? const {'type': 'object'},
          'strict': schema['strict'] ?? true,
        },
      };
    }
  }
  if (type == 'json_object') {
    return {
      'format': {'type': 'json_object'},
    };
  }
  return null;
}

/// Converts one `/v1/chat/completions` SSE payload into displayable chunks.
List<ChatChunk> openAiCompletionsChunksFromEvent(Map<String, dynamic> json) {
  final chunks = <ChatChunk>[];
  if (json['error'] != null) {
    throw ApiException(providerError(json, L10n.t('Ошибка API')));
  }

  final usage = json['usage'];
  if (usage is Map) {
    final parsed = ChatUsage.fromJson(usage);
    if (!parsed.isEmpty) chunks.add(ChatChunk('', '', usage: parsed));
  }

  final choices = json['choices'];
  if (choices is! List || choices.isEmpty) return chunks;
  final first = choices.first;
  if (first is! Map) return chunks;
  final delta = first['delta'];
  if (delta is! Map) return chunks;
  final content = delta['content'] as String? ?? '';
  final reasoning =
      delta['reasoning_content'] as String? ??
      delta['reasoning'] as String? ??
      '';
  if (content.isNotEmpty || reasoning.isNotEmpty) {
    chunks.add(ChatChunk(content, reasoning));
  }
  final notice = finishReasonNotice(first['finish_reason']);
  if (notice != null) chunks.add(ChatChunk('', '', notice: notice));
  return chunks;
}

/// Converts one Responses API SSE payload into displayable chunks.
List<ChatChunk> responsesChunksFromEvent(Map<String, dynamic> json) {
  final chunks = <ChatChunk>[];
  final type = json['type']?.toString() ?? '';
  switch (type) {
    case 'response.output_text.delta':
    case 'response.refusal.delta':
      final delta = json['delta']?.toString() ?? '';
      if (delta.isNotEmpty) chunks.add(ChatChunk(delta, ''));
      break;
    case 'response.reasoning_summary_text.delta':
    case 'response.reasoning_text.delta':
      final delta = json['delta']?.toString() ?? '';
      if (delta.isNotEmpty) chunks.add(ChatChunk('', delta));
      break;
    case 'response.completed':
    case 'response.incomplete':
      final result = json['response'];
      final usage = result is Map ? result['usage'] : null;
      if (usage is Map) {
        final parsed = ChatUsage.fromJson(usage);
        if (!parsed.isEmpty) chunks.add(ChatChunk('', '', usage: parsed));
      }
      if (type == 'response.incomplete' && result is Map) {
        final details = result['incomplete_details'];
        final reason = details is Map ? details['reason'] : null;
        final notice = finishReasonNotice(
          reason == 'max_output_tokens' ? 'length' : reason,
        );
        if (notice != null) chunks.add(ChatChunk('', '', notice: notice));
      }
      break;
    case 'response.failed':
      throw ApiException(
        providerError(json, L10n.t('Запрос OpenAI не выполнен')),
      );
    case 'error':
      throw ApiException(providerError(json, L10n.t('Ошибка OpenAI')));
  }
  return chunks;
}
