// Small formatting helpers shared by the model pickers and settings sheets.

import 'l10n.dart';

/// Groups thousands with a regular space: `32768` → `32 768`.
String formatNumber(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(' ');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

/// `null` means "let LM Studio decide".
String formatContext(int? tokens) => tokens == null || tokens <= 0
    ? L10n.t('авто')
    : L10n.tf('{tokens} токенов', {'tokens': formatNumber(tokens)});

String formatSize(int? bytes) {
  if (bytes == null || bytes <= 0) return '';
  final units = L10n.isEnglish
      ? const ['B', 'KB', 'MB', 'GB', 'TB']
      : const ['Б', 'КБ', 'МБ', 'ГБ', 'ТБ'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = value >= 100 || unit == 0
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
  return '$text ${units[unit]}';
}

String formatDuration(int? seconds) {
  if (seconds == null || seconds <= 0) return L10n.t('по умолчанию');
  if (seconds % 3600 == 0) {
    final hours = seconds ~/ 3600;
    return hours == 1
        ? L10n.t('1 час')
        : L10n.tf('{hours} ч', {'hours': hours});
  }
  if (seconds % 60 == 0) {
    return L10n.tf('{minutes} мин', {'minutes': seconds ~/ 60});
  }
  return L10n.tf('{seconds} с', {'seconds': seconds});
}

/// `8340` ms → `8.3 с`; long generations are shown in minutes.
String formatGenerationTime(int? millis) {
  if (millis == null || millis <= 0) return '';
  final seconds = millis / 1000;
  if (seconds < 60) {
    return L10n.tf('{seconds} с', {
      'seconds': seconds.toStringAsFixed(seconds < 10 ? 1 : 0),
    });
  }
  final minutes = seconds ~/ 60;
  final rest = (seconds - minutes * 60).round();
  return L10n.tf('{minutes} мин {rest} с', {'minutes': minutes, 'rest': rest});
}

String triStateLabel(bool? value) {
  if (value == null) return 'авто';
  return value ? 'включено' : 'выключено';
}

String formatGpuRatio(double? ratio) {
  if (ratio == null) return 'авто';
  if (ratio <= 0) return 'только CPU';
  return '${(ratio * 100).round()}%';
}

/// Removes ANSI escape sequences from CLI output before showing it in the UI.
///
/// Handles full CSI/OSC sequences and the bare `[?25l`-style tails that some
/// log collectors leave after dropping the ESC byte.
String stripAnsi(String text) => text
    .replaceAll(RegExp(r'\x1B\][^\x07]*(\x07|\x1B\\)'), '')
    .replaceAll(RegExp(r'\x1B\[[0-?]*[ -/]*[@-~]'), '')
    .replaceAll(RegExp(r'\[\??[0-9;]*[A-Za-z]'), '');

/// Cleans interactive `lms` output: ANSI frames, carriage-return redraws and
/// "Loading … 69%" progress lines. Used for bridge errors and estimates.
String sanitizeCliOutput(String text) {
  final cleaned = stripAnsi(text)
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  final progress = RegExp(
    r'^(Loading|Downloading|Unloading|Starting|Stopping)\b.*\d+\s*%',
    caseSensitive: false,
  );
  final lines = <String>[];
  for (final raw in cleaned.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (progress.hasMatch(line)) continue;
    if (lines.isNotEmpty && lines.last == line) continue;
    lines.add(line);
  }
  return lines.join('\n').trim();
}

/// Translates the English labels printed by `lms load --estimate-only`.
///
/// The CLI output is not localized, so the memory estimate dialog was showing
/// mixed Russian and English. Unknown lines are left untouched.
String localizeLmsEstimate(String text) {
  if (L10n.isEnglish) return text;
  const replacements = <String, String>{
    'Estimated GPU Memory:': 'Ожидаемая память GPU:',
    'Estimated Total Memory:': 'Ожидаемая общая память:',
    'Estimate: This model may be loaded based on your resource guardrails settings.': 'Оценка: модель может быть загружена с учётом настроек ограничений ресурсов.',
    'This model may be loaded based on your resource guardrails settings.':
        'Модель может быть загружена с учётом настроек ограничений ресурсов.',
    'Confidence: LOW': 'Уверенность: низкая',
    'Confidence: MEDIUM': 'Уверенность: средняя',
    'Confidence: HIGH': 'Уверенность: высокая',
    'Confidence:': 'Уверенность:',
    'Model:': 'Модель:',
  };
  var value = text;
  for (final entry in replacements.entries) {
    value = value.replaceAll(entry.key, entry.value);
  }
  return value;
}
