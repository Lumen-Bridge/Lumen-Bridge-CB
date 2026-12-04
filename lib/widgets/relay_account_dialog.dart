import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../l10n_text.dart';

Future<RelayAccountResult?> showRelayAccountDialog(BuildContext context) {
  return showDialog<RelayAccountResult>(
    context: context,
    builder: (_) => const _RelayAccountDialog(),
  );
}

class _RelayAccountDialog extends StatefulWidget {
  const _RelayAccountDialog();

  @override
  State<_RelayAccountDialog> createState() => _RelayAccountDialogState();
}

class _RelayAccountDialogState extends State<_RelayAccountDialog> {
  final _url = TextEditingController(text: 'https://');
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await context.read<AppState>().addRelayAccount(
      url: _url.text.trim(),
      username: _username.text.trim(),
      password: _password.text,
    );
    if (!mounted) return;
    if (result.ok) {
      Navigator.of(context).pop(result);
      return;
    }
    setState(() {
      _busy = false;
      _error = result.error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Аккаунт relay'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Войдите в аккаунт, созданный администратором relay. '
              'Устройства появятся в списке серверов автоматически.',
              style: TextStyle(fontSize: 12.5),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Адрес relay',
                hintText: 'https://lm.example.com',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _username,
              autocorrect: false,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: 'Логин'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _password,
              obscureText: true,
              enabled: !_busy,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(labelText: 'Пароль'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.errorContainer.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _error!,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton.icon(
          onPressed: _busy ? null : _submit,
          icon: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.login_rounded, size: 18),
          label: Text(L10n.t(_busy ? 'Подключение…' : 'Войти')),
        ),
      ],
    );
  }
}
