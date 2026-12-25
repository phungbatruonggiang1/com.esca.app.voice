import 'dart:io';

import 'package:esca_voice/assistant_screen.dart';
import 'package:esca_voice/backend.dart';
import 'package:esca_voice/controller.dart';
import 'package:esca_voice/kit/kit.dart';
import 'package:esca_voice/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_backend.dart';

Future<(AssistantController, FakeAssistantBackend)> openApp(WidgetTester tester, {AView view = AView.chat}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final b = FakeAssistantBackend();
  final c = AssistantController(b);
  // Started in the test's own zone, so the controller's timers follow pump().
  await c.start();
  await tester.pumpWidget(AssistantApp(controller: c, status: FixedStatusSource(), ready: Future.value(), initial: view));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 200));
  return (c, b);
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  test('plans and tools read as words', () {
    final steps = parsePlan('[{"tool": "iot.command", "arguments": {"id": "relay2", "cmd": "off"}, "description": "Switch a device"}]');
    expect(steps.single.text, 'Switch a device (id relay2 · cmd off)');
    expect(parsePlan('not json'), isEmpty);
    expect(toolActivity('iot.list_devices'), 'Checking devices…');
    expect(const ToolInfo('iot.command', 'write', '').group, 'devices.write');
  });

  testWidgets('a question is answered sentence by sentence and spoken', (tester) async {
    final (c, b) = await openApp(tester);
    await tester.enterText(find.byType(TextField), 'How is the board doing?');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(b.calls, contains('session health.snapshot,iot.list_devices,iot.command,vision.counts'));
    expect(b.calls, contains('send s-1 How is the board doing?'));
    expect(find.text('How is the board doing?'), findsWidgets);
    expect(find.text('Thinking…'), findsOneWidget);
    b.tools$.add((req: 'r-1', tool: 'health.snapshot', ok: true, result: '{}'));
    await settle(tester);
    expect(find.text('Checking the board…'), findsOneWidget);
    b.tokens$.add((req: 'r-1', text: 'Everything is normal.', end: false));
    b.tokens$.add((req: 'r-1', text: ' Junction 58 °C.', end: true));
    b.done$.add((req: 'r-1', reason: 'stop'));
    await settle(tester);
    expect(find.text('Everything is normal. Junction 58 °C.'), findsOneWidget);
    expect(b.calls, contains('say Everything is normal. Junction 58 °C.'));
    expect(c.conversation.title, 'How is the board doing?');
  });

  testWidgets('a plan waits for approval and runs once approved', (tester) async {
    final (c, b) = await openApp(tester);
    await tester.enterText(find.byType(TextField), 'Restart pump relay 2.');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    b.plans$.add((
      req: 'r-1',
      steps: const [PlanStep('iot.command', {'id': 'relay2', 'cmd': 'off'}, 'Turn off Pump relay 2'), PlanStep('iot.command', {'id': 'relay2', 'cmd': 'on'}, 'Turn on Pump relay 2')]
    ));
    await settle(tester);
    expect(find.text('Plan · 2 steps'), findsOneWidget);
    expect(find.text('Switches a device'), findsOneWidget);
    await tester.tap(find.text('Approve and run'));
    await settle(tester);
    expect(b.calls, contains('approve r-1 true'));
    expect(find.text('Approved'), findsOneWidget);
  });

  testWidgets('declining and an L2 pause are said in words', (tester) async {
    final (c, b) = await openApp(tester);
    await tester.enterText(find.byType(TextField), 'Turn on the heater');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    b.plans$.add((req: 'r-1', steps: const [PlanStep('iot.command', {'id': 'heater'}, '')]));
    await settle(tester);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(b.calls, contains('approve r-1 false'));
    b.done$.add((req: 'r-1', reason: 'stop'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Anything new?');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    b.done$.add((req: 'r-2', reason: 'throttled'));
    await settle(tester);
    expect(find.textContaining('paused until it recovers'), findsOneWidget);
  });

  testWidgets('voice: listening, what was heard and the spoken answer', (tester) async {
    final (c, b) = await openApp(tester);
    await tester.tap(find.bySemanticsLabel('Talk to ESCA'));
    await settle(tester);
    expect(b.calls, contains('listen'));
    b.states$.add('listening');
    await settle(tester);
    expect(find.text('LISTENING'), findsOneWidget);
    b.heard$.add('How many people came through gate one today?');
    b.turns$.add('r-9');
    b.tokens$.add((req: 'r-9', text: '318 came in.', end: true));
    await settle(tester);
    expect(find.text('"How many people came through gate one today?"'), findsOneWidget);
    expect(find.text('318 came in.'), findsOneWidget);
    await tester.tap(find.text('Type instead'));
    await settle(tester);
    expect(b.calls, contains('stop listening'));
    expect(find.text('318 came in.'), findsOneWidget);
  });

  testWidgets('settings: tools ESCA may use shape the next session', (tester) async {
    final (c, b) = await openApp(tester, view: AView.settings);
    expect(find.text('qwen2.5-3b-q4'), findsOneWidget);
    expect(find.text('14.2 tokens/s'), findsOneWidget);
    await tester.tap(find.byType(EscaSwitch).at(4)); // devices · control
    await settle(tester);
    expect(c.settings.allowed.contains('devices.write'), isFalse);
    expect(c.allowedTools, isNot(contains('iot.command')));
    await tester.tap(find.byType(EscaSwitch).first); // wake word
    await settle(tester);
    expect(b.calls, contains('wake false'));
  });

  testWidgets('help: a suggestion is asked', (tester) async {
    final (c, b) = await openApp(tester, view: AView.help);
    await tester.tap(find.text('"What does L2 mean?"'));
    await settle(tester);
    expect(b.calls, contains('send s-1 What does L2 mean?'));
  });

  testWidgets('history is kept only when the preference says so', (tester) async {
    final (c, b) = await openApp(tester);
    await tester.enterText(find.byType(TextField), 'Hi');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    b.done$.add((req: 'r-1', reason: 'stop'));
    await settle(tester);
    expect(b.history, isEmpty);
    await tester.runAsync(() => c.setPref('assistant.history', true));
    expect(b.history.single.title, 'Hi');
    await tester.runAsync(c.clearHistory);
    expect(b.history, isEmpty);
  });

  test('files: settings and history round trip', () async {
    final dir = Directory.systemTemp.createTempSync('as');
    addTearDown(() => dir.deleteSync(recursive: true));
    final b = DBusAssistantBackend.forFiles(dir.path);
    await b.saveLocalSettings(const AssistantSettings(speak: false, allowed: {'board'}).toJson());
    expect(AssistantSettings.fromJson(await b.localSettings()).speak, isFalse);
    await b.saveHistory(const [Conversation('c', 'T', [Message(mine: true, text: 'x')])]);
    expect((await b.loadHistory()).single.messages.single.text, 'x');
  });
}
