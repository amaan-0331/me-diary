import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

import '../model.dart';
import '../sky/sky.dart';
import '../theme.dart';
import 'layout.dart';

/// What the header shows, updated a few times a year of timeline rather
/// than every frame.
@immutable
class LinesStatus {
  const LinesStatus(this.t, this.zoom, this.count);

  final double t;
  final double zoom;

  /// People in your life (not counting you) at [t].
  final int count;
}

double _ease(double u) {
  u = u.clamp(0, 1).toDouble();
  return u * u * (3 - 2 * u);
}

/// The timeline's state and its motion: the moment at the "now" row, the
/// zoom, playback, jumps between memories, who's selected, and where the
/// view is panned sideways.
///
/// The "now" row stays put on screen and the years slide past it: a year
/// `y` is drawn at `nowY + (t - y) · ppy`. You stay in the middle unless
/// the view is panned ([cam]).
class LinesController extends ChangeNotifier {
  LinesController({
    required LinesData data,
    double zoom = 1,
    this.nowRatio = .3,
    this.quiet = false,
    Set<String>? focus,
    double? at,
  })  : _data = data,
        // ignore: prefer_initializing_formals
        _focus = focus {
    _setZoom(zoom);
    t = (at ?? data.nowT).clamp(data.minT, data.nowT).toDouble();
    status = ValueNotifier(LinesStatus(t, this.zoom, _countAt(t)));
  }

  static const base = 26.0;

  /// Where the "now" row sits, as a fraction of the height.
  final double nowRatio;

  /// No glow on memories as they pass (for previews).
  final bool quiet;

  LinesData _data;
  LinesData get data => _data;
  set data(LinesData d) {
    _data = d;
    t = t.clamp(d.minT, d.nowT).toDouble();
    if (selected.value != null && !d.byId.containsKey(selected.value)) selected.value = null;
    _lastKey = '';
    _lastCap = null;
    caption.value = null;
    notifyListeners();
  }

  Set<String>? _focus;
  set focus(Set<String>? ids) {
    _focus = ids == null || ids.isEmpty ? null : ids;
    notifyListeners();
  }

  double t = 0;
  late double zoom;
  late double ppy;
  bool playing = false;
  _Jump? _jump;
  double _fling = 0;

  /// How far the view is panned from you, in pixels (positive: looking right).
  double cam = 0;
  double _camMin = 0, _camMax = 0, _gap = 40;
  _CamMove? _camMove;
  Set<String>? _snapTo;

  late final ValueNotifier<LinesStatus> status;

  /// The sky behind the lines, moving a little as they do.
  final sky = SkyController();
  final caption = ValueNotifier<LineMemory?>(null);
  final playingNow = ValueNotifier<bool>(false);

  /// The line you tapped, lit while the others dim.
  final selected = ValueNotifier<String?>(null);

  /// True while the view is panned away from you.
  final offCenter = ValueNotifier<bool>(false);

  /// Names on screen, for taps: (where, whose).
  final labelHits = <(Rect, String)>[];

  /// The "‹ 3" markers for people off to the side: (where, which way).
  final edgeHits = <(Rect, int)>[];

  _Geo? _geo;
  String _lastKey = '';
  LineMemory? _lastCap;
  double _drawnT = double.nan, _drawnCam = double.nan;

  double k(LinePerson p) {
    final s = selected.value;
    if (s != null) return p.id == s ? 1 : .22;
    return _focus != null && !_focus!.contains(p.id) ? .18 : 1;
  }

  void _setZoom(double z) {
    zoom = z.clamp(.5, 12).toDouble();
    ppy = base * zoom;
  }

  void setZoom(double z) {
    _setZoom(z);
    notifyListeners();
  }

  double clampT(double v) => v.clamp(_data.minT, _data.nowT).toDouble();

  void select(String? id) {
    if (selected.value == id) return;
    selected.value = id;
    notifyListeners();
  }

  /// Glides sideways until [id] (or you) is in the middle.
  void recenter([String? id]) => _camMove = _CamMove(cam, id == null ? null : {id}, null, .55);

  /// Brings [ids] (or you) to the middle; at once when not [animate]d, as
  /// soon as the next frame knows where they are.
  void centerOn(Set<String>? ids, {bool animate = true}) {
    if (animate) {
      _camMove = _CamMove(cam, ids, null, .9);
    } else {
      _snapTo = ids ?? const {};
      notifyListeners();
    }
  }

  void _panBy(double dx) {
    _camMove = null;
    cam = (cam + dx).clamp(_camMin, _camMax).toDouble();
  }

  void _glideBy(double dx) => _camMove = _CamMove(cam, null, (cam + dx).clamp(_camMin, _camMax).toDouble(), .45);

  double _camTarget(Set<String>? ids) {
    if (ids == null || ids.isEmpty) return 0;
    final ps = [for (final id in ids) ?_data.byId[id]];
    if (ps.isEmpty) return 0;
    final lanes = [for (final p in ps) p.lane(t.clamp(p.start, p.end ?? _data.nowT).toDouble())];
    final avg = lanes.reduce((a, b) => a + b) / lanes.length;
    return (avg * _gap).clamp(_camMin, _camMax).toDouble();
  }

  void tick(double dt) {
    final j = _jump;
    if (j != null) {
      j.elapsed += dt;
      final u = math.min(1.0, j.elapsed / j.duration);
      final e = u < .5 ? 4 * u * u * u : 1 - math.pow(-2 * u + 2, 3) / 2;
      t = j.from + (j.to - j.from) * e;
      if (u >= 1) _jump = null;
    } else if (playing) {
      t += dt * (34 / ppy);
      if (t >= _data.nowT) {
        t = _data.nowT;
        setPlaying(false);
      }
    } else if (_fling.abs() > .01) {
      t = clampT(t + _fling * dt);
      _fling *= math.exp(-dt * 4);
    }
    final m = _camMove;
    if (m != null) {
      m.elapsed += dt;
      final u = math.min(1.0, m.elapsed / m.duration);
      final to = m.to ?? _camTarget(m.ids);
      cam = m.from + (to - m.from) * _ease(u);
      if (u >= 1) _camMove = null;
    }
    offCenter.value = cam.abs() > 16;
    sky.at = Offset(-cam, t * base);
    _report();
    // Nothing on screen moves by itself, so only repaint when something did.
    if (t != _drawnT || cam != _drawnCam) {
      _drawnT = t;
      _drawnCam = cam;
      notifyListeners();
    }
  }

  void _report() {
    final key = '${(t * 4).floor()}|${zoom.toStringAsFixed(2)}|${t >= _data.nowT - .02}';
    if (key != _lastKey) {
      _lastKey = key;
      status.value = LinesStatus(t, zoom, _countAt(t));
    }
    LineMemory? cap;
    for (final m in _data.memories) {
      if (m.t <= t + 1e-6 && t - m.t < 1.3) cap = m;
    }
    if (!identical(cap, _lastCap)) {
      _lastCap = cap;
      caption.value = cap;
    }
  }

  int _countAt(double at) => _data.people.where((p) => !p.isYou && p.aliveAt(at)).length;

  void setPlaying(bool v) {
    if (v && t >= _data.nowT - .01) t = _data.minT;
    _jump = null;
    _fling = 0;
    playing = v;
    playingNow.value = v;
    if (v) recenter(selected.value);
  }

  void toggle() => setPlaying(!playing);

  void goTo(double to, {double duration = .75}) {
    if (playing) setPlaying(false);
    _fling = 0;
    _jump = _Jump(t, clampT(to), duration);
  }

  void toStart() {
    goTo(_data.minT);
    recenter(selected.value);
  }

  void toNow() {
    goTo(_data.nowT);
    recenter(selected.value);
  }

  /// The next memory (of whoever's selected, if anyone).
  void nextMemory() {
    final who = selected.value;
    final m = _data.memories.where((m) => m.t > t + .01 && (who == null || m.who == who)).firstOrNull;
    goTo(m?.t ?? _data.nowT);
    recenter(who);
  }

  void previousMemory() {
    final who = selected.value;
    final m = _data.memories.where((m) => m.t < t - .01 && (who == null || m.who == who)).lastOrNull;
    goTo(m?.t ?? _data.minT);
    recenter(who);
  }

  /// Whose line (or name) is at [pos], if anyone's.
  String? hitAt(Offset pos) {
    final g = _geo;
    if (g == null) return null;
    for (final (rect, id) in labelHits) {
      if (rect.inflate(6).contains(pos)) return id;
    }
    String? best;
    var bestD = 20.0;
    if ((pos.dy - g.nowY).abs() < 18) {
      for (final p in _data.people) {
        if (!p.aliveAt(t)) continue;
        final d = (g.px(p, t).$1 - pos.dx).abs();
        if (d < bestD) (best, bestD) = (p.id, d);
      }
      if (best != null) return best;
    }
    final yr = g.yearAt(pos.dy);
    if (yr > t) return null;
    for (final p in _data.people) {
      if (p.start > yr || (p.end ?? t) < yr) continue;
      final d = (g.px(p, yr).$1 - pos.dx).abs();
      if (d < bestD) (best, bestD) = (p.id, d);
    }
    return best;
  }

  // Input, from LinesView.
  void _dragBy(Offset d) {
    if (d.dy != 0) {
      _jump = null;
      _fling = 0;
      if (playing) setPlaying(false);
      t = clampT(t + d.dy / ppy);
    }
    if (d.dx != 0) _panBy(-d.dx);
  }

  void _flingAt(double pixelsPerSecond) => _fling = (pixelsPerSecond / ppy).clamp(-30, 30).toDouble();

  @override
  void dispose() {
    status.dispose();
    caption.dispose();
    playingNow.dispose();
    selected.dispose();
    offCenter.dispose();
    sky.dispose();
    super.dispose();
  }
}

class _Jump {
  _Jump(this.from, this.to, this.duration);

  final double from;
  final double to;
  final double duration;
  double elapsed = 0;
}

class _CamMove {
  _CamMove(this.from, this.ids, this.to, this.duration);

  final double from;

  /// Whom to centre on (you when null), followed as they move…
  final Set<String>? ids;

  /// …or a fixed place.
  final double? to;
  final double duration;
  double elapsed = 0;
}

/// Draws the timeline and moves it: drag up and down through the years,
/// sideways to look around, pinch to zoom, tap a line to pick someone out.
class LinesView extends StatefulWidget {
  const LinesView({super.key, required this.controller, this.interactive = true, this.onInteract});

  final LinesController controller;
  final bool interactive;
  final VoidCallback? onInteract;

  @override
  State<LinesView> createState() => _LinesViewState();
}

class _LinesViewState extends State<LinesView> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double _z0 = 1;
  int _pointers = 0;

  /// Each drag moves one way only, through time or sideways, decided by
  /// its first few pixels.
  Axis? _axis;
  Offset _acc = Offset.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      final dt = math.min(.05, (elapsed - _last).inMicroseconds / 1e6);
      _last = elapsed;
      widget.controller.tick(dt);
    })
      ..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _drag(Offset d) {
    final c = widget.controller;
    if (_axis == null) {
      _acc += d;
      if (_acc.distance < 8) return;
      _axis = _acc.dx.abs() > _acc.dy.abs() ? Axis.horizontal : Axis.vertical;
      d = _acc;
    }
    c._dragBy(_axis == Axis.horizontal ? Offset(d.dx, 0) : Offset(0, d.dy));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    // The sky has its own layer, so its rare moments never redraw the lines.
    final paint = Stack(
      fit: StackFit.expand,
      children: [
        Sky(controller: c.sky),
        RepaintBoundary(child: CustomPaint(painter: _LinesPainter(c), size: Size.infinite)),
      ],
    );
    if (!widget.interactive) return paint;
    return Listener(
      onPointerDown: (_) {
        _pointers++;
        widget.onInteract?.call();
      },
      onPointerUp: (_) => _pointers = math.max(0, _pointers - 1),
      onPointerCancel: (_) => _pointers = math.max(0, _pointers - 1),
      onPointerSignal: (e) {
        if (e is PointerScrollEvent) {
          final d = e.scrollDelta;
          c._dragBy(d.dx.abs() > d.dy.abs() ? Offset(-d.dx, 0) : Offset(0, -d.dy));
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          widget.onInteract?.call();
          for (final (rect, dir) in c.edgeHits) {
            if (rect.inflate(8).contains(d.localPosition)) {
              c._glideBy(dir * (c._geo?.plotW ?? 300) * .6);
              return;
            }
          }
          c.select(c.hitAt(d.localPosition));
        },
        onScaleStart: (d) {
          _z0 = c.zoom;
          _axis = null;
          _acc = Offset.zero;
        },
        onScaleUpdate: (d) {
          if (_pointers >= 2 || d.pointerCount >= 2) {
            c.setZoom(_z0 * d.scale);
          } else {
            _drag(d.focalPointDelta);
          }
        },
        onScaleEnd: (d) {
          if (_axis == Axis.vertical && d.pointerCount == 0 && _pointers < 2) c._flingAt(d.velocity.pixelsPerSecond.dy);
        },
        child: paint,
      ),
    );
  }
}

/// Where things are on screen this frame.
class _Geo {
  _Geo({
    required this.c,
    required this.w,
    required this.nowY,
    required this.cx,
    required this.gap,
    required this.ppy,
    required this.t,
    required this.axisW,
  });

  final LinesController c;
  final double w, nowY, cx, gap, ppy, t, axisW;

  double get plotW => w - axisW;
  double sy(double y) => nowY + (t - y) * ppy;
  double yearAt(double py) => t - (py - nowY) / ppy;

  static double _sway(double sd, double y) =>
      .65 * math.sin(y * .8 + sd * 2 * math.pi) + .35 * math.sin(y * 1.9 + (sd * 7.31 % 1) * 2 * math.pi);

  /// A gentle sideways drift, at most 9% of the gap between lines, and
  /// calmer still on your own line. Its frequency doubles with each
  /// doubling of zoom, so the waves stay roughly 165–390px long on screen.
  double wave(LinePerson p, double y) {
    final amp = math.min(7.0, gap * .09) * (p.isYou ? .35 : 1);
    final l = math.log(c.zoom) / math.ln2;
    final o = l.floorToDouble();
    final f = math.pow(2, o).toDouble() * (LinesController.base / 50);
    final a = _sway(p.seed, y * f);
    final u = _ease(l - o);
    return amp * (u <= 0 ? a : a + (_sway(p.seed, y * f * 2) - a) * u);
  }

  /// x on screen, and depth (-1 behind, 1 in front) where partners twine.
  (double, double) px(LinePerson p, double y) {
    var x = cx + p.lane(y) * gap - c.cam;
    var drift = wave(p, y);
    final tw = c.data.coupleAt(p.id, y);
    if (tw == null) return (x + drift, 0);
    final (couple, m) = tw;
    final lead = c.data.byId[couple.a];
    if (lead != null && lead != p) drift = drift * (1 - m) + wave(lead, y) * m;
    final s = p.id == couple.a ? -1.0 : 1.0;
    // A twist every ~50px, close enough that the pair reads as one rope.
    final th = (y * ppy) / 8;
    x += s * 1.8 * m * math.sin(th);
    return (x + drift, m > .05 ? s * math.cos(th) : 0);
  }
}

class _Run {
  _Run(this.color, this.alpha, this.k, this.pts);

  final Color color;
  final double alpha;
  final double k;
  final List<Offset> pts;
}

class _Label {
  _Label(this.cx, this.parts, this.k, this.since);

  final double cx;
  final List<_Part> parts;
  final double k;

  /// When the first of them arrived: the newer of two names in the same
  /// place gives way to the older.
  final double since;
  double fade = 1;
}

/// One name (or the "&") in a now-row label: where it sits when names are
/// in a row ([flatX]) and when they run up the lines ([col], [along]).
class _Part {
  _Part(this.text, this.color, this.id, this.alpha, {required this.flatX, required this.col, required this.along});

  final String text;
  final Color color;
  final String? id;
  final double alpha;
  final double flatX;
  final double col;
  final double along;
}

double _lerp(double a, double b, double u) => a + (b - a) * u;

class _LinesPainter extends CustomPainter {
  _LinesPainter(this.c) : super(repaint: c);

  final LinesController c;

  static const axisW = 46.0;
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static final _text = <String, TextPainter>{};

  TextPainter _tp(String s, double size, Color color, FontWeight weight, {double? maxWidth}) {
    final key = '$s|$size|${color.toARGB32()}|${weight.value}|$maxWidth';
    var tp = _text[key];
    if (tp == null) {
      if (_text.length > 600) _text.clear();
      tp = _text[key] = TextPainter(
        text: TextSpan(text: s, style: Txt.sans(size, color: color, weight: weight)),
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.noScaling,
        maxLines: 1,
        ellipsis: maxWidth == null ? null : '…',
      )..layout(maxWidth: maxWidth ?? double.infinity);
    }
    return tp;
  }

  /// How a line fades: drifting apart fades it out over its last year or
  /// so; a start nobody gave fades it in.
  static double _fade(LinePerson p, double y) {
    var f = 1.0;
    if (p.exit == Left.drifted && p.end != null) f *= 1 - .85 * _ease((y - (p.end! - 1.2)) / 1.2);
    if (!p.dated) f *= .12 + .88 * _ease((y - p.start) / 3);
    return f;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (w < 10 || h < 10) return;
    canvas.clipRect(Offset.zero & size);
    final d = c.data;
    final nowY = (h * c.nowRatio).roundToDouble();
    final half = (w - axisW) / 2;
    final gap = d.people.length <= 1 ? 64.0 : ((half - 26) / d.widest).clamp(30.0, 64.0);
    final cx = axisW + half;
    c
      .._gap = gap
      .._camMin = math.min(0, d.leftmost * gap + half - 40)
      .._camMax = math.max(0, d.rightmost * gap - half + 40);
    if (c._snapTo != null) {
      c.cam = c._camTarget(c._snapTo);
      c._snapTo = null;
    }
    c.cam = c.cam.clamp(c._camMin, c._camMax).toDouble();
    final t = c.t, ppy = c.ppy;
    final g = c._geo = _Geo(c: c, w: w, nowY: nowY, cx: cx, gap: gap, ppy: ppy, t: t, axisW: axisW);
    c.labelHits.clear();
    c.edgeHits.clear();

    // No fill: the sky (LinesView) is behind.
    final yTop = t + nowY / ppy, yBot = t - (h - nowY) / ppy;

    // Ruled years.
    final step = ppy >= 90 ? 1 : ppy >= 40 ? 2 : 5;
    final rule = Paint();
    for (var y = yBot.ceil(); y <= yTop; y++) {
      final yy = g.sy(y.toDouble()).roundToDouble();
      rule.color = Tone.text.withValues(alpha: y % step == 0 ? .07 : .03);
      canvas.drawRect(Rect.fromLTWH(axisW, yy, w - axisW, 1), rule);
    }

    final plot = Rect.fromLTWH(axisW + 1, 0, w - axisW - 1, h);
    canvas.save();
    canvas.clipRect(plot);

    // Before you were born: a faint dashed spine where you'll be.
    final you = d.byId[d.youId];
    if (you != null && yBot < you.start) {
      final x = cx - c.cam;
      final dash = Paint()..color = Tone.amber.withValues(alpha: .22);
      final top = g.sy(math.min(t, you.start)), bottom = math.min(h, g.sy(yBot));
      for (var y = bottom; y > top; y -= 9) {
        canvas.drawRect(Rect.fromLTWH(x - .6, math.max(top, y - 4), 1.2, math.min(4, y - top)), dash);
      }
    }

    // Each line, split into runs in front of and behind a partner, and
    // where its fade changes.
    final back = <_Run>[], front = <_Run>[], glows = <_Run>[];
    final st = math.max(.015, 1.6 / ppy);
    for (final p in d.people) {
      final a = math.max(p.start, yBot - .3), b = math.min(p.end ?? double.infinity, t);
      if (b <= a) continue;
      final faded = p.end != null && p.end! < t;
      final kk = c.k(p);
      final all = _Run(p.color, faded ? .5 : 1, kk, []);
      glows.add(all);
      _Run? run;
      int? sign;
      for (var y = a;; y += st) {
        final yy = math.min(y, b);
        final (x, z) = g.px(p, yy);
        final s = z > 0 ? 1 : z < 0 ? -1 : 0;
        final pt = Offset(x, g.sy(yy));
        final al = ((faded ? .5 : 1) * _fade(p, yy) * 10).round() / 10;
        all.pts.add(pt);
        if (run == null || s != sign || al != run.alpha) {
          final prev = run?.pts.last;
          run = _Run(p.color, al, kk, [?prev, pt]);
          (s < 0 ? back : front).add(run);
          sign = s;
        } else {
          run.pts.add(pt);
        }
        if (yy >= b) break;
      }
    }
    Path path(List<Offset> pts) {
      final out = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (var i = 1; i < pts.length; i++) {
        out.lineTo(pts[i].dx, pts[i].dy);
      }
      return out;
    }

    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    void stroke(List<Offset> pts, double sw, Color col, double alpha, {BlendMode blend = BlendMode.srcOver, StrokeCap cap = StrokeCap.round}) {
      if (pts.length < 2 || alpha <= 0) return;
      pen
        ..strokeWidth = sw
        ..strokeCap = cap
        ..blendMode = blend
        ..color = col.withValues(alpha: alpha.clamp(0, 1).toDouble());
      canvas.drawPath(path(pts), pen);
    }

    for (final r in glows) {
      stroke(r.pts, 9, r.color, .07 * r.alpha * r.k, blend: BlendMode.plus);
      stroke(r.pts, 4.5, r.color, .1 * r.alpha * r.k, blend: BlendMode.plus);
    }
    for (final r in back) {
      stroke(r.pts, 2.2, r.color, .9 * r.alpha * r.k);
    }
    for (final r in front) {
      if (r.pts.length > 6 && r.k == 1 && r.alpha >= .9) stroke(r.pts.sublist(2, r.pts.length - 2), 5, Tone.page, 1, cap: StrokeCap.butt);
    }
    for (final r in front) {
      stroke(r.pts, 2.4, r.color, r.alpha * r.k);
    }

    // Where lines begin, and where they end: a ring for a death, a fade for
    // drifting apart. Lines that end are named where they end.
    final fill = Paint();
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    final taken = <Rect>[];
    for (final p in d.people) {
      final kk = c.k(p);
      if (p.dated && p.start > yBot && p.start <= t) {
        final (x, _) = g.px(p, p.start);
        canvas.drawCircle(Offset(x, g.sy(p.start)), 3, fill..color = p.color.withValues(alpha: kk));
      }
      final end = p.end;
      if (end == null || end >= t || end < yBot) continue;
      final (x, _) = g.px(p, end);
      final y = g.sy(end);
      if (p.exit == Left.passed) {
        canvas.drawCircle(Offset(x, y), 4, fill..color = Tone.page);
        canvas.drawCircle(Offset(x, y), 4, ring..color = p.color.withValues(alpha: .75 * kk));
      }
      if (p.name.isEmpty) continue;
      final tp = _tp(p.name, 10.5, p.color.withValues(alpha: .75 * kk), FontWeight.w600);
      final spots = p.exit == Left.passed
          ? [Offset(x + 8, y - tp.height / 2), Offset(x - 8 - tp.width, y - tp.height / 2)]
          : [Offset(x - tp.width / 2, y - 6 - tp.height), Offset(x + 6, y - tp.height / 2)];
      for (final o in spots) {
        final r = o & tp.size;
        if (taken.any((q) => q.overlaps(r.inflate(2)))) continue;
        taken.add(r);
        tp.paint(canvas, o);
        c.labelHits.add((r, p.id));
        break;
      }
    }

    // Memories: beads on the lines, glowing as the now row passes them.
    for (final m in d.memories) {
      final p = d.byId[m.who];
      if (p == null || m.t > t || m.t < yBot - 1) continue;
      final (x, _) = g.px(p, m.t);
      final y = g.sy(m.t), age = t - m.t, kk = c.k(p);
      final lit = age < .45 && !c.quiet;
      if (lit) {
        final glow = 1 - age / .45;
        canvas.drawCircle(Offset(x, y), 5 + 9 * glow, fill..color = Tone.amber.withValues(alpha: .35 * glow * kk));
      }
      canvas.drawCircle(Offset(x, y), 3.6, fill..color = Tone.page.withValues(alpha: kk));
      canvas.drawCircle(Offset(x, y), 3.6, ring..color = (lit ? Tone.amber : p.color).withValues(alpha: kk));
    }
    canvas.restore();

    // Fade into the controls at the bottom.
    canvas.drawRect(
      Rect.fromLTWH(axisW + 1, h - 70, w, 70),
      Paint()..shader = ui.Gradient.linear(Offset(0, h - 70), Offset(0, h), [Tone.page.withValues(alpha: 0), Tone.page]),
    );

    // Year labels down the axis (the now row names its own year).
    for (var y = yBot.ceil(); y <= yTop; y++) {
      final yy = g.sy(y.toDouble());
      if (y % step != 0 || y == t.floor() || (yy - nowY).abs() <= 20) continue;
      final tp = _tp('$y', 11, Tone.faint, FontWeight.w500);
      tp.paint(canvas, Offset(axisW - 8 - tp.width, yy - tp.height / 2));
    }
    canvas.drawRect(Rect.fromLTWH(axisW, 0, 1, h), Paint()..color = Tone.text.withValues(alpha: .08));

    // The now row.
    canvas.drawRect(Rect.fromLTWH(axisW, nowY, w - axisW, 1), Paint()..color = Tone.amber.withValues(alpha: .45));
    if (ppy >= 60) {
      final mo = _tp(_months[math.min(11, ((t % 1) * 12).floor())], 11, Tone.amber, FontWeight.w600);
      final yr = _tp('${t.floor()}', 11, Tone.amber, FontWeight.w600);
      mo.paint(canvas, Offset(axisW - 8 - mo.width, nowY - 7 - mo.height / 2));
      yr.paint(canvas, Offset(axisW - 8 - yr.width, nowY + 7 - yr.height / 2));
    } else {
      final yr = _tp('${t.floor()}', 12, Tone.amber, FontWeight.w600);
      yr.paint(canvas, Offset(axisW - 8 - yr.width, nowY - yr.height / 2));
    }
    canvas.drawCircle(Offset(axisW, nowY), 3, Paint()..color = Tone.amber);

    // Everyone here now: a dot each (a shared one for a twined pair), a
    // name each, and a marker for those off to the side.
    canvas.save();
    canvas.clipRect(plot);
    // A couple shares one group from the moment they start coming
    // together, with how far along they are, so the names and dots can move
    // into each other smoothly instead of switching over halfway.
    final groups = <String, List<LinePerson>>{};
    final joined = <String, (LineCouple, double)>{};
    for (final p in d.people) {
      if (!p.aliveAt(t)) continue;
      final tw = d.coupleAt(p.id, t);
      final other = tw == null ? null : d.byId[tw.$1.other(p.id)];
      final pair = tw != null && tw.$2 > .01 && other != null && other.aliveAt(t);
      final key = pair ? tw.$1.a : p.id;
      (groups[key] ??= []).add(p);
      if (pair) joined[key] = tw;
    }
    final labels = <_Label>[];
    var offLeft = 0, offRight = 0;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = Tone.page;
    for (final entry in groups.entries) {
      final ps = entry.value..sort((a, b) => a.id == entry.key ? -1 : (b.id == entry.key ? 1 : 0));
      final xs = [for (final p in ps) g.px(p, t).$1];
      final gx = xs.reduce((a, b) => a + b) / xs.length;
      if (gx < axisW + 6) {
        offLeft++;
        continue;
      }
      if (gx > w - 6) {
        offRight++;
        continue;
      }
      final gk = ps.map(c.k).reduce(math.max);
      for (var i = 0; i < ps.length; i++) {
        canvas.drawCircle(
          Offset(xs[i], nowY),
          8,
          Paint()
            ..blendMode = BlendMode.plus
            ..color = ps[i].color.withValues(alpha: .16 * c.k(ps[i])),
        );
      }
      final couple = ps.length == 2 ? joined[entry.key] : null;
      final s = couple?.$2 ?? 0.0;
      if (couple != null) {
        // The moment they join: a ring in both their colours spreads out
        // from the shared dot.
        final u = (t - couple.$1.from - .9) / .6;
        if (u > 0 && u < 1) {
          final r = 6 + 18 * _ease(u);
          final a = (1 - u) * .55 * gk;
          final ring = Rect.fromCircle(center: Offset(gx, nowY), radius: r);
          final stroke = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6 * (1 - u) + .4;
          canvas.drawArc(ring, math.pi / 2, math.pi, false, stroke..color = ps[0].color.withValues(alpha: a));
          canvas.drawArc(ring, -math.pi / 2, math.pi, false, stroke..color = ps[1].color.withValues(alpha: a));
        }
      }
      if (couple != null && (xs[0] - xs[1]).abs() < 2.5) {
        final rect = Rect.fromCircle(center: Offset(gx, nowY), radius: 5.5);
        final left = xs[0] <= xs[1] ? ps[0] : ps[1], right = left == ps[0] ? ps[1] : ps[0];
        canvas.drawArc(rect, math.pi / 2, math.pi, true, Paint()..color = left.color.withValues(alpha: gk));
        canvas.drawArc(rect, -math.pi / 2, math.pi, true, Paint()..color = right.color.withValues(alpha: gk));
        canvas.drawCircle(Offset(gx, nowY), 5.5, edge);
      } else {
        // Still apart (or only just meeting): a dot each, the one nearer
        // you on top, so they slide over one another into the shared dot.
        for (var i = ps.length - 1; i >= 0; i--) {
          final p = ps[i];
          // A new line's dot grows in where it begins.
          final born = p.dated && p.start > d.minT + 1 ? _ease((t - p.start) / .5) : 1.0;
          final r = (p.isYou ? 5.5 : 5.0) * (.25 + .75 * born);
          canvas.drawCircle(Offset(xs[i], nowY), r, Paint()..color = p.color.withValues(alpha: c.k(p)));
          canvas.drawCircle(Offset(xs[i], nowY), r, edge);
        }
      }

      // Each name's place, apart and together. Together they read "A & B"
      // from the first one's dot; as they come together the second name
      // rises and slides in after the "&", and back out when they part.
      String nm(LinePerson p) => p.name.isEmpty ? '…' : p.name;
      final a = ps[0];
      final wa = _tp(nm(a), 12, a.color, FontWeight.w600).width;
      final parts = <_Part>[_Part(nm(a), a.color, a.id, c.k(a), flatX: xs[0] - wa / 2, col: xs[0], along: 0)];
      if (ps.length == 2) {
        final b = ps[1];
        final wb = _tp(nm(b), 12, b.color, FontWeight.w600).width;
        final amp = _tp(' & ', 12, Tone.faint, FontWeight.w600).width;
        final rise = _ease(math.min(1, s * 1.8)), over = _ease(s);
        if (couple == null) {
          parts.add(_Part(nm(b), b.color, b.id, c.k(b), flatX: xs[1] - wb / 2, col: xs[1], along: 0));
        } else {
          final left = gx - (wa + amp + wb) / 2;
          parts[0] = _Part(nm(a), a.color, a.id, c.k(a), flatX: _lerp(xs[0] - wa / 2, left, over), col: xs[0], along: 0);
          parts.add(_Part(' & ', Tone.faint, null, gk * _ease((s - .45) / .55), flatX: _lerp(xs[0] + wa / 2, left + wa, over), col: xs[0], along: wa));
          parts.add(_Part(
            nm(b),
            b.color,
            b.id,
            c.k(b),
            flatX: _lerp(xs[1] - wb / 2, left + wa + amp, over),
            col: _lerp(xs[1], xs[0], over),
            along: (wa + amp) * rise,
          ));
        }
      }
      labels.add(_Label(gx, parts, gk, ps.map((p) => p.start).reduce(math.min)));
    }

    // Names sit in a row above the dots when they fit; when they don't,
    // each is written up its own line instead of stacking into a tower.
    labels.sort((a, b) => a.cx.compareTo(b.cx));
    var flat = true;
    final shift = <double>[];
    var lastRight = double.negativeInfinity;
    for (final l in labels) {
      var lo = double.infinity, hi = double.negativeInfinity;
      for (final q in l.parts) {
        if (q.alpha < .05) continue;
        lo = math.min(lo, q.flatX);
        hi = math.max(hi, q.flatX + _tp(q.text, 12, q.color, FontWeight.w600).width);
      }
      final dx = lo < axisW + 4 ? axisW + 4 - lo : (hi > w - 4 ? w - 4 - hi : 0.0);
      if (lo + dx < lastRight + 8) flat = false;
      lastRight = hi + dx;
      shift.add(dx);
    }
    // Running up the lines, a name right on top of another (a child just
    // born out of a parent's line) waits, fading in as its line moves out.
    if (!flat) {
      for (var i = 0; i < labels.length; i++) {
        for (var j = i + 1; j < labels.length; j++) {
          final a = labels[i], b = labels[j];
          final gap = (a.parts.first.col - b.parts.first.col).abs();
          if (gap > 15) continue;
          final newer = a.since > b.since ? a : b;
          newer.fade = math.min(newer.fade, ((gap - 4) / 11).clamp(0, 1).toDouble());
        }
      }
    }
    double q(double a) => (a.clamp(0, 1) * 20).round() / 20;
    for (var i = 0; i < labels.length; i++) {
      final l = labels[i];
      if (flat) {
        final ly = nowY - 25;
        for (final p in l.parts) {
          if (p.alpha < .05) continue;
          final tp = _tp(p.text, 12, p.color.withValues(alpha: q(p.alpha)), FontWeight.w600);
          final x = p.flatX + shift[i];
          canvas.drawRect(Rect.fromLTWH(x - 3, ly, tp.width + 6, 15), Paint()..color = Tone.page.withValues(alpha: .8 * q(p.alpha)));
          tp.paint(canvas, Offset(x, ly + (15 - tp.height) / 2));
          if (p.id != null) c.labelHits.add((Rect.fromLTWH(x, ly - 1, tp.width, 17), p.id!));
        }
      } else {
        final room = nowY - 16;
        for (final p in l.parts) {
          final space = room - p.along, alpha = p.alpha * l.fade;
          if (alpha < .05 || space < 14) continue;
          final tp = _tp(p.text, 11.5, p.color.withValues(alpha: q(alpha)), FontWeight.w600, maxWidth: space);
          canvas.save();
          canvas.translate(p.col, nowY - 11 - p.along);
          canvas.rotate(-math.pi / 2);
          tp.paint(canvas, Offset(0, -tp.height / 2));
          canvas.restore();
          if (p.id != null) c.labelHits.add((Rect.fromLTWH(p.col - 8, nowY - 11 - p.along - tp.width, 16, tp.width), p.id!));
        }
      }
    }
    // People off to the side.
    void chip(String s, int dir) {
      final tp = _tp(s, 11, Tone.soft, FontWeight.w600);
      final bw = tp.width + 16, bh = 22.0;
      final x = dir < 0 ? axisW + 8 : w - 8 - bw, y = nowY + 12;
      final r = RRect.fromRectAndRadius(Rect.fromLTWH(x, y, bw, bh), const Radius.circular(11));
      canvas.drawRRect(r, Paint()..color = Tone.card);
      canvas.drawRRect(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = Tone.edge,
      );
      tp.paint(canvas, Offset(x + 8, y + (bh - tp.height) / 2));
      c.edgeHits.add((r.outerRect, dir));
    }

    if (offLeft > 0) chip('‹ $offLeft', -1);
    if (offRight > 0) chip('$offRight ›', 1);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LinesPainter old) => old.c != c;
}
