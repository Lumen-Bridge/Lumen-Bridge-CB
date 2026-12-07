// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../app_log.dart';
import '../models.dart';
import 'bundle.dart';
import 'crypto.dart';
import 'merge.dart';
import 'store.dart';

class RelaySyncDevice {
  RelaySyncDevice({
    required this.id,
    required this.name,
    required this.publicKey,
    required this.createdAt,
    required this.lastSeenAt,
    required this.revoked,
    required this.hasKey,
  });

  final String id;
  final String name;
  final Uint8List publicKey;
  final int createdAt;
  final int lastSeenAt;
  final bool revoked;
  final bool hasKey;

  factory RelaySyncDevice.fromJson(Map<String, dynamic> json) =>
      RelaySyncDevice(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? 'Устройство',
        publicKey: syncUnb64(json['public_key']?.toString() ?? ''),
        createdAt: (json['created_at'] as num?)?.toInt() ?? 0,
        lastSeenAt: (json['last_seen_at'] as num?)?.toInt() ?? 0,
        revoked: json['revoked'] == true,
        hasKey: json['has_key'] == true,
      );
}

class RelaySyncEnvelope {
  RelaySyncEnvelope({
    required this.senderDeviceId,
    required this.epoch,
    required this.wrappedKey,
    required this.createdAt,
  });

  final String senderDeviceId;
  final int epoch;
  final String wrappedKey;
  final int createdAt;

  factory RelaySyncEnvelope.fromJson(Map<String, dynamic> json) =>
      RelaySyncEnvelope(
        senderDeviceId: json['sender_device_id']?.toString() ?? '',
        epoch: (json['epoch'] as num?)?.toInt() ?? 1,
        wrappedKey: json['wrapped_key']?.toString() ?? '',
        createdAt: (json['created_at'] as num?)?.toInt() ?? 0,
      );
}

class RelaySyncRecord {
  RelaySyncRecord({
    required this.chatId,
    required this.deviceId,
    required this.revision,
    required this.deleted,
    required this.ciphertext,
    required this.seq,
  });

  final String chatId;
  final String deviceId;
  final int revision;
  final bool deleted;
  final Uint8List ciphertext;
  final int seq;
}

/// E2E chat sync through the relay account API.
///
/// The relay only stores ciphertext. The account key is created on the first
/// device and wrapped to other devices' X25519 keys by a device that already
/// has it.
class RelayChatSync extends ChangeNotifier {
  RelayChatSync({
    required SyncStore store,
    required AppData Function() data,
    required Set<String> Function() busyChatIds,
    required RelayAccount? Function() account,
    required Future<String?> Function(RelayAccount account) accessToken,
    required Future<void> Function() onMerged,
    required void Function(String chatId) onChatRemoved,
  }) : _store = store,
       _data = data,
       _busyChatIds = busyChatIds,
       _account = account,
       _accessToken = accessToken,
       _onMerged = onMerged,
       _onChatRemoved = onChatRemoved;

  final SyncStore _store;
  final AppData Function() _data;
  final Set<String> Function() _busyChatIds;
  final RelayAccount? Function() _account;
  final Future<String?> Function(RelayAccount account) _accessToken;
  final Future<void> Function() _onMerged;
  final void Function(String chatId) _onChatRemoved;

  final http.Client _client = http.Client();
  final Map<String, String> _blobData = {};
  final List<RelaySyncDevice> _devices = [];

  Timer? _debounce;
  Timer? _periodic;
  bool _syncing = false;
  bool _disposed = false;
  bool _waitingForKey = false;
  String _status = 'Выключено';
  String? _error;
  int _usageBlobs = 0;
  int _usageBytes = 0;

  bool get enabled => _store.relay.enabled;
  bool get syncing => _syncing;
  bool get waitingForKey => _waitingForKey;
  String get statusText => _status;
  String? get error => _error;
  DateTime? get lastSync => _store.relay.lastSync;
  int get usageBlobs => _usageBlobs;
  int get usageBytes => _usageBytes;
  List<RelaySyncDevice> get devices => List.unmodifiable(_devices);
  String get accountId => _store.relay.accountId;
  String get deviceId => _store.identity?.deviceId ?? '';

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _periodic?.cancel();
    _client.close();
    super.dispose();
  }

  Future<void> init() async {
    if (!enabled) {
      _status = 'Выключено';
      return;
    }
    _status = 'Готово к синхронизации';
    _startPeriodic();
    unawaited(syncNow(auto: true));
  }

  Future<void> setEnabled(bool value) async {
    if (value && _account() == null) {
      _error = 'Сначала добавьте relay-аккаунт';
      notifyListeners();
      return;
    }
    _store.relay.enabled = value;
    _store.relay.lastError = null;
    if (value) {
      _store.relay.accountId = _account()?.id ?? _store.relay.accountId;
      _status = 'Ожидание синхронизации';
      _startPeriodic();
    } else {
      _debounce?.cancel();
      _periodic?.cancel();
      _periodic = null;
      _status = 'Выключено';
    }
    await _store.saveRelay();
    notifyListeners();
    if (value) unawaited(syncNow(auto: true));
  }

  Future<void> selectAccount(RelayAccount account) async {
    if (_store.relay.accountId == account.id) return;
    _store.relay.accountId = account.id;
    _store.relay.cursor = 0;
    _store.relay.synced.clear();
    _store.relay.uploadedBlobs.clear();
    _store.relay.lastSync = null;
    _blobData.clear();
    _waitingForKey = false;
    await _store.saveRelay();
    notifyListeners();
    if (enabled) {
      _startPeriodic();
      unawaited(syncNow(auto: true));
    }
  }

  void _startPeriodic() {
    if (!enabled || _disposed) return;
    _periodic?.cancel();
    _periodic = Timer.periodic(const Duration(seconds: 60), (_) {
      if (!_disposed && !_syncing) unawaited(syncNow(auto: true));
    });
  }

  void onLocalChange() {
    if (!enabled || _syncing || _disposed) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 3), () {
      if (!_disposed) unawaited(syncNow(auto: true));
    });
  }

  void onResume() {
    if (enabled && !_syncing) {
      _startPeriodic();
      unawaited(syncNow(auto: true));
    }
  }

  void onPause() {
    _debounce?.cancel();
    _periodic?.cancel();
    _periodic = null;
  }

  Future<String?> recoveryKey() async {
    final account = _account();
    if (account == null) return null;
    final value = await _store.readRelayKey(account.id);
    if (value == null || value.isEmpty) return null;
    return value;
  }

  Future<void> restoreKey(String value) async {
    final account = _account();
    if (account == null) throw SyncException('Нет relay-аккаунта');
    final key = syncUnb64(value.trim());
    if (key.length != 32) {
      throw SyncException('Ключ восстановления повреждён');
    }
    await _store.writeRelayKey(account.id, base64Encode(key));
    _store.relay.cursor = 0;
    _store.relay.synced.clear();
    _store.relay.uploadedBlobs.clear();
    _blobData.clear();
    _waitingForKey = false;
    await _store.saveRelay();
    notifyListeners();
    await syncNow();
  }

  Future<void> revokeDevice(String id) async {
    final account = _account();
    if (account == null) return;
    final token = await _accessToken(account);
    if (token == null || token.isEmpty) return;
    final api = _Api(account.normalizedUrl, token, _client);
    try {
      await api.revokeDevice(id);
      await _refreshDevices(api);
      notifyListeners();
    } catch (error) {
      _error = error.toString();
      notifyListeners();
    }
  }

  Future<void> syncNow({bool auto = false}) async {
    if (!enabled || _syncing || _disposed) return;
    final account = _account();
    if (account == null) {
      _error = 'Нет relay-аккаунта';
      notifyListeners();
      return;
    }
    _syncing = true;
    _error = null;
    _waitingForKey = false;
    _status = 'Синхронизация…';
    notifyListeners();
    try {
      final token = await _accessToken(account);
      if (token == null || token.isEmpty) {
        throw SyncException('Не удалось получить токен relay');
      }
      final api = _Api(account.normalizedUrl, token, _client);
      final identity = await _store.ensureIdentity();
      await api.registerDevice(
        deviceId: identity.deviceId,
        name: identity.name,
        publicKey: base64Encode(await identity.publicKey()),
      );
      await _refreshDevices(api);

      final key = await _ensureKey(api, account, identity);
      if (key == null) {
        _status = 'Ожидание ключа от другого устройства';
        return;
      }
      _waitingForKey = false;
      await _grantPendingKeys(api, key, identity);
      await _pull(api, key, account);
      await _push(api, key, account, identity);
      _store.relay.lastSync = DateTime.now();
      _store.relay.lastError = null;
      await _store.saveRelay();
      _status = 'Синхронизировано';
    } catch (error) {
      _error = error.toString();
      _store.relay.lastError = error.toString();
      _status = 'Ошибка синхронизации';
      AppLog.instance.warning('Синхронизация через relay', detail: '$error');
      try {
        await _store.saveRelay();
      } catch (_) {}
    } finally {
      _syncing = false;
      if (_waitingForKey && !_disposed) {
        _debounce?.cancel();
        _debounce = Timer(const Duration(seconds: 15), () {
          if (!_disposed) unawaited(syncNow(auto: true));
        });
      }
      notifyListeners();
    }
  }

  Future<void> _refreshDevices(_Api api) async {
    final devices = await api.devices();
    _devices
      ..clear()
      ..addAll(devices);
    try {
      final usage = await api.usage();
      _usageBlobs = (usage['blobs'] as num?)?.toInt() ?? 0;
      _usageBytes = (usage['bytes'] as num?)?.toInt() ?? 0;
    } catch (_) {
      // Usage is informational.
    }
  }

  Future<Uint8List?> _ensureKey(
    _Api api,
    RelayAccount account,
    SyncIdentity identity,
  ) async {
    final stored = await _store.readRelayKey(account.id);
    if (stored != null && stored.isNotEmpty) {
      try {
        final key = syncUnb64(stored);
        if (key.length == 32) return key;
      } catch (_) {
        await _store.deleteRelayKey(account.id);
      }
    }

    _waitingForKey = true;
    final envelopes = await api.envelopes(identity.deviceId);
    for (final envelope in envelopes) {
      final sender = _devices
          .where((device) => device.id == envelope.senderDeviceId)
          .toList();
      if (sender.isEmpty) continue;
      final key = await _unwrapKey(
        envelope,
        identity,
        sender.first,
        identity.deviceId,
      );
      if (key != null) {
        await _store.writeRelayKey(account.id, base64Encode(key));
        return key;
      }
    }

    final hasOtherKey = _devices.any(
      (device) =>
          !device.revoked && device.id != identity.deviceId && device.hasKey,
    );
    if (hasOtherKey) return null;

    // First device: create the account key and publish a self-envelope so a
    // later device can see that a key exists.
    final key = syncRandomBytes(32);
    await _store.writeRelayKey(account.id, base64Encode(key));
    final wrapped = await _wrapKey(
      key,
      identity,
      identity.deviceId,
      identity.deviceId,
      1,
    );
    if (wrapped != null) {
      await api.saveEnvelope(
        targetDeviceId: identity.deviceId,
        senderDeviceId: identity.deviceId,
        epoch: 1,
        wrappedKey: wrapped,
      );
    }
    return key;
  }

  Future<void> _grantPendingKeys(
    _Api api,
    Uint8List key,
    SyncIdentity identity,
  ) async {
    var granted = false;
    for (final device in _devices) {
      if (device.revoked ||
          device.id == identity.deviceId ||
          device.hasKey ||
          device.publicKey.length != 32) {
        continue;
      }
      final wrapped = await _wrapKey(
        key,
        identity,
        identity.deviceId,
        device.id,
        1,
      );
      if (wrapped == null) continue;
      await api.saveEnvelope(
        targetDeviceId: device.id,
        senderDeviceId: identity.deviceId,
        epoch: 1,
        wrappedKey: wrapped,
      );
      granted = true;
    }
    if (granted) await _refreshDevices(api);
  }

  Future<String?> _wrapKey(
    Uint8List key,
    SyncIdentity identity,
    String senderId,
    String targetId,
    int epoch,
  ) async {
    final target = _devices.where((device) => device.id == targetId).toList();
    if (target.isEmpty || target.first.publicKey.length != 32) return null;
    final salt = syncRandomBytes(16);
    final shared = await syncDh(
      await identity.keyPair(),
      target.first.publicKey,
    );
    final wrap = await syncDerive(
      shared,
      salt,
      syncUtf8('lmsync-key|$senderId|$targetId|$epoch'),
      32,
    );
    final sealed = await SyncCipher.seal(
      wrap,
      key,
      syncUtf8('envelope|$senderId|$targetId|$epoch'),
    );
    return base64Encode(syncConcat([salt, sealed]));
  }

  Future<Uint8List?> _unwrapKey(
    RelaySyncEnvelope envelope,
    SyncIdentity identity,
    RelaySyncDevice sender,
    String targetId,
  ) async {
    try {
      final raw = syncUnb64(envelope.wrappedKey);
      if (raw.length < 16 + 28 || sender.publicKey.length != 32) return null;
      final salt = raw.sublist(0, 16);
      final sealed = raw.sublist(16);
      final shared = await syncDh(await identity.keyPair(), sender.publicKey);
      final wrap = await syncDerive(
        shared,
        salt,
        syncUtf8(
          'lmsync-key|${envelope.senderDeviceId}|$targetId|${envelope.epoch}',
        ),
        32,
      );
      final plain = await SyncCipher.open(
        wrap,
        sealed,
        syncUtf8(
          'envelope|${envelope.senderDeviceId}|$targetId|${envelope.epoch}',
        ),
      );
      return plain.length == 32 ? plain : null;
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> _recordKey(
    Uint8List accountKey,
    String scope,
    String chatId,
    String deviceId,
  ) => syncDerive(
    accountKey,
    Uint8List.fromList(
      crypto.sha256.convert(utf8.encode('chat|$scope|$chatId')).bytes,
    ),
    syncUtf8('record|$scope|$deviceId'),
    32,
  );

  Future<Uint8List> _blobKey(
    Uint8List accountKey,
    String scope,
    String blobId,
  ) => syncDerive(
    accountKey,
    Uint8List.fromList(crypto.sha256.convert(utf8.encode(blobId)).bytes),
    syncUtf8('blob|$scope'),
    32,
  );

  /// Stable account identifier shared by all devices of one relay account.
  ///
  /// [RelayAccount.id] is generated locally when the account is added, so two
  /// installations of the same account have different ids. Key derivation must
  /// use the server's account identity instead: the relay keeps usernames
  /// unique per origin (case-insensitive).
  String _accountScope(RelayAccount account) =>
      '${account.normalizedUrl}|${account.username.trim().toLowerCase()}';

  String _blobId(Uint8List accountKey, List<int> bytes) =>
      crypto.Hmac(crypto.sha256, accountKey).convert(bytes).toString();

  Future<void> _pull(_Api api, Uint8List key, RelayAccount account) async {
    var cursor = _store.relay.cursor;
    var batches = 0;
    while (batches < 20 && !_disposed) {
      final result = await api.changes(since: cursor, limit: 100);
      if (result.records.isEmpty) break;
      final busy = _busyChatIds();
      for (final record in result.records) {
        if (record.deviceId == _store.identity?.deviceId) continue;
        if (busy.contains(record.chatId)) return;
        if (record.deleted) {
          await _applyTombstone(record);
        } else {
          await _applyRecord(record, key, account);
        }
      }
      cursor = result.next;
      _store.relay.cursor = cursor;
      await _store.saveRelay();
      batches++;
      if (result.records.length < 100) break;
    }
  }

  Future<void> _applyRecord(
    RelaySyncRecord record,
    Uint8List key,
    RelayAccount account,
  ) async {
    final identity = await _store.ensureIdentity();
    final scope = _accountScope(account);
    final recordKey = await _recordKey(
      key,
      scope,
      record.chatId,
      record.deviceId,
    );
    final aad = syncUtf8(
      'record|$scope|${record.chatId}|${record.deviceId}|${record.revision}',
    );
    final plain = await SyncCipher.open(recordKey, record.ciphertext, aad);
    final decoded = jsonDecode(utf8.decode(plain));
    if (decoded is! Map) return;
    final map = Map<String, dynamic>.from(decoded);
    await _hydrateAttachments(map, key, account);

    final serverKey = map.remove('syncServerKey')?.toString() ?? '';
    if (serverKey.isNotEmpty) {
      for (final server in _data().servers) {
        if (_serverKey(server) == serverKey) {
          map['serverId'] = server.id;
          break;
        }
      }
    }
    // Validate before merging.
    ChatSession.fromJson(map);
    final remote = SyncBundle(
      deviceId: record.deviceId,
      deviceName: record.deviceId,
      exportedAt: DateTime.now(),
      servers: const [],
      chats: [map],
    );
    final result = mergeSyncBundle(
      data: _data(),
      remote: remote,
      localDeviceId: identity.deviceId,
      busyChatIds: _busyChatIds(),
    );
    if (result.changed) {
      final chat = _data().chats
          .where((item) => item.id == record.chatId)
          .toList();
      if (chat.isNotEmpty) {
        _store.relay.synced[record.chatId] =
            chat.first.updatedAt.millisecondsSinceEpoch;
      }
      await _onMerged();
    }
  }

  String? _findLocalAttachmentData(
    String chatId,
    String messageId,
    String attachmentId,
  ) {
    for (final chat in _data().chats) {
      if (chat.id != chatId) continue;
      for (final message in chat.messages) {
        if (message.id != messageId) continue;
        for (final attachment in message.attachments) {
          if (attachment.id == attachmentId && attachment.data.isNotEmpty) {
            return attachment.data;
          }
        }
      }
    }
    return null;
  }

  Future<void> _hydrateAttachments(
    Map<String, dynamic> chat,
    Uint8List key,
    RelayAccount account,
  ) async {
    final messages = chat['messages'];
    if (messages is! List) return;
    final scope = _accountScope(account);
    for (final message in messages) {
      if (message is! Map) continue;
      final attachments = message['attachments'];
      if (attachments is! List) continue;
      for (final attachment in attachments) {
        if (attachment is! Map) continue;
        final blobId = attachment['syncBlob']?.toString() ?? '';
        if (blobId.isEmpty) continue;
        try {
          var data = _findLocalAttachmentData(
            chat['id']?.toString() ?? '',
            message['id']?.toString() ?? '',
            attachment['id']?.toString() ?? '',
          );
          data ??= _blobData[blobId];
          if (data != null) _blobData[blobId] = data;
          if (data == null) {
            final ciphertext = await _Api(
              account.normalizedUrl,
              '',
              _client,
            ).getBlob(blobId, token: await _token(account));
            final blobKey = await _blobKey(key, scope, blobId);
            final plain = await SyncCipher.open(
              blobKey,
              ciphertext,
              syncUtf8('blob|$scope|$blobId'),
            );
            data = base64Encode(plain);
            _blobData[blobId] = data;
          }
          _store.relay.uploadedBlobs.add(blobId);
          attachment['data'] = data;
        } catch (_) {
          attachment['data'] = '';
        }
        attachment.remove('syncBlob');
      }
    }
  }

  Future<void> _applyTombstone(RelaySyncRecord record) async {
    final chats = _data().chats;
    final index = chats.indexWhere((chat) => chat.id == record.chatId);
    if (index < 0) {
      _store.relay.synced.remove(record.chatId);
      return;
    }
    final chat = chats[index];
    if (chat.updatedAt.millisecondsSinceEpoch > record.revision) {
      // The local chat has newer content; keep it and let the next push win.
      _store.relay.synced[record.chatId] = 0;
      return;
    }
    chats.removeAt(index);
    _store.relay.synced.remove(record.chatId);
    _onChatRemoved(record.chatId);
    await _onMerged();
  }

  Future<void> _push(
    _Api api,
    Uint8List key,
    RelayAccount account,
    SyncIdentity identity,
  ) async {
    final busy = _busyChatIds();
    final scope = _accountScope(account);
    final existing = <String>{};
    final records = <Map<String, dynamic>>[];
    final updates = <String, int>{};
    final deletions = <String>[];
    for (final chat in _data().chats) {
      existing.add(chat.id);
      if (busy.contains(chat.id)) continue;
      if (chat.messages.any((message) => message.hasPendingJob)) continue;
      final updated = chat.updatedAt.millisecondsSinceEpoch;
      final previous = _store.relay.synced[chat.id] ?? 0;
      if (updated <= previous) continue;
      final revision = updated > previous ? updated : previous + 1;
      final payload = await _prepareChat(chat, key, account);
      final recordKey = await _recordKey(
        key,
        scope,
        chat.id,
        identity.deviceId,
      );
      final aad = syncUtf8(
        'record|$scope|${chat.id}|${identity.deviceId}|$revision',
      );
      final sealed = await SyncCipher.seal(
        recordKey,
        utf8.encode(jsonEncode(payload)),
        aad,
      );
      records.add({
        'chat_id': chat.id,
        'device_id': identity.deviceId,
        'revision': revision,
        'deleted': false,
        'ciphertext': base64Encode(sealed),
      });
      updates[chat.id] = revision;
      if (records.length >= 50) {
        await _sendRecords(api, records);
        records.clear();
      }
    }

    for (final chatId in _store.relay.synced.keys.toList()) {
      if (existing.contains(chatId)) continue;
      records.add({
        'chat_id': chatId,
        'device_id': identity.deviceId,
        'revision': DateTime.now().millisecondsSinceEpoch,
        'deleted': true,
        'ciphertext': '',
      });
      deletions.add(chatId);
      if (records.length >= 50) {
        await _sendRecords(api, records);
        records.clear();
      }
    }
    if (records.isNotEmpty) await _sendRecords(api, records);
    _store.relay.synced.addAll(updates);
    for (final chatId in deletions) {
      _store.relay.synced.remove(chatId);
    }
    await _store.saveRelay();
  }

  Future<void> _sendRecords(
    _Api api,
    List<Map<String, dynamic>> records,
  ) async {
    final next = await api.saveChanges(records);
    if (next > _store.relay.cursor) _store.relay.cursor = next;
  }

  Future<Map<String, dynamic>> _prepareChat(
    ChatSession chat,
    Uint8List key,
    RelayAccount account,
  ) async {
    final scope = _accountScope(account);
    final map = SyncBundle.chatToJson(chat);
    map['syncServerKey'] = _serverKeyForChat(chat);
    final messages = map['messages'];
    if (messages is List) {
      for (final message in messages) {
        if (message is! Map) continue;
        final attachments = message['attachments'];
        if (attachments is! List) continue;
        for (final attachment in attachments) {
          if (attachment is! Map) continue;
          final data = attachment['data']?.toString() ?? '';
          if (data.isEmpty) continue;
          final bytes = Uint8List.fromList(base64Decode(data));
          final blobId = _blobId(key, bytes);
          if (!_store.relay.uploadedBlobs.contains(blobId)) {
            final blobKey = await _blobKey(key, scope, blobId);
            final sealed = await SyncCipher.seal(
              blobKey,
              bytes,
              syncUtf8('blob|$scope|$blobId'),
            );
            await _Api(
              account.normalizedUrl,
              '',
              _client,
            ).putBlob(blobId, sealed, token: await _token(account));
            _store.relay.uploadedBlobs.add(blobId);
          }
          attachment['syncBlob'] = blobId;
          attachment['data'] = '';
        }
      }
    }
    return map;
  }

  String _serverKeyForChat(ChatSession chat) {
    for (final server in _data().servers) {
      if (server.id == chat.serverId) return _serverKey(server);
    }
    return '';
  }

  String _serverKey(ServerConfig server) {
    if (server.relayDevice.trim().isNotEmpty) {
      return 'relay:${server.normalizedRelay}:${server.relayDevice.trim()}';
    }
    return 'base:${server.normalizedBase.toLowerCase()}';
  }

  Future<String> _token(RelayAccount account) async {
    final token = await _accessToken(account);
    if (token == null || token.isEmpty) {
      throw SyncException('Нет токена relay');
    }
    return token;
  }
}

class _Changes {
  const _Changes(this.records, this.next);
  final List<RelaySyncRecord> records;
  final int next;
}

class _Api {
  _Api(this.baseUrl, this.token, this.client);

  final String baseUrl;
  final String token;
  final http.Client client;
  static const Duration _timeout = Duration(seconds: 30);

  Uri _uri(String path) => Uri.parse('$baseUrl/api/sync/$path');
  Map<String, String> get _headers => {
    'Authorization': 'Bearer $token',
    'Content-Type': 'application/json',
  };

  Future<Map<String, dynamic>> _json(http.Response response) async {
    Map<String, dynamic> json = const {};
    if (response.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) json = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        json['error']?.toString() ?? 'HTTP ${response.statusCode}',
      );
    }
    return json;
  }

  Future<void> registerDevice({
    required String deviceId,
    required String name,
    required String publicKey,
  }) async {
    final response = await client
        .post(
          _uri('devices'),
          headers: _headers,
          body: jsonEncode({
            'device_id': deviceId,
            'name': name,
            'public_key': publicKey,
          }),
        )
        .timeout(_timeout);
    await _json(response);
  }

  Future<List<RelaySyncDevice>> devices() async {
    final response = await client
        .get(_uri('devices'), headers: _headers)
        .timeout(_timeout);
    final json = await _json(response);
    final list = json['devices'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((item) {
          try {
            return RelaySyncDevice.fromJson(Map<String, dynamic>.from(item));
          } catch (_) {
            return null;
          }
        })
        .whereType<RelaySyncDevice>()
        .toList();
  }

  Future<List<RelaySyncEnvelope>> envelopes(String deviceId) async {
    final response = await client
        .get(
          _uri('key?device=${Uri.encodeQueryComponent(deviceId)}'),
          headers: _headers,
        )
        .timeout(_timeout);
    final json = await _json(response);
    final list = json['envelopes'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map(
          (item) => RelaySyncEnvelope.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList();
  }

  Future<void> saveEnvelope({
    required String targetDeviceId,
    required String senderDeviceId,
    required int epoch,
    required String wrappedKey,
  }) async {
    final response = await client
        .post(
          _uri('key'),
          headers: _headers,
          body: jsonEncode({
            'target_device_id': targetDeviceId,
            'sender_device_id': senderDeviceId,
            'epoch': epoch,
            'wrapped_key': wrappedKey,
          }),
        )
        .timeout(_timeout);
    await _json(response);
  }

  Future<void> revokeDevice(String deviceId) async {
    final response = await client
        .post(
          _uri('devices/revoke'),
          headers: _headers,
          body: jsonEncode({'device_id': deviceId}),
        )
        .timeout(_timeout);
    await _json(response);
  }

  Future<_Changes> changes({required int since, required int limit}) async {
    final response = await client
        .get(_uri('changes?since=$since&limit=$limit'), headers: _headers)
        .timeout(_timeout);
    final json = await _json(response);
    final list = json['records'];
    final records = <RelaySyncRecord>[];
    if (list is List) {
      for (final item in list.whereType<Map>()) {
        final map = Map<String, dynamic>.from(item);
        try {
          records.add(
            RelaySyncRecord(
              chatId: map['chat_id']?.toString() ?? '',
              deviceId: map['device_id']?.toString() ?? '',
              revision: (map['revision'] as num?)?.toInt() ?? 0,
              deleted: map['deleted'] == true,
              ciphertext: syncUnb64(map['ciphertext']?.toString() ?? ''),
              seq: (map['seq'] as num?)?.toInt() ?? 0,
            ),
          );
        } catch (_) {
          // Skip a damaged record; the next full sync can retry it.
        }
      }
    }
    return _Changes(records, (json['next'] as num?)?.toInt() ?? since);
  }

  Future<int> saveChanges(List<Map<String, dynamic>> records) async {
    final response = await client
        .post(
          _uri('changes'),
          headers: _headers,
          body: jsonEncode({'records': records}),
        )
        .timeout(_timeout);
    final json = await _json(response);
    return (json['next'] as num?)?.toInt() ?? 0;
  }

  Future<void> putBlob(String id, List<int> data, {String? token}) async {
    final response = await client
        .put(
          _uri('blobs/$id'),
          headers: {
            'Authorization': 'Bearer ${token ?? this.token}',
            'Content-Type': 'application/octet-stream',
          },
          body: data,
        )
        .timeout(_timeout);
    await _json(response);
  }

  Future<Uint8List> getBlob(String id, {required String token}) async {
    final response = await client
        .get(_uri('blobs/$id'), headers: {'Authorization': 'Bearer $token'})
        .timeout(_timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException('HTTP ${response.statusCode}');
    }
    return response.bodyBytes;
  }

  Future<Map<String, dynamic>> usage() async {
    final response = await client
        .get(_uri('status'), headers: _headers)
        .timeout(_timeout);
    final json = await _json(response);
    final usage = json['usage'];
    return usage is Map ? Map<String, dynamic>.from(usage) : const {};
  }
}
