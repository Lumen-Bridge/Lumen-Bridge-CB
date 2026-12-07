import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/screens/sync_screen.dart';
import 'package:lm_chat/secret_store.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('sync screen shows relay-first empty state and LAN controls', (
    tester,
  ) async {
    final state = AppState(secretStore: MemorySecretStore());
    addTearDown(state.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const MaterialApp(home: SyncScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Синхронизация'), findsOneWidget);
    expect(find.text('Синхронизация чатов'), findsOneWidget);
    expect(find.text('Добавить relay-аккаунт'), findsOneWidget);
    expect(find.text('Безопасность и ключи'), findsOneWidget);
    expect(find.text('Локальная сеть'), findsOneWidget);

    await tester.ensureVisible(find.text('Локальная сеть'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Локальная сеть'));
    await tester.pumpAndSettle();

    expect(find.text('Синхронизация по локальной сети'), findsOneWidget);
    expect(find.text('Имя устройства'), findsOneWidget);
    expect(find.text('Автосинхронизация при старте'), findsOneWidget);
  });

  testWidgets('sync screen shows the configured relay account', (tester) async {
    final state = AppState(secretStore: MemorySecretStore());
    addTearDown(state.dispose);
    state.data.relayAccounts.add(
      const RelayAccount(
        id: 'acc',
        url: 'https://lm.example.com',
        username: 'alice',
        displayName: 'Alice',
      ),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const MaterialApp(home: SyncScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('https://lm.example.com'), findsOneWidget);
    expect(find.text('Выключена'), findsOneWidget);
    expect(find.text('Добавить relay-аккаунт'), findsNothing);
  });
}
