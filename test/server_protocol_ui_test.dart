import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/widgets/server_edit_dialog.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('switching to Anthropic hides LM Studio-only fields', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = AppState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const MaterialApp(home: Scaffold(body: ServerEditDialog())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Режим подключения'), findsOneWidget);
    expect(find.text('Адрес API'), findsNothing);

    await tester.tap(find.text('LM Studio (нативный API)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Anthropic · Messages').last);
    await tester.pumpAndSettle();

    expect(find.text('Адрес API'), findsOneWidget);
    expect(find.text('API-ключ'), findsOneWidget);
    expect(find.text('Модель по умолчанию (ID)'), findsOneWidget);
    expect(find.text('Режим подключения'), findsNothing);
    expect(find.text('Мост GPU — необязательно'), findsNothing);
  });

  testWidgets('the dialog saves protocol and default model', (tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = AppState();
    addTearDown(state.dispose);
    ServerConfig? result;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showDialog<ServerConfig>(
                    context: context,
                    builder: (_) => const ServerEditDialog(),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ActionChip, 'Anthropic'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'API-ключ'),
      'sk-ant-test',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Модель по умолчанию (ID)'),
      'claude-sonnet-4-20250514',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Сохранить'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.protocol, ServerProtocol.anthropic);
    expect(result!.defaultModel, 'claude-sonnet-4-20250514');
    expect(result!.apiKey, 'sk-ant-test');
  });

  testWidgets('Anthropic preset fills the API address', (tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = AppState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const MaterialApp(home: Scaffold(body: ServerEditDialog())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ActionChip, 'Anthropic'));
    await tester.pumpAndSettle();

    final fields = tester.widgetList<TextField>(find.byType(TextField));
    expect(
      fields.any(
        (field) => field.controller?.text == 'https://api.anthropic.com',
      ),
      isTrue,
    );
    expect(find.text('API-ключ'), findsOneWidget);
  });
}
