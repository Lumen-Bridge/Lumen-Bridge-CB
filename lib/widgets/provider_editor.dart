import 'package:flutter/material.dart' hide Text;

import '../l10n_text.dart';
import '../models.dart';

class ProviderPreset {
  const ProviderPreset({
    required this.label,
    required this.protocol,
    required this.url,
    required this.name,
  });

  final String label;
  final ServerProtocol protocol;
  final String url;
  final String name;
}

const providerPresets = <ProviderPreset>[
  ProviderPreset(
    label: 'OpenAI · Responses',
    protocol: ServerProtocol.openAiResponses,
    url: 'https://api.openai.com',
    name: 'OpenAI',
  ),
  ProviderPreset(
    label: 'OpenAI · Chat Completions',
    protocol: ServerProtocol.openAiChat,
    url: 'https://api.openai.com',
    name: 'OpenAI',
  ),
  ProviderPreset(
    label: 'Anthropic',
    protocol: ServerProtocol.anthropic,
    url: 'https://api.anthropic.com',
    name: 'Anthropic',
  ),
  ProviderPreset(
    label: 'OpenRouter',
    protocol: ServerProtocol.openAiChat,
    url: 'https://openrouter.ai/api',
    name: 'OpenRouter',
  ),
  ProviderPreset(
    label: 'Groq',
    protocol: ServerProtocol.openAiChat,
    url: 'https://api.groq.com/openai',
    name: 'Groq',
  ),
  ProviderPreset(
    label: 'Ollama',
    protocol: ServerProtocol.openAiChat,
    url: 'http://localhost:11434',
    name: 'Ollama',
  ),
];

String providerLabel(ServerProtocol protocol) => switch (protocol) {
  ServerProtocol.auto => L10n.t('Авто (определить при подключении)'),
  ServerProtocol.lmStudio => L10n.t('LM Studio (нативный API)'),
  ServerProtocol.colibri => 'colibri',
  ServerProtocol.openAiChat => 'OpenAI · Chat Completions',
  ServerProtocol.openAiResponses => 'OpenAI · Responses',
  ServerProtocol.anthropic => 'Anthropic · Messages',
};

class ProviderSelector extends StatelessWidget {
  const ProviderSelector({
    super.key,
    required this.protocol,
    required this.onChanged,
    required this.onPreset,
  });

  final ServerProtocol protocol;
  final ValueChanged<ServerProtocol> onChanged;
  final ValueChanged<ProviderPreset> onPreset;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<ServerProtocol>(
          key: ValueKey(protocol),
          initialValue: protocol,
          isExpanded: true,
          decoration: InputDecoration(labelText: L10n.t('Протокол')),
          items: [
            for (final item in ServerProtocol.values)
              DropdownMenuItem(value: item, child: Text(providerLabel(item))),
          ],
          onChanged: (value) {
            if (value != null) onChanged(value);
          },
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final preset in providerPresets)
              ActionChip(
                label: Text(
                  preset.label,
                  style: const TextStyle(fontSize: 11.5),
                ),
                visualDensity: VisualDensity.compact,
                onPressed: () => onPreset(preset),
              ),
          ],
        ),
      ],
    );
  }
}

class ProviderConnectionFields extends StatelessWidget {
  const ProviderConnectionFields({
    super.key,
    required this.protocol,
    required this.url,
    required this.apiKey,
    required this.defaultModel,
    required this.accountLinked,
    required this.relayMode,
    required this.onUrlChanged,
  });

  final ServerProtocol protocol;
  final TextEditingController url;
  final TextEditingController apiKey;
  final TextEditingController defaultModel;
  final bool accountLinked;
  final bool relayMode;
  final VoidCallback onUrlChanged;

  bool get _external => protocol.isExternal;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: url,
          keyboardType: TextInputType.url,
          autocorrect: false,
          onChanged: (_) => onUrlChanged(),
          decoration: InputDecoration(
            labelText: _external
                ? L10n.t('Адрес API')
                : relayMode
                ? L10n.t('Локальный адрес (необязательно)')
                : L10n.t('Адрес в локальной сети'),
            hintText: _external
                ? (protocol == ServerProtocol.anthropic
                      ? 'https://api.anthropic.com'
                      : 'https://api.openai.com')
                : protocol == ServerProtocol.colibri
                ? 'http://127.0.0.1:8000'
                : 'http://192.168.1.50:1234',
            helperText: _external
                ? L10n.t('Без /v1 — приложение добавит путь само.')
                : relayMode
                ? L10n.t('Хранится для смешанного режима.')
                : protocol == ServerProtocol.colibri
                ? L10n.t(
                    'Локальный запуск — http://127.0.0.1:8000; для '
                    'удалённого colibri — http://IP:8000.',
                  )
                : null,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: apiKey,
          obscureText: true,
          decoration: InputDecoration(
            labelText: _external
                ? L10n.t('API-ключ')
                : L10n.t('API-токен (если включён)'),
            helperText: _external
                ? (protocol == ServerProtocol.anthropic
                      ? L10n.t(
                          'Обязателен для Anthropic. Хранится в защищённом '
                          'хранилище устройства.',
                        )
                      : L10n.t(
                          'Хранится в защищённом хранилище устройства. '
                          'Можно оставить пустым для локального сервера.',
                        ))
                : accountLinked
                ? L10n.t(
                    'Для профилей из аккаунта relay не требуется: агент '
                    'подставляет токен на сервере. Нужен только для '
                    'прямого доступа по LAN.',
                  )
                : null,
            helperMaxLines: 3,
          ),
        ),
        if (_external) ...[
          const SizedBox(height: 12),
          TextField(
            controller: defaultModel,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: L10n.t('Модель по умолчанию (ID)'),
              hintText: protocol == ServerProtocol.anthropic
                  ? 'claude-sonnet-4-20250514'
                  : 'gpt-4.1-mini',
              helperText: L10n.t(
                'Нужна, если провайдер не отдаёт список моделей.',
              ),
            ),
          ),
        ],
      ],
    );
  }
}
