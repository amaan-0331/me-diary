import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../telemetry/telemetry.dart';
import '../handoff.dart';
import '../model.dart';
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
/// your diary.
///
/// Built around the phone's graphics chip, which the AI uses while it loads
/// and writes, so the screen draws as little as it can then:
/// - a plain page, with nothing laid over the words (no masks, no blurs);
/// - a talk that grows up from where you write, so nothing scrolls after
///   the reply;
/// - the reply's words landing in small batches, about ten a second, with
///   no frames drawn in between;
/// - the moving parts (the ember turning, the ripple when a reply is done)
///   only while it's idle.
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
  final _input = TextEditingController();
  final _focus = FocusNode();

  /// What's in the box, to tell a key pressed from the cursor moving.
  var _typed = '';

  /// At (or near) the newest line. Scrolled up to read, the reply's new
  /// words wait (nothing is drawn) and a pill offers the way back down.
  final _atEnd = ValueNotifier(true);

  /// Your message just sent: it slides up into place.
  TalkLine? _sent;

  /// The reply being written a moment ago, and the one that just finished:
  /// its mark ripples once.
  TalkLine? _wasLive;
  TalkLine? _finished;
  Timer? _settle;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => _atEnd.value = !_scroll.hasClients || _scroll.offset < 48);
    // Only the composer draws again as you type: it listens itself.
    _input.addListener(() {
      if (_input.text == _typed) return;
      if (_input.text.length > _typed.length) Telemetry.typed();
      _typed = _input.text;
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
    setState(() {
      _c = c;
      _sent = _wasLive = _finished = null;
    });
    old?.removeListener(_changed);
    old?.dispose();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    await c.loadNudgeState();
    await c.open();
  }

  void _changed() {
    final c = _c!;
    final was = _wasLive;
    _wasLive = c.live;
    // A reply written to the end (not stopped, not one of the app's own):
    // a ripple from its mark and a light tap, now the AI's done with the GPU.
    if (was != null && c.live == null && !was.stopped && !was.fixed && was.text.trim().isNotEmpty) {
      _finished = was;
      _sent = null;
      HapticFeedback.lightImpact();
      _settle?.cancel();
      _settle = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _finished = null);
      });
    }
    setState(() {});
  }

  void _send([String? text]) {
    final c = _c;
    final t = (text ?? _input.text).trim();
    if (c == null || t.isEmpty || c.phase == TalkPhase.replying || c.live != null) return;
    _input.clear();
    c.send(t);
    _sent = c.talk.lines.lastWhere((l) => l.who == Who.you, orElse: () => c.talk.lines.last);
    // Down to the newest at once: one frame, not a scroll animated while the
    // AI starts reading.
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
  }

  void _toLatest() {
    if (!_scroll.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context) || _scroll.offset > 2400) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    _settle?.cancel();
    _c?.removeListener(_changed);
    _c?.dispose();
    _scroll.dispose();
    _input.dispose();
    _focus.dispose();
    _atEnd.dispose();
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
    final lines = c?.talk.lines ?? const <TalkLine>[];
    final replying = c != null && (c.phase == TalkPhase.replying || c.live != null);
    final aboutId = c?.about?.id ?? c?.talk.about;
    final about = aboutId == null ? null : DiaryScope.read(context).entry(aboutId);
    return Scaffold(
      backgroundColor: Tone.page,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Column(
          children: [
            _Header(onBack: () => Navigator.maybePop(context), onTalks: _showTalks, onNew: lines.isEmpty ? null : () => _begin(fresh: true)),
            if (about != null && lines.isNotEmpty) _AboutChip(about),
            Expanded(
              child: c == null
                  ? const SizedBox()
                  : lines.isEmpty
                  ? _Empty(c: c, onSay: _send)
                  : Stack(
                      children: [
                        // Newest at the bottom, by where you write: a reply grows
                        // upward in place, and nothing has to scroll after it.
                        ListView.builder(
                          controller: _scroll,
                          reverse: true,
                          padding: const EdgeInsets.fromLTRB(20, 28, 20, 18),
                          itemCount: lines.length + 1,
                          itemBuilder: (context, i) {
                            if (i == lines.length) return _Dateline(c.talk.started);
                            final at = lines.length - 1 - i;
                            final line = lines[at];
                            return _Line(
                              key: ObjectKey(line),
                              line: line,
                              before: at > 0 ? lines[at - 1] : null,
                              written: identical(line, c.live) ? c.written : null,
                              following: _atEnd,
                              arrive: identical(line, _sent),
                              finished: identical(line, _finished),
                            );
                          },
                        ),
                        // Lines fade into the page at the top: a strip of the page's
                        // own colour over them, not a mask redrawn every frame.
                        const Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: 36,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Tone.page, Color(0x00121319)]),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 10,
                          child: Center(
                            child: _LatestPill(atEnd: _atEnd, live: c.live != null, onTap: _toLatest),
                          ),
                        ),
                      ],
                    ),
            ),
            if (c != null && c.phase != TalkPhase.noModel)
              _Composer(controller: _input, focus: _focus, waking: c.phase == TalkPhase.waking, replying: replying, onSend: _send, onStop: c.stop),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onBack, required this.onTalks, required this.onNew});

  final VoidCallback onBack;
  final VoidCallback onTalks;
  final VoidCallback? onNew;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
    child: Row(
      children: [
        RoundButton(icon: FluentIcons.arrow_left_24_regular, label: 'Back', onTap: onBack),
        Expanded(
          child: Column(
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const EmberDot(size: 9, glow: false),
                  const SizedBox(width: 8),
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

/// The entry this talk is about, kept small under the header. Tap for more.
class _AboutChip extends StatefulWidget {
  const _AboutChip(this.e);

  final Entry e;

  @override
  State<_AboutChip> createState() => _AboutChipState();
}

class _AboutChipState extends State<_AboutChip> {
  var _open = false;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
    child: Semantics(
      button: true,
      expanded: _open,
      child: Material(
        color: Tone.card,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => setState(() => _open = !_open),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 9, 10, 10),
            decoration: const BoxDecoration(
              border: Border(left: BorderSide(color: Tone.amber, width: 2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('ABOUT · ${widget.e.date.label.toUpperCase()}', style: Txt.caps(color: Tone.amber, size: 10)),
                    ),
                    Icon(_open ? FluentIcons.chevron_up_20_regular : FluentIcons.chevron_down_20_regular, size: 16, color: Tone.faint),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  widget.e.text.trim(),
                  maxLines: _open ? 8 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: Txt.serif(14.5, height: 1.5, color: Tone.soft),
                ),
              ],
            ),
          ),
        ),
      ),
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
                // Lit but still while the model loads: that needs the GPU.
                animate: phase != TalkPhase.waking,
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
              Text(
                switch (phase) {
                  TalkPhase.waking => 'Waking up…',
                  TalkPhase.noModel => 'It runs on your phone, so it needs a download.',
                  TalkPhase.failed => 'This phone may not have enough free memory. Close a few apps and try again.',
                  _ => 'I’m an AI, here only on your phone.',
                },
                textAlign: TextAlign.center,
                style: Txt.sans(14, color: Tone.sub, height: 1.5),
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
      color: Tone.card,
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

/// Where the talk begins, like the date at the top of a letter.
class _Dateline extends StatelessWidget {
  const _Dateline(this.started);

  final DateTime started;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day).difference(DateTime(started.year, started.month, started.day)).inDays;
    final day = days == 0
        ? 'Today'
        : days == 1
        ? 'Yesterday'
        : '${started.day} ${monthName(started.month)}${started.year == now.year ? '' : ' ${started.year}'}';
    final rule = Expanded(child: Container(height: 1, color: Tone.rule));
    return Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: Row(
        children: [
          rule,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Text('${day.toUpperCase()} · ${clock(context, started.hour * 60 + started.minute)}', style: Txt.caps(color: Tone.faint, size: 10)),
          ),
          rule,
        ],
      ),
    );
  }
}

/// One line of the talk: yours, its reply, or one of the app's cards.
class _Line extends StatelessWidget {
  const _Line({super.key, required this.line, required this.before, required this.following, this.written, this.arrive = false, this.finished = false});

  final TalkLine line;
  final TalkLine? before;

  /// The words so far, while this is the reply being written.
  final ValueListenable<String>? written;
  final ValueListenable<bool> following;

  /// Just sent: slides up into place.
  final bool arrive;

  /// Just written to the end: its mark ripples.
  final bool finished;

  @override
  Widget build(BuildContext context) {
    final gap = before == null ? 0.0 : (before!.who == line.who ? 10.0 : 24.0);
    final child = switch (line.who) {
      Who.you => _Yours(line),
      Who.ai => _Reply(line, written: written, following: following, after: before, finished: finished),
      Who.crisis => _CrisisCard(line),
      Who.nudge => _NudgeCard(line),
    };
    return Padding(
      padding: EdgeInsets.only(top: gap),
      child: arrive ? _Arrive(child: child) : child,
    );
  }
}

/// Your message rises into place. Moved, never faded: a fade would draw it
/// into a layer of its own for every frame of it.
class _Arrive extends StatelessWidget {
  const _Arrive({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Transform.translate(offset: Offset(0, 16 * (1 - t)), child: child),
      child: child,
    );
  }
}

/// Long press: the words to the clipboard.
Future<void> _copy(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  HapticFeedback.selectionClick();
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(content: Text('Copied'), duration: Duration(seconds: 2)));
}

class _Yours extends StatelessWidget {
  const _Yours(this.line);

  final TalkLine line;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .8),
      child: Semantics(
        onLongPressHint: 'Copy',
        child: GestureDetector(
          onLongPress: () => _copy(context, line.text),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 11, 16, 12),
            decoration: const BoxDecoration(
              color: Tone.raised,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(20),
                topRight: Radius.circular(20),
                bottomLeft: Radius.circular(20),
                bottomRight: Radius.circular(6),
              ),
            ),
            child: Text(line.text, style: Txt.sans(15.5, height: 1.45)),
          ),
        ),
      ),
    ),
  );
}

final _replyStyle = Txt.serif(17.5, height: 1.62);

/// Its reply: no bubble, just words on the page, beside the ember's mark.
class _Reply extends StatelessWidget {
  const _Reply(this.line, {required this.written, required this.following, required this.after, required this.finished});

  final TalkLine line;
  final ValueListenable<String>? written;
  final ValueListenable<bool> following;
  final TalkLine? after;
  final bool finished;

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
              height: 28,
              child: Center(
                child: _Mark(live: live, ripple: finished),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: w != null
                  ? _LiveWords(written: w, following: following)
                  : Semantics(
                      onLongPressHint: 'Copy',
                      child: GestureDetector(
                        onLongPress: () => _copy(context, line.text),
                        child: Text(line.text, style: _replyStyle),
                      ),
                    ),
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

/// The ember's mark beside each reply: a still dot (lit with a ring while
/// it writes), and one soft ripple of its light when a reply is done.
class _Mark extends StatefulWidget {
  const _Mark({required this.live, required this.ripple});

  final bool live;
  final bool ripple;

  @override
  State<_Mark> createState() => _MarkState();
}

class _MarkState extends State<_Mark> with SingleTickerProviderStateMixin {
  late final _ring = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void initState() {
    super.initState();
    if (widget.ripple) WidgetsBinding.instance.addPostFrameCallback((_) => _play());
  }

  @override
  void didUpdateWidget(_Mark old) {
    super.didUpdateWidget(old);
    if (widget.ripple && !old.ripple) _play();
  }

  void _play() {
    if (!mounted || MediaQuery.disableAnimationsOf(context)) return;
    _ring.forward(from: 0);
  }

  @override
  void dispose() {
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _RipplePainter(_ring),
        child: widget.live
            ? Container(
                width: 14,
                height: 14,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Tone.amber.withValues(alpha: .55), width: 1.2),
                ),
                child: const EmberDot(size: 8, glow: false),
              )
            : const EmberDot(size: 8, glow: false),
      ),
    ),
  );
}

/// A wash of the ember's light and a thin ring, going out and fading.
class _RipplePainter extends CustomPainter {
  _RipplePainter(this.t) : super(repaint: t);

  final Animation<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    final v = t.value;
    if (v <= 0 || v >= 1) return;
    final c = size.center(Offset.zero);
    final e = Curves.easeOutCubic.transform(v);
    final fade = 1 - Curves.easeIn.transform(v);
    final wash = 6 + 20 * e;
    canvas.drawCircle(
      c,
      wash,
      Paint()
        ..shader = ui.Gradient.radial(
          c,
          wash,
          [Tone.amber.withValues(alpha: .26 * fade), emberRose.withValues(alpha: .12 * fade), emberViolet.withValues(alpha: 0)],
          const [0, .5, 1],
        ),
    );
    canvas.drawCircle(
      c,
      5 + 24 * e,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Tone.amber.withValues(alpha: .5 * fade),
    );
  }

  @override
  bool shouldRepaint(_RipplePainter old) => old.t != t;
}

/// The reply as it's written, landing in small batches about ten times a
/// second: one frame for each, none in between. The newest batch is warm,
/// the one before it half cooled, the rest the page's cream: ink drying,
/// without a frame spent on the drying.
class _LiveWords extends StatefulWidget {
  const _LiveWords({required this.written, required this.following});

  final ValueListenable<String> written;

  /// False while you've scrolled up to read: the words wait till you're back.
  final ValueListenable<bool> following;

  @override
  State<_LiveWords> createState() => _LiveWordsState();
}

class _LiveWordsState extends State<_LiveWords> {
  static const _beat = Duration(milliseconds: 100);
  static final _fresh = Color.lerp(Tone.amber, Tone.text, .2)!;
  static final _cooling = Color.lerp(Tone.amber, Tone.text, .6)!;

  var _shown = '';

  /// Where the batch before the newest starts, and where the newest starts.
  var _older = 0;
  var _newest = 0;
  Timer? _next;

  @override
  void initState() {
    super.initState();
    // Built again (scrolled back into view): what's there is simply there.
    _shown = widget.written.value;
    _older = _newest = _shown.length;
    widget.written.addListener(_arrived);
    widget.following.addListener(_arrived);
  }

  @override
  void didUpdateWidget(_LiveWords old) {
    super.didUpdateWidget(old);
    if (old.written != widget.written) {
      old.written.removeListener(_arrived);
      widget.written.addListener(_arrived);
    }
    if (old.following != widget.following) {
      old.following.removeListener(_arrived);
      widget.following.addListener(_arrived);
    }
  }

  @override
  void dispose() {
    _next?.cancel();
    widget.written.removeListener(_arrived);
    widget.following.removeListener(_arrived);
    super.dispose();
  }

  void _arrived() {
    if (_next != null) return;
    // The first words at once: how soon it answers is what you feel most.
    if (_shown.isEmpty) return _land();
    _next = Timer(_beat, () {
      _next = null;
      _land();
    });
  }

  void _land() {
    if (!mounted) return;
    final text = widget.written.value;
    if (text == _shown || !widget.following.value) return;
    setState(() {
      if (text.startsWith(_shown)) {
        _older = _newest;
        _newest = _shown.length;
      } else {
        // Tidied as it went: start the colours again.
        _older = _newest = 0;
      }
      _shown = text;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_shown.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Text('Thinking…', style: Txt.sans(13.5, color: Tone.faint)),
      );
    }
    final n = _shown.length;
    final older = math.min(_older, n), newest = math.min(math.max(_newest, older), n);
    return Semantics(
      liveRegion: true,
      child: Text.rich(
        TextSpan(
          style: _replyStyle,
          children: [
            TextSpan(text: _shown.substring(0, older)),
            if (newest > older)
              TextSpan(
                text: _shown.substring(older, newest),
                style: TextStyle(color: _cooling),
              ),
            if (n > newest)
              TextSpan(
                text: _shown.substring(newest),
                style: TextStyle(color: _fresh),
              ),
          ],
        ),
      ),
    );
  }
}

/// Scrolled up: the way back to the newest, and a word when there's more.
class _LatestPill extends StatelessWidget {
  const _LatestPill({required this.atEnd, required this.live, required this.onTap});

  final ValueListenable<bool> atEnd;
  final bool live;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: atEnd,
    builder: (context, at, _) => ExcludeSemantics(
      excluding: at,
      child: IgnorePointer(
        ignoring: at,
        // Grown and shrunk, not faded: no layer of its own while it moves.
        child: AnimatedScale(
          scale: at ? 0 : 1,
          duration: const Duration(milliseconds: 200),
          curve: at ? Curves.easeIn : Curves.easeOutBack,
          child: Semantics(
            button: true,
            child: Material(
              color: live ? Tone.amberWash : Tone.card,
              shape: StadiumBorder(side: BorderSide(color: live ? Tone.amber.withValues(alpha: .45) : Tone.handle)),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 14, 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(FluentIcons.chevron_down_16_regular, size: 16, color: live ? Tone.amber : Tone.soft),
                      const SizedBox(width: 6),
                      Text(
                        live ? 'New words' : 'Latest',
                        style: Txt.sans(13.5, color: live ? Tone.amber : Tone.soft, weight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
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

/// Where you write: a solid pill, its edge lit in the ember's colours while
/// you type. Send turns into Stop while it replies. It listens to the box
/// itself, so a key pressed draws only this, not the talk above.
class _Composer extends StatelessWidget {
  const _Composer({required this.controller, required this.focus, required this.waking, required this.replying, required this.onSend, required this.onStop});

  final TextEditingController controller;
  final FocusNode focus;
  final bool waking;
  final bool replying;
  final VoidCallback onSend;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
    child: ListenableBuilder(
      listenable: focus,
      builder: (context, child) => AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        padding: const EdgeInsets.all(1.2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          gradient: focus.hasFocus ? const LinearGradient(colors: [Tone.amber, emberRose, emberViolet]) : const LinearGradient(colors: [Tone.edge, Tone.edge]),
        ),
        child: child,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(color: Tone.card, borderRadius: BorderRadius.circular(27)),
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
                      hintText: waking ? 'Waking up… you can start typing' : 'Say what’s on your mind',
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
                child: ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => _SendButton(replying: replying, empty: controller.text.trim().isEmpty, onSend: onSend, onStop: onStop),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.replying, required this.empty, required this.onSend, required this.onStop});

  final bool replying;
  final bool empty;
  final VoidCallback onSend;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final on = !replying && !empty;
    return Semantics(
      button: true,
      label: replying ? 'Stop' : 'Send',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: on ? Tone.amber : Tone.raised,
          // Stop: the same place, ringed in amber.
          border: Border.all(color: replying ? Tone.amber.withValues(alpha: .7) : Colors.transparent, width: 1.5),
        ),
        child: Material(
          type: MaterialType.transparency,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: replying ? onStop : (empty ? null : onSend),
            child: Icon(
              replying ? FluentIcons.stop_16_filled : FluentIcons.arrow_up_20_filled,
              size: replying ? 16 : 20,
              color: replying
                  ? Tone.amber
                  : on
                  ? Tone.onAmber
                  : Tone.faint,
            ),
          ),
        ),
      ),
    );
  }
}

/// Your earlier talks, newest first, by when: the same quiet page as the
/// talk itself.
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

  int _daysAgo(DateTime t) {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  }

  String _when(DateTime t) {
    final days = _daysAgo(t);
    final at = clock(context, t.hour * 60 + t.minute);
    if (days == 0) return at;
    if (days == 1) return 'Yesterday, $at';
    if (days < 7) return '${const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][t.weekday - 1]}, $at';
    final now = DateTime.now();
    return '${t.day} ${monthName(t.month).substring(0, 3)}${t.year == now.year ? '' : ' ${t.year}'}';
  }

  String _group(DateTime t) {
    final days = _daysAgo(t);
    return days == 0
        ? 'TODAY'
        : days < 7
        ? 'THIS WEEK'
        : 'EARLIER';
  }

  @override
  Widget build(BuildContext context) {
    final talks = _talks;
    final rows = <Object>[];
    if (talks != null) {
      String? last;
      for (final t in talks) {
        final g = _group(t.started);
        if (g != last) rows.add(g);
        last = g;
        rows.add(t);
      }
    }
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 12, 2),
              child: Row(
                children: [
                  const EmberDot(size: 9, glow: false),
                  const SizedBox(width: 10),
                  Expanded(child: Text('Your talks', style: Txt.serif(24, height: 1.2))),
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
              padding: const EdgeInsets.fromLTRB(43, 0, 24, 10),
              child: Text('Kept only on this phone. Not in backups.', style: Txt.sans(13, color: Tone.faint)),
            ),
            if (talks == null)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
              )
            else if (talks.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(43, 12, 24, 32),
                child: Text('Nothing yet. Your talks will be here.', style: Txt.sans(15, color: Tone.sub)),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 12),
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final r = rows[i];
                    if (r is String) {
                      return Padding(
                        padding: EdgeInsets.fromLTRB(43, i == 0 ? 6 : 18, 24, 6),
                        child: Text(r, style: Txt.caps(color: Tone.faint, size: 10)),
                      );
                    }
                    final t = r as SavedTalk;
                    final current = t.id == widget.current;
                    final n = t.yourMessages;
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
                        setState(() {
                          talks.remove(t);
                        });
                      },
                      child: Semantics(
                        button: true,
                        selected: current,
                        child: InkWell(
                          onTap: () => Navigator.pop(context, t),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(24, 11, 24, 11),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 19,
                                  height: 22,
                                  child: Align(alignment: Alignment.centerLeft, child: current ? const EmberDot(size: 8, glow: false) : const Dot(Tone.dim, size: 5)),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        t.title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: Txt.serif(16, height: 1.4, color: current ? Tone.text : Tone.soft),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        [
                                          _when(t.started),
                                          n == 1 ? '1 message' : '$n messages',
                                          if (t.about != null) 'about an entry',
                                          if (current) 'open now',
                                        ].join(' · '),
                                        style: Txt.sans(12.5, color: current ? Tone.amber : Tone.faint),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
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
