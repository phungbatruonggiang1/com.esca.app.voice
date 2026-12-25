// ESCA Assistant (design board 5): chat (E1) with plans that wait for
// approval (E4), the voice conversation (E2), what ESCA can do (E5) and the
// assistant's settings (E6).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'backend.dart';
import 'controller.dart';
import 'kit/kit.dart';

enum AView { chat, voice, help, settings }

class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key, required this.c, required this.status, this.initial = AView.chat, this.now});

  final AssistantController c;
  final StatusSource status;
  final AView initial;
  final DateTime? now;

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  late AView _view = widget.initial;

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    return Scaffold(
      body: EscaAppFrame(
        app: 'ESCA Assistant',
        status: widget.status,
        now: widget.now,
        child: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            if (c.voiceMode) return VoiceView(c: c, onType: () => unawaited(c.stopVoice()));
            return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _Side(c: c, view: _view, onView: (v) => setState(() => _view = v)),
              Expanded(
                child: switch (_view) {
                  AView.chat || AView.voice => ChatView(c: c),
                  AView.help => HelpView(onAsk: (q) {
                      setState(() => _view = AView.chat);
                      unawaited(c.ask(q));
                    }),
                  AView.settings => SettingsView(c: c),
                },
              ),
            ]);
          },
        ),
      ),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side({required this.c, required this.view, required this.onView});

  final AssistantController c;
  final AView view;
  final ValueChanged<AView> onView;

  @override
  Widget build(BuildContext context) {
    final t = EscaTokens.of(context);
    Widget item(String text, bool on, VoidCallback tap) => InkWell(
          onTap: tap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: on ? t.chip : null, borderRadius: BorderRadius.circular(8)),
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: on ? t.selectedText : t.text3)),
          ),
        );
    return Container(
      width: 260,
      color: t.rail,
      padding: const EdgeInsets.fromLTRB(12, 18, 12, 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        EscaButton('+ New chat', onPressed: () {
          c.newChat();
          onView(AView.chat);
        }),
        const SizedBox(height: 12),
        Expanded(
          child: ListView(padding: EdgeInsets.zero, children: [
            for (final (i, conv) in c.conversations.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: item(conv.title, view == AView.chat && i == c.current, () {
                  c.open(i);
                  onView(AView.chat);
                }),
              ),
          ]),
        ),
        item('What ESCA can do', view == AView.help, () => onView(AView.help)),
        item('Assistant settings', view == AView.settings, () => onView(AView.settings)),
        const SizedBox(height: 10),
        const EscaNote('Runs on this board · nothing leaves it unless you ask'),
      ]),
    );
  }
}

/// `.av`: ESCA's round initial.
class Avatar extends StatelessWidget {
  const Avatar({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: const BoxDecoration(color: Color(0xFF5B3FA8), shape: BoxShape.circle),
        child: Text('E', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.4)),
      );
}

// --- E1 · chat, E4 · plans ------------------------------------------------------------

class ChatView extends StatefulWidget {
  const ChatView({super.key, required this.c});

  final AssistantController c;

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final _text = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _send() {
    final q = _text.text;
    _text.clear();
    unawaited(widget.c.ask(q));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final t = EscaTokens.of(context);
    final msgs = c.conversation.messages;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (c.llm != null && !c.llm!.loaded && c.llm!.level < 2)
        Container(
          color: t.blbg,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Text('The language model loads with the first question; it takes a few seconds.', style: TextStyle(color: t.blt, fontSize: 13)),
        ),
      Expanded(
        child: msgs.isEmpty
            ? const Center(child: EscaNote('Ask ESCA about the board, the devices, the cameras or the machine sound.', size: 15))
            : ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(40, 24, 40, 24),
                children: [
                  for (final m in msgs) Padding(padding: const EdgeInsets.only(bottom: 14), child: _Bubble(c: c, m: m)),
                ],
              ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(40, 14, 40, 20),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _text,
              onSubmitted: (_) => _send(),
              style: const TextStyle(fontSize: 15),
              decoration: InputDecoration(
                hintText: c.pendingReq == null ? 'Ask ESCA or give a command' : 'ESCA is answering…',
                hintStyle: TextStyle(color: t.muted),
                filled: true,
                fillColor: t.card,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: t.line2)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: t.line2)),
              ),
            ),
          ),
          const SizedBox(width: 10),
          if (c.pendingReq != null)
            EscaButton('Stop', ghost: true, onPressed: () => unawaited(c.stop()))
          else
            Semantics(
              label: 'Talk to ESCA',
              button: true,
              child: InkWell(
                onTap: () => unawaited(c.startVoice()),
                customBorder: const CircleBorder(),
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(color: Color(0xFF5B3FA8), shape: BoxShape.circle),
                  child: const Icon(Icons.mic, color: Colors.white),
                ),
              ),
            ),
        ]),
      ),
    ]);
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.c, required this.m});

  final AssistantController c;
  final Message m;

  @override
  Widget build(BuildContext context) {
    final t = EscaTokens.of(context);
    if (m.mine) {
      return Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
                color: t.mebg,
                borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(16), topRight: Radius.circular(16), bottomLeft: Radius.circular(16), bottomRight: Radius.circular(4))),
            child: Text(m.text, style: const TextStyle(fontSize: 15, color: Colors.white)),
          ),
        ),
      );
    }
    final pending = m.req != null && m.req == c.pendingReq;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Avatar(),
          const SizedBox(width: 12),
          Flexible(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (m.text.isNotEmpty || (pending && m.plan == null))
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                      color: t.tile,
                      borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(16), topRight: Radius.circular(16), bottomRight: Radius.circular(16), bottomLeft: Radius.circular(4))),
                  child: m.text.isEmpty
                      ? Row(mainAxisSize: MainAxisSize.min, children: [
                          const EscaSpinner(size: 16, stroke: 2),
                          const SizedBox(width: 10),
                          Text(c.activity ?? 'Thinking…', style: TextStyle(fontSize: 15, color: t.muted)),
                        ])
                      : Text(m.text, style: const TextStyle(fontSize: 15, height: 1.5)),
                ),
              if (m.plan != null) ...[
                const SizedBox(height: 10),
                PlanCard(c: c, m: m),
              ],
              if (pending && m.text.isNotEmpty && c.activity != null) ...[
                const SizedBox(height: 6),
                EscaNote(c.activity!),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

class PlanCard extends StatelessWidget {
  const PlanCard({super.key, required this.c, required this.m});

  final AssistantController c;
  final Message m;

  @override
  Widget build(BuildContext context) {
    final steps = m.plan!;
    final waiting = m.planState == 'waiting' && m.req == c.pendingReq;
    return EscaCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        EscaCardTitle('Plan · ${steps.length} ${steps.length == 1 ? 'step' : 'steps'}',
            trailing: const EscaPill('Switches a device', tone: PillTone.warn)),
        for (final (i, s) in steps.indexed) EscaRow(label: '${i + 1} · ${s.text}', value: s.tool.split('.').first, last: i == steps.length - 1),
        const SizedBox(height: 10),
        const EscaNote('Each step is checked again by esca-guardd when it runs.'),
        const SizedBox(height: 12),
        if (waiting)
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            EscaButton('Cancel', ghost: true, onPressed: () => unawaited(c.approve(false))),
            const SizedBox(width: 10),
            EscaButton('Approve and run', onPressed: () => unawaited(c.approve(true))),
          ])
        else
          Align(
            alignment: Alignment.centerLeft,
            child: EscaPill(m.planState == 'approved' ? 'Approved' : 'Not run', tone: m.planState == 'approved' ? PillTone.ok : PillTone.info),
          ),
      ]),
    );
  }
}

// --- E2 · voice ----------------------------------------------------------------------

class VoiceView extends StatelessWidget {
  const VoiceView({super.key, required this.c, required this.onType});

  final AssistantController c;
  final VoidCallback onType;

  @override
  Widget build(BuildContext context) {
    final t = EscaTokens.of(context);
    final answer = c.conversation.messages.lastOrNull;
    final label = switch (c.voiceState) {
      'listening' => 'LISTENING',
      'transcribing' => 'UNDERSTANDING',
      'preparing' => 'GETTING READY',
      _ => c.pendingReq != null ? 'ANSWERING' : 'READY',
    };
    return ColoredBox(
      color: t.voicebg,
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Avatar(size: 88),
          const SizedBox(height: 22),
          Text(label, style: TextStyle(fontSize: 14, letterSpacing: 2, fontWeight: FontWeight.w700, color: t.vit)),
          const SizedBox(height: 18),
          SizedBox(width: 420, height: 70, child: CustomPaint(painter: _Wave(c.voiceState == 'listening' ? c.level : 0, t.vit))),
          const SizedBox(height: 18),
          SizedBox(
            width: 760,
            child: Text(
              c.heard.isEmpty ? (c.voiceState == 'listening' ? 'Speak now' : '') : '"${c.heard}"',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600),
            ),
          ),
          if (answer != null && !answer.mine && answer.text.isNotEmpty) ...[
            const SizedBox(height: 16),
            SizedBox(width: 760, child: Text(answer.text, textAlign: TextAlign.center, style: TextStyle(fontSize: 17, color: t.text2))),
          ],
          const SizedBox(height: 26),
          Row(mainAxisSize: MainAxisSize.min, children: [
            EscaButton('Type instead', ghost: true, onPressed: onType),
            const SizedBox(width: 12),
            EscaButton('Stop', onPressed: () => unawaited(c.stopVoice())),
          ]),
          const SizedBox(height: 18),
          EscaNote('Speech to text and the language model run on this board${c.wakeWord ? ' · say "ESCA" to start' : ''}'),
        ]),
      ),
    );
  }
}

class _Wave extends CustomPainter {
  _Wave(this.level, this.color);

  final double level;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const bars = 32;
    final w = size.width / bars;
    final p = Paint()..color = color;
    final amp = (level.clamp(0.0, 1.0) * 6).clamp(0.05, 1.0);
    for (var i = 0; i < bars; i++) {
      final shape = 0.35 + 0.65 * math.sin(math.pi * (i + 0.5) / bars) * (0.6 + 0.4 * math.sin(i * 1.7));
      final h = math.max(4.0, size.height * shape * amp);
      canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(i * w + w / 2, size.height / 2), width: w * 0.55, height: h), const Radius.circular(3)), p);
    }
  }

  @override
  bool shouldRepaint(_Wave old) => old.level != level;
}

// --- E5 · what ESCA can do ----------------------------------------------------------------

class HelpView extends StatelessWidget {
  const HelpView({super.key, required this.onAsk});

  final ValueChanged<String> onAsk;

  static const groups = [
    ('The board', ['How hot is it?', 'Why is AI slow?', 'What happened at 14:41?']),
    ('Devices', ['Which sensors are offline?', 'Turn on the warning light']),
    ('Cameras', ['How many people came in today?', 'Show the last Zone B event']),
    ('Machine sound', ['Is press 3 sounding normal?', 'When was the last abnormal sound?']),
    ('Apps', ['Open Maps', 'Start listening to the machine']),
    ('Help', ['How do I add a Modbus sensor?', 'What does L2 mean?']),
  ];

  @override
  Widget build(BuildContext context) {
    final t = EscaTokens.of(context);
    return ListView(padding: const EdgeInsets.all(28), children: [
      const Text('Ask ESCA about…', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
      const SizedBox(height: 18),
      GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 14,
        crossAxisSpacing: 14,
        childAspectRatio: 1.75,
        children: [
          for (final (title, qs) in groups)
            EscaCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                for (final q in qs)
                  InkWell(
                    onTap: () => onAsk(q),
                    child: Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text('"$q"', style: TextStyle(fontSize: 14, color: t.blue2))),
                  ),
              ]),
            ),
        ],
      ),
      const SizedBox(height: 16),
      const EscaCard(
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('What ESCA will not do', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              SizedBox(height: 4),
              EscaNote('Change protection limits, skip a confirmation, or send data to the cloud without asking', size: 14),
            ]),
          ),
          EscaPill('Guarded by esca-guardd'),
        ]),
      ),
    ]);
  }
}

// --- E6 · settings ---------------------------------------------------------------------

class SettingsView extends StatelessWidget {
  const SettingsView({super.key, required this.c});

  final AssistantController c;

  @override
  Widget build(BuildContext context) {
    final s = c.settings;
    final llm = c.llm;
    void allow(String g, bool on) => unawaited(c.saveSettings(s.copyWith(allowed: on ? {...s.allowed, g} : ({...s.allowed}..remove(g)))));
    Widget sw(bool v, ValueChanged<bool> f) => EscaSwitch(value: v, onChanged: f);
    return ListView(padding: const EdgeInsets.all(28), children: [
      const Text('Assistant settings', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
      const SizedBox(height: 18),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(children: [
            EscaCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const EscaCardTitle('Model on this board'),
                EscaRow(label: 'Language model', value: llm == null ? 'not running' : (llm.model.isEmpty ? 'none installed' : llm.model)),
                EscaRow(label: 'State', value: llm == null ? '—' : (llm.level >= 2 ? 'paused at L2' : (llm.loaded ? 'loaded' : 'loads on the first question'))),
                EscaRow(label: 'Speed', value: llm == null || llm.tokPerS == 0 ? '—' : '${llm.tokPerS.toStringAsFixed(1)} tokens/s', last: true),
              ]),
            ),
            const SizedBox(height: 16),
            EscaCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const EscaCardTitle('Voice'),
                EscaRow(label: 'Wake word "ESCA"', trailing: sw(c.wakeWord, (v) => unawaited(escaAct(context, () => c.setPref('assistant.wake_word', v))))),
                const EscaRow(label: 'Speech to text', value: 'on board'),
                EscaRow(label: 'Speak replies', last: true, trailing: sw(s.speak, (v) => unawaited(c.saveSettings(s.copyWith(speak: v))))),
              ]),
            ),
          ]),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(children: [
            EscaCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const EscaCardTitle('What ESCA may use'),
                EscaRow(label: 'Board health', trailing: sw(s.allowed.contains('board'), (v) => allow('board', v))),
                EscaRow(label: 'Devices · read', trailing: sw(s.allowed.contains('devices.read'), (v) => allow('devices.read', v))),
                EscaRow(label: 'Devices · control (always asks)', trailing: sw(s.allowed.contains('devices.write'), (v) => allow('devices.write', v))),
                EscaRow(label: 'Camera events', last: true, trailing: sw(s.allowed.contains('camera'), (v) => allow('camera', v))),
              ]),
            ),
            const SizedBox(height: 16),
            EscaCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const EscaCardTitle('Privacy'),
                EscaRow(label: 'Keep chat history', trailing: sw(c.keepHistory, (v) => unawaited(escaAct(context, () => c.setPref('assistant.history', v))))),
                const EscaRow(label: 'When the board reaches L2', value: 'pause the language model'),
                EscaRow(
                  label: 'Clear history',
                  last: true,
                  trailing: EscaButton('Clear', ghost: true, compact: true, onPressed: () => unawaited(escaAct(context, c.clearHistory, done: 'History cleared'))),
                ),
              ]),
            ),
          ]),
        ),
      ]),
    ]);
  }
}
