import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../api.dart';
import '../app_state.dart';
import '../e2e.dart';
import '../format_utils.dart';
import '../l10n_text.dart';
import '../models.dart';
import '../plugin_client.dart';
import 'provider_editor.dart';

class ServerEditDialog extends StatefulWidget {
  const ServerEditDialog({super.key, this.server});

  final ServerConfig? server;

  @override
  State<ServerEditDialog> createState() => _ServerEditDialogState();
}

class _ServerEditDialogState extends State<ServerEditDialog> {
  late final TextEditingController _name;
  late final TextEditingController _url;
  late final TextEditingController _key;
  late final TextEditingController _defaultModel;
  late ServerProtocol _protocol;
  late bool _chatViaBridge;
  late bool _mcpEnabled;
  late final TextEditingController _mcpIntegration;
  late final TextEditingController _pluginToken;
  late final TextEditingController _relayUrl;
  late final TextEditingController _relayDevice;
  late final TextEditingController _relayToken;
  late final TextEditingController _relayPublicKey;
  late final TextEditingController _colibriCommand;
  late final TextEditingController _colibriModelsDir;
  late final TextEditingController _colibriHost;
  late final TextEditingController _colibriPort;
  late final TextEditingController _colibriExtraArgs;
  late ServerConnectionMode _mode;
  late bool _colibriAskOnStart;
  late bool _relayE2e;

  /// Bridge address stored with the server. When the bridge is enabled from
  /// this dialog, it is derived from the server address; for existing servers
  /// a custom port is preserved.
  late String _bridgeAddress;
  late bool _bridgeEnabled;
  String? _bridgeError;
  bool _testing = false;
  String? _testMessage;
  bool _testOk = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.server?.name ?? 'Мой ПК');
    _url = TextEditingController(text: widget.server?.baseUrl ?? '');
    _key = TextEditingController(text: widget.server?.apiKey ?? '');
    _defaultModel = TextEditingController(
      text: widget.server?.defaultModel ?? '',
    );
    _protocol = widget.server?.protocol ?? ServerProtocol.lmStudio;
    _bridgeAddress = widget.server?.bridgeUrl.trim() ?? '';
    _bridgeEnabled = _bridgeAddress.isNotEmpty;
    _chatViaBridge = widget.server?.chatViaBridge ?? true;
    _mcpEnabled = widget.server?.mcpEnabled ?? false;
    _mcpIntegration = TextEditingController(
      text:
          widget.server?.mcpIntegrationId ??
          ServerConfig.defaultMcpIntegrationId,
    );
    _pluginToken = TextEditingController(
      text: widget.server?.pluginToken ?? '',
    );
    _relayUrl = TextEditingController(text: widget.server?.relayUrl ?? '');
    _relayDevice = TextEditingController(
      text: widget.server?.relayDevice ?? '',
    );
    _relayToken = TextEditingController(text: widget.server?.relayToken ?? '');
    final existing = widget.server;
    _mode = existing == null || !existing.hasRelay
        ? ServerConnectionMode.local
        : existing.connectionMode;
    _relayE2e = true;
    _relayPublicKey = TextEditingController(
      text: widget.server?.relayPublicKey ?? '',
    );
    _colibriCommand = TextEditingController(
      text: existing?.colibriCommand ?? 'coli',
    );
    _colibriModelsDir = TextEditingController(
      text: existing?.colibriModelsDir ?? '',
    );
    _colibriHost = TextEditingController(
      text: existing?.colibriHost ?? '127.0.0.1',
    );
    _colibriPort = TextEditingController(
      text: '${existing?.colibriPort ?? 8000}',
    );
    _colibriExtraArgs = TextEditingController(
      text: existing?.colibriExtraArgs ?? '',
    );
    _colibriAskOnStart = existing?.colibriAskOnStart ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _key.dispose();
    _defaultModel.dispose();
    _mcpIntegration.dispose();
    _pluginToken.dispose();
    _relayUrl.dispose();
    _relayDevice.dispose();
    _relayToken.dispose();
    _relayPublicKey.dispose();
    _colibriCommand.dispose();
    _colibriModelsDir.dispose();
    _colibriHost.dispose();
    _colibriPort.dispose();
    _colibriExtraArgs.dispose();
    super.dispose();
  }

  bool get _external => _protocol.isExternal;

  bool get _relayEnabled => !_external && _mode != ServerConnectionMode.local;

  bool get _colibri => _protocol == ServerProtocol.colibri;

  /// LM Studio-only sections (bridge, plugin, MCP) are meaningless for colibri
  /// and for an external provider.
  bool get _hideLmStudio => _external || _colibri;

  int get _colibriPortValue {
    final value = int.tryParse(_colibriPort.text.trim());
    return value == null || value < 1 || value > 65535 ? 8000 : value;
  }

  void _setProtocol(ServerProtocol protocol) {
    setState(() {
      _protocol = protocol;
      _testMessage = null;
      _testOk = false;
      if (protocol.isExternal) {
        _mode = ServerConnectionMode.local;
        _bridgeEnabled = false;
        _bridgeAddress = '';
        _bridgeError = null;
        _chatViaBridge = false;
        _mcpEnabled = false;
      } else if (protocol == ServerProtocol.colibri) {
        _bridgeEnabled = false;
        _bridgeAddress = '';
        _bridgeError = null;
        _chatViaBridge = false;
        _mcpEnabled = false;
      }
    });
  }

  void _applyPreset(ProviderPreset preset) {
    setState(() {
      _protocol = preset.protocol;
      _url.text = preset.url;
      if (widget.server == null) _name.text = preset.name;
      _mode = ServerConnectionMode.local;
      _bridgeEnabled = false;
      _bridgeAddress = '';
      _bridgeError = null;
      _chatViaBridge = false;
      _mcpEnabled = false;
      _testMessage = null;
      _testOk = false;
    });
  }

  bool get _accountLinked => (widget.server?.relayAccountId ?? '').isNotEmpty;

  RelayAccount? get _linkedAccount {
    if (!_accountLinked) return null;
    final id = widget.server?.relayAccountId ?? '';
    for (final account in context.read<AppState>().data.relayAccounts) {
      if (account.id == id) return account;
    }
    return null;
  }

  String get _baseHost {
    var value = _url.text.trim();
    if (value.isEmpty) return '';
    if (!value.contains('://')) value = 'http://$value';
    return Uri.tryParse(value)?.host ?? '';
  }

  /// Public device base derived from the relay fields.
  String get _relayBase {
    var value = _relayUrl.text.trim();
    if (value.isEmpty) return '';
    if (!value.contains('://')) value = 'https://$value';
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    final device = _relayDevice.text.trim();
    return device.isEmpty ? value : '$value/d/${Uri.encodeComponent(device)}';
  }

  /// Keeps a custom bridge port of an existing server, but follows the server
  /// address when its host changes. New bridges always use port 1235.
  String get _effectiveBridgeUrl {
    if (!_bridgeEnabled) return '';
    if (_bridgeAddress.isNotEmpty) {
      var stored = _bridgeAddress;
      if (!stored.contains('://')) stored = 'http://$stored';
      final storedHost = Uri.tryParse(stored)?.host ?? '';
      if (storedHost.isNotEmpty && storedHost == _baseHost) {
        return _bridgeAddress;
      }
    }
    return ServerConfig.bridgeUrlForBase(_url.text);
  }

  String get _derivedPluginUrl =>
      _relayEnabled ? _relayBase : ServerConfig.pluginUrlForBase(_url.text);

  String get _relayKeyHint {
    final value = _relayPublicKey.text.trim();
    if (value.isEmpty) {
      return L10n.t('Возьмите из lm-relay-agent -print-identity.');
    }
    try {
      final key = parseE2ePublicKey(value);
      return L10n.tf('Отпечаток: {fp}', {'fp': e2eFingerprint(key)});
    } on E2eException catch (error) {
      return error.message;
    }
  }

  void _toggleBridge() {
    if (_bridgeEnabled) {
      setState(() {
        _bridgeEnabled = false;
        _bridgeAddress = '';
        _bridgeError = null;
      });
      return;
    }
    final address = ServerConfig.bridgeUrlForBase(_url.text);
    if (address.isEmpty) {
      setState(() => _bridgeError = L10n.t('Сначала укажите адрес сервера'));
      return;
    }
    setState(() {
      _bridgeEnabled = true;
      _bridgeAddress = address;
      _bridgeError = null;
    });
  }

  ServerConfig _build() => ServerConfig(
    id: widget.server?.id ?? newId(),
    name: _name.text.trim().isEmpty
        ? (_colibri ? 'colibri' : 'LM Studio')
        : _name.text.trim(),
    baseUrl: _url.text.trim(),
    protocol: _protocol,
    defaultModel: _defaultModel.text.trim(),
    apiKey: _key.text.trim(),
    bridgeUrl: _hideLmStudio ? '' : _effectiveBridgeUrl,
    chatViaBridge: _hideLmStudio ? false : _chatViaBridge,
    mcpEnabled: _hideLmStudio ? false : _mcpEnabled,
    mcpIntegrationId: _mcpIntegration.text.trim().isEmpty
        ? ServerConfig.defaultMcpIntegrationId
        : _mcpIntegration.text.trim(),
    pluginToken: _hideLmStudio ? '' : _pluginToken.text.trim(),
    relayUrl: _external ? '' : _relayUrl.text.trim(),
    relayDevice: _external ? '' : _relayDevice.text.trim(),
    relayToken: _external ? '' : _relayToken.text.trim(),
    relayE2e: _external ? false : true,
    relayPublicKey: _external ? '' : _relayPublicKey.text.trim(),
    relayAccountId: _external ? '' : (widget.server?.relayAccountId ?? ''),
    connectionMode: _external ? ServerConnectionMode.local : _mode,
    colibriCommand: _colibriCommand.text.trim().isEmpty
        ? 'coli'
        : _colibriCommand.text.trim(),
    colibriModelsDir: _colibriModelsDir.text.trim(),
    colibriModel: widget.server?.colibriModel ?? '',
    colibriHost: _colibriHost.text.trim().isEmpty
        ? '127.0.0.1'
        : _colibriHost.text.trim(),
    colibriPort: _colibriPortValue,
    colibriExtraArgs: _colibriExtraArgs.text.trim(),
    colibriAskOnStart: _colibriAskOnStart,
  );

  void _save() {
    final server = _build();
    final addressError = server.addressError;
    if ((_external || _mode == ServerConnectionMode.local) &&
        addressError != null) {
      setState(() {
        _testOk = false;
        _testMessage = L10n.t(addressError);
      });
      return;
    }
    if (_protocol == ServerProtocol.anthropic && server.apiKey.trim().isEmpty) {
      setState(() {
        _testOk = false;
        _testMessage = L10n.t('Укажите API-ключ Anthropic');
      });
      return;
    }
    if (!_external && _mode != ServerConnectionMode.local) {
      if (!server.hasRelay) {
        setState(() {
          _testOk = false;
          _testMessage = L10n.t('Укажите адрес relay');
        });
        return;
      }
      if (server.relayDevice.trim().isEmpty) {
        setState(() {
          _testOk = false;
          _testMessage = L10n.t('Укажите ID устройства relay');
        });
        return;
      }
      if (server.effectiveRelayToken.isEmpty) {
        setState(() {
          _testOk = false;
          _testMessage = L10n.t('Укажите токен relay');
        });
        return;
      }
    }
    final security = server.securityError;
    if (security != null) {
      setState(() {
        _testOk = false;
        _testMessage = security;
      });
      return;
    }
    if (_mode != ServerConnectionMode.local &&
        server.relaySecurityError != null) {
      setState(() {
        _testOk = false;
        _testMessage = server.relaySecurityError;
      });
      return;
    }
    if (server.pluginUrl.trim().isNotEmpty &&
        server.pluginSecurityError != null) {
      setState(() {
        _testOk = false;
        _testMessage = 'Плагин: ${server.pluginSecurityError}';
      });
      return;
    }
    if (server.usesRelay) {
      if (server.relayPublicKey.trim().isEmpty) {
        setState(() {
          _testOk = false;
          _testMessage = L10n.t('Укажите публичный ключ устройства');
        });
        return;
      }
      try {
        parseE2ePublicKey(server.relayPublicKey);
      } on E2eException catch (error) {
        setState(() {
          _testOk = false;
          _testMessage = error.message;
        });
        return;
      }
    }
    if (_bridgeEnabled &&
        server.bridgeUrl.isEmpty &&
        _mode == ServerConnectionMode.local) {
      setState(() {
        _testOk = false;
        _testMessage = L10n.t('Сначала укажите адрес сервера');
      });
      return;
    }
    Navigator.pop(context, server);
  }

  Future<void> _test() async {
    final state = context.read<AppState>();
    final server = _build();
    final addressError = server.addressError;
    if ((_external || _mode == ServerConnectionMode.local) &&
        addressError != null) {
      setState(() {
        _testOk = false;
        _testMessage = L10n.t(addressError);
      });
      return;
    }
    if (!_external && _mode != ServerConnectionMode.local && !server.hasRelay) {
      setState(() {
        _testOk = false;
        _testMessage = L10n.t('Укажите адрес relay');
      });
      return;
    }
    if (_protocol == ServerProtocol.anthropic && server.apiKey.trim().isEmpty) {
      setState(() {
        _testOk = false;
        _testMessage = L10n.t('Укажите API-ключ Anthropic');
      });
      return;
    }
    if (server.securityError != null) {
      setState(() {
        _testOk = false;
        _testMessage = server.securityError;
      });
      return;
    }
    setState(() {
      _testing = true;
      _testMessage = null;
    });
    final result = await state.refreshModels(server);
    BridgeHealth? bridge;
    if (!_external && server.hasBridge) {
      bridge = await state.bridgeHealth(server);
    }
    if (!mounted) return;
    final lines = <String>[];
    var ok = result.error == null;
    lines.add(
      result.error ??
          L10n.tf('Подключено. Доступно моделей: {count}', {
            'count': result.models.length,
          }),
    );
    if (result.warning != null) lines.add(result.warning!);
    if (result.error == null) {
      lines.add(
        _external
            ? L10n.tf('Протокол: {value}', {'value': providerLabel(_protocol)})
            : L10n.tf('Транспорт: {value}', {
                'value': state.transportName(server),
              }),
      );
    }
    if (bridge != null) {
      if (bridge.ok) {
        final version = bridge.version;
        lines.add(
          version == null || version.isEmpty
              ? L10n.t('Мостик GPU отвечает')
              : L10n.tf('Мостик GPU: {version}', {
                  'version': stripAnsi(version),
                }),
        );
      } else {
        ok = false;
        lines.add(
          L10n.tf('Мостик GPU: {error}', {
            'error': bridge.error ?? L10n.t('не отвечает'),
          }),
        );
      }
    }
    if (!_external &&
        server.hasPlugin &&
        server.pluginToken.trim().isNotEmpty) {
      final client = PluginClient(server);
      try {
        final plugin = await client.status();
        lines.add(
          L10n.tf('Плагин lm-computer {version}, лог: {level}', {
            'version': plugin.version.isEmpty ? '?' : plugin.version,
            'level': plugin.logLevel,
          }),
        );
      } on PluginException catch (error) {
        ok = false;
        lines.add(
          L10n.tf('Плагин lm-computer: {error}', {'error': error.message}),
        );
      } catch (error) {
        ok = false;
        lines.add(L10n.tf('Плагин lm-computer: {error}', {'error': error}));
      } finally {
        client.close();
      }
    }
    setState(() {
      _testing = false;
      _testOk = ok;
      _testMessage = lines.join('\n');
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(widget.server == null ? 'Новый сервер' : 'Изменить сервер'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              decoration: InputDecoration(labelText: L10n.t('Название')),
            ),
            const SizedBox(height: 12),
            ProviderSelector(
              protocol: _protocol,
              onChanged: _setProtocol,
              onPreset: _applyPreset,
            ),
            const SizedBox(height: 12),
            ProviderConnectionFields(
              protocol: _protocol,
              url: _url,
              apiKey: _key,
              defaultModel: _defaultModel,
              accountLinked: _accountLinked,
              relayMode: _mode == ServerConnectionMode.relay,
              onUrlChanged: () => setState(() {
                if (_bridgeError != null) _bridgeError = null;
              }),
            ),
            const SizedBox(height: 12),
            if (!_external) ...[
              if (!_colibri) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Плагин lm-computer — токен для плагина и моста',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _pluginToken,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: L10n.t('Токен плагина'),
                    helperText: _accountLinked
                        ? L10n.t(
                            'Для relay-профиля не требуется: агент подставляет '
                            'токен плагина на сервере. Заполните только для '
                            'прямых запросов к плагину по LAN.',
                          )
                        : _derivedPluginUrl.isEmpty
                        ? L10n.t(
                            'Из ~/.config/lm-computer/token.txt. '
                            'Сначала укажите адрес сервера.',
                          )
                        : L10n.tf(
                            'Из ~/.config/lm-computer/token.txt. Общий для плагина '
                            'и моста. Адрес: {url}',
                            {'url': _derivedPluginUrl},
                          ),
                    helperMaxLines: 3,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Режим подключения',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: Text(L10n.t('Локально')),
                    selected: _mode == ServerConnectionMode.local,
                    onSelected: (_) =>
                        setState(() => _mode = ServerConnectionMode.local),
                  ),
                  ChoiceChip(
                    label: Text(L10n.t('Только relay')),
                    selected: _mode == ServerConnectionMode.relay,
                    onSelected: (_) =>
                        setState(() => _mode = ServerConnectionMode.relay),
                  ),
                  ChoiceChip(
                    label: Text(L10n.t('Смешанный')),
                    selected: _mode == ServerConnectionMode.mixed,
                    onSelected: (_) =>
                        setState(() => _mode = ServerConnectionMode.mixed),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  switch (_mode) {
                    ServerConnectionMode.local => L10n.t(
                      'Только локальная сеть. Relay не используется.',
                    ),
                    ServerConnectionMode.relay => L10n.t(
                      'Только через relay. Локальный адрес хранится, но не '
                      'используется.',
                    ),
                    ServerConnectionMode.mixed => L10n.t(
                      'Сначала локальная сеть, при недоступности — relay.',
                    ),
                  },
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (_relayEnabled && _accountLinked)
                _LinkedRelayCard(
                  account: _linkedAccount,
                  relayUrl: _relayUrl.text.trim(),
                  deviceId: _relayDevice.text.trim(),
                  e2e: _relayE2e,
                  scheme: scheme,
                ),
              if (_relayEnabled && !_accountLinked) ...[
                TextField(
                  controller: _relayUrl,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: L10n.t('Адрес relay'),
                    hintText: 'https://lm.example.com',
                    helperText: L10n.t(
                      'HTTPS. Для IP нужен самоподписанный сертификат.',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _relayDevice,
                  autocorrect: false,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: L10n.t('ID устройства'),
                    hintText: 'home-pc',
                    helperText: L10n.t('Ключ из devices в relay.json.'),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _relayToken,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: L10n.t('Токен relay'),
                    helperText: L10n.t(
                      'Отдельный токен relay. Не подставляется из токена '
                      'плагина.',
                    ),
                  ),
                ),
                if (_relayToken.text.trim().isEmpty &&
                    _pluginToken.text.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      L10n.t(
                        'Токен плагина больше не используется для relay. '
                        'Укажите отдельный токен relay.',
                      ),
                      style: TextStyle(fontSize: 11.5, color: scheme.error),
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(
                      alpha: 0.35,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.lock_rounded, size: 18, color: scheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          L10n.t(
                            'E2E включён всегда: relay не видит пути, заголовки '
                            'и содержимое. Отключить шифрование нельзя.',
                          ),
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _relayPublicKey,
                  autocorrect: false,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: L10n.t('Публичный ключ устройства'),
                    hintText: 'base64 или hex, 32 байта',
                    helperText: _relayKeyHint,
                    helperMaxLines: 3,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              if (!_colibri) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Мост GPU — необязательно',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (_bridgeEnabled)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.check_circle_rounded,
                              size: 16,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              L10n.t('Мост включён'),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: scheme.primary,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: _toggleBridge,
                        icon: const Icon(
                          Icons.power_settings_new_rounded,
                          size: 18,
                        ),
                        label: Text(L10n.t('Включить мост')),
                      ),
                    if (_bridgeEnabled)
                      TextButton(
                        onPressed: _toggleBridge,
                        child: Text(L10n.t('Отключить')),
                      ),
                  ],
                ),
                if (_bridgeEnabled)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      L10n.tf('Адрес моста: {url}', {
                        'url': _effectiveBridgeUrl,
                      }),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (_bridgeError != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        _bridgeError!,
                        style: TextStyle(fontSize: 11.5, color: scheme.error),
                      ),
                    ),
                  ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    L10n.t('Мост использует токен плагина выше.'),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (_bridgeEnabled)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _chatViaBridge,
                    onChanged: (value) =>
                        setState(() => _chatViaBridge = value),
                    title: const Text('Чат через мост'),
                    subtitle: const Text(
                      'Ответ готовится на сервере и не обрывается в фоне. '
                      'Нужен обновлённый lms_gpu_bridge.py.',
                    ),
                  ),
                const Divider(height: 24),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _mcpEnabled,
                  onChanged: (value) => setState(() => _mcpEnabled = value),
                  title: Text(L10n.t('MCP-инструменты')),
                  subtitle: Text(
                    L10n.t(
                      'Модель вызывает инструменты плагина (файлы, команды). '
                      'Нужен LM Studio 0.4+, API-токен, разрешение на серверы '
                      'из mcp.json и запись lm-computer в mcp.json. Нативного '
                      'плагина в Integrations для API недостаточно. Чат через '
                      'мост и структурированный вывод при этом не используются.',
                    ),
                  ),
                ),
                if (_mcpEnabled) ...[
                  TextField(
                    controller: _mcpIntegration,
                    decoration: InputDecoration(
                      labelText: L10n.t('ID интеграции'),
                      helperText: L10n.t(
                        'mcp/lm-computer — сервер из mcp.json, нужен для API. '
                        'lmchat/lm-computer работает только в самом LM Studio.',
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      L10n.t(
                        'Инструменты выполняет LM Studio, приложение только '
                        'показывает ответ.',
                      ),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ],
            if (_colibri) ...[
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: 0.25),
                  ),
                ),
                child: Text(
                  L10n.t(
                    'colibri: модель и контекст задаются при запуске '
                    '`coli serve`. На компьютере его можно запустить из '
                    'панели colibri; с телефона запустите сервер заранее.',
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _colibriCommand,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: L10n.t('Команда coli'),
                  hintText: 'coli',
                  helperText: L10n.t(
                    'Например, `coli`, `/opt/colibri/c/coli` или '
                    '`python3 /opt/colibri/c/coli`.',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _colibriModelsDir,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: L10n.t('Каталог моделей'),
                  hintText: '~/colibri-models',
                  helperText: L10n.t(
                    'Пусто — каталог colibri по умолчанию (~/colibri-models).',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _colibriHost,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: L10n.t('Хост запуска'),
                        hintText: '127.0.0.1',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _colibriPort,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: L10n.t('Порт запуска'),
                        hintText: '8000',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _colibriExtraArgs,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: L10n.t('Доп. аргументы coli serve'),
                  hintText: '--kv-slots 4',
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _colibriAskOnStart,
                onChanged: (value) =>
                    setState(() => _colibriAskOnStart = value),
                title: Text(L10n.t('Спрашивать при запуске')),
                subtitle: Text(
                  L10n.t(
                    'При открытии приложения предлагать запустить '
                    '`coli serve`, если сервис ещё не работает.',
                  ),
                ),
              ),
            ],
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _testing ? null : _test,
                icon: _testing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.wifi_tethering_rounded, size: 18),
                label: const Text('Проверить подключение'),
              ),
            ),
            if (_testMessage != null)
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: (_testOk ? scheme.primary : scheme.error).withValues(
                      alpha: 0.12,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _testMessage!,
                    style: TextStyle(
                      fontSize: 12,
                      color: _testOk ? scheme.primary : scheme.error,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        FilledButton(onPressed: _save, child: const Text('Сохранить')),
      ],
    );
  }
}

class _LinkedRelayCard extends StatelessWidget {
  const _LinkedRelayCard({
    required this.account,
    required this.relayUrl,
    required this.deviceId,
    required this.e2e,
    required this.scheme,
  });

  final RelayAccount? account;
  final String relayUrl;
  final String deviceId;
  final bool e2e;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final name = account == null
        ? L10n.t('Аккаунт relay')
        : (account!.displayName.trim().isNotEmpty
              ? account!.displayName.trim()
              : account!.username);
    final url = (account?.normalizedUrl.isNotEmpty ?? false)
        ? account!.normalizedUrl
        : relayUrl;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.link_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  name,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                L10n.t('аккаунт relay'),
                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            L10n.t(
              'Адрес, ID устройства, токен и E2E-ключ обновляются '
              'автоматически из аккаунта. Ручные поля нужны только для '
              'подключения без аккаунта.',
            ),
            style: TextStyle(
              fontSize: 11.5,
              color: scheme.onSurfaceVariant,
              height: 1.35,
            ),
          ),
          if (url.isNotEmpty) _detail(L10n.t('Relay'), url),
          if (deviceId.isNotEmpty) _detail(L10n.t('Устройство'), deviceId),
          _detail('E2E', e2e ? L10n.t('включено') : L10n.t('выключено')),
        ],
      ),
    );
  }

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 92,
          child: Text(
            label,
            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: SelectableText(value, style: const TextStyle(fontSize: 12)),
        ),
      ],
    ),
  );
}
