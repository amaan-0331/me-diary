import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Night: stars and a faint band of nebula. Day: sunlit paper with gold
/// dust in the light, the same "stars" seen by day.
enum SkyMood { night, day }

/// Where the sky is looking, and its two rare moments.
///
/// Set [at] to how far the things in front of the sky have moved; the sky
/// follows at a fraction of it, the far stars least.
class SkyController extends ChangeNotifier {
  Offset _at = Offset.zero;

  /// How far the content in front has moved, in pixels at zoom 1: +x is to
  /// the right, +y is down. For Lines that's `Offset(-cam, t * base)`.
  Offset get at => _at;
  set at(Offset v) {
    if (v == _at) return;
    _at = v;
    notifyListeners();
  }

  _SkyState? _view;

  /// One star (or, by day, one mote) catches the light. The sky also does
  /// this by itself now and then.
  void glint() => _view?._glint();

  /// A meteor crosses the night; by day, a dandelion seed drifts past. Both
  /// are wishes. Rare: the caller decides when it's earned. False when it
  /// couldn't be seen (not on screen, or the phone asks for less motion).
  bool wish() => _view?._wish() ?? false;
}

/// The sky behind your life.
///
/// Three layers of stars at different depths slide a little as the view
/// moves ([SkyController.at]). Nothing moves by itself, so a still sky draws
/// no frames: it only repaints when the view moves or while one of its rare
/// moments plays. Every star is one sprite from a tiny atlas made once, so
/// the whole sky is one atlas draw plus a few gradients.
class Sky extends StatefulWidget {
  const Sky({
    super.key,
    required this.controller,
    this.mood = SkyMood.night,
    this.glints = true,
    this.parallax = 1,
    this.brightness = 1,
    this.density = 1,
    this.hold = false,
  });

  final SkyController controller;
  final SkyMood mood;

  /// Let a star glint by itself every half a minute or so.
  final bool glints;

  /// How much the layers move with the view (1 = as designed).
  final double parallax;

  /// How bright the stars and motes are (1 = as designed).
  final double brightness;

  /// How many stars there are (1 = as designed).
  final double density;

  /// Hold still: no glints or wishes, and the stars stay put while
  /// [controller] moves, so the sky draws nothing new. Let go, they drift
  /// back to where they belong. For while something else needs the GPU
  /// (the AI writing on this phone).
  final bool hold;

  /// The page colour under the sky, by mood.
  static Color base(SkyMood mood) => mood == SkyMood.night ? Tone.page : _Day.paper;

  @override
  State<Sky> createState() => _SkyState();
}

class _SkyState extends State<Sky> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _poke = _Poke();
  final _rng = math.Random();
  Timer? _next;
  Duration _last = Duration.zero;

  ui.Image? _atlas;
  double _atlasRatio = 0;
  late List<_Field> _fields;
  final _moments = <_Moment>[];
  Size _size = Size.zero;

  /// Where the sky is drawn from: the controller's [SkyController.at],
  /// except while held, and while it drifts back after.
  late Offset _shown;
  Offset? _glideFrom;
  var _glide = 0.0;

  @override
  void initState() {
    super.initState();
    widget.controller._view = this;
    widget.controller.addListener(_moved);
    _shown = widget.controller.at;
    _fields = _makeFields(widget.density);
    _ticker = createTicker(_tick);
    _schedule();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
    if (r != _atlasRatio) {
      _atlas?.dispose();
      _atlas = _makeAtlas(r);
      _atlasRatio = r;
    }
  }

  @override
  void didUpdateWidget(Sky old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      if (old.controller._view == this) old.controller._view = null;
      old.controller.removeListener(_moved);
      widget.controller._view = this;
      widget.controller.addListener(_moved);
      _moved();
    }
    if (old.density != widget.density) _fields = _makeFields(widget.density);
    if (old.mood != widget.mood) _moments.clear();
    if (old.glints != widget.glints) _schedule();
    if (old.hold != widget.hold) widget.hold ? _holdStill() : _letGo();
  }

  /// The view moved: follow it, unless held or drifting back (the drift
  /// heads for wherever the view is now).
  void _moved() {
    if (widget.hold || _glideFrom != null || _shown == widget.controller.at) return;
    _shown = widget.controller.at;
    _poke.poke();
  }

  void _holdStill() {
    // A glint or wish mid-way goes; the sky is drawn once more without it.
    final playing = _moments.isNotEmpty;
    _glideFrom = null;
    _moments.clear();
    _ticker.stop();
    if (playing) _poke.poke();
  }

  void _letGo() {
    if (_shown == widget.controller.at) return;
    if (_still) {
      _shown = widget.controller.at;
      _poke.poke();
      return;
    }
    _glideFrom = _shown;
    _glide = 0;
    _run();
  }

  @override
  void dispose() {
    if (widget.controller._view == this) widget.controller._view = null;
    widget.controller.removeListener(_moved);
    _next?.cancel();
    _ticker.dispose();
    _poke.dispose();
    _atlas?.dispose();
    super.dispose();
  }

  bool get _still => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// The next glint, a while from now. A Timer, not frames: waiting costs nothing.
  void _schedule() {
    _next?.cancel();
    if (!widget.glints) return;
    _next = Timer(Duration(milliseconds: 14000 + _rng.nextInt(18000)), () {
      if (!mounted) return;
      if (TickerMode.valuesOf(context).enabled && !_still && !widget.hold) _glint();
      _schedule();
    });
  }

  void _glint() {
    if (_size.isEmpty || widget.hold) return;
    final f = _visible();
    if (f.isEmpty) return;
    final (field, star) = f[_rng.nextInt(f.length)];
    _start(_Glint(field, star, 3.2 + _rng.nextDouble() * 1.0, _rng.nextDouble() * .5));
  }

  bool _wish() {
    if (_size.isEmpty || _still || widget.hold || !TickerMode.valuesOf(context).enabled) return false;
    _start(widget.mood == SkyMood.night ? _Meteor.random(_rng, _size) : _Seed.random(_rng, _size));
    return true;
  }

  void _start(_Moment m) {
    _moments.add(m);
    _run();
  }

  void _run() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    final dt = math.min(.05, (elapsed - _last).inMicroseconds / 1e6);
    _last = elapsed;
    for (final m in _moments) {
      m.age += dt;
    }
    _moments.removeWhere((m) => m.age >= m.life);
    if (_glideFrom case final from?) {
      _glide = math.min(1, _glide + dt / .9);
      _shown = Offset.lerp(from, widget.controller.at, Curves.easeInOutCubic.transform(_glide))!;
      if (_glide >= 1) _glideFrom = null;
    }
    if (_moments.isEmpty && _glideFrom == null) _ticker.stop();
    _poke.poke();
  }

  /// Mid and near stars on screen now, for a glint.
  List<(int, int)> _visible() {
    final out = <(int, int)>[];
    final r = (Offset.zero & _size).deflate(24);
    for (var fi = 1; fi < _fields.length; fi++) {
      final f = _fields[fi];
      for (var si = 0; si < f.stars.length; si++) {
        if (r.contains(_where(f, f.stars[si], _shown, widget.parallax, _size))) out.add((fi, si));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(painter: _SkyPainter(this, widget, _poke), size: Size.infinite, isComplex: true),
  );
}

class _Poke extends ChangeNotifier {
  void poke() => notifyListeners();
}

// ---------------------------------------------------------------------------
// The stars.

/// A star in its tile: where, how wide it's drawn, which sprite, which tint,
/// how bright.
class _Star {
  const _Star(this.x, this.y, this.d, this.sprite, this.tint, this.a);
  final double x, y, d, a;
  final int sprite, tint;
}

/// One layer: a tile of stars that repeats in both directions, moving with
/// the view at [depth] of its speed.
class _Field {
  const _Field(this.depth, this.w, this.h, this.stars);
  final double depth, w, h;
  final List<_Star> stars;
}

/// Where the band of the Milky Way runs through a tile: along its diagonal,
/// so it joins up from one tile to the next. 0 far from it, 1 on it.
double _band(double x, double y, double w, double h) {
  var d = (y - x * h / w) % h;
  if (d > h / 2) d -= h;
  return math.exp(-(d * d) / (2 * 110 * 110));
}

List<_Field> _makeFields(double density) {
  final rng = math.Random(7);
  double r(double a, double b) => a + rng.nextDouble() * (b - a);
  int tint() {
    final u = rng.nextDouble();
    return u < .62
        ? 0
        : u < .9
        ? 1
        : 2;
  }

  // Tile sizes that don't divide into each other, so the repeats never line up.
  _Field field(double depth, double w, double h, int count, _Star Function(double x, double y, double band) make, {bool banded = false}) {
    final stars = <_Star>[];
    final n = (count * density).round();
    while (stars.length < n) {
      final x = rng.nextDouble() * w, y = rng.nextDouble() * h;
      final b = banded ? _band(x, y, w, h) : 0.0;
      // Thinner away from the band, so the band shows as a gathering of stars.
      if (banded && rng.nextDouble() > .35 + .65 * b) continue;
      stars.add(make(x, y, b));
    }
    return _Field(depth, w, h, stars);
  }

  return [
    field(.035, 720, 940, 150, (x, y, b) => _Star(x, y, r(3.4, 5), 0, tint(), r(.2, .5) + .12 * b), banded: true),
    field(.08, 830, 1090, 46, (x, y, _) => _Star(x, y, r(10, 15), 1, tint(), r(.4, .75))),
    field(.15, 970, 1310, 13, (x, y, _) => _Star(x, y, r(17, 24), 1, tint(), r(.6, .9))),
  ];
}

/// Where a star is on screen, wrapped into the first copy of its tile at or
/// after the screen's top left.
Offset _where(_Field f, _Star s, Offset at, double parallax, Size size) {
  final k = f.depth * parallax;
  return Offset((s.x + at.dx * k) % f.w, (s.y + at.dy * k) % f.h);
}

// ---------------------------------------------------------------------------
// The atlas: three white sprites, tinted per star when drawn.

const _cell = 68.0, _spr = 64.0;

ui.Image _makeAtlas(double ratio) {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..scale(ratio);
  const w = Color(0xFFFFFFFF);
  Color a(double v) => w.withValues(alpha: v);
  Offset mid(int i) => Offset(i * _cell + _cell / 2, _cell / 2);
  void radial(int i, List<Color> colors, List<double> stops, [double reach = 1]) {
    final o = mid(i);
    c.drawCircle(o, _spr / 2 * reach, Paint()..shader = ui.Gradient.radial(o, _spr / 2 * reach, colors, stops));
  }

  // 0: a far star, a point with a little softness.
  radial(0, [w, w, a(.28), a(0)], [0, .26, .5, 1]);
  // 1: a star with a halo.
  radial(1, [w, a(.8), a(.16), a(.05), a(0)], [0, .08, .26, .55, 1]);
  // 2: a glint: a bright point, a soft halo and four fine rays.
  radial(2, [w, a(.65), a(.12), a(0)], [0, .06, .26, .75]);
  final o = mid(2);
  final h = Paint()..shader = ui.Gradient.linear(o - const Offset(_spr / 2, 0), o + const Offset(_spr / 2, 0), [a(0), a(.95), a(0)], [0, .5, 1]);
  final v = Paint()..shader = ui.Gradient.linear(o - const Offset(0, _spr / 2), o + const Offset(0, _spr / 2), [a(0), a(.95), a(0)], [0, .5, 1]);
  c.drawRect(Rect.fromCenter(center: o, width: _spr, height: 1.1), h);
  c.drawRect(Rect.fromCenter(center: o, width: 1.1, height: _spr), v);
  final pic = rec.endRecording();
  final img = pic.toImageSync((3 * _cell * ratio).ceil(), (_cell * ratio).ceil());
  pic.dispose();
  return img;
}

// ---------------------------------------------------------------------------
// The two moods.

abstract final class _Night {
  static const tints = [Color(0xFFF4EFE6), Color(0xFFCFDBFF), Color(0xFFF6D4A2)];
  static const glint = Color(0xFFFFF6E8);
  static const meteor = Color(0xFFFFF4E0);

  /// Faint clouds of colour along the band (the far tile's diagonal):
  /// (how far along it, 0..1; radius; colour).
  static const nebula = [(.12, 300.0, Color(0x163B4C8E)), (.38, 240.0, Color(0x10306E7C)), (.63, 320.0, Color(0x12463A80)), (.86, 210.0, Color(0x0C8A5C3C))];
}

abstract final class _Day {
  static const paper = Color(0xFFF4EFE6);
  static const paperLit = Color(0xFFFAF6EE);
  static const paperShade = Color(0xFFEEE7DA);

  /// Dust in the light: gold, ash and a pale glint.
  static const tints = [Color(0xFFC29A55), Color(0xFF9A8D7C), Color(0xFFD8B06A)];
  static const glint = Color(0xFFD9A441);
  static const seed = Color(0xFF8E8372);
  static const seedBody = Color(0xFF7A6248);
}

// ---------------------------------------------------------------------------
// The rare moments.

abstract class _Moment {
  _Moment(this.life);
  final double life;
  double age = 0;
  double get u => (age / life).clamp(0.0, 1.0);
}

/// A star brightens, its rays turn a little, and it settles again.
class _Glint extends _Moment {
  _Glint(this.field, this.star, super.life, this.spin);
  final int field, star;
  final double spin;
  double get level => math.pow(math.sin(math.pi * u), 2).toDouble();
}

/// A meteor, far off: short, thin, faint, gone.
class _Meteor extends _Moment {
  _Meteor(this.from, this.dir, this.speed, this.tail, super.life);
  final Offset from, dir;
  final double speed, tail;

  factory _Meteor.random(math.Random r, Size s) {
    final left = r.nextBool();
    final a = (left ? math.pi * .66 : math.pi * .34) + (r.nextDouble() - .5) * .22;
    final from = Offset(s.width * (left ? .45 + r.nextDouble() * .5 : .05 + r.nextDouble() * .5), s.height * (.06 + r.nextDouble() * .3));
    return _Meteor(from, Offset(math.cos(a), math.sin(a)), 230 + r.nextDouble() * 90, 38 + r.nextDouble() * 24, .9 + r.nextDouble() * .3);
  }

  Offset get head => from + dir * (speed * age);
  double get fade => math.min(1.0, u / .12) * (u < .55 ? 1 : 1 - math.pow((u - .55) / .45, 2).toDouble());
  double get length => tail * math.min(1.0, u / .3);
}

/// A dandelion seed far off: a small puff that drifts out of the haze,
/// part of the way across, and back into it.
class _Seed extends _Moment {
  _Seed(this.from, this.run, this.phase, super.life);
  final Offset from;
  final double run, phase;

  factory _Seed.random(math.Random r, Size s) {
    final right = r.nextBool();
    final x = s.width * (right ? .08 + r.nextDouble() * .3 : .62 + r.nextDouble() * .3);
    return _Seed(
      Offset(x, s.height * (.1 + r.nextDouble() * .4)),
      s.width * (.3 + r.nextDouble() * .15) * (right ? 1 : -1),
      r.nextDouble() * math.pi * 2,
      18 + r.nextDouble() * 6,
    );
  }

  double get _sway => math.sin(age * 2 * math.pi / 5.5 + phase);
  Offset get at => from + Offset(run * u, 18 * u + 5 * _sway);
  double get tilt => .18 * _sway * run.sign;
  double get fade => math.min(1.0, age / 3.5) * math.min(1.0, (life - age) / 3.5);
}

// ---------------------------------------------------------------------------
// Painting.

class _SkyPainter extends CustomPainter {
  _SkyPainter(this.s, this.config, Listenable repaint) : super(repaint: repaint);

  final _SkyState s;
  final Sky config;

  // Reused every frame: four floats per star for where, four for which sprite.
  static var _xf = Float32List(0), _src = Float32List(0);
  static var _col = Int32List(0);
  static final _atlasPaint = Paint()..filterQuality = FilterQuality.low;

  @override
  void paint(Canvas canvas, Size size) {
    s._size = size;
    final atlas = s._atlas;
    if (atlas == null || size.isEmpty) return;
    final w = s.widget, at = s._shown, night = w.mood == SkyMood.night;
    final full = Offset.zero & size;

    if (night) {
      canvas.drawRect(full, Paint()..color = Tone.page);
      _nebula(canvas, size, at, w.parallax);
    } else {
      canvas.drawRect(
        full,
        Paint()..shader = ui.Gradient.linear(Offset.zero, Offset(size.width, size.height), [_Day.paperLit, _Day.paper, _Day.paperShade], [0, .45, 1]),
      );
      _shafts(canvas, size, at, w.parallax);
    }

    // Every star, and any glint, in one atlas draw.
    final tints = night ? _Night.tints : _Day.tints;
    final dim = (night ? 1.0 : .62) * w.brightness;
    final ratio = s._atlasRatio, px = _spr * ratio;
    var n = 0;
    void ensure(int more) {
      if ((n + more) * 4 <= _xf.length) return;
      final cap = math.max(256, (n + more) * 2);
      _xf = Float32List(cap * 4)..setAll(0, _xf);
      _src = Float32List(cap * 4)..setAll(0, _src);
      _col = Int32List(cap)..setAll(0, _col);
    }

    void put(Offset o, double d, int sprite, Color c, double alpha, [double turn = 0]) {
      ensure(1);
      final k = d / px, cs = math.cos(turn) * k, sn = math.sin(turn) * k, half = px / 2;
      final i = n * 4;
      _xf[i] = cs;
      _xf[i + 1] = sn;
      _xf[i + 2] = o.dx - cs * half + sn * half;
      _xf[i + 3] = o.dy - sn * half - cs * half;
      final sx = (sprite * _cell + (_cell - _spr) / 2) * ratio, sy = (_cell - _spr) / 2 * ratio;
      _src[i] = sx;
      _src[i + 1] = sy;
      _src[i + 2] = sx + px;
      _src[i + 3] = sy + px;
      _col[n] = c.withValues(alpha: alpha.clamp(0.0, 1.0)).toARGB32();
      n++;
    }

    for (final f in s._fields) {
      for (final st in f.stars) {
        final p = _where(f, st, at, w.parallax, size);
        final r = st.d / 2;
        for (var x = p.dx - f.w; x < size.width + r; x += f.w) {
          if (x < -r) continue;
          for (var y = p.dy - f.h; y < size.height + r; y += f.h) {
            if (y < -r) continue;
            put(Offset(x, y), st.d, st.sprite, tints[st.tint], st.a * dim);
          }
        }
      }
    }

    for (final m in s._moments) {
      if (m is! _Glint) continue;
      final f = s._fields[m.field], st = f.stars[m.star];
      final p = _where(f, st, at, w.parallax, size);
      final l = m.level;
      for (var x = p.dx - f.w; x < size.width + 30; x += f.w) {
        for (var y = p.dy - f.h; y < size.height + 30; y += f.h) {
          if (x < -30 || y < -30) continue;
          final o = Offset(x, y);
          final c = night ? _Night.glint : _Day.glint;
          put(o, st.d * (1 + .25 * l), 1, c, l * .5 * w.brightness);
          put(o, 8 + 10 * l, 2, c, l * (night ? .55 : .45) * w.brightness, m.spin + .2 * m.u);
        }
      }
    }

    if (n > 0) {
      canvas.drawRawAtlas(
        atlas,
        Float32List.sublistView(_xf, 0, n * 4),
        Float32List.sublistView(_src, 0, n * 4),
        Int32List.sublistView(_col, 0, n),
        BlendMode.modulate,
        null,
        _atlasPaint,
      );
    }

    for (final m in s._moments) {
      if (m is _Meteor) _meteor(canvas, m, w.brightness);
      if (m is _Seed) _seed(canvas, m);
    }
  }

  // Night: soft clouds of colour along the band, moving with the far stars.
  void _nebula(Canvas canvas, Size size, Offset at, double parallax) {
    final far = s._fields.first, fw = far.w, fh = far.h;
    final shift = at * (far.depth * parallax);
    for (final (along, radius, color) in _Night.nebula) {
      final cx = (along * fw + shift.dx) % fw, cy = (along * fh + shift.dy) % fh;
      final paint = Paint()..shader = ui.Gradient.radial(Offset.zero, radius, [color, color.withValues(alpha: 0)]);
      for (var x = cx - fw; x < size.width + radius; x += fw) {
        if (x < -radius) continue;
        for (var y = cy - fh; y < size.height + radius; y += fh) {
          if (y < -radius) continue;
          canvas.save();
          canvas.translate(x, y);
          canvas.drawCircle(Offset.zero, radius, paint);
          canvas.restore();
        }
      }
    }
  }

  // Day: wide, faint beams of sun from the top left, sliding a little.
  void _shafts(Canvas canvas, Size size, Offset at, double parallax) {
    final diag = size.longestSide * 1.8;
    final slide = at.dx * .02 * parallax;
    const beams = [(.05, 90.0, .30), (.34, 150.0, .22), (.7, 70.0, .26)];
    canvas.save();
    canvas.translate(0, -size.height * .1);
    canvas.rotate(-.42);
    for (final (x0, bw, a) in beams) {
      final x = x0 * size.width * 1.4 + slide;
      final p = Paint()
        ..shader = ui.Gradient.linear(Offset(x, 0), Offset(x + bw, 0), [const Color(0x00FFFFFF), Color.fromRGBO(255, 253, 246, a), const Color(0x00FFFFFF)], [0, .5, 1]);
      canvas.drawRect(Rect.fromLTWH(x, -diag * .25, bw, diag), p);
    }
    canvas.restore();
  }

  void _meteor(Canvas canvas, _Meteor m, double brightness) {
    final a = m.fade * brightness;
    if (a <= 0) return;
    final head = m.head, tail = head - m.dir * m.length;
    final n = Offset(-m.dir.dy, m.dir.dx);
    Path wedge(double width) => Path()
      ..moveTo(tail.dx, tail.dy)
      ..lineTo(head.dx + n.dx * width / 2, head.dy + n.dy * width / 2)
      ..lineTo(head.dx - n.dx * width / 2, head.dy - n.dy * width / 2)
      ..close();
    Paint along(double peak) => Paint()..shader = ui.Gradient.linear(tail, head, [_Night.meteor.withValues(alpha: 0), _Night.meteor.withValues(alpha: peak * a)]);
    canvas.drawPath(wedge(3), along(.06));
    canvas.drawPath(wedge(1), along(.5));
    canvas.drawCircle(head, 2.6, Paint()..shader = ui.Gradient.radial(head, 2.6, [_Night.meteor.withValues(alpha: .5 * a), _Night.meteor.withValues(alpha: 0)], [0, 1]));
  }

  void _seed(Canvas canvas, _Seed m) {
    final a = m.fade;
    if (a <= 0) return;
    canvas.save();
    canvas.translate(m.at.dx, m.at.dy);
    canvas.rotate(m.tilt);
    // From this far, the parachute is only a soft round puff on a short stalk.
    canvas.drawLine(
      const Offset(0, -1),
      const Offset(0, 4.5),
      Paint()
        ..color = _Day.seed.withValues(alpha: .3 * a)
        ..strokeWidth = .6,
    );
    canvas.drawCircle(const Offset(0, 5.2), .9, Paint()..color = _Day.seedBody.withValues(alpha: .35 * a));
    canvas.drawCircle(
      const Offset(0, -2.5),
      3.6,
      Paint()
        ..shader = ui.Gradient.radial(
          const Offset(0, -2.5),
          3.6,
          [_Day.seed.withValues(alpha: .3 * a), _Day.seed.withValues(alpha: .14 * a), _Day.seed.withValues(alpha: 0)],
          [0, .55, 1],
        ),
    );
    canvas.restore();
  }

  @override
  // By what's drawn, not the widget: the page around it builds again on
  // every key you press.
  bool shouldRepaint(_SkyPainter old) =>
      old.s != s ||
      old.config.mood != config.mood ||
      old.config.brightness != config.brightness ||
      old.config.parallax != config.parallax ||
      old.config.density != config.density;
}
