import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// The AI's colours, as on the home screen's invitation.
const emberRose = Color(0xFFE88A9A);
const emberViolet = Color(0xFF9D8DF1);

/// Talk it through's presence: a small living light of amber, rose and
/// violet. Calm, it barely breathes; [energy] 1 (thinking, speaking) it
/// turns and glows. Still for anyone who turned animations off.
class Ember extends StatefulWidget {
  const Ember({super.key, this.size = 96, this.energy = 0, this.dim = false, this.animate = true});

  final double size;

  /// 0 resting to 1 busy.
  final double energy;

  /// Faded: no model yet.
  final bool dim;

  /// False: drawn once, still (a button on the home screen, say).
  final bool animate;

  @override
  State<Ember> createState() => _EmberState();
}

class _EmberState extends State<Ember> with TickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(seconds: 9));
  late final _energy = AnimationController(vsync: this, duration: const Duration(milliseconds: 700), value: widget.energy);
  var _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context) || !widget.animate;
    if (_still) {
      _turn.stop();
    } else if (!_turn.isAnimating) {
      _turn.repeat();
    }
  }

  @override
  void didUpdateWidget(Ember old) {
    super.didUpdateWidget(old);
    if (old.energy != widget.energy) _energy.animateTo(widget.energy, curve: Curves.easeInOutCubic);
    if (old.animate != widget.animate) {
      _still = MediaQuery.disableAnimationsOf(context) || !widget.animate;
      // Coming to rest: it settles where it is rather than jumping back.
      if (_still) {
        _turn.stop();
      } else if (!_turn.isAnimating) {
        _turn.repeat();
      }
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    _energy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: AnimatedBuilder(
        animation: Listenable.merge([_turn, _energy]),
        builder: (context, _) => CustomPaint(
          size: Size.square(widget.size),
          painter: _EmberPainter(t: _turn.value, energy: _energy.value, dim: widget.dim),
        ),
      ),
    ),
  );
}

/// The ember's gradients, made once (for full and faded) and drawn in a
/// unit circle moved and scaled into place: only the transform and an
/// opacity change from frame to frame.
class _Shaders {
  _Shaders(bool dim) {
    final strength = dim ? .5 : 1.0;
    final unit = Rect.fromCircle(center: Offset.zero, radius: 1);
    // At full glow (1.25): faded by each frame's glow.
    glow = RadialGradient(
      colors: [Tone.amber.withValues(alpha: .375), emberRose.withValues(alpha: .175), emberViolet.withValues(alpha: 0)],
      stops: const [0, .45, 1],
    ).createShader(unit);
    lights = [
      for (final color in [emberViolet, emberRose, Tone.amber])
        RadialGradient(
          colors: [
            color.withValues(alpha: strength),
            color.withValues(alpha: strength * .6),
            color.withValues(alpha: 0),
          ],
          stops: const [0, .45, 1],
        ).createShader(unit),
    ];
    heart = const RadialGradient(colors: [Color(0xFFFFE9CC), Color(0x00FFE9CC)]).createShader(unit);
    shade = RadialGradient(
      center: const Alignment(-.35, -.45),
      colors: [
        Colors.white.withValues(alpha: dim ? .05 : .16),
        Colors.transparent,
        Colors.black.withValues(alpha: .28),
      ],
      stops: const [0, .45, 1],
    ).createShader(unit);
    rim = const RadialGradient(colors: [Colors.white, Colors.white, Color(0x00FFFFFF)], stops: [0, .86, 1]).createShader(unit);
    base = Paint()..color = const Color(0xFF2A2030).withValues(alpha: strength);
  }

  static final full = _Shaders(false);
  static final faded = _Shaders(true);

  late final Shader glow, heart, shade, rim;
  late final List<Shader> lights;
  late final Paint base;
}

class _EmberPainter extends CustomPainter {
  _EmberPainter({required this.t, required this.energy, required this.dim});

  final double t, energy;
  final bool dim;

  /// [shader] over a circle of [radius] at [at], at [opacity].
  static void _disc(Canvas canvas, Offset at, double radius, Shader shader, [double opacity = 1]) {
    canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..scale(radius);
    canvas.drawCircle(
      Offset.zero,
      1,
      Paint()
        ..shader = shader
        ..color = Color.fromRGBO(0, 0, 0, opacity.clamp(0.0, 1.0)),
    );
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = dim ? _Shaders.faded : _Shaders.full;
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final a = t * 2 * math.pi;
    // Breathing: slow at rest, quicker and fuller when busy.
    final breath = .5 + .5 * math.sin(a * (2 + 2 * energy));
    final glow = (dim ? .35 : 1.0) * (.55 + .25 * breath + .45 * energy);

    // The light it throws around itself.
    _disc(canvas, c, r * 1.9, s.glow, glow / 1.25);

    // One orb, with three lights turning inside it. Laid over, not added, so
    // each keeps its colour where it leads instead of burning to white.
    final orb = r * (.74 + .03 * breath + .05 * energy);
    final bounds = Rect.fromCircle(center: c, radius: orb);
    final layer = bounds.inflate(r * .05);
    canvas.saveLayer(layer, Paint());
    canvas.clipPath(Path()..addOval(bounds));
    canvas.drawCircle(c, orb, s.base);
    final orbit = orb * (.42 + .12 * energy);
    for (final (i, phase) in [(0, 4 * math.pi / 3), (1, 2 * math.pi / 3), (2, 0.0)]) {
      final p = c + Offset(math.cos(a + phase), math.sin(a * 1.3 + phase)) * orbit;
      _disc(canvas, p, orb * 1.05, s.lights[i]);
    }
    // A warm heart that brightens as it works.
    _disc(canvas, c, orb * .6, s.heart, (dim ? .08 : .22) + .4 * energy * (.6 + .4 * breath));
    // Rounded by light from above, shade below.
    _disc(canvas, c, orb, s.shade);
    // A soft round edge: everything above fades out over the orb's rim. A
    // mask, not a blur, so it costs little on small phones.
    canvas
      ..save()
      ..translate(c.dx, c.dy)
      ..scale(orb)
      ..drawRect(
        Rect.fromCircle(center: Offset.zero, radius: layer.width / 2 / orb),
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = s.rim,
      )
      ..restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_EmberPainter old) => old.t != t || old.energy != energy || old.dim != dim;
}

/// The ember's colours as a still dot: beside each reply.
class EmberDot extends StatelessWidget {
  const EmberDot({super.key, this.size = 10});

  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: const SweepGradient(colors: [Tone.amber, emberRose, emberViolet, Tone.amber]),
      boxShadow: [BoxShadow(color: Tone.amber.withValues(alpha: .35), blurRadius: size)],
    ),
  );
}

/// Text that inks in as it grows: each new piece appears glowing amber and
/// cools to the page's cream over a moment, as if just written.
class InkText extends StatefulWidget {
  const InkText(this.text, {super.key, required this.style, this.live = false});

  final String text;
  final TextStyle style;

  /// Still being written: new text inks in. Otherwise it's simply there.
  final bool live;

  @override
  State<InkText> createState() => _InkTextState();
}

class _InkTextState extends State<InkText> with SingleTickerProviderStateMixin {
  static const _fade = Duration(milliseconds: 650);

  /// Only the newest pieces glow: a blurred shadow on every fading word
  /// costs too much on small phones, and the glow's mostly gone by then.
  static const _glow = Duration(milliseconds: 260);

  /// Everything before this has cooled: drawn as plain text, in one run.
  var _settled = 0;

  /// Where each piece still cooling ends, and when it came.
  final _pieces = <(int, Duration)>[];
  late final Ticker _ticker = createTicker((now) {
    _now = now;
    if (_pieces.isNotEmpty && now - _pieces.last.$2 > _fade) _ticker.stop();
    setState(() {});
  });
  var _now = Duration.zero;
  var _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void didUpdateWidget(InkText old) {
    super.didUpdateWidget(old);
    if (!widget.live || _still) return;
    if (!widget.text.startsWith(old.text)) {
      _pieces.clear();
      _settled = 0;
      return;
    }
    if (widget.text.length > old.text.length) {
      if (_pieces.isEmpty && _settled == 0) _settled = old.text.length;
      // Pieces that have cooled join the plain run. Only now, when the text
      // has to be laid out again anyway; between pieces only colours change.
      while (_pieces.isNotEmpty && _now - _pieces.first.$2 >= _fade) {
        _settled = _pieces.removeAt(0).$1;
      }
      _pieces.add((widget.text.length, _now));
      if (!_ticker.isActive) _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.style.color ?? Tone.text;
    final text = widget.text;
    if (_pieces.isEmpty) return Text(text, style: widget.style);
    final from0 = math.min(_settled, text.length);
    final spans = <TextSpan>[if (from0 > 0) TextSpan(text: text.substring(0, from0))];
    var from = from0;
    for (final (end, at) in _pieces) {
      if (end <= from || end > text.length) continue;
      final age = _now - at;
      final e = Curves.easeOutCubic.transform((age.inMicroseconds / _fade.inMicroseconds).clamp(0.0, 1.0));
      final warm = Color.lerp(Tone.amber, base, e)!.withValues(alpha: (e / .35).clamp(0.0, 1.0) * base.a);
      final g = 1 - (age.inMicroseconds / _glow.inMicroseconds).clamp(0.0, 1.0);
      spans.add(
        TextSpan(
          text: text.substring(from, end),
          style: TextStyle(
            color: warm,
            shadows: g > 0
                ? [
                    Shadow(
                      color: Tone.amber.withValues(alpha: .5 * g),
                      blurRadius: 10 * g,
                    ),
                  ]
                : null,
          ),
        ),
      );
      from = end;
    }
    if (from < text.length) spans.add(TextSpan(text: text.substring(from)));
    return Text.rich(TextSpan(style: widget.style, children: spans));
  }
}
