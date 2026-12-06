import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../l10n_text.dart';
import '../sync/crypto.dart';
import '../sync/models.dart';
import '../sync/relay_sync.dart';
import '../sync/service.dart';

class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  bool _busy = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
  }

  SyncService get _sync => context.read<AppState>().sync;
  RelayChatSync get _relay => context.read<AppState>().relaySync;

  Future<void> _setEnabled(bool value) async {
    setState(() => _busy = true);
    try {
      await _sync.setEnabled(value);
    } catch (error) {
      _snack('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setName() async {
    final controller = TextEditingController(text: _sync.deviceName);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Имя устройства'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Как показывать в списке',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(L10n.t('Отмена')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(L10n.t('Сохранить')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    await _sync.setDeviceName(name);
  }

  Future<void> _scan() async {
    if (!_sync.enabled) {
      _snack('Сначала включите синхронизацию');
      return;
    }
    setState(() => _busy = true);
    try {
      final peers = await _sync.scan();
      if (!mounted) return;
      if (peers.isEmpty) {
        final address = await _askAddress();
        if (address != null) await _pairAddress(address);
        return;
      }
      final selected = await showDialog<SyncDiscoveredPeer>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Найденные устройства'),
          content: SizedBox(
            width: 420,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final peer in peers)
                  ListTile(
                    leading: const Icon(Icons.devices_rounded),
                    title: Text(peer.name),
                    subtitle: Text(
                      '${peer.host}:${peer.port}'
                      '${_sync.pairedPeers.any((p) => p.deviceId == peer.deviceId) ? ' · сопряжено' : ''}',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.pop(context, peer),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(L10n.t('Отмена')),
            ),
            TextButton(
              onPressed: () async {
                Navigator.pop(context);
                final address = await _askAddress();
                if (address != null) await _pairAddress(address);
              },
              child: const Text('Ввести адрес'),
            ),
          ],
        ),
      );
      if (selected != null) await _pair(selected);
    } catch (error) {
      _snack('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pair(SyncDiscoveredPeer peer) async {
    setState(() => _busy = true);
    _snack('Подтвердите 8 цифр на обоих устройствах');
    try {
      final paired = await _sync.pairWith(peer);
      _snack('Устройство «${paired.name}» сопряжено');
    } catch (error) {
      _snack('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pairAddress(String address) async {
    setState(() => _busy = true);
    try {
      final paired = await _sync.pairWithAddress(address);
      _snack('Устройство «${paired.name}» сопряжено');
    } catch (error) {
      _snack('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askAddress() {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Добавить по адресу'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'IP:порт',
            hintText: '192.168.1.5:53421',
            helperText: 'Адрес показан на втором устройстве',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(L10n.t('Отмена')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(L10n.t('Подключиться')),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  Future<void> _syncNow() async {
    setState(() => _busy = true);
    try {
      final result = await _sync.syncNow();
      if (!mounted) return;
      if (result.devices == 0 && result.errors.isEmpty) {
        _snack('Нет устройств онлайн');
      } else if (result.errors.isNotEmpty) {
        _snack(result.errors.join('\n'));
      } else {
        _snack(
          'Синхронизировано устройств: ${result.devices}\n'
          '${result.summary}',
        );
      }
    } catch (error) {
      _snack('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forget(SyncPeer peer) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Забыть устройство?'),
        content: Text(
          L10n.tf(
            '«{name}» больше не сможет синхронизироваться с этим '
            'устройством без повторного сопряжения.',
            {'name': peer.name},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(L10n.t('Отмена')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(L10n.t('Забыть')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _sync.forgetPeer(peer.deviceId);
    }
  }

  Future<void> _showAddresses() async {
    final addresses = await _sync.localAddresses();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Адрес этого устройства'),
        content: addresses.isEmpty
            ? const Text('Сначала включите синхронизацию.')
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Введите этот адрес на втором устройстве:'),
                  const SizedBox(height: 12),
                  for (final address in addresses)
                    SelectableText(
                      address,
                      style: const TextStyle(
                        fontFamily: 'JetBrainsMono',
                        fontSize: 14,
                      ),
                    ),
                ],
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(L10n.t('Закрыть')),
          ),
        ],
      ),
    );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final sync = app.sync;
    final relayAccountId =
        app.data.relayAccounts.any(
          (account) => account.id == app.relaySync.accountId,
        )
        ? app.relaySync.accountId
        : (app.data.relayAccounts.isNotEmpty
              ? app.data.relayAccounts.first.id
              : '');
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Синхронизация')),
      body: AnimatedBuilder(
        animation: Listenable.merge([sync, app.relaySync]),
        builder: (context, _) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Card(
              child: Column(
                children: [
                  SwitchListTile(
                    secondary: const Icon(Icons.sync_rounded),
                    title: const Text('Синхронизация по локальной сети'),
                    subtitle: const Text(
                      'Чаты и серверы между устройствами в одной сети',
                    ),
                    value: sync.enabled,
                    onChanged: _busy ? null : _setEnabled,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.badge_outlined),
                    title: const Text('Имя устройства'),
                    subtitle: Text(sync.deviceName),
                    trailing: const Icon(Icons.edit_outlined, size: 18),
                    onTap: _setName,
                  ),
                  ListTile(
                    leading: const Icon(Icons.fingerprint_rounded),
                    title: const Text('ID устройства'),
                    subtitle: Text(
                      sync.deviceId.isEmpty
                          ? 'ещё не создан'
                          : syncShortId(sync.deviceId),
                      style: const TextStyle(fontFamily: 'JetBrainsMono'),
                    ),
                  ),
                  ListTile(
                    leading: Icon(
                      sync.discoveryAvailable
                          ? Icons.wifi_tethering_rounded
                          : Icons.wifi_off_rounded,
                    ),
                    title: Text(
                      sync.discoveryAvailable
                          ? 'Поиск по LAN доступен'
                          : 'Поиск по LAN недоступен',
                    ),
                    subtitle: Text(
                      sync.listenerPort > 0
                          ? 'Порт: ${sync.listenerPort}'
                          : 'Слушатель не запущен',
                    ),
                    trailing: TextButton(
                      onPressed: sync.enabled ? _showAddresses : null,
                      child: const Text('Адрес'),
                    ),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    secondary: const Icon(Icons.play_circle_outline_rounded),
                    title: const Text('Автосинхронизация при старте'),
                    value: sync.autoStart,
                    onChanged: sync.enabled
                        ? (value) => sync.setAutoStart(value)
                        : null,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                    child: Row(
                      children: [
                        Icon(
                          Icons.devices_rounded,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Сопряжённые устройства',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        Text(
                          '${sync.pairedPeers.length}',
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  if (sync.pairedPeers.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                      child: Text(
                        'Пока никого. Нажмите «Найти устройства» на обоих '
                        'устройствах и сравните 8 цифр.',
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    for (final peer in sync.pairedPeers)
                      ListTile(
                        leading: CircleAvatar(
                          radius: 16,
                          child: Text(
                            peer.name.isEmpty
                                ? '?'
                                : peer.name.substring(0, 1).toUpperCase(),
                          ),
                        ),
                        title: Text(peer.name),
                        subtitle: Text(
                          [
                            sync.peerStatusLabel(peer.deviceId),
                            if (peer.lastSync != null)
                              'последняя: ${_time(peer.lastSync!)}',
                          ].join(' · '),
                        ),
                        trailing: IconButton(
                          onPressed: () => _forget(peer),
                          icon: const Icon(Icons.link_off_rounded, size: 18),
                          tooltip: L10n.t('Забыть'),
                        ),
                      ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        TextButton.icon(
                          onPressed: sync.enabled && !_busy ? _scan : null,
                          icon: const Icon(Icons.search_rounded, size: 18),
                          label: const Text('Найти устройства'),
                        ),
                        TextButton.icon(
                          onPressed: sync.enabled && !_busy
                              ? () async {
                                  final address = await _askAddress();
                                  if (address != null) {
                                    await _pairAddress(address);
                                  }
                                }
                              : null,
                          icon: const Icon(Icons.add_link_rounded, size: 18),
                          label: const Text('По адресу'),
                        ),
                        FilledButton.icon(
                          onPressed: sync.enabled && !_busy ? _syncNow : null,
                          icon: const Icon(Icons.sync_rounded, size: 18),
                          label: const Text('Синхронизировать'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    secondary: const Icon(Icons.cloud_sync_rounded),
                    title: const Text('Синхронизация через relay'),
                    subtitle: Text(
                      app.data.relayAccounts.isEmpty
                          ? 'Сначала добавьте relay-аккаунт'
                          : 'Чаты и вложения E2E между устройствами аккаунта',
                    ),
                    value: app.relaySync.enabled,
                    onChanged: app.data.relayAccounts.isEmpty || _busy
                        ? null
                        : _relaySetEnabled,
                  ),
                  if (app.relaySync.enabled) ...[
                    const Divider(height: 1),
                    if (app.data.relayAccounts.length > 1)
                      ListTile(
                        leading: const Icon(Icons.account_circle_outlined),
                        title: const Text('Аккаунт'),
                        trailing: DropdownButton<String>(
                          value: relayAccountId,
                          underline: const SizedBox.shrink(),
                          items: [
                            for (final account in app.data.relayAccounts)
                              DropdownMenuItem(
                                value: account.id,
                                child: Text(account.username),
                              ),
                          ],
                          onChanged: _busy
                              ? null
                              : (value) {
                                  if (value == null) return;
                                  final account = app.data.relayAccounts
                                      .firstWhere((item) => item.id == value);
                                  app.relaySync.selectAccount(account);
                                },
                        ),
                      ),
                    ListTile(
                      leading: Icon(
                        app.relaySync.syncing
                            ? Icons.sync_rounded
                            : Icons.cloud_done_rounded,
                      ),
                      title: Text(app.relaySync.statusText),
                      subtitle: Text(
                        app.relaySync.error ??
                            [
                              if (app.relaySync.lastSync != null)
                                'последняя: ${_time(app.relaySync.lastSync!)}',
                              if (app.relaySync.usageBytes > 0)
                                'вложения: ${_size(app.relaySync.usageBytes)}',
                            ].join(' · '),
                      ),
                      trailing: FilledButton.tonalIcon(
                        onPressed: !_busy && !app.relaySync.syncing
                            ? _relaySyncNow
                            : null,
                        icon: const Icon(Icons.sync_rounded, size: 18),
                        label: const Text('Сейчас'),
                      ),
                    ),
                    if (app.relaySync.waitingForKey)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Text(
                          'Ключ ещё не пришёл. Откройте LM Chat на другом '
                          'устройстве этого аккаунта — оно передаст ключ '
                          'автоматически.',
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    if (app.relaySync.devices.isNotEmpty) ...[
                      const Divider(height: 1),
                      for (final device in app.relaySync.devices)
                        ListTile(
                          dense: true,
                          leading: CircleAvatar(
                            radius: 15,
                            child: Text(
                              device.name.isEmpty
                                  ? '?'
                                  : device.name.substring(0, 1).toUpperCase(),
                            ),
                          ),
                          title: Text(
                            device.id == app.relaySync.deviceId
                                ? '${device.name} · это устройство'
                                : device.name,
                          ),
                          subtitle: Text(
                            [
                              syncShortId(device.id),
                              if (device.revoked)
                                'отключено'
                              else if (device.hasKey)
                                'ключ есть'
                              else
                                'ожидает ключ',
                            ].join(' · '),
                          ),
                          trailing:
                              !device.revoked &&
                                  device.id != app.relaySync.deviceId
                              ? IconButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _removeRelayDevice(device),
                                  icon: const Icon(
                                    Icons.link_off_rounded,
                                    size: 18,
                                  ),
                                  tooltip: 'Отключить',
                                )
                              : null,
                        ),
                    ],
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          TextButton.icon(
                            onPressed: _showRecoveryKey,
                            icon: const Icon(Icons.key_rounded, size: 18),
                            label: const Text('Ключ восстановления'),
                          ),
                          TextButton.icon(
                            onPressed: _restoreKey,
                            icon: const Icon(Icons.keyboard_rounded, size: 18),
                            label: const Text('Ввести ключ'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Что синхронизируется',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'По локальной сети: чаты и серверы без токенов. '
                      'Через relay: чаты, вложения и удаления в '
                      'зашифрованном виде.',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Оба приложения должны быть открыты в одной сети. '
                      'При первом сопряжении сравните 8 цифр на двух экранах.',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _time(DateTime value) {
    final local = value.toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${two(local.day)}.${two(local.month)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  String _size(int bytes) {
    if (bytes < 1024) return '$bytes Б';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} КБ';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';
  }

  Future<void> _relaySetEnabled(bool value) async {
    setState(() => _busy = true);
    try {
      await _relay.setEnabled(value);
    } catch (error) {
      _snack('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _relaySyncNow() async {
    await _relay.syncNow();
  }

  Future<void> _showRecoveryKey() async {
    final key = await _relay.recoveryKey();
    if (!mounted) return;
    if (key == null || key.isEmpty) {
      _snack('Ключ ещё не создан');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ключ восстановления'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Сохраните ключ в надёжном месте. Он нужен, если все '
              'устройства потеряны.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            SelectableText(
              key,
              style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
  }

  Future<void> _restoreKey() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ввести ключ'),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            hintText: 'Вставьте ключ восстановления',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || value.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      await _relay.restoreKey(value);
    } catch (error) {
      _snack('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeRelayDevice(RelaySyncDevice device) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Отключить устройство?'),
        content: Text(
          L10n.tf(
            '«{name}» больше не будет получать новые ключи и чаты. '
            'Уже скачанная копия останется на устройстве.',
            {'name': device.name},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Отключить устройство'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await _relay.revokeDevice(device.id);
    } catch (error) {
      _snack('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
