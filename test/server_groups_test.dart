import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/screens/settings_screen.dart';
import 'package:provider/provider.dart';

void main() {
  test('visible servers are grouped by relay account', () {
    final state = AppState();
    addTearDown(state.dispose);
    state.data.relayAccounts.addAll([
      const RelayAccount(id: 'a', url: 'https://a.example', username: 'alice'),
      const RelayAccount(
        id: 'b',
        url: 'https://b.example',
        username: 'bob',
        displayName: 'Bob Work',
      ),
      const RelayAccount(
        id: 'empty',
        url: 'https://empty.example',
        username: 'nobody',
      ),
    ]);
    state.data.servers.addAll([
      ServerConfig(
        id: 's1',
        name: 'Alice PC',
        baseUrl: 'http://192.168.1.50:1234',
        relayAccountId: 'a',
      ),
      ServerConfig(
        id: 's2',
        name: 'External',
        baseUrl: 'https://api.example.com',
        protocol: ServerProtocol.openAiChat,
      ),
      ServerConfig(
        id: 's3',
        name: 'Bob PC',
        baseUrl: 'http://192.168.1.51:1234',
        relayAccountId: 'b',
      ),
      ServerConfig(
        id: 's4',
        name: 'Lost PC',
        baseUrl: 'http://192.168.1.52:1234',
        relayAccountId: 'a',
        relayAccessLost: true,
      ),
      ServerConfig(
        id: 's5',
        name: 'Ghost PC',
        baseUrl: 'http://192.168.1.53:1234',
        relayAccountId: 'missing',
      ),
    ]);

    final groups = state.serverGroups;

    expect(groups, hasLength(3));
    expect(groups[0].account?.id, 'a');
    expect(groups[0].servers.map((server) => server.id), ['s1']);
    expect(groups[1].account?.id, 'b');
    expect(groups[1].title, 'Bob Work');
    expect(groups[1].servers.map((server) => server.id), ['s3']);
    expect(groups[2].account, isNull);
    expect(groups[2].title, 'Без аккаунта relay');
    expect(groups[2].servers.map((server) => server.id), ['s2', 's5']);
  });

  testWidgets('settings screen shows relay account group headers', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = AppState();
    addTearDown(state.dispose);
    state.data.relayAccounts.add(
      const RelayAccount(
        id: 'a',
        url: 'https://lm.example.com',
        username: 'alice',
      ),
    );
    state.data.servers.addAll([
      ServerConfig(
        id: 'linked',
        name: 'Alice PC',
        baseUrl: 'http://192.168.1.50:1234',
        relayAccountId: 'a',
      ),
      ServerConfig(
        id: 'manual',
        name: 'Manual PC',
        baseUrl: 'http://192.168.1.51:1234',
      ),
    ]);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('alice'), findsNWidgets(2));
    expect(find.text('https://lm.example.com'), findsOneWidget);
    expect(find.text('Без аккаунта relay'), findsOneWidget);
    expect(find.text('Alice PC'), findsOneWidget);
    expect(find.text('Manual PC'), findsOneWidget);
  });
}
