import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/secret_store.dart';
import 'package:lm_chat/sync/relay_sync.dart';
import 'package:lm_chat/sync/store.dart';

class _FakeSyncServer {
  _FakeSyncServer(this.server) {
    server.listen(_handle);
  }

  final HttpServer server;
  final Map<String, Map<String, dynamic>> devices = {};
  final Map<String, List<Map<String, dynamic>>> envelopes = {};
  final Map<String, Map<String, dynamic>> records = {};
  final Map<String, Uint8List> blobs = {};
  int seq = 0;

  String get url => 'http://127.0.0.1:${server.port}';

  Future<void> close() => server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.contentType = ContentType.json;
    if (request.headers.value('authorization') != 'Bearer token') {
      response.statusCode = HttpStatus.unauthorized;
      response.write(jsonEncode({'error': 'unauthorized'}));
      await response.close();
      return;
    }
    final path = request.uri.path;
    if (request.method == 'POST' && path == '/api/sync/devices') {
      final body = await _body(request);
      final id = body['device_id'] as String;
      devices[id] = {
        'id': id,
        'name': body['name'],
        'public_key': body['public_key'],
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'last_seen_at': DateTime.now().millisecondsSinceEpoch,
        'revoked': false,
        'has_key': envelopes[id]?.isNotEmpty == true,
      };
      response.write(jsonEncode({'ok': true, 'device': devices[id]}));
    } else if (request.method == 'GET' && path == '/api/sync/devices') {
      response.write(
        jsonEncode({
          'ok': true,
          'devices': devices.values
              .map(
                (device) => {
                  ...device,
                  'has_key': envelopes[device['id']]?.isNotEmpty == true,
                },
              )
              .toList(),
        }),
      );
    } else if (request.method == 'GET' && path == '/api/sync/key') {
      final target = request.uri.queryParameters['device'] ?? '';
      response.write(
        jsonEncode({'ok': true, 'envelopes': envelopes[target] ?? const []}),
      );
    } else if (request.method == 'POST' && path == '/api/sync/key') {
      final body = await _body(request);
      final target = body['target_device_id'] as String;
      envelopes.putIfAbsent(target, () => []).add({
        'sender_device_id': body['sender_device_id'],
        'epoch': body['epoch'],
        'wrapped_key': body['wrapped_key'],
        'created_at': DateTime.now().millisecondsSinceEpoch,
      });
      response.write(jsonEncode({'ok': true}));
    } else if (request.method == 'GET' && path == '/api/sync/changes') {
      final since =
          int.tryParse(request.uri.queryParameters['since'] ?? '0') ?? 0;
      final changed =
          records.values
              .where((record) => (record['seq'] as int) > since)
              .toList()
            ..sort((a, b) => (a['seq'] as int).compareTo(b['seq'] as int));
      response.write(
        jsonEncode({
          'ok': true,
          'records': changed,
          'next': changed.isEmpty ? since : changed.last['seq'],
        }),
      );
    } else if (request.method == 'POST' && path == '/api/sync/changes') {
      final body = await _body(request);
      for (final item in (body['records'] as List)) {
        final map = Map<String, dynamic>.from(item as Map);
        seq++;
        map['seq'] = seq;
        records['${map['chat_id']}|${map['device_id']}'] = map;
      }
      response.write(jsonEncode({'ok': true, 'next': seq}));
    } else if (path.startsWith('/api/sync/blobs/')) {
      final id = path.substring('/api/sync/blobs/'.length);
      if (request.method == 'PUT') {
        final bytes = await _bytes(request);
        blobs[id] = bytes;
        response.statusCode = HttpStatus.created;
        response.write(jsonEncode({'ok': true, 'size': bytes.length}));
      } else {
        final data = blobs[id];
        if (data == null) {
          response.statusCode = HttpStatus.notFound;
          response.write(jsonEncode({'error': 'not found'}));
        } else {
          response.headers.contentType = ContentType.binary;
          response.add(data);
        }
      }
    } else if (request.method == 'GET' && path == '/api/sync/status') {
      response.write(
        jsonEncode({
          'ok': true,
          'usage': {'blobs': blobs.length, 'bytes': 0},
        }),
      );
    } else {
      response.statusCode = HttpStatus.notFound;
      response.write(jsonEncode({'error': 'not found'}));
    }
    await response.close();
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    final text = await utf8.decoder.bind(request).join();
    return Map<String, dynamic>.from(jsonDecode(text) as Map);
  }

  Future<Uint8List> _bytes(HttpRequest request) async {
    final builder = BytesBuilder();
    await for (final chunk in request) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }
}

Future<SyncStore> _newStore(Directory dir) async {
  final store = SyncStore(
    directory: () async => dir,
    secretStore: MemorySecretStore(),
  );
  await store.load();
  await store.ensureIdentity();
  return store;
}

Future<RelayChatSync> _newClient(
  SyncStore store,
  AppData data,
  String accountUrl,
  String localAccountId, {
  String userId = 'u-alice',
}) async {
  final client = RelayChatSync(
    store: store,
    data: () => data,
    busyChatIds: () => const {},
    account: () => RelayAccount(
      id: localAccountId,
      url: accountUrl,
      username: 'alice',
      userId: userId,
    ),
    accessToken: (_) async => 'token',
    onMerged: () async {},
    onChatRemoved: (_) {},
  );
  await store.saveRelay();
  return client;
}

void main() {
  test('two devices exchange a chat and an attachment through relay', () async {
    final server = _FakeSyncServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    final root = await Directory.systemTemp.createTemp('lm_chat_sync_test');
    addTearDown(() async {
      await server.close();
      await root.delete(recursive: true);
    });

    final serverA = await _newStore(Directory('${root.path}/a'));
    final serverB = await _newStore(Directory('${root.path}/b'));

    final attachmentBytes = Uint8List.fromList(List.generate(64, (i) => i));
    final dataA = AppData(
      servers: [
        ServerConfig(
          id: 'server-1',
          name: 'PC',
          baseUrl: 'http://192.168.1.10:1234',
        ),
      ],
      chats: [
        ChatSession(
          id: 'chat-1',
          title: 'Проверка',
          serverId: 'server-1',
          messages: [
            ChatMessage(
              id: 'message-1',
              role: 'user',
              content: 'Привет',
              attachments: [
                ChatAttachment(
                  id: 'attachment-1',
                  mimeType: 'image/png',
                  data: base64Encode(attachmentBytes),
                ),
              ],
            ),
          ],
        ),
      ],
      activeServerId: 'server-1',
    );
    final dataB = AppData();

    final clientA = await _newClient(serverA, dataA, server.url, 'acc-a');
    final clientB = await _newClient(
      serverB,
      dataB,
      server.url,
      'acc-b',
      userId: '',
    );
    addTearDown(() {
      clientA.dispose();
      clientB.dispose();
    });

    serverA.relay
      ..enabled = true
      ..accountId = 'acc-a';
    await serverA.saveRelay();
    serverB.relay
      ..enabled = true
      ..accountId = 'acc-b';
    await serverB.saveRelay();

    await clientA.syncNow();
    expect(serverA.relay.cursor, greaterThan(0));
    expect(server.devices.length, 1);

    await clientB.syncNow();
    expect(clientB.waitingForKey, isTrue);

    // The first device notices the new installation and grants the key.
    await clientA.syncNow();
    await clientB.syncNow();

    expect(dataB.chats, hasLength(1));
    final chat = dataB.chats.first;
    expect(chat.title, 'Проверка');
    expect(chat.messages, hasLength(1));
    expect(chat.messages.first.content, 'Привет');
    expect(chat.messages.first.attachments, hasLength(1));
    expect(
      base64Decode(chat.messages.first.attachments.first.data),
      attachmentBytes,
    );
    expect(clientB.waitingForKey, isFalse);
    expect(server.blobs, hasLength(1));
    expect(
      server.records.values.first['ciphertext'],
      isNot(contains('Привет')),
    );

    // A new message from the second device reaches the first one.
    chat.messages.add(
      ChatMessage(id: 'message-2', role: 'assistant', content: 'Ответ'),
    );
    chat.updatedAt = DateTime.now();
    await clientB.syncNow();
    await clientA.syncNow();
    expect(dataA.chats.first.messages, hasLength(2));
    expect(dataA.chats.first.messages.last.content, 'Ответ');

    // Deleting the chat on one device removes it on the other.
    dataA.chats.clear();
    await clientA.syncNow();
    await clientB.syncNow();
    expect(dataB.chats, isEmpty);
  });
}
