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

class _EmberPainter extends CustomPainter {
  _EmberPainter({required this.t, required this.energy, required this.dim});

  final double t, energy;
  final bool dim;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final a = t * 2 * math.pi;
    // Breathing: slow at rest, quicker and fuller when busy.
    final breath = .5 + .5 * math.sin(a * (2 + 2 * energy));
    final glow = (dim ? .35 : 1.0) * (.55 + .25 * breath + .45 * energy);

    // The light it throws around itself.
    canvas.drawCircle(
      c,
      r * 1.9,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Tone.amber.withValues(alpha: .30 * glow),
            emberRose.withValues(alpha: .14 * glow),
            emberViolet.withValues(alpha: 0),
          ],
          stops: const [0, .45, 1],
        ).createShader(Rect.fromCircle(center: c, radius: r * 1.9)),
    );

    // One orb, with three lights turning inside it. Laid over, not added, so
    // each keeps its colour where it leads instead of burning to white.
    final orb = r * (.74 + .03 * breath + .05 * energy);
    final bounds = Rect.fromCircle(center: c, radius: orb);
    final strength = dim ? .5 : 1.0;
    final layer = bounds.inflate(r * .05);
    canvas.saveLayer(layer, Paint());
    canvas.clipPath(Path()..addOval(bounds));
    canvas.drawCircle(c, orb, Paint()..color = const Color(0xFF2A2030).withValues(alpha: strength));
    final orbit = orb * (.42 + .12 * energy);
    for (final (color, phase) in [(emberViolet, 4 * math.pi / 3), (emberRose, 2 * math.pi / 3), (Tone.amber, 0.0)]) {
      final p = c + Offset(math.cos(a + phase), math.sin(a * 1.3 + phase)) * orbit;
      canvas.drawCircle(
        p,
        orb * 1.05,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: strength),
              color.withValues(alpha: strength * .6),
              color.withValues(alpha: 0),
            ],
            stops: const [0, .45, 1],
          ).createShader(Rect.fromCircle(center: p, radius: orb * 1.05)),
      );
    }
    // A warm heart that brightens as it works.
    canvas.drawCircle(
      c,
      orb * .6,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFFFFE9CC).withValues(alpha: (dim ? .08 : .22) + .4 * energy * (.6 + .4 * breath)),
            const Color(0xFFFFE9CC).withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: c, radius: orb * .6)),
    );
    // Rounded by light from above, shade below.
    canvas.drawCircle(
      c,
      orb,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.35, -.45),
          colors: [
            Colors.white.withValues(alpha: dim ? .05 : .16),
            Colors.transparent,
            Colors.black.withValues(alpha: .28),
          ],
          stops: const [0, .45, 1],
        ).createShader(bounds),
    );
    // A soft round edge: everything above fades out over the orb's rim. A
    // mask, not a blur, so it costs little on small phones.
    canvas.drawRect(
      layer,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = const RadialGradient(colors: [Colors.white, Colors.white, Color(0x00FFFFFF)], stops: [0, .86, 1]).createShader(bounds),
    );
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

  /// Where each piece ends, and when it came.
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
      return;
    }
    if (widget.text.length > old.text.length) {
      if (_pieces.isEmpty && old.text.isNotEmpty) _pieces.add((old.text.length, -_fade));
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
    if (_pieces.isEmpty) return Text(widget.text, style: widget.style);
    final spans = <TextSpan>[];
    var from = 0;
    for (final (end, at) in _pieces) {
      if (end <= from || end > widget.text.length) continue;
      final p = ((_now - at).inMicroseconds / _fade.inMicroseconds).clamp(0.0, 1.0);
      final e = Curves.easeOutCubic.transform(p);
      final warm = Color.lerp(Tone.amber, base, e)!.withValues(alpha: (e / .35).clamp(0.0, 1.0) * base.a);
      spans.add(
        TextSpan(
          text: widget.text.substring(from, end),
          style: TextStyle(
            color: warm,
            shadows: e < 1
                ? [
                    Shadow(
                      color: Tone.amber.withValues(alpha: .5 * (1 - e)),
                      blurRadius: 12 * (1 - e),
                    ),
                  ]
                : null,
          ),
        ),
      );
      from = end;
    }
    if (from < widget.text.length) spans.add(TextSpan(text: widget.text.substring(from)));
    return Text.rich(TextSpan(style: widget.style, children: spans));
  }
}
