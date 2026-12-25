// The state of ESCA Assistant: conversations, the answer being written, a
// plan waiting for approval, and the voice turn.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'backend.dart';
import 'kit/kit.dart';

/// What a tool call is shown as while the assistant works (T7).
String toolActivity(String tool) {
  final t = tool.toLowerCase();
  if (t.contains('iot') || t.contains('device')) return 'Checking devices…';
  if (t.contains('health') || t.contains('board') || t.contains('level')) return 'Checking the board…';
  if (t.contains('vision') || t.contains('camera') || t.contains('count')) return 'Looking at the cameras…';
  if (t.contains('anomaly') || t.contains('sound')) return 'Listening to the machine data…';
  if (t.contains('vehicle')) return 'Reading the vehicle…';
  return 'Asking ${t.split('.').first}…';
}

/// Settings of this application (E6) that are not board preferences.
@immutable
class AssistantSettings {
  const AssistantSettings({this.speak = true, this.allowed = const {'board', 'devices.read', 'devices.write', 'camera'}, this.historyDays = 30});

  factory AssistantSettings.fromJson(Map<String, Object?> j) => AssistantSettings(
        speak: j['speak'] != false,
        allowed: j['allowed'] is List ? {for (final a in j['allowed'] as List) '$a'} : const {'board', 'devices.read', 'devices.write', 'camera'},
        historyDays: (j['history_days'] as num?)?.toInt() ?? 30,
      );

  final bool speak;

  /// Tool groups ESCA may use: board, devices.read, devices.write, camera.
  final Set<String> allowed;
  final int historyDays;

  AssistantSettings copyWith({bool? speak, Set<String>? allowed}) =>
      AssistantSettings(speak: speak ?? this.speak, allowed: allowed ?? this.allowed, historyDays: historyDays);

  Map<String, Object?> toJson() => {'speak': speak, 'allowed': allowed.toList(), 'history_days': historyDays};
}

class AssistantController extends ChangeNotifier {
  AssistantController(this.backend);

  final AssistantBackend backend;

  List<Conversation> conversations = [];
  int current = 0;
  String? session;
  String? pendingReq;
  String? activity;
  String? error;
  List<ToolInfo> tools = const [];
  LlmState? llm;
  AssistantSettings settings = const AssistantSettings();
  Map<String, Object?> prefs = const {};

  /// The voice turn (E2): idle, preparing, listening, transcribing.
  String voiceState = 'idle';
  double level = 0;
  String heard = '';
  bool voiceMode = false;

  final _subs = <StreamSubscription<Object?>>[];
  bool _disposed = false;

  Conversation get conversation => conversations[current];
  bool get keepHistory => prefs['assistant.history'] == true;
  bool get wakeWord => prefs['assistant.wake_word'] != false;

  Future<void> start() async {
    settings = AssistantSettings.fromJson(await backend.localSettings());
    prefs = await backend.preferences();
    conversations = keepHistory ? (await backend.loadHistory()).toList() : [];
    if (conversations.isEmpty) conversations = [const Conversation('c1', 'New chat', [])];
    current = 0;
    tools = await backend.tools();
    llm = await backend.llmState();
    _subs.add(backend.tokens.listen(_onToken, onError: (_) {}));
    _subs.add(backend.toolCalls.listen((t) {
      if (t.req != pendingReq) return;
      activity = toolActivity(t.tool);
      _edit((m) => m.copyWith(tools: [...m.tools, t.tool]));
    }, onError: (_) {}));
    _subs.add(backend.plans.listen((p) {
      if (p.req != pendingReq) return;
      activity = null;
      _edit((m) => m.copyWith(plan: p.steps, planState: 'waiting'));
    }, onError: (_) {}));
    _subs.add(backend.done.listen(_onDone, onError: (_) {}));
    _subs.add(backend.voiceStates.listen((s) {
      voiceState = s;
      _changed();
    }, onError: (_) {}));
    _subs.add(backend.levels.listen((l) {
      level = l;
      _changed();
    }, onError: (_) {}));
    _subs.add(backend.transcripts.listen((t) {
      heard = t;
      if (t.isNotEmpty) _add(Message(mine: true, text: t, time: DateTime.now()));
      _changed();
    }, onError: (_) {}));
    _subs.add(backend.voiceTurns.listen((req) {
      // A spoken question: its answer is written here as voiced speaks it.
      _mine.add(req);
      pendingReq = req;
      activity = 'Thinking…';
      _add(Message(mine: false, text: '', req: req, time: DateTime.now()));
      _changed();
    }, onError: (_) {}));
    _changed();
  }

  List<String> get allowedTools => [
        for (final t in tools)
          if (settings.allowed.contains(t.group)) t.name,
      ];

  Future<void> ask(String text) async {
    final q = text.trim();
    if (q.isEmpty || pendingReq != null) return;
    error = null;
    final first = conversation.messages.isEmpty;
    _add(Message(mine: true, text: q, time: DateTime.now()));
    if (first) {
      final title = q.length > 36 ? '${q.substring(0, 34)}…' : q;
      conversations[current] = Conversation(conversation.id, title, conversation.messages);
    }
    _changed();
    try {
      session ??= await backend.createSession(tools: allowedTools);
      String req;
      try {
        req = await backend.send(session!, q);
      } on EscaCallException catch (e) {
        // esca-llmd restarted (or the session expired): start a new one.
        if (!e.name.endsWith('.NotFound')) rethrow;
        session = await backend.createSession(tools: allowedTools);
        req = await backend.send(session!, q);
      }
      _mine.add(req);
      pendingReq = req;
      activity = 'Thinking…';
      _add(Message(mine: false, text: '', req: req, time: DateTime.now()));
    } catch (e) {
      error = '$e';
      _add(Message(mine: false, text: 'I cannot answer right now: $e', time: DateTime.now()));
    }
    _changed();
  }

  /// Requests answered here, so a token arriving after its Done (each signal
  /// is its own stream) still lands in its message.
  final _mine = <String>{};

  void _onToken(TokenEvent t) {
    if (!_mine.contains(t.req)) return;
    if (t.req == pendingReq) activity = null;
    // Pieces carry their own spacing: join them as they come.
    _edit((m) => m.copyWith(text: m.text.isEmpty ? t.text.trimLeft() : '${m.text}${t.text}'), req: t.req);
  }

  void _onDone(DoneEvent d) {
    if (d.req != pendingReq) return;
    // After what is already queued from the other signals.
    Timer.run(() => _finish(d));
  }

  void _finish(DoneEvent d) {
    if (d.req != pendingReq) return;
    pendingReq = null;
    activity = null;
    if (d.reason != 'stop') {
      final why = switch (d.reason) {
        'cancelled' => 'Stopped.',
        'throttled' => 'The board is reducing load (L2); the assistant is paused until it recovers.',
        _ => 'Something went wrong; see Settings › Log.',
      };
      _edit((m) => m.copyWith(text: m.text.isEmpty ? why : '${m.text}\n$why'), req: d.req);
    }
    final answer = conversation.messages.lastOrNull;
    if (settings.speak && !voiceMode && answer != null && !answer.mine && answer.text.isNotEmpty && d.reason == 'stop') {
      unawaited(backend.say(answer.text).catchError((_) {}));
    }
    unawaited(_saveHistory());
    _changed();
  }

  Future<void> approve(bool yes) async {
    final req = pendingReq;
    if (req == null) return;
    _edit((m) => m.copyWith(planState: yes ? 'approved' : 'declined'));
    activity = yes ? 'Running the plan…' : null;
    try {
      await backend.approve(req, yes);
    } catch (e) {
      error = '$e';
    }
    _changed();
  }

  Future<void> stop() async {
    final req = pendingReq;
    if (req != null) await backend.cancel(req);
  }

  void newChat() {
    conversations = [Conversation('c${DateTime.now().millisecondsSinceEpoch}', 'New chat', const []), ...conversations];
    current = 0;
    if (session != null) unawaited(backend.closeSession(session!));
    session = null;
    _changed();
  }

  void open(int i) {
    if (i == current) return;
    current = i;
    if (session != null) unawaited(backend.closeSession(session!));
    session = null;
    _changed();
  }

  Future<void> startVoice() async {
    voiceMode = true;
    heard = '';
    _changed();
    try {
      await backend.startListening();
    } catch (e) {
      error = '$e';
      voiceMode = false;
    }
    _changed();
  }

  Future<void> stopVoice() async {
    voiceMode = false;
    _changed();
    await backend.stopListening().catchError((_) {});
  }

  Future<void> saveSettings(AssistantSettings s) async {
    settings = s;
    if (session != null) {
      unawaited(backend.closeSession(session!));
      session = null; // a new session with the tools now allowed
    }
    _changed();
    await backend.saveLocalSettings(s.toJson());
  }

  Future<void> setPref(String key, Object value) async {
    prefs = {...prefs, key: value};
    _changed();
    if (key == 'assistant.wake_word') {
      await backend.setWakeWord(value == true);
    } else {
      await backend.setPreference(key, value);
    }
    if (key == 'assistant.history') await _saveHistory();
  }

  Future<void> clearHistory() async {
    conversations = [const Conversation('c1', 'New chat', [])];
    current = 0;
    await backend.saveHistory(const []);
    _changed();
  }

  Future<void> _saveHistory() async {
    if (!keepHistory) return;
    await backend.saveHistory(conversations.where((c) => c.messages.isNotEmpty).toList()).catchError((_) {});
  }

  void _add(Message m) {
    conversations[current] = Conversation(conversation.id, conversation.title, [...conversation.messages, m]);
  }

  /// Changes the answer being written (the last message for the pending request).
  void _edit(Message Function(Message) f, {String? req}) {
    final want = req ?? pendingReq;
    final msgs = [...conversation.messages];
    for (var i = msgs.length - 1; i >= 0; i--) {
      if (!msgs[i].mine && msgs[i].req == want) {
        msgs[i] = f(msgs[i]);
        break;
      }
    }
    conversations[current] = Conversation(conversation.id, conversation.title, msgs);
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs) {
      s.cancel();
    }
    if (session != null) unawaited(backend.closeSession(session!));
    super.dispose();
  }
}
