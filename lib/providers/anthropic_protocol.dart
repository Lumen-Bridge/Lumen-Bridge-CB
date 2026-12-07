import '../api_exception.dart';
import '../chat_chunks.dart';
import '../l10n.dart';
import 'provider_common.dart';

/// Body for Anthropic's `/v1/messages`.
///
/// Anthropic takes `system` separately, requires alternating roles and a
/// positive `max_tokens`. Images are sent as base64 source blocks rather than
/// OpenAI's `image_url` parts.
Map<String, dynamic> buildAnthropicBody({
  required String model,
  required List<Map<String, dynamic>> messages,
  required double temperature,
  required double topP,
  int topK = 0,
  required int maxTokens,
}) {
  final systems = <String>[];
  final turns = <Map<String, dynamic>>[];

  void addTurn(String role, List<Map<String, dynamic>> blocks) {
    if (blocks.isEmpty) return;
    if (turns.isNotEmpty && turns.last['role'] == role) {
      (turns.last['content'] as List).addAll(blocks);
      return;
    }
    turns.add({'role': role, 'content': blocks});
  }

  for (final message in messages) {
    final role = message['role']?.toString() ?? 'user';
    final content = message['content'];
    if (role == 'system') {
      final text = contentText(content);
      if (text.isNotEmpty) systems.add(text);
      continue;
    }
    if (role != 'user' && role != 'assistant') continue;
    addTurn(role, anthropicBlocks(content));
  }

  // Anthropic requires the conversation to start with a user turn. A trailing
  // assistant turn is kept: it acts as a prefill for "continue".
  while (turns.isNotEmpty && turns.first['role'] == 'assistant') {
    turns.removeAt(0);
  }

  return {
    'model': model,
    'max_tokens': maxTokens > 0 ? maxTokens : 4096,
    if (systems.isNotEmpty) 'system': systems.join('\n\n'),
    'messages': turns,
    'stream': true,
    'temperature': temperature.clamp(0.0, 1.0).toDouble(),
    if (topP >= 0 && topP <= 1) 'top_p': topP,
    if (topK > 0) 'top_k': topK,
  };
}

class AnthropicEvent {
  const AnthropicEvent({
    this.chunks = const [],
    this.promptTokens,
    this.done = false,
  });

  final List<ChatChunk> chunks;

  /// Updated input-token count from `message_start`.
  final int? promptTokens;
  final bool done;
}

/// Converts one Anthropic Messages SSE payload.
AnthropicEvent anthropicEventFromJson(
  Map<String, dynamic> json, {
  required int promptTokens,
}) {
  final chunks = <ChatChunk>[];
  switch (json['type']?.toString() ?? '') {
    case 'message_start':
      final message = json['message'];
      final usage = message is Map ? message['usage'] : null;
      if (usage is! Map) return const AnthropicEvent();
      final prompt =
          ((usage['input_tokens'] as num?)?.toInt() ?? 0) +
          ((usage['cache_read_input_tokens'] as num?)?.toInt() ?? 0) +
          ((usage['cache_creation_input_tokens'] as num?)?.toInt() ?? 0);
      final completion = (usage['output_tokens'] as num?)?.toInt();
      final hasCompletion = completion != null && completion > 0;
      chunks.add(
        ChatChunk(
          '',
          '',
          usage: ChatUsage(
            promptTokens: prompt,
            completionTokens: hasCompletion ? completion : null,
            totalTokens: hasCompletion ? prompt + completion : null,
          ),
        ),
      );
      return AnthropicEvent(chunks: chunks, promptTokens: prompt);
    case 'content_block_delta':
      final delta = json['delta'];
      if (delta is! Map) return const AnthropicEvent();
      switch (delta['type']?.toString() ?? '') {
        case 'text_delta':
          final text = delta['text']?.toString() ?? '';
          if (text.isNotEmpty) chunks.add(ChatChunk(text, ''));
          break;
        case 'thinking_delta':
          final text = delta['thinking']?.toString() ?? '';
          if (text.isNotEmpty) chunks.add(ChatChunk('', text));
          break;
      }
      return AnthropicEvent(chunks: chunks);
    case 'message_delta':
      final usage = json['usage'];
      if (usage is Map) {
        final completion = (usage['output_tokens'] as num?)?.toInt();
        if (completion != null) {
          chunks.add(
            ChatChunk(
              '',
              '',
              usage: ChatUsage(
                promptTokens: promptTokens,
                completionTokens: completion,
                totalTokens: promptTokens + completion,
              ),
            ),
          );
        }
      }
      final delta = json['delta'];
      if (delta is Map && delta['stop_reason'] == 'max_tokens') {
        chunks.add(
          ChatChunk('', '', notice: L10n.t('Ответ обрезан по лимиту токенов')),
        );
      }
      return AnthropicEvent(chunks: chunks);
    case 'message_stop':
      return const AnthropicEvent(done: true);
    case 'error':
      throw ApiException(providerError(json, L10n.t('Ошибка Anthropic')));
    default:
      return const AnthropicEvent();
  }
}
