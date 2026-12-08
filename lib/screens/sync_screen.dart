import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../l10n_text.dart';
import '../sync/crypto.dart';
import '../sync/models.dart';
import '../sync/relay_sync.dart';
import '../sync/service.dart';
import '../widgets/relay_account_dialog.dart';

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

  Future<void> _refreshAll() async {
    if (_relay.enabled) {
      await _relay.syncNow();
    }
    if (_sync.enabled) {
      try {
        await _sync.syncNow();
      } catch (_) {
        // The sync service reports its own errors.
      }
    }
  }

  Future<void> _addRelayAccount() async {
    final result = await showRelayAccountDialog(context);
    if (!mounted || result == null || !result.ok) return;
    final account = result.account;
    if (account == null) return;
    await _relay.selectAccount(account);
    await _relay.setEnabled(true);
    if (mounted) _snack('Relay-аккаунт подключён');
  }

  _StatusInfo _relayStatus(RelayChatSync relay, ColorScheme scheme) {
    if (!relay.enabled) {
      return _StatusInfo('Выключена', scheme.outline, Icons.cloud_off_rounded);
    }
    if (relay.error != null) {
      return _StatusInfo('Ошибка', scheme.error, Icons.error_outline_rounded);
    }
    if (relay.syncing) {
      return _StatusInfo('Синхронизация…', scheme.primary, Icons.sync_rounded);
    }
    if (relay.waitingForKey) {
      return _StatusInfo(
        'Ожидание ключа',
        scheme.tertiary,
        Icons.key_off_rounded,
      );
    }
    if (relay.lastSync != null) {
      return _StatusInfo(
        'Синхронизировано',
        scheme.primary,
        Icons.cloud_done_rounded,
      );
    }
    return _StatusInfo('Готово', scheme.primary, Icons.cloud_queue_rounded);
  }

  String _relativeTime(DateTime value) {
    final local = value.toLocal();
    final diff = DateTime.now().difference(local);
    if (diff.inSeconds < 45) return 'только что';
    if (diff.inMinutes < 60) return '${diff.inMinutes} мин назад';
    if (diff.inHours < 24) return '${diff.inHours} ч назад';
    if (diff.inDays == 1) return 'вчера';
    if (diff.inDays < 7) return '${diff.inDays} дн назад';
    return _time(local);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final sync = app.sync;
    final relay = app.relaySync;
    final accounts = app.data.relayAccounts;
    final account = accounts.isEmpty
        ? null
        : accounts.firstWhere(
            (item) => item.id == relay.accountId,
            orElse: () => accounts.first,
          );
    final scheme = Theme.of(context).colorScheme;
    final status = _relayStatus(relay, scheme);

    return Scaffold(
      appBar: AppBar(title: const Text('Синхронизация')),
      body: AnimatedBuilder(
        animation: Listenable.merge([sync, relay]),
        builder: (context, _) => RefreshIndicator(
          onRefresh: _refreshAll,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: scheme.primaryContainer.withValues(
                                alpha: 0.55,
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              Icons.cloud_sync_rounded,
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Синхронизация чатов',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'E2E между устройствами аккаунта',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: relay.enabled,
                            onChanged: accounts.isEmpty || _busy
                                ? null
                                : _relaySetEnabled,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          _StatusChip(
                            label: status.label,
                            color: status.color,
                            icon: status.icon,
                            spinning: relay.syncing,
                          ),
                          const Spacer(),
                          if (relay.enabled && relay.lastSync != null)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'обновлено',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                                Text(
                                  ' ${_relativeTime(relay.lastSync!)}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                      if (account != null) ...[
                        const SizedBox(height: 4),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.person_outline_rounded),
                          title: Text(
                            account.displayName.isNotEmpty
                                ? account.displayName
                                : account.username,
                          ),
                          subtitle: Text(account.normalizedUrl),
                          trailing: accounts.length > 1
                              ? DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    value: account.id,
                                    isDense: true,
                                    items: [
                                      for (final item in accounts)
                                        DropdownMenuItem(
                                          value: item.id,
                                          child: Text(item.username),
                                        ),
                                    ],
                                    onChanged: _busy
                                        ? null
                                        : (value) {
                                            if (value == null) return;
                                            final selected = accounts
                                                .firstWhere(
                                                  (item) => item.id == value,
                                                );
                                            unawaited(
                                              _relay.selectAccount(selected),
                                            );
                                          },
                                  ),
                                )
                              : Icon(
                                  Icons.verified_rounded,
                                  color: scheme.primary,
                                ),
                        ),
                      ],
                      if (relay.enabled) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            _MetaText(
                              icon: Icons.devices_rounded,
                              text: L10n.tf('Устройств: {count}', {
                                'count': '${relay.devices.length}',
                              }),
                            ),
                            const _MetaText(
                              icon: Icons.lock_outline_rounded,
                              text: 'E2E',
                            ),
                            if (relay.usageBytes > 0)
                              _MetaText(
                                icon: Icons.attach_file_rounded,
                                text: _size(relay.usageBytes),
                              ),
                          ],
                        ),
                        if (relay.error != null) ...[
                          const SizedBox(height: 4),
                          _ErrorBanner(
                            message: relay.error!,
                            onRetry: _busy || relay.syncing
                                ? null
                                : _relaySyncNow,
                          ),
                        ],
                        if (relay.waitingForKey) ...[
                          const SizedBox(height: 8),
                          _HintBox(
                            icon: Icons.key_off_rounded,
                            text:
                                'Ключ ещё не пришёл. Откройте Lumen Bridge на '
                                'другом устройстве этого аккаунта — оно '
                                'передаст ключ автоматически.',
                            color: scheme.tertiary,
                            background: scheme.tertiaryContainer,
                          ),
                        ],
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _busy || relay.syncing
                              ? null
                              : _relaySyncNow,
                          icon: relay.syncing
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.sync_rounded, size: 18),
                          label: Text(
                            relay.syncing
                                ? 'Синхронизация…'
                                : 'Синхронизировать',
                          ),
                        ),
                      ] else ...[
                        const SizedBox(height: 8),
                        Text(
                          accounts.isEmpty
                              ? 'Добавьте relay-аккаунт, чтобы '
                                    'синхронизировать чаты и вложения между '
                                    'устройствами.'
                              : 'Включите синхронизацию, чтобы чаты и '
                                    'вложения появлялись на других '
                                    'устройствах аккаунта.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        if (accounts.isEmpty) ...[
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: _busy ? null : _addRelayAccount,
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Добавить relay-аккаунт'),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _CardHeader(
                      icon: Icons.devices_rounded,
                      title: 'Устройства',
                      trailing: '${relay.devices.length}',
                    ),
                    if (relay.devices.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        child: Text(
                          relay.enabled
                              ? 'Пока нет других устройств. Войдите в тот '
                                    'же relay-аккаунт на втором устройстве и '
                                    'включите синхронизацию — ключ придёт '
                                    'автоматически.'
                              : 'Включите синхронизацию через relay, чтобы '
                                    'увидеть устройства аккаунта.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    else
                      for (final device in relay.devices)
                        ListTile(
                          leading: CircleAvatar(
                            radius: 16,
                            child: Text(
                              device.name.isEmpty
                                  ? '?'
                                  : device.name.substring(0, 1).toUpperCase(),
                            ),
                          ),
                          title: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  device.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (device.id == relay.deviceId) ...[
                                const SizedBox(width: 6),
                                const _TinyBadge(label: 'это устройство'),
                              ],
                            ],
                          ),
                          subtitle: Text(
                            [
                              device.revoked
                                  ? 'Отключено'
                                  : device.hasKey
                                  ? 'Ключ есть'
                                  : 'Ожидает ключ',
                              if (device.lastSeenAt > 0)
                                'последняя активность: '
                                    '${_relativeTime(DateTime.fromMillisecondsSinceEpoch(device.lastSeenAt))}',
                            ].join(' · '),
                          ),
                          trailing:
                              !device.revoked && device.id != relay.deviceId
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
                    if (relay.enabled)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                        child: Text(
                          'Чтобы подключить ещё одно устройство: установите '
                          'Lumen Bridge, войдите в тот же relay-аккаунт и включите '
                          'синхронизацию.',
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
              Card(
                clipBehavior: Clip.antiAlias,
                child: ExpansionTile(
                  leading: const Icon(Icons.lock_outline_rounded),
                  title: const Text('Безопасность и ключи'),
                  subtitle: Text(
                    account == null
                        ? 'Доступно после добавления relay-аккаунта'
                        : 'Ключ восстановления и перенос на новое устройство',
                  ),
                  children: [
                    const Divider(height: 1),
                    ListTile(
                      enabled: account != null,
                      leading: const Icon(Icons.key_rounded),
                      title: const Text('Ключ восстановления'),
                      subtitle: const Text('Показать и скопировать'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: account == null ? null : _showRecoveryKey,
                    ),
                    ListTile(
                      enabled: account != null,
                      leading: const Icon(Icons.keyboard_rounded),
                      title: const Text('Ввести ключ'),
                      subtitle: const Text(
                        'Восстановить доступ без старого устройства',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: account == null ? null : _restoreKey,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Card(
                clipBehavior: Clip.antiAlias,
                child: ExpansionTile(
                  leading: const Icon(Icons.lan_rounded),
                  title: const Text('Локальная сеть'),
                  subtitle: Text(
                    sync.enabled
                        ? L10n.tf('Включена · устройств: {count}', {
                            'count': '${sync.pairedPeers.length}',
                          })
                        : 'Дополнительный способ без relay',
                  ),
                  children: [
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: const Icon(Icons.sync_rounded),
                      title: const Text('Синхронизация по локальной сети'),
                      subtitle: const Text(
                        'Чаты и серверы между устройствами в одной сети',
                      ),
                      value: sync.enabled,
                      onChanged: _busy ? null : _setEnabled,
                    ),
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
                    _CardHeader(
                      icon: Icons.devices_rounded,
                      title: 'Сопряжённые устройства',
                      trailing: '${sync.pairedPeers.length}',
                    ),
                    if (sync.pairedPeers.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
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
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Что синхронизируется',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 10),
                      const Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _InfoChip(
                            icon: Icons.chat_bubble_outline_rounded,
                            label: 'Чаты',
                          ),
                          _InfoChip(
                            icon: Icons.attach_file_rounded,
                            label: 'Вложения',
                          ),
                          _InfoChip(
                            icon: Icons.delete_outline_rounded,
                            label: 'Удаления',
                          ),
                          _InfoChip(
                            icon: Icons.lock_outline_rounded,
                            label: 'E2E',
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Relay хранит только шифротекст. Ключи не покидают '
                        'устройства в открытом виде. Локальная сеть '
                        'дополнительно переносит чаты и серверы без токенов.',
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
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: key));
              if (!context.mounted) return;
              Navigator.of(context).pop();
              _snack('Ключ скопирован');
            },
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('Скопировать'),
          ),
          FilledButton(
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

class _StatusInfo {
  const _StatusInfo(this.label, this.color, this.icon);

  final String label;
  final Color color;
  final IconData icon;
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.label,
    required this.color,
    required this.icon,
    this.spinning = false,
  });

  final String label;
  final Color color;
  final IconData icon;
  final bool spinning;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (spinning)
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2, color: color),
            )
          else
            Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaText extends StatelessWidget {
  const _MetaText({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: scheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _TinyBadge extends StatelessWidget {
  const _TinyBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: scheme.onPrimaryContainer,
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline_rounded, size: 18, color: scheme.error),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
          if (onRetry != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Повторить'),
              ),
            ),
        ],
      ),
    );
  }
}

class _HintBox extends StatelessWidget {
  const _HintBox({
    required this.icon,
    required this.text,
    required this.color,
    required this.background,
  });

  final IconData icon;
  final String text;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 12.5))),
        ],
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Chip(
      avatar: Icon(icon, size: 16, color: scheme.primary),
      label: Text(label),
      visualDensity: VisualDensity.compact,
      side: BorderSide(color: scheme.outlineVariant),
    );
  }
}

class _CardHeader extends StatelessWidget {
  const _CardHeader({required this.icon, required this.title, this.trailing});

  final IconData icon;
  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Row(
        children: [
          Icon(icon, size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          const Spacer(),
          if (trailing != null)
            Text(trailing!, style: TextStyle(color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}
