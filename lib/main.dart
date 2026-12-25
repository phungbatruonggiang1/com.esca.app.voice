// ESCA Assistant (design board 5): chat and voice with the language model
// on the board (esca-llmd, esca-voiced), which asks before it acts.

import 'dart:io';

import 'package:flutter/material.dart';

import 'assistant_screen.dart';
import 'backend.dart';
import 'controller.dart';
import 'kit/kit.dart';

void main(List<String> args) {
  final bus = escaBus();
  final c = AssistantController(DBusAssistantBackend(bus));
  final voice = args.contains('--voice') || args.contains('--mode=voice');
  final ready = c.start().then((_) async {
    // Opened by the wake word or the Home voice button: listen at once.
    if (voice) await c.startVoice();
  });
  runApp(AssistantApp(controller: c, status: DBusStatusSource(client: bus), ready: ready, tokens: tokensFor(Platform.environment['ESCA_THEME']), initial: _tabFrom(Platform.environment['ESCA_TAB'])));
}

class AssistantApp extends StatelessWidget {
  const AssistantApp({super.key, required this.controller, required this.status, required this.ready, this.tokens = EscaTokens.dark, this.initial = AView.chat, this.now});

  final AssistantController controller;
  final StatusSource status;
  final Future<void> ready;
  final EscaTokens tokens;
  final AView initial;
  final DateTime? now;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'ESCA Assistant',
        debugShowCheckedModeBanner: false,
        theme: escaTheme(tokens),
        home: EscaSplashGate(
          ready: ready,
          splash: EscaAppSplash(
              title: 'ESCA Assistant', icon: Icons.mic_none, waitingFor: 'Connecting to the assistant', iconBackground: tokens.tviolet, iconColor: tokens.vit),
          child: AssistantScreen(c: controller, status: status, initial: initial, now: now),
        ),
      );
}

/// The tab to open on, by name (ESCA_TAB=live): for screenshots and for
/// other applications that start this one on a given screen.
AView _tabFrom(String? name) => AView.values.where((t) => t.name == name).firstOrNull ?? AView.values.first;
