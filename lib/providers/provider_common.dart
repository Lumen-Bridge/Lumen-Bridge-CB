import 'dart:convert';

import '../l10n.dart';
import '../models.dart';

/// Text of a plain string or of text parts in an OpenAI-style content array.
String contentText(Object? content) {
  if (content is String) return content.trim();
  if (content is List) {
    final parts = <String>[];
    for (final item in content) {
      if (item is Map && item['type'] == 'text') {
        final text = item['text']?.toString().trim() ?? '';
        if (text.isNotEmpty) parts.add(text);
      }
    }
    return parts.join('\n');
  }
  return '';
}

/// Converts OpenAI-style content to Responses API input content.
Object? responsesContent(Object? content) {
  if (content is String) {
    final text = content.trim();
    return text.isEmpty ? null : content;
  }
  if (content is! List) return null;
  final parts = <Map<String, dynamic>>[];
  var hasImage = false;
  for (final item in content) {
    if (item is! Map) continue;
    final type = item['type']?.toString() ?? '';
    if (type == 'text') {
      final text = item['text']?.toString() ?? '';
      if (text.trim().isNotEmpty) {
        parts.add({'type': 'input_text', 'text': text});
      }
    } else if (type == 'image_url') {
      final image = item['image_url'];
      final url = image is Map ? image['url']?.toString() : image?.toString();
      if (url != null && url.isNotEmpty) {
        hasImage = true;
        parts.add({'type': 'input_image', 'image_url': url});
      }
    }
  }
  if (parts.isEmpty) return null;
  if (!hasImage) {
    return parts
        .map((part) => part['text']?.toString() ?? '')
        .where((text) => text.isNotEmpty)
        .join('\n');
  }
  return parts;
}

List<Map<String, dynamic>> anthropicBlocks(Object? content) {
  if (content is String) {
    final text = content.trim();
    return text.isEmpty
        ? const []
        : [
            {'type': 'text', 'text': content},
          ];
  }
  if (content is! List) return const [];
  final blocks = <Map<String, dynamic>>[];
  for (final item in content) {
    if (item is! Map) continue;
    final type = item['type']?.toString() ?? '';
    if (type == 'text') {
      final text = item['text']?.toString() ?? '';
      if (text.trim().isNotEmpty) blocks.add({'type': 'text', 'text': text});
    } else if (type == 'image_url') {
      final image = item['image_url'];
      final url = image is Map ? image['url']?.toString() : image?.toString();
      final block = anthropicImage(url);
      if (block != null) blocks.add(block);
    }
  }
  return blocks;
}

Map<String, dynamic>? anthropicImage(String? url) {
  if (url == null || url.isEmpty) return null;
  final data = RegExp(
    r'^data:([^;]+);base64,(.*)$',
    dotAll: true,
  ).firstMatch(url);
  if (data != null) {
    return {
      'type': 'image',
      'source': {
        'type': 'base64',
        'media_type': data.group(1),
        'data': data.group(2),
      },
    };
  }
  if (url.startsWith('http://') || url.startsWith('https://')) {
    return {
      'type': 'image',
      'source': {'type': 'url', 'url': url},
    };
  }
  return null;
}

String? finishReasonNotice(Object? reason) => switch (reason?.toString()) {
  'length' => L10n.t('Ответ обрезан по лимиту токенов'),
  'content_filter' => L10n.t('Ответ остановлен фильтром содержимого'),
  _ => null,
};

String providerError(Map<String, dynamic> json, String fallback) {
  final error = json['error'];
  if (error is Map) {
    final message = error['message']?.toString().trim() ?? '';
    if (message.isNotEmpty) return message;
  }
  final result = json['response'];
  if (result is Map) {
    final inner = result['error'];
    if (inner is Map) {
      final message = inner['message']?.toString().trim() ?? '';
      if (message.isNotEmpty) return message;
    }
  }
  final message = json['message']?.toString().trim() ?? '';
  return message.isEmpty ? fallback : message;
}

Map<String, dynamic>? decodeEventPayload(String payload) {
  try {
    final decoded = jsonDecode(payload);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } catch (_) {
    // Not JSON: skip the event.
  }
  return null;
}

List<LmModelInfo> parseModelList(List list, {bool served = false}) {
  final models = <LmModelInfo>[];
  for (final item in list) {
    if (item is! Map) continue;
    final info = LmModelInfo.fromJson(
      Map<String, dynamic>.from(item),
      served: served,
    );
    if (info.key.isNotEmpty) models.add(info);
  }
  models.sort((a, b) {
    if (a.isLoaded != b.isLoaded) return a.isLoaded ? -1 : 1;
    return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
  });
  return models;
}
