// What ESCA Assistant reads and asks for, behind an interface so its
// screens can be tested without the bus.
//
//   Llm1     sessions, Send, Cancel, ApprovePlan, ListTools, GetState;
//            Token, ToolCalled, PlanProposed, Done
//   Voice1   StartListening, StopListening, Say, StartWakeWord, StopWakeWord;
//            StateChanged, Level, Transcript, AssistantTurn
//   Settings1.Preferences  assistant.wake_word, assistant.history

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

import 'kit/kit.dart';

/// Llm1.Token: a piece of the answer to [req]; [end] on the last.
typedef TokenEvent = ({String req, String text, bool end});
typedef ToolEvent = ({String req, String tool, bool ok, String result});
typedef PlanEvent = ({String req, List<PlanStep> steps});
typedef DoneEvent = ({String req, String reason});

@immutable
class PlanStep {
  const PlanStep(this.tool, this.arguments, this.description);

  final String tool;
  final Map<String, Object?> arguments;
  final String description;

  /// "Turn off Pump relay 2 (relay2 · off)", from the tool and its arguments.
  String get text {
    final args = arguments.entries.map((e) => '${e.key} ${e.value}').join(' · ');
    final what = description.isNotEmpty ? description : tool.replaceAll('_', ' ').replaceAll('.', ' ');
    return args.isEmpty ? what : '$what ($args)';
  }
}

List<PlanStep> parsePlan(String json) {
  try {
    return [
      for (final s in jsonDecode(json) as List)
        PlanStep((s as Map)['tool'] as String? ?? '', ((s['arguments'] as Map?) ?? const {}).cast<String, Object?>(), s['description'] as String? ?? ''),
    ];
  } catch (_) {
    return const [];
  }
}

@immutable
class ToolInfo {
  const ToolInfo(this.name, this.kind, this.description);

  final String name;

  /// read or write
  final String kind;
  final String description;

  /// The group a tool belongs to, for "What ESCA may use".
  String get group {
    final n = name.toLowerCase();
    if (n.startsWith('iot') || n.contains('device') || n.contains('relay')) return kind == 'write' ? 'devices.write' : 'devices.read';
    if (n.contains('camera') || n.contains('vision') || n.contains('perception')) return 'camera';
    return 'board';
  }
}

@immutable
class LlmState {
  const LlmState({this.loaded = false, this.model = '', this.tokPerS = 0, this.level = 0, this.busy = false});

  final bool loaded;
  final String model;
  final double tokPerS;
  final int level;
  final bool busy;
}

/// One message of a conversation.
@immutable
class Message {
  const Message({required this.mine, required this.text, this.plan, this.req, this.planState, this.tools = const [], this.time});

  factory Message.fromJson(Map<String, Object?> j) => Message(
        mine: j['mine'] == true,
        text: j['text'] as String? ?? '',
        time: j['time'] == null ? null : DateTime.fromMillisecondsSinceEpoch((j['time'] as num).toInt()),
      );

  final bool mine;
  final String text;
  final List<PlanStep>? plan;
  final String? req;

  /// waiting, approved, declined
  final String? planState;
  final List<String> tools;
  final DateTime? time;

  Message copyWith({String? text, List<PlanStep>? plan, String? planState, List<String>? tools}) =>
      Message(mine: mine, text: text ?? this.text, plan: plan ?? this.plan, req: req, planState: planState ?? this.planState, tools: tools ?? this.tools, time: time);

  Map<String, Object?> toJson() => {'mine': mine, 'text': text, if (time != null) 'time': time!.millisecondsSinceEpoch};
}

@immutable
class Conversation {
  const Conversation(this.id, this.title, this.messages);

  factory Conversation.fromJson(Map<String, Object?> j) => Conversation(
        j['id'] as String? ?? '',
        j['title'] as String? ?? '',
        [for (final m in (j['messages'] as List? ?? const [])) Message.fromJson((m as Map).cast<String, Object?>())],
      );

  final String id, title;
  final List<Message> messages;

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'messages': [for (final m in messages) m.toJson()]};
}

abstract interface class AssistantBackend {
  Future<String> createSession({required List<String> tools});
  Future<void> closeSession(String id);
  Future<String> send(String session, String text);
  Future<void> cancel(String req);
  Future<void> approve(String req, bool yes);
  Future<List<ToolInfo>> tools();
  Future<LlmState?> llmState();
  Stream<TokenEvent> get tokens;
  Stream<ToolEvent> get toolCalls;
  Stream<PlanEvent> get plans;
  Stream<DoneEvent> get done;

  Future<void> startListening();
  Future<void> stopListening();
  Future<void> say(String text);
  Future<void> setWakeWord(bool on);
  Stream<String> get voiceStates;
  Stream<double> get levels;
  Stream<String> get transcripts;

  /// Voice1.AssistantTurn: a spoken question went to Llm1 as this request.
  Stream<String> get voiceTurns;

  Future<Map<String, Object?>> preferences();
  Future<void> setPreference(String key, Object value);

  /// Kept for the session user: settings of this application and, when
  /// history is on, the conversations.
  Future<Map<String, Object?>> localSettings();
  Future<void> saveLocalSettings(Map<String, Object?> s);
  Future<List<Conversation>> loadHistory();
  Future<void> saveHistory(List<Conversation> c);

  /// Opens another application (from a reply's button).
  Future<void> launch(String appId);
  Future<void> dispose();
}

class DBusAssistantBackend implements AssistantBackend {
  DBusAssistantBackend(DBusClient c, {String? dir})
      : _client = c,
        dir = dir ?? _dir();

  DBusAssistantBackend.forFiles(this.dir) : _client = null;

  final DBusClient? _client;
  DBusClient get _c => _client!;
  final String dir;
  static const _llm = 'vn.sparc.esca.Llm1';
  static const _voice = 'vn.sparc.esca.Voice1';
  static const _prefs = 'vn.sparc.esca.Settings1.Preferences';

  static String _dir() {
    final env = Platform.environment;
    return '${env['XDG_DATA_HOME'] ?? '${env['HOME'] ?? '/tmp'}/.local/share'}/esca/assistant';
  }

  @override
  Future<String> createSession({required List<String> tools}) async =>
      (await escaCall(_c, _llm, 'CreateSession', [DBusDict.stringVariant({'tools': DBusArray.string(tools)})])).first.asString();

  @override
  Future<void> closeSession(String id) async {
    await escaTry(_c, _llm, 'CloseSession', [DBusString(id)]);
  }

  @override
  Future<String> send(String session, String text) async =>
      (await escaCall(_c, _llm, 'Send', [DBusString(session), DBusString(text)])).first.asString();

  @override
  Future<void> cancel(String req) async {
    await escaTry(_c, _llm, 'Cancel', [DBusString(req)]);
  }

  @override
  Future<void> approve(String req, bool yes) async {
    await escaCall(_c, _llm, 'ApprovePlan', [DBusString(req), DBusBoolean(yes)]);
  }

  @override
  Future<List<ToolInfo>> tools() async {
    final r = await escaTry(_c, _llm, 'ListTools');
    if (r == null) return const [];
    return [
      for (final t in (r.first as DBusArray).children)
        if (t is DBusStruct) ToolInfo(t.children[0].asString(), t.children[1].asString(), t.children[2].asString()),
    ];
  }

  @override
  Future<LlmState?> llmState() async {
    final r = await escaTry(_c, _llm, 'GetState');
    if (r == null) return null;
    final m = escaDict(r.first);
    return LlmState(
      loaded: m['loaded'] == true,
      model: m['model'] as String? ?? '',
      tokPerS: asDouble(m['tok_per_s']) ?? 0,
      level: asInt(m['level']) ?? 0,
      busy: m['busy'] == true,
    );
  }

  @override
  Stream<TokenEvent> get tokens =>
      escaSignals(_c, _llm, 'Token').map((s) => (req: s.values[0].asString(), text: s.values[1].asString(), end: s.values[2].asBoolean()));

  @override
  Stream<ToolEvent> get toolCalls => escaSignals(_c, _llm, 'ToolCalled').map(
      (s) => (req: s.values[0].asString(), tool: s.values[1].asString(), ok: s.values[2].asBoolean(), result: s.values[3].asString()));

  @override
  Stream<PlanEvent> get plans => escaSignals(_c, _llm, 'PlanProposed').map((s) => (req: s.values[0].asString(), steps: parsePlan(s.values[1].asString())));

  @override
  Stream<DoneEvent> get done => escaSignals(_c, _llm, 'Done').map((s) => (req: s.values[0].asString(), reason: s.values[1].asString()));

  @override
  Future<void> startListening() async {
    await escaCall(_c, _voice, 'StartListening', const []);
  }

  @override
  Future<void> stopListening() async {
    await escaCall(_c, _voice, 'StopListening', const []);
  }

  @override
  Future<void> say(String text) async {
    await escaCall(_c, _voice, 'Say', [DBusString(text)]);
  }

  @override
  Future<void> setWakeWord(bool on) async {
    await escaCall(_c, _voice, on ? 'StartWakeWord' : 'StopWakeWord', const []);
    await setPreference('assistant.wake_word', on);
  }

  @override
  Stream<String> get voiceStates => escaSignals(_c, _voice, 'StateChanged').map((s) => s.values.first.asString());

  @override
  Stream<double> get levels => escaSignals(_c, _voice, 'Level').map((s) => s.values.first.asDouble());

  @override
  Stream<String> get transcripts => escaSignals(_c, _voice, 'Transcript').map((s) => s.values[1].asString());

  @override
  Stream<String> get voiceTurns => escaSignals(_c, _voice, 'AssistantTurn').map((s) => s.values[1].asString());

  @override
  Future<Map<String, Object?>> preferences() async {
    final r = await escaTry(_c, 'vn.sparc.esca.Settings1', 'List', [const DBusString('assistant.')], _prefs);
    final j = r == null ? null : escaJson(r.first);
    return (j as Map?)?.cast<String, Object?>() ?? const {};
  }

  @override
  Future<void> setPreference(String key, Object value) async {
    await escaCall(_c, 'vn.sparc.esca.Settings1', 'Set', [DBusString(key), DBusString(jsonEncode(value))], iface: _prefs);
  }

  File get _settingsFile => File('$dir/settings.json');
  File get _historyFile => File('$dir/history.json');

  @override
  Future<Map<String, Object?>> localSettings() async {
    try {
      return (jsonDecode(await _settingsFile.readAsString()) as Map).cast<String, Object?>();
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<void> saveLocalSettings(Map<String, Object?> s) async {
    await _settingsFile.parent.create(recursive: true);
    await _settingsFile.writeAsString(jsonEncode(s));
  }

  @override
  Future<List<Conversation>> loadHistory() async {
    try {
      return [for (final c in jsonDecode(await _historyFile.readAsString()) as List) Conversation.fromJson((c as Map).cast<String, Object?>())];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> saveHistory(List<Conversation> c) async {
    await _historyFile.parent.create(recursive: true);
    if (c.isEmpty) {
      if (await _historyFile.exists()) await _historyFile.delete();
      return;
    }
    await _historyFile.writeAsString(jsonEncode([for (final x in c) x.toJson()]));
  }

  @override
  Future<void> launch(String appId) async {
    await escaCall(_c, 'vn.sparc.esca.AppManager1', 'Launch', [DBusString(appId), DBusDict(DBusSignature('s'), DBusSignature('s'))]);
  }

  @override
  Future<void> dispose() async => _client?.close();
}
