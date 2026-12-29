import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../model.dart';
import '../sky/sky.dart';
import '../theme.dart';
import 'layout.dart';
import 'room.dart';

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
/// The "now" row stays put on screen and the years slide past it: a place
/// `p` along the timeline ([room]) is drawn at `nowY + (at - p) · zoom`. You
/// stay in the middle unless the view is panned ([cam]).
class LinesController extends ChangeNotifier {
  LinesController({
    required LinesData data,
    double zoom = 1,
    this.nowRatio = .3,
    this.quiet = false,
    this.roomy = false,
    Set<String>? focus,
    double? at,
  })  : _data = data,
        // ignore: prefer_initializing_formals
        _focus = focus {
    room = roomy ? LinesRoom.roomy(data) : LinesRoom.plain(data);
    _setZoom(zoom);
    _be(at == null ? 0 : room.at(at));
    status = ValueNotifier(LinesStatus(t, this.zoom, _countAt(t)));
  }

  /// Where the "now" row sits, as a fraction of the height.
  final double nowRatio;

  /// No glow on memories as they pass (for previews).
  final bool quiet;

  /// Every memory gets a stretch of its own, instead of every year.
  final bool roomy;

  LinesData _data;
  LinesData get data => _data;
  set data(LinesData d) {
    // Today stays today and a memory stays under you, wherever they are now.
    final old = room, was = _data.memories;
    _data = d;
    room = roomy ? LinesRoom.roomy(d) : LinesRoom.plain(d);
    double moved(double p) {
      if (p >= 0) return 0;
      final i = old.memories.indexOf(p), k = i < 0 ? -1 : d.memories.indexWhere((m) => m.entryId == was[i].entryId);
      return k < 0 ? room.at(old.timeAt(p)) : room.memories[k];
    }

    if (_jump case final j?) _jump = _Jump(moved(j.from), moved(j.to), j.duration)..elapsed = j.elapsed;
    _be(moved(_at));
    _setZoom(zoom);
    if (selected.value != null && !d.byId.containsKey(selected.value)) selected.value = null;
    _lastKey = '';
    _lastCap = null;
    caption.value = null;
    _wake?.call();
    notifyListeners();
  }

  Set<String>? _focus;
  set focus(Set<String>? ids) {
    _focus = ids == null || ids.isEmpty ? null : ids;
    notifyListeners();
  }

  /// Where everything is along the timeline.
  late LinesRoom room;

  /// The place at the "now" row, and the moment that is.
  double get at => _at;
  double _at = 0;
  double get t => _t;
  double _t = 0;
  void _be(double p) {
    _at = p.clamp(room.start, 0).toDouble();
    _t = room.timeAt(_at);
  }

  late double zoom;
  bool playing = false;
  _Jump? _jump;
  double _fling = 0;

  /// Held, the up and down buttons walk and then run: 1 towards today, -1 back.
  double _hold = 0, _held = 0;

  /// Under a finger, or coasting after one.
  bool _steering = false;

  /// Something is about to move: LinesView sleeps whenever nothing does.
  VoidCallback? _wake;
  bool get _moving => playing || _jump != null || _hold != 0 || _fling != 0 || _zoomTo != null || _camMove != null;

  /// A memory went by under your finger.
  VoidCallback? onPass;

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

  /// True while you're looking at another time than today.
  final past = ValueNotifier<bool>(false);

  /// Names on screen, for taps: (where, whose).
  final labelHits = <(Rect, String)>[];

  /// The "‹ 3" markers for people off to the side: (where, which way).
  final edgeHits = <(Rect, int)>[];

  _Geo? _geo;
  String _lastKey = '';
  LineMemory? _lastCap;
  double _drawnAt = double.nan, _drawnCam = double.nan;

  double k(LinePerson p) {
    final s = selected.value;
    if (s != null) return p.id == s ? 1 : .22;
    return _focus != null && !_focus!.contains(p.id) ? .18 : 1;
  }

  void _setZoom(double z) {
    final (far, near) = room.zooms;
    zoom = z.clamp(far, near).toDouble();
  }

  void setZoom(double z) {
    _wake?.call();
    _setZoom(z);
    notifyListeners();
  }

  void select(String? id) {
    if (selected.value == id) return;
    selected.value = id;
    notifyListeners();
  }

  /// Back to where the page opens: today, with you in the middle. Already
  /// there, back to the usual zoom.
  void home() {
    final there = !past.value && !offCenter.value;
    select(null);
    if (there) {
      _zoomTo = 1;
      _wake?.call();
      return;
    }
    _goTo(0, (.45 - _at * .0008).clamp(.45, 1.1));
    recenter();
  }

  double? _zoomTo;

  /// Glides sideways until [id] (or you) is in the middle.
  void recenter([String? id]) => _slide(_CamMove(cam, id == null ? null : {id}, null, .55));

  void _slide(_CamMove m) {
    _camMove = m;
    _wake?.call();
  }

  /// Brings [ids] (or you) to the middle; at once when not [animate]d, as
  /// soon as the next frame knows where they are.
  void centerOn(Set<String>? ids, {bool animate = true}) {
    if (animate) {
      _slide(_CamMove(cam, ids, null, .9));
    } else {
      _wake?.call();
      _snapTo = ids ?? const {};
      notifyListeners();
    }
  }

  void _panBy(double dx) {
    _camMove = null;
    cam = (cam + dx).clamp(_camMin, _camMax).toDouble();
  }

  void _glideBy(double dx) => _slide(_CamMove(cam, null, (cam + dx).clamp(_camMin, _camMax).toDouble(), .45));

  double _camTarget(Set<String>? ids) {
    if (ids == null || ids.isEmpty) return 0;
    final ps = [for (final id in ids) ?_data.byId[id]];
    if (ps.isEmpty) return 0;
    final lanes = [for (final p in ps) p.lane(room.bend(p, _at).clamp(p.start, p.end ?? _data.nowT).toDouble())];
    final avg = lanes.reduce((a, b) => a + b) / lanes.length;
    return (avg * _gap).clamp(_camMin, _camMax).toDouble();
  }

  void tick(double dt) {
    final j = _jump;
    if (j != null) {
      j.elapsed += dt;
      final u = math.min(1.0, j.elapsed / j.duration);
      final e = u < .5 ? 4 * u * u * u : 1 - math.pow(-2 * u + 2, 3) / 2;
      _be(u >= 1 ? j.to : j.from + (j.to - j.from) * e);
      if (u >= 1) _jump = null;
    } else if (playing) {
      // As long as in the valley: by how many memories there are.
      _be(_at + dt * (roomy ? -room.start / (4 + .26 * room.count).clamp(8, 45) : 34 / zoom));
      if (_at >= 0) setPlaying(false);
    } else if (_hold != 0) {
      _held += dt;
      _be(_at + _hold * (90 / zoom + math.max(1100 / zoom, -room.start / 9) * _ease(_held / 4)) * dt);
    } else if (_fling != 0) {
      _be(_at + _fling * dt);
      _fling *= math.exp(-dt / .4);
      if (_fling.abs() * zoom < 24 || _at <= room.start || _at >= 0) _settle();
    }
    if (_zoomTo case final to?) {
      final next = zoom + (to - zoom) * (1 - math.exp(-dt / .09));
      if ((next - to).abs() < .004) _zoomTo = null;
      setZoom(_zoomTo == null ? to : next);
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
    past.value = -_at * zoom > 14;
    sky.at = Offset(-cam, _at);
    _report();
    // Nothing on screen moves by itself, so only repaint when something did.
    if (_at != _drawnAt || cam != _drawnCam) {
      _drawnAt = _at;
      _drawnCam = cam;
      notifyListeners();
    }
  }

  void _report() {
    final count = _countAt(t), key = '$count|${(t * 4).floor()}|${zoom.toStringAsFixed(2)}|${t >= _data.nowT - .02}';
    if (key != _lastKey) {
      _lastKey = key;
      status.value = LinesStatus(t, zoom, count);
    }
    LineMemory? cap;
    final i = _passed(_at + _same) - 1;
    if (i >= 0 && _at - room.memories[i] < (roomy ? 130 : 34)) cap = _data.memories[i];
    if (!identical(cap, _lastCap)) {
      _lastCap = cap;
      caption.value = cap;
      if (cap != null && _steering) onPass?.call();
    }
  }

  /// How many memories are at [p] or before it.
  int _passed(double p) {
    var a = 0, b = room.memories.length;
    while (a < b) {
      final m = (a + b) >> 1;
      room.memories[m] <= p ? a = m + 1 : b = m;
    }
    return a;
  }

  int _countAt(double at) => _data.people.where((p) => !p.isYou && p.aliveAt(at)).length;

  void setPlaying(bool v) {
    if (v && _at > -.5) _be(room.start);
    _jump = null;
    _fling = _hold = 0;
    _steering = false;
    playing = v;
    playingNow.value = v;
    _wake?.call();
    if (v) recenter(selected.value);
  }

  void toggle() => setPlaying(!playing);

  /// Glides to a moment.
  void goTo(double t, {double duration = .75}) => _goTo(room.at(t), duration);

  /// Glides to a memory; to its moment [t], if it isn't here.
  void goToMemory(String? id, double t, {double duration = .75}) {
    final i = _data.memories.indexWhere((m) => m.entryId == id);
    _goTo(i < 0 ? room.at(t) : room.memories[i], duration);
  }

  void _goTo(double to, double duration) {
    if (playing) setPlaying(false);
    _fling = _hold = 0;
    _steering = false;
    _jump = _Jump(_at, to.clamp(room.start, 0).toDouble(), duration);
    _wake?.call();
  }

  /// Where you are, or where you're already on the way to: quick taps each
  /// count.
  double get _bound => _jump?.to ?? _at;

  /// Closer than this and it's the same memory, with someone else.
  static const _same = 1e-3;

  void _step(double to) => _goTo(to, (.3 + (to - _at).abs() * .0016).clamp(.3, .75));

  /// Where the memories are, of whoever's selected if anyone. All of them
  /// are yours.
  Iterable<double> get _stops {
    final who = selected.value, all = room.memories;
    return who == null || who == _data.youId ? all : [for (final (i, m) in _data.memories.indexed) if (m.who == who) all[i]];
  }

  /// The next memory (of whoever's selected, if anyone).
  void nextMemory() {
    _step(_stops.where((p) => p > _bound + _same).firstOrNull ?? 0);
    recenter(selected.value);
  }

  void previousMemory() {
    _step(_stops.where((p) => p < _bound - _same).lastOrNull ?? room.start);
    recenter(selected.value);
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
        final d = (g.px(p, _at).$1 - pos.dx).abs();
        if (d < bestD) (best, bestD) = (p.id, d);
      }
      if (best != null) return best;
    }
    final there = g.placeAt(pos.dy), yr = room.timeAt(there);
    if (there > _at) return null;
    for (final p in _data.people) {
      if (p.start > yr || (p.end ?? t) < yr) continue;
      final d = (g.px(p, there).$1 - pos.dx).abs();
      if (d < bestD) (best, bestD) = (p.id, d);
    }
    return best;
  }

  /// Up and down keep walking for as long as they're held. 0 puts you down.
  void hold(double way) {
    if (way == 0) return _settle();
    if (playing) setPlaying(false);
    _jump = null;
    _fling = _held = 0;
    _steering = true;
    _hold = way;
    _wake?.call();
  }

  /// Puts you down on the memory (or today) you're all but at.
  void _settle() {
    var to = _at, near = 34 / zoom;
    for (final p in [0.0, ..._stops]) {
      if ((p - _at).abs() < near) (to, near) = (p, (p - _at).abs());
    }
    _fling = _hold = 0;
    _steering = false;
    if (to != _at) _goTo(to, .32);
  }

  /// A finger came down: whatever was coasting stops under it.
  bool _catch() {
    final was = _fling != 0;
    _fling = 0;
    _zoomTo = null;
    return was;
  }

  // Input, from LinesView and the card over it.
  void dragBy(Offset d) {
    _wake?.call();
    if (d.dy != 0) {
      _jump = null;
      _fling = 0;
      if (playing) setPlaying(false);
      _steering = true;
      _be(_at + d.dy / zoom);
    }
    if (d.dx != 0) _panBy(-d.dx);
  }

  /// Let go at this speed: coasts like any long list, a screen or so at the
  /// most, and stops at a memory.
  void letGo(double pixelsPerSecond) {
    if (pixelsPerSecond.abs() < 80) return _settle();
    _steering = true;
    _fling = pixelsPerSecond.clamp(-1900, 1900) / zoom;
    _wake?.call();
  }

  @override
  void dispose() {
    status.dispose();
    caption.dispose();
    playingNow.dispose();
    selected.dispose();
    offCenter.dispose();
    past.dispose();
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
/// sideways to look around, pinch to zoom, tap a line to pick someone out,
/// tap twice for today.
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
  bool _caught = false;

  /// Each drag moves one way only, through time or sideways, decided by
  /// its first few pixels.
  Axis? _axis;
  Offset _acc = Offset.zero;

  /// The last tap. A second one soon after, close by, is a double tap: told
  /// apart here so that a single tap never has to wait to find out.
  Offset? _tapped;
  final _since = Stopwatch();

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      final dt = math.min(.05, (elapsed - _last).inMicroseconds / 1e6);
      _last = elapsed;
      widget.controller.tick(dt);
      // Nothing moves by itself, so once all is still, so is this.
      _idle = widget.controller._moving ? 0 : _idle + 1;
      if (_idle > 8) _ticker.stop();
    });
    widget.controller._wake = _wake;
    _wake();
  }

  int _idle = 0;
  void _wake() {
    _idle = 0;
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  @override
  void didUpdateWidget(LinesView old) {
    super.didUpdateWidget(old);
    if (old.controller == widget.controller) return;
    if (old.controller._wake == _wake) old.controller._wake = null;
    widget.controller._wake = _wake;
    _wake();
  }

  @override
  void dispose() {
    if (widget.controller._wake == _wake) widget.controller._wake = null;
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
    c.dragBy(_axis == Axis.horizontal ? Offset(d.dx, 0) : Offset(0, d.dy));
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
        if (_pointers == 1) _caught = c._catch();
        widget.onInteract?.call();
      },
      onPointerUp: (_) => _pointers = math.max(0, _pointers - 1),
      onPointerCancel: (_) => _pointers = math.max(0, _pointers - 1),
      onPointerSignal: (e) {
        if (e is PointerScrollEvent) {
          final d = e.scrollDelta;
          c.dragBy(d.dx.abs() > d.dy.abs() ? Offset(-d.dx, 0) : Offset(0, -d.dy));
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          widget.onInteract?.call();
          final before = _tapped;
          if (before != null && _since.elapsedMilliseconds < 320 && (before - d.localPosition).distance < 48) {
            _tapped = null;
            HapticFeedback.lightImpact();
            return c.home();
          }
          _tapped = d.localPosition;
          _since
            ..reset()
            ..start();
          // Only stopping it.
          if (_caught) return c._settle();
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
          if (_axis == Axis.vertical && d.pointerCount == 0 && _pointers < 2) {
            c.letGo(d.velocity.pixelsPerSecond.dy);
          } else if (_caught) {
            c._settle();
          }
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
    required this.axisW,
  });

  final LinesController c;
  final double w, nowY, cx, gap, axisW;
  late final double at = c.at, zoom = c.zoom;

  double get plotW => w - axisW;
  double sy(double p) => nowY + (at - p) * zoom;
  double placeAt(double y) => at - (y - nowY) / zoom;

  static double _sway(double sd, double y) =>
      .65 * math.sin(y * .8 + sd * 2 * math.pi) + .35 * math.sin(y * 1.9 + (sd * 7.31 % 1) * 2 * math.pi);

  /// A gentle sideways drift, at most 9% of the gap between lines, and
  /// calmer still on your own line. Its frequency doubles with each
  /// doubling of zoom, so the waves stay roughly 165–390px long on screen.
  double wave(LinePerson p, double at) {
    final amp = math.min(7.0, gap * .09) * (p.isYou ? .35 : 1);
    final l = math.log(c.zoom) / math.ln2;
    final o = l.floorToDouble();
    final f = math.pow(2, o).toDouble() / 50;
    final a = _sway(p.seed, at * f);
    final u = _ease(l - o);
    return amp * (u <= 0 ? a : a + (_sway(p.seed, at * f * 2) - a) * u);
  }

  /// x on screen at a place, and depth (-1 behind, 1 in front) where partners twine.
  (double, double) px(LinePerson p, double at) {
    final (x, twist, depth) = strand(p, at);
    return (x + twist, depth);
  }

  /// The same, with the twist of a pair apart from the way they go.
  (double, double, double) strand(LinePerson p, double at) {
    final y = c.room.bend(p, at);
    final x = cx + p.lane(y) * gap - c.cam;
    var drift = wave(p, at);
    final tw = c.data.coupleAt(p.id, c.room.soft(at));
    if (tw == null) return (x + drift, 0, 0);
    final (couple, m) = tw;
    final lead = c.data.byId[couple.a];
    if (lead != null && lead != p) drift = drift * (1 - m) + wave(lead, at) * m;
    final s = p.id == couple.a ? -1.0 : 1.0;
    // A twist every ~50px, close enough that the pair reads as one rope.
    final th = at * zoom / 8;
    return (x + drift, s * 1.8 * m * math.sin(th), m > .05 ? s * math.cos(th) : 0);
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

  /// What's named down the side between two places.
  List<Mark> _marks(LinesRoom room, double zoom, double bottom, double top) {
    if (room.roomy) return [for (final m in room.marks(zoom)) if (m.at >= bottom && m.at <= top) m];
    final ppy = LinesRoom.year * zoom, step = ppy >= 90 ? 1 : ppy >= 40 ? 2 : 5;
    return [
      for (var y = room.timeAt(bottom).ceil(); y <= room.timeAt(top); y++)
        if (y % step == 0) Mark(room.at(y.toDouble()), y),
    ];
  }

  /// Rounds the turns in [xs] over [r] samples either way, its ends kept.
  static void _round(Float64List xs, int r) {
    if (r < 1 || xs.length < 3) return;
    final n = xs.length, sum = Float64List(n + 1);
    for (var pass = 0; pass < 2; pass++) {
      for (var i = 0; i < n; i++) {
        sum[i + 1] = sum[i] + xs[i];
      }
      for (var i = 0; i < n; i++) {
        final k = math.min(r, math.min(i, n - 1 - i));
        xs[i] = (sum[i + k + 1] - sum[i - k]) / (2 * k + 1);
      }
    }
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
    final t = c.t, at = c.at, zoom = c.zoom, room = c.room, bent = room.soft(at);
    final g = c._geo = _Geo(c: c, w: w, nowY: nowY, cx: cx, gap: gap, axisW: axisW);
    c.labelHits.clear();
    c.edgeHits.clear();

    // No fill: the sky (LinesView) is behind.
    final top = at + nowY / zoom, bottom = at - (h - nowY) / zoom;

    // The years, ruled: the ones named a little stronger.
    final marks = _marks(room, zoom, bottom, top);
    final rule = Paint();
    void line(double p, double alpha) => canvas.drawRect(
          Rect.fromLTWH(axisW, g.sy(p).roundToDouble(), w - axisW, 1),
          rule..color = Tone.text.withValues(alpha: alpha),
        );
    final named = {for (final m in marks) if (m.month == 0) m.year};
    double? above;
    for (var y = room.timeAt(c.roomy ? math.min(0, top) : top).floor(), last = room.timeAt(bottom).ceil(); y >= last; y--) {
      final p = room.at(y.toDouble());
      if (named.contains(y)) {
        line(p, .07);
      } else if (above == null || (above - p) * zoom >= 9) {
        line(p, .03);
      }
      above = p;
    }

    final plot = Rect.fromLTWH(axisW + 1, 0, w - axisW - 1, h);
    canvas.save();
    canvas.clipRect(plot);

    // Before you were born: a faint dashed spine where you'll be.
    final you = d.byId[d.youId];
    final born = you == null ? 0.0 : room.at(you.start);
    if (you != null && bottom < born) {
      final x = cx - c.cam;
      final dash = Paint()..color = Tone.amber.withValues(alpha: .22);
      final head = g.sy(math.min(at, born));
      for (var y = h; y > head; y -= 9) {
        canvas.drawRect(Rect.fromLTWH(x - .6, math.max(head, y - 4), 1.2, math.min(4, y - head)), dash);
      }
    }

    // Each line, split into runs in front of and behind a partner, and
    // where its fade changes.
    final back = <_Run>[], front = <_Run>[], glows = <_Run>[];
    final st = math.max(.4, 1.6 / zoom);
    // Far out, whole years pass in a few pixels: the turns are rounded so
    // the lines still bend instead of cornering.
    final round = c.roomy ? (9 * (1 - _ease((zoom - .1) / .5))).round() : 0;
    final traces = <String, (double, Float64List)>{};
    for (final p in d.people) {
      final end = p.end;
      final a = math.max(room.at(p.start), bottom - 40 / zoom), b = end == null ? at : math.min(room.at(end), at);
      if (b <= a) continue;
      final faded = p.end != null && p.end! < t;
      final kk = c.k(p);
      final all = _Run(p.color, faded ? .5 : 1, kk, []);
      glows.add(all);
      final n = ((b - a) / st).ceil() + 1, xs = Float64List(n), twists = Float64List(n), zs = Float64List(n);
      double place(int i) => i == n - 1 ? b : a + i * st;
      for (var i = 0; i < n; i++) {
        final (x, twist, z) = g.strand(p, place(i));
        xs[i] = x;
        twists[i] = twist;
        zs[i] = z;
      }
      _round(xs, round);
      for (var i = 0; i < n; i++) {
        xs[i] += twists[i];
      }
      traces[p.id] = (a, xs);
      _Run? run;
      int? sign;
      for (var i = 0; i < n; i++) {
        final yy = place(i), z = zs[i];
        final s = z > 0 ? 1 : z < 0 ? -1 : 0;
        final pt = Offset(xs[i], g.sy(yy));
        final al = ((faded ? .5 : 1) * _fade(p, room.soft(yy)) * 10).round() / 10;
        all.pts.add(pt);
        if (run == null || s != sign || al != run.alpha) {
          final prev = run?.pts.last;
          run = _Run(p.color, al, kk, [?prev, pt]);
          (s < 0 ? back : front).add(run);
          sign = s;
        } else {
          run.pts.add(pt);
        }
      }
    }
    // Where a line was drawn, for what sits on it.
    double on(LinePerson p, double spot) {
      final (a, xs) = traces[p.id] ?? (0.0, Float64List(0));
      if (xs.length < 2) return g.px(p, spot).$1;
      final u = ((spot - a) / st).clamp(0.0, xs.length - 1.0), i = math.min(u.floor(), xs.length - 2);
      return xs[i] + (xs[i + 1] - xs[i]) * (u - i);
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
      final from = room.at(p.start);
      if (p.dated && from > bottom && from <= at) {
        final x = on(p, from);
        canvas.drawCircle(Offset(x, g.sy(from)), 3, fill..color = p.color.withValues(alpha: kk));
      }
      if (p.end == null) continue;
      final end = room.at(p.end!);
      if (end >= at || end < bottom) continue;
      final x = on(p, end);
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
    final near = c.roomy ? 34.0 : 12.0;
    // Far out they'd be a smear of rings: of those in the same couple of
    // pixels, one. By place, so none comes and goes as you move.
    final cell = 2.5 / zoom, had = <String, int>{};
    for (final (i, m) in d.memories.indexed) {
      // One from after they went is at the end of their line.
      final spot = m.t == m.at ? room.memories[i] : room.at(m.t);
      if (c.roomy && cell > 8) {
        final k = (spot / cell).floor();
        if (had[m.who] == k) continue;
        had[m.who] = k;
      }
      if (spot > at || spot < bottom - 12 / zoom) continue;
      final p = d.byId[m.who];
      if (p == null) continue;
      final x = on(p, spot);
      final y = g.sy(spot), age = at - spot, kk = c.k(p);
      final lit = age < near && !c.quiet;
      if (lit) {
        final glow = 1 - age / near;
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

    // Years down the side, and months where there's room (the now row names
    // its own).
    final here = t.floor();
    for (final m in marks) {
      final yy = g.sy(m.at);
      if ((m.month == 0 && m.year == here && (!c.roomy || yy - nowY < 44)) || (yy - nowY).abs() <= 22) continue;
      final tp = m.month == 0
          ? _tp('${m.year}', 11, Tone.faint, FontWeight.w500)
          : _tp(_months[m.month - 1], 10, Tone.faint.withValues(alpha: .7), FontWeight.w500);
      tp.paint(canvas, Offset(axisW - 8 - tp.width, yy - tp.height / 2));
    }
    canvas.drawRect(Rect.fromLTWH(axisW, 0, 1, h), Paint()..color = Tone.text.withValues(alpha: .08));

    // The now row.
    canvas.drawRect(Rect.fromLTWH(axisW, nowY, w - axisW, 1), Paint()..color = Tone.amber.withValues(alpha: .45));
    // The month too, once a year is long enough to have them.
    final long = c.roomy ? 170.0 : 60.0, mo = ((room.pace(at) * zoom - long) / 40).clamp(0.0, 1.0);
    // The year makes room first, then the month comes in above it.
    final apart = 7 * _ease(mo * 2), shown = _ease(mo * 2 - 1);
    final yr = _tp('$here', 12 - (mo > .5 ? 1 : 0), Tone.amber, FontWeight.w600);
    yr.paint(canvas, Offset(axisW - 8 - yr.width, nowY + apart - yr.height / 2));
    if (shown > .05) {
      final tp = _tp(_months[math.min(11, ((t % 1) * 12).floor())], 11, Tone.amber.withValues(alpha: (shown * 10).round() / 10), FontWeight.w600);
      tp.paint(canvas, Offset(axisW - 8 - tp.width, nowY - apart - tp.height / 2));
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
      final tw = d.coupleAt(p.id, bent);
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
      final xs = [for (final p in ps) g.px(p, at).$1];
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
        final u = (bent - couple.$1.from - .9) / .6;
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
        // Already side by side (one starts right where the other is), there's
        // no sliding over to wait for.
        final close = 1 - _ease(((xs[0] - xs[1]).abs() - 4) / 11), met = math.max(1 - close, _ease((s - .01) / .04));
        final rise = math.max(close, _ease(math.min(1, s * 1.8))), over = math.max(close, _ease(s));
        if (couple == null) {
          parts.add(_Part(nm(b), b.color, b.id, c.k(b), flatX: xs[1] - wb / 2, col: xs[1], along: 0));
        } else {
          final left = gx - (wa + amp + wb) / 2;
          parts[0] = _Part(nm(a), a.color, a.id, c.k(a), flatX: _lerp(xs[0] - wa / 2, left, over), col: xs[0], along: 0);
          parts.add(_Part(' & ', Tone.faint, null, gk * math.max(close * met, _ease((s - .45) / .55)), flatX: _lerp(xs[0] + wa / 2, left + wa, over), col: xs[0], along: wa));
          parts.add(_Part(
            nm(b),
            b.color,
            b.id,
            c.k(b) * met,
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
