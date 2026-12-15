import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../feeling.dart';
import '../first_run/step_page.dart';
import '../model.dart';
import '../suggestion_row.dart';
import '../theme.dart';
import '../widgets.dart';
import 'ai.dart';
import 'ember.dart';
import 'talk_models_page.dart';

/// "36 MB".
String downloadSize() => '${(Ai.downloadBytes / 1e6).round()} MB';

/// Floats over the home screen, beside the + button, until you turn AI on
/// or say no (here, or on its first step): AI on this phone, and a way in.
class AiBanner extends StatelessWidget {
  const AiBanner({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Ai.instance,
    builder: (context, _) => AnimatedSwitcher(
      duration: const Duration(milliseconds: 420),
      reverseDuration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween(begin: const Offset(0, .6), end: Offset.zero).animate(a), child: child),
      ),
      child: Ai.instance.showBanner ? const _Floating(key: ValueKey('ai')) : const SizedBox(key: ValueKey('none'), width: double.infinity),
    ),
  );
}

class _Floating extends StatefulWidget {
  const _Floating({super.key});

  @override
  State<_Floating> createState() => _FloatingState();
}

class _FloatingState extends State<_Floating> with SingleTickerProviderStateMixin {
  /// The light running round its edge: a few laps when it appears, then it
  /// rests (and stays still for anyone who turned animations off).
  late final _lap = AnimationController(vsync: this, duration: const Duration(milliseconds: 2800));
  var _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!MediaQuery.disableAnimationsOf(context)) _lap.repeat(count: 3);
  }

  @override
  void dispose() {
    _lap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    child: AnimatedBuilder(
      animation: _lap,
      // Its own layer, so the light going round repaints only the banner.
      builder: (context, child) => RepaintBoundary(child: CustomPaint(painter: _Edge(_lap.value), child: child)),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => Navigator.push(context, AiSetup.route()),
          child: SizedBox(
            height: 56,
            child: Row(
              children: [
                const SizedBox(width: 8),
                Container(
                  width: 40,
                  height: 40,
                  decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [Tone.amber, _rose], begin: Alignment.topLeft, end: Alignment.bottomRight)),
                  child: const Icon(FluentIcons.sparkle_20_filled, color: Tone.onAmber, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('AI, only on your phone', maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.sans(14.5, weight: FontWeight.w600)),
                      const SizedBox(height: 1),
                      Text('Take a look', style: Txt.sans(12.5, color: Tone.amber, weight: FontWeight.w500)),
                    ],
                  ),
                ),
                RoundButton(icon: FluentIcons.dismiss_16_regular, label: 'Hide', color: Tone.faint, size: 40, onTap: Ai.instance.hideBanner),
                const SizedBox(width: 6),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

const _rose = Color(0xFFE88A9A);
const _violet = Color(0xFF9D8DF1);

/// The floating banner's body: raised, lifted, and an edge of amber, rose
/// and violet turned by [t] (0 to 1 a lap), with a soft glow of the same.
class _Edge extends CustomPainter {
  _Edge(this.t);

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.height / 2));
    final sweep = SweepGradient(
      colors: const [Tone.amber, _rose, _violet, Tone.edge, Tone.edge, Tone.amber],
      stops: const [0, .14, .28, .45, .85, 1],
      transform: GradientRotation(t * 2 * 3.141592653589793),
    ).createShader(Offset.zero & size);
    for (final s in Lift.button) {
      canvas.drawRRect(r.shift(s.offset), s.toPaint());
    }
    canvas.drawRRect(r, Paint()
      ..shader = sweep
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7)
      ..color = const Color(0x59000000));
    canvas.drawRRect(r, Paint()..color = Tone.raised);
    canvas.drawRRect(r.deflate(.75), Paint()
      ..shader = sweep
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5);
  }

  @override
  bool shouldRepaint(_Edge old) => old.t != t;
}

/// The sparkle in a soft amber circle.
class _Spark extends StatelessWidget {
  const _Spark({this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: const BoxDecoration(color: Tone.amberWash, shape: BoxShape.circle),
    child: Icon(FluentIcons.sparkle_24_filled, color: Tone.amber, size: size * .5),
  );
}

enum _Step { hello, feelings, download }

/// Turning AI on, in three short steps: what it is, the first thing it
/// does (feeling suggestions, one download), and the download, with what's
/// coming next.
class AiSetup extends StatefulWidget {
  const AiSetup({super.key});

  static Route<void> route() => diaryRoute((_) => const AiSetup(), name: '/diary/ai');

  @override
  State<AiSetup> createState() => _AiSetupState();
}

class _AiSetupState extends State<AiSetup> {
  var _step = _Step.hello;

  @override
  void initState() {
    super.initState();
    // Already on (from Settings, say): straight to how the download's doing.
    if (Ai.instance.on == true) _step = _Step.download;
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _step != _Step.feelings,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) setState(() => _step = _Step.hello);
    },
    child: Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Row(
                children: [
                  RoundButton(icon: FluentIcons.dismiss_24_regular, label: 'Close', onTap: () => Navigator.pop(context)),
                  const Spacer(),
                  for (final s in _Step.values)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: s == _step ? 18 : 6,
                      height: 6,
                      decoration: BoxDecoration(color: s.index <= _step.index ? Tone.amber : Tone.edge, borderRadius: BorderRadius.circular(3)),
                    ),
                  const SizedBox(width: 18),
                ],
              ),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                child: KeyedSubtree(key: ValueKey(_step), child: _page()),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _page() => switch (_step) {
    _Step.hello => StepPage(
      top: const Padding(padding: EdgeInsets.fromLTRB(24, 28, 24, 0), child: Align(alignment: Alignment.centerLeft, child: _Spark(size: 56))),
      caps: 'AI ON YOUR PHONE',
      title: 'A little help as you write',
      body: const [
        _Point(icon: FluentIcons.phone_24_regular, text: 'Runs on this phone'),
        _Point(icon: FluentIcons.shield_lock_24_regular, text: 'Your words never leave it'),
        _Point(icon: FluentIcons.toggle_right_24_regular, text: 'Off anytime in Settings'),
      ],
      bottom: [
        BigButton(label: 'Turn on', onTap: () => setState(() => _step = _Step.feelings)),
        const SizedBox(height: 10),
        BigButton(
          label: 'Not now',
          primary: false,
          onTap: () {
            Ai.instance.hideBanner();
            Navigator.pop(context);
          },
        ),
      ],
    ),
    _Step.feelings => StepPage(
      caps: 'FIRST',
      title: 'How it felt, suggested',
      sub: 'As you write, it offers a word or two. Tap to add.',
      body: const [_Example()],
      bottom: [
        BigButton(
          label: 'Download · ${downloadSize()}',
          icon: FluentIcons.arrow_download_20_regular,
          onTap: () {
            setState(() => _step = _Step.download);
            Ai.instance.setOn(true);
          },
        ),
      ],
    ),
    _Step.download => ListenableBuilder(
      listenable: Ai.instance,
      builder: (context, _) {
        final ai = Ai.instance;
        return StepPage(
          caps: 'FEELINGS',
          title: switch (ai.state) {
            ModelState.ready => 'Ready',
            ModelState.failed => 'The download stopped',
            ModelState.unsupported => 'This phone can’t run it',
            ModelState.preparing => 'Getting it ready',
            _ => 'Downloading',
          },
          body: [
            _Progress(ai),
            const SizedBox(height: 28),
            Text('ALSO ON YOUR PHONE', style: Txt.caps(color: Tone.faint, size: 11.5)),
            const SizedBox(height: 10),
            const _TalkCard(),
          ],
          bottom: [
            if (ai.state == ModelState.failed) ...[
              BigButton(label: 'Try again', onTap: ai.download),
              const SizedBox(height: 10),
            ],
            BigButton(label: 'Done', primary: ai.state != ModelState.failed, onTap: () => Navigator.pop(context)),
          ],
        );
      },
    ),
  };
}

/// One line of what it is: an icon and a few words.
class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Row(
      children: [
        Icon(icon, color: Tone.amber, size: 24),
        const SizedBox(width: 16),
        Expanded(child: Text(text, style: Txt.sans(16.5))),
      ],
    ),
  );
}

/// A made-up entry, with the suggestions it would get.
class _Example extends StatelessWidget {
  const _Example();

  @override
  Widget build(BuildContext context) {
    Widget chip(String w) {
      final (x, y) = feelingWords[w]!;
      return SuggestionChip(lead: FeelingBadge(x, y, size: 14), label: w, semantics: 'Felt $w', onTap: () {});
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
      decoration: BoxDecoration(color: Tone.card, borderRadius: BorderRadius.circular(20), border: Border.all(color: Tone.edge)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Finally finished the marathon. My legs are done, but I did it.', style: Txt.serif(18, height: 1.5)),
          const SizedBox(height: 16),
          ExcludeSemantics(child: Row(children: [chip('Proud'), chip('Tired')])),
        ],
      ),
    );
  }
}

/// How the download's going.
class _Progress extends StatelessWidget {
  const _Progress(this.ai);

  final Ai ai;

  @override
  Widget build(BuildContext context) {
    final (value, line) = switch (ai.state) {
      ModelState.ready => (1.0, 'Feelings will be suggested as you write.'),
      ModelState.failed => (ai.progress, 'Check your connection. It picks up where it stopped.'),
      ModelState.unsupported => (0.0, 'Everything else works as before.'),
      ModelState.preparing => (null, 'Nearly there.'),
      _ => (ai.progress, '${(ai.progress * 100).floor()}% of ${downloadSize()} · you can leave, it carries on'),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (ai.state == ModelState.ready)
          const Icon(FluentIcons.checkmark_circle_24_filled, color: Tone.amber, size: 40)
        else if (ai.state != ModelState.unsupported)
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: value, minHeight: 8, color: Tone.amber, backgroundColor: Tone.edge),
          ),
        const SizedBox(height: 12),
        Text(line, style: Txt.sans(14, color: Tone.sub, height: 1.45)),
      ],
    );
  }
}

/// Talk it through: the other thing AI can do here, a tap away.
class _TalkCard extends StatelessWidget {
  const _TalkCard();

  @override
  Widget build(BuildContext context) => Material(
    color: Tone.card,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: Tone.edge)),
    child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => Navigator.push(context, TalkModelsPage.route()),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const Ember(size: 34),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Talk it through', style: Txt.sans(15, weight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('Chat about your day, on your phone', style: Txt.sans(13, color: Tone.sub)),
                ],
              ),
            ),
            const Icon(FluentIcons.chevron_right_20_regular, color: Tone.faint),
          ],
        ),
      ),
    ),
  );
}
