import 'models.dart';

/// Token usage reported by a chat-completions or messages endpoint.
class ChatUsage {
  const ChatUsage({this.promptTokens, this.completionTokens, this.totalTokens});

  final int? promptTokens;
  final int? completionTokens;
  final int? totalTokens;

  bool get isEmpty =>
      promptTokens == null && completionTokens == null && totalTokens == null;

  factory ChatUsage.fromJson(Map<dynamic, dynamic> json) {
    int? read(String key) => (json[key] as num?)?.toInt();
    return ChatUsage(
      promptTokens: read('prompt_tokens') ?? read('input_tokens'),
      completionTokens: read('completion_tokens') ?? read('output_tokens'),
      totalTokens: read('total_tokens'),
    );
  }
}

class ChatChunk {
  const ChatChunk(
    this.content,
    this.reasoning, {
    this.usage,
    this.elapsedMs,
    this.toolCall,
    this.notice,
  });

  final String content;
  final String reasoning;

  /// Set on the final chunk when the server returns token usage.
  final ChatUsage? usage;

  /// Server-side generation time of a bridge job, in milliseconds.
  final int? elapsedMs;

  /// A tool call boundary reported by the native `/api/v1/chat` stream. Carries
  /// no text of its own; the UI records it next to the answer.
  final ToolCallEvent? toolCall;

  /// A non-fatal message shown with the answer: truncated output, a provider
  /// that dropped unsupported parameters, and so on.
  final String? notice;
}
