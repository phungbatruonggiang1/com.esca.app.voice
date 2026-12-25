import 'dart:async';

import 'package:esca_voice/backend.dart';

class FakeAssistantBackend implements AssistantBackend {
  final calls = <String>[];
  final tokens$ = StreamController<TokenEvent>.broadcast();
  final tools$ = StreamController<ToolEvent>.broadcast();
  final plans$ = StreamController<PlanEvent>.broadcast();
  final done$ = StreamController<DoneEvent>.broadcast();
  final states$ = StreamController<String>.broadcast();
  final levels$ = StreamController<double>.broadcast();
  final heard$ = StreamController<String>.broadcast();
  final turns$ = StreamController<String>.broadcast();
  Map<String, Object?> prefsNow = {'assistant.wake_word': true, 'assistant.history': false};
  Map<String, Object?> local = {};
  List<Conversation> history = [];
  int n = 0;

  @override
  Future<String> createSession({required List<String> tools}) async {
    calls.add('session ${tools.join(',')}');
    return 's-1';
  }

  @override
  Future<void> closeSession(String id) async => calls.add('close $id');
  @override
  Future<String> send(String session, String text) async {
    calls.add('send $session $text');
    return 'r-${++n}';
  }

  @override
  Future<void> cancel(String req) async => calls.add('cancel $req');
  @override
  Future<void> approve(String req, bool yes) async => calls.add('approve $req $yes');
  @override
  Future<List<ToolInfo>> tools() async => const [
        ToolInfo('health.snapshot', 'read', 'Board health'),
        ToolInfo('iot.list_devices', 'read', 'Devices'),
        ToolInfo('iot.command', 'write', 'Switch a device'),
        ToolInfo('vision.counts', 'read', 'Counts'),
      ];
  @override
  Future<LlmState?> llmState() async => const LlmState(loaded: true, model: 'qwen2.5-3b-q4', tokPerS: 14.2);
  @override
  Stream<TokenEvent> get tokens => tokens$.stream;
  @override
  Stream<ToolEvent> get toolCalls => tools$.stream;
  @override
  Stream<PlanEvent> get plans => plans$.stream;
  @override
  Stream<DoneEvent> get done => done$.stream;
  @override
  Future<void> startListening() async => calls.add('listen');
  @override
  Future<void> stopListening() async => calls.add('stop listening');
  @override
  Future<void> say(String text) async => calls.add('say $text');
  @override
  Future<void> setWakeWord(bool on) async => calls.add('wake $on');
  @override
  Stream<String> get voiceStates => states$.stream;
  @override
  Stream<double> get levels => levels$.stream;
  @override
  Stream<String> get transcripts => heard$.stream;
  @override
  Stream<String> get voiceTurns => turns$.stream;
  @override
  Future<Map<String, Object?>> preferences() async => prefsNow;
  @override
  Future<void> setPreference(String key, Object value) async => calls.add('pref $key=$value');
  @override
  Future<Map<String, Object?>> localSettings() async => local;
  @override
  Future<void> saveLocalSettings(Map<String, Object?> s) async => local = s;
  @override
  Future<List<Conversation>> loadHistory() async => history;
  @override
  Future<void> saveHistory(List<Conversation> c) async => history = c;
  @override
  Future<void> launch(String appId) async => calls.add('launch $appId');
  @override
  Future<void> dispose() async {}
}
