import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/api.dart';
import 'package:lm_chat/format_utils.dart';

void main() {
  test('stripAnsi removes CSI tails left without ESC', () {
    final text = stripAnsi('[?25lLoading\n[K [?25hError: broken');
    expect(text, isNot(contains('[?25')));
    expect(text, isNot(contains('[K')));
    expect(text, contains('Error: broken'));
  });

  test('sanitizeCliOutput drops spinner frames and keeps the error', () {
    const raw =
        '\x1b[?25lLoading qwen3.5-9b 69% ⠴\r'
        '\x1b[?25lLoading qwen3.5-9b 69% ⠦\r'
        '[K [?25hError: engine crashed';
    final clean = sanitizeCliOutput(raw);
    expect(clean, 'Error: engine crashed');
    expect(clean, isNot(contains('69%')));
  });

  test('bridgeErrorMessage explains the engine crash', () {
    final message = bridgeErrorMessage(
      'Loading model 69% ⠴\r[?25l'
      'Error: Engine protocol runtime llama-server for abc exited before '
      'becoming healthy. exitCode=null, signal=SIGABRT',
    );
    expect(message, contains('движок llama-server упал'));
    expect(message, contains('exited before becoming healthy'));
    expect(message, isNot(contains('69%')));
    expect(message, isNot(contains('[?25')));
  });

  test('bridgeErrorMessage keeps plain errors', () {
    expect(bridgeErrorMessage('модель не найдена'), 'модель не найдена');
  });
}
