import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../telemetry/telemetry.dart';
import '../handoff.dart';
import '../model.dart';
import '../sky/sky.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'ember.dart';
import 'guard.dart';
import 'nudge.dart';
import 'talk_ai.dart';
import 'talk_controller.dart';
import 'talk_engine.dart';
import 'talk_models_page.dart';
import 'talks.dart';

/// Talk it through: a friend-like AI, on this phone, that knows a little of
/// your diary. Under the night sky; its replies ink in as they're written.
class TalkPage extends StatefulWidget {
  const TalkPage({super.key, this.entryId, this.talkId, this.fresh = false, this.backend});

  /// Talk about this entry.
  final String? entryId;

  /// Carry on this saved talk.
  final String? talkId;

  /// A new talk, even if there's a recent one.
  final bool fresh;

  /// A stand-in for the model, in tests.
  final TalkBackend? backend;

  static Route<void> route({String? entryId, String? talkId, bool fresh = false}) => diaryRoute(
    (_) => TalkPage(entryId: entryId, talkId: talkId, fresh: fresh),
    name: '/diary/talk',
  );

  /// Into a talk, or to the model list first when there's no model yet.
  static void open(BuildContext context, {String? entryId}) {
    final ai = TalkAi.instance;
    Navigator.push(context, ai.usable != null ? route(entryId: entryId) : TalkModelsPage.route());
  }

  @override
  State<TalkPage> createState() => _TalkPageState();
}

class _TalkPageState extends State<TalkPage> {
  TalkController? _c;
  final _scroll = ScrollController();
  final _sky = SkyController();
  final _input = TextEditingController();
  final _focus = FocusNode();

  /// What's in the box, to tell a key pressed from the cursor moving.
  var _typed = '';

  /// Following the reply down as it's written, unless you've scrolled up.
  var _follow = true;
  var _dragged = false;
  Timer? _following;

  /// The list, kept as it is when the fade over it comes and goes.
  final _list = GlobalKey();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => _sky.at = Offset(0, -_scroll.offset * .6));
    _input.addListener(() {
      if (_input.text != _typed) {
        if (_input.text.length > _typed.length) Telemetry.typed();
        _typed = _input.text;
      }
      setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _begin());
  }

  Future<void> _begin({SavedTalk? talk, bool fresh = false}) async {
    final store = DiaryScope.read(context);
    final about = widget.entryId == null || fresh || talk != null ? null : store.entry(widget.entryId!);
    var resume = talk;
    if (resume == null && !fresh && widget.talkId != null) {
      resume = (await Talks.instance.all()).where((t) => t.id == widget.talkId).firstOrNull;
    }
    // From home, a talk from the last few hours carries on.
    if (resume == null && !fresh && !widget.fresh && about == null && widget.talkId == null) {
      final last = await Talks.instance.latest();
      if (last != null && DateTime.now().difference(last.lines.lastOrNull?.at ?? last.started) < const Duration(hours: 4)) resume = last;
    }
    if (!mounted) return;
    final old = _c;
    final c = TalkController(store, resume: resume, about: about, backend: widget.backend ?? const NativeTalkBackend())..addListener(_changed);
    c.written.addListener(_words);
    setState(() => _c = c);
    old?.removeListener(_changed);
    old?.written.removeListener(_words);
    old?.dispose();
    await c.loadNudgeState();
    await c.open();
    _toEnd(jump: true);
  }

  void _changed() {
    setState(() {});
    if (_follow) _toEnd();
  }

  /// More of the reply: only it is drawn again (it listens itself), and the
  /// list follows it down a few times a second rather than at every word.
  void _words() {
    if (!_follow || _following != null) return;
    _following = Timer(const Duration(milliseconds: 120), () {
      _following = null;
      if (mounted && _follow) _toEnd();
    });
  }

  /// Only your own scrolling decides whether the list follows the reply:
  /// up and away stops it, back to the end starts it again.
  bool _scrolled(ScrollNotification n) {
    if (n is ScrollStartNotification) _dragged = n.dragDetails != null;
    if ((n is ScrollUpdateNotification && n.dragDetails != null) || (n is ScrollEndNotification && _dragged)) {
      _follow = n.metrics.maxScrollExtent - n.metrics.pixels < 80;
    }
    return false;
  }

  void _toEnd({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      if (jump || MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(end);
      } else {
        _scroll.animateTo(end, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
      }
    });
  }

  void _send([String? text]) {
    final c = _c;
    final t = (text ?? _input.text).trim();
    if (c == null || t.isEmpty || c.phase == TalkPhase.replying || c.live != null) return;
    _input.clear();
    _follow = true;
    c.send(t);
    _toEnd();
  }

  @override
  void dispose() {
    _following?.cancel();
    _c?.removeListener(_changed);
    _c?.written.removeListener(_words);
    _c?.dispose();
    _scroll.dispose();
    _sky.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _showTalks() async {
    final picked = await showModalBottomSheet<SavedTalk>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _TalksSheet(current: _c?.talk.id),
    );
    if (picked != null && mounted) _begin(talk: picked);
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final busy = c != null && (c.phase == TalkPhase.replying || c.phase == TalkPhase.waking || c.live != null);
    final lines = c?.talk.lines ?? const <TalkLine>[];
    final list = lines.isEmpty || c == null
        ? null
        : NotificationListener<ScrollNotification>(
            key: _list,
            onNotification: _scrolled,
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
              itemCount: lines.length,
              itemBuilder: (context, i) =>
                  _Line(key: ObjectKey(lines[i]), line: lines[i], before: i > 0 ? lines[i - 1] : null, written: identical(lines[i], c.live) ? c.written : null),
            ),
          );
    return Scaffold(
      backgroundColor: Tone.page,
      resizeToAvoidBottomInset: true,
      body: _Busy(
        busy: busy,
        child: Stack(
          children: [
            // Held still while the AI loads or writes: on this phone it shares
            // the GPU with the screen, so the page draws as little as it can.
            Positioned.fill(
              child: Sky(controller: _sky, density: .8, brightness: .9, hold: busy),
            ),
            // The light the ember throws on the sky: brighter while it talks.
            Positioned(
              top: -120,
              left: -80,
              right: -80,
              height: 460,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 900),
                  curve: Curves.easeInOut,
                  opacity: c?.phase == TalkPhase.replying ? 1 : .45,
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(colors: [Color(0x26F0B46A), Color(0x14E88A9A), Color(0x0A9D8DF1), Color(0x00121319)], stops: [0, .35, .6, 1]),
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  _Header(onBack: () => Navigator.maybePop(context), onTalks: _showTalks, onNew: lines.isEmpty ? null : () => _begin(fresh: true), busy: busy),
                  Expanded(
                    child: c == null
                        ? const SizedBox()
                        : list == null
                        ? _Empty(c: c, onSay: _send)
                        // While it's busy the lines are simply cut at the top: the
                        // fade is a mask over the whole list, drawn again every frame.
                        : busy
                        ? list
                        : ShaderMask(
                            // Lines fade as they go under the header.
                            shaderCallback: (r) => const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x00000000), Color(0xFF000000)],
                              stops: [0, .06],
                            ).createShader(r),
                            blendMode: BlendMode.dstIn,
                            child: list,
                          ),
                  ),
                  if (c != null && c.phase != TalkPhase.noModel)
                    _Composer(controller: _input, focus: _focus, replying: c.phase == TalkPhase.replying || c.live != null, onSend: _send, onStop: c.stop),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The AI is loading or writing. On the phone it shares the GPU with the
/// screen, so until it's done the page drops what costs that most: blurred
/// glows, a turning ember, a moving sky. Everything comes back after.
class _Busy extends InheritedWidget {
  const _Busy({required this.busy, required super.child});

  final bool busy;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Busy>()?.busy ?? false;

  @override
  bool updateShouldNotify(_Busy old) => old.busy != busy;
}

class _Header extends StatelessWidget {
  const _Header({required this.onBack, required this.onTalks, required this.onNew, required this.busy});

  final VoidCallback onBack;
  final VoidCallback onTalks;
  final VoidCallback? onNew;
  final bool busy;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
    child: Row(
      children: [
        RoundButton(icon: FluentIcons.arrow_left_24_regular, label: 'Back', onTap: onBack),
        Expanded(
          child: Column(
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    // Always still: it's always in view, and while it's working it
                    // only brightens (turning then costs the AI's GPU time).
                    child: Center(child: Ember(size: 18, energy: busy ? 1 : 0, animate: false)),
                  ),
                  const SizedBox(width: 6),
                  Text('Talk it through', style: Txt.sans(15, weight: FontWeight.w600)),
                ],
              ),
              const SizedBox(height: 2),
              // Always in view: it's an AI, and where it runs.
              Text('AI · ONLY ON THIS PHONE', style: Txt.caps(color: Tone.faint, size: 9.5)),
            ],
          ),
        ),
        RoundButton(icon: FluentIcons.history_24_regular, label: 'Your talks', color: Tone.soft, onTap: onTalks),
        RoundButton(icon: FluentIcons.compose_24_regular, label: 'New talk', color: onNew == null ? Tone.dim : Tone.soft, onTap: onNew),
      ],
    ),
  );
}

/// Before anything's said: the ember, a question, and a few ways to start.
class _Empty extends StatelessWidget {
  const _Empty({required this.c, required this.onSay});

  final TalkController c;
  final ValueChanged<String> onSay;

  static String greeting(int h) => h < 5
      ? 'Still up?'
      : h < 12
      ? 'How’s the morning?'
      : h < 18
      ? 'How’s today going?'
      : h < 22
      ? 'How was today?'
      : 'Still up?';

  @override
  Widget build(BuildContext context) {
    final about = c.about;
    final phase = c.phase;
    final starters = about != null ? const ['Let’s talk about this'] : const ['Today was a lot', 'Something good happened', 'I keep thinking about something'];
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight - 24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Ember(
                size: 120,
                energy: phase == TalkPhase.waking ? .6 : 0,
                dim: phase == TalkPhase.noModel || phase == TalkPhase.failed,
                // Still while the model loads: it needs the GPU.
                animate: !_Busy.of(context),
              ),
              const SizedBox(height: 28),
              Text(
                switch (phase) {
                  TalkPhase.noModel => 'Choose a model first',
                  TalkPhase.failed => 'It couldn’t start',
                  _ => about != null ? 'This one?' : greeting(DateTime.now().hour),
                },
                textAlign: TextAlign.center,
                style: Txt.serif(30, height: 1.2),
              ),
              const SizedBox(height: 10),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 400),
                child: Text(
                  switch (phase) {
                    TalkPhase.waking => 'Waking up…',
                    TalkPhase.noModel => 'It runs on your phone, so it needs a download.',
                    TalkPhase.failed => 'This phone may not have enough free memory. Close a few apps and try again.',
                    _ => 'I’m an AI, here only on your phone.',
                  },
                  key: ValueKey(phase),
                  textAlign: TextAlign.center,
                  style: Txt.sans(14, color: Tone.sub, height: 1.5),
                ),
              ),
              if (c.loaded case final l? when phase == TalkPhase.ready || phase == TalkPhase.replying)
                ListenableBuilder(
                  listenable: TalkAi.instance,
                  builder: (context, _) {
                    final ai = TalkAi.instance;
                    if (!ai.details) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Text(
                        [ai.usable?.name, whereLabel(l.mode, l.threads), if (l.ms > 0) 'loaded in ${seconds(l.ms)}'].nonNulls.join(' · '),
                        textAlign: TextAlign.center,
                        style: _figures(Txt.sans(12, color: Tone.faint)),
                      ),
                    );
                  },
                ),
              if (about != null) ...[const SizedBox(height: 24), _EntryQuote(about)],
              const SizedBox(height: 28),
              if (phase == TalkPhase.noModel)
                BigButton(label: 'Choose a model', onTap: () => Navigator.pushReplacement(context, TalkModelsPage.route()))
              else if (phase == TalkPhase.failed)
                BigButton(
                  label: 'Try again',
                  onTap: () => Navigator.pushReplacement(context, TalkPage.route(entryId: about?.id)),
                )
              else
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final s in starters) _Starter(s, onTap: () => onSay(s))],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Starter extends StatelessWidget {
  const _Starter(this.text, {required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Material(
      color: Tone.card.withValues(alpha: .7),
      shape: const StadiumBorder(side: BorderSide(color: Tone.edge)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Text(text, style: Txt.sans(14, color: Tone.soft)),
        ),
      ),
    ),
  );
}

/// The entry a talk started from, as a quiet quote.
class _EntryQuote extends StatelessWidget {
  const _EntryQuote(this.e);

  final Entry e;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
    decoration: BoxDecoration(
      color: Tone.card.withValues(alpha: .75),
      borderRadius: BorderRadius.circular(18),
      border: const Border(left: BorderSide(color: Tone.amber, width: 2)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(e.date.label.toUpperCase(), style: Txt.caps(color: Tone.amber, size: 10.5)),
        const SizedBox(height: 8),
        Text(
          e.text.trim(),
          maxLines: 5,
          overflow: TextOverflow.ellipsis,
          style: Txt.serif(15.5, height: 1.55, color: Tone.soft),
        ),
      ],
    ),
  );
}

/// One line of the talk: yours, its reply, or one of the app's cards.
class _Line extends StatelessWidget {
  const _Line({super.key, required this.line, required this.before, this.written});

  final TalkLine line;
  final TalkLine? before;

  /// The words so far, while this is the reply being written.
  final ValueListenable<String>? written;

  @override
  Widget build(BuildContext context) {
    final gap = before == null ? 0.0 : (before!.who == line.who ? 10.0 : 22.0);
    final child = switch (line.who) {
      Who.you => _Yours(line),
      Who.ai => _Reply(line, written: written, after: before),
      Who.crisis => _CrisisCard(line),
      Who.nudge => _NudgeCard(line),
    };
    return Padding(
      padding: EdgeInsets.only(top: gap),
      child: _Arrive(child: child),
    );
  }
}

/// Lines float up into place as they arrive.
class _Arrive extends StatelessWidget {
  const _Arrive({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 14 * (1 - t)), child: child),
      ),
      child: child,
    );
  }
}

class _Yours extends StatelessWidget {
  const _Yours(this.line);

  final TalkLine line;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .78),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 11, 16, 12),
        decoration: BoxDecoration(
          color: Tone.raised.withValues(alpha: .92),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomLeft: Radius.circular(20),
            bottomRight: Radius.circular(6),
          ),
          border: Border.all(color: Tone.edge.withValues(alpha: .7)),
        ),
        child: SelectableText(line.text, style: Txt.sans(15.5, height: 1.45)),
      ),
    ),
  );
}

/// Its reply: no bubble, just words on the sky, inking in as they come.
class _Reply extends StatelessWidget {
  const _Reply(this.line, {required this.written, required this.after});

  final TalkLine line;
  final ValueListenable<String>? written;
  final TalkLine? after;

  Widget _words(String text, {required bool live}) => live && text.isEmpty
      ? Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('Thinking', style: Txt.sans(13, color: Tone.faint)),
        )
      : Semantics(
          liveRegion: live,
          child: InkText(text, live: live, style: Txt.serif(17.5, height: 1.6)),
        );

  @override
  Widget build(BuildContext context) {
    final w = written;
    final live = w != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 22,
              height: 27,
              // Lit but still while it writes: the words are what move.
              child: Center(child: live ? const Ember(size: 22, energy: 1, animate: false) : EmberDot(size: 8, glow: !_Busy.of(context))),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: w == null
                  ? _words(line.text, live: false)
                  : ValueListenableBuilder<String>(valueListenable: w, builder: (context, text, _) => _words(text, live: true)),
            ),
          ],
        ),
        if (line.stopped)
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 4),
            child: Text('Stopped', style: Txt.sans(12, color: Tone.dim)),
          ),
        if (!live && line.stats != null)
          ListenableBuilder(
            listenable: TalkAi.instance,
            builder: (context, _) =>
                TalkAi.instance.details ? Padding(padding: const EdgeInsets.only(left: 32, top: 8), child: SpeedLine(line.stats!)) : const SizedBox.shrink(),
          ),
        if (after?.concern == true && !live) const Padding(padding: EdgeInsets.only(left: 32, top: 12), child: _HelpStrip()),
      ],
    );
  }
}

String? _country(BuildContext context) => TalkAi.instance.device?.country ?? Localizations.maybeLocaleOf(context)?.countryCode;

/// Beside a reply to something heavy: someone to talk to, if it's needed.
class _HelpStrip extends StatelessWidget {
  const _HelpStrip();

  @override
  Widget build(BuildContext context) {
    final h = helplinesFor(_country(context));
    final line = h.lines.firstOrNull;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: Tone.warm.withValues(alpha: .85),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Tone.warmEdge),
      ),
      child: Row(
        children: [
          const Icon(FluentIcons.heart_16_regular, size: 16, color: Tone.amber),
          const SizedBox(width: 10),
          Expanded(
            child: Text('If it’s too heavy, people are there to listen.', style: Txt.sans(13, color: Tone.soft, height: 1.4)),
          ),
          TextButton(
            onPressed: () => line != null ? TalkEngine.dial(line.number) : TalkEngine.web(Helplines.directory),
            child: Text(
              line != null ? 'Call ${line.number}' : 'Find one',
              style: Txt.sans(13.5, color: Tone.amber, weight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// Instead of a reply: talk to a person now. Warm and calm, not alarming.
class _CrisisCard extends StatelessWidget {
  const _CrisisCard(this.line);

  final TalkLine line;

  @override
  Widget build(BuildContext context) {
    final h = helplinesFor(_country(context));
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
      decoration: BoxDecoration(
        color: Tone.warm,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Tone.warmEdge),
        boxShadow: _Busy.of(context) ? null : [BoxShadow(color: Tone.amber.withValues(alpha: .08), blurRadius: 40)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Align(
            alignment: Alignment.centerLeft,
            child: Icon(FluentIcons.heart_24_filled, color: Tone.amber, size: 22),
          ),
          const SizedBox(height: 12),
          Text(line.text, style: Txt.serif(17.5, height: 1.55)),
          const SizedBox(height: 18),
          for (final l in h.lines) ...[
            BigButton(label: 'Call ${l.name} · ${l.number}', icon: FluentIcons.call_20_regular, onTap: () => TalkEngine.dial(l.number)),
            const SizedBox(height: 8),
          ],
          if (h.emergency != null) ...[
            BigButton(label: 'Emergency · ${h.emergency}', primary: h.lines.isEmpty, icon: FluentIcons.call_20_regular, onTap: () => TalkEngine.dial(h.emergency!)),
            const SizedBox(height: 8),
          ],
          if (h.lines.isEmpty && h.emergency == null) ...[
            BigButton(label: 'Find a helpline near you', icon: FluentIcons.globe_20_regular, onTap: () => TalkEngine.web(Helplines.directory)),
            const SizedBox(height: 4),
          ] else
            TextButton(
              onPressed: () => TalkEngine.web(Helplines.directory),
              child: Text(
                'Other helplines',
                style: Txt.sans(14, color: Tone.sub, weight: FontWeight.w500),
              ),
            ),
          Text(
            'Free and private. If you’re in danger now, call emergency services.',
            textAlign: TextAlign.center,
            style: Txt.sans(12, color: Tone.faint, height: 1.45),
          ),
        ],
      ),
    );
  }
}

/// The nudge: a lighter day with someone, like a postcard, and a way to
/// say hi.
class _NudgeCard extends StatefulWidget {
  const _NudgeCard(this.line);

  final TalkLine line;

  @override
  State<_NudgeCard> createState() => _NudgeCardState();
}

class _NudgeCardState extends State<_NudgeCard> {
  var _later = false;

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    final p = store.person(widget.line.person ?? '');
    final e = store.entry(widget.line.entry ?? '');
    if (p == null || e == null) return const SizedBox.shrink();
    final n = Nudge(p, e);
    final when = relativeDay(e.date);
    return Padding(
      padding: const EdgeInsets.only(left: 32),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Tone.card.withValues(alpha: .9),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Tone.edge),
          boxShadow: _Busy.of(context) ? null : [BoxShadow(color: p.color.withValues(alpha: .10), blurRadius: 30)],
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 3, color: p.color),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Dot(p.color),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('${p.called.toUpperCase()} · $when', style: Txt.caps(color: Tone.sub, size: 10.5)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        e.text.trim(),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Txt.serif(15.5, height: 1.55, color: Tone.soft, style: FontStyle.italic),
                      ),
                      const SizedBox(height: 12),
                      if (_later)
                        Text('Maybe another time.', style: Txt.sans(13, color: Tone.faint))
                      else
                        Row(
                          children: [
                            Semantics(
                              container: true,
                              button: true,
                              child: Material(
                                color: Tone.amber,
                                shape: const StadiumBorder(),
                                child: InkWell(
                                  customBorder: const StadiumBorder(),
                                  onTap: () => Handoff.send(n.hello),
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(14, 9, 16, 9),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(FluentIcons.hand_wave_16_regular, size: 16, color: Tone.onAmber),
                                        const SizedBox(width: 6),
                                        Text(
                                          'Say hi to ${p.called}',
                                          style: Txt.sans(13.5, color: Tone.onAmber, weight: FontWeight.w600),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            TextButton(
                              onPressed: () => setState(() => _later = true),
                              child: Text('Not now', style: Txt.sans(13.5, color: Tone.sub)),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Where you write: a frosted pill over the sky, lit at the edge while
/// you type. Send turns into Stop while it replies.
class _Composer extends StatelessWidget {
  const _Composer({required this.controller, required this.focus, required this.replying, required this.onSend, required this.onStop});

  final TextEditingController controller;
  final FocusNode focus;
  final bool replying;
  final VoidCallback onSend;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final empty = controller.text.trim().isEmpty;
    final busy = _Busy.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
      child: ListenableBuilder(
        listenable: focus,
        builder: (context, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          padding: const EdgeInsets.all(1.2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            gradient: focus.hasFocus ? const LinearGradient(colors: [Tone.amber, emberRose, emberViolet]) : const LinearGradient(colors: [Tone.edge, Tone.edge]),
            // The glow waits while the AI is busy; the lit edge stays.
            boxShadow: focus.hasFocus && !busy ? [BoxShadow(color: emberRose.withValues(alpha: .12), blurRadius: 24)] : null,
          ),
          // Over the sky alone (the talk scrolls above it, not under), so a
          // near-solid fill looks the same as frosted glass, without blurring
          // the sky again every frame it moves.
          child: ClipRRect(
            borderRadius: BorderRadius.circular(27),
            child: ColoredBox(
              color: Tone.card.withValues(alpha: .94),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 6, 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: TextField(
                          controller: controller,
                          focusNode: focus,
                          minLines: 1,
                          maxLines: 5,
                          textCapitalization: TextCapitalization.sentences,
                          style: Txt.sans(16, height: 1.4),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: 'Say what’s on your mind',
                            hintStyle: Txt.sans(16, color: Tone.faint),
                            contentPadding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                          onSubmitted: (_) => onSend(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: _SendButton(replying: replying, empty: empty, onSend: onSend, onStop: onStop),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.replying, required this.empty, required this.onSend, required this.onStop});

  final bool replying;
  final bool empty;
  final VoidCallback onSend;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final on = replying || !empty;
    return Semantics(
      button: true,
      label: replying ? 'Stop' : 'Send',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: on ? Tone.amber : Tone.raised,
          boxShadow: on && !_Busy.of(context) ? [BoxShadow(color: Tone.amber.withValues(alpha: .35), blurRadius: 16)] : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: replying ? onStop : (empty ? null : onSend),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: Icon(
                replying ? FluentIcons.stop_16_filled : FluentIcons.arrow_up_20_filled,
                key: ValueKey(replying),
                size: replying ? 16 : 20,
                color: on ? Tone.onAmber : Tone.faint,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Your earlier talks, newest first.
class _TalksSheet extends StatefulWidget {
  const _TalksSheet({required this.current});

  final String? current;

  @override
  State<_TalksSheet> createState() => _TalksSheetState();
}

class _TalksSheetState extends State<_TalksSheet> {
  List<SavedTalk>? _talks;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final t = await Talks.instance.all();
    if (mounted) setState(() => _talks = t);
  }

  Future<void> _deleteAll() async {
    if (await confirm(context, title: 'Delete all talks?', body: 'They’re only on this phone, so they’ll be gone for good.', action: 'Delete')) {
      await Talks.instance.deleteAll();
      if (mounted) Navigator.pop(context);
    }
  }

  String _when(DateTime t) {
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
    final at = clock(context, t.hour * 60 + t.minute);
    if (days == 0) return 'Today, $at';
    if (days == 1) return 'Yesterday, $at';
    return '${t.day} ${monthName(t.month).substring(0, 3)}${t.year == now.year ? '' : ' ${t.year}'}';
  }

  @override
  Widget build(BuildContext context) {
    final talks = _talks;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 12, 8),
              child: Row(
                children: [
                  Expanded(child: Text('Your talks', style: Txt.serif(22))),
                  if (talks != null && talks.isNotEmpty)
                    TextButton(
                      onPressed: _deleteAll,
                      child: Text(
                        'Delete all',
                        style: Txt.sans(14, color: Tone.sub, weight: FontWeight.w500),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('Kept only on this phone. Not in backups.', style: Txt.sans(13, color: Tone.faint)),
            ),
            if (talks == null)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
              )
            else if (talks.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
                child: Text('Nothing yet.', style: Txt.sans(15, color: Tone.sub)),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 12),
                  itemCount: talks.length,
                  itemBuilder: (context, i) {
                    final t = talks[i];
                    return Dismissible(
                      key: ValueKey(t.id),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 24),
                        color: const Color(0x33F2766B),
                        child: const Icon(FluentIcons.delete_20_regular, color: Color(0xFFF2766B)),
                      ),
                      onDismissed: (_) {
                        Talks.instance.delete(t.id);
                        setState(() => talks.removeAt(i));
                      },
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                        leading: t.id == widget.current ? const EmberDot(size: 10) : const SizedBox(width: 10),
                        minLeadingWidth: 10,
                        title: Text(
                          t.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Txt.sans(15, weight: FontWeight.w500),
                        ),
                        subtitle: Text(_when(t.started), style: Txt.sans(13, color: Tone.sub)),
                        onTap: () => Navigator.pop(context, t),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Talk it through from the home screen: the ember, still, in a round
/// button. Hidden on phones that can't run any model.
class TalkButton extends StatelessWidget {
  const TalkButton({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: TalkAi.instance,
    builder: (context, _) {
      if (!TalkAi.instance.possible) return const SizedBox.shrink();
      return Semantics(
        button: true,
        label: 'Talk it through',
        excludeSemantics: true,
        child: Material(
          color: Tone.card,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => TalkPage.open(context),
            child: const SizedBox(width: 44, height: 44, child: Center(child: Ember(size: 24, animate: false))),
          ),
        ),
      );
    },
  );
}

/// "Talk about this", on an entry, once there's a model to talk to.
class TalkAboutButton extends StatelessWidget {
  const TalkAboutButton({super.key, required this.entryId});

  final String entryId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: TalkAi.instance,
    builder: (context, _) {
      if (TalkAi.instance.usable == null) return const SizedBox.shrink();
      return Semantics(
        button: true,
        child: Material(
          color: Colors.transparent,
          shape: const StadiumBorder(side: BorderSide(color: Tone.edge)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => TalkPage.open(context, entryId: entryId),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Ember(size: 18, animate: false),
                  const SizedBox(width: 6),
                  Text(
                    'Talk about this',
                    style: Txt.sans(14, color: Tone.soft, weight: FontWeight.w500),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// "GPU + drafter", "GPU", "CPU · 4 threads".
String whereLabel(String mode, int threads) => switch (mode) {
  'gpu+mtp' => 'GPU + drafter',
  'gpu' => 'GPU',
  _ => threads > 0 ? 'CPU · $threads threads' : 'CPU',
};

/// "0.42 s", "1.8 s", "12 s".
String seconds(int ms) => ms < 1000
    ? '${(ms / 1000).toStringAsFixed(2)} s'
    : ms < 10000
    ? '${(ms / 1000).toStringAsFixed(1)} s'
    : '${(ms / 1000).round()} s';

String _thousands(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');

TextStyle _figures(TextStyle s) => s.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

/// Under a reply, with speed details on: where it ran, how soon it began,
/// how fast it wrote and read, and how full the talk's window is.
class SpeedLine extends StatelessWidget {
  const SpeedLine(this.s, {super.key});

  final ReplyStats s;

  @override
  Widget build(BuildContext context) {
    final rate = s.rate;
    final parts = [
      if (s.firstMs != null) '${seconds(s.firstMs!)} to first word',
      if (rate != null) '${rate.toStringAsFixed(rate < 10 ? 1 : 0)} tok/s',
      if (s.read != null && s.readRate != null) 'read ${s.read} at ${s.readRate!.round()}/s',
      if (s.window != null) '${_thousands(s.window!)} / ${_thousands(s.max)} tokens',
    ];
    final where = whereLabel(s.mode, s.threads);
    return Semantics(
      label: 'Ran on $where. ${parts.join(', ')}',
      excludeSemantics: true,
      child: Text.rich(
        TextSpan(
          style: _figures(Txt.sans(11.5, color: Tone.faint, height: 1.7)),
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Container(
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.fromLTRB(7, 2, 7, 3),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), color: s.gpu ? Tone.amber.withValues(alpha: .14) : Tone.edge.withValues(alpha: .6)),
                child: Text(where.toUpperCase(), style: Txt.caps(color: s.gpu ? Tone.amber : Tone.sub, size: 9.5)),
              ),
            ),
            // Each figure kept whole: lines break only between them.
            TextSpan(text: parts.map((p) => p.replaceAll(' ', '\u00A0')).join('  ·  ')),
          ],
        ),
      ),
    );
  }
}
