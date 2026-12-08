import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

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

/// The timeline's state and its motion: the moment at the "now" row, the
/// zoom, playback, jumps between memories, and a little drift.
///
/// The "now" row stays put on screen and the years slide past it: a year
/// `y` is drawn at `nowY + (t - y) · ppy`.
class LinesController extends ChangeNotifier {
  LinesController({
    required LinesData data,
    double zoom = 1,
    this.nowRatio = .4,
    this.quiet = false,
    this.noTap = false,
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

  /// Taps don't play or pause (for previews).
  final bool noTap;

  LinesData _data;
  LinesData get data => _data;
  set data(LinesData d) {
    _data = d;
    t = t.clamp(d.minT, d.nowT).toDouble();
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
  double clock = 0;
  bool playing = false;
  _Jump? _jump;
  double _fling = 0;
  double scrollX = 0;
  double maxScrollX = 0;

  late final ValueNotifier<LinesStatus> status;
  final caption = ValueNotifier<LineMemory?>(null);
  final playingNow = ValueNotifier<bool>(false);

  /// Name labels on screen, for taps: (where, whose).
  final labelHits = <(Rect, String)>[];

  String _lastKey = '';
  LineMemory? _lastCap;

  double k(LinePerson p) => _focus != null && !_focus!.contains(p.id) ? .18 : 1;

  void _setZoom(double z) {
    zoom = z.clamp(.5, 12).toDouble();
    ppy = base * zoom;
  }

  void setZoom(double z) {
    _setZoom(z);
    notifyListeners();
  }

  double clampT(double v) => v.clamp(_data.minT, _data.nowT).toDouble();

  void tick(double dt) {
    clock += dt;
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
    _report();
    notifyListeners();
  }

  void _report() {
    final key = '${(t * 4).floor()}|${zoom.toStringAsFixed(2)}';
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

  int _countAt(double at) => _data.people.where((p) => p.id != _data.youId && p.aliveAt(at)).length;

  void setPlaying(bool v) {
    if (v && t >= _data.nowT - .01) t = _data.minT;
    _jump = null;
    _fling = 0;
    playing = v;
    playingNow.value = v;
  }

  void toggle() => setPlaying(!playing);

  void goTo(double to, {double duration = .75}) {
    if (playing) setPlaying(false);
    _fling = 0;
    _jump = _Jump(t, clampT(to), duration);
  }

  void toStart() => goTo(_data.minT);
  void toNow() => goTo(_data.nowT);

  void nextMemory() {
    final m = _data.memories.where((m) => m.t > t + .01).firstOrNull;
    goTo(m?.t ?? _data.nowT);
  }

  void previousMemory() {
    final m = _data.memories.where((m) => m.t < t - .01).lastOrNull;
    goTo(m?.t ?? _data.minT);
  }

  // Input, from LinesView.
  void _dragBy(Offset d) {
    _jump = null;
    _fling = 0;
    if (playing) setPlaying(false);
    t = clampT(t + d.dy / ppy);
    scrollX = (scrollX - d.dx).clamp(0, maxScrollX).toDouble();
  }

  void _flingAt(double pixelsPerSecond) => _fling = (pixelsPerSecond / ppy).clamp(-30, 30).toDouble();

  @override
  void dispose() {
    status.dispose();
    caption.dispose();
    playingNow.dispose();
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

/// Draws the timeline and moves it: tap to play or pause, drag through the
/// years, pinch to zoom, tap a name to open that person.
class LinesView extends StatefulWidget {
  const LinesView({super.key, required this.controller, this.interactive = true, this.onPerson, this.onInteract});

  final LinesController controller;
  final bool interactive;
  final ValueChanged<String>? onPerson;
  final VoidCallback? onInteract;

  @override
  State<LinesView> createState() => _LinesViewState();
}

class _LinesViewState extends State<LinesView> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double _z0 = 1;
  int _pointers = 0;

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

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final paint = RepaintBoundary(
      child: CustomPaint(painter: _LinesPainter(c, MediaQuery.textScalerOf(context)), size: Size.infinite),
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
          c._dragBy(Offset(0, -e.scrollDelta.dy));
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          for (final (rect, id) in c.labelHits) {
            if (rect.inflate(6).contains(d.localPosition)) {
              widget.onPerson?.call(id);
              return;
            }
          }
          if (!c.noTap) c.toggle();
        },
        onScaleStart: (d) => _z0 = c.zoom,
        onScaleUpdate: (d) {
          if (_pointers >= 2 || d.pointerCount >= 2) {
            c.setZoom(_z0 * d.scale);
          } else {
            c._dragBy(d.focalPointDelta);
          }
        },
        onScaleEnd: (d) {
          if (d.pointerCount == 0 && _pointers < 2) c._flingAt(d.velocity.pixelsPerSecond.dy);
        },
        child: paint,
      ),
    );
  }
}

class _Run {
  _Run(this.color, this.faded, this.k, this.pts);

  final Color color;
  final bool faded;
  final double k;
  final List<Offset> pts;
}

class _Label {
  _Label(this.cx, this.parts, this.width, this.k);

  final double cx;
  final List<(String, Color, String?)> parts;
  final double width;
  final double k;
}

class _LinesPainter extends CustomPainter {
  _LinesPainter(this.c, this.scaler) : super(repaint: c);

  final LinesController c;
  final TextScaler scaler;

  static const axisW = 46.0;
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static final _text = <String, TextPainter>{};

  late double _w, _h, _nowY, _slotL, _gap;

  TextPainter _tp(String s, double size, Color color, FontWeight weight) {
    final key = '$s|$size|${color.toARGB32()}|${weight.value}';
    var tp = _text[key];
    if (tp == null) {
      if (_text.length > 400) _text.clear();
      tp = _text[key] = TextPainter(
        text: TextSpan(text: s, style: Txt.sans(size, color: color, weight: weight)),
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.noScaling,
      )..layout();
    }
    return tp;
  }

  // Geometry -------------------------------------------------------------

  double slotX(int s) => _slotL + _gap * s - c.scrollX;

  double wave(int s, double y) =>
      5.5 * math.sin(y * .85 + s * 1.9) + 2.6 * math.sin(y * 2.2 + s * 4.3) + 1.1 * math.sin(c.clock * .9 + s * 2.1);

  double base(int s, double y) => slotX(s) + wave(s, y);

  static double ease(double u) {
    u = u.clamp(0, 1).toDouble();
    return u * u * (3 - 2 * u);
  }

  double merge(LinePerson p, double y) {
    if (p.partner == null) return 0;
    var m = ease((y - p.union) / 1.4);
    if (p.unionEnd != null) m *= 1 - ease((y - p.unionEnd!) / .9);
    return m;
  }

  /// x on screen, and depth (-1 behind, 1 in front) where partners twine.
  (double, double) px(LinePerson p, double y) {
    var b = base(p.slot, y);
    final from = p.from;
    if (from != null && y < p.start + 1.8) {
      final u = ease((y - p.start) / 1.8);
      b = base(from, y) * (1 - u) + b * u;
    }
    if (p.partner == null) return (b, 0);
    final m = merge(p, y);
    final q = c.data.byId[p.partner];
    // Apart before they meet, and again if they part (but a line left on
    // its own after a death moves to the middle).
    final parted = p.unionEnd != null && y > p.unionEnd! && (q?.end == null || q!.end! > p.unionEnd! + .01) && (p.end == null || p.end! > p.unionEnd! + .01);
    final pre = y < p.union + 1.4 || parted ? 1 - m : 0;
    final th = (y * c.ppy) / 6;
    return (b + p.side * (16 * pre + 3.6 * m * math.sin(th)), m > .05 ? p.side * math.cos(th) : 0);
  }

  double sy(double y) => _nowY + (c.t - y) * c.ppy;

  // Drawing ----------------------------------------------------------------

  @override
  void paint(Canvas canvas, Size size) {
    _w = size.width;
    _h = size.height;
    if (_w < 10 || _h < 10) return;
    _nowY = (_h * c.nowRatio).roundToDouble();
    final d = c.data;
    final n = d.slots;
    _slotL = axisW + 26;
    final r = _w - 22;
    _gap = n <= 1 ? 0 : (r - _slotL) / (n - 1);
    if (n <= 1) _slotL = (axisW + _w) / 2;
    if (n > 1 && _gap < 34) {
      _gap = 34;
      c.maxScrollX = _slotL + _gap * (n - 1) - r;
    } else {
      c.maxScrollX = 0;
    }
    c.scrollX = c.scrollX.clamp(0, c.maxScrollX).toDouble();

    final t = c.t, ppy = c.ppy;
    canvas.drawRect(Offset.zero & size, Paint()..color = Tone.page);
    final yTop = t + _nowY / ppy, yBot = t - (_h - _nowY) / ppy;

    // Ruled years.
    final step = ppy >= 90 ? 1 : ppy >= 40 ? 2 : 5;
    final rule = Paint();
    for (var y = yBot.ceil(); y <= yTop; y++) {
      final yy = sy(y.toDouble()).roundToDouble();
      rule.color = Tone.text.withValues(alpha: y % step == 0 ? .07 : .03);
      canvas.drawRect(Rect.fromLTWH(axisW, yy, _w - axisW, 1), rule);
    }

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(axisW + 1, 0, _w - axisW - 1, _h));

    // Each line as runs in front of and behind its partner.
    final back = <_Run>[], front = <_Run>[], glows = <_Run>[];
    final st = math.max(.015, 1.6 / ppy);
    for (final p in d.people) {
      final a = math.max(p.start, yBot - .3), b = math.min(p.end ?? 1e9, t);
      if (b <= a) continue;
      final faded = p.end != null && p.end! < t;
      final kk = c.k(p);
      final all = _Run(p.color, faded, kk, []);
      glows.add(all);
      _Run? run;
      int? sign;
      for (var y = a;; y += st) {
        final yy = math.min(y, b);
        final (x, z) = px(p, yy);
        final s = z > 0 ? 1 : z < 0 ? -1 : 0;
        final pt = Offset(x, sy(yy));
        all.pts.add(pt);
        if (run == null || s != sign) {
          final prev = run?.pts.last;
          run = _Run(p.color, faded, kk, [?prev, pt]);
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
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void stroke(List<Offset> pts, double w, Color col, double alpha, {BlendMode blend = BlendMode.srcOver, StrokeCap cap = StrokeCap.round}) {
      if (pts.length < 2 || alpha <= 0) return;
      pen
        ..strokeWidth = w
        ..strokeCap = cap
        ..blendMode = blend
        ..color = col.withValues(alpha: alpha.clamp(0, 1).toDouble());
      canvas.drawPath(path(pts), pen);
    }

    for (final g in glows) {
      stroke(g.pts, 9, g.color, (g.faded ? .04 : .07) * g.k, blend: BlendMode.plus);
      stroke(g.pts, 4.5, g.color, (g.faded ? .05 : .1) * g.k, blend: BlendMode.plus);
    }
    for (final r in back) {
      stroke(r.pts, 2.2, r.color, (r.faded ? .45 : .9) * r.k);
    }
    for (final r in front) {
      if (r.pts.length > 6 && r.k == 1) stroke(r.pts.sublist(2, r.pts.length - 2), 5, Tone.page, 1, cap: StrokeCap.butt);
    }
    for (final r in front) {
      stroke(r.pts, 2.4, r.color, (r.faded ? .5 : 1) * r.k);
    }

    // Memories: beads on the lines, glowing as the now row passes them.
    final fill = Paint();
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    for (final m in d.memories) {
      final p = d.byId[m.who];
      if (p == null || m.t > t || m.t < yBot - 1) continue;
      final (x, _) = px(p, m.t);
      final y = sy(m.t), age = t - m.t, kk = c.k(p);
      final lit = age < .45 && !c.quiet;
      if (lit) {
        final g = 1 - age / .45;
        canvas.drawCircle(Offset(x, y), 5 + 9 * g, fill..color = Tone.amber.withValues(alpha: .35 * g * kk));
      }
      canvas.drawCircle(Offset(x, y), 3.6, fill..color = Tone.page.withValues(alpha: kk));
      canvas.drawCircle(Offset(x, y), 3.6, ring..color = (lit ? Tone.amber : p.color).withValues(alpha: kk));
    }
    canvas.restore();

    // Fade into the controls at the bottom.
    canvas.drawRect(
      Rect.fromLTWH(axisW + 1, _h - 70, _w, 70),
      Paint()..shader = ui.Gradient.linear(Offset(0, _h - 70), Offset(0, _h), [Tone.page.withValues(alpha: 0), Tone.page]),
    );

    // Year labels down the axis.
    for (var y = yBot.ceil(); y <= yTop; y++) {
      final yy = sy(y.toDouble());
      if (y % step != 0 || (yy - _nowY).abs() <= 20) continue;
      final tp = _tp('$y', 11, Tone.faint, FontWeight.w500);
      tp.paint(canvas, Offset(axisW - 8 - tp.width, yy - tp.height / 2));
    }
    canvas.drawRect(Rect.fromLTWH(axisW, 0, 1, _h), Paint()..color = Tone.text.withValues(alpha: .08));

    // The now row.
    canvas.drawRect(Rect.fromLTWH(axisW, _nowY, _w - axisW, 1), Paint()..color = Tone.amber.withValues(alpha: .45));
    if (ppy >= 60) {
      final mo = _tp(_months[math.min(11, ((t % 1) * 12).floor())], 11, Tone.amber, FontWeight.w600);
      final yr = _tp('${t.floor()}', 11, Tone.amber, FontWeight.w600);
      mo.paint(canvas, Offset(axisW - 8 - mo.width, _nowY - 7 - mo.height / 2));
      yr.paint(canvas, Offset(axisW - 8 - yr.width, _nowY + 7 - yr.height / 2));
    } else {
      final yr = _tp('${t.floor()}', 12, Tone.amber, FontWeight.w600);
      yr.paint(canvas, Offset(axisW - 8 - yr.width, _nowY - yr.height / 2));
    }
    canvas.drawCircle(Offset(axisW, _nowY), 3, Paint()..color = Tone.amber);

    // Per slot: people still to come wait above the row, people who left
    // end in a ring, and everyone here now gets a dot and a name.
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(axisW + 1, 0, _w - axisW - 1, _h));
    final labels = <_Label>[];
    final bySlot = <int, List<LinePerson>>{};
    for (final p in d.people) {
      (bySlot[p.slot] ??= []).add(p);
    }
    for (var s = 0; s < n; s++) {
      final g = bySlot[s] ?? const <LinePerson>[];
      final active = [for (final p in g) if (p.aliveAt(t)) p];
      for (final p in g) {
        if (p.start > t) {
          final y = sy(p.start);
          if (y < -20) continue;
          final (x, _) = px(p, p.start);
          final kk = c.k(p);
          canvas.drawCircle(Offset(x, y), 3.6, fill..color = Tone.page.withValues(alpha: .9 * kk));
          canvas.drawCircle(Offset(x, y), 3.6, ring..color = p.color.withValues(alpha: .9 * kk));
          final tp = _tp(p.name, 11, p.color.withValues(alpha: .9 * kk), FontWeight.w600);
          tp.paint(canvas, Offset(x - tp.width / 2, y - 9 - tp.height + 2));
        } else if (p.end != null && p.end! < t) {
          final y = sy(p.end!);
          if (y > _h + 10) continue;
          final (x, _) = px(p, p.end!);
          final kk = c.k(p);
          canvas.drawCircle(Offset(x, y), 4, fill..color = Tone.page);
          canvas.drawCircle(
            Offset(x, y),
            4,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6
              ..color = p.color.withValues(alpha: .7 * kk),
          );
        }
      }
      if (active.isEmpty) continue;
      final xs = [for (final p in active) px(p, t).$1];
      final gk = active.map(c.k).reduce(math.max);
      for (var i = 0; i < active.length; i++) {
        canvas.drawCircle(
          Offset(xs[i], _nowY),
          8,
          Paint()
            ..blendMode = BlendMode.plus
            ..color = active[i].color.withValues(alpha: .16 * c.k(active[i])),
        );
      }
      final merged = active.length == 2 && merge(active[0], t) > .5;
      final edge = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Tone.page;
      if (merged) {
        final cx = base(s, t);
        final rect = Rect.fromCircle(center: Offset(cx, _nowY), radius: 5.5);
        final left = active[0].side < 0 ? active[0] : active[1], right = left == active[0] ? active[1] : active[0];
        canvas.drawArc(rect, math.pi / 2, math.pi, true, Paint()..color = left.color.withValues(alpha: gk));
        canvas.drawArc(rect, -math.pi / 2, math.pi, true, Paint()..color = right.color.withValues(alpha: gk));
        canvas.drawCircle(Offset(cx, _nowY), 5.5, edge);
      } else {
        for (var i = 0; i < active.length; i++) {
          canvas.drawCircle(Offset(xs[i], _nowY), 5, Paint()..color = active[i].color.withValues(alpha: c.k(active[i])));
          canvas.drawCircle(Offset(xs[i], _nowY), 5, edge);
        }
      }
      final cx = xs.reduce((a, b) => a + b) / xs.length;
      final parts = <(String, Color, String?)>[];
      for (var i = 0; i < active.length; i++) {
        if (i > 0) parts.add((' & ', Tone.faint, null));
        parts.add((active[i].name.isEmpty ? '…' : active[i].name, active[i].color, active[i].id));
      }
      final width = parts.fold<double>(0, (a, q) => a + _tp(q.$1, 12, q.$2, FontWeight.w600).width);
      labels.add(_Label(cx, parts, width, gk));
    }
    canvas.restore();

    // Names: each takes the lowest row where it fits, with a thin leader
    // down to its dot when it had to climb.
    c.labelHits.clear();
    labels.sort((a, b) => a.cx.compareTo(b.cx));
    final rows = <double>[];
    for (final l in labels) {
      final x0 = math.max(axisW + 4, math.min(_w - 4 - l.width, l.cx - l.width / 2));
      var row = 0;
      while (row < rows.length && rows[row] > x0 - 8) {
        row++;
      }
      if (row == rows.length) rows.add(0);
      rows[row] = x0 + l.width;
      final ly = _nowY - 14 - row * 17;
      if (row > 0) {
        canvas.drawRect(Rect.fromLTWH(l.cx.roundToDouble(), ly + 4, 1, _nowY - ly - 11), Paint()..color = Tone.text.withValues(alpha: .2 * l.k));
      }
      canvas.drawRect(Rect.fromLTWH(x0 - 3, ly - 11, l.width + 6, 15), Paint()..color = Tone.page.withValues(alpha: .8));
      var x = x0;
      for (final (s, col, id) in l.parts) {
        final tp = _tp(s, 12, col.withValues(alpha: l.k), FontWeight.w600);
        tp.paint(canvas, Offset(x, ly - 11 + (15 - tp.height) / 2));
        if (id != null) c.labelHits.add((Rect.fromLTWH(x, ly - 12, tp.width, 17), id));
        x += tp.width;
      }
    }
  }

  @override
  bool shouldRepaint(_LinesPainter old) => old.c != c;
}
