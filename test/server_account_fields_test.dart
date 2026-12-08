import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/widgets/server_edit_dialog.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('account-linked server hides manual relay fields', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = AppState();
    addTearDown(state.dispose);
    state.data.relayAccounts.add(
      const RelayAccount(
        id: 'account-1',
        url: 'https://lm.spe4naz.online',
        username: 'admin',
      ),
    );
    final server = ServerConfig(
      id: 'server',
      name: 'Мой ПК',
      baseUrl: 'http://192.168.1.50:1234',
      relayUrl: 'https://lm.spe4naz.online',
      relayDevice: 'home-pc',
      relayToken: 'legacy-token',
      relayAccountId: 'account-1',
      connectionMode: ServerConnectionMode.mixed,
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showDialog<ServerConfig>(
                    context: context,
                    builder: (_) => ServerEditDialog(server: server),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Адрес relay'), findsNothing);
    expect(find.text('ID устройства'), findsNothing);
    expect(find.text('Токен relay'), findsNothing);
    expect(find.textContaining('E2E включён всегда'), findsNothing);
    expect(find.text('admin'), findsOneWidget);
    expect(find.text('home-pc'), findsOneWidget);
    expect(find.textContaining('обновляются автоматически'), findsOneWidget);
  });

  testWidgets('manual relay server still shows editable fields', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final server = ServerConfig(
      id: 'server',
      name: 'Relay',
      baseUrl: 'http://192.168.1.50:1234',
      relayUrl: 'https://lm.example.com',
      relayDevice: 'home-pc',
      relayToken: 'manual-token',
      connectionMode: ServerConnectionMode.relay,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showDialog<ServerConfig>(
                  context: context,
                  builder: (_) => ServerEditDialog(server: server),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Адрес relay'), findsOneWidget);
    expect(find.text('ID устройства'), findsOneWidget);
    expect(find.text('Токен relay'), findsOneWidget);
    expect(find.textContaining('E2E включён всегда'), findsOneWidget);
    expect(find.text('Публичный ключ устройства'), findsOneWidget);
  });
}
