import 'dart:math' as math;
import 'dart:typed_data';

import 'layout.dart';

double _ease(double u) {
  u = u.clamp(0, 1).toDouble();
  return u * u * (3 - 2 * u);
}

/// A mark down the side: a year, or a [month] (1–12) where there's room.
class Mark {
  const Mark(this.at, this.year, [this.month = 0]);

  final double at;
  final int year;
  final int month;
}

/// Where each moment is along the timeline, in pixels at the usual zoom:
/// today at 0, the past below it.
///
/// Plain, a year is always the same length. Roomy, as in the valley, every
/// memory gets a stretch of its own and the empty years between are short,
/// so a full month never piles up and a quiet decade never drags on.
class LinesRoom {
  LinesRoom._(this._ts, this._ps, this.memories, this.roomy);

  factory LinesRoom.plain(LinesData d) {
    final low = (d.minT - d.nowT) * year;
    double at(double t) => (t - d.nowT) * year;
    return LinesRoom._([d.minT, d.nowT], [low, 0], Float64List.fromList([for (final m in d.memories) at(m.at)]), false);
  }

  factory LinesRoom.roomy(LinesData d) {
    final ms = d.memories, places = Float64List(ms.length);
    final ts = <double>[d.nowT], ps = <double>[0];
    var p = 0.0;
    void put(double t, {required bool room}) {
      p -= (room ? memory : 0) + _gap(ts.last - t);
      ts.add(t);
      ps.add(p);
    }

    for (var i = ms.length - 1; i >= 0; i--) {
      // Once for everyone who was there.
      if (i == ms.length - 1 || ms[i].entryId != ms[i + 1].entryId) put(ms[i].at.clamp(d.minT, ts.last).toDouble(), room: true);
      places[i] = p;
    }
    put(d.minT, room: ms.isNotEmpty);
    // A young diary still gets a screenful.
    final grow = (420 / -p).clamp(1.0, 2.4);
    for (var i = 0; i < ps.length; i++) {
      ps[i] *= grow;
    }
    for (var i = 0; i < places.length; i++) {
      places[i] *= grow;
    }
    return LinesRoom._(ts.reversed.toList(), ps.reversed.toList(), places, true).._soften();
  }

  /// A year in the plain, and a memory's own stretch in the roomy.
  static const year = 26.0, memory = 64.0;

  /// The stretch for [years] with nothing in them.
  static double _gap(double years) => years < 1.5 ? years * 40 : 60 + (years - 1.5) * 24;

  final List<double> _ts, _ps;

  /// Where each of the diary's memories is, in the same order.
  final Float64List memories;
  final bool roomy;

  /// How many memories there are, each once.
  int get count => _ts.length - 2;

  /// The far end.
  double get start => _ps.first;

  /// A place for [t]. Of several memories in the same moment, the last.
  double at(double t) {
    if (t >= _ts.last) return (t - _ts.last) * year;
    if (t <= _ts.first) return start + (t - _ts.first) * year;
    final a = _under(_ts, t), span = _ts[a + 1] - _ts[a];
    return span <= 0 ? _ps[a] : _ps[a] + (_ps[a + 1] - _ps[a]) * (t - _ts[a]) / span;
  }

  double timeAt(double p) {
    if (p >= 0) return _ts.last + p / year;
    if (p <= start) return _ts.first + (p - start) / year;
    final a = _under(_ps, p);
    return _ts[a] + (_ts[a + 1] - _ts[a]) * (p - _ps[a]) / (_ps[a + 1] - _ps[a]);
  }

  /// The last of [xs] no higher than [x], leaving one above it.
  static int _under(List<double> xs, double x) {
    var a = 0, b = xs.length - 1;
    while (b - a > 1) {
      final m = (a + b) >> 1;
      xs[m] <= x ? a = m : b = m;
    }
    return a;
  }

  // Time changes pace from one memory to the next. The lines bend by a
  // softened time, so they stay smooth where it does.
  static const _cell = 4.0;
  Float64List _soft = Float64List(0);
  void _soften() {
    final n = (-start / _cell).ceil() + 1;
    var t = Float64List.fromList([for (var i = 0; i < n; i++) timeAt(math.max(start, -i * _cell))]);
    for (var pass = 0; pass < 3; pass++) {
      const r = 14;
      final sum = Float64List(n + 1), out = Float64List(n);
      for (var i = 0; i < n; i++) {
        sum[i + 1] = sum[i] + t[i];
      }
      for (var i = 0; i < n; i++) {
        final k = math.min(r, math.min(i, n - 1 - i));
        out[i] = (sum[i + k + 1] - sum[i - k]) / (2 * k + 1);
      }
      t = out;
    }
    _soft = t;
  }

  double soft(double p) {
    if (!roomy || p >= 0 || p <= start) return timeAt(p);
    final u = -p / _cell, i = u.floor();
    if (i >= _soft.length - 1) return timeAt(p);
    return _soft[i] + (_soft[i + 1] - _soft[i]) * (u - i);
  }

  /// How long a year is around here.
  double pace(double p) => roomy ? 48 / math.max(1e-6, soft(math.min(0, p + 24)) - soft(math.min(0, p + 24) - 48)) : year;

  final _starts = Expando<(double, double)>();

  /// The time [who]'s line bends by. It leaves its parents' at the very
  /// moment it starts, softened time or not.
  double bend(LinePerson who, double p) {
    final t = soft(p);
    if (!roomy) return t;
    final (from, off) = _starts[who] ??= () {
      final from = at(who.start);
      return (from, who.start - soft(from));
    }();
    final d = p - from;
    return d >= 56 ? t : t + off * (1 - _ease(d / 56));
  }

  double _marksZoom = -1;
  List<Mark> _marks = const [];

  /// The years, and months where there's room, that can be named at [zoom]
  /// without crowding: round years first. Newest first.
  List<Mark> marks(double zoom) {
    if (zoom == _marksZoom) return _marks;
    _marksZoom = zoom;
    final first = _ts.first.ceil(), last = _ts.last.floor();
    final all = [
      for (var y = last; y >= first - 1; y--)
        for (var m = 12; m >= 1; m--)
          if (y + (m - 1) / 12 case final t when t >= _ts.first && t <= _ts.last) Mark(at(t), y, m - 1 == 0 ? 0 : m),
    ];
    final on = List.filled(all.length, false);
    void take(bool Function(Mark) which, double space) {
      for (var i = 0; i < all.length; i++) {
        if (on[i] || !which(all[i])) continue;
        var free = true;
        for (final way in const [-1, 1]) {
          for (var j = i + way; free && j >= 0 && j < all.length; j += way) {
            if ((all[j].at - all[i].at).abs() * zoom >= space) break;
            if (on[j]) free = false;
          }
        }
        on[i] = free;
      }
    }

    take((m) => m.month == 0 && m.year % 10 == 0, 26);
    take((m) => m.month == 0 && m.year % 5 == 0, 34);
    take((m) => m.month == 0, 58);
    // Months only in a year that has the room for them.
    final long = {for (var y = first - 1; y <= last; y++) if ((at(math.min(y + 1.0, _ts.last)) - at(math.max(y + 0.0, _ts.first))) * zoom >= 110) y};
    take((m) => m.month == 7 && long.contains(m.year), 56);
    take((m) => (m.month == 4 || m.month == 10) && long.contains(m.year), 56);
    take((m) => m.month > 0 && long.contains(m.year), 56);
    return _marks = [for (var i = 0; i < all.length; i++) if (on[i]) all[i]];
  }

  /// How far out you can pinch (your whole life on a screen) and how far in.
  (double, double) get zooms => roomy ? (math.min(.5, 400 / -start), 4) : (.5, 12);
}
